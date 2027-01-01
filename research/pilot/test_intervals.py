import unittest

import intervals


class Intervals(unittest.TestCase):
    def test_bounds_use_only_previous_observations(self):
        scores = [(1, value, 0, 0, 0) for value in (1, 2, 3, 4, 100)]
        results = list(intervals.intervals(scores, 0.8))
        self.assertTrue(all(row[3] is None for row in results[:4]))
        self.assertEqual(results[4][3], 4)
        scores[-1] = (1, 999, 0, 0, 0)
        self.assertEqual(list(intervals.intervals(scores, 0.8))[4][3], 4)

    def test_90_percent_needs_nine_previous_errors(self):
        scores = [(1, 1, 0, 0, 0)] * 10
        results = list(intervals.intervals(scores, 0.9))
        self.assertTrue(all(row[3] is None for row in results[:9]))
        self.assertEqual(results[-1][3], 1)


if __name__ == '__main__':
    unittest.main()
