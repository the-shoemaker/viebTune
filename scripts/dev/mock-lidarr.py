#!/usr/bin/env python3
"""A small fake Lidarr for trying requests without one:

    python3 scripts/dev/mock-lidarr.py            # http://127.0.0.1:32495, API key "demo"
    VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_LIDARR="http://127.0.0.1:32495 demo" /Applications/viebTune.app/Contents/MacOS/viebTune

Search "paper", "juniper", "kestrel" or "mira". What's requested shows up in the queue and downloads slowly.
With --gate it stands behind a pretend Cloudflare Access: a browser has to sign in first.
"""
import json, struct, sys, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
PORT = int(ARGS[0]) if ARGS else 32495
GATE = "--gate" in sys.argv
KEY = "demo"

ARTISTS = {
    "a-paper": "The Paper Lanterns", "a-kestrel": "Kestrel Arcade", "a-mira": "Mira Vale", "a-juniper": "Juniper Rowe", "a-band": "The Juniper Road Band",
}
ALBUMS = [  # id, title, artist, date, type, colours
    ("b-glass", "Glass Harbour", "a-paper", "2026-03-06", "Album", ((40, 90, 140), (220, 180, 120))),
    ("b-neon", "Neon Tides", "a-paper", "2024-05-01", "Album", ((30, 120, 90), (200, 90, 50))),
    ("b-static", "Static Bloom", "a-kestrel", "2025-09-12", "EP", ((120, 40, 160), (250, 200, 80))),
    ("b-ferry", "Night Ferry", "a-mira", "2021-11-19", "Album", ((20, 30, 60), (90, 140, 200))),
    ("b-low", "Lowlight", "a-juniper", "2019-02-01", "Album", ((160, 60, 40), (240, 220, 200))),
    ("b-small", "Small Hours", "a-juniper", "2023-07-07", "Single", ((60, 60, 60), (200, 200, 190))),
]
# In Lidarr already: id, monitored, and how far its download is.
known = {"b-ferry": {"id": 7, "monitored": True}, "b-static": {"id": 8, "monitored": True}}  # Static Bloom: wanted, nothing found yet
queue = {7: time.time() - 20}
added_artists = {}
next_id = [100]


def png(top, bottom, size=300, height=300):
    rows = b"".join(b"\x00" + bytes(c for x in range(size) for c in [int(top[i] + (bottom[i] - top[i]) * (y / height) * (0.6 + 0.4 * x / size)) for i in range(3)]) for y in range(height))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


COVERS = {a[0]: png(*a[5]) for a in ALBUMS}
# Pictures of artists come in every shape.
COVERS.update({k: png((90, 80, 70), (200, 190, 170), *shape) for k, shape in zip(ARTISTS, [(300, 450), (300, 300), (450, 300), (300, 450), (450, 300)])})


def artist_json(aid):
    data = {"foreignArtistId": aid, "artistName": ARTISTS[aid], "images": [{"coverType": "poster", "remoteUrl": f"http://127.0.0.1:{PORT}/cover/{aid}.png"}], "monitored": False}
    if aid in added_artists: data.update(added_artists[aid])
    return data


def album_json(a):
    data = {"foreignAlbumId": a[0], "title": a[1], "releaseDate": a[3] + "T00:00:00Z", "albumType": a[4], "monitored": False,
            "artist": artist_json(a[2]), "images": [{"coverType": "cover", "remoteUrl": f"http://127.0.0.1:{PORT}/cover/{a[0]}.png"}],
            "statistics": {"trackFileCount": 0, "totalTrackCount": 10}}
    if a[0] in known:
        data.update(known[a[0]])
    return data


def by_id(i):
    return next((album_json(a) for a in ALBUMS if known.get(a[0], {}).get("id") == i), None)


