"""Exercise the compiled GTK FDG viewer on a fresh, private X11 display."""
from datetime import datetime, timezone
from enum import Enum, auto
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageGrab

APP = Path(__file__).resolve().parents[2]
VIEWER = Path(os.environ.get("MOXI_FDG_EXECUTABLE", APP / "dist/moxi-fdg")).resolve()
FIXTURE = APP / "tests/fixtures/export.json"
TITLE = r"^Export graph \(SVG, PNG or PDF\)$"


class Response(Enum):
    SAVE = auto()
    CANCEL = auto()
    CONVERSION_FAILURE = auto()


def xdo(*args):
    return subprocess.check_output(["xdotool", *map(str, args)], text=True, timeout=10).strip()


def windows(title):
    found = subprocess.run(["xdotool", "search", "--onlyvisible", "--name", title],
                           capture_output=True, text=True, check=False)
    if found.returncode not in (0, 1):
        raise RuntimeError(found.stderr)
    return found.stdout.splitlines()


def wait(test, description):
    deadline = time.monotonic() + int(os.environ.get("FDG_DIALOG_TIMEOUT", "15"))
    while time.monotonic() < deadline:
        result = test()
        if result:
            return result
        time.sleep(.1)
    raise TimeoutError(description)


def geometry(window):
    values = dict(line.split("=", 1) for line in xdo("getwindowgeometry", "--shell", window).splitlines())
    return tuple(int(values[key]) for key in ("X", "Y", "WIDTH", "HEIGHT"))


def visible_text(frame, bounds):
    crop = frame.crop(bounds).convert("RGB")
    crop = crop.resize((crop.width * 2, crop.height * 2), Image.Resampling.LANCZOS)
    png = io.BytesIO()
    crop.save(png, format="PNG")
    text = subprocess.check_output(["tesseract", "stdin", "stdout", "-l", "eng", "--psm", "6"],
                                   input=png.getvalue(), stderr=subprocess.PIPE,
                                   timeout=int(os.environ.get("FDG_DIALOG_TIMEOUT", "10")),
                                   env=dict(os.environ, OMP_THREAD_LIMIT="1"))
    return " ".join(text.decode().split())


def capture(root, name, regions):
    # A mapped X11 title, or two equal frames, can precede GTK's first paint.
    # Require text in the actual screen pixels before starting frame stability.
    previous = None
    frame = None
    observed = {}

    def stable_frame():
        nonlocal previous, frame, observed
        time.sleep(.2)
        frame = ImageGrab.grab(xdisplay=os.environ["DISPLAY"])
        if previous is not None and frame.tobytes() == previous.tobytes():
            return frame  # These identical pixels already passed every text check.
        observed = {key: visible_text(frame, region["bounds"]) for key, region in regions.items()}
        # OCR can insert spaces around filename punctuation. Ignore whitespace,
        # but require every expected character; do not use fuzzy text matching.
        painted = all(all("".join(fragment.split()) in "".join(observed[key].split())
                          for fragment in region["contains"])
                      for key, region in regions.items())
        previous = frame if painted else None
        return None

    def retain(suffix, verified):
        path = root / (name + suffix + ".png")
        frame.save(path)
        evidence = dict(captured_utc=datetime.now(timezone.utc).isoformat(),
                        regions=regions, observed=observed, verified=verified,
                        screenshot_sha256=hashlib.sha256(path.read_bytes()).hexdigest())
        path.with_suffix(".json").write_text(json.dumps(evidence, indent=2) + "\n")

    try:
        wait(stable_frame, "painted text and stable display after " + name)
    except TimeoutError:
        retain("-timeout", False)
        raise TimeoutError(f"Expected rendered text after {name}: {regions}; observed: {observed}") from None
    retain("", True)
    return frame


def digests(files):
    return {key: hashlib.sha256(data).hexdigest() for key, data in files.items()}


def failing_converter(root):
    # Fail only after leaving a partial file. Record the paths outside exports
    # so the driver can check cleanup before enabling the real converter.
    converter = root / "converter"
    converter.write_text("""#!/usr/bin/env python3
from pathlib import Path
import json
import sys

args = sys.argv[1:]
output = Path(args[args.index("--output") + 1])
assert output.parent == Path(__file__).parent / "exports"
output.write_bytes(b"partial PNG")
Path(__file__).with_suffix(".json").write_text(json.dumps(dict(
    format=args[args.index("--format") + 1], output=str(output), source=args[-1])))
sys.exit(7)
""")
    converter.chmod(0o700)
    return converter


