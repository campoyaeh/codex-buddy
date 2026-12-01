# 001 · 核心技术架构与选型

状态：当前实现。更新：2026-12-01，依据当前工作区源码；运行验证范围见 [005](005-verification-boundaries-and-benchmarks.md)。

## 技术选择

| 决定 | 原因与边界 |
| --- | --- |
| macOS 12+，AppKit / Objective-C | 延续现有原生浮窗、菜单栏、AX 与绘图实现；构建 arm64 / x86_64 通用包。当前无 Windows / Linux 客户端。 |
| Python 3 采集器 | 用标准库读取各来源 SQLite、JSONL 与 hook 事件，无第三方 Python 包依赖；分发仍依赖系统 Python 3 / Command Line Tools。 |
| 本地原子 JSON 桥接 | 让界面与采集进程独立恢复，沿用现有状态文件；原子性仅覆盖单文件，不提供跨文件事务。 |
| 保留轮询与缓存 | 现有增量读取、文件签名、进程代次和到期时间共同决定重算；量测未触发改造阈值，不切纯 FSEvents。 |
| 保留同步历史保存与 AX 兜底 | 200 条历史保存约 1.43ms；AX 通知配合 80ms 轮询，不假定所有目标应用都支持通知。详见 [005](005-verification-boundaries-and-benchmarks.md)。 |

## 模块与数据流

```text
客户端本地记录 ───────────────────┐
客户端 hook → task_bridge → events ├→ UnifiedMonitor → snapshot.json → TaskPanel
Codex SQLite / JSONL → Monitor ──┘         ↑                         │
                                  settings / dismissed ←───────────┘

输入镜像：InputMirror ↔ 目标应用 AX / 输入事件 → 草稿与本地历史
应用更新：AppUpdater → 已校验候选包 → update_apply → 启动确认 / 回滚
```

| 模块 / 源码入口 | 职责 |
| --- | --- |
| [TaskPanel.m](../../Sources/TaskPanel.m) | 应用入口、浮窗、任务展示、接入和跳转；持有 SettingsStore 与采集进程监督器。 |
| [task_monitor.py](../../Sources/task_monitor.py)、[providers.py](../../Sources/providers.py) | Codex 增量读取、多来源采集与聚合、来源健康、父子关联和快照发布；主循环约每秒一次。 |
| [task_bridge.py](../../Sources/task_bridge.py)、[integrations.py](../../Sources/integrations.py) | hook 事件标准化与逐会话写入；接入配置的备份、安装和移除。OpenCode 经 [插件](../../Sources/opencode-plugin/index.js) 桥接。 |
| [state_common.py](../../Sources/state_common.py)、[StateContract.m](../../Sources/StateContract.m) | Python 公共 IO、时间、已读键与快照投影；原生端对应转换，共用 [契约向量](../../Tests/fixtures/contract_vectors.json)。 |
| [client_registry.json](../../Sources/client_registry.json) | 16 类任务来源的稳定标识、名称、应用和模式；来源差异见 [004](004-client-compatibility-and-integration.md)。 |
| [SettingsStore.m](../../Sources/SettingsStore.m) | 全局设置、兼容迁移、原子保存与变更通知；面板注入庆祝模块。 |
| [MonitorSupervisor.m](../../Sources/MonitorSupervisor.m)、[BoundedDiagnostics.m](../../Sources/BoundedDiagnostics.m) | 子进程重启退避、成功后复位、Python 缺失提示；诊断只导出安全元数据。 |
| [InputMirror.m](../../Sources/InputMirror.m) | 输入镜像控制与视图；[Models](../../Sources/InputMirrorModels.m)、[AX](../../Sources/InputMirrorAX.m)、[Candidates](../../Sources/InputMirrorCandidates.m)、[HistoryStore](../../Sources/InputMirrorHistoryStore.m) 分别处理模型、系统适配、候选和历史。 |
| [Celebration.m](../../Sources/Celebration.m)、[Mascot.m](../../Sources/Mascot.m)、[PanelTheme.m](../../Sources/PanelTheme.m) | 庆祝、设置界面、角色绘制和主题；产品约束见 [003](003-product-framework-and-mascot-system.md)。 |
| [Updater.m](../../Sources/Updater.m)、[update_apply.py](../../Sources/update_apply.py) | 发布查询、候选验证和应用替换事务，独立于任务采集。 |

