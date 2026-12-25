//
//  NutritionLabelParserTests.swift
//  InventoryTests
//
//  Exercises the OCR → NutritionFacts parser. Covers signal detection,
//  normalization of common OCR substitutions, the flat-line extractor,
//  the spatial-row extractor, and the panel-term suppression hook used
//  by Smart Analysis suggestion chips.
//

import Testing
import Foundation
@testable import Stashable

private typealias Row = NutritionLabelParser.SpatialRow

@Suite("NutritionLabelParser")
struct NutritionLabelParserTests {

    // MARK: - Signal detection

    @Test("No signals → nil")
    func noSignals() {
        let facts = NutritionLabelParser.parse(from: ["Just a brand name", "ingredients listed here"])
        #expect(facts == nil)
    }

    @Test("Empty input → nil")
    func emptyInput() {
        #expect(NutritionLabelParser.parse(from: []) == nil)
        #expect(NutritionLabelParser.parse(fromRows: []) == nil)
    }

    @Test("Header word 'Nutrition' alone is enough")
    func nutritionHeaderSuffices() {
        let facts = NutritionLabelParser.parse(from: ["Nutrition Facts", "Totally garbled OCR text"])
        #expect(facts != nil)
    }

    @Test("Two keyword hits pass when header is missing")
    func twoKeywordsSuffice() {
        let facts = NutritionLabelParser.parse(from: ["Total Fat 0g", "Sodium 140mg"])
        #expect(facts != nil)
    }

    @Test("One keyword alone is not enough")
    func oneKeywordInsufficient() {
        let facts = NutritionLabelParser.parse(from: ["Rich in calcium"])
        #expect(facts == nil)
    }

    // MARK: - looksLikeNutritionLabel

    @Test("looksLikeNutritionLabel mirrors signal detection")
    func looksLikeDetects() {
        #expect(NutritionLabelParser.looksLikeNutritionLabel(in: ["Nutrition Facts"]))
        #expect(NutritionLabelParser.looksLikeNutritionLabel(in: ["Total Fat 1g", "Sodium 10mg"]))
        #expect(!NutritionLabelParser.looksLikeNutritionLabel(in: ["Rich in calcium"]))
        #expect(!NutritionLabelParser.looksLikeNutritionLabel(in: []))
    }

    // MARK: - Flat line extraction

    @Test("Extracts all common nutrients from a well-formed panel")
    func flatLinesExtractAll() throws {
        let lines = [
            "Nutrition Facts",
            "Serving size 1 cup (240ml)",
            // Parser expects the "N servings per container" order used
            // by most US nutrition panels; "Servings per container: N"
            // isn't captured today.
            "4 servings per container",
            "Calories 230",
            "Total Fat 8g",
            "Saturated Fat 1g",
            "Trans Fat 0g",
            "Cholesterol 5mg",
            "Sodium 160mg",
            "Total Carbohydrate 37g",
            "Dietary Fiber 4g",
            "Total Sugars 12g",
            "Includes 10g Added Sugars",
            "Protein 3g"
        ]
        let facts = try #require(NutritionLabelParser.parse(from: lines))
        #expect(facts.calories == 230)
        #expect(facts.totalFatGrams == 8)
        #expect(facts.saturatedFatGrams == 1)
        #expect(facts.transFatGrams == 0)
        #expect(facts.cholesterolMg == 5)
        #expect(facts.sodiumMg == 160)
        #expect(facts.totalCarbohydrateGrams == 37)
        #expect(facts.dietaryFiberGrams == 4)
        #expect(facts.totalSugarsGrams == 12)
        #expect(facts.addedSugarsGrams == 10)
        #expect(facts.proteinGrams == 3)
        #expect(facts.servingSize?.contains("1 cup") == true)
        #expect(facts.servingsPerContainer == "4")
    }

