//
//  ItemInstanceListView.swift
//  Inventory
//
//  Drill-down list of `ItemInstance` rows, used from `ItemDetailView`
//  (per-bin and unallocated groups) and `BinDetailView` (per-item
//  groups). Each row tappable to push `ItemInstanceDetailView`, giving
//  the user a path from a group's count summary into any specific
//  physical unit.
//

import SwiftUI
import SwiftData

struct ItemInstanceListView: View {
    let title: String
    let instances: [ItemInstance]

    var body: some View {
        List {
            if instances.isEmpty {
                Text("No instances here yet.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(sortedInstances) { instance in
                    NavigationLink {
                        ItemInstanceDetailView(instance: instance)
                    } label: {
                        InstanceRow(instance: instance)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Stable order: labeled instances first (sorted by QR), then
    /// unlabeled by `dateAdded`. Predictable order matters when the
    /// user is scanning down the list to find a specific unit.
    private var sortedInstances: [ItemInstance] {
        let labeled = instances.filter { $0.qrCode != nil }
            .sorted { ($0.qrCode ?? "") < ($1.qrCode ?? "") }
        let unlabeled = instances.filter { $0.qrCode == nil }
            .sorted { $0.dateAdded < $1.dateAdded }
        return labeled + unlabeled
    }
}

// MARK: - Row

private struct InstanceRow: View {
    let instance: ItemInstance

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let qr = instance.qrCode {
                    Text(qr)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Unlabeled")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .italic()
                }
                Spacer()
                Text(instance.dateAdded, format: .dateTime.year().month().day())
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            // Per-instance attributes when present — keeps the row
            // informative without committing the user to opening detail.
            HStack(spacing: 12) {
                if let price = instance.effectivePrice {
                    Label {
                        Text(price, format: .currency(code: Locale.current.currency?.identifier ?? "USD"))
                    } icon: {
                        Image(systemName: "tag")
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                if let measurement = instance.effectiveMeasurement {
                    Label {
                        Text("\(formatted(measurement.value)) \(measurement.unitIdentifier)")
                    } icon: {
                        Image(systemName: "ruler")
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func formatted(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
