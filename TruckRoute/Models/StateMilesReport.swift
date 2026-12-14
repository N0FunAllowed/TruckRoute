import Foundation
import CoreTransferable
import UniformTypeIdentifiers

/// A calendar quarter, which is what fuel tax (IFTA) returns are filed by.
struct Quarter: Hashable, Comparable, Identifiable {
    var year: Int
    /// 1 to 4.
    var number: Int

    init(year: Int, number: Int) {
        self.year = year
        self.number = number
    }

    init(containing date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month], from: date)
        self.init(year: parts.year ?? 0, number: ((parts.month ?? 1) - 1) / 3 + 1)
    }

    var id: Int { year * 10 + number }
    var title: String { "Q\(number) \(year)" }

    /// "Oct–Dec".
    var months: String {
        let names = ["Jan–Mar", "Apr–Jun", "Jul–Sep", "Oct–Dec"]
        return names[(number - 1) % 4]
    }

    static func < (a: Quarter, b: Quarter) -> Bool { a.id < b.id }
}

/// One delivered load's miles by state, as a plain value so the report can
/// be tested without a database.
struct StateMilesEntry {
    var date: Date
    /// Metres by jurisdiction code. Empty when they were never worked out.
    var miles: [String: Double]
    /// The empty run home after it, when it was the last load before the yard.
    var homeRun: [String: Double] = [:]
}

extension StateMilesEntry {
    init(_ load: Load) {
        self.init(date: load.pickupDate, miles: load.stateMiles, homeRun: load.homeRunStateMiles)
    }
}

/// Miles driven in each state or province over a quarter, for an IFTA
/// return. Every mile counts, loaded or empty, the run home included.
struct StateMilesReport {
    struct Row: Identifiable {
        var code: String
        /// Metres.
        var distance: Double
        var id: String { code }
        var name: String { Jurisdiction.name(code) }
    }

    let quarter: Quarter
    /// Most miles first.
    let rows: [Row]
    let loadCount: Int
    /// Loads in the quarter whose miles by state were never worked out:
    /// delivered before this was kept, or their drive was never measured.
    let missingCount: Int

    var total: Double { rows.reduce(0) { $0 + $1.distance } }

    init(quarter: Quarter, entries: [StateMilesEntry], calendar: Calendar = .current) {
        self.quarter = quarter
        let inQuarter = entries.filter { Quarter(containing: $0.date, calendar: calendar) == quarter }
        var totals: [String: Double] = [:]
        for entry in inQuarter {
            totals.merge(entry.miles, uniquingKeysWith: +)
            totals.merge(entry.homeRun, uniquingKeysWith: +)
        }
        rows = totals.map { Row(code: $0.key, distance: $0.value) }
            .sorted { $0.distance != $1.distance ? $0.distance > $1.distance : $0.code < $1.code }
        loadCount = inQuarter.count
        missingCount = inQuarter.filter(\.miles.isEmpty).count
    }

    /// Quarters with any delivered load in them, newest first, and always the
    /// one we're in.
    static func quarters(for entries: [StateMilesEntry], now: Date = .now, calendar: Calendar = .current) -> [Quarter] {
        Set(entries.map { Quarter(containing: $0.date, calendar: calendar) } + [Quarter(containing: now, calendar: calendar)])
            .sorted(by: >)
    }

    /// Miles and kilometres both: a US base state files in miles, a
    /// Canadian one in kilometres.
    func csv() -> String {
        var lines = [["Quarter", "Jurisdiction", "Name", "Miles", "Kilometers"]]
        for row in rows {
            lines.append([
                quarter.title, row.code, row.name,
                Self.number(row.distance / 1609.344), Self.number(row.distance / 1000),
            ])
        }
        lines.append([quarter.title, "", "Total", Self.number(total / 1609.344), Self.number(total / 1000)])
        return lines.map { $0.map(HistoryCSV.field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Whole miles, as the return asks for them.
    private static func number(_ value: Double) -> String {
        String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

struct StateMilesExport: Transferable {
    let report: StateMilesReport

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in
            Data(export.report.csv().utf8)
        }
        .suggestedFileName { export in
            "TruckRoute Miles by State \(export.report.quarter.year) Q\(export.report.quarter.number).csv"
        }
    }
}
