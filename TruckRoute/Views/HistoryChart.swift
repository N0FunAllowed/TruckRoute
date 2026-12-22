import SwiftUI
import Charts

/// The last few weeks at a glance: what each week paid, or its rate per
/// mile. One measure at a time, each on its own axis.
struct HistoryChart: View {
    /// Newest first, as `History.byWeek` gives them.
    let weeks: [HistoryTotals]
    let unit: DistanceUnit

    enum Measure: Hashable {
        case pay, rate
    }

    static let weekCount = 12

    @State private var measure = Measure.pay
    @State private var selectedWeek: Date?

    private struct Point: Identifiable {
        let week: Date
        let pay: Double
        let rate: Double?
        var id: Date { week }
    }

    /// This week and the eleven before it, as calendar weeks: a week with
    /// no loads is a gap, not skipped.
    private var window: Range<Date> {
        let calendar = Calendar.current
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now)
            ?? DateInterval(start: calendar.startOfDay(for: .now), duration: 7 * 86_400)
        let first = calendar.date(byAdding: .weekOfYear, value: -(Self.weekCount - 1), to: thisWeek.start) ?? thisWeek.start
        return first..<thisWeek.end
    }

    private var inWindow: [HistoryTotals] {
        let window = window
        return weeks.filter { $0.start.map(window.contains) ?? false }
    }

    private var points: [Point] {
        inWindow.compactMap { totals in
            totals.start.map { Point(week: $0, pay: totals.pay, rate: totals.rate(per: unit)) }
        }
        .reversed()
    }

    private var plotted: [(week: Date, value: Double)] {
        points.compactMap { point in
            switch measure {
            case .pay: (point.week, point.pay)
            case .rate: point.rate.map { (point.week, $0) }
            }
        }
    }

    private func text(_ value: Double) -> String {
        switch measure {
        case .pay: Format.money(value)
        case .rate: Format.rate(value, per: unit)
        }
    }

    /// The week a touch landed in, if it has a value to show.
    private var selected: (week: Date, value: Double)? {
        guard let selectedWeek else { return nil }
        let calendar = Calendar.current
        return plotted.first { calendar.isDate($0.week, equalTo: selectedWeek, toGranularity: .weekOfYear) }
    }

    private var headline: String {
        let values = plotted.map(\.value)
        guard !values.isEmpty else { return "" }
        switch measure {
        case .pay:
            return "\(Format.money(values.reduce(0, +) / Double(values.count))) a week on average"
        case .rate:
            // Over the miles, not an average of weekly rates, so a short
            // week doesn't count as much as a long one.
            let counted = inWindow
            let pay = counted.map { $0.rate(per: unit) == nil ? 0 : $0.pay }.reduce(0, +)
            let miles = counted.filter { $0.rate(per: unit) != nil }.map(\.distance).reduce(0, +)
            guard miles > 0 else { return "" }
            return "\(Format.rate(pay / (miles / unit.metersPerUnit), per: unit)) over these weeks"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $measure) {
                Text("Pay").tag(Measure.pay)
                Text("Per \(unit.singular)").tag(Measure.rate)
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 2) {
                Text(selected.map { "Week of \($0.week.formatted(.dateTime.month(.abbreviated).day()))" }
                     ?? "Last \(Self.weekCount) weeks · \(points.count) with loads")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(selected.map { text($0.value) } ?? headline)
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }

            if plotted.isEmpty {
                Text("No miles recorded for these weeks yet, so there's no rate to show.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                chart
                    .frame(height: 170)
            }
        }
        .padding(.vertical, 4)
        .animation(.snappy, value: measure)
    }

    private var chart: some View {
        Chart {
            ForEach(plotted, id: \.week) { point in
                switch measure {
                case .pay:
                    BarMark(
                        x: .value("Week", point.week, unit: .weekOfYear),
                        y: .value("Pay", point.value),
                        width: .fixed(14)
                    )
                    .cornerRadius(4)
                    .foregroundStyle(Color.blue.opacity(selected == nil || selected?.week == point.week ? 1 : 0.35))
                    .accessibilityLabel("Week of \(point.week.formatted(.dateTime.month(.abbreviated).day()))")
                    .accessibilityValue(text(point.value))
                case .rate:
                    LineMark(
                        x: .value("Week", point.week, unit: .weekOfYear),
                        y: .value("Rate", point.value)
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.blue)
                    .interpolationMethod(.monotone)
                    // A ring in the card's colour, then the dot, so it stays
                    // clear where it sits on the line.
                    PointMark(
                        x: .value("Week", point.week, unit: .weekOfYear),
                        y: .value("Rate", point.value)
                    )
                    .symbolSize(130)
                    .foregroundStyle(Color(.secondarySystemGroupedBackground))
                    PointMark(
                        x: .value("Week", point.week, unit: .weekOfYear),
                        y: .value("Rate", point.value)
                    )
                    .symbolSize(56)
                    .foregroundStyle(Color.blue)
                    .accessibilityLabel("Week of \(point.week.formatted(.dateTime.month(.abbreviated).day()))")
                    .accessibilityValue(text(point.value))
                }
            }
            if let selected {
                RuleMark(x: .value("Week", selected.week, unit: .weekOfYear))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .zIndex(-1)
            }
        }
        .chartXScale(domain: window.lowerBound...window.upperBound)
        .chartXSelection(value: $selectedWeek)
        .chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day(), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(axisLabel(amount))
                    }
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: measure == .pay))
    }

    /// "$2K" on a pay axis that reaches thousands; cents on a rate axis.
    private func axisLabel(_ amount: Double) -> String {
        switch measure {
        case .pay:
            amount >= 10_000
                // "$12K". Compact currency notation is iOS 18 and later.
                ? (amount / 1000).formatted(.currency(code: Currency.current).precision(.fractionLength(0))) + "K"
                : amount.formatted(.currency(code: Currency.current).precision(.fractionLength(0)))
        case .rate:
            amount.formatted(.currency(code: Currency.current).precision(.fractionLength(2)))
        }
    }
}
