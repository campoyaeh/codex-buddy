"""Detached, argument-only update transaction. No shell evaluation or user data IO."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import uuid


def apply_update(source, target, *, old_pid=0, relaunch=True, timeout=30,
                 confirm_root=None, run=subprocess.run, launch=subprocess.Popen):
    source, target = Path(source), Path(target)
    transaction = uuid.uuid4().hex
    stage = target.with_name(target.name + '.stage-' + transaction)
    backup = target.with_name(target.name + '.backup-' + transaction)
    confirm = Path(confirm_root or stage.parent) / ('update-confirm-' + transaction + '.json')
    backed_up = False
    installed = False
    child = None
    old_exited = False
    result = None
    try:
        if not source.is_dir() or not target.is_dir() or source.resolve() == target.resolve():
            raise ValueError('invalid application paths')
        deadline = time.monotonic() + timeout
        while old_pid:
            try:
                os.kill(old_pid, 0)
            except ProcessLookupError:
                break
            if time.monotonic() >= deadline:
                raise TimeoutError('previous application did not exit')
            time.sleep(0.1)
        old_exited = True
        run(['/usr/bin/ditto', str(source), str(stage)], check=True, capture_output=True)
        run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(stage)],
            check=True, capture_output=True)
        target.rename(backup)
        backed_up = True
        stage.rename(target)
        installed = True
        if relaunch:
            import plistlib
            info = plistlib.loads((target / 'Contents/Info.plist').read_bytes())
            child = launch([str(target / 'Contents/MacOS' / info['CFBundleExecutable']), '--watch',
                            '--update-confirm', str(confirm), '--update-token', transaction],
                           start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                if child.poll() is not None:
                    raise RuntimeError('updated application exited before confirmation')
                try:
                    ack = json.loads(confirm.read_text())
                    if (ack.get('token') == transaction and ack.get('version') == info['CFBundleShortVersionString']
                            and ack.get('bundle') == str(target.resolve()) and ack.get('pid') == child.pid):
                        break
                except (OSError, ValueError):
                    pass
                time.sleep(0.1)
            else:
                raise TimeoutError('updated application did not confirm startup')
        # Startup is the commit point. Cleanup failure must never undo a confirmed update.
        backed_up = False
        cleanup_pending = False
        try:
            shutil.rmtree(backup)
        except OSError:
            cleanup_pending = True
        result = dict(status='applied', transaction=transaction, cleanup_pending=cleanup_pending)
        return result
    except Exception:
        if child is not None and child.poll() is None:
            try:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=5)
            except ProcessLookupError:
                pass  # Exit can race with terminate/kill; rollback still must run.
        if backed_up:
            if installed and target.exists():
                shutil.rmtree(target)
            backup.rename(target)
        if relaunch and old_exited and target.is_dir():
            import plistlib
            info = plistlib.loads((target / 'Contents/Info.plist').read_bytes())
            launch([str(target / 'Contents/MacOS' / info['CFBundleExecutable']), '--watch'],
                   start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        raise
    finally:
        # Cleanup never changes the outcome of a committed update or masks its original failure.
        for cleanup in (lambda: shutil.rmtree(stage) if stage.exists() else None,
                        lambda: confirm.unlink(missing_ok=True)):
            try:
                cleanup()
            except OSError:
                if result is not None:
                    result['cleanup_pending'] = True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('source')
    parser.add_argument('target')
    parser.add_argument('old_pid', type=int)
    parser.add_argument('mount')
    parser.add_argument('temp_root')
    args = parser.parse_args()
    result_path = Path(args.temp_root) / 'result.json'
    try:
        result = apply_update(args.source, args.target, old_pid=args.old_pid, confirm_root=args.temp_root)
    except Exception as error:
        result = dict(status='failed', error_code=type(error).__name__)
    try:
        result_path.write_text(json.dumps(result))
        os.chmod(result_path, 0o600)
    except OSError:
        pass
    finally:
        subprocess.run(['/usr/bin/hdiutil', 'detach', args.mount, '-quiet'], capture_output=True)
    # Keep failure/pending-cleanup evidence; successful transactions can remove downloads.
    if result['status'] == 'applied' and not result.get('cleanup_pending'):
        shutil.rmtree(args.temp_root, ignore_errors=True)


if __name__ == '__main__':
    main()
