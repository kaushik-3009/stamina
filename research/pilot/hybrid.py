"""Offline hybrid storage simulation. Never writes to the source database."""
import json
from statistics import mean
import zlib

import adapt2
import hybrid_blocks
import hybrid_events
from hybrid_store import compact, decode_block, encode
import overhead
import workload
from contrasts import _rows


def measure(db, cutoff, strides=(3, 4, 6)):
    schedules = {k: overhead.schedule(db, cutoff, k) for k in strides}
    sizes = dict.fromkeys(strides, 0)
    original = events = count = 0
    records = []

    def flush():
        for stride, retained in schedules.items():
            rows = [full if ts in retained else light for ts, full, light in records]
            block = hybrid_blocks.pack(rows)
            if hybrid_blocks.unpack(block) != rows:
                raise ValueError('Detail block round trip failed')
            sizes[stride] += len(block)
        records.clear()

    for _, ts, _, _, _, _, blob in _rows(db, cutoff):
        if not records:
            writer = hybrid_events.Events()
            reader = hybrid_events.Events()
        raw = zlib.decompress(blob) if blob else b'null'
        detail = json.loads(raw) or {}
        event = writer.encode(detail)
        payload = encode([ts, event])
        if reader.decode(json.loads(payload)[1]) != hybrid_events.extract(detail):
            raise ValueError('Event reconstruction failed')
        events += event is not None
        original += len(blob or b'')
        count += 1
        # The shared event prefix updates the decoder even on full snapshots.
        prefix = payload + b'\n'
        records.append((ts, prefix + b'F' + raw, prefix + b'L' + encode(compact(detail))))
        if len(records) == 60:
            flush()
            if count % 3000 == 0:
                print(f'Checked {count} snapshots', flush=True)
    if records:
        flush()
    return original, events, schedules, sizes


def report(db, cutoff):
    original, events, policies, sizes = measure(db, cutoff)
    if not original:
        print('No detailed samples available')
        return
    reference = list(workload.windows(db, cutoff))
    print(f'Original detail payload {original/2**20:.2f} MiB, {events} event records including checkpoints')
    for stride, retained in policies.items():
        view = overhead.SparseDetails(db, retained)
        windows = list(workload.windows(view, cutoff))
        if windows != reference:
            raise ValueError('Forecast features or labels changed')
        scores = list(adapt2.replay(windows))
        error = mean(abs(row[1]-row[-1]) for row in scores) if scores else None
        print(f'Stride {stride}, {len(retained)} full snapshots, {sizes[stride]/2**20:.2f} MiB, '
              f'{1-sizes[stride]/original:.2%} saved, {len(windows)} identical windows, '
              f'{len(scores)} scores, MAE Wh {round(error, 4) if error is not None else None}')
