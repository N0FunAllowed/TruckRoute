import Foundation
import CoreLocation
import MapKit
import Observation

/// Live address suggestions from Apple Maps while typing, so an address can be
/// confirmed as a real place before it's saved.
@MainActor
@Observable
final class AddressCompleter: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var suggestions: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String) {
        let trimmed = query.trimmed
        // Below a few characters the suggestions are noise.
        guard trimmed.count >= 3 else {
            suggestions = []
            return
        }
        completer.queryFragment = trimmed
    }

    func clear() {
        suggestions = []
    }

    /// How wide an area suggestions lean toward around a single point, such
    /// as the yard: about 400 miles top to bottom, a regional driver's patch.
    nonisolated static let regionalSpan: CLLocationDegrees = 6
    /// The narrowest area they lean toward. A map zoomed in on a few streets
    /// would otherwise narrow it to them, and the next address a driver
    /// looks for is rarely that close.
    nonisolated static let minimumSpan: CLLocationDegrees = 2

    /// Leans suggestions toward an area, so "Walmart Elwood" finds the one
    /// near the driver rather than one near wherever Apple guesses the phone
    /// is. A lean, not a fence: a full address anywhere still comes up.
    func bias(toward center: CLLocationCoordinate2D, span: CLLocationDegrees = AddressCompleter.regionalSpan) {
        completer.region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
        )
    }

    /// The same, toward the part of the map on screen.
    func bias(toward region: MKCoordinateRegion) {
        completer.region = MKCoordinateRegion(
            center: region.center,
            span: MKCoordinateSpan(
                latitudeDelta: max(region.span.latitudeDelta, Self.minimumSpan),
                longitudeDelta: max(region.span.longitudeDelta, Self.minimumSpan)
            )
        )
    }

    /// Turns a suggestion into a real map item with a coordinate.
    func resolve(_ suggestion: MKLocalSearchCompletion) async -> MKMapItem? {
        let search = MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion))
        return try? await search.start().mapItems.first
    }

    // MKLocalSearchCompleter calls its delegate on the main thread.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            suggestions = completer.results
        }
    }

    nonisolated func completer(
        _ completer: MKLocalSearchCompleter,
        didFailWithError error: Error
    ) {
        MainActor.assumeIsolated {
            suggestions = []
        }
    }
}

/// The address saved for a place picked from a suggestion.
struct PickedAddress: Equatable {
    /// "2100 Swift Rd, Oak Brook, IL 60523": one line, without the country,
    /// which only made every stop's address wrap.
    var text: String
    /// Apple Maps found the street but not the number picked on it, so the
    /// pin is somewhere along the street rather than at the door.
    var isStreetOnly: Bool

    /// Builds it from the found place's address parts, falling back on the
    /// suggestion as it was listed.
    ///
    /// Apple Maps sometimes resolves "2100 Swift Rd" to just "Swift Rd". The
    /// number the driver picked is kept rather than lost, and the result is
    /// flagged so the pin gets checked.
    static func make(
        number: String?,
        street: String?,
        city: String?,
        state: String?,
        postalCode: String?,
        country: String?,
        isPointOfInterest: Bool,
        suggestionTitle: String,
        suggestionSubtitle: String
    ) -> PickedAddress {
        let region = [state, postalCode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let cityLine = [city ?? "", region].filter { !$0.isEmpty }

        if !isPointOfInterest, startsWithHouseNumber(suggestionTitle), number?.isEmpty ?? true {
            return PickedAddress(
                text: ([suggestionTitle] + cityLine).joined(separator: ", "),
                isStreetOnly: true
            )
        }

        let streetLine = [number, street].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let parts = ([streetLine] + cityLine).filter { !$0.isEmpty }
        // A town alone isn't an address; the suggestion says more.
        if !streetLine.isEmpty {
            return PickedAddress(text: parts.joined(separator: ", "), isStreetOnly: false)
        }

        var subtitle = suggestionSubtitle
        if let country, !country.isEmpty {
            if subtitle == country {
                subtitle = ""
            } else if subtitle.hasSuffix(", \(country)") {
                subtitle.removeLast(country.count + 2)
            }
        }
        let listed = [suggestionTitle, subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
        return PickedAddress(text: listed.isEmpty ? parts.joined(separator: ", ") : listed, isStreetOnly: false)
    }

    /// The name worth filling in for a picked place: a business's, not an
    /// address's own first line repeated.
    static func placeName(_ name: String?, isPointOfInterest: Bool, address: String) -> String? {
        guard let name, !name.trimmed.isEmpty else { return nil }
        if isPointOfInterest { return name }
        if startsWithHouseNumber(name) || address.localizedCaseInsensitiveContains(name) { return nil }
        return name
    }

    /// "2100 Swift Rd" or "12B Main St", but not "7-Eleven".
    static func startsWithHouseNumber(_ text: String) -> Bool {
        let words = text.split(separator: " ", maxSplits: 1)
        guard words.count == 2, let first = words.first?.first, first.isNumber else { return false }
        return words[0].allSatisfy { $0.isNumber || $0.isLetter || $0 == "-" }
            && words[0].filter(\.isLetter).count <= 1
    }
}

extension PickedAddress {
    init(item: MKMapItem, suggestion: MKLocalSearchCompletion) {
        let placemark = item.placemark
        self = .make(
            number: placemark.subThoroughfare,
            street: placemark.thoroughfare,
            city: placemark.locality,
            state: placemark.administrativeArea,
            postalCode: placemark.postalCode,
            country: placemark.country,
            isPointOfInterest: item.pointOfInterestCategory != nil,
            suggestionTitle: suggestion.title,
            suggestionSubtitle: suggestion.subtitle
        )
    }
}
