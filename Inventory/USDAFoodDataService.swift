//
//  USDAFoodDataService.swift
//  Inventory
//
//  Wrapper around the USDA FoodData Central /foods/search endpoint.
//  Given a UPC/GTIN, returns a `USDALookupResult` with a populated
//  `NutritionFacts` (scaled to per-serving), a suggested item name,
//  and an optional weight string. Returns nil when there's no match —
//  no-match is a non-event, not an error.
//
//  Persistence note: nothing here writes to SwiftData. The result is
//  consumed by the Quick Add flow which copies values into existing
//  `Item` fields, so this integration introduces zero schema risk.
//

import Foundation

// MARK: - Public types

enum USDAError: Error, LocalizedError, Equatable {
    case noAPIKey
    case invalidAPIKey
    case rateLimited
    case network(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .noAPIKey:
            return "No USDA API key. Add one in Settings."
        case .invalidAPIKey:
            return "USDA rejected the API key. Check it in Settings."
        case .rateLimited:
            return "USDA rate limit reached (1000/hour). Try again later."
        case .network(let msg):
            return "USDA lookup failed: \(msg)"
        case .decoding(let msg):
            return "Couldn't read USDA response: \(msg)"
        }
    }
}

/// UI-side state for an in-flight or completed USDA lookup. Lives at
/// module scope (not inside one view) so any caller — Quick Add, the
/// Nutrition Facts editor, future entry points — uses the same enum
/// and can share status-banner code if we ever choose to.
enum USDAStatus: Equatable {
    case idle
    case looking
    case filled
    case noMatch
    case error(String)
}

struct USDALookupResult: Equatable {
    /// Suggested name — combines `brandOwner` and `description` when
    /// both are present.
    let prefillName: String
    /// Per-serving values, ready to drop into `Item.nutritionFacts`.
    let nutritionFacts: NutritionFacts
    /// Optional packaging weight string (e.g. "12 OZ"). Maps to
    /// `Item.weight: String?`.
    let weight: String?
    /// USDA-supplied category labels. Pulls from
    /// `brandedFoodCategory` (manufacturer-reported, present on
    /// Branded items) AND `foodCategory` (FDC-curated, present on
    /// Foundation / SR Legacy / Survey items). Both are surfaced
    /// because they sometimes coexist (a branded food may also
    /// classify into the FDC taxonomy) and the user usually wants
    /// both attached as tags. Order is `brandedFoodCategory` first
    /// for callers that only want the most user-facing one. Empty
    /// when neither field was set.
    let categories: [String]
}

// MARK: - Service

