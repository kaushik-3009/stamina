"""Offline 30-minute energy replay using the pilot's positive discharge watts."""
from collections import Counter
import json
import math
from statistics import mean

HORIZON = 1800
WARMUP = 12


def windows(db, cutoff, excluded):
    """Start at the first eligible reading and interpolate only the final boundary."""
    query = """SELECT ts, watts, ac, charging, payload FROM samples
               WHERE rowid <= ? ORDER BY rowid"""
    start = previous = None
    for ts, watts, ac, charging, payload in db.execute(query, (cutoff,)):
        data = json.loads(payload)
        eligible = (data.get('powerMode') == 'battery-only' and ac == charging == 0
                    and watts is not None and math.isfinite(watts) and watts >= 0)
        if start is not None:
            delta = ts - previous[0]
            if not eligible or not 0 < delta <= 30:
                excluded['invalid or power change' if not eligible else 'gap or clock change'] += 1
                start = None
            else:
                duration = min(delta, start + HORIZON - previous[0])
                end_watts = previous[1] + (watts - previous[1]) * duration / delta
                observed += (previous[1] + end_watts) * duration / 7200
                if ts >= start + HORIZON:
                    yield baseline, observed
                    start = None
        if eligible and start is None:
            start, baseline, observed = ts, watts / 2, 0.0
        previous = ts, watts
    if start is not None:
        excluded['unfinished at cutoff'] += 1


def replay(pairs):
    """Freeze the correction after warmup for the chronological holdout."""
    factor = 1.0
    scores = []
    for index, (baseline, observed) in enumerate(pairs):
        scores.append((baseline - observed, baseline * factor - observed))
        if index < WARMUP and baseline >= 0.1:
            factor = min(1.2, max(0.8, 0.9 * factor + 0.1 * observed / baseline))
    return scores, factor


def report(db, cutoff):
    excluded = Counter()
    scores, factor = replay(windows(db, cutoff, excluded))
    print(f'30-minute persistence replay, {len(scores)} complete, exclusions {dict(excluded)}')
    print(f'Correction after {min(len(scores), WARMUP)} warmup windows {factor:.3f}')
    for label, subset in [('Warmup', scores[:WARMUP]), ('Frozen holdout', scores[WARMUP:])]:
        print(f'{label} windows {len(subset)}')
        if subset:
            for name, errors in zip(('Persistence', 'Corrected'), zip(*subset)):
                print(f'  {name} MAE {mean(map(abs, errors)):.3f} Wh, bias {mean(errors):+.3f} Wh')
