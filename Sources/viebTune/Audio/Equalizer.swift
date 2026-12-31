import Foundation
import Observation

/// Ten bands between the music and the output. What you change is heard at once and glides there.
@MainActor @Observable
final class Equalizer {
    static let shared = Equalizer()
    nonisolated static let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    nonisolated static let range = -12.0...12.0

    struct Preset: Codable, Identifiable, Hashable {
        let name: String; let bands: [Double]
        var id: String { name }
        /// The app's own ones in the language of the system. The names you gave stay as they are.
        @MainActor var title: String { Equalizer.shared.own.contains(self) ? name : String(localized: String.LocalizationValue(name)) }
    }

    var isOn = UserDefaults.standard.bool(forKey: "equalizerOn") { didSet { UserDefaults.standard.set(isOn, forKey: "equalizerOn"); apply() } }
    var bands = (UserDefaults.standard.array(forKey: "equalizerBands") as? [Double]).flatMap { $0.count == 10 ? $0 : nil } ?? [Double](repeating: 0, count: 10) {
        didSet { UserDefaults.standard.set(bands, forKey: "equalizerBands"); apply() }
    }
    private(set) var own: [Preset] = UserDefaults.standard.data(forKey: "equalizerOwn").flatMap { try? JSONDecoder().decode([Preset].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(own), forKey: "equalizerOwn") }
    }

    func apply() { Player.shared.audio.equalize(isOn ? bands.map(Float.init) : [Float](repeating: 0, count: 10)) }

    static let flat = Preset(name: "Flat", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    static let sounds = [
        Preset(name: "More Bass", bands: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(name: "Less Bass", bands: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        Preset(name: "More Treble", bands: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        Preset(name: "Clear Voices", bands: [-2, -3, -2, 1, 3, 4, 4, 3, 1, 0]),
        Preset(name: "Acoustic", bands: [4, 4, 3, 1, 1, 1, 3, 3, 3, 2]),
        Preset(name: "Classical", bands: [4, 3, 2, 2, -1, -1, 0, 2, 3, 4]),
        Preset(name: "Electronic", bands: [5, 4, 1, 0, -2, 1, 1, 1, 4, 5]),
        Preset(name: "Hip-Hop", bands: [5, 4, 2, 2, -1, -1, 1, 0, 2, 3]),
        Preset(name: "Jazz", bands: [3, 3, 1, 2, -2, -2, 0, 1, 3, 4]),
        Preset(name: "Pop", bands: [-1, 0, 1, 3, 4, 3, 2, 0, -1, -1]),
        Preset(name: "Rock", bands: [5, 4, 3, 1, -1, -1, 1, 2, 3, 4]),
        Preset(name: "Late Night", bands: [-5, -4, -1, 1, 2, 2, 2, 1, 0, -2]),
    ]
    static let devices = [
        Preset(name: "Laptop", bands: [-6, -2, 3, 4, 2, 0, -1, 1, 2, 2]),
        Preset(name: "Phone", bands: [-10, -8, 0, 3, 2, 0, 0, 1, 2, 1]),
        Preset(name: "Small Speaker", bands: [-2, 3, 5, 3, 0, 0, 1, 2, 2, 1]),
        Preset(name: "Bookshelf Speakers", bands: [4, 4, 2, 0, 0, 0, 0, 1, 1, 1]),
        Preset(name: "Large Speakers", bands: [-2, -1, 0, -1, 0, 0, 1, 1, 1, 0]),
        Preset(name: "Car", bands: [4, 3, 0, -2, -1, 1, 2, 2, 3, 2]),
        Preset(name: "Open Headphones", bands: [6, 4, 2, 0, 0, 0, 0, 0, 1, 1]),
        Preset(name: "In-Ear Headphones", bands: [2, 1, 0, 0, 0, 1, 0, -2, 1, 3]),
    ]
    /// The one that's set, if it wasn't changed since.
    var current: Preset? { (own + Self.known).first { $0.bands == bands } }

    private static let known = [flat] + sounds + devices
    /// The saved one these settings started from, to keep changes in it.
    private(set) var basis = UserDefaults.standard.string(forKey: "equalizerBasis") { didSet { UserDefaults.standard.set(basis, forKey: "equalizerBasis") } }
    var changed: Preset? { current == nil ? own.first { $0.name == basis } : nil }

    /// Whoever chooses one wants to hear it, so that switches the equalizer on.
    func use(_ preset: Preset) { basis = own.contains(preset) ? preset.name : nil; bands = preset.bands; if !isOn { isOn = true } }
    /// An import has brought other settings.
    func reread() {
        let defaults = UserDefaults.standard
        if let kept = defaults.data(forKey: "equalizerOwn").flatMap({ try? JSONDecoder().decode([Preset].self, from: $0) }) { own = kept.filter { $0.bands.count == 10 && $0.bands.allSatisfy(Self.range.contains) } }
        if let kept = defaults.array(forKey: "equalizerBands") as? [Double], kept.count == 10, kept.allSatisfy(Self.range.contains) { bands = kept } else { let now = bands; bands = now }
        basis = defaults.string(forKey: "equalizerBasis"); isOn = defaults.bool(forKey: "equalizerOn")
    }
    /// Presets from your other devices. Nil: it's gone. The sound stays as it is: which one is right depends on the headphones.
    func take(_ news: [(name: String, bands: [Double]?)]) {
        for (name, bands) in news {
            own.removeAll { $0.name == name }
            if let bands, bands.count == 10, bands.allSatisfy(Self.range.contains) { own.append(Preset(name: name, bands: bands)) }
        }
    }
    /// Back to flat. Off stays off.
    func reset() { basis = nil; bands = Self.flat.bands }

    /// What a change can alter, to go back to it.
    struct State: Equatable { let bands: [Double], basis: String?, isOn: Bool }
    var state: State { State(bands: bands, basis: basis, isOn: isOn) }
    func restore(_ old: State) { bands = old.bands; basis = old.basis; if isOn != old.isOn { isOn = old.isOn } }
    /// Makes what has just been changed one step for ⌘Z, and that again one for ⇧⌘Z.
    func remember(_ before: State, in undo: UndoManager?, returning: @escaping @MainActor (() -> Void) -> Void) {
        let after = state
        guard let undo, before != after else { return }
        undo.registerUndo(withTarget: self) { eq in
            MainActor.assumeIsolated {
                let now = eq.state
                // Switched on or off by hand since then, that stays.
                returning { eq.restore(State(bands: before.bands, basis: before.basis, isOn: before.isOn != after.isOn ? before.isOn : now.isOn)) }
                eq.remember(now, in: undo, returning: returning)
            }
        }
    }
    func save(as name: String) {
        guard let name = free(name) else { return }
        own.append(Preset(name: name, bands: bands)); basis = name
    }
    func rename(_ preset: Preset, to name: String) {
        guard let i = own.firstIndex(of: preset), name != preset.name, let name = free(name, besides: preset) else { return }
        own[i] = Preset(name: name, bands: preset.bands)
        if basis == preset.name { basis = name }
    }
    /// Keeps what's set now in it.
    func update(_ preset: Preset) { if let i = own.firstIndex(of: preset) { own[i] = Preset(name: preset.name, bands: bands); basis = preset.name } }
    /// Never replaces another one: the second "Car" becomes "Car 2".
    private func free(_ wish: String, besides: Preset? = nil) -> String? {
        let wish = wish.trimmingCharacters(in: .whitespaces)
        guard !wish.isEmpty else { return nil }
        let taken = Set((own + Self.known).filter { $0 != besides }.map(\.name))
        return ([wish] + (2...999).map { "\(wish) \($0)" }).first { !taken.contains($0) }
    }
    func delete(_ preset: Preset) { own.removeAll { $0 == preset } }
}
