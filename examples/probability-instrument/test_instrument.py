import unittest
from instrument import INITIAL, mean, redistribute, reachability


class DistributionTests(unittest.TestCase):
    def test_grid(self):
        # Independent feasibility oracle: remaining mass placed entirely at
        # either endpoint gives the two attainable mean bounds.
        for a in range(11):
            for b in range(11 - a):
                mass = (a / 10, b / 10, (10 - a - b) / 10)
                for outcome in range(3):
                    other = sorted({0, 1, 2} - {outcome})
                    for step in range(11):
                        target = step / 10
                        bounds = [outcome * target + x * (1-target) for x in other]
                        for pinned in (False, True):
                            if pinned and not bounds[0]-1e-12 <= mean(mass) <= bounds[1]+1e-12:
                                with self.assertRaisesRegex(ValueError, 'possible mean'):
                                    redistribute(mass, outcome, target, True)
                                continue
                            result = redistribute(mass, outcome, target, pinned)
                            self.assertAlmostEqual(sum(result), 1)
                            self.assertEqual(result[outcome], target)
                            self.assertGreaterEqual(min(result), 0)
                            if pinned:
                                self.assertAlmostEqual(mean(result), mean(mass))
                            else:
                                i, j = other
                                self.assertAlmostEqual(result[i]*mass[j], result[j]*mass[i])

    def test_empty_remainder(self):
        self.assertEqual(redistribute([0, 1, 0], 1, .5, False), [.25, .5, .25])

    def test_invalid_probability(self):
        for value in (-.1, 1.01, float('nan'), float('inf')):
            with self.assertRaises(ValueError):
                redistribute(INITIAL, 0, value, False)


class ReachabilityTests(unittest.TestCase):
    def test_independent_grid(self):
        # Parameterize the mean plane by z=P(2), independently of edge
        # intersection in reachability(): (1-mu+z, mu-2z, z).
        from fractions import Fraction as F
        for a in range(11):
            for b in range(11-a):
                mass = [F(a,10), F(b,10), F(10-a-b,10)]
                mu = mass[1] + 2*mass[2]
                endpoints = [[1-mu+z, mu-2*z, z]
                             for z in (max(F(0), mu-1), mu/2)]
                info = reachability(list(map(float, mass)))
                for actual in info['segment']:
                    self.assertTrue(any(all(abs(x-float(y)) < 1e-12
                                            for x,y in zip(actual, p)) for p in endpoints))
                for k in range(3):
                    lo, hi = sorted(p[k] for p in endpoints)
                    self.assertAlmostEqual(info['weights'][k][0], float(lo), delta=1e-12)
                    self.assertAlmostEqual(info['weights'][k][1], float(hi), delta=1e-12)
                    for t in (lo, hi, (lo+hi)/2):
                        result = redistribute(list(map(float,mass)), k, float(t), True)
                        self.assertAlmostEqual(mean(result), float(mu), delta=1e-12)
                        self.assertGreaterEqual(min(result), 0)
                    for t in (lo-F(1,10000), hi+F(1,10000)):
                        with self.assertRaises(ValueError):
                            redistribute(list(map(float,mass)), k, float(t), True)

    def test_extreme_means(self):
        for mass in ([1, 0, 0], [0, 0, 1]):
            info = reachability(mass)
            self.assertEqual(info['segment'], [mass, mass])
            self.assertEqual(info['weights'], [[p, p] for p in mass])
