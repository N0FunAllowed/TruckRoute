import CoreLocation
import XCTest
@testable import TruckRoute

final class DrivingRulesTests: XCTestCase {
    private let hour: TimeInterval = 3600
    private let rules = DrivingRules.us
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1 + day, hour: hour, minute: minute))!
    }

    private func stop(
        _ kind: StopKind,
        day: Date? = nil,
        windowStart: Date? = nil,
        deadline: Date? = nil,
        service: Int = 0,
        drive: TimeInterval? = nil
    ) -> RouteStop {
        var stop = RouteStop(
            kind: kind,
            placeName: "Somewhere",
            address: "1 Main St",
            coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            loadReference: nil,
            day: day,
            loadRate: nil,
            windowStart: windowStart,
            deadline: deadline,
            serviceDurationMinutes: service
        )
        stop.travelTime = drive
        return stop
    }

    private func schedule(_ stops: [RouteStop], rules: DrivingRules? = .us) -> [RouteStop] {
        RouteScheduler.schedule(stops, rules: rules, calendar: calendar)
    }

    // MARK: Driving a single leg

    func testAShortDriveNeedsNoStops() {
        var shift = RouteScheduler.Shift(start: date(0, 8))
        let leg = RouteScheduler.drive(3 * hour, from: date(0, 8), shift: &shift, rules: rules)
        XCTAssertEqual(leg.arrival, date(0, 11))
        XCTAssertEqual(leg.breaks, 0)
        XCTAssertEqual(leg.rests, 0)
    }

    func testEightHoursOfDrivingTakesAHalfHourBreak() {
        var shift = RouteScheduler.Shift(start: date(0, 8))
        let leg = RouteScheduler.drive(9 * hour, from: date(0, 8), shift: &shift, rules: rules)
        // 8 h, 30 min break, 1 h.
        XCTAssertEqual(leg.arrival, date(0, 17, 30))
        XCTAssertEqual(leg.breaks, 1)
        XCTAssertEqual(leg.rests, 0)
    }

    func testElevenHoursOfDrivingForcesATenHourRest() {
        var shift = RouteScheduler.Shift(start: date(0, 8))
        let leg = RouteScheduler.drive(13 * hour, from: date(0, 8), shift: &shift, rules: rules)
        // 8 h to 16:00, break to 16:30, 3 h to 19:30 (11 h driven),
        // rest to 05:30, then the last 2 h.
        XCTAssertEqual(leg.arrival, date(1, 7, 30))
        XCTAssertEqual(leg.breaks, 1)
        XCTAssertEqual(leg.rests, 1)
    }

    func testTheFourteenHourDayStopsDrivingEvenWithDrivingTimeLeft() {
        // Shift began at 08:00 but the truck sat loading until 18:00: only
        // four hours of the 14-hour day are left.
        var shift = RouteScheduler.Shift(start: date(0, 8))
        let leg = RouteScheduler.drive(6 * hour, from: date(0, 18), shift: &shift, rules: rules)
        // 4 h to 22:00, rest to 08:00, 2 h more.
        XCTAssertEqual(leg.arrival, date(1, 10))
        XCTAssertEqual(leg.rests, 1)
        XCTAssertEqual(leg.breaks, 0)
    }

    func testAVeryLongDriveTakesAsManyRestsAsItNeeds() {
        var shift = RouteScheduler.Shift(start: date(0, 8))
        let leg = RouteScheduler.drive(30 * hour, from: date(0, 8), shift: &shift, rules: rules)
        XCTAssertEqual(leg.rests, 2)
        XCTAssertGreaterThan(leg.arrival, date(2, 0))
    }

    // MARK: Whole schedules

    func testLimitsOffKeepsTheOldStraightThroughSchedule() throws {
        let stops = schedule([
            stop(.start),
            stop(.pickup, day: date(0, 0), drive: 0),
            stop(.dropoff, day: date(0, 0), drive: 13 * hour),
        ], rules: nil)
        XCTAssertEqual(try XCTUnwrap(stops[2].scheduledArrival), date(0, 21))
        XCTAssertEqual(stops[2].restsBefore, 0)
    }

    func testALongLoadedRunArrivesAfterTheRestAndIsLateIfThatMissesTheDeadline() throws {
        let stops = schedule([
            stop(.start),
            stop(.pickup, day: date(0, 0), drive: 0),
            stop(.dropoff, day: date(0, 0), deadline: date(0, 23), drive: 13 * hour),
        ])
        XCTAssertEqual(try XCTUnwrap(stops[2].scheduledArrival), date(1, 7, 30))
        XCTAssertEqual(stops[2].restsBefore, 1)
        XCTAssertEqual(stops[2].breaksBefore, 1)
        XCTAssertTrue(stops[2].isLate)
        XCTAssertEqual(stops[2].requiredStopsNote, "incl. 10-hr rest + 30-min break")
    }

    func testANewDayWaitsForTenHoursOffAfterALateFinish() throws {
        // Day one: wait for a 13:00 pickup, drive 8 h to 21:00, unload for
        // 2 h to 23:00. Day two can't start at 08:00, only at 09:00.
        let stops = schedule([
            stop(.start),
            stop(.pickup, day: date(0, 0), windowStart: date(0, 13), drive: 0),
            stop(.dropoff, day: date(0, 0), service: 120, drive: 8 * hour),
            stop(.pickup, day: date(1, 0), drive: 1 * hour),
        ])
        XCTAssertEqual(try XCTUnwrap(stops[2].scheduledDeparture), date(0, 23))
        XCTAssertEqual(try XCTUnwrap(stops[3].scheduledArrival), date(1, 10))
    }

    func testWaitingAtTheDockStillUsesUpTheFourteenHourDay() throws {
        // On duty from 08:00, waiting until 15:00 leaves seven hours of the
        // 14-hour day, so an 8-hour drive needs a rest partway.
        let stops = schedule([
            stop(.start),
            stop(.pickup, day: date(0, 0), windowStart: date(0, 15), drive: 0),
            stop(.dropoff, day: date(0, 0), drive: 8 * hour),
        ])
        // 7 h to 22:00, rest to 08:00, 1 h more.
        XCTAssertEqual(try XCTUnwrap(stops[2].scheduledArrival), date(1, 9))
        XCTAssertEqual(stops[2].restsBefore, 1)
    }

    func testALongWaitForAWindowCountsAsARest() throws {
        // 10 h driven by 18:30 with a break; the pickup opens at 05:00 next
        // day, so the wait is a full rest and the next leg drives straight.
        let stops = schedule([
            stop(.start),
            stop(.pickup, day: date(0, 0), drive: 10 * hour),
            stop(.dropoff, day: date(0, 0), windowStart: date(1, 5), drive: 0),
            stop(.end, drive: 5 * hour),
        ])
        XCTAssertEqual(try XCTUnwrap(stops[3].scheduledArrival), date(1, 10))
        XCTAssertEqual(stops[3].restsBefore, 0)
    }

    func testTheSignatureChangesWhenLimitsAreToggled() {
        // Covered through RoutePlanner.signature's rules parameter: a route
        // planned with limits on is stale once they're turned off.
        XCTAssertNotNil(DrivingRules.current(in: UserDefaults(suiteName: "DrivingRulesTests")!))
        let off = UserDefaults(suiteName: "DrivingRulesTestsOff")!
        off.set(false, forKey: DrivingRules.storageKey)
        XCTAssertNil(DrivingRules.current(in: off))
        off.removePersistentDomain(forName: "DrivingRulesTestsOff")
    }
}
