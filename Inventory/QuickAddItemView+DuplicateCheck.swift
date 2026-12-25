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

            if let top = potentialDuplicates.first {
                Text("This may already be in your inventory. Top match confidence: \(top.confidence.label).")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(potentialDuplicates) { match in
                        DuplicateItemRow(
                            match: match,
                            isSelected: selectedExistingItem?.id == match.item.id
                        ) {
                            selectedExistingItem = match.item
                            mergeWithExistingItem(match.item)
                        }
                    }
                }
                .padding()
            }

            VStack(spacing: 8) {
                Button("Add as New Item Anyway") {
                    saveAsNewItem()
                }
                .buttonStyle(.borderedProminent)

                Button("Cancel") {
                    currentStep = .review
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding()
    }
}
