//
//  Item.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import Foundation
import SwiftData

// MARK: - Uniqueness helpers
// Call these before inserting or updating to avoid silent duplicates.

@Model
class Item {
    // Every non-optional stored property has a default value on the
    // declaration itself (not just in init) so that SwiftData's CloudKit
    // backing can generate a record schema. CloudKit requires every
    // field to be either optional or have a default.
    var name: String = ""
    var barcode: String?

    /// SKU-level "default" measurement (e.g. "12 oz on the package").
    /// Per-unit measured values live on `ItemInstance.measurement`.
    /// V4 added this field; V3's `weight: String?` is parsed into here
    /// during the V3→V4 migration.
    var defaultMeasurement: StashableMeasurement?

    // ⚠️  DUAL-WRITE LEGACY FIELDS — kept through V4 lifetime so the
    // V3→V4→V5 migration path can verify no data was lost. V5 drops
    // these. UI must NOT read from them; reads go through the
    // `instances` relationship below. Mutations write to BOTH shapes
    // (see `InventoryMutations`) until the V5 cleanup migration.
    var qrCode: String?
    var price: Double?
    var weight: String?
    var timestamp: Date = Date()

    /// User-visible "when added to inventory" date. Defaults to today on
    /// creation and is editable in the UI (unlike `timestamp`, which is a
    /// fixed creation-time audit marker). Legacy V1 rows are backfilled
    /// from `timestamp` during the V1→V2 migration. Kept as a
    /// dual-write field through V4; V5 drops it in favor of the
    /// `min(instances.dateAdded)` computed accessor below.
    var dateAdded: Date = Date()

    /// Photos are promoted to CKAsset when synced to iCloud —
    /// `.externalStorage` keeps the parent record under the ~1 MB
    /// non-asset size cap while still allowing arbitrarily large blobs.
    @Attribute(.externalStorage)
    var photos: [Data] = []

    var notes: String = ""

    // Quantity not stored in a bin. DUAL-WRITE — see note above.
    var unallocatedQuantity: Int = 0

    /// DUAL-WRITE — see note above. Migrated onto the most-recently-added
    /// instance during V3→V4; new writes go to `ItemInstance.lastLocationPhoto`.
    @Attribute(.externalStorage)
    var lastLocationPhoto: Data?

    /// Index into `photos` of the photo shown in list rows and as the item's main image.
    var thumbnailIndex: Int = 0

    /// The thumbnail photo, clamped to a valid index. Returns `nil` if there are no photos.
    var thumbnailPhoto: Data? {
        guard !photos.isEmpty else { return nil }
        return photos[min(thumbnailIndex, photos.count - 1)]
    }

    /// V4: per-unit instances. Cascade-delete so removing a SKU removes
    /// every physical unit of it.
    @Relationship(deleteRule: .cascade, inverse: \ItemInstance.item)
    var instances: [ItemInstance] = []

    /// DUAL-WRITE — see note above. Removed in V5.
    @Relationship(deleteRule: .cascade)
    var binStorages: [ItemBinStorage] = []

    @Relationship(deleteRule: .nullify)
    var tags: [Tag] = []

    /// Parsed Nutrition Facts panel data. Lives on the base `Item` (not
    /// just `FoodItem`) so any item can carry nutrition info without
    /// requiring in-place subclass promotion — SwiftData doesn't let us
    /// re-type an existing row, which previously meant a label scan on
    /// an already-saved base `Item` had nowhere to land. See
    /// `InventorySchemaV3` for the migration that moved the field here.
    var nutritionFacts: NutritionFacts? = nil

    /// User-authored extra rows shown beneath the FDA panel. V5 promotes
    /// this from a `notes`-marker JSON blob to a real attribute.
    var customNutritionRows: [CustomNutritionRow] = []

    /// Default expected shelf life in years; drives the per-instance
    /// `computedExpirationDate` formula. V5 promotes this from a
    /// `notes`-marker int to a real attribute. UI is a Stepper bounded
    /// at 0, so no clamp on the setter.
    var shelfLifeYears: Int = 1

    /// Default storage container for new units of this SKU. When the
    /// user adds an instance without specifying a bin, it lands here.
    /// Nullify on bin deletion so a removed bin doesn't leave items
    /// pointing at a dead reference. UI is a picker in `ItemDetailView`.
    @Relationship(deleteRule: .nullify)
    var currentBin: Bin?

