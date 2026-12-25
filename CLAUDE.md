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

Test files live inside `Inventory.xcodeproj/` (not in a separate `InventoryTests/` folder): `ItemTests.swift`, `BinTests.swift`, `TagTests.swift`, `BarcodeGeneratorTests.swift`, `InventoryIntegrationTests.swift`, `InventoryValidationTests.swift`, `TestUtilities.swift`.

Tests use the **Swift Testing** framework (`import Testing`, `@Test`, `#expect`) — not XCTest.

## Architecture Overview

### Data Layer — SwiftData

Four `@Model` classes form the schema, initialized in `InventoryApp.swift`:

- **`Item`** — inventory item with name, barcode, quantity (unallocated), photos, notes, tags, plus optional `qrCode`, `price`, `weight`. `FoodItem: Item` is a subclass gated on `@available(iOS 26.0, *)`.
- **`Bin`** — physical storage container with name, identifier, location, photos, tags
- **`ItemBinStorage`** — join record between Item and Bin; holds `quantityInBin` and a per-instance `instanceQRDates: [String: Date]` map (unique QRs generated when printing a label from a bin-storage context — see `BarcodePrintView`)
- **`Tag`** — label with name and hex color; has bidirectional relationships to both Items and Bins

Delete rules: Item and Bin deletions **cascade** to their `ItemBinStorage` records. Tags use **nullify** (tags survive item/bin deletion).

Effective item quantity = `item.quantity` (unallocated) + sum of `ItemBinStorage.quantityInBin`. Never conflate the two.

**Schema versioning.** The schema is wired through `InventorySchemaV1: VersionedSchema` in `InventorySchema.swift`, and the `ModelContainer` uses `InventoryMigrationPlan` as its migration plan. V1 currently re-exports the top-level `@Model` types rather than nesting them. The top-of-file guide in `InventorySchema.swift` documents how to freeze V1 and add V2 when the first schema change lands (copy models into the V1 namespace, add V2, add a `MigrationStage`, bump typealiases).

**Deletion and faults.** SwiftData attributes fault-resolve lazily; touching them after delete ordering can crash. `Item.resolveFaultsForDeletion()` warms `photos`, `lastLocationPhoto`, and `binStorages.count` before deletion — call it from any item deletion path (`ItemDetailView.deleteItem()`, `ContentView.performItemDeletion`).

**Barcode resolution.** `BarcodeResolver.resolve(_:items:bins:)` is the single source of truth for mapping a scanned code to an `Item` or `Bin`. Match order: `Item.barcode` → `Item.qrCode` → `Bin.identifier`. All scan handlers (`ContentView`, `BarcodeManagementView`, `QuickAddItemView`) should go through it rather than re-implementing the lookup.

### UI Layer — SwiftUI

Tab-based navigation defined in `ContentView.swift` with four tabs: Items, Bins, Barcodes, Tags. Lists use SwiftData `@Query` for live updates.

Cross-view navigation (e.g., tapping a barcode scan result to open an item) uses `NotificationCenter` with custom notification names (`.navigateToItem`, `.navigateToBin`).

### Services

- **`BarcodeGenerator`** (singleton) — generates unique barcodes (timestamp-based), validates strings, renders `CIImage` for Code 128 / QR / Aztec / PDF417 formats
- **`ObjectRecognitionService`** (`@MainActor @ObservableObject`) — Vision framework wrapper for OCR and object recognition; maps recognized objects to inventory categories

### Camera and barcode scanning

One implementation each — do NOT add alternates:

- **Photo capture:** `CameraView` (SwiftUI + AVCaptureSession, with flash toggle, cancel, permission handling, and high-res capture via `maxPhotoDimensions`). Used from `BinDetailView` and `QuickAddItemView`.
- **Barcode/QR scanning:** `BarcodeScannerFullView` (AVFoundation). All call sites (`QuickAddItemView`, `ItemDetailView`, `QuantityAdjustmentView`, `BinListView`, `BarcodeManagementView`, `ItemInstanceDetailView`) go through it.

## Key Constraints

- **iOS 26.0+ minimum** — set in `IPHONEOS_DEPLOYMENT_TARGET`. `FoodItem` is additionally gated with `@available(iOS 26.0, *)` as a guard for the `@Model`-on-subclass actor-isolation workaround.
- **Required Info.plist keys**: `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`
- All data is **local-only** (no CloudKit sync — `cloudKitDatabase: .none` in `InventoryApp.swift`)
