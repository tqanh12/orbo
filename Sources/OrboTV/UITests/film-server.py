#!/usr/bin/env python3
"""Serves the test films of the simulator test on 127.0.0.1:8099, with byte ranges (the players need them). Usage: film-server.py FOLDER"""
import http.server, os, re, sys

class H(http.server.SimpleHTTPRequestHandler):
    def do_HEAD(self): self.answer(False)
    def do_GET(self): self.answer(True)
    def answer(self, body):
        if "/subtitles/" in self.path: return self.subtitle(body)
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
    def subtitle(self, body):
        """Any /subtitles/<name>.srt: a line every four seconds that says which file it is; 3 and 4 are the English ones."""
        name = os.path.basename(self.path).split(".")[0]
        line = "This is subtitle number" if name in ("3", "4", "loose") else "Đây là phụ đề số"
        t = lambda s: "%02d:%02d:%02d,000" % (s // 3600, s // 60 % 60, s % 60)
        d = "\n".join(f"{i + 1}\n{t(i * 4)} --> {t(i * 4 + 3)}\n{line} {i + 1} ({name})\n" for i in range(370)).encode()
        self.send_response(200); self.send_header("Content-Type", "text/plain; charset=utf-8"); self.send_header("Content-Length", str(len(d))); self.end_headers()
        if body: self.wfile.write(d)
    def log_message(self, *a): pass

os.chdir(sys.argv[1])
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
