import io, contextlib, plistlib, tempfile, unittest, sqlite3
from pathlib import Path
from unittest.mock import patch
import pilot, review

class Pilot(unittest.TestCase):
    def test_pack(self):
        for ma in [-500,2**64-500,2**32-500]:
            raw=plistlib.dumps([dict(CurrentCapacity=80,Voltage=12000,Amperage=ma,Temperature=3000)])
            self.assertEqual(pilot.battery(raw)[:5],(80,6,None,None,30))

    def test_trial(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            db=root/'test.sqlite'
            now=[1700000000.]
            pack=(80,6,False,False,30,{})
            with patch.multiple(pilot,ROOT=root,DB=db,DURATION=45), patch.object(pilot.time,'time',lambda:now[0]), patch.object(pilot.time,'sleep',lambda n:now.__setitem__(0,now[0]+n)), patch.object(pilot,'detail',return_value={}),patch.object(pilot,'read_pack',return_value=pack),patch.object(pilot,'report'),patch.object(pilot.shutil,'disk_usage',return_value=type('Space',(),dict(free=10**11))()):
                pilot.run()
                self.assertTrue((root/'finished').exists())
                pilot.run()
            with sqlite3.connect(db) as c:
                self.assertEqual(c.execute('select count(*) from samples').fetchone()[0],3)
                pilot.record(c,now[0]+300,(30,6,False,False,30,{}),{})
            output=io.StringIO()
            with contextlib.redirect_stdout(output): review.main(db)
            self.assertIn('0.05 Wh',output.getvalue())
            self.assertIn('80→30 runs: 0',output.getvalue())
            self.assertEqual(pilot.DURATION,259200)
