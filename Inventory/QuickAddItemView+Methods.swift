//
//  QuickAddItemView+Methods.swift
//  Inventory
//
//  Non-view behavior for the Quick Add flow: image analysis, barcode
//  and QR scan handlers, USDA lookup, duplicate detection, the three
//  save paths (new item / merge into existing / attach as instance of
//  existing), and the photo-library authorization helper. State lives
//  on the main struct; everything here is a `mutating`-style method
//  that drives that state and SwiftData.
//

import SwiftUI
import SwiftData
import UIKit
import AVFoundation
import Photos

extension QuickAddItemView {
    func analyzeImageWithQuality(_ image: UIImage) async {
        isAnalyzing = true

        imageQualityResult = recognitionService.analyzeImageQuality(image)

        // Run enhanced analysis. OCR text recognition is handled by the
        // dedicated product-info / barcode / nutrition passes below, so we
        // don't kick off a separate `recognizeText` task here.
        async let objects = recognitionService.analyzeImage(image)
        async let barcodes = recognitionService.detectBarcodes(in: image)
        async let nutrition = recognitionService.detectNutritionFacts(in: image)
        async let productInfo = recognitionService.detectProductInfo(in: image)

        let recognizedObjects = await objects
        let smartSuggestions = recognitionService.getSmartSuggestions(
            recognizedObjects: recognizedObjects,
            userItems: Array(existingItems)
        )

        suggestedNames = Array(Set(smartSuggestions)).prefix(8).map { $0 }
        detectedBarcodes = await barcodes

        if let firstObject = recognizedObjects.first {
            suggestedTags = recognitionService.getSuggestedTags(firstObject, allTags: Array(allTags))
        }

        if !itemName.isEmpty {
            let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: itemName)
            let contextualTags = contextualSuggestionNames.compactMap { tagName in
                allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
            }
            let combinedTags = Array(Set(suggestedTags + contextualTags))
            suggestedTags = Array(combinedTags.prefix(5))
        }

        if itemName.isEmpty, let firstSuggestion = suggestedNames.first {
            itemName = firstSuggestion
        }

        if barcode.isEmpty, let firstBarcode = detectedBarcodes.first {
            barcode = firstBarcode
        }

        detectedNutritionFacts = await nutrition

