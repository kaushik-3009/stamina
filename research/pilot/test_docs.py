"""Check the public architecture example against the real SQLite and export formats."""
from contextlib import closing
import io
import json
from pathlib import Path
import re
import sqlite3
import unittest

import backup
import browsers
import pilot


class Guide(unittest.TestCase):
    def test_public_examples(self):
        docs = Path(__file__).resolve().parents[2] / 'docs' / 'analytics'
        guide = (docs / 'pipeline.md').read_text()
        inventory = (docs / 'telemetry.md').read_text()
        for name in browsers.BUNDLES:
            self.assertIn(name, inventory)
        self.assertIn(f'about every **{pilot.INTERVAL} seconds**', inventory)
        self.assertIn(f'{pilot.DURATION // 3600}-hour', guide)
        sample, header = [json.loads(s) for s in re.findall(r'```json\n(.*?)\n```', guide, re.S)]
        with closing(sqlite3.connect(':memory:')) as db:
            pilot.setup(db)
            for table, in db.execute("SELECT name FROM sqlite_master WHERE type='table'"):
                self.assertIn(f'{table} {{', guide)
                for _, field, kind, *_ in db.execute(f'PRAGMA table_info({table})'):
                    self.assertIn(f'{kind} {field}', guide)
            pack = tuple(sample[k] for k in ('pct','watts','ac','charging','temp','payload'))
            pilot.record(db, float(sample['ts']), pack, sample['details'])
            buf = io.BytesIO()
            backup.export(db,buf,header['after'],header['meta']['start'])
            meta, actual = map(json.loads,buf.getvalue().splitlines())
            self.assertEqual(set(meta),set(header))
            self.assertEqual(meta['schema'],header['schema'])
            self.assertEqual(actual, dict(sample,id=1))
        for link in re.findall(r'\]\(([^)#]+)', guide):
            if '://' not in link:
                self.assertTrue((docs / link).is_file(),link)
