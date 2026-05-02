//
//  BinDetailView.swift
//  Inventory
//
//  Create/edit form for a storage container (bin, shelf, …). Creation
//  path is driven by `initialKind` from BinListView's "Add …" menu.
//  Editing shows a kind picker and a parent-container picker for nesting.
//

import SwiftUI
import SwiftData

struct BinDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let bin: Bin?

    /// Default kind for newly-created containers. Ignored when editing an
    /// existing bin — that container's own `kind` drives the form.
    private let initialKind: StorageKind

    @State private var kind: StorageKind
    @State private var name: String
    @State private var identifier: String
    @State private var location: String
    @State private var notes: String
    @State private var locationPhoto: Data?
    @State private var parent: Bin?
    @State private var showingPhotoPicker = false
    @State private var showingCameraPicker = false
    @State private var tempPhotoArray: [Data] = []
    @State private var showingDeleteAlert = false
    @State private var showingParentPicker = false
    @State private var showingInstancePrinter = false
    @State private var showingContainerLabelPrint = false

    init(bin: Bin? = nil, initialKind: StorageKind = .bin) {
        self.bin = bin
        self.initialKind = initialKind
        _kind = State(initialValue: bin?.kind ?? initialKind)
        _name = State(initialValue: bin?.name ?? "")
        _identifier = State(initialValue: bin?.identifier ?? "")
        _location = State(initialValue: bin?.location ?? "")
        _notes = State(initialValue: bin?.notes ?? "")
        _locationPhoto = State(initialValue: bin?.locationPhoto)
        _parent = State(initialValue: bin?.parent)
    }

    var body: some View {
        NavigationView {
            Form {
                typeSection
                basicInfoSection
                labelSection
                parentSection
                photoSection
                notesSection
                childrenSection
                itemsSection
            }
            .navigationTitle(bin == nil ? "New \(kind.displayName)" : "Edit \(kind.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
        }
        .sheet(isPresented: $showingPhotoPicker) {
            PhotoPicker(selectedPhotos: $tempPhotoArray, maxSelectionCount: 1)
        }
        .sheet(isPresented: $showingCameraPicker) {
            SafeCameraView(selectedPhoto: $locationPhoto)
        }
        .sheet(isPresented: $showingParentPicker) {
            ContainerPickerView(selected: $parent, excluded: bin)
        }
        .onChange(of: tempPhotoArray) { _, newPhotos in
            if let firstPhoto = newPhotos.first {
                locationPhoto = firstPhoto
                tempPhotoArray = []
            }
        }
        .alert("Delete \(kind.displayName)", isPresented: $showingDeleteAlert) {
            Button("Delete", role: .destructive) {
                deleteContainer()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            if let bin = bin {
                Text("Are you sure you want to delete '\(bin.name)'? Items stored directly in it will lose their location. Nested containers will be promoted to top-level. This action cannot be undone.")
            }
        }
    }

    // MARK: - Body sections

    private var typeSection: some View {
        Section("Type") {
            Picker("Type", selection: $kind) {
                ForEach(StorageKind.allCases) { k in
                    Label(k.displayName, systemImage: k.iconName).tag(k)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var basicInfoSection: some View {
        Section("Basic Information") {
            TextField("\(kind.displayName) Name", text: $name)
            TextField("Identifier", text: $identifier)
            TextField("Location", text: $location)
        }
    }

    /// Print a label for the container itself — its identifier encoded as a
    /// QR. Only offered when editing an existing container so the identifier
    /// is already saved; new containers need to be saved first.
    @ViewBuilder
    private var labelSection: some View {
        if let bin = bin, !bin.identifier.isEmpty {
            Section("Container Label") {
                Button {
                    showingContainerLabelPrint = true
                } label: {
                    Label("Print \(kind.displayName) Label…", systemImage: "printer")
                }
            }
            .sheet(isPresented: $showingContainerLabelPrint) {
                BarcodePrintView(contextBin: bin, qrText: bin.identifier)
            }
        }
    }

    @ViewBuilder
    private var parentSection: some View {
        Section("Parent Container") {
            Button {
                showingParentPicker = true
            } label: {
                HStack {
                    if let parent {
                        Image(systemName: parent.kind.iconName)
                            .foregroundColor(.secondary)
                        Text("\(parent.kind.displayName): \(parent.name)")
                    } else {
                        Text("None (top-level)")
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .foregroundColor(.primary)

            if parent != nil {
                Button("Remove from Parent", role: .destructive) {
                    parent = nil
                }
            }
        }
    }

    @ViewBuilder
    private var photoSection: some View {
        Section("Location Photo") {
            if let photoData = locationPhoto,
               let uiImage = UIImage(data: photoData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button("Photo Library") {
                    tempPhotoArray = []
                    showingPhotoPicker = true
                }
                Button("Camera") {
                    showingCameraPicker = true
                }
            }

            if locationPhoto != nil {
                Button("Remove Photo") {
                    locationPhoto = nil
                }
                .foregroundColor(.red)
            }
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    @ViewBuilder
    private var childrenSection: some View {
        if let bin = bin, !bin.children.isEmpty {
            Section("Nested Containers") {
                ForEach(bin.children) { child in
                    HStack {
                        Image(systemName: child.kind.iconName)
                            .foregroundColor(.secondary)
                        Text(child.name)
                        Spacer()
                        Text(child.kind.displayName)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var itemsSection: some View {
        if let bin = bin, !bin.instances.isEmpty {
            Section("Items in \(kind.displayName)") {
                ForEach(bin.instancesGroupedByItem, id: \.item.persistentModelID) { group in
                    NavigationLink {
                        ItemInstanceListView(
                            title: "\(group.item.name) in \(bin.name)",
                            instances: group.instances
                        )
                    } label: {
                        HStack {
                            Text(group.item.name)
                            Spacer()
                            Text("Qty: \(group.instances.count)")
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Button {
                    showingInstancePrinter = true
                } label: {
                    Label("Print Labels…", systemImage: "printer")
                }
            }
            .sheet(isPresented: $showingInstancePrinter) {
                PrintInstanceSelectorView(source: .bin(bin))
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button("Cancel") { dismiss() }
        }

        ToolbarItem(placement: .navigationBarTrailing) {
            if bin == nil {
                Button("Save") { saveContainer() }
                    .disabled(name.isEmpty)
            } else {
                Menu {
                    Button("Save") { saveContainer() }
                        .disabled(name.isEmpty)

                    Button("Delete \(kind.displayName)", role: .destructive) {
                        showingDeleteAlert = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    // MARK: - Persistence

    private func saveContainer() {
        if let existing = bin {
            existing.name = name
            existing.identifier = identifier
            existing.location = location
            existing.notes = notes
            existing.locationPhoto = locationPhoto
            existing.kind = kind
            existing.parent = parent
        } else {
            // Auto-generated identifier prefix follows the container kind
            // so barcodes carry a human-readable hint.
            let finalIdentifier = identifier.isEmpty
                ? BarcodeGenerator.shared.generateUniqueBarcode(prefix: kind == .shelf ? "SHF" : "BIN")
                : identifier

            let newContainer = Bin(
                kind: kind,
                name: name,
                identifier: finalIdentifier,
                location: location,
                notes: notes,
                parent: parent
            )
            newContainer.locationPhoto = locationPhoto
            modelContext.insert(newContainer)
        }

        do {
            try modelContext.save()
        } catch {
            print("Failed to save container: \(error)")
        }
        dismiss()
    }

    private func deleteContainer() {
        guard let container = bin else { return }
        // Bin.instances has a `.nullify` rule, so SwiftData orphans
        // every instance (instance.bin = nil) on container delete.
        // Mirror that into the legacy bookkeeping: each storage's
        // quantity moves back into the parent item's unallocated count
        // before the storage row is cascade-deleted by Bin.itemStorages.
        for storage in container.itemStorages {
            if let item = storage.item {
                item.unallocatedQuantity += storage.quantityInBin
            }
            modelContext.delete(storage)
        }
        modelContext.delete(container)
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Container picker

/// Picks a parent container for nesting. Excludes `excluded` and every
/// descendant of `excluded` so the user can't create a cycle.
struct ContainerPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Bin.name) private var allContainers: [Bin]
    @Binding var selected: Bin?
    let excluded: Bin?

    /// Containers the user can pick. Removes `excluded` itself plus any
    /// container whose ancestor chain contains `excluded`, which would
    /// otherwise allow parent↔child cycles.
    private var eligible: [Bin] {
        guard let excluded else { return allContainers }
        return allContainers.filter { candidate in
            candidate.persistentModelID != excluded.persistentModelID
                && !isDescendant(candidate, of: excluded)
        }
    }

    private func isDescendant(_ node: Bin, of ancestor: Bin) -> Bool {
        var cursor: Bin? = node.parent
        while let p = cursor {
            if p.persistentModelID == ancestor.persistentModelID { return true }
            cursor = p.parent
        }
        return false
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button {
                        selected = nil
                        dismiss()
                    } label: {
                        HStack {
                            Text("None (top-level)")
                                .foregroundColor(.primary)
                            Spacer()
                            if selected == nil {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                }

                ForEach(StorageKind.allCases) { kind in
                    let group = eligible.filter { $0.kind == kind }
                    if !group.isEmpty {
                        Section(kind.pluralName) {
                            ForEach(group) { container in
                                Button {
                                    selected = container
                                    dismiss()
                                } label: {
                                    HStack {
                                        Image(systemName: container.kind.iconName)
                                            .foregroundColor(.secondary)
                                        VStack(alignment: .leading) {
                                            Text(container.name)
                                                .foregroundColor(.primary)
                                            if let p = container.parent {
                                                Text("in \(p.name)")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        Spacer()
                                        if selected?.persistentModelID == container.persistentModelID {
                                            Image(systemName: "checkmark")
                                                .foregroundColor(.accentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Parent Container")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
