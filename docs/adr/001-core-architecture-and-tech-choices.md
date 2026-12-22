# 001 · 核心技术架构与选型

状态：当前实现。更新：2026-12-03，依据当前工作区源码；运行验证范围见 [005](005-verification-boundaries-and-benchmarks.md)。

## 技术选择

| 决定 | 原因与边界 |
| --- | --- |
| macOS 12+，AppKit / Objective-C | 延续现有原生浮窗、菜单栏、AX 与绘图实现；构建 arm64 / x86_64 通用包。当前无 Windows / Linux 客户端。 |
| Python 3 采集器 | 用标准库读取各来源 SQLite、JSONL 与 hook 事件，无第三方 Python 包依赖；分发仍依赖系统 Python 3 / Command Line Tools。 |
| 本地原子 JSON 桥接 | 让界面与采集进程独立恢复，沿用现有状态文件；原子性仅覆盖单文件，不提供跨文件事务。 |
| 保留轮询与缓存 | 现有增量读取、文件签名、进程代次和到期时间共同决定重算；量测未触发改造阈值，不切纯 FSEvents。 |
| 编辑、观察与存储解耦 | 本地编辑按受影响段落及属性差异排版；历史 450ms 合并捕获，后台串行原子写不可变快照，显式停止/退出完成最终 flush。唯一观察调度器统筹活跃 80ms / 空闲 350ms 与合并唤醒；镜像持键盘时停表，晚到消费确认保持独立准入。不假定目标支持 AX 通知或后台写值。详见 [005](005-verification-boundaries-and-benchmarks.md)。 |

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
| [InputMirror.m](../../Sources/InputMirror.m) | 草稿、候选视图与提交事务编排。[Editor](../../Sources/InputMirrorEditor.m) 独立处理本地按键、IME、列表、增量属性和局部重绘；[ObservationScheduler](../../Sources/InputMirrorObservationScheduler.m) 独占外部观察计时器及合并唤醒；[Models](../../Sources/InputMirrorModels.m)、[AX](../../Sources/InputMirrorAX.m)、[Candidates](../../Sources/InputMirrorCandidates.m)、[HistoryStore](../../Sources/InputMirrorHistoryStore.m) 分别处理模型、系统适配、候选及有序后台快照。 |
| [WaitingForemanStage.m](../../Sources/WaitingForemanStage.m)、[WaitingForemanCatalog.m](../../Sources/WaitingForemanCatalog.m) | 浮窗顶边伙伴、动作与台词。[故事编译器](../../scripts/compile-partner-stories.py) 离线生成 27 部故事 WebP 及 `motion-manifest.json`。按铃采用前肢关节网格和独立铃帽，其余故事用关键姿势、局部轨迹及道具图层生成每秒 24 个动作采样。播放器按每秒 48 拍映射已渲染的画面。人物首格与完整图集分别在后台解码，独立的 250×200 首格可即时复用。舞台从第 0 格按原始 240 拍曝光表播放，串行预读下一段；图集缓存上限 52MiB，加载代次隔离过期回调，每 5 秒完成一圈后切换故事。历史资源继续按缺省 16×8 / 60fps 兼容。 |
| [Celebration.m](../../Sources/Celebration.m)、[Mascot.m](../../Sources/Mascot.m)、[PanelTheme.m](../../Sources/PanelTheme.m)、[InputMirrorTheme.m](../../Sources/InputMirrorTheme.m) | 庆祝与设置、角色、全局外观和镜像材质绘制。庆祝模块通过主面板提供的回调读取镜像窗口的可见区域。产品约束见 [003](003-product-framework-and-mascot-system.md)。 |
| [Updater.m](../../Sources/Updater.m)、[update_apply.py](../../Sources/update_apply.py) | 发布查询、候选验证和应用替换事务，独立于任务采集。 |

