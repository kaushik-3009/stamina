"""Offline deltas for observed app state. Use one encoder and decoder per stream."""
from copy import deepcopy


def extract(detail):
    """Retain ordered windows, browser status and PID identities, including unknowns."""
    probe = detail.get("probe") or {}
    rows = probe.get("processes")
    processes = None
    if rows is not None:
        parents = dict(detail.get("parents") or [])
        processes = {}
        for row in rows:
            pid = row["pid"]
            identity = {key: row[key] for key in ("pid", "startTicks", "name", "bundleId", "ppid")
                        if key in row}
            if pid in parents:
                identity["ppid"] = parents[pid]
            processes[str(pid)] = identity
    browsers = detail.get("browsers")
    if browsers is None and "chrome" in detail:
        browsers = {"Chrome": detail["chrome"]}
    return {"focusPid": probe.get("focusPid"), "windows": probe.get("windows"),
            "browsers": browsers, "processes": processes}


class Events:
    """Encode or decode a sequence. None repeats the preceding observation."""

    def __init__(self):
        self.state = {}

    def encode(self, detail):
        current = extract(detail)
        event = {}
        for key, value in current.items():
            if key not in self.state:
                event[key] = value
                continue
            previous = self.state[key]
            if previous == value:
                continue
            if key in ("processes", "browsers") and previous is not None and value is not None:
                # A null entry removes an identity. A replacement covers PID reuse.
                changes = {name: item for name, item in value.items()
                           if name not in previous or previous[name] != item}
                changes.update(dict.fromkeys(previous.keys() - value.keys()))
                event[key] = changes
            else:
                event[key] = value
        self.state = deepcopy(current)
        return deepcopy(event) or None

    def decode(self, event, *, snapshot=True):
        for key, value in (event or {}).items():
            if key in ("processes", "browsers") and self.state.get(key) is not None and value is not None:
                for name, item in value.items():
                    if item is None:
                        self.state[key].pop(name, None)
                    else:
                        self.state[key][name] = deepcopy(item)
            else:
                self.state[key] = deepcopy(value)
        if snapshot:
            return deepcopy(self.state)
