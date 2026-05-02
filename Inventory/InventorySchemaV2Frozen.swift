//
//  InventorySchemaV2Frozen.swift
//  Inventory
//
//  Frozen copy of the V2 model shapes. These types exist *only* so the
//  SwiftData migration plan can hash a checksum for the V2 schema and
//  read V2 rows during the V2→V3 migration. They must NOT be referenced
//  anywhere in app code — the live types are the top-level `Item`,
//  `FoodItem`, `Bin`, `ItemBinStorage`, `Tag` (which now carry V3's
//  shape, i.e. `nutritionFacts` lives on `Item` instead of `FoodItem`).
//
//  ⚠️  DO NOT EDIT THESE TYPES. Their purpose is to preserve the exact
//  field list as of V2 so SwiftData can recognize the on-disk shape
//  during migration. Changing a field here would invalidate the V2
//  checksum and cause the migration to silently no-op or fail.
//

import Foundation
import SwiftData
import SwiftUI

extension InventorySchemaV2 {

    // MARK: - V2.Item

    @Model
    class Item {
        var name: String = ""
        var barcode: String?
        var qrCode: String?
        var price: Double?
        var weight: String?
        var timestamp: Date = Date()
        var dateAdded: Date = Date()

        @Attribute(.externalStorage)
        var photos: [Data] = []

        var notes: String = ""
        var unallocatedQuantity: Int = 0

        @Attribute(.externalStorage)
        var lastLocationPhoto: Data?

        var thumbnailIndex: Int = 0

        @Relationship(deleteRule: .cascade)
        var binStorages: [InventorySchemaV2.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV2.Tag] = []

        init() {}
    }

    // MARK: - V2.FoodItem

    /// V2 FoodItem owned `nutritionFacts`. V3 moves the field up to the
    /// base `Item` so any item can carry nutrition data without needing
    /// in-place type promotion. The migration stage in
    /// `InventorySchema.swift` snapshots these values before the schema
    /// flip so they can be reattached to the V3 row.
    @available(macOS 26.0, iOS 26.0, watchOS 26.0, tvOS 26.0, *)
    @Model
    final class FoodItem: InventorySchemaV2.Item {
        var nutritionFacts: NutritionFacts? = nil

        override init() {
            super.init()
        }
    }

    // MARK: - V2.Bin

    @Model
    final class Bin {
        var name: String = ""
        var identifier: String = ""
        var location: String = ""

        @Attribute(.externalStorage)
        var locationPhoto: Data?

        var notes: String = ""
        var timestamp: Date = Date()
        var kindRaw: String = "bin"

        var parent: InventorySchemaV2.Bin?

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV2.Bin.parent)
        var children: [InventorySchemaV2.Bin] = []

        @Relationship(deleteRule: .cascade)
        var itemStorages: [InventorySchemaV2.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV2.Tag] = []

        init() {}
    }

    // MARK: - V2.ItemBinStorage

    @Model
    final class ItemBinStorage {
        var quantityInBin: Int = 0
        var timestamp: Date = Date()
        var dateAdded: Date = Date()
        var notes: String = ""

        var item: InventorySchemaV2.Item?
        var bin: InventorySchemaV2.Bin?

        var instanceQRDates: [String: Date] = [:]

        init() {}
    }

    // MARK: - V2.Tag

    @Model
    final class Tag {
        var name: String = ""
        var color: String = "#007AFF"
        var timestamp: Date = Date()

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV2.Item.tags)
        var items: [InventorySchemaV2.Item] = []

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV2.Bin.tags)
        var bins: [InventorySchemaV2.Bin] = []

        init() {}
    }
}
