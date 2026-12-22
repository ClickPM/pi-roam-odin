# `pi-roam-odin`（Pi Roam Remastered）待办与 1.0 收尾路线图

> **归档状态（2026-12-21）**：本项目已归档停止开发，本清单仅作为历史工程基线保留，M1–M4 后续任务不再执行。原因与可复用技术资产总结见根目录 [`README.md`](../README.md#归档说明)。
>
> **归档前最终基线**：Phase 0–3 渲染底座、双端宿主壳、桥接插件骨架、12 帧双端 GPU 视觉精修与 Glass Craft 微动效层已完成（18/18 Odin 单测零泄漏通过，上游只读子模块 `vendor/pi` 锁定在 `b525f59` 且零修改）。详细历史拆解见 **[可用化改造分阶段路线图 (`docs/usability-roadmap.md`)](usability-roadmap.md)**。

---

## P0 — 诚实可用 MVP（M1–M3，详细拆解见 `docs/usability-roadmap.md`）

- [ ] **M1：去伪存真与全量接线**
  - [ ] 修复 `transcript.send` 默认 `mode = "chat"` 导致不触发 Agent 的 Bug，并按 Composer 发送模式 (`steer` / `follow-up` / `chat`) 准确传参。
  - [ ] 彻底清除 `board_home`、`board_settings`、`board_coding`、`board_collab`、`menu`、`titlebar` 中所有硬编码假数据（假 Anthropic/OpenAI Key、假模型、假 Token/费用、假 Diff、假文件树、假终端日志、假用户 `Click`）。
  - [ ] 在 `odin/src/engine.odin` / `shell.odin` 按路由与窗格按需订阅剩余 7 个已有 topic（`home.overview`、`settings.overview`、`session.info`、`git.status`、`git.diff`、`files.tree`、`terminals.list`），补齐 `Copy`/`Quote`/Tool 折叠/Diff 切文件/Account 切 Tab 等基础交互。
- [ ] **M2：协议与控制面补齐**
  - [ ] 扩展 `plugin` 与 Odin 协议，补齐真实 `models.list`、`session.set_model`、`session.compact`、`sessions.rename` 与 `hello` 当前用户信息。
  - [ ] 扩展 `InboxItem` 结构化载荷（真实命令/路径与真实提问选项），彻底替换 `board_inbox.odin` 中的假命令与假单选框。
- [ ] **M3：核心对话与代码体验达标（诚实可用 MVP 里程碑）**
  - [ ] 新增原生流式 Markdown 渲染器（标题、列表、引用、行内代码、链接、围栏代码块 + 一键复制）。
  - [ ] 增加只读文本拖选复制、聊天智能贴底滚动、多行自适应 Composer 编辑器（含多行中文 IME 跟随、撤销重做、`@` 文件引用）以及真实 `Split` Diff / 文件树展开。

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

由于上游 `earendil-works/pi`（`vendor/pi`）尚未发布正式 Release，当前不单设独立发版阶段；完成 M1–M4 后，每一轮发版均以**跟进上游新 Release** 为触发点，同步推进子模块基线、适配变更并产出对应双端发行包。
