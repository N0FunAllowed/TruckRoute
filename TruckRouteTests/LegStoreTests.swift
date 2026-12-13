import XCTest
import CoreLocation
@testable import TruckRoute

final class LegStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("legs-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    func testALegSurvivesARelaunch() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let leg = StoredLeg(travelTime: 600, distance: 9_000, path: [37.33, -122.03, 37.42, -122.08], measuredAt: now)
        let first = LegStore(url: url)
        first.remember(key: "a>b", leg: leg)
        first.flush()

        let second = LegStore(url: url)
        XCTAssertEqual(second.load(now: now.addingTimeInterval(3600))["a>b"], leg)
        XCTAssertEqual(leg.coordinates.count, 2)
        XCTAssertEqual(leg.coordinates[1].longitude, -122.08)
    }

    func testOldLegsAreMeasuredAgain() {
        let then = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let first = LegStore(url: url)
        first.remember(key: "a>b", leg: StoredLeg(travelTime: 1, distance: 1, path: [], measuredAt: then))
        first.flush()

        let later = then.addingTimeInterval(LegStore.maxAge + 60)
        XCTAssertNil(LegStore(url: url).load(now: later)["a>b"])
    }

    func testAMissingOrDamagedFileIsJustEmpty() throws {
        XCTAssertTrue(LegStore(url: url).load().isEmpty)
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(LegStore(url: url).load().isEmpty)
    }

    func testTheOldestGoFirstOnceItsFull() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let store = LegStore(url: url)
        for index in 0...LegStore.maxEntries {
            store.remember(key: "\(index)", leg: StoredLeg(
                travelTime: 1, distance: 1, path: [],
                measuredAt: start.addingTimeInterval(Double(index))
            ))
        }
        store.flush()
        let kept = LegStore(url: url).load(now: start)
        XCTAssertEqual(kept.count, LegStore.maxEntries)
        XCTAssertNil(kept["0"])
        XCTAssertNotNil(kept["\(LegStore.maxEntries)"])
    }
}

final class LegThinningTests: XCTestCase {
    func testLongPathsAreThinnedKeepingBothEnds() {
        let points = (0..<5_000).map { CLLocationCoordinate2D(latitude: Double($0) / 1_000, longitude: 0) }
        let thinned = StoredLeg.thinned(points)
        XCTAssertLessThanOrEqual(thinned.count, StoredLeg.maxPoints)
        XCTAssertEqual(thinned.first?.latitude, 0)
        XCTAssertEqual(thinned.last?.latitude, 4.999)
    }

    func testShortPathsAreLeftAlone() {
        let points = (0..<10).map { CLLocationCoordinate2D(latitude: Double($0), longitude: 1) }
        XCTAssertEqual(StoredLeg.thinned(points).count, 10)
    }
}

final class LegStoreBatchingTests: XCTestCase {
    func testWritesWaitAndGoOutTogether() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("legs-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LegStore(url: url, saveDelay: 60)
        let leg = StoredLeg(travelTime: 60, distance: 1000, path: [41, -88, 41.1, -88.1], measuredAt: .now)
        store.remember(key: "a", leg: leg)
        store.remember(key: "b", leg: leg)

        // Nothing written yet: the delay hasn't passed.
        _ = store.load()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        store.flush()
        XCTAssertEqual(LegStore(url: url).load().count, 2)
    }
}
