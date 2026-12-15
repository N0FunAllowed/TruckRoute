import Foundation

/// Walks a planned route's stops in order and works out when the truck is
/// scheduled to reach and leave each one.
///
/// This is a pure, synchronous function over `[RouteStop]` — it needs
/// nothing from MapKit or the network, only each stop's already-measured
/// `travelTime`. That's deliberate: it's the one piece of the route planner
/// worth unit-testing directly, without standing up a live directions call
/// for every scenario.
enum RouteScheduler {
    /// When a working day starts if nothing says otherwise.
    static let defaultDayStartHour = 8

    /// Returns the same stops with `scheduledArrival`, `scheduledDeparture`,
    /// `isLate` and `hasUnknownSchedule` filled in.
    ///
    /// The clock only ever anchors from a stop's own `day` — never from the
    /// yard stops at either end, which carry no day of their own. That's what
    /// keeps a route whose first load is days out from being scheduled as if
    /// it started this morning: nothing anchors the clock until the first
    /// stop that actually has a day does.
    static func schedule(
        _ stops: [RouteStop],
        rules: DrivingRules? = nil,
        calendar: Calendar = .current
    ) -> [RouteStop] {
        var result = stops
        var clock: Date?
        var shift = Shift()
        /// The operating day the clock is currently working through. Tracked
        /// separately from the clock itself on purpose: a day's work can run
        /// past midnight, and deriving the operating day from the clock's own
        /// calendar day would then see the next same-day stop as a new day
        /// and reset the clock backwards to that morning.
        var activeOperatingDay: Date?
        /// Set once a leg's drive time is missing. Everything downstream of
        /// that within the same operating day is a guess, so it's reported as
        /// unknown rather than as an optimistic time.
        var scheduleIsUnknown = false

        for index in result.indices {
            var stop = result[index]
            let stopDay = stop.day.map { calendar.startOfDay(for: $0) }

            // Reset only when the stop's *assigned* operating day advances.
            if let stopDay, stopDay != activeOperatingDay {
                activeOperatingDay = stopDay
                // A new day starts in time to reach its first stop as it
                // opens (see `dayStart(reaching:)`), unless the truck is
                // still busy with the previous day's work by then — a drop
                // whose window opens the next afternoon, say. The truck can't
                // be in two places, so the later of the two wins; always
                // taking the day start would schedule the new day's first
                // stop before the truck could possibly get there and hide it
                // being late.
                let start = dayStart(
                    reaching: stop,
                    travelTime: index > 0 ? stop.travelTime : 0,
                    on: stopDay,
                    rules: rules,
                    calendar: calendar
                )
                if let rules, let previous = clock, previous < start {
                    // A new day is a new shift, and a new shift needs ten
                    // hours off first: a day that ended at 11pm can't start
                    // again at 8am.
                    clock = max(start, previous.addingTimeInterval(rules.restLength))
                    shift = Shift(start: clock)
                } else {
                    let resumingFromUnknown = clock == nil
                    clock = max(start, clock ?? start)
                    // Nothing is known about the shift before an unmeasured
                    // leg, so the day starts one fresh.
                    if resumingFromUnknown || shift.start == nil { shift = Shift(start: clock) }
                }
                // An earlier unmeasured leg left the clock nil, so this day
                // is anchored to its own start and the unknown stops
                // mattering from here. That assumes the unknown day finished
                // before this one began, which is the open design question
                // `testANewOperatingDayRecoversFromAnEarlierMissingLeg` pins.
                scheduleIsUnknown = false

                // The first thing a driver wants to know is when to leave
                // the yard. Only said when the drive to the first stop is
                // known: without it the time would be a guess.
                if index == 1, result[0].kind == .start, stop.travelTime != nil {
                    result[0].scheduledDeparture = clock
                }
            }

            // Resetting the clock for a new day is not a substitute for the
            // drive to get here: the two were once an if/else, which made the
            // first stop of any day look like it arrived with no travel at all.
            if index > 0 {
                if let travelTime = stop.travelTime {
                    let leave = clock
                    defer {
                        stop.scheduledLeave = leave
                        stop.legDuration = leave.flatMap { start in clock.map { $0.timeIntervalSince(start) } }
                    }
                    if let rules, let current = clock {
                        if shift.start == nil { shift = Shift(start: current) }
                        let leg = drive(travelTime, from: current, shift: &shift, rules: rules)
                        clock = leg.arrival
                        stop.breaksBefore = leg.breaks
                        stop.restsBefore = leg.rests
                    } else {
                        clock = clock?.addingTimeInterval(travelTime)
                    }
                } else {
                    scheduleIsUnknown = true
                }
            }

            guard !scheduleIsUnknown else {
                stop.hasUnknownSchedule = true
                stop.scheduledArrival = nil
                stop.scheduledDeparture = nil
                stop.scheduledLeave = nil
                stop.legDuration = nil
                // An unknown arrival can't be called late — or on time.
                stop.isLate = false
                clock = nil
                result[index] = stop
                continue
            }

            // Arriving before the window opens just means waiting for it.
            if let windowStart = stop.windowStart, let arrival = clock, arrival < windowStart {
                // A wait long enough to count as a full rest is one: the
                // driver comes back to a fresh shift when the window opens.
                if let rules, windowStart.timeIntervalSince(arrival) >= rules.restLength {
                    shift = Shift(start: windowStart)
                }
                clock = windowStart
            }

            stop.hasUnknownSchedule = false
            stop.scheduledArrival = clock

            if let deadline = stop.deadline, let arrival = clock {
                stop.isLate = arrival > deadline
            } else {
                stop.isLate = false
            }

            let departure = clock?.addingTimeInterval(TimeInterval(stop.serviceDurationMinutes * 60))
            stop.scheduledDeparture = departure
            clock = departure

            result[index] = stop
        }

        return result
    }

