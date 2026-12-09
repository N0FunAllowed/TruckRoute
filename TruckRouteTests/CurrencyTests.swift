import XCTest
@testable import TruckRoute

final class CurrencyTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    /// A scratch store, so nothing here touches the app's real settings.
    private let defaults = UserDefaults(suiteName: "CurrencyTests")!

    override func tearDown() {
        defaults.removePersistentDomain(forName: "CurrencyTests")
        super.tearDown()
    }

    func testMoneyUsesTheChosenCurrencyWithoutConverting() {
        XCTAssertEqual(Format.money(1200, currency: "USD", locale: us), "$1,200")
        XCTAssertEqual(Format.money(1200, currency: "CAD", locale: us), "CA$1,200")
        XCTAssertEqual(Format.money(1200, currency: "EUR", locale: us), "€1,200")
    }

    func testRateUsesTheChosenCurrency() {
        XCTAssertEqual(Format.rate(2.5, per: .miles, currency: "USD", locale: us), "$2.50/mi")
        XCTAssertEqual(Format.rate(2.5, per: .kilometers, currency: "MXN", locale: us), "MX$2.50/km")
    }

    func testFollowsTheRegionUntilSomethingIsChosen() {
        XCTAssertEqual(Currency.current(in: defaults), Currency.regionDefault)

        defaults.set("CAD", forKey: Currency.storageKey)
        XCTAssertEqual(Currency.current(in: defaults), "CAD")

        defaults.set("", forKey: Currency.storageKey)
        XCTAssertEqual(Currency.current(in: defaults), Currency.regionDefault)
    }

    func testTheRegionsCurrencyIsAlwaysOffered() {
        XCTAssertTrue(Currency.choices.contains(Currency.regionDefault))
        XCTAssertTrue(Currency.choices.contains("USD"))
    }

    func testLabelsNameTheCurrencyAndItsSymbol() {
        XCTAssertEqual(Currency.label(for: "USD", locale: us), "US Dollar ($)")
    }
}
