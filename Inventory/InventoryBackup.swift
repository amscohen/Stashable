//
//  InventoryBackup.swift
//  Inventory
//
//  Portable export/import for the full inventory. Produces a single JSON
//  file (`.inventorybackup.json`) with every Item (including FoodItem
//  subclass data), Bin, Tag, ItemInstance row, and CustomUnit; photos
//  are embedded as base64. Relationships are preserved via synthetic
//  integer IDs assigned at export time — SwiftData's
//  `persistentModelID` is not stable across imports, so we deliberately
//  don't use it.
//
//  Versioning: bump `InventoryBackup.currentSchemaVersion` when the DTO
//  shape changes in a non-additive way. Adding a new optional field
//  does NOT require a bump. Removing or renaming one does.
//
//    v1 — original format. `itemBinStorages` carried per-unit data via
//          `quantityInBin` + `instanceQRDates` map.
//    v2 — first-class `itemInstances` and `customUnits` arrays. `Item`
//          carries `defaultMeasurement`. v1 files still import: their
//          storage rows are exploded into `ItemInstance`s during restore.
//    v3 — V5 schema fields: `Item.customNutritionRows` /
//          `shelfLifeYears`, `ItemInstance.expirationDate` /
//          `statusRaw` / `consumedDate`. v2 files still import — the
//          restore path lifts notes-marker meta via `ItemMetaMigrator`
//          and fills the new instance fields with safe defaults.
//
//  Post-V7, the live schema no longer has `ItemBinStorage` /
//  `Item.unallocatedQuantity` / `instanceQRDates`. The DTOs still
//  carry those fields for backward-compatible reads of older
//  backups; `export` always writes `itemBinStorages: []` and
//  `unallocatedQuantity: 0`. During `replaceAll`, legacy fields are
//  salvaged: `instanceQRDates` entries backfill
//  `ItemInstance.qrCode`, and non-empty `ItemBinStorage.notes` gets
//  appended to `Item.notes` with a `"\n\n[notes from <bin>]: …"`
//  prefix. See `InventorySchemaV7.swift` for the full migration
//  contract.
//

import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Wire format

/// Top-level envelope. Keep everything `Codable` with stable property names.
struct InventoryBackup: Codable {
    static let currentSchemaVersion = 3

    var schemaVersion: Int = InventoryBackup.currentSchemaVersion
    var exportedAt: Date
    /// Which `InventorySchemaV<N>` of the app's SwiftData schema produced this
    /// file. Informational; useful for audit and version-aware fixups.
    var appSchemaVersion: String
    var tags: [TagDTO]
    var bins: [BinDTO]
    var items: [ItemDTO]
    var itemBinStorages: [ItemBinStorageDTO]
    /// V2: per-physical-unit instances. Nil/missing on v1 files; the
    /// import path explodes `itemBinStorages` into instances when this
    /// is empty.
    var itemInstances: [ItemInstanceDTO]?
    /// V2: user-defined units. Nil/missing on v1 files.
    var customUnits: [CustomUnitDTO]?
}

struct TagDTO: Codable {
    var id: Int
    var name: String
    var color: String
    var timestamp: Date
}

struct BinDTO: Codable {
    var id: Int
    var kindRaw: String
    var name: String
    var identifier: String
    var location: String
    var locationPhotoBase64: String?
    var notes: String
    var timestamp: Date
    /// Synthetic reference to the parent Bin's `id`, or nil for top-level.
    var parentID: Int?
    var tagIDs: [Int]
}

enum ItemKindDTO: String, Codable {
    case item
    case foodItem
}

struct ItemDTO: Codable {
    var id: Int
    var kind: ItemKindDTO
    var name: String
    var barcode: String?
    var qrCode: String?
    var price: Double?
    var weight: String?
    var photosBase64: [String]
    var notes: String
    var unallocatedQuantity: Int
    var lastLocationPhotoBase64: String?
    var thumbnailIndex: Int
    var timestamp: Date
    /// User-editable "when added to inventory" date. Optional for
    /// backward compat with V1-era backup files (decoded as nil →
    /// falls back to `timestamp` on restore).
    var dateAdded: Date?
    var tagIDs: [Int]
    /// Populated only when `kind == .foodItem` on V3-era files; V4+
    /// can carry it on any item.
    var nutritionFacts: NutritionFacts?
    /// V2 backup format: SKU-level default measurement. Optional so v1
    /// files still decode.
    var defaultMeasurement: StashableMeasurement?
    /// V3 backup format (V5 schema): user-authored extra rows shown
    /// beneath the FDA panel. Optional for back-compat — a v2 file
    /// imports with `[]` here and the importer lifts any notes-marker
    /// meta via `ItemMetaMigrator`.
    var customNutritionRows: [CustomNutritionRow]?
    /// V3 backup format (V5 schema): default expected shelf life in
    /// years. Optional for back-compat — defaults to 1 on import for
    /// older files, with notes-marker lift overriding when present.
    var shelfLifeYears: Int?
}

