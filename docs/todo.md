# `pi-roam-odin`（Pi Roam Remastered）待办与 1.0 收尾路线图

> **当前基线（2026-12-23 更新）**：
> - **项目定位明确**：聚焦重制官方 Pi Roam 原生自带 GUI，并通过标准插件 (`plugin/` -> `clickpm.odin`) 提供全部数据与控制面支持（**严守零分叉，绝不修改 `vendor/pi`**）；在重制版官方 GUI 完整可用后，再叠加额外的原生 GUI 定制与交互增强。
> - **上游依赖已跟进至官方 `v1.11.0` (`968e93846`)**：已同步上游 `apps/p4` -> `apps/roam`、`apps/p4-mac` -> `apps/roam-mac`、`apps/p4-windows` -> `apps/roam-windows` 与 `@earendil-works/pi-roam` (`1.11.0`，`peerDependencies >=1.10.0 <1.12.0` 同步兼容 macOS 正式版内置 `1.10.0` 运行时与 `1.11.0`)。
> - **当前验证基线**：Phase 0–3 渲染底座、双端宿主壳、桥接插件、12 帧双端 GPU 视觉精修与 Glass Craft 微动效层已完成（Odin 18/18 单测零泄漏、Plugin 25/25 单测 + `pi-roam plugin check` 零告警、macOS 宿主 63/63 测试全绿）。详细四阶段拆解（M1–M4）与验收标准见 **[可用化改造分阶段路线图 (`docs/usability-roadmap.md`)](usability-roadmap.md)**。

---

> **下一步**：[`iterations.md`](iterations.md) 的 **S1（止损 + 去伪）**，S2 之后并行做 **SD（设计对齐）**。迭代顺序、文件分工与完成标准以该文档为准。

## P0 — 诚实可用 MVP（M1–M3，目标见 `docs/usability-roadmap.md`，执行见 `docs/iterations.md`）

- [ ] **M1：去伪存真与全量接线**
  - [ ] 修复 `transcript.send` 默认 `mode = "chat"` 导致不触发 Agent 的 Bug，并按 Composer 发送模式 (`steer` / `follow-up` / `chat`) 准确传参。
  - [ ] 彻底清除 `board_home`、`board_settings`、`board_coding`、`board_collab`、`menu`、`titlebar` 中所有硬编码假数据（假 Anthropic/OpenAI Key、假模型、假 Token/费用、假 Diff、假文件树、假终端日志、假用户 `Click`）。
  - [ ] 在 `odin/src/engine.odin` / `shell.odin` 按路由与窗格按需订阅剩余 7 个已有 topic（`home.overview`、`settings.overview`、`session.info`、`git.status`、`git.diff`、`files.tree`、`terminals.list`），补齐 `Copy`/`Quote`/Tool 折叠/Diff 切文件/Account 切 Tab 等基础交互。
- [ ] **M2：协议与控制面补齐**
  - [ ] 扩展 `plugin` 与 Odin 协议，补齐真实 `models.list`、`session.set_model`、`session.compact`、`sessions.rename` 与 `hello` 当前用户信息。
  - [ ] 扩展 `InboxItem` 结构化载荷（真实问题、选项与对话锚点），`question` 原生作答，其他请求类型走经典模式深链。
- [ ] **M3：核心对话与代码体验达标（诚实可用 MVP 里程碑）**
  - [ ] 新增原生流式 Markdown 渲染器（标题、列表、引用、行内代码、链接、围栏代码块 + 一键复制）。
  - [ ] 增加只读文本拖选复制、聊天智能贴底滚动、多行自适应 Composer 编辑器（含多行中文 IME 跟随、撤销重做、`@` 文件引用）以及真实 `Split` Diff / 文件树展开。
- [ ] **SD：已实现的界面向最新设计稿对齐（MVP 验收前完成）**
  - [ ] Windows 外壳：标题栏高 `48`、右侧让位 `146`、快捷键写法、`Ctrl+Alt+G` 切换、Segoe UI Variable。
  - [ ] 两端共有：标题栏右侧控件、标签条与 `+` 菜单、侧栏结构与宽度；界面标注的快捷键全部可用。

---

## P1 — 深度工程能力与跨机视觉基线（M4）

- [x] **双端真实 GPU 渲染帧交叉视觉审查（Windows DX12 vs macOS Metal）**
  - [x] macOS 端（Claude Code `opus-5-5` `high`）：已完成 Stage 1 初审 + Stage 1b 实窗实测 + Stage 3 复审（12 帧 Metal 均分 `7.3 → 8.8 (+1.6)`，真实 `libpi_odin.a` 静态链接 `swift build/test` 全绿）。
  - [x] Windows 端（Antigravity `carbon` `medium`）：已完成 Stage 1 初审 + Stage 3 复审（12 帧 DX12 均分 `8.3 → 9.6 (+1.3)`，10/10 Odin 单测、9/9 `PiRemastered.Tests` 与 Debug/Release x64 0 警告全绿）。
  - [x] 主控汇总双端交叉审查报告，完成 Stage 2 集中精修与 Stage 4 终轮收尾。
- [ ] **终端窗格实时交互 PTY 字节流（`TerminalsPane`）**
  - [ ] 插件侧补充受鉴权 PTY 字节流升级端点（`/x/clickpm.odin/pty` 或二进制数据面帧），打通双向键盘输入、窗口 `resize` (`cols×rows`) 与实时流式输出。
  - [ ] Odin 侧升级 `TerminalsPane` 接入轻量 VT100/ANSI 状态机与滚屏选区复制。
- [ ] **高频配置闭环、深链经典模式流转与 `⌘K` 真检索**
  - [ ] 补齐 Plugins 启停/Apply 闭环与常用偏好持久化；Provider OAuth/Key、Vault、MCP、Markdown/Canvas/HTML Widget 通过精确路由深链一键切入经典模式并 `F5` 无缝返回。
  - [ ] `⌘K` 接入真实跨会话与工作区文件模糊检索。
- [ ] **排印与动效微调**
  - [x] 优化 `odin/src/ui/core.odin` 中英文混排断词与避头尾（Stage 2 已合入并双端核销）。
  - [ ] 补充可选程序化微触感音效（`docs/design-system.md` §4.2）及 `prefers-reduced-motion` 系统开关同步。

---

## 后续发版节奏（跟进上游 Release）

上游 `earendil-works/pi` 已发布 `v1.11.0` 与 macOS 正式版客户端，当前 `vendor/pi` 已同步至 `v1.11.0`。后续按**跟进上游每次正式 Release 滚动适配**：每轮上游更新先同步子模块与插件/宿主依赖、校验零分叉守卫，并在重制版官方 GUI 达成 M1–M4 可用基线后持续演进额外原生 GUI 定制。
