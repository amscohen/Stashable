//
//  ItemDetailSaveTests.swift
//  InventoryTests
//
//  Behavior coverage for `ItemDetailSave`, the pure logic behind the
//  item edit form's save / merge / delete / duplicate-gate flow.
//  The view wraps these with three view-only signals the tests don't
//  touch: `dismiss()`, `isEditing = false`, and the recompute-alert
//  visibility flag (the function returns a `shouldPromptShelfLifeRecompute`
//  which these tests verify, but the alert being drawn is a view-layer
//  concern).
//

import Foundation
import Testing
import SwiftData
@testable import Stashable

@Suite("ItemDetailSave — save / merge / delete / dup gate")
@MainActor
struct ItemDetailSaveTests {

    // MARK: - Harness

    /// Shared across every test case in the suite. Spinning up 30+
    /// fresh `ModelContainer`s in one process (one per test) churns
    /// SwiftData's process-wide type metadata hard enough to tear
    /// down with `EXC_BREAKPOINT` on the way out. One container +
    /// fresh `ModelContext` per test is cheap and stable.
    private static let sharedContainer: ModelContainer = {
        let schema = Schema([
            Item.self, FoodItem.self, Bin.self,
            ItemInstance.self, CustomUnit.self, Tag.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        // Force-try: in-memory container creation can't realistically
        // fail; if it does the whole suite can't run anyway.
        return try! ModelContainer(for: schema, configurations: [config])
    }()

    /// Fresh isolated `ModelContext` on top of the shared container.
    /// Each test owns its context, so inserts don't leak across tests
    /// even though the container is shared.
    private func makeContainer() throws -> ModelContext {
        ModelContext(Self.sharedContainer)
    }

    /// Fresh item not yet attached to a context — the "new item"
    /// branch is keyed off `modelContext == nil`.
    private func freshItem(name: String = "Beans") -> Item {
        Item(name: name)
    }

    /// Default draft that mirrors a fresh item.
    private func freshDraft(_ item: Item) -> ItemDetailDraft {
        ItemDetailDraft(item: item)
    }

    // MARK: - Field commits

    @Test("name is trimmed before assignment")
    func nameTrimmed() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item)
        draft.name = "  Beans  "

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.name == "Beans")
    }

    @Test("empty barcode leaves existing untouched")
    func emptyBarcodePreserved() throws {
        let ctx = try makeContainer()
        let item = Item(name: "Beans"); item.barcode = "100"
        ctx.insert(item)
        let draft = ItemDetailDraft(item: item); draft.barcode = ""

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.barcode == "100",
                "empty draft barcode must not clear an existing one — the field is UI-disabled anyway")
    }

    @Test("new item with empty QR gets a minted ITM-prefixed one")
    func newItemMintsQR() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item)
        draft.name = "Beans"
        let gen = MockBarcodeGenerator()

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil, generator: gen, in: ctx
        )
        #expect(gen.lastPrefix == "ITM")
        #expect(item.qrCode?.hasPrefix("ITM") == true)
    }

    @Test("existing item with empty QR is NOT auto-minted")
    func existingItemNoMint() throws {
        let ctx = try makeContainer()
        let item = Item(name: "Beans"); item.qrCode = nil
        ctx.insert(item)
        let draft = ItemDetailDraft(item: item); draft.qrCode = ""
        let gen = MockBarcodeGenerator()

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil, generator: gen, in: ctx
        )
        #expect(gen.generateCallCount == 0)
        #expect(item.qrCode == nil)
    }

    @Test("typed QR value wins over auto-mint even on new item")
    func typedQRWins() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item); draft.qrCode = "ITM-TYPED"

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.qrCode == "ITM-TYPED")
    }

    @Test("empty price → nil; comma price parses")
    func priceParsing() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item); draft.price = ""

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.price == nil)

        draft.price = "4,99"
        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.price == 4.99,
                "comma should parse as decimal separator for locales that use it")
    }

    @Test("structured measurement writes when both halves populated")
    func measurementWritten() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item)
        draft.defaultMeasurementValueText = "12"
        draft.defaultMeasurementUnitID = "oz"

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.defaultMeasurement?.value == 12)
        #expect(item.defaultMeasurement?.unitIdentifier == "oz")
    }

    @Test("partial measurement nils out the field")
    func partialMeasurementNils() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X")
        item.defaultMeasurement = StashableMeasurement(value: 1, unitIdentifier: "oz")
        ctx.insert(item)
        let draft = ItemDetailDraft(item: item)
        draft.defaultMeasurementUnitID = ""  // user cleared the unit

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.defaultMeasurement == nil)
    }

    @Test("thumbnailIndex clamps to photo count")
    func thumbnailClamp() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item)
        let photos = [Data([1, 2]), Data([3, 4])]

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: photos, thumbnailIndex: 99,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.thumbnailIndex == 1,
                "out-of-bounds thumbnail index should clamp to last photo")
    }

    @Test("thumbnailIndex with zero photos clamps to 0")
    func thumbnailClampZero() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item)

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 5,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.thumbnailIndex == 0)
    }

    @Test("tags are assigned verbatim")
    func tagsAssigned() throws {
        let ctx = try makeContainer()
        let tagA = Tag(name: "Red", color: "#FF0000")
        let tagB = Tag(name: "Blue", color: "#0000FF")
        ctx.insert(tagA); ctx.insert(tagB)
        let item = freshItem()
        let draft = freshDraft(item); draft.name = "X"

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [tagA, tagB], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(Set(item.tags.map(\.name)) == ["Red", "Blue"])
    }

    // MARK: - Instance delta reconciliation

    @Test("unallocated delta +3 adds three unallocated instances")
    func unallocatedAddPositive() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item); draft.name = "X"
        draft.unallocatedQuantity = 3

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.unallocatedInstanceCount == 3)
    }

    @Test("unallocated delta -2 removes two unallocated instances")
    func unallocatedRemoveNegative() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        InventoryMutations.add(count: 5, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)
        draft.unallocatedQuantity = 3  // was 5, now 3

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.unallocatedInstanceCount == 3)
    }

    @Test("unallocated delta 0 is a no-op")
    func unallocatedNoOp() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        InventoryMutations.add(count: 2, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)  // mirrors 2

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.unallocatedInstanceCount == 2)
    }

    @Test("selectedBin with enough unallocated → moves, doesn't add")
    func binTargetMoves() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        let bin = Bin(name: "Pantry"); ctx.insert(bin)
        InventoryMutations.add(count: 5, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)
        draft.unallocatedQuantity = 5  // keep total unallocated-side unchanged

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: bin, binQuantity: 3,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.activeCount(in: bin) == 3)
        #expect(item.unallocatedInstanceCount == 2)
    }

    @Test("selectedBin exceeds unallocated → moves what's available, adds the rest")
    func binTargetMovesAndAdds() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        let bin = Bin(name: "Pantry"); ctx.insert(bin)
        InventoryMutations.add(count: 2, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)
        draft.unallocatedQuantity = 2

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: bin, binQuantity: 5,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.activeCount(in: bin) == 5,
                "2 moved + 3 added = 5 in bin")
        #expect(item.unallocatedInstanceCount == 0)
    }

    @Test("binQuantity 0 does nothing even with a selectedBin")
    func binTargetZero() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        let bin = Bin(name: "Pantry"); ctx.insert(bin)
        InventoryMutations.add(count: 2, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)
        draft.unallocatedQuantity = 2

        _ = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: bin, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(item.activeCount(in: bin) == 0)
        #expect(item.unallocatedInstanceCount == 2)
    }

    // MARK: - FoodItem promotion

    @Test("new item with pending nutrition facts promotes to FoodItem")
    @available(iOS 26.0, *)
    func foodItemPromotion() throws {
        let ctx = try makeContainer()
        let item = freshItem()
        let draft = freshDraft(item); draft.name = "Yogurt"
        let facts = NutritionFacts()

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: facts,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(outcome.promotedItem is FoodItem,
                "a fresh item with nutrition facts should surface a FoodItem promotion to the caller")
        #expect(outcome.promotedItem?.name == "Yogurt")
    }

    @Test("existing item with nutrition facts takes them without promotion")
    @available(iOS 26.0, *)
    func existingItemNoPromotion() throws {
        let ctx = try makeContainer()
        let item = Item(name: "Beans"); ctx.insert(item)
        let draft = ItemDetailDraft(item: item)
        let facts = NutritionFacts()

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: facts,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(outcome.promotedItem == nil)
        #expect(item.nutritionFacts != nil)
    }

    // MARK: - wasNewItem signal

    @Test("wasNewItem true for a fresh item, false for an existing one")
    func wasNewItemSignal() throws {
        let ctx = try makeContainer()

        let fresh = freshItem()
        let o1 = ItemDetailSave.performSave(
            item: fresh, draft: freshDraft(fresh), selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(o1.wasNewItem)

        let existing = Item(name: "X"); ctx.insert(existing)
        let o2 = ItemDetailSave.performSave(
            item: existing, draft: ItemDetailDraft(item: existing), selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(!o2.wasNewItem)
    }

    // MARK: - Shelf-life recompute signal

    @Test("shelf-life unchanged → no prompt")
    func shelfLifeUnchangedNoPrompt() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); item.shelfLifeYears = 3; ctx.insert(item)
        InventoryMutations.add(count: 1, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)  // mirrors 3 / originalShelfLifeYears 3

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(!outcome.shouldPromptShelfLifeRecompute)
    }

    @Test("shelf-life changed with active instances → prompt")
    func shelfLifeChangedActivePrompts() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); item.shelfLifeYears = 2; ctx.insert(item)
        InventoryMutations.add(count: 2, of: item, to: nil, in: ctx)
        let draft = ItemDetailDraft(item: item)
        draft.shelfLifeYears = 5  // changed from original 2

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(outcome.shouldPromptShelfLifeRecompute)
        #expect(draft.originalShelfLifeYears == 5,
                "originalShelfLifeYears should be re-anchored so a second save doesn't re-prompt")
    }

    @Test("shelf-life changed but no active instances → no prompt")
    func shelfLifeChangedNoInstancesNoPrompt() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); item.shelfLifeYears = 2; ctx.insert(item)
        let draft = ItemDetailDraft(item: item)
        draft.shelfLifeYears = 5

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(!outcome.shouldPromptShelfLifeRecompute)
    }

    @Test("shelf-life changed on a BRAND-NEW item → no prompt")
    func shelfLifeChangedNewItemNoPrompt() throws {
        let ctx = try makeContainer()
        let item = freshItem()  // not yet in a context
        let draft = freshDraft(item)
        draft.shelfLifeYears = 5  // was 1 via Item default

        let outcome = ItemDetailSave.performSave(
            item: item, draft: draft, selectedBin: nil, binQuantity: 0,
            selectedTags: [], photos: [], thumbnailIndex: 0,
            lastLocationPhoto: nil, currentBin: nil,
            pendingNutritionFacts: nil,
            generator: MockBarcodeGenerator(), in: ctx
        )
        #expect(!outcome.shouldPromptShelfLifeRecompute,
                "new items don't get prompted — their instances were created with the right formula")
    }

    // MARK: - Merge

    @Test("merge adds draft quantity (min 1) to existing item")
    func mergeAddsQty() throws {
        let ctx = try makeContainer()
        let existing = Item(name: "Beans"); ctx.insert(existing)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.unallocatedQuantity = 3

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: nil, binQuantity: 0, photos: [], in: ctx
        )
        #expect(existing.unallocatedInstanceCount == 3)
    }

    @Test("merge with zero draft qty still adds 1")
    func mergeMinimumOne() throws {
        let ctx = try makeContainer()
        let existing = Item(name: "Beans"); ctx.insert(existing)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.unallocatedQuantity = 0

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: nil, binQuantity: 0, photos: [], in: ctx
        )
        #expect(existing.unallocatedInstanceCount == 1,
                "draft qty of 0 is still a +1 — the user went through the add flow")
    }

    @Test("merge splits between bin and unallocated when binQuantity < draftQty")
    func mergeBinSplit() throws {
        let ctx = try makeContainer()
        let existing = Item(name: "Beans"); ctx.insert(existing)
        let bin = Bin(name: "Pantry"); ctx.insert(bin)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.unallocatedQuantity = 5

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: bin, binQuantity: 3, photos: [], in: ctx
        )
        #expect(existing.activeCount(in: bin) == 3)
        #expect(existing.unallocatedInstanceCount == 2)
    }

    @Test("merge appends draft notes to existing, with newline when both present")
    func mergeNotesAppend() throws {
        let ctx = try makeContainer()
        let existing = Item(name: "Beans"); existing.notes = "prior"; ctx.insert(existing)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.notes = "fresh"
        draft.unallocatedQuantity = 1

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: nil, binQuantity: 0, photos: [], in: ctx
        )
        #expect(existing.notes == "prior\nfresh")
    }

    @Test("merge into empty existing notes: no leading newline")
    func mergeNotesFirstEntry() throws {
        let ctx = try makeContainer()
        let existing = Item(name: "Beans"); existing.notes = ""; ctx.insert(existing)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.notes = "fresh"
        draft.unallocatedQuantity = 1

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: nil, binQuantity: 0, photos: [], in: ctx
        )
        #expect(existing.notes == "fresh")
    }

    @Test("merge photos: dedup by content against existing")
    func mergePhotosDedup() throws {
        let ctx = try makeContainer()
        let dup = Data([1, 2])
        let existing = Item(name: "Beans"); existing.photos = [dup]; ctx.insert(existing)
        let draft = ItemDetailDraft(item: Item(name: ""))
        draft.unallocatedQuantity = 1
        let newPhoto = Data([3, 4])

        ItemDetailSave.performMerge(
            draft: draft, intoExisting: existing,
            selectedBin: nil, binQuantity: 0,
            photos: [dup, newPhoto], in: ctx
        )
        #expect(existing.photos.count == 2,
                "duplicate content must not be appended a second time")
        #expect(existing.photos.contains(newPhoto))
    }

    // MARK: - Delete

    @Test("delete removes the item from the context")
    func deleteRemoves() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        try ctx.save()
        let id = item.persistentModelID
        #expect(try ctx.fetch(FetchDescriptor<Item>()).contains { $0.persistentModelID == id })

        ItemDetailSave.performDelete(item, in: ctx)
        #expect(try !ctx.fetch(FetchDescriptor<Item>()).contains { $0.persistentModelID == id })
    }

    @Test("delete cascades to child instances")
    func deleteCascadesInstances() throws {
        let ctx = try makeContainer()
        let item = Item(name: "X"); ctx.insert(item)
        InventoryMutations.add(count: 3, of: item, to: nil, in: ctx)
        try ctx.save()
        let itemID = item.persistentModelID
        let instanceCountForThisItem: (ModelContext) throws -> Int = { ctx in
            try ctx.fetch(FetchDescriptor<ItemInstance>())
                .filter { $0.item?.persistentModelID == itemID }
                .count
        }
        #expect(try instanceCountForThisItem(ctx) == 3)

        ItemDetailSave.performDelete(item, in: ctx)
        #expect(try instanceCountForThisItem(ctx) == 0,
                "Item → ItemInstance is cascade; delete must take the units with it")
    }

    // MARK: - Duplicate candidate builder

    @Test("buildDuplicateCandidate reconstructs weight as 'value unit'")
    func dupCandidateWeight() throws {
        let item = freshItem()
        let draft = freshDraft(item)
        draft.defaultMeasurementValueText = "12"
        draft.defaultMeasurementUnitID = "oz"

        let candidate = ItemDetailSave.buildDuplicateCandidate(
            draft: draft, selectedTags: []
        )
        #expect(candidate.weight == "12 oz")
    }

    @Test("buildDuplicateCandidate: partial measurement → nil weight")
    func dupCandidatePartialWeight() throws {
        let item = freshItem()
        let draft = freshDraft(item)
        draft.defaultMeasurementValueText = "12"
        draft.defaultMeasurementUnitID = ""

        let candidate = ItemDetailSave.buildDuplicateCandidate(
            draft: draft, selectedTags: []
        )
        #expect(candidate.weight == nil)
    }

    @Test("buildDuplicateCandidate: empty barcode/qr map to nil")
    func dupCandidateEmptyIdentifiers() throws {
        let item = freshItem()
        let draft = freshDraft(item)

        let candidate = ItemDetailSave.buildDuplicateCandidate(
            draft: draft, selectedTags: []
        )
        #expect(candidate.barcode == nil)
        #expect(candidate.qrCode == nil)
    }

    @Test("buildDuplicateCandidate: tag IDs are gathered into a Set")
    func dupCandidateTagIDs() throws {
        let ctx = try makeContainer()
        let a = Tag(name: "A", color: "#000000")
        let b = Tag(name: "B", color: "#000000")
        ctx.insert(a); ctx.insert(b)
        try ctx.save()
        let item = freshItem()
        let draft = freshDraft(item)

        let candidate = ItemDetailSave.buildDuplicateCandidate(
            draft: draft, selectedTags: [a, b]
        )
        #expect(candidate.tagIDs.count == 2)
    }
}
