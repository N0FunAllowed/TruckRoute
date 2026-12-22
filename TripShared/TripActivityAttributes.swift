import ActivityKit
import Foundation

/// The Lock Screen and Dynamic Island's next stop, kept up to date by the
/// app as the driver works through the day.
struct TripActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var stop: TripSnapshot.Stop
        var stopsLeft: Int
    }
}
