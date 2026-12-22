"""Stage the optional local investigation helper before signing Workbench."""
from pathlib import Path
import shutil
import subprocess
import sys

from build_python_host_wheel import RUNTIMES, binary_info, relocate_binary

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "experiments/python-native"))
from build_native import copy_runtime_notices


def stage(app, investigation):
    contents = app / "Contents"
    workbench = contents / "MacOS/moxi-data-workbench"
    helper = contents / "Helpers/investigation"
    helper.parent.mkdir()
    shutil.copy2(investigation, helper)
    resources = contents / "Resources"
    shutil.copyfile(ROOT / "examples/investigation-tools/sensors.csv", resources / "sensors.csv")

    # Both linker outputs must name the same installed compiler environment.
    paths = binary_info(workbench)["rpaths"]
    if len(paths) != 1 or not Path(paths[0]).is_absolute() or binary_info(helper)["rpaths"] != paths:
        raise ValueError("Build both executables with the same pinned Mojo environment")
    runtime = Path(paths[0])
    copy_runtime_notices(runtime.parent, resources / "runtime-notices")
    frameworks = contents / "Frameworks"
    frameworks.mkdir()
    for name in RUNTIMES:
        shutil.copy2(runtime / name, frameworks / name)
    for name in RUNTIMES:
        relocate_binary(frameworks / name, extension=False)
    for binary in (workbench, helper):
        subprocess.run(["install_name_tool", "-rpath", str(runtime),
                        "@executable_path/../Frameworks", binary], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", helper], check=True)


if __name__ == "__main__":
    stage(*map(Path, sys.argv[1:]))
