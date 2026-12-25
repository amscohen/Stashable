//
//  PersistenceLoaderTests.swift
//  InventoryTests
//
//  Coverage for the safety-net surfaces — pre-launch SQLite snapshots
//  and post-launch JSON auto-backups. These were untested before
//  Phase 1 of the V5 migration plan, even though they're the user's
//  recovery path if a future schema migration fails. Each test points
//  `PersistenceLoader.overrideBaseDirectory` at a fresh temp dir so
//  the user's real Application Support is never touched.
//

import Testing
import Foundation
import SwiftData
@testable import Stashable

@Suite("PersistenceLoader recovery surfaces", .serialized)
@MainActor
struct PersistenceLoaderTests {

    // MARK: - Setup

    /// One temp base dir per test run. `setup` returns it; `teardown`
    /// removes it. Tests should always call `teardown(base)` in a
    /// `defer` so a failure mid-test doesn't leak directories.
    private func setup() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("PersistenceLoaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        PersistenceLoader.overrideBaseDirectory = base
        return base
    }

    private func teardown(_ base: URL) {
        PersistenceLoader.overrideBaseDirectory = nil
        try? FileManager.default.removeItem(at: base)
    }

    /// Build a real disk-backed container at `defaultStoreURL`,
    /// optionally seeded with one Item so the JSON auto-backup has
    /// something to encode.
    private func makeLiveContainer(seedItemNamed name: String? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: InventorySchemaV5.self)
        let url = PersistenceLoader.defaultStoreURL!
        let config = ModelConfiguration(
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        if let name {
            container.mainContext.insert(Item(name: name))
            try container.mainContext.save()
        }
        return container
    }

    // MARK: - Snapshot

