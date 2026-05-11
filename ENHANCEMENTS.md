# Enhancements

## Shipped

- [x] Allow editing of Nutrition Facts — edit individual rows + add custom rows. As of the V5 attribute promotion, custom rows live on `Item.customNutritionRows: [CustomNutritionRow]` directly. The legacy notes-marker representation is parsed read-only by `ItemMetaMigrator` for older stores / pre-v3 backup files, so existing data is lifted without user action.
- [x] Shelf life — `Item.shelfLifeYears: Int = 1` is a real stored attribute. Drives `ItemInstance.computedExpirationDate` (`dateAdded + parent.shelfLifeYears`), which is the seed value for the static, per-unit `ItemInstance.expirationDate`.
- [x] In the QR Code scanner, exit and return to Items screen on Cancel.
- [x] Stop scanning once an item is identified and its view is displayed.
- [x] Refactor the buttons on the Items screen — Scan + grouped `-`/`+`, hamburger separated, no Edit.
- [x] Consume button on `ItemInstanceDetailView`. As of the V5 status work, this is a soft-delete: flips `status` to `.consumed` and stamps `consumedDate`, so historical price/quantity/dateAdded data survives for analytics. Active-inventory totals exclude consumed units.
- [x] Unlabeled-instances view + bulk print.
- [x] Print + Update QR buttons on `ItemInstanceDetailView` (Update scans a label and rewrites `instance.qrCode`).
- [x] Print QR from `ItemInstanceDetailView`.
- [x] Quick Adjust Scan button — adds 1 unit using a scanned QR instead of minting a fresh one.
- [x] Pull nutrition data from USDA FoodData Central — Quick Add auto-looks up by UPC after barcode/photo, prefills name + per-serving `NutritionFacts` + weight, status banner in the review view, API key + auto-lookup toggle in Settings.
- [x] USDA Nutrition Facts editor lookup — UPC lookup or "Search by Name…" sub-sheet (Branded + Foundation + SR Legacy datasets) fills the draft with per-serving values.
- [x] USDA category → Tag — `brandedFoodCategory` and `foodCategory` both attach as item tags on every USDA-applied lookup; status banner shows the resulting `TagPill`s. Dedupe at `Tag.findOrCreateTags`.
- [x] Auto-backup safeguards — pre-launch SQLite snapshot (last 3) + post-launch JSON auto-backup (last 5); failure recovery view offers one-tap restore from either; `PersistenceLoader.overrideBaseDirectory` makes them testable, with 8 dedicated tests in `PersistenceLoaderTests`.
- [x] Recover-from-scan — Items + Storage tabs present a sheet to recreate an item or bin from an unknown printed code; default-kind biases by scanner prefix and entry tab.
- [x] Storage rename + scan — "Bin" → "Storage" in pickers and Quick Add; Scan Storage Label routes through `BarcodeResolver`. Storage assignment moved to per-instance UI; `ItemDetailView` editor no longer ships an item-level bin assignment.
- [x] QR target chooser in Quick Add — scanned codes land as either a new item or a new instance of an existing item (with picker), with optional Scan Container.
- [x] `ItemDetailView` view-body extraction — `foodItemBadge`, `readOnlyItemDetails`, `editorItemDetails`, `nutritionSection`, `unitsSection`, `photosSection`, `lastKnownLocationSection` so the type-checker can finish in finite time and future splits are straightforward.
- [x] Expiring Soon view — toolbar entry on Items tab with red badge counting (Expired + ≤30d). Pushes `ExpiringSoonView`, which buckets `ItemInstance`s into Expired / Next 30 / Next 90 / Later via the pure `ExpirationBuckets.from(_:now:)` helper. Day comparisons use `Calendar.startOfDay` so the boundary is stable across times of day. Filters to `.active` instances only — consumed units are out of inventory math.
- [x] Consumed History view — toolbar entry on Items tab next to Expiring (`clock.arrow.circlepath`). `ConsumedHistoryView` groups consumed `ItemInstance`s by `consumedDate` month via the pure `ConsumedHistoryGroups.from(_:now:calendar:)` helper, with summary rows for "This Month" + "Last 90 Days" (count + total spend) and per-month section headers. Leading swipe restores a row via `InventoryMutations.unconsume`. `ItemInstanceDetailView`'s primary action button switches between Consume (active) and Restore (consumed). `ItemDetailView` adds a per-item "Consumed" drilldown row (count + last consumed date) inside the Units section, hidden when nothing has been consumed for the item. Test gotcha discovered while wiring this: any test using `ModelContext(container)` instead of `container.mainContext` triggers a `SwiftData/ModelCoders.swift:1014` fatal ("[] failed to cast to a sequence" on Item) when run after other suites in the same process — `customNutritionRows: [CustomNutritionRow]` is the failing collection. Reproducible with `BinTests/binCreationDefaults` (which doesn't even save) preceding a save-using test on a fresh `ModelContext`. The fix is the convention every other test in the suite already follows: `@MainActor` + `container.mainContext`. Documented as a feedback memory so future tests don't repeat the bug.
- [x] V5 attribute promotion — added stored attributes for `Item.customNutritionRows`, `Item.shelfLifeYears`, `ItemInstance.expirationDate` (static, formerly computed), `ItemInstance.statusRaw` (`active`/`consumed`), `ItemInstance.consumedDate`. Notes-marker code stripped; `ItemMetaMigrator.parse(notes:)` survives read-only as the upgrade lift path. See "Schema upgrade — actual approach" below.
- [x] Soft-delete (consume) — `InventoryMutations.consume(_:in:)` sets `status = .consumed` + stamps `consumedDate` instead of deleting. `Item.totalQuantity`, `Bin.totalItems`, `ExpiringSoonView`, scan-to-consume, and swipe-to-consume all filter to active. `InventoryMutations.remove` retained for hard-delete (cascade paths only). `InventoryConsistency.check` compares legacy counts to *active* instance counts so consume doesn't look like dual-write drift.
- [x] Static per-unit expiration with recompute prompts — `ItemInstanceDetailView` exposes an editable `DatePicker("Expires")` with a "Reset to formula" button when `hasOverriddenExpiration` is true; changing `dateAdded` surfaces an alert offering to recompute. `ItemDetailView` after saving an item: if `shelfLifeYears` changed and active instances exist, a bulk alert offers to recompute every unit's expiration to the new formula (destructive — overrides any per-unit edits).
- [x] Formal `InventorySchemaV5` (label-only promotion). V5 is a sibling `VersionedSchema` of V4 referencing the **same** live `@Model` classes — only the `versionIdentifier` differs (5.0.0 vs 4.0.0). The migration plan is unchanged (V1→V2→V3→V4 stages); V5 is the schema the live container opens against, but is intentionally NOT a stage in the plan. Existing V4 stores match V5's hash and open as no-ops; older stores walk the V1→V4 chain and SwiftData lightweight-promotes the result. Sidesteps Wall #1 because no V4-frozen file is introduced — the runtime registry stays at exactly the same set of `@Model` classes as before. Trade-off: there is no explicit V4→V5 `MigrationStage`. The benefit is a real `InventorySchemaV5` that future evolution (real V5→V6 with field changes) can anchor on, even if that future bump still has to pick its own way around Wall #1 (JSON round-trip is the most likely route).

