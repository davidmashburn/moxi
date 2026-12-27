"""Binned hit ownership follows the last painted visible rectangle."""

import itertools
import math
import unittest
import xml.etree.ElementTree as ET
from moxi import PlotSpec, plot

MARKS = ("histogram", "heatmap", "hexbin")
STYLES = ((1.0, 1.0), (0.5, 0.5), (0.0, 1.0), (1.0, 0.0), (math.ulp(0.0), 0.25))


def add(spec, mark, label, field, color):
    if mark == "histogram":
        return spec.add_histogram(label, field, 4, color=color)
    return getattr(spec, "add_" + mark)(label, field, field, 4, 4, color=color)


def center(rect):
    left, top, right, bottom, *_ = rect
    return (left + right) / 2, (top + bottom) / 2


def pixel(figure, point):
    x, y = map(int, point)
    offset = (y * figure.width + x) * 4
    return figure.to_rgba()[offset : offset + 4]


class BinnedLayerOwnership(unittest.TestCase):
    def test_overlapping_bins_choose_last_visible_layer_and_its_source_rows(self):
        data = dict(a=[None, 0, 0, 10], b=[0, None, 0, 10])
        for rear_mark, front_mark in itertools.product(MARKS, repeat=2):
            for alpha, opacity in STYLES:
                with self.subTest(rear=rear_mark, front=front_mark, alpha=alpha, opacity=opacity):
                    spec = PlotSpec("")
                    rear = add(spec, rear_mark, "rear", "a", (0, 0, 1, 1))
                    front = add(spec, front_mark, "front", "b", (1, 0, 0, alpha))
                    spec.layers[-1].opacity = opacity
                    figure = plot(data, spec, width=240, height=180)
                    geometries = [geometry for _, geometry in figure._render_geometries()]
                    back, fore = (g.rects[0] for g in geometries)
                    intersection = (
                        max(back[0], fore[0]),
                        max(back[1], fore[1]),
                        min(back[2], fore[2]),
                        min(back[3], fore[3]),
                    )
                    self.assertLess(intersection[0], intersection[2])
                    self.assertLess(intersection[1], intersection[3])
                    point = center(intersection)
                    visible = alpha * opacity > 0
                    # Ordinary small geometry: verify actual pixel compositing and SVG order.
                    red = round(255 * alpha * opacity)
                    self.assertEqual(pixel(figure, point), bytes((red, 0, 255 - red, 255)))
                    nodes = [
                        node
                        for node in ET.fromstring(figure.to_svg()).iter()
                        if node.get("data-mark")
                    ]
                    self.assertTrue(nodes[0].get("fill").startswith("rgba(0,0,255,"))
                    self.assertTrue(nodes[-1].get("fill").startswith("rgba(255,0,0,"))
                    for tolerance in (0, 0.01, 8):
                        hit = figure.hit_test(*point, tolerance=tolerance)
                        self.assertEqual(
                            (hit["layer"], hit["row_index"], hit["source_rows"]),
                            (front, 0, [0, 2]) if visible else (rear, 1, [1, 2]),
                        )

    def test_tolerance_does_not_expand_binned_fill_extents(self):
        for mark in MARKS:
            with self.subTest(mark=mark):
                spec = PlotSpec("")
                add(spec, mark, "rear", "x", (0, 0, 1, 1))
                add(spec, mark, "front", "x", (1, 0, 0, 1))
                figure = plot(dict(x=[0, 0, 10]), spec, width=240, height=180)
                rect = figure._screen_geometry(spec.layers[0]).rects[0]
                point = (rect[0] - 0.125, (rect[1] + rect[3]) / 2)
                for tolerance in (0, 8):
                    self.assertIsNone(figure.hit_test(*point, tolerance=tolerance))

    def test_sole_transparent_histogram_has_no_target(self):
        for alpha, opacity in STYLES:
            if alpha * opacity > 0:
                continue
            with self.subTest(alpha=alpha, opacity=opacity):
                spec = PlotSpec("")
                add(spec, "histogram", "hidden", "x", (1, 0, 0, alpha))
                spec.layers[-1].opacity = opacity
                figure = plot(dict(x=[0, 0, 10]), spec, width=240, height=180)
                point = center(figure._screen_geometry(spec.layers[0]).rects[0])
                self.assertEqual(pixel(figure, point), bytes((255, 255, 255, 255)))
                for tolerance in (0, 8):
                    self.assertIsNone(figure.hit_test(*point, tolerance=tolerance))

    def test_front_empty_bucket_has_no_selection_target(self):
        spec = PlotSpec("")
        rear = spec.add_histogram("rear", "a", 4)
        spec.add_histogram("front", "b", 4)
        figure = plot(dict(a=[0, 2, 4], b=[0, 4, 4]), spec, width=240, height=180)
        rect = figure._screen_geometry(spec.layers[0]).rects[2]
        for point in (center(rect), ((rect[0] + rect[2]) / 2, rect[3])):
            for tolerance in (0, 8):
                hit = figure.hit_test(*point, tolerance=tolerance)
                self.assertEqual(
                    (hit["layer"], hit["row_index"], hit["source_rows"]), (rear, 1, [1])
                )

    def test_mixed_binned_and_bar_layers_preserve_painted_fill_order(self):
        for mark in MARKS:
            for bin_front in (False, True):
                with self.subTest(mark=mark, bin_front=bin_front):
                    spec = PlotSpec("")
                    if bin_front:
                        bar = spec.add_catalog_mark(
                            "stacked_bar", x_field="category", y_field="bar"
                        )
                        bins = add(spec, mark, "bins", "a", (1, 0, 0, 1))
                    else:
                        bins = add(spec, mark, "bins", "a", (1, 0, 0, 1))
                        bar = spec.add_catalog_mark(
                            "stacked_bar", x_field="category", y_field="bar"
                        )
                    figure = plot(
                        dict(a=[0, 0, 10, 10], category=["A", "A", "B", "B"], bar=[1, 1, 1, 1]),
                        spec,
                        width=240,
                        height=180,
                    )
                    back, fore = (g.rects[0] for _, g in figure._render_geometries())
                    point = center(
                        (
                            max(back[0], fore[0]),
                            max(back[1], fore[1]),
                            min(back[2], fore[2]),
                            min(back[3], fore[3]),
                        )
                    )
                    hit = figure.hit_test(*point, tolerance=0)
                    self.assertEqual(hit["layer"], bins if bin_front else bar)
                    self.assertEqual(hit["row_index"], 0)


if __name__ == "__main__":
    unittest.main()
