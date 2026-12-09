import Foundation
import CoreLocation

/// What can be read out of an Apple Maps or Google Maps link, or the text that
/// comes with a share, without asking any server.
///
/// Kept apart from the network so every shape of link is covered by tests.
enum MapsLink {
    struct Details: Equatable {
        var name: String?
        var address: String?
        var coordinate: CLLocationCoordinate2D?

        static func == (lhs: Details, rhs: Details) -> Bool {
            lhs.name == rhs.name
                && lhs.address == rhs.address
                && lhs.coordinate?.latitude == rhs.coordinate?.latitude
                && lhs.coordinate?.longitude == rhs.coordinate?.longitude
        }
    }

    /// Short links that only say where the place is once they're followed:
    /// `maps.app.goo.gl/…`, `goo.gl/maps/…` and Apple's `maps.apple/p/…`.
    static func isShortLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "maps.app.goo.gl" { return true }
        if host == "goo.gl", url.path.hasPrefix("/maps") { return true }
        if host == "maps.apple" { return true }
        return false
    }

    /// Everything a Maps link says about the place in it.
    static func details(in url: URL) -> Details {
        guard let host = url.host?.lowercased() else { return Details() }
        let query = queryItems(url)

        // Google's cookie-consent page wraps the real link in `continue`.
        if host.hasPrefix("consent."), let inner = query["continue"].flatMap(URL.init(string:)) {
            return details(in: inner)
        }

        if host.contains("apple") {
            return Details(
                name: (query["name"] ?? query["q"]).flatMap(cleaned),
                address: query["address"].flatMap(cleaned),
                coordinate: (query["coordinate"] ?? query["ll"] ?? query["sll"])
                    .flatMap(coordinate(in:))
            )
        }

        if host.contains("google") || host.contains("goo.gl") {
            return googleDetails(url, query: query)
        }

        return Details()
    }

    private static func googleDetails(_ url: URL, query: [String: String]) -> Details {
        var result = Details()

        // `!3d<lat>!4d<lng>` in the data part is the place itself; `@lat,lng`
        // is only where the map was centred, so it comes second.
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        if let match = text.firstMatch(of: #/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/#),
           let found = validCoordinate(Double(match.1), Double(match.2)) {
            result.coordinate = found
        }

        // /maps/place/<name or address>/@lat,lng,17z/…
        let parts = url.pathComponents
        if let index = parts.firstIndex(of: "place") ?? parts.firstIndex(of: "search"),
           index + 1 < parts.count {
            let label = parts[index + 1].replacingOccurrences(of: "+", with: " ")
            if !label.hasPrefix("@") {
                if let found = coordinate(in: label) {
                    result.coordinate = result.coordinate ?? found
                } else {
                    result.name = cleaned(label)
                }
            }
        }
        if result.coordinate == nil,
           let at = parts.first(where: { $0.hasPrefix("@") }) {
            result.coordinate = coordinate(in: String(at.dropFirst()))
        }

        // ?q=, ?query=, ?destination= hold either "lat,lng" or a place to search.
        for key in ["q", "query", "destination", "daddr", "ll", "center"] {
            guard let value = query[key]?.replacingOccurrences(of: "+", with: " ") else { continue }
            if let found = coordinate(in: value) {
                result.coordinate = result.coordinate ?? found
            } else if result.name == nil {
                result.name = cleaned(value)
            }
        }
        return result
    }

    /// The name and address in the text a share came with. Google Maps sends
    /// the place's name on the first line and its address on the next; links
    /// are left out.
    static func details(inText text: String) -> Details {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("://") }

        switch lines.count {
        case 0:
            return Details()
        case 1:
            if let found = coordinate(in: lines[0]) {
                return Details(coordinate: found)
            }
            // A street address has a number in it and usually a comma; a
            // business name usually has neither.
            let line = lines[0]
            let looksLikeAddress = line.contains(",") && line.contains(where: \.isNumber)
            return looksLikeAddress ? Details(address: line) : Details(name: line)
        default:
            return Details(
                name: lines[0],
                address: lines.dropFirst().joined(separator: ", ")
            )
        }
    }

    /// The first `http(s)` link in some text.
    static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range)
            .compactMap(\.url)
            .first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    /// "37.33,-122.03" (spaces allowed), or nil if it isn't a real coordinate.
    static func coordinate(in text: String) -> CLLocationCoordinate2D? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return nil }
        return validCoordinate(Double(parts[0]), Double(parts[1]))
    }

    private static func validCoordinate(_ lat: Double?, _ lng: Double?) -> CLLocationCoordinate2D? {
        guard let lat, let lng, (-90...90).contains(lat), (-180...180).contains(lng),
              !(lat == 0 && lng == 0) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private static func queryItems(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var result: [String: String] = [:]
        for item in items {
            if let value = item.value, result[item.name] == nil {
                result[item.name] = value
            }
        }
        return result
    }

    private static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Turning a share into an address

/// Works out a place from a share: what the share already says, then what its
/// link says, following a short link if it has to.
struct SharedPlaceResolver {
    /// Follows a link through its redirects and returns every URL it passed
    /// through, first to last. Swappable so tests don't touch the network.
    var followRedirects: (URL) async -> [URL] = SharedPlaceResolver.liveFollowRedirects

    func resolve(_ shared: SharedPlace) async -> MapsLink.Details {
        var result = MapsLink.Details(
            name: shared.name,
            address: shared.address,
            coordinate: shared.latitude.flatMap { lat in
                shared.longitude.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) }
            }
        )

        if let text = shared.text {
            fill(&result, from: MapsLink.details(inText: text))
        }

        let link = shared.link ?? shared.text.flatMap(MapsLink.firstLink(in:))
        if let link, result.coordinate == nil || result.name == nil {
            var urls = [link]
            if MapsLink.isShortLink(link) {
                urls += await followRedirects(link)
            }
            for url in urls {
                fill(&result, from: MapsLink.details(in: url))
            }
        }
        return result
    }

    /// Fills in only what's still missing, so what came first wins.
    private func fill(_ result: inout MapsLink.Details, from other: MapsLink.Details) {
        if result.name?.isEmpty ?? true { result.name = other.name }
        if result.address?.isEmpty ?? true { result.address = other.address }
        if result.coordinate == nil { result.coordinate = other.coordinate }
    }

    static func liveFollowRedirects(_ url: URL) async -> [URL] {
        let recorder = RedirectRecorder()
        let session = URLSession(configuration: .ephemeral, delegate: recorder, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "GET"
        let response = try? await session.data(for: request).1
        var urls = recorder.urls
        if let final = response?.url, urls.last != final {
            urls.append(final)
        }
        return urls
    }
}

/// Notes each URL a request is redirected to. Google sends some phones
/// through a cookie-consent page; the address is in a redirect before it.
private final class RedirectRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URL] = []

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        if let url = request.url {
            lock.lock()
            recorded.append(url)
            lock.unlock()
        }
        return request
    }
}
