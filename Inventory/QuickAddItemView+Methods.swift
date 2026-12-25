//
//  QuickAddItemView+Methods.swift
//  Inventory
//
//  View-side glue that can't live on the testable controller: image
//  analysis (@StateObject recognitionService), USDA lookup
//  (@AppStorage + modelContext), photo-library authorization. Pure
//  state transitions and persistence live on QuickAddController.
//

import SwiftUI
import SwiftData
import UIKit
import Photos

extension QuickAddItemView {
    func analyzeImageWithQuality(_ image: UIImage) async {
        isAnalyzing = true

        imageQualityResult = recognitionService.analyzeImageQuality(image)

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
            controller.suggestedTags = recognitionService.getSuggestedTags(firstObject, allTags: Array(allTags))
        }

        if !controller.itemName.isEmpty {
            let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: controller.itemName)
            let contextualTags = contextualSuggestionNames.compactMap { tagName in
                allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
            }
            let combinedTags = Array(Set(controller.suggestedTags + contextualTags))
            controller.suggestedTags = Array(combinedTags.prefix(5))
        }

        if controller.itemName.isEmpty, let firstSuggestion = suggestedNames.first {
            controller.itemName = firstSuggestion
        }

        if controller.barcode.isEmpty, let firstBarcode = detectedBarcodes.first {
            controller.barcode = firstBarcode
        }

        controller.detectedNutritionFacts = await nutrition

        if let upc = controller.upcFromBarcode(controller.barcode) {
            await lookupUSDA(for: upc)
        }

        let info = await productInfo
        controller.detectedPrice = info.price
        controller.detectedWeight = info.weight
        if controller.itemPrice.isEmpty, let p = info.price {
            controller.itemPrice = String(format: "%.2f", p)
        }
        if controller.itemWeight.isEmpty, let w = info.weight {
            controller.itemWeight = w
        }

        isAnalyzing = false
        analysisComplete = true
        controller.currentStep = .review
    }

    func analyzeImage() async {
        guard let image = capturedImage else { return }
        await analyzeImageWithQuality(image)
    }

    func retakePhoto() {
        capturedImage = nil
        controller.resetForRetake()
        suggestedNames = []
        detectedBarcodes = []
        showingCamera = true
    }

    /// Fetch from USDA when the user has configured a key + opted in.
    /// Only writes to fields the user hasn't already filled, so a
    /// preceding OCR / photo-analysis pass always wins.
    @MainActor
    func lookupUSDA(for upc: String) async {
        guard usdaAutoLookup else { return }
        let key = usdaAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard controller.lastLookedUpUPC != upc else { return }
        controller.lastLookedUpUPC = upc
        controller.usdaCategoryTags = []
        controller.usdaStatus = .looking

        do {
            let result = try await USDAFoodDataService.shared.lookup(upc: upc, apiKey: key)
            guard let result else {
                controller.usdaStatus = .noMatch
                return
            }
            if controller.itemName.isEmpty || controller.itemName == controller.nameFromBarcode(upc) {
                controller.itemName = result.prefillName
            }
            if controller.detectedNutritionFacts == nil {
                controller.detectedNutritionFacts = result.nutritionFacts
            }
            if controller.itemWeight.isEmpty, let w = result.weight {
                controller.itemWeight = w
            }
            if !result.categories.isEmpty {
                controller.usdaCategoryTags = Tag.findOrCreateTags(
                    named: result.categories,
                    in: modelContext
                )
            }
            controller.usdaStatus = .filled
        } catch let err as USDAError {
            controller.usdaStatus = .error(err.errorDescription ?? "USDA lookup failed.")
        } catch {
            controller.usdaStatus = .error(error.localizedDescription)
        }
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

        let combinedTags = Array(Set(controller.suggestedTags + contextualTags + newTags))
        controller.suggestedTags = Array(combinedTags.prefix(5))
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
