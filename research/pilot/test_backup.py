import gzip, io, json, sqlite3, subprocess, tempfile, unittest
from pathlib import Path
from contextlib import closing
from unittest.mock import patch
import backup, pilot

class Backup(unittest.TestCase):
    def test_private_only(self):
        with patch.object(backup.subprocess,'check_output',return_value=json.dumps(
                dict(id=42,full_name='example/test',visibility='public',private=False))):
            with self.assertRaises(RuntimeError):
                backup.destination('example/test','gh')

    def test_wrong_repo(self):
        with patch.object(backup, 'destination', return_value=12):
            with self.assertRaises(RuntimeError):
                backup.verify(dict(target='example/test',gh='gh',id=11))
        with self.assertRaises(ValueError):
            backup.destination('https://example.com/path','gh')

    def test_local_git_round_trip(self):
        # Exercise Git with a disposable local destination. No GitHub access.
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            db_path = root/'study.sqlite'
            remote = root/'remote.git'
            subprocess.run(['git','init','--bare','-q',remote],check=True)
            with closing(sqlite3.connect(db_path)) as db:
                pilot.setup(db)
                pilot.record(db,1000.0,(50,6,0,0,32,{}),dict(index=1))
            config = dict(gh='gh',start='1000.0')
            with patch.multiple(backup, ROOT=root, DB=db_path, GIT=root/'cache.git'), \
                    patch.object(backup,'verify',return_value=str(remote)), \
                    patch.object(backup.shutil,'disk_usage') as disk:
                disk.return_value.free = 10**11
                backup.sync(config)
                backup.sync(config)
            def show(*args):
                return subprocess.check_output(['git','--git-dir='+str(remote),*args])
            self.assertEqual(show('rev-list','--count','main').strip(),b'1')
            self.assertEqual(json.loads(show('show','main:cursor.json')),dict(samples=1,errors=0))
            batch = gzip.decompress(show('show','main:batch-000001-000000.jsonl.gz'))
            self.assertEqual(json.loads(batch.splitlines()[1])['details'],dict(index=1))

    def test_export(self):
        with closing(sqlite3.connect(':memory:')) as db:
            pilot.setup(db)
            with self.assertRaises(RuntimeError):
                backup.export(db,io.BytesIO(),dict(samples=0,errors=0),"1700000000.0")
            db.rollback()
            for i in range(361):
                pilot.record(db,1700000000.0+i,(70,6,0,0,32,dict(powerMode='battery-only')),dict(index=i))
            cursor = dict(samples=0, errors=0)
            for count in [360,1,0]:
                buf = io.BytesIO()
                with gzip.GzipFile(fileobj=buf,mode='wb') as stream:
                    end, complete = backup.export(db,stream,cursor,"1700000000.0")
                records = [json.loads(line) for line in gzip.decompress(buf.getvalue()).splitlines()]
                self.assertEqual(len(records),count+1)
                if count:
                    self.assertEqual(records[1]['details']['index'],cursor['samples'])
                self.assertEqual(complete,count!=360)
                cursor = end
