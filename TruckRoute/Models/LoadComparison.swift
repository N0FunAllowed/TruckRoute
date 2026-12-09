import Foundation

/// The same week planned twice, without a load and with it: what taking the
/// load actually changes.
///
/// A load's own rate per mile can look fine and still make the week worse, if
/// getting to it means a long empty run or a detour. Comparing whole weeks
/// catches that, because the empty miles land wherever they really fall.
struct LoadComparison {
    let without: PlannedRoute
    let with: PlannedRoute

    var addedDistance: Double { with.totalDistance - without.totalDistance }
    var addedEmptyDistance: Double { with.emptyDistance - without.emptyDistance }
    var addedDriveTime: TimeInterval { with.totalTravelTime - without.totalTravelTime }
    var addedPay: Double { (with.totalRate ?? 0) - (without.totalRate ?? 0) }

    /// Pay less costs, with an empty week counting as zero.
    private static func kept(_ route: PlannedRoute, _ costs: OperatingCosts) -> Double {
        (route.totalRate ?? 0) - route.totalCosts(costs)
    }

    /// What the load adds to what you keep that week, after the extra miles it
    /// causes and its own extras. Nil when there are no costs to go on, since
    /// then all there is to say is the pay.
    func addedProfit(_ costs: OperatingCosts) -> Double? {
        guard with.hasCosts(costs) else { return nil }
        return Self.kept(with, costs) - Self.kept(without, costs)
    }

    /// What the extra pay earns over the extra miles: the load's real rate
    /// once its effect on the rest of the week is counted. Nil when it adds
    /// less than one mile (or km), where the division would produce a
    /// meaningless huge number; the profit line says it better then.
    func addedRate(per unit: DistanceUnit) -> Double? {
        guard addedDistance >= unit.metersPerUnit else { return nil }
        return addedPay / (addedDistance / unit.metersPerUnit)
    }

    /// A leg went unmeasured on one side or the other, so the difference
    /// can't be trusted.
    var isComplete: Bool {
        without.unmeasuredLegs == 0 && with.unmeasuredLegs == 0
    }
}
