//
//  ItemDetailDraftTests.swift
//  InventoryTests
//
//  Hydration coverage for `ItemDetailDraft`. The draft is the scalar
//  form-state object `ItemDetailView` holds; these tests pin that
//  the constructor reads every field off the item without silently
//  dropping or re-defaulting values. Equivalent of the hydration
//  slice of `QuickAddControllerTests`, scoped to the Item-edit form.
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("ItemDetailDraft hydration", .serialized)
@MainActor
struct ItemDetailDraftTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    @Test("Draft mirrors a populated item's scalar fields")
    func hydrateFromPopulatedItem() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        let item = Item(name: "Beans")
        item.barcode = "100"
        item.qrCode = "ITM-1"
        item.price = 4.99
        item.notes = "existing notes"
        item.dateAdded = date
        item.shelfLifeYears = 3
        item.defaultMeasurement = StashableMeasurement(value: 15, unitIdentifier: "oz")
        ctx.insert(item)
        InventoryMutations.add(count: 2, of: item, to: nil, in: ctx)

        let draft = ItemDetailDraft(item: item)

        #expect(draft.name == "Beans")
        #expect(draft.unallocatedQuantity == 2)
        #expect(draft.barcode == "100")
        #expect(draft.qrCode == "ITM-1")
        #expect(draft.price == "4.99")
        #expect(draft.notes == "existing notes")
        #expect(draft.dateAdded == date)
        #expect(draft.shelfLifeYears == 3)
        #expect(draft.originalShelfLifeYears == 3,
                "captured at init so a later shelfLifeYears edit stays detectable")
        #expect(draft.defaultMeasurementValueText == "15.0")
        #expect(draft.defaultMeasurementUnitID == "oz")
    }

    @Test("Draft falls back to legacy `weight` when defaultMeasurement is nil")
    func hydrateFromLegacyWeight() throws {
        let container = try makeContainer()
        let ctx = container.mainContext

        let item = Item(name: "Olive oil")
        item.weight = "500 ml"
        ctx.insert(item)

        let draft = ItemDetailDraft(item: item)

        #expect(draft.defaultMeasurementValueText == "500.0")
        #expect(draft.defaultMeasurementUnitID == "ml")
    }

    @Test("Draft is empty-ish for a brand-new item")
    func hydrateFromFreshItem() throws {
        let item = Item(name: "")
        let draft = ItemDetailDraft(item: item)

        #expect(draft.name == "")
        #expect(draft.barcode == "")
        #expect(draft.qrCode == "")
        #expect(draft.price == "")
        #expect(draft.notes == "")
        #expect(draft.unallocatedQuantity == 0)
        #expect(draft.defaultMeasurementValueText == "")
        #expect(draft.defaultMeasurementUnitID == "")
    }
}
