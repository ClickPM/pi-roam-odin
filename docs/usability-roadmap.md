# `pi-roam-odin` 可用化改造分阶段路线图（M1–M4）

> **定位与基线（2026-12-23 更新）**：本项目定位于**重制官方 Pi Roam 原生自带的内置 GUI**（后续在其上扩展专属原生 GUI 定制），所有数据与控制面能力严格通过官方插件 (`plugin/` -> `clickpm.odin`，依赖 `@earendil-works/pi-roam/v1/*`) 提供，**绝不 Fork 或修改上游 `vendor/pi`**。上游子模块现已同步至官方 **`v1.11.0`** Release（`968e93846`，覆盖 macOS 正式版所用的 `apps/roam` / `apps/roam-mac` / `apps/roam-windows` 布局）。
>
> **编制背景（2026-12-20）**：项目前期已完成零分叉双端宿主壳、Odin + WebGPU (`wgpu`) 硬件渲染引擎、`clickpm.odin` 基础桥接插件及 12 帧双端视觉精修；但在首次 Windows 实机安装试用后核查发现，前端业务层仍大量残留视觉走查阶段的硬编码演示数据（假 Provider/API Key/模型、假终端与 Diff、假 Inbox 载荷），且存在发消息默认不触发 Agent 的致命 Bug、7/10 后端主题未订阅、缺少 Markdown/选区/多行输入等基础可用性缺口。
>
> 本文档将“从视觉原型走向真正可用的双引擎桌面客户端”拆解为 **4 个独立可验收的阶段（M1–M4）**，作为后续排期与验收的权威依据。**本路线图不单设发版阶段**；完成 M1–M4 后，每一轮发版均以跟进上游新 Release 为触发点。
>
> **执行顺序与具体任务见 [`iterations.md`](iterations.md)（S1–S8 与 SD，2026-12-24 确认）**。两者的范围或顺序有冲突时以 `iterations.md` 为准。其中 **SD（设计对齐）** 是本路线图没有列出的工作：已实现的界面一律向最新设计稿对齐，含 Windows 外壳，属于 M3 的验收范围。

---

## 0. 总体原则与里程碑总览

### 核心工程红线

1. **零伪造（No Fake State）**：任何面板都不得在后端未连接或无数据时伪造“Anthropic / OpenAI 已连接 · API key”、假模型、假 Token 费用、假 Diff 或假终端日志。
2. **诚实回退（Honest Classic Fallback）**：本阶段尚未原生实现的重交互能力（如 OAuth/API Key 录入、Vault 备份、Canvas/HTML Widget），统一提供明确的“在经典模式 (`F5`) 中打开”入口，而不是渲染无效的装饰性控件。
3. **坚持零分叉（Zero-Fork）与插件供数**：全阶段继续遵守 `vendor/pi` 只读子模块约束，绝不 Fork 上游项目；所有面向重制版 GUI 的后端扩展与数据面订阅均通过 `plugin/`（`clickpm.odin`）走官方 `@earendil-works/pi-roam/v1/*` 导出完成。
4. **先重制官方自带 GUI、再做增量定制**：M1–M4 优先把官方自带核心 GUI 做到真实可用，后续再在稳定的原生重制版 GUI 上叠加专属视觉与交互定制。

### 四阶段总览

| 阶段 | 名称 | 核心目标 | 里程碑定位 |
| :--- | :--- | :--- | :--- |
| **M1** | **去伪存真与全量接线** | 修复发消息 Bug、清零所有硬编码假数据、打通剩余 7 个已有订阅 | 消除“假壳感”，所有展示均为真实状态 |
| **M2** | **协议与控制面补齐** | 补齐真实模型/思考深度切换、结构化 Inbox 审批载荷、用户信息 | 完成核心 Agent 控制面闭环 |
| **M3** | **核心对话与代码体验达标** | 原生 Markdown + 代码块复制、文本选区、多行 Composer、真实文件/Diff 交互 | **达到「诚实可用 MVP」门槛，可日常对话编程** |
| **M4** | **深度工程能力补强** | 实时交互 PTY 终端、真实设置写回、深链流转、真模糊检索 | 接近可长期停留在重制模式的主力形态 |

```mermaid
flowchart LR
    M1["M1: 去伪存真\n修发消息 + 清零 Mock + 10/10 订阅"]
    M2["M2: 协议补齐\n真模型切换 + 结构化 Inbox"]
    M3["M3: 对话体验达标\nMarkdown + 选区 + 多行输入\n(诚实可用 MVP)"]
    M4["M4: 工程深度\nPTY 终端 + 设置闭环 + 真检索"]
    M1 --> M2 --> M3 --> M4
```

