//
//  InventorySchema.swift
//  Inventory
//
//  Schema versioning.
//
//  V6 is the live shape. `PersistenceLoader.makeContainer` opens
//  containers against `InventorySchemaV6`. Existing V5 stores are
//  brought up to V6 via `PersistenceLoader.migrateV5toV6IfNeeded` —
//  a sqlite-direct extract → JSON snapshot → wipe → fresh V6 import —
//  before any V6 SwiftData container is opened. The V5 retro
//  (`ENHANCEMENTS.md`) explains why a SwiftData `MigrationStage`
//  isn't usable here: registering V5-frozen and V6-live `@Model`
//  classes simultaneously trips runtime metadata collisions ("Wall #1").
//
//  V5 is retained ONLY so test helpers can construct V5-shape stores
//  via `Schema(versionedSchema: InventorySchemaV5.self)`. Both V5 and
//  V6 reference the same live `@Model` classes; today their hashes
//  match. After V6 drops the dual-write legacy fields the hashes
//  diverge, but the migration helper handles that.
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
