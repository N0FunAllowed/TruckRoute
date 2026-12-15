import XCTest
@testable import TruckRoute

/// What gets saved when an address suggestion is picked.
final class PickedAddressTests: XCTestCase {
    private func make(
        number: String? = nil,
        street: String? = nil,
        city: String? = "Oak Brook",
        state: String? = "IL",
        postalCode: String? = "60523",
        country: String? = "United States",
        isPointOfInterest: Bool = false,
        title: String,
        subtitle: String = "Oak Brook, IL, United States"
    ) -> PickedAddress {
        PickedAddress.make(
            number: number,
            street: street,
            city: city,
            state: state,
            postalCode: postalCode,
            country: country,
            isPointOfInterest: isPointOfInterest,
            suggestionTitle: title,
            suggestionSubtitle: subtitle
        )
    }

    func testAFullyFoundAddressIsOneLineWithoutTheCountry() {
        let picked = make(number: "2100", street: "Swift Rd", title: "2100 Swift Rd")
        XCTAssertEqual(picked.text, "2100 Swift Rd, Oak Brook, IL 60523")
        XCTAssertFalse(picked.isStreetOnly)
    }

    /// Apple Maps sometimes resolves a numbered address to the street alone.
    /// The number picked is kept, and the pin flagged for checking.
    func testAnAddressFoundOnlyAsItsStreetKeepsTheNumberPicked() {
        let picked = make(number: nil, street: "Swift Rd", title: "2100 Swift Rd")
        XCTAssertEqual(picked.text, "2100 Swift Rd, Oak Brook, IL 60523")
        XCTAssertTrue(picked.isStreetOnly)
    }

    func testAnAddressFoundOnlyAsItsTownKeepsTheStreetPicked() {
        let picked = make(number: nil, street: nil, title: "2100 Swift Rd")
        XCTAssertEqual(picked.text, "2100 Swift Rd, Oak Brook, IL 60523")
        XCTAssertTrue(picked.isStreetOnly)
    }

    func testABusinessUsesItsOwnStreetAddress() {
        let picked = make(
            number: "1",
            street: "Gateway Blvd",
            city: "Elwood",
            postalCode: "60421",
            isPointOfInterest: true,
            title: "Walmart Distribution Center",
            subtitle: "1 Gateway Blvd, Elwood, IL 60421, United States"
        )
        XCTAssertEqual(picked.text, "1 Gateway Blvd, Elwood, IL 60421")
        XCTAssertFalse(picked.isStreetOnly)
    }

    /// "84 Lumber" starts with a number but is a business, not an address
    /// that lost its number.
    func testABusinessNamedWithANumberIsNotTakenForAHouseNumber() {
        let picked = make(isPointOfInterest: true, title: "84 Lumber", subtitle: "Oak Brook, IL, United States")
        XCTAssertFalse(picked.isStreetOnly)
        XCTAssertEqual(picked.text, "84 Lumber, Oak Brook, IL")
    }

    func testWithNoStreetTheSuggestionIsUsedWithoutTheCountry() {
        let picked = make(title: "Joliet Junior College", subtitle: "Joliet, IL, United States")
        XCTAssertEqual(picked.text, "Joliet Junior College, Joliet, IL")

        let countryOnly = make(title: "Somewhere", subtitle: "United States")
        XCTAssertEqual(countryOnly.text, "Somewhere")
    }

    // MARK: Names

    func testABusinessNameIsFilledIn() {
        XCTAssertEqual(
            PickedAddress.placeName("Costco Wholesale", isPointOfInterest: true, address: "1320 Industry Ave, Joliet, IL"),
            "Costco Wholesale"
        )
    }

    /// An address's own first line as its name just says the same thing twice.
    func testAnAddressIsNotNamedAfterItself() {
        XCTAssertNil(PickedAddress.placeName("2100 Swift Rd", isPointOfInterest: false, address: "2100 Swift Rd, Oak Brook, IL"))
        XCTAssertNil(PickedAddress.placeName("Swift Rd", isPointOfInterest: false, address: "2100 Swift Rd, Oak Brook, IL"))
        XCTAssertNil(PickedAddress.placeName("  ", isPointOfInterest: true, address: "2100 Swift Rd"))
    }

    func testHouseNumbers() {
        XCTAssertTrue(PickedAddress.startsWithHouseNumber("2100 Swift Rd"))
        XCTAssertTrue(PickedAddress.startsWithHouseNumber("12B Main St"))
        XCTAssertTrue(PickedAddress.startsWithHouseNumber("12-14 Main St"))
        XCTAssertFalse(PickedAddress.startsWithHouseNumber("7-Eleven"))
        XCTAssertFalse(PickedAddress.startsWithHouseNumber("7-Eleven Store"))
        XCTAssertFalse(PickedAddress.startsWithHouseNumber("Swift Rd"))
        XCTAssertFalse(PickedAddress.startsWithHouseNumber("2100"))
    }
}
