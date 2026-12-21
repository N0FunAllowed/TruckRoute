import CoreLocation
import MapKit
import SwiftData
import XCTest
@testable import TruckRoute

/// A drive due east along the 40th parallel, with a made-up map where the
/// state depends only on longitude.
private func east(from west: Double, to east: Double, points: Int = 60) -> [CLLocationCoordinate2D] {
    (0..<points).map { index in
        CLLocationCoordinate2D(latitude: 40, longitude: west + (east - west) * Double(index) / Double(points - 1))
    }
}

private func length(_ path: [CLLocationCoordinate2D]) -> Double {
    zip(path, path.dropFirst()).reduce(0) { total, pair in
        total + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
            .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
    }
}

/// Along the parallel from one longitude to another.
private func span(_ west: Double, _ eastLongitude: Double) -> Double {
    length(east(from: west, to: eastLongitude, points: 200))
}

final class StateMileageTests: XCTestCase {
    func testOneStateGetsTheWholeMeasuredDistance() async throws {
        let miles = try await StateMileage.distances(along: east(from: -90, to: -89), measuredDistance: 90_000) { _ in "IL" }
        XCTAssertEqual(miles.count, 1)
        XCTAssertEqual(try XCTUnwrap(miles["IL"]), 90_000, accuracy: 0.5)
    }

    func testABorderIsPinnedDownToWithinThePrecision() async throws {
        let path = east(from: -90, to: -86)
        let miles = try await StateMileage.distances(along: path, measuredDistance: nil) {
            $0.longitude < -87.5 ? "IL" : "IN"
        }
        XCTAssertEqual(Set(miles.keys), ["IL", "IN"])
        XCTAssertEqual(try XCTUnwrap(miles["IL"]), span(-90, -87.5), accuracy: StateMileage.precision)
        XCTAssertEqual(miles.values.reduce(0, +), length(path), accuracy: 1)
    }

    /// The stored path is thinned and reads short; the split is applied to
    /// the drive's measured length instead.
    func testMilesAreScaledToTheMeasuredDistance() async throws {
        let path = east(from: -90, to: -86)
        let measured = length(path) * 1.1
        let miles = try await StateMileage.distances(along: path, measuredDistance: measured) {
            $0.longitude < -87.5 ? "IL" : "IN"
        }
        XCTAssertEqual(miles.values.reduce(0, +), measured, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(miles["IL"]), span(-90, -87.5) * 1.1, accuracy: StateMileage.precision * 1.1)
    }

    func testAStateCrossedInTheMiddleIsCounted() async throws {
        let path = east(from: -89, to: -86)
        let miles = try await StateMileage.distances(along: path, measuredDistance: nil) {
            $0.longitude < -88 ? "IL" : $0.longitude < -87.5 ? "IN" : "OH"
        }
        XCTAssertEqual(Set(miles.keys), ["IL", "IN", "OH"])
        XCTAssertEqual(try XCTUnwrap(miles["IN"]), span(-88, -87.5), accuracy: StateMileage.precision * 2)
    }

    /// A bridge over a lake has no address; it's still in the state around it.
    func testPointsWithNoAnswerTakeTheirNeighbours() async throws {
        let path = east(from: -90, to: -88)
        let miles = try await StateMileage.distances(along: path, measuredDistance: nil) {
            (-89.3 ... -88.9).contains($0.longitude) ? nil : "IL"
        }
        XCTAssertEqual(Set(miles.keys), ["IL"])
        XCTAssertEqual(try XCTUnwrap(miles["IL"]), length(path), accuracy: 1)
    }

    func testAFailedLookupStopsTheWholeDrive() async {
        struct Offline: Error {}
        do {
            _ = try await StateMileage.distances(along: east(from: -90, to: -86), measuredDistance: nil) { _ in throw Offline() }
            XCTFail("Expected the drive to fail")
        } catch {
            XCTAssertTrue(error is Offline)
        }
    }

