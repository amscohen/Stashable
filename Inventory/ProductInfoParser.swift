//
//  ProductInfoParser.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/5/26.
//

import Foundation

struct ProductInfo {
    var price: Double?
    var weight: String?
}

struct ProductInfoParser {

    // Compiled once at first access. Crashes immediately if patterns are malformed,
    // which is the right behavior — these are compile-time-constant strings.
    private static let pricePattern = try! NSRegularExpression(
        pattern: #"[\$£€¥₩]\s*(\d{1,6}(?:[.,]\d{1,2})?)|(\d{1,6}(?:[.,]\d{2}))\s*(?:USD|CAD|EUR|GBP)|\bprice[:\s]+[\$£€¥]?\s*(\d{1,6}(?:[.,]\d{1,2})?)"#,
        options: .caseInsensitive
    )

    // Matches patterns like: 5 oz, 1.5 lbs, 500g, 250 ml, 1.2kg, 16 fl oz
    private static let weightPattern = try! NSRegularExpression(
        pattern: #"\b(\d+(?:[.,]\d+)?)\s*(oz|lb|lbs|g|kg|mg|ml|l|fl\s*oz|fluid\s*oz|ounce|ounces|pound|pounds|gram|grams|kilogram|kilograms|liter|liters|milliliter|milliliters)\b"#,
        options: .caseInsensitive
    )

    static func parse(from lines: [String]) -> ProductInfo {
        var info = ProductInfo()

        for line in lines {
            let range = NSRange(line.startIndex..., in: line)

            if info.price == nil {
                if let match = Self.pricePattern.firstMatch(in: line, range: range) {
                    // Try each capture group for the numeric value
                    for groupIndex in 1...3 {
                        let groupRange = match.range(at: groupIndex)
                        if groupRange.location != NSNotFound,
                           let swiftRange = Range(groupRange, in: line) {
                            let numStr = line[swiftRange]
                                .replacingOccurrences(of: ",", with: ".")
                            if let value = Double(numStr) {
                                info.price = value
                                break
                            }
                        }
                    }
                }
            }

            if info.weight == nil {
                if let match = Self.weightPattern.firstMatch(in: line, range: range),
                   let fullRange = Range(match.range, in: line) {
                    let raw = String(line[fullRange])
                        .trimmingCharacters(in: .whitespaces)
                    // Normalize: collapse internal spaces and lowercase unit
                    let parts = raw.split(separator: " ", maxSplits: 1)
                    if parts.count == 2 {
                        info.weight = "\(parts[0]) \(parts[1].lowercased())"
                    } else {
                        info.weight = raw
                    }
                }
            }

            if info.price != nil && info.weight != nil { break }
        }

        return info
    }
}
