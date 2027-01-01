"""Regression coverage for independent and corrupt telemetry blocks."""
import hashlib
import struct
import unittest
try:
    from compression import zstd
except ImportError:
    raise unittest.SkipTest("Zstandard trial requires Python 3.14")

import hybrid_blocks as codec


class Blocks(unittest.TestCase):
    def test_round_trip(self):
        for records in ([], [b''], [b'a', b'\x00\xff', b'a' * 50000]):
            self.assertEqual(codec.unpack(codec.pack(records)), records)

    def test_truncation_extra_and_corruption(self):
        block = codec.pack([b'first', b'second'])
        for damaged in (block[:-1], block + b'!', block[:10],
                        block[:codec._HEADER.size] + bytes([block[codec._HEADER.size] ^ 1]) + block[codec._HEADER.size + 1:]):
            with self.subTest(length=len(damaged)), self.assertRaises(ValueError):
                codec.unpack(damaged)

    def test_valid_checksums_invalid_record_framing(self):
        raw = struct.pack('>I', 10) + b'a'
        compressed = zstd.compress(raw)
        header = codec._HEADER.pack(codec._MAGIC, 1, len(raw), len(compressed),
                                    hashlib.sha256(raw).digest(), hashlib.sha256(compressed).digest())
        with self.assertRaisesRegex(ValueError, 'Truncated record'):
            codec.unpack(header + compressed)

    def test_type_and_format(self):
        with self.assertRaises(TypeError):
            codec.pack(['not bytes'])
        with self.assertRaises(TypeError):
            codec.unpack(bytearray())
        with self.assertRaises(ValueError):
            codec.unpack(b'WRONG' + codec.pack([])[5:])


if __name__ == '__main__':
    unittest.main()
