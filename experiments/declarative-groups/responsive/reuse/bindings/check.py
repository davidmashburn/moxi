"""Run equivalent declarations and probe which authoring mistakes they accept."""

import argparse
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
QUEUE = HERE.parent
STYLES = ("raw", "function", "bound")
PARENTS = ("parents/plain", "parents/typed")
MOJO = ["pixi", "run", "--locked", "mojo"]
INCLUDES = [arg for path in ("../../../../src", "../..", "..", "../drawer",
                             "../drawer/typed", ".", "bindings", "bindings/parents")
            for arg in ("-I", path)]


def run_checked(command):
    subprocess.run(command, cwd=QUEUE, check=True)


def headless(style_dir, parents=False):
    entry = "bindings/parents/parent_check.mojo" if parents else "bindings/binding_check.mojo"
    return [*MOJO, "run", *INCLUDES, "-I", str(style_dir), entry]


def mutation(style, old, new, expected, *, compile_error=False, fixture=""):
    source = (HERE / style / "review_surface.mojo").read_text()
    if source.count(old) != 1:
        raise ValueError(f"{style}: expected exactly one {old!r}")
    with tempfile.TemporaryDirectory(prefix="moxi-binding-") as scratch:
        folder = Path(scratch)
        source = source.replace(old, new)
        (folder / "review_surface.mojo").write_text(
            "from workspace import DraftKey as TrialKey\n" + source + fixture)
        result = subprocess.run(headless(folder, style in PARENTS), cwd=QUEUE, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode == 0 or expected not in result.stdout:
        raise RuntimeError(f"{style}: missing expected diagnostic {expected!r}\n{result.stdout}")
    if compile_error and "failed to parse" not in result.stdout:
        raise RuntimeError(f"{style}: expected a compiler rejection\n{result.stdout}")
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


def parent_mistakes():
    wrong_write = "notebook delivery: Atlas=[Notebook Atlas.!] Beacon=[Notebook Beacon.]"
    receiver = "PAGE, opened_document(model)"
    foreign = "PAGE, pinned_document(ReviewQueue())"
    mutation("parents/plain", receiver, foreign, wrong_write)
    mutation("parents/typed", receiver, foreign,
             "cannot be converted from 'DocumentRef[ReviewQueue]' to 'DocumentRef[Notebook]'",
             compile_error=True)
    # Rewrapping a bare key discards its origin before the type check.
    mutation("parents/typed", receiver,
             "PAGE, DocumentRef[Notebook](pinned_document(ReviewQueue()).document)", wrong_write)
    for style in PARENTS:
        # A distinct notebook opened to Atlas has the same parent type.
        mutation(style, receiver, "PAGE, opened_document(other_notebook())",
                 wrong_write, fixture="""

def other_notebook() -> Notebook:
    var other = Notebook()
    other.opened = TrialKey.ATLAS
    return other^
""")


def native(output, styles):
    with tempfile.TemporaryDirectory(prefix="moxi-binding-native-") as scratch:
        obj = str(Path(scratch) / "probe.o")
        exe = str(Path(scratch) / "check")
        run_checked(["clang", "-O1", "-Wall", "-Wextra", "-Werror", "-fobjc-arc",
                     "-c", str(QUEUE.parents[3] / "native/tests/macos_field_editor_probe.m"), "-o", obj])
        for style in styles:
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
    parser.add_argument("--parents", action="store_true", help="compare the reusable editor across two parent screens")
    parser.add_argument("--captures", type=Path, help="directory for native wide and compact PNGs")
    args = parser.parse_args()
    if args.captures and args.suite != "native":
        parser.error("--captures requires native")
    styles = PARENTS if args.parents else STYLES
    if args.suite == "native":
        native(args.captures.resolve() if args.captures else None, styles)
    elif args.suite == "mistakes":
        if args.parents:
            parent_mistakes()
        else:
            negatives()
    else:
        for style in styles:
            print(style, flush=True)
            run_checked(headless(HERE / style, args.parents))
