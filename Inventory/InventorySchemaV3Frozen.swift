//
//  InventorySchemaV3Frozen.swift
//  Inventory
//
//  Frozen copy of the V3 model shapes. These types exist *only* so the
//  SwiftData migration plan can hash a checksum for the V3 schema and
//  read V3 rows during the V3→V4 migration. They must NOT be referenced
//  anywhere in app code — the live types are the top-level `Item`,
//  `FoodItem`, `Bin`, `ItemBinStorage`, `Tag` (which now carry V4's
//  shape, i.e. include `instances` relationships, `defaultMeasurement`,
//  and so on).
//
//  ⚠️  DO NOT EDIT THESE TYPES. Their purpose is to preserve the exact
//  field list as of V3 so SwiftData can recognize the on-disk shape
//  during migration. Changing a field here would invalidate the V3
//  checksum and cause the migration to silently no-op or fail.
//

import Foundation
import SwiftData
import SwiftUI

extension InventorySchemaV3 {

    // MARK: - V3.Item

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
        var binStorages: [InventorySchemaV3.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV3.Tag] = []

        /// V3 moved `nutritionFacts` from FoodItem to Item.
        var nutritionFacts: NutritionFacts? = nil

        init() {}
    }

    // MARK: - V3.FoodItem

    /// V3 FoodItem is an empty marker subclass — the `nutritionFacts`
    /// field lives on the base `Item` as of V3.
    @available(macOS 26.0, iOS 26.0, watchOS 26.0, tvOS 26.0, *)
    @Model
    final class FoodItem: InventorySchemaV3.Item {
        override init() {
            super.init()
        }
    }

    // MARK: - V3.Bin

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

        var parent: InventorySchemaV3.Bin?

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV3.Bin.parent)
        var children: [InventorySchemaV3.Bin] = []

        @Relationship(deleteRule: .cascade)
        var itemStorages: [InventorySchemaV3.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV3.Tag] = []

        init() {}
    }

    // MARK: - V3.ItemBinStorage

    @Model
    final class ItemBinStorage {
        var quantityInBin: Int = 0
        var timestamp: Date = Date()
        var dateAdded: Date = Date()
        var notes: String = ""

        var item: InventorySchemaV3.Item?
        var bin: InventorySchemaV3.Bin?

        var instanceQRDates: [String: Date] = [:]

        init() {}
    }

    // MARK: - V3.Tag

    @Model
    final class Tag {
        var name: String = ""
        var color: String = "#007AFF"
        var timestamp: Date = Date()

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV3.Item.tags)
        var items: [InventorySchemaV3.Item] = []

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV3.Bin.tags)
        var bins: [InventorySchemaV3.Bin] = []

        init() {}
    }
}
