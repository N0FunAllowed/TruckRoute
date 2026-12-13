import SwiftUI
import SwiftData

/// Choose the yard every route starts and ends at: any address already in the
/// book, or a new one added on the spot. Pushed from Settings.
struct HomeBasePicker: View {
    @Query private var places: [Place]

    var body: some View {
        PlacePicker(
            title: "Home Base",
            selection: Binding(
                get: { places.first(where: \.isHomeBase) },
                set: { place in
                    guard let place else { return }
                    Place.makeHomeBase(place, among: places)
                }
            ),
            prompt: "Every route starts and ends here. Pick your yard, or add it with the + button.",
            emptyMessage: "Add your yard's address. Every route starts from it and comes back to it."
        )
    }
}

/// The same picker in a sheet of its own, for the screens that need a home
/// base before they can do anything and shouldn't send someone off to find
/// Settings first.
struct HomeBaseSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HomeBasePicker()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}
