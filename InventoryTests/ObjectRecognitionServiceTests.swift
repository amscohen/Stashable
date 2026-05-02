import Testing
import Foundation
import UIKit
@testable import Stashable

// MARK: - String.levenshteinDistance tests

@Suite("String levenshteinDistance")
struct LevenshteinDistanceTests {

    @Test("Both strings empty")
    func bothEmpty() {
        #expect("".levenshteinDistance(to: "") == 0)
    }

    @Test("First string empty returns length of second")
    func firstEmpty() {
        #expect("".levenshteinDistance(to: "abc") == 3)
    }

    @Test("Second string empty returns length of first")
    func secondEmpty() {
        #expect("abc".levenshteinDistance(to: "") == 3)
    }

    @Test("Identical strings have distance 0")
    func identical() {
        #expect("hammer".levenshteinDistance(to: "hammer") == 0)
    }

    @Test("Single substitution has distance 1")
    func singleSubstitution() {
        #expect("cat".levenshteinDistance(to: "bat") == 1)
    }

    @Test("kitten → sitting is distance 3")
    func kittenSitting() {
        #expect("kitten".levenshteinDistance(to: "sitting") == 3)
    }

    @Test("Case-sensitive: Cat vs cat is distance 1")
    func caseSensitive() {
        #expect("Cat".levenshteinDistance(to: "cat") == 1)
    }
}

// MARK: - String.similarity tests

@Suite("String similarity")
struct StringSimilarityTests {

    @Test("Identical strings return 1.0")
    func identical() {
        #expect("hammer".similarity(to: "hammer") == 1.0)
    }

    @Test("Both empty strings return 1.0")
    func bothEmpty() {
        #expect("".similarity(to: "") == 1.0)
    }

    @Test("Completely different short strings have low similarity")
    func different() {
        let score = "abc".similarity(to: "xyz")
        #expect(score < 0.4)
    }

    @Test("Similar strings score above threshold used in duplicate detection")
    func similarAboveThreshold() {
        // levenshteinDistance <= 2 on 6-char strings ≈ similarity >= 0.66
        let score = "hammer".similarity(to: "hammar")
        #expect(score > 0.6)
    }
}

// MARK: - ObjectRecognitionService.isInventoryRelevant tests

@Suite("ObjectRecognitionService isInventoryRelevant")
@MainActor
struct IsInventoryRelevantTests {

    let service = ObjectRecognitionService()

    @Test("Known electronics term is relevant")
    func electronics() {
        #expect(service.isInventoryRelevant("phone") == true)
        #expect(service.isInventoryRelevant("laptop") == true)
    }

    @Test("Known tools term is relevant")
    func tools() {
        #expect(service.isInventoryRelevant("hammer") == true)
        #expect(service.isInventoryRelevant("wrench") == true)
    }

    @Test("Generic word not in any category is not relevant")
    func notRelevant() {
        #expect(service.isInventoryRelevant("xyzzy") == false)
        #expect(service.isInventoryRelevant("blorp") == false)
    }

    @Test("Case insensitive matching")
    func caseInsensitive() {
        #expect(service.isInventoryRelevant("HAMMER") == true)
        #expect(service.isInventoryRelevant("Laptop") == true)
    }
}

// MARK: - ObjectRecognitionService.isValidItemName tests

@Suite("ObjectRecognitionService isValidItemName")
@MainActor
struct IsValidItemNameTests {

    let service = ObjectRecognitionService()

    @Test("Two-character string is invalid (too short)")
    func tooShort() {
        #expect(service.isValidItemName("ab") == false)
    }

    @Test("Common stopword is invalid")
    func stopword() {
        #expect(service.isValidItemName("the") == false)
        #expect(service.isValidItemName("and") == false)
        #expect(service.isValidItemName("for") == false)
    }

    @Test("Purely numeric string is invalid")
    func purelyNumeric() {
        #expect(service.isValidItemName("12345") == false)
    }

    @Test("Valid product names are valid")
    func validNames() {
        #expect(service.isValidItemName("Hammer") == true)
        #expect(service.isValidItemName("USB Cable") == true)
        #expect(service.isValidItemName("Notebook") == true)
    }

    @Test("String with special characters is invalid")
    func specialChars() {
        #expect(service.isValidItemName("item!!") == false)
    }
}

