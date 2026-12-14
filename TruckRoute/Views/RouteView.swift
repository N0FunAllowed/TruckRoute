import SwiftUI
import SwiftData
import MapKit

struct RouteView: View {
    @Query(sort: \Load.pickupDate) private var allLoads: [Load]
    @Query private var places: [Place]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    /// Read so the route redraws when the currency is changed in Settings.
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @AppStorage(OperatingCosts.storageKey) private var costPerMeter = 0.0
    /// Read so the stale warning appears when driving-hour limits are toggled.
    @AppStorage(DrivingRules.storageKey) private var followsDrivingRules = true

    private var costs: OperatingCosts { OperatingCosts(perMeter: costPerMeter) }
    @Environment(RoutePlanner.self) private var planner
    @State private var isChoosingHomeBase = false
    @State private var isShowingSettings = false
    /// The board the Route tab last planned by itself, so a plan that failed
    /// isn't retried (and its alert shown again) on every visit. Changing
    /// the loads or the yard lets it try again; Plan route always does.
    @State private var autoPlannedSignature: Int?

    private var homeBase: Place? {
        places.first(where: \.isHomeBase)
    }

    /// Delivered loads are done; routing only what's still outstanding is what
    /// keeps replanning meaningful as loads pile up over time.
    private var loads: [Load] {
        allLoads.filter { !$0.isDelivered }
    }

    /// The board has moved on since this route was planned. The old plan stays
    /// on screen — it's still the last honest answer, and throwing it away
    /// mid-week would be worse — but it stops presenting itself as current.
    private var isStale: Bool {
        guard let homeBase else { return false }
        // The stored setting is passed in rather than read inside signature()
        // so this view depends on it and redraws the moment it's toggled.
        return planner.isStale(allLoads: allLoads, homeBase: homeBase, rules: followsDrivingRules ? .us : nil)
    }

