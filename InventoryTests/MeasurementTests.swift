//
//  MeasurementTests.swift
//  InventoryTests
//
//  Coverage for `StashableMeasurement`, `BuiltInUnit.byIdentifier`, and
//  `MeasurementParser`. The parser is the most failure-prone piece:
//  the V3→V4 migration and the v1→v2 backup importer both call it on
//  legacy free-form `Item.weight: String?` rows. A regression here
//  would silently corrupt or drop measurement data.
//

import Testing
import Foundation
@testable import Stashable

@Suite("Measurement value type")
struct MeasurementValueTests {

    @Test("StashableMeasurement Codable roundtrip preserves value and unit")
    func codableRoundtrip() throws {
        let original = StashableMeasurement(value: 12.5, unitIdentifier: "oz")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(StashableMeasurement.self, from: data)
        #expect(decoded == original)
    }

    @Test("BuiltInUnit identifiers are unique")
    func builtInIdentifiersUnique() {
        let ids = BuiltInUnit.all.map(\.identifier)
        #expect(Set(ids).count == ids.count, "Two built-in units share an identifier")
    }

    @Test("BuiltInUnit.byIdentifier resolves every entry in `.all`")
    func builtInLookup() {
        for unit in BuiltInUnit.all {
            #expect(BuiltInUnit.byIdentifier[unit.identifier]?.identifier == unit.identifier)
        }
    }
}

@Suite("MeasurementParser")
struct MeasurementParserTests {

    // MARK: - Clean parses

    @Test("Parses a simple weight in ounces")
    func cleanOunces() {
        let m = MeasurementParser.parse("12 oz")
        #expect(m == StashableMeasurement(value: 12, unitIdentifier: "oz"))
    }

    @Test("Parses pounds via 'lb'")
    func cleanPounds() {
        let m = MeasurementParser.parse("1.5 lb")
        #expect(m == StashableMeasurement(value: 1.5, unitIdentifier: "lb"))
    }

    @Test("Parses grams without a separating space")
    func gramsNoSpace() {
        let m = MeasurementParser.parse("500g")
        #expect(m == StashableMeasurement(value: 500, unitIdentifier: "g"))
    }

    @Test("Parses common spelled-out aliases")
    func spelledOutUnits() {
        #expect(MeasurementParser.parse("3 ounces")?.unitIdentifier == "oz")
        #expect(MeasurementParser.parse("1 pound")?.unitIdentifier == "lb")
        #expect(MeasurementParser.parse("250 milliliters")?.unitIdentifier == "ml")
    }

    @Test("Multi-word units beat their one-word substrings")
    func multiWordPreferredOverSubstring() {
        // "fl oz" must win over plain "oz"; without the longest-match
        // rule, "12 fl oz" would parse as ounces (weight) rather than
        // fluid ounces (volume).
        let m = MeasurementParser.parse("12 fl oz")
        #expect(m?.unitIdentifier == "floz")
    }

    @Test("Case-insensitive matching")
    func caseInsensitive() {
        #expect(MeasurementParser.parse("12 OZ")?.unitIdentifier == "oz")
        #expect(MeasurementParser.parse("12 Oz")?.unitIdentifier == "oz")
    }

    // MARK: - Failures

    @Test("Empty / whitespace-only input")
    func emptyInputIsNil() {
        #expect(MeasurementParser.parse("") == nil)
        #expect(MeasurementParser.parse("   ") == nil)
    }

    @Test("Number-only input has no unit")
    func numberOnlyIsNil() {
        #expect(MeasurementParser.parse("12") == nil)
    }

    @Test("Unit-only input has no value")
    func unitOnlyIsNil() {
        #expect(MeasurementParser.parse("oz") == nil)
    }

    @Test("Free-form prose returns nil — preserves raw text for the caller")
    func freeFormProseIsNil() {
        // The V3→V4 migration relies on this: an unparseable weight
        // string is not lossily parsed; instead the raw text is moved
        // into Item.notes for manual review.
        #expect(MeasurementParser.parse("about a pound") == nil)
        #expect(MeasurementParser.parse("ish") == nil)
        #expect(MeasurementParser.parse("12 floofy") == nil)
    }
}
