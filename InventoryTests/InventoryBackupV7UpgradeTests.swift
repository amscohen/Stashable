//
//  InventoryBackupV7UpgradeTests.swift
//  InventoryTests
//
//  Red-first coverage for the legacy-backup-shape upgrade path that
//  V7 has to carry. Existing on-disk backups are schemaVersion ≤ 3
//  and carry `ItemBinStorageDTO` rows whose `instanceQRDates` map
//  and `notes` field encode user data that lives nowhere else after
//  V7 drops `ItemBinStorage`. These tests assert that when a legacy
//  backup is replayed through `InventoryBackupService.replaceAll`:
//
//    - Every `instanceQRDates[qr]` entry whose matching instance
//      doesn't already carry a qrCode is salvaged onto that instance.
//    - Every non-empty `storage.notes` is appended to the parent
//      `Item.notes` with a `"\n\n[notes from <bin>]: …"` prefix.
//
//  Both invariants currently fail — `restoreInstances` populates
//  `ItemInstance.notes` with `storage.notes` and ignores the map
//  entirely on v2+ files. V7's backup-reader rework turns these
//  green.
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("InventoryBackup V7 upgrade — legacy salvage", .serialized)
@MainActor
struct InventoryBackupV7UpgradeTests {

    /// Build an ephemeral in-memory container with the live models.
    /// We don't open as V7 because the schema is staged — see
    /// `InventorySchemaV7` header. The invariants under test live in
    /// the restore path, not in the schema.
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true,
            allowsSave: true, cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Build a legacy v3-shape backup with one Item, one Bin, one
    /// `ItemBinStorageDTO` carrying `instanceQRDates = ["SALVAGE-QR": …]`
    /// and `notes = "Keep away from moisture"`, plus one
    /// `ItemInstanceDTO` in that bin whose qrCode is nil.
    private func legacyBackup(now: Date = Date()) -> InventoryBackup {
        let itemID = 1
        let binID = 2
        let instID = 3
        let item = ItemDTO(
            id: itemID,
            kind: .item,
            name: "Beans",
            barcode: "100",
            qrCode: "ITM-1",
            price: nil,
            weight: nil,
            photosBase64: [],
            notes: "already here",
            unallocatedQuantity: 0,
            lastLocationPhotoBase64: nil,
            thumbnailIndex: 0,
            timestamp: now,
            dateAdded: now,
            tagIDs: [],
            nutritionFacts: nil,
            defaultMeasurement: nil,
            customNutritionRows: nil,
            shelfLifeYears: 0
        )
        let bin = BinDTO(
            id: binID,
            kindRaw: "bin",
            name: "Pantry",
            identifier: "BIN-1",
            location: "Kitchen",
            locationPhotoBase64: nil,
            notes: "",
            timestamp: now,
            parentID: nil,
            tagIDs: []
        )
        let storage = ItemBinStorageDTO(
            quantityInBin: 1,
            timestamp: now,
            dateAdded: now,
            notes: "Keep away from moisture",
            itemID: itemID,
            binID: binID,
            instanceQRDates: ["SALVAGE-QR": now]
        )
        let inst = ItemInstanceDTO(
            id: instID,
            itemID: itemID,
            binID: binID,
            qrCode: nil,                 // ← the salvage target
            price: nil,
            measurement: nil,
            notes: "",
            dateAdded: now,
            timestamp: now,
            lastLocationPhotoBase64: nil,
            expirationDate: nil,
            statusRaw: nil,
            consumedDate: nil
        )
        return InventoryBackup(
            schemaVersion: 3,
            exportedAt: now,
            appSchemaVersion: "6",
            tags: [],
            bins: [bin],
            items: [item],
            itemBinStorages: [storage],
            itemInstances: [inst],
            customUnits: []
        )
    }

