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

/// Miles driven and fuel bought in each state or province over a quarter,
/// for an IFTA return. Every mile counts, loaded or empty, the run home
/// included.
///
/// The return works out the fuel each state is owed tax on from its miles
/// and the quarter's average economy, then credits the tax already paid on
/// fuel bought there. So: total miles over total fuel gives the average;
/// each state's miles over that average is the fuel used there; what was
/// bought there comes off it.
struct StateMilesReport {
    struct Row: Identifiable {
        var code: String
        /// Metres.
        var distance: Double
        /// Litres bought in this state or province.
        var fuelBought: Double = 0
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

    /// Fill-ups in the quarter with no state or province on them, so not
    /// credited anywhere.
    let unplacedFuel: Double
    let fuelCount: Int

    var total: Double { rows.reduce(0) { $0 + $1.distance } }
    /// Litres bought in the quarter, every fill-up included.
    var totalFuel: Double { rows.reduce(0) { $0 + $1.fuelBought } + unplacedFuel }

    /// Metres per litre over the quarter. Nil without both miles and fuel.
    var economy: Double? {
        guard total > 0, totalFuel > 0 else { return nil }
        return total / totalFuel
    }

    /// Litres used in a state: its miles at the quarter's average.
    func fuelUsed(_ row: Row) -> Double? {
        economy.map { row.distance / $0 }
    }

    /// Fuel used less fuel bought: more than zero is fuel the state is owed
    /// tax on, less than zero is tax paid at its pumps for fuel burned
    /// elsewhere, a credit.
    func netFuel(_ row: Row) -> Double? {
        fuelUsed(row).map { $0 - row.fuelBought }
    }

    init(quarter: Quarter, entries: [StateMilesEntry], fuel: [FuelEntry] = [], calendar: Calendar = .current) {
        self.quarter = quarter
        let inQuarter = entries.filter { Quarter(containing: $0.date, calendar: calendar) == quarter }
        var totals: [String: Double] = [:]
        for entry in inQuarter {
            totals.merge(entry.miles, uniquingKeysWith: +)
            totals.merge(entry.homeRun, uniquingKeysWith: +)
        }
        let fuelInQuarter = fuel.filter { Quarter(containing: $0.date, calendar: calendar) == quarter }
        var bought: [String: Double] = [:]
        var unplaced = 0.0
        for entry in fuelInQuarter {
            let code = entry.jurisdiction.trimmingCharacters(in: .whitespaces).uppercased()
            if code.isEmpty { unplaced += entry.litres } else { bought[code, default: 0] += entry.litres }
        }
        rows = Set(totals.keys).union(bought.keys)
            .map { Row(code: $0, distance: totals[$0] ?? 0, fuelBought: bought[$0] ?? 0) }
            .sorted {
                if $0.distance != $1.distance { return $0.distance > $1.distance }
                if $0.fuelBought != $1.fuelBought { return $0.fuelBought > $1.fuelBought }
                return $0.code < $1.code
            }
        loadCount = inQuarter.count
        missingCount = inQuarter.filter(\.miles.isEmpty).count
        unplacedFuel = unplaced
        fuelCount = fuelInQuarter.count
    }

    /// Quarters with any delivered load or fill-up in them, newest first,
    /// and always the one we're in.
    static func quarters(for entries: [StateMilesEntry], fuel: [FuelEntry] = [], now: Date = .now, calendar: Calendar = .current) -> [Quarter] {
        Set(entries.map { Quarter(containing: $0.date, calendar: calendar) }
            + fuel.map { Quarter(containing: $0.date, calendar: calendar) }
            + [Quarter(containing: now, calendar: calendar)])
            .sorted(by: >)
    }

    /// Miles and kilometres, gallons and litres: a US base state files in
    /// miles and gallons, a Canadian one in kilometres and litres. Fuel used
    /// is left blank when there's no fuel logged to work it out from.
    func csv() -> String {
        var lines = [[
            "Quarter", "Jurisdiction", "Name", "Miles", "Kilometers",
            "Taxable Gallons", "Tax-Paid Gallons", "Net Taxable Gallons",
            "Taxable Litres", "Tax-Paid Litres", "Net Taxable Litres",
        ]]
        func fuelColumns(used: Double?, bought: Double) -> [String] {
            let gallons = FuelVolume.litresPerGallon
            return [
                used.map { Self.number($0 / gallons) } ?? "", Self.number(bought / gallons),
                used.map { Self.number(($0 - bought) / gallons) } ?? "",
                used.map { Self.number($0) } ?? "", Self.number(bought),
                used.map { Self.number($0 - bought) } ?? "",
            ]
        }
        for row in rows {
            lines.append([
                quarter.title, row.code, row.name,
                Self.number(row.distance / 1609.344), Self.number(row.distance / 1000),
            ] + fuelColumns(used: fuelUsed(row), bought: row.fuelBought))
        }
        lines.append([quarter.title, "", "Total", Self.number(total / 1609.344), Self.number(total / 1000)]
                     + fuelColumns(used: economy == nil ? nil : totalFuel, bought: totalFuel))
        return lines.map { $0.map(HistoryCSV.field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Whole miles, as the return asks for them.
    private static func number(_ value: Double) -> String {
        let rounded = value.rounded()
        // Never "-0" for a net that rounds away.
        return rounded == 0 ? "0" : String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), rounded)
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
