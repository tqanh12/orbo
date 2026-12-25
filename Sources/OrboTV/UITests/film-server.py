#!/usr/bin/env python3
"""Serves the test films of the simulator test on 127.0.0.1:8099, with byte ranges (the players need them). Usage: film-server.py FOLDER"""
import http.server, os, re, sys

class H(http.server.SimpleHTTPRequestHandler):
    def do_HEAD(self): self.answer(False)
    def do_GET(self): self.answer(True)
    def answer(self, body):
        path = self.translate_path(self.path)
        if not os.path.isfile(path): return self.send_error(404)
        size = os.path.getsize(path); a, b = 0, size - 1
        m = re.match(r"bytes=(\d*)-(\d*)$", self.headers.get("Range") or "")
        if m and (m[1] or m[2]):
            if m[1]: a = int(m[1]); b = min(b, int(m[2])) if m[2] else b
            else: a = max(0, size - int(m[2]))
            if a >= size: return self.send_error(416)
        self.send_response(206 if m else 200)
        self.send_header("Content-Type", {"mp4": "video/mp4", "mkv": "video/x-matroska"}.get(path.rsplit(".", 1)[-1], "application/octet-stream"))
        self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(b - a + 1))
        if m: self.send_header("Content-Range", f"bytes {a}-{b}/{size}")
        self.end_headers()
        if not body: return
        with open(path, "rb") as f:
            f.seek(a); left = b - a + 1
            try:
                while left > 0:
                    d = f.read(min(65536, left))
                    if not d: break
                    self.wfile.write(d); left -= len(d)
            except (BrokenPipeError, ConnectionResetError): pass
    def log_message(self, *a): pass

os.chdir(sys.argv[1])
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
