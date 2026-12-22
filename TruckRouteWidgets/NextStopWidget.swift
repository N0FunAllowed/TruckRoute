import SwiftUI
import WidgetKit

struct NextStopEntry: TimelineEntry {
    let date: Date
    let snapshot: TripSnapshot
}

struct NextStopProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextStopEntry {
        NextStopEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextStopEntry) -> Void) {
        let stored = TripSnapshotStore.read()
        completion(NextStopEntry(date: .now, snapshot: context.isPreview && stored?.next == nil ? .sample : stored ?? .empty))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextStopEntry>) -> Void) {
        let snapshot = TripSnapshotStore.read() ?? .empty
        // The app reloads the widget whenever the trip changes. Between
        // times, look again at the moments the headline changes, such as
        // leave time passing, and at least every half hour.
        var refreshes = [Date.now.addingTimeInterval(30 * 60)]
        if let next = snapshot.next {
            refreshes += [next.leaveBy, next.arrival].compactMap { $0 }.filter { $0 > .now }
        }
        completion(Timeline(
            entries: [NextStopEntry(date: .now, snapshot: snapshot)],
            policy: .after(refreshes.min() ?? .now.addingTimeInterval(30 * 60))
        ))
    }
}

struct NextStopWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextStop", provider: NextStopProvider()) { entry in
            NextStopWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(todayURL)
        }
        .configurationDisplayName("Next Stop")
        .description("Where you're headed next and when to leave.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct NextStopWidgetView: View {
    let entry: NextStopEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let next = entry.snapshot.next {
            switch family {
            case .accessoryInline:
                inline(next)
            case .accessoryCircular:
                circular(next)
            case .accessoryRectangular:
                rectangular(next)
            case .systemMedium:
                medium(next)
            default:
                small(next)
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: entry.snapshot.isFinished ? "checkmark.seal.fill" : "steeringwheel")
                .font(.title3)
                .foregroundStyle(entry.snapshot.isFinished ? .green : .secondary)
            Text(entry.snapshot.isFinished ? "All done" : "No stops planned")
                .font(.headline)
            if family != .accessoryInline {
                Text(entry.snapshot.isFinished ? "Every stop is done." : "Plan a route in TruckRoute.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timeText(_ stop: TripSnapshot.Stop) -> some View {
        let headline = stop.headlineTime
        return HStack(spacing: 3) {
            Text(headline.label)
            if let date = headline.date {
                Text(date, style: .time)
            }
        }
        .foregroundStyle(stop.isLate ? .red : .primary)
    }

    private func small(_ next: TripSnapshot.Stop) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: next.symbol).foregroundStyle(next.kind.color)
                Text(next.kindLabel.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            Text(next.name)
                .font(.headline)
                .lineLimit(2)
            Spacer(minLength: 0)
            timeText(next)
                .font(.subheadline.weight(.semibold))
            if let leave = next.leaveBy, next.arrivedAt == nil, !next.isEnRoute, leave > entry.date {
                Text(leave, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let arrived = next.arrivedAt {
                Text(arrived, style: .timer)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func medium(_ next: TripSnapshot.Stop) -> some View {
        HStack(alignment: .top, spacing: 12) {
            small(next)
            VStack(alignment: .leading, spacing: 6) {
                Text("THEN")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                ForEach(entry.snapshot.later.prefix(3), id: \.self) { stop in
                    HStack(spacing: 4) {
                        Image(systemName: stop.symbol)
                            .foregroundStyle(stop.kind.color)
                            .font(.caption)
                        Text(stop.name)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let arrival = stop.arrival {
                            Text(arrival, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if entry.snapshot.later.isEmpty {
                    Text("Last stop")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(entry.snapshot.stopsLeft) stop\(entry.snapshot.stopsLeft == 1 ? "" : "s") left")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rectangular(_ next: TripSnapshot.Stop) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: next.symbol)
                Text(next.kindLabel)
            }
            .font(.caption2.weight(.semibold))
            Text(next.name)
                .font(.headline)
                .lineLimit(1)
                .widgetAccentable()
            timeText(next)
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ next: TripSnapshot.Stop) -> some View {
        let headline = next.headlineTime
        return HStack {
            Image(systemName: next.symbol)
            if let date = headline.date {
                Text("\(next.name) · \(headline.label) \(date, style: .time)")
            } else {
                Text(next.name)
            }
        }
    }

    private func circular(_ next: TripSnapshot.Stop) -> some View {
        VStack(spacing: 0) {
            Image(systemName: next.symbol)
                .font(.title3)
            if let date = next.headlineTime.date {
                Text(date, style: .time)
                    .font(.system(size: 10, weight: .semibold))
                    .minimumScaleFactor(0.6)
            }
        }
        .widgetAccentable()
    }
}

extension TripSnapshot {
    /// What the widget gallery shows before there's a trip.
    static let sample = TripSnapshot(
        next: Stop(
            kind: .pickup, name: "Prairie Foods DC", address: "Aurora, IL",
            loadReference: "Heartland Brokerage", latitude: 41.76, longitude: -88.32,
            leaveBy: .now.addingTimeInterval(25 * 60), arrival: .now.addingTimeInterval(70 * 60)
        ),
        later: [
            Stop(kind: .dropoff, name: "Badger Paper Co.", address: "Kenosha, WI", latitude: 42.58, longitude: -87.82,
                 arrival: .now.addingTimeInterval(4 * 3600)),
        ],
        stopsLeft: 4
    )
}
