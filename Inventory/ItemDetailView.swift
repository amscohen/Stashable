//
//  ItemDetailView.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import SwiftData

struct ItemDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let barcodeGenerator: any BarcodeGenerating
    let isNewItem: Bool

    @State private var item: Item
    @State private var isEditing: Bool
    
    @State private var name: String
    @State private var unallocatedQuantity: Int
    @State private var barcode: String
    @State private var qrCode: String
    @State private var price: String
    /// SKU-level default measurement, edited via `MeasurementEditor`.
    /// Replaces the legacy free-form `weight: String` field — writes
    /// flow into `item.defaultMeasurement: StashableMeasurement?`.
    /// Empty unit ID + empty value means "no default."
    @State private var defaultMeasurementValueText: String
    @State private var defaultMeasurementUnitID: String
    @State private var shelfLifeYears: Int
    @State private var notes: String
    @State private var dateAdded: Date
    // Nutrition facts are read directly off `item`; no local state needed.
    @State private var photos: [Data]
    @State private var thumbnailIndex: Int
    @State private var lastLocationPhoto: Data?
    
    // Bin selection states
    @State private var selectedBin: Bin?
    @State private var binQuantity: Int = 0
    @State private var newBinName: String = ""
    @State private var showingBinPicker = false
    @State private var showingNewBinSheet = false

    /// SKU's default storage container. New units of this item land here
    /// when the caller doesn't specify a bin (Quick Add, scan-recover
    /// instance flow). Edited via the Current Storage row in the form.
    @State private var currentBin: Bin?
    @State private var showingCurrentBinPicker = false
    
    // Smart analysis states
    @State private var showingSmartAnalysis = false
    /// Photos queued for the next Smart Analysis sheet. Populated from the
    /// `photos` onChange observer when the user adds one or more photos
    /// at once (PhotoPicker supports multi-select up to 5). Cleared
    /// implicitly when the sheet dismisses.
    @State private var analysisImageDataList: [Data] = []
    /// Nutrition facts captured by `SmartPhotoAnalysisView`, awaiting
    /// commit. As of V3, `nutritionFacts` lives on the base `Item`, so on
    /// save we just assign these values to `item` regardless of whether
    /// it's a new placeholder, an existing base `Item`, or an existing
    /// `FoodItem`. For brand-new items we additionally upgrade the
    /// placeholder to `FoodItem` so the row picks up the leaf/green
    /// visual treatment.
    @State private var pendingNutritionFacts: NutritionFacts?
    
    // Tag management states
    @State private var showingTagSelector = false
    @State private var selectedTags: [Tag] = []
    
    @State private var showingPhotoOptions = false
    @State private var showingPhotoPicker = false
    @State private var showingCamera = false
    @State private var showingLocationCamera = false
    @State private var showingStorageManager = false
    @State private var showingBarcodeScanner = false
    @State private var showingDeleteAlert = false
    @State private var showingZeroQuantityAlert = false
    @State private var showingNutritionEditor = false

    /// True when there's anything nutrition-related to render — typed
    /// FDA fields or user-authored custom rows. Drives whether the
    /// card section appears at all.
    private var hasNutritionContent: Bool {
        let typed = !(item.nutritionFacts?.isEmpty ?? true)
        let custom = item.customNutritionRows.contains { !$0.label.isEmpty || !$0.value.isEmpty }
        return typed || custom
    }


    // Query for available bins and tags
    @Query(sort: \Bin.name) private var availableBins: [Bin]
    @Query(sort: \Tag.name) private var allTags: [Tag]

    /// Used by `attemptSave()` to screen for duplicates before committing
    /// a brand-new item. Not needed for edits of an existing item.
    @Query(sort: \Item.name) private var allItems: [Item]

    // Duplicate-on-save confirmation
    @State private var pendingDuplicates: [DuplicateMatch] = []
    @State private var showingDuplicatePrompt = false

    /// Presents `BarcodePrintView` when the user taps the Print button
    /// inside the read-only details.
    @State private var showingBarcodePrint = false
    @State private var showingInstancePrinter = false

    /// Original shelf life captured at view creation. After save we
    /// compare to the current draft to decide whether to surface the
    /// bulk recompute prompt. Tracked separately from `shelfLifeYears`
    /// (the live editable draft) so the comparison survives in-flight
    /// edits.
    @State private var originalShelfLifeYears: Int = 1
    /// Pending bulk-recompute alert. Set when the user saves an edit
    /// that changed shelf life on an item with active instances.
    @State private var showingShelfLifeRecomputeAlert = false
    
    init(item: Item? = nil, barcodeGenerator: any BarcodeGenerating = BarcodeGenerator.shared) {
        self.barcodeGenerator = barcodeGenerator
        self.isNewItem = item == nil
        // Draft starts with no instances. The form's stepper default
        // (1) drives saveItem, which dual-writes the +1 instance via
        // InventoryMutations.add when the user commits.
        let itemToEdit = item ?? Item(name: "")
        self._item = State(initialValue: itemToEdit)
        self._isEditing = State(initialValue: item == nil)
        
        self._name = State(initialValue: itemToEdit.name)
        self._unallocatedQuantity = State(initialValue: itemToEdit.unallocatedInstanceCount)
        self._barcode = State(initialValue: itemToEdit.barcode ?? "")
        self._qrCode  = State(initialValue: itemToEdit.qrCode  ?? "")
        self._price   = State(initialValue: itemToEdit.price.map { String(format: "%.2f", $0) } ?? "")
        // Hydrate the default-measurement editor from the item's
        // structured `defaultMeasurement`. Falls back to parsing the
        // legacy `weight: String?` so V4-era items that never had
        // their default lifted (UI used to write only to `weight`)
        // still come up with sensible defaults the first time the
        // user opens the form.
        if let m = itemToEdit.defaultMeasurement {
            self._defaultMeasurementValueText = State(initialValue: String(m.value))
            self._defaultMeasurementUnitID = State(initialValue: m.unitIdentifier)
        } else if let raw = itemToEdit.weight,
                  !raw.isEmpty,
                  let parsed = MeasurementParser.parse(raw) {
            self._defaultMeasurementValueText = State(initialValue: String(parsed.value))
            self._defaultMeasurementUnitID = State(initialValue: parsed.unitIdentifier)
        } else {
            self._defaultMeasurementValueText = State(initialValue: "")
            self._defaultMeasurementUnitID = State(initialValue: "")
        }
        self._shelfLifeYears = State(initialValue: itemToEdit.shelfLifeYears)
        self._originalShelfLifeYears = State(initialValue: itemToEdit.shelfLifeYears)
        self._notes   = State(initialValue: itemToEdit.notes)
        self._dateAdded = State(initialValue: itemToEdit.dateAdded)
        self._photos = State(initialValue: itemToEdit.photos)
        self._thumbnailIndex = State(initialValue: itemToEdit.thumbnailIndex)
        self._lastLocationPhoto = State(initialValue: itemToEdit.lastLocationPhoto)
        self._selectedTags = State(initialValue: itemToEdit.tags)
        self._currentBin = State(initialValue: itemToEdit.currentBin)
    }

    // Extracted to keep `body`'s type-check tractable. Phase 4 of the
    // V5 plan splits this view further; for now this single extraction
    // is what kept the compiler from timing out on the Form expression.
    @ViewBuilder
    private var readOnlyItemDetails: some View {
        HStack {
            Text("Name")
            Spacer()
            Text(item.name).foregroundColor(.secondary)
        }

        VStack(spacing: 8) {
            HStack {
                Text("Total Quantity").fontWeight(.medium)
                Spacer()
                Text("\(item.totalQuantity)")
                    .font(.title2).fontWeight(.bold).foregroundColor(.blue)
            }
            ForEach(
                item.instancesGroupedByBin.compactMap { entry -> (bin: Bin, count: Int)? in
                    guard let bin = entry.bin else { return nil }
                    return (bin: bin, count: entry.instances.count)
                },
                id: \.bin.persistentModelID
            ) { group in
                HStack {
                    Text(group.bin.name)
                    Spacer()
                    Text("\(group.count)").foregroundColor(.green)
                }
            }
            if item.unallocatedInstanceCount > 0 {
                HStack {
                    Text("Unallocated")
                    Spacer()
                    Text("\(item.unallocatedInstanceCount)").foregroundColor(.orange)
                }
            }
        }

        if !isEditing {
            QuickQuantityAdjuster(item: item)
        }

        if let qr = item.qrCode, !qr.isEmpty {
            if item.isInBins {
                Button {
                    showingInstancePrinter = true
                } label: {
                    Label("Print QR Codes…", systemImage: "square.stack.3d.up")
                }
            }
        } else {
            Button {
                generateQRForCurrentItem()
            } label: {
                Label("Generate QR", systemImage: "qrcode")
            }
        }

        if let p = item.price {
            HStack {
                Text("Price")
                Spacer()
                Text(p, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                    .foregroundColor(.secondary)
            }
        }

        if let m = item.defaultMeasurement {
            HStack {
                Text("Default Measurement")
                Spacer()
                Text(formatMeasurement(m))
                    .foregroundColor(.secondary)
            }
        }

        if let bin = item.currentBin {
            HStack {
                Text("Current Storage")
                Spacer()
                Text(bin.name)
                    .foregroundColor(.secondary)
            }
        }

        HStack {
            Text("Shelf Life")
            Spacer()
            Text("\(item.shelfLifeYears) year\(item.shelfLifeYears == 1 ? "" : "s")")
                .foregroundColor(.secondary)
        }

        if !item.notes.isEmpty {
            VStack(alignment: .leading) {
                Text("Notes").font(.headline)
                Text(item.notes).foregroundColor(.secondary)
            }
        }

        HStack {
            Text("Date Added")
            Spacer()
            Text(item.dateAdded,
                 format: Date.FormatStyle(date: .abbreviated, time: .omitted))
                .foregroundColor(.secondary)
        }
    }

    /// Render a `StashableMeasurement` as "12 oz" using the unit
    /// registry's abbreviation. Falls back to the bare identifier
    /// when the unit isn't registered (custom unit deleted, legacy
    /// data, etc.).
    private func formatMeasurement(_ m: StashableMeasurement) -> String {
        let valueStr = m.value.formatted()
        let unitStr = UnitRegistry.resolve(m.unitIdentifier, in: modelContext)?.abbreviation
            ?? m.unitIdentifier
        return "\(valueStr) \(unitStr)"
    }

    @ViewBuilder
    private var foodItemBadge: some View {
        if #available(iOS 26.0, *), item is FoodItem {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "leaf.fill").foregroundColor(.green)
                    Text("Food Item")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }
            .listRowBackground(Color.green.opacity(0.08))
        }
    }

    @ViewBuilder
    private var nutritionSection: some View {
        if hasNutritionContent {
            Section {
                NutritionFactsCard(
                    facts: item.nutritionFacts ?? NutritionFacts(),
                    customRows: item.customNutritionRows
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)

            Section {
                Button {
                    showingNutritionEditor = true
                } label: {
                    Label("Edit Nutrition Facts", systemImage: "pencil")
                }
            }
        } else if isEditing {
            Section {
                Button {
                    showingNutritionEditor = true
                } label: {
                    Label("Add Nutrition Facts", systemImage: "plus")
                }
            }
        }
    }

    @ViewBuilder
    private var unitsSection: some View {
        if !isEditing && (item.isInBins || item.unallocatedInstanceCount > 0) {
            Section("Units") {
                ForEach(
                    item.instancesGroupedByBin.compactMap { entry -> (bin: Bin, instances: [ItemInstance])? in
                        guard let bin = entry.bin else { return nil }
                        return (bin: bin, instances: entry.instances)
                    },
                    id: \.bin.persistentModelID
                ) { group in
                    NavigationLink {
                        ItemInstanceListView(
                            title: "\(item.name) in \(group.bin.name)",
                            instances: group.instances
                        )
                    } label: {
                        unitsBinRow(name: group.bin.name,
                                    location: group.bin.location,
                                    count: group.instances.count,
                                    color: .blue)
                    }
                }

                if let unallocated = item.instancesGroupedByBin.first(where: { $0.bin == nil }) {
                    NavigationLink {
                        ItemInstanceListView(
                            title: "\(item.name) — Unallocated",
                            instances: unallocated.instances
                        )
                    } label: {
                        unitsBinRow(name: "Unallocated",
                                    location: "Not assigned to a bin",
                                    count: unallocated.instances.count,
                                    color: .orange)
                    }
                }

                consumedHistoryRow

                Button("Manage Units") { showingStorageManager = true }
                    .foregroundColor(.blue)
            }
        } else if !isEditing {
            Section("Units") {
                consumedHistoryRow

                Button("Manage Units") { showingStorageManager = true }
                    .foregroundColor(.blue)
            }
        }
    }

    /// Per-item drilldown into this item's consumed history. Hidden
    /// when nothing has been consumed — no point in a "0 units" row
    /// that just adds noise. Tapping pushes a list of consumed
    /// instances; from there the user can open any one and Restore.
    @ViewBuilder
    private var consumedHistoryRow: some View {
        let consumed = item.instances.filter { $0.isConsumed }
        if !consumed.isEmpty {
            let lastConsumedAt = consumed
                .compactMap(\.consumedDate)
                .max()
            NavigationLink {
                ItemInstanceListView(
                    title: "\(item.name) — Consumed",
                    instances: consumed
                )
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Consumed").font(.headline)
                        if let lastConsumedAt {
                            Text(lastConsumedAt, format: .dateTime.month(.abbreviated).day().year())
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Text("\(consumed.count)")
                        .font(.title2).fontWeight(.semibold).foregroundColor(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func unitsBinRow(name: String, location: String, count: Int, color: Color) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name).font(.headline)
                if !location.isEmpty {
                    Text(location).font(.caption).foregroundColor(.secondary)
                }
            }
            Spacer()
            Text("\(count)")
                .font(.title2).fontWeight(.semibold).foregroundColor(color)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var photosSection: some View {
        Section("Photos") {
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        if isEditing {
                            Button {
                                showingPhotoOptions = true
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.gray.opacity(0.15))
                                        .frame(width: 100, height: 100)
                                    Image(systemName: "plus")
                                        .font(.title)
                                        .foregroundColor(.blue)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(Array(photos.enumerated()), id: \.offset) { index, photoData in
                            photoThumbnail(at: index, data: photoData)
                        }
                    }
                    .padding(.horizontal)
                }
                if isEditing {
                    Text("Tap a photo to set it as the thumbnail")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if isEditing {
                Button("Add Photo") {
                    showingPhotoOptions = true
                }
                .confirmationDialog("Add Photo", isPresented: $showingPhotoOptions) {
                    Button("Take Photo") { showingCamera = true }
                    Button("Choose from Library") { showingPhotoPicker = true }
                }
            }
        }
    }

    @ViewBuilder
    private func photoThumbnail(at index: Int, data: Data) -> some View {
        if let uiImage = UIImage(data: data) {
            let isThumbnail = index == thumbnailIndex
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 100, height: 100)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if isEditing {
                        Button {
                            photos.remove(at: index)
                            if thumbnailIndex >= photos.count {
                                thumbnailIndex = max(0, photos.count - 1)
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.white)
                                .background(Color.red, in: Circle())
                        }
                        .offset(x: 5, y: -5)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if isThumbnail {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.white)
                            .background(Color.blue, in: Circle())
                            .padding(5)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isThumbnail ? Color.blue : Color.clear, lineWidth: 2)
                )
                .onTapGesture {
                    if isEditing { thumbnailIndex = index }
                }
        }
    }

    @ViewBuilder
    private var lastKnownLocationSection: some View {
        Section("Last Known Location") {
            if !isEditing && item.isInBins {
                Text("Item location follows bin locations")
                    .foregroundColor(.secondary)
                    .italic()
            } else if let data = lastLocationPhoto, let img = UIImage(data: data) {
                VStack {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if isEditing {
                        Button("Update Location Photo") {
                            showingLocationCamera = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else if isEditing {
                Button("Add Location Photo") {
                    showingLocationCamera = true
                }
                .buttonStyle(.bordered)
            } else {
                Text("No location photo added")
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private var editorItemDetails: some View {
        TextField("Item Name", text: $name)

        Stepper(
            "Unallocated Quantity: \(unallocatedQuantity)",
            value: $unallocatedQuantity, in: 0...Int.max
        )
        .onChange(of: unallocatedQuantity) { _, _ in
            checkForZeroQuantity()
        }

        // Factory barcode is scan-in only — the TextField is disabled
        // so users can't type a UPC/EAN in manually (prevents
        // accidental corruption of a real factory code with typos);
        // the scanner populates it.
        HStack {
            TextField("Factory Barcode", text: $barcode)
                .disabled(true)
                .foregroundStyle(.secondary)
            Button("Scan Barcode") { showingBarcodeScanner = true }
                .buttonStyle(.borderedProminent)
        }
        .fullScreenCover(isPresented: $showingBarcodeScanner) {
            BarcodeScannerFullView(
                onBarcodeScanned: { code in
                    barcode = code
                    showingBarcodeScanner = false
                },
                onCancel: { showingBarcodeScanner = false }
            )
        }

        TextField("QR Code", text: $qrCode)
            .font(.monospaced(.body)())

        HStack {
            Text("Price")
            Spacer()
            TextField("e.g. 9.99", text: $price)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
        }

        MeasurementEditor(
            valueText: $defaultMeasurementValueText,
            unitIdentifier: $defaultMeasurementUnitID,
            onCommit: {} // Save is on the navbar Save button — no need
                         // to commit on every keystroke. The current
                         // text/unit values are read in `attemptSave`.
        )

        HStack {
            Text("Current Storage")
            Spacer()
            Button {
                showingCurrentBinPicker = true
            } label: {
                HStack(spacing: 4) {
                    Text(currentBin?.name ?? "None")
                        .foregroundColor(currentBin == nil ? .secondary : .blue)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.tertiary)
                        .imageScale(.small)
                }
            }
            .buttonStyle(.plain)
        }

        Stepper(
            "Shelf Life: \(shelfLifeYears) year\(shelfLifeYears == 1 ? "" : "s")",
            value: $shelfLifeYears,
            in: 0...50
        )

        TextField("Notes", text: $notes, axis: .vertical)
            .lineLimit(3...6)

        DatePicker("Date Added",
                   selection: $dateAdded,
                   displayedComponents: .date)
    }

    var body: some View {
        NavigationView {
            Form {
                foodItemBadge
                Section("Item Details") {
                    if isEditing {
                        editorItemDetails
                    } else {
                        readOnlyItemDetails
                    }
                }
                nutritionSection
                
                // Tags Section
                Section("Tags") {
                    if selectedTags.isEmpty {
                        Button("Add Tags") {
                            showingTagSelector = true
                        }
                        .foregroundColor(.blue)
                    } else {
                        TagFlowLayout(tags: selectedTags)
                        
                        if isEditing {
                            Button("Manage Tags") {
                                showingTagSelector = true
                            }
                            .foregroundColor(.blue)
                        }
                    }
                }
                
                // Storage assignment moved to the per-instance level
                // (`ItemInstanceDetailView` → "Place in storage").
                // New items here land entirely in unallocated; the
                // user assigns each unit's storage individually after
                // save, which matches the V4 data model where storage
                // lives on `ItemInstance`, not `Item`.


                unitsSection
                
                photosSection

                lastKnownLocationSection
            }
            .navigationTitle(isEditing ? (item.name.isEmpty ? "New Item" : "Edit Item") : item.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isEditing {
                        Button("Cancel") {
                            if item.modelContext == nil {
                                dismiss()
                            } else {
                                // Reset to original values
                                name = item.name
                                unallocatedQuantity = item.unallocatedInstanceCount
                                barcode = item.barcode ?? ""
                                qrCode = item.qrCode ?? ""
                                price = item.price.map { String(format: "%.2f", $0) } ?? ""
                                if let m = item.defaultMeasurement {
                                    defaultMeasurementValueText = String(m.value)
                                    defaultMeasurementUnitID = m.unitIdentifier
                                } else {
                                    defaultMeasurementValueText = ""
                                    defaultMeasurementUnitID = ""
                                }
                                shelfLifeYears = item.shelfLifeYears
                                notes = item.notes
                                photos = item.photos
                                thumbnailIndex = item.thumbnailIndex
                                lastLocationPhoto = item.lastLocationPhoto
                                currentBin = item.currentBin
                                isEditing = false
                            }
                        }
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    if isEditing {
                        Button("Save") {
                            attemptSave()
                        }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        Menu {
                            Button("Edit") {
                                isEditing = true
                            }

                            Button("Delete Item", role: .destructive) {
                                showingDeleteAlert = true
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Item actions")
                        .accessibilityIdentifier("item-actions-menu")
                    }
                }
            }
        }
        .onChange(of: selectedBin) { _, newBin in
            if newBin != nil && binQuantity == 0 {
                binQuantity = 1
            }
        }
        .sheet(isPresented: $showingPhotoPicker) {
            PhotoPicker(selectedPhotos: $photos)
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker(selectedPhoto: Binding(
                get: { nil },
                set: { newValue in
                    if let photoData = newValue {
                        photos.append(photoData)
                    }
                }
            ))
        }
        .fullScreenCover(isPresented: $showingLocationCamera) {
            CameraPicker(selectedPhoto: $lastLocationPhoto)
        }
        .sheet(isPresented: $showingStorageManager) {
            ItemStorageManagerView(item: item)
        }
        .sheet(isPresented: $showingBinPicker) {
            BinPickerView(selectedBin: $selectedBin, isPresented: $showingBinPicker)
        }
        .sheet(isPresented: $showingCurrentBinPicker) {
            BinPickerView(selectedBin: $currentBin, isPresented: $showingCurrentBinPicker)
        }
        .sheet(isPresented: $showingNewBinSheet) {
            NewBinView(
                createdBin: $selectedBin,
                isPresented: $showingNewBinSheet,
                barcodeGenerator: barcodeGenerator
            )
        }
        .sheet(isPresented: $showingSmartAnalysis) {
            if !analysisImageDataList.isEmpty {
                SmartPhotoAnalysisView(
                    imageDataList: analysisImageDataList,
                    suggestedName: $name,
                    suggestedNotes: $notes,
                    detectedBarcode: $barcode,
                    onNutritionFactsDetected: { facts in
                        pendingNutritionFacts = facts
                    }
                )
            }
        }
        .onChange(of: photos) { oldPhotos, newPhotos in
            // Trigger smart analysis on every newly-added photo, not just
            // the last. Multi-select via PhotoPicker can drop several
            // photos in at once, and we want to pull suggestions and
            // nutrition info from all of them in a single sheet rather
            // than silently ignoring everything but the tail.
            guard newPhotos.count > oldPhotos.count else { return }
            let added = Array(newPhotos.suffix(newPhotos.count - oldPhotos.count))
            guard !added.isEmpty else { return }
            analysisImageDataList = added
            showingSmartAnalysis = true
        }
        .sheet(isPresented: $showingBarcodePrint) {
            if let qr = item.qrCode, !qr.isEmpty {
                BarcodePrintView(
                    contextItem: item,
                    qrText: qr
                )
            }
        }
        .sheet(isPresented: $showingInstancePrinter) {
            PrintInstanceSelectorView(source: .item(item))
        }
        .sheet(isPresented: $showingNutritionEditor) {
            NutritionFactsEditorView(item: item)
        }
        .sheet(isPresented: $showingTagSelector) {
            NavigationView {
                TagSelector(
                    selectedTags: $selectedTags,
                    allTags: allTags
                ) { newTag in
                    modelContext.insert(newTag)
                    try? modelContext.save()
                }
                .navigationTitle("Select Tags")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Cancel") {
                            showingTagSelector = false
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") {
                            showingTagSelector = false
                        }
                    }
                }
            }
        }
        .alert("Delete Item", isPresented: $showingDeleteAlert) {
            Button("Delete", role: .destructive) {
                deleteItem()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Are you sure you want to delete '\(item.name)'? This action cannot be undone.")
        }
        .alert("Zero Quantity", isPresented: $showingZeroQuantityAlert) {
            Button("Delete Item", role: .destructive) {
                deleteItem()
            }
            Button("Keep Item", role: .cancel) { }
        } message: {
            Text("This item has zero quantity in all locations. Would you like to delete the item completely?")
        }
        .alert("Possible Duplicate",
               isPresented: $showingDuplicatePrompt,
               presenting: pendingDuplicates.first) { match in
            Button("Merge with \"\(match.item.name)\"") {
                mergeIntoExisting(match.item)
            }
            Button("Add Anyway") {
                saveItem()
            }
            Button("Cancel", role: .cancel) { }
        } message: { match in
            Text(duplicatePromptMessage(for: match))
        }
        .alert(
            "Recompute Expirations?",
            isPresented: $showingShelfLifeRecomputeAlert
        ) {
            Button("Recompute All", role: .destructive) {
                recomputeAllExpirations()
            }
            Button("Keep Current", role: .cancel) { }
        } message: {
            Text("Shelf life changed. Update expiration on all \(item.activeInstances.count) active unit(s) to the new formula? This overwrites any per-unit overrides you set.")
        }
    }

    /// Builds the alert body: confidence level plus the reasons that
    /// drove the match so the user can judge whether to merge or add.
    private func duplicatePromptMessage(for match: DuplicateMatch) -> String {
        var lines = ["\"\(match.item.name)\" looks similar (\(match.confidence.label) confidence)."]
        if !match.reasons.isEmpty {
            lines.append("")
            lines.append(contentsOf: match.reasons.map { "• \($0)" })
        }
        if pendingDuplicates.count > 1 {
            lines.append("")
            lines.append("(\(pendingDuplicates.count - 1) more possible match\(pendingDuplicates.count - 1 == 1 ? "" : "es"))")
        }
        return lines.joined(separator: "\n")
    }

    /// Gate save on duplicate detection for brand-new items. Edits of an
    /// existing item skip the check — they're updating, not inserting.
    private func attemptSave() {
        guard isNewItem else {
            saveItem()
            return
        }

        let priceStr = price.trimmingCharacters(in: .whitespaces)
        // Duplicate-detection still expects a free-form weight string.
        // Format the structured measurement back to a "12 oz" form
        // for fuzzy matching against other items' weight strings.
        let weightForDupCheck: String? = {
            let valueStr = defaultMeasurementValueText.trimmingCharacters(in: .whitespaces)
            let unitStr = defaultMeasurementUnitID.trimmingCharacters(in: .whitespaces)
            guard !valueStr.isEmpty, !unitStr.isEmpty else { return nil }
            return "\(valueStr) \(unitStr)"
        }()
        let candidate = DuplicateCandidate(
            name: name,
            barcode: barcode.isEmpty ? nil : barcode,
            qrCode: qrCode.isEmpty ? nil : qrCode,
            notes: notes,
            price: priceStr.isEmpty ? nil : Double(priceStr.replacingOccurrences(of: ",", with: ".")),
            weight: weightForDupCheck,
            tagIDs: Set(selectedTags.map { $0.persistentModelID })
        )

        let matches = DuplicateDetector.findDuplicates(
            of: candidate,
            in: allItems.filter { $0.persistentModelID != item.persistentModelID }
        )

        if matches.isEmpty {
            saveItem()
        } else {
            pendingDuplicates = matches
            showingDuplicatePrompt = true
        }
    }

    /// User chose "Merge" on the duplicate prompt. Fold the current
    /// draft into the existing item rather than inserting a new record.
    private func mergeIntoExisting(_ existing: Existing) {
        // Add the draft's quantity to the existing item via the
        // dual-write helper so both the legacy `unallocatedQuantity`
        // field and the new `instances` collection get updated.
        let draftQty = max(1, unallocatedQuantity)
        if let bin = selectedBin, binQuantity > 0 {
            // Some draft units land directly in the chosen bin; the
            // remainder go to unallocated.
            let toBin = min(binQuantity, draftQty)
            if toBin > 0 {
                InventoryMutations.add(
                    count: toBin, of: existing, to: bin, in: modelContext, dateAdded: dateAdded
                )
                if let storage = existing.binStorages.first(where: {
                    $0.bin?.persistentModelID == bin.persistentModelID
                }) {
                    storage.dateAdded = dateAdded
                }
            }
            let remaining = draftQty - toBin
            if remaining > 0 {
                InventoryMutations.add(
                    count: remaining, of: existing, to: nil, in: modelContext, dateAdded: dateAdded
                )
            }
        } else {
            InventoryMutations.add(
                count: draftQty, of: existing, to: nil, in: modelContext, dateAdded: dateAdded
            )
        }

        if !notes.isEmpty {
            // Append draft notes to existing prose. V5 stores
            // customNutritionRows on a separate attribute, so notes is
            // pure user text.
            existing.notes = existing.notes.isEmpty
                ? notes
                : existing.notes + "\n" + notes
        }

        // Bring over any new photos the user added during this draft.
        for photo in photos where !existing.photos.contains(photo) {
            existing.photos.append(photo)
        }

        try? modelContext.save()
        dismiss()
    }

    /// Alias kept so the merge helper reads as "merge into existing
    /// Item" rather than dragging the parameter label into noise.
    private typealias Existing = Item
    
    private func saveItem() {
        // Capture new-item state before any mutations can pull item into modelContext
        // as a side effect of inserting related objects.
        let isNewItem = item.modelContext == nil

        // For brand-new items where smart analysis captured nutrition
        // facts, swap the base placeholder for a `FoodItem` so the row
        // picks up the leaf glyph and green tint that signal "food" in
        // list views. The actual `nutritionFacts` field lives on the
        // base `Item` (V3 schema), so for any *existing* item — whether
        // base `Item` or `FoodItem` — we just assign the value directly
        // below, no in-place re-typing required.
        if isNewItem,
           pendingNutritionFacts != nil,
           !(item is FoodItem),
           #available(iOS 26.0, *) {
            // Promotion to FoodItem subclass for nutrition-detected
            // items. Quantity comes from the form's stepper via
            // saveItem's delta logic — don't seed here.
            item = FoodItem(name: "")
        }
        if let facts = pendingNutritionFacts {
            item.nutritionFacts = facts
        }

        item.name = name.trimmingCharacters(in: .whitespacesAndNewlines)

        // Factory barcode: never auto-generate. Only update when a scan
        // or previous value supplied a non-empty string — the field is
        // UI-disabled anyway, so this only moves scanner-provided values.
        if !barcode.isEmpty {
            item.barcode = barcode
        }

        // App-generated QR identity: use the typed value if provided;
        // otherwise auto-mint for new items so every item gets a
        // printable identity at creation time.
        if !qrCode.isEmpty {
            item.qrCode = qrCode
        } else if isNewItem {
            item.qrCode = barcodeGenerator.generateUniqueBarcode(prefix: "ITM")
        }

        item.notes = notes
        item.dateAdded = dateAdded

        let priceStr = price.trimmingCharacters(in: .whitespaces)
        item.price = priceStr.isEmpty ? nil : Double(priceStr.replacingOccurrences(of: ",", with: "."))
        // Build StashableMeasurement from the editor state. Either
        // half empty → nil out the default (user cleared it). Both
        // populated → write the structured value. The legacy
        // `item.weight` is not touched on new edits — it will be
        // dropped in the V6 migration.
        let measurementValue = Double(
            defaultMeasurementValueText
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
        )
        let measurementUnit = defaultMeasurementUnitID.trimmingCharacters(in: .whitespaces)
        if let v = measurementValue, !measurementUnit.isEmpty {
            item.defaultMeasurement = StashableMeasurement(value: v, unitIdentifier: measurementUnit)
        } else {
            item.defaultMeasurement = nil
        }
        item.shelfLifeYears = shelfLifeYears

        item.photos = photos
        item.thumbnailIndex = min(thumbnailIndex, max(0, photos.count - 1))
        item.lastLocationPhoto = lastLocationPhoto
        item.tags = selectedTags
        item.currentBin = currentBin

        // Insert before any quantity mutations so InventoryMutations can
        // attach new ItemInstance rows to a model-context-backed item.
        if isNewItem {
            modelContext.insert(item)
        }

        // Reconcile quantity. The form's `unallocatedQuantity` /
        // `binQuantity` are draft values; route the delta through
        // InventoryMutations so the new `instances` shape and the
        // legacy fields update in lockstep.
        let desiredUnallocated = unallocatedQuantity
        let currentUnallocated = item.unallocatedInstanceCount
        let unallocatedDelta = desiredUnallocated - currentUnallocated
        if unallocatedDelta > 0 {
            InventoryMutations.add(count: unallocatedDelta, of: item, to: nil, in: modelContext, dateAdded: dateAdded)
        } else if unallocatedDelta < 0 {
            InventoryMutations.remove(count: -unallocatedDelta, of: item, from: nil, in: modelContext)
        }

        if let selectedBin = selectedBin, binQuantity > 0 {
            // Move from unallocated → selected bin (preferred), then
            // top up with fresh instances if not enough unallocated.
            let unallocatedAvailable = item.unallocatedInstanceCount
            let toMove = min(binQuantity, unallocatedAvailable)
            let toAdd = binQuantity - toMove
            if toMove > 0 {
                InventoryMutations.moveUnallocated(count: toMove, of: item, to: selectedBin, in: modelContext)
            }
            if toAdd > 0 {
                InventoryMutations.add(count: toAdd, of: item, to: selectedBin, in: modelContext, dateAdded: dateAdded)
            }
            if let storage = item.binStorages.first(where: {
                $0.bin?.persistentModelID == selectedBin.persistentModelID
            }) {
                storage.dateAdded = dateAdded
            }
        }

        try? modelContext.save()

        // After committing the edit: if the user changed shelf life on
        // an item with instances, surface the bulk recompute prompt.
        // Static expirations don't auto-update, so we offer to push the
        // new formula across every active unit. Skip for brand-new
        // items (their instances were just created with the right
        // formula already).
        let shelfLifeChanged = !isNewItem && originalShelfLifeYears != shelfLifeYears
        let hasActiveInstances = item.activeInstances.count > 0
        if shelfLifeChanged && hasActiveInstances {
            showingShelfLifeRecomputeAlert = true
            originalShelfLifeYears = shelfLifeYears
        }

        if isNewItem {
            dismiss()
        } else {
            isEditing = false
        }
    }

    /// Bulk-update every active instance's `expirationDate` to the
    /// fresh formula. Destructive — overrides the user may have set on
    /// individual units. Called from the post-save alert action.
    private func recomputeAllExpirations() {
        for inst in item.activeInstances {
            if let formula = inst.computedExpirationDate {
                inst.expirationDate = formula
            }
        }
        try? modelContext.save()
    }
    
    private func deleteItem() {
        item.resolveFaultsForDeletion()
        // Item.instances cascades; Item.binStorages also cascades.
        // SwiftData handles both children on delete.
        modelContext.delete(item)
        try? modelContext.save()
        dismiss()
    }

    private func checkForZeroQuantity() {
        // Use the new shape as source of truth — instances.count
        // reflects the live state after dual-write reconciles.
        let totalQuantity = unallocatedQuantity + item.instances.lazy
            .filter { $0.bin != nil }
            .count
        if totalQuantity == 0 {
            showingZeroQuantityAlert = true
        }
    }

    /// Generates an app QR identity for the current item, persists it,
    /// and immediately opens the print sheet so the user flows naturally
    /// into labeling. Mirrors the row-level "Generate QR" action in
    /// `InventoryListView` so both entry points behave the same way.
    private func generateQRForCurrentItem() {
        let newQR = barcodeGenerator.generateUniqueBarcode(prefix: "ITM")
        item.qrCode = newQR
        qrCode = newQR
        try? modelContext.save()

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)

        showingBarcodePrint = true
    }
}

// MARK: - Supporting Views

struct BinPickerView: View {
    @Binding var selectedBin: Bin?
    @Binding var isPresented: Bool
    @Query(sort: \Bin.name) private var bins: [Bin]
    @Environment(\.dismiss) private var dismiss

    @State private var showingScanner = false
    @State private var scanError: String?

    var body: some View {
        NavigationView {
            List {
                Button {
                    showingScanner = true
                } label: {
                    Label("Scan Storage Label", systemImage: "qrcode.viewfinder")
                }

                Button("None") {
                    selectedBin = nil
                    isPresented = false
                }
                .foregroundColor(selectedBin == nil ? .blue : .primary)

                ForEach(bins) { bin in
                    Button(action: {
                        selectedBin = bin
                        isPresented = false
                    }) {
                        HStack {
                            Image(systemName: bin.kind.iconName)
                                .foregroundColor(.accentColor)
                                .frame(width: 24)
                            VStack(alignment: .leading) {
                                Text(bin.name)
                                    .foregroundColor(.primary)
                                if !bin.location.isEmpty {
                                    Text(bin.location)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                if !bin.identifier.isEmpty {
                                    Text("ID: \(bin.identifier)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if selectedBin?.id == bin.id {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .navigationTitle("Select Storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") {
                        isPresented = false
                    }
                }
            }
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
        }
    }

    private func handleScannedStorage(_ code: String) {
        switch BarcodeResolver.resolve(code, items: [], bins: bins) {
        case .bin(let bin):
            selectedBin = bin
            isPresented = false
        case .item, .instance:
            scanError = "That code is for an item, not a storage container."
        case .notFound:
            scanError = "No storage matches that code. Pick from the list or create a new container."
        }
    }
}

struct NewBinView: View {
    @Binding var createdBin: Bin?
    @Binding var isPresented: Bool
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let barcodeGenerator: any BarcodeGenerating

    @State private var name: String = ""
    @State private var identifier: String = ""
    @State private var location: String = ""
    @State private var notes: String = ""
    
    var body: some View {
        NavigationView {
            Form {
                Section("Bin Details") {
                    TextField("Bin Name", text: $name)
                    TextField("Identifier", text: $identifier)
                    TextField("Location", text: $location)
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle("New Bin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        isPresented = false
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Create") {
                        createBin()
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
    }
    
    private func createBin() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIdentifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Auto-generate identifier if none provided
        let finalIdentifier = trimmedIdentifier.isEmpty ?
            barcodeGenerator.generateUniqueBarcode(prefix: "BIN") :
            trimmedIdentifier
        
        let newBin = Bin(
            name: trimmedName,
            identifier: finalIdentifier,
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        
        modelContext.insert(newBin)
        
        do {
            try modelContext.save()
            createdBin = newBin
            isPresented = false
        } catch {
            // Handle error - could show an alert
            print("Failed to create bin: \(error)")
        }
    }
}

#Preview {
    ItemDetailView()
        .modelContainer(for: [Item.self, FoodItem.self, Bin.self, ItemBinStorage.self], inMemory: true)
}
