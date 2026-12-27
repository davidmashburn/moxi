"""Binned fills resolve common-edge ties in reverse paint order."""
import unittest
import xml.etree.ElementTree as ET

from moxi import PlotSpec, plot

MARKS = ("histogram", "heatmap", "hexbin")
HEAT_MARKS = MARKS[1:]
TOLERANCES = (0, 0.01, 8)


def figure(mark, data, bins_x=2, bins_y=1, layers=1):
    spec = PlotSpec("")
    for index in range(layers):
        if mark == "histogram":
            spec.add_histogram(str(index), "x", bins_x)
        else:
            getattr(spec, "add_" + mark)(str(index), "x", "y", bins_x, bins_y)
    return plot(data, spec, width=240, height=180)


def center(rect):
    return (rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2


class BinnedSharedEdges(unittest.TestCase):
    def assert_group(self, fig, point, expected, layer=None):
        for tolerance in TOLERANCES:
            hit = fig.hit_test(*point, tolerance=tolerance)
            self.assertIsNotNone(hit)
            self.assertEqual((hit["row_index"], hit["source_rows"]),
                             (expected[0], list(expected)))
            if layer is not None:
                self.assertEqual(hit["layer"], layer)
            self.assertEqual([fig.table()[row]["row_index"] for row in hit["source_rows"]],
                             list(expected))

    def test_vertical_common_edge_selects_later_bin_and_keeps_input_order(self):
        data = dict(x=[2, None, 0, 1, 2, 0], y=[1, None, 1, 1, 1, 1])
        for mark in MARKS:
            for layers in (1, 2):
                with self.subTest(mark=mark, layers=layers):
                    fig = figure(mark, data, layers=layers)
                    geometry = list(fig._render_geometries())[-1][1]
                    self.assertEqual(geometry.source_groups, ((2, 5), (0, 3, 4)))
                    left, right = geometry.rects
                    nodes = [node for node in ET.fromstring(fig.to_svg()).iter()
                             if node.get("data-mark") == mark][-2:]
                    self.assertLess(float(nodes[0].get("x")), float(nodes[1].get("x")))
                    self.assertEqual(left[2], right[0])
                    x = right[0]
                    y = (max(left[1], right[1]) + min(left[3], right[3])) / 2
                    self.assert_group(fig, (x, y), (0, 3, 4), fig.spec.layers[-1].id)
                    self.assert_group(fig, (x - 0.125, y), (2, 5))
                    self.assert_group(fig, (x + 0.125, y), (0, 3, 4))
                    hit = fig.hit_test(x, y, tolerance=0)
                    hit["source_rows"].clear()
                    self.assert_group(fig, (x, y), (0, 3, 4))

    def test_heat_horizontal_edge_and_four_bin_corner_select_later_bin(self):
        data = dict(x=[2, 0, 0, 2, 1, 1], y=[2, 0, 2, 0, 1, 1])
        for mark in HEAT_MARKS:
            with self.subTest(mark=mark):
                fig = figure(mark, data, bins_y=2)
                geometry = fig._screen_geometry(fig.spec.layers[0])
                low_left, low_right, high_left, high_right = geometry.rects
                self.assertEqual(geometry.source_groups, ((1,), (3,), (2,), (0, 4, 5)))
                edge_x, edge_y = low_left[2], low_left[1]
                self.assertEqual(edge_x, high_right[0])
                self.assertEqual(edge_y, high_left[3])
                self.assert_group(fig, (center(low_left)[0], edge_y), (2,))
                self.assert_group(fig, (edge_x, edge_y), (0, 4, 5))
                for dx, dy, expected in ((-0.125, 0.125, (1,)), (0.125, 0.125, (3,)),
                                         (-0.125, -0.125, (2,)), (0.125, -0.125, (0, 4, 5))):
                    self.assert_group(fig, (edge_x + dx, edge_y + dy), expected)

    def test_sparse_corner_chooses_last_occupied_rectangle(self):
        # The source-space higher-x/higher-y bin is empty at this corner.
        for mark in HEAT_MARKS:
            with self.subTest(mark=mark):
                fig = figure(mark, dict(x=[0, 2], y=[2, 0]), bins_y=2)
                low_right, high_left = fig._screen_geometry(fig.spec.layers[0]).rects
                self.assertEqual((low_right[0], low_right[1]), (high_left[2], high_left[3]))
                self.assert_group(fig, (low_right[0], low_right[1]), (0,))

    def test_empty_neighbors_and_outer_edges_keep_occupied_targets(self):
        for mark in MARKS:
            with self.subTest(mark=mark):
                fig = figure(mark, dict(x=[0, 3], y=[0, 3]), bins_x=3, bins_y=3)
                geometry = fig._screen_geometry(fig.spec.layers[0])
                occupied = [(rect, rows) for rect, rows in zip(geometry.rects, geometry.source_groups) if rows]
                for rect, rows in occupied:
                    x, y = center(rect)
                    for point in ((rect[0], y), (rect[2], y), (x, rect[1]), (x, rect[3]),
                                  (rect[0], rect[1]), (rect[2], rect[3])):
                        self.assert_group(fig, point, rows)
                    self.assert_group(fig, (x, y), rows)
                left = min(rect[0] for rect, _ in occupied)
                top = min(rect[1] for rect, _ in occupied)
                right = max(rect[2] for rect, _ in occupied)
                bottom = max(rect[3] for rect, _ in occupied)
                probes = ((left - 0.125, center(occupied[0][0])[1]),
                          (right + 0.125, center(occupied[-1][0])[1]),
                          (center(occupied[-1][0])[0], top - 0.125),
                          (center(occupied[0][0])[0], bottom + 0.125))
                for point in probes:
                    for tolerance in TOLERANCES:
                        self.assertIsNone(fig.hit_test(*point, tolerance=tolerance))

    def test_shared_edge_respects_layer_visibility(self):
        for mark in MARKS:
            for alpha in (0, 0.5, 1):
                with self.subTest(mark=mark, alpha=alpha):
                    spec = PlotSpec("")
                    for field in ("rear", "front"):
                        if mark == "histogram":
                            spec.add_histogram(field, field, 2)
                        else:
                            getattr(spec, "add_" + mark)(field, field, "y", 2, 1)
                    spec.layers[-1].opacity = alpha
                    fig = plot(dict(rear=[0, 1, 2], front=[2, 1, 0], y=[1, 1, 1]),
                               spec, width=240, height=180)
                    left, right = fig._screen_geometry(spec.layers[0]).rects
                    point = (right[0], (max(left[1], right[1]) + min(left[3], right[3])) / 2)
                    self.assert_group(fig, point, (0, 1) if alpha else (1, 2),
                                      spec.layers[-1 if alpha else 0].id)


if __name__ == "__main__":
    unittest.main()
