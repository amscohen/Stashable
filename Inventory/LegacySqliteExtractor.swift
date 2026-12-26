//
//  LegacySqliteExtractor.swift
//  Inventory
//
//  Reads a V5 SwiftData SQLite store *directly* via sqlite3 — no
//  SwiftData container is opened, no V5-frozen `@Model` classes are
//  loaded. Returns the contents as an `InventoryBackup` value, ready
//  to be passed to `InventoryBackupService.replaceAll` against a
//  fresh V6 container.
//
//  Why direct sqlite reads (not SwiftData):
//
//  Loading both V5-frozen and V6-live `@Model` classes into the same
//  process triggers SwiftData's "runtime metadata collision" — see
//  the V5 retro in `ENHANCEMENTS.md` for the full story. Direct sqlite
//  reads bypass SwiftData entirely so V5 class metadata never enters
//  the runtime.
//
//  Schema assumptions: the V5 SQLite layout is locked at build time
//  via the discovery harness in `SqliteSchemaDiscoveryTests`. Column
//  names are referenced by name (not index) so future SwiftData
//  versions adding columns won't break us. If a column we expect is
//  missing the row is decoded with that field defaulted; the discovery
//  test should be re-run on iOS upgrades to confirm nothing renamed.
//
//  External-storage blobs (`@Attribute(.externalStorage)`):
//
//  Small blobs (<4KB observed in testing) are stored inline in the
//  BLOB column as a binary plist envelope wrapping the raw `Data` /
//  `[Data]`. Larger blobs are kicked out to `_EXTERNAL_DATA/<hash>`
//  files; the inline column then contains a binary plist reference.
//  This file currently handles inline blobs cleanly; external
//  references decode to `nil` data with a logged warning. That's a
//  known gap to close before V6 ships — see `decodeBlobAsData`.
//

import Foundation
import SQLite3

enum LegacySqliteExtractorError: LocalizedError {
    case openFailed(Int32)
    case missingTable(String)
    case prepareFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .openFailed(let code):
            return "sqlite3_open_v2 failed with code \(code)"
        case .missingTable(let name):
            return "Required table missing: \(name)"
        case .prepareFailed(let sql, let code):
            return "sqlite3_prepare_v2 failed (\(code)) for: \(sql.prefix(120))"
        }
    }
}

enum LegacySqliteExtractor {

    /// Read the V5 store at `storeURL` into an `InventoryBackup` value.
    /// `_EXTERNAL_DATA` (if present) is resolved relative to
    /// `storeURL.deletingLastPathComponent()`.
    static func extract(from storeURL: URL) throws -> InventoryBackup {
        var db: OpaquePointer?
        let result = sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil)
        guard result == SQLITE_OK else {
            sqlite3_close(db)
            throw LegacySqliteExtractorError.openFailed(result)
        }
        defer { sqlite3_close(db) }

        let externalData = storeURL
            .deletingLastPathComponent()
            .appendingPathComponent("_EXTERNAL_DATA")

        // 1. Catalog: Z_ENT integer → entity name. Used to detect
        // FoodItem (Z_ENT 4) vs Item (Z_ENT 3) without hard-coding.
        let entityNameByID = try readEntityCatalog(db: db)

        // 2. Tags first — items and bins reference them.
        let tagRows = try readTags(db: db)
        let tagDTOs = tagRows.enumerated().map { idx, row in
            TagDTO(
                id: idx,
                name: row.name,
                color: row.color,
                timestamp: row.timestamp
            )
        }
        let tagIndexByPK: [Int64: Int] = Dictionary(
            uniqueKeysWithValues: tagRows.enumerated().map { ($1.pk, $0) }
        )

