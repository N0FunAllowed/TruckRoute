import SwiftUI
import SwiftData

/// "Is this load worth it?" on the load form: plans the load's pickup day with
/// and without it and shows what it changes, before anything is saved.
struct LoadCheckSection: View {
    /// The load as it stands in the form. Nil until it has both ends.
    let candidate: PlanLoad?
    /// The load being edited, so it isn't counted twice. Nil when adding.
    let editing: Load?

    @Query(sort: \Load.pickupDate) private var allLoads: [Load]
    @Query private var places: [Place]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @AppStorage(OperatingCosts.storageKey) private var costPerMeter = 0.0
    @AppStorage(Currency.storageKey) private var currencyCode = ""

    @State private var planner = RoutePlanner()
    @State private var isChecking = false
    @State private var result: LoadComparison?
    @State private var errorMessage: String?
    /// What `result` was worked out for, so an edit after checking hides a
    /// verdict that no longer matches the form.
    @State private var checkedFingerprint: String?

    private var homeBase: Place? { places.first(where: \.isHomeBase) }
    private var costs: OperatingCosts { OperatingCosts(perMeter: costPerMeter) }

    var body: some View {
        Section {
            Button {
                Task { await check() }
            } label: {
                HStack {
                    Label("Check against that day", systemImage: "scalemass")
                    if isChecking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(candidate == nil || homeBase == nil || isChecking)

            if let result, checkedFingerprint == fingerprint {
                verdict(result)
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Is it worth it?")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        if homeBase == nil { return "Set a home base in Settings to check loads." }
        if candidate == nil { return "Pick a pickup and drop-off first." }
        return "Plans the pickup day from your home base with and without this load, alongside the other loads picked up that day."
    }

    @ViewBuilder
    private func verdict(_ comparison: LoadComparison) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let profit = comparison.addedProfit(costs) {
                Text(profit >= 0
                     ? "Adds \(Format.money(profit)) to what you keep"
                     : "Costs you \(Format.money(-profit)) more than it pays")
                    .font(.headline)
                    .foregroundStyle(profit >= 0 ? Color.green : Color.red)
            } else {
                Text("Adds \(Format.money(comparison.addedPay)) in pay")
                    .font(.headline)
            }
            Text("\(signed(comparison.addedDistance)) driving, \(signed(comparison.addedEmptyDistance)) empty, \(comparison.addedDriveTime < 0 ? "−" : "+")\(Format.duration(abs(comparison.addedDriveTime)))")
            if let rate = comparison.addedRate(per: unit) {
                Text("Earns \(Format.rate(rate, per: unit)) on the \(unit.singular)s it adds")
            }
            if comparison.addedProfit(costs) == nil {
                Text("Add your cost per \(unit.singular) in Settings to see what you'd keep.")
                    .foregroundStyle(.secondary)
            }
            if !comparison.isComplete {
                Text("Some drives couldn't be measured, so these numbers are rough.")
                    .foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
    }

    private func signed(_ distance: Double) -> String {
        let text = Format.distance(abs(distance), in: unit)
        return distance < 0 ? "−\(text)" : "+\(text)"
    }

    /// Changes whenever anything that affects the answer does.
    private var fingerprint: String? {
        guard let candidate else { return nil }
        return [
            candidate.pickup?.address ?? "",
            candidate.dropoff?.address ?? "",
            "\(candidate.pickupDate.timeIntervalSince1970)",
            "\(candidate.rate ?? -1)",
            "\(candidate.extraCost ?? -1)",
        ].joined(separator: "|")
    }

    private func check() async {
        guard let candidate, let homeBase else { return }
        isChecking = true
        errorMessage = nil
        defer { isChecking = false }

        let day = Calendar.current.startOfDay(for: candidate.pickupDate)
        let others = allLoads
            .filter { !$0.isDelivered && $0 !== editing }
            .filter { Calendar.current.startOfDay(for: $0.pickupDate) == day }
            .map(PlanLoad.init)

        do {
            let without = try await planner.evaluate(others, from: homeBase)
            let with = try await planner.evaluate(others + [candidate], from: homeBase)
            result = LoadComparison(without: without, with: with)
            checkedFingerprint = fingerprint
        } catch {
            result = nil
            errorMessage = error.localizedDescription
        }
    }
}