    @Test("Legacy instanceQRDates entry is backfilled onto the matching instance's qrCode")
    func qrCodeBackfilled() throws {
        let container = try makeContainer()
        let context = container.mainContext

        try InventoryBackupService.replaceAll(with: legacyBackup(), in: context)
        try context.save()

        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(instances.count == 1)
        let inst = try #require(instances.first)
        #expect(
            inst.qrCode == "SALVAGE-QR",
            "legacy instanceQRDates entry should backfill the matching instance's qrCode"
        )
    }

    @Test("storage.notes is appended to Item.notes with a bin-name prefix; pre-existing Item.notes is preserved")
    func storageNotesSalvagedIntoItemNotes() throws {
        let container = try makeContainer()
        let context = container.mainContext

        try InventoryBackupService.replaceAll(with: legacyBackup(), in: context)
        try context.save()

        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        let beans = try #require(items.first)
        #expect(beans.notes.contains("already here"),
                "pre-existing Item.notes should be preserved")
        #expect(beans.notes.contains("Keep away from moisture"),
                "storage.notes should be salvaged into Item.notes")
        #expect(beans.notes.contains("Pantry"),
                "salvage prefix should name the source bin")
    }

    @Test("v1 backup: salvage does not duplicate QRs onto the synthesized unlabeled instances")
    func v1SalvageDoesNotDuplicateQRs() throws {
        let container = try makeContainer()
        let context = container.mainContext

        // v1 shape: no `itemInstances`; one storage with
        // quantityInBin=3 and two labeled entries. synthesize should
        // produce 2 labeled + 1 unlabeled, and salvage should see
        // both QRs already present on the item and skip them, leaving
        // the unlabeled instance with qrCode nil.
        let now = Date()
        let item = ItemDTO(
            id: 1, kind: .item, name: "Beans", barcode: nil, qrCode: nil,
            price: nil, weight: nil, photosBase64: [], notes: "",
            unallocatedQuantity: 0, lastLocationPhotoBase64: nil,
            thumbnailIndex: 0, timestamp: now, dateAdded: now,
            tagIDs: [], nutritionFacts: nil, defaultMeasurement: nil,
            customNutritionRows: nil, shelfLifeYears: 0
        )
        let bin = BinDTO(
            id: 2, kindRaw: "bin", name: "Pantry", identifier: "BIN-1",
            location: "", locationPhotoBase64: nil, notes: "",
            timestamp: now, parentID: nil, tagIDs: []
        )
        let storage = ItemBinStorageDTO(
            quantityInBin: 3,
            timestamp: now,
            dateAdded: now,
            notes: "",
            itemID: 1,
            binID: 2,
            instanceQRDates: ["QR-A": now, "QR-B": now]
        )
        let backup = InventoryBackup(
            schemaVersion: 1,
            exportedAt: now,
            appSchemaVersion: "v1",
            tags: [],
            bins: [bin],
            items: [item],
            itemBinStorages: [storage],
            itemInstances: nil,
            customUnits: []
        )

        try InventoryBackupService.replaceAll(with: backup, in: context)
        try context.save()

        let instances = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(instances.count == 3, "quantityInBin=3 → 3 ItemInstance rows")

        let qrCounts = Dictionary(grouping: instances.compactMap(\.qrCode),
                                  by: { $0 }).mapValues(\.count)
        #expect(qrCounts["QR-A"] == 1, "QR-A must appear on exactly one instance")
        #expect(qrCounts["QR-B"] == 1, "QR-B must appear on exactly one instance")
        #expect(instances.filter { $0.qrCode == nil }.count == 1,
                "the third (unlabeled) instance stays unlabeled — no QR fabricated")
    }

    @Test("Exported backup is tagged with the live schema name")
    func exportTagsLiveSchema() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        context.insert(item)
        try context.save()

        let backup = try InventoryBackupService.export(from: context)
        #expect(backup.appSchemaVersion == "InventorySchemaV7",
                "export must advertise the live schema, not a stale V5 tag")
    }
}
