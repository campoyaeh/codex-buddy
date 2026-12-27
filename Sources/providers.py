"""Local, read-only adapters for the first-batch AI clients.

No client credentials, cookies, or encrypted stores are read. Completion is
derived from explicit lifecycle events, never from a quiet process or file.
"""
from contextlib import closing
from datetime import datetime
from functools import lru_cache
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import sqlite3
import subprocess
import time
from urllib.parse import quote, unquote, urlencode, urlparse


from stackchan_alerts import StackChanAlerts
from state_common import (PRODUCTS, TASK_FIELDS, json_finite, read_json, atomic_json, parse_timestamp,
                          dismissal_key, build_snapshot_payload)


def database(path):
    # mode=ro includes live WAL contents; immutable=1 would silently miss them.
    return sqlite3.connect(path.as_uri() + '?mode=ro', uri=True, timeout=0.2)


def task(provider, session, turn, title, status, **extra):
    return dict(id=provider + ':' + str(session), session=str(session), provider=provider,
                source=PRODUCTS[provider][0], turn=str(turn), title=' '.join(str(title or PRODUCTS[provider][0]).split())[:200],
                status=status, **extra)


def stored_task(value):
    """Validate records loaded from hook files and the native restart cache."""
    if not isinstance(value, dict):
        return None
    provider = value.get('provider')
    key = value.get('id')
    if not isinstance(provider, str) or provider not in PRODUCTS or not isinstance(key, str) or not key.strip():
        return None
    if value.get('status') not in ('running', 'waiting', 'completed', 'stopped'):
        return None
    entry = json_finite(value)
    for field in (TASK_FIELDS | {'session'}) - {'updated', 'stale'}:
        if field in entry and not isinstance(entry[field], str):
            entry[field] = ''
    entry['turn'] = entry.get('turn', '')
    entry['title'] = entry.get('title') or PRODUCTS[provider][0]
    if 'updated' in entry and not isinstance(entry['updated'], (int, float, str)):
        entry['updated'] = 0
    if 'stale' in entry:
        entry['stale'] = entry['stale'] is True
    return entry


_PB_ESCAPE_RE = re.compile(rb'\\([0-7]{1,3}|[abfnrtv\\"\']|x[0-9a-fA-F]{2})')
_PB_MAX_BYTES = 65536
_PB_MAX_SECONDS = 10 ** 12
_PB_MAX_NANOS = 10 ** 9
_TRANSCRIPT_MAX_SCAN_BYTES = 256 * 1024


def _decode_pbtxt_string(raw):
    if not raw:
        return ''
    data = raw.encode('utf-8', errors='surrogateescape')
    simple = {
        b'a': b'\a', b'b': b'\b', b'f': b'\f', b'n': b'\n',
        b'r': b'\r', b't': b'\t', b'v': b'\v', b'\\': b'\\',
        b'"': b'"', b"'": b"'",
    }

    def repl(match):
        token = match.group(1)
        if token in simple:
            return simple[token]
        if token.startswith(b'x'):
            return bytes([int(token[1:], 16)])
        return bytes([int(token, 8) & 0xFF])

    try:
        return _PB_ESCAPE_RE.sub(repl, data).decode('utf-8', errors='replace')
    except Exception:
        return raw


def _tokenize_pbtxt(text):
    """Lightweight lexical tokenizer for protobuf text format that skips comments and keeps strings intact."""
    tokens = []
    n = len(text)
    i = 0
    while i < n:
        ch = text[i]
        if ch in ' \t\r\n,;':
            i += 1
        elif ch == '#':
            nl = text.find('\n', i)
            i = n if nl == -1 else nl + 1
        elif ch in ':{}"\'':
            if ch in '"\'':
                quote_ch = ch
                i += 1
                start = i
                buf = []
                while i < n:
                    c = text[i]
                    if c == '\\' and i + 1 < n:
                        buf.append(text[start:i])
                        buf.append(text[i:i + 2])
                        i += 2
                        start = i
                    elif c == quote_ch:
                        buf.append(text[start:i])
                        i += 1
                        break
                    else:
                        i += 1
                else:
                    buf.append(text[start:i])
                tokens.append(('STR', ''.join(buf)))
            else:
                tokens.append((ch, ch))
                i += 1
        else:
            start = i
            while i < n and text[i] not in ' \t\r\n,;:{}#"\'':
                i += 1
            tokens.append(('ID', text[start:i]))
    return tokens


def _parse_pbtxt_annotation(text):
    """Parse only top-level title, archived, and last_user_view_time fields from pbtxt."""
    tokens = _tokenize_pbtxt(text)
    info = {}
    i = 0
    n = len(tokens)
    depth = 0
    while i < n:
        kind, val = tokens[i]
        if kind == '{':
            depth += 1
            i += 1
            continue
        if kind == '}':
            depth = max(0, depth - 1)
            i += 1
            continue
        if depth == 0 and kind == 'ID':
            field = val
            j = i + 1
            if j < n and tokens[j][0] == ':':
                j += 1
            if field == 'title' and j < n and tokens[j][0] == 'STR':
                parts = []
                while j < n and tokens[j][0] == 'STR':
                    parts.append(_decode_pbtxt_string(tokens[j][1]))
                    j += 1
                title = ' '.join(''.join(parts).split())[:200]
                if title:
                    info['title'] = title
                i = j
                continue
            if field == 'archived' and j < n and tokens[j][0] == 'ID':
                if tokens[j][1] in ('true', 'True', '1'):
                    info['archived'] = True
                elif tokens[j][1] in ('false', 'False', '0'):
                    info['archived'] = False
                i = j + 1
                continue
            if field == 'last_user_view_time' and j < n and tokens[j][0] == '{':
                j += 1
                secs = None
                nanos = 0
                valid_view = True
                sub_depth = 1
                while j < n and sub_depth > 0:
                    tk, tv = tokens[j]
                    if tk == '{':
                        sub_depth += 1
                        j += 1
                    elif tk == '}':
                        sub_depth -= 1
                        j += 1
                    elif sub_depth == 1 and tk == 'ID' and tv in ('seconds', 'nanos'):
                        k = j + 1
                        if k < n and tokens[k][0] == ':':
                            k += 1
                        if k < n and tokens[k][0] == 'ID' and tokens[k][1].isascii() and tokens[k][1].isdigit() and len(tokens[k][1]) <= 18:
                            num = int(tokens[k][1])
                            if tv == 'seconds':
                                if 0 < num < _PB_MAX_SECONDS:
                                    secs = num
                                else:
                                    valid_view = False
                            elif tv == 'nanos':
                                if 0 <= num < _PB_MAX_NANOS:
                                    nanos = num
                                else:
                                    valid_view = False
                            j = k + 1
                        else:
                            valid_view = False
                            j = k + 1 if k < n else n
                    else:
                        j += 1
                if sub_depth == 0 and valid_view and secs is not None:
                    info['last_user_view_time'] = secs + nanos / 1e9
                i = j
                continue
        i += 1
    return info


def _read_antigravity_annotation(path):
    try:
        with path.open('rb') as f:
            raw = f.read(_PB_MAX_BYTES + 1)
    except OSError:
        return {}
    if len(raw) > _PB_MAX_BYTES:
        return {}
    try:
        return _parse_pbtxt_annotation(raw.decode('utf-8', errors='replace'))
    except Exception:
        return {}


def _sync_antigravity_annotations(home, prev_sigs=None, prev_cache=None):
    """Incrementally sync Antigravity annotations, re-parsing only changed .pbtxt files."""
    ann_dir = home / '.gemini/antigravity/annotations'
    if not ann_dir.is_dir():
        changed = bool(prev_sigs) or bool(prev_cache)
        return {}, {}, changed
    prev_sigs = prev_sigs if isinstance(prev_sigs, dict) else {}
    prev_cache = prev_cache if isinstance(prev_cache, dict) else {}
    next_sigs = {}
    next_cache = {}
    changed = False
    try:
        with os.scandir(ann_dir) as it:
            for entry in it:
                if not entry.name.endswith('.pbtxt'):
                    continue
                cid = entry.name[:-6]
                if not cid or len(cid) > 512:
                    continue
                try:
                    st = entry.stat()
                except OSError:
                    continue
                sig = (st.st_ino, st.st_size, st.st_mtime_ns)
                next_sigs[cid] = sig
                if prev_sigs.get(cid) == sig and cid in prev_cache:
                    next_cache[cid] = prev_cache[cid]
                else:
                    next_cache[cid] = _read_antigravity_annotation(Path(entry.path))
                    changed = True
    except OSError:
        return prev_sigs, prev_cache, False
    if len(next_sigs) != len(prev_sigs) or set(next_sigs) != set(prev_sigs):
        changed = True
    return next_sigs, next_cache, changed


def _load_antigravity_annotations(home):
    _, cache, _ = _sync_antigravity_annotations(home)
    return cache


def _antigravity_project_from_uris(raw_uris):
    if not raw_uris or not isinstance(raw_uris, str):
        return ''
    try:
        uris = json.loads(raw_uris)
    except Exception:
        return ''
    if not isinstance(uris, list):
        return ''
    for uri in uris:
        if not isinstance(uri, str) or not uri.startswith('file://'):
            continue
        try:
            parsed = urlparse(uri)
        except ValueError:
            continue
        decoded = unquote(parsed.path or '').rstrip('/')
        if decoded:
            name = Path(decoded).name
            if name:
                return name
    return ''


def _antigravity_transcript_tail_state(home, cid):
    """Return 'ok', 'error', or 'unknown' by inspecting the complete last non-empty JSONL line."""
    if not isinstance(cid, str) or not cid or len(cid) > 512 or '/' in cid or '\\' in cid or '..' in cid:
        return 'ok'
    path = home / '.gemini/antigravity/brain' / cid / '.system_generated/logs/transcript.jsonl'
    try:
        size = path.stat().st_size
    except OSError:
        return 'ok'
    if size <= 0:
        return 'ok'
    try:
        with path.open('rb') as f:
            chunk_size = 8192
            while True:
                read_len = min(size, chunk_size)
                f.seek(size - read_len)
                data = f.read(read_len)
                stripped = data.rstrip(b'\r\n \t')
                if not stripped:
                    if read_len >= size:
                        return 'ok'
                    if chunk_size >= _TRANSCRIPT_MAX_SCAN_BYTES:
                        return 'unknown'
                    chunk_size = min(_TRANSCRIPT_MAX_SCAN_BYTES, chunk_size * 2)
                    continue
                nl = stripped.rfind(b'\n')
                if nl != -1:
                    last_line = stripped[nl + 1:]
                    break
                if read_len >= size:
                    last_line = stripped
                    break
                if chunk_size >= _TRANSCRIPT_MAX_SCAN_BYTES:
                    return 'unknown'
                chunk_size = min(_TRANSCRIPT_MAX_SCAN_BYTES, chunk_size * 2)
    except OSError:
        return 'unknown'
    try:
        record = json.loads(last_line.decode('utf-8'))
    except Exception:
        return 'unknown'
    if not isinstance(record, dict):
        return 'unknown'
    if record.get('type') == 'ERROR_MESSAGE' or record.get('status') == 'ERROR':
        return 'error'
    return 'ok'


