//
//  BinRowView.swift
//  Inventory
//
//  Row representation of a storage container. The icon reflects the
//  container's `StorageKind`; the subtitle optionally shows its parent
//  container so nesting is visible at a glance.
//

import SwiftUI

struct BinRowView: View {
    let bin: Bin

    var body: some View {
        HStack {
            // Show location photo if available, else a kind-specific placeholder icon.
            if let photoData = bin.locationPhoto,
               let uiImage = UIImage(data: photoData) {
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
                        Image(systemName: bin.kind.iconName)
                            .foregroundColor(.secondary)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bin.name.isEmpty ? "Unnamed \(bin.kind.displayName)" : bin.name)
                    .font(.headline)
                    .lineLimit(1)

                HStack {
                    if !bin.identifier.isEmpty {
                        Text("ID: \(bin.identifier)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if !bin.location.isEmpty {
                        Text("• \(bin.location)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                if let parent = bin.parent {
                    HStack(spacing: 4) {
                        Image(systemName: parent.kind.iconName)
                            .font(.caption2)
                        Text("in \(parent.name)")
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }

                HStack {
                    Text("\(bin.itemCount) items")
                        .font(.caption)
                        .foregroundColor(.blue)

                    if bin.totalItems > bin.itemCount {
                        Text("(\(bin.totalItems) total)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if !bin.children.isEmpty {
                        Text("• \(bin.children.count) nested")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if !bin.notes.isEmpty {
                    Text(bin.notes)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                if !bin.tags.isEmpty {
                    TagFlowLayout(tags: Array(bin.tags.prefix(3)), compact: true)
                }
            }

            Spacer()

            VStack {
                if bin.locationPhoto != nil {
                    Image(systemName: "location.fill")
                        .foregroundColor(.blue)
                        .font(.caption)
                }

                Text(bin.timestamp, format: Date.FormatStyle(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