## Schema upgrade — actual approach

The V5 work shipped via SwiftData's automatic lightweight migration rather than the export-rebuild plan we'd documented. The wall both halves of the original plan hit:

- **Frozen V4 + custom export-rebuild:** registering V4-frozen `@Model` classes alongside live (V5) classes makes SwiftData's runtime metadata lookup pick the wrong class for fetches. Manifests as a SIGTRAP at "type metadata for Item" inside `FetchDescriptor<Item>()` after a migration run, even though both classes are namespaced and only one is registered with the active container. Production app launches cleanly (only one schema active at a time); tests crash because both classes load into the same process.
- **Reusing the same class for V4 and V5:** SwiftData rejects with "current model reference and the next model reference cannot be equal."

What actually shipped:

- `InventorySchema.swift` keeps a single live `InventorySchemaV4` referencing top-level live types. Live types now carry the V5 attributes — all additive (Optional, or with default values).
- No new `MigrationStage`. SwiftData detects the on-disk hash mismatch at container open and performs lightweight migration automatically, populating the new fields with their declared defaults.
- The JSON auto-backup acts as the safety net: if a future user's lightweight migration ever fails, `PersistenceFailureView` walks them through restoring from the last good backup. `InventoryBackupService.replaceAll` lifts notes-marker meta into the new attributes via `ItemMetaMigrator` whenever a v2-format backup is imported into a V5 store.

This trades the formal schema-version bump for simplicity. Trade-off documented here so a future reader knows why there's no `MigrationV4toV5.swift` despite the schema clearly evolving.

### Confirmation attempt (2026-05) — Wall #1 reproduced

Tried again on 2026-05-01 to formally promote the current shape to a versioned `InventorySchemaV5` (purely-additive, no field cleanup). Specifically:

- Added `InventorySchemaV4Frozen.swift` — namespaced copy of the V4-original shape, mirroring the V1/V2/V3 frozen pattern (7 model types: Item, FoodItem, Bin, ItemBinStorage, ItemInstance, CustomUnit, Tag).
- Pointed `InventorySchemaV4.models` at the namespaced frozen types.
- Added `InventorySchemaV5: VersionedSchema` referencing the live top-level types, version 5.0.0.
- Added `MigrationStage.lightweight(V4 → V5)`.
- Switched `InventoryApp.swift`, `InventoryBackup.swift`, and the test containers to V5.

