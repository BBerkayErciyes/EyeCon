"""Arithmetic check for calibrate_distance.focal_from_measurements (synthetic numbers only)."""
import unittest

from calibrate_distance import focal_from_measurements, parse_measure


class FocalTest(unittest.TestCase):
    def test_pinhole_round_trip(self):
        # A 0.25 m object seen with f = 600 px: h = f * H / D.
        measures = [(d, 600 * 0.25 / d) for d in (0.5, 1.0, 2.0, 3.0)]
        r = focal_from_measurements(0.25, measures, 480)
        self.assertAlmostEqual(r["f_px_median"], 600.0)
        self.assertAlmostEqual(r["f_norm_median"], 600.0 / 480)

    def test_median_ignores_one_bad_pair(self):
        measures = [(1.0, 150.0), (2.0, 75.0), (3.0, 50.0), (1.5, 300.0)]
        r = focal_from_measurements(0.25, measures, 480)
        self.assertAlmostEqual(r["f_px_median"], 600.0)

    def test_rejects_bad_input(self):
        with self.assertRaises(ValueError):
            focal_from_measurements(0.0, [(1.0, 100.0)])
        with self.assertRaises(ValueError):
            focal_from_measurements(0.25, [])
        with self.assertRaises(ValueError):
            focal_from_measurements(0.25, [(1.0, 0.0)])

    def test_parse_measure(self):
        self.assertEqual(parse_measure("1.5=90"), (1.5, 90.0))


if __name__ == "__main__":
    unittest.main()
