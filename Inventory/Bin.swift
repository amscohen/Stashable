//
//  Bin.swift
//  Inventory
//
//  Persistence model for a storage container. A single `Bin` entity backs
//  every kind of storage the app supports (bins, shelves, …) — the
//  `StorageKind` enum on each instance tells you what kind of container it
//  is. `StorageContainer` is a Swift typealias for `Bin` used in new code
//  where the generic meaning matters more than the historical name.
//
//  Containers nest via `parent`/`children` so a Bin can sit on a Shelf,
//  a Shelf can sit in a Room, etc.
//

import Foundation
import SwiftData

// MARK: - Storage kind

/// The user-visible "type" of a storage container. Persisted as the raw
/// string so new kinds can be added without a SwiftData migration.
enum StorageKind: String, CaseIterable, Codable, Identifiable {
    case bin
    case shelf

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bin:   return "Bin"
        case .shelf: return "Shelf"
        }
    }

    /// Plural for list headers and zero-state copy.
    var pluralName: String {
        switch self {
        case .bin:   return "Bins"
        case .shelf: return "Shelves"
        }
    }

    var iconName: String {
        switch self {
        case .bin:   return "shippingbox.fill"
        case .shelf: return "books.vertical.fill"
        }
    }
}

// MARK: - Bin (a.k.a. StorageContainer)

@Model
final class Bin {
    // Defaults on declarations are required for CloudKit record schema
    // generation — see Item for the rationale.
    var name: String = ""
    var identifier: String = ""
    var location: String = ""

    /// Promoted to CKAsset when synced — keeps the parent record small.
    @Attribute(.externalStorage)
    var locationPhoto: Data?

    var notes: String = ""
    var timestamp: Date = Date()

    /// The kind of container this row represents. Stored as the raw enum
    /// value so adding new `StorageKind` cases is a source-only change —
    /// existing rows just fall back to `.bin` via `kind`'s getter.
    /// Defaults to "bin" so rows persisted before the kind field existed
    /// migrate cleanly.
    var kindRaw: String = StorageKind.bin.rawValue

    /// Parent container. A bin on a shelf has `parent == theShelf`; a
    /// top-level container has `parent == nil`.
    var parent: Bin?

    /// Containers nested inside this one. Nullify on delete so removing a
    /// shelf doesn't cascade into destroying the bins that were on it —
    /// those just become top-level.
    @Relationship(deleteRule: .nullify, inverse: \Bin.parent)
    var children: [Bin] = []

    /// V4: per-unit instances housed in this container. `.nullify` so
    /// deleting a bin orphans its instances (they become unallocated)
    /// rather than destroying the units. This matches the effective
    /// behavior of the legacy `.cascade` on `itemStorages` — the cascade
    /// killed the join row, not the items themselves.
    @Relationship(deleteRule: .nullify, inverse: \ItemInstance.bin)
    var instances: [ItemInstance] = []

    /// DUAL-WRITE LEGACY — kept through V4 lifetime so the V3→V4→V5
    /// migration path can verify no data was lost. UI must NOT read
    /// from this; reads go through `instances` above. V5 drops it.
    @Relationship(deleteRule: .cascade)
    var itemStorages: [ItemBinStorage] = []

    @Relationship(deleteRule: .nullify)
    var tags: [Tag] = []

    init(kind: StorageKind = .bin,
         name: String,
         identifier: String = "",
         location: String = "",
         notes: String = "",
         parent: Bin? = nil) {
        self.kindRaw = kind.rawValue
        self.name = name
        self.identifier = identifier
        self.location = location
        self.notes = notes
        self.timestamp = Date()
        self.locationPhoto = nil
        self.parent = parent
    }

    /// Typed accessor over `kindRaw`. Unknown persisted values fall back
    /// to `.bin` so a new client version that dropped a case keeps working.
    var kind: StorageKind {
        get { StorageKind(rawValue: kindRaw) ?? .bin }
        set { kindRaw = newValue.rawValue }
    }

    /// Active units in this container. V5 onwards: consumed instances
    /// are filtered out so active-inventory math doesn't see them.
    var activeInstances: [ItemInstance] {
        instances.filter(\.isActive)
    }

    /// Total active physical units directly in this container.
    var totalItems: Int { activeInstances.count }

    /// Active items in this container AND all descendants.
    var totalItemsIncludingDescendants: Int {
        totalItems + children.reduce(0) { $0 + $1.totalItemsIncludingDescendants }
    }

    /// Number of distinct SKUs with at least one active unit here.
    var itemCount: Int {
        var seen = Set<PersistentIdentifier>()
        for inst in activeInstances {
            if let id = inst.item?.persistentModelID { seen.insert(id) }
        }
        return seen.count
    }

    /// Active instances grouped by SKU for the UI row layout.
    var instancesGroupedByItem: [(item: Item, instances: [ItemInstance])] {
        var byItemID: [PersistentIdentifier: [ItemInstance]] = [:]
        for inst in activeInstances {
            guard let id = inst.item?.persistentModelID else { continue }
            byItemID[id, default: []].append(inst)
        }
        return byItemID
            .compactMap { (_, group) -> (item: Item, instances: [ItemInstance])? in
                guard let item = group.first?.item else { return nil }
                return (item: item, instances: group)
            }
            .sorted { $0.item.name < $1.item.name }
    }
}

/// Preferred Swift name in new code. `Bin` stays as the persisted class
/// name to avoid a SwiftData entity rename.
typealias StorageContainer = Bin
