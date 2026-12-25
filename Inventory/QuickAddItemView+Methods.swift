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
    /// View-side analyze trigger. Hands the image + concrete
    /// dependencies to the controller and wires the USDA lookup
    /// callback so a detected UPC fires an async fill.
    func analyzeImage() async {
        guard let image = capturedImage else { return }
        await controller.analyzeImage(
            image,
            service: recognitionService,
            existingItems: Array(existingItems),
            allTags: Array(allTags),
            onUPCDetected: { upc in await self.lookupUSDA(for: upc) }
        )
    }

    func retakePhoto() {
        capturedImage = nil
        controller.resetForRetake()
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
