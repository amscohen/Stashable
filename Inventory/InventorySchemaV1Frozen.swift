//
//  InventorySchemaV1Frozen.swift
//  Inventory
//
//  Frozen copy of the V1 model shapes. These types exist *only* so the
//  SwiftData migration plan can hash a checksum for the pre-V2 schema.
//  They must NOT be referenced anywhere in app code — the live types are
//  the top-level `Item`, `FoodItem`, `Bin`, `ItemBinStorage`, `Tag`
//  (which now carry V2's shape, i.e. include `dateAdded`).
//
//  ⚠️  DO NOT EDIT THESE TYPES. Their purpose is to preserve the exact
//  field list as of V1 so that SwiftData can recognize the on-disk shape
//  during migration. Changing a field here would invalidate the V1
//  checksum and cause the migration to silently no-op or fail.
//

import Foundation
import SwiftData
import SwiftUI

extension InventorySchemaV1 {

    // MARK: - V1.Item

    @Model
    class Item {
        var name: String = ""
        var barcode: String?
        var qrCode: String?
        var price: Double?
        var weight: String?
        var timestamp: Date = Date()

        @Attribute(.externalStorage)
        var photos: [Data] = []

        var notes: String = ""
        var unallocatedQuantity: Int = 0

        @Attribute(.externalStorage)
        var lastLocationPhoto: Data?

        var thumbnailIndex: Int = 0

        @Relationship(deleteRule: .cascade)
        var binStorages: [InventorySchemaV1.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV1.Tag] = []

        init() {}
    }

    // MARK: - V1.FoodItem

    /// V1 FoodItem inherited from V1 Item (only added `nutritionFacts`).
    /// Preserving the subclass relationship here matches the on-disk shape
    /// so the V1 checksum is derived correctly during migration.
    @available(macOS 26.0, iOS 26.0, watchOS 26.0, tvOS 26.0, *)
    @Model
    final class FoodItem: InventorySchemaV1.Item {
        var nutritionFacts: NutritionFacts? = nil

        override init() {
            super.init()
        }
    }

    // MARK: - V1.Bin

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

        var parent: InventorySchemaV1.Bin?

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV1.Bin.parent)
        var children: [InventorySchemaV1.Bin] = []

        @Relationship(deleteRule: .cascade)
        var itemStorages: [InventorySchemaV1.ItemBinStorage] = []

        @Relationship(deleteRule: .nullify)
        var tags: [InventorySchemaV1.Tag] = []

        init() {}
    }

    // MARK: - V1.ItemBinStorage

    @Model
    final class ItemBinStorage {
        var quantityInBin: Int = 0
        var timestamp: Date = Date()
        var notes: String = ""

        var item: InventorySchemaV1.Item?
        var bin: InventorySchemaV1.Bin?

        var instanceQRDates: [String: Date] = [:]

        init() {}
    }

    // MARK: - V1.Tag

    @Model
    final class Tag {
        var name: String = ""
        var color: String = "#007AFF"
        var timestamp: Date = Date()

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV1.Item.tags)
        var items: [InventorySchemaV1.Item] = []

        @Relationship(deleteRule: .nullify, inverse: \InventorySchemaV1.Bin.tags)
        var bins: [InventorySchemaV1.Bin] = []

        init() {}
    }
}
