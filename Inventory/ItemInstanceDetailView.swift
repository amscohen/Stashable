//
//  ItemInstanceDetailView.swift
//  Inventory
//
//  Detail view for a single physical unit (`ItemInstance`). Reachable
//  from three places: scanning the unit's QR code, tapping a row in
//  `ItemDetailView`'s instances list, and tapping a row in
//  `BinDetailView`'s contents list. Because the entry point varies, the
//  view has to orient the user regardless of what's in the navigation
//  stack — it does that with two cards near the top:
//
//    - Item header card → `ItemDetailView` (always present)
//    - Location card    → `BinDetailView` (when bin != nil)
//
//  Both push onto the current stack via `NavigationLink`. Cross-tab
//  navigation from a scan is handled by `NotificationCenter` upstream
//  (`.navigateToInstance`); this view doesn't need to know about that.
//

import SwiftUI
import SwiftData

struct ItemInstanceDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var instance: ItemInstance

    @Query(sort: \Bin.name) private var availableBins: [Bin]

    @State private var priceText: String = ""
    @State private var measurementValueText: String = ""
    @State private var measurementUnitID: String = ""
    @State private var showingDeleteConfirm = false
    @State private var showingConsumeConfirm = false
    @State private var showingBinPicker = false
    @State private var showingPrint = false
    @State private var showingQRUpdateScanner = false

    /// True while a "Date Added changed — recompute expiration?" alert
    /// is pending. Drives the alert sheet below; cleared by either user
    /// action.
    @State private var showingRecomputeAlert = false
    /// Captures the formula's freshly-computed value at the moment
    /// `dateAdded` changes, so the alert message can quote it without
    /// a re-derivation race.
    @State private var pendingRecomputedExpiration: Date?

    var body: some View {
        Form {
            // MARK: Quick actions
            // Single prominent action — Consume is the destructive
            // operation that benefits most from being out of menus.
            // Print + Update QR live under the Identity section
            // alongside the QR value they act on, so they don't get
            // duplicated up here.
            Section {
                if instance.isActive {
                    Button {
                        showingConsumeConfirm = true
                    } label: {
                        Label("Consume", systemImage: "minus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                } else {
                    Button {
                        restore()
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.large)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)

            // MARK: Parent SKU
            Section {
                if let item = instance.item {
                    NavigationLink {
                        ItemDetailView(item: item)
                    } label: {
                        ItemHeaderRow(item: item)
                    }
                } else {
                    Text("Detached instance (no parent item)")
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("Item")
            }

            // MARK: Location
            Section {
                if let bin = instance.bin {
                    NavigationLink {
                        BinDetailView(bin: bin)
                    } label: {
                        BinLocationRow(bin: bin)
                    }
                } else {
                    HStack {
                        Image(systemName: "tray")
                            .foregroundColor(.secondary)
                        Text("Unallocated")
                            .foregroundColor(.secondary)
                    }
                }
                Button {
                    showingBinPicker = true
                } label: {
                    Label(instance.bin == nil ? "Place in storage" : "Move to different storage",
                          systemImage: "arrow.right.arrow.left")
                }
            } header: {
                Text("Storage")
            }

            // MARK: Identity / labeling
            Section {
                LabeledContent("QR Code") {
                    Text(instance.qrCode ?? "—")
                        .foregroundColor(instance.qrCode == nil ? .secondary : .primary)
                        .font(.system(.body, design: .monospaced))
                }

                Button {
                    showingPrint = true
                } label: {
                    Label("Print", systemImage: "printer")
                }

                Button {
                    showingQRUpdateScanner = true
                } label: {
                    Label("Update QR", systemImage: "qrcode.viewfinder")
                }
            } header: {
                Text("Identity")
            } footer: {
                if instance.qrCode == nil {
                    Text("Tap Print to mint a fresh code, or Update QR to scan a label you've already printed and use that code.")
                } else {
                    Text("Update QR replaces the current code with one you scan.")
                }
            }

            // MARK: Per-unit attributes
            Section {
                LabeledContent("Price") {
                    TextField("0.00", text: $priceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .onChange(of: priceText) { _, newValue in
                            instance.price = Double(newValue)
                        }
                }
                MeasurementEditor(
                    valueText: $measurementValueText,
                    unitIdentifier: $measurementUnitID,
                    onCommit: commitMeasurement
                )
                DatePicker("Date Added",
                           selection: $instance.dateAdded,
                           displayedComponents: .date)
                    .onChange(of: instance.dateAdded) { old, new in
                        let cal = Calendar.current
                        guard cal.startOfDay(for: old) != cal.startOfDay(for: new) else { return }
                        promptRecomputeIfDiverges()
                    }

                if instance.expirationDate != nil {
                    DatePicker(
                        "Expires",
                        selection: Binding(
                            get: { instance.expirationDate ?? Date() },
                            set: { instance.expirationDate = $0 }
                        ),
                        displayedComponents: .date
                    )

                    if instance.hasOverriddenExpiration,
                       let formula = instance.computedExpirationDate {
                        Button {
                            instance.expirationDate = formula
                        } label: {
                            Label(
                                "Reset to formula (\(formula, format: Date.FormatStyle(date: .abbreviated, time: .omitted)))",
                                systemImage: "arrow.uturn.backward"
                            )
                        }
                    }
                }
            } header: {
                Text("This Unit")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if instance.measurement == nil,
                       let def = instance.item?.defaultMeasurement {
                        Text("Measurement falls back to SKU default: \(def.value.formatted()) \(def.unitIdentifier)")
                    }
                    if let item = instance.item {
                        Text("Expires defaults to Date Added + Shelf Life (\(item.shelfLifeYears) year\(item.shelfLifeYears == 1 ? "" : "s")), but can be edited per-unit.")
                    }
                }
                .font(.footnote)
            }

            // MARK: Notes
            Section {
                TextEditor(text: $instance.notes)
                    .frame(minHeight: 80)
            } header: {
                Text("Notes")
            }

            // MARK: Delete
            Section {
                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Label("Delete this unit", systemImage: "trash")
                }
            }
        }
        .navigationTitle(instance.item?.name ?? "Instance")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: hydrateLocalState)
        .onChange(of: instance.isDeleted) { _, deleted in
            if deleted { dismiss() }
        }
        .alert(
            "Recompute Expiration?",
            isPresented: $showingRecomputeAlert,
            presenting: pendingRecomputedExpiration
        ) { newDate in
            Button("Update Expiration") {
                instance.expirationDate = newDate
            }
            Button("Keep Current", role: .cancel) { }
        } message: { newDate in
            if let current = instance.expirationDate {
                Text("Date Added changed. Expiration is currently \(current, format: Date.FormatStyle(date: .abbreviated, time: .omitted)). New formula value would be \(newDate, format: Date.FormatStyle(date: .abbreviated, time: .omitted)).")
            } else {
                Text("Set expiration to \(newDate, format: Date.FormatStyle(date: .abbreviated, time: .omitted))?")
            }
        }
        .sheet(isPresented: $showingBinPicker) {
            BinPickerSheet(currentBin: instance.bin) { newBin in
                InventoryMutations.move(instance, to: newBin, in: modelContext)
                showingBinPicker = false
            }
        }
        .sheet(isPresented: $showingPrint) {
            BarcodePrintView(
                contextInstance: instance,
                qrText: instance.qrCode ?? ""
            )
        }
        .fullScreenCover(isPresented: $showingQRUpdateScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    InventoryMutations.setQRCode(code, on: instance)
                    try? modelContext.save()
                    showingQRUpdateScanner = false
                },
                onCancel: { showingQRUpdateScanner = false }
            )
        }
        .alert("Delete this unit?", isPresented: $showingDeleteConfirm) {
            Button("Delete", role: .destructive) {
                InventoryMutations.remove(instance, in: modelContext)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes a single physical unit. Other units of the same item are not affected.")
        }
        .alert("Consume this unit?", isPresented: $showingConsumeConfirm) {
            Button("Consume", role: .destructive) { consume() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Marks this unit as used. The row stays in history; tap Restore from there to undo.")
        }
    }

    private func hydrateLocalState() {
        priceText = instance.price.map { String(format: "%.2f", $0) } ?? ""
        if let m = instance.measurement {
            measurementValueText = String(m.value)
            measurementUnitID = m.unitIdentifier
        } else if let def = instance.item?.defaultMeasurement {
            // Pre-fill from SKU default for the unit picker; only writes
            // when the user explicitly edits.
            measurementUnitID = def.unitIdentifier
        }
    }

    /// Decide whether to surface the "Recompute Expiration?" alert
    /// when `dateAdded` changes. Skip when the new formula matches
    /// the stored expiration (no change to offer) or when there's no
    /// stored expiration at all (nothing to compare against).
    private func promptRecomputeIfDiverges() {
        guard let formula = instance.computedExpirationDate else { return }
        if let current = instance.expirationDate {
            let cal = Calendar.current
            if cal.startOfDay(for: current) == cal.startOfDay(for: formula) {
                return
            }
        }
        pendingRecomputedExpiration = formula
        showingRecomputeAlert = true
    }

    /// One-tap "I used this unit." V5: soft-delete — flips status to
    /// `.consumed` and stamps `consumedDate` so the row stays around
    /// for historical analytics, but active-inventory totals
    /// (`Item.totalQuantity`, `Bin.totalItems`, the Items tab list)
    /// stop counting it.
    private func consume() {
        InventoryMutations.consume(instance, in: modelContext)
        try? modelContext.save()
        // Active-inventory views won't show this row anymore — pop the
        // detail view so the user lands somewhere meaningful.
        dismiss()
    }

    /// Inverse of `consume`. Reachable when the user opened a row from
    /// `ConsumedHistoryView` and decided the consume was a mistake.
    /// Stays on the detail screen so the user can verify the row is
    /// back to active before navigating away.
    private func restore() {
        InventoryMutations.unconsume(instance, in: modelContext)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func commitMeasurement() {
        let trimmed = measurementValueText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || measurementUnitID.isEmpty {
            instance.measurement = nil
            return
        }
        guard let value = Double(trimmed) else { return }
        instance.measurement = StashableMeasurement(
            value: value, unitIdentifier: measurementUnitID
        )
    }
}

// MARK: - Subviews

private struct ItemHeaderRow: View {
    let item: Item
    var body: some View {
        HStack(spacing: 12) {
            if let data = item.thumbnailPhoto, let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 44, height: 44)
                    .overlay(Image(systemName: "shippingbox").foregroundColor(.secondary))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.headline)
                Text("\(item.totalQuantity) total")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }
}

private struct BinLocationRow: View {
    let bin: Bin
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: bin.kind.iconName)
                .foregroundColor(.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(bin.name).font(.headline)
                if !bin.location.isEmpty {
                    Text(bin.location)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}

/// Reusable value+unit editor for SKU and per-unit measurements.
/// Used by both `ItemInstanceDetailView` (per-unit) and `ItemDetailView`
/// (SKU default).
struct MeasurementEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var valueText: String
    @Binding var unitIdentifier: String
    let onCommit: () -> Void

    @State private var unitsByDimension: [MeasurementDimension: [UnitRegistry.Resolved]] = [:]

    var body: some View {
        HStack {
            Text("Measurement")
            Spacer()
            TextField("0", text: $valueText)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 80)
                .onChange(of: valueText) { _, _ in onCommit() }
            Picker("", selection: $unitIdentifier) {
                Text("—").tag("")
                ForEach(MeasurementDimension.allCases) { dim in
                    if let units = unitsByDimension[dim], !units.isEmpty {
                        Section(dim.displayName) {
                            ForEach(units, id: \.identifier) { unit in
                                Text(unit.abbreviation).tag(unit.identifier)
                            }
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .onChange(of: unitIdentifier) { _, _ in onCommit() }
        }
        .onAppear {
            unitsByDimension = UnitRegistry.allByDimension(in: modelContext)
        }
    }
}

private struct BinPickerSheet: View {
    let currentBin: Bin?
    let onSelect: (Bin?) -> Void

    @Query(sort: \Bin.name) private var bins: [Bin]
    @Environment(\.dismiss) private var dismiss

    @State private var showingScanner = false
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            List {
                Button {
                    showingScanner = true
                } label: {
                    Label("Scan Storage Label", systemImage: "qrcode.viewfinder")
                }

                Button {
                    onSelect(nil)
                } label: {
                    HStack {
                        Image(systemName: "tray")
                        Text("Unallocated")
                        Spacer()
                        if currentBin == nil {
                            Image(systemName: "checkmark").foregroundColor(.accentColor)
                        }
                    }
                }
                ForEach(bins) { bin in
                    Button {
                        onSelect(bin)
                    } label: {
                        HStack {
                            Image(systemName: bin.kind.iconName)
                                .foregroundColor(.accentColor)
                                .frame(width: 24)
                            Text(bin.name)
                            Spacer()
                            if currentBin?.persistentModelID == bin.persistentModelID {
                                Image(systemName: "checkmark").foregroundColor(.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Storage")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $showingScanner) {
                BarcodeScannerFullView(
                    onBarcodeScanned: { code in
                        handleScannedStorage(code)
                        showingScanner = false
                    },
                    onCancel: { showingScanner = false }
                )
            }
            .alert("Scan", isPresented: Binding(
                get: { scanError != nil },
                set: { if !$0 { scanError = nil } }
            )) {
                Button("OK", role: .cancel) { scanError = nil }
            } message: {
                Text(scanError ?? "")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func handleScannedStorage(_ code: String) {
        switch BarcodeResolver.resolve(code, items: [], bins: bins) {
        case .bin(let bin):
            onSelect(bin)
        case .item, .instance:
            scanError = "That code is for an item, not a storage container."
        case .notFound:
            scanError = "No storage matches that code. Pick from the list."
        }
    }
}