    /// Lookups are slow and rationed, so a 340 km drive over one border
    /// should take a couple of dozen at most.
    func testLookupsStayFew() async throws {
        final class Counter { var count = 0 }
        let counter = Counter()
        _ = try await StateMileage.distances(along: east(from: -90, to: -86), measuredDistance: nil) {
            counter.count += 1
            return $0.longitude < -87.5 ? "IL" : "IN"
        }
        XCTAssertLessThanOrEqual(counter.count, 22)
    }

    func testAnEmptyPathHasNoMiles() async throws {
        let miles = try await StateMileage.distances(along: [], measuredDistance: 1000) { _ in "IL" }
        XCTAssertTrue(miles.isEmpty)
    }
}

final class JurisdictionTests: XCTestCase {
    func testCodes() {
        XCTAssertEqual(Jurisdiction.code(administrativeArea: "IL", countryCode: "US"), "IL")
        XCTAssertEqual(Jurisdiction.code(administrativeArea: "Illinois", countryCode: "us"), "IL")
        XCTAssertEqual(Jurisdiction.code(administrativeArea: "Ontario", countryCode: "CA"), "ON")
        XCTAssertEqual(Jurisdiction.code(administrativeArea: "Jalisco", countryCode: "MX"), "MX")
        XCTAssertNil(Jurisdiction.code(administrativeArea: nil, countryCode: nil))
        XCTAssertEqual(Jurisdiction.name("WI"), "Wisconsin")
        XCTAssertEqual(Jurisdiction.name("MX"), "MX")
    }
}

