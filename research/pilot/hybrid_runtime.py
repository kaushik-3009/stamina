"""Live hybrid policy and bounded event delivery for the standalone pilot."""
import json
import math
import subprocess
import threading
from collections import deque

import hybrid_store


class Policy:
    def __init__(self):
        self.tick = 0
        self.last = None
        self.start = None

    def due(self, ts):
        return (self.tick % 4 == 0 or self.last is None or not 0 < ts-self.last <= 30
                or self.start is not None and ts-self.start >= 1770)

    def opener(self, ts, pack):
        return (self.eligible(pack) and (self.start is None or self.last is None
                or not 0 < ts-self.last <= 30 or ts-self.start >= 1800))

    @staticmethod
    def eligible(pack):
        return (pack[-1].get('powerMode') == 'battery-only' and pack[2] == pack[3] == 0
                and pack[1] is not None and math.isfinite(pack[1]) and pack[1] >= 0)

    def commit(self, ts, pack):
        if self.opener(ts, pack):
            self.start = ts
        elif not self.eligible(pack):
            self.start = None
        self.tick += 1
        self.last = ts


class Callbacks:
    def __init__(self, root):
        self.path = root/'events'
        self.child = None
        self.pending = deque()
        self.lock = threading.Lock()
        self.dropped = 0
        self.size = 0

    def push(self, event):
        size = len(json.dumps(event))
        with self.lock:
            if len(self.pending) >= 2048 or self.size + size > 512*1024:
                self.dropped += 1
                return
            self.pending.append(event)
            self.size += size

    def browser(self, name, ts, rows):
        self.push(dict(kind='tabs', browser=name, ts=ts, tabs=rows))

    def ensure(self):
        if self.child is not None and self.child.poll() is None:
            return
        if self.child is not None:
            self.child.stdin.close()
        try:
            self.child = subprocess.Popen([str(self.path)], stdin=subprocess.PIPE,
                                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            self.push(dict(kind='listenerUnavailable'))
            return
        threading.Thread(target=self.consume, args=(self.child,), daemon=True).start()

    def consume(self, child):
        with child.stdout:
            for line in child.stdout:
                try:
                    raw = json.loads(line)
                    if not isinstance(raw, dict) or not isinstance(raw.get('kind'), str):
                        continue
                    self.push({key: raw[key] for key in ('kind','ts','pid','axTrusted','x','y','width','height')
                               if key in raw})
                except ValueError:
                    continue

    def snapshot(self):
        with self.lock:
            events = list(self.pending)
            if self.dropped:
                events.append(dict(kind='overflow', count=self.dropped))
            return events

    def acknowledge(self, events):
        """Release only events included in the committed SQLite transaction."""
        with self.lock:
            for event in events:
                if event['kind'] == 'overflow':
                    self.dropped -= event['count']
                else:
                    self.size -= len(json.dumps(self.pending.popleft()))

    def close(self):
        if self.child is not None:
            self.child.stdin.close()
            try:
                self.child.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.child.kill()
                self.child.wait()


def build(root):
    for name in ('probe', 'events'):
        command = ['xcrun', 'swiftc', '-O']
        if name == 'probe':
            command += ['-import-objc-header', root/'sensors.h']
        subprocess.run(command + [root/(name+'.swift'), '-o', root/name], check=True, timeout=120)
