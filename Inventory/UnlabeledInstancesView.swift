//
//  UnlabeledInstancesView.swift
//  Inventory
//
//  Inventory-wide list of `ItemInstance` rows that have no QR label
//  yet. Reached from the Print sub-tab of `BarcodeManagementView`.
//  Multi-select rows, then either drop the resulting labels into the
//  shared `LabelPrintQueue` or open the queue and print immediately.
//
//  Minting routes through `InventoryMutations.setQRCode` so the V4
//  legacy `ItemBinStorage.instanceQRDates` map stays in sync with the
//  new `ItemInstance.qrCode` shape.
//

import SwiftUI
import SwiftData

struct UnlabeledInstancesView: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var queue = LabelPrintQueue.shared

    /// Predicate-side filtering on optional fields can be finicky in
    /// SwiftData; query everything ordered by date and filter in memory.
    /// Volumes here are bounded by user inventory size, so it's cheap.
    @Query(sort: \ItemInstance.dateAdded, order: .reverse)
    private var allInstances: [ItemInstance]

    @State private var selected: Set<PersistentIdentifier> = []
    @State private var confirmation: String?
    @State private var showingQueue = false

    private var instances: [ItemInstance] {
        allInstances.filter { $0.qrCode == nil }
    }

    private struct ItemGroup: Identifiable {
        let item: Item
        let instances: [ItemInstance]
        var id: PersistentIdentifier { item.persistentModelID }
    }

    private var groups: [ItemGroup] {
        let byItem = Dictionary(grouping: instances) { $0.item }
        return byItem.compactMap { (item, list) -> ItemGroup? in
            guard let item else { return nil }
            return ItemGroup(item: item, instances: list)
        }
        .sorted {
            $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending
        }
    }

    var body: some View {
        Form {
            if instances.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("Every unit has a QR label.")
                    }
                }
            } else {
                ForEach(groups) { group in
                    groupSection(group)
                }
                actionsSection
            }
        }
        .navigationTitle("Unlabeled Units")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !selected.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Clear") { selected.removeAll() }
                }
            }
        }
        .sheet(isPresented: $showingQueue) {
            PrintQueueView()
        }
    }

    @ViewBuilder
    private func groupSection(_ group: ItemGroup) -> some View {
        Section {
            HStack {
                Button {
                    toggleAll(in: group)
                } label: {
                    Label(
                        allSelected(in: group) ? "Deselect All" : "Select All",
                        systemImage: allSelected(in: group)
                            ? "checkmark.circle.fill"
                            : "circle"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Text("\(selectedCount(in: group)) of \(group.instances.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(group.instances) { inst in
                row(for: inst)
            }
        } header: {
            Text(group.item.name)
        }
    }

    @ViewBuilder
    private func row(for inst: ItemInstance) -> some View {
        let id = inst.persistentModelID
        Toggle(isOn: Binding(
            get: { selected.contains(id) },
            set: { isOn in
                if isOn { selected.insert(id) } else { selected.remove(id) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(inst.bin?.name ?? "Unallocated")
                    .font(.subheadline)
                    .foregroundStyle(inst.bin == nil ? .orange : .primary)
                Text(inst.dateAdded, format: .dateTime.year().month().day())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                enqueue()
            } label: {
                Label(
                    "Add \(selected.count) to Queue",
                    systemImage: "tray.and.arrow.down"
                )
            }
            .disabled(selected.isEmpty)

            Button {
                enqueueAndOpenQueue()
            } label: {
                Label(
                    "Print \(selected.count) Now…",
                    systemImage: "printer"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(selected.isEmpty)
        } footer: {
            if let c = confirmation {
                Text(c).foregroundStyle(.green)
            } else {
                Text("Selecting an instance mints a fresh QR for it on enqueue.")
                    .font(.caption)
            }
        }
    }

    private func allSelected(in group: ItemGroup) -> Bool {
        !group.instances.isEmpty &&
            group.instances.allSatisfy { selected.contains($0.persistentModelID) }
    }

    private func selectedCount(in group: ItemGroup) -> Int {
        group.instances.filter { selected.contains($0.persistentModelID) }.count
    }

    private func toggleAll(in group: ItemGroup) {
        let ids = group.instances.map(\.persistentModelID)
        if allSelected(in: group) {
            ids.forEach { selected.remove($0) }
        } else {
            ids.forEach { selected.insert($0) }
        }
    }

    /// Mints a fresh QR for each selected instance (via the dual-write
    /// helper so legacy `instanceQRDates` is updated too) and returns
    /// the corresponding `LabelJob` list. Runs `modelContext.save()`
    /// once after all mutations.
    private func buildJobs() -> [LabelJob] {
        var jobs: [LabelJob] = []
        for inst in instances where selected.contains(inst.persistentModelID) {
            let qr = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
            InventoryMutations.setQRCode(qr, on: inst)
            let title: String = {
                let itemName = inst.item?.name ?? "Item"
                if let bin = inst.bin { return "\(itemName) – \(bin.name)" }
                return itemName
            }()
            jobs.append(LabelJob(name: title, qr: qr, date: inst.dateAdded))
        }
        try? modelContext.save()
        return jobs
    }

    private func enqueue() {
        let jobs = buildJobs()
        guard !jobs.isEmpty else { return }
        for job in jobs { queue.enqueue(job) }
        let n = jobs.count
        confirmation = "Added \(n) label\(n == 1 ? "" : "s"). Queue: \(queue.count)."
        selected.removeAll()
    }

    private func enqueueAndOpenQueue() {
        let jobs = buildJobs()
        guard !jobs.isEmpty else { return }
        for job in jobs { queue.enqueue(job) }
        selected.removeAll()
        showingQueue = true
    }
}
