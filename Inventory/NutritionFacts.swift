//
//  NutritionFacts.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/5/26.
//

import Foundation
import SwiftUI
import SwiftData

/// User-authored row appended below the FDA panel ("Calcium 200mg",
/// "Vitamin D 4mcg"). Free-form strings on both sides — the app
/// doesn't try to validate units. As of V5 stored as a real
/// `Item.customNutritionRows` attribute; the legacy notes-marker
/// representation only survives long enough for `ItemMetaMigrator`
/// to lift it into the attribute during V4→V5 migration.
struct CustomNutritionRow: Codable, Equatable {
    var label: String
    var value: String
}

/// Reads the legacy notes-marker meta blob (V4 and earlier) and lifts
/// it into the V5 stored attributes. Two call sites:
///
///   1. `MigrationV4toV5` — every Item's notes is parsed during the
///      export-rebuild migration; rows + shelfLife land on the new V5
///      attributes and the markers are stripped from notes.
///   2. `InventoryBackupService.replaceAll` — when a user imports a
///      pre-V5 JSON backup file into a V5 store manually, the same
///      lift-and-strip runs so the import doesn't smuggle markers back
///      into the V5 schema.
///
/// Read-only by design: V5 NEVER writes the markers back. The format
/// is frozen for forensic recovery only.
enum ItemMetaMigrator {
    /// Magic markers used by V4 and earlier. Picked to be vanishingly
    /// unlikely to appear in user prose; left here only for parsing.
    private static let metaMarker = "\n\n⌗STASH_META_V2: "
    private static let legacyCustomRowsMarker = "\n\n⌗STASH_NUTRITION_ROWS_V1: "

    /// Outcome of parsing one Item's notes. Defaults are the V5 attribute
    /// defaults (no rows, 1-year shelf life) so callers can apply the
    /// result unconditionally.
    struct Parsed {
        var customRows: [CustomNutritionRow] = []
        var shelfLifeYears: Int = 1
        var strippedNotes: String
    }

    static func parse(notes: String) -> Parsed {
        var rows: [CustomNutritionRow] = []
        var shelfLife = 1
        if let range = notes.range(of: metaMarker) {
            let json = String(notes[range.upperBound...])
            if let data = json.data(using: .utf8),
               let blob = try? JSONDecoder().decode(LegacyItemMeta.self, from: data) {
                rows = blob.customRows
                shelfLife = blob.shelfLifeYears
            }
        } else if let range = notes.range(of: legacyCustomRowsMarker) {
            let json = String(notes[range.upperBound...])
            if let data = json.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([CustomNutritionRow].self, from: data) {
                rows = parsed
            }
        }
        return Parsed(
            customRows: rows,
            shelfLifeYears: shelfLife,
            strippedNotes: stripAllMetaMarkers(from: notes)
        )
    }

    /// Same shape as the V4 `ItemMeta` blob. Kept private + named with
    /// a "Legacy" prefix so app code can't accidentally write through it.
    private struct LegacyItemMeta: Codable {
        var customRows: [CustomNutritionRow]
        var shelfLifeYears: Int
    }

    private static func stripAllMetaMarkers(from text: String) -> String {
        var result = text
        for marker in [metaMarker, legacyCustomRowsMarker] {
            if let r = result.range(of: marker) {
                result = String(result[..<r.lowerBound])
            }
        }
        return result
    }
}

nonisolated struct NutritionFacts: Codable, Equatable {
    var servingSize: String?
    var servingsPerContainer: String?
    var calories: Int?
    var totalFatGrams: Double?
    var saturatedFatGrams: Double?
    var transFatGrams: Double?
    var cholesterolMg: Double?
    var sodiumMg: Double?
    var totalCarbohydrateGrams: Double?
    var dietaryFiberGrams: Double?
    var totalSugarsGrams: Double?
    var addedSugarsGrams: Double?
    var proteinGrams: Double?

    /// True when no field of this struct has been populated. The Item
    /// Details view uses this to decide whether to render the Nutrition
    /// Facts section, so we have to consider every field — previously this
    /// only looked at macros, which meant a label that parsed serving info
    /// but no macros (common with low-quality OCR) would silently hide the
    /// whole section even though we did capture useful data.
    var isEmpty: Bool {
        servingSize == nil &&
        servingsPerContainer == nil &&
        calories == nil &&
        totalFatGrams == nil &&
        saturatedFatGrams == nil &&
        transFatGrams == nil &&
        cholesterolMg == nil &&
        sodiumMg == nil &&
        totalCarbohydrateGrams == nil &&
        dietaryFiberGrams == nil &&
        totalSugarsGrams == nil &&
        addedSugarsGrams == nil &&
        proteinGrams == nil
    }
}

