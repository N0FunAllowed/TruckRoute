import CoreLocation
import XCTest
@testable import TruckRoute

final class TripProgressTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000) // a fixed morning
    private func at(_ hours: Double) -> Date { base.addingTimeInterval(hours * 3600) }

    private let a = Load(reference: "A")
    private let b = Load(reference: "B")

    private func stop(
        _ kind: StopKind,
        _ load: Load?,
        leave: Double? = nil,
        leg: Double? = nil,
        arrive: Double? = nil,
        opens: Double? = nil,
        deadline: Double? = nil,
        service: Int = 30
    ) -> RouteStop {
        var stop = RouteStop(
            kind: kind,
            placeName: "\(kind)-\(load?.reference ?? "yard")",
            address: "1 Main St",
            coordinate: CLLocationCoordinate2D(latitude: 41, longitude: -88),
            loadReference: load?.reference,
            day: kind == .start || kind == .end ? nil : base,
            loadRate: nil,
            windowStart: opens.map(at),
            deadline: deadline.map(at),
            serviceDurationMinutes: kind == .start || kind == .end ? 0 : service
        )
        stop.loadID = load.map(ObjectIdentifier.init)
        stop.scheduledLeave = leave.map(at)
        stop.legDuration = leg.map { $0 * 3600 }
        stop.scheduledArrival = arrive.map(at)
        stop.scheduledDeparture = arrive.map { at($0 + Double(stop.serviceDurationMinutes) / 60) }
        return stop
    }

    /// Yard → pick up A → drop A → pick up B → drop B → yard.
    private var route: PlannedRoute {
        PlannedRoute(stops: [
            stop(.start, nil),
            stop(.pickup, a, leave: -1, leg: 1, arrive: 0, opens: 0, deadline: 0.5),
            stop(.dropoff, a, leave: 0.5, leg: 2, arrive: 2.5, deadline: 3),
            stop(.pickup, b, leave: 3, leg: 1, arrive: 4, opens: 4),
            stop(.dropoff, b, leave: 4.5, leg: 1, arrive: 5.5, deadline: 6),
            stop(.end, nil, leave: 6, leg: 1, arrive: 7),
        ])
    }

    private func state(_ progress: [Load: LoadProgress], finishedAt: Date? = nil) -> TripState {
        var lookup: [ObjectIdentifier: LoadProgress] = [ObjectIdentifier(a): LoadProgress(), ObjectIdentifier(b): LoadProgress()]
        for (load, value) in progress { lookup[ObjectIdentifier(load)] = value }
        return TripProgress.state(route: route, progress: lookup, finishedAt: finishedAt)
    }

    func testANewTripStartsAtTheFirstPickup() {
        let trip = state([:])
        XCTAssertEqual(trip.stops.count, 5, "The yard start isn't a stop to work.")
        XCTAssertEqual(trip.next?.stop.kind, .pickup)
        XCTAssertEqual(trip.next?.stop.loadReference, "A")
        XCTAssertEqual(trip.stopsLeft, 4)
        XCTAssertFalse(trip.hasStarted)
    }

    func testEachTapMovesTheTripOn() {
        var progress = LoadProgress(arrivedAtPickup: at(0))
        XCTAssertEqual(state([a: progress]).next?.phase, .arrived(at(0)))

        progress.leftPickup = at(0.6)
        var trip = state([a: progress])
        XCTAssertEqual(trip.next?.stop.kind, .dropoff)
        XCTAssertEqual(trip.next?.departedTowardAt, at(0.6), "Loaded means on the way to the drop.")
        XCTAssertTrue(trip.next?.isEnRoute ?? false)

        progress.arrivedAtDropoff = at(2.6)
        progress.deliveredAt = at(3)
        progress.isDelivered = true
        trip = state([a: progress])
        XCTAssertEqual(trip.next?.stop.loadReference, "B")
        XCTAssertEqual(trip.next?.departedTowardAt, at(3), "Rolling straight out of the drop toward the next pickup.")
        XCTAssertEqual(trip.done.count, 2)
    }

    func testALoadDeliveredFromTheListIsDoneAtBothStops() {
        let trip = state([a: LoadProgress(isDelivered: true)])
        XCTAssertEqual(trip.next?.stop.loadReference, "B")
        XCTAssertEqual(trip.done.map(\.stop.kind), [.pickup, .dropoff])
    }

    func testTheRunHomeIsDoneOnlyAfterTheLastDelivery() {
        let delivered = LoadProgress(leftPickup: at(1), deliveredAt: at(5.5), isDelivered: true)
        var trip = state([a: delivered, b: delivered])
        XCTAssertEqual(trip.next?.stop.kind, .end)
        XCTAssertFalse(trip.isFinished)

        // Back at the yard from an earlier trip doesn't count.
        trip = state([a: delivered, b: delivered], finishedAt: at(-24))
        XCTAssertFalse(trip.isFinished)

        trip = state([a: delivered, b: delivered], finishedAt: at(7))
        XCTAssertTrue(trip.isFinished)
        XCTAssertNil(trip.next)
    }

    func testStopsOfDeletedLoadsAreLeftOut() {
        let lookup = [ObjectIdentifier(b): LoadProgress()]
        let trip = TripProgress.state(route: route, progress: lookup)
        XCTAssertEqual(trip.stops.map(\.stop.loadReference), ["B", "B", nil])
    }

    // MARK: Projection

    func testOnTimeBeforeLeavingTheProjectionIsThePlan() {
        let next = state([:]).next!
        let projection = TripProgress.projection(of: next, now: at(-2))
        XCTAssertEqual(projection.leaveBy, at(-1))
        XCTAssertEqual(projection.arrival, at(0))
        XCTAssertFalse(projection.isLate)
    }

    func testRollingOutLateProjectsFromWhenTheTruckLeft() {
        // Loaded at 1:30 for a two-hour drive to a drop due by 3.
        var progress = LoadProgress(arrivedAtPickup: at(0))
        progress.leftPickup = at(1.5)
        let next = state([a: progress]).next!
        let projection = TripProgress.projection(of: next, now: at(2))
        XCTAssertEqual(projection.arrival, at(3.5))
        XCTAssertTrue(projection.isLate)
        XCTAssertEqual(projection.lateBy, 1800)
        XCTAssertEqual(projection.latestLeave, at(1), "Deadline 3, two hours' drive.")
    }

    func testWaitingForAWindowIsntLateness() {
        let next = state([:]).next!
        // Leaving early still arrives when it opens.
        let projection = TripProgress.projection(of: next, now: at(-3))
        XCTAssertEqual(projection.arrival, at(0))
    }

    func testOnceArrivedTheRealTimeIsUsed() {
        let progress = LoadProgress(arrivedAtPickup: at(0), leftPickup: at(0.5), arrivedAtDropoff: at(3.25))
        let next = state([a: progress]).next!
        let projection = TripProgress.projection(of: next, now: at(4))
        XCTAssertEqual(projection.arrival, at(3.25))
        XCTAssertTrue(projection.isLate)
    }

    func testARunningLateStopPushesBackTheRestOfTheDay() {
        // Loaded an hour late: the drop goes from 2.5 to 3.5, and B's pickup
        // (an hour on, after 30 minutes unloading) from 4 to 5.
        let progress = LoadProgress(arrivedAtPickup: at(0), leftPickup: at(1.5))
        let trip = state([a: progress])
        let projected = TripProgress.projectedArrivals(trip, now: at(2))
        XCTAssertEqual(projected[3], at(5))
        XCTAssertEqual(projected[4], at(6.5))
    }

    func testAheadOfPlanLaterStopsKeepThePlansTimes() {
        let progress = LoadProgress(arrivedAtPickup: at(-0.5), leftPickup: at(-0.25))
        let projected = TripProgress.projectedArrivals(state([a: progress]), now: at(-0.25))
        XCTAssertEqual(projected[3], at(4), "B's pickup still doesn't open before 4.")
    }

    // MARK: Detention

    func testDetentionStartsAfterFreeTimeFromTheAppointment() {
        let policy = DetentionPolicy(freeTime: 2 * 3600, ratePerHour: 50)
        // Early: the clock starts at the 8:00 appointment, not the 7:30 arrival.
        XCTAssertEqual(policy.startsAt(arrived: at(-0.5), appointment: at(0)), at(2))
        // Late: from arrival.
        XCTAssertEqual(policy.startsAt(arrived: at(1), appointment: at(0)), at(3))
        XCTAssertEqual(policy.detention(arrived: at(-0.5), left: at(3.25), appointment: at(0)), 1.25 * 3600)
        XCTAssertEqual(policy.charge(for: 1.25 * 3600), 62.5)
        // Billed to the nearest quarter hour.
        XCTAssertEqual(policy.billableHours(1.3 * 3600), 1.25)
        XCTAssertNil(DetentionPolicy(freeTime: 7200, ratePerHour: nil).charge(for: 3600))
    }

    func testDetentionOnTheTripUsesTheStopsOpeningTime() {
        let policy = DetentionPolicy(freeTime: 2 * 3600, ratePerHour: nil)
        let trip = state([a: LoadProgress(arrivedAtPickup: at(-0.5), pickupOpens: at(0))])
        XCTAssertEqual(TripProgress.detention(of: trip.next!, now: at(2.5), policy: policy), 1800)
        XCTAssertEqual(TripProgress.detention(of: trip.next!, now: at(1), policy: policy), 0)
    }

    // MARK: Reminders

    func testRemindersBeforeLeavingAndBeforeTheLastChanceToMakeADeadline() {
        let lead: TimeInterval = 15 * 60
        let policy = DetentionPolicy(freeTime: 7200, ratePerHour: nil)
        let reminders = TripReminders.plan(trip: state([:]), now: at(-3), lead: lead, policy: policy)
        let ids = reminders.map(\.id)

        XCTAssertEqual(reminders.first?.id, "trip.leave.1")
        XCTAssertEqual(reminders.first?.date, at(-1.25))
        XCTAssertEqual(reminders.first?.title, "Leave in 15 min")
        // The pickup closes at 0:30, an hour's drive away: the last moment to
        // leave is -0:30, warned 15 minutes before.
        XCTAssertEqual(reminders.first { $0.id == "trip.late.1" }?.date, at(-0.75))
        // B's pickup comes after a gap (drop done 3:00, leave 3:00 → no gap),
        // so it gets no reminder; the drive home starts as B's drop ends.
        XCTAssertFalse(ids.contains("trip.leave.3"))
        XCTAssertFalse(ids.contains("trip.leave.5"))
    }

    func testAtTheDockTheOnlyReminderIsDetention() {
        let policy = DetentionPolicy(freeTime: 7200, ratePerHour: nil)
        let trip = state([a: LoadProgress(arrivedAtPickup: at(0), leftPickup: nil)])
        // The drive to the drop starts when loading ends: no leave reminder.
        let atDock = TripReminders.plan(trip: trip, now: at(0.1), lead: 900, policy: policy)
        XCTAssertEqual(atDock.map(\.id), ["trip.detention.1"])
        XCTAssertEqual(atDock.first?.date, at(2))
    }

    func testNothingToRemindOnceEverythingIsDone() {
        let delivered = LoadProgress(isDelivered: true)
        let trip = state([a: delivered, b: delivered], finishedAt: at(8))
        XCTAssertTrue(TripReminders.plan(trip: trip, now: at(8), lead: 900, policy: DetentionPolicy(freeTime: 7200, ratePerHour: nil)).isEmpty)
    }

    // MARK: Snapshot

    func testTheSnapshotCarriesTheNextStopAndWhatsAfter() {
        let snapshot = TripSnapshot.make(trip: state([:]), now: at(-2), policy: DetentionPolicy(freeTime: 7200, ratePerHour: nil))
        XCTAssertEqual(snapshot.next?.kind, .pickup)
        XCTAssertEqual(snapshot.next?.leaveBy, at(-1))
        XCTAssertEqual(snapshot.later.count, 3)
        XCTAssertEqual(snapshot.stopsLeft, 4)
        XCTAssertFalse(snapshot.isFinished)
        XCTAssertEqual(TripSnapshot.make(trip: nil, now: at(0), policy: DetentionPolicy(freeTime: 0, ratePerHour: nil)), .empty)
    }
}
