"""Regression fits preserve the exact finite inputs through projection."""
from fractions import Fraction
import math
import random
import sys
import unittest
from unittest.mock import patch

from moxi import Figure, PlotSpec


MAXIMUM = sys.float_info.max


def figure(xs, ys, samples=9):
    spec = PlotSpec("")
    spec.add_regression("fit", "x", "y", samples)
    return Figure({"x": list(xs), "y": list(ys)}, spec, 200, 150)


def exact_samples(xs, ys, count):
    # Pairwise differences are independent of the implementation's centered sums.
    x, y = list(map(Fraction, xs)), list(map(Fraction, ys))
    variance = sum((x[i] - x[j]) ** 2 for i in range(len(x)) for j in range(i))
    covariance = sum((x[i] - x[j]) * (y[i] - y[j])
                     for i in range(len(x)) for j in range(i))
    mean_x, mean_y = sum(x) / len(x), sum(y) / len(y)
    low, high = min(x), max(x)
    if not variance:
        low -= Fraction(1, 2)
        high += Fraction(1, 2)
    samples = [low + (high - low) * Fraction(i, count - 1) for i in range(count)]
    fitted = [mean_y + covariance * (value - mean_x) / variance if variance else mean_y
              for value in samples]
    return variance, covariance, samples, fitted


