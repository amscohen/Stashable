//
//  QuickAddItemView.swift
//  Inventory
//
//  The Quick Add flow — a 4-step state machine (.capture → .analyze
//  → .review → .duplicateCheck) for adding items with as little typing
//  as possible. Entry paths: photo, photo library, barcode scan, QR
//  scan. OCR, USDA lookup, and duplicate detection all run opportun-
//  istically and fill blanks.
//
//  This file is intentionally slim: it owns the state, the `body`
//  routing, and the outermost sheets. Step views live in
//  QuickAddItemView+Capture / +Analysis / +Review / +DuplicateCheck
//  as extensions. Behavior (analysis, scanning, save paths) lives in
//  QuickAddItemView+Methods. The state vars below are declared
//  `internal` (default) rather than `private` so those extensions in
//  separate files can see them.
//

import SwiftUI
import SwiftData
import UIKit
import AVFoundation
import Photos

struct QuickAddItemView: View {
    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) var dismiss

    let barcodeGenerator: any BarcodeGenerating

    @StateObject var recognitionService = ObjectRecognitionService()
    @Query(sort: \Item.name) var existingItems: [Item]
    @Query(sort: \Tag.name) var allTags: [Tag]

    @State var capturedImage: UIImage?
    @State var imageData: Data?
    @State var showingCamera = false
    @State var showingCameraUnavailableAlert = false
    @State var showingPhotoLibrary = false

    // Item details
    @State var itemName: String = ""
    @State var quantity: Int = 1
    @State var notes: String = ""
    @State var barcode: String = ""
    @State var dateAdded: Date = Date()

    // Analysis results
    @State var suggestedNames: [String] = []
    @State var detectedBarcodes: [String] = []
    @State var isAnalyzing = false
    @State var analysisComplete = false
    @State var imageQualityResult: ImageQualityResult?
    @State var showingPhotoGuide = false
    @State var suggestedTags: [Tag] = []

    // Bin assignment
    @State var selectedBin: Bin? = nil
    @State var binQuantity: Int = 1
    @State var showingBinPicker = false
    @Query(sort: \Bin.name) var availableBins: [Bin]

    // Nutrition
    @State var detectedNutritionFacts: NutritionFacts?

    // Product info
    @State var detectedPrice: Double?
    @State var detectedWeight: String?
    @State var itemPrice: String = ""
    @State var itemWeight: String = ""

    // Barcode / QR scan entry path
    @State var showingBarcodeScanner = false
    @State var showingQRScanner = false
    @State var enteredViaBarcodeScan = false
    @State var scannedQRCodeValue: String = ""

    // QR scan routing — when a QR is scanned, the review view exposes a
    // picker that lets the user say whether the code identifies a new
    // item or an instance of an existing one. The "existing instance"
    // path is the recovery flow for printed labels whose item disappeared.
    @State var qrTarget: QRTarget = .newItem
    @State var chosenExistingItem: Item?
    @State var showingExistingItemPicker = false

    // Container scan from the bin assignment area. Lets the user point
    // the camera at a bin's QR/identifier rather than tapping through
    // the picker.
    @State var showingContainerScanner = false
    @State var containerScanMessage: String?

    enum QRTarget: String, CaseIterable, Identifiable {
        case newItem = "New Item"
        case existingInstance = "Add to Existing"
        var id: String { rawValue }
    }

    /// Whichever code the user just scanned — the dedicated QR
    /// scanner populates `scannedQRCodeValue`, the general barcode
    /// scanner populates `barcode`. The routing chooser uses this so
    /// it shows up regardless of which entry path the user took.
    var scannedCodeForRouting: String {
        !scannedQRCodeValue.isEmpty ? scannedQRCodeValue : barcode
    }

    // Duplicate detection
    @State var potentialDuplicates: [DuplicateMatch] = []
    @State var selectedExistingItem: Item?

    // USDA nutrition lookup. Settings live in @AppStorage; the lookup
    // itself is async and reports progress via `usdaStatus`.
    @AppStorage("usdaAPIKey") var usdaAPIKey: String = ""
    @AppStorage("usdaAutoLookup") var usdaAutoLookup: Bool = true
    @State var usdaStatus: USDAStatus = .idle
    /// Last UPC we attempted a lookup for. Prevents repeat calls when
    /// the user toggles back and forth in the review view.
    @State var lastLookedUpUPC: String?
    /// Tags resolved from USDA's `brandedFoodCategory` on the most
    /// recent successful lookup. Attached to the item at save time
    /// (whether saving as a new item or merging into an existing one),
    /// independent of the `suggestedTags` heuristic used for duplicate
    /// detection — USDA's category is a manufacturer-reported signal,
    /// so we want it on the item regardless of how busy the suggestion
    /// list is.
    @State var usdaCategoryTags: [Tag] = []

    // Flow control
    @State var currentStep: AddItemStep = .capture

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
                case .capture:        cameraView
                case .analyze:        analysisView
                case .review:         reviewView
                case .duplicateCheck: duplicateCheckView
                }
            }
            .navigationTitle("Quick Add Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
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
            CameraView(selectedPhoto: Binding(
                get: { imageData },
                set: { newData in
                    if let data = newData {
                        imageData = data
                        capturedImage = UIImage(data: data)
                        currentStep = .analyze
                        showingCamera = false
                        Task { await analyzeImage() }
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
                        Task { await analyzeImage() }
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
}

#Preview {
    QuickAddItemView()
        .modelContainer(for: [Item.self, FoodItem.self, Bin.self, ItemBinStorage.self], inMemory: true)
}