---

## 阶段 1（M1）：去伪存真 — 修复发消息、清零 Mock、打通 10/10 已有订阅

**目标**：彻底清除视觉原型遗留的硬编码假数据，修复发消息不触发 Agent 的阻断缺陷，并将 `plugin/stream.ts` 与 `odin/src/proto/stream.odin` 中已经写好的 10 个主题全部接入真实 UI。

### 1.1 修复核心阻断 Bug

- [ ] **修复 `transcript.send` 默认 `mode = "chat"` 导致不触发 Agent**
  - 现状：`odin/src/ui/shell.odin` 的 `submit_composer` 调用 `proto.build_call_transcript_send` 未传 `mode`，`odin/src/proto/stream.odin` 默认发送 `"mode":"chat"`，后端 `plugin/stream.ts` (`callTranscriptSend`) 将 `"chat"` 映射为 `to: "people"`（仅群聊成员可见，不触发 Pi 推理）。
  - 改造：
    - 将 `build_call_transcript_send` 默认 `mode` 改为 `"follow-up"`（或空值走默认触发 Agent）；
    - `submit_composer` 按当前 `sh.send_mode` 精确映射 `"Steer" -> "steer"`、`"Follow-up" -> "follow-up"`、`"Chat" -> "chat"`；
    - 新建会话 `create_new_session` 透传当前选中的 `project_id`（不再固定传 `""`）。

### 1.2 彻底清零前端硬编码 Mock 数据

- [ ] **Home 启动页（`odin/src/ui/board_home.odin`）**
  - 删除硬编码的 `Anthropic (已连接 · 3 models)` / `OpenAI (已连接 · API key)` 等 5 行数组及假的 `"%s connected"` Toast；
  - 改由 `store.home_apps`、`store.home_things`、`store.settings_providers` 渲染真实数据；
  - 删除写死的 `"2 个会话在运行或等待"`、写死 `~/Projects/{name}` 与 `feat/glass-menu` 徽章；未配置任何 Provider 时显示明确空态与“在经典模式中配置模型商 (`F5`)”按钮。
- [ ] **Settings / Account / Plugins（`odin/src/ui/board_settings.odin`）**
  - `build_settings_providers_form` 接收 `store` 参数，真实渲染 `store.settings_providers`（空列表时给出诚实空态与 `F5` 引导），移除写死的 Anthropic/OpenAI 和 `Claude Opus 5.5 / Sonnet 5.5 / GPT-5` 复选框；
  - `build_plugins_page_board` 改读 `store.settings_plugins` 与 `store.settings_pending_apply`，移除写死的 `yours` / `builtins` 样本和固定初值 `plugins_pending_count = 1`；
  - 对暂未接入真实数据面的设置页（`MCP Servers`、`AGENTS.md & Skills`、`Coding Tools`、`Defaults`），移除假数据（如 `linear`、`figma-local`、`sentry`），改为按 `store.settings_things` 只读展示或与 `Vault & Backup` 一致提供诚实说明与 `F5` 引导；
  - 修复 `build_account_modal_overlay` 切换左侧 4 个分区（Profile / Preferences / Shortcuts / Sign-ins）始终只渲染快捷键的问题，移除硬编码用户名 `"Click"`。
- [ ] **Coding Workspace（`odin/src/ui/board_coding.odin`、`odin/src/ui/titlebar.odin`、`odin/src/ui/menu.odin`）**
  - 聊天区：移除写死的 `Subagents · 2 running`、`@src/ui/menu.odin`、强制插入在第 2 条消息前的 `Context compacted · Summary #3`、写死的用户昵称 `"Click"`、写死的 `"思考了 12 秒"` 与 `"18.4K tokens · $0.06"`、以及上下文环默认兜底 `124K/200K · CH 91% · $0.42`（无真实数据时隐藏或显示 `—`）；
  - `ChangesPane`：移除无数据时回退的 `feat/glass-menu` / `menu.odin` / `glass_blur.wgsl` 假 Diff 及写死的 `Lin · 14:30` 行内评审线程；无改动时展示真实空状态（“当前工作区无未提交变更”）；
  - `FilesPane`：移除写死的 `pi-roam-odin` 静态树和 `menu.odin` 示例代码，改由 `store.files_entries` 和 `store.open_file_content` 渲染；
  - `TerminalsPane`：移除写死的 `git status` / `odin test` / `visual_review` 假屏幕日志与假终端列表；在 M4 接入 PTY 前，仅展示真实的 `store.terminals` 列表并诚实标注“实时终端输出请按 `F5` 切回经典模式”；
  - `menu.odin` & `shell.odin`：移除 `sh.selected_model = "Claude Opus 5.5"` 默认值、下拉框和 `⌘K` 中写死的 5 个模型与假项目列表（`pi-roam-odin / glass-renderer`），改从 `store.projects` / `store.session_info.overview.model` 读取。
