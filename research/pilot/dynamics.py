"""Offline five-minute thermal forecasts evaluated on later battery sessions."""
from bisect import bisect_left
from math import isfinite
from statistics import mean

import thermal
import workload

HORIZON = 300


def examples(sessions, target):
    """Use non-overlapping windows with complete starting features and target."""
    examples = []
    for index, session in enumerate(sessions):
        timestamps = [row[0] for row in session]
        next_start = float('-inf')
        for row in session:
            ts = row[0]
            if ts < next_start:
                continue
            end = bisect_left(timestamps, ts + HORIZON)
            if end >= len(session) or timestamps[end] - (ts + HORIZON) > 15:
                continue
            # Omit GPU temperature as an input to CPU and battery models so
            # implausible GPU readings do not discard valid other temperatures.
            if target == 4:
                values = (row[1], row[2], row[4], session[end][4])
                if any(not isinstance(v, (int, float)) or not isfinite(v) for v in values):
                    continue
                if row[4] < 10 or session[end][4] < 10:
                    continue
                initial_index = 2
            else:
                values = (row[1], row[2], row[target], session[end][target])
                if any(not isinstance(v, (int, float)) or not isfinite(v) for v in values):
                    continue
                initial_index = 2
            examples.append((index, tuple(values[:-1]), values[-1], initial_index))
            next_start = timestamps[end]
    return examples


def evaluate(sessions, target):
    rows = examples(sessions, target)
    session_ids = sorted({row[0] for row in rows})
    split = len(session_ids) * 2 // 3
    training = set(session_ids[:split])
    train = [row for row in rows if row[0] in training]
    test = [row for row in rows if row[0] not in training]
    if not train or not test:
        return None
    model = workload.fit([(s, x, y) for s, x, y, _ in train])
    baseline = [x[i] - y for _, x, y, i in test]
    predicted = [model(x) - y for _, x, y, _ in test]
    return (len(train), len(test), len(training), len(session_ids)-len(training),
            mean(map(abs, baseline)), mean(map(abs, predicted)),
            mean(baseline), mean(predicted))


def report(db, cutoff):
    sessions = thermal.observations(db, cutoff)
    gpu_values = [row[4] for session in sessions for row in session
                  if isinstance(row[4], (int, float)) and isfinite(row[4])]
    bad = sum(value < 10 for value in gpu_values)
    print('Five-minute thermal forecast, later session holdout')
    print(f'GPU temperatures below 10 °C excluded: {bad}/{len(gpu_values)} readable samples')
    for label, target in [('CPU', 3), ('GPU', 4), ('Battery', 5)]:
        result = evaluate(sessions, target)
        if result is None:
            print(f'{label}: insufficient sessions')
            continue
        train, test, train_sessions, test_sessions, baseline, model, base_bias, bias = result
        print(f'{label}: train {train} windows / {train_sessions} sessions, '
              f'test {test} windows / {test_sessions} sessions')
        print(f'  Persistence MAE {baseline:.2f} °C, bias {base_bias:+.2f} °C')
        print(f'  Starting-temperature and workload model MAE {model:.2f} °C, bias {bias:+.2f} °C')
    print('Observational offline replay. Temperature persistence is the issuance reading.')
