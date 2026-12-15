import Foundation

/// How long a driver waits at a dock for free before the wait is billable,
/// and what it's billed at.
///
/// The clock starts at the appointment, or at arrival if that's later:
/// turning up early doesn't start the broker paying, which is how rate
/// confirmations word it almost everywhere.
struct DetentionPolicy: Equatable {
    var freeTime: TimeInterval
    /// Per hour. Nil when the driver hasn't set one: detention is still
    /// timed and flagged, just not priced.
    var ratePerHour: Double?

    static let freeHoursKey = "detentionFreeHours"
    static let rateKey = "detentionRatePerHour"
    static let defaultFreeHours = 2.0

    static func current(_ defaults: UserDefaults = .standard) -> DetentionPolicy {
        let hours = defaults.object(forKey: freeHoursKey) as? Double ?? defaultFreeHours
        let rate = defaults.double(forKey: rateKey)
        return DetentionPolicy(freeTime: hours * 3600, ratePerHour: rate > 0 ? rate : nil)
    }

    func clockStart(arrived: Date, appointment: Date?) -> Date {
        max(arrived, appointment ?? arrived)
    }

    /// When detention begins for a truck that arrived at `arrived`.
    func startsAt(arrived: Date, appointment: Date?) -> Date {
        clockStart(arrived: arrived, appointment: appointment).addingTimeInterval(freeTime)
    }

    /// How much of a stay, from `arrived` until `left`, was detention.
    func detention(arrived: Date, left: Date, appointment: Date?) -> TimeInterval {
        max(0, left.timeIntervalSince(startsAt(arrived: arrived, appointment: appointment)))
    }

    /// Billed to the nearest quarter hour, the way most brokers count it.
    func billableHours(_ detention: TimeInterval) -> Double {
        (detention / 900).rounded() / 4
    }

    func charge(for detention: TimeInterval) -> Double? {
        guard let ratePerHour, detention > 0 else { return nil }
        let hours = billableHours(detention)
        return hours > 0 ? hours * ratePerHour : nil
    }
}

/// Heads-ups before it's time to leave, and when a stop is running late.
enum ReminderSettings {
    static let enabledKey = "remindersEnabled"
    static let leadMinutesKey = "reminderLeadMinutes"
    static let defaultLeadMinutes = 15

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// A nudge the morning after an invoice falls due and still isn't paid.
    static let overdueInvoicesKey = "overdueInvoiceReminders"

    static var isOverdueInvoicesEnabled: Bool {
        UserDefaults.standard.object(forKey: overdueInvoicesKey) as? Bool ?? true
    }

    static var leadMinutes: Int {
        let stored = UserDefaults.standard.integer(forKey: leadMinutesKey)
        return stored > 0 ? stored : defaultLeadMinutes
    }
}

/// Whether the loads and addresses sync through the owner's iCloud.
enum SyncSettings {
    static let iCloudKey = "iCloudSyncEnabled"

    static var isICloudEnabled: Bool {
        UserDefaults.standard.object(forKey: iCloudKey) as? Bool ?? true
    }
}

/// When the driver last got back to the yard with every load delivered.
/// The trip's last stop, the run home, is done once this is after the last
/// delivery on it.
enum TripFinish {
    static let key = "tripFinishedAt"

    static var date: Date? {
        let stored = UserDefaults.standard.double(forKey: key)
        return stored > 0 ? Date(timeIntervalSince1970: stored) : nil
    }
}
