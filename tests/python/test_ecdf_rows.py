"""ECDF picking must preserve source positions through numeric recipe transforms."""
import math
import unittest

from moxi import PlotSpec, plot


def ecdf(values, *, round_trip=False):
    spec = PlotSpec("")
    spec.add_ecdf("values", "value")
    if round_trip:
        spec = PlotSpec.from_json(spec.to_json())
    return plot(dict(value=values, identity=list(range(len(values)))), spec, width=240, height=180)


class ECDFRows(unittest.TestCase):
    def assert_rows(self, values, *, round_trip=False):
        expected = []
        for row, value in enumerate(values):
            try:
                number = float(value)
            except (TypeError, ValueError):
                continue
            if math.isfinite(number):
                expected.append((number, row))
        expected.sort(key=lambda item: item[0])
        rows = [row for _, row in expected]
        figure = ecdf(values, round_trip=round_trip)
        layer = figure.spec.layers[0]
        raw, screen = figure._raw_geometry(layer), figure._screen_geometry(layer)
        # Public anchor hits are the regression signal. Exact coordinates avoid
        # ambiguity among nearby ranks, including observations with equal x.
        hits = [figure.hit_test(*point, tolerance=0) for point in screen.points]
        self.assertEqual([hit['row_index'] for hit in hits], rows)
        self.assertEqual([figure.table()[hit['row_index']]['identity'] for hit in hits], rows)
        self.assertEqual(raw.point_rows, tuple(rows))
        self.assertEqual(screen.point_rows, tuple(rows))
        self.assertEqual([point[0] for point in raw.points], [value for value, _ in expected])
        self.assertEqual([point[1] for point in raw.points], [(rank + 1) / len(rows) for rank in range(len(rows))])
        return figure

    def test_original_source_positions_after_sort(self):
        for values in ([1., 2., 3.], [3., 1., 2.], [3., 2., 1.]):
            with self.subTest(values=values):
                self.assert_rows(values)

    def test_invalid_values_leave_source_positions(self):
        values = [None, 3., math.nan, '1.0', math.inf, 'bad', 2., -math.inf]
        for round_trip in (False, True):
            with self.subTest(round_trip=round_trip):
                self.assert_rows(values, round_trip=round_trip)

    def test_ties_keep_input_order(self):
        for values in ([3., 1., 3., 2., 1.], [0., -0., 2., 0.]):
            with self.subTest(values=values):
                self.assert_rows(values)

    def test_positive_change_of_units_keeps_source_positions(self):
        samples = [3., 1., 2.]
        for scale, shift in ((1., 0.), (2., 100.), (1e-170, 0.),
                             (math.ulp(1e20), 1e20), (math.ulp(0.), 0.)):
            with self.subTest(scale=scale, shift=shift):
                self.assert_rows([shift + scale * value for value in samples])

    def test_separate_ecdf_recipes_keep_their_own_rows(self):
        spec = PlotSpec("")
        spec.add_ecdf("first", "first")
        spec.add_ecdf("second", "second")
        figure = plot(dict(first=[3., 1., 2.], second=[3., 2., 1.]), spec)
        for layer, rows in zip(spec.layers, ((1, 2, 0), (2, 1, 0))):
            with self.subTest(layer=layer.id):
                self.assertEqual(figure._raw_geometry(layer).point_rows, rows)
                self.assertEqual(figure._screen_geometry(layer).point_rows, rows)
        # The later line wins where the two ECDF traces coincide.
        hits = [figure.hit_test(*point, tolerance=0) for point in figure._screen_geometry(spec.layers[-1]).points]
        self.assertEqual([(hit['layer'], hit['row_index']) for hit in hits],
                         [(spec.layers[-1].id, row) for row in (2, 1, 0)])

    def test_all_invalid_and_empty_inputs_have_no_hits(self):
        for values in ([], [None, math.nan, math.inf, -math.inf, 'bad']):
            with self.subTest(values=values):
                figure = self.assert_rows(values)
                self.assertIsNone(figure.hit_test(100, 100))
                self.assertTrue(figure.to_png().startswith(b'\x89PNG'))

    def test_sliced_input_uses_current_table_positions(self):
        self.assert_rows([8., None, 3., 1., 2.][2:])


if __name__ == '__main__':
    unittest.main()
