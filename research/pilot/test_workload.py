from contextlib import closing
import json
import sqlite3
import unittest
import zlib

import workload


class Workload(unittest.TestCase):
    def test_issuance_and_gap(self):
        with closing(sqlite3.connect(':memory:')) as db:
            db.execute('CREATE TABLE samples(ts,watts,ac,charging,payload)')
            db.execute('CREATE TABLE details(ts,json_zlib)')
            db.executemany('INSERT INTO samples VALUES (?, ?, 0, 0, ?)',
                           [(t, 6, '{"powerMode":"battery-only"}') for t in range(0, 1810, 10)])
            probe = dict(environment=dict(displays=[], idleSeconds=10, lowPowerMode=False),
                         gpu=[{'Device Utilization %': 25}], memory=dict(pressureLevel=1),
                         temperatures=dict(cpu=dict(meanC=55), gpu=dict(meanC=50)))
            db.execute('INSERT INTO details VALUES (?,?)', (0, zlib.compress(json.dumps(dict(probe=probe)).encode())))
            session, features, actual = next(workload.windows(db, 181))
            self.assertEqual((session, features[:2]), (1, (6, 25)))
            self.assertAlmostEqual(actual, 3)
            self.assertEqual(list(workload.windows(db, 180)), [])
            db.execute('DELETE FROM samples WHERE ts BETWEEN 300 AND 340')
            self.assertEqual(list(workload.windows(db, 181)), [])

    def test_ridge_constant_and_variable_inputs(self):
        predict = workload.fit([(1, (1, 4), 2), (1, (3, 4), 4)])
        self.assertAlmostEqual(predict((2, 4)), 3)
        self.assertGreater(predict((3, 4)), predict((1, 4)))
