import XCTest
@testable import TruckRoute

final class HistoryCSVTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 9))!
    }

    func testRowsAreSortedAndNumbersArePlain() {
        let rows = [
            HistoryCSV.Row(pickupDate: day(9), reference: "B", pickup: "Yard", dropoff: "Dock 4",
                           rate: 1250, extraCost: nil, distance: 160_934.4, loadedDistance: 80_467.2,
                           isPaid: true, notes: ""),
            HistoryCSV.Row(pickupDate: day(7), reference: "A", pickup: "Yard", dropoff: "Mill",
                           rate: 900.5, extraCost: 35, distance: nil, loadedDistance: nil,
                           isPaid: false, notes: ""),
        ]
        let lines = HistoryCSV.text(for: rows, unit: .miles, calendar: calendar)
            .components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "Pickup date,Reference,Pickup,Drop-off,Pay,Extra costs,Total mi,Loaded mi,Empty mi,Paid,Notes")
        XCTAssertEqual(lines[1], "2026-12-07,A,Yard,Mill,900.50,35.00,,,,No,")
        XCTAssertEqual(lines[2], "2026-12-09,B,Yard,Dock 4,1250.00,,100.0,50.0,50.0,Yes,")
        XCTAssertEqual(lines[3], "")
    }

    func testFieldsWithCommasQuotesAndFormulasAreSafe() {
        let row = HistoryCSV.Row(pickupDate: day(7), reference: "=HYPERLINK(\"x\")", pickup: "Acme, Inc.",
                                 dropoff: "Line\nbreak", rate: nil, extraCost: nil, distance: nil,
                                 loadedDistance: nil, isPaid: false, notes: "say \"hi\"")
        let line = HistoryCSV.text(for: [row], unit: .kilometers, calendar: calendar)
            .components(separatedBy: "\r\n")[1...].joined(separator: "\r\n")
        XCTAssertTrue(line.hasPrefix("2026-12-07,\"'=HYPERLINK(\"\"x\"\")\",\"Acme, Inc.\",\"Line\nbreak\",,,,,,No,\"say \"\"hi\"\"\""))
    }
}

final class HistoryCSVGuardTests: XCTestCase {
    func testLeadingTabIsNeutralised() {
        XCTAssertTrue(HistoryCSV.field("\t=1+1").hasPrefix("'"))
    }
}
