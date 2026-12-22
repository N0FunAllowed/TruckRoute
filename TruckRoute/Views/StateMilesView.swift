import SwiftUI
import SwiftData

/// Miles and fuel by state or province for a quarter, for the fuel tax
/// (IFTA) return.
struct StateMilesView: View {
    @Query(filter: #Predicate<Load> { $0.isDelivered }, sort: \Load.pickupDate, order: .reverse)
    private var delivered: [Load]
    @Query(sort: \FuelPurchase.date, order: .reverse) private var purchases: [FuelPurchase]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @State private var quarter = Quarter(containing: .now)

    private var entries: [StateMilesEntry] { delivered.map(StateMilesEntry.init) }
    private var fuel: [FuelEntry] { purchases.map(FuelEntry.init) }

    var body: some View {
        let report = StateMilesReport(quarter: quarter, entries: entries, fuel: fuel)
        List {
            Section {
                Picker("Quarter", selection: $quarter) {
                    ForEach(StateMilesReport.quarters(for: entries, fuel: fuel)) { quarter in
                        Text("\(quarter.title) (\(quarter.months))").tag(quarter)
                    }
                }
            }

            if report.rows.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No miles for \(quarter.title)",
                        systemImage: "map",
                        description: Text(report.loadCount == 0
                            ? "Loads delivered this quarter show up here with the miles driven in each state."
                            : "None of this quarter's loads have miles by state yet. They're worked out after the route is planned, while the app is open.")
                    )
                }
            } else {
                summary(report)

                Section {
                    ForEach(report.rows) { row in
                        StateRow(row: row, used: report.fuelUsed(row), unit: unit)
                    }
                } header: {
                    Text("\(report.loadCount) \(report.loadCount == 1 ? "load" : "loads") delivered")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if report.missingCount > 0 {
                            Text("\(report.missingCount) of them \(report.missingCount == 1 ? "has" : "have") no miles by state: delivered before these were kept, or the drive was never measured.")
                                .foregroundStyle(.orange)
                        }
                        if report.economy != nil {
                            Text("Used is each state's miles at the quarter's average; bought is from the fuel log. Where more was used than bought, that state is owed tax on the difference; where less, it's a credit.")
                        }
                        Text("Miles are worked out from the planned route, empty miles and the run home included, not from GPS. Check the totals against your odometer and receipts before you file.")
                    }
                }
            }

            Section {
                NavigationLink {
                    FuelLogView()
                } label: {
                    LabeledContent {
                        Text(report.fuelCount == 0 ? "None this quarter" : "\(report.fuelCount) this quarter")
                    } label: {
                        Label("Fuel log", systemImage: "fuelpump")
                    }
                }
            }
        }
        .navigationTitle("Fuel tax (IFTA)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !report.rows.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(
                        item: StateMilesExport(report: report),
                        preview: SharePreview("Miles and fuel by state, \(quarter.title) (CSV)")
                    ) {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ report: StateMilesReport) -> some View {
        Section {
            LabeledContent("Distance", value: Format.distance(report.total, in: unit))
            LabeledContent("Fuel bought") {
                Text(report.totalFuel > 0 ? Format.fuel(report.totalFuel, in: unit, decimals: 0) : "None logged")
                    .foregroundStyle(report.totalFuel > 0 ? Color.secondary : Color.orange)
            }
            if let economy = Format.economy(distance: report.total, litres: report.totalFuel, in: unit) {
                LabeledContent("Average", value: economy)
            }
        } footer: {
            if report.totalFuel == 0 {
                Text("Add this quarter's fill-ups to the fuel log to see the fuel used and bought in each state.")
            } else if report.unplacedFuel > 0 {
                Text("\(Format.fuel(report.unplacedFuel, in: unit, decimals: 0)) of it has no state set, so it isn't credited anywhere yet.")
                    .foregroundStyle(.orange)
            }
        }
        .monospacedDigit()
    }
}

private struct StateRow: View {
    let row: StateMilesReport.Row
    let used: Double?
    let unit: DistanceUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.code)
                    .font(.subheadline.monospaced().weight(.semibold))
                    .frame(width: 36, alignment: .leading)
                Text(row.name)
                Spacer()
                Text(Format.distance(row.distance, in: unit))
                    .monospacedDigit()
            }
            if used != nil || row.fuelBought > 0 {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.leading, 44)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let used { parts.append("Used \(Format.fuel(used, in: unit, decimals: 0))") }
        parts.append("bought \(Format.fuel(row.fuelBought, in: unit, decimals: 0))")
        if let used {
            let net = used - row.fuelBought
            let amount = Format.fuel(abs(net), in: unit, decimals: 0)
            if FuelVolume.amount(abs(net), in: unit) >= 0.5 {
                parts.append(net > 0 ? "owed on \(amount)" : "credit \(amount)")
            }
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
