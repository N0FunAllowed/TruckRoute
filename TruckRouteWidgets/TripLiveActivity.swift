import ActivityKit
import SwiftUI
import WidgetKit

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            LockScreenTripView(state: context.state)
                .padding()
                .activityBackgroundTint(Color(.systemBackground).opacity(0.85))
                .widgetURL(todayURL)
        } dynamicIsland: { context in
            let stop = context.state.stop
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(stop.kindLabel, systemImage: stop.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(stop.kind.color)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimeBadge(stop: stop)
                        .font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(stop.shortAddress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let arrived = stop.arrivedAt {
                            HStack(spacing: 4) {
                                Text("At the dock")
                                Text(arrived, style: .timer).monospacedDigit()
                            }
                            .font(.caption)
                        }
                        StepButton(stop: stop)
                            .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: stop.symbol)
                    .foregroundStyle(stop.kind.color)
            } compactTrailing: {
                if let date = stop.headlineTime.date {
                    Text(date, style: .time)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(stop.isLate ? .red : .primary)
                }
            } minimal: {
                Image(systemName: stop.symbol)
                    .foregroundStyle(stop.kind.color)
            }
            .widgetURL(todayURL)
        }
    }
}

private struct TimeBadge: View {
    let stop: TripSnapshot.Stop

    var body: some View {
        let headline = stop.headlineTime
        HStack(spacing: 3) {
            Text(headline.label)
            if let date = headline.date {
                Text(date, style: .time)
            }
        }
        .foregroundStyle(stop.isLate ? .red : .primary)
    }
}

/// Arrived, Loaded, Delivered or Back at yard, done from the Lock Screen.
/// Only for a stop the app has said which load it belongs to.
private struct StepButton: View {
    let stop: TripSnapshot.Stop

    var body: some View {
        if stop.loadID != nil || stop.kind == .yard {
            let step = stop.nextStep
            Button(intent: TripStepIntent(stop: stop)) {
                Label(step.title, systemImage: step.symbol)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(stop.kind == .yard ? .gray : stop.kind.color)
        }
    }
}

private struct LockScreenTripView: View {
    let state: TripActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {
            summary
            StepButton(stop: state.stop)
        }
    }

    private var summary: some View {
        let stop = state.stop
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: stop.symbol)
                .font(.system(size: 34))
                .foregroundStyle(stop.kind.color)
            VStack(alignment: .leading, spacing: 2) {
                Text([stop.kindLabel, stop.loadReference].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(stop.name)
                    .font(.headline)
                    .lineLimit(1)
                if let arrived = stop.arrivedAt {
                    HStack(spacing: 4) {
                        Text("At the dock")
                        Text(arrived, style: .timer).monospacedDigit()
                    }
                    .font(.subheadline)
                    .foregroundStyle((stop.detentionStartsAt ?? .distantFuture) < .now ? .red : .primary)
                } else {
                    Text(stop.shortAddress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                let headline = stop.headlineTime
                Text(headline.label)
                    .font(.caption)
                    .foregroundStyle(stop.isLate ? .red : .secondary)
                if let date = headline.date {
                    Text(date, style: .time)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(stop.isLate ? .red : .primary)
                }
                Text("\(state.stopsLeft) left")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
