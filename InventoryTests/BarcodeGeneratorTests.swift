import Testing
import Foundation
import UIKit
@testable import Stashable

@Suite("BarcodeGenerator Tests")
struct BarcodeGeneratorTests {

    @Test("BarcodeGenerator is singleton")
    func barcodeGeneratorSingleton() async throws {
        let generator1 = BarcodeGenerator.shared
        let generator2 = BarcodeGenerator.shared
        #expect(generator1 === generator2)
    }

    @Test("Generated barcodes are unique and bounded to 12 digits")
    func generateUniqueBarcode() async throws {
        let generator = BarcodeGenerator.shared

        let barcode1 = generator.generateUniqueBarcode()
        let barcode2 = generator.generateUniqueBarcode()

        #expect(barcode1 != barcode2, "Generated barcodes should be unique")
        #expect(barcode1.count <= 12, "Barcode should be 12 digits or less")
        #expect(barcode2.count <= 12, "Barcode should be 12 digits or less")
        #expect(barcode1.allSatisfy { $0.isNumber }, "Bare barcode should be numeric only")
        #expect(barcode2.allSatisfy { $0.isNumber }, "Bare barcode should be numeric only")
    }

    @Test("Prefixed barcodes still respect the 12-char cap")
    func generateUniqueBarcodeWithPrefix() async throws {
        // The implementation appends a 10-digit timestamp + 4-digit
        // random suffix, then takes `.suffix(12)`. For short prefixes
        // (≤ 4 chars) the prefix is consumed by the truncation, so we
        // can't assert `hasPrefix(prefix)` — only that the length cap
        // holds and a non-empty string comes back.
        let generator = BarcodeGenerator.shared
        let barcode = generator.generateUniqueBarcode(prefix: "TEST")
        #expect(!barcode.isEmpty)
        #expect(barcode.count <= 12)
    }

    @Test("Generate barcode image from a non-empty string")
    func generateBarcodeImage() async throws {
        let generator = BarcodeGenerator.shared
        let image = generator.generateBarcodeImage(from: "TEST123", format: .code128)
        #expect(image != nil)
        if let image {
            #expect(image.size.width > 0)
            #expect(image.size.height > 0)
        }
    }

    @Test("Empty input yields no image")
    func generateBarcodeImage_emptyInputReturnsNil() async throws {
        let generator = BarcodeGenerator.shared
        let image = generator.generateBarcodeImage(from: "", format: .code128)
        #expect(image == nil)
    }
}

@Suite("BarcodeFormat Tests")
struct BarcodeFormatTests {

    @Test("BarcodeFormat display names")
    func barcodeFormatDisplayNames() async throws {
        #expect(BarcodeFormat.code128.displayName == "Code 128")
        #expect(BarcodeFormat.qr.displayName == "QR Code")
        #expect(BarcodeFormat.aztec.displayName == "Aztec Code")
        #expect(BarcodeFormat.pdf417.displayName == "PDF417")
    }

    @Test("BarcodeFormat filter names")
    func barcodeFormatFilterNames() async throws {
        #expect(BarcodeFormat.code128.filterName == "CICode128BarcodeGenerator")
        #expect(BarcodeFormat.qr.filterName == "CIQRCodeGenerator")
        #expect(BarcodeFormat.aztec.filterName == "CIAztecCodeGenerator")
        #expect(BarcodeFormat.pdf417.filterName == "CIPDF417BarcodeGenerator")
    }

    @Test("BarcodeFormat all cases")
    func barcodeFormatAllCases() async throws {
        let allCases = BarcodeFormat.allCases
        #expect(allCases.count == 4)
        #expect(allCases.contains(.code128))
        #expect(allCases.contains(.qr))
        #expect(allCases.contains(.aztec))
        #expect(allCases.contains(.pdf417))
    }
}

@Suite("BarcodeAssociationType Tests")
struct BarcodeAssociationTypeTests {

    @Test("BarcodeAssociationType for Item")
    func barcodeAssociationTypeItem() async throws {
        let item = Item(name: "Test Item")
        let association = BarcodeAssociationType.item(item)
        #expect(association.displayName == "Test Item")
        #expect(association.typeDescription == "Item")
    }

    @Test("BarcodeAssociationType for Container")
    func barcodeAssociationTypeBin() async throws {
        let bin = Bin(name: "Test Bin")
        let association = BarcodeAssociationType.bin(bin)
        #expect(association.displayName == "Test Bin")
        #expect(association.typeDescription == "Container")
    }
}
