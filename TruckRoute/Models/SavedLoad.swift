import Foundation
import SwiftData

/// Everything a load is made of, as a plain value: what the load form edits,
/// what a saved load turns into for a given day, and what gets checked before
/// either is saved. Holds no SwiftData object of its own, so building one
/// never inserts anything.
struct LoadDraft: Equatable {
    var reference = ""
    var pickup: Place?
    var dropoff: Place?
    var pickupDate = Date.now
    var pickupWindowEnd: Date?
    var deliveryDate: Date?
    var deliveryWindowStart: Date?
    var deliveryWindowEnd: Date?
    var serviceDurationMinutes = Load.defaultServiceDurationMinutes
    var notes = ""
    var rate: Double?
    var extraCost: Double?
    /// The broker's load number. Not kept by saved loads: it's different
    /// every run.
    var loadNumber = ""
    var brokerPhone = ""
    var brokerEmail = ""

    /// Concise, in-form validation for the handful of ways a schedule can
    /// contradict itself. Nil means it's fine to save.
    var scheduleError: String? {
        if let pickupWindowEnd, !Self.endsAfter(pickupWindowEnd, pickupDate) {
            return "Pickup window must end after it starts."
        }
        if let start = deliveryWindowStart, let end = deliveryWindowEnd {
            if !Self.endsAfter(end, start) {
                return "Delivery window must end after it starts."
            }
            if start < pickupDate {
                return "Delivery window can't start before pickup."
            }
            if let deliveryDate, end > deliveryDate {
                return "Delivery window ends after the delivery deadline."
            }
        } else if let deliveryDate, deliveryDate < pickupDate {
            return "Delivery deadline is before pickup."
        }
        return nil
    }

    /// Whether `end` is at least a minute after `start`.
    ///
    /// The pickers only show minutes, so two times inside the same minute look
    /// identical on screen. Comparing raw dates let them through anyway: every
    /// date field starts as its own `Date.now`, microseconds apart, so turning
    /// on a delivery window for a load whose pickup had already passed showed
    /// "Opens 14:48 · Closes 14:48", passed validation as a real window, and
    /// was never given its default length.
    static func endsAfter(_ end: Date, _ start: Date) -> Bool {
        end.timeIntervalSince(start) >= 60
    }
}

extension Load {
    convenience init(_ draft: LoadDraft) {
        self.init()
        apply(draft)
    }

    var draft: LoadDraft {
        LoadDraft(
            reference: reference,
            pickup: pickup,
            dropoff: dropoff,
            pickupDate: pickupDate,
            pickupWindowEnd: pickupWindowEnd,
            deliveryDate: deliveryDate,
            deliveryWindowStart: deliveryWindowStart,
            deliveryWindowEnd: deliveryWindowEnd,
            serviceDurationMinutes: serviceDurationMinutes,
            notes: notes,
            rate: rate,
            extraCost: extraCost,
            loadNumber: loadNumber,
            brokerPhone: brokerPhone,
            brokerEmail: brokerEmail
        )
    }

    func apply(_ draft: LoadDraft) {
        reference = draft.reference
        pickup = draft.pickup
        dropoff = draft.dropoff
        pickupDate = draft.pickupDate
        pickupWindowEnd = draft.pickupWindowEnd
        deliveryDate = draft.deliveryDate
        deliveryWindowStart = draft.deliveryWindowStart
        deliveryWindowEnd = draft.deliveryWindowEnd
        serviceDurationMinutes = draft.serviceDurationMinutes
        notes = draft.notes
        rate = draft.rate
        extraCost = draft.extraCost
        loadNumber = draft.loadNumber
        brokerPhone = draft.brokerPhone
        brokerEmail = draft.brokerEmail
    }
}

/// A load run often enough to keep: the same lanes, times and pay, without
/// a date. Turned into a real `Load` for whichever days it's needed.
///
/// Times are kept as wall-clock minutes after midnight on the pickup's day,
/// so a delivery "by 15:00 the next day" is `1440 + 900`. Stored that way
/// rather than as an offset in seconds so a run across a daylight-saving
/// change still lands on the times on the paperwork.
@Model
final class SavedLoad {
    var name: String = ""
    var reference: String = ""
    var pickup: Place? = nil
    var dropoff: Place? = nil
    /// When pickup opens, in minutes after midnight (0..<1440).
    var pickupMinute: Int = 8 * 60
    var pickupWindowEndMinute: Int? = nil
    var deliveryDeadlineMinute: Int? = nil
    var deliveryWindowStartMinute: Int? = nil
    var deliveryWindowEndMinute: Int? = nil
    var serviceDurationMinutes: Int = Load.defaultServiceDurationMinutes
    var notes: String = ""
    var rate: Double? = nil
    var extraCost: Double? = nil
    /// The same broker contact each run, unlike the load number.
    var brokerPhone: String = ""
    var brokerEmail: String = ""
    var createdAt: Date = Date.now
    /// When it was last turned into a load; the list puts recent ones first.
    var lastUsedAt: Date? = nil

