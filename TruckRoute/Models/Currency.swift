import Foundation

/// Which currency amounts are shown in.
///
/// Chosen in Settings rather than taken from the phone's region: what a load
/// pays is in whatever currency the broker pays in, and a driver whose phone
/// is set to another region (or who just travelled) shouldn't see their
/// dollar rates relabelled as euros. Until something is picked it follows the
/// region, which is right for most people on first launch.
///
/// Only the symbol and placement change. Amounts are never converted: $1,200
/// switched to CAD reads CA$1,200, because the number is what was typed.
enum Currency {
    static let storageKey = "currencyCode"

    /// The region's currency, used until one is chosen.
    static var regionDefault: String {
        Locale.current.currency?.identifier ?? "USD"
    }

    /// The currency to show amounts in right now.
    static var current: String { current(in: .standard) }

    /// Takes the defaults to read so tests never touch the app's own settings:
    /// they run inside the app, and on a phone with real data that would
    /// overwrite the owner's choice.
    static func current(in defaults: UserDefaults) -> String {
        let stored = defaults.string(forKey: storageKey) ?? ""
        return stored.isEmpty ? regionDefault : stored
    }

    /// The North American and other common trucking currencies, plus the
    /// region's own if it isn't one of them, so the list stays short.
    static var choices: [String] {
        var codes = ["USD", "CAD", "MXN", "EUR", "GBP", "AUD", "NZD"]
        if !codes.contains(regionDefault) {
            codes.append(regionDefault)
        }
        return codes
    }

    /// "$", "CA$", "€": what goes in front of a money field.
    static func symbol(for code: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    /// "US Dollar ($)" and the like, for the Settings picker.
    static func label(for code: String, locale: Locale = .current) -> String {
        let name = locale.localizedString(forCurrencyCode: code) ?? code
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        let symbol = formatter.currencySymbol ?? ""
        return symbol.isEmpty ? name : "\(name) (\(symbol))"
    }
}
