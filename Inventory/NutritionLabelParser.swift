//
//  NutritionLabelParser.swift
//  Inventory
//
//  Turns OCR output into a `NutritionFacts`. Two entry points:
//
//  - `parse(from:)` — flat line-sorted OCR strings. Used as fallback
//    when spatial layout info isn't available.
//  - `parse(fromRows:)` — (label, value) pairs that a spatial-aware
//    recognizer has already paired up by visual row. This is more
//    accurate because it avoids regex crossing unrelated lines.
//

import Foundation

struct NutritionLabelParser {

    /// One row of a nutrition label after spatial pairing: text on the
    /// left of the visual row (`label`) paired with text on the right
    /// (`value`). Either may be empty.
    struct SpatialRow {
        let label: String
        let value: String
    }

    // MARK: - Public entry points

    /// Flat-string fallback. Returns non-nil whenever `hasEnoughSignals`
    /// says a nutrition label is present — even if no individual values
    /// could be extracted — so the caller can still categorize the item
    /// as food.
    static func parse(from lines: [String]) -> NutritionFacts? {
        guard !lines.isEmpty else { return nil }
        let normalized = lines.map(normalize)
        guard hasEnoughSignals(normalized.joined(separator: "\n")) else { return nil }

        var facts = NutritionFacts()
        extractLineByLine(normalized, into: &facts)
        return facts
    }

    /// Spatial row-based parse. Preferred path when the recognizer can
    /// group text by visual rows.
    static func parse(fromRows rows: [SpatialRow]) -> NutritionFacts? {
        guard !rows.isEmpty else { return nil }
        let normalized = rows.map { SpatialRow(label: normalize($0.label), value: normalize($0.value)) }

        let labelBlob = normalized.map(\.label).joined(separator: "\n")
        guard hasEnoughSignals(labelBlob) else { return nil }

        var facts = NutritionFacts()
        extractRowByRow(normalized, into: &facts)

        // Safety net: run the line-by-line extractor over the raw text
        // of both columns, but only fill gaps we didn't resolve spatially.
        let flat = normalized.flatMap { [$0.label, $0.value] }
        extractLineByLine(flat, into: &facts, onlyFillMissing: true)

        return facts
    }

    // MARK: - Signal detection

    private static let signalKeywords = ["calorie", "total fat", "sodium", "protein", "carbohydrate"]

    /// Accepts a page of OCR text as "a nutrition label is present" if EITHER:
    ///   - The panel header "Nutrition" is visible — it's the largest/boldest
    ///     text on the panel, so when OCR gets anything at all it usually
    ///     gets this. A plain ingredients list elsewhere on a package won't
    ///     contain the word "Nutrition".
    ///   - ≥ 2 nutrient keywords appear (fallback when garbled OCR drops the
    ///     header but still reads the rows).
    private static func hasEnoughSignals(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("nutrition") { return true }
        return signalKeywords.filter { lower.contains($0) }.count >= 2
    }

    /// Public wrapper used by UI layers (e.g. Smart Analysis) to ask "is
    /// this photo a nutrition label?" before deciding whether to surface
    /// panel vocabulary as item-name suggestions.
    static func looksLikeNutritionLabel(in lines: [String]) -> Bool {
        guard !lines.isEmpty else { return false }
        return hasEnoughSignals(lines.joined(separator: "\n"))
    }

    /// Vocabulary that appears on a Nutrition Facts panel but is
    /// almost never the *name* of the product itself. UIs suppress
    /// these from suggestion chips when a nutrition label is detected
    /// so we don't propose "Calories" or "Sodium" as an item name.
    ///
    /// Multi-word terms check as substrings; single-word terms require
    /// a whole-word match so "Protein Bar" still surfaces as a name.
    private static let panelTerms: [String] = [
        "nutrition facts", "nutrition", "facts",
        "serving size", "servings per container", "serving", "servings",
        "amount per serving", "amount per",
        "calories", "calorie", "calories from fat",
        "total fat", "saturated fat", "trans fat",
        "cholesterol",
        "sodium",
        "total carbohydrate", "total carbohydrates", "carbohydrate", "carbohydrates",
        "dietary fiber", "fiber",
        "total sugars", "added sugars", "sugars",
        "protein",
        "vitamin d", "vitamin a", "vitamin c", "vitamin e", "vitamin k", "vitamin",
        "calcium", "iron", "potassium", "magnesium", "zinc",
        "daily value", "percent daily value", "% daily value", "dv",
        "includes"
    ]

