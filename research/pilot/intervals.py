"""Retrospective prediction intervals calibrated only on earlier forecast errors."""
import math
from statistics import mean

import adaptive
from workload import windows


def intervals(scores, coverage):
    """Yield bounds based on earlier absolute errors, then update after outcome.

    The finite-sample order statistic is unavailable until enough errors exist.
    Forecasts and outcomes are already in chronological order.
    """
    if not 0 < coverage < 1:
        raise ValueError('coverage must be between 0 and 1')
    errors = []
    for session, actual, _, _, forecast in scores:
        rank = math.ceil((len(errors) + 1) * coverage)
        radius = sorted(errors)[rank - 1] if rank <= len(errors) else None
        yield session, actual, forecast, radius
        errors.append(abs(actual - forecast))


def report(db, cutoff):
    scores = list(adaptive.replay(windows(db, cutoff)))
    print('Sequential prediction intervals for 30-minute energy')
    for coverage in (0.8, 0.9):
        calibrated = [(session, actual, forecast, radius)
                      for session, actual, forecast, radius in intervals(scores, coverage)
                      if radius is not None]
        print(f'Nominal {coverage:.0%}: {len(calibrated)}/{len(scores)} evaluable windows', end='')
        if calibrated:
            contained = sum(abs(actual - forecast) <= radius
                            for _, actual, forecast, radius in calibrated)
            print(f', observed coverage {contained}/{len(calibrated)}, '
                  f'mean full width {mean(2 * radius for _, _, _, radius in calibrated):.3f} Wh, '
                  f'{len({s for s, _, _, _ in calibrated})} sessions')
        else:
            print()
    print('Bounds use only earlier adaptive forecast errors. The first forecasts have '
          'no finite interval because the sample is too small.')
    print('Windows within a session are dependent and historical errors may not represent '
          'future use. Nominal coverage is not a guarantee. These results are retrospective.')
