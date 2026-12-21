import Foundation

/// What a fuel receipt says, as far as it could be read.
struct FuelReceipt: Equatable {
    /// Litres, converted from gallons when the receipt was in gallons.
    var litres: Double?
    var total: Double?
    /// Per gallon or per litre, as printed.
    var pricePerUnit: Double?
    var jurisdiction: String?
    var station: String?
    var date: Date?
}

/// Reads a truck stop fuel receipt's text into a fill-up.
///
/// Receipts differ by chain, but they share a shape: the station and its
/// address at the top, then a line per product with the quantity, price and
/// amount, then the totals. This finds the diesel line (not DEF, which isn't
/// taxed as fuel), the fuel total, and the state from the address. Anything
/// it can't find it leaves out, for the form to ask about.
enum FuelReceiptParser {
    static func parse(_ text: String, calendar: Calendar = .current) -> FuelReceipt {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var receipt = FuelReceipt()
        let address = location(in: lines)
        receipt.jurisdiction = address?.code
        receipt.station = station(in: lines, city: address?.city)
        receipt.date = date(in: lines)

        let fuel = fuelLine(in: lines)
        var volume = fuel?.volume
        var price = fuel?.price ?? unitPrice(in: lines)
        // The fuel's own total, then the diesel line's amount, and only then
        // the ticket's: that one includes DEF and anything from the store.
        var total = total(in: lines, tiers: [fuelTotalWords]) ?? fuel?.amount ?? total(in: lines)
        // With no unit printed, a Canadian pump sold litres.
        let isLitres = fuel?.isLitres ?? address.map { canadianProvinces.contains($0.code) } ?? false

        // Two of the three give the third.
        if volume == nil, let total, let price, price > 0 { volume = (total / price * 1000).rounded() / 1000 }
        if price == nil, let volume, let total, volume > 0 { price = (total / volume * 1000).rounded() / 1000 }
        if total == nil, let volume, let price { total = (volume * price * 100).rounded() / 100 }

        receipt.litres = volume.map { isLitres ? $0 : $0 * FuelVolume.litresPerGallon }
        receipt.pricePerUnit = price
        receipt.total = total
        return receipt
    }

    // MARK: - The fuel line

    private static let fuelWords = ["diesel", "dsl", "ulsd", "#2", "no2", "no. 2", "fuel", "unleaded", "unl", "gasoline", "gas"]
    /// Products on the same receipt that aren't road fuel.
    private static let otherWords = ["def", "exhaust fluid", "reefer", "oil", "coffee", "food", "store", "merch", "discount", "tax"]

    struct FuelLine: Equatable {
        var volume: Double?
        var price: Double?
        var amount: Double?
        /// Nil when the receipt doesn't print a unit.
        var isLitres: Bool?
    }

    private static let canadianProvinces: Set<String> = ["AB", "BC", "MB", "NB", "NL", "NS", "NT", "NU", "ON", "PE", "QC", "SK", "YT"]

    private static let volumeWithUnit = try! NSRegularExpression(
        pattern: "(\\d{1,4}(?:[.,]\\d{1,3})?)\\s*(gallons|gallon|gals|gal|g|litres|liters|litre|liter|ltr|l)\\b",
        options: .caseInsensitive
    )
    private static let decimal = try! NSRegularExpression(pattern: "(?<![\\d.])(\\d{1,5}\\.\\d{1,3})(?![\\d.])")
    private static let atPrice = try! NSRegularExpression(pattern: "@\\s*\\$?\\s*(\\d{1,2}\\.\\d{2,3})", options: .caseInsensitive)

