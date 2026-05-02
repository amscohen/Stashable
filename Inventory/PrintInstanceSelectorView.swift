//
//  PrintInstanceSelectorView.swift
//  Inventory
//
//  Pick specific item instances (by per-instance QR) and/or mint fresh
//  instance labels across one or more (item, bin) groups, then route
//  them into the shared `LabelPrintQueue`.
//
//  Three entry points share this view:
//    - `.bin(Bin)`    — every item stored in the bin, grouped by item.
//    - `.item(Item)`  — every bin that holds some of this item.
//    - `.storage(ItemBinStorage)` — a single item-in-bin row (legacy
//      caller; resolves to the corresponding (item, bin) group).
//
//  Selection model per group:
//    - Already-labeled instances (`ItemInstance.qrCode != nil`) appear
//      as toggle rows so the user can reprint specific physical labels.
//    - A stepper mints N new QRs by promoting unlabeled instances first
//      and adding fresh ones if not enough exist. All routes through
//      `InventoryMutations.setQRCode` so the legacy `instanceQRDates`
//      map stays in sync during the V4 dual-write window.
//

import SwiftUI
import SwiftData

struct PrintInstanceSelectorView: View {
    enum Source {
        case bin(Bin)
        case item(Item)
        case storage(ItemBinStorage)
    }

    let source: Source

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var queue = LabelPrintQueue.shared

    /// (item, bin) pair plus its current instances. Identity is derived
    /// from the pair's persistent IDs so steady-state state survives
    /// instance churn (mints/deletes don't break selection bindings).
    private struct InstanceGroup: Identifiable {
        let item: Item
        let bin: Bin
        let instances: [ItemInstance]

        var id: String {
            "\(item.persistentModelID.hashValue)|\(bin.persistentModelID.hashValue)"
        }
    }

    /// Per-group: set of existing instance QRs the user checked.
    @State private var selectedQRs: [String: Set<String>] = [:]
    /// Per-group: how many new instance QRs to mint on commit.
    @State private var newInstanceCounts: [String: Int] = [:]

    @State private var confirmation: String?
    @State private var showingQueue = false

    private var groups: [InstanceGroup] {
        switch source {
        case .bin(let bin):
            return bin.instancesGroupedByItem.compactMap { entry in
                let withBin = entry.instances.filter { $0.bin?.persistentModelID == bin.persistentModelID }
                return InstanceGroup(item: entry.item, bin: bin, instances: withBin)
            }
        case .item(let item):
            return item.instancesGroupedByBin.compactMap { entry in
                guard let bin = entry.bin else { return nil }
                return InstanceGroup(item: item, bin: bin, instances: entry.instances)
            }
        case .storage(let s):
            guard let item = s.item, let bin = s.bin else { return [] }
            let matching = item.instances.filter {
                $0.bin?.persistentModelID == bin.persistentModelID
            }
            return [InstanceGroup(item: item, bin: bin, instances: matching)]
        }
    }

    private var navigationTitle: String {
        switch source {
        case .bin(let b): return "Print — \(b.name)"
        case .item(let i): return "Print — \(i.name)"
        case .storage(let s):
            let item = s.item?.name ?? "Item"
            let bin = s.bin?.name ?? "Bin"
            return "\(item) in \(bin)"
        }
    }

