"""Session consistency and sensitivity of foreground comparisons to background CPU work."""
from collections import Counter, defaultdict
import json
import math
from statistics import mean, median
import zlib

from attribution import changes, identities
from contrasts import _rows


def observations(db, cutoff):
    previous = None
    session = 0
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
            if context and context == prior and app in cycles:
                shared = cycles[None] / dt
                background = (sum(cycles.values()) - cycles[app]) / dt
                samples[app].append((session, context, cycles[app] / dt,
                                     background, shared, (power + watts) / 2, dt))
        previous = (ts, watts, current, context) if current else None
    return samples


def differences(rows, background_mode):
    """Keep the activity split fixed while changing which background work is matched."""
    threshold = median(row[2] for row in rows)
    groups = defaultdict(Counter)
    for session, context, rate, background, shared, watts, dt in rows:
        if background_mode == 'known':
            background -= shared
        band = None if background_mode == 'none' else int(math.log2(1 + background / 1e8))
        group = groups[session, context, band]
        high = rate > threshold
        group[high] += dt
        group[high, 'energy'] += watts * dt
    sessions = defaultdict(Counter)
    for (session, _, _), group in groups.items():
        duration = min(group[False], group[True])
        if duration < 60:
            continue
        delta = group[True, 'energy'] / group[True] - group[False, 'energy'] / group[False]
        sessions[session]['weight'] += duration
        sessions[session]['difference'] += duration * delta
    return {s: (g['weight'], g['difference'] / g['weight']) for s, g in sessions.items()}


def report(db, cutoff):
    print('Session sensitivity of high minus low foreground CPU activity, whole-Mac watts')
    samples = observations(db, cutoff)
    for app in sorted(samples, key=lambda a: -len(samples[a]))[:5]:
        print(app)
        for label, mode in [('All observed background', 'all'), ('Known owners only', 'known'),
                            ('No background matching', 'none')]:
            sessions = differences(samples[app], mode)
            if not sessions:
                print(f'  {label}: insufficient matched time')
                continue
            duration = sum(t for t, _ in sessions.values())
            weighted = sum(t * d for t, d in sessions.values()) / duration
            values = [d for _, d in sessions.values()]
            print(f'  {label}: {len(values)} sessions, {duration/60:.1f} matched min per side, '
                  f'weighted {weighted:+.2f} W, equal-session {mean(values):+.2f} W, '
                  f'{sum(d > 0 for d in values)} positive, {sum(d < 0 for d in values)} negative')
            if mode == 'all' and len(values) > 1:
                print('  Session differences (W):', ', '.join(f'{d:+.2f}' for d in values))
    print('The matching rules change which intervals qualify. Unobserved CPU work and shared '
          'services can still affect total draw. These differences are not individual app watts.')
