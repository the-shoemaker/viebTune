#!/usr/bin/env python3
"""A small fake Plex server for development: made-up albums with one song per audio format.

    scripts/dev/mock-plex.py [--port 32499] [--chaos] [--slow KBPS] [--big ALBUMS] [--demo]
    VIEBTUNE_SERVER=http://127.0.0.1:32499 /Applications/viebTune.app/Contents/MacOS/viebTune

Playlists, collections and ratings really change, until it's restarted. For tests:
    /test/reset      everything as it was at the start
    /test/off        hangs up on every request, /test/on answers again, /test/expired answers 401
    /test/lose?album=Neon Tides   takes an album out of the library, /test/find puts it back
    /test/log        what was played, rated and changed, one line each
    /test/playlist?title=Running   its songs, one line each

--demo has the invented albums of the folder demo, with real pictures as covers, for screenshots. Their songs are silent.
--chaos drops connections mid-file, answers 503 now and then and stalls, like a bad network does.
Needs ffmpeg with encoders (brew install ffmpeg). Files go to ~/Library/Caches/viebTune-build/mock.
"""
import argparse, colorsys, hashlib, http.server, json, os, pathlib, random, re, shutil, socketserver, struct, subprocess, time, urllib.parse

CACHE = pathlib.Path.home() / "Library/Caches/viebTune-build/mock"
SECONDS = 24
DEMO = pathlib.Path(__file__).parent / "demo"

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


def demo_library():
    """The albums of the folder demo. Nothing to hear, but as long as real songs."""
    data, rng, now = json.loads((DEMO / "library.json").read_text()), random.Random(7), int(time.time())
    (CACHE / "audio").mkdir(parents=True, exist_ok=True)
    silence = CACHE / "audio" / "silence-194.flac"
    if not silence.exists(): run(["ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo", "-t", "194", "-c:a", "flac", str(silence)])
    artists = {name: dict(ratingKey=str(100 + n), key=f"/library/metadata/{100 + n}/children", type="artist", title=name, thumb=f"/cover/artist-{n:02d}", addedAt=1700000000, viewCount=rng.randrange(20, 400),
                          Genre=[dict(tag=next(a["genre"] for a in data["albums"] if a["artist"] == name))]) for n, name in enumerate(data["artists"])}
    albums, tracks, parts, t = [], [], {}, 1000
    for i, a in enumerate(data["albums"]):
        key, parent = str(200 + i), artists[a["artist"]]
        albums.append(dict(ratingKey=key, key=f"/library/metadata/{key}/children", type="album", title=a["title"], parentTitle=a["artist"], parentRatingKey=parent["ratingKey"], thumb=f"/cover/{i:02d}", year=a["year"],
                           originallyAvailableAt=f"{a['year']}-0{i % 9 + 1}-1{i % 9}", addedAt=now - i * 200000, leafCount=len(a["songs"]), viewCount=rng.randrange(8, 300), Genre=[dict(tag=a["genre"])],
                           **({"userRating": rng.choice((8, 10))} if i % 3 == 0 else {}), **({"lastViewedAt": now - (i * 7 % 34 + 1) * 9000} if i % 34 < 26 else {})))
        for j, title in enumerate(a["songs"]):
            size = rng.randrange(18_000_000, 34_000_000)
            tracks.append(dict(ratingKey=str(t), key=f"/library/metadata/{t}", type="track", title=title, parentTitle=a["title"], parentRatingKey=key, grandparentTitle=a["artist"], grandparentRatingKey=parent["ratingKey"], thumb=f"/cover/{i:02d}",
                               index=j + 1, parentIndex=1, parentYear=a["year"], duration=194000 if t == 1000 else rng.randrange(141, 318) * 1000, **({"lastViewedAt": now - len(tracks) * 700} if j % 3 == 0 else {}), **({"userRating": 10} if (i + j) % 6 == 0 else {}),
                               Media=[dict(audioCodec="flac", container="flac", bitrate=rng.randrange(780, 1010), Part=[dict(key=f"/library/parts/{t}/{t}.flac", size=silence.stat().st_size, container="flac")])]))
            parts[str(t)] = silence; t += 1
    return list(artists.values()), albums, tracks, parts