    private var totalSelected: Int {
        groups.reduce(0) { acc, g in
            acc + (selectedQRs[g.id]?.count ?? 0) + (newInstanceCounts[g.id] ?? 0)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if groups.isEmpty {
                    Section {
                        Text("Nothing to label here yet.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(groups) { group in
                        groupSection(group)
                    }
                }
                actionsSection
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(confirmation == nil ? "Cancel" : "Done") { dismiss() }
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
        }
    }

    // MARK: - Group section

    @ViewBuilder
    private func groupSection(_ group: InstanceGroup) -> some View {
        let labeled = group.instances.filter { $0.qrCode != nil }
        let unlabeledCount = group.instances.count - labeled.count

        let sortedLabeled = labeled.sorted { ($0.qrCode ?? "") < ($1.qrCode ?? "") }

        Section {
            if sortedLabeled.isEmpty {
                Text("No labeled instances yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sortedLabeled) { inst in
                    instanceToggleRow(group: group, instance: inst)
                }
            }

            Stepper(
                value: Binding(
                    get: { newInstanceCounts[group.id] ?? 0 },
                    set: { newInstanceCounts[group.id] = max(0, $0) }
                ),
                in: 0...999
            ) {
                HStack {
                    Text("New labels")
                    Spacer()
                    Text("\(newInstanceCounts[group.id] ?? 0)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if unlabeledCount > 0 {
                        Text("· \(unlabeledCount) unlabeled")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("\(group.item.name) in \(group.bin.name)")
        } footer: {
            Text("Qty \(group.instances.count) · \(labeled.count) labeled")
                .font(.caption)
        }
    }

    @ViewBuilder
    private func instanceToggleRow(group: InstanceGroup, instance: ItemInstance) -> some View {
        let qr = instance.qrCode ?? ""
        Toggle(isOn: Binding(
            get: { (selectedQRs[group.id] ?? []).contains(qr) },
            set: { isOn in
                var set = selectedQRs[group.id] ?? []
                if isOn { set.insert(qr) } else { set.remove(qr) }
                selectedQRs[group.id] = set
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(qr)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(instance.dateAdded, format: .dateTime.year().month().day())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private var actionsSection: some View {
        Section {
            Button {
                enqueue()
            } label: {
                Label("Add \(totalSelected) to Queue", systemImage: "tray.and.arrow.down")
            }
            .disabled(totalSelected == 0)

            Button {
                enqueueAndOpenQueue()
            } label: {
                Label("Print Selected…", systemImage: "printer")
            }
            .buttonStyle(.borderedProminent)
            .disabled(totalSelected == 0)
        } footer: {
            if let c = confirmation {
                Text(c).foregroundStyle(.green)
            } else {
                Text("New labels promote unlabeled instances first, then mint fresh ones.")
                    .font(.caption)
            }
        }
    }

    // MARK: - Build jobs

    /// Build label jobs for the current selection. Promotes unlabeled
    /// instances to carry a freshly-generated QR (preferred — avoids
    /// inflating the instance count) and only mints brand-new
    /// instances when the user requested more labels than there are
    /// unlabeled units in the group.
    private func buildJobs() -> [LabelJob] {
        var jobs: [LabelJob] = []
        for group in groups {
            let title = "\(group.item.name) – \(group.bin.name)"

            // Reprints for existing labeled instances.
            for qr in (selectedQRs[group.id] ?? []) {
                if let inst = group.instances.first(where: { $0.qrCode == qr }) {
                    jobs.append(LabelJob(name: title, qr: qr, date: inst.dateAdded))
                }
            }

            // New labels — promote unlabeled instances first.
            let count = newInstanceCounts[group.id] ?? 0
            guard count > 0 else { continue }
            let unlabeled = group.instances.filter { $0.qrCode == nil }
            var remaining = count

            for inst in unlabeled where remaining > 0 {
                let qr = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
                InventoryMutations.setQRCode(qr, on: inst)
                jobs.append(LabelJob(name: title, qr: qr, date: inst.dateAdded))
                remaining -= 1
            }

            // If user wants more labels than there are unlabeled
            // instances, mint brand-new ones via InventoryMutations so
            // the legacy storage row also gets bumped.
            if remaining > 0 {
                let added = InventoryMutations.add(
                    count: remaining,
                    of: group.item,
                    to: group.bin,
                    in: modelContext
                )
                for inst in added {
                    let qr = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
                    InventoryMutations.setQRCode(qr, on: inst)
                    jobs.append(LabelJob(name: title, qr: qr, date: inst.dateAdded))
                }
            }
        }
        try? modelContext.save()
        return jobs
    }

    private func enqueue() {
        let jobs = buildJobs()
        guard !jobs.isEmpty else { return }
        for job in jobs { queue.enqueue(job) }
        confirmation = "Added \(jobs.count) label\(jobs.count == 1 ? "" : "s"). Queue: \(queue.count)."
        selectedQRs.removeAll()
        newInstanceCounts.removeAll()
    }

    private func enqueueAndOpenQueue() {
        let jobs = buildJobs()
        guard !jobs.isEmpty else { return }
        for job in jobs { queue.enqueue(job) }
        selectedQRs.removeAll()
        newInstanceCounts.removeAll()
        showingQueue = true
    }
}
