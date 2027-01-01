"""Compare battery gauge energy estimates for uninterrupted unplugged sessions."""
import json
import math


def report(db, cutoff):
    query = """SELECT ts, watts, ac, charging, payload FROM samples
               WHERE rowid <= ? ORDER BY rowid"""
    sessions = []
    previous = None
    current = None
    for ts, watts, ac, charging, raw in db.execute(query, (cutoff,)):
        data = json.loads(raw)
        eligible = (data.get('powerMode') == 'battery-only' and ac == charging == 0
                    and isinstance(watts, (int, float)) and math.isfinite(watts)
                    and watts >= 0)
        if not eligible or (previous and not 0 < ts - previous[0] <= 30):
            current = previous = None
        if not eligible:
            continue
        if current is None:
            current = dict(seconds=0, watts=0, capacity=0, battery=0, instant=0,
                           battery_seconds=0, instant_seconds=0, capacity_seconds=0)
            sessions.append(current)
        if previous:
            last_ts, last_watts, last_data = previous
            dt = ts - last_ts
            current['seconds'] += dt
            current['watts'] += (watts + last_watts) * dt / 7200
            for key, duration_key, calculate in (
                ('battery', 'battery_seconds', lambda d: -d['BatteryPower'] / 1000),
                ('instant', 'instant_seconds', lambda d: -d['InstantAmperage'] * d['Voltage'] / 1e6),
            ):
                try:
                    a, b = calculate(last_data), calculate(data)
                    if not all(math.isfinite(x) for x in (a, b)):
                        continue
                    current[key] += (a + b) * dt / 7200
                    current[duration_key] += dt
                except (KeyError, TypeError):
                    pass
            try:
                a, b = last_data['RemainingCapacity'], data['RemainingCapacity']
                va, vb = last_data['Voltage'], data['Voltage']
                if all(math.isfinite(x) for x in (a, b, va, vb)):
                    current['capacity'] += (a - b) * (va + vb) / 2e6
                    current['capacity_seconds'] += dt
            except (KeyError, TypeError):
                pass
        previous = ts, watts, data

    print('Battery gauge comparison by uninterrupted session')
    for i, s in enumerate(sessions, 1):
        if s['seconds'] < 60:
            continue
        print(f"Session {i}: {s['seconds']/3600:.2f} h, average current {s['watts']:.2f} Wh, "
              f"instant current {s['instant']:.2f} Wh ({s['instant_seconds']/s['seconds']:.0%} coverage), "
              f"battery power {s['battery']:.2f} Wh ({s['battery_seconds']/s['seconds']:.0%} coverage), "
              f"capacity change {s['capacity']:.2f} Wh ({s['capacity_seconds']/s['seconds']:.0%} coverage)")
    print('Current-derived watts integrate voltage times current; BatteryPower uses its signed mW reading.')
    print('Capacity differences are quantized and may update on a different cadence. '
          'All figures come from the same battery gauge and are not independent validation.')
