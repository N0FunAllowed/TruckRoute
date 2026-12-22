import Foundation
import SwiftData
import UIKit

/// A photo or scan kept with a load: its rate confirmation, the signed proof
/// of delivery, a lumper receipt.
///
/// The file itself is stored outside the database (`.externalStorage`), so a
/// week of photos doesn't slow every query down, and syncs to iCloud as a
/// file rather than inside a record.
@Model
final class LoadDocument {
    var kindRaw: String = Kind.proofOfDelivery.rawValue
    var createdAt: Date = Date.now
    @Attribute(.externalStorage) var data: Data? = nil
    /// True for a PDF, false for a JPEG.
    var isPDF: Bool = false
    var load: Load? = nil

    enum Kind: String, CaseIterable, Identifiable {
        case rateConfirmation
        case proofOfDelivery
        case receipt
        case other

        var id: String { rawValue }

        var label: String {
            switch self {
            case .rateConfirmation: "Rate confirmation"
            case .proofOfDelivery: "Proof of delivery"
            case .receipt: "Receipt"
            case .other: "Other"
            }
        }

        var symbol: String {
            switch self {
            case .rateConfirmation: "doc.text"
            case .proofOfDelivery: "signature"
            case .receipt: "receipt"
            case .other: "doc"
            }
        }
    }

    var kind: Kind {
        get { Kind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    init(kind: Kind, data: Data, isPDF: Bool, createdAt: Date = .now) {
        self.kindRaw = kind.rawValue
        self.data = data
        self.isPDF = isPDF
        self.createdAt = createdAt
    }

    /// A photo, shrunk to a size that still reads when printed and
    /// compressed, so a phone camera's 5 MB frames don't fill the phone or
    /// the owner's iCloud.
    static func jpeg(from image: UIImage, maxDimension: CGFloat = 2000) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }

    /// The pages to show or print: the photo, or each page of the PDF.
    var images: [UIImage] {
        guard let data else { return [] }
        if isPDF { return PDFPages.images(from: data) }
        return UIImage(data: data).map { [$0] } ?? []
    }
}
