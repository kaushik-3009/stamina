from contextlib import closing
import io, contextlib, plistlib, tempfile, unittest, sqlite3
from pathlib import Path
from unittest.mock import patch
import pilot, review

class Pilot(unittest.TestCase):
    def test_pack(self):
        for ma in [-500,2**64-500,2**32-500]:
            raw=plistlib.dumps([dict(CurrentCapacity=80,Voltage=12000,Amperage=ma,Temperature=3000)])
            self.assertEqual(pilot.battery(raw)[:5],(80,6,None,None,30))

    def test_nested_gauge(self):
        raw = plistlib.dumps([dict(CurrentCapacity=80, BatteryData=dict(
            CurrentCapacity=3200, RemainingCapacity=3200, DesignCapacity=4500,
            Temperature=3100, Serial='private'))])
        pct, _, _, _, temp, payload = pilot.battery(raw)
        self.assertEqual((pct, temp), (80, 31))
        self.assertEqual(payload, dict(CurrentCapacity=80, RemainingCapacity=3200,
                                       DesignCapacity=4500, Temperature=3100))

    def test_swift_sample_and_fallback(self):
        gauge = dict(CurrentCapacity=73, Voltage=12000, Amperage=-500,
                     ExternalConnected=False, RemainingCapacity=2500)
        extra = {'probe': {'battery': gauge}}
        with patch.object(pilot, 'read_pack', return_value='fallback') as fallback:
            pack = pilot.sample_pack(extra)
            fallback.assert_not_called()
            self.assertEqual(pack[:3], (73, 6, False))
            self.assertEqual(pack[-1]['RemainingCapacity'], 2500)
            self.assertNotIn('battery', extra['probe'])
            self.assertEqual(pilot.sample_pack(extra), 'fallback')
            self.assertEqual(pilot.sample_pack({'probe': {'battery': {'Voltage': 0}}}), 'fallback')

    def test_health_skips_restarts_and_gaps(self):
        with tempfile.TemporaryDirectory() as folder:
            db = Path(folder)/'health.sqlite'
            with closing(sqlite3.connect(db)) as c:
                pilot.setup(c)
                for ts, pid, cpu in [(1,1,1), (16,1,1.03), (31,2,2), (65,2,3)]:
                    pilot.record(c, ts, (80,6,False,False,30,{}),
                                 dict(collector_pid=pid, collector_cpu_s=cpu, children_cpu_s=cpu))
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                review.health(db)
            self.assertIn('0.400% of one core over 15.0 s', output.getvalue())

    def test_resume_near_deadline_then_sleep(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            db = root/'study.sqlite'
            start = 1700000000.
            pack = (80,6,False,False,30,{})
            with closing(sqlite3.connect(db)) as c:
                pilot.setup(c)
                pilot.record(c, start, pack, {})
            deadline = start + 72*3600
            now = [deadline - 10]
            with contextlib.ExitStack() as stack:
                stack.enter_context(patch.multiple(pilot, ROOT=root, DB=db))
                stack.enter_context(patch.object(pilot.time, 'time', lambda: now[0]))
                stack.enter_context(patch.object(pilot.time, 'sleep', lambda n: now.__setitem__(0, deadline+3600)))
                stack.enter_context(patch.object(pilot, 'detail', return_value={}))
                stack.enter_context(patch.object(pilot, 'read_pack', return_value=pack))
                stack.enter_context(patch.object(pilot.shutil, 'disk_usage')).return_value.free = 10**11
                stack.enter_context(patch.object(pilot, 'report'))
                pilot.run()
                pilot.run()
            with closing(sqlite3.connect(db)) as c:
                self.assertEqual(c.execute('SELECT ts FROM samples ORDER BY ts').fetchall(),
                                 [(start,), (deadline-10,)])
            self.assertEqual((root/'finished').read_text(), '72 hours elapsed')

    def test_transition_conflicts(self):
        for watts, ac, charging in [(-8,0,0), (6,0,1), (6,1,0), (None,0,0), (6,0,None)]:
            self.assertFalse(review.valid_draw((0,70,watts,ac,charging,30)))
        self.assertTrue(review.valid_draw((0,70,6,0,0,30)))

    def test_any_range_across_midnight(self):
        import datetime
        midnight = datetime.datetime(2020,1,2).timestamp()
        rows = [(midnight+t,pct,6,ac,0,30) for t,pct,ac in
                [(-10,70,0),(5,20,0),(20,20,1),(35,22,0),(90,19,0)]]
        runs = list(review.battery_runs(rows))
        self.assertEqual([len(r) for r in runs], [2,1,1])
        self.assertEqual(review.energy(runs[0]), (0.025,15,0))

    def test_audio(self):
        self.assertEqual(review.speaker_state(None), 'unknown')
        route = dict(route='builtInSpeakers', outputPids=[], default=True)
        audio = dict(outputs=[route], processCoverage=False)
        self.assertEqual(review.speaker_state(audio), 'unknown')
        audio['processCoverage'] = True
        self.assertEqual(review.speaker_state(audio), 'idle')
        route.update(outputPids=[123], muted=True, default=False)
        self.assertEqual(review.speaker_state(audio), 'active')
        route['route'] = 'headphones'
        self.assertEqual(review.speaker_state(audio), 'unknown')

    def test_modes(self):
        b = dict(cablePresent=False, ExternalConnected=False, IsCharging=False,
                 adapterControl=0, BatteryPower=-6000, SystemPowerIn=0)
        self.assertEqual(pilot.power_mode(b), 'battery-only')
        b.update(cablePresent=True, adapterControl=8)
        self.assertEqual(pilot.power_mode(b), 'adapter-cut')
        b.update(ExternalConnected=True)
        self.assertEqual(pilot.power_mode(b), 'transition')
        b.update(adapterControl=0, SystemPowerIn=15000)
        self.assertEqual(pilot.power_mode(b), 'adapter-plus-battery')
        b.update(BatteryPower=0)
        self.assertEqual(pilot.power_mode(b), 'adapter-only')
        b.update(BatteryPower=5000, IsCharging=True)
        self.assertEqual(pilot.power_mode(b), 'charging')
        self.assertEqual(pilot.power_mode({}), 'unknown')

    def test_trial(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            db=root/'test.sqlite'
            now=[1700000000.]
            pack=(80,6,False,False,30,dict(ExternalConnected=False,IsCharging=False))
            with patch.multiple(pilot,ROOT=root,DB=db,DURATION=45,INTERVAL=15), patch.object(pilot.time,'time',lambda:now[0]), patch.object(pilot.time,'sleep',lambda n:now.__setitem__(0,now[0]+n)), patch.object(pilot,'detail',return_value={}),patch.object(pilot,'read_pack',return_value=pack),patch.object(pilot,'report'),patch.object(pilot.shutil,'disk_usage',return_value=type('Space',(),dict(free=10**11))()):
                pilot.run()
                self.assertTrue((root/'finished').exists())
                pilot.run()
            with closing(sqlite3.connect(db)) as c:
                self.assertEqual(c.execute('select count(*) from samples').fetchone()[0],3)
                pilot.record(c,now[0]+300,(30,6,False,False,30,{}),{})
            output=io.StringIO()
            with contextlib.redirect_stdout(output): review.main(db)
            self.assertIn('0.05 Wh',output.getvalue())
            self.assertIn('30% → 30%',output.getvalue())
            self.assertEqual(pilot.DURATION,259200)
