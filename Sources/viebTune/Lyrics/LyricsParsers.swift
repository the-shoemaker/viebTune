import Foundation

enum LyricsParser {
    /// Parses any supported text format: TTML, LRC / enhanced LRC, LRCLIB lyricsfile YAML, or plain text.
    static func parse(_ text: String, duration: Double? = nil) -> Lyrics? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("<") && trimmed.contains("<tt") {
            return TTMLParser.parse(trimmed, duration: duration)
        }
        if trimmed.contains("\nlines:") || trimmed.hasPrefix("version:") {
            if let lyrics = LyricsfileParser.parse(trimmed, duration: duration) { return lyrics }
        }
        if trimmed.range(of: #"\[\d+:\d+(?:[.:]\d+)?\]"#, options: .regularExpression) != nil {
            let lyrics = LRCParser.parse(trimmed, duration: duration)
            if lyrics.isSynced { return lyrics }
        }
        if trimmed.range(of: #"\d\d:\d\d:\d\d,\d{3}\s*-->"#, options: .regularExpression) != nil {
            return SRTParser.parse(trimmed, duration: duration)
        }
        return Lyrics(lines: [], plain: trimmed, source: .local, sourceName: "File")
    }

    /// "1:02.5", "62.5", "00:01:02.500", "62.5s", "02:03" -> seconds.
    static func time(_ raw: Substring) -> Double? {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("ms"), let ms = Double(value.dropLast(2)) { return ms / 1000 }
        if value.hasSuffix("s") { value.removeLast() }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let number = Double(part.replacingOccurrences(of: ",", with: ".")), number.isFinite, number >= 0 else { return nil }
            total = total * 60 + number
        }
        return total
    }
}

// MARK: - LRC (incl. enhanced A2 word tags, v1:/v2: voices, [bg:] lines)

