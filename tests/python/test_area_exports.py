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

    def test_signed_fills_and_original_rows_under_axis_reversal(self):
        for reverse_x in (False, True):
            for reverse_y in (False, True):
                exports = []
                for mark in ("area", "band"):
                    with self.subTest(mark=mark, reverse_x=reverse_x, reverse_y=reverse_y):
                        spec = PlotSpec("")
                        spec.add_layer(mark, "", "x", "y", (1, 0, 0, 1))
                        spec.set_scale("x", reverse=reverse_x)
                        spec.set_scale("y", reverse=reverse_y)
                        figure = plot({"x": [0, 1, 2], "y": [-2, 2, -2]}, spec, width=240, height=160)
                        first, last = ("214.364", "61.6364") if reverse_x else ("61.6364", "214.364")
                        svg = figure.to_svg()
                        self.assertIn(f'data-mark="{mark}"'.encode(), svg)
                        self.assertIn(f"L {last} 74 L {first} 74 Z".encode(), svg)
                        self.assertIn(f"{last} 86 l {first} 86 l h f Q".encode(), figure.to_pdf())
                        rgba = figure.to_rgba()
                        self.assertEqual(_pixel(rgba, 72, 57 if reverse_y else 90), (255, 0, 0, 255))
                        self.assertEqual(_pixel(rgba, 138, 102 if reverse_y else 45), (255, 0, 0, 255))
                        self.assertEqual(_pixel(rgba, 138, 50 if reverse_y else 97), (255, 255, 255, 255))
                        for row, x in enumerate((float(first), 138, float(last))):
                            high = (row == 1) != reverse_y
                            hit = figure.hit_test(x, 23.0909 if high else 124.909, tolerance=0.01)
                            self.assertEqual(hit["row_index"], row)
                        exports.append(figure.to_png())
                self.assertEqual(exports[0], exports[1])

    def test_outside_zero_closes_at_nearest_edge(self):
        for mark in ("area", "band"):
            for reverse_y in (False, True):
                for sign in (1, -1):
                    with self.subTest(mark=mark, reverse_y=reverse_y, sign=sign):
                        spec = PlotSpec("")
                        spec.add_layer(mark, "", "x", "y", (1, 0, 0, 1))
                        spec.set_scale("y", reverse=reverse_y)
                        data = {"x": [0, 1, 2], "y": [sign, 3 * sign, sign]}
                        figure = plot(data, spec, width=240, height=160)
                        edge = 130 if (sign > 0) != reverse_y else 18
                        self.assertIn(f"L 214.364 {edge} L 61.6364 {edge} Z".encode(), figure.to_svg())

    def test_pdf_closes_to_baseline_and_isolates_fill_opacity(self):
        figure = _area([0, 1, 2], [0, 10, 0])
        pdf = figure.to_pdf()
        self.assertIn(b"/ca 0.4 ", pdf)
        # Zero is inside the padded domain, slightly above the plot edge.
        self.assertRegex(pdf, rb"q /\w+ gs 1 0 0 rg [\d.]+ [\d.]+ m 138 [\d.]+ l "
                              rb"[\d.]+ [\d.]+ l 214\.364 35\.0909 l 61\.6364 35\.0909 l h f Q")
        self.assertIn(b'fill="rgba(255,0,0,0.4)" stroke="none" data-mark="area"', figure.to_svg())
