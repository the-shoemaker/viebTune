# Passes everything on, but goes silent in the middle of songs the first two times each is asked for.
import http.server, urllib.request, time, collections, sys, socketserver
seen=collections.Counter()
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*a): pass
    def do_GET(self):
        r=urllib.request.Request('http://127.0.0.1:32499'+self.path, headers={k:v for k,v in self.headers.items() if k.lower() not in('host','connection')})
        try: u=urllib.request.urlopen(r)
        except urllib.error.HTTPError as e: u=e
        body=u.read(); song='/parts/' in self.path
        self.send_response(u.status)
        for k in('Content-Type','Content-Range','Accept-Ranges','ETag','Last-Modified'):
            if u.headers.get(k): self.send_header(k,u.headers[k])
        self.send_header('Content-Length',str(len(body))); self.end_headers()
        p=self.path.split('?')[0]
        if song:
            seen[p]+=1; print(time.strftime('%X'),p,seen[p],self.headers.get('Range'),flush=True)
            if seen[p]<=2:
                self.wfile.write(body[:len(body)//3]); self.wfile.flush(); time.sleep(600); return
        try: self.wfile.write(body)
        except Exception: pass
class S(socketserver.ThreadingMixIn,http.server.HTTPServer): daemon_threads=True
S(('127.0.0.1',32490),H).serve_forever()
