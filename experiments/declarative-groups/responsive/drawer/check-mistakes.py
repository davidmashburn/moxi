"""Inject one realistic authoring mistake per temporary copy and check its symptom."""

from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent
CASES = (
    ("direct", "with KeyedScope(ui, DUPLICATE_SCOPE):",
     "with KeyedScope(ui, PRIMARY_SCOPE):", "duplicate identity:"),
    ("typed", "DraftEditor(String(model.draft.selected.value),",
     'DraftEditor("document",', "document switch accepted stale input"),
    ("helper", "DUPLICATE_LABEL, PINNED, PINNED)",
     "DUPLICATE_LABEL, PINNED, DRAWER)", "missing editor in panel"),
)


def check(style, old, new, symptom):
    with tempfile.TemporaryDirectory(prefix="moxi-drawer-") as folder:
        variant = Path(folder) / style
        shutil.copytree(ROOT / style, variant)
        surface = variant / "drawer_surface.mojo"
        source = surface.read_text()
        if source.count(old) != 1:
            raise ValueError(f"{style} mutation needs updating")
        surface.write_text(source.replace(old, new))
        result = subprocess.run(
            ["pixi", "run", "--locked", "mojo", "run", "-I", "../../../../src",
             "-I", "../..", "-I", "..", "-I", str(variant), "drawer_check.mojo"],
            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        if result.returncode == 0 or symptom not in result.stdout:
            raise RuntimeError(f"{style} failed to detect {symptom!r}\n{result.stdout}")
        print(f"PASS {style} detected {symptom}", flush=True)


if __name__ == "__main__":
    for case in CASES:
        check(*case)
