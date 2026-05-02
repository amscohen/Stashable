//
//  MigrationV3toV4Tests.swift
//  InventoryTests
//
//  End-to-end coverage for the V3→V4 SwiftData migration. Each test
//  writes V3-shaped data to a disk-backed temp store using the frozen
//  `InventorySchemaV3.*` types, closes the container, then reopens it
//  with the V4 schema + `InventoryMigrationPlan`. The migration runs
//  on open; assertions inspect the V4 state.
//
//  In-memory containers don't persist across reopens, so disk-backed
//  is the only realistic way to exercise the migration plan. Each test
//  cleans up its temp store so successive runs don't pollute one
//  another.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("V3 → V4 Migration", .serialized)
@MainActor
struct MigrationV3toV4Tests {

    // MARK: - Helpers

    /// Picks a unique on-disk URL under `NSTemporaryDirectory` so each
    /// test gets a fresh store. Caller is responsible for deleting.
    private func makeTempStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("MigrationTest-\(UUID().uuidString).store")
    }

    /// Wipe the store + its WAL/shm sidecar files. SwiftData writes
    /// these alongside the main file in WAL mode; leaving them behind
    /// would let the next test inherit stale state.
    private func cleanup(_ url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let base = url.lastPathComponent
        for suffix in ["", "-shm", "-wal"] {
            let f = dir.appendingPathComponent(base + suffix)
            try? fm.removeItem(at: f)
        }
    }

    /// Open a fresh V3-only container at `url`, run the closure with
    /// its main context, save, and let the container release before
    /// returning. Returning ensures the SQLite file is closed by the
    /// time the V4 reopen happens.
    private func writeV3Fixture(at url: URL, _ build: (ModelContext) throws -> Void) throws {
        let schema = Schema(versionedSchema: InventorySchemaV3.self)
        let config = ModelConfiguration(
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        try build(container.mainContext)
        try container.mainContext.save()
        // Container goes out of scope on return; SwiftData releases the
        // SQLite handle so the V4 reopen can attach without contention.
    }

    /// Reopen the store at `url` with the V4 schema + migration plan,
    /// triggering the V3→V4 stage on first attach.
    private func openV4(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: InventorySchemaV4.self)
        let config = ModelConfiguration(
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: InventoryMigrationPlan.self,
            configurations: [config]
        )
    }

    // MARK: - Tests

    @Test("Storage with mixed labeled + unlabeled units explodes into one ItemInstance per unit")
    func testFullExplosion() throws {
        let url = makeTempStoreURL()
        defer { cleanup(url) }

        // V3 fixture: 1 item with 3 unallocated units; 1 bin with 7
        // stored, 4 of which are labeled with per-instance QRs.
        try writeV3Fixture(at: url) { ctx in
            let item = InventorySchemaV3.Item()
            item.name = "Widget"
            item.unallocatedQuantity = 3
            ctx.insert(item)

            let bin = InventorySchemaV3.Bin()
            bin.name = "Garage"
            ctx.insert(bin)

            let storage = InventorySchemaV3.ItemBinStorage()
            storage.quantityInBin = 7
            storage.item = item
            storage.bin = bin
            storage.instanceQRDates = [
                "QR-AAA": Date(),
                "QR-BBB": Date(),
                "QR-CCC": Date(),
                "QR-DDD": Date(),
            ]
            ctx.insert(storage)
        }

        // V4 reopen — migration runs.
        let container = try openV4(at: url)
        let ctx = container.mainContext

        let items = try ctx.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        let item = try #require(items.first)

        // 3 unallocated + 7 in bin = 10 total instances.
        #expect(item.instances.count == 10)
        #expect(item.unallocatedQuantity == 3, "Legacy field preserved alongside the new shape")

        // 4 labeled (QR-AAA…DDD), 6 unlabeled.
        let labeled = item.instances.filter { $0.qrCode != nil }
        #expect(labeled.count == 4)
        #expect(Set(labeled.compactMap(\.qrCode)) == ["QR-AAA", "QR-BBB", "QR-CCC", "QR-DDD"])

        // 3 unallocated, 7 in bin.
        let unallocated = item.instances.filter { $0.bin == nil }
        let inBin = item.instances.filter { $0.bin != nil }
        #expect(unallocated.count == 3)
        #expect(inBin.count == 7)
    }

    @Test("Item.weight 'about a pound' is preserved in notes when the parser can't structure it")
    func testWeightParsePreservesUnparseable() throws {
        let url = makeTempStoreURL()
        defer { cleanup(url) }

        try writeV3Fixture(at: url) { ctx in
            let item = InventorySchemaV3.Item()
            item.name = "Mystery Bag"
            item.weight = "about a pound"
            item.notes = "Found at the back of the pantry"
            // unallocatedQuantity stays at default 0; the migration's
            // weight-parse logic is independent of quantity.
            ctx.insert(item)
        }

        let container = try openV4(at: url)
        let ctx = container.mainContext

        let item = try #require(try ctx.fetch(FetchDescriptor<Item>()).first)

        // No structured measurement — the parser is conservative and
        // returns nil for free-form prose.
        #expect(item.defaultMeasurement == nil)

        // Raw text moved into notes (prepended) so nothing is silently lost.
        #expect(item.notes.contains("Original weight: about a pound"))
        #expect(item.notes.contains("Found at the back of the pantry"),
                "Original notes should still be present after the prepend")
    }

    @Test("Item.weight '12 oz' is parsed into a structured Measurement on Item")
    func testWeightParseSucceeds() throws {
        let url = makeTempStoreURL()
        defer { cleanup(url) }

        try writeV3Fixture(at: url) { ctx in
            let item = InventorySchemaV3.Item()
            item.name = "Canned Tomatoes"
            item.weight = "12 oz"
            ctx.insert(item)
        }

        let container = try openV4(at: url)
        let ctx = container.mainContext
        let item = try #require(try ctx.fetch(FetchDescriptor<Item>()).first)

        #expect(item.defaultMeasurement == StashableMeasurement(value: 12, unitIdentifier: "oz"))
        // Raw weight string remains on the legacy field — V5 will drop it.
        #expect(item.weight == "12 oz")
    }

    @Test("Migration is a no-op for an empty V3 store")
    func testEmptyStore() throws {
        let url = makeTempStoreURL()
        defer { cleanup(url) }

        try writeV3Fixture(at: url) { _ in
            // Nothing to insert — exercising the empty-fixture path.
        }

        let container = try openV4(at: url)
        let ctx = container.mainContext

        #expect(try ctx.fetch(FetchDescriptor<Item>()).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<Bin>()).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<ItemInstance>()).isEmpty)
    }

    @Test("Item.qrCode is carried onto the first unallocated instance so legacy QR scans keep working")
    func testItemQRCarriedToFirstUnallocated() throws {
        let url = makeTempStoreURL()
        defer { cleanup(url) }

        try writeV3Fixture(at: url) { ctx in
            let item = InventorySchemaV3.Item()
            item.name = "Branded Item"
            item.qrCode = "ITM-LEGACY-001"
            item.unallocatedQuantity = 4
            ctx.insert(item)
        }

        let container = try openV4(at: url)
        let ctx = container.mainContext
        let item = try #require(try ctx.fetch(FetchDescriptor<Item>()).first)

        #expect(item.instances.count == 4)
        let labeled = item.instances.filter { $0.qrCode != nil }
        #expect(labeled.count == 1, "Legacy item-level QR should attach to exactly one instance")
        #expect(labeled.first?.qrCode == "ITM-LEGACY-001")
    }
}
