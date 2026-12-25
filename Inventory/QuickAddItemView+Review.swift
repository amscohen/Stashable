//
//  QuickAddItemView+Review.swift
//  Inventory
//
//  Third step of the Quick Add flow — the biggest one. The form
//  branches on QR-routing state:
//
//  - When the user scanned a QR and chose "Add to Existing", a compact
//    body collects just storage, date, and per-unit notes (the SKU
//    already has name / nutrition / photos).
//  - Otherwise the full new-item form, including photo retake, USDA
//    status banner, detected barcode suggestions, price/weight,
//    nutrition facts preview, and bin assignment.
//
//  Container-scan handling and the existing-item picker sheet live
//  here too because they're review-only surfaces.
//

import SwiftUI

extension QuickAddItemView {
    /// One-line status row reflecting the most recent USDA call. Hidden
    /// when idle so it doesn't add noise to the review form.
    @ViewBuilder
    var usdaStatusBanner: some View {
        switch controller.usdaStatus {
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
                    if !controller.usdaCategoryTags.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Will tag as:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(controller.usdaCategoryTags) { tag in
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
                            if let upc = controller.upcFromBarcode(controller.barcode) {
                                controller.lastLookedUpUPC = nil
                                Task { await lookupUSDA(for: upc) }
                            }
                        }
                        .font(.footnote)
                    }
                }
            }
        }
    }

    @ViewBuilder
    var reviewView: some View {
        @Bindable var controller = controller
        Form {
            if controller.enteredViaBarcodeScan && !controller.scannedCodeForRouting.isEmpty {
                qrTargetSection
            }

            if controller.qrTarget == .existingInstance && !controller.scannedCodeForRouting.isEmpty {
                existingInstanceReviewBody
            } else {
                newItemReviewBody
            }
        }
        .sheet(isPresented: $showingBinPicker) {
            BinPickerView(selectedBin: $controller.selectedBin, isPresented: $showingBinPicker)
        }
        .sheet(isPresented: $showingExistingItemPicker) {
            ExistingItemPickerSheet(
                items: Array(existingItems),
                selected: $controller.chosenExistingItem
            )
        }
        .fullScreenCover(isPresented: $showingContainerScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    controller.handleScannedContainer(code,
                                                      existingItems: Array(existingItems),
                                                      availableBins: Array(availableBins))
                    showingContainerScanner = false
                },
                onCancel: { showingContainerScanner = false }
            )
        }
        .alert("Container Scan", isPresented: Binding(
            get: { controller.containerScanMessage != nil },
            set: { if !$0 { controller.containerScanMessage = nil } }
        )) {
            Button("OK", role: .cancel) { controller.containerScanMessage = nil }
        } message: {
            Text(controller.containerScanMessage ?? "")
        }
    }

    @ViewBuilder
    var qrTargetSection: some View {
        @Bindable var controller = controller
        Section {
            Picker("This QR is a…", selection: $controller.qrTarget) {
                ForEach(QuickAddQRTarget.allCases) { target in
                    Text(target.rawValue).tag(target)
                }
            }
            .pickerStyle(.segmented)

            if controller.qrTarget == .existingInstance {
                Button {
                    showingExistingItemPicker = true
                } label: {
                    HStack {
                        if let item = controller.chosenExistingItem {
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
            Text(controller.scannedCodeForRouting)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    var existingInstanceReviewBody: some View {
        @Bindable var controller = controller
        Section("Storage") {
            HStack {
                Text("Storage")
                Spacer()
                if let bin = controller.selectedBin {
                    Button(bin.name) { showingBinPicker = true }
                        .foregroundColor(.blue)
                    Button {
                        controller.selectedBin = nil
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
                selection: $controller.dateAdded,
                displayedComponents: .date
            )
        }

        Section("Notes (this unit)") {
            TextField("Optional", text: $controller.notes, axis: .vertical)
                .lineLimit(2...4)
        }
    }

    @ViewBuilder
    var newItemReviewBody: some View {
        @Bindable var controller = controller
        Group {
            if !controller.enteredViaBarcodeScan {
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
                TextField("Item Name", text: $controller.itemName)
                    .onChange(of: controller.itemName) { _, newValue in
                        updateContextualTagSuggestions(for: newValue)
                    }

                if !controller.suggestedNames.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Suggestions from photo:")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        LazyVGrid(columns: [
                            GridItem(.adaptive(minimum: 100))
                        ], spacing: 8) {
                            ForEach(controller.suggestedNames, id: \.self) { suggestion in
                                Button(suggestion) {
                                    controller.itemName = suggestion
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                    }
                }

                Stepper("Quantity: \(controller.quantity)", value: $controller.quantity, in: 1...Int.max)

                DatePicker("Date Added",
                           selection: $controller.dateAdded,
                           displayedComponents: .date)

                TextField("Notes (Optional)", text: $controller.notes, axis: .vertical)
                    .lineLimit(2...4)

                if !controller.detectedBarcodes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Detected Barcode:")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        ForEach(controller.detectedBarcodes, id: \.self) { code in
                            Button(action: {
                                controller.barcode = code
                            }) {
                                HStack {
                                    Image(systemName: "barcode")
                                    Text(code)
                                        .font(.monospaced(.caption)())
                                    Spacer()
                                    if controller.barcode == code {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if !controller.barcode.isEmpty {
                    TextField("Barcode", text: $controller.barcode)
                        .font(.monospaced(.body)())
                }

                if !controller.scannedQRCodeValue.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("QR Code:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(controller.scannedQRCodeValue)
                            .font(.monospaced(.caption)())
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                HStack {
                    Text("Price")
                    Spacer()
                    TextField("e.g. 9.99", text: $controller.itemPrice)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }

                HStack {
                    Text("Weight")
                    Spacer()
                    TextField("e.g. 500g", text: $controller.itemWeight)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }
            }

            if let facts = controller.detectedNutritionFacts {
                Section("Nutrition Facts") {
                    NutritionFactsView(facts: facts)
                }
            }

            Section("Storage") {
                HStack {
                    Text("Storage")
                    Spacer()
                    if let bin = controller.selectedBin {
                        Button(bin.name) { showingBinPicker = true }
                            .foregroundColor(.blue)
                        Button {
                            controller.selectedBin = nil
                            controller.binQuantity = 1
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

                if controller.selectedBin != nil {
                    Stepper(
                        "Quantity in Storage: \(controller.binQuantity)",
                        value: $controller.binQuantity,
                        in: 1...max(1, controller.quantity)
                    )
                }
            }
        }
    }
}
