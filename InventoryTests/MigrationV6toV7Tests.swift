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

    /// Build a populated V6 store under `PersistenceLoader.defaultStoreURL`.
    /// The ItemBinStorage legacy-data salvage is covered independently
    /// in `InventoryBackupV7UpgradeTests` (which drives
    /// `InventoryBackupService.replaceAll` with hand-rolled DTOs).
    /// Here we just verify that Item / Bin / ItemInstance data survives
    /// the extract → wipe → fresh-container → replay round trip.
    private func seedV6Store() throws {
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

        InventoryMutations.add(count: 2, of: item, to: pantry, in: context)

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
        try seedV6Store()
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

    @Test("V6 store migrates: marker written, pre-migration JSON snapshot taken, data survives")
    func happyPath() throws {
        let env = try TempEnv()
        try seedV6Store()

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
        #expect(beans.notes.contains("already here"),
                "pre-existing Item.notes should be preserved")

        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(instances.count == 2)
        #expect(instances.allSatisfy { $0.bin?.name == "Pantry" })
        _ = env
    }

    @Test("Idempotent: second call after success is a no-op")
    func idempotentOnSecondCall() throws {
        let env = try TempEnv()
        try seedV6Store()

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