        // 3. Bins. Two passes for parents but tag-link pass needs PK→idx.
        let binRows = try readBins(db: db, externalData: externalData)
        let binIndexByPK: [Int64: Int] = Dictionary(
            uniqueKeysWithValues: binRows.enumerated().map { ($1.pk, $0) }
        )
        let binTagLinks = try readJoinTableByColumns(
            db: db,
            leftColHint: "BINS",
            rightColHint: "TAGS"
        )
        var binTagsByPK: [Int64: [Int64]] = [:]
        for (binPK, tagPK) in binTagLinks {
            binTagsByPK[binPK, default: []].append(tagPK)
        }
        let binDTOs: [BinDTO] = binRows.enumerated().map { idx, row in
            BinDTO(
                id: idx,
                kindRaw: row.kindRaw,
                name: row.name,
                identifier: row.identifier,
                location: row.location,
                locationPhotoBase64: row.locationPhoto?.base64EncodedString(),
                notes: row.notes,
                timestamp: row.timestamp,
                parentID: row.parentPK.flatMap { binIndexByPK[$0] },
                tagIDs: (binTagsByPK[row.pk] ?? []).compactMap { tagIndexByPK[$0] }
            )
        }

        // 4. Items + FoodItems (single ZITEM table; Z_ENT discriminates).
        let itemRows = try readItems(
            db: db,
            externalData: externalData,
            entityNameByID: entityNameByID
        )
        let itemIndexByPK: [Int64: Int] = Dictionary(
            uniqueKeysWithValues: itemRows.enumerated().map { ($1.pk, $0) }
        )
        let itemTagLinks = try readJoinTableByColumns(
            db: db,
            leftColHint: "ITEMS",
            rightColHint: "TAGS"
        )
        var itemTagsByPK: [Int64: [Int64]] = [:]
        for (itemPK, tagPK) in itemTagLinks {
            itemTagsByPK[itemPK, default: []].append(tagPK)
        }
        let itemDTOs: [ItemDTO] = itemRows.enumerated().map { idx, row in
            ItemDTO(
                id: idx,
                kind: row.kind,
                name: row.name,
                barcode: row.barcode,
                qrCode: row.qrCode,
                price: row.price,
                weight: row.weight,
                photosBase64: row.photos.map { $0.base64EncodedString() },
                notes: row.notes,
                unallocatedQuantity: row.unallocatedQuantity,
                lastLocationPhotoBase64: row.lastLocationPhoto?.base64EncodedString(),
                thumbnailIndex: row.thumbnailIndex,
                timestamp: row.timestamp,
                dateAdded: row.dateAdded,
                tagIDs: (itemTagsByPK[row.pk] ?? []).compactMap { tagIndexByPK[$0] },
                nutritionFacts: row.nutritionFacts,
                defaultMeasurement: row.defaultMeasurement,
                customNutritionRows: row.customNutritionRows,
                shelfLifeYears: row.shelfLifeYears
            )
        }

        // 5. ItemBinStorage rows (legacy dual-write). V6 doesn't need
        // them, but exporting them keeps the JSON round-trippable
        // through the existing `replaceAll` import path which still
        // accepts v3 backups (ItemInstance is the canonical truth).
        let storageDTOs = try readItemBinStorages(
            db: db,
            itemIndexByPK: itemIndexByPK,
            binIndexByPK: binIndexByPK
        )

        // 6. ItemInstance rows.
        let instanceDTOs = try readItemInstances(
            db: db,
            externalData: externalData,
            itemIndexByPK: itemIndexByPK,
            binIndexByPK: binIndexByPK
        )

        // 7. CustomUnits.
        let customUnitDTOs = try readCustomUnits(db: db)

