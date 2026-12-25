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
    @Query(sort: \Bin.name) var availableBins: [Bin]

    /// Draft state and decision logic. Keeping everything that isn't
    /// pure presentation here (not scattered @State) means the Quick
    /// Add flow is unit-testable: construct a controller, call the
    /// methods, assert the resulting state.
    @State var controller = QuickAddController()

    // Presentation-only state (sheet booleans, cached media, analysis
    // progress). None of this needs to be unit-testable; it belongs to
    // the SwiftUI runtime.
    @State var capturedImage: UIImage?
    @State var showingCamera = false
    @State var showingCameraUnavailableAlert = false
    @State var showingPhotoLibrary = false
    @State var showingPhotoGuide = false
    @State var showingBinPicker = false
    @State var showingExistingItemPicker = false
    @State var showingContainerScanner = false
    @State var showingBarcodeScanner = false
    @State var showingQRScanner = false

    @State var suggestedNames: [String] = []
    @State var detectedBarcodes: [String] = []
    @State var isAnalyzing = false
    @State var analysisComplete = false
    @State var imageQualityResult: ImageQualityResult?
    @State var selectedExistingItem: Item?

    // USDA settings come from @AppStorage; their values feed into the
    // lookup helper on the View. Status itself lives on the controller
    // so tests can assert it without a SwiftUI runtime.
    @AppStorage("usdaAPIKey") var usdaAPIKey: String = ""
    @AppStorage("usdaAutoLookup") var usdaAutoLookup: Bool = true

    init(barcodeGenerator: any BarcodeGenerating = BarcodeGenerator.shared) {
        self.barcodeGenerator = barcodeGenerator
    }

    var body: some View {
        NavigationView {
            VStack {
                switch controller.currentStep {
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
                    if controller.currentStep == .capture {
                        Button(action: { showingPhotoGuide = true }) {
                            Image(systemName: "questionmark.circle")
                        }
                    }
                }

                if controller.currentStep == .review {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Save") { saveFromReview() }
                            .disabled(controller.saveDisabled)
                    }
                }
            }
        }
        .sheet(isPresented: $showingCamera) {
            CameraView(selectedPhoto: Binding(
                get: { controller.imageData },
                set: { newData in
                    if let data = newData {
                        controller.imageData = data
                        capturedImage = UIImage(data: data)
                        controller.currentStep = .analyze
                        showingCamera = false
                        Task { await analyzeImage() }
                    }
                }
            ))
        }
        .sheet(isPresented: $showingPhotoLibrary) {
            EnhancedPhotoLibraryPicker(selectedPhoto: Binding(
                get: { controller.imageData },
                set: { newData in
                    if let data = newData {
                        controller.imageData = data
                        capturedImage = UIImage(data: data)
                        controller.currentStep = .analyze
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
                let outcome = controller.handleScannedBarcode(code, existingItems: Array(existingItems))
                if case .newCode(let upc?) = outcome {
                    Task { await lookupUSDA(for: upc) }
                }
            } onCancel: {
                showingBarcodeScanner = false
            }
        }
        .fullScreenCover(isPresented: $showingQRScanner) {
            BarcodeScannerSheet(limitToQR: true) { code in
                showingQRScanner = false
                controller.handleScannedQRCode(code)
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

    /// View-side Save dispatch. Forwards the pieces the controller
    /// needs (modelContext, barcodeGenerator, dismissal callback).
    func saveFromReview() {
        controller.saveFromReview(
            existingItems: Array(existingItems),
            modelContext: modelContext,
            barcodeGenerator: barcodeGenerator,
            onFinish: { dismiss() }
        )
    }
}

#Preview {
    QuickAddItemView()
        .modelContainer(for: [Item.self, FoodItem.self, Bin.self, ItemBinStorage.self], inMemory: true)
}
