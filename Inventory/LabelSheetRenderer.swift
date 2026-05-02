//
//  LabelSheetRenderer.swift
//  Inventory
//
//  `UIPrintPageRenderer` subclass that lays out one or more `LabelJob`s
//  onto one or more pages of a `LabelTemplate`. Unlike the old
//  `printingItem = UIImage` flow (which lets the OS scale a bitmap to
//  whatever paper the user picks), this renderer knows the physical label
//  geometry and draws at exact paper-origin coordinates — so Avery sheets
//  land in the right cells and DYMO labels fill the whole roll label.
//
//  `startOffset` lets a user resume a half-used Avery sheet: set it to e.g.
//  3 to leave the top-left three labels blank on the first page. Subsequent
//  pages always start at position 0.
//

import UIKit

final class LabelSheetRenderer: UIPrintPageRenderer {

    let template: LabelTemplate
    let jobs: [LabelJob]
    let startOffset: Int

    init(template: LabelTemplate, jobs: [LabelJob], startOffset: Int = 0) {
        self.template = template
        self.jobs = jobs
        self.startOffset = max(0, min(startOffset, template.labelsPerSheet - 1))
        super.init()
    }

    /// Total pages needed to fit every job, accounting for the first-page
    /// offset. Example: 27 jobs on Avery 5160 (30 per sheet) with startOffset
    /// 3 consumes 30 + 0 positions → one page. With startOffset 5, 27 + 5 =
    /// 32 positions → two pages.
    override var numberOfPages: Int {
        guard !jobs.isEmpty else { return 0 }
        let totalPositions = jobs.count + startOffset
        return Int(ceil(Double(totalPositions) / Double(template.labelsPerSheet)))
    }

    override func drawPage(at pageIndex: Int, in printableRect: CGRect) {
        // Coordinate system: origin is top-left of the paper. `printableRect`
        // merely indicates the printer's usable area — we draw in paper
        // coordinates directly so labels sit at their manufacturer-spec
        // positions regardless of the printer's physical margins. (Labels
        // that fall outside the printable area will clip on that printer —
        // a hardware limit, not a bug.)

        let positionsPerPage = template.labelsPerSheet

        for positionOnPage in 0..<positionsPerPage {
            // Map (pageIndex, positionOnPage) → global job index.
            let globalPosition = pageIndex * positionsPerPage + positionOnPage
            let jobIndex = globalPosition - startOffset
            guard jobIndex >= 0 else { continue }       // skipped starting slots on page 0
            guard jobIndex < jobs.count else { return } // past end — nothing more to draw

            let job = jobs[jobIndex]
            let rect = template.labelRect(atPosition: positionOnPage)

            // Render the label as a UIImage at its natural point size, then
            // blit into the print context. Screen-scale (2×/3×) gives ~150–
            // 220 DPI for Avery 5160, which prints readably for the QR
            // code's finder patterns and title text. If a specific printer
            // demands more, we can later refactor `generateLabel` to accept
            // an explicit scale and render up to 300 DPI.
            //
            // Jobs with an empty QR payload are skipped — `generateLabel`
            // would return nil anyway. That shouldn't happen in practice
            // (callers construct jobs from items/bins that already have a
            // QR identity), but being explicit keeps the sheet from silently
            // leaving a cell blank if it does.
            guard !job.qr.isEmpty else { continue }
            if let image = BarcodeGenerator.shared.generateLabel(
                title: job.name,
                qr: job.qr,
                date: job.date,
                size: template.labelSize
            ) {
                image.draw(in: rect)
            }
        }
    }

    /// Build a UIImage preview of page 1 for on-screen display. Matches the
    /// print output pixel-for-pixel within the paper rect, so the user can
    /// see alignment before committing.
    func renderPreviewImage(scale: CGFloat = 2) -> UIImage? {
        guard numberOfPages > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = true

        // Fake the print setup: assign paperRect/printableRect so drawPage
        // knows the page dimensions. `UIPrintPageRenderer` reads these from
        // its `printPaper` property when printing — we can set them directly
        // for off-screen rendering.
        let paperRect = CGRect(origin: .zero, size: template.paperSize)
        setValue(paperRect, forKey: "paperRect")
        setValue(paperRect, forKey: "printableRect")

        let renderer = UIGraphicsImageRenderer(size: template.paperSize, format: format)
        return renderer.image { ctx in
            // White paper background so the preview looks like paper.
            UIColor.white.setFill()
            ctx.fill(paperRect)

            // Lightly outline each label cell for alignment feedback.
            UIColor.systemGray5.setStroke()
            ctx.cgContext.setLineWidth(0.5)
            for pos in 0..<template.labelsPerSheet {
                ctx.cgContext.stroke(template.labelRect(atPosition: pos))
            }

            // Delegate to the real drawPage so preview == print output.
            drawPage(at: 0, in: paperRect)
        }
    }
}

// MARK: - Paper-choosing delegate

/// Forces the print controller to select paper matching the template's
/// physical size, instead of defaulting to the printer's loaded paper.
///
/// Has to be a class (NSObject subclass) because `UIPrintInteractionControllerDelegate`
/// is an @objc protocol. The print controller holds this weakly — callers
/// must keep a strong reference for the duration of the print dialog.
final class LabelPaperChooser: NSObject, UIPrintInteractionControllerDelegate {
    let template: LabelTemplate

    init(template: LabelTemplate) {
        self.template = template
        super.init()
    }

    func printInteractionController(
        _ printInteractionController: UIPrintInteractionController,
        choosePaper paperList: [UIPrintPaper]
    ) -> UIPrintPaper {
        // `bestPaper(forPageSize:withPapersFrom:)` returns the paper whose
        // dimensions most closely match our target. For DYMO roll printers
        // this usually picks the exact roll size; for sheet printers loaded
        // with US Letter it picks Letter.
        return UIPrintPaper.bestPaper(
            forPageSize: template.paperSize,
            withPapersFrom: paperList
        )
    }

    func printInteractionController(
        _ printInteractionController: UIPrintInteractionController,
        cutLengthFor paper: UIPrintPaper
    ) -> CGFloat {
        // For roll printers (paperSize height < paperSize width / 2 is a rough
        // proxy for "this is a label, not a sheet"), cut length = label
        // height. Non-roll printers ignore this value.
        return template.paperSize.height
    }
}
