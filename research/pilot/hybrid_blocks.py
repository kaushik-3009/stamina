"""Lossless, length-framed Zstandard blocks for offline telemetry experiments.

Each block is independently decodable. The wrapper detects accidental corruption,
truncation, extra data and malformed record lengths. Version 1 requires Python 3.14.
"""
from compression import zstd
import hashlib
import struct

_MAGIC = b'STHB\x01'
_HEADER = struct.Struct('>5sIQQ32s32s')
_LENGTH = struct.Struct('>I')
_MAX_RAW_BYTES = 256 * 1024 * 1024


def pack(records: list[bytes]) -> bytes:
    """Compress a list of exact byte records into one standalone block."""
    if len(records) > 0xffffffff:
        raise ValueError('Too many records')
    parts = []
    raw_size = 0
    for record in records:
        if not isinstance(record, bytes):
            raise TypeError('Records must be bytes')
        size = len(record)
        if size > 0xffffffff:
            raise ValueError('Record too large')
        raw_size += _LENGTH.size + size
        if raw_size > _MAX_RAW_BYTES:
            raise ValueError('Block too large')
        parts.extend((_LENGTH.pack(size), record))
    raw = b''.join(parts)
    compressed = zstd.compress(raw, level=1)
    header = _HEADER.pack(_MAGIC, len(records), len(raw), len(compressed),
                          hashlib.sha256(raw).digest(), hashlib.sha256(compressed).digest())
    return header + compressed


def unpack(block: bytes) -> list[bytes]:
    """Decode a block and reject malformed framing or corrupted contents."""
    if not isinstance(block, bytes):
        raise TypeError('Block must be bytes')
    if len(block) < _HEADER.size:
        raise ValueError('Truncated header')
    magic, count, raw_size, compressed_size, raw_hash, compressed_hash = _HEADER.unpack_from(block)
    if magic != _MAGIC:
        raise ValueError('Unsupported block format')
    if raw_size > _MAX_RAW_BYTES or count > raw_size // _LENGTH.size:
        raise ValueError('Invalid uncompressed size or record count')
    compressed = block[_HEADER.size:]
    if len(compressed) != compressed_size:
        raise ValueError('Compressed length mismatch')
    if hashlib.sha256(compressed).digest() != compressed_hash:
        raise ValueError('Compressed payload checksum mismatch')
    try:
        decoder = zstd.ZstdDecompressor()
        raw = decoder.decompress(compressed, max_length=raw_size + 1)
        if not decoder.eof or decoder.unused_data:
            raise ValueError('Invalid frame length or trailing data')
    except (zstd.ZstdError, EOFError) as exc:
        raise ValueError('Invalid compressed payload') from exc
    if len(raw) != raw_size or hashlib.sha256(raw).digest() != raw_hash:
        raise ValueError('Uncompressed payload checksum mismatch')
    result = []
    offset = 0
    for _ in range(count):
        if offset + _LENGTH.size > len(raw):
            raise ValueError('Truncated record length')
        size, = _LENGTH.unpack_from(raw, offset)
        offset += _LENGTH.size
        if size > len(raw) - offset:
            raise ValueError('Truncated record')
        result.append(raw[offset:offset + size])
        offset += size
    if offset != len(raw):
        raise ValueError('Unexpected trailing record data')
    return result
