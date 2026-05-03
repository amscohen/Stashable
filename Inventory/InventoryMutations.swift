//
//  InventoryMutations.swift
//  Inventory
//
//  Centralized mutation helpers for V4's dual-write contract.
//
//  V4 carries both shapes simultaneously: the new `ItemInstance` rows
//  (the source of truth post-V5) and the legacy fields
//  (`Item.unallocatedQuantity`, `ItemBinStorage.quantityInBin`,
//  `ItemBinStorage.instanceQRDates`) that the V5 cleanup migration
//  reads to verify no data was lost. Every quantity change MUST update
//  both; drift between them is the failure mode the V5 willMigrate
//  guard catches.
//
//  Routing every mutation through this helper keeps the dual-write
//  symmetric — if a UI site forgets to call one of these, the
//  consistency assertion at app launch flags it before the bug ships.
//
//  When V5 lands and the legacy fields are dropped, the legacy mirror
//  blocks below collapse to a single SwiftData insert/delete and the
//  helper's surface stays the same.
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
        // The legacy mirror below uses the resolved bin so dual-write
        // bookkeeping stays consistent.
        let resolvedBin = bin ?? item.currentBin

        var newInstances: [ItemInstance] = []
        for _ in 0..<count {
            let inst = ItemInstance(item: item, bin: resolvedBin, dateAdded: dateAdded)
            context.insert(inst)
            newInstances.append(inst)
        }

        // Mirror into legacy structures.
        if let resolvedBin {
            let storage = ensureStorage(item: item, bin: resolvedBin, in: context)
            storage.quantityInBin += count
        } else {
            item.unallocatedQuantity += count
        }

        return newInstances
    }

    // MARK: - Move

    /// Move `count` unallocated units of `item` into `bin`. Prefers
    /// unlabeled instances so labeled units stay where the user printed
    /// their labels for. Returns the moved instances.
    @discardableResult
    static func moveUnallocated(count: Int,
                                of item: Item,
                                to bin: Bin,
                                in context: ModelContext) -> [ItemInstance] {
        guard count > 0 else { return [] }
        let candidates = item.instances
            .filter { $0.bin == nil }
            .sorted { ($0.qrCode == nil ? 0 : 1) < ($1.qrCode == nil ? 0 : 1) }
        let toMove = Array(candidates.prefix(count))
        for inst in toMove { inst.bin = bin }

        // Legacy mirror.
        let storage = ensureStorage(item: item, bin: bin, in: context)
        storage.quantityInBin += toMove.count
        item.unallocatedQuantity = max(0, item.unallocatedQuantity - toMove.count)
        // Carry any per-unit QR labels into the storage's QR map.
        for inst in toMove {
            if let qr = inst.qrCode {
                storage.instanceQRDates[qr] = inst.dateAdded
            }
        }
        return toMove
    }

    /// Move a specific instance to a new bin (or to unallocated if nil).
    static func move(_ instance: ItemInstance,
                     to newBin: Bin?,
                     in context: ModelContext) {
        guard let item = instance.item else { return }
        let oldBin = instance.bin
        guard oldBin?.persistentModelID != newBin?.persistentModelID else { return }

        instance.bin = newBin

        // Decrement legacy storage on old side.
        if let oldBin {
            if let storage = item.binStorages.first(where: {
                $0.bin?.persistentModelID == oldBin.persistentModelID
            }) {
                storage.quantityInBin = max(0, storage.quantityInBin - 1)
                if let qr = instance.qrCode {
                    storage.instanceQRDates.removeValue(forKey: qr)
                }
            }
        } else {
            item.unallocatedQuantity = max(0, item.unallocatedQuantity - 1)
        }

        // Increment legacy on new side.
        if let newBin {
            let storage = ensureStorage(item: item, bin: newBin, in: context)
            storage.quantityInBin += 1
            if let qr = instance.qrCode {
                storage.instanceQRDates[qr] = instance.dateAdded
            }
        } else {
            item.unallocatedQuantity += 1
        }
    }

    // MARK: - Remove

    /// Delete `count` units of `item` from `bin`. nil bin = unallocated.
    /// Prefers unlabeled instances. Returns the actual number removed.
    @discardableResult
    static func remove(count: Int,
                       of item: Item,
                       from bin: Bin?,
                       in context: ModelContext) -> Int {
        guard count > 0 else { return 0 }
        let candidates = item.instances
            .filter { $0.bin?.persistentModelID == bin?.persistentModelID }
            .sorted { ($0.qrCode == nil ? 0 : 1) < ($1.qrCode == nil ? 0 : 1) }
        let toRemove = Array(candidates.prefix(count))

        // Legacy mirror BEFORE deletion (delete invalidates inverses).
        if let bin {
            if let storage = item.binStorages.first(where: {
                $0.bin?.persistentModelID == bin.persistentModelID
            }) {
                storage.quantityInBin = max(0, storage.quantityInBin - toRemove.count)
                for inst in toRemove {
                    if let qr = inst.qrCode {
                        storage.instanceQRDates.removeValue(forKey: qr)
                    }
                }
            }
        } else {
            item.unallocatedQuantity = max(0, item.unallocatedQuantity - toRemove.count)
        }

        for inst in toRemove {
            inst.resolveFaultsForDeletion()
            context.delete(inst)
        }
        return toRemove.count
    }

    /// Delete a specific instance.
    static func remove(_ instance: ItemInstance, in context: ModelContext) {
        guard let item = instance.item else {
            instance.resolveFaultsForDeletion()
            context.delete(instance)
            return
        }
        // Skip legacy decrement when the instance is already consumed —
        // a consumed unit's legacy fields were already decremented at
        // consume time, so we'd double-count otherwise.
        if instance.isActive {
            decrementLegacyFor(instance, parent: item)
        }
        instance.resolveFaultsForDeletion()
        context.delete(instance)
    }

    // MARK: - Consume (V5 soft-delete)

    /// Soft-delete: mark the instance as consumed instead of removing
    /// it from the store. Active-inventory totals exclude consumed
    /// units, but the row stays around so historical analytics
    /// (price, dateAdded, expirationDate, consumedDate) survive.
    ///
    /// Idempotent — a unit that's already consumed is left alone, and
    /// the legacy decrement only fires on the first transition.
    static func consume(_ instance: ItemInstance, in context: ModelContext) {
        guard instance.isActive else { return }
        if let item = instance.item {
            decrementLegacyFor(instance, parent: item)
        }
        instance.status = .consumed
        instance.consumedDate = Date()
        // Mark the context dirty so SwiftUI subscribers (Item.instances
        // observers, @Query) refresh. Saving is the caller's job — they
        // typically save once after batching mutations.
        _ = context
    }

    /// Reverse a previous `consume`. Used by undo flows. Restores legacy
    /// count and clears the consumed timestamp.
    static func unconsume(_ instance: ItemInstance, in context: ModelContext) {
        guard instance.isConsumed else { return }
        if let item = instance.item {
            incrementLegacyFor(instance, parent: item, in: context)
        }
        instance.status = .active
        instance.consumedDate = nil
    }

    /// Shared legacy-decrement used by `remove(_:in:)` and
    /// `consume(_:in:)`. Caller has already verified the instance is
    /// active and has a parent item.
    private static func decrementLegacyFor(_ instance: ItemInstance, parent item: Item) {
        if let bin = instance.bin {
            if let storage = item.binStorages.first(where: {
                $0.bin?.persistentModelID == bin.persistentModelID
            }) {
                storage.quantityInBin = max(0, storage.quantityInBin - 1)
                if let qr = instance.qrCode {
                    storage.instanceQRDates.removeValue(forKey: qr)
                }
            }
        } else {
            item.unallocatedQuantity = max(0, item.unallocatedQuantity - 1)
        }
    }

    /// Inverse of `decrementLegacyFor` — used by `unconsume`.
    private static func incrementLegacyFor(_ instance: ItemInstance, parent item: Item, in context: ModelContext) {
        if let bin = instance.bin {
            let storage = ensureStorage(item: item, bin: bin, in: context)
            storage.quantityInBin += 1
            if let qr = instance.qrCode {
                storage.instanceQRDates[qr] = instance.dateAdded
            }
        } else {
            item.unallocatedQuantity += 1
        }
    }

    // MARK: - Label

    /// Assign a per-unit QR code to an instance. Updates legacy storage
    /// QR map in lockstep so V5's pre-cleanup invariant passes.
    static func setQRCode(_ qr: String?, on instance: ItemInstance) {
        let oldQR = instance.qrCode
        instance.qrCode = qr

        guard let item = instance.item, let bin = instance.bin else {
            // Unallocated or detached — no storage to mirror to.
            return
        }
        guard let storage = item.binStorages.first(where: {
            $0.bin?.persistentModelID == bin.persistentModelID
        }) else { return }

        if let old = oldQR {
            storage.instanceQRDates.removeValue(forKey: old)
        }
        if let new = qr {
            storage.instanceQRDates[new] = instance.dateAdded
        }
    }

    // MARK: - Internal helpers

    /// Find or create the legacy `ItemBinStorage` row for an
    /// (item, bin) pair. Used by the dual-write mirroring above.
    private static func ensureStorage(item: Item, bin: Bin, in context: ModelContext) -> ItemBinStorage {
        if let existing = item.binStorages.first(where: {
            $0.bin?.persistentModelID == bin.persistentModelID
        }) {
            return existing
        }
        let storage = ItemBinStorage(quantityInBin: 0, item: item, bin: bin)
        context.insert(storage)
        item.binStorages.append(storage)
        bin.itemStorages.append(storage)
        return storage
    }
}

