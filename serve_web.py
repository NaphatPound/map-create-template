"""Tiny HTTP server for the Godot HTML5 export.

Adds the Cross-Origin-Opener-Policy / Cross-Origin-Embedder-Policy headers
that browsers now require when a page uses SharedArrayBuffer (the export was
built without thread support, but the headers are harmless either way and
match what Godot's docs recommend).

Run from the project root:
    python serve_web.py            # serves ./web on http://localhost:8000
    python serve_web.py 9000       # custom port
"""

from __future__ import annotations

import os
import sys
from http.server import HTTPServer, SimpleHTTPRequestHandler


WEB_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")


class CORPHandler(SimpleHTTPRequestHandler):
    def end_headers(self) -> None:
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def main() -> None:
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
    if not os.path.isdir(WEB_DIR):
        sys.exit(f"web directory not found: {WEB_DIR}\nRun the Godot export first.")
    os.chdir(WEB_DIR)
    server = HTTPServer(("127.0.0.1", port), CORPHandler)
    print(f"Serving {WEB_DIR} at http://localhost:{port}")
    print("Press Ctrl+C to stop.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nstopping...")
        server.shutdown()


if __name__ == "__main__":
    main()
