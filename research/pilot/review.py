#!/usr/bin/env python3
"""Read-only summary of a three-day battery sampling pilot."""
import datetime as dt
import sqlite3, json, zlib
import sys
from pathlib import Path
from urllib.parse import quote


def main(path):
    uri = 'file:' + quote(str(Path(path).resolve())) + '?mode=ro'
    with sqlite3.connect(uri, uri=True) as db:
        rows = db.execute('SELECT ts, pct, watts, ac, charging, temp FROM samples ORDER BY ts').fetchall()
    if not rows:
        print('No samples. Collect three days before evaluating coverage.')
        return
    intervals = [b[0] - a[0] for a, b in zip(rows, rows[1:]) if b[0] > a[0]]
    start, end = rows[0][0], rows[-1][0]
    expected = int((end - start) / 15) + 1
    print(f'Samples: {len(rows)}; span: {(end-start)/3600:.1f} h; expected at 15 s: {expected}; observed/expected: {min(100,100*len(rows)/expected):.1f}%')
    print(f'Gaps >30 s: {sum(x > 30 for x in intervals)}; largest: {max(intervals, default=0)/60:.1f} min')
    print(f'Three-day target span: {min(100,100*(end-start)/(72*3600)):.1f}%')
    days = {}
    for row in rows:
        day = dt.datetime.fromtimestamp(row[0]).date().isoformat()
        days.setdefault(day, []).append(row)
    for day, rs in days.items():
        battery = [r for r in rs if r[3] == 0 and r[1] is not None]
        pct = [r[1] for r in battery]
        wh = 0.0
        valid_seconds = 0.0
        gaps = 0
        for a, b in zip(rs, rs[1:]):
            delta = b[0] - a[0]
            if a[3] == 0 and b[3] == 0:
                if 0 < delta <= 30 and a[2] is not None and b[2] is not None:
                    wh += (a[2] + b[2]) / 2 * delta / 3600
                    valid_seconds += delta
                else:
                    gaps += 1
        # A continuous observed battery run, tolerating short sampling intervals only.
        runs, current = [], []
        for r in rs:
            if r[3] == 0 and r[1] is not None and (not current or r[0] - current[-1][0] <= 30):
                current.append(r)
            else:
                if current: runs.append(current)
                current = [r] if r[3] == 0 and r[1] is not None else []
        if current: runs.append(current)
        completed = sum(any(a[1] >= 80 for a in run) and any(b[1] <= 30 and b[0] > a[0] for a in run if a[1] >= 80 for b in run) for run in runs)
        print(f'{day} local: {len(rs)} samples; battery range: {min(pct):.1f}–{max(pct):.1f}%' if pct else f'{day} local: {len(rs)} samples; no battery percentage readings', end='')
        print(f'; observed 80→30 runs: {completed}; integrated battery energy: {wh:.2f} Wh over {valid_seconds/3600:.2f} h; excluded battery intervals: {gaps}')
    print('Energy uses trapezoidal integration of signed watts for adjacent battery samples ≤30 s apart; gaps and day boundaries are excluded, so totals can be incomplete. Local days can split sessions.')
    print('Next experiments, in measurement priority order')
    valid = sum(r[3]==0 and r[2] is not None and r[2]>0 for r in rows)
    if valid < 240:
        print('1. Verify signed pack current and collect an hour of unplugged use before tuning.')
    else:
        print('1. Repeat a matched workload at two brightness levels in alternating order. Record the settings separately.')
    counts = [0]*4
    with sqlite3.connect(uri,uri=True) as db:
        for blob, in db.execute("SELECT json_zlib FROM details JOIN samples USING(ts) WHERE ac=0 AND watts>0"):
            d=json.loads(zlib.decompress(blob)).get('probe') or {}
            if not d.get('processes') or d.get('windows') is None: continue
            visible={w['pid'] for w in d['windows']}
            apps={p.get('bundleId') for p in d['processes'] if p['pid'] in visible}
            counts[int('com.google.Chrome' in apps)+2*int('com.microsoft.VSCode' in apps)]+=1
    print('Unplugged visible-window samples (neither, Chrome only, VS Code only, both):',counts)
    if not sum(counts):
        print('2. Verify window and bundle visibility before attempting app comparisons.')
    elif min(counts)<40:
        print('2. Underrepresented condition:', ['neither','Chrome only','VS Code only','both'][counts.index(min(counts))],'- repeat matched 10-minute blocks for all four conditions.')
    else:
        print('2. Compare fixed split-screen ratios and focus in randomized order.')
    print('These are coverage heuristics. Samples are correlated and do not establish causation.')

if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('Usage: python3 review.py DATABASE')
    try:
        main(sys.argv[1])
    except (sqlite3.Error, OSError, ValueError) as exc:
        sys.exit(f'Unable to analyze database: {exc}')
