"""The visible minimum extent of interval rectangles must be pickable."""
import unittest
import xml.etree.ElementTree as ET
from moxi import PlotSpec, plot
from moxi.specialized import layout


class IntervalHitExtents(unittest.TestCase):
    marks = ("gantt", "span_chart")
    sizes = ((640, 480), (180, 150))
    orders = ((0, 1, 2, 3, 4), (3, 1, 4, 2, 0))
    offsets = (0., 737425., 1700000000., -1700000000.)

    def figure(self, mark, size, order, offset, equal=False):
        # First/last zero durations, a subpixel positive interval, reversed
        # endpoints and overlapping time ranges; repeated categories are rows.
        data = {"category": ["A", "B", "A", "Z", "T"],
                "start": [4., 1., 3.5, 0., 0.],
                "end": [4., 1.001, 2.5, 0., 2.]}
        data = {k: [values[i] if k == "category" else
                    offset if equal else values[i] + offset
                    for i in order] for k, values in data.items()}
        spec = PlotSpec("")
        layer = spec.add_catalog_mark(mark, x_field="category", y_field="start", y2_field="end")
        spec.specialize(layer)
        return plot(data, spec, width=size[0], height=size[1]), data

    def rectangles(self, figure, mark):
        return [tuple(float(node.get(key)) for key in ("x", "y", "width", "height"))
                for node in ET.fromstring(figure.to_svg()).iter()
                if node.get("data-mark") == mark and node.tag.endswith("rect")]

    def assert_rows_and_hits(self, figure, data, mark):
        rows = figure.table()
        self.assertEqual(len(rows), 5)
        self.assertEqual([r["row_index"] for r in rows], list(range(5)))
        for key, source in (("category", "category"), ("start", "start"), ("end", "end")):
            self.assertEqual([r[key] for r in rows], data[source])
        self.assertEqual(len([r for r in figure.accessibility() if r["role"] == "row"]), 5)
        rects = self.rectangles(figure, mark)
        self.assertEqual(len(rects), 5)
        for row, (x, y, w, h) in enumerate(rects):
            with self.subTest(row=row, zero=data["start"][row] == data["end"][row]):
                hit = figure.hit_test(x + w/2, y + h/2, 0)
                self.assertIsNotNone(hit)
                self.assertEqual((hit["row_index"], hit["part"]), (row, "span"))

    def test_invisible_intervals_do_not_capture_hits(self):
        for mark in self.marks:
            for alpha, opacity in ((0., 1.), (1., 0.), (5e-324, .25), (.1, .5)):
                with self.subTest(mark=mark, alpha=alpha, opacity=opacity):
                    figure, _ = self.figure(mark, self.sizes[0], self.orders[0], 0.)
                    layer = figure.spec.layers[0]
                    layer.color = (.3, .5, .7, alpha)
                    layer.opacity = opacity
                    rects = self.rectangles(figure, mark)
                    self.assertEqual(len(rects), 5)
                    for row, (x, y, w, h) in enumerate(rects):
                        hit = figure.hit_test(x + w/2, y + h/2, 0)
                        if alpha * opacity > 0:
                            self.assertIsNotNone(hit)
                            self.assertEqual(hit["row_index"], row)
                        else:
                            self.assertIsNone(hit)

    def test_catalog_intervals_use_each_rows_opacity(self):
        for mark in self.marks:
            for alpha in ([0., 1.], [1., 0.]):
                spec = PlotSpec("")
                spec.add_catalog_mark(mark, x_field="x", y_field="start",
                                      y2_field="end", opacity_field="alpha")
                figure = plot({"x": [1., 2.], "start": [1., 2.],
                               "end": [2., 3.], "alpha": alpha}, spec)
                rects = self.rectangles(figure, mark)
                self.assertEqual(len(rects), 2)
                for row, (x, y, w, h) in enumerate(rects):
                    with self.subTest(mark=mark, alpha=alpha, row=row):
                        hit = figure.hit_test(x + w/2, y + h/2, 0)
                        if alpha[row]:
                            self.assertIsNotNone(hit)
                            self.assertEqual(hit["row_index"], row)
                        else:
                            self.assertIsNone(hit)

    def test_painted_interval_extents_keep_source_hits(self):
        for mark in self.marks:
            for size in self.sizes:
                for order in self.orders:
                    for offset in self.offsets:
                        with self.subTest(mark=mark, size=size, order=order, offset=offset):
                            figure, data = self.figure(mark, size, order, offset)
                            self.assert_rows_and_hits(figure, data, mark)
                            domain = layout(figure.spec.layers[0], figure.data)
                            low = min(0., *data["start"], *data["end"])
                            high = max(0., *data["start"], *data["end"])
                            self.assertEqual(domain.x_domain if mark == "gantt" else domain.y_domain,
                                             (low, high if low != high else low + 1.))

    def test_equal_large_positive_negative_and_zero_endpoints(self):
        for mark in self.marks:
            for size in self.sizes:
                for order in self.orders:
                    for offset in (-1e30, 0., 1e30):
                        with self.subTest(mark=mark, size=size, order=order, offset=offset):
                            figure, data = self.figure(mark, size, order, offset, equal=True)
                            domain = layout(figure.spec.layers[0], figure.data)
                            numeric = domain.x_domain if mark == "gantt" else domain.y_domain
                            self.assertLess(numeric[0], numeric[1])
                            self.assert_rows_and_hits(figure, data, mark)


if __name__ == "__main__":
    unittest.main()
