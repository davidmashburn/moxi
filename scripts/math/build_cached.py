#!/usr/bin/env python3
"""Cache native math builds per target, including configurable paths and toolchains."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess


NATIVE_OBJECTS = ("window.o", "font.o")
TARGETS = {
    "axis": ("axis_demo",),
    "workbench": ("workbench",),
    "consumer": ("consumer",),
    "full": ("axis_demo", "workbench", "consumer"),
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def collect_inputs(repo, hb, target):
    inputs = {repo / "pixi.toml", repo / "pixi.lock"}
    for pattern in (
        "src/**/*.mojo", "scripts/math/*.sh", "scripts/math/*.py",
        "native/*.h", "native/*.inc", "native/macos_window.m", "native/math/*.m",
    ):
        inputs.update(repo.glob(pattern))
    for name in TARGETS[target]:
        inputs.add(repo / "examples/math" / f"{name}.mojo")
    inputs.update((hb / "include/harfbuzz").rglob("*.h"))
    inputs.add(hb / "lib/libharfbuzz.dylib")
    return inputs


def tool_fingerprint(repo):
    tools = {}
    for command in (
        ["clang", "--version"], ["pixi", "run", "--frozen", "mojo", "--version"],
        ["xcrun", "--show-sdk-path"], ["xcrun", "--show-sdk-version"],
    ):
        tools[" ".join(command)] = subprocess.check_output(command, cwd=repo, text=True)
    return {
        "tools": tools,
        "clang": shutil.which("clang"),
        "environment": {name: os.environ.get(name) for name in (
            "SDKROOT", "MACOSX_DEPLOYMENT_TARGET", "DEVELOPER_DIR",
        )},
    }


def fingerprint(repo, hb, target):
    return {
        "repo": str(repo),
        "target": target,
        "inputs": {str(p): digest(p) for p in sorted(collect_inputs(repo, hb, target))},
        **tool_fingerprint(repo),
    }


def output_hashes(work, target):
    paths = [work / name for name in (*NATIVE_OBJECTS, *TARGETS[target])]
    if not all(p.is_file() for p in paths):
        return None
    if not all(os.access(work / name, os.X_OK) for name in TARGETS[target]):
        return None
    return {p.name: digest(p) for p in paths}


def main(force=False, target="full"):
    if target not in TARGETS:
        raise ValueError(f"unknown math build target: {target}")
    repo = Path(__file__).resolve().parents[2]
    work = Path(os.environ.get("MOXI_D02_BUILD_DIR", "/tmp/moxi-d02"))
    hb = Path(os.environ.get("MOXI_HARFBUZZ_PREFIX", "/opt/homebrew/opt/harfbuzz"))
    os.chdir(repo)
    work.mkdir(parents=True, exist_ok=True)
    stamp = work / (".build-cache.json" if target == "full" else f".build-cache-{target}.json")
    with (work / ".build-cache.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        inputs = fingerprint(repo, hb, target)
        try:
            previous = json.loads(stamp.read_text())
        except (OSError, ValueError):
            previous = None
        outputs = output_hashes(work, target)
        record = {"inputs": inputs, "outputs": outputs}
        if not force and outputs is not None and previous == record:
            print(f"Native math build cache hit ({target}): {work}")
            return
        stamp.unlink(missing_ok=True)
        try:
            subprocess.run(
                ["bash", "scripts/math/build.sh", "--uncached", "--target", target],
                check=True,
            )
        except subprocess.CalledProcessError:
            for name in TARGETS[target]:
                (work / name).unlink(missing_ok=True)
            raise
        outputs = output_hashes(work, target)
        if outputs is None:
            raise RuntimeError(
                f"native math build for target {target} did not produce all outputs"
            )
        if fingerprint(repo, hb, target) == inputs:
            temporary = stamp.with_suffix(".tmp")
            temporary.write_text(json.dumps({"inputs": inputs, "outputs": outputs}))
            temporary.replace(stamp)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--force", action="store_true", help="rebuild even when inputs are unchanged")
    parser.add_argument(
        "--target",
        default="full",
        choices=sorted(TARGETS),
        help="which math binaries to build (default: full)",
    )
    args = parser.parse_args()
    main(force=args.force, target=args.target)
