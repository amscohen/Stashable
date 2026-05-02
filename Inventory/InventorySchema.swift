//
//  InventorySchema.swift
//  Inventory
//
//  Schema versioning and migration plan.
//
//  =====================================================================
//  HOW TO ADD A NEW SCHEMA VERSION
//  =====================================================================
//
//  For *purely additive* changes (new optional fields with defaults, new
//  optional relationships) SwiftData can perform lightweight migration
//  automatically — but in this project we still register every schema
//  change as an explicit versioned stage so old data is never silently
//  discarded. See `feedback_schema_migrations.md` (in Claude memory).
//
//  Steps:
//
//  1. FREEZE THE CURRENT VERSION.
//     Copy the *current* top-level @Model class definitions verbatim into
//     a new `InventorySchemaV<N>` namespace (renaming to
//     `InventorySchemaV<N>.Item`, etc.). These frozen types must include
//     all five models (Item, FoodItem, Bin, ItemBinStorage, Tag) because
//     they form a connected relationship graph — freezing only one would
//     leave the others pointing at the mutating top-level types, which
//     confuses the schema hasher.
//
//  2. CREATE THE NEW VERSION NAMESPACE.
//     Add `InventorySchemaV<N+1>` alongside the frozen one. The top-level
//     types remain the current shape, and `V<N+1>.models` references them
//     directly.
//
//  3. ADD A MIGRATION STAGE.
//     In `InventoryMigrationPlan.stages`:
//       - `.lightweight(fromVersion: V1.self, toVersion: V2.self)` for
//         additive-only changes that don't need data transformation, OR
//       - `.custom(...)` for renames, type changes, or anything that
//         needs to populate new fields from old data.
//
//  4. BUMP `versionIdentifier` on the new version (e.g. 2.0.0).
//
//  5. UPDATE `InventoryApp.swift` to construct the `Schema` from the new
//     versioned schema.
//
//  ⚠️  AVOIDING "Duplicate version checksums detected":
//  Every `VersionedSchema.models` entry in the migration plan must hash
//  to a different checksum. If two versions both reference the top-level
//  `Item.self` they'll produce the same checksum (because the live class
//  already has the newest version's fields). That's why each prior
//  version must freeze a *copy* of its own shape under its own namespace
//  — see `InventorySchemaV1Frozen.swift` and `InventorySchemaV2Frozen.swift`.
//

import Foundation
import SwiftData

// MARK: - Schema V1 (frozen shape; see InventorySchemaV1Frozen.swift)

enum InventorySchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            InventorySchemaV1.Item.self,
            InventorySchemaV1.FoodItem.self,
            InventorySchemaV1.Bin.self,
            InventorySchemaV1.ItemBinStorage.self,
            InventorySchemaV1.Tag.self,
        ]
    }
}

// MARK: - Schema V2 (frozen shape; see InventorySchemaV2Frozen.swift)
//
// V2 added `dateAdded: Date` to `Item` and `ItemBinStorage` — user-visible
// "when this entered inventory" dates, separate from the always-auto
// `timestamp` creation marker. On migration from V1, existing rows copied
// their `timestamp` into `dateAdded` so users saw a historically accurate
// date instead of every legacy item showing today.

enum InventorySchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            InventorySchemaV2.Item.self,
            InventorySchemaV2.FoodItem.self,
            InventorySchemaV2.Bin.self,
            InventorySchemaV2.ItemBinStorage.self,
            InventorySchemaV2.Tag.self,
        ]
    }
}

// MARK: - Schema V3 (frozen shape; see InventorySchemaV3Frozen.swift)
//
// V3 moves `nutritionFacts: NutritionFacts?` from `FoodItem` onto the
// base `Item`. The motivation: SwiftData doesn't allow re-typing an
// existing row, so a previously-saved base `Item` could never gain
// nutrition data after the fact. With the field on the base class, any
// item can carry nutrition info without needing in-place subclass
// promotion. `FoodItem` survives as an empty marker subclass so existing
// rows keep their visual treatment (leaf glyph, green tint) and to give
// the recognizer a way to flag newly-detected food items.

enum InventorySchemaV3: VersionedSchema {
    static var versionIdentifier = Schema.Version(3, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            InventorySchemaV3.Item.self,
            InventorySchemaV3.FoodItem.self,
            InventorySchemaV3.Bin.self,
            InventorySchemaV3.ItemBinStorage.self,
            InventorySchemaV3.Tag.self,
        ]
    }
}