struct ItemBinStorageDTO: Codable {
    var quantityInBin: Int
    var timestamp: Date
    /// User-editable "when this batch was added" date. Optional for
    /// backward compat; falls back to `timestamp` on restore.
    var dateAdded: Date?
    var notes: String
    var itemID: Int?
    var binID: Int?
    var instanceQRDates: [String: Date]
}

/// V2: a single physical unit. New backup format includes one of these
/// per `ItemInstance` row in the store. v1 backups don't carry these;
/// the importer synthesizes them from `ItemBinStorageDTO` rows.
struct ItemInstanceDTO: Codable {
    var id: Int
    var itemID: Int
    var binID: Int?
    var qrCode: String?
    var price: Double?
    var measurement: StashableMeasurement?
    var notes: String
    var dateAdded: Date
    var timestamp: Date
    var lastLocationPhotoBase64: String?
    /// V3 backup format (V5 schema): static expiration. Optional for
    /// back-compat — older files restore with the formula
    /// `dateAdded + parent.shelfLifeYears` filled in by the importer.
    var expirationDate: Date?
    /// V3 backup format (V5 schema): lifecycle marker. Optional —
    /// older files default to `.active`.
    var statusRaw: String?
    /// V3 backup format (V5 schema): when status flipped to `.consumed`.
    /// nil while still active.
    var consumedDate: Date?
}

/// V2: user-defined measurement unit.
struct CustomUnitDTO: Codable {
    var identifier: String
    var displayName: String
    var abbreviation: String
    var dimensionRaw: String
    var timestamp: Date
}

// MARK: - Errors

enum BackupError: LocalizedError {
    case unsupportedSchemaVersion(Int)
    case decodingFailed(String)
    case fileUnreadable

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "Backup file uses schema version \(v), which this version of the app can't read. Update the app and try again."
        case .decodingFailed(let reason):
            return "Couldn't read the backup: \(reason)"
        case .fileUnreadable:
            return "Couldn't open the backup file."
        }
    }
}

// MARK: - Service

