//
//  LabelTemplate.swift
//  Inventory
//
//  Describes a physical label stock (Avery sheet, DYMO roll, etc.) so that
//  `LabelSheetRenderer` can position individual labels at exact real-world
//  coordinates on the page. Dimensions are expressed in typographic points
//  (72 pt = 1 inch), which is the coordinate unit `UIPrintPageRenderer`
//  uses.
//
//  Templates in the bundled catalog are hand-tuned against the manufacturer's
//  spec sheet. If a user reports mis-alignment on a specific printer, the
//  fix is almost always to nudge `topMargin` / `leftMargin` by a few points
//  to compensate for that printer's physical feed offset, NOT to redesign
//  the renderer.
//

import Foundation
import CoreGraphics

/// One physical label's spec, plus everything the renderer needs to lay it
/// out inside a page.
struct LabelTemplate: Identifiable, Hashable {
    /// Stable key used as Picker tag and for future persistence.
    let id: String

    /// Short display name (e.g. "Avery 5160").
    let name: String

    /// One-line description for the picker footer.
    let description: String

    /// Full physical paper size, in points. For sheet templates this is
    /// usually US Letter (612 × 792). For roll templates it's the single
    /// label size (the printer feeds one label per "page").
    let paperSize: CGSize

    /// Grid dimensions.
    let columns: Int
    let rows: Int

    /// Distance from the top edge of the paper to the top edge of the
    /// first-row labels, in points.
    let topMargin: CGFloat

    /// Distance from the left edge of the paper to the left edge of the
    /// first-column labels, in points.
    let leftMargin: CGFloat

    /// Size of each individual label, in points.
    let labelSize: CGSize

    /// Empty space between columns, in points.
    let horizontalGutter: CGFloat

    /// Empty space between rows, in points.
    let verticalGutter: CGFloat

    /// Whether the default label renderer should include the date line.
    /// Purely informational today; the renderer always draws the date field
    /// because `generateLabel(...)` has no way to suppress it. Left here for
    /// the future.
    let includesDate: Bool

    var labelsPerSheet: Int { columns * rows }

    /// Rectangle (in paper-origin coordinates) for the Nth label position
    /// on a page, where position 0 is the top-left. Positions advance
    /// left-to-right, top-to-bottom.
    func labelRect(atPosition position: Int) -> CGRect {
        precondition(position >= 0 && position < labelsPerSheet,
                     "Label position \(position) out of range 0..<\(labelsPerSheet)")
        let col = position % columns
        let row = position / columns
        let x = leftMargin + CGFloat(col) * (labelSize.width + horizontalGutter)
        let y = topMargin + CGFloat(row) * (labelSize.height + verticalGutter)
        return CGRect(origin: CGPoint(x: x, y: y), size: labelSize)
    }
}

// MARK: - Bundled catalog

extension LabelTemplate {
    /// Helper: inches-to-points.
    private static func inches(_ value: Double) -> CGFloat { CGFloat(value) * 72.0 }

    /// US Letter, 3 × 10 = 30 labels. The workhorse address-label sheet —
    /// also sold as 8160, 5260, 8460 with the same dimensions.
    static let avery5160 = LabelTemplate(
        id: "avery-5160",
        name: "Avery 5160 / 8160",
        description: "30 labels per US Letter sheet, 2.625\" × 1\" (3 columns × 10 rows).",
        paperSize: CGSize(width: inches(8.5), height: inches(11.0)),
        columns: 3,
        rows: 10,
        topMargin: inches(0.5),
        leftMargin: inches(0.1875),
        labelSize: CGSize(width: inches(2.625), height: inches(1.0)),
        horizontalGutter: inches(0.125),
        verticalGutter: 0,
        includesDate: true
    )

    /// US Letter, 2 × 5 = 10 shipping labels. Big enough for serious barcodes.
    static let avery5163 = LabelTemplate(
        id: "avery-5163",
        name: "Avery 5163",
        description: "10 shipping labels per US Letter sheet, 4\" × 2\" (2 columns × 5 rows).",
        paperSize: CGSize(width: inches(8.5), height: inches(11.0)),
        columns: 2,
        rows: 5,
        topMargin: inches(0.5),
        leftMargin: inches(0.15625),
        labelSize: CGSize(width: inches(4.0), height: inches(2.0)),
        horizontalGutter: inches(0.1875),
        verticalGutter: 0,
        includesDate: true
    )

    /// DYMO LabelWriter address label, one label per "page" (fed from roll).
    /// No margins — the entire label is the paper. Printer hardware handles
    /// feed alignment.
    static let dymo30252 = LabelTemplate(
        id: "dymo-30252",
        name: "DYMO 30252 Address",
        description: "DYMO LabelWriter roll, 3.5\" × 1.125\" per label (1 × 1).",
        paperSize: CGSize(width: inches(3.5), height: inches(1.125)),
        columns: 1,
        rows: 1,
        topMargin: 0,
        leftMargin: 0,
        labelSize: CGSize(width: inches(3.5), height: inches(1.125)),
        horizontalGutter: 0,
        verticalGutter: 0,
        includesDate: true
    )

    /// Catalog shown in the Template picker. Order = display order.
    static let catalog: [LabelTemplate] = [.avery5160, .avery5163, .dymo30252]
}

// MARK: - One "thing to print"

/// A single label's content. Decoupled from Item/Bin so the renderer doesn't
/// need to import SwiftData or know where the data came from.
///
/// Since we standardized on QR labels, this only carries the QR payload —
/// the old `barcode` field was removed along with the multi-layout
/// renderer. Jobs without a QR payload shouldn't be constructed in the
/// first place; the renderer would skip them.
struct LabelJob: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var qr: String
    var date: Date

    init(id: UUID = UUID(), name: String, qr: String, date: Date = Date()) {
        self.id = id
        self.name = name
        self.qr = qr
        self.date = date
    }
}
