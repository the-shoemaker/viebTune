import SwiftUI

/// What the page About shows. How it looks is in Parts/PartAbout.swift.
extension AppInfo {
    @MainActor static let about = PartApp(
        name: name, icon: AppScreens.icon, glow: [Color(red: 0.31, green: 0.39, blue: 0.58), Color(red: 0.76, green: 0.42, blue: 0.35)],
        version: version, build: build, privacy: privacyParts, policy: privacy, credits: works,
        releases: Release.all.map { release in
            func notes(_ kind: Release.Kind) -> [String] { release.groups.filter { $0.kind == kind }.flatMap(\.notes).map(Release.told) }
            return .init(release.version, day: String(format: "%04d-%02d-%02d %02d:%02d", release.day.0, release.day.1, release.day.2, release.time.0, release.time.1), headline: Release.told(release.headline), new: notes(.new), better: notes(.better), fixed: notes(.fixed))
        },
        support: support, source: home,
        logo: { AnyView(Record().frame(width: 132, height: 132).padding(.vertical, 8)) })

    /// What the app sends where, in words anybody understands. PRIVACY.md says the same.
    private static var privacyParts: [PartApp.Text] {
        var all: [PartApp.Text] = [
            .init("On your device", "\(name) has no account, no ads and no tracking. Your settings, play history, downloads and found lyrics stay on this device. If you turn on the sync, your settings and folders are also kept on your own music server. Sign-ins are kept in the Keychain."),
            .init("Your music server", "The app talks to the Plex or Jellyfin server you sign in to. It asks for your music and tells the server what you play, rate and change, the way every player for it does."),
            .init("Plex", "If you use Plex, signing in and finding your servers go through plex.tv. Plex’s own privacy policy applies there."),
            .init("Lyrics", "While looking up lyrics online is on, title, artist, album and length of the songs you play or download are sent to \(LyricsProvider.places). You can turn it off under Settings › Lyrics."),
            .init("Karaoke", "The voice separation runs on your device. Its model is downloaded once from Hugging Face, when you ask for it."),
        ]
        #if !STORE
        all.append(.init("Requests", "If you connect your own Lidarr, searches and requests go to it. Covers in the results come from the Cover Art Archive, or from where Lidarr says they are."))
        #endif
        #if canImport(Sparkle)
        all.append(.init("Updates", "If you want it to, the app looks once a day for a newer version on GitHub. You choose that when you first open it, and can change it here in About. GitHub receives your IP address and the version you have."))
        #endif
        all.append(.init("Notices", "Once a day at most, the app looks on nsbmedia.ch, the website of its makers, for an important update or a big new feature. The server receives your IP address and the name of the file, nothing else. You can turn it off under Settings › General."))
        all.append(.init("Leaving", "When you sign out of your last server, the app deletes its downloads, covers, history and sign-ins from this device."))
        return all
    }

    private static let mit = """
    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
    /// Whose work is in here, and under which terms.
    private static var works: [PartApp.Credit] {
        let own = "Copyright (c) 2026 the-shoemaker\n\n" + mit, mitName = LocalizedStringResource.ready("MIT License")
        var all: [PartApp.Credit] = [
            .init("FFmpeg", "Decodes your music. Made by the FFmpeg developers and built from the unchanged source of version 9.1. The script that builds it, and everything needed to put another version in its place, are in \(name)’s source code.",
                  terms: .ready("GNU Lesser General Public License 2.1 or later"), url: URL(string: "https://ffmpeg.org"), licence: Bundle.main.url(forResource: "LGPL-2.1", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }),
            .init("UVR-MDX-NET Voc FT", "Tells voices from instruments for karaoke. Made by Ultimate Vocal Remover, converted by gyoom. Downloaded when you ask for it.", terms: mitName, url: URL(string: "https://huggingface.co/gyoom/UVR-MDX-CoreML"), licence: mit),
            .init("Mel-Band RoFormer", "The finer voice separation, on devices that can run it. Made by Kimberley Jensen, converted by mlboydaisuke.", terms: mitName, url: URL(string: "https://huggingface.co/mlboydaisuke/MelBandRoformer-Vocal-CoreAI"), licence: mit),
            .init("Elyxar", "Where the lyrics view comes from. Made by the-shoemaker.", terms: mitName, url: URL(string: "https://github.com/the-shoemaker"), licence: own),
            .init(name, "The source code of this app is open. Made by the-shoemaker.", terms: mitName, url: home, licence: own),
            .init("Plex, Jellyfin", "\(name) is an independent app. It isn’t made, endorsed or supported by Plex or Jellyfin.", terms: "Plex and Jellyfin are trademarks of their owners."),
        ]
        #if canImport(Sparkle)
        all.insert(.init("Sparkle", "Finds and installs new versions.", terms: mitName, url: URL(string: "https://sparkle-project.org"), licence: Bundle.main.url(forResource: "Sparkle", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }), at: 1)
        #endif
        return all
    }
}
