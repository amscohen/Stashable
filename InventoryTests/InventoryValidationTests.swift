import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("Photo Management Tests")
struct PhotoManagementTests {

    @Test("Photo data handling")
    func photoDataHandling() async throws {
        let item = Item(name: "Photo Test Item")

        let photo1Data = "Mock photo 1".data(using: .utf8)!
        let photo2Data = "Mock photo 2".data(using: .utf8)!
        let photo3Data = "Mock photo 3".data(using: .utf8)!

        #expect(item.photos.isEmpty)

        item.photos.append(photo1Data)
        item.photos.append(photo2Data)
        item.photos.append(photo3Data)

        #expect(item.photos.count == 3)
        #expect(item.photos[0] == photo1Data)
        #expect(item.photos[1] == photo2Data)
        #expect(item.photos[2] == photo3Data)

        item.photos.remove(at: 1)

        #expect(item.photos.count == 2)
        #expect(item.photos[0] == photo1Data)
        #expect(item.photos[1] == photo3Data)
    }

    @Test("Location photo for items")
    func itemLocationPhoto() async throws {
        let item = Item(name: "Location Photo Test")
        let locationPhotoData = "Location photo data".data(using: .utf8)!

        #expect(item.lastLocationPhoto == nil)
        item.lastLocationPhoto = locationPhotoData
        #expect(item.lastLocationPhoto == locationPhotoData)
    }

    @Test("Location photo for bins")
    func binLocationPhoto() async throws {
        let bin = Bin(name: "Location Photo Bin")
        let locationPhotoData = "Bin location photo".data(using: .utf8)!

        #expect(bin.locationPhoto == nil)
        bin.locationPhoto = locationPhotoData
        #expect(bin.locationPhoto == locationPhotoData)
    }

    @Test("Multiple photos for single item")
    func multiplePhotosForItem() async throws {
        let item = Item(name: "Multi Photo Item")

        let photos = (1...10).map { "Photo \($0)".data(using: .utf8)! }

        for photo in photos {
            item.photos.append(photo)
        }

        #expect(item.photos.count == 10)

        for (index, photo) in photos.enumerated() {
            #expect(item.photos[index] == photo)
        }
    }
}

@Suite("Validation Tests", .serialized)
@MainActor
struct ValidationTests {

    @Test("Item name validation")
    func itemNameValidation() async throws {
        let normalItem = Item(name: "Normal Item Name")
        #expect(normalItem.name == "Normal Item Name")

        let emptyNameItem = Item(name: "")
        #expect(emptyNameItem.name == "")

        let specialCharItem = Item(name: "Item-123_Test@Domain.com")
        #expect(specialCharItem.name == "Item-123_Test@Domain.com")

        let unicodeItem = Item(name: "测试物品 🎯 émojis")
        #expect(unicodeItem.name == "测试物品 🎯 émojis")
    }

    @Test("Bin identifier validation")
    func binIdentifierValidation() async throws {
        let normalBin = Bin(name: "Test Bin", identifier: "BIN001")
        #expect(normalBin.identifier == "BIN001")

        let emptyIdBin = Bin(name: "No ID Bin")
        #expect(emptyIdBin.identifier == "")

        let alphanumericBin = Bin(name: "Alpha Bin", identifier: "ABC123XYZ")
        #expect(alphanumericBin.identifier == "ABC123XYZ")

        let specialBin = Bin(name: "Special Bin", identifier: "BIN-001_A")
        #expect(specialBin.identifier == "BIN-001_A")
    }

    @Test("Quantity additions land on the new shape and the legacy fields together")
    func quantityValidation() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        // Positive quantity through the helper.
        let positiveItem = Item(name: "Positive")
        context.insert(positiveItem)
        InventoryMutations.add(count: 5, of: positiveItem, to: nil, in: context)
        #expect(positiveItem.unallocatedQuantity == 5)
        #expect(positiveItem.totalQuantity == 5)
        #expect(positiveItem.instances.count == 5)

        // Zero is a no-op.
        let zeroItem = Item(name: "Zero")
        context.insert(zeroItem)
        InventoryMutations.add(count: 0, of: zeroItem, to: nil, in: context)
        #expect(zeroItem.unallocatedQuantity == 0)
        #expect(zeroItem.totalQuantity == 0)
        #expect(zeroItem.instances.isEmpty)

