//
//  QuickAddController.swift
//  Inventory
//
//  Testable state and decision logic for the Quick Add flow. Owns the
//  @State that threads through the four steps (capture → analyze →
//  review → duplicateCheck) plus the pure-ish helpers that route
//  scanned codes, build a `DuplicateCandidate`, and construct
//  persistable rows. The View keeps presentation-only state (sheet
//  booleans, recognition service, @Query results, @AppStorage) and
//  calls these methods with the pieces it owns.
//
//  Keeping this out of the View means tests can drive the flow
//  without a SwiftUI runtime: construct a controller, call methods
//  with stub inputs, assert the resulting state.
//
//  Save paths — all three insert `ItemInstance` rows via
//  `InventoryMutations.add`, which is the single write entry point
//  for the data model. They differ only in two dimensions:
//
//    - Does the parent `Item` already exist?
//    - Is the first instance pre-labeled with a scanned QR code?
//
//  | method                      | new Item? | pre-labeled instance? |
//  | --------------------------- | --------- | --------------------- |
//  | saveAsNewItem               | yes       | no                    |
//  | mergeWithExistingItem       | no        | no                    |
//  | saveAsInstanceOfExisting    | no        | yes (scanned QR)      |
//
//  "Instance" is not a tier the user opts into — every physical unit
//  is an `ItemInstance`. The user-facing distinction is only whether
//  it has a printed QR label.
//

import Foundation
import SwiftData
import SwiftUI
import UIKit

/// Step in the Quick Add state machine. Declared outside the
/// controller so the view can continue to switch on it in `body`
/// without reaching through the controller.
enum QuickAddStep {
    case capture
    case analyze
    case review
    case duplicateCheck
}

/// What routing the user picked for a scanned QR: record it as a new
/// item, or attach it as a per-unit instance of an existing item.
enum QuickAddQRTarget: String, CaseIterable, Identifiable {
    case newItem = "New Item"
    case existingInstance = "Add to Existing"
    var id: String { rawValue }
}

/// What `handleScannedBarcode` resolved against the current inventory.
/// The View uses this to decide whether to kick off a USDA lookup
/// (only relevant for a brand-new code). Not consumed in tests, but
/// exposed so callers never guess from the resulting `currentStep`.
enum QuickAddScanOutcome: Equatable {
    case matchedExisting
    case newCode(upc: String?)
}

@Observable
@MainActor
final class QuickAddController {

    // MARK: - Flow

    var currentStep: QuickAddStep = .capture

    // MARK: - Draft item fields

    var itemName: String = ""
    var notes: String = ""
    var barcode: String = ""
    var quantity: Int = 1
    var dateAdded: Date = Date()

    var itemPrice: String = ""
    var itemWeight: String = ""

    // MARK: - Captured media

    var imageData: Data?

    // MARK: - Detected / auto-filled

    var detectedNutritionFacts: NutritionFacts?
    var detectedPrice: Double?
    var detectedWeight: String?
    var suggestedTags: [Tag] = []

    // MARK: - Analysis progress

    var isAnalyzing = false
    var analysisComplete = false
    var imageQualityResult: ImageQualityResult?
    var suggestedNames: [String] = []
    var detectedBarcodes: [String] = []

    // MARK: - Scan entry state

    var enteredViaBarcodeScan: Bool = false
    var scannedQRCodeValue: String = ""

    // MARK: - QR routing

    var qrTarget: QuickAddQRTarget = .newItem
    var chosenExistingItem: Item?

    /// Whichever code the user just scanned — the dedicated QR
    /// scanner populates `scannedQRCodeValue`, the general barcode
    /// scanner populates `barcode`. The routing chooser uses this so
    /// it shows up regardless of which entry path the user took.
    var scannedCodeForRouting: String {
        !scannedQRCodeValue.isEmpty ? scannedQRCodeValue : barcode
    }

    // MARK: - Bin assignment

    var selectedBin: Bin?
    var binQuantity: Int = 1
    var containerScanMessage: String?

    // MARK: - Duplicate detection

    var potentialDuplicates: [DuplicateMatch] = []

    // MARK: - USDA (settings come from @AppStorage on the View)

    var usdaStatus: USDAStatus = .idle
    var lastLookedUpUPC: String?
    var usdaCategoryTags: [Tag] = []

    // MARK: - Save gating

    /// Disables the Save button. The "attach to existing item"
    /// branch needs a chosen parent; the "new item" branch needs
    /// either a name or detected nutrition (a nutrition-label-only
    /// photo yields no name suggestions, so we let `saveAsNewItem`
    /// fall back to "Food Item" rather than stranding the user).
    var saveDisabled: Bool {
        if qrTarget == .existingInstance && !scannedCodeForRouting.isEmpty {
            return chosenExistingItem == nil
        }
        return itemName.isEmpty && detectedNutritionFacts == nil
    }

