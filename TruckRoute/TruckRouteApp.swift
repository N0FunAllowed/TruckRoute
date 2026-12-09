import SwiftUI
import SwiftData

@main
struct TruckRouteApp: App {
    /// Built once, by hand, rather than with `.modelContainer(for:)`.
    ///
    /// That modifier traps when the store can't be opened — a schema change
    /// lightweight migration can't handle, a full disk, a file the OS won't
    /// hand back — and a trap on launch is a crash with nothing on screen to
    /// explain it or to report. Holding the failure instead lets the app come
    /// up and say what went wrong.
    private let container: Result<ModelContainer, Error>

    init() {
        container = Result { try ModelContainer(for: Load.self, Place.self) }
    }

    var body: some Scene {
        WindowGroup {
            switch container {
            case .success(let container):
                ContentView()
                    .modelContainer(container)
            case .failure(let error):
                StoreUnavailableView(error: error)
            }
        }
    }
}

/// Shown only when the saved data can't be opened at all. Deliberately offers
/// no "start fresh" button: wiping the week's loads is not a thing to put one
/// tap away from someone who has just been told something is broken.
struct StoreUnavailableView: View {
    let error: Error

    var body: some View {
        ContentUnavailableView {
            Label("Can't open your data", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("TruckRoute couldn't open its saved loads and addresses, so it's stopped rather than risk losing them. Reopening the app is worth a try; if it keeps happening, send this along:\n\n\(error.localizedDescription)")
        }
        .padding()
    }
}

struct ContentView: View {
    enum Tab: Hashable { case loads, route, history, addresses, settings }

    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .loads
    @State private var incoming: IncomingPlace?

    var body: some View {
        TabView(selection: $tab) {
            LoadListView()
                .tabItem { Label("Loads", systemImage: "shippingbox") }
                .tag(Tab.loads)
            RouteView()
                .tabItem { Label("Route", systemImage: "map") }
                .tag(Tab.route)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.history)
            PlaceListView()
                .tabItem { Label("Addresses", systemImage: "book.closed") }
                .tag(Tab.addresses)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gear") }
                .tag(Tab.settings)
        }
        // The share extension opens the app with the place in the link…
        .onOpenURL { url in
            guard let shared = SharedPlace(openURL: url) else { return }
            SharedPlace.clearPending()
            receive(shared)
        }
        // …and also leaves it in the App Group, for when it couldn't open us.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active, let shared = SharedPlace.takePending() {
                receive(shared)
            }
        }
        .sheet(item: $incoming) { item in
            PlaceFormView(place: nil, shared: item.place)
        }
    }

    private func receive(_ shared: SharedPlace) {
        // The link and the App Group can both deliver the same share.
        guard incoming?.place != shared else { return }
        tab = .addresses
        incoming = IncomingPlace(place: shared)
    }
}

/// A shared place waiting to be turned into an address.
struct IncomingPlace: Identifiable {
    let id = UUID()
    let place: SharedPlace
}