采集进程退出时，监督器以非阻塞读取收取最多 64 KiB 管道余量，在最近 4 KiB 字节中匹配固定错误名。退出诊断从临时文件创建到替换均使用 0600 权限。

来源失败仅影响该来源；全局采集异常用最后有效投影恢复。采集器无变化时仅更新快照 mtime，界面区分空闲与失联。千问进程探针限频 3 秒，hook 最近到期时间能主动打断缓存；具体字段与锁见 [002](002-local-state-contract.md)。

输入镜像与采集是并行子域：候选刷新前由主线程捕获 AX 字符串，后台只解析文件与 SQLite；同应用刷新期间沿用有效候选，非空查询零匹配时不拦截回车。草稿身份与临时 AX 传输句柄分离：明确路由使用不含 PID、对象哈希或坐标的强会话键；标题只提供进程内的中等证据，无可识别会话时采用保守的弱上下文规则，见 [002](002-local-state-contract.md)。普通客户端保留 AX 写入兼容路径；Codex 通过 PID 定向粘贴一次填入正文，已选技能与文件保留字面量，避免硬件触发符与盲 Tab 回放。回读只接受有限空白、换行、列表与已登记引用的等价，保留 Emoji 合字等 Unicode 实义。

提交优先操作当前 composer 的主发送按钮；运行态 Queue 与 Steer 并存时选择 Queue。按钮禁用先等待最多 240ms，只有明确未投递时才允许一次 Return 兼容提交。Success、CannotComplete 与模糊失败都按可能已投递处理，不因正文未清空而重发。只有观察到非空文字消费才标已发送并清稿；未确认时保留草稿、附件并提示检查原窗口。剪贴板按所有权恢复，真实用户介入仍会中断同步。独立 WebKit 跨进程验证与真实 Codex 验收分别记录，边界见 [005](005-verification-boundaries-and-benchmarks.md)。

## 构建、安装与更新

- [VERSION](../../VERSION) 是版本源；[project-files.sh](../../scripts/project-files.sh) 统一原生源码和运行资源清单。[build.sh](../../scripts/build.sh) 用 clang 双架构构建、干净暂存并签名，再替换构建产物；[package.sh](../../scripts/package.sh) 生成 DMG 与配对 SHA-256。
- 本地构建与分发产物由 `scripts/prepare-macos-artifacts.sh` 保存在 `.artifacts.noindex/` 的 `build/`、`dist/`，原路径保留相对符号链接。构建仅持久化签名 App 的 ZIP；检查、安装及 DMG 打包在临时目录解包并随事务清理，避免 `.noindex` 内完整 App 被 Launch Services 重新登记。旧构建 App 保留为压缩备份。
- 正式 App 安装在 `/Applications/工头喵.app`，LaunchAgent 指向正式可执行文件，并注册/导入 Spotlight；旧 `~/.codex/bin/工头喵.app` 保留指向它的兼容链接，避免隐藏目录中的应用无法搜索。正式运行优先使用包内资源；[install.sh](../../scripts/install.sh) 继续保留 `~/.codex/bin` 松散副本兼容旧 hook 和服务标签 `com.openai.codex-task-complete-popup.watch`。生产包不含原生测试目标。
- 自动更新要求同名 DMG / 摘要均有有效 HTTPS 地址，摘要必须通过，再校验 BundleID、版本、严格代码签名及适用的 TeamID。校验材料缺失时走发布页手动下载。
- helper 通过独立参数执行，不拼接 shell；暂存、验证、备份、替换后，只有新进程回传匹配的 token、版本、路径和 PID 才提交并清理备份；失败恢复旧包并重启。
- 本机签名 / ad-hoc 检查只证明相应完整性，不等同于 Developer ID、公证或公开发行者认证。

开发命令见根 [README](../../README.md)，状态格式见 [002](002-local-state-contract.md)。