enum InventoryBackupService {
    /// Build an in-memory `InventoryBackup` from everything in `context`.
    /// Caller is responsible for encoding to JSON (see `encode(_:)`).
    static func export(from context: ModelContext) throws -> InventoryBackup {
        // FetchDescriptor<Item> returns FoodItem subclass instances too — SwiftData
        // queries are polymorphic by default, which is what we want here.
        let items = try context.fetch(FetchDescriptor<Item>())
        let bins = try context.fetch(FetchDescriptor<Bin>())
        let tags = try context.fetch(FetchDescriptor<Tag>())
        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        let customUnits = try context.fetch(FetchDescriptor<CustomUnit>())

        var itemIndex: [PersistentIdentifier: Int] = [:]
        var binIndex: [PersistentIdentifier: Int] = [:]
        var tagIndex: [PersistentIdentifier: Int] = [:]
        for (i, item) in items.enumerated() { itemIndex[item.persistentModelID] = i }
        for (i, bin) in bins.enumerated()   { binIndex[bin.persistentModelID]   = i }
        for (i, tag) in tags.enumerated()   { tagIndex[tag.persistentModelID]   = i }

        let tagDTOs = tags.enumerated().map { idx, tag in
            TagDTO(id: idx, name: tag.name, color: tag.color, timestamp: tag.timestamp)
        }

        let binDTOs = bins.enumerated().map { idx, bin in
            BinDTO(
                id: idx,
                kindRaw: bin.kindRaw,
                name: bin.name,
                identifier: bin.identifier,
                location: bin.location,
                locationPhotoBase64: bin.locationPhoto?.base64EncodedString(),
                notes: bin.notes,
                timestamp: bin.timestamp,
                parentID: bin.parent.flatMap { binIndex[$0.persistentModelID] },
                tagIDs: bin.tags.compactMap { tagIndex[$0.persistentModelID] }
            )
        }

        let itemDTOs = items.enumerated().map { idx, item -> ItemDTO in
            // `kind` discriminates which subclass to recreate on import
            // so the leaf-glyph visual treatment survives a round trip.
            // `nutritionFacts` lives on the base `Item` since V3 — read
            // it directly without subclass branching.
            let kind: ItemKindDTO = (item is FoodItem) ? .foodItem : .item
            return ItemDTO(
                id: idx,
                kind: kind,
                name: item.name,
                barcode: item.barcode,
                qrCode: item.qrCode,
                price: item.price,
                weight: item.weight,
                photosBase64: item.photos.map { $0.base64EncodedString() },
                notes: item.notes,
                unallocatedQuantity: 0,
                lastLocationPhotoBase64: item.lastLocationPhoto?.base64EncodedString(),
                thumbnailIndex: item.thumbnailIndex,
                timestamp: item.timestamp,
                dateAdded: item.dateAdded,
                tagIDs: item.tags.compactMap { tagIndex[$0.persistentModelID] },
                nutritionFacts: item.nutritionFacts,
                defaultMeasurement: item.defaultMeasurement,
                customNutritionRows: item.customNutritionRows,
                shelfLifeYears: item.shelfLifeYears
            )
        }

        // V7 no longer stores `ItemBinStorage` rows. Backup DTOs keep
        // the field for backward-shape compat (older readers still
        // decode files produced by this build).
        let storageDTOs: [ItemBinStorageDTO] = []

        let instanceDTOs = instances.enumerated().map { idx, inst in
            ItemInstanceDTO(
                id: idx,
                itemID: inst.item.flatMap { itemIndex[$0.persistentModelID] } ?? -1,
                binID: inst.bin.flatMap { binIndex[$0.persistentModelID] },
                qrCode: inst.qrCode,
                price: inst.price,
                measurement: inst.measurement,
                notes: inst.notes,
                dateAdded: inst.dateAdded,
                timestamp: inst.timestamp,
                lastLocationPhotoBase64: inst.lastLocationPhoto?.base64EncodedString(),
                expirationDate: inst.expirationDate,
                statusRaw: inst.statusRaw,
                consumedDate: inst.consumedDate
            )
        }
        // Drop any instance whose parent item couldn't be resolved.
        // Should never happen post-V4 (cascade rules ensure no orphans),
        // but defensive: emitting an instance with itemID == -1 would
        // crash the importer.
        let validInstances = instanceDTOs.filter { $0.itemID >= 0 }

        let customUnitDTOs = customUnits.map {
            CustomUnitDTO(
                identifier: $0.identifier,
                displayName: $0.displayName,
                abbreviation: $0.abbreviation,
                dimensionRaw: $0.dimensionRaw,
                timestamp: $0.timestamp
            )
        }

        return InventoryBackup(
            exportedAt: Date(),
            appSchemaVersion: "InventorySchemaV7",
            tags: tagDTOs,
            bins: binDTOs,
            items: itemDTOs,
            itemBinStorages: storageDTOs,
            itemInstances: validInstances,
            customUnits: customUnitDTOs
        )
    }


