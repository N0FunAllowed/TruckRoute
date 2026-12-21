import CoreGraphics
import PDFKit
import XCTest
@testable import TruckRoute

final class SpokenSummaryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stop(
        _ kind: TripSnapshot.Stop.Kind,
        leaveBy: Double? = nil,
        arrival: Double? = nil,
        deadline: Double? = nil,
        isLate: Bool = false,
        isEnRoute: Bool = false,
        arrivedAt: Double? = nil,
        detention: Double? = nil
    ) -> TripSnapshot.Stop {
        func at(_ hours: Double?) -> Date? { hours.map { now.addingTimeInterval($0 * 3600) } }
        return TripSnapshot.Stop(
            kind: kind, name: "Prairie Foods DC", address: "Aurora, IL", loadReference: nil,
            latitude: 0, longitude: 0, leaveBy: at(leaveBy), arrival: at(arrival), opens: nil,
            deadline: at(deadline), isLate: isLate, isEnRoute: isEnRoute,
            arrivedAt: at(arrivedAt), detentionStartsAt: at(detention)
        )
    }

    func testNothingPlannedYet() {
        XCTAssertTrue(TripSnapshot.spokenSummary(nil, now: now).contains("no trip planned"))
    }

    func testTripDone() {
        XCTAssertTrue(TripSnapshot.spokenSummary(TripSnapshot(isFinished: true), now: now).contains("No stops left"))
        XCTAssertTrue(TripSnapshot.spokenSummary(TripSnapshot(), now: now).contains("No stops left"))
    }

    func testNextStopSaysWhenToLeave() {
        let snapshot = TripSnapshot(next: stop(.pickup, leaveBy: 0.5, arrival: 1.5), stopsLeft: 3)
        let sentence = TripSnapshot.spokenSummary(snapshot, now: now)
        XCTAssertTrue(sentence.hasPrefix("Next, pick up at Prairie Foods DC."), sentence)
        XCTAssertTrue(sentence.contains("Leave by"), sentence)
        XCTAssertTrue(sentence.contains("to get there about"), sentence)
    }

    func testAPastLeaveTimeIsntReadAsStillToCome() {
        let snapshot = TripSnapshot(next: stop(.dropoff, leaveBy: -0.5, arrival: 1))
        let sentence = TripSnapshot.spokenSummary(snapshot, now: now)
        XCTAssertFalse(sentence.contains("Leave by"), sentence)
        XCTAssertTrue(sentence.contains("should be on your way"), sentence)
    }

    func testOnTheWayLateSaysSo() {
        let snapshot = TripSnapshot(next: stop(.dropoff, arrival: 2, deadline: 1, isLate: true, isEnRoute: true))
        let sentence = TripSnapshot.spokenSummary(snapshot, now: now)
        XCTAssertTrue(sentence.contains("You'll get there about"), sentence)
        XCTAssertTrue(sentence.contains("cutoff"), sentence)
    }

    func testAtTheDockSaysWhenFreeTimeEndsAndWhatsNext() {
        var after = stop(.dropoff)
        after.name = "Badger Paper Co."
        let snapshot = TripSnapshot(next: stop(.pickup, arrivedAt: -0.5, detention: 1.5), later: [after])
        let sentence = TripSnapshot.spokenSummary(snapshot, now: now)
        XCTAssertTrue(sentence.hasPrefix("You're at Prairie Foods DC"), sentence)
        XCTAssertTrue(sentence.contains("Free time runs out"), sentence)
        XCTAssertTrue(sentence.contains("drop off at Badger Paper Co."), sentence)
    }

    func testOnDetentionSaysSo() {
        let snapshot = TripSnapshot(next: stop(.dropoff, arrivedAt: -3, detention: -1))
        XCTAssertTrue(TripSnapshot.spokenSummary(snapshot, now: now).contains("on detention"))
    }
}