    /// Where the driver stands in the current shift.
    struct Shift {
        var start: Date?
        var driven: TimeInterval = 0
        var drivenSinceBreak: TimeInterval = 0
    }

    /// Drives one leg under the rules, stopping for a break or a full rest
    /// whenever a limit is reached, and returns when the truck gets there.
    static func drive(
        _ duration: TimeInterval,
        from departure: Date,
        shift: inout Shift,
        rules: DrivingRules
    ) -> (arrival: Date, breaks: Int, rests: Int) {
        var clock = departure
        var remaining = duration
        var breaks = 0
        var rests = 0
        let start = shift.start ?? departure
        shift.start = start

        // Each pass either finishes the leg or takes a break or rest, so the
        // count of passes is bounded by the leg's length; the cap is only a
        // guard against a rule set that could never let the truck move.
        for _ in 0..<1_000 where remaining > 0 {
            let windowLeft = (shift.start ?? clock).addingTimeInterval(rules.dutyWindow).timeIntervalSince(clock)
            let allowed = max(0, min(
                rules.maxDriving - shift.driven,
                windowLeft,
                rules.drivingBeforeBreak - shift.drivenSinceBreak
            ))
            let stint = min(allowed, remaining)
            clock = clock.addingTimeInterval(stint)
            shift.driven += stint
            shift.drivenSinceBreak += stint
            remaining -= stint
            guard remaining > 0 else { break }

            let shiftHasRoom = shift.driven < rules.maxDriving
                && (shift.start ?? clock).addingTimeInterval(rules.dutyWindow).timeIntervalSince(clock) > rules.breakLength
            if shift.drivenSinceBreak >= rules.drivingBeforeBreak && shiftHasRoom {
                clock = clock.addingTimeInterval(rules.breakLength)
                shift.drivenSinceBreak = 0
                breaks += 1
            } else {
                clock = clock.addingTimeInterval(rules.restLength)
                shift = Shift(start: clock)
                rests += 1
            }
        }
        return (clock, breaks, rests)
    }

    /// When the truck sets off for an operating day's first stop: just in
    /// time to get there as it opens. A 6 a.m. appointment means leaving
    /// before six, not at the usual hour and turning up late; a 3 p.m. one
    /// means not starting the 14-hour clock at eight to sit at the dock. A
    /// first stop that sets no opening time, or whose drive couldn't be
    /// measured, starts at the usual hour.
    private static func dayStart(
        reaching stop: RouteStop,
        travelTime: TimeInterval?,
        on day: Date,
        rules: DrivingRules?,
        calendar: Calendar
    ) -> Date {
        guard let opens = stop.windowStart, let travelTime else {
            return dayStart(for: day, calendar: calendar)
        }
        // The drive as it will really go, any break it needs included. A new
        // day starts a fresh shift, so where it starts doesn't change how long
        // it takes; measuring it from the opening time is as good as any.
        var legTime = travelTime
        if let rules {
            var shift = Shift(start: opens)
            legTime = drive(travelTime, from: opens, shift: &shift, rules: rules)
                .arrival.timeIntervalSince(opens)
        }
        return opens.addingTimeInterval(-legTime)
    }

    private static func dayStart(for day: Date, calendar: Calendar) -> Date {
        calendar.date(
            bySettingHour: defaultDayStartHour,
            minute: 0,
            second: 0,
            of: day
        ) ?? day
    }
}
