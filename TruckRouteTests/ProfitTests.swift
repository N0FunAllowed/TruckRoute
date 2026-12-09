import CoreLocation
import XCTest
@testable import TruckRoute

final class ProfitTests: XCTestCase {
    private let mile = DistanceUnit.miles.metersPerUnit
    /// $1.50 a mile.
    private let costs = OperatingCosts.fromPerUnit(1.5, unit: .miles)

    /// 10 empty miles to the pickup, 100 loaded, 50 empty home. Pays $1,000.
    private func route(rate: Double? = 1_000, extra: Double? = nil) -> PlannedRoute {
        var pickup = stop(.pickup, rate: rate, extra: extra)
        pickup.distance = 10 * mile
        var dropoff = stop(.dropoff, rate: rate, extra: extra)
        dropoff.distance = 100 * mile
        dropoff.allMiles = 110 * mile
        var home = stop(.end)
        home.distance = 50 * mile
        return PlannedRoute(stops: [stop(.start), pickup, dropoff, home])
    }

    private func stop(_ kind: StopKind, rate: Double? = nil, extra: Double? = nil) -> RouteStop {
        RouteStop(
            kind: kind,
            placeName: "Somewhere",
            address: "1 Main St",
            coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            loadReference: nil,
            day: nil,
            loadRate: rate,
            loadExtraCost: extra
        )
    }

    func testTheCostPerMileSurvivesSwitchingUnits() {
        XCTAssertEqual(costs.perUnit(.miles), 1.5, accuracy: 0.0001)
        XCTAssertEqual(costs.perUnit(.kilometers), 1.5 / 1.609344, accuracy: 0.0001)
    }

    func testALoadsProfitChargesItsEmptyRunToo() throws {
        let dropoff = route().stops[2]
        // 1,000 − 110 mi × 1.50
        XCTAssertEqual(try XCTUnwrap(dropoff.profit(costs)), 835, accuracy: 0.01)
    }

    func testALoadsExtrasComeOffItsProfit() throws {
        let dropoff = route(extra: 60).stops[2]
        XCTAssertEqual(try XCTUnwrap(dropoff.profit(costs)), 775, accuracy: 0.01)
    }

    func testExtrasAloneStillGiveAProfitWithoutAPerMileCost() throws {
        let dropoff = route(extra: 60).stops[2]
        XCTAssertEqual(try XCTUnwrap(dropoff.profit(.none)), 940, accuracy: 0.01)
    }

    func testNoCostsMeansNoProfitLineAtAll() {
        XCTAssertNil(route().stops[2].profit(.none))
        XCTAssertNil(route().profit(.none))
    }

    func testAnUnmeasuredLegHidesTheProfitRatherThanOverstatingIt() {
        var dropoff = route().stops[2]
        dropoff.allMiles = nil
        XCTAssertNil(dropoff.profit(costs))
    }

    func testOnlyDropOffsCarryAProfit() {
        XCTAssertNil(route().stops[1].profit(costs))
    }

    func testTheWeeksCostsAddUp() throws {
        let week = route(extra: 60)
        // 160 mi × 1.50 = 240, plus 60 extra
        XCTAssertEqual(try XCTUnwrap(week.mileageCost(costs)), 240, accuracy: 0.01)
        XCTAssertEqual(week.totalCosts(costs), 300, accuracy: 0.01)
        let profit = try XCTUnwrap(week.profit(costs))
        XCTAssertEqual(profit, 700, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(week.totalRate) - week.totalCosts(costs), profit, accuracy: 0.01)
    }

    func testTheWeekIncludesTheRunHomeThatNoLoadCarries() throws {
        let week = route()
        let loadProfit = try XCTUnwrap(week.stops[2].profit(costs))
        let weekProfit = try XCTUnwrap(week.profit(costs))
        // The 50-mile run home at 1.50.
        XCTAssertEqual(loadProfit - weekProfit, 75, accuracy: 0.01)
    }

    func testEmptyMilesCostIsTheDeadheadPricedOut() throws {
        // 60 empty miles × 1.50
        XCTAssertEqual(try XCTUnwrap(route().emptyMilesCost(costs)), 90, accuracy: 0.01)
    }

    func testProfitPerMileIsOverEveryMile() throws {
        XCTAssertEqual(try XCTUnwrap(route().profit(per: .miles, costs: costs)), 760.0 / 160.0, accuracy: 0.001)
    }

    func testNoPayMeansNoProfitEvenWithCosts() {
        XCTAssertNil(route(rate: nil).profit(costs))
    }

    func testFuelInMilesIsPricePerGallonOverMilesPerGallon() throws {
        // $4.20 a gallon at 6 mpg is $0.70 a mile, plus $0.80 of the rest.
        let cost = try XCTUnwrap(OperatingCosts.perUnit(fuelPrice: 4.2, economy: 6, otherPerUnit: 0.8, unit: .miles))
        XCTAssertEqual(cost, 1.5, accuracy: 0.0001)
    }

    func testFuelInKilometresUsesLitresPerHundred() throws {
        // €1.80 a litre at 35 L/100 km is €0.63 a km.
        let cost = try XCTUnwrap(OperatingCosts.perUnit(fuelPrice: 1.8, economy: 35, otherPerUnit: 0, unit: .kilometers))
        XCTAssertEqual(cost, 0.63, accuracy: 0.0001)
    }

    func testZeroEconomyGivesNoAnswerRatherThanInfinity() {
        XCTAssertNil(OperatingCosts.perUnit(fuelPrice: 4, economy: 0, otherPerUnit: 0, unit: .miles))
    }
}
