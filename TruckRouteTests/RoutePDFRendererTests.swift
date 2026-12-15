import CoreLocation
import PDFKit
import XCTest
@testable import TruckRoute

final class RoutePDFRendererTests: XCTestCase {
    private func stop(_ kind: StopKind, name: String, day: Date? = nil) -> RouteStop {
        RouteStop(
            kind: kind,
            placeName: name,
            address: "1 Main St",
            coordinate: CLLocationCoordinate2D(latitude: 41.5, longitude: -87.6),
            loadReference: nil,
            day: day,
            loadRate: nil,
            windowStart: nil,
            deadline: nil,
            serviceDurationMinutes: 30
        )
    }

    /// The text a reader would see, with the spaces time formatting uses
    /// (narrow and non-breaking) and any line wrap read as plain spaces.
    private func text(of data: Data) throws -> String {
        let document = try XCTUnwrap(PDFDocument(data: data))
        let raw = try XCTUnwrap(document.string)
        return raw
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    func testTheRouteSheetSaysWhenToLeaveTheYard() throws {
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14))!
        let leave = Calendar.current.date(bySettingHour: 7, minute: 16, second: 0, of: day)!
        var start = stop(.start, name: "Home Yard")
        start.scheduledDeparture = leave
        var pickup = stop(.pickup, name: "Walmart Distribution Center", day: day)
        pickup.travelTime = 44 * 60
        pickup.distance = 58_000
        pickup.scheduledArrival = leave.addingTimeInterval(44 * 60)

        let data = RoutePDFRenderer.data(for: PlannedRoute(stops: [start, pickup]), unit: .miles)
        let expected = Format.time(leave, listedUnder: nil)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")

        XCTAssertTrue(try text(of: data).contains(expected), "the sheet should show \(expected) beside the yard")
    }
}
