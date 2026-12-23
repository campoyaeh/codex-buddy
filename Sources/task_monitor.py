#!/usr/bin/env python3
"""Read Codex's local event journal and publish an atomic floating-panel snapshot."""
import argparse
from bisect import bisect_right
from contextlib import closing
import fcntl
import json
import math
import os
from pathlib import Path
import sqlite3
import time

HOME = Path.home() / '.codex'
DATA = Path(os.environ.get('TASK_PANEL_DATA_DIR', str(HOME / 'task-manager')))
TERMINAL = {'task_complete', 'turn_aborted'}


# Preserve direct importlib loading used by standalone callers and tests.
import sys
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
from state_common import json_finite, read_json, atomic_json, dismissal_key, build_snapshot_payload


def plain(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return '\n'.join(x.get('text', '') for x in content if isinstance(x, dict) and isinstance(x.get('text'), str))
    return ''


def cospan_receipt(line, thread):
    """Only the completed dispatch call owns a job. Waits and quoted IDs do not."""
    if b'"McpToolCall"' not in line or b'"cospan"' not in line:
        return None
    try:
        record = json.loads(line)
        event = record['payload']
        item = event['item']
        result = item['result']
        if (record['type'] != 'event_msg' or event['type'] != 'item_completed'
                or event.get('thread_id', thread) != thread
                or item['type'] != 'McpToolCall' or item['server'] != 'cospan'
                or item['tool'] not in ('cospan_send', 'cospan_flow')
                or item['status'] != 'completed' or result.get('isError')):
            return None
        for part in result['content']:
            if not isinstance(part, dict) or part.get('type') != 'text':
                continue
            payload = json.loads(part['text'])
            job_id = payload.get('job_id')
            if item['tool'] == 'cospan_flow':
                job_id = payload.get('flow_id') or job_id
            if isinstance(job_id, str) and job_id:
                return job_id
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
        pass
    return None


def apply_record(task, record, *, delegated=False):
    if not isinstance(record, dict) or not isinstance(record.get('payload'), dict):
        return
    payload = record['payload']
    kind = payload.get('type')
    if not isinstance(kind, str):
        return
    turn = payload.get('turn_id') if isinstance(payload.get('turn_id'), str) else ''
    if record.get('type') == 'event_msg':
        if kind == 'task_started':
            if task.get('turn') != turn:
                task.update(turn=turn, status='running', detail='正在处理任务', pending={}, activity=record.get('timestamp', ''))
                attribution = payload.get('turn_attribution')
                task.pop('_delegated_exec', None)
                if delegated and isinstance(attribution, dict) and attribution.get('turn_trigger') == 'exec':
                    task['_delegated_exec'] = True
        elif kind in TERMINAL:
            if turn and task.get('turn') and turn != task['turn']:
                return
            if kind == 'turn_aborted':
                task['pending'] = {}
            task['status'] = 'waiting' if task.get('pending') else ('completed' if kind == 'task_complete' else 'stopped')
            task['detail'] = ('\n'.join(p['question'] for p in task['pending'].values()) if task.get('pending') else plain(payload.get('last_agent_message'))) or ('任务已停止' if kind == 'turn_aborted' else '处理完成，等待确认')
            task['activity'] = record.get('timestamp', '')
        elif kind == 'user_message':
            task['pending'] = {}
            task['status'] = 'running'
        return
    if record.get('type') != 'response_item':
        return
    if kind == 'message' and payload.get('role') == 'user':
        task['pending'] = {}
        task['status'] = 'running'
    if kind == 'message' and payload.get('role') == 'assistant' and task.get('status') == 'running':
        text = plain(payload.get('content'))
        if text:
            task['detail'] = text
    name = payload.get('name')
    name = name.rsplit('.', 1)[-1] if isinstance(name, str) else ''
    call = payload.get('call_id') if isinstance(payload.get('call_id'), str) else ''
    if kind == 'function_call' and name in {'request_user_input', 'request_user_input_async'}:
        # A Cospan exec worker has no interactive composer for async cards.
        # Its caller owns the conversation. Synchronous requests still block.
        if task.get('_delegated_exec') and name == 'request_user_input_async':
            return
        arguments = payload.get('arguments', '{}')
        try:
            args = json.loads(arguments) if isinstance(arguments, str) else arguments
        except ValueError:
            args = {}
        if not isinstance(args, dict) or not isinstance(args.get('questions'), list):
            return
        texts = (q.get('question', q.get('title')) for q in args['questions'] if isinstance(q, dict))
        question = '\n'.join(text for text in texts if isinstance(text, str))
        task.setdefault('pending', {})[call] = {'async': name.endswith('_async'), 'question': question}
        task['activity'] = record.get('timestamp', '')
        task['status'] = 'waiting'
        task['detail'] = question or '需要你的输入，请打开聊天处理'
    if kind == 'function_call_output':
        pending = task.get('pending', {})
        # Async tool acknowledgement is delivered before the user responds.
        if call in pending and not pending[call]['async']:
            del pending[call]
            if not pending:
                task.update(status='running', detail='已收到输入，继续处理')


def relevant_line(line):
    # Journal tool output and token records can be very large.
    return any(marker in line for marker in (
        b'"type": "task_started"', b'"type":"task_started"',
        b'"type": "task_complete"', b'"type":"task_complete"',
        b'"type": "turn_aborted"', b'"type":"turn_aborted"',
        b'"type": "user_message"', b'"type":"user_message"',
        b'"type": "message"', b'"type":"message"',
        b'"type": "function_call"', b'"type":"function_call"',
        b'"type": "function_call_output"', b'"type":"function_call_output"',
    ))


def initial_records(path):
    """Walk backwards to the latest turn boundary, without a fixed tail limit."""
    with path.open('rb') as handle:
        position = os.fstat(handle.fileno()).st_size
        while position:
            start = max(0, position - 262144)
            handle.seek(start)
            newline = handle.read(position - start).rfind(b'\n')
            if newline >= 0:
                position = start + newline + 1
                break
            position = start
        complete_size = position
        suffix = b''
        records = []
        while position:
            start = max(0, position - 262144)
            handle.seek(start)
            block = handle.read(position - start) + suffix
            lines = block.split(b'\n')
            suffix = lines.pop(0) if start else b''
            for line in reversed(lines):
                if not relevant_line(line):
                    continue
                try:
                    item = json.loads(line)
                except (ValueError, UnicodeDecodeError):
                    continue
                if not isinstance(item, dict) or not isinstance(item.get('payload'), dict):
                    continue
                records.append(item)
                payload = item['payload']
                if item.get('type') == 'event_msg' and payload.get('type') == 'task_started':
                    return reversed(records), complete_size
            position = start
        return reversed(records), complete_size


class Monitor:
    def __init__(self, data=DATA, database=HOME / 'state_5.sqlite'):
        self.data = data
        data.mkdir(parents=True, exist_ok=True)
        self.database = database
        self.entries = {}
        self.history = []
        self.cache = {}
        self.states = {}
        self.dismissed = read_json(data / 'dismissed.json', {})
        self.last_output = None
        self._db_sig = None
        self._rows_cache = []
        self._receipts_cache = {}
        self._has_receipts = False
        self._dismissed_sig = None
        self._ordered_cache = []
        self.rollout_paths = {}
        self._thread_created = {}
        self._cospan_job_cache = {}
        self.changed = True

    @staticmethod
    def _file_sig(path):
        try:
            st = path.stat()
            return (st.st_ino, st.st_size, st.st_mtime_ns)
        except OSError:
            return None

    def _scan_rollout_cospan_jobs(self, thread, filename):
        path = Path(filename)
        sig = self._file_sig(path)
        if sig is None:
            return set()
        cached = self._cospan_job_cache.get(thread)
        if cached and cached['signature'] == sig:
            return cached['jobs']
        inode, size, _ = sig
        if cached and cached['inode'] == inode and size > cached['signature'][1]:
            start = cached['offset']
            jobs = set(cached['jobs'])
        else:
            start = 0
            jobs = set()
        try:
            with path.open('rb') as handle:
                if start:
                    handle.seek(start)
                for line in handle:
                    if not line.endswith(b'\n'):
                        break
                    start += len(line)
                    job_id = cospan_receipt(line, thread)
                    if job_id:
                        jobs.add(job_id)
        except OSError:
            return jobs
        self._cospan_job_cache[thread] = {'signature': sig, 'inode': inode, 'offset': start, 'jobs': jobs}
        return jobs

    def cospan_job_owners(self, target_jobs, active_ids=None, history_ids=None):
        """Map cospan job IDs to their parent Codex thread IDs via rollout journals."""
        if not target_jobs or not self.rollout_paths:
            return {}
        remaining = set(target_jobs)
        owners = {}
        active_set = set(active_ids or ())
        # Rank older project threads close to the dispatch ahead of unrelated recent
        # history. Project and time only guide the bounded search, never attribution.
        starts = {}
        unscoped = []
        metadata = target_jobs.values() if isinstance(target_jobs, dict) else ()
        for job in metadata:
            if not job.get('started'):
                continue
            if job.get('cwd'):
                starts.setdefault(Path(job['cwd']).name, []).append(job['started'])
            else:
                # Pruned sessions retain the job ID and time but no workspace.
                unscoped.append(job['started'])
        for times in starts.values():
            times.sort()
        unscoped.sort()

        def rank(entry):
            updated = entry.get('updated', 0)
            if entry['id'] in active_set:
                return (0, -updated)
            created = self._thread_created.get(entry['id'], 0)
            for priority, times in ((1, starts.get(entry.get('project'), ())), (2, unscoped)):
                index = bisect_right(times, updated + 1)
                if index and times[index - 1] >= created - 1:
                    return (priority, -updated)
            return (3, -updated)

        candidates = [entry for entry in self.history if entry['id'] in self.rollout_paths
                      and entry['id'] in self.cache
                      and (history_ids is None or entry['id'] in history_ids or entry['id'] in active_set)]
        for entry in sorted(candidates, key=rank)[:60]:
            if not remaining:
                break
            tid = entry['id']
            found = self._scan_rollout_cospan_jobs(tid, self.rollout_paths[tid])
            matched = remaining & found
            for job_id in matched:
                owners[job_id] = tid
            remaining -= matched
        return owners

    def tick(self, publish=True, *, delegated_threads=()):
        dismissed_sig = self._file_sig(self.data / 'dismissed.json')
        dismissed_changed = dismissed_sig != self._dismissed_sig
        if dismissed_changed:
            self.dismissed = read_json(self.data / 'dismissed.json', self.dismissed)
            self._dismissed_sig = dismissed_sig
        wal_path = self.database.with_name(self.database.name + '-wal')
        db_sig = (self._file_sig(self.database), self._file_sig(wal_path))
        db_changed = db_sig != self._db_sig or self._db_sig is None
        if db_changed:
            def load_db(connection):
                has_receipts = connection.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='thread_read_receipts'").fetchone()
                receipts = dict(connection.execute('SELECT thread_id, first_unread_turn FROM thread_read_receipts')) if has_receipts else {}
                columns = {row[1] for row in connection.execute('PRAGMA table_info(threads)')}
                updated = 'updated_at * 1000' if 'updated_at' in columns else '0'
                if 'updated_at_ms' in columns:
                    updated = f'COALESCE(updated_at_ms, {updated})'
                created = 'created_at' if 'created_at' in columns else '0'
                filters = [
                    "archived=0",
                    "thread_source IN ('user','automation','agent_created_thread')",
                    "attached_thread_parent_id IS NULL",
                ]
                if 'source' in columns:
                    filters.append("(source IS NULL OR source NOT LIKE '{\"subagent\"%')")
                if 'agent_path' in columns:
                    filters.append("(agent_path IS NULL OR agent_path = '')")
                rows = connection.execute(
                    f"SELECT {updated}, id, COALESCE(NULLIF(name,''),title), cwd, rollout_path, {created} "
                    f"FROM threads WHERE {' AND '.join(filters)}"
                ).fetchall()
                return has_receipts, receipts, rows

            try:
                with closing(sqlite3.connect(self.database.as_uri() + '?mode=ro', uri=True, timeout=2)) as connection:
                    has_receipts, receipts, rows = load_db(connection)
            except sqlite3.Error:
                # SQLite can refuse a read-only open of an idle WAL-mode database
                # whose client removed the sidecars. Never ignore an existing WAL.
                if wal_path.exists():
                    raise
                before = self.database.stat()
                with closing(sqlite3.connect(self.database.as_uri() + '?mode=ro&immutable=1', uri=True)) as connection:
                    has_receipts, receipts, rows = load_db(connection)
                if wal_path.exists() or self.database.stat().st_mtime_ns != before.st_mtime_ns:
                    with closing(sqlite3.connect(self.database.as_uri() + '?mode=ro', uri=True, timeout=2)) as connection:
                        has_receipts, receipts, rows = load_db(connection)
            self._db_sig = db_sig
            self._thread_created = {thread: created for _, thread, _, _, _, created in rows
                                    if isinstance(created, (int, float))}
            rows = [(updated if isinstance(updated, (int, float)) and math.isfinite(updated) else 0,
                     thread, title if isinstance(title, str) and title.strip() else 'Codex 对话',
                     cwd if isinstance(cwd, str) else '', filename if isinstance(filename, str) else '')
                    for updated, thread, title, cwd, filename, _ in rows if isinstance(thread, str) and thread.strip()]
            self._rows_cache = rows
            self._receipts_cache = receipts
            self._has_receipts = bool(has_receipts)
            self.rollout_paths = {thread: filename for _, thread, _, _, filename in rows if filename}
            self._cospan_job_cache = {k: v for k, v in self._cospan_job_cache.items() if k in self.rollout_paths}
        else:
            rows = self._rows_cache
            receipts = self._receipts_cache
            has_receipts = self._has_receipts
        journals_changed = False
        present = set()
        for updated, thread, title, cwd, filename in rows:
            present.add(thread)
            if not filename:
                continue
            path = Path(filename)
            try:
                stat = path.stat()
            except OSError:
                continue
            signature = (stat.st_ino, stat.st_size, stat.st_mtime_ns)
            previous = self.cache.get(thread)
            delegated = thread in delegated_threads
            if previous and previous['delegated'] != delegated:
                # Job metadata may arrive after the journal. Replay this turn
                # before applying read receipts, even if the file is unchanged.
                previous = None
            if previous and previous['signature'] == signature:
                if db_changed and thread in self.states:
                    self.states[thread].update(title=' '.join(title.split()), project=Path(cwd).name)
                continue
            journals_changed = True
            task = self.states.get(thread, {'id': thread, 'pending': {}}).copy()
            try:
                if previous and previous['inode'] == stat.st_ino and stat.st_size >= previous['offset']:
                    with path.open('rb') as handle:
                        handle.seek(previous['offset'])
                        chunk = handle.read()
                    boundary = chunk.rfind(b'\n') + 1
                    records = []
                    for line in chunk[:boundary].splitlines():
                        if not relevant_line(line):
                            continue
                        try:
                            record = json.loads(line)
                            if isinstance(record, dict):
                                records.append(record)
                        except (ValueError, UnicodeDecodeError):
                            pass
                    offset = previous['offset'] + boundary
                else:
                    records, offset = initial_records(path)
                    # Reconstruct the current turn after a service restart.
                    task = {'id': thread, 'pending': {}}
            except OSError:
                continue
            for record in records:
                apply_record(task, record, delegated=delegated)
            task.update(title=' '.join(title.split()), project=Path(cwd).name)
            self.cache[thread] = {'signature': signature, 'inode': stat.st_ino, 'offset': offset, 'delegated': delegated}
            self.states[thread] = task
        self.changed = db_changed or journals_changed or dismissed_changed
        if not self.changed and not publish:
            return self._ordered_cache
        if db_changed or journals_changed:
            self.history = [dict(id=thread, title=' '.join((title or 'Codex 对话').split()),
                                 project=Path(cwd or '').name, updated=(updated or 0) / 1000,
                                 turn='', status='stopped')
                            for updated, thread, title, cwd, filename in rows]
            self.states = {key: task for key, task in self.states.items() if key in present}
            for entry in self.history:
                state = self.states.get(entry['id'], {})
                entry.update(turn=state.get('turn', ''), status=state.get('status', 'stopped'))
        self.entries = {}
        for thread, task in self.states.items():
            status = task.get('status')
            turn = task.get('turn', '')
            dismissed_key = dismissal_key(turn, status)
            if status in {'running', 'waiting', 'completed'} and self.dismissed.get(thread) == dismissed_key:
                continue
            if status == 'completed':
                # Refresh receipts even when the journal is unchanged. Existing
                # history without an unread receipt must not flood the panel.
                if has_receipts and not receipts.get(thread):
                    continue
            elif status not in {'running', 'waiting'}:
                continue
            if '_delegated_exec' in task:
                task = task.copy()
                del task['_delegated_exec']
            self.entries[thread] = task
        priority = {'waiting': 0, 'completed': 1, 'running': 2}
        ordered = sorted(self.entries.values(), key=lambda t: (priority.get(t['status'], 4), t['title']))
        self._ordered_cache = ordered
        if not publish:
            return ordered
        tasks = [{key: task.get(key, '') for key in ('id', 'turn', 'title', 'status')} for task in ordered]
        encoded = json.dumps([tasks, self.history], ensure_ascii=False, sort_keys=True)
        if encoded == self.last_output:
            try:
                os.utime(self.data / 'snapshot.json', None)
                return
            except FileNotFoundError:
                pass
        atomic_json(self.data / 'session.json', json_finite(self.entries))
        atomic_json(self.data / 'snapshot.json', build_snapshot_payload(tasks, self.history, []))
        self.last_output = encoded


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--parent', type=int)
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args()
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / 'collector.lock').open('w') as collector_lock:
        try:
            fcntl.flock(collector_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        from providers import UnifiedMonitor
        monitor = UnifiedMonitor(DATA, codex=Monitor())
        while not args.parent or os.getppid() == args.parent:
            try:
                monitor.tick()
            except Exception as error:
                try:
                    monitor.publish_error(error)
                except (OSError, ValueError, TypeError):
                    pass  # The next tick retries even if the diagnostic snapshot also failed.
            if args.once:
                break
            time.sleep(1)


if __name__ == '__main__':
    main()