        // After photo analysis populates the barcode, opportunistically
        // ask USDA for canonical nutrition data — runs in the background
        // and only fills blanks, so OCR results are never overwritten.
        if let upc = upcFromBarcode(barcode) {
            await lookupUSDA(for: upc)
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

    func analyzeImage() async {
        guard let image = capturedImage else { return }
        await analyzeImageWithQuality(image)
    }

    func cleanSuggestion(_ suggestion: String) -> String {
        suggestion
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .capitalized
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    func retakePhoto() {
        capturedImage = nil
        imageData = nil
        itemName = ""
        notes = ""
        barcode = ""
        suggestedNames = []
        detectedBarcodes = []
        detectedNutritionFacts = nil
        detectedPrice = nil
        detectedWeight = nil
        itemPrice = ""
        itemWeight = ""
        enteredViaBarcodeScan = false
        scannedQRCodeValue = ""
        currentStep = .capture
        showingCamera = true
    }

    func handleScannedBarcode(_ code: String) {
        barcode = code
        enteredViaBarcodeScan = true
        if itemName.isEmpty {
            itemName = nameFromBarcode(code)
        }

        // Exact barcode/QR match → jump straight to duplicate check.
        // Bin matches are ignored here: we're adding an item, not reusing a bin.
        // An instance match counts as a duplicate of its parent SKU — the
        // user just scanned a label they already printed for an existing unit.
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
        } else {
            currentStep = .review
            // Brand-new item: try USDA in the background. The user
            // already sees the review screen; lookup status updates
            // there once it returns.
            if let upc = upcFromBarcode(code) {
                Task { await lookupUSDA(for: upc) }
            }
        }
    }

    /// Returns `code` only when it looks like a UPC/EAN/GTIN: 8, 12, 13,
    /// or 14 numeric digits. QR code text and other formats are filtered
    /// out so we don't waste an FDC call (or bias the search) on them.
    func upcFromBarcode(_ code: String) -> String? {
        let digits = code.filter(\.isNumber)
        guard digits.count == code.count else { return nil }
        switch digits.count {
        case 8, 12, 13, 14: return digits
        default: return nil
        }
    }

    /// Fetch from USDA when the user has configured a key + opted in.
    /// Only writes to fields the user hasn't already filled, so a
    /// preceding OCR / photo-analysis pass always wins. Status updates
    /// are visible in the review view.
    @MainActor
    func lookupUSDA(for upc: String) async {
        guard usdaAutoLookup else { return }
        let key = usdaAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard lastLookedUpUPC != upc else { return }
        lastLookedUpUPC = upc
        // Clear last call's tag so the banner shows nothing stale if
        // this lookup misses or the category is absent.
        usdaCategoryTags = []
        usdaStatus = .looking

        do {
            let result = try await USDAFoodDataService.shared.lookup(upc: upc, apiKey: key)
            guard let result else {
                usdaStatus = .noMatch
                return
            }
            if itemName.isEmpty || itemName == nameFromBarcode(upc) {
                itemName = result.prefillName
            }
            if detectedNutritionFacts == nil {
                detectedNutritionFacts = result.nutritionFacts
            }
            if itemWeight.isEmpty, let w = result.weight {
                itemWeight = w
            }
            // Capture USDA's category labels for attachment at save
            // time. `result.categories` may include one or both of
            // `brandedFoodCategory` (manufacturer label) and
            // `foodCategory` (FDC taxonomy) depending on which
            // dataset the food came from. `Tag.findOrCreateTags`
            // reuses existing matching tags or mints new ones —
            // stored separately from `suggestedTags` so the cap on
            // heuristic suggestions can't evict them.
            if !result.categories.isEmpty {
                usdaCategoryTags = Tag.findOrCreateTags(
                    named: result.categories,
                    in: modelContext
                )
            }
            usdaStatus = .filled
        } catch let err as USDAError {
            usdaStatus = .error(err.errorDescription ?? "USDA lookup failed.")
        } catch {
            usdaStatus = .error(error.localizedDescription)
        }
    }

    func nameFromBarcode(_ code: String) -> String {
        let lower = code.lowercased()

        // URL → generic name
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return "Scanned Item"
        }

        // QR with short readable text (≤40 chars, mostly letters/spaces)
        if code.count <= 40 {
            let letterCount = code.filter { $0.isLetter || $0.isWhitespace }.count
            if letterCount > 0 && Double(letterCount) / Double(code.count) > 0.7 {
                return code.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            }
        }

        // Numeric-only barcode (EAN, UPC, etc.)
        let digits = code.filter { $0.isNumber }
        if !digits.isEmpty && digits.count == code.count {
            return "Item \(digits.suffix(6))"
        }

        return "Scanned Item"
    }

    func handleScannedQRCode(_ code: String) {
        enteredViaBarcodeScan = true
        scannedQRCodeValue = code
        // Leave barcode empty — saveAsNewItem will auto-generate a proper inventory barcode
        itemName = nameFromQRCode(code)
        currentStep = .review
    }

    func nameFromQRCode(_ code: String) -> String {
        let lower = code.lowercased()

        // URL — extract a readable name from the host
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            if let url = URL(string: code), let host = url.host {
                let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                let domain = cleanHost.components(separatedBy: ".").first ?? cleanHost
                return domain.capitalized
            }
            return "Scanned Item"
        }

        // Short readable text (≤60 chars, mostly letters/spaces)
        if code.count <= 60 {
            let letterCount = code.filter { $0.isLetter || $0.isWhitespace }.count
            if letterCount > 0 && Double(letterCount) / Double(code.count) > 0.6 {
                return code.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            }
        }

