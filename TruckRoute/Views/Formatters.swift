import Foundation

enum Format {
    /// The chosen unit rather than the locale's road units, so a distance
    /// never disagrees with the "/mi" or "/km" on the rate beside it.
    static func distance(_ meters: Double, in unit: DistanceUnit) -> String {
        let converted = Measurement(value: meters, unit: UnitLength.meters)
            .converted(to: unit.unitLength)
        return converted.formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
        )
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated)
        )
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month().day())
    }

    /// A day as a list heading: "Today · Saturday, Dec 12" for yesterday,
    /// today and tomorrow, so the loads that matter right now stand out from the week.
    static func dayHeading(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let full = date.formatted(.dateTime.weekday(.wide).month().day())
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Today · \(full)")
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Tomorrow · \(full)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday · \(full)")
        }
        return full
    }

    /// A scheduled time, with the weekday added whenever it doesn't fall on
    /// the operating day the stop is listed under. A drop-off that doesn't
    /// open until the next afternoon, or work that runs past midnight, would
    /// otherwise read as that time on the wrong day.
    static func time(_ date: Date, listedUnder day: Date?, calendar: Calendar = .current) -> String {
        if let day, calendar.isDate(date, inSameDayAs: day) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    static func money(
        _ amount: Double,
        currency: String = Currency.current,
        locale: Locale = .current
    ) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(0)).locale(locale))
    }

    /// To the cent, for an invoice.
    static func exactMoney(
        _ amount: Double,
        currency: String = Currency.current,
        locale: Locale = .current
    ) -> String {
        amount.formatted(.currency(code: currency).precision(.fractionLength(2)).locale(locale))
    }

    static func rate(
        _ amount: Double,
        per unit: DistanceUnit,
        currency: String = Currency.current,
        locale: Locale = .current
    ) -> String {
        let money = amount.formatted(.currency(code: currency).precision(.fractionLength(2)).locale(locale))
        return "\(money)/\(unit.abbreviation)"
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}
