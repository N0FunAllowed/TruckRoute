import Foundation
import CoreLocation

/// How far a drive ran in each state or province, for fuel tax (IFTA)
/// reports.
///
/// There's no state-line data on the phone, so this asks where points along
/// the drive's path are: one every `sampleSpacing`, and wherever two in a row
/// land in different states, more in between until the line is pinned down
/// to within `precision`. A state the drive dips into and out of between two
/// samples is missed, which on a 25 km spacing is a corner of one, a few
/// miles at most.
///
/// Distances are scaled to the drive's measured length: the stored path is
/// thinned to a few hundred points, which cuts corners and reads short.
enum StateMileage {
    /// The state or province at a point, as a jurisdiction code ("IL", "ON"),
    /// or nil when there's no answer for it (open water). Throws when it
    /// can't be asked at all, which stops the whole drive: a half-answered
    /// one would put real miles in the wrong state.
    typealias Lookup = (CLLocationCoordinate2D) async throws -> String?

    static let sampleSpacing: CLLocationDistance = 25_000
    static let precision: CLLocationDistance = 3_000

    /// Metres driven per jurisdiction. Empty when the path is empty or no
    /// point on it could be placed.
    static func distances(
        along path: [CLLocationCoordinate2D],
        measuredDistance: CLLocationDistance?,
        lookup: Lookup
    ) async throws -> [String: Double] {
        guard let first = path.first else { return [:] }
        let track = Track(path)
        let length = track.length
        guard length > 0 else {
            guard let region = try await lookup(first) else { return [:] }
            return measuredDistance.map { $0 > 0 ? [region: $0] : [:] } ?? [:]
        }

        // Samples, evenly spaced and both ends included.
        let count = max(2, Int((length / sampleSpacing).rounded(.up)) + 1)
        let step = length / Double(count - 1)
        var samples: [(at: Double, region: String?)] = []
        for index in 0..<count {
            let at = index == count - 1 ? length : Double(index) * step
            samples.append((at, try await lookup(track.point(at: at))))
            try Task.checkCancellation()
        }

        // A sample with no answer takes the one before it, or failing that
        // the next that has one. A drive across a bridge over a lake is
        // still in a state.
        var known = samples
        var last: String?
        for index in known.indices {
            if let region = known[index].region { last = region } else { known[index].region = last }
        }
        guard let firstKnown = known.first(where: { $0.region != nil })?.region else { return [:] }
        for index in known.indices where known[index].region == nil {
            known[index].region = firstKnown
        }

        var crossings: [(at: Double, into: String)] = []
        for (a, b) in zip(known, known.dropFirst()) {
            crossings += try await self.crossings(
                from: (a.at, a.region!), to: (b.at, b.region!), track: track, lookup: lookup
            )
        }

        var totals: [String: Double] = [:]
        var region = known[0].region!
        var position = 0.0
        for crossing in crossings {
            totals[region, default: 0] += crossing.at - position
            region = crossing.into
            position = crossing.at
        }
        totals[region, default: 0] += length - position

        let scale = (measuredDistance ?? 0) > 0 ? measuredDistance! / length : 1
        return totals.mapValues { $0 * scale }.filter { $0.value > 0 }
    }

    /// Where the drive changes state between two points that are in
    /// different ones, found by halving the gap. A third state turning up
    /// in the middle is followed both ways.
    private static func crossings(
        from start: (at: Double, region: String),
        to end: (at: Double, region: String),
        track: Track,
        lookup: Lookup
    ) async throws -> [(at: Double, into: String)] {
        guard start.region != end.region else { return [] }
        guard end.at - start.at > precision else {
            return [((start.at + end.at) / 2, end.region)]
        }
        try Task.checkCancellation()
        let middle = (start.at + end.at) / 2
        let region = try await lookup(track.point(at: middle)) ?? start.region
        return try await crossings(from: start, to: (middle, region), track: track, lookup: lookup)
            + crossings(from: (middle, region), to: end, track: track, lookup: lookup)
    }

    /// The path with the distance along it to each point, so a point can be
    /// found by how far along it is.
    private struct Track {
        let points: [CLLocationCoordinate2D]
        let along: [Double]

        init(_ points: [CLLocationCoordinate2D]) {
            self.points = points
            var along = [0.0]
            for (a, b) in zip(points, points.dropFirst()) {
                along.append(along[along.count - 1] + CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)))
            }
            self.along = along
        }

        var length: Double { along.last ?? 0 }

        func point(at distance: Double) -> CLLocationCoordinate2D {
            guard distance > 0 else { return points[0] }
            guard distance < length else { return points[points.count - 1] }
            // The first point at or past the distance.
            var low = 0, high = along.count - 1
            while low < high {
                let middle = (low + high) / 2
                if along[middle] < distance { low = middle + 1 } else { high = middle }
            }
            let before = along[low - 1], after = along[low]
            let fraction = after > before ? (distance - before) / (after - before) : 0
            let a = points[low - 1], b = points[low]
            return CLLocationCoordinate2D(
                latitude: a.latitude + (b.latitude - a.latitude) * fraction,
                longitude: a.longitude + (b.longitude - a.longitude) * fraction
            )
        }
    }
}

/// US states and Canadian provinces by the codes Apple's maps give them.
enum Jurisdiction {
    static let names: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California",
        "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware", "DC": "District of Columbia",
        "FL": "Florida", "GA": "Georgia", "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois",
        "IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana",
        "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
        "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada",
        "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York",
        "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon",
        "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina", "SD": "South Dakota",
        "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont", "VA": "Virginia",
        "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
        "AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba", "NB": "New Brunswick",
        "NL": "Newfoundland and Labrador", "NS": "Nova Scotia", "NT": "Northwest Territories",
        "NU": "Nunavut", "ON": "Ontario", "PE": "Prince Edward Island", "QC": "Quebec",
        "SK": "Saskatchewan", "YT": "Yukon",
    ]

    static func name(_ code: String) -> String { names[code] ?? code }

    /// "IL" for a US or Canadian placemark; anywhere else, its country code,
    /// so miles driven there still add up to the whole drive.
    static func code(administrativeArea: String?, countryCode: String?) -> String? {
        let country = countryCode?.uppercased()
        if country == "US" || country == "CA", let area = administrativeArea?.trimmingCharacters(in: .whitespaces) {
            let upper = area.uppercased()
            if names[upper] != nil { return upper }
            // Some lookups spell it out ("Illinois").
            if let match = names.first(where: { $0.value.caseInsensitiveCompare(area) == .orderedSame }) {
                return match.key
            }
            return upper
        }
        return country
    }
}
