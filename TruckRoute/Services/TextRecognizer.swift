import Foundation
import UIKit
import Vision

/// Reads the text off photographed or scanned pages, on the phone. Nothing
/// is sent anywhere.
enum TextRecognizer {
    /// The pages' text, top to bottom, with words that sit on the same row
    /// of a table joined into one line, so "Rate:" and "$1,850.00" in two
    /// columns read as "Rate:  $1,850.00".
    static func text(from images: [UIImage]) async -> String {
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, image) in images.enumerated() {
                group.addTask { (index, recognize(image)) }
            }
            var pages: [(Int, String)] = []
            for await page in group { pages.append(page) }
            return pages.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "\n\n")
        }
    }

    private static func recognize(_ image: UIImage) -> String {
        guard let cgImage = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: image.cgOrientation)
        guard (try? handler.perform([request])) != nil, let observations = request.results else { return "" }

        let pieces = observations.compactMap { observation -> (box: CGRect, text: String)? in
            observation.topCandidates(1).first.map { (observation.boundingBox, $0.string) }
        }
        return rows(pieces).joined(separator: "\n")
    }

    /// Groups pieces whose middles are level into rows, top to bottom (Vision
    /// counts y from the bottom), each row left to right.
    static func rows(_ pieces: [(box: CGRect, text: String)]) -> [String] {
        let sorted = pieces.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in sorted {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ")
        }
    }
}

private extension UIImage {
    var cgOrientation: CGImagePropertyOrientation {
        switch imageOrientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
