//
//  MigrationV5toV6Tests.swift
//  InventoryTests
//
//  End-to-end coverage for `PersistenceLoader.migrateV5toV6IfNeeded`.
//  Each test redirects PersistenceLoader to a temp directory via
//  `overrideBaseDirectory`, populates a V5 store there (or doesn't,
//  for the fresh-install case), runs the migration, and verifies the
//  outcome.
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("V5 → V6 migration", .serialized)
@MainActor
struct MigrationV5toV6Tests {

    /// Per-test temp directory + cleanup. Sets/tears down the
    /// PersistenceLoader override so production paths read from here.
    private final class TempEnv {
        let dir: URL
        init() throws {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("v5tov6-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            PersistenceLoader.overrideBaseDirectory = dir
        }
        deinit {
            PersistenceLoader.overrideBaseDirectory = nil
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Build a populated V5 SQLite store under `PersistenceLoader.defaultStoreURL`.
    private func seedV5Store() throws {
        guard let storeURL = PersistenceLoader.defaultStoreURL else {
            throw NSError(domain: "test", code: 0)
        }
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let config = ModelConfiguration(
            schema: schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let bin = Bin(name: "Pantry", identifier: "BIN-1", location: "Kitchen", notes: "")
        context.insert(bin)
        let item = Item(name: "Beans", barcode: "100", qrCode: "ITM-1", notes: "")
        item.defaultMeasurement = StashableMeasurement(value: 12, unitIdentifier: "oz")
        item.shelfLifeYears = 3
        context.insert(item)
        InventoryMutations.add(count: 2, of: item, to: bin, in: context)
        try context.save()
    }

    @Test("Fresh install (no store on disk) writes the marker and returns")
    func freshInstallWritesMarker() throws {
        let env = try TempEnv()
        // No store seeded.

        try PersistenceLoader.migrateV5toV6IfNeeded()

        let marker = PersistenceLoader.v6MigrationMarkerURL
        #expect(marker != nil)
        if let marker {
            #expect(FileManager.default.fileExists(atPath: marker.path))
        }
        // No pre-v6 JSON should exist (nothing to extract).
        if let pre = PersistenceLoader.preV6MigrationJSONURL {
            #expect(!FileManager.default.fileExists(atPath: pre.path))
        }
        // Reference env so deinit fires only at end of test.
        _ = env
    }

    @Test("Marker present → no-op (no error, no side effects)")
    func markerPresentIsNoOp() throws {
        let env = try TempEnv()
        // Seed the store + write the marker, simulating a prior
        // successful migration.
        try seedV5Store()
        let marker = try #require(PersistenceLoader.v6MigrationMarkerURL)
        try Data("already migrated".utf8).write(to: marker)
        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        let preStoreSize = try FileManager.default.attributesOfItem(atPath: storeURL.path)[.size] as? Int

        try PersistenceLoader.migrateV5toV6IfNeeded()

        // Store untouched.
        let postStoreSize = try FileManager.default.attributesOfItem(atPath: storeURL.path)[.size] as? Int
        #expect(preStoreSize == postStoreSize)
        // Marker still has its original content (not rewritten).
        let content = try String(contentsOf: marker, encoding: .utf8)
        #expect(content == "already migrated")
        _ = env
    }

    @Test("V5 store with data migrates: marker written, V6 container opens with same data")
    func happyPath() throws {
        let env = try TempEnv()
        try seedV5Store()

        try PersistenceLoader.migrateV5toV6IfNeeded()

        // Marker exists.
        let marker = try #require(PersistenceLoader.v6MigrationMarkerURL)
        #expect(FileManager.default.fileExists(atPath: marker.path))

        // Pre-V6 JSON snapshot survives.
        let preURL = try #require(PersistenceLoader.preV6MigrationJSONURL)
        #expect(FileManager.default.fileExists(atPath: preURL.path))

        // Open V6 directly and verify data round-tripped.
        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        let v6Schema = Schema(versionedSchema: InventorySchemaV6.self)
        let v6Config = ModelConfiguration(
            schema: v6Schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none
        )
        let v6Container = try ModelContainer(for: v6Schema, configurations: [v6Config])
        let context = v6Container.mainContext

        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        let beans = try #require(items.first)
        #expect(beans.name == "Beans")
        #expect(beans.defaultMeasurement?.value == 12)
        #expect(beans.defaultMeasurement?.unitIdentifier == "oz")
        #expect(beans.shelfLifeYears == 3)

        let bins = try context.fetch(FetchDescriptor<Bin>())
        #expect(bins.count == 1)
        let pantry = try #require(bins.first)
        #expect(pantry.name == "Pantry")

        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(instances.count == 2)
        #expect(instances.allSatisfy { $0.bin?.name == "Pantry" })
        _ = env
    }

    @Test("Idempotent: second call after success is a no-op")
    func idempotentOnSecondCall() throws {
        let env = try TempEnv()
        try seedV5Store()

        try PersistenceLoader.migrateV5toV6IfNeeded()
        let preURL = try #require(PersistenceLoader.preV6MigrationJSONURL)
        let firstSnapshotSize = try FileManager.default.attributesOfItem(atPath: preURL.path)[.size] as? Int

        // Should no-op: marker is present.
        try PersistenceLoader.migrateV5toV6IfNeeded()
        let secondSnapshotSize = try FileManager.default.attributesOfItem(atPath: preURL.path)[.size] as? Int

        #expect(firstSnapshotSize == secondSnapshotSize, "Snapshot should not have been rewritten")
        _ = env
    }

    @Test("Corrupted V5 store: extraction throws; store untouched; no marker")
    func corruptedStoreLeavesEverythingIntact() throws {
        let env = try TempEnv()
        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        // Write a non-SQLite file under the store path.
        try Data("not a database".utf8).write(to: storeURL)

        #expect(throws: (any Error).self) {
            try PersistenceLoader.migrateV5toV6IfNeeded()
        }

        // Store contents unchanged.
        let content = try Data(contentsOf: storeURL)
        #expect(content == Data("not a database".utf8))

        // Marker NOT written.
        let marker = try #require(PersistenceLoader.v6MigrationMarkerURL)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        _ = env
    }
}