    /// True if `text` is (or contains) a nutrition-panel term. The
    /// matching is whole-phrase case-insensitive; we deliberately avoid
    /// looser partial matches so product names that merely contain one
    /// of these words (e.g. "Whole Milk", "Protein Bar") aren't
    /// suppressed.
    static func isNutritionPanelTerm(_ text: String) -> Bool {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return false }

        if panelTerms.contains(normalized) { return true }

        // Handle cases like "Total Fat 0g" where the OCR returned the
        // label and value as one string — still a panel term. For
        // single-word panel terms we only match when the rest of the
        // string looks like a measurement, so product names like
        // "Protein Bar" or "Vitamin Water" aren't incorrectly flagged.
        for term in panelTerms {
            if term.contains(" ") {
                if normalized.hasPrefix(term + " ") || normalized.hasSuffix(" " + term) {
                    return true
                }
            } else {
                let escaped = NSRegularExpression.escapedPattern(for: term)
                if normalized.range(of: "^\(escaped)\\s+\\d", options: .regularExpression) != nil
                    || normalized.range(of: "\\s\(escaped)$", options: .regularExpression) != nil {
                    return true
                }
            }
        }

        // Pure number-with-unit tokens ("12g", "140mg", "2 %") come off
        // the right column of the panel; never useful as item names.
        if normalized.range(of: #"^\d+(?:\.\d+)?\s*(?:g|mg|mcg|kcal|%)$"#,
                            options: .regularExpression) != nil {
            return true
        }

