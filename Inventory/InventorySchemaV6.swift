//
//  InventorySchemaV6.swift
//  Inventory
//
//  V6 — drops the V4-era dual-write legacy fields. Reaches its final
//  shape in two parts: this file declares the schema version, and the
//  live `Item` / `Bin` / `ItemBinStorage` model files get cleaned up
//  in the V6 cleanup pass (A5).
//
//  ============================================================
//  WHY V6 IS DIFFERENT — JSON ROUND-TRIP MIGRATION
//  ============================================================
//
//  V6 cannot use a SwiftData `MigrationStage` to drop the legacy
//  fields, for the same reason V5 couldn't promote V4-frozen → V5:
//  registering V5-frozen `@Model` classes (entity name "Item") alongside
//  V6 live `@Model` classes (also entity name "Item") triggers the
//  runtime metadata collision documented in `ENHANCEMENTS.md` as
//  "Wall #1." `FetchDescriptor<Item>` returns instances backed by the
//  wrong class; production builds may launch cleanly while tests SIGTRAP.
//
//  V6's migration path therefore goes:
//
//    1. Detect V5 store (via marker-file absence in `PersistenceLoader`).
//    2. Extract raw rows from the V5 SQLite store via `sqlite3` directly
//       — bypassing SwiftData entirely so no V5-frozen `@Model` classes
//       are ever loaded. See `SqliteV5Extractor` (added in A2).
//    3. Snapshot the extracted JSON to disk as a safety net.
//    4. Wipe the SQLite store + sidecars + `_EXTERNAL_DATA`.
//    5. Open a fresh V6 `ModelContainer` (no migration plan needed).
//    6. Import the JSON via `InventoryBackupService.replaceAll`.
//    7. Write the v6 marker file.
//
//  Failure modes are all recoverable: if any step before the wipe
//  fails, the V5 SQLite is untouched. If anything after the wipe
//  fails, `pre-v6-migration.json` is the bridge file that
//  `PersistenceFailureView` can offer for re-import.
//
//  ============================================================
//  V6 IS NOT LIVE YET
//  ============================================================
//
//  As of this commit, V6 is not switched on in `PersistenceLoader.makeContainer`
//  — that flip is the final step (A6). Until then this file declares the
//  destination schema so callers in development (extractor, migration
//  trigger, tests) have a stable type to anchor against.
//
//  Today V6 references the same live classes as V5, so its schema hash
//  matches V5's. That's deliberate: while the cleanup pass (A5) is in
//  flight, V6 must remain a no-op promotion so accidentally pointing
//  the live container at V6 doesn't trigger any migration. The hash
//  diverges naturally once A5 lands.
//
//  ============================================================
//  WHAT V6 DROPS (target shape)
//  ============================================================
//
//  Item:
//    - qrCode             (V4: per-instance only; legacy SKU-level mirror)
//    - price              (V4: per-instance only; legacy SKU-level mirror)
//    - weight             (V4: replaced by defaultMeasurement)
//    - unallocatedQuantity (V4: replaced by activeInstances filter)
//    - lastLocationPhoto  (V4: per-instance only)
//    - dateAdded          (V5: replaced by min(instances.dateAdded))
//    - binStorages        (V4: replaced by instances + bin relationship)
//
//  Bin:
//    - itemStorages       (V4: replaced by instances backref)
//
//  ItemBinStorage:
//    - DROPPED ENTIRELY. V4+ canonical data lives on ItemInstance.
//

import Foundation
import SwiftData

enum InventorySchemaV6: VersionedSchema {
    static var versionIdentifier = Schema.Version(6, 0, 0)

    static var models: [any PersistentModel.Type] {
        // V6 is a frozen version identifier for the stored V6 marker
        // file; its live classes have already shed `ItemBinStorage`
        // in the V7 cleanup pass. Users with a V6 store on disk still
        // migrate through `SqliteV5Extractor` (V6 is V5-shape on
        // disk), which reads the raw ZITEMBINSTORAGE table with no
        // help from this list.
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
