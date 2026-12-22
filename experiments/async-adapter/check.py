"""Run from the locked Mojo environment. A printed trace alone cannot prove exit."""

import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def check(binary):
    result = subprocess.run(
        [binary], text=True, stdout=subprocess.PIPE, timeout=10, check=True
    )
    print(result.stdout, end="")
    before, after = result.stdout.split("Native AsyncRT\n")
    baseline = before.splitlines()
    native = after.splitlines()
    if baseline[1:-1] != native[:-2]:
        raise RuntimeError("Delivery traces differ")
    if native[-1] != "Joined AsyncRT jobs: 7":
        raise RuntimeError("Missing job joins")
    if int(native[-2].split()[-1]) < int(baseline[-1].split()[-1]) + 7:
        raise RuntimeError("Expected a gated frame for each job")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "adapter"
        subprocess.run(
            ["mojo", "build", "-I", ROOT / "src", HERE / "adapter.mojo", "-o", binary],
            check=True,
        )
        check(binary)
