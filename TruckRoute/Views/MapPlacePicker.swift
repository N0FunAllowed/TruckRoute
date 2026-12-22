import SwiftUI
import MapKit

/// A place picked off the map.
struct PickedPlace: Equatable {
    var name: String?
    var address: String
    var coordinate: CLLocationCoordinate2D

    static func == (lhs: PickedPlace, rhs: PickedPlace) -> Bool {
        lhs.name == rhs.name && lhs.address == rhs.address
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
    }
}

/// Find a place the way you would in Maps: search, tap a business, or move the
/// map until the pin sits on the exact spot.
///
/// The pin in the middle is always what gets saved. That matters for trucks: a
/// warehouse's street address often routes to its office, and the pin can go on
/// the gate or the dock entrance instead.
struct MapPlacePicker: View {
    /// Where to open the map, such as the address already on the form or the yard.
    let start: CLLocationCoordinate2D?
    /// What's already known about `start`, so it isn't looked up again.
    var startName: String?
    var startAddress: String?
    /// Something to search for straight away, such as an address typed on
    /// the form that couldn't be found as written.
    var initialQuery: String?
    let onPick: (PickedPlace) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var position: MapCameraPosition = .automatic
    /// Where the point of the pin is on screen. The map centres a region in the
    /// part of the screen not covered by the search bar and the card, so the
    /// camera's own centre is somewhere else, and only this says what's under
    /// the pin.
    @State private var pinPoint: CGPoint?
    @State private var center: CLLocationCoordinate2D?
    @State private var selectedFeature: MapFeature?

    /// A business or search result the map was moved to. Cleared as soon as the
    /// map is moved off it, because then the pin is somewhere else.
    @State private var named: PickedPlace?
    /// The street address under the pin, when it isn't on a named place.
    @State private var pinAddress: String?
    @State private var isLookingUp = false
    @State private var lookupID = 0

    @State private var query = ""
    @State private var isSearching = false
    @State private var completer = AddressCompleter()

    /// How far the map can drift off a named place before it counts as moved.
    private static let stickyMeters: CLLocationDistance = 25