    @Test("Label on one line, value on the next — fallback stitch")
    func labelAndValueOnSeparateLines() throws {
        let lines = [
            "Nutrition",
            "Calories",
            "150",
            "Total Fat",
            "6g",
            "Protein",
            "9g"
        ]
        let facts = try #require(NutritionLabelParser.parse(from: lines))
        #expect(facts.calories == 150)
        #expect(facts.totalFatGrams == 6)
        #expect(facts.proteinGrams == 9)
    }

    @Test("'Calories from fat' should not be misread as 'Calories'")
    func caloriesFromFatIgnored() throws {
        let lines = [
            "Nutrition Facts",
            "Calories from Fat 90",
            "Total Fat 10g",
            "Sodium 50mg",
            "Calories 220"
        ]
        let facts = try #require(NutritionLabelParser.parse(from: lines))
        #expect(facts.calories == 220)
    }

    @Test("Added-sugars 'Includes Xg' form")
    func addedSugarsIncludesForm() throws {
        let lines = [
            "Nutrition Facts",
            "Total Sugars 20g",
            "Includes 15g Added Sugars"
        ]
        let facts = try #require(NutritionLabelParser.parse(from: lines))
        #expect(facts.totalSugarsGrams == 20)
        #expect(facts.addedSugarsGrams == 15)
    }

    // MARK: - OCR normalization

