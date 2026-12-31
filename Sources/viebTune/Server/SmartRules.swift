import Foundation

/// What makes a playlist fill itself: which songs fit, in which order, and how many at most.
struct SmartRules: Codable, Hashable, Sendable {
    var filter = PartFilter()
    var order = Sorting(.added)
    /// Nil: all of them.
    var limit: Int?

    /// A server that can't do this by itself, or not with these rules. The app then keeps the list up to date.
    struct NotHere: Error {}

    init(filter: PartFilter = PartFilter(), order: Sorting = Sorting(.added), limit: Int? = nil) { self.filter = filter; self.order = order; self.limit = limit }

    private enum Key: String, CodingKey { case filter, order, limit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        filter = PartFilter(rawValue: try c.decode(String.self, forKey: .filter)) ?? PartFilter()
        order = Sorting(rawValue: try c.decode(String.self, forKey: .order)) ?? Sorting(.added)
        limit = try c.decodeIfPresent(Int.self, forKey: .limit)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(filter.rawValue, forKey: .filter); try c.encode(order.rawValue, forKey: .order); try c.encodeIfPresent(limit, forKey: .limit)
    }

    /// The orders both the app and a server know.
    static let orders: [SortOrder] = [.artist, .title, .album, .year, .added, .played, .plays, .rating, .length, .random]
    static let limits = [25, 50, 100, 200, 500]
}

/// The rules in Plex's own words, and back. Checked against a real server: only what gives the same songs there as here is written down,
/// for everything else there's `SmartRules.NotHere`.
enum PlexRules {
    /// Songs of a library: `track.viewCount>>=3&push=1&artist.title=a&or=1&track.originalTitle=a&pop=1`
    private indirect enum Term: Equatable {
        case leaf(String, String), all([Term]), any([Term])

        var written: [(String, String)] {
            switch self {
            case .leaf(let key, let value): return [(key, value)]
            case .all(let terms): return terms.count == 1 ? terms[0].written : [("push", "1")] + terms.flatMap(\.written) + [("pop", "1")]
            case .any(let terms):
                guard terms.count > 1 else { return terms.first?.written ?? [] }
                return [("push", "1")] + terms.enumerated().flatMap { ($0 > 0 ? [("or", "1")] : []) + $1.written } + [("pop", "1")]
            }
        }
    }

    // MARK: To the server

    private static let lossless = ["flac", "alac", "ape", "pcm", "wavpack", "tta"]
    /// What the app calls a format, as far as that's one codec there.
    private static let codecs = ["AAC": "aac", "ALAC": "alac", "APE": "ape", "FLAC": "flac", "MP3": "mp3", "OPUS": "opus", "VORBIS": "vorbis"]

    private static let orders: [SortOrder: (up: String, down: String)] = [
        .title: ("titleSort", "titleSort:desc"),
        .artist: ("artist.titleSort,album.titleSort,album.year,track.absoluteIndex,track.index,track.titleSort,track.id", "artist.titleSort:desc,album.titleSort,album.year,track.absoluteIndex,track.index,track.titleSort,track.id"),
        .album: ("album.titleSort,track.absoluteIndex,track.index", "album.titleSort:desc,track.absoluteIndex,track.index"),
        .year: ("album.originallyAvailableAt:desc,album.titleSort,track.absoluteIndex,track.index", "album.originallyAvailableAt,album.titleSort,track.absoluteIndex,track.index"),
        .added: ("addedAt:desc", "addedAt"), .played: ("lastViewedAt:desc", "lastViewedAt"), .plays: ("viewCount:desc", "viewCount"),
        .rating: ("userRating:desc", "userRating"), .length: ("duration", "duration:desc"), .random: ("random", "random"),
    ]

