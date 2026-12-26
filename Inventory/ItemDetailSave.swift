//
//  ItemDetailSave.swift
//  Inventory
//
//  The pure logic behind `ItemDetailView`'s save / merge / delete
//  flow. Pulled out of the view so it's testable without mounting
//  SwiftUI — the view's methods now call these static functions and
//  apply the returned `SaveOutcome` to their own @State / Environment.
//
//  View-layer side effects (dismiss, isEditing toggle, alert
//  visibility) are surfaced as fields on `SaveOutcome` instead of
//  being mutated inline. Everything else — writes to `item` and
//  `ItemInstance` rows, `ModelContext.save()` — happens here.
//

import Foundation
import SwiftData

enum ItemDetailSave {

    /// Signals the view needs after a save returns. Nil fields mean
    /// "no action."
    struct SaveOutcome {
        /// If non-nil, the view's `@State item` should be swapped for
        /// this instance before any further UI reads — a `FoodItem`
        /// promotion of a brand-new row with detected nutrition
        /// facts. The caller is responsible for the reassign.
        var promotedItem: Item?

        /// True when the user changed shelf life on an existing item
        /// that has active instances. The view surfaces a bulk
        /// recompute prompt.
        var shouldPromptShelfLifeRecompute: Bool = false

        /// True when the saved item was brand-new (just inserted).
        /// Lets the view pick dismiss-vs-leave-editing.
        var wasNewItem: Bool = false
    }

    // MARK: - Save

    /// Commit the draft form state to `item`, reconcile instances,
    /// save the context. Static. No side effects on the view.
    ///
    /// Caller passes:
    ///   - `item`: the live item being edited (or a fresh unsaved one
    ///     for new-item flows).
    ///   - `draft`: the scalar form state.
    ///   - `selectedBin` / `binQuantity`: optional bin-targeted
    ///     quantity (the "N units go to this bin" slot).
    ///   - `selectedTags`, `photos`, `thumbnailIndex`,
    ///     `lastLocationPhoto`, `currentBin`: non-draft state the
    ///     view still owns directly.
    ///   - `pendingNutritionFacts`: smart-analysis output to attach.
    ///   - `generator`: injected so tests can assert on the minted QR
    ///     prefix.
    ///   - `context`: destination.
    @MainActor
    static func performSave(
        item: Item,
        draft: ItemDetailDraft,
        selectedBin: Bin?,
        binQuantity: Int,
        selectedTags: [Tag],
        photos: [Data],
        thumbnailIndex: Int,
        lastLocationPhoto: Data?,
        currentBin: Bin?,
        pendingNutritionFacts: NutritionFacts?,
        generator: any BarcodeGenerating,
        in context: ModelContext
    ) -> SaveOutcome {
        var outcome = SaveOutcome()
        outcome.wasNewItem = item.modelContext == nil

        // Target that every write below lands on. Starts as the
        // passed-in item; swapped to a FoodItem below when a new
        // row was flagged for nutrition promotion.
        var target: Item = item

        // FoodItem promotion: a brand-new row with detected nutrition
        // facts gets its subclass swap so list views pick up the leaf
        // glyph. Only done for *new* items; existing rows just take
        // the nutrition value directly.
        if outcome.wasNewItem,
           pendingNutritionFacts != nil,
           !(target is FoodItem),
           #available(iOS 26.0, *) {
            target = FoodItem(name: "")
            outcome.promotedItem = target
        }
        if let facts = pendingNutritionFacts {
            target.nutritionFacts = facts
        }

