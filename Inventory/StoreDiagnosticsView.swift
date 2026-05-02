//
//  StoreDiagnosticsView.swift
//  Inventory
//
//  Surfaces `StoreDiagnostics.inspect(at:)` output. Used as a
//  pre-flight check before structural schema changes — confirms what
//  the on-disk store actually contains so we can decide whether
//  SwiftData's lightweight migration has run vs. whether the store
//  is still at an older shape.
//

import SwiftUI

struct StoreDiagnosticsView: View {
    @State private var report: StoreDiagnostics.Report?
    @State private var copyConfirmation: String?

    var body: some View {
        List {
            if let report {
                location(report)
                versionSection(report)
                hashSection(report)
                tablesSection(report)
                if let issue = report.issue {
                    Section("Issue") {
                        Text(issue)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            } else {
                Section { ProgressView() }
            }
        }
        .navigationTitle("Store Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let url = PersistenceLoader.defaultStoreURL {
                report = StoreDiagnostics.inspect(at: url)
            }
        }
        .alert(
            "Copied",
            isPresented: Binding(
                get: { copyConfirmation != nil },
                set: { if !$0 { copyConfirmation = nil } }
            ),
            presenting: copyConfirmation
        ) { _ in
            Button("OK", role: .cancel) { copyConfirmation = nil }
        } message: { msg in
            Text(msg)
        }
    }

    @ViewBuilder
    private func location(_ report: StoreDiagnostics.Report) -> some View {
        Section("Location") {
            LabeledContent("Path") {
                Text(report.storeURL.path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            LabeledContent("Exists") {
                Text(report.storeExists ? "Yes" : "No")
            }
            if let size = report.fileSizeBytes {
                LabeledContent("Size") {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func versionSection(_ report: StoreDiagnostics.Report) -> some View {
        Section {
            if report.versionIdentifiers.isEmpty {
                Text("(none)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            } else {
                ForEach(report.versionIdentifiers, id: \.self) { id in
                    Text(id).font(.system(.body, design: .monospaced))
                }
            }
        } header: {
            Text("NSStoreModelVersionIdentifiers")
        } footer: {
            Text("The version label the store was last written with. \"4.0.0\" means the most recent writer was the V4-named schema; \"5.0.0\" would mean V5.")
        }
    }

    @ViewBuilder
    private func hashSection(_ report: StoreDiagnostics.Report) -> some View {
        Section {
            if report.entityHashesBase64.isEmpty {
                Text("(none)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            } else {
                ForEach(report.entityHashesBase64.keys.sorted(), id: \.self) { name in
                    let hash = report.entityHashesBase64[name] ?? ""
                    Button {
                        UIPasteboard.general.string = hash
                        copyConfirmation = "Hash for \(name) copied."
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name)
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(.primary)
                            Text(hash)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("NSStoreModelVersionHashes")
        } footer: {
            Text("Per-entity SHA-256 of the entity shape. SwiftData compares these to the in-memory schema's hashes when opening — a mismatch triggers migration. Tap to copy.")
        }
    }

    @ViewBuilder
    private func tablesSection(_ report: StoreDiagnostics.Report) -> some View {
        Section {
            if report.tableNames.isEmpty {
                Text("(none)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            } else {
                ForEach(report.tableNames, id: \.self) { name in
                    Text(name).font(.system(.callout, design: .monospaced))
                }
            }
        } header: {
            Text("Tables")
        } footer: {
            Text("Core Data prefixes its tables with Z. Each top-level @Model entity becomes a Z<NAME> table.")
        }
    }
}