    @Test("Capital O read as zero next to a unit")
    func normalizeO() throws {
        let facts = try #require(NutritionLabelParser.parse(from: [
            "Nutrition Facts", "Total Fat Og", "Sodium Omg"
        ]))
        #expect(facts.totalFatGrams == 0)
        #expect(facts.sodiumMg == 0)
    }

    @Test("Lowercase l and uppercase I read as 1 next to a unit")
    func normalizeOneLookalikes() throws {
        let fFromL = try #require(NutritionLabelParser.parse(from: [
            "Nutrition Facts", "Total Fat lg", "Sodium 100mg"
        ]))
        #expect(fFromL.totalFatGrams == 1)

        let fFromI = try #require(NutritionLabelParser.parse(from: [
            "Nutrition Facts", "Total Fat Ig", "Sodium 100mg"
        ]))
        #expect(fFromI.totalFatGrams == 1)
    }

    @Test("'mq' corrected to 'mg'")
    func normalizeMq() throws {
        let facts = try #require(NutritionLabelParser.parse(from: [
            "Nutrition Facts", "Sodium 140mq", "Total Fat 1g"
        ]))
        #expect(facts.sodiumMg == 140)
    }

    @Test("European decimal comma in nutrient values")
    func normalizeEuropeanComma() throws {
        let facts = try #require(NutritionLabelParser.parse(from: [
            "Nutrition Facts", "Total Fat 2,5 g", "Sodium 100mg"
        ]))
        #expect(facts.totalFatGrams == 2.5)
    }

    // MARK: - Spatial row extraction

    @Test("Spatial rows pair label and value cleanly")
    func spatialRowsHappyPath() throws {
        let rows = [
            Row(label: "Nutrition Facts", value: ""),
            Row(label: "Calories",        value: "190"),
            Row(label: "Total Fat",       value: "7g"),
            Row(label: "Saturated Fat",   value: "2g"),
            Row(label: "Sodium",          value: "250mg"),
            Row(label: "Total Carbohydrate", value: "25g"),
            Row(label: "Dietary Fiber",   value: "3g"),
            Row(label: "Total Sugars",    value: "11g"),
            Row(label: "Added Sugars",    value: "8g"),
            Row(label: "Protein",         value: "5g")
        ]
        let facts = try #require(NutritionLabelParser.parse(fromRows: rows))
        #expect(facts.calories == 190)
        #expect(facts.totalFatGrams == 7)
        #expect(facts.saturatedFatGrams == 2)
        #expect(facts.sodiumMg == 250)
        #expect(facts.totalCarbohydrateGrams == 25)
        #expect(facts.dietaryFiberGrams == 3)
        #expect(facts.totalSugarsGrams == 11)
        #expect(facts.addedSugarsGrams == 8)
        #expect(facts.proteinGrams == 5)
    }

    @Test("Bare number in value column picks up the unit from the label context")
    func spatialBareNumberInValue() throws {
        let rows = [
            Row(label: "Nutrition Facts", value: ""),
            Row(label: "Calories",      value: "110"),
            Row(label: "Total Fat",     value: "4"),   // no 'g'
            Row(label: "Sodium",        value: "90"),  // no 'mg'
            Row(label: "Protein",       value: "6")    // no 'g'
        ]
        let facts = try #require(NutritionLabelParser.parse(fromRows: rows))
        #expect(facts.totalFatGrams == 4)
        #expect(facts.sodiumMg == 90)
        #expect(facts.proteinGrams == 6)
    }

    @Test("Serving size captured from either column")
    func spatialServingSize() throws {
        let rows = [
            Row(label: "Nutrition Facts", value: ""),
            Row(label: "Serving size",    value: "2 tbsp (30g)"),
            Row(label: "Calories",        value: "80"),
            Row(label: "Sodium",          value: "30mg")
        ]
        let facts = try #require(NutritionLabelParser.parse(fromRows: rows))
        #expect(facts.servingSize == "2 tbsp (30g)")
    }

    @Test("Spatial fills missing rows via the line-by-line safety net")
    func spatialFallbackFillsGaps() throws {
        // Protein row is "unpaired" — label is combined with value in the
        // label column. Spatial extraction misses it, but the line-by-line
        // pass over the flattened text should still find it.
        let rows = [
            Row(label: "Nutrition Facts", value: ""),
            Row(label: "Calories",        value: "120"),
            Row(label: "Protein 8g",      value: "")
        ]
        let facts = try #require(NutritionLabelParser.parse(fromRows: rows))
        #expect(facts.calories == 120)
        #expect(facts.proteinGrams == 8)
    }

    // MARK: - Panel-term suppression

    @Test("Known panel terms are flagged")
    func panelTermsFlagged() {
        for term in [
            "Nutrition Facts", "Serving Size", "Calories",
            "total fat", "Saturated Fat", "Cholesterol",
            "Sodium", "Dietary Fiber", "Added Sugars",
            "Protein", "Vitamin D", "Daily Value", "DV"
        ] {
            #expect(NutritionLabelParser.isNutritionPanelTerm(term),
                    "Expected '\(term)' to be a panel term")
        }
    }

    @Test("Prefixed/suffixed rows still flagged (OCR joined label+value)")
    func panelTermsWithValueAttached() {
        #expect(NutritionLabelParser.isNutritionPanelTerm("Total Fat 0g"))
        #expect(NutritionLabelParser.isNutritionPanelTerm("Sodium 140mg"))
    }

    @Test("Bare measurement tokens flagged")
    func panelMeasurementTokens() {
        #expect(NutritionLabelParser.isNutritionPanelTerm("12g"))
        #expect(NutritionLabelParser.isNutritionPanelTerm("140mg"))
        #expect(NutritionLabelParser.isNutritionPanelTerm("0.5g"))
        #expect(NutritionLabelParser.isNutritionPanelTerm("2 %"))
    }

    @Test("Product-name-like phrases are NOT suppressed")
    func productNamesNotSuppressed() {
        // These contain panel vocabulary as part of a real product name;
        // whole-word matching should let them through.
        #expect(!NutritionLabelParser.isNutritionPanelTerm("Protein Bar"))
        #expect(!NutritionLabelParser.isNutritionPanelTerm("Whole Milk"))
        #expect(!NutritionLabelParser.isNutritionPanelTerm("Vitamin Water"))
    }

    @Test("Empty / whitespace input is not flagged")
    func panelEmpty() {
        #expect(!NutritionLabelParser.isNutritionPanelTerm(""))
        #expect(!NutritionLabelParser.isNutritionPanelTerm("   "))
    }
}