    var body: some View {
        NavigationStack {
            MapReader { proxy in
            Map(position: $position, selection: $selectedFeature)
                .mapStyle(.standard(pointsOfInterest: .including([
                    .gasStation, .parking, .store, .restaurant, .hotel, .publicTransport,
                ])))
                .mapControls {
                    MapCompass()
                    MapScaleView()
                    MapPitchToggle()
                }
                .overlay {
                    GeometryReader { geometry in
                        let frame = geometry.frame(in: .global)
                        centerPin
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                            .onAppear { pinPoint = CGPoint(x: frame.midX, y: frame.midY) }
                            .onChange(of: frame) { _, newFrame in
                                pinPoint = CGPoint(x: newFrame.midX, y: newFrame.midY)
                            }
                    }
                }
                .onMapCameraChange(frequency: .onEnd) { context in
                    let underPin = pinPoint.flatMap { proxy.convert($0, from: .global) }
                    cameraSettled(at: underPin ?? context.region.center)
                    // Search where the map is, as Maps does.
                    completer.bias(toward: context.region)
                }
                .onChange(of: selectedFeature) { _, feature in
                    if let feature { choose(feature) }
                }
                // Over the map rather than in its safe area: the card changes
                // height as the address comes and goes, and resizing the map's
                // safe area moves the camera, which looked the address up
                // again, which changed the card, round and round.
                .overlay(alignment: .bottom) { card }
                .navigationTitle("Find on the map")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .searchable(
                    text: $query,
                    isPresented: $isSearching,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search for a place or address"
                )
                .searchSuggestions {
                    ForEach(completer.suggestions, id: \.self) { suggestion in
                        Button {
                            choose(suggestion)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.title).foregroundStyle(Color.primary)
                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                        }
                    }
                }
                .onChange(of: query) { _, newValue in
                    completer.update(query: newValue)
                }
                .onAppear(perform: openAtStart)
            }
        }
    }

    // MARK: Pieces

    private var centerPin: some View {
        Image(systemName: "mappin")
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(.red)
            .shadow(radius: 2)
            // Lift it so the point of the pin, not its middle, is on the spot.
            .offset(y: -17)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let named {
                if let name = named.name {
                    Text(name).font(.headline)
                    Text(named.address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    // A street address picked from the search has no other name.
                    Text(named.address).font(.headline)
                }
            } else if isLookingUp {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Finding the address…").foregroundStyle(.secondary)
                }
            } else if let pinAddress {
                Text("Dropped pin").font(.headline)
                Text(pinAddress)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if center != nil {
                Text("Dropped pin").font(.headline)
                Text("No street address here. The pin's exact spot is saved.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button {
                if let picked { onPick(picked); dismiss() }
            } label: {
                Text("Use this place").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(picked == nil || isLookingUp)

            Text("Move the map to put the pin on the exact spot, like the gate or dock entrance.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    /// What "Use this place" would save.
    private var picked: PickedPlace? {
        if let named { return named }
        guard let center else { return nil }
        let fallback = String(format: "Pin at %.5f, %.5f", center.latitude, center.longitude)
        return PickedPlace(name: nil, address: pinAddress ?? fallback, coordinate: center)
    }

    // MARK: Moving around

    private func openAtStart() {
        if let initialQuery, !initialQuery.isEmpty, query.isEmpty {
            if let start { completer.bias(toward: start) }
            query = initialQuery
            isSearching = true
        }
        guard let start else { return }
        position = .region(MKCoordinateRegion(
            center: start,
            latitudinalMeters: 600,
            longitudinalMeters: 600
        ))
        if let startAddress, !startAddress.isEmpty {
            named = PickedPlace(name: startName, address: startAddress, coordinate: start)
        }
    }

    private func move(to coordinate: CLLocationCoordinate2D) {
        withAnimation {
            position = .region(MKCoordinateRegion(
                center: coordinate,
                latitudinalMeters: 400,
                longitudinalMeters: 400
            ))
        }
    }

    private func cameraSettled(at newCenter: CLLocationCoordinate2D) {
        // A settle that didn't really move the pin needs no new lookup.
        if let center, distance(center, newCenter) < 3 { return }
        center = newCenter
        if let named, distance(named.coordinate, newCenter) <= Self.stickyMeters {
            return
        }
        named = nil
        selectedFeature = nil
        lookUpAddress(at: newCenter)
    }

    private func lookUpAddress(at coordinate: CLLocationCoordinate2D) {
        lookupID += 1
        let id = lookupID
        isLookingUp = true
        Task {
            let address = try? await GeocodingService.shared.address(for: coordinate)
            // The map may have moved again while this ran.
            guard id == lookupID else { return }
            pinAddress = address
            isLookingUp = false
        }
    }

    // MARK: Choosing

    private func choose(_ feature: MapFeature) {
        let coordinate = feature.coordinate
        named = PickedPlace(
            name: feature.title,
            address: feature.title ?? "",
            coordinate: coordinate
        )
        lookupID += 1
        isLookingUp = false
        move(to: coordinate)
        Task {
            let item = try? await MKMapItemRequest(feature: feature).mapItem
            guard named?.coordinate.latitude == coordinate.latitude,
                  named?.coordinate.longitude == coordinate.longitude else { return }
            if let item, let address = GeocodingService.addressLine(item.placemark) ?? item.placemark.title {
                named?.address = address
            }
        }
    }

    private func choose(_ suggestion: MKLocalSearchCompletion) {
        Task {
            guard let item = await completer.resolve(suggestion) else { return }
            let coordinate = item.placemark.coordinate
            let address = PickedAddress(item: item, suggestion: suggestion).text
            named = PickedPlace(
                name: PickedAddress.placeName(
                    item.name,
                    isPointOfInterest: item.pointOfInterestCategory != nil,
                    address: address
                ),
                address: address,
                coordinate: coordinate
            )
            isSearching = false
            lookupID += 1
            isLookingUp = false
            query = ""
            completer.clear()
            move(to: coordinate)
        }
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
