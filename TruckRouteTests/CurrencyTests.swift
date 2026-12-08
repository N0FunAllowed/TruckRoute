import XCTest
@testable import TruckRoute

final class CurrencyTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: Currency.storageKey)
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
        UserDefaults.standard.removeObject(forKey: Currency.storageKey)
        XCTAssertEqual(Currency.current, Currency.regionDefault)

        UserDefaults.standard.set("CAD", forKey: Currency.storageKey)
        XCTAssertEqual(Currency.current, "CAD")

        UserDefaults.standard.set("", forKey: Currency.storageKey)
        XCTAssertEqual(Currency.current, Currency.regionDefault)
    }

    func testTheRegionsCurrencyIsAlwaysOffered() {
        XCTAssertTrue(Currency.choices.contains(Currency.regionDefault))
        XCTAssertTrue(Currency.choices.contains("USD"))
    }

    func testLabelsNameTheCurrencyAndItsSymbol() {
        XCTAssertEqual(Currency.label(for: "USD", locale: us), "US Dollar ($)")
    }
}
