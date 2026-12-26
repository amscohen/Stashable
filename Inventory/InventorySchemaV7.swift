//
//  InventorySchemaV7.swift
//  Inventory
//
//  V7 — closes the V4 dual-write window. Drops `ItemBinStorage`
//  entirely and the legacy mirror fields on `Item`
//  (`unallocatedQuantity`, `binStorages`). `ItemInstance` becomes the
//  sole source of truth for per-unit state; counts come from
//  `item.instances.filter(\.isActive).count`, not from a legacy
//  counter.
//
//  Migration path (mirrors V5→V6):
//    1. Detect V6 store (v7 marker absent, v6 marker present).
//    2. Open V6 container, snapshot to JSON (schema-v3 shape).
//    3. Salvage V6-only legacy data that V7 loses:
//       - `ItemBinStorage.instanceQRDates[qr]` → `ItemInstance.qrCode`
//         on the matching unit when its qrCode is nil.
//       - Non-empty `ItemBinStorage.notes` → appended to `Item.notes`
//         with a `"\n\n[notes from <bin>]: …"` prefix.
//    4. Snapshot the salvaged backup to `pre-v7-migration.json`.
//    5. Wipe the SQLite store + sidecars + `_EXTERNAL_DATA`.
//    6. Open a fresh V7 `ModelContainer`.
//    7. Import the salvaged backup via `InventoryBackupService.replaceAll`.
//    8. Write the v7 marker file.
//
//  WHAT V7 DROPS (target shape)
//
//  Item:
//    - unallocatedQuantity    (V4: replaced by activeInstances filter)
//    - binStorages            (V4: replaced by instances + bin relationship)
//
//  ItemBinStorage:
//    - DROPPED ENTIRELY. Its remaining legacy fields (`quantityInBin`,
//      `instanceQRDates`, `notes`, `dateAdded`) are salvaged into
//      instance-side fields or Item.notes during migration.
//
//  V7 IS NOT LIVE YET. As of this commit, V7 is not switched on in
//  `makeContainer()`; the file declares the destination schema so
//  callers in development (migration trigger, tests) have a stable
//  type to anchor against. Today V7 references the same live classes
//  as V6 — its schema hash matches V6's. That's deliberate while the
//  cleanup pass is being staged.
//

import Foundation
import SwiftData

enum InventorySchemaV7: VersionedSchema {
    static var versionIdentifier = Schema.Version(7, 0, 0)

    static var models: [any PersistentModel.Type] {
        // While V7 is being staged, this references the same live
        // classes as V6. After the cleanup pass, `ItemBinStorage` will
        // be removed from this list (the model file will also be
        // deleted) and the live `Item` class will reach its V7 shape.
        [
            Item.self,
            FoodItem.self,
            Bin.self,
            ItemBinStorage.self,
            ItemInstance.self,
            CustomUnit.self,
            Tag.self,
        ]
    }
}
