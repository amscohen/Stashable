//
//  ObjectRecognitionService.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import Vision
import UIKit
import CoreML
import NaturalLanguage
import Observation

/// Testable surface the Quick Add flow reads image-analysis through.
/// `ObjectRecognitionService` is the live Vision/CoreML
/// implementation; tests pass a fake that returns deterministic
/// fixtures so the flow's analyze step can be driven without an
/// image pipeline.
@MainActor
protocol RecognitionServicing: AnyObject {
    func analyzeImageQuality(_ image: UIImage) -> ImageQualityResult
    func analyzeImage(_ image: UIImage) async -> [String]
    func detectBarcodes(in image: UIImage) async -> [String]
    func detectNutritionFacts(in image: UIImage) async -> NutritionFacts?
    func detectProductInfo(in image: UIImage) async -> ProductInfo
    func getSmartSuggestions(recognizedObjects: [String], userItems: [Item]) -> [String]
    func getSuggestedTags(_ objectName: String, allTags: [Tag]) -> [Tag]
}

@MainActor
@Observable
class ObjectRecognitionService: RecognitionServicing {
    var recognizedObjects: [String] = []
    var isAnalyzing = false
    
    // Category mappings for inventory items
    private let inventoryCategories: [String: [String]] = [
        "Electronics": ["phone", "laptop", "computer", "tablet", "headphones", "speaker", "camera", "monitor", "keyboard", "mouse", "charger", "cable", "remote", "gaming device", "television"],
        "Tools": ["hammer", "screwdriver", "wrench", "drill", "saw", "measuring tool", "pliers", "level", "utility knife"],
        "Office Supplies": ["pen", "pencil", "notebook", "folder", "stapler", "paperclip", "binder", "calculator", "desk organizer"],
        "Kitchen": ["pot", "pan", "knife", "spoon", "fork", "plate", "bowl", "cup", "cutting board", "kitchen utensil"],
        "Clothing": ["shirt", "pants", "dress", "jacket", "shoes", "hat", "gloves", "sock", "belt"],
        "Books & Media": ["book", "magazine", "dvd", "cd", "vinyl record", "game"],
        "Sports & Recreation": ["ball", "racket", "equipment", "bicycle", "skateboard", "helmet"],
        "Home & Garden": ["furniture", "lamp", "decoration", "plant", "garden tool", "cleaning supply"],
        "Medical & Health": ["medication", "thermometer", "bandage", "medical equipment"],
        "Automotive": ["tire", "battery", "tool", "part", "fluid", "accessory"]
    ]
    
    /// Enhanced image analysis with multiple techniques
    func analyzeImage(_ image: UIImage) async -> [String] {
        isAnalyzing = true
        defer { isAnalyzing = false }
        
        guard let cgImage = image.cgImage else {
            return []
        }
        
        // Run multiple analysis techniques concurrently
        async let objects = recognizeObjectsWithVision(cgImage)
        async let text = extractSmartText(cgImage)
        async let contextualInfo = analyzeImageContext(cgImage)
        
        let (recognizedObjects, extractedText, contextInfo) = await (objects, text, contextualInfo)
        
        // Combine and rank results
        let allSuggestions = combineAndRankSuggestions(
            objects: recognizedObjects,
            text: extractedText,
            context: contextInfo
        )
        
        return Array(allSuggestions.prefix(8))
    }
    
