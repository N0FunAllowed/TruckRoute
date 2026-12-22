import Foundation
import UIKit

/// Draws a planned route as a printable route sheet. Built on
/// `UIGraphicsPDFRenderer` rather than SwiftUI's own PDF snapshotting, since
/// that only ever captures a single page — a route with enough stops to run
/// off the bottom of a US Letter page would otherwise just get clipped.
///
/// Laid out like a dispatch sheet: the days it covers and the totals up top,
/// then each day's stops with the time in a column of its own, so the sheet
/// can be read at a glance in a cab or handed to someone else.
enum RoutePDFRenderer {
    private static let pageSize = CGSize(width: 612, height: 792) // US Letter, points
    private static let margin: CGFloat = 40
    private static let footerHeight: CGFloat = 24
    private static var contentWidth: CGFloat { pageSize.width - margin * 2 }
    private static var bottomLimit: CGFloat { pageSize.height - margin - footerHeight }

    private static let titleFont = UIFont.systemFont(ofSize: 22, weight: .bold)
    private static let subtitleFont = UIFont.systemFont(ofSize: 11, weight: .regular)
    private static let dayFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
    private static let statLabelFont = UIFont.systemFont(ofSize: 8, weight: .semibold)
    private static let statValueFont = UIFont.systemFont(ofSize: 16, weight: .semibold)
    private static let timeFont = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let nameFont = UIFont.systemFont(ofSize: 12, weight: .semibold)
    private static let bodyFont = UIFont.systemFont(ofSize: 10)
    private static let smallFont = UIFont.systemFont(ofSize: 8.5)

    private static let ink = UIColor.black
    private static let secondary = UIColor(white: 0.38, alpha: 1)
    private static let rule = UIColor(white: 0.85, alpha: 1)
    private static let panel = UIColor(white: 0.955, alpha: 1)
    private static let green = UIColor(red: 0.12, green: 0.55, blue: 0.27, alpha: 1)
    private static let orange = UIColor(red: 0.85, green: 0.45, blue: 0.0, alpha: 1)
    private static let red = UIColor(red: 0.80, green: 0.15, blue: 0.15, alpha: 1)

    // Stop rows: a time column, the stop number, then the stop itself.
    private static let timeColumn: CGFloat = 62
    private static let badgeSize: CGFloat = 18
    private static var detailX: CGFloat { margin + timeColumn + badgeSize + 10 }
    private static var detailWidth: CGFloat { pageSize.width - margin - detailX }

    static func data(
        for route: PlannedRoute,
        unit: DistanceUnit,
        costs: OperatingCosts = .none,
        generatedAt: Date = .now,
        calendar: Calendar = .current
    ) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        var cursor: CGFloat = margin
        var pageNumber = 0

