"""Viewport regressions for the six Wave B silhouette-gated radial fixtures."""
import sys
import unittest
from pathlib import Path
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from scripts.wave_b.framing import framed_mask, plot_box


class RadialComparisonTests(unittest.TestCase):
    def test_declared_native_viewport_scales_with_canvas(self):
        self.assertEqual(plot_box(640, 480), (48, 28, 608, 444))
        self.assertEqual(plot_box(960, 480), (48, 28, 928, 444))
        self.assertEqual(plot_box(480, 720), (48, 28, 448, 684))
        self.assertEqual(plot_box(640, 480, historical=True), (48, 28, 608, 428))

    def test_outside_viewport_remains_excluded(self):
        image = np.ones((480, 640), dtype=bool)
        framed = framed_mask(image, plot_box(640, 480))
        self.assertEqual(int(framed.sum()), 560 * 416)
        self.assertFalse(framed[444:, :].any())
        self.assertFalse(framed[:, :48].any())

    def test_out_of_bounds_viewports_are_rejected(self):
        image = np.ones((480, 640), dtype=bool)
        for box in ((48, 28, 641, 444), (48, 28, 608, 481), (-1, 28, 608, 444)):
            with self.subTest(box=box), self.assertRaises(ValueError):
                framed_mask(image, box)

    def test_old_crop_misses_a_new_edge_error(self):
        # Synthetic control: added colored band is a mask opportunity check,
        # not native/upstream parity evidence. Keep the acceptance threshold.
        reference = np.zeros((480, 640), dtype=bool)
        reference[100:350, 180:480] = True
        damaged = reference.copy()
        damaged[428:444, 48:608] = True
        old = plot_box(640, 480, historical=True)
        np.testing.assert_array_equal(framed_mask(reference, old), framed_mask(damaged, old))
        a, b = (framed_mask(x, plot_box(640, 480)) for x in (reference, damaged))
        self.assertLessEqual((a & b).sum() / (a | b).sum(), .96)

if __name__ == '__main__':
    unittest.main()
