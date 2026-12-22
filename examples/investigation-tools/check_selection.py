"""Exercise the native workbench → selected CSV → investigation → fixed panel."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
BIN = HERE.parents[1] / "dist/investigation-tools"


def packaged_replay(root):
    """Use the normal packager, then move the sealed app away from its build tree."""
    build = root / "build"
    (build / "investigation-tools").mkdir(parents=True)
    for name in ("moxi-data-workbench", "investigation-tools/investigation"):
        shutil.copy2(BIN / "cohort-replay" / name, build / name)
    scripts = HERE.parents[1] / "scripts"
    sys.path.insert(0, str(scripts))
    from build_python_host_wheel import RUNTIMES, binary_info, verify_binary

    subprocess.run(["bash", scripts / "package_workbench_app.sh", "--with-investigation", build],
                   check=True, timeout=90)
    bundle = root / "Relocated α" / "Moxi Data Workbench.app"
    bundle.parent.mkdir()
    (build / "investigation-tools" / bundle.name).rename(bundle)
    shutil.rmtree(build)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    contents = bundle / "Contents"
    fixture = contents / "Resources/sensors.csv"
    assert fixture.read_bytes() == (HERE / fixture.name).read_bytes()
    # A successful launch alone could be using the developer's installed Mojo.
    workbench = contents / "MacOS/moxi-data-workbench"
    helper = contents / "Helpers/investigation"
    for binary in (workbench, helper):
        assert binary_info(binary)["rpaths"] == ["@executable_path/../Frameworks"], binary
    for name in RUNTIMES:
        verify_binary(contents / "Frameworks" / name, extension=False)
    return workbench, helper, fixture


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packaged", action="store_true", help="replay offscreen from a relocated signed app")
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--dest", type=Path, help="retain native captures and the saved panel")
    args = parser.parse_args()
    if not args.skip_build:
        modes = ("--cohort-replay",) if args.packaged else ("--workbench-replay", "--replay")
        for mode in modes:
            subprocess.run(["bash", HERE / "build.sh", mode], check=True, timeout=900)
    env = {"PATH": "/usr/bin:/bin"} if args.packaged else dict(os.environ)
    for key in ("MOXI_COHORT_CAPTURE", "MOXI_I10_LAYOUT_CHECK", "MOXI_I10_UNICODE_CHECK"):
        env.pop(key, None)
    if args.dest:
        args.dest.mkdir(parents=True, exist_ok=True)
        env["MOXI_COHORT_CAPTURE"] = str(args.dest.resolve())
    with tempfile.TemporaryDirectory(prefix="moxi-selection-") as temp:
        root = Path(temp).resolve()
        work = root / "data"
        work.mkdir()
        if args.packaged:
            workbench, app, fixture = packaged_replay(root)
            home = root / "home"
            home.mkdir()
            env.update(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home))
        else:
            workbench, app, fixture = BIN / "workbench-replay", BIN / "investigation-replay", HERE / "sensors.csv"
        source = work / "sensors.csv"
        shutil.copyfile(fixture, source)
        export = work / "sensors.csv.selected.csv"
        panel = work / "panel.json"
        command = [app, "--selection", export]
        create = dict(env, MOXI_I10_REPLAY="selection")

        def export_native(*options):
            subprocess.run([workbench, *options], cwd=work, env=env,
                           timeout=60, check=True)
            return export.read_text()

        hidden = export_native("--hidden")
        assert "207,1.0,58.0\n" in hidden
        export.unlink()
        valid = export_native()
        header = "key,sample,reading\n"
        first = "641,5.0,108.0\n"
        assert valid == header + first + "530,4.0,92.0\n318,2.0,72.0\n863,7.0,152.0\n"
        subprocess.run(command, cwd=work, env=create, timeout=60, check=True)
        saved = panel.read_bytes()
        data = json.loads(saved)
        assert data["members"] == [318, 530, 641, 863] and data["cohort_name"] == "Filtered α"
        assert data["model"] == "linear" and data["coefficients"] == [35, 16, 0]
        assert data["membership"] == "frozen" and data["fixture"] == "sensor-curve-v1"
        if args.dest:
            shutil.copyfile(panel, args.dest / "selection-panel.json")
            shutil.copyfile(export, args.dest / "selection.csv")

        invalid = {
            "hidden": (hidden, "below 70"),
            "unknown": (valid.replace("641", "642"), "Unknown sensor key"),
            "duplicate": (valid + first, "unique non-negative integers"),
            "stale sample": (valid.replace("5.0", "4.0"), "Stale sample"),
            "stale reading": (valid.replace("108.0", "109.0"), "Stale sample"),
            "rounded": (valid.replace("108.0", "108.000001"), "unmodified"),
            "missing": (valid.replace("108.0", ""), "Stale sample"),
            "malformed": (valid.replace("108.0", "oops"), "malformed numeric"),
            "wrong fields": (valid.replace("reading", "weight"), "Expected key,sample,reading"),
            "extra field": (header.rstrip() + ",extra\n641,5.0,108.0,1.0\n", "Expected key,sample,reading"),
            "generated keys": ("sample,reading\n5.0,108.0\n", "Unknown sensor key"),
            "empty": (header, "nonempty"),
            "oversize": (valid + "\n" * 1024, "exceeds 1 KiB"),
        }
        for label, (contents, diagnostic) in invalid.items():
            export.write_text(contents)
            result = subprocess.run(command, cwd=work, env=create, timeout=30,
                                    capture_output=True, text=True)
            assert result.returncode == 1 and diagnostic in result.stderr, (label, result)
            assert panel.read_bytes() == saved, label
        print(f"PASS {len(invalid)} rejected exports preserved the saved panel")
        source.unlink()
        export.unlink()
        missing = subprocess.run(command, cwd=work, env=create, timeout=30,
                                 capture_output=True, text=True)
        assert missing.returncode == 1 and "Failed to open file" in missing.stderr, missing
        assert panel.read_bytes() == saved
        print("PASS missing selection preserved the saved panel")
        export.write_text(valid)
        subprocess.run(command, cwd=work, env=create, timeout=60, check=True)
        assert panel.read_bytes() == saved
        export.unlink()
        print("PASS corrected selection imported after invalid and missing inputs")
        subprocess.run([app], cwd=work, env=dict(env, MOXI_I10_REPLAY="selection-reopen"),
                       timeout=60, check=True)
        assert panel.read_bytes() == saved
        print("PASS fresh-process reopen and refit without either working CSV")
        if args.packaged:
            subprocess.run(["codesign", "--verify", "--deep", "--strict", app.parents[2]], check=True)
            print("PASS relocated bundle seal intact after replay")


if __name__ == "__main__":
    main()
