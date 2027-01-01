#!/usr/bin/env python3
"""Read-only summary of a three-day battery sampling pilot."""
import datetime as dt
from contextlib import closing
from collections import Counter
from browsers import BUNDLES
import sqlite3, json, zlib
import sys
from pathlib import Path
from urllib.parse import quote


def speaker_state(audio):
    if not audio or not audio.get('outputs'):
        return 'unknown'
    speakers = [o for o in audio['outputs'] if o['route'] == 'builtInSpeakers']
    if any(o.get('outputPids') for o in speakers):
        return 'active'
    if not speakers or not audio.get('processCoverage'):
        return 'unknown'
    return 'idle'


def mode(r):
    return r[6] if len(r)>6 else 'battery-unverified'

def battery_runs(rows):
    run = []
    for r in rows:
        eligible = mode(r) in ('battery-only','adapter-cut','battery-unverified') and r[3] == 0 and r[4] == 0 and r[1] is not None
        if run and (not eligible or mode(r) != mode(run[-1]) or r[0] - run[-1][0] > 30):
            yield run
            run = []
        if eligible:
            run.append(r)
    if run:
        yield run


def energy(rows):
    wh = seconds = gaps = 0
    for a, b in zip(rows, rows[1:]):
        delta = b[0] - a[0]
        if a[3] == 0 and b[3] == 0:
            if 0 < delta <= 30 and mode(a) == mode(b) and valid_draw(a) and valid_draw(b):
                wh += (a[2] + b[2]) / 2 * delta / 3600
                seconds += delta
            else:
                gaps += 1
    return wh, seconds, gaps


def observations(db, discharge=False):
    condition = ("WHERE ac=0 AND charging=0 AND watts>0 AND "
                 "json_extract(payload,'$.powerMode')='battery-only'") if discharge else ''
    if db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='hybrid_blocks'").fetchone():
        import hybrid_store
        eligible = {t for t, in db.execute('SELECT ts FROM samples ' + condition)}
        for ts, detail, _ in hybrid_store.read(db):
            if ts in eligible:
                yield ts, detail
    else:
        for ts, blob in db.execute('SELECT ts,json_zlib FROM samples LEFT JOIN details USING(ts) '
                                   + condition + ' ORDER BY ts'):
            if blob or not discharge:
                yield ts, json.loads(zlib.decompress(blob)) if blob else {}