    /// Enhanced Vision-based object recognition
    private func recognizeObjectsWithVision(_ cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNClassifyImageRequest { request, error in
                guard let observations = request.results as? [VNClassificationObservation] else {
                    continuation.resume(returning: [])
                    return
                }
                
                // Enhanced filtering and processing
                let processedObjects = observations
                    .filter { $0.confidence > 0.3 } // Lower threshold but smarter filtering
                    .prefix(10)
                    .map { observation in
                        self.processRecognitionResult(observation.identifier, confidence: observation.confidence)
                    }
                    .compactMap { $0 }
                
                continuation.resume(returning: Array(processedObjects))
            }
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            
            do {
                try handler.perform([request])
            } catch {
                print("Vision request failed: \(error)")
                continuation.resume(returning: [])
            }
        }
    }
    
    /// Smart text extraction and processing
    private func extractSmartText(_ cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    continuation.resume(returning: [])
                    return
                }
                
                let recognizedStrings = observations.compactMap { observation in
                    return observation.topCandidates(1).first?.string
                }
                
                // Process text to extract potential item names
                let smartText = self.extractItemNamesFromText(recognizedStrings)
                continuation.resume(returning: smartText)
            }
            
            // Enhanced text recognition settings
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            
            do {
                try handler.perform([request])
            } catch {
                print("Text recognition failed: \(error)")
                continuation.resume(returning: [])
            }
        }
    }
    
    /// Analyze image context and composition
    private func analyzeImageContext(_ cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNGenerateAttentionBasedSaliencyImageRequest { request, error in
                var contextualSuggestions: [String] = []
                
                // Analyze image composition to suggest context
                if let observations = request.results as? [VNSaliencyImageObservation] {
                    for observation in observations {
                        // Use saliency to understand what's prominent in the image
                        contextualSuggestions.append(contentsOf: self.inferContextFromSaliency(observation))
                    }
                }
                
                continuation.resume(returning: contextualSuggestions)
            }
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            
            do {
                try handler.perform([request])
            } catch {
                print("Saliency analysis failed: \(error)")
                continuation.resume(returning: [])
            }
        }
    }
    
    /// Process recognition results with inventory-specific logic
    private func processRecognitionResult(_ identifier: String, confidence: Float) -> String? {
        let cleanedId = cleanObjectName(identifier)
        
        // Map to inventory categories
        for (_, items) in inventoryCategories {
            if items.contains(where: { cleanedId.localizedCaseInsensitiveContains($0) || $0.localizedCaseInsensitiveContains(cleanedId) }) {
                // Return the more specific item name if possible
                if let specificItem = items.first(where: { cleanedId.localizedCaseInsensitiveContains($0) }) {
                    return specificItem.capitalized
                } else {
                    return cleanedId
                }
            }
        }
        
        // Filter out very generic or unhelpful terms
        let blacklist = ["object", "thing", "item", "product", "material", "stuff", "entity"]
        if !blacklist.contains(where: { cleanedId.localizedCaseInsensitiveContains($0) }) {
            return cleanedId
        }
        
        return nil
    }
    
    /// Extract potential item names from recognized text
    private func extractItemNamesFromText(_ textStrings: [String]) -> [String] {
        var potentialNames: [String] = []
        
        for text in textStrings {
            // Clean and process the text
            let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            
            // Skip very short or very long strings
            guard cleanText.count >= 3 && cleanText.count <= 50 else { continue }
            
            // Use Natural Language Processing to identify nouns
            let tagger = NLTagger(tagSchemes: [.lexicalClass])
            tagger.string = cleanText
            
            tagger.enumerateTags(in: cleanText.startIndex..<cleanText.endIndex,
                               unit: .word,
                               scheme: .lexicalClass) { tag, tokenRange in
                if tag == .noun || tag == .other {
                    let word = String(cleanText[tokenRange])
                    if isValidItemName(word) {
                        potentialNames.append(word.capitalized)
                    }
                }
                return true
            }
            
            // Also check if the entire text string could be a product name
            if isValidItemName(cleanText) && !cleanText.contains(where: { $0.isNumber && cleanText.filter({ $0.isNumber }).count > cleanText.count / 2 }) {
                potentialNames.append(cleanText.capitalized)
            }
        }
        
        return Array(Set(potentialNames)) // Remove duplicates
    }
    
    /// Check if a word/phrase is a valid item name
    func isValidItemName(_ word: String) -> Bool {
        let cleanWord = word.lowercased()
        
        // Length check
        guard cleanWord.count >= 3 && cleanWord.count <= 30 else { return false }
        
        // Skip common words that aren't item names
        let commonWords = ["the", "and", "for", "with", "this", "that", "made", "from", "size", "color", "brand", "model", "type", "new", "old", "good", "bad", "best", "top", "bottom", "left", "right", "front", "back"]
        if commonWords.contains(cleanWord) { return false }
        
        // Skip purely numeric strings
        if word.allSatisfy({ $0.isNumber || $0.isWhitespace }) { return false }
        
        // Check if it might be a brand name, model number, or product name
        let hasLetters = word.contains(where: { $0.isLetter })
        let hasReasonableStructure = !word.contains(where: { "!@#$%^&*()+={}[]|\\:;\"'<>?,./".contains($0) })
        
        return hasLetters && hasReasonableStructure
    }
    
    /// Infer context from saliency analysis
    private func inferContextFromSaliency(_ observation: VNSaliencyImageObservation) -> [String] {
        // This is a simplified implementation
        // In practice, you could analyze the saliency map to infer object types
        let suggestions: [String] = []

        // For now, return empty array - this could be enhanced with more sophisticated analysis
        return suggestions
    }
    
    /// Combine and rank suggestions from different sources
    func combineAndRankSuggestions(objects: [String], text: [String], context: [String]) -> [String] {
        var scoredSuggestions: [String: Float] = [:]
        
        // Score object recognition results higher
        for object in objects {
            scoredSuggestions[object, default: 0] += 1.0
        }
        
        // Score text extraction results
        for textItem in text {
            scoredSuggestions[textItem, default: 0] += 0.7
        }
        
        // Score context results
        for contextItem in context {
            scoredSuggestions[contextItem, default: 0] += 0.5
        }
        
        // Boost items that appear in inventory categories
        for suggestion in scoredSuggestions.keys {
            if isInventoryRelevant(suggestion) {
                scoredSuggestions[suggestion]! += 0.5
            }
        }
        
        // Sort by score and return
        return scoredSuggestions
            .sorted { $0.value > $1.value }
            .map { $0.key }
    }
    
    /// Check if a suggestion is relevant to inventory management
    func isInventoryRelevant(_ suggestion: String) -> Bool {
        let lowerSuggestion = suggestion.lowercased()
        
        for (_, items) in inventoryCategories {
            if items.contains(where: { lowerSuggestion.contains($0) || $0.contains(lowerSuggestion) }) {
                return true
            }
        }
        
        return false
    }
    
    private func cleanObjectName(_ name: String) -> String {
        let cleanedName = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .capitalized
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        return cleanedName
    }
    
    /// Get category for recognized object
    func getCategoryForObject(_ objectName: String) -> String? {
        let lowerObjectName = objectName.lowercased()
        
        for (category, items) in inventoryCategories {
            if items.contains(where: { lowerObjectName.contains($0) || $0.contains(lowerObjectName) }) {
                return category
            }
        }
        
        return nil
    }
    
    /// Get suggested tags for an object
    func getSuggestedTags(_ objectName: String, allTags: [Tag]) -> [Tag] {
        // First, try our enhanced contextual suggestion engine
        let contextualSuggestions = TagSuggestionEngine.suggestTags(for: objectName)
        
        // Find existing tags that match the suggestions
        var suggestedTags: [Tag] = []
        for suggestion in contextualSuggestions {
            if let existingTag = allTags.first(where: { 
                $0.name.localizedCaseInsensitiveContains(suggestion) ||
                suggestion.localizedCaseInsensitiveContains($0.name)
            }) {
                suggestedTags.append(existingTag)
            }
        }
        
        // If we have enough suggestions, return them
        if suggestedTags.count >= 2 {
            return Array(suggestedTags.prefix(3))
        }
        
        // Fall back to the original category-based approach
        guard let category = getCategoryForObject(objectName) else { 
            return Array(suggestedTags.prefix(3)) 
        }
        
        // Look for existing tags that match the category
        let categoryTags = allTags.filter { tag in
            tag.name.localizedCaseInsensitiveContains(category) ||
            category.localizedCaseInsensitiveContains(tag.name)
        }
        
        // Combine contextual and category suggestions, removing duplicates
        let combinedTags = Array(Set(suggestedTags + categoryTags))
        return Array(combinedTags.prefix(3))
    }
    
    /// Extract text from images (OCR)
    func recognizeText(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else {
            return []
        }

        return await extractSmartText(cgImage)
    }

    /// Raw OCR — returns every recognized string in top-to-bottom order,
    /// without any NLP filtering. Used for structured-label parsing.
    func extractRawText(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    continuation.resume(returning: [])
                    return
                }
                // Sort top-to-bottom: Vision's y=0 is at the bottom, so descending minY = top first.
                let sorted = observations.sorted { $0.boundingBox.minY > $1.boundingBox.minY }
                let strings = sorted.compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: strings)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false  // preserve numeric values as-is
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
        }
    }

    /// Detects a standard Nutrition Facts label in the image and returns parsed data.
    /// Uses `NutritionLabelRecognizer`, which crops+rectifies the label, runs OCR with
    /// nutrition vocabulary bias, and pairs observations into (label, value) rows.
    func detectNutritionFacts(in image: UIImage) async -> NutritionFacts? {
        await NutritionLabelRecognizer.recognize(in: image)
    }

    /// Detects price and weight information from any product image via OCR.
    func detectProductInfo(in image: UIImage) async -> ProductInfo {
        let lines = await extractRawText(in: image)
        return ProductInfoParser.parse(from: lines)
    }
    
    /// Detect barcodes in images
    func detectBarcodes(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else {
            return []
        }
        
        return await withCheckedContinuation { continuation in
            let request = VNDetectBarcodesRequest { request, error in
                guard let observations = request.results as? [VNBarcodeObservation] else {
                    continuation.resume(returning: [])
                    return
                }
                
                let barcodes = observations.compactMap { observation in
                    return observation.payloadStringValue
                }.filter { !$0.isEmpty }
                
                continuation.resume(returning: Array(Set(barcodes))) // Remove duplicates
            }
            
            // Support multiple barcode types
            request.symbologies = [.qr, .code128, .code39, .code93, .ean8, .ean13, .upce, .pdf417, .aztec]
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            
            do {
                try handler.perform([request])
            } catch {
                print("Barcode detection failed: \(error)")
                continuation.resume(returning: [])
            }
        }
    }
    
    /// Use a custom Core ML model for more specific object recognition
    func analyzeWithCustomModel(_ image: UIImage, modelName: String = "YOLOv3") async -> [String] {
        isAnalyzing = true
        defer { isAnalyzing = false }
        
        guard let cgImage = image.cgImage else {
            return []
        }
        
        // Try to load a custom model if available
        guard let modelURL = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc"),
              let model = try? MLModel(contentsOf: modelURL) else {
            // Fallback to enhanced standard Vision classification
            return await analyzeImage(image)
        }
        
        return await withCheckedContinuation { continuation in
            do {
                let visionModel = try VNCoreMLModel(for: model)
                let request = VNCoreMLRequest(model: visionModel) { request, error in
                    guard let observations = request.results as? [VNClassificationObservation] else {
                        continuation.resume(returning: [])
                        return
                    }
                    
                    let objects = observations
                        .filter { $0.confidence > 0.3 }
                        .prefix(8)
                        .compactMap { self.processRecognitionResult($0.identifier, confidence: $0.confidence) }
                    
                    continuation.resume(returning: Array(objects))
                }
                
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try handler.perform([request])
                
            } catch {
                print("Custom model analysis failed: \(error)")
                // Fallback to enhanced standard analysis
                Task {
                    let results = await self.analyzeImage(UIImage(cgImage: cgImage))
                    continuation.resume(returning: results)
                }
            }
        }
    }
    
    /// Analyze image quality and provide suggestions for better recognition
    func analyzeImageQuality(_ image: UIImage) -> ImageQualityResult {
        guard let cgImage = image.cgImage else {
            return ImageQualityResult(score: 0, suggestions: ["Invalid image"])
        }
        
        var score: Float = 1.0
        var suggestions: [String] = []
        
        // Check image size
        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        let minDimension = min(imageSize.width, imageSize.height)
        
        if minDimension < 224 {
            score -= 0.3
            suggestions.append("Image resolution is low. Try taking a closer photo or use higher resolution.")
        }
        
        // Check image brightness (simplified)
        if let brightness = calculateAverageBrightness(cgImage) {
            if brightness < 0.3 {
                score -= 0.4
                suggestions.append("Image is too dark. Try taking the photo in better lighting.")
            } else if brightness > 0.9 {
                score -= 0.3
                suggestions.append("Image is overexposed. Reduce brightness or avoid direct flash.")
            }
        }
        
        // Provide general tips
        if score < 0.8 {
            suggestions.append("For better recognition, ensure the object fills most of the frame.")
            suggestions.append("Avoid blurry photos - keep the camera steady.")
            suggestions.append("Use good lighting and avoid shadows on the object.")
        }
        
        return ImageQualityResult(score: max(0, score), suggestions: suggestions)
    }
    
    private func calculateAverageBrightness(_ cgImage: CGImage) -> Float? {
        // Simplified brightness calculation
        // In a real implementation, you'd analyze pixel data
        return 0.5 // Placeholder
    }
    
    /// Get smart suggestions based on user's previous items
    func getSmartSuggestions(recognizedObjects: [String], userItems: [Item]) -> [String] {
        var suggestions: [String] = []
        
        // Add recognized objects
        suggestions.append(contentsOf: recognizedObjects)
        
        // Look for similar items in user's inventory
        let userItemNames = userItems.map { $0.name.lowercased() }
        
        for object in recognizedObjects {
            let similarItems = userItemNames.filter { itemName in
                let similarity = calculateStringSimilarity(object.lowercased(), itemName)
                return similarity > 0.6
            }
            
            suggestions.append(contentsOf: similarItems.map { $0.capitalized })
        }
        
        // Remove duplicates and return
        return Array(Set(suggestions)).prefix(10).map { $0 }
    }
    
    private func calculateStringSimilarity(_ str1: String, _ str2: String) -> Double {
        return str1.similarity(to: str2)
    }
}

// MARK: - Supporting Types

struct ImageQualityResult {
    let score: Float // 0.0 to 1.0
    let suggestions: [String]
}

// MARK: - Array Extension for Unique Elements

extension Array where Element: Hashable {
    /// Deduplicate while keeping first-occurrence order. `Array(Set(_))`
    /// is unstable across runs, which breaks any "take the first
    /// suggestion" logic downstream.
    func stableUnique() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}