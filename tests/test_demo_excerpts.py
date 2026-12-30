import unittest

from scripts.check_demo_excerpts import matches_excerpt


class ExcerptCheck(unittest.TestCase):
    source = "struct Demo:\n    def reset(mut self):\n        # clear\n        self.count = 0\n"

    def test_common_dedent_and_explicit_gap(self):
        self.assertTrue(matches_excerpt(self.source, "def reset(mut self):\n# …\n    self.count = 0"))
        self.assertTrue(matches_excerpt(self.source, self.source.rstrip()))

    def test_rejects_drift(self):
        for excerpt in (
            "self.count = 1", "self.count", "count = 0", "",
            "def reset(mut self):\n    self.count = 0",
            "self.count = 0\n# …\nstruct Demo:",
            "def reset(mut self):\n# …\nself.count = 0",
            "self.count = 0\n# …\nself.count = 0",
        ):
            with self.subTest(excerpt=excerpt):
                self.assertFalse(matches_excerpt(self.source, excerpt))
