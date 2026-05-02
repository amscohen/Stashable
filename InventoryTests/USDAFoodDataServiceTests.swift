//
//  USDAFoodDataServiceTests.swift
//  InventoryTests
//
//  Pure-mapping coverage for the USDA → NutritionFacts pipeline. Avoids
//  hitting the live network by injecting a Fetcher closure that returns
//  fixture JSON.
//

import Testing
import Foundation
@testable import Stashable

@Suite("USDA FoodData mapping")
struct USDAFoodDataServiceTests {

    // MARK: - URL building

    @Test("Search URL includes the query, dataType=Branded, and the api key")
    func searchURLBuilding() {
        let url = USDAFoodDataService.searchURL(query: "049000028911", apiKey: "ABC")
        #expect(url != nil)
        let s = url!.absoluteString
        #expect(s.contains("query=049000028911"))
        #expect(s.contains("dataType=Branded"))
        #expect(s.contains("api_key=ABC"))
    }

    @Test("searchByText returns the decoded foods array unchanged")
    func searchByTextReturnsResults() async throws {
        let json = """
        {
          "foods": [
            { "fdcId": 1, "description": "First", "brandOwner": "A",
              "brandName": null, "gtinUpc": null, "servingSize": null,
              "servingSizeUnit": null, "householdServingFullText": null,
              "packageWeight": null, "foodNutrients": [] },
            { "fdcId": 2, "description": "Second", "brandOwner": "B",
              "brandName": null, "gtinUpc": null, "servingSize": null,
              "servingSizeUnit": null, "householdServingFullText": null,
              "packageWeight": null, "foodNutrients": [] }
          ]
        }
        """.data(using: .utf8)!
        let service = USDAFoodDataService(fetcher: { _ in (json, httpResponse(status: 200)) })
        let results = try await service.searchByText(query: "anything", apiKey: "KEY")
        #expect(results.count == 2)
        #expect(results.first?.description == "First")
        #expect(results.last?.description == "Second")
    }

    // MARK: - Result selection

    @Test("Picks the result whose gtinUpc matches the queried UPC exactly")
    func picksExactGTINMatch() {
        let foods = [
            sampleFood(fdcId: 1, gtinUpc: "111111111111", description: "Other"),
            sampleFood(fdcId: 2, gtinUpc: "049000028911", description: "Target"),
            sampleFood(fdcId: 3, gtinUpc: "999999999999", description: "Adjacent"),
        ]
        let pick = USDAFoodDataService.pickFood(from: foods, matching: "049000028911")
        #expect(pick?.fdcId == 2)
    }

    @Test("Falls back to the first result when no exact gtinUpc match exists")
    func fallsBackToFirstResult() {
        let foods = [
            sampleFood(fdcId: 7, gtinUpc: nil, description: "Closest match"),
            sampleFood(fdcId: 8, gtinUpc: "111111111111", description: "Different UPC"),
        ]
        let pick = USDAFoodDataService.pickFood(from: foods, matching: "049000028911")
        #expect(pick?.fdcId == 7)
    }

    // MARK: - Name composition

    @Test("Composed name combines brandOwner with description")
    func composedNameWithBrand() {
        let food = sampleFood(brandOwner: "Acme Co.", description: "Cheese Crackers")
        #expect(USDAFoodDataService.composedName(food) == "Acme Co. — Cheese Crackers")
    }

    @Test("Doesn't double up the brand when the description already includes it")
    func composedNameSkipsDuplicateBrand() {
        let food = sampleFood(brandOwner: "Acme", description: "Acme Cheese Crackers")
        #expect(USDAFoodDataService.composedName(food) == "Acme Cheese Crackers")
    }

    @Test("Falls back to description alone when no brand is set")
    func composedNameWithoutBrand() {
        let food = sampleFood(brandOwner: nil, brandName: nil, description: "Generic crackers")
        #expect(USDAFoodDataService.composedName(food) == "Generic crackers")
    }

    // MARK: - Per-serving scaling

    @Test("Scales per-100g nutrients to the per-serving values printed on the package")
    func scalesPer100gToPerServing() {
        // 30g serving, with per-100g nutrients. 30/100 = 0.3 multiplier.
        let food = sampleFood(
            servingSize: 30,
            servingSizeUnit: "g",
            householdServingFullText: "About 13 crackers",
            foodNutrients: [
                USDANutrient(nutrientId: 1008, nutrientName: "Energy", value: 500, unitName: "KCAL"),
                USDANutrient(nutrientId: 1004, nutrientName: "Total fat", value: 25, unitName: "G"),
                USDANutrient(nutrientId: 1003, nutrientName: "Protein", value: 10, unitName: "G"),
                USDANutrient(nutrientId: 1093, nutrientName: "Sodium", value: 800, unitName: "MG"),
            ]
        )
        let facts = USDAFoodDataService.mapNutrients(food)
        #expect(facts.calories == 150)         // 500 * 0.3
        #expect(facts.totalFatGrams == 7.5)    // 25 * 0.3
        #expect(facts.proteinGrams == 3.0)     // 10 * 0.3
        #expect(facts.sodiumMg == 240)         // 800 * 0.3
        #expect(facts.servingSize == "About 13 crackers")
    }