// MARK: - Schema V4 (kept in the migration plan)
//
// V4 introduces first-class per-unit `ItemInstance` rows. Per-instance
// data (location, price, qrCode, measurement, lastLocationPhoto, notes)
// moves out of `Item` / `ItemBinStorage` and onto `ItemInstance`.
// `StashableMeasurement` replaces the free-form `Item.weight: String?`.
//
// V4 still references the live top-level types here so the V3→V4
// migration stage has a destination to point at. V4 and V5 reference
// identical Swift classes — see V5's header comment for why that's
// safe under our label-only promotion.

enum InventorySchemaV4: VersionedSchema {
    static var versionIdentifier = Schema.Version(4, 0, 0)

    static var models: [any PersistentModel.Type] {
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

// MARK: - Schema V5 (current)
//
// V5 is a label-only promotion of V4. Same Swift classes, new
// `versionIdentifier`. The live types carry the V5 attributes
// (`Item.customNutritionRows`, `Item.shelfLifeYears`,
// `ItemInstance.expirationDate`, `ItemInstance.statusRaw`,
// `ItemInstance.consumedDate`) — those landed earlier as additive
// fields and SwiftData lightweight-migrated existing V4 stores
// silently. This declaration just makes the current shape an
// addressable schema version so future evolution has an explicit
// "from V5" anchor.
//
// Why no V4-frozen file: a previous attempt (see `ENHANCEMENTS.md`)
// introduced V4-frozen so V5 could reference different `@Model`
// classes — that tripped a SwiftData runtime metadata collision
// where multiple `@Model` types share the same bare class name.
// Production builds, but tests crashed with "Failed to cast model
// Stashable.Item ... to Item." Avoiding that here by keeping V5's
// `models` identical to V4's. SwiftData's hash for V4 and V5 will
// be the same; that is fine because V5 is NOT in the migration
// plan — it's only the schema the live container opens against.
//
// Trade-off: there is no explicit V4→V5 `MigrationStage`. Existing
// V4 stores match V5's hash directly and open as no-ops.
// Hypothetical fresh-from-V3 users walk V1→V2→V3→V4 via the plan,
// and SwiftData lightweight-promotes the result to V5 (same shape).
// A future, real V5→V6 with a non-additive change still has to
// pick its own way around Wall #1 — JSON round-trip is the most
// likely route.

enum InventorySchemaV5: VersionedSchema {
    static var versionIdentifier = Schema.Version(5, 0, 0)

    static var models: [any PersistentModel.Type] {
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

// MARK: - Migration Errors

enum InventoryMigrationError: Error, CustomStringConvertible {
    case unitCountMismatch(expected: Int, created: Int)

    var description: String {
        switch self {
        case .unitCountMismatch(let expected, let created):
            return "V3→V4 migration unit-count mismatch: expected \(expected), created \(created)"
        }
    }
}

// MARK: - Migration Plan

enum InventoryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            InventorySchemaV1.self,
            InventorySchemaV2.self,
            InventorySchemaV3.self,
            InventorySchemaV4.self,
        ]
    }

    static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV4]
    }

    /// V1 → V2: new `dateAdded` fields default to `Date()`, which for
    /// legacy rows would mean "migration day" — wrong for data that was
    /// added long ago. `didMigrate` backfills from each row's existing
    /// `timestamp` so the user-visible "added" date matches when they
    /// actually created the record.
    static let migrateV1toV2 = MigrationStage.custom(
        fromVersion: InventorySchemaV1.self,
        toVersion: InventorySchemaV2.self,
        willMigrate: nil,
        didMigrate: { context in
            let items = try context.fetch(FetchDescriptor<Item>())
            for item in items {
                item.dateAdded = item.timestamp
            }
            let storages = try context.fetch(FetchDescriptor<ItemBinStorage>())
            for storage in storages {
                storage.dateAdded = storage.timestamp
            }
            try context.save()
        }
    )

    /// V2 → V3: move `nutritionFacts` from FoodItem to Item.
    ///
    /// SwiftData's inheritance behavior when a field migrates from a
    /// subclass to its parent class is undocumented; depending on how
    /// the underlying store represents inheritance, V2's column could be
    /// either reused or orphaned. To guarantee data preservation we
    /// snapshot every V2 FoodItem's nutritionFacts keyed by
    /// PersistentIdentifier in `willMigrate`, then re-apply the values
    /// to the matching V3 Item rows in `didMigrate`. This is correct in
    /// both cases: if the framework already preserved the column, the
    /// reassignment is a no-op; if it didn't, we restore the data
    /// ourselves.
    static let migrateV2toV3 = MigrationStage.custom(
        fromVersion: InventorySchemaV2.self,
        toVersion: InventorySchemaV3.self,
        willMigrate: { context in
            guard #available(iOS 26.0, *) else { return }
            let v2Foods = try context.fetch(FetchDescriptor<InventorySchemaV2.FoodItem>())
            var snapshot: [PersistentIdentifier: NutritionFacts] = [:]
            for food in v2Foods {
                if let facts = food.nutritionFacts {
                    snapshot[food.persistentModelID] = facts
                }
            }
            v2NutritionSnapshot = snapshot
        },
        didMigrate: { context in
            let snapshot = v2NutritionSnapshot
            v2NutritionSnapshot = [:]
            guard !snapshot.isEmpty else { return }
            // Fetch every Item once and look up by ID so we don't issue
            // one fetch per snapshotted row.
            let items = try context.fetch(FetchDescriptor<Item>())
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.persistentModelID, $0) })
            for (id, facts) in snapshot {
                byID[id]?.nutritionFacts = facts
            }
            try context.save()
        }
    )

    /// Cross-stage scratch storage for the V2→V3 nutrition snapshot.
    /// Lives at file scope (via the type) because `willMigrate` and
    /// `didMigrate` are separate `@Sendable` closures that can't share
    /// captured state. Cleared by `didMigrate` after restore.
    nonisolated(unsafe) private static var v2NutritionSnapshot: [PersistentIdentifier: NutritionFacts] = [:]

    /// V3 → V4: explode `ItemBinStorage` and `Item.unallocatedQuantity`
    /// into first-class `ItemInstance` rows; parse `Item.weight: String?`
    /// into `Item.defaultMeasurement`; move `Item.lastLocationPhoto`
    /// onto the most-recently-added instance.
    ///
    /// Dual-write design: V4 keeps the legacy fields populated alongside
    /// the new `instances` relationship. This `didMigrate` only ADDS
    /// new rows / fills new fields; it does not remove the source data.
    /// The V5 migration (future) drops the legacy fields after the
    /// dual-write contract has soaked in production.
    ///
    /// Invariant: number of `ItemInstance` rows created equals
    /// `sum(unallocatedQuantity) + sum(quantityInBin)`. Throws
    /// `InventoryMigrationError.unitCountMismatch` on drift so SwiftData
    /// rolls back the stage and the user keeps their V3 data intact.
    static let migrateV3toV4 = MigrationStage.custom(
        fromVersion: InventorySchemaV3.self,
        toVersion: InventorySchemaV4.self,
        willMigrate: nil,
        didMigrate: { context in
            let storages = try context.fetch(FetchDescriptor<ItemBinStorage>())
            let items = try context.fetch(FetchDescriptor<Item>())

            var totalCreated = 0
            var totalExpected = 0

            // 1. Explode every ItemBinStorage into ItemInstance rows.
            for storage in storages {
                guard let parentItem = storage.item else { continue }
                totalExpected += storage.quantityInBin

                // Labeled units: one instance per (qr, date) pair.
                for (qr, date) in storage.instanceQRDates {
                    let inst = ItemInstance(
                        item: parentItem,
                        bin: storage.bin,
                        qrCode: qr,
                        notes: storage.notes,
                        dateAdded: date
                    )
                    context.insert(inst)
                    totalCreated += 1
                }
                // Unlabeled units: fill the gap between labeled count and total.
                let unlabeled = max(0, storage.quantityInBin - storage.instanceQRDates.count)
                for _ in 0..<unlabeled {
                    let inst = ItemInstance(
                        item: parentItem,
                        bin: storage.bin,
                        notes: storage.notes,
                        dateAdded: storage.dateAdded
                    )
                    context.insert(inst)
                    totalCreated += 1
                }
            }

            // 2. For each Item: unallocated instances + weight parse + lastLocationPhoto.
            for item in items {
                totalExpected += item.unallocatedQuantity
                for i in 0..<item.unallocatedQuantity {
                    let inst = ItemInstance(
                        item: item,
                        bin: nil,
                        qrCode: (i == 0) ? item.qrCode : nil,
                        dateAdded: item.dateAdded
                    )
                    context.insert(inst)
                    totalCreated += 1
                }

                // Parse Item.weight: String? → Item.defaultMeasurement.
                if let raw = item.weight, !raw.isEmpty {
                    if let parsed = MeasurementParser.parse(raw) {
                        item.defaultMeasurement = parsed
                    } else {
                        let prefix = "Original weight: \(raw)\n"
                        item.notes = prefix + item.notes
                    }
                }

                // Move lastLocationPhoto onto the most-recently-added instance.
                if let photo = item.lastLocationPhoto,
                   let recent = item.instances.max(by: { $0.dateAdded < $1.dateAdded }) {
                    recent.lastLocationPhoto = photo
                }
            }

            // 3. Invariant: every legacy unit has a corresponding instance.
            guard totalCreated == totalExpected else {
                throw InventoryMigrationError.unitCountMismatch(
                    expected: totalExpected,
                    created: totalCreated
                )
            }

            try context.save()
        }
    )
}
