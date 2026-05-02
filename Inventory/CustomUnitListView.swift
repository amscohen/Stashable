//
//  CustomUnitListView.swift
//  Inventory
//
//  Settings-tab CRUD for user-defined measurement units. Pairs with
//  `CustomUnitEditorView` (the add/edit sheet) and `UnitRegistry`
//  (the built-in vs. custom resolver). The unit picker on
//  `ItemInstanceDetailView` reads from the same registry, so units
//  added here become available app-wide on the next view appearance.
//

import SwiftUI
import SwiftData

struct CustomUnitListView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \CustomUnit.displayName) private var units: [CustomUnit]

    @State private var presenting: CustomUnitEditorView.Mode?

    var body: some View {
        Group {
            if units.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .navigationTitle("Custom Units")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    presenting = .new
                } label: {
                    Label("Add Unit", systemImage: "plus")
                }
            }
        }
        .sheet(item: $presenting) { mode in
            NavigationStack {
                CustomUnitEditorView(mode: mode)
            }
        }
    }

    // MARK: - Subviews

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "ruler")
                .font(.system(size: 60))
                .foregroundColor(.secondary)
            Text("No custom units yet")
                .font(.headline)
            Text("Add a unit you use often that isn't in the built-in list — like \"stick\", \"can\", or \"ream\".")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Button {
                presenting = .new
            } label: {
                Label("Add Custom Unit", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            ForEach(MeasurementDimension.allCases) { dim in
                let group = units.filter { $0.dimension == dim }
                if !group.isEmpty {
                    Section(dim.displayName) {
                        ForEach(group) { unit in
                            Button {
                                presenting = .edit(unit)
                            } label: {
                                row(for: unit)
                            }
                            .foregroundColor(.primary)
                        }
                        .onDelete { offsets in
                            delete(offsets: offsets, in: group)
                        }
                    }
                }
            }
        }
    }

    private func row(for unit: CustomUnit) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.displayName)
                    .font(.body)
                Text(unit.identifier)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text(unit.abbreviation)
                .font(.callout)
                .foregroundColor(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func delete(offsets: IndexSet, in group: [CustomUnit]) {
        for offset in offsets {
            modelContext.delete(group[offset])
        }
        try? modelContext.save()
    }
}

#Preview {
    NavigationStack {
        CustomUnitListView()
    }
    .modelContainer(for: [CustomUnit.self], inMemory: true)
}
