//
//  QualityFeedbackView.swift
//  Inventory
//
//  Inline card shown during the Quick Add analysis step summarizing
//  how good the captured photo looked to the Vision quality heuristic,
//  with up to two actionable suggestions (lighting, framing, focus).
//

import SwiftUI

struct QualityFeedbackView: View {
    let result: ImageQualityResult

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: result.score > 0.7 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(result.score > 0.7 ? .green : .orange)

                Text("Image Quality: \(qualityText)")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }

            if !result.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(result.suggestions.prefix(2), id: \.self) { suggestion in
                        HStack(alignment: .top) {
                            Text("•")
                                .foregroundColor(.secondary)
                            Text(suggestion)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.systemGray6))
        )
    }

    private var qualityText: String {
        switch result.score {
        case 0.8...1.0: return "Excellent"
        case 0.6..<0.8: return "Good"
        case 0.4..<0.6: return "Fair"
        default:        return "Poor"
        }
    }
}
