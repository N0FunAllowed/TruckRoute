import Foundation
import CoreLocation
import MapKit
import Observation

@MainActor
@Observable
final class RoutePlanner {
    private(set) var route: PlannedRoute?
    private(set) var isPlanning = false
    private(set) var progressNote: String?
    private(set) var errorMessage: String?
    /// Set when the last plan found there was no connection, so the Route
    /// tab can say why legs are missing instead of leaving it to guess.
    private(set) var wentOffline = false

    /// Fingerprint of the loads and yard the current route was built from, so
    /// the Route tab can tell when what's on screen no longer matches the
    /// board. Nil when nothing has been planned yet.
    private(set) var plannedSignature: Int?
    /// The loads the current route was planned with. A load on it that's
    /// since been delivered is still part of the plan, not a change to it:
    /// see `boardLoads(from:)`.
    private(set) var plannedLoadIDs: Set<ObjectIdentifier> = []
    /// Held so a deleted load's memory can't go to a new load while the
    /// route still names it: stops know their load by `ObjectIdentifier`.
    @ObservationIgnored private var plannedLoads: [Load] = []

    private let coordinateResolver: LoadCoordinateResolver

    /// When the last directions request was sent, so the next one can wait out
    /// the remainder of `directionsInterval` rather than piling on. Shared by
    /// every planner: MapKit's limit is per app, and the Route tab can still be
    /// measuring while the load form runs its own check.
    private static var lastDirectionsRequest: ContinuousClock.Instant?

    init(coordinateResolver: LoadCoordinateResolver = .live) {
        self.coordinateResolver = coordinateResolver
    }

