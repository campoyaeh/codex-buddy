# 002 · 本地状态契约

状态：当前实现。更新：2026-12-01。默认目录 `~/.codex/task-manager`，可用 `TASK_PANEL_DATA_DIR` 指定隔离目录。

## 文件与所有者

| 文件 | 写入方 → 读取方 | 格式与约束 |
| --- | --- | --- |
| `snapshot.json` | UnifiedMonitor → TaskPanel / 输入镜像候选 | `schemaVersion:1`、`tasks:[]`、`history:[]`、`sources:[]`、`error:""`、`updated:epoch秒`。旧文件没有版本号仍按既有字段读取。 |
| `dismissed.json` | TaskPanel → 界面 / 采集器 | 保持 `id → key` 的 map；key 规则见下文。 |
| `settings.json` | SettingsStore → 各原生模块 / UnifiedMonitor | 保持平面字典、`styleVersion:3`、`settingsSchemaVersion:1`；保留未知增量字段，校验既有字段类型。 |
| `integrations.json` | integrations.py → 接入展示 / 聚合 | 逐来源接入结果；修改外部客户端配置须保留用户原有命令及非本工具字段。 |
| `session.json` | UnifiedMonitor → 内部 / 兼容使用者 | 内部会话状态，保持原顶层格式，不直接向 UI 发布。 |
| `native-state.json` | UnifiedMonitor → 启动恢复 | 来源未读与启动基线，保持原顶层格式。 |
| `input-mirror-history.json` | InputMirrorHistoryStore → 输入历史 | `version:1`、`retentionDays:7`、`entries:[]`；最多 200 条，未发送草稿另行保护。 |

## 输入草稿与历史作用域

`input-mirror-history.json` 保持既有顶层 `version:1`、`retentionDays` 与 `entries`。条目兼容添加 `scopeKey`、`scopeStrength`，旧文件缺省为弱身份。只有明确会话路由的 `strong` 键允许持久化：`v2|strong|<bundle>|<threadIdentity>`，不含 PID、AX 对象哈希或像素坐标；不同强键的历史不能因相同正文或相近前缀而合并。

非通用标题形成进程内 `medium` 键，原框为空或仍等于保存基线时才能恢复；纯工作区名不作为会话标题。无路由、标题通用时使用 `weak` 键，只有同一存活编辑器的连续编辑或非空原文与基线一致才能保留本地稿。未知空框重建或外部失焦后不把旧稿自动放入新会话；旧稿进入未读历史供手动恢复。中、弱键不用于重启后自动恢复。

明确强会话在内存未命中时，可从最近同键未发送历史恢复，前提是原框为空或仍为记录的旧前缀；恢复不自动发送。所有历史仍受七天、200 条保留策略约束。附件所有权继续由内存草稿与回放上下文保护，历史文本不是附件持久化副本。

## 投影、已读与时间

- `state_common.py` 是 Python 公共 IO、时间、已读键、产品元数据和 UI 投影出口。`StateContract.m` 通过同一份 [contract_vectors.json](../../Tests/fixtures/contract_vectors.json) 核验原生端转换。
- tasks / history 采用字段白名单；子任务仅经 `subtasks` 嵌套。pending、detail、session 等内部状态不进入正常或异常快照。
- 会话与快照均成功写入后，采集器才记录最后完整投影；异常沿用其任务、来源和层级，只更新 error 短码与时间。没有成功投影时发布完整空 envelope。
- 心跳以快照文件 mtime 为准；纯心跳不持续重写正文 `updated`，文件消失时重新发布完整投影。面板遇到损坏或非对象快照会重新读取，采集器在写入失败后继续重试。
- 合法 turn 为字符串，畸形值按空串。completed 的已读键为 `turn:completed`，running 为 `turn:running`，其他状态为 turn；隐藏运行中不吞掉后续完成提醒。
- 时间统一为 epoch 秒。数值及数字字符串按数量级识别秒、毫秒、微秒和纳秒，分界依次为 10¹¹、10¹⁴、10¹⁷（等于分界值时沿用较小单位）。布尔值、负数、超过 10²⁰ 或非有限的数值均归零。完整 ISO 日期时间支持 Z/z、带或不带冒号的时区偏移，省略时区按 UTC。缓存同时考虑文件变化、千问进程代次 / 3 秒重验与 hook 最近 24 小时截止点，文件未变不等于状态未变。
- 来源禁用仅控制显示，采集与来源健康继续保留；来源事件状态机、原生 / hook 双通道及 cospan 父子归属保持各自业务语义，见 [004](004-client-compatibility-and-integration.md)。

## 写入与演进

- Codex 日志只推进到完整换行，冷启动也会跨块找回上一条完整记录。单条坏记录、单个临时不可读的日志、缺少会话标识的 hook 都不阻断健康任务。缓存读取按顶层类型校验。面板按条验证活动任务、历史、子任务与来源，忽略损坏条目，保留同一列表中的有效记录。
- 发布前将导入的非有限浮点归零，公共 JSON 写入器拒绝非标准数字并保留旧文件。
- Python 用同目录唯一临时文件加原子替换；新建数据目录 0700，状态文件 0600。原生设置与已读也用原子写；不宣称多个文件构成数据库事务。
- app 与 collector 分别持有单实例锁，hook 按会话加锁。新增外部写方修改同一文件前，先定义协调协议。
- 扩展只做向后兼容添加，先发布兼容 reader，再切换 writer；不得直接把既有 map 改成 envelope。
