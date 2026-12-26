//
//  BarcodeGenerator.swift
//  Inventory
//
//  Created by Aaron Cohen on 4/2/26.
//

import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit

protocol BarcodeGenerating {
    func generateUniqueBarcode(prefix: String) -> String
    func generateUniqueBarcode() -> String
    func generateBarcodeImage(from string: String, format: BarcodeFormat) -> UIImage?
}

class BarcodeGenerator: BarcodeGenerating {
    static let shared = BarcodeGenerator()
    
    private init() {}
    
    // Generate a unique barcode string
    func generateUniqueBarcode() -> String {
        generateUniqueBarcode(prefix: "")
    }

    func generateUniqueBarcode(prefix: String = "") -> String {
        let timestamp = Date().timeIntervalSince1970
        let random = Int.random(in: 1000...9999)
        let barcodeString = "\(prefix)\(Int(timestamp))\(random)"
        return String(barcodeString.suffix(12)) // Keep to 12 digits for EAN-13 compatibility
    }
    
    // Generate barcode image from string
    func generateBarcodeImage(from string: String, format: BarcodeFormat = .qr) -> UIImage? {
        guard !string.isEmpty else {
            print("Cannot generate barcode from empty string")
            return nil
        }

        guard let data = string.data(using: String.Encoding.ascii) else {
            print("Could not convert string to ASCII data")
            return nil 
        }
        
        guard let filter = CIFilter(name: format.filterName) else {
            print("Could not create filter for format \(format.displayName)")
            return nil
        }
        
        filter.setValue(data, forKey: "inputMessage")
        
        // Set format-specific parameters
        switch format {
        case .qr:
            filter.setValue("M", forKey: "inputCorrectionLevel")
        case .aztec:
            filter.setValue(23, forKey: "inputLayers") // Default layer count
            filter.setValue(false, forKey: "inputCompactStyle")
        case .pdf417:
            filter.setValue(3, forKey: "inputMinWidth")
            filter.setValue(3, forKey: "inputMaxWidth")
            filter.setValue(3, forKey: "inputMinHeight")
            filter.setValue(90, forKey: "inputMaxHeight")
        case .code128:
            // Code128 doesn't need additional parameters
            break
        }
        
        guard let outputImage = filter.outputImage else { 
            print("Could not generate barcode image")
            return nil 
        }
        
        // Scale up the barcode for better quality with format-specific scaling
        let (scaleX, scaleY): (CGFloat, CGFloat) = switch format {
        case .qr, .aztec:
            (10.0, 10.0)
        case .pdf417:
            (4.0, 4.0)
        case .code128:
            (3.0, 100.0)
        }
        
        let transformedImage = outputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        
        let context = CIContext()
        guard let cgImage = context.createCGImage(transformedImage, from: transformedImage.extent) else {
            print("Could not create CGImage from CIImage")
            return nil
        }
        
        return UIImage(cgImage: cgImage)
    }
    
}

enum BarcodeFormat: String, CaseIterable {
    case code128 = "Code 128"
    case qr = "QR Code"
    case aztec = "Aztec Code"
    case pdf417 = "PDF417"
    
    var displayName: String {
        return self.rawValue
    }
    
    var filterName: String {
        switch self {
        case .code128:
            return "CICode128BarcodeGenerator"
        case .qr:
            return "CIQRCodeGenerator"
        case .aztec:
            return "CIAztecCodeGenerator"
        case .pdf417:
            return "CIPDF417BarcodeGenerator"
        }
    }
}

// MARK: - Label Generation Extension

extension BarcodeGenerator {
    /// Render a standard inventory label: title, date, a centered QR code,
    /// and the QR value as monospaced text at the bottom. This is the only
    /// label shape the app produces — the old multi-layout machinery
    /// (QR+1D side-by-side, barcode-only, etc.) was removed when we
    /// standardized on QR for every app-generated label.
    ///
    /// Returns nil only when the QR payload is empty or CoreImage fails to
    /// generate the QR image (e.g. payload exceeds QR capacity).
    func generateLabel(title: String, qr: String, date: Date = Date(), size: CGSize = CGSize(width: 400, height: 200)) -> UIImage? {
        guard !qr.isEmpty, let qrImage = generateBarcodeImage(from: qr, format: .qr) else {
            return nil
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        let subtitle = dateFormatter.string(from: date)

        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // Title
            let titleRect = CGRect(x: 10, y: 8, width: size.width - 20, height: 26)
            let titleStyle = NSMutableParagraphStyle(); titleStyle.alignment = .center
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 16),
                .paragraphStyle: titleStyle,
                .foregroundColor: UIColor.black
            ]
            title.draw(in: titleRect, withAttributes: titleAttrs)

            // Date subtitle
            let dateRect = CGRect(x: 10, y: titleRect.maxY + 2, width: size.width - 20, height: 18)
            let dateStyle = NSMutableParagraphStyle(); dateStyle.alignment = .center
            let dateAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12),
                .paragraphStyle: dateStyle,
                .foregroundColor: UIColor.darkGray
            ]
            subtitle.draw(in: dateRect, withAttributes: dateAttrs)

            // QR centered in the remaining content area, leaving room at the
            // bottom for the monospaced payload text.
            let contentTop = dateRect.maxY + 6
            let bottomReserved: CGFloat = 22
            let contentHeight = size.height - contentTop - bottomReserved
            let padding: CGFloat = 12
            let availableWidth = size.width - padding * 2
            let side = max(0, min(availableWidth, contentHeight))
            let qrRect = CGRect(
                x: (size.width - side) / 2,
                y: contentTop + (contentHeight - side) / 2,
                width: side,
                height: side
            )
            qrImage.draw(in: qrRect)

            // Payload text at the bottom — useful when a label is photographed
            // from an angle that blurs the QR but keeps the text legible.
            let textRect = CGRect(x: 10, y: size.height - 20, width: size.width - 20, height: 16)
            let textStyle = NSMutableParagraphStyle(); textStyle.alignment = .center
            let textAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .paragraphStyle: textStyle,
                .foregroundColor: UIColor.black
            ]
            qr.draw(in: textRect, withAttributes: textAttrs)
        }
    }
}

// MARK: - Barcode Association

enum BarcodeAssociationType {
    case item(Item)
    case bin(Bin)
    
    var displayName: String {
        switch self {
        case .item(let item):
            return item.name
        case .bin(let bin):
            return bin.name
        }
    }
    
    var typeDescription: String {
        switch self {
        case .item:
            return "Item"
        case .bin:
            return "Container"
        }
    }
}

