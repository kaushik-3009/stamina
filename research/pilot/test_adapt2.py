import unittest

import adapt2
import adaptive


class OpeningForecast(unittest.TestCase):
    def test_weights_use_only_completed_outcomes(self):
        rows = [(s, (6,), 2) for s in range(4)]
        rows.extend([(4, (6,), 3), (4, (6,), 2), (5, (6,), 2)])
        scores = list(adapt2.replay(rows))
        self.assertEqual([row[:-1] for row in scores], list(adaptive.replay(rows)))
        self.assertLess(scores[0][-1], scores[0][-2])
        rows[4] = (4, (6,), 2)
        changed = list(adapt2.replay(rows))
        self.assertEqual(changed[0][2:], scores[0][2:])
        self.assertLess(changed[1][-1], scores[1][-1])
        self.assertLess(changed[2][-1], scores[2][-1])

    def test_insufficient_history(self):
        self.assertEqual(list(adapt2.replay([(1, (6,), 2)])), [])
