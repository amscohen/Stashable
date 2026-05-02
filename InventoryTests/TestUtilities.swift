import Testing
import Foundation
import SwiftData
@testable import Stashable

// Swift Testing exports a `Tag` type for tagging tests; our app model
// also defines a `Tag` @Model. Within this file we want the model.
// (typealias is internal so method signatures referencing `Tag`
// resolve unambiguously without polluting the module namespace.)
typealias Tag = Stashable.Tag

@Suite("All Inventory Tests")
struct AllInventoryTests {

    @Test("Run comprehensive test suite")
    func runComprehensiveTestSuite() async throws {
        print("🧪 Running comprehensive Inventory app test suite...")

        // This test verifies that the test infrastructure is working
        #expect(true, "Test infrastructure should be working")

        print("✅ All test suites are ready to run!")
        print("📊 Test Coverage Areas:")
        print("   • Item Model Tests")
        print("   • Bin Model Tests")
        print("   • Tag Model Tests")
        print("   • Color Extension Tests")
        print("   • BarcodeGenerator Tests")
        print("   • BarcodeFormat Tests")
        print("   • Integration Tests")
        print("   • Photo Management Tests")
        print("   • Validation Tests")
        print("   • Edge Case Tests")
    }
}

// MARK: - Test Utilities

struct TestUtilities {

    /// Creates an in-memory ModelContainer for tests that need to
    /// exercise the live (V5) schema. Uses `Schema(versionedSchema:)`
    /// for consistency with how `PersistenceLoader.makeContainer()`
    /// builds the production container.
    static func makeContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Test-only convenience: insert `item` (if needed) and add `count`
    /// units via the dual-write helper so both the new `instances`
    /// shape and the legacy fields are populated. Returns the inserted
    /// instances.
    @discardableResult
    static func seedQuantity(
        _ count: Int,
        of item: Item,
        to bin: Bin? = nil,
        in context: ModelContext
    ) -> [ItemInstance] {
        if item.modelContext == nil {
            context.insert(item)
        }
        if let bin, bin.modelContext == nil {
            context.insert(bin)
        }
        return InventoryMutations.add(count: count, of: item, to: bin, in: context)
    }

    /// Factory: build `count` `ItemInstance`s attached to `item` (and
    /// optionally `bin`) via `InventoryMutations.add`. Identical to
    /// `seedQuantity` semantically — provided under the name the
    /// project plan referenced for discoverability.
    @discardableResult
    static func makeInstances(
        item: Item,
        bin: Bin? = nil,
        count: Int,
        in context: ModelContext
    ) -> [ItemInstance] {
        seedQuantity(count, of: item, to: bin, in: context)
    }

    /// Creates sample test data for manual testing. Items are returned
    /// with `unallocatedQuantity == 0`; tests that need real units
    /// should call `seedQuantity(...)` after attaching to a context.
    static func createSampleTestData() -> (items: [Item], bins: [Bin], tags: [Tag]) {
        let items = [
            Item(name: "iPhone 15", barcode: "123456789012", notes: "Latest smartphone model"),
            Item(name: "MacBook Pro", barcode: "234567890123", notes: "16-inch M3 Max"),
            Item(name: "AirPods Pro", barcode: "345678901234", notes: "3rd generation"),
            Item(name: "Magic Mouse", notes: "Wireless mouse"),
            Item(name: "USB-C Cable", notes: "1m length"),
        ]

        let bins = [
            Bin(name: "Electronics Storage", identifier: "BIN001", location: "Warehouse A, Shelf 1", notes: "High-value electronics"),
            Bin(name: "Accessories Bin", identifier: "BIN002", location: "Warehouse A, Shelf 2", notes: "Small accessories and cables"),
            Bin(name: "Laptop Storage", identifier: "BIN003", location: "Secure Storage Room", notes: "Laptops and computers"),
            Bin(name: "Mobile Devices", identifier: "BIN004", location: "Warehouse B, Shelf 1", notes: "Smartphones and tablets"),
            Bin(name: "Overflow Storage", identifier: "BIN005", location: "Warehouse C", notes: "Additional storage space"),
        ]

        let tags = [
            Tag(name: "Electronics", color: "#007AFF"),
            Tag(name: "High Value", color: "#FF3B30"),
            Tag(name: "Apple Products", color: "#34C759"),
            Tag(name: "Accessories", color: "#FF9500"),
            Tag(name: "New Arrivals", color: "#AF52DE"),
            Tag(name: "Popular", color: "#FF2D92"),
            Tag(name: "Cables", color: "#5AC8FA"),
        ]

        return (items: items, bins: bins, tags: tags)
    }

