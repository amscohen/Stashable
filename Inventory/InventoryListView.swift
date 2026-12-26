//
//  InventoryListView.swift
//  Inventory
//

import SwiftUI
import SwiftData

/// Sort modes available in the inventory list. The raw value doubles as the
/// user-visible label.
enum ItemSort: String, CaseIterable, Identifiable {
    case dateAdded = "Date Added"
    case name = "Name"
    case bin = "Container"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .dateAdded: return "calendar"
        case .name: return "textformat"
        case .bin: return "tray.full"
        }
    }
}

struct InventoryListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Item.timestamp, order: .reverse) private var items: [Item]
    @Query(sort: \Bin.name) private var allBins: [Bin]
    @Query(sort: \Tag.name) private var allTags: [Tag]
    /// Drives the toolbar Expiring badge count. Computed (not stored)
    /// expirationDate isn't predicate-filterable, so we pull every
    /// instance and bucket in Swift — see `ExpiringSoonView`.
    @Query private var allInstances: [ItemInstance]
    @State private var showingAddItem = false
    @State private var showingQuickAdd = false
    @State private var searchText = ""
    @State private var itemToDelete: Item?
    @State private var showingDeleteConfirmation = false
    @State private var itemToAdjust: Item?
    @State private var showingQuantityAdjustment = false
    @State private var itemForBarcode: Item?
    @State private var showingBarcodePrint = false
    @State private var showingConsumeScanner = false
    @State private var consumeMessage: String?
    @State private var showingScanner = false
    /// Set when an unknown code is scanned. Drives the "add this back
    /// from a printed label" sheet — used after a data-loss/restore so
    /// the user can recreate items by scanning labels they still have.
    @State private var pendingScannedCode: ScannedCode?

    // Sort & filter UI state. These are not persisted — they reset per
    // session so a stray filter doesn't silently hide items on next launch.
    @State private var sort: ItemSort = .dateAdded
    @State private var filterBin: Bin?
    @State private var filterTag: Tag?
    @State private var unallocatedOnly = false

    /// True when any non-search filter is active. Used to swap the toolbar
    /// icon to the "filled" variant so the user can tell at a glance that
    /// the visible list is narrowed.
    private var hasActiveFilters: Bool {
        filterBin != nil || filterTag != nil || unallocatedOnly
    }

    /// Items after search → filter → sort. Replaces the old `filteredItems`.
    /// Order matters: search/filter narrow the set first so we sort the
    /// minimum number of rows. Sorting is stable on `name` as a secondary
    /// key for `.bin` so items in the same bin land in a predictable order.
    var processedItems: [Item] {
        var result = items

        if !searchText.isEmpty {
            let q = searchText
            result = result.filter { item in
                item.name.localizedCaseInsensitiveContains(q) ||
                item.notes.localizedCaseInsensitiveContains(q) ||
                (item.barcode?.localizedCaseInsensitiveContains(q) ?? false) ||
                (item.qrCode?.localizedCaseInsensitiveContains(q) ?? false) ||
                (item.weight?.localizedCaseInsensitiveContains(q) ?? false) ||
                (item.price.map { String(format: "%.2f", $0).contains(q) } ?? false)
            }
        }

        if let bin = filterBin {
            let binID = bin.persistentModelID
            result = result.filter { item in
                item.instances.contains { $0.bin?.persistentModelID == binID }
            }
        }

        if let tag = filterTag {
            let tagID = tag.persistentModelID
            result = result.filter { item in
                item.tags.contains { $0.persistentModelID == tagID }
            }
        }

        if unallocatedOnly {
            result = result.filter { $0.unallocatedInstanceCount > 0 }
        }

        switch sort {
        case .dateAdded:
            result.sort { $0.dateAdded > $1.dateAdded }
        case .name:
            result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .bin:
            // Primary key: alphabetical first bin name (nil → end). Secondary
            // key: item name, so multiple items in the same bin are stable.
            result.sort { lhs, rhs in
                let l = lhs.primaryBinName
                let r = rhs.primaryBinName
                switch (l, r) {
                case (nil, nil):
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                case (nil, _): return false
                case (_, nil): return true
                case let (l?, r?):
                    let cmp = l.localizedStandardCompare(r)
                    if cmp == .orderedSame {
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }
                    return cmp == .orderedAscending
                }
            }
        }

        return result
    }

    var body: some View {
        NavigationSplitView {
            if processedItems.isEmpty && searchText.isEmpty && !hasActiveFilters {
                // Empty state with quick actions
                VStack(spacing: 24) {
                    Spacer()

                    Image(systemName: "cube.box")
                        .font(.system(size: 80))
                        .foregroundColor(.blue)

                    VStack(spacing: 8) {
                        Text("No Items Yet")
                            .font(.title2)
                            .fontWeight(.semibold)

                        Text("Start building your inventory")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    VStack(spacing: 12) {
                        Button(action: { showingQuickAdd = true }) {
                            HStack {
                                Image(systemName: "camera.fill")
                                Text("Quick Add with Photo")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button(action: { showingAddItem = true }) {
                            HStack {
                                Image(systemName: "plus")
                                Text("Add Item Manually")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                    .padding(.horizontal, 40)

                    Spacer()
                }
                .navigationTitle("Inventory")
            } else {
                List {
                    ForEach(processedItems) { item in
                        NavigationLink {
                            ItemDetailView(item: item)
                        } label: {
                            ItemRowView(item: item)
                        }
                        .contextMenu {
                            Button("Adjust Quantities") {
                                itemToAdjust = item
                                showingQuantityAdjustment = true
                            }

                            if let qr = item.qrCode, !qr.isEmpty {
                                Button("Print QR Label") {
                                    printItemQRLabel(item)
                                }
                            } else {
                                Button("Generate QR") {
                                    generateQRFor(item: item)
                                }
                            }

                            Button("Delete Item", role: .destructive) {
                                itemToDelete = item
                                showingDeleteConfirmation = true
                            }
                        }
                    }
                    .onDelete(perform: deleteItems)
                }
                .searchable(text: $searchText, prompt: "Search items...")
                .toolbar {
                    // `−` (consume) and `+` (add) are inverse quantity
                    // operations — grouped together on the leading side.
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        Button(action: { showingConsumeScanner = true }) {
                            Text("−")
                                .font(.title2.weight(.semibold))
                                .accessibilityLabel("Consume (remove by QR)")
                        }
                        Menu {
                            Button(action: { showingAddItem = true }) {
                                Label("Add Item", systemImage: "plus")
                            }
                            Button(action: { showingQuickAdd = true }) {
                                Label("Quick Add with Photo", systemImage: "camera.fill")
                            }
                        } label: {
                            Image(systemName: "plus")
                                .accessibilityLabel("Add")
                        }
                    }

                    // Scan + filter/sort live on the trailing side. The
                    // hamburger is intentionally separated from the `+`
                    // menu — sort/filter is a list-shape control, not an
                    // add action.
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        NavigationLink {
                            ExpiringSoonView()
                        } label: {
                            ExpiringToolbarLabel(
                                attentionCount: ExpirationBuckets.from(allInstances).attentionCount
                            )
                        }
                        .accessibilityLabel("Expiring")

                        NavigationLink {
                            ConsumedHistoryView()
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("Consumed History")

                        Button(action: { showingScanner = true }) {
                            Image(systemName: "qrcode.viewfinder")
                                .accessibilityLabel("Scan")
                        }
                        Menu {
                            Picker("Sort By", selection: $sort) {
                                ForEach(ItemSort.allCases) { option in
                                    Label(option.rawValue, systemImage: option.systemImage)
                                        .tag(option)
                                }
                            }

                            Section("Filter") {
                                Picker("Container", selection: $filterBin) {
                                    Text("All Containers").tag(Bin?.none)
                                    ForEach(allBins) { bin in
                                        Text(bin.name).tag(Bin?.some(bin))
                                    }
                                }

                                Picker("Tag", selection: $filterTag) {
                                    Text("All Tags").tag(Tag?.none)
                                    ForEach(allTags) { tag in
                                        Text(tag.name).tag(Tag?.some(tag))
                                    }
                                }

                                Toggle("Unallocated Only", isOn: $unallocatedOnly)
                            }

                            if hasActiveFilters {
                                Button(role: .destructive) {
                                    filterBin = nil
                                    filterTag = nil
                                    unallocatedOnly = false
                                } label: {
                                    Label("Clear Filters", systemImage: "xmark.circle")
                                }
                            }
                        } label: {
                            Image(systemName: hasActiveFilters
                                  ? "line.3.horizontal.decrease.circle.fill"
                                  : "line.3.horizontal.decrease.circle")
                        }
                    }
                }
                .navigationTitle("Inventory")
            }
        } detail: {
            VStack(spacing: 20) {
                Image(systemName: "cube.box")
                    .font(.system(size: 60))
                    .foregroundColor(.secondary)
                Text("Select an item")
                    .font(.title2)
                    .foregroundColor(.secondary)

                VStack(spacing: 12) {
                    Button(action: { showingQuickAdd = true }) {
                        Label("Quick Add with Photo", systemImage: "camera.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(action: { showingAddItem = true }) {
                        Label("Add Item Manually", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .sheet(isPresented: $showingAddItem) {
            ItemDetailView()
        }
        .sheet(isPresented: $showingQuickAdd) {
            QuickAddItemView()
        }
        .sheet(isPresented: $showingQuantityAdjustment) {
            if let item = itemToAdjust {
                QuantityAdjustmentView(item: item) {
                    // Refresh the view when quantity changes
                    itemToAdjust = nil
                }
            }
        }
        .sheet(isPresented: $showingBarcodePrint) {
            if let item = itemForBarcode,
               let qr = item.qrCode, !qr.isEmpty {
                BarcodePrintView(contextItem: item, qrText: qr)
            }
        }
        .fullScreenCover(isPresented: $showingConsumeScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { scannedQR in
                    handleConsume(scannedQR)
                    showingConsumeScanner = false
                },
                onCancel: { showingConsumeScanner = false },
                limitToQR: true
            )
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
            RecoverFromScanSheet(scannedCode: code.value) { result in
                switch result {
                case .item(let item):
                    NotificationCenter.default.post(name: .navigateToItem, object: item)
                case .instance(let instance):
                    NotificationCenter.default.post(name: .navigateToInstance, object: instance)
                case .bin, .cancelled:
                    break
                }
            }
        }
        .alert("Consume", isPresented: Binding(
            get: { consumeMessage != nil },
            set: { if !$0 { consumeMessage = nil } }
        )) {
            Button("OK", role: .cancel) { consumeMessage = nil }
        } message: {
            Text(consumeMessage ?? "")
        }
        .alert("Delete Item", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let item = itemToDelete,
                   let index = processedItems.firstIndex(of: item) {
                    performItemDeletion(offsets: IndexSet(integer: index))
                }
                itemToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                itemToDelete = nil
            }
        } message: {
            if let item = itemToDelete {
                Text("Are you sure you want to delete '\(item.name)'? This action cannot be undone.")
            }
        }
    }

    private func deleteItems(offsets: IndexSet) {
        // For single item deletion, show confirmation
        if offsets.count == 1, let index = offsets.first {
            itemToDelete = processedItems[index]
            showingDeleteConfirmation = true
        } else {
            // Multiple items - delete directly
            performItemDeletion(offsets: offsets)
        }
    }

    private func performItemDeletion(offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                let item = processedItems[index]
                item.resolveFaultsForDeletion()
                // Cascade rules on Item.instances and Item.binStorages
                // both fire on delete — SwiftData handles new and legacy
                // children together.
                modelContext.delete(item)
            }
        }
    }

    private func printItemQRLabel(_ item: Item) {
        itemForBarcode = item
        showingBarcodePrint = true
    }

    private func generateQRFor(item: Item) {
        let qr = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "ITM")
        item.qrCode = qr
        try? modelContext.save()

        // Provide feedback
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    /// General-purpose scan from the toolbar Scan button. Routes the
    /// resolved code through the same notification path the Barcodes tab
    /// uses, so `MainTabView` presents the matching detail sheet.
    private func handleScan(_ code: String) {
        switch BarcodeResolver.resolve(code, items: items, bins: allBins) {
        case .item(let item):
            NotificationCenter.default.post(name: .navigateToItem, object: item)
        case .instance(let instance):
            NotificationCenter.default.post(name: .navigateToInstance, object: instance)
        case .bin(let bin):
            NotificationCenter.default.post(name: .navigateToBin, object: bin)
        case .notFound:
            // Surface the recovery sheet so a user with printed labels
            // can re-enter the item or bin against the existing QR.
            pendingScannedCode = ScannedCode(value: code)
        }
    }

    /// Scan-to-consume: find the item carrying this QR (either as a
    /// per-instance label or as the item-level QR for an unallocated
    /// unit) and soft-consume it. `Item.consumeInstance(byQR:)` handles
    /// the dual-write internally, so callers just save and surface
    /// feedback.
    private func handleConsume(_ scannedQR: String) {
        let haptic = UINotificationFeedbackGenerator()
        // Match only ACTIVE units. A consumed instance keeps its QR
        // around for analytics, but should be invisible to scan-to-
        // consume — otherwise re-scanning the same label confuses the
        // user with phantom decrements.
        guard let matchItem = items.first(where: { item in
            item.instances.contains(where: { $0.qrCode == scannedQR && $0.isActive })
                || (item.qrCode == scannedQR && item.unallocatedInstanceCount > 0)
        }) else {
            haptic.notificationOccurred(.error)
            consumeMessage = "No item found for that QR code. Consume only works on labeled instances or unallocated items with a matching QR."
            return
        }

        let (consumed, bin) = matchItem.consumeInstance(byQR: scannedQR)
        if consumed {
            try? modelContext.save()
            haptic.notificationOccurred(.success)
            let location = bin.map { " from \($0.name)" } ?? ""
            consumeMessage = "Consumed 1 × \(matchItem.name)\(location)."
        } else {
            haptic.notificationOccurred(.error)
            consumeMessage = "Couldn't consume that instance — the quantity may already be zero."
        }
    }
}

private extension Item {
    /// Alphabetically-first bin name across this item's instances, used
    /// as the primary sort key for `ItemSort.bin`. Returns nil when the
    /// item has no bin assignments so the sort can park unallocated
    /// items at the end.
    var primaryBinName: String? {
        instances
            .compactMap { $0.bin?.name }
            .min(by: { $0.localizedStandardCompare($1) == .orderedAscending })
    }
}

// MARK: - Recover-from-scan

/// Identifiable wrapper so `.sheet(item:)` can present from a String.
struct ScannedCode: Identifiable {
    let value: String
    var id: String { value }
}

/// Presented when a scan returns no match. Lets the user create a
/// brand-new `Item` (or `Bin`) carrying the scanned code as its QR
/// identity — the recovery path after a data-loss event when only the
/// printed labels survive. Defaults the type based on common prefixes
/// (`BIN-` → Bin, anything else → Item) and seeds focus on the name
/// field so the user can read the name off the printed label and type
/// it in.
struct RecoverFromScanSheet: View {
    let scannedCode: String
    /// Caller hook. The result reports what (if anything) was created
    /// so the list view can route navigation appropriately. `cancelled`
    /// covers both the Cancel button and a swipe-down dismissal.
    let onDismiss: (Result) -> Void

    enum Result {
        case item(Item)
        case instance(ItemInstance)
        case bin(Bin)
        case cancelled
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Item.name) private var existingItems: [Item]
    @FocusState private var nameFocused: Bool

    @State private var name: String = ""
    @State private var entityKind: EntityKind
    /// Selected parent `Item` for the `.instance` path. nil until the
    /// user picks one from the searchable list.
    @State private var selectedItem: Item?

    enum EntityKind: String, CaseIterable, Identifiable {
        case item = "Item"
        case instance = "Instance"
        case bin = "Container"
        var id: String { rawValue }
    }

    init(
        scannedCode: String,
        defaultKind: EntityKind? = nil,
        onDismiss: @escaping (Result) -> Void
    ) {
        self.scannedCode = scannedCode
        self.onDismiss = onDismiss
        // `defaultKind` lets the caller bias the picker based on entry
        // context (e.g. Storage tab → Bin). Fall back to prefix-sniffing
        // — "BIN-" labels are bins; "ITM-" / "QR-" / unprefixed are items.
        // The picker stays editable in either case.
        if let defaultKind {
            self._entityKind = State(initialValue: defaultKind)
        } else if scannedCode.uppercased().hasPrefix("BIN-") {
            self._entityKind = State(initialValue: .bin)
        } else {
            self._entityKind = State(initialValue: .item)
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        switch entityKind {
        case .item, .bin: return !trimmedName.isEmpty
        case .instance: return selectedItem != nil
        }
    }

    private var confirmTitle: String {
        // "Continue" reads better when the next step is opening a
        // detail screen rather than saving and closing.
        entityKind == .instance ? "Continue" : "Create"
    }

    private var footerText: String {
        switch entityKind {
        case .item, .bin:
            return "This code isn't in your inventory yet. If you have the printed label in hand, type the name below and tap Create — the code will be saved as the new \(entityKind.rawValue.lowercased())'s QR identity, so future scans of the same label will resolve correctly."
        case .instance:
            return "This code isn't in your inventory yet. Pick the item this label belongs to — a new unit will be created with this code as its per-unit QR, then opened so you can fill in storage / price / notes."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: "qrcode")
                            .foregroundStyle(.secondary)
                        Text(scannedCode)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } header: {
                    Text("Scanned Code")
                } footer: {
                    Text(footerText)
                }

                Section {
                    Picker("Type", selection: $entityKind) {
                        ForEach(EntityKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if entityKind == .instance {
                    if existingItems.isEmpty {
                        Section {
                            Text("No items to attach an instance to. Switch to Item above and create one first, then come back to add labeled units.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section("Item") {
                            NavigationLink {
                                ScanInstanceItemPicker(
                                    items: existingItems,
                                    selection: $selectedItem
                                )
                            } label: {
                                HStack {
                                    Text("Item this is a unit of")
                                    Spacer()
                                    if let item = selectedItem {
                                        Text(item.name)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("Choose…")
                                            .foregroundStyle(.blue)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("Name") {
                        TextField(
                            entityKind == .item
                                ? "e.g. Coffee Beans"
                                : "e.g. Pantry Shelf",
                            text: $name
                        )
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit(create)
                    }
                }
            }
            .navigationTitle("Add From Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onDismiss(.cancelled)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle, action: create)
                        .disabled(!canCreate)
                }
            }
            .onAppear {
                // Don't grab focus on the instance path — there's no
                // text field to fill, and the keyboard would be noise.
                if entityKind != .instance { nameFocused = true }
            }
        }
    }

    private func create() {
        switch entityKind {
        case .item:
            guard !trimmedName.isEmpty else { return }
            let item = Item(name: trimmedName, qrCode: scannedCode)
            modelContext.insert(item)
            try? modelContext.save()
            onDismiss(.item(item))
        case .bin:
            guard !trimmedName.isEmpty else { return }
            let bin = Bin(name: trimmedName, identifier: scannedCode)
            modelContext.insert(bin)
            try? modelContext.save()
            onDismiss(.bin(bin))
        case .instance:
            guard let parentItem = selectedItem else { return }
            // Create one unallocated unit; the detail view that opens
            // next is where the user assigns storage / price / notes.
            let added = InventoryMutations.add(
                count: 1,
                of: parentItem,
                to: nil,
                in: modelContext
            )
            guard let instance = added.first else { return }
            instance.qrCode = scannedCode
            try? modelContext.save()
            onDismiss(.instance(instance))
        }
        dismiss()
    }
}

/// Searchable item picker pushed from `RecoverFromScanSheet` when the
/// user wants to attach the scanned code as a new unit of an existing
/// item. Tapping a row writes the binding and pops back.
private struct ScanInstanceItemPicker: View {
    let items: [Item]
    @Binding var selection: Item?
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filtered: [Item] {
        guard !searchText.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List(filtered) { item in
            Button {
                selection = item
                dismiss()
            } label: {
                HStack {
                    Text(item.name)
                        .foregroundStyle(.primary)
                    Spacer()
                    if selection?.persistentModelID == item.persistentModelID {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.blue)
                    }
                }
            }
        }
        .searchable(text: $searchText)
        .navigationTitle("Choose Item")
        .navigationBarTitleDisplayMode(.inline)
    }
}
