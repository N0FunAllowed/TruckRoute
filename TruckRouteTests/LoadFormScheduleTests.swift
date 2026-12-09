import XCTest
@testable import TruckRoute

final class LoadFormScheduleTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Two `Date.now` calls a moment apart look the same on a minute picker
    /// and must not count as a window that has any length.
    func testTimesWithinTheSameMinuteDoNotCountAsAWindow() {
        XCTAssertFalse(LoadFormView.endsAfter(start.addingTimeInterval(0.000_01), start))
        XCTAssertFalse(LoadFormView.endsAfter(start.addingTimeInterval(59), start))
        XCTAssertFalse(LoadFormView.endsAfter(start, start))
    }

    func testAWindowOfAMinuteOrMoreCounts() {
        XCTAssertTrue(LoadFormView.endsAfter(start.addingTimeInterval(60), start))
        XCTAssertTrue(LoadFormView.endsAfter(start.addingTimeInterval(4 * 3600), start))
    }

    func testAnEndBeforeTheStartNeverCounts() {
        XCTAssertFalse(LoadFormView.endsAfter(start.addingTimeInterval(-3600), start))
    }
}
