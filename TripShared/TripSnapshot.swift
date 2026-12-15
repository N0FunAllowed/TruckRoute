import Foundation

/// The trip as the widgets, the Lock Screen and Siri see it: the next stop
/// and the few after, already worked out by the app. The widget extension
/// can't open the app's database, so the app writes this small file into the
/// App Group container whenever it changes.
struct TripSnapshot: Codable, Equatable {
    var next: Stop?
    var later: [Stop] = []
    /// Pickups and drop-offs still to do, the next one included.
    var stopsLeft = 0
    /// Every stop is done, the run home included.
    var isFinished = false

    struct Stop: Codable, Equatable, Hashable {
        enum Kind: String, Codable {
            case pickup, dropoff, yard
        }

        var kind: Kind
        var name: String
        var address: String
        var loadReference: String?
        var latitude: Double
        var longitude: Double
        /// When to set off, by the plan.
        var leaveBy: Date?
        /// When the truck gets there: the real time once it has, otherwise
        /// the best projection.
        var arrival: Date?
        var opens: Date?
        var deadline: Date?
        var isLate = false
        var isEnRoute = false
        /// At the dock since then; nil until arrived.
        var arrivedAt: Date?
        /// When the free time at the dock runs out.
        var detentionStartsAt: Date?
        /// Which load the stop belongs to, as the app can look it up again,
        /// so a Lock Screen button can mark it. Nil for the yard.
        var loadID: String?

        /// What the Lock Screen's button does at this stop.
        enum Step: String, Codable {
            case arrived, loaded, delivered, home

            var title: String {
                switch self {
                case .arrived: "Arrived"
                case .loaded: "Loaded"
                case .delivered: "Delivered"
                case .home: "Back at yard"
                }
            }

            var symbol: String {
                switch self {
                case .arrived: "flag.fill"
                case .loaded: "shippingbox.fill"
                case .delivered: "checkmark.circle.fill"
                case .home: "house.fill"
                }
            }
        }

        var nextStep: Step {
            switch kind {
            case .yard: .home
            case .pickup: arrivedAt == nil ? .arrived : .loaded
            case .dropoff: arrivedAt == nil ? .arrived : .delivered
            }
        }

        /// The address without a trailing country, which on a Lock Screen
        /// line only pushes the town out of view.
        var shortAddress: String { TripSnapshot.shortAddress(address) }

        var kindLabel: String {
            switch kind {
            case .pickup: "Pick up"
            case .dropoff: "Drop off"
            case .yard: "Back to yard"
            }
        }

        var symbol: String {
            switch kind {
            case .pickup: "arrow.up.circle.fill"
            case .dropoff: "arrow.down.circle.fill"
            case .yard: "house.circle.fill"
            }
        }
    }

    static let empty = TripSnapshot()

    /// The trip one step on, worked out from the snapshot alone: what the
    /// Lock Screen shows straight after its button is tapped, before the app
    /// has had a chance to plan it properly.
    func advanced(by step: Stop.Step, at now: Date, freeTime: TimeInterval) -> TripSnapshot {
        var copy = self
        guard var next = copy.next else { return copy }
        switch step {
        case .arrived:
            next.arrivedAt = now
            next.arrival = now
            next.isEnRoute = false
            next.isLate = next.deadline.map { now > $0 } ?? false
            next.detentionStartsAt = max(now, next.opens ?? now).addingTimeInterval(freeTime)
            copy.next = next
        case .loaded, .delivered:
            copy.stopsLeft = max(0, copy.stopsLeft - (next.kind == .yard ? 0 : 1))
            if var following = copy.later.first {
                // Loaded means rolling toward this load's drop-off. After a
                // delivery the next pickup may not have been set off for.
                if step == .loaded { following.isEnRoute = true }
                copy.next = following
                copy.later.removeFirst()
            } else {
                copy.next = nil
                copy.isFinished = true
            }
        case .home:
            copy.next = nil
            copy.later = []
            copy.stopsLeft = 0
            copy.isFinished = true
        }
        return copy
    }

    /// An address without a trailing country: "Aurora, IL 60505".
    static func shortAddress(_ address: String) -> String {
        var parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let countries: Set<String> = ["united states", "usa", "us", "canada", "mexico", "méxico"]
        if parts.count > 1, let last = parts.last, countries.contains(last.lowercased()) {
            parts.removeLast()
        }
        return parts.joined(separator: ", ")
    }
}

/// Where the snapshot lives: a file in the container the app and its widget
/// extension share.
enum TripSnapshotStore {
    static let appGroup = "group.com.n0funallowed.TruckRoute"

    /// Falls back to this process's own Application Support folder when the
    /// App Group isn't there (a build signed without it): widgets then go
    /// without, but Siri, which asks the app itself, still gets an answer.
    static var url: URL? {
        let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                             appropriateFor: nil, create: true))
        return folder?.appendingPathComponent("trip.json")
    }

    static func read() -> TripSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TripSnapshot.self, from: data)
    }

    static func write(_ snapshot: TripSnapshot) {
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