def health(path):
    """Stream saved observations without printing any process or window identities."""
    uri = 'file:' + quote(str(Path(path).resolve())) + '?mode=ro'
    total = probes = windows = focus = processes = counters = linked = surfaces = 0
    cpu = seconds = peak = child_peak = 0
    audio = dict(active=0, idle=0, unknown=0)
    browser_status = {}
    coverage = dict(cpuTemp=0, gpuTemp=0, gpu=0, gpuClients=0, brightness=0, network=0, ram=0, swap=0, pressure=0, chrome=0)
    previous = None
    with closing(sqlite3.connect(uri, uri=True)) as db:
        for ts, d in observations(db):
            total += 1
            probe = d.get('probe') or {}
            temps = probe.get('temperatures') or {}
            for component in ('cpu','gpu'):
                coverage[component+'Temp'] += bool(temps.get(component,{}).get('sensorsC'))
            devices = probe.get('gpu') or []
            coverage['gpu'] += any('Device Utilization %' in g for g in devices)
            coverage['gpuClients'] += any(g.get('clientTimeNs') for g in devices)
            coverage['brightness'] += any('brightness' in x for x in probe.get('environment',{}).get('displays',[]))
            coverage['network'] += bool(d.get('nettop'))
            coverage['ram'] += bool(d.get('ram')) and 'physicalBytes' in probe.get('memory',{})
            coverage['swap'] += 'swapUsedBytes' in probe.get('memory',{})
            coverage['pressure'] += 'pressureLevel' in probe.get('memory',{})
            snapshots = d.get('browsers',{})
            if 'chrome' in d and d['chrome']['status']!='not-observed':
                snapshots['Chrome'] = d['chrome']
            for name,info in snapshots.items():
                browser_status.setdefault(name,Counter())[info['status']] += 1
            coverage['chrome'] += snapshots.get('Chrome',{}).get('status') == 'ok'
            audio[speaker_state(probe.get('audio'))] += 1
            rows = probe.get('processes') or []
            bounds = probe.get('windows') or []
            apps = {r['pid'] for r in rows if r.get('bundleId')}
            probes += bool(rows)
            windows += bool(bounds)
            focus += probe.get('focusPid') in apps
            processes += len(rows)
            counters += sum('startTicks' in r and 'userNs' in r and 'systemNs' in r for r in rows)
            surfaces += len(bounds)
            linked += sum(w['pid'] in apps and w['width'] > 0 and w['height'] > 0 for w in bounds)
            peak = max(peak, d.get('collector_peak_bytes', 0))
            child_peak = max(child_peak, d.get('child_peak_bytes', 0))
            if 'children_cpu_s' not in d:
                previous = None
                continue
            current = d['collector_cpu_s'] + d['children_cpu_s']
            if previous:
                last, pid, used = previous
                if pid == d['collector_pid'] and 0 < ts-last <= 30 and current >= used:
                    cpu += current-used
                    seconds += ts-last
            previous = ts, d['collector_pid'], current
    print(f'Samples {total}, Swift processes {probes}, nonempty windows {windows}, focus matched {focus}')
    print(f'Process rows with start and CPU counters {counters}/{processes}, positive windows with bundle matches {linked}/{surfaces}')
    print(f"Built-in speaker output samples, active {audio['active']}, idle {audio['idle']}, unknown {audio['unknown']}")
    print('Samples with sensor data:', coverage)
    for name,counts in sorted(browser_status.items()):
        print(name,'tab samples',dict(counts))
    if seconds:
        print(f'Collector including children {100*cpu/seconds:.3f}% of one core over {seconds:.1f} s')
        print(f'Peak RSS in MiB, collector {peak/2**20:.1f}, largest child {child_peak/2**20:.1f}')
    print(f'Database {Path(path).stat().st_size/2**20:.2f} MiB')


def valid_draw(row):
    return mode(row) in ('battery-only','adapter-cut','battery-unverified') and row[3] == 0 and row[4] == 0 and row[2] is not None and row[2] >= 0


