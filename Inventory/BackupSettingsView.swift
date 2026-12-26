//
//  BackupSettingsView.swift
//  Inventory
//
//  Tells the user what iCloud Backup covers, surfaces current data stats,
//  and (on appear) ensures the SwiftData store and external-storage folder
//  are NOT marked `isExcludedFromBackup` — so system backups keep working
//  even if some future change accidentally excludes them.
//
//  There is no public API to check whether iCloud Backup is enabled, nor
//  to deep-link to the Backup page. We open the app's Settings pane and
//  tell the user where to find the toggle.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct BackupSettingsView: View {
    @Environment(\.modelContext) private var modelContext

    @Query private var items: [Item]
    @Query private var bins: [Bin]
    @Query private var tags: [Tag]

    @State private var storeBytes: Int64 = 0
    @State private var exclusionWarning: String?

    // Export state
    @State private var exportDocument: InventoryBackupDocument?
    @State private var showingExporter = false

    // Import state
    @State private var showingImporter = false
    @State private var pendingImport: InventoryBackup?
    @State private var showingReplaceConfirm = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    // Auto-backup list state (refreshed on appear + after each save).
    @State private var autoBackupFiles: [URL] = []
    @State private var preV6BackupURL: URL?
    @State private var preV7BackupURL: URL?

    // Print queue
    @ObservedObject private var printQueue = LabelPrintQueue.shared
    @State private var showingPrintQueue = false

    // USDA FoodData Central settings — persisted via UserDefaults so they
    // survive launches but stay outside the SwiftData store (no schema risk).
    @AppStorage("usdaAPIKey") private var usdaAPIKey: String = ""
    @AppStorage("usdaAutoLookup") private var usdaAutoLookup: Bool = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Backed up with your iPhone")
                                .font(.headline)
                            Text("Your inventory is stored inside the app and is included in iCloud Backup and encrypted Mac backups automatically. Restore a new phone from backup to get everything back.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "icloud.and.arrow.up")
                            .foregroundStyle(.blue)
                    }
                }

                Section("Your data") {
                    stat("Items", value: items.count)
                    stat("Storage containers", value: bins.count)
                    stat("Tags", value: tags.count)
                    stat("Photos", value: totalPhotoCount)
                    HStack {
                        Text("Approximate size")
                        Spacer()
                        Text(formattedSize)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open iOS Settings", systemImage: "gear")
                    }
                } header: {
                    Text("Check iCloud Backup")
                } footer: {
                    Text("To make sure backups are on: **Settings → [your name] → iCloud → iCloud Backup → Back Up This iPhone**. While you're there, confirm **Inventory** is listed under **Apps Using iCloud → Show All** with its switch on.")
                }

                if let warning = exclusionWarning {
                    Section {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    NavigationLink {
                        CustomUnitListView()
                    } label: {
                        Label("Custom Units", systemImage: "ruler")
                    }
                } header: {
                    Text("Measurement")
                } footer: {
                    Text("Define your own units (e.g. \"stick\", \"can\", \"ream\") on top of the built-in weight, volume, length, and count units.")
                }

                Section {
                    SecureField("API key", text: $usdaAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("Auto-lookup on barcode scan", isOn: $usdaAutoLookup)
                        .disabled(usdaAPIKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    Link(destination: URL(string: "https://fdc.nal.usda.gov/api-key-signup")!) {
                        Label("Get a free API key", systemImage: "arrow.up.right.square")
                    }
                } header: {
                    Text("Nutrition Lookup (USDA)")
                } footer: {
                    Text("With a key from USDA FoodData Central, scanning a UPC during Quick Add will fetch nutrition facts and prefill the editable fields. Free tier allows 1000 requests per hour. UPCs are sent to USDA — no other data leaves your device.")
                }

                Section {
                    Button {
                        showingPrintQueue = true
                    } label: {
                        HStack {
                            Label("Print Queue", systemImage: "printer")
                            Spacer()
                            Text("\(printQueue.count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(printQueue.isEmpty)
                } header: {
                    Text("Printing")
                } footer: {
                    if printQueue.isEmpty {
                        Text("Labels you queue from item, container, or instance screens land here. Open the queue when you're ready to print a sheet.")
                    } else {
                        Text("\(printQueue.count) label\(printQueue.count == 1 ? "" : "s") waiting. Tap to choose a label template and print.")
                    }
                }

                Section {
                    if let preV7 = preV7BackupURL {
                        Button {
                            restoreAutoBackup(from: preV7)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Pre-V7 Migration Snapshot",
                                      systemImage: "arrow.uturn.backward.circle.fill")
                                Text("Captured just before the V7 schema upgrade.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)
                        .disabled(isWorking)
                    }
                    if let preV6 = preV6BackupURL {
                        Button {
                            restoreAutoBackup(from: preV6)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Pre-V6 Migration Snapshot",
                                      systemImage: "arrow.uturn.backward.circle.fill")
                                Text("Captured just before the V6 schema upgrade.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)
                        .disabled(isWorking)
                    }
                    if autoBackupFiles.isEmpty && preV6BackupURL == nil && preV7BackupURL == nil {
                        Text("No automatic backups yet — they're written after every save.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(autoBackupFiles, id: \.self) { url in
                            Button {
                                restoreAutoBackup(from: url)
                            } label: {
                                autoBackupRow(url: url)
                            }
                            .disabled(isWorking)
                        }
                    }
                } header: {
                    Text("Automatic Backups")
                } footer: {
                    Text("A JSON snapshot is written automatically after every save (debounced 30s). Up to \(PersistenceLoader.autoBackupRetention) are retained, oldest pruned. Tap one to restore — your current data is replaced with that snapshot.")
                }

                Section {
                    Button {
                        exportBackup()
                    } label: {
                        Label("Export Backup File…", systemImage: "square.and.arrow.up")
                    }
                    .disabled(isWorking || (items.isEmpty && bins.isEmpty && tags.isEmpty))

                    Button {
                        showingImporter = true
                    } label: {
                        Label("Import Backup File…", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isWorking)
                } header: {
                    Text("Portable Backup")
                } footer: {
                    Text("Export writes a single JSON file containing every item, container, tag, photo, and their relationships. Save to Files, AirDrop to another device, or email it to yourself. Import replaces **all** current data with the backup's contents.")
                }

                Section {
                    NavigationLink {
                        StoreDiagnosticsView()
                    } label: {
                        Label("Store Diagnostics", systemImage: "stethoscope")
                    }
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text("Read-only inspection of the SwiftData store metadata. Used to verify schema state before structural migrations.")
                }

                if isWorking {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Working…").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .task {
                await refreshStats()
                ensureIncludedInBackup()
                refreshAutoBackupList()
            }
            .sheet(isPresented: $showingPrintQueue) {
                PrintQueueView()
            }
            .fileExporter(
                isPresented: $showingExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: defaultExportFilename
            ) { result in
                switch result {
                case .success:
                    successMessage = "Backup saved."
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
                exportDocument = nil
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json]
            ) { result in
                handleImportPick(result)
            }
            .alert(
                "Replace all data?",
                isPresented: $showingReplaceConfirm,
                presenting: pendingImport
            ) { imported in
                Button("Replace", role: .destructive) {
                    performReplace(with: imported)
                }
                Button("Cancel", role: .cancel) {
                    pendingImport = nil
                }
            } message: { imported in
                Text("""
                This deletes your current \(items.count) item(s), \(bins.count) container(s), and \(tags.count) tag(s), then loads \(imported.items.count) item(s), \(imported.bins.count) container(s), and \(imported.tags.count) tag(s) from the file exported \(imported.exportedAt.formatted(date: .abbreviated, time: .shortened)).

                This can't be undone. Export your current data first if you want a safety copy.
                """)
            }
            .alert("Import failed", isPresented: errorAlertBinding, presenting: errorMessage) { _ in
                Button("OK") { errorMessage = nil }
            } message: { msg in
                Text(msg)
            }
            .alert("Done", isPresented: successAlertBinding, presenting: successMessage) { _ in
                Button("OK") { successMessage = nil }
            } message: { msg in
                Text(msg)
            }
        }
    }

    // MARK: - Export / Import flow

    private var defaultExportFilename: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return "InventoryBackup-\(df.string(from: Date()))"
    }

    private func exportBackup() {
        isWorking = true
        Task {
            defer { Task { @MainActor in isWorking = false } }
            do {
                let backup = try InventoryBackupService.export(from: modelContext)
                await MainActor.run {
                    exportDocument = InventoryBackupDocument(backup: backup)
                    showingExporter = true
                }
            } catch {
                await MainActor.run {
                    errorMessage = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func handleImportPick(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let needsScope = url.startAccessingSecurityScopedResource()
            defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let backup = try InventoryBackupService.decode(data)
                pendingImport = backup
                showingReplaceConfirm = true
            } catch let error as BackupError {
                errorMessage = error.localizedDescription
            } catch {
                errorMessage = "Couldn't read file: \(error.localizedDescription)"
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    private func performReplace(with imported: InventoryBackup) {
        pendingImport = nil
        isWorking = true
        Task {
            defer { Task { @MainActor in isWorking = false } }
            do {
                try await MainActor.run {
                    try InventoryBackupService.replaceAll(with: imported, in: modelContext)
                }
                await MainActor.run {
                    successMessage = "Restored \(imported.items.count) item(s), \(imported.bins.count) container(s), and \(imported.tags.count) tag(s)."
                    refreshAutoBackupList()
                }
            } catch {
                await MainActor.run {
                    modelContext.rollback()
                    errorMessage = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Auto-backup browsing

    /// Refresh the list of auto-backup files + the pre-migration
    /// snapshot URLs (V6 and V7 bridges). Called on appear and after
    /// a successful restore so the list reflects current disk state.
    private func refreshAutoBackupList() {
        autoBackupFiles = PersistenceLoader.autoBackupFiles()
        if let url = PersistenceLoader.preV6MigrationJSONURL,
           FileManager.default.fileExists(atPath: url.path) {
            preV6BackupURL = url
        } else {
            preV6BackupURL = nil
        }
        if let url = PersistenceLoader.preV7MigrationJSONURL,
           FileManager.default.fileExists(atPath: url.path) {
            preV7BackupURL = url
        } else {
            preV7BackupURL = nil
        }
    }

    /// Single-tap row: load + decode the backup, then surface the
    /// standard "Replace all data?" confirm alert. Reusing the same
    /// destructive-confirmation flow as the file-picker import keeps
    /// the UX consistent.
    private func restoreAutoBackup(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let backup = try InventoryBackupService.decode(data)
            pendingImport = backup
            showingReplaceConfirm = true
        } catch let error as BackupError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "Couldn't read backup: \(error.localizedDescription)"
        }
    }

    @ViewBuilder
    private func autoBackupRow(url: URL) -> some View {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        HStack {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.blue)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                if let modified {
                    Text(modified, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.body)
                } else {
                    Text(url.lastPathComponent).font(.body)
                }
                if let modified {
                    Text(modified, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private var successAlertBinding: Binding<Bool> {
        Binding(get: { successMessage != nil }, set: { if !$0 { successMessage = nil } })
    }

    private func stat(_ label: String, value: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value.formatted())
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var totalPhotoCount: Int {
        let itemPhotos = items.reduce(0) { $0 + $1.photos.count + ($1.lastLocationPhoto == nil ? 0 : 1) }
        let binPhotos = bins.reduce(0) { $0 + ($1.locationPhoto == nil ? 0 : 1) }
        return itemPhotos + binPhotos
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: storeBytes, countStyle: .file)
    }

    /// Sum of the SwiftData store file and everything in Application Support.
    /// Runs off the main actor because filesystem traversal on a large store
    /// can take a moment.
    private func refreshStats() async {
        let bytes = await Task.detached(priority: .utility) {
            BackupSettingsView.measureApplicationSupport()
        }.value
        storeBytes = bytes
    }

    nonisolated private static func measureApplicationSupport() -> Int64 {
        let fm = FileManager.default
        guard let root = try? fm.url(for: .applicationSupportDirectory,
                                     in: .userDomainMask,
                                     appropriateFor: nil,
                                     create: false) else { return 0 }
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// Ensures the SwiftData store and Application Support folder are
    /// included in iCloud/encrypted backups. If anything is found with
    /// `isExcludedFromBackup == true`, clears the flag and surfaces a note
    /// so the user can trigger a fresh backup.
    private func ensureIncludedInBackup() {
        let fm = FileManager.default
        guard let root = try? fm.url(for: .applicationSupportDirectory,
                                     in: .userDomainMask,
                                     appropriateFor: nil,
                                     create: false) else { return }

        var fixedAny = false

        // Check the folder itself.
        fixedAny = clearExclusionIfSet(at: root) || fixedAny

        // Walk the store + any external-storage children.
        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isExcludedFromBackupKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                fixedAny = clearExclusionIfSet(at: url) || fixedAny
            }
        }

        if fixedAny {
            exclusionWarning = "Re-enabled backup inclusion for app data. Your next iCloud Backup will pick up the change."
        } else {
            exclusionWarning = nil
        }
    }

    /// Returns true if a change was made.
    private func clearExclusionIfSet(at url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        guard values?.isExcludedFromBackup == true else { return false }
        var mutable = url
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = false
        try? mutable.setResourceValues(rv)
        return true
    }
}

#Preview {
    BackupSettingsView()
        .modelContainer(for: [Item.self, Bin.self, Tag.self, ItemInstance.self, CustomUnit.self], inMemory: true)
}
