import unittest

from attribution import changes, identities


class Attribution(unittest.TestCase):
    def test_pid_reuse_reset_and_reparent(self):
        old = {(1, 'a'): ('a', 10), (2, 'b'): ('a', 10), (3, 'c'): ('a', 10)}
        new = {(1, 'x'): ('a', 90), (2, 'b'): ('b', 15), (3, 'c'): ('a', 2)}
        self.assertEqual(changes(old, new), {None: 5})

    def test_helper_and_parent_cycle(self):
        rows = [dict(pid=i, startTicks='1', cycles='10') for i in range(4)]
        rows[0]['bundleId'] = 'editor'
        result = identities({'probe': {'processes': rows}, 'parents': [[1, 0], [2, 3], [3, 2]]})
        self.assertEqual(result[1, '1'][0], 'editor')
        self.assertIsNone(result[2, '1'][0])
