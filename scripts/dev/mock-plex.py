#!/usr/bin/env python3
"""A small fake Plex server for development: made-up albums with one song per audio format.

    scripts/dev/mock-plex.py [--port 32499] [--chaos] [--slow KBPS]
    VIEBTUNE_SERVER=http://127.0.0.1:32499 /Applications/viebTune.app/Contents/MacOS/viebTune

--chaos drops connections mid-file, answers 503 now and then and stalls, like a bad network does.
Needs ffmpeg with encoders (brew install ffmpeg). Files go to ~/Library/Caches/viebTune-build/mock.
"""
import argparse, colorsys, hashlib, http.server, json, os, pathlib, random, re, socketserver, struct, subprocess, time, urllib.parse

CACHE = pathlib.Path.home() / "Library/Caches/viebTune-build/mock"
SECONDS = 24

FORMATS = [  # title, extension, container, codec, ffmpeg arguments
    ("MP3 VBR", "mp3", "mp3", "mp3", "-c:a libmp3lame -q:a 2"),
    ("MP3 320", "mp3", "mp3", "mp3", "-c:a libmp3lame -b:a 320k"),
    ("AAC", "m4a", "mp4", "aac", "-c:a aac -b:a 256k"),
    ("AAC Streamable", "m4a", "mp4", "aac", "-c:a aac -b:a 256k -movflags +faststart"),
    ("AAC Raw", "aac", "aac", "aac", "-c:a aac -b:a 192k"),
    ("ALAC", "m4a", "mp4", "alac", "-c:a alac"),
    ("ALAC 24-96", "m4a", "mp4", "alac", "-c:a alac -ar 96000 -sample_fmt s32p"),
    ("FLAC", "flac", "flac", "flac", "-c:a flac"),
    ("FLAC 24-192", "flac", "flac", "flac", "-c:a flac -ar 192000 -sample_fmt s32"),
    ("FLAC 5.1", "flac", "flac", "flac", "-c:a flac -ac 6"),
    ("FLAC in Ogg", "oga", "ogg", "flac", "-c:a flac -f ogg"),
    ("Vorbis", "ogg", "ogg", "vorbis", "-c:a vorbis -strict -2 -ac 2"),
    ("Opus", "opus", "ogg", "opus", "-c:a libopus -b:a 160k"),
    ("Opus in Matroska", "mka", "mkv", "opus", "-c:a libopus -b:a 160k"),
    ("WMA", "wma", "asf", "wmav2", "-c:a wmav2 -b:a 192k"),
    ("WMA 1", "wma", "asf", "wmav1", "-c:a wmav1 -b:a 128k"),
    ("WAV", "wav", "wav", "pcm", "-c:a pcm_s16le"),
    ("WAV 32 Float", "wav", "wav", "pcm", "-c:a pcm_f32le"),
    ("WAV ADPCM", "wav", "wav", "adpcm_ms", "-c:a adpcm_ms"),
    ("AIFF 24", "aiff", "aiff", "pcm", "-c:a pcm_s24be"),
    ("CAF", "caf", "caf", "pcm", "-c:a pcm_s16be"),
    ("WavPack", "wv", "wv", "wavpack", "-c:a wavpack"),
    ("True Audio", "tta", "tta", "tta", "-c:a tta"),
    ("AC3", "ac3", "ac3", "ac3", "-c:a ac3 -b:a 448k"),
    ("E-AC3", "eac3", "eac3", "eac3", "-c:a eac3 -b:a 448k"),
    ("DTS", "dts", "dts", "dca", "-c:a dca -strict -2 -b:a 768k -ar 48000"),
    ("TrueHD", "thd", "truehd", "truehd", "-c:a truehd -strict -2 -ar 48000"),
    ("MP2", "mp2", "mp3", "mp2", "-c:a mp2 -b:a 256k"),
]
ALBUMS = [("Neon Tides", "The Paper Lanterns", 2024, "Synthwave"), ("Glass Harbour", "Mira Vale", 2021, "Ambient"), ("Northern Static", "Kestrel Arcade", 2019, "Indie Rock"),
          ("Slow Orbit", "The Paper Lanterns", 2022, "Synthwave"), ("Copper Rain", "Odessa Finch", 2023, "Folk"), ("Afterimage", "Velvet Circuit", 2020, "Electronic"),
          ("Paper Moons", "Mira Vale", 2025, "Ambient"), ("Low Season", "Harbour Lights", 2018, "Indie Rock"), ("Field Notes", "Odessa Finch", 2016, "Folk"),
          ("Saltwater Radio", "Kestrel Arcade", 2024, "Indie Rock"), ("Midnight Atlas", "Velvet Circuit", 2023, "Electronic"), ("Daybreak Index", "Harbour Lights", 2025, "Electronic")]
