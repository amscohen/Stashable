//
//  InventorySchemaV7.swift
//  Inventory
//
//  V7 is the live schema — `PersistenceLoader.makeContainer` opens
//  against this. It closes the V4 dual-write window: `ItemBinStorage`
//  is gone, and `Item.unallocatedQuantity` / `Item.binStorages` /
//  `Bin.itemStorages` have been removed. `ItemInstance` is the sole
//  source of per-unit truth; quantities come from
//  `item.instances.filter(\.isActive).count`.
//
//  Migration path (mirrors V5→V6):
//    1. Detect V6 store (v7 marker absent, v6 marker present, or
//       just a V6-shape store on disk).
//    2. Extract raw rows from the SQLite store via
//       `SqliteV5Extractor` (V6 is V5-shape on disk).
//    3. Snapshot the extracted JSON to `pre-v7-migration.json` as a
//       safety net.
//    4. Salvage V7-dropped legacy data during the subsequent
//       `InventoryBackupService.replaceAll`:
//       - `ItemBinStorage.instanceQRDates[qr]` → `ItemInstance.qrCode`
//         on the matching unit when its `qrCode` is nil.
//       - Non-empty `ItemBinStorage.notes` → appended to `Item.notes`
//         with a `"\n\n[notes from <bin>]: …"` prefix.
//    5. Wipe the SQLite store + sidecars + `_EXTERNAL_DATA`.
//    6. Open a fresh V7 `ModelContainer` and import the salvaged
//       backup.
//    7. Write the v7 marker file.
//
//  Failure modes are recoverable: if any step before the wipe
//  fails, the source store is untouched. If anything after the wipe
//  fails, `pre-v7-migration.json` is the bridge file that
//  `PersistenceFailureView` can offer for re-import.
//

import Foundation
import SwiftData

enum InventorySchemaV7: VersionedSchema {
    static var versionIdentifier = Schema.Version(7, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            Item.self,
            FoodItem.self,
            Bin.self,
            ItemInstance.self,
            CustomUnit.self,
            Tag.self,
        ]
    }
}