        target.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)

        // Factory barcode: never auto-generate. Only update when the
        // caller supplied a non-empty string.
        if !draft.barcode.isEmpty {
            target.barcode = draft.barcode
        }

        // App-generated QR: use typed value if present; auto-mint for
        // new items so every item ships with a printable identity.
        if !draft.qrCode.isEmpty {
            target.qrCode = draft.qrCode
        } else if outcome.wasNewItem {
            target.qrCode = generator.generateUniqueBarcode(prefix: "ITM")
        }

        target.notes = draft.notes
        target.dateAdded = draft.dateAdded

        let priceStr = draft.price.trimmingCharacters(in: .whitespaces)
        target.price = priceStr.isEmpty
            ? nil
            : Double(priceStr.replacingOccurrences(of: ",", with: "."))

        // Structured measurement: both halves empty → nil (user
        // cleared it). Both populated → write. Partial state → nil
        // so stale values don't survive a half-cleared edit.
        let measurementValue = Double(
            draft.defaultMeasurementValueText
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
        )
        let measurementUnit = draft.defaultMeasurementUnitID
            .trimmingCharacters(in: .whitespaces)
        if let v = measurementValue, !measurementUnit.isEmpty {
            target.defaultMeasurement = StashableMeasurement(
                value: v, unitIdentifier: measurementUnit
            )
        } else {
            target.defaultMeasurement = nil
        }
        target.shelfLifeYears = draft.shelfLifeYears

        target.photos = photos
        target.thumbnailIndex = min(thumbnailIndex, max(0, photos.count - 1))
        target.lastLocationPhoto = lastLocationPhoto
        target.tags = selectedTags
        target.currentBin = currentBin

        // Insert before any quantity mutations so InventoryMutations
        // can attach new ItemInstance rows to a context-backed item.
        if outcome.wasNewItem {
            context.insert(target)
        }

        // Reconcile unallocated quantity against the draft.
        let desiredUnallocated = draft.unallocatedQuantity
        let currentUnallocated = target.unallocatedInstanceCount
        let unallocatedDelta = desiredUnallocated - currentUnallocated
        if unallocatedDelta > 0 {
            InventoryMutations.add(
                count: unallocatedDelta, of: target, to: nil,
                in: context, dateAdded: draft.dateAdded
            )
        } else if unallocatedDelta < 0 {
            InventoryMutations.remove(
                count: -unallocatedDelta, of: target, from: nil, in: context
            )
        }

        // Bin-targeted slot: move from unallocated first (preferred),
        // top up with fresh adds if the user wanted more units in
        // the bin than we had unallocated.
        if let bin = selectedBin, binQuantity > 0 {
            let unallocatedAvailable = target.unallocatedInstanceCount
            let toMove = min(binQuantity, unallocatedAvailable)
            let toAdd = binQuantity - toMove
            if toMove > 0 {
                InventoryMutations.moveUnallocated(
                    count: toMove, of: target, to: bin, in: context
                )
            }
            if toAdd > 0 {
                InventoryMutations.add(
                    count: toAdd, of: target, to: bin,
                    in: context, dateAdded: draft.dateAdded
                )
            }
        }

        try? context.save()

        // Post-save: shelf-life recompute prompt for existing items
        // where the user changed the value AND the item has active
        // instances. New items don't get prompted — their instances
        // were created with the current formula.
        let shelfLifeChanged = !outcome.wasNewItem
            && draft.originalShelfLifeYears != draft.shelfLifeYears
        let hasActiveInstances = target.activeInstances.count > 0
        if shelfLifeChanged && hasActiveInstances {
            outcome.shouldPromptShelfLifeRecompute = true
            // Update the captured original so a second save in the
            // same session doesn't re-prompt for the same change.
            draft.originalShelfLifeYears = draft.shelfLifeYears
        }

        return outcome
    }

    // MARK: - Merge (duplicate resolution)

    /// Fold the current draft into an existing item rather than
    /// inserting a new row. Called when the duplicate prompt returns
    /// "Merge" on a specific match.
    @MainActor
    static func performMerge(
        draft: ItemDetailDraft,
        intoExisting existing: Item,
        selectedBin: Bin?,
        binQuantity: Int,
        photos: [Data],
        in context: ModelContext
    ) {
        // Draft qty is at least 1 — a Quick-Add-like flow with
        // zero units would still be considered a +1 of the existing
        // item (the user went through the "add this item" screen).
        let draftQty = max(1, draft.unallocatedQuantity)

        if let bin = selectedBin, binQuantity > 0 {
            let toBin = min(binQuantity, draftQty)
            if toBin > 0 {
                InventoryMutations.add(
                    count: toBin, of: existing, to: bin,
                    in: context, dateAdded: draft.dateAdded
                )
            }
            let remaining = draftQty - toBin
            if remaining > 0 {
                InventoryMutations.add(
                    count: remaining, of: existing, to: nil,
                    in: context, dateAdded: draft.dateAdded
                )
            }
        } else {
            InventoryMutations.add(
                count: draftQty, of: existing, to: nil,
                in: context, dateAdded: draft.dateAdded
            )
        }

        if !draft.notes.isEmpty {
            existing.notes = existing.notes.isEmpty
                ? draft.notes
                : existing.notes + "\n" + draft.notes
        }

        // Deduped photo copy. We don't try to merge thumbnails —
        // the existing one wins.
        for photo in photos where !existing.photos.contains(photo) {
            existing.photos.append(photo)
        }

        try? context.save()
    }

    // MARK: - Delete

    @MainActor
    static func performDelete(_ item: Item, in context: ModelContext) {
        item.resolveFaultsForDeletion()
        context.delete(item)
        try? context.save()
    }

    // MARK: - Duplicate gating

    /// Build the `DuplicateCandidate` the detector expects. Keeps the
    /// draft→detector adapter in one place so the duplicate prompt
    /// stays in sync with what the save actually writes.
    @MainActor
    static func buildDuplicateCandidate(
        draft: ItemDetailDraft,
        selectedTags: [Tag]
    ) -> DuplicateCandidate {
        let priceStr = draft.price.trimmingCharacters(in: .whitespaces)
        // Duplicate-detection expects a free-form weight string.
        // Format the structured measurement back to "12 oz" so fuzzy
        // matching against legacy items' `weight` strings still works.
        let weightForDupCheck: String? = {
            let valueStr = draft.defaultMeasurementValueText
                .trimmingCharacters(in: .whitespaces)
            let unitStr = draft.defaultMeasurementUnitID
                .trimmingCharacters(in: .whitespaces)
            guard !valueStr.isEmpty, !unitStr.isEmpty else { return nil }
            return "\(valueStr) \(unitStr)"
        }()
        return DuplicateCandidate(
            name: draft.name,
            barcode: draft.barcode.isEmpty ? nil : draft.barcode,
            qrCode: draft.qrCode.isEmpty ? nil : draft.qrCode,
            notes: draft.notes,
            price: priceStr.isEmpty
                ? nil
                : Double(priceStr.replacingOccurrences(of: ",", with: ".")),
            weight: weightForDupCheck,
            tagIDs: Set(selectedTags.map { $0.persistentModelID })
        )
    }
}
