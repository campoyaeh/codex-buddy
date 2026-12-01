"""Versioned UI projections and shared, dependency-free local state IO."""
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import re
import tempfile
import time


def read_json(path, default=None):
    try:
        value = json.loads(Path(path).read_text(encoding='utf-8'))
        if isinstance(default, dict) and not isinstance(value, dict):
            return default
        return value
    except (OSError, ValueError, UnicodeError):
        return default


def atomic_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    name = None
    payload = json.dumps(value, ensure_ascii=False, allow_nan=False)
    try:
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', prefix=path.name + '.',
                                         suffix='.tmp', dir=path.parent, delete=False) as handle:
            name = handle.name
            os.fchmod(handle.fileno(), 0o600)
            handle.write(payload)
        os.replace(name, path)
    finally:
        if name:
            try:
                os.unlink(name)
            except OSError:
                pass


def parse_timestamp(value):
    if isinstance(value, bool) or not isinstance(value, (str, int, float)):
        return 0.0
    try:
        number = float(value)
    except OverflowError:
        return 0.0
    except ValueError:
        text = value.strip().replace(' ', 'T', 1)
        if text.endswith(('Z', 'z')):
            text = text[:-1] + '+00:00'
        text = re.sub(r'([+-]\d\d)(\d\d)$', r'\1:\2', text)
        text = re.sub(r'\.(\d+)', lambda m: '.' + (m[1] + '000000')[:6], text)
        try:
            date = datetime.fromisoformat(text)
            if date.tzinfo is None:
                date = date.replace(tzinfo=timezone.utc)
            return date.timestamp()
        except (ValueError, OSError, OverflowError):
            return 0.0
    if not 0 <= number <= 1e20:
        return 0.0
    if number > 1e17:
        return number / 1e9
    if number > 1e14:
        return number / 1e6
    return number / 1000 if number > 1e11 else number


def json_finite(value):
    """Normalize imported non-standard numbers before persisting external state."""
    if isinstance(value, dict):
        return {key: json_finite(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [json_finite(item) for item in value]
    if isinstance(value, float) and not math.isfinite(value):
        return 0.0
    return value


def dismissal_key(turn, status):
    turn = turn if isinstance(turn, str) else ''
    return turn + (':completed' if status == 'completed' else ':running' if status == 'running' else '')


TASK_FIELDS = frozenset(('id', 'turn', 'title', 'status', 'provider', 'source', 'navigation',
                        'navigation_id', 'open_url', 'app', 'bundle_id', 'resume_command',
                        'waiting_kind', 'stale', 'project', 'updated'))


def _projection(items):
    result = []
    for item in items if isinstance(items, (list, tuple)) else []:
        if not isinstance(item, dict):
            continue
        copy = {k: v for k, v in item.items() if k in TASK_FIELDS}
        if isinstance(item.get('subtasks'), list):
            copy['subtasks'] = _projection(item['subtasks'])
        result.append(copy)
    return result


def build_snapshot_payload(tasks, history, sources, error='', updated=None, schema_version=1):
    return json_finite(dict(schemaVersion=schema_version, tasks=_projection(tasks), history=_projection(history),
                sources=sources if isinstance(sources, list) else [], error=str(error or ''),
                updated=time.time() if updated is None else updated))


def load_products():
    records = read_json(Path(__file__).with_name('client_registry.json'), [])
    if not records:
        raise RuntimeError('client_registry.json is missing or invalid')
    return {v['id']: (v['name'], tuple(v['apps']), v['mode']) for v in records if v.get('provider', True)}


PRODUCTS = load_products()
