import Foundation
import CoreLocation
import MapKit

/// A measured drive as it's kept on disk.
struct StoredLeg: Codable, Equatable {
    var travelTime: TimeInterval
    var distance: CLLocationDistance
    /// The drawable route, flattened to latitude, longitude pairs.
    var path: [Double]
    var measuredAt: Date

    init(travelTime: TimeInterval, distance: CLLocationDistance, path: [Double], measuredAt: Date = .now) {
        self.travelTime = travelTime
        self.distance = distance
        self.path = path
        self.measuredAt = measuredAt
    }

    /// Most points a leg keeps on disk. A long drive comes back from MapKit
    /// with thousands; a few hundred still draw it faithfully on the route
    /// map, and keep the whole file to a few megabytes at most.
    static let maxPoints = 400

    init(travelTime: TimeInterval, distance: CLLocationDistance, polyline: MKPolyline, measuredAt: Date = .now) {
        var coordinates = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
        self.init(
            travelTime: travelTime,
            distance: distance,
            path: Self.thinned(coordinates).flatMap { [Self.rounded($0.latitude), Self.rounded($0.longitude)] },
            measuredAt: measuredAt
        )
    }

    /// Every nth point, so at most `maxPoints`, always keeping both ends.
    static func thinned(_ points: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard points.count > maxPoints else { return points }
        let step = Int((Double(points.count - 1) / Double(maxPoints - 1)).rounded(.up))
        var kept = stride(from: 0, to: points.count - 1, by: step).map { points[$0] }
        kept.append(points[points.count - 1])
        return kept
    }

    /// About a metre: plenty for drawing, and far shorter written out.
    private static func rounded(_ degrees: Double) -> Double {
        (degrees * 100_000).rounded() / 100_000
    }

    var coordinates: [CLLocationCoordinate2D] {
        stride(from: 0, to: path.count - 1, by: 2).map {
            CLLocationCoordinate2D(latitude: path[$0], longitude: path[$0 + 1])
        }
    }
}

/// Keeps measured drives between launches.
///
/// The planned route itself isn't saved, so before this, closing the app
/// meant the Route tab came back empty and replanning asked MapKit for every
/// leg again, paced at more than a second each. Drive times here aren't
/// traffic-aware, so a remembered leg is as good as a fresh one for a while;
/// after `maxAge` it's measured again, in case roads changed.
///
/// It's a cache: anything that goes wrong reading or writing it just means
/// the legs are measured again.
final class LegStore: @unchecked Sendable {
    static let shared = LegStore(
        url: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeasuredLegs.json")
    )

    static let maxAge: TimeInterval = 14 * 24 * 3600
    /// Enough for many weeks of a one-truck operation; the oldest go first.
    static let maxEntries = 400

    private let url: URL
    private let queue = DispatchQueue(label: "LegStore")
    private var legs: [String: StoredLeg] = [:]
    private var hasLoaded = false
    /// A plan measures legs about a second apart; writing the whole file
    /// after each one rewrote up to a few megabytes fifty times a plan.
    /// Writes wait this long for more legs and go out together.
    private let saveDelay: TimeInterval
    private var isSaveScheduled = false

    init(url: URL, saveDelay: TimeInterval = 2) {
        self.url = url
        self.saveDelay = saveDelay
    }

    /// Everything still fresh enough to use.
    func load(now: Date = .now) -> [String: StoredLeg] {
        queue.sync {
            loadIfNeeded(now: now)
            return legs
        }
    }

    func remember(key: String, leg: StoredLeg) {
        queue.async { [self] in
            loadIfNeeded(now: leg.measuredAt)
            legs[key] = leg
            if legs.count > Self.maxEntries {
                let oldest = legs.sorted { $0.value.measuredAt < $1.value.measuredAt }
                    .prefix(legs.count - Self.maxEntries)
                for (key, _) in oldest { legs[key] = nil }
            }
            scheduleSave()
        }
    }

    /// Writes anything waiting to be written, now. For tests, and for the app
    /// going to the background.
    func flush() {
        queue.sync {
            if isSaveScheduled { save() }
        }
    }

    private func scheduleSave() {
        guard !isSaveScheduled else { return }
        isSaveScheduled = true
        queue.asyncAfter(deadline: .now() + saveDelay) { [self] in
            if isSaveScheduled { save() }
        }
    }

    private func loadIfNeeded(now: Date) {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: StoredLeg].self, from: data) else { return }
        legs = stored.filter { now.timeIntervalSince($0.value.measuredAt) < Self.maxAge }
    }

    private func save() {
        isSaveScheduled = false
        guard let data = try? JSONEncoder().encode(legs) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
