//
//  InventoryApp.swift
//  Inventory
//
//  Created by Aaron Cohen on 3/31/26.
//

import SwiftUI
import SwiftData
import CoreData  // for NSManagedObjectContextDidSave (SwiftData wraps Core Data)

@main
struct StashableApp: App {
    var body: some Scene {
        WindowGroup {
            PersistenceRoot()
        }
    }
}

/// Owns the SwiftData container lifecycle at launch.
///
/// The previous implementation silently fell back to an in-memory container
/// when disk store init failed. That hid real problems (schema mismatches,
/// migration bugs, file corruption) and — worse — let the user edit data
/// that would be thrown away on the next successful launch, because the
/// real on-disk store reappears the moment the underlying issue resolves.
///
/// This view surfaces the failure explicitly and refuses to present the
/// normal UI until the user picks a recovery action (import a backup or
/// reset). That way edits can't be made against a store the app knows will
/// be discarded.
struct PersistenceRoot: View {
    @State private var state: LoadState = .initializing

    enum LoadState {
        case initializing
        case ready(ModelContainer)
        case failed(Error)
    }

    var body: some View {
        Group {
            switch state {
            case .initializing:
                ProgressView("Opening inventory…")
                    .task { load() }
            case .ready(let container):
                ContentView()
                    .modelContainer(container)
            case .failed(let error):
                PersistenceFailureView(error: error) { container in
                    state = .ready(container)
                }
            }
        }
    }

    private func load() {
        do {
            // UI test hook: wipe the on-disk store before opening so each
            // scenario starts hermetic. No production path sets this flag.
            if CommandLine.arguments.contains("-UI_TEST_RESET_STORE") {
                try? PersistenceLoader.removeStoreOnDisk()
                if let marker = PersistenceLoader.v6MigrationMarkerURL {
                    try? FileManager.default.removeItem(at: marker)
                }
            }
            let container = try PersistenceLoader.makeContainer()
            #if DEBUG
            // V4 dual-write soak: surface any drift between the new
            // `Item.instances` count and the legacy `unallocatedQuantity`
            // + `binStorages.quantityInBin` total. Drift = a mutation
            // site bypassed `InventoryMutations` and the V5 cleanup
            // migration will refuse to drop the legacy fields. Debug-only
            // so users aren't crashed by an inconsistency in shipping
            // builds; the V5 willMigrate guard is the production safety net.
            let report = InventoryConsistency.check(in: container.mainContext)
            if !report.isEmpty {
                for drift in report.drifts {
                    print("⚠️  Dual-write drift on \(drift.itemName): " +
                          "instances=\(drift.newCount), legacy=\(drift.legacyCount)")
                }
                assertionFailure("V4 dual-write drift detected — see console for details.")
            }
            #endif
            state = .ready(container)
            // Snapshot a JSON backup right after the container loads.
            // If a future schema migration ever fails to open the
            // store, the recovery view can surface this file so the
            // user doesn't have to choose between "lose everything"
            // and "manually export before each upgrade." Detached so
            // launch isn't blocked on encoding/disk I/O.
            Task.detached(priority: .utility) {
                await PersistenceLoader.writeAutoBackupQuietly(from: container)
            }
            // Install the debounced save observer so subsequent
            // mutations also produce backups. Without this, a session
            // that does a lot of editing has nothing newer than the
            // launch snapshot to fall back on if the store goes bad.
            PersistenceLoader.startAutoBackupObserver(for: container)
        } catch {
            // Intentionally do NOT fall back to in-memory. See the class
            // comment above for why.
            print("ModelContainer init failed: \(error)")
            state = .failed(error)
        }
    }
}

