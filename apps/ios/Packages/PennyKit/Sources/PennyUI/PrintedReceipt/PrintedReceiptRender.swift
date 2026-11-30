import CoreGraphics
import Foundation
import SwiftUI

/// The receipt as files (MAZ-296): one long PNG of the receipt to share, a PDF with a page per slip
/// (Subtotals as page 2 when added), and the pages AirPrint prints. Every one is drawn on the CPU,
/// as the year in review's share image is (`YearShareImage.draw`, #275): `ImageRenderer` replays
/// the view's drawing commands into a `CGContext`, so a busy device (or a loaded CI simulator)
/// can't hand back a blank picture. The PDF stays vector: its text is text.
@MainActor
enum PrintedReceiptRender {
    /// The shared PNG's scale: 900 pixels wide.
    static let scale: CGFloat = 3

    /// The slips of a PDF or a print: the receipt, then Subtotals when added (never for an empty
    /// period, which has none).
    static func slips(_ content: PrintedReceiptContent, subtotals: Bool) -> [PrintedReceiptPaper.Slip] {
        subtotals && !content.isEmpty ? [.receipt, .subtotals] : [.receipt]
    }

    private static func renderer(_ content: PrintedReceiptContent, _ slip: PrintedReceiptPaper.Slip) -> ImageRenderer<
        PrintedReceiptPaper
    > {
        let renderer = ImageRenderer(content: PrintedReceiptPaper(content: content, slip: slip))
        renderer.proposedSize = ProposedViewSize(width: PrintedReceiptPaper.width, height: nil)
        return renderer
    }

    /// The slip as a bitmap at `scale`, drawn on the CPU; nil if it can't be drawn or comes back
    /// without its paper.
    static func image(
        _ content: PrintedReceiptContent, slip: PrintedReceiptPaper.Slip = .receipt, scale: CGFloat = scale
    )
        -> CGImage?
    {
        var image: CGImage?
        renderer(content, slip).render(rasterizationScale: scale) { size, draw in
            let width = Int((size.width * scale).rounded())
            let height = Int((size.height * scale).rounded())
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            // The bitmap's origin is bottom-left, as a PDF page's: SwiftUI draws upright into it.
            context.scaleBy(x: scale, y: scale)
            draw(context)
            image = context.makeImage()
        }
        guard let image, isDrawn(image) else { return nil }
        return image
    }

    /// A PDF with one page per slip, each page the slip's own size, so it reads as the receipt.
    static func pdf(_ content: PrintedReceiptContent, subtotals: Bool) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { return nil }
        var pages = 0
        for slip in slips(content, subtotals: subtotals) {
            renderer(content, slip).render { size, draw in
                var box = CGRect(origin: .zero, size: size)
                context.beginPage(mediaBox: &box)
                draw(context)
                context.endPage()
                pages += 1
            }
        }
        context.closePDF()
        return pages > 0 ? data as Data : nil
    }

    /// The pages AirPrint prints: Letter pages with the receipt at a till's 80 mm width, centered
    /// at the top and carried on to the next page; Subtotals starts a page of its own.
    static func printPDF(
        _ content: PrintedReceiptContent, subtotals: Bool, page: CGSize = CGSize(width: 612, height: 792)
    )
        -> Data?
    {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { return nil }
        // 80 mm in points.
        let till: CGFloat = 80 / 25.4 * 72
        let margin: CGFloat = 36
        let fit = till / PrintedReceiptPaper.width
        var pages = 0
        for slip in slips(content, subtotals: subtotals) {
            renderer(content, slip).render { size, draw in
                let perPage = (page.height - margin * 2) / fit
                var top: CGFloat = 0
                repeat {
                    var box = CGRect(origin: .zero, size: page)
                    context.beginPage(mediaBox: &box)
                    context.saveGState()
                    let slice = min(perPage, size.height - top)
                    context.clip(
                        to: CGRect(
                            x: (page.width - till) / 2, y: page.height - margin - slice * fit, width: till,
                            height: slice * fit))
                    // The slip's top `top` points are on earlier pages: move it up by that much.
                    context.translateBy(
                        x: (page.width - till) / 2, y: page.height - margin - (size.height - top) * fit)
                    context.scaleBy(x: fit, y: fit)
                    draw(context)
                    context.restoreGState()
                    context.endPage()
                    pages += 1
                    top += perPage
                } while top < size.height
            }
        }
        context.closePDF()
        return pages > 0 ? data as Data : nil
    }

    /// Whether the paper was drawn, read on the CPU: a pixel in the paper's middle, clear of the
    /// torn edge, is opaque.
    static func isDrawn(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0 else { return false }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        // A pixel 2% in from the left edge, halfway up.
        let x = max(1, image.width / 50)
        let y = image.height / 2
        context.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        return pixel[3] > 250
    }
}
