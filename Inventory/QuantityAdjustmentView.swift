//
//  QuantityAdjustmentView.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI
import SwiftData

struct QuantityAdjustmentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Bin.name) private var allBins: [Bin]

    let item: Item
    let onQuantityChange: (() -> Void)?

    @State private var showingZeroQuantityAlert = false

    /// Date to stamp on any quantity *increases* made in this session.
    /// Defaults to today; the user can override before adjusting.
    /// Decrements don't touch the existing `dateAdded` values.
    @State private var adjustmentDate: Date = Date()

    /// When non-nil, presents `BarcodePrintView` for per-instance
    /// (item-in-bin) label printing.
    @State private var binToPrint: Bin?

    init(item: Item, onQuantityChange: (() -> Void)? = nil) {
        self.item = item
        self.onQuantityChange = onQuantityChange
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section("Item") {
                    HStack {
                        Text("Name")
                        Spacer()
                        Text(item.name)
                            .foregroundColor(.secondary)
                    }
                }
                
                Section("Date of Addition") {
                    DatePicker("Date",
                               selection: $adjustmentDate,
                               displayedComponents: .date)
                    Text("Applied when you increase a quantity below. Decreasing a quantity doesn't change existing dates.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Quantity Management") {
                    Stepper("Unallocated: \(item.unallocatedInstanceCount)", value: Binding(
                        get: { item.unallocatedInstanceCount },
                        set: { newValue in
                            updateUnallocatedQuantity(to: newValue)
                        }
                    ), in: 0...Int.max)

                    let occupied = occupiedBinGroups
                    ForEach(occupied, id: \.bin.persistentModelID) { group in
                        occupiedBinRow(bin: group.bin, count: group.count)
                    }
                }

                let occupiedIDs = Set(occupiedBinGroups.map(\.bin.persistentModelID))
                let availableBins = allBins.filter { !occupiedIDs.contains($0.persistentModelID) }
                if !availableBins.isEmpty {
                    Section {
                        ForEach(availableBins) { bin in
                            availableBinRow(bin: bin)
                        }
                    } header: {
                        Text("Move to a Container")
                    } footer: {
                        if item.unallocatedInstanceCount == 0 {
                            Text("No unallocated units available. Increase the Unallocated stepper above first, or decrement an existing container to move units back.")
                        } else {
                            Text("Tap a container to move one unallocated unit into it.")
                        }
                    }
                }

                Section("Summary") {
                    HStack {
                        Text("Total Quantity")
                            .fontWeight(.medium)
                        Spacer()
                        Text("\(item.totalQuantity)")
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundColor(item.totalQuantity == 0 ? .red : .blue)
                    }
                    
                    if item.totalQuantity == 0 {
                        Text("⚠️ Item has zero quantity in all locations")
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("Manage Units")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        saveAndClose()
                    }
                }
            }
        }
        .alert("Delete Item", isPresented: $showingZeroQuantityAlert) {
            Button("Delete Item", role: .destructive) {
                deleteItem()
            }
            Button("Keep Item", role: .cancel) {
                dismiss()
            }
        } message: {
            Text("This item has zero quantity in all locations. Would you like to delete the item completely?")
        }
        .sheet(item: $binToPrint) { bin in
            PrintInstanceSelectorView(source: .itemInBin(item: item, bin: bin))
        }
    }

    // MARK: - Bin row builders

    /// (bin, active count) pairs for bins this item currently sits in.
    /// Active-only so a bin that only has consumed history doesn't
    /// show up as "occupied."
    private var occupiedBinGroups: [(bin: Bin, count: Int)] {
        item.instancesGroupedByBin.compactMap { entry in
            guard let bin = entry.bin else { return nil }
            return (bin: bin, count: entry.instances.count)
        }
    }

    @ViewBuilder
    private func occupiedBinRow(bin: Bin, count: Int) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(bin.name).font(.headline)
                if !bin.location.isEmpty {
                    Text(bin.location)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button {
                binToPrint = bin
            } label: {
                Image(systemName: "printer")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Print labels for this container")

            Stepper("Qty: \(count)", value: Binding(
                get: { count },
                set: { newValue in
                    updateBinQuantity(bin: bin, to: newValue)
                }
            ), in: 0...Int.max)
            .labelsHidden()
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func availableBinRow(bin: Bin) -> some View {
        let canMove = item.unallocatedInstanceCount > 0
        HStack {
            VStack(alignment: .leading) {
                Text(bin.name).font(.headline)
                if !bin.location.isEmpty {
                    Text(bin.location)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            Button {
                moveUnallocated(to: bin)
            } label: {
                Label("Move", systemImage: "arrow.right")
                    .labelStyle(.titleOnly)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!canMove)
        }
    }

    private func moveUnallocated(to bin: Bin) {
        guard item.unallocatedInstanceCount > 0 else { return }
        InventoryMutations.moveUnallocated(count: 1, of: item, to: bin, in: modelContext)
        try? modelContext.save()
    }

    private func updateUnallocatedQuantity(to newValue: Int) {
        let delta = newValue - item.unallocatedInstanceCount
        if delta > 0 {
            _ = InventoryMutations.add(
                count: delta, of: item, to: nil, in: modelContext, dateAdded: adjustmentDate
            )
        } else if delta < 0 {
            InventoryMutations.remove(count: -delta, of: item, from: nil, in: modelContext)
        }
        try? modelContext.save()
        checkForZeroQuantity()
    }

    private func updateBinQuantity(bin: Bin, to newValue: Int) {
        // Match the active-only count the UI displays. Reading the
        // unfiltered relationship would include consumed units and
        // desync the handler from what the stepper shows.
        let current = item.activeCount(in: bin)
        let delta = newValue - current
        if delta > 0 {
            // Prefer existing unallocated → add fresh for any remainder.
            let unallocated = item.unallocatedInstanceCount
            let toMove = min(delta, unallocated)
            let toAdd = delta - toMove
            if toMove > 0 {
                InventoryMutations.moveUnallocated(count: toMove, of: item, to: bin, in: modelContext)
            }
            if toAdd > 0 {
                let added = InventoryMutations.add(
                    count: toAdd, of: item, to: bin, in: modelContext, dateAdded: adjustmentDate
                )
                for inst in added { inst.dateAdded = adjustmentDate }
            }
        } else if delta < 0 {
            InventoryMutations.remove(count: -delta, of: item, from: bin, in: modelContext)
        }
        try? modelContext.save()
        checkForZeroQuantity()
    }

    private func checkForZeroQuantity() {
        if item.totalQuantity == 0 {
            showingZeroQuantityAlert = true
        }
    }

    private func saveAndClose() {
        try? modelContext.save()
        onQuantityChange?()
        dismiss()
    }

    private func deleteItem() {
        item.resolveFaultsForDeletion()
        modelContext.delete(item)
        try? modelContext.save()
        onQuantityChange?()
        dismiss()
    }
}

// MARK: - Quick Adjustment Components

struct QuickQuantityAdjuster: View {
    let item: Item
    @Environment(\.modelContext) private var modelContext
    @State private var showingFullAdjustment = false
    @State private var showingAddSheet = false
    @State private var showingScanner = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Quick Adjust")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            }

            HStack(spacing: 12) {
                // Quick Adjust is add-only now. Decrements go through the
                // full "Adjust All" sheet (or scan-to-remove elsewhere) —
                // this way every addition is attributable to a date the
                // user chose, instead of being silently stamped as today.
                Text("\(item.unallocatedInstanceCount)")
                    .font(.headline)
                    .monospacedDigit()
                    .frame(minWidth: 30)

                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                // Scan a printed label and use that code as the new
                // instance's QR — instead of letting the printer mint
                // a fresh one. Useful for re-associating a label
                // that's still on the shelf when the database lost
                // the underlying instance.
                Button {
                    showingScanner = true
                } label: {
                    Label("Scan", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Adjust All") {
                    showingFullAdjustment = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .sheet(isPresented: $showingFullAdjustment) {
            QuantityAdjustmentView(item: item)
        }
        .sheet(isPresented: $showingAddSheet) {
            QuickAddQuantitySheet(item: item)
        }
        .fullScreenCover(isPresented: $showingScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    handleScannedAdd(code)
                    showingScanner = false
                },
                onCancel: { showingScanner = false }
            )
        }
    }

    /// Add one unallocated unit to the SKU, using `code` as the new
    /// instance's QR identity. Routes through `InventoryMutations.add`
    /// so the dual-write legacy fields stay in sync, then sets the
    /// per-instance QR via `setQRCode`.
    private func handleScannedAdd(_ code: String) {
        let added = InventoryMutations.add(
            count: 1, of: item, to: nil, in: modelContext
        )
        if let inst = added.first {
            InventoryMutations.setQRCode(code, on: inst)
        }
        try? modelContext.save()
    }
}

// MARK: - Quick Add Quantity Sheet

/// Small sheet shown when the user taps the "+" button on an item's
/// Quick Adjust row. Prompts for how many units to add and the date
/// they entered inventory, then inserts that many `ItemInstance`
/// rows via `InventoryMutations.add` and stamps the item's
/// `dateAdded`.
private struct QuickAddQuantitySheet: View {
    let item: Item
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    /// All bins, sorted by name. `nil` selection means "unallocated" —
    /// the added instances are inserted with `bin == nil` instead of
    /// a specific container.
    @Query(sort: \Bin.name) private var allBins: [Bin]

    @State private var amount: Int = 1
    @State private var dateAdded: Date = Date()
    @State private var selectedBin: Bin? = nil
    @State private var printLabels: Bool = false
    @State private var showingQueue: Bool = false

    // Bin-scan flow
    @State private var showingBinScanner: Bool = false
    @State private var scanError: String? = nil

    @ObservedObject private var queue = LabelPrintQueue.shared

    var body: some View {
        NavigationView {
            Form {
                Section("Item") {
                    HStack {
                        Text("Name")
                        Spacer()
                        Text(item.name).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Current Unallocated")
                        Spacer()
                        Text("\(item.unallocatedInstanceCount)").foregroundColor(.secondary)
                    }
                }

                Section("Add to Inventory") {
                    Stepper("Quantity to add: \(amount)", value: $amount, in: 1...Int.max)
                    Picker("Container", selection: $selectedBin) {
                        Text("Unallocated").tag(Bin?.none)
                        ForEach(allBins) { bin in
                            Text(bin.name).tag(Bin?.some(bin))
                        }
                    }
                    Button {
                        scanError = nil
                        showingBinScanner = true
                    } label: {
                        Label("Scan Container QR", systemImage: "qrcode.viewfinder")
                    }
                    if let scanError {
                        Text(scanError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    DatePicker("Date Added",
                               selection: $dateAdded,
                               displayedComponents: .date)
                }

                Section {
                    Toggle(isOn: $printLabels) {
                        Label("Print labels", systemImage: "printer")
                    }
                } footer: {
                    if printLabels {
                        if selectedBin != nil {
                            Text("Mints \(amount) new per-instance QR\(amount == 1 ? "" : "s") on this container and adds them to the print queue.")
                        } else {
                            Text("Adds \(amount) cop\(amount == 1 ? "y" : "ies") of the item's QR label to the print queue.")
                        }
                    } else {
                        Text("Turn on to auto-queue printable labels for the units you're adding.")
                    }
                }
            }
            .navigationTitle("Add Quantity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add") { commit() }
                        .bold()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingQueue = true
                    } label: {
                        Label("Queue (\(queue.count))", systemImage: "tray.full")
                    }
                    .disabled(queue.isEmpty)
                }
            }
            .sheet(isPresented: $showingQueue) {
                PrintQueueView()
            }
            .fullScreenCover(isPresented: $showingBinScanner) {
                ContainerScannerSheet(
                    onScanned: { code in
                        resolveScannedBin(code)
                        showingBinScanner = false
                    },
                    onCancel: { showingBinScanner = false }
                )
            }
        }
    }

    /// Looks up the scanned code among known bins (matching `identifier`
    /// first, then falling back to `name` for legacy containers labeled
    /// with just a name). Sets `selectedBin` on success; otherwise
    /// surfaces an error under the picker.
    private func resolveScannedBin(_ code: String) {
        if let bin = allBins.first(where: { $0.identifier == code })
            ?? allBins.first(where: { !$0.name.isEmpty && $0.name == code }) {
            selectedBin = bin
            scanError = nil
        } else {
            scanError = "No container found for code '\(code)'."
        }
    }

    private func commit() {
        let added = InventoryMutations.add(
            count: amount,
            of: item,
            to: selectedBin,
            in: modelContext,
            dateAdded: dateAdded
        )

        if selectedBin == nil {
            item.dateAdded = dateAdded
        }

        if printLabels {
            if let bin = selectedBin {
                enqueueInstanceLabels(for: added, bin: bin)
            } else {
                enqueueUnallocatedLabels(count: amount)
            }
        }

        try? modelContext.save()
        dismiss()
    }

    /// Mint `count` new per-instance QRs (one per freshly-added
    /// `ItemInstance`) and enqueue a print job for each.
    private func enqueueInstanceLabels(for instances: [ItemInstance], bin: Bin) {
        let title = "\(item.name) – \(bin.name)"
        for inst in instances {
            let qr = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
            InventoryMutations.setQRCode(qr, on: inst)
            queue.enqueue(LabelJob(name: title, qr: qr, date: inst.dateAdded))
        }
    }

    /// Unallocated units don't get per-instance QRs (no storage to hang
    /// them on), so we queue N copies of the item's own QR label.
    /// Generates an item QR if one doesn't exist yet.
    private func enqueueUnallocatedLabels(count: Int) {
        let qr: String = {
            if let existing = item.qrCode, !existing.isEmpty { return existing }
            let minted = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "ITM")
            item.qrCode = minted
            return minted
        }()
        let job = LabelJob(name: item.name, qr: qr, date: dateAdded)
        queue.enqueue(job, copies: count)
    }
}

// MARK: - Container QR Scanner wrapper

/// Wraps the AVFoundation-based `BarcodeScannerFullView` (which auto-
/// starts scanning on appear) with a visible Cancel button. Needed
/// because the underlying UIKit controller only draws a flash toggle —
/// without this overlay the user has no way out when presented as a
/// `fullScreenCover` and can't scan.
private struct ContainerScannerSheet: View {
    let onScanned: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarcodeScannerFullView(
                onBarcodeScanned: onScanned,
                limitToQR: true
            )
            .ignoresSafeArea()

            Button {
                onCancel()
            } label: {
                Label("Cancel", systemImage: "xmark")
                    .labelStyle(.titleAndIcon)
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(.leading, 20)
            .padding(.top, 20)
        }
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Item.self, Bin.self, configurations: config)

    let item = Item(name: "Sample Item")
    container.mainContext.insert(item)

    return QuantityAdjustmentView(item: item)
        .modelContainer(container)
}