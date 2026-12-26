//
//  ItemInstance.swift
//  Inventory
//
//  A single physical unit of an `Item`. Carries everything that varies
//  per-unit — location (bin), price, measurement, QR code, per-instance
//  notes and photos — while shared metadata (name, photos, nutrition,
//  tags) lives on the parent `Item`.
//
//  Introduced in Schema V4; V7 made it the sole source of quantity
//  truth (the legacy `Item.unallocatedQuantity` + `ItemBinStorage`
//  mirrors are gone). Mutations still route through
//  `InventoryMutations` so instance ownership and status transitions
//  stay centralized — views don't insert `ItemInstance` rows directly.
//

import Foundation
import SwiftData

/// Lifecycle marker for a physical unit. As of V5, consumed units stay
/// in the database (instead of being deleted) so historical price /
/// quantity / shelf-life metrics survive into analytics views. Active
/// inventory totals filter to `.active`.
enum ItemInstanceStatus: String, Codable, CaseIterable {
    case active
    case consumed
}

@Model
final class ItemInstance {
    // Defaults on declarations are required for CloudKit record schema
    // generation — see Item for the rationale.

    /// Per-unit QR code (printed on this specific physical unit). nil
    /// until the user prints a label for this instance.
    var qrCode: String?

    /// Per-unit price. Independent of `Item` (which has no SKU-level
    /// price as of V4 — every unit carries its own).
    var price: Double?

    /// Per-unit measurement (weight / volume / length / count). nil
    /// falls back to `item?.defaultMeasurement` for display.
    var measurement: StashableMeasurement?

    /// Unit-level notes ("this jar has a dent"). Distinct from
    /// `Item.notes`, which is SKU-level ("recipe ideas").
    var notes: String = ""

    /// User-visible "when this unit entered inventory". Edited by the UI;
    /// distinct from `timestamp` (the audit creation marker).
    var dateAdded: Date = Date()

    /// Audit-only creation marker.
    var timestamp: Date = Date()

    /// Photo of where this specific unit was last placed/seen. Per-unit
    /// because a single SKU can have units in different physical spots.
    @Attribute(.externalStorage)
    var lastLocationPhoto: Data?

    /// Parent SKU. Cascade-deleting an Item removes all its instances.
    var item: Item?

    /// Container this unit lives in. nil = unallocated. Bin deletion
    /// uses `.nullify` (see Bin.swift) so removing a bin orphans its
    /// instances rather than destroying them.
    var bin: Bin?

    /// V5: explicit per-unit expiration. Defaults to the formula
    /// `dateAdded + parent.shelfLifeYears` at creation time (set by
    /// `InventoryMutations.add`); user can edit independently. nil only
    /// for instances without a parent item.
    var expirationDate: Date?

    /// V5: lifecycle marker. Consumed units stay in the store but are
    /// invisible to active-inventory totals/queries. Stored as a raw
    /// String so adding new states (e.g. `.lost`, `.damaged`) later is
    /// a source-only change.
    var statusRaw: String = ItemInstanceStatus.active.rawValue

    /// V5: timestamp of when `status` flipped to `.consumed`. nil while
    /// the unit is still active. Never reset — preserved as the
    /// historical "consumed at" marker for analytics.
    var consumedDate: Date?

    init(item: Item? = nil,
         bin: Bin? = nil,
         qrCode: String? = nil,
         price: Double? = nil,
         measurement: StashableMeasurement? = nil,
         notes: String = "",
         dateAdded: Date = Date(),
         expirationDate: Date? = nil) {
        self.item = item
        self.bin = bin
        self.qrCode = qrCode
        self.price = price
        // Auto-seed from the parent item's default when the caller
        // didn't pass one. Mirrors the expirationDate seeding below:
        // captured at creation, leaving the user free to edit per-unit
        // later without affecting the parent's default. Stored (not a
        // computed fallback) so the value persists even if the parent
        // default is later cleared.
        if let measurement {
            self.measurement = measurement
        } else {
            self.measurement = item?.defaultMeasurement
        }
        self.notes = notes
        self.dateAdded = dateAdded
        self.timestamp = Date()
        self.lastLocationPhoto = nil
        // Auto-seed from the formula when the caller didn't pass one.
        // Keeps direct-construction sites (and tests) on the same
        // default as `InventoryMutations.add`. Caller can override
        // explicitly by passing a non-nil value.
        if let expirationDate {
            self.expirationDate = expirationDate
        } else if let item {
            self.expirationDate = Calendar.current.date(
                byAdding: .year,
                value: item.shelfLifeYears,
                to: dateAdded
            )
        } else {
            self.expirationDate = nil
        }
        self.statusRaw = ItemInstanceStatus.active.rawValue
        self.consumedDate = nil
    }

    /// Typed accessor over `statusRaw`. Unknown persisted values fall
    /// back to `.active` so a client running an older binary against
    /// data written by a newer one (which added a state) keeps showing
    /// the unit in active inventory rather than hiding it.
    var status: ItemInstanceStatus {
        get { ItemInstanceStatus(rawValue: statusRaw) ?? .active }
        set { statusRaw = newValue.rawValue }
    }

    var isActive: Bool { status == .active }
    var isConsumed: Bool { status == .consumed }

    /// Resolve large-attribute faults before deletion. Same rationale as
    /// `Item.resolveFaultsForDeletion()` — touching `.externalStorage`
    /// blobs after delete ordering can crash if SwiftData hasn't faulted
    /// them in yet.
    func resolveFaultsForDeletion() {
        _ = lastLocationPhoto
    }

    /// Effective measurement for display: this unit's value if set,
    /// else the parent item's default. nil if neither is populated.
    var effectiveMeasurement: StashableMeasurement? {
        measurement ?? item?.defaultMeasurement
    }

    /// Effective price for display and spend math: this unit's value
    /// if set, else the parent item's SKU-level default. nil if
    /// neither is populated. `Item.price` is the sticker price the
    /// user set once for the SKU; `ItemInstance.price` overrides it
    /// when a single unit cost something different (sale, gift,
    /// different store). Analytics that sum spend must fall back to
    /// the SKU price, otherwise units never given a per-unit override
    /// disappear from totals.
    var effectivePrice: Double? {
        price ?? item?.price
    }

    /// True if this instance has been labeled with a printable QR code.
    var isLabeled: Bool { qrCode != nil }

    /// Formula-derived expiration: `dateAdded + parent.shelfLifeYears`.
    /// Used as the seed value for the stored `expirationDate` at
    /// creation time and as the "Reset" target if the user has
    /// overridden the date. nil when the instance has no parent item.
    var computedExpirationDate: Date? {
        guard let item else { return nil }
        return Calendar.current.date(
            byAdding: .year,
            value: item.shelfLifeYears,
            to: dateAdded
        )
    }

    /// True when the stored expiration deviates from the formula —
    /// drives the "Reset to computed" affordance and the recompute
    /// prompt that fires after `dateAdded` or `shelfLifeYears` changes.
    /// Returns false if there is no formula (parent missing).
    var hasOverriddenExpiration: Bool {
        guard let stored = expirationDate, let computed = computedExpirationDate else {
            return false
        }
        // Compare to the day — sub-second drift from save round-trips
        // shouldn't count as user intent.
        let cal = Calendar.current
        return cal.startOfDay(for: stored) != cal.startOfDay(for: computed)
    }
}
