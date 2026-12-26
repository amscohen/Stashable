//
//  InventorySchema.swift
//  Inventory
//
//  Schema versioning.
//
//  V7 is the live shape. `PersistenceLoader.makeContainer` opens
//  containers against `InventorySchemaV7`. Existing stores are brought
//  up to V7 in two staged steps keyed off marker files:
//
//    1. `migrateV5toV6IfNeeded` — sqlite-direct extract → JSON
//       snapshot → wipe → fresh V6 import. Writes `schema-v6.marker`.
//    2. `migrateV6toV7IfNeeded` — same pattern against V7. Salvages
//       the legacy `ItemBinStorage.instanceQRDates` map onto matching
//       `ItemInstance.qrCode` nil slots and appends non-empty
//       `ItemBinStorage.notes` to `Item.notes` with a
//       `"\n\n[notes from <bin>]: …"` prefix. Writes
//       `schema-v7.marker`.
//
//  Neither migration uses a SwiftData `MigrationStage` — the retro in
//  `ENHANCEMENTS.md` explains why ("Wall #1": registering frozen +
//  live `@Model` classes with the same name trips runtime metadata
//  collisions).
//
//  `InventorySchemaV5` / `V6` are retained as frozen version
//  identifiers that anchor the marker-file state machine. Their
//  `models:` lists point at the current live classes — users with a
//  V5- or V6-shape store on disk migrate through `SqliteV5Extractor`,
//  which reads raw tables and tolerates missing columns (e.g.
//  `ZUNALLOCATEDQUANTITY`) and absent tables (`ZITEMBINSTORAGE`).
//
//  V1–V4 SwiftData migration stages were deleted in the V6 sweep —
//  they relied on frozen V1/V2/V3 `@Model` classes that tripped Wall
//  #1 once V6 dropped fields. Ancient V1–V4 stores fall through to
//  `PersistenceFailureView` for backup-restore recovery; vanishingly
//  rare in practice since V5 shipped weeks ago.
//

import Foundation
import SwiftData

// MARK: - Schema V5 (legacy — kept for test fixtures)

enum InventorySchemaV5: VersionedSchema {
    static var versionIdentifier = Schema.Version(5, 0, 0)

    static var models: [any PersistentModel.Type] {
        // V5 is kept as a frozen version identifier for the stored V5
        // marker file; the live classes it references have already
        // shed `ItemBinStorage` in the V7 cleanup pass. Users with a
        // real V5 store on disk still migrate through
        // `SqliteV5Extractor`, which reads the raw ZITEMBINSTORAGE
        // table with no help from this list.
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
