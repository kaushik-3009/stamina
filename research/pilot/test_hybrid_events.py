import json
import unittest

from hybrid_events import Events, extract


class EventCodec(unittest.TestCase):
    def replay(self, details):
        encoder, decoder = Events(), Events()
        events = []
        for detail in details:
            event = json.loads(json.dumps(encoder.encode(detail)))
            self.assertEqual(decoder.decode(event), extract(detail))
            events.append(event)
        return events

    def test_process_lifetime_and_counter_noise(self):
        def sample(start, cycles, parent=1):
            return {"probe": {"processes": [{"pid": 5, "name": "helper", "startTicks": start,
                                             "cycles": cycles}, {"pid": 8, "bundleId": "app"}]},
                    "parents": [[5, parent]]}

        events = self.replay([sample("1", "10"), sample("1", "20"), sample("1", "21", 8),
                              sample("2", "1"), {"probe": {"processes": []}}, {}])
        self.assertIsNone(events[1])
        self.assertEqual(events[2]["processes"]["5"]["ppid"], 8)
        self.assertEqual(set(events[3]["processes"]), {"5"})
        self.assertEqual(events[4]["processes"], {"5": None, "8": None})
        self.assertIsNone(events[5]["processes"])

    def test_window_order_focus_and_browser_disappearance(self):
        windows = [{"id": 1}, {"id": 2}]
        first = {"probe": {"windows": windows, "focusPid": 4},
                 "browsers": {"Chrome": {"tabs": [[1, 2, 3, True]]}}}
        second = {"probe": {"windows": windows[::-1], "focusPid": 5}, "browsers": {}}
        events = self.replay([first, second, second, {}, first])
        self.assertEqual(events[1]["browsers"], {"Chrome": None})
        self.assertIsNone(events[2])
        self.assertIsNone(events[3]["windows"])

    def test_returned_state_is_independent(self):
        encoder, decoder = Events(), Events()
        detail = {"probe": {"processes": [{"pid": 1}]}}
        initial = encoder.encode(detail)
        decoded = decoder.decode(initial)
        decoded["processes"].clear()
        self.assertEqual(decoder.decode(encoder.encode(detail)), extract(detail))
