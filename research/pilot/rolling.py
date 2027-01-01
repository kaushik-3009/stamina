"""Compare instantaneous and trailing power on matched pilot forecast windows."""
from collections import deque
import json
import math
from statistics import mean

from forecast import HORIZON, WARMUP

LOOKBACK = 300


def average(history, now):
    """Integrate the last five minutes, interpolating the left boundary."""
    boundary = now - LOOKBACK
    while len(history) > 1 and history[1][0] <= boundary:
        history.popleft()
    if history[0][0] > boundary:
        return None
    total = 0
    previous, power = history[0]
    for ts, watts in list(history)[1:]:
        start = max(previous, boundary)
        left = power + (watts - power) * (start - previous) / (ts - previous)
        total += (left + watts) * (ts - start) / 2
        previous, power = ts, watts
    return total / LOOKBACK


def windows(db, cutoff):
    """Use the original forecast schedule, including starts without enough history."""
    history = deque()
    start = None
    query = """SELECT ts, watts, ac, charging, payload FROM samples
               WHERE rowid <= ? ORDER BY rowid"""
    for ts, watts, ac, charging, payload in db.execute(query, (cutoff,)):
        eligible = (json.loads(payload).get('powerMode') == 'battery-only'
                    and ac == charging == 0 and watts is not None
                    and math.isfinite(watts) and watts >= 0)
        if not eligible or (history and not 0 < ts - history[-1][0] <= 30):
            history.clear()
            start = None
        if not eligible:
            continue
        if start is not None:
            previous, power = history[-1]
            duration = min(ts - previous, start + HORIZON - previous)
            end = power + (watts - power) * duration / (ts - previous)
            observed += (power + end) * duration / 7200
            if ts >= start + HORIZON:
                yield baseline, trailing, observed
                start = None
        history.append((ts, watts))
        if start is None:
            start, observed = ts, 0.0
            baseline = watts * HORIZON / 3600
            recent = average(history, ts)
            trailing = None if recent is None else recent * HORIZON / 3600


def report(db, cutoff):
    results = list(windows(db, cutoff))
    print('Trailing five-minute mean versus persistence, 30-minute forecasts')
    for label, subset in [('All', results), ('After first 12 windows', results[WARMUP:])]:
        paired = [(a, b, y) for a, b, y in subset if b is not None]
        print(f'{label}: {len(paired)} matched of {len(subset)} complete windows')
        if paired:
            for index, name in enumerate(('Persistence', 'Trailing mean')):
                errors = [row[index] - row[2] for row in paired]
                print(f'  {name} MAE {mean(map(abs, errors)):.3f} Wh, bias {mean(errors):+.3f} Wh')
            wins = sum(abs(b-y) < abs(a-y) for a, b, y in paired)
            print(f'  Trailing mean closer in {wins}/{len(paired)} windows')
