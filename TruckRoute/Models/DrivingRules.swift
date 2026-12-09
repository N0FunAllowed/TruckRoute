import Foundation

/// The hours-of-service limits the schedule respects, so an arrival time is
/// one a driver can legally make.
///
/// These are the main US federal rules for property-carrying drivers. The
/// weekly 60/70-hour limit and the split-sleeper and short-haul exceptions
/// aren't modelled; they depend on a driver's recent days and choices that
/// a weekly planner doesn't know.
struct DrivingRules: Equatable {
    /// Driving allowed in one shift.
    var maxDriving: TimeInterval = 11 * 3600
    /// No driving once this long has passed since the shift began, whatever
    /// the truck did in between (loading, waiting, breaks).
    var dutyWindow: TimeInterval = 14 * 3600
    /// Driving allowed before a break is required.
    var drivingBeforeBreak: TimeInterval = 8 * 3600
    var breakLength: TimeInterval = 30 * 60
    /// Time off that starts a fresh shift.
    var restLength: TimeInterval = 10 * 3600

    static let us = DrivingRules()

    static let storageKey = "followsDrivingRules"

    /// On unless turned off in Settings: an honest schedule is the default.
    static func current(in defaults: UserDefaults = .standard) -> DrivingRules? {
        (defaults.object(forKey: storageKey) as? Bool ?? true) ? .us : nil
    }
}
