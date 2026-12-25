//
//  DuplicateDetectorTests.swift
//  InventoryTests
//
//  Covers the scoring function that gates the Quick Add duplicate
//  warning: decisive signals (barcode / QR / name), cross-field
//  matches, name similarity tiers, supporting-signal gating, and the
//  reporting threshold.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("DuplicateDetector")
@MainActor
struct DuplicateDetectorTests {

    // MARK: - Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try TestUtilities.makeContainer()
        return ModelContext(container)
    }

    private func insert(_ item: Item, in context: ModelContext) -> Item {
        context.insert(item)
        return item
    }

    // MARK: - Decisive signals

    @Test("Exact barcode match → very high confidence")
    func exactBarcode() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Whole Milk", barcode: "012345"), in: ctx)
        let candidate = DuplicateCandidate(name: "", barcode: "012345")

        let matches = DuplicateDetector.findDuplicates(of: candidate, in: [existing])
        let match = try #require(matches.first)
        #expect(match.confidence == .veryHigh)
        #expect(match.reasons.contains("Same barcode"))
    }

    @Test("Exact QR match → very high confidence")
    func exactQR() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Beans", qrCode: "QR-ABC"), in: ctx)
        let candidate = DuplicateCandidate(name: "", qrCode: "QR-ABC")

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence == .veryHigh)
        #expect(match.reasons.contains("Same QR code"))
    }

    @Test("Candidate barcode matching existing QR is still a strong signal")
    func crossFieldBarcodeToQR() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "X", qrCode: "SHARED-123"), in: ctx)
        let candidate = DuplicateCandidate(name: "", barcode: "SHARED-123")

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence >= .high)
        #expect(match.reasons.contains("Barcode matches existing QR code"))
    }

    @Test("Candidate QR matching existing barcode is still a strong signal")
    func crossFieldQRToBarcode() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "X", barcode: "SHARED-123"), in: ctx)
        let candidate = DuplicateCandidate(name: "", qrCode: "SHARED-123")

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence >= .high)
        #expect(match.reasons.contains("QR code matches existing barcode"))
    }

    // MARK: - Name similarity tiers

    @Test("Identical name (case / whitespace tolerant) scores at least 'high'")
    func identicalName() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Peanut Butter"), in: ctx)
        let candidate = DuplicateCandidate(name: "  peanut butter  ")

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence >= .high)
        #expect(match.reasons.contains("Identical name"))
    }

    @Test("Substring name match scores 'medium'")
    func substringName() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Peanut Butter Jar"), in: ctx)
        let candidate = DuplicateCandidate(name: "Peanut Butter")

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence == .medium)
        #expect(match.reasons.contains(where: { $0.hasPrefix("Similar name") }))
    }

    @Test("Short Levenshtein distance (≤ 2) scores 'medium'")
    func nearNameMatch() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Ketchup"), in: ctx)
        let candidate = DuplicateCandidate(name: "Ketchap") // 1 substitution

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.confidence == .medium)
        #expect(match.reasons.contains(where: { $0.hasPrefix("Name differs by 1") }))
    }

    @Test("Unrelated names below the reporting threshold are dropped")
    func unrelatedNamesDropped() throws {
        let ctx = try makeContext()
        let existing = insert(Item(name: "Hammer"), in: ctx)
        let candidate = DuplicateCandidate(name: "Banana")

        let matches = DuplicateDetector.findDuplicates(of: candidate, in: [existing])
        #expect(matches.isEmpty)
    }

    // MARK: - Supporting-signal gating

    @Test("Price and weight do not promote a match that has no name signal")
    func supportingSignalsRequireNameMatch() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Hammer")
        existing.price = 9.99
        existing.weight = "1 lb"
        _ = insert(existing, in: ctx)

        let candidate = DuplicateCandidate(name: "Banana", price: 9.99, weight: "1 lb")
        let matches = DuplicateDetector.findDuplicates(of: candidate, in: [existing])
        #expect(matches.isEmpty)
    }

    @Test("Matching price corroborates a name match and is reported")
    func priceBoostsNameMatch() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Jam")
        existing.price = 4.49
        _ = insert(existing, in: ctx)

        let candidate = DuplicateCandidate(name: "Jam", price: 4.49)
        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.reasons.contains("Same price"))
    }

    @Test("Matching weight (case-insensitive) corroborates a name match")
    func weightBoostsNameMatch() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Flour")
        existing.weight = "5 LB"
        _ = insert(existing, in: ctx)

        let candidate = DuplicateCandidate(name: "Flour", weight: "5 lb")
        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.reasons.contains("Same weight"))
    }

    @Test("Shared tags corroborate a name match (singular/plural reason text)")
    func sharedTagsBoostNameMatch() throws {
        let ctx = try makeContext()
        let tagA = Tag(name: "Pantry", color: "#000000")
        let tagB = Tag(name: "Snack", color: "#111111")
        ctx.insert(tagA)
        ctx.insert(tagB)

        let existing = Item(name: "Chips")
        existing.tags = [tagA, tagB]
        _ = insert(existing, in: ctx)

        let candidate = DuplicateCandidate(
            name: "Chips",
            tagIDs: [tagA.persistentModelID, tagB.persistentModelID]
        )

        let match = try #require(DuplicateDetector.findDuplicates(of: candidate, in: [existing]).first)
        #expect(match.reasons.contains("2 shared tags"))
    }

    // MARK: - Ordering and threshold

    @Test("Results are sorted by descending score")
    func resultsSortedDescending() throws {
        let ctx = try makeContext()

        // Strong match: exact barcode.
        let strong = insert(Item(name: "Zeta", barcode: "999"), in: ctx)
        // Medium match: substring name.
        let medium = insert(Item(name: "Alpha Protein Bar"), in: ctx)

        let candidate = DuplicateCandidate(name: "Alpha Protein Bar", barcode: "999")
        let matches = DuplicateDetector.findDuplicates(of: candidate, in: [medium, strong])

        #expect(matches.count == 2)
        #expect(matches.first?.item.persistentModelID == strong.persistentModelID)
        #expect(matches.first!.score >= matches.last!.score)
    }

    @Test("Blank candidate returns no matches")
    func emptyCandidate() throws {
        let ctx = try makeContext()
        let a = insert(Item(name: "Apple", barcode: "A"), in: ctx)
        let b = insert(Item(name: "Banana"), in: ctx)

        let matches = DuplicateDetector.findDuplicates(of: DuplicateCandidate(), in: [a, b])
        #expect(matches.isEmpty)
    }

    @Test("Empty item list returns no matches")
    func emptyItems() {
        let matches = DuplicateDetector.findDuplicates(
            of: DuplicateCandidate(name: "Anything", barcode: "X"),
            in: []
        )
        #expect(matches.isEmpty)
    }
}
