"""Drive a fullscreen workbench on a private Sway output and record its drawn states."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from linux_ui_smoke import Smoke, focused, nodes, require, utc_now


KEY_DOWN = 2
ROLE_DIALOG = 18


def focused_ids(frame):
    return [node["id"] for node in frame["nodes"] if node.get("focused")]


def command(*args):
    return subprocess.check_output(args, timeout=60, text=True)


def workbench_view(process):
    def descendants(node):
        yield node
        for child in node["nodes"] + node["floating_nodes"]:
            yield from descendants(child)

    tree = json.loads(command("swaymsg", "-rt", "get_tree"))
    view, = [n for n in descendants(tree) if n.get("pid") == process.pid]
    return view


def exercise_clipboard(smoke, initial):
    checks = []
    current = initial

    def expect(action, value, focus=13):
        nonlocal current
        current = smoke.frame(
            current["frame"], lambda f: focused_ids(f) == [focus] and nodes(f)[13]["value"] == value,
            action,
        )
        checks.append(dict(action=action, frame=current["frame"], value=value, focus=focus))

    def ctrl(key, *extra):
        command("wtype", "-s", "200", "-M", "ctrl", "-k", key, "-m", "ctrl",
                *extra, "-s", "200")

    def switch_focus(request, expected):
        require(json.loads(command("swaymsg", "-r", request))[0]["success"], request)
        require(workbench_view(smoke.process)["focused"] == expected,
                f"unexpected window focus after {request}")

    def peer_reads(value):
        result = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, timeout=5)
        return result.returncode == 0 and result.stdout == value.encode()

    @contextmanager
    def offer(value):
        owner = subprocess.Popen(["wl-copy", "--foreground", "--type",
                                  "text/plain;charset=utf-8", value])
        try:
            smoke.wait("peer selection", lambda: peer_reads(value))
            yield owner
        finally:
            if owner.poll() is None:
                owner.kill()
            owner.wait()

    first = "e\u0301🙂日 אב"
    second = "Ω🧪漢"
    with offer(first):
        ctrl("a")
        ctrl("v")
        expect("paste Unicode", first)
    for key, action, expected in (("c", "copy", first), ("x", "cut", "")):
        # Replace the selection first so a missing Ctrl+C cannot pass by echo.
        with offer("sentinel " + action) as owner:
            ctrl("a")
            current = smoke.frame(current["frame"], lambda f: focused(f, 13), "select all")
            ctrl(key)
            try:
                owner.wait(timeout=5)
            except subprocess.TimeoutExpired:
                raise AssertionError(f"{action} did not displace the peer") from None
            require(owner.returncode == 0, f"{action} peer failed")
            require(peer_reads(first), f"{action} UTF-8 mismatch")
            expect(action, expected)
    switch_focus("workspace number 2", False)
    with offer(second):
        switch_focus(f"[pid={smoke.process.pid}] focus", True)
        ctrl("v")
        expect("paste replacement after refocus", second)
    with offer("late") as owner:
        # Pause a known working owner without withdrawing its Wayland offer.
        owner.send_signal(signal.SIGSTOP)
        _, status = os.waitpid(owner.pid, os.WUNTRACED)
        require(os.WIFSTOPPED(status), "clipboard peer did not stop")
        since = smoke.mark()
        start = time.monotonic()
        ctrl("v", "-s", "100", "-k", "Tab")
        expect("timeout with queued Tab", second, 40)
        elapsed = time.monotonic() - start
        require(0.9 <= elapsed < 5, f"unexpected timeout and redraw delay {elapsed}")
        checks[-1]["elapsed_seconds"] = elapsed
        require(sum(r["type"] == "event" and r["kind"] == KEY_DOWN
                    for r in smoke.records[since:]) == 2, "expected paste and Tab")
        owner.send_signal(signal.SIGCONT)
        smoke.wait("resumed owner", lambda: peer_reads("late"))
    with offer(first):
        since = smoke.mark()
        ctrl("v")
        smoke.wait("non-editor key down", lambda: smoke.event(since, KEY_DOWN))
        command("wtype", "-s", "200", "-M", "shift", "-k", "Tab", "-m", "shift")
        expect("non-editor paste ignored", second)
        ctrl("a")
        ctrl("v")
        expect("recovered paste", first)
    return checks


def exercise(run, clipboard):
    if clipboard:
        require(os.environ.get("WLR_BACKENDS") == "headless" and "WAYLAND_SOCKET" not in os.environ
                and os.environ.get("MOXI_REPLAY_RUNTIME") == os.environ["XDG_RUNTIME_DIR"],
                "run clipboard checks through replay.sh in its private Sway session")
    app = Path("dist/layout-workbench-linux").resolve()
    smoke = Smoke(SimpleNamespace(app=app, timeout=45), run)
    checks = []

    def press(key, *, shift=False):
        keys = ["-k", key]
        if shift:
            keys = ["-M", "shift", *keys, "-m", "shift"]
        command("wtype", "-s", "300", *keys, "-s", "300")

    def move_focus(previous, key, target, *, shift=False):
        since = smoke.mark()
        press(key, shift=shift)
        chord = ("Shift+" if shift else "") + key
        frame = smoke.frame(previous["frame"], lambda f: focused(f, target),
                            f"{chord} moving focus to {target}")
        require(smoke.event(since, KEY_DOWN), f"missing key down for {chord}")
        require(focused_ids(frame) == [target], f"{chord} left multiple controls focused")
        return frame

    def dialog_step(previous, key, target, *, shift=False):
        frame = move_focus(previous, key, target, shift=shift)
        controls = nodes(frame)
        require(controls.get(90, {}).get("role") == ROLE_DIALOG and 13 not in controls,
                f"lost modal scope at control {target}")
        return frame

    def dismiss(previous, key, dataset):
        frame = move_focus(previous, key, 46)
        require(90 not in nodes(frame), f"{key} left dialog open")
        require(nodes(frame)[13]["value"] == dataset, f"{key} changed Dataset")
        return frame

    def capture(name, frame):
        # Allow the compositor to present the frame after GTK's draw callback.
        time.sleep(.3)
        image = run / (name + ".png")
        command("grim", "-l", "1", "-o", "HEADLESS-1", str(image))
        checks.append({"capture": name, "frame": frame["frame"],
                       "canvas": [frame["width"], frame["height"]],
                       "png_sha256": hashlib.sha256(image.read_bytes()).hexdigest(),
                       "focus": focused_ids(frame),
                       "summary_y": nodes(frame).get(8, {}).get("y"),
                       "dataset": nodes(frame).get(13, {}).get("value"),
                       "modal": 90 in nodes(frame)})

    env = dict(os.environ, MOXI_LINUX_TRACE_FILE=str(smoke.trace_path))
    with smoke.log_path.open("wb") as log:
        process = subprocess.Popen([app], env=env, stdout=log, stderr=log)
        smoke.process = process
        try:
            initial = smoke.frame(predicate=lambda f: focused(f, 13) and f["width"] == 1024)
            view = workbench_view(process)
            require(view["shell"] == "xdg_shell" and view["rect"]["x"] == view["rect"]["y"] == 0,
                    "expected a native Wayland workbench at the origin")
            capture("01-initial", initial)
            tab = move_focus(initial, "Tab", 40)
            capture("02-focus", tab)
            press("space")
            result = smoke.frame(tab["frame"], lambda f: nodes(f)[8]["y"] > nodes(initial)[8]["y"],
                                 "expanded summary")
            capture("03-summary", result)
            current = result
            for key in range(41, 47):
                current = move_focus(current, "Tab", key)
            dataset = nodes(initial)[13]["value"]
            modal = dialog_step(current, "Return", 92)
            capture("04-dialog", modal)
            restored = dismiss(modal, "Escape", dataset)
            capture("05-recovery", restored)
            command("swaymsg", "output HEADLESS-1 mode 680x768")
            narrow = smoke.frame(restored["frame"], lambda f: f["width"] == 680 and 18 not in nodes(f),
                                 "narrow layout without splitter")
            capture("06-narrow", narrow)
            command("swaymsg", "output HEADLESS-1 mode 1024x768")
            wide = smoke.frame(narrow["frame"], lambda f: f["width"] == 1024 and 18 in nodes(f),
                               "restored wide splitter")
            require(nodes(wide)[13]["value"] == dataset, "resize changed Dataset")
            require(focused(wide, 46), "resize lost Dialog button focus")
            capture("07-wide", wide)
            reopened = dialog_step(wide, "Return", 92)
            capture("08-reopened", reopened)
            forward = dialog_step(reopened, "Tab", 93)
            capture("09-forward", forward)
            backward = dialog_step(forward, "Tab", 92, shift=True)
            capture("10-backward", backward)
            wrapped = dialog_step(backward, "Tab", 94, shift=True)
            capture("11-reverse-wrap", wrapped)
            activated = dismiss(wrapped, "Return", dataset)
            capture("12-activated", activated)
            if clipboard:
                current = activated
                for target in (18, 21, 13):
                    current = move_focus(current, "Tab", target)
                clipboard_checks = exercise_clipboard(smoke, current)
            command("swaymsg", f"[pid={process.pid}] kill")
            require(process.wait(timeout=15) == 0, "workbench close failed")
            report = {"utc": utc_now(), "binary_sha256": hashlib.sha256(app.read_bytes()).hexdigest(),
                      "shell": view["shell"], "rect": view["rect"], "checks": checks, "close_exit": 0}
            if clipboard:
                failures = [line for line in smoke.log_path.read_text().splitlines()
                            if line.startswith("Input service failed:")]
                require(failures == ["Input service failed: Native clipboard read failed or timed out"],
                        f"expected one stalled read, got {failures}")
                report["clipboard"] = clipboard_checks
            (run / "results.json").write_text(json.dumps(report, indent=2) + "\n")
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("run", type=Path)
    parser.add_argument("--clipboard", action="store_true")
    args = parser.parse_args()
    exercise(args.run, args.clipboard)