    /// Orders the week's loads and measures each leg, publishing progress and
    /// the route as it goes. This is what the Route tab runs.
    ///
    /// Loads are grouped by pickup day so the truck never runs a Friday load on
    /// Monday. `RouteOrdering` then decides the order within each day — see
    /// there for the two rules it applies.
    /// False when it didn't plan: one was already running, or it failed.
    @discardableResult
    func plan(loads: [Load], from homeBase: Place) async -> Bool {
        guard !isPlanning else { return false }
        isPlanning = true
        errorMessage = nil
        defer {
            isPlanning = false
            progressNote = nil
        }

        // Recorded only alongside the route it describes. Stamping it up front
        // meant a plan that failed (home base not found) marked the *previous*
        // route as current, hiding the stale warning on a route that no longer
        // matched the board.
        let signature = Self.signature(loads: loads, homeBase: homeBase)
        let ids = Set(loads.map(ObjectIdentifier.init))

        guard !loads.isEmpty else {
            route = PlannedRoute()
            plannedSignature = signature
            plannedLoadIDs = ids
            plannedLoads = loads
            return true
        }

        do {
            _ = try await build(loads.map(PlanLoad.init), from: homeBase, publishing: true, signature: signature)
            plannedLoadIDs = ids
            plannedLoads = loads
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Plans loads without touching anything the Route tab shows: no progress,
    /// no published route, no fingerprint. For "what if" questions, like
    /// whether a load is worth adding to a day.
    func evaluate(_ loads: [PlanLoad], from homeBase: Place) async throws -> PlannedRoute {
        guard !loads.isEmpty else { return PlannedRoute() }
        return try await build(loads, from: homeBase, publishing: false, signature: nil)
    }

    private func build(
        _ loads: [PlanLoad],
        from homeBase: Place,
        publishing: Bool,
        signature: Int?
    ) async throws -> PlannedRoute {
        if publishing {
            progressNote = "Looking up addresses…"
            wentOffline = false
        }
        isOfflineThisPlan = false
        let start: CLLocationCoordinate2D
        do {
            start = try await coordinateResolver.resolve(homeBase)
        } catch GeocodingError.offline {
            throw PlanningError.offline
        } catch GeocodingError.busy {
            throw GeocodingError.busy
        } catch {
            throw PlanningError.homeBaseNotFound(homeBase.displayName)
        }

        var routable: [(load: PlanLoad, pickup: CLLocationCoordinate2D, dropoff: CLLocationCoordinate2D)] = []
        var skipped: [SkippedLoad] = []

        for load in loads {
            guard let pickup = load.pickup, let dropoff = load.dropoff else {
                skipped.append(SkippedLoad(
                    reference: load.displayName,
                    reason: "No pickup or drop-off set."
                ))
                continue
            }
            do {
                routable.append((
                    load,
                    try await coordinateResolver.resolve(pickup),
                    try await coordinateResolver.resolve(dropoff)
                ))
            } catch {
                skipped.append(SkippedLoad(
                    reference: load.displayName,
                    reason: error.localizedDescription
                ))
            }
        }

        var stops = [RouteStop(
            kind: .start,
            placeName: homeBase.displayName,
            address: homeBase.address,
            coordinate: start,
            loadReference: nil,
            day: nil,
            loadRate: nil
        )]

        let calendar = Calendar.current
        let byDay = Dictionary(grouping: routable) {
            calendar.startOfDay(for: $0.load.pickupDate)
        }

        var current = start
        for day in byDay.keys.sorted() {
            let dayLoads = byDay[day] ?? []
            let ordered = RouteOrdering.order(
                dayLoads.map {
                    OrderableLoad(
                        pickupOpens: $0.load.pickupDate,
                        pickup: $0.pickup,
                        dropoff: $0.dropoff
                    )
                },
                from: current,
                calendar: calendar
            )

            for index in ordered {
                let entry = dayLoads[index]
                stops.append(RouteStop(
                    kind: .pickup,
                    placeName: entry.load.pickup?.displayName ?? "",
                    address: entry.load.pickup?.address ?? "",
                    coordinate: entry.pickup,
                    loadReference: entry.load.displayName,
                    day: day,
                    loadRate: entry.load.rate,
                    loadExtraCost: entry.load.extraCost,
                    windowStart: entry.load.pickupDate,
                    deadline: entry.load.pickupWindowEnd,
                    serviceDurationMinutes: entry.load.serviceDurationMinutes
                ))
                stops[stops.count - 1].loadID = entry.load.loadID
                stops.append(RouteStop(
                    kind: .dropoff,
                    placeName: entry.load.dropoff?.displayName ?? "",
                    address: entry.load.dropoff?.address ?? "",
                    coordinate: entry.dropoff,
                    loadReference: entry.load.displayName,
                    day: day,
                    loadRate: entry.load.rate,
                    loadExtraCost: entry.load.extraCost,
                    windowStart: entry.load.deliveryWindowStart,
                    deadline: entry.load.deliveryWindowEnd ?? entry.load.deliveryDate,
                    serviceDurationMinutes: entry.load.serviceDurationMinutes
                ))
                stops[stops.count - 1].loadID = entry.load.loadID
                current = entry.dropoff
            }
        }

        // The empty run home is real deadhead, so the day isn't costed
        // honestly without it.
        if stops.count > 1 {
            stops.append(RouteStop(
                kind: .end,
                placeName: homeBase.displayName,
                address: homeBase.address,
                coordinate: start,
                loadReference: nil,
                day: nil,
                loadRate: nil
            ))
        }

        var working = PlannedRoute(stops: stops, skipped: skipped)
        if publishing {
            route = working
            plannedSignature = signature
        }
        await measureLegs(&working, publishing: publishing)
        return working
    }

    func clear() {
        route = nil
        plannedSignature = nil
        plannedLoadIDs = []
        plannedLoads = []
        errorMessage = nil
    }

    /// Plans what's still on the board and, once it's measured, writes each
    /// load's miles onto it, then works out its miles by state in the
    /// background. What the Today and Route tabs run.
    func planBoard(_ allLoads: [Load], from homeBase: Place) async {
        // Another plan is running (launch and the Today tab both ask):
        // its route isn't measured yet, so nothing here to record from.
        guard !isPlanning else { return }
        stateMilesTask?.cancel()
        let planned = allLoads.filter { !$0.isDelivered }
        // Only from a plan that just succeeded: after a failure the route
        // on screen is the previous one, and its miles may be stale.
        if await plan(loads: planned, from: homeBase), let route {
            Load.recordMiles(from: route, onto: planned)
            stateMilesTask?.cancel()
            stateMilesTask = Task {
                await StateMilesRecorder.record(route: route, onto: planned)
            }
        }
    }

    /// Miles by state for the last plan, still being worked out. Cancelled
    /// by the next plan, which starts its own.
    @ObservationIgnored private var stateMilesTask: Task<Void, Never>?

    /// The loads a plan of the board would cover now: everything not yet
    /// delivered, plus anything delivered since the current route was
    /// planned. Delivering a load on the route is working through the plan,
    /// not changing it, so it mustn't make the route look stale.
    func boardLoads(from allLoads: [Load]) -> [Load] {
        allLoads.filter { !$0.isDelivered || plannedLoadIDs.contains(ObjectIdentifier($0)) }
    }

    /// The board has moved on since the route was planned.
    func isStale(allLoads: [Load], homeBase: Place, rules: DrivingRules?) -> Bool {
        guard let plannedSignature else { return false }
        return plannedSignature != Self.signature(loads: boardLoads(from: allLoads), homeBase: homeBase, rules: rules)
    }

    func dismissError() {
        errorMessage = nil
    }

    /// A fingerprint of everything a plan depends on.
    ///
    /// Compared against `plannedSignature` to spot a route that's gone stale:
    /// editing a load's times, swapping an address or adding a new one all
    /// leave the old plan on screen looking authoritative when it no longer
    /// describes the week. Delivery isn't part of it: which loads are on the
    /// board is decided by `boardLoads(from:)`, and a load delivered off the
    /// route is just progress through it.
    ///
    /// Per-load hashes are sorted before being combined so the result doesn't
    /// depend on the order the query happened to return. It's only ever
    /// compared with another value from the same process, which is all
    /// `Hasher` guarantees.
    ///
    /// Loads are identified by object, not `persistentModelID`: a load that
    /// hasn't been saved yet carries a temporary ID that changes when SwiftData
    /// autosaves, which it often does mid-plan. Hashing that ID made the very
    /// first plan after adding a load report itself stale. Every screen that
    /// asks holds the loads in a query, so the context hands back the same
    /// instance for a given row for as long as the comparison needs it.
    ///
    /// Places are identified by what's in them instead. A place reached only
    /// through a load's `pickup` isn't held by anything, and SwiftData hands
    /// back a fresh object for it on each read, so its identity drifted and
    /// the route on the Today tab called itself stale a moment after it was
    /// planned. Two places with the same name and address route the same
    /// anyway.
    /// `rules` is part of it because turning driving-hour limits on or off
    /// changes every arrival time, so a route planned the other way is stale.
    static func signature(loads: [Load], homeBase: Place, rules: DrivingRules? = DrivingRules.current()) -> Int {
        var perLoad: [Int] = []
        for load in loads {
            var hasher = Hasher()
            hasher.combine(ObjectIdentifier(load))
            hasher.combine(load.pickup?.displayName)
            hasher.combine(load.dropoff?.displayName)
            hasher.combine(load.pickup?.address)
            hasher.combine(load.dropoff?.address)
            hasher.combine(load.pickupDate)
            hasher.combine(load.pickupWindowEnd)
            hasher.combine(load.deliveryDate)
            hasher.combine(load.deliveryWindowStart)
            hasher.combine(load.deliveryWindowEnd)
            hasher.combine(load.serviceDurationMinutes)
            hasher.combine(load.rate)
            hasher.combine(load.extraCost)
            perLoad.append(hasher.finalize())
        }

        var hasher = Hasher()
        hasher.combine(homeBase.displayName)
        hasher.combine(homeBase.address)
        hasher.combine(rules != nil)
        for value in perLoad.sorted() {
            hasher.combine(value)
        }
        return hasher.finalize()
    }

    /// Fills in drive time, distance and the drawable polyline for each leg.
    /// A leg that MapKit can't route (islands, bad address, throttling) stays
    /// nil rather than falling back to a straight line that would understate
    /// the real drive.
    private func measureLegs(_ working: inout PlannedRoute, publishing: Bool) async {
        for index in working.stops.indices.dropFirst() {
            if publishing {
                progressNote = "Measuring leg \(index) of \(working.stops.count - 1)…"
            }

            if let leg = await drivingRoute(
                from: working.stops[index - 1].coordinate,
                to: working.stops[index].coordinate
            ) {
                working.stops[index].travelTime = leg.travelTime
                working.stops[index].distance = leg.distance
                working.stops[index].polyline = leg.polyline
            }
            if publishing { route = working }
        }

        working.assignLoadMiles()
        working.stops = RouteScheduler.schedule(working.stops, rules: DrivingRules.current())
        if publishing { route = working }
    }

    /// A measured leg, kept so the same drive isn't asked for twice. Checking
    /// a load against a day plans that day twice, with and without it, and
    /// most of the legs are the same; replanning an unchanged week asks for
    /// the same legs again too. MapKit's times here aren't traffic-aware, so
    /// a remembered leg is as good as a fresh one.
    private struct MeasuredLeg {
        let travelTime: TimeInterval
        let distance: CLLocationDistance
        let polyline: MKPolyline
    }

    /// Shared by every planner in the app, so the load form's check reuses
    /// the drives the Route tab already measured instead of asking again.
    /// Starts from what earlier launches measured (see `LegStore`), so
    /// replanning an unchanged week after the app was closed is immediate
    /// and asks MapKit for nothing.
    private static var legCache: [String: MeasuredLeg] = LegStore.shared.load().mapValues {
        MeasuredLeg(
            travelTime: $0.travelTime,
            distance: $0.distance,
            polyline: MKPolyline(coordinates: $0.coordinates, count: $0.coordinates.count)
        )
    }

    nonisolated static func legKey(_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D) -> String {
        // About a metre of precision: the same place geocodes to the same spot.
        String(format: "%.5f,%.5f>%.5f,%.5f", from.latitude, from.longitude, to.latitude, to.longitude)
    }

    /// MapKit throttles directions requests and starts refusing them once they
    /// come back to back. A refused leg isn't an error the user sees — it just
    /// goes unmeasured, understating the miles, the rate per mile and the
    /// schedule. A 25-load week is 51 legs, so firing them off as fast as they
    /// complete runs straight into that limit.
    ///
    /// Apple doesn't publish the ceiling; roughly 50 requests a minute is the
    /// figure that holds up in practice, so requests are spaced to stay under
    /// it. This is the slow part of planning, which is why `plan` reports
    /// progress per leg.
    private static let directionsInterval: Duration = .milliseconds(1_250)

    /// Once one request has failed for want of a connection, the rest of
    /// this plan doesn't try: each would otherwise sit through both attempts
    /// and their waits, several seconds a leg, before giving up the same way.
    @ObservationIgnored private var isOfflineThisPlan = false

    /// Whether a directions failure means there's no connection at all, as
    /// opposed to a road route not existing or MapKit throttling.
    nonisolated static func isOffline(_ error: Error) -> Bool {
        let offlineCodes: Set<Int> = [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorDataNotAllowed,
            NSURLErrorCannotFindHost,
            NSURLErrorInternationalRoamingOff,
        ]
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSURLErrorDomain, offlineCodes.contains(error.code) { return true }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private func drivingRoute(
        from source: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> MeasuredLeg? {
        let key = Self.legKey(source, destination)
        if let known = Self.legCache[key] { return known }
        guard !isOfflineThisPlan else { return nil }

        // Two attempts: one paced normally, and if that was refused anyway, one
        // after a longer wait. Backing off further would cost more than the leg
        // is worth — it's reported as unmeasured instead.
        for attempt in 0..<2 {
            await pace(extra: attempt > 0 ? .seconds(3) : .zero)

            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: source))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
            request.transportType = .automobile

            let response: MKDirections.Response
            do {
                response = try await MKDirections(request: request).calculate()
            } catch {
                if Self.isOffline(error) {
                    isOfflineThisPlan = true
                    wentOffline = true
                    return nil
                }
                continue
            }
            if let route = response.routes.first {
                let leg = MeasuredLeg(
                    travelTime: route.expectedTravelTime,
                    distance: route.distance,
                    polyline: route.polyline
                )
                Self.legCache[key] = leg
                LegStore.shared.remember(key: key, leg: StoredLeg(
                    travelTime: leg.travelTime,
                    distance: leg.distance,
                    polyline: leg.polyline
                ))
                return leg
            }
        }
        return nil
    }

    /// Sleeps until at least `directionsInterval` (plus `extra`) has passed
    /// since the last directions request from any planner.
    private func pace(extra: Duration) async {
        let gap = Self.directionsInterval + extra
        let now = ContinuousClock.now
        // Claims the next slot before sleeping, so a second planner waiting
        // at the same time queues behind this one instead of firing with it.
        let slot = Self.lastDirectionsRequest.map { max(now, $0 + gap) } ?? now
        Self.lastDirectionsRequest = slot
        if slot > now {
            try? await Task.sleep(until: slot, clock: .continuous)
        }
    }
}

/// Why a plan couldn't be made at all, as opposed to a load being left out.
enum PlanningError: LocalizedError {
    case homeBaseNotFound(String)
    case offline

    var errorDescription: String? {
        switch self {
        case .homeBaseNotFound(let name):
            "Couldn't find the address for \(name), your home base. Check it on the Addresses tab."
        case .offline:
            "Couldn't reach Apple Maps, which planning needs for addresses and drive times. Check your connection, or wait a minute and try again."
        }
    }
}

/// What planning needs from a load, as a plain value.
///
/// The planner used to take `Load` itself, which is a SwiftData model. A load
/// that's only being considered (typed into the form, not saved) can't safely
/// be one: pointing a new model at saved places can insert it into the store.
/// Saved loads convert with `init(_:)`; the form builds one from its fields.
struct PlanLoad {
    var displayName: String
    var pickup: Place?
    var dropoff: Place?
    var pickupDate: Date
    var pickupWindowEnd: Date?
    var deliveryDate: Date?
    var deliveryWindowStart: Date?
    var deliveryWindowEnd: Date?
    var serviceDurationMinutes: Int
    var rate: Double?
    var extraCost: Double?
    /// The saved load this came from, if any. Nil for a load still in the form.
    var loadID: ObjectIdentifier?

    init(
        displayName: String,
        pickup: Place?,
        dropoff: Place?,
        pickupDate: Date,
        pickupWindowEnd: Date? = nil,
        deliveryDate: Date? = nil,
        deliveryWindowStart: Date? = nil,
        deliveryWindowEnd: Date? = nil,
        serviceDurationMinutes: Int = Load.defaultServiceDurationMinutes,
        rate: Double? = nil,
        extraCost: Double? = nil
    ) {
        self.displayName = displayName
        self.pickup = pickup
        self.dropoff = dropoff
        self.pickupDate = pickupDate
        self.pickupWindowEnd = pickupWindowEnd
        self.deliveryDate = deliveryDate
        self.deliveryWindowStart = deliveryWindowStart
        self.deliveryWindowEnd = deliveryWindowEnd
        self.serviceDurationMinutes = serviceDurationMinutes
        self.rate = rate
        self.extraCost = extraCost
    }

    init(_ load: Load) {
        self.init(
            displayName: load.displayName,
            pickup: load.pickup,
            dropoff: load.dropoff,
            pickupDate: load.pickupDate,
            pickupWindowEnd: load.pickupWindowEnd,
            deliveryDate: load.deliveryDate,
            deliveryWindowStart: load.deliveryWindowStart,
            deliveryWindowEnd: load.deliveryWindowEnd,
            serviceDurationMinutes: load.serviceDurationMinutes,
            rate: load.rate,
            extraCost: load.extraCost
        )
        loadID = ObjectIdentifier(load)
    }
}
