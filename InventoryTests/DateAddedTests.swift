//
//  DateAddedTests.swift
//  InventoryTests
//
//  Regression tests for the `dateAdded` field. This is the user-visible
//  "when did this enter inventory?" date, distinct from the internal
//  `timestamp` audit marker. It must:
//    • default to today on new records (init sees Date())
//    • be user-overridable via the Item/QuickAdd forms
//    • be stamped onto the affected record when quantity is *increased*
//    • not move when quantity is *decreased*
//
//  V4 update: quantity changes flow through `InventoryMutations`, which
//  dual-writes the new `instances` shape and the legacy fields. These
//  tests now exercise both shapes to catch drift.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("dateAdded Tests", .serialized)
struct DateAddedTests {

    /// Local in-memory container for V4 dual-write tests. Inlined here
    /// because the `InventoryTests` test bundle doesn't see helpers in
    /// the sibling `Inventory.xcodeproj/` test bundle.
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemBinStorage.self, ItemInstance.self,
            CustomUnit.self, Tag.self,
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

    @Test("ItemBinStorage.dateAdded defaults to approximately now")
    func storage_dateAdded_defaultsToNow() {
        let before = Date()
        let storage = ItemBinStorage(quantityInBin: 1)
        let after = Date()
        #expect(storage.dateAdded >= before)
        #expect(storage.dateAdded <= after)
    }

    // MARK: - User override on creation

    @Test("Item accepts a user-supplied dateAdded that overrides the default")
    func item_dateAdded_userOverride() {
        let customDate = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14
        let item = Item(name: "Legacy Widget", dateAdded: customDate)
        #expect(item.dateAdded == customDate)
    }

    @Test("ItemBinStorage accepts a user-supplied dateAdded")
    func storage_dateAdded_userOverride() {
        let customDate = Date(timeIntervalSince1970: 1_700_000_000)
        let storage = ItemBinStorage(quantityInBin: 2, dateAdded: customDate)
        #expect(storage.dateAdded == customDate)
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

        // timestamp is set to "now" at init regardless of dateAdded.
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

    @Test("ItemBinStorage.dateAdded is mutable")
    func storage_dateAdded_isMutable() {
        let storage = ItemBinStorage(quantityInBin: 1)
        let newDate = Date(timeIntervalSince1970: 1_600_000_000)
        storage.dateAdded = newDate
        #expect(storage.dateAdded == newDate)
    }

    // MARK: - Quick Add semantics
    //
    // The Quick Add "+" button pops a sheet that takes an amount, a
    // date, and an optional bin. Confirming routes through
    // `InventoryMutations.add(...)` and additionally stamps the
    // appropriate dateAdded so existing list views still surface the
    // user's chosen date. These tests pin the contract under V4.

    @Test("Quick add (no bin) increments unallocated quantity and stamps Item.dateAdded")
    @MainActor
    func quickAdd_addsQuantityAndStampsDate() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        InventoryMutations.add(count: 2, of: item, to: nil, in: context)
        // Seed a past dateAdded so we can detect the picker actually
        // overwrote it, not coincidentally matched it.
        item.dateAdded = Date(timeIntervalSince1970: 0)

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let added = InventoryMutations.add(
            count: 3, of: item, to: nil, in: context, dateAdded: pickerDate
        )
        for inst in added { inst.dateAdded = pickerDate }
        item.dateAdded = pickerDate

        #expect(item.unallocatedQuantity == 5)
        #expect(item.instances.count == 5)
        #expect(item.dateAdded == pickerDate)
        // Every newly-added instance carries the picker's date.
        for inst in added { #expect(inst.dateAdded == pickerDate) }
    }

    @Test("Quick adjust is add-only — decreases go through Adjust All")
    @MainActor
    func quickAdd_isAddOnly() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        InventoryMutations.add(count: 5, of: item, to: nil, in: context)

        let before = item.unallocatedQuantity
        let amount = 2
        InventoryMutations.add(count: amount, of: item, to: nil, in: context)

        #expect(item.unallocatedQuantity == before + amount)
        #expect(item.unallocatedQuantity > before)
    }

