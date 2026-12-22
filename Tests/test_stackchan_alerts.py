"""Isolated task-to-device contract tests. No port or real user data."""
import hashlib
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parents[1] / 'Sources'))
import providers
from stackchan_alerts import StackChanAlerts
from state_common import atomic_json
import task_bridge
from task_monitor import Monitor


class StackChanTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.data = self.home / 'panel'
        self.path = self.data / 'stackchan-alerts.json'
        self.monitor = providers.UnifiedMonitor(self.data, home=self.home)

    def events(self, *kinds):
        value = json.loads(self.path.read_text())
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(set(value), {'version', 'events'})
        self.assertEqual(value['version'], 1)
        self.assertEqual([e['kind'] for e in value['events']], list(kinds))
        for event in value['events']:
            self.assertEqual(set(event), {'id', 'kind', 'at'})
            self.assertRegex(event['id'], '^[a-f0-9]{64}$')
        return [e['id'] for e in value['events']]

    def hook(self, event, session='private', **payload):
        result = task_bridge.receive('claude', event, dict(session_id=session, **payload), self.data)
        self.monitor.tick()
        return result

    def test_hook_transitions_and_restart(self):
        self.hook('UserPromptSubmit', prompt='sensitive')
        self.events()
        self.hook('PreToolUse', tool_name='AskUserQuestion', tool_use_id='question-1')
        first = self.events('waiting')
        stat = self.path.stat()
        self.hook('PostToolUse', tool_name='Other')
        self.assertEqual(self.path.stat().st_ino, stat.st_ino)
        self.hook('PostToolUse', tool_name='AskUserQuestion', tool_use_id='question-1')
        self.events()
        self.hook('Elicitation', elicitation_id='second')
        second = self.events('waiting')
        self.assertNotEqual(first, second)
        self.hook('ElicitationResult', elicitation_id='second')
        self.events()
        done = self.hook('Stop')
        self.assertNotIn(self.events('completed'), (first, second))
        self.assertNotIn('private', self.path.read_text())
        self.assertNotIn('sensitive', self.path.read_text())
        self.monitor = providers.UnifiedMonitor(self.data, home=self.home)
        self.monitor.tick()
        self.events()
        self.hook('SessionEnd')
        self.events()
        self.hook('UserPromptSubmit')
        self.assertNotEqual(self.hook('Stop')['turn'], done['turn'])
        self.events('completed')

    def test_codex_async_answer_and_old_audit_identity(self):
        db = self.home / 'state.sqlite'
        log = self.home / 'rollout.jsonl'
        log.touch()
        with sqlite3.connect(db) as conn:
            conn.execute('CREATE TABLE threads (id,title,name,cwd,rollout_path,archived,thread_source,attached_thread_parent_id)')
            conn.execute("INSERT INTO threads VALUES ('t','secret','','',?,0,'user',NULL)", (str(log),))
        self.monitor = providers.UnifiedMonitor(self.data, Monitor(self.data, db), self.home)

        def record(kind, payload_type='event_msg', **kw):
            with log.open('a') as f:
                f.write(json.dumps(dict(type=payload_type, timestamp=time.time(), payload=dict(type=kind, **kw))) + '\n')
            self.monitor.tick()

        record('task_started', turn_id='unique')
        record('function_call', 'response_item', name='request_user_input_async', call_id='a',
               arguments={'questions': [{'title': 'secret'}]})
        first = self.events('waiting')
        record('function_call_output', 'response_item', call_id='a', output='{"accepted":true}')
        self.assertEqual(self.events('waiting'), first)
        record('user_message')
        self.events()
        record('task_complete', turn_id='unique')
        self.assertEqual(self.events('completed'), [hashlib.sha256(b'unique').hexdigest()])

    def test_silence_disabled_and_dismissed(self):
        self.monitor.tick()
        def settings(**kw):
            atomic_json(self.data / 'settings.json', kw)
            self.monitor.tick()
            self.events()
        settings(doNotDisturb=True)
        self.hook('UserPromptSubmit')
        self.hook('Stop')
        self.events()
        settings(doNotDisturb=False)
        self.hook('UserPromptSubmit')
        self.hook('PermissionRequest')
        self.events('waiting')
        settings(doNotDisturb=True)
        settings(doNotDisturb=False)
        settings(disabledProviders=['claude'])
        self.hook('UserPromptSubmit')
        self.hook('Stop')
        settings(disabledProviders=[])
        self.hook('UserPromptSubmit')
        done = self.hook('Stop')
        self.events('completed')
        atomic_json(self.data / 'dismissed.json', {done['id']: done['turn'] + ':completed'})
        self.monitor.tick()
        self.events()

    def test_failure_recovery_and_idle_expiry(self):
        self.monitor.tick()
        self.hook('UserPromptSubmit')
        self.hook('Stop')
        self.events('completed')
        self.monitor.publish_error(ValueError())
        self.events()
        self.monitor.tick()
        self.events()
        self.hook('UserPromptSubmit')
        with patch('stackchan_alerts.atomic_json', side_effect=OSError('disk full')):
            self.hook('Stop')
        self.assertEqual(json.loads((self.data / 'snapshot.json').read_text())['tasks'][0]['status'], 'completed')
        self.monitor.tick()
        self.events()
        self.hook('UserPromptSubmit')
        self.hook('Stop')
        self.events('completed')
        self.monitor.clock = lambda: time.time() + 31
        self.monitor.tick()
        self.events()

    def test_subtask_wait_only_stale_and_late_events(self):
        alerts = StackChanAlerts(self.data)
        alerts.update(100, [], {}, set(), False)
        def item(i, kind, **kw):
            return dict(id=str(i), turn=str(i), provider='deepseek', status=kind, updated=100, **kw)
        child = item(2, 'waiting')
        root = item(1, 'running', subtasks=[child, item(3, 'completed')])
        items = [root, item(4, 'completed', stale=True), dict(item(5, 'waiting'), updated=50)]
        entries = {t['id']: t for t in items + root['subtasks']}
        alerts.update(101, items, entries, set(), False)
        self.events('waiting')
        alerts.update(101.5, items, entries, set(), False, stopped={'2'})
        self.events()
        child['status'] = 'completed'
        alerts.update(102, items, entries, set(), False)
        self.events()
        many = [item(i, 'waiting') for i in range(20, 68)]
        alerts.update(103, many, {t['id']:t for t in many}, set(), False)
        self.events(*(['waiting'] * 32))
        alerts.update(104, [], {}, {'deepseek'}, False)
        alerts.update(105, many, {t['id']:t for t in many}, set(), False)
        self.events()
