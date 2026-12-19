# 上游 Pi Roam (`apps/p4`) 前端架构、页面、模块、交互与功能全量分析

> **上游基线**：`earendil-works/pi` 只读子模块 [`vendor/pi`](../vendor/pi) 提交 `b525f59`（相对先前基线 `14b2f72` 新增 **82 个提交**，`@earendil-works/p4` 版本 `1.10.0`）
> **扫描覆盖范围**：基础壳层 `src/web/` + 全部 `43` 个内置插件中的 **`37` 个 Web UI 插件**（共计 `450` 份 `.tsx` 组件、`133` 份 `.css` 样式表、`77` 项全局与作用域命令）
> **配套资源**：实景截图集见 [`design/screenshots/`](./design/screenshots/)；全量前端 UI 源码见 [`vendor/pi/apps/p4/`](../vendor/pi/apps/p4/)

---

## 1. 上游最新 82 个提交（`14b2f72 -> b525f59`）核心前端演进清单

| 类别 | 代表提交 | 前端界面与交互变化要点 |
| :--- | :--- | :--- |
| **统一搜索与 ⌘K 命令菜单** | `b525f59`, `8a646dc`, `9686231..2ae54f9` | **重大合并 (ERNDL-1634)**：侧边栏顶部 Search 按钮与全局 `⌘K / Ctrl+K` 彻底统一为同一命令面板（`SearchDialog`），内置 `Search messages` 全会话消息检索二级页，并补齐 `New project…`、`New Thing…`、`Delete session…`、`Change model…`、`Set default thinking level…`、`Show/Hide things`、`Open inbox` 等命令及关键词优先级排序。 |
| **Inbox 收件箱双栏审批** | `b26feb7`, `043f799`, `3a20d47` | 桌面端点击待处理请求在列表右侧以 `SplitScreen` 分栏展开详情（手机端采用自适应高度底部抽屉）；列表行直接显示所属会话、工作区路径与请求类型图标；支持悬停 `⋯` 快捷拒绝与 **5 秒 Undo 撤销窗口**；具备 `Waiting for me`（含未读计数）与 `History` 双标签页及顶部 `Previous/Next` 上下连续审批箭头。 |
| **新会话即刻入场与项目页对齐** | `7066c15`, `d2a220e`, `a7554a1` | 新建会话发送首条消息时**立刻切入会话界面**并在后台完成消息交接 (`handed-sends.tsx`) 与暂存附件上传；项目首页 (`ProjectScreen`) 输入框与新建会话页 (`Start`)、会话聊天气泡区对齐同一列宽与上下间距。 |
| **会话标签区与 Session Settings 升级** | `65b34d5`, `c589b92`, `00b334a`, `fc47227`, `15d7884` | 桌面与移动端统一通过单一标签菜单切换/关闭标签；侧栏会话 `⋯` 新增直达 `Session Settings` 标签页；`+` 添加视图菜单同步列出当前会话内的 `Things here`（已打开项带勾选标记）；移除 Chat 标签冗余聊天气泡图标；点击上下文压缩标记文字直接打开对应 `Summary` / `Handoff Note` 标签页。 |
| **全量设置表单复选框标准化** | `18f47f7..55cef87` | 连续 17 个提交将项目隐私、会话默认共享、`AGENTS.md`、`mcp.json`、Prompt Templates、Skills、Terminals/Plugins/Review/Docs/Port-Forward/Subagents/Models/Code-Mode/Context/Coding Tools 及新建模型能力开关全面统一为简洁复选框 (`Checkbox`) 布局。 |
| **视觉细节与引导漫游打磨** | `554a95c`, `a24e9b1`, `342e23a`, `9b227b2` | 上下文用量环 (`context meter`) 统一使用品牌强调蓝（与发送按钮一致）；仅在 `Settings` 与 `Inbox` 滚动页顶栏绘制滚动分割线；`Show me around` 引导在首次使用 `48h` 内显示并支持方向键 (`←`/`→`) 切步。 |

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
| **`pi.coding.app`**（主工作台） | `coding` | `/w/<pi>/... ?app=pi.coding.app`（支持 `~start`、`~inbox`、`~settings`、`~side/<part>`、`~thing/<id>`、`~message`） | 全功能 AI 研发协作主空间：包含左侧持久化 `Rail`（搜索、收件箱、新建、置顶、项目与会话树、归档、底部控制条）+ 右侧动态主区（Start 新建会话、Project 项目页、Session 多窗格分屏区、Inbox 双栏审批、Global 分栏 Settings）。支持 `extendIntoTitleBar` 将顶排窗格标签融合进窗口标题行。 |
| **`pi.home.app`**（首页启动器） | `home` | `/` 或 `/?app=pi.home.app` | 分首次运行 (`first`) 与回访 (`returning`) 双态：首次启动播放品牌入场动画 (`RoamIntro`) 并展示模型提供商快速连接向导；日常模式展示居中 Welcome Hero、核心应用入口卡片 (`Coding` / `Craft an app` / `AppTiles`) 与 Global 全局配置实体状态方格 (`ThingSquare` / `ProviderSquare`)。 |
| **`pi.onboarding.app`**（引导漫游） | `onboarding` | `/?app=pi.onboarding.app` | 面向新用户的交互式向导 (`Build your Pi` / `Show me around`)：顶部精简进度导航，上方为动态形变 (`morph.ts`) 的 `GlobalBox` 与 `SessionMap` 概念架构可视化地图，下方为步骤卡片与内嵌实时对话体验，支持 `←`/`→` 方向键步进与 `Esc` 退出。 |
| **`pi.chrome.plugins`**（插件管理） | `chrome` | `/?app=pi.chrome.plugins`（支持子视图 `view` / `topic` / `policy`） | 仅所有者可见：顶栏展示待生效变更 (`Apply`) 与基础代码重启 (`Restart`) 提示与 Diff 弹窗；分组列出 `Yours`（本地目录 / npm / git 来源及检查更新）与 `Earendil` 内置插件；每行带开关、依赖级联确认、页面运行错误计数及插件详情/文档主题页。 |

