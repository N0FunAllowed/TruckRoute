import Foundation

/// A place someone shared into TruckRoute from Apple Maps, Google Maps or
/// anything else with a Share button.
///
/// Built in both the app and its share extension, which is all they have in
/// common: the extension fills in whatever it was handed, as raw as it came,
/// and the app does the work of turning that into an address. Keeping the
/// extension dumb keeps it small and fast, which matters because iOS gives
/// share extensions little memory and less patience.
struct SharedPlace: Codable, Equatable {
    var name: String?
    var address: String?
    var latitude: Double?
    var longitude: Double?
    /// The first link that came with the share, such as a Google Maps short link.
    var link: URL?
    /// Any plain text that came with it. Google Maps puts the name and address here.
    var text: String?

    var hasCoordinate: Bool { latitude != nil && longitude != nil }

    var isEmpty: Bool {
        name.isBlank && address.isBlank && !hasCoordinate && link == nil && text.isBlank
    }
}

// MARK: - Handing it from the extension to the app

extension SharedPlace {
    static let urlScheme = "truckroute"
    private static let urlHost = "add-place"
    private static let queryName = "place"

    /// `truckroute://add-place?place=<base64 JSON>`, which opens the app on a
    /// new-address form filled in from this share.
    var openURL: URL? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        var components = URLComponents()
        components.scheme = Self.urlScheme
        components.host = Self.urlHost
        components.queryItems = [
            URLQueryItem(name: Self.queryName, value: data.base64EncodedString())
        ]
        return components.url
    }

    /// Reads back what `openURL` wrote. Nil for any other link.
    init?(openURL url: URL) {
        guard
            url.scheme == Self.urlScheme,
            url.host == Self.urlHost,
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == Self.queryName })?.value,
            let data = Data(base64Encoded: value),
            let place = try? JSONDecoder().decode(SharedPlace.self, from: data)
        else { return nil }
        self = place
    }
}

private extension Optional where Wrapped == String {
    var isBlank: Bool {
        (self ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