    /// Replace the entire contents of `context` with `backup`.
    /// Destructive: all existing model rows are deleted before
    /// insertion. Caller MUST confirm with the user first.
    static func replaceAll(with backup: InventoryBackup, in context: ModelContext) throws {
        guard backup.schemaVersion <= InventoryBackup.currentSchemaVersion else {
            throw BackupError.unsupportedSchemaVersion(backup.schemaVersion)
        }

        // Delete in dependency order. Children first (instances and
        // storage rows) so their cascades don't churn during parent
        // deletion. Custom units are independent — order doesn't matter.
        try deleteAll(ItemInstance.self, from: context)
        try deleteAll(Item.self, from: context)
        try deleteAll(Bin.self, from: context)
        try deleteAll(Tag.self, from: context)
        try deleteAll(CustomUnit.self, from: context)
        try context.save()

        // Tags first — bins and items reference them.
        var tagByID: [Int: Tag] = [:]
        for dto in backup.tags {
            let tag = Tag(name: dto.name, color: dto.color)
            tag.timestamp = dto.timestamp
            context.insert(tag)
            tagByID[dto.id] = tag
        }

        // Bins: create every bin first (without parent), then wire parents in
        // a second pass so forward references resolve regardless of DTO order.
        var binByID: [Int: Bin] = [:]
        for dto in backup.bins {
            let bin = Bin(
                kind: StorageKind(rawValue: dto.kindRaw) ?? .bin,
                name: dto.name,
                identifier: dto.identifier,
                location: dto.location,
                notes: dto.notes
            )
            bin.locationPhoto = dto.locationPhotoBase64.flatMap { Data(base64Encoded: $0) }
            bin.timestamp = dto.timestamp
            bin.tags = dto.tagIDs.compactMap { tagByID[$0] }
            context.insert(bin)
            binByID[dto.id] = bin
        }
        for dto in backup.bins {
            guard let bin = binByID[dto.id],
                  let parentID = dto.parentID,
                  let parent = binByID[parentID] else { continue }
            bin.parent = parent
        }

        // Items (including FoodItem subclass when `kind == .foodItem`).
        // V4: do NOT pass `quantity:` — `Item.init` no longer seeds the
        // legacy field, and the helper would assert in DEBUG. Quantity
        // is reconstructed below alongside instance creation.
        var itemByID: [Int: Item] = [:]
        for dto in backup.items {
            let item: Item
            switch dto.kind {
            case .foodItem:
                item = FoodItem(
                    name: dto.name,
                    barcode: dto.barcode,
                    qrCode: dto.qrCode,
                    notes: dto.notes
                )
            case .item:
                item = Item(
                    name: dto.name,
                    barcode: dto.barcode,
                    qrCode: dto.qrCode,
                    notes: dto.notes
                )
            }
            item.nutritionFacts = dto.nutritionFacts
            item.price = dto.price
            item.weight = dto.weight
            item.photos = dto.photosBase64.compactMap { Data(base64Encoded: $0) }
            item.lastLocationPhoto = dto.lastLocationPhotoBase64.flatMap { Data(base64Encoded: $0) }
            item.thumbnailIndex = dto.thumbnailIndex
            item.timestamp = dto.timestamp
            // Pre-V2 backups don't carry dateAdded — fall back to timestamp
            // so legacy files don't all restore with today's date.
            item.dateAdded = dto.dateAdded ?? dto.timestamp
            item.tags = dto.tagIDs.compactMap { tagByID[$0] }

            // V2 fields with v1 fallback: parse `weight` string into a
            // structured measurement when no defaultMeasurement was
            // exported. Mirror the V3→V4 migration's behavior.
            if let m = dto.defaultMeasurement {
                item.defaultMeasurement = m
            } else if let raw = dto.weight, !raw.isEmpty,
                      let parsed = MeasurementParser.parse(raw) {
                item.defaultMeasurement = parsed
            }

            // `dto.unallocatedQuantity` is legacy bookkeeping that's
            // no longer live — V7 drops `Item.unallocatedQuantity`.
            // The matching ItemInstance rows are created below (either
            // from explicit DTOs or synthesized from legacy storages).

            // V3 fields with v2 fallback. v3 backups carry the V5
            // attributes directly. v2 backups predate them — lift any
            // notes-marker meta into the new attributes and strip it
            // from the user-visible notes so a re-export is clean.
            if let rows = dto.customNutritionRows, let shelf = dto.shelfLifeYears {
                item.customNutritionRows = rows
                item.shelfLifeYears = shelf
            } else {
                let lifted = ItemMetaMigrator.parse(notes: item.notes)
                item.customNutritionRows = lifted.customRows
                item.shelfLifeYears = lifted.shelfLifeYears
                item.notes = lifted.strippedNotes
            }

            context.insert(item)
            itemByID[dto.id] = item
        }

        // `backup.itemBinStorages` carries legacy per-bin bookkeeping
        // that V7 dropped. The qrCode-salvage pass below reads it; we
        // do not materialize `ItemBinStorage` rows.

        // Instance rows. Two paths:
        //   v2 → restore from explicit DTOs.
        //   v1 → synthesize from ItemBinStorage data + Item.unallocatedQuantity,
        //        same logic as the V3→V4 SwiftData migration. Without
        //        this, a v1 backup would restore with empty `instances`
        //        and trip the launch-time consistency assertion.
        if let dtoList = backup.itemInstances, !dtoList.isEmpty {
            restoreInstances(from: dtoList, itemByID: itemByID, binByID: binByID, in: context)
        } else {
            synthesizeInstancesFromLegacy(
                items: backup.items,
                storages: backup.itemBinStorages,
                itemByID: itemByID,
                binByID: binByID,
                in: context
            )
        }

        // V7 salvage: drain the per-storage legacy fields that V7 drops
        // (`instanceQRDates`, `notes`) into their instance-side homes
        // so a V6 backup read on V7 doesn't silently lose data.
        //   • instanceQRDates[qr] → ItemInstance.qrCode on an active
        //     unit of the same (item, bin) whose qrCode is still nil.
        //   • Non-empty storage.notes → appended to Item.notes with a
        //     `"\n\n[notes from <binName>]: …"` prefix.
        // Called for every backup shape; on v1 files, where
        // `synthesizeInstancesFromLegacy` already assigned those QRs
        // to fresh labeled instances, the per-storage pass skips QRs
        // already present on any instance of the item so we don't
        // duplicate them onto the unlabeled companions.
        salvageLegacyStorageData(
            storages: backup.itemBinStorages,
            itemByID: itemByID,
            binByID: binByID
        )

        // Custom units (v2 only).
        if let units = backup.customUnits {
            for dto in units {
                let unit = CustomUnit(
                    identifier: dto.identifier,
                    displayName: dto.displayName,
                    abbreviation: dto.abbreviation,
                    dimension: MeasurementDimension(rawValue: dto.dimensionRaw) ?? .other
                )
                unit.timestamp = dto.timestamp
                context.insert(unit)
            }
        }

        try context.save()
    }