### 3.2 全局覆盖模态路由与基础壳层页面

- **个人账户与偏好模态窗 (`MeModalRoute` @ `?modal=pi.chrome.me/...`)**：在任意页面上方弹出，桌面端采用固定尺寸左导航+右内容双栏弹窗（移动端采用全高分页抽屉）：
  - **You**：`Profile`（头像首字母、姓名、角色、Radius 绑定行）；
  - **Your preferences**：`Preferences`（外观主题 `System / Light / Dark`、语言、文字字号缩放 `⌘+/⌘-/⌘0`、对话详情粒度 `DetailLevel`）+ **`Keyboard shortcuts`**（全命令检索、实时按键录制器 `KeyRecorder`、冲突校验、原始 `keybindings.json` 视图）；
  - **Sign-ins and security**：`Sign-ins`（当前已登录设备/浏览器会话管理与吊销）与底部 `Sign out`。
- **认证与壳层状态页**：`SignInForm` / `Auth` 外部登录步骤页、`Invite` 邀请兑换页、`SignedOut` 未登录页、`TooOld` 浏览器缺少 Navigation API 提示页、`NoRoot` 壳层崩溃修复指南页。

---

## 4. Coding 主工作区核心模块与 10 大会话分屏窗格 (`SessionParts`)

### 4.1 窗口顶栏 (`TitleBar`) 与左侧导航轨 (`Coding Rail`)