// MARK: - Display

struct NutritionFactsView: View {
    let facts: NutritionFacts
    /// Free-form user rows appended below the typed FDA fields.
    /// Sourced from `Item.customNutritionRows` at the call site —
    /// keeps the view stateless and reusable for both the card and
    /// the Smart Analysis sheet.
    var customRows: [CustomNutritionRow] = []

    var body: some View {
        Group {
            if let s = facts.servingsPerContainer {
                labeledRow("Servings Per Container", value: s)
            }
            if let s = facts.servingSize {
                labeledRow("Serving Size", value: s)
            }
            if let cal = facts.calories {
                HStack {
                    Text("Calories").fontWeight(.semibold)
                    Spacer()
                    Text("\(cal)")
                        .font(.title2)
                        .fontWeight(.bold)
                }
            }
            if let v = facts.totalFatGrams     { labeledRow("Total Fat",           value: fmt(v, "g")) }
            if let v = facts.saturatedFatGrams  { labeledRow("  Saturated Fat",      value: fmt(v, "g"), dimmed: true) }
            if let v = facts.transFatGrams      { labeledRow("  Trans Fat",           value: fmt(v, "g"), dimmed: true) }
            if let v = facts.cholesterolMg      { labeledRow("Cholesterol",          value: fmt(v, "mg")) }
            if let v = facts.sodiumMg           { labeledRow("Sodium",               value: fmt(v, "mg")) }
            if let v = facts.totalCarbohydrateGrams { labeledRow("Total Carbohydrate", value: fmt(v, "g")) }
            if let v = facts.dietaryFiberGrams  { labeledRow("  Dietary Fiber",      value: fmt(v, "g"), dimmed: true) }
            if let v = facts.totalSugarsGrams   { labeledRow("  Total Sugars",       value: fmt(v, "g"), dimmed: true) }
            if let v = facts.addedSugarsGrams   { labeledRow("  Added Sugars",       value: fmt(v, "g"), dimmed: true) }
            if let v = facts.proteinGrams       { labeledRow("Protein",              value: fmt(v, "g")) }

            ForEach(Array(customRows.enumerated()), id: \.offset) { _, row in
                if !(row.label.isEmpty && row.value.isEmpty) {
                    labeledRow(row.label, value: row.value)
                }
            }
        }
    }

    @ViewBuilder
    private func labeledRow(_ label: String, value: String, dimmed: Bool = false) -> some View {
        HStack {
            Text(label)
                .foregroundColor(dimmed ? .secondary : .primary)
                .fontWeight(dimmed ? .regular : .medium)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
        }
    }

    private func fmt(_ value: Double, _ unit: String) -> String {
        let formatted = value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value))"
            : String(format: "%.1f", value)
        return formatted + unit
    }
}

