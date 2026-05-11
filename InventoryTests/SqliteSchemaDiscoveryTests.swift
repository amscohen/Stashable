//
//  SqliteSchemaDiscoveryTests.swift
//  InventoryTests
//
//  Discovery harness — NOT a real test. Spins up a V5 SwiftData store
//  with one row of every entity type, then dumps the resulting SQLite
//  schema + a sample row per table to stdout. Used during V6 extractor
//  development to confirm SwiftData's actual column naming convention
//  before writing read code that depends on it.
//
//  This file should be deleted (or its single test marked .disabled)
//  once the extractor is locked in. Kept around now because re-running
//  it on a future iOS may surface column changes worth knowing about.
//

import Foundation
import Testing
import SwiftData
import SQLite3
@testable import Stashable

/// Disabled by default — this is a developer harness, not a regression
/// test. Run it on demand by exporting `RUN_SCHEMA_DISCOVERY=1` before
/// `xcodebuild test`. Keeping it gated saves ~25s on every full test
/// run and prevents accidental dumps cluttering CI logs.
@Suite(
    "V5 SQLite schema discovery",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RUN_SCHEMA_DISCOVERY"] != nil)
)
@MainActor
struct SqliteSchemaDiscoveryTests {

    @Test("Dump V5 SQLite schema + sample rows to stdout")
    func dumpSchemaAndSampleRows() throws {
        // 1. Build a V5 store on disk (not in-memory, so we can read
        // the file with raw sqlite3) populated with one of every entity.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v5-discovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("default.store")
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let config = ModelConfiguration(
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        // Populate one row per entity. Hit every interesting field so
        // we see how SwiftData stores codable, Data, Date, etc.
        let tag = Tag(name: "TestTag", color: "#FF0000")
        context.insert(tag)

        let bin = Bin(
            name: "TestBin",
            identifier: "BIN-1",
            location: "Shelf A",
            notes: "bin notes"
        )
        bin.locationPhoto = "binphoto".data(using: .utf8)
        bin.tags = [tag]
        context.insert(bin)

        let item = Item(
            name: "TestItem",
            barcode: "123",
            qrCode: "ITM-1",
            notes: "item notes"
        )
        item.defaultMeasurement = StashableMeasurement(value: 12, unitIdentifier: "oz")
        item.shelfLifeYears = 2
        item.customNutritionRows = [
            CustomNutritionRow(label: "Calcium", value: "200mg")
        ]
        item.photos = ["p1".data(using: .utf8)!, "p2".data(using: .utf8)!]
        item.lastLocationPhoto = "loc".data(using: .utf8)
        item.tags = [tag]
        item.currentBin = bin
        context.insert(item)

        let inst = ItemInstance(
            item: item,
            bin: bin,
            qrCode: "QR-1",
            price: 4.99,
            measurement: StashableMeasurement(value: 11.5, unitIdentifier: "oz"),
            notes: "inst notes"
        )
        inst.lastLocationPhoto = "instloc".data(using: .utf8)
        context.insert(inst)

        let unit = CustomUnit(
            identifier: "myunit",
            displayName: "MyUnit",
            abbreviation: "mu",
            dimension: .other
        )
        context.insert(unit)

        // Add a FoodItem to confirm inheritance is single-table-with-Z_ENT.
        if #available(iOS 26.0, *) {
            let food = FoodItem(name: "TestFood", barcode: "456")
            food.nutritionFacts = NutritionFacts(
                servingSize: "1 cup",
                servingsPerContainer: "8",
                calories: 150,
                totalFatGrams: 5,
                saturatedFatGrams: 1,
                transFatGrams: 0,
                cholesterolMg: 0,
                sodiumMg: 200,
                totalCarbohydrateGrams: 22,
                dietaryFiberGrams: 3,
                totalSugarsGrams: 8,
                addedSugarsGrams: 4,
                proteinGrams: 4
            )
            context.insert(food)
        }

        try context.save()
        // Force a SQLite checkpoint so the WAL contents are merged
        // into the main file before we read it.
        // (No public API for this; just close the container.)
        // Container scoping: end of method releases it; SQLite flushes.

        // 2. Read the SQLite directly and dump schema + sample rows.
        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil)
        try #require(openResult == SQLITE_OK, "sqlite3_open_v2 failed: \(openResult)")
        defer { sqlite3_close(db) }

        print("\n========== V5 SQLite schema discovery ==========")
        print("Store URL: \(storeURL.path)")

        // Dump tables
        let tables = queryStrings(
            db: db,
            sql: "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name;"
        )
        print("\nTables: \(tables.joined(separator: ", "))")