def _safe_nonneg_int(value):
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return value if 0 <= value <= 1000000 else 0
    if isinstance(value, str) and value.isascii() and value.isdigit() and len(value) <= 7:
        try:
            val = int(value)
            return val if val <= 1000000 else 0
        except ValueError:
            return 0
    return 0


def _is_valid_antigravity_cid(cid):
    return isinstance(cid, str) and 0 < len(cid) <= 512


def _antigravity_turn_for_waiting(base_turn, waiting_seq):
    return f'{base_turn}:w{waiting_seq}' if waiting_seq > 1 else base_turn


def _persisted_suppresses_antigravity_hook(persisted, entry):
    if not isinstance(persisted, dict):
        return False
    persisted_turn = str(persisted.get('base_turn') or persisted.get('turn') or '')
    entry_turn = str(entry.get('base_turn') or entry.get('turn') or '')
    if persisted_turn and entry_turn and persisted_turn != entry_turn:
        return False
    persisted_updated = parse_timestamp(persisted.get('updated'))
    entry_updated = parse_timestamp(entry.get('updated'))
    if persisted_updated < entry_updated:
        return False
    if persisted.get('status') == 'stopped':
        return True
    if entry.get('status') == 'completed' and persisted.get('status') == 'completed' and not persisted.get('unread'):
        return True
    return False


