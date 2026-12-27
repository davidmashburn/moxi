"""Area charts use the same closed, nonzero-filled path in every export."""
import unittest

from moxi import PlotSpec, plot


def _area(x, y, opacity=0.5):
    spec = PlotSpec("")
    spec.add_area(color=(1.0, 0.0, 0.0, 0.8))
    spec.layers[-1].opacity = opacity
    return plot({"x": x, "y": y}, spec, width=240, height=160)


def _pixel(rgba, x, y):
    start = (y * 240 + x) * 4
    return tuple(rgba[start:start + 4])


class AreaExportTests(unittest.TestCase):
    def test_closed_fill_in_both_directions_and_repeated_loop(self):
        for x in ([0, 1, 2], [2, 1, 0], [0, 1, 2] * 2):
            with self.subTest(x=x):
                figure = _area(x, [0, 10, 0] * (len(x) // 3))
                rgba = figure.to_rgba()
                for px in (105, 138, 165):
                    self.assertEqual(_pixel(rgba, px, 90), (255, 153, 153, 255))
                self.assertEqual(_pixel(rgba, 105, 35), (255, 255, 255, 255))

    def test_opposite_windings_cancel(self):
        figure = _area([0, 1, 2, 1, 0], [0, 10, 0, 10, 0])
        self.assertEqual(figure.to_png(), _area([0, 1, 2], [0, 10, 0], 0).to_png())

    def test_single_point_has_no_fill(self):
        self.assertEqual(_area([1], [7]).to_png(), _area([1], [7], 0).to_png())

    def test_pdf_closes_to_baseline_and_isolates_fill_opacity(self):
        figure = _area([0, 1, 2], [0, 10, 0])
        pdf = figure.to_pdf()
        self.assertIn(b"/ca 0.4 ", pdf)
        self.assertRegex(pdf, rb"q /\w+ gs 1 0 0 rg [\d.]+ [\d.]+ m 138 [\d.]+ l "
                              rb"[\d.]+ [\d.]+ l 214\.364 30 l 61\.6364 30 l h f Q")
        self.assertIn(b'fill="rgba(255,0,0,0.4)" stroke="none" data-mark="area"', figure.to_svg())
