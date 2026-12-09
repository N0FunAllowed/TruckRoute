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

    /// The App Group both targets belong to. The extension leaves a share here
    /// in case it can't open the app itself; the app picks it up next time it
    /// comes to the front.
    static let appGroup = "group.com.n0funallowed.TruckRoute"
    private static let pendingKey = "pendingSharedPlace"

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

    /// Leaves this share for the app to pick up.
    func savePending(in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.pendingKey)
    }

    /// The share left by the extension, if there is one, removed as it's read
    /// so the same place isn't offered twice.
    static func takePending(
        from defaults: UserDefaults? = UserDefaults(suiteName: appGroup)
    ) -> SharedPlace? {
        guard let defaults, let data = defaults.data(forKey: pendingKey) else { return nil }
        defaults.removeObject(forKey: pendingKey)
        return try? JSONDecoder().decode(SharedPlace.self, from: data)
    }

    /// Forgets a pending share. Used when the app opened straight from the
    /// link, so the same share isn't offered again later.
    static func clearPending(in defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) {
        defaults?.removeObject(forKey: pendingKey)
    }
}

private extension Optional where Wrapped == String {
    var isBlank: Bool {
        (self ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
