import Foundation

/// Where one load is in its run, as a plain value: what the Today tab has
/// been told so far.
struct LoadProgress: Equatable {
    var headedToPickupAt: Date?
    var arrivedAtPickup: Date?
    var leftPickup: Date?
    var arrivedAtDropoff: Date?
    var deliveredAt: Date?
    var isDelivered = false
    /// When the pickup and the drop-off open, for the detention clock.
    var pickupOpens: Date?
    var dropoffOpens: Date?

    init(
        headedToPickupAt: Date? = nil,
        arrivedAtPickup: Date? = nil,
        leftPickup: Date? = nil,
        arrivedAtDropoff: Date? = nil,
        deliveredAt: Date? = nil,
        isDelivered: Bool = false,
        pickupOpens: Date? = nil,
        dropoffOpens: Date? = nil
    ) {
        self.headedToPickupAt = headedToPickupAt
        self.arrivedAtPickup = arrivedAtPickup
        self.leftPickup = leftPickup
        self.arrivedAtDropoff = arrivedAtDropoff
        self.deliveredAt = deliveredAt
        self.isDelivered = isDelivered
        self.pickupOpens = pickupOpens
        self.dropoffOpens = dropoffOpens
    }

    init(_ load: Load) {
        self.init(
            headedToPickupAt: load.headedToPickupAt,
            arrivedAtPickup: load.arrivedAtPickup,
            leftPickup: load.leftPickup,
            arrivedAtDropoff: load.arrivedAtDropoff,
            deliveredAt: load.deliveredAt,
            isDelivered: load.isDelivered,
            pickupOpens: load.pickupDate,
            dropoffOpens: load.deliveryWindowStart
        )
    }

    static func lookup(_ loads: [Load]) -> [ObjectIdentifier: LoadProgress] {
        Dictionary(loads.map { (ObjectIdentifier($0), LoadProgress($0)) }, uniquingKeysWith: { first, _ in first })
    }
}

/// How far the truck has got with one stop.
enum StopPhase: Equatable {
    case upcoming
    /// At the dock, not finished.
    case arrived(Date)
    /// Finished. Either time may be unknown: a load marked delivered from
    /// the Loads list was never timed at the dock.
    case done(arrived: Date?, left: Date?)

    var isDone: Bool {
        if case .done = self { return true }
        return false
    }

    var arrivedAt: Date? {
        switch self {
        case .upcoming: nil
        case .arrived(let date): date
        case .done(let arrived, _): arrived
        }
    }

    var leftAt: Date? {
        if case .done(_, let left) = self { return left }
        return nil
    }
}

/// One stop of the trip with where it stands.
struct TripStop: Identifiable {
    /// Position in the planned route, the yard start being 0.
    let routeIndex: Int
    let stop: RouteStop
    let phase: StopPhase
    /// When the truck set off toward this stop, if known.
    let departedTowardAt: Date?
    /// When this stop opens, for the detention clock.
    let appointment: Date?

    var id: UUID { stop.id }
    var isEnRoute: Bool { phase == .upcoming && departedTowardAt != nil }
}

/// The week's route as a trip: what's done, what's next, what's after.
struct TripState {
    /// Every stop after the yard start, in route order, the run home last.
    /// Stops of loads that no longer exist are left out.
    var stops: [TripStop] = []

    var nextPosition: Int? { stops.firstIndex { !$0.phase.isDone } }
    var next: TripStop? { nextPosition.map { stops[$0] } }

    /// The stop before the next one, done or not.
    var previous: TripStop? {
        guard let position = nextPosition, position > 0 else { return nil }
        return stops[position - 1]
    }

    var upcoming: [TripStop] {
        guard let position = nextPosition else { return [] }
        return Array(stops[(position + 1)...])
    }

    var done: [TripStop] { stops.filter(\.phase.isDone) }

    /// Every pickup and drop-off is done; only the run home is left.
    var onlyHomeLeft: Bool { next?.stop.kind == .end }
    var isFinished: Bool { !stops.isEmpty && nextPosition == nil }
    var hasStarted: Bool { stops.contains { $0.phase != .upcoming || $0.departedTowardAt != nil } }