// MARK: - Consistency check

enum InventoryConsistency {
    /// Drift report: items where the new (instance count) and legacy
    /// (unallocated + sum of storage quantities) shapes disagree.
    /// During V4's dual-write window this should always be empty;
    /// non-empty results mean a mutation site bypassed `InventoryMutations`.
    struct Report {
        struct ItemDrift {
            let itemName: String
            let itemID: PersistentIdentifier
            let newCount: Int
            let legacyCount: Int
        }
        var drifts: [ItemDrift] = []
        var isEmpty: Bool { drifts.isEmpty }
    }

    static func check(in context: ModelContext) -> Report {
        var report = Report()
        let items = (try? context.fetch(FetchDescriptor<Item>())) ?? []
        for item in items {
            // Compare ACTIVE instances to legacy. Consumed units don't
            // count toward legacy (their quantity was decremented at
            // consume time) and shouldn't count toward `new` either —
            // otherwise every consume looks like dual-write drift.
            let new = item.instances.lazy.filter(\.isActive).count
            let legacy = item.unallocatedQuantity
                + item.binStorages.reduce(0) { $0 + $1.quantityInBin }
            if new != legacy {
                report.drifts.append(.init(
                    itemName: item.name,
                    itemID: item.persistentModelID,
                    newCount: new,
                    legacyCount: legacy
                ))
            }
        }
        return report
    }
}
