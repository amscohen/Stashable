//
//  BarcodePrintView.swift
//  Inventory
//
//  The single print screen for app-generated QR labels. Given an item,
//  bin, or storage context, it lets the user adjust the label content
//  (title / QR / date), pick a label stock (Avery sheet or roll),
//  choose how many copies and where to start on a partially-used sheet,
//  and then hand off to AirPrint via `LabelSheetRenderer`.
//
//  Every label printed by the app goes through `LabelSheetRenderer`
//  (a `UIPrintPageRenderer` subclass) so the OS receives real page
//  geometry rather than a raw bitmap. That's the fix for the
//  "empty preview" bug that the old `printingItem = UIImage` path
//  produced on label printers.
//
//  Label content is always: Title + Date + centered QR + payload text,
//  produced by `BarcodeGenerator.generateLabel(...)`.
//

import SwiftUI
import SwiftData
import UIKit

struct BarcodePrintView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    // Optional context: when provided, an instance QR is minted and
    // persisted on the storage so scanning a printed per-bin label
    // identifies the specific physical unit.
    var contextItem: Item? = nil
    var contextStorage: ItemBinStorage? = nil
    /// Set when printing a label for a storage container itself (not an
    /// item). Used to seed the default title with the container's name.
    var contextBin: Bin? = nil
    /// Set when printing for a specific physical unit. If the instance
    /// has no QR yet, one is minted and persisted in `onAppear` so the
    /// printed label resolves back to this unit on scan.
    var contextInstance: ItemInstance? = nil

    /// The QR payload to render. For items this is typically
    /// `item.qrCode`; for bins it's `bin.identifier`; for storage
    /// contexts it's the per-instance QR seeded in `init`.
    let qrText: String

    // Label content
    @State private var editableQR: String
    @State private var date: Date = Date()
    @State private var includeTitle = true
    @State private var customTitle = ""

    // Sheet layout
    @State private var selectedTemplate: LabelTemplate = .avery5163
    @State private var copiesPerLabel: Int = 1
    @State private var startOffset: Int = 0

    // Rendering
    @State private var previewImage: UIImage?
    @State private var isRendering = false

    // The print controller holds the delegate weakly; keep it alive here
    // for the lifetime of the view.
    @State private var paperChooser: LabelPaperChooser?

    // Queue + navigation
    @ObservedObject private var queue = LabelPrintQueue.shared
    @State private var showingQueue = false
    @State private var enqueuedConfirmation: String?

    /// Seed `editableQR` from the best available QR source.
    init(
        contextItem: Item? = nil,
        contextStorage: ItemBinStorage? = nil,
        contextBin: Bin? = nil,
        contextInstance: ItemInstance? = nil,
        qrText: String
    ) {
        self.contextItem = contextItem
        self.contextStorage = contextStorage
        self.contextBin = contextBin
        self.contextInstance = contextInstance
        self.qrText = qrText

        // Prefer any existing per-instance QR for this (item, bin) >
        // item-level QR > the explicit parameter. Reads from the new
        // ItemInstance.qrCode shape; falls back to the legacy
        // instanceQRDates map until V5 drops it.
        let seeded: String = {
            if let qr = contextInstance?.qrCode, !qr.isEmpty {
                return qr
            }
            if let storage = contextStorage,
               let item = storage.item, let bin = storage.bin {
                let mostRecent = item.instances
                    .filter {
                        $0.bin?.persistentModelID == bin.persistentModelID && $0.qrCode != nil
                    }
                    .max(by: { $0.dateAdded < $1.dateAdded })
                if let qr = mostRecent?.qrCode { return qr }
                // Legacy fallback — drained by V5 cleanup.
                if let legacy = storage.instanceQRDates
                    .sorted(by: { $0.value > $1.value }).first?.key {
                    return legacy
                }
            }
            if let item = contextItem, let itemQR = item.qrCode, !itemQR.isEmpty {
                return itemQR
            }
            return qrText
        }()
        _editableQR = State(initialValue: seeded)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Label Content") {
                    TextField("QR Code", text: $editableQR)
                        .font(.monospaced(.body)())
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Toggle("Include title", isOn: $includeTitle)
                    if includeTitle {
                        TextField("Custom title (optional)", text: $customTitle)
                    }
                }

                Section {
                    Picker("Label stock", selection: $selectedTemplate) {
                        ForEach(LabelTemplate.catalog) { template in
                            Text(template.name).tag(template)
                        }
                    }
                } header: {
                    Text("Label Stock")
                } footer: {
                    Text(selectedTemplate.description)
                }

                if selectedTemplate.labelsPerSheet > 1 {
                    Section {
                        Stepper(value: $startOffset, in: 0...(selectedTemplate.labelsPerSheet - 1)) {
                            HStack {
                                Text("Skip first")
                                Spacer()
                                Text("\(startOffset) label\(startOffset == 1 ? "" : "s")")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    } header: {
                        Text("Start Position")
                    } footer: {
                        Text("Use a partially-used sheet by skipping labels already printed. Labels advance left-to-right, top-to-bottom.")
                    }
                }

                Section {
                    Stepper(value: $copiesPerLabel, in: 1...500) {
                        HStack {
                            Text("Copies")
                            Spacer()
                            Text("\(copiesPerLabel)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text("Copies")
                } footer: {
                    Text("\(totalLabels) label\(totalLabels == 1 ? "" : "s") across \(pagesNeeded) page\(pagesNeeded == 1 ? "" : "s").")
                }

                Section("Preview") {
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 480)
                            .frame(maxWidth: .infinity)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(6)
                    } else if isRendering {
                        HStack {
                            ProgressView()
                            Text("Rendering…").foregroundStyle(.secondary)
                        }
                    } else if editableQR.isEmpty {
                        Text("No QR payload — nothing to render.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No preview available.").foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        addToQueue()
                    } label: {
                        Label("Add to Queue", systemImage: "tray.and.arrow.down")
                    }
                    .disabled(editableQR.isEmpty)

                    Button {
                        printLabels()
                    } label: {
                        Label("Print Now", systemImage: "printer")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(editableQR.isEmpty)

                    if enqueuedConfirmation != nil {
                        Button {
                            dismiss()
                        } label: {
                            Label("Done", systemImage: "checkmark.circle")
                        }
                    }
                } footer: {
                    if let msg = enqueuedConfirmation {
                        Text(msg).foregroundStyle(.green)
                    }
                }
            }
            .navigationTitle("Print QR Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(enqueuedConfirmation == nil ? "Cancel" : "Done") { dismiss() }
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
            .task(id: previewCacheKey) {
                await refreshPreview()
            }
        }
        .onAppear {
            // Mint + persist a per-instance QR if the caller passed an
            // explicit `ItemInstance` that doesn't have one yet. Done
            // here rather than init because `modelContext` isn't
            // accessible there.
            if let instance = contextInstance, instance.qrCode == nil {
                let newQR = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
                InventoryMutations.setQRCode(newQR, on: instance)
                editableQR = newQR
                date = instance.dateAdded
                try? modelContext.save()
                return
            }

            // Mint + persist a per-instance QR for the storage context
            // if no labeled instance exists yet. Promotes an unlabeled
            // instance via InventoryMutations.setQRCode so the legacy
            // instanceQRDates map stays in sync with the new shape.
            guard let storage = contextStorage,
                  let item = storage.item,
                  let bin = storage.bin else { return }

            let alreadyLabeled = item.instances.contains {
                $0.bin?.persistentModelID == bin.persistentModelID && $0.qrCode != nil
            }
            if !alreadyLabeled {
                let unlabeled = item.instances.first {
                    $0.bin?.persistentModelID == bin.persistentModelID && $0.qrCode == nil
                }
                let target: ItemInstance
                if let unlabeled {
                    target = unlabeled
                } else {
                    // Storage row has no instances at all — extreme edge
                    // case (would mean dual-write drift). Mint a fresh
                    // instance so the label has a real referent.
                    target = InventoryMutations
                        .add(count: 1, of: item, to: bin, in: modelContext)
                        .first ?? ItemInstance(item: item, bin: bin)
                }
                let newQR = BarcodeGenerator.shared.generateUniqueBarcode(prefix: "QR")
                InventoryMutations.setQRCode(newQR, on: target)
                editableQR = newQR
                date = target.dateAdded
                try? modelContext.save()
            }
        }
    }

    // MARK: - Derived values

    /// Effective title: custom override > context title > empty.
    private var resolvedTitle: String {
        if !includeTitle { return "" }
        if !customTitle.isEmpty { return customTitle }
        if let inst = contextInstance, let item = inst.item {
            if let bin = inst.bin {
                return "\(item.name) – \(bin.name)"
            }
            return item.name
        }
        if let item = contextItem { return item.name }
        if let storage = contextStorage,
           let binName = storage.bin?.name,
           let itemName = storage.item?.name {
            return "\(itemName) – \(binName)"
        }
        if let bin = contextBin { return bin.name }
        return ""
    }

    /// Expand the single label content by the copy count — each copy gets its
    /// own `LabelJob` so `Identifiable` is happy.
    private var expandedJobs: [LabelJob] {
        guard !editableQR.isEmpty else { return [] }
        return (0..<copiesPerLabel).map { _ in
            LabelJob(name: resolvedTitle, qr: editableQR, date: date)
        }
    }

    private var totalLabels: Int { expandedJobs.count }

    private var pagesNeeded: Int {
        guard !expandedJobs.isEmpty else { return 0 }
        let total = expandedJobs.count + startOffset
        return Int(ceil(Double(total) / Double(selectedTemplate.labelsPerSheet)))
    }

    /// Cache key for `.task(id:)` — any input that affects the preview.
    private var previewCacheKey: String {
        "\(selectedTemplate.id)|\(editableQR)|\(resolvedTitle)|\(date.timeIntervalSince1970)|\(copiesPerLabel)|\(startOffset)"
    }

    // MARK: - Rendering

    @MainActor
    private func refreshPreview() async {
        guard !editableQR.isEmpty else {
            previewImage = nil
            return
        }
        isRendering = true
        defer { isRendering = false }

        let renderer = LabelSheetRenderer(
            template: selectedTemplate,
            jobs: expandedJobs,
            startOffset: startOffset
        )
        previewImage = renderer.renderPreviewImage(scale: 2)
    }

    // MARK: - Queue

    private func addToQueue() {
        guard !editableQR.isEmpty else { return }
        let job = LabelJob(name: resolvedTitle, qr: editableQR, date: date)
        queue.enqueue(job, copies: copiesPerLabel)
        let suffix = copiesPerLabel == 1 ? "" : " × \(copiesPerLabel)"
        enqueuedConfirmation = "Added to queue\(suffix). \(queue.count) label\(queue.count == 1 ? "" : "s") waiting."
    }

    // MARK: - Print handoff

    private func printLabels() {
        guard !expandedJobs.isEmpty else { return }

        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = "QR Label – \(resolvedTitle.isEmpty ? editableQR : resolvedTitle)"
        info.duplex = .none
        controller.printInfo = info

        let renderer = LabelSheetRenderer(
            template: selectedTemplate,
            jobs: expandedJobs,
            startOffset: startOffset
        )
        controller.printPageRenderer = renderer

        // Force paper size to match the template (roll labels especially).
        let chooser = LabelPaperChooser(template: selectedTemplate)
        paperChooser = chooser
        controller.delegate = chooser

        controller.present(animated: true) { _, completed, error in
            if let error {
                // Present-time errors are rare (usually "no printers reachable").
                Swift.print("Label print failed: \(error.localizedDescription)")
                return
            }
            if completed { dismiss() }
        }
    }
}

#Preview {
    BarcodePrintView(qrText: "QR-ABC-123")
}