    /// `genres`: their ids by name. Nil if the server can't do all of it.
    static func write(_ rules: SmartRules, genres: [String: String]) -> [(String, String)]? {
        var terms: [Term] = []
        for (group, values) in rules.filter.picks.sorted(by: { $0.key < $1.key }) {
            guard let term = pick(group, values, genres) else { return nil }
            terms.append(term)
        }
        var asked: [Term] = []
        for rule in rules.filter.rules where rule.isReady {
            guard let term = self.term(rule, genres) else { return nil }
            asked.append(term)
        }
        if rules.filter.anyRule, asked.count > 1 { terms.append(.any(asked)) } else { terms += asked }
        guard !terms.isEmpty, let order = orders[rules.order.order] else { return nil }
        return terms.flatMap(\.written) + [("sort", rules.order.reversed ? order.down : order.up)] + (rules.limit.map { [("limit", String($0))] } ?? [])
    }

    /// Whether a Plex server can do all of it.
    static func knows(_ rules: SmartRules) -> Bool {
        let names = rules.filter["genre"].union(rules.filter.rules.filter { $0.field == "genre" }.flatMap(\.values))
        return write(rules, genres: Dictionary(uniqueKeysWithValues: names.map { ($0, "1") })) != nil
    }

    private static func tags(_ names: some Collection<String>, _ genres: [String: String]) -> String? {
        let ids = names.sorted().compactMap { genres[$0] }
        return ids.count == names.count ? ids.joined(separator: ",") : nil
    }

    private static func pick(_ group: String, _ values: Set<String>, _ genres: [String: String]) -> Term? {
        guard let value = values.first else { return nil }
        switch group {
        case "status" where values.count == 1: return .leaf(value == "played" ? "track.viewCount>>" : "track.viewCount", "0")
        case "stars" where values.count == 1:
            if value == "unrated" { return .leaf("track.userRating", "-1") }
            return value == "rated" ? .leaf("track.userRating>>", "0") : Int(value).map { .leaf("track.userRating>>", String($0 * 2 - 1)) }
        case "genre": return tags(values, genres).map { .leaf("album.genre", $0) }
        case "decade": return .leaf("album.decade", values.sorted().joined(separator: ","))
        case "quality" where values.count == 1: return .leaf(value == "lossless" ? "track.audioCodec" : "track.audioCodec!", lossless.joined(separator: ","))
        default: return nil
        }
    }

    private static func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    private static func term(_ rule: PartFilterRule, _ genres: [String: String]) -> Term? {
        /// A whole number, compared with "more than" and "less than".
        func number(_ key: String, _ times: Double = 1) -> Term? {
            let n = (rule.number * times).rounded()
            guard abs(n) < 1e12 else { return nil }
            switch rule.test {
            case .atLeast: return .leaf(key + ">>", String(Int(n) - 1))
            case .atMost: return .leaf(key + "<<", String(Int(n) + 1))
            case .exactly: return times > 100 ? nil : .leaf(key, String(Int(n)))
            default: return nil
            }
        }
        func date(_ key: String) -> Term? {
            let span = switch rule.span { case .days: "d"; case .weeks: "w"; case .months: "mon"; case .years: "y" }
            return .leaf(key + (rule.test == .within ? ">>" : "<<"), "-\(Int(rule.number))\(span)")
        }
        /// Every word has to be in it, in any order. Not in it: at least one of them is missing.
        func text(_ key: String) -> Term {
            let words = words(rule.text)
            return rule.test == .contains ? .all(words.map { .leaf(key, $0) }) : .any(words.map { .leaf(key + "!", $0) })
        }
        switch rule.field {
        case "title": return text("track.title")
        case "album": return text("album.title")
        // The song's own performer, or the album's.
        case "artist": let both = [text("artist.title"), text("track.originalTitle")]; return rule.test == .contains ? .any(both) : .all(both)
        case "genre": return tags(rule.values, genres).map { .leaf(rule.test == .any ? "album.genre" : "album.genre!", $0) }
        case "year": return number("album.year")
        case "length": return number("track.duration", 60_000)
        // "At least 0" lets everything through. There are no words for that.
        case "plays": return rule.test == .atLeast && rule.number < 1 ? nil : number("track.viewCount")
        case "rating": return number("track.userRating", 2)
        case "played": return date("track.lastViewedAt")
        case "added": return date("track.addedAt")
        case "format":
            let codecs = rule.values.sorted().compactMap { codecs[$0] }
            return codecs.count == rule.values.count ? .leaf(rule.test == .any ? "track.audioCodec" : "track.audioCodec!", codecs.joined(separator: ",")) : nil
        default: return nil
        }
    }