    @Test("Treats ml as ≈ g for liquid serving scaling")
    func scalesMlServings() {
        let food = sampleFood(
            servingSize: 240,
            servingSizeUnit: "ml",
            householdServingFullText: "1 cup",
            foodNutrients: [
                USDANutrient(nutrientId: 1008, nutrientName: "Energy", value: 50, unitName: "KCAL"),
            ]
        )
        let facts = USDAFoodDataService.mapNutrients(food)
        #expect(facts.calories == 120)         // 50 * (240/100)
        #expect(facts.servingSize == "1 cup")
    }

    @Test("Builds a fallback servingSize string when householdServingFullText is missing")
    func buildsFallbackServingSize() {
        let food = sampleFood(
            servingSize: 30,
            servingSizeUnit: "g",
            householdServingFullText: nil,
            foodNutrients: []
        )
        let facts = USDAFoodDataService.mapNutrients(food)
        #expect(facts.servingSize == "30 g")
    }

    @Test("Leaves nutrient fields nil when the API didn't return them")
    func leavesUnreportedNutrientsNil() {
        let food = sampleFood(
            servingSize: 30,
            servingSizeUnit: "g",
            foodNutrients: [
                USDANutrient(nutrientId: 1008, nutrientName: "Energy", value: 100, unitName: "KCAL")
            ]
        )
        let facts = USDAFoodDataService.mapNutrients(food)
        #expect(facts.calories != nil)
        #expect(facts.totalFatGrams == nil)
        #expect(facts.cholesterolMg == nil)
        #expect(facts.dietaryFiberGrams == nil)
    }

    // MARK: - End-to-end (mocked transport)

    @Test("Lookup returns nil for an empty `foods` array (no match)")
    func lookupReturnsNilForNoMatch() async throws {
        let service = USDAFoodDataService(fetcher: { _ in
            (Data("{\"foods\":[]}".utf8), httpResponse(status: 200))
        })
        let result = try await service.lookup(upc: "000000000000", apiKey: "KEY")
        #expect(result == nil)
    }

