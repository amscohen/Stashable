//
//  BinListView.swift
//  Inventory
//
//  Unified storage list. Shows every `Bin` (regardless of its
//  `StorageKind`), grouped by kind. Creation flow picks the kind first,
//  then falls through to `BinDetailView` for the rest of the fields.
//

import SwiftUI
import SwiftData

struct BinListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Bin.timestamp, order: .reverse) private var containers: [Bin]
    /// Fed to `BarcodeResolver` so a scan from this tab can also resolve
    /// item-side codes — and so unmatched scans land in the recovery
    /// sheet rather than dead-ending.
    @Query(sort: \Item.name) private var items: [Item]
    @State private var newContainerKind: StorageKind?
    @State private var searchText = ""
    @State private var containerToDelete: Bin?
    @State private var showingDeleteConfirmation = false
    @State private var containerForBarcode: Bin?
    @State private var showingBarcodePrint = false
    @State private var kindFilter: StorageKind? = nil

    @State private var showingScanner = false
    /// Set when an unknown code is scanned. Drives the recover-from-scan
    /// sheet so users with surviving printed labels can rebuild their
    /// storage list after a data-loss event.
    @State private var pendingScannedCode: ScannedCode?

    /// Containers matching the current search + kind filter.
    var filteredContainers: [Bin] {
        containers.filter { container in
            if let kindFilter, container.kind != kindFilter { return false }
            if searchText.isEmpty { return true }
            return container.name.localizedCaseInsensitiveContains(searchText)
                || container.identifier.localizedCaseInsensitiveContains(searchText)
                || container.location.localizedCaseInsensitiveContains(searchText)
                || container.notes.localizedCaseInsensitiveContains(searchText)
        }
    }

    /// Section ordering: show each `StorageKind` that has at least one
    /// matching container, in `allCases` order.
    private var sectionedKinds: [StorageKind] {
        StorageKind.allCases.filter { kind in
            filteredContainers.contains(where: { $0.kind == kind })
        }
    }

    var body: some View {
        NavigationSplitView {
            List {
                ForEach(sectionedKinds, id: \.self) { kind in
                    Section(kind.pluralName) {
                        let containersOfKind = filteredContainers.filter { $0.kind == kind }
                        ForEach(containersOfKind) { container in
                            NavigationLink {
                                BinDetailView(bin: container)
                            } label: {
                                BinRowView(bin: container)
                            }
                            .contextMenu {
                                if !container.identifier.isEmpty {
                                    Button("Print Barcode") {
                                        printContainerBarcode(container)
                                    }
                                } else {
                                    Button("Generate Barcode") {
                                        generateBarcodeFor(container: container)
                                    }
                                }

                                Button("Delete \(kind.displayName)", role: .destructive) {
                                    containerToDelete = container
                                    showingDeleteConfirmation = true
                                }
                            }
                        }
                        .onDelete { offsets in
                            deleteContainers(offsets: offsets, in: containersOfKind)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search storage...")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Button {
                            kindFilter = nil
                        } label: {
                            Label("All", systemImage: kindFilter == nil ? "checkmark" : "")
                        }
                        ForEach(StorageKind.allCases) { kind in
                            Button {
                                kindFilter = kind
                            } label: {
                                Label(kind.pluralName,
                                      systemImage: kindFilter == kind ? "checkmark" : kind.iconName)
                            }
                        }
                    } label: {
                        Label("Filter", systemImage: kindFilter == nil
                              ? "line.3.horizontal.decrease.circle"
                              : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    EditButton()
                }
                ToolbarItem {
                    Button {
                        showingScanner = true
                    } label: {
                        Image(systemName: "qrcode.viewfinder")
                            .accessibilityLabel("Scan")
                    }
                }
                ToolbarItem {
                    Menu {
                        ForEach(StorageKind.allCases) { kind in
                            Button {
                                newContainerKind = kind
                            } label: {
                                Label("Add \(kind.displayName)", systemImage: kind.iconName)
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Storage")
                    .accessibilityIdentifier("add-storage-menu")
                }
            }
            .navigationTitle("Storage")
        } detail: {
            VStack {
                Image(systemName: "archivebox")
                    .font(.system(size: 60))
                    .foregroundColor(.secondary)
                Text("Select a container")
                    .font(.title2)
                    .foregroundColor(.secondary)
            }
        }
        .sheet(item: $newContainerKind) { kind in
            BinDetailView(initialKind: kind)
        }
        .fullScreenCover(isPresented: $showingScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    handleScan(code)
                    showingScanner = false
                },
                onCancel: { showingScanner = false }
            )
        }
        .sheet(item: $pendingScannedCode) { code in
            // Default to creating a Bin when this sheet is reached from
            // the Storage tab — most scans here will be storage labels.
            // The user can still flip to Item or Instance via the picker.
            RecoverFromScanSheet(scannedCode: code.value, defaultKind: .bin) { result in
                switch result {
                case .item(let item):
                    NotificationCenter.default.post(name: .navigateToItem, object: item)
                case .instance(let instance):
                    NotificationCenter.default.post(name: .navigateToInstance, object: instance)
                case .bin, .cancelled:
                    // Bins live in this tab — no navigation needed; the
                    // new row will surface via @Query refresh.
                    break
                }
            }
        }
        .sheet(isPresented: $showingBarcodePrint) {
            if let container = containerForBarcode {
                let text = container.identifier.isEmpty ? container.name : container.identifier
                if !text.isEmpty {
                    BarcodePrintView(contextBin: container, qrText: text)
                }
            }
        }
        .alert("Delete \(containerToDelete?.kind.displayName ?? "Container")",
               isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let container = containerToDelete {
                    performContainerDeletion(container)
                }
                containerToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                containerToDelete = nil
            }
        } message: {
            if let container = containerToDelete {
                Text("Are you sure you want to delete '\(container.name)'? Items stored directly in it will lose their location. Nested containers will be promoted to top-level. This action cannot be undone.")
            }
        }
    }

    /// Routes a scanned code through `BarcodeResolver` and falls back
    /// to the recovery sheet for unknown codes. Mirrors the Items-tab
    /// behavior so users on either tab can scan and either jump to a
    /// known entity or recreate one from a printed label.
    private func handleScan(_ code: String) {
        switch BarcodeResolver.resolve(code, items: items, bins: containers) {
        case .item(let item):
            NotificationCenter.default.post(name: .navigateToItem, object: item)
        case .instance(let instance):
            NotificationCenter.default.post(name: .navigateToInstance, object: instance)
        case .bin(let bin):
            NotificationCenter.default.post(name: .navigateToBin, object: bin)
        case .notFound:
            pendingScannedCode = ScannedCode(value: code)
        }
    }

    private func deleteContainers(offsets: IndexSet, in group: [Bin]) {
        // Single-item delete prompts for confirmation; multi-delete goes straight through.
        if offsets.count == 1, let index = offsets.first {
            containerToDelete = group[index]
            showingDeleteConfirmation = true
        } else {
            withAnimation {
                for index in offsets {
                    performContainerDeletion(group[index])
                }
            }
        }
    }

    private func performContainerDeletion(_ container: Bin) {
        withAnimation {
            // Drop the item allocations — items themselves are preserved
            // (their unallocated quantity grows by whatever was in this
            // container is NOT handled here; existing behavior mirrored).
            for storage in container.itemStorages {
                modelContext.delete(storage)
            }
            modelContext.delete(container)
        }
    }

    private func printContainerBarcode(_ container: Bin) {
        containerForBarcode = container
        showingBarcodePrint = true
    }

    private func generateBarcodeFor(container: Bin) {
        let prefix = container.kind == .shelf ? "SHF" : "BIN"
        container.identifier = BarcodeGenerator.shared.generateUniqueBarcode(prefix: prefix)
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