def reconcile_antigravity_tasks(home, history, entries=None, annotations=None,
                                native_state=None, previous_entries=None,
                                cospan_jobs=None, now=None):
    ann_map = annotations if isinstance(annotations, dict) else _load_antigravity_annotations(home)
    tasks = [(key, entry) for key, entry in list(history.items()) if entry.get('provider') == 'antigravity']
    path = home / '.gemini/antigravity/conversation_summaries.db'
    now = now if now is not None else time.time()
    cospan_jobs = cospan_jobs if isinstance(cospan_jobs, dict) else {}
    children = set()
    db_rows = {}
    has_status_cols = False
    db_error = None
    if path.is_file():
        def load(connection):
            columns = {row[1] for row in connection.execute('PRAGMA table_info(conversation_summaries)')}
            has_parent = 'parent_conversation_id' in columns
            has_depth = 'nesting_depth' in columns
            loaded_children = set()
            if 'conversation_id' in columns and (has_parent or has_depth):
                parent_expr = 'parent_conversation_id' if has_parent else "''"
                depth_expr = 'COALESCE(nesting_depth, 0)' if has_depth else '0'
                where_parts = []
                if has_parent:
                    where_parts.append("(parent_conversation_id IS NOT NULL AND parent_conversation_id <> '')")
                if has_depth:
                    where_parts.append("COALESCE(nesting_depth, 0) > 0")
                child_query = (
                    f"SELECT conversation_id, {parent_expr}, {depth_expr} "
                    f"FROM conversation_summaries WHERE {' OR '.join(where_parts)}"
                )
                for cid, parent, depth in connection.execute(child_query):
                    if not _is_valid_antigravity_cid(cid):
                        continue
                    try:
                        depth_val = int(depth) if depth is not None else 0
                    except (ValueError, TypeError):
                        depth_val = 0
                    if (isinstance(parent, str) and parent and parent != cid) or depth_val > 0:
                        loaded_children.add(cid)
            status_ok = {'status', 'not_fully_idle', 'killed'}.issubset(columns)
            rows = {}
            if 'conversation_id' in columns:
                tracked_ids = {entry.get('session') for _, entry in tasks if _is_valid_antigravity_cid(entry.get('session'))}
                if entries is not None:
                    tracked_ids.update(
                        e.get('session') for e in entries.values()
                        if e.get('provider') == 'antigravity' and _is_valid_antigravity_cid(e.get('session'))
                    )
                if previous_entries:
                    tracked_ids.update(
                        e.get('session') for e in previous_entries.values()
                        if e.get('provider') == 'antigravity' and _is_valid_antigravity_cid(e.get('session'))
                    )
                if isinstance(native_state, dict):
                    tracked_ids.update(
                        e.get('session') for e in native_state.values()
                        if isinstance(e, dict) and e.get('provider') == 'antigravity' and _is_valid_antigravity_cid(e.get('session'))
                    )
                title_col = 'title' if 'title' in columns else "''"
                status_col = 'status' if 'status' in columns else "''"
                nfi_col = 'not_fully_idle' if 'not_fully_idle' in columns else '0'
                killed_col = 'killed' if 'killed' in columns else '0'
                mod_col = 'last_modified_time' if 'last_modified_time' in columns else "''"
                input_col = 'last_user_input_time' if 'last_user_input_time' in columns else "''"
                uris_col = 'workspace_uris' if 'workspace_uris' in columns else "''"
                source_col = 'source' if 'source' in columns else "''"
                select_cols = (
                    f"SELECT conversation_id, {title_col}, {status_col}, {nfi_col}, {killed_col}, "
                    f"{mod_col}, {input_col}, {uris_col}, {source_col} FROM conversation_summaries"
                )
                clauses = []
                params = []
                if tracked_ids:
                    placeholders = ','.join('?' for _ in tracked_ids)
                    clauses.append(f"conversation_id IN ({placeholders})")
                    params.extend(tracked_ids)
                if status_ok:
                    clauses.append("(status <> 'CASCADE_RUN_STATUS_IDLE' OR not_fully_idle = 1)")
                if clauses:
                    query = f"{select_cols} WHERE {' OR '.join(clauses)}"
                    for row in connection.execute(query, params):
                        cid = row[0]
                        if _is_valid_antigravity_cid(cid) and cid not in loaded_children:
                            rows[cid] = {
                                'title': row[1] if isinstance(row[1], str) else '',
                                'status': row[2] if isinstance(row[2], str) else '',
                                'not_fully_idle': bool(row[3]),
                                'killed': bool(row[4]),
                                'modified': row[5] if isinstance(row[5], (str, int, float)) else '',
                                'last_user_input_time': row[6] if isinstance(row[6], (str, int, float)) else '',
                                'workspace_uris': row[7] if isinstance(row[7], str) else '',
                                'source': row[8] if isinstance(row[8], str) else '',
                            }
            return loaded_children, rows, status_ok

        try:
            with closing(database(path)) as connection:
                children, db_rows, has_status_cols = load(connection)
        except sqlite3.Error as first_err:
            wal = path.with_name(path.name + '-wal')
            if wal.exists():
                db_error = type(first_err).__name__
            else:
                try:
                    before = path.stat()
                    with closing(sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True)) as connection:
                        loaded_children, loaded_rows, loaded_status_ok = load(connection)
                    if not wal.exists() and path.stat().st_mtime_ns == before.st_mtime_ns:
                        children, db_rows, has_status_cols = loaded_children, loaded_rows, loaded_status_ok
                    else:
                        db_error = type(first_err).__name__
                except (OSError, sqlite3.Error) as second_err:
                    db_error = type(second_err).__name__

    if db_error:
        # Preserve previously known Antigravity tasks (both warm previous_entries
        # and cold-start persisted native_state) as stale, while still applying
        # known archive flags and native read receipts.
        if entries is not None:
            def _restore_stale(key, prev, require_unread):
                if not isinstance(prev, dict) or prev.get('provider') != 'antigravity':
                    return
                cid = prev.get('session')
                if not _is_valid_antigravity_cid(cid):
                    return
                ann = ann_map.get(cid, {})
                stale_copy = dict(prev, stale=True)
                history.setdefault(key, dict(stale_copy))
                if key in entries or ann.get('archived'):
                    return
                status = stale_copy.get('status')
                if status == 'completed':
                    view_ts = ann.get('last_user_view_time', 0.0)
                    done_ts = parse_timestamp(stale_copy.get('updated'))
                    if view_ts > 0 and done_ts > 0 and view_ts >= done_ts:
                        return
                    if not require_unread or stale_copy.get('unread'):
                        entries[key] = stale_copy
                elif status in ('running', 'waiting'):
                    entries[key] = stale_copy

            # Filter already-loaded hook entries against known archive/read receipts as well.
            for key, entry in list(entries.items()):
                if entry.get('provider') != 'antigravity':
                    continue
                cid = entry.get('session')
                if not _is_valid_antigravity_cid(cid):
                    continue
                ann = ann_map.get(cid, {})
                if ann.get('archived'):
                    entries.pop(key, None)
                    continue
                if entry.get('status') == 'completed':
                    view_ts = ann.get('last_user_view_time', 0.0)
                    done_ts = parse_timestamp(entry.get('updated'))
                    if view_ts > 0 and done_ts > 0 and view_ts >= done_ts:
                        entries.pop(key, None)
                        continue
                persisted = native_state.get(key) if isinstance(native_state, dict) and isinstance(native_state.get(key), dict) else None
                if _persisted_suppresses_antigravity_hook(persisted, entry):
                    entries.pop(key, None)
                    continue

            if previous_entries:
                for key, prev in previous_entries.items():
                    _restore_stale(key, prev, require_unread=False)
            if isinstance(native_state, dict):
                for key, prev in native_state.items():
                    _restore_stale(key, prev, require_unread=True)
        return db_error

    # 1. Remove nested Antigravity subagent conversations and non-cospan CLI sessions.
    for key, entry in list(history.items()):
        if entry.get('provider') != 'antigravity':
            continue
        cid = entry.get('session')
        row = db_rows.get(cid) if _is_valid_antigravity_cid(cid) else None
        is_non_cospan_cli = bool(row and row['source'] == 'CORTEX_TRAJECTORY_SOURCE_CLI' and key not in cospan_jobs)
        if cid in children or is_non_cospan_cli:
            history.pop(key, None)
            if entries is not None:
                entries.pop(key, None)
            if isinstance(native_state, dict):
                native_state.pop(key, None)

    # 2. Restore & reconcile persisted native Antigravity sessions (for restart survival
    #    and history retention) and discover new active desktop sessions that missed hooks.
    reconciled_native_keys = set()
    if entries is not None and has_status_cols:
        # First handle sessions already persisted in native_state that have no newer hook entry.
        if isinstance(native_state, dict):
            for key, prev in list(native_state.items()):
                if not isinstance(prev, dict) or prev.get('provider') != 'antigravity':
                    continue
                cid = prev.get('session')
                if not _is_valid_antigravity_cid(cid) or cid in children:
                    native_state.pop(key, None)
                    continue
                if key in entries:
                    hook_updated = parse_timestamp(entries[key].get('updated'))
                    prev_native_updated = parse_timestamp(prev.get('updated'))
                    if hook_updated >= prev_native_updated - 0.5:
                        continue
                    # Persisted native state tracked a newer turn after a stale hook; let native state take over.
                    entries.pop(key, None)
                row = db_rows.get(cid)
                ann = ann_map.get(cid, {})
                if row and row['source'] == 'CORTEX_TRAJECTORY_SOURCE_CLI' and key not in cospan_jobs:
                    native_state.pop(key, None)
                    continue
                if not row:
                    # Session no longer in DB: keep history only if still valid, drop unread active.
                    history.setdefault(key, dict(prev))
                    if prev.get('unread') or prev.get('pending_transcript_retry') or prev.get('status') in ('running', 'waiting'):
                        updated_prev = dict(prev, unread=False, pending_transcript_retry=False)
                        if prev.get('status') in ('running', 'waiting'):
                            updated_prev['status'] = 'stopped'
                        native_state[key] = updated_prev
                    continue
                mod_ts = parse_timestamp(row['modified'])
                input_ts = parse_timestamp(row['last_user_input_time'])
                prev_updated = parse_timestamp(prev.get('updated'))
                prev_input_ts = parse_timestamp(prev.get('last_user_input_ts'))
                prev_status = prev.get('status')
                db_status = row['status']
                is_waiting_db = isinstance(db_status, str) and 'WAITING' in db_status.upper()
                is_running_db = (db_status == 'CASCADE_RUN_STATUS_RUNNING') or row['not_fully_idle']
                is_idle = db_status == 'CASCADE_RUN_STATUS_IDLE' and not row['not_fully_idle']

                prev_base_turn = str(prev.get('base_turn') or prev.get('turn') or f'ag:{int(input_ts or mod_ts)}')
                waiting_seq = _safe_nonneg_int(prev.get('waiting_seq'))
                new_input_turn = bool(input_ts and prev_input_ts and input_ts > prev_input_ts)
                next_base_turn = f'ag:{int(input_ts * 1000)}' if new_input_turn else prev_base_turn
                next_waiting_seq = 0 if new_input_turn else waiting_seq

                cur = dict(prev)
                db_is_fresh = bool(mod_ts and mod_ts >= prev_updated)
                commit_input_progress = True
                cur['pending_transcript_retry'] = False
                if row['killed']:
                    cur['status'] = 'stopped'
                    cur['waiting_kind'] = ''
                    cur['unread'] = False
                elif is_waiting_db:
                    if db_is_fresh:
                        w_seq = next_waiting_seq
                        if prev_status != 'waiting' or new_input_turn:
                            w_seq += 1
                        elif w_seq == 0:
                            w_seq = 1
                        cur['base_turn'] = next_base_turn
                        cur['waiting_seq'] = w_seq
                        cur['turn'] = _antigravity_turn_for_waiting(next_base_turn, w_seq)
                        cur['status'] = 'waiting'
                        cur['waiting_kind'] = cur.get('waiting_kind') or 'approval'
                        cur['updated'] = max(prev_updated, mod_ts)
                        cur['unread'] = False
                    else:
                        commit_input_progress = False
                elif is_running_db:
                    if db_is_fresh:
                        cur['base_turn'] = next_base_turn
                        cur['waiting_seq'] = next_waiting_seq
                        cur['turn'] = next_base_turn
                        cur['status'] = 'running'
                        cur['waiting_kind'] = ''
                        cur['updated'] = max(prev_updated, mod_ts)
                        cur['unread'] = False
                    else:
                        commit_input_progress = False
                elif is_idle:
                    if prev_status in ('running', 'waiting'):
                        if db_is_fresh:
                            tail_state = _antigravity_transcript_tail_state(home, cid)
                            if tail_state == 'ok':
                                cur['status'] = 'completed'
                                cur['base_turn'] = next_base_turn
                                cur['turn'] = next_base_turn
                                cur['waiting_seq'] = next_waiting_seq
                                cur['waiting_kind'] = ''
                                cur['updated'] = max(prev_updated, mod_ts)
                                cur['unread'] = True
                            elif tail_state == 'error':
                                cur['status'] = 'stopped'
                                cur['waiting_kind'] = ''
                                cur['unread'] = False
                            else:
                                cur['pending_transcript_retry'] = True
                                commit_input_progress = False
                        else:
                            commit_input_progress = False
                    elif prev_status == 'completed':
                        if new_input_turn and db_is_fresh:
                            # Missed intermediate RUNNING sample on a brand-new turn that already completed.
                            tail_state = _antigravity_transcript_tail_state(home, cid)
                            if tail_state == 'ok':
                                cur['status'] = 'completed'
                                cur['base_turn'] = next_base_turn
                                cur['turn'] = next_base_turn
                                cur['waiting_seq'] = 0
                                cur['waiting_kind'] = ''
                                cur['updated'] = max(prev_updated, mod_ts)
                                cur['unread'] = True
                            elif tail_state == 'error':
                                cur['status'] = 'stopped'
                                cur['waiting_kind'] = ''
                                cur['unread'] = False
                            else:
                                # Keep prev_input_ts untouched and mark retry so fast-path wakes next tick.
                                cur['pending_transcript_retry'] = True
                                commit_input_progress = False
                        else:
                            cur['updated'] = max(prev_updated, mod_ts)
                if commit_input_progress:
                    cur['last_user_input_ts'] = max(prev_input_ts, input_ts)

                if ann.get('archived'):
                    cur['unread'] = False
                elif cur.get('status') == 'completed':
                    view_ts = ann.get('last_user_view_time', 0.0)
                    done_ts = max(parse_timestamp(cur.get('updated')), mod_ts)
                    if view_ts > 0 and done_ts > 0 and view_ts >= done_ts:
                        cur['unread'] = False

                native_state[key] = cur
                history[key] = dict(cur)
                if not ann.get('archived') and (
                    cur['status'] in ('running', 'waiting')
                    or (cur['status'] == 'completed' and cur.get('unread'))
                ):
                    if cur['status'] not in ('running', 'waiting') or not mod_ts or now - mod_ts < 86400:
                        entries[key] = dict(cur)
                        reconciled_native_keys.add(key)

        # Next discover brand-new active desktop sessions not yet in entries or native_state.
        for cid, row in db_rows.items():
            key = 'antigravity:' + cid
            if key in entries or (isinstance(native_state, dict) and key in native_state):
                continue
            if row['source'] == 'CORTEX_TRAJECTORY_SOURCE_CLI' and key not in cospan_jobs:
                continue
            ann = ann_map.get(cid, {})
            if ann.get('archived') or row['killed']:
                continue
            db_status = row['status']
            is_waiting_db = isinstance(db_status, str) and 'WAITING' in db_status.upper()
            is_running_db = (db_status == 'CASCADE_RUN_STATUS_RUNNING') or row['not_fully_idle']
            mod_ts = parse_timestamp(row['modified'])
            if is_waiting_db or is_running_db:
                if mod_ts and now - mod_ts >= 86400:
                    continue
                if key in history and history[key].get('status') == 'stopped':
                    if mod_ts <= parse_timestamp(history[key].get('updated')) + 1:
                        continue
                title = ann.get('title') or row['title'] or PRODUCTS['antigravity'][0]
                project = _antigravity_project_from_uris(row['workspace_uris'])
                input_ts = parse_timestamp(row['last_user_input_time'])
                base_turn = f'ag:{int((input_ts or mod_ts) * 1000)}'
                waiting_seq = 1 if is_waiting_db else 0
                status = 'waiting' if is_waiting_db else 'running'
                discovered = task('antigravity', cid, base_turn, title, status,
                                  updated=mod_ts or now, navigation='application',
                                  app=PRODUCTS['antigravity'][1][0],
                                  project=project,
                                  waiting_kind='approval' if is_waiting_db else '',
                                  base_turn=base_turn, waiting_seq=waiting_seq,
                                  last_user_input_ts=input_ts, unread=False)
                entries[key] = discovered
                history[key] = dict(discovered)
                reconciled_native_keys.add(key)
                if isinstance(native_state, dict):
                    native_state[key] = dict(discovered)
            elif previous_entries and key in previous_entries:
                prev = previous_entries[key]
                prev_status = prev.get('status')
                prev_updated = parse_timestamp(prev.get('updated'))
                if (prev_status in ('running', 'waiting')
                        and db_status == 'CASCADE_RUN_STATUS_IDLE'
                        and not row['not_fully_idle']
                        and mod_ts and mod_ts >= prev_updated
                        and _antigravity_transcript_tail_state(home, cid) == 'ok'):
                    rebuilt = dict(prev)
                    rebuilt['status'] = 'completed'
                    rebuilt['waiting_kind'] = ''
                    rebuilt['updated'] = max(prev_updated, mod_ts)
                    rebuilt['unread'] = True
                    entries[key] = rebuilt
                    history[key] = dict(rebuilt)
                    reconciled_native_keys.add(key)
                    if isinstance(native_state, dict):
                        native_state[key] = dict(rebuilt)

    # 3. Enrich titles & projects from annotations and conversation_summaries.
    for container in (history, entries):
        if container is None:
            continue
        for key, entry in container.items():
            if entry.get('provider') != 'antigravity':
                continue
            cid = entry.get('session')
            if not _is_valid_antigravity_cid(cid):
                continue
            ann = ann_map.get(cid, {})
            row = db_rows.get(cid, {})
            best_title = ann.get('title') or row.get('title')
            if best_title:
                entry['title'] = ' '.join(str(best_title).split())[:200]
            if not entry.get('project') and row.get('workspace_uris'):
                project = _antigravity_project_from_uris(row['workspace_uris'])
                if project:
                    entry['project'] = project

    # 4. Reconcile hook-sourced active Antigravity task states and native read receipts.
    if entries is not None:
        for key, entry in list(entries.items()):
            if entry.get('provider') != 'antigravity':
                continue
            cid = entry.get('session')
            if not _is_valid_antigravity_cid(cid):
                continue
            ann = ann_map.get(cid, {})
            if ann.get('archived'):
                entries.pop(key, None)
                if isinstance(native_state, dict) and key in native_state:
                    native_state[key]['unread'] = False
                continue
            if key in reconciled_native_keys:
                # Already reconciled and persisted in step 2; avoid double-advancing waiting_seq.
                continue
            row = db_rows.get(cid) if has_status_cols else None
            event_ts = parse_timestamp(entry.get('updated'))
            mod_ts = parse_timestamp(row['modified']) if row else 0.0
            input_ts = parse_timestamp(row['last_user_input_time']) if row else 0.0
            has_pending = bool(entry.get('pending'))
            base_turn = str(entry.get('base_turn') or entry.get('turn') or '')
            persisted = native_state.get(key) if isinstance(native_state, dict) and isinstance(native_state.get(key), dict) else None
            same_base = bool(persisted and persisted.get('base_turn') == base_turn)
            effective_ts = max(event_ts, parse_timestamp(persisted.get('updated')) if same_base else 0.0)
            db_is_fresh = bool(mod_ts and mod_ts >= effective_ts)
            pending_second_turn_unknown = False
            raw_hook_seq = _safe_nonneg_int(entry.get('waiting_seq'))

            is_cospan_live = key in cospan_jobs and entry.get('status') in ('running', 'waiting')
            already_suppressed = _persisted_suppresses_antigravity_hook(persisted, entry)
            if has_status_cols and not row and not ann and not is_cospan_live:
                if already_suppressed or not effective_ts or now - effective_ts >= 5:
                    entries.pop(key, None)
                    if isinstance(native_state, dict):
                        native_state[key] = dict(
                            entry,
                            status='stopped',
                            waiting_kind='',
                            unread=False,
                            pending_transcript_retry=False,
                            updated=max(effective_ts, parse_timestamp(entry.get('updated'))),
                        )
                    continue
                entry['pending_transcript_retry'] = True
            else:
                if not row and not ann and not is_cospan_live and already_suppressed:
                    entries.pop(key, None)
                    continue
                entry.pop('pending_transcript_retry', None)

            # Merge hook waiting phase monotonically even before DB transitions to WAITING.
            if entry.get('status') == 'waiting' and same_base and persisted:
                persisted_seq = _safe_nonneg_int(persisted.get('waiting_seq'))
                last_hook_seq = _safe_nonneg_int(persisted.get('last_hook_seq'))
                if raw_hook_seq > last_hook_seq:
                    w_seq = max(raw_hook_seq, persisted_seq + 1)
                else:
                    w_seq = max(raw_hook_seq, persisted_seq, 1)
                entry['base_turn'] = base_turn
                entry['waiting_seq'] = w_seq
                entry['turn'] = _antigravity_turn_for_waiting(base_turn, w_seq)
                if key in history:
                    history[key]['turn'] = entry['turn']
                if isinstance(native_state, dict):
                    native_state[key] = dict(entry, db_waiting_state='waiting', last_hook_seq=raw_hook_seq,
                                             last_user_input_ts=max(parse_timestamp(persisted.get('last_user_input_ts')), input_ts),
                                             pending_transcript_retry=False, unread=False)
                persisted = native_state.get(key) if isinstance(native_state, dict) else persisted

            if row:
                db_status = row['status']
                not_fully_idle = row['not_fully_idle']
                killed = row['killed']
                is_waiting_db = isinstance(db_status, str) and 'WAITING' in db_status.upper()
                is_idle = db_status == 'CASCADE_RUN_STATUS_IDLE' and not not_fully_idle
                if killed:
                    entry['status'] = 'stopped'
                    if key in history:
                        history[key]['status'] = 'stopped'
                    if isinstance(native_state, dict) and key in native_state:
                        native_state[key]['status'] = 'stopped'
                        native_state[key]['unread'] = False
                        native_state[key]['pending_transcript_retry'] = False
                    entries.pop(key, None)
                    continue
                if is_waiting_db:
                    # Unified freshness guard: never let stale DB WAITING overwrite a newer running/completed hook.
                    if db_is_fresh:
                        prev_db_st = persisted.get('db_waiting_state') if same_base else None
                        persisted_seq = _safe_nonneg_int(persisted.get('waiting_seq')) if same_base else 0
                        last_hook_seq = _safe_nonneg_int(persisted.get('last_hook_seq')) if same_base else 0
                        if entry.get('status') == 'waiting':
                            if same_base and persisted and raw_hook_seq > last_hook_seq:
                                w_seq = max(raw_hook_seq, persisted_seq + 1)
                            else:
                                w_seq = max(raw_hook_seq, persisted_seq, 1)
                        elif prev_db_st != 'waiting':
                            w_seq = max(raw_hook_seq, persisted_seq) + 1
                        else:
                            w_seq = max(raw_hook_seq, persisted_seq, 1)
                        entry['base_turn'] = base_turn
                        entry['waiting_seq'] = w_seq
                        entry['turn'] = _antigravity_turn_for_waiting(base_turn, w_seq)
                        entry['status'] = 'waiting'
                        entry['updated'] = max(effective_ts, mod_ts)
                        if not entry.get('waiting_kind'):
                            entry['waiting_kind'] = 'approval'
                        if key in history:
                            history[key]['status'] = 'waiting'
                            history[key]['waiting_kind'] = entry['waiting_kind']
                            history[key]['turn'] = entry['turn']
                            history[key]['updated'] = entry['updated']
                        if isinstance(native_state, dict):
                            native_state[key] = dict(entry, db_waiting_state='waiting', last_hook_seq=raw_hook_seq,
                                                     last_user_input_ts=input_ts, pending_transcript_retry=False, unread=False)
                elif entry.get('status') in ('running', 'waiting') and is_idle:
                    if has_pending and not db_is_fresh:
                        pass
                    elif db_is_fresh:
                        tail_state = _antigravity_transcript_tail_state(home, cid)
                        if tail_state == 'error':
                            entry['status'] = 'stopped'
                            if key in history:
                                history[key]['status'] = 'stopped'
                            if isinstance(native_state, dict) and key in native_state:
                                native_state[key]['pending_transcript_retry'] = False
                            entries.pop(key, None)
                            continue
                        if tail_state == 'ok':
                            entry['status'] = 'completed'
                            entry['waiting_kind'] = ''
                            entry['updated'] = max(effective_ts, mod_ts)
                            if key in history:
                                history[key]['status'] = 'completed'
                                history[key]['waiting_kind'] = ''
                                history[key]['updated'] = entry['updated']
                            if isinstance(native_state, dict) and key in native_state:
                                native_state[key]['pending_transcript_retry'] = False
                        elif isinstance(native_state, dict):
                            native_state[key] = dict(entry, pending_transcript_retry=True, unread=False)
                    elif not has_pending and effective_ts and now - effective_ts >= 5:
                        # DB remained IDLE at an older timestamp well after the
                        # hook fired: treat as stuck/aborted, never celebrate.
                        entry['status'] = 'stopped'
                        if key in history:
                            history[key]['status'] = 'stopped'
                        entries.pop(key, None)
                        continue
                elif entry.get('status') == 'running' and (db_status == 'CASCADE_RUN_STATUS_RUNNING' or not_fully_idle):
                    if isinstance(native_state, dict) and persisted and persisted.get('db_waiting_state') == 'waiting':
                        persisted['db_waiting_state'] = 'running'
                elif entry.get('status') == 'completed':
                    if (db_status == 'CASCADE_RUN_STATUS_RUNNING' or not_fully_idle) and mod_ts > effective_ts:
                        new_base = f'ag:{int((input_ts or mod_ts) * 1000)}'
                        entry['base_turn'] = new_base
                        entry['turn'] = new_base
                        entry['waiting_seq'] = 0
                        entry['last_user_input_ts'] = input_ts
                        entry['status'] = 'running'
                        entry['waiting_kind'] = ''
                        entry['updated'] = mod_ts
                        if key in history:
                            history[key]['status'] = 'running'
                            history[key]['turn'] = new_base
                            history[key]['updated'] = mod_ts
                        if isinstance(native_state, dict):
                            native_state[key] = dict(entry, db_waiting_state='running', pending_transcript_retry=False, unread=False)
                    elif is_idle and input_ts and input_ts > effective_ts and mod_ts >= input_ts:
                        # Missed both PreInvocation and intermediate RUNNING on a new turn that already finished.
                        tail_state = _antigravity_transcript_tail_state(home, cid)
                        if tail_state == 'ok':
                            new_base = f'ag:{int(input_ts * 1000)}'
                            entry['base_turn'] = new_base
                            entry['turn'] = new_base
                            entry['waiting_seq'] = 0
                            entry['last_user_input_ts'] = input_ts
                            entry['status'] = 'completed'
                            entry['waiting_kind'] = ''
                            entry['updated'] = mod_ts
                            if key in history:
                                history[key]['status'] = 'completed'
                                history[key]['turn'] = new_base
                                history[key]['updated'] = mod_ts
                            if isinstance(native_state, dict):
                                native_state[key] = dict(entry, db_waiting_state='idle', pending_transcript_retry=False, unread=True)
                        elif tail_state == 'unknown':
                            pending_second_turn_unknown = True
                            if isinstance(native_state, dict):
                                native_state[key] = dict(entry, db_waiting_state='idle', pending_transcript_retry=True, unread=False)

            # Native read receipt: hide completed reminder once user viewed the
            # conversation in Antigravity after completion.
            if entry.get('status') == 'completed':
                view_ts = ann.get('last_user_view_time', 0.0)
                done_ts = event_ts if pending_second_turn_unknown else max(parse_timestamp(entry.get('updated')), mod_ts)
                if view_ts > 0 and done_ts > 0 and view_ts >= done_ts:
                    entries.pop(key, None)
                    if isinstance(native_state, dict):
                        prev_native = native_state.get(key) if isinstance(native_state.get(key), dict) else {}
                        cur_native = dict(entry)
                        cur_native['unread'] = False
                        cur_native['pending_transcript_retry'] = False
                        cur_native['updated'] = max(parse_timestamp(entry.get('updated')), done_ts)
                        prev_input = parse_timestamp(prev_native.get('last_user_input_ts'))
                        if input_ts or prev_input:
                            cur_native['last_user_input_ts'] = max(prev_input, input_ts)
                        native_state[key] = cur_native

    return None


