import unittest
import dynamics


class DynamicsTests(unittest.TestCase):
    def test_sessions_and_future_feature_exclusion(self):
        sessions = []
        for session in range(3):
            rows = []
            for t in range(0, 910, 10):
                rows.append((t, 6, 20, 50 + session + t/300, 45, 30))
            sessions.append(rows)
        self.assertEqual(dynamics.examples(sessions, 3)[0], (0, (6, 20, 50), 51, 2))
        result = dynamics.evaluate(sessions, 3)
        self.assertEqual(result[:4], (6, 3, 2, 1))
        self.assertAlmostEqual(result[4], 1)

    def test_bad_gpu_only_excludes_gpu_target(self):
        session = [(0, 3, 20, 40, 4.6, 30), (300, 3, 10, 42, 4.6, 30)]
        self.assertEqual(dynamics.examples([session], 4), [])
        self.assertEqual(len(dynamics.examples([session], 3)), 1)
        self.assertEqual(len(dynamics.examples([session], 5)), 1)


if __name__ == '__main__':
    unittest.main()
