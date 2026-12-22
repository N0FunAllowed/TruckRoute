import XCTest
@testable import TruckRoute

final class FuelReceiptParserTests: XCTestCase {
    /// The ticket total includes DEF; the fuel is the diesel line's amount.
    func testTicketTotalWithDEFIsNotTheFuelCost() {
        let text = """
        PILOT TRAVEL CENTER
        JOLIET, IL 60435
        DSL 110.512 3.759 415.41
        DEF 5.000 4.199 21.00
        TOTAL 436.41
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.total, 415.41)
        XCTAssertEqual(receipt.pricePerUnit, 3.759)
    }

    /// No unit printed at a Canadian pump: litres, not gallons.
    func testCanadianReceiptWithNoUnitIsLitres() {
        let text = """
        PETRO-CANADA
        Woodstock, ON N4S 7W3
        DSL 410.512 1.659 681.04
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.jurisdiction, "ON")
        XCTAssertEqual(receipt.litres ?? 0, 410.512, accuracy: 0.001)
    }

    private let gallon = FuelVolume.litresPerGallon

    func testATruckStopReceiptWithDEFOnIt() {
        let text = """
        PILOT TRAVEL CENTER #123
        1234 N LARKIN AVE
        JOLIET, IL 60435
        (815) 555-1234
        12/12/2026  07:42 AM
        TRANS# 123456   PUMP 05
        DIESEL #2        105.234 GAL
        PRICE/GAL        $3.899
        FUEL TOTAL       $410.31
        DEF   5.000 GAL @ $3.299   $16.50
        SUBTOTAL         $426.81
        TOTAL            $426.81
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.litres! / gallon, 105.234, accuracy: 0.0001)
        XCTAssertEqual(receipt.pricePerUnit, 3.899)
        XCTAssertEqual(receipt.total, 410.31)
        XCTAssertEqual(receipt.jurisdiction, "IL")
        XCTAssertEqual(receipt.station, "Pilot Travel Center #123, Joliet")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: receipt.date!)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour], [2026, 12, 12, 7])
    }

    func testATableWithNoUnits() {
        let text = """
        LOVE'S TRAVEL STOP #456
        1000 E RAILROAD AVE
        WILLIAMS AZ 86046
        Product   Qty      Price    Amount
        DSL       110.512  3.759    415.41
        TOTAL     415.41
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.litres! / gallon, 110.512, accuracy: 0.0001)
        XCTAssertEqual(receipt.pricePerUnit, 3.759)
        XCTAssertEqual(receipt.total, 415.41)
        XCTAssertEqual(receipt.jurisdiction, "AZ")
        XCTAssertEqual(receipt.station, "Love's Travel Stop #456, Williams")
    }

    func testPriceAfterAnAtSign() {
        let text = """
        TRAVELCENTERS OF AMERICA
        8590 Gaskins Rd, Ashland, VA 23005
        DIESEL  95.130 G @ 3.999/G   380.42
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.litres! / gallon, 95.13, accuracy: 0.0001)
        XCTAssertEqual(receipt.pricePerUnit, 3.999)
        XCTAssertEqual(receipt.total, 380.42)
        XCTAssertEqual(receipt.jurisdiction, "VA")
        XCTAssertEqual(receipt.station, "Travelcenters Of America, Ashland")
    }

    func testLitresInCanada() {
        let text = """
        PETRO-CANADA
        535 Mill St, Woodstock, ON N4S 7W3
        DIESEL   400.00 L   1.659/L
        TOTAL  $663.60
        """
        let receipt = FuelReceiptParser.parse(text)
        XCTAssertEqual(receipt.litres, 400)
        XCTAssertEqual(receipt.jurisdiction, "ON")
        XCTAssertEqual(receipt.total, 663.60)
    }

    func testTheMissingOneOfThreeIsWorkedOut() {
        let receipt = FuelReceiptParser.parse("""
        DIESEL
        GALLONS 100.000
        TOTAL $389.90
        """)
        XCTAssertEqual(receipt.litres! / gallon, 100, accuracy: 0.0001)
        XCTAssertEqual(receipt.pricePerUnit!, 3.899, accuracy: 0.0001)
    }

    func testNothingToReadLeavesItAllOut() {
        XCTAssertEqual(FuelReceiptParser.parse("THANK YOU\nCOME AGAIN"), FuelReceipt())
    }
}

final class FuelVolumeTests: XCTestCase {
    func testUnitsAndEconomy() {
        XCTAssertEqual(FuelVolume.amount(FuelVolume.litresPerGallon * 10, in: .miles), 10, accuracy: 1e-9)
        XCTAssertEqual(FuelVolume.amount(10, in: .kilometers), 10)
        XCTAssertEqual(FuelVolume.litres(10, in: .miles), 37.85411784, accuracy: 1e-9)
        // 650 miles on 100 gallons.
        XCTAssertEqual(FuelVolume.economy(distance: 650 * 1609.344, litres: 100 * FuelVolume.litresPerGallon, in: .miles)!,
                       6.5, accuracy: 1e-9)
        // 1,000 km on 350 litres.
        XCTAssertEqual(FuelVolume.economy(distance: 1_000_000, litres: 350, in: .kilometers)!, 35, accuracy: 1e-9)
        XCTAssertNil(FuelVolume.economy(distance: 0, litres: 10, in: .miles))
    }

    /// The form keeps the pump's three decimals and reads its own text back.
    func testVolumeFieldText() {
        let us = Locale(identifier: "en_US")
        let germany = Locale(identifier: "de_DE")
        XCTAssertEqual(FuelFormView.volumeText(98.417, locale: us), "98.417")
        XCTAssertEqual(FuelFormView.volumeText(1_250.5, locale: us), "1250.5")
        XCTAssertEqual(FuelFormView.volumeText(105, locale: us), "105")
        XCTAssertEqual(FuelFormView.volumeText(98.417, locale: germany), "98,417")
        XCTAssertEqual(MoneyInput.parse(FuelFormView.volumeText(1_250.5, locale: germany), locale: germany), 1_250.5)
        XCTAssertEqual(MoneyInput.parse(FuelFormView.volumeText(98.417, locale: us), locale: us), 98.417)
    }

    func testPricePerGallon() {
        let purchase = FuelPurchase(litres: 100 * FuelVolume.litresPerGallon, totalCost: 389.9)
        XCTAssertEqual(purchase.price(per: .miles)!, 3.899, accuracy: 1e-9)
        XCTAssertNil(FuelPurchase(litres: 100).price(per: .miles))
    }
}
