"""Build this checkout with the locked toolchain, then run the actual Moxi app."""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUT = ROOT / "dist/sketchpad"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-check", action="store_true")
    parser.add_argument("--build-only", action="store_true")
    parser.add_argument("--replay", type=Path, help="Build and run the native replay driver")
    args = parser.parse_args()
    manifest = Path(os.environ.get("MOXI_PIXI_MANIFEST", ROOT / "pixi.toml")).resolve()
    mojo = ["pixi", "run", "--locked"]
    if manifest != ROOT / "pixi.toml":
        if manifest.with_name("pixi.lock").read_bytes() != (ROOT / "pixi.lock").read_bytes():
            raise RuntimeError("Reused toolchain must have the same pixi.lock as this checkout")
        mojo.append("--no-install")
    mojo.extend(["--manifest-path", str(manifest), "mojo"])
    OUT.mkdir(parents=True, exist_ok=True)
    subprocess.run(["bash", str(ROOT / "experiments/layout-kiwi/scripts/build.sh")],
                   cwd=ROOT, check=True)
    layout_flags = ["-I", str(ROOT / "src"), "-Xlinker",
                    str(ROOT / "experiments/layout-kiwi/build/liblayout_kiwi.a"),
                    "-Xlinker", "-lc++"]
    if args.model_check:
        check = OUT / "geometry-check"
        subprocess.run([*mojo, "build", *layout_flags, str(HERE / "geometry_check.mojo"),
                        "-o", str(check)], cwd=ROOT, check=True)
        subprocess.run([str(check)], cwd=ROOT, check=True)
        return
    obj = OUT / ("replay.o" if args.replay else "native.o")
    backend = ROOT / ("native/tests/macos_window_replay.m" if args.replay else "native/macos_window.m")
    subprocess.run(["clang", "-O2", "-fobjc-arc", "-fmodules", "-c", str(backend),
                    "-o", str(obj)], cwd=ROOT, check=True)
    if args.replay:
        app = OUT / "sketchpad-replay"
    else:
        bundle = OUT / "Sketchpad.app"
        app = bundle / "Contents/MacOS/sketchpad"
        app.parent.mkdir(parents=True, exist_ok=True)
        with (bundle / "Contents/Info.plist").open("wb") as stream:
            plistlib.dump(dict(CFBundleIdentifier="org.moxi.sketchpad",
                              CFBundleName="Moxi Sketchpad", CFBundleExecutable="sketchpad",
                              CFBundlePackageType="APPL", CFBundleShortVersionString="0.1.0",
                              NSHighResolutionCapable=True), stream)
    entry = HERE / ("replay.mojo" if args.replay else "app.mojo")
    subprocess.run([*mojo, "build", *layout_flags, "-Xlinker", str(obj),
                    "-Xlinker", "-framework", "-Xlinker", "Cocoa", str(entry),
                    "-o", str(app)], cwd=ROOT, check=True)
    if args.build_only:
        print(app)
        return
    command = [str(app)]
    if args.replay:
        for fixture in ("guide", "irregular"):
            directory = args.replay.resolve() / fixture
            directory.mkdir(parents=True, exist_ok=True)
            with (directory / "state.txt").open("w") as trace:
                subprocess.run([*command, str(directory), fixture],
                               cwd=ROOT, stdout=trace, check=True)
        return
    subprocess.run(command, cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
