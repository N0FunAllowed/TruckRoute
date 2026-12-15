import SwiftUI
import SwiftData

/// What delivered loads earned, by week or by customer.
struct HistoryView: View {
    @Query(filter: #Predicate<Load> { $0.isDelivered }, sort: \Load.pickupDate, order: .reverse)
    private var delivered: [Load]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @AppStorage(OperatingCosts.storageKey) private var costPerMeter = 0.0
    @AppStorage(Currency.storageKey) private var currencyCode = ""

    enum Grouping: String, CaseIterable, Identifiable {
        case week = "By week"
        case customer = "By customer"
        var id: String { rawValue }
    }

    @State private var grouping = Grouping.week
    @State private var invoicing: Load?

    private var costs: OperatingCosts { OperatingCosts(perMeter: costPerMeter) }

    /// Most overdue first, then soonest due, then not yet invoiced.
    private var awaitingPayment: [Load] {
        let now = Date.now
        return delivered.filter { !$0.isPaid }
            .sorted { $0.paymentStatus(now: now).urgency < $1.paymentStatus(now: now).urgency }
    }

    private var overdueAmount: Double {
        awaitingPayment.filter { $0.paymentStatus().isOverdue }.compactMap(\.rate).reduce(0, +)
    }

    private var groups: [HistoryTotals] {
        let entries = delivered.map(HistoryEntry.init)
        return grouping == .week ? History.byWeek(entries) : History.byCustomer(entries)
    }

    var body: some View {
        NavigationStack {
            Group {
                if delivered.isEmpty {
                    ContentUnavailableView(
                        "Nothing delivered yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("On the Loads tab, swipe a load right or touch and hold it to mark it delivered. It shows up here with what it earned.")
                    )
                } else {
                    List {
                        Section {
                            Picker("Group", selection: $grouping) {
                                ForEach(Grouping.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        } footer: {
                            Text("Miles are each load's own, the empty run to its pickup included; the run home at the end of a week isn't in these.")
                        }

                        let weeks = History.byWeek(delivered.map(HistoryEntry.init))
                        if weeks.contains(where: { ($0.start ?? .distantPast) > Calendar.current.date(byAdding: .weekOfYear, value: -HistoryChart.weekCount, to: .now)! }) {
                            Section {
                                HistoryChart(weeks: weeks, unit: unit)
                            }
                        }

                        Section {
                            NavigationLink {
                                StateMilesView()
                            } label: {
                                Label("Fuel tax (IFTA)", systemImage: "map")
                            }
                            NavigationLink {
                                FuelLogView()
                            } label: {
                                Label("Fuel log", systemImage: "fuelpump")
                            }
                        } footer: {
                            Text("Each quarter's miles and fuel in every state and province, for your fuel tax return.")
                        }

                        if !awaitingPayment.isEmpty {
                            Section {
                                ForEach(awaitingPayment) { load in
                                    UnpaidRow(load: load)
                                        .swipeActions(edge: .leading) {
                                            Button("Mark paid") { load.markPaid() }
                                                .tint(.green)
                                        }
                                        .swipeActions(edge: .trailing) {
                                            Button("Invoice") { invoicing = load }
                                                .tint(.blue)
                                        }
                                        .contextMenu {
                                            Button("Mark paid", systemImage: "dollarsign.circle") {
                                                load.markPaid()
                                            }
                                            Button(load.invoicedAt == nil ? "Invoice" : "Invoice again",
                                                   systemImage: "doc.richtext") {
                                                invoicing = load
                                            }
                                        }
                                }
                            } header: {
                                Text("Waiting on payment · \(Format.money(awaitingPayment.compactMap(\.rate).reduce(0, +)))"
                                     + (overdueAmount > 0 ? " · \(Format.money(overdueAmount)) overdue" : ""))
                            } footer: {
                                Text("Swipe right on a load, or touch and hold it, when the money comes in. Swipe left to send an invoice.")
                            }
                        }

                        Section {
                            ForEach(groups) { group in
                                HistoryRow(totals: group, unit: unit, costs: costs, showsPaymentSpeed: grouping == .customer)
                            }
                        }
                    }
                }
            }
            .navigationTitle("History")
            .sheet(item: $invoicing) { load in
                InvoiceSheet(load: load)
            }
            .toolbar {
                if !delivered.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(
                            item: HistoryExport(rows: delivered.map(HistoryCSV.Row.init), unit: unit),
                            preview: SharePreview("Delivered loads (CSV)")
                        ) {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let totals: HistoryTotals
    let unit: DistanceUnit
    let costs: OperatingCosts
    var showsPaymentSpeed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(totals.title).font(.headline)
                Spacer()
                Text(Format.money(totals.pay)).font(.headline).foregroundStyle(.green)
            }
            Text("\(totals.loadCount) \(totals.loadCount == 1 ? "load" : "loads")"
                 + (totals.distance > 0
                    ? " · \(Format.distance(totals.distance, in: unit)) · \(Format.distance(totals.emptyDistance, in: unit)) empty"
                    : ""))
                .foregroundStyle(.secondary)
            if let rate = totals.rate(per: unit) {
                Text(Format.rate(rate, per: unit) + " loaded + empty")
            }
            if let profit = totals.profit(costs) {
                Text("You kept \(Format.money(profit))")
                    .fontWeight(.semibold)
                    .foregroundStyle(profit >= 0 ? Color.green : Color.red)
            }
            if totals.unpaid > 0 {
                Text("\(Format.money(totals.unpaid)) not paid yet")
                    .foregroundStyle(.orange)
            }
            if showsPaymentSpeed, let days = totals.averageDaysToPay {
                Label("Pays in about \(days) \(days == 1 ? "day" : "days") (\(totals.paidInvoiceCount) \(totals.paidInvoiceCount == 1 ? "invoice" : "invoices"))",
                      systemImage: "hourglass")
                    .foregroundStyle(.secondary)
            }
            if totals.unmeasuredCount > 0 {
                Text("\(totals.unmeasuredCount) delivered before miles were kept, so not in the rate or profit.")
                    .foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 2)
    }
}

private struct UnpaidRow: View {
    let load: Load

    /// "Invoice 1004 sent Dec 14 · 12 days ago".
    private func invoiceNote(_ date: Date) -> String {
        let number = load.invoiceNumber.map { "Invoice \($0)" } ?? "Invoiced"
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: .now)).day ?? 0
        let ago = days >= 1 ? " · \(days) \(days == 1 ? "day" : "days") ago" : ""
        return "\(number) sent \(date.formatted(.dateTime.month(.abbreviated).day()))\(ago)"
    }

    @ViewBuilder
    private var dueNote: some View {
        switch load.paymentStatus() {
        case .overdue(let days, let due):
            Label("Overdue \(days) \(days == 1 ? "day" : "days") · was due \(due.formatted(.dateTime.month(.abbreviated).day()))",
                  systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
        case .awaiting(let due?):
            Label("Due \(due.formatted(.dateTime.month(.abbreviated).day()))", systemImage: "calendar")
                .foregroundStyle(.secondary)
        case .notInvoiced:
            Label("Not invoiced yet", systemImage: "doc.badge.clock")
                .foregroundStyle(.orange)
        case .awaiting(nil), .paid:
            EmptyView()
        }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(load.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(load.pickupDate.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let invoicedAt = load.invoicedAt {
                    Label(invoiceNote(invoicedAt), systemImage: "paperplane")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                dueNote
                    .font(.caption)
            }
            Spacer()
            Text(load.rate.map { Format.money($0) } ?? "No rate")
                .font(.subheadline)
                .foregroundStyle(.orange)
        }
    }
}
