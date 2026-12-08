import CoreLocation
import XCTest
@testable import TruckRoute

final class LoadComparisonTests: XCTestCase {
    private let mile = DistanceUnit.miles.metersPerUnit
    private let costs = OperatingCosts.fromPerUnit(1.5, unit: .miles)

    private func stop(_ kind: StopKind, miles: Double?, rate: Double? = nil, extra: Double? = nil) -> RouteStop {
        var stop = RouteStop(
            kind: kind,
            placeName: "Somewhere",
            address: "1 Main St",
            coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            loadReference: nil,
            day: nil,
            loadRate: rate,
            loadExtraCost: extra
        )
        stop.distance = miles.map { $0 * mile }
        stop.travelTime = miles.map { $0 * 60 }
        return stop
    }

    /// One $1,000 load: 10 empty, 100 loaded, 50 home.
    private var oneLoad: PlannedRoute {
        PlannedRoute(stops: [
            stop(.start, miles: nil),
            stop(.pickup, miles: 10, rate: 1_000),
            stop(.dropoff, miles: 100, rate: 1_000),
            stop(.end, miles: 50),
        ])
    }

    /// The same, then a $300 load that needs 40 empty miles to reach, runs 60
    /// loaded and leaves the truck 70 from home instead of 50.
    private func twoLoads(secondExtra: Double? = nil) -> PlannedRoute {
        PlannedRoute(stops: [
            stop(.start, miles: nil),
            stop(.pickup, miles: 10, rate: 1_000),
            stop(.dropoff, miles: 100, rate: 1_000),
            stop(.pickup, miles: 40, rate: 300, extra: secondExtra),
            stop(.dropoff, miles: 60, rate: 300, extra: secondExtra),
            stop(.end, miles: 70),
        ])
    }

    func testTheDifferenceCountsTheDetourNotJustTheLoadedMiles() {
        let comparison = LoadComparison(without: oneLoad, with: twoLoads())
        // 280 − 160
        XCTAssertEqual(comparison.addedDistance / mile, 120, accuracy: 0.001)
        // (10 + 40 + 70) − (10 + 50)
        XCTAssertEqual(comparison.addedEmptyDistance / mile, 60, accuracy: 0.001)
        XCTAssertEqual(comparison.addedPay, 300, accuracy: 0.001)
    }

    func testAddedProfitIsTheExtraPayLessTheExtraMilesCost() throws {
        let comparison = LoadComparison(without: oneLoad, with: twoLoads())
        // 300 − 120 mi × 1.50
        XCTAssertEqual(try XCTUnwrap(comparison.addedProfit(costs)), 120, accuracy: 0.01)
    }

    func testTheLoadsOwnExtrasComeOffToo() throws {
        let comparison = LoadComparison(without: oneLoad, with: twoLoads(secondExtra: 150))
        XCTAssertEqual(try XCTUnwrap(comparison.addedProfit(costs)), -30, accuracy: 0.01)
    }

    func testAddedRateIsTheExtraPayOverTheExtraMiles() throws {
        let comparison = LoadComparison(without: oneLoad, with: twoLoads())
        XCTAssertEqual(try XCTUnwrap(comparison.addedRate(per: .miles)), 2.5, accuracy: 0.001)
    }

    func testAnEmptyDayCountsAsNothingBefore() throws {
        let comparison = LoadComparison(without: PlannedRoute(), with: oneLoad)
        XCTAssertEqual(comparison.addedPay, 1_000, accuracy: 0.001)
        // 1,000 − 160 × 1.50
        XCTAssertEqual(try XCTUnwrap(comparison.addedProfit(costs)), 760, accuracy: 0.01)
    }

    func testNoCostsMeansNoProfitVerdict() {
        XCTAssertNil(LoadComparison(without: oneLoad, with: twoLoads()).addedProfit(.none))
    }

    func testAnUnmeasuredLegMakesTheComparisonIncomplete() {
        var with = twoLoads()
        with.stops[3].distance = nil
        XCTAssertFalse(LoadComparison(without: oneLoad, with: with).isComplete)
        XCTAssertTrue(LoadComparison(without: oneLoad, with: twoLoads()).isComplete)
    }

    func testALoadThatFillsAnEmptyLegAddsNoMilesAndNoRate() {
        // The truck was going to drive that way empty anyway.
        let without = PlannedRoute(stops: [
            stop(.start, miles: nil),
            stop(.pickup, miles: 10, rate: 1_000),
            stop(.dropoff, miles: 100, rate: 1_000),
            stop(.end, miles: 100),
        ])
        let with = PlannedRoute(stops: [
            stop(.start, miles: nil),
            stop(.pickup, miles: 10, rate: 1_000),
            stop(.dropoff, miles: 100, rate: 1_000),
            stop(.pickup, miles: 0, rate: 400),
            stop(.dropoff, miles: 100, rate: 400),
            stop(.end, miles: 0),
        ])
        let comparison = LoadComparison(without: without, with: with)
        XCTAssertEqual(comparison.addedDistance, 0, accuracy: 0.001)
        XCTAssertEqual(comparison.addedEmptyDistance / mile, -100, accuracy: 0.001)
        XCTAssertNil(comparison.addedRate(per: .miles))
        XCTAssertEqual(try XCTUnwrap(comparison.addedProfit(costs)), 400, accuracy: 0.01)
    }
}
