//
//  Measurement.swift
//  Inventory
//
//  Generic per-instance measurement: a numeric value plus a unit
//  identifier. Identifiers resolve through `UnitRegistry` (built-in list
//  first, then user-defined `CustomUnit` rows) so callers stay agnostic
//  about which kind of unit they're displaying.
//
//  Used in two places:
//    - `Item.defaultMeasurement` — the SKU's spec value (e.g. "12 oz on
//      the package"). Optional. Seeds the picker when the user adds a
//      new instance with no measured value yet.
//    - `ItemInstance.measurement` — the per-unit measured value. Optional;
//      nil falls back to the parent Item's default for display.
//

import Foundation

// MARK: - Measurement value

/// A measurement is a number + a unit identifier. The identifier is a
/// string so user-defined units (see `CustomUnit`) coexist with built-ins
/// in the same field without any special casing.
struct StashableMeasurement: Codable, Hashable {
    var value: Double
    var unitIdentifier: String

    init(value: Double, unitIdentifier: String) {
        self.value = value
        self.unitIdentifier = unitIdentifier
    }
}

// MARK: - Dimension

/// What kind of physical quantity a unit represents. UI uses this to
/// group units in the picker; we don't enforce dimension matching
/// between an Item's default and an Instance's value because that would
/// reject reasonable cases (a "12 oz can" SKU stocked as "3 each").
enum MeasurementDimension: String, Codable, CaseIterable, Identifiable {
    case weight
    case volume
    case length
    case count
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .weight: return "Weight"
        case .volume: return "Volume"
        case .length: return "Length"
        case .count: return "Count"
        case .other: return "Other"
        }
    }
}

// MARK: - Built-in units

/// Compile-time-known unit. The full set lives in `BuiltInUnit.all`. To
/// add a new built-in, append a row there — no migration needed.
struct BuiltInUnit: Hashable {
    let identifier: String     // canonical, lowercase, stable forever
    let displayName: String
    let abbreviation: String
    let dimension: MeasurementDimension

    /// All built-in units. Identifiers must be unique across this list
    /// AND must not collide with any `CustomUnit.identifier`.
    static let all: [BuiltInUnit] = [
        // Weight
        .init(identifier: "g",  displayName: "Grams",     abbreviation: "g",  dimension: .weight),
        .init(identifier: "kg", displayName: "Kilograms", abbreviation: "kg", dimension: .weight),
        .init(identifier: "oz", displayName: "Ounces",    abbreviation: "oz", dimension: .weight),
        .init(identifier: "lb", displayName: "Pounds",    abbreviation: "lb", dimension: .weight),
        // Volume
        .init(identifier: "ml",    displayName: "Milliliters",  abbreviation: "ml",    dimension: .volume),
        .init(identifier: "l",     displayName: "Liters",       abbreviation: "L",     dimension: .volume),
        .init(identifier: "floz",  displayName: "Fluid Ounces", abbreviation: "fl oz", dimension: .volume),
        .init(identifier: "cup",   displayName: "Cups",         abbreviation: "cup",   dimension: .volume),
        .init(identifier: "gal",   displayName: "Gallons",      abbreviation: "gal",   dimension: .volume),
        .init(identifier: "tsp",   displayName: "Teaspoons",    abbreviation: "tsp",   dimension: .volume),
        .init(identifier: "tbsp",  displayName: "Tablespoons",  abbreviation: "tbsp",  dimension: .volume),
        // Length
        .init(identifier: "mm", displayName: "Millimeters", abbreviation: "mm", dimension: .length),
        .init(identifier: "cm", displayName: "Centimeters", abbreviation: "cm", dimension: .length),
        .init(identifier: "m",  displayName: "Meters",      abbreviation: "m",  dimension: .length),
        .init(identifier: "in", displayName: "Inches",      abbreviation: "in", dimension: .length),
        .init(identifier: "ft", displayName: "Feet",        abbreviation: "ft", dimension: .length),
        // Count
        .init(identifier: "ct", displayName: "Each", abbreviation: "ea", dimension: .count),
    ]