SONGS = ["Tidewater", "Lanterns Out", "Signal Fires", "Soft Machines", "The Long Way Round", "Violet Hour", "Undertow", "Half Light", "Coastline", "Echo Park"]


def run(args): subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def tone(n):
    """A soft chord, different for every file, with a marker at the start of each second."""
    base = 196 * 2 ** ((n * 5 % 12) / 12)
    return "+".join(f"0.13*sin(2*PI*{base * r:.2f}*t)" for r in (1, 1.25, 1.5, 2)) + "+0.2*sin(2*PI*1200*t)*lt(mod(t\\,1)\\,0.02)"


def make_audio():
    (CACHE / "audio").mkdir(parents=True, exist_ok=True)
    files = []
    for n, (title, ext, container, codec, args) in enumerate(FORMATS):
        path = CACHE / "audio" / f"{n:02d}-{title.replace(' ', '-').lower()}.{ext}"
        if not path.exists():
            run(["ffmpeg", "-y", "-f", "lavfi", "-i", f"aevalsrc={tone(n)}:s=44100:d={SECONDS},aformat=channel_layouts=stereo", *args.split(), str(path)])
        files.append((title, container, codec, path))
    rng = random.Random(4)
    for source, title in ((0, "Damaged MP3"), (7, "Damaged FLAC"), (2, "Damaged AAC")):
        origin = files[source][3]
        path = CACHE / "audio" / f"damaged{origin.suffix}"
        if not path.exists():
            data = bytearray(origin.read_bytes())
            for _ in range(12):  # garbage in the audio, not in the header or index
                at = rng.randrange(len(data) // 10, int(len(data) * 0.9))
                data[at:at + 300] = rng.randbytes(300)
            path.write_bytes(data)
        files.append((title, files[source][1], files[source][2], path))
    path = CACHE / "audio" / "dsd.dsf"
    if not path.exists(): path.write_bytes(dsf())
    files.append(("DSD64", "dsf", "dsd_lsbf_planar", path))
    return files


def dsf(seconds=6, rate=2822400):
    """A one-tone DSD file (first order delta-sigma)."""
    import math
    bits, error, out = 0, 0.0, bytearray()
    step = 2 * math.pi * 330 / rate
    for i in range(seconds * rate):
        x = 0.4 * math.sin(step * i)
        bit = 1 if x + error >= 0 else 0
        error += x - (1 if bit else -1)
        bits |= bit << (i & 7)
        if i & 7 == 7: out.append(bits); bits = 0
    out += bytes(-len(out) % 4096)
    body = b"".join(out[i:i + 4096] * 2 for i in range(0, len(out), 4096))
    fmt = struct.pack("<4sQIIIIIIQII", b"fmt ", 52, 1, 0, 2, 2, rate, 1, seconds * rate, 4096, 0)
    data = struct.pack("<4sQ", b"data", 12 + len(body)) + body
    return struct.pack("<4sQQQ", b"DSD ", 28, 28 + len(fmt) + len(data), 0) + fmt + data


def make_cover(n, size):
    path = CACHE / f"cover-{n}-{size}.png"
    if not path.exists():
        h = (n * 0.137) % 1
        a, b, c = ("0x%02x%02x%02x" % tuple(int(255 * v) for v in colorsys.hsv_to_rgb(x % 1, s, v)) for x, s, v in ((h, .75, .95), (h + .12, .85, .6), (h + .45, .7, .35)))
        run(["ffmpeg", "-y", "-f", "lavfi", "-i", f"gradients=s={size}x{size}:c0={a}:c1={b}:c2={c}:n=3:x0=0:y0=0:x1={size}:y1={size}:d=1:seed={n}", "-frames:v", "1", str(path)])
    return path.read_bytes()


def library():
    files, artists, albums, tracks, parts = make_audio(), {}, [], [], {}
    for name in dict.fromkeys(a[1] for a in ALBUMS):
        key = str(100 + len(artists))
        artists[name] = dict(ratingKey=key, key=f"/library/metadata/{key}/children", type="artist", title=name, thumb=f"/cover/{50 + len(artists)}", addedAt=1700000000, viewCount=64 + 31 * len(artists),
                             summary="\n".join([f"{name} is a made-up band for testing -- it never played a concert, never signed a contract and has no members anyone could name. " * 5] * 6), Genre=[dict(tag=next(a[3] for a in ALBUMS if a[1] == name))])
    counter = 0
    for i, (title, artist, year, genre) in enumerate(ALBUMS):
        key, parent = str(200 + i), artists[artist]
        albums.append(dict(ratingKey=key, key=f"/library/metadata/{key}/children", type="album", title=title, parentTitle=artist, parentRatingKey=parent["ratingKey"], thumb=f"/cover/{i}",
                           year=year, originallyAvailableAt=f"{year}-03-0{i % 9 + 1}", addedAt=1700000000 + i * 86400, userRating=[10, None, 8, 6][i % 4], leafCount=6, viewCount=[130, 1, 47, 1204][i % 4], Genre=[dict(tag=genre)],
                           **({"lastViewedAt": 1760000000 - i * 5000} if i % 2 == 0 else {})))
        for j in range(6):
            t, f = str(1000 + counter), files[counter % len(files)]
            # The first song has lyrics: scripts/dev/neon-tides.lrc
            name = "Neon Tides" if counter == 0 else f"{SONGS[(i + j) % len(SONGS)]} ({f[0]})"
            parts[t] = f[3]
            length = 6000 if f[0] == "DSD64" else SECONDS * 1000
            tracks.append(dict(ratingKey=t, key=f"/library/metadata/{t}", type="track", title=name, parentTitle=title, parentRatingKey=key, grandparentTitle=artist, **({"originalTitle": f"{artist} feat. Mira Vale, Kestrel Arcade & Unknown Guest"} if counter % 6 == 1 else {}),
                               grandparentRatingKey=parent["ratingKey"], thumb=f"/cover/{i}", index=j + 1, **({"lastViewedAt": int(time.time()) - counter * 5400} if counter % 3 == 0 else {}), parentIndex=1, duration=length, parentYear=year,
                               Media=[dict(audioCodec=f[2], container=f[1], bitrate=f[3].stat().st_size * 8 // 1000 // SECONDS, Part=[dict(key=f"/library/parts/{t}/{f[3].name}", size=f[3].stat().st_size, container=f[1])])]))
            counter += 1
    return list(artists.values()), albums, tracks, parts


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    chaos = False
    slow = 0
    seen = {}

    def log_message(self, *_): pass

    def reply(self, body, kind="application/json", status=200, headers={}):
        self.send_response(status)
        for k, v in {"Content-Type": kind, "Content-Length": str(len(body)), **headers}.items(): self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def box(self, **content): self.reply(json.dumps({"MediaContainer": content}).encode())

    def part(self, path):
        data, range_header = path.read_bytes(), self.headers.get("Range")
        start = int(re.match(r"bytes=(\d+)-", range_header)[1]) if range_header else 0
        count = Handler.seen[path.name] = Handler.seen.get(path.name, 0) + 1
        if self.chaos and count % 4 == 2: return self.reply(b"busy", "text/plain", 503)
        if start >= len(data): return self.reply(b"", status=416, headers={"Content-Range": f"bytes */{len(data)}"})
        self.send_response(206 if range_header else 200)
        self.send_header("Content-Length", str(len(data) - start))
        self.send_header("Accept-Ranges", "bytes")
        if range_header: self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        self.end_headers()
        body = data[start:]
        if self.chaos:  # send a piece, then hang up without warning
            body = body[:max(40_000, len(data) // 5)]
            if count % 4 == 3: time.sleep(3)
        if self.slow:
            for i in range(0, len(body), 8192): self.wfile.write(body[i:i + 8192]); time.sleep(8192 * 8 / 1000 / self.slow)
        else: self.wfile.write(body)
        if len(body) < len(data) - start: self.close_connection = True; self.connection.close()

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        q = {k: v[0] for k, v in urllib.parse.parse_qs(url.query).items()}
        p = url.path
        artists, albums, tracks, parts = LIBRARY
        everything = artists + albums + tracks
        # /add puts a new artist with an album into the library, as if it had just been scanned.
        if p == "/add":
            n = str(len(artists)); now = int(time.time())
            artists.append(dict(artists[0], ratingKey="19" + n, title="Newcomer " + n, addedAt=now))
            albums.append(dict(albums[0], ratingKey="29" + n, title="Fresh " + n, parentTitle="Newcomer " + n, parentRatingKey="19" + n, addedAt=now))
            return self.box()
        # Like some real servers: every 5th file answers 500 unless it's asked for as a download. The last song of album 211 never works.
        if p.startswith("/library/parts/"):
            n = int(p.split("/")[3])
            if n == 1071 or (n % 5 == 3 and "download" not in q): return self.reply(b"<h1>500 Internal Server Error</h1>", "text/html", 500)
        if p.startswith("/library/parts/"): return self.part(parts[p.split("/")[3]])
        # Conversions: always the same MP3, made on the fly (no ranges).
        if p.startswith("/music/:/transcode"):
            self.headers.replace_header("Range", "") if self.headers.get("Range") else None
            mp3 = next(v for v in parts.values() if str(v).endswith(".mp3") or ".mp3" in str(v))
            return self.part(mp3)
        if p == "/photo/:/transcode": return self.reply(make_cover(int(q["url"].split("/")[2]), min(int(q["width"]), 600)), "image/png")
        if p == "/identity": return self.box(machineIdentifier="demo")
        if p == "/library/sections": return self.box(Directory=[dict(key="1", type="artist", title="Music"), dict(key="2", type="movie", title="Films")])
        if p == "/library/sections/1/all":
            found = {"8": artists, "9": albums, "10": tracks}[q["type"]]
            if "artist.id" in q: found = [x for x in found if q["artist.id"] in (x.get("parentRatingKey"), x.get("grandparentRatingKey"))]
            if "track.originalTitle" in q: found = []
            if "sort" in q and q["type"] == "10": found = sorted((x for x in found if "lastViewedAt" in x), key=lambda x: -x["lastViewedAt"])
            if "genre" in q: found = [x for x in found if x["Genre"][0]["tag"] == q["genre"]]
            total = len(found)
            if q.get("sort") == "addedAt:desc": found = sorted({"8": artists, "9": albums, "10": tracks}[q["type"]], key=lambda x: -x.get("addedAt", 0)); total = len(found)
            if "X-Plex-Container-Size" in q: found = found[int(q.get("X-Plex-Container-Start", 0)):][:int(q["X-Plex-Container-Size"])]
            return self.box(Metadata=found, totalSize=total)
        if p in ("/library/sections/1/genre", "/library/sections/1/mood", "/library/sections/1/style"):
            return self.box(Directory=[dict(key=g, title=g) for g in sorted({a[3] for a in ALBUMS})] if p.endswith("genre") else [dict(key=g, title=g) for g in ("Calm", "Driving", "Dreamy", "Warm")])
        if p == "/library/sections/1/folder":
            return self.box(Metadata=tracks[:8] if "parent" in q else [dict(key="/library/sections/1/folder?parent=7", title="Imports")])
        if p == "/library/sections/1/collections": return self.box(Metadata=[dict(ratingKey="900", key="/x", type="collection", subtype="album", title="Late Nights", childCount=4, thumb="/cover/20")])
        if p == "/library/collections/900/children": return self.box(Metadata=albums[:4])
        playlists = [dict(ratingKey="800", key="/playlists/800/items", type="playlist", title="All Formats", leafCount=len(FORMATS) + 4, smart=False, composite="/cover/30"),
                     dict(ratingKey="801", key="/playlists/801/items", type="playlist", title="Running", leafCount=12, smart=False, composite="/cover/31"),
                     dict(ratingKey="802", key="/playlists/802/items", type="playlist", title="Endless", leafCount=720, smart=False, composite="/cover/32")]
        if p == "/playlists": return self.box(Metadata=playlists)
        if m := re.fullmatch(r"/playlists/(\d+)/items", p):
            picked = tracks * 10 if m[1] == "802" else tracks[:len(FORMATS) + 4] if m[1] == "800" else tracks[5:17]
            return self.box(Metadata=[dict(t, playlistItemID=i + 1) for i, t in enumerate(picked)])
        if p == "/hubs/search": return self.box(Hub=[dict(Metadata=[x for x in everything if q["query"].lower() in x["title"].lower()][:25])])
        if m := re.fullmatch(r"/library/metadata/(\d+)(/children)?", p):
            if m[2]: return self.box(Metadata=[x for x in albums + tracks if x["parentRatingKey"] == m[1]])
            return self.box(Metadata=[x for x in everything if x["ratingKey"] == m[1]])
        if p == "/:/rate": print("rated", q.get("key"), q.get("rating"), flush=True)
        if p in ("/:/timeline", "/:/rate"): return self.box()
        self.reply(b"{}", status=404)

    def do_POST(self): self.box()
    do_PUT = do_DELETE = do_POST


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=32499)
    ap.add_argument("--chaos", action="store_true")
    ap.add_argument("--slow", type=int, default=0)
    args = ap.parse_args()
    LIBRARY = library()
    Handler.chaos = args.chaos
    Handler.slow = args.slow
    class Server(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
    print(f"http://127.0.0.1:{args.port}" + (" (chaos)" if args.chaos else ""), flush=True)
    Server(("127.0.0.1", args.port), Handler).serve_forever()
