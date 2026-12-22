import Foundation
import PDFKit
import UIKit

/// Turning PDFs into page images and back, for scans and invoices.
enum PDFPages {
    /// US Letter, in points: what brokers print and what invoices use.
    static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// Each page drawn as an image, at a size fine for reading and printing.
    static func images(from data: Data, maxPages: Int = 20) -> [UIImage] {
        guard let document = PDFDocument(data: data) else { return [] }
        return (0..<min(document.pageCount, maxPages)).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            let scale = 1600 / max(bounds.width, bounds.height)
            return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        }
    }

    /// The text a PDF carries, if it was made by a computer rather than
    /// scanned. Empty for a scan; read those with `TextRecognizer`.
    static func text(from data: Data) -> String {
        PDFDocument(data: data)?.string ?? ""
    }

    /// One page per image, each scaled to fit a Letter page with a margin.
    static func pdf(from images: [UIImage]) -> Data {
        UIGraphicsPDFRenderer(bounds: letter).pdfData { context in
            for image in images {
                context.beginPage()
                draw(image, in: letter.insetBy(dx: 24, dy: 24))
            }
        }
    }

    /// Draws `image` as large as fits in `rect`, centred, keeping its shape.
    static func draw(_ image: UIImage, in rect: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        ))
    }
}
