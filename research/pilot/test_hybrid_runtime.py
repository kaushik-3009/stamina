from contextlib import closing
from io import BytesIO
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch, Mock

import pilot
import review
try:
    import hybrid_runtime as runtime
except ModuleNotFoundError as exc:
    if exc.name != 'compression':
        raise
    raise unittest.SkipTest('Hybrid collection requires Python 3.14')


class Runtime(unittest.TestCase):
    def test_transition_burst_and_gap(self):
        policy = runtime.Policy()
        battery = (70, 5, 0, 0, 30, {'powerMode':'battery-only'})
        ac = (70, 0, 1, 0, 30, {'powerMode':'adapter-only'})
        full = []
        for ts in range(0, 1830, 10):
            pack = ac if ts == 0 else battery
            if policy.due(ts) or policy.opener(ts, pack):
                full.append(ts)
            policy.commit(ts, pack)
        self.assertEqual(full[:4], [0,10,40,80])
        self.assertEqual(full[-4:], [1780,1790,1800,1810])
        self.assertTrue(policy.due(2000))

    def test_events_survive_failed_write_and_concurrent_arrivals(self):
        callbacks = runtime.Callbacks(Path('.'))
        callbacks.push({'kind':'wake'})
        attempted = callbacks.snapshot()
        self.assertEqual(callbacks.snapshot(), attempted)
        callbacks.push({'kind':'display'})
        callbacks.acknowledge(attempted)
        self.assertEqual(callbacks.snapshot(), [{'kind':'display'}])

    def test_synthetic_loop(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            path = root/'study.sqlite'
            clock = [1000.]
            modes = []
            callbacks = runtime.Callbacks(root)
            callbacks.consume(Mock(stdout=BytesIO(b'{"kind":"activate","pid":4,"ts":999,"title":"private"}\n')))
            callbacks.browser('Test', 999, [[1,2,1,True]])
            def fixture(bridge, full):
                modes.append(full)
                return {'probe': {'battery': {'Voltage':12000, 'Amperage':-500,
                    'CurrentCapacity':70, 'ExternalConnected':False, 'IsCharging':False,
                    'cablePresent':False, 'adapterControl':0}, 'windows':[], 'processes':[]}}
            with patch.multiple(pilot, ROOT=root, DB=path, DURATION=50, HYBRID=True,
                                CONFIG=root/'absent', detail=fixture, report=Mock()), \
                 patch.object(pilot, 'hybrid_runtime', runtime, create=True), \
                 patch.object(callbacks, 'ensure'), patch.object(pilot.time,'time',lambda:clock[0]), \
                 patch.object(pilot.time,'sleep',lambda n:clock.__setitem__(0,clock[0]+n)), \
                 patch.object(pilot.shutil,'disk_usage',return_value=Mock(free=10**10)), \
                 (root/'lock').open('w') as lock:
                pilot.run_locked(lock, callbacks)
            self.assertEqual(modes,[True,False,False,False,True])
            with closing(sqlite3.connect(path)) as db:
                rows = list(review.observations(db, discharge=True))
                self.assertEqual(len(rows),5)
                events = rows[0][1]['callbacks']
                self.assertEqual([e['kind'] for e in events],['activate','tabs'])
                self.assertNotIn('title',events[0])
                self.assertEqual(db.execute('SELECT count(*) FROM hybrid_pending').fetchone()[0],0)