    /// Working stops still to do, the next one included.
    var stopsLeft: Int {
        stops.filter { !$0.phase.isDone && $0.stop.kind != .end }.count
    }
}

/// What the next stop looks like from now: when to leave, when the truck
/// will really get there, and whether that misses the deadline.
struct StopProjection: Equatable {
    /// The plan's time to set off.
    var leaveBy: Date?
    /// The last moment to set off and still make the deadline.
    var latestLeave: Date?
    /// When the truck reaches the stop: the real time once it has, otherwise
    /// a projection from when it left or, if it hasn't, from now.
    var arrival: Date?
    var isLate = false
    /// How far past the deadline the projected arrival is.
    var lateBy: TimeInterval = 0
}

enum TripProgress {
    /// Lays the planned route out as a trip, each stop's phase taken from
    /// its load's progress. The yard start isn't part of it: there's nothing
    /// to do there but leave.
    ///
    /// `finishedAt` is when the driver last said they were back at the yard;
    /// the run home is done if that's after everything else on the route.
    static func state(
        route: PlannedRoute,
        progress: [ObjectIdentifier: LoadProgress],
        finishedAt: Date? = nil
    ) -> TripState {
        var trip: [TripStop] = []
        for (index, stop) in route.stops.enumerated() where index > 0 {
            switch stop.kind {
            case .start:
                continue
            case .pickup, .dropoff:
                guard let id = stop.loadID, let load = progress[id] else { continue }
                let phase = phase(of: stop.kind, load)
                let departed: Date?
                if stop.kind == .dropoff {
                    departed = load.leftPickup
                } else {
                    departed = load.headedToPickupAt ?? continuing(from: trip.last, toward: stop)
                }
                trip.append(TripStop(
                    routeIndex: index,
                    stop: stop,
                    phase: phase,
                    departedTowardAt: departed,
                    appointment: stop.kind == .pickup ? load.pickupOpens : load.dropoffOpens
                ))
            case .end:
                // Only meaningful as a stop once there's something before it.
                guard !trip.isEmpty else { continue }
                let lastLeft = trip.last?.phase.leftAt
                let allDone = trip.allSatisfy(\.phase.isDone)
                let isHome: Bool = {
                    guard allDone, let finishedAt else { return false }
                    let latest = trip.compactMap { $0.phase.leftAt ?? $0.phase.arrivedAt }.max()
                    return latest.map { finishedAt >= $0 } ?? true
                }()
                trip.append(TripStop(
                    routeIndex: index,
                    stop: stop,
                    phase: isHome ? .done(arrived: finishedAt, left: nil) : .upcoming,
                    departedTowardAt: allDone ? lastLeft : nil,
                    appointment: nil
                ))
            }
        }
        return TripState(stops: trip)
    }

    private static func phase(of kind: StopKind, _ load: LoadProgress) -> StopPhase {
        switch kind {
        case .pickup:
            // A load that's moved on past its pickup is done there, even if
            // nobody tapped Loaded: delivered from the list, say.
            if load.leftPickup != nil || load.arrivedAtDropoff != nil || load.isDelivered {
                return .done(arrived: load.arrivedAtPickup, left: load.leftPickup)
            }
            return load.arrivedAtPickup.map(StopPhase.arrived) ?? .upcoming
        case .dropoff:
            if load.isDelivered {
                return .done(arrived: load.arrivedAtDropoff, left: load.deliveredAt)
            }
            return load.arrivedAtDropoff.map(StopPhase.arrived) ?? .upcoming
        case .start, .end:
            return .upcoming
        }
    }

    /// A pickup straight after another stop the truck has just left is being
    /// driven to already: the driver tapped Delivered and rolled out. Only
    /// when that departure is close to the plan's: a drop finished yesterday
    /// evening doesn't mean the truck has been on its way since.
    private static func continuing(from previous: TripStop?, toward stop: RouteStop) -> Date? {
        guard let previous, let left = previous.phase.leftAt else { return nil }
        guard let leave = stop.scheduledLeave else { return left }
        return left >= leave.addingTimeInterval(-3 * 3600) ? left : nil
    }

