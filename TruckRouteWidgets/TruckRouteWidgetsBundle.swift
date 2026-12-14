import SwiftUI
import WidgetKit

@main
struct TruckRouteWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NextStopWidget()
        TripLiveActivity()
    }
}

extension TripSnapshot.Stop.Kind {
    var color: Color {
        switch self {
        case .pickup: .blue
        case .dropoff: .green
        case .yard: .gray
        }
    }
}

extension TripSnapshot.Stop {
    /// "Leave 7:16 AM", "ETA 8:00 AM", "At the dock": the one time that
    /// matters right now.
    var headlineTime: (label: String, date: Date?) {
        if arrivedAt != nil { return ("At dock since", arrivedAt) }
        if !isEnRoute, let leaveBy, leaveBy > .now { return ("Leave", leaveBy) }
        return (isLate ? "Late · ETA" : "ETA", arrival)
    }
}

/// Opens the app at Today.
let todayURL = URL(string: "truckroute://today")!
