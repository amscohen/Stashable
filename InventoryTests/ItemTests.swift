import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("Item Model Tests", .serialized)
@MainActor
struct ItemTests {

    @Test("Item creation with default values")
    func itemCreationDefaults() async throws {
        let item = Item(name: "Test Item")

        #expect(item.name == "Test Item")
        #expect(item.barcode == nil)
        #expect(item.notes == "")
        // V4: quantity starts at zero on a freshly-constructed item.
        // Real units are added via InventoryMutations.add after insert.
        #expect(item.unallocatedQuantity == 0)
        #expect(item.totalQuantity == 0)
        #expect(item.instances.isEmpty)
        #expect(item.photos.isEmpty)
        #expect(item.lastLocationPhoto == nil)
        #expect(item.binStorages.isEmpty)
        #expect(item.tags.isEmpty)
    }

    @Test("Item creation with custom shared metadata")
    func itemCreationCustom() async throws {
        let item = Item(
            name: "Custom Item",
            barcode: "123456789",
            notes: "Test notes"
        )

        #expect(item.name == "Custom Item")
        #expect(item.barcode == "123456789")
        #expect(item.notes == "Test notes")
        // Quantity is per-instance now; not set by the initializer.
        #expect(item.unallocatedQuantity == 0)
    }

    @Test("Item timestamp is set on creation")
    func itemTimestamp() async throws {
        let beforeCreation = Date()
        let item = Item(name: "Timestamp Test")
        let afterCreation = Date()

        #expect(item.timestamp >= beforeCreation)
        #expect(item.timestamp <= afterCreation)
    }

    @Test("Item total quantity reflects both unallocated and binned units")
    func itemTotalQuantity() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Quantity Test")
        let bin = Bin(name: "Test Bin")
        context.insert(item)
        context.insert(bin)

        // 3 unallocated.
        InventoryMutations.add(count: 3, of: item, to: nil, in: context)
        #expect(item.totalQuantity == 3)
        #expect(item.quantityInBins == 0)
        #expect(item.unallocatedQuantity == 3)

        // 2 more in a bin.
        InventoryMutations.add(count: 2, of: item, to: bin, in: context)
        #expect(item.quantityInBins == 2)
        #expect(item.totalQuantity == 5)