final class InvoiceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func load() -> Load {
        let load = Load(
            reference: "Heartland Brokerage",
            pickup: Place(name: "Prairie Foods DC", address: "Aurora, IL"),
            dropoff: Place(name: "Badger Paper Co.", address: "Kenosha, WI"),
            pickupDate: start,
            rate: 1850,
            extraCost: 120
        )
        load.loadNumber = "HB-2231"
        // 3.5 hours at the pickup from the appointment: 1.5 past free time.
        load.arrivedAtPickup = start
        load.leftPickup = start.addingTimeInterval(3.5 * 3600)
        return load
    }

    private let policy = DetentionPolicy(freeTime: 2 * 3600, ratePerHour: 50)

    func testLinesCoverLineHaulDetentionAndCosts() {
        let invoice = Invoice(load: load(), number: "1001", date: start, business: BusinessInfo(name: "Crivelli Trucking"),
                              policy: policy, includeDetention: true, includeExtraCosts: true)
        XCTAssertEqual(invoice.lines.map(\.amount), [1850, 75, 120])
        XCTAssertEqual(invoice.total, 2045)
        XCTAssertTrue(invoice.lines[1].description.hasPrefix("Detention at pickup, 1.5 h"))
    }

    func testDetentionAndCostsCanBeLeftOff() {
        let invoice = Invoice(load: load(), number: "1001", date: start, business: BusinessInfo(),
                              policy: policy, includeDetention: false, includeExtraCosts: false)
        XCTAssertEqual(invoice.lines.map(\.description), ["Line haul"])
    }

    func testNoRateMeansNoDetentionCharge() {
        let invoice = Invoice(load: load(), number: "1001", date: start, business: BusinessInfo(),
                              policy: DetentionPolicy(freeTime: 2 * 3600, ratePerHour: nil))
        XCTAssertEqual(invoice.lines.count, 1)
    }

    func testDueDateFollowsNetTerms() throws {
        var business = BusinessInfo()
        business.paymentTerms = "Net 15"
        let invoice = Invoice(load: load(), number: "1", date: start, business: business, policy: policy)
        XCTAssertEqual(try XCTUnwrap(invoice.dueDate).timeIntervalSince(start), 15 * 86_400, accuracy: 3600)
        business.paymentTerms = "Quick pay"
        XCTAssertNil(Invoice(load: load(), number: "1", date: start, business: business, policy: policy).dueDate)
    }

    func testTheRenderedPDFReadsBack() throws {
        let invoice = Invoice(load: load(), number: "1042", date: start, business: BusinessInfo(name: "Crivelli Trucking"),
                              policy: policy, includeExtraCosts: true)
        let document = try XCTUnwrap(PDFDocument(data: InvoiceRenderer.render(invoice)))
        let text = try XCTUnwrap(document.string)
        for expected in ["INVOICE", "1042", "Crivelli Trucking", "Heartland Brokerage", "HB-2231",
                         "Prairie Foods DC", "Badger Paper Co.", "Line haul", "Detention at pickup"] {
            XCTAssertTrue(text.contains(expected), "Missing \(expected)")
        }
    }

    func testInvoiceNumbersCountUp() {
        let defaults = UserDefaults(suiteName: "InvoiceTests-\(UUID())")!
        XCTAssertEqual(BusinessInfo.takeInvoiceNumber(defaults), "1001")
        XCTAssertEqual(BusinessInfo.takeInvoiceNumber(defaults), "1002")
        // Another phone already used 1002 to 1010.
        XCTAssertEqual(BusinessInfo.takeInvoiceNumber(after: ["1002", "1010", "INV-7"], defaults), "1011")
        XCTAssertEqual(BusinessInfo.takeInvoiceNumber(defaults), "1012")
    }
}

final class TextRecognizerRowTests: XCTestCase {
    /// Vision counts y from the bottom; a label and its value in two columns
    /// of one row come out as one line.
    func testPiecesOnOneRowAreJoinedLeftToRight() {
        let rows = TextRecognizer.rows([
            (CGRect(x: 0.6, y: 0.80, width: 0.2, height: 0.02), "$1,850.00"),
            (CGRect(x: 0.1, y: 0.805, width: 0.2, height: 0.02), "Rate:"),
            (CGRect(x: 0.1, y: 0.90, width: 0.4, height: 0.02), "RATE CONFIRMATION"),
            (CGRect(x: 0.1, y: 0.70, width: 0.3, height: 0.02), "Pickup"),
        ])
        XCTAssertEqual(rows, ["RATE CONFIRMATION", "Rate:  $1,850.00", "Pickup"])
    }
}

final class HistoryWeekStartTests: XCTestCase {
    func testWeeksKnowWhereTheyStart() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9))!
        let weeks = History.byWeek([HistoryEntry(customer: "A", pickupDate: wednesday, rate: 100)], calendar: calendar)
        XCTAssertEqual(weeks.first?.start, calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))
        XCTAssertNil(History.byCustomer([HistoryEntry(customer: "A", pickupDate: wednesday)]).first?.start)
    }
}

@MainActor
final class BoardLoadsTests: XCTestCase {
    /// A load delivered before the route was planned isn't on it, so it
    /// isn't on the board either; one that isn't delivered always is.
    func testTheBoardIsWhatsLeftPlusWhatWasPlanned() async {
        let planner = RoutePlanner(coordinateResolver: LoadCoordinateResolver { _ in .init(latitude: 0, longitude: 0) })
        let yard = Place(name: "Yard", address: "1 Dock Rd", isHomeBase: true)
        await planner.plan(loads: [], from: yard)

        let delivered = Load(reference: "Old")
        delivered.markDelivered()
        let open = Load(reference: "New")

        XCTAssertTrue(planner.boardLoads(from: [delivered]).isEmpty)
        XCTAssertFalse(planner.isStale(allLoads: [delivered], homeBase: yard, rules: DrivingRules.current()))
        XCTAssertEqual(planner.boardLoads(from: [delivered, open]).map(\.reference), ["New"])
        XCTAssertTrue(planner.isStale(allLoads: [delivered, open], homeBase: yard, rules: DrivingRules.current()))
    }

    func testMarkingDeliveredKeepsTheFirstTimeAndUndoClearsIt() {
        let load = Load()
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        load.markDelivered(at: first)
        load.markDelivered(at: first.addingTimeInterval(600))
        XCTAssertEqual(load.deliveredAt, first)
        load.markUndelivered()
        XCTAssertFalse(load.isDelivered)
        XCTAssertNil(load.deliveredAt)
    }
}

final class SnapshotAddressTests: XCTestCase {
    func testTheCountryIsDroppedForTheLockScreen() {
        var stop = TripSnapshot.Stop(kind: .pickup, name: "A", address: "Aurora, IL 60505, United States",
                                     latitude: 0, longitude: 0)
        XCTAssertEqual(stop.shortAddress, "Aurora, IL 60505")
        stop.address = "Toronto, ON M5V 2T6, Canada"
        XCTAssertEqual(stop.shortAddress, "Toronto, ON M5V 2T6")
        stop.address = "1200 Industrial Pkwy, Joliet"
        XCTAssertEqual(stop.shortAddress, "1200 Industrial Pkwy, Joliet")
        stop.address = "Canada"
        XCTAssertEqual(stop.shortAddress, "Canada")
    }
}
