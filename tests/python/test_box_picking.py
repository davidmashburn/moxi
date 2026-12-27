"""Standard box summaries retain input identity through painted hit targets."""

import math
import unittest
import xml.etree.ElementTree as ET

from moxi import PlotSpec, plot


def _figure(values, groups=None, *, width=320):
    spec = PlotSpec("")
    spec.add_box("", "value", "group" if groups is not None else "")
    data = {"value": values}
    if groups is not None:
        data["group"] = groups
    return plot(data, spec, width=width, height=240)


def _boxes(figure, layer=0):
    return figure._screen_geometry(figure.spec.layers[layer]).boxes


def _interior(box):
    x0, x1, q1, q3, *_ = box
    return x0 + (x1 - x0) / 4, (3 * q1 + q3) / 4


class BoxPickingTests(unittest.TestCase):
    def assert_group(self, figure, point, rows, layer=0, tolerance=0):
        hit = figure.hit_test(*point, tolerance=tolerance)
        self.assertIsNotNone(hit, point)
        self.assertEqual(hit["layer"], figure.spec.layers[layer].id)
        self.assertEqual(hit["mark"], "box")
        self.assertEqual(hit["part"], "mark")
        self.assertEqual(hit["row_index"], rows[0])
        self.assertEqual(hit["source_rows"], list(rows))
        self.assertTrue(math.isfinite(hit["x"]) and math.isfinite(hit["y"]))

    def test_group_summaries_keep_finite_input_rows_before_value_sorting(self):
        fixtures = [
            ([7, 1, 2, 100, 3], None, ((0, 1, 2, 3, 4),)),
            ([None, 9, 2, 9, "bad", 1, float("nan"), 1, float("inf"), 100],
             ["empty", "B", "A", "B", "A", "A", "B", "B", "C", "A"],
             ((1, 3, 7), (2, 5, 9))),
            ([5, 5, 5, 5], ["B", "A", "B", "A"], ((0, 2), (1, 3))),
            ([0, 1, 2, 3, 4, 100], ["A"] * 6, ((0, 1, 2, 3, 4, 5),)),
        ]
        for values, groups, expected in fixtures:
            with self.subTest(values=values, groups=groups):
                figure = _figure(values, groups)
                boxes = _boxes(figure)
                self.assertEqual(len(boxes), len(expected))
                rendered = ET.fromstring(figure.to_svg()).findall('.//{*}rect[@data-mark="box"]')
                self.assertEqual(len(rendered), len(expected))
                for box, rows in zip(boxes, expected):
                    x0, x1, q1, q3, low, high, median = box
                    # Repeated values may collapse the fill; the median stays painted.
                    if q1 != q3:
                        self.assert_group(figure, _interior(box), rows)
                    self.assert_group(figure, ((x0 + x1) / 2, low), rows)
                    self.assert_group(figure, ((x0 + x1) / 2, high), rows)
                    self.assert_group(figure, (x0, median), rows)
                self.assertEqual([row["row_index"] for row in figure.table()], list(range(len(values))))
                self.assertEqual(figure.accessibility()[1]["row_count"], len(values))

    def test_empty_and_nonfinite_groups_have_no_targets(self):
        figure = _figure([None, "bad", float("nan"), float("inf")], ["A", "B", "A", "B"])
        self.assertEqual(_boxes(figure), [])
        self.assertIsNone(figure.hit_test(100, 100, tolerance=1000))
        self.assertEqual(len(figure.table()), 4)

    def test_body_bounds_whitespace_and_whisker_tolerance(self):
        figure = _figure([0, 1, 2, 3, 4, 9])
        box = _boxes(figure)[0]
        x0, x1, q1, q3, low, high, median = box
        y = (3 * q1 + q3) / 4
        for x in (x0, x1):
            self.assert_group(figure, (x, y), range(6))
        self.assertIsNone(figure.hit_test(x0 - 1, y, tolerance=0))
        self.assertIsNone(figure.hit_test(x1 + 1, y, tolerance=0))
        point = ((x0 + x1) / 2 + 3, (high + q3) / 2)
        self.assert_group(figure, point, range(6), tolerance=3)
        self.assertIsNone(figure.hit_test(*point, tolerance=2))
        # Whitespace beside a whisker is not a filled box body.
        self.assertIsNone(figure.hit_test(x0, (high + q3) / 2, tolerance=0))

    def test_subpixel_box_body_uses_its_painted_width(self):
        figure = _figure([0, 1, 2, 3, 4], width=73)
        box = _boxes(figure)[0]
        x0, x1, q1, q3, *_ = box
        self.assertLess(x1 - x0, 1)
        y = (3 * q1 + q3) / 4
        self.assert_group(figure, (x0 + .9, y), range(5))
        self.assertIsNone(figure.hit_test(x0 + 1.01, y, tolerance=0))

    def test_last_visible_filled_body_wins_across_layers(self):
        for box_last in (False, True):
            with self.subTest(box_last=box_last):
                spec = PlotSpec("")
                methods = (lambda: spec.add_histogram("", "value", bins=1),
                           lambda: spec.add_box("", "value"))
                if not box_last:
                    methods = methods[::-1]
                for add in methods:
                    add()
                figure = plot({"value": [0, 1, 2, 3, 4]}, spec, width=320, height=240)
                box_index = next(i for i, layer in enumerate(spec.layers) if layer.mark == "box")
                box = _boxes(figure, box_index)[0]
                point = _interior(box)
                histogram = next(layer for layer in spec.layers if layer.mark == "histogram")
                left, top, right, bottom, _ = figure._screen_geometry(histogram).rects[0]
                self.assertTrue(left < point[0] < right and top < point[1] < bottom)
                hit = figure.hit_test(*point, tolerance=0)
                self.assertEqual(hit["layer"], spec.layers[-1].id)
                self.assertEqual(hit["source_rows"], list(range(5)))
                # A filled histogram body also takes priority over a box whisker.
                x0, x1, q1, q3, low, high, median = box
                point = ((x0 + x1) / 2, (high + q3) / 2)
                self.assertTrue(left < point[0] < right and top < point[1] < bottom)
                self.assertEqual(figure.hit_test(*point, tolerance=0)["layer"], histogram.id)

    def test_filled_box_has_existing_priority_over_point_anchors(self):
        spec = PlotSpec("")
        layer = spec.add_box("", "value")
        spec.add_scatter("", "x", "y")
        figure = plot(dict(value=[0, 1, 2, 3, 4], x=[0] * 5, y=[0] * 5), spec)
        point = figure._points(spec.layers[-1])[0]
        self.assertEqual(figure.hit_test(*point, tolerance=0)["layer"], layer)

    def test_transparent_fills_do_not_intercept_body_interior(self):
        # SVG/RGBA paint the dark whisker/median independently of the fill.
        # This picking change preserves that existing renderer behavior.
        for alpha, opacity in ((0., 1.), (1., 0.), (5e-324, .25)):
            with self.subTest(alpha=alpha, opacity=opacity):
                figure = _figure([0, 1, 2, 3, 4])
                figure.spec.layers[0].color = (1., 0., 0., alpha)
                figure.spec.layers[0].opacity = opacity
                box = _boxes(figure)[0]
                point = _interior(box)
                self.assertIsNone(figure.hit_test(*point, tolerance=0))
                offset = (int(point[1]) * figure.width + int(point[0])) * 4
                self.assertEqual(figure.to_rgba()[offset:offset + 4], bytes([255] * 4))
                x0, x1, q1, q3, low, high, median = box
                self.assert_group(figure, ((x0 + x1) / 2, high), range(5))

    def test_transparent_front_body_leaves_underlying_box_selectable(self):
        spec = PlotSpec("")
        rear = spec.add_box("", "value")
        spec.add_box("", "value", color=(1., 0., 0., 0.))
        figure = plot({"value": [0, 1, 2, 3, 4]}, spec)
        point = _interior(_boxes(figure)[0])
        self.assertEqual(figure.hit_test(*point, tolerance=0)["layer"], rear)
        spec.layers[0].opacity = 0.
        self.assertIsNone(figure.hit_test(*point, tolerance=0))


if __name__ == "__main__":
    unittest.main()