    static let byIdentifier: [String: BuiltInUnit] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.identifier, $0) })
}

// MARK: - Parser

/// Best-effort parser for legacy free-form weight strings (e.g. "12 oz",
/// "1.5 lb", "500g"). Used by the V3→V4 migration to upgrade
/// `Item.weight: String?` rows; anything that doesn't parse cleanly is
/// preserved as raw text in `Item.notes` rather than dropped.
enum MeasurementParser {
    /// Aliases (lowercased, stripped) → canonical built-in identifier.
    /// Order doesn't matter; longer/more-specific aliases ("fl oz" before
    /// "oz") are handled by the matching loop preferring length.
    private static let aliases: [(alias: String, identifier: String)] = [
        // Weight
        ("g", "g"), ("gram", "g"), ("grams", "g"), ("gm", "g"), ("gms", "g"),
        ("kg", "kg"), ("kilogram", "kg"), ("kilograms", "kg"), ("kgs", "kg"),
        ("oz", "oz"), ("ounce", "oz"), ("ounces", "oz"),
        ("lb", "lb"), ("lbs", "lb"), ("pound", "lb"), ("pounds", "lb"),
        // Volume — "fl oz" must beat plain "oz" via the longest-match loop
        ("fl oz", "floz"), ("floz", "floz"), ("fluid ounce", "floz"), ("fluid ounces", "floz"),
        ("ml", "ml"), ("milliliter", "ml"), ("milliliters", "ml"),
        ("l", "l"), ("liter", "l"), ("liters", "l"), ("litre", "l"), ("litres", "l"),
        ("cup", "cup"), ("cups", "cup"),
        ("gal", "gal"), ("gallon", "gal"), ("gallons", "gal"),
        ("tsp", "tsp"), ("teaspoon", "tsp"), ("teaspoons", "tsp"),
        ("tbsp", "tbsp"), ("tablespoon", "tbsp"), ("tablespoons", "tbsp"),
        // Length
        ("mm", "mm"), ("millimeter", "mm"), ("millimeters", "mm"),
        ("cm", "cm"), ("centimeter", "cm"), ("centimeters", "cm"),
        ("m", "m"), ("meter", "m"), ("meters", "m"),
        ("in", "in"), ("inch", "in"), ("inches", "in"),
        ("ft", "ft"), ("foot", "ft"), ("feet", "ft"),
        // Count
        ("ct", "ct"), ("each", "ct"), ("ea", "ct"),
    ]

    /// Parse a free-form measurement string. Returns nil for anything
    /// not in the form `<number><optional-space><unit>`. Conservative on
    /// purpose: an ambiguous input (`"about a pound"`, `"12"`, `""`) gets
    /// `nil` so the caller can preserve the raw text.
    static func parse(_ raw: String) -> StashableMeasurement? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        // Walk character by character: leading numeric run, then the rest
        // is a unit token (after whitespace).
        var numEnd = trimmed.startIndex
        var sawDigit = false
        var sawDot = false
        while numEnd < trimmed.endIndex {
            let ch = trimmed[numEnd]
            if ch.isNumber { sawDigit = true; numEnd = trimmed.index(after: numEnd); continue }
            if ch == "." && !sawDot { sawDot = true; numEnd = trimmed.index(after: numEnd); continue }
            break
        }
        guard sawDigit else { return nil }

        let numberPart = String(trimmed[trimmed.startIndex..<numEnd])
        guard let value = Double(numberPart) else { return nil }

        let unitPart = trimmed[numEnd..<trimmed.endIndex]
            .trimmingCharacters(in: .whitespaces)

        if unitPart.isEmpty { return nil }

        // Match longest alias first so "fl oz" wins over "oz" for "12 fl oz".
        let candidates = aliases
            .filter { unitPart == $0.alias }
            .sorted { $0.alias.count > $1.alias.count }

        guard let match = candidates.first else { return nil }
        return StashableMeasurement(value: value, unitIdentifier: match.identifier)
    }
}
