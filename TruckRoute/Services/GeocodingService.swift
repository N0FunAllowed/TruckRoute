import Foundation
import CoreLocation
import MapKit

enum GeocodingError: LocalizedError, Equatable {
    case notFound(String)
    case offline
    case busy

    var errorDescription: String? {
        switch self {
        case .notFound(let address): "Couldn't find \"\(address)\" on the map."
        case .offline: "Couldn't reach Apple Maps to look up the address. Check your connection, or wait a minute and try again."
        case .busy: "Apple Maps is busy. Wait a minute and try again."
        }
    }

    /// `.network` also covers Apple throttling a burst of lookups, so
    /// `.offline` is worded for either.
    ///
    /// The geocoder's own errors read like "The operation couldn't be
    /// completed. (kCLErrorDomain error 2.)", which tells a driver nothing.
    static func from(_ error: Error, address: String) -> Error {
        guard let error = error as? CLError else { return error }
        switch error.code {
        case .network: return GeocodingError.offline
        case .geocodeFoundNoResult, .geocodeFoundPartialResult: return GeocodingError.notFound(address)
        case .geocodeCanceled: return GeocodingError.busy
        default: return error
        }
    }
}

/// Serializes CLGeocoder lookups. Apple throttles the geocoder hard and starts
/// returning errors if requests overlap or come in faster than about one per
/// second, so every lookup goes through this actor one at a time.
actor GeocodingService {
    static let shared = GeocodingService()

    private let geocoder = CLGeocoder()
    private var cache: [String: CLLocationCoordinate2D] = [:]
    private var lastRequest: Date?

    func coordinate(for address: String) async throws -> CLLocationCoordinate2D {
        let key = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let cached = cache[key] { return cached }

        try await waitForTurn()

        let placemarks: [CLPlacemark]
        do {
            placemarks = try await geocoder.geocodeAddressString(address)
        } catch {
            throw GeocodingError.from(error, address: address)
        }
        guard let coordinate = placemarks.first?.location?.coordinate else {
            throw GeocodingError.notFound(address)
        }
        cache[key] = coordinate
        return coordinate
    }

    /// A street address for a spot on the map, such as a dropped pin. Nil when
    /// there's nothing there with an address, like the middle of a field.
    func address(for coordinate: CLLocationCoordinate2D) async throws -> String? {
        try await waitForTurn()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        // CLGeocoder is on its way out from iOS 26, and in testing its reverse
        // lookups never came back there. MapKit's replacement does.
        // Only compiled with the iOS 26 SDK (Swift 6.2+); CI's older Xcode
        // doesn't have it and falls back to CLGeocoder below.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            let item = try await request.mapItems.first
            return item?.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true)
        }
        #endif
        let placemarks = try await geocoder.reverseGeocodeLocation(location)
        return placemarks.first.flatMap(Self.addressLine)
    }

    private var jurisdictions: [String: String?] = [:]

    /// The state or province at a point, for miles by state: "IL", "ON", or a
    /// country code outside the US and Canada. Nil when the point has no
    /// address at all, like the middle of a lake. Answers are kept for the
    /// session to about a hundred metres, so a lane driven again asks
    /// nothing new.
    func jurisdiction(at coordinate: CLLocationCoordinate2D) async throws -> String? {
        let key = String(format: "%.3f,%.3f", coordinate.latitude, coordinate.longitude)
        if let known = jurisdictions[key] { return known }
        try await waitForTurn()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let code: String?
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            let item = try await request.mapItems.first
            code = item.flatMap(Self.jurisdiction(of:))
        } else {
            code = try await geocoder.reverseGeocodeLocation(location).first.flatMap(Self.jurisdiction(of:))
        }
        #else
        code = try await geocoder.reverseGeocodeLocation(location).first.flatMap(Self.jurisdiction(of:))
        #endif
        jurisdictions[key] = code
        return code
    }

    private static func jurisdiction(of placemark: CLPlacemark) -> String? {
        Jurisdiction.code(administrativeArea: placemark.administrativeArea, countryCode: placemark.isoCountryCode)
    }

    #if compiler(>=6.2)
    /// MapKit's iOS 26 results don't name the state anywhere but the
    /// placemark they still carry, deprecated or not.
    @available(iOS, deprecated: 26.0)
    private static func jurisdiction(of item: MKMapItem) -> String? {
        jurisdiction(of: item.placemark)
    }
    #endif

    /// "1200 Industrial Pkwy, Joliet, IL 60431", from whatever parts are known.
    static func addressLine(_ placemark: CLPlacemark) -> String? {
        let street = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0 }
            .joined(separator: " ")
        let region = [placemark.administrativeArea, placemark.postalCode]
            .compactMap { $0 }
            .joined(separator: " ")
        let parts = [street, placemark.locality ?? "", region].filter { !$0.isEmpty }
        // A town alone isn't an address worth saving; the pin is better.
        guard !street.isEmpty || parts.count > 1 else { return nil }
        return parts.joined(separator: ", ")
    }

    /// Spaces requests at least a second apart, however they're mixed.
    private func waitForTurn() async throws {
        if let lastRequest {
            let elapsed = Date.now.timeIntervalSince(lastRequest)
            if elapsed < 1 {
                try await Task.sleep(for: .seconds(1 - elapsed))
            }
        }
        lastRequest = .now
    }
}
