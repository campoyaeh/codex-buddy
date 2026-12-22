"""One-way, local task transitions for the paired stack USB receiver."""
import hashlib
import json

from state_common import atomic_json, parse_timestamp


class StackChanAlerts:
    """Only publish fresh, still actionable transitions. No device I/O here."""

    def __init__(self, directory):
        self.path = directory / 'stackchan-alerts.json'
        self.last_tick = None
        self.previous = set()
        self.blocked = set()
        self.events = {}
        self.published = None

    def _flush(self):
        if self.published == self.events:
            return
        try:
            atomic_json(self.path, dict(version=1, events=list(self.events.values())))
        except OSError:
            # Never replay a failed publication on recovery. Try to revoke
            # any earlier snapshot (e.g. when out of space during dismissal).
            self.events = {}
            self.published = None
            try:
                self.path.unlink()
            except OSError:
                pass
        else:
            self.published = self.events

    def idle(self, now):
        self.last_tick = now
        if self.events:
            self.events = {k: e for k, e in self.events.items() if 0 <= now - e['at'] < 30}
        self._flush()

    def reset(self):
        self.last_tick = None
        self.events = {}
        self._flush()

    @staticmethod
    def _identity(entry, kind, stamp):
        # The old popup receiver uses SHA256(turn-id) for Codex completions.
        if entry['provider'] == 'codex' and kind == 'completed':
            key = entry['turn']
        else:
            parts = [entry['provider'], entry['id'], entry['turn'], kind]
            if kind == 'waiting':
                pending = entry.get('pending')
                parts.append(sorted(pending) if isinstance(pending, dict) and pending else stamp)
            key = json.dumps(parts, separators=(',', ':'))
        return hashlib.sha256(key.encode('utf-8', 'surrogatepass')).hexdigest()

    def update(self, now, tasks, entries, blocked, muted, stopped=()):
        # The first sample (also after a collector failure or sleep) is a
        # baseline. Never treat re-enabling a provider as new activity.
        baseline = self.last_tick is None or not 0 <= now - self.last_tick <= 8
        current, events = set(), {}
        for root in tasks:
            for task in (root, *root.get('subtasks', ())):
                entry = entries[task['id']]
                kind, provider = task['status'], task['provider']
                if not task.get('turn') or kind not in ('waiting', 'completed'):
                    continue
                if kind == 'completed' and task is not root:
                    continue
                key = (task['id'], task['turn'], kind)
                current.add(key)
                if (baseline or muted or task.get('stale') or task['id'] in stopped
                        or provider in blocked or provider in self.blocked):
                    continue
                if key in self.previous:
                    event = self.events.get(key)
                    if event and 0 <= now - event['at'] < 30:
                        events[key] = event
                    continue
                stamp = parse_timestamp(entry.get('activity') if provider == 'codex' else entry.get('updated'))
                if not stamp or not -5 <= now - stamp < 30:
                    continue
                event_id = self._identity(entry, kind, stamp)
                events[key] = dict(id=event_id, kind=kind, at=now)
        self.previous, self.blocked, self.last_tick = current, blocked, now
        # Tasks arrive waiting-first. Bound backlog even for mass updates.
        self.events = dict(list(events.items())[:32])
        self._flush()
