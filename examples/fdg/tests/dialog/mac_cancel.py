"""Cancel the real viewer's NSSavePanel in a private child on a logged-in Mac."""
import os
import json
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
app = here.parents[1]
root = Path(tempfile.mkdtemp(prefix="fdg-dialog-")).resolve()
print(root, flush=True)
probe = root / "probe.dylib"
output = root / "exports"
output.mkdir()
repo = app.parents[1]
configuration = root / "cancel.json"
configuration.write_text(json.dumps(dict(
    root=str(output), window_title="Moxi Force Graph",
    panel_title="Export graph (SVG, PNG or PDF)", filename="cancelled.svg",
    open_label="Export…", cancel_status="Export cancelled", capture="cancelled.png",
)), encoding="utf-8")
subprocess.run(["clang", "-dynamiclib", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                "-framework", "Cocoa", repo / "native/tests/macos_save_dialog_cancel.m",
                "-o", probe], check=True)
subprocess.run([app / "dist/moxi-fdg", app / "tests/fixtures/export.json"], cwd=root,
               env=dict(os.environ, DYLD_INSERT_LIBRARIES=str(probe),
                        MOXI_SAVE_DIALOG_CANCEL=str(configuration)),
               check=True, timeout=30)
if sorted(p.name for p in output.iterdir()) != ["cancelled.png"]:
    raise RuntimeError("Expected only the post-cancel view capture")
