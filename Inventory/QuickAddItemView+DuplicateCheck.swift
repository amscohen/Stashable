//
//  QuickAddItemView+DuplicateCheck.swift
//  Inventory
//
//  Fourth step — presented when `DuplicateDetector` finds potential
//  matches for the draft item. The user picks one to merge into (which
//  fires `mergeWithExistingItem` and dismisses), or taps "Add as New"
//  to override and save a brand-new record anyway.
//

import SwiftUI

extension QuickAddItemView {
    @ViewBuilder
    var duplicateCheckView: some View {
        VStack(spacing: 20) {
            Text("Possible Duplicate")
                .font(.title2)
                .fontWeight(.semibold)

            if let top = controller.potentialDuplicates.first {
                Text("This may already be in your inventory. Top match confidence: \(top.confidence.label).")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(controller.potentialDuplicates) { match in
                        DuplicateItemRow(
                            match: match,
                            isSelected: selectedExistingItem?.id == match.item.id
                        ) {
                            selectedExistingItem = match.item
                            controller.mergeWithExistingItem(
                                match.item,
                                modelContext: modelContext,
                                onFinish: { dismiss() }
                            )
                        }
                    }
                }
                .padding()
            }

            VStack(spacing: 8) {
                Button("Add as New Item Anyway") {
                    controller.saveAsNewItem(
                        modelContext: modelContext,
                        barcodeGenerator: barcodeGenerator,
                        onFinish: { dismiss() }
                    )
                }
                .buttonStyle(.borderedProminent)

                Button("Cancel") {
                    controller.currentStep = .review
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding()
    }
}
