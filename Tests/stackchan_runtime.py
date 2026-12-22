"""Exercise the shipping monitor and hook in separate processes with an empty HOME."""
import json
import os
from pathlib import Path
import plistlib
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

    def hook(event):
        result = subprocess.run([sys.executable, '-B', 'task_bridge.py', '--provider', 'claude', '--event', event],
                                input=b'{"session_id":"runtime","tool_name":"AskUserQuestion","tool_use_id":"q"}',
                                check=True, cwd=directory, env=env, capture_output=True)
        print('hook', event, 'exit', result.returncode)

    def check(status, kinds):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if feed.is_file():
                alerts = json.loads(feed.read_text())['events']
                tasks = json.loads((data / 'snapshot.json').read_text())['tasks']
                if [task['status'] for task in tasks] == status and [a['kind'] for a in alerts] == kinds:
                    print('panel', status, 'robot', kinds, 'persisted', len(alerts))
                    return alerts
            time.sleep(.1)
        raise AssertionError((status, kinds))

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
    finally:
        process.terminate()
        process.wait(timeout=5)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        exercise(Path(tmp))
