# 项目约定

工头喵是 macOS 常驻工具：AppKit / Objective-C 界面、Python 采集器、本地原子 JSON 桥接。

## 文档入口

先读 [核心技术架构](docs/adr/001-core-architecture-and-tech-choices.md)；按改动阅读 [方案索引](docs/adr/README.md) 中的专题：

- [状态契约](docs/adr/002-local-state-contract.md)：字段、已读、写入与兼容。
- [产品框架](docs/adr/003-product-framework-and-mascot-system.md)：功能边界、交互与角色。
- [客户端接入](docs/adr/004-client-compatibility-and-integration.md)：来源协议、跳转与兼容状态。
- [验证与性能](docs/adr/005-verification-boundaries-and-benchmarks.md)：已验范围、基准与限制。

## 工程边界

- 保留旧 LaunchAgent 标签、`~/.codex/bin` hook 绝对路径、既有 JSON 顶层格式及原生 / hook 双通道；变更时提供兼容迁移。
- 安装或移除接入只处理本工具配置，保留用户命令、模型、鉴权与权限设置。
- 版本统一读取 `VERSION`，构建资源使用 `scripts/project-files.sh`；生产包不包含测试代码或测试符号。
- 测试使用隔离数据目录；协议测试、离屏渲染、工程审批、安装与真实交互验收分别表述。

## 验证入口

- Python：`/usr/bin/python3 -B -m unittest discover -s Tests -v`。
- 无窗口原生：`./scripts/test-native.sh`。
- 构建 / 分发改动：`./scripts/build.sh` 后运行 `/usr/bin/python3 -B scripts/check-package.py`。
- UI 测试会显示窗口，入口见 [README](README.md) 的开发说明；按改动选择必要检查。

## 同步维护

代码或产品规则改变时，在同一次交付更新对应 ADR，具体映射见 [维护规则](docs/adr/README.md#维护规则)。新增重要方案放 `docs/adr/`，同步两个 README 的索引。

正式文档只留当前决定、理由、契约与限制；替换失效结论，不追加修复流水、审查轮次或临时日志。过程证据放本地排除的 `.workflow/`；每个主题只维护一份正文。
