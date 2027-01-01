"""Explain a frozen forecast split using only inputs available at issuance."""
from collections import Counter
from statistics import mean

import workload


def classify(x):
    if x[5] >= 60 and x[1] <= 5:
        return 'idle input, low GPU'
    if x[1] >= 20:
        return 'higher GPU'
    return 'other'


def diagnose(train, test):
    predict = workload.fit(train)
    centers = tuple(map(mean, zip(*(x for _, x, _ in train))))
    print(f'Training mean {mean(y for _, _, y in train):.3f} Wh')
    for label, group in [('training', train), ('evaluation', test)]:
        print(label, len(group), 'windows', len({s for s, _, _ in group}), 'sessions')
        print('Suspect GPU temperatures below 10 C', sum(x[8] < 10 for _, x, _ in group))
        counts = Counter(classify(x) for _, x, _ in group)
        for kind in sorted(counts):
            subset = [(x, y) for _, x, y in group if classify(x) == kind]
            print(f'  {kind}, {len(subset)} windows, observed {mean(y for x,y in subset):.3f} Wh')
    print(f'Mean predicted {mean(predict(x) for _,x,_ in test):.3f} Wh, '
          f'observed {mean(y for _,_,y in test):.3f} Wh')
    for label, indices in [('starting watts', (0,)), ('GPU load', (1,)), ('display and mode', (2,3,4)),
                           ('idle time', (5,)), ('pressure', (6,)), ('temperatures', (7,8)),
                           ('activity and availability', (9,10,11))]:
        isolated = list(centers)
        for i in indices:
            isolated[i] = mean(x[i] for _, x, _ in test)
        print(f'  {label} shift from training mean {predict(isolated)-predict(centers):+.3f} Wh')
    for label, remove in [('full', ()), ('without GPU temperature', (8,)), ('starting watts only', range(1,12))]:
        def select(x):
            return tuple(v for i,v in enumerate(x) if i not in remove)
        fitted = workload.fit([(s,select(x),y) for s,x,y in train])
        errors = [abs(fitted(select(x))-y) for _,x,y in test]
        print(f'{label} MAE {mean(errors):.3f} Wh')
    print(f'Persistence MAE {mean(abs(x[0]/2-y) for _,x,y in test):.3f} Wh')


def report(db, cutoff):
    rows = [r for r in workload.windows(db, cutoff) if r[1] is not None]
    sessions = sorted({r[0] for r in rows})
    if len(sessions) < 3:
        print('Insufficient sessions for regime comparison')
        return
    # Reproduce the original four-session fit. Reserve the last session for diagnosis.
    training = set(sessions[:min(4, len(sessions)-1)])
    train = [r for r in rows if r[0] in training]
    for name, chosen in [('Earlier holdout', set(sessions[:-1])-training), ('Last session', {sessions[-1]})]:
        if chosen:
            print(name)
            diagnose(train, [r for r in rows if r[0] in chosen])