    /// Restore explicit V2/V3 instance DTOs. V3 backups carry the V5
    /// fields (`expirationDate`, `statusRaw`, `consumedDate`) directly;
    /// V2 backups predate them — fall back to formula-computed
    /// expiration and `.active` status.
    private static func restoreInstances(
        from dtos: [ItemInstanceDTO],
        itemByID: [Int: Item],
        binByID: [Int: Bin],
        in context: ModelContext
    ) {
        for dto in dtos {
            guard let item = itemByID[dto.itemID] else { continue }
            let bin = dto.binID.flatMap { binByID[$0] }
            // Use the DTO's expirationDate when present; otherwise
            // compute from the parent's shelf life so V2 imports still
            // populate the new stored attribute.
            let resolvedExp = dto.expirationDate
                ?? Calendar.current.date(byAdding: .year, value: item.shelfLifeYears, to: dto.dateAdded)
            let inst = ItemInstance(
                item: item,
                bin: bin,
                qrCode: dto.qrCode,
                price: dto.price,
                measurement: dto.measurement,
                notes: dto.notes,
                dateAdded: dto.dateAdded,
                expirationDate: resolvedExp
            )
            inst.timestamp = dto.timestamp
            inst.lastLocationPhoto = dto.lastLocationPhotoBase64
                .flatMap { Data(base64Encoded: $0) }
            inst.statusRaw = dto.statusRaw ?? ItemInstanceStatus.active.rawValue
            inst.consumedDate = dto.consumedDate
            context.insert(inst)
        }
    }

