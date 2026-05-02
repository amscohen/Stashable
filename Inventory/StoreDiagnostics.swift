//
//  StoreDiagnostics.swift
//  Inventory
//
//  Read-only inspection of the on-disk SwiftData/Core Data store.
//  Used to verify the actual on-disk shape before making schema
//  changes — answers the question "did SwiftData's lightweight
//  migration actually update the on-disk hash, or is it still at the
//  prior version?" without writing anything.
//
//  Implementation: opens the SQLite file directly, reads the
//  `Z_METADATA.Z_PLIST` blob (where Core Data stashes
//  NSStoreModelVersionIdentifiers + NSStoreModelVersionHashes), and
//  decodes as a property list. No SwiftData container is touched.
//

import Foundation
import SQLite3

enum StoreDiagnostics {
    /// One snapshot of the on-disk store's metadata. All fields are
    /// safe to display in UI; the per-entity hash is base64 so it can
    /// be eyeballed and copy-pasted.
    struct Report {
        let storeURL: URL
        let storeExists: Bool
        let fileSizeBytes: Int64?
        /// `NSStoreModelVersionIdentifiers` — Core Data's array of
        /// human-readable version strings the store was last written
        /// with (e.g. `["4.0.0"]`). Empty when missing/unreadable.
        let versionIdentifiers: [String]
        /// `NSStoreModelVersionHashes` — entity name → 32-byte SHA-256
        /// digest of the entity's shape at write time. Mismatch with
        /// the in-memory schema's hashes means SwiftData has to
        /// migrate (lightweight or custom) before opening.
        let entityHashesBase64: [String: String]
        /// SwiftData's tables follow the `Z<NAME>` convention
        /// (ZITEM, ZBIN, …). Listing them lets us confirm what
        /// entities exist on disk.
        let tableNames: [String]
        /// Free-form note describing where the read failed if the
        /// blob couldn't be parsed.
        let issue: String?
    }

    /// Inspect the store at `storeURL`. Never throws — returns a
    /// best-effort `Report` with an `issue` string when something
    /// can't be read.
    static func inspect(at storeURL: URL) -> Report {
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeURL.path) else {
            return Report(
                storeURL: storeURL,
                storeExists: false,
                fileSizeBytes: nil,
                versionIdentifiers: [],
                entityHashesBase64: [:],
                tableNames: [],
                issue: nil
            )
        }

        let size = (try? fm.attributesOfItem(atPath: storeURL.path)[.size]) as? Int64

        var db: OpaquePointer?
        guard sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return Report(
                storeURL: storeURL,
                storeExists: true,
                fileSizeBytes: size,
                versionIdentifiers: [],
                entityHashesBase64: [:],
                tableNames: [],
                issue: "sqlite3_open_v2 failed"
            )
        }
        defer { sqlite3_close(db) }

        let tables = readTableNames(db: db)

        guard tables.contains("Z_METADATA") else {
            return Report(
                storeURL: storeURL,
                storeExists: true,
                fileSizeBytes: size,
                versionIdentifiers: [],
                entityHashesBase64: [:],
                tableNames: tables,
                issue: "Z_METADATA table missing — store may not be SwiftData/Core Data"
            )
        }

        let plistData: Data?
        do {
            plistData = try readMetadataPList(db: db)
        } catch {
            return Report(
                storeURL: storeURL,
                storeExists: true,
                fileSizeBytes: size,
                versionIdentifiers: [],
                entityHashesBase64: [:],
                tableNames: tables,
                issue: "Reading Z_METADATA.Z_PLIST failed: \(error.localizedDescription)"
            )
        }

        guard let plistData,
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
              ) as? [String: Any]
        else {
            return Report(
                storeURL: storeURL,
                storeExists: true,
                fileSizeBytes: size,
                versionIdentifiers: [],
                entityHashesBase64: [:],
                tableNames: tables,
                issue: "Z_METADATA.Z_PLIST blob isn't a parseable plist dictionary"
            )
        }

        let identifiers = (plist["NSStoreModelVersionIdentifiers"] as? [String]) ?? []
        let hashes = (plist["NSStoreModelVersionHashes"] as? [String: Data]) ?? [:]
        let hashStrings = hashes.mapValues { $0.base64EncodedString() }

        return Report(
            storeURL: storeURL,
            storeExists: true,
            fileSizeBytes: size,
            versionIdentifiers: identifiers,
            entityHashesBase64: hashStrings,
            tableNames: tables,
            issue: nil
        )
    }

    // MARK: - SQLite helpers

    private static func readTableNames(db: OpaquePointer?) -> [String] {
        var stmt: OpaquePointer?
        let sql = "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cString = sqlite3_column_text(stmt, 0) {
                names.append(String(cString: cString))
            }
        }
        return names
    }

    private struct PListReadError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private static func readMetadataPList(db: OpaquePointer?) throws -> Data? {
        var stmt: OpaquePointer?
        let sql = "SELECT Z_PLIST FROM Z_METADATA LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw PListReadError(reason: "prepare failed")
        }
        defer { sqlite3_finalize(stmt) }

        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step == SQLITE_DONE { return nil }
            throw PListReadError(reason: "step returned \(step)")
        }

        let len = sqlite3_column_bytes(stmt, 0)
        guard len > 0, let blob = sqlite3_column_blob(stmt, 0) else { return nil }
        return Data(bytes: blob, count: Int(len))
    }
}
