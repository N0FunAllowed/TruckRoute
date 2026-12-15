import Foundation

/// One delivered load, reduced to what History adds up. A plain value so the
/// totals can be tested without a database.
struct HistoryEntry {
    var customer: String
    var pickupDate: Date
    var rate: Double?
    var extraCost: Double?
    /// Metres, the empty run to the pickup included. Nil if never measured.
    var distance: Double?
    var loadedDistance: Double?
    var isPaid: Bool
    var invoicedAt: Date? = nil
    var paidAt: Date? = nil

    init(
        customer: String,
        pickupDate: Date,
        rate: Double? = nil,
        extraCost: Double? = nil,
        distance: Double? = nil,
        loadedDistance: Double? = nil,
        isPaid: Bool = false
    ) {
        self.customer = customer
        self.pickupDate = pickupDate
        self.rate = rate
        self.extraCost = extraCost
        self.distance = distance
        self.loadedDistance = loadedDistance
        self.isPaid = isPaid
    }

    init(_ load: Load) {
        self.init(
            customer: load.reference.trimmed,
            pickupDate: load.pickupDate,
            rate: load.rate,
            extraCost: load.extraCost,
            distance: load.routeDistance,
            loadedDistance: load.routeLoadedDistance,
            isPaid: load.isPaid
        )
        invoicedAt = load.invoicedAt
        paidAt = load.paidAt
    }
}

/// A group of delivered loads, a week's or a customer's, added up.
///
/// Miles are each load's own: its loaded run and the empty run to reach it.
/// The run home at the end of a week belongs to no load, so it isn't here;
/// that's said on screen. Rate per mile and profit are worked out only over
/// loads whose miles are known, so a load delivered before miles were kept
/// can't drag the rate up by adding pay with no miles.
struct HistoryTotals: Identifiable {
    let id: String
    let title: String
    let entries: [HistoryEntry]
    /// The week's first day, when grouped by week.
    var start: Date? = nil

    var loadCount: Int { entries.count }
    var pay: Double { entries.compactMap(\.rate).reduce(0, +) }
    /// Pay for loads delivered but not yet paid.
    var unpaid: Double { entries.filter { !$0.isPaid }.compactMap(\.rate).reduce(0, +) }

    /// Average days from invoice to payment, over loads with both dates.
    var averageDaysToPay: Int? {
        let days = entries.compactMap { entry -> Double? in
            guard let sent = entry.invoicedAt, let paid = entry.paidAt, paid >= sent else { return nil }
            return paid.timeIntervalSince(sent) / 86_400
        }
        guard !days.isEmpty else { return nil }
        return Int((days.reduce(0, +) / Double(days.count)).rounded())
    }

    /// How many loads `averageDaysToPay` is over.
    var paidInvoiceCount: Int {
        entries.filter { $0.invoicedAt != nil && $0.paidAt != nil }.count
    }

    private var measured: [HistoryEntry] { entries.filter { $0.distance != nil } }
    var unmeasuredCount: Int { entries.count - measured.count }

    var distance: Double { measured.compactMap(\.distance).reduce(0, +) }
    var emptyDistance: Double {
        measured.reduce(0) { $0 + max(0, ($1.distance ?? 0) - ($1.loadedDistance ?? $1.distance ?? 0)) }
    }

    func rate(per unit: DistanceUnit) -> Double? {
        let paid = measured.filter { $0.rate != nil }
        let miles = paid.compactMap(\.distance).reduce(0, +)
        guard miles > 0 else { return nil }
        return paid.compactMap(\.rate).reduce(0, +) / (miles / unit.metersPerUnit)
    }

    /// Pay less the per-mile cost and each load's extras, over loads with
    /// both pay and miles. Nil when there are no costs to go on.
    func profit(_ costs: OperatingCosts) -> Double? {
        let hasExtras = entries.contains { ($0.extraCost ?? 0) > 0 }
        guard costs.isSet || hasExtras else { return nil }
        // Measured loads only, the same set the rate uses, so the two lines
        // on screen always describe the same loads.
        let counted = measured.filter { $0.rate != nil }
        guard !counted.isEmpty else { return nil }
        return counted.reduce(0) { total, entry in
            total + (entry.rate ?? 0) - (entry.extraCost ?? 0) - (entry.distance ?? 0) * costs.perMeter
        }
    }
}

enum History {
    /// Newest week first. Weeks follow the phone's calendar, so they start on
    /// Sunday or Monday wherever the owner lives.
    static func byWeek(_ entries: [HistoryEntry], calendar: Calendar = .current) -> [HistoryTotals] {
        Dictionary(grouping: entries) { entry in
            calendar.dateInterval(of: .weekOfYear, for: entry.pickupDate)?.start
                ?? calendar.startOfDay(for: entry.pickupDate)
        }
        .sorted { $0.key > $1.key }
        .map { start, group in
            HistoryTotals(
                id: "\(start.timeIntervalSince1970)",
                title: "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))",
                entries: group,
                start: start
            )
        }
    }

    /// Highest-paying customer first. References are matched ignoring case
    /// and spacing, so "Acme" and "acme " are one customer.
    static func byCustomer(_ entries: [HistoryEntry]) -> [HistoryTotals] {
        Dictionary(grouping: entries) { $0.customer.lowercased() }
            .map { key, group in
                HistoryTotals(
                    id: key,
                    title: key.isEmpty ? "No reference" : group[0].customer,
                    entries: group
                )
            }
            .sorted { $0.pay != $1.pay ? $0.pay > $1.pay : $0.title < $1.title }
    }
}
