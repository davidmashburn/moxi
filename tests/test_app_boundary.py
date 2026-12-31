import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from check_app_boundary import check, core_issues, source_issues


class ApplicationBoundary(unittest.TestCase):
    def test_core_independence(self):
        for source in ("from moxi_demo.lesson import Widget", "import moxi_plot as plots"):
            self.assertTrue(list(core_issues("core", source)))
        self.assertFalse(list(core_issues("core", '"import moxi_demo"\nfrom .paint import moxi_renderer')))

    def test_platform_escape_hatches(self):
        for source in [
            "from std.ffi import external_call as call",
            "from moxi.macos import window", "import " + "UIKit",
            "from std.sys.info import CompilationTarget", 'path = "/System/Library/Fonts"',
            "comptime if is_ios():", "def callback() abi('C'):",
            "var w = MacOSWindow()", "from moxi.metal import run_metal_window",
            "comptime if backend == BACKEND_LINUX:", "from moxi.apple_bundle import path",
            'test = "moxi_window_scale_factor"', "comptime if MOXI_CANVAS_HOST:",
            "view.mount(window.handle)", "view._handle", "source.handle",
            "@export", 'var symbol = "moxi_host_write"',
            'h.button("arrow.uturn.backward")', 'var source = "NSApplicationIcon"',
        ]:
            with self.subTest(source=source):
                self.assertTrue(list(source_issues("helper", source, {"arrow.uturn.backward"})))

    def test_portable_source_and_prose(self):
        text = ('"""UIKit and external_call belong below Moxi."""\n'
                'from moxi import tool_icons as icons\n'
                'h.button("Brush", icons.BRUSH)  # UIKit\n')
        self.assertEqual(list(source_issues("app", text, set())), [])

    def test_checks_helpers_native_files_and_mapping(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            def put(name, text):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            put("src/moxi/tool_icons.mojo", 'comptime TOOL = "tool:test"')
            host = "native/ios/MoxiAppViewController" + ".m"
            put(host, '@"tool:test": @"test.icon"')
            self.assertEqual(list(check(root)), [])
            put("examples/mobile/new/helpers/icon.mojo", 'var raw = "test.icon"')
            put("examples/mobile/new/adapter.swift", "")
            put("src/moxi_vector/helper.mojo", "import std.ffi")
            self.assertEqual(len(list(check(root))), 3)
            put("examples/simple.mojo", "from moxi.macos import window")
            put("examples/math/panel.mojo", "import std.ffi")
            put("src/moxi_demo/lesson.mojo", "var w = MacOSWindow()")
            put("src/moxi_demo/demo_entry.mojo", 'source = "examples/next/entry.mojo"')
            put("examples/next/entry.mojo", "import std.ffi")
            self.assertEqual(len(list(check(root))), 7)
            put("src/moxi_fractal/demo.mojo", "import std.ffi")
            put("src/moxi_demo/demo_entry.mojo", '    "src/moxi/lesson.mojo",')
            put("src/moxi/lesson.mojo", "comptime if MOXI_PORTABLE_HOST:")
            self.assertEqual(len(list(check(root))), 9)
            put(host, "")
            self.assertIn("disagree", next(check(root)))
