"""Inspect and exercise the installed local Python host wheel without compilers."""

from __future__ import annotations

import argparse
import base64
import csv
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import venv
from zipfile import ZipFile

from build_python_host_wheel import (
    DISTRIBUTION, LIBRARY_DIRECTORY, MANIFEST, MODULE, ROOT, RUNTIMES,
    sha256, verify_binary,
)


def inspect_wheel(wheel: Path) -> dict:
    with tempfile.TemporaryDirectory(prefix="moxi-host-inspect-") as temporary:
        stage = Path(temporary)
        with ZipFile(wheel) as archive:
            names = archive.namelist()
            if any(Path(name).is_absolute() or ".." in Path(name).parts for name in names):
                raise ValueError("Wheel contains an unsafe member path")
            if len(set(names)) != len(names):
                raise ValueError("Wheel contains duplicate members")
            dist_info, = {name.split("/", 1)[0] for name in names if ".dist-info/" in name}
            record = dist_info + "/RECORD"
            rows = list(csv.reader(io.StringIO(archive.read(record).decode())))
            if {row[0] for row in rows} != set(names) or len(rows) != len(names):
                raise ValueError("Wheel RECORD does not cover every member exactly once")
            for name, digest, size in rows:
                if name == record:
                    if digest or size:
                        raise ValueError("RECORD must omit its own hash and size")
                    continue
                data = archive.read(name)
                actual = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
                if digest != "sha256=" + actual or size != str(len(data)):
                    raise ValueError("Wheel RECORD mismatch: " + name)
            if any(name.endswith((".mojo", ".o", ".a")) or "/bin/" in name for name in names):
                raise ValueError("Wheel must not include compiler or build inputs")
            manifest = json.loads(archive.read(dist_info + "/" + MANIFEST))
            tags = archive.read(dist_info + "/WHEEL").decode()
            if f"Tag: {manifest['tag']}\n" not in tags or "Root-Is-Purelib: false\n" not in tags:
                raise ValueError("Wheel tags do not match the binary manifest")
            if not wheel.name.endswith("-" + manifest["tag"] + ".whl"):
                raise ValueError("Wheel filename tag does not match metadata")
            if not {"LICENSE", "Third-Party-Notices"} <= manifest["runtime_notices"].keys():
                raise ValueError("Missing compiler/runtime notices")
            for name, digest in manifest["runtime_notices"].items():
                data = archive.read(dist_info + "/licenses/mojo-runtime/" + name)
                if not data or hashlib.sha256(data).hexdigest() != digest:
                    raise ValueError("Runtime notice mismatch: " + name)
            for name, source in {
                "LICENSE": ROOT / "LICENSE", "NOTICE": ROOT / "NOTICE",
                "LICENSE.dataviz": ROOT / "tests/fixtures/wave_a/DATAVIZ-LICENSE",
            }.items():
                if archive.read(dist_info + "/licenses/" + name) != source.read_bytes():
                    raise ValueError("Project notice mismatch: " + name)
            archive.extractall(stage)
        core, = stage.glob(MODULE + "*.so")
        libraries = stage / LIBRARY_DIRECTORY
        if {p.name for p in libraries.iterdir()} != set(RUNTIMES):
            raise ValueError("Unexpected bundled runtime set")
        binaries = [core, *(libraries / name for name in RUNTIMES)]
        inspections = {}
        for binary in binaries:
            relative = binary.relative_to(stage).as_posix()
            info = verify_binary(binary, extension=binary == core)
            if info["sha256"] != manifest["binaries"][relative]["sha256"]:
                raise ValueError("Bundled binary hash mismatch: " + relative)
            inspections[relative] = info
    return {"wheel": wheel.name, "sha256": sha256(wheel), "tag": manifest["tag"],
            "binaries": inspections, "runtime_notices": manifest["runtime_notices"]}


def run_logged(args: list[str], *, log: Path, **kwargs) -> None:
    result = subprocess.run(args, capture_output=True, text=True, **kwargs)
    with log.open("a") as stream:
        stream.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError(f"Consumer command failed ({result.returncode}); see {log}")


