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
        container = Result { try Self.makeContainer(iCloud: SyncSettings.isICloudEnabled) }
        // The Lock Screen's Arrived / Loaded / Delivered button runs here,
        // in the app's process, even when the app hasn't been opened.
        if case .success(let container) = container { TripStepRunner.install(container) }
        // Reading measured drives from disk can be a few megabytes of JSON.
        // Doing it now, off the main thread, means the first plan doesn't
        // freeze the screen while it decodes.
        Task.detached(priority: .utility) { _ = LegStore.shared.load() }
    }

    /// The store, synced through the owner's private iCloud database when
    /// sync is on. If iCloud can't be set up — an older store it won't
    /// mirror, say — the same file opens without it rather than not at all:
    /// the loads are on the phone either way.
    static func makeContainer(iCloud: Bool) throws -> ModelContainer {
        let schema = Schema([Load.self, Place.self, SavedLoad.self, LoadDocument.self, FuelPurchase.self])
        if iCloud {
            if let synced = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)) {
                return synced
            }
        }
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none))
    }

    var body: some Scene {
        WindowGroup {
            switch container {
            case .success(let container):
                ContentView()
                    .modelContainer(container)
                #if DEBUG
                    .task {
                        if DemoData.isRequested { DemoData.seed(container.mainContext) }
                    }
                #endif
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
    @State private var navigation = AppNavigation.shared
    @State private var planner = RoutePlanner()
    @State private var incoming: IncomingPlace?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $navigation.tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "steeringwheel") }
                .tag(AppNavigation.Tab.today)
            LoadListView()
                .tabItem { Label("Loads", systemImage: "shippingbox") }
                .tag(AppNavigation.Tab.loads)
            RouteView()
                .tabItem { Label("Route", systemImage: "map") }
                .tag(AppNavigation.Tab.route)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppNavigation.Tab.history)
            PlaceListView()
                .tabItem { Label("Addresses", systemImage: "book.closed") }
                .tag(AppNavigation.Tab.addresses)
        }
        .background { TripSyncer() }
        .environment(planner)
        // The share extension opens the app with the place in the link; the
        // widgets and Lock Screen open it at Today.
        .onOpenURL { url in
            if url.scheme == SharedPlace.urlScheme, url.host == "today" {
                navigation.tab = .today
                return
            }
            guard let shared = SharedPlace(openURL: url) else { return }
            receive(shared)
        }
        .sheet(item: $incoming) { item in
            PlaceFormView(place: nil, shared: item.place)
        }
        // Drives measured in the last moments are written in batches; get
        // them onto disk before iOS can end the app in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { LegStore.shared.flush() }
        }
    }

    private func receive(_ shared: SharedPlace) {
        guard incoming?.place != shared else { return }
        navigation.tab = .addresses
        incoming = IncomingPlace(place: shared)
    }
}

/// Keeps widgets, the Lock Screen and reminders in step with the trip, and
/// plans the board when the app opens so they have something to show. A
/// view of its own, with its own queries, so the tabs don't all redraw
/// whenever a load changes.
private struct TripSyncer: View {
    @Environment(RoutePlanner.self) private var planner
    @Environment(\.scenePhase) private var scenePhase
    @Query private var allLoads: [Load]
    @Query(filter: #Predicate<Place> { $0.isHomeBase }) private var homeBases: [Place]
    @AppStorage(TripFinish.key) private var finishedAt = 0.0
    @AppStorage(DetentionPolicy.freeHoursKey) private var freeHours = DetentionPolicy.defaultFreeHours
    @AppStorage(ReminderSettings.enabledKey) private var remindersEnabled = true
    @AppStorage(ReminderSettings.leadMinutesKey) private var leadMinutes = ReminderSettings.defaultLeadMinutes
    @AppStorage(LiveTrip.enabledKey) private var liveActivityEnabled = true
    @AppStorage(ReminderSettings.overdueInvoicesKey) private var overdueInvoiceReminders = true
    @State private var now = Date.now
    @State private var hasPlannedAtLaunch = false

    private var trip: TripState? {
        planner.route.map {
            TripProgress.state(
                route: $0,
                progress: LoadProgress.lookup(allLoads),
                finishedAt: finishedAt > 0 ? Date(timeIntervalSince1970: finishedAt) : nil
            )
        }
    }

    /// Everything the outside world shows, so a change to any of it syncs.
    private struct Fingerprint: Equatable {
        var snapshot: TripSnapshot
        var settings: Settings
        var plan: Int?
    }

    private struct Settings: Hashable {
        var reminders: Bool
        var lead: Int
        var liveActivity: Bool
        var freeHours: Double
        var overdueInvoices: Bool
    }

    private var settings: Settings {
        Settings(reminders: remindersEnabled, lead: leadMinutes, liveActivity: liveActivityEnabled, freeHours: freeHours,
                 overdueInvoices: overdueInvoiceReminders)
    }

    private var loadKey: (ObjectIdentifier) -> String? {
        let byID = Dictionary(allLoads.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { first, _ in first })
        return { byID[$0].flatMap(LoadKey.string) }
    }

    private var unpaidInvoices: [UnpaidInvoice] {
        allLoads.compactMap(UnpaidInvoice.init)
    }

    private var fingerprint: Fingerprint {
        Fingerprint(
            snapshot: TripSnapshot.make(trip: trip, now: now, policy: DetentionPolicy.current(), loadKey: loadKey),
            settings: settings,
            plan: planner.plannedSignature
        )
    }

    var body: some View {
        Color.clear
            .onChange(of: fingerprint, initial: true) { sync() }
            .onChange(of: unpaidInvoices, initial: true) {
                TripSync.shared.updatePayments(unpaidInvoices, now: now)
            }
            .task {
                // Once a minute, so a stop that's slipping turns late on the
                // Lock Screen without the app being opened.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    now = .now
                }
            }
            .task(id: homeBases.first.map(ObjectIdentifier.init)) { await planAtLaunch() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { now = .now }
            }
    }

    private func sync() {
        TripSync.shared.invalidateIfSettingsChanged(settings)
        TripSync.shared.update(trip: trip, now: now, loadKey: loadKey)
        TripSync.shared.updatePayments(unpaidInvoices, now: now)
    }

    /// Plans what's on the board as soon as the app opens, so Today and the
    /// widgets don't wait for a visit to the Route tab. Measured legs are
    /// kept between launches, so this rarely asks Apple Maps for anything.
    private func planAtLaunch() async {
        guard !hasPlannedAtLaunch, planner.route == nil, !planner.isPlanning,
              let homeBase = homeBases.first,
              allLoads.contains(where: { !$0.isDelivered }) else { return }
        hasPlannedAtLaunch = true
        await planner.planBoard(allLoads, from: homeBase)
    }
}

/// A shared place waiting to be turned into an address.
struct IncomingPlace: Identifiable {
    let id = UUID()
    let place: SharedPlace
}
