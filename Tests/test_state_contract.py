import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Sources'))
import providers as p
import state_common as common
import task_bridge as bridge
import update_apply


class StateContractTests(unittest.TestCase):
    def test_bad_inputs_leave_healthy_sibling_visible(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            data = home / 'panel'
            for name in ('native-state', 'dismissed', 'settings', 'integrations'):
                common.atomic_json(data / (name + '.json'), [])
            for index, record in enumerate([{'provider':'cursor'}, {'id':[], 'provider':'cursor'},
                                           {'id':'bad-provider', 'provider':[]}]):
                common.atomic_json(data / 'events' / f'bad-{index}.json', record)
            bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id':'ok'}, data)
            monitor = p.UnifiedMonitor(data, home=home)
            monitor.tick()
            self.assertEqual(set(monitor.entries), {'cursor:ok'})
            common.atomic_json(data / 'integrations.json', {'cursor': [], 'claude': {'error': {}}})
            common.atomic_json(data / 'settings.json', {'disabledProviders': None})
            common.atomic_json(data / 'events' / 'weird.json', dict(id='cursor:weird', provider='cursor',
                               title=[], turn=None, status='completed', project={}, app=42))
            monitor.tick()
            tasks = common.read_json(data / 'snapshot.json')['tasks']
            self.assertEqual({item['id'] for item in tasks}, {'cursor:ok', 'cursor:weird'})
            for item in tasks:
                for field in ('title', 'turn', 'app', 'project'):
                    self.assertIsInstance(item.get(field, ''), str)

    def test_snapshot_recreation_and_commit_after_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp) / 'panel'
            monitor = p.UnifiedMonitor(data, home=Path(tmp))
            monitor.tick()
            old = monitor.last_snapshot
            path = data / 'snapshot.json'
            path.unlink()
            monitor.tick()
            self.assertEqual(common.read_json(path), old)
            bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id':'new'}, data)
            def fail_snapshot(dest, value):
                if dest == path:
                    raise OSError('simulated write failure')
                return common.atomic_json(dest, value)
            with patch.object(p, 'atomic_json', side_effect=fail_snapshot):
                with self.assertRaises(OSError):
                    monitor.tick()
                self.assertIs(monitor.last_snapshot, old)
                with self.assertRaises(OSError):
                    monitor.publish_error(ValueError())
            monitor.tick()
            self.assertEqual(common.read_json(path)['tasks'][0]['id'], 'cursor:new')
            self.assertEqual(common.read_json(path)['error'], '')

    def test_loop_retries_after_error_report_write_also_fails(self):
        import task_monitor
        with tempfile.TemporaryDirectory() as tmp, patch.object(task_monitor, 'DATA', Path(tmp)), \
                patch.object(task_monitor, 'Monitor'), patch.object(p, 'UnifiedMonitor') as initialize, \
                patch.object(sys, 'argv', ['collector', '--parent', '11']), \
                patch.object(task_monitor.os, 'getppid', side_effect=[11, 11, 1]), \
                patch.object(task_monitor.time, 'sleep'):
            monitor = initialize.return_value
            monitor.tick.side_effect = [OSError(), None]
            monitor.publish_error.side_effect = OSError()
            task_monitor.main()
            self.assertEqual(monitor.tick.call_count, 2)

    def test_strict_writer_preserves_existing_file_and_projection_is_finite(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'state'
            common.atomic_json(path, {'ok':True})
            for number in (float('nan'), float('inf'), float('-inf')):
                with self.assertRaises(ValueError):
                    common.atomic_json(path, {'bad':number})
                payload = common.build_snapshot_payload([{'updated':number}], [],
                                                        [{'last_success':number}], updated=number)
                json.dumps(payload, allow_nan=False)
            self.assertEqual(common.read_json(path), {'ok':True})
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_shared_vectors(self):
        vectors = common.read_json(Path(__file__).parent / 'fixtures/contract_vectors.json')
        for v in vectors['dismissal']:
            self.assertEqual(common.dismissal_key(v['turn'], v['status']), v['expected'])
        for v in vectors['timestamps']:
            self.assertAlmostEqual(common.parse_timestamp(v['input']), v['expected'], places=3)

    def test_process_change_and_expiry_without_file_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, data = Path(tmp) / 'home', Path(tmp) / 'data'
            home.mkdir()
            sessions = home / 'Library/Application Support/Qianwen/qwen-agent/account/projects/p/sessions'
            common.atomic_json(sessions / 'sessions.json', {'schemaVersion': 1, 'threads': [{'id': 't', 'projectId': 'p', 'title': 'test'}]})
            journal = sessions / 't/thread-events.jsonl'
            journal.parent.mkdir()
            journal.write_text(json.dumps(dict(schemaVersion=2, threadId='t', type='turn_started', turnId='one', scope='main', timestamp='2026-11-28T00:00:00Z', payload={}))+'\n')
            now, proc = [1900000000.0], [0]
            with patch.object(p.UnifiedMonitor, 'discover', lambda self: None):
                monitor = p.UnifiedMonitor(data, home=home, clock=lambda: now[0], process_probe=lambda: proc[0])
                monitor.tick()
                self.assertTrue(any(t['status'] == 'running' for t in monitor.entries.values()))
                proc[0] = float('inf'); now[0] += 3
                monitor.tick()
                self.assertFalse(any(t['status'] == 'running' for t in monitor.entries.values()))
                bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id': 'test'}, data, now=now[0])
                monitor.tick()
                self.assertIn('cursor:test', monitor.entries)
                now[0] += 86400
                monitor.tick()
                self.assertNotIn('cursor:test', monitor.entries)

    def test_error_keeps_last_projection_and_excludes_private_fields(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = p.UnifiedMonitor(Path(tmp) / 'data', home=Path(tmp))
            m.last_snapshot = common.build_snapshot_payload([
                dict(id='p', turn='t', status='running', pending={'secret': 'value'},
                     subtasks=[dict(id='c', detail='private', status='running')])], [], [{'id': 'cursor'}])
            m.publish_error(ValueError('must not publish this input'))
            result = common.read_json(m.data / 'snapshot.json')
            self.assertEqual(result['schemaVersion'], 1)
            self.assertEqual(result['sources'], [{'id': 'cursor'}])
            self.assertEqual(result['tasks'][0]['subtasks'][0]['id'], 'c')
            self.assertNotIn('private', json.dumps(result))
            self.assertNotIn('secret', json.dumps(result))
            self.assertEqual(result['error'], 'ValueError')

    def test_process_probe_error_is_source_isolated_and_hook_health_is_current(self):
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            home, data = Path(tmp) / 'home', Path(tmp) / 'data'
            home.mkdir()
            sessions = home / 'Library/Application Support/Qianwen/qwen-agent/account/projects/p/sessions'
            common.atomic_json(sessions / 'sessions.json', {'schemaVersion': 1, 'threads': []})
            bridge.receive('cursor', 'beforeSubmitPrompt', {'conversation_id': 'new-event'}, data)
            def fail(): raise subprocess.TimeoutExpired('synthetic', 1)
            with patch.object(p.UnifiedMonitor, 'discover', lambda self: None):
                monitor = p.UnifiedMonitor(data, home=home, process_probe=fail)
                monitor.tick()
                self.assertIn('cursor:new-event', monitor.entries)
                health = {v['id']: v for v in common.read_json(data / 'snapshot.json')['sources']}
                self.assertEqual(health['qianwen']['error_code'], 'process_error')
                self.assertGreater(health['cursor']['last_success'], 0)


class UpdateTransactionTests(unittest.TestCase):
    def fixture(self, root, version):
        import plistlib
        app = root / ('app-'+version+' $(injection);\'".app')
        (app / 'Contents/MacOS').mkdir(parents=True)
        (app / 'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='app', CFBundleShortVersionString=version)))
        (app / 'Contents/MacOS/app').write_text(version)
        return app

    def runner(self, fail=None):
        def run(args, **kwargs):
            if args[0].endswith('ditto'):
                if fail == 'copy': raise OSError('copy failed')
                shutil.copytree(args[1], args[2])
            elif fail == 'verify': raise OSError('signature failed')
        return run

    def test_success_and_failed_copy_or_verify_preserve_current(self):
        for failure in (None, 'copy', 'verify'):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
                if failure:
                    with self.assertRaises(OSError): update_apply.apply_update(new, old, relaunch=False, run=self.runner(failure))
                else:
                    self.assertEqual(update_apply.apply_update(new, old, relaunch=False, run=self.runner())['status'], 'applied')
                self.assertEqual((old / 'Contents/MacOS/app').read_text(), '1.0.0' if failure else '2.0.0')
                self.assertFalse(list(root.glob('*.backup-*')))
                self.assertFalse(list(root.glob('*.stage-*')))

    def test_second_rename_failure_rolls_back(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
            rename = Path.rename
            def fail_stage(path, target):
                if '.stage-' in path.name: raise OSError('second rename failed')
                return rename(path, target)
            with patch.object(Path, 'rename', fail_stage), self.assertRaises(OSError):
                update_apply.apply_update(new, old, relaunch=False, run=self.runner())
            self.assertEqual((old / 'Contents/MacOS/app').read_text(), '1.0.0')

    def test_launch_failure_and_missing_confirmation_roll_back(self):
        for kind in ('launch', 'no-ack', 'stale-ack'):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
                from unittest.mock import Mock
                child = Mock(pid=1234); child.poll.return_value = None
                calls = []
                def launch(args, **kwargs):
                    calls.append(args)
                    if len(calls) == 1 and kind == 'launch': raise OSError('launch failed')
                    if len(calls) == 1 and kind == 'stale-ack':
                        Path(args[3]).write_text(json.dumps({'token': 'old-token'}))
                    return child
                with self.assertRaises((OSError, TimeoutError)):
                    update_apply.apply_update(new, old, run=self.runner(), launch=launch, timeout=0.01, confirm_root=root)
                self.assertEqual((old / 'Contents/MacOS/app').read_text(), '1.0.0')
                self.assertEqual(len(calls), 2)

    def test_current_pid_exit_timeout_does_not_replace(self):
        import os
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
            with self.assertRaises(TimeoutError):
                update_apply.apply_update(new, old, old_pid=os.getpid(), timeout=0, run=self.runner())
            self.assertEqual((old / 'Contents/MacOS/app').read_text(), '1.0.0')

    def test_pre_swap_failure_restarts_old_app(self):
        for failure in ('copy', 'verify'):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
                calls = []
                with self.assertRaises(OSError):
                    update_apply.apply_update(new, old, run=self.runner(failure), launch=lambda args, **kw: calls.append(args))
                self.assertEqual(len(calls), 1)
                self.assertEqual(Path(calls[0][0]).read_text(), '1.0.0')

    def test_child_exit_race_does_not_interrupt_rollback(self):
        from unittest.mock import Mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
            child = Mock(pid=123); child.poll.return_value = None; child.terminate.side_effect = ProcessLookupError()
            calls = []
            def launch(args, **kw): calls.append(args); return child
            with self.assertRaises(TimeoutError):
                update_apply.apply_update(new, old, run=self.runner(), launch=launch, timeout=0.001)
            self.assertEqual((old / 'Contents/MacOS/app').read_text(), '1.0.0')
            self.assertEqual(len(calls), 2)

    def test_valid_startup_ack_commits_before_cleanup_and_cleanup_failure_stays_success(self):
        from unittest.mock import Mock
        for cleanup_failure in (False, True):
            with self.subTest(cleanup_failure=cleanup_failure), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp); old, new = self.fixture(root, '1.0.0'), self.fixture(root, '2.0.0')
                child = Mock(pid=123); child.poll.return_value = None
                def launch(args, **kw):
                    self.assertTrue(list(root.glob('*.backup-*')), 'backup must survive until acknowledgement')
                    Path(args[3]).write_text(json.dumps(dict(token=args[5], version='2.0.0', bundle=str(old.resolve()), pid=child.pid)))
                    return child
                unlink = Path.unlink
                def clean(path, **kw):
                    if cleanup_failure and path.name.startswith('update-confirm-'): raise PermissionError('synthetic cleanup failure')
                    return unlink(path, **kw)
                with patch.object(Path, 'unlink', clean):
                    result = update_apply.apply_update(new, old, run=self.runner(), launch=launch, confirm_root=root)
                self.assertEqual(result['status'], 'applied')
                self.assertEqual(result['cleanup_pending'], cleanup_failure)
                self.assertEqual((old / 'Contents/MacOS/app').read_text(), '2.0.0')
                self.assertFalse(list(root.glob('*.backup-*')))


if __name__ == '__main__':
    unittest.main()
