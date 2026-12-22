#!/usr/bin/env python3
"""Trace a desktop build and compare explicit local link inputs with actual compilations."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from apple_boundary import clang_records


def launch_tool(name, arguments):
    trace = Path(os.environ["MOXI_BOUNDARY_TRACE"])
    compiler = os.environ["MOXI_BOUNDARY_" + name]
    if name == "mojo" and ("build" in arguments or "precompile" in arguments):
        with (trace / "mojo.jsonl").open("a") as stream:
            print(json.dumps({"directory": str(Path.cwd()), "arguments": arguments}), file=stream)
    if name == "ar":
        # The normal spatial targets archive a set of freshly compiled objects.
        # Inspect final membership too: ar's replace mode can retain old members.
        if len(arguments) > 2 and arguments[0].lstrip("-") in {"rcs", "crs"}:
            archive = Path(arguments[1]).resolve()
            members = [Path(member).resolve() for member in arguments[2:]]
            subprocess.run([compiler, *arguments], check=True)
            existing = subprocess.check_output([compiler, "t", archive], text=True).splitlines()
            symbol_tables = {"__.SYMDEF", "__.SYMDEF SORTED", "__.SYMDEF_64", "__.SYMDEF_64 SORTED"}
            if sorted(name for name in existing if name not in symbol_tables) != sorted(member.name for member in members):
                sys.exit(f"{archive}: archive contains members outside this build")
            with (trace / "archives.jsonl").open("a") as stream:
                print(json.dumps([str(archive), [str(member) for member in members]]), file=stream)
            return
        os.execv(compiler, [compiler, *arguments])
    compilation = "-c" in arguments or "-E" in arguments or "-S" in arguments
    link = "build" in arguments if name == "mojo" else not compilation
    if link:
        # These recipes give local libraries and objects as explicit link arguments.
        inputs = [arg for index, arg in enumerate(arguments)
                  if arg.endswith((".o", ".a", ".dylib")) and
                  (not index or arguments[index - 1] != "-o")]
        with (trace / "objects.txt").open("a") as stream:
            for item in inputs:
                print(Path(item).resolve(), file=stream)
    if name != "mojo":
        arguments = ["-gen-cdb-fragment-path", str(trace), *arguments]
    os.execv(compiler, [compiler, *arguments])


def check(recipe, arguments):
    with tempfile.TemporaryDirectory(prefix="moxi-apple-inputs-") as tmp:
        trace = Path(tmp)
        bins = trace / "bin"
        bins.mkdir()
        env = os.environ.copy()
        env["MOXI_BOUNDARY_TRACE"] = tmp
        for name in ["clang", "clang++", "mojo", "ar"]:
            compiler = shutil.which(name)
            if not compiler:
                sys.exit(f"missing {name} (run inside the Pixi environment)")
            env["MOXI_BOUNDARY_" + name] = compiler
            (bins / name).symlink_to(Path(__file__).resolve())
        env["PATH"] = str(bins) + os.pathsep + env["PATH"]
        subprocess.run(["bash", recipe, *arguments], check=True, env=env)
        records = clang_records(trace)
        produced = {(Path(r["directory"]) / r["output"]).resolve() for r in records}
        archives = trace / "archives.jsonl"
        if archives.exists():
            for line in archives.read_text().splitlines():
                archive, members = json.loads(line)
                if {Path(member) for member in members} <= produced:
                    produced.add(Path(archive))
        object_log = trace / "objects.txt"
        if not object_log.is_file():
            sys.exit(f"{recipe}: no application link recorded")
        missing = {Path(line) for line in object_log.read_text().splitlines()} - produced
        if missing:
            sys.exit(f"{recipe}: linker inputs without traced compilations: {sorted(map(str, missing))}")
        subprocess.run([sys.executable, str(Path(__file__).with_name("apple_boundary.py")),
                        "--clang-fragments", tmp], check=True)


if __name__ == "__main__":
    tool = Path(sys.argv[0]).name
    if tool in {"clang", "clang++", "mojo", "ar"}:
        launch_tool(tool, sys.argv[1:])
    elif len(sys.argv) >= 2:
        check(sys.argv[1], sys.argv[2:])
    else:
        sys.exit("usage: check_apple_desktop_build.py PATH/TO/build.sh [ARG ...]")
