import Foundation

/// What running the truck costs per mile: fuel, maintenance, insurance,
/// payments, the lot. Entered once in Settings.
///
/// Stored per metre so switching between miles and kilometres never changes
/// the real cost, only how it's shown. Zero means it hasn't been entered, and
/// the route then shows pay only, as it always did.
///
/// It's charged on every mile, empty ones included. That's the point: an
/// empty run earns nothing but still burns fuel, and leaving it out is what
/// makes a load look better than it is.
struct OperatingCosts: Equatable {
    static let storageKey = "costPerMeter"

    var perMeter: Double

    var isSet: Bool { perMeter > 0 }

    func perUnit(_ unit: DistanceUnit) -> Double {
        perMeter * unit.metersPerUnit
    }

    static func fromPerUnit(_ amount: Double, unit: DistanceUnit) -> OperatingCosts {
        OperatingCosts(perMeter: max(0, amount) / unit.metersPerUnit)
    }

    static var current: OperatingCosts {
        OperatingCosts(perMeter: UserDefaults.standard.double(forKey: storageKey))
    }

    static let none = OperatingCosts(perMeter: 0)
}
