//
//  ItemInstanceTests.swift
//  InventoryTests
//
//  Coverage for the `ItemInstance` model — the per-physical-unit row
//  introduced in Schema V4. The dual-write contract is exercised
//  end-to-end in `InventoryIntegrationTests`; this suite pins the
//  smaller, model-local invariants (effective measurement fallback,
//  labeled flag, fault resolution).
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("ItemInstance Model Tests", .serialized)
@MainActor
struct ItemInstanceTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    // MARK: - Defaults

    @Test("ItemInstance defaults: nil bin, no QR, zero notes, today-ish dates")
    func defaults() {
        let before = Date()
        let inst = ItemInstance()
        let after = Date()

        #expect(inst.bin == nil)
        #expect(inst.item == nil)
        #expect(inst.qrCode == nil)
        #expect(inst.price == nil)
        #expect(inst.measurement == nil)
        #expect(inst.notes == "")
        #expect(inst.dateAdded >= before)
        #expect(inst.dateAdded <= after)
        #expect(inst.timestamp >= before)
        #expect(inst.timestamp <= after)
        #expect(inst.lastLocationPhoto == nil)
    }

    @Test("isLabeled tracks qrCode presence")
    func isLabeled() {
        let unlabeled = ItemInstance()
        #expect(unlabeled.isLabeled == false)

        let labeled = ItemInstance(qrCode: "QR-123")
        #expect(labeled.isLabeled == true)
    }

    // MARK: - effectiveMeasurement fallback

    @Test("effectiveMeasurement returns the instance's own value when set")
    func effectiveOwnValue() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Olive oil")
        item.defaultMeasurement = StashableMeasurement(value: 500, unitIdentifier: "ml")
        context.insert(item)

        let measured = StashableMeasurement(value: 480, unitIdentifier: "ml")
        let inst = ItemInstance(item: item, measurement: measured)
        context.insert(inst)

        #expect(inst.effectiveMeasurement == measured)
    }

    @Test("effectiveMeasurement falls back to the parent item's default when nil")
    func effectiveFallsBack() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Olive oil")
        let spec = StashableMeasurement(value: 500, unitIdentifier: "ml")
        item.defaultMeasurement = spec
        context.insert(item)

        let inst = ItemInstance(item: item)
        context.insert(inst)

        #expect(inst.effectiveMeasurement == spec)
    }

    @Test("effectiveMeasurement is nil when neither instance nor item carry a measurement")
    func effectiveNilWhenAbsent() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Generic")
        context.insert(item)
        let inst = ItemInstance(item: item)
        context.insert(inst)

        #expect(inst.effectiveMeasurement == nil)
    }

    // MARK: - effectivePrice fallback

    @Test("effectivePrice returns the instance's own value when set")
    func effectivePriceOwnValue() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        item.price = 4.99
        context.insert(item)

        let inst = ItemInstance(item: item, price: 3.49)
        context.insert(inst)

        #expect(inst.effectivePrice == 3.49)
    }

    @Test("effectivePrice falls back to the parent item's SKU price when nil")
    func effectivePriceFallsBack() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        item.price = 4.99
        context.insert(item)

        let inst = ItemInstance(item: item)
        context.insert(inst)

        #expect(inst.effectivePrice == 4.99,
                "a unit with no override should report the SKU default — without this, spend math would count the unit as free")
    }

    @Test("effectivePrice is nil when neither instance nor item carry a price")
    func effectivePriceNilWhenAbsent() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Beans")
        context.insert(item)
        let inst = ItemInstance(item: item)
        context.insert(inst)

        #expect(inst.effectivePrice == nil)
    }

    // MARK: - Fault resolution

    @Test("resolveFaultsForDeletion touches lastLocationPhoto without crashing")
    func resolveFaults() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Item")
        context.insert(item)
        let inst = ItemInstance(item: item)
        inst.lastLocationPhoto = "where".data(using: .utf8)
        context.insert(inst)
        try context.save()

        // Should not crash even after a save round-trip leaves the
        // external-storage blob faulted out.
        inst.resolveFaultsForDeletion()
        #expect(inst.lastLocationPhoto != nil)
    }

    // MARK: - Relationship cascade rules

    @Test("Deleting the parent Item cascades its instances")
    func itemDeleteCascadesInstances() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Cascade")
        context.insert(item)
        TestUtilities.makeInstances(item: item, count: 3, in: context)
        try context.save()

        #expect(item.instances.count == 3)
        item.resolveFaultsForDeletion()
        context.delete(item)
        try context.save()

        let remaining = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(remaining.isEmpty, "Item.instances cascade should remove every instance")
    }

    @Test("Deleting a Bin orphans (nullifies) its instances rather than destroying them")
    func binDeleteNullifiesInstances() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let item = Item(name: "Survive")
        let bin = Bin(name: "Doomed Bin")
        context.insert(item)
        context.insert(bin)
        TestUtilities.makeInstances(item: item, bin: bin, count: 2, in: context)
        try context.save()

        #expect(item.instances.count == 2)
        #expect(item.instances.allSatisfy { $0.bin === bin })

        context.delete(bin)
        try context.save()

        let survivors = try context.fetch(FetchDescriptor<ItemInstance>())
        #expect(survivors.count == 2, "Bin delete should NOT destroy instances")
        #expect(survivors.allSatisfy { $0.bin == nil }, "Bin nullify rule should orphan, not cascade")
    }

    // MARK: - Expiration date (V5: stored, with formula on `computedExpirationDate`)

    @Test("computedExpirationDate is dateAdded + parent shelfLifeYears")
    func computedFromShelfLife() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = Item(name: "Yogurt")
        context.insert(item)
        item.shelfLifeYears = 2

        let added = Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 27))!
        let inst = ItemInstance(item: item, dateAdded: added)
        context.insert(inst)
        try context.save()

        let expected = Calendar.current.date(byAdding: .year, value: 2, to: added)
        #expect(inst.computedExpirationDate == expected)
    }

    @Test("computedExpirationDate tracks shelfLifeYears changes (stored expirationDate does not)")
    func computedFollowsShelfLifeChange() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = Item(name: "Cheese")
        context.insert(item)
        item.shelfLifeYears = 1

        let added = Date()
        let inst = ItemInstance(item: item, dateAdded: added,
                                expirationDate: Calendar.current.date(byAdding: .year, value: 1, to: added))
        context.insert(inst)

        let storedAtOneYear = inst.expirationDate
        let computedAtOneYear = inst.computedExpirationDate

        // User edits shelf life — formula tracks; stored stays put.
        item.shelfLifeYears = 5
        let storedAtFive = inst.expirationDate
        let computedAtFive = inst.computedExpirationDate

        #expect(storedAtOneYear == storedAtFive, "Stored expiration is static — shelf-life edits don't move it")
        #expect(computedAtOneYear != nil)
        #expect(computedAtFive != nil)
        #expect(computedAtFive! > computedAtOneYear!, "Formula tracks shelf-life changes")
    }

    @Test("computedExpirationDate tracks dateAdded changes (stored expirationDate does not)")
    func computedFollowsDateAdded() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = Item(name: "Anything")
        context.insert(item)

        let early = Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 1))!
        let later = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let inst = ItemInstance(item: item, dateAdded: early,
                                expirationDate: Calendar.current.date(byAdding: .year, value: 1, to: early))
        context.insert(inst)
        let storedEarly = inst.expirationDate
        let computedEarly = inst.computedExpirationDate

        inst.dateAdded = later
        let storedLater = inst.expirationDate
        let computedLater = inst.computedExpirationDate

        #expect(storedEarly == storedLater, "Stored expiration is static — moving dateAdded doesn't move it")
        #expect(computedEarly != nil)
        #expect(computedLater != nil)
        #expect(computedLater! > computedEarly!, "Formula tracks dateAdded changes")
    }

    @Test("computedExpirationDate is nil when the instance has no parent item")
    func computedNilWithoutItem() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let inst = ItemInstance(item: nil, dateAdded: Date())
        context.insert(inst)
        try context.save()
        #expect(inst.computedExpirationDate == nil)
    }

    // MARK: - hasOverriddenExpiration

    @Test("hasOverriddenExpiration is false when stored matches the formula day-precision")
    func notOverriddenWhenMatchingFormula() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = Item(name: "Yogurt")
        context.insert(item)
        item.shelfLifeYears = 2

        let added = Date()
        let formula = Calendar.current.date(byAdding: .year, value: 2, to: added)
        let inst = ItemInstance(item: item, dateAdded: added, expirationDate: formula)
        context.insert(inst)
        #expect(inst.hasOverriddenExpiration == false)
    }

    @Test("hasOverriddenExpiration is true when the user picks a different date")
    func overriddenWhenDateDiffers() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = Item(name: "Yogurt")
        context.insert(item)
        item.shelfLifeYears = 2

        let added = Date()
        let formula = Calendar.current.date(byAdding: .year, value: 2, to: added)
        let earlier = Calendar.current.date(byAdding: .month, value: -3, to: formula!)
        let inst = ItemInstance(item: item, dateAdded: added, expirationDate: earlier)
        context.insert(inst)
        #expect(inst.hasOverriddenExpiration == true)
    }

    // MARK: - Status

    @Test("New instances default to .active status with nil consumedDate")
    func statusDefaults() {
        let inst = ItemInstance()
        #expect(inst.status == .active)
        #expect(inst.isActive)
        #expect(!inst.isConsumed)
        #expect(inst.consumedDate == nil)
    }

    @Test("status round-trips through the typed accessor")
    func statusRoundTrip() {
        let inst = ItemInstance()
        inst.status = .consumed
        #expect(inst.status == .consumed)
        #expect(inst.isConsumed)
        #expect(inst.statusRaw == "consumed")
    }

    @Test("New instance inherits parent item's defaultMeasurement when no measurement passed")
    func inheritsDefaultMeasurement() {
        let item = Item(name: "Beans")
        item.defaultMeasurement = StashableMeasurement(value: 12, unitIdentifier: "oz")

        let inst = ItemInstance(item: item)
        #expect(inst.measurement == item.defaultMeasurement)
    }

    @Test("Caller-provided measurement wins over parent default")
    func explicitMeasurementOverridesDefault() {
        let item = Item(name: "Beans")
        item.defaultMeasurement = StashableMeasurement(value: 12, unitIdentifier: "oz")
        let perUnit = StashableMeasurement(value: 11.5, unitIdentifier: "oz")

        let inst = ItemInstance(item: item, measurement: perUnit)
        #expect(inst.measurement == perUnit)
    }

    @Test("Item with no default leaves new instance measurement nil")
    func noDefaultLeavesNil() {
        let item = Item(name: "Beans")
        // defaultMeasurement intentionally not set.
        let inst = ItemInstance(item: item)
        #expect(inst.measurement == nil)
    }
}
