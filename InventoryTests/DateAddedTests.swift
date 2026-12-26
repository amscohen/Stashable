//
//  DateAddedTests.swift
//  InventoryTests
//
//  Regression tests for the `dateAdded` field. This is the user-visible
//  "when did this enter inventory?" date, distinct from the internal
//  `timestamp` audit marker. It must:
//    • default to today on new records (init sees Date())
//    • be user-overridable via the Item/QuickAdd forms
//    • be stamped onto each new `ItemInstance` when quantity is added
//    • not move when quantity is decreased
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("dateAdded Tests", .serialized)
struct DateAddedTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    // MARK: - Defaults

    @Test("Item.dateAdded defaults to approximately now")
    func item_dateAdded_defaultsToNow() {
        let before = Date()
        let item = Item(name: "Widget")
        let after = Date()
        #expect(item.dateAdded >= before)
        #expect(item.dateAdded <= after)
    }

    // MARK: - User override on creation

    @Test("Item accepts a user-supplied dateAdded that overrides the default")
    func item_dateAdded_userOverride() {
        let customDate = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14
        let item = Item(name: "Legacy Widget", dateAdded: customDate)
        #expect(item.dateAdded == customDate)
    }

    @Test("FoodItem also forwards dateAdded")
    @available(iOS 26.0, *)
    func foodItem_dateAdded_userOverride() {
        let customDate = Date(timeIntervalSince1970: 1_700_000_000)
        let food = FoodItem(name: "Milk", dateAdded: customDate)
        #expect(food.dateAdded == customDate)
    }

    // MARK: - dateAdded vs timestamp are distinct

    @Test("timestamp remains the audit marker (creation time); dateAdded is the user-editable field")
    func item_timestamp_and_dateAdded_areDistinct() {
        let pastDate = Date(timeIntervalSince1970: 0) // 1970
        let item = Item(name: "Old Widget", dateAdded: pastDate)

        #expect(item.timestamp > pastDate)
        #expect(item.dateAdded == pastDate)
        #expect(item.timestamp != item.dateAdded)
    }

    // MARK: - Editing semantics

    @Test("Item.dateAdded is mutable so the edit form can write the picker value back")
    func item_dateAdded_isMutable() {
        let item = Item(name: "Widget")
        let newDate = Date(timeIntervalSince1970: 1_600_000_000) // 2020-09-13
        item.dateAdded = newDate
        #expect(item.dateAdded == newDate)
    }

    // MARK: - Quick Add semantics

    @Test("Quick add (no bin) creates unallocated instances carrying the picker date")
    @MainActor
    func quickAdd_nilBin_stampsInstanceDate() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        item.dateAdded = Date(timeIntervalSince1970: 0)

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let added = InventoryMutations.add(
            count: 3, of: item, to: nil, in: context, dateAdded: pickerDate
        )
        item.dateAdded = pickerDate

        #expect(item.unallocatedInstanceCount == 3)
        #expect(item.instances.count == 3)
        #expect(item.dateAdded == pickerDate)
        for inst in added { #expect(inst.dateAdded == pickerDate) }
    }

    @Test("Quick add is add-only — decreases go through Adjust All")
    @MainActor
    func quickAdd_isAddOnly() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        InventoryMutations.add(count: 5, of: item, to: nil, in: context)

        let before = item.unallocatedInstanceCount
        let amount = 2
        InventoryMutations.add(count: amount, of: item, to: nil, in: context)

        #expect(item.unallocatedInstanceCount == before + amount)
    }

    @Test("Quick add with a bin creates instances in that bin carrying the picker date")
    @MainActor
    func quickAdd_newBin_stampsInstances() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        item.dateAdded = Date(timeIntervalSince1970: 0)
        let bin = Bin(name: "Garage Shelf")
        context.insert(bin)

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let added = InventoryMutations.add(count: 3, of: item, to: bin, in: context, dateAdded: pickerDate)

        #expect(added.count == 3)
        #expect(item.activeCount(in: bin) == 3)
        #expect(item.unallocatedInstanceCount == 0)
        #expect(item.instances.count == 3)
        #expect(item.instances.allSatisfy { $0.bin?.persistentModelID == bin.persistentModelID })
        for inst in added { #expect(inst.dateAdded == pickerDate) }
        // The item's own dateAdded must NOT move when a bin is specified.
        #expect(item.dateAdded == Date(timeIntervalSince1970: 0))
    }

    @Test("Adding more units to an existing bin keeps each instance's own dateAdded")
    @MainActor
    func quickAdd_existingBin_perInstanceDates() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        let bin = Bin(name: "Garage Shelf")
        context.insert(bin)

        let seedDate = Date(timeIntervalSince1970: 1_600_000_000)
        let seedAdded = InventoryMutations.add(count: 2, of: item, to: bin, in: context, dateAdded: seedDate)

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newAdded = InventoryMutations.add(count: 5, of: item, to: bin, in: context, dateAdded: pickerDate)

        #expect(item.activeCount(in: bin) == 7)
        #expect(item.instances.count == 7)
        for inst in seedAdded { #expect(inst.dateAdded == seedDate) }
        for inst in newAdded { #expect(inst.dateAdded == pickerDate) }
    }
}
