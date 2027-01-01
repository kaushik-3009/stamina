import sqlite3
import unittest

import hybrid
import hybrid_events
import hybrid_store


class Store(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        hybrid_store.setup(self.db)
        self.db.commit()

    def tearDown(self):
        self.db.close()

    def detail(self, index):
        return {'probe': {'focusPid': index % 2, 'processes': [
            {'pid': 2, 'startTicks': str(index // 20), 'cycles': str(index)}],
            'windows': []}, 'parents': [[2, 1]], 'browsers': {}}

    def test_block_pending_restart_and_rollbacks(self):
        for index in range(65):
            with self.db:
                hybrid_store.record(self.db, index, self.detail(index), index % 4 == 0)
        self.assertEqual(self.db.execute('SELECT record_count FROM hybrid_blocks').fetchone()[0], 60)
        self.assertEqual(self.db.execute('SELECT count(*) FROM hybrid_pending').fetchone()[0], 5)
        rows = list(hybrid_store.read(self.db))
        self.assertEqual(len(rows), 65)
        for index, (ts, detail, full) in enumerate(rows):
            self.assertEqual(ts, index)
            self.assertEqual(full, index % 4 == 0)
            self.assertEqual(hybrid_events.extract(detail), hybrid_events.extract(self.detail(index)))
        with self.assertRaises(RuntimeError):
            with self.db:
                hybrid_store.record(self.db, 65, self.detail(65), True)
                raise RuntimeError()
        self.assertEqual(len(list(hybrid_store.read(self.db))), 65)
        block = self.db.execute('SELECT payload FROM hybrid_blocks').fetchone()[0]
        self.assertEqual(list(hybrid.decode_block(block)), list(hybrid_store.decode_block(block)))
        self.assertEqual(hybrid_store.latest(self.db), rows[-1])
        with self.db:
            hybrid_store.flush(self.db)
        with self.db:
            hybrid_store.record(self.db, 65, self.detail(65), False)
        self.assertEqual(len(list(hybrid_store.read(self.db))), 66)
        with self.assertRaises(ValueError):
            hybrid_store.record(self.db, 65, self.detail(65), False)

    def test_flush_rollback(self):
        with self.db:
            hybrid_store.record(self.db, 1, self.detail(1), True)
        with self.assertRaises(RuntimeError):
            with self.db:
                hybrid_store.flush(self.db)
                raise RuntimeError()
        self.assertEqual(self.db.execute('SELECT count(*) FROM hybrid_pending').fetchone()[0], 1)
        self.assertEqual(len(list(hybrid_store.read(self.db))), 1)


if __name__ == '__main__':
    unittest.main()
