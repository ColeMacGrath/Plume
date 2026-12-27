"""Shows the site on this Mac at the same path as on GitHub Pages: http://127.0.0.1:4180/Plume/"""
import sys
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent / "site"
BASE = "/Plume/"


class Page(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, ".js": "text/javascript", ".woff2": "font/woff2",
                      ".usdz": "model/vnd.usdz+zip", ".svg": "image/svg+xml", ".html": "text/html; charset=utf-8"}

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(SITE), **kwargs)

    def do_GET(self):
        if self.path in ("/", BASE.rstrip("/")):
            self.send_response(302)
            self.send_header("Location", BASE)
            self.end_headers()
        elif not self.path.startswith(BASE):
            self.send_error(404)
        else:
            self.path = self.path[len(BASE) - 1:]
            super().do_GET()

    def send_error(self, code, message=None, explain=None):
        # GitHub answers every missing address with 404.html, and so does this server.
        page = SITE / "404.html"
        if code != 404 or not page.exists():
            return super().send_error(code, message, explain)
        body = page.read_bytes()
        self.send_response(404)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, *args):
        pass


port = int(sys.argv[1]) if len(sys.argv) > 1 else 4180
print(f"http://127.0.0.1:{port}{BASE}", flush=True)
ThreadingHTTPServer(("127.0.0.1", port), Page).serve_forever()