    init(
        name: String = "",
        reference: String = "",
        pickup: Place? = nil,
        dropoff: Place? = nil,
        pickupMinute: Int = 8 * 60,
        pickupWindowEndMinute: Int? = nil,
        deliveryDeadlineMinute: Int? = nil,
        deliveryWindowStartMinute: Int? = nil,
        deliveryWindowEndMinute: Int? = nil,
        serviceDurationMinutes: Int = Load.defaultServiceDurationMinutes,
        notes: String = "",
        rate: Double? = nil,
        extraCost: Double? = nil,
        createdAt: Date = .now
    ) {
        self.name = name
        self.reference = reference
        self.pickup = pickup
        self.dropoff = dropoff
        self.pickupMinute = pickupMinute
        self.pickupWindowEndMinute = pickupWindowEndMinute
        self.deliveryDeadlineMinute = deliveryDeadlineMinute
        self.deliveryWindowStartMinute = deliveryWindowStartMinute
        self.deliveryWindowEndMinute = deliveryWindowEndMinute
        self.serviceDurationMinutes = serviceDurationMinutes
        self.notes = notes
        self.rate = rate
        self.extraCost = extraCost
        self.createdAt = createdAt
    }

    /// The name, or failing that the reference; nil when it has neither.
    var title: String? {
        if !name.trimmed.isEmpty { return name.trimmed }
        if !reference.isEmpty { return reference }
        return nil
    }

    var displayName: String {
        if let title { return title }
        let from = pickup?.displayName ?? "?"
        let to = dropoff?.displayName ?? "?"
        return "\(from) → \(to)"
    }

    /// Takes the shape of a load — its places, its times of day, its pay —
    /// and drops the date.
    func capture(_ draft: LoadDraft, calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: draft.pickupDate)
        let minute = { (date: Date) in SavedLoad.minute(of: date, after: day, calendar: calendar) }
        reference = draft.reference
        pickup = draft.pickup
        dropoff = draft.dropoff
        pickupMinute = minute(draft.pickupDate)
        pickupWindowEndMinute = draft.pickupWindowEnd.map(minute)
        deliveryDeadlineMinute = draft.deliveryDate.map(minute)
        if let start = draft.deliveryWindowStart, let end = draft.deliveryWindowEnd {
            deliveryWindowStartMinute = minute(start)
            deliveryWindowEndMinute = minute(end)
        } else {
            deliveryWindowStartMinute = nil
            deliveryWindowEndMinute = nil
        }
        serviceDurationMinutes = draft.serviceDurationMinutes
        notes = draft.notes
        rate = draft.rate
        extraCost = draft.extraCost
        brokerPhone = draft.brokerPhone
        brokerEmail = draft.brokerEmail
    }

    /// The load this would be with its pickup on `day`.
    func draft(on day: Date, calendar: Calendar = .current) -> LoadDraft {
        let start = calendar.startOfDay(for: day)
        let date = { (minute: Int) in SavedLoad.date(minute, after: start, calendar: calendar) }
        var draft = LoadDraft(
            reference: reference,
            pickup: pickup,
            dropoff: dropoff,
            pickupDate: date(pickupMinute),
            pickupWindowEnd: pickupWindowEndMinute.map(date),
            deliveryDate: deliveryDeadlineMinute.map(date),
            serviceDurationMinutes: serviceDurationMinutes,
            notes: notes,
            rate: rate,
            extraCost: extraCost,
            brokerPhone: brokerPhone,
            brokerEmail: brokerEmail
        )
        if let start = deliveryWindowStartMinute, let end = deliveryWindowEndMinute {
            draft.deliveryWindowStart = date(start)
            draft.deliveryWindowEnd = date(end)
        }
        return draft
    }

    /// The first day this can still be picked up on: today if pickup hasn't
    /// opened yet, otherwise tomorrow.
    func nextPickupDay(after now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        if draft(on: today, calendar: calendar).pickupDate > now { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    // MARK: - Wall-clock minutes

    /// Minutes after midnight of `day`, counting whole days by the calendar.
    /// Seconds are dropped, as the pickers never show them.
    static func minute(of date: Date, after day: Date, calendar: Calendar) -> Int {
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: date)).day ?? 0
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return days * 1440 + (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    static func date(_ minute: Int, after day: Date, calendar: Calendar) -> Date {
        let days = minute >= 0 ? minute / 1440 : (minute - 1439) / 1440
        let rest = minute - days * 1440
        let date = calendar.date(byAdding: .day, value: days, to: day) ?? day
        return calendar.date(bySettingHour: rest / 60, minute: rest % 60, second: 0, of: date)
            // A time skipped by a daylight-saving change: count forward from midnight.
            ?? calendar.date(byAdding: .minute, value: rest, to: date) ?? date
    }
}

extension SavedLoad {
    /// "07:00", "15:00 next day", "06:00 in 2 days": a stored time as it reads
    /// on the paperwork.
    static func timeText(_ minute: Int, calendar: Calendar = .current) -> String {
        let reference = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        let days = minute >= 0 ? minute / 1440 : 0
        let time = date(minute - days * 1440, after: reference, calendar: calendar)
            .formatted(date: .omitted, time: .shortened)
        switch days {
        case 0: return time
        case 1: return "\(time) next day"
        default: return "\(time) in \(days) days"
        }
    }

    /// One line on when this runs, for the list.
    var scheduleSummary: String {
        var parts = ["Pickup \(Self.timeText(pickupMinute))"]
        if let start = deliveryWindowStartMinute, let end = deliveryWindowEndMinute {
            parts.append("deliver \(Self.timeText(start))–\(Self.timeText(end))")
        }
        if let deadline = deliveryDeadlineMinute {
            parts.append("by \(Self.timeText(deadline))")
        }
        return parts.joined(separator: " · ")
    }
}
