#!/usr/bin/env python3
"""A small fake Jellyfin server with the library of mock-plex.py. Playlists, collections and favourites really change.

    scripts/dev/mock-jellyfin.py [--port 32498]
    VIEBTUNE_SERVER=http://127.0.0.1:32498 VIEBTUNE_JELLYFIN=demo:demo …/viebTune
    VIEBTUNE_SERVER=http://127.0.0.1:32499,http://127.0.0.1:32498 VIEBTUNE_JELLYFIN=demo:demo …/viebTune     next to the Plex one

/test/reset, /test/off, /test/on, /test/expired, /test/log and /test/playlist?title=… work as in mock-plex.py.
"""
import base64, argparse, http.server, importlib.util, json, pathlib, re, socketserver, time, urllib.parse

spec = importlib.util.spec_from_file_location("mock_plex", pathlib.Path(__file__).with_name("mock-plex.py"))
plex = importlib.util.module_from_spec(spec); spec.loader.exec_module(plex)
stamp = lambda at: time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(at)) + ".1234567Z"


class State:
    def __init__(self): self.reset()
    def number(self): self.last += 1; return f"e{self.last:031x}"
    def reset(self):
        self.last, self.mood, self.log = 1, "on", []
        def filled(title, picked): return dict(title=title, items=[(self.number(), "j" + t["ratingKey"]) for t in picked])
        self.playlists = {"p1": filled("Sunday", TRACKS[10:18]), "p2": filled("Endless", TRACKS[:72] * 10)}
        self.collections = {"c1": dict(title="Late Nights", items=["j" + a["ratingKey"] for a in ALBUMS[:4]])}
        self.favorites = {"j" + x["ratingKey"] for x in (TRACKS[2], TRACKS[9], TRACKS[15], ALBUMS[1], ARTISTS[0])}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *_): pass
    def reply(self, body, kind="application/json", status=200, headers={}):
        self.send_response(status)
        for k, v in {"Content-Type": kind, "Content-Length": str(len(body)), **headers}.items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def json(self, what, status=200): self.reply(json.dumps(what).encode(), status=status)
    def note(self, *what): STATE.log.append(" ".join(str(x) for x in what)); print(*what, flush=True)
    def list(self, found, q):
        found = [x for x in found if x]
        if "searchTerm" in q: found = [x for x in found if q["searchTerm"].lower() in x["Name"].lower()]
        if "IsFavorite" in q.get("Filters", ""): found = [x for x in found if x["UserData"]["IsFavorite"]]
        if "IsPlayed" in q.get("Filters", ""): found = [x for x in found if x["UserData"].get("LastPlayedDate")]
        key = {"SortName": lambda x: x["Name"], "DatePlayed": lambda x: x["UserData"].get("LastPlayedDate") or "", "DateCreated": lambda x: x.get("DateCreated", "")}.get(q.get("SortBy", ""))
        if key: found = sorted(found, key=key, reverse=q.get("SortOrder") == "Descending")
        total, start = len(found), int(q.get("StartIndex", 0))
        found = found[start:][:int(q.get("Limit", 100000))]
        self.json(dict(Items=found, TotalRecordCount=total, StartIndex=start))

    # The same library in Jellyfin's words
    def user(self, key, x): return dict(IsFavorite=key in STATE.favorites, PlayCount=x.get("viewCount", 0), **({"LastPlayedDate": stamp(x["lastViewedAt"])} if x.get("lastViewedAt") else {}))
    def artist(self, a):
        k = "j" + a["ratingKey"]
        return dict(Id=k, Name=a["title"], Type="MusicArtist", IsFolder=True, Genres=[a["Genre"][0]["tag"]], ImageTags=dict(Primary=a["thumb"].split("/")[2]), UserData=self.user(k, a), DateCreated=stamp(a["addedAt"]))
    def album(self, a):
        k, by = "j" + a["ratingKey"], dict(Id="j" + a["parentRatingKey"], Name=a["parentTitle"])
        return dict(Id=k, Name=a["title"], Type="MusicAlbum", IsFolder=True, AlbumArtists=[by], ArtistItems=[by], AlbumArtist=by["Name"], ProductionYear=a["year"], PremiereDate=a["originallyAvailableAt"] + "T00:00:00.0000000Z", ChildCount=6,
                    Genres=[a["Genre"][0]["tag"]], ImageTags=dict(Primary=a["thumb"].split("/")[2]), UserData=self.user(k, a), DateCreated=stamp(a["addedAt"]))
    def track(self, t, entry=None):
        k, by, m = "j" + t["ratingKey"], dict(Id="j" + t["grandparentRatingKey"], Name=t["grandparentTitle"]), t["Media"][0]
        return dict(Id=k, Name=t["title"], Type="Audio", IsFolder=False, Path=f"/music/{t['grandparentTitle']}/{t['parentTitle']}/{t['index']:02d} {t['title']}.{m['container']}", Album=t["parentTitle"], AlbumId="j" + t["parentRatingKey"], AlbumPrimaryImageTag=t["thumb"].split("/")[2], AlbumArtists=[by], ArtistItems=[by], AlbumArtist=by["Name"],
                    IndexNumber=t["index"], ParentIndexNumber=1, RunTimeTicks=t["duration"] * 10000, ProductionYear=t["parentYear"], UserData=self.user(k, t), DateCreated=stamp(1700000000 + int(t["ratingKey"])),
                    MediaSources=[dict(Id=k, Size=m["Part"][0]["size"], Container=m["container"], Bitrate=m["bitrate"] * 1000, MediaStreams=[dict(Type="Audio", Codec=m["audioCodec"])])], **({"PlaylistItemId": entry} if entry else {}))
    def playlist(self, k):
        l = STATE.playlists[k]
        return dict(Id=k, Name=l["title"], Type="Playlist", MediaType="Audio", IsFolder=True, ChildCount=len(l["items"]), ImageTags=dict(Primary=l.get("picture", "30")) if l["items"] or "picture" in l else {}, UserData=dict(IsFavorite=k in STATE.favorites), DateCreated=stamp(1700000000), Overview=l.get("text", ""), ProviderIds={})
    def collection(self, k):
        c = STATE.collections[k]
        return dict(Id=k, Name=c["title"], Type="BoxSet", IsFolder=True, ChildCount=len(c["items"]), ImageTags=dict(Primary=c["picture"]) if "picture" in c else {}, UserData=dict(IsFavorite=False), Overview=c.get("text", ""), ProviderIds={})
    def one(self, k):
        if k in STATE.playlists: return self.playlist(k)
        if k in STATE.collections: return self.collection(k)
        x = KNOWN.get(k)
        return None if not x else {"artist": self.artist, "album": self.album, "track": self.track}[x["type"]](x)

    def handle_all(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        body = json.loads(raw) if raw and "json" in (self.headers.get("Content-Type") or "json") else {}
        url = urllib.parse.urlparse(self.path); p, verb = url.path, self.command
        q = {k: v[0] for k, v in urllib.parse.parse_qs(url.query).items()}
        if p.startswith("/test/"):
            what = p[6:]
            if what == "reset": STATE.reset()
            elif what in ("off", "on", "expired"): STATE.mood = what
            text = "\n".join(STATE.log) if what == "log" else "\n".join(KNOWN[k]["title"] for l in STATE.playlists.values() if l["title"] == q.get("title") for _, k in l["items"]) if what == "playlist" else STATE.mood
            return self.reply(text.encode(), "text/plain")
        if STATE.mood == "off": self.close_connection = True; return self.connection.close()
        if STATE.mood == "expired" and "/Images/" not in p and p != "/System/Info/Public": return self.reply(b"", status=401)
        ok = lambda: self.reply(b"", status=204)
        no = lambda status=404: self.reply(b"{}", status=status)
        if p == "/System/Info/Public": return self.json(dict(ServerName="Garage", Id="jellydemo", Version="10.10.0", ProductName="Jellyfin Server"))
        if p == "/Users/AuthenticateByName": return self.json(dict(AccessToken="demo", ServerId="jellydemo", User=dict(Id="u1", Name=body.get("Username")))) if body.get("Pw") == "demo" else no(401)
        if "/Images/" not in p and "demo" not in (self.headers.get("Authorization") or "") + (self.headers.get("X-Emby-Token") or ""): return no(401)
        if p == "/DisplayPreferences/viebtune":
            if verb == "POST": STATE.notes = body["CustomPrefs"]; self.note("kept settings", len(STATE.notes["settings"])); return ok()
            return self.json(dict(Id="x", Client=q.get("client"), CustomPrefs=getattr(STATE, "notes", {})))
        if p == "/UserViews": return self.json(dict(Items=[dict(Id="m1", Name="Music", CollectionType="music"), dict(Id="m2", Name="Films", CollectionType="movies")]))
        if p in ("/Artists/AlbumArtists", "/Artists"):
            return self.list([self.artist(a) for a in ARTISTS if q.get("Genres") in (None, a["Genre"][0]["tag"])], q)
        if p == "/MusicGenres": return self.json(dict(Items=[dict(Name=g, Id=g) for g in sorted({a[3] for a in plex.ALBUMS})]))
        if p == "/Items" and verb == "GET":
            kinds, parent = q.get("IncludeItemTypes", "").split(","), q.get("ParentId")
            if parent in STATE.collections: return self.list([self.one(k) for k in STATE.collections[parent]["items"]], q)
            if "Playlist" in kinds: return self.list([self.playlist(k) for k in STATE.playlists], q)
            if "BoxSet" in kinds: return self.list([self.collection(k) for k in STATE.collections], q)
            if "ContributingArtistIds" in q: return self.list([], q)
            by = q.get("AlbumArtistIds")
            if "MusicAlbum" in kinds: return self.list([self.album(a) for a in ALBUMS if by in (None, "j" + a["parentRatingKey"]) and q.get("Genres") in (None, a["Genre"][0]["tag"])], q)
            if "Audio" in kinds: return self.list([self.track(t) for t in TRACKS if by in (None, "j" + t["grandparentRatingKey"]) and parent in (None, "m1", "j" + t["parentRatingKey"])], q)
            if parent == "m1": return self.list([self.artist(a) for a in ARTISTS], q)
            return self.list([self.album(a) for a in ALBUMS if "j" + a["parentRatingKey"] == parent] or [self.track(t) for t in TRACKS if "j" + t["parentRatingKey"] == parent], q)
        if (m := re.fullmatch(r"/Items/(\w+)/Images/Primary", p)) and verb != "GET":
            l = STATE.playlists.get(m[1]) or STATE.collections.get(m[1])
            if not l: return no()
            if verb == "DELETE": l.pop("picture", None); self.note("no picture for", l["title"]); return ok()
            if not base64.b64decode(raw).startswith(b"\xff\xd8"): return no(400)
            l["picture"] = "33"; self.note("picture for", l["title"], self.headers.get("Content-Type"))
            return ok()
        if m := re.fullmatch(r"/Items/(\w+)/Images/Primary", p): return self.reply(plex.make_cover(int(q.get("tag", "1")), min(int(q.get("fillWidth", 400)), 600)), "image/png")
        if m := re.fullmatch(r"/Items/(\w+)/InstantMix", p): return self.list([self.track(t) for t in TRACKS[20:40]], q)
        if (m := re.fullmatch(r"/Audio/(\w+)/stream", p)) or (m := re.fullmatch(r"/Items/(\w+)/Download", p)): return self.part(PARTS[m[1][1:]])
        if m := re.fullmatch(r"/Audio/(\w+)/stream.mp3", p): return self.part(next(v for v in PARTS.values() if str(v).endswith(".mp3")))
        if m := re.fullmatch(r"/Items/(\w+)", p):
            if verb == "GET": found = self.one(m[1]); return self.json(found) if found else no()
            if verb == "DELETE":
                gone = STATE.playlists.pop(m[1], None) or STATE.collections.pop(m[1], None)
                if gone: self.note("deleted", gone["title"])
                return ok() if gone else no()
            # The whole entry has to come back, or it would lose the rest.
            l = STATE.playlists.get(m[1]) or STATE.collections.get(m[1])
            if l and "Overview" in body and "ProviderIds" in body:
                if l["title"] != body["Name"]: self.note("renamed collection to", body["Name"])
                if l.get("text", "") != body["Overview"]: self.note("described", body["Name"], "as", body["Overview"])
                l["title"], l["text"] = body["Name"], body["Overview"]
                return ok()
            return no(400)
        if p == "/Playlists" and verb == "POST":
            k = STATE.number(); STATE.playlists[k] = dict(title=body["Name"], items=[(STATE.number(), i) for i in body["Ids"]])
            self.note("created", body["Name"], len(body["Ids"]), "public" if body.get("IsPublic", True) else "private")
            return self.json(dict(Id=k))
        if m := re.fullmatch(r"/Playlists/(\w+)(/Items)?(?:/(\w+)/Move/(\d+))?", p):
            l = STATE.playlists.get(m[1])
            if not l: return no()
            if m[3]:
                at = [e for e, _ in l["items"]]
                if m[3] not in at: return no()
                entry = l["items"].pop(at.index(m[3])); l["items"].insert(int(m[4]), entry); self.note("moved in", l["title"])
            elif m[2] and verb == "GET": return self.list([self.track(KNOWN[k], e) for e, k in l["items"]], {})
            elif m[2] and verb == "DELETE":
                gone = q["entryIds"].split(","); l["items"] = [e for e in l["items"] if e[0] not in gone]; self.note("removed from", l["title"], len(gone))
            elif m[2]: new = q["ids"].split(","); l["items"] += [(STATE.number(), k) for k in new]; self.note("added to", l["title"], len(new))
            else: self.note("renamed", l["title"], "to", body["Name"]); l["title"] = body["Name"]
            return ok()
        if p == "/Collections": k = STATE.number(); STATE.collections[k] = dict(title=q["name"], items=q["ids"].split(",")); self.note("created collection", q["name"]); return self.json(dict(Id=k))
        if m := re.fullmatch(r"/Collections/(\w+)/Items", p):
            c = STATE.collections[m[1]]; ids = q["ids"].split(",")
            c["items"] = [k for k in c["items"] if k not in ids] + (ids if verb == "POST" else []); self.note("collection", verb, c["title"])
            return ok()
        if m := re.fullmatch(r"/UserFavoriteItems/(\w+)", p):
            (STATE.favorites.add if verb == "POST" else STATE.favorites.discard)(m[1]); self.note("favorite" if verb == "POST" else "no favorite", (KNOWN.get(m[1]) or {}).get("title", m[1]))
            return self.json(dict(IsFavorite=verb == "POST"))
        if p.startswith("/Sessions/Playing"):
            self.note({"/Sessions/Playing": "playing", "/Sessions/Playing/Progress": "progress", "/Sessions/Playing/Stopped": "stopped"}[p], KNOWN[body["ItemId"]]["title"], body["PositionTicks"] // 10_000_000)
            return ok()
        if p == "/Sessions/Logout": self.note("signed out"); return ok()
        no()
    do_GET = do_POST = do_PUT = do_DELETE = handle_all
    chaos, slow, seen = False, 0, {}
    part = plex.Handler.part


if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--port", type=int, default=32498); args = ap.parse_args()
    ARTISTS, ALBUMS, TRACKS, PARTS = plex.library()
    KNOWN = {"j" + x["ratingKey"]: x for x in ARTISTS + ALBUMS + TRACKS}
    STATE = State()
    class Server(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
    print(f"http://127.0.0.1:{args.port}", flush=True)
    Server(("127.0.0.1", args.port), Handler).serve_forever()
