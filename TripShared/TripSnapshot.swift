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
}

/// Where the snapshot lives: a file in the container the app and its widget
/// extension share.
enum TripSnapshotStore {
    static let appGroup = "group.com.n0funallowed.TruckRoute"

    static var url: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("trip.json")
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
