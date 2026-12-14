import SwiftUI
import SwiftData

/// Pick an address from the address book, or add one without leaving the form.
struct PlacePicker: View {
    let title: String
    @Binding var selection: Place?
    /// A line above the list saying what the choice is for.
    var prompt: String? = nil
    /// What the empty address book says, when it's worth more than the default.
    var emptyMessage: String? = nil

    @Query(sort: \Place.name) private var places: [Place]
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var searchText = ""
    /// Set when an address was just added from here. Adding one is choosing
    /// it, so the picker closes behind the new-address sheet rather than
    /// leaving the user to find and tap Back.
    @State private var didAddPlace = false

    private var filteredPlaces: [Place] {
        guard !searchText.trimmed.isEmpty else { return places }
        return places.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText)
                || $0.address.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            if let prompt, !places.isEmpty {
                Section {
                    Text(prompt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
            }
            if places.isEmpty {
                ContentUnavailableView {
                    Label("No addresses yet", systemImage: "book.closed")
                } description: {
                    Text(emptyMessage ?? "Addresses you add here are kept for every load after this one.")
                } actions: {
                    Button("Add an address") { isAdding = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if filteredPlaces.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
            ForEach(filteredPlaces) { place in
                Button {
                    selection = place
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(place.displayName)
                                if place.isHomeBase {
                                    Image(systemName: "house.fill")
                                        .font(.caption)
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel("Home base")
                                }
                            }
                            .foregroundStyle(Color.primary)
                            Text(place.address)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        if place.isSame(as: selection) {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(place.isSame(as: selection) ? .isSelected : [])
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search addresses")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New address", systemImage: "plus") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding, onDismiss: {
            if didAddPlace { dismiss() }
        }) {
            PlaceFormView(place: nil) { newPlace in
                selection = newPlace
                didAddPlace = true
            }
        }
    }
}

/// The row a form shows for a chosen place.
struct PlaceRowLabel: View {
    let role: String
    let place: Place?

    var body: some View {
        HStack {
            Text(role)
            Spacer()
            if let place {
                Text(place.displayName)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            } else {
                Text("Choose").foregroundStyle(.tertiary)
            }
        }
    }
}