def _deepseek_visible_sessions(home):
    """Return session IDs visible in DeepSeek Harness desktop workspaces, or None if unavailable."""
    path = home / '.dsh/storages/workspace.json'
    if not path.is_file():
        return None
    data = read_json(path)
    if not isinstance(data, dict):
        return None
    workspaces = data.get('tables', {}).get('workspaces')
    if not isinstance(workspaces, dict):
        return None
    visible = set()
    for workspace in workspaces.values():
        if isinstance(workspace, dict):
            for sid in workspace.get('sessionIds', ()):
                if isinstance(sid, str) and sid:
                    visible.add(sid)
    archived = {
        sid for sid in data.get('global', {}).get('archivedSessionIds', ())
        if isinstance(sid, str) and sid
    }
    return visible - archived


def deepseek_tasks(home):
    root = home / '.dsh/storages/session_projcache/sessions'
    visible = _deepseek_visible_sessions(home)
    cospan_jobs = None
    result = []
    for path in root.glob('session-*.json'):
        record = read_json(path, {}).get('record', {})
        rows = record.get('rows', {})
        def value(key, default=None):
            return rows.get(key, {}).get('val', default)
        if value('parentSessionId') or value('parent_session_id') or value('isSubagent'):
            continue
        if visible is not None and path.stem not in visible:
            if cospan_jobs is None:
                cospan_jobs = load_cospan_jobs(home)
            title = str(value('title') or '').lower()
            if f'deepseek:{path.stem}' not in cospan_jobs and '[cospan delegation context]' not in title:
                continue
        boundary = value('turnBoundary', {})
        questions = value('userQuestions', {}).get('questions', {}).get('active', [])
        open_turn = boundary.get('openTurnStartSeq')
        last_boundary = boundary.get('lastStepBoundary') or {}
        if questions:
            status = 'waiting'
        elif open_turn is not None:
            status = 'running'
        elif last_boundary.get('kind') == 'end':
            status = 'completed'
        else:
            status = 'stopped'
        # lastTurn is assigned at turn/start and retained at turn/end.
        turn = str(boundary.get('lastTurn', 0))
        result.append(task('deepseek', path.stem, turn, value('title'), status,
                           app='DeepSeek Harness', navigation='application', updated=path.stat().st_mtime,
                           waiting_kind='question' if questions else ''))
    return result