actor USDAFoodDataService {
    static let shared = USDAFoodDataService()

    /// Inject for tests. Default uses `URLSession.shared.data(for:)`.
    typealias Fetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let fetcher: Fetcher

    init(fetcher: @escaping Fetcher = { try await URLSession.shared.data(for: $0) }) {
        self.fetcher = fetcher
    }

    /// Search the FDC Branded dataset by UPC. Returns nil if the API
    /// has no record for this code (the common case for store brands
    /// and non-US products); throws for transport/auth/rate issues so
    /// callers can surface them distinctly.
    func lookup(upc: String, apiKey: String) async throws -> USDALookupResult? {
        // UPCs only exist in Branded — restrict for relevance.
        let foods = try await rawSearch(
            query: upc,
            apiKey: apiKey,
            pageSize: 5,
            dataTypes: ["Branded"]
        )
        guard let food = Self.pickFood(from: foods, matching: upc) else { return nil }
        return Self.toResult(food)
    }

    /// Search FDC's Branded + Foundation + SR Legacy datasets by free
    /// text (name, brand, description). Returns the raw results so the
    /// UI can present them for the user to pick from — name searches
    /// commonly produce multiple plausible matches across dataTypes
    /// (a Branded "Cheddar Cheese" alongside an SR Legacy "Cheese,
    /// cheddar") and we don't want to silently auto-pick. Maps to
    /// lookup results via `USDAFoodDataService.toResult` once the
    /// user selects one.
    func searchByText(
        query: String,
        apiKey: String,
        pageSize: Int = 25
    ) async throws -> [USDABrandedFood] {
        try await rawSearch(
            query: query,
            apiKey: apiKey,
            pageSize: pageSize,
            dataTypes: ["Branded", "Foundation", "SR Legacy"]
        )
    }

    /// Shared HTTP/decode pipeline for both UPC and name lookups. Builds
    /// the URL, runs the request, classifies HTTP errors, decodes the
    /// envelope, and returns the foods list.
    private func rawSearch(
        query: String,
        apiKey: String,
        pageSize: Int,
        dataTypes: [String]
    ) async throws -> [USDABrandedFood] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw USDAError.noAPIKey }
        guard let url = Self.searchURL(
            query: query,
            pageSize: pageSize,
            apiKey: trimmedKey,
            dataTypes: dataTypes
        ) else {
            return []
        }

        let request = URLRequest(url: url, timeoutInterval: 15)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetcher(request)
        } catch {
            throw USDAError.network(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200...299: break
            case 401, 403:  throw USDAError.invalidAPIKey
            case 429:       throw USDAError.rateLimited
            default:        throw USDAError.network("HTTP \(http.statusCode)")
            }
        }

        do {
            return try JSONDecoder().decode(SearchResponse.self, from: data).foods
        } catch {
            throw USDAError.decoding(error.localizedDescription)
        }
    }

    // MARK: - Pure helpers (testable)

    static func searchURL(
        query: String,
        pageSize: Int = 5,
        apiKey: String,
        dataTypes: [String] = ["Branded"]
    ) -> URL? {
        var components = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")
        var items: [URLQueryItem] = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "api_key", value: apiKey),
        ]
        // FDC accepts repeated `dataType` query params for OR-filtering
        // across datasets — pass each one separately so the search hits
        // Branded + Foundation + SR Legacy in a single request.
        for dataType in dataTypes {
            items.append(URLQueryItem(name: "dataType", value: dataType))
        }
        components?.queryItems = items
        return components?.url
    }

    /// Prefer the result whose `gtinUpc` matches the queried UPC
    /// exactly (FDC sometimes returns adjacent products keyed by
    /// description match too). Falls back to the first result.
    static func pickFood(from foods: [USDABrandedFood], matching upc: String) -> USDABrandedFood? {
        if let exact = foods.first(where: { $0.gtinUpc?.trimmingCharacters(in: .whitespaces) == upc }) {
            return exact
        }
        return foods.first
    }

    static func toResult(_ food: USDABrandedFood) -> USDALookupResult {
        USDALookupResult(
            prefillName: composedName(food),
            nutritionFacts: mapNutrients(food),
            weight: food.packageWeight?.trimmingCharacters(in: .whitespaces).nonEmpty,
            categories: collectedCategories(food)
        )
    }

    /// Pull every populated category string off a food, in order:
    /// `brandedFoodCategory` (manufacturer-facing) then `foodCategory`
    /// (FDC taxonomy). Trim whitespace, drop empties, dedupe by
    /// case-insensitive equality so a branded food whose two
    /// categories happen to match doesn't tag twice.
    static func collectedCategories(_ food: USDABrandedFood) -> [String] {
        let raw: [String?] = [food.brandedFoodCategory, food.foodCategory]
        var seen = Set<String>()
        var result: [String] = []
        for entry in raw {
            guard let trimmed = entry?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty
            else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    /// "Brand — Description" when a brand is set, else the description
    /// alone. Trims trailing whitespace and dedupes obvious cases where
    /// the description already starts with the brand name.
    static func composedName(_ food: USDABrandedFood) -> String {
        let desc = food.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = (food.brandOwner ?? food.brandName)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if brand.isEmpty { return desc }
        if desc.localizedCaseInsensitiveContains(brand) { return desc }
        return "\(brand) — \(desc)"
    }

    /// FDC Branded data reports nutrients per 100g (or per 100ml for
    /// liquids). Multiply by `servingSize / 100` so the values we
    /// store match what's printed on the package — same convention as
    /// the OCR path. We treat ml ≈ g for scaling (USDA does too).
    /// Falls back to factor 1.0 when we can't tell, which preserves
    /// the raw per-100 numbers rather than producing nonsense.
    static func mapNutrients(_ food: USDABrandedFood) -> NutritionFacts {
        let factor: Double = {
            guard let size = food.servingSize, size > 0 else { return 1.0 }
            switch (food.servingSizeUnit ?? "").lowercased() {
            case "g", "grm", "ml", "mlt": return size / 100.0
            default: return 1.0
            }
        }()

        var facts = NutritionFacts()
        facts.servingSize = food.householdServingFullText?.nonEmpty
            ?? formattedServingSize(food)

        for nutrient in food.foodNutrients {
            let scaled = nutrient.value * factor
            switch nutrient.nutrientId {
            case 1008: facts.calories = Int(scaled.rounded())
            case 1004: facts.totalFatGrams = scaled
            case 1258: facts.saturatedFatGrams = scaled
            case 1257: facts.transFatGrams = scaled
            case 1253: facts.cholesterolMg = scaled
            case 1093: facts.sodiumMg = scaled
            case 1005: facts.totalCarbohydrateGrams = scaled
            case 1079: facts.dietaryFiberGrams = scaled
            case 2000: facts.totalSugarsGrams = scaled
            case 1235: facts.addedSugarsGrams = scaled
            case 1003: facts.proteinGrams = scaled
            default: break
            }
        }
        return facts
    }

    private static func formattedServingSize(_ food: USDABrandedFood) -> String? {
        guard let size = food.servingSize, let unit = food.servingSizeUnit else { return nil }
        let n = size.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(size)) : String(size)
        return "\(n) \(unit)"
    }
}

// MARK: - Wire format

nonisolated struct SearchResponse: Decodable {
    let foods: [USDABrandedFood]
}

nonisolated struct USDABrandedFood: Decodable {
    let fdcId: Int
    let description: String
    let brandOwner: String?
    let brandName: String?
    let gtinUpc: String?
    let servingSize: Double?
    let servingSizeUnit: String?
    let householdServingFullText: String?
    let packageWeight: String?
    /// Manufacturer-reported category for Branded foods. Free-form,
    /// not part of a controlled vocabulary.
    let brandedFoodCategory: String?
    /// FDC-curated category, present on Foundation / SR Legacy /
    /// Survey items and sometimes set on Branded items too. Search
    /// responses flatten this to a string regardless of source.
    let foodCategory: String?
    let foodNutrients: [USDANutrient]
}

nonisolated struct USDANutrient: Decodable {
    let nutrientId: Int
    let nutrientName: String?
    let value: Double
    let unitName: String?
}

// MARK: - Convenience

private nonisolated extension String {
    /// `nil` when empty after the caller's trimming; keeps optional-chained
    /// fallbacks tidy.
    var nonEmpty: String? { isEmpty ? nil : self }
}
