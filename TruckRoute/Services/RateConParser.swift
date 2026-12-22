import Foundation

/// What a rate confirmation says, as far as it could be read.
struct RateConfirmation: Equatable {
    var broker: String?
    /// The broker's phone and email: for check calls, and the email for
    /// the invoice, a billing address when the page gives one.
    var brokerPhone: String?
    var brokerEmail: String?
    var loadNumber: String?
    var rate: Double?
    var pickup = Stop()
    var delivery = Stop()

    struct Stop: Equatable {
        /// The company at the stop: "Prairie Foods DC".
        var name: String?
        var address: String?
        /// When the stop opens, or the appointment.
        var date: Date?
        /// When it closes, if the paperwork gives a window.
        var windowEnd: Date?
    }
}

/// Reads a rate confirmation's text — from a PDF, or recognised off a photo
/// — into a load.
///
/// Rate confirmations come in every layout there is, so this doesn't look
/// for any one of them. It finds the addresses and dates in the text, then
/// decides which belong to the pickup and which to the delivery by the
/// nearest heading above them ("Shipper", "Pick up", "Consignee",
/// "Delivery"...). The rate is the dollar amount on a line that calls itself
/// the total or the rate. Anything it isn't sure of it leaves out: an empty
/// field is a prompt to look, where a wrong one gets saved.
enum RateConParser {
    static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> RateConfirmation {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var result = RateConfirmation()
        result.loadNumber = loadNumber(in: lines)
        result.rate = rate(in: lines)
        result.broker = broker(in: lines)

        let sections = sections(in: lines)
        let firstSection = sections.first?.line ?? lines.count
        result.brokerEmail = brokerEmail(in: lines, before: firstSection)
        result.brokerPhone = brokerPhone(in: lines, before: firstSection)
        let addresses = addresses(in: lines)
        let dates = dates(in: lines, now: now, calendar: calendar)

        // Each address goes to the section it sits in. With no headings at
        // all, the first address is where the load starts and the last is
        // where it ends.
        var pickupAddress: Found<String>?
        var deliveryAddress: Found<String>?
        for address in addresses {
            switch section(at: address.line, in: sections) {
            case .pickup?: if pickupAddress == nil { pickupAddress = address }
            case .delivery?: if deliveryAddress == nil { deliveryAddress = address }
            case nil: break
            }
        }
        if pickupAddress == nil && deliveryAddress == nil && addresses.count >= 2 {
            pickupAddress = addresses.first
            deliveryAddress = addresses.last
        }

        for (role, found) in [(Section.pickup, pickupAddress), (.delivery, deliveryAddress)] {
            guard let found else { continue }
            var stop = RateConfirmation.Stop()
            stop.address = found.value
            stop.name = name(before: found.line, in: lines, sections: sections)
            // The stop's time: the first date in its section, or failing
            // that the first after its address.
            let sectionStart = sections.last { $0.line <= found.line && $0.section == role }?.line ?? found.line
            let sectionEnd = sections.first { $0.line > sectionStart && $0.section != role }?.line ?? lines.count
            if let date = dates.first(where: { $0.line >= sectionStart && $0.line < sectionEnd }) {
                stop.date = date.value.start
                stop.windowEnd = date.value.end
            }
            if role == .pickup { result.pickup = stop } else { result.delivery = stop }
        }

        // Dates with no sections to go by: first is the pickup, last the drop.
        if sections.isEmpty, dates.count >= 2 {
            if result.pickup.address != nil, result.pickup.date == nil {
                result.pickup.date = dates.first?.value.start
                result.pickup.windowEnd = dates.first?.value.end
            }
            if result.delivery.address != nil, result.delivery.date == nil {
                result.delivery.date = dates.last?.value.start
                result.delivery.windowEnd = dates.last?.value.end
            }
        }
        return result
    }

    // MARK: - Sections

    enum Section: Equatable { case pickup, delivery }

    private struct Heading { let line: Int; let section: Section }
    private struct Found<Value> { let line: Int; let value: Value }

