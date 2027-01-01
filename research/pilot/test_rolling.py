from collections import Counter
from contextlib import closing
import sqlite3
import unittest

import forecast
import rolling


class Rolling(unittest.TestCase):
    def test_matched_schedule_and_lookback(self):
        with closing(sqlite3.connect(':memory:')) as db:
            db.execute('CREATE TABLE samples(ts, watts, ac, charging, payload)')
            db.executemany('INSERT INTO samples VALUES (?, ?, 0, 0, ?)',
                           [(t, t / 100, '{"powerMode":"battery-only"}')
                            for t in range(0, 5600, 11)])
            rows = list(rolling.windows(db, 500))
            self.assertEqual([(a, y) for a, _, y in rows],
                             list(forecast.windows(db, 500, Counter())))
            self.assertIsNone(rows[0][1])
            self.assertAlmostEqual(rows[1][1], (1804 - 150) / 200)
            db.execute('DELETE FROM samples WHERE ts BETWEEN 1850 AND 1920')
            self.assertIsNone(list(rolling.windows(db, 500))[1][1])