    /// The next stop as it stands at `now`.
    static func projection(of trip: TripStop, now: Date) -> StopProjection {
        let stop = trip.stop
        var result = StopProjection(leaveBy: stop.scheduledLeave)

        if let legTime = stop.legDuration, let deadline = stop.deadline {
            result.latestLeave = deadline.addingTimeInterval(-legTime)
        }

        if let arrived = trip.phase.arrivedAt {
            result.arrival = arrived
            if let deadline = stop.deadline, arrived > deadline {
                result.isLate = true
                result.lateBy = arrived.timeIntervalSince(deadline)
            }
            return result
        }

        guard let legTime = stop.legDuration else {
            // Nothing measured to project from: the plan's word is all there is.
            result.arrival = stop.scheduledArrival
            result.isLate = stop.isLate
            return result
        }

        // On the way: from when it left. Not yet: from the planned time,
        // or from now if that's already gone by.
        let departure = trip.departedTowardAt ?? max(now, stop.scheduledLeave ?? now)
        let reach = departure.addingTimeInterval(legTime)
        result.arrival = max(reach, stop.windowStart ?? reach)
        if let deadline = stop.deadline, reach > deadline {
            result.isLate = true
            result.lateBy = reach.timeIntervalSince(deadline)
        }
        return result
    }

    /// When each stop after the next will be reached if the day runs as it's
    /// going now, keyed by route index. A late next stop pushes the rest of
    /// its operating day back by however much it can't be made up by
    /// waiting at a window that opens later anyway. Stops on later days keep
    /// the plan's times: the day starts afresh.
    static func projectedArrivals(_ trip: TripState, now: Date, calendar: Calendar = .current) -> [Int: Date] {
        guard let next = trip.next else { return [:] }
        let projection = projection(of: next, now: now)
        guard var departure = projection.arrival.map({ arrival in
            max(arrival, next.stop.windowStart ?? arrival).addingTimeInterval(TimeInterval(next.stop.serviceDurationMinutes * 60))
        }) else { return [:] }
        if let arrived = next.phase.arrivedAt, case .arrived = next.phase {
            // Still at the dock: it can't leave before now.
            departure = max(departure, now, arrived)
        }
        let day = next.stop.day.map { calendar.startOfDay(for: $0) }

        var result: [Int: Date] = [:]
        for stop in trip.upcoming {
            guard let planned = stop.stop.scheduledArrival else { break }
            let sameDay = stop.stop.kind == .end
                || (stop.stop.day.map { calendar.startOfDay(for: $0) } == day)
            guard sameDay, let leg = stop.stop.legDuration else { break }
            let reach = departure.addingTimeInterval(leg)
            let arrival = max(planned, max(reach, stop.stop.windowStart ?? reach))
            result[stop.routeIndex] = arrival
            departure = arrival.addingTimeInterval(TimeInterval(stop.stop.serviceDurationMinutes * 60))
        }
        return result
    }

    /// How long the truck has been held at a stop, or was, past its free
    /// time. Nil until it has arrived.
    static func detention(of trip: TripStop, now: Date, policy: DetentionPolicy) -> TimeInterval? {
        guard trip.stop.kind == .pickup || trip.stop.kind == .dropoff,
              let arrived = trip.phase.arrivedAt else { return nil }
        let until = trip.phase.isDone ? (trip.phase.leftAt ?? arrived) : now
        return policy.detention(arrived: arrived, left: until, appointment: trip.appointment)
    }
}

extension Load {
    /// Detention at the pickup and the drop-off together, from the times
    /// the driver tapped. Zero when the load was never timed at a dock.
    func detention(_ policy: DetentionPolicy) -> TimeInterval {
        var total: TimeInterval = 0
        if let arrived = arrivedAtPickup, let left = leftPickup {
            total += policy.detention(arrived: arrived, left: left, appointment: pickupDate)
        }
        if let arrived = arrivedAtDropoff, let left = deliveredAt {
            total += policy.detention(arrived: arrived, left: left, appointment: deliveryWindowStart)
        }
        return total
    }
}