    @Test("Lookup throws .invalidAPIKey on 403")
    func lookupThrowsInvalidKey() async {
        let service = USDAFoodDataService(fetcher: { _ in
            (Data(), httpResponse(status: 403))
        })
        do {
            _ = try await service.lookup(upc: "049000028911", apiKey: "BAD")
            Issue.record("Expected throw")
        } catch let err as USDAError {
            #expect(err == .invalidAPIKey)
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test("Lookup throws .rateLimited on 429")
    func lookupThrowsRateLimited() async {
        let service = USDAFoodDataService(fetcher: { _ in
            (Data(), httpResponse(status: 429))
        })
        do {
            _ = try await service.lookup(upc: "049000028911", apiKey: "KEY")
            Issue.record("Expected throw")
        } catch let err as USDAError {
            #expect(err == .rateLimited)
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test("Lookup throws .noAPIKey when the key is empty/whitespace")
    func lookupThrowsNoAPIKey() async {
        let service = USDAFoodDataService(fetcher: { _ in
            (Data("{\"foods\":[]}".utf8), httpResponse(status: 200))
        })
        do {
            _ = try await service.lookup(upc: "049000028911", apiKey: "   ")
            Issue.record("Expected throw")
        } catch let err as USDAError {
            #expect(err == .noAPIKey)
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test("Result carries brandedFoodCategory through in `categories`")
    func brandedCategoryPassThrough() {
        let food = sampleFood(
            description: "Cheese Crackers",
            brandedFoodCategory: "Crackers"
        )
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories == ["Crackers"])
    }

    @Test("Result also includes FDC-curated foodCategory when present")
    func foodCategoryPassThrough() {
        let food = sampleFood(
            description: "Cheddar, raw",
            foodCategory: "Dairy and Egg Products"
        )
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories == ["Dairy and Egg Products"])
    }

    @Test("Both categories surface, brandedFoodCategory first, when both are set")
    func bothCategoriesPassThrough() {
        let food = sampleFood(
            description: "Cheddar Cheese",
            brandedFoodCategory: "Cheese",
            foodCategory: "Dairy and Egg Products"
        )
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories == ["Cheese", "Dairy and Egg Products"])
    }

    @Test("Categories that match case-insensitively are deduped")
    func categoriesAreDeduped() {
        let food = sampleFood(
            description: "Cheese",
            brandedFoodCategory: "Cheese",
            foodCategory: "cheese"
        )
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories == ["Cheese"])
    }

    @Test("Result.categories is empty when the API returned neither field")
    func categoriesAbsent() {
        let food = sampleFood(description: "Generic")
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories.isEmpty)
    }

    @Test("Whitespace-only category strings are filtered out")
    func whitespaceCategoriesFiltered() {
        let food = sampleFood(
            description: "Generic",
            brandedFoodCategory: "   ",
            foodCategory: ""
        )
        let result = USDAFoodDataService.toResult(food)
        #expect(result.categories.isEmpty)
    }

    @Test("Search URL repeats the dataType param for each value passed")
    func dataTypeFanout() {
        let url = USDAFoodDataService.searchURL(
            query: "cheese",
            apiKey: "K",
            dataTypes: ["Branded", "Foundation", "SR Legacy"]
        )
        let s = url!.absoluteString
        #expect(s.contains("dataType=Branded"))
        #expect(s.contains("dataType=Foundation"))
        // FDC accepts URL-encoded spaces; just check the dataType key
        // appears the right number of times.
        let dataTypeOccurrences = s.components(separatedBy: "dataType=").count - 1
        #expect(dataTypeOccurrences == 3)
    }

    @Test("End-to-end: realistic FDC payload maps to per-serving NutritionFacts and a clean name")
    func endToEndMapping() async throws {
        let json = """
        {
          "foods": [
            {
              "fdcId": 12345,
              "description": "Cheese Crackers, Original",
              "brandOwner": "Acme Foods Inc.",
              "brandName": "AcmeBrand",
              "gtinUpc": "049000028911",
              "servingSize": 30,
              "servingSizeUnit": "g",
              "householdServingFullText": "About 13 crackers (30g)",
              "packageWeight": "12 OZ",
              "brandedFoodCategory": "Crackers",
              "foodNutrients": [
                { "nutrientId": 1008, "nutrientName": "Energy", "value": 500, "unitName": "KCAL" },
                { "nutrientId": 1004, "nutrientName": "Total lipid (fat)", "value": 25, "unitName": "G" },
                { "nutrientId": 1258, "nutrientName": "Saturated fat", "value": 10, "unitName": "G" },
                { "nutrientId": 1093, "nutrientName": "Sodium", "value": 1500, "unitName": "MG" },
                { "nutrientId": 1005, "nutrientName": "Carbohydrate", "value": 60, "unitName": "G" },
                { "nutrientId": 1003, "nutrientName": "Protein", "value": 10, "unitName": "G" }
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let service = USDAFoodDataService(fetcher: { _ in
            (json, httpResponse(status: 200))
        })
        let result = try await service.lookup(upc: "049000028911", apiKey: "KEY")
        #expect(result != nil)
        #expect(result?.prefillName == "Acme Foods Inc. — Cheese Crackers, Original")
        #expect(result?.weight == "12 OZ")
        #expect(result?.nutritionFacts.calories == 150)
        #expect(result?.nutritionFacts.totalFatGrams == 7.5)
        #expect(result?.nutritionFacts.saturatedFatGrams == 3)
        #expect(result?.nutritionFacts.sodiumMg == 450)
        #expect(result?.nutritionFacts.totalCarbohydrateGrams == 18)
        #expect(result?.nutritionFacts.proteinGrams == 3)
        #expect(result?.nutritionFacts.servingSize == "About 13 crackers (30g)")
        #expect(result?.categories == ["Crackers"])
    }
}

// MARK: - Helpers

private func sampleFood(
    fdcId: Int = 1,
    gtinUpc: String? = nil,
    brandOwner: String? = nil,
    brandName: String? = nil,
    description: String = "Sample",
    servingSize: Double? = nil,
    servingSizeUnit: String? = nil,
    householdServingFullText: String? = nil,
    packageWeight: String? = nil,
    brandedFoodCategory: String? = nil,
    foodCategory: String? = nil,
    foodNutrients: [USDANutrient] = []
) -> USDABrandedFood {
    USDABrandedFood(
        fdcId: fdcId,
        description: description,
        brandOwner: brandOwner,
        brandName: brandName,
        gtinUpc: gtinUpc,
        servingSize: servingSize,
        servingSizeUnit: servingSizeUnit,
        householdServingFullText: householdServingFullText,
        packageWeight: packageWeight,
        brandedFoodCategory: brandedFoodCategory,
        foodCategory: foodCategory,
        foodNutrients: foodNutrients
    )
}

private func httpResponse(status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
        url: URL(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: nil
    )!
}
