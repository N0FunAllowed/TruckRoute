import XCTest
@testable import TruckRoute

final class PaymentTermsTests: XCTestCase {
    func testDaysFromTerms() {
        XCTAssertEqual(PaymentTerms.days("Net 30"), 30)
        XCTAssertEqual(PaymentTerms.days("net15"), 15)
        XCTAssertEqual(PaymentTerms.days("2% 10, Net 30"), 30)
        XCTAssertEqual(PaymentTerms.days("Due on receipt"), 0)
        XCTAssertNil(PaymentTerms.days("Quick pay"))
        XCTAssertNil(PaymentTerms.days(""))
        XCTAssertEqual(PaymentTerms.days("Net 30 from receipt of invoice"), 30)
    }
}

final class PaymentStatusTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func day(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    func testStatus() {
        let now = day(12, 14)
        XCTAssertEqual(PaymentStatus.of(isPaid: true, invoicedAt: nil, dueAt: nil, now: now, calendar: calendar), .paid)
        XCTAssertEqual(PaymentStatus.of(isPaid: false, invoicedAt: nil, dueAt: nil, now: now, calendar: calendar), .notInvoiced)
        XCTAssertEqual(PaymentStatus.of(isPaid: false, invoicedAt: day(12, 1), dueAt: nil, now: now, calendar: calendar),
                       .awaiting(due: nil))
        // Due today isn't overdue yet.
        XCTAssertEqual(PaymentStatus.of(isPaid: false, invoicedAt: day(11, 14), dueAt: day(12, 14, hour: 9), now: now, calendar: calendar),
                       .awaiting(due: day(12, 14, hour: 9)))
        XCTAssertEqual(PaymentStatus.of(isPaid: false, invoicedAt: day(11, 1), dueAt: day(12, 1), now: now, calendar: calendar),
                       .overdue(days: 13, due: day(12, 1)))
    }

    func testMostOverdueComesFirst() {
        let statuses: [PaymentStatus] = [
            .notInvoiced, .awaiting(due: nil), .awaiting(due: day(12, 30)), .awaiting(due: day(12, 20)),
            .overdue(days: 2, due: day(12, 12)), .overdue(days: 40, due: day(11, 4)),
        ]
        XCTAssertEqual(statuses.sorted { $0.urgency < $1.urgency }, [
            .overdue(days: 40, due: day(11, 4)), .overdue(days: 2, due: day(12, 12)),
            .awaiting(due: day(12, 20)), .awaiting(due: day(12, 30)), .awaiting(due: nil), .notInvoiced,
        ])
    }

    func testRemindersGoOutTheMorningAfterTheDueDate() {
        let invoices = [
            UnpaidInvoice(number: "1006", customer: "Summit Logistics", amount: 470, due: day(12, 30)),
            UnpaidInvoice(number: "1001", customer: "", amount: nil, due: day(12, 1)),
        ]
        let reminders = PaymentReminders.plan(invoices, now: day(12, 14), calendar: calendar)
        XCTAssertEqual(reminders.count, 1, "an invoice already overdue doesn't get a reminder in the past")
        guard reminders.count == 1 else { return }
        XCTAssertEqual(reminders[0].id, "invoice.1006")
        XCTAssertEqual(calendar.dateComponents([.month, .day, .hour], from: reminders[0].date), DateComponents(month: 12, day: 31, hour: 9))
        XCTAssertEqual(reminders[0].title, "Invoice 1006 is overdue")
        XCTAssertTrue(reminders[0].body.hasPrefix("Summit Logistics hasn't paid"))
    }
}

final class PaymentSpeedTests: XCTestCase {
    func testAverageDaysToPay() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(sent: Double?, paid: Double?) -> HistoryEntry {
            var entry = HistoryEntry(customer: "Acme", pickupDate: start, rate: 100, isPaid: paid != nil)
            entry.invoicedAt = sent.map { start.addingTimeInterval($0 * 86_400) }
            entry.paidAt = paid.map { start.addingTimeInterval($0 * 86_400) }
            return entry
        }
        let totals = History.byCustomer([
            entry(sent: 0, paid: 20), entry(sent: 1, paid: 31), entry(sent: 2, paid: nil), entry(sent: nil, paid: 5),
        ])[0]
        XCTAssertEqual(totals.averageDaysToPay, 25)
        XCTAssertEqual(totals.paidInvoiceCount, 2)
        XCTAssertNil(History.byCustomer([entry(sent: 0, paid: nil)])[0].averageDaysToPay)
    }

    @MainActor
    func testMarkingPaidKeepsTheFirstDate() {
        let load = Load()
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        load.recordInvoiceSent(at: first, terms: "Net 30")
        XCTAssertEqual(load.invoiceDueAt, Calendar.current.date(byAdding: .day, value: 30, to: first))
        load.markPaid(at: first.addingTimeInterval(86_400))
        load.markPaid(at: first.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(load.paidAt, first.addingTimeInterval(86_400))
        load.markUnpaid()
        XCTAssertFalse(load.isPaid)
        XCTAssertNil(load.paidAt)
    }

    /// Sending it again to chase payment keeps the first dates.
    @MainActor
    func testSendingAgainKeepsTheDueDate() {
        let load = Load()
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        load.recordInvoiceSent(at: first, terms: "Net 30")
        let due = load.invoiceDueAt
        load.recordInvoiceSent(at: first.addingTimeInterval(35 * 86_400), terms: "Net 30")
        XCTAssertEqual(load.invoicedAt, first)
        XCTAssertEqual(load.invoiceDueAt, due)
    }
}

