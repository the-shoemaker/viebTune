#!/usr/bin/env python3
"""Hands out music files over a pretended bad connection, for measuring how soon a song starts and how well it holds up.

    scripts/dev/slow-net.py <folder> [--port 32470] [--rtt MS] [--kbps N] [--tls ROUNDTRIPS] [--gap EVERY,SECONDS]

Every new connection costs its round trips, every request one more, and data starts slowly and gets faster, as on a real line.
--gap: nothing at all comes for so many seconds, every so many seconds, as in a tunnel."""
import argparse, http.server, pathlib, re, socket, threading, time

ap = argparse.ArgumentParser()
ap.add_argument("folder"); ap.add_argument("--port", type=int, default=32470); ap.add_argument("--rtt", type=float, default=60)
ap.add_argument("--kbps", type=float, default=20000); ap.add_argument("--tls", type=int, default=2); ap.add_argument("--gap", default="")
A = ap.parse_args()
RTT, RATE = A.rtt / 1000, A.kbps * 125
EVERY, GAP = (float(x) for x in A.gap.split(",")) if A.gap else (0, 0)
began, line, free = time.time(), threading.Lock(), 0.0


def gap():
    """In a tunnel: wait until it ends."""
    if EVERY:
        t = (time.time() - began) % (EVERY + GAP)
        if t > EVERY: time.sleep(EVERY + GAP - t)


def pay(size):
    """All connections share one line."""
    global free
    with line:
        now = time.time(); free = max(free, now) + size / RATE; wait = free - now
    if wait > 0: time.sleep(wait)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *_): pass
    def setup(self):
        super().setup()
        self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 16384)
        time.sleep(RTT * (1 + A.tls)); self.window = 14600
        print(f"{time.time() - began:7.2f} new connection", flush=True)
    def do_GET(self):
        time.sleep(RTT); gap()
        path = pathlib.Path(A.folder) / self.path.split("?")[0].lstrip("/")
        if not path.is_file():
            self.send_response(200); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok"); return
        data, asked = path.read_bytes(), self.headers.get("Range")
        start = int(re.match(r"bytes=(\d+)-", asked)[1]) if asked else 0
        print(f"{time.time() - began:7.2f} {path.name} from {start}", flush=True)
        self.send_response(206 if asked else 200)
        self.send_header("Content-Length", str(len(data) - start)); self.send_header("Accept-Ranges", "bytes")
        if asked: self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        self.end_headers()
        at = start
        try:
            while at < len(data):
                round_began, sent = time.time(), 0
                while sent < self.window and at < len(data):
                    piece = data[at:at + min(4096, self.window - sent)]
                    gap(); pay(len(piece)); self.wfile.write(piece); at += len(piece); sent += len(piece)
                rest = RTT - (time.time() - round_began)
                if rest > 0 and at < len(data): time.sleep(rest)
                self.window = min(self.window * 2, 4 << 20)
        except OSError: self.close_connection = True


class Server(http.server.ThreadingHTTPServer): daemon_threads = True; request_queue_size = 64


Server(("127.0.0.1", A.port), Handler).serve_forever()
