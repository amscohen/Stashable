//
//  MigrationV6toV7Tests.swift
//  InventoryTests
//
//  End-to-end coverage for `PersistenceLoader.migrateV6toV7IfNeeded`.
//  Red-first: `migrateV6toV7IfNeeded` currently throws
//  `V7MigrationError.notImplemented`. Every happy-path test below is
//  expected to fail until V7 lands, and every "no-op / idempotent /
//  fresh install" test asserts the invariants we want preserved once
//  the real migration is wired up.
//
//  Tests mirror `MigrationV5toV6Tests`: each one redirects
//  PersistenceLoader to a temp directory via
//  `overrideBaseDirectory`, seeds a V6 store (or doesn't, for the
//  fresh-install case), runs the migration, and verifies the
//  outcome.
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("V6 → V7 migration", .serialized)
@MainActor
struct MigrationV6toV7Tests {

    /// Per-test temp directory + cleanup. Sets/tears down the
    /// PersistenceLoader override so production paths read from here.
    private final class TempEnv {
        let dir: URL
        init() throws {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("v6tov7-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            PersistenceLoader.overrideBaseDirectory = dir
        }
        deinit {
            PersistenceLoader.overrideBaseDirectory = nil
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Build a populated V6 store under `PersistenceLoader.defaultStoreURL`
    /// that exercises every legacy datum V7 has to salvage:
    ///   - An `ItemBinStorage.instanceQRDates` entry whose matching
    ///     `ItemInstance.qrCode` is nil. The migration should backfill
    ///     the qrCode onto the matching instance.
    ///   - A non-empty `ItemBinStorage.notes`. The migration should
    ///     append it to the parent `Item.notes` with a
    ///     `"\n\n[notes from <bin>]: …"` prefix.
    ///   - A plain populated bin with no legacy artifacts, so the
    ///     base move / add path is also under test.
    private func seedV6StoreWithLegacyBaggage() throws {
        guard let storeURL = PersistenceLoader.defaultStoreURL else {
            throw NSError(domain: "test", code: 0)
        }
        let schema = Schema(versionedSchema: InventorySchemaV6.self)
        let config = ModelConfiguration(
            schema: schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let pantry = Bin(name: "Pantry", identifier: "BIN-1", location: "Kitchen", notes: "")
        context.insert(pantry)

        let item = Item(name: "Beans", barcode: "100", qrCode: "ITM-1", notes: "already here")
        context.insert(item)

        // Insert two instances into Pantry via the canonical write
        // path so the mirror fields stay in sync.
        InventoryMutations.add(count: 2, of: item, to: pantry, in: context)

        // Grab the storage row the add() call just upserted and
        // pollute it with legacy baggage we expect V7 to salvage.
        let storages = (try? context.fetch(FetchDescriptor<ItemBinStorage>())) ?? []
        if let storage = storages.first(where: { $0.item === item && $0.bin === pantry }) {
            storage.notes = "Keep away from moisture"
            // instanceQRDates entry with no matching instance qrCode.
            storage.instanceQRDates = ["SALVAGE-ME-QR": Date()]
        }

        try context.save()
    }

    @Test("Fresh install (no store on disk) writes the v7 marker and returns")
    func freshInstallWritesMarker() throws {
        let env = try TempEnv()

        try PersistenceLoader.migrateV6toV7IfNeeded()

        let marker = PersistenceLoader.v7MigrationMarkerURL
        #expect(marker != nil)
        if let marker {
            #expect(FileManager.default.fileExists(atPath: marker.path))
        }
        if let pre = PersistenceLoader.preV7MigrationJSONURL {
            #expect(!FileManager.default.fileExists(atPath: pre.path))
        }
        _ = env
    }

    @Test("v7 marker present → no-op (no error, no side effects)")
    func markerPresentIsNoOp() throws {
        let env = try TempEnv()
        try seedV6StoreWithLegacyBaggage()
        let marker = try #require(PersistenceLoader.v7MigrationMarkerURL)
        try Data("already migrated".utf8).write(to: marker)
        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        let preStoreSize = try FileManager.default.attributesOfItem(atPath: storeURL.path)[.size] as? Int

        try PersistenceLoader.migrateV6toV7IfNeeded()

        let postStoreSize = try FileManager.default.attributesOfItem(atPath: storeURL.path)[.size] as? Int
        #expect(preStoreSize == postStoreSize)
        let content = try String(contentsOf: marker, encoding: .utf8)
        #expect(content == "already migrated")
        _ = env
    }

    @Test("V6 store with legacy baggage migrates: marker written, qrCode backfilled, storage.notes salvaged into Item.notes")
    func happyPath() throws {
        let env = try TempEnv()
        try seedV6StoreWithLegacyBaggage()

        try PersistenceLoader.migrateV6toV7IfNeeded()

        let marker = try #require(PersistenceLoader.v7MigrationMarkerURL)
        #expect(FileManager.default.fileExists(atPath: marker.path))

        let preURL = try #require(PersistenceLoader.preV7MigrationJSONURL)
        #expect(FileManager.default.fileExists(atPath: preURL.path))

        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        let v7Schema = Schema(versionedSchema: InventorySchemaV7.self)
        let v7Config = ModelConfiguration(
            schema: v7Schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none
        )
        let v7Container = try ModelContainer(for: v7Schema, configurations: [v7Config])
        let context = v7Container.mainContext

        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        let beans = try #require(items.first)
        #expect(beans.name == "Beans")

        // Salvaged storage.notes appended to Item.notes.
        #expect(beans.notes.contains("already here"),
                "pre-existing Item.notes should be preserved")
        #expect(beans.notes.contains("Keep away from moisture"),
                "storage.notes should be salvaged into Item.notes")
        #expect(beans.notes.contains("Pantry"),
                "salvage prefix should name the source bin")

        // Instances intact, QR backfilled on exactly one unit.
        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(instances.count == 2)
        #expect(instances.allSatisfy { $0.bin?.name == "Pantry" })
        let qrs = instances.compactMap(\.qrCode)
        #expect(qrs.contains("SALVAGE-ME-QR"),
                "legacy instanceQRDates entry should be backfilled onto an instance's qrCode")
        _ = env
    }

    @Test("Idempotent: second call after success is a no-op")
    func idempotentOnSecondCall() throws {
        let env = try TempEnv()
        try seedV6StoreWithLegacyBaggage()

        try PersistenceLoader.migrateV6toV7IfNeeded()
        let preURL = try #require(PersistenceLoader.preV7MigrationJSONURL)
        let firstSnapshotSize = try FileManager.default.attributesOfItem(atPath: preURL.path)[.size] as? Int

        try PersistenceLoader.migrateV6toV7IfNeeded()
        let secondSnapshotSize = try FileManager.default.attributesOfItem(atPath: preURL.path)[.size] as? Int

        #expect(firstSnapshotSize == secondSnapshotSize,
                "Snapshot should not have been rewritten")
        _ = env
    }

    @Test("Corrupted V6 store: migration throws; store untouched; no v7 marker")
    func corruptedStoreLeavesEverythingIntact() throws {
        let env = try TempEnv()
        let storeURL = try #require(PersistenceLoader.defaultStoreURL)
        try Data("not a database".utf8).write(to: storeURL)

        #expect(throws: (any Error).self) {
            try PersistenceLoader.migrateV6toV7IfNeeded()
        }

        let content = try Data(contentsOf: storeURL)
        #expect(content == Data("not a database".utf8))

        let marker = try #require(PersistenceLoader.v7MigrationMarkerURL)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        _ = env
    }
}