        // Dual-write invariant: legacy fields agree with the new shape.
        let legacyTotal = item.unallocatedQuantity + item.binStorages.reduce(0) { $0 + $1.quantityInBin }
        #expect(legacyTotal == item.totalQuantity)
    }

    @Test("Item bin-related computed properties")
    func itemBinProperties() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Bin Test")
        let binA = Bin(name: "Bin A")
        let binB = Bin(name: "Bin B")
        context.insert(item)
        context.insert(binA)
        context.insert(binB)

        #expect(item.isInBins == false)
        #expect(item.binCount == 0)

        InventoryMutations.add(count: 1, of: item, to: binA, in: context)
        InventoryMutations.add(count: 3, of: item, to: binB, in: context)

        #expect(item.isInBins == true)
        #expect(item.binCount == 2)
        #expect(item.quantityInBins == 4)
    }

    @Test("activeBins lists each distinct bin exactly once, sorted by name")
    func itemActiveBins() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "activeBins Test")
        let binA = Bin(name: "Alpha")
        let binB = Bin(name: "Bravo")
        let binC = Bin(name: "Charlie")
        context.insert(item)
        context.insert(binA)
        context.insert(binB)
        context.insert(binC)

        #expect(item.activeBins.isEmpty)

        InventoryMutations.add(count: 2, of: item, to: binC, in: context)
        InventoryMutations.add(count: 3, of: item, to: binA, in: context)
        InventoryMutations.add(count: 1, of: item, to: binA, in: context)
        InventoryMutations.add(count: 1, of: item, to: nil, in: context)

        let names = item.activeBins.map(\.name)
        #expect(names == ["Alpha", "Charlie"])
    }

    @Test("activeCount(in:) counts active instances per bin, ignores consumed")
    func itemActiveCountInBin() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "activeCount Test")
        let binA = Bin(name: "A")
        let binB = Bin(name: "B")
        context.insert(item)
        context.insert(binA)
        context.insert(binB)

        #expect(item.activeCount(in: binA) == 0)

        InventoryMutations.add(count: 3, of: item, to: binA, in: context)
        InventoryMutations.add(count: 2, of: item, to: binB, in: context)

        #expect(item.activeCount(in: binA) == 3)
        #expect(item.activeCount(in: binB) == 2)

        // Consume one from binA — active count drops, consumed doesn't leak.
        if let victim = item.activeInstances.first(where: { $0.bin?.persistentModelID == binA.persistentModelID }) {
            InventoryMutations.consume(victim, in: context)
        }

        #expect(item.activeCount(in: binA) == 2)
        #expect(item.activeCount(in: binB) == 2)
    }

    @Test("Item photo management")
    func itemPhotoManagement() async throws {
        let item = Item(name: "Photo Test")
        let photoData1 = "photo1".data(using: .utf8)!
        let photoData2 = "photo2".data(using: .utf8)!

        #expect(item.photos.isEmpty)

        item.photos.append(photoData1)
        item.photos.append(photoData2)

        #expect(item.photos.count == 2)
        #expect(item.photos[0] == photoData1)
        #expect(item.photos[1] == photoData2)
    }

    @Test("Item.currentBin defaults to nil")
    func currentBinDefaultsToNil() {
        let item = Item(name: "Beans")
        #expect(item.currentBin == nil)
    }

    @Test("add() with nil bin and nil currentBin → instances unallocated")
    func addUnallocatedWhenNoCurrentBin() throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        context.insert(item)
        let added = InventoryMutations.add(count: 2, of: item, to: nil, in: context)

        #expect(added.count == 2)
        #expect(added.allSatisfy { $0.bin == nil })
        #expect(item.unallocatedQuantity == 2)
    }

    @Test("add() with nil bin uses item.currentBin when set")
    func addInheritsCurrentBin() throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        let pantry = Bin(name: "Pantry")
        context.insert(item)
        context.insert(pantry)
        item.currentBin = pantry

        let added = InventoryMutations.add(count: 3, of: item, to: nil, in: context)

        #expect(added.count == 3)
        #expect(added.allSatisfy { $0.bin === pantry })
        // Legacy mirror should land on the pantry storage, not unallocated.
        #expect(item.unallocatedQuantity == 0)
    }

    @Test("Explicit bin parameter wins over item.currentBin")
    func addExplicitBinOverridesCurrentBin() throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        let pantry = Bin(name: "Pantry")
        let fridge = Bin(name: "Fridge")
        context.insert(item)
        context.insert(pantry)
        context.insert(fridge)
        item.currentBin = pantry

        let added = InventoryMutations.add(count: 1, of: item, to: fridge, in: context)

        #expect(added.first?.bin === fridge)
    }
}

@Suite("ItemBinStorage Model Tests")
struct ItemBinStorageTests {

    @Test("ItemBinStorage creation")
    func itemBinStorageCreation() async throws {
        let storage = ItemBinStorage(quantityInBin: 5, notes: "Test storage")

        #expect(storage.quantityInBin == 5)
        #expect(storage.notes == "Test storage")
        #expect(storage.item == nil)
        #expect(storage.bin == nil)
    }

    @Test("ItemBinStorage timestamp")
    func itemBinStorageTimestamp() async throws {
        let beforeCreation = Date()
        let storage = ItemBinStorage(quantityInBin: 1)
        let afterCreation = Date()

        #expect(storage.timestamp >= beforeCreation)
        #expect(storage.timestamp <= afterCreation)
    }

    @Test("ItemBinStorage relationships")
    func itemBinStorageRelationships() async throws {
        let item = Item(name: "Test Item")
        let bin = Bin(name: "Test Bin")
        let storage = ItemBinStorage(quantityInBin: 3, item: item, bin: bin)

        #expect(storage.item === item)
        #expect(storage.bin === bin)
    }
}
