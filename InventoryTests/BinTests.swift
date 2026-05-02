import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("Bin Model Tests", .serialized)
@MainActor
struct BinTests {

    @Test("Bin creation with default values")
    func binCreationDefaults() async throws {
        let bin = Bin(name: "Test Bin")

        #expect(bin.name == "Test Bin")
        #expect(bin.identifier == "")
        #expect(bin.location == "")
        #expect(bin.notes == "")
        #expect(bin.locationPhoto == nil)
        #expect(bin.itemStorages.isEmpty)
        #expect(bin.instances.isEmpty)
        #expect(bin.tags.isEmpty)
    }

    @Test("Bin creation with custom values")
    func binCreationCustom() async throws {
        let bin = Bin(
            name: "Custom Bin",
            identifier: "BIN001",
            location: "Shelf A",
            notes: "Important bin"
        )

        #expect(bin.name == "Custom Bin")
        #expect(bin.identifier == "BIN001")
        #expect(bin.location == "Shelf A")
        #expect(bin.notes == "Important bin")
    }

    @Test("Bin timestamp is set on creation")
    func binTimestamp() async throws {
        let beforeCreation = Date()
        let bin = Bin(name: "Timestamp Test")
        let afterCreation = Date()

        #expect(bin.timestamp >= beforeCreation)
        #expect(bin.timestamp <= afterCreation)
    }

    @Test("Bin computed properties reflect distinct items and total units")
    func binComputedProperties() async throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        let bin = Bin(name: "Test Bin")
        context.insert(bin)

        #expect(bin.totalItems == 0)
        #expect(bin.itemCount == 0)

        // Two distinct SKUs in the same bin: 3 units of one, 7 of the
        // other. itemCount counts SKUs; totalItems counts units.
        let itemA = Item(name: "Alpha")
        let itemB = Item(name: "Beta")
        context.insert(itemA)
        context.insert(itemB)
        InventoryMutations.add(count: 3, of: itemA, to: bin, in: context)
        InventoryMutations.add(count: 7, of: itemB, to: bin, in: context)

        #expect(bin.totalItems == 10)
        #expect(bin.itemCount == 2)
    }

    @Test("Bin with location photo")
    func binWithLocationPhoto() async throws {
        let bin = Bin(name: "Photo Bin")
        let photoData = "location photo".data(using: .utf8)!

        bin.locationPhoto = photoData

        #expect(bin.locationPhoto == photoData)
    }
}
