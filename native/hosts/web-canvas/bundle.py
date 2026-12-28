"""Build an offline page with no external resources or server requirement."""
from base64 import b64encode
from pathlib import Path
import json
import re
import sys

host = Path(__file__).parent
shared = host.parents[2] / "experiments/shared"
out = Path(sys.argv[1])
scripts = [shared / "memory64.mjs", shared / "compiler-imports.mjs",
           host / "input.js", host / "documents.js", host / "canvas.js"]
code = "\n".join(p.read_text() for p in scripts)
assert "</script" not in code.lower()
payload = b64encode((out / "app.wasm").read_bytes()).decode()
app = re.sub("[^a-zA-Z0-9_-]", "_", sys.argv[2])
html = (host / "index.html").read_text()
(out / "index.html").write_text(html.replace("/*HOST*/", code)
                               .replace("/*MODULE*/", json.dumps(payload))
                               .replace("/*APP*/", json.dumps(app)))
