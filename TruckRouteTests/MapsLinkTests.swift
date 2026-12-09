import CoreLocation
import XCTest
@testable import TruckRoute

final class MapsLinkTests: XCTestCase {
    private func url(_ string: String) -> URL { URL(string: string)! }

    private func assertCoordinate(
        _ coordinate: CLLocationCoordinate2D?, _ lat: Double, _ lng: Double,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let coordinate else { return XCTFail("no coordinate", file: file, line: line) }
        XCTAssertEqual(coordinate.latitude, lat, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(coordinate.longitude, lng, accuracy: 0.000001, file: file, line: line)
    }

    // MARK: Apple Maps

    func testAppleMapsOldStyleLink() {
        let details = MapsLink.details(in: url(
            "https://maps.apple.com/?address=1200%20Industrial%20Pkwy,%20Joliet,%20IL%2060431&ll=41.52504,-88.08134&q=Acme%20Warehouse"
        ))
        XCTAssertEqual(details.name, "Acme Warehouse")
        XCTAssertEqual(details.address, "1200 Industrial Pkwy, Joliet, IL 60431")
        assertCoordinate(details.coordinate, 41.52504, -88.08134)
    }

    func testAppleMapsNewStyleLink() {
        let details = MapsLink.details(in: url(
            "https://maps.apple.com/place?address=500%20Dock%20Rd,%20Gary,%20IN&coordinate=41.6,-87.33&name=Gary%20DC"
        ))
        XCTAssertEqual(details.name, "Gary DC")
        XCTAssertEqual(details.address, "500 Dock Rd, Gary, IN")
        assertCoordinate(details.coordinate, 41.6, -87.33)
    }

    // MARK: Google Maps

    func testGooglePlaceLinkPrefersThePlaceOverTheMapCentre() {
        let details = MapsLink.details(in: url(
            "https://www.google.com/maps/place/Acme+Warehouse/@41.5200000,-88.0800000,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d41.52504!4d-88.08134!16s"
        ))
        XCTAssertEqual(details.name, "Acme Warehouse")
        assertCoordinate(details.coordinate, 41.52504, -88.08134)
    }

    func testGooglePlaceLinkFallsBackToTheMapCentre() {
        let details = MapsLink.details(in: url(
            "https://www.google.com/maps/place/123+Main+St,+Springfield,+IL/@39.7817,-89.6501,17z"
        ))
        XCTAssertEqual(details.name, "123 Main St, Springfield, IL")
        assertCoordinate(details.coordinate, 39.7817, -89.6501)
    }

    func testGoogleQueryWithCoordinates() {
        let details = MapsLink.details(in: url("https://maps.google.com/?q=41.52504,-88.08134"))
        assertCoordinate(details.coordinate, 41.52504, -88.08134)
        XCTAssertNil(details.name)
    }

    func testGoogleQueryWithAPlaceName() {
        let details = MapsLink.details(in: url("https://www.google.com/maps/search/?api=1&query=Costco+Joliet"))
        XCTAssertEqual(details.name, "Costco Joliet")
        XCTAssertNil(details.coordinate)
    }

    func testGoogleConsentPageUnwrapsTheRealLink() {
        let inner = "https://www.google.com/maps/place/Acme/@41.5,-88.0,17z"
        var components = URLComponents(string: "https://consent.google.com/m")!
        components.queryItems = [URLQueryItem(name: "continue", value: inner)]
        let details = MapsLink.details(in: components.url!)
        XCTAssertEqual(details.name, "Acme")
        assertCoordinate(details.coordinate, 41.5, -88.0)
    }

    func testShortLinksAreRecognised() {
        XCTAssertTrue(MapsLink.isShortLink(url("https://maps.app.goo.gl/AbC123")))
        XCTAssertTrue(MapsLink.isShortLink(url("https://goo.gl/maps/AbC123")))
        XCTAssertTrue(MapsLink.isShortLink(url("https://maps.apple/p/AbC123")))
        XCTAssertFalse(MapsLink.isShortLink(url("https://www.google.com/maps/place/Acme")))
        XCTAssertFalse(MapsLink.isShortLink(url("https://goo.gl/xyz")))
    }

    func testNonsenseCoordinatesAreIgnored() {
        XCTAssertNil(MapsLink.coordinate(in: "200,10"))
        XCTAssertNil(MapsLink.coordinate(in: "0,0"))
        XCTAssertNil(MapsLink.coordinate(in: "Joliet, IL"))
        XCTAssertNotNil(MapsLink.coordinate(in: "41.5, -88.1"))
    }

    // MARK: Shared text

    func testGoogleShareTextGivesNameAndAddress() {
        let details = MapsLink.details(inText: "Acme Warehouse\n1200 Industrial Pkwy, Joliet, IL 60431\nhttps://maps.app.goo.gl/AbC123")
        XCTAssertEqual(details.name, "Acme Warehouse")
        XCTAssertEqual(details.address, "1200 Industrial Pkwy, Joliet, IL 60431")
    }

    func testOneLineOfTextIsAnAddressOnlyIfItLooksLikeOne() {
        XCTAssertEqual(MapsLink.details(inText: "1200 Industrial Pkwy, Joliet, IL").address, "1200 Industrial Pkwy, Joliet, IL")
        XCTAssertEqual(MapsLink.details(inText: "Acme Warehouse").name, "Acme Warehouse")
    }

    func testFindsTheLinkInSharedText() {
        XCTAssertEqual(
            MapsLink.firstLink(in: "Acme\nhttps://maps.app.goo.gl/AbC123"),
            url("https://maps.app.goo.gl/AbC123")
        )
    }

    // MARK: Resolving a share

    func testResolverFollowsAShortLinkForTheCoordinate() async {
        var followed: [URL] = []
        let resolver = SharedPlaceResolver { link in
            followed.append(link)
            return [self.url("https://www.google.com/maps/place/Acme+Warehouse/@41.5,-88.0,17z/data=!3d41.52504!4d-88.08134")]
        }
        let shared = SharedPlace(
            text: "Acme Warehouse\n1200 Industrial Pkwy, Joliet, IL 60431\nhttps://maps.app.goo.gl/AbC123"
        )
        let details = await resolver.resolve(shared)
        XCTAssertEqual(followed, [url("https://maps.app.goo.gl/AbC123")])
        XCTAssertEqual(details.name, "Acme Warehouse")
        XCTAssertEqual(details.address, "1200 Industrial Pkwy, Joliet, IL 60431")
        assertCoordinate(details.coordinate, 41.52504, -88.08134)
    }

    func testResolverDoesNotGoOnlineWhenTheShareHasEverything() async {
        let resolver = SharedPlaceResolver { _ in
            XCTFail("shouldn't follow the link")
            return []
        }
        let shared = SharedPlace(
            name: "Gary DC", address: "500 Dock Rd, Gary, IN",
            latitude: 41.6, longitude: -87.33,
            link: url("https://maps.apple/p/AbC123")
        )
        let details = await resolver.resolve(shared)
        XCTAssertEqual(details.name, "Gary DC")
        assertCoordinate(details.coordinate, 41.6, -87.33)
    }

    // MARK: Handing off

    func testSharedPlaceSurvivesTheTripThroughTheOpenLink() {
        let shared = SharedPlace(
            name: "Acme & Sons", address: "1200 Industrial Pkwy, Joliet, IL",
            latitude: 41.5, longitude: -88.0,
            link: url("https://maps.app.goo.gl/AbC123?x=1&y=2"), text: "Acme\nline two"
        )
        let link = shared.openURL!
        XCTAssertEqual(link.scheme, "truckroute")
        XCTAssertEqual(SharedPlace(openURL: link), shared)
        XCTAssertNil(SharedPlace(openURL: url("truckroute://something-else")))
    }

    func testPendingShareIsTakenOnce() {
        let suite = "MapsLinkTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let shared = SharedPlace(name: "Acme")
        shared.savePending(in: defaults)
        XCTAssertEqual(SharedPlace.takePending(from: defaults), shared)
        XCTAssertNil(SharedPlace.takePending(from: defaults))
    }

    func testEmptyShareIsEmpty() {
        XCTAssertTrue(SharedPlace(name: "  ", text: "\n").isEmpty)
        XCTAssertFalse(SharedPlace(link: url("https://maps.app.goo.gl/x")).isEmpty)
    }
}
