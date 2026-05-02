//
//  SmartPhotoAnalysisView.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import Vision
import Combine

struct SmartPhotoAnalysisView: View {
    /// One or more photos to analyze. Suggestions, detected text, and
    /// detected barcodes are aggregated across the whole batch; nutrition
    /// extraction picks the first photo that yields non-empty facts so a
    /// single label shot doesn't get drowned out by other product photos.
    let imageDataList: [Data]
    @StateObject private var recognitionService = ObjectRecognitionService()
    @Binding var suggestedName: String
    @Binding var suggestedNotes: String
    @Binding var detectedBarcode: String
    /// Optional sink for nutrition facts parsed off the photo. The
    /// parent (e.g. `ItemDetailView`) wires this up so detected facts
    /// can be assigned to the item's `nutritionFacts` field at save
    /// time. Left nil from call sites that don't care about nutrition.
    var onNutritionFactsDetected: ((NutritionFacts) -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var recognizedObjects: [String] = []
    @State private var recognizedText: [String] = []
    @State private var detectedBarcodes: [String] = []
    @State private var isAnalyzing = false
    @State private var selectedSuggestions: Set<String> = []

    /// True when OCR on this photo looks like a Nutrition Facts panel.
    /// Drives the warning banner and the suppression of panel-vocabulary
    /// suggestion chips ("Calories", "Sodium", etc.) that are never
    /// useful as an item name.
    @State private var isNutritionLabel = false

    /// Parsed nutrition facts, when the panel-detection step succeeded
    /// and we were able to extract values. Populated asynchronously after
    /// the initial analyze pass and rendered in its own section so the
    /// user can see exactly what was captured before tapping Done.
    @State private var extractedNutritionFacts: NutritionFacts?

    /// How many raw suggestion strings were filtered out because they
    /// were nutrition-panel vocabulary. Shown in the banner so the user
    /// understands why the chip list is short.
    @State private var filteredPanelTermCount = 0

    /// Proposed new name held in limbo while the user decides whether to
    /// overwrite the item's existing name. `nil` unless the replacement
    /// alert is active.
    @State private var pendingNameReplacement: String?
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Display all images. Single photo: full-width preview;
                    // multiple photos: horizontal carousel so the user can
                    // confirm what they're about to apply suggestions for.
                    if imageDataList.count == 1,
                       let uiImage = UIImage(data: imageDataList[0]) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(radius: 4)
                    } else if imageDataList.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(imageDataList.enumerated()), id: \.offset) { _, data in
                                    if let uiImage = UIImage(data: data) {
                                        Image(uiImage: uiImage)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 140, height: 140)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                }
                            }
                        }
                    }
                    
                    if isAnalyzing {
                        HStack {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text(imageDataList.count == 1
                                 ? "Analyzing image..."
                                 : "Analyzing \(imageDataList.count) images...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding()
                    } else {
                        if isNutritionLabel {
                            nutritionLabelBanner
                        }

                        if let facts = extractedNutritionFacts, !facts.isEmpty {
                            NutritionFactsCard(facts: facts)
                        }

                        VStack(alignment: .leading, spacing: 16) {
                            // Recognized Objects Section
                            if !recognizedObjects.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Detected Objects")
                                        .font(.headline)
                                    
                                    LazyVGrid(columns: [
                                        GridItem(.adaptive(minimum: 100))
                                    ], spacing: 8) {
                                        ForEach(recognizedObjects, id: \.self) { object in
                                            SuggestionChip(
                                                text: object,
                                                isSelected: selectedSuggestions.contains(object)
                                            ) {
                                                toggleSuggestion(object)
                                            }
                                        }
                                    }
                                }
                            }
                            
                            // Detected Text Section
                            if !recognizedText.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Detected Text")
                                        .font(.headline)
                                    
                                    LazyVGrid(columns: [
                                        GridItem(.adaptive(minimum: 120))
                                    ], spacing: 8) {
                                        ForEach(recognizedText, id: \.self) { text in
                                            SuggestionChip(
                                                text: text,
                                                isSelected: selectedSuggestions.contains(text)
                                            ) {
                                                toggleSuggestion(text)
                                            }
                                        }
                                    }
                                }
                            }
                            
                            // Detected Barcodes Section
                            if !detectedBarcodes.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Detected Barcodes")
                                        .font(.headline)
                                    
                                    ForEach(detectedBarcodes, id: \.self) { barcode in
                                        Button(action: {
                                            detectedBarcode = barcode
                                        }) {
                                            HStack {
                                                Image(systemName: "barcode")
                                                Text(barcode)
                                                    .font(.monospaced(.body)())
                                                Spacer()
                                                Image(systemName: "plus.circle.fill")
                                                    .foregroundColor(.green)
                                            }
                                            .padding()
                                            .background(Color.blue.opacity(0.1))
                                            .cornerRadius(8)
                                        }
                                        .buttonStyle(PlainButtonStyle())
                                    }
                                }
                            }
                            
                            // Preview of suggestions
                            if !selectedSuggestions.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Preview")
                                        .font(.headline)
                                    
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !generateItemName().isEmpty {
                                            HStack {
                                                Text("Suggested Name:")
                                                    .font(.subheadline)
                                                    .foregroundColor(.secondary)
                                                Text(generateItemName())
                                                    .font(.subheadline)
                                                    .fontWeight(.medium)
                                            }
                                        }
                                        
                                        if !generateNotes().isEmpty {
                                            HStack {
                                                Text("Additional Info:")
                                                    .font(.subheadline)
                                                    .foregroundColor(.secondary)
                                                Text(generateNotes())
                                                    .font(.subheadline)
                                            }
                                        }
                                    }
                                    .padding()
                                    .background(Color.green.opacity(0.1))
                                    .cornerRadius(8)
                                }
                            }
                        }
                    }
                    
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Smart Analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isNutritionLabel && selectedSuggestions.isEmpty ? "Done" : "Use Suggestions") {
                        applySuggestions()
                    }
                    // When OCR identifies the photo as a nutrition panel
                    // we suppress the panel-vocabulary chips, which often
                    // leaves nothing selectable. Keep the action enabled
                    // in that case so the user can still dismiss the
                    // sheet (and pick up any detected barcode) without
                    // being stranded.
                    .disabled(
                        !isNutritionLabel
                        && (selectedSuggestions.isEmpty || generateItemName().isEmpty)
                    )
                }
            }
        }
        .task {
            await analyzeImage()
        }
        .alert("Replace item name?", isPresented: Binding(
            get: { pendingNameReplacement != nil },
            set: { if !$0 { pendingNameReplacement = nil } }
        )) {
            Button("Keep Current", role: .cancel) {
                // Apply notes/barcode but preserve the existing name.
                applyNonNameSuggestions()
                pendingNameReplacement = nil
                dismiss()
            }
            Button("Replace") {
                if let newName = pendingNameReplacement {
                    suggestedName = newName
                }
                applyNonNameSuggestions()
                pendingNameReplacement = nil
                dismiss()
            }
        } message: {
            if let newName = pendingNameReplacement {
                Text("Change name from \"\(suggestedName)\" to \"\(newName)\"?")
            }
        }
    }
    
    /// Banner shown at the top of the results when OCR says this photo
    /// is a Nutrition Facts panel. Signals to the user that the panel
    /// terms were intentionally suppressed and tells them what to shoot
    /// instead for a useful name.
    private var nutritionLabelBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "leaf.fill")
                .foregroundColor(.green)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nutrition label detected")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("Panel terms like \"Calories\" and \"Sodium\" aren't shown — they're rarely the item's name. Photograph the front of the package for a better name suggestion.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if filteredPanelTermCount > 0 {
                    Text("Hidden \(filteredPanelTermCount) panel term\(filteredPanelTermCount == 1 ? "" : "s").")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(Color.green.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Result of analyzing one photo. Aggregated across the batch in
    /// `analyzeImage()` to produce the merged on-screen suggestions.
    private struct PerImageAnalysis {
        var objects: [String] = []
        var text: [String] = []
        var barcodes: [String] = []
        var looksLikePanel: Bool = false
        var rawLineCount: Int = 0
    }

    private func analyzePhoto(_ image: UIImage) async -> PerImageAnalysis {
        // Run the four passes concurrently per image. `raw` feeds the
        // panel detector — `text` is NLP-filtered and too lossy for that.
        async let objects = recognitionService.analyzeImage(image)
        async let text = recognitionService.recognizeText(in: image)
        async let raw = recognitionService.extractRawText(in: image)
        async let barcodes = recognitionService.detectBarcodes(in: image)

        let (objs, txt, rawLines, bcs) = await (objects, text, raw, barcodes)
        return PerImageAnalysis(
            objects: objs,
            text: txt.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
            barcodes: bcs,
            looksLikePanel: NutritionLabelParser.looksLikeNutritionLabel(in: rawLines),
            rawLineCount: rawLines.count
        )
    }

    private func analyzeImage() async {
        isAnalyzing = true

        let images = imageDataList.compactMap(UIImage.init(data:))
        guard !images.isEmpty else {
            isAnalyzing = false
            return
        }

        // Run per-image analysis in parallel. We collect all results
        // before merging so any single slow image doesn't serialize the
        // others.
        var results: [PerImageAnalysis] = []
        await withTaskGroup(of: PerImageAnalysis.self) { group in
            for image in images {
                group.addTask { await analyzePhoto(image) }
            }
            for await result in group {
                results.append(result)
            }
        }

        // Aggregate. Use ordered dedup (preserve first-seen ordering)
        // rather than Set, since chip order matters: the first object
        // chip becomes the suggested item name when the user picks it.
        var seenObjects = Set<String>()
        let mergedObjects = results.flatMap(\.objects).filter { o in
            seenObjects.insert(o).inserted
        }
        var seenText = Set<String>()
        let mergedText = results.flatMap(\.text).filter { t in
            seenText.insert(t).inserted
        }
        var seenBarcodes = Set<String>()
        let mergedBarcodes = results.flatMap(\.barcodes).filter { b in
            seenBarcodes.insert(b).inserted
        }
        let anyLooksLikePanel = results.contains(where: \.looksLikePanel)

        isNutritionLabel = anyLooksLikePanel

        if anyLooksLikePanel {
            // Drop panel chrome (Calories, Total Fat, etc.) — never useful
            // as item names — from chips, regardless of which photo they
            // came from.
            let filteredObjects = mergedObjects.filter {
                !NutritionLabelParser.isNutritionPanelTerm($0)
            }
            let filteredText = mergedText.filter {
                !NutritionLabelParser.isNutritionPanelTerm($0)
            }
            filteredPanelTermCount =
                (mergedObjects.count - filteredObjects.count) +
                (mergedText.count    - filteredText.count)
            recognizedObjects = filteredObjects
            recognizedText    = filteredText
        } else {
            filteredPanelTermCount = 0
            recognizedObjects = mergedObjects
            recognizedText    = mergedText
        }

        detectedBarcodes = mergedBarcodes

        isAnalyzing = false

        // Heavyweight nutrition extraction only on photos the cheap
        // detector flagged. We try them in order and stop at the first
        // image that actually parses non-empty facts — multiple food
        // photos with one label shot is the common shape.
        if anyLooksLikePanel {
            for (index, result) in results.enumerated() where result.looksLikePanel {
                let image = images[index]
                if let facts = await NutritionLabelRecognizer.recognize(in: image),
                   !facts.isEmpty {
                    extractedNutritionFacts = facts
                    break
                }
            }
        }
    }
    
    private func toggleSuggestion(_ suggestion: String) {
        if selectedSuggestions.contains(suggestion) {
            selectedSuggestions.remove(suggestion)
        } else {
            selectedSuggestions.insert(suggestion)
        }
    }
    
    private func generateItemName() -> String {
        let objectSuggestions = selectedSuggestions.intersection(Set(recognizedObjects))
        return objectSuggestions.first ?? ""
    }
    
    private func generateNotes() -> String {
        let textSuggestions = selectedSuggestions.intersection(Set(recognizedText))
        return textSuggestions.joined(separator: ", ")
    }
    
    private func applySuggestions() {
        let newName = generateItemName()

        // If the item already has a name and the suggested name would
        // change it, ask first. This is the "user added another photo to
        // an already-named item" path — silently overwriting was surprising.
        let existing = suggestedName.trimmingCharacters(in: .whitespaces)
        if !existing.isEmpty,
           !newName.isEmpty,
           newName != suggestedName {
            pendingNameReplacement = newName
            return
        }

        if !newName.isEmpty {
            suggestedName = newName
        }
        applyNonNameSuggestions()
        dismiss()
    }

    /// Applies notes and barcode suggestions without touching the name.
    /// Used both on the normal path and when the user declines a name
    /// replacement via the confirmation alert.
    private func applyNonNameSuggestions() {
        suggestedNotes = generateNotes()

        // Auto-select first barcode if available and not already set
        if detectedBarcode.isEmpty, let firstBarcode = detectedBarcodes.first {
            detectedBarcode = firstBarcode
        }

        // Hand parsed nutrition facts back to the parent so it can
        // assign them to the item on save. We forward only when we
        // actually have data — empty facts would just clutter the row.
        if let facts = extractedNutritionFacts, !facts.isEmpty {
            onNutritionFactsDetected?(facts)
        }
    }
}

struct SuggestionChip: View {
    let text: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.caption)
                    .fontWeight(.medium)
                    .lineLimit(1)
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.blue : Color.gray.opacity(0.2)
            )
            .foregroundColor(isSelected ? .white : .primary)
            .cornerRadius(16)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

#Preview {
    SmartPhotoAnalysisView(
        imageDataList: [],
        suggestedName: .constant(""),
        suggestedNotes: .constant(""),
        detectedBarcode: .constant("")
    )
}