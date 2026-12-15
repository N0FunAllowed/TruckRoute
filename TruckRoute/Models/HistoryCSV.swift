import Foundation
import CoreTransferable
import UniformTypeIdentifiers

/// Delivered loads as a spreadsheet, for an accountant, a factoring company
/// or tax time. Plain values in, text out, so it can be tested without a
/// database.
enum HistoryCSV {
    struct Row {
        var pickupDate: Date
        var reference: String
        var pickup: String
        var dropoff: String
        var rate: Double?
        var extraCost: Double?
        /// Metres, the empty run to the pickup included. Nil if never measured.
        var distance: Double?
        var loadedDistance: Double?
        var isPaid: Bool
        var notes: String
    }

    static func text(for rows: [Row], unit: DistanceUnit, calendar: Calendar = .current) -> String {
        let distanceUnit = unit.abbreviation
        var lines = [[
            "Pickup date", "Reference", "Pickup", "Drop-off", "Pay", "Extra costs",
            "Total \(distanceUnit)", "Loaded \(distanceUnit)", "Empty \(distanceUnit)", "Paid", "Notes",
        ]]
        for row in rows.sorted(by: { $0.pickupDate < $1.pickupDate }) {
            let total = row.distance.map { $0 / unit.metersPerUnit }
            let loaded = row.loadedDistance.map { $0 / unit.metersPerUnit }
            let empty = total.flatMap { total in loaded.map { max(0, total - $0) } }
            lines.append([
                day(row.pickupDate, calendar: calendar),
                row.reference,
                row.pickup,
                row.dropoff,
                number(row.rate, digits: 2),
                number(row.extraCost, digits: 2),
                number(total, digits: 1),
                number(loaded, digits: 1),
                number(empty, digits: 1),
                row.isPaid ? "Yes" : "No",
                row.notes,
            ])
        }
        // CRLF, as RFC 4180 and Excel both expect.
        return lines.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// ISO dates sort correctly and every spreadsheet reads them.
    private static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Always a full stop for decimals and no grouping, whatever the phone's
    /// region, so the column is numeric when it's opened.
    private static func number(_ value: Double?, digits: Int) -> String {
        guard let value else { return "" }
        return String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func field(_ value: String) -> String {
        var value = value
        // A cell starting with these runs as a formula in a spreadsheet; a
        // customer named "=HYPERLINK(...)" shouldn't get to do that.
        // A leading tab or carriage return is on OWASP's list too: some
        // spreadsheets strip it and then run what follows.
        if let first = value.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first), Double(value) == nil {
            value = "'" + value
        }
        // Scalars, not Characters: Swift treats "\r\n" as one Character, so
        // a lone "\n" wouldn't match it.
        let special: Set<Unicode.Scalar> = [",", "\"", "\r", "\n"]
        guard value.unicodeScalars.contains(where: special.contains) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

extension HistoryCSV.Row {
    init(_ load: Load) {
        self.init(
            pickupDate: load.pickupDate,
            reference: load.reference.trimmed,
            pickup: load.pickup?.displayName ?? "",
            dropoff: load.dropoff?.displayName ?? "",
            rate: load.rate,
            extraCost: load.extraCost,
            distance: load.routeDistance,
            loadedDistance: load.routeLoadedDistance,
            isPaid: load.isPaid,
            notes: load.notes
        )
    }
}

/// What History's Export button hands the share sheet. Built only when
/// shared, like the route sheet.
struct HistoryExport: Transferable {
    let rows: [HistoryCSV.Row]
    let unit: DistanceUnit

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in
            Data(HistoryCSV.text(for: export.rows, unit: export.unit).utf8)
        }
        .suggestedFileName { _ in
            // Today where the driver is; ISO 8601 formatting alone uses UTC,
            // which is already tomorrow on a US evening.
            "TruckRoute Delivered Loads \(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())).csv"
        }
    }
}
