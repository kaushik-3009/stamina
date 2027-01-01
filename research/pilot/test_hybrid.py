import unittest
from importlib.util import find_spec


@unittest.skipUnless(find_spec('compression'), 'Zstandard trial requires Python 3.14')
class Hybrid(unittest.TestCase):
    def test_full_then_compact_pid_reuse(self):
        import hybrid
        from attribution import identities
        events = hybrid.hybrid_events.Events()
        records = []
        originals = []
        for ts, start in enumerate(['1', '1', '2']):
            detail = {'probe': {'focusPid': 9, 'processes': [
                {'pid': 9, 'startTicks': start, 'cycles': str(ts), 'bundleId': 'editor'}]},
                'parents': [[9, 1]], 'nettop': {'9': [1, 2]}}
            originals.append(detail)
            header = hybrid.encode([ts, events.encode(detail)])
            body = b'L' + hybrid.encode(hybrid.compact(detail)) if ts else b'F' + hybrid.encode(detail)
            records.append(header + b'\n' + body)
        decoded = list(hybrid.decode_block(hybrid.hybrid_blocks.pack(records)))
        self.assertEqual(decoded[0], (0, originals[0], True))
        for ts, restored, full in decoded[1:]:
            self.assertFalse(full)
            self.assertEqual(identities(restored), identities(originals[ts]))
            self.assertNotIn('nettop', restored)
