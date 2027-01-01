"""Session-aware forecast replay using opening errors from earlier sessions."""
from itertools import groupby
from statistics import mean

import adaptive
import workload


def opening_losses(rows):
    """Score opening forecasts using only sessions closed before each opening."""
    history = []
    errors = []
    for _, group in groupby(rows, key=lambda row: row[0]):
        current = [row for row in group if row[1] is not None]
        if not current:
            continue
        if history:
            _, features, actual = current[0]
            errors.append((abs(features[0] * workload.HORIZON / 3600 - actual),
                           abs(workload.fit(history)(features) - actual)))
        history.extend(current)
        if len(errors) == adaptive.WARMUP_SESSIONS - 1:
            break
    return errors


def replay(rows):
    """Use prior opening errors once, then learn from this session's outcomes."""
    rows = list(rows)
    prior = opening_losses(rows)
    for _, group in groupby(adaptive.replay(rows), key=lambda row: row[0]):
        losses = [0.1 + mean(values) for values in zip(*prior)]
        for index, (session, actual, power, ridge, blend) in enumerate(group):
            weight = losses[1] / sum(losses)
            candidate = weight * power + (1 - weight) * ridge
            yield session, actual, power, ridge, blend, candidate
            if index == 0:
                losses = [0.1, 0.1]
                prior.append((abs(power - actual), abs(ridge - actual)))
            losses[0] += abs(power - actual)
            losses[1] += abs(ridge - actual)


def report(db, cutoff):
    scores = list(replay(workload.windows(db, cutoff)))
    groups = [list(group) for _, group in groupby(scores, key=lambda row: row[0])]
    print(f'Opening-error adaptation, {len(scores)} windows across {len(groups)} sessions')
    if not groups:
        return
    for index, label in enumerate(('Current draw', 'Ridge', 'Adaptive blend', 'Opening-error blend'), 2):
        errors = [abs(row[index] - row[1]) for row in scores]
        session_errors = [mean(abs(row[index] - row[1]) for row in group) for group in groups]
        print(f'{label} MAE {mean(errors):.3f} Wh, session-balanced {mean(session_errors):.3f} Wh, '
              f'opening {mean(abs(g[0][index] - g[0][1]) for g in groups):.3f} Wh')
    print('Opening weights use previous session starts only. Later windows use realized errors within the session.')
