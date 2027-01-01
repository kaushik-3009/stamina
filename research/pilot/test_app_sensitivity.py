import unittest

from app_sensitivity import differences


class AppSensitivity(unittest.TestCase):
    def test_background_matching_and_session_boundaries(self):
        rows = [(1, 'screen', 1, 0, 0, 5, 60),
                (1, 'screen', 2, 1e9, 1e9, 7, 90),
                (2, 'screen', 1, 0, 0, 3, 90)]
        self.assertEqual(differences(rows, 'all'), {})
        self.assertEqual(differences(rows, 'known'), {1: (60, 2)})
        rows.append((2, 'screen', 3, 0, 0, 2, 60))
        self.assertEqual(differences(rows, 'all'), {2: (60, -1)})
        self.assertEqual(differences(rows, 'known'), {1: (60, 2), 2: (60, -1)})
        self.assertEqual(differences(rows, 'none'), differences(rows, 'known'))

    def test_excludes_short_and_cross_session_matches(self):
        rows = [(1, 'screen', 1, 0, 0, 5, 60),
                (1, 'screen', 2, 0, 0, 7, 59),
                (2, 'screen', 2, 0, 0, 4, 60),
                (2, 'screen', 1, 0, 0, 6, 20)]
        self.assertEqual(differences(rows, 'all'), {})
