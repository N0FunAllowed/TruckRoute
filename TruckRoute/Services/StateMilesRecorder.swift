import Foundation
import CoreLocation
import MapKit

/// Works out miles by state for a freshly planned route and writes them onto
/// its loads, so the fuel tax report has them once the loads are delivered.
///
/// It's slow by nature, a lookup a second for every 25 km or so, so it runs
/// after the plan in the background, load by load: whatever's done is kept
/// if it's cut short. Each leg's answer is remembered (see
/// `StateMilesStore`), so a lane driven again costs nothing.
@MainActor
enum StateMilesRecorder {
    static func record(
        route: PlannedRoute,
        onto loads: [Load],
        store: StateMilesStore = .shared,
        lookup: StateMileage.Lookup = { try await GeocodingService.shared.jurisdiction(at: $0) }
    ) async {
        defer { store.flush() }
        let byID = Dictionary(uniqueKeysWithValues: loads.map { (ObjectIdentifier($0), $0) })
        let stops = route.stops

        // The run home belongs to whichever load is last before the yard on
        // this plan; any other load on it isn't last any more.
        let lastLoadID = stops.last?.kind == .end && stops.count > 1 ? stops[stops.count - 2].loadID : nil
        for load in loads where ObjectIdentifier(load) != lastLoadID && isLive(load) {
            load.homeRunStateMiles = [:]
        }

        for index in stops.indices where stops[index].kind == .dropoff {
            guard !Task.isCancelled else { return }
            guard index >= 2, let id = stops[index].loadID, let load = byID[id] else { continue }
            // The empty run to the pickup, then the loaded run.
            guard let empty = await miles(toStop: index - 1, of: stops, store: store, lookup: lookup),
                  let loaded = await miles(toStop: index, of: stops, store: store, lookup: lookup)
            else { continue }
            if isLive(load) {
                load.stateMiles = empty.merging(loaded, uniquingKeysWith: +)
            }
        }

        if let lastLoadID, let load = byID[lastLoadID], !Task.isCancelled,
           let home = await miles(toStop: stops.count - 1, of: stops, store: store, lookup: lookup),
           isLive(load) {
            load.homeRunStateMiles = home
        }
    }

    /// A load deleted while the lookups ran mustn't be written to.
    private static func isLive(_ load: Load) -> Bool {
        load.modelContext != nil && !load.isDeleted
    }

    /// The leg arriving at `index`, by state. Nil when it was never measured
    /// or the lookups couldn't be finished.
    private static func miles(
        toStop index: Int,
        of stops: [RouteStop],
        store: StateMilesStore,
        lookup: StateMileage.Lookup
    ) async -> [String: Double]? {
        guard index > 0 else { return nil }
        let stop = stops[index]
        let key = RoutePlanner.legKey(stops[index - 1].coordinate, stop.coordinate)
        if let known = store.miles(for: key) { return known }
        guard let polyline = stop.polyline, let distance = stop.distance else { return nil }

        var path = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
        polyline.getCoordinates(&path, range: NSRange(location: 0, length: polyline.pointCount))

        // One retry after a pause: a refusal is most often Apple asking for
        // fewer lookups, not the connection being gone.
        for attempt in 0..<2 {
            if attempt > 0 {
                do { try await Task.sleep(for: .seconds(30)) } catch { return nil }
            }
            do {
                let miles = try await StateMileage.distances(along: path, measuredDistance: distance, lookup: lookup)
                guard !miles.isEmpty else { return nil }
                store.remember(miles, for: key)
                return miles
            } catch is CancellationError {
                return nil
            } catch {
                continue
            }
        }
        return nil
    }
}

/// Each measured leg's miles by state, kept between launches. Roads don't
/// change state, so nothing here goes stale; the oldest go first once there
/// are `maxEntries`.
final class StateMilesStore: @unchecked Sendable {
    static let shared = StateMilesStore(
        url: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StateMiles.json")
    )

    static let maxEntries = 600

    private struct Entry: Codable {
        var miles: [String: Double]
        var savedAt: Date
    }

    private let url: URL?
    private let queue = DispatchQueue(label: "StateMilesStore")
    private var entries: [String: Entry]?
    private var isDirty = false

    /// `url` nil keeps everything in memory, for tests.
    init(url: URL?) {
        self.url = url
    }

    func miles(for key: String) -> [String: Double]? {
        queue.sync { loaded()[key]?.miles }
    }

    func remember(_ miles: [String: Double], for key: String) {
        queue.sync {
            var all = loaded()
            all[key] = Entry(miles: miles, savedAt: .now)
            if all.count > Self.maxEntries {
                for (key, _) in all.sorted(by: { $0.value.savedAt < $1.value.savedAt }).prefix(all.count - Self.maxEntries) {
                    all[key] = nil
                }
            }
            entries = all
            isDirty = true
        }
    }

    func flush() {
        queue.sync {
            guard isDirty, let url, let entries, let data = try? JSONEncoder().encode(entries) else { return }
            try? data.write(to: url, options: .atomic)
            isDirty = false
        }
    }

    private func loaded() -> [String: Entry] {
        if let entries { return entries }
        let stored = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        entries = stored
        return stored
    }
}