        return false
    }

    // MARK: - OCR normalization

    /// OCR on nutrition labels makes predictable mistakes. This folds
    /// them into a canonical form before pattern matching.
    nonisolated private static func normalize(_ text: String) -> String {
        var s = text
        // Capital-O read as zero, when adjacent to a unit.
        //   "Total Fat Og" → "Total Fat 0g", "Omg" → "0mg"
        s = s.replacingOccurrences(of: #"(?i)\bO(?=\s*(?:g|mg|mcg|kcal|%))"#,
                                   with: "0", options: .regularExpression)
        // Lowercase-l / uppercase-I used as "1" in "lg", "Ig".
        s = s.replacingOccurrences(of: #"(?i)\b[lI](?=\s*(?:g|mg|mcg|kcal))"#,
                                   with: "1", options: .regularExpression)
        // "mq" → "mg" (OCR occasionally mis-reads "g" as "q").
        s = s.replacingOccurrences(of: #"(?i)(\d\s*)mq\b"#,
                                   with: "$1mg", options: .regularExpression)
        // European decimal comma in nutrient values: "2,5 g" → "2.5 g".
        // Only when bracketed by digits and a unit to avoid touching
        // thousands separators or unrelated punctuation.
        s = s.replacingOccurrences(of: #"(\d),(\d+)(?=\s*(?:g|mg|mcg|%|kcal))"#,
                                   with: "$1.$2", options: [.regularExpression, .caseInsensitive])
        return s
    }

    // MARK: - Compiled patterns

    /// `[^\d\n]*` between the label and the number is key: we allow any
    /// non-digit text (including DV% annotations on the left column of
    /// some labels) but NOT a newline, so we never bleed into an
    /// unrelated row.
    private enum P {
        // Negative lookahead keeps "Calories from Fat 90" from being
        // mistaken for the main calories row. The line-by-line fallback
        // also filters "from fat" but only fires when the primary regex
        // missed, so the exclusion has to live here too.
        static let calories    = compile(#"\bcalories\b(?!\s+from\s+fat)[^\d\n]*(\d+)"#)
        static let totalFat    = compile(#"total\s+fat[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let saturated   = compile(#"sat(?:urated|\.)\s+fat[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let trans       = compile(#"trans\s+fat[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let cholesterol = compile(#"\bcholesterol\b[^\d\n]*(\d+(?:\.\d+)?)\s*mg"#)
        static let sodium      = compile(#"\bsodium\b[^\d\n]*(\d+(?:\.\d+)?)\s*mg"#)
        static let totalCarb   = compile(#"total\s+carb(?:ohydrates?|\.)?[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let fiber       = compile(#"(?:dietary\s+)?fiber[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let totalSugar  = compile(#"total\s+sugars?[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let addedSugar1 = compile(#"(?:includes\s+)?(\d+(?:\.\d+)?)\s*g\s+added\s+sugars?"#)
        static let addedSugar2 = compile(#"added\s+sugars?[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let protein     = compile(#"\bprotein\b[^\d\n]*(\d+(?:\.\d+)?)\s*g"#)
        static let servingSize = compile(#"serving\s+size[:\s]+(.{3,40}?)(?=\s*\n|\s*\d{3}|$)"#)
        static let servingsPer = compile(#"([0-9]+(?:[./][0-9]+)?)\s+servings?\s+per\s+container"#)

        /// Generic extractors used on spatial row values.
        static let numberOnly  = compile(#"(\d+(?:\.\d+)?)"#, caseSensitive: true)
        static let grams       = compile(#"(\d+(?:\.\d+)?)\s*g\b"#)
        static let mg          = compile(#"(\d+(?:\.\d+)?)\s*mg\b"#)

        private static func compile(_ pattern: String, caseSensitive: Bool = false) -> NSRegularExpression {
            // swiftlint:disable:next force_try
            try! NSRegularExpression(pattern: pattern,
                                     options: caseSensitive ? [] : [.caseInsensitive])
        }
    }

    // MARK: - Line-by-line extraction

    private static func extractLineByLine(_ lines: [String],
                                          into facts: inout NutritionFacts,
                                          onlyFillMissing: Bool = false) {
        // Joining with newlines preserves line separation for
        // `[^\d\n]*` while letting a label on one line find its value
        // on the same line.
        let joined = lines.joined(separator: "\n")

        func assign<T>(_ keyPath: WritableKeyPath<NutritionFacts, T?>, _ value: T?) {
            guard let value else { return }
            if onlyFillMissing && facts[keyPath: keyPath] != nil { return }
            facts[keyPath: keyPath] = value
        }

        assign(\.calories,               int(P.calories, in: joined))
        assign(\.totalFatGrams,          double(P.totalFat, in: joined))
        assign(\.saturatedFatGrams,      double(P.saturated, in: joined))
        assign(\.transFatGrams,          double(P.trans, in: joined))
        assign(\.cholesterolMg,          double(P.cholesterol, in: joined))
        assign(\.sodiumMg,               double(P.sodium, in: joined))
        assign(\.totalCarbohydrateGrams, double(P.totalCarb, in: joined))
        assign(\.dietaryFiberGrams,      double(P.fiber, in: joined))
        assign(\.totalSugarsGrams,       double(P.totalSugar, in: joined))
        assign(\.addedSugarsGrams,       double(P.addedSugar1, in: joined) ?? double(P.addedSugar2, in: joined))
        assign(\.proteinGrams,           double(P.protein, in: joined))
        assign(\.servingSize,            string(P.servingSize, in: joined)?.trimmingCharacters(in: .whitespacesAndNewlines))
        assign(\.servingsPerContainer,   string(P.servingsPer, in: joined))

        // Label-on-one-line / value-on-next-line fallback for rows that
        // the single-pattern regexes couldn't stitch. This always runs
        // as fill-missing-only so we never overwrite a value the
        // pattern pass already captured.
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        for (i, line) in trimmed.enumerated() {
            let lower = line.lowercased()
            let next  = (i + 1 < trimmed.count) ? trimmed[i + 1] : ""

            if facts.calories == nil &&
               lower.range(of: #"\bcalories\b"#, options: .regularExpression) != nil &&
               !lower.contains("from fat") {
                if let n = int(P.numberOnly, in: line) ?? int(P.numberOnly, in: next) {
                    facts.calories = n
                }
            }
            if facts.totalFatGrams == nil && lower.contains("total fat") {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.totalFatGrams = n
                }
            }
            if facts.saturatedFatGrams == nil &&
               (lower.contains("saturated fat") || lower.contains("sat. fat")) {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.saturatedFatGrams = n
                }
            }
            if facts.transFatGrams == nil && lower.contains("trans fat") {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.transFatGrams = n
                }
            }
            if facts.cholesterolMg == nil && lower.contains("cholesterol") {
                if let n = double(P.mg, in: line) ?? double(P.mg, in: next) ?? double(P.numberOnly, in: next) {
                    facts.cholesterolMg = n
                }
            }
            if facts.sodiumMg == nil && lower.contains("sodium") {
                if let n = double(P.mg, in: line) ?? double(P.mg, in: next) ?? double(P.numberOnly, in: next) {
                    facts.sodiumMg = n
                }
            }
            if facts.totalCarbohydrateGrams == nil &&
               (lower.contains("total carb") || lower.contains("total carbohydrate")) {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.totalCarbohydrateGrams = n
                }
            }
            if facts.dietaryFiberGrams == nil && lower.contains("fiber") {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.dietaryFiberGrams = n
                }
            }
            if facts.totalSugarsGrams == nil && lower.contains("total sugar") {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.totalSugarsGrams = n
                }
            }
            if facts.addedSugarsGrams == nil && lower.contains("added sugar") {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.addedSugarsGrams = n
                }
            }
            if facts.proteinGrams == nil &&
               lower.range(of: #"\bprotein\b"#, options: .regularExpression) != nil {
                if let n = double(P.grams, in: line) ?? double(P.grams, in: next) ?? double(P.numberOnly, in: next) {
                    facts.proteinGrams = n
                }
            }
        }
    }

    // MARK: - Row-by-row extraction (spatial path)

    private static func extractRowByRow(_ rows: [SpatialRow],
                                        into facts: inout NutritionFacts) {
        for row in rows {
            let lower = row.label.lowercased()
            let value = row.value

            // Serving metadata sometimes places value in the label column too.
            let combined = row.label + " " + row.value

            if facts.calories == nil,
               lower.range(of: #"\bcalories\b"#, options: .regularExpression) != nil,
               !lower.contains("from fat") {
                facts.calories = int(P.numberOnly, in: value) ?? int(P.numberOnly, in: row.label)
            }
            if facts.totalFatGrams == nil, lower.contains("total fat") {
                facts.totalFatGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.saturatedFatGrams == nil,
               lower.contains("saturated fat") || lower.contains("sat. fat") || lower.contains("sat fat") {
                facts.saturatedFatGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.transFatGrams == nil, lower.contains("trans fat") {
                facts.transFatGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.cholesterolMg == nil, lower.contains("cholesterol") {
                facts.cholesterolMg = mg(in: value) ?? mg(in: combined)
            }
            if facts.sodiumMg == nil, lower.contains("sodium") {
                facts.sodiumMg = mg(in: value) ?? mg(in: combined)
            }
            if facts.totalCarbohydrateGrams == nil,
               lower.contains("total carb") || lower.contains("total carbohydrate") {
                facts.totalCarbohydrateGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.dietaryFiberGrams == nil, lower.contains("fiber") {
                facts.dietaryFiberGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.totalSugarsGrams == nil, lower.contains("total sugar") {
                facts.totalSugarsGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.addedSugarsGrams == nil, lower.contains("added sugar") {
                facts.addedSugarsGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.proteinGrams == nil,
               lower.range(of: #"\bprotein\b"#, options: .regularExpression) != nil {
                facts.proteinGrams = grams(in: value) ?? grams(in: combined)
            }
            if facts.servingSize == nil, lower.contains("serving size") {
                let candidate = value.isEmpty
                    ? row.label.replacingOccurrences(of: #"(?i)serving\s+size[:\s]*"#, with: "", options: .regularExpression)
                    : value
                let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { facts.servingSize = trimmed }
            }
            if facts.servingsPerContainer == nil, lower.contains("servings per") {
                facts.servingsPerContainer = string(P.numberOnly, in: value)
                    ?? string(P.numberOnly, in: row.label)
            }
        }
    }

    /// `grams(in:)` prefers a number that is explicitly followed by `g`
    /// but will accept a bare number when the label context already
    /// tells us the unit.
    private static func grams(in text: String) -> Double? {
        double(P.grams, in: text) ?? double(P.numberOnly, in: text)
    }

    private static func mg(in text: String) -> Double? {
        double(P.mg, in: text) ?? double(P.numberOnly, in: text)
    }

    // MARK: - Regex helpers

    private static func string(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > group else { return nil }
        let r = match.range(at: group)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r).trimmingCharacters(in: .whitespaces)
    }

    private static func double(_ regex: NSRegularExpression, in text: String) -> Double? {
        string(regex, in: text).flatMap(Double.init)
    }

    private static func int(_ regex: NSRegularExpression, in text: String) -> Int? {
        string(regex, in: text).flatMap(Int.init)
    }
}
