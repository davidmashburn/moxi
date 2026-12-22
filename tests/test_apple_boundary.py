"""Boundary fixtures are materialized in a temporary checkout so CI scans the real repository."""
import re
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from apple_boundary import clang_records, compiled_issues, mojo_inputs, read_ledger, scan


class HostProject(unittest.TestCase):
    def test_ios_object_ids_are_unique(self):
        # Xcode silently resolves duplicate IDs to the last object, even across
        # phases. A framework once displaced the Metal fallback in Sources.
        root = Path(__file__).resolve().parents[1]
        project = root / "native/ios/MoxiHost.xcodeproj/project.pbxproj"
        definitions = re.findall(
            r"^\s*([0-9A-Fa-f]{24})\s*(?:/\*.*?\*/\s*)?=\s*\{\s*isa\s*=",
            project.read_text(), re.MULTILINE,
        )
        self.assertTrue(definitions)
        self.assertCountEqual(definitions, set(definitions))


class BoundaryFixture(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name)
        self.host = Path("native/host.m")
        self.owners = {self.host: {"owner": "backend"}}
        self.write(self.host, "#import <UIKit/UIKit.h>\n")
        self.backend = {(self.root / self.host).resolve()}

    def write(self, name, contents):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents)
        return Path(name)

    def compile(self, name, *args):
        return compiled_issues([{"directory": str(self.root), "file": str(name),
                                 "arguments": ["clang", *args, "-c", str(name)]}], self.backend)

    def test_portable_app_links_to_backend(self):
        app = self.write("examples/scene.c", '#include "../native/host.h"\nvoid app(void) { present(); }')
        self.write("native/host.h", "void present(void);")
        recipe = self.write("examples/build.sh", "clang -c native/host.m\nclang scene.c host.o")
        findings, edges = scan(self.root, [app, recipe, self.host], self.owners)
        self.assertEqual(set(findings), {self.host})
        self.assertFalse(edges)
        self.assertFalse(self.compile(app) + self.compile(self.host, "-xobjective-c"))

    def test_app_local_wrapper_is_rejected(self):
        wrapper = self.write("examples/wrapper.cpp", '#include "../native/host.m"\n')
        findings, _ = scan(self.root, [wrapper], self.owners)
        self.assertIn(wrapper, findings)
        self.assertTrue(self.compile(wrapper))

    def test_generated_templates_and_evidence_sources_are_still_inputs(self):
        template = self.write("examples/templates/window.mm.in", "int app(void);")
        archived = self.write("examples/evidence/old.M", "int show(void);")
        findings, _ = scan(self.root, [template, archived], self.owners)
        self.assertEqual(set(findings), {template, archived})

    def test_source_owner_cannot_exempt_an_app(self):
        for owner in ("legacy", "backend", "backend-test", "data"):
            manifest = self.write("sources.tsv", "path\towner\nexamples/demo.m\t" + owner + "\n")
            with self.assertRaises(ValueError):
                read_ledger(self.root / manifest)

    def test_new_apple_sources_and_recipes(self):
        objcxx = self.write("examples/other.mm", "int value;")
        swift = self.write("examples/other.swift", "import SwiftUI")
        py = self.write("scripts/generate.py", "out = build / 'adapter.mm'\nargs = ['-x', 'objective-c++']")
        annotated = self.write("examples/native.swift", "@preconcurrency import class AppKit.NSWindow")
        runtime = self.write("examples/window.mojo", 'external_call["objc_getClass", OpaquePointer]("NSWindow")')
        findings, edges = scan(self.root, [objcxx, swift, py, annotated, runtime], self.owners)
        self.assertEqual(set(findings), {objcxx, swift, annotated, runtime})
        self.assertTrue(any(token == "adapter.mm" for _, token in edges))
        self.assertTrue(any("objective-c++" in token for _, token in edges))

    def test_generated_mojo_entry_and_transitive_import(self):
        self.write("build/start.mojo", "from generated.model import draw")
        self.write("build/lib/generated/model.mojo", "from .native import draw")
        shim = self.write("build/lib/generated/native.mojo", "import AppKit")
        record = {"directory": str(self.root), "arguments": ["build", "-I", "build/lib", "build/start.mojo"]}
        result = dict(mojo_inputs(record))
        self.assertEqual(result[(self.root / shim).resolve()], "import AppKit")

    def test_compiler_fragment_with_multiple_inputs(self):
        self.write("compile/multi.json", '{"file":"app.cpp"},\n{"file":"model.cpp"},\n')
        self.assertEqual([r["file"] for r in clang_records(self.root / "compile")],
                         ["app.cpp", "model.cpp"])

    def test_generated_translation_unit_and_language_flags(self):
        source = self.write("build/generated.c", "int app(void);")
        self.write("build/flags.rsp", "-x objective-c")
        self.assertTrue(self.compile(source, "@build/flags.rsp"))
        self.write(source, '#include "shim.h"\n')
        self.write("build/include/shim.h", '#include "scene.inc"\n')
        self.write("build/include/scene.inc", "#import <AppKit/AppKit.h>\n")
        self.assertTrue(self.compile(source, "-Ibuild/include"))

    def test_xcode_language_override_has_input_identity(self):
        project = self.write("example.xcodeproj/project.pbxproj",
                             "explicitFileType = sourcecode.cpp.objcpp; path = window.cpp;")
        _, edges = scan(self.root, [project], self.owners)
        self.assertIn((str(project), "sourcecode.cpp.objcpp window.cpp"), edges)


if __name__ == "__main__":
    unittest.main()
