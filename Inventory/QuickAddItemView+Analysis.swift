//
//  QuickAddItemView+Analysis.swift
//  Inventory
//
//  Second step: shows the captured image and a progress indicator
//  while `analyzeImageWithQuality` runs OCR, barcode detection,
//  nutrition parsing, and object recognition in parallel. Advances
//  to `.review` from +Methods when all four passes complete.
//

import SwiftUI

extension QuickAddItemView {
    @ViewBuilder
    var analysisView: some View {
        VStack(spacing: 20) {
            if let image = capturedImage {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            VStack(spacing: 12) {
                ProgressView()
                    .scaleEffect(1.2)

                Text("Analyzing Image...")
                    .font(.headline)

                Text("Detecting objects, text, and barcodes")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            if let qualityResult = imageQualityResult {
                QualityFeedbackView(result: qualityResult)
            }

            Spacer()
        }
        .padding()
        .onAppear {
            if let image = capturedImage {
                Task {
                    await analyzeImageWithQuality(image)
                }
            }
        }
    }
}
