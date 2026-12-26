//
//  InventoryMutations.swift
//  Inventory
//
//  Centralized mutation helpers. `ItemInstance` rows are the source of
//  truth for every quantity: counts come from
//  `item.instances.filter(\.isActive).count`, not from a legacy mirror.
//
//  Every write path (Quick Add, QuantityAdjustmentView, ItemDetailView's
//  edit flow, scan-to-add) goes through these helpers so instance
//  ownership and status transitions stay centralized — views don't
//  insert `ItemInstance` rows directly.
//

import Foundation
import SwiftData

enum InventoryMutations {

    // MARK: - Add

    /// Add `count` units of `item` to `bin`. nil bin = unallocated.
    /// Returns the newly-inserted instances (caller may want to label them).
    @discardableResult
    static func add(count: Int,
                    of item: Item,
                    to bin: Bin?,
                    in context: ModelContext,
                    dateAdded: Date = Date()) -> [ItemInstance] {
        guard count > 0 else { return [] }

        // Default to the item's currentBin when the caller didn't pass
        // one — UI flows that don't pick a bin (Quick Add, scan-recover
        // instance flow) get the SKU's default storage. Pass
        // `to: nil` *and* leave `currentBin` nil to land unallocated.
        let resolvedBin = bin ?? item.currentBin

        var newInstances: [ItemInstance] = []
        for _ in 0..<count {
            let inst = ItemInstance(item: item, bin: resolvedBin, dateAdded: dateAdded)
            context.insert(inst)
            newInstances.append(inst)
        }
        return newInstances
    }

    // MARK: - Move

    /// Move `count` unallocated units of `item` into `bin`. Prefers
    /// unlabeled instances so labeled units stay where the user printed
    /// their labels for. Consumed instances are left alone — their bin
    /// is a historical record, not a current location. Returns the
    /// moved instances.
    @discardableResult
    static func moveUnallocated(count: Int,
                                of item: Item,
                                to bin: Bin,
                                in context: ModelContext) -> [ItemInstance] {
        guard count > 0 else { return [] }
        let candidates = item.instances
            .filter { $0.isActive && $0.bin == nil }
            .sorted { ($0.qrCode == nil ? 0 : 1) < ($1.qrCode == nil ? 0 : 1) }
        let toMove = Array(candidates.prefix(count))
        for inst in toMove { inst.bin = bin }
        _ = context
        return toMove
    }

    /// Move a specific instance to a new bin (or to unallocated if nil).
    static func move(_ instance: ItemInstance,
                     to newBin: Bin?,
                     in context: ModelContext) {
        guard instance.item != nil else { return }
        guard instance.bin?.persistentModelID != newBin?.persistentModelID else { return }
        instance.bin = newBin
        _ = context
    }

    // MARK: - Remove

    /// Delete `count` active units of `item` from `bin`. nil bin = unallocated.
    /// Prefers unlabeled instances. Consumed units are left alone —
    /// `ConsumedHistoryView` needs them for spend and consumption
    /// analytics. Returns the actual number removed.
    @discardableResult
    static func remove(count: Int,
                       of item: Item,
                       from bin: Bin?,
                       in context: ModelContext) -> Int {
        guard count > 0 else { return 0 }
        let candidates = item.instances
            .filter { $0.isActive && $0.bin?.persistentModelID == bin?.persistentModelID }
            .sorted { ($0.qrCode == nil ? 0 : 1) < ($1.qrCode == nil ? 0 : 1) }
        let toRemove = Array(candidates.prefix(count))
        for inst in toRemove {
            inst.resolveFaultsForDeletion()
            context.delete(inst)
        }
        return toRemove.count
    }

    /// Delete a specific instance.
    static func remove(_ instance: ItemInstance, in context: ModelContext) {
        instance.resolveFaultsForDeletion()
        context.delete(instance)
    }

    // MARK: - Consume (soft-delete)

    /// Soft-delete: mark the instance as consumed instead of removing
    /// it from the store. Active-inventory totals exclude consumed
    /// units, but the row stays around so historical analytics
    /// (price, dateAdded, expirationDate, consumedDate) survive.
    ///
    /// Idempotent — a unit that's already consumed is left alone.
    static func consume(_ instance: ItemInstance, in context: ModelContext) {
        guard instance.isActive else { return }
        instance.status = .consumed
        instance.consumedDate = Date()
        _ = context
    }

    /// Reverse a previous `consume`. Used by undo flows.
    static func unconsume(_ instance: ItemInstance, in context: ModelContext) {
        guard instance.isConsumed else { return }
        instance.status = .active
        instance.consumedDate = nil
        _ = context
    }

    // MARK: - Label

    /// Assign a per-unit QR code to an instance.
    static func setQRCode(_ qr: String?, on instance: ItemInstance) {
        instance.qrCode = qr
    }
}
