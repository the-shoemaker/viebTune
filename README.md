<p align="center">
  <img src="docs/images/banner.webp" alt="viebTune on the Mac and iPhone: the music on your own server">
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/the-shoemaker/viebTune?label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-native-lightgrey" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/the-shoemaker/viebTune/releases/latest/download/viebTune.zip"><b>Download for Mac</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#what-you-can-do-with-it">Features</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="https://nsbmedia.ch/apps/viebtune">Website</a>
</p>

viebTune plays the music on your own Plex or Jellyfin server. It's a real Mac and iPhone app written in SwiftUI, not a web page in a window. There's no account to make, and it costs nothing.

<p align="center">
  <img src="docs/images/mac-home.webp" alt="Home with recently played and recently added albums">
</p>

> The albums, artists and songs in these pictures don't exist. The covers are free photos and old paintings, listed in [SOURCES.md](scripts/dev/demo/SOURCES.md).

## Install

**Homebrew**

```sh
brew tap the-shoemaker/tap
brew trust --cask the-shoemaker/tap/viebtune
brew install --cask the-shoemaker/tap/viebtune
```

The second line is for current versions of Homebrew, which ask before they use a tap that isn't their own.

**Or [download viebTune.zip](https://github.com/the-shoemaker/viebTune/releases/latest/download/viebTune.zip)**, unzip it and move viebTune to Applications. Every release is signed and notarized by Apple.

viebTune asks once whether it may look for new versions by itself. You can change that under Settings › About.

You need a Mac with Apple silicon and macOS 26 or later, and a Plex or Jellyfin server with music on it.

**iPhone:** the app isn't in the App Store yet. If you have Xcode, you can [build it yourself](#build-from-source).

## What you can do with it

### Sing along

<img src="docs/images/mac-lyrics.webp" alt="The big player with lyrics">

Lyrics come from LRCLIB and NetEase, or from your own file, and follow the song line by line or word by word. Click a line to jump there.

Karaoke turns down the voice while the music keeps playing. That happens on your device, with a model that's downloaded once.

### Let songs run into each other

AutoMix matches the tempo of two songs and lines up their beats. Middle and treble blend over, and the bass changes hands on a single beat. If you'd rather not, choose a plain crossfade or no gap at all.

When the queue runs out, Autoplay continues with the artist's next album or with music that fits. You can also start a radio from any song, album or artist. A sleep timer stops the music after a while. It lets the song finish and fades out softly.

### Keep your own order

<img src="docs/images/mac-album.webp" alt="An album with the queue beside it">

- Drag songs into the queue, onto playlists and up and down in both.
- Select several songs at once, to queue them, download them or put them in a playlist.
- Put playlists into folders, and give them a picture and a description of your own.
- Make smart playlists that fill themselves by your rules, like rock from the nineties that you haven't played in a year. Any filter or search can become a playlist too.
- See in the menu which playlists and collections an album or song is in already.
- Pin albums, artists, songs and collections to the sidebar, and get to them with ⌘1 to ⌘9.
- Choose the shelves on Home yourself: what's in them, how it's sorted and how many covers they show.
- Rate songs and albums with stars. The rating is saved on your server.
- Filter albums, artists, songs and playlists by genre, decade, rating or quality, or by rules of your own, like everything you haven't played in the last year. Save the filters you like.

### Keep it in the menu bar

Switch on the small player in the menu bar if you want to close the window. It has the cover, the timeline, the volume and what comes next. It's off until you turn it on under Settings › General.

### The same on all your devices

Turn on Sync Settings and Folders on each device. Playlist folders, pins, Home, the sidebar, saved filters and most settings are the same everywhere then. All of it is kept on your own Plex or Jellyfin server.

### Widgets, Siri and Shortcuts

Put what's playing, covers from your library or a single album on the desktop. A press plays it without opening the app. In the Shortcuts app, viebTune can play music, fill the queue, start a radio or set the sleep timer.

### Take it with you

Download albums, artists or whole playlists. When a playlist changes, new songs are fetched and old ones leave. Large files can be made smaller on the way.

Export your whole library into one file, with playlists, collections, ratings and settings, and import it somewhere else. Playlists from other apps come in as M3U, CSV, XSPF or Apple Music's XML file.

### Use several servers at once

Plex and Jellyfin show up as one library. An album that's on two servers appears once. Plex Home users can switch between each other.

### On iPhone

<p align="center">
  <img src="docs/images/iphone-home.webp" width="24%" alt="Home">
  <img src="docs/images/iphone-album.webp" width="24%" alt="An album">
  <img src="docs/images/iphone-player.webp" width="24%" alt="The player">
  <img src="docs/images/iphone-lyrics.webp" width="24%" alt="Lyrics">
</p>

The same library, queue, lyrics, karaoke and downloads. Swipe a song to the left to play it next, or to the right to add it to the queue. Swipe over songs with two fingers to select several.

## Sound

viebTune decodes the files itself with FFmpeg, so it plays FLAC, ALAC, MP3, AAC, Opus, WAV, AIFF, DSD, APE, WMA and many more without your server converting anything. Songs follow each other without a gap, and volume differences between them are evened out. When the connection drops, it reconnects and carries on where it was.

Song Info, in the menu of every song, shows the format and quality of the file, how it's streamed and where else you have it.

On the Mac, choose a speaker just for viebTune by pressing the volume button. The rest of the Mac stays where it is.

There's also an equalizer, and a mono switch for single songs or everything.

## Known limits

- No CarPlay, and no casting to Sonos or Chromecast. AirPlay works.
- Plex has no place for an app's settings. With the sync on, other Plex apps show a playlist called "viebTune Settings". Leave it there, it's what your devices read.
- The iPhone hands its servers and pins to the Apple Watch. The other synced settings and playlist folders aren't on the watch.
- Similar music in Autoplay is best on a Plex server that has analysed your library.
- Lyrics come from community databases. Rare songs may have none.

## Build from source

Needs Xcode 26 or later. The first build also compiles FFmpeg. Build files go to `~/Library/Caches/viebTune-build`, never into the project folder.

    scripts/build.sh                   # Mac: builds and installs /Applications/viebTune.app
    scripts/build.sh --run             # and opens it

    brew install xcodegen
    scripts/build-ios.sh               # iPhone simulator
    scripts/build-ios.sh --watch       # the Apple Watch app alone, for its simulator
    scripts/build-ios.sh --install     # a connected iPhone, signed with your Apple Development certificate
    scripts/build-ios.sh --archive     # for the App Store: without requests (Lidarr) and NetEase, lyrics only after asking

To use another FFmpeg, change `VERSION` and `SHA256` in `scripts/build-ffmpeg.sh` and build again.

## Languages

English and German, following the system. The English texts are in the code, the German ones in `Resources/de.lproj`. `scripts/texts.py` tells which ones are missing.

## Try it without a server

    python3 scripts/dev/mock-plex.py            # a small fake Plex library; --chaos drops connections on purpose
    VIEBTUNE_DEV=1 scripts/build.sh             # with the developer switches, which normal builds don't have
    VIEBTUNE_SERVER=http://127.0.0.1:32499 /Applications/viebTune.app/Contents/MacOS/viebTune

`VIEBTUNE_SHOW="album:200 play lyrics shot:/tmp/a.png"` opens pages and saves a picture (see `DevTools.swift`).
The app binary also takes `--decode URL…`, `--seek URL…`, `--player URL…` and `--lookup "Title" "Artist"`.

## Privacy

viebTune has no account, no ads and no tracking. It talks to your own servers and to the few services it needs, such as plex.tv for signing in and LRCLIB for lyrics. [PRIVACY.md](PRIVACY.md) lists every one of them, what it gets and how to turn it off.

## Support

Something doesn't work? [Open an issue](../../issues) with your server (Plex or Jellyfin), the kind of file and what you expected.

## Credits

- Audio decoding by [FFmpeg](https://ffmpeg.org) (LGPL 2.1 or later), built from its unchanged source by `scripts/build-ffmpeg.sh`.
- Updates by [Sparkle](https://sparkle-project.org) (MIT).
- Karaoke with [UVR-MDX-NET Voc FT](https://huggingface.co/gyoom/UVR-MDX-CoreML) and [Mel-Band RoFormer](https://huggingface.co/mlboydaisuke/MelBandRoformer-Vocal-CoreAI) (MIT), downloaded on first use.
- Lyrics code from [Elyxar](https://github.com/the-shoemaker/Elyxar) (MIT, same author).
- The idea of a player for just the music on a Plex server came from [Chromatix](https://github.com/chromatix-app/chromatix-app). viebTune contains none of its code.

The licences are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and in the app under Settings › About.

viebTune isn't made or endorsed by Plex or Jellyfin. Their names belong to their owners.

## License

[MIT](LICENSE)
