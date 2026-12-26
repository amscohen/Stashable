//
//  ItemDetailDraft.swift
//  Inventory
//
//  Scalar form-field state for `ItemDetailView`. Pulled out so the
//  view's property list stops being 40+ `@State` scalars and so
//  future tests can exercise draft hydration and save-shape without
//  mounting the view. Mirrors the role of `QuickAddController` on
//  the Quick Add flow, scoped narrower — it holds *draft* text, not
//  the save pipeline.
//
//  The view owns an instance via `@State` and drives SwiftUI
//  bindings against its properties. Save / delete / merge logic
//  still lives on the view (for now) and reads these fields when
//  committing.
//

import Foundation
import Observation

@Observable
@MainActor
final class ItemDetailDraft {
    var name: String
    var unallocatedQuantity: Int
    var barcode: String
    var qrCode: String
    /// Free-form text for the price. Parsed to `Double?` at save
    /// time. Empty string → clear `item.price`.
    var price: String
    /// Decomposed structured-measurement editor state. Both empty
    /// → nil out `item.defaultMeasurement` at save.
    var defaultMeasurementValueText: String
    var defaultMeasurementUnitID: String
    var shelfLifeYears: Int
    /// Captured at init so the "shelf life changed — recompute
    /// expiration dates?" prompt can tell whether the user actually
    /// changed the field in this session.
    var originalShelfLifeYears: Int
    var notes: String
    var dateAdded: Date

    init(item: Item) {
        self.name = item.name
        self.unallocatedQuantity = item.unallocatedInstanceCount
        self.barcode = item.barcode ?? ""
        self.qrCode = item.qrCode ?? ""
        self.price = item.price.map { String(format: "%.2f", $0) } ?? ""
        // Hydrate the default-measurement editor from the item's
        // structured `defaultMeasurement`. Falls back to parsing the
        // legacy `weight: String?` so V4-era items that never had
        // their default lifted (UI used to write only to `weight`)
        // still come up with sensible defaults the first time the
        // user opens the form.
        if let m = item.defaultMeasurement {
            self.defaultMeasurementValueText = String(m.value)
            self.defaultMeasurementUnitID = m.unitIdentifier
        } else if let raw = item.weight,
                  !raw.isEmpty,
                  let parsed = MeasurementParser.parse(raw) {
            self.defaultMeasurementValueText = String(parsed.value)
            self.defaultMeasurementUnitID = parsed.unitIdentifier
        } else {
            self.defaultMeasurementValueText = ""
            self.defaultMeasurementUnitID = ""
        }
        self.shelfLifeYears = item.shelfLifeYears
        self.originalShelfLifeYears = item.shelfLifeYears
        self.notes = item.notes
        self.dateAdded = item.dateAdded
    }
}
