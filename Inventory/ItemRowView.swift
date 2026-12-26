//
//  ItemRowView.swift
//  Inventory
//

import SwiftUI

struct ItemRowView: View {
    let item: Item

    /// True when the row represents a FoodItem. Drives the subtle green
    /// tint and leaf glyph that let users see at a glance which items the
    /// nutrition-label recognizer categorized as food.
    private var isFood: Bool {
        if #available(iOS 26.0, *) {
            return item is FoodItem
        }
        return false
    }

    var body: some View {
        HStack {
            // Show thumbnail photo
            if let firstPhotoData = item.thumbnailPhoto,
               let uiImage = UIImage(data: firstPhotoData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 50, height: 50)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundColor(.secondary)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if isFood {
                        Image(systemName: "leaf.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                            .accessibilityLabel("Food item")
                    }
                    Text(item.name.isEmpty ? "Unnamed Item" : item.name)
                        .font(.headline)
                        .lineLimit(1)
                }

                HStack {
                    Text("Qty: \(item.totalQuantity)")
                        .font(.caption)
                        .foregroundColor(item.totalQuantity == 0 ? .red : .secondary)

                    if item.totalQuantity == 0 {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                            .font(.caption2)
                    }

                    if item.isInBins {
                        Text("(\(item.binCount) containers)")
                            .font(.caption)
                            .foregroundColor(.blue)
                    }

                    if let barcode = item.barcode, !barcode.isEmpty {
                        Text("• \(barcode)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                if !item.notes.isEmpty {
                    Text(item.notes)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                // Display tags
                if !item.tags.isEmpty {
                    TagFlowLayout(tags: Array(item.tags.prefix(3)), compact: true)
                }
            }

            Spacer()

            VStack {
                if item.lastLocationPhoto != nil && !item.isInBins {
                    Image(systemName: "location.fill")
                        .foregroundColor(.blue)
                        .font(.caption)
                } else if item.isInBins {
                    Image(systemName: "archivebox.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                }

                Text(item.timestamp, format: Date.FormatStyle(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(
            isFood ? Color.green.opacity(0.08) : nil
        )
    }
}
