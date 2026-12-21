"""Isolated Codex receipts, cospan routing and DeepSeek lifecycle regressions."""
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).parents[1] / 'Sources'))
import providers as p
import task_monitor as tm


FLOW = 'flow-261216094412-abc123'
JOB = 'dsh-261216094413-123abc'
CHILD = 'deepseek:session-review'


def receipt(thread, job_id=FLOW, tool='cospan_flow'):
    result = {'job_id': job_id, 'status': 'running'}
    item = dict(type='McpToolCall', server='cospan', tool=tool, status='completed',
                result={'isError': False, 'content': [{'type': 'text', 'text': json.dumps(result)}]})
    return dict(type='event_msg', payload=dict(type='item_completed', thread_id=thread, item=item))


class CospanLifecycleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.data = self.home / 'panel'
        self.db = self.home / 'state.sqlite'
        self.state = self.home / '.cospan/trajectories/project/state.json'
        self.session = self.home / '.dsh/storages/session_projcache/sessions/session-review.json'
        self.job = dict(id=JOB, target='dsh', conversation_id='session-review',
                        parent_job_id=FLOW, flow_id=FLOW, caller_host='codex-mcp-client',
                        started_at=100, cwd='/tmp/SmartBiz', status='attention',
                        reason='hard_timeout', finished_at=700, model='deepseek-flash')
        with sqlite3.connect(self.db) as db:
            db.execute('CREATE TABLE threads (id, name, title, cwd, rollout_path, archived, '
                       'thread_source, attached_thread_parent_id, updated_at, created_at)')
            db.execute('CREATE TABLE thread_read_receipts (thread_id, first_unread_turn)')
        self.write_session()
        p.atomic_json(self.state, {'jobs': [self.job]})

    def write_session(self, turn=1, updated=650, question=False):
        rows = dict(title={'val': '[cospan delegation context] - Workspace:'},
                    turnBoundary={'val': {'openTurnStartSeq': 7, 'lastTurn': turn}},
                    userQuestions={'val': {'questions': {'active': ['ask'] if question else []}}})
        p.atomic_json(self.session, {'record': {'rows': rows}})
        os.utime(self.session, (updated, updated))

    def thread(self, tid, *events, updated=800, created=10, project='SmartBiz', running=False):
        path = self.home / (tid + '.jsonl')
        terminal = 'task_started' if running else 'task_complete'
        records = [*events, {'type': 'event_msg', 'payload': {'type': terminal, 'turn_id': 'turn'}}]
        path.write_text(''.join(json.dumps(r) + '\n' for r in records))
        with sqlite3.connect(self.db) as db:
            db.execute('INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?,?)',
                       (tid, tid, tid, '/tmp/' + project, str(path), 0, 'user', None, updated, created))
        return path

    def collect(self, monitor=None):
        monitor = monitor or p.UnifiedMonitor(self.data, tm.Monitor(self.data, self.db), self.home)
        monitor.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        self.assertFalse(snap['error'])
        return ({v['id']: v for v in snap['tasks']}, {v['id']: v for v in snap['history']})

    def test_timeout_is_stopped_under_original_flow_even_after_pruning(self):
        self.thread('original', receipt('original'))
        for i in range(65):
            self.thread('newer-' + str(i), updated=810 + i, created=805)
        self.thread('diagnosis', {'type': 'response_item', 'payload': {
            'type': 'custom_tool_call_output', 'output': JOB + ' ' + FLOW}},
            receipt('diagnosis', JOB, 'cospan_wait'), updated=900, running=True)
        for phase in ('live', 'pruned'):
            with self.subTest(phase=phase):
                active, history = self.collect()
                self.assertEqual(set(active), {'diagnosis'})
                self.assertNotIn('subtasks', active['diagnosis'])
                self.assertNotIn(CHILD, history)
                children = history['original']['subtasks']
                self.assertEqual([(v['id'], v['status']) for v in children], [(CHILD, 'stopped')])
                self.assertIn('超时', children[0]['title'])
                self.assertNotIn('subtasks', history['diagnosis'])
                native = p.read_json(self.data / 'native-state.json')[CHILD]
                self.assertEqual((native['status'], native['unread']), ('stopped', False))
            p.atomic_json(self.state, {'jobs': [], 'sessions': {
                JOB: dict(target='dsh', conversation_id='session-review', updated_at=700)}})
            (self.home / 'original.jsonl').unlink(missing_ok=True)

    def test_timeout_does_not_suppress_a_new_turn_or_job(self):
        active, history = self.collect()
        self.assertEqual(active, {})
        self.assertEqual(history[CHILD]['status'], 'stopped')
        self.write_session(turn=2, updated=900)
        self.assertEqual(self.collect()[0][CHILD]['status'], 'running')
        p.atomic_json(self.state, {'jobs': [dict(self.job, id='dsh-261216102030-123456',
                      started_at=800, status='running', reason='', finished_at=None)]})
        self.assertEqual(self.collect()[0][CHILD]['status'], 'running')

    def test_waiting_and_live_orphans_stay_visible_without_a_matching_receipt(self):
        self.thread('unrelated', receipt('other'), receipt('unrelated', FLOW, 'cospan_wait'),
                    {'type': 'event_msg', 'payload': {'type': 'user_message', 'message': JOB}},
                    running=True)
        for status, reason, question in [('attention', 'blocked', True), ('running', '', False)]:
            with self.subTest(status=status):
                self.write_session(question=question)
                p.atomic_json(self.state, {'jobs': [dict(self.job, status=status, reason=reason)]})
                active, _ = self.collect()
                self.assertNotIn('subtasks', active['unrelated'])
                self.assertEqual(active[CHILD]['status'], 'waiting' if question else 'running')

    def test_direct_send_requires_successful_complete_receipt(self):
        p.atomic_json(self.state, {'jobs': [dict(self.job, flow_id='', parent_job_id='', status='running')]})
        sent = receipt('owner', JOB, 'cospan_send')
        failed = receipt('owner', JOB, 'cospan_send')
        failed['payload']['item']['result']['isError'] = True
        quoted = {'type': 'response_item', 'payload': {
            'type': 'function_call_output', 'output': 'dispatched ' + JOB}}
        path = self.thread('owner', failed, quoted, running=True)
        monitor = p.UnifiedMonitor(self.data, tm.Monitor(self.data, self.db), self.home)
        with path.open('a') as handle:
            handle.write(json.dumps(sent))
        self.assertIn(CHILD, self.collect(monitor)[0])
        with path.open('a') as handle:
            handle.write('\n')
        active, _ = self.collect(monitor)
        self.assertEqual(set(active), {'owner'})
        self.assertEqual(active['owner']['subtasks'][0]['id'], CHILD)

    def test_late_timeout_closes_stale_question_without_a_success_notification(self):
        self.write_session(question=True)
        p.atomic_json(self.state, {'jobs': [dict(self.job, status='running', reason='', finished_at=None)]})
        monitor = p.UnifiedMonitor(self.data, tm.Monitor(self.data, self.db), self.home)
        self.assertEqual(self.collect(monitor)[0][CHILD]['status'], 'waiting')
        p.atomic_json(self.state, {'jobs': [self.job]})
        active, history = self.collect(monitor)
        self.assertNotIn(CHILD, active)
        self.assertEqual(history[CHILD]['status'], 'stopped')
        self.assertFalse(history[CHILD]['waiting_kind'])

    def test_cached_timeout_is_not_applied_to_a_different_pruned_job(self):
        self.assertNotIn(CHILD, self.collect()[0])
        p.atomic_json(self.state, {'jobs': [], 'sessions': {
            'dsh-261216102030-bbc123': dict(target='dsh', conversation_id='session-review', updated_at=900)}})
        self.assertEqual(self.collect()[0][CHILD]['status'], 'running')

    def test_pruned_session_without_workspace_finds_older_dispatch_by_time(self):
        self.thread('original', receipt('original', JOB, 'cospan_send'))
        for i in range(65):
            self.thread('later-' + str(i), created=805, updated=810 + i)
        p.atomic_json(self.state, {'jobs': [], 'sessions': {
            JOB: dict(target='dsh', conversation_id='session-review', updated_at=700)}})
        active, history = self.collect()
        self.assertEqual(history['original']['subtasks'][0]['id'], CHILD)
        self.assertEqual(active[CHILD]['status'], 'running')

    def test_flow_parent_metadata_without_a_rollout(self):
        parent = dict(id=FLOW, target='flow', caller_host='codex-mcp-client', caller_session_id='owner')
        self.thread('owner', running=True)
        self.thread('newer', running=True, updated=999)
        p.atomic_json(self.state, {'jobs': [dict(self.job, status='running', flow_id=''), parent]})
        active, _ = self.collect()
        self.assertEqual(active['owner']['subtasks'][0]['id'], CHILD)
        self.assertNotIn('subtasks', active['newer'])
