//
//  CustomUnit.swift
//  Inventory
//
//  User-defined measurement units. Coexist with `BuiltInUnit` (see
//  `Measurement.swift`) — both surface through `UnitRegistry`, so a
//  `StashableMeasurement.unitIdentifier` of "stick" resolves the same
//  way as one of "g": ask the registry for display name, abbreviation,
//  and dimension.
//
//  Identifiers are author-visible and meant to stay stable forever —
//  changing one is effectively a rename and will orphan existing
//  measurements that reference it. The settings UI should treat the
//  identifier as immutable after first save (display name and
//  abbreviation stay editable).
//

import Foundation
import SwiftData

@Model
final class CustomUnit {
    /// Stable canonical id. Lowercase, no spaces. Treat as immutable
    /// after first save — UI may surface `displayName` for editing.
    @Attribute(.unique)
    var identifier: String = ""

    var displayName: String = ""
    var abbreviation: String = ""

    /// Stored as the raw string so adding a new `MeasurementDimension`
    /// case never requires a SwiftData migration.
    var dimensionRaw: String = MeasurementDimension.other.rawValue

    var timestamp: Date = Date()

    init(identifier: String,
         displayName: String,
         abbreviation: String,
         dimension: MeasurementDimension) {
        self.identifier = identifier
        self.displayName = displayName
        self.abbreviation = abbreviation
        self.dimensionRaw = dimension.rawValue
        self.timestamp = Date()
    }

    /// Typed accessor. Unknown persisted values fall back to `.other`.
    var dimension: MeasurementDimension {
        get { MeasurementDimension(rawValue: dimensionRaw) ?? .other }
        set { dimensionRaw = newValue.rawValue }
    }
}

// MARK: - UnitRegistry

/// Resolves a unit identifier to display metadata. Built-ins win on
/// collisions (a custom unit with id "g" is shadowed by the built-in
/// gram). The settings UI should refuse to save a custom unit whose
/// identifier matches a built-in to keep this rule intuitive.
enum UnitRegistry {

    /// Resolved view of a unit, flattened across the built-in/custom
    /// distinction so callers can render either uniformly.
    struct Resolved: Hashable {
        let identifier: String
        let displayName: String
        let abbreviation: String
        let dimension: MeasurementDimension
        let isCustom: Bool
    }

    /// Look up a unit by identifier. Returns nil if the identifier isn't
    /// known by either the built-in list or the user's `CustomUnit`
    /// table — callers should render the raw identifier as a fallback
    /// in that case rather than crashing.
    static func resolve(_ identifier: String, in context: ModelContext) -> Resolved? {
        if let builtin = BuiltInUnit.byIdentifier[identifier] {
            return Resolved(
                identifier: builtin.identifier,
                displayName: builtin.displayName,
                abbreviation: builtin.abbreviation,
                dimension: builtin.dimension,
                isCustom: false
            )
        }
        let descriptor = FetchDescriptor<CustomUnit>(
            predicate: #Predicate { $0.identifier == identifier }
        )
        if let custom = (try? context.fetch(descriptor))?.first {
            return Resolved(
                identifier: custom.identifier,
                displayName: custom.displayName,
                abbreviation: custom.abbreviation,
                dimension: custom.dimension,
                isCustom: true
            )
        }
        return nil
    }

    /// All known units (built-ins + custom) grouped by dimension. For
    /// the unit picker.
    static func allByDimension(in context: ModelContext) -> [MeasurementDimension: [Resolved]] {
        var result: [MeasurementDimension: [Resolved]] = [:]
        for builtin in BuiltInUnit.all {
            result[builtin.dimension, default: []].append(
                Resolved(
                    identifier: builtin.identifier,
                    displayName: builtin.displayName,
                    abbreviation: builtin.abbreviation,
                    dimension: builtin.dimension,
                    isCustom: false
                )
            )
        }
        let customs = (try? context.fetch(FetchDescriptor<CustomUnit>())) ?? []
        for custom in customs {
            result[custom.dimension, default: []].append(
                Resolved(
                    identifier: custom.identifier,
                    displayName: custom.displayName,
                    abbreviation: custom.abbreviation,
                    dimension: custom.dimension,
                    isCustom: true
                )
            )
        }
        return result
    }

    /// True if a proposed custom unit identifier collides with a built-in.
    static func isReservedIdentifier(_ identifier: String) -> Bool {
        BuiltInUnit.byIdentifier[identifier] != nil
    }
}
