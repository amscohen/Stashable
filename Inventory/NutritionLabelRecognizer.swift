//
//  NutritionLabelRecognizer.swift
//  Inventory
//
//  End-to-end pipeline for reading a Nutrition Facts panel from a
//  photo. The recognizer tries progressively cheaper steps in order,
//  short-circuiting as soon as it has a usable `NutritionFacts`:
//
//    1. Locate the label rectangle in the frame (VNDetectRectangles).
//    2. Perspective-correct that rectangle (CIPerspectiveCorrection)
//       so OCR sees a square-on image.
//    3. Run OCR with nutrition-vocabulary bias (customWords) plus the
//       latest Vision revision.
//    4. Pair observations into visual rows by bounding box to produce
//       (label, value) pairs → `NutritionLabelParser.parse(fromRows:)`.
//    5. Fall back to flat line-sorted OCR →
//       `NutritionLabelParser.parse(from:)`.
//    6. If the rectangle-cropped path failed to yield any facts, retry
//       the whole OCR → parse chain on the original image.
//
//  All steps are best-effort; any failure drops through to the next.
//

import Foundation
import UIKit
import Vision
import CoreImage

enum NutritionLabelRecognizer {

    /// Words the OCR engine should prefer when ranking candidates for
    /// ambiguous glyphs. Only takes effect with
    /// `usesLanguageCorrection = true`.
    private static let nutritionVocabulary: [String] = [
        "Nutrition", "Facts",
        "Serving", "Size", "Servings", "Container",
        "Calories",
        "Total", "Fat", "Saturated", "Trans",
        "Cholesterol", "Sodium",
        "Carbohydrate", "Carbohydrates", "Carb",
        "Dietary", "Fiber",
        "Sugars", "Added",
        "Protein",
        "Includes"
    ]

    // MARK: - Entry point

    static func recognize(in image: UIImage) async -> NutritionFacts? {
        guard let cgImage = image.cgImage else { return nil }

        // Try OCR on the original image FIRST — rectangle detection
        // sometimes grabs the whole product outline instead of just the
        // label panel, which would destructively warp the label out of
        // shape. Only reach for the rectified copy as a fallback.
        if let facts = await extractFacts(from: cgImage) {
            return facts
        }

        if let rectified = await rectifiedLabel(from: cgImage),
           let facts = await extractFacts(from: rectified) {
            return facts
        }

        return nil
    }

    /// OCR + parse on a single prepared image. Tries spatial pairing
    /// first, then flat-line parsing.
    private static func extractFacts(from cgImage: CGImage) async -> NutritionFacts? {
        let observations = await recognizeText(on: cgImage)
        guard !observations.isEmpty else { return nil }

        let rows = pairRows(from: observations)
        if let facts = NutritionLabelParser.parse(fromRows: rows) {
            return facts
        }

        let flat = observations
            .sorted { $0.boundingBox.minY > $1.boundingBox.minY }
            .compactMap { $0.topCandidates(1).first?.string }
        return NutritionLabelParser.parse(from: flat)
    }

    // MARK: - Rectangle detection + perspective correction

    /// Attempts to find the label rectangle and return a perspective-
    /// corrected copy as a new `CGImage`. Nil if no suitable rectangle
    /// is found or the warp fails.
    private static func rectifiedLabel(from cgImage: CGImage) async -> CGImage? {
        let observation = await detectBestRectangle(in: cgImage)
        guard let observation else { return nil }

        let ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent

        // VNRectangleObservation reports corners in normalized coords
        // with origin at bottom-left.
        func point(_ normalized: CGPoint) -> CIVector {
            CIVector(x: normalized.x * extent.width,
                     y: normalized.y * extent.height)
        }

        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(point(observation.topLeft),     forKey: "inputTopLeft")
        filter.setValue(point(observation.topRight),    forKey: "inputTopRight")
        filter.setValue(point(observation.bottomLeft),  forKey: "inputBottomLeft")
        filter.setValue(point(observation.bottomRight), forKey: "inputBottomRight")

        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        return context.createCGImage(output, from: output.extent)
    }