        return InventoryBackup(
            schemaVersion: InventoryBackup.currentSchemaVersion,
            exportedAt: Date(),
            appSchemaVersion: "legacy sqlite-direct extract (pre-V7)",
            tags: tagDTOs,
            bins: binDTOs,
            items: itemDTOs,
            itemBinStorages: storageDTOs,
            itemInstances: instanceDTOs,
            customUnits: customUnitDTOs
        )
    }

    // MARK: - Entity catalog

    private static func readEntityCatalog(db: OpaquePointer?) throws -> [Int64: String] {
        var out: [Int64: String] = [:]
        try forEachRow(db: db, sql: "SELECT Z_ENT, Z_NAME FROM Z_PRIMARYKEY;") { stmt in
            let id = sqlite3_column_int64(stmt, 0)
            if let cString = sqlite3_column_text(stmt, 1) {
                out[id] = String(cString: cString)
            }
        }
        return out
    }

    // MARK: - Tags

    private struct TagRow {
        let pk: Int64
        let name: String
        let color: String
        let timestamp: Date
    }

    private static func readTags(db: OpaquePointer?) throws -> [TagRow] {
        var rows: [TagRow] = []
        try forEachRow(
            db: db,
            sql: "SELECT Z_PK, ZNAME, ZCOLOR, ZTIMESTAMP FROM ZTAG ORDER BY Z_PK;"
        ) { stmt in
            rows.append(TagRow(
                pk: sqlite3_column_int64(stmt, 0),
                name: textColumn(stmt, 1) ?? "",
                color: textColumn(stmt, 2) ?? "#888888",
                timestamp: dateColumn(stmt, 3) ?? Date()
            ))
        }
        return rows
    }

    // MARK: - Bins

    private struct BinRow {
        let pk: Int64
        let parentPK: Int64?
        let timestamp: Date
        let identifier: String
        let kindRaw: String
        let location: String
        let name: String
        let notes: String
        let locationPhoto: Data?
    }

    private static func readBins(db: OpaquePointer?, externalData: URL) throws -> [BinRow] {
        var rows: [BinRow] = []
        try forEachRow(
            db: db,
            sql: """
                SELECT Z_PK, ZPARENT, ZTIMESTAMP, ZIDENTIFIER, ZKINDRAW, ZLOCATION,
                       ZNAME, ZNOTES, ZLOCATIONPHOTO
                FROM ZBIN ORDER BY Z_PK;
                """
        ) { stmt in
            rows.append(BinRow(
                pk: sqlite3_column_int64(stmt, 0),
                parentPK: nullableInt64Column(stmt, 1),
                timestamp: dateColumn(stmt, 2) ?? Date(),
                identifier: textColumn(stmt, 3) ?? "",
                kindRaw: textColumn(stmt, 4) ?? "bin",
                location: textColumn(stmt, 5) ?? "",
                name: textColumn(stmt, 6) ?? "",
                notes: textColumn(stmt, 7) ?? "",
                locationPhoto: decodeBlobAsData(stmt, 8, externalData: externalData)
            ))
        }
        return rows
    }

    // MARK: - Items / FoodItems

    private struct ItemRow {
        let pk: Int64
        let kind: ItemKindDTO
        let name: String
        let barcode: String?
        let qrCode: String?
        let price: Double?
        let weight: String?
        let photos: [Data]
        let notes: String
        let unallocatedQuantity: Int
        let lastLocationPhoto: Data?
        let thumbnailIndex: Int
        let timestamp: Date
        let dateAdded: Date?
        let nutritionFacts: NutritionFacts?
        let defaultMeasurement: StashableMeasurement?
        let customNutritionRows: [CustomNutritionRow]?
        let shelfLifeYears: Int?
    }

    private static func readItems(
        db: OpaquePointer?,
        externalData: URL,
        entityNameByID: [Int64: String]
    ) throws -> [ItemRow] {
        // V5 and V6 stores carry ZUNALLOCATEDQUANTITY; V7 drops it.
        // Select it conditionally so test-seeded V7-shape stores still parse.
        let cols = tableColumns(db: db, table: "ZITEM")
        let hasUnallocated = cols.contains("zunallocatedquantity")
        let unallocatedExpr = hasUnallocated ? "ZUNALLOCATEDQUANTITY" : "0 AS ZUNALLOCATEDQUANTITY"

        var rows: [ItemRow] = []
        try forEachRow(
            db: db,
            sql: """
                SELECT Z_PK, Z_ENT, ZNAME, ZBARCODE, ZQRCODE, ZPRICE, ZWEIGHT,
                       ZNOTES, \(unallocatedExpr), ZTHUMBNAILINDEX, ZTIMESTAMP,
                       ZDATEADDED, ZSHELFLIFEYEARS,
                       ZVALUE, ZUNITIDENTIFIER,
                       ZSERVINGSIZE, ZSERVINGSPERCONTAINER, ZCALORIES,
                       ZTOTALFATGRAMS, ZSATURATEDFATGRAMS, ZTRANSFATGRAMS,
                       ZCHOLESTEROLMG, ZSODIUMMG, ZTOTALCARBOHYDRATEGRAMS,
                       ZDIETARYFIBERGRAMS, ZTOTALSUGARSGRAMS, ZADDEDSUGARSGRAMS,
                       ZPROTEINGRAMS,
                       ZPHOTOS, ZLASTLOCATIONPHOTO, ZCUSTOMNUTRITIONROWS
                FROM ZITEM ORDER BY Z_PK;
                """
        ) { stmt in
            let entID = sqlite3_column_int64(stmt, 1)
            let entName = entityNameByID[entID] ?? "Item"
            let kind: ItemKindDTO = (entName == "FoodItem") ? .foodItem : .item

            let measValue = nullableDoubleColumn(stmt, 13)
            let measUnit = textColumn(stmt, 14)
            let defaultMeasurement: StashableMeasurement? = {
                guard let v = measValue, let u = measUnit, !u.isEmpty else { return nil }
                return StashableMeasurement(value: v, unitIdentifier: u)
            }()

            let nutritionFacts = decodeNutritionFacts(stmt: stmt,
                servingSizeIdx: 15, servingsPerContainerIdx: 16,
                caloriesIdx: 17, totalFatIdx: 18, satFatIdx: 19,
                transFatIdx: 20, cholIdx: 21, sodiumIdx: 22,
                carbsIdx: 23, fiberIdx: 24, sugarsIdx: 25,
                addedSugarsIdx: 26, proteinIdx: 27)

            let photos = decodeBlobAsDataArray(stmt, 28, externalData: externalData)
            let lastLocationPhoto = decodeBlobAsData(stmt, 29, externalData: externalData)
            let customNutritionRows = decodeCustomNutritionRows(stmt, 30)

            rows.append(ItemRow(
                pk: sqlite3_column_int64(stmt, 0),
                kind: kind,
                name: textColumn(stmt, 2) ?? "",
                barcode: textColumn(stmt, 3),
                qrCode: textColumn(stmt, 4),
                price: nullableDoubleColumn(stmt, 5),
                weight: textColumn(stmt, 6),
                photos: photos,
                notes: textColumn(stmt, 7) ?? "",
                unallocatedQuantity: Int(sqlite3_column_int64(stmt, 8)),
                lastLocationPhoto: lastLocationPhoto,
                thumbnailIndex: Int(sqlite3_column_int64(stmt, 9)),
                timestamp: dateColumn(stmt, 10) ?? Date(),
                dateAdded: dateColumn(stmt, 11),
                nutritionFacts: nutritionFacts,
                defaultMeasurement: defaultMeasurement,
                customNutritionRows: customNutritionRows,
                shelfLifeYears: nullableIntColumn(stmt, 12)
            ))
        }
        return rows
    }

    // MARK: - ItemBinStorage

    private static func readItemBinStorages(
        db: OpaquePointer?,
        itemIndexByPK: [Int64: Int],
        binIndexByPK: [Int64: Int]
    ) throws -> [ItemBinStorageDTO] {
        // V5/V6 stores carry ZITEMBINSTORAGE; V7-shape stores don't.
        guard tableExists(db: db, table: "ZITEMBINSTORAGE") else { return [] }
        var rows: [ItemBinStorageDTO] = []
        try forEachRow(
            db: db,
            sql: """
                SELECT ZQUANTITYINBIN, ZBIN, ZITEM, ZTIMESTAMP, ZDATEADDED,
                       ZNOTES, ZINSTANCEQRDATES
                FROM ZITEMBINSTORAGE ORDER BY Z_PK;
                """
        ) { stmt in
            let binPK = nullableInt64Column(stmt, 1)
            let itemPK = nullableInt64Column(stmt, 2)
            rows.append(ItemBinStorageDTO(
                quantityInBin: Int(sqlite3_column_int64(stmt, 0)),
                timestamp: dateColumn(stmt, 3) ?? Date(),
                dateAdded: dateColumn(stmt, 4),
                notes: textColumn(stmt, 5) ?? "",
                itemID: itemPK.flatMap { itemIndexByPK[$0] },
                binID: binPK.flatMap { binIndexByPK[$0] },
                instanceQRDates: decodeInstanceQRDates(stmt, 6)
            ))
        }
        return rows
    }

    // MARK: - ItemInstance

    private static func readItemInstances(
        db: OpaquePointer?,
        externalData: URL,
        itemIndexByPK: [Int64: Int],
        binIndexByPK: [Int64: Int]
    ) throws -> [ItemInstanceDTO] {
        var rows: [ItemInstanceDTO] = []
        var nextID = 0
        try forEachRow(
            db: db,
            sql: """
                SELECT Z_PK, ZITEM, ZBIN, ZQRCODE, ZPRICE, ZNOTES,
                       ZDATEADDED, ZTIMESTAMP, ZLASTLOCATIONPHOTO,
                       ZEXPIRATIONDATE, ZSTATUSRAW, ZCONSUMEDDATE,
                       ZVALUE, ZUNITIDENTIFIER
                FROM ZITEMINSTANCE ORDER BY Z_PK;
                """
        ) { stmt in
            let itemPK = nullableInt64Column(stmt, 1)
            guard let itemPK, let itemID = itemIndexByPK[itemPK] else {
                // Orphan — skip rather than emit an unresolvable DTO.
                return
            }
            let binPK = nullableInt64Column(stmt, 2)
            let measValue = nullableDoubleColumn(stmt, 12)
            let measUnit = textColumn(stmt, 13)
            let measurement: StashableMeasurement? = {
                guard let v = measValue, let u = measUnit, !u.isEmpty else { return nil }
                return StashableMeasurement(value: v, unitIdentifier: u)
            }()
            rows.append(ItemInstanceDTO(
                id: nextID,
                itemID: itemID,
                binID: binPK.flatMap { binIndexByPK[$0] },
                qrCode: textColumn(stmt, 3),
                price: nullableDoubleColumn(stmt, 4),
                measurement: measurement,
                notes: textColumn(stmt, 5) ?? "",
                dateAdded: dateColumn(stmt, 6) ?? Date(),
                timestamp: dateColumn(stmt, 7) ?? Date(),
                lastLocationPhotoBase64: decodeBlobAsData(stmt, 8, externalData: externalData)?.base64EncodedString(),
                expirationDate: dateColumn(stmt, 9),
                statusRaw: textColumn(stmt, 10),
                consumedDate: dateColumn(stmt, 11)
            ))
            nextID += 1
        }
        return rows
    }

    // MARK: - CustomUnits

    private static func readCustomUnits(db: OpaquePointer?) throws -> [CustomUnitDTO] {
        var rows: [CustomUnitDTO] = []
        try forEachRow(
            db: db,
            sql: """
                SELECT ZIDENTIFIER, ZDISPLAYNAME, ZABBREVIATION, ZDIMENSIONRAW, ZTIMESTAMP
                FROM ZCUSTOMUNIT ORDER BY Z_PK;
                """
        ) { stmt in
            rows.append(CustomUnitDTO(
                identifier: textColumn(stmt, 0) ?? "",
                displayName: textColumn(stmt, 1) ?? "",
                abbreviation: textColumn(stmt, 2) ?? "",
                dimensionRaw: textColumn(stmt, 3) ?? "other",
                timestamp: dateColumn(stmt, 4) ?? Date()
            ))
        }
        return rows
    }

    // MARK: - Schema introspection

    /// `true` when `table` exists in the sqlite schema.
    private static func tableExists(db: OpaquePointer?, table: String) -> Bool {
        var found = false
        do {
            try forEachRow(
                db: db,
                sql: "SELECT name FROM sqlite_master WHERE type='table' AND name='\(table)';"
            ) { _ in found = true }
        } catch {
            return false
        }
        return found
    }

    /// Names of the columns on `table`, lowercased. Empty if the table
    /// doesn't exist.
    private static func tableColumns(db: OpaquePointer?, table: String) -> Set<String> {
        var out: Set<String> = []
        do {
            try forEachRow(
                db: db,
                sql: "PRAGMA table_info(\(table));"
            ) { stmt in
                if let name = textColumn(stmt, 1) {
                    out.insert(name.lowercased())
                }
            }
        } catch {
            return []
        }
        return out
    }

    // MARK: - Join tables

    /// Discover a two-column join table whose column names contain
    /// `leftColHint` and `rightColHint` (e.g. "BINS" and "TAGS") and
    /// read `(left, right)` pairs from it. SwiftData numbers these
    /// tables like `Z_<binEnt>TAGS` with columns `Z_<binEnt>BINS` and
    /// `Z_<tagEnt>TAGS` — the numbers shift as the model set changes
    /// across schema versions, so we locate by column-name shape
    /// instead of hard-coding the numbers.
    private static func readJoinTableByColumns(
        db: OpaquePointer?,
        leftColHint: String,
        rightColHint: String
    ) throws -> [(Int64, Int64)] {
        var tableNames: [String] = []
        try forEachRow(
            db: db,
            sql: "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'Z_%';"
        ) { stmt in
            if let name = textColumn(stmt, 0) { tableNames.append(name) }
        }

        // SwiftData names the second column of a join that collides on
        // the same side `<hint>1`, so match a trailing digit too.
        func matches(_ col: String, _ hint: String) -> Bool {
            var trimmed = col
            while let last = trimmed.last, last.isNumber { trimmed.removeLast() }
            return trimmed.hasSuffix(hint.lowercased())
        }
        for table in tableNames {
            let cols = tableColumns(db: db, table: table).sorted()
            guard cols.count == 2 else { continue }
            let left = cols.first { matches($0, leftColHint) }
            let right = cols.first { matches($0, rightColHint) && $0 != left }
            guard let left, let right else { continue }
            var pairs: [(Int64, Int64)] = []
            try forEachRow(
                db: db,
                sql: "SELECT \(left), \(right) FROM \(table);"
            ) { stmt in
                pairs.append((sqlite3_column_int64(stmt, 0), sqlite3_column_int64(stmt, 1)))
            }
            if !pairs.isEmpty { return pairs }
        }
        return []
    }

    private static func readJoinTable(
        db: OpaquePointer?,
        table: String,
        leftCol: String,
        rightCol: String
    ) throws -> [(Int64, Int64)] {
        var pairs: [(Int64, Int64)] = []
        let sql = "SELECT \(leftCol), \(rightCol) FROM \(table);"
        do {
            try forEachRow(db: db, sql: sql) { stmt in
                pairs.append((sqlite3_column_int64(stmt, 0), sqlite3_column_int64(stmt, 1)))
            }
        } catch LegacySqliteExtractorError.prepareFailed {
            // Join tables only exist when there's at least one link;
            // empty stores legitimately don't have them.
            return []
        }
        return pairs
    }

    // MARK: - Column readers (sqlite primitives)

    private static func textColumn(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cString = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cString)
    }

    private static func nullableInt64Column(_ stmt: OpaquePointer?, _ idx: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, idx)
    }

    private static func nullableIntColumn(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? {
        nullableInt64Column(stmt, idx).map(Int.init)
    }

    private static func nullableDoubleColumn(_ stmt: OpaquePointer?, _ idx: Int32) -> Double? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, idx)
    }

    /// Core Data stores TIMESTAMP columns as seconds since 2001-01-01
    /// (NSDate reference date). Convert via `Date(timeIntervalSinceReferenceDate:)`.
    private static func dateColumn(_ stmt: OpaquePointer?, _ idx: Int32) -> Date? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        let seconds = sqlite3_column_double(stmt, idx)
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// Read a BLOB column. Returns the raw bytes or nil on NULL.
    private static func rawBlob(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard sqlite3_column_type(stmt, idx) == SQLITE_BLOB else { return nil }
        let size = sqlite3_column_bytes(stmt, idx)
        guard size > 0, let ptr = sqlite3_column_blob(stmt, idx) else { return nil }
        return Data(bytes: ptr, count: Int(size))
    }

    // MARK: - Blob decoders

    /// Decode a BLOB column expected to contain a single `Data` value
    /// (e.g. `Bin.locationPhoto`, `ItemInstance.lastLocationPhoto`).
    /// SwiftData wraps these in an NSKeyedArchiver envelope where the
    /// root object is the raw NSData itself (no nested Codable layer
    /// since `Data` isn't Codable beyond identity here).
    private static func decodeBlobAsData(
        _ stmt: OpaquePointer?,
        _ idx: Int32,
        externalData: URL
    ) -> Data? {
        guard let raw = rawBlob(stmt, idx) else { return nil }

        let allowedClasses: [AnyClass] = [NSData.self, NSString.self, NSNumber.self, NSDictionary.self]
        if let unarchived = try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: allowedClasses,
            from: raw
        ) {
            if let dataValue = unarchived as? Data {
                return dataValue
            }
            if let dict = unarchived as? NSDictionary {
                // External-storage reference (TODO when we see one).
                if let firstValue = dict.allValues.first as? String {
                    let extURL = externalData.appendingPathComponent(firstValue)
                    if FileManager.default.fileExists(atPath: extURL.path) {
                        return try? Data(contentsOf: extURL)
                    }
                }
                print("LegacySqliteExtractor: unrecognized NSKeyedArchiver dict for Data column at \(idx); keys: \(dict.allKeys)")
                return nil
            }
        }
        return raw
    }

    /// Decode a BLOB column expected to contain `[Data]` (e.g. `Item.photos`).
    private static func decodeBlobAsDataArray(
        _ stmt: OpaquePointer?,
        _ idx: Int32,
        externalData: URL
    ) -> [Data] {
        guard let raw = rawBlob(stmt, idx) else { return [] }

        // SwiftData wraps `[Data] @Attribute(.externalStorage)` columns
        // in an NSKeyedArchiver envelope. Discovery showed the keyed
        // archive contains an NSArray of NSData. Use the modern
        // unarchiver API which auto-discovers the root object.
        let allowedClasses: [AnyClass] = [NSArray.self, NSData.self, NSString.self, NSNumber.self]
        do {
            if let unarchived = try NSKeyedUnarchiver.unarchivedObject(
                ofClasses: allowedClasses,
                from: raw
            ) {
                if let array = unarchived as? [Data] {
                    return array
                }
                if let nsArray = unarchived as? NSArray {
                    return nsArray.compactMap { $0 as? Data }
                }
                // SwiftData wraps `[Data]` columns by encoding the
                // array's bytes into a single NSData first, then keyed-
                // archiving that. Unwrap by re-parsing the inner Data
                // as a plist `[Data]`.
                if let inner = unarchived as? Data {
                    // SwiftData Codable encoding: `[Data]` becomes a
                    // JSON array of base64 strings, then keyed-archived
                    // as a single Data. JSONDecoder handles base64 →
                    // Data automatically.
                    if let array = try? JSONDecoder().decode([Data].self, from: inner) {
                        return array
                    }
                }
                print("LegacySqliteExtractor: unarchived [Data] column at \(idx) was \(type(of: unarchived)), not [Data]/NSArray")
            }
        } catch {
            print("LegacySqliteExtractor: NSKeyedUnarchiver failed for [Data] column at \(idx): \(error)")
        }

        // Fallback: maybe the column is a plain plist `[Data]` (some
        // future SwiftData version, or non-externalStorage arrays).
        if let parsed = try? PropertyListSerialization.propertyList(
            from: raw, options: [], format: nil
        ),
           let array = parsed as? [Data] {
            return array
        }

        return []
    }

    /// SwiftData encodes Codable non-`@Model` values in BLOB columns
    /// as: NSKeyedArchive(envelope) → inner Data → JSON-encoded value.
    /// Unwraps both layers and decodes as `T`.
    private static func decodeCodableBlob<T: Decodable>(
        _ stmt: OpaquePointer?,
        _ idx: Int32,
        as type: T.Type,
        decoder: JSONDecoder = JSONDecoder()
    ) -> T? {
        guard let raw = rawBlob(stmt, idx) else { return nil }
        let allowed: [AnyClass] = [NSData.self, NSString.self, NSNumber.self]
        guard let unarchived = try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: allowed, from: raw
        ),
              let inner = unarchived as? Data
        else {
            // Maybe the column isn't keyed-archived (older stores?).
            // Try direct JSON decode against the raw bytes.
            return try? decoder.decode(T.self, from: raw)
        }
        return try? decoder.decode(T.self, from: inner)
    }

    private static func decodeCustomNutritionRows(
        _ stmt: OpaquePointer?,
        _ idx: Int32
    ) -> [CustomNutritionRow]? {
        decodeCodableBlob(stmt, idx, as: [CustomNutritionRow].self)
    }

    /// `instanceQRDates: [String: Date]` uses Swift's default Date
    /// encoding (seconds since 2001) so no custom date strategy needed.
    private static func decodeInstanceQRDates(
        _ stmt: OpaquePointer?,
        _ idx: Int32
    ) -> [String: Date] {
        decodeCodableBlob(stmt, idx, as: [String: Date].self) ?? [:]
    }

    /// Build a `NutritionFacts` from the inlined Item columns. Returns
    /// nil when every nutrition column is NULL (no facts attached).
    private static func decodeNutritionFacts(
        stmt: OpaquePointer?,
        servingSizeIdx: Int32, servingsPerContainerIdx: Int32,
        caloriesIdx: Int32, totalFatIdx: Int32, satFatIdx: Int32,
        transFatIdx: Int32, cholIdx: Int32, sodiumIdx: Int32,
        carbsIdx: Int32, fiberIdx: Int32, sugarsIdx: Int32,
        addedSugarsIdx: Int32, proteinIdx: Int32
    ) -> NutritionFacts? {
        let servingSize = textColumn(stmt, servingSizeIdx)
        let servingsPerContainer = textColumn(stmt, servingsPerContainerIdx)
        let calories = nullableIntColumn(stmt, caloriesIdx)
        let totalFat = nullableDoubleColumn(stmt, totalFatIdx)
        let satFat = nullableDoubleColumn(stmt, satFatIdx)
        let transFat = nullableDoubleColumn(stmt, transFatIdx)
        let chol = nullableDoubleColumn(stmt, cholIdx)
        let sodium = nullableDoubleColumn(stmt, sodiumIdx)
        let carbs = nullableDoubleColumn(stmt, carbsIdx)
        let fiber = nullableDoubleColumn(stmt, fiberIdx)
        let sugars = nullableDoubleColumn(stmt, sugarsIdx)
        let addedSugars = nullableDoubleColumn(stmt, addedSugarsIdx)
        let protein = nullableDoubleColumn(stmt, proteinIdx)

        let allNil = servingSize == nil && servingsPerContainer == nil
            && calories == nil && totalFat == nil && satFat == nil
            && transFat == nil && chol == nil && sodium == nil
            && carbs == nil && fiber == nil && sugars == nil
            && addedSugars == nil && protein == nil
        if allNil { return nil }

        return NutritionFacts(
            servingSize: servingSize,
            servingsPerContainer: servingsPerContainer,
            calories: calories,
            totalFatGrams: totalFat,
            saturatedFatGrams: satFat,
            transFatGrams: transFat,
            cholesterolMg: chol,
            sodiumMg: sodium,
            totalCarbohydrateGrams: carbs,
            dietaryFiberGrams: fiber,
            totalSugarsGrams: sugars,
            addedSugarsGrams: addedSugars,
            proteinGrams: protein
        )
    }

    // MARK: - Statement loop

    /// Prepare `sql`, step every row, calling `body` with the live
    /// statement pointer. Finalizes on exit.
    private static func forEachRow(
        db: OpaquePointer?,
        sql: String,
        body: (OpaquePointer?) -> Void
    ) throws {
        var stmt: OpaquePointer?
        let prep = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prep == SQLITE_OK else {
            sqlite3_finalize(stmt)
            throw LegacySqliteExtractorError.prepareFailed(sql, prep)
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            body(stmt)
        }
    }
}
