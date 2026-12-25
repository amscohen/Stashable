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

    @ViewBuilder
    var reviewView: some View {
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
    var qrTargetSection: some View {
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
    var existingInstanceReviewBody: some View {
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
    var newItemReviewBody: some View {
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
}
