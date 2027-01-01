"""Exploratory, observational thermal response on uninterrupted battery sessions."""
from bisect import bisect_left
import json
import math
import zlib

def rows(db, cutoff):
    cursor = 0
    while cursor < cutoff:
        batch = db.execute(
            """SELECT s.rowid, s.ts, s.watts, s.ac, s.charging, s.payload,
                      d.json_zlib, s.temp
               FROM samples s LEFT JOIN details d ON d.ts = s.ts
               WHERE s.rowid > ? AND s.rowid <= ? ORDER BY s.rowid LIMIT 64""",
            (cursor, cutoff),
        ).fetchall()
        if not batch:
            return
        cursor = batch[-1][0]
        yield from batch


def correlation(pairs):
    if len(pairs) < 3:
        return None
    xmean = sum(x for x, _ in pairs) / len(pairs)
    ymean = sum(y for _, y in pairs) / len(pairs)
    xx = sum((x - xmean) ** 2 for x, _ in pairs)
    yy = sum((y - ymean) ** 2 for _, y in pairs)
    if not xx or not yy:
        return None
    return sum((x - xmean) * (y - ymean) for x, y in pairs) / math.sqrt(xx * yy)


def observations(db, cutoff):
    sessions = []
    session = None
    last = None
    for _, ts, watts, ac, charging, payload, blob, battery in rows(db, cutoff):
        info = json.loads(payload)
        valid = (info.get('powerMode') == 'battery-only' and ac == charging == 0 and
                 isinstance(watts, (float, int)) and math.isfinite(watts) and watts >= 0)
        if not valid or (last is not None and not 0 < ts-last <= 30):
            session = None
        last = ts
        if not valid or not blob:
            session = None
            continue
        if session is None:
            session = []
            sessions.append(session)
        detail = json.loads(zlib.decompress(blob))
        probe = detail.get('probe') or {}
        temps = probe.get('temperatures') or {}
        gpu = probe.get('gpu') or []
        session.append((ts, watts,
                        (gpu[0].get('Device Utilization %') if gpu else None),
                        (temps.get('cpu') or {}).get('meanC'),
                        (temps.get('gpu') or {}).get('meanC'), battery))
    return sessions


def comparisons(session, load_index, temp_index, lag):
    times = [row[0] for row in session]
    next_start = -math.inf
    pairs = []
    for row in session:
        ts = row[0]
        if ts < next_start:
            continue
        i = bisect_left(times, ts + lag)
        if i >= len(session) or times[i] - (ts + lag) > 15:
            continue
        future = session[i]
        values = row[load_index], row[temp_index], future[temp_index]
        if any(not isinstance(v, (int, float)) or not math.isfinite(v) for v in values):
            continue
        pairs.append((values[0], values[2] - values[1]))
        next_start = ts + lag
    return pairs


def report(db, cutoff):
    sessions = observations(db, cutoff)
    print('Thermal response during unplugged sessions')
    for label, load, temp in [('CPU temperature versus whole-Mac watts', 1, 3),
                              ('GPU temperature versus GPU utilization', 2, 4),
                              ('Battery temperature versus whole-Mac watts', 1, 5)]:
        print(label)
        for lag in (60, 300, 600):
            per_session = [comparisons(session, load, temp, lag) for session in sessions]
            pairs = [pair for group in per_session for pair in group]
            r = correlation(pairs)
            if r is None:
                print(f'  {lag}s: {len(pairs)} non-overlapping intervals, insufficient variation')
            else:
                print(f'  {lag}s: {len(pairs)} non-overlapping intervals across '
                      f'{sum(bool(group) for group in per_session)} sessions, '
                      f'correlation {r:+.3f}, mean temperature change '
                      f'{sum(y for _, y in pairs) / len(pairs):+.2f} °C')
    print('Associations reflect workload, prior temperature, charging history and environment. '
          'They do not establish a causal lag.')