        // Dump entire Z_PRIMARYKEY first — small enough, and it's the
        // entity-discriminator catalog (Z_ENT integer → entity name).
        // Critical for FoodItem / Item discrimination.
        print("\n--- Z_PRIMARYKEY (entity catalog, all rows) ---")
        let pkRows = queryRows(db: db, sql: "SELECT Z_ENT, Z_NAME, Z_SUPER, Z_MAX FROM Z_PRIMARYKEY ORDER BY Z_ENT;")
        for row in pkRows {
            print("  Z_ENT=\(row[0] ?? "?") Z_NAME=\(row[1] ?? "?") Z_SUPER=\(row[2] ?? "?") Z_MAX=\(row[3] ?? "?")")
        }

        // FoodItem rows specifically — verify Z_ENT discrimination
        print("\n--- All ZITEM rows (Z_PK, Z_ENT, ZNAME) ---")
        let itemRows = queryRows(db: db, sql: "SELECT Z_PK, Z_ENT, ZNAME FROM ZITEM ORDER BY Z_PK;")
        for row in itemRows {
            print("  Z_PK=\(row[0] ?? "?") Z_ENT=\(row[1] ?? "?") ZNAME=\(row[2] ?? "?")")
        }

        // For each Z* table (SwiftData entity), dump CREATE TABLE +
        // first row. (PRAGMA table_info can't be prepared on iOS.)
        for table in tables where table.hasPrefix("Z") {
            print("\n--- Table: \(table) ---")
            let createSQL = queryStrings(
                db: db,
                sql: "SELECT sql FROM sqlite_master WHERE type='table' AND name='\(table)';"
            ).first ?? "(no CREATE statement)"
            print("Schema: \(createSQL)")
            // First row only — keep output bounded.
            let sampleRows = queryRows(db: db, sql: "SELECT * FROM \(table) LIMIT 1;")
            if let sample = sampleRows.first {
                print("Sample row (column index → value):")
                for (i, val) in sample.enumerated() {
                    let truncated = (val ?? "<NULL>").prefix(120)
                    print("  [\(i)] \(truncated)\(val.map { $0.count > 120 ? "..." : "" } ?? "")")
                }
            } else {
                print("(no rows)")
            }
        }

        // Dump _EXTERNAL_DATA contents — that's where photo blobs live
        let externalDataDir = storeURL
            .deletingLastPathComponent()
            .appendingPathComponent("_EXTERNAL_DATA")
        if FileManager.default.fileExists(atPath: externalDataDir.path) {
            print("\n--- _EXTERNAL_DATA contents ---")
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: externalDataDir.path)) ?? []
            for entry in contents {
                let entryURL = externalDataDir.appendingPathComponent(entry)
                let isDir = (try? entryURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    let subEntries = (try? FileManager.default.contentsOfDirectory(atPath: entryURL.path)) ?? []
                    print("  \(entry)/ — \(subEntries.count) entries: \(subEntries.prefix(3))")
                } else {
                    let size = (try? FileManager.default.attributesOfItem(atPath: entryURL.path)[.size]) as? Int64
                    print("  \(entry) — \(size ?? -1) bytes")
                }
            }
        }

        print("========== end discovery ==========\n")
    }

    // MARK: - sqlite helpers

    private func queryStrings(db: OpaquePointer?, sql: String) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cString = sqlite3_column_text(stmt, 0) {
                out.append(String(cString: cString))
            }
        }
        return out
    }

    /// Returns rows as [[String?]] — each cell is either a stringified
    /// value (TEXT/INTEGER/REAL) or nil (NULL/BLOB). BLOBs print as
    /// "<BLOB N bytes>" so the dump stays readable.
    private func queryRows(db: OpaquePointer?, sql: String) -> [[String?]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var out: [[String?]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let count = sqlite3_column_count(stmt)
            var row: [String?] = []
            for i in 0..<count {
                let colType = sqlite3_column_type(stmt, i)
                switch colType {
                case SQLITE_NULL:
                    row.append(nil)
                case SQLITE_INTEGER:
                    row.append(String(sqlite3_column_int64(stmt, i)))
                case SQLITE_FLOAT:
                    row.append(String(sqlite3_column_double(stmt, i)))
                case SQLITE_TEXT:
                    if let cString = sqlite3_column_text(stmt, i) {
                        row.append(String(cString: cString))
                    } else {
                        row.append(nil)
                    }
                case SQLITE_BLOB:
                    let size = sqlite3_column_bytes(stmt, i)
                    row.append("<BLOB \(size) bytes>")
                default:
                    row.append("<unknown type \(colType)>")
                }
            }
            out.append(row)
        }
        return out
    }
}
