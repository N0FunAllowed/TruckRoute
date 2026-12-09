import Foundation
import CoreLocation

/// Which app a stop's Directions button hands off to.
///
/// Both give car directions. Neither Apple's MapKit (car, walking, transit and
/// cycling only) nor a Google Maps link knows about low bridges, weight limits
/// or truck-restricted roads, so Settings says so next to the choice.
enum NavigationApp: String, CaseIterable, Identifiable {
    case appleMaps
    case googleMaps

    static let storageKey = "navigationApp"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appleMaps: "Apple Maps"
        case .googleMaps: "Google Maps"
        }
    }

    /// Google's cross-platform directions link. It opens the Google Maps app
    /// when it's installed and the website when it isn't, so there's no
    /// installed-app check to get wrong. Nil for Apple Maps, which is opened
    /// through MapKit instead.
    func directionsURL(to coordinate: CLLocationCoordinate2D) -> URL? {
        switch self {
        case .appleMaps:
            return nil
        case .googleMaps:
            var components = URLComponents(string: "https://www.google.com/maps/dir/")!
            components.queryItems = [
                URLQueryItem(name: "api", value: "1"),
                URLQueryItem(name: "destination", value: "\(coordinate.latitude),\(coordinate.longitude)"),
                URLQueryItem(name: "travelmode", value: "driving"),
            ]
            return components.url
        }
    }
}
