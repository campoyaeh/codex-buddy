from datetime import datetime, timezone
import json
import shutil
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parents[1] / 'Sources'))
import providers as p
import task_bridge as bridge
import integrations as setup


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name) / 'home'
        self.data = Path(self.temp.name) / 'panel'
        self.home.mkdir()

    def receive(self, provider='claude', event='UserPromptSubmit', **payload):
        return bridge.receive(provider, event, dict(session_id='same-session', **payload), self.data)

    def monitor(self):
        monitor = p.UnifiedMonitor(self.data, home=self.home)
        monitor.tick()
        return monitor

    def dispatch_record(self, thread, job_id):
        item = dict(type='McpToolCall', server='cospan', tool='cospan_send', status='completed',
                    result={'content': [{'type': 'text', 'text': json.dumps({'job_id': job_id})}]})
        return json.dumps(dict(type='event_msg', payload=dict(
            type='item_completed', thread_id=thread, item=item))) + '\n'

    def qianwen_fixture(self, **metadata):
        sessions = self.home / 'Library/Application Support/Qianwen/qwen-agent/account/projects/project/sessions'
        p.atomic_json(sessions / 'sessions.json', dict(schemaVersion=1, threads=[
            dict(id='thread', projectId='project', title='千问测试', **metadata),
        ]))
        journal = sessions / 'thread/thread-events.jsonl'
        journal.parent.mkdir()
        return journal

    def qianwen_event(self, journal, kind, turn='turn-1', **payload):
        scope = payload.pop('scope', 'main')
        timestamp = payload.pop('timestamp', '2026-11-18T08:00:00.000Z')
        row = dict(schemaVersion=2, threadId='thread', turnId=turn, timestamp=timestamp,
                   type=kind, scope=scope, payload=payload)
        with journal.open('a') as handle:
            handle.write(json.dumps(row) + '\n')

    def test_qianwen_accepts_live_v3_index_with_v2_journal(self):
        journal = self.qianwen_fixture(sessionType='default', modelSelection={'id': 'test'})
        index = journal.parent.parent / 'sessions.json'
        data = p.read_json(index)
        data['schemaVersion'] = 3
        p.atomic_json(index, data)
        self.qianwen_event(journal, 'turn_started')
        self.qianwen_event(journal, 'turn_completed', status='completed')
        tasks = p.qianwen_tasks(self.home)
        self.assertEqual(len(tasks), 1)
        self.assertEqual(tasks[0]['status'], 'completed')
        monitor = self.monitor()
        self.assertNotIn('qianwen', monitor.source_errors)
        self.assertEqual(monitor.history[0]['provider'], 'qianwen')

    def test_qianwen_rejects_unverified_or_malformed_index(self):
        journal = self.qianwen_fixture()
        index = journal.parent.parent / 'sessions.json'
        for invalid in ({'schemaVersion': 99, 'threads': []},
                        {'schemaVersion': 3, 'threads': {}}, []):
            with self.subTest(index=invalid):
                p.atomic_json(index, invalid)
                with self.assertRaises(ValueError):
                    p.qianwen_tasks(self.home)

    @patch.object(p, 'qianwen_process_start', return_value=0)
    def test_qianwen_tracks_questions_and_only_completes_current_turn(self, process):
        journal = self.qianwen_fixture()
        self.qianwen_event(journal, 'turn_started')
        monitor = self.monitor()
        key = 'qianwen:account:project:thread'
        entry = monitor.entries[key]
        self.assertEqual(entry['status'], 'running')
        self.assertEqual(entry['bundle_id'], 'com.alibaba.tongyi')
        self.assertEqual(entry['open_url'], 'https://www.qianwen.com/chat/workbench?taskid=thread&projectid=project')
        self.qianwen_event(journal, 'canonical_item', scope='task',
                           item=dict(kind='tool-call', callId='subagent', toolName='AskUserQuestion'))
        self.qianwen_event(journal, 'turn_completed', turn='old-turn', status='completed')
        monitor.tick()
        self.assertEqual(monitor.entries[key]['status'], 'running')
        for call in ('first', 'second'):
            self.qianwen_event(journal, 'canonical_item', item=dict(kind='tool-call', callId=call, toolName='AskUserQuestion'))
        self.qianwen_event(journal, 'canonical_item', item=dict(kind='tool-output', callId='first'))
        monitor.tick()
        self.assertEqual(monitor.entries[key]['status'], 'waiting')
        self.qianwen_event(journal, 'canonical_item', item=dict(kind='tool-output', callId='second'))
        monitor.tick()
        self.assertEqual(monitor.entries[key]['status'], 'running')
        self.qianwen_event(journal, 'turn_completed', status='completed', assistantText='private reply')
        monitor.tick()
        self.assertEqual(monitor.entries[key]['status'], 'completed')
        self.assertNotIn('private reply', (self.data / 'snapshot.json').read_text())
        p.atomic_json(self.data / 'dismissed.json', {key: 'turn-1:completed'})
        self.assertNotIn(key, self.monitor().entries)

    @patch.object(p, 'qianwen_process_start', return_value=float('inf'))
    def test_qianwen_ignores_truncated_rows_and_never_celebrates_stops(self, process):
        journal = self.qianwen_fixture()
        self.qianwen_event(journal, 'turn_started')
        with journal.open('ab') as handle:
            handle.write(b'{"type":"turn_completed","ignored":"' + b'a' * 70000)
        self.assertEqual(p.qianwen_tasks(self.home)[0]['status'], 'stopped')
        with journal.open('rb+') as handle:
            handle.truncate(len(handle.readline()))
        monitor = self.monitor()
        self.qianwen_event(journal, 'turn_completed', status='aborted_streaming')
        monitor.tick()
        self.assertFalse(monitor.entries)
        self.assertEqual(monitor.history[0]['status'], 'stopped')

    def test_qianwen_fast_new_completion_and_historical_baseline(self):
        journal = self.qianwen_fixture()
        self.qianwen_event(journal, 'turn_started')
        self.qianwen_event(journal, 'turn_completed', status='completed')
        monitor = self.monitor()
        self.assertFalse(monitor.entries)
        self.assertEqual(monitor.history[0]['status'], 'completed')
        journal.unlink()
        monitor.tick()
        self.qianwen_event(journal, 'turn_started', turn='fast')
        self.qianwen_event(journal, 'turn_completed', turn='fast', status='completed', timestamp='2100-01-01T00:00:00Z')
        monitor.tick()
        self.assertEqual(monitor.entries['qianwen:account:project:thread']['turn'], 'fast')

    def test_parallel_clients_do_not_collide_and_questions_resume(self):
        for provider in ('claude', 'qwencode', 'copilot', 'kimi'):
            self.receive(provider, prompt='修复分页')
        monitor = self.monitor()
        self.assertEqual(len(monitor.entries), 4)
        first = self.receive(event='PermissionRequest')
        self.assertEqual(first['status'], 'waiting')
        self.assertEqual(self.receive(event='PostToolUse')['turn'], first['turn'])
        finished = self.receive(event='Stop')
        self.assertEqual(finished['status'], 'completed')
        p.atomic_json(self.data / 'dismissed.json', {'claude:same-session': finished['turn'] + ':completed'})
        monitor.tick()
        self.assertNotIn('claude:same-session', monitor.entries)
        next_turn = self.receive(prompt='再修复筛选')
        self.assertNotEqual(next_turn['turn'], finished['turn'])
        monitor.tick()
        self.assertEqual(monitor.entries['claude:same-session']['status'], 'running')

    def test_explicit_turn_rejects_old_completion_and_subagent(self):
        self.receive(turn_id='new')
        self.assertIsNone(self.receive(event='Stop', turn_id='old'))
        self.assertIsNone(self.receive(event='SubagentStop', turn_id='new'))
        self.assertEqual(self.monitor().entries['claude:same-session']['status'], 'running')

    def test_normal_cli_exit_preserves_unread_completion(self):
        self.receive()
        self.receive(event='Stop')
        ended = self.receive(event='SessionEnd', reason='complete')
        self.assertEqual(ended['status'], 'completed')

    def test_structured_question_and_stop_keep_waiting(self):
        self.receive()
        self.receive(event='PreToolUse', tool_name='AskUserQuestion')
        self.assertEqual(self.receive(event='Stop')['status'], 'waiting')
        self.assertEqual(self.receive(event='PostToolUse', tool_name='AskUserQuestion')['status'], 'running')

    def test_claude_question_survives_unrelated_parallel_tool_and_resume(self):
        first = self.receive(prompt='帮我确认方案')
        self.receive(event='PreToolUse', tool_name='AskUserQuestion', tool_use_id='question')
        self.assertEqual(self.receive(event='PostToolUse', tool_name='Read', tool_use_id='read')['status'], 'waiting')
        answered = self.receive(event='PostToolUse', tool_name='AskUserQuestion', tool_use_id='question')
        self.assertEqual(answered['status'], 'running')
        self.assertEqual(answered['turn'], first['turn'])
        self.receive(event='PermissionRequest', tool_name='Bash', tool_input={'command': 'pwd'})
        self.assertEqual(self.receive(event='PostToolUse', tool_name='Read', tool_use_id='other')['status'], 'waiting')
        resumed = self.receive(event='PostToolUse', tool_name='Bash', tool_use_id='bash', tool_input={'command': 'pwd'})
        self.assertEqual(resumed['status'], 'running')

    def test_claude_multiple_mcp_questions_resolve_independently(self):
        self.receive()
        self.receive(event='Elicitation', elicitation_id='one')
        self.receive(event='Elicitation', elicitation_id='two')
        self.assertEqual(self.receive(event='ElicitationResult', elicitation_id='one')['status'], 'waiting')
        self.assertEqual(self.receive(event='ElicitationResult', elicitation_id='two')['status'], 'running')

    def test_claude_tool_error_resumes_but_interrupt_and_api_error_stop(self):
        self.receive()
        self.receive(event='PermissionRequest', tool_name='Bash')
        self.assertEqual(self.receive(event='PostToolUseFailure', tool_name='Bash', error='failed')['status'], 'running')
        self.assertEqual(self.receive(event='PostToolUseFailure', is_interrupt=True)['status'], 'stopped')
        self.assertFalse(self.monitor().entries)
        self.receive()
        self.assertEqual(self.receive(event='StopFailure', error='rate_limit')['status'], 'stopped')
        self.assertFalse(self.monitor().entries)

    def test_claude_child_agent_cannot_clear_parent_question(self):
        self.receive()
        self.receive(event='PreToolUse', tool_name='AskUserQuestion', tool_use_id='one')
        for event in ('PreToolUse', 'PostToolUse', 'StopFailure', 'Stop'):
            self.assertIsNone(self.receive(event=event, agent_id='child'))
        self.assertEqual(self.monitor().entries['claude:same-session']['status'], 'waiting')

    def test_claude_reply_after_dismissed_question_starts_visible_turn(self):
        self.receive()
        waiting = self.receive(event='PreToolUse', tool_name='AskUserQuestion')
        p.atomic_json(self.data / 'dismissed.json', {'claude:same-session': waiting['turn']})
        self.assertFalse(self.monitor().entries)
        reply = self.receive(prompt='用第二个方案')
        self.assertNotEqual(reply['turn'], waiting['turn'])
        self.assertEqual(reply['pending'], {})
        self.assertEqual(self.monitor().entries['claude:same-session']['status'], 'running')

    def test_claude_installed_hook_commands_run_silently_end_to_end(self):
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'])
        config = json.loads((self.home / '.claude/settings.json').read_text())
        for event, payload, expected in [
            ('UserPromptSubmit', {'prompt': 'Claude 接入验证'}, 'running'),
            ('PreToolUse', {'tool_name': 'AskUserQuestion', 'tool_use_id': 'q'}, 'waiting'),
            ('PostToolUse', {'tool_name': 'AskUserQuestion', 'tool_use_id': 'q'}, 'running'),
            ('Stop', {}, 'completed'),
            ('SessionEnd', {'reason': 'prompt_input_exit'}, 'completed'),
        ]:
            command = config['hooks'][event][-1]['hooks'][0]['command']
            result = subprocess.run(command, shell=True, input=json.dumps(dict(session_id='hook-session', **payload)), text=True, capture_output=True, timeout=5)
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, '', ''))
            self.assertEqual(self.monitor().entries['claude:hook-session']['status'], expected)

    def test_claude_health_reflects_code_event_setup(self):
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'])
        monitor = p.UnifiedMonitor(self.data, home=self.home)
        with patch.object(monitor, 'discover'):
            monitor.installed = {'claude': ['/Applications/Claude.app']}
            monitor.tick()
        health = next(s for s in p.read_json(self.data / 'snapshot.json')['sources'] if s['id'] == 'claude')
        self.assertEqual(health['state'], '已配置，等待新任务')
        self.assertEqual(health['mode'], '事件接入')

    def test_event_id_dedup_and_metadata_do_not_start_work(self):
        first = self.receive('opencode', 'UserPromptSubmit', event_id='one')
        second = self.receive('opencode', 'UserPromptSubmit', event_id='one')
        self.assertEqual(first['turn'], second['turn'])
        self.receive('opencode', 'Stop')
        renamed = self.receive('opencode', 'SessionMetadata', title='新标题')
        self.assertEqual(renamed['status'], 'completed')
        self.assertEqual(renamed['title'], '新标题')

    def test_missing_identity_and_irrelevant_notifications_are_ignored(self):
        self.assertIsNone(bridge.receive('claude', 'Stop', {'cwd': '/same/path'}, self.data))
        self.assertIsNone(self.receive(event='Notification', notification_type='auth_success'))
        self.assertFalse(self.monitor().entries)

    def test_legacy_window_records_are_ignored_while_cli_events_continue(self):
        self.receive('kimi', prompt='编写程序')
        desktop = p.task('kimi', 'desktop:one', 'round', '阅读文档', 'running', scope='window')
        p.atomic_json(self.data / 'desktop-observations.json', {'trusted': True, 'tasks': [desktop]})
        monitor = self.monitor()
        self.assertEqual(set(monitor.entries), {'kimi:same-session'})
        self.assertEqual([entry['id'] for entry in monitor.history], ['kimi:same-session'])

    def test_antigravity_background_work_does_not_complete_early(self):
        payload = {'conversationId': 'ag', 'lastUserInput': '开发页面'}
        started = bridge.receive('antigravity', 'PreInvocation', payload, self.data)
        repeated = bridge.receive('antigravity', 'PreInvocation', dict(payload, invocationNum=2), self.data)
        self.assertEqual(started['turn'], repeated['turn'])
        partial = bridge.receive('antigravity', 'Stop', dict(payload, fullyIdle=False), self.data)
        self.assertEqual(partial['status'], 'running')
        done = bridge.receive('antigravity', 'Stop', dict(payload, fullyIdle=True), self.data)
        self.assertEqual(done['status'], 'completed')
        self.assertEqual(done['turn'], started['turn'])

    def test_antigravity_nested_subagent_tasks_are_hidden_from_lists(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True)
        root = 'd1234567-89ab-cdef-0123-456789abcdff'
        child = '01234567-89ab-cdef-0123-456789abcdff'
        grandchild = '11234567-89ab-cdef-0123-456789abcdff'
        depth_only = '31234567-89ab-cdef-0123-456789abcdff'
        loop = '21234567-89ab-cdef-0123-456789abcdff'
        with sqlite3.connect(database) as connection:
            connection.execute("CREATE TABLE conversation_summaries (conversation_id TEXT, parent_conversation_id TEXT, nesting_depth INTEGER)")
            connection.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?)",
                [(root, '', 0), (child, root, 1), (grandchild, child, 2), (depth_only, '', 1), (loop, loop, 0)],
            )
        parent = bridge.receive('antigravity', 'PreInvocation', {'conversationId': root}, self.data)
        child_task = bridge.receive('antigravity', 'PreInvocation', {'conversationId': child}, self.data)
        reminder = bridge.receive('antigravity', 'Stop', {'conversationId': grandchild, 'fullyIdle': True}, self.data)
        depth_task = bridge.receive('antigravity', 'PreInvocation', {'conversationId': depth_only}, self.data)
        loop_reminder = bridge.receive('antigravity', 'Stop', {'conversationId': loop, 'fullyIdle': True}, self.data)
        monitor = self.monitor()
        self.assertEqual(set(monitor.entries), {parent['id'], loop_reminder['id']})
        self.assertNotIn(child_task['id'], monitor.entries)
        self.assertNotIn(reminder['id'], monitor.entries)
        self.assertNotIn(depth_task['id'], monitor.entries)
        snapshot = p.read_json(self.data / 'snapshot.json')
        for section in ('tasks', 'history'):
            ids = {row['id'] for row in snapshot[section]}
            self.assertIn(parent['id'], ids)
            self.assertNotIn(child_task['id'], ids)
            self.assertNotIn(reminder['id'], ids)
            self.assertNotIn(depth_task['id'], ids)
        with patch.object(p, 'database', side_effect=sqlite3.OperationalError):
            monitor.tick()
            self.assertEqual(set(monitor.entries), {parent['id'], loop_reminder['id']})

    def test_bridge_filters_subagent_and_child_payloads(self):
        self.assertIsNone(bridge.receive('claude', 'SubagentStart', {'session_id': 's1'}, self.data))
        self.assertIsNone(bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id': 'c1', 'isSubagent': True}, self.data))
        self.assertIsNone(bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-child', 'parentConversationId': 'ag-root'}, self.data))
        self.assertIsNone(bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-deep', 'nestingDepth': 1}, self.data))
        self.assertIsNone(bridge.receive('copilot', 'userPromptSubmitted', {'sessionId': 'cp-child', 'parentSessionId': 'cp-root'}, self.data))
        self.assertEqual(self.monitor().entries, {})

    def test_hook_failure_is_silent_and_does_not_block_client(self):
        script = Path(bridge.__file__)
        result = subprocess.run(['/usr/bin/python3', str(script), '--provider', 'claude', '--event', 'Stop', '--data-dir', str(self.data)], input='invalid-json', text=True, capture_output=True)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, '', ''))

    def test_config_merge_is_idempotent_and_preserves_user_hooks(self):
        original = {'permissions': {'allow': ['Read']}, 'hooks': {'Stop': [{'hooks': [{'type': 'command', 'command': 'my-hook'}]}]}}
        for dialect in ('nested', 'cursor', 'copilot', 'windsurf', 'antigravity'):
            merged = setup.merge_config(original, dialect, 'claude', ['Stop'], '/a path/task_bridge.py', self.data)
            again = setup.merge_config(merged, dialect, 'claude', ['Stop'], '/a path/task_bridge.py', self.data)
            self.assertEqual(merged, again)
            self.assertEqual(merged['permissions'], original['permissions'])
            self.assertIn('my-hook', json.dumps(merged))
        self.assertEqual(len(original['hooks']['Stop']), 1)

    def test_install_backup_remove_preserves_user_configuration(self):
        path = self.home / '.claude/settings.json'
        path.parent.mkdir()
        original = {'model': 'keep', 'hooks': {'Stop': [{'hooks': [{'command': 'user-hook'}]}]}}
        path.write_text(json.dumps(original))
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'])
        self.assertTrue(list((self.data / 'backups').rglob('settings.json')))
        installed = json.loads(path.read_text())
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'])
        self.assertEqual(installed, json.loads(path.read_text()))
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'], remove=True)
        removed = json.loads(path.read_text())
        self.assertEqual(removed['model'], 'keep')
        self.assertEqual(removed['hooks']['Stop'], original['hooks']['Stop'])

    def test_shared_hook_group_preserves_user_command_on_upgrade_and_remove(self):
        ours = {'type': 'command', 'command': setup.hook_command(Path(bridge.__file__), 'claude', 'Stop', self.data)}
        user = {'type': 'command', 'command': 'my-existing-hook'}
        original = {'hooks': {'Stop': [{'matcher': '*', 'hooks': [ours, user]}]}}
        merged = setup.merge_config(original, 'nested', 'claude', setup.CLAUDE_EVENTS, Path(bridge.__file__), self.data)
        self.assertEqual(merged['hooks']['Stop'][0], {'matcher': '*', 'hooks': [user]})
        path = self.home / '.claude/settings.json'
        path.parent.mkdir()
        path.write_text(json.dumps(original))
        setup.install(self.home, self.data, Path(bridge.__file__), ['claude'], remove=True)
        self.assertEqual(json.loads(path.read_text())['hooks']['Stop'], [{'matcher': '*', 'hooks': [user]}])

    def test_invalid_config_is_not_replaced(self):
        path = self.home / '.qwen/settings.json'
        path.parent.mkdir()
        path.write_text('{broken')
        report = setup.install(self.home, self.data, Path(bridge.__file__), ['qwencode'])
        self.assertFalse(report['qwencode']['installed'])
        self.assertTrue(report['qwencode']['error'])
        self.assertEqual(path.read_text(), '{broken')

    def test_kimi_toml_merge_preserves_other_tables(self):
        before = '[mcp.servers.test]\ncommand="existing"\n'
        merged = setup.merge_toml(before, 'kimi', ['Stop'], Path(bridge.__file__), self.data)
        self.assertEqual(merged, setup.merge_toml(merged, 'kimi', ['Stop'], Path(bridge.__file__), self.data))
        self.assertIn(before.strip(), merged)
        self.assertEqual(merged.count('[[hooks]]'), 1)

    def test_history_keeps_read_sessions_sorted_and_refreshes_without_task_changes(self):
        for index in range(15):
            entry = bridge.receive('claude', 'UserPromptSubmit', dict(session_id=f'history-{index}', prompt=f'对话 {index}'), self.data)
            entry = bridge.receive('claude', 'Stop', dict(session_id=f'history-{index}'), self.data)
            entry['updated'] = 1700000000 + index
            path = next(path for path in (self.data / 'events').glob('*.json') if p.read_json(path)['id'] == entry['id'])
            p.atomic_json(path, entry)
        monitor = self.monitor()
        snapshot = p.read_json(self.data / 'snapshot.json')
        self.assertEqual(len(snapshot['history']), 15)
        self.assertEqual(snapshot['history'][0]['id'], 'claude:history-14')
        p.atomic_json(self.data / 'dismissed.json', {e['id']: e['turn'] + ':completed' for e in snapshot['history']})
        monitor.tick()
        self.assertFalse(monitor.entries)
        self.assertEqual(len(p.read_json(self.data / 'snapshot.json')['history']), 15)
        restarted = self.monitor()
        self.assertEqual(len(restarted.history), 15)
        path = next(path for path in (self.data / 'events').glob('*.json') if p.read_json(path)['id'] == 'claude:history-0')
        changed = p.read_json(path)
        changed['updated'] = 1800000000
        p.atomic_json(path, changed)
        restarted.tick()
        self.assertFalse(restarted.entries)
        self.assertEqual(p.read_json(self.data / 'snapshot.json')['history'][0]['id'], 'claude:history-0')

    def test_no_codex_installation_still_publishes_sources(self):
        snapshot = p.read_json(self.data / 'snapshot.json') if self.data.exists() else None
        self.monitor()
        snapshot = p.read_json(self.data / 'snapshot.json')
        self.assertEqual(len(snapshot['sources']), 16)
        self.assertEqual(snapshot['error'], '')

    def deepseek(self, turn, status):
        path = self.home / '.dsh/storages/session_projcache/sessions/session-one.json'
        path.parent.mkdir(parents=True, exist_ok=True)
        rows = {'title': {'val': '真实格式任务'}, 'turnBoundary': {'val': {
            'lastTurn': turn, 'openTurnStartSeq': 10 if status == 'running' else None,
            'lastStepBoundary': {'kind': 'start' if status == 'running' else 'end'}}},
            'userQuestions': {'val': {'questions': {'active': ['question'] if status == 'waiting' else []}}}}
        path.write_text(json.dumps({'record': {'rows': rows}}))

    def test_native_baseline_restart_read_and_new_turn(self):
        self.deepseek(1, 'completed')
        monitor = self.monitor()
        self.assertFalse(monitor.entries, 'Historical completions must not flood a new install')
        self.deepseek(2, 'running')
        monitor.tick()
        self.assertEqual(monitor.entries['deepseek:session-one']['turn'], '2')
        self.deepseek(2, 'completed')
        monitor.tick()
        self.assertEqual(monitor.entries['deepseek:session-one']['turn'], '2')
        self.assertEqual(self.monitor().entries['deepseek:session-one']['status'], 'completed')
        p.atomic_json(self.data / 'dismissed.json', {'deepseek:session-one': '2:completed'})
        self.assertFalse(self.monitor().entries)
        self.deepseek(3, 'running')
        self.assertEqual(self.monitor().entries['deepseek:session-one']['status'], 'running')

    def test_source_failure_does_not_break_other_clients(self):
        self.receive('claude')
        with patch.dict(p.NATIVE, {'minimax': lambda home: (_ for _ in ()).throw(sqlite3.DatabaseError('schema changed'))}):
            monitor = self.monitor()
        self.assertIn('claude:same-session', monitor.entries)
        health = {s['id']: s for s in p.read_json(self.data / 'snapshot.json')['sources']}
        self.assertEqual(health['minimax']['state'], '读取异常')

    def test_minimax_uses_ingress_and_questionnaire_not_idle_heuristics(self):
        db = self.home / '.minimax/v2/sqlite/runtime-state.sqlite'
        db.parent.mkdir(parents=True)
        with sqlite3.connect(db) as c:
            c.execute('CREATE TABLE local_runtime_sessions (session_id,title,status,archived,visibility,parent_session_id,updated_at_ms)')
            c.execute('CREATE TABLE local_runtime_message_rows (id INTEGER PRIMARY KEY,session_id,turn_id,role,data_json)')
            c.execute('CREATE TABLE local_runtime_turn_ingress (turn_id,session_id,status,accepted_at_ms)')
            c.execute('CREATE TABLE questionnaire_requests (session_id,status,answered_at,dismissed_at)')
            c.execute("INSERT INTO local_runtime_sessions VALUES ('one','任务','started',0,'visible',NULL,1)")
            c.execute("INSERT INTO local_runtime_message_rows VALUES (1,'one','turn','user','{}')")
            c.execute("INSERT INTO local_runtime_turn_ingress VALUES ('turn','one','accepted',1)")
        self.assertEqual(p.minimax_tasks(self.home)[0]['status'], 'running')
        with sqlite3.connect(db) as c:
            c.execute("INSERT INTO questionnaire_requests VALUES ('one','pending',NULL,NULL)")
        self.assertEqual(p.minimax_tasks(self.home)[0]['status'], 'waiting')
        with sqlite3.connect(db) as c:
            c.execute('UPDATE questionnaire_requests SET answered_at=1')
            c.execute("UPDATE local_runtime_turn_ingress SET status='completed'")
        self.assertEqual(p.minimax_tasks(self.home)[0]['status'], 'completed')

    def test_codebuddy_completion_keeps_running_turn_identity(self):
        values = [p.task('codebuddy', 'one', 'start', '任务', 'running')]
        with patch.dict(p.NATIVE, {'codebuddy': lambda home: values}):
            monitor = self.monitor()
            values[:] = [p.task('codebuddy', 'one', 'changed', '任务', 'completed')]
            monitor.tick()
            monitor.tick()
            values[:] = [p.task('codebuddy', 'one', 'renamed', '任务改名', 'completed')]
            monitor.tick()
        self.assertEqual(monitor.entries['codebuddy:one']['turn'], 'start')

    def test_codebuddy_actual_working_status_and_deleted_sessions(self):
        db = self.home / 'Library/Application Support/CodeBuddy CN/codebuddy-sessions.vscdb'
        db.parent.mkdir(parents=True)
        with sqlite3.connect(db) as c:
            c.execute('CREATE TABLE ItemTable (key,value)')
            c.execute('INSERT INTO ItemTable VALUES (?,?)', ('session:one', json.dumps({'conversationId': 'one', 'status': 'Working', 'updatedAt': 1})))
            c.execute('INSERT INTO ItemTable VALUES (?,?)', ('session:deleted', json.dumps({'conversationId': 'deleted', 'status': 'Working', 'deletedAt': 2})))
        tasks = p.codebuddy_tasks(self.home)
        self.assertEqual(len(tasks), 1)
        self.assertEqual(tasks[0]['status'], 'running')

    @unittest.skipUnless(shutil.which('node'), 'Node is used to verify the OpenCode plugin')
    def test_opencode_plugin_relays_v1_and_v2_events_to_real_bridge(self):
        setup.install(self.home, self.data, Path(bridge.__file__), ['opencode'])
        plugin = self.home / '.config/opencode/plugins/ai-task-monitor/index.js'
        script = '''
          const {default: plugin, translate} = await import(process.argv[1]);
          const hooks = await plugin.server();
          await hooks.event({event:{type:'session.execution.started',id:'one',data:{sessionID:'v2'}}});
          await hooks.event({event:{type:'permission.asked',data:{sessionID:'v2'}}});
          await hooks.event({event:{type:'permission.replied',data:{sessionID:'v2'}}});
          await hooks.event({event:{type:'session.execution.succeeded',id:'two',data:{sessionID:'v2'}}});
          await hooks.event({event:{type:'session.status',properties:{sessionID:'v1',status:{type:'busy'}}}});
          await hooks.event({event:{type:'session.idle',properties:{sessionID:'v1'}}});
          if(translate({type:'session.updated',properties:{info:{id:'child',parentID:'parent'}}})) throw Error('subagent leaked');
        '''
        completed = subprocess.run(['node', '--input-type=module', '-e', script, plugin.as_uri()], capture_output=True, text=True, timeout=15)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        monitor = self.monitor()
        self.assertEqual(set(monitor.entries), {'opencode:v1', 'opencode:v2'})
        self.assertTrue(all(t['status'] == 'completed' for t in monitor.entries.values()))

    def test_antigravity_uppercase_cancel_and_error_stop_cleanly(self):
        for reason in ('USER_CANCELED', 'ERROR', 'MAX_INVOCATIONS'):
            cid = 'ag-' + reason.lower()
            bridge.receive('antigravity', 'PreInvocation', {'conversationId': cid, 'lastUserInput': '测试'}, self.data)
            stopped = bridge.receive('antigravity', 'Stop', {'conversationId': cid, 'terminationReason': reason}, self.data)
            self.assertEqual(stopped['status'], 'stopped')
        monitor = self.monitor()
        self.assertEqual(monitor.entries, {})

    def test_antigravity_post_tool_use_uses_matcher_group(self):
        merged = setup.merge_config({}, 'antigravity', 'antigravity', ['PreInvocation', 'PostToolUse', 'Stop'], '/b/task_bridge.py', self.data)
        self.assertEqual(merged['ai-task-monitor']['PostToolUse'][0]['matcher'], '*')
        self.assertTrue(isinstance(merged['ai-task-monitor']['PostToolUse'][0]['hooks'], list))
        self.assertEqual(merged['ai-task-monitor']['PreInvocation'][0]['type'], 'command')
        self.assertEqual(merged, setup.merge_config(merged, 'antigravity', 'antigravity', ['PreInvocation', 'PostToolUse', 'Stop'], '/b/task_bridge.py', self.data))

    def test_antigravity_idle_or_killed_summary_reconciles_stuck_running_task(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True)
        now = p.time.time()
        with sqlite3.connect(database) as connection:
            connection.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, parent_conversation_id TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, last_modified_time TEXT)"
            )
            connection.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?)",
                [
                    ('stuck-idle', '', 'CASCADE_RUN_STATUS_IDLE', 0, 0, '2026-11-19 03:56:54.94332+00:00'),
                    ('stuck-killed', '', 'CASCADE_RUN_STATUS_RUNNING', 1, 1, '2026-11-19 03:56:54+00:00'),
                    ('still-running', '', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, '2026-11-19 03:56:54+00:00'),
                    ('just-started', '', 'CASCADE_RUN_STATUS_IDLE', 0, 0, '2020-01-01 00:00:00+00:00'),
                ],
            )
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'stuck-idle', 'lastUserInput': '出错暂停'}, self.data, now=now - 60)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'stuck-killed', 'lastUserInput': '手动中止'}, self.data, now=now - 1)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'still-running', 'lastUserInput': '仍在运行'}, self.data, now=now - 60)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'just-started', 'lastUserInput': '刚刚开始'}, self.data, now=now)
        monitor = self.monitor()
        self.assertEqual(set(monitor.entries), {'antigravity:still-running', 'antigravity:just-started'})

    def test_dismissing_running_task_hides_only_running_state_for_turn(self):
        started = bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id': 'c1', 'prompt': '构建'}, self.data)
        p.atomic_json(self.data / 'dismissed.json', {started['id']: started['turn'] + ':running'})
        monitor = self.monitor()
        self.assertEqual(monitor.entries, {})
        bridge.receive('cursor', 'stop', {'conversation_id': 'c1'}, self.data)
        monitor.tick()
        self.assertIn(started['id'], monitor.entries)
        self.assertEqual(monitor.entries[started['id']]['status'], 'completed')

    def test_disabled_providers_are_filtered_and_restored(self):
        bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id': 'c2', 'prompt': '分析日志'}, self.data)
        p.atomic_json(self.data / 'settings.json', {'disabledProviders': ['cursor']})
        monitor = self.monitor()
        self.assertEqual(monitor.entries, {})
        snap = p.read_json(self.data / 'snapshot.json')
        cursor_source = next(s for s in snap['sources'] if s['id'] == 'cursor')
        self.assertEqual(cursor_source['state'], '已屏蔽')
        self.assertTrue(cursor_source['disabled'])
        p.atomic_json(self.data / 'settings.json', {'disabledProviders': []})
        monitor.tick()
        self.assertIn('cursor:c2', monitor.entries)

    def test_cospan_subtasks_merge_into_codex_parent_and_reconcile_status(self):
        import task_monitor as tm
        codex_db = self.home / '.codex/state_5.sqlite'
        codex_db.parent.mkdir(parents=True, exist_ok=True)
        rollout_a = self.home / '.codex/rollout-a.jsonl'
        rollout_a.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 'turn-a'}}) + '\n'
            + self.dispatch_record('codex-parent-a', 'agy-261123150255-2745ae')
            + self.dispatch_record('codex-parent-a', 'dsh-261123150446-473b76')
            + self.dispatch_record('codex-parent-a', 'agy-261123150500-deadbe')
        )
        with sqlite3.connect(codex_db) as con:
            con.execute(
                "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT, rollout_path TEXT, "
                "archived INTEGER, thread_source TEXT, attached_thread_parent_id TEXT, updated_at INTEGER)"
            )
            con.execute(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                ('codex-parent-a', '$prod-rd 研发主任务', '$prod-rd 研发主任务', '/tmp/SmartBiz',
                 str(rollout_a), 0, 'user', None, int(p.time.time())),
            )
        state_file = self.home / '.cospan/trajectories/SmartBiz-abc/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [
                {'id': 'agy-261123150255-2745ae', 'target': 'agy', 'status': 'running',
                 'model': 'gemini-4-neon-high', 'cwd': '/tmp/SmartBiz',
                 'conversation_id': 'agy-conv-1', 'started_at': '2026-11-23T15:02:55Z'},
                {'id': 'dsh-261123150446-473b76', 'target': 'dsh', 'status': 'done',
                 'model': 'deepseek-official/deepseek-flash', 'cwd': '/tmp/SmartBiz',
                 'conversation_id': 'session-dsh-1', 'started_at': '2026-11-23T15:04:46Z'},
                {'id': 'agy-261123150500-deadbe', 'target': 'agy', 'status': 'canceled',
                 'model': 'claude-opus-5-5-medium', 'cwd': '/tmp/SmartBiz',
                 'conversation_id': 'agy-conv-canceled', 'started_at': '2026-11-23T15:05:00Z'},
            ]
        }))
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'agy-conv-1', 'lastUserInput': '/plan [cospan delegation context]',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'agy-conv-canceled', 'lastUserInput': '/plan [cospan delegation context]',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        dsh_dir = self.home / '.dsh/storages/session_projcache/sessions'
        dsh_dir.mkdir(parents=True, exist_ok=True)
        (dsh_dir / 'session-dsh-1.json').write_text(json.dumps({
            'record': {'rows': {
                'title': {'val': '[cospan delegation context] - Workspace:'},
                'turnBoundary': {'val': {'openTurnStartSeq': 1, 'lastTurn': 1}},
            }}
        }))
        codex_mon = tm.Monitor(data=self.data, database=codex_db)
        um = p.UnifiedMonitor(self.data, codex=codex_mon, home=self.home)
        um.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        # Only the parent Codex task should appear at top level; canceled subtask is stopped.
        self.assertEqual([t['id'] for t in snap['tasks']], ['codex-parent-a'])
        subs = snap['tasks'][0].get('subtasks', [])
        self.assertEqual({s['id'] for s in subs}, {'antigravity:agy-conv-1', 'deepseek:session-dsh-1'})
        by_id = {s['id']: s for s in subs}
        self.assertEqual(by_id['antigravity:agy-conv-1']['title'], 'Antigravity · gemini-4-neon-high')
        self.assertEqual(by_id['antigravity:agy-conv-1']['status'], 'running')
        self.assertEqual(by_id['deepseek:session-dsh-1']['title'], 'DeepSeek Harness · deepseek-flash')
        self.assertEqual(by_id['deepseek:session-dsh-1']['status'], 'completed')
        # History should also group all three subtasks under the parent Codex thread.
        hist_parent = next(h for h in snap['history'] if h['id'] == 'codex-parent-a')
        self.assertEqual({s['id'] for s in hist_parent.get('subtasks', [])},
                         {'antigravity:agy-conv-1', 'deepseek:session-dsh-1', 'antigravity:agy-conv-canceled'})
        self.assertNotIn('antigravity:agy-conv-1', [h['id'] for h in snap['history']])

    def test_orphaned_completed_and_canceled_cospan_subtasks_never_leak_to_top_level(self):
        state_file = self.home / '.cospan/trajectories/SmartBiz-orphan/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [
                {'id': 'dsh-261123155438-d0029b', 'target': 'dsh', 'status': 'done',
                 'model': 'deepseek-flash', 'cwd': '/tmp/SmartBiz',
                 'conversation_id': 'session-dsh-done', 'started_at': '2026-11-23T15:54:38Z'},
                {'id': 'dsh-261123150446-473b76', 'target': 'dsh', 'status': 'canceled',
                 'model': 'deepseek-flash', 'cwd': '/tmp/SmartBiz',
                 'conversation_id': 'session-dsh-canceled', 'started_at': '2026-11-23T15:04:46Z'},
            ]
        }))
        dsh_dir = self.home / '.dsh/storages/session_projcache/sessions'
        dsh_dir.mkdir(parents=True, exist_ok=True)
        # First tick establishes baseline while running, second tick transitions both to completed.
        for sid, title in [
            ('session-dsh-done', '你是独立质检者。请对照用户'),
            ('session-dsh-canceled', '[cospan delegation context] - Workspace:'),
        ]:
            (dsh_dir / f'{sid}.json').write_text(json.dumps({
                'record': {'rows': {
                    'title': {'val': title},
                    'turnBoundary': {'val': {'openTurnStartSeq': 1, 'lastTurn': 1}},
                }}
            }))
        um = self.monitor()
        for sid, title in [
            ('session-dsh-done', '你是独立质检者。请对照用户'),
            ('session-dsh-canceled', '[cospan delegation context] - Workspace:'),
        ]:
            (dsh_dir / f'{sid}.json').write_text(json.dumps({
                'record': {'rows': {
                    'title': {'val': title},
                    'turnBoundary': {'val': {'openTurnStartSeq': None, 'lastStepBoundary': {'kind': 'end'}, 'lastTurn': 1}},
                }}
            }))
        um.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        # Neither the orphaned completed nor the canceled cospan subtask may appear in active tasks.
        self.assertEqual(snap['tasks'], [])
        by_hist = {h['id']: h for h in snap['history']}
        self.assertEqual(by_hist['deepseek:session-dsh-canceled']['status'], 'stopped')

    def test_deepseek_filters_non_workspace_and_archived_sessions_but_keeps_cospan(self):
        dsh_dir = self.home / '.dsh/storages/session_projcache/sessions'
        dsh_dir.mkdir(parents=True, exist_ok=True)
        ws_path = self.home / '.dsh/storages/workspace.json'

        def write_dsh(sid, title, running=True):
            (dsh_dir / f'{sid}.json').write_text(json.dumps({
                'record': {'rows': {
                    'title': {'val': title},
                    'turnBoundary': {'val': {
                        'openTurnStartSeq': 1 if running else None,
                        'lastStepBoundary': {'kind': 'start' if running else 'end'},
                        'lastTurn': 1,
                    }},
                }}
            }))

        write_dsh('session-desktop', '桌面可见对话')
        write_dsh('session-archived', '已归档对话')
        write_dsh('session-headless', 'Remember number 42')
        write_dsh('session-cospan', '你是独立质检者')

        ws_path.write_text(json.dumps({
            'global': {'archivedSessionIds': ['session-archived']},
            'tables': {'workspaces': {
                'ws-1': {'sessionIds': ['session-desktop', 'session-archived']},
            }},
        }))
        state_file = self.home / '.cospan/trajectories/demo/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [{
                'id': 'dsh-261124160000-abcdef', 'target': 'dsh', 'status': 'running',
                'model': 'deepseek-flash', 'cwd': '/tmp/demo',
                'conversation_id': 'session-cospan', 'started_at': '2026-11-24T16:00:00Z',
            }],
        }))

        um = self.monitor()
        ids = {t['id'] for t in p.read_json(self.data / 'snapshot.json')['tasks']}
        self.assertIn('deepseek:session-desktop', ids)
        self.assertIn('deepseek:session-cospan', ids)
        self.assertNotIn('deepseek:session-headless', ids)
        self.assertNotIn('deepseek:session-archived', ids)

        hist_ids = {h['id'] for h in p.read_json(self.data / 'snapshot.json')['history']}
        self.assertNotIn('deepseek:session-headless', hist_ids)
        self.assertNotIn('deepseek:session-archived', hist_ids)

        # Updating workspace.json alone must invalidate the provider cache on the next tick.
        ws_path.write_text(json.dumps({
            'global': {'archivedSessionIds': ['session-archived', 'session-desktop']},
            'tables': {'workspaces': {
                'ws-1': {'sessionIds': ['session-desktop', 'session-archived']},
            }},
        }))
        um.tick()
        ids_after = {t['id'] for t in p.read_json(self.data / 'snapshot.json')['tasks']}
        self.assertNotIn('deepseek:session-desktop', ids_after)

    def test_cospan_subtasks_merge_into_antigravity_parent_via_bare_caller_session_id(self):
        import task_monitor as tm
        codex_db = self.home / '.codex/state_5.sqlite'
        codex_db.parent.mkdir(parents=True, exist_ok=True)
        rollout_qa = self.home / '.codex/rollout-qa.jsonl'
        rollout_qa.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 'turn-qa'}}) + '\n'
        )
        rollout_rev = self.home / '.codex/rollout-rev.jsonl'
        rollout_rev.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 'turn-rev'}}) + '\n'
        )
        now = int(p.time.time())
        with sqlite3.connect(codex_db) as con:
            con.execute(
                "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT, rollout_path TEXT, "
                "archived INTEGER, thread_source TEXT, attached_thread_parent_id TEXT, updated_at INTEGER)"
            )
            con.execute(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                ('codex-child-qa', '[任务] 独立五维 QA', '[任务] 独立五维 QA', '/tmp/SmartBiz',
                 str(rollout_qa), 0, 'user', None, now),
            )
            con.execute(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                ('codex-child-rev', '[角色] 独立冷酷终审', '[角色] 独立冷酷终审', '/tmp/SmartBiz',
                 str(rollout_rev), 0, 'user', None, now),
            )
        state_file = self.home / '.cospan/trajectories/SmartBiz-agy/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [
                {'id': 'codex-261208063345-5b8ea2', 'target': 'codex', 'status': 'running',
                 'model': 'gpt-6.1-sol', 'cwd': '/tmp/SmartBiz',
                 'caller_host': None, 'caller_session_id': 'agy-parent-1',
                 'conversation_id': 'codex-child-qa', 'started_at': '2026-12-08T06:33:45Z'},
                {'id': 'codex-261208063400-1cecc2', 'target': 'codex', 'status': 'done',
                 'model': 'gpt-6.1-sol', 'cwd': '/tmp/SmartBiz',
                 'caller_host': 'antigravity', 'caller_session_id': 'agy-parent-1',
                 'conversation_id': 'codex-child-rev', 'started_at': '2026-12-08T06:34:00Z'},
                {'id': 'dsh-261208063410-abcdef', 'target': 'dsh', 'status': 'running',
                 'model': 'deepseek-flash', 'cwd': '/tmp/SmartBiz',
                 'caller_host': None, 'caller_session_id': 'agy-parent-1',
                 'conversation_id': 'session-dsh-sub', 'started_at': '2026-12-08T06:34:10Z'},
            ]
        }))
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'agy-parent-1', 'lastUserInput': '/gemini-multi-agent-rd 修复功能',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        dsh_dir = self.home / '.dsh/storages/session_projcache/sessions'
        dsh_dir.mkdir(parents=True, exist_ok=True)
        (dsh_dir / 'session-dsh-sub.json').write_text(json.dumps({
            'record': {'rows': {
                'title': {'val': 'QA 子任务'},
                'turnBoundary': {'val': {'openTurnStartSeq': 1, 'lastTurn': 1}},
            }}
        }))
        codex_mon = tm.Monitor(data=self.data, database=codex_db)
        um = p.UnifiedMonitor(self.data, codex=codex_mon, home=self.home)
        um.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        self.assertEqual([t['id'] for t in snap['tasks']], ['antigravity:agy-parent-1'])
        subs = snap['tasks'][0].get('subtasks', [])
        self.assertEqual({s['id'] for s in subs}, {'codex-child-qa', 'codex-child-rev', 'deepseek:session-dsh-sub'})
        by_id = {s['id']: s for s in subs}
        self.assertEqual(by_id['codex-child-qa']['status'], 'running')
        self.assertEqual(by_id['codex-child-rev']['status'], 'completed')
        self.assertEqual(by_id['deepseek:session-dsh-sub']['status'], 'running')

        hist_parent = next(h for h in snap['history'] if h['id'] == 'antigravity:agy-parent-1')
        self.assertEqual({s['id'] for s in hist_parent.get('subtasks', [])},
                         {'codex-child-qa', 'codex-child-rev', 'deepseek:session-dsh-sub'})
        self.assertNotIn('codex-child-qa', [h['id'] for h in snap['history']])

    def test_cospan_fallback_never_attaches_subtask_under_another_cospan_subtask(self):
        import task_monitor as tm
        codex_db = self.home / '.codex/state_5.sqlite'
        codex_db.parent.mkdir(parents=True, exist_ok=True)
        rollout_a = self.home / '.codex/rollout-sub-a.jsonl'
        rollout_a.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 'turn-a'}}) + '\n'
        )
        now = int(p.time.time())
        with sqlite3.connect(codex_db) as con:
            con.execute(
                "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT, rollout_path TEXT, "
                "archived INTEGER, thread_source TEXT, attached_thread_parent_id TEXT, updated_at INTEGER)"
            )
            con.execute(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                ('codex-cospan-child', '[任务] Codex 质检子任务', '[任务] Codex 质检子任务', '/tmp/SmartBiz',
                 str(rollout_a), 0, 'user', None, now + 10),
            )
        state_file = self.home / '.cospan/trajectories/SmartBiz-fb/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [
                {'id': 'codex-261208063345-aaa111', 'target': 'codex', 'status': 'running',
                 'model': 'gpt-6.1-sol', 'cwd': '/tmp/SmartBiz',
                 'caller_host': None, 'caller_session_id': 'agy-parent-2',
                 'conversation_id': 'codex-cospan-child', 'started_at': '2026-12-08T06:33:45Z'},
                {'id': 'dsh-261208063350-bbb222', 'target': 'dsh', 'status': 'running',
                 'model': 'deepseek-flash', 'cwd': '/tmp/SmartBiz',
                 'caller_host': None, 'caller_session_id': None,
                 'conversation_id': 'session-dsh-fallback', 'started_at': '2026-12-08T06:33:50Z'},
            ]
        }))
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'agy-parent-2', 'lastUserInput': '/gemini-multi-agent-rd 联调',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        dsh_dir = self.home / '.dsh/storages/session_projcache/sessions'
        dsh_dir.mkdir(parents=True, exist_ok=True)
        (dsh_dir / 'session-dsh-fallback.json').write_text(json.dumps({
            'record': {'rows': {
                'title': {'val': 'Fallback QA'},
                'turnBoundary': {'val': {'openTurnStartSeq': 1, 'lastTurn': 1}},
            }}
        }))
        codex_mon = tm.Monitor(data=self.data, database=codex_db)
        um = p.UnifiedMonitor(self.data, codex=codex_mon, home=self.home)
        um.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        self.assertEqual([t['id'] for t in snap['tasks']], ['antigravity:agy-parent-2'])
        subs = snap['tasks'][0].get('subtasks', [])
        self.assertEqual({s['id'] for s in subs}, {'codex-cospan-child', 'deepseek:session-dsh-fallback'})

    def test_cospan_caller_host_isolation_ambiguity_and_chain_cycle_guards(self):
        # 1. Host token parsing must not over-match arbitrary substrings.
        self.assertEqual(p._caller_host_provider('codex-mcp-client'), 'codex')
        self.assertEqual(p._caller_host_provider('antigravity'), 'antigravity')
        self.assertEqual(p._caller_host_provider('not-codex'), '')

        # 2. Explicit caller_host restricts matching strictly to that provider.
        pool = {
            'same-session': {'id': 'same-session', 'provider': 'codex', 'status': 'running', 'updated': 200},
            'antigravity:same-session': {'id': 'antigravity:same-session', 'provider': 'antigravity', 'session': 'same-session', 'status': 'running', 'updated': 100},
            'claude:same-session': {'id': 'claude:same-session', 'provider': 'claude', 'session': 'same-session', 'status': 'running', 'updated': 300},
            'qianwen:acct:proj:same-session': {'id': 'qianwen:acct:proj:same-session', 'provider': 'qianwen', 'status': 'running', 'updated': 400},
            'child-1': {'id': 'child-1', 'provider': 'codex', 'status': 'running', 'updated': 500},
        }
        updated_fn = lambda e: e.get('updated', 0)
        # With caller_host=antigravity, picks antigravity:same-session even when bare Codex ID exists.
        jobs = {'child-1': {'id': 'j1', 'caller_host': 'antigravity', 'caller_session_id': 'same-session', 'cwd': ''}}
        self.assertEqual(p._find_cospan_parent('child-1', pool['child-1'], pool, jobs, {}, updated_fn), 'antigravity:same-session')

        # When Antigravity parent is absent, must NOT fall back to claude:same-session, codex bare ID, or rollout owner.
        pool_no_agy = {k: v for k, v in pool.items() if k != 'antigravity:same-session'}
        self.assertIsNone(
            p._find_cospan_parent('child-1', pool_no_agy['child-1'], pool_no_agy, jobs, {'j1': 'same-session'}, updated_fn)
        )
        # Even without caller_session_id, explicit caller_host=antigravity must reject Codex rollout owner.
        jobs_host_only = {'child-1': {'id': 'j1', 'caller_host': 'antigravity', 'caller_session_id': '', 'cwd': ''}}
        self.assertIsNone(
            p._find_cospan_parent('child-1', pool_no_agy['child-1'], pool_no_agy, jobs_host_only, {'j1': 'same-session'}, updated_fn)
        )
        # With caller_host=codex (or empty), Codex rollout owner still resolves normally.
        jobs_codex_host = {'child-1': {'id': 'j1', 'caller_host': 'codex-mcp-client', 'caller_session_id': '', 'cwd': ''}}
        self.assertEqual(
            p._find_cospan_parent('child-1', pool['child-1'], pool, jobs_codex_host, {'j1': 'same-session'}, updated_fn),
            'same-session',
        )

        # Prefixed codex:<id> normalizes to bare Codex ID.
        jobs_codex_prefixed = {'child-1': {'id': 'j2', 'caller_host': '', 'caller_session_id': 'codex:same-session', 'cwd': ''}}
        self.assertEqual(p._find_cospan_parent('child-1', pool['child-1'], pool, jobs_codex_prefixed, {}, updated_fn), 'same-session')

        # Unknown caller_host with multi-provider ambiguity refuses to guess by timestamp.
        jobs_ambiguous = {'child-1': {'id': 'j3', 'caller_host': '', 'caller_session_id': 'same-session', 'cwd': ''}}
        self.assertIsNone(p._find_cospan_parent('child-1', pool['child-1'], pool, jobs_ambiguous, {}, updated_fn))

        # 3. Multi-level parent chain flattens to top-level root and cycles are rejected.
        chain_pool = {
            'antigravity:root': {'id': 'antigravity:root', 'provider': 'antigravity', 'session': 'root', 'status': 'running', 'updated': 10},
            'mid': {'id': 'mid', 'provider': 'codex', 'status': 'running', 'updated': 20},
            'leaf': {'id': 'leaf', 'provider': 'deepseek', 'status': 'running', 'updated': 30},
            'cyc-a': {'id': 'cyc-a', 'provider': 'codex', 'status': 'running', 'updated': 40},
            'cyc-b': {'id': 'cyc-b', 'provider': 'codex', 'status': 'running', 'updated': 50},
        }
        chain_jobs = {
            'mid': {'id': 'j-mid', 'caller_host': 'antigravity', 'caller_session_id': 'root', 'cwd': ''},
            'leaf': {'id': 'j-leaf', 'caller_host': 'codex', 'caller_session_id': 'mid', 'cwd': ''},
            'cyc-a': {'id': 'j-ca', 'caller_host': 'codex', 'caller_session_id': 'cyc-b', 'cwd': ''},
            'cyc-b': {'id': 'j-cb', 'caller_host': 'codex', 'caller_session_id': 'cyc-a', 'cwd': ''},
        }
        resolved = p._resolve_cospan_parents(chain_pool, chain_jobs, {}, updated_fn)
        self.assertEqual(resolved.get('mid'), 'antigravity:root')
        self.assertEqual(resolved.get('leaf'), 'antigravity:root')
        self.assertNotIn('cyc-a', resolved)
        self.assertNotIn('cyc-b', resolved)

    def test_cospan_pruned_job_falls_back_to_sessions_without_guessing_unrelated_parent(self):
        import task_monitor as tm
        now = int(p.time.time())
        codex_db = self.home / '.codex/state_5.sqlite'
        codex_db.parent.mkdir(parents=True, exist_ok=True)
        rollout_done = self.home / '.codex/rollout-done.jsonl'
        rollout_done.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 't-done'}}) + '\n'
            + json.dumps({'type': 'event_msg', 'payload': {'type': 'task_complete', 'turn_id': 't-done'}}) + '\n'
        )
        rollout_run = self.home / '.codex/rollout-run.jsonl'
        rollout_run.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 't-run'}}) + '\n'
        )
        rollout_parent = self.home / '.codex/rollout-parent.jsonl'
        rollout_parent.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 't-parent'}}) + '\n'
            + self.dispatch_record('codex-parent-live', 'codex-261208060000-cafe01')
        )
        rollout_owned = self.home / '.codex/rollout-owned.jsonl'
        rollout_owned.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 't-owned'}}) + '\n'
        )
        with sqlite3.connect(codex_db) as con:
            con.execute(
                "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT, rollout_path TEXT, "
                "archived INTEGER, thread_source TEXT, attached_thread_parent_id TEXT, updated_at INTEGER)"
            )
            con.executemany(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                [
                    ('codex-pruned-done', '[任务] 旧已完成扫描', '[任务] 旧已完成扫描', '/tmp/SmartBiz',
                     str(rollout_done), 0, 'user', None, now - 10),
                    ('codex-pruned-run', '[角色] 仍在运行的孤儿终审', '[角色] 仍在运行的孤儿终审', '/tmp/SmartBiz',
                     str(rollout_run), 0, 'user', None, now - 5),
                    ('codex-parent-live', 'Codex 主任务', 'Codex 主任务', '/tmp/SmartBiz',
                     str(rollout_parent), 0, 'user', None, now - 2),
                    ('codex-pruned-owned', '[任务] 归属可由 rollout 找回', '[任务] 归属可由 rollout 找回', '/tmp/SmartBiz',
                     str(rollout_owned), 0, 'user', None, now - 1),
                ],
            )
        # Unrelated active Antigravity task in the same project must NOT adopt pruned sessions.
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'ag-unrelated', 'lastUserInput': '优化录音卡连接与设备列表流程',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        state_file = self.home / '.cospan/trajectories/SmartBiz-pruned/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [],
            'sessions': {
                'codex-261208042724-dead01': {'target': 'codex', 'conversation_id': 'codex-pruned-done', 'updated_at': '2026-12-08T04:30:20Z'},
                'codex-261208050000-beef01': {'target': 'codex', 'conversation_id': 'codex-pruned-run', 'updated_at': '2026-12-08T05:00:00Z'},
                'codex-261208060000-cafe01': {'target': 'codex', 'conversation_id': 'codex-pruned-owned', 'updated_at': '2026-12-08T06:00:00Z'},
            },
        }))
        codex_mon = tm.Monitor(data=self.data, database=codex_db)
        um = p.UnifiedMonitor(self.data, codex=codex_mon, home=self.home)
        um.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        top_by_id = {t['id']: t for t in snap['tasks']}
        # Pruned completed cospan child must NOT leak to top level and must NOT be mis-attached to ag-unrelated.
        self.assertNotIn('codex-pruned-done', top_by_id)
        self.assertEqual(top_by_id['antigravity:ag-unrelated'].get('subtasks', []), [])
        # Pruned running cospan orphan remains visible at top level instead of disappearing silently.
        self.assertIn('codex-pruned-run', top_by_id)
        # A dispatch receipt in the parent's rollout can still recover a pruned child.
        self.assertNotIn('codex-pruned-owned', top_by_id)
        self.assertEqual(
            [s['id'] for s in top_by_id['codex-parent-live'].get('subtasks', [])],
            ['codex-pruned-owned'],
        )

    def test_cospan_links_persist_parent_attribution_after_job_pruning_and_restart(self):
        import task_monitor as tm
        now = int(p.time.time())
        codex_db = self.home / '.codex/state_5.sqlite'
        codex_db.parent.mkdir(parents=True, exist_ok=True)
        rollout_child = self.home / '.codex/rollout-child.jsonl'
        rollout_child.write_text(
            json.dumps({'type': 'event_msg', 'payload': {'type': 'task_started', 'turn_id': 't-child'}}) + '\n'
            + json.dumps({'type': 'event_msg', 'payload': {'type': 'task_complete', 'turn_id': 't-child'}}) + '\n'
        )
        with sqlite3.connect(codex_db) as con:
            con.execute(
                "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT, rollout_path TEXT, "
                "archived INTEGER, thread_source TEXT, attached_thread_parent_id TEXT, updated_at INTEGER)"
            )
            con.execute(
                "INSERT INTO threads VALUES (?,?,?,?,?,?,?,?,?)",
                ('codex-child-persist', '[任务] 跨淘汰子任务', '[任务] 跨淘汰子任务', '/tmp/SmartBiz',
                 str(rollout_child), 0, 'user', None, now),
            )
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'ag-real-parent', 'lastUserInput': '真实主任务',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'ag-other-parent', 'lastUserInput': '同项目其他主任务',
            'workspacePaths': ['/tmp/SmartBiz'],
        }, self.data)
        state_file = self.home / '.cospan/trajectories/SmartBiz-persist/state.json'
        state_file.parent.mkdir(parents=True, exist_ok=True)
        state_file.write_text(json.dumps({
            'jobs': [{
                'id': 'codex-261209010101-abcdef',
                'target': 'codex',
                'status': 'done',
                'model': 'gpt-6.1-sol',
                'cwd': '/tmp/SmartBiz',
                'caller_host': 'antigravity',
                'caller_session_id': 'ag-real-parent',
                'conversation_id': 'codex-child-persist',
                'started_at': '2026-12-09T01:01:01Z',
            }],
            'sessions': {
                'codex-261209010101-abcdef': {
                    'target': 'codex',
                    'conversation_id': 'codex-child-persist',
                    'updated_at': '2026-12-09T01:05:00Z',
                },
            },
        }))
        # Tick 1 observes live job and persists link in cospan-links.json.
        um1 = p.UnifiedMonitor(self.data, codex=tm.Monitor(data=self.data, database=codex_db), home=self.home)
        um1.tick()
        links_file = self.data / 'cospan-links.json'
        self.assertTrue(links_file.exists())
        self.assertEqual(
            p.read_json(links_file)['links']['codex-child-persist']['caller_session_id'],
            'ag-real-parent',
        )

        # Simulate cospan pruning the old job from jobs[] (leaving only sessions) and monitor restart.
        state_file.write_text(json.dumps({
            'jobs': [],
            'sessions': {
                'codex-261209010101-abcdef': {
                    'target': 'codex',
                    'conversation_id': 'codex-child-persist',
                    'updated_at': '2026-12-09T01:05:00Z',
                },
            },
        }))
        um2 = p.UnifiedMonitor(self.data, codex=tm.Monitor(data=self.data, database=codex_db), home=self.home)
        um2.tick()
        snap = p.read_json(self.data / 'snapshot.json')
        top_by_id = {t['id']: t for t in snap['tasks']}
        self.assertNotIn('codex-child-persist', top_by_id)
        self.assertEqual(
            [s['id'] for s in top_by_id['antigravity:ag-real-parent'].get('subtasks', [])],
            ['codex-child-persist'],
        )
        self.assertEqual(top_by_id['antigravity:ag-other-parent'].get('subtasks', []), [])
        hist_by_id = {h['id']: h for h in snap['history']}
        self.assertEqual(
            [s['id'] for s in hist_by_id['antigravity:ag-real-parent'].get('subtasks', [])],
            ['codex-child-persist'],
        )

        # Same job_id re-appearing without caller_session_id must keep cached parent attribution.
        state_file.write_text(json.dumps({
            'jobs': [{
                'id': 'codex-261209010101-abcdef',
                'target': 'codex',
                'status': 'done',
                'model': '',
                'cwd': '/tmp/SmartBiz',
                'caller_host': '',
                'caller_session_id': '',
                'conversation_id': 'codex-child-persist',
                'started_at': '2026-12-09T01:01:01Z',
            }],
        }))
        um3 = p.UnifiedMonitor(self.data, codex=tm.Monitor(data=self.data, database=codex_db), home=self.home)
        um3.tick()
        snap3 = p.read_json(self.data / 'snapshot.json')
        top3 = {t['id']: t for t in snap3['tasks']}
        self.assertEqual(
            [s['id'] for s in top3['antigravity:ag-real-parent'].get('subtasks', [])],
            ['codex-child-persist'],
        )
        self.assertEqual(top3['antigravity:ag-other-parent'].get('subtasks', []), [])

        # Cold-loading an oversized cospan-links.json enforces COSPAN_LINKS_MAX immediately.
        oversized = {
            'version': 1,
            'links': {
                f'codex-old-{i}': {
                    'id': f'codex-261201000000-{i:06x}',
                    'target': 'codex',
                    'provider': 'codex',
                    'model': 'gpt-6.1-sol',
                    'cwd': '/tmp/SmartBiz',
                    'caller_host': 'antigravity',
                    'caller_session_id': 'ag-real-parent',
                    'started': 1000 + i,
                }
                for i in range(p.COSPAN_LINKS_MAX + 30)
            },
        }
        p.atomic_json(links_file, oversized)
        loaded = p._load_cospan_links(links_file)
        self.assertEqual(len(loaded), p.COSPAN_LINKS_MAX)
        self.assertNotIn('codex-old-0', loaded)
        self.assertIn(f'codex-old-{p.COSPAN_LINKS_MAX + 29}', loaded)

    def test_antigravity_pre_tool_use_matcher_and_pending_waiting_ledger(self):
        events = setup.SPECS['antigravity'][0][2]
        self.assertIn('PreToolUse', events)
        merged = setup.merge_config({}, 'antigravity', 'antigravity', events, '/b/task_bridge.py', self.data)
        pre_group = merged['ai-task-monitor']['PreToolUse'][0]
        self.assertIn('ask_question', pre_group['matcher'])
        self.assertIn('notify_user', pre_group['matcher'])
        self.assertEqual(merged['ai-task-monitor']['PostToolUse'][0]['matcher'], '*')
        self.assertEqual(merged, setup.merge_config(merged, 'antigravity', 'antigravity', events, '/b/task_bridge.py', self.data))

        cid = 'ag-wait-1'
        now = p.time.time()
        started = bridge.receive('antigravity', 'PreInvocation', {'conversationId': cid, 'lastUserInput': '规划方案'}, self.data, now=now - 10)
        self.assertEqual(started['status'], 'running')
        # Ask question enters waiting with question kind
        waiting1 = bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': cid,
            'toolCall': {'id': 'call-q1', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 9)
        self.assertEqual(waiting1['status'], 'waiting')
        self.assertEqual(waiting1['waiting_kind'], 'question')
        # Unrelated concurrent tool finishing must NOT clear pending question
        still_waiting = bridge.receive('antigravity', 'PostToolUse', {
            'conversationId': cid,
            'toolCall': {'id': 'call-read', 'name': 'read_file', 'args': {}},
        }, self.data, now=now - 8)
        self.assertEqual(still_waiting['status'], 'waiting')
        self.assertEqual(still_waiting['waiting_kind'], 'question')
        # Matching tool finishing clears waiting back to running
        resumed = bridge.receive('antigravity', 'PostToolUse', {
            'conversationId': cid,
            'toolCall': {'id': 'call-q1', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 7)
        self.assertEqual(resumed['status'], 'running')
        self.assertEqual(resumed['waiting_kind'], '')
        # Second waiting in same conversation turn refreshes turn so old dismissal cannot swallow it
        p.atomic_json(self.data / 'dismissed.json', {waiting1['id']: waiting1['turn']})
        waiting2 = bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': cid,
            'toolCall': {'id': 'call-a2', 'name': 'write_file', 'args': {'ArtifactMetadata': {'RequestFeedback': True}}},
        }, self.data, now=now - 6)
        self.assertEqual(waiting2['status'], 'waiting')
        self.assertEqual(waiting2['waiting_kind'], 'approval')
        self.assertNotEqual(waiting2['turn'], waiting1['turn'])
        monitor = self.monitor()
        self.assertIn(waiting2['id'], monitor.entries)
        self.assertEqual(monitor.entries[waiting2['id']]['status'], 'waiting')
        # Error Stop overrides fullyIdle=False
        err_stop = bridge.receive('antigravity', 'Stop', {
            'conversationId': cid, 'fullyIdle': False, 'terminationReason': 'USER_CANCELED',
        }, self.data, now=now - 5)
        self.assertEqual(err_stop['status'], 'stopped')

    def test_antigravity_db_title_project_completion_and_error_guard(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        now = p.time.time()
        mod_iso = datetime.fromtimestamp(now - 5, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('cid-done', 'DB Fallback Title', 'CASCADE_RUN_STATUS_IDLE', 0, 0, mod_iso, mod_iso,
                     '["file:///Users/dev/Codex%E4%BB%BB%E5%8A%A1%E7%AE%A1%E7%90%86%E5%99%A8"]', '', '', 0),
                    ('cid-err', 'Errored Run', 'CASCADE_RUN_STATUS_IDLE', 0, 0, mod_iso, mod_iso, '[]', '', '', 0),
                    ('cid-wait', 'Approval Task', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, mod_iso, mod_iso, '[]', '', '', 0),
                    ('cid-arch', 'Archived Task', 'CASCADE_RUN_STATUS_IDLE', 0, 0, mod_iso, mod_iso, '[]', '', '', 0),
                ],
            )
        # Annotation title (with octal escape) takes priority over DB title and lastUserInput
        (ann_dir / 'cid-done.pbtxt').write_text(
            'title:"\\345\\217\\215\\351\\207\\215\\345\\212\\233\\344\\274\\230\\345\\214\\226"  '
            f'last_user_view_time:{{seconds:{int(now - 100)}  nanos:0}}',
            encoding='utf-8',
        )
        (ann_dir / 'cid-arch.pbtxt').write_text('title:"Archived Task"  archived:true', encoding='utf-8')
        # Error transcript guards against false completion celebration
        err_log = self.home / '.gemini/antigravity/brain/cid-err/.system_generated/logs/transcript.jsonl'
        err_log.parent.mkdir(parents=True, exist_ok=True)
        err_log.write_text(json.dumps({'type': 'ERROR_MESSAGE', 'status': 'ERROR', 'content': 'boom'}) + '\n', encoding='utf-8')

        bridge.receive('antigravity', 'Stop', {'conversationId': 'cid-done', 'lastUserInput': '请继续', 'fullyIdle': False}, self.data, now=now - 10)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'cid-err', 'lastUserInput': '出错测试'}, self.data, now=now - 10)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'cid-wait', 'lastUserInput': '等待审批'}, self.data, now=now - 10)
        bridge.receive('antigravity', 'Stop', {'conversationId': 'cid-arch', 'lastUserInput': '归档', 'fullyIdle': True}, self.data, now=now - 10)

        monitor = self.monitor()
        self.assertIn('antigravity:cid-done', monitor.entries)
        self.assertEqual(monitor.entries['antigravity:cid-done']['status'], 'completed')
        self.assertEqual(monitor.entries['antigravity:cid-done']['title'], '反重力优化')
        self.assertEqual(monitor.entries['antigravity:cid-done']['project'], 'Codex任务管理器')
        self.assertNotIn('antigravity:cid-err', monitor.entries)
        self.assertIn('antigravity:cid-wait', monitor.entries)
        self.assertEqual(monitor.entries['antigravity:cid-wait']['status'], 'waiting')
        self.assertEqual(monitor.entries['antigravity:cid-wait']['waiting_kind'], 'approval')
        self.assertNotIn('antigravity:cid-arch', monitor.entries)

    def test_antigravity_native_read_receipt_and_reopen_cycle(self):
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        cid = 'cid-read-1'
        now = p.time.time()
        # Viewed before completion -> completed reminder stays visible
        (ann_dir / f'{cid}.pbtxt').write_text(
            f'title:"任务一"  last_user_view_time:{{seconds:{int(now - 30)}  nanos:0}}',
            encoding='utf-8',
        )
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': cid, 'lastUserInput': '开始'}, self.data, now=now - 20)
        bridge.receive('antigravity', 'Stop', {'conversationId': cid, 'fullyIdle': True}, self.data, now=now - 10)
        monitor = self.monitor()
        self.assertIn('antigravity:' + cid, monitor.entries)
        self.assertEqual(monitor.entries['antigravity:' + cid]['status'], 'completed')

        # User opens conversation in Antigravity -> last_user_view_time >= completion -> auto-dismissed
        (ann_dir / f'{cid}.pbtxt').write_text(
            f'title:"任务一"  last_user_view_time:{{seconds:{int(now - 5)}  nanos:0}}',
            encoding='utf-8',
        )
        monitor.tick()
        self.assertNotIn('antigravity:' + cid, monitor.entries)
        self.assertIn('antigravity:' + cid, [h['id'] for h in monitor.history])

        # Next turn starts and completes later -> reminder reappears!
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': cid, 'lastUserInput': '第二轮'}, self.data, now=now)
        bridge.receive('antigravity', 'Stop', {'conversationId': cid, 'fullyIdle': True}, self.data, now=now + 2)
        monitor.tick()
        self.assertIn('antigravity:' + cid, monitor.entries)
        self.assertEqual(monitor.entries['antigravity:' + cid]['status'], 'completed')

        # Waiting task is NOT dismissed merely by viewing the conversation
        bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': cid, 'toolCall': {'id': 'q-9', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now + 3)
        (ann_dir / f'{cid}.pbtxt').write_text(
            f'title:"任务一"  last_user_view_time:{{seconds:{int(now + 10)}  nanos:0}}',
            encoding='utf-8',
        )
        monitor.tick()
        self.assertIn('antigravity:' + cid, monitor.entries)
        self.assertEqual(monitor.entries['antigravity:' + cid]['status'], 'waiting')

    def test_antigravity_native_discovery_without_hooks_and_completion(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        now = p.time.time()
        mod_iso = datetime.fromtimestamp(now - 2, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('native-desk', '原生发现任务', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, mod_iso, mod_iso, '[]', '', '', 0),
                    ('native-cli', 'CLI Task', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, mod_iso, mod_iso, '[]', 'CORTEX_TRAJECTORY_SOURCE_CLI', '', 0),
                    ('native-sub', 'Sub Task', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, mod_iso, mod_iso, '[]', '', 'native-desk', 1),
                ],
            )
        monitor = self.monitor()
        self.assertEqual(set(monitor.entries), {'antigravity:native-desk'})
        self.assertEqual(monitor.entries['antigravity:native-desk']['status'], 'running')

        # Transition to IDLE -> becomes completed reminder
        done_iso = datetime.fromtimestamp(now + 1, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='native-desk'", (done_iso,))
        monitor.tick()
        self.assertIn('antigravity:native-desk', monitor.entries)
        self.assertEqual(monitor.entries['antigravity:native-desk']['status'], 'completed')

        # Viewing in Antigravity dismisses it
        (ann_dir / 'native-desk.pbtxt').write_text(
            f'title:"原生发现任务"  last_user_view_time:{{seconds:{int(now + 5)}  nanos:0}}',
            encoding='utf-8',
        )
        monitor.tick()
        self.assertNotIn('antigravity:native-desk', monitor.entries)
        # Subsequent tick & restart must still preserve read history and not resurface unread
        monitor.tick()
        self.assertNotIn('antigravity:native-desk', monitor.entries)
        self.assertIn('antigravity:native-desk', [h['id'] for h in monitor.history])
        restarted = p.UnifiedMonitor(self.data, codex=None, home=self.home)
        restarted.tick()
        self.assertNotIn('antigravity:native-desk', restarted.entries)
        self.assertIn('antigravity:native-desk', [h['id'] for h in restarted.history])

    def test_antigravity_adversarial_pbtxt_transcript_stale_db_and_restart_survival(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        now = p.time.time()
        old_iso = datetime.fromtimestamp(now - 20, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        cur_iso = datetime.fromtimestamp(now - 5, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')

        # 1. pbtxt lexical safety: title containing archived:true and fake view block must NOT trigger archive/read;
        #    huge 400-digit seconds must NOT raise OverflowError.
        parsed = p._parse_pbtxt_annotation(
            'title:"Fix archived:true and last_user_view_time:{seconds:9999999999}" '
            'archived:false '
            'last_user_view_time:{seconds:' + ('9' * 400) + ' nanos:123}'
        )
        self.assertEqual(parsed.get('title'), 'Fix archived:true and last_user_view_time:{seconds:9999999999}')
        self.assertIs(parsed.get('archived'), False)
        self.assertNotIn('last_user_view_time', parsed)

        # 2. Malformed file URI must not raise ValueError
        self.assertEqual(p._antigravity_project_from_uris('["file://[bad/path"]'), '')

        # 3. Long (>9KiB) ERROR_MESSAGE line and truncated tail line must NOT be treated as 'ok'
        big_err = self.home / '.gemini/antigravity/brain/cid-big-err/.system_generated/logs/transcript.jsonl'
        big_err.parent.mkdir(parents=True, exist_ok=True)
        big_err.write_text(json.dumps({'type': 'ERROR_MESSAGE', 'status': 'ERROR', 'content': 'x' * 10000}) + '\n', encoding='utf-8')
        self.assertEqual(p._antigravity_transcript_tail_state(self.home, 'cid-big-err'), 'error')

        trunc_err = self.home / '.gemini/antigravity/brain/cid-trunc/.system_generated/logs/transcript.jsonl'
        trunc_err.parent.mkdir(parents=True, exist_ok=True)
        trunc_err.write_text('{"type":"ERROR_MESSAGE","status":"ERROR"}\n{"partial":', encoding='utf-8')
        self.assertEqual(p._antigravity_transcript_tail_state(self.home, 'cid-trunc'), 'unknown')

        # 4. Stale DB IDLE must NOT clear unresolved pending question; stale DB WAITING must NOT overwrite newer Stop;
        #    non-cospan CLI hook must be filtered; numeric cid must not crash tick.
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('cid-pending', 'Pending Q', 'CASCADE_RUN_STATUS_IDLE', 0, 0, old_iso, old_iso, '[]', '', '', 0),
                    ('cid-done-new', 'Finished Turn', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, old_iso, old_iso, '[]', '', '', 0),
                    ('cid-cli-hook', 'CLI Noise', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, cur_iso, cur_iso, '[]', 'CORTEX_TRAJECTORY_SOURCE_CLI', '', 0),
                    ('cid-persist', 'Survives Restart', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, cur_iso, cur_iso, '["file://[bad/uri"]', '', '', 0),
                ],
            )
        bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': 'cid-pending',
            'turnId': 'T-exp',
            'toolCall': {'id': 'q1', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 5)
        bridge.receive('antigravity', 'Stop', {
            'conversationId': 'cid-done-new', 'fullyIdle': True,
        }, self.data, now=now - 5)
        bridge.receive('antigravity', 'PreInvocation', {
            'conversationId': 'cid-cli-hook', 'lastUserInput': 'cli run',
        }, self.data, now=now - 5)

        monitor = self.monitor()
        self.assertEqual(monitor.entries['antigravity:cid-pending']['status'], 'waiting')
        self.assertEqual(monitor.entries['antigravity:cid-done-new']['status'], 'completed')
        self.assertNotIn('antigravity:cid-cli-hook', monitor.entries)
        self.assertIn('antigravity:cid-persist', monitor.entries)

        # 5. Native unread completion survives monitor restart
        done_iso = datetime.fromtimestamp(now + 1, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='cid-persist'", (done_iso,))
        monitor.tick()
        self.assertEqual(monitor.entries['antigravity:cid-persist']['status'], 'completed')
        restarted = p.UnifiedMonitor(self.data, codex=None, home=self.home)
        restarted.tick()
        self.assertIn('antigravity:cid-persist', restarted.entries)
        self.assertEqual(restarted.entries['antigravity:cid-persist']['status'], 'completed')

        # 6. Explicit turnId second waiting advances reminder turn while still rejecting late old Stop
        bridge.receive('antigravity', 'PostToolUse', {
            'conversationId': 'cid-pending', 'turnId': 'T-exp',
            'toolCall': {'id': 'q1', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 4)
        w2 = bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': 'cid-pending', 'turnId': 'T-exp',
            'toolCall': {'id': 'q2', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 3)
        self.assertNotEqual(w2['turn'], 'T-exp')
        self.assertTrue(w2['turn'].startswith('T-exp:w'))
        late = bridge.receive('antigravity', 'Stop', {
            'conversationId': 'cid-pending', 'turnId': 'T-old', 'fullyIdle': True,
        }, self.data, now=now - 2)
        self.assertIsNone(late)

        # 7. Missing parent_conversation_id column with nesting_depth still filters subagents
        sub_home = self.home / 'sub-schema'
        sub_db = sub_home / '.gemini/antigravity/conversation_summaries.db'
        sub_db.parent.mkdir(parents=True, exist_ok=True)
        with sqlite3.connect(sub_db) as con:
            con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT, nesting_depth INTEGER)")
            con.execute("INSERT INTO conversation_summaries VALUES ('sub-only', 1)")
        hist = {'antigravity:sub-only': p.task('antigravity', 'sub-only', 't1', 'Sub', 'running')}
        ents = dict(hist)
        err = p.reconcile_antigravity_tasks(sub_home, hist, ents)
        self.assertIsNone(err)
        self.assertNotIn('antigravity:sub-only', ents)
        self.assertNotIn('antigravity:sub-only', hist)

        # 8. Hook completed+dismissed -> missed PreInvocation & missed Stop on next DB turn still surfaces completed
        turn2_in = datetime.fromtimestamp(now + 10, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        turn2_done = datetime.fromtimestamp(now + 15, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        p.atomic_json(self.data / 'dismissed.json', {'antigravity:cid-done-new': monitor.entries['antigravity:cid-done-new']['turn'] + ':completed'})
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_RUNNING', not_fully_idle=1, last_user_input_time=?, last_modified_time=? WHERE conversation_id='cid-done-new'", (turn2_in, turn2_in))
        restarted.tick()
        self.assertEqual(restarted.entries['antigravity:cid-done-new']['status'], 'running')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='cid-done-new'", (turn2_done,))
        restarted.tick()
        self.assertIn('antigravity:cid-done-new', restarted.entries)
        self.assertEqual(restarted.entries['antigravity:cid-done-new']['status'], 'completed')

    def test_antigravity_r2_regression_invariants(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        now = p.time.time()

        # 1. Unclosed pbtxt block and out-of-range nanos must NOT emit view receipt; empty file caches cleanly
        self.assertNotIn('last_user_view_time', p._parse_pbtxt_annotation('last_user_view_time:{seconds:1700000200'))
        self.assertNotIn('last_user_view_time', p._parse_pbtxt_annotation('last_user_view_time:{seconds:1700000200 nanos:2000000000}'))
        (ann_dir / 'empty-one.pbtxt').write_text('', encoding='utf-8')
        sigs1, cache1, ch1 = p._sync_antigravity_annotations(self.home)
        sigs2, cache2, ch2 = p._sync_antigravity_annotations(self.home, sigs1, cache1)
        self.assertTrue(ch1)
        self.assertFalse(ch2)

        # 2. ERROR followed by 9000 blank newlines must still return 'error'
        ws_log = self.home / '.gemini/antigravity/brain/cid-ws-err/.system_generated/logs/transcript.jsonl'
        ws_log.parent.mkdir(parents=True, exist_ok=True)
        ws_log.write_text('{"type":"ERROR_MESSAGE","status":"ERROR"}\n' + ('\n' * 9000), encoding='utf-8')
        self.assertEqual(p._antigravity_transcript_tail_state(self.home, 'cid-ws-err'), 'error')

        # 3. New explicit turnId clears old pending even with identical user input text
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'cid-tchg', 'turnId': 'OLD', 'lastUserInput': 'same'}, self.data, now=now - 10)
        bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'cid-tchg', 'turnId': 'OLD', 'toolCall': {'id': 'q1', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 9)
        new_t = bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'cid-tchg', 'turnId': 'NEW', 'invocationNum': 1, 'lastUserInput': 'same'}, self.data, now=now - 8)
        self.assertEqual(new_t['status'], 'running')
        self.assertEqual(new_t['pending'], {})

        # 4. Native WAITING -> RUNNING -> WAITING produces stable :w2 (never :w3 -> :w2 regression)
        t0 = datetime.fromtimestamp(now - 30, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t1 = datetime.fromtimestamp(now - 20, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t2 = datetime.fromtimestamp(now - 10, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t3 = datetime.fromtimestamp(now - 5, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t4 = datetime.fromtimestamp(now + 2, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('cid-nat-w', 'Native Wait', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, t0, t0, '[]', '', '', 0),
                    ('cid-stale-w', 'Stale Wait', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, t0, t0, '[]', '', '', 0),
                    ('cid-partial', 'Partial Log', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, t0, t0, '[]', '', '', 0),
                ],
            )
        # Running hook newer than stale DB WAITING must stay running
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'cid-stale-w', 'lastUserInput': 'newer'}, self.data, now=now - 15)
        mon = self.monitor()
        self.assertEqual(mon.entries['antigravity:cid-stale-w']['status'], 'running')
        first_w_turn = mon.entries['antigravity:cid-nat-w']['turn']
        self.assertFalse(first_w_turn.endswith(':w2'))
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_RUNNING', last_modified_time=? WHERE conversation_id='cid-nat-w'", (t1,))
        mon.tick()
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_WAITING_FOR_USER', last_modified_time=? WHERE conversation_id='cid-nat-w'", (t2,))
        mon.tick()
        second_w_turn = mon.entries['antigravity:cid-nat-w']['turn']
        self.assertTrue(second_w_turn.endswith(':w2'))
        mon.tick()
        self.assertEqual(mon.entries['antigravity:cid-nat-w']['turn'], second_w_turn)

        # 5. Partial transcript line ('unknown') stays retryable and completes once log finishes
        part_log = self.home / '.gemini/antigravity/brain/cid-partial/.system_generated/logs/transcript.jsonl'
        part_log.parent.mkdir(parents=True, exist_ok=True)
        part_log.write_text('{"partial":', encoding='utf-8')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='cid-partial'", (t3,))
        mon.tick()
        self.assertEqual(mon.entries['antigravity:cid-partial']['status'], 'running')
        part_log.write_text('{"type":"PLANNER_RESPONSE","status":"DONE"}\n', encoding='utf-8')
        mon.tick()
        self.assertEqual(mon.entries['antigravity:cid-partial']['status'], 'completed')

        # 6. Cold-start DB lock restores persisted native_state as stale + tolerates malformed waiting_seq
        mon.native['antigravity:cid-partial']['waiting_seq'] = 'not-an-int'
        p.atomic_json(self.data / 'native-state.json', mon.native)
        cold = p.UnifiedMonitor(self.data, codex=None, home=self.home)
        (database.with_name(database.name + '-wal')).write_bytes(b'wal')
        with patch.object(p, 'database', side_effect=sqlite3.OperationalError('locked')):
            cold.tick()
        self.assertIn('antigravity:cid-partial', cold.entries)
        self.assertTrue(cold.entries['antigravity:cid-partial'].get('stale'))
        self.assertIn('antigravity', cold.source_errors)

        # 7. Second turn skipping RUNNING straight to IDLE still triggers new completion reminder
        (database.with_name(database.name + '-wal')).unlink()
        (ann_dir / 'cid-partial.pbtxt').write_text(f'title:"Partial Log" last_user_view_time:{{seconds:{int(now - 1)} nanos:0}}', encoding='utf-8')
        cold.tick()
        self.assertNotIn('antigravity:cid-partial', cold.entries)
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_user_input_time=?, last_modified_time=? WHERE conversation_id='cid-partial'", (t4, t4))
        cold.tick()
        self.assertIn('antigravity:cid-partial', cold.entries)
        self.assertEqual(cold.entries['antigravity:cid-partial']['status'], 'completed')

    def test_antigravity_r3_mixed_waiting_unknown_retry_and_claude_isolation(self):
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        now = p.time.time()

        # 1. Unicode superscript/circled digits in waiting_seq never raise ValueError
        self.assertEqual(p._safe_nonneg_int('²'), 0)
        self.assertEqual(p._safe_nonneg_int('①'), 0)
        self.assertEqual(p._safe_nonneg_int('42'), 42)

        # 2. Claude explicit turnId concurrent questions + unrelated tool finish keep pending intact;
        #    crossing explicit turnId (C1 -> C2 without START) clears stale pending from C1.
        bridge.receive('claude', 'PreToolUse', {'session_id': 'c-iso', 'turnId': 'T1', 'tool_name': 'AskUserQuestion', 'tool_use_id': 'q1'}, self.data, now=now - 20)
        bridge.receive('claude', 'PreToolUse', {'session_id': 'c-iso', 'turnId': 'T1', 'tool_name': 'AskUserQuestion', 'tool_use_id': 'q2'}, self.data, now=now - 19)
        cl = bridge.receive('claude', 'PostToolUse', {'session_id': 'c-iso', 'turnId': 'T1', 'tool_name': 'Read', 'tool_use_id': 'r1'}, self.data, now=now - 18)
        self.assertEqual(cl['status'], 'waiting')
        self.assertEqual(set(cl['pending'].keys()), {'q1', 'q2'})
        cl2 = bridge.receive('claude', 'PreToolUse', {'session_id': 'c-iso', 'turnId': 'T2', 'tool_name': 'AskUserQuestion', 'tool_use_id': 'q3'}, self.data, now=now - 17)
        self.assertEqual(set(cl2['pending'].keys()), {'q3'})
        cl2_done = bridge.receive('claude', 'PostToolUse', {'session_id': 'c-iso', 'turnId': 'T2', 'tool_name': 'AskUserQuestion', 'tool_use_id': 'q3'}, self.data, now=now - 16)
        self.assertEqual(cl2_done['status'], 'running')
        self.assertEqual(cl2_done['pending'], {})

        # 3. Late OLD PostToolUse cannot clobber NEW waiting; NEW direct PreToolUse starts waiting_seq=1
        bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'ag-ord', 'turnId': 'OLD', 'toolCall': {'id': 'q1', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 15)
        new_w1 = bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'ag-ord', 'turnId': 'NEW', 'toolCall': {'id': 'q2', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 14)
        self.assertEqual(new_w1['turn'], 'NEW')
        self.assertEqual(new_w1['waiting_seq'], 1)
        late_post = bridge.receive('antigravity', 'PostToolUse', {'conversationId': 'ag-ord', 'turnId': 'OLD', 'toolCall': {'id': 'q1', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 13)
        self.assertIsNone(late_post)
        bridge.receive('antigravity', 'PostToolUse', {'conversationId': 'ag-ord', 'turnId': 'NEW', 'toolCall': {'id': 'q2', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 12)
        new_w2 = bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'ag-ord', 'turnId': 'NEW', 'toolCall': {'id': 'q3', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 11)
        self.assertEqual(new_w2['turn'], 'NEW:w2')

        # 4. Hook -> DB -> Hook alternating waiting advances monotonically: TM -> TM:w2 -> TM:w3
        t0 = datetime.fromtimestamp(now - 5, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t_db_w = datetime.fromtimestamp(now - 3, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t_db_r = datetime.fromtimestamp(now - 2, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t_db_w3 = datetime.fromtimestamp(now - 1, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.execute("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                        ('ag-mix', 'Mixed Wait', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, t0, t0, '[]', '', '', 0))
        hw1 = bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'ag-mix', 'turnId': 'TM', 'toolCall': {'id': 'm1', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 6)
        self.assertEqual(hw1['turn'], 'TM')
        mon = self.monitor()
        self.assertEqual(mon.entries['antigravity:ag-mix']['turn'], 'TM')
        p.atomic_json(self.data / 'dismissed.json', {'antigravity:ag-mix': 'TM'})
        mon.tick()
        self.assertNotIn('antigravity:ag-mix', mon.entries)
        # Answer first question -> hook running, DB transitions RUNNING -> WAITING (2nd waiting discovered by DB -> TM:w2)
        bridge.receive('antigravity', 'PostToolUse', {'conversationId': 'ag-mix', 'turnId': 'TM', 'toolCall': {'id': 'm1', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 4)
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_RUNNING', last_modified_time=? WHERE conversation_id='ag-mix'", (t0,))
        mon.tick()
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_WAITING_FOR_USER', last_modified_time=? WHERE conversation_id='ag-mix'", (t_db_w,))
        mon.tick()
        self.assertEqual(mon.entries['antigravity:ag-mix']['turn'], 'TM:w2')
        p.atomic_json(self.data / 'dismissed.json', {'antigravity:ag-mix': 'TM:w2'})
        # Back to running, then 3rd waiting via hook BEFORE DB updates to WAITING -> must advance to TM:w3 immediately
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_RUNNING', last_modified_time=? WHERE conversation_id='ag-mix'", (t_db_r,))
        mon.tick()
        bridge.receive('antigravity', 'PreToolUse', {'conversationId': 'ag-mix', 'turnId': 'TM', 'toolCall': {'id': 'm2', 'name': 'ask_question', 'args': {}}}, self.data, now=now - 2)
        mon.tick()
        self.assertIn('antigravity:ag-mix', mon.entries)
        self.assertEqual(mon.entries['antigravity:ag-mix']['turn'], 'TM:w3')
        # Dismiss TM:w3 and then let DB catch up to WAITING -> must stay TM:w3 (never bump to TM:w4 or reappear)
        p.atomic_json(self.data / 'dismissed.json', {'antigravity:ag-mix': 'TM:w3'})
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_WAITING_FOR_USER', last_modified_time=? WHERE conversation_id='ag-mix'", (t_db_w3,))
        mon.tick()
        self.assertNotIn('antigravity:ag-mix', mon.entries)
        self.assertEqual(mon.native['antigravity:ag-mix']['turn'], 'TM:w3')

        # 4b. Hook completed -> dismissed/read -> 2nd turn direct IDLE with partial transcript ('unknown')
        #     must NOT resurface old turn while unknown, and MUST wake naturally once transcript finishes.
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-hretry', 'lastUserInput': 'r1'}, self.data, now=now - 30)
        h_done = bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-hretry', 'fullyIdle': True}, self.data, now=now - 20)
        h_t1 = datetime.fromtimestamp(now - 20, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        h_t2 = datetime.fromtimestamp(now + 2, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                        ('ag-hretry', 'Hook Retry', 'CASCADE_RUN_STATUS_IDLE', 0, 0, h_t1, h_t1, '[]', '', '', 0))
        (ann_dir / 'ag-hretry.pbtxt').write_text(f'title:"Hook Retry" last_user_view_time:{{seconds:{int(now - 15)} nanos:0}}', encoding='utf-8')
        mon.tick()
        self.assertNotIn('antigravity:ag-hretry', mon.entries)
        hr_log = self.home / '.gemini/antigravity/brain/ag-hretry/.system_generated/logs/transcript.jsonl'
        hr_log.parent.mkdir(parents=True, exist_ok=True)
        hr_log.write_text('{"partial":', encoding='utf-8')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_user_input_time=?, last_modified_time=? WHERE conversation_id='ag-hretry'", (h_t2, h_t2))
        mon.tick()
        self.assertNotIn('antigravity:ag-hretry', mon.entries)
        hr_log.write_text('{"type":"PLANNER_RESPONSE","status":"DONE"}\n', encoding='utf-8')
        mon.tick()
        self.assertIn('antigravity:ag-hretry', mon.entries)
        self.assertEqual(mon.entries['antigravity:ag-hretry']['status'], 'completed')
        self.assertNotEqual(mon.entries['antigravity:ag-hretry']['turn'], h_done['turn'])

        # 5. Second-turn IDLE hitting 'unknown' partial transcript does NOT consume input progress; recovers when log finishes
        t_in1 = datetime.fromtimestamp(now - 20, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        t_in2 = datetime.fromtimestamp(now + 1, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                        ('ag-retry', 'Retry Turn2', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, t_in1, t_in1, '[]', '', '', 0))
        mon.tick()
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='ag-retry'", (t0,))
        mon.tick()
        self.assertEqual(mon.entries['antigravity:ag-retry']['status'], 'completed')
        (ann_dir / 'ag-retry.pbtxt').write_text(f'title:"Retry Turn2" last_user_view_time:{{seconds:{int(now)} nanos:0}}', encoding='utf-8')
        mon.tick()
        self.assertNotIn('antigravity:ag-retry', mon.entries)
        retry_log = self.home / '.gemini/antigravity/brain/ag-retry/.system_generated/logs/transcript.jsonl'
        retry_log.parent.mkdir(parents=True, exist_ok=True)
        retry_log.write_text('{"partial":', encoding='utf-8')
        with sqlite3.connect(database) as con:
            con.execute("UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_user_input_time=?, last_modified_time=? WHERE conversation_id='ag-retry'", (t_in2, t_in2))
        mon.tick()
        self.assertNotIn('antigravity:ag-retry', mon.entries)
        retry_log.write_text('{"type":"PLANNER_RESPONSE","status":"DONE"}\n', encoding='utf-8')
        # Natural tick without clearing _ag_db_sig must wake up via pending_transcript_retry
        mon.tick()
        self.assertIn('antigravity:ag-retry', mon.entries)
        self.assertEqual(mon.entries['antigravity:ag-retry']['status'], 'completed')

    def test_antigravity_deleted_conversation_does_not_resurrect_from_hook(self):
        now = p.time.time()
        clock_now = [now]

        # 4. Pure hook environment without conversation_summaries.db keeps hook tasks intact
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-pure-hook', 'lastUserInput': '纯Hook', 'fullyIdle': True}, self.data, now=now - 300)
        pure_mon = p.UnifiedMonitor(self.data, codex=None, home=self.home, clock=lambda: clock_now[0])
        pure_mon.tick()
        self.assertIn('antigravity:ag-pure-hook', pure_mon.entries)

        # Setup DB and annotations
        database = self.home / '.gemini/antigravity/conversation_summaries.db'
        database.parent.mkdir(parents=True, exist_ok=True)
        ann_dir = self.home / '.gemini/antigravity/annotations'
        ann_dir.mkdir(parents=True, exist_ok=True)
        old_iso = datetime.fromtimestamp(now - 600, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "CREATE TABLE conversation_summaries "
                "(conversation_id TEXT, title TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, "
                "last_modified_time TEXT, last_user_input_time TEXT, workspace_uris TEXT, source TEXT, "
                "parent_conversation_id TEXT, nesting_depth INTEGER)"
            )
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('ag-del-done', '已删已完成', 'CASCADE_RUN_STATUS_IDLE', 0, 0, old_iso, old_iso, '[]', '', '', 0),
                    ('ag-del-wait', '已删待输入', 'CASCADE_RUN_STATUS_WAITING_FOR_USER', 1, 0, old_iso, old_iso, '[]', '', '', 0),
                ],
            )
        (ann_dir / 'ag-del-done.pbtxt').write_text(
            f'title:"已删已完成" last_user_view_time:{{seconds:{int(now - 100)} nanos:0}}',
            encoding='utf-8',
        )
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-del-done', 'lastUserInput': '旧已完成', 'fullyIdle': True}, self.data, now=now - 600)
        bridge.receive('antigravity', 'PreToolUse', {
            'conversationId': 'ag-del-wait', 'toolCall': {'id': 'q-del', 'name': 'ask_question', 'args': {}},
        }, self.data, now=now - 600)

        mon = p.UnifiedMonitor(self.data, codex=None, home=self.home, clock=lambda: clock_now[0])
        mon.tick()
        self.assertNotIn('antigravity:ag-del-done', mon.entries)
        self.assertIn('antigravity:ag-del-wait', mon.entries)

        # 1 & 3. User deletes the project in Antigravity (DB rows + pbtxt removed)
        with sqlite3.connect(database) as con:
            con.execute("DELETE FROM conversation_summaries WHERE conversation_id IN ('ag-del-done', 'ag-del-wait')")
        (ann_dir / 'ag-del-done.pbtxt').unlink()
        mon.tick()
        self.assertNotIn('antigravity:ag-del-done', mon.entries)
        self.assertNotIn('antigravity:ag-del-wait', mon.entries)
        self.assertIn('antigravity:ag-del-done', [h['id'] for h in mon.history])
        self.assertFalse(mon.native.get('antigravity:ag-del-done', {}).get('unread'))

        # Subsequent cold start with db_error must NOT resurrect deleted tasks via hooks or native_state
        (database.with_name(database.name + '-wal')).write_bytes(b'wal')
        cold = p.UnifiedMonitor(self.data, codex=None, home=self.home, clock=lambda: clock_now[0])
        with patch.object(p, 'database', side_effect=sqlite3.OperationalError('locked')):
            cold.tick()
        self.assertNotIn('antigravity:ag-del-done', cold.entries)
        self.assertNotIn('antigravity:ag-del-wait', cold.entries)
        (database.with_name(database.name + '-wal')).unlink()

        # 3b. Existing DB row encountering db_error still preserves task (native as stale=True, hook kept)
        cur_iso = datetime.fromtimestamp(now - 10, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.executemany(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                [
                    ('ag-alive-native', '原生保活', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, cur_iso, cur_iso, '[]', '', '', 0),
                    ('ag-alive-err', '正常保活', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, cur_iso, cur_iso, '[]', '', '', 0),
                ],
            )
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-alive-err', 'lastUserInput': '运行中'}, self.data, now=now - 10)
        mon.tick()
        self.assertIn('antigravity:ag-alive-native', mon.entries)
        self.assertIn('antigravity:ag-alive-err', mon.entries)
        (database.with_name(database.name + '-wal')).write_bytes(b'wal')
        with patch.object(p, 'database', side_effect=sqlite3.OperationalError('locked')):
            mon.tick()
        self.assertIn('antigravity:ag-alive-native', mon.entries)
        self.assertTrue(mon.entries['antigravity:ag-alive-native'].get('stale'))
        self.assertIn('antigravity:ag-alive-err', mon.entries)
        (database.with_name(database.name + '-wal')).unlink()

        # 2. Brand-new hook (< 5s) survives grace period with pending_transcript_retry, then prunes after >= 5s
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-brand-new', 'lastUserInput': '刚发起'}, self.data, now=now)
        mon.tick()
        self.assertIn('antigravity:ag-brand-new', mon.entries)
        self.assertTrue(mon.entries['antigravity:ag-brand-new'].get('pending_transcript_retry'))
        clock_now[0] = now + 6
        mon.tick()
        self.assertNotIn('antigravity:ag-brand-new', mon.entries)

        # 5. Recently read (< 5s) deleted immediately must NOT resurrect during grace period
        clock_now[0] = now + 10
        cur_iso2 = datetime.fromtimestamp(now + 9, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                ('ag-recent-read', '刚读即删', 'CASCADE_RUN_STATUS_IDLE', 0, 0, cur_iso2, cur_iso2, '[]', '', '', 0),
            )
        (ann_dir / 'ag-recent-read.pbtxt').write_text(
            f'title:"刚读即删" last_user_view_time:{{seconds:{int(now + 10)} nanos:0}}',
            encoding='utf-8',
        )
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-recent-read', 'lastUserInput': '刚读', 'fullyIdle': True}, self.data, now=now + 9)
        mon.tick()
        self.assertNotIn('antigravity:ag-recent-read', mon.entries)
        with sqlite3.connect(database) as con:
            con.execute("DELETE FROM conversation_summaries WHERE conversation_id='ag-recent-read'")
        (ann_dir / 'ag-recent-read.pbtxt').unlink()
        clock_now[0] = now + 11
        mon.tick()
        self.assertNotIn('antigravity:ag-recent-read', mon.entries)

        # 6. Confirmed deleted (tombstoned) session stays suppressed even if DB file temporarily disappears
        backup_db = database.with_name('conversation_summaries.db.bak')
        database.rename(backup_db)
        clock_now[0] = now + 12
        mon.tick()
        self.assertNotIn('antigravity:ag-del-wait', mon.entries)
        cold_no_db = p.UnifiedMonitor(self.data, codex=None, home=self.home, clock=lambda: clock_now[0])
        cold_no_db.tick()
        self.assertNotIn('antigravity:ag-del-wait', cold_no_db.entries)
        backup_db.rename(database)

        # 7. Distinct new turn 300ms after a read turn is NOT suppressed during db_error lock
        t_base = int(now) + 20
        t_first_iso = datetime.fromtimestamp(t_base, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                ('ag-two-turns', '两轮锁库', 'CASCADE_RUN_STATUS_IDLE', 0, 0, t_first_iso, t_first_iso, '[]', '', '', 0),
            )
        (ann_dir / 'ag-two-turns.pbtxt').write_text(
            f'title:"两轮锁库" last_user_view_time:{{seconds:{t_base} nanos:100000000}}',
            encoding='utf-8',
        )
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-two-turns', 'turnId': 'turn-1', 'lastUserInput': '第一轮', 'fullyIdle': True}, self.data, now=t_base)
        clock_now[0] = t_base + 0.2
        mon.tick()
        self.assertNotIn('antigravity:ag-two-turns', mon.entries)
        bridge.receive('antigravity', 'PreInvocation', {'conversationId': 'ag-two-turns', 'turnId': 'turn-2', 'lastUserInput': '第二轮'}, self.data, now=t_base + 0.25)
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-two-turns', 'turnId': 'turn-2', 'lastUserInput': '第二轮', 'fullyIdle': True}, self.data, now=t_base + 0.3)
        clock_now[0] = t_base + 1.0
        (database.with_name(database.name + '-wal')).write_bytes(b'wal')
        with patch.object(p, 'database', side_effect=sqlite3.OperationalError('locked')):
            mon.tick()
        self.assertIn('antigravity:ag-two-turns', mon.entries)
        self.assertEqual(mon.entries['antigravity:ag-two-turns']['turn'], 'turn-2')
        (database.with_name(database.name + '-wal')).unlink()

        # 8. Native-discovered running session handed off to Stop hook + read receipt, then deleted < 5s
        t_handoff = int(now) + 30
        t_handoff_iso = datetime.fromtimestamp(t_handoff - 3, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00')
        with sqlite3.connect(database) as con:
            con.execute(
                "INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                ('ag-handoff', '原生转Hook', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, t_handoff_iso, t_handoff_iso, '[]', '', '', 0),
            )
        clock_now[0] = t_handoff - 2
        mon.tick()
        self.assertEqual(mon.entries['antigravity:ag-handoff']['status'], 'running')
        with sqlite3.connect(database) as con:
            con.execute(
                "UPDATE conversation_summaries SET status='CASCADE_RUN_STATUS_IDLE', not_fully_idle=0, last_modified_time=? WHERE conversation_id='ag-handoff'",
                (datetime.fromtimestamp(t_handoff - 1, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S+00:00'),),
            )
        bridge.receive('antigravity', 'Stop', {'conversationId': 'ag-handoff', 'lastUserInput': '原生转Hook', 'fullyIdle': True}, self.data, now=t_handoff - 1)
        (ann_dir / 'ag-handoff.pbtxt').write_text(
            f'title:"原生转Hook" last_user_view_time:{{seconds:{t_handoff} nanos:0}}',
            encoding='utf-8',
        )
        clock_now[0] = t_handoff
        mon.tick()
        self.assertNotIn('antigravity:ag-handoff', mon.entries)
        with sqlite3.connect(database) as con:
            con.execute("DELETE FROM conversation_summaries WHERE conversation_id='ag-handoff'")
        (ann_dir / 'ag-handoff.pbtxt').unlink()
        clock_now[0] = t_handoff + 1
        mon.tick()
        self.assertNotIn('antigravity:ag-handoff', mon.entries)
        cold_handoff = p.UnifiedMonitor(self.data, codex=None, home=self.home, clock=lambda: clock_now[0])
        cold_handoff.tick()
        self.assertNotIn('antigravity:ag-handoff', cold_handoff.entries)


if __name__ == '__main__':
    unittest.main()