def library():
    files, artists, albums, tracks, parts = make_audio(), {}, [], [], {}
    for name in dict.fromkeys(a[1] for a in ALBUMS):
        # The made-up big library has its own numbers, so nothing clashes with the albums and songs.
        key = str(100 + len(artists) if len(artists) < 100 else 500000 + len(artists))
        artists[name] = dict(ratingKey=key, key=f"/library/metadata/{key}/children", type="artist", title=name, thumb=f"/cover/{50 + len(artists) % 10}", addedAt=1700000000, viewCount=64 + 31 * len(artists),
                             summary="\n".join([f"{name} is a made-up band for testing -- it never played a concert, never signed a contract and has no members anyone could name. " * 5] * 6), Genre=[dict(tag=next(a[3] for a in ALBUMS if a[1] == name))])
    counter = 0
    for i, (title, artist, year, genre) in enumerate(ALBUMS):
        key, parent = str(200 + i if i < 100 else 600000 + i), artists[artist]
        albums.append(dict(ratingKey=key, key=f"/library/metadata/{key}/children", type="album", title=title, summary=f"{title} was recorded in an old boat house, mostly at night.", parentTitle=artist, parentRatingKey=parent["ratingKey"], thumb=f"/cover/{i % 60}",
                           year=year, originallyAvailableAt=f"{year}-03-0{i % 9 + 1}", addedAt=1700000000 + i * 86400, userRating=[10, None, 8, 6][i % 4], leafCount=PER_ALBUM, viewCount=[130, 1, 47, 1204][i % 4], Genre=[dict(tag=genre)] + ([dict(tag="Live")] if i % 3 == 0 else []),
                           **({"lastViewedAt": 1760000000 - i * 5000} if i % 2 == 0 else {})))
        for j in range(PER_ALBUM):
            t, f = str(1000 + counter if counter < 1000 else 700000 + counter), files[counter % len(files)]
            # The first song has lyrics: scripts/dev/neon-tides.lrc
            name = "Neon Tides" if counter == 0 else f"{SONGS[(i + j) % len(SONGS)]} ({f[0]})"
            parts[t] = f[3]
            length = 6000 if f[0] == "DSD64" else SECONDS * 1000
            tracks.append(dict(ratingKey=t, key=f"/library/metadata/{t}", type="track", title=name, parentTitle=title, parentRatingKey=key, grandparentTitle=artist, **({"originalTitle": f"{artist} feat. Mira Vale, Kestrel Arcade & Unknown Guest"} if counter % 6 == 1 else {}),
                               grandparentRatingKey=parent["ratingKey"], thumb=f"/cover/{i % 60}", index=j + 1, **({"lastViewedAt": int(time.time()) - counter * 5400} if counter % 3 == 0 else {}), parentIndex=1, duration=length, parentYear=year,
                               Media=[dict(audioCodec=f[2], container=f[1], bitrate=f[3].stat().st_size * 8 // 1000 // SECONDS, Part=[dict(key=f"/library/parts/{t}/{f[3].name}", size=f[3].stat().st_size, container=f[1])])]))
            counter += 1
    return list(artists.values()), albums, tracks, parts


def in_full(x):
    """A single entry comes with more than in the lists: the streams of its files, the label, moods and styles."""
    if x["type"] == "album": return dict(x, studio="Lantern Records", Mood=[dict(tag="Dreamy"), dict(tag="Nocturnal")], Style=[dict(tag="Synth-Pop"), dict(tag="Dream Pop")])
    if x["type"] != "track": return x
    def stream(m):
        fine, lossless = "24-96" in x["title"] or "24-192" in x["title"], m["audioCodec"] in ("flac", "alac", "pcm")
        rate = 192000 if "24-192" in x["title"] else 96000 if fine else 44100
        return dict(streamType=2, codec=m["audioCodec"], bitrate=m["bitrate"], samplingRate=rate, channels=6 if "5.1" in x["title"] else 2, loudness=-9.4, **(dict(bitDepth=24 if fine else 16) if lossless else {}))
    return dict(x, Media=[dict(m, Part=[dict(p, file=f"/volume1/Music/{x['grandparentTitle']}/{x['parentTitle']}/{x['index']:02d} {x['title']}.{p['container']}", Stream=[stream(m)]) for p in m["Part"]]) for m in x.get("Media", [])])


def fitting(query):
    """The songs a smart playlist's question asks for, the way a real server answers: conditions with push, or and pop, then the order and the limit."""
    pairs = [tuple(urllib.parse.unquote(x) for x in part.split("=", 1)) for part in query.split("&")]
    _, albums, tracks, _ = LIBRARY
    album = {a["ratingKey"]: a for a in albums}
    def value(t, key):
        of, _, name = key.rpartition(".")
        a = album[t["parentRatingKey"]]
        if name == "decade": return a["year"] // 10 * 10
        if name == "genre": return a["Genre"][0]["tag"]
        if name == "audioCodec": return "pcm" if t["Media"][0]["audioCodec"].startswith("pcm") else t["Media"][0]["audioCodec"]
        if key == "artist.title" or key == "artist.titleSort": return t["grandparentTitle"]
        x = a if of == "album" else t
        return x.get(name, x.get("title") if name == "titleSort" else None)
    def test(t, key, wanted):
        sign = next((s for s in (">>", "<<", "!", "") if key.endswith(s)))
        got = value(t, key[:-len(sign)] if sign else key)
        if key.rpartition(".")[2].startswith("title") or "originalTitle" in key: return (wanted.lower() in (got or "").lower()) == (sign == "")
        if m := re.fullmatch(r"-(\d+)(d|w|mon|y)", wanted):
            wanted = time.time() - int(m[1]) * {"d": 1, "w": 7, "mon": 30, "y": 365}[m[2]] * 86400
            return (got or 0) < wanted if sign == "<<" else (got or 0) > wanted
        if wanted == "-1": return got is None
        if sign in (">>", "<<"): return ((got or 0) > float(wanted) if sign == ">>" else got is not None and got < float(wanted) or got is None and "userRating" not in key)
        return (str(got if got is not None else 0) in wanted.split(",")) == (sign == "")
    left, order, limit = [], "titleSort", None
    for k, v in pairs:
        if k == "type": continue
        if k == "sort": order = v
        elif k == "limit": limit = int(v)
        else: left.append((k, v))
    def group(at):
        parts = [[]]
        while at < len(left):
            k, v = left[at]; at += 1
            if k == "push": inner, at = group(at); parts[-1].append(inner)
            elif k == "pop": break
            elif k == "or": parts.append([])
            else: parts[-1].append(lambda t, k=k, v=v: test(t, k, v))
        return (lambda t: any(all(c(t) for c in p) for p in parts)), at
    fits, _ = group(0)
    found = [t for t in tracks if fits(t)]
    if order.startswith("random"): random.shuffle(found)
    else:
        for part in reversed(order.split(",")):
            key, _, down = part.partition(":")
            found.sort(key=lambda t: (lambda v: (v is not None, v if v is not None else 0))(value(t, key)), reverse=down == "desc")
    return [t["ratingKey"] for t in found[:limit]]


def converted(path, kbps):
    """The song as an MP3 of that size, made once."""
    song = next((t for t in LIBRARY[2] if t["ratingKey"] == path.split("/")[-1]), None)
    if not song or not shutil.which("ffmpeg"): return None
    source = LIBRARY[3][song["Media"][0]["Part"][0]["key"].split("/")[3]]
    out = CACHE / f"small-{pathlib.Path(source).stem}-{int(kbps)}.mp3"
    if not out.exists():
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(source), "-vn", "-c:a", "libmp3lame", "-b:a", f"{int(kbps)}k", "-f", "mp3", str(out) + ".part"], check=False)
        if not os.path.exists(str(out) + ".part"): return None
        os.replace(str(out) + ".part", out)
    return out


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    chaos = False
    slow = 0
    seen = {}

    def log_message(self, *a): (ARGS.log and print(time.strftime("%T"), self.command, self.path[:150], self.headers.get("Range"), flush=True))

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
        q = {k: v[0] for k, v in urllib.parse.parse_qs(url.query, keep_blank_values=True).items()}
        p = url.path
        if self.control(p, q): return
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
            if ARGS.demo: pass
            elif n == 1071 or (n % 5 == 3 and "download" not in q): return self.reply(b"<h1>500 Internal Server Error</h1>", "text/html", 500)
        if p.startswith("/library/parts/"): return self.part(parts[p.split("/")[3]])
        # Conversions, no ranges. A real one in the size that was asked for if there's ffmpeg, otherwise always the same MP3.
        if p.startswith("/music/:/transcode"):
            self.headers.replace_header("Range", "") if self.headers.get("Range") else None
            return self.part(converted(q.get("path", ""), q.get("musicBitrate", "320")) or next(v for v in parts.values() if ".mp3" in str(v)))
        if p == "/photo/:/transcode" and ARGS.demo: return self.reply((DEMO / "covers" / f"{q['url'].split('/')[2]}.jpg").read_bytes(), "image/jpeg")
        if p == "/photo/:/transcode": return self.reply(make_cover(int(q["url"].split("/")[2]), min(int(q["width"]), 600)), "image/png")
        if p == "/identity": return self.box(machineIdentifier="demo")
        if p == "/library/sections": return self.box(Directory=[dict(key="1", type="artist", title="Music"), dict(key="2", type="movie", title="Films")])
        if p == "/library/sections/1/all":
            found = {"8": artists, "9": albums, "10": tracks}[q["type"]]
            if "artist.id" in q: found = [x for x in found if q["artist.id"] in (x.get("parentRatingKey"), x.get("grandparentRatingKey"))]
            if "track.originalTitle" in q: found = []
            if q.get("sort") == "userRating:desc": found = sorted(found, key=lambda x: -(x.get("userRating") or 0))
            elif "sort" in q and q["type"] == "10": found = sorted((x for x in found if "lastViewedAt" in x), key=lambda x: -x["lastViewedAt"])
            if "genre" in q: found = [x for x in found if x["Genre"][0]["tag"] == q["genre"]]
            total = len(found)
            if q.get("sort") == "addedAt:desc": found = sorted({"8": artists, "9": albums, "10": tracks}[q["type"]], key=lambda x: -x.get("addedAt", 0)); total = len(found)
            if "X-Plex-Container-Size" in q: found = found[int(q.get("X-Plex-Container-Start", 0)):][:int(q["X-Plex-Container-Size"])]
            return self.box(Metadata=found, totalSize=total)
        if p in ("/library/sections/1/genre", "/library/sections/1/mood", "/library/sections/1/style"):
            return self.box(Directory=[dict(key=g, title=g) for g in sorted({a["Genre"][0]["tag"] for a in albums})] if p.endswith("genre") else [dict(key=g, title=g) for g in ("Calm", "Driving", "Dreamy", "Warm")])
        if p == "/library/sections/1/folder":
            return self.box(Metadata=tracks[:8] if "parent" in q else [dict(key="/library/sections/1/folder?parent=7", title="Imports")])
        known = {x["ratingKey"]: x for x in everything}
        if p == "/library/sections/1/collections": return self.box(Metadata=[self.collection(k) for k in STATE.collections])
        if m := re.fullmatch(r"/library/collections/(\d+)/children", p): return self.box(Metadata=[known[k] for k in STATE.collections.get(m[1], dict(items=[]))["items"]])
        if p == "/playlists": return self.box(Metadata=[self.playlist(k) for k in STATE.playlists])
        if (m := re.fullmatch(r"/playlists/(\d+)", p)) and m[1] in STATE.playlists: return self.box(Metadata=[self.playlist(m[1], full=True)])
        if m := re.fullmatch(r"/playlists/(\d+)/items", p):
            if m[1] not in STATE.playlists: return self.reply(b"{}", status=404)
            return self.box(Metadata=[dict(known[k], playlistItemID=n) for n, k in self.entries(m[1])])
        if p == "/hubs/search": return self.box(Hub=[dict(Metadata=[x for x in everything if q["query"].lower() in x["title"].lower()][:25])])
        if m := re.fullmatch(r"/library/metadata/(\d+)(/children)?", p):
            if m[2]: return self.box(Metadata=[x for x in albums + tracks if x["parentRatingKey"] == m[1]])
            return self.box(Metadata=[in_full(x) for x in everything if x["ratingKey"] == m[1]])
        if p == "/:/rate":
            if q["key"] not in known: return self.reply(b"{}", status=404)
            stars = float(q["rating"])
            if stars < 0: known[q["key"]].pop("userRating", None)
            else: known[q["key"]]["userRating"] = stars
            self.note("rate", known[q["key"]]["title"], stars)
            return self.box()
        if p == "/:/timeline":
            self.note(q["state"], known.get(q["ratingKey"], {}).get("title"), int(q["time"]) // 1000)
            return self.box()
        self.reply(b"{}", status=404)

    # Changes

    def note(self, *what): STATE.log.append(" ".join(str(x) for x in what)); print(*what, flush=True)

    def control(self, p, q):
        """The tests' own addresses, and a server that isn't there. True if that was all."""
        if p.startswith("/test/"):
            what = p[6:]
            if what == "reset": STATE.reset()
            elif what == "lose": STATE.lose(q["album"])
            elif what == "find": STATE.find()
            elif what in ("off", "on", "expired"): STATE.mood = what
            text = "\n".join(STATE.log) if what == "log" else "\n".join(f"{n} {TITLES[k]}" for l in STATE.playlists.values() if l["title"] == q.get("title") for n, k in l["items"]) if what == "playlist" else STATE.mood
            self.reply(text.encode(), "text/plain")
            return True
        if STATE.mood == "off": self.close_connection = True; self.connection.close(); return True
        if STATE.mood == "expired" and p != "/identity" and not p.startswith("/photo"): self.reply(b"<h1>401 Unauthorized</h1>", "text/html", 401); return True
        return False

    def entries(self, key):
        """What's in it right now: a smart one is asked anew every time."""
        l = STATE.playlists[key]
        return [(int(key) * 10000 + n, k) for n, k in enumerate(fitting(l["query"]))] if "query" in l else l["items"]

    def playlist(self, key, full=False):
        l = dict(STATE.playlists[key]); l["items"] = self.entries(key)
        return dict(summary=l.get("summary", ""), **(dict(content=l["uri"]) if full and "uri" in l else {}), ratingKey=key, key=f"/playlists/{key}/items", type="playlist", title=l["title"], leafCount=len(l["items"]), smart=l["smart"], **({"thumb": l["thumb"]} if "thumb" in l else {}), **({"composite": f"/cover/{(int(key) * 5 % 34 if ARGS.demo else int(key) % 60):02d}"} if l["items"] else {}))

    def collection(self, key):
        c = STATE.collections[key]
        return dict(ratingKey=key, key="/x", type="collection", subtype=c["subtype"], title=c["title"], childCount=len(c["items"]), summary=c.get("summary", ""), thumb=c.get("thumb", "/cover/20"))

    def songs_in(self, uri):
        """Albums, artists and the whole library stand for their songs, as on a real server."""
        if uri.endswith(("/library/sections/1", "/library/sections/1/all")): return [t["ratingKey"] for t in LIBRARY[2]]
        keys = uri.rsplit("/", 1)[1].split(",")
        return [t["ratingKey"] for k in keys for t in LIBRARY[2] if k in (t["ratingKey"], t["parentRatingKey"], t["grandparentRatingKey"])]

    def change(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        url = urllib.parse.urlparse(self.path)
        q = {k: v[0] for k, v in urllib.parse.parse_qs(url.query, keep_blank_values=True).items()}
        p, verb = url.path, self.command
        if self.control(p, q): return
        S = STATE
        no = lambda status: self.reply(b"{}", status=status)
        if p == "/playlists" and verb == "POST":
            # Real ones want something to put in.
            if "uri" not in q: return no(400)
            key = S.number()
            if q.get("smart") == "1":
                S.playlists[key] = dict(title=q["title"], smart=True, items=[], uri=q["uri"], query=q["uri"].split("?", 1)[1])
                self.note("created smart", q["title"], S.playlists[key]["query"], len(self.entries(key)))
                return self.box(Metadata=[self.playlist(key)])
            S.playlists[key] = dict(title=q["title"], smart=False, items=[(int(S.number()), k) for k in self.songs_in(q["uri"])])
            self.note("created", q["title"], len(S.playlists[key]["items"]))
            return self.box(Metadata=[self.playlist(key)])
        if m := re.fullmatch(r"/playlists/(\d+)(/items)?(?:/(\d+))?(/move)?", p):
            l = S.playlists.get(m[1])
            if not l: return no(404)
            if m[2] and not m[3] and verb == "PUT" and l["smart"] and "?" in q["uri"]:
                l["uri"], l["query"] = q["uri"], q["uri"].split("?", 1)[1]; self.note("new rules for", l["title"], l["query"], len(self.entries(m[1])))
                return self.box(Metadata=[self.playlist(m[1])])
            if m[2] and l["smart"]: return no(400)
            if m[4]:
                at = [n for n, _ in l["items"]]
                if int(m[3]) not in at or ("after" in q and int(q["after"]) not in at): return no(404)
                entry = l["items"].pop(at.index(int(m[3])))
                l["items"].insert([n for n, _ in l["items"]].index(int(q["after"])) + 1 if "after" in q else 0, entry)
                self.note("moved in", l["title"])
            elif m[3]:
                before = len(l["items"]); l["items"] = [e for e in l["items"] if e[0] != int(m[3])]
                if len(l["items"]) == before: return no(404)
                self.note("removed from", l["title"])
            elif m[2] and verb == "DELETE": l["items"] = []; self.note("emptied", l["title"])
            elif m[2]: new = self.songs_in(q["uri"]); l["items"] += [(int(S.number()), k) for k in new]; self.note("added to", l["title"], len(new))
            elif verb == "DELETE": del S.playlists[m[1]]; self.note("deleted", l["title"])
            elif "summary" in q: l["summary"] = q["summary"]; self.note("described", l["title"], "as", q["summary"])
            else: self.note("renamed", l["title"], "to", q["title"]); l["title"] = q["title"]
            return self.box(Metadata=[self.playlist(m[1])] if m[1] in S.playlists else [])
        if (m := re.fullmatch(r"/library/metadata/(\d+)/posters", p)) and verb == "POST":
            l = S.playlists.get(m[1]) or S.collections.get(m[1])
            if not l or not body.startswith(b"\xff\xd8"): return no(400)
            l["thumb"] = "/cover/33"; self.note("picture for", l["title"], self.headers.get("Content-Type"))
            return self.box()
        if (m := re.fullmatch(r"/library/metadata/(\d+)/thumb", p)) and verb == "DELETE":
            l = S.playlists.get(m[1]) or S.collections.get(m[1])
            if not l: return no(404)
            l.pop("thumb", None); self.note("no picture for", l["title"])
            return self.box()
        if (m := re.fullmatch(r"/library/metadata/(\d+)/prefs", p)) and m[1] in S.collections: return self.box()
        if m := re.fullmatch(r"/library/collections/(\d+)/items/(\d+)/move", p):
            c = S.collections.get(m[1])
            if not c or m[2] not in c["items"] or ("after" in q and q["after"] not in c["items"]): return no(404)
            c["items"].remove(m[2]); c["items"].insert(c["items"].index(q["after"]) + 1 if "after" in q else 0, m[2])
            self.note("moved in collection", c["title"])
            return self.box()
        if p == "/library/collections" and verb == "POST":
            key = S.number(); S.collections[key] = dict(title=q["title"], subtype={"8": "artist", "9": "album"}[q["type"]], items=q["uri"].rsplit("/", 1)[1].split(","))
            self.note("created collection", q["title"])
            return self.box(Metadata=[self.collection(key)])
        if m := re.fullmatch(r"/library/collections/(\d+)(/items)?(?:/(\d+))?", p):
            c = S.collections.get(m[1])
            if not c: return no(404)
            if m[3]: c["items"].remove(m[3])
            elif m[2]: c["items"] += [k for k in q["uri"].rsplit("/", 1)[1].split(",") if k not in c["items"]]
            else: del S.collections[m[1]]
            self.note("collection", verb, c["title"], m[3] or "")
            return self.box()
        if (m := re.fullmatch(r"/library/metadata/(\d+)", p)) and m[1] in S.collections and "title.value" in q:
            S.collections[m[1]]["title"] = q["title.value"]; self.note("renamed collection to", q["title.value"])
            return self.box()
        if (m := re.fullmatch(r"/library/metadata/(\d+)", p)) and m[1] in S.collections and "summary.value" in q:
            S.collections[m[1]]["summary"] = q["summary.value"]; self.note("described", S.collections[m[1]]["title"], "as", q["summary.value"])
            return self.box()
        no(404)

    do_POST = do_PUT = do_DELETE = change


class State:
    """What can be changed. The library's own entries only change their rating."""
    def __init__(self): self.reset()

    def number(self): self.last += 1; return str(self.last)

    lost = []
    def lose(self, title):
        """An album that isn't in the library anymore, for /test/find to bring back."""
        _, albums, tracks, _ = LIBRARY
        gone = [x for x in albums if x["title"] == title] + [x for x in tracks if x["parentTitle"] == title]
        State.lost += [(x, (albums if x["type"] == "album" else tracks).index(x)) for x in gone]
        keys = {x["ratingKey"] for x in gone}
        albums[:] = [x for x in albums if x["ratingKey"] not in keys]; tracks[:] = [x for x in tracks if x["ratingKey"] not in keys]
        for l in self.playlists.values(): l["items"] = [e for e in l["items"] if e[1] not in keys]
        for c in self.collections.values(): c["items"] = [k for k in c["items"] if k not in keys]
    def find(self):
        for x, at in State.lost: (LIBRARY[1] if x["type"] == "album" else LIBRARY[2]).insert(at, x)
        State.lost = []

    def reset(self):
        self.find()
        artists, albums, tracks, _ = LIBRARY
        for x in artists + albums + tracks:
            if "_rating" not in x: x["_rating"] = x.get("userRating")
            if x["_rating"] is None: x.pop("userRating", None)
            else: x["userRating"] = x["_rating"]
        self.last, self.mood, self.log = 3000, "on", []
        def filled(title, picked, smart=False): return dict(title=title, smart=smart, items=[(int(self.number()), t["ratingKey"]) for t in picked])
        self.playlists = {"800": filled("All Formats", tracks[:len(FORMATS) + 4]), "801": filled("Running", tracks[5:17]), "802": filled("Endless", tracks[:72] * 10), "803": filled("Fresh Finds", tracks[20:29], smart=True)}
        if ARGS.demo:
            pick = lambda n, of, start: [tracks[(start + k * of) % len(tracks)] for k in range(n)]
            self.playlists = {"800": filled("Sunday Morning", pick(24, 11, 20)), "801": filled("Long Drives", pick(38, 7, 3)), "802": filled("Cooking for Friends", pick(31, 13, 90)), "803": filled("Recently Loved", pick(18, 17, 40), smart=True), "804": filled("Focus", pick(42, 5, 160))}
        self.collections = {"900": dict(title="Late Nights", subtype="album", items=[a["ratingKey"] for a in albums[:4]])}


PER_ALBUM = 6

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=32499)
    ap.add_argument("--chaos", action="store_true")
    ap.add_argument("--slow", type=int, default=0)
    ap.add_argument("--big", type=int, default=0, help="this many albums in all, to see how a large library behaves")
    ap.add_argument("--songs", type=int, default=6, help="songs in every album")
    ap.add_argument("--log", action="store_true", help="every request")
    ap.add_argument("--demo", action="store_true", help="invented albums with real pictures, for screenshots")
    ARGS = args = ap.parse_args()
    PER_ALBUM = args.songs
    # Made-up albums by made-up artists, about seven each, after the real twelve.
    words = ["Amber", "Static", "Harbour", "Echo", "Velvet", "Paper", "Glass", "Copper", "Signal", "Orbit", "Tide", "Atlas", "Field", "Moon", "Radio", "Season"]
    genres = sorted({a[3] for a in ALBUMS})
    for n in range(max(args.big - len(ALBUMS), 0)):
        ALBUMS.append((f"{words[n % 16]} {words[n // 16 % 16]} {n}", f"Band {n // 7}", 1970 + n % 55, genres[n % len(genres)]))
    LIBRARY = demo_library() if args.demo else library()
    # Some songs you like.
    if not args.demo:
      for n, stars in ((0, 10), (3, 8), (7, 10), (12, 6), (20, 9), (31, 2)): LIBRARY[2][n]["userRating"] = stars
    LIBRARY[0][0]["userRating"] = 10
    for t in LIBRARY[2]:
        for part in t["Media"][0]["Part"]: part["file"] = f"/volume1/Music/{t['grandparentTitle']}/{t['parentTitle']}/{t['index']:02d} {t['title']}.{part['container']}"
    TITLES = {t["ratingKey"]: t["title"] for t in LIBRARY[2]}
    STATE = State()
    Handler.chaos = args.chaos
    Handler.slow = args.slow
    class Server(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
    print(f"http://127.0.0.1:{args.port}" + (" (chaos)" if args.chaos else ""), flush=True)
    Server(("127.0.0.1", args.port), Handler).serve_forever()