def main(path):
    uri = 'file:' + quote(str(Path(path).resolve())) + '?mode=ro'
    with closing(sqlite3.connect(uri, uri=True)) as db:
        duration = db.execute("SELECT value FROM meta WHERE key='duration'").fetchone()
        hours = int(duration[0]) // 3600 if duration else 72
        rows = []
        for *row, raw in db.execute('SELECT ts,pct,watts,ac,charging,temp,payload FROM samples ORDER BY ts'):
            data = json.loads(raw)
            legacy = 'battery-unverified' if row[3] == 0 else 'legacy-connected-or-unknown'
            rows.append((*row, data.get('powerMode',legacy), data.get('intervalSeconds',15),
                         data.get('SystemLoad'), data.get('SystemPowerIn')))
    if not rows:
        print('No samples. Collect three days before evaluating coverage.')
        return
    intervals = [b[0] - a[0] for a, b in zip(rows, rows[1:]) if b[0] > a[0]]
    start, end = rows[0][0], rows[-1][0]
    print(f'Samples: {len(rows)}, span: {(end-start)/3600:.2f} h, requested intervals (s): {sorted({r[7] for r in rows})}')
    print('Power modes (valid time excludes transitions and gaps)')
    for state in sorted({mode(r) for r in rows}):
        count = sum(mode(r)==state for r in rows)
        pairs = [(a,b) for a,b in zip(rows,rows[1:]) if mode(a)==mode(b)==state and 0<b[0]-a[0]<=30]
        seconds = sum(b[0]-a[0] for a,b in pairs)
        print(f'  {state}: {count} samples, {seconds/60:.1f} min', end='')
        for i,label in [(8,'system load'),(9,'power input')]:
            valid = [(a,b) for a,b in pairs if all(x[i] is not None and 0<=x[i]<500000 for x in (a,b))]
            duration = sum(b[0]-a[0] for a,b in valid)
            if duration:
                wh = sum((a[i]+b[i])*(b[0]-a[0])/7200000 for a,b in valid)
                print(f', {label} {wh:.3f} Wh over {duration:.0f}s', end='')
        print()
    print(f'Gaps >30 s: {sum(x > 30 for x in intervals)}; largest: {max(intervals, default=0)/60:.1f} min')
    print(f'{hours}-hour target span: {min(100,100*(end-start)/(hours*3600)):.1f}%')
    days = {}
    for row in rows:
        day = dt.datetime.fromtimestamp(row[0]).date().isoformat()
        days.setdefault(day, []).append(row)
    for day, rs in days.items():
        battery = [r for r in rs if r[3] == 0 and r[1] is not None]
        pct = [r[1] for r in battery]
        wh, valid_seconds, gaps = energy(rs)
        print(f'{day} local: {len(rs)} samples; battery range: {min(pct):.1f}–{max(pct):.1f}%' if pct else f'{day} local: {len(rs)} samples; no battery-source readings', end='')
        print(f'; integrated battery energy: {wh:.2f} Wh over {valid_seconds/3600:.2f} h; excluded battery intervals: {gaps}')
    print('Battery sessions at any charge level, local time')
    for run in battery_runs(rows):
        wh, seconds, _ = energy(run)
        first, last = run[0], run[-1]
        begin, finish = (dt.datetime.fromtimestamp(r[0]).isoformat(timespec='seconds') for r in (first, last))
        print(f'{mode(first)} | {begin} to {finish} | {first[1]:g}% → {last[1]:g}% | {len(run)} samples | {wh:.3f} Wh over {seconds:.0f} valid seconds')
    print('Daily totals exclude midnight crossings. Sessions span midnight. Energy uses adjacent nonnegative battery-source readings within one mode up to 30 seconds apart.')
    print('Next experiments, in measurement priority order')
    valid = sum(mode(r)=='battery-only' and valid_draw(r) and r[2]>0 for r in rows)
    if valid < 240:
        print('1. Verify signed pack current and collect an hour of unplugged use before tuning.')
    else:
        print('1. Repeat a matched workload at two brightness levels in alternating order. Record the settings separately.')
    counts = [0]*4
    browser_counts = Counter()
    speakers = dict(active=0, idle=0, unknown=0)
    with closing(sqlite3.connect(uri,uri=True)) as db:
        for _, detail in observations(db, discharge=True):
            d = detail.get('probe') or {}
            speakers[speaker_state(d.get('audio'))] += 1
            if not d.get('processes') or d.get('windows') is None: continue
            visible={w['pid'] for w in d['windows']}
            apps={p.get('bundleId') for p in d['processes'] if p['pid'] in visible}
            browser_counts.update(name for name,bundle in BUNDLES.items() if bundle in apps)
            counts[int('com.google.Chrome' in apps)+2*int('com.microsoft.VSCode' in apps)]+=1
    print('Verified battery-only positive discharge samples by built-in speaker output stream state (includes muted streams):', speakers)
    print('Battery-only samples with listed browser windows:',dict(browser_counts))
    print('Unplugged visible-window samples (neither, Chrome only, VS Code only, both):',counts)
    if not sum(counts):
        print('2. Verify window and bundle visibility before attempting app comparisons.')
    elif min(counts)<40:
        print('2. Underrepresented condition:', ['neither','Chrome only','VS Code only','both'][counts.index(min(counts))],'- repeat matched 10-minute blocks for all four conditions.')
    else:
        print('2. Compare fixed split-screen ratios and focus in randomized order.')
    print('These are coverage heuristics. Samples are correlated and do not establish causation.')

if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--health':
        health(sys.argv[2])
        sys.exit()
    if len(sys.argv) != 2:
        sys.exit('Usage: python3 review.py [--health] DATABASE')
    try:
        main(sys.argv[1])
    except (sqlite3.Error, OSError, ValueError) as exc:
        sys.exit(f'Unable to analyze database: {exc}')
