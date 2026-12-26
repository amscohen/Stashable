//
//  LegacySqliteExtractorTests.swift
//  InventoryTests
//
//  Round-trips a populated V5 SwiftData store through `LegacySqliteExtractor`
//  and verifies the resulting `InventoryBackup` matches what was inserted.
//
//  Foundation for the V5→V6 migration: if these tests pass, the
//  extractor's output can be fed directly to `InventoryBackupService.replaceAll`
//  against a fresh V6 container.
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("LegacySqliteExtractor round-trip", .serialized)
@MainActor
struct LegacySqliteExtractorTests {

    /// Helper to build a populated V5 store on disk and return its URL.
    /// Caller is responsible for cleanup of the returned URL's parent.
    private func makePopulatedV5Store() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v5-extract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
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

        // Tags
        let redTag = Tag(name: "Red", color: "#FF0000")
        let blueTag = Tag(name: "Blue", color: "#0000FF")
        context.insert(redTag)
        context.insert(blueTag)

        // Bin with parent
        let parentBin = Bin(name: "Pantry", identifier: "BIN-PARENT", location: "Kitchen", notes: "")
        let childBin = Bin(name: "TopShelf", identifier: "BIN-CHILD", location: "Pantry, top", notes: "")
        context.insert(parentBin)
        context.insert(childBin)
        childBin.parent = parentBin
        parentBin.tags = [redTag]
        childBin.tags = [redTag, blueTag]
        childBin.locationPhoto = "photo".data(using: .utf8)

        // Plain Item with measurement + custom rows + tag + currentBin
        let item = Item(name: "Beans", barcode: "100", qrCode: "ITM-1", notes: "shelf-stable")
        item.defaultMeasurement = StashableMeasurement(value: 12, unitIdentifier: "oz")
        item.customNutritionRows = [
            CustomNutritionRow(label: "Calcium", value: "200mg"),
            CustomNutritionRow(label: "Iron",    value: "2mg")
        ]
        item.shelfLifeYears = 3
        item.tags = [blueTag]
        item.currentBin = parentBin
        item.photos = ["thumb1".data(using: .utf8)!, "thumb2".data(using: .utf8)!]
        item.thumbnailIndex = 1
        context.insert(item)

        // FoodItem with nutrition facts (different Z_ENT discriminator)
        if #available(iOS 26.0, *) {
            let food = FoodItem(name: "Cereal", barcode: "200", notes: "")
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

        // ItemInstances — exercise add() path. Temporarily clear
        // currentBin for the unallocated add, otherwise B1's
        // currentBin default would route this instance into parentBin.
        InventoryMutations.add(count: 2, of: item, to: childBin, in: context)
        let savedCurrentBin = item.currentBin
        item.currentBin = nil
        InventoryMutations.add(count: 1, of: item, to: nil, in: context)
        item.currentBin = savedCurrentBin

        // CustomUnit
        let unit = CustomUnit(
            identifier: "myunit",
            displayName: "MyUnit",
            abbreviation: "mu",
            dimension: .other
        )
        context.insert(unit)

        try context.save()
        return storeURL
    }

    @Test("Empty V5 store extracts to an empty backup")
    func emptyStore() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v5-extract-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("default.store")
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let config = ModelConfiguration(
            schema: schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none
        )
        // Open + close the container so the empty store materializes on disk.
        _ = try ModelContainer(for: schema, configurations: [config])

        let backup = try LegacySqliteExtractor.extract(from: storeURL)
        #expect(backup.tags.isEmpty)
        #expect(backup.bins.isEmpty)
        #expect(backup.items.isEmpty)
        #expect(backup.itemInstances?.isEmpty ?? true)
        #expect(backup.customUnits?.isEmpty ?? true)
    }

    @Test("Tags, bins, items, instances, custom units all extract")
    func populatedStoreRoundTrip() throws {
        let storeURL = try makePopulatedV5Store()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }

        let backup = try LegacySqliteExtractor.extract(from: storeURL)

        // Tags
        #expect(backup.tags.count == 2)
        #expect(backup.tags.contains { $0.name == "Red" && $0.color == "#FF0000" })
        #expect(backup.tags.contains { $0.name == "Blue" && $0.color == "#0000FF" })

        // Bins (including parent linkage and tag attachments)
        #expect(backup.bins.count == 2)
        let pantry = backup.bins.first { $0.name == "Pantry" }
        let topShelf = backup.bins.first { $0.name == "TopShelf" }
        #expect(pantry != nil)
        #expect(topShelf != nil)
        if let pantry {
            #expect(pantry.parentID == nil)
            #expect(pantry.tagIDs.count == 1)
        }
        if let topShelf {
            #expect(topShelf.parentID != nil)
            #expect(topShelf.parentID == pantry?.id)
            #expect(topShelf.tagIDs.count == 2)
            // Inline blob (small "photo" ASCII) round-trips through base64.
            #expect(topShelf.locationPhotoBase64 != nil)
        }

        // Items + FoodItem
        #expect(backup.items.count == 2)
        let beans = backup.items.first { $0.name == "Beans" }
        let cereal = backup.items.first { $0.name == "Cereal" }
        #expect(beans != nil)
        #expect(cereal != nil)

        if let beans {
            #expect(beans.kind == .item)
            #expect(beans.barcode == "100")
            #expect(beans.qrCode == "ITM-1")
            #expect(beans.shelfLifeYears == 3)
            #expect(beans.defaultMeasurement?.value == 12)
            #expect(beans.defaultMeasurement?.unitIdentifier == "oz")
            #expect(beans.customNutritionRows?.count == 2)
            #expect(beans.tagIDs.count == 1)
            #expect(beans.thumbnailIndex == 1)
            #expect(beans.photosBase64.count == 2)
        }
        if let cereal {
            #expect(cereal.kind == .foodItem)
            #expect(cereal.nutritionFacts?.calories == 150)
            #expect(cereal.nutritionFacts?.totalFatGrams == 5)
            #expect(cereal.nutritionFacts?.servingSize == "1 cup")
        }

        // ItemInstances — three: 2 in childBin, 1 unallocated.
        let instances = backup.itemInstances ?? []
        #expect(instances.count == 3)
        let inBin = instances.filter { $0.binID != nil }
        let unalloc = instances.filter { $0.binID == nil }
        #expect(inBin.count == 2)
        #expect(unalloc.count == 1)
        #expect(instances.allSatisfy { $0.itemID == beans?.id })

        // CustomUnit
        let units = backup.customUnits ?? []
        #expect(units.count == 1)
        #expect(units.first?.identifier == "myunit")
    }
}
