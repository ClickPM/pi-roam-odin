# Pi Roam Remastered 原生桌面客户端 UI 设计需求说明书

> **项目代号**：`pi-roam-odin`（Pi Roam Remastered）
> **目标形态**：跨平台原生桌面客户端（Windows WinUI 3 + macOS AppKit 外壳，内嵌 Odin + WebGPU 原生渲染引擎）
> **项目定位**：重制官方 Pi Roam 自带的核心 GUI，完整可用后再叠加额外的原生 GUI 定制。第三方插件的动态视图与 `html-widgets` 由同窗的经典 WebView 承接
> **数据来源**：全部由标准插件 `plugin/`（`clickpm.odin`，基于 `@earendil-works/pi-roam/v1/*`）供给。`vendor/pi` 只读，不改任何文件
> **设计输入基线**：上游正式 Release `v1.11.0`（`968e93846`，`apps/roam`）。逐项缺口见 [`gap-signoff-v1.11.md`](./gap-signoff-v1.11.md)
> **视觉语言基线**：配套文档 [`design-system.md`](../design-system.md) 与 [`design-tokens.json`](../design-tokens.json)

---

## 1. 产品背景与设计目标

`pi-roam-odin` 旨在为个人与小团队的 AI Agent 协作工作台（Pi Roam）打造一套**原生级高性能、极简无杂讯、具备通透分层毛玻璃质感与零迟滞微交互体验的桌面用户界面 (User Interface, UI)**。

客户端在同一窗口内同时保留「**重制原生模式 (Remastered Mode)**」与「**经典网页模式 (Classic Mode)**」，用户可通过标题栏按钮或全局快捷键（`F5` / `⌥⌘G`）实现无闪烁瞬时锁步切换。因此，UI 设计必须满足以下四项核心目标：

1. **功能信息架构承接上游正式版 (`v1.11.0`)**：完整覆写 Coding 工作区、Home 启动器、Onboarding 漫游引导、Plugins 插件中心、Inbox 收件箱审批、统一 ⌘K 命令面板与消息搜索、多窗格分屏会话区（Chat / Files / Changes Diff / Terminals / Subagents / Steps / Session Info / Session Settings）、协作实体视图（Markdown 文档 / Canvas 白板 / HTML Widget）及个人设置模态窗。
2. **确立“三层透光深度 + 洁净毛玻璃”的标志性视觉气质**：
   - **第一层（系统背板骨架）**：标题栏、侧边栏、标签栏及分屏窗格间的 `6 dp` 呼吸间隙呈现 `50%` 主题色叠染的系统云母 (`Mica`) / 亚克力 (`Acrylic`) / macOS 窗口毛玻璃光泽；
   - **第二层（高对比阅读舱）**：对话流、代码 Diff、文件编辑器与终端阅读窗格默认保持 `100%` 实心圆角卡片 (`6 dp`)，确保长篇阅读与亚像素文字极度锐利；
   - **第三层（无阴影污染实时毛玻璃浮层）**：右键上下文菜单、多级子菜单、下拉框、⌘K 命令面板、模态对话框与设置中心采用统一实时高斯毛玻璃（`σ = 8 dp`，标准浮层 `60%` 基底色透明度，密集表单设置窗 `80%` 透明度；亮色主题自动触发 `backdrop_lift = 0.4` 感知提亮，杜绝发灰发脏）。
3. **打磨极致跟手的菜单、子菜单与浮层切换微交互**：
   - 全部菜单与浮层在挂载首帧执行 **`100 ms` 锚点微缩放入场 (`0.95 -> 1.0`, `opacity 0 -> 1`, `Ease_Out_Cubic`)**；
   - 多级子菜单切换具备瞬时微入场呼吸感与 **`8 dp` 后向容差安全瞄准三角形 (`200 ms` 超时自动切换)**；
   - 毛玻璃开启时，菜单项悬停采用 **`rgba(overlay_tint, 0.12)` 透光流光高光**而非死板不透明灰块，并内置顶部即时键入搜索过滤；
   - 下拉箭头 `120 ms` 平滑旋转，命令面板支持多级面包屑 Chip 栈与实时悬停主题预览。
