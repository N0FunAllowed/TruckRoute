import SwiftUI
import SwiftData
import MapKit

struct PlaceFormView: View {
    /// Nil when adding a new place.
    let place: Place?
    /// Called with the saved place, so a load form can select what it just added.
    var onSave: ((Place) -> Void)?
    /// A place shared in from Apple Maps or Google Maps, to fill a new address in from.
    var shared: SharedPlace?
    /// In place of "New Address", when the form is for something particular.
    var title: String?
    /// A line at the top saying what the address is for.
    var prompt: String?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// Only so deleting from here can warn about what's using this address,
    /// exactly as deleting from the list does.
    @Query private var loads: [Load]
    @Query private var savedLoads: [SavedLoad]
    /// For opening the map at the yard when there's nothing else to go on.
    @Query(filter: #Predicate<Place> { $0.isHomeBase }) private var homeBases: [Place]

    @State private var isConfirmingDelete = false

    @State private var name = ""
    @State private var address = ""
    @State private var notes = ""

    @State private var completer = AddressCompleter()
    @State private var confirmed: CLLocationCoordinate2D?
    @State private var isLookingUp = false
    @State private var lookupError: String?
    /// Set while filling the address in from a suggestion, so the onChange
    /// below doesn't throw away the coordinate that came with it.
    @State private var isApplyingSuggestion = false
    @State private var isShowingMap = false
    @State private var isReadingShare = false
    /// The name as it was filled in from a picked place. Picking another
    /// replaces it; one the user typed stays.
    @State private var autoFilledName: String?
    /// Apple Maps found the picked address's street but not its number, so
    /// the pin may be some way along the street.
    @State private var isStreetOnly = false

    /// The most suggestions shown at once. More just push "Find on the map"
    /// out of reach; a few more letters narrow them faster.
    private static let suggestionLimit = 6

    private var canSave: Bool { !address.trimmed.isEmpty }

    /// The form as it opened, to tell whether Cancel would lose anything.
    @State private var original: [String]?

    /// A pin moved on the map can change the spot without changing the
    /// address text, so the coordinate counts too.
    private var snapshot: [String] {
        [name, address, notes, confirmed.map { "\($0.latitude),\($0.longitude)" } ?? ""]
    }

    private var hasChanges: Bool {
        original.map { $0 != snapshot } ?? false
    }

    var body: some View {
        NavigationStack {
            Form {
                if let prompt {
                    Section {
                        Text(prompt)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                }

                Section {
                    if isReadingShare {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Reading the shared place…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    TextField("Name", text: $name)
                    TextField("Address", text: $address, axis: .vertical)
                        .lineLimit(2...)
                        .onChange(of: address) { _, newValue in
                            if isApplyingSuggestion {
                                isApplyingSuggestion = false
                                return
                            }
                            confirmed = nil
                            isStreetOnly = false
                            lookupError = nil
                            completer.update(query: newValue)
                        }
                    // Right under the field, not in a section of their own
                    // after the footer, where the keyboard covered them.
                    ForEach(completer.suggestions.prefix(Self.suggestionLimit), id: \.self) { suggestion in
                        Button {
                            select(suggestion)
                        } label: {
                            // Colors rather than the .primary style, which in a
                            // button is the tint, and made every one look like
                            // a link.
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.title)
                                        .foregroundStyle(Color.primary)
                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(Color.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: "mappin.circle")
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        .accessibilityHint("Fills in this address")
                    }
                    Button {
                        isShowingMap = true
                    } label: {
                        Label("Find on the map", systemImage: "map")
                    }
                } footer: {
                    Text("Type and pick a suggestion, or find it on the map. You can also share a place to TruckRoute from Apple Maps or Google Maps.")
                }
                .textInputAutocapitalization(.words)

                confirmationSection

                Section("Notes") {
                    TextField("Gate code, dock hours, contact", text: $notes, axis: .vertical)
                        .lineLimit(3...)
                }

                if place != nil {
                    Section {
                        Button("Delete address", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(title ?? (place == nil ? "New Address" : "Edit Address"))
            .keyboardDoneButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .cancelButton(hasChanges: hasChanges)
            .onAppear {
                loadExisting()
                // Suggestions lean toward this address's own area, or the
                // yard's: most of a driver's addresses are near one or the other.
                if let center = confirmed ?? homeBases.first?.coordinate {
                    completer.bias(toward: center)
                }
            }
            .task { await fillFromShare() }
            .sheet(isPresented: $isShowingMap) {
                MapPlacePicker(
                    start: confirmed ?? homeBases.first?.coordinate,
                    startName: confirmed == nil ? nil : name,
                    startAddress: confirmed == nil ? nil : address,
                    // What was typed but not found is the obvious first search.
                    initialQuery: confirmed == nil ? address.trimmed : nil,
                    onPick: usePicked
                )
            }
            // Deleting from the list asks first and says what's using the
            // address; deleting from here used to do neither.
            .confirmationDialog(
                place.map { "Delete \($0.displayName)?" } ?? "",
                isPresented: $isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let place {
                        context.delete(place)
                    }
                    dismiss()
                }
            } message: {
                if let place {
                    Text(place.deletionWarning(among: loads, saved: savedLoads))
                }
            }
        }
    }

    @ViewBuilder
    private var confirmationSection: some View {
        if let confirmed {
            Section {
                MapPreview(coordinate: confirmed, title: name.isEmpty ? address : name)
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets())
                if isStreetOnly {
                    Label("Apple Maps found the street but not the number, so the pin may be off. Check it with Find on the map.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                } else {
                    Label("Found on the map", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.subheadline)
                }
            }
        } else if !address.trimmed.isEmpty || lookupError != nil {
            Section {
                Button {
                    lookUpTypedAddress()
                } label: {
                    if isLookingUp {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Checking…")
                        }
                    } else {
                        Label("Check this address", systemImage: "mappin.and.ellipse")
                    }
                }
                .disabled(isLookingUp || address.trimmed.isEmpty)

                if let lookupError {
                    Label(lookupError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                }
            } footer: {
                Text("You can save without checking — the address gets looked up when you plan a route.")
            }
        }
    }

    private func loadExisting() {
        defer { if original == nil { original = snapshot } }
        guard let place else { return }
        name = place.name
        // Setting address fires onChange, which would otherwise treat this
        // like a fresh edit and wipe the coordinate right back out below.
        isApplyingSuggestion = true
        address = place.address
        notes = place.notes
        confirmed = place.coordinate
    }

    private func usePicked(_ picked: PickedPlace) {
        // A dropped pin has no name; moving the pin onto a place's dock
        // shouldn't lose the place's name.
        if let pickedName = picked.name {
            fillName(pickedName)
        }
        isApplyingSuggestion = address != picked.address
        address = picked.address
        confirmed = picked.coordinate
        isStreetOnly = false
        lookupError = nil
        completer.clear()
    }

    /// Fills the name in from a picked place, unless one was typed. A name
    /// filled in by an earlier pick is replaced, so picking Costco and then a
    /// street address doesn't leave the street called Costco.
    private func fillName(_ candidate: String?) {
        guard name.trimmed.isEmpty || name == autoFilledName else { return }
        name = candidate ?? ""
        autoFilledName = candidate
    }

    /// Fills a new address in from a place shared from Apple Maps or Google
    /// Maps, then checks it on the map the same way a typed one would be.
    private func fillFromShare() async {
        guard let shared, place == nil else { return }
        isReadingShare = true
        defer { isReadingShare = false }

        let found = await SharedPlaceResolver().resolve(shared)
        if let foundName = found.name, name.trimmed.isEmpty {
            name = foundName
        }
        var foundAddress = found.address
        if foundAddress == nil, let coordinate = found.coordinate {
            foundAddress = try? await GeocodingService.shared.address(for: coordinate)
        }
        if let coordinate = found.coordinate {
            let text = foundAddress
                ?? String(format: "Pin at %.5f, %.5f", coordinate.latitude, coordinate.longitude)
            usePicked(PickedPlace(name: nil, address: text, coordinate: coordinate))
        } else if let foundAddress {
            isApplyingSuggestion = address != foundAddress
            address = foundAddress
            lookUpTypedAddress()
        } else if let foundName = found.name {
            // Only a name, like "Costco Joliet": let the suggestions find it.
            address = foundName
        } else {
            lookupError = "Couldn't find a place in what was shared. Try finding it on the map."
        }
    }

    private func select(_ suggestion: MKLocalSearchCompletion) {
        Task {
            guard let item = await completer.resolve(suggestion) else {
                lookupError = "Couldn't look that one up. Try another, or use Find on the map."
                return
            }
            let picked = PickedAddress(item: item, suggestion: suggestion)
            fillName(PickedAddress.placeName(
                item.name,
                isPointOfInterest: item.pointOfInterestCategory != nil,
                address: picked.text
            ))
            isApplyingSuggestion = address != picked.text
            address = picked.text
            confirmed = item.placemark.coordinate
            isStreetOnly = picked.isStreetOnly
            lookupError = nil
            completer.clear()
        }
    }

    private func lookUpTypedAddress() {
        isLookingUp = true
        lookupError = nil
        let lookedUp = address
        Task {
            defer { isLookingUp = false }
            do {
                let coordinate = try await GeocodingService.shared.coordinate(for: lookedUp.trimmed)
                // The field stays editable while this runs. If the address
                // changed meanwhile, this coordinate is for the old text, and
                // saving it against the new one would route to the wrong place.
                guard address == lookedUp else { return }
                confirmed = coordinate
                isStreetOnly = false
                completer.clear()
            } catch GeocodingError.notFound(_) {
                guard address == lookedUp else { return }
                lookupError = "Apple Maps couldn't find this address. Check the spelling and add the city and state, or use Find on the map."
            } catch {
                guard address == lookedUp else { return }
                lookupError = error.localizedDescription
            }
        }
    }

    private func save() {
        let target = place ?? {
            let new = Place()
            context.insert(new)
            return new
        }()

        target.name = name.trimmed
        target.address = address.trimmed
        target.notes = notes
        // Keep a coordinate we already confirmed; otherwise drop a stale one so
        // the planner looks the new address up.
        target.coordinate = confirmed

        onSave?(target)
        dismiss()
    }
}

private struct MapPreview: View {
    let coordinate: CLLocationCoordinate2D
    let title: String

    var body: some View {
        Map(
            initialPosition: .region(
                MKCoordinateRegion(
                    center: coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                )
            ),
            interactionModes: []
        ) {
            Marker(title, coordinate: coordinate)
        }
        .id("\(coordinate.latitude),\(coordinate.longitude)")
    }
}
