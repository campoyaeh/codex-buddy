#!/usr/bin/env python3
"""Fail-open hook receiver. Never prints decisions or changes client actions."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import sys
import time
import uuid

from providers import PRODUCTS, atomic_json, read_json, task


START = {'UserPromptSubmit', 'beforeSubmitPrompt', 'userPromptSubmitted', 'BeforeAgent',
         'pre_user_prompt', 'TurnStarted', 'PreInvocation'}
ACTIVE = {'PreToolUse', 'PostToolUse', 'preToolUse', 'postToolUse', 'BeforeTool',
          'AfterTool', 'PermissionResult', 'ElicitationResult', 'PostToolUseFailure', 'PermissionDenied'}
DONE = {'Stop', 'stop', 'agentStop', 'AfterAgent', 'post_cascade_response', 'TurnCompleted'}
WAIT = {'PermissionRequest', 'permissionRequest', 'Elicitation'}
END = {'SessionEnd', 'sessionEnd', 'session.end', 'StopFailure'}
QUESTION_TOOLS = {'ask_question', 'AskUserQuestion', 'ask_user_question', 'ask_user',
                  'request_user_input', 'ask_followup_question'}
APPROVAL_TOOLS = {'notify_user'}


def _tool_call_info(payload):
    tool_call = payload.get('toolCall') if isinstance(payload.get('toolCall'), dict) else {}
    tool_name = payload.get('tool_name') or payload.get('toolName') or tool_call.get('name') or ''
    if not isinstance(tool_name, str):
        tool_name = ''
    tool_id = tool_call.get('id') or payload.get('tool_use_id') or payload.get('toolUseId') or ''
    if not isinstance(tool_id, str):
        tool_id = ''
    args = tool_call.get('args') if isinstance(tool_call.get('args'), dict) else payload.get('tool_input')
    if not isinstance(args, dict):
        args = {}
    return tool_name, tool_id, args


def _waiting_kind_for_pre_tool(tool_name, args):
    if tool_name in QUESTION_TOOLS:
        return 'question'
    if tool_name in APPROVAL_TOOLS:
        return 'approval'
    if tool_name in ('write_file', 'edit_file'):
        meta = args.get('ArtifactMetadata') if isinstance(args.get('ArtifactMetadata'), dict) else {}
        if meta.get('RequestFeedback') is True:
            return 'approval'
    return ''


def _is_subagent_payload(provider, event, payload):
    if event in ('SubagentStart', 'SubagentStop', 'subagentStart', 'subagentStop'):
        return True
    if any(payload.get(k) for k in (
            'is_subagent', 'isSubagent',
            'parent_conversation_id', 'parentConversationId',
            'parent_session_id', 'parentSessionId',
            'parent_id', 'parentId')):
        return True
    if provider == 'claude' and payload.get('agent_id'):
        return True
    if provider == 'antigravity':
        depth = payload.get('nesting_depth', payload.get('nestingDepth'))
        try:
            if depth is not None and int(depth) > 0:
                return True
        except (ValueError, TypeError):
            pass
    return False


def receive(provider, event, payload, data, now=None):
    if provider not in PRODUCTS or not isinstance(payload, dict):
        return None
    if provider == 'claude' and os.environ.get('DEVIN_PROJECT_DIR'):
        provider = 'windsurf'
    now = now or time.time()
    # Subagent ends do not complete the parent. Registered hooks observe only
    # the main lifecycle; explicit subagent payloads are excluded as well.
    if _is_subagent_payload(provider, event, payload):
        return None
    session = next((payload.get(k) for k in ('session_id', 'sessionId', 'conversation_id', 'conversationId', 'cascade_id') if payload.get(k)), None)
    if not isinstance(session, str) or len(session) > 512:
        return None  # Never merge concurrent sessions using cwd as identity.
    key = provider + ':' + session
    digest = hashlib.sha256(key.encode()).hexdigest()
    root = Path(data) / 'events'
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = root / (digest + '.json')
    with (root / (digest + '.lock')).open('a') as lock:
        os.chmod(lock.name, 0o600)
        fcntl.flock(lock, fcntl.LOCK_EX)
        previous = read_json(path, {})
        status = previous.get('status', 'stopped')
        notification = payload.get('notification_type', payload.get('notificationType', payload.get('type', '')))
        if payload.get('event_id') and previous.get('event_id') == payload['event_id']:
            return previous
        if event == 'SessionMetadata':
            pass
        elif event in WAIT:
            status = 'waiting'
        elif event in ('Notification', 'notification'):
            if notification not in ('permission_prompt', 'elicitation_dialog', 'idle_prompt'):
                return None
            if notification == 'idle_prompt' and status == 'completed':
                return None
            status = 'waiting'
        elif event in START or event in ACTIVE:
            status = 'running'
            tool_name, _, tool_args = _tool_call_info(payload)
            if event in ('PreToolUse', 'preToolUse', 'BeforeTool') and _waiting_kind_for_pre_tool(tool_name, tool_args):
                status = 'waiting'
        elif event in DONE:
            termination = str(payload.get('terminationReason') or '').lower()
            raw_status = str(payload.get('status') or '').lower()
            if (payload.get('error')
                  or termination in ('error', 'max_steps_exceeded', 'max_invocations', 'max_forced_invocations',
                                     'max_token_budget_exceeded', 'canceled', 'cancelled', 'user_canceled',
                                     'user_cancelled', 'terminal_custom_hook')
                  or raw_status in ('aborted', 'error', 'canceled', 'cancelled')):
                status = 'stopped'
            elif provider == 'antigravity' and payload.get('fullyIdle') is False:
                status = 'running'
            elif previous.get('status') == 'waiting':
                status = 'waiting'
            else:
                status = 'completed'
        elif event in END:
            status = 'completed' if previous.get('status') == 'completed' and event != 'StopFailure' and payload.get('reason') not in ('abort', 'error', 'timeout') else 'stopped'
        else:
            return None
        explicit_turn = next((payload.get(k) for k in ('turn_id', 'turnId', 'generation_id', 'generationId', 'prompt_id') if payload.get(k)), '')
        prev_protocol_turn = str(previous.get('protocol_turn') or previous.get('turn') or '')
        # Ignore late explicit-turn results/tool completions after a newer turn has started.
        late_result_events = DONE | END | {'PostToolUse', 'postToolUse', 'AfterTool', 'PostToolUseFailure',
                                           'PermissionDenied', 'PermissionResult', 'ElicitationResult'}
        if explicit_turn and event in late_result_events and prev_protocol_turn and str(explicit_turn) != prev_protocol_turn:
            return None
        explicit_turn_changed = bool(explicit_turn and prev_protocol_turn and str(explicit_turn) != prev_protocol_turn)
        tool_name, tool_id, tool_args = _tool_call_info(payload)
        pre_tool_kind = _waiting_kind_for_pre_tool(tool_name, tool_args) if event in ('PreToolUse', 'preToolUse', 'BeforeTool') else ''
        waiting_kind = 'approval' if event in WAIT else (pre_tool_kind if pre_tool_kind else ('question' if status == 'waiting' else ''))
        pending = {}
        if provider == 'claude':
            # Tool hooks from concurrent main-agent calls can interleave. An
            # unrelated tool finishing must not clear a pending question.
            pending = dict(previous.get('pending', {}))
            tool = payload.get('tool_name', '')
            token = payload.get('tool_use_id') or tool or 'permission'
            # PermissionRequest omits tool_use_id in Claude's protocol. Match
            # the eventual result using its tool name and original input.
            permission_token = 'permission:' + tool + ':' + hashlib.sha256(json.dumps(payload.get('tool_input', {}), sort_keys=True).encode()).hexdigest()
            if event in START or explicit_turn_changed:
                pending.clear()
            if event == 'PermissionRequest':
                pending[permission_token] = 'approval'
            elif event == 'PreToolUse' and tool == 'AskUserQuestion':
                pending[token] = 'question'
            elif event in ('PostToolUse', 'PostToolUseFailure', 'PermissionDenied'):
                pending.pop(token, None)
                pending.pop(permission_token, None)
            elif event == 'Elicitation':
                pending['mcp:' + str(payload.get('elicitation_id') or payload.get('mcp_server_name', ''))] = 'question'
            elif event == 'ElicitationResult':
                pending.pop('mcp:' + str(payload.get('elicitation_id') or payload.get('mcp_server_name', '')), None)
            if event in END or (event == 'PostToolUseFailure' and payload.get('is_interrupt')):
                status = 'stopped' if event != 'SessionEnd' else status
                pending.clear()
            elif pending:
                status = 'waiting'
            if status == 'waiting':
                waiting_kind = 'question' if 'question' in pending.values() else (next(iter(pending.values()), '') or previous.get('waiting_kind') or waiting_kind)
            else:
                waiting_kind = ''
        elif provider == 'antigravity':
            raw_pending = previous.get('pending')
            pending = dict(raw_pending) if isinstance(raw_pending, dict) else {}
            last_input = payload.get('lastUserInput') if isinstance(payload.get('lastUserInput'), str) else ''
            inv_num = payload.get('invocationNum')
            if explicit_turn_changed:
                pending.clear()
            if event in START:
                prev_input = previous.get('last_user_input') if isinstance(previous.get('last_user_input'), str) else ''
                new_user_turn = (
                    previous.get('status') in (None, 'completed', 'stopped')
                    or (last_input and prev_input and last_input != prev_input)
                    or (last_input and not prev_input and inv_num == 1)
                )
                if new_user_turn:
                    pending.clear()
            elif event == 'PreToolUse' and pre_tool_kind:
                if tool_id:
                    pending[tool_id] = pre_tool_kind
                else:
                    base = tool_name or 'waiting'
                    idx = 1
                    while f'{base}#{idx}' in pending:
                        idx += 1
                    pending[f'{base}#{idx}'] = pre_tool_kind
            elif event == 'PostToolUse':
                if tool_id:
                    pending.pop(tool_id, None)
                elif tool_name:
                    if tool_name in pending:
                        pending.pop(tool_name, None)
                    else:
                        prefix = tool_name + '#'
                        match_key = next((k for k in pending if k.startswith(prefix)), None)
                        if match_key is not None:
                            pending.pop(match_key, None)
            elif event in DONE or event in END:
                if status == 'stopped' or (event in DONE and payload.get('fullyIdle') is True):
                    pending.clear()
                    if event in DONE and status == 'waiting':
                        status = 'completed'
            if pending and status != 'stopped':
                status = 'waiting'
            if status == 'waiting':
                waiting_kind = 'question' if 'question' in pending.values() else (next(iter(pending.values()), '') or previous.get('waiting_kind') or waiting_kind or 'question')
            else:
                waiting_kind = ''
        base_turn = str(explicit_turn or previous.get('base_turn') or previous.get('turn') or uuid.uuid4())
        new_turn = False
        if event in START and (provider == 'claude' or previous.get('status') in (None, 'completed', 'stopped')) and not explicit_turn:
            base_turn = str(uuid.uuid4())
            new_turn = True
        elif explicit_turn_changed:
            new_turn = True
        raw_seq = previous.get('waiting_seq')
        prev_seq = raw_seq if isinstance(raw_seq, int) and not isinstance(raw_seq, bool) and raw_seq >= 0 else 0
        waiting_seq = 0 if new_turn else prev_seq
        if provider == 'antigravity' and status == 'waiting' and (new_turn or previous.get('status') != 'waiting'):
            waiting_seq += 1
        turn = f'{base_turn}:w{waiting_seq}' if (provider == 'antigravity' and status == 'waiting' and waiting_seq > 1) else base_turn
        roots = payload.get('workspace_roots') or payload.get('workspacePaths') or []
        cwd = payload.get('cwd') or payload.get('working_directory') or (roots[0] if roots else '')
        prompt = payload.get('prompt') or payload.get('user_prompt') or payload.get('lastUserInput') or payload.get('tool_info', {}).get('user_prompt')
        if provider == 'qwencode':
            prompt = payload.get('submitted_prompt', '')
        if not isinstance(prompt, str):
            prompt = ''
        title = payload.get('title') or previous.get('title') or (Path(cwd).name if cwd else PRODUCTS[provider][0])
        if prompt and event in START:
            title = prompt.splitlines()[0].strip()[:160] or title
        entry = task(provider, session, turn, title, status, updated=now,
                     navigation='application', app=PRODUCTS[provider][1][0] if PRODUCTS[provider][1] else '',
                     project=Path(cwd).name if cwd else '', event=event,
                     event_id=payload.get('event_id', ''),
                     waiting_kind=waiting_kind)
        if provider == 'claude':
            entry['pending'] = pending
            if explicit_turn:
                entry['protocol_turn'] = str(explicit_turn)
            elif not new_turn and previous.get('protocol_turn'):
                entry['protocol_turn'] = str(previous['protocol_turn'])
        elif provider == 'antigravity':
            entry['pending'] = pending
            entry['base_turn'] = base_turn
            entry['waiting_seq'] = waiting_seq
            if explicit_turn:
                entry['protocol_turn'] = str(explicit_turn)
            elif not new_turn and previous.get('protocol_turn'):
                entry['protocol_turn'] = str(previous['protocol_turn'])
            last_input = payload.get('lastUserInput') if isinstance(payload.get('lastUserInput'), str) else ''
            entry['last_user_input'] = last_input or previous.get('last_user_input', '')
        # Only known, non-mutating session links. Other clients return to the
        # application; terminal sessions offer a copyable resume command in UI.
        if provider in ('claude', 'qwencode', 'gemini', 'copilot', 'kimi'):
            commands = {'claude': 'claude --resume', 'qwencode': 'qwen --resume', 'gemini': 'gemini --resume',
                        'copilot': 'copilot --resume', 'kimi': 'kimi --session'}
            import shlex
            entry['resume_command'] = commands[provider] + ' ' + shlex.quote(session)
        atomic_json(path, entry)
        return entry


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--provider', required=True, choices=PRODUCTS)
    parser.add_argument('--event', required=True)
    parser.add_argument('--data-dir', default=os.environ.get('TASK_PANEL_DATA_DIR', str(Path.home() / '.codex/task-manager')))
    args = parser.parse_args()
    try:
        raw = sys.stdin.buffer.read(2 * 1024 * 1024)
        receive(args.provider, args.event, json.loads(raw), Path(args.data_dir))
    except Exception:
        # An observer must not break approval, inject context or block an agent.
        pass


if __name__ == '__main__':
    main()