**Build succeeded.** Running a single migration test in isolation **passed**. Running the full test suite **crashed repeatedly** with:

```
[error] CoreData: Could not materialize Objective-C class named "Array"
        from declared attribute value type "Array<Data>" of attribute named photos
SwiftData/ModelContext.swift:712: Fatal error: Failed to cast model
        Stashable.Item for PersistentIdentifier(...) to Item.
```

The error names `Stashable.Item` (correct live class) but the cast still fails — the runtime has multiple Swift type-metadata records claiming entity name "Item" (one per schema version's frozen class), and `FetchDescriptor<Item>` returns instances backed by the wrong one. The single-test-class case passed because fewer schemas got loaded, but adding V4-frozen pushed enough collisions into the runtime to break disambiguation in the multi-test process.

This is the **exact wall #1** documented above: the runtime metadata collision is real for V4-frozen specifically (V3-frozen + live coexists fine because V3 lacks the `ItemInstance` / `CustomUnit` entities and the count of colliding bare names stays lower).

Rolled back. Status quo restored — 194 tests in 30 suites passed after revert. No production state was affected.

### Successful retry (2026-05) — Plan M (label-only V5)

After the failed V4-frozen attempt, retried with a smaller approach: declare `InventorySchemaV5` referencing the **same live `@Model` classes** as V4, differing only in `versionIdentifier` (5.0.0 vs 4.0.0). No V4-frozen file. V5 stays out of the migration plan; the plan remains [V1, V2, V3, V4] with the existing stages. The live container opens against V5.

Build succeeded. Full serial test run: **194 tests in 30 suites passed.**

Why it sidesteps Wall #1: no new `@Model` classes are introduced. The runtime registry has exactly the same set of bare class names as before (live + V1/V2/V3 frozen). SwiftData's metadata-lookup ambiguity threshold isn't exceeded.

Why it doesn't trip "Duplicate version checksums": V4 and V5 hash identically (same models), but only V4 is in the migration plan's `schemas` array — V5 is just the schema the container opens against. SwiftData accepts V5 as the active schema even though it's not a stage destination, because V5's hash matches what the plan terminates at (V4-shape == V5-shape).

Trade-off: no explicit V4→V5 `MigrationStage`. The benefit is a real `InventorySchemaV5` that future schema bumps can anchor on. A future V5→V6 with non-additive changes will still face Wall #1 if it tries the frozen-V5-plus-live-V6 pattern — JSON round-trip on launch is the recommended route there (see Future work).

- [x] V6 cutover (Phase 1: infrastructure). `PersistenceLoader.makeContainer` now opens against `InventorySchemaV6`. The V1–V4 SwiftData `MigrationStage` chain and frozen V1/V2/V3 `@Model` classes are deleted — they'd trip Wall #1 with V6 live classes. V5→V6 happens via `migrateV5toV6IfNeeded`: sqlite-direct extract → pre-v6 JSON snapshot → wipe SQLite → fresh V6 container → import. Marker file (`schema-v6.marker`) makes it idempotent. `InventorySchemaV5` retained so test fixtures can still build V5-shape stores. Ancient V1–V4 stores (rare since V5 shipped) fall through to `PersistenceFailureView` for backup restore. Today V5 and V6 reference the same live classes so hashes match — the migration is effectively a no-op round-trip. Phase 2 below drops the dual-write fields and the hashes diverge.

## Future work

- **V6 Phase 2: drop dual-write fields.** With the V6 infrastructure shipped, the legacy fields (`Item.unallocatedQuantity` / `weight` / `lastLocationPhoto` / `dateAdded`) can be dropped from the live `Item`. Each field needs: read sites updated to the canonical computed accessor (`unallocatedInstanceCount`, etc.), dual-write code in `InventoryMutations` pruned, `InventoryConsistency` deleted (its dual-write invariants no longer apply). Once shipped, V6's schema hash diverges from V5's and the migration helper does its first real schema-change run. Keep `Item.qrCode` / `Item.price` / `Item.timestamp` — those have legitimate SKU-level UI surfaces.

### Repo / infra

- **Flesh out the README.** Current `README.md` is a 30-byte stub. Cover what the app does, the iOS 26+ requirement, the SwiftData schema-version story (link to `InventorySchema.swift`'s top-of-file guide), and the build/test commands from `CLAUDE.md`.
- **CI on push/PR.** GitHub Actions workflow running `xcodebuild test -scheme Stashable -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`. 194 tests across 30 suites — worth catching regressions before merge. Requires a runner image with Xcode 26 (likely `macos-26` once available; until then, a self-hosted runner or wait).
- **Branch protection on `main`.** Require PR + passing CI before merge. Only worth turning on after CI exists.
- **LICENSE.** Only matters if the repo is ever made public. Currently private.