- **顶栏 (`chrome/title-bar.tsx`)**：左侧放置应用声明的 `TitleBarItem`（如移动端 `☰` 菜单与 `pi-roam-odin` 的「经典/重制切换」按钮）与自适应折叠的 `TitleBarTitle`（仅在侧栏收起或移动端展示当前会话/路径名）；右侧固定展示所有者 `Plugins` 状态胶囊（有待应用/报错时显式提示）、断网重连云朵图标 `ConnectionStatus` 及账户头像按钮 `BarAccount`。
- **左侧导航轨 (`coding/rail-view.tsx`)**：
  - **顶部工具行**：`Search`（统一触发 `⌘K` 命令面板）与 `Inbox`（有待办审批时右上角叠 `6px` 蓝色未读点）；
  - **`+ New` 快捷行**：对齐根节点文字基线，点击开启新会话，悬停/聚焦显示 `⋯` 创建项目或任意实体；
  - **分组树体**：`Pinned`（置顶会话）、`Global` 与各 `Project` 折叠树（层级缩进 `28px`，每行单网格布局：左图标/折叠箭头 + 标题 + 右侧时间/运行状态点，悬停时无缝切换为 `⋯` 操作菜单，含打开 Session Settings、置顶、重命名、移动、归档、删除）、`Archive` 归档区；
  - **底栏 (`rail-foot.tsx`)**：左下单色 Pi 徽标（返回 Home）+ 侧栏折叠按钮（收起后变为极窄图标栏，仅保留 Settings 与 Expand）；右下 `Things` 开关按钮（控制树内是否展开配置/内容实体）与 `Settings` 入口；右边界支持鼠标拖拽与方向键调节宽度并持久化。

### 4.2 会话多窗格分屏网格 (`PaneLayout`) 与 10 大内建窗格

桌面端每个会话内部运行完整的多窗格拖拽分屏引擎 (`plugins/layout/`)：支持左右/上下无限递归分割、拖拽标签幽灵预览跨组停靠、双击或快捷键最大化缩放 (`Zoom`)、统一标签切换/关闭菜单，以及 `keepMounted` 保活（切换标签时不销毁 Git Diff 或 HTML Widget 状态）。

| 窗格令牌 | 所属插件 | 核心界面与交互能力 |
| :--- | :---: | :--- |
| **1. Chat / Transcript**（不可关闭主窗格） | `transcript` | 虚拟滚动消息流（用户气泡、流式思考折叠区、工具调用卡片 `ToolCards`、嵌套子项、工作脉冲动画 `WorkingMark`、回答底部复制/引用/时间戳 `AnswerFoot`、可点击上下文压缩标记）；底部多功能 `Composer`（富文本+`@` 提及胶囊、拖拽/粘贴上传卡片、发送模式菜单 `Steer / Follow-up / Send to people / Chat mode`、`Esc` 停止生成、模型与思考等级选择器、工作目录选择器、上下文用量环、上方 `SubagentsBar` 汇总胶囊）。 |
| **2. FilesPane**（文件树） | `files` | 面包屑路径导航 + 桌面端可展开文件树（移动端单级列表）；单击文件以**斜体临时标签 (`pending`)** 打开，双击转为常驻标签；支持拖拽文件到目录行或空白处直接上传及隐藏文件切换开关。 |
| **3. FilePane**（文件查看器） | `files` | 可插拔 `FileViewers`：支持 Shiki 语法高亮纯文本/代码查看、Markdown 渲染、图片缩放预览 (`PictureViewer`)、PDF 查看器、音视频媒体查看器与 HTML 静态页查看。 |
| **4. ChangesPane**（Git 评审与差异） | `vcs` | 类似 Pull Request 的代码审查面板：顶部展示当前分支与基准分支、刷新按钮、`Unified / Split` 差异视图分段切换器、一键发送评审意见给 Agent；左侧/顶部为提交栈导航（支持单选与 `Shift` 范围多选）+ 变更文件树；右侧为 Shiki 词级差异 (`word-diff`) 与行内多轮评论线程。 |
| **5. TerminalsPane**（持久终端） | `terminals` | 守护进程托管的持久 PTY 终端（跨页面刷新/热更新存活）：主区终端仿真画布 + 右侧终端会话列表（移动端顶部切换器）+ 底部连接状态与新建/清理按钮；关闭活跃进程终端时弹 `ConfirmSheet` 确认。 |
| **6. SubagentPane**（子智能体对话） | `subagents` | 点击输入框上方 `SubagentsBar` 弹出列表中的任一子智能体后在分屏标签内打开，查看子智能体独立执行流、运行耗时、成败状态并支持继续交互。 |
| **7. StepsPane**（工具执行步骤） | `transcript` | 查看工具调用的完整入参、代码片段与流式输出详情（移动端以抽屉弹出）。 |
| **8. SummaryPane & NotePane** | `transcript` | 点击对话流中上下文压缩或交接标记文字时自动打开对应只读摘要 / 交接笔记标签页。 |
| **9. SessionSettingsPart** | `coding` | 会话级扁平设置标签页：列出当前会话所属全部 Things（过滤掉仅属于 Global 的 Backup/Radius/Vault），支持标签内下钻单项配置、Share 共享与 Manage 管理并带返回按钮。 |
| **10. SessionInfoPane**（会话调试器） | `debug` | 6 标签开发者面板：`Overview`（总览）、`Trace`（调用追踪）、`Prompt`（最终系统提示词）、`Context`（上下文结构）、`Tasks`（Durable 任务图）与 `Data`（底层存储），支持按主/子对话切换查看。 |

