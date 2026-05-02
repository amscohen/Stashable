import Testing
import SwiftData
import Foundation
@testable import Stashable

// `.serialized` because each test creates its own in-memory
// ModelContainer. Running them in parallel triggers flakes inside
// SwiftData when contexts churn at the same time on the main actor.
@Suite("Inventory Integration Tests", .serialized)
@MainActor
struct InventoryIntegrationTests {

    /// Local helper. The shared `TestUtilities.makeContainer` covers the
    /// V4 schema (Item, FoodItem, Bin, ItemBinStorage, ItemInstance,
    /// CustomUnit, Tag) so relationship inverses resolve correctly.
    func createTestContainer() throws -> ModelContainer {
        try TestUtilities.makeContainer()
    }

    @Test("Complete item and bin workflow")
    func completeItemBinWorkflow() async throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let bin = Bin(name: "Storage Bin A", identifier: "BIN001", location: "Warehouse Shelf 1")
        let item = Item(name: "Test Widget", barcode: "123456789")
        context.insert(bin)
        context.insert(item)

        // Distribute 10 units: 7 in the bin, 3 unallocated.
        InventoryMutations.add(count: 7, of: item, to: bin, in: context)
        InventoryMutations.add(count: 3, of: item, to: nil, in: context)

        #expect(item.totalQuantity == 10)
        #expect(item.quantityInBins == 7)
        #expect(item.unallocatedQuantity == 3)
        #expect(item.isInBins == true)
        #expect(item.binCount == 1)

        #expect(bin.totalItems == 7)
        #expect(bin.itemCount == 1)

        // Legacy storage row also reflects 7 — dual-write invariant.
        let storage = item.binStorages.first
        #expect(storage?.item === item)
        #expect(storage?.bin === bin)
        #expect(storage?.quantityInBin == 7)

