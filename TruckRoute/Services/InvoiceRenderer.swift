import Foundation
import UIKit

/// Who the invoice is from: the owner's business, as they've entered it in
/// Settings.
struct BusinessInfo: Equatable {
    var name = ""
    var address = ""
    var phone = ""
    var email = ""
    /// MC and DOT numbers, as the owner writes them ("MC 123456 · DOT 7654321").
    var authority = ""
    var paymentTerms = ""
    var paymentInstructions = ""

    enum Key {
        static let name = "business.name"
        static let address = "business.address"
        static let phone = "business.phone"
        static let email = "business.email"
        static let authority = "business.authority"
        static let paymentTerms = "business.paymentTerms"
        static let paymentInstructions = "business.paymentInstructions"
        static let nextInvoiceNumber = "business.nextInvoiceNumber"
    }

    static let defaultTerms = "Net 30"
    static let firstInvoiceNumber = 1001

    static func current(_ defaults: UserDefaults = .standard) -> BusinessInfo {
        BusinessInfo(
            name: defaults.string(forKey: Key.name) ?? "",
            address: defaults.string(forKey: Key.address) ?? "",
            phone: defaults.string(forKey: Key.phone) ?? "",
            email: defaults.string(forKey: Key.email) ?? "",
            authority: defaults.string(forKey: Key.authority) ?? "",
            paymentTerms: defaults.string(forKey: Key.paymentTerms) ?? defaultTerms,
            paymentInstructions: defaults.string(forKey: Key.paymentInstructions) ?? ""
        )
    }

    var isSet: Bool { !name.trimmed.isEmpty }

    /// Hands out the next invoice number and moves the counter on. The
    /// counter is per phone, so it also skips past the highest number on
    /// any load, which iCloud may have brought from another phone.
    static func takeInvoiceNumber(after used: [String] = [], _ defaults: UserDefaults = .standard) -> String {
        let stored = defaults.integer(forKey: Key.nextInvoiceNumber)
        let highest = used.compactMap { Int($0.trimmed) }.max() ?? 0
        let number = max(stored > 0 ? stored : firstInvoiceNumber, highest + 1)
        defaults.set(number + 1, forKey: Key.nextInvoiceNumber)
        return String(number)
    }
}

/// An invoice for one delivered load, as a value: what's billed and what's
/// attached. Built from the load by `Invoice(load:...)`, drawn by
/// `InvoiceRenderer`.
struct Invoice {
    struct Line: Equatable {
        var description: String
        var amount: Double
    }

    struct Stop {
        var title: String
        var name: String
        var address: String
        var date: Date?
    }

    var number: String
    var date: Date
    var business: BusinessInfo
    var billTo: String
    var loadNumber: String
    var pickup: Stop
    var delivery: Stop
    var distance: String?
    var lines: [Line]
    var attachments: [UIImage] = []

    var total: Double { lines.reduce(0) { $0 + $1.amount } }

    /// Due date from terms like "Net 30"; nil for anything else.
    var dueDate: Date? {
        guard let days = PaymentTerms.days(business.paymentTerms), days > 0 else { return nil }
        return Calendar.current.date(byAdding: .day, value: days, to: date)
    }

    init(
        load: Load,
        number: String,
        date: Date = .now,
        business: BusinessInfo,
        policy: DetentionPolicy,
        includeDetention: Bool = true,
        includeExtraCosts: Bool = false,
        unit: DistanceUnit = .miles,
        attachments: [UIImage] = []
    ) {
        self.number = number
        self.date = date
        self.business = business
        self.billTo = load.reference.trimmed.isEmpty ? "—" : load.reference.trimmed
        self.loadNumber = load.loadNumber
        self.pickup = Stop(
            title: "Picked up",
            name: load.pickup?.displayName ?? "",
            address: load.pickup?.address ?? "",
            date: load.leftPickup ?? load.pickupDate
        )
        self.delivery = Stop(
            title: "Delivered",
            name: load.dropoff?.displayName ?? "",
            address: load.dropoff?.address ?? "",
            date: load.deliveredAt ?? load.deliveryDate
        )
        self.distance = load.routeLoadedDistance.map { Format.distance($0, in: unit) + " loaded" }
        self.attachments = attachments

        var lines: [Line] = []
        if let rate = load.rate {
            lines.append(Line(description: "Line haul", amount: rate))
        }
        if includeDetention {
            for (title, detention) in Self.detentions(of: load, policy: policy) {
                guard let charge = policy.charge(for: detention), let rate = policy.ratePerHour else { continue }
                let hours = policy.billableHours(detention).formatted(.number.precision(.fractionLength(0...2)))
                lines.append(Line(
                    description: "Detention at \(title), \(hours) h × \(Format.exactMoney(rate))/h",
                    amount: charge
                ))
            }
        }
        if includeExtraCosts, let extra = load.extraCost, extra > 0 {
            lines.append(Line(description: "Reimbursable costs (lumper, tolls)", amount: extra))
        }
        self.lines = lines
    }

    private static func detentions(of load: Load, policy: DetentionPolicy) -> [(String, TimeInterval)] {
        var result: [(String, TimeInterval)] = []
        if let arrived = load.arrivedAtPickup, let left = load.leftPickup {
            result.append(("pickup", policy.detention(arrived: arrived, left: left, appointment: load.pickupDate)))
        }
        if let arrived = load.arrivedAtDropoff, let left = load.deliveredAt {
            result.append(("delivery", policy.detention(arrived: arrived, left: left, appointment: load.deliveryWindowStart)))
        }
        return result.filter { $0.1 > 0 }
    }
}

