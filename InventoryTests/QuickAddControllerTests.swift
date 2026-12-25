//
//  QuickAddControllerTests.swift
//  InventoryTests
//
//  Drives the Quick Add state machine directly, no SwiftUI runtime
//  needed. Covers name derivation from scanned codes, scan-routing
//  decisions, the Save-button gate, duplicate-check dispatch, and the
//  three save paths (new item / merge / instance-of-existing).
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("QuickAddController")
@MainActor
struct QuickAddControllerTests {

    // MARK: - Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try TestUtilities.makeContainer()
        return ModelContext(container)
    }

    // MARK: - Name derivation (pure)

    @Test("Barcode URL → 'Scanned Item'")
    func nameFromBarcodeURL() {
        let c = QuickAddController()
        #expect(c.nameFromBarcode("https://example.com/x") == "Scanned Item")
        #expect(c.nameFromBarcode("www.example.com") == "Scanned Item")
    }

    @Test("Barcode short readable text → capitalized trimmed text")
    func nameFromBarcodeReadable() {
        let c = QuickAddController()
        #expect(c.nameFromBarcode("  peanut butter  ") == "Peanut Butter")
    }

    @Test("Numeric-only barcode → 'Item' + last six digits")
    func nameFromBarcodeNumeric() {
        let c = QuickAddController()
        #expect(c.nameFromBarcode("012345678905") == "Item 678905")
        #expect(c.nameFromBarcode("12345678") == "Item 345678")
    }

    @Test("QR URL → capitalized domain")
    func nameFromQRURL() {
        let c = QuickAddController()
        #expect(c.nameFromQRCode("https://www.example.com/path") == "Example")
        #expect(c.nameFromQRCode("http://acme.co.uk") == "Acme")
    }

    @Test("QR readable text → capitalized")
    func nameFromQRReadable() {
        let c = QuickAddController()
        #expect(c.nameFromQRCode("my item notes") == "My Item Notes")
    }

    @Test("QR with gibberish → 'Scanned Item'")
    func nameFromQRGibberish() {
        let c = QuickAddController()
        #expect(c.nameFromQRCode("x7f;;;!!!") == "Scanned Item")
    }

    @Test("UPC extraction accepts 8/12/13/14 digits, rejects others")
    func upcExtraction() {
        let c = QuickAddController()
        #expect(c.upcFromBarcode("12345678") == "12345678")
        #expect(c.upcFromBarcode("012345678905") == "012345678905")
        #expect(c.upcFromBarcode("0123456789012") == "0123456789012")
        #expect(c.upcFromBarcode("01234567890123") == "01234567890123")

        #expect(c.upcFromBarcode("1234") == nil)                  // too short
        #expect(c.upcFromBarcode("12345") == nil)                 // odd length
        #expect(c.upcFromBarcode("ABC12345678") == nil)           // non-numeric
        #expect(c.upcFromBarcode("https://example") == nil)       // URL
    }

    @Test("Suggestion cleaning collapses separators and capitalizes")
    func cleanSuggestion() {
        let c = QuickAddController()
        #expect(c.cleanSuggestion("  food_item-name ") == "Food Item Name")
    }

    // MARK: - Scan handling

    @Test("Unknown barcode advances to .review and reports .newCode")
    func barcodeUnknownAdvancesToReview() throws {
        let ctx = try makeContext()
        _ = ctx // silence unused
        let c = QuickAddController()

        let outcome = c.handleScannedBarcode("012345678905", existingItems: [])

        #expect(c.currentStep == .review)
        #expect(c.barcode == "012345678905")
        #expect(c.enteredViaBarcodeScan)
        #expect(c.itemName == "Item 678905")
        #expect(outcome == .newCode(upc: "012345678905"))
    }

    @Test("Known barcode advances to .duplicateCheck with a confident match")
    func barcodeKnownAdvancesToDuplicateCheck() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Peanuts", barcode: "999")
        ctx.insert(existing)
        let c = QuickAddController()

        let outcome = c.handleScannedBarcode("999", existingItems: [existing])

        #expect(c.currentStep == .duplicateCheck)
        #expect(outcome == .matchedExisting)
        #expect(c.potentialDuplicates.count == 1)
        #expect(c.potentialDuplicates.first?.item.persistentModelID == existing.persistentModelID)
        #expect(c.potentialDuplicates.first?.confidence == .veryHigh)
    }

    @Test("Scanned QR routes through handleScannedQRCode, lands on review")
    func qrHandling() {
        let c = QuickAddController()
        c.handleScannedQRCode("https://www.example.com/x")

        #expect(c.currentStep == .review)
        #expect(c.scannedQRCodeValue == "https://www.example.com/x")
        #expect(c.enteredViaBarcodeScan)
        #expect(c.itemName == "Example")
    }

    @Test("Scanned container resolves to a known bin")
    func containerScanKnownBin() throws {
        let ctx = try makeContext()
        let bin = Bin(name: "Shelf A", identifier: "BIN-A")
        ctx.insert(bin)
        let c = QuickAddController()

        c.handleScannedContainer("BIN-A", existingItems: [], availableBins: [bin])

        #expect(c.selectedBin?.persistentModelID == bin.persistentModelID)
        #expect(c.containerScanMessage == nil)
    }

    @Test("Scanned container that's an item surfaces a warning")
    func containerScanItemCode() throws {
        let ctx = try makeContext()
        let item = Item(name: "Peanuts", barcode: "999")
        ctx.insert(item)
        let c = QuickAddController()

        c.handleScannedContainer("999", existingItems: [item], availableBins: [])

        #expect(c.selectedBin == nil)
        #expect(c.containerScanMessage?.contains("item") == true)
    }

    @Test("Scanned container not found surfaces fallback message")
    func containerScanNotFound() {
        let c = QuickAddController()
        c.handleScannedContainer("UNKNOWN", existingItems: [], availableBins: [])

        #expect(c.selectedBin == nil)
        #expect(c.containerScanMessage?.contains("No container") == true)
    }

    // MARK: - Save gating

    @Test("Save is disabled when the name is empty and no nutrition was detected")
    func saveDisabledEmptyName() {
        let c = QuickAddController()
        #expect(c.saveDisabled)
    }

    @Test("Save enabled when a name is present")
    func saveEnabledWithName() {
        let c = QuickAddController()
        c.itemName = "Milk"
        #expect(!c.saveDisabled)
    }

    @Test("Save enabled on a nutrition-only photo (fallback name later)")
    func saveEnabledWithNutritionOnly() {
        let c = QuickAddController()
        c.detectedNutritionFacts = NutritionFacts()
        #expect(!c.saveDisabled)
    }

    @Test("Instance path needs a chosen parent")
    func saveDisabledInstancePath() {
        let c = QuickAddController()
        c.qrTarget = .existingInstance
        c.scannedQRCodeValue = "QR-1"
        c.itemName = "Name doesn't matter here"
        #expect(c.saveDisabled)
    }

    @Test("Instance path with chosen parent is enabled")
    func saveEnabledInstancePath() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Parent")
        ctx.insert(existing)

        let c = QuickAddController()
        c.qrTarget = .existingInstance
        c.scannedQRCodeValue = "QR-1"
        c.chosenExistingItem = existing
        #expect(!c.saveDisabled)
    }

    // MARK: - Save paths

    @Test("saveAsNewItem commits a single row with the generated barcode")
    func saveAsNewItemBasic() throws {
        let ctx = try makeContext()
        let stub = MockBarcodeGenerator()
        stub.stubbedBarcode = "ONE"

        let c = QuickAddController()
        c.itemName = "Olive Oil"
        c.quantity = 1

        var dismissed = false
        c.saveAsNewItem(modelContext: ctx, barcodeGenerator: stub) { dismissed = true }

        let items = try ctx.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        let saved = try #require(items.first)
        #expect(saved.name == "Olive Oil")
        #expect(saved.barcode == "ITMONE")
        #expect(saved.qrCode == "ITMONE")
        #expect(saved.totalQuantity == 1)
        #expect(stub.generateCallCount == 1)
        #expect(stub.lastPrefix == "ITM")
        #expect(dismissed)
    }

    @Test("saveAsNewItem with nutrition creates a FoodItem")
    func saveAsNewItemFood() throws {
        let ctx = try makeContext()
        let c = QuickAddController()
        c.itemName = "Granola"
        c.detectedNutritionFacts = NutritionFacts()

        c.saveAsNewItem(modelContext: ctx, barcodeGenerator: MockBarcodeGenerator()) { }

        let items = try ctx.fetch(FetchDescriptor<Item>())
        #expect(items.first is FoodItem)
    }

    @Test("Nutrition-only photo with no name saves as 'Food Item'")
    func saveAsNewItemNutritionFallbackName() throws {
        let ctx = try makeContext()
        let c = QuickAddController()
        c.detectedNutritionFacts = NutritionFacts()

        c.saveAsNewItem(modelContext: ctx, barcodeGenerator: MockBarcodeGenerator()) { }

        let items = try ctx.fetch(FetchDescriptor<Item>())
        #expect(items.first?.name == "Food Item")
    }

    @Test("Scanned QR code becomes the saved item's qrCode")
    func saveAsNewItemKeepsQR() throws {
        let ctx = try makeContext()
        let c = QuickAddController()
        c.itemName = "Labeled Thing"
        c.scannedQRCodeValue = "QR-AAA"

        c.saveAsNewItem(modelContext: ctx, barcodeGenerator: MockBarcodeGenerator()) { }

        let items = try ctx.fetch(FetchDescriptor<Item>())
        #expect(items.first?.qrCode == "QR-AAA")
    }

    @Test("saveAsNewItem distributes quantity into bin + unallocated")
    func saveAsNewItemBinSplit() throws {
        let ctx = try makeContext()
        let bin = Bin(name: "Pantry", identifier: "BIN-P")
        ctx.insert(bin)

        let c = QuickAddController()
        c.itemName = "Rice"
        c.quantity = 5
        c.selectedBin = bin
        c.binQuantity = 3

        c.saveAsNewItem(modelContext: ctx, barcodeGenerator: MockBarcodeGenerator()) { }

        let items = try ctx.fetch(FetchDescriptor<Item>())
        let saved = try #require(items.first)
        #expect(saved.totalQuantity == 5)
        #expect(saved.quantityInBins == 3)
        #expect(saved.unallocatedInstanceCount == 2)
    }

    @Test("mergeWithExistingItem bumps quantity and preserves notes")
    func mergeWithExistingItem() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Peanuts", barcode: "999")
        existing.notes = "Existing note"
        ctx.insert(existing)

        let c = QuickAddController()
        c.notes = "Draft note"
        c.quantity = 2

        var dismissed = false
        c.mergeWithExistingItem(existing, modelContext: ctx) { dismissed = true }

        #expect(existing.totalQuantity == 2)
        #expect(existing.notes == "Existing note\nDraft note")
        #expect(dismissed)
    }

    @Test("saveAsInstanceOfExisting creates one labeled unit under the chosen SKU")
    func saveAsInstanceOfExisting() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Parent SKU")
        ctx.insert(existing)

        let c = QuickAddController()
        let bin = Bin(name: "Shelf", identifier: "BIN-S")
        ctx.insert(bin)
        c.selectedBin = bin

        c.saveAsInstanceOfExisting(existing, code: "QR-LABEL", modelContext: ctx) { }

        #expect(existing.totalQuantity == 1)
        let inst = try #require(existing.instances.first)
        #expect(inst.qrCode == "QR-LABEL")
        #expect(inst.bin?.persistentModelID == bin.persistentModelID)
    }

    // MARK: - Duplicate dispatch

    @Test("checkForDuplicates saves immediately when no match clears the threshold")
    func duplicatesEmptySavesDirectly() throws {
        let ctx = try makeContext()
        let c = QuickAddController()
        c.itemName = "Unique Name"

        c.checkForDuplicates(
            existingItems: [],
            modelContext: ctx,
            barcodeGenerator: MockBarcodeGenerator()
        ) { }

        // Jumped to save, not the duplicate-check screen.
        #expect(c.currentStep != .duplicateCheck)
        #expect(try ctx.fetch(FetchDescriptor<Item>()).count == 1)
    }

    @Test("checkForDuplicates stops at the duplicate screen when a match exists")
    func duplicatesPresentPauses() throws {
        let ctx = try makeContext()
        let existing = Item(name: "Peanut Butter")
        ctx.insert(existing)

        let c = QuickAddController()
        c.itemName = "Peanut Butter"

        c.checkForDuplicates(
            existingItems: [existing],
            modelContext: ctx,
            barcodeGenerator: MockBarcodeGenerator()
        ) { }

        #expect(c.currentStep == .duplicateCheck)
        #expect(!c.potentialDuplicates.isEmpty)
    }

    // MARK: - Reset

    @Test("resetForRetake clears draft fields but keeps controller alive")
    func resetDraft() {
        let c = QuickAddController()
        c.itemName = "X"
        c.barcode = "123"
        c.scannedQRCodeValue = "QR"
        c.enteredViaBarcodeScan = true
        c.detectedPrice = 4.99

        c.resetForRetake()

        #expect(c.itemName.isEmpty)
        #expect(c.barcode.isEmpty)
        #expect(c.scannedQRCodeValue.isEmpty)
        #expect(!c.enteredViaBarcodeScan)
        #expect(c.detectedPrice == nil)
        #expect(c.currentStep == .capture)
    }
}
