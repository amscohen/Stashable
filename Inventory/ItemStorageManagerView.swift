//
//  ItemStorageManagerView.swift
//  Inventory
//
//  "Manage Units" sheet for distributing an item's existing units
//  across containers. The mental model is units-first:
//
//    - Total quantity changes ONLY via the Unallocated stepper. Going
//      up creates new ItemInstances (bin = nil); going down deletes
//      them. This is the single point where the count of physical
//      things changes.
//    - Per-bin steppers and the "Add to a bin" actions MOVE units
//      between unallocated and a specific bin. They never create new
//      units. Increasing a bin is gated by what's available in
//      unallocated; decreasing returns the units to unallocated.
//
//  This contract avoids the previous footgun where tapping "Add" on a
//  bin with zero unallocated units silently minted a new unit instead.
//

import SwiftUI
import SwiftData

struct ItemStorageManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Bin.name) private var bins: [Bin]

    let item: Item
    @State private var storages: [ItemBinStorage]
    @State private var showingAddSheet = false
    @State private var showingDeleteItemAlert = false
    @State private var storageToEdit: ItemBinStorage?
    @State private var showingEditStorage = false
    /// When non-nil, presents `BarcodePrintView` for the selected storage
    /// row so the user can print a per-instance (item-in-bin) label.
    @State private var storageToPrint: ItemBinStorage?

    init(item: Item) {
        self.item = item
        _storages = State(initialValue: item.binStorages)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Stepper("Unallocated: \(item.unallocatedInstanceCount)", value: Binding(
                        get: { item.unallocatedInstanceCount },
                        set: { newValue in
                            updateUnallocatedQuantity(to: newValue)
                        }
                    ), in: 0...Int.max)
                    .onChange(of: item.unallocatedInstanceCount) { _, _ in
                        checkForZeroQuantity()
                    }
                } header: {
                    Text("Total")
                } footer: {
                    Text("This stepper is the only way to add or remove units. Bin steppers below move existing units between unallocated and a bin.")
                }

                if !storages.isEmpty {
                    Section("Distribution") {
                        ForEach(storages) { storage in
                            if let bin = storage.bin {
                                binRow(for: storage, bin: bin)
                            }
                        }
                        .onDelete(perform: removeStorage)
                    }
                }

                let availableBins = bins.filter { bin in
                    !storages.contains { $0.bin?.id == bin.id }
                }
                if !availableBins.isEmpty {
                    Section {
                        ForEach(availableBins) { bin in
                            availableBinRow(bin: bin)
                        }
                    } header: {
                        Text("Move to a Bin")
                    } footer: {
                        if item.unallocatedInstanceCount == 0 {
                            Text("No unallocated units available. Increase the Unallocated stepper above first, or move units back from an existing bin.")
                        } else {
                            Text("Tap a bin to move one unallocated unit into it.")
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
                            .foregroundColor(.blue)
                    }
                }
            }
            .navigationTitle("Manage Units")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showingEditStorage) {
            if let storage = storageToEdit {
                EditStorageView(storage: storage, item: item, onUpdate: { updatedStorage in
                    if let index = storages.firstIndex(where: { $0.id == updatedStorage.id }) {
                        storages[index] = updatedStorage
                    }
                    checkForZeroQuantity()
                })
            }
        }
        .sheet(item: $storageToPrint) { storage in
            // Route single-storage print through the instance selector so
            // the user can pick specific labels (reprints + new mints)
            // rather than being forced into a one-label flow.
            PrintInstanceSelectorView(source: .storage(storage))
        }
        .alert("Delete Item", isPresented: $showingDeleteItemAlert) {
            Button("Delete Item", role: .destructive) {
                deleteItemCompletely()
            }
            Button("Keep Item", role: .cancel) { }
        } message: {
            Text("This item has zero quantity in all locations. Would you like to delete the item completely?")
        }
    }

    // MARK: - Row builders

    @ViewBuilder
    private func binRow(for storage: ItemBinStorage, bin: Bin) -> some View {
        // Upper bound = current bin count + remaining unallocated.
        // Past that we'd be creating new units, which only the
        // Unallocated stepper is allowed to do.
        let inBin = item.activeCount(in: bin)
        let maxAllowed = inBin + item.unallocatedInstanceCount
        VStack(spacing: 8) {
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
                    storageToPrint = storage
                } label: {
                    Label("Print", systemImage: "printer")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Print label for this storage")

                Button("Edit") {
                    storageToEdit = storage
                    showingEditStorage = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Stepper("Quantity in \(bin.name): \(inBin)",
                    value: Binding(
                        get: { inBin },
                        set: { newValue in
                            updateBinQuantity(storage: storage, to: newValue)
                        }
                    ),
                    in: 0...maxAllowed)
        }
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

    // MARK: - Mutations

    /// Move one unallocated unit into `bin`. No-op if there are none —
    /// the Move button is also disabled in that state, so this is just
    /// belt-and-suspenders.
    private func moveUnallocated(to bin: Bin) {
        guard item.unallocatedInstanceCount > 0 else { return }
        InventoryMutations.moveUnallocated(count: 1, of: item, to: bin, in: modelContext)
        storages = item.binStorages
        try? modelContext.save()
    }

    private func updateUnallocatedQuantity(to newValue: Int) {
        let delta = newValue - item.unallocatedInstanceCount
        if delta > 0 {
            InventoryMutations.add(count: delta, of: item, to: nil, in: modelContext)
        } else if delta < 0 {
            InventoryMutations.remove(count: -delta, of: item, from: nil, in: modelContext)
        }
        try? modelContext.save()
    }

    /// Bin stepper handler — only ever moves units between unallocated
    /// and the bin. The stepper's `in:` range caps the upper bound at
    /// `current + unallocated` so this should never need to clamp; the
    /// `min` is defensive against a stale binding.
    private func updateBinQuantity(storage: ItemBinStorage, to newValue: Int) {
        if newValue == 0 {
            removeBinStorage(storage)
            return
        }
        guard let bin = storage.bin else { return }
        let delta = newValue - item.activeCount(in: bin)
        if delta > 0 {
            let canMove = min(delta, item.unallocatedInstanceCount)
            guard canMove > 0 else { return }
            InventoryMutations.moveUnallocated(count: canMove, of: item, to: bin, in: modelContext)
        } else if delta < 0 {
            // Move units back to unallocated rather than deleting them.
            let toMoveBack = item.instances
                .filter { $0.bin?.persistentModelID == bin.persistentModelID }
                .prefix(-delta)
            for inst in toMoveBack {
                InventoryMutations.move(inst, to: nil, in: modelContext)
            }
        }
        try? modelContext.save()
    }

    private func removeBinStorage(_ storage: ItemBinStorage) {
        // Move every unit currently in this bin back to unallocated.
        // Going through InventoryMutations.move keeps the dual-write
        // symmetric on a per-instance basis.
        guard let bin = storage.bin else { return }
        let toMove = item.instances.filter {
            $0.bin?.persistentModelID == bin.persistentModelID
        }
        for inst in toMove {
            InventoryMutations.move(inst, to: nil, in: modelContext)
        }
        // The storage row is now zero-quantity (legacy mirror is kept
        // in sync by InventoryMutations.move above); drop it so the
        // "Move to a Bin" list re-includes this bin. This explicit
        // delete goes away in V7 when ItemBinStorage disappears.
        if storage.quantityInBin == 0 {
            modelContext.delete(storage)
        }
        if let index = storages.firstIndex(where: { $0.id == storage.id }) {
            storages.remove(at: index)
        }
        try? modelContext.save()
        checkForZeroQuantity()
    }

    private func checkForZeroQuantity() {
        if item.totalQuantity == 0 {
            showingDeleteItemAlert = true
        }
    }

    private func deleteItemCompletely() {
        item.resolveFaultsForDeletion()
        // Item.instances cascade-deletes; legacy storage rows also
        // cascade via Item.binStorages. SwiftData handles both.
        modelContext.delete(item)
        try? modelContext.save()
        dismiss()
    }

    private func removeStorage(offsets: IndexSet) {
        for index in offsets {
            let storage = storages[index]
            removeBinStorage(storage)
        }
    }
}

// MARK: - Edit sheet

struct EditStorageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let storage: ItemBinStorage
    let item: Item
    let onUpdate: (ItemBinStorage) -> Void

    @State private var quantity: Int
    @State private var notes: String

    /// Frozen at view appear: how many unallocated units this view can
    /// pull from. Re-bounding the stepper as `quantity` changes would
    /// keep the upper bound at the original (current + unallocated),
    /// which is what we want — past that, we'd be creating units.
    private let maxQuantity: Int

    init(storage: ItemBinStorage, item: Item, onUpdate: @escaping (ItemBinStorage) -> Void) {
        self.storage = storage
        self.item = item
        self.onUpdate = onUpdate
        let inBin = storage.bin.map { item.activeCount(in: $0) } ?? 0
        _quantity = State(initialValue: inBin)
        _notes = State(initialValue: storage.notes)
        self.maxQuantity = inBin + item.unallocatedInstanceCount
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Bin") {
                    HStack {
                        Text("Bin")
                        Spacer()
                        Text(storage.bin?.name ?? "Unknown")
                            .foregroundColor(.secondary)
                    }
                }

                Section {
                    Stepper("Quantity: \(quantity)", value: $quantity, in: 0...maxQuantity)

                    if quantity == 0 {
                        Text("Setting quantity to 0 moves all units in this bin back to unallocated and removes the row.")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                } header: {
                    Text("Quantity")
                } footer: {
                    Text("Bounded by current bin count plus available unallocated units. To exceed this, increase the Unallocated stepper on the previous screen.")
                }

                Section("Notes") {
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle("Edit Bin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") { saveChanges() }
                }
            }
        }
    }

    private func saveChanges() {
        guard let bin = storage.bin else {
            modelContext.delete(storage)
            try? modelContext.save()
            onUpdate(storage)
            dismiss()
            return
        }

        let delta = quantity - item.activeCount(in: bin)

        if delta > 0 {
            // Move units in from unallocated. Stepper bound prevents
            // exceeding what's available; min() is defensive.
            let toMove = min(delta, item.unallocatedInstanceCount)
            if toMove > 0 {
                InventoryMutations.moveUnallocated(count: toMove, of: item, to: bin, in: modelContext)
            }
        } else if delta < 0 {
            // Move units out of the bin back to unallocated.
            let toMoveBack = item.instances
                .filter { $0.bin?.persistentModelID == bin.persistentModelID }
                .prefix(-delta)
            for inst in toMoveBack {
                InventoryMutations.move(inst, to: nil, in: modelContext)
            }
        }

        storage.notes = notes

        if quantity == 0 {
            modelContext.delete(storage)
        }

        try? modelContext.save()
        onUpdate(storage)
        dismiss()
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Item.self, Bin.self, ItemBinStorage.self, configurations: config)

    let item = Item(name: "Sample Item")
    container.mainContext.insert(item)

    return ItemStorageManagerView(item: item)
        .modelContainer(container)
}
