import XCTest
@testable import TruckRoute

final class RateConParserTests: XCTestCase {
    /// "Original" isn't "origin": the consignee's address stays the delivery.
    func testAWordContainingAHeadingIsNotOne() {
        let text = """
        Shipper
        Prairie Foods DC
        2450 Eola Rd
        Aurora, IL 60502
        Consignee
        Original BOL required
        Badger Paper Co.
        5100 52nd St
        Kenosha, WI 53144
        """
        let result = RateConParser.parse(text)
        XCTAssertEqual(result.pickup.address?.contains("60502"), true, result.pickup.address ?? "nil")
        XCTAssertEqual(result.delivery.address?.contains("53144"), true, result.delivery.address ?? "nil")
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A broker's PDF, as PDFKit hands back its text: headings on their own
    /// lines, the broker's own address in the letterhead.
    func testAComputerMadeRateConfirmation() {
        let text = """
        Summit Logistics LLC
        1200 Commerce Dr, Suite 300
        Naperville, IL 60563
        RATE CONFIRMATION
        Load # SL-48213
        Date: 12/14/2026
        Carrier: Joe's Trucking
        Pickup
        Prairie Foods DC
        2450 Eola Rd
        Aurora, IL 60502
        12/15/2026 07:00 - 09:00
        Delivery
        Badger Paper Co.
        5100 52nd St
        Kenosha, WI 53144
        12/15/2026 14:00
        Line Haul: $1,450.00
        Fuel Surcharge: $150.00
        Total Carrier Pay: $1,600.00
        """
        let result = RateConParser.parse(text)

        XCTAssertEqual(result.broker, "Summit Logistics LLC")
        XCTAssertEqual(result.loadNumber, "SL-48213")
        XCTAssertEqual(result.rate, 1600)

        XCTAssertEqual(result.pickup.name, "Prairie Foods DC")
        XCTAssertEqual(result.pickup.address?.hasPrefix("2450 Eola Rd"), true, result.pickup.address ?? "nil")
        XCTAssertEqual(result.pickup.address?.contains("60502"), true)
        XCTAssertEqual(result.pickup.date, date(2026, 12, 15, 7))
        XCTAssertEqual(result.pickup.windowEnd, date(2026, 12, 15, 9))

        XCTAssertEqual(result.delivery.name, "Badger Paper Co.")
        XCTAssertEqual(result.delivery.address?.hasPrefix("5100 52nd St"), true, result.delivery.address ?? "nil")
        XCTAssertEqual(result.delivery.date, date(2026, 12, 15, 14))
        XCTAssertNil(result.delivery.windowEnd)
    }

    /// Text read off a photo: labels and values from a table's columns
    /// joined on one line, company names after the heading's colon.
    func testAPhotographedShipperConsigneeLayout() {
        let text = """
        GREAT LAKES FREIGHT INC
        LOAD CONFIRMATION  Order No: 778812
        SHIPPER:  Lakeshore Steel
        1 N Broadway
        Gary, IN 46402
        Pick Up Date:  Dec 16, 2026  8:00 AM
        CONSIGNEE:  Hoosier Packaging
        3801 Industrial Blvd
        Lafayette, IN 47905
        Delivery Date:  Dec 16, 2026  3:00 PM
        Rate  $690.00
        """
        let result = RateConParser.parse(text)

        XCTAssertEqual(result.broker, "GREAT LAKES FREIGHT INC")
        XCTAssertEqual(result.loadNumber, "778812")
        XCTAssertEqual(result.rate, 690)
        XCTAssertEqual(result.pickup.name, "Lakeshore Steel")
        XCTAssertEqual(result.pickup.address?.hasPrefix("1 N Broadway"), true, result.pickup.address ?? "nil")
        XCTAssertEqual(result.pickup.date, date(2026, 12, 16, 8))
        XCTAssertEqual(result.delivery.name, "Hoosier Packaging")
        XCTAssertEqual(result.delivery.address?.hasPrefix("3801 Industrial Blvd"), true, result.delivery.address ?? "nil")
        XCTAssertEqual(result.delivery.date, date(2026, 12, 16, 15))
    }

    /// No headings to go by: the first address is where it starts, the last
    /// where it ends.
    func testWithoutHeadingsTheFirstAddressIsThePickup() {
        let text = """
        Load 99812
        Rock River Grain
        700 Kent St
        Rockford, IL 61101
        12/18/2026
        Fox Valley Cold Storage
        1500 Big Timber Rd
        Elgin, IL 60123
        12/18/2026
        Agreed rate: $430
        """
        let result = RateConParser.parse(text)

        XCTAssertEqual(result.rate, 430)
        XCTAssertEqual(result.pickup.address?.hasPrefix("700 Kent St"), true, result.pickup.address ?? "nil")
        XCTAssertEqual(result.delivery.address?.hasPrefix("1500 Big Timber Rd"), true, result.delivery.address ?? "nil")
        // A day with no time starts at the usual hour, not the detector's noon.
        XCTAssertEqual(result.pickup.date, date(2026, 12, 18, 8))
    }

    func testTheTotalBeatsTheLineHaulAndPerMileFiguresAreIgnored() {
        XCTAssertEqual(RateConParser.rate(in: [
            "Rate per mile: $2.85",
            "Line haul $1,200.00",
            "Detention $50.00/hr after 2 hours",
            "Total $1,325.00",
        ]), 1325)
        XCTAssertEqual(RateConParser.rate(in: ["Line haul", "$2,100.00"]), 2100)
        XCTAssertNil(RateConParser.rate(in: ["Weight 42,000 lbs", "Pieces 22"]))
    }

    func testLoadNumberNeedsADigit() {
        XCTAssertEqual(RateConParser.loadNumber(in: ["Load Number: TBD", "PRO # 55-1203"]), "55-1203")
        XCTAssertNil(RateConParser.loadNumber(in: ["Load confirmation for carrier"]))
    }

    func testAddressesMatchTheBookIgnoringCaseAndCountry() {
        XCTAssertEqual(
            ScannedLoad.matchKey("2450 Eola Rd, Aurora, IL 60502"),
            ScannedLoad.matchKey("2450 EOLA RD, Aurora, IL 60502, United States")
        )
        XCTAssertNotEqual(
            ScannedLoad.matchKey("2450 Eola Rd, Aurora, IL 60502"),
            ScannedLoad.matchKey("2460 Eola Rd, Aurora, IL 60502")
        )
    }

    @MainActor
    func testAScanBecomesADraftUsingAddressesAlreadyInTheBook() {
        let book = Place(name: "Prairie Foods", address: "2450 Eola Rd, Aurora, IL 60502, United States")
        var confirmation = RateConfirmation()
        confirmation.broker = "Summit Logistics LLC"
        confirmation.pickup = .init(name: "Prairie Foods DC", address: "2450 Eola Rd, Aurora, IL 60502", date: date(2026, 12, 15, 7))
        confirmation.delivery = .init(name: "Badger Paper Co.", address: "5100 52nd St, Kenosha, WI 53144", date: date(2026, 12, 15, 14))

        let scanned = ScannedLoad.make(from: confirmation, places: [book], document: nil)

        XCTAssertTrue(scanned.draft.pickup === book)
        XCTAssertEqual(scanned.draft.dropoff?.name, "Badger Paper Co.")
        XCTAssertNil(scanned.draft.dropoff?.modelContext, "A new address waits for the load to be saved.")
        XCTAssertEqual(scanned.draft.deliveryDate, date(2026, 12, 15, 14))
        XCTAssertEqual(scanned.missing, ["the rate"])
    }
}
