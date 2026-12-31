# Privacy

*Last changed: 31 December 2026*

viebTune plays music from your own Plex or Jellyfin server. It has no account, no ads, no analytics and no tracking. Its makers never learn what you listen to.

## What stays on your device

Settings, play history, queue, downloads, covers and lyrics that were found. Sign-ins are kept in the system's Keychain. If you have an Apple Watch with viebTune on it, your iPhone hands them to the watch directly.

If you turn on Sync Settings and Folders under Settings › Servers, your settings, playlist folders and pins are also kept on your own Plex or Jellyfin server, so your other devices can read them. On Plex that's a private playlist called "viebTune Settings", which you can delete there at any time. It's off until you turn it on.

When you sign out of your last server, the app deletes downloads, covers, play history and sign-ins from the device.

## Who the app talks to

| Who | When | What they get |
|---|---|---|
| **Your Plex or Jellyfin server** | While you use the app | Your sign-in, what you search, play, rate and change, and a name for the app and device. With the sync on, your settings and folders too |
| **plex.tv** | If you use Plex: to sign in, find your servers and switch between Home users | Your sign-in, an ID for this installation, and a name for the app and device. [Plex's privacy policy](https://www.plex.tv/about/privacy-legal/) applies |
| **LRCLIB** (lrclib.net) | While looking up lyrics online is on, for songs you play or download | Title, artist, album and length |
| **NetEase Cloud Music** (music.163.com) | The same. Not in the App Store's version | Title and artist |
| **Hugging Face** (huggingface.co) | Once, when you turn on karaoke | A request for the model file |
| **Your Lidarr** | If you connect one. Not in the App Store's version | Your API key, what you search and request |
| **Cover Art Archive** (coverartarchive.org), and where Lidarr says pictures are | While results from Lidarr are shown. Not in the App Store's version | A request for the picture |
| **GitHub** (github.com) | On the Mac, once a day if you said yes to that, and when you press Check Now. To look for a newer version and download it | A request for the file, with the name and version of the app |
| **nsbmedia.ch**, the website of the app's makers | Once a day at most, to look for an important update or a big new feature | A request for one file, always the same. No cookie, no ID, no version, nothing about your device |

As with every connection on the internet, each of them also sees your IP address. Looking up lyrics online can be turned off under Settings › Lyrics, looking for notices under Settings › General, and looking for updates under Settings › About.

## Questions

Open an issue at <https://github.com/the-shoemaker/viebTune/issues>.
