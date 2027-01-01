import unittest
import thermal


class Thermal(unittest.TestCase):
    def test_comparison_respects_nonoverlap_and_missing_values(self):
        session = [(n, n, n, 10+n/10, 10, 20) for n in range(0, 241, 10)]
        pairs = thermal.comparisons(session, 1, 3, 60)
        self.assertEqual(len(pairs), 4)
        self.assertAlmostEqual(pairs[0][1], 6)
        self.assertIsNone(thermal.correlation([(1, 1), (1, 2), (1, 3)]))
        self.assertAlmostEqual(thermal.correlation([(1, 1), (2, 2), (3, 3)]), 1)