    /// Creates an Item with shared metadata only. Quantity is *not* set
    /// here — under V4's dual-write, every unit must be a real
    /// `ItemInstance`, so populate quantity via
    /// `InventoryMutations.add(count:of:to:in:)` after inserting the
    /// item into a model context. The `quantity` parameter is retained
    /// for source compatibility but ignored (asserts in debug builds if
    /// passed a non-zero value so the call site is updated).
    init(name: String,
         quantity: Int = 0,
         barcode: String? = nil,
         qrCode: String? = nil,
         notes: String = "",
         dateAdded: Date = Date()) {
        self.name = name
        self.barcode = barcode
        self.qrCode = qrCode
        self.timestamp = Date()
        self.dateAdded = dateAdded
        self.photos = []
        self.notes = notes
        self.unallocatedQuantity = 0
        self.lastLocationPhoto = nil
        #if DEBUG
        if quantity != 0 {
            assertionFailure(
                "Item.init was called with quantity=\(quantity); use InventoryMutations.add(...) after insert instead so dual-write stays consistent."
            )
        }
        #endif
    }

    // MARK: - Quantity accessors (active-only, V5)
    //
    // Active-inventory totals filter to `status == .active` so consumed
    // units are invisible to "how many do I have" math. The legacy
    // `unallocatedQuantity` / `binStorages.quantityInBin` fields are
    // also tracked-as-active by the dual-write in `InventoryMutations`
    // (consume + remove both decrement them).

    /// All currently-active units of this SKU. Consumed instances
    /// remain in `instances` for analytics but never count here.
    var activeInstances: [ItemInstance] {
        instances.filter(\.isActive)
    }

    var totalQuantity: Int { activeInstances.count }

    var quantityInBins: Int {
        activeInstances.lazy.filter { $0.bin != nil }.count
    }

    /// Number of active instances not currently placed in any bin.
    var unallocatedInstanceCount: Int {
        activeInstances.lazy.filter { $0.bin == nil }.count
    }

    var isInBins: Bool {
        activeInstances.contains(where: { $0.bin != nil })
    }

    /// Distinct bins this item has at least one *active* instance in.
    var binCount: Int {
        var seen = Set<PersistentIdentifier>()
        for inst in activeInstances {
            if let id = inst.bin?.persistentModelID { seen.insert(id) }
        }
        return seen.count
    }