    @Test("snapshotStoreOnDisk creates a timestamped folder containing the SQLite files")
    func snapshotCreatesFolder() throws {
        let base = try setup()
        defer { teardown(base) }

        // Write a real store so snapshot has something to copy.
        _ = try makeLiveContainer(seedItemNamed: "Snapshot subject")

        PersistenceLoader.snapshotStoreOnDisk()

        let snapshots = PersistenceLoader.storeSnapshots()
        #expect(snapshots.count == 1, "Expected exactly one snapshot folder")
        let folder = snapshots[0]
        // SQLite WAL-mode store has three companion files; at least
        // the main `default.store` must exist for the snapshot to be
        // restorable.
        let mainStore = folder.appendingPathComponent("default.store")
        #expect(FileManager.default.fileExists(atPath: mainStore.path),
                "Snapshot must contain default.store")
    }

    @Test("snapshotStoreOnDisk is a no-op when there's no store on disk yet")
    func snapshotNoOpOnFirstLaunch() throws {
        let base = try setup()
        defer { teardown(base) }

        // No live container — pristine base dir.
        PersistenceLoader.snapshotStoreOnDisk()
        #expect(PersistenceLoader.storeSnapshots().isEmpty)
    }

    @Test("Snapshots beyond retention are pruned, oldest-first")
    func snapshotPruningHonorsRetention() throws {
        let base = try setup()
        defer { teardown(base) }

        _ = try makeLiveContainer(seedItemNamed: "Pruning subject")

        // Take several snapshots, sleeping a hair between so
        // mod-times are distinguishable.
        for _ in 0..<(PersistenceLoader.storeSnapshotRetention + 2) {
            PersistenceLoader.snapshotStoreOnDisk()
            // Folder names embed a yyyyMMdd-HHmmss timestamp; need at
            // least one second between writes for unique names.
            Thread.sleep(forTimeInterval: 1.05)
        }

        let snapshots = PersistenceLoader.storeSnapshots()
        #expect(snapshots.count == PersistenceLoader.storeSnapshotRetention,
                "Pruning should leave exactly `storeSnapshotRetention` folders")
    }

    @Test("restoreStoreSnapshot replaces the live store with the snapshot's contents")
    func restoreReplacesLiveStore() throws {
        let base = try setup()
        defer { teardown(base) }

        // Open container, seed an item, snapshot the state.
        _ = try makeLiveContainer(seedItemNamed: "Original")
        PersistenceLoader.snapshotStoreOnDisk()

        // Now mutate: insert a second item, save, release.
        do {
            let schema = Schema(versionedSchema: InventorySchemaV5.self)
            let config = ModelConfiguration(
                schema: schema,
                url: PersistenceLoader.defaultStoreURL!,
                cloudKitDatabase: .none
            )
            let mutated = try ModelContainer(for: schema, configurations: [config])
            mutated.mainContext.insert(Item(name: "Mutated addition"))
            try mutated.mainContext.save()
            // Confirm two items exist now.
            let count = try mutated.mainContext.fetch(FetchDescriptor<Item>()).count
            #expect(count == 2)
        }

        // Restore from the snapshot.
        guard let snapshot = PersistenceLoader.storeSnapshots().first else {
            Issue.record("Snapshot missing — cannot restore")
            return
        }
        try PersistenceLoader.restoreStoreSnapshot(snapshot)

        // Reopen and verify only the original item is present.
        let restored = try makeLiveContainer()
        let items = try restored.mainContext.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        #expect(items.first?.name == "Original")
    }

    // MARK: - Auto-backup (JSON)

    @Test("writeAutoBackup produces a JSON file decodable as InventoryBackup")
    func autoBackupRoundTrip() async throws {
        let base = try setup()
        defer { teardown(base) }

        let container = try makeLiveContainer(seedItemNamed: "Round-trip")

        try PersistenceLoader.writeAutoBackup(from: container)

        let files = PersistenceLoader.autoBackupFiles()
        #expect(files.count == 1)

        let url = try #require(files.first)
        let data = try Data(contentsOf: url)
        let backup = try InventoryBackupService.decode(data)
        #expect(backup.items.count == 1)
        #expect(backup.items.first?.name == "Round-trip")
    }

    @Test("Auto-backup retention prunes oldest files")
    func autoBackupRetention() async throws {
        let base = try setup()
        defer { teardown(base) }

        let container = try makeLiveContainer(seedItemNamed: "Retention")

        // Filenames embed seconds — sleep between writes so we get
        // distinct names AND distinct mod-times for the sort.
        for _ in 0..<(PersistenceLoader.autoBackupRetention + 2) {
            try PersistenceLoader.writeAutoBackup(from: container)
            Thread.sleep(forTimeInterval: 1.05)
        }

        let files = PersistenceLoader.autoBackupFiles()
        #expect(files.count == PersistenceLoader.autoBackupRetention,
                "Pruning should leave exactly `autoBackupRetention` files")
    }

    @Test("autoBackupFiles returns newest first")
    func autoBackupFilesNewestFirst() async throws {
        let base = try setup()
        defer { teardown(base) }

        let container = try makeLiveContainer(seedItemNamed: "Order")

        try PersistenceLoader.writeAutoBackup(from: container)
        Thread.sleep(forTimeInterval: 1.05)
        try PersistenceLoader.writeAutoBackup(from: container)

        let files = PersistenceLoader.autoBackupFiles()
        #expect(files.count == 2)
        let firstDate = (try? files[0].resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let secondDate = (try? files[1].resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        #expect(firstDate != nil && secondDate != nil)
        #expect(firstDate! > secondDate!, "First entry should be newest")
    }

    // MARK: - Reset

    @Test("removeStoreOnDisk wipes the store and supporting files")
    func removeWipesStore() throws {
        let base = try setup()
        defer { teardown(base) }

        _ = try makeLiveContainer(seedItemNamed: "To be removed")
        let storeURL = PersistenceLoader.defaultStoreURL!
        #expect(FileManager.default.fileExists(atPath: storeURL.path))

        try PersistenceLoader.removeStoreOnDisk()

        #expect(!FileManager.default.fileExists(atPath: storeURL.path))
    }

    // MARK: - Debounced auto-backup

    @Test("Save fires debounced backup; burst of saves coalesces to one")
    func debouncedBackupCoalesces() async throws {
        let base = try setup()
        defer { teardown(base) }

        // Shrink the debounce so the test runs in real time. Restore
        // on exit so other tests aren't affected.
        let originalDebounce = PersistenceLoader.autoBackupDebounceSeconds
        PersistenceLoader.autoBackupDebounceSeconds = 0.2
        defer { PersistenceLoader.autoBackupDebounceSeconds = originalDebounce }

        let container = try makeLiveContainer()
        // Start the observer fresh — clear any state from prior tests.
        PersistenceLoader.pendingBackupTask?.cancel()
        PersistenceLoader.pendingBackupTask = nil
        PersistenceLoader.startAutoBackupObserver(for: container)

        let context = container.mainContext
        // Three rapid saves in <debounce window — expect exactly one
        // backup file.
        for i in 0..<3 {
            context.insert(Item(name: "Burst \(i)"))
            try context.save()
        }

        // Wait for the debounce + a buffer for the detached task.
        try await Task.sleep(nanoseconds: 600_000_000)

        let backups = PersistenceLoader.autoBackupFiles()
        #expect(backups.count == 1, "Expected 1 backup, got \(backups.count)")
    }

    @Test("Saves separated by more than the debounce window each get a backup")
    func saveAfterDebounceWindowGetsItsOwnBackup() async throws {
        let base = try setup()
        defer { teardown(base) }

        let originalDebounce = PersistenceLoader.autoBackupDebounceSeconds
        PersistenceLoader.autoBackupDebounceSeconds = 0.15
        defer { PersistenceLoader.autoBackupDebounceSeconds = originalDebounce }

        let container = try makeLiveContainer()
        PersistenceLoader.pendingBackupTask?.cancel()
        PersistenceLoader.pendingBackupTask = nil
        PersistenceLoader.startAutoBackupObserver(for: container)

        let context = container.mainContext

        // Poll for the file count to settle rather than racing a fixed
        // sleep: the detached backup task has to clear the debounce AND
        // get a main-actor slot to write the file. Under contention the
        // whole chain can exceed any fixed delay.
        context.insert(Item(name: "First"))
        try context.save()
        let after1 = try await waitForBackupCount(atLeast: 1)
        #expect(after1 == 1, "Expected 1 backup after first save, got \(after1)")

        context.insert(Item(name: "Second"))
        try context.save()
        let after2 = try await waitForBackupCount(atLeast: 2)
        #expect(after2 == 2, "Expected 2 backups after second save, got \(after2)")
    }

    /// Polls `autoBackupFiles().count` until it reaches `target` or the
    /// timeout elapses. Returns whatever the count is at exit — the
    /// caller asserts the exact number, so a timeout is visible as a
    /// test failure rather than a silent pass.
    private func waitForBackupCount(atLeast target: Int,
                                    timeout: TimeInterval = 3) async throws -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let count = PersistenceLoader.autoBackupFiles().count
            if count >= target { return count }
            try await Task.sleep(nanoseconds: 50_000_000) // 50ms
        }
        return PersistenceLoader.autoBackupFiles().count
    }
}
