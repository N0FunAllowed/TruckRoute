import SwiftUI
import SwiftData

/// "Is this load worth it?" on the load form: plans the outstanding week with
/// and without the load and shows what it changes, before anything is saved.
///
/// The whole week, not just the load's day: each day starts wherever the
/// previous one left the truck, so a load can change the empty run into the
/// next morning as much as its own day. Planning the week from the yard is
/// what the Route tab does too, so the two agree.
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
                    Label("Check against my week", systemImage: "scalemass")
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
        return "Plans your outstanding week with and without this load, the way the Route tab does, and shows the difference. The first check can take a little while; drives already measured are reused."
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

        let others = allLoads
            .filter { !$0.isDelivered && $0 !== editing }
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