- [ ] **Collab & Session Info（`odin/src/ui/board_collab.odin`）**
  - `Session_Info` 6 个 Tab（Overview / Trace / Prompt / Context / Tasks / Data）彻底移除写死的 `Turn 7 / claude-opus-5-5` 甘特图、假 Prompt、假 Tasks 和假 Data，全部绑定 `store.session_info`；
  - `Markdown / Canvas / Html_Widget` 三个尚未接后端的协作窗格，统一改为“该协作视图暂由经典模式承载”的诚实回退卡片（带一键 `F5` 按钮），同时从 `+` 菜单和侧栏 Things 中移除写死的 `Glass spec.md / Menu flow / Frame budget` 假入口。

### 1.3 打通剩余 7 个实时订阅与已有交互

- [ ] **在 `odin/src/engine.odin` / `odin/src/ui/shell.odin` 建立按需订阅管理器**
  - 当前 `Hello_OK` 仅订阅了 `sessions.list`、`inbox.list`、`transcript.entries`；需补充其余 7 个已有 topic 的按路由/按窗格/按会话生命周期自动 `sub` / `unsub`：
    - `home.overview`：路由进入 `Home_Launcher` 时订阅；
    - `settings.overview`：路由进入 `Home_Launcher`、`Settings_Center`、`Plugins_Page` 或连接建立后订阅；
    - `session.info`：切换 `active_session_id` 时同步订阅，用于驱动聊天底栏真实模型/Token/费用及 `Session Info` 面板；
    - `git.status` & `git.diff`：打开 `Changes` Tab 或切换会话时订阅 `git.status`，点击变更文件行时订阅对应路径的 `git.diff`；
    - `files.tree`：打开 `Files` Tab 或切换目录时订阅对应 `path`，点击文件调用 `files.read`；
    - `terminals.list`：打开 `Terminals` Tab 时订阅。
- [ ] **修复已有范围内的空壳交互**
  - 助手消息 `Copy` 按钮写入系统剪贴板，`Quote` 按钮引用插入 Composer；
  - `Tool` 卡片与 `Thinking` 块按 `entry.id` 独立维护展开/折叠状态（不再共享单个布尔值或无法点击）；
  - 未实现功能的装饰按钮（如未接入的附件 `+`、`Split` 模式在未实现前、`Reset shortcut` 等）先隐藏或置灰提示，避免“点下去毫无反应”。

### 1.4 M1 验收标准

1. 连接一个全新的空本地 Pi 实例，重制版任意界面不出现任何写死的 Anthropic/OpenAI/Claude/GPT/示例路径或假日志。
2. 在已有会话输入消息并发送，后端真实触发 Agent 运行并在 Odin 聊天区流式增量展示回复；`Stop` 按钮可中止生成。
3. 切换不同会话、打开 `Files` / `Changes` / `Session Info` / `Settings` / `Plugins` / `Home` 均展示后端真实数据，且切出会话/断线重连后无残留订阅泄漏。
4. 新增 Odin 单元测试：空 `Stream_Store` 渲染各 Board 时，DrawList 文本中不包含 `Anthropic`、`OpenAI`、`Claude Opus 5.5`、`GPT-5`、`feat/glass-menu` 等硬编码字符串。

---

## 阶段 2（M2）：协议与控制面补齐 — 真模型切换与结构化 Inbox

**目标**：补齐 `plugin/protocol.ts` 与 `plugin/stream.ts` 缺失的关键控制能力（保持 `PROTOCOL_VERSION = 1` 向后兼容），让“切换模型/思考深度”和“审批 Agent 权限与提问”在重制版里真正闭环。

### 2.1 模型列表与会话模型/思考深度切换

- [ ] **后端插件扩展（`plugin/protocol.ts`、`plugin/stream.ts`）**
  - 新增 `models.list` 订阅（或扩展 `settings.overview`）通过 `SessionModels` 返回当前工作区真实可用的 Provider 与模型明细：`{ provider, providerName, model, name, contextWindow, reasoning }`（思考深度是固定的七级，`reasoning` 为 `false` 的模型不提供）；
  - 新增 RPC：
    - `session.set_model`：`{ session, provider, model, thinking }`，调用上游 `AgentKind` 契约修改当前会话模型与思考深度；
    - `session.compact`：`{ session }`，触发会话上下文压缩；
    - `sessions.rename`：`{ session, title }`，支持右键重命名会话。
