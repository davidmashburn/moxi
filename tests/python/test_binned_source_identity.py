"""Recipe bins retain contributing source identities through public picks."""

import xml.etree.ElementTree as ET
import unittest

from moxi import PlotSpec, plot


def _figure(mark, x, y=None):
    spec = PlotSpec("Binned source identities")
    if mark in ("heatmap", "hexbin"):
        getattr(spec, "add_" + mark)("bins", "x", "y", 4, 4)
    else:
        getattr(spec, "add_" + mark)("bins", "x", 4)
    return plot({"x": x, "y": x if y is None else y}, spec, width=200, height=150)


def _anchors(figure, mark, bin_indices):
    elements = [node for node in ET.fromstring(figure.to_svg()).iter()
                if node.get("data-mark") == mark]
    if mark == "density":
        points = [tuple(map(float, pair.split(",")))
                  for pair in elements[0].get("points").split()]
        return [points[index] for index in bin_indices]
    if mark == "histogram":
        elements = [elements[index] for index in bin_indices]
    if len(elements) != len(bin_indices):
        raise AssertionError("unexpected number of rendered bins")
    return [(float(node.get("x")) + float(node.get("width")) / 2,
             float(node.get("y")) + float(node.get("height")) / 2)
            for node in elements]


class BinnedSourceIdentityTests(unittest.TestCase):
    def test_bin_hits_select_first_contributor_in_source_order(self):
        fixtures = [
            ([None, 9, 1], ((2,), (1,))),
            ([9, 1, 1, 9], ((1, 2), (0, 3))),
            ([None, 9, 1, 9, float("nan"), 1, float("inf"), "bad", 9],
             ((2, 5), (1, 3, 8))),
        ]
        for mark in ("histogram", "density", "heatmap", "hexbin"):
            for values, groups in fixtures:
                with self.subTest(mark=mark, values=values):
                    figure = _figure(mark, values)
                    for anchor, contributors in zip(_anchors(figure, mark, (0, 3)), groups):
                        hit = figure.hit_test(*anchor, tolerance=0.001)
                        self.assertIsNotNone(hit)
                        self.assertEqual(hit["row_index"], contributors[0])
                        self.assertEqual(hit["source_rows"], list(contributors))
                    self.assertEqual([row["row_index"] for row in figure.table()],
                                     list(range(len(values))))
                    self.assertEqual(figure.accessibility()[1]["row_count"], len(values))

    def test_heat_bins_require_both_coordinates_and_keep_original_rows(self):
        for mark in ("heatmap", "hexbin"):
            with self.subTest(mark=mark):
                figure = _figure(mark,
                                 [None, 9, 1, 9, float("nan"), 1, 2, 8],
                                 [None, 9, 1, None, 9, 1, float("inf"), 8])
                for anchor, contributors in zip(_anchors(figure, mark, (0, 3)), ((2, 5), (1, 7))):
                    hit = figure.hit_test(*anchor, tolerance=0.001)
                    self.assertEqual(hit["row_index"], contributors[0])
                    self.assertEqual(hit["source_rows"], list(contributors))

    def test_unpopulated_bins_do_not_select_synthetic_source_rows(self):
        for mark in ("histogram", "density"):
            with self.subTest(mark=mark):
                figure = _figure(mark, [None, 9, 1])
                if mark == "density":
                    anchor = _anchors(figure, mark, (1,))[0]
                else:
                    nodes = [node for node in ET.fromstring(figure.to_svg()).iter()
                             if node.get("data-mark") == mark]
                    empty_bin = nodes[1]
                    anchor = (float(empty_bin.get("x")) + float(empty_bin.get("width")) / 2,
                              float(empty_bin.get("y")))
                self.assertIsNone(figure.hit_test(*anchor, tolerance=0))
