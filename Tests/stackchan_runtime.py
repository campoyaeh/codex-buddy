"""Exercise the shipping monitor and hook in separate processes with an empty HOME."""
import json
import os
from pathlib import Path
import plistlib
import sqlite3
import subprocess
import sys
import tempfile
import time
import zipfile


def exercise(directory):
    with zipfile.ZipFile(Path(__file__).resolve().parents[1] / 'build/工头喵.app.zip') as archive:
        # ditto archives can omit the UTF-8 flag for Chinese names.
        app, = [n.split('/')[0] for n in archive.namelist() if n.endswith('.app/Contents/Info.plist') and n.count('/') == 2]
        plist = plistlib.loads(archive.read(app + '/Contents/Info.plist'))
        print('packaged collector version', plist['CFBundleShortVersionString'])
        for path in archive.namelist():
            if path.startswith(app + '/Contents/Resources/') and path.endswith(('.py', 'client_registry.json')):
                (directory / Path(path).name).write_bytes(archive.read(path))

    data = directory / 'panel'
    env = dict(HOME=str(directory), TASK_PANEL_DATA_DIR=str(data), PATH='/usr/bin:/bin')
    feed = data / 'stackchan-alerts.json'

    def hook(event, provider='claude'):
        payload = dict(session_id='runtime', tool_name='AskUserQuestion', tool_use_id='q')
        if provider == 'antigravity':
            payload['lastUserInput'] = '检查设备连接与通话质量'
        result = subprocess.run([sys.executable, '-B', 'task_bridge.py', '--provider', provider, '--event', event],
                                input=json.dumps(payload).encode(),
                                check=True, cwd=directory, env=env, capture_output=True)
        print('hook', provider, event, 'exit', result.returncode)

    def check(status, kinds, children=()):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if feed.is_file():
                alerts = json.loads(feed.read_text())['events']
                tasks = json.loads((data / 'snapshot.json').read_text())['tasks']
                subs = [(s['id'], s['status']) for t in tasks for s in t.get('subtasks', [])]
                if ([task['status'] for task in tasks] == status and [a['kind'] for a in alerts] == kinds
                        and subs == list(children)):
                    print('panel', status, 'robot', kinds, 'persisted', len(alerts), 'children', subs)
                    return alerts
            time.sleep(.1)
        raise AssertionError((status, kinds, children))

    def start():
        return subprocess.Popen([sys.executable, '-B', 'task_monitor.py', '--parent', str(os.getpid())],
                                cwd=directory, env=env)

    process = start()
    try:
        check([], [])
        hook('UserPromptSubmit')
        check(['running'], [])
        hook('PreToolUse')
        wait = check(['waiting'], ['waiting'])
        hook('PostToolUse')
        check(['running'], [])
        hook('Stop')
        done = check(['completed'], ['completed'])
        assert done[0]['id'] != wait[0]['id']
        process.terminate()
        process.wait(timeout=5)
        process = start()
        check(['completed'], [])
        print('restart suppressed, separate event identities, no serial access')
        # Retire the completed fixture before introducing an unrelated parent.
        completed, = json.loads((data / 'snapshot.json').read_text())['tasks']
        (data / 'dismissed.json').write_text(json.dumps({completed['id']: completed['turn'] + ':completed'}))
        check([], [])
        hook('PreInvocation', 'antigravity')
        check(['running'], [])
        state = directory / '.cospan/trajectories/demo/state.json'
        state.parent.mkdir(parents=True)
        state.write_text(json.dumps({'jobs': [dict(id='job', target='codex', status='running',
            caller_session_id='runtime', conversation_id='worker', started_at=time.time())]}))
        journal = directory / 'worker.jsonl'

        def append(kind, **values):
            group = 'event_msg' if kind.startswith('task_') else 'response_item'
            with journal.open('a') as f:
                f.write(json.dumps(dict(type=group, timestamp=time.time(), payload=dict(type=kind, **values))) + '\n')

        append('task_started', turn_id='work', turn_attribution={'turn_trigger': 'exec'})
        append('function_call', name='request_user_input_async', call_id='card',
               arguments={'questions': [{'title': '请在设备上操作'}]})
        append('function_call_output', call_id='card', output='{"accepted":true}')
        append('function_call', name='wait', call_id='background')
        db = directory / '.codex/state_5.sqlite'
        db.parent.mkdir(exist_ok=True)
        with sqlite3.connect(db) as conn:
            conn.execute('CREATE TABLE threads (id,title,name,cwd,rollout_path,archived,thread_source,attached_thread_parent_id)')
            conn.execute("INSERT INTO threads VALUES ('worker','设备联调与日志采集','','',?,0,'user',NULL)", (str(journal),))
        print('delegated Codex async request and ACK')
        check(['running'], [], [('worker', 'running')])
        hook('PreToolUse', 'antigravity')
        check(['waiting'], ['waiting'], [('worker', 'running')])
        hook('PostToolUse', 'antigravity')
        check(['running'], [], [('worker', 'running')])
        append('task_complete', turn_id='work')
        check(['running'], [], [('worker', 'completed')])
    finally:
        process.terminate()
        process.wait(timeout=5)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        exercise(Path(tmp))