- [ ] **Odin 协议与 UI 对接（`odin/src/proto/stream.odin`、`odin/src/ui/menu.odin`、`odin/src/ui/board_coding.odin`）**
  - 底部模型下拉框、思考深度下拉框与 `⌘K` 模型切换页完全由真实 `models.list` 驱动；
  - 选择后发送 `session.set_model` RPC，收到 `result` / `session.info` 推送后更新当前选中态，失败时弹出后端错误信息。

### 2.2 结构化 Inbox 审批载荷

- [ ] **后端插件扩展（`plugin/protocol.ts`、`plugin/stream.ts`）**
  - 扩展 `InboxItem` Schema，从上游 `RequestView` / `Question` 提取真实结构化详情：请求类型、原因、位置、对话锚点，以及 `question` 的问题与 `choices?: string[]`（2–10 个字符串，只能选其一）。
  - 上游没有命令 / 路径 / `once`·`session`·`always` 这类权限请求，也没有多选与附加说明，协议不得自行发明。字段见 [`iterations.md` §6](iterations.md#6-s3协议扩展)。
  - `question` 在原生端作答；`elevation`、`thing`、MCP `sign-in` 只展示详情，作答走经典模式深链。
- [ ] **Odin Inbox 重构（`odin/src/ui/board_inbox.odin`）**
  - 删除硬编码的 `$ odin run bench/popup_reveal ...` 和两套写死单选框；
  - 按 `InboxItem` 真实结构渲染问题与选项；没有选项的问题接入 `ime.Text_Buffer` 可编辑输入框（支持中文 IME）；
  - 5 秒撤销改为客户端延迟发送：上游请求一旦作答就不能撤回，`inbox.undo` 弃用。

### 2.3 用户身份与元数据真实化

- [ ] `hello` 握手帧新增可选字段 `userName?: string`、`userInitial?: string`（从当前登录 `principal` 获取），替换标题栏头像、Account 弹窗与用户消息气泡里写死的 `"Click"`。
- [ ] 同步更新 `docs/protocol.md` §2.3–§2.4，补全插件 `test/stream.test.ts` 与 `test/chord-adapter.test.ts` 单测。

### 2.4 M2 验收标准

1. 在重制版切换模型或思考深度后，按 `F5` 切回经典模式确认会话实际模型已同步变更，且后续对话确实由新模型执行。
2. Agent 提问时，重制版 Inbox 完整展示真实问题与选项，作答、拒绝或 5 秒内撤销均与经典模式状态一致；其他请求类型可一键跳到经典模式的对应请求。

---

## 阶段 3（M3）：核心对话与代码体验达标（诚实可用 MVP）

**目标**：补齐原生 UI 引擎在“阅读回复”和“撰写 Prompt”上的基础短板，使重制版在日常编程对话场景下不再弱于网页版。**完成本阶段即达到“第一档：诚实可用 MVP”**。

### 3.1 轻量原生 Markdown 渲染（`odin/src/ui/markdown.odin`）

- [ ] 实现流式友好的块级 + 行内 Markdown 解析与渲染器，接入 `build_transcript_entry_box`：
  - 块级：标题 (`H1–H4`)、正文段落、无序/有序列表、引用块 (`>`)、水平线、围栏代码块 (` ```lang `)；
  - 行内：加粗、斜体、行内代码（等宽底色胶囊）、超链接（点击经 `host.open_external` 打开）；
  - 围栏代码块卡片：展示语言标签、等宽字体、基础词法着色与**一键复制代码**按钮；流式生成未闭合 ``` 时安全降级为代码样式不闪烁。

### 3.2 只读文本选区复制与智能滚动

- [ ] **跨行文本选区与 `Ctrl/Cmd+C`**：在 `UI_Context` / `widgets.odin` 为只读正文、代码块、Code Viewer 与 Diff 行增加鼠标拖选、双击选词与系统剪贴板复制。
- [ ] **聊天流智能贴底滚动**：新消息或流式 delta 到达时，若视口处于底部阈值内则自动跟随滚到底部；若用户向上滚轮回看历史则暂停自动滚动，并显示“回到底部”快捷胶囊。

### 3.3 多行自适应 Composer 编辑器

- [ ] 升级 `odin/src/ime/composition.odin` 与 `ui_text_input_custom_draw`：
  - 支持硬换行 (`\n`) 与按容器宽度自动软换行；
  - Composer 输入区高度随行数在 `32dp ~ 180dp` 间动态增长，超长时内部可滚动；
  - 支持鼠标点击/拖拽定位光标与选区、上下方向键跨行移动、`Ctrl/Cmd+Z` / `Ctrl/Cmd+Shift+Z` 撤销重做；
  - 多行模式下实时回传正确的 IME 光标坐标，保证中英文输入法候选框紧跟当前行光标。
- [ ] 接入 `@` 快速引用弹窗（检索 `store.files_entries` 插入相对路径引用）。

### 3.4 真实 Files / Changes 体验完善

- [ ] `FilesPane` 支持目录树懒加载展开/折叠、真实面包屑路径回退、以及大文件/二进制文件友好提示（对应 `files.read` 返回的 `binary` 与 `size` 字段）。
- [ ] `ChangesPane` 补齐真实 `Split` 并排 Diff 布局、多 Hunk 完整渲染及 Commit 切换筛选。

### 3.5 M3 验收标准（MVP 里程碑）

1. 在重制版中连续完成 30 分钟以上真实开发会话：多行中英文输入（含粘贴长片段与换行）、阅读含代码块/列表/链接的流式回复、拖选或一键复制代码、查看真实项目目录与多文件 Diff、处理 Inbox 审批——全程无需因基础对话体验不足而切回经典模式。
2. 流式高速输出期间帧耗时保持稳定（120Hz 预算内），静态空载回归 0% GPU 占用。

---

## 阶段 4（M4）：深度工程能力补强（实时终端 PTY + 配置闭环 + 真检索）

**目标**：攻克高频工程场景下仍需切回经典模式的核心缺口，提升长驻重制模式的覆盖率。

### 4.1 终端窗格实时交互 PTY 字节流

- [ ] **后端插件（`plugin/`）**
  - 新增受鉴权的 PTY 通道（独立 WebSocket `/x/clickpm.odin/pty` 或数据流二进制帧，绑定 `ctx.principal`），经 `@earendil-works/pi-roam/v1/server/environments` 的 `reachMachine(...).terminals.attach` 桥接实时输出流、键盘字节写入与 `resize(cols, rows)`。
- [ ] **Odin 终端状态机（`odin/src/ui/terminal_emu.odin` & `board_coding.odin`）**
  - 实现轻量 VT100/xterm-256color 网格缓冲与 ANSI 解析（前/背景色、粗体/反显、光标定位、清屏、滚屏回看缓冲）；
  - 接入键盘输入转发（含 `Ctrl+C` / `Ctrl+D` / `Tab` / 方向键 / 粘贴）与窗口缩放时自动上报 `cols×rows`；
  - 支持终端新建、切换、关闭 (`terminals.close`) 与选区复制。

### 4.2 高频配置原生闭环与深链经典模式流转

- [ ] **高频可读可写配置原生化**：
  - `Plugins` 页完整闭环：启停插件 → Pending 计数 → `Apply changes` → 错误诊断展示；
  - `Settings` 接入真实只读/可写偏好项（主题持久化、背板材质记忆、Composer 发送快捷键模式）。
- [ ] **低频重表单深链流转（替代重复造轮子）**：
  - 为 `Model Providers`（OAuth 登录 / API Key 录入）、`Vault & Backup`、`MCP Servers`、`Markdown / Canvas / HTML Widget` 实现**路由深链切入经典模式**：点击后自动向经典 WebView 发送精确 `navigate(targetRoute)` 并切到 Classic，用户配置完成按 `F5` 即刻带新状态无缝返回重制模式。

### 4.3 真实全局检索（`⌘K`）

- [ ] `⌘K` 命令面板接入真实跨会话搜索、真实工作区文件跳转与真实设置分区跳转，清理所有静态示例条目。

### 4.4 M4 验收标准

1. 可在重制版 `Terminals` 窗格内直接运行 `git`、`npm test`、`odin test` 等交互命令并看到实时彩色输出与正常响应 `Ctrl+C`。
2. 点击添加 Provider 或打开 Vault 时，可一键直达经典模式对应配置页，配完按 `F5` 返回重制版后 `settings.overview` 自动刷新显示新状态。

---

## 后续发版机制（跟进上游 Release）

上游仓库 `earendil-works/pi`（`vendor/pi`）现已发布 `v1.11.0` 及 macOS 正式版，当前子模块与依赖已同步至 `v1.11.0`。后续按**上游每次正式 Release 滚动跟进**：

- 每当上游发布新 Release 时，推进 `vendor/pi` 子模块基线，校验零分叉守卫与 `@earendil-works/pi-roam/v1/*` 契约兼容性；
- 在完成 M1–M4 重制版官方 GUI 可用基线后，同步产出对应的 Windows / macOS 构建包，并按需在重制版 GUI 之上迭代额外的原生 GUI 定制。