    private static func detectBestRectangle(in cgImage: CGImage) async -> VNRectangleObservation? {
        await withCheckedContinuation { continuation in
            let request = VNDetectRectanglesRequest { request, _ in
                let rects = (request.results as? [VNRectangleObservation]) ?? []
                // Prefer the biggest rectangle by area. Real label rect-
                // angles dominate the frame when users compose the shot.
                let best = rects.max(by: { area(of: $0) < area(of: $1) })
                continuation.resume(returning: best)
            }
            // Nutrition labels are taller than wide but not extreme.
            // Permit a generous range so we also catch sideways crops.
            request.minimumAspectRatio = 0.2
            request.maximumAspectRatio = 1.0
            request.minimumSize = 0.1    // allow partial-frame labels
            request.minimumConfidence = 0.5
            request.maximumObservations = 8
            request.quadratureTolerance = 25

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
        }
    }

    private static func area(of rect: VNRectangleObservation) -> CGFloat {
        let w = hypot(rect.topRight.x - rect.topLeft.x, rect.topRight.y - rect.topLeft.y)
        let h = hypot(rect.bottomLeft.x - rect.topLeft.x, rect.bottomLeft.y - rect.topLeft.y)
        return w * h
    }

    // MARK: - OCR

    private static func recognizeText(on cgImage: CGImage) async -> [VNRecognizedTextObservation] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let obs = (request.results as? [VNRecognizedTextObservation]) ?? []
                continuation.resume(returning: obs)
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            // Keep language correction OFF — turning it on mangles
            // short numeric tokens like "5g" and "0mg" (dictionary
            // correction rewrites them to nearest English words).
            // customWords is still populated; it has a minor biasing
            // effect on recognition even when LC is off.
            request.usesLanguageCorrection = false
            request.customWords = nutritionVocabulary

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
        }
    }

    // MARK: - Spatial row pairing

    /// Groups observations into visual rows by Y-center, then splits
    /// each row into (leftmost text = label, rightmost text = value).
    /// If a row has only one observation, that text becomes the label
    /// and the value is empty — the parser knows how to recover.
    private static func pairRows(from observations: [VNRecognizedTextObservation])
        -> [NutritionLabelParser.SpatialRow] {

        guard !observations.isEmpty else { return [] }

        // Sort top-first (Vision's y=0 is at the bottom).
        let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }

        // Group into rows: two observations are in the same row when
        // their Y centers are within half the shorter box's height.
        var rows: [[VNRecognizedTextObservation]] = []
        for obs in sorted {
            if let last = rows.last, let anchor = last.first {
                let dy = abs(anchor.boundingBox.midY - obs.boundingBox.midY)
                let tol = min(anchor.boundingBox.height, obs.boundingBox.height) * 0.6
                if dy <= tol {
                    rows[rows.count - 1].append(obs)
                    continue
                }
            }
            rows.append([obs])
        }

        return rows.map { group -> NutritionLabelParser.SpatialRow in
            let leftToRight = group.sorted { $0.boundingBox.midX < $1.boundingBox.midX }
            let texts = leftToRight.compactMap { $0.topCandidates(1).first?.string }

            if texts.isEmpty {
                return NutritionLabelParser.SpatialRow(label: "", value: "")
            }
            if texts.count == 1 {
                return NutritionLabelParser.SpatialRow(label: texts[0], value: "")
            }

            // Split at the largest horizontal gap between neighbours.
            // The gap between a nutrient name and its value is almost
            // always the biggest jump on the row.
            var gapIndex = 1
            var gapSize: CGFloat = 0
            for i in 1..<leftToRight.count {
                let gap = leftToRight[i].boundingBox.minX - leftToRight[i - 1].boundingBox.maxX
                if gap > gapSize {
                    gapSize = gap
                    gapIndex = i
                }
            }
            let labelParts = texts.prefix(gapIndex).joined(separator: " ")
            let valueParts = texts.suffix(from: gapIndex).joined(separator: " ")
            return NutritionLabelParser.SpatialRow(label: labelParts, value: valueParts)
        }
    }
}
