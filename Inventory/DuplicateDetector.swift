//
//  DuplicateDetector.swift
//  Inventory
//
//  Scores how likely a not-yet-persisted item draft duplicates an
//  existing inventory item. Runs before `modelContext.insert` so the
//  user can be prompted with a confidence level before a duplicate is
//  created.
//

import Foundation
import SwiftData
import SwiftUI

// MARK: - Candidate

/// A snapshot of the fields of a draft item, pulled out of SwiftUI
/// state so we can compare before persisting. All fields are optional
/// because an add flow may not have every piece of data yet.
struct DuplicateCandidate {
    var name: String = ""
    var barcode: String? = nil
    var qrCode: String? = nil
    var notes: String = ""
    var price: Double? = nil
    var weight: String? = nil
    var tagIDs: Set<PersistentIdentifier> = []
}

// MARK: - Confidence

enum DuplicateConfidence: Comparable {
    case low
    case medium
    case high
    case veryHigh

    var label: String {
        switch self {
        case .veryHigh: return "Very High"
        case .high:     return "High"
        case .medium:   return "Medium"
        case .low:      return "Low"
        }
    }

    var tint: Color {
        switch self {
        case .veryHigh: return .red
        case .high:     return .orange
        case .medium:   return .yellow
        case .low:      return .secondary
        }
    }
}

// MARK: - Match

struct DuplicateMatch: Identifiable {
    let id: PersistentIdentifier
    let item: Item
    let score: Double
    let confidence: DuplicateConfidence
    /// Human-readable bullet points explaining why this existing item
    /// was flagged — shown inline in the confirmation UI so the user
    /// can judge the match themselves.
    let reasons: [String]
}

// MARK: - Detector

enum DuplicateDetector {
    /// Minimum score required to surface a match. Below this, the
    /// signal is too weak to interrupt the save flow.
    static let reportingThreshold: Double = 0.45

    /// Returns candidate duplicates from `items`, sorted by descending
    /// score. Empty when no match clears `reportingThreshold`.
    static func findDuplicates(of candidate: DuplicateCandidate,
                               in items: [Item]) -> [DuplicateMatch] {
        items.compactMap { existing in
            let (score, reasons) = scoreMatch(candidate, against: existing)
            guard score >= reportingThreshold else { return nil }
            return DuplicateMatch(
                id: existing.persistentModelID,
                item: existing,
                score: score,
                confidence: confidenceForScore(score),
                reasons: reasons
            )
        }
        .sorted { $0.score > $1.score }
    }

    // MARK: Scoring

    /// Returns a score in [0, 1] and an ordered list of reasons.
    /// Scoring uses `max` over decisive signals (barcode/QR/name) so a
    /// single strong signal dominates, then adds small boosts for
    /// corroborating fields. We deliberately don't sum weak signals —
    /// two coincidentally-shared tags shouldn't create a "duplicate".
    private static func scoreMatch(_ c: DuplicateCandidate,
                                   against other: Item) -> (Double, [String]) {
        var reasons: [String] = []
        var score: Double = 0
        var nameMatched = false

        // --- Decisive signals ---

        if let b = c.barcode, !b.isEmpty, let ob = other.barcode, ob == b {
            score = max(score, 0.98)
            reasons.append("Same barcode")
        }

        if let q = c.qrCode, !q.isEmpty, let oq = other.qrCode, oq == q {
            score = max(score, 0.96)
            reasons.append("Same QR code")
        }

        // Cross-field: scanned code was recorded as QR on the existing
        // item (or vice versa). Still a near-certain match.
        if let b = c.barcode, !b.isEmpty, let oq = other.qrCode, oq == b {
            score = max(score, 0.90)
            reasons.append("Barcode matches existing QR code")
        }
        if let q = c.qrCode, !q.isEmpty, let ob = other.barcode, ob == q {
            score = max(score, 0.90)
            reasons.append("QR code matches existing barcode")
        }

        // --- Name similarity ---

        let cName = c.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let oName = other.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cName.isEmpty && !oName.isEmpty {
            if cName == oName {
                score = max(score, 0.85)
                reasons.append("Identical name")
                nameMatched = true
            } else if oName.contains(cName) || cName.contains(oName) {
                score = max(score, 0.65)
                reasons.append("Similar name (\"\(other.name)\")")
                nameMatched = true
            } else if abs(oName.count - cName.count) <= 2,
                      cName.levenshteinDistance(to: oName) <= 2 {
                score = max(score, 0.55)
                reasons.append("Name differs by 1–2 characters (\"\(other.name)\")")
                nameMatched = true
            }
        }

        // --- Supporting signals ---
        // Only boost when a name signal already fired. Otherwise "same
        // price + same weight" on unrelated items would trip the gate.
        if nameMatched {
            if let p = c.price, let op = other.price, abs(p - op) < 0.01 {
                score = min(1.0, score + 0.05)
                reasons.append("Same price")
            }

            if let cw = c.weight?.trimmingCharacters(in: .whitespaces),
               !cw.isEmpty,
               let ow = other.weight?.trimmingCharacters(in: .whitespaces),
               !ow.isEmpty,
               cw.caseInsensitiveCompare(ow) == .orderedSame {
                score = min(1.0, score + 0.05)
                reasons.append("Same weight")
            }

            if !c.tagIDs.isEmpty {
                let otherTagIDs = Set(other.tags.map { $0.persistentModelID })
                let overlap = c.tagIDs.intersection(otherTagIDs).count
                if overlap > 0 {
                    score = min(1.0, score + 0.03 * Double(min(overlap, 3)))
                    reasons.append("\(overlap) shared tag\(overlap == 1 ? "" : "s")")
                }
            }
        }

        return (score, reasons)
    }

    private static func confidenceForScore(_ score: Double) -> DuplicateConfidence {
        switch score {
        case 0.9...:      return .veryHigh
        case 0.75..<0.9:  return .high
        case 0.55..<0.75: return .medium
        default:          return .low
        }
    }
}