enum LRCParser {
    static func parse(_ text: String, duration: Double?) -> Lyrics {
        var lines: [LyricLine] = []
        var gaps: [Double] = []
        var offset = 0.0
        let stamp = try! NSRegularExpression(pattern: #"^\[(\d+:\d+(?:[.:]\d+)?)\]"#)
        let wordTag = try! NSRegularExpression(pattern: #"<(\d+:\d+(?:[.:]\d+)?)>"#)

        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("[offset:"), let value = Double(line.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) {
                offset = value / 1000; continue
            }
            if lower.hasPrefix("[bg:"), !lines.isEmpty {
                // Background vocals for the previous line: [bg: <00:01.00>ooh <00:01.50>yeah]
                let body = String(line.dropFirst(4).dropLast(line.hasSuffix("]") ? 1 : 0))
                let (plain, words) = enhanced(body, regex: wordTag)
                lines[lines.count - 1].background = plain.trimmingCharacters(in: .whitespaces)
                lines[lines.count - 1].backgroundWords = words
                continue
            }
            var times: [Double] = []
            while let match = stamp.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line), let fullRange = Range(match.range, in: line) {
                guard let t = LyricsParser.time(normalize(line[range])) else { break }
                times.append(t)
                line = String(line[fullRange.upperBound...])
            }
            guard !times.isEmpty else { continue }
            var voice = LyricVoice.primary
            var body = line.trimmingCharacters(in: .whitespaces)
            for (prefix, v) in [("v1:", LyricVoice.primary), ("v2:", .secondary), ("v3:", .together), ("v1000:", .together)]
            where body.lowercased().hasPrefix(prefix) {
                voice = v
                body = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            let (plain, words) = enhanced(body, regex: wordTag)
            for t in times {
                let start = max(0, t - offset)
                if plain.trimmingCharacters(in: .whitespaces).isEmpty { gaps.append(start); continue }
                let shift = start - t
                lines.append(LyricLine(id: 0, start: start, end: 0, text: plain.trimmingCharacters(in: .whitespaces),
                                       words: words.map { LyricWord(text: $0.text, start: $0.start + shift, end: $0.end > 0 ? $0.end + shift : 0) },
                                       voice: voice))
            }
        }
        let finalized = LyricsPostProcess.finalize(lines, gapMarkers: gaps, duration: duration)
        return Lyrics(lines: finalized, plain: finalized.isEmpty ? nil : finalized.map(\.text).joined(separator: "\n"),
                      source: .local, sourceName: "File")
    }

    private static func normalize(_ value: Substring) -> Substring {
        // [mm:ss:xx] (colon before hundredths) -> mm:ss.xx
        let parts = value.split(separator: ":")
        if parts.count == 3, parts[2].count <= 3, Int(parts[0]) ?? 99 < 60 && parts[0].count <= 2 && parts[1].count == 2 && parts[2].count == 2 {
            return Substring("\(parts[0]):\(parts[1]).\(parts[2])")
        }
        return value
    }

    /// Splits "<00:01.00>Hel<00:01.20>lo <00:01.50>world<00:02.00>" into text + timed words.
    static func enhanced(_ body: String, regex: NSRegularExpression) -> (String, [LyricWord]) {
        let matches = regex.matches(in: body, range: NSRange(body.startIndex..., in: body))
        guard !matches.isEmpty else { return (body, []) }
        var words: [LyricWord] = []
        var plain = ""
        let prefixRange = body.startIndex..<(Range(matches[0].range, in: body)?.lowerBound ?? body.startIndex)
        plain += body[prefixRange]
        for (i, match) in matches.enumerated() {
            guard let full = Range(match.range, in: body), let timeRange = Range(match.range(at: 1), in: body),
                  let start = LyricsParser.time(normalize(body[timeRange])) else { continue }
            let nextLower = i + 1 < matches.count ? (Range(matches[i + 1].range, in: body)?.lowerBound ?? body.endIndex) : body.endIndex
            let segment = String(body[full.upperBound..<nextLower])
            plain += segment
            if segment.isEmpty {
                // A bare closing tag ends the previous word.
                if let last = words.indices.last, words[last].end == 0 { words[last].end = start }
                continue
            }
            if let last = words.indices.last, words[last].end == 0 { words[last].end = start }
            words.append(LyricWord(text: segment, start: start, end: 0))
        }
        // Leading whitespace belongs to the previous word.
        for i in words.indices.dropFirst() where words[i].text.hasPrefix(" ") {
            let lead = words[i].text.prefix { $0 == " " }
            words[i].text.removeFirst(lead.count)
            words[i - 1].text += lead
        }
        words.removeAll { $0.text.isEmpty }
        return (plain, words)
    }
}

// MARK: - SRT

enum SRTParser {
    static func parse(_ text: String, duration: Double?) -> Lyrics {
        var lines: [LyricLine] = []
        for block in text.components(separatedBy: "\n\n") {
            let rows = block.split(separator: "\n").map(String.init)
            guard let timing = rows.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = rows[timing].components(separatedBy: "-->")
            guard parts.count == 2, let s = LyricsParser.time(Substring(parts[0])), let e = LyricsParser.time(Substring(parts[1])) else { continue }
            let body = rows[(timing + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            lines.append(LyricLine(id: 0, start: s, end: e, text: body))
        }
        let finalized = LyricsPostProcess.finalize(lines, duration: duration)
        return Lyrics(lines: finalized, plain: finalized.map(\.text).joined(separator: "\n"), source: .local, sourceName: "File")
    }
}

// MARK: - TTML (Apple Music style: ttm:agent, x-bg spans, word spans)

final class TTMLParser: NSObject, XMLParserDelegate {
    static func parse(_ text: String, duration: Double?) -> Lyrics? {
        guard let data = text.data(using: .utf8) else { return nil }
        let delegate = TTMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() || !delegate.lines.isEmpty else { return nil }
        var lines = delegate.lines
        // Voice assignment: the first person agent leads, other persons trail, groups are "together".
        var order: [String] = []
        for agent in delegate.lineAgents where !agent.isEmpty && !order.contains(agent) && delegate.agentTypes[agent] != "group" { order.append(agent) }
        for i in lines.indices {
            let agent = delegate.lineAgents[i]
            if delegate.agentTypes[agent] == "group" || agent == "v1000" { lines[i].voice = .together }
            else if let rank = order.firstIndex(of: agent), rank > 0 { lines[i].voice = .secondary }
        }
        let finalized = LyricsPostProcess.finalize(lines, duration: duration, splitBackground: false)
        guard !finalized.isEmpty else { return nil }
        return Lyrics(lines: finalized, plain: finalized.map(\.text).joined(separator: "\n"), source: .local, sourceName: "File")
    }

    private struct Frame { var isBackground: Bool; var begin: Double?; var end: Double? }

    private(set) var lines: [LyricLine] = []
    private(set) var lineAgents: [String] = []
    private(set) var agentTypes: [String: String] = [:]
    private var inParagraph = false
    private var current = LyricLine(id: 0, start: 0, end: 0, text: "")
    private var currentAgent = ""
    private var stack: [Frame] = []
    private var buffer = ""
    private var bgText = ""
    private var inMetadataBlock = 0

    private func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }
    private func attribute(_ attrs: [String: String], _ name: String) -> String? {
        attrs.first { local($0.key) == name }?.value
    }
    private var inBackground: Bool { stack.contains { $0.isBackground } }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes attrs: [String: String] = [:]) {
        let name = local(elementName)
        switch name {
        case "agent":
            if let id = attribute(attrs, "id") { agentTypes[id] = attribute(attrs, "type") ?? "person" }
        case "iTunesMetadata", "translations", "transliterations", "songwriters":
            inMetadataBlock += 1
        case "p" where inMetadataBlock == 0:
            inParagraph = true
            current = LyricLine(id: 0, start: attribute(attrs, "begin").flatMap { LyricsParser.time(Substring($0)) } ?? 0,
                                end: attribute(attrs, "end").flatMap { LyricsParser.time(Substring($0)) } ?? 0, text: "")
            currentAgent = attribute(attrs, "agent") ?? ""
            buffer = ""; bgText = ""
        case "span" where inParagraph:
            flushText()
            let isBackground = attribute(attrs, "role") == "x-bg"
            stack.append(Frame(isBackground: isBackground,
                               begin: attribute(attrs, "begin").flatMap { LyricsParser.time(Substring($0)) },
                               end: attribute(attrs, "end").flatMap { LyricsParser.time(Substring($0)) }))
        case "br" where inParagraph:
            buffer += " "
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inParagraph, inMetadataBlock == 0 else { return }
        buffer += string
    }

    /// Text between spans (usually the space separating words) is appended to the previous word.
    private func flushText() {
        guard !buffer.isEmpty else { return }
        let text = buffer.replacingOccurrences(of: "\n", with: " ")
        buffer = ""
        if inBackground {
            if !current.backgroundWords.isEmpty { current.backgroundWords[current.backgroundWords.count - 1].text += text }
            bgText += text
        } else {
            if !current.words.isEmpty { current.words[current.words.count - 1].text += text }
            current.text += text
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = local(elementName)
        switch name {
        case "iTunesMetadata", "translations", "transliterations", "songwriters":
            inMetadataBlock = max(0, inMetadataBlock - 1)
        case "span" where inParagraph:
            guard let frame = stack.popLast() else { return }
            let text = buffer.replacingOccurrences(of: "\n", with: " ")
            buffer = ""
            if frame.isBackground { break }
            let bg = frame.isBackground || inBackground
            if let begin = frame.begin, !text.isEmpty {
                let word = LyricWord(text: text, start: begin, end: frame.end ?? 0)
                if bg { current.backgroundWords.append(word); bgText += text } else { current.words.append(word); current.text += text }
            } else if !text.isEmpty {
                if bg { bgText += text } else { current.text += text }
            }
        case "p" where inParagraph:
            flushText()
            inParagraph = false
            current.text = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let bg = bgText.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "()")).trimmingCharacters(in: .whitespaces)
            if !bg.isEmpty {
                current.background = bg
                current.backgroundWords = current.backgroundWords.map {
                    var w = $0; w.text = w.text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""); return w
                }
            }
            if current.start == 0, let first = current.words.first?.start { current.start = first }
            if !current.text.isEmpty || current.background != nil {
                lines.append(current)
                lineAgents.append(currentAgent)
            }
        default: break
        }
    }
}

