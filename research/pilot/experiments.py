"""Replay a fixed prefix of the append-only pilot. Output contains private app IDs."""
import argparse
from collections import Counter
from contextlib import closing
import json
import math
import sqlite3
import zlib

import adapt2
import gpu_quality
import intervals
import overhead
import adaptive
import app_sensitivity
import dynamics
import regimes
import attribution
import thermal
import workload
import contrasts
import forecast
import gauge
import pilot
import rolling


def audit(db, cutoff):
    counts = Counter()
    seconds = energy = capacity_wh = 0
    previous = None
    gaps = []
    for _, ts, watts, ac, charging, payload, blob in contrasts._rows(db, cutoff):
        data = json.loads(payload)
        mode = data.get('powerMode', 'unknown')
        counts[mode] += 1
        if previous and ts - previous[0] > 30:
            gaps.append(ts - previous[0])
        eligible = (mode == 'battery-only' and ac == charging == 0 and
                    watts is not None and math.isfinite(watts) and watts >= 0)
        capacity = data.get('RemainingCapacity')
        voltage = data.get('Voltage')
        if eligible:
            counts['eligible'] += 1
            probe = (json.loads(zlib.decompress(blob)).get('probe') or {}) if blob else {}
            focus = probe.get('focusPid')
            linked = any(r.get('bundleId') and r.get('pid') == focus
                         for r in probe.get('processes') or [])
            temps = probe.get('temperatures') or {}
            counts['linked with temperatures'] += linked and temps.get('status') == 'ok'
        if eligible and previous and previous[1]:
            last, _, power, charge, mv = previous
            if 0 < ts - last <= 30 and None not in (capacity, voltage, charge, mv):
                seconds += ts - last
                energy += (ts - last) * (power + watts) / 7200
                capacity_wh += (charge - capacity) * (mv + voltage) / 2e6
        previous = ts, eligible, watts, capacity, voltage
    print('Fixed sample cutoff', cutoff)
    print('Sample counts', dict(counts))
    print(f'Gaps over 30 seconds {len(gaps)}, total {sum(gaps)/3600:.2f} h')
    print(f'Matched unplugged intervals {seconds/3600:.2f} h, integrated {energy:.2f} Wh, '
          f'capacity change at interval voltage {capacity_wh:.2f} Wh')
    print('Both measurements come from the same battery gauge.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cutoff', type=int)
    parser.add_argument('--follow-up', action='store_true', help='Run only the four follow-up analyses')
    parser.add_argument('--efficiency', action='store_true', help='Replay adaptation, intervals, GPU quality and collection costs')
    parser.add_argument('--hybrid', action='store_true', help='Test combined sparse counters, events and lossless blocks')
    args = parser.parse_args()
    if sum((args.efficiency, args.follow_up, args.hybrid)) > 1:
        parser.error('Select one experiment suite')
    with closing(sqlite3.connect(pilot.DB.as_uri() + '?mode=ro', uri=True)) as db:
        latest = db.execute('SELECT max(rowid) FROM samples').fetchone()[0]
        cutoff = latest if args.cutoff is None else args.cutoff
        if not latest or not 1 <= cutoff <= latest:
            parser.error('Choose a stored sample number')
        if args.hybrid:
            import hybrid
            hybrid.report(db, cutoff)
            return
        if args.efficiency:
            print('Fixed sample cutoff', cutoff)
            for module in (adapt2, intervals, gpu_quality, overhead):
                module.report(db, cutoff)
            overhead.compression_trial(db, cutoff)
            return
        if args.follow_up:
            print('Fixed sample cutoff', cutoff)
            for module in (regimes, adaptive, dynamics, app_sensitivity):
                module.report(db, cutoff)
            return
        audit(db, cutoff)
        gauge.report(db, cutoff)
        forecast.report(db, cutoff)
        rolling.report(db, cutoff)
        contrasts.report(db, cutoff)
        workload.report(db, cutoff)
        thermal.report(db, cutoff)
        attribution.report(db, cutoff)


if __name__ == '__main__':
    main()
