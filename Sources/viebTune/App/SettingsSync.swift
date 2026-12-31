import CryptoKit
import SwiftUI

/// The same settings, playlist folders and pins on every device, kept by your own media servers and nobody else. Jellyfin has a place for apps to do that;
/// Plex doesn't, so there it's the description of a playlist only you can see.
/// Each setting, each folder and each pin by itself, with when it was changed: the latest change counts, wherever it was made.
/// Every server in use has all of it, so two devices only need one server in common.
@MainActor @Observable final class SettingsSync {
    static let shared = SettingsSync()

    enum State: Equatable { case off, working, done(Date), failed(String) }
    private(set) var state = State.off
    /// Off until you want it: it writes something on your server.
    var isOn = UserDefaults.standard.bool(forKey: "syncs") {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: "syncs")
            state = .off
            if isOn { now(); keepLooking() } else { soon?.cancel() }
        }
    }

    /// Not among them: what fits a device rather than you. Light or dark, sizes, the look of lists, haptics, the equalizer that's on, quality, downloads, karaoke, windows and the menu bar.
    private static let plain = ["accent", "transition", "crossfadeSeconds", "evenVolume", "pressedAgain", "skipBack", "skipAhead", "monoEverything", "lockFavorite", "sleepFinishesSong",
                                "autoplay", "autoplayAfterAlbum", "autoplayPortion", "autoplayCounts", PlaylistSuggestions.key, "lyricsSync", "lyricsDisplay", "lyricsAlignment",
                                "showsYear", "showsPlays", "showsTopSongs", "showsSongMarks", "showsRatings", "historyEverywhere"]
    /// Single things that aren't simply a value in the settings.
    private static let own = ["home", "sidebarOrder", "sidebarHidden"]
    /// Lists whose entries each go by themselves: something new on two devices at once stays on both.
    private enum Kind: String, CaseIterable { case folder, pin, filter, preset, smart, mono
        var mark: String { rawValue + "/" }
    }
    /// Another version of the app may keep more: that stays as it is.
    private static func knows(_ name: String) -> Bool { plain.contains(name) || own.contains(name) || Kind.allCases.contains { name.hasPrefix($0.mark) } }

    @ObservationIgnored private var task: Task<Void, Never>?
    /// The next one, once nothing has changed for a moment.
    @ObservationIgnored private var soon: Task<Void, Never>?
    @ObservationIgnored private var isNext = false
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var lastLook = Date.distantPast
    @ObservationIgnored private var busyUntil = Date.distantPast
    @ObservationIgnored private var comparedAt = Date.distantPast
    @ObservationIgnored private var pendingCompare: Task<Void, Never>?
    /// Something changed here that the servers don't know yet.
    @ObservationIgnored private var owes = false
    /// Counts up when somebody else listens: what was asked for before is of no interest any more.
    @ObservationIgnored private var round = 0
    private let defaults = UserDefaults.standard
    private var stamps: [String: Double] { get { defaults.dictionary(forKey: "syncStamps") as? [String: Double] ?? [:] } set { if newValue != stamps { defaults.set(newValue, forKey: "syncStamps") } } }
    /// How everything was when it was last the same here and there. Empty: it wasn't there.
    private var seen: [String: String] { get { defaults.dictionary(forKey: "syncSeen") as? [String: String] ?? [:] } set { if newValue != seen { defaults.set(newValue, forKey: "syncSeen") } } }

    // MARK: When

    /// The app is in front, was just opened, or has its servers.
    func look() {
        guard isOn else { return }
        keepLooking()
        if Date().timeIntervalSince(lastLook) > 3 { now() }
    }
    /// With two devices in your hands, a change on one shows on the other within seconds. Quicker still for a while after something changed.
    private func keepLooking() {
        guard looking == nil else { return }
        looking = Task {
            while !Task.isCancelled, isOn {
                try? await Task.sleep(for: .seconds(1))
                let front = Platform.isInFront, pause = !front ? 60.0 : Date() < busyUntil ? 5 : Connection.shared.isMobile ? 30 : 12
                guard Date().timeIntervalSince(lastLook) > pause, front || !Platform.isTouch else { continue }
                now()
            }
            looking = nil
        }
    }
    /// The app goes to the back: what was just changed goes along before it's put to sleep.
    func leaving() {
        guard isOn, owes || pendingCompare != nil else { return }
        #if os(iOS)
        let app = UIApplication.shared
        var ticket = UIBackgroundTaskIdentifier.invalid
        ticket = app.beginBackgroundTask { app.endBackgroundTask(ticket) }
        now()
        let last = task
        Task { await last?.value; app.endBackgroundTask(ticket) }
        #else
        now()
        #endif
    }

    func now(after delay: Double = 0) {
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { SettingsSync.shared.heard() } }
        }
        soon?.cancel(); soon = nil
        if delay > 0 { soon = Task { try? await Task.sleep(for: .seconds(delay)); if !Task.isCancelled { soon = nil; now() } }; return }
        // One that's writing finishes first, and one more after it is enough for whatever came up meanwhile.
        guard !isNext else { return }
        isNext = true
        let before = task
        task = Task {
            await before?.value
            isNext = false
            if !Task.isCancelled, isOn { await exchange() }
        }
    }
    /// Never right away: whoever writes may only just be coming to life and can't be asked anything yet.
    private func heard() {
        guard isOn, !applying, !isDue else { return }
        isDue = true
        DispatchQueue.main.async { self.isDue = false; self.noticed() }
    }
    /// Something in the settings was written: only of interest if it's one of ours.
    private func noticed() {
        guard isOn, !applying else { return }
        // The volume and the place in the song are written all the time: compared at most once a second.
        guard Date().timeIntervalSince(comparedAt) > 1 else {
            pendingCompare?.cancel()
            pendingCompare = Task { try? await Task.sleep(for: .seconds(1.1)); if !Task.isCancelled { pendingCompare = nil; noticed() } }
            return
        }
        comparedAt = Date()
        let before = seen, now = mine().mapValues(\.print)
        guard !before.isEmpty, now.contains(where: { before[$0.key] != $0.value }) || before.contains(where: { !$0.value.isEmpty && now[$0.key] == nil }) else { return }
        owes = true
        // Several changes in a row go together.
        self.now(after: 1)
    }

    // MARK: Who

    /// Before somebody else of the Plex Home listens. True: all of theirs is on the server, and has no business with the next one.
    func handOver() async -> Bool {
        guard isOn else { return false }
        soon?.cancel(); await task?.value
        state = .working
        await exchange()
        if case .done = state { return true }
        return false
    }
    /// Somebody else listens now. What's theirs comes from the server.
    func beginAnew(clean: Bool) {
        round += 1
        soon?.cancel()
        stamps = [:]; seen = [:]; owes = false
        guard isOn else { return }
        // Without a copy of it on the server, it would mix with the other one's.
        guard clean else { isOn = false; return }
        applying = true
        apply(mine().keys.filter { name in Self.own.contains(name) || Kind.allCases.contains { name.hasPrefix($0.mark) } }.reduce(into: [:]) { $0[$1] = .some(nil) })
        applying = false
        now(after: 1)
    }
    /// Nobody is signed in any more. That everything is gone here is nothing to tell the others.
    func signedOut() { isOn = false; round += 1; stamps = [:]; seen = [:]; owes = false }

    // MARK: Giving and taking

    struct Entry { var at: Double; var value: Any? }
    private struct Own { let value: Any, print: String
        @MainActor init(_ value: Any, print: String? = nil) { self.value = value; self.print = print ?? SettingsSync.print(value) }
    }

    private func exchange() async {
        let store = LibraryStore.shared, places = store.keepers, round = round
        guard !places.isEmpty else { return }
        lastLook = Date()
        if state == .off { state = .working }
        var tables: [String: [String: Entry]] = [:], problem: Error?
        await withTaskGroup(of: (String, Result<String?, Error>).self) { group in
            for place in places { group.addTask { do { return (place.id, .success(try await place.client.notes())) } catch { return (place.id, .failure(error)) } } }
            for await (id, answer) in group { switch answer { case .success(let text): tables[id] = text.map(Self.read) ?? [:]; case .failure(let error): problem = error } }
        }
        guard round == self.round, isOn, !Task.isCancelled else { return }
        guard !tables.isEmpty else { return fail(problem) }

        var theirs: [String: Entry] = [:]
        for table in tables.values { theirs.merge(table) { $0.at >= $1.at ? $0 : $1 } }
        let mine = mine(), seen = seen, time = Date().timeIntervalSince1970
        var stamps = stamps, taken: [String: Any?] = [:]
        meet(&theirs, mine, seen, time, &taken)
        for name in Set(mine.keys).union(seen.keys).union(theirs.keys) where Self.knows(name) && taken[name] == nil {
            let own = mine[name], print = own?.print ?? "", before = seen[name]
            if let before, before != print { stamps[name] = max(time, (stamps[name] ?? 0) + 0.001) }
            // Never looked at before, it's as old as can be: what another device already has comes first.
            let at = stamps[name] ?? 0
            if let other = theirs[name], other.at > at, before != nil || own == nil || other.value != nil {
                stamps[name] = other.at
                if other.value.map({ self.print(name, $0) }) ?? "" != print { taken[name] = .some(other.value) }
            } else if theirs[name] == nil ? own != nil : theirs[name]!.at < at || (theirs[name]!.value == nil && own != nil && before == nil) {
                stamps[name] = max(at > 0 ? at : time, (theirs[name]?.at ?? 0) + 0.001)
                theirs[name] = Entry(at: stamps[name]!, value: own?.value)
            }
        }
        for name in taken.keys { if let at = theirs[name]?.at { stamps[name] = at } }

        // First here, so nothing that's changed while the servers write gets lost.
        let fresh = self.mine()
        taken = taken.filter { fresh[$0.key]?.print == mine[$0.key]?.print }
        applying = true
        if !taken.isEmpty { withAnimation(.smooth(duration: 0.35)) { apply(taken) } }
        self.stamps = stamps
        let after = taken.isEmpty ? mine : self.mine()
        var now = mine.mapValues(\.print)
        for name in taken.keys { now[name] = after[name]?.print }
        for name in Set(stamps.keys).union(Self.plain).union(Self.own) where now[name] == nil { now[name] = "" }
        self.seen = now
        // Only what's written later is a change of yours.
        DispatchQueue.main.async { self.applying = false }

        var gave = false, kept = 0
        do {
            let text = try Self.write(theirs)
            for place in places {
                guard let table = tables[place.id] else { continue }
                guard table.count != theirs.count || theirs.contains(where: { table[$0.key]?.at != $0.value.at }) else { kept += 1; continue }
                do { try await place.client.keepNotes(text, library: place.library); gave = true; kept += 1 } catch { problem = error }
                guard round == self.round, isOn else { return }
            }
        } catch { problem = error }
        if gave || !taken.isEmpty { busyUntil = Date().addingTimeInterval(120) }
        #if DEV
        if AppInfo.isDemo, gave || !taken.isEmpty { Swift.print("SYNC took \(taken.keys.sorted()) gave \(gave)") }
        #endif
        guard kept > 0 else { return fail(problem) }
        owes = false
        state = .done(Date())
    }
    private func fail(_ error: Error?) {
        #if DEV
        if AppInfo.isDemo { Swift.print("SYNC failed \(error.map { "\($0)" } ?? "")") }
        #endif
        state = .failed((error as? Trouble)?.errorDescription ?? say("Your server didn’t answer."))
    }

    /// The first time two devices meet: folders of the same name become one, and a filter that's the same isn't there twice.
    private func meet(_ theirs: inout [String: Entry], _ mine: [String: Own], _ seen: [String: String], _ time: Double, _ taken: inout [String: Any?]) {
        func new(_ kind: Kind) -> [(String, [String: Any])] { mine.compactMap { name, own in name.hasPrefix(kind.mark) && seen[name] == nil && theirs[name] == nil ? (own.value as? [String: Any]).map { (name, $0) } : nil }.sorted { $0.0 < $1.0 } }
        func twin(_ kind: Kind, _ fits: ([String: Any]) -> Bool) -> String? { theirs.filter { $0.key.hasPrefix(kind.mark) && ($0.value.value as? [String: Any]).map(fits) == true }.keys.sorted().first }
        for (name, folder) in new(.folder) {
            guard let title = folder["n"] as? String, let same = twin(.folder, { ($0["n"] as? String)?.localizedCaseInsensitiveCompare(title) == .orderedSame }), var both = theirs[same]?.value as? [String: Any] else { continue }
            let there = both["l"] as? [String] ?? [], here = folder["l"] as? [String] ?? []
            both["l"] = there + here.filter { !there.contains($0) }
            if there.count != (both["l"] as? [String])?.count { theirs[same] = Entry(at: max(time, theirs[same]!.at + 0.001), value: both) }
            taken[same] = .some(both); taken[name] = .some(nil)
        }
        for (name, filter) in new(.filter) where twin(.filter, { $0["n"] as? String == filter["n"] as? String && $0["f"] as? String == filter["f"] as? String }) != nil { taken[name] = .some(nil) }
    }

    // MARK: What there is

    private func mine() -> [String: Own] {
        var all: [String: Own] = [:]
        for key in Self.plain { if let value = defaults.object(forKey: key) { all[key] = Own(value) } }
        if let shelves = HomeLayout.shared.shared, let data = try? JSONEncoder().encode(shelves) { all["home"] = Own(data) }
        let bar = SidebarLayout.shared, look = bar.arrangement
        if !look.order.isEmpty { all["sidebarOrder"] = Own(look.order) }
        if !look.hidden.isEmpty { all["sidebarHidden"] = Own(look.hidden) }
        for folder in PlaylistFolders.shared.all { all[Kind.folder.mark + folder.id] = Own(["n": folder.name, "l": folder.lists] as [String: Any]) }
        // What it's called and its picture may change by themselves. That's no news.
        for pin in bar.pins { if let data = try? JSONEncoder().encode(pin.slim) { all[Kind.pin.mark + SidebarLayout.id(pin)] = Own(data, print: "pinned") } }
        for one in MusicFilter.saved.all { all[Kind.filter.mark + one.id] = Own(["n": one.name, "f": one.filter]) }
        for one in Equalizer.shared.own { all[Kind.preset.mark + one.name] = Own(one.bands) }
        for (id, rules) in SmartLists.shared.kept { if let data = try? JSONEncoder().encode(rules) { all[Kind.smart.mark + id] = Own(data) } }
        for song in Mono.shared.songs { all[Kind.mono.mark + song] = Own(true) }
        return all
    }
    private func print(_ name: String, _ value: Any) -> String { name.hasPrefix(Kind.pin.mark) ? "pinned" : Self.print(value) }

    /// Nil: gone, or back to how it is by itself.
    private func apply(_ news: [String: Any?]) {
        func some(_ kind: Kind) -> [(id: String, value: Any?)] { news.filter { $0.key.hasPrefix(kind.mark) }.map { (String($0.key.dropFirst(kind.mark.count)), $0.value) }.sorted { $0.id < $1.id } }
        func parsed<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? { (value as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) } }

        let keys = Self.plain.filter { news[$0] != nil }
        for key in keys { defaults.set(news[key] ?? nil, forKey: key) }
        if !keys.isEmpty { KeptSettings.announce(Set(keys)) }

        let folders = some(.folder).map { one in (one.id, (one.value as? [String: Any]).flatMap { v in (v["n"] as? String).map { ($0, v["l"] as? [String] ?? []) } }) }
        if !folders.isEmpty { PlaylistFolders.shared.take(folders) }
        // Something that can't be read here isn't gone.
        let pins = some(.pin).compactMap { one -> (String, Item?)? in one.value == nil ? (one.id, nil) : parsed(Item.self, one.value).map { (one.id, $0) } }
        SidebarLayout.shared.take(pins: pins, order: news["sidebarOrder"].map { $0 as? [String] ?? [] }, hidden: news["sidebarHidden"].map { $0 as? [String] ?? [] })
        if let home = news["home"] { if home == nil { HomeLayout.shared.shared = nil } else if let shelves = parsed([HomeShelf].self, home) { HomeLayout.shared.shared = shelves } }

        let filters = some(.filter)
        if !filters.isEmpty {
            var all = MusicFilter.saved.all
            for one in filters {
                let new = (one.value as? [String: Any]).flatMap { v in (v["n"] as? String).flatMap { name in (v["f"] as? String).map { PartSavedFilters.One(id: one.id, name: name, filter: $0) } } }
                if let i = all.firstIndex(where: { $0.id == one.id }) { if let new { all[i] = new } else { all.remove(at: i) } } else if let new { all.append(new) }
            }
            defaults.set(all.isEmpty ? nil : try? JSONEncoder().encode(all), forKey: "savedFilters")
            MusicFilter.saved.reread()
        }
        let presets = some(.preset)
        if !presets.isEmpty { Equalizer.shared.take(presets.map { ($0.id, $0.value as? [Double]) }) }
        for one in some(.smart) { if one.value == nil { SmartLists.shared.set(nil, for: one.id) } else if let rules = parsed(SmartRules.self, one.value) { SmartLists.shared.set(rules, for: one.id) } }
        let mono = some(.mono)
        if !mono.isEmpty { Mono.shared.take(mono.map { ($0.id, $0.value != nil) }) }
        // A folder may hold a playlist that was only just made on the other device, and a smart one looks different.
        let known = Set((LibraryStore.shared.playlists ?? []).map(\.ratingKey))
        if !some(.smart).isEmpty || folders.contains(where: { $0.1?.1.contains { !known.contains($0) && LibraryStore.shared.knows($0) } == true }) { LibraryStore.shared.listsChanged() }
    }

    // MARK: On paper

    /// The same for the same value, whatever order its parts were written in.
    private static func print(_ value: Any?) -> String {
        guard var value else { return "" }
        if let data = value as? Data, let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) { value = parsed }
        if let table = value as? [String: Any] { return digest(table.keys.sorted().map { $0 + "=" + print(table[$0]) }.joined(separator: "\n")) }
        if let list = value as? [Any] { return digest(list.map { print($0) }.joined(separator: "\n")) }
        if let data = value as? Data { return digest(data.base64EncodedString()) }
        return digest("\(value)")
    }
    private static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(9).map { String(format: "%02x", $0) }.joined() }

    /// Small and safe to put in an address: a property list, compressed, in letters and digits.
    private static func write(_ entries: [String: Entry]) throws -> String {
        let list = entries.mapValues { e in var d: [String: Any] = ["a": e.at]; d["v"] = e.value; return d }
        let data = try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        let text = try (data as NSData).compressed(using: .lzfse).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        guard text.count < 24_000 else { throw Trouble.tooMuch }
        return mark + text
    }
    /// What was removed is remembered for half a year, so a device that was away for a while doesn't bring it back.
    private static func read(_ text: String) -> [String: Entry] {
        guard let range = text.range(of: mark) else { return [:] }
        var body = text[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while body.count % 4 != 0 { body += "=" }
        guard let packed = Data(base64Encoded: body), let data = try? (packed as NSData).decompressed(using: .lzfse) as Data,
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]] else { return [:] }
        let old = Date().timeIntervalSince1970 - 180 * 86400
        return list.compactMapValues { d in (d["a"] as? Double).map { Entry(at: $0, value: d["v"]) } }.filter { $0.value.value != nil || $0.value.at > old }
    }
    /// Never changes: every device looks for exactly this.
    private static let mark = "viebTune1."

    enum Trouble: LocalizedError {
        case notHere, tooMuch
        var errorDescription: String? { self == .notHere ? String(localized: "This server can’t keep settings.") : String(localized: "There’s too much to keep on the server.") }
    }
}

extension Item {
    /// Without what only takes up room.
    var slim: Item { var item = self; item.summary = nil; return item }
}