def matches(term, *names):
    words = term.lower().split()
    return all(any(w in n.lower() for n in names) for w in words)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def send(self, code, body):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "image/png" if isinstance(body, bytes) else "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def gated(self):
        """Like Cloudflare Access: off to another address to sign in, then back with a cookie."""
        url = urlparse(self.path)
        if url.path == "/cdn-cgi/access/login":
            page = f'<html><head><title>Sign in ・ Cloudflare Access</title></head><body><h1>Pretend Access</h1><a id="go" href="http://127.0.0.1:{PORT}/cdn-cgi/access/authorized">Let me in</a></body></html>'.encode()
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(page))); self.end_headers(); self.wfile.write(page)
            return True
        if url.path == "/cdn-cgi/access/authorized":
            self.send_response(302); self.send_header("Set-Cookie", "CF_Authorization=ok; Path=/; HttpOnly"); self.send_header("Location", "/"); self.end_headers()
            return True
        if not GATE or url.path.startswith("/cover/") or "CF_Authorization=ok" in (self.headers.get("Cookie") or ""):
            if url.path == "/":
                page = b"<html><head><title>Lidarr</title></head><body>Lidarr</body></html>"
                self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(page))); self.end_headers(); self.wfile.write(page)
                return True
            return False
        self.send_response(302); self.send_header("Location", f"http://localhost:{PORT}/cdn-cgi/access/login"); self.end_headers()
        return True

    def authorised(self):
        if self.gated(): return False
        if self.headers.get("X-Api-Key") == KEY: return True
        self.send(401, {"message": "Unauthorized"})
        return False

    def do_GET(self):
        url = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if self.gated(): return
        if url.path.startswith("/cover/"):
            return self.send(200, COVERS.get(url.path[7:-4], COVERS["b-glass"]))
        if not self.authorised(): return
        p = url.path
        if p == "/api/v1/system/status": return self.send(200, {"appName": "Lidarr", "version": "2.9.6.4552"})
        if p == "/api/v1/rootfolder": return self.send(200, [{"id": 1, "path": "/music", "defaultQualityProfileId": 2, "defaultMetadataProfileId": 1}])
        if p == "/api/v1/qualityprofile": return self.send(200, [{"id": 1, "name": "Any"}, {"id": 2, "name": "Lossless"}])
        if p == "/api/v1/metadataprofile": return self.send(200, [{"id": 1, "name": "Standard"}])
        if p == "/api/v1/album/lookup":
            time.sleep(0.6)  # MusicBrainz takes a moment
            return self.send(200, [album_json(a) for a in ALBUMS if matches(q.get("term", ""), a[1], ARTISTS[a[2]])])
        if p == "/api/v1/artist/lookup":
            return self.send(200, [artist_json(k) for k, n in ARTISTS.items() if matches(q.get("term", ""), n)])
        if p == "/api/v1/queue":
            for i, t in list(queue.items()):
                if time.time() - t > 40:  # done: out of the queue, files there
                    del queue[i]
                    for v in known.values():
                        if v["id"] == i: v["statistics"] = {"trackFileCount": 10, "totalTrackCount": 10}
            records = [{"albumId": i, "size": 100.0, "sizeleft": max(0.0, 100.0 - (time.time() - t) * 2.5), "status": "downloading", "album": by_id(i)} for i, t in queue.items()]
            return self.send(200, {"page": 1, "pageSize": 200, "totalRecords": len(records), "records": records})
        if p == "/api/v1/wanted/missing":
            records = [by_id(v["id"]) for v in known.values() if v.get("monitored") and v["id"] not in queue and v.get("statistics", {}).get("trackFileCount", 0) == 0]
            return self.send(200, {"page": 1, "pageSize": 100, "totalRecords": len(records), "records": records})
        self.send(404, {"message": "NotFound"})

    def body(self):
        return json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"null")

    def do_POST(self):
        if not self.authorised(): return
        p, body = urlparse(self.path).path, self.body()
        time.sleep(1.2)  # the real one looks things up first
        print("POST", p, json.dumps(body)[:400], flush=True)
        if p == "/api/v1/album":
            fid = body.get("foreignAlbumId")
            if fid in known: return self.send(400, [{"propertyName": "ForeignAlbumId", "errorMessage": "This album has already been added."}])
            artist = body.get("artist", {})
            if not artist.get("rootFolderPath") or not artist.get("qualityProfileId"): return self.send(400, [{"errorMessage": "Root folder and quality profile are needed."}])
            next_id[0] += 1
            known[fid] = {"id": next_id[0], "monitored": True}
            queue[next_id[0]] = time.time()
            return self.send(201, {**body, "id": next_id[0]})
        if p == "/api/v1/artist":
            fid = body.get("foreignArtistId")
            next_id[0] += 1
            added_artists[fid] = {"id": next_id[0], "monitored": True}
            return self.send(201, {**body, "id": next_id[0]})
        if p == "/api/v1/command": return self.send(201, {"id": 1, "name": body.get("name"), "status": "queued"})
        self.send(404, {"message": "NotFound"})

    def do_PUT(self):
        if not self.authorised(): return
        p, body = urlparse(self.path).path, self.body()
        print("PUT", p, json.dumps(body)[:400], flush=True)
        if p == "/api/v1/album/monitor":
            for aid in body.get("albumIds", []):
                for v in known.values():
                    if v["id"] == aid: v["monitored"] = body.get("monitored", True)
            return self.send(202, [])
        if p.startswith("/api/v1/artist/"): return self.send(202, body)
        self.send(404, {"message": "NotFound"})


print(f"Fake Lidarr on http://127.0.0.1:{PORT}, API key {KEY}" + (", behind a pretend Cloudflare Access" if GATE else ""), flush=True)
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