    /// Distinct bins housing at least one active instance of this item.
    /// Replaces iterating `binStorages` in V7-prep view code — reads the
    /// instance graph directly instead of the legacy join. Sorted by
    /// bin name for stable UI.
    var activeBins: [Bin] {
        var seen = Set<PersistentIdentifier>()
        var result: [Bin] = []
        for inst in activeInstances {
            guard let bin = inst.bin else { continue }
            if seen.insert(bin.persistentModelID).inserted {
                result.append(bin)
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    /// Count of active instances of this item sitting in the given bin.
    /// The per-bin equivalent of `unallocatedInstanceCount`. Prefer this
    /// to `binStorages.first(where:)?.quantityInBin` in new code.
    func activeCount(in bin: Bin) -> Int {
        let id = bin.persistentModelID
        return activeInstances.lazy.filter { $0.bin?.persistentModelID == id }.count
    }

    /// Active instances grouped by bin for the UI row layout. nil bin =
    /// unallocated section. Consumed instances are excluded — they
    /// never appear in active-inventory views. Order: bins by name,
    /// unallocated last.
    var instancesGroupedByBin: [(bin: Bin?, instances: [ItemInstance])] {
        var byBinID: [PersistentIdentifier?: [ItemInstance]] = [:]
        for inst in activeInstances {
            byBinID[inst.bin?.persistentModelID, default: []].append(inst)
        }
        let placed: [(bin: Bin?, instances: [ItemInstance])] = byBinID
            .compactMap { (id, group) in
                guard id != nil, let bin = group.first?.bin else { return nil }
                return (bin: Optional(bin), instances: group)
            }
            .sorted { ($0.bin?.name ?? "") < ($1.bin?.name ?? "") }
        let unallocated = byBinID[nil] ?? []
        return placed + (unallocated.isEmpty ? [] : [(bin: nil, instances: unallocated)])
    }

    /// Touch large binary attributes and relationships so SwiftData resolves faults
    /// before the object is deleted. Without this, deleting an item whose photos were
    /// never accessed in the current context can crash.
    func resolveFaultsForDeletion() {
        _ = photos
        _ = lastLocationPhoto
        _ = binStorages.count
        for inst in instances { inst.resolveFaultsForDeletion() }
    }

    /// Returns true if no other item in the context already uses this barcode.
    static func barcodeIsUnique(_ barcode: String, excluding item: Item? = nil, in context: ModelContext) -> Bool {
        let all = (try? context.fetch(FetchDescriptor<Item>())) ?? []
        let matches = all.filter { $0.barcode == barcode }
        if let excluded = item {
            return !matches.contains { $0.persistentModelID != excluded.persistentModelID }
        }
        return matches.isEmpty
    }
    
    /// Soft-consume a single active instance identified by a per-unit
    /// QR code. Routes through `InventoryMutations.consume` so the
    /// row stays in the store with `status == .consumed`. Returns
    /// (consumed, bin) — bin is nil if the unit was unallocated.
    /// Already-consumed instances are skipped so a re-scan of the
    /// same label doesn't double-consume.
    ///
    /// V6: the legacy SKU-level-QR fallback that V4-era code paths
    /// relied on is gone. Per-unit QRs are the only match path.
    func consumeInstance(byQR qr: String) -> (Bool, Bin?) {
        if let match = instances.first(where: { $0.qrCode == qr && $0.isActive }) {
            let bin = match.bin
            guard let context = match.modelContext else { return (false, nil) }
            InventoryMutations.consume(match, in: context)
            return (true, bin)
        }
        return (false, nil)
    }
}

// MARK: - FoodItem

/// Marker subclass of `Item` for rows the nutrition-label recognizer
/// classified as food. As of V3 the actual `nutritionFacts` field lives
/// on the base `Item`, so this class adds no stored properties — its
/// only job is to give the UI a stable type discriminator (`item is
/// FoodItem`) that drives the leaf glyph and green tint in row views.
///
/// Existing rows that were FoodItems before V3 retain their type
/// through the migration; new rows become FoodItems via the explicit
/// `FoodItem(...)` initializer below when the recognizer flags a food
/// label at creation time.
// @Model is applied to FoodItem so the macro regenerates init scaffolding
// (init(backingData:), actor isolation, backing-data accessors) for the subclass
// rather than exposing the parent's macro-generated @MainActor inits through
// bare inheritance, which causes actor-isolation mismatches.
// @available is required by the macro when used on a PersistentModel subclass.
@available(macOS 26.0, iOS 26.0, watchOS 26.0, tvOS 26.0, *)
@Model
final class FoodItem: Item {
    init(
        name: String,
        quantity: Int = 0,
        barcode: String? = nil,
        qrCode: String? = nil,
        notes: String = "",
        dateAdded: Date = Date(),
        nutritionFacts: NutritionFacts? = nil
    ) {
        super.init(name: name, quantity: quantity, barcode: barcode, qrCode: qrCode, notes: notes, dateAdded: dateAdded)
        self.nutritionFacts = nutritionFacts
    }
}

// MARK: - ItemBinStorage

@Model
final class ItemBinStorage {
    // Defaults on declarations are required for CloudKit record schema
    // generation — see Item for the rationale.
    var quantityInBin: Int = 0
    var timestamp: Date = Date()
    var notes: String = ""

    /// User-visible "when this batch was added to this bin" date.
    /// Defaults to today and is set/overridden via the adjustment UI.
    /// Legacy V1 rows are backfilled from `timestamp` in migration.
    var dateAdded: Date = Date()

    var item: Item?
    var bin: Bin?

    /// Unique per-instance QR codes mapped to their per-instance dates (e.g., date labeled or added).
    /// When fully labeled, the number of entries should match quantityInBin.
    var instanceQRDates: [String: Date] = [:]

    init(quantityInBin: Int, item: Item? = nil, bin: Bin? = nil, notes: String = "", instanceQRDates: [String: Date] = [:], dateAdded: Date = Date()) {
        self.quantityInBin = quantityInBin
        self.timestamp = Date()
        self.dateAdded = dateAdded
        self.notes = notes
        self.item = item
        self.bin = bin
        self.instanceQRDates = instanceQRDates
    }
    
    /// Removes a single unit matching the given QR code from this storage. Returns true if removed.
    func removeUnit(matching qr: String) -> Bool {
        if instanceQRDates.removeValue(forKey: qr) != nil {
            quantityInBin = max(0, quantityInBin - 1)
            return true
        }
        return false
    }
}

