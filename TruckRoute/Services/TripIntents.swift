import AppIntents
import Foundation

/// "What's my next stop?" Answered from the same snapshot the widgets read,
/// so Siri can say it without opening the app.
struct NextStopIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Stop"
    static let description = IntentDescription("Where you're headed next, when to leave, and when you'll get there.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = TripSnapshot.spokenSummary(TripSnapshotStore.read())
        return .result(dialog: IntentDialog(stringLiteral: answer))
    }
}

/// Opens the app on the Today tab.
struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today"
    static let description = IntentDescription("Shows your next stop in TruckRoute.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppNavigation.shared.tab = .today
        return .result()
    }
}

struct TruckRouteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextStopIntent(),
            phrases: [
                "What's my next stop in \(.applicationName)",
                "Next stop in \(.applicationName)",
                "Where am I going next in \(.applicationName)",
            ],
            shortTitle: "Next Stop",
            systemImageName: "mappin.and.ellipse"
        )
        AppShortcut(
            intent: OpenTodayIntent(),
            phrases: [
                "Open today in \(.applicationName)",
                "Show my trip in \(.applicationName)",
            ],
            shortTitle: "Today",
            systemImageName: "steeringwheel"
        )
    }
}

extension TripSnapshot {
    /// A sentence or two for Siri to read out. Nil means nothing has ever
    /// been planned on this phone.
    static func spokenSummary(_ snapshot: TripSnapshot?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let snapshot else {
            return "There's no trip planned yet. Add your loads in TruckRoute and it'll plan the route."
        }
        guard let stop = snapshot.next, !snapshot.isFinished else {
            return "No stops left. That's the trip done."
        }

        func time(_ date: Date) -> String {
            let clock = date.formatted(date: .omitted, time: .shortened)
            if calendar.isDate(date, inSameDayAs: now) { return clock }
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
                return "tomorrow at \(clock)"
            }
            return "\(date.formatted(.dateTime.weekday(.wide))) at \(clock)"
        }

        /// "Badger Paper Co." already ends the sentence.
        func ended(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }

        let place: String
        switch stop.kind {
        case .pickup: place = "pick up at \(stop.name)"
        case .dropoff: place = "drop off at \(stop.name)"
        case .yard: place = "back to \(stop.name)"
        }

        if let arrivedAt = stop.arrivedAt {
            var sentence = "You're at \(stop.name), since \(time(arrivedAt))."
            if let detention = stop.detentionStartsAt {
                sentence += detention > now
                    ? " Free time runs out at \(time(detention))."
                    : " You're on detention since \(time(detention))."
            }
            if let after = snapshot.later.first {
                let what = after.kind == .dropoff ? "drop off at" : after.kind == .pickup ? "pick up at" : "back to"
                sentence += " After that, " + ended("\(what) \(after.name)")
            }
            return sentence
        }

        var sentence = "Next, " + ended(place)
        if stop.isEnRoute {
            if let arrival = stop.arrival { sentence += " You'll get there about \(time(arrival))." }
        } else if let leaveBy = stop.leaveBy {
            sentence += leaveBy > now
                ? " Leave by \(time(leaveBy))"
                : " You should be on your way; the plan had you leaving at \(time(leaveBy))"
            sentence += stop.arrival.map { " to get there about \(time($0))." } ?? "."
        } else if let arrival = stop.arrival {
            sentence += " You'll get there about \(time(arrival))."
        }
        if stop.isLate, let deadline = stop.deadline {
            sentence += " That's after the \(time(deadline)) cutoff, so it's worth a call ahead."
        }
        return sentence
    }
}