[StackChanAlerts](../../Sources/stackchan_alerts.py) 在统一快照成功发布后，将可提醒的状态变化原子写入同目录的独立文件。配套 stack 进程按原有计时器读取，独占已绑定机器人的 USB 连接，按设备持久去重并校验固件版本、ELF 和语音指纹。工头喵不打开串口，不等待回执；文件写入失败不影响任务快照或其他来源。两者使用[本地状态契约](002-local-state-contract.md#stackchan-提醒)。

采集进程退出时，监督器以非阻塞读取收取最多 64 KiB 管道余量，在最近 4 KiB 字节中匹配固定错误名。退出诊断从临时文件创建到替换均使用 0600 权限。

来源失败仅影响该来源；全局采集异常用最后有效投影恢复。采集器无变化时仅更新快照 mtime，界面区分空闲与失联。千问进程探针限频 3 秒，hook 最近到期时间能主动打断缓存；具体字段与锁见 [002](002-local-state-contract.md)。

输入镜像与采集是并行子域：候选刷新前由主线程捕获 AX 字符串，后台只解析文件与 SQLite；同应用刷新期间沿用有效候选。确认键会复核当前输入和选中项，尚在加载或刚失去选中项时保留草稿。技能或引用查询无结果时，回车保留草稿，Esc 退出选词后可发送原文。金额、环境变量及普通路径沿用正文发送规则。草稿身份与临时 AX 传输句柄分离：明确路由使用不含 PID、对象哈希或坐标的强会话键；标题只提供进程内的中等证据，无可识别会话时采用保守的弱上下文规则，见 [002](002-local-state-contract.md)。普通客户端保留 AX 写入兼容路径；Codex 通过 PID 定向粘贴一次填入正文，已选技能与文件保留字面量，避免硬件触发符与盲 Tab 回放。回读只接受有限空白、换行、列表与已登记引用的等价，保留 Emoji 合字等 Unicode 实义。

提交优先操作当前 composer 的主发送按钮；运行态 Queue 与 Steer 并存时选择 Queue。按钮禁用先等待最多 1.2 秒，只有明确未投递时才允许一次 Return 兼容提交。Success、CannotComplete 与模糊失败都按可能已投递处理，不因正文未清空而重发。只有观察到非空文字消费才标已发送并清稿。确认时按投递时冻结的会话键和工作区解析有效编辑器：强、中身份允许在原句柄明确失效后采用同窗口、会话精确匹配的聚焦非搜索编辑器，即使侧栏另有搜索框；搜索识别同时检查角色/子角色/标识符/角色描述，以及占位提示、描述和标题中的受约束搜索短语。自然语言提示先排除共享的已知正文提示和对话引导前缀，再判断英文 Search/Find/Filter 整词或空格前缀及中文搜索/查找/筛选/过滤前缀，避免误拒 “Plan, search, build anything”。新增属性硬错误一律保稿，扫描不会跳过出错的兄弟节点再采用其他空框；非编辑焦点或无焦点下则要求有界扫描中恰有一个可编辑候选，多个候选（含搜索框）均保稿；原句柄仍有效时不采用另一编辑框。发送后焦点落在同窗口 Stop、WebArea 或容器不阻断原框读回。弱身份只接受连续未断的同一原框，禁止跨句柄确认。AX 值、字符数与结构化子节点共同确认空态，残留正文、芯片、列表或读取失败均保稿。消费专用读取逐层传递焦点、窗口、编辑性、上下文、角色、子节点与文本错误；仅将明确的原句柄 InvalidUIElement 视作重建信号，CannotComplete、APIDisabled 等错误不作为空态或失效证据。可选属性只允许 NoValue、AttributeUnsupported，且必须有其余消费证据；字符串/NSURL 路由和缺失 URL 使用同一身份规则。超时后的轮询及返回同会话时先做晚到对账，再决定是否恢复旧稿；未确认时保留草稿、附件并提示检查原窗口。剪贴板按所有权恢复，真实用户介入仍会中断同步。搜索识别覆盖结构化字段与受约束提示词/标签语义，新增属性硬错误一律保稿；正式安装须满足解锁窗口回归及跨任务准入门禁。独立 WebKit 跨进程验证与真实 Codex 验收分别记录，边界见 [005](005-verification-boundaries-and-benchmarks.md)。

镜像写入以 `IMAttachmentReplayContext` 为唯一传输事务，冻结代次、原输入框、窗口、草稿键与剪贴板所有权；焦点、写入、回读、附件、提交与消费确认分别推进，失败、取消和成功统一结束并恢复观察调度。初始焦点允许最多三次有界重试，原句柄仍有效时重新激活原输入框，聚焦解析接受同窗口、上下文精确匹配的原输入框子/父节点；后续失去焦点立即保稿结束。写入回读将 AX 错误与有效空值分开，接受 Codex 空段落单换行、非 Codex 具备 DOM 证据且光标位于 `{0,0}`（或清框后非零选区排除）且无阻塞子节点和硬 AX 错误的空段落单换行，以及显式 `AXPlaceholderValue` 匹配的空态（含清框后回读），并在常规读回时将光标位于 `{0,0}` 的单换行归一化为空串；消费确认对非 Codex 单换行仍保持保守拒绝。清框验证失败记录 `clear_unverified` 并保稿。普通客户端 `AXValue` 写入失败或快速回读证实原框未变化时，标记不支持实时 AX 写值并自动回退至剪贴板粘贴；PID 粘贴未生效时，只有原框仍为空或保持清空前基线、没有用户改写且焦点和剪贴板所有权匹配，才允许一次菜单粘贴。处于关闭带入失败后未改稿再次关闭/Esc 直接保稿收起，不再重复触发关闭带入。消费读取继续实时执行既有错误传递和会话接续规则，不使用观察缓存。

观察通知和键鼠事件开启 1.5 秒活跃窗口，随后退避至 350ms；不支持或已排除应用前台且镜像隐藏时停止观察定时器。每轮复用编辑性判断，晚到提交只在目标前台对账。仅带入确认后的恢复边界见 [002](002-local-state-contract.md)，可复核性能与实机限制见 [005](005-verification-boundaries-and-benchmarks.md)。

## 构建、安装与更新

- [VERSION](../../VERSION) 是版本源；[project-files.sh](../../scripts/project-files.sh) 统一原生源码和运行资源清单。[build.sh](../../scripts/build.sh) 用 clang 双架构构建、干净暂存并签名，再替换构建产物；[package.sh](../../scripts/package.sh) 生成 DMG 与配对 SHA-256。
- 本地构建与分发产物由 `scripts/prepare-macos-artifacts.sh` 保存在 `.artifacts.noindex/` 的 `build/`、`dist/`，原路径保留相对符号链接。构建仅持久化签名 App 的 ZIP；检查、安装及 DMG 打包在临时目录解包并随事务清理，避免 `.noindex` 内完整 App 被 Launch Services 重新登记。旧构建 App 保留为压缩备份。
- 正式 App 安装在 `/Applications/工头喵.app`，LaunchAgent 指向正式可执行文件，并注册/导入 Spotlight；旧 `~/.codex/bin/工头喵.app` 保留指向它的兼容链接，避免隐藏目录中的应用无法搜索。正式运行优先使用包内资源；[install.sh](../../scripts/install.sh) 继续保留 `~/.codex/bin` 松散副本兼容旧 hook 和服务标签 `com.openai.codex-task-complete-popup.watch`。生产包不含原生测试目标。
- 自动更新要求同名 DMG / 摘要均有有效 HTTPS 地址，摘要必须通过，再校验 BundleID、版本、严格代码签名及适用的 TeamID。校验材料缺失时走发布页手动下载。
- helper 通过独立参数执行，不拼接 shell；暂存、验证、备份、替换后，只有新进程回传匹配的 token、版本、路径和 PID 才提交并清理备份；失败恢复旧包并重启。
- 本机签名 / ad-hoc 检查只证明相应完整性，不等同于 Developer ID、公证或公开发行者认证。

开发命令见根 [README](../../README.md)，状态格式见 [002](002-local-state-contract.md)。

本地编辑不对不支持实时写入的目标排写入定时器，文本/能力/引用等纯本地守卫先于任何 AX 焦点查询。历史和零正文诊断共用串行 I/O 边界：主线程冻结值，后台按文件合并代数，旧快照不得覆盖新快照。普通打字只更新内存草稿；提交、收起、切换与历史操作捕获当前快照。显式 stop 在停止监听、记录终态后同步 flush；析构仅断开委托、失效计时器、释放资源并排空已入队写入，不再进入业务保存或建立弱引用。按键诊断仅存有限枚举、计数与时间，64 条环形上限，不存正文、原始按键、路径和标题。

外部按键监听在过滤本进程及合成事件后独立处理本地状态保护。非激活浮窗即使残留键盘焦点标记，也取消正在执行的旧同步并记录原生编辑、菜单结束及回车时间；该分支不唤醒观察、不排轮询，也不查询跨进程 AX 焦点。实际失去镜像键盘焦点后保留完整观察路径。

提交按钮的节点扫描按每个候选 composer 作用域独立计数，受同一截止时间约束；只供选择模型或推理档位且无可编辑声明、有效文本选区的组合框不计作并列正文框。已聚焦的目标始终计入，真实可编辑组合框仍参与歧义检查。正文写入与提交分开等待，按钮异步启用期间只回读同一修订，避免重复填入；禁用超过 1.2 秒才保稿退出。

Codex 消费确认按内容证据判断：原框通过既有空态元组判定（含单换行和可选字符数）时，明确的发送、停止、语音、模型和档位工具栏按钮及其同名静态标签可以共存，不再因按钮角色单独拒绝销账。未知按钮、已登记引用显示名、附件名、芯片/附件标记、图像、链接、令牌、读取硬错误与不一致计数仍阻断；此规则只处理原框确切空态，不以任意控件存在或提交动作本身证明已发送。
