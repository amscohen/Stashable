//
//  QuickAddItemView.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import SwiftData
import Combine
import UIKit
import AVFoundation
import Photos

struct QuickAddItemView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let barcodeGenerator: any BarcodeGenerating

    @StateObject private var recognitionService = ObjectRecognitionService()
    @Query(sort: \Item.name) private var existingItems: [Item]
    @Query(sort: \Tag.name) private var allTags: [Tag]
    
    @State private var capturedImage: UIImage?
    @State private var imageData: Data?
    @State private var showingCamera = false
    @State private var showingCameraUnavailableAlert = false
    @State private var showingPhotoLibrary = false
    
    // Item details
    @State private var itemName: String = ""
    @State private var quantity: Int = 1
    @State private var notes: String = ""
    @State private var barcode: String = ""
    @State private var dateAdded: Date = Date()
    
    // Analysis results
    @State private var suggestedNames: [String] = []
    @State private var detectedBarcodes: [String] = []
    @State private var isAnalyzing = false
    @State private var analysisComplete = false
    @State private var imageQualityResult: ImageQualityResult?
    @State private var showingPhotoGuide = false
    @State private var suggestedTags: [Tag] = []
    
    // Bin assignment
    @State private var selectedBin: Bin? = nil
    @State private var binQuantity: Int = 1
    @State private var showingBinPicker = false
    @Query(sort: \Bin.name) private var availableBins: [Bin]

    // Nutrition
    @State private var detectedNutritionFacts: NutritionFacts?

    // Product info
    @State private var detectedPrice: Double?
    @State private var detectedWeight: String?
    @State private var itemPrice: String = ""
    @State private var itemWeight: String = ""

    // Barcode / QR scan entry path
    @State private var showingBarcodeScanner = false
    @State private var showingQRScanner = false
    @State private var enteredViaBarcodeScan = false
    @State private var scannedQRCodeValue: String = ""

    // QR scan routing — when a QR is scanned, the review view exposes a
    // picker that lets the user say whether the code identifies a new
    // item or an instance of an existing one. The "existing instance"
    // path is the recovery flow for printed labels whose item disappeared.
    @State private var qrTarget: QRTarget = .newItem
    @State private var chosenExistingItem: Item?
    @State private var showingExistingItemPicker = false

    // Container scan from the bin assignment area. Lets the user point
    // the camera at a bin's QR/identifier rather than tapping through
    // the picker.
    @State private var showingContainerScanner = false
    @State private var containerScanMessage: String?

    enum QRTarget: String, CaseIterable, Identifiable {
        case newItem = "New Item"
        case existingInstance = "Add to Existing"
        var id: String { rawValue }
    }

    /// Whichever code the user just scanned — the dedicated QR
    /// scanner populates `scannedQRCodeValue`, the general barcode
    /// scanner populates `barcode`. The routing chooser uses this so
    /// it shows up regardless of which entry path the user took.
    private var scannedCodeForRouting: String {
        !scannedQRCodeValue.isEmpty ? scannedQRCodeValue : barcode
    }

    // Duplicate detection
    @State private var potentialDuplicates: [DuplicateMatch] = []
    @State private var selectedExistingItem: Item?

    // USDA nutrition lookup. Settings live in @AppStorage; the lookup
    // itself is async and reports progress via `usdaStatus`.
    @AppStorage("usdaAPIKey") private var usdaAPIKey: String = ""
    @AppStorage("usdaAutoLookup") private var usdaAutoLookup: Bool = true
    @State private var usdaStatus: USDAStatus = .idle
    /// Last UPC we attempted a lookup for. Prevents repeat calls when
    /// the user toggles back and forth in the review view.
    @State private var lastLookedUpUPC: String?
    /// Tags resolved from USDA's `brandedFoodCategory` on the most
    /// recent successful lookup. Attached to the item at save time
    /// (whether saving as a new item or merging into an existing one),
    /// independent of the `suggestedTags` heuristic used for duplicate
    /// detection — USDA's category is a manufacturer-reported signal,
    /// so we want it on the item regardless of how busy the suggestion
    /// list is.
    @State private var usdaCategoryTags: [Tag] = []
    
    // Flow control
    @State private var currentStep: AddItemStep = .capture
    
    enum AddItemStep {
        case capture
        case analyze
        case review
        case duplicateCheck
    }

    init(barcodeGenerator: any BarcodeGenerating = BarcodeGenerator.shared) {
        self.barcodeGenerator = barcodeGenerator
    }

    var body: some View {
        NavigationView {
            VStack {
                switch currentStep {
                case .capture:
                    cameraView
                case .analyze:
                    analysisView
                case .review:
                    reviewView
                case .duplicateCheck:
                    duplicateCheckView
                }
            }
            .navigationTitle("Quick Add Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    if currentStep == .capture {
                        Button(action: { showingPhotoGuide = true }) {
                            Image(systemName: "questionmark.circle")
                        }
                    }
                }
                
                if currentStep == .review {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Save") {
                            saveFromReview()
                        }
                        .disabled(saveDisabled)
                    }
                }
            }
        }
        .sheet(isPresented: $showingCamera) {
            DirectImagePicker(selectedPhoto: Binding(
                get: { imageData },
                set: { newData in
                    if let data = newData {
                        imageData = data
                        capturedImage = UIImage(data: data)
                        currentStep = .analyze
                        showingCamera = false
                        Task {
                            await analyzeImage()
                        }
                    }
                }
            ))
        }
        .sheet(isPresented: $showingPhotoLibrary) {
            EnhancedPhotoLibraryPicker(selectedPhoto: Binding(
                get: { imageData },
                set: { newData in
                    if let data = newData {
                        imageData = data
                        capturedImage = UIImage(data: data)
                        currentStep = .analyze
                        showingPhotoLibrary = false
                        Task {
                            await analyzeImage()
                        }
                    }
                }
            ))
        }
        .sheet(isPresented: $showingPhotoGuide) {
            PhotoGuideView()
        }
        .fullScreenCover(isPresented: $showingBarcodeScanner) {
            BarcodeScannerSheet { code in
                showingBarcodeScanner = false
                handleScannedBarcode(code)
            } onCancel: {
                showingBarcodeScanner = false
            }
        }
        .fullScreenCover(isPresented: $showingQRScanner) {
            BarcodeScannerSheet(limitToQR: true) { code in
                showingQRScanner = false
                handleScannedQRCode(code)
            } onCancel: {
                showingQRScanner = false
            }
        }
        .alert("Camera Unavailable", isPresented: $showingCameraUnavailableAlert) {
            Button("OK") { }
        } message: {
            Text("Camera is not available on this device or in the simulator. You can still add items manually.")
        }
    }
    
    // MARK: - Camera View
    private var cameraView: some View {
        VStack(spacing: 20) {
            Spacer()
            
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 80))
                .foregroundColor(.blue)
            
            Text("Add a Photo")
                .font(.title2)
                .fontWeight(.semibold)
            
            Text("Take a picture or select from your photo library to add to your inventory")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            
            VStack(spacing: 12) {
                Button("Take Photo") {
                    // Open camera directly
                    switch AVCaptureDevice.authorizationStatus(for: .video) {
                    case .authorized:
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showingCamera = true
                        } else {
                            requestPhotoLibraryAccess() // Use new method
                        }
                    case .notDetermined:
                        AVCaptureDevice.requestAccess(for: .video) { granted in
                            DispatchQueue.main.async {
                                if granted && UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    showingCamera = true
                                } else {
                                    requestPhotoLibraryAccess() // Use new method
                                }
                            }
                        }
                    default:
                        requestPhotoLibraryAccess() // Use new method
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Choose from Library") {
                    requestPhotoLibraryAccess()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button("Scan Barcode") {
                    showingBarcodeScanner = true
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button("Scan QR Code") {
                    showingQRScanner = true
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            
            Spacer()
        }
    }
    
    // MARK: - Analysis View
    private var analysisView: some View {
        VStack(spacing: 20) {
            if let image = capturedImage {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            
            VStack(spacing: 12) {
                ProgressView()
                    .scaleEffect(1.2)
                
                Text("Analyzing Image...")
                    .font(.headline)
                
                Text("Detecting objects, text, and barcodes")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            
            // Show quality feedback if available
            if let qualityResult = imageQualityResult {
                QualityFeedbackView(result: qualityResult)
            }
            
            Spacer()
        }
        .padding()
        .onAppear {
            if let image = capturedImage {
                Task {
                    await analyzeImageWithQuality(image)
                }
            }
        }
    }
    
    // MARK: - Review View
    /// One-line status row reflecting the most recent USDA call. Hidden
    /// when idle so it doesn't add noise to the review form.
    @ViewBuilder
    private var usdaStatusBanner: some View {
        switch usdaStatus {
        case .idle:
            EmptyView()
        case .looking:
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking up nutrition from USDA…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        case .filled:
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("Filled from USDA FoodData Central. Edit anything before saving.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !usdaCategoryTags.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Will tag as:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(usdaCategoryTags) { tag in
                                    TagPill(tag: tag)
                                }
                            }
                        }
                    } else {
                        Text("No category in USDA's record — no tag added.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .noMatch:
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                    Text("No USDA match for this barcode — fill in the fields manually.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        case .error(let message):
            Section {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message)
                            .font(.footnote)
                        Button("Retry USDA lookup") {
                            if let upc = upcFromBarcode(barcode) {
                                lastLookedUpUPC = nil
                                Task { await lookupUSDA(for: upc) }
                            }
                        }
                        .font(.footnote)
                    }
                }
            }
        }
    }

    private var reviewView: some View {
        Form {
            // QR routing — show whenever we got here via a scan
            // (either the QR scanner or the general barcode scanner)
            // so the user can decide whether the code identifies a
            // new SKU or a new instance of an existing one.
            if enteredViaBarcodeScan && !scannedCodeForRouting.isEmpty {
                qrTargetSection
            }

            if qrTarget == .existingInstance && !scannedCodeForRouting.isEmpty {
                existingInstanceReviewBody
            } else {
                newItemReviewBody
            }
        }
        .sheet(isPresented: $showingBinPicker) {
            BinPickerView(selectedBin: $selectedBin, isPresented: $showingBinPicker)
        }
        .sheet(isPresented: $showingExistingItemPicker) {
            ExistingItemPickerSheet(
                items: Array(existingItems),
                selected: $chosenExistingItem
            )
        }
        .fullScreenCover(isPresented: $showingContainerScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    handleScannedContainer(code)
                    showingContainerScanner = false
                },
                onCancel: { showingContainerScanner = false }
            )
        }
        .alert("Container Scan", isPresented: Binding(
            get: { containerScanMessage != nil },
            set: { if !$0 { containerScanMessage = nil } }
        )) {
            Button("OK", role: .cancel) { containerScanMessage = nil }
        } message: {
            Text(containerScanMessage ?? "")
        }
    }

    /// Top-of-review picker letting the user say whether the scanned
    /// QR is for a brand-new item or for a new instance of an item
    /// they already have. The latter is the recovery path after a
    /// data-loss event — printed labels survive on shelves even if
    /// the database doesn't.
    @ViewBuilder
    private var qrTargetSection: some View {
        Section {
            Picker("This QR is a…", selection: $qrTarget) {
                ForEach(QRTarget.allCases) { target in
                    Text(target.rawValue).tag(target)
                }
            }
            .pickerStyle(.segmented)

            if qrTarget == .existingInstance {
                Button {
                    showingExistingItemPicker = true
                } label: {
                    HStack {
                        if let item = chosenExistingItem {
                            if let data = item.thumbnailPhoto, let img = UIImage(data: data) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 32, height: 32)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            } else {
                                Image(systemName: "shippingbox")
                                    .frame(width: 32, height: 32)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                Text("Tap to change").font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Image(systemName: "magnifyingglass")
                            Text("Pick existing item…")
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Scanned Code")
        } footer: {
            Text(scannedCodeForRouting)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    /// Compact review for the "instance of existing item" path. The
    /// existing item already has name / nutrition / photos — we only
    /// need bin placement and optional per-instance notes.
    @ViewBuilder
    private var existingInstanceReviewBody: some View {
        Section("Storage") {
            HStack {
                Text("Storage")
                Spacer()
                if let bin = selectedBin {
                    Button(bin.name) { showingBinPicker = true }
                        .foregroundColor(.blue)
                    Button {
                        selectedBin = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button("Select Storage") { showingBinPicker = true }
                        .foregroundColor(.blue)
                }
            }
            Button {
                showingContainerScanner = true
            } label: {
                Label("Scan Storage Label", systemImage: "qrcode.viewfinder")
            }
        }

        Section("Date") {
            DatePicker(
                "Date Added",
                selection: $dateAdded,
                displayedComponents: .date
            )
        }

        Section("Notes (this unit)") {
            TextField("Optional", text: $notes, axis: .vertical)
                .lineLimit(2...4)
        }
    }

    /// The original review body — for new items / non-QR-scan flows.
    @ViewBuilder
    private var newItemReviewBody: some View {
        Group {
            if !enteredViaBarcodeScan {
                Section("Photo") {
                    if let image = capturedImage {
                        HStack {
                            Spacer()
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Spacer()
                        }
                    }

                    Button("Retake Photo") {
                        retakePhoto()
                    }
                    .foregroundColor(.blue)
                }
            }
            
            usdaStatusBanner

            Section("Item Details") {
                TextField("Item Name", text: $itemName)
                    .onChange(of: itemName) { oldValue, newValue in
                        updateContextualTagSuggestions(for: newValue)
                    }
                
                if !suggestedNames.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Suggestions from photo:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        LazyVGrid(columns: [
                            GridItem(.adaptive(minimum: 100))
                        ], spacing: 8) {
                            ForEach(suggestedNames, id: \.self) { suggestion in
                                Button(suggestion) {
                                    itemName = suggestion
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                    }
                }
                
                Stepper("Quantity: \(quantity)", value: $quantity, in: 1...Int.max)

                DatePicker("Date Added",
                           selection: $dateAdded,
                           displayedComponents: .date)

                TextField("Notes (Optional)", text: $notes, axis: .vertical)
                    .lineLimit(2...4)
                
                if !detectedBarcodes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Detected Barcode:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        ForEach(detectedBarcodes, id: \.self) { code in
                            Button(action: {
                                barcode = code
                            }) {
                                HStack {
                                    Image(systemName: "barcode")
                                    Text(code)
                                        .font(.monospaced(.caption)())
                                    Spacer()
                                    if barcode == code {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if !barcode.isEmpty {
                    TextField("Barcode", text: $barcode)
                        .font(.monospaced(.body)())
                }

                if !scannedQRCodeValue.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("QR Code:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(scannedQRCodeValue)
                            .font(.monospaced(.caption)())
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                HStack {
                    Text("Price")
                    Spacer()
                    TextField("e.g. 9.99", text: $itemPrice)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }

                HStack {
                    Text("Weight")
                    Spacer()
                    TextField("e.g. 500g", text: $itemWeight)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }
            }

            if let facts = detectedNutritionFacts {
                Section("Nutrition Facts") {
                    NutritionFactsView(facts: facts)
                }
            }

            Section("Storage") {
                HStack {
                    Text("Storage")
                    Spacer()
                    if let bin = selectedBin {
                        Button(bin.name) { showingBinPicker = true }
                            .foregroundColor(.blue)
                        Button {
                            selectedBin = nil
                            binQuantity = 1
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button("Select Storage") { showingBinPicker = true }
                            .foregroundColor(.blue)
                    }
                }

                Button {
                    showingContainerScanner = true
                } label: {
                    Label("Scan Storage Label", systemImage: "qrcode.viewfinder")
                }

                if selectedBin != nil {
                    Stepper(
                        "Quantity in Storage: \(binQuantity)",
                        value: $binQuantity,
                        in: 1...max(1, quantity)
                    )
                }
            }
        }
    }

    // MARK: - Duplicate Check View
    private var duplicateCheckView: some View {
        VStack(spacing: 20) {
            Text("Possible Duplicate")
                .font(.title2)
                .fontWeight(.semibold)

            if let top = potentialDuplicates.first {
                Text("This may already be in your inventory. Top match confidence: \(top.confidence.label).")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(potentialDuplicates) { match in
                        DuplicateItemRow(
                            match: match,
                            isSelected: selectedExistingItem?.id == match.item.id
                        ) {
                            selectedExistingItem = match.item
                            mergeWithExistingItem(match.item)
                        }
                    }
                }
                .padding()
            }

            VStack(spacing: 8) {
                Button("Add as New Item Anyway") {
                    saveAsNewItem()
                }
                .buttonStyle(.borderedProminent)

                Button("Cancel") {
                    currentStep = .review
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding()
    }
    
    // MARK: - Methods
    private func analyzeImageWithQuality(_ image: UIImage) async {
        isAnalyzing = true
        
        // Analyze image quality first
        imageQualityResult = recognitionService.analyzeImageQuality(image)
        
        // Run enhanced analysis. OCR text recognition is handled by the
        // dedicated product-info / barcode / nutrition passes below, so we
        // don't kick off a separate `recognizeText` task here.
        async let objects = recognitionService.analyzeImage(image)
        async let barcodes = recognitionService.detectBarcodes(in: image)
        async let nutrition = recognitionService.detectNutritionFacts(in: image)
        async let productInfo = recognitionService.detectProductInfo(in: image)

        // Get smart suggestions based on existing items
        let recognizedObjects = await objects
        let smartSuggestions = recognitionService.getSmartSuggestions(
            recognizedObjects: recognizedObjects,
            userItems: Array(existingItems)
        )
        
        // Combine results
        suggestedNames = Array(Set(smartSuggestions)).prefix(8).map { $0 }
        detectedBarcodes = await barcodes
        
        // Get suggested tags based on recognized objects and item name
        if let firstObject = recognizedObjects.first {
            suggestedTags = recognitionService.getSuggestedTags(firstObject, allTags: Array(allTags))
        }
        
        // Also get contextual suggestions based on item name if available
        if !itemName.isEmpty {
            let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: itemName)
            let contextualTags = contextualSuggestionNames.compactMap { tagName in
                allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
            }
            
            // Combine with existing suggestions, avoiding duplicates
            let combinedTags = Array(Set(suggestedTags + contextualTags))
            suggestedTags = Array(combinedTags.prefix(5))
        }
        
        // Auto-fill if we have good suggestions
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
    
    private func analyzeImage() async {
        guard let image = capturedImage else { return }
        await analyzeImageWithQuality(image)
    }
    
    private func cleanSuggestion(_ suggestion: String) -> String {
        return suggestion
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .capitalized
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }
    
    private func retakePhoto() {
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
    
    private func handleScannedBarcode(_ code: String) {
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
    private func upcFromBarcode(_ code: String) -> String? {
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
    private func lookupUSDA(for upc: String) async {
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

    private func nameFromBarcode(_ code: String) -> String {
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

    private func handleScannedQRCode(_ code: String) {
        enteredViaBarcodeScan = true
        scannedQRCodeValue = code
        // Leave barcode empty — saveAsNewItem will auto-generate a proper inventory barcode
        itemName = nameFromQRCode(code)
        currentStep = .review
    }

    private func nameFromQRCode(_ code: String) -> String {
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
    private var saveDisabled: Bool {
        if qrTarget == .existingInstance && !scannedCodeForRouting.isEmpty {
            return chosenExistingItem == nil
        }
        return itemName.isEmpty && detectedNutritionFacts == nil
    }

    /// Save dispatch — forks based on whether the user is recording a
    /// new item or attaching the scanned code to an existing item's
    /// new instance. The instance path skips duplicate detection (the
    /// user already chose the parent item explicitly).
    private func saveFromReview() {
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
    private func saveAsInstanceOfExisting(_ existing: Item, code: String) {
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
    private func handleScannedContainer(_ code: String) {
        switch BarcodeResolver.resolve(code, items: existingItems, bins: availableBins) {
        case .bin(let bin):
            selectedBin = bin
        case .item, .instance:
            containerScanMessage = "That code is for an item, not a container. Try a bin label."
        case .notFound:
            containerScanMessage = "No container found for that code. Use Select Bin to pick one or create a new bin."
        }
    }

    private func checkForDuplicates() {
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
    
    private func mergeWithExistingItem(_ existingItem: Item) {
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

        // Add the new photo to the existing item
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

    private func saveAsNewItem() {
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
    
    private func updateContextualTagSuggestions(for itemName: String) {
        guard !itemName.isEmpty else {
            // Reset to original suggestions if name is empty
            return
        }
        
        // Get contextual suggestions based on the item name
        let contextualSuggestionNames = TagSuggestionEngine.suggestTags(for: itemName)
        
        // Find existing tags that match
        let contextualTags = contextualSuggestionNames.compactMap { tagName in
            allTags.first { $0.name.localizedCaseInsensitiveContains(tagName) }
        }
        
        // Create missing tags and combine with existing ones
        let missingTagNames = contextualSuggestionNames.filter { suggestedName in
            !allTags.contains { $0.name.localizedCaseInsensitiveContains(suggestedName) }
        }
        
        let newTags = Tag.findOrCreateTags(named: missingTagNames, in: modelContext)
        
        // Update suggested tags
        let combinedTags = Array(Set(suggestedTags + contextualTags + newTags))
        suggestedTags = Array(combinedTags.prefix(5))
    }
    
    private func requestPhotoLibraryAccess() {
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
                        // Handle denied case - could show an alert
                        print("Photo library access denied")
                    }
                }
            }
            
        case .denied, .restricted:
            // Could show an alert directing user to Settings
            print("Photo library access was previously denied. Please enable in Settings.")
            
        @unknown default:
            print("Unknown photo library authorization status")
        }
    }
}

// MARK: - Supporting Views

struct DuplicateItemRow: View {
    let match: DuplicateMatch
    let isSelected: Bool
    /// Invoked when the user confirms this is the same item. The parent
    /// is expected to perform the merge and dismiss the add flow.
    let onTap: () -> Void

    private var item: Item { match.item }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                if let firstPhoto = item.thumbnailPhoto,
                   let uiImage = UIImage(data: firstPhoto) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 60, height: 60)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundColor(.secondary)
                        }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.name)
                            .font(.headline)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer()
                        confidenceBadge
                    }

                    Text("Current quantity: \(item.totalQuantity)")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let barcode = item.barcode, !barcode.isEmpty {
                        Text("Barcode: \(barcode)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    if !match.reasons.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(match.reasons, id: \.self) { reason in
                                HStack(alignment: .top, spacing: 4) {
                                    Text("•")
                                    Text(reason)
                                }
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.blue)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.blue : Color.gray.opacity(0.3), lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var confidenceBadge: some View {
        Text(match.confidence.label)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(match.confidence.tint.opacity(0.2))
            .foregroundColor(match.confidence.tint)
            .clipShape(Capsule())
    }
}

// MARK: - Direct Camera Implementation
struct DirectImagePicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    @State private var flashMode: AVCaptureDevice.FlashMode = .auto
    
    func makeUIViewController(context: Context) -> FlashCameraViewController {
        let controller = FlashCameraViewController()
        controller.selectedPhoto = $selectedPhoto
        controller.onDismiss = { dismiss() }
        controller.flashMode = flashMode
        return controller
    }
    
    func updateUIViewController(_ uiViewController: FlashCameraViewController, context: Context) {
        uiViewController.flashMode = flashMode
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject {
        let parent: DirectImagePicker
        
        init(_ parent: DirectImagePicker) {
            self.parent = parent
        }
    }
}

struct QualityFeedbackView: View {
    let result: ImageQualityResult
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: result.score > 0.7 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(result.score > 0.7 ? .green : .orange)
                
                Text("Image Quality: \(qualityText)")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            
            if !result.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(result.suggestions.prefix(2), id: \.self) { suggestion in
                        HStack(alignment: .top) {
                            Text("•")
                                .foregroundColor(.secondary)
                            Text(suggestion)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.systemGray6))
        )
    }
    
    private var qualityText: String {
        switch result.score {
        case 0.8...1.0:
            return "Excellent"
        case 0.6..<0.8:
            return "Good"
        case 0.4..<0.6:
            return "Fair"
        default:
            return "Poor"
        }
    }
}

// MARK: - Enhanced Photo Library Picker with Better Error Handling
struct EnhancedPhotoLibraryPicker: UIViewControllerRepresentable {
    @Binding var selectedPhoto: Data?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .photoLibrary
        picker.allowsEditing = false
        
        // Configure for better reliability
        picker.mediaTypes = ["public.image"]
        picker.modalPresentationStyle = .fullScreen
        
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
        // No updates needed
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: EnhancedPhotoLibraryPicker
        
        init(_ parent: EnhancedPhotoLibraryPicker) {
            self.parent = parent
        }
        
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            
            if let image = info[.originalImage] as? UIImage {
                // Compress and convert to data
                let compressionQuality: CGFloat = 0.8
                if let imageData = image.jpegData(compressionQuality: compressionQuality) {
                    DispatchQueue.main.async {
                        self.parent.selectedPhoto = imageData
                    }
                }
            }
            
            DispatchQueue.main.async {
                self.parent.dismiss()
            }
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            DispatchQueue.main.async {
                self.parent.dismiss()
            }
        }
    }
}

// MARK: - Barcode Scanner Sheet Wrapper

struct BarcodeScannerSheet: View {
    var limitToQR: Bool = false
    let onScanned: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarcodeScannerFullView(onBarcodeScanned: onScanned, limitToQR: limitToQR)
                .ignoresSafeArea()

            Button("Cancel") {
                onCancel()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .padding(.top, 16)
            .padding(.leading, 16)
        }
    }
}

#Preview {
    QuickAddItemView()
        .modelContainer(for: [Item.self, FoodItem.self, Bin.self, ItemBinStorage.self], inMemory: true)
}

// MARK: - Existing item picker

/// Searchable list of existing `Item`s. Used by the Quick Add review
/// when the user routes a scanned QR to "Add to Existing" — they need
/// to choose which SKU the new instance belongs to.
struct ExistingItemPickerSheet: View {
    let items: [Item]
    @Binding var selected: Item?

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""

    private var filtered: [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || ($0.barcode?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || ($0.qrCode?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { item in
                Button {
                    selected = item
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        if let data = item.thumbnailPhoto, let img = UIImage(data: data) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.gray.opacity(0.2))
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Image(systemName: "shippingbox")
                                        .foregroundStyle(.secondary)
                                )
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.body)
                            if item.totalQuantity > 0 {
                                Text("\(item.totalQuantity) on hand")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if selected?.persistentModelID == item.persistentModelID {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .searchable(text: $query, prompt: "Item name, barcode, or QR")
            .navigationTitle("Pick Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}