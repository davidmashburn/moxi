"""Exercise the portable release checks offline, without building or installing."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
import venv


ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "scripts"

FACADE = """
print(__file__)
class PlotSpec:
    def __init__(self, title): pass
    def add_line(self, name): pass
    def add_scatter(self, name): pass

class Figure:
    def to_png(self): return bytes.fromhex("89504e470d0a1a0a")
    def to_svg(self): return b"<svg/>"
    def to_rgba(self): return bytes(32 * 24 * 4)

def plot(*args, **kwargs): return Figure()
"""


class PortableConsumerTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()

    @unittest.skipIf(sys.platform == "win32", "Bash recipes use a POSIX venv")
    def test_smoke_commands_check_the_venv_payload(self):
        prefix = self.root / "venv"
        venv.EnvBuilder(with_pip=False, symlinks=True).create(prefix)
        site = subprocess.check_output([
            prefix / "bin/python", "-I", "-c",
            "import sysconfig; print(sysconfig.get_path('purelib'))",
        ], text=True).strip()
        installed = Path(site) / "moxi.py"
        self.assertIn(prefix, installed.parents)
        installed.write_text(FACADE + """
import os
if os.environ.get("BROKEN"):
    setattr(Figure, os.environ["BROKEN"], lambda self: b"")
""")
        shadow = self.root / "source"
        shadow.mkdir()
        (shadow / "moxi.py").write_text(FACADE)

        for script, extra in (("python_check.sh", "to_rgba"), ("python_package_consumer.sh", "to_svg")):
            # Run the actual final command, including its flags, without the build steps.
            command = re.search(
                r"""^"\$venv_dir/bin/python" [^\n]* <<'PY'\n.*?^PY$""",
                (SCRIPTS / script).read_text(), re.MULTILINE | re.DOTALL,
            ).group()
            for cwd, env, broken in (
                (self.root, {}, None),
                (shadow, {"PYTHONPATH": str(shadow), "PYTHONOPTIMIZE": "1"}, None),
                (shadow, {}, "to_png"),
                (self.root, {"PYTHONPATH": "source"}, "to_png"),
                (self.root, {"PYTHONOPTIMIZE": "1"}, "to_png"),
                (self.root, {"PYTHONOPTIMIZE": "1"}, extra),
            ):
                with self.subTest(script=script, cwd=cwd, env=env, broken=broken):
                    result = subprocess.run(
                        ["bash", "-c", command],
                        env={"venv_dir": str(prefix), "BROKEN": broken or "", **env},
                        cwd=cwd, capture_output=True, text=True, timeout=10,
                    )
                    self.assertIn(str(installed), result.stdout, result.stderr)
                    if broken:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn("AssertionError", result.stderr)
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn("passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
