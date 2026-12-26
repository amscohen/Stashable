# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test Commands

```bash
# Build
xcodebuild build -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Run all tests
xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Run a single test class
xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:InventoryTests/ItemTests

# Run a single test method
xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:InventoryTests/ItemTests/testItemCreation

# Clean build artifacts
xcodebuild clean -scheme Stashable
```

Test files live in `InventoryTests/` (unit tests) and `InventoryUITests/` (XCUITest flows), both set up as `PBXFileSystemSynchronizedRootGroup` — Xcode auto-discovers new files in those folders, so adding a test requires no `project.pbxproj` edit.

Tests use the **Swift Testing** framework (`import Testing`, `@Test`, `#expect`, `@Suite`) — not XCTest. The XCUITest flows in `InventoryUITests/` are the exception (XCUITest requires XCTest).

## Architecture Overview

### Data Layer — SwiftData

**Mental model: one `ItemInstance` row per physical unit.** `Item` is the SKU (name, barcode, nutrition, tags — what's shared across units). `ItemInstance` is the unit (bin, price, measurement, per-unit QR, dateAdded, expiration, consumed status). Adding "4 cans of beans" inserts 4 `ItemInstance` rows parented to the same `Item`. The active total for an item is `item.instances.filter { $0.isActive }.count`.

The `@Model` classes, initialized in `InventoryApp.swift`:

- **`Item`** — SKU-level metadata: name, barcode, qrCode, photos, notes, tags, optional `price`/`weight`, `defaultMeasurement`, `shelfLifeYears`. `FoodItem: Item` is a subclass (gated `@available(iOS 26.0, *)`) that adds `nutritionFacts` and `customNutritionRows`.
- **`ItemInstance`** — a single physical unit. Owns `bin`, `qrCode` (nil = unlabeled), `price`, `measurement`, `dateAdded`, `expirationDate`, `statusRaw` (active/consumed), `consumedDate`, per-unit `lastLocationPhoto`, per-unit `notes`.
- **`Bin`** — physical storage container: name, identifier, location, photos, tags.
- **`Tag`** — label with name and hex color; bidirectional relationships to Items *and* Bins.
- **`CustomUnit`** — user-defined measurement unit (name + conversion).

Delete rules: `Item` → `ItemInstance` **cascade** (deleting a SKU deletes its units). `Bin` → `ItemInstance.bin` **nullify** (deleting a bin leaves the units intact, just unallocated). `Tag` relationships **nullify** both ways.

**Writes go through `InventoryMutations`.** `add(count:of:to:)`, `moveUnallocated`, `move`, `remove`, `consume`, `unconsume`, `setQRCode` — centralized so the mutation layer stays the single source of correctness. Do not insert / delete `ItemInstance` rows from views directly. There is no longer a dual-write window: `ItemInstance` is the sole source of quantity truth, and `item.totalQuantity` / `item.unallocatedInstanceCount` / `item.activeCount(in:)` are derived from `activeInstances`.

**Schema versioning.** V7 is live. `InventoryApp.makeContainer` opens against `InventorySchemaV7`, which drops `ItemBinStorage` entirely along with `Item.unallocatedQuantity` and the `Item.binStorages` / `Bin.itemStorages` relationships. Any legacy (V5- or V6-shape) store on disk is brought up to V7 in a single pass by `PersistenceLoader.migrateLegacyToV7IfNeeded`: **sqlite-direct extract → JSON snapshot (`pre-v7-migration.json`) → wipe → fresh V7 import**, keyed off `schema-v7.marker`. The import salvages legacy `ItemBinStorage.instanceQRDates` entries onto matching `ItemInstance.qrCode` nil slots and appends non-empty `ItemBinStorage.notes` to `Item.notes` with a `"\n\n[notes from <bin>]: …"` prefix.

The migration does not use a SwiftData `MigrationStage` — the retro in `ENHANCEMENTS.md` explains why ("Wall #1": registering frozen + live `@Model` classes with the same name trips runtime metadata collisions). `LegacySqliteExtractor` reads V5- and V6-shape stores (both V5-shape on disk) and is tolerant of missing columns / tables so test-seeded V7-shape stores also parse. `InventorySchemaV5` is retained as a frozen version identifier for test fixtures that spin up a legacy-shape store; `InventorySchemaV6` has been removed with its one-time marker. V1–V4 stores fall through to `PersistenceFailureView` for backup-restore recovery.

**Deletion and faults.** SwiftData attributes fault-resolve lazily; touching them after delete ordering can crash. `Item.resolveFaultsForDeletion()` warms `photos`, `lastLocationPhoto`, and each `instances` row before deletion — call it from any item deletion path (`ItemDetailView.deleteItem()`, `ContentView.performItemDeletion`).

**Barcode resolution.** `BarcodeResolver.resolve(_:items:bins:)` is the single source of truth for mapping a scanned code to an `Item`, `ItemInstance`, or `Bin`. Match order: `ItemInstance.qrCode` (labeled unit) → `Item.qrCode` (legacy SKU-level labels, kept so older prints keep working) → `Item.barcode` (manufacturer UPC/EAN) → `Bin.identifier`. All scan handlers go through it; do not re-implement the lookup.

### UI Layer — SwiftUI

Tab-based navigation defined in `ContentView.swift` with four tabs: Items, Bins, Barcodes, Tags. Lists use SwiftData `@Query` for live updates.

Cross-view navigation (e.g., tapping a barcode scan result to open an item) uses `NotificationCenter` with custom notification names (`.navigateToItem`, `.navigateToBin`).

### Services

- **`BarcodeGenerator`** (singleton) — generates unique barcodes (timestamp-based), validates strings, renders `CIImage` for Code 128 / QR / Aztec / PDF417 formats. Conforms to `BarcodeGenerating` so tests inject a stub.
- **`ObjectRecognitionService`** (`@MainActor @Observable`) — Vision + CoreML wrapper for OCR, object recognition, barcode detection, and nutrition/product-info parsing. Conforms to `RecognitionServicing` (narrow protocol) so tests inject `FakeRecognitionService` with deterministic fixtures. Views hold it as plain `@State`.

### Controllers

`QuickAddController` (`@Observable @MainActor`) owns the Quick Add flow's state machine (capture → analyze → review → duplicateCheck), all draft fields, and the three save paths. `QuickAddItemView` is presentation-only glue: holds the controller, the recognition service, sheet booleans, and the captured `UIImage`. New non-trivial flows should follow the same pattern (controller + protocol-seamed services) rather than growing another large view.

### Camera and barcode scanning

One implementation each — do NOT add alternates:

- **Photo capture:** `CameraView` (SwiftUI + AVCaptureSession, with flash toggle, cancel, permission handling, and high-res capture via `maxPhotoDimensions`). Used from `BinDetailView` and `QuickAddItemView`.
- **Barcode/QR scanning:** `BarcodeScannerFullView` (AVFoundation). All call sites (`QuickAddItemView`, `ItemDetailView`, `QuantityAdjustmentView`, `BinListView`, `BarcodeManagementView`, `ItemInstanceDetailView`) go through it.

## Key Constraints

- **iOS 26.0+ minimum** — set in `IPHONEOS_DEPLOYMENT_TARGET`. `FoodItem` is additionally gated with `@available(iOS 26.0, *)` as a guard for the `@Model`-on-subclass actor-isolation workaround.
- **Required Info.plist keys**: `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`
- All data is **local-only** (no CloudKit sync — `cloudKitDatabase: .none` in `InventoryApp.swift`)
