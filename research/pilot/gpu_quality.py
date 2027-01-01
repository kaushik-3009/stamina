"""Audit paired base M2 GPU temperatures in the saved study."""
from collections import Counter, defaultdict
import json
import math
from statistics import median
import zlib


def classify(temperatures):
    if temperatures.get('mapping') != 'base-m2-v1':
        return 'unmapped'
    sensors = (temperatures.get('gpu') or {}).get('sensorsC', {})
    values = [sensors.get(key) for key in ('Tg0f', 'Tg0n')]
    if not all(isinstance(v, (int, float)) and math.isfinite(v) for v in values):
        return 'incomplete'
    if all(abs(v - 4.608) < 0.0001 for v in values):
        return 'paired 4.608'
    if min(values) < 10:
        return 'other low'
    return 'ordinary'


def report(db, cutoff):
    counts = Counter()
    groups = defaultdict(list)
    modes = Counter()
    transitions = defaultdict(list)
    previous = None
    runs = []
    query = """SELECT s.ts, s.watts, s.payload, d.json_zlib
               FROM samples s LEFT JOIN details d USING(ts)
               WHERE s.rowid <= ? ORDER BY s.rowid"""
    for ts, watts, payload, blob in db.execute(query, (cutoff,)):
        probe = (json.loads(zlib.decompress(blob)).get('probe') or {}) if blob else {}
        temperatures = probe.get('temperatures') or {}
        state = classify(temperatures)
        counts[state] += 1
        if state not in ('ordinary', 'paired 4.608'):
            previous = None
            continue
        mode = json.loads(payload).get('powerMode')
        gpu = probe.get('gpu') or []
        utilization = gpu[0].get('Device Utilization %') if gpu else None
        cpu = (temperatures.get('cpu') or {}).get('meanC')
        temp = temperatures['gpu']['meanC']
        suspect = state == 'paired 4.608'
        if suspect:
            modes[mode] += 1
        groups[state].append((utilization, cpu, watts if mode == 'battery-only' else None))
        contiguous = previous and 0 < ts - previous[0] <= 30
        if contiguous and previous[1] != suspect:
            direction = 'entry' if suspect else 'exit'
            transitions[direction].append((temp - previous[2], ts - previous[0],
                                           previous[3] != mode))
        if suspect:
            if contiguous and previous[1]:
                runs[-1] += 1
            else:
                runs.append(1)
        previous = ts, suspect, temp, mode
    print('GPU temperature quality, paired base M2 sensor readings')
    print('Counts', dict(counts))
    print('Paired 4.608 °C by power mode', dict(modes))
    for state, rows in groups.items():
        print(state)
        for label, column in zip(('GPU utilization %', 'CPU °C', 'battery-only watts'), zip(*rows)):
            values = [v for v in column if v is not None and math.isfinite(v)]
            if values:
                print(f'  {label} median {median(values):.2f}, range {min(values):.2f} to '
                      f'{max(values):.2f}, n={len(values)}')
    if runs:
        print(f'Paired low runs {len(runs)}, longest {max(runs)} samples')
    for direction, changes in transitions.items():
        print(f'{direction}: {len(changes)} transitions, median GPU change '
              f'{median(c[0] for c in changes):+.2f} °C over median '
              f'{median(c[1] for c in changes):.1f} s, {sum(c[2] for c in changes)} power mode changes')
    print('Treat paired 4.608 °C as suspect and preserve the raw values. '
          'Use missing GPU temperature for analysis. Sensor state and encoding remain unverified.')
