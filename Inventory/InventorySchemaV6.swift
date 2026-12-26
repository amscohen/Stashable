//
//  InventorySchemaV6.swift
//  Inventory
//
//  V6 is a staged intermediate — not the live schema. Retained as a
//  frozen version identifier so `migrateV5toV6IfNeeded` has a
//  `Schema(versionedSchema:)` to anchor its post-wipe container
//  against, and so the `schema-v6.marker` file has a documented
//  meaning. `PersistenceLoader.makeContainer` opens against
//  `InventorySchemaV7`; V6 is only touched during the V5→V6 step of
//  the staged migration.
//
//  Its `models:` list references the current live classes (same as
//  V7). Users with a V6-shape store on disk — the brief window
//  before the V7 cutover — migrate through `SqliteV5Extractor`,
//  which reads V6 stores as V5-shape (same on-disk layout) and
//  tolerates the presence or absence of legacy columns/tables.
//
//  See `InventorySchemaV7.swift` for the live shape and the V6→V7
//  salvage step.
//

import Foundation
import SwiftData

enum InventorySchemaV6: VersionedSchema {
    static var versionIdentifier = Schema.Version(6, 0, 0)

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
