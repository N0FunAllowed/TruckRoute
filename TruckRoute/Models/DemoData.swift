#if DEBUG
import Foundation
import SwiftData

/// Sample loads and addresses for screenshots and for trying busy screens.
/// Debug builds only, and only when launched with `-TruckRouteDemoData YES`;
/// it replaces whatever is in the store. Business names are made up.
enum DemoData {
    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: "TruckRouteDemoData")
    }

    @MainActor
    static func seed(_ context: ModelContext, now: Date = .now, calendar: Calendar = .current) {
        try? context.delete(model: Load.self)
        try? context.delete(model: SavedLoad.self)
        try? context.delete(model: Place.self)
        try? context.delete(model: FuelPurchase.self)

        func place(_ name: String, _ address: String, _ lat: Double, _ lon: Double, notes: String = "", home: Bool = false) -> Place {
            let place = Place(name: name, address: address, notes: notes, isHomeBase: home)
            place.latitude = lat
            place.longitude = lon
            context.insert(place)
            return place
        }

        let yard = place("Home Yard", "Joliet, IL 60432, United States", 41.5250, -88.0817, home: true)
        let prairie = place("Prairie Foods DC", "Aurora, IL 60505, United States", 41.7606, -88.3201,
                            notes: "Dock 6–12. Check in at the guard shack.")
        let lakeshore = place("Lakeshore Steel", "Gary, IN 46402, United States", 41.5934, -87.3464)
        let badger = place("Badger Paper Co.", "Kenosha, WI 53140, United States", 42.5847, -87.8212,
                           notes: "Gate code 4417. No drop trailers.")
        let rockRiver = place("Rock River Grain", "Rockford, IL 61101, United States", 42.2711, -89.0940)
        let foxValley = place("Fox Valley Cold Storage", "Elgin, IL 60120, United States", 42.0354, -88.2826,
                              notes: "Reefer must be pre-cooled to 34°F.")
        let hoosier = place("Hoosier Packaging", "Lafayette, IN 47901, United States", 40.4167, -86.8753)

        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today)!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }

        func load(_ reference: String, _ from: Place, _ to: Place, pickup: Date, closes: Date? = nil,
                  deliverBy: Date? = nil, rate: Double, extra: Double? = nil,
                  delivered: Bool = false, paid: Bool = false, miles: Double? = nil, emptyMiles: Double? = nil,
                  states: [String: Double] = [:], homeRun: [String: Double] = [:], invoice: (String, Date)? = nil,
                  paidOn: Date? = nil, number: String = "") {
            let new = Load(LoadDraft(
                reference: reference, pickup: from, dropoff: to, pickupDate: pickup,
                pickupWindowEnd: closes, deliveryDate: deliverBy, rate: rate, extraCost: extra
            ))
            let contacts = [
                "Heartland Brokerage": ("(312) 555-0142", "billing@heartlandbrokerage.example"),
                "Great Lakes Freight": ("(414) 555-0187", "ap@greatlakesfreight.example"),
                "Summit Logistics": ("(630) 555-0113", ""),
            ]
            if let (phone, email) = contacts[reference] {
                new.brokerPhone = phone
                new.brokerEmail = email
            }
            new.loadNumber = number
            new.isDelivered = delivered
            new.deliveredAt = delivered ? (deliverBy ?? pickup.addingTimeInterval(6 * 3600)) : nil
            new.isPaid = paid
            // Miles by state, given in miles like the rest.
            new.stateMiles = states.mapValues { $0 * 1609.344 }
            new.homeRunStateMiles = homeRun.mapValues { $0 * 1609.344 }
            if let (number, sent) = invoice {
                new.invoiceNumber = number
                new.recordInvoiceSent(at: sent, terms: "Net 30")
            }
            if paid { new.paidAt = paidOn }
            if let miles {
                new.routeDistance = (miles + (emptyMiles ?? 0)) * 1609.344
                new.routeLoadedDistance = miles * 1609.344
            }
            context.insert(new)
        }

        // Run yesterday and not marked yet.
        load("Summit Logistics", rockRiver, prairie, pickup: at(-1, 9), deliverBy: at(-1, 15), rate: 390)

        // This week, still to run.
        load("Heartland Brokerage", prairie, badger, pickup: at(0, 7), closes: at(0, 9), deliverBy: at(0, 14), rate: 520,
             number: "HB48213")
        load("Great Lakes Freight", badger, lakeshore, pickup: at(0, 15), deliverBy: at(0, 20), rate: 610, extra: 24,
             number: "GL-7730")
        load("Summit Logistics", lakeshore, hoosier, pickup: at(1, 8), closes: at(1, 10), deliverBy: at(1, 15), rate: 690)
        load("Heartland Brokerage", hoosier, foxValley, pickup: at(1, 16), deliverBy: at(2, 9), rate: 780, extra: 45)
        load("Great Lakes Freight", foxValley, rockRiver, pickup: at(2, 11), deliverBy: at(2, 16), rate: 430)

        // Earlier weeks, for History.
        load("Summit Logistics", rockRiver, prairie, pickup: at(-3, 8), rate: 470, delivered: true, paid: false,
             miles: 72, emptyMiles: 81, states: ["IL": 153], homeRun: ["IL": 25], invoice: ("1006", at(-2, 10)))
        load("Heartland Brokerage", prairie, lakeshore, pickup: at(-4, 9), rate: 410, delivered: true, paid: true,
             miles: 58, emptyMiles: 30, states: ["IL": 70, "IN": 18])
        load("Great Lakes Freight", badger, foxValley, pickup: at(-8, 7), rate: 450, delivered: true, paid: true,
             miles: 61, emptyMiles: 66, states: ["IL": 103, "WI": 24])
        load("Heartland Brokerage", lakeshore, hoosier, pickup: at(-9, 8), rate: 560, delivered: true, paid: true,
             miles: 108, emptyMiles: 52, states: ["IL": 40, "IN": 120])
        load("Summit Logistics", hoosier, yard, pickup: at(-10, 13), rate: 520, delivered: true, paid: false,
             miles: 124, emptyMiles: 0, states: ["IN": 70, "IL": 54])
        load("Heartland Brokerage", prairie, badger, pickup: at(-15, 8), rate: 540, delivered: true, paid: true,
             miles: 71, emptyMiles: 35, states: ["IL": 90, "WI": 16])
        load("Great Lakes Freight", badger, lakeshore, pickup: at(-17, 9), rate: 590, delivered: true, paid: true,
             miles: 92, emptyMiles: 66, states: ["IL": 120, "WI": 24, "IN": 14])
        load("Summit Logistics", lakeshore, hoosier, pickup: at(-22, 7), rate: 650, delivered: true, paid: true,
             miles: 108, emptyMiles: 52, states: ["IL": 40, "IN": 120], invoice: ("1005", at(-21, 9)), paidOn: at(-1, 10))
        load("Heartland Brokerage", hoosier, foxValley, pickup: at(-24, 10), rate: 760, delivered: true, paid: true,
             miles: 180, emptyMiles: 140, states: ["IL": 154, "IN": 166], invoice: ("1004", at(-23, 9)), paidOn: at(-7, 11))
        load("Great Lakes Freight", foxValley, rockRiver, pickup: at(-29, 8), rate: 420, delivered: true, paid: true,
             miles: 45, emptyMiles: 30, states: ["IL": 75], invoice: ("1003", at(-28, 9)), paidOn: at(-2, 15))
        load("Summit Logistics", rockRiver, prairie, pickup: at(-31, 9), rate: 460, delivered: true, paid: true,
             miles: 72, emptyMiles: 81, invoice: ("1002", at(-30, 9)), paidOn: at(-6, 10))
        load("Heartland Brokerage", prairie, badger, pickup: at(-80, 8), rate: 500, delivered: true, paid: false,
             miles: 71, emptyMiles: 35, states: ["IL": 90, "WI": 16], invoice: ("1001", at(-79, 9)))

        func fuel(_ date: Date, gallons: Double, price: Double, _ state: String, _ station: String) {
            let litres = gallons * FuelVolume.litresPerGallon
            context.insert(FuelPurchase(date: date, litres: litres, totalCost: (gallons * price * 100).rounded() / 100,
                                        jurisdiction: state, station: station))
        }
        fuel(at(-3, 6, 40), gallons: 105.234, price: 3.899, "IL", "Crossroads Fuel Plaza #12, Joliet")
        fuel(at(-9, 6, 15), gallons: 70.512, price: 3.759, "IN", "Lakeside Truck Stop, Gary")
        fuel(at(-17, 7, 5), gallons: 61.9, price: 3.949, "IL", "Crossroads Fuel Plaza #12, Joliet")
        fuel(at(-80, 6, 30), gallons: 58.4, price: 3.829, "WI", "Northway Travel Center, Kenosha")

        let saved = SavedLoad()
        saved.capture(LoadDraft(reference: "Heartland Brokerage", pickup: prairie, dropoff: badger,
                                pickupDate: at(0, 7), pickupWindowEnd: at(0, 9), deliveryDate: at(0, 14), rate: 520),
                      calendar: calendar)
        saved.name = "Prairie → Badger weekly"
        context.insert(saved)

        let saved2 = SavedLoad()
        saved2.capture(LoadDraft(reference: "Great Lakes Freight", pickup: foxValley, dropoff: rockRiver,
                                 pickupDate: at(0, 11), deliveryDate: at(0, 16), rate: 430),
                       calendar: calendar)
        context.insert(saved2)

        UserDefaults.standard.set(1.85 / 1609.344, forKey: OperatingCosts.storageKey)
        UserDefaults.standard.set(1007, forKey: BusinessInfo.Key.nextInvoiceNumber)
        try? context.save()
    }
}
#endif
