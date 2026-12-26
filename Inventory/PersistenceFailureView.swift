//
//  PersistenceFailureView.swift
//  Inventory
//
//  Recovery UI shown when the SwiftData container can't open at launch.
//
//  Invariant: while this view is on screen, NO `ModelContainer` exists for
//  the real store. That matters because both recovery paths
//  (`performImport`, `performReset`) call `PersistenceLoader.removeStoreOnDisk`
//  before building a fresh container — SwiftData holds write locks on an
//  open sqlite file and the removal would fail otherwise. The view is
//  only ever presented from `PersistenceRoot` when container init already
//  threw, which guarantees that precondition.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct PersistenceFailureView: View {
    let error: Error
    /// Called once a fresh, working container exists. The parent swaps out
    /// of the failure state and shows the normal UI.
    let onRecovered: (ModelContainer) -> Void

    @State private var showingImporter = false
    @State private var showingResetConfirm = false
    @State private var showingDetails = false
    @State private var recoveryError: RecoveryError?
    @State private var isWorking = false

    /// Wrapper so we can use `.alert(item:)`. `Error` itself isn't
    /// `Identifiable`.
    struct RecoveryError: Identifiable {
        let id = UUID()
        let message: String
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    Text("The on-disk database couldn't be loaded. To avoid silently losing edits, the app won't start until this is resolved. Pick a recovery option below.")
                        .foregroundStyle(.secondary)

                    DisclosureGroup("Technical details", isExpanded: $showingDetails) {
                        Text(String(describing: error))
                            .font(.footnote.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(6)
                            .textSelection(.enabled)
                    }

                    VStack(spacing: 12) {
                        // Pre-migration JSON recovery: if the legacy→V7
                        // wipe succeeded but the import or reopen after
                        // it failed, the on-disk snapshot covers the
                        // exact data that got destroyed. Prefer the
                        // newer (V7 bridge) file when both exist; the
                        // V6 fallback is for installs upgraded through
                        // the historical two-stage path.
                        if let preV7 = PersistenceLoader.preV7MigrationJSONURL,
                           FileManager.default.fileExists(atPath: preV7.path) {
                            Button {
                                performImport(from: preV7)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Restore Pre-Migration Snapshot",
                                          systemImage: "arrow.uturn.backward.circle")
                                    Text("Captured just before the V7 schema upgrade — your most recent data.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .disabled(isWorking)
                        } else if let preV6 = PersistenceLoader.preV6MigrationJSONURL,
                                  FileManager.default.fileExists(atPath: preV6.path) {
                            Button {
                                performImport(from: preV6)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Restore Pre-Migration Snapshot",
                                          systemImage: "arrow.uturn.backward.circle")
                                    Text("Captured just before the V6 schema upgrade — your most recent data.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .disabled(isWorking)
                        }

                        if let latestSnapshot = PersistenceLoader.storeSnapshots().first {
                            Button {
                                performSnapshotRestore(latestSnapshot)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Restore Last Pre-Launch Snapshot",
                                          systemImage: "arrow.uturn.backward.circle")
                                    if let modified = fileTimestamp(of: latestSnapshot) {
                                        Text(modified, format: .relative(presentation: .named))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isWorking)
                        }

                        if let latest = PersistenceLoader.autoBackupFiles().first {
                            Button {
                                performImport(from: latest)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Restore Last Auto-Backup (JSON)",
                                          systemImage: "clock.arrow.circlepath")
                                    if let modified = fileTimestamp(of: latest) {
                                        Text(modified, format: .relative(presentation: .named))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isWorking)
                        }

                        Button {
                            showingImporter = true
                        } label: {
                            Label("Import Backup File…", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isWorking)

                        Button(role: .destructive) {
                            showingResetConfirm = true
                        } label: {
                            Label("Reset to Empty Inventory", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isWorking)
                    }

                    Text("Both options permanently delete the unreadable store on this device. Import then restores from the file you pick; Reset leaves you with a blank inventory. If you think the store is recoverable, quit the app instead and copy it off the device before using either option.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if isWorking {
                        HStack {
                            ProgressView()
                            Text("Working…").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Recovery")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json],
                onCompletion: handleImportPick
            )
            .confirmationDialog(
                "Reset inventory?",
                isPresented: $showingResetConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete and start fresh", role: .destructive) {
                    performReset()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes the current database on this device. If you have a backup file, use Import Backup instead.")
            }
            .alert(
                "Recovery failed",
                isPresented: Binding(
                    get: { recoveryError != nil },
                    set: { if !$0 { recoveryError = nil } }
                ),
                presenting: recoveryError
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { err in
                Text(err.message)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.title)
            Text("Can't open inventory")
                .font(.title2.bold())
        }
    }

    // MARK: - Recovery actions

    private func handleImportPick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            recoveryError = RecoveryError(message: error.localizedDescription)
        case .success(let url):
            performImport(from: url)
        }
    }

    private func fileTimestamp(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Restore a raw-SQLite snapshot over the live store, then attempt
    /// to open it again. Unlike JSON import this preserves the bytes
    /// exactly — useful when migration corrupted the live store and
    /// we want to roll back to a known-good prior state.
    private func performSnapshotRestore(_ snapshot: URL) {
        isWorking = true
        defer { isWorking = false }

        do {
            try PersistenceLoader.restoreStoreSnapshot(snapshot)
            let container = try PersistenceLoader.makeContainer()
            onRecovered(container)
        } catch {
            recoveryError = RecoveryError(message: error.localizedDescription)
        }
    }

    /// Decode the chosen backup BEFORE destroying the old store — if the
    /// file is bad we want to leave the user with their original (broken)
    /// state rather than a freshly-wiped empty one.
    private func performImport(from url: URL) {
        isWorking = true
        defer { isWorking = false }

        do {
            let needsScope = url.startAccessingSecurityScopedResource()
            defer { if needsScope { url.stopAccessingSecurityScopedResource() } }

            let data = try Data(contentsOf: url)
            let backup = try InventoryBackupService.decode(data)

            // Backup is valid — now it's safe to nuke the old store and
            // rebuild from the backup contents.
            try PersistenceLoader.removeStoreOnDisk()
            let container = try PersistenceLoader.makeContainer()
            let context = ModelContext(container)
            try InventoryBackupService.replaceAll(with: backup, in: context)
            onRecovered(container)
        } catch {
            recoveryError = RecoveryError(message: error.localizedDescription)
        }
    }

    private func performReset() {
        isWorking = true
        defer { isWorking = false }

        do {
            try PersistenceLoader.removeStoreOnDisk()
            let container = try PersistenceLoader.makeContainer()
            onRecovered(container)
        } catch {
            recoveryError = RecoveryError(message: error.localizedDescription)
        }
    }
}