// MARK: - LRCLIB "lyricsfile" (YAML with per-word timings)

enum LyricsfileParser {
    static func parse(_ text: String, duration: Double?) -> Lyrics? {
        var lines: [LyricLine] = []
        var plainLines: [String] = []
        var inPlain = false
        var inLines = false
        var lastKeyTarget: (isWord: Bool, key: String)?

        for raw in text.components(separatedBy: "\n") {
            let indent = raw.prefix { $0 == " " }.count
            let content = raw.trimmingCharacters(in: .whitespaces)
            if inPlain {
                if indent >= 2 || content.isEmpty { plainLines.append(String(raw.dropFirst(min(indent, 2)))); continue }
                inPlain = false
            }
            let isItem = content.hasPrefix("- ")
            if indent == 0 && !(isItem && inLines) {
                inLines = content == "lines:"
                if content.hasPrefix("plain:") { inPlain = content.hasSuffix("|") || content.hasSuffix("|-") || content.hasSuffix("|+") }
                lastKeyTarget = nil
                continue
            }
            guard inLines else { continue }
            var isWord: Bool
            var body = content
            if isItem {
                body = String(content.dropFirst(2))
                if indent == 0 {
                    isWord = false
                    lines.append(LyricLine(id: 0, start: 0, end: 0, text: ""))
                } else {
                    isWord = true
                    if lines.isEmpty { continue }
                    lines[lines.count - 1].words.append(LyricWord(text: "", start: 0, end: 0))
                }
            } else {
                isWord = indent >= 4
            }
            guard let colon = keyColon(body) else {
                // Folded continuation of a long scalar.
                if let target = lastKeyTarget, target.key == "text", !lines.isEmpty {
                    let extra = " " + scalar(body)
                    if target.isWord, !lines[lines.count - 1].words.isEmpty { lines[lines.count - 1].words[lines[lines.count - 1].words.count - 1].text += extra }
                    else { lines[lines.count - 1].text += extra }
                }
                continue
            }
            let key = String(body[..<colon])
            let value = scalar(String(body[body.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            guard !lines.isEmpty else { continue }
            let li = lines.count - 1
            if isWord, !lines[li].words.isEmpty {
                let wi = lines[li].words.count - 1
                switch key {
                case "text": lines[li].words[wi].text = value
                case "start_ms": lines[li].words[wi].start = (Double(value) ?? 0) / 1000
                case "end_ms": lines[li].words[wi].end = (Double(value) ?? 0) / 1000
                default: break
                }
            } else if !isWord || lines[li].words.isEmpty {
                switch key {
                case "text": lines[li].text = value
                case "start_ms": lines[li].start = (Double(value) ?? 0) / 1000
                case "end_ms": lines[li].end = (Double(value) ?? 0) / 1000
                default: break
                }
            }
            lastKeyTarget = (isWord, key)
        }
        // A list item starting with "- text:" at indent 0 is how the dumper writes lines.
        lines = lines.map { line in
            var l = line
            l.text = l.text.trimmingCharacters(in: .whitespaces)
            // Normalise word spacing: make sure words concatenate to the line text.
            if !l.words.isEmpty, l.words.map(\.text).joined().trimmingCharacters(in: .whitespaces).isEmpty { l.words = [] }
            return l
        }
        let finalized = LyricsPostProcess.finalize(lines, duration: duration)
        let plain = plainLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalized.isEmpty || !plain.isEmpty else { return nil }
        return Lyrics(lines: finalized, plain: plain.isEmpty ? finalized.map(\.text).joined(separator: "\n") : plain)
    }

    /// The colon that separates a key from its value (not one inside a quoted value).
    private static func keyColon(_ body: String) -> String.Index? {
        guard let first = body.first, first != "'", first != "\"" else { return nil }
        guard let colon = body.firstIndex(of: ":") else { return nil }
        let key = body[..<colon]
        guard key.allSatisfy({ $0.isLetter || $0 == "_" }), !key.isEmpty else { return nil }
        let after = body.index(after: colon)
        guard after == body.endIndex || body[after] == " " else { return nil }
        return colon
    }

    private static func scalar(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            let inner = String(value.dropFirst().dropLast())
            if let data = ("\"" + inner + "\"").data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) { return decoded }
            return inner.replacingOccurrences(of: "\\\"", with: "\"")
        }
        if value.hasPrefix("'") { return String(value.dropFirst()).replacingOccurrences(of: "''", with: "'") }
        if value.hasPrefix("\"") { return String(value.dropFirst()) }
        if value.hasSuffix("'") || value.hasSuffix("\"") { return String(value.dropLast()) }
        return value
    }
}
