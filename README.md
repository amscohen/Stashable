# Stashable

iOS inventory app — track physical items (food, tools, anything you stash) by
per-unit instance: scan a label, place it in a bin, note when you used it.
Captures price, weight/measurement, expiration dates, and photos per unit so
you can see what's in stock, what's about to expire, and what you've gone
through historically.

## Requirements

- iOS 26.0+
- Xcode 26+

## Build & test

```bash
# Build
xcodebuild build -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Full unit suite (run serially — multi-test parallel runs trip SwiftData metadata)
xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO -skip-testing:InventoryUITests

# Single test class
xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:InventoryTests/ItemTests
```

Tests use Swift Testing (`import Testing`, `@Test`, `#expect`) — not XCTest.

## Architecture pointers

- **`CLAUDE.md`** — guided tour of the codebase intended for AI agents but
  useful as a human onboarding doc too: data layer, UI tabs, services,
  schema versioning notes, navigation pattern.
- **`Inventory/InventorySchema.swift`** — schema version definitions and the
  V5→V6 migration story.
- **`Inventory/Item.swift`, `Bin.swift`, `ItemInstance.swift`, `Tag.swift`,
  `ItemBinStorage.swift`** — the SwiftData `@Model` entities.
- **`Inventory/InventoryMutations.swift`** — single entry point for mutations
  (`add`, `consume`, `unconsume`, `remove`, `move`). UI sites route through
  here so quantity bookkeeping stays consistent.
- **`Inventory/SqliteV5Extractor.swift`** — raw-sqlite reader used by the
  V5→V6 migration to avoid loading two `@Model` shapes into the runtime
  simultaneously (see `ENHANCEMENTS.md` for the "Wall #1" backstory).
- **`Inventory/BarcodeResolver.swift`** — single source of truth for mapping
  a scanned code to an item / instance / bin.

## Data + recovery

- Local-only store (no CloudKit; see `cloudKitDatabase: .none` in
  `InventoryApp.swift`). Lives in Application Support.
- **Auto-backups** — JSON snapshot taken after every save, debounced 30s.
  Up to 15 retained, oldest auto-pruned. If the store ever fails to open,
  `PersistenceFailureView` offers the most recent backup for one-tap
  restore. See `PersistenceLoader` in `InventoryApp.swift`.
- **Pre-launch SQLite snapshot** — taken on every launch as raw byte-level
  rollback in case a migration corrupts the store.
- **V5→V6 migration** — sqlite-direct extract → JSON snapshot → wipe → fresh
  V6 import. Idempotent via `schema-v6.marker` file. `pre-v6-migration.json`
  on disk is the forensic recovery point if anything went sideways.

## Roadmap

See `ENHANCEMENTS.md` — both shipped features and the queued backlog.
