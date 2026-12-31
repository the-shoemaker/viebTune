import AVFoundation
#if os(macOS)
import CoreAudio
#endif

/// What the sound comes out of right now.
enum Output {
    @MainActor static var now: (name: String, rate: Double)? {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        return session.currentRoute.outputs.first.map { ($0.portName, session.sampleRate) }
        #else
        func ask<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ start: T) -> T? {
            var place = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<T>.size), value = start
            return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &place, 0, nil, &size, $0) } == noErr ? value : nil
        }
        guard let device = AudioPlayer.device ?? ask(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), device != 0,
              let name = ask(device, kAudioObjectPropertyName, Unmanaged<CFString>?.none) ?? nil else { return nil }
        return (name.takeRetainedValue() as String, ask(device, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0)
        #endif
    }
}