    private static let pickupWords = ["pick up", "pickup", "pick-up", "shipper", "origin", "load at", "loading", "ship from"]
    private static let deliveryWords = ["delivery", "deliveries", "deliver to", "consignee", "receiver", "destination", "drop off", "drop-off", "dropoff", "unload", "unloading", "ship to"]
    /// Too short to trust anywhere but at the start of a line.
    private static let pickupAbbreviations = ["pu"]
    private static let deliveryAbbreviations = ["so", "del"]

    /// Lines that start a pickup or delivery part of the page. A heading is
    /// short, or ends in a colon, or starts with the word; a sentence that
    /// happens to mention a delivery isn't one.
    private static func sections(in lines: [String]) -> [Heading] {
        var headings: [Heading] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let looksLikeHeading = line.count <= 40 || line.contains(":")
            guard looksLikeHeading else { continue }
            let pickupHit = hit(pickupWords, abbreviations: pickupAbbreviations, in: lower)
            let deliveryHit = hit(deliveryWords, abbreviations: deliveryAbbreviations, in: lower)
            // "Pickup and delivery" in a title says nothing about this line.
            if let pickupHit, deliveryHit == nil, !lower.contains("number") || pickupHit == "shipper" {
                headings.append(Heading(line: index, section: .pickup))
            } else if deliveryHit != nil, pickupHit == nil, !lower.contains("number") {
                headings.append(Heading(line: index, section: .delivery))
            }
        }
        return headings
    }

    /// The first of the words the line has as a whole word, so "Original
    /// BOL" isn't an origin; abbreviations only where the line starts.
    private static func hit(_ words: [String], abbreviations: [String], in lower: String) -> String? {
        words.first { hasWord($0, in: lower) }
            ?? abbreviations.first { lower.hasPrefix($0) && hasWord($0, in: String(lower.prefix($0.count + 1))) }
    }

    private static func hasWord(_ word: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: word, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if !(before?.isLetter ?? false), !(after?.isLetter ?? false) { return true }
            searchStart = range.upperBound
        }
        return false
    }

    private static func section(at line: Int, in headings: [Heading]) -> Section? {
        headings.last { $0.line <= line }?.section
    }

    // MARK: - Fields

    private static let numberLabels = [
        "load", "order", "pro", "confirmation", "conf", "shipment", "trip", "reference", "ref", "bol",
    ]

    /// The load number: the value after a label like "Load #", "Order No."
    /// or "PRO". Labels earlier in the list win, so "Load #" beats "BOL".
    static func loadNumber(in lines: [String]) -> String? {
        for label in numberLabels {
            let pattern = "(?i)\\b\(label)\\s*(?:#|no\\.?|number|num|id)\\s*[:#]?\\s*([A-Z0-9][A-Z0-9-]{2,})"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for line in lines {
                let range = NSRange(line.startIndex..., in: line)
                guard let match = regex.firstMatch(in: line, range: range),
                      let value = Range(match.range(at: 1), in: line) else { continue }
                let number = String(line[value])
                // A number, not a word that happened to follow the label.
                if number.contains(where: \.isNumber) { return number }
            }
        }
        return nil
    }

    private static let moneyPattern = try! NSRegularExpression(
        pattern: "(?:USD|US\\$|\\$)\\s*([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{2})?|[0-9]+(?:\\.[0-9]{2})?)"
    )

    static func amounts(in line: String) -> [Double] {
        moneyPattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
            Range(match.range(at: 1), in: line).flatMap { Double(line[$0].replacingOccurrences(of: ",", with: "")) }
        }
    }

    /// What the load pays: the dollar amount on the line that calls itself
    /// the total, failing that the rate or line haul, failing that the
    /// largest dollar amount on the page. A line's amount can sit on the line
    /// below its label in a table, so that's looked at too.
    static func rate(in lines: [String]) -> Double? {
        let tiers: [[String]] = [
            ["total carrier pay", "total rate", "total pay", "total due", "carrier total", "total amount", "total"],
            ["agreed rate", "carrier rate", "flat rate", "line haul", "linehaul", "rate", "carrier pay", "amount"],
        ]
        for words in tiers {
            var best: Double?
            for (index, line) in lines.enumerated() {
                let lower = line.lowercased()
                guard words.contains(where: { lower.contains($0) }) else { continue }
                // Not a per-mile figure or a fuel line.
                if lower.contains("per mile") || lower.contains("/mi") || lower.contains("fuel") { continue }
                var found = amounts(in: line)
                if found.isEmpty, index + 1 < lines.count { found = amounts(in: lines[index + 1]) }
                if let amount = found.max() { best = max(best ?? 0, amount) }
            }
            if let best, best > 0 { return best }
        }
        return lines.flatMap(amounts).max()
    }

    private static let companyWords = ["logistics", "brokerage", "freight", "transport", "llc", "inc", "corp", "shipping", "carriers", "express", "solutions"]

    /// The broker: a company name near the top of the page, where their
    /// logo and letterhead go.
    static func broker(in lines: [String]) -> String? {
        for line in lines.prefix(12) where line.count >= 4 && line.count <= 50 {
            let lower = line.lowercased()
            guard companyWords.contains(where: { lower.contains($0) }) else { continue }
            if lower.contains("carrier:") || lower.contains("bill to") { continue }
            return line.trimmingCharacters(in: CharacterSet(charactersIn: ":-• "))
        }
        return nil
    }

    // MARK: - Contact

    private static let emailPattern = try! NSRegularExpression(
        pattern: "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: .caseInsensitive
    )

    /// Where invoices go if the page says ("Send invoices to
    /// billing@..."), otherwise the first address in the broker's part at
    /// the top, before the stops, otherwise any on a line about the broker.
    static func brokerEmail(in lines: [String], before firstSection: Int) -> String? {
        func emails(_ line: String) -> [String] {
            emailPattern.matches(in: line, range: NSRange(line.startIndex..., in: line))
                .compactMap { Range($0.range, in: line).map { String(line[$0]).lowercased() } }
        }
        let billingWords = ["invoice", "billing", "accounting", "payable", "pod", "paperwork"]
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            if billingWords.contains(where: lower.contains) {
                if let email = emails(line).first { return email }
                if index + 1 < lines.count, let email = emails(lines[index + 1]).first { return email }
            }
            if let email = emails(line).first, ["ap@", "billing@", "invoices@", "invoice@", "accounting@"].contains(where: email.hasPrefix) {
                return email
            }
        }
        for line in lines.prefix(firstSection) {
            let lower = line.lowercased()
            if lower.contains("carrier") { continue }
            if let email = emails(line).first { return email }
        }
        let brokerWords = ["broker", "agent", "dispatch", "contact", "rep"]
        return lines.first { line in brokerWords.contains(where: line.lowercased().contains) && !emails(line).isEmpty }
            .flatMap { emails($0).first }
    }

    /// The broker's phone: the first in their part at the top of the page,
    /// before the stops (whose numbers are the shipper's and receiver's), or
    /// on a line about the broker.
    static func brokerPhone(in lines: [String], before firstSection: Int) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue) else { return nil }
        func phones(_ line: String) -> [String] {
            detector.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
                guard let number = match.phoneNumber, number.filter(\.isNumber).count >= 10 else { return nil }
                return number
            }
        }
        for line in lines.prefix(firstSection) {
            let lower = line.lowercased()
            if lower.contains("carrier") || lower.contains("fax") || lower.contains("mc#") || lower.contains("mc #") { continue }
            if let phone = phones(line).first { return phone }
        }
        let brokerWords = ["broker", "agent", "dispatch", "contact", "rep:", "after hours"]
        for line in lines {
            let lower = line.lowercased()
            guard brokerWords.contains(where: lower.contains), !lower.contains("fax") else { continue }
            if let phone = phones(line).first { return phone }
        }
        return nil
    }

    // MARK: - Addresses and dates

    private static func addresses(in lines: [String]) -> [Found<String>] {
        let text = lines.joined(separator: "\n")
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) else { return [] }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let line = text[..<range.lowerBound].filter { $0 == "\n" }.count
            let address = formatted(match.addressComponents) ?? String(text[range])
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            // A city on its own ("Dallas, TX") isn't somewhere to drive to.
            guard address.contains(where: \.isNumber) else { return nil }
            return Found(line: line, value: address)
        }
    }

    private static func formatted(_ components: [NSTextCheckingKey: String]?) -> String? {
        guard let components, let street = components[.street] else { return nil }
        let cityState = [components[.city], [components[.state], components[.zip]].compactMap { $0 }.joined(separator: " ")]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return [street.replacingOccurrences(of: "\n", with: ", "), cityState].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The company at a stop: the line above its address, unless that line
    /// is the heading itself, in which case whatever follows the heading's
    /// colon ("Shipper: Prairie Foods DC").
    private static func name(before line: Int, in lines: [String], sections: [Heading]) -> String? {
        var index = line - 1
        while index >= 0 {
            let candidate = lines[index]
            if candidate.isEmpty { index -= 1; continue }
            if sections.contains(where: { $0.line == index }) {
                if let colon = candidate.firstIndex(of: ":") {
                    let rest = candidate[candidate.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if isName(rest) { return rest }
                }
                return nil
            }
            return isName(candidate) ? candidate : nil
        }
        return nil
    }

    private static func isName(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter).count
        return text.count >= 3 && text.count <= 60 && letters * 2 >= text.count
            && amounts(in: text).isEmpty
    }

    private struct DateRange { let start: Date; let end: Date? }

    private static let timeRange = try! NSRegularExpression(
        pattern: "(\\d{1,2}):?(\\d{2})\\s*(am|pm|a|p)?\\s*(?:-|–|to)\\s*(\\d{1,2}):?(\\d{2})\\s*(am|pm|a|p)?",
        options: .caseInsensitive
    )

    /// Every date with a day in it, and the end of a window when the same
    /// line gives one ("12/15/2026 08:00 - 10:00").
    private static func dates(in lines: [String], now: Date, calendar: Calendar) -> [Found<DateRange>] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        var found: [Found<DateRange>] = []
        for (index, line) in lines.enumerated() {
            let matches = detector.matches(in: line, range: NSRange(line.startIndex..., in: line))
            // A bare time ("08:00") isn't a day; it needs a date with it.
            let dated = matches.filter { match in
                guard let range = Range(match.range, in: line) else { return false }
                let text = line[range]
                return text.contains("/") || text.contains("-") && text.filter(\.isNumber).count >= 4
                    || text.rangeOfCharacter(from: .letters) != nil && text.contains(where: \.isNumber)
            }
            guard let first = dated.first, var start = first.date, let firstRange = Range(first.range, in: line) else { continue }
            var end = first.duration > 0 ? start.addingTimeInterval(first.duration) : nil
            // A day with no time on it reads as noon; the working day's start
            // is the better guess, and the form shows it for checking.
            let firstText = line[firstRange].lowercased()
            if !firstText.contains(":"), !firstText.contains("am"), !firstText.contains("pm") {
                start = calendar.date(bySettingHour: RouteScheduler.defaultDayStartHour, minute: 0, second: 0, of: start) ?? start
            }

            if let window = timeRange.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                func time(_ hourGroup: Int, _ minuteGroup: Int, _ meridiemGroup: Int) -> DateComponents? {
                    guard let hourRange = Range(window.range(at: hourGroup), in: line),
                          let minuteRange = Range(window.range(at: minuteGroup), in: line),
                          var hour = Int(line[hourRange]), let minute = Int(line[minuteRange]) else { return nil }
                    if let meridiemRange = Range(window.range(at: meridiemGroup), in: line) {
                        let meridiem = line[meridiemRange].lowercased()
                        if meridiem.hasPrefix("p"), hour < 12 { hour += 12 }
                        if meridiem.hasPrefix("a"), hour == 12 { hour = 0 }
                    }
                    return DateComponents(hour: hour, minute: minute)
                }
                let day = calendar.startOfDay(for: start)
                if let opens = time(1, 2, 3), let opensDate = calendar.date(byAdding: opens, to: day) {
                    start = opensDate
                }
                if let closes = time(4, 5, 6), let closesDate = calendar.date(byAdding: closes, to: day), closesDate > start {
                    end = closesDate
                }
            }
            found.append(Found(line: index, value: DateRange(start: start, end: end)))
        }
        return found
    }
}
