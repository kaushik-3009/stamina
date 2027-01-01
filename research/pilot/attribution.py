"""Compare whole-system power at different levels of foreground CPU activity."""
from collections import Counter, defaultdict
import json
import math
from statistics import median
import zlib

from contrasts import _rows


def identities(detail):
    probe = detail.get('probe') or {}
    rows = {p['pid']: p for p in probe.get('processes') or []}
    parents = dict(detail.get('parents') or [])
    result = {}
    for pid, row in rows.items():
        if not row.get('startTicks') or 'cycles' not in row:
            continue
        owner = pid
        seen = set()
        while owner in rows and owner not in seen and not rows[owner].get('bundleId'):
            seen.add(owner)
            owner = parents.get(owner)
        app = rows.get(owner, {}).get('bundleId')
        result[pid, row['startTicks']] = (app, int(row['cycles']))
    return result


def changes(old, new):
    counts = Counter()
    for key in old.keys() & new.keys():
        app, now = new[key]
        before_app, before = old[key]
        if now >= before:
            counts[app if app == before_app else None] += now - before
    return counts


def report(db, cutoff):
    session = 0
    previous = None
    totals = Counter()
    samples = defaultdict(list)
    for _, ts, watts, ac, charging, raw, blob in _rows(db, cutoff):
        if (not blob or ac != 0 or charging != 0 or watts is None or not math.isfinite(watts)
                or watts < 0 or json.loads(raw).get('powerMode') != 'battery-only'):
            previous = None
            continue
        detail = json.loads(zlib.decompress(blob))
        probe = detail.get('probe') or {}
        env = probe.get('environment') or {}
        displays = env.get('displays') or []
        gpu = probe.get('gpu') or []
        app = next((p.get('bundleId') for p in probe.get('processes') or []
                    if p['pid'] == probe.get('focusPid')), None)
        context = None
        if (app and len(displays) == 1 and displays[0].get('internal') and
                not displays[0].get('asleep') and displays[0].get('brightness') is not None
                and env.get('idleSeconds', 60) < 60 and len(gpu) == 1
                and gpu[0].get('Device Utilization %') is not None):
            context = (app, round(displays[0]['brightness'] * 20), env.get('lowPowerMode'),
                       int(gpu[0]['Device Utilization %'] // 10))
        current = identities(detail)
        if not previous or not 0 < ts - previous[0] <= 30 or not current:
            session += 1
        else:
            last, power, old, prior = previous
            dt = ts - last
            cycles = changes(old, current)
            totals.update(cycles)
            if context and context == prior and app in cycles:
                background = (sum(cycles.values()) - cycles[app]) / dt
                group = (session, context, int(math.log2(1 + background / 1e8)))
                samples[app].append((group, cycles[app] / dt, (power + watts) / 2, dt))
        previous = (ts, watts, current, context) if current else None

    print('Foreground CPU activity and whole-Mac power')
    total = sum(totals.values())
    if total:
        print(f'Unassigned share of observed CPU cycles {totals[None]/total:.1%}')
    for app in sorted(samples, key=lambda a: -len(samples[a]))[:5]:
        rows = samples[app]
        threshold = median(x[1] for x in rows)
        groups = defaultdict(Counter)
        for key, rate, power, dt in rows:
            high = rate > threshold
            groups[key][high] += dt
            groups[key][high, 'energy'] += power * dt
        pairs = [(key[0], min(g[False], g[True]), g[False, 'energy']/g[False],
                  g[True, 'energy']/g[True]) for key, g in groups.items()
                 if min(g[False], g[True]) >= 60]
        weight = sum(p[1] for p in pairs)
        if not weight:
            print(app, 'insufficient matched time')
            continue
        low, high = (sum(p[1]*p[i] for p in pairs)/weight for i in (2, 3))
        print(f'{app} | {len(set(p[0] for p in pairs))} sessions | {weight/60:.1f} balanced min/side | '
              f'low {low:.2f} W, high {high:.2f} W, difference {high-low:+.2f} W')
    print('Observed associations only. Shared costs and inaccessible processes remain in system power.')
