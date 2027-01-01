from contextlib import closing
import gzip
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import backup
import pilot
try:
    import hybrid_store
except ModuleNotFoundError as exc:
    if exc.name != 'compression':
        raise
    raise unittest.SkipTest('Hybrid requires Python 3.14')


class HybridBackup(unittest.TestCase):
    def test_pending_then_sealed(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            remote = root/'remote.git'
            subprocess.run(['git','init','--bare','-q',remote],check=True)
            with patch.multiple(backup, ROOT=root, DB=root/'study.sqlite', GIT=root/'cache.git',
                                CONFIG=root/'config.json', PLIST=root/'agent.plist'), \
                    patch.object(backup,'verify',return_value=str(remote)), \
                    patch.object(backup,'destination',return_value=42), \
                    patch.object(backup.shutil,'which',return_value='/usr/bin/gh'), \
                    patch.object(backup.shutil,'disk_usage') as disk:
                disk.return_value.free = 10**11
                with patch.object(backup.subprocess,'run',wraps=subprocess.run) as run:
                    real = run._mock_wraps
                    run.side_effect = lambda args, **kw: None if args[0]=='launchctl' else real(args,**kw)
                    backup.prepare_hybrid('example/private')
                backup.hybrid_tick()
                self.assertFalse(backup.DB.exists())
                self.assertEqual(backup.plistlib.loads(backup.PLIST.read_bytes())['StartInterval'],3600)
                with closing(sqlite3.connect(backup.DB)) as db:
                    pilot.setup(db)
                    hybrid_store.setup(db)
                    db.execute("INSERT INTO meta VALUES('start','1000')")
                    for i in range(62):
                        with db:
                            db.execute("INSERT INTO samples VALUES(?,50,3,0,0,30,'{}')",(1000+i,))
                            hybrid_store.record(db,1000+i,dict(callbacks=[i],probe=dict(focusPid=i)), i%4==0)
                        if i==57:
                            backup.hybrid_tick()
                (root/'finished').touch()
                backup.hybrid_tick()
                backup.hybrid_tick()
                def show(name):
                    return subprocess.check_output(['git','--git-dir='+str(remote),'show',backup.HYBRID_REF+':'+name])
                records = []
                for n in (58,62):
                    lines = gzip.decompress(show(f'batch-{n:06d}-000000.jsonl.gz')).splitlines()
                    self.assertEqual(json.loads(lines[0])['schema'],2)
                    records.extend(map(json.loads,lines[1:]))
                self.assertEqual([r['details']['callbacks'][0] for r in records],list(range(62)))
                self.assertEqual([r['fullDetail'] for r in records],[i%4==0 for i in range(62)])
                self.assertTrue((root/'backup.finished').exists())