def minimax_tasks(home):
    path = home / '.minimax/v2/sqlite/runtime-state.sqlite'
    if not path.exists():
        return []
    result = []
    with database(path) as connection:
        tables = {r[0] for r in connection.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        connection.row_factory = sqlite3.Row
        rows = connection.execute("SELECT session_id,title,status,archived,visibility,parent_session_id,updated_at_ms FROM local_runtime_sessions")
        for row in rows:
            if row['archived'] or row['visibility'] != 'visible' or row['parent_session_id']:
                continue
            latest = connection.execute('SELECT turn_id,role,data_json FROM local_runtime_message_rows WHERE session_id=? ORDER BY id DESC LIMIT 1', (row['session_id'],)).fetchone()
            if not latest:
                continue
            message = json.loads(latest['data_json'])
            turn = latest['turn_id'] or message.get('turnId') or message.get('query_key', '')
            raw = row['status']
            status = {'started': 'running', 'running': 'running', 'busy': 'running', 'streaming': 'running',
                      'waiting_permission': 'waiting', 'waiting_input': 'waiting',
                      'waiting': 'waiting', 'aborted': 'stopped', 'interrupted': 'stopped',
                      'error': 'stopped', 'failed': 'stopped'}.get(raw, 'stopped')
            # Idle only means completion when there is an actual final reply.
            if raw == 'idle' and latest['role'] == 'assistant' and message.get('finish_reason') in ('stop', 'end_turn'):
                status = 'completed'
            if 'local_runtime_turn_ingress' in tables:
                ingress = connection.execute('SELECT turn_id,status FROM local_runtime_turn_ingress WHERE session_id=? ORDER BY accepted_at_ms DESC LIMIT 1', (row['session_id'],)).fetchone()
                if ingress:
                    turn = ingress['turn_id']
                    status = {'accepted': 'running', 'completed': 'completed', 'failed': 'stopped', 'aborted': 'stopped'}.get(ingress['status'], status)
            if 'questionnaire_requests' in tables:
                pending = connection.execute("SELECT 1 FROM questionnaire_requests WHERE session_id=? AND status='pending' AND answered_at IS NULL AND dismissed_at IS NULL LIMIT 1", (row['session_id'],)).fetchone()
                if pending:
                    status = 'waiting'
            result.append(task('minimax', row['session_id'], turn, row['title'], status,
                               app='MiniMax Code', navigation='application', updated=(row['updated_at_ms'] or 0) / 1000))
    return result


def codebuddy_tasks(home):
    result = []
    for folder, app in [('CodeBuddy CN', 'CodeBuddy CN'), ('CodeBuddy', 'CodeBuddy')]:
        path = home / 'Library/Application Support' / folder / 'codebuddy-sessions.vscdb'
        if not path.exists():
            continue
        with database(path) as connection:
            for key, encoded in connection.execute("SELECT key,value FROM ItemTable WHERE key LIKE 'session:%'"):
                data = json.loads(encoded)
                if data.get('deletedAt') is not None or data.get('parentConversationId') or data.get('parentId') or data.get('isSubagent'):
                    continue
                status = {'Completed': 'completed', 'Running': 'running', 'InProgress': 'running',
                          'Working': 'running', 'Planning': 'running', 'Pending': 'running',
                          'WaitingForUser': 'waiting', 'WaitingForApproval': 'waiting',
                          'Cancelled': 'stopped', 'Error': 'stopped', 'Failed': 'stopped', 'Terminated': 'stopped'}.get(data.get('status'), 'stopped')
                # The timestamp changes within a running turn. UnifiedMonitor
                # pins it until the transition to a terminal state.
                result.append(task('codebuddy', data['conversationId'], data.get('updatedAt', ''),
                                   data.get('title'), status, app=app, navigation='application', updated=data.get('updatedAt', 0)))
    return result


def opencode_tasks(home):
    """OpenCode v1's documented SQLite store. Unknown schemas fail visibly."""
    path = home / '.local/share/opencode/opencode.db'
    if not path.exists():
        return []
    result = []
    with database(path) as connection:
        tables = {r[0] for r in connection.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if 'session' not in tables:
            return []  # OpenCode V2 uses the event plugin, not the V1 schema.
        for sid, title in connection.execute('SELECT id,title FROM session WHERE parent_id IS NULL AND time_archived IS NULL'):
            rows = connection.execute('SELECT id,data FROM message WHERE session_id=? ORDER BY time_created DESC LIMIT 2', (sid,)).fetchall()
            if not rows:
                continue
            mid, encoded = rows[0]
            data = json.loads(encoded)
            status = 'stopped'
            if data.get('role') == 'user':
                status = 'running'
            elif data.get('role') == 'assistant':
                status = 'completed' if data.get('time', {}).get('completed') and data.get('finish') not in ('tool-calls', None) else 'running'
                if data.get('error'):
                    status = 'stopped'
            result.append(task('opencode', sid, data.get('parentID', mid), title, status,
                               app='OpenCode', navigation='application', updated=data.get('time', {}).get('created', 0) / 1000))
    return result


def qianwen_session_indexes(home):
    root = home.resolve() / 'Library/Application Support/Qianwen/qwen-agent'
    return root.glob('*/projects/*/sessions/sessions.json')


def qianwen_process_start():
    result = subprocess.run(['/bin/ps', '-axo', 'lstart=,comm='], capture_output=True, text=True,
                            errors='replace', check=True, timeout=1, env=dict(os.environ, LC_ALL='C'))
    starts = [datetime.strptime(line[:24], '%a %b %d %H:%M:%S %Y').timestamp()
              for line in result.stdout.splitlines()
              if line[24:].strip().endswith('/Contents/MacOS/Qianwen')]
    return max(starts, default=float('inf'))


def qianwen_event_lines(path, size):
    """Read complete JSONL rows backwards, ignoring an append in progress."""
    with path.open('rb') as handle:
        position, suffix = size, b''
        discard_tail = True
        while position:
            start = max(0, position - 65536)
            handle.seek(start)
            rows = (handle.read(position - start) + suffix).split(b'\n')
            if discard_tail and len(rows) > 1:
                rows.pop()
                discard_tail = False
            suffix = rows.pop(0) if start else b''
            if not discard_tail:
                yield from reversed(rows)
            position = start


@lru_cache(maxsize=1024)
def qianwen_turn(path, thread, signature):
    terminal = {}
    prompts = set()
    settled = set()
    latest_tool_activity = {}
    for line in qianwen_event_lines(path, signature[-1]):
        # The journal also carries message bodies and tool output. Only use
        # lifecycle events and identifiers for matching questions to answers.
        if not any(marker in line for marker in (b'"turn_started"', b'"turn_completed"', b'"tool-call"', b'"tool-output"')):
            continue
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict) or event.get('threadId') != thread or event.get('schemaVersion') != 2:
            continue
        kind, turn = event.get('type'), event.get('turnId')
        if not isinstance(turn, str) or not turn:
            continue
        if kind == 'turn_started':
            if turn in terminal:
                return turn, *terminal[turn]
            waiting = any(owner == turn for owner, _ in prompts)
            return turn, 'waiting' if waiting else 'running', latest_tool_activity.get(turn, event['timestamp'])
        if kind == 'turn_completed':
            status = 'completed' if event['payload'].get('status') == 'completed' else 'stopped'
            terminal.setdefault(turn, (status, event['timestamp']))
        if kind == 'canonical_item' and event.get('scope') == 'main' and turn not in terminal:
            item = event['payload']['item']
            key = (turn, item.get('callId'))
            if not key[1]:
                continue
            if item.get('kind') == 'tool-output':
                settled.add(key)
            elif item.get('kind') == 'tool-call' and item.get('toolName') == 'AskUserQuestion' and key not in settled:
                prompts.add(key)
            latest_tool_activity.setdefault(turn, event['timestamp'])
    return None


def qianwen_tasks(home, process_start=None):
    result = []
    for index in qianwen_session_indexes(home):
        project = index.parents[1].name
        account = index.parents[3].name
        if index.resolve() != index or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', project):
            continue
        data = json.loads(index.read_text())
        # Live Qianwen v3 indexes retain the v1 thread records and v2 event journal.
        if not isinstance(data, dict) or data.get('schemaVersion') not in (1, 3) or not isinstance(data.get('threads'), list):
            raise ValueError('无法识别千问工作任务索引格式')
        for record in data['threads']:
            thread = record.get('id')
            if (not isinstance(thread, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', thread)
                    or record.get('projectId') != project or record.get('archived') or record.get('sessionType') == 'voice'
                    or record.get('parentId') or record.get('parentThreadId')):
                continue
            journal = index.parent / thread / 'thread-events.jsonl'
            if journal.resolve() != journal:
                continue
            try:
                info = journal.stat()
                signature = (info.st_ino, info.st_mtime_ns, info.st_size)
                latest = qianwen_turn(journal, thread, signature)
            except FileNotFoundError:
                continue
            if latest is None:
                continue
            turn, status, timestamp = latest
            updated = datetime.fromisoformat(timestamp.replace('Z', '+00:00')).timestamp()
            if status in ('running', 'waiting'):
                if process_start is None:
                    try:
                        process_start = qianwen_process_start() if process_start is None else process_start
                    except subprocess.SubprocessError:
                        process_start = float('inf')
                if updated < process_start:
                    status = 'stopped'
            url = 'https://www.qianwen.com/chat/workbench?' + urlencode(dict(taskid=thread, projectid=project))
            result.append(task('qianwen', f'{account}:{project}:{thread}', turn, record.get('title'), status,
                               app='Qianwen', bundle_id='com.alibaba.tongyi', navigation='session',
                               open_url=url, updated=updated, waiting_kind='question' if status == 'waiting' else ''))
            result[-1]['source'] = '千问'
    return result


NATIVE = {'deepseek': deepseek_tasks, 'minimax': minimax_tasks,
          'codebuddy': codebuddy_tasks, 'opencode': opencode_tasks, 'qianwen': qianwen_tasks}


def _file_sig(path):
    try:
        st = path.stat()
        return (st.st_ino, st.st_size, st.st_mtime_ns)
    except OSError:
        return None


def _db_sig(path):
    return (_file_sig(path), _file_sig(path.with_name(path.name + '-wal')))


def _native_provider_sig(provider, home):
    if provider == 'minimax':
        return _db_sig(home / '.minimax/v2/sqlite/runtime-state.sqlite')
    if provider == 'codebuddy':
        return tuple(
            _db_sig(home / 'Library/Application Support' / folder / 'codebuddy-sessions.vscdb')
            for folder in ('CodeBuddy CN', 'CodeBuddy')
        )
    if provider == 'opencode':
        return _db_sig(home / '.local/share/opencode/opencode.db')
    if provider == 'deepseek':
        root = home / '.dsh/storages/session_projcache/sessions'
        if not root.exists():
            return None
        ws_sig = _file_sig(home / '.dsh/storages/workspace.json')
        sessions_sig = tuple(sorted((p.name, _file_sig(p)) for p in root.glob('session-*.json')))
        return (ws_sig, _cospan_sig(home), sessions_sig)
    if provider == 'qianwen':
        sigs = []
        for idx in qianwen_session_indexes(home):
            sigs.append((str(idx), _file_sig(idx)))
            for j in idx.parent.glob('*/thread-events.jsonl'):
                sigs.append((str(j), _file_sig(j)))
        return tuple(sorted(sigs))
    return None


COSPAN_TARGET_PROVIDER = {
    'agy': 'antigravity',
    'antigravity': 'antigravity',
    'dsh': 'deepseek',
    'deepseek': 'deepseek',
    'claude': 'claude',
    'codex': 'codex',
    'gemini': 'gemini',
    'opencode': 'opencode',
    'qwen': 'qwencode',
    'qwencode': 'qwencode',
    'kimi': 'kimi',
    'cursor': 'cursor',
    'codebuddy': 'codebuddy',
    'minimax': 'minimax',
}

COSPAN_STOPPED_STATUSES = {'canceled', 'cancelled', 'failed', 'timeout', 'error', 'aborted'}


COSPAN_LINKS_MAX = 500


def _cospan_sig(home):
    root = home / '.cospan/trajectories'
    if not root.exists():
        return None
    return tuple(sorted((str(p), _file_sig(p)) for p in root.glob('*/state.json')))


def _trim_cospan_links(links):
    ordered = sorted(
        links.items(),
        key=lambda kv: (kv[1].get('started', 0), kv[0]),
        reverse=True,
    )[:COSPAN_LINKS_MAX]
    return dict(ordered)


def _load_cospan_links(path):
    raw = read_json(path, {})
    if not isinstance(raw, dict):
        return {}
    links = raw.get('links')
    if not isinstance(links, dict):
        return {}
    cleaned = {}
    for task_id, item in links.items():
        if not isinstance(task_id, str) or not task_id or not isinstance(item, dict):
            continue
        job_id = str(item.get('id') or '')
        provider = str(item.get('provider') or '')
        if not job_id or not provider:
            continue
        cleaned[task_id] = {
            'id': job_id,
            'target': str(item.get('target') or ''),
            'provider': provider,
            'model': str(item.get('model') or ''),
            'cwd': str(item.get('cwd') or ''),
            'caller_host': str(item.get('caller_host') or '').lower(),
            'caller_session_id': str(item.get('caller_session_id') or ''),
            'flow_id': str(item.get('flow_id') or ''),
            'timeout_at': parse_timestamp(item.get('timeout_at')),
            'started': parse_timestamp(item.get('started')),
        }
    return _trim_cospan_links(cleaned)


def _save_cospan_links(path, links):
    trimmed = _trim_cospan_links(links)
    atomic_json(path, {'version': 1, 'links': trimmed})
    return trimmed


def load_cospan_jobs(home):
    root = home / '.cospan/trajectories'
    if not root.exists():
        return {}
    by_task_id = {}
    session_fallbacks = {}
    for path in sorted(root.glob('*/state.json')):
        data = read_json(path, {})
        if isinstance(data.get('jobs'), list):
            flows = {str(j['id']): j for j in data['jobs']
                     if isinstance(j, dict) and j.get('target') == 'flow' and j.get('id')}
            for job in data['jobs']:
                if not isinstance(job, dict):
                    continue
                job_id = job.get('id')
                conv = job.get('conversation_id')
                if not job_id or not conv:
                    continue
                target = str(job.get('target') or '').lower()
                provider = COSPAN_TARGET_PROVIDER.get(target, target)
                if not provider:
                    continue
                task_id = str(conv) if provider == 'codex' else f'{provider}:{conv}'
                started = parse_timestamp(job.get('started_at'))
                previous = by_task_id.get(task_id)
                if previous and previous.get('started', 0) > started:
                    continue
                flow_id = str(job.get('flow_id') or '')
                parent_id = str(job.get('parent_job_id') or '')
                if not flow_id and (parent_id in flows or parent_id.startswith('flow-')):
                    flow_id = parent_id
                flow = flows.get(flow_id, {})
                caller = job.get('caller_session_id') or flow.get('caller_session_id')
                host = job.get('caller_host') or flow.get('caller_host')
                status = str(job.get('status') or '').lower()
                hard_timeout = status == 'attention' and job.get('reason') == 'hard_timeout'
                by_task_id[task_id] = {
                    'id': str(job_id),
                    'target': target,
                    'provider': provider,
                    'status': 'hard_timeout' if hard_timeout else status,
                    'timeout_at': parse_timestamp(job.get('finished_at')) if hard_timeout else 0,
                    'flow_id': flow_id,
                    'model': str(job.get('model') or ''),
                    'cwd': str(job.get('cwd') or flow.get('cwd') or ''),
                    'caller_host': str(host or '').lower(),
                    'caller_session_id': str(caller or ''),
                    'started': started,
                }
        sessions = data.get('sessions')
        if isinstance(sessions, dict):
            for job_id, sess in sessions.items():
                if not job_id or not isinstance(sess, dict):
                    continue
                conv = sess.get('conversation_id')
                if not conv:
                    continue
                target = str(sess.get('target') or '').lower()
                provider = COSPAN_TARGET_PROVIDER.get(target, target)
                if not provider:
                    continue
                task_id = str(conv) if provider == 'codex' else f'{provider}:{conv}'
                updated = parse_timestamp(sess.get('updated_at'))
                previous = session_fallbacks.get(task_id)
                if previous and previous.get('started', 0) > updated:
                    continue
                session_fallbacks[task_id] = {
                    'id': str(job_id),
                    'target': target,
                    'provider': provider,
                    'status': '',
                    'model': '',
                    'cwd': '',
                    'caller_host': '',
                    'caller_session_id': '',
                    'started': updated,
                    'from_sessions_only': True,
                }
    for task_id, fallback in session_fallbacks.items():
        if task_id not in by_task_id:
            by_task_id[task_id] = fallback
    return by_task_id


def _is_cospan_entry(key, entry, cospan_jobs):
    if key in cospan_jobs:
        return True
    title = str(entry.get('title') or '').lower()
    return '[cospan delegation context]' in title


def _cospan_subtask_title(entry, job):
    title = str(entry.get('title') or '')
    if '[cospan delegation context]' not in title.lower():
        return title
    source = entry.get('source') or PRODUCTS.get(entry.get('provider'), ('协同子任务',))[0]
    model = (job or {}).get('model') or ''
    if '/' in model:
        model = model.rsplit('/', 1)[-1]
    return f'{source} · {model}' if model else f'{source} 协同子任务'


def reconcile_cospan_statuses(cospan_jobs, history, entries, native_state=None):
    if not cospan_jobs:
        return
    for key, job in cospan_jobs.items():
        entry = entries.get(key) or history.get(key)
        if not entry:
            continue
        job_status = job.get('status')
        timeout_at = job.get('timeout_at')
        # A later native turn may reuse the same session. Never apply a past timeout to it.
        if job_status == 'hard_timeout' or timeout_at:
            if timeout_at and parse_timestamp(entry.get('updated')) > timeout_at:
                continue
            entries.pop(key, None)
            if native_state and key in native_state:
                native_state[key] = dict(native_state[key], status='stopped', unread=False, waiting_kind='')
            if key in history:
                history[key]['status'] = 'stopped'
                history[key]['waiting_kind'] = ''
                history[key]['title'] = _cospan_subtask_title(history[key], job) + ' · 已超时'
        elif job_status in COSPAN_STOPPED_STATUSES and entry.get('status') in ('running', 'completed'):
            entry['status'] = 'stopped'
            entries.pop(key, None)
            if key in history:
                history[key]['status'] = 'stopped'
        elif job_status == 'done' and entry.get('status') == 'running':
            entry['status'] = 'completed'
            if key in history:
                history[key]['status'] = 'completed'


def _caller_host_provider(caller_host):
    host = str(caller_host or '').strip().lower()
    if not host:
        return ''
    if host in COSPAN_TARGET_PROVIDER:
        return COSPAN_TARGET_PROVIDER[host]
    head = re.split(r'[^a-z0-9]+', host, maxsplit=1)[0]
    return COSPAN_TARGET_PROVIDER.get(head, '')


def _parse_caller_identity(caller, caller_host):
    raw = str(caller or '').strip()
    if not raw:
        return '', ''
    host_provider = _caller_host_provider(caller_host)
    if ':' in raw:
        prefix, rest = raw.split(':', 1)
        mapped = COSPAN_TARGET_PROVIDER.get(prefix.strip().lower(), '')
        if mapped and rest:
            return host_provider or mapped, rest
    return host_provider, raw


def _entry_matches_session(pid, pentry, session_id):
    provider = str(pentry.get('provider') or '')
    if provider == 'codex' and pid == session_id:
        return True
    if provider and pid == f'{provider}:{session_id}':
        return True
    if pentry.get('session') == session_id:
        return True
    if pentry.get('navigation_id') == session_id and ':' not in session_id:
        return True
    return False


def _resolve_caller_in_pool(caller, caller_host, key, pool, cospan_jobs, updated_fn):
    target_provider, bare = _parse_caller_identity(caller, caller_host)
    if not bare:
        return None
    if target_provider:
        direct_keys = [bare, f'{target_provider}:{bare}'] if target_provider == 'codex' else [f'{target_provider}:{bare}']
        for candidate in direct_keys:
            if candidate != key and candidate in pool and pool[candidate].get('provider') == target_provider:
                return candidate
        matches = [
            pid for pid, pentry in pool.items()
            if pid != key
            and pentry.get('provider') == target_provider
            and _entry_matches_session(pid, pentry, bare)
        ]
        return matches[0] if len(matches) == 1 else None
    matches = [
        (pid, pentry) for pid, pentry in pool.items()
        if pid != key and (pid == bare or _entry_matches_session(pid, pentry, bare))
    ]
    if not matches:
        return None
    if len(matches) == 1:
        return matches[0][0]
    non_cospan = [pid for pid, pentry in matches if not _is_cospan_entry(pid, pentry, cospan_jobs)]
    return non_cospan[0] if len(non_cospan) == 1 else None


def _find_cospan_parent(key, entry, pool, cospan_jobs, job_owners, updated_fn):
    if not _is_cospan_entry(key, entry, cospan_jobs):
        return None
    job = cospan_jobs.get(key)
    host_provider = _caller_host_provider(job.get('caller_host') if job else '')
    if job:
        caller = job.get('caller_session_id')
        if caller:
            return _resolve_caller_in_pool(
                caller, job.get('caller_host'), key, pool, cospan_jobs, updated_fn
            )
        owner = job_owners.get(job.get('flow_id') or job['id'])
        if owner:
            if (
                owner != key
                and owner in pool
                and (not host_provider or pool[owner].get('provider') == host_provider)
            ):
                return owner
            return None
        if (job.get('flow_id') or host_provider == 'codex'
                or job.get('from_sessions_only') or job.get('from_cache_only')):
            return None
    # Fallback for brand-new cospan tasks before job_id/conversation_id links appear:
    # accept only a unique non-cospan parent in the same project and host.
    project = entry.get('project') or (Path(job['cwd']).name if job and job.get('cwd') else '')
    if not project:
        return None
    candidates = [
        (pid, pentry) for pid, pentry in pool.items()
        if pid != key
        and pentry.get('project') == project
        and not _is_cospan_entry(pid, pentry, cospan_jobs)
        and (not host_provider or pentry.get('provider') == host_provider)
    ]
    return candidates[0][0] if len(candidates) == 1 else None


def _resolve_cospan_parents(pool, cospan_jobs, job_owners, updated_fn):
    raw_parents = {}
    for key, entry in pool.items():
        parent_id = _find_cospan_parent(key, entry, pool, cospan_jobs, job_owners, updated_fn)
        if parent_id:
            raw_parents[key] = parent_id
    resolved = {}
    for key, parent_id in raw_parents.items():
        cur = parent_id
        seen = {key}
        while cur in raw_parents and cur not in seen:
            seen.add(cur)
            cur = raw_parents[cur]
        if cur != key and cur not in seen:
            resolved[key] = cur
    return resolved


class UnifiedMonitor:
    def __init__(self, data, codex=None, home=None, clock=None, process_probe=None):
        self.clock = clock or (lambda: time.time())
        self.process_probe = process_probe or (lambda: qianwen_process_start())
        self._qianwen_proc_checked_at = float("-inf")
        self._qianwen_proc_start = None
        self._qianwen_proc_error = None
        self._next_expiry_at = None
        self.last_snapshot = None
        self._last_success = {}
        self._error_codes = {}
        self.data = Path(data)
        self.data.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.home = Path(home) if home else Path.home()
        self.codex = codex
        self.entries = {}
        self.history = []
        self.last_output = None
        self.native = {}
        for key, raw in read_json(self.data / 'native-state.json', {}).items():
            entry = stored_task(raw)
            if entry and entry['id'] == key:
                self.native[key] = entry
        self.source_errors = {}
        self.last_discovery = 0
        self.started = time.time()
        self.installed = {}
        self._event_cache = {}
        self._native_sig_cache = {}
        self._native_tasks_cache = {}
        self._dismissed_sig = None
        self._dismissed_cache = {}
        self._integrations_sig = None
        self._integrations_cache = {}
        self._settings_sig = None
        self._disabled_providers = set()
        self._alerts = StackChanAlerts(self.data)
        self._alerts_muted = False
        self._ag_db_sig = None
        self._ag_ann_sigs = {}
        self._ag_ann_cache = {}
        self._cospan_sig = None
        self._cospan_links = _load_cospan_links(self.data / 'cospan-links.json')
        self._cospan_jobs_cache = {}
        self._installed_changed = True

    def discover(self):
        if time.time() - self.last_discovery < 30:
            return
        self.last_discovery = time.time()
        roots = [Path('/Applications'), self.home / 'Applications']
        new_installed = {key: [str(root / (name + '.app')) for root in roots for name in names if (root / (name + '.app')).exists()]
                         for key, (_, names, _) in PRODUCTS.items()}
        if new_installed != self.installed:
            self.installed = new_installed
            self._installed_changed = True

    def tick(self):
        self.discover()
        now = self.clock()
        any_changed = self.last_output is None or self._installed_changed
        self._installed_changed = False

        dismissed_sig = _file_sig(self.data / 'dismissed.json')
        if dismissed_sig != self._dismissed_sig:
            self._dismissed_cache = read_json(self.data / 'dismissed.json', {})
            self._dismissed_sig = dismissed_sig
            any_changed = True
        dismissed = self._dismissed_cache

        integrations_sig = _file_sig(self.data / 'integrations.json')
        if integrations_sig != self._integrations_sig:
            self._integrations_cache = read_json(self.data / 'integrations.json', {})
            self._integrations_sig = integrations_sig
            any_changed = True
        installed_hooks = self._integrations_cache

        settings_sig = _file_sig(self.data / 'settings.json')
        if settings_sig != self._settings_sig:
            settings_data = read_json(self.data / 'settings.json', {'doNotDisturb': bool(settings_sig)})
            self._alerts_muted = bool(settings_data.get('doNotDisturb'))
            raw_disabled = settings_data.get('disabledProviders', []) if isinstance(settings_data, dict) else []
            self._disabled_providers = {p for p in raw_disabled if isinstance(p, str)} if isinstance(raw_disabled, list) else set()
            self._settings_sig = settings_sig
            any_changed = True
        disabled_providers = self._disabled_providers

        expiry_due = self._next_expiry_at is not None and now >= self._next_expiry_at
        any_changed = any_changed or expiry_due
        process_due = now - self._qianwen_proc_checked_at >= 3.0
        process_changed = False
        qianwen_present = bool(self._native_tasks_cache.get('qianwen')) or next(qianwen_session_indexes(self.home), None) is not None
        if process_due and qianwen_present:
            self._qianwen_proc_checked_at = now
            try:
                process_start = self.process_probe()
                process_changed = process_start != self._qianwen_proc_start
                self._qianwen_proc_start = process_start
                self._qianwen_proc_error = None
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                self._qianwen_proc_error = type(error).__name__


        # Check native providers with stat caching
        native_errors = {}
        for provider, collect in NATIVE.items():
            if provider == 'qianwen' and self._qianwen_proc_error:
                native_errors[provider] = self._qianwen_proc_error
                self._error_codes[provider] = 'process_error'
                any_changed = True
                continue
            sig = _native_provider_sig(provider, self.home)
            force_process = provider == 'qianwen' and (process_changed or (process_due and any(
                t.get('status') in ('running', 'waiting') for t in self._native_tasks_cache.get(provider, []))))
            if not force_process and provider in self._native_sig_cache and self._native_sig_cache[provider] == sig and provider not in self.source_errors:
                continue
            try:
                self._native_tasks_cache[provider] = (qianwen_tasks(self.home, process_start=self._qianwen_proc_start)
                                                       if provider == 'qianwen' and collect is qianwen_tasks else collect(self.home))
                self._native_sig_cache[provider] = sig
                self._last_success[provider] = now
                self._error_codes.pop(provider, None)
                any_changed = True
            except (OSError, sqlite3.Error, ValueError, KeyError, TypeError, AttributeError) as error:
                native_errors[provider] = type(error).__name__
                self._error_codes[provider] = "db_error" if isinstance(error, sqlite3.Error) else "read_error"
                any_changed = True

        # Check event files with stat caching
        events_dir = self.data / 'events'
        current_event_files = set()
        if events_dir.exists():
            for path in events_dir.glob('*.json'):
                key_path = str(path)
                current_event_files.add(key_path)
                sig = _file_sig(path)
                cached = self._event_cache.get(key_path)
                if cached and cached[0] == sig:
                    continue
                entry = stored_task(read_json(path))
                if entry:
                    self._last_success[entry['provider']] = now
                self._event_cache[key_path] = (sig, entry)
                any_changed = True
        for stale_key in list(self._event_cache):
            if stale_key not in current_event_files:
                del self._event_cache[stale_key]
                any_changed = True

        # Check if Antigravity DB or annotations changed
        ag_db_sig = _db_sig(self.home / '.gemini/antigravity/conversation_summaries.db')
        if ag_db_sig != self._ag_db_sig or 'antigravity' in self.source_errors:
            self._ag_db_sig = ag_db_sig
            any_changed = True
        elif any(
            e.get('provider') == 'antigravity'
            and (e.get('status') in ('running', 'waiting') or e.get('pending_transcript_retry'))
            for e in (*self.entries.values(), *self.native.values())
        ):
            any_changed = True

        self._ag_ann_sigs, self._ag_ann_cache, ag_ann_changed = _sync_antigravity_annotations(
            self.home, self._ag_ann_sigs, self._ag_ann_cache
        )
        if ag_ann_changed:
            any_changed = True

        links_changed = False
        cospan_sig = _cospan_sig(self.home)
        if cospan_sig != self._cospan_sig or (self._cospan_links and not self._cospan_jobs_cache):
            live_jobs = load_cospan_jobs(self.home)
            updated_links = self._cospan_links.copy()
            effective_live = {}
            for task_id, job in live_jobs.items():
                if job.get('from_sessions_only'):
                    effective_live[task_id] = job
                    continue
                record = {
                    'id': job['id'],
                    'target': job['target'],
                    'provider': job['provider'],
                    'model': job['model'],
                    'cwd': job['cwd'],
                    'caller_host': job['caller_host'],
                    'caller_session_id': job['caller_session_id'],
                    'flow_id': job['flow_id'],
                    'timeout_at': job['timeout_at'],
                    'started': job['started'],
                }
                prev = self._cospan_links.get(task_id)
                if prev and prev.get('id') == record['id']:
                    for field in ('caller_session_id', 'caller_host', 'model', 'cwd', 'flow_id'):
                        if not record[field] and prev.get(field):
                            record[field] = prev[field]
                effective_live[task_id] = dict(record, status=job.get('status', ''))
                if prev is None or prev.get('started', 0) <= record['started']:
                    updated_links[task_id] = record
            updated_links = _trim_cospan_links(updated_links)
            links_changed = updated_links != self._cospan_links
            self._cospan_links = updated_links
            merged_jobs = {}
            for task_id, cached in self._cospan_links.items():
                merged_jobs[task_id] = dict(cached, status='', from_cache_only=True)
            for task_id, job in effective_live.items():
                if job.get('from_sessions_only') and task_id in merged_jobs:
                    cached = merged_jobs[task_id]
                    if cached['id'] == job['id'] or cached['started'] >= job['started']:
                        continue
                merged_jobs[task_id] = job
            self._cospan_jobs_cache = merged_jobs
            self._cospan_sig = cospan_sig
            any_changed = True
        cospan_jobs = self._cospan_jobs_cache

        # Check codex
        codex_tasks = []
        codex_error = None
        if self.codex and self.codex.database.exists():
            try:
                delegated = {key for key, job in cospan_jobs.items() if job['provider'] == 'codex'}
                codex_tasks = self.codex.tick(publish=False, delegated_threads=delegated)
                if getattr(self.codex, 'changed', True):
                    self._last_success['codex'] = now
                    any_changed = True
            except (OSError, sqlite3.Error, ValueError, KeyError, TypeError, AttributeError) as error:
                codex_error = type(error).__name__
                self._error_codes["codex"] = "db_error" if isinstance(error, sqlite3.Error) else "read_error"
                any_changed = True
        elif self.source_errors.get('codex'):
            any_changed = True

        # Fast path: nothing changed since last tick, just touch heartbeat!
        snapshot_path = self.data / 'snapshot.json'
        if not any_changed and self.last_snapshot is not None:
            self._alerts.idle(now)
            try:
                os.utime(snapshot_path, None)
            except FileNotFoundError:
                atomic_json(snapshot_path, self.last_snapshot)
            return

        entries, errors = {}, {}
        history = {}
        if codex_error:
            errors['codex'] = codex_error
            entries.update({k: dict(v, stale=True) for k, v in self.entries.items() if v.get('provider') == 'codex'})
        elif self.codex and self.codex.database.exists():
            for entry in self.codex.history:
                history[entry['id']] = dict(entry, provider='codex', source='Codex', navigation='session',
                                            open_url='codex://threads/' + quote(entry['id'], safe=''))
            for entry in codex_tasks:
                entry = dict(entry, provider='codex', source='Codex', navigation='session',
                             open_url='codex://threads/' + quote(entry['id'], safe=''))
                entries[entry['id']] = entry

        next_native = self.native.copy()
        native_present = set()
        for provider in NATIVE:
            if provider in native_errors:
                errors[provider] = native_errors[provider]
                entries.update({k: dict(v, stale=True) for k, v in self.entries.items() if v.get('provider') == provider})
                continue
            for current in self._native_tasks_cache.get(provider, ()):
                current = dict(current)
                key = current['id']
                history[key] = current
                native_present.add(key)
                previous = self.native.get(key)
                if provider == 'codebuddy' and previous:
                    if previous['status'] in ('running', 'waiting') or (previous['status'] == 'completed' and current['status'] == 'completed'):
                        current['turn'] = previous['turn']
                unseen = bool(previous and previous.get('unread'))
                if current['status'] == 'completed':
                    unseen = bool(previous and (unseen or previous['status'] in ('running', 'waiting') or previous['turn'] != current['turn']))
                    if provider == 'qianwen' and not previous:
                        unseen = current['updated'] >= self.started
                else:
                    unseen = False
                stored = dict(current, unread=unseen)
                next_native[key] = stored
                if current['status'] in ('running', 'waiting') or unseen:
                    entries[key] = current
        # Removed sessions are no longer candidates. Keep failed sources intact.
        for key in list(self.native):
            if key not in native_present and self.native[key]['provider'] not in errors and self.native[key]['provider'] != 'antigravity':
                del next_native[key]
        hooks_seen = set()
        self._next_expiry_at = None
        for _, entry in self._event_cache.values():
            if not isinstance(entry, dict) or entry.get('provider') not in PRODUCTS:
                continue
            entry = dict(entry)
            history[entry['id']] = entry
            deadline = parse_timestamp(entry.get('updated', 0)) + 86400
            if entry.get('status') in ('running', 'waiting'):
                if now >= deadline:
                    continue
                self._next_expiry_at = min(self._next_expiry_at or deadline, deadline)
            hooks_seen.add(entry['provider'])
            if entry.get('status') in ('running', 'waiting', 'completed'):
                # Event hooks have higher fidelity than local history.
                entries[entry['id']] = entry
            else:
                entries.pop(entry['id'], None)
        ag_error = reconcile_antigravity_tasks(self.home, history, entries,
                                               annotations=self._ag_ann_cache,
                                               native_state=next_native,
                                               previous_entries=self.entries,
                                               cospan_jobs=cospan_jobs,
                                               now=now)
        if ag_error:
            errors['antigravity'] = ag_error
            self._error_codes['antigravity'] = 'db_error'
        else:
            self._error_codes.pop('antigravity', None)
            if (self.home / '.gemini/antigravity/conversation_summaries.db').is_file():
                self._last_success['antigravity'] = now
        reconcile_cospan_statuses(cospan_jobs, history, entries, next_native)
        if next_native != self.native:
            atomic_json(self.data / 'native-state.json', json_finite(next_native))
            self.native = next_native
        if any(e.get('provider') == 'antigravity' for e in entries.values()) or any(e.get('provider') == 'antigravity' for e in history.values()):
            hooks_seen.add('antigravity')
        if disabled_providers:
            entries = {k: v for k, v in entries.items() if v.get('provider') not in disabled_providers}
            history = {k: v for k, v in history.items() if v.get('provider') not in disabled_providers}
        for key, entry in history.items():
            if entry.get('navigation') == 'application' and self.installed.get(entry.get('provider')):
                entry['app'] = Path(self.installed[entry['provider']][0]).stem
        for key, entry in list(entries.items()):
            if entry.get('navigation') == 'application' and self.installed.get(entry.get('provider')):
                candidates = self.installed[entry['provider']]
                if not any(Path(candidate).stem == entry.get('app') for candidate in candidates):
                    entry['app'] = Path(candidates[0]).stem
            dismissal = dismissal_key(entry.get('turn'), entry['status'])
            if dismissed.get(key) == dismissal:
                del entries[key]
        priority = {'waiting': 0, 'completed': 1, 'running': 2}
        fields = {'id', 'turn', 'title', 'status', 'provider', 'source', 'navigation', 'navigation_id', 'open_url',
                  'app', 'bundle_id', 'resume_command', 'waiting_kind', 'stale', 'project'}
        def updated(entry):
            return parse_timestamp(entry.get('updated', 0))

        # Resolve cospan job -> parent Codex thread ownership when any cospan jobs exist.
        missing_callers = {key: job for key, job in cospan_jobs.items()
                           if (key in entries or key in history) and not job.get('caller_session_id')
                           and _caller_host_provider(job.get('caller_host')) in ('', 'codex')}
        targets = {job.get('flow_id') or job['id']: job for job in missing_callers.values()}
        job_owners = {}
        if targets and self.codex and hasattr(self.codex, 'cospan_job_owners'):
            job_owners = self.codex.cospan_job_owners(targets, active_ids=set(entries), history_ids=set(history))
            # Cache only verified dispatch receipts, never a project-based guess.
            for key, job in missing_callers.items():
                owner = job_owners.get(job.get('flow_id') or job['id'])
                cached = self._cospan_links.get(key)
                if not owner or owner == key:
                    continue
                job.update(caller_session_id=owner, caller_host=job['caller_host'] or 'codex')
                if cached and cached['id'] == job['id']:
                    cached.update(caller_session_id=owner, caller_host=job['caller_host'])
                    links_changed = True
        if links_changed:
            try:
                self._cospan_links = _save_cospan_links(self.data / 'cospan-links.json', self._cospan_links)
            except OSError:
                pass

        # Group active cospan child tasks under their parent task.
        active_parents = _resolve_cospan_parents(entries, cospan_jobs, job_owners, updated)
        active_subtasks = {}
        top_entries = {}
        for key, entry in entries.items():
            if key in active_parents:
                continue
            # Avoid leaving an already-completed cospan subtask orphaned at top-level
            # when its parent task is not active (dismissed, archived, or unavailable).
            if entry.get('status') == 'completed' and _is_cospan_entry(key, entry, cospan_jobs):
                continue
            top_entries[key] = entry
        for key, parent_id in active_parents.items():
            entry = entries[key]
            if parent_id in top_entries:
                sub = {k: v for k, v in entry.items() if k in fields}
                sub['title'] = _cospan_subtask_title(entry, cospan_jobs.get(key))
                active_subtasks.setdefault(parent_id, []).append(sub)
            elif not (entry.get('status') == 'completed' and _is_cospan_entry(key, entry, cospan_jobs)):
                top_entries[key] = entry

        tasks = []
        for key, entry in top_entries.items():
            item = {k: v for k, v in entry.items() if k in fields}
            subs = active_subtasks.get(key)
            if subs:
                item['subtasks'] = sorted(subs, key=lambda v: (priority[v['status']], v.get('source', ''), v['title']))
            tasks.append(item)
        tasks.sort(key=lambda v: (priority[v['status']], v.get('source', ''), v['title']))

        # Group history cospan child tasks under their parent task as well.
        history_parents = _resolve_cospan_parents(history, cospan_jobs, job_owners, updated)
        history_subtasks = {}
        top_history = {}
        for key, entry in history.items():
            parent_id = history_parents.get(key)
            if parent_id:
                sub = dict({k: v for k, v in entry.items() if k in fields}, updated=updated(entry))
                sub['title'] = _cospan_subtask_title(entry, cospan_jobs.get(key))
                history_subtasks.setdefault(parent_id, []).append(sub)
                continue
            top_history[key] = entry

        self.history = []
        for entry in sorted(top_history.values(), key=lambda entry: (-updated(entry), entry['id'])):
            item = dict({k: v for k, v in entry.items() if k in fields}, updated=updated(entry))
            subs = history_subtasks.get(entry['id'])
            if subs:
                item['subtasks'] = sorted(subs, key=lambda v: (-v.get('updated', 0), v['id']))
            self.history.append(item)
        self.entries = entries
        self.source_errors = errors
        health = []
        for key, (name, _, mode) in PRODUCTS.items():
            observed = key in hooks_seen or any(v.get('provider') == key for v in self.native.values())
            configured = installed_hooks.get(key)
            if not isinstance(configured, dict):
                configured = {}
            setup_error = configured.get('error')
            setup_error = setup_error if isinstance(setup_error, str) else ''
            is_disabled = key in disabled_providers
            state = '读取异常' if key in errors else ('已屏蔽' if is_disabled else ('已收到任务' if observed else ('已配置，等待新任务' if configured.get('installed') else ('已安装，待接入' if self.installed.get(key) else '未检测到客户端'))))
            if setup_error and not observed and not is_disabled:
                state = '接入配置异常'
            if key == 'codex' and self.codex and self.codex.database.exists() and key not in errors and not is_disabled:
                state = '已连接'
            detail = ''
            if key == 'qianwen':
                detail = '读取千问「工作」模式写入本机的任务记录。'
                if key not in errors and not observed and not is_disabled:
                    if next(qianwen_session_indexes(self.home), None):
                        state = '已连接'
                    elif self.installed.get(key):
                        state = '已安装，等待本地工作任务'
            if key == 'claude':
                detail = 'Claude 桌面的 Code 本地会话和 Claude Code CLI 使用相同的事件配置。'
            health.append(dict(id=key, name=name, mode=mode, state=state,
                               last_success=self._last_success.get(key, 0),
                               error_code=(self._error_codes.get(key, "read_error") if key in errors else "setup_error" if setup_error else ""),
                               disabled=is_disabled,
                               installed=bool(self.installed.get(key)), apps=self.installed.get(key, []),
                               error=errors.get(key, ''), setup_error=setup_error, detail=detail))
        snapshot = build_snapshot_payload(tasks, self.history, health, updated=now)
        encoded = json.dumps([tasks, self.history, health], ensure_ascii=False, sort_keys=True)
        if encoded == self.last_output:
            try:
                os.utime(snapshot_path, None)
            except FileNotFoundError:
                self.last_output = None
        if encoded != self.last_output:
            atomic_json(self.data / 'session.json', json_finite(entries))
            atomic_json(snapshot_path, snapshot)
            self.last_snapshot = snapshot
            self.last_output = encoded
        # A mute change alone can revoke queued alerts without changing the panel.
        stopped = {key for key, job in cospan_jobs.items() if job.get('status') in COSPAN_STOPPED_STATUSES}
        self._alerts.update(now, tasks, entries, disabled_providers | set(errors), self._alerts_muted, stopped)

    def publish_error(self, error):
        self._alerts.reset()
        self.last_output = None
        previous = self.last_snapshot or build_snapshot_payload([], [], [])
        try:
            snapshot = build_snapshot_payload(previous["tasks"], previous["history"], previous["sources"],
                                              error=type(error).__name__, updated=self.clock())
            atomic_json(self.data / 'snapshot.json', snapshot)
        except (TypeError, ValueError):
            atomic_json(self.data / 'snapshot.json', build_snapshot_payload([], [], [], error=type(error).__name__))
