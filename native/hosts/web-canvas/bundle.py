"""Build an offline page with no external resources or server requirement."""
import argparse
from base64 import b64encode
from html import escape
import json
from pathlib import Path
import re

host = Path(__file__).parent
shared = host.parent / "web-shared"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("out", type=Path)
parser.add_argument("app")
parser.add_argument("title")
parser.add_argument("--notice", nargs=2, metavar=("ID", "FILE"), action="append", default=[])
args = parser.parse_args()
out = args.out
scripts = [shared / "memory64.mjs", shared / "compiler-imports.mjs",
           host / "input.js", host / "documents.js", host / "canvas.js"]
code = "\n".join(p.read_text() for p in scripts)
assert "</script" not in code.lower()
payload = b64encode((out / "app.wasm").read_bytes()).decode()
app = re.sub("[^a-zA-Z0-9_-]", "_", args.app)
html = (host / "index.html").read_text()
for key, path in args.notice:
    html += f'<pre hidden id="{escape(key)}">{escape(Path(path).read_text())}</pre>\n'
(out / "index.html").write_text(html.replace("<title>Moxi</title>", f"<title>{escape(args.title)}</title>")
                               .replace("/*HOST*/", code)
                               .replace("/*MODULE*/", json.dumps(payload))
                               .replace("/*APP*/", json.dumps(app)))
