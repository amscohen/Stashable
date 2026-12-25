//
//  ExistingItemPickerSheet.swift
//  Inventory
//
//  Searchable list of existing `Item`s, used by Quick Add's review
//  step when the user routes a scanned QR to "Add to Existing" — they
//  need to choose which SKU the new instance belongs to. Searches on
//  name, factory barcode, and QR code.
//

import SwiftUI
import SwiftData

struct ExistingItemPickerSheet: View {
    let items: [Item]
    @Binding var selected: Item?

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""

    private var filtered: [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || ($0.barcode?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || ($0.qrCode?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { item in
                Button {
                    selected = item
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        if let data = item.thumbnailPhoto, let img = UIImage(data: data) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.gray.opacity(0.2))
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Image(systemName: "shippingbox")
                                        .foregroundStyle(.secondary)
                                )
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.body)
                            if item.totalQuantity > 0 {
                                Text("\(item.totalQuantity) on hand")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if selected?.persistentModelID == item.persistentModelID {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .searchable(text: $query, prompt: "Item name, barcode, or QR")
            .navigationTitle("Pick Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
