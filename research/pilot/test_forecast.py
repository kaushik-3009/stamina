import sqlite3
import unittest
from collections import Counter
from contextlib import closing

import forecast


class Forecast(unittest.TestCase):
    def test_boundary_and_cutoff(self):
        with closing(sqlite3.connect(':memory:')) as db:
            db.execute('CREATE TABLE samples(ts, watts, ac, charging, payload)')
            db.executemany('INSERT INTO samples VALUES (?, ?, 0, 0, ?)',
                           [(t, 4 + t / 900, '{"powerMode":"battery-only"}')
                            for t in range(0, 1820, 11)])
            excluded = Counter()
            self.assertEqual(list(forecast.windows(db, 164, excluded)), [])
            self.assertEqual(excluded['unfinished at cutoff'], 1)
            pair, = forecast.windows(db, 165, Counter())
            self.assertEqual(pair[0], 2)
            self.assertAlmostEqual(pair[1], 2.5)
            db.execute('DELETE FROM samples WHERE ts BETWEEN 900 AND 930')
            self.assertEqual(list(forecast.windows(db, 165, Counter())), [])

    def test_frozen_correction(self):
        scores, factor = forecast.replay([(1, 3)] * 12 + [(1, 0), (1, 0)])
        self.assertEqual(scores[0], (-2, -2))
        self.assertEqual(factor, 1.2)
        self.assertEqual(scores[-2:], [(1, 1.2), (1, 1.2)])
