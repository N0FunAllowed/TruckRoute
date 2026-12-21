import ActivityKit
import Foundation
import UserNotifications
import WidgetKit

extension TripSnapshot {
    /// The trip as it stands at `now`, reduced to what's shown outside the app.
    /// `loadKey` gives each stop's load an identity the Lock Screen's button
    /// can hand back.
    static func make(trip: TripState?, now: Date, policy: DetentionPolicy,
                     loadKey: (ObjectIdentifier) -> String? = { _ in nil }) -> TripSnapshot {
        guard let trip, !trip.stops.isEmpty else { return .empty }
        guard let next = trip.next else { return TripSnapshot(isFinished: true) }
        return TripSnapshot(
            next: stop(next, projection: TripProgress.projection(of: next, now: now), policy: policy, loadKey: loadKey),
            later: trip.upcoming.prefix(3).map { stop($0, projection: nil, policy: policy, loadKey: loadKey) },
            stopsLeft: trip.stopsLeft
        )
    }

    private static func stop(_ trip: TripStop, projection: StopProjection?, policy: DetentionPolicy,
                             loadKey: (ObjectIdentifier) -> String?) -> Stop {
        let stop = trip.stop
        let arrived = trip.phase.arrivedAt
        return Stop(
            kind: stop.kind == .pickup ? .pickup : stop.kind == .dropoff ? .dropoff : .yard,
            name: stop.placeName.isEmpty ? stop.address : stop.placeName,
            address: stop.address,
            loadReference: stop.loadReference,
            latitude: stop.coordinate.latitude,
            longitude: stop.coordinate.longitude,
            leaveBy: stop.scheduledLeave,
            arrival: projection?.arrival ?? stop.scheduledArrival,
            opens: stop.windowStart,
            deadline: stop.deadline,
            isLate: projection?.isLate ?? stop.isLate,
            isEnRoute: trip.isEnRoute,
            arrivedAt: arrived,
            detentionStartsAt: arrived.flatMap { arrived in
                stop.kind == .end ? nil : policy.startsAt(arrived: arrived, appointment: trip.appointment)
            },
            loadID: stop.loadID.flatMap(loadKey)
        )
    }
}

/// A local notification the trip wants, worked out as a value so what gets
/// scheduled can be tested without the notification centre.
struct TripReminder: Equatable {
    var id: String
    var date: Date
    var title: String
    var body: String
}

enum TripReminders {
    static let prefix = "trip."

    /// Every heads-up the trip calls for from `now` on:
    ///
    /// - Leave: `lead` before it's time to set off for the next stop, and
    ///   for any later stop with a gap before it (the first of a new day,
    ///   say). Not for a drive that starts the moment the stop before ends:
    ///   the driver's already at the dock and knows.
    /// - Running late: `lead` before the last moment to leave and still make
    ///   the next stop's deadline, if the truck hasn't set off yet.
    /// - Detention: when the free time at the dock runs out.
    static func plan(
        trip: TripState?,
        now: Date,
        lead: TimeInterval,
        policy: DetentionPolicy
    ) -> [TripReminder] {
        guard let trip, let next = trip.next else { return [] }
        var reminders: [TripReminder] = []

        func add(_ id: String, _ date: Date?, _ title: String, _ body: String) {
            guard let date, date > now else { return }
            reminders.append(TripReminder(id: prefix + id, date: date, title: title, body: body))
        }

        let leadText = Format.duration(lead)
        if case .arrived(let arrived) = next.phase {
            if next.stop.kind != .end {
                let starts = policy.startsAt(arrived: arrived, appointment: next.appointment)
                add(
                    "detention.\(next.routeIndex)", starts,
                    "Detention starts at \(name(next))",
                    "Your \(Format.duration(policy.freeTime)) of free time is up. Get your in and out times on the paperwork."
                )
            }
        } else if !next.isEnRoute {
            add(
                "leave.\(next.routeIndex)", next.stop.scheduledLeave?.addingTimeInterval(-lead),
                "Leave in \(leadText)",
                leaveBody(next)
            )
            let projection = TripProgress.projection(of: next, now: now)
            if let latest = projection.latestLeave, let deadline = next.stop.deadline,
               latest > (next.stop.scheduledLeave ?? .distantPast) {
                add(
                    "late.\(next.routeIndex)", latest.addingTimeInterval(-lead),
                    "Leave within \(leadText) to be on time",
                    "\(name(next)) needs you by \(Format.time(deadline, listedUnder: latest)). Set off after \(Format.time(latest, listedUnder: latest)) and you'll be late."
                )
            }
        }

        var previousDeparture = next.stop.scheduledDeparture
        for stop in trip.upcoming {
            defer { previousDeparture = stop.stop.scheduledDeparture }
            guard let leave = stop.stop.scheduledLeave else { continue }
            if let previousDeparture, leave.timeIntervalSince(previousDeparture) < 30 * 60 { continue }
            add("leave.\(stop.routeIndex)", leave.addingTimeInterval(-lead), "Leave in \(leadText)", leaveBody(stop))
        }

        return Array(reminders.sorted { $0.date < $1.date }.prefix(20))
    }

    private static func name(_ trip: TripStop) -> String {
        trip.stop.placeName.isEmpty ? trip.stop.address : trip.stop.placeName
    }