final class CheckCallTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func details(_ kind: StopKind = .pickup) -> CheckCall.Details {
        CheckCall.Details(kind: kind, place: "Prairie Foods DC", address: "Aurora, IL 60505, United States",
                          loadNumber: "HB48213", signature: "Crivelli Trucking")
    }

    private func time(_ date: Date) -> String { Format.time(date, listedUnder: now) }

    func testOnTheWayWithAnETA() {
        let eta = now.addingTimeInterval(3600)
        let text = CheckCall.message(.enRoute(eta: eta), details(), now: now)
        XCTAssertEqual(text, "Load #HB48213: On the way to pickup at Prairie Foods DC, Aurora, IL 60505. ETA \(time(eta)).\n— Crivelli Trucking")
    }

    func testLoadedAndRunningLate() {
        var details = details(.dropoff)
        details.lateBy = 2 * 3600
        details.deadline = now.addingTimeInterval(1800)
        details.signature = ""
        let eta = now.addingTimeInterval(9000)
        let text = CheckCall.message(.enRoute(eta: eta), details, now: now)
        XCTAssertEqual(text, "Load #HB48213: Loaded and on the way to Prairie Foods DC, Aurora, IL 60505. ETA \(time(eta)). Running about \(Format.duration(7200)) behind the \(time(now.addingTimeInterval(1800))) appointment.")
    }

    func testCheckedInWithDetention() {
        var details = details()
        details.loadNumber = ""
        details.signature = ""
        details.detentionStartsAt = now.addingTimeInterval(-600)
        let text = CheckCall.message(.arrived(at: now.addingTimeInterval(-3 * 3600)), details, now: now)
        XCTAssertEqual(text, "Checked in at Prairie Foods DC, Aurora, IL 60505 at \(time(now.addingTimeInterval(-3 * 3600))) for pickup. On detention since \(time(now.addingTimeInterval(-600))).")
    }

    func testLinks() {
        XCTAssertEqual(CheckCall.callURL("(312) 555-0142")?.absoluteString, "tel:3125550142")
        XCTAssertEqual(CheckCall.callURL("+1 312 555 0142")?.absoluteString, "tel:+13125550142")
        XCTAssertNil(CheckCall.callURL("ext 12"))
        XCTAssertEqual(CheckCall.textURL("312-555-0142", body: "ETA 3 PM & loaded")?.absoluteString,
                       "sms:3125550142&body=ETA%203%20PM%20%26%20loaded")
        let mail = CheckCall.emailURL(" ap@broker.example ", subject: "Load #1", body: "Hi")
        XCTAssertEqual(mail?.scheme, "mailto")
        XCTAssertTrue(mail?.absoluteString.hasPrefix("mailto:ap@broker.example?subject=Load%20%231") ?? false)
        XCTAssertNil(CheckCall.emailURL("not an email", subject: "", body: ""))
    }
}

final class RateConContactTests: XCTestCase {
    func testBrokerPhoneAndBillingEmail() {
        let text = """
        Heartland Brokerage LLC
        200 W Madison St, Chicago, IL 60606
        Dispatch: (312) 555-0142   dispatch@heartlandbrokerage.example
        Load # HB48213
        Shipper
        Prairie Foods DC
        1200 Industrial Pkwy, Aurora, IL 60505
        Phone (630) 555-0199
        Consignee
        Badger Paper Co.
        5000 52nd St, Kenosha, WI 53144
        Total carrier pay $1,850.00
        Send invoices and PODs to billing@heartlandbrokerage.example
        """
        let confirmation = RateConParser.parse(text)
        XCTAssertEqual(confirmation.brokerPhone?.filter(\.isNumber), "3125550142")
        XCTAssertEqual(confirmation.brokerEmail, "billing@heartlandbrokerage.example")
    }

    func testNoBillingLineTakesTheBrokersOwn() {
        let lines = ["Great Lakes Freight", "Questions? ap@greatlakesfreight.example", "Pick up", "Shipper: x@shipper.example"]
        XCTAssertEqual(RateConParser.brokerEmail(in: lines, before: 2), "ap@greatlakesfreight.example")
        let other = ["Great Lakes Freight", "rep: dana@glf.example", "Pick up", "Shipper: x@shipper.example"]
        XCTAssertEqual(RateConParser.brokerEmail(in: other, before: 2), "dana@glf.example")
    }
}
