"""Call-data boundary checks independent of Mojo's domain conversion."""
from pathlib import Path
import tempfile
import unittest
from check_support import INITIAL, FIXTURES
from recipe_loader import Action, Shortcut, inspect, parse


class RecipeChecks(unittest.TestCase):
    def test_named_domain_members_and_wire_values(self):
        command = parse(INITIAL)[0]
        self.assertIs(command.action, Action.APPLY)
        self.assertEqual(command.action.value, "apply")
        self.assertIs(command.shortcut, Shortcut.SAVE)
        self.assertEqual(command.shortcut.value, "cmd+s")

    def test_data_edits(self):
        renamed = parse(FIXTURES["rename-reorder"])
        self.assertEqual([c.key for c in renamed], ["secondary", "primary", "increment"])
        self.assertEqual(renamed[1].text, "Save current value")
        self.assertIs(parse(FIXTURES["replacement"])[1].action, Action.REVERT)
        self.assertIs(parse(FIXTURES["shortcut-edit"])[1].shortcut, Shortcut.REVERT)

    def test_rejects_unsupported_and_ambiguous_recipes(self):
        sources = [FIXTURES["invalid"], FIXTURES["invalid-shortcut"],
            INITIAL.replace('key="secondary"', 'key="primary"'),
            INITIAL.replace('action="apply"', 'action="launch"'),
            INITIAL.replace('shortcut="cmd+s"', 'shortcut="cmd+q"'),
            INITIAL.replace('key="primary"', 'key=""'),
            INITIAL.replace('"Apply draft"', 'str(12)'),
            INITIAL.replace('key="primary"', '**{"key": "primary"}'),
            INITIAL.replace('key="primary"', 'key="primary", key="again"'),
            INITIAL.replace('key="primary"', 'key="primary", hint="unknown"'),
            'toolbar()', 'toolbar(label("Unsupported"))',
            'open("/tmp/should-not-run", "w")', 'toolbar(*[])', '#' * 16_385]
        for source in sources:
            with self.subTest(source=source[:60]):
                with self.assertRaises((ValueError, SyntaxError)):
                    parse(source)

    def test_snapshots_and_recovery(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "toolbar.calls"
            self.assertTrue(inspect(str(path))["error"])
            path.write_text(INITIAL)
            initial = inspect(str(path))
            self.assertEqual(initial["error"], "")
            path.write_text(FIXTURES["invalid"])
            invalid = inspect(str(path))
            self.assertTrue(invalid["error"])
            self.assertEqual(invalid["commands"], [])
            self.assertNotEqual(invalid["fingerprint"], initial["fingerprint"])
            path.write_text(INITIAL)
            self.assertEqual(inspect(str(path)), initial)
            path.write_bytes(b"\xff")
            self.assertTrue(inspect(str(path))["error"])


if __name__ == "__main__":
    unittest.main()
