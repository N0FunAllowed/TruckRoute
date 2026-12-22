import Foundation

/// Payment terms as invoices print them: "Net 30", "Due on receipt".
enum PaymentTerms {
    private static let net = try! NSRegularExpression(pattern: "net\\s*-?\\s*(\\d{1,3})", options: .caseInsensitive)

    /// Days from the invoice to payment, or nil for terms that don't say
    /// ("Quick pay", "As agreed").
    /// A Net period wins over "receipt": "Net 30 from receipt" is 30 days.
    static func days(_ terms: String) -> Int? {
        let range = NSRange(terms.startIndex..., in: terms)
        if let match = net.firstMatch(in: terms, range: range),
           let digits = Range(match.range(at: 1), in: terms),
           let days = Int(terms[digits]), days > 0 {
            return days
        }
        return terms.lowercased().contains("receipt") ? 0 : nil
    }

    static func dueDate(sent: Date, terms: String, calendar: Calendar = .current) -> Date? {
        days(terms).flatMap { calendar.date(byAdding: .day, value: $0, to: sent) }
    }
}

/// Where a delivered load's money stands.
enum PaymentStatus: Equatable {
    case paid
    case notInvoiced
    /// Invoiced and not due yet, or due on a date the terms don't give.
    case awaiting(due: Date?)
    /// Past its due date by this many days.
    case overdue(days: Int, due: Date)

    static func of(isPaid: Bool, invoicedAt: Date?, dueAt: Date?, now: Date, calendar: Calendar = .current) -> PaymentStatus {
        if isPaid { return .paid }
        guard invoicedAt != nil else { return .notInvoiced }
        guard let dueAt else { return .awaiting(due: nil) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: dueAt), to: calendar.startOfDay(for: now)).day ?? 0
        return days > 0 ? .overdue(days: days, due: dueAt) : .awaiting(due: dueAt)
    }

    var isOverdue: Bool {
        if case .overdue = self { return true }
        return false
    }

    /// For sorting the waiting list: most overdue first, then soonest due,
    /// then invoiced with no date, then not invoiced at all.
    var urgency: Double {
        switch self {
        case .overdue(let days, _): -Double(days) - 1_000_000
        case .awaiting(let due?): due.timeIntervalSinceReferenceDate
        case .awaiting(nil): .greatestFiniteMagnitude / 2
        case .notInvoiced: .greatestFiniteMagnitude
        case .paid: .infinity
        }
    }
}

extension Load {
    /// When the money is due: the date worked out when the invoice went
    /// out, or for an invoice sent before that was kept, from today's terms.
    var paymentDue: Date? {
        invoiceDueAt ?? invoicedAt.flatMap { PaymentTerms.dueDate(sent: $0, terms: BusinessInfo.current().paymentTerms) }
    }

    func paymentStatus(now: Date = .now) -> PaymentStatus {
        PaymentStatus.of(isPaid: isPaid, invoicedAt: invoicedAt, dueAt: paymentDue, now: now)
    }

    /// The first send sets the dates. Sending it again to chase payment
    /// mustn't push the due date back.
    func recordInvoiceSent(at date: Date = .now, terms: String = BusinessInfo.current().paymentTerms) {
        guard invoicedAt == nil else { return }
        invoicedAt = date
        invoiceDueAt = PaymentTerms.dueDate(sent: date, terms: terms)
    }

    func markPaid(at date: Date = .now) {
        isPaid = true
        if paidAt == nil { paidAt = date }
    }

    func markUnpaid() {
        isPaid = false
        paidAt = nil
    }
}

/// An invoice still waiting on money, as a plain value for scheduling its
/// reminder.
struct UnpaidInvoice: Equatable {
    var number: String
    var customer: String
    var amount: Double?
    var due: Date
}

extension UnpaidInvoice {
    init?(_ load: Load) {
        guard load.isDelivered, !load.isPaid, let number = load.invoiceNumber, load.invoicedAt != nil,
              let due = load.paymentDue else { return nil }
        self.init(number: number, customer: load.reference.trimmed, amount: load.rate, due: due)
    }
}

enum PaymentReminders {
    static let prefix = "invoice."

    /// One nudge per invoice, the morning after it falls due, so a broker
    /// who's slow to pay gets chased while it's still fresh.
    static func plan(_ invoices: [UnpaidInvoice], now: Date, calendar: Calendar = .current) -> [TripReminder] {
        invoices.compactMap { invoice -> TripReminder? in
            guard let dayAfter = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: invoice.due)),
                  let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayAfter),
                  morning > now else { return nil }
            let who = invoice.customer.isEmpty ? "The customer" : invoice.customer
            let amount = invoice.amount.map { " \(Format.money($0))" } ?? ""
            return TripReminder(
                id: prefix + invoice.number,
                date: morning,
                title: "Invoice \(invoice.number) is overdue",
                body: "\(who) hasn't paid\(amount) yet. It was due \(invoice.due.formatted(.dateTime.month(.abbreviated).day()))."
            )
        }
        .sorted { $0.date < $1.date }
        .prefix(20)
        .map { $0 }
    }
}
