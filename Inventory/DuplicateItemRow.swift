//
//  DuplicateItemRow.swift
//  Inventory
//
//  Row in the "possible duplicate" picker surfaced by Quick Add when a
//  new item matches an existing SKU closely enough to ask the user
//  about it. Rendered as a tap-target card with the item's photo,
//  current on-hand quantity, barcode, and the reasons the duplicate
//  detector flagged it.
//

import SwiftUI

struct DuplicateItemRow: View {
    let match: DuplicateMatch
    let isSelected: Bool
    /// Invoked when the user confirms this is the same item. The parent
    /// is expected to perform the merge and dismiss the add flow.
    let onTap: () -> Void

    private var item: Item { match.item }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                if let firstPhoto = item.thumbnailPhoto,
                   let uiImage = UIImage(data: firstPhoto) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 60, height: 60)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundColor(.secondary)
                        }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.name)
                            .font(.headline)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer()
                        confidenceBadge
                    }

                    Text("Current quantity: \(item.totalQuantity)")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let barcode = item.barcode, !barcode.isEmpty {
                        Text("Barcode: \(barcode)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    if !match.reasons.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(match.reasons, id: \.self) { reason in
                                HStack(alignment: .top, spacing: 4) {
                                    Text("•")
                                    Text(reason)
                                }
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.blue)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.blue : Color.gray.opacity(0.3), lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var confidenceBadge: some View {
        Text(match.confidence.label)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(match.confidence.tint.opacity(0.2))
            .foregroundColor(match.confidence.tint)
            .clipShape(Capsule())
    }
}
