"""Wheel boundaries and isolated bootstrap behavior without Mojo compilation."""

import base64
import csv
import ctypes
import hashlib
import importlib.util
import io
from pathlib import Path
import shutil
import subprocess
import sys
from unittest.mock import patch
from zipfile import ZipFile

import pytest


RECIPE = Path(__file__).resolve().parents[2] / "scripts/build_python_host_wheel.py"
SPEC = importlib.util.spec_from_file_location("moxi_host_wheel_recipe", RECIPE)
builder = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(builder)


def test_host_builder_can_load_runtime_recipe_without_experiment_imports(tmp_path):
    # The host builder loads the recipe by path, outside the experiment directory.
    with patch.dict(sys.modules, {"deployment": None}):
        with pytest.raises(RuntimeError, match="one installed mojo-compiler"):
            builder.copy_runtime_notices(tmp_path, tmp_path / "notices")


def test_deployment_floor_and_relocation_fields_are_read_from_macho():
    info = builder.parse_load_commands("""
Load command 1
          cmd LC_ID_DYLIB
      cmdsize 48
         name original/_moxi_host.so (offset 24)
Load command 2
          cmd LC_RPATH
      cmdsize 64
         path /build/environment/lib (offset 12)
Load command 3
      cmd LC_BUILD_VERSION
  cmdsize 32
 platform 1
    minos 15.0
      sdk 27.0
""")
    assert info == {"install_id": "original/_moxi_host.so", "rpaths": ["/build/environment/lib"],
                    "minimum_macos": (15, 0)}
    tag = builder.wheel_tag([(11, 0), info["minimum_macos"]])
    python = f"cp{sys.version_info.major}{sys.version_info.minor}"
    assert tag == f"{python}-{python}-macosx_15_0_arm64"


def test_missing_deployment_floor_is_rejected():
    with pytest.raises(ValueError, match="deployment version"):
        builder.parse_load_commands("cmd LC_SYMTAB\ncmdsize 24\n")


def test_unbundled_dependency_is_rejected(tmp_path):
    binary = tmp_path / "_moxi_host.so"
    binary.write_bytes(b"test binary")
    with patch.object(builder, "binary_info", return_value={
        "rpaths": [], "install_id": None, "dependencies": ["/private/compiler/libUnexpected.dylib"]
    }):
        with pytest.raises(ValueError, match="Unbundled dependency"):
            builder.relocate_binary(binary, extension=True)


def test_wheel_metadata_and_record_cover_binary_and_notices(tmp_path):
    stage = tmp_path / "stage"
    dist_info = stage / "moxi_python_host-0.6.0.dist-info"
    licenses = dist_info / "licenses"
    licenses.mkdir(parents=True)
    (licenses / "LICENSE").write_bytes(b"Synthetic license\r\n")
    binary = stage / "_moxi_host.so"
    binary.write_bytes(b"compiled extension fixture")
    wheel = builder.write_wheel(stage, tmp_path / "wheels", "0.6.0", "cp314-cp314-macosx_15_0_arm64")
    with ZipFile(wheel) as archive:
        assert archive.testzip() is None
        metadata = archive.read(dist_info.name + "/METADATA").decode()
        assert "Requires-Dist: moxi == 0.6.0\n" in metadata
        assert "License-File: LICENSE\n" in metadata
        assert archive.read(dist_info.name + "/licenses/LICENSE") == b"Synthetic license\r\n"
        rows = list(csv.reader(io.StringIO(archive.read(dist_info.name + "/RECORD").decode())))
        assert {row[0] for row in rows} == set(archive.namelist())
        for name, digest, size in rows:
            if name.endswith("/RECORD"):
                assert (digest, size) == ("", "")
            else:
                data = archive.read(name)
                expected = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
                assert digest == "sha256=" + expected
                assert size == str(len(data))


@pytest.fixture(scope="module")
def bootstrap_stub(tmp_path_factory):
    if sys.platform != "darwin" or not shutil.which("clang"):
        pytest.skip("The native CPython bootstrap is macOS-only")
    directory = tmp_path_factory.mktemp("python-host-bootstrap")
    stub = directory / "initializer.c"
    stub.write_text("""
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
static int fail;
static char library[4096];
void moxi_test_failure(int value) { fail = value; }
const char *moxi_test_library(void) { return library; }
void *moxi_python_host_initialize(void) {
    const char *value = getenv("MOJO_PYTHON_LIBRARY");
    snprintf(library, sizeof(library), "%s", value ? value : "");
    setenv("PYTHONPATH", ":", 1);
    return fail ? NULL : (void *)(uintptr_t)1;
}
""")
    library = directory / "bootstrap.dylib"
    subprocess.run(["clang", "-dynamiclib", "-Wall", "-Wextra", "-Werror",
                    str(RECIPE.parents[1] / "native/python_host_bootstrap.c"),
                    str(stub), "-o", str(library)], check=True, capture_output=True, text=True)
    bootstrap = ctypes.PyDLL(str(library))
    bootstrap.PyInit__moxi_host.restype = ctypes.c_void_p
    bootstrap.moxi_test_failure.argtypes = [ctypes.c_int]
    bootstrap.moxi_test_library.restype = ctypes.c_char_p
    return bootstrap


@pytest.mark.parametrize("initial", [None, "preserved caller value"])
@pytest.mark.parametrize("failure", [False, True])
def test_bootstrap_binds_running_python_and_restores_environment(bootstrap_stub, monkeypatch, initial, failure):
    names = ("MOJO_PYTHON_LIBRARY", "PYTHONPATH")
    for name in names:
        if initial is None:
            monkeypatch.delenv(name, raising=False)
        else:
            monkeypatch.setenv(name, initial)
    libc = ctypes.CDLL(None)
    libc.getenv.argtypes = [ctypes.c_char_p]
    libc.getenv.restype = ctypes.c_char_p
    before = {name: libc.getenv(name.encode()) for name in names}
    bootstrap_stub.moxi_test_failure(failure)
    assert bootstrap_stub.PyInit__moxi_host() == (None if failure else 1)
    assert bootstrap_stub.moxi_test_library() not in (b"", b"preserved caller value")
    assert {name: libc.getenv(name.encode()) for name in names} == before