/// Styled "Nutrition Facts" card: section heading plus a green-tinted
/// rounded container holding the parsed values. Used by both the Smart
/// Analysis sheet and the Item Details screen so the on-screen
/// presentation is identical to what the user saw at capture time.
struct NutritionFactsCard: View {
    let facts: NutritionFacts
    var customRows: [CustomNutritionRow] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nutrition Facts")
                .font(.headline)
            VStack(spacing: 4) {
                NutritionFactsView(facts: facts, customRows: customRows)
            }
            .padding()
            .background(Color.green.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Editor

/// Sheet for hand-editing every field of a `NutritionFacts` blob.
/// Writes back to `item.nutritionFacts` and saves the model context on
/// commit so the change persists regardless of whether the parent
/// `ItemDetailView` is in edit mode.
///
/// Note: a "custom rows" capability (free-form rows beyond the FDA
/// panel) is intentionally absent. Storing them as a new SwiftData
/// attribute or as an extension to the `NutritionFacts` Codable struct
/// both invalidate the V4 schema fingerprint and prevent the on-disk
/// store from loading. Re-introducing the feature requires a tested
/// V4→V5 migration path that we don't have yet.
struct NutritionFactsEditorView: View {
    let item: Item

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var draft: NutritionFacts

    // USDA lookup. Reuses the same settings keys as Quick Add so the
    // user only configures their API key once.
    @AppStorage("usdaAPIKey") private var usdaAPIKey: String = ""
    @State private var usdaStatus: USDAStatus = .idle
    /// User-entered UPC, used when `item.barcode` is empty or holds a
    /// non-UPC value (e.g. an app-generated QR ID like "ITM-…"). Local
    /// to the sheet — not written back to `item.barcode` so the editor
    /// stays focused on nutrition fields.
    @State private var upcInput: String = ""
    /// Drives presentation of the name-search sub-sheet (sheet(item:)
    /// with an Identifiable wrapper so it auto-clears on dismiss).
    @State private var nameSearchToken: NameSearchToken?
    /// Working copy of the user's custom rows. Hydrated from
    /// `item.customNutritionRows` in init and written back on save.
    @State private var customRows: [CustomNutritionRow]
    /// Tags attached on the most recent USDA lookup (one per
    /// category that came back — `brandedFoodCategory` and/or the
    /// FDC-curated `foodCategory`). Shown in the status row so the
    /// user gets visible confirmation that a tag landed — and so
    /// they can see when none did (FDC payload had no category for
    /// the food).
    @State private var lastUSDATags: [Tag] = []

    private struct NameSearchToken: Identifiable {
        let initialQuery: String
        var id: String { initialQuery }
    }

    init(item: Item) {
        self.item = item
        self._draft = State(initialValue: item.nutritionFacts ?? NutritionFacts())
        self._customRows = State(initialValue: item.customNutritionRows)
    }

    /// UPC pulled off `item.barcode` if it's already a 8/12/13/14-digit
    /// numeric code. Returns nil for QR text or empty barcodes — those
    /// fall back to the manual `upcInput` field.
    private var upcFromItemBarcode: String? {
        guard let raw = item.barcode else { return nil }
        return Self.normalizedUPC(raw)
    }

    /// UPC the lookup will use — item barcode if it's UPC-shaped, else
    /// whatever the user typed.
    private var effectiveUPC: String? {
        upcFromItemBarcode ?? Self.normalizedUPC(upcInput)
    }

    private var canLookupUSDA: Bool {
        !usdaAPIKey.trimmingCharacters(in: .whitespaces).isEmpty &&
        effectiveUPC != nil &&
        usdaStatus != .looking
    }

    /// Normalize a candidate UPC string. Returns the digits when the
    /// input is 8/12/13/14 numeric digits, else nil.
    private static func normalizedUPC(_ raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        guard digits.count == raw.count else { return nil }
        switch digits.count {
        case 8, 12, 13, 14: return digits
        default: return nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                usdaSection

                Section("Serving") {
                    optionalText("Serving Size", binding: $draft.servingSize, placeholder: "1 cup (240g)")
                    optionalText("Servings Per Container", binding: $draft.servingsPerContainer, placeholder: "About 4")
                }

                Section("Macros") {
                    optionalInt("Calories", binding: $draft.calories)
                    optionalDouble("Total Fat (g)", binding: $draft.totalFatGrams)
                    optionalDouble("Saturated Fat (g)", binding: $draft.saturatedFatGrams)
                    optionalDouble("Trans Fat (g)", binding: $draft.transFatGrams)
                    optionalDouble("Cholesterol (mg)", binding: $draft.cholesterolMg)
                    optionalDouble("Sodium (mg)", binding: $draft.sodiumMg)
                    optionalDouble("Total Carbohydrate (g)", binding: $draft.totalCarbohydrateGrams)
                    optionalDouble("Dietary Fiber (g)", binding: $draft.dietaryFiberGrams)
                    optionalDouble("Total Sugars (g)", binding: $draft.totalSugarsGrams)
                    optionalDouble("Added Sugars (g)", binding: $draft.addedSugarsGrams)
                    optionalDouble("Protein (g)", binding: $draft.proteinGrams)
                }

                Section {
                    ForEach(Array(customRows.enumerated()), id: \.offset) { index, _ in
                        HStack {
                            TextField("Label", text: customRowBinding(index, keyPath: \.label))
                            Spacer()
                            TextField("Value", text: customRowBinding(index, keyPath: \.value))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .onDelete(perform: deleteCustomRows)

                    Button {
                        customRows.append(CustomNutritionRow(label: "", value: ""))
                    } label: {
                        Label("Add Row", systemImage: "plus")
                    }
                } header: {
                    Text("Custom Rows")
                } footer: {
                    Text("For nutrients beyond the standard panel — e.g. Calcium 200mg, Vitamin D 4mcg.")
                }
            }
            .navigationTitle("Nutrition Facts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .sheet(item: $nameSearchToken) { token in
                USDANameSearchSheet(
                    initialQuery: token.initialQuery,
                    apiKey: usdaAPIKey
                ) { result in
                    applyUSDAResult(result)
                    usdaStatus = .filled
                }
            }
        }
    }

    // MARK: - USDA lookup

    /// Section that lets the user pull canonical nutrition data from
    /// USDA FoodData Central. Always visible — when a prerequisite is
    /// missing (no key, no UPC) the section explains what's needed and
    /// disables the action, rather than disappearing silently. If the
    /// item lacks a UPC barcode (or its barcode is a QR string), a
    /// text field appears so the user can type the UPC printed on the
    /// package directly.
    private var usdaSection: some View {
        Section {
            // UPC source: item.barcode wins when it's UPC-shaped, else
            // surface a TextField so the user can type/paste one.
            if let existing = upcFromItemBarcode {
                LabeledContent("UPC") {
                    Text(existing)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Text("UPC")
                    Spacer()
                    TextField("12-digit UPC", text: $upcInput)
                        .keyboardType(.numberPad)
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 180)
                }
            }

            Button {
                Task { await runUSDALookup() }
            } label: {
                HStack {
                    if usdaStatus == .looking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(usdaStatus == .looking ? "Looking up…" : "Look Up by UPC")
                }
            }
            .disabled(!canLookupUSDA)

            Button {
                nameSearchToken = NameSearchToken(initialQuery: item.name)
            } label: {
                Label("Search by Name…", systemImage: "magnifyingglass")
            }
            .disabled(usdaAPIKey.trimmingCharacters(in: .whitespaces).isEmpty)

            statusRow
        } header: {
            Text("USDA FoodData Central")
        } footer: {
            usdaSectionFooter
        }
    }

    /// Single source for the section's footer copy. Walks through the
    /// prerequisites in priority order so the user sees the next thing
    /// to fix, not a wall of conditional advice.
    @ViewBuilder
    private var usdaSectionFooter: some View {
        if usdaAPIKey.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Add a USDA API key in Settings to enable lookup.")
        } else if effectiveUPC == nil {
            Text("Enter the 12-digit UPC printed on the package, or use Search by Name. Either path fills the fields below — review before saving.")
        } else {
            Text("Fills the fields below with per-serving values from USDA. Review before saving.")
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch usdaStatus {
        case .idle, .looking:
            EmptyView()
        case .filled:
            VStack(alignment: .leading, spacing: 6) {
                Label("Filled. Review and save.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.footnote)
                if !lastUSDATags.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tagged:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(lastUSDATags) { tag in
                                TagPill(tag: tag)
                            }
                        }
                    }
                } else {
                    Text("No category in USDA's record — no tag added.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .noMatch:
            Label("No USDA match for this barcode.", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
                .font(.footnote)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.footnote)
        }
    }

    /// Hits FDC, then merges results into `draft`. Unlike the Quick
    /// Add path (which preserves any user-entered fields), this is an
    /// explicit, manual action — overwrite freely so the user gets the
    /// authoritative USDA values when they ask for them. They can still
    /// hit Cancel without saving.
    @MainActor
    private func runUSDALookup() async {
        guard let upc = effectiveUPC else { return }
        let key = usdaAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            usdaStatus = .error("Add a USDA API key in Settings.")
            return
        }
        // Reset visible tags from the prior call so the status row
        // accurately reflects this lookup, not a stale one.
        lastUSDATags = []
        usdaStatus = .looking
        do {
            let result = try await USDAFoodDataService.shared.lookup(upc: upc, apiKey: key)
            guard let result else {
                usdaStatus = .noMatch
                return
            }
            applyUSDAResult(result)
            usdaStatus = .filled
        } catch let err as USDAError {
            usdaStatus = .error(err.errorDescription ?? "USDA lookup failed.")
        } catch {
            usdaStatus = .error(error.localizedDescription)
        }
    }

    /// Apply a USDA lookup to the editor draft + the item itself.
    /// Replaces the nutrition draft (manual user action — they asked
    /// for the authoritative numbers) and attaches USDA's category as
    /// a tag if missing. Re-used from both the UPC lookup path and the
    /// name-search sub-sheet, so the rule holds: any time we apply
    /// nutrition facts from USDA, the category tag tags along.
    @MainActor
    private func applyUSDAResult(_ result: USDALookupResult) {
        draft = result.nutritionFacts
        attachUSDACategories(result.categories)
    }

    @MainActor
    private func attachUSDACategories(_ categories: [String]) {
        guard !categories.isEmpty else { return }
        let cleaned = categories
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return }
        let tags = Tag.findOrCreateTags(named: cleaned, in: modelContext)
        for tag in tags
            where !item.tags.contains(where: { $0.persistentModelID == tag.persistentModelID })
        {
            item.tags.append(tag)
        }
        // Surface every tag that resulted — even those already on the
        // item — so the user gets visible confirmation of what USDA
        // tagging produced.
        lastUSDATags = tags
    }

    // MARK: - Field helpers

    @ViewBuilder
    private func optionalText(_ label: String, binding: Binding<String?>, placeholder: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, text: Binding(
                get: { binding.wrappedValue ?? "" },
                set: {
                    let trimmed = $0.trimmingCharacters(in: .whitespaces)
                    binding.wrappedValue = trimmed.isEmpty ? nil : $0
                }
            ))
            .multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func optionalInt(_ label: String, binding: Binding<Int?>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("—", text: Binding(
                get: { binding.wrappedValue.map(String.init) ?? "" },
                set: {
                    let trimmed = $0.trimmingCharacters(in: .whitespaces)
                    binding.wrappedValue = trimmed.isEmpty ? nil : Int(trimmed)
                }
            ))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 100)
        }
    }

    @ViewBuilder
    private func optionalDouble(_ label: String, binding: Binding<Double?>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("—", text: Binding(
                get: {
                    guard let v = binding.wrappedValue else { return "" }
                    return v.truncatingRemainder(dividingBy: 1) == 0
                        ? String(Int(v))
                        : String(v)
                },
                set: {
                    let trimmed = $0.trimmingCharacters(in: .whitespaces)
                    binding.wrappedValue = trimmed.isEmpty ? nil : Double(trimmed)
                }
            ))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 100)
        }
    }

    /// Builds an editable `Binding<String>` into a property of a custom
    /// row at a specific index. Index-based access stays valid as long
    /// as the row at that index exists; `deleteCustomRows` keeps the
    /// array in sync with the visible rows.
    private func customRowBinding(
        _ index: Int,
        keyPath: WritableKeyPath<CustomNutritionRow, String>
    ) -> Binding<String> {
        Binding(
            get: {
                guard index < customRows.count else { return "" }
                return customRows[index][keyPath: keyPath]
            },
            set: { newValue in
                guard index < customRows.count else { return }
                customRows[index][keyPath: keyPath] = newValue
            }
        )
    }

    private func deleteCustomRows(at offsets: IndexSet) {
        customRows.remove(atOffsets: offsets)
    }

    private func save() {
        item.nutritionFacts = draft.isEmpty ? nil : draft
        // Strip blank rows so they don't render or persist.
        item.customNutritionRows = customRows.filter {
            !$0.label.isEmpty || !$0.value.isEmpty
        }
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - USDA Name Search

/// Sub-sheet presented from `NutritionFactsEditorView` when the user
/// doesn't have a UPC. Free-text-searches the FDC Branded dataset and
/// shows the candidates as a tappable list — picking one returns the
/// mapped `USDALookupResult` to the parent via the `onSelect` callback.
/// FDC's name search returns multiple plausible matches by design, so
/// we don't auto-pick.
struct USDANameSearchSheet: View {
    let initialQuery: String
    let apiKey: String
    let onSelect: (USDALookupResult) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var results: [USDABrandedFood] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    init(
        initialQuery: String,
        apiKey: String,
        onSelect: @escaping (USDALookupResult) -> Void
    ) {
        self.initialQuery = initialQuery
        self.apiKey = apiKey
        self.onSelect = onSelect
        self._query = State(initialValue: initialQuery)
    }

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Searching USDA…")
                            .foregroundStyle(.secondary)
                    }
                } else if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if hasSearched && results.isEmpty {
                    ContentUnavailableView(
                        "No matches",
                        systemImage: "magnifyingglass",
                        description: Text("Try a different name or include the brand.")
                    )
                } else {
                    ForEach(results, id: \.fdcId) { food in
                        Button {
                            onSelect(USDAFoodDataService.toResult(food))
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(USDAFoodDataService.composedName(food))
                                    .foregroundStyle(.primary)
                                if let serving = food.householdServingFullText, !serving.isEmpty {
                                    Text(serving)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Item name or brand")
            .onSubmit(of: .search) {
                Task { await runSearch() }
            }
            .navigationTitle("Search USDA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if !initialQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    await runSearch()
                }
            }
        }
    }

    @MainActor
    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        do {
            results = try await USDAFoodDataService.shared.searchByText(
                query: trimmed,
                apiKey: apiKey
            )
            hasSearched = true
        } catch let err as USDAError {
            errorMessage = err.errorDescription ?? "USDA search failed."
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}