/// Helpers for creating and (if needed) tearing down the SwiftData store.
/// Kept outside the view so `PersistenceFailureView` can also use them
/// during recovery.
enum PersistenceLoader {
    /// Build the primary on-disk container. Throws if SwiftData can't
    /// open or migrate the store — the caller (PersistenceRoot) turns
    /// that into a `.failed` state rather than a fatal error.
    @MainActor
    static func makeContainer() throws -> ModelContainer {
        // Defense in depth: copy the SQLite store + sidecars + external
        // data to a timestamped snapshot folder *before* opening it. If
        // a future schema migration corrupts the store mid-flight, this
        // is our raw byte-level recovery point. The cost is one
        // file-copy per launch (cheap; bounded by retention).
        snapshotStoreOnDisk()

        // Bring V5 stores up to V6 shape via sqlite-direct extract →
        // JSON → wipe → fresh V6 import. Idempotent on the v6 marker
        // file; no-op once an install is V6-shape. Has to run BEFORE
        // SwiftData touches the on-disk store, because we don't want
        // V6 schema to lightweight-migrate a V5 store on its own —
        // we want our atomic snapshotted path.
        try migrateV5toV6IfNeeded()

        let schema = Schema(versionedSchema: InventorySchemaV6.self)
        // Local-only store. To enable CloudKit sync later, swap the line
        // below to `.private("iCloud.HW.Inventory")` and complete the
        // manual setup (iCloud capability, container registration, schema
        // deploy). The models already carry CloudKit-compatible defaults.
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        // V6 dropped the V4-era dual-write legacy fields. No
        // migrationPlan: ancient V1–V4 stores can't lightweight-migrate
        // here (the frozen classes that anchored those stages were
        // deleted to dodge Wall #1). Such stores throw on open and
        // fall through to PersistenceFailureView for backup restore.
        return try ModelContainer(
            for: schema,
            configurations: [config]
        )
    }

    /// Test hook — when set, every persistence helper resolves paths
    /// against this directory instead of `Application Support`. Lets
    /// `PersistenceLoaderTests` exercise snapshot / auto-backup /
    /// restore flows against a temp dir without touching the user's
    /// real store. Always nil in production builds.
    nonisolated(unsafe) static var overrideBaseDirectory: URL?

    /// Single source for the base directory holding the store, the
    /// auto-backups folder, and the snapshots folder. Production
    /// reads `Application Support`; tests can redirect via
    /// `overrideBaseDirectory`.
    private static var baseDirectory: URL? {
        if let override = overrideBaseDirectory { return override }
        return try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    /// Path to the SwiftData sqlite file. Nil only on badly sandboxed
    /// builds where Application Support can't be located.
    static var defaultStoreURL: URL? {
        baseDirectory?.appendingPathComponent("default.store")
    }

    // MARK: - Auto-backup

    /// Directory holding rotating JSON snapshots taken on every
    /// successful launch. Lives next to the SwiftData store so it
    /// travels with the app sandbox. Created on demand.
    static var autoBackupDirectory: URL? {
        guard let base = baseDirectory else { return nil }
        let dir = base.appendingPathComponent("auto-backups", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Cap on how many backups to retain. Older ones are pruned after
    /// each successful write. Bumped from 5→15 when auto-backup moved
    /// from "once per launch" to "debounced after every save" — the
    /// extra rollback points cover sessions where the user makes
    /// many changes without quitting.
    static let autoBackupRetention = 15

    /// Quiet period after a save before the debounced auto-backup
    /// fires. Coalesces a burst of mutations (typing in a text field,
    /// quickly consuming several units) into a single snapshot.
    /// 30 seconds: short enough that a crash loses minimal data,
    /// long enough that interactive editing doesn't thrash the disk.
    /// Variable rather than let so tests can shorten it; production
    /// never reassigns.
    nonisolated(unsafe) static var autoBackupDebounceSeconds: TimeInterval = 30

    /// Pending debounced backup task. Set when a save fires and a
    /// backup is scheduled but hasn't run yet. Replaced on each new
    /// save so the timer effectively resets — backup fires
    /// `debounceSeconds` after the *last* save in a burst.
    nonisolated(unsafe) static var pendingBackupTask: Task<Void, Never>?

    /// Observer token returned from NotificationCenter when the
    /// auto-backup observer is installed. Held so a future call to
    /// stop the observer can remove it.
    nonisolated(unsafe) static var autoBackupObserverToken: NSObjectProtocol?

    /// All existing auto-backup files, newest first.
    static func autoBackupFiles() -> [URL] {
        guard let dir = autoBackupDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey]
              ) else { return [] }
        return entries
            .filter { $0.pathExtension == "json" }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return l > r
            }
    }

    /// Write a fresh auto-backup and prune older ones to retention.
    /// Errors are swallowed and logged — auto-backup is best-effort,
    /// not a launch-blocking step. The "quietly" suffix exists so a
    /// future strict variant can throw without breaking the launch
    /// path.
    @MainActor
    static func writeAutoBackupQuietly(from container: ModelContainer) async {
        do {
            try writeAutoBackup(from: container)
        } catch {
            print("Auto-backup failed: \(error)")
        }
    }