class RegressionFiniteFit(unittest.TestCase):
    def assert_fit(self, xs, ys, samples=9):
        result = figure(xs, ys, samples)
        variance, covariance, _, _ = exact_samples(xs, ys, samples)
        actual = result._screen_geometry(result.spec.layers[0]).points
        for index, (x, y) in enumerate(actual):
            fraction = index / (samples - 1)
            expected_x = 54 + 128 * ((1 / 22 + 10 / 11 * fraction) if variance
                                     else (.25 + .5 * fraction))
            expected_y = 69.0 if not covariance or not variance else 18 + 102 * (
                21 / 22 - 10 / 11 * fraction if covariance > 0
                else 1 / 22 + 10 / 11 * fraction)
            self.assertTrue(math.isfinite(x) and math.isfinite(y))
            self.assertAlmostEqual(x, expected_x, delta=1e-8)
            self.assertAlmostEqual(y, expected_y, delta=1e-8)
        self.assertEqual(result.data.columns, {"x": list(xs), "y": list(ys)})
        return result

    def test_translated_scaled_and_tightly_spaced_inputs(self):
        for xs, ys in [
            ([1e8 + i for i in range(3)], [0., 1., 2.]),
            ([0., 1e-170, 2e-170], [0., 1., 2.]),
            ([0., 1e160, 2e160], [0., 1e160, 2e160]),
            ([0., 1e-170, 2e-170], [0., 1e-170, 2e-170]),
            (list(range(5)), [1e15 + 2 + 3 * i for i in range(5)]),
            ([-MAXIMUM, 0., MAXIMUM], [-1., 0., 1.]),
            ([math.nextafter(MAXIMUM, 0.), MAXIMUM], [0., 1.]),
            ([0., 1.], [math.nextafter(MAXIMUM, 0.), MAXIMUM]),
        ]:
            with self.subTest(x=xs, y=ys):
                self.assert_fit(xs, ys)

    def test_rounded_nonzero_moments_cannot_reverse_the_fit(self):
        # Ordinary products here give a positive denominator but a negative
        # covariance for the rising pair. Check each direction independently.
        xs = [-5e-162, -3e-162]
        for ys in ([-5e-162, -4e-162], [-4e-162, -5e-162]):
            for shift in (0, 400):
                x = [math.ldexp(value, shift) for value in xs]
                y = [math.ldexp(value, -shift) for value in ys]
                with self.subTest(x=x, y=y):
                    result = self.assert_fit(x, y, 3)
                    points = result._raw_geometry(result.spec.layers[0]).points
                    self.assertEqual([points[0], points[-1]], list(zip(x, y)))

    def test_constant_x_has_a_shift_invariant_centered_line(self):
        for value in (0., 1., 1e-170, 1e16, MAXIMUM):
            with self.subTest(value=value):
                self.assert_fit([value] * 3, [1., 2., 3.])
        self.assert_fit([MAXIMUM], [MAXIMUM])

    def test_cancelled_mean_and_zero_covariance_keep_the_residual(self):
        for tiny in (1., -1., 1e-20, -1e-20, 1e-200, -1e-200, 5e-323, 0.):
            xs, ys = [-1., -1., 1., 1., 0.], [MAXIMUM, -MAXIMUM, 0., 0., tiny]
            result = self.assert_fit(xs, ys)
            expected = float(Fraction(tiny) / 5)
            self.assertEqual([y for _, y in result._raw_geometry(result.spec.layers[0]).points],
                             [expected] * 9)

    def test_finite_projection_when_exact_fit_exceeds_float_range(self):
        self.assert_fit([0., 1., 2.], [-MAXIMUM, MAXIMUM, MAXIMUM])

    def test_nonzero_slope_below_the_smallest_float_still_projects(self):
        self.assert_fit([-1., -1., 1., 1., 1.], [MAXIMUM, -MAXIMUM, 0., 0., 5e-324])

    def test_representable_source_coordinates_are_retained(self):
        for xs, ys in [
            ([1e8, 1e8 + 1, 1e8 + 2], [0., 1., 2.]),
            ([0., 1e-170, 2e-170], [0., 1., 2.]),
            ([0., 1e160, 2e160], [0., 1e160, 2e160]),
            (list(range(5)), [1e15 + 2 + 3 * i for i in range(5)]),
        ]:
            count = len(xs)
            result = self.assert_fit(xs, ys, count)
            _, _, x, y = exact_samples(xs, ys, count)
            self.assertEqual(result._raw_geometry(result.spec.layers[0]).points,
                             [(float(a), float(b)) for a, b in zip(x, y)])

    def test_almost_mirrored_samples_retain_their_slope(self):
        xs = [i / 10 for i in range(-3, 4)]
        ys = [abs(x) for x in xs]
        for endpoint in (0, -1):
            changed = ys.copy()
            changed[endpoint] += math.ulp(changed[endpoint])
            self.assert_fit(xs, changed)

    def test_ordinary_controls_avoid_exact_reference(self):
        cases = [
            ([0., 1., 2.], [0., 1., 2.]),
            ([0., 1., 2., 3.], [1., 3., 3., 1.]),
            ([i / 10 for i in range(1000)], [.1] * 1000),
            ([i / 10 for i in range(-500, 501)], [i / 10 for i in range(-500, 501)]),
            ([i / 10 for i in range(-500, 501)], [abs(i / 10) for i in range(-500, 501)]),
            (list(range(1000)), [2 + 3 * i + math.sin(i) for i in range(1000)]),
        ]
        with patch("moxi.figure._regression_reference", side_effect=AssertionError("ordinary fallback"), create=True):
            for xs, ys in cases:
                result = figure(xs, ys, 32)
                self.assertEqual(len(result._screen_geometry(result.spec.layers[0]).points), 32)

    def test_exports_hits_labels_and_public_source_views(self):
        data = {"x": [None, 1e-170, 2e-170, math.inf, 3e-170],
                "y": [0., 1., 2., 3., 3.], "identity": list(range(5))}
        spec = PlotSpec("")
        spec.add_regression("source fit", "x", "y", 9)
        payload = spec.to_json()
        result = Figure(data, spec, 200, 150)
        layer = result.spec.layers[0]
        raw, screen = result._raw_geometry(layer), result._screen_geometry(layer)
        self.assertEqual(raw.summary_rows, (1, 2, 4))
        for index, point in enumerate(screen.points):
            hit = result.hit_test(*point, tolerance=0)
            self.assertEqual(hit["source_rows"], [1, 2, 4])
            self.assertEqual(hit["row_index"], 1)
            self.assertEqual(hit["sample_index"], index)
        self.assertEqual(result.data.columns, data)
        self.assertEqual(result.spec.to_json(), payload)
        self.assertEqual([row["identity"] for row in result.table()], list(range(5)))
        self.assertEqual(result.accessibility()[1]["x_field"], "x")
        self.assertEqual(list(result._plot_labels()), [])
        # The current reference renderer draws axis strokes without numeric ticks.
        svg = result.to_svg()
        self.assertNotIn(b"<text", svg)
        self.assertNotIn(b"nan", svg.lower())
        self.assertNotIn(b"inf", svg.lower())
        self.assertTrue(result.to_png().startswith(b"\x89PNG"))
        self.assertTrue(result.to_pdf().startswith(b"%PDF"))
        self.assertEqual(len(result.to_rgba()), 200 * 150 * 4)

    def test_layered_fits_keep_independent_units(self):
        data = {"x": [-MAXIMUM, 0., MAXIMUM], "y": [-1., 0., 1.],
                "u": [0., 1e-170, 2e-170], "v": [2., 1., 0.],
                "sx": [0., 1., 2.], "sy": [0., 1., 2.]}
        spec = PlotSpec("")
        spec.add_regression("rising", "x", "y", 9)
        spec.add_regression("falling", "u", "v", 9)
        spec.add_scatter("observed", "sx", "sy")
        result = Figure(data, spec, 200, 150)
        self.assertEqual(result._shared_cartesian_domains(), (None, None))
        for layer, x_field, y_field in zip(spec.layers[:2], ("x", "u"), ("y", "v")):
            control = self.assert_fit(data[x_field], data[y_field])
            self.assertEqual(result._screen_geometry(layer).points,
                             control._screen_geometry(control.spec.layers[0]).points)
        self.assertEqual(result.data.columns, data)
        self.assertTrue(result.to_png().startswith(b"\x89PNG"))
        self.assertTrue(result.to_pdf().startswith(b"%PDF"))

    def test_seeded_extreme_differential(self):
        rng = random.Random(197)
        for _ in range(100):
            count = rng.randrange(2, 13)
            x_scale, y_scale = 10. ** rng.randrange(-300, 301), 10. ** rng.randrange(-300, 301)
            xs = [rng.randrange(-20, 21) * x_scale for _ in range(count)]
            ys = [rng.randrange(-20, 21) * y_scale for _ in range(count)]
            self.assert_fit(xs, ys)


if __name__ == "__main__":
    unittest.main()
