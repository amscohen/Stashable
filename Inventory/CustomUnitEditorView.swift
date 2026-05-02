//
//  CustomUnitEditorView.swift
//  Inventory
//
//  Sheet form for creating or editing a `CustomUnit`. Drives validation
//  for both the identifier collision rules (must be unique across
//  custom units AND not collide with a built-in) and the required-field
//  constraints (display name, abbreviation, identifier).
//
//  Identifier is treated as immutable after first save — changing it
//  would orphan every `StashableMeasurement` that references it. The
//  field is disabled in edit mode to enforce that.
//

import SwiftUI
import SwiftData

struct CustomUnitEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    enum Mode: Identifiable {
        case new
        case edit(CustomUnit)

        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let u): return u.identifier
            }
        }
    }

    let mode: Mode

    @Query private var existingUnits: [CustomUnit]

    @State private var identifier: String = ""
    @State private var displayName: String = ""
    @State private var abbreviation: String = ""
    @State private var dimension: MeasurementDimension = .other

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .new:
            break
        case .edit(let unit):
            _identifier = State(initialValue: unit.identifier)
            _displayName = State(initialValue: unit.displayName)
            _abbreviation = State(initialValue: unit.abbreviation)
            _dimension = State(initialValue: unit.dimension)
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var trimmedIdentifier: String {
        identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var validationError: String? {
        let id = trimmedIdentifier
        if id.isEmpty { return "Identifier is required." }
        if id.contains(where: { $0.isWhitespace }) {
            return "Identifier can't contain spaces."
        }
        if UnitRegistry.isReservedIdentifier(id) {
            return "\"\(id)\" is a built-in unit. Pick a different identifier."
        }
        // On create, identifier must not collide with another custom unit.
        // On edit, the identifier is locked, so collisions can't occur.
        if !isEditing,
           existingUnits.contains(where: { $0.identifier == id }) {
            return "A custom unit with this identifier already exists."
        }
        if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Display name is required."
        }
        if abbreviation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Abbreviation is required."
        }
        return nil
    }

    var body: some View {
        Form {
            Section {
                TextField("Identifier (e.g. \"stick\")", text: $identifier)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .disabled(isEditing)
                    .foregroundColor(isEditing ? .secondary : .primary)
            } header: {
                Text("Identifier")
            } footer: {
                if isEditing {
                    Text("Identifier is locked after first save. Editing it would orphan every measurement using this unit.")
                } else {
                    Text("A short, lowercase, no-spaces tag stored with each measurement. Treat as permanent — you can rename the display name later, but not this.")
                }
            }

            Section("Display") {
                TextField("Display name (e.g. \"Stick\")", text: $displayName)
                TextField("Abbreviation (e.g. \"stk\")", text: $abbreviation)
            }

            Section("Dimension") {
                Picker("Dimension", selection: $dimension) {
                    ForEach(MeasurementDimension.allCases) { dim in
                        Text(dim.displayName).tag(dim)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let error = validationError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundColor(.red)
                        .font(.callout)
                }
            }
        }
        .navigationTitle(isEditing ? "Edit Unit" : "New Unit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Save") { save() }
                    .disabled(validationError != nil)
            }
        }
    }

    private func save() {
        let id = trimmedIdentifier
        let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let abbrev = abbreviation.trimmingCharacters(in: .whitespacesAndNewlines)

        switch mode {
        case .new:
            let unit = CustomUnit(
                identifier: id,
                displayName: display,
                abbreviation: abbrev,
                dimension: dimension
            )
            modelContext.insert(unit)
        case .edit(let unit):
            // Identifier is locked; only the cosmetic + dimension fields move.
            unit.displayName = display
            unit.abbreviation = abbrev
            unit.dimension = dimension
        }
        try? modelContext.save()
        dismiss()
    }
}

#Preview {
    NavigationStack {
        CustomUnitEditorView(mode: .new)
    }
    .modelContainer(for: [CustomUnit.self], inMemory: true)
}