        // Negative is also a no-op (helper guards `count > 0`).
        let negativeItem = Item(name: "Negative")
        context.insert(negativeItem)
        InventoryMutations.add(count: -1, of: negativeItem, to: nil, in: context)
        #expect(negativeItem.unallocatedQuantity == 0)
        #expect(negativeItem.totalQuantity == 0)
        #expect(negativeItem.instances.isEmpty)
    }

    @Test("Storage quantity validation")
    func storageQuantityValidation() async throws {
        let normalStorage = ItemBinStorage(quantityInBin: 10)
        #expect(normalStorage.quantityInBin == 10)

        let zeroStorage = ItemBinStorage(quantityInBin: 0)
        #expect(zeroStorage.quantityInBin == 0)

        let negativeStorage = ItemBinStorage(quantityInBin: -5)
        #expect(negativeStorage.quantityInBin == -5)
    }

    @Test("Tag name validation")
    func tagNameValidation() async throws {
        let normalTag = Tag(name: "Electronics")
        #expect(normalTag.name == "Electronics")

        let spacedTag = Tag(name: "Kitchen Appliances")
        #expect(spacedTag.name == "Kitchen Appliances")

        let specialTag = Tag(name: "High-Priority!")
        #expect(specialTag.name == "High-Priority!")

        let emptyTag = Tag(name: "")
        #expect(emptyTag.name == "")

        let unicodeTag = Tag(name: "重要 🏷️")
        #expect(unicodeTag.name == "重要 🏷️")
    }
}

@Suite("Edge Case Tests", .serialized)
@MainActor
struct EdgeCaseTests {

    @Test("Item with maximum photos")
    func itemWithMaximumPhotos() async throws {
        let item = Item(name: "Max Photos Test")

        let photoCount = 100
        for i in 1...photoCount {
            let photoData = "Photo \(i)".data(using: .utf8)!
            item.photos.append(photoData)
        }

        #expect(item.photos.count == photoCount)

        for i in 0..<photoCount {
            let expectedData = "Photo \(i + 1)".data(using: .utf8)!
            #expect(item.photos[i] == expectedData)
        }
    }

    @Test("Bin with many SKUs — distinct counts and total units agree")
    func binWithMaximumItems() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let bin = Bin(name: "Max Items Test")
        context.insert(bin)

        let itemCount = 50
        var expectedTotalUnits = 0
        for i in 1...itemCount {
            let item = Item(name: "Item \(i)")
            context.insert(item)
            InventoryMutations.add(count: i, of: item, to: bin, in: context)
            expectedTotalUnits += i
        }

        #expect(bin.itemCount == itemCount)
        #expect(bin.totalItems == expectedTotalUnits) // 1+2+...+50 = 1275
    }

    @Test("Item distributed across many bins")
    func itemDistributedAcrossManyBins() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Distributed Item")
        context.insert(item)

        let binCount = 20
        var totalInBins = 0
        for i in 1...binCount {
            let bin = Bin(name: "Bin \(i)")
            context.insert(bin)
            InventoryMutations.add(count: i, of: item, to: bin, in: context)
            totalInBins += i
        }

        #expect(item.binCount == binCount)
        #expect(item.quantityInBins == totalInBins)
        #expect(item.totalQuantity == totalInBins)
    }

    @Test("Large quantity numbers")
    func largeQuantityNumbers() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let item = Item(name: "Large Quantity Item")
        let bin = Bin(name: "Spillover")
        context.insert(item)
        context.insert(bin)

        InventoryMutations.add(count: 1_000, of: item, to: nil, in: context)
        #expect(item.unallocatedQuantity == 1_000)
        #expect(item.totalQuantity == 1_000)

        // Move half into a bin.
        InventoryMutations.moveUnallocated(count: 500, of: item, to: bin, in: context)
        #expect(item.quantityInBins == 500)
        #expect(item.unallocatedQuantity == 500)
        #expect(item.totalQuantity == 1_000)
    }

    @Test("Very long names and descriptions")
    func veryLongNamesAndDescriptions() async throws {
        let longName = String(repeating: "A", count: 1000)
        let longNotes = String(repeating: "This is a very long note. ", count: 100)

        let item = Item(name: longName, notes: longNotes)
        #expect(item.name == longName)
        #expect(item.notes == longNotes)

        let bin = Bin(name: longName, notes: longNotes)
        #expect(bin.name == longName)
        #expect(bin.notes == longNotes)

        let storage = ItemBinStorage(quantityInBin: 1, notes: longNotes)
        #expect(storage.notes == longNotes)
    }
}
