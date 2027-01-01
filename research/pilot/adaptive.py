"""Chronological session replay of a blend that responds to realized errors."""
from itertools import groupby
from statistics import mean

from workload import HORIZON, fit, windows

# Match the original four-session training period. Refitting uses only closed sessions.
WARMUP_SESSIONS = 4


def replay(rows):
    """Yield realized energy and predictions in Wh for complete, comparable windows."""
    training = []
    completed_sessions = 0
    for session, group in groupby(rows, key=lambda row: row[0]):
        current = [row for row in group if row[1] is not None]
        if not current:
            continue
        if completed_sessions >= WARMUP_SESSIONS:
            predict = fit(training)
            # Start with equal weights. A 0.1 Wh prior keeps the ratio defined
            # when a predictor is exact. Reset when the power session changes.
            persistence_loss = ridge_loss = 0.1
            for _, features, actual in current:
                persistence = features[0] * HORIZON / 3600
                ridge = predict(features)
                weight = ridge_loss / (persistence_loss + ridge_loss)
                blend = weight * persistence + (1 - weight) * ridge
                yield session, actual, persistence, ridge, blend
                persistence_loss += abs(persistence - actual)
                ridge_loss += abs(ridge - actual)
        training.extend(current)
        completed_sessions += 1


def report(db, cutoff):
    scores = list(replay(windows(db, cutoff)))
    print('Walk-forward 30-minute forecasts with four initial training sessions')
    if not scores:
        print('No eligible evaluation windows.')
        return
    groups = [(str(session), list(group)) for session, group in groupby(scores, key=lambda row: row[0])]
    for label, subset in groups + [('All', scores)]:
        print(f'{label}: {len(subset)} windows, actual mean {mean(row[1] for row in subset):.3f} Wh')
        fixed = mean(abs((r[2]+r[3])/2-r[1]) for r in subset)
        print(f'  Fixed equal blend MAE {fixed:.3f} Wh')
        for index, name in enumerate(('Persistence', 'Ridge', 'Adaptive blend'), 2):
            errors = [row[index] - row[1] for row in subset]
            print(f'  {name} MAE {mean(map(abs, errors)):.3f} Wh, bias {mean(errors):+.3f} Wh')
    print('Ridge refits between sessions. The blend updates after each completed window.')
