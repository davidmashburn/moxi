"""Run equivalent declarations and probe which authoring mistakes they accept."""

import argparse
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
QUEUE = HERE.parent
STYLES = ("raw", "function", "bound")
MOJO = ["pixi", "run", "--locked", "mojo"]
INCLUDES = [arg for path in ("../../../../src", "../..", "..", "../drawer",
                             "../drawer/typed", ".", "bindings")
            for arg in ("-I", path)]


def run_checked(command):
    subprocess.run(command, cwd=QUEUE, check=True)


def headless(style_dir):
    return [*MOJO, "run", *INCLUDES, "-I", str(style_dir), "bindings/binding_check.mojo"]


def mutation(style, old, new, expected, *, compile_error=False):
    source = (HERE / style / "review_surface.mojo").read_text()
    if source.count(old) != 1:
        raise ValueError(f"{style}: expected exactly one {old!r}")
    with tempfile.TemporaryDirectory(prefix="moxi-binding-") as scratch:
        folder = Path(scratch)
        (folder / "review_surface.mojo").write_text(
            "from workspace import DraftKey as TrialKey\n" + source.replace(old, new))
        result = subprocess.run(headless(folder), cwd=QUEUE, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode == 0 or expected not in result.stdout:
        raise RuntimeError(f"{style}: missing expected diagnostic {expected!r}\n{result.stdout}")
    if compile_error and "failed to parse" not in result.stdout:
        raise RuntimeError(f"{style}: the extra key reached execution\n{result.stdout}")
    print(f"PASS {style}: {expected}", flush=True)


def negatives():
    mutation("raw", "key=model.held.value", "key=TrialKey.BEACON.value",
             "Atlas pin delivered: Atlas=[Add an example.] Beacon=[Add an example.?]")
    mutation("raw", "Note(model.note(model.held))", "Note(model.note(model.selected))",
             "pinned display followed the active document")
    # Try supplying a second, independent document to the pin declaration.
    mutation("function", "REFERENCE, model.held)", "REFERENCE, model.held, model.selected)",
             "invalid call to 'mount_note': unexpected argument", compile_error=True)
    mutation("bound", "NoteBinding(model.held)", "NoteBinding(model.held, model.selected)",
             "candidate not viable: unexpected argument", compile_error=True)
    # One legitimate but wrong document still compiles.
    for style in ("function", "bound"):
        mutation(style, "model.held", "model.selected", "pinned display followed the active document")


def native(output):
    with tempfile.TemporaryDirectory(prefix="moxi-binding-native-") as scratch:
        obj = str(Path(scratch) / "probe.o")
        exe = str(Path(scratch) / "check")
        run_checked(["clang", "-O1", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                     "-c", "../native_probe.m", "-o", obj])
        for style in STYLES:
            print(style, flush=True)
            run_checked([*MOJO, "build", *INCLUDES, "-I", str(HERE / style),
                         "-Xlinker", obj, "-Xlinker", "-framework", "-Xlinker", "Cocoa",
                         "-Xlinker", "-framework", "-Xlinker", "QuartzCore",
                         "review_native.mojo", "-o", exe])
            args = []
            if output:
                target = output / style
                target.mkdir(parents=True, exist_ok=True)
                args.append(str(target))
            run_checked([exe, *args])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=("headless", "mistakes", "native"))
    parser.add_argument("--captures", type=Path, help="directory for native wide and compact PNGs")
    args = parser.parse_args()
    if args.captures and args.suite != "native":
        parser.error("--captures requires native")
    if args.suite == "native":
        native(args.captures.resolve() if args.captures else None)
    elif args.suite == "mistakes":
        negatives()
    else:
        for style in STYLES:
            print(style, flush=True)
            run_checked(headless(HERE / style))
