import XCTest
import SwiftData
import CoreLocation
@testable import TruckRoute

final class SuggestedPickupTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testDuringTheDayItIsTheNextWholeHour() {
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(14, 9, 47), calendar: calendar), date(14, 10, 0))
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(14, 13, 0), calendar: calendar), date(14, 14, 0))
    }

    func testInTheEveningItIsEightTomorrow() {
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(14, 18, 5), calendar: calendar), date(15, 8, 0))
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(14, 23, 59), calendar: calendar), date(15, 8, 0))
    }

    func testBeforeDawnItIsEightToday() {
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(14, 2, 30), calendar: calendar), date(14, 8, 0))
    }

    func testItStaysOnTheHourAcrossTheEndOfTheMonth() {
        XCTAssertEqual(LoadFormView.suggestedPickup(after: date(31, 20, 0), calendar: calendar),
                       calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 8))!)
    }
}

@MainActor
final class HomeBaseTests: XCTestCase {
    func testMakingOnePlaceTheHomeBaseClearsTheOthers() throws {
        let container = try ModelContainer(
            for: Load.self, Place.self, SavedLoad.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let yard = Place(name: "Yard", address: "1 Main St", isHomeBase: true)
        let shop = Place(name: "Shop", address: "2 Main St")
        context.insert(yard)
        context.insert(shop)

        Place.makeHomeBase(shop, among: [yard, shop])

        XCTAssertFalse(yard.isHomeBase)
        XCTAssertTrue(shop.isHomeBase)

        // Choosing the one that's already home base leaves it there.
        Place.makeHomeBase(shop, among: [yard, shop])
        XCTAssertTrue(shop.isHomeBase)
        XCTAssertFalse(yard.isHomeBase)
    }
}

final class DayHeadingTests: XCTestCase {
    func testTodayAndTomorrowAreNamedAndOtherDaysAreNot() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 23, minute: 30))!
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let later = calendar.date(byAdding: .day, value: 2, to: today)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        XCTAssertTrue(Format.dayHeading(yesterday, now: now, calendar: calendar).hasPrefix("Yesterday · "))

        XCTAssertTrue(Format.dayHeading(today, now: now, calendar: calendar).hasPrefix("Today · "))
        XCTAssertTrue(Format.dayHeading(tomorrow, now: now, calendar: calendar).hasPrefix("Tomorrow · "))
        XCTAssertEqual(Format.dayHeading(later, now: now, calendar: calendar), Format.day(later))
    }
}

final class GeocodingErrorTests: XCTestCase {
    func testGeocoderErrorsBecomeSentences() {
        let offline = GeocodingError.from(CLError(.network), address: "1 Main St")
        XCTAssertEqual(offline as? GeocodingError, .offline)

        let missing = GeocodingError.from(CLError(.geocodeFoundNoResult), address: "1 Main St")
        XCTAssertEqual(missing as? GeocodingError, .notFound("1 Main St"))

        // Anything else passes through untouched.
        let other = GeocodingError.from(CLError(.denied), address: "1 Main St")
        XCTAssertNil(other as? GeocodingError)
    }
}

final class OfflineDetectionTests: XCTestCase {
    func testNoConnectionIsRecognisedEvenWhenWrapped() {
        let urlError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertTrue(RoutePlanner.isOffline(urlError))

        // MapKit wraps it in its own error.
        let wrapped = NSError(domain: "MKErrorDomain", code: 2, userInfo: [NSUnderlyingErrorKey: urlError])
        XCTAssertTrue(RoutePlanner.isOffline(wrapped))
    }

    func testOtherFailuresAreNotOffline() {
        XCTAssertFalse(RoutePlanner.isOffline(NSError(domain: "MKErrorDomain", code: 5)))
        XCTAssertFalse(RoutePlanner.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    }
}
