<div align="center">

# 工头喵 · Codex Buddy

**你的 macOS 多 AI 任务总管与桌面小助手**

把分散在各个 AI 编程与办公工具里的「进行中 / 待确认 / 已完成」任务，汇集到一块随时可看的桌面浮窗里。  
不切窗口不漏消息，任务完成还有打工猫猫给你放烟花。

[下载最新版 DMG](https://github.com/campoyaeh/codex-buddy/releases/latest) · [支持客户端](#支持-16-款-ai-助手) · [工头喵小队](#工头喵小队)

<br />

<img src="docs/previews/mascot-settings.png" alt="工头喵主面板与庆祝效果预览" width="780" />

</div>

---

## 核心功能

### 1. 一块浮窗，盯紧所有 AI 进度
- **按状态找任务**　黄色叹号表示待输入或审批，蓝色对勾表示已完成未读，绿色播放符号表示进行中。悬停可看状态和完整标题。折叠的子任务数量旁有叹号时，点开就能看到哪一项在等你。
- **工头喵提醒**　有任务等你输入时，伙伴会在浮窗顶边做动作。点标题栏叹号旁的数量打开第一项，点头像换动作和台词。可以在「伙伴与外观」里预览提示动画。
- **收起后看进度**　展开宽 264 点，可滚动浏览。收起后以 168 × 32 点的图标和数字统计主任务和子任务，空闲时缩到 148 × 32 点。主面板可开启「自动收起」（默认关闭），鼠标移入时展开，离开后收起。浮窗支持跨桌面置顶与拖动。
- **点哪回哪**：点击任务直接跳回对应应用或会话（Codex、千问、Antigravity 等支持直达会话；CLI 会话支持一键复制恢复命令）。待确认或已完成任务跳转后自动标为已读并淡出，也可右键手动标为已读。
- **历史对话随时找**：支持在浮窗内切换「当前 / 历史」，按最近更新时间倒序展示，随时回溯过往会话。

<p>
  <img src="docs/previews/mascot-panel.png" alt="工头喵紧凑浮窗中的待输入、已完成和进行中任务" width="264" />
</p>

---

### 2. 深色夜色 & 浅色主题，全天舒适护眼
- 默认采用**深色（夜色模式）**，高对比低刺眼，夜间编码与深色桌面浑然一体。
- 支持在**主面板**或**右键浮窗背景**中随时切换「深色 / 浅色 / 跟随系统」，浮窗与设置面板即时同步。
- 任务完成弹窗采用深靛蓝半透明磨砂底面，支持点击穿透，不抢键盘焦点、不打断当前打字。

---

### 3. 全局输入镜像与历史
- 在主面板或用 `⌥⌘M` 开启输入镜像，支持文字编辑、技能/引用候选与附件，默认关闭。
- 在「主面板 → 效率与浮窗 → 浮窗视觉样式」默认使用针式打印机，也可选择毛玻璃极简、牛皮纸档案、工程蓝图或黑胶唱片。打字时，针式打印机的打印头逐格打点，牛皮纸档案的钢笔尖随字落墨、抬起淡出。开启系统「减少动态效果」后静默。切换外观会保留正文。[查看五款主题对照](docs/previews/镜像主题对照.png)
- 有候选时按回车插入所选技能。插入后可直接续写，再按回车发送。如果只想发送技能本身，按一次回车确认，再按一次发送。
- 未发送草稿与输入历史分别保护；历史保留 7 天、最多 200 条，并提供复制、继续编辑和清理入口。
- 镜像编辑与 Antigravity 精确跳转依赖辅助功能权限，任务汇总本身不依赖该权限。来源开关只控制显示，不改变采集语义。
- 「导出诊断信息」仅导出来源状态、错误短码与进程重试信息，不包含输入正文。

### 4. 打工人专属「任务完成庆祝」
任务完成时，伙伴会送出一张带插画和齿孔票根的完成卡。庆祝卡会避开镜像正文、候选和历史列表，空间不足时跳过该屏。可以在「主面板 → 完成庆祝」预览效果、关闭庆祝或选择播放屏幕。[观看完成动效预览](docs/previews/完成动效预览.mp4)
- **150 条打工人文案**：「生命不息，牛马不停」等随机轮换，连续两次不重复。
- **10 种原生动效**：支持随机或固定选用，可调暖光 / 冷光、1–4 秒时长与光效强度。开启系统「减少动态效果」时直接展示完成卡。
  - **完成印章**：像素通关、金币到账、火箭交付、宝箱开箱、升级时刻
  - **指针互动**：猫爪盖章、星座连线、气泡派对、纸飞机巡游、小鱼追光（随鼠标移动产生互动）

### 5. StackChan 语音和转头提醒

用 USB 数据线连接已绑定的 StackChan K151-R，保持配套 **stack 0.4.4** 运行，机器人使用配套的双语音固件 `1.6.0-moon.4-alert.5`。主菜单、屏保或 AI 空闲时，新任务完成会播放原声并庆祝，提问或审批会播报“有任务需要您输入啦”。两种提醒都可触发转头或点头并回位，遥控或触摸优先。

在工头喵打开「勿扰」可静音，或在 stack 里暂停 USB。启动、恢复连接和取消勿扰时不会补播旧任务。只在本机交换[匿名提醒事件](docs/adr/002-local-state-contract.md#stackchan-提醒)，不需要网络或额外的客户端 hook。

---

## 工头喵小队

在主面板可选择 6 只工作猫、7 位预设伙伴或自定义头像。13 位内置伙伴共有 27 部等待确认小故事，工头喵有 3 部，其余伙伴各有 2 部。每部 5 秒，播完一圈换故事。「按铃」里，猫先轻按，再抬爪拍下，铃帽随之回弹。其他故事沿原画的手脚和道具轨迹生成中间动作，花球离手、下落和接回各有对应的位置。到「伙伴与外观 → 预览提示动画」可逐个观看。自定义头像使用工头喵故事。[观看伙伴故事预览](docs/previews/伙伴动作合集.mp4)

| 角色 | 形象与性格 |
| --- | --- |
| **工头喵** | 橘猫 · 戴安全帽与进度清单，稳重盯场（默认） |
| **督督喵** | 灰蓝猫 · 圆眼镜与检查册，严谨核对每一项 |
| **摸鱼喵** | 奶油猫 · 薄荷兜帽与小鱼，轻松陪跑不焦虑 |
| **闪电喵** | 深色猫 · 紫色耳机与闪电，极速响应每一轮 |
| **发财喵** | 三花猫 · 红领巾与金元宝，交付必有好彩头 |
| **星舰喵** | 淡紫猫 · 透明头盔与宇航服，探索长程任务 |

<div align="center">
  <img src="docs/previews/mascots.png" alt="工头喵小队六位角色" width="760" />
</div>

---

## 支持 16 款 AI 助手

无需单独安装 Codex，各个来源相互独立，任意一款都能直接使用：

- **桌面 / IDE 助手**：Codex、Cursor、Antigravity、Windsurf / Devin、TRAE、CodeBuddy、Qoder / Qoder CN、千问「工作」
- **终端 / CLI 助手**：Claude Code（含桌面 Code 本地会话）、GitHub Copilot、Gemini CLI / Code Assist、OpenCode、Qwen Code、DeepSeek Harness、MiniMax Agent / Code、Kimi Code

> 首次打开会自动检测并接入本机已安装的客户端；后续新装了其他 AI 工具，只需在「兼容与接入」点一次 **「接入已安装客户端」**。如需卸载清理，点击 **「移除接入配置」** 可移除本工具接入并保留用户已有命令、权限和其他设置；修改前会在原配置旁创建备份，不保证配置文件逐字恢复。
> 详细版本适配情况可查看 [客户端兼容与接入](docs/adr/004-client-compatibility-and-integration.md)。

<p>
  <img src="docs/previews/integrations.png" alt="兼容与接入管理" width="680" />
</p>

---

## 核心架构与技术方案

[方案总索引与维护规则](docs/adr/README.md) · [Agent 项目约定](AGENTS.md)

- [核心技术架构与选型](docs/adr/001-core-architecture-and-tech-choices.md)
- [本地状态契约](docs/adr/002-local-state-contract.md)
- [产品框架与角色体系](docs/adr/003-product-framework-and-mascot-system.md)
- [客户端兼容与接入](docs/adr/004-client-compatibility-and-integration.md)
- [验证边界与性能基线](docs/adr/005-verification-boundaries-and-benchmarks.md)

重要方案统一在 `docs/adr/` 维护，随功能或技术决定同步更新；验证范围以对应记录为准。

---

## 下载与安装

1. 从 [GitHub Releases](https://github.com/campoyaeh/codex-buddy/releases/latest) 下载最新的 `.dmg` 安装包（通用二进制，支持 Apple Silicon 与 Intel，需 macOS 12+）。
2. 打开 DMG，将 **「工头喵.app」** 拖入右侧 **「Applications（应用程序）」** 文件夹，双击运行即可。
3. 首次启动会自动打开主面板并完成客户端扫描，可在主面板按需勾选 **「登录时自动启动」**。

> **关于首次打开提示**：当前社区版未使用 Apple Developer ID 签名与公证，首次打开时若系统提示“无法验证开发者”，前往 **「系统设置 → 隐私与安全性」** 点击 **「仍要打开」**（或在图标上右键选择「打开」）即可。  
> **关于 Python 3**：若全新系统尚未安装系统 Python 3，应用会提示你在终端执行一次 `xcode-select --install`。  
> **Antigravity 一键跳转**　如需直达会话，在主面板点「辅助功能授权」。若只打开应用，工头喵保留任务提醒和剪贴板内容。需要手动查找时，右键任务选「复制会话 ID」，在 Antigravity 中按 `⌘K` 粘贴搜索。

<details>
<summary>开发者本地构建、命令行安装与测试（点击展开）</summary>

```sh
# 本地编译打包 .app
./scripts/build.sh

# 命令行安装到 /Applications/，保留旧路径兼容并注册 LaunchAgent
./scripts/install.sh

# 生成通用 DMG 安装包
./scripts/package.sh # 默认读取 VERSION，也可以显式传版本号

# 运行纯临时数据单测和无窗口原生核心回归
./scripts/test-native.sh
/usr/bin/python3 -B Tests/bench_monitor.py

# 在新建的隔离目录中操作紧凑浮窗。可设置 PANEL_PROOF 指向已有的截图输出目录
TASK_PANEL_DATA_DIR="$(mktemp -d)/panel" ./build/native-tests --panel-ui-test

# 完整原生 UI 回归保留在独立目标（下列命令会显示测试窗口）
/usr/bin/python3 -m unittest discover -s Tests -v
TASK_PANEL_DATA_DIR=/tmp/codex-task-panel-ui-test ./build/native-tests --preview --ui-test
TASK_PANEL_DATA_DIR="$(mktemp -d)" ./build/native-tests --preview --input-mirror-ui-test
TASK_PANEL_DATA_DIR=/tmp/ai-task-panel-ui-test ./build/native-tests --preview --integration-ui-test
TASK_PANEL_DATA_DIR=/tmp/foreman-mascot-ui-test ./build/native-tests --preview --mascot-ui-test

# 独立 WebKit 跨进程镜像探针（只构建，不自动运行）
zsh scripts/build-mirror-probe.sh
```

独立探针输出在 `.artifacts.noindex/mirror-probe/`，不进入正式包。运行 `MirrorTransportProbe` 的按钮只向固定 `MirrorQAHost` 测试接收方投递；需要临时辅助功能权限，测试后撤销。用户切换到其他应用时会安全停止。该宿主验证真实跨进程传输，无法证明真实 Codex 的技能解析或服务端受理。

</details>

本地构建与分发将 `build/`、`dist/` 的实际内容保存在 `.artifacts.noindex/` 的对应目录，原路径保留相对符号链接。签名后的 App 压缩为 `build/工头喵.app.zip`；检查、安装和 DMG 打包只在临时目录解包，结束后清理，避免完整构建 App 被 Spotlight 重新登记。旧构建副本保留为压缩备份，正式应用位于 `/Applications/工头喵.app`，旧 `~/.codex/bin/工头喵.app` 保留兼容链接，hook 绝对路径不变。

本地版本统一由 `VERSION` 管理；正式 app 资源以包内为主，`~/.codex/bin` 松散副本保留用于旧 hook 绝对路径兼容。自动更新严格校验同名摘要、应用身份/版本与代码签名，并在新进程确认启动前保留旧包；缺少校验材料时使用发布页手动下载路径。本机签名与 ad-hoc 的完整性检查不等同于公开发行者认证。
