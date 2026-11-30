"""Local build, watch and serve loop for Moxi widget pages."""
import argparse
import json
import mimetypes
import os
import subprocess
import tempfile
import threading
import time
from dataclasses import dataclass
from enum import Enum
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit
from uuid import uuid4

HOST = Path(__file__).resolve().parent
REPO = HOST.parents[2]
STATUS = "/__moxi/status"
CLIENT = "/__moxi/dev.mjs"


class Mode(str, Enum):
    LIVE = "live"
    HOT = "hot"


@dataclass(frozen=True)
class Site:
    assets: dict
    revision: str
    shell: str


def sources(app):
    paths = {app / "page.html", HOST / "build.sh", HOST / "index.html", HOST / "mount.mjs",
             HOST / "browser.mojo", REPO / "experiments/browser-moxi/retarget.py"}
    paths.update((REPO / "native/hosts").glob("moxi_web_*.mjs"))
    paths.update((REPO / "experiments/shared").glob("*.mjs"))
    for root in (app, REPO / "src", REPO / "experiments/shared"):
        for directory, children, files in os.walk(root):
            children[:] = [name for name in children
                           if not name.startswith(".") and name not in {"dist", "node_modules"}]
            paths.update(Path(directory, f) for f in files if f.endswith(".mojo"))
    stamps = {}
    for path in paths:
        try:
            stat = path.stat()
            stamps[path] = (stat.st_mtime_ns, stat.st_size)
        except FileNotFoundError:
            pass
    return stamps


def build(app, output, previous):
    result = subprocess.run(["bash", HOST / "build.sh", app, output])
    if result.returncode:
        print("Build failed. Watching for the next edit.", flush=True)
        return previous
    folder = output / "site"
    assets = {"/" + p.relative_to(folder).as_posix(): p.read_bytes()
              for p in folder.rglob("*") if p.is_file()}
    revision = uuid4().hex
    shell_changed = (assets.keys() != previous.assets.keys() or
                     any(data != previous.assets.get(path) for path, data in assets.items()
                         if path != "/page.wasm"))
    return Site(assets, revision, revision if shell_changed else previous.shell)


class Handler(BaseHTTPRequestHandler):
    def log_request(self, code="-", size="-"):
        pass

    def do_GET(self):
        site = self.server.site
        path = urlsplit(self.path).path
        if path == STATUS:
            mime = "application/json"
            data = json.dumps({"revision": site.revision, "shell": site.shell}).encode()
        elif path == CLIENT:
            mime = "text/javascript"
            data = (HOST / "dev.mjs").read_bytes()
        elif path in ("/", "/index.html"):
            mime = "text/html; charset=utf-8"
            html = site.assets.get("/index.html", b"<!doctype html><title>Moxi</title><p>Waiting for a successful build.</p>")
            script = (f'<script type="module" src="{CLIENT}" data-mode="{self.server.mode.value}" '
                      f'data-revision="{site.revision}" data-shell="{site.shell}"></script>').encode()
            data = html + script
        elif path in site.assets:
            expected = self.headers.get("If-Match")
            if expected and expected != f'"{site.revision}"':
                self.send_error(412, "A newer build is available")
                return
            mime = mimetypes.guess_type(path)[0] or "application/octet-stream"
            data = site.assets[path]
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=[mode.value for mode in Mode])
    parser.add_argument("app", type=Path)
    parser.add_argument("--port", type=int, default=8776)
    args = parser.parse_args()
    app = args.app.resolve()
    if not (app / "app.mojo").is_file():
        parser.error(f"Missing {app / 'app.mojo'}")
    with ThreadingHTTPServer(("127.0.0.1", args.port), Handler) as server, tempfile.TemporaryDirectory() as tmp:
        server.mode = Mode(args.mode)
        server.site = Site({}, "", "")
        print(f"Moxi {args.mode} reload at http://127.0.0.1:{server.server_port}/", flush=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        previous = None
        try:
            while True:
                current = sources(app)
                if current != previous:
                    previous = current
                    server.site = build(app, Path(tmp), server.site)
                time.sleep(0.4)
        finally:
            server.shutdown()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
