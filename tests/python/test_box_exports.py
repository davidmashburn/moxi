"""Box plot reference strokes are independent of the body fill."""

import unittest

from moxi import PlotSpec, plot


class BoxExportTests(unittest.TestCase):
    def test_pdf_keeps_dark_whisker_and_median_around_scoped_fill(self):
        spec = PlotSpec("")
        for opacity in (0., .5, 1.):
            spec.add_box("", "value", "")
            spec.layers[-1].color = (1., 0., 0., .8)
            spec.layers[-1].opacity = opacity
        figure = plot({"value": [1, 2, 3, 4, 5]}, spec, width=320, height=240)
        pdf = figure.to_pdf().decode("latin1")
        lines = [line for line in pdf.splitlines() if " RG 1 w " in line or " gs " in line]
        whisker, _, median = lines[-3:]
        self.assertIn("178 38.7273 m 178 213.273 l S", whisker)
        self.assertIn("95.3333 126 m 260.667 126 l S", median)
        boxes = lines[-9:]
        for i, alpha in enumerate(("0", "0.4", "0.8")):
            stroke, fill, center = boxes[3*i:3*i+3]
            self.assertEqual(stroke, whisker)
            self.assertEqual(center, median)
            for line in (stroke, center):
                rgb = tuple(round(float(v) * 255) for v in line.split()[:3])
                self.assertEqual(rgb, (36, 50, 74))
            state = fill.split()[1]
            self.assertIn(f"{state} << /ca {alpha} >>", pdf)
            self.assertTrue(fill.startswith(f"q {state} gs 1 0 0 rg "))
            self.assertTrue(fill.endswith(" re f Q"))

    def test_pdf_box_uses_decimal_color_components(self):
        spec = PlotSpec("")
        spec.add_box("", "value", "", color=(1e-5, .3, .8, .5))
        figure = plot({"value": [1, 2, 3, 4, 5]}, spec)
        self.assertIn(b" gs 0.00001 0.3 0.8 rg ", figure.to_pdf())

    def test_pdf_box_keeps_a_tiny_interquartile_range(self):
        spec = PlotSpec("")
        spec.add_box("", "value")
        figure = plot({"value": [0, 1, 2, 3, 1e10]}, spec)
        body = next(line for line in figure.to_pdf().splitlines() if b" gs " in line)
        extent = body.split()[-4]
        self.assertNotIn(b"e", extent)
        self.assertGreater(float(extent), 0)
        self.assertLess(float(extent), 1e-6)
