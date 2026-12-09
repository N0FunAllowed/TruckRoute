import XCTest
@testable import TruckRoute

final class HistoryTests: XCTestCase {
    private let mile = DistanceUnit.miles.metersPerUnit
    private let costs = OperatingCosts.fromPerUnit(1.5, unit: .miles)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2 // Monday
        return calendar
    }

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 9))!
    }

    private func entry(
        _ customer: String,
        on date: Int,
        rate: Double?,
        miles: Double?,
        loaded: Double? = nil,
        extra: Double? = nil
    ) -> HistoryEntry {
        HistoryEntry(
            customer: customer,
            pickupDate: day(date),
            rate: rate,
            extraCost: extra,
            distance: miles.map { $0 * mile },
            loadedDistance: (loaded ?? miles).map { $0 * mile }
        )
    }

    func testLoadsGroupIntoWeeksNewestFirst() {
        // Dec 7 2026 is a Monday.
        let weeks = History.byWeek([
            entry("A", on: 7, rate: 100, miles: 10),
            entry("B", on: 13, rate: 100, miles: 10),
            entry("C", on: 14, rate: 100, miles: 10),
        ], calendar: calendar)
        XCTAssertEqual(weeks.map(\.loadCount), [1, 2])
    }

    func testCustomersMatchIgnoringCaseAndRankByPay() {
        let customers = History.byCustomer([
            entry("Acme", on: 7, rate: 100, miles: 10),
            entry("acme", on: 8, rate: 300, miles: 10),
            entry("Bolt", on: 8, rate: 350, miles: 10),
            entry("", on: 9, rate: 50, miles: 10),
        ])
        XCTAssertEqual(customers.map(\.title), ["Acme", "Bolt", "No reference"])
        XCTAssertEqual(customers[0].pay, 400, accuracy: 0.01)
    }

    func testRateIsPayOverEveryMileEmptyIncluded() throws {
        let week = HistoryTotals(id: "w", title: "w", entries: [
            entry("A", on: 7, rate: 1_000, miles: 400, loaded: 300),
            entry("B", on: 8, rate: 600, miles: 400, loaded: 350),
        ])
        XCTAssertEqual(week.distance / mile, 800, accuracy: 0.01)
        XCTAssertEqual(week.emptyDistance / mile, 150, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(week.rate(per: .miles)), 2.0, accuracy: 0.001)
    }

    func testProfitTakesOffMileageAndExtras() throws {
        let week = HistoryTotals(id: "w", title: "w", entries: [
            entry("A", on: 7, rate: 1_000, miles: 400, extra: 40),
        ])
        // 1,000 − 40 − 400 × 1.50
        XCTAssertEqual(try XCTUnwrap(week.profit(costs)), 360, accuracy: 0.01)
        // Extras alone still give a profit, as they do on the route.
        XCTAssertEqual(try XCTUnwrap(week.profit(.none)), 960, accuracy: 0.01)
        // With no costs of any kind there's nothing to say beyond pay.
        let plain = HistoryTotals(id: "p", title: "p", entries: [entry("A", on: 7, rate: 1_000, miles: 400)])
        XCTAssertNil(plain.profit(.none))
    }

    func testLoadsWithoutMilesCountInPayButNotInRateOrProfit() throws {
        let week = HistoryTotals(id: "w", title: "w", entries: [
            entry("A", on: 7, rate: 1_000, miles: 500),
            entry("Old", on: 8, rate: 2_000, miles: nil),
        ])
        XCTAssertEqual(week.pay, 3_000, accuracy: 0.01)
        XCTAssertEqual(week.unmeasuredCount, 1)
        XCTAssertEqual(try XCTUnwrap(week.rate(per: .miles)), 2.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(week.profit(costs)), 250, accuracy: 0.01)
    }

    func testUnpaidLoadsDontDragTheRateDown() throws {
        let week = HistoryTotals(id: "w", title: "w", entries: [
            entry("A", on: 7, rate: 1_000, miles: 500),
            entry("Unpriced", on: 8, rate: nil, miles: 500),
        ])
        XCTAssertEqual(try XCTUnwrap(week.rate(per: .miles)), 2.0, accuracy: 0.001)
    }

    func testUnpaidAddsUpOnlyLoadsNotYetPaid() {
        var paid = entry("A", on: 7, rate: 1_000, miles: 100)
        paid.isPaid = true
        let week = HistoryTotals(id: "w", title: "w", entries: [
            paid,
            entry("B", on: 8, rate: 600, miles: 100),
            entry("C", on: 9, rate: 250, miles: 100),
        ])
        XCTAssertEqual(week.unpaid, 850, accuracy: 0.01)
        XCTAssertEqual(week.pay, 1_850, accuracy: 0.01)
    }
}
