"""Package the prebuilt CPython host and relocatable Mojo runtimes locally.

This is a stdlib-only wheel writer: building needs the pixi compiler environment
and macOS binary tools; installing the resulting wheel runs no build commands.
"""

from __future__ import annotations

import argparse
import base64
import csv
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import sysconfig
import tempfile
import venv
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
DISTRIBUTION = "moxi_python_host"
MODULE = "_moxi_host"
LIBRARY_DIRECTORY = "_moxi_host.libs"
COMPILER_VERSION = "1.1.0"
RUNTIMES = (
    "libKGENCompilerRTShared.dylib",
    "libMSupportGlobals.dylib",
    "libAsyncRTRuntimeGlobals.dylib",
)
SYSTEM_LIBRARY_PREFIXES = ("/usr/lib/", "/System/Library/")
MANIFEST = "moxi-host-build.json"


def command(*args: str) -> str:
    result = subprocess.run(args, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(
            f"{args[0]} failed ({result.returncode}): "
            + (result.stderr.strip() or result.stdout.strip())
        )
    return result.stdout.strip()


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def parse_load_commands(output: str) -> dict:
    """Read the fields used for relocation and the actual deployment floor."""
    lines = output.splitlines()
    rpaths = []
    minimum_versions = []
    install_id = None
    for index, line in enumerate(lines):
        if line.strip() == "cmd LC_RPATH":
            rpaths.append(lines[index + 2].strip().split(" (offset", 1)[0].removeprefix("path "))
        elif line.strip() == "cmd LC_ID_DYLIB":
            install_id = lines[index + 2].strip().split(" (offset", 1)[0].removeprefix("name ")
        elif line.strip() == "cmd LC_BUILD_VERSION":
            fields = dict(row.strip().split(None, 1) for row in lines[index + 2:index + 5])
            if fields.get("platform") != "1":
                raise ValueError("The host wheel requires macOS binaries")
            minimum_versions.append(tuple(map(int, fields["minos"].split("."))))
        elif line.strip() == "cmd LC_VERSION_MIN_MACOSX":
            minimum_versions.append(tuple(map(int, lines[index + 2].split()[1].split("."))))
    if not minimum_versions:
        raise ValueError("Mach-O binary has no macOS deployment version")
    return {"rpaths": rpaths, "install_id": install_id, "minimum_macos": max(minimum_versions)}


def binary_info(path: Path) -> dict:
    info = parse_load_commands(command("otool", "-l", str(path)))
    info["architectures"] = command("lipo", "-archs", str(path)).split()
    if info["architectures"] != ["arm64"]:
        raise ValueError(f"Expected arm64-only binary: {path.name}: {info['architectures']}")
    dependencies = []
    for line in command("otool", "-L", str(path)).splitlines():
        if " (compatibility version " in line:
            dependency = line.strip().split(" (compatibility version ", 1)[0]
            if dependency != info["install_id"]:
                dependencies.append(dependency)
    info["dependencies"] = dependencies
    return info


def relocate_binary(path: Path, *, extension: bool) -> None:
    info = binary_info(path)
    for rpath in info["rpaths"]:
        command("install_name_tool", "-delete_rpath", rpath, str(path))
    for dependency in info["dependencies"]:
        name = Path(dependency).name
        if name in RUNTIMES:
            relative = f"{LIBRARY_DIRECTORY}/{name}" if extension else name
            command("install_name_tool", "-change", dependency, "@loader_path/" + relative, str(path))
        elif not dependency.startswith(SYSTEM_LIBRARY_PREFIXES):
            raise ValueError(f"Unbundled dependency in {path.name}: {dependency}")
    if info["install_id"]:
        command("install_name_tool", "-id", "@loader_path/" + path.name, str(path))
    command("codesign", "--force", "--sign", "-", str(path))
    verify_binary(path, extension=extension)


def verify_binary(path: Path, *, extension: bool) -> dict:
    info = binary_info(path)
    if info["rpaths"]:
        raise ValueError(f"Unexpected runtime search paths in {path.name}: {info['rpaths']}")
    for dependency in info["dependencies"]:
        if dependency.startswith(SYSTEM_LIBRARY_PREFIXES):
            continue
        name = Path(dependency).name
        relative = f"{LIBRARY_DIRECTORY}/{name}" if extension else name
        if name not in RUNTIMES or dependency != "@loader_path/" + relative:
            raise ValueError(f"Non-relocatable dependency in {path.name}: {dependency}")
        if not (path.parent / relative).is_file():
            raise ValueError(f"Missing bundled dependency: {relative}")
    command("codesign", "--verify", str(path))
    return {**info, "sha256": sha256(path)}


def wheel_tag(minimum_versions: list[tuple[int, ...]]) -> str:
    if sys.implementation.name != "cpython" or getattr(sys, "abiflags", "") or sysconfig.get_config_var("Py_GIL_DISABLED"):
        raise ValueError("Use a standard, GIL-enabled CPython interpreter to build this wheel")
    python = f"cp{sys.version_info.major}{sys.version_info.minor}"
    minimum = max(minimum_versions)
    major, minor = (minimum + (0,))[:2]
    return f"{python}-{python}-macosx_{major}_{minor}_arm64"


def copy_runtime_notices(prefix: Path, destination: Path) -> tuple[str, dict]:
    # Reuse the experiment's tested exact-installed-terms policy, including its
    # refusal to replace a valid notice bundle when source notices are missing.
    recipe = ROOT / "experiments/python-native/build_native.py"
    spec = importlib.util.spec_from_file_location("moxi_runtime_notice_recipe", recipe)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.copy_runtime_notices(prefix, destination)


def write_wheel(stage: Path, output: Path, version: str, tag: str) -> Path:
    dist_info = stage / f"{DISTRIBUTION}-{version}.dist-info"
    dist_info.mkdir(exist_ok=True)
    python_version = f"{sys.version_info.major}.{sys.version_info.minor}"
    license_files = sorted(p.relative_to(dist_info / "licenses").as_posix()
                           for p in (dist_info / "licenses").rglob("*") if p.is_file())
    metadata = [
        "Metadata-Version: 2.4", "Name: moxi-python-host", f"Version: {version}",
        "Summary: Optional in-process macOS component host for Moxi",
        f"Requires-Python: =={python_version}.*",
        f"Requires-Dist: moxi == {version}",
        "License-Expression: MIT AND LicenseRef-Modular-Proprietary",
        *("License-File: " + name for name in license_files), "",
        "Local companion wheel; runtime redistribution review has not been performed.", "",
    ]
    (dist_info / "METADATA").write_text("\n".join(metadata))
    (dist_info / "WHEEL").write_text(
        f"Wheel-Version: 1.0\nGenerator: moxi-python-host-local\nRoot-Is-Purelib: false\nTag: {tag}\n"
    )
    (dist_info / "top_level.txt").write_text(MODULE + "\n")
    files = sorted(p for p in stage.rglob("*") if p.is_file() and p.name != "RECORD")
    record = io.StringIO(newline="")
    rows = csv.writer(record, lineterminator="\n")
    for path in files:
        data = path.read_bytes()
        digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
        rows.writerow((path.relative_to(stage).as_posix(), "sha256=" + digest, len(data)))
    rows.writerow((dist_info.relative_to(stage).as_posix() + "/RECORD", "", ""))
    (dist_info / "RECORD").write_text(record.getvalue())
    output.mkdir(parents=True, exist_ok=True)
    wheel = output / f"{DISTRIBUTION}-{version}-{tag}.whl"
    with tempfile.NamedTemporaryFile(dir=output, suffix=".whl.tmp", delete=False) as temporary:
        temporary_path = Path(temporary.name)
    try:
        with ZipFile(temporary_path, "w", compression=ZIP_DEFLATED) as archive:
            for path in sorted(stage.rglob("*"), key=lambda p: (".dist-info" in p.as_posix(), p.as_posix())):
                if path.is_file():
                    archive.write(path, path.relative_to(stage).as_posix())
        temporary_path.replace(wheel)
    finally:
        temporary_path.unlink(missing_ok=True)
    return wheel


def build(extension: Path, prefix: Path, output: Path) -> Path:
    import tomllib  # The pinned build environment supplies Python 3.11+.
    if sys.platform != "darwin" or platform.machine() != "arm64":
        raise ValueError("The optional Python host wheel currently supports macOS arm64 only")
    if not extension.is_file():
        raise ValueError(f"Prebuilt host missing: {extension}; run pixi run python-host-build first")
    records = list((prefix / "conda-meta").glob("mojo-compiler-*.json"))
    if len(records) != 1:
        raise ValueError("Expected one installed mojo-compiler package record")
    compiler = json.loads(records[0].read_text())
    if compiler["version"] != COMPILER_VERSION:
        raise ValueError(f"Unverified Mojo runtime ABI: {compiler['version']}; expected {COMPILER_VERSION}")
    version = tomllib.loads((ROOT / "pyproject.toml").read_text())["project"]["version"]
    with tempfile.TemporaryDirectory(prefix="moxi-python-host-wheel-") as temporary:
        stage = Path(temporary)
        dist_info = stage / f"{DISTRIBUTION}-{version}.dist-info"
        notices = dist_info / "licenses"
        notices.mkdir(parents=True)
        for name, source in {
            "LICENSE": ROOT / "LICENSE", "NOTICE": ROOT / "NOTICE",
            "LICENSE.dataviz": ROOT / "tests/fixtures/wave_a/DATAVIZ-LICENSE",
        }.items():
            shutil.copy2(source, notices / name)
        runtime_license, runtime_notices = copy_runtime_notices(prefix, notices / "mojo-runtime")
        core = stage / (MODULE + sysconfig.get_config_var("EXT_SUFFIX"))
        shutil.copy2(extension, core)
        libraries = stage / LIBRARY_DIRECTORY
        libraries.mkdir()
        originals = {}
        for name in RUNTIMES:
            source = prefix / "lib" / name
            originals[name] = sha256(source)
            shutil.copy2(source, libraries / name)
        binaries = [core, *(libraries / name for name in RUNTIMES)]
        for binary in binaries:
            binary.chmod(0o755)
            relocate_binary(binary, extension=binary == core)
        inspections = {p.relative_to(stage).as_posix(): verify_binary(p, extension=p == core) for p in binaries}
        tag = wheel_tag([tuple(info["minimum_macos"]) for info in inspections.values()])
        build_info = {
            "compiler": {key: compiler[key] for key in ("name", "version", "build")},
            "tag": tag, "source_extension_sha256": sha256(extension),
            "original_runtime_sha256": originals, "binaries": inspections,
            "runtime_license": runtime_license, "runtime_notices": runtime_notices,
            "redistribution_review": "not performed; local companion wheel only",
        }
        (dist_info / MANIFEST).write_text(json.dumps(build_info, indent=2) + "\n")
        wheel = write_wheel(stage, output, version, tag)
    print(json.dumps({"wheel": str(wheel), "sha256": sha256(wheel), "tag": tag}, indent=2))
    return wheel


def build_facade_wheel(output: Path) -> None:
    """Build the matching portable wheel without writing packaging files into the checkout."""
    with tempfile.TemporaryDirectory(prefix="moxi-facade-wheel-") as temporary:
        workspace = Path(temporary)
        source = workspace / "source"
        (source / "docs").mkdir(parents=True)
        for name in ("pyproject.toml", "LICENSE", "NOTICE"):
            shutil.copy2(ROOT / name, source / name)
        shutil.copy2(ROOT / "docs/python.md", source / "docs/python.md")
        shutil.copytree(ROOT / "python", source / "python",
                        ignore=shutil.ignore_patterns("__pycache__", "*.egg-info"))
        builder = workspace / "venv"
        venv.EnvBuilder(with_pip=True).create(builder)
        command(str(builder / "bin/python"), "-m", "pip", "wheel", "--disable-pip-version-check",
                "--no-deps", "--wheel-dir", str(output), str(source))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extension", type=Path, default=ROOT / "dist/python-host/_moxi_host.so")
    parser.add_argument("--prefix", type=Path, default=Path(os.environ.get("CONDA_PREFIX", sys.prefix)))
    parser.add_argument("--output-dir", type=Path, default=ROOT / "dist/python-host/wheels")
    args = parser.parse_args()
    output = args.output_dir.resolve()
    build(args.extension.resolve(), args.prefix.resolve(), output)
    build_facade_wheel(output)


if __name__ == "__main__":
    main()