    private static func leaveBody(_ trip: TripStop) -> String {
        let stop = trip.stop
        let place = name(trip)
        // Times read as on the day the reminder goes off.
        let day = stop.scheduledLeave
        switch stop.kind {
        case .pickup:
            if let opens = stop.windowStart {
                return "For the pickup at \(place), which opens \(Format.time(opens, listedUnder: day))."
            }
            return "For the pickup at \(place)."
        case .dropoff:
            if let deadline = stop.deadline {
                return "For the drop-off at \(place), due by \(Format.time(deadline, listedUnder: day))."
            }
            return "For the drop-off at \(place)."
        case .start, .end:
            return "Heading back to \(place)."
        }
    }
}

/// Keeps everything outside the app — widgets, the Lock Screen, scheduled
/// reminders — in step with the trip.
@MainActor
final class TripSync {
    static let shared = TripSync()

    private var lastSnapshot: TripSnapshot?
    private var lastReminders: [TripReminder]?
    private var lastPaymentReminders: [TripReminder]?

    func update(trip: TripState?, now: Date = .now, loadKey: (ObjectIdentifier) -> String? = { _ in nil }) {
        let policy = DetentionPolicy.current()
        let snapshot = TripSnapshot.make(trip: trip, now: now, policy: policy, loadKey: loadKey)
        if snapshot != lastSnapshot {
            lastSnapshot = snapshot
            TripSnapshotStore.write(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
            LiveTrip.sync(snapshot, mayStart: trip?.hasStarted ?? false)
        }

        let reminders = ReminderSettings.isEnabled
            ? TripReminders.plan(trip: trip, now: now, lead: TimeInterval(ReminderSettings.leadMinutes * 60), policy: policy)
            : []
        if reminders != lastReminders {
            lastReminders = reminders
            enqueue(reminders, prefix: TripReminders.prefix, level: .timeSensitive)
        }
    }

    /// Shows a snapshot worked out elsewhere (a Lock Screen step), waiting
    /// for the Lock Screen to take it: an intent's process may be
    /// suspended as soon as it returns.
    func publish(_ snapshot: TripSnapshot) async {
        lastSnapshot = snapshot
        TripSnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
        await LiveTrip.apply(snapshot)
    }

    /// Schedules a nudge for each invoice that will fall due unpaid.
    func updatePayments(_ invoices: [UnpaidInvoice], now: Date = .now) {
        let reminders = ReminderSettings.isOverdueInvoicesEnabled ? PaymentReminders.plan(invoices, now: now) : []
        guard reminders != lastPaymentReminders else { return }
        lastPaymentReminders = reminders
        enqueue(reminders, prefix: PaymentReminders.prefix, level: .active)
    }

    /// Forgets what was last sent, so the next update sends it all again:
    /// after a setting that changes reminders or the Lock Screen is changed.
    func invalidate() {
        lastSnapshot = nil
        lastReminders = nil
        lastPaymentReminders = nil
    }

    private var lastSettings: AnyHashable?

    func invalidateIfSettingsChanged(_ settings: AnyHashable) {
        if let lastSettings, lastSettings != settings { invalidate() }
        lastSettings = settings
    }

    private var scheduling: [String: Task<Void, Never>] = [:]

    /// One at a time per kind: two runs interleaving could let the older
    /// add its reminders back after the newer cleared them.
    private func enqueue(_ reminders: [TripReminder], prefix: String, level: UNNotificationInterruptionLevel) {
        let previous = scheduling[prefix]
        scheduling[prefix] = Task {
            await previous?.value
            await Self.schedule(reminders, prefix: prefix, level: level)
        }
    }

    private static func schedule(_ reminders: [TripReminder], prefix: String, level: UNNotificationInterruptionLevel) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        )
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.interruptionLevel = level
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }

    /// Asks once, at the moment reminders are first wanted.
    static func requestNotificationPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        shared.invalidate()
        return granted
    }

    static func notificationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

/// The trip's Live Activity on the Lock Screen and in the Dynamic Island.
@MainActor
enum LiveTrip {
    static let enabledKey = "liveActivityEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var isAvailable: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    static var isRunning: Bool {
        !Activity<TripActivityAttributes>.activities.isEmpty
    }

    /// Updates the running activity, starts one once the driver is under way
    /// (and wants it), and ends it when there's no next stop.
    static func sync(_ snapshot: TripSnapshot, mayStart: Bool) {
        guard let next = snapshot.next, isEnabled else {
            end()
            return
        }
        let content = ActivityContent(
            state: TripActivityAttributes.ContentState(stop: next, stopsLeft: snapshot.stopsLeft),
            staleDate: (next.arrival ?? next.leaveBy).map { $0.addingTimeInterval(4 * 3600) }
        )
        if let activity = Activity<TripActivityAttributes>.activities.first {
            Task { await activity.update(content) }
        } else if mayStart, isAvailable {
            _ = try? Activity.request(attributes: TripActivityAttributes(), content: content, pushType: nil)
        }
    }

    /// Starts it now, from the Today tab's button, whether or not the trip
    /// has started.
    static func start(_ snapshot: TripSnapshot) {
        UserDefaults.standard.set(true, forKey: enabledKey)
        sync(snapshot, mayStart: true)
    }

    static func end() {
        for activity in Activity<TripActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Updates or ends the running activity and waits for it.
    static func apply(_ snapshot: TripSnapshot) async {
        for activity in Activity<TripActivityAttributes>.activities {
            if let next = snapshot.next, isEnabled {
                await activity.update(ActivityContent(
                    state: TripActivityAttributes.ContentState(stop: next, stopsLeft: snapshot.stopsLeft),
                    staleDate: (next.arrival ?? next.leaveBy).map { $0.addingTimeInterval(4 * 3600) }
                ))
            } else {
                await activity.end(nil, dismissalPolicy: .default)
            }
        }
    }
}
