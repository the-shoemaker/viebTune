import CoreAudio
import SwiftUI

/// What viebTune's sound comes out of. Without a choice it goes wherever the Mac's sound goes; with one, only viebTune's does.
@MainActor @Observable
final class Speakers {
    static let shared = Speakers()

    struct Device: Identifiable, Equatable {
        let id: AudioDeviceID, uid: String, name: String, symbol: String
    }
    private(set) var all: [Device] = []
    /// The one the Mac uses.
    private(set) var standard: Device?
    /// The chosen one, kept while it's away: once it's back, the sound goes there again. Nil: like the Mac.
    private(set) var chosen: Kept? { didSet { UserDefaults.standard.set(chosen.flatMap { try? JSONEncoder().encode($0) }, forKey: "speaker") } }
    struct Kept: Codable, Equatable { let uid: String, name: String }

    /// Where the sound is now.
    var now: Device? { all.first { $0.uid == chosen?.uid } ?? standard }
    /// The chosen one isn't connected.
    var isAway: Bool { chosen != nil && !all.contains { $0.uid == chosen?.uid } }

    private init() {
        chosen = UserDefaults.standard.data(forKey: "speaker").flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
        read()
        AudioPlayer.device = all.first { $0.uid == chosen?.uid }?.id
        for what in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var place = Self.place(what)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &place, .main) { _, _ in MainActor.assumeIsolated { Speakers.shared.changed() } }
        }
    }

    func choose(_ device: Device?) {
        guard device?.uid != chosen?.uid else { return }
        Haptics.tick()
        chosen = device.map { Kept(uid: $0.uid, name: $0.name) }
        lead()
    }

    /// Something was plugged in or out, or the Mac uses another one.
    private func changed() {
        let wasThere = chosen != nil && !isAway
        withAnimation(.smooth(duration: 0.25)) { read() }
        if wasThere, isAway, let chosen, Player.shared.isPlaying {
            // Nobody wants what was in their ears to come out of the loudspeakers.
            Player.shared.pause()
            LibraryStore.shared.notice = say("“\(chosen.name)” isn’t connected anymore, so the music stopped.")
        }
        lead()
    }
    private func lead() {
        let device = all.first { $0.uid == chosen?.uid }?.id
        guard device != AudioPlayer.device else { return }
        AudioPlayer.device = device
        Player.shared.audio.changeOutput()
    }

    // MARK: Asking the system

    private static func place(_ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    private static func number(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var place = place(what, scope), size = UInt32(4), value = UInt32(0)
        return AudioObjectGetPropertyData(object, &place, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func text(_ object: AudioObjectID, _ what: AudioObjectPropertySelector) -> String? {
        var place = place(what), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), value: Unmanaged<CFString>?
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &place, 0, nil, &size, $0) } == noErr ? value?.takeRetainedValue() as String? : nil
    }

    private func read() {
        var place = Self.place(kAudioHardwarePropertyDevices), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &place, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &place, 0, nil, &size, &ids) == noErr else { return }
        // Only what the Mac itself would offer: no microphones, nothing apps made up for themselves.
        let new = ids.filter { Self.number($0, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) == 1 && Self.number($0, kAudioDevicePropertyIsHidden) != 1 }.compactMap(Self.device)
        if new != all { all = new }
        let id = Self.number(system, kAudioHardwarePropertyDefaultOutputDevice), usual = id.flatMap { id in new.first { $0.id == id } ?? Self.device(id) }
        if usual != standard { standard = usual }
    }
    private static func device(_ id: AudioDeviceID) -> Device? {
        guard id != 0, let uid = text(id, kAudioDevicePropertyDeviceUID), let name = text(id, kAudioObjectPropertyName) else { return nil }
        return Device(id: id, uid: uid, name: name, symbol: symbol(name, number(id, kAudioDevicePropertyTransportType) ?? 0, number(id, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)))
    }
    private static func symbol(_ name: String, _ way: UInt32, _ source: UInt32?) -> String {
        if name.localizedCaseInsensitiveContains("AirPods Max") { return "airpods.max" }
        if name.localizedCaseInsensitiveContains("AirPods Pro") { return "airpods.pro" }
        if name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
        if name.localizedCaseInsensitiveContains("HomePod") { return "homepod.fill" }
        // "hdpn": headphones in the Mac's own socket.
        if source == 0x6864_706E || ["headphone", "kopfhörer", "headset", "buds"].contains(where: name.localizedCaseInsensitiveContains) { return "headphones" }
        switch way {
        case kAudioDeviceTransportTypeBuiltIn: return name.localizedCaseInsensitiveContains("MacBook") ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual: return "waveform"
        default: return "hifispeaker"
        }
    }
}

/// The choice itself, for a popover.
struct SpeakerList: View {
    var done: () -> Void = {}
    private var speakers: Speakers { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // The first one is no speaker but a habit, and says which speaker that is.
            Row(symbol: speakers.standard?.symbol ?? "hifispeaker", title: say("Same as the Mac"), detail: speakers.standard?.name, isOn: speakers.chosen == nil) { speakers.choose(nil) }
            ForEach(speakers.all) { one in Row(symbol: one.symbol, title: one.name, isOn: speakers.chosen?.uid == one.uid) { speakers.choose(one) } }
            if speakers.isAway, let away = speakers.chosen { Row(symbol: "bolt.horizontal", title: away.name, detail: say("Not connected"), isOn: true) {}.opacity(0.6) }
            Divider().padding(.horizontal, 8).padding(.vertical, 4)
            Row(symbol: "airplay.audio", title: say("AirPlay and More…"), isOn: false) {
                done()
                if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(url) }
            }
            .help("AirPlay speakers are turned on in the Mac’s sound settings. After that they’re in this list too.")
        }
    }

    private struct Row: View {
        let symbol: String, title: String
        var detail: String?
        let isOn: Bool
        let action: () -> Void
        @State private var hovering = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.system(size: 13))
                        if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.tint).opacity(isOn ? 1 : 0)
                }
                .padding(.horizontal, 7).frame(height: detail == nil ? 28 : 38)
                .background(.primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .onHover { hovering = $0 }
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

/// Where there's a slider for the volume already: the choice of the speaker beside it.
struct SpeakerButton: View {
    @State private var open = false
    var body: some View {
        TransportButton(symbol: Speakers.shared.now?.symbol ?? "hifispeaker", label: say("Speaker"), size: 13, active: open) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) { SpeakerList { open = false }.frame(width: 250).padding(8) }
            // Once the player has come up.
            .task(id: Navigator.shared.asksForSpeaker) { if Navigator.shared.asksForSpeaker { try? await Task.sleep(for: .seconds(0.6)); Navigator.shared.asksForSpeaker = false; open = true } }
    }
}
