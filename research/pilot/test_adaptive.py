import unittest

from adaptive import replay


class Adaptive(unittest.TestCase):
    def test_only_past_outcomes_change_weights(self):
        rows = [(session, (6,), 2) for session in range(4)]
        rows += [(4, (6,), 3), (4, (6,), 3), (5, (6,), 2)]
        scores = list(replay(rows))
        self.assertEqual(scores[0][2:], (3, 2, 2.5))
        self.assertGreater(scores[1][-1], 2.5)
        self.assertAlmostEqual(scores[2][-1], sum(scores[2][2:4]) / 2)
        rows[4] = (4, (6,), 2)
        changed = list(replay(rows))
        self.assertEqual(changed[0][2:], scores[0][2:])
        self.assertLess(changed[1][-1], 2.5)
        self.assertEqual(changed[1][3], scores[1][3])
