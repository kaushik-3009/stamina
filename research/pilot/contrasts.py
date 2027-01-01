"""Identify missing app visibility comparisons in locally saved battery sessions."""
from collections import Counter
import json
import math
import zlib


def _rows(db, cutoff):
    # Each query completes before processing, keeping live database read locks brief.
    cursor = 0
    while cursor < cutoff:
        rows = db.execute(
            """SELECT s.rowid, s.ts, s.watts, s.ac, s.charging, s.payload, d.json_zlib
               FROM samples s LEFT JOIN details d ON d.ts = s.ts
               WHERE s.rowid > ? AND s.rowid <= ? ORDER BY s.rowid LIMIT 64""",
            (cursor, cutoff),
        ).fetchall()
        if not rows:
            return
        cursor = rows[-1][0]
        yield from rows


def _visible(blob):
    if not blob:
        return None
    try:
        probe = json.loads(zlib.decompress(blob)).get("probe") or {}
        processes = probe.get("processes") or []
        windows = probe.get("windows") or []
        apps = {p["pid"]: p["bundleId"] for p in processes if p.get("bundleId")}
        if not windows or not apps:
            return None
        # An unmatched surface can hide an app, so its absence is not evidence.
        if any(w.get("pid") not in apps for w in windows):
            return None
        visible = {
            apps[w["pid"]] for w in windows
            if w.get("width", 0) > 0 and w.get("height", 0) > 0
        }
        if not visible:
            return None
        env = probe.get("environment") or {}
        displays = env.get("displays") or []
        context = None
        if len(displays) == 1 and displays[0].get("internal") and not displays[0].get("asleep"):
            brightness = displays[0].get("brightness")
            if brightness is not None and env.get("idleSeconds", 60) < 60:
                context = (round(brightness * 20), env.get("lowPowerMode"))
        return visible, apps.get(probe.get("focusPid")), context
    except (ValueError, TypeError, KeyError, zlib.error):
        return None


def report(db, cutoff):
    """Print aggregate coverage and a proposed experiment for this fixed cutoff."""
    # A session ends on a power transition or a gap. Counts are session-level,
    # while duration counts only adjacent eligible observations of the same state.
    sessions = []
    session = None
    previous_watts = None
    last_ts = None
    last_visible = None
    for _, ts, watts, ac, charging, payload, blob in _rows(db, cutoff):
        try:
            power = json.loads(payload)
        except (ValueError, TypeError):
            power = {}
        eligible = (
            power.get("powerMode") == "battery-only" and ac == 0 and charging == 0
            and isinstance(watts, (int, float)) and math.isfinite(watts) and watts >= 0
        )
        if not eligible:
            session = last_ts = last_visible = None
            continue
        if session is None or last_ts is None or not 0 < ts - last_ts <= 30:
            session = {"intervals": [], "focus": Counter(),
                       "covered_seconds": 0.0}
            sessions.append(session)
            last_visible = None
        observed = _visible(blob)
        if observed and last_visible and 0 < ts - last_ts <= 30:
            seconds = ts - last_ts
            # State must agree at both ends. This leaves transitions unassigned.
            session["intervals"].append((last_visible, observed, seconds,
                                         (previous_watts + watts) / 2))
            if observed[1] and observed[1] == last_visible[1]:
                session["focus"][observed[1]] += seconds
            session["covered_seconds"] += seconds
        last_ts, last_visible = ts, observed
        previous_watts = watts

    durations = Counter()
    for session in sessions:
        durations.update(session["focus"])
    print("\nApp comparison coverage")
    print(f"Battery sessions with eligible readings: {len(sessions)}")
    print(f"Window-linked time: {sum(s['covered_seconds'] for s in sessions) / 60:.1f} minutes")
    if len(durations) < 2:
        print("Insufficient foreground coverage to propose an app pair.")
        return
    first, second = [app for app, _ in durations.most_common(2)]
    print(f"Most foreground time: {first}, {second}")
    print("Durations are time with an on-screen window, including potentially covered windows.")
    print("Session counts can overlap because an app can appear and disappear within one battery session.")
    categories = Counter()
    seconds = Counter()
    matched = []
    for s in sessions:
        groups = {}

        stable = Counter()
        for left, right, duration, watts in s["intervals"]:
            before, after = left[0], right[0]
            if (left[1:] == right[1:] and left[2] is not None and left[1] in (first, second)
                    and {first, second} <= before & after):
                group = groups.setdefault(left[2], Counter())
                group[left[1]] += duration
                group[(left[1], "energy")] += duration * watts
            state = (first in before, second in before)
            if state == (first in after, second in after):
                stable[state] += duration
        for group in groups.values():
            weight = min(group[first], group[second])
            if weight >= 60:
                matched.append((weight, group[(first, "energy")] / group[first],
                                group[(second, "energy")] / group[second]))
        for state, label in [((False, False), "neither"), ((True, False), "first only"),
                             ((False, True), "second only"), ((True, True), "both")]:
            value = stable[state]
            if value >= 30:
                categories[label] += 1
            seconds[label] += value
    for label in ("neither", "first only", "second only", "both"):
        print(f"  {label}: {seconds[label] / 60:.1f} minutes, "
              f"{categories[label]} sessions with at least 30 seconds")
    if matched:
        total = sum(row[0] for row in matched)
        print(f"Both visible, matched by session, brightness and low power mode. "
              f"{len(matched)} groups, {total/60:.1f} balanced minutes per app.")
        for index, app in enumerate((first, second), 1):
            power = sum(row[0] * row[index] for row in matched) / total
            print(f"  Whole Mac with {app} in front averaged {power:.2f} W")
    else:
        print("No matched groups with at least a minute per foreground app.")
    print("Suggested comparison: neither app, each app alone, and both together.")
    print("Randomize condition order across at least five matched repetitions. Hold brightness, "
          "content, audio, thermal starting state and other workloads as steady as practical.")
    print("Record actual battery power and test conditions. Foreground and visible windows do "
          "not measure individual app watts, and correlation does not establish causation.")
    print("Treat this as a coverage heuristic. Session counts are not independent randomized trials.")