        return "Scanned Item"
    }

    /// Save button disabled state. The "instance of existing item"
    /// path needs a chosen item; the "new item" path needs either a
    /// name or detected nutrition (a nutrition-label-only photo
    /// yields no name suggestions, so we let `saveAsNewItem` fall
    /// back to "Food Item" rather than stranding the user).
    var saveDisabled: Bool {
        if qrTarget == .existingInstance && !scannedCodeForRouting.isEmpty {
            return chosenExistingItem == nil
        }
        return itemName.isEmpty && detectedNutritionFacts == nil
    }

    /// Save dispatch — forks based on whether the user is recording a
    /// new item or attaching the scanned code to an existing item's
    /// new instance. The instance path skips duplicate detection (the
    /// user already chose the parent item explicitly).
    func saveFromReview() {
        if qrTarget == .existingInstance,
           let existing = chosenExistingItem,
           !scannedCodeForRouting.isEmpty {
            saveAsInstanceOfExisting(existing, code: scannedCodeForRouting)
        } else {
            checkForDuplicates()
        }
    }

    /// Create a new `ItemInstance` on the picked existing item, with
    /// `code` as its per-unit QR label. Routes through
    /// `InventoryMutations.add` so legacy and new-shape fields stay
    /// in lockstep, then sets the per-instance QR via the dual-write
    /// helper.
    func saveAsInstanceOfExisting(_ existing: Item, code: String) {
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
        dismiss()
    }

    /// Resolve a scanned container code to an existing `Bin`. Falls
    /// back to a non-blocking alert when nothing matches — the user
    /// can either tap Select Bin to use the picker or scan again.
    func handleScannedContainer(_ code: String) {
        switch BarcodeResolver.resolve(code, items: existingItems, bins: availableBins) {
        case .bin(let bin):
            selectedBin = bin
        case .item, .instance:
            containerScanMessage = "That code is for an item, not a container. Try a bin label."
        case .notFound:
            containerScanMessage = "No container found for that code. Use Select Bin to pick one or create a new bin."
        }
    }

    func checkForDuplicates() {
        // Build a candidate snapshot from the current draft. Price/weight
        // come from the edited fields first, falling back to auto-detected
        // values, so the user's corrections are what get matched against.
        let priceStr = itemPrice.trimmingCharacters(in: .whitespaces)
        let parsedPrice: Double? = priceStr.isEmpty
            ? detectedPrice
            : Double(priceStr.replacingOccurrences(of: ",", with: "."))
        let weightStr = itemWeight.trimmingCharacters(in: .whitespaces)
        let effectiveWeight: String? = weightStr.isEmpty ? detectedWeight : weightStr

        let candidate = DuplicateCandidate(
            name: itemName,
            barcode: barcode.isEmpty ? nil : barcode,
            qrCode: scannedQRCodeValue.isEmpty ? nil : scannedQRCodeValue,
            notes: notes,
            price: parsedPrice,
            weight: effectiveWeight,
            tagIDs: Set(suggestedTags.map { $0.persistentModelID })
        )

        potentialDuplicates = DuplicateDetector.findDuplicates(
            of: candidate,
            in: Array(existingItems)
        )

        if potentialDuplicates.isEmpty {
            saveAsNewItem()
        } else {
            currentStep = .duplicateCheck
        }
    }

    func mergeWithExistingItem(_ existingItem: Item) {
        // V4 dual-write: route the quantity bump through the helper so
        // both `unallocatedQuantity` and the new `instances` collection
        // get updated. Stamps the existing item's `dateAdded` so the
        // legacy field reflects the latest merge.
        InventoryMutations.add(
            count: quantity,
            of: existingItem,
            to: nil,
            in: modelContext,
            dateAdded: dateAdded
        )
        existingItem.dateAdded = dateAdded

        if !notes.isEmpty {
            // V5: customNutritionRows is its own attribute, so notes is
            // pure user text and a direct append is safe.
            existingItem.notes = existingItem.notes.isEmpty
                ? notes
                : existingItem.notes + "\n" + notes
        }

        if let photoData = imageData {
            existingItem.photos.append(photoData)
        }

        // Attach USDA-derived category tags if missing — same rule as
        // `saveAsNewItem`. A merge is still applying USDA data to an
        // item, so the category should land on it.
        for tag in usdaCategoryTags
            where !existingItem.tags.contains(where: { $0.persistentModelID == tag.persistentModelID })
        {
            existingItem.tags.append(tag)
        }

        try? modelContext.save()
        dismiss()
    }

    func saveAsNewItem() {
        var trimmedName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)

        // Fallback when the user is saving a pure nutrition-label photo
        // with no auto-suggested name. We commit "Food Item" so the row
        // isn't blank in the items list — they can rename it from the
        // detail view.
        if trimmedName.isEmpty && detectedNutritionFacts != nil {
            trimmedName = "Food Item"
        }

        // Auto-generate barcode if none was detected/provided
        let finalBarcode: String
        if !barcode.isEmpty {
            finalBarcode = barcode
        } else {
            finalBarcode = barcodeGenerator.generateUniqueBarcode(prefix: "ITM")
        }

        // QR code: use the scanned QR content if available; otherwise encode the barcode value
        // so a printed QR label can also be scanned to look up the item.
        let finalQRCode = scannedQRCodeValue.isEmpty ? finalBarcode : scannedQRCodeValue

        // `nutritionFacts` lives on the base `Item` (V3 schema), so the
        // value lands the same way regardless of subclass. We still
        // create a `FoodItem` when nutrition was detected so the row
        // gets the leaf glyph and green tint in list views — the
        // subclass is now a pure marker.
        //
        // V4: don't pass `quantity:` here — the init no longer seeds
        // legacy fields. Quantity flows through `InventoryMutations.add`
        // below, which dual-writes the new `instances` shape and the
        // legacy `unallocatedQuantity` / storage row in lockstep.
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

        // Price: prefer the user-edited field, fall back to auto-detected value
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

        // Attach USDA-derived category tags. These are the
        // manufacturer's `brandedFoodCategory` for the scanned UPC —
        // authoritative enough to apply automatically rather than
        // surface as a suggestion only.
        for tag in usdaCategoryTags
            where !newItem.tags.contains(where: { $0.persistentModelID == tag.persistentModelID })
        {
            newItem.tags.append(tag)
        }

        // Distribute the user-entered quantity: bin assignment first,
        // remainder to unallocated. Both routes go through
        // InventoryMutations to keep dual-write consistent.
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
        dismiss()
    }

    func updateContextualTagSuggestions(for itemName: String) {
        guard !itemName.isEmpty else { return }

        let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: itemName)

        let contextualTags = contextualSuggestionNames.compactMap { tagName in
            allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
        }

        let missingTagNames = contextualSuggestionNames.filter { suggestedName in
            !allTags.contains { $0.name.localizedCaseInsensitiveContains(suggestedName) }
        }

        let newTags = Tag.findOrCreateTags(named: missingTagNames, in: modelContext)

        let combinedTags = Array(Set(suggestedTags + contextualTags + newTags))
        suggestedTags = Array(combinedTags.prefix(5))
    }

    func requestPhotoLibraryAccess() {
        let status = PHPhotoLibrary.authorizationStatus()

        switch status {
        case .authorized, .limited:
            showingPhotoLibrary = true

        case .notDetermined:
            PHPhotoLibrary.requestAuthorization { newStatus in
                DispatchQueue.main.async {
                    if newStatus == .authorized || newStatus == .limited {
                        self.showingPhotoLibrary = true
                    } else {
                        print("Photo library access denied")
                    }
                }
            }

        case .denied, .restricted:
            print("Photo library access was previously denied. Please enable in Settings.")

        @unknown default:
            print("Unknown photo library authorization status")
        }
    }
}
