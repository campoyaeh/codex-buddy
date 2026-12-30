# 004 · 客户端兼容与接入

状态：已实现接入，逐款验证程度不同。更新：2026-12-30；矩阵沿用 2026-11-18 的验证记录，并补充至 2026-11-28 的实际读取结果。协议会随客户端版本变化，新增适配须重新核对。

## Antigravity 会话定位

普通点击只尝试打开目标会话。缺少辅助功能权限、无法确认目标会话这两类提示在每次启动后各自动出现一次，分别在 6 秒和 3 秒后收起。手动关闭授权提示仍会记住偏好，可从主面板重新申请权限。当前和历史列表中有效的 Antigravity 主任务和子任务均可右键选择「复制会话 ID」，复制目标与跳转一致。复制结果提示 2 秒，复制本身不改变已读状态。

## 16 类来源

各来源独立使用，不要求安装 Codex。协议测试仅证明本工具对输入的解释及配置生成；本地历史读取、真实新任务、跳转和完整在线验收分别记录。

| 来源 | 数据 / 配置入口 | 返回方式 | 已有验证与限制 |
| --- | --- | --- | --- |
| Codex | `state_5.sqlite`、rollout JSONL、已读回执 | 精确聊天链接 | 真实本地读取；11-28 实际待答场景通过。 |
| Claude Code | `~/.claude/settings.json` 生命周期事件 | Claude 应用 / CLI 恢复命令 | 隔离配置链路与正式 bridge 受控事件通过；3.1623.0 Code 页曾打开，不等于真实新任务验收。 |
| Cursor | `~/.cursor/hooks.json` | 返回 Cursor | 协议测试；未安装实测，聊天深链未验。 |
| GitHub Copilot | `~/.copilot/hooks/ai-task-monitor.json` | 编辑器 / CLI 恢复命令 | CLI 协议测试；不采集云端 Agent，IDE 须加载对应事件。 |
| Antigravity | `~/.gemini/config/hooks.json` 具名配置组、`conversation_summaries.db`、`annotations/*.pbtxt` | AX 按 ID 定位，子任务返回主会话 | 双通道融合标题/项目名与活跃桌面发现；`last_user_view_time` 原生已读回执；未授权或未能确认定位时保留提醒及剪贴板内容。 |
| Gemini CLI / Code Assist | `~/.gemini/settings.json` | CLI 恢复命令 | 协议测试，超时单位为毫秒；不推定普通 Gemini 聊天应用支持同一协议。 |
| Windsurf / Devin | `~/.codeium/windsurf/hooks.json`、`~/.config/devin/config.json` | 对应应用 | 旧 Cascade / 新 Devin Local 分别配置；未安装实测。 |
| OpenCode | `~/.config/opencode/plugins/ai-task-monitor`、V1 SQLite | 返回应用 | V2 与 V1 1.18.29+ 插件事件隔离验证；未安装实测。 |
| TRAE | `~/.trae-cn/hooks.json`、`~/.trae/hooks.json` | 返回 TRAE | 协议测试；客户端须启用全局 Hook，未安装实测。 |
| CodeBuddy | `~/.codebuddy/settings.json`、`codebuddy-sessions.vscdb` | 对应国内 / 国际应用 | CN 4.12.4 真实记录读取；生命周期用隔离数据验证。 |
| Qoder / Qoder CN | `~/.qoder/settings.json`、`~/.qoder-cn/settings.json` | 返回 Qoder | 协议测试；实际版本配置路径待实机确认。 |
| Qwen Code | `~/.qwen/settings.json` | `qwen --resume` 命令 | 协议测试；工具续轮 prompt 不视为人类新输入。 |
| 千问「工作」 | 只读本地任务索引与轮次记录 | 精确会话链接 | 5.2.0.298 待答、完成、跳转曾实测；索引 v1 / v3 及事件 schema v2 已核实，未知版本拒绝。11-28 v3 补丁仅验证既有记录读取，未跑在线新任务。 |
| DeepSeek Harness | `~/.dsh/storages/session_projcache/sessions` | 返回应用 | 0.2.2-rc.1 历史格式真实读取；运行 / 待答 / 结束用隔离记录验证。 |
| MiniMax Agent / Code | `~/.minimax/v2/sqlite/runtime-state.sqlite` | 返回应用 | Code 3.1.16 真实读取；终态优先使用 `turn_ingress`。 |
| Kimi Code | `~/.kimi-code/config.toml` | CLI 会话命令 | 协议测试；真实客户端待验。 |

## 状态与来源差异

