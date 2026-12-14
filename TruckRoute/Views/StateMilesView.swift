import SwiftUI
import SwiftData

/// Miles by state or province for a quarter, for the fuel tax return.
struct StateMilesView: View {
    @Query(filter: #Predicate<Load> { $0.isDelivered }, sort: \Load.pickupDate, order: .reverse)
    private var delivered: [Load]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @State private var quarter = Quarter(containing: .now)

    private var entries: [StateMilesEntry] { delivered.map(StateMilesEntry.init) }

    var body: some View {
        let report = StateMilesReport(quarter: quarter, entries: entries)
        List {
            Section {
                Picker("Quarter", selection: $quarter) {
                    ForEach(StateMilesReport.quarters(for: entries)) { quarter in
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
                Section {
                    ForEach(report.rows) { row in
                        HStack {
                            Text(row.code)
                                .font(.subheadline.monospaced().weight(.semibold))
                                .frame(width: 36, alignment: .leading)
                            Text(row.name)
                            Spacer()
                            Text(Format.distance(row.distance, in: unit))
                                .monospacedDigit()
                        }
                    }
                    HStack {
                        Text("Total").fontWeight(.semibold)
                        Spacer()
                        Text(Format.distance(report.total, in: unit))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }
                } header: {
                    Text("\(report.loadCount) \(report.loadCount == 1 ? "load" : "loads") delivered")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if report.missingCount > 0 {
                            Text("\(report.missingCount) of them \(report.missingCount == 1 ? "has" : "have") no miles by state: delivered before these were kept, or the drive was never measured.")
                                .foregroundStyle(.orange)
                        }
                        Text("Worked out from the planned route, empty miles and the run home included, not from GPS. Check the totals against your odometer before you file.")
                    }
                }
            }
        }
        .navigationTitle("Miles by state")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !report.rows.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(
                        item: StateMilesExport(report: report),
                        preview: SharePreview("Miles by state, \(quarter.title) (CSV)")
                    ) {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}