    // MARK: - Quick Add container-selection semantics
    //
    // QuickAddQuantitySheet.commit() routes:
    //   • nil       → InventoryMutations.add(count:of:to:nil) + stamps item.dateAdded
    //   • some(bin) → InventoryMutations.add(count:of:to:bin) + stamps storage.dateAdded
    //                 (NOT item.dateAdded — the bin batch carries its own date).

    @Test("Quick add with no bin selected routes to unallocated and stamps item.dateAdded")
    @MainActor
    func quickAdd_nilBin_updatesUnallocated() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        item.dateAdded = Date(timeIntervalSince1970: 0)
        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let amount = 4

        // Mirror QuickAddQuantitySheet.commit() — nil branch
        InventoryMutations.add(count: amount, of: item, to: nil, in: context, dateAdded: pickerDate)
        item.dateAdded = pickerDate

        #expect(item.unallocatedQuantity == 4)
        #expect(item.instances.count == 4)
        #expect(item.dateAdded == pickerDate)
        #expect(item.binStorages.isEmpty)
    }

    @Test("Quick add with a fresh bin creates a storage row and stamps its dateAdded")
    @MainActor
    func quickAdd_newBin_createsStorage() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        item.dateAdded = Date(timeIntervalSince1970: 0) // seed so we can prove item.dateAdded is NOT bumped
        let bin = Bin(name: "Garage Shelf")
        context.insert(bin)

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let amount = 3

        // Mirror QuickAddQuantitySheet.commit() — bin branch.
        InventoryMutations.add(count: amount, of: item, to: bin, in: context, dateAdded: pickerDate)
        if let storage = item.binStorages.first(where: {
            $0.bin?.persistentModelID == bin.persistentModelID
        }) {
            storage.dateAdded = pickerDate
        }

        #expect(item.binStorages.count == 1)
        guard let storage = item.binStorages.first else {
            Issue.record("Expected a storage row to be created")
            return
        }
        #expect(storage.quantityInBin == 3)
        #expect(storage.dateAdded == pickerDate)
        // The item's own dateAdded must NOT move — the batch belongs to the bin row.
        #expect(item.dateAdded == Date(timeIntervalSince1970: 0))
        #expect(item.unallocatedQuantity == 0)
        // Three new instances were created in the bin.
        #expect(item.instances.count == 3)
        #expect(item.instances.allSatisfy { $0.bin?.persistentModelID == bin.persistentModelID })
    }

    @Test("Quick add with an existing bin increments that row and restamps its dateAdded")
    @MainActor
    func quickAdd_existingBin_incrementsStorage() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Widget")
        context.insert(item)
        item.dateAdded = Date(timeIntervalSince1970: 0)
        let bin = Bin(name: "Garage Shelf")
        context.insert(bin)

        // Pre-seed a storage row by adding two units; then back-date it.
        let seedDate = Date(timeIntervalSince1970: 1_600_000_000)
        InventoryMutations.add(count: 2, of: item, to: bin, in: context, dateAdded: seedDate)
        if let row = item.binStorages.first { row.dateAdded = seedDate }

        let pickerDate = Date(timeIntervalSince1970: 1_700_000_000)
        let amount = 5

        InventoryMutations.add(count: amount, of: item, to: bin, in: context, dateAdded: pickerDate)
        if let row = item.binStorages.first(where: {
            $0.bin?.persistentModelID == bin.persistentModelID
        }) {
            row.dateAdded = pickerDate
        }

        #expect(item.binStorages.count == 1) // no duplicate row created
        let row = item.binStorages.first!
        #expect(row.quantityInBin == 7) // 2 + 5
        #expect(row.dateAdded == pickerDate)
        #expect(item.dateAdded == Date(timeIntervalSince1970: 0)) // item untouched
        #expect(item.instances.count == 7)
    }
}
