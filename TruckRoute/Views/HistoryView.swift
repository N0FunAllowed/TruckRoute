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

    private var costs: OperatingCosts { OperatingCosts(perMeter: costPerMeter) }

    private var awaitingPayment: [Load] { delivered.filter { !$0.isPaid } }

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

                        if !awaitingPayment.isEmpty {
                            Section {
                                ForEach(awaitingPayment) { load in
                                    UnpaidRow(load: load)
                                        .swipeActions(edge: .leading) {
                                            Button("Mark paid") { load.isPaid = true }
                                                .tint(.green)
                                        }
                                        .contextMenu {
                                            Button("Mark paid", systemImage: "dollarsign.circle") {
                                                load.isPaid = true
                                            }
                                        }
                                }
                            } header: {
                                Text("Waiting on payment · \(Format.money(awaitingPayment.compactMap(\.rate).reduce(0, +)))")
                            } footer: {
                                Text("Swipe right on a load, or touch and hold it, when the money comes in.")
                            }
                        }

                        Section {
                            ForEach(groups) { group in
                                HistoryRow(totals: group, unit: unit, costs: costs)
                            }
                        }
                    }
                }
            }
            .navigationTitle("History")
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

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(load.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(load.pickupDate.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(load.rate.map { Format.money($0) } ?? "No rate")
                .font(.subheadline)
                .foregroundStyle(.orange)
        }
    }
}
