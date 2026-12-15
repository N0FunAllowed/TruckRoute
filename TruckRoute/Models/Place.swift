import Foundation
import CoreLocation
import SwiftData

/// An entry in the address book. Loads point at these rather than carrying
/// their own address text, so a yard's address is typed once and its geocoded
/// coordinate is reused by every load that touches it.
@Model
final class Place {
    var name: String = ""
    var address: String = ""
    var notes: String = ""
    /// Exactly one place is the yard every route starts from.
    var isHomeBase: Bool = false

    var latitude: Double? = nil
    var longitude: Double? = nil

    // The other ends of the loads' and saved loads' links to this place.
    // Nothing reads them; iCloud sync needs every relationship to have an
    // inverse, and with two links from each model to a place SwiftData
    // can't work out which is which unless told.
    @Relationship(deleteRule: .nullify, inverse: \Load.pickup)
    var pickupLoads: [Load]? = []
    @Relationship(deleteRule: .nullify, inverse: \Load.dropoff)
    var dropoffLoads: [Load]? = []
    @Relationship(deleteRule: .nullify, inverse: \SavedLoad.pickup)
    var savedPickups: [SavedLoad]? = []
    @Relationship(deleteRule: .nullify, inverse: \SavedLoad.dropoff)
    var savedDropoffs: [SavedLoad]? = []

    init(
        name: String = "",
        address: String = "",
        notes: String = "",
        isHomeBase: Bool = false
    ) {
        self.name = name
        self.address = address
        self.notes = notes
        self.isHomeBase = isHomeBase
    }

    var coordinate: CLLocationCoordinate2D? {
        get {
            guard let latitude, let longitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        set {
            latitude = newValue?.latitude
            longitude = newValue?.longitude
        }
    }

    var displayName: String {
        name.isEmpty ? address : name
    }

    /// Makes `place` the one home base, clearing the flag from every other.
    static func makeHomeBase(_ place: Place, among places: [Place]) {
        for other in places where !other.isSame(as: place) && other.isHomeBase {
            other.isHomeBase = false
        }
        place.isHomeBase = true
    }

    /// Whether `other` is this same address-book entry. By stored ID rather
    /// than by object: a place reached through a load's `pickup` can come
    /// back as a fresh object each time it's read.
    func isSame(as other: Place?) -> Bool {
        guard let other else { return false }
        return self === other || persistentModelID == other.persistentModelID
    }

    /// How many of `loads` would be left without an address if this one went.
    func loadsInUse(among loads: [Load]) -> Int {
        loads.filter { isSame(as: $0.pickup) || isSame(as: $0.dropoff) }.count
    }

    /// What deleting this address would actually cost, in a sentence fit to put
    /// in front of someone about to confirm it.
    ///
    /// Lives on the model rather than in a view because both the address list
    /// and the address form delete, and a warning that only one of them showed
    /// would be worse than none.
    func deletionWarning(among loads: [Load], saved: [SavedLoad] = []) -> String {
        var warnings: [String] = []
        if isHomeBase {
            warnings.append("It's your home base — routes won't have a starting point until you pick a new one.")
        }
        let count = loadsInUse(among: loads)
        if count > 0 {
            warnings.append("\(count) load\(count == 1 ? "" : "s") use this address and will be left without one.")
        }
        let savedCount = saved.filter { isSame(as: $0.pickup) || isSame(as: $0.dropoff) }.count
        if savedCount > 0 {
            warnings.append("\(savedCount) saved load\(savedCount == 1 ? "" : "s") use it too.")
        }
        return warnings.isEmpty ? "Nothing is using this address." : warnings.joined(separator: " ")
    }
}