    // MARK: And back

    /// `query`: what stands behind "all?" in a smart playlist's address. Nil if it holds anything the app has no words for: then somebody made it elsewhere.
    static func read(_ query: String, genres: [String: String]) -> SmartRules? {
        let names = Dictionary(genres.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var rules = SmartRules(order: Sorting(.title)), left: [(String, String)] = []
        for part in query.split(separator: "&") {
            // "track.viewCount>>=3": the last sign belongs to the value.
            guard let cut = part.firstIndex(of: "=") else { return nil }
            let key = String(part[..<cut]).removingPercentEncoding ?? "", value = String(part[part.index(after: cut)...]).removingPercentEncoding ?? ""
            switch key {
            case "type": if value != "10" { return nil }
            case "limit": guard let n = Int(value) else { return nil }; rules.limit = n
            case "sort":
                let plain = value.replacingOccurrences(of: "track.titleSort:", with: "titleSort:")
                func bare(_ s: String) -> String { s.split(separator: ",").map { $0.hasPrefix("track.") ? String($0.dropFirst(6)) : String($0) }.joined(separator: ",") }
                guard let known = orders.first(where: { bare($0.value.up) == bare(plain) || bare($0.value.down) == bare(plain) }) else { return nil }
                rules.order = Sorting(known.key, reversed: bare(known.value.up) != bare(plain))
            case "includeMeta", "includeAdvanced", "includeCollections", "includeExternalMedia", "sourceType": break
            default: left.append((key, value))
            }
        }
        var at = 0
        func terms() -> Term? {
            // What stands between "push" and "pop", split where it says "or".
            var parts: [[Term]] = [[]]
            while at < left.count {
                let (key, value) = left[at]; at += 1
                switch key {
                case "push": guard let inner = terms() else { return nil }; parts[parts.count - 1].append(inner)
                case "pop": return joined(parts)
                case "or": parts.append([])
                case "and": break
                default: parts[parts.count - 1].append(.leaf(key, value))
                }
            }
            return joined(parts)
        }
        func joined(_ parts: [[Term]]) -> Term? {
            guard !parts.contains(where: \.isEmpty) else { return nil }
            let each = parts.map { $0.count == 1 ? $0[0] : .all($0) }
            return each.count == 1 ? each[0] : .any(each)
        }
        guard !left.isEmpty, let whole = terms(), at == left.count else { return nil }
        // One term alone may itself be several words that belong together.
        let top: [Term] = if case .all(let many) = whole, rule(whole, names) == nil { many } else { [whole] }
        for term in top {
            if case .leaf(let key, let value) = term, let (group, values) = pick(key, value, names), rules.filter[group].isEmpty { rules.filter[group] = values }
            else if let rule = rule(term, names) { rules.filter.rules.append(rule) }
            // "One is enough" is only there once, for all rules together.
            else if case .any(let many) = term, rules.filter.rules.isEmpty, top.last == term {
                for one in many { guard let rule = rule(one, names) else { return nil }; rules.filter.rules.append(rule) }
                rules.filter.anyRule = true
            } else { return nil }
        }
        return rules
    }

    private static func pick(_ key: String, _ value: String, _ names: [String: String]) -> (String, Set<String>)? {
        switch (key, value) {
        case ("track.viewCount", "0"), ("track.unwatched", "1"): return ("status", ["unplayed"])
        case ("track.viewCount>>", "0"), ("track.viewCount!", "0"): return ("status", ["played"])
        case ("track.userRating", "-1"): return ("stars", ["unrated"])
        case ("track.userRating>>", "0"), ("track.userRating!", "-1"): return ("stars", ["rated"])
        case ("track.userRating>>", "5"): return ("stars", ["3"])
        case ("track.userRating>>", "7"): return ("stars", ["4"])
        case ("track.userRating>>", "9"): return ("stars", ["5"])
        case ("album.genre", _):
            let all = value.split(separator: ",").compactMap { names[String($0)] }
            return all.count == value.split(separator: ",").count ? ("genre", Set(all)) : nil
        case ("album.decade", _): return ("decade", Set(value.split(separator: ",").map(String.init)))
        case ("track.audioCodec", lossless.joined(separator: ",")): return ("quality", ["lossless"])
        case ("track.audioCodec!", lossless.joined(separator: ",")): return ("quality", ["lossy"])
        default: return nil
        }
    }

    private static func rule(_ term: Term, _ names: [String: String]) -> PartFilterRule? {
        /// The words of a text, if that's all it is.
        func text(_ term: Term, _ key: String) -> (String, PartFilterRule.Test)? {
            let isAll: Bool, terms: [Term]
            switch term { case .leaf: (isAll, terms) = (true, [term]); case .all(let t): (isAll, terms) = (true, t); case .any(let t): (isAll, terms) = (false, t) }
            var words: [String] = [], keys = Set<String>()
            for case .leaf(let k, let v) in terms { words.append(v); keys.insert(k) }
            guard words.count == terms.count, keys.count == 1, let used = keys.first else { return nil }
            if used == key, isAll { return (words.joined(separator: " "), .contains) }
            return used == key + "!" && (!isAll || words.count == 1) ? (words.joined(separator: " "), .lacks) : nil
        }
        for (field, key) in [("title", "track.title"), ("album", "album.title"), ("artist", "artist.title")] {
            if let (text, test) = text(term, key) { return PartFilterRule(field, test, text: text) }
        }
        switch term {
        case .any(let two) where two.count == 2:
            if let a = text(two[0], "artist.title"), let b = text(two[1], "track.originalTitle"), a == b, a.1 == .contains { return PartFilterRule("artist", .contains, text: a.0) }
            return nil
        case .all(let two) where two.count == 2:
            if let a = text(two[0], "artist.title"), let b = text(two[1], "track.originalTitle"), a == b, a.1 == .lacks { return PartFilterRule("artist", .lacks, text: a.0) }
            return nil
        case .any, .all: return nil
        case .leaf(let key, let value):
            let sign = key.hasSuffix(">>") ? ">>" : key.hasSuffix("<<") ? "<<" : key.hasSuffix("!") ? "!" : "", name = String(key.dropLast(sign.count))
            func number(_ field: String, _ times: Double = 1) -> PartFilterRule? {
                guard let n = Double(value) else { return nil }
                switch sign {
                case ">>": return PartFilterRule(field, .atLeast, number: (n + 1) / times)
                case "<<": return PartFilterRule(field, .atMost, number: (n - 1) / times)
                case "": return PartFilterRule(field, .exactly, number: n / times)
                default: return nil
                }
            }
            func date(_ field: String) -> PartFilterRule? {
                guard value.hasPrefix("-"), sign == ">>" || sign == "<<", let n = Double(value.dropFirst().prefix { $0.isNumber }) else { return nil }
                let span: PartFilterRule.Span
                switch value.drop(while: { !$0.isLetter }) { case "d": span = .days; case "w": span = .weeks; case "mon": span = .months; case "y": span = .years; default: return nil }
                return PartFilterRule(field, sign == ">>" ? .within : .before, number: n, span: span)
            }
            switch name {
            case "album.genre":
                let ids = value.split(separator: ","), all = ids.compactMap { names[String($0)] }
                return all.count == ids.count && (sign == "" || sign == "!") ? PartFilterRule("genre", sign == "" ? .any : .none, values: Set(all)) : nil
            case "album.year": return number("year")
            case "track.duration": return sign == "" ? nil : number("length", 60_000)
            case "track.viewCount": return number("plays")
            case "track.userRating": return value == "-1" ? nil : number("rating", 2)
            case "track.lastViewedAt": return date("played")
            case "track.addedAt": return date("added")
            case "track.audioCodec":
                let all = value.split(separator: ",").map(String.init), known = all.compactMap { codec in codecs.first { $0.value == codec }?.key }
                return known.count == all.count && (sign == "" || sign == "!") ? PartFilterRule("format", sign == "" ? .any : .none, values: Set(known)) : nil
            default: return nil
            }
        }
    }
}
