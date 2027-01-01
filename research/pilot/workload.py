"""Pilot-only workload forecast with a chronological session holdout."""
import json
import math
from statistics import mean, pstdev
import zlib

from attribution import identities, changes
from forecast import HORIZON


def features(blob, watts):
    if not blob:
        return None
    try:
        probe = json.loads(zlib.decompress(blob))['probe']
        env = probe['environment']
        displays = [d for d in env['displays'] if not d['asleep']]
        gpu = probe['gpu'][0]['Device Utilization %']
        temps = probe['temperatures']
        values = (watts, gpu, sum(d['brightness'] for d in displays if d['internal']),
                  len(displays), int(env['lowPowerMode']), min(env['idleSeconds'], 300),
                  probe['memory']['pressureLevel'], temps['cpu']['meanC'], temps['gpu']['meanC'])
        return values if all(math.isfinite(v) for v in values) else None
    except (ValueError, TypeError, KeyError, IndexError, zlib.error):
        return None


def activity(db, previous, ts, blob):
    # Session openers have no eligible previous observation.
    missing = (0., 0., 1.)
    if previous is None:
        return missing
    row = db.execute('SELECT json_zlib FROM details WHERE ts=?', (previous[0],)).fetchone()
    if not row or not row[0]:
        return missing
    old, new = [json.loads(zlib.decompress(b)) for b in (row[0], blob)]
    before, after = identities(old), identities(new)
    if not before or not after or not old.get('nettop') or not new.get('nettop'):
        return missing
    dt = ts - previous[0]
    traffic = 0
    for pid, _ in before.keys() & after.keys():
        a = old['nettop'].get(str(pid))
        b = new['nettop'].get(str(pid))
        if a and b:
            traffic += sum(y-x for x, y in zip(a,b) if y >= x)
    return math.log1p(sum(changes(before, after).values()) / dt), math.log1p(traffic / dt), 0.


def windows(db, cutoff):
    """Read in batches and sample workload only at forecast issuance."""
    query = """SELECT rowid,ts,watts,ac,charging,payload FROM samples
               WHERE rowid > ? AND rowid <= ? ORDER BY rowid LIMIT 256"""
    cursor = session = 0
    previous = start = None
    while cursor < cutoff:
        batch = db.execute(query, (cursor, cutoff)).fetchall()
        if not batch:
            break
        for cursor, ts, power, ac, charging, raw in batch:
            eligible = (json.loads(raw).get('powerMode') == 'battery-only'
                        and ac == charging == 0 and power is not None
                        and math.isfinite(power) and power >= 0)
            if not eligible or (previous and not 0 < ts - previous[0] <= 30):
                previous = start = None
            if not eligible:
                continue
            if previous is None:
                session += 1
            if start is not None:
                last, old = previous
                duration = min(ts - last, start + HORIZON - last)
                end = old + (power - old) * duration / (ts - last)
                energy += (old + end) * duration / 7200
                if ts >= start + HORIZON:
                    yield session, inputs, energy
                    start = None
            if start is None:
                start, energy = ts, 0
                row = db.execute('SELECT json_zlib FROM details WHERE ts=?', (ts,)).fetchone()
                inputs = features(row[0] if row else None, power)
                if inputs is not None:
                    inputs += activity(db, previous, ts, row[0])
            previous = ts, power


def fit(train):
    """Ridge regression with a fixed penalty of ten standardized observations."""
    columns = list(zip(*(x for _, x, _ in train)))
    centers = [mean(col) for col in columns]
    scales = [pstdev(col) or 1 for col in columns]

    def standardize(x):
        return [(v - c) / s for v, c, s in zip(x, centers, scales)]

    intercept = mean(y for _, _, y in train)
    rows = [standardize(x) for _, x, _ in train]
    residuals = [y - intercept for _, _, y in train]
    weights = [0.] * len(columns)
    # Coordinate descent with an unpenalized intercept.
    for _ in range(100):
        for j, column in enumerate(zip(*rows)):
            norm = sum(v*v for v in column)
            change = (sum(v*r for v, r in zip(column, residuals)) - 10*weights[j]) / (norm+10)
            weights[j] += change
            residuals = [r - change*v for r, v in zip(residuals, column)]

    def forecast(x):
        return max(0, intercept + sum(v*w for v, w in zip(standardize(x), weights)))
    return forecast


def report(db, cutoff):
    rows = list(windows(db, cutoff))
    sessions = sorted({s for s, _, _ in rows})
    split = len(sessions) * 2 // 3
    if not split:
        print('Insufficient sessions for a workload holdout')
        return
    training = set(sessions[:split])
    train = [row for row in rows if row[0] in training and row[1] is not None]
    test = [row for row in rows if row[0] not in training and row[1] is not None]
    print(f'Workload replay, {len(train)} training and {len(test)} test windows, '
          f'{len(rows)-len(train)-len(test)} missing inputs')
    if not train or not test:
        return
    predict = fit(train)
    basic = fit([(s, x[:-3], y) for s, x, y in train])
    typical = mean(y for _, _, y in train)
    for label, fn in [('Persistence', lambda x: x[0] * HORIZON / 3600),
                      ('Training mean', lambda x: typical), ('Workload', lambda x: basic(x[:-3])), ('With CPU and network', predict)]:
        errors = [fn(x) - actual for _, x, actual in test]
        print(f'{label} MAE {mean(map(abs, errors)):.3f} Wh, bias {mean(errors):+.3f} Wh')
    print(f'Test sessions {len(set(s for s, _, _ in test))}, training sessions {len(set(s for s, _, _ in train))}')
