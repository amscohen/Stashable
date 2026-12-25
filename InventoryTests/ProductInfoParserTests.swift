//
//  ProductInfoParserTests.swift
//  InventoryTests
//
//  Exercises the regex-driven price and weight extraction used by the
//  Quick Add analysis step.
//

import Testing
import Foundation
@testable import Stashable

@Suite("ProductInfoParser")
struct ProductInfoParserTests {

    // MARK: - Price

    @Test("Dollar-sign prefix")
    func priceDollar() {
        let info = ProductInfoParser.parse(from: ["Total $12.99"])
        #expect(info.price == 12.99)
    }

    @Test("Pound, euro, yen, won prefixes")
    func priceOtherCurrencies() {
        #expect(ProductInfoParser.parse(from: ["£4.50"]).price == 4.50)
        #expect(ProductInfoParser.parse(from: ["€9,99"]).price == 9.99)
        #expect(ProductInfoParser.parse(from: ["¥1200"]).price == 1200)
        #expect(ProductInfoParser.parse(from: ["₩10000"]).price == 10000)
    }

    @Test("ISO currency suffix (USD/CAD/EUR/GBP)")
    func priceISO() {
        #expect(ProductInfoParser.parse(from: ["12.99 USD"]).price == 12.99)
        #expect(ProductInfoParser.parse(from: ["5.00 CAD"]).price == 5.00)
        #expect(ProductInfoParser.parse(from: ["2.50 EUR"]).price == 2.50)
        #expect(ProductInfoParser.parse(from: ["1.75 GBP"]).price == 1.75)
    }

    @Test("Explicit 'price:' prefix")
    func priceExplicitKeyword() {
        #expect(ProductInfoParser.parse(from: ["Price: 7.49"]).price == 7.49)
        #expect(ProductInfoParser.parse(from: ["price $3.25"]).price == 3.25)
    }

    @Test("European decimal comma in prefixed price")
    func priceEuropeanComma() {
        #expect(ProductInfoParser.parse(from: ["$12,99"]).price == 12.99)
    }

    @Test("No price signal → nil")
    func priceAbsent() {
        let info = ProductInfoParser.parse(from: ["Just a product name", "No money here"])
        #expect(info.price == nil)
    }

    @Test("First price wins when multiple lines carry one")
    func priceFirstWins() {
        let info = ProductInfoParser.parse(from: ["$2.00", "$99.00"])
        #expect(info.price == 2.00)
    }

    // MARK: - Weight

    @Test("Common weight/volume units")
    func weightCommonUnits() {
        #expect(ProductInfoParser.parse(from: ["Net Wt 5 oz"]).weight == "5 oz")
        #expect(ProductInfoParser.parse(from: ["1.5 lbs"]).weight == "1.5 lbs")
        // When there's no space between number and unit the parser
        // preserves the input verbatim (unit case included); only
        // space-separated weights get normalized to lowercase.
        #expect(ProductInfoParser.parse(from: ["500g"]).weight == "500g")
        #expect(ProductInfoParser.parse(from: ["250 ml"]).weight == "250 ml")
        #expect(ProductInfoParser.parse(from: ["1.2kg"]).weight == "1.2kg")
    }

    @Test("Fluid ounces with internal whitespace")
    func weightFluidOunces() {
        let info = ProductInfoParser.parse(from: ["Contents: 16 fl oz"])
        #expect(info.weight == "16 fl oz")
    }

    @Test("Spelled-out units")
    func weightSpelledOut() {
        #expect(ProductInfoParser.parse(from: ["2 pounds"]).weight == "2 pounds")
        #expect(ProductInfoParser.parse(from: ["100 grams"]).weight == "100 grams")
    }

    @Test("Case insensitive")
    func weightCaseInsensitive() {
        // The unit is normalized to lowercase in the output.
        #expect(ProductInfoParser.parse(from: ["5 OZ"]).weight == "5 oz")
    }

    @Test("No weight signal → nil")
    func weightAbsent() {
        let info = ProductInfoParser.parse(from: ["Generic product label"])
        #expect(info.weight == nil)
    }

    @Test("First weight wins when multiple lines carry one")
    func weightFirstWins() {
        let info = ProductInfoParser.parse(from: ["200 g", "500 g"])
        #expect(info.weight == "200 g")
    }

    // MARK: - Combined

    @Test("Price and weight on separate lines both extracted")
    func combinedSeparateLines() {
        let info = ProductInfoParser.parse(from: ["Net Wt 12 oz", "$4.99"])
        #expect(info.price == 4.99)
        #expect(info.weight == "12 oz")
    }

    @Test("Empty input → both nil")
    func emptyInput() {
        let info = ProductInfoParser.parse(from: [])
        #expect(info.price == nil)
        #expect(info.weight == nil)
    }
}
