# viebTune

A native music player for your own Plex or Jellyfin server, on the Mac and the iPhone. Written in SwiftUI for macOS 26 and iOS 26.

- **Plays almost anything.** Decodes on the device with FFmpeg, gapless, with loudness levelling. When the connection drops it reconnects and carries on where it was. Damaged parts of a file are stepped over instead of skipping the song.
- **Mixes like a DJ.** AutoMix and Mix Into match the tempo, line up the beats and blend bass, middle and treble one after the other.
- **Lyrics.** Synced lyrics from LRCLIB and NetEase, or from your own file. They glide along with the song.
- **Karaoke.** Turns the voice down on the device itself, with an open vocal separation model that's downloaded once.
- **Downloads** for listening offline, a play history, queue and Autoplay, ratings, playlists, several servers at once, and Plex Home users.
- Looks and feels like a Mac and iPhone app: Liquid Glass where it helps, haptics on iPhone, keyboard and menu commands on the Mac.

## Build

Needs Xcode 26 or later. The first build also compiles FFmpeg. Build files go to `~/Library/Caches/viebTune-build`, never into the project folder.

    scripts/build.sh                   # Mac: builds and installs /Applications/viebTune.app
    scripts/build.sh --run             # and opens it

    brew install xcodegen
    scripts/build-ios.sh               # iPhone simulator
    scripts/build-ios.sh --install     # a connected iPhone, signed with your Apple Development certificate

## Try it without a server

    python3 scripts/dev/mock-plex.py            # a small fake Plex library; --chaos drops connections on purpose
    VIEBTUNE_SERVER=http://127.0.0.1:32499 /Applications/viebTune.app/Contents/MacOS/viebTune

`VIEBTUNE_SHOW="album:200 play lyrics shot:/tmp/a.png"` opens pages and saves a picture (see `DevTools.swift`).
The app binary also takes `--decode URL…`, `--seek URL…`, `--player URL…` and `--lookup "Title" "Artist"`.

## Privacy

viebTune talks to your own servers and to plex.tv for signing in. To find lyrics it sends a song's title and artist to LRCLIB and NetEase. Nothing else leaves the device.

## Credits

- Inspired by [Chromatix](https://github.com/chromatix-app/chromatix-app). viebTune is new code and contains none of it.
- Lyrics code from Elyxar (MIT, same author).
- Audio decoding by [FFmpeg](https://ffmpeg.org) (LGPL 2.1 or later), built from source by `scripts/build-ffmpeg.sh`.
- Vocal separation: [UVR-MDX-NET Voc FT](https://huggingface.co/gyoom/UVR-MDX-CoreML) and [Mel-Band RoFormer](https://huggingface.co/mlboydaisuke/MelBandRoformer-Vocal-CoreAI) (MIT), downloaded on first use.

## License

MIT, see [LICENSE](LICENSE).
