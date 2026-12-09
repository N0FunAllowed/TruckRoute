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
    @State private var planner = RoutePlanner()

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
        guard let planned = planner.plannedSignature, let homeBase else { return false }
        // The stored setting is passed in rather than read inside signature()
        // so this view depends on it and redraws the moment it's toggled.
        return planned != RoutePlanner.signature(
            loads: loads,
            homeBase: homeBase,
            rules: followsDrivingRules ? .us : nil
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if homeBase == nil {
                    ContentUnavailableView(
                        "Set your home base",
                        systemImage: "house",
                        description: Text("The route starts from your yard. Pick it in Settings.")
                    )
                } else if loads.isEmpty {
                    ContentUnavailableView(
                        "Nothing to route",
                        systemImage: "map",
                        description: Text("Add some loads first.")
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
                    }
                }
            }
            .navigationTitle("Route")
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

            Section {
                RouteMapView(stops: route.stops)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                ForEach(Array(route.stops.enumerated()), id: \.element.id) { index, stop in
                    RouteStopRow(index: index, stop: stop, unit: unit, costs: costs)
                }
            } header: {
                Text("\(route.workingStopCount) stops")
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
        let planned = loads
        Task {
            await planner.plan(loads: planned, from: homeBase)
            // Only from a plan that just succeeded: after a failure the route
            // on screen is the previous one, and its miles may be stale.
            if planner.errorMessage == nil, let route = planner.route {
                Load.recordMiles(from: route, onto: planned)
            }
        }
    }
}

private struct RouteSummary: View {
    let route: PlannedRoute
    let unit: DistanceUnit
    let costs: OperatingCosts

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(Format.distance(route.totalDistance, in: unit)) · \(Format.duration(route.totalTravelTime)) driving")
            if route.emptyDistance > 0, let share = route.deadheadShare {
                Text("\(Format.distance(route.loadedDistance, in: unit)) loaded · \(Format.distance(route.emptyDistance, in: unit)) empty (\(Format.percent(share)) deadhead)")
            }
            if let total = route.totalRate, let perUnit = route.rate(per: unit) {
                Text("\(Format.money(total)) · \(Format.rate(perUnit, per: unit)) loaded + empty")
                    .fontWeight(.semibold)
            }
            if let profit = route.profit(costs) {
                Text("Costs \(Format.money(route.totalCosts(costs))) · you keep \(Format.money(profit))"
                    + (route.profit(per: unit, costs: costs).map { " · \(Format.rate($0, per: unit))" } ?? ""))
                    .fontWeight(.semibold)
                    .foregroundStyle(profit >= 0 ? Color.green : Color.red)
                if let emptyCost = route.emptyMilesCost(costs), emptyCost > 0 {
                    Text("Empty miles cost you \(Format.money(emptyCost)), the run home included.")
                }
            } else if route.totalRate != nil {
                Text("Add your cost per \(unit.singular) in Settings to see what you keep.")
            }
            if route.unmeasuredLegs > 0 {
                Text("\(route.unmeasuredLegs) leg\(route.unmeasuredLegs == 1 ? "" : "s") couldn't be measured, so these totals are low.")
                    .foregroundStyle(.orange)
            }
            Text("Miles and drive times are car estimates; they don't account for truck restrictions.")
                .foregroundStyle(.secondary)
            if route.stopsWithUnknownSchedule > 0 {
                Text("\(route.stopsWithUnknownSchedule) stop\(route.stopsWithUnknownSchedule == 1 ? "" : "s") have no arrival time, because the drive to them couldn't be measured.")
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
    @AppStorage(NavigationApp.storageKey) private var navigationApp = NavigationApp.appleMaps
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let travelTime = stop.travelTime, let distance = stop.distance {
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
                Text("\(index)")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(color, in: .circle)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(stop.kind.label)\(stop.loadReference.map { " · \($0)" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(stop.placeName).font(.subheadline.bold())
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
                        Label(
                            Format.time(arrival, listedUnder: stop.day),
                            systemImage: stop.isLate ? "exclamationmark.triangle.fill" : "clock"
                        )
                        .font(.caption)
                        .foregroundStyle(stop.isLate ? Color.red : Color.secondary)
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

    private var color: Color {
        switch stop.kind {
        case .start, .end: .gray
        case .pickup: .blue
        case .dropoff: .green
        }
    }

    private func openInMaps() {
        if let url = navigationApp.directionsURL(to: stop.coordinate) {
            openURL(url)
            return
        }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: stop.coordinate))
        item.name = stop.placeName.isEmpty ? stop.address : stop.placeName
        item.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ])
    }
}