/// Draws an invoice as a Letter-size PDF, its attachments on the pages after.
enum InvoiceRenderer {
    private static let page = PDFPages.letter
    private static let margin: CGFloat = 48

    static func render(_ invoice: Invoice) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var y = margin
            let width = page.width - margin * 2

            // From, and the title.
            let from = [invoice.business.name, invoice.business.address, invoice.business.phone,
                        invoice.business.email, invoice.business.authority]
                .map(\.trimmed).filter { !$0.isEmpty }
            let fromHeight = draw(from.first ?? "", font: .boldSystemFont(ofSize: 16), at: CGPoint(x: margin, y: y), width: width * 0.6)
            var leftY = y + fromHeight + 2
            for line in from.dropFirst() {
                leftY += draw(line, font: .systemFont(ofSize: 10), color: .darkGray, at: CGPoint(x: margin, y: leftY), width: width * 0.6) + 1
            }
            draw("INVOICE", font: .systemFont(ofSize: 26, weight: .heavy), at: CGPoint(x: margin, y: y), width: width, alignment: .right)
            var rightY = y + 34
            for line in ["No. \(invoice.number)",
                         "Date \(invoice.date.formatted(date: .abbreviated, time: .omitted))",
                         invoice.dueDate.map { "Due \($0.formatted(date: .abbreviated, time: .omitted))" }].compactMap({ $0 }) {
                rightY += draw(line, font: .systemFont(ofSize: 11), at: CGPoint(x: margin, y: rightY), width: width, alignment: .right) + 2
            }
            y = max(leftY, rightY) + 24

            // To, and the load.
            draw("BILL TO", font: .systemFont(ofSize: 9, weight: .semibold), color: .gray, at: CGPoint(x: margin, y: y), width: width / 2)
            draw("LOAD", font: .systemFont(ofSize: 9, weight: .semibold), color: .gray, at: CGPoint(x: margin + width / 2, y: y), width: width / 2)
            y += 14
            let billHeight = draw(invoice.billTo, font: .boldSystemFont(ofSize: 13), at: CGPoint(x: margin, y: y), width: width / 2 - 12)
            let loadLines = [invoice.loadNumber.isEmpty ? nil : "Load # \(invoice.loadNumber)", invoice.distance].compactMap { $0 }
            var loadY = y
            for line in loadLines {
                loadY += draw(line, font: .systemFont(ofSize: 11), at: CGPoint(x: margin + width / 2, y: loadY), width: width / 2) + 2
            }
            y = max(y + billHeight, loadY) + 18

            for stop in [invoice.pickup, invoice.delivery] {
                draw(stop.title.uppercased(), font: .systemFont(ofSize: 9, weight: .semibold), color: .gray, at: CGPoint(x: margin, y: y), width: 90)
                let when = stop.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
                let text = [stop.name, stop.address, when].filter { !$0.isEmpty }.joined(separator: "\n")
                y += max(14, draw(text, font: .systemFont(ofSize: 11), at: CGPoint(x: margin + 90, y: y), width: width - 90)) + 10
            }
            y += 10

            // The lines and the total.
            drawRule(at: y, width: width)
            y += 8
            draw("DESCRIPTION", font: .systemFont(ofSize: 9, weight: .semibold), color: .gray, at: CGPoint(x: margin, y: y), width: width)
            draw("AMOUNT", font: .systemFont(ofSize: 9, weight: .semibold), color: .gray, at: CGPoint(x: margin, y: y), width: width, alignment: .right)
            y += 16
            for line in invoice.lines {
                let height = draw(line.description, font: .systemFont(ofSize: 12), at: CGPoint(x: margin, y: y), width: width - 120)
                draw(Format.exactMoney(line.amount), font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), at: CGPoint(x: margin, y: y), width: width, alignment: .right)
                y += height + 8
            }
            drawRule(at: y, width: width)
            y += 10
            draw("Total due", font: .boldSystemFont(ofSize: 14), at: CGPoint(x: margin, y: y), width: width - 140)
            draw(Format.exactMoney(invoice.total), font: .monospacedDigitSystemFont(ofSize: 16, weight: .bold), at: CGPoint(x: margin, y: y), width: width, alignment: .right)
            y += 36

            let terms = [invoice.business.paymentTerms.trimmed.isEmpty ? nil : "Terms: \(invoice.business.paymentTerms.trimmed)",
                         invoice.business.paymentInstructions.trimmed.isEmpty ? nil : invoice.business.paymentInstructions.trimmed,
                         invoice.attachments.isEmpty ? nil : "Paperwork attached on the following page\(invoice.attachments.count == 1 ? "" : "s").",
                         "Thank you for your business."].compactMap { $0 }
            for line in terms {
                y += draw(line, font: .systemFont(ofSize: 10), color: .darkGray, at: CGPoint(x: margin, y: y), width: width) + 4
            }

            for image in invoice.attachments {
                context.beginPage()
                PDFPages.draw(image, in: page.insetBy(dx: 24, dy: 24))
            }
        }
    }

    @discardableResult
    private static func draw(
        _ text: String,
        font: UIFont,
        color: UIColor = .black,
        at point: CGPoint,
        width: CGFloat,
        alignment: NSTextAlignment = .left
    ) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: style,
        ])
        let bounds = attributed.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        attributed.draw(with: CGRect(origin: point, size: CGSize(width: width, height: ceil(bounds.height))),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return ceil(bounds.height)
    }

    private static func drawRule(at y: CGFloat, width: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: margin, y: y))
        path.addLine(to: CGPoint(x: margin + width, y: y))
        UIColor.lightGray.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}
