"""Drive the instrumented AppKit host in a disposable room on macOS."""

from __future__ import annotations

import fcntl
import os
from pathlib import Path
import subprocess
import sys
from contextlib import ExitStack
from tempfile import TemporaryDirectory


def files(root: Path) -> dict[Path, bytes]:
    return {p: p.read_bytes() for p in root.rglob("*") if p.is_file()}


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def exercise(binary: Path, captures: Path, root: Path) -> None:
    room = root / "room"

    def invoke(command: str, *args: str | Path, refuse: bool = False) -> str:
        proc = subprocess.run(
            [binary, command, room, *args], text=True, capture_output=True, timeout=15
        )
        require((proc.returncode != 0) == refuse, proc.stderr or "Unexpected command result")
        return proc.stderr

    invoke("init")
    before = files(root)
    invoke("init", refuse=True)
    require(files(root) == before, "Reinitialization touched the room")
    with (room / "artist-1.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        failure = invoke("window", "1", refuse=True)
        require("Cannot claim this artist" in failure, "Unexpected writer refusal")
        failure = invoke("edition", "1", "blocked", refuse=True)
        require("Cannot claim this artist" in failure, "Publication ignored open artist")
        require(not (root / "blocked").exists(), "Created a blocked room")
    require(not list(root.glob("ink-local-*")), "A blocked writer created private files")

    with ExitStack() as stack:
        artists = []
        for member, name in enumerate(("one", "two"), 1):
            directory = captures / name
            directory.mkdir()
            log = stack.enter_context((captures / f"{name}.log").open("w"))
            process = subprocess.Popen(
                [binary, "window", room, str(member)],
                env={**os.environ, "MOXI_LIFECYCLE_CAPTURE_DIR": str(directory)},
                stdout=log, stderr=subprocess.STDOUT,
            )
            stack.callback(stop_if_running, process)
            artists.append(process)
        results = [process.wait(timeout=45) for process in artists]
        require(results == [0, 0], f"Window failures {results}. See {captures} for logs.")

    steps = [int(p.stem.split("-")[1]) for p in captures.glob("*/step-*.png")]
    require(sorted(steps) == list(range(23)), "Expected one screenshot per step")
    for name in ("two/before-7", "one/before-8", "one/before-11"):
        require((captures / f"{name}.png").stat().st_size > 0, f"Missing {name}")
    require(len(list(root.glob("ink-local-*"))) == 2, "Missing private logs")
    require(not list(room.glob("ink-local-*")), "Session inside the shared room")
    before = files(root)
    for member in ("1", "2"):
        output = captures / f"export-{member}"
        invoke("export", member, output)
        saved = files(output)
        invoke("export", member, output, refuse=True)
        require(files(output) == saved, "Changed an existing export")
    require(files(root) == before, "Export modified a room or private session")
    a = (captures / "export-1/drawing.svg").read_bytes()
    b = (captures / "export-2/drawing.svg").read_bytes()
    require(a == b and len(a) > 0, "Reopened drawings disagree")

    for name in ("room", ".", "..", "room/nested", str(room / "nested")):
        invoke("edition", "2", name, refuse=True)
    require(files(root) == before, "A refused edition touched the source")
    invoke("edition", "2", "edition")
    edition = root / "edition"
    require((edition / "sender-2.db").stat().st_size > 0, "Missing edition mailbox")
    current = files(root)
    require({k: v for k, v in current.items() if edition not in k.parents} == before,
            "Publishing changed the original journals")
    invoke("edition", "2", "edition", refuse=True)
    require(files(root) == current, "Overwrote existing edition")


def full_room(binary: Path, captures: Path, root: Path) -> None:
    directory = captures / "full"
    directory.mkdir()
    subprocess.run(
        [binary, "full-room", root / "large"],
        env={**os.environ, "MOXI_LIFECYCLE_CAPTURE_DIR": str(directory)},
        check=True, timeout=45,
    )
    require(len(list(directory.glob("step-*.png"))) == 5, "Incomplete full-room trial")


def stop_if_running(process: subprocess.Popen) -> None:
    if process.poll() is None:
        process.kill()
        process.wait()


if __name__ == "__main__":
    with TemporaryDirectory(prefix="ink-pair-") as temp:
        exercise(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(temp))
        full_room(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(temp))
    print("PASS full-room pause, slot exclusion, two windows, 23 steps, private logs, identical exports and separate edition")