4. **兼顾 Windows 与 macOS 双端原生标题栏与无障碍可读性**：
   - 标题栏 macOS `38 dp`（紧凑模式 `32 dp`）、Windows `48 dp`，清晰留出双端窗口控制热区与「经典 / 重制模式」一键切换按钮；
   - 严格满足正文次级文字 `WCAG >= 4.5:1` 对比度，同时支持深色 (`Default Dark` / `Merino Dark`) 与浅色 (`Default Light` / `Merino Light`) 双模式一键切换演示。

---

## 2. 必须覆盖的核心画板与交互场景（至少 7 张高保真桌面画板）

所有主画板按 **`1440 × 900`** 桌面标准视口设计，同时提供**暗色/亮色主题切换**与**关键浮层/菜单/子菜单的真实交互演示**（点击、悬停、级联子菜单展开、⌘K 切换、标签切换等）：

| 画板编号 | 画板名称 | 必须呈现的关键模块与交互细节 |
| :---: | :--- | :--- |
| **01** | **Coding 主工作区（多窗格协同会话视图）** | 顶栏融合标签条（窗口安全区 + 上限 `12rem` 的会话标签 + 紧贴末标签、带未打开圆点的 `+` + 右侧「经典/重制切换」与账户入口，无副标题）；`+` 菜单一层三段：内建视图、未打开的 Things、`New…`。<br>可拖拽 `Rail`：顶部 `New`、`Search` 整行；会话行尾时间前有 `Bolt` / `Lock` / `Group` 标记；底栏为彩色 Pi 标志、折叠、Inbox（蓝点）、Things 三态、Settings。收起态顶排与标签条连成一行，竖排图标分居两端。<br>对话流滚到 Composer 顶边，其上 `8 dp` 悬浮 `Subagents`、`⚡ N`（提权列表与 `Take back`）、`Share`；含排队气泡（`Edit` / `Cancel`）、请求卡片、最多 5 行的流式思考、收紧的 `AnswerFoot`；单人会话不提供 `Chat`；费用旁标注 `(sub)` / `(payg)`。<br>右侧 Changes 默认 `Uncommitted`，可切 `Branch`（最新 5 条提交 + 文件树）；Files 路径菜单可向上到 `/`；另有终端窗格。窗格间保留 `6 dp` 透光缝隙与 `6 dp` 圆角。 |
| **02** | **多层毛玻璃与级联菜单/子菜单切换交互特写** | **核心体验专项展示画板**：在丰富内容背景之上叠加展示打开的右键上下文菜单（`6 dp` 圆角、`1px divider_color` 内描边、`8 dp` 实时毛玻璃、顶部内嵌 `4 dp` 搜索过滤框、分组分割线、快捷键提示、`rgba(overlay_tint, 0.12)` 透光流光悬停项）及其展开的**二级子菜单**（`Split Pane ▸` / `Switch Theme ▸` / `Move to ▸`），支持真实交互体验：切换父菜单项时子菜单触发 `100 ms` `0.95 -> 1.0` 微缩放入场、内置 `8 dp` 容差安全瞄准三角与 `200 ms` 保护机制（可切换显示安全三角可视化示意）、以及配套的下拉选择器弹层 (`120 ms` 箭头旋转) 与亮色主题 (`backdrop_lift = 0.4`) 毛玻璃对比。背景中的收起态 Rail 与标签栏须与画板 01 一致。 |
| **03** | **统一搜索与 ⌘K 命令面板（含跨会话消息检索）** | 侧栏 `Search` 与 ⌘K 为同一面板：全屏 `35%` 暗幕 + 顶部偏上居中 `560 dp` 宽、`10 dp` 圆角毛玻璃主卡片；支持多级页面 Chip 面包屑栈（如 `[Search messages ×]` / `[Change model ×]`）、输入即时高亮匹配、命令优先级排序（`New session`、`Switch session…`、`Change model…`、`Thinking level…`、`Open inbox`、`Show/Hide things`、`New project…`）、行尾快捷键键帽 (`Kbd`) 与行尾 `⋯`（修改快捷键入口），并展示跨会话消息命中摘要卡片。 |
| **04** | **Inbox 收件箱双栏审批中心** | 副标题 `Requests from your agents`。左侧 `Waiting for me`（数字徽标）与 `History`；右侧详情依次为来源行（类型图标、发起者、时间、`Open in session`）、请求内容、状态、表单。三类样本：普通问答、权限请求、**临时提权**（位置、`Ends` 期限、`Approve` / `Decline`）。结束后显示 `Approved` / `Resolved` / `Answered`（绿色）或 `Declined` / `Expired`（中性）。每次操作都有 5 秒 Undo。同一请求在对话内以卡片呈现，表单与芯片一致。 |
| **05** | **新建会话 / 项目启动页 & Home 启动器** | 展示对齐式 `Start Composer` 启动态（居中黄金列宽，顶部设备与目录选择，输入不存在的目录时提供 `Create …`，模型/思考等级与附件暂存区，首条消息发送后立刻转入会话页）；同时提供切换查看 **Home 首页启动器**（Welcome Hero、`Coding` / `Craft an app` 应用卡片、Global Thing 方格状态总览、常驻的 `Show me around`、名为 `Radius` 的 `Connection` 与 `Models`，以及浏览器登录等待态的可点击地址）。引导卡片垂直居中，`Back / Next` 高度固定。 |
| **06** | **全局分栏设置中心 / 账户快捷键模态窗 / 插件中心** | 展示高可读性设置中心（`80%` 不透明度毛玻璃卡片、`10 dp` 圆角），左侧分组导航 + 右侧标准化复选框表单（项目与会话设置同一版面、Model Providers、MCP Servers、Skills / AGENTS.md / Prompt Templates、Coding / Context / Model tools，枚举值用 `PickRow`）。可切换：**Your Settings**（Profile / Preferences / Keyboard shortcuts / **Sign in another device** / Sign-ins，统一 `RowList` 行）、**Share**（角色、`Admin · elevated` 与 `Take back`、Agent 网络提示、已用尽的邀请链接与 `Revoke`）、**Plugins**（无 `‹ Home`，更新集中在 `Add and update`，Apply / Restart 提示条）。 |
| **07** | **协作内容视图与 6 标签会话调试器** | 展示在多窗格会话标签内无缝打开的协作内容视图：实时协同 Markdown 文档（阅读/编辑切换 + 选中文字行内评论流）、多人向量白板 (`Canvas` 工具条与实时协作光标)、版本化沙箱 `HTML Widget`（版本步进器），这三类视图标注「经典 WebView」；以及原生的 6 标签 `Session Info` 开发者调试面板（`Overview` / `Trace` / `Prompt` / `Context` / `Tasks` / `Data`）。 |

