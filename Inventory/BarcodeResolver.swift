//
//  BarcodeResolver.swift
//  Inventory
//
//  Central logic for mapping a scanned code to a known Item or Bin.
//  Multiple views scan codes (the Items tab, the Barcodes tab, the
//  Quick Add flow, the Barcode Management view); consolidating here
//  keeps the match order consistent.
//
//  Match precedence is QR-first because the app mints QR codes for
//  every labeled item/bin — scans hit those paths the overwhelming
//  majority of the time. `Item.barcode` holds external/factory
//  barcodes (UPC/EAN printed by manufacturers) that users scan in but
//  the app never generates, so it's checked last. Add new match
//  sources here rather than in individual views.
//

import Foundation

enum BarcodeResolution {
    case item(Item)
    case instance(ItemInstance)
    case bin(Bin)
    case notFound
}

enum BarcodeResolver {
    /// Resolves `code` against known items, instances, and bins.
    ///
    /// Match order (V4):
    ///   1. `ItemInstance.qrCode` — per-physical-unit QR. Scanning one
    ///      lands the user on the specific instance so per-unit price /
    ///      bin / measurement are immediately visible.
    ///   2. `Item.qrCode` — legacy SKU-level QR (V3 and earlier). Carried
    ///      onto the first unallocated instance during the V3→V4
    ///      migration; new code paths shouldn't write to this field, but
    ///      we still resolve from it so older labels keep working.
    ///   3. `ItemBinStorage.instanceQRDates` — V3 per-unit QR map. Kept
    ///      for dual-write redundancy through the V4 lifetime; V5 drops it.
    ///   4. `Item.barcode` — external/factory UPC/EAN.
    ///   5. `Bin.identifier` — app-generated QR identity for a bin.
    ///
    /// Empty codes resolve to `.notFound` — an empty string matching a
    /// model with an empty/nil identifier would be an accidental hit.
    static func resolve(_ code: String, items: [Item], bins: [Bin]) -> BarcodeResolution {
        guard !code.isEmpty else { return .notFound }

        // 1. Per-instance QR (preferred — drills into the unit detail).
        for item in items {
            if let instance = item.instances.first(where: { $0.qrCode == code }) {
                return .instance(instance)
            }
        }
        // 2. Legacy SKU-level QR.
        if let item = items.first(where: { ($0.qrCode ?? "") == code }) {
            return .item(item)
        }
        // 3. Legacy V3 per-unit QR map (dual-write redundancy).
        if let item = items.first(where: { item in
            item.binStorages.contains { $0.instanceQRDates.keys.contains(code) }
        }) {
            return .item(item)
        }
        // 4. Manufacturer barcode.
        if let item = items.first(where: { $0.barcode == code }) {
            return .item(item)
        }
        // 5. Bin identity.
        if let bin = bins.first(where: { $0.identifier == code }) {
            return .bin(bin)
        }
        return .notFound
    }
}
