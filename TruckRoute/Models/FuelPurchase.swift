import Foundation
import SwiftData

/// One fill-up: how much, what it cost, and which state or province it was
/// bought in. Fuel tax returns credit the tax already paid at the pump state
/// by state, so where it was bought matters as much as how much.
///
/// Every property has an inline default, as iCloud sync requires.
@Model
final class FuelPurchase {
    var date: Date = Date.now
    /// Litres, whatever the display unit, the way distances are kept in
    /// metres: switching units never changes what was bought.
    var litres: Double = 0
    /// What the fill-up cost in all. Nil when it wasn't entered.
    var totalCost: Double? = nil
    /// The state or province code ("IL", "ON"); empty when not known yet.
    var jurisdiction: String = ""
    /// "Pilot 1234, Joliet": whatever helps find the receipt later.
    var station: String = ""
    var notes: String = ""
    /// A photo or scan of the receipt, kept for the audit trail.
    @Attribute(.externalStorage) var receiptData: Data? = nil
    var receiptIsPDF: Bool = false

    init(date: Date = .now, litres: Double = 0, totalCost: Double? = nil, jurisdiction: String = "", station: String = "") {
        self.date = date
        self.litres = litres
        self.totalCost = totalCost
        self.jurisdiction = jurisdiction
        self.station = station
    }

    /// Price per gallon or litre, in the chosen unit.
    func price(per unit: DistanceUnit) -> Double? {
        let volume = FuelVolume.amount(litres, in: unit)
        guard let totalCost, volume > 0 else { return nil }
        return totalCost / volume
    }
}

/// Fuel is shown in US gallons wherever distances are in miles and in
/// litres wherever they're in kilometres: the way it's sold and taxed on
/// each side of the border.
enum FuelVolume {
    static let litresPerGallon = 3.785411784

    static func abbreviation(_ unit: DistanceUnit) -> String {
        unit == .miles ? "gal" : "L"
    }

    static func name(_ unit: DistanceUnit) -> String {
        unit == .miles ? "Gallons" : "Litres"
    }

    /// Gallons or litres from litres.
    static func amount(_ litres: Double, in unit: DistanceUnit) -> Double {
        unit == .miles ? litres / litresPerGallon : litres
    }

    /// Litres from gallons or litres.
    static func litres(_ amount: Double, in unit: DistanceUnit) -> Double {
        unit == .miles ? amount * litresPerGallon : amount
    }

    /// Miles per gallon, or litres per 100 km, from metres and litres.
    static func economy(distance: Double, litres: Double, in unit: DistanceUnit) -> Double? {
        guard distance > 0, litres > 0 else { return nil }
        switch unit {
        case .miles: return (distance / unit.metersPerUnit) / (litres / litresPerGallon)
        case .kilometers: return litres / (distance / 1000) * 100
        }
    }

    static func economyLabel(_ unit: DistanceUnit) -> String {
        unit == .miles ? "mpg" : "L/100 km"
    }
}

/// A fill-up as a plain value, for reports that are tested without a
/// database.
struct FuelEntry: Equatable {
    var date: Date
    var litres: Double
    var jurisdiction: String
    var cost: Double? = nil
}

extension FuelEntry {
    init(_ purchase: FuelPurchase) {
        self.init(date: purchase.date, litres: purchase.litres, jurisdiction: purchase.jurisdiction, cost: purchase.totalCost)
    }
}

extension Format {
    /// "105.2 gal" or "398.3 L".
    static func fuel(_ litres: Double, in unit: DistanceUnit, decimals: Int = 1) -> String {
        let amount = FuelVolume.amount(litres, in: unit)
        return amount.formatted(.number.precision(.fractionLength(decimals))) + " " + FuelVolume.abbreviation(unit)
    }

    /// "6.4 mpg" or "36.8 L/100 km".
    static func economy(distance: Double, litres: Double, in unit: DistanceUnit) -> String? {
        FuelVolume.economy(distance: distance, litres: litres, in: unit).map {
            $0.formatted(.number.precision(.fractionLength(1))) + " " + FuelVolume.economyLabel(unit)
        }
    }

    /// "$3.92/gal", to the tenth of a cent the way pumps show it.
    static func fuelPrice(_ amount: Double, in unit: DistanceUnit, currency: String = Currency.current) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(2...3))) + "/" + FuelVolume.abbreviation(unit)
    }
}
