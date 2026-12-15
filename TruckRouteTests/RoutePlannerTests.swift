import CoreLocation
import SwiftData
import XCTest
@testable import TruckRoute

@MainActor
final class RoutePlannerTests: XCTestCase {
    private struct NotFound: Error {}

    /// A plan that fails before producing a route must not claim the previous
    /// route matches the current board. It used to record the new fingerprint
    /// first, so a failed replan silenced the Route tab's stale warning.
    func testAFailedPlanLeavesThePreviousRouteMarkedStale() async {
        let planner = RoutePlanner(
            coordinateResolver: LoadCoordinateResolver { _ in throw NotFound() }
        )
        let yard = Place(name: "Yard", address: "1 Nowhere Rd", isHomeBase: true)

        // An empty board plans without any lookups, giving a route to go stale.
        await planner.plan(loads: [], from: yard)
        let emptySignature = RoutePlanner.signature(loads: [], homeBase: yard)
        XCTAssertNotNil(planner.route)
        XCTAssertEqual(planner.plannedSignature, emptySignature)

        // Add a load; the replan fails because the yard can't be found.
        let load = Load(reference: "A1")
        await planner.plan(loads: [load], from: yard)

        XCTAssertNotNil(planner.errorMessage)
        XCTAssertEqual(planner.plannedSignature, emptySignature)
        XCTAssertNotEqual(
            planner.plannedSignature,
            RoutePlanner.signature(loads: [load], homeBase: yard)
        )
    }
}

@MainActor
final class RoutePlannerSignatureTests: XCTestCase {
    /// Saving turns a new model's temporary ID into a permanent one. The
    /// fingerprint must not notice, or the first plan after adding a load
    /// says the loads changed while nothing did.
    func testSavingNewLoadsDoesNotChangeTheSignature() throws {
        let container = try ModelContainer(
            for: Load.self, Place.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let yard = Place(name: "Yard", address: "1 Dock Rd", isHomeBase: true)
        let dock = Place(name: "Dock", address: "2 Pier St")
        let load = Load(reference: "A1", pickup: yard, dropoff: dock, rate: 1200)
        context.insert(yard)
        context.insert(dock)
        context.insert(load)

        let beforeSave = RoutePlanner.signature(loads: [load], homeBase: yard)
        try context.save()
        let afterSave = RoutePlanner.signature(loads: [load], homeBase: yard)

        XCTAssertEqual(beforeSave, afterSave)
    }

    func testEditingALoadStillChangesTheSignature() {
        let yard = Place(name: "Yard", address: "1 Dock Rd", isHomeBase: true)
        let load = Load(reference: "A1", pickup: yard, dropoff: yard, rate: 1200)
        let before = RoutePlanner.signature(loads: [load], homeBase: yard)
        load.rate = 1300
        XCTAssertNotEqual(before, RoutePlanner.signature(loads: [load], homeBase: yard))
    }
}
