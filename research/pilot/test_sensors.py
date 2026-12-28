import json, subprocess, unittest
from pathlib import Path
from unittest.mock import patch
import pilot, browsers


class Sensors(unittest.TestCase):
    def test_network(self):
        raw = b',bytes_in,bytes_out,\nApp.Name.42,123,456,\nHidden.0,1,2,\ninvalid,foo,bar,\n'
        self.assertEqual(pilot.process_network(raw), {'42':[123,456]})
        with self.assertRaises(ValueError):
            pilot.process_network(b',other,columns,\nApp.42,123,456,')

    def test_pages(self):
        self.assertEqual(pilot.memory_bytes({'page_bytes':16384,'Pages free':0,
                         'Pages occupied by compressor':12}),{'freeBytes':0,'compressedBytes':196608})
        self.assertEqual(pilot.memory_bytes({}), {})

    def test_chrome_validation(self):
        chrome = [{'bundleId':'com.google.Chrome','pid':42}]
        bridge = browsers.Bridge(Path(__file__).parent,0)
        with patch.object(subprocess,'check_output') as cmd:
            self.assertEqual(bridge.sample([]),{})
            cmd.assert_not_called()
            cmd.return_value = b'1|1|2'
            self.assertEqual(bridge.sample(chrome)['Chrome']['tabs'],[[1,2,1,True]])
            cmd.return_value = b'[[1,2,1,true,"private"]]'
            self.assertEqual(bridge.sample(chrome)['Chrome'],{'status':'unavailable','pid':42})
            bridge.retry.clear()
            cmd.side_effect = subprocess.TimeoutExpired('osascript',3)
            self.assertEqual(bridge.sample(chrome)['Chrome'],{'status':'unavailable','pid':42})

    def test_windows(self):
        rows = browsers.parse_windows(b'2|2|10,11\n3|1|12\n')
        self.assertEqual(rows, [[2,10,1,False],[2,11,2,True],[3,12,1,True]])
        for raw in (b'2|1|title',b'1|3|1,2',b'1|1|-3'):
            with self.assertRaises(ValueError):
                browsers.parse_windows(raw)