    // MARK: - Name derivation helpers (pure)

    func nameFromBarcode(_ code: String) -> String {
        let lower = code.lowercased()

        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return "Scanned Item"
        }

        if code.count <= 40 {
            let letterCount = code.filter { $0.isLetter || $0.isWhitespace }.count
            if letterCount > 0 && Double(letterCount) / Double(code.count) > 0.7 {
                return code.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            }
        }

        let digits = code.filter { $0.isNumber }
        if !digits.isEmpty && digits.count == code.count {
            return "Item \(digits.suffix(6))"
        }

        return "Scanned Item"
    }

    func nameFromQRCode(_ code: String) -> String {
        let lower = code.lowercased()

        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            if let url = URL(string: code), let host = url.host {
                let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                let domain = cleanHost.components(separatedBy: ".").first ?? cleanHost
                return domain.capitalized
            }
            return "Scanned Item"
        }

        if code.count <= 60 {
            let letterCount = code.filter { $0.isLetter || $0.isWhitespace }.count
            if letterCount > 0 && Double(letterCount) / Double(code.count) > 0.6 {
                return code.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            }
        }

        return "Scanned Item"
    }

    /// Returns `code` only when it looks like a UPC/EAN/GTIN: 8, 12,
    /// 13, or 14 numeric digits. QR text and other formats filter out
    /// so we don't waste an FDC call on them.
    func upcFromBarcode(_ code: String) -> String? {
        let digits = code.filter(\.isNumber)
        guard digits.count == code.count else { return nil }
        switch digits.count {
        case 8, 12, 13, 14: return digits
        default: return nil
        }
    }

    func cleanSuggestion(_ suggestion: String) -> String {
        suggestion
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .capitalized
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    // MARK: - Scan handling

    /// Routes a scanned barcode. Advances to `.duplicateCheck` when
    /// the code resolves to an existing item (or an instance of one);
    /// otherwise advances to `.review`. Returns the resolution so the
    /// caller can decide whether to fire a USDA lookup.
    @discardableResult
    func handleScannedBarcode(_ code: String, existingItems: [Item]) -> QuickAddScanOutcome {
        barcode = code
        enteredViaBarcodeScan = true
        if itemName.isEmpty {
            itemName = nameFromBarcode(code)
        }

        let resolution = BarcodeResolver.resolve(code, items: existingItems, bins: [])
        let matched: Item? = {
            switch resolution {
            case .item(let m): return m
            case .instance(let inst): return inst.item
            case .bin, .notFound: return nil
            }
        }()
        if let match = matched {
            potentialDuplicates = [
                DuplicateMatch(
                    id: match.persistentModelID,
                    item: match,
                    score: 1.0,
                    confidence: .veryHigh,
                    reasons: ["Scanned code matches this item"]
                )
            ]
            currentStep = .duplicateCheck
            return .matchedExisting
        } else {
            currentStep = .review
            return .newCode(upc: upcFromBarcode(code))
        }
    }

    func handleScannedQRCode(_ code: String) {
        enteredViaBarcodeScan = true
        scannedQRCodeValue = code
        itemName = nameFromQRCode(code)
        currentStep = .review
    }

    /// Resolve a scanned container code against known bins. Sets
    /// `selectedBin` on match; otherwise sets `containerScanMessage`
    /// so the review view can surface it.
    func handleScannedContainer(_ code: String,
                                existingItems: [Item],
                                availableBins: [Bin]) {
        switch BarcodeResolver.resolve(code, items: existingItems, bins: availableBins) {
        case .bin(let bin):
            selectedBin = bin
        case .item, .instance:
            containerScanMessage = "That code is for an item, not a container. Try a container label."
        case .notFound:
            containerScanMessage = "No container found for that code. Use Select Container to pick one or create a new container."
        }
    }

    // MARK: - Duplicate detection

    /// Builds the candidate snapshot `DuplicateDetector` expects.
    func buildDuplicateCandidate() -> DuplicateCandidate {
        let priceStr = itemPrice.trimmingCharacters(in: .whitespaces)
        let parsedPrice: Double? = priceStr.isEmpty
            ? detectedPrice
            : Double(priceStr.replacingOccurrences(of: ",", with: "."))
        let weightStr = itemWeight.trimmingCharacters(in: .whitespaces)
        let effectiveWeight: String? = weightStr.isEmpty ? detectedWeight : weightStr

        return DuplicateCandidate(
            name: itemName,
            barcode: barcode.isEmpty ? nil : barcode,
            qrCode: scannedQRCodeValue.isEmpty ? nil : scannedQRCodeValue,
            notes: notes,
            price: parsedPrice,
            weight: effectiveWeight,
            tagIDs: Set(suggestedTags.map { $0.persistentModelID })
        )
    }

    /// Dispatches the Save action. The "attach to existing" branch
    /// skips duplicate detection (the user already chose the parent
    /// explicitly). Otherwise forwards to `checkForDuplicates`.
    func saveFromReview(existingItems: [Item],
                        modelContext: ModelContext,
                        barcodeGenerator: any BarcodeGenerating,
                        onFinish: () -> Void) {
        if qrTarget == .existingInstance,
           let existing = chosenExistingItem,
           !scannedCodeForRouting.isEmpty {
            saveAsInstanceOfExisting(existing,
                                     code: scannedCodeForRouting,
                                     modelContext: modelContext,
                                     onFinish: onFinish)
            return
        }
        checkForDuplicates(existingItems: existingItems,
                           modelContext: modelContext,
                           barcodeGenerator: barcodeGenerator,
                           onFinish: onFinish)
    }

    /// Runs duplicate detection; if nothing clears the threshold,
    /// commits the item immediately via `saveAsNewItem`. Otherwise
    /// advances to the duplicate-check step so the user can choose.
    func checkForDuplicates(existingItems: [Item],
                            modelContext: ModelContext,
                            barcodeGenerator: any BarcodeGenerating,
                            onFinish: () -> Void) {
        let candidate = buildDuplicateCandidate()
        potentialDuplicates = DuplicateDetector.findDuplicates(
            of: candidate,
            in: existingItems
        )
        if potentialDuplicates.isEmpty {
            saveAsNewItem(modelContext: modelContext,
                          barcodeGenerator: barcodeGenerator,
                          onFinish: onFinish)
        } else {
            currentStep = .duplicateCheck
        }
    }

    // MARK: - Save paths

    /// Commit a fresh `Item` (or `FoodItem`) from the current draft.
    /// Routes quantity through `InventoryMutations.add` so legacy and
    /// new-shape fields stay in lockstep.
    func saveAsNewItem(modelContext: ModelContext,
                       barcodeGenerator: any BarcodeGenerating,
                       onFinish: () -> Void) {
        var trimmedName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)

        // Nutrition-label-only photos may yield no name suggestions.
        // Commit "Food Item" so the row isn't blank; the user can
        // rename it from the detail view.
        if trimmedName.isEmpty && detectedNutritionFacts != nil {
            trimmedName = "Food Item"
        }

        let finalBarcode: String
        if !barcode.isEmpty {
            finalBarcode = barcode
        } else {
            finalBarcode = barcodeGenerator.generateUniqueBarcode(prefix: "ITM")
        }

        let finalQRCode = scannedQRCodeValue.isEmpty ? finalBarcode : scannedQRCodeValue

        let newItem: Item
        if detectedNutritionFacts != nil {
            newItem = FoodItem(
                name: trimmedName,
                barcode: finalBarcode,
                qrCode: finalQRCode,
                notes: notes,
                dateAdded: dateAdded
            )
        } else {
            newItem = Item(
                name: trimmedName,
                barcode: finalBarcode,
                qrCode: finalQRCode,
                notes: notes,
                dateAdded: dateAdded
            )
        }
        newItem.nutritionFacts = detectedNutritionFacts

        if let photoData = imageData {
            newItem.photos = [photoData]
        }

        let priceStr = itemPrice.trimmingCharacters(in: .whitespaces)
        if !priceStr.isEmpty {
            newItem.price = Double(priceStr.replacingOccurrences(of: ",", with: "."))
        } else if let p = detectedPrice {
            newItem.price = p
        }

        let weightStr = itemWeight.trimmingCharacters(in: .whitespaces)
        if !weightStr.isEmpty {
            newItem.weight = weightStr
        } else if let w = detectedWeight {
            newItem.weight = w
        }

        modelContext.insert(newItem)

        for tag in usdaCategoryTags
            where !newItem.tags.contains(where: { $0.persistentModelID == tag.persistentModelID })
        {
            newItem.tags.append(tag)
        }

        let toBin = (selectedBin != nil) ? min(binQuantity, quantity) : 0
        let toUnallocated = quantity - toBin
        if toBin > 0, let bin = selectedBin {
            InventoryMutations.add(
                count: toBin, of: newItem, to: bin, in: modelContext, dateAdded: dateAdded
            )
        }
        if toUnallocated > 0 {
            InventoryMutations.add(
                count: toUnallocated, of: newItem, to: nil, in: modelContext, dateAdded: dateAdded
            )
        }

        try? modelContext.save()
        onFinish()
    }

    /// Fold the current draft into an existing row (quantity bumps,
    /// note append, photo append, USDA tag attach).
    func mergeWithExistingItem(_ existingItem: Item,
                               modelContext: ModelContext,
                               onFinish: () -> Void) {
        InventoryMutations.add(
            count: quantity,
            of: existingItem,
            to: nil,
            in: modelContext,
            dateAdded: dateAdded
        )
        existingItem.dateAdded = dateAdded

        if !notes.isEmpty {
            existingItem.notes = existingItem.notes.isEmpty
                ? notes
                : existingItem.notes + "\n" + notes
        }

        if let photoData = imageData {
            existingItem.photos.append(photoData)
        }

        for tag in usdaCategoryTags
            where !existingItem.tags.contains(where: { $0.persistentModelID == tag.persistentModelID })
        {
            existingItem.tags.append(tag)
        }

        try? modelContext.save()
        onFinish()
    }

    /// Create an `ItemInstance` on the chosen existing item, labeled
    /// with the scanned `code` as its per-unit QR. Routes through
    /// `InventoryMutations.add` so dual-write stays consistent.
    func saveAsInstanceOfExisting(_ existing: Item,
                                  code: String,
                                  modelContext: ModelContext,
                                  onFinish: () -> Void) {
        let added = InventoryMutations.add(
            count: 1,
            of: existing,
            to: selectedBin,
            in: modelContext,
            dateAdded: dateAdded
        )
        if let inst = added.first {
            InventoryMutations.setQRCode(code, on: inst)
            let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNotes.isEmpty {
                inst.notes = trimmedNotes
            }
        }
        try? modelContext.save()
        onFinish()
    }

    // MARK: - Analysis

    /// Drive the four-way parallel analysis pipeline, folding results
    /// into the controller's state and advancing to `.review`. The
    /// `onUPCDetected` closure is called on the main actor after the
    /// barcode pass completes if the detected code looks like a UPC —
    /// callers wire that to the view-side USDA lookup helper.
    func analyzeImage(_ image: UIImage,
                      service: any RecognitionServicing,
                      existingItems: [Item],
                      allTags: [Tag],
                      onUPCDetected: ((String) async -> Void)? = nil) async {
        isAnalyzing = true
        imageQualityResult = service.analyzeImageQuality(image)

        async let objects = service.analyzeImage(image)
        async let barcodes = service.detectBarcodes(in: image)
        async let nutrition = service.detectNutritionFacts(in: image)
        async let productInfo = service.detectProductInfo(in: image)

        let recognizedObjects = await objects
        let smartSuggestions = service.getSmartSuggestions(
            recognizedObjects: recognizedObjects,
            userItems: existingItems
        )
        suggestedNames = Array(smartSuggestions.stableUnique().prefix(8))
        detectedBarcodes = await barcodes

        if let firstObject = recognizedObjects.first {
            suggestedTags = service.getSuggestedTags(firstObject, allTags: allTags)
        }

        if !itemName.isEmpty {
            let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: itemName)
            let contextualTags = contextualSuggestionNames.compactMap { tagName in
                allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
            }
            suggestedTags = Array((suggestedTags + contextualTags).stableUnique().prefix(5))
        }

        if itemName.isEmpty, let firstSuggestion = suggestedNames.first {
            itemName = firstSuggestion
        }

        if barcode.isEmpty, let firstBarcode = detectedBarcodes.first {
            barcode = firstBarcode
        }

        detectedNutritionFacts = await nutrition

        if let upc = upcFromBarcode(barcode) {
            await onUPCDetected?(upc)
        }

        let info = await productInfo
        detectedPrice = info.price
        detectedWeight = info.weight
        if itemPrice.isEmpty, let p = info.price {
            itemPrice = String(format: "%.2f", p)
        }
        if itemWeight.isEmpty, let w = info.weight {
            itemWeight = w
        }

        isAnalyzing = false
        analysisComplete = true
        currentStep = .review
    }

    // MARK: - Reset

    /// Drop the draft so the capture screen can start fresh.
    func resetForRetake() {
        imageData = nil
        itemName = ""
        notes = ""
        barcode = ""
        detectedNutritionFacts = nil
        detectedPrice = nil
        detectedWeight = nil
        itemPrice = ""
        itemWeight = ""
        suggestedTags = []
        suggestedNames = []
        detectedBarcodes = []
        imageQualityResult = nil
        analysisComplete = false
        enteredViaBarcodeScan = false
        scannedQRCodeValue = ""
        currentStep = .capture
    }
}
