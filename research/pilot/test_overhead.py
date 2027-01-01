import sqlite3
from contextlib import closing
import unittest

import overhead


class Schedule(unittest.TestCase):
    def test_irregular_boundary_and_restart(self):
        with closing(sqlite3.connect(':memory:')) as db:
            db.execute('CREATE TABLE samples(ts,watts,ac,charging,payload)')
            times = [*range(0, 1800, 13), 1805, 1815, 1890]
            db.executemany('INSERT INTO samples VALUES (?,5,0,0,?)',
                           [(t, '{"powerMode":"battery-only"}') for t in times])
            retained = overhead.schedule(db, len(times), 12)
            self.assertTrue({0, 1794, 1805, 1890} <= retained)
            self.assertNotIn(13, retained)
            prefix = overhead.schedule(db, len(times)-3, 12)
            self.assertEqual(prefix, {t for t in retained if t < 1805})
