"""Transactional SQLite storage for versioned hybrid detail blocks."""
import json
import math

import hybrid_blocks
import hybrid_events

BLOCK_SIZE = 60


def encode(value):
    return json.dumps(value, separators=(',', ':')).encode()


def compact(detail):
    probe = detail.get('probe') or {}
    result = {key: value for key, value in detail.items()
              if key not in ('probe', 'parents', 'browsers', 'nettop')}
    result['probe'] = {key: value for key, value in probe.items()
                       if key not in ('focusPid', 'windows', 'processes')}
    result['cycles'] = {str(row['pid']): row['cycles']
                        for row in probe.get('processes') or [] if 'cycles' in row}
    return result


def decode_block(block):
    reader = hybrid_events.Events()
    for record in hybrid_blocks.unpack(block):
        header, body = record.split(b'\n', 1)
        timestamp, event = json.loads(header)
        state = reader.decode(event)
        detail = json.loads(body[1:])
        if body[:1] == b'F':
            yield timestamp, detail, True
            continue
        if body[:1] != b'L':
            raise ValueError('Unknown record type')
        detail['probe'].update(focusPid=state['focusPid'], windows=state['windows'])
        detail['browsers'] = state['browsers']
        cycles = detail.pop('cycles')
        processes = state['processes']
        detail['probe']['processes'] = None if processes is None else list(processes.values())
        detail['parents'] = []
        for pid, row in (processes or {}).items():
            if 'ppid' in row:
                detail['parents'].append([row['pid'], row['ppid']])
            if pid in cycles:
                row['cycles'] = cycles[pid]
        yield timestamp, detail, False


def setup(db):
    """Create the hybrid tables without committing the caller's transaction."""
    db.execute("""CREATE TABLE IF NOT EXISTS hybrid_blocks (
        first_ts REAL PRIMARY KEY,
        last_ts REAL NOT NULL,
        record_count INTEGER NOT NULL,
        payload BLOB NOT NULL
    )""")
    db.execute("""CREATE TABLE IF NOT EXISTS hybrid_pending (
        ts REAL PRIMARY KEY,
        payload BLOB NOT NULL
    )""")


def flush(db):
    """Pack pending records as one independent block inside the current transaction."""
    rows = db.execute('SELECT ts, payload FROM hybrid_pending ORDER BY ts').fetchall()
    if not rows:
        return
    payload = hybrid_blocks.pack([row[1] for row in rows])
    db.execute('INSERT INTO hybrid_blocks VALUES (?, ?, ?, ?)',
               (rows[0][0], rows[-1][0], len(rows), payload))
    db.execute('DELETE FROM hybrid_pending')


def record(db, ts, detail, full):
    """Append one detail sample. Caller owns commit or rollback."""
    if not isinstance(ts, (int, float)) or not math.isfinite(ts):
        raise ValueError('Timestamp must be finite')
    if not isinstance(detail, dict) or not isinstance(full, bool):
        raise TypeError('Expected a detail dictionary and boolean full flag')
    pending = db.execute("SELECT ts, substr(payload,1,instr(payload,x'0A')-1) "
                         "FROM hybrid_pending ORDER BY ts").fetchall()
    last_block = db.execute('SELECT MAX(last_ts) FROM hybrid_blocks').fetchone()[0]
    last = pending[-1][0] if pending else last_block
    if last is not None and ts <= last:
        raise ValueError('Timestamps must increase')
    # Reconstruct only the unfinished block state. Pending rows remain append-only.
    codec = hybrid_events.Events()
    for _, header in pending:
        _, event = json.loads(header)
        codec.decode(event, snapshot=False)
    event = codec.encode(detail)
    header = encode([ts, event]) + b'\n'
    body = b'F' + encode(detail) if full else b'L' + encode(compact(detail))
    db.execute('INSERT INTO hybrid_pending VALUES (?, ?)', (ts, header + body))
    if len(pending) + 1 == BLOCK_SIZE:
        flush(db)


def read(db):
    """Yield timestamp, decoded detail and full flag, including committed pending data."""
    for first, last, count, payload in db.execute(
            'SELECT first_ts,last_ts,record_count,payload FROM hybrid_blocks ORDER BY first_ts'):
        rows = list(decode_block(payload))
        if len(rows) != count or not rows or rows[0][0] != first or rows[-1][0] != last:
            raise ValueError('Hybrid block metadata mismatch')
        yield from rows
    rows = db.execute('SELECT payload FROM hybrid_pending ORDER BY ts').fetchall()
    if rows:
        yield from decode_block(hybrid_blocks.pack([row[0] for row in rows]))


def latest(db):
    """Return the newest decoded observation, or None when empty."""
    rows = db.execute('SELECT payload FROM hybrid_pending ORDER BY ts').fetchall()
    if rows:
        return list(decode_block(hybrid_blocks.pack([row[0] for row in rows])))[-1]
    row = db.execute('SELECT payload FROM hybrid_blocks ORDER BY first_ts DESC LIMIT 1').fetchone()
    return list(decode_block(row[0]))[-1] if row else None
