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

**Writes go through `InventoryMutations`.** `add(count:of:to:)`, `move`, `remove`, `consume`, `revive`, `assignQR` — centralized so the mutation layer stays the single source of correctness. Do not insert / delete `ItemInstance` rows from views directly.

**V6 dual-write window (still open).** `Item.unallocatedQuantity`, `ItemBinStorage.quantityInBin`, and `ItemBinStorage.instanceQRDates` are **legacy mirrors** of the instance data. `InventoryMutations` keeps them in sync on every write. Several reader sites still consume the mirrors instead of counting instances — `ItemDetailView`, `QuantityAdjustmentView`, `ItemStorageManagerView`, `BinDetailView` delete-merge, `BarcodeResolver` (one branch), `BarcodePrintView`. The planned V7 schema drops `ItemBinStorage` and the three legacy fields; those readers need to switch to instance-based counts first. `InventoryMutations.consistencyReport` is the drift-detection safety net during the window.

**Schema versioning.** `InventorySchema.swift` currently defines `InventorySchemaV5` (frozen, kept only for test fixtures and migration source) alongside the implicit V6 shape. V6 is the live schema; existing V5 stores are brought up via `PersistenceLoader.migrateV5toV6IfNeeded` — a **sqlite-direct extract → JSON snapshot → wipe → fresh V6 import** path, not a SwiftData `MigrationStage`. The V5 ENHANCEMENTS.md retro documents why ("Wall #1" — registering frozen + live `@Model` classes with the same name trips runtime metadata collisions). V1–V4 stores fall through to `PersistenceFailureView` for backup-restore recovery.

**Deletion and faults.** SwiftData attributes fault-resolve lazily; touching them after delete ordering can crash. `Item.resolveFaultsForDeletion()` warms `photos`, `lastLocationPhoto`, and `binStorages.count` before deletion — call it from any item deletion path (`ItemDetailView.deleteItem()`, `ContentView.performItemDeletion`).

**Barcode resolution.** `BarcodeResolver.resolve(_:items:bins:)` is the single source of truth for mapping a scanned code to an `Item`, `ItemInstance`, or `Bin`. Match order: `ItemInstance.qrCode` (labeled unit) → `Item.qrCode` → `ItemBinStorage.instanceQRDates` (legacy per-storage QR map — removed in V7) → `Item.barcode` (manufacturer) → `Bin.identifier`. All scan handlers go through it; do not re-implement the lookup.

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
