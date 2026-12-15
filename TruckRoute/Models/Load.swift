import Foundation
import SwiftData

/// Every stored property has an inline default and every relationship is
/// optional: that's what iCloud sync (CloudKit) requires of a model, and an
/// inline default is also what lets SwiftData migrate rows saved by older
/// builds without the field.
@Model
final class Load {
    var reference: String = ""
    var pickup: Place? = nil
    var dropoff: Place? = nil
    var pickupDate: Date = Date.now
    /// When the pickup window closes. Nil means "any time at or after
    /// pickupDate" — arriving early just means waiting.
    var pickupWindowEnd: Date? = nil
    var deliveryDate: Date? = nil
    /// An actual delivery window, separate from the deliveryDate deadline
    /// above. When deliveryWindowEnd is nil, deliveryDate alone remains the
    /// deadline — existing loads with only a deadline keep working exactly
    /// as before.
    var deliveryWindowStart: Date? = nil
    var deliveryWindowEnd: Date? = nil
    /// How long the truck sits at each of this load's stops, in minutes.
    /// Declared with an inline default (not just in `init`) so SwiftData can
    /// lightweight-migrate existing rows that predate this field.
    var serviceDurationMinutes: Int = Load.defaultServiceDurationMinutes
    var notes: String = ""
    /// What the load pays, before any costs. Nil when it isn't known yet.
    var rate: Double? = nil
    /// Anything this load costs on top of the per-mile cost in Settings:
    /// tolls, a lumper fee, a scale ticket. Nil when there's nothing extra.
    /// Optional with an inline default so existing rows migrate untouched.
    var extraCost: Double? = nil
    /// Delivered loads are done — kept for the record, but out of the way of
    /// both the working list and route planning. Inline default for the
    /// same migration reason as `serviceDurationMinutes`: master already
    /// ships a `Load` without this field.
    var isDelivered: Bool = false
    /// The miles driven for this load the last time a route was planned: the
    /// empty run to the pickup plus the loaded run, in metres. Kept on the
    /// load so History can show rate per mile and profit after the week's
    /// route is long gone. Nil until a route has measured it.
    var routeDistance: Double? = nil
    /// Of `routeDistance`, the loaded part, in metres.
    var routeLoadedDistance: Double? = nil
    /// Whether the money for a delivered load has come in. Separate from
    /// delivery because brokers often pay weeks later, and knowing who still
    /// owes what is half the bookkeeping.
    var isPaid: Bool = false

    /// The broker's load or PRO number, for the invoice and for calling in.
    var loadNumber: String = ""
    /// Who to call or text with updates, and where the invoice goes.
    var brokerPhone: String = ""
    var brokerEmail: String = ""

    // Trip progress, filled in from the Today tab as the load is run. Each is
    // the moment the driver tapped it; nil until then.
    /// Set off for the pickup: tapped Navigate or On my way. Lets the Today
    /// tab tell "driving there" from "hasn't left yet".
    var headedToPickupAt: Date? = nil
    var arrivedAtPickup: Date? = nil
    /// Loaded and rolling: the pickup is done.
    var leftPickup: Date? = nil
    var arrivedAtDropoff: Date? = nil
    /// When it was marked delivered, from Today or the Loads list.
    var deliveredAt: Date? = nil

    /// Set the first time an invoice is made, and kept, so sending it again
    /// doesn't give the same load a second number.
    var invoiceNumber: String? = nil
    var invoicedAt: Date? = nil
    /// When the invoice said to pay by, from the terms it went out with.
    var invoiceDueAt: Date? = nil
    /// When it was marked paid: how long each customer takes to pay.
    var paidAt: Date? = nil

    /// Miles driven in each state or province for this load's own legs (the
    /// empty run to the pickup and the loaded run), in metres, keyed by
    /// region code. JSON, because a dictionary isn't a type every store
    /// (CloudKit included) can hold directly. See `stateMiles`.
    var stateMilesData: Data? = nil
    /// The same for the empty run home after this load, when it was the last
    /// one before the yard. It belongs to no load's pay, but it's still miles
    /// driven in a state, and fuel tax reports count every one.
    var homeRunStateMilesData: Data? = nil

    /// Photos and scans kept with the load: the rate confirmation, the
    /// signed proof of delivery. Deleted with the load.
    @Relationship(deleteRule: .cascade, inverse: \LoadDocument.load)
    var documents: [LoadDocument]? = []

    static let defaultServiceDurationMinutes = 30

    init(
        reference: String = "",
        pickup: Place? = nil,
        dropoff: Place? = nil,
        pickupDate: Date = .now,
        pickupWindowEnd: Date? = nil,
        deliveryDate: Date? = nil,
        deliveryWindowStart: Date? = nil,
        deliveryWindowEnd: Date? = nil,
        serviceDurationMinutes: Int = Load.defaultServiceDurationMinutes,
        notes: String = "",
        rate: Double? = nil,
        extraCost: Double? = nil,
        isDelivered: Bool = false
    ) {
        self.reference = reference
        self.pickup = pickup
        self.dropoff = dropoff
        self.pickupDate = pickupDate
        self.pickupWindowEnd = pickupWindowEnd
        self.deliveryDate = deliveryDate
        self.deliveryWindowStart = deliveryWindowStart
        self.deliveryWindowEnd = deliveryWindowEnd
        self.serviceDurationMinutes = serviceDurationMinutes
        self.notes = notes
        self.rate = rate
        self.extraCost = extraCost
        self.isDelivered = isDelivered
    }

    var displayName: String {
        if !reference.isEmpty { return reference }
        if !loadNumber.isEmpty { return "Load \(loadNumber)" }
        let from = pickup?.displayName ?? "?"
        let to = dropoff?.displayName ?? "?"
        return "\(from) → \(to)"
    }
}

extension Load {
    /// Copies each load's measured miles from a freshly planned route, so they
    /// outlive the route. A load whose legs weren't all measured keeps what it
    /// had rather than being wiped.
    static func recordMiles(from route: PlannedRoute, onto loads: [Load]) {
        let byID = Dictionary(uniqueKeysWithValues: loads.map { (ObjectIdentifier($0), $0) })
        for stop in route.stops where stop.kind == .dropoff {
            guard let id = stop.loadID, let load = byID[id], let all = stop.allMiles else { continue }
            load.routeDistance = all
            load.routeLoadedDistance = stop.distance
        }
    }
}

extension Load {
    /// Marks the load delivered now, unless it already was. The drop-off's
    /// arrival is filled in too when nothing recorded it, so the stop
    /// doesn't read as still to come.
    func markDelivered(at date: Date = .now) {
        isDelivered = true
        if deliveredAt == nil { deliveredAt = date }
    }

    /// Back on the board: undoes delivery, the delivery time with it.
    func markUndelivered() {
        isDelivered = false
        deliveredAt = nil
    }

    var stateMiles: [String: Double] {
        get { Self.decodeMiles(stateMilesData) }
        set { stateMilesData = Self.encodeMiles(newValue) }
    }

    var homeRunStateMiles: [String: Double] {
        get { Self.decodeMiles(homeRunStateMilesData) }
        set { homeRunStateMilesData = Self.encodeMiles(newValue) }
    }

    private static func decodeMiles(_ data: Data?) -> [String: Double] {
        guard let data else { return [:] }
        return (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
    }

    private static func encodeMiles(_ miles: [String: Double]) -> Data? {
        miles.isEmpty ? nil : try? JSONEncoder().encode(miles)
    }

    var sortedDocuments: [LoadDocument] {
        (documents ?? []).sorted { $0.createdAt < $1.createdAt }
    }
}