    private var trip: TripState? {
        planner.route.map { TripProgress.state(route: $0, progress: LoadProgress.lookup(allLoads), finishedAt: TripFinish.date) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if homeBase == nil {
                    ContentUnavailableView {
                        Label("Set your home base", systemImage: "house")
                    } description: {
                        Text("Every route starts from your yard and comes back to it.")
                    } actions: {
                        Button("Set home base") { isChoosingHomeBase = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else if loads.isEmpty && planner.route?.stops.isEmpty != false {
                    ContentUnavailableView(
                        "Nothing to route",
                        systemImage: "map",
                        description: Text("Loads you add on the Loads tab show up here, ready to put in order.")
                    )
                } else if let route = planner.route {
                    routeDetail(route)
                } else {
                    ContentUnavailableView {
                        Label("No route yet", systemImage: "map")
                    } description: {
                        Text("Plan a route for the \(loads.count) load\(loads.count == 1 ? "" : "s") on the board.")
                    } actions: {
                        Button("Plan route", action: planRoute)
                            .buttonStyle(.borderedProminent)
                            .disabled(planner.isPlanning)
                    }
                    // Nothing on screen yet, so there's nothing to compare a
                    // plan against: just make one. Legs measured before, even
                    // in an earlier launch, are reused, so this is usually
                    // immediate. After a failure the button stays for a retry.
                    .onAppear {
                        guard let homeBase, planner.errorMessage == nil else { return }
                        let signature = RoutePlanner.signature(
                            loads: loads,
                            homeBase: homeBase,
                            rules: followsDrivingRules ? .us : nil
                        )
                        guard signature != autoPlannedSignature else { return }
                        autoPlannedSignature = signature
                        planRoute()
                    }
                }
            }
            .navigationTitle("Route")
            .sheet(isPresented: $isChoosingHomeBase) {
                HomeBaseSheet()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .toolbar {
                if let route = planner.route, !route.stops.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(
                            item: RouteShareDocument(route: route, unit: unit, costs: costs),
                            preview: SharePreview("Route sheet")
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if planner.route != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Replan", systemImage: "arrow.clockwise", action: planRoute)
                            .disabled(planner.isPlanning)
                    }
                }
            }
            .overlay {
                if planner.isPlanning {
                    ProgressView(planner.progressNote ?? "Planning…")
                        .padding()
                        .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            .alert(
                "Couldn't plan the route",
                isPresented: Binding(
                    get: { planner.errorMessage != nil },
                    set: { if !$0 { planner.dismissError() } }
                )
            ) {
                Button("OK") { }
            } message: {
                Text(planner.errorMessage ?? "")
            }
        }
    }

    private func routeDetail(_ route: PlannedRoute) -> some View {
        List {
            if isStale {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Loads or settings have changed since this was planned", systemImage: "exclamationmark.arrow.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text("The stops and times below are from the earlier plan.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Replan now", action: planRoute)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(planner.isPlanning)
                    }
                    .padding(.vertical, 2)
                }
            }

            if planner.wentOffline, route.unmeasuredLegs > 0 {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No internet connection")
                                .font(.subheadline.weight(.semibold))
                            Text("\(route.unmeasuredLegs) drive\(route.unmeasuredLegs == 1 ? "" : "s") couldn't be measured, so miles and arrival times are incomplete. Replan once you have signal.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "wifi.slash")
                    }
                    .foregroundStyle(.orange)
                }
            }

            Section {
                RouteStats(route: route, unit: unit, costs: costs)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    // Totals fill in as legs are measured; until they're all in,
                    // "0 mi" or a part-total would read as the answer.
                    .redacted(reason: planner.isPlanning ? .placeholder : [])
                // What the route pays means little until what it costs to
                // run is known, and Settings is a tab away; this goes there.
                if !costs.isSet, route.totalRate != nil {
                    Button("Set your cost per \(unit.abbreviation)", systemImage: "gearshape") {
                        isShowingSettings = true
                    }
                }
            }

            Section {
                RouteMapView(stops: route.stops)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                let phases = Dictionary(uniqueKeysWithValues: (trip?.stops ?? []).map { ($0.routeIndex, $0.phase) })
                ForEach(Array(route.stops.enumerated()), id: \.element.id) { index, stop in
                    RouteStopRow(index: index, stop: stop, unit: unit, costs: costs, phase: phases[index])
                }
            } header: {
                Text("\(route.workingStopCount) stop\(route.workingStopCount == 1 ? "" : "s")")
            } footer: {
                RouteSummary(route: route, unit: unit, costs: costs)
            }

            if !route.skipped.isEmpty {
                Section("Left out") {
                    ForEach(route.skipped) { skipped in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skipped.reference).font(.subheadline.bold())
                            Text(skipped.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func planRoute() {
        guard let homeBase else { return }
        let all = allLoads
        Task { await planner.planBoard(all, from: homeBase) }
    }
}

/// The handful of numbers a driver looks at first, big enough to read at a
/// glance, above the map and the stop-by-stop detail.
private struct RouteStats: View {
    let route: PlannedRoute
    let unit: DistanceUnit
    let costs: OperatingCosts
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            // Two columns of title-sized numbers don't fit at the largest
            // text sizes; stacking keeps every word whole.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    distance
                    driving
                    if route.totalRate != nil {
                        pays
                        keeps
                    }
                }
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow {
                        distance
                        driving
                    }
                    if route.totalRate != nil {
                        GridRow {
                            pays
                            keeps
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var distance: some View {
        StatTile(
            title: "Distance",
            value: Format.distance(route.totalDistance, in: unit),
            detail: route.emptyDistance > 0
                ? "\(Format.distance(route.emptyDistance, in: unit)) empty"
                : nil
        )
    }

    private var driving: some View {
        StatTile(
            title: "Driving",
            value: Format.duration(route.totalTravelTime),
            detail: "\(route.workingStopCount) stop\(route.workingStopCount == 1 ? "" : "s")"
        )
    }

    private var pays: some View {
        StatTile(
            title: "Pays",
            value: route.totalRate.map { Format.money($0) } ?? "—",
            detail: route.rate(per: unit).map { Format.rate($0, per: unit) },
            tint: .green
        )
    }

    @ViewBuilder
    private var keeps: some View {
        if let profit = route.profit(costs) {
            StatTile(
                title: "You keep",
                value: Format.money(profit),
                // With only tolls and lumper fees taken off, "you keep" would
                // otherwise read as take-home with fuel already paid.
                detail: costs.isSet
                    ? route.profit(per: unit, costs: costs).map { Format.rate($0, per: unit) }
                    : "Before running costs",
                tint: profit >= 0 ? .green : .red
            )
        } else {
            StatTile(
                title: "You keep",
                value: "—",
                detail: "Needs your cost per \(unit.abbreviation)"
            )
        }
    }
}

private struct StatTile: View {
    let title: LocalizedStringKey
    let value: String
    var detail: String? = nil
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct RouteSummary: View {
    let route: PlannedRoute
    let unit: DistanceUnit
    let costs: OperatingCosts

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if route.emptyDistance > 0, let share = route.deadheadShare {
                Text("\(Format.distance(route.loadedDistance, in: unit)) loaded · \(Format.distance(route.emptyDistance, in: unit)) empty (\(Format.percent(share)) deadhead)")
            }
            if costs.isSet, route.profit(costs) != nil {
                Text("Costs \(Format.money(route.totalCosts(costs))): \(Format.rate(costs.perUnit(unit), per: unit)) on every \(unit.singular) driven, plus each load's extras.")
                if let emptyCost = route.emptyMilesCost(costs), emptyCost > 0 {
                    Text("Driving empty cost you \(Format.money(emptyCost)), the run home included.")
                }
            }
            if route.unmeasuredLegs > 0 {
                Text("\(route.unmeasuredLegs) leg\(route.unmeasuredLegs == 1 ? "" : "s") couldn't be measured, so these totals are low.")
                    .foregroundStyle(.orange)
            }
            Text("Miles and drive times are car estimates; they don't account for truck restrictions.")
                .foregroundStyle(.secondary)
            if route.stopsWithUnknownSchedule > 0 {
                Text("\(route.stopsWithUnknownSchedule) \(route.stopsWithUnknownSchedule == 1 ? "stop has" : "stops have") no arrival time, because the drive there couldn't be measured.")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct RouteStopRow: View {
    let index: Int
    let stop: RouteStop
    let unit: DistanceUnit
    let costs: OperatingCosts
    /// How far the trip has got with this stop, from the Today tab.
    var phase: StopPhase? = nil
    @AppStorage(NavigationApp.storageKey) private var navigationApp = NavigationApp.appleMaps
    @Environment(\.openURL) private var openURL
    /// Grows with the text size so the stop number always fits inside it.
    @ScaledMetric(relativeTo: .caption) private var badgeSize = 24.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let travelTime = stop.travelTime, let distance = stop.distance {
                // A pickup at the yard itself has a leg of nothing; saying
                // "Empty 0 mi · 0 min" about it is just noise.
                if distance >= 100 || travelTime >= 60 {
                HStack(spacing: 4) {
                    if stop.isDeadheadLeg {
                        Image(systemName: "arrow.right.to.line")
                        Text("Empty \(Format.distance(distance, in: unit)) · \(Format.duration(travelTime))")
                    } else {
                        Text("Loaded \(Format.distance(distance, in: unit)) · \(Format.duration(travelTime))")
                    }
                }
                .font(.caption)
                .foregroundStyle(stop.isDeadheadLeg ? Color.orange : Color.secondary)
                }
                if let note = stop.requiredStopsNote {
                    Label("Driving limits: \(note)", systemImage: "bed.double")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
            } else if index > 0 {
                Text("No driving route found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Group {
                    if phase?.isDone == true {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                    } else {
                        Text("\(index)")
                            .font(.caption.monospacedDigit().bold())
                    }
                }
                .foregroundStyle(.white)
                .frame(minWidth: badgeSize, minHeight: badgeSize)
                .background(phase?.isDone == true ? Color.secondary : stop.kind.color, in: .circle)
                .accessibilityLabel(phase?.isDone == true ? "Stop \(index), done" : "Stop \(index)")

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(stop.kind.label)\(stop.loadReference.map { " · \($0)" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(stop.placeName).font(.subheadline.bold())
                        .strikethrough(phase?.isDone == true, color: .secondary)
                    Text(stop.address)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let day = stop.day {
                        Text(Format.day(day))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if stop.hasUnknownSchedule {
                        Label("Arrival unknown — drive time unavailable", systemImage: "questionmark.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if let arrival = stop.scheduledArrival {
                        // An HStack rather than a Label: a Label's icon
                        // column left a wide gap before a short time.
                        HStack(spacing: 4) {
                            Image(systemName: stop.isLate ? "exclamationmark.triangle.fill" : "clock")
                            Text(Format.time(arrival, listedUnder: stop.day))
                            if stop.isLate {
                                Text("· late")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(stop.isLate ? Color.red : Color.secondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(stop.isLate
                            ? "Arrives \(Format.time(arrival, listedUnder: stop.day)), late"
                            : "Arrives \(Format.time(arrival, listedUnder: stop.day))")
                    } else if stop.kind == .start, let departure = stop.scheduledDeparture {
                        // With the weekday: the yard has no day heading of
                        // its own, and the route may start days from now.
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                            Text("Leave \(Format.time(departure, listedUnder: nil))")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                    }
                    if let rate = stop.loadRate, stop.kind == .dropoff {
                        Text(stop.rate(per: unit).map { "\(Format.money(rate)) · \(Format.rate($0, per: unit))" }
                            ?? Format.money(rate))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    if let profit = stop.profit(costs) {
                        Text("You keep \(Format.money(profit))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(profit >= 0 ? Color.green : Color.red)
                    }
                }

                Spacer()

                Button("Directions", systemImage: "arrow.triangle.turn.up.right.circle") {
                    openInMaps()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
    }

    private func openInMaps() {
        navigationApp.openDirections(
            to: stop.coordinate,
            name: stop.placeName.isEmpty ? stop.address : stop.placeName,
            openURL: openURL
        )
    }
}