    /// The diesel (or other road fuel) line: its quantity, price and amount.
    /// A label with the numbers on the next line, as some printers lay a
    /// table out, is read the same way.
    static func fuelLine(in lines: [String]) -> FuelLine? {
        var candidates: [FuelLine] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let isFuel = fuelWords.contains { word(word: $0, in: lower) }
            let isOther = otherWords.contains { word(word: $0, in: lower) }
            if isOther && !isFuel { continue }
            if word(word: "def", in: lower) { continue }

            var parsed = read(line)
            if isFuel, parsed.volume == nil, index + 1 < lines.count, isBareNumbers(lines[index + 1]) {
                let next = read(lines[index + 1])
                if next.volume != nil { parsed = next }
            }
            guard parsed.volume != nil else { continue }
            if isFuel { return parsed }
            candidates.append(parsed)
        }
        return candidates.first
    }

    /// A row of quantities with no product name of its own.
    private static func isBareNumbers(_ line: String) -> Bool {
        let lower = line.lowercased()
        let letters = lower.filter(\.isLetter)
        return letters.count <= 8 && line.contains(where: \.isNumber)
            && !otherWords.contains { word(word: $0, in: lower) }
    }

    private static func read(_ line: String) -> FuelLine {
        var result = FuelLine()
        let range = NSRange(line.startIndex..., in: line)
        if let match = volumeWithUnit.firstMatch(in: line, range: range),
           let numberRange = Range(match.range(at: 1), in: line),
           let unitRange = Range(match.range(at: 2), in: line),
           let value = number(line[numberRange]), value >= 1 {
            result.volume = value
            result.isLitres = line[unitRange].lowercased().hasPrefix("l")
        }
        if let match = atPrice.firstMatch(in: line, range: range),
           let priceRange = Range(match.range(at: 1), in: line) {
            result.price = number(line[priceRange])
        }

        // A table row with no units: "DSL  110.512  3.759  415.41". The
        // three-decimal numbers are the quantity (the bigger) and the price;
        // the two-decimal one is the amount.
        let numbers = decimal.matches(in: line, range: range).compactMap { match -> (value: Double, places: Int)? in
            guard let r = Range(match.range(at: 1), in: line), let value = number(line[r]) else { return nil }
            let text = line[r]
            let places = text.split(separator: ".").last?.count ?? 0
            return (value, places)
        }
        let threePlaces = numbers.filter { $0.places == 3 }.map(\.value)
        if result.volume == nil, let biggest = threePlaces.filter({ $0 >= 10 }).max() {
            result.volume = biggest
        }
        if result.price == nil, let price = threePlaces.first(where: { $0 > 0.5 && $0 < 10 && $0 != result.volume }) {
            result.price = price
        }
        if let amount = numbers.filter({ $0.places == 2 && $0.value != result.price && $0.value != result.volume }).map(\.value).max(),
           amount > (result.price ?? 0) {
            result.amount = amount
        }
        return result
    }

    /// A price per gallon or litre on a line of its own: "PRICE/GAL $3.899".
    private static func unitPrice(in lines: [String]) -> Double? {
        for line in lines {
            let lower = line.lowercased()
            guard ["price", "ppg", "ppu", "/gal", "/g", "/l", "per gal", "unit"].contains(where: lower.contains) else { continue }
            let range = NSRange(line.startIndex..., in: line)
            for match in decimal.matches(in: line, range: range) {
                if let r = Range(match.range(at: 1), in: line), let value = number(line[r]), value > 0.5, value < 10 {
                    return value
                }
            }
        }
        return nil
    }

    // MARK: - The total

    private static let money = try! NSRegularExpression(pattern: "(?<![\\d.])\\$?\\s*(\\d{1,3}(?:,\\d{3})*\\.\\d{2}|\\d+\\.\\d{2})(?![\\d])")

    /// The fuel's own total when the receipt gives one ("Fuel total",
    /// "Diesel sale"), since a DEF or a coffee on the same ticket isn't
    /// fuel; otherwise the ticket's total.
    private static let fuelTotalWords = ["fuel total", "fuel sale", "diesel total", "diesel sale", "fuel amount", "pump total", "pump sale"]
    private static let ticketTotalWords = ["total sale", "total due", "amount due", "grand total", "total", "sale amount", "amount", "sale"]

    static func total(in lines: [String], tiers: [[String]] = [fuelTotalWords, ticketTotalWords]) -> Double? {
        for word in tiers.joined() {
            for (index, line) in lines.enumerated() {
                let lower = line.lowercased()
                guard lower.contains(word) else { continue }
                if lower.contains("subtotal") || lower.contains("sub total") || lower.contains("tax") || lower.contains("def") { continue }
                var amounts = moneyAmounts(line)
                if amounts.isEmpty, index + 1 < lines.count { amounts = moneyAmounts(lines[index + 1]) }
                if let amount = amounts.last, amount > 0 { return amount }
            }
        }
        return nil
    }

    private static func moneyAmounts(_ line: String) -> [Double] {
        money.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
            Range(match.range(at: 1), in: line).flatMap { number(line[$0]) }
        }
    }

    // MARK: - Where and when

    private static let usAddress = try! NSRegularExpression(pattern: "^(?:.*?\\d+\\s+[^,]+,\\s*)?([A-Za-z .'-]+?),?\\s+([A-Z]{2})\\s+\\d{5}(?:-\\d{4})?\\b")
    private static let caAddress = try! NSRegularExpression(pattern: "^(?:.*?\\d+\\s+[^,]+,\\s*)?([A-Za-z .'-]+?),?\\s+([A-Z]{2})\\s+[A-Z]\\d[A-Z]\\s?\\d[A-Z]\\d\\b")

    /// The station's town and state or province, from its address line:
    /// "JOLIET, IL 60435" or "Woodstock, ON N4S 7W3".
    static func location(in lines: [String]) -> (city: String, code: String)? {
        for line in lines.prefix(10) {
            let range = NSRange(line.startIndex..., in: line)
            for pattern in [usAddress, caAddress] {
                guard let match = pattern.firstMatch(in: line, range: range),
                      let cityRange = Range(match.range(at: 1), in: line),
                      let codeRange = Range(match.range(at: 2), in: line) else { continue }
                let code = String(line[codeRange])
                guard Jurisdiction.names[code] != nil else { continue }
                return (titleCased(String(line[cityRange]).trimmingCharacters(in: .whitespaces)), code)
            }
        }
        return nil
    }

    private static let brands = [
        "pilot", "flying j", "love's", "loves", "travelcenters", "travel centers", "ta ", "petro", "speedway",
        "kwik trip", "sapp bros", "road ranger", "bosselman", "roady's", "ambest", "buc-ee", "circle k", "shell",
        "bp", "exxon", "mobil", "chevron", "sunoco", "marathon", "casey's", "quiktrip", "wawa", "sheetz",
        "esso", "petro-canada", "husky", "irving", "truck stop", "travel center", "travel plaza", "fuel",
    ]

    /// The chain and store number from the top of the receipt, with the town:
    /// "Pilot Travel Center #123, Joliet".
    static func station(in lines: [String], city: String?) -> String? {
        let top = lines.prefix(4)
        let branded = top.first { line in
            let lower = line.lowercased() + " "
            return brands.contains { lower.hasPrefix($0) || lower.contains(" \($0)") }
        }
        // No chain named: the top line, but only on something that reads
        // as a receipt, with an address under it.
        let name = branded ?? (city == nil ? nil : top.first { line in
            line.filter(\.isLetter).count >= 3 && !line.contains(where: \.isNumber)
        })
        guard let name else { return city }
        let cleaned = titleCased(name)
        if let city, !cleaned.lowercased().contains(city.lowercased()) {
            return "\(cleaned), \(city)"
        }
        return cleaned
    }

    private static func date(in lines: [String]) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        for line in lines {
            for match in detector.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range, in: line), let date = match.date else { continue }
                let text = line[range]
                if text.contains("/") || text.contains("-") || text.rangeOfCharacter(from: .letters) != nil && text.contains(where: \.isNumber) {
                    return date
                }
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func word(word: String, in lower: String) -> Bool {
        if word.contains(" ") || word.contains("#") || word.contains(".") { return lower.contains(word) }
        return lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .regularExpression) != nil
    }

    private static func number(_ text: Substring) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: text.contains(".") ? "" : "."))
    }

    /// "PILOT TRAVEL CENTER #123" → "Pilot Travel Center #123". Receipts
    /// print in capitals; the log reads better in ordinary case. A name
    /// already in mixed case is left as it is.
    static func titleCased(_ text: String) -> String {
        guard text == text.uppercased() else { return text }
        return text.lowercased().split(separator: " ", omittingEmptySubsequences: false).map { word in
            guard let first = word.first else { return String(word) }
            return first.uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}