- 来源 + 会话组成唯一标识；Codex 保留历史 ID，兼容已读 / 移除记录。明确开始、工具、权限、结构化提问、结束与退出分别处理；旧 turn 的迟到结束不能结束新任务，子 Agent 结束不能直接完成父任务。
- [统一采集器](../../Sources/providers.py)按 Cospan 的 Codex 会话 ID 匹配委派记录，含保留的 sessions 和归属缓存。仅当会话匹配且当轮 `task_started.turn_attribution.turn_trigger` 为 `exec` 时，[Codex 采集器](../../Sources/task_monitor.py)忽略 `request_user_input_async`，不登记未答项。同步提问不受影响。每轮重新判断，前台 `composer`、归属不明或缺少轮次来源时保留原提醒。标题、项目名和问题文案不作为过滤依据。归属变化会重读该会话的最新轮次，再应用已读与完成回执。迟到的归属可撤下待答，已播放的语音无法撤回。
- cospan 子任务优先按 `caller_session_id` 与宿主归入父任务的 `subtasks`，兼容裸 ID 和 `provider:session`。通过 `flow_id` 或指向流程的 `parent_job_id` 继承流程调用者。多级归属收敛到根任务，遇环停止关联。
- 缺少调用者时，采集器读取 Codex 日志中成功的 `cospan_send` 或 `cospan_flow` 派发回执，分别核对 job ID 或流程 ID。普通对话、诊断输出、查询与等待结果均不能证明归属。每轮最多检查 60 个会话，优先活跃会话和创建至更新时间覆盖委派时刻的同项目会话。缺少工作目录的旧记录按会话时间范围查找回执。已验证的归属按 [002](002-local-state-contract.md) 缓存。
- 流程任务、明确由 Codex 发起的任务和仅剩 `sessions` 或缓存的旧任务不按项目名猜测父任务。其余缺少归属的任务仅在项目和宿主匹配的非协同候选唯一时归组。找不到活跃父任务时，保留仍在运行或待输入的任务，完成项仅保留历史。
- `attention` 且 `reason=hard_timeout` 表示委派已超时。采集器清除旧运行和待答状态，历史标为 `stopped` 并显示“已超时”，不触发成功提醒。已有超时结束时间时，晚于该时间更新的原生会话不受旧超时约束。单独的 `attention` 或 `blocked` 保留原生判断。
- Antigravity 注册 `PreInvocation`、`PreToolUse`（精准匹配 `ask_question`/`notify_user` 等交互提问工具，不拦截常规工具）、`PostToolUse` 与 `Stop`，并通过 `pending` 账本隔离并发工具与维护同轮重复等待代次；`Stop` 错误/取消判定优先于 `fullyIdle=false`，正常 `fullyIdle=false` 保持运行。结合 `conversation_summaries.db` 与 `annotations/*.pbtxt` 补齐真实标题、项目名、原生桌面活跃发现、`WAITING` 校正、漏 `Stop`/后台任务结束转完成（经 `transcript.jsonl` 尾部完整非错误校验）及 `last_user_view_time` 原生已读消除；已归档、被终止、已删除（`conversation_summaries.db` 与 `annotations/*.pbtxt` 均缺失且超过 5 秒缓冲期）及非 cospan CLI 会话不进入活跃列表。正常 CLI 退出保留已有未读完成结果；错误、取消与异常退出不触发成功庆祝。
- 无原生已读回执的来源首次只建基线，不恢复全部历史完成提醒；之后观察到的未读完成持久保留。成功跳转才将待输入 / 完成标为本工具已读；打开失败或仅复制命令时保留提醒，不改其他客户端原生已读。
- 单来源失败展示原因，其他来源继续采集；运行 / 等待事件超过 24 小时无新事件时退出活跃列表，不推断为完成。来源禁用只过滤展示。
- Claude 按 `tool_use_id` 隔离并发提问与回答，权限事件以工具名 / 输入匹配；子 Agent 的 `agent_id` 独立，其他工具结束不解除未答问题。API 错误与明确中断不庆祝，普通工具失败允许主任务继续，新用户输入建立新轮次。
- 千问按工具调用 ID 配对提问 / 回答；应用关闭后未结束旧轮次退出活跃列表。仅覆盖本机已有记录，纯云端任务未覆盖；快照只保存任务元数据。

## 配置保护

安装器仅对已有客户端目录 / 应用添加观察配置，显式 `--provider` 可准备指定来源。每次实际修改前备份原配置；只移除本工具命令，保留同组用户 hook、模型、鉴权与权限策略，不保证逐字还原原文件。无效 JSON 或同名自定义插件冲突时保留原件并报错。事件接收失败保持退出码 0 与空输出，不替客户端作批准 / 拒绝决定。

移除全部观察配置：`/usr/bin/python3 ~/.codex/bin/integrations.py --remove`；单来源加 `--provider claude` 等来源 ID。实现见 [integrations.py](../../Sources/integrations.py)、[task_bridge.py](../../Sources/task_bridge.py)；来源名录见 [client_registry.json](../../Sources/client_registry.json)。

## 协议参考

[Claude](https://code.claude.com/docs/en/hooks) · [Cursor](https://cursor.com/docs/hooks) · [Copilot](https://docs.github.com/en/copilot/reference/hooks-reference) · [Antigravity](https://antigravity.google/docs/hooks) · [Gemini](https://geminicli.com/docs/hooks/reference/) · [Devin](https://docs.devin.ai/cli/extensibility/hooks/overview) · [TRAE](https://docs.trae.cn/ide_hook-configuration-reference) · [CodeBuddy](https://www.codebuddy.ai/docs/cli/hooks) · [Qoder](https://docs.qoder.com/extensions/hooks) · [Qwen](https://qwenlm.github.io/qwen-code-docs/en/users/features/hooks/) · [Kimi](https://www.kimi.com/code/docs/en/kimi-code-cli/customization/hooks.html) · [OpenCode](https://opencode.ai/docs/build/plugins/server)
