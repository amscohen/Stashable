//
//  PrintQueueView.swift
//  Inventory
//
//  Review and flush `LabelPrintQueue`. Pick a template (default
//  Avery 5163), optionally skip the first N positions on a partially-
//  used sheet, preview the sheet layout, and print. After a successful
//  print, the labels that were just sent to paper are removed from the
//  queue so the user doesn't re-print them.
//
//  The renderer (`LabelSheetRenderer`) already handles multi-page jobs,
//  so a queue larger than one sheet will print across multiple pages in
//  a single AirPrint job.
//

import SwiftUI
import UIKit

struct PrintQueueView: View {
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var queue = LabelPrintQueue.shared

    @State private var selectedTemplate: LabelTemplate = .avery5163
    @State private var startOffset: Int = 0

    @State private var previewImage: UIImage?
    @State private var isRendering = false
    @State private var paperChooser: LabelPaperChooser?

    /// How many of the queued jobs fit on the currently-selected template
    /// (respecting `startOffset`). Used to clear only the printed subset
    /// after AirPrint succeeds when the user chose "Print one sheet".
    private var jobsOnFirstSheet: Int {
        let capacity = max(0, selectedTemplate.labelsPerSheet - startOffset)
        return min(capacity, queue.jobs.count)
    }

    private var totalPages: Int {
        guard !queue.isEmpty else { return 0 }
        let total = queue.jobs.count + startOffset
        return Int(ceil(Double(total) / Double(selectedTemplate.labelsPerSheet)))
    }

    private var previewCacheKey: String {
        let ids = queue.jobs.map(\.id.uuidString).joined(separator: ",")
        return "\(selectedTemplate.id)|\(startOffset)|\(ids)"
    }

    var body: some View {
        NavigationStack {
            Form {
                if queue.isEmpty {
                    Section {
                        Text("The print queue is empty. Add labels from the Print screen.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    templateSection
                    if selectedTemplate.labelsPerSheet > 1 {
                        offsetSection
                    }
                    queueSection
                    previewSection
                    actionsSection
                }
            }
            .navigationTitle("Print Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if !queue.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(role: .destructive) {
                            queue.clear()
                        } label: {
                            Label("Clear", systemImage: "trash")
                        }
                    }
                }
            }
            .task(id: previewCacheKey) {
                await refreshPreview()
            }
        }
    }

    // MARK: - Sections

    private var templateSection: some View {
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
    }

    private var offsetSection: some View {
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

    private var queueSection: some View {
        Section {
            ForEach(queue.jobs) { job in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.name.isEmpty ? "(no title)" : job.name)
                            .font(.body)
                            .foregroundStyle(job.name.isEmpty ? .secondary : .primary)
                        Text(job.qr)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        queue.remove(id: job.id)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
        } header: {
            HStack {
                Text("Queued Labels")
                Spacer()
                Text("\(queue.count) • \(totalPages) page\(totalPages == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } footer: {
            let remaining = queue.count - jobsOnFirstSheet
            if remaining > 0 {
                Text("First sheet will print \(jobsOnFirstSheet) label\(jobsOnFirstSheet == 1 ? "" : "s"). \(remaining) will remain in the queue.")
            } else {
                Text("All \(queue.count) label\(queue.count == 1 ? "" : "s") fit on one sheet.")
            }
        }
    }

    private var previewSection: some View {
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
            } else {
                Text("No preview available.").foregroundStyle(.secondary)
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                printOneSheet()
            } label: {
                Label("Print One Sheet", systemImage: "printer")
            }
            .disabled(queue.isEmpty)

            Button {
                printAll()
            } label: {
                Label("Print All (\(totalPages) page\(totalPages == 1 ? "" : "s"))", systemImage: "printer.filled.and.paper")
            }
            .buttonStyle(.borderedProminent)
            .disabled(queue.isEmpty)
        } footer: {
            Text("After a successful print, printed labels are removed from the queue.")
        }
    }

    // MARK: - Rendering

    @MainActor
    private func refreshPreview() async {
        guard !queue.isEmpty else {
            previewImage = nil
            return
        }
        isRendering = true
        defer { isRendering = false }

        let renderer = LabelSheetRenderer(
            template: selectedTemplate,
            jobs: queue.jobs,
            startOffset: startOffset
        )
        previewImage = renderer.renderPreviewImage(scale: 2)
    }

    // MARK: - Print

    /// Print only the labels that fit on the first sheet, respecting
    /// `startOffset`. Used when the user has a partially-used sheet in
    /// the printer and wants to fill it without committing everything.
    private func printOneSheet() {
        let slice = Array(queue.jobs.prefix(jobsOnFirstSheet))
        guard !slice.isEmpty else { return }
        submitPrint(jobs: slice, removeCount: slice.count)
    }

    /// Print the full queue, spanning as many pages as needed.
    private func printAll() {
        let allJobs = queue.jobs
        guard !allJobs.isEmpty else { return }
        submitPrint(jobs: allJobs, removeCount: allJobs.count)
    }

    private func submitPrint(jobs: [LabelJob], removeCount: Int) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = "QR Label Queue — \(jobs.count) label\(jobs.count == 1 ? "" : "s")"
        info.duplex = .none
        controller.printInfo = info

        let renderer = LabelSheetRenderer(
            template: selectedTemplate,
            jobs: jobs,
            startOffset: startOffset
        )
        controller.printPageRenderer = renderer

        let chooser = LabelPaperChooser(template: selectedTemplate)
        paperChooser = chooser
        controller.delegate = chooser

        controller.present(animated: true) { _, completed, error in
            if let error {
                Swift.print("Queue print failed: \(error.localizedDescription)")
                return
            }
            if completed {
                queue.removeFirst(removeCount)
                // Reset the offset — once a sheet's been printed from the top,
                // the next one starts from position 0.
                startOffset = 0
                if queue.isEmpty { dismiss() }
            }
        }
    }
}

#Preview {
    PrintQueueView()
}
