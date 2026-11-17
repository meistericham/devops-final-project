#!/usr/bin/env python3
"""Zero-dependency status page for the DevOps bootcamp final project.

Serves app/index.html on port 80, plus a /healthz endpoint used by the
Docker HEALTHCHECK and by nothing else.
"""
import http.server
import os
import socketserver
from pathlib import Path

PORT = int(os.environ.get("PORT", "80"))
ROOT = Path(__file__).parent.resolve()
HOSTNAME = os.environ.get("HOSTNAME", "unknown")


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def do_GET(self):
        if self.path == "/healthz":
            body = b"ok\n"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/":
            self.path = "/index.html"
        # Injected so the page can prove which container answered.
        return super().do_GET()

    def end_headers(self):
        self.send_header("X-Served-By", HOSTNAME)
        super().end_headers()

    def log_message(self, format, *args):
        # Docker already captures stdout; keep it one line.
        print(f"{self.address_string()} {format % args}", flush=True)


class ReusableTCPServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    with ReusableTCPServer(("", PORT), Handler) as httpd:
        print(f"serving {ROOT} on :{PORT}", flush=True)
        httpd.serve_forever()
