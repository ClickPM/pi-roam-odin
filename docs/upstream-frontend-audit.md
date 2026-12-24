# 上游 Pi Roam (`apps/roam`) 前端架构、页面、模块、交互与功能全量分析

> **上游基线**：`earendil-works/pi` 只读子模块 [`vendor/pi`](../vendor/pi) 的正式 Release **`v1.11.0`**（`968e93846`，目录 `apps/roam`，包名 `@earendil-works/pi-roam` `1.11.0`）。上一版基线为 `b525f59`（`apps/p4`，`1.10.0` 开发态）
> **本次增量**：`b525f59..v1.11.0` 的前端非测试提交。缺口报告统计为 217 项，随素材包提供的清单收录 214 项，全部按模块列在[附录 A](#附录-ab525f59--v1110-前端提交全清单)
> **扫描覆盖范围**：基础壳层 `src/web/` 与 `plugins/` 下 **`44`** 个内置插件，其中 **`40`** 个含 `.tsx` 界面（非测试 `.tsx` 共 `495` 份，`.css` 共 `139` 份）
> **配套资源**：实景截图集见 [`design/screenshots/`](./design/screenshots/)；全量前端 UI 源码见 [`vendor/pi/apps/roam/`](../vendor/pi/apps/roam/)

---

## 1. 上游演进清单

### 1.1 `b525f59 -> v1.11.0`（当前基线）

| 编号 | 模块 | 代表提交 | 界面与交互变化 |
| :---: | :--- | :--- | :--- |
| **G1** | Coding Rail | `932332d54`, `ca0d6ac10`, `3d9c6974b`, `1d5aaace3`, `d5232845c`, `e08ba4a77`, `1f70f8001` | 顶部是带标签的 `New` 与 `Search` 两行，中性悬停。`Inbox` 移到底栏。底栏横排：彩色 Pi 标志、折叠、留白、`Inbox`、`Things`、`Settings`。`Things` 三态循环 `none -> content -> all`，图标为 1 / 2 / 3 层，按钮文案说明按下后的结果。行尾时间前增加 `RailAccess`：`Bolt`（会话的 Agent 持有提权）、`Lock`（Private）、`Group`（位置本身共享给他人）。行 `⋯` 菜单移除 `Copy link`。 |
| **G1** | 收起态 Rail 与标题栏 | `5c93a56fe`, `932332d54`, `43ea3c5f4`, `d39306527` | 顶排与标签条连成一行。顶部竖排 `New`、`Search`，底部竖排 `Inbox`、`Settings`、`展开`、Pi 标志。桌面标题栏去掉副标题。宿主自带 Home 按钮时网页不再画 Pi 标志。 |
| **G2** | 标签栏与 `+` | `6dee982c7`, `44a9fd580`, `d55c72261`, `6aa86a2c6`, `0d3807b86` | 标签上限 `12rem`，`+` 紧贴末标签。会话有未打开的 Thing 时 `+` 角上显示圆点。菜单为一层三段：未打开的内建视图、未打开的 Things、`New…`。在哪个分组点 `+`，就在哪个分组打开。 |
| **G3** | Dock | `391e3020d`, `f813d37e9`, `124d103d3`, `b4c3ce304` | 对话流与 Composer 之间没有独立横条。`Subagents`、提权计数、`Share` 浮在 Composer 上方 `8px`，消息在其下渐隐，只在 Composer 顶边处变为实底。 |
| **G3** | 排队消息与 `AnswerFoot` | `e52adf2ac`, `eadaac52e`, `6102304c5`, `3fad9c131`, `ad7b93d3c` | 排队标记（`Queued (steer)` / `Queued (follow-up)`）显示在气泡内原时间的位置。`Edit`、`Cancel` 紧贴气泡下方右对齐，小号淡色。回答底栏紧贴正文，`Copy`、`Quote` 之后直接是时间。 |
| **G3** | 对话流细节 | `1cbbfb8c6`, `029347b87`, `508d75e29`, `329e6cd28`, `75e728d17` | 流式思考最多占 5 行。代码使用次级字号与 2 列制表符。对话流改为浏览器排版的普通列表。没有其他人能发送消息时不提供 `Chat`。窄 Composer 只保留 Context 用量。 |
| **G4** | 请求卡片与 Inbox | `712033bae`, `fd83addcb`, `771b30b26`, `51c98db77`, `efba227a9` | 对话内 `RequestCard` 与 Inbox 的 `RequestSheet` 共用文案、表单与状态芯片。等待中直接给出表单，结束后显示芯片：角色或提权获批为 `Approved`，其余为 `Answered` / `Resolved`、`Declined`、`Expired`、`Closed`。来源行带 `Open in session` 锚点。Inbox 副标题为 `Requests from your agents`。 |
| **G4** | 临时提权 | `b307f01a0`, `391dad301`, `ebce8ff0a` | Agent 用 `ask_elevation` 申请在某个位置临时持有 Admin。期限可选 15 分钟、1 小时、4 小时、1 天、1 周或手动收回。提权同时出现在 Rail 的 `Bolt`、Dock 的计数按钮与 `Share`，三处都能追到 `Take back`。 |
| **G5** | Your Settings | `f1551a936`, `5a7683fec`, `76fa27cec`, `fe8d86de4` | `Sign-ins and security` 下新增 `Sign in another device`：打开即生成一次性链接（10 分钟内有效，用一次即失效，新链接替换旧链接），含 `Copy` 与二维码。没有主机名时先列出其他方式。各分区统一为 `RowList` 标准行。 |
| **G6** | Changes | `bd6ea5c9b`, `4c0ad42a9` | 默认显示 `Uncommitted`。同时存在提交时出现 `Uncommitted / Branch` 切换。`Branch` 左侧为 `All changes`、最新 5 条提交、`Show all`，支持 `Shift` 选一段，下方是文件树。 |
| **G7** | Share 与 agent-to-agent | `a4e87da5d`, `51afdb16c`, `3b9882d02`, `fde7d151d`, `46185cb20` | 新插件 `agent-to-agent`：主 Agent 可向同一 Agent 网络的其他会话发消息、读回答、停止其工作。`Share` 以一行说明提示这项能力。提权行标注 `elevated` 并可收回。用尽的邀请链接仍列出带来的人，可连同权限一起 `Revoke`。 |
| **G8** | Settings | `992d4b2ea`, `064611b9b`, `3cad773e4`, `fc40ba6df`, `e37f91ec0`, `0209b6da3` | `Session Settings` 与项目设置同一套版面。`PickRow` 用于 Coding tools 的输出限制（Lines 默认 2,000，Size 默认 50 KB）与 Context tools 的默认搜索条数（5 / 10 / 20，默认 10）。MCP 服务器恢复连接状态点。 |
| **G8** | Plugins | `29f290021`, `5c81030f8`, `feec5ae7d` | 移除 `‹ Home`。`Add and update` 汇总添加、检查更新与自动检查，其下是 `Yours` 与 `Earendil`。 |
| **G8** | Files 与位置选择 | `b13ee7c9c`, `8bc93c17c`, `27253ab4d` | 路径行首固定完整路径菜单，可从 Home 一直向上到 `/`。位置选择器对不存在的路径提供 `Create …`。Editor 以下的角色只能查看机器。 |
| **G9** | Home 与引导 | `3899b047b`, `d8a117104`, `69198315a`, `fff9c0621`, `13c1b93b3` | `Show me around` 对所有者常驻，不再有 48 小时限制。引导卡片垂直居中，`Back / Next` 在卡片下方固定高度。Radius 的连接与模型都叫 `Radius`，类型为 `Connection` 与 `Models`。等待浏览器登录时显示可点击的地址。 |
| **G9** | 翻译与模型 | `0db47acda`, `fe9055713`, `fb97853d5` | `translations-de` 改为 `translations`，含德、西、法、日、韩、简体中文、繁体中文。中文界面里 `Agent` 与 `Context` 保留英文。新 Pi 默认开启 `Model tools`，会话直接可用 `classify`、`generate_images`、`models`。目录新增 `Claude Opus 5.6`、`Claude Sonnet 5.6` 与 `Gemini Helium`。 |
| **G10** | 命名迁移 | `a5c722693`, `9d927bfbd`, `3f5ab4750` | `apps/p4` 改为 `apps/roam`，包名 `@earendil-works/pi-roam`。基础路由使用 `/_pi-roam/`，旧的 `/_p4/` 仍可访问。 |

内置插件相对 `b525f59` 的变化只有两处：新增 `agent-to-agent`，`translations-de` 改为 `translations`。设计令牌包没有破坏性改动，`Glass-Odin v1.0` 可直接沿用。

### 1.2 `14b2f72 -> b525f59`（上一版基线，82 个提交，留作历史）

| 类别 | 代表提交 | 前端界面与交互变化要点 |
| :--- | :--- | :--- |
| **统一搜索与 ⌘K 命令菜单** | `b525f59`, `8a646dc`, `9686231..2ae54f9` | **重大合并 (ERNDL-1634)**：侧边栏顶部 Search 按钮与全局 `⌘K / Ctrl+K` 彻底统一为同一命令面板（`SearchDialog`），内置 `Search messages` 全会话消息检索二级页，并补齐 `New project…`、`New Thing…`、`Delete session…`、`Change model…`、`Set default thinking level…`、`Show/Hide things`、`Open inbox` 等命令及关键词优先级排序。 |
| **Inbox 收件箱双栏审批** | `b26feb7`, `043f799`, `3a20d47` | 桌面端点击待处理请求在列表右侧以 `SplitScreen` 分栏展开详情（手机端采用自适应高度底部抽屉）；列表行直接显示所属会话、工作区路径与请求类型图标；支持悬停 `⋯` 快捷拒绝与 **5 秒 Undo 撤销窗口**；具备 `Waiting for me`（含未读计数）与 `History` 双标签页及顶部 `Previous/Next` 上下连续审批箭头。 |
| **新会话即刻入场与项目页对齐** | `7066c15`, `d2a220e`, `a7554a1` | 新建会话发送首条消息时**立刻切入会话界面**并在后台完成消息交接 (`handed-sends.tsx`) 与暂存附件上传；项目首页 (`ProjectScreen`) 输入框与新建会话页 (`Start`)、会话聊天气泡区对齐同一列宽与上下间距。 |
| **会话标签区与 Session Settings 升级** | `65b34d5`, `c589b92`, `00b334a`, `fc47227`, `15d7884` | 桌面与移动端统一通过单一标签菜单切换/关闭标签；侧栏会话 `⋯` 新增直达 `Session Settings` 标签页；`+` 添加视图菜单同步列出当前会话内的 `Things here`（已打开项带勾选标记）；移除 Chat 标签冗余聊天气泡图标；点击上下文压缩标记文字直接打开对应 `Summary` / `Handoff Note` 标签页。 |
| **全量设置表单复选框标准化** | `18f47f7..55cef87` | 连续 17 个提交将项目隐私、会话默认共享、`AGENTS.md`、`mcp.json`、Prompt Templates、Skills、Terminals/Plugins/Review/Docs/Port-Forward/Subagents/Models/Code-Mode/Context/Coding Tools 及新建模型能力开关全面统一为简洁复选框 (`Checkbox`) 布局。 |
| **视觉细节与引导漫游打磨** | `554a95c`, `a24e9b1`, `342e23a`, `9b227b2` | Context 用量环 (`context meter`) 统一使用品牌强调蓝（与发送按钮一致）；仅在 `Settings` 与 `Inbox` 滚动页顶栏绘制滚动分割线；`Show me around` 引导支持方向键 (`←`/`→`) 切步（当时限首次使用 `48h` 内显示，`v1.11.0` 已取消）。 |

---

## 2. 上游前端分层架构与视觉技术栈

- **框架与组件库**：`React 19.3` + `@base-ui/react` + 自研 `@earendil-works/elanor-react` / `@earendil-works/elanor-markdown` / `@earendil-works/design-tokens`，采用 CSS Modules + `@layer reset, elanor, katex` 分层样式表。
- **动态代码/公式/图表引擎**：`Shiki`（64 行分块视口按需高亮，挂载时静默预热 JS/TS/JSON 语法）、`KaTeX`、`Pele`（图表）与 `CodeMirror 6`（协作文本编辑，位于 Shadow DOM 内避开严格内容安全策略 (Content Security Policy, CSP)）。
- **页面三层扩展机制**：
  1. **组件令牌替换 (`Components` + `replaces: true`)**：如 `TitleBarView`、`RailView`、`PaneLayout`、`PaneTab`、`ComposerFooterView`、`AnswerFoot`；
  2. **具名插槽注册 (`Registry`)**：如 `CodingRailSections`、`SessionParts` (`sidePart`)、`ComposerParts`、`HomeParts`、`PiSettings`、`PreferenceSections`；
  3. **原地声明组件**：`TitleBarItem`、`TitleBarTitle`、`useChrome`、`useTitleRow`。
- **响应式断点 (`48rem` / `768px`)**：桌面端显示持久化左侧可拖拽 `Rail`（支持折叠为极简图标条）与多窗格拖拽分屏 `PaneLayout`；移动端切换为滑出式左侧抽屉、顶部会话标签条 `SessionStrip` 与底部上拉 `Sheet/Drawer`。

---

## 3. 全量页面清单（4 大应用 + 1 全局模态路由 + 3 类壳层异常页）

### 3.1 四大顶层应用 (`appView`)

| 应用 ID | 所属插件 | 路由与入口 | 页面结构与核心功能 |
| :--- | :---: | :--- | :--- |
| **`pi.coding.app`**（主工作台） | `coding` | `/w/<pi>/... ?app=pi.coding.app`（支持 `~start`、`~inbox`、`~settings`、`~side/<part>`、`~thing/<id>`、`~message`） | 全功能 AI 研发协作主空间：包含左侧持久化 `Rail`（`New`、`Search`、置顶、项目与会话树、归档，底栏含 Home、折叠、Inbox、Things、Settings）+ 右侧动态主区（Start 新建会话、Project 项目页、Session 多窗格分屏区、Inbox 双栏审批、Global 分栏 Settings）。支持 `extendIntoTitleBar` 将顶排窗格标签融合进窗口标题行。 |
| **`pi.home.app`**（首页启动器） | `home` | `/` 或 `/?app=pi.home.app` | 分首次运行 (`first`) 与回访 (`returning`) 双态：首次启动播放品牌入场动画 (`RoamIntro`) 并展示模型提供商快速连接向导；日常模式展示居中 Welcome Hero、核心应用入口卡片 (`Coding` / `Craft an app` / `AppTiles`) 与 Global 全局配置实体状态方格 (`ThingSquare` / `ProviderSquare`)。 |
| **`pi.onboarding.app`**（引导漫游） | `onboarding` | `/?app=pi.onboarding.app` | 面向新用户的交互式向导 (`Build your Pi` / `Show me around`)：顶部精简进度导航，上方为动态形变 (`morph.ts`) 的 `GlobalBox` 与 `SessionMap` 概念架构可视化地图，下方为垂直居中的步骤卡片，`Back / Next` 位于卡片下方固定高度；支持 `←`/`→` 步进与 `Esc` 退出。对所有者常驻。 |
| **`pi.chrome.plugins`**（插件管理） | `chrome` | `/?app=pi.chrome.plugins`（支持子视图 `view` / `topic` / `policy`） | 仅所有者可见：顶栏展示待生效变更 (`Apply`) 与基础代码重启 (`Restart`) 提示与 Diff 弹窗；`Add and update` 汇总添加插件、检查更新与自动检查；其下分组列出 `Yours`（本地目录 / npm / git 来源）与 `Earendil` 内置插件；页面没有 `‹ Home`；每行带开关、依赖级联确认、页面运行错误计数及插件详情/文档主题页。 |

### 3.2 全局覆盖模态路由与基础壳层页面

- **个人设置模态窗 Your Settings (`MeModalRoute` @ `?modal=pi.chrome.me/...`)**：在任意页面上方弹出，桌面端采用固定尺寸左导航+右内容双栏弹窗（移动端采用全高分页抽屉）：
  - **You**：`Profile`（头像首字母、姓名、角色、Radius 绑定行）；
  - **Your preferences**：`Preferences`（外观主题 `System / Light / Dark`、语言、文字字号缩放 `⌘+/⌘-/⌘0`、对话详情粒度 `DetailLevel`）+ **`Keyboard shortcuts`**（全命令检索、实时按键录制器 `KeyRecorder`、冲突校验、原始 `keybindings.json` 视图）；
  - **Sign-ins and security**：**`Sign in another device`**（一次性登录链接、`Copy`、二维码与其他方式）、`Sign-ins`（当前已登录设备/浏览器会话管理与吊销）与底部 `Sign out`。
- **认证与壳层状态页**：`SignInForm` / `Auth` 外部登录步骤页、`Invite` 邀请兑换页、`SignedOut` 未登录页、`TooOld` 浏览器缺少 Navigation API 提示页、`NoRoot` 壳层崩溃修复指南页。

---

## 4. Coding 主工作区核心模块与 10 大会话分屏窗格 (`SessionParts`)

### 4.1 窗口顶栏 (`TitleBar`) 与左侧导航轨 (`Coding Rail`)

- **顶栏 (`chrome/title-bar.tsx`)**：左侧放置应用声明的 `TitleBarItem`（如移动端 `☰` 菜单与 `pi-roam-odin` 的「经典/重制切换」按钮）与自适应折叠的 `TitleBarTitle`（只有标题，没有副标题）；右侧固定展示所有者 `Plugins` 状态胶囊（有待应用/报错时显式提示）、断网重连云朵图标 `ConnectionStatus` 及账户头像按钮 `BarAccount`。
- **左侧导航轨 (`coding/rail-view.tsx`)**：
  - **顶部**：`New`（悬停或聚焦显示 `⋯`，可创建项目或任意实体）与 `Search`（打开 `⌘K` 命令面板）两个带标签的整行；
  - **收起态**：顶排与标签条连成一行；其下竖排 `New`、`Search` 图标，底部竖排 `Inbox`、`Settings`、展开、Pi 标志，中间不放任何内容；
  - **分组树体**：`Pinned`（置顶会话）、`Global` 与各 `Project` 折叠树（层级缩进 `28px`，每行单网格布局：左图标/折叠箭头 + 标题 + `RailAccess` 标记 + 右侧时间/运行状态点，悬停时时间换成 `⋯`，菜单含打开设置、置顶、重命名、共享、移动、归档、删除，不含 `Copy link`）、`Archive` 归档区；
  - **底栏 (`rail-foot-view.tsx`)**：彩色 Pi 标志（返回 Home）、侧栏折叠按钮、弹性留白、`Inbox`（有待办时叠 `6px` 蓝点）、`Things` 三态开关（`none -> content -> all`）、`Settings`；右边界支持拖拽与方向键调节宽度并持久化。

### 4.2 会话多窗格分屏网格 (`PaneLayout`) 与 10 大内建窗格

桌面端每个会话内部运行完整的多窗格拖拽分屏引擎 (`plugins/layout/`)：支持左右/上下无限递归分割、拖拽标签幽灵预览跨组停靠、双击或快捷键最大化缩放 (`Zoom`)、统一标签切换/关闭菜单、标签上限 `12rem` 与紧贴末标签的 `+`（带未打开 Thing 圆点，菜单为一层三段），以及 `keepMounted` 保活（切换标签时不销毁 Git Diff 或 HTML Widget 状态）。

| 窗格令牌 | 所属插件 | 核心界面与交互能力 |
| :--- | :---: | :--- |
| **1. Chat / Transcript**（不可关闭主窗格） | `transcript` | 普通列表消息流（用户气泡、带 `Edit` / `Cancel` 的排队气泡、最多 5 行的流式思考区、请求卡片 `RequestCard`、工具调用卡片 `ToolCards`、嵌套子项、工作脉冲动画 `WorkingMark`、回答底部复制/引用/时间戳 `AnswerFoot`、可点击上下文压缩标记）；底部多功能 `Composer`（富文本+`@` 提及胶囊、拖拽/粘贴上传卡片、发送模式菜单 `Steer / Follow-up`，有其他人可发送时才出现 `Chat`、`Esc` 停止生成、模型与思考等级选择器、工作目录选择器、Context 用量环）；Composer 上方 `8px` 悬浮 `Subagents`、提权计数与 `Share`。 |
| **2. FilesPane**（文件树） | `files` | 路径行首的完整路径菜单与面包屑（可向上到 `/`）+ 桌面端可展开文件树（移动端单级列表）；单击文件以**斜体临时标签 (`pending`)** 打开，双击转为常驻标签；支持拖拽文件到目录行或空白处直接上传及隐藏文件切换开关。 |
| **3. FilePane**（文件查看器） | `files` | 可插拔 `FileViewers`：支持 Shiki 语法高亮纯文本/代码查看、Markdown 渲染、图片缩放预览 (`PictureViewer`)、PDF 查看器、音视频媒体查看器与 HTML 静态页查看。 |
| **4. ChangesPane**（Git 评审与差异） | `vcs` | 类似 Pull Request 的代码审查面板：顶部展示当前分支与基准分支、刷新按钮、`Unified / Split` 差异视图分段切换器、一键发送评审意见给 Agent；默认 `Uncommitted`，可切到 `Branch`；`Branch` 左侧为提交栈（最新 5 条，支持单选与 `Shift` 选一段）+ 变更文件树；右侧为 Shiki 词级差异 (`word-diff`) 与行内多轮评论线程。 |
| **5. TerminalsPane**（持久终端） | `terminals` | 守护进程托管的持久 PTY 终端（跨页面刷新/热更新存活）：主区终端仿真画布 + 右侧终端会话列表（移动端顶部切换器）+ 底部连接状态与新建/清理按钮；关闭活跃进程终端时弹 `ConfirmSheet` 确认。 |
| **6. SubagentPane**（子 Agent 对话） | `subagents` | 点击 Dock 的 `Subagents` 弹出列表中的任一子 Agent 后在分屏标签内打开，查看其独立执行流、运行耗时、成败状态并支持继续交互。 |
| **7. StepsPane**（工具执行步骤） | `transcript` | 查看工具调用的完整入参、代码片段与流式输出详情（移动端以抽屉弹出）。 |
| **8. SummaryPane & NotePane** | `transcript` | 点击对话流中上下文压缩或交接标记文字时自动打开对应只读摘要 / 交接笔记标签页。 |
| **9. SessionSettingsPart** | `coding` | 与项目设置同一套版面的会话设置标签页：默认值、这里的 Things、继承来的 Things、Share 与会话操作，支持标签内下钻并带返回按钮。 |
| **10. SessionInfoPane**（会话调试器） | `debug` | 6 标签开发者面板：`Overview`（总览）、`Trace`（调用追踪）、`Prompt`（最终系统提示词）、`Context`（上下文结构）、`Tasks`（Durable 任务图）与 `Data`（底层存储），支持按主/子对话切换查看。 |

---

## 5. 全量实体页面清单（3 类协作内容实体 + 25 类配置实体）

### 5.1 三大富交互协作内容实体 (`thingPage`)

1. **实时协作 Markdown 文档 (`markdown-documents`)**：阅读态与协同编辑态 (`CodeMirror 6`) 一键切换（实时自动落盘无 Save 按钮）；阅读态划选任意文本可创建锚定行内评论，集中展示并一键发送给会话 Agent 修订。
2. **多人协作矢量白板 (`canvas`)**：顶部工具栏（画笔、文本、橡皮、颜色、线宽、在线协作者头像、撤销/重做、清空）；无限画布平移缩放与自动适配 (`Fit`)；实时显示他人协作光标与绘制中笔迹，支持圈选元素发给 Agent 解读。
3. **版本化沙箱 HTML 小组件 (`html-widgets`)**：顶部版本步进条（`‹ Version N ›` + `Go to newest` + 运行期错误计数徽标），下方独立源沙箱 iframe 渲染 Agent 生成的交互式界面，并通过 `pi.send` 双向回传对话流。

### 5.2 二十五类标准化配置实体（`Settings` 面板内）

所有配置实体已统一为**复选框 + 列表行 + `PickRow` 下拉行**，按职责分为五大域：
- **模型与 Agent 核心**：Model Providers (`Kind`, `CompatibleKind`)、Agent Harness & Code Mode (`Kind`, `CodemodeKind`)、Session Agent & Defaults (`AgentKind`, `SessionDefaultsKind`)、Subagent Tools (`SubagentToolsKind`)；
- **提示词与能力扩展**：Instructions (`InstructionsKind`)、`AGENTS.md` Files (`AgentsFilesKind`)、Skills (`SkillsKind`)、Prompt Templates (`TemplatesKind`)、MCP Servers & `mcp.json` (`McpServerKind`, `McpFilesKind`)；
- **工具链权限开关**：Coding Tools (`CodingToolsKind`)、Model Tools (`ModelToolsKind`，默认全开)、Context Tools (`ContextToolsKind`)、Agent to agent、Port Forwards (`PortsKind`)；
- **运行环境与远程连接**：This Device (`ThisDevice`)、SSH Hosts (`SshHost`)、Radius (`RadiusAccount`, `RadiusMachine`, `RadiusModels`)；
- **安全与系统托管**：Secrets Vault (`VaultSettingsKind`)、Backup & Recovery Key (`BackupKind`)、Public Address (`PublicAddressKind`)。

### 5.3 通用系统弹窗与全局交互组件 (`things` & `commands`)

- **全局 ⌘K 命令面板 (`commands/menu.tsx`)**：支持搜索词与目标混合排序、多级子页面面包屑 Chip 栈（`Backspace` 逐级回退、`Tab` 延续补全如文件夹钻取）、行尾 `⋯` 直接跳至该命令的快捷键编辑、以及内建命令（`b525f59` 时为 `77` 项）与两步前缀快捷键 HUD 提示条 (`[data-key-pending]`)。
- **工作区协同弹窗**：`AddThing`（分推荐项与可折叠配置项）、`Share`（成员与 Agent 的角色、提权收回、Agent 网络提示、邀请链接与 `Private`）、`InviteDialog`（居中展示邀请链接、二维码与远程访问提示）、`ManageDialog`、`MoveDialog`、`ConfirmPopover` / `ConfirmSheet`、`PersonView` 与 `GroupView`。

---

## 6. 上游实景截图索引（`1440 × 900` 真实运行采集）

> 全部实景截图保存在 [`design/screenshots/`](./design/screenshots/) 目录，采样自上一版基线 `b525f59` 的真实运行实例，**未随 `v1.11.0` 重拍**。与 1.1 节冲突时以 1.1 节、源码和交互原型为准：

| 文件名 | 覆盖页面与状态 |
| :--- | :--- |
| `01-coding-session-multipane-dark.png` | Coding 主工作区：左侧 Rail（项目树 `pi-roam-odin`/`glass-renderer` + 会话 + 收件箱）+ `Chat` 对话流与 `Files` 文件树双分屏（暗色） |
| `02a-session-add-view-menu-dark.png` | 会话标签栏 `+` 添加视图下拉菜单（含 `Files` / `Terminals` / `Changes` 与 `Things here ›`） |
| `03-command-menu-dark.png` | 合并后的侧栏搜索与 `⌘K` 命令面板弹窗（`b525f59` 最新形态） |
| `04-inbox-split-dark.png` | Inbox 收件箱双栏审批界面（左 `Waiting for me` 计数列表 + 右待审批详情表单） |
| `05-coding-start-dark.png` | Coding 新建会话启动页（`Start Composer` + `Work without a project` + `Show me around`） |
| `06-coding-project-dark.png` | 项目主页（对齐式 `Work on pi-roam-odin` 项目启动输入框与文件夹切换） |
| `07-global-settings-dark.png` | Global 全局设置界面（标准化配置实体列表与复选框表单） |
| `08-account-modal-dark.png` | 个人账户与偏好设置双栏模态窗 (`?modal=pi.chrome.me/preferences`) |
| `08b-keyboard-shortcuts-modal-dark.png` | 个人账户模态窗内的 `Keyboard shortcuts` 快捷键检索与自定义编辑器 |
| `09-plugins-page-dark.png` | 所有者 Plugins 插件管理中心 |
| `10-home-launcher-dark.png` | Home 首页启动器与全局 Thing 方格及模型提供商选择引导 |
| `11a-markdown-document-dark.png` | 实时协作 Markdown 文档视图 |
| `11b-canvas-board-dark.png` | 多人矢量白板 (`Canvas`) 视图（工具条、色盘、笔触与在线协作者徽标） |
| `12-onboarding-tour-dark.png` | `Build your Pi` / `Show me around` 引导漫游界面 |
| `13-coding-session-light.png` | Coding 主工作区双分屏 (`Chat + Files`) 亮色模式实景对照 |

---

## 附录 A：`b525f59 -> v1.11.0` 前端提交全清单

来源为素材包 `ui-commits-b525f59-to-v1.11.0.txt`（214 项），按模块归类，标题保留英文原文。

<details><summary><b>translations、模型与命名迁移</b>（17 项）</summary>

- `e96b9ca98` fix(pi-roam): shorter namespace lines for nine namespaces, so the codemode section fits its budget
- `2f3ce5455` feat(pi-roam): stores start clean at version 1, and pi-roam migrate converts a pre-reset Pi (ERNDL-1192)
- `3f5ab4750` feat(pi-roam): every base route under /_pi-roam/ and the old /_p4/ again; links name /_pi-roam/ (ERNDL-1192)
- `fe9055713` fix(pi-roam): Chinese after a native reviewer: Agent and Context kept in English, Taiwan usage, clearer states
- `b9f14fa87` fix(p4): sessions namespace line names the settings it changes
- `125eab0c7` refactor(pi-roam): the approvals recipe names PiRoamPrincipal (ERNDL-1192)
- `f86c93911` refactor(pi-roam): p4 code names in variables, fields and members are roam's (ERNDL-1192)
- `4f2e95903` refactor(pi-roam): base routes only under /_pi-roam/, p4 strings renamed (ERNDL-1192)
- `9d927bfbd` refactor(pi-roam): P4 code names are Pi Roam's (PiRoamPrincipal, PiRoamCommand, ROAM, ...) (ERNDL-1192)
- `a5c722693` refactor(pi-roam): apps/p4 is apps/roam, its package @earendil-works/pi-roam (ERNDL-1192)
- `8c9aa787a` fix(pi-roam): tests after the final run: list samples, texts joined by language, curly quotes, German upload label, Session Settings' kind groups
- `c2c90d0e2` feat(pi-roam): Sentence and slot in /v1/web put widgets inside a translated sentence
- `3e5ae49c7` fix(pi-roam): the last texts the code assembled in English order are whole messages
- `bf7339f5b` fix(pi-roam): Chinese texts after a native-language check, each correction verified against the English and the glossary
- `142e9eb9d` fix(pi-roam): translations after an independent final check
- `751c8f64c` fix(pi-roam): translations reviewed against the English, language by language
- `0db47acda` feat(pi-roam): one translations plugin with German, Japanese, Chinese, Korean, Spanish and French; sentences as whole messages

</details>

<details><summary><b>Coding Rail 与标题栏</b>（17 项）</summary>

- `be63539ba` fix(pi-roam): the title bar's browser tests start the row with the Pi mark to Home
- `e08ba4a77` fix(pi-roam): remove Copy link from sidebar row menus
- `1f70f8001` fix(pi-roam): coding rail spacing around the Pi mark; neutral hover for Search and New
- `3d9c6974b` feat(pi-roam): coding rail things switch with three states; content first; session things
- `932332d54` feat(pi-roam): move the coding rail's Inbox to its foot, New and Search in the compact rail
- `58df9e537` fix(pi-roam): coding rail labels in the rows' text colour, fold lines in the rows' type
- `d5232845c` feat(p4): rail access marks at the row's end before its time; Inbox subtitle says requests come from your agents
- `43ea3c5f4` fix(pi-roam): the title bar's Pi mark to Home is left out in every host: the Radius shell and the desktop apps draw their own Home button
- `ce1f693dc` fix(pi-roam): use the sidebar row sheet for Model on phones
- `d39306527` feat(pi-roam): the title bar starts with the Pi mark, a link Home, for an app with no way of its own
- `ca0d6ac10` feat(pi-roam): show Search and Inbox as labelled rows below New
- `1d5aaace3` feat(pi-roam): the coding rail's Pi mark in its brand colours, not monochrome (Mario)
- `5c93a56fe` fix(pi-roam): collapsed rail continues the tab band in the top row; desktop title bar drops the subtitle
- `e4161ee5d` fix(pi-roam): match Coding tests to desktop spacing and narrow shell titles
- `30abbbeaf` fix(pi-roam): show only the title in a narrow window's shell bar, without the subtitle
- `69155cab8` fix(pi-roam): match Settings row menus to the sidebar
- `9c0f30bda` fix(pi-roam): tighten the gap between the desktop rail's toolbar and New

</details>

<details><summary><b>Inbox、请求与临时提权</b>（15 项）</summary>

- `ebce8ff0a` fix(p4): role refusals name ask_elevation as their fix
- `1bef2bbfe` fix(pi-roam): approvals recipe and request wakes after review
- `b4b8ee3ae` feat(pi-roam): a notice: false request wakes the task that raised it when it settles
- `e2e2288af` refactor(pi-roam): useRequest's settled is a RequestSettlement
- `771b30b26` fix(pi-roam): a granted role or elevation's settlement reads Approved
- `6893f6b06` fix(pi-roam): requests: notice decided at the raise, no stale read after a reconnect, own answers attributed
- `fd83addcb` feat(pi-roam): requests stay until their place goes, a gate's request starts no turn, settlements read as answers
- `391dad301` fix(pi-roam): ask_elevation says it is Pi's sudo, so an agent told to get sudo, root or admin rights finds it (ERNDL-1551)
- `b307f01a0` feat(pi-roam): elevations: an agent's Admin at a place for a while, asked for and approved (ERNDL-1551)
- `9edebf97f` fix(pi-roam): keep request labels readable and refusals with each tool
- `51c98db77` fix(pi-roam): dismiss the session request sheet after a reply (ERNDL-1280)
- `efba227a9` fix(pi-roam): return to the empty Inbox after the last request clears (ERNDL-1280)
- `712033bae` feat(pi-roam): redesign request details, forms and transcript cards (ERNDL-1280)
- `c48bf6c52` fix(pi-roam): wait for the Inbox drawer or pane after resizing
- `7e231b572` feat(pi-roam): let Search own message search and share transcript links with Inbox (ERNDL-1634)

</details>

<details><summary><b>Share、agent-to-agent 与邀请</b>（17 项）</summary>

- `46185cb20` fix(pi-roam): kept invite links: no expiry timer loop, an address goes at its expiry, a spent link survives an archive
- `fde7d151d` feat(pi-roam): a used-up invite link stays revocable with the people it brought
- `d182494cb` fix(pi-roam): agent to agent: the network note says a network whose object can't be made and a failed list, never the network before (ERNDL-726)
- `51afdb16c` feat(pi-roam): agent to agent: the network note on Share is one server hold (NetworkInEffect), so a workspace's link is back to 2 waves (ERNDL-726)
- `a4e87da5d` feat(pi-roam): agent to agent: a session's main agent messages, asks and stops other sessions' agents (ERNDL-726)
- `bf52a9046` fix(pi-roam): review round 3: an agent's revoke takes a link's people only while the link is open and shown, checked in the commit (linkNotOpen); invite_link says both reasons an address is withheld (ERNDL-1663)
- `65006958c` fix(pi-roam): measure Share touch targets after the dropdown reaches full size
- `6ad510089` fix(pi-roam): reuse invite link rows and sort Global first without an extra lookup
- `8b79e302b` fix(pi-roam): keep role and invitation choices in the active Share surface
- `aaf741d28` fix(pi-roam): clarify which invite links remain open
- `904e6b0b2` fix(pi-roam): review round 2 of the agents' Share tools: revoke_invite takes a link's people only for an open link invites lists; invite_link shows its people where its address is withheld; the people picker offers a workspace's group only at or below it; set_private and remove_group ask first; setRoleExtra's no-op in the base docs; ERNDL-1921 for getThingWith's refusal (ERNDL-1663)
- `3336588b0` fix(pi-roam): review of the agents' Share tools: an unknown plugin role off is refused and one the party lacks writes nothing; revoke_invite says it removes the people the link made (invite_link lists them, goes); roles offers a thing's kind's roles; groups for invites; archived needs presence; a group's refusal names no unasked place; people's words for hiding; namespace instructions only what every tool needs (ERNDL-1663)
- `3b9882d02` feat(pi-roam): the agents' Share tools: roles, candidates, set_role, set_role_extra, unset_role, Private, invite links and groups, hide and show_things, the archived list, in pi__things__workspace with a switch each (places kind version 2) and their cards (ERNDL-1663)
- `d1abb00e2` feat(pi-roam): a role write changes only what it names: Workspace.setRole the rung, setRoleExtra one plugin role, the rest kept on the row as stored in the commit (ERNDL-1579)
- `9b3cac55b` fix(pi-roam): tests follow Share's sizes and canvas, drawers without close, the owner's name; sign-in's device link a soft edge
- `df0dbe165` fix(p4): Share's buttons at Elanor's size; the settings sheet's rows as a Settings face's
- `a7905ff2a` fix(pi-roam): Share is filled with the canvas at rest, its words never on the rows' it stands over

</details>

<details><summary><b>Your Settings 与登录</b>（11 项）</summary>

- `13c1b93b3` fix(pi-roam): a waiting browser sign-in shows the provider's address as a link, also on Home's first run
- `76fa27cec` fix(p4): show other ways first in Sign in another device without a host name
- `104c1385c` fix(pi-roam): group destination changes with required SSH trust and sign-in
- `1a0f16caf` fix(pi-roam): separate people and sign-in details from account actions
- `4f926fbb1` fix(pi-roam): review of the open points' commit: public base throughout, a choice's refusal goes as the next pick does
- `9f348f5ca` fix(pi-roam): public addresses review: the Pi's page in Radius for a device, links on loopback, host names as browsers send them
- `22385f56f` feat(pi-roam): one order for the Pi's public addresses: a relay's, then its host name, then the page's
- `fe8d86de4` fix(p4): Your settings draw the kit's rows, as a Settings face does
- `f1551a936` feat(pi-roam): Your settings' Sign in another device, a section above Sign-ins
- `659c0c0fe` fix(p4): settings sheet's grouped rows lose stray lines; group spacing from headings only
- `5a7683fec` feat(pi-roam): sign in another device with a one-time link from Your settings and the public address

</details>

<details><summary><b>Changes、Files 与机器</b>（13 项）</summary>

- `d7a19e8a2` fix(pi-roam): keep folder results visible while the next search runs
- `bd6ea5c9b` feat(pi-roam): the Changes pane opens on uncommitted changes, a switch shows the branch
- `8bc93c17c` feat(pi-roam): the location picker offers to create a typed folder that isn't there
- `5a1b7ee0d` fix(pi-roam): normalize remote names and keep machine actions scoped through sync
- `4c0ad42a9` fix(pi-roam): explain review draft visibility and reopening threads
- `43d71d114` fix(pi-roam): keep forwards reachable and link unavailable machines to setup
- `34085422b` fix(pi-roam): keep Radius machine identity and removal controls clear
- `1a801c347` fix(pi-roam): leave room for the folder path in the phone command menu
- `52a67dd51` fix(pi-roam): Read on a machine, second review: Use never waits on folders, sources followed one by one, uploads by slot
- `3e185850b` fix(pi-roam): the Files pane keeps its tree when a tab changes elsewhere in the session's area
- `7cde735de` fix(pi-roam): Read on a machine: no upload over a file, folders without caps or reorders, live sources
- `b13ee7c9c` fix(pi-roam): the Files pane goes up from the home to the root, its line led by the full path's menu in every folder
- `27253ab4d` feat(pi-roam): people below Editor watch a machine at a place, hands-on needs Use

</details>

<details><summary><b>标签栏与 + 菜单</b>（7 项）</summary>

- `6aa86a2c6` feat(pi-roam): New… in a session area's "+": the add sheet at the session, what is made opening as a tab
- `44a9fd580` feat(pi-roam): the session area's "+" shows a dot while it offers things not open
- `0d3807b86` feat(p4): a + pick outside the chat's group opens as a tab of that group
- `c4efd9053` fix(pi-roam): a board's and a document's tabs stay mounted while another view of their group shows
- `d55c72261` feat(pi-roam): flatten the Add menu for unopened session things
- `6dee982c7` fix(pi-roam): no empty room before + in the session's tab strip: a tab is capped at 12rem, by the row's width only in a narrow session
- `ce06562bf` fix(pi-roam): Steps and Terminals stay mounted while another view of their group shows

</details>

<details><summary><b>对话流、Composer 与 Dock</b>（34 项）</summary>

- `5588593ed` fix(pi-roam): no sideways rubber band of the whole page in the native apps
- `cb949fca5` fix(pi-roam): no sideways scroll on the start and a hosted project's view
- `75e728d17` fix(p4): show only the context meter in a narrow composer
- `a64feb6e8` fix(pi-roam): the start composer's test expects why no session starts, not the composer's refusal line
- `329e6cd28` fix(pi-roam): only offer chat when another person can send
- `a58e69f3f` fix(pi-roam): keep overlay scrollbars off the rows' trailing controls (ERNDL-1919) (#13391)
- `6ee9ee033` fix(pi-roam): the transcript follows its end as the room at its end grows (the dock's line coming in)
- `eadaac52e` fix(pi-roam): a queued message's note in its bubble, where a sent one's time goes
- `bb10e2624` fix(pi-roam): a queued message's note and actions at its bubble's edge
- `6102304c5` fix(pi-roam): a queued message's actions right under its bubble, the last icon ending where the text does
- `ad7b93d3c` fix(pi-roam): one spacing in the answer row and a queued message's actions; a queued run's note above it
- `f23b81989` fix(pi-roam): the answer row's icons at Elanor's icon size on a touch screen, 12px apart
- `33500d5ce` fix(pi-roam): the answer row's Copy and Quote as close on a touch screen as on a desktop
- `e0487e0ab` fix(pi-roam): the answer row's Copy at Quote's size, the two 8px apart on a touch screen
- `5d5e9ed1e` fix(pi-roam): the transcript's tests for the plain list as it stands; a bounce rests only where Safari bounces
- `0c7b3d7c0` fix(pi-roam): Chrome's two-finger swipe back and forward works again: the page blocks only vertical overscroll
- `e52adf2ac` feat(pi-roam): a queued message's Edit and Cancel under its bubble, small and dimmed as an answer's Copy and Quote, at every width
- `27e536fd8` fix(pi-roam): the answer row's finger targets keep their lower half on a touch screen: room under the row
- `3fad9c131` feat(pi-roam): the row under an answer tight under its text: Copy and Quote small and dimmed, the time right after
- `752953574` fix(pi-roam): the transcript on Safari before 27 stands on the side that doesn't change, and Chrome fetches earlier pages ahead
- `029347b87` fix(pi-roam): code in answers, steps and tool cards at the secondary code size with two-column tabs
- `cb2dfa2bd` fix(pi-roam): code in steps and tool cards at the secondary code size, as diffs, terminals and files
- `a0796b0da` fix(pi-roam): Safari before 27 keeps 10 screens of rows above the reader at rest, and puts their row back when a row above folds before its write's scroll event
- `ea3e9b487` fix(pi-roam): the transcript's top edge stays drawn, and a skipped row no longer clips a finger target
- `1cbbfb8c6` fix(pi-roam): a running line's thought keeps at most its frame's five lines of room, not a long thought's whole height to scroll into blank lines
- `1611429a2` fix(pi-roam): apply the saved transcript edit in upload tests
- `7c2c8596b` fix(pi-roam): a reveal steers each frame without rendering the list again
- `124d103d3` fix(pi-roam): no band between the transcript and the composer: rows scroll down to the composer's top edge, and both fades are solid only at the edge itself
- `508d75e29` fix(pi-roam): the transcript is a plain list: rows are DOM laid out by the browser, kept by its scroll anchoring
- `f813d37e9` fix(pi-roam): Share and the subagents' summary stand 8px above the composer, the fade reaching down to it
- `b4c3ce304` fix(pi-roam): the fade under Share and the subagents' summary starts higher and turns solid only at their line's foot
- `391e3020d` feat(pi-roam): Share and the subagents' summary stand over the transcript's lower edge, rows fading out under them, not in a band of their own
- `9793a0600` fix(pi-roam): the plain list's second review: no crash as a row unmounts, rows seen only once laid out, gaps' next rows kept
- `7f39af9ac` fix(pi-roam): the plain list's review: no render-time cut, no fill/trim loop, paging intent kept, gaps wait from the first render

</details>

<details><summary><b>Home 与 Onboarding</b>（9 项）</summary>

- `fff9c0621` fix(p4): Radius connection and models are both named "Radius", their kinds "Connection" and "Models"
- `f5991c864` fix(pi-roam): Home for a guest of a place below Pi: the greeting and the page's apps, not a blank page
- `5357e9d51` fix(pi-roam): no press on a first-run part still arriving (#13352)
- `43f9241f1` fix(pi-roam): after a skipped intro the dashed lines meet the tile and the slot (#13412)
- `69198315a` fix(pi-roam): the tour's bar at one height on every step, the phone drawn in WebKit
- `d8a117104` fix(pi-roam): the tour centred vertically, Back and Next under the card at a stable height
- `3899b047b` feat(pi-roam): Show me around stays for every owner, the 48 h window and the started table gone
- `64b401a7f` fix(pi-roam): Home fades as an app opens from it, without the settle that flashed a phone's scrollbar
- `1bd4a75b6` fix(pi-roam): the start screen says why a role starts no session there, no composer; with nowhere to start one the coding app opens the first place shared

</details>

<details><summary><b>命令面板</b>（3 项）</summary>

- `39754c74e` fix(pi-roam): keep Enter and hover on the right command menu button (ERNDL-1634)
- `1d5fc90cc` fix(pi-roam): open Search in a phone drawer and highlight the whole command row (ERNDL-1634)
- `d5b79f2ff` feat(pi-roam): share Elanor’s Base UI autocomplete with page plugins (ERNDL-1634)

</details>

<details><summary><b>Settings、Plugins 与终端</b>（71 项）</summary>

- `fb97853d5` feat(pi-roam): Pi seeds model tools, both switches on, so every session gets classify, generate_images and models
- `4b9287278` fix(pi-roam): the harness makes code mode before Durable opens, so a reopen after a crash reads its settings without a report
- `a48e3bd95` fix(pi-roam): the base's old-prefix comments name no relay (radius-boundary)
- `992d4b2ea` feat(pi-roam): Session Settings shows the same face as a project's
- `942906da8` fix(pi-roam): the Terminals pane's Fit test reads the typist's rows once his size landed
- `830e507ef` fix(pi-roam): a preference's choice tests draw the implementation from source and refuse in plain words
- `36f7cde4c` fix(pi-roam): name place actions and Admin limits in the tools overview
- `0209b6da3` fix(pi-roam): restore status dots for connecting and connected MCP servers
- `05e598fb1` fix(pi-roam): put Instructions retry in the standard save position
- `2d1625ff4` fix(pi-roam): restore focus after closing a forward in the outer Settings frame
- `48dffdff5` fix(pi-roam): anchor terminal termination confirmation to its row button
- `7af618f7b` fix(pi-roam): discard obsolete SSH replacements and restore focus after editing
- `d46046d28` fix(pi-roam): preserve explicit grants and overlapping picks on shared Settings rows
- `6a7ddc310` fix(pi-roam): return to filtered model lists after Add or detail
- `a75caf1f7` fix(pi-roam): distinguish failed and retained policy layers before reporting success
- `396adc617` fix(pi-roam): follow live routes after undo and recover committed edits without replay
- `43d82de6e` fix(pi-roam): keep permitted backup targets available on Radius read failures
- `6168a9981` fix(pi-roam): keep the Revoke choice readable on narrow screens
- `643bf918d` fix(pi-roam): retain pending writes on collapse and consolidate setup guidance
- `450326fae` fix(pi-roam): keep disabled items associated with their place
- `fd0f22094` fix(pi-roam): separate file switches from discovered and refused MCP servers
- `b76c461e4` fix(pi-roam): clarify inherited Settings actions and their scope
- `5645e13b1` fix(pi-roam): keep address replacement atomic and preserve refused edits
- `b9cf934b1` fix(pi-roam): separate vault backend choice from confirmed rotation
- `33dd51a18` fix(pi-roam): align Radius model status and setup links
- `528acd6fb` fix(pi-roam): group connection drafts and clarify provider and model choices
- `56445e52a` fix(pi-roam): clarify command and terminal access
- `5c81030f8` fix(pi-roam): group plugin management by scope
- `fa19c006e` fix(pi-roam): group place tools by task and explain destructive actions
- `4cc10a544` fix(pi-roam): label effective and skipped sources consistently
- `934003455` fix(pi-roam): distinguish listing docs from reading sections
- `42124b86f` fix(pi-roam): clarify how agents delegate work to subagents
- `aa8041dd1` fix(pi-roam): keep Opens with choices in Manage at both widths
- `efd5bc821` fix(pi-roam): show each group manager and member count
- `06cc682be` fix(pi-roam): clarify remote access and link Radius to port management
- `f8692972c` fix(pi-roam): explain model tool choices and their outputs
- `7e5b98102` fix(pi-roam): distinguish absent policy from applied settings and show full sources
- `a10b2bb5d` fix(pi-roam): clarify Code mode limits and keep each setting responsive
- `d55189975` fix(pi-roam): show MCP tool availability and link managed servers to setup
- `68d0d1934` fix(pi-roam): group tool permissions and isolate pending switches and refusals
- `7566e867f` fix(pi-roam): group prompt templates by availability and show each source
- `feec5ae7d` fix(pi-roam): group plugin updates with status and simplify plugin detail
- `bf7b8a71f` fix(pi-roam): explain Radius setup before choosing a backup target
- `8662e9d53` fix(pi-roam): show where usable and skipped skills came from
- `5072f817a` fix(pi-roam): guide This device setup and withdraw stale agent confirmations
- `af6416c82` fix(pi-roam): bind terminal termination confirmation to its live row
- `670cbf70a` fix(pi-roam): cancel undone autosaves and restore Instructions focus on retry
- `82a0f7578` fix(pi-roam): separate provider cache writes and group refresh with its status
- `86ab67e6f` fix(pi-roam): keep source switches independent and hold submitted prompt drafts
- `546a0d6bd` fix(pi-roam): keep Instructions live until edited and let people retry refused autosaves
- `8c4c58312` fix(pi-roam): keep Session defaults saves and errors with their own rows
- `2c1aa3802` fix(pi-roam): a model provider's Settings as the kit's rows: no doubled or short lines, Refresh models a row
- `45539210c` feat(pi-roam): pi-look-up says which Pi an id at a relay names, through the relays' PiRelays
- `7666352cf` fix(pi-roam): second review round: hidden panes know they're hidden, touch targets off the text, picks a screen reader can tell
- `3cad773e4` fix(pi-roam): use the shared Settings dropdown for agent tool limits
- `064611b9b` feat(pi-roam): let Settings opt into a PickRow dropdown at both widths
- `7357c4d6f` fix(pi-roam): Copy link through Radius starts at the Pi's page in the Radius web app, not the relay's origin
- `fc40ba6df` fix(pi-roam): keep Coding tools output limits readable and pick them in place
- `036364519` feat(pi-roam): terminals: resize and theme as methods, one size by who typed last
- `6d0ef3411` fix(pi-roam): terminals: a call cut while it waited does nothing, and a stale access watch reattaches
- `c96f0f1b7` fix(pi-roam): open the thing Move picker in a mobile drawer
- `2c2b7eea9` fix(pi-roam): remove X buttons from mobile drawers
- `4b81674c2` fix(pi-roam): wait for the recheck record in the plugin scope test
- `11e389201` fix(pi-roam): update Settings tests for MCP tool rows and desktop menus
- `5ccaa2765` fix(pi-roam): simplify Settings quick menus and preserve their notes
- `addecab57` fix(pi-roam): standardize MCP server settings
- `2a6ba50c9` refactor(pi-roam): open points settled: PublicBase, no ProfileValueRow, PreferenceViews 2, one tab width, two older fixes
- `e5c96315f` fix(pi-roam): restore MCP folder context and hand off focus when a refusal clears
- `29f290021` fix(pi-roam): the Plugins app has no ‹ Home: Back goes where the person came from, the frame's menu has Home
- `f063466f3` fix(pi-roam): explain AGENTS.md search order and label the effective files
- `e37f91ec0` fix(pi-roam): explain the Context tools search default and pick it in place

</details>