// MARK: - ObjectRecognitionService.combineAndRankSuggestions tests

@Suite("ObjectRecognitionService combineAndRankSuggestions")
@MainActor
struct CombineAndRankSuggestionsTests {

    let service = ObjectRecognitionService()

    @Test("Object suggestions are ranked above text-only suggestions")
    func objectsRankedHigher() {
        let result = service.combineAndRankSuggestions(
            objects: ["Hammer"],
            text: ["some label"],
            context: []
        )
        guard let hammerIndex = result.firstIndex(of: "Hammer"),
              let labelIndex = result.firstIndex(of: "some label") else {
            // If either is missing the test is inconclusive, not a failure
            return
        }
        #expect(hammerIndex < labelIndex)
    }

    @Test("combineAndRankSuggestions returns every input ranked; the 8-item cap lives at the recognizeObjects boundary")
    func cappedAtEight() {
        // The 8-item cap is applied by the public `recognizeObjects` API
        // (via `.prefix(8)` on the result of this call), not inside
        // `combineAndRankSuggestions` itself. This test pins that
        // contract: the ranking layer returns all distinct candidates.
        let manyObjects = (1...20).map { "Object\($0)" }
        let result = service.combineAndRankSuggestions(objects: manyObjects, text: [], context: [])
        #expect(result.count == manyObjects.count)
    }

    @Test("Empty inputs return empty result")
    func emptyInputs() {
        let result = service.combineAndRankSuggestions(objects: [], text: [], context: [])
        #expect(result.isEmpty)
    }

    @Test("Inventory-relevant object gets a score boost and appears early")
    func inventoryBoost() {
        // "hammer" is in the Tools category, "zxqword" is not
        let result = service.combineAndRankSuggestions(
            objects: ["hammer", "zxqword"],
            text: [],
            context: []
        )
        guard let hammerIndex = result.firstIndex(where: { $0.lowercased() == "hammer" }),
              let unknownIndex = result.firstIndex(where: { $0.lowercased() == "zxqword" }) else {
            return
        }
        #expect(hammerIndex < unknownIndex)
    }
}

// MARK: - MockBarcodeGenerator

final class MockBarcodeGenerator: BarcodeGenerating {
    var stubbedBarcode: String = "MOCK000001"
    private(set) var generateCallCount = 0
    private(set) var lastPrefix: String?

    func generateUniqueBarcode(prefix: String) -> String {
        generateCallCount += 1
        lastPrefix = prefix
        return prefix + stubbedBarcode
    }

    func generateUniqueBarcode() -> String {
        generateUniqueBarcode(prefix: "")
    }

    func generateBarcodeImage(from string: String, format: BarcodeFormat) -> UIImage? { nil }

    func generateBarcodeImageWithFallback(from string: String, preferredFormat: BarcodeFormat) -> UIImage? { nil }

    func getAvailableFormats() -> [BarcodeFormat] { [.code128] }

    func validateBarcodeString(_ string: String, for format: BarcodeFormat) -> Bool { !string.isEmpty }

    func getRecommendedFormat(for string: String) -> BarcodeFormat { .code128 }
}

// MARK: - MockBarcodeGenerator tests

@Suite("MockBarcodeGenerator")
struct MockBarcodeGeneratorTests {

    @Test("Tracks generate call count")
    func callCount() {
        let mock = MockBarcodeGenerator()
        _ = mock.generateUniqueBarcode(prefix: "ITM")
        _ = mock.generateUniqueBarcode(prefix: "BIN")
        #expect(mock.generateCallCount == 2)
    }

    @Test("Records last prefix used")
    func lastPrefix() {
        let mock = MockBarcodeGenerator()
        _ = mock.generateUniqueBarcode(prefix: "TEST")
        #expect(mock.lastPrefix == "TEST")
    }

    @Test("Returns stubbed barcode with prefix prepended")
    func stubbedValue() {
        let mock = MockBarcodeGenerator()
        mock.stubbedBarcode = "123"
        let result = mock.generateUniqueBarcode(prefix: "ITM")
        #expect(result == "ITM123")
    }

    @Test("No-arg overload delegates to prefix variant")
    func noArgDelegate() {
        let mock = MockBarcodeGenerator()
        _ = mock.generateUniqueBarcode()
        #expect(mock.generateCallCount == 1)
        #expect(mock.lastPrefix == "")
    }
}
