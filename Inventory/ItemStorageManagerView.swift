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
//    - Per-bin steppers and the "Move to a Bin" actions MOVE units
//      between unallocated and a specific bin. They never create new
//      units. Increasing a bin is gated by what's available in
//      unallocated; decreasing returns the units to unallocated.
//

import SwiftUI
import SwiftData

struct ItemStorageManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Bin.name) private var bins: [Bin]

    let item: Item
    @State private var showingDeleteItemAlert = false
    /// When non-nil, presents `BarcodePrintView` for the selected bin
    /// so the user can print a per-instance (item-in-bin) label.
    @State private var binToPrint: Bin?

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

                let occupied = item.activeBins
                if !occupied.isEmpty {
                    Section("Distribution") {
                        ForEach(occupied, id: \.persistentModelID) { bin in
                            binRow(for: bin)
                        }
                    }
                }

                let occupiedIDs = Set(occupied.map(\.persistentModelID))
                let availableBins = bins.filter { !occupiedIDs.contains($0.persistentModelID) }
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
        .sheet(item: $binToPrint) { bin in
            PrintInstanceSelectorView(source: .itemInBin(item: item, bin: bin))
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
    private func binRow(for bin: Bin) -> some View {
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
                    binToPrint = bin
                } label: {
                    Label("Print", systemImage: "printer")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Print labels for this bin")
            }
            Stepper("Quantity in \(bin.name): \(inBin)",
                    value: Binding(
                        get: { inBin },
                        set: { newValue in
                            updateBinQuantity(bin: bin, to: newValue)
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

    private func moveUnallocated(to bin: Bin) {
        guard item.unallocatedInstanceCount > 0 else { return }
        InventoryMutations.moveUnallocated(count: 1, of: item, to: bin, in: modelContext)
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

    /// Per-bin stepper handler. Only ever moves units between
    /// unallocated and the bin — never creates new ones.
    private func updateBinQuantity(bin: Bin, to newValue: Int) {
        let delta = newValue - item.activeCount(in: bin)
        if delta > 0 {
            let canMove = min(delta, item.unallocatedInstanceCount)
            guard canMove > 0 else { return }
            InventoryMutations.moveUnallocated(count: canMove, of: item, to: bin, in: modelContext)
        } else if delta < 0 {
            // Active only — a consumed unit's bin is its historical
            // location and must not be rewritten by a stepper tap.
            let toMoveBack = item.instances
                .filter { $0.isActive && $0.bin?.persistentModelID == bin.persistentModelID }
                .prefix(-delta)
            for inst in toMoveBack {
                InventoryMutations.move(inst, to: nil, in: modelContext)
            }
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
        modelContext.delete(item)
        try? modelContext.save()
        dismiss()
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Item.self, Bin.self, configurations: config)

    let item = Item(name: "Sample Item")
    container.mainContext.insert(item)

    return ItemStorageManagerView(item: item)
        .modelContainer(container)
}
