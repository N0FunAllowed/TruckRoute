import CoreLocation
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