---

## 5. 全量实体页面清单（3 类协作内容实体 + 25 类配置实体）

### 5.1 三大富交互协作内容实体 (`thingPage`)

1. **实时协作 Markdown 文档 (`markdown-documents`)**：阅读态与协同编辑态 (`CodeMirror 6`) 一键切换（实时自动落盘无 Save 按钮）；阅读态划选任意文本可创建锚定行内评论，集中展示并一键发送给会话智能体修订。
2. **多人协作矢量白板 (`canvas`)**：顶部工具栏（画笔、文本、橡皮、颜色、线宽、在线协作者头像、撤销/重做、清空）；无限画布平移缩放与自动适配 (`Fit`)；实时显示他人协作光标与绘制中笔迹，支持圈选元素发给智能体解读。
3. **版本化沙箱 HTML 小组件 (`html-widgets`)**：顶部版本步进条（`‹ Version N ›` + `Go to newest` + 运行期错误计数徽标），下方独立源沙箱 iframe 渲染智能体生成的交互式界面，并通过 `pi.send` 双向回传对话流。

### 5.2 二十五类标准化配置实体（`Settings` 面板内）

所有配置实体已统一为清晰的**复选框 + 列表行**布局，按职责分为五大域：
- **模型与智能体核心**：Model Providers (`Kind`, `CompatibleKind`)、Agent Harness & Code Mode (`Kind`, `CodemodeKind`)、Session Agent & Defaults (`AgentKind`, `SessionDefaultsKind`)、Subagent Tools (`SubagentToolsKind`)；
- **提示词与能力扩展**：Instructions (`InstructionsKind`)、`AGENTS.md` Files (`AgentsFilesKind`)、Skills (`SkillsKind`)、Prompt Templates (`TemplatesKind`)、MCP Servers & `mcp.json` (`McpServerKind`, `McpFilesKind`)；
- **工具链权限开关**：Coding Tools (`CodingToolsKind`)、Model Tools (`ModelToolsKind`)、Context Tools (`ContextToolsKind`)、Port Forwards (`PortsKind`)；
- **运行环境与远程连接**：This Device (`ThisDevice`)、SSH Hosts (`SshHost`)、Radius (`RadiusAccount`, `RadiusMachine`, `RadiusModels`)；
- **安全与系统托管**：Secrets Vault (`VaultSettingsKind`)、Backup & Recovery Key (`BackupKind`)、Public Address (`PublicAddressKind`)。

### 5.3 通用系统弹窗与全局交互组件 (`things` & `commands`)

- **全局 ⌘K 命令面板 (`commands/menu.tsx`)**：支持搜索词与目标混合排序、多级子页面面包屑 Chip 栈（`Backspace` 逐级回退、`Tab` 延续补全如文件夹钻取）、行尾 `⋯` 直接跳至该命令的快捷键编辑、以及 `77` 项内建命令与两步前缀快捷键 HUD 提示条 (`[data-key-pending]`)。
- **工作区协同弹窗**：`AddThing`（分推荐项与可折叠配置项）、`Share`（成员权限管理）、`InviteDialog`（居中展示邀请链接、二维码与远程访问提示）、`ManageDialog`、`MoveDialog`、`ConfirmPopover` / `ConfirmSheet`、`PersonView` 与 `GroupView`。

---

## 6. 上游实景截图索引（`1440 × 900` 真实运行采集）

> 全部实景截图保存在 [`design/screenshots/`](./design/screenshots/) 目录，采样自最新提交 `b525f59` 真实运行实例：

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