---

## 3. 设计交付与交互评审维度

最终设计稿将被用于横向视觉与交互质量对比，重点评估以下维度：
1. **三层半透明与毛玻璃质感还原度**：能否清晰区分系统透光骨架、实心内容舱与实时毛玻璃浮层；暗色与亮色双主题下是否均干净通透、无脏边无灰雾。
2. **菜单与浮层切换微交互品质**：右键菜单、多级子菜单、下拉菜单、⌘K 命令面板的展开锚点、微缩放时长 (`100 ms`)、悬停透光流光 (`0.12` Alpha)、安全三角容错及视觉层级 (`layer_index`) 是否真实可体验、细节克制高级。
3. **信息密度与桌面生产力效率**：`10 dp` UI 主体字号与 `12 dp` 正文字号下的排版节奏、对齐精度、留白克制度，是否真正像一款顶级的原生工程师生产力桌面工具，而非臃肿的普通 Web 管理后台。
4. **上游全功能覆盖度**：是否完整容纳上游 `v1.11.0` 的全部关键视图与特性（悬浮 Dock、排队消息、临时提权、`Uncommitted / Branch`、`Sign in another device`、Agent 网络提示等），并为「经典 / 重制」双模切换留出自然直观的入口。
5. **中文术语**：对齐上游 `translations` 审校稿，`Agent` 与 `Context` 保留英文，不写「智能体」。
