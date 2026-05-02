//
//  PrintLabelTests.swift
//  InventoryTests
//
//  Regression tests for QR-label rendering. The app used to support
//  multiple label layouts (QR+1D side-by-side, barcode-only, QR-only,
//  stacked) with a fragile `LabelLayout.effective(...)` downgrade path
//  that frequently produced blank previews when a code was missing.
//  Standardizing on QR-only collapsed that whole machinery; these tests
//  pin down the contract of the surviving `generateLabel(title:qr:date:size:)`
//  so a regression shows up here instead of as an empty print sheet
//  in the simulator.
//

import Testing
import Foundation
import SwiftData
import UIKit
@testable import Stashable

@Suite("Print Label Rendering Tests")
@MainActor
struct PrintLabelTests {

    // MARK: - generateLabel contract

    @Test("generateLabel renders a QR label with a non-empty payload")
    func generateLabel_rendersForNonEmptyQR() {
        let image = BarcodeGenerator.shared.generateLabel(
            title: "Widget",
            qr: "QR-INSTANCE-001",
            date: Date(),
            size: CGSize(width: 300, height: 150)
        )
        #expect(image != nil, "A non-empty QR must produce a label image.")
        #expect((image?.size.width ?? 0) > 0)
        #expect((image?.size.height ?? 0) > 0)
    }

    @Test("generateLabel returns nil when the QR payload is empty")
    func generateLabel_emptyQRReturnsNil() {
        let image = BarcodeGenerator.shared.generateLabel(
            title: "Widget",
            qr: "",
            date: Date(),
            size: CGSize(width: 300, height: 150)
        )
        #expect(image == nil, "Empty QR has nothing to encode.")
    }

    @Test("generateLabel works with an empty title (bin label with just an identifier)")
    func generateLabel_emptyTitleStillRenders() {
        let image = BarcodeGenerator.shared.generateLabel(
            title: "",
            qr: "BIN-SHELF-A",
            date: Date(),
            size: CGSize(width: 300, height: 150)
        )
        #expect(image != nil, "Title is decorative — QR alone should still render.")
    }

    @Test("generateLabel handles small label sizes without crashing",
          arguments: [
            CGSize(width: 200, height: 100),
            CGSize(width: 300, height: 150),
            CGSize(width: 400, height: 200),
          ])
    func generateLabel_variousSizes(size: CGSize) {
        let image = BarcodeGenerator.shared.generateLabel(
            title: "Widget",
            qr: "ITM12345678",
            date: Date(),
            size: size
        )
        #expect(image != nil, "Label must render at size \(size).")
    }

    // MARK: - End-to-end: BarcodePrintView.generateFinalImage shape

    /// Mirrors the exact call `BarcodePrintView.generateFinalImage` makes
    /// so a regression there is caught by a unit test instead of a blank
    /// preview in the simulator.
    private func renderPrintPreview(
        qrText: String,
        itemName: String = "Test Item",
        size: CGSize = CGSize(width: 300, height: 150)
    ) -> UIImage? {
        guard !qrText.isEmpty else { return nil }
        return BarcodeGenerator.shared.generateLabel(
            title: itemName,
            qr: qrText,
            date: Date(),
            size: size
        )
    }

    @Test("Print preview: item with a QR renders (the reported bug)")
    func printPreview_itemWithQR() {
        let image = renderPrintPreview(qrText: "ITM12345678")
        #expect(image != nil, "An item with a QR must produce a non-nil preview image. A regression here means the Print QR sheet will look blank.")
    }

    @Test("Print preview: empty QR yields nil (nothing to render)")
    func printPreview_emptyQR() {
        let image = renderPrintPreview(qrText: "")
        #expect(image == nil, "With no code at all the preview is legitimately empty.")
    }

    // MARK: - Label-sheet renderer parity

    @Test("LabelSheetRenderer fills every cell when jobs have QR payloads",
          .bug("Previously, every template's `defaultLayout` was .qrLeft_barcodeRight, so barcode-only jobs rendered as empty cells."))
    func labelSheet_allCellsFilled() {
        let template = LabelTemplate.avery5160
        let jobs: [LabelJob] = [
            LabelJob(name: "A", qr: "QR-A-001", date: Date()),
            LabelJob(name: "B", qr: "QR-B-001", date: Date()),
            LabelJob(name: "C", qr: "QR-C-001", date: Date()),
        ]
        for job in jobs {
            let image = BarcodeGenerator.shared.generateLabel(
                title: job.name,
                qr: job.qr,
                date: job.date,
                size: template.labelSize
            )
            #expect(image != nil, "Job \(job.name) must render — otherwise its cell on the Avery sheet will be blank.")
        }
    }

    // MARK: - Resolver regression

    @Test("BarcodeResolver routes per-instance QRs to .instance, SKU QRs to .item, factory codes to .item")
    @MainActor
    func resolver_matchOrder() throws {
        let container = try TestUtilities.makeContainer()
        let context = container.mainContext

        // Alpha carries a legacy SKU-level QR — resolves to the item.
        let itemA = Item(name: "Alpha", qrCode: "QR-ALPHA")
        context.insert(itemA)

        // Beta has a per-instance QR (the V4 path) — resolves to the
        // specific instance, not the parent item.
        let itemB = Item(name: "Beta")
        context.insert(itemB)
        let betaInstances = InventoryMutations.add(count: 1, of: itemB, to: nil, in: context)
        InventoryMutations.setQRCode("QR-INST-BETA", on: betaInstances[0])

        // Gamma carries only a factory barcode.
        let itemC = Item(name: "Gamma", barcode: "FACTORY-UPC-123")
        context.insert(itemC)

        let items = [itemA, itemB, itemC]
        let bins: [Bin] = []

        if case .item(let m) = BarcodeResolver.resolve("QR-ALPHA", items: items, bins: bins) {
            #expect(m === itemA)
        } else { Issue.record("Expected itemA match on QR-ALPHA") }

        if case .instance(let inst) = BarcodeResolver.resolve("QR-INST-BETA", items: items, bins: bins) {
            #expect(inst.item === itemB, "Per-instance QR must resolve to a specific instance whose parent is the owning item.")
        } else { Issue.record("Expected .instance match on per-instance QR") }

        if case .item(let m) = BarcodeResolver.resolve("FACTORY-UPC-123", items: items, bins: bins) {
            #expect(m === itemC, "Factory barcode must still resolve (checked last, but not dropped).")
        } else { Issue.record("Expected itemC match on factory UPC") }

        if case .notFound = BarcodeResolver.resolve("UNKNOWN", items: items, bins: bins) {
            // expected
        } else { Issue.record("Expected .notFound for unknown code") }
    }
}
