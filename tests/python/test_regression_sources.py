"""Synthetic fitted samples must not masquerade as input table rows."""

import math
import unittest
from moxi import PlotSpec, plot


class RegressionSources(unittest.TestCase):
    def assert_sources(self, figure, layer, rows, samples):
        geometry = figure._screen_geometry(layer)
        self.assertEqual(len(geometry.points), samples)
        hits = [figure.hit_test(*point, tolerance=0) for point in geometry.points]
        self.assertEqual([hit["row_index"] for hit in hits], [rows[0]] * samples)
        self.assertEqual([hit.get("source_rows") for hit in hits], [rows] * samples)
        self.assertEqual([hit.get("sample_index") for hit in hits], list(range(samples)))
        source = {row["row_index"]: row for row in figure.table() if row["layer"] == layer.id}
        self.assertTrue(all(source[hit["row_index"]]["identity"] == rows[0] for hit in hits))
        self.assertTrue(
            all(source[index]["identity"] == index for hit in hits for index in hit["source_rows"])
        )

    def test_more_samples_than_source_rows(self):
        for samples in (2, 5, 11):
            with self.subTest(samples=samples):
                spec = PlotSpec("")
                spec.add_regression("fit", "x", "y", samples)
                figure = plot(
                    dict(x=[0, 1], y=[0, 1], identity=[0, 1]), spec, width=240, height=180
                )
                self.assert_sources(figure, spec.layers[0], [0, 1], samples)

    def test_dropped_pairs_retain_original_input_positions(self):
        data = dict(
            x=[None, 0, 1, 2, 3, 4, 5, 6, "bad", 7],
            y=[0, 1, None, 5, math.nan, 9, math.inf, 13, 15, "15"],
            identity=list(range(10)),
        )
        for round_trip in (False, True):
            with self.subTest(round_trip=round_trip):
                spec = PlotSpec("")
                spec.add_regression("fit", "x", "y", 7)
                if round_trip:
                    spec = PlotSpec.from_json(spec.to_json())
                figure = plot(data, spec, width=240, height=180)
                self.assert_sources(figure, spec.layers[0], [1, 3, 5, 7, 9], 7)
                self.assertEqual([row["row_index"] for row in figure.table()], list(range(10)))

    def test_layered_fits_keep_their_own_contributors_and_visibility(self):
        data = dict(
            x=[None, 0, 1, 2],
            y=[None, 0, 1, 2],
            u=[0, None, 1, 2],
            v=[0, None, 1, 2],
            identity=list(range(4)),
        )
        for alpha in (0.0, 0.25, 1.0):
            with self.subTest(alpha=alpha):
                spec = PlotSpec("")
                spec.add_regression("rear", "x", "y", 5)
                spec.add_regression("front", "u", "v", 5, color=(1, 0, 0, alpha))
                figure = plot(data, spec, width=240, height=180)
                winner = spec.layers[1] if alpha else spec.layers[0]
                self.assert_sources(figure, winner, [0, 2, 3] if alpha else [1, 2, 3], 5)

    def test_all_invalid_pairs_have_no_target(self):
        spec = PlotSpec("")
        spec.add_regression("fit", "x", "y", 5)
        figure = plot(dict(x=[None, math.inf], y=[0, 1]), spec)
        self.assertEqual(figure._points(spec.layers[0]), [])
        self.assertIsNone(figure.hit_test(100, 100))


if __name__ == "__main__":
    unittest.main()