def run(root):
    exports = root / "exports"
    exports.mkdir()
    real = shutil.which(os.environ.get("MOXI_FDG_RSVG", "rsvg-convert"))
    if not real:
        raise RuntimeError("GTK replay requires rsvg-convert")
    converter = failing_converter(root)
    log = (root / "viewer.log").open("w")
    viewer = subprocess.Popen([VIEWER, FIXTURE], stdout=log, stderr=log, cwd=root,
                              env=dict(os.environ, MOXI_FDG_RSVG=str(converter)))
    try:
        launched = Path(f"/proc/{viewer.pid}/exe")
        assert launched.samefile(VIEWER), "Unexpected viewer executable"
        (root / "viewer.sha256").write_text(hashlib.sha256(launched.read_bytes()).hexdigest())
        window, = wait(lambda: windows("^Moxi Force Graph$"), "graph window")

        def button(x):
            xdo("windowfocus", "--sync", window, "mousemove", "--window", window,
                x, 70, "click", "1")

        # A mapped window can still drop the initial pause and search inputs.
        x, y, _, _ = geometry(window)
        capture(root, "ready-result", {
            "status": {"bounds": [x + 16, y + 136, x + 550, y + 174], "contains": ["Select a node"]},
        })
        button(70)  # Pause; keep identical live scene geometry for every export.
        xdo("mousemove", "--window", window, 125, 113, "click", "1", "type", "A")
        xdo("mousemove", "--window", window, 310, 113, "click", "1")
        button(575)  # Neighbors of the selected Unicode node.
        capture(root, "selection-result", {
            "toolbar": {"bounds": [x + 16, y + 50, x + 765, y + 94],
                        "contains": ["Resume"]},
            "selection": {"bounds": [x + 16, y + 136, x + 550, y + 174], "contains": ["degree 2"]},
        })
        for name, response in [
            ("current.svg", Response.SAVE),
            ("cancelled.svg", Response.CANCEL),
            ("current.png", Response.CONVERSION_FAILURE),
            ("current.png", Response.SAVE),
            ("current.pdf", Response.SAVE),
            ("recovered.svg", Response.SAVE),
        ]:
            attempt = "failed-" + name if response is Response.CONVERSION_FAILURE else name
            before = {p.name: p.read_bytes() for p in exports.iterdir()}
            button(700)  # Export… in the fixed initial 1100x800 content window.
            panel, = wait(lambda: windows(TITLE), "GTK export chooser for " + name)
            xdo("windowfocus", "--sync", panel)
            xdo("key", "ctrl+l")
            xdo("key", "ctrl+a")
            xdo("type", "--clearmodifiers", str(exports / name))
            x, y, width, height = geometry(panel)
            capture(root, attempt + "-chooser", {
                "filename": {"bounds": [x, y, x + width, y + 40], "contains": [name]},
                "actions": {"bounds": [x, y + height - 50, x + width, y + height],
                            "contains": ["Cancel", "Save"]},
            })
            xdo("key", "Escape" if response is Response.CANCEL else "Return")
            wait(lambda: not windows(TITLE), "chooser response for " + attempt)
            if response is Response.SAVE:
                wait(lambda: (exports / name).is_file(), "saved " + name)
                status = ["Saved snapshot:", name]
            elif response is Response.CANCEL:
                status = ["Export cancelled"]
            else:
                status = ["Export failed:", "rsvg-convert failed"]
            x, y, width, height = geometry(window)
            frame = capture(root, attempt + "-result", {
                "status": {"bounds": [x + 16, y + 136, x + width - 16, y + 174], "contains": status},
            })
            if response is not Response.SAVE:
                after = {p.name: p.read_bytes() for p in exports.iterdir()}
                assert after == before, f"{attempt} changed destination contents"
                record = dict(destination_bytes_unchanged=True, before=digests(before), after=digests(after))
                report = root / "cancellation.json"
                if response is Response.CONVERSION_FAILURE:
                    report = root / "failure.json"
                    invocation = json.loads(converter.with_suffix(".json").read_text())
                    assert invocation["format"] == "png" and name not in before
                    assert not Path(invocation["output"]).exists(), "Leaked partial output"
                    assert not Path(invocation["source"]).exists(), "Leaked converter input"
                    record.update(invocation=invocation, retry=name)
                    converter.unlink()
                    converter.symlink_to(Path(real).resolve())
                report.write_text(json.dumps(record, indent=2) + "\n")
            if name == "current.pdf":
                # No window manager; the 1100x800 client is at the display origin.
                frame.crop((0, 0, 1100, 800)).save(exports / "phase-2.png")
            print("completed", attempt, flush=True)
        assert sorted(p.name for p in exports.iterdir()) == ["current.pdf", "current.png", "current.svg", "phase-2.png", "recovered.svg"]
    finally:
        viewer.terminate()
        try:
            viewer.wait(timeout=3)
        except subprocess.TimeoutExpired:
            viewer.kill()
            viewer.wait()
        log.close()


def main():
    root = Path(tempfile.mkdtemp(prefix="fdg-dialog-"))
    print(root, flush=True)
    home = root / "home"
    home.mkdir()
    # Never target an existing session, portal, chooser history or display.
    runtime = root / "runtime"
    runtime.mkdir(mode=0o700)
    env = dict(os.environ, MOXI_FDG_EXECUTABLE=str(VIEWER), PYTHONDONTWRITEBYTECODE="1",
               XDG_RUNTIME_DIR=str(runtime), XDG_CACHE_HOME=str(home / ".cache"),
               HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"),
               XDG_DATA_HOME=str(home / ".local/share"), GSETTINGS_BACKEND="memory",
               GTK_USE_PORTAL="0", GDK_BACKEND="x11", GSK_RENDERER="cairo",
               LANG="C.UTF-8", LC_ALL="C.UTF-8")
    subprocess.run(["xvfb-run", "-a", "-s", "-screen 0 1280x1024x24 -nolisten tcp",
                    "dbus-run-session", "--", sys.executable, "-c",
                    "from pathlib import Path; import linux, sys; linux.run(Path(sys.argv[1]))", str(root)],
                   env=env, cwd=Path(__file__).parent, check=True)
    subprocess.run([sys.executable, APP / "tests/verify_artifacts.py", root / "exports"], check=True)
    write_result(root)


def write_result(root):
    hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
              for p in [FIXTURE, *sorted((root / "exports").iterdir())]}
    hashes[VIEWER.name] = (root / "viewer.sha256").read_text()
    result = dict(captured_utc=datetime.now(timezone.utc).isoformat(),
                  hashes=hashes, checks=json.loads((root / "exports/export-check.json").read_text()),
                  cancellation=json.loads((root / "cancellation.json").read_text()),
                  failure=json.loads((root / "failure.json").read_text()),
                  captures={p.stem: json.loads(p.read_text())
                            for p in sorted([*root.glob("*-chooser.json"), *root.glob("*-result.json")])})
    (root / "result.json").write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