    /// V1 import compatibility: build `ItemInstance` rows out of legacy
    /// per-storage `quantityInBin` + `instanceQRDates` data so the
    /// restored store passes the dual-write consistency check. Mirror
    /// of `InventoryMigrationPlan.migrateV3toV4` but on backup DTOs.
    private static func synthesizeInstancesFromLegacy(
        items: [ItemDTO],
        storages: [ItemBinStorageDTO],
        itemByID: [Int: Item],
        binByID: [Int: Bin],
        in context: ModelContext
    ) {
        // Per-storage explosion.
        for dto in storages {
            guard let itemID = dto.itemID, let item = itemByID[itemID] else { continue }
            let bin = dto.binID.flatMap { binByID[$0] }

            // Labeled units: one instance per (qr, date) pair.
            for (qr, date) in dto.instanceQRDates {
                let inst = ItemInstance(
                    item: item,
                    bin: bin,
                    qrCode: qr,
                    notes: dto.notes,
                    dateAdded: date
                )
                context.insert(inst)
            }
            // Unlabeled units: fill the gap.
            let unlabeled = max(0, dto.quantityInBin - dto.instanceQRDates.count)
            for _ in 0..<unlabeled {
                let inst = ItemInstance(
                    item: item,
                    bin: bin,
                    notes: dto.notes,
                    dateAdded: dto.dateAdded ?? dto.timestamp
                )
                context.insert(inst)
            }
        }

        // Per-item unallocated explosion. Carry a legacy `Item.qrCode`
        // onto the first unallocated instance so scan-to-consume keeps
        // working through the legacy fallback path.
        for dto in items {
            guard dto.unallocatedQuantity > 0,
                  let item = itemByID[dto.id] else { continue }
            for i in 0..<dto.unallocatedQuantity {
                let inst = ItemInstance(
                    item: item,
                    bin: nil,
                    qrCode: (i == 0) ? dto.qrCode : nil,
                    dateAdded: dto.dateAdded ?? dto.timestamp
                )
                context.insert(inst)
            }
        }
    }

    /// Salvage data that lives on `ItemBinStorage` in legacy (V6-and-earlier)
    /// backup shapes but has no home in V7:
    ///   • `instanceQRDates[qr]` is backfilled onto the first active
    ///     instance of the same (item, bin) whose `qrCode` is still nil.
    ///     If the map holds more entries than there are candidates,
    ///     the extras are dropped — the user had QRs for units that
    ///     don't exist, so there's nothing live to attach them to.
    ///   • A non-empty `storage.notes` is appended to the parent
    ///     `Item.notes` with a `"\n\n[notes from <binName>]: …"`
    ///     prefix. The bin name is "Unallocated" when the storage row
    ///     has no bin.
    private static func salvageLegacyStorageData(
        storages: [ItemBinStorageDTO],
        itemByID: [Int: Item],
        binByID: [Int: Bin]
    ) {
        for dto in storages {
            guard let itemID = dto.itemID, let item = itemByID[itemID] else { continue }
            let bin = dto.binID.flatMap { binByID[$0] }

            if !dto.instanceQRDates.isEmpty {
                let binRef = bin
                // QRs already attached somewhere on this item — usually
                // by `synthesizeInstancesFromLegacy` on a v1 backup —
                // must not be re-assigned, or BarcodeResolver sees two
                // instances with the same qrCode and returns an
                // arbitrary match.
                let alreadyAssigned = Set(item.instances.compactMap(\.qrCode))
                let candidates = item.instances.filter { inst in
                    guard inst.statusRaw == ItemInstanceStatus.active.rawValue else { return false }
                    return inst.bin === binRef
                }
                var unclaimedQRs = dto.instanceQRDates.keys.filter { !alreadyAssigned.contains($0) }
                for inst in candidates where inst.qrCode == nil {
                    guard !unclaimedQRs.isEmpty else { break }
                    inst.qrCode = unclaimedQRs.removeFirst()
                }
            }

            let trimmed = dto.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let binName = bin?.name ?? "Unallocated"
                item.notes += "\n\n[notes from \(binName)]: \(trimmed)"
            }
        }
    }

    /// Encoder used for both serialization on export and filename hashing.
    /// ISO-8601 dates make the file human-auditable.
    static func encode(_ backup: InventoryBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    static func decode(_ data: Data) throws -> InventoryBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(InventoryBackup.self, from: data)
        } catch {
            throw BackupError.decodingFailed(error.localizedDescription)
        }
    }

    private static func deleteAll<T: PersistentModel>(_ type: T.Type, from context: ModelContext) throws {
        let all = try context.fetch(FetchDescriptor<T>())
        for obj in all { context.delete(obj) }
    }
}

// MARK: - FileDocument wrapper (for SwiftUI fileExporter)

struct InventoryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    static var writableContentTypes: [UTType] { [.json] }

    var backup: InventoryBackup

    init(backup: InventoryBackup) {
        self.backup = backup
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw BackupError.fileUnreadable
        }
        self.backup = try InventoryBackupService.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = try InventoryBackupService.encode(backup)
        return FileWrapper(regularFileWithContents: data)
    }
}
