import Foundation

/// The update a broker wants at every step of a load ("check call"),
/// written out so it can go by text or email in one tap instead of a phone
/// call from the cab.
enum CheckCall {
    enum Stage: Equatable {
        /// Not rolling yet: when the truck sets off and gets there.
        case leaving(at: Date?, eta: Date?)
        /// On the way: to the pickup, or loaded and on the way to the drop.
        case enRoute(eta: Date?)
        case arrived(at: Date)
        case delivered(at: Date)
    }

    struct Details: Equatable {
        var kind: StopKind
        var place: String
        var address: String
        var loadNumber = ""
        /// How far behind its appointment or cutoff the stop is running,
        /// when it is.
        var lateBy: TimeInterval?
        var deadline: Date?
        /// When the free time at the dock runs out, once arrived.
        var detentionStartsAt: Date?
        /// The owner's business name, to sign off with.
        var signature = ""
    }

    static func message(_ stage: Stage, _ details: Details, now: Date = .now) -> String {
        let time = { (date: Date) in Format.time(date, listedUnder: now) }
        let town = TripSnapshot.shortAddress(details.address)
        let at = [details.place, town].filter { !$0.isEmpty }.joined(separator: ", ")
        let what = details.kind == .dropoff ? "delivery" : "pickup"

        var sentence: String
        switch stage {
        case .leaving(let leave, let eta):
            sentence = leave.map { "Leaving at \(time($0)) for \(what) at \(at)." } ?? "Heading out for \(what) at \(at)."
            if let eta { sentence += " ETA \(time(eta))." }
        case .enRoute(let eta):
            sentence = details.kind == .dropoff
                ? "Loaded and on the way to \(at)."
                : "On the way to \(what) at \(at)."
            if let eta { sentence += " ETA \(time(eta))." }
        case .arrived(let date):
            sentence = "Checked in at \(at) at \(time(date)) for \(what)."
            if let detention = details.detentionStartsAt {
                sentence += detention > now
                    ? " Detention starts at \(time(detention))."
                    : " On detention since \(time(detention))."
            }
        case .delivered(let date):
            sentence = "Delivered at \(at) at \(time(date)). POD to follow."
        }

        if let lateBy = details.lateBy, lateBy >= 60, let deadline = details.deadline {
            switch stage {
            case .leaving, .enRoute:
                sentence += " Running about \(Format.duration(lateBy)) behind the \(time(deadline)) appointment."
            case .arrived, .delivered:
                break
            }
        }

        var text = details.loadNumber.isEmpty ? sentence : "Load #\(details.loadNumber): \(sentence)"
        if !details.signature.trimmed.isEmpty { text += "\n— \(details.signature.trimmed)" }
        return text
    }

    static func subject(_ stage: Stage, _ details: Details) -> String {
        let load = details.loadNumber.isEmpty ? "Load" : "Load #\(details.loadNumber)"
        switch stage {
        case .leaving, .enRoute: return "\(load): update and ETA"
        case .arrived: return "\(load): checked in at \(details.place)"
        case .delivered: return "\(load): delivered"
        }
    }

    // MARK: - Links

    /// A phone number as dialable digits, a leading + kept.
    static func digits(_ phone: String) -> String? {
        let trimmed = phone.trimmed
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 7 else { return nil }
        return (trimmed.hasPrefix("+") ? "+" : "") + digits
    }

    static func callURL(_ phone: String) -> URL? {
        digits(phone).flatMap { URL(string: "tel:\($0)") }
    }

    /// Messages, with the update typed in, ready to send.
    static func textURL(_ phone: String, body: String) -> URL? {
        guard let number = digits(phone),
              let encoded = body.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) else { return nil }
        return URL(string: "sms:\(number)&body=\(encoded)")
    }

    static func emailURL(_ address: String, subject: String, body: String) -> URL? {
        let address = address.trimmed
        guard address.contains("@"), !address.contains(" ") else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return components.url
    }
}

private extension CharacterSet {
    /// What can go unescaped in a query value: not "&", "=", "+" or "?".
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+?#")
        return set
    }()
}