final class StateMilesReportTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func day(_ month: Int, _ day: Int, _ year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testQuarters() {
        XCTAssertEqual(Quarter(containing: day(2, 10), calendar: calendar), Quarter(year: 2026, number: 1))
        XCTAssertEqual(Quarter(containing: day(3, 31), calendar: calendar), Quarter(year: 2026, number: 1))
        XCTAssertEqual(Quarter(containing: day(4, 1), calendar: calendar), Quarter(year: 2026, number: 2))
        XCTAssertEqual(Quarter(containing: day(12, 14), calendar: calendar).title, "Q4 2026")
        XCTAssertEqual(Quarter(year: 2026, number: 4).months, "Oct–Dec")
    }

    func testAQuarterAddsUpItsLoadsAndTheRunHome() {
        let entries = [
            StateMilesEntry(date: day(10, 5), miles: ["IL": 100_000, "WI": 50_000]),
            StateMilesEntry(date: day(11, 2), miles: ["IL": 20_000], homeRun: ["WI": 30_000]),
            StateMilesEntry(date: day(12, 1), miles: [:]),
            StateMilesEntry(date: day(9, 30), miles: ["IN": 999_000]),
        ]
        let report = StateMilesReport(quarter: Quarter(year: 2026, number: 4), entries: entries, calendar: calendar)
        XCTAssertEqual(report.rows.map(\.code), ["IL", "WI"])
        XCTAssertEqual(report.rows.map(\.distance), [120_000, 80_000])
        XCTAssertEqual(report.total, 200_000)
        XCTAssertEqual(report.loadCount, 3)
        XCTAssertEqual(report.missingCount, 1)
    }

    func testCSVHasMilesAndKilometres() {
        let report = StateMilesReport(
            quarter: Quarter(year: 2026, number: 4),
            entries: [StateMilesEntry(date: day(10, 5), miles: ["IL": 160_934.4])],
            calendar: calendar
        )
        XCTAssertEqual(report.csv(), """
        Quarter,Jurisdiction,Name,Miles,Kilometers,Taxable Gallons,Tax-Paid Gallons,Net Taxable Gallons,Taxable Litres,Tax-Paid Litres,Net Taxable Litres\r
        Q4 2026,IL,Illinois,100,161,,0,,,0,\r
        Q4 2026,,Total,100,161,,0,,,0,\r

        """)
    }

    func testCSVWithFuelHasGallonsAndLitres() {
        let report = StateMilesReport(
            quarter: Quarter(year: 2026, number: 4),
            entries: [StateMilesEntry(date: day(10, 5), miles: ["IL": 160_934.4])],
            fuel: [FuelEntry(date: day(10, 5), litres: 20 * FuelVolume.litresPerGallon, jurisdiction: "IL")],
            calendar: calendar
        )
        XCTAssertEqual(report.csv(), """
        Quarter,Jurisdiction,Name,Miles,Kilometers,Taxable Gallons,Tax-Paid Gallons,Net Taxable Gallons,Taxable Litres,Tax-Paid Litres,Net Taxable Litres\r
        Q4 2026,IL,Illinois,100,161,20,20,0,76,76,0\r
        Q4 2026,,Total,100,161,20,20,0,76,76,0\r

        """)
    }

    func testFuelIsSplitByTheQuartersAverage() {
        let mile = 1609.344, gallon = FuelVolume.litresPerGallon
        let report = StateMilesReport(
            quarter: Quarter(year: 2026, number: 4),
            entries: [StateMilesEntry(date: day(10, 5), miles: ["IL": 600 * mile, "WI": 400 * mile])],
            fuel: [
                FuelEntry(date: day(10, 4), litres: 100 * gallon, jurisdiction: "IL"),
                FuelEntry(date: day(10, 6), litres: 50 * gallon, jurisdiction: "wi "),
                FuelEntry(date: day(11, 1), litres: 10 * gallon, jurisdiction: "IN"),
                FuelEntry(date: day(9, 30), litres: 500, jurisdiction: "IL"),
                FuelEntry(date: day(11, 2), litres: 5 * gallon, jurisdiction: ""),
            ],
            calendar: calendar
        )
        XCTAssertEqual(report.rows.map(\.code), ["IL", "WI", "IN"])
        XCTAssertEqual(report.fuelCount, 4)
        XCTAssertEqual(report.unplacedFuel / gallon, 5, accuracy: 0.001)
        XCTAssertEqual(report.totalFuel / gallon, 165, accuracy: 0.001)
        // 1,000 miles on 165 gallons.
        let mpg = FuelVolume.economy(distance: report.total, litres: report.totalFuel, in: .miles)!
        XCTAssertEqual(mpg, 1000.0 / 165, accuracy: 0.0001)
        let il = report.rows[0], wi = report.rows[1], indiana = report.rows[2]
        XCTAssertEqual(report.fuelUsed(il)! / gallon, 600 / mpg, accuracy: 0.001)
        XCTAssertEqual((report.fuelUsed(wi)! - wi.fuelBought) / gallon, 400 / mpg - 50, accuracy: 0.001)
        XCTAssertEqual((report.fuelUsed(indiana)! - indiana.fuelBought) / gallon, -10, accuracy: 0.001)
    }

    func testNoFuelMeansNoEconomy() {
        let report = StateMilesReport(
            quarter: Quarter(year: 2026, number: 4),
            entries: [StateMilesEntry(date: day(10, 5), miles: ["IL": 100_000])],
            calendar: calendar
        )
        XCTAssertNil(report.economy)
        XCTAssertNil(report.fuelUsed(report.rows[0]))
    }

    func testAQuarterWithOnlyFuelIsOffered() {
        let quarters = StateMilesReport.quarters(
            for: [], fuel: [FuelEntry(date: day(5, 1), litres: 100, jurisdiction: "IL")],
            now: day(12, 14), calendar: calendar
        )
        XCTAssertEqual(quarters.map(\.title), ["Q4 2026", "Q2 2026"])
    }

    func testQuartersOfferedAreNewestFirstAndIncludeThisOne() {
        let entries = [
            StateMilesEntry(date: day(2, 1), miles: [:]),
            StateMilesEntry(date: day(3, 1), miles: [:]),
            StateMilesEntry(date: day(8, 1), miles: [:]),
        ]
        let quarters = StateMilesReport.quarters(for: entries, now: day(12, 14), calendar: calendar)
        XCTAssertEqual(quarters.map(\.title), ["Q4 2026", "Q3 2026", "Q1 2026"])
    }
}