        func attributed(_ text: String, _ font: UIFont, _ color: UIColor = ink) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }

        func height(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
            ceil(text.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            ).height)
        }

        /// Draws `text` wrapped to `width` at `x`, `y`; returns its height.
        @discardableResult
        func put(_ text: NSAttributedString, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
            let h = height(text, width: width)
            text.draw(with: CGRect(x: x, y: y, width: width, height: h),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return h
        }

        func line(from: CGPoint, to: CGPoint, color: UIColor = rule, width: CGFloat = 0.75) {
            let path = UIBezierPath()
            path.move(to: from)
            path.addLine(to: to)
            color.setStroke()
            path.lineWidth = width
            path.stroke()
        }

        func footer() {
            let y = pageSize.height - margin - 10
            line(from: CGPoint(x: margin, y: y - 6), to: CGPoint(x: pageSize.width - margin, y: y - 6))
            put(attributed("TruckRoute · Generated \(generatedAt.formatted(date: .abbreviated, time: .shortened))", smallFont, secondary),
                x: margin, y: y, width: contentWidth / 2)
            let page = attributed("Page \(pageNumber)", smallFont, secondary)
            let w = ceil(page.size().width) + 1
            put(page, x: pageSize.width - margin - w, y: y, width: w)
        }

        func newPage(_ context: UIGraphicsPDFRendererContext) {
            context.beginPage()
            pageNumber += 1
            cursor = margin
            footer()
        }

        func ensureSpace(_ needed: CGFloat, _ context: UIGraphicsPDFRendererContext) {
            if cursor + needed > bottomLimit { newPage(context) }
        }

        /// A full-width paragraph at the cursor, moved to a new page if needed.
        func paragraph(_ text: NSAttributedString, after spacing: CGFloat = 4, _ context: UIGraphicsPDFRendererContext) {
            let h = height(text, width: contentWidth)
            ensureSpace(h, context)
            put(text, x: margin, y: cursor, width: contentWidth)
            cursor += h + spacing
        }

        return renderer.pdfData { context in
            newPage(context)

            // Title and the days covered.
            put(attributed("Route Sheet", titleFont), x: margin, y: cursor, width: contentWidth)
            cursor += 28
            let days = route.stops.compactMap(\.day).map { calendar.startOfDay(for: $0) }
            if let first = days.min(), let last = days.max() {
                let range = calendar.isDate(first, inSameDayAs: last)
                    ? first.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
                    : "\(first.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) – \(last.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))"
                cursor += put(attributed(range, subtitleFont, secondary), x: margin, y: cursor, width: contentWidth)
            }
            cursor += 12

            // Totals panel.
            if route.totalDistance > 0 {
                var stats: [(label: String, value: String, detail: String?, color: UIColor)] = [
                    ("DISTANCE", Format.distance(route.totalDistance, in: unit),
                     route.emptyDistance > 0 ? "\(Format.distance(route.emptyDistance, in: unit)) empty" : nil, ink),
                    ("DRIVING", Format.duration(route.totalTravelTime), "\(route.workingStopCount) stop\(route.workingStopCount == 1 ? "" : "s")", ink),
                ]
                if let total = route.totalRate {
                    stats.append(("PAYS", Format.money(total), route.rate(per: unit).map { Format.rate($0, per: unit) }, green))
                }
                if let profit = route.profit(costs) {
                    stats.append(("YOU KEEP", Format.money(profit),
                                  costs.isSet ? route.profit(per: unit, costs: costs).map { Format.rate($0, per: unit) } : "before running costs",
                                  profit >= 0 ? green : red))
                }
                let panelHeight: CGFloat = 54
                let panelRect = CGRect(x: margin, y: cursor, width: contentWidth, height: panelHeight)
                panel.setFill()
                UIBezierPath(roundedRect: panelRect, cornerRadius: 8).fill()
                let columnWidth = contentWidth / CGFloat(stats.count)
                for (index, stat) in stats.enumerated() {
                    let x = margin + CGFloat(index) * columnWidth + 12
                    let w = columnWidth - 16
                    put(attributed(stat.label, statLabelFont, secondary), x: x, y: cursor + 8, width: w)
                    put(attributed(stat.value, statValueFont, stat.color), x: x, y: cursor + 18, width: w)
                    if let detail = stat.detail {
                        put(attributed(detail, smallFont, secondary), x: x, y: cursor + 39, width: w)
                    }
                }
                cursor += panelHeight + 16
            }

            // Stops, by day.
            var currentDay: Date?
            for (index, stop) in route.stops.enumerated() {
                if let day = stop.day.map({ calendar.startOfDay(for: $0) }), day != currentDay {
                    currentDay = day
                    ensureSpace(64, context) // a heading never sits alone at the foot of a page
                    cursor += 4
                    put(attributed(day.formatted(.dateTime.weekday(.wide).month(.wide).day()), dayFont), x: margin, y: cursor, width: contentWidth)
                    cursor += 18
                    line(from: CGPoint(x: margin, y: cursor), to: CGPoint(x: pageSize.width - margin, y: cursor), color: ink, width: 1)
                    cursor += 8
                }

                // What the row says, measured before anything is drawn so a
                // stop never splits across a page break.
                var lines: [NSAttributedString] = []
                let reference = stop.loadReference.map { " · \($0)" } ?? ""
                lines.append(attributed("\(stop.kind.label.uppercased())\(reference)", smallFont, secondary))
                lines.append(attributed(stop.placeName.isEmpty ? stop.address : stop.placeName, nameFont))
                if !stop.placeName.isEmpty {
                    lines.append(attributed(stop.address, bodyFont, secondary))
                }
                if let distance = stop.distance, let travelTime = stop.travelTime {
                    // A pickup at the place the last load was dropped has a
                    // leg of nothing; it isn't worth a line.
                    if distance >= 100 || travelTime >= 60 {
                        let kind = stop.isDeadheadLeg ? "Empty" : "Loaded"
                        let breaks = stop.requiredStopsNote.map { " (\($0))" } ?? ""
                        lines.append(attributed("\(kind) \(Format.distance(distance, in: unit)) · \(Format.duration(travelTime))\(breaks)",
                                                bodyFont, stop.isDeadheadLeg ? orange : secondary))
                    }
                } else if index > 0 {
                    lines.append(attributed("Drive couldn't be measured", bodyFont, orange))
                }
                if let rate = stop.loadRate, stop.kind == .dropoff {
                    var pay = "Pays \(Format.money(rate))"
                    if let perUnit = stop.rate(per: unit) { pay += " · \(Format.rate(perUnit, per: unit))" }
                    if let keep = stop.profit(costs) { pay += " · You keep \(Format.money(keep))" }
                    lines.append(attributed(pay, bodyFont, green))
                }
                if stop.isLate {
                    lines.append(attributed("After the deadline for this stop", bodyFont, red))
                }

                let textHeight = lines.reduce(0) { $0 + height($1, width: detailWidth) + 1 }
                let rowHeight = max(badgeSize, textHeight) + 12
                ensureSpace(rowHeight, context)

                // Time column.
                let timeText: NSAttributedString
                if stop.hasUnknownSchedule {
                    timeText = attributed("—", timeFont, orange)
                } else if let arrival = stop.scheduledArrival {
                    timeText = attributed(Format.time(arrival, listedUnder: stop.day), timeFont, stop.isLate ? red : ink)
                } else if stop.kind == .start, let departure = stop.scheduledDeparture {
                    // The yard's time is when to leave it; "START" above the
                    // name says so.
                    timeText = attributed(Format.time(departure, listedUnder: nil), timeFont, ink)
                } else {
                    timeText = attributed("", timeFont)
                }
                put(timeText, x: margin, y: cursor + 9, width: timeColumn - 4)

                // Numbered badge, beside the place name.
                let badge = CGRect(x: margin + timeColumn, y: cursor + 8, width: badgeSize, height: badgeSize)
                badgeColor(stop.kind).setFill()
                UIBezierPath(ovalIn: badge).fill()
                let number = attributed("\(index)", UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold), .white)
                let size = number.size()
                number.draw(at: CGPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))

                var y = cursor
                for text in lines {
                    y += put(text, x: detailX, y: y, width: detailWidth) + 1
                }
                cursor += rowHeight
                line(from: CGPoint(x: detailX, y: cursor - 6), to: CGPoint(x: pageSize.width - margin, y: cursor - 6))
            }

            // Notes at the end.
            cursor += 6
            if costs.isSet {
                paragraph(attributed("Costs \(Format.money(route.totalCosts(costs))): \(Format.rate(costs.perUnit(unit), per: unit)) on every \(unit.singular) driven, empty ones included, plus each load's extras.", bodyFont, secondary), context)
            }

            if !route.skipped.isEmpty {
                cursor += 6
                paragraph(attributed("Left out", dayFont), context)
                for skipped in route.skipped {
                    paragraph(attributed("• \(skipped.reference): \(skipped.reason)", bodyFont), context)
                }
            }

            let lateStops = route.stops.enumerated().filter { $0.element.isLate }
            let unknownStops = route.stops.enumerated().filter { $0.element.hasUnknownSchedule }
            if !lateStops.isEmpty || !unknownStops.isEmpty {
                cursor += 6
                paragraph(attributed("Scheduling warnings", dayFont), context)
                for (index, stop) in lateStops {
                    paragraph(attributed("• Stop \(index), \(stop.placeName): scheduled after its deadline.", bodyFont, red), context)
                }
                for (index, stop) in unknownStops {
                    paragraph(attributed("• Stop \(index), \(stop.placeName): no arrival time — the drive to it couldn't be measured.", bodyFont, orange), context)
                }
            }

            cursor += 6
            paragraph(attributed("Miles and drive times are car estimates from Apple Maps; check truck restrictions on your own route.", smallFont, secondary), context)
        }
    }

    private static func badgeColor(_ kind: StopKind) -> UIColor {
        switch kind {
        case .start, .end: UIColor(white: 0.55, alpha: 1)
        case .pickup: UIColor(red: 0.16, green: 0.45, blue: 0.90, alpha: 1)
        case .dropoff: green
        }
    }

    /// A filename unique enough that generating a second route sheet in the
    /// same share sheet session — or two taps close together — never
    /// collides with the first.
    static func suggestedFileName(generatedAt: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = formatter.string(from: generatedAt)
        let suffix = UUID().uuidString.prefix(4)
        return "TruckRoute-\(stamp)-\(suffix).pdf"
    }
}