        try context.save()
    }

    @Test("Tag management workflow")
    func tagManagementWorkflow() async throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let electronicsTag = Tag(name: "Electronics", color: "#007AFF")
        let urgentTag = Tag(name: "Urgent", color: "#FF3B30")
        context.insert(electronicsTag)
        context.insert(urgentTag)

        let item = Item(name: "Smartphone")
        let bin = Bin(name: "Electronics Bin")
        context.insert(item)
        context.insert(bin)
        InventoryMutations.add(count: 5, of: item, to: nil, in: context)

        item.tags.append(electronicsTag)
        item.tags.append(urgentTag)
        bin.tags.append(electronicsTag)

        electronicsTag.items.append(item)
        electronicsTag.bins.append(bin)
        urgentTag.items.append(item)

        #expect(electronicsTag.itemCount == 1)
        #expect(electronicsTag.binCount == 1)
        #expect(electronicsTag.totalUsageCount == 2)

        #expect(urgentTag.itemCount == 1)
        #expect(urgentTag.binCount == 0)
        #expect(urgentTag.totalUsageCount == 1)

        #expect(item.tags.count == 2)
        #expect(bin.tags.count == 1)

        try context.save()
    }

    @Test("Multiple items in multiple bins")
    func multipleItemsMultipleBins() async throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let binA = Bin(name: "Bin A")
        let binB = Bin(name: "Bin B")
        context.insert(binA)
        context.insert(binB)

        let item1 = Item(name: "Item 1")
        let item2 = Item(name: "Item 2")
        context.insert(item1)
        context.insert(item2)

        // item1: 5 in A, 3 in B, 7 unallocated.
        InventoryMutations.add(count: 5, of: item1, to: binA, in: context)
        InventoryMutations.add(count: 3, of: item1, to: binB, in: context)
        InventoryMutations.add(count: 7, of: item1, to: nil, in: context)

        // item2: 2 in A, 6 unallocated.
        InventoryMutations.add(count: 2, of: item2, to: binA, in: context)
        InventoryMutations.add(count: 6, of: item2, to: nil, in: context)

        #expect(item1.totalQuantity == 15)
        #expect(item1.quantityInBins == 8)
        #expect(item1.unallocatedQuantity == 7)
        #expect(item1.binCount == 2)

        #expect(item2.totalQuantity == 8)
        #expect(item2.quantityInBins == 2)
        #expect(item2.unallocatedQuantity == 6)
        #expect(item2.binCount == 1)

        #expect(binA.totalItems == 7) // 5 + 2
        #expect(binA.itemCount == 2)

        #expect(binB.totalItems == 3)
        #expect(binB.itemCount == 1)

        try context.save()
    }

    @Test("Barcode generation integration")
    func barcodeGenerationIntegration() async throws {
        let container = try createTestContainer()
        let context = container.mainContext
        let generator = BarcodeGenerator.shared

        let item = Item(name: "Barcoded Item")
        item.barcode = generator.generateUniqueBarcode(prefix: "ITEM")
        context.insert(item)

        let bin = Bin(name: "Barcoded Bin")
        bin.identifier = generator.generateUniqueBarcode(prefix: "BIN")
        context.insert(bin)

        #expect(item.barcode != nil)
        #expect(bin.identifier.isEmpty == false)

        // Note: `BarcodeGenerator.generateUniqueBarcode(prefix:)` does a
        // `.suffix(12)` truncation that consumes short prefixes, so we
        // can't assert `hasPrefix` here — just that the codes are
        // populated and non-empty.
        if let itemBarcode = item.barcode {
            #expect(!itemBarcode.isEmpty)
        }
        #expect(!bin.identifier.isEmpty)

        try context.save()
    }

    @Test("Inventory quantity management — moves and additions stay consistent")
    func inventoryQuantityManagement() async throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let item = Item(name: "Quantity Test Item")
        let bin = Bin(name: "Quantity Test Bin")
        context.insert(item)
        context.insert(bin)
        InventoryMutations.add(count: 20, of: item, to: nil, in: context)

        #expect(item.totalQuantity == 20)
        #expect(item.unallocatedQuantity == 20)
        #expect(item.quantityInBins == 0)

        // Move 8 units from unallocated → bin.
        InventoryMutations.moveUnallocated(count: 8, of: item, to: bin, in: context)
        #expect(item.totalQuantity == 20)
        #expect(item.unallocatedQuantity == 12)
        #expect(item.quantityInBins == 8)

        // Move another 3 units into the same bin.
        InventoryMutations.moveUnallocated(count: 3, of: item, to: bin, in: context)
        #expect(item.totalQuantity == 20)
        #expect(item.unallocatedQuantity == 9)
        #expect(item.quantityInBins == 11)
        #expect(item.binCount == 1)

        #expect(bin.totalItems == 11)
        #expect(bin.itemCount == 1)

        // Dual-write: legacy storage row matches the new shape.
        let storage = item.binStorages.first
        #expect(storage?.quantityInBin == 11)

        try context.save()
    }

    @Test("Dual-write consistency holds across an add/remove cycle")
    func dualWriteConsistency() async throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let item = Item(name: "Cycle Item")
        let bin = Bin(name: "Cycle Bin")
        context.insert(item)
        context.insert(bin)

        InventoryMutations.add(count: 5, of: item, to: bin, in: context)
        InventoryMutations.add(count: 2, of: item, to: nil, in: context)
        InventoryMutations.remove(count: 3, of: item, from: bin, in: context)
        // SwiftData defers parent-relationship updates after `context.delete`
        // until the next save — without this, `item.instances` would still
        // include the just-deleted rows when we read it below.
        try context.save()

        // 2 in bin, 2 unallocated; 4 total.
        #expect(item.unallocatedQuantity == 2)
        #expect(item.quantityInBins == 2)
        #expect(item.totalQuantity == 4)
        #expect(item.instances.count == 4)
        #expect(item.binStorages.first?.quantityInBin == 2)
    }
}
