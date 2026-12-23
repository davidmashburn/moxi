"""Run the standalone saved-panel consumer with disposable synthetic CSVs."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
BIN = HERE.parents[1] / "dist/investigation-tools"
KEYS = [318, 530, 641, 863]


def check(root):
    root.mkdir(parents=True, exist_ok=False)
    source = root / "sensors.csv"
    selection = root / "sensors.csv.selected.csv"
    shutil.copyfile(HERE / source.name, source)
    selection.write_text("key,sample,reading\n641,5.0,108.0\n530,4.0,92.0\n318,2.0,72.0\n863,7.0,152.0\n")
    subprocess.run([BIN / "fixed-panel-tests", "create", root], check=True, timeout=60)
    panel = root / "panel.json"
    original = panel.read_bytes()
    source.unlink()
    selection.unlink()
    assert not source.exists() and not selection.exists()

    def consume(*options):
        assert not source.exists() and not selection.exists()
        result = subprocess.run([BIN / "fixed-panel", panel, *options], check=True,
                                capture_output=True, text=True, timeout=60)
        lines = result.stdout.splitlines()
        data = json.loads(lines[0])
        assert data["members"] == KEYS
        assert data["controls"] == ["refit", "coefficients"]
        assert data["target"] == "sensor.reading.by.sample-index.v1"
        return data, float(lines[1].removeprefix("SSE "))

    data, sse = consume()
    assert data["coefficients"] == [34, 16, 0] and abs(sse - 144) < 1e-7
    assert panel.read_bytes() == original
    print("PASS standalone reopen: both CSVs absent, same four keys, 34 + 16x, SSE 144")
    data, sse = consume("--refit")
    assert data["coefficients"] == [34, 16, 0] and abs(sse - 144) < 1e-7
    assert panel.read_bytes() == original
    data, sse = consume("--coefficients", "35", "16", "0")
    assert data["coefficients"] == [35, 16, 0] and abs(sse - 148) < 1e-7
    edited = panel.read_bytes()
    data, sse = consume()
    assert data["coefficients"] == [35, 16, 0] and abs(sse - 148) < 1e-7
    assert panel.read_bytes() == edited
    print("PASS standalone edit/save/fresh-process reopen: 35 + 16x, SSE 148")
    invalid = json.loads(edited)
    invalid["target"] = "different.target.v1"
    (root / "wrong-target.json").write_text(json.dumps(invalid))
    subprocess.run([BIN / "fixed-panel-tests", "reject", root], check=True, timeout=60)
    assert panel.read_bytes() == edited
    result = subprocess.run([BIN / "fixed-panel", panel, "--coefficients", "35", "16", "1"],
                            capture_output=True, text=True, timeout=60)
    assert result.returncode != 0 and panel.read_bytes() == edited
    print("PASS rejected CLI edit preserves saved bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--dest", type=Path, help="new directory in which to retain fixtures and saved panel")
    args = parser.parse_args()
    if not args.skip_build:
        subprocess.run(["bash", HERE / "build_fixed_panel.sh"], check=True, timeout=900)
    if args.dest:
        check(args.dest.resolve())
    else:
        with tempfile.TemporaryDirectory(prefix="moxi-fixed-panel-") as temp:
            check(Path(temp) / "fixture")


if __name__ == "__main__":
    main()
