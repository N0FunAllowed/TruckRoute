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
///
/// With nothing in the address book there's nothing to pick, so it opens
/// straight on the form for the yard's address rather than on an empty list
/// with a button that leads to it.
struct HomeBaseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var places: [Place]
    /// Decided as the sheet opens. Saving the first address fills the book,
    /// and the picker shouldn't swap in under the form as it closes.
    @State private var opensOnForm: Bool?

    var body: some View {
        Group {
            if opensOnForm ?? places.isEmpty {
                PlaceFormView(
                    place: nil,
                    onSave: { place in Place.makeHomeBase(place, among: places) },
                    title: "Home Base",
                    prompt: "Where's your yard? Every route starts here and comes back to it."
                )
            } else {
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
        .onAppear {
            if opensOnForm == nil { opensOnForm = places.isEmpty }
        }
    }
}
