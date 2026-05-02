//
//  CustomNutritionRowsTests.swift
//  InventoryTests
//
//  Two concerns covered here:
//
//  1. Stored attribute defaults & round-trip on `Item` (V5 promoted
//     `customNutritionRows` and `shelfLifeYears` from a notes-marker
//     hack to real attributes).
//  2. `ItemMetaMigrator.parse(notes:)` — read-only legacy parser used
//     by the V4→V5 migration and the backup-import path. Verifies it
//     extracts both V2 (combined `ItemMeta`) and V1 (custom-rows-only)
//     marker formats and strips the markers from the resulting notes.
//

import Testing
import Foundation
@testable import Stashable

@Suite("Item nutrition + shelf-life attributes")
struct CustomNutritionRowsTests {

    // MARK: - Stored attribute defaults

    @Test("A new Item has empty customNutritionRows and 1-year shelf life")
    func defaults() {
        let item = Item(name: "Default")
        #expect(item.customNutritionRows.isEmpty)
        #expect(item.shelfLifeYears == 1)
        #expect(item.notes == "")
    }

    @Test("Stored customNutritionRows round-trips without touching notes")
    func storedRowsRoundTrip() {
        let item = Item(name: "Yogurt", notes: "Tangy.")
        item.customNutritionRows = [
            CustomNutritionRow(label: "Calcium", value: "200mg"),
            CustomNutritionRow(label: "Vitamin D", value: "4mcg"),
        ]
        #expect(item.customNutritionRows.count == 2)
        #expect(item.customNutritionRows.last?.label == "Vitamin D")
        // Notes is plain user prose — no marker hack any more.
        #expect(item.notes == "Tangy.")
    }

    @Test("Stored shelfLifeYears round-trips and stays out of notes")
    func storedShelfLifeRoundTrip() {
        let item = Item(name: "Cheese", notes: "Sharp cheddar.")
        item.shelfLifeYears = 3
        #expect(item.shelfLifeYears == 3)
        #expect(item.notes == "Sharp cheddar.")
    }

    // MARK: - ItemMetaMigrator (legacy notes-marker parser)

    @Test("Parser returns defaults when notes contains no marker")
    func parserPlainNotes() {
        let parsed = ItemMetaMigrator.parse(notes: "Just user prose.")
        #expect(parsed.customRows.isEmpty)
        #expect(parsed.shelfLifeYears == 1)
        #expect(parsed.strippedNotes == "Just user prose.")
    }

    @Test("Parser extracts V2 STASH_META_V2 blob (rows + shelf life)")
    func parserV2Blob() {
        let prose = "User wrote this."
        let json = #"{"customRows":[{"label":"Iron","value":"18mg"}],"shelfLifeYears":4}"#
        let notes = prose + "\n\n⌗STASH_META_V2: " + json

        let parsed = ItemMetaMigrator.parse(notes: notes)
        #expect(parsed.customRows.count == 1)
        #expect(parsed.customRows.first?.label == "Iron")
        #expect(parsed.customRows.first?.value == "18mg")
        #expect(parsed.shelfLifeYears == 4)
        #expect(parsed.strippedNotes == prose)
    }

    @Test("Parser extracts V1 STASH_NUTRITION_ROWS_V1 blob (rows only, default shelf life)")
    func parserV1Blob() {
        let prose = "Older notes."
        let json = #"[{"label":"Calcium","value":"100mg"}]"#
        let notes = prose + "\n\n⌗STASH_NUTRITION_ROWS_V1: " + json

        let parsed = ItemMetaMigrator.parse(notes: notes)
        #expect(parsed.customRows.count == 1)
        #expect(parsed.customRows.first?.label == "Calcium")
        // V1 blob has no shelf life — parser falls back to V5 default.
        #expect(parsed.shelfLifeYears == 1)
        #expect(parsed.strippedNotes == prose)
    }

    @Test("Parser strips markers even when JSON is malformed")
    func parserMalformedJSONStillStrips() {
        let prose = "Recoverable prose."
        let bad = "{not json"
        let notes = prose + "\n\n⌗STASH_META_V2: " + bad

        let parsed = ItemMetaMigrator.parse(notes: notes)
        // Defaults on parse failure — better than crashing on import.
        #expect(parsed.customRows.isEmpty)
        #expect(parsed.shelfLifeYears == 1)
        // Stripping is regex-free (range scan), so malformed JSON
        // doesn't prevent the marker from being removed.
        #expect(parsed.strippedNotes == prose)
    }

    @Test("Empty input is handled cleanly")
    func parserEmpty() {
        let parsed = ItemMetaMigrator.parse(notes: "")
        #expect(parsed.customRows.isEmpty)
        #expect(parsed.shelfLifeYears == 1)
        #expect(parsed.strippedNotes == "")
    }
}