    @MainActor
    static func writeAutoBackup(from container: ModelContainer) throws {
        guard let dir = autoBackupDirectory else { return }
        let backup = try InventoryBackupService.export(from: container.mainContext)
        let data = try InventoryBackupService.encode(backup)
        let formatter = DateFormatter()
        // Millisecond precision so two backups taken inside the same
        // second don't collide on filename and overwrite each other.
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let filename = "auto-\(formatter.string(from: Date())).json"
        let url = dir.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        pruneAutoBackups()
    }

    /// Install a save observer that schedules debounced auto-backups
    /// for `container`. Idempotent — if an observer is already
    /// installed, replaces it. Call once at container init time
    /// (PersistenceRoot.load) right after the launch backup runs.
    ///
    /// Why NotificationCenter and not instrumenting each save call site:
    /// SwiftData wraps Core Data, and `ModelContext.save()` posts
    /// `NSManagedObjectContextDidSave`. Observing the notification
    /// catches every save automatically — direct mutation paths in
    /// `InventoryMutations`, view-driven saves, future code that
    /// hasn't been written yet — without requiring callers to
    /// remember a special "save and backup" helper.
    @MainActor
    static func startAutoBackupObserver(for container: ModelContainer) {
        if let prior = autoBackupObserverToken {
            NotificationCenter.default.removeObserver(prior)
        }
        autoBackupObserverToken = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave,
            object: nil,
            queue: nil
        ) { _ in
            scheduleDebouncedBackup(for: container)
        }
    }

    /// Cancel any pending backup and schedule a fresh one
    /// `autoBackupDebounceSeconds` from now. The cancel-and-replace
    /// is what makes this a debounce (vs throttle) — a continuous
    /// stream of saves keeps pushing the backup into the future
    /// until the user stops, then a single snapshot fires.
    static func scheduleDebouncedBackup(for container: ModelContainer) {
        pendingBackupTask?.cancel()
        let delayNs = UInt64(autoBackupDebounceSeconds * 1_000_000_000)
        pendingBackupTask = Task.detached(priority: .utility) {
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                // Cancelled — a newer save replaced us. Bail.
                return
            }
            await writeAutoBackupQuietly(from: container)
        }
    }

    /// Delete auto-backups older than the retention count.
    static func pruneAutoBackups() {
        let files = autoBackupFiles()
        guard files.count > autoBackupRetention else { return }
        for stale in files.dropFirst(autoBackupRetention) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    // MARK: - Store snapshots (file-level safety net)

    /// Directory holding rotating raw-SQLite snapshots taken right
    /// before each container open. Distinct from `autoBackupDirectory`
    /// (which holds JSON exports): snapshots preserve the literal
    /// on-disk bytes including external-storage blobs, so even a
    /// botched schema migration can be undone by copying the snapshot
    /// back over the live store.
    static var storeSnapshotsDirectory: URL? {
        guard let base = baseDirectory else { return nil }
        let dir = base.appendingPathComponent("store-snapshots", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Cap on retained snapshots. Three keeps two prior good launches
    /// in addition to the snapshot taken at the current launch start.
    static let storeSnapshotRetention = 3

    /// All existing snapshot folders, newest first.
    static func storeSnapshots() -> [URL] {
        guard let dir = storeSnapshotsDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey]
              ) else { return [] }
        return entries
            .filter { $0.hasDirectoryPath }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return l > r
            }
    }

    /// Copy the live store + sidecars + external-data dir into a
    /// timestamped snapshot folder. Best-effort — never throws,
    /// errors are logged. No-op when there's no store yet (first
    /// launch).
    static func snapshotStoreOnDisk() {
        guard let storeURL = defaultStoreURL,
              let snapDir = storeSnapshotsDirectory else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeURL.path) else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folder = snapDir.appendingPathComponent(
            "snapshot-\(formatter.string(from: Date()))",
            isDirectory: true
        )

        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let baseDir = storeURL.deletingLastPathComponent()
            let baseName = storeURL.lastPathComponent
            // SQLite WAL-mode store: main file + `-shm` + `-wal`. All three
            // are needed for an open-able copy.
            for fname in [baseName, baseName + "-shm", baseName + "-wal"] {
                let src = baseDir.appendingPathComponent(fname)
                if fm.fileExists(atPath: src.path) {
                    try fm.copyItem(at: src, to: folder.appendingPathComponent(fname))
                }
            }
            // Photos and other `@Attribute(.externalStorage)` blobs live
            // in this sibling directory. Snapshotting the SQLite without
            // it would orphan every photo on restore.
            let externalData = baseDir.appendingPathComponent("_EXTERNAL_DATA")
            if fm.fileExists(atPath: externalData.path) {
                try fm.copyItem(
                    at: externalData,
                    to: folder.appendingPathComponent("_EXTERNAL_DATA")
                )
            }
            pruneStoreSnapshots()
        } catch {
            // Snapshot is best-effort safety; don't block launch on it.
            print("Store snapshot failed: \(error)")
        }
    }

    /// Trim snapshots beyond the retention count, oldest-first.
    static func pruneStoreSnapshots() {
        let snaps = storeSnapshots()
        guard snaps.count > storeSnapshotRetention else { return }
        for stale in snaps.dropFirst(storeSnapshotRetention) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    // MARK: - V5 → V6 migration

    /// Marker file that signals "this store is V6-shape." Absence +
    /// store-on-disk presence means we need to run the V5→V6 migration.
    /// Lives next to the SwiftData store.
    static var v6MigrationMarkerURL: URL? {
        baseDirectory?.appendingPathComponent("schema-v6.marker")
    }

    /// Where the JSON snapshot taken during V5→V6 migration lives.
    /// Survives a failed import so `PersistenceFailureView` can offer
    /// it for re-import.
    static var preV6MigrationJSONURL: URL? {
        baseDirectory?.appendingPathComponent("pre-v6-migration.json")
    }

    /// Run the V5→V6 schema migration if needed. Idempotent based on
    /// the v6 marker file. Caller is `makeContainer()` before opening
    /// the live SwiftData container — once the production cutover
    /// flips `makeContainer()` to V6, this must run first so an
    /// existing V5 store is brought up to V6 shape.
    ///
    /// Failure semantics:
    /// - Marker already present → no-op return.
    /// - No prior store on disk (fresh install) → write marker, return.
    /// - Extraction throws → V5 store untouched, error propagates.
    ///   `PersistenceFailureView` surfaces with restore options.
    /// - Wipe / V6-open / import throws after extraction → the
    ///   pre-v6 JSON snapshot exists on disk; PersistenceFailureView
    ///   offers it for re-import.
    /// - Marker write throws → V6 store is populated, but the next
    ///   launch will re-migrate (no-op-ish: no V5 store, so the
    ///   "fresh install" branch fires and just writes the marker).
    @MainActor
    static func migrateV5toV6IfNeeded() throws {
        let fm = FileManager.default
        guard let markerURL = v6MigrationMarkerURL else {
            // Bad sandbox; don't try to migrate without somewhere to
            // record success — caller will get the same error opening
            // the container itself.
            return
        }
        if fm.fileExists(atPath: markerURL.path) { return }

        guard let storeURL = defaultStoreURL,
              fm.fileExists(atPath: storeURL.path) else {
            // Fresh install: no migration to do; just record that
            // we're V6-shape so future launches skip this check.
            try writeV6Marker()
            return
        }

        // Extract V5 → InventoryBackup. SQLite-direct, no SwiftData
        // container opened, so no V5-frozen @Model classes load.
        let backup = try SqliteV5Extractor.extract(from: storeURL)

        // Snapshot to pre-v6 JSON BEFORE the destructive wipe.
        if let preURL = preV6MigrationJSONURL {
            let json = try InventoryBackupService.encode(backup)
            try json.write(to: preURL, options: .atomic)
        }

        // Wipe the V5 store + sidecars + external blobs.
        try removeStoreOnDisk()

        // Open a fresh V6 container, no migration plan needed.
        // Pass `url:` explicitly so the override-aware
        // `defaultStoreURL` is honored under tests.
        let v6Schema = Schema(versionedSchema: InventorySchemaV6.self)
        let v6Config = ModelConfiguration(
            schema: v6Schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let v6Container = try ModelContainer(for: v6Schema, configurations: [v6Config])

        // Import the extracted data.
        try InventoryBackupService.replaceAll(
            with: backup,
            in: v6Container.mainContext
        )

        // Mark migration complete. Container goes out of scope at
        // function return; the caller's makeContainer() reopens the
        // now-populated V6 store.
        try writeV6Marker()
    }

    /// Write the v6 marker file. Idempotent — overwrites an existing
    /// marker with current timestamp content.
    private static func writeV6Marker() throws {
        guard let url = v6MigrationMarkerURL else { return }
        let content = "schema-v6 migrated at \(Date())\n".data(using: .utf8) ?? Data()
        try content.write(to: url, options: .atomic)
    }

    // MARK: - V6 → V7 migration (staged)

    /// Marker written once a store has reached V7 shape.
    static var v7MigrationMarkerURL: URL? {
        baseDirectory?.appendingPathComponent("schema-v7.marker")
    }

    /// JSON snapshot taken during V6→V7 migration. Survives a failed
    /// import so `PersistenceFailureView` can offer it for re-import.
    static var preV7MigrationJSONURL: URL? {
        baseDirectory?.appendingPathComponent("pre-v7-migration.json")
    }

    /// Bring a V6 store up to V7 shape. Same sqlite-direct snapshot /
    /// wipe / import pattern as V5→V6. V6 is currently V5-shape on
    /// disk (see `InventorySchemaV6` header), so `SqliteV5Extractor`
    /// reads it without change. The salvage of per-storage legacy
    /// fields (`instanceQRDates`, `notes`) into their instance-side
    /// homes happens inside `InventoryBackupService.replaceAll` during
    /// the import.
    @MainActor
    static func migrateV6toV7IfNeeded() throws {
        let fm = FileManager.default
        guard let markerURL = v7MigrationMarkerURL else {
            return
        }
        if fm.fileExists(atPath: markerURL.path) { return }

        guard let storeURL = defaultStoreURL,
              fm.fileExists(atPath: storeURL.path) else {
            try writeV7Marker()
            return
        }

        let backup = try SqliteV5Extractor.extract(from: storeURL)

        if let preURL = preV7MigrationJSONURL {
            let json = try InventoryBackupService.encode(backup)
            try json.write(to: preURL, options: .atomic)
        }

        try removeStoreOnDisk()

        let v7Schema = Schema(versionedSchema: InventorySchemaV7.self)
        let v7Config = ModelConfiguration(
            schema: v7Schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let v7Container = try ModelContainer(for: v7Schema, configurations: [v7Config])

        try InventoryBackupService.replaceAll(
            with: backup,
            in: v7Container.mainContext
        )

        try writeV7Marker()
    }

    /// Write the v7 marker file. Idempotent — overwrites an existing
    /// marker with current timestamp content.
    private static func writeV7Marker() throws {
        guard let url = v7MigrationMarkerURL else { return }
        let content = "schema-v7 migrated at \(Date())\n".data(using: .utf8) ?? Data()
        try content.write(to: url, options: .atomic)
    }

    /// Replace the live store on disk with the contents of `snapshot`.
    /// Wipes the live store first (same as `removeStoreOnDisk`) so the
    /// restore lands cleanly. Caller must ensure no `ModelContainer`
    /// is open on the live store before invoking.
    static func restoreStoreSnapshot(_ snapshot: URL) throws {
        guard let storeURL = defaultStoreURL else { return }
        let fm = FileManager.default
        let baseDir = storeURL.deletingLastPathComponent()
        let baseName = storeURL.lastPathComponent

        try removeStoreOnDisk()

        for fname in [baseName, baseName + "-shm", baseName + "-wal"] {
            let src = snapshot.appendingPathComponent(fname)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: baseDir.appendingPathComponent(fname))
            }
        }
        let snapExternal = snapshot.appendingPathComponent("_EXTERNAL_DATA")
        if fm.fileExists(atPath: snapExternal.path) {
            try fm.copyItem(
                at: snapExternal,
                to: baseDir.appendingPathComponent("_EXTERNAL_DATA")
            )
        }
    }

    /// Delete the on-disk store (main file + `-shm` + `-wal`) plus the
    /// `_EXTERNAL_DATA` directory SwiftData uses for
    /// `@Attribute(.externalStorage)` blobs. Must only be called while no
    /// `ModelContainer` is open on this store.
    static func removeStoreOnDisk() throws {
        guard let storeURL = defaultStoreURL else { return }
        let fm = FileManager.default
        let dir = storeURL.deletingLastPathComponent()
        let baseName = storeURL.lastPathComponent
        // SwiftData writes three companion files for a WAL-mode sqlite
        // store; the `.store` file itself, plus `-shm` and `-wal`. Leaving
        // `-wal` behind would let the new empty store resurrect old data.
        for fname in [baseName, baseName + "-shm", baseName + "-wal"] {
            let url = dir.appendingPathComponent(fname)
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
        let externalData = dir.appendingPathComponent("_EXTERNAL_DATA")
        if fm.fileExists(atPath: externalData.path) {
            try fm.removeItem(at: externalData)
        }
    }
}

/// Errors surfaced by the V6→V7 migration path.
enum V7MigrationError: LocalizedError, Equatable {
    case notImplemented

    var errorDescription: String? {
        switch self {
        case .notImplemented:
            return "V6→V7 migration is staged but not yet implemented."
        }
    }
}
