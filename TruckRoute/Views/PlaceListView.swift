import SwiftUI
import SwiftData

struct PlaceListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Place.name) private var places: [Place]
    @Query private var loads: [Load]
    @Query private var savedLoads: [SavedLoad]

    @State private var editing: Place?
    @State private var isAdding = false
    @State private var pendingDeletion: Place?
    @State private var searchText = ""

    private var filteredPlaces: [Place] {
        let query = searchText.trimmed
        guard !query.isEmpty else { return places }
        return places.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.address.localizedCaseInsensitiveContains(query)
                || $0.notes.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if places.isEmpty {
                    ContentUnavailableView {
                        Label("No addresses yet", systemImage: "book.closed")
                    } description: {
                        Text("Add the yards, customers and docks you run to. Loads pick from this list, and you can add to it while entering a load.")
                    } actions: {
                        Button("Add an address") { isAdding = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                        .searchable(text: $searchText, prompt: "Search names, addresses, notes")
                }
            }
            .navigationTitle("Addresses")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add address", systemImage: "plus") { isAdding = true }
                }
            }
            .sheet(isPresented: $isAdding) { PlaceFormView(place: nil) }
            .sheet(item: $editing) { PlaceFormView(place: $0) }
            .confirmationDialog(
                pendingDeletion.map { "Delete \($0.displayName)?" } ?? "",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                presenting: pendingDeletion
            ) { place in
                Button("Delete", role: .destructive) { context.delete(place) }
            } message: { place in
                Text(place.deletionWarning(among: loads, saved: savedLoads))
            }
        }
    }

    private var list: some View {
        List {
            if filteredPlaces.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
            ForEach(filteredPlaces) { place in
                Button {
                    editing = place
                } label: {
                    PlaceRow(place: place)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", role: .destructive) { pendingDeletion = place }
                }
            }
        }
    }
}

private struct PlaceRow: View {
    let place: Place

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(place.displayName).font(.headline)
                if place.isHomeBase {
                    Image(systemName: "house.fill")
                        .font(.caption)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Home base")
                }
            }
            Text(place.address)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
