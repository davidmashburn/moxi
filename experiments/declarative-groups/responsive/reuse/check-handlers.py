"""Keep the right displayed document and deliberately bind its sibling's writer."""

from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent


def check(style):
    with tempfile.TemporaryDirectory(prefix="moxi-review-handler-") as folder:
        variant = Path(folder) / style
        shutil.copytree(ROOT / style, variant)
        path = variant / "review_surface.mojo"
        source = path.read_text()
        if source.count("ReviewQueue.edit_held") != 1:
            raise RuntimeError(f"{style}: expected one pinned write binding")
        path.write_text(source.replace("ReviewQueue.edit_held", "ReviewQueue.edit_active"))
        includes = ["-I", str(variant)]
        if style == "plain":
            includes += ["-I", "../drawer/typed"]
        result = subprocess.run(
            ["pixi", "run", "--locked", "mojo", "run", "-I", "../../../../src",
             "-I", "../..", "-I", "..", "-I", "../drawer", *includes, "review_check.mojo"],
            cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        if result.returncode == 0 or "pin edit missed its selection or changed the active review" not in result.stdout:
            raise RuntimeError(f"{style}: expected the independent-write check to fail\n{result.stdout}")
        print(f"PASS {style}: the misbound writer compiled and the pinned edit check caught it", flush=True)


if __name__ == "__main__":
    for surface in ("plain", "slots"):
        check(surface)
