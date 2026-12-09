import CoreLocation
import XCTest
@testable import TruckRoute

final class NavigationAppTests: XCTestCase {
    private let dock = CLLocationCoordinate2D(latitude: 37.7121, longitude: -122.2197)

    func testGoogleMapsGetsADrivingDirectionsLinkToTheStop() throws {
        let url = try XCTUnwrap(NavigationApp.googleMaps.directionsURL(to: dock))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "www.google.com")
        XCTAssertEqual(components.path, "/maps/dir/")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["api"], "1")
        XCTAssertEqual(items["destination"], "37.7121,-122.2197")
        XCTAssertEqual(items["travelmode"], "driving")
    }

    func testAppleMapsOpensThroughMapKitNotALink() {
        XCTAssertNil(NavigationApp.appleMaps.directionsURL(to: dock))
    }
}