@MainActor
final class StateMilesRecorderTests: XCTestCase {
    private func stop(_ kind: StopKind, _ longitude: Double, load: Load? = nil, from previous: Double? = nil) -> RouteStop {
        var stop = RouteStop(
            kind: kind,
            placeName: "\(kind)",
            address: "",
            coordinate: CLLocationCoordinate2D(latitude: 40, longitude: longitude),
            loadReference: load?.reference,
            day: nil,
            loadRate: nil
        )
        stop.loadID = load.map(ObjectIdentifier.init)
        if let previous {
            let path = east(from: previous, to: longitude)
            stop.polyline = MKPolyline(coordinates: path, count: path.count)
            stop.distance = length(path)
        }
        return stop
    }

    /// West of -88 is Illinois, east of it Indiana.
    private let map: StateMileage.Lookup = { $0.longitude < -88 ? "IL" : "IN" }

    func testALoadGetsItsEmptyAndLoadedMilesAndTheLastOneTheRunHome() async throws {
        let container = try ModelContainer(
            for: Load.self, Place.self, LoadDocument.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let first = Load(reference: "A")
        let last = Load(reference: "B")
        last.homeRunStateMiles = ["XX": 1]
        first.homeRunStateMiles = ["XX": 1]
        container.mainContext.insert(first)
        container.mainContext.insert(last)

        // Yard at -90; A from -89.5 to -87; B from -87.5 to -86.5; home.
        let route = PlannedRoute(stops: [
            stop(.start, -90),
            stop(.pickup, -89.5, load: first, from: -90),
            stop(.dropoff, -87, load: first, from: -89.5),
            stop(.pickup, -87.5, load: last, from: -87),
            stop(.dropoff, -86.5, load: last, from: -87.5),
            stop(.end, -90, from: -86.5),
        ])
        let store = StateMilesStore(url: nil)

        await StateMilesRecorder.record(route: route, onto: [first, last], store: store, lookup: map)

        let a = first.stateMiles
        XCTAssertEqual(Set(a.keys), ["IL", "IN"])
        XCTAssertEqual(a.values.reduce(0, +), span(-90, -87), accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(a["IL"]), span(-90, -88), accuracy: StateMileage.precision)
        XCTAssertEqual(Set(last.stateMiles.keys), ["IN"])
        XCTAssertTrue(first.homeRunStateMiles.isEmpty, "Only the last load carries the run home")
        XCTAssertEqual(Set(last.homeRunStateMiles.keys), ["IL", "IN"])
        XCTAssertEqual(last.homeRunStateMiles.values.reduce(0, +), span(-90, -86.5), accuracy: 2)

        // Planned again, the same legs ask nothing new.
        first.stateMiles = [:]
        await StateMilesRecorder.record(route: route, onto: [first, last], store: store) { _ in
            XCTFail("Should have come from the store")
            return nil
        }
        XCTAssertEqual(Set(first.stateMiles.keys), ["IL", "IN"])
    }

    func testALegThatWasNeverMeasuredLeavesTheLoadAsItWas() async throws {
        let container = try ModelContainer(
            for: Load.self, Place.self, LoadDocument.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let load = Load(reference: "A")
        load.stateMiles = ["WI": 5]
        container.mainContext.insert(load)
        var dropoff = stop(.dropoff, -87, load: load)
        dropoff.distance = nil
        let route = PlannedRoute(stops: [
            stop(.start, -90),
            stop(.pickup, -89.5, load: load, from: -90),
            dropoff,
            stop(.end, -90, from: -87),
        ])

        await StateMilesRecorder.record(route: route, onto: [load], store: StateMilesStore(url: nil), lookup: map)

        XCTAssertEqual(load.stateMiles, ["WI": 5])
    }
}
