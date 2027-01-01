"""Replay sparse detail collection while keeping battery readings at full cadence."""
from collections import Counter
import json
import math
from statistics import mean
import zlib

import adaptive
from contrasts import _rows
import workload


def schedule(db, cutoff, stride):
    """Use only the current and earlier readings. Keep forecast input pairs."""
    retained = set()
    start = previous = None
    for index, (ts, watts, ac, charging, payload) in enumerate(db.execute(
            'SELECT ts, watts, ac, charging, payload FROM samples WHERE rowid<=? ORDER BY rowid',
            (cutoff,))):
        valid = (ac == charging == 0 and watts is not None and math.isfinite(watts)
                 and watts >= 0 and json.loads(payload).get('powerMode') == 'battery-only')
        if not valid or previous is None or not 0 < ts - previous <= 30:
            start = None
        if index % stride == 0 or previous is None or not 0 < ts - previous <= 30:
            retained.add(ts)
        if valid:
            if start is None or ts - start >= workload.HORIZON:
                start = ts
                retained.add(ts)
            elif ts - start >= workload.HORIZON - 30:
                retained.add(ts)
        previous = ts
    return retained


class SparseDetails:
    """Restrict the workload reader to the snapshots retained by the policy."""
    def __init__(self, db, retained):
        self.db = db
        self.retained = retained

    def execute(self, query, args):
        if 'FROM details' in query and args[0] not in self.retained:
            return self.db.execute('SELECT NULL WHERE 0')
        return self.db.execute(query, args)


def report(db, cutoff):
    policies = {n: schedule(db, cutoff, n) for n in (1, 2, 3, 6, 12)}
    sizes = Counter()
    episodes = Counter()
    seen = set()
    previous = focus = None
    jobs = {}
    cpu = elapsed = 0
    last_cost = None
    for _, ts, _, _, _, _, blob in _rows(db, cutoff):
        if not blob:
            previous = None
            continue
        data = json.loads(zlib.decompress(blob))
        probe = data.get('probe') or {}
        current = probe.get('focusPid')
        if previous is None or not 0 < ts - previous <= 30 or focus != current:
            seen.clear()
        focus, previous = current, ts
        mask = 0
        for stride, times in policies.items():
            if ts in times:
                sizes[stride] += len(blob)
                mask |= 1 << stride
                if current and stride not in seen:
                    episodes[stride] += 1
                    seen.add(stride)
        for row in probe.get('processes') or []:
            if 'startTicks' in row:
                key = (row['pid'], row['startTicks'])
                count, flags = jobs.get(key, (0, 0))
                jobs[key] = count+1, flags | mask
        if 'children_cpu_s' in data:
            cost = data['collector_cpu_s'] + data['children_cpu_s']
            if last_cost:
                t, pid, before = last_cost
                if pid == data['collector_pid'] and 0 < ts-t <= 30 and cost >= before:
                    cpu += cost-before
                    elapsed += ts-t
            last_cost = ts, data['collector_pid'], cost
    short = [flags for count, flags in jobs.values() if count <= 3]
    reference = list(workload.windows(db, cutoff))
    print('Full-rate battery with sparse detail and forecast bursts')
    if elapsed:
        print(f'Observed collector plus children {100*cpu/elapsed:.2f}% of one core')
    print(f'{episodes[1]} focus episodes, {len(short)} process identities seen in 1–3 samples')
    for stride, retained in policies.items():
        windows = list(workload.windows(SparseDetails(db, retained), cutoff))
        scores = list(adaptive.replay(windows))
        error = mean(abs(r[1]-r[4]) for r in scores) if scores else None
        hits = sum(bool(flags & (1 << stride)) for flags in short)
        print(f'Every {stride} ticks plus bursts, {len(retained)} snapshots, '
              f'{sizes[stride]/2**20:.1f} MiB, detail saving {1-sizes[stride]/max(1,sizes[1]):.1%}, '
              f'focus captured {episodes[stride]/max(1,episodes[1]):.1%}, '
              f'short processes captured {hits/max(1,len(short)):.1%}, '
              f'identical window inputs and outcomes {windows == reference}, '
              f'{len(scores)} scores, MAE Wh {round(error,4) if error is not None else None}')


def compression_trial(db, cutoff):
    """Sample one block of 30 records per 600. Preserve exact JSON bytes."""
    try:
        from compression import zstd
    except ImportError:
        print('Optional lossless block trial requires Python 3.14 with zstd.')
        return
    from time import process_time
    count = original = packed = 0
    cpu = 0
    for first in range(1, cutoff+1, 600):
        rows = db.execute("""SELECT d.json_zlib FROM samples s JOIN details d USING(ts)
                             WHERE s.rowid BETWEEN ? AND ? ORDER BY s.rowid""",
                          (first, min(first+29, cutoff))).fetchall()
        if not rows:
            continue
        raw = [zlib.decompress(blob) for blob, in rows]
        block = b''.join(len(item).to_bytes(4, 'big') + item for item in raw)
        start = process_time()
        encoded = zstd.compress(block, level=1)
        cpu += process_time()-start
        if zstd.decompress(encoded) != block:
            raise ValueError('Lossless round trip failed')
        count += len(rows)
        original += sum(len(blob) for blob, in rows)
        packed += len(encoded)
    if original:
        print(f'Lossless Zstd trial {count} details, {original} to {packed} bytes, '
              f'{1-packed/original:.1%} saved, encode CPU {1000*cpu/count:.2f} ms/record')