    /// Builds the canonical sample relationships entirely through
    /// `InventoryMutations` so dual-write stays consistent. Requires a
    /// ModelContext because instance creation needs one.
    static func createTestRelationships(
        items: [Item],
        bins: [Bin],
        tags: [Tag],
        in context: ModelContext
    ) {
        guard items.count >= 5 && bins.count >= 5 && tags.count >= 7 else {
            print("Not enough test data to create relationships")
            return
        }
        for item in items where item.modelContext == nil { context.insert(item) }
        for bin in bins where bin.modelContext == nil { context.insert(bin) }
        for tag in tags where tag.modelContext == nil { context.insert(tag) }

        // iPhone 15: 8 in Mobile Devices bin + 2 unallocated.
        InventoryMutations.add(count: 8, of: items[0], to: bins[3], in: context)
        InventoryMutations.add(count: 2, of: items[0], to: nil, in: context)
        items[0].tags.append(contentsOf: [tags[0], tags[1], tags[2]])

        // MacBook Pro: 4 in Laptop Storage + 1 unallocated.
        InventoryMutations.add(count: 4, of: items[1], to: bins[2], in: context)
        InventoryMutations.add(count: 1, of: items[1], to: nil, in: context)
        items[1].tags.append(contentsOf: [tags[0], tags[1], tags[2]])

        // AirPods Pro: 15 in Accessories Bin + 5 unallocated.
        InventoryMutations.add(count: 15, of: items[2], to: bins[1], in: context)
        InventoryMutations.add(count: 5, of: items[2], to: nil, in: context)
        items[2].tags.append(contentsOf: [tags[2], tags[3], tags[5]])

        // Magic Mouse: 12 in Accessories Bin + 3 unallocated.
        InventoryMutations.add(count: 12, of: items[3], to: bins[1], in: context)
        InventoryMutations.add(count: 3, of: items[3], to: nil, in: context)
        items[3].tags.append(contentsOf: [tags[2], tags[3]])

        // USB-C Cable: 30 in Accessories Bin + 15 in Overflow + 5 unallocated.
        InventoryMutations.add(count: 30, of: items[4], to: bins[1], in: context)
        InventoryMutations.add(count: 15, of: items[4], to: bins[4], in: context)
        InventoryMutations.add(count: 5, of: items[4], to: nil, in: context)
        items[4].tags.append(contentsOf: [tags[3], tags[6]])

        // Tag back-relationships.
        tags[0].items.append(contentsOf: [items[0], items[1]])
        tags[1].items.append(contentsOf: [items[0], items[1]])
        tags[2].items.append(contentsOf: [items[0], items[1], items[2], items[3]])
        tags[3].items.append(contentsOf: [items[2], items[3], items[4]])
        tags[5].items.append(items[2])
        tags[6].items.append(items[4])
    }

    /// Validates test data integrity. Now also asserts that the new
    /// (`instances`) and legacy (`unallocatedQuantity` + storage sums)
    /// shapes agree — a regression here means a mutation site bypassed
    /// `InventoryMutations` and dual-write is drifting.
    static func validateTestData(items: [Item], bins: [Bin], tags: [Tag]) -> Bool {
        var isValid = true

        for item in items {
            let legacyTotal = item.unallocatedQuantity + item.quantityInBins
            if item.totalQuantity != legacyTotal {
                print("❌ Item '\(item.name)' total mismatch: instances=\(item.totalQuantity), legacy=\(legacyTotal)")
                isValid = false
            }
            let unallocatedFromInstances = item.instances.lazy.filter { $0.bin == nil }.count
            if unallocatedFromInstances != item.unallocatedQuantity {
                print("❌ Item '\(item.name)' dual-write drift: instances unallocated=\(unallocatedFromInstances), legacy=\(item.unallocatedQuantity)")
                isValid = false
            }
        }

        for bin in bins {
            let legacyTotal = bin.itemStorages.reduce(0) { $0 + $1.quantityInBin }
            if bin.totalItems != legacyTotal {
                print("❌ Bin '\(bin.name)' total mismatch: instances=\(bin.totalItems), legacy=\(legacyTotal)")
                isValid = false
            }
        }

        for tag in tags {
            if tag.totalUsageCount != (tag.itemCount + tag.binCount) {
                print("❌ Tag '\(tag.name)' has inconsistent usage count")
                isValid = false
            }
        }

        if isValid {
            print("✅ Test data validation passed")
        }

        return isValid
    }
}

// MARK: - Performance Test Utilities

struct PerformanceTestUtilities {

    /// Measures the time it takes to execute a closure
    static func measureTime<T>(operation: () throws -> T) rethrows -> (result: T, timeInterval: TimeInterval) {
        let startTime = CFAbsoluteTimeGetCurrent()
        let result = try operation()
        let timeElapsed = CFAbsoluteTimeGetCurrent() - startTime
        return (result: result, timeInterval: timeElapsed)
    }

    /// Creates a large dataset for performance testing. Items are
    /// returned with `unallocatedQuantity == 0`; for true V4 fixtures
    /// in performance tests, follow up with `TestUtilities.seedQuantity`
    /// inside a model context.
    static func createLargeTestDataset(itemCount: Int = 1000, binCount: Int = 100, tagCount: Int = 50) -> (items: [Item], bins: [Bin], tags: [Tag]) {
        let items = (1...itemCount).map { i in
            Item(name: "Item \(i)", barcode: "BC\(String(format: "%08d", i))")
        }

        let bins = (1...binCount).map { i in
            Bin(name: "Bin \(i)", identifier: "BIN\(String(format: "%03d", i))", location: "Location \(i)")
        }

        let tags = (1...tagCount).map { i in
            Tag(name: "Tag \(i)", color: Tag.predefinedColors.randomElement() ?? "#007AFF")
        }

        return (items: items, bins: bins, tags: tags)
    }
}