def check_consumer(wheel: Path, artifacts: Path, facade_wheel: Path) -> dict:
    artifacts.mkdir(parents=True, exist_ok=True)
    report = inspect_wheel(wheel)
    log = artifacts / "consumer.log"
    log.write_text("")
    with tempfile.TemporaryDirectory(prefix="moxi-host-consumer-") as temporary:
        consumer = Path(temporary)
        environment = consumer / "venv"
        venv.EnvBuilder(with_pip=True).create(environment)
        python = environment / "bin/python"
        empty_path = consumer / "empty-path"
        home = consumer / "home"
        empty_path.mkdir()
        home.mkdir()
        isolated = {"PATH": str(empty_path), "HOME": str(home), "PYTHONMALLOC": "debug"}
        run_logged([str(python), "-I", "-m", "pip", "install", "--disable-pip-version-check",
                    "--no-index", str(facade_wheel), str(wheel)], log=log, env=isolated, cwd=consumer)
        run_logged([str(python), "-I", "-m", "pip", "check"], log=log, env=isolated, cwd=consumer)
        code = """
import importlib.metadata
import ctypes
import json
import os
from pathlib import Path
import shutil
import sys
assert all(shutil.which(name) is None for name in ('mojo', 'clang', 'cc', 'pixi'))
assert all(name not in os.environ for name in ('CONDA_PREFIX', 'DYLD_LIBRARY_PATH'))
libc = ctypes.CDLL(None)
libc.getenv.argtypes = [ctypes.c_char_p]
libc.getenv.restype = ctypes.c_char_p
environment_before = {name: libc.getenv(name) for name in (b'MOJO_PYTHON_LIBRARY', b'PYTHONPATH')}
import _moxi_host
import moxi
assert {name: libc.getenv(name) for name in environment_before} == environment_before
assert callable(_moxi_host.run)
assert callable(moxi.run)
assert Path(_moxi_host.__file__).is_relative_to(Path(sys.prefix))
assert Path(moxi.__file__).is_relative_to(Path(sys.prefix))
print(json.dumps({'native_module': Path(_moxi_host.__file__).name,
                  'facade_version': importlib.metadata.version('moxi'),
                  'companion_version': importlib.metadata.version('moxi-python-host'),
                  'python': sys.version, 'compiler_in_path': False,
                  'caller_environment_preserved': True,
                  'isolated_import': 'passed'}))
"""
        for name, additions in (
            ("unset", {}),
            ("custom", {"MOJO_PYTHON_LIBRARY": "/synthetic/caller/libpython.dylib", "PYTHONPATH": "/synthetic/caller"}),
        ):
            result = subprocess.run([str(python), "-I", "-c", code], cwd=consumer,
                                    env={**isolated, **additions}, capture_output=True, text=True)
            with log.open("a") as stream:
                stream.write(result.stdout + result.stderr)
            if result.returncode:
                raise RuntimeError(f"Isolated native import failed ({name}, {result.returncode}); see {log}")
            if name == "unset":
                report["consumer"] = json.loads(result.stdout)
        report["consumer_environment_variants"] = ["unset", "custom"]
    report["unchecked"] = ["AppKit window interaction (covered by the separate host UI check)",
                           "other CPython/macOS versions", "runtime redistribution approval"]
    (artifacts / "consumer.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"wheel": report["wheel"], "consumer": report["consumer"],
                      "evidence": str(artifacts / "consumer.json")}, indent=2))
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wheel", nargs="?", type=Path)
    parser.add_argument("--facade-wheel", type=Path, help="Override the matching portable wheel beside the host wheel")
    parser.add_argument("--artifacts", type=Path, default=ROOT / "dist/python-host/evidence")
    args = parser.parse_args()
    wheel = args.wheel
    if wheel is None:
        python = f"cp{sys.version_info.major}{sys.version_info.minor}"
        wheels = list((ROOT / "dist/python-host/wheels").glob(f"{DISTRIBUTION}-*-{python}-{python}-*.whl"))
        if len(wheels) != 1:
            parser.error("Pass a wheel path; expected exactly one wheel for this CPython version")
        wheel, = wheels
    version = wheel.name.split("-")[1]
    facade_wheel = args.facade_wheel or wheel.with_name(f"moxi-{version}-py3-none-any.whl")
    check_consumer(wheel.resolve(), args.artifacts.resolve(), facade_wheel.resolve())


if __name__ == "__main__":
    main()
