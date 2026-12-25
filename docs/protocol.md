# 双平面通信协议规范 (`v1`)

`pi-roam-odin` 将通信拆分为两个职责正交的通道：

1. **窗口内控制平面 (In-Window Control Plane)**：同一宿主窗口内「原生外壳 ↔ 隐藏经典页探针 (`clickpm.odin/web.tsx`)」之间的本地进程间消息，负责票据申请、路由锁步、安全区度量、标题栏命中镜像与无闪烁切换握手。
2. **数据流平面 (Stream Data Plane)**：「原生外壳持有的 WebSocket ↔ `clickpm.odin/server.ts` (`/x/clickpm.odin/stream`)」之间的实时状态与指令通道，负责向 Odin 引擎推送扁平化的会话、对话流增量、文件与终端状态。

---

## 1. 窗口内控制平面

### 1.1 传输载体与防冲突封装

| 方向 | macOS (`WKWebView`) | Windows (`CoreWebView2`) |
| :--- | :--- | :--- |
| **探针 → 宿主** | `window.webkit.messageHandlers.piOdin.postMessage(msg)` | `window.chrome.webview.postMessage({ ch: "pi-odin", ...msg })` |
| **宿主 → 探针** | `window.dispatchEvent(new CustomEvent("pi-odin", { detail: msg }))` | `PostWebMessageAsJson` 注入并派发 `CustomEvent("pi-odin")` |

> **上游兼容说明**：Windows 端信封固定使用 `{ "ch": "pi-odin", "type": "..." }`，故意不包含 `kind` 与 `version` 字段；上游 `Pi.Core/HostBridge.cs` 的 `PageReading` 解析器遇到无 `kind`/`version` 的消息会静默忽略，实现零冲突共用 `WebMessageReceived`。

### 1.2 探针 → 宿主消息 (`Page -> Host`)

| `type` | 载荷字段 | 触发时机与语义 |
| :--- | :--- | :--- |
| `live` | `{}` | 探针在经典页挂载完成，通知宿主当前 Pi 已安装并启用 `clickpm.odin` 插件 |
| `route` | `{ entry: string }` | 初始挂载及浏览器导航接口 (Navigation API) `currententrychange` 触发时上报当前路径 (`pathname + search + hash`) |
| `areas` | `{ insets: [t,r,b,l], titlebar: [x,y,w,h], dpr: number }` | `:root` 上的 `--safe-area-inset-*`、`--titlebar-area-*` 或像素比变化时上报（单位均为网页布局视口 CSS 像素） |
| `theme` | `{ resolved: "light" \| "dark" }` | 网页主题变化时同步给 Odin 渲染器 |
| `ticket` | `{ url: string }` | 响应宿主的票据请求，返回带单次 `?pi-roam-token=` 的 `/x/clickpm.odin/stream` 完整 `ws://` / `wss://` 地址（由探针按 `window.location.origin` 解析；宿主亦兼容相对路径兜底） |
| `toggle` | `{}` | 用户点击网页标题栏 `TitleBarItem` 切换按钮或触发 `ToggleEngine` 快捷键 (`F5` / `⌥⌘G`) |
| `painted` | `{}` | 响应宿主 `reveal` 指令，在连续两次 `requestAnimationFrame` 完成后回传，通知宿主可安全隐藏 Odin 图层 |

### 1.3 宿主 → 探针消息 (`Host -> Page`)

| `type` | 载荷字段 | 语义 |
| :--- | :--- | :--- |
| `engine` | `{ remastered: boolean }` | 切换探针状态；为 `true` 时探针挂载顶层透明标题栏 `--app-region` 命中镜像 |
| `navigate` | `{ entry: string, replace?: boolean }` | Odin 侧发起路由跳转，探针调用 `/v1/web` 的 `navigate(entry)` 或 `replaceAddress(entry)` |
| `mirror` | `{ titlebarHeight: number, rects: Array<{x,y,w,h}> }` | 更新标题栏内 Odin 交互控件矩形列表（CSS 像素），驱动 `--app-region: no-drag` 子节点更新 |
| `ticket` | `{}` | 请求签发一张新的单次数据流 WebSocket 票据（首次连接或断线重连时发送） |
| `reveal` | `{}` | 切回经典模式第一阶段：要求刚恢复可见的网页等待两帧绘制完成后回传 `painted` |

### 1.4 宿主 ↔ Odin C ABI 控制面信封 (`pi_odin_view_page_message` / `host.page_send`)

为保持 `odin/abi/pi_odin.h` (`v1`) 二进制布局冻结稳定，宿主与 Odin 之间通过 `pi_odin_view_page_message` 与 `host.page_send` 复用的 JSON 信封遵循以下约定：

- **宿主 → Odin (`pi_odin_view_page_message`)**：
  - 原样透传探针发来的 `live`、`route`、`areas`、`theme`、`painted` 消息；
  - 附加宿主初始上下文帧：`{ "type": "host", "platform": "windows" | "macos", "dark": boolean, "backdrop": "mica" | "acrylic" | "vibrancy" | "none" }`（在视图创建及系统外观变化时下发）。
- **Odin → 宿主 (`host.page_send`)**：宿主按 `type` 分流处理：
  - `{ "type": "navigate", "entry": string, "replace"?: boolean }`：转发给隐藏经典页探针执行导航；
  - `{ "type": "toggle" }`：宿主本地拦截，触发两阶段无闪烁切回经典模式（不转发给探针）；
  - `{ "type": "fallback", "reason": string }`：宿主本地拦截，记录诊断日志并锁定退回经典模式；
  - `{ "type": "backdrop", "material": "mica" | "acrylic" | "vibrancy" | "none" }`：宿主本地拦截并切换 L1 系统透光背板材质；
  - `{ "type": "theme", "dark": boolean }`：宿主本地拦截并同步原生窗口暗/亮外观（联动 WinUI `RequestedTheme`/标题栏三键前景色与 macOS `NSAppearance`/Vibrancy 材质）；
  - `{ "type": "modal", "open": boolean }`：宿主本地拦截，在 `⌘K` / 设置中心 / 账户弹窗打开期间压暗并拦截原生工具栏点击，关闭或切回经典模式时恢复；
  - `{ "type": "wakeup", "delayMs": number }`：宿主本地拦截并在 UI 线程注册单次定时器，到期调用 `pi_odin_view_frame`（用于二级/三级菜单 `200 ms` 安全三角定时唤醒，避免持续空转 VSync）。

### 1.5 语义无障碍快照与晚注入约定 (`pi_odin_view_a11y_snapshot` / `pi-odin-ready`)

- **无障碍快照 JSON 规范**：`pi_odin_view_a11y_snapshot` 输出 UTF-8 编码 JSON：
  ```jsonc
  {
    "version": 1,
    "nodes": [
      {
        "id": 11, "parent": 10, "role": "button", "name": "Classic / 经典",
        "value": "", "rect": [1180.5, 8.0, 112.0, 28.0],
        "enabled": true, "focused": false, "selected": false, "expanded": false
      }
    ]
  }
  ```
  其中 `role` 取 `"group" | "button" | "textInput" | "list" | "listItem" | "staticText" | "window" | "menu" | "menuItem" | "dialog"`，`pi_odin_view_a11y_action` 中 `action = 1` 表示按压/激活（Press/Invoke）。
- **晚注入唤醒事件**：双端宿主向已加载文档补注入 `window.__piOdinHost` 时统一在 `window` 上派发 `pi-odin-ready` 事件。

---

## 2. 数据流平面 (`/x/clickpm.odin/stream`)

- **鉴权方式**：单次 URL 查询参数 `?pi-roam-token=<token>`（有效期 60 秒，单次握手即销毁，生命周期绑定当前用户的 `signIn`）。
- **保活与帧上限**：遵循 Chord `Http.sockets` 规范（15 秒空闲自动 Ping，单帧最大 `1 MiB`）。
- **编码格式**：UTF-8 编码的紧凑 JSON 文本帧（后续大吞吐终端字节流可扩展二进制帧，`pi_odin_view_transport_recv` 的 `is_text` 参数已预留区分）。

### 2.1 服务端 → Odin 帧 (`Server -> Odin`)

```jsonc
// 1. 握手首帧（连接建立后立即下发；Odin 校验 v == 1 且 p4 版本兼容，否则发送 fallback 通知宿主退回经典模式）
// `p4` 是插件构建时面向的上游版本范围（常量），不是测得的运行版本：上游没有公开的版本读取方式。
// `userName` 是当前登录的人的名字，拿不到时省略
{ "kind": "hello", "v": 1, "p4": "1.11.x", "piName": "My Pi", "rootWorkspace": "ws_...", "userName": "Ann" }

// 2. 订阅初始全量快照
{ "kind": "snap", "subId": "s1", "topic": "sessions.list", "data": { "projects": [], "rows": [] } }

// 3. 增量变更与流式文本追加（避免每个流式词元全量重传整条消息）
{ "kind": "ops", "subId": "s2", "ops": [
  { "op": "append_text", "entryId": "msg_01...", "delta": "Hello" }
]}

// 4. 方法调用返回与结构化错误
{ "kind": "result", "callId": "c1", "data": { "ok": true } }
{ "kind": "error", "callId": "c1", "code": "forbidden", "message": "..." }
```

### 2.2 Odin → 服务端帧 (`Odin -> Server`)

```jsonc
// 1. 订阅与取消订阅指定工作区/会话主题
{ "kind": "sub", "subId": "s1", "topic": "sessions.list", "params": { "workspace": "root" } }
{ "kind": "sub", "subId": "s2", "topic": "transcript.entries", "params": { "session": "ses_01..." } }
{ "kind": "unsub", "subId": "s2" }

// 2. 动作调用（发送提示词、停止生成、新建会话等，服务端均以 ctx.principal 当前用户权限执行）
{ "kind": "call", "callId": "c1", "method": "transcript.send", "params": {
  "session": "ses_01...",
  "text": "Explain this module"
}}
```

### 2.3 Phase 1–3 冻结主题快照与方法 Schema (`v1`)

| 主题 (`topic`) | 订阅参数 (`params`) | `snap.data` 结构 | 支持的 `ops` 操作 |
| :--- | :--- | :--- | :--- |
| `sessions.list` | `{ workspace?: string }` | `{ projects: Array<{ id, name, archived? }>, rows: Array<{ id, title, projectId?, projectName?, pinned?, archived?, run: "idle"\|"busy"\|"failed"\|"stopped", unread?, updatedAt, mainConversation? }> }` | `upsert_session`, `remove_session`, `upsert_project`, `remove_project` |
| `transcript.entries` | `{ session: string, conversation?: string }` | `{ session, conversation, run, entries: Array<{ id, role: "user"\|"assistant"\|"tool"\|"system", text, thinking?, toolName?, toolStatus?, createdAt }> }` | `append_text`, `append_thinking`, `upsert_entry`, `set_run` |
| `inbox.list` | `{}` | `{ waiting: Array<{ id, sessionId, sessionTitle, kind, title, summary?, createdAt }>, unreadCount }` | `upsert_inbox`, `remove_inbox` |
| `files.tree` | `{ session: string, path?: string }` | `{ session, path, state?: "unavailable", error?, total?, entries: Array<{ name, path, kind: "file"\|"dir", size? }> }` | `replace_tree` |
| `git.status` | `{ session: string, scope?: "uncommitted" \| "branch" }` | `{ session, state?: "noRepository" \| "unavailable", reason?: "noFolder", error?, branch?, baseBranch?, changedFiles: Array<{ path, status, additions?, deletions?, binary? }>, folders?: Array<{ path, files }>, cut?: boolean }` | `replace_git` |
| `terminals.list` | `{ session: string }` | `{ session, state?: "unavailable", rows: Array<{ id, title, running }> }` | `upsert_terminal`, `remove_terminal`, `replace_terminals` |
| `settings.overview` | `{}` | `{ pluginsCount?, pendingApply?, things: Array<{ id, kind, title, enabled? }> }` | `replace_settings` |

**动作方法 (`call.method`)**：
- `transcript.send`: `{ session: string, text: string, mode?: "steer" | "follow-up" | "chat" }` -> `{ ok: true }`
- `transcript.stop`: `{ session: string }` -> `{ ok: true }`
- `sessions.create`: `{ projectId?: string, title?: string, text?: string }` -> `{ id: string, route: string }`
- `sessions.pin`: `{ session: string, pinned: boolean }` -> `{ ok: true }`
- `sessions.archive`: `{ session: string, archived: boolean }` -> `{ ok: true }`
- `inbox.respond`: `{ id: string, decision: "approve" | "reject", note?: string }` -> `{ ok: true }`（`approve` 仅支持 `pi.things.question`：有选项时 `note` 必须与某一项完全一致，无选项时 `note.trim()` 非空且长度 1–4000，原样发送 `{ text: note }`；其余请求类型的 `approve` 返回 `unavailable`，需在经典模式处理。`reject` 对所有请求类型可用，`note` 可选）

### 2.4 Phase 3 全量 7 画板扩展主题与方法 (`v1` 向后兼容扩展)

| 主题 (`topic`) | 订阅参数 (`params`) | `snap.data` 结构 | 支持的 `ops` 操作 |
| :--- | :--- | :--- | :--- |
| `inbox.list`（扩展） | `{}` | 在 Phase 1 基础上可选附带 `history: Array<{ id, sessionId, sessionTitle, kind, title, decision?: "approved"\|"rejected", resolvedAt }>` | `upsert_inbox`, `remove_inbox`, `upsert_history` |
| `git.diff` | `{ session: string, path?: string, commit?: string, scope?: "uncommitted" \| "branch" }` | `{ session, state?: "noRepository" \| "unavailable", reason?: "noFolder", error?, path?, branch?, baseBranch?, commits: Array<{ hash, title, author?, at? }>, hunks: Array<{ header, lines: Array<{ kind: "ctx"\|"add"\|"del", oldLine?, newLine?, text }> }>, truncated?: boolean }` | `replace_diff` |
| `session.info` | `{ session: string }` | `{ session, state?: "unavailable", overview: { model?, thinking?, tokensUsed?, tokensLimit?, costUsd?, workingDir?, branch? }, trace: Array<{ id, step, ms, status }>, prompt?: string, tasks: Array<{ id, title, status }> }` | `replace_session_info` |
| `home.overview` | `{}` | `{ piName, apps: Array<{ id, title, description, route }>, globalThingsState?: "unavailable", globalThings: Array<{ id, kind, title, status? }> }` | `replace_home` |
| `settings.overview`（扩展） | `{}` | 在 Phase 1 基础上可选附带 `plugins: Array<{ id, title, source: "yours"\|"builtin", enabled, pending?, state?, locked?, errors? }>`, `providers: Array<{ id, name, connected, status?: "signedIn"\|"signInAgain", modelsCount? }>` | `replace_settings` |
| `preferences` | `{}` | `{ language: string \| null }` | `replace_preferences` |

**Phase 3 / S2-B 扩展字段与上游来源**：
- **`git.status` / `git.diff` 的 `scope`**（上游 `@earendil-works/pi-roam/v1/vcs` 的 `Vcs.stack` → `Stack.revisions`）：
  - `scope?: "uncommitted" | "branch"`。缺省与 `"branch"` 保持现有行为（取整段 `revisions`）；`"uncommitted"` 只取 `revisions` 中 `kind: "working"` 的一项（`from` 与 `to` 均为该项），没有该项时返回空列表且不回退到分支范围。`git.diff` 同时带 `commit` 时以 `commit` 为准；未带 `path` 时自动选中的文件按同一范围读取。
- **`git.status` / `git.diff` 的 `state`、`reason`、`error`、`folders`、`cut`、`truncated`**（上游 `Vcs.stack` → `StackRead`、`Vcs.files` → `ChangedFiles`、`Vcs.patch` → `FilePatch`）：
  - `state?: "noRepository" | "unavailable"`：正常仓库省略该字段；目录不在仓库内（`StackRead.kind === "none"`）时为 `"noRepository"`；VCS 不可用、无权限、无工作位置或机器离线时为 `"unavailable"`。
  - `reason?: "noFolder"`：仅在会话确实没有工作位置时随 `state: "unavailable"` 带上；机器离线或权限不足时省略 `reason` 并原样附带 `error?: string`。
  - `git.status` 的 `folders?: Array<{ path: string, files: number }>` 来自 `ChangedFiles.folders`（`NewFolder`，单个新建目录含 100+ 新增文件时合并为一项），`cut?: boolean` 来自 `ChangedFiles.cut`。
  - `git.diff` 的 `truncated?: boolean` 在上游 `FilePatch.cut === true`、插件字节上限（`512 KiB`）或 hunk 行数上限（`4000` 行）触发时置为 `true`。
  - `replace_git` 同步携带 `state`、`reason`、`error`、`folders`、`cut`；`replace_diff` 同步携带 `state`、`reason`、`error`、`truncated`。
- **`settings.overview` 的 `providers` 省略与 `providers[].status`**（上游 `@earendil-works/pi-roam/v1/providers` 的 `ModelProvider.info.status`，通过 `@earendil-works/pi-roam/v1/server` 的 `thingAs` 以当前用户身份持有）：
  - 无法读取 `ManagedThingsList`（无权限或不可用）时省略 `providers` 字段（不发空数组）；有读取权限且确实没有配置 Provider 时下发 `providers: []`。
  - `status?: "signedIn" | "signInAgain"`，`connected` 等于 `status === "signedIn"`。无读取权限、kind 未安装或不可读取时省略 `status`（`connected` 为 `false`），不猜测登录状态。
- **`settings.overview` 的 `plugins` 省略、`state` 与 `locked`**（上游 `@earendil-works/pi-roam/v1/control` 的 `ControlPlugins`、`PluginEntry`、`PluginEntryState` 与 `@earendil-works/pi-roam/v1` 的 `PluginSwitch`）：
  - 非所有者无权访问 `ControlPlugins` 时省略 `plugins` 字段；所有者确实没有插件时下发 `plugins: []`。
  - `plugins[].state?: "refused" | "refused_running" | "shadowed" | "off" | "off_pending" | "on_pending" | "needs_install" | "failed" | "changed" | "loaded"`：透传上游 `PluginEntry.state.kind`，用于精确区分待启用（`on_pending`）、待停用（`off_pending`）、已变更（`changed`）与失败等状态。
  - `plugins[].locked?: boolean`：当 `PluginEntry.switch` 为 `null`、`required` 或 `locked`（不能由开关直接切换）时置为 `true`，可自由切换（`switch.kind === "free"`）时省略。
- **`home.overview` 的 `globalThingsState`**（上游 `ThingsList` / `ManagedThingsList`）：
  - `globalThingsState?: "unavailable"`：当当前用户对根工作区的 `ThingsList` 与 `ManagedThingsList` 均无读取权限或不可用时带上；可正常读取时省略。`replace_home` 同步携带该字段。
- **`session.info` 的 `state` 与 `trace[].ms`**（上游 `AgentKind` 与 `AgentConversation`）：
  - `state?: "unavailable"`：当当前用户对会话的 `AgentKind` 与 `AgentConversation` 均无读取权限或不可用时带上；可正常读取时省略。`replace_session_info` 同步携带该字段。
  - `trace[].ms` 为 `0` 表示上游条目没有耗时数据，界面不显示 `0 ms`。
- **`preferences` 与 `preferences.set_language`**（上游 `@earendil-works/pi-roam/v1/preferences` 的 `MyPreferences`，键 `pi.chrome.language`，以当前用户身份访问）：
  - `snap.data` 与 `replace_preferences` 为 `{ language: string | null }`（`null` 表示跟随系统，其他语言标签原样下发）。若 `current.version === 0`（偏好未注册），订阅与写入均返回 `error`（`code: "unavailable"`），不当成跟随系统。
- **`files.tree` 的 `state`、`error`、`total` 与目录刷新**（上游 `@earendil-works/pi-roam/v1/files` 的 `FolderListing`、`FolderRead`、`ReadFailure` 与 `FolderListing.refresh`）：
  - `state?: "unavailable"`：会话无工作位置、无权读取、机器离线或 `FolderListing.status` 为 `failed` 时带上；正常目录省略该字段。
  - `error?: string`：读取失败时原样附带上游 `ReadFailure.details`（或拒绝错误原文），界面不翻译。
  - `total?: number`：来自 `FolderRead`（`kind: "read"`）的 `count`；上游默认返回首页条目，当 `total > entries.length` 时界面说明未显示的剩余条目数。
  - 首次读取尚未完成（`status.kind === "reading"`）时不发首个 `snap`，等待读取完成/失败或取消订阅/断线结束等待；后续重读期间保留上一次的 `state`、`error` 与 `total`。新订阅打开时若上游 `FolderListing.status` 已处于 `read` 或 `failed`（缓存结果），插件调用一次 `FolderListing.refresh({})` 触发重读；首个 `snap` 之后 `entries` 或 `status` 变化均通过 `replace_tree`（同步 `path`、`state`、`error`、`total`、`entries`）推送。
- **`terminals.list` 的 `state` 与 `replace_terminals`**（上游 `@earendil-works/pi-roam/v1/environments` 的 `Machines` 与 `@earendil-works/pi-roam/v1/server/environments` 的 `reachMachine`）：
  - `state?: "unavailable"`：无可用机器或所有可用机器均无法连接时带上；至少一台机器可达且返回空列表时省略该字段。
  - 当可用状态在订阅期间变化时，通过 `replace_terminals`（携带 `state?` 与 `rows`）同步；状态未变时继续发 `upsert_terminal` / `remove_terminal`。
- **`files.read` 的 `tooLarge` 与 `truncated`**（上游 `@earendil-works/pi-roam/v1/files` 的 `Files.read` → `FileContent`、`FILES_TEXT_MAX`）：
  - `tooLarge?: boolean`：当上游返回 `{ kind: "download", size }` 且 `size > FILES_TEXT_MAX`（`1 MiB`）时置为 `true` 且不带 `binary`；当 `size <= FILES_TEXT_MAX` 或文本含 NUL 字节时按二进制返回 `binary: true`。
  - `truncated?: boolean`：文本内容触发插件 `512 KiB`（或 JSON 帧上限）截断时置为 `true`，未截断时省略。

**Phase 3 扩展动作方法 (`call.method`)**：
- `files.read`: `{ session: string, path: string }` -> `{ path: string, content: string, language?: string, binary?: boolean, tooLarge?: boolean, size?: number, truncated?: boolean }`
- `terminals.create`: `{ session: string, title?: string }` -> `{ id: string, title: string }`
- `terminals.close`: `{ session: string, terminal: string }` -> `{ ok: true }`
- `inbox.undo`（**已弃用**）: `{ id: string }` -> 始终返回 `error`（`code: "unavailable"`）。上游 `Request` 结算后不可撤回，保留方法名与参数校验仅用于向旧客户端返回明确错误
- `settings.toggle_plugin`: `{ id: string, enabled: boolean }` -> `{ ok: true, pendingApply?: number }`（被拒绝时根据上游 `SwitchRefusal` 返回详细原因，包含 `also` 需同时切换的插件名或 `blocked` 的阻挡插件与链路，不自动连带切换）
- `settings.apply_plugins`: `{}` -> `{ ok: true, restartNeeded?: true }`（读取上游 `ControlPlugins.lastApply` 中对应 `seq` 的 `ApplyRecord` 并按 `recordFailed` 判定：步骤停止或任意宿主/插件失败时返回 `error`，仅在成功时返回 `result`；记录在 5 秒内没有送达时同样返回 `error`（`unavailable`），说明结果未知；`record.restartNeeded.length > 0` 时附带 `restartNeeded: true`）
- `preferences.set_language`: `{ language: "zh-Hans" | "en" | null }` -> `{ ok: true }`（其余值返回 `invalid_params`；写入使用刚读到的 `current.version`，`version === 0` 返回 `unavailable`）

### 2.5 S3 扩展：模型、排队、提问与会话操作 (`v1` 向后兼容扩展)

只加可选字段、新主题与新方法，旧客户端不受影响。所有方法都以 `ctx.principal` 的权限执行，拒绝原因原样放进 `error.message`。

| 主题 (`topic`) | 订阅参数 (`params`) | `snap.data` 结构 | 支持的 `ops` 操作 |
| :--- | :--- | :--- | :--- |
| `models.list` | `{ session: string }` | `{ session, state?: "unavailable", error?, partial?: true, current: { provider, model, thinking } \| null, canSet: boolean, providers: Array<{ provider, name, providerName, models: Array<{ model, name, reasoning, contextWindow }> }> }` | `replace_models` |
| `transcript.entries`（扩展） | 不变 | 增加 `queue?: Array<{ item, mode: "steer"\|"follow-up", text, author?, mine }>`、`runError?: { reason, detail? }`；用户条目增加 `author?` | `set_queue`；`set_run` 可带 `runError` |
| `inbox.list`（扩展） | 不变 | `waiting[]` 增加 `why?`、`asker?`、`question?`、`choices?: string[]`、`expiresAt?`、`canAnswer?`、`anchor?: { session, conversation, entryId? }`；`history[]` 增加 `outcome?: "resolved"\|"declined"\|"expired"\|"closed"`、`closedWhy?: "withdrawn"\|"asker-gone"\|"place-gone"`、`why?`、`asker?`、`by?`、`answer?`、`anchor?`，`decision` 改为可省略 | 不变 |
| `session.info`（扩展） | 不变 | `overview` 增加 `contextTokens?`、`billing?: "subscription"\|"api-key"` | 不变 |

**动作方法 (`call.method`)**：
- `transcript.withdraw`: `{ session: string, item: number }` -> `{ result: "withdrawn" | "gone", text?: string }`
- `transcript.stop`（扩展结果）: 参数不变 -> `{ ok: true, returned?: string[], stopError?: string }`
- `session.set_model`: `{ session: string, provider: string, model: string, thinking: "off"|"minimal"|"low"|"medium"|"high"|"xhigh"|"max" }` -> `{ ok: true }`
- `session.compact`: `{ session: string, instructions?: string }` -> `{ ok: true }`
- `sessions.rename`: `{ session: string, title: string }` -> `{ ok: true }`

**字段与上游来源**：
- **`models.list`**（上游 `@earendil-works/pi-roam/v1/providers` 的 `SessionModels { workspace: session, agents: "own" }`、`@earendil-works/pi-roam/v1/sessions` 的 `ConversationChoice` 与 `AgentKind`）：
  - `current` 是主对话当前的选择（`ConversationChoice.model`），没有选择时为 `null`。`provider` 是 Provider 的 thing id，不是厂商名；`thinking` 原样来自上游，模型不支持时由上游在运行时收窄。
  - `canSet`：当前用户在该会话的 `AgentKind` 上有 `configure` 权限时为 `true`。为 `false` 时列表仍可查看。
  - `providers` 的行只有服务端能读（`SessionModels` 的 `worker` 权限）。插件先以当前用户身份持有同一个 `SessionModels`，被拒绝时返回 `state: "unavailable"` 与 `error`，不读取服务端的行。
  - `partial: true`：上游还没读完全部 Provider（`complete` 为 `false`）。插件最多等 5 秒再发首个 `snap`，之后读完时用 `replace_models` 补齐。界面不能把 `partial` 的空列表说成"没有模型"。
  - Provider 增减与当前选择的变化会推送。单个 Provider 的模型目录变化上游不通知，重新订阅即可取到最新值。
- **`transcript.entries` 的 `queue`**（上游 `ConversationView.docs["pi.inbox"].items`）：
  - 排队的消息还不是对话条目，没有时间，也可能被撤回，因此单独放一个列表，不混进 `entries`。列表有变化时用 `set_queue` 整体替换；`queue` 缺省等于空列表。
  - 只含人和 Agent 等待送达的输入。上游内部写入（`mode: "write"`）、请求的回复与状态通知不包含在内。
  - `item` 是上游的排队编号，供 `transcript.withdraw` 使用；`mine` 表示由当前用户发送，只有自己的消息能撤回。
- **`author`**（上游 `inputAuthor(entry)`、`ChatData.author`）：发送者的显示名，拿不到时省略。
- **`runError`**（上游 `docs["pi.live"].runFailure`）：`run` 为 `failed` 时带上，`reason` 与 `detail` 原样透传，例如 `{ reason: "no_model", detail: "No model is configured" }`。`set_run` 不带 `runError` 表示清除。
- **`inbox.list` 的提问与定位**（上游 `RequestView`、`QuestionInput`）：
  - `kind` 就是上游的请求类型（`RequestView.type`），不再另加 `type`。所在位置已经在 `sessionTitle`（`RequestView.place`）。
  - `question` 与 `choices` 只在 `kind` 为 `pi.things.question` 时带上，`choices` 省略表示自由作答。其他类型不解析 `input`。
  - `anchor` 只在当前用户读得到来源对话时带上。`entryId` 与 `transcript.entries` 的条目 id 一致：优先 `tool_<toolCall>`（代码模式内部调用的 `/cN` 后缀会去掉，因为条目只有外层调用），否则为 `entry_<entry>`。
  - `history[]` 的 `decision` 只在 `resolved` 与 `declined` 时带上；过期与关闭的请求没有人作出决定，只有 `outcome`。
  - `history[]` 的 `why`、`asker`、`anchor` 与 `waiting[]` 同义。`by` 与 `answer` 按上游 `settledOf`（`src/things/use-request.ts`）的规则取自 `RequestView.outcome`：
    - `declined`：`by` 是拒绝者的显示名 `outcome.name`，上游没给就省略。
    - `resolved`：先取 `outcome.answers`，没有时取 `RequestView.answers`，去掉 `answer` 为 `null` 的。恰好一个人作答且有名字时，`by` 是其名字，`answer` 是其答复；其余情况没有 `by`，`answer` 取自 `outcome.result`。
    - `answer` 只在 `kind` 为 `pi.things.question` 且值是 `{ text: string }` 时带上，内容是 `text` 原文。其他类型的答复不解析。
    - `why` 与 `answer` 超过 1000 个 UTF-16 单元时截断并以 `…` 结尾，不切开代理对。历史最多 50 条，不截断会让单帧接近 1 MiB 的上限。
- **`session.info` 的 `contextTokens`**：上游没有公开该值。插件按经典模式页面的算法（`plugins/transcript/conversation-figures.ts` 的 `contextOf`）从已提交的条目推算，算不出时省略。这是一份复制逻辑，升级上游时要核对。
- **`session.info` 的 `billing`**（上游 `ModelProvider.info.method`）：`oauth` → `"subscription"`，`api_key` → `"api-key"`。读不到时省略。
- **`transcript.withdraw`**（上游 `AgentConversation.withdraw`）：`item` 必须是不小于 1 的安全整数，否则返回 `invalid_params`；`text` 是撤回前从队列读到的原文，便于放回输入框；`gone` 表示 Agent 已经取走，或该项不存在。撤回他人的消息返回 `forbidden`。
- **`transcript.stop` 的 `returned` 与 `stopError`**（上游 `AgentConversation.withdraw`、`abort`）：
  - 上游的 `abort` 会撤回所有人排队的消息，记在 `AgentConversation.returned` 里，由发送者的输入框取回。隐藏的经典模式输入框会取走当前用户的那些，原生界面拿不到。所以插件在 `abort` 之前，先按排队顺序用 `withdraw` 撤回调用者自己的、`text` 不为空的消息。别人的消息不处理。
  - `returned` 是撤回到的原文，按排队顺序，没有时省略。返回 `gone` 或撤回失败的不包含在内。调用者没有 `send` 权限时不撤回。
  - `stopError` 只在已经撤回了消息、随后 `abort` 失败时出现，内容是失败原因，表示运行没有停下来。此时仍以 `result` 返回，否则撤回的文字会丢失。没有撤回任何消息时，`abort` 失败照常返回 `error`。
- **`session.set_model`**（上游 `AgentKind.setModel`）：作用于主对话，主对话的选择同时是新对话的默认值。模型不在列表里时上游返回 `forbidden`。
- **`session.compact`**（上游 `AgentConversation.compact`）：压缩结束后才返回，可能要几十秒。内容太少、正在压缩或压缩失败时返回 `error`。`instructions` 长度 1–1 000 000，空白等于不带。
- **`sessions.rename`**（上游 `Workspace.setName`）：`title` 去掉首尾空白后长度 1–200，否则返回 `invalid_params`。

### 2.6 S6 扩展：用量与 Dock (`v1` 向后兼容扩展)

| 主题 (`topic`) | 订阅参数 (`params`) | `snap.data` 结构 | 支持的 `ops` 操作 |
| :--- | :--- | :--- | :--- |
| `transcript.entries`（扩展） | 不变 | 增加 `usage?: { contextTokens?: number, cacheHitRate?: number, costUsd: number }` | `set_usage`（字段 `usage`，整体替换） |
| `models.list`（扩展） | 不变 | `current` 增加 `billing?: "subscription"\|"api-key"` | 不变 |
| `session.dock` | `{ session: string }` | `{ session, subagents?: { total, running, failed, name? }, elevations?: number }` | `replace_dock`（字段与 `snap.data` 相同，整体替换） |

- **`transcript.entries` 的 `usage`**（上游 `ConversationView` 的 `entries`、`before` 与 `docs["pi.usage"]`）：
  - 用插件已经持有的那份对话视图计算，不另外读取。算法照经典模式输入框下方的数字（`plugins/transcript/conversation-figures.ts`），是复制逻辑，升级上游时要核对。
  - `contextTokens` 与 `session.info` 的同名字段算法相同，算不出时省略。
  - `cacheHitRate` 是最近一次请求的 `cacheRead / (input + cacheRead + cacheWrite)`，范围 0–1。从末尾往前找第一条分母大于 0 的 `assistant` 消息，没有时省略。
  - `costUsd` 是 `docs["pi.usage"]` 里 `models` 与 `tools` 各项 `cost.total` 之和，没有账目时为 `0`。不能用已加载的条目估算，那只是对话的一部分。
  - 只随已提交的条目与账目变化，流式输出期间不发送。视图还没读到时省略 `usage`；没有这个字段的旧插件，界面不显示这组数字。
- **`models.list` 的 `current.billing`**：与 `session.info` 的 `billing` 同义。读取它不能推迟首个 `snap`：先发列表，读到后用 `replace_models` 补上。Provider 不变时不重读，读不到时省略。
- **`session.dock`**（上游 `AgentKind` 的 `subagents` 与 `@earendil-works/pi-roam/v1` 的 `SessionElevations { workspace: session }`，都以当前用户身份读取）：
  - 单独一个主题，因为 `session.info` 太重，不能常驻订阅。
  - `subagents` 只统计未归档的子 Agent，分组规则与上游 `plugins/subagents/agents.ts` 的 `groupOf` 相同：`failed` 计入 `failed`；`busy`，以及 `idle` 且从未有过活动（`lastActivityAt === NO_TIME`，刚启动）计入 `running`；其余只计入 `total`。`total` 为 1 时带上它的 `name`。
  - `running` 从大于 0 变为 0 时，等 1.5 秒再推送，期间又有子 Agent 运行就不推送。上游界面也这样做，避免主 Agent 接着派活时闪烁。`total` 变为 0 时立即推送。
  - `elevations` 是这个会话的 Agent 当前持有管理员权限的位置数。
  - 两项各自独立：读不到哪一项就省略哪一项，不报错，也不用 `0` 代替。

### 2.7 S6 扩展：引用文件 (`v1` 向后兼容扩展)

| 位置 | 新增 |
| :--- | :--- |
| 方法 `files.search` | `{ session: string, query: string }` -> `{ files: Array<{ label, machine, path, kind: "file"\|"directory" }>, partial?: true }` |
| 方法 `transcript.send` | 参数增加 `mentions?: Array<{ at: number, label: string, machine: string, path: string }>` |
| `transcript.entries` 的条目 | `user` 条目增加 `unreadMentions?: string[]` |

- **`files.search`**（上游 `@earendil-works/pi-roam/v1/files` 的 `Files.search`）：
  - 在会话的工作目录里搜索，机器与目录用 `files.tree` 的同一个过程得出。`query` 最多 200 个 UTF-16 单元，可以为空。结果保持上游的顺序，最多 20 项。
  - `label` 是相对工作目录的路径，文件夹以 `/` 结尾；`path` 是那台机器写法的完整路径（POSIX `/…`、Windows `C:\…`），用上游的 `appendedPath` 拼接；`machine` 是机器 id。
  - `partial` 表示目录太大，结果可能有遗漏。会话没有可用的机器或目录时返回空的 `files`，不报错；其他失败照常返回 `error`。
  - 同一条连接上，新的 `files.search` 会取消还没完成的上一个，被取消的回 `error`，`code` 为 `cancelled`。客户端只认最近一次的 `callId`。
- **`transcript.send` 的 `mentions`**（上游 `AgentConversation.submit` 的 `parts` 与 `MentionPart`）：
  - `at` 是 `@` 在 `text` 里的 UTF-16 位置。每一项都要满足 `text` 从 `at` 起正好是 `@` 加 `label`，按 `at` 递增、互不重叠，最多 100 项，否则回 `invalid_params`，不发送。
  - 插件按这些位置把 `text` 切成 `parts`：普通文字原样，引用换成 `{ kind: "mention", type: "pi.files.file", subject: { machine, path }, label }`。空字符串不放进 `parts`，切出来超过 1000 段时同样回 `invalid_params`。没有 `mentions` 时与以前完全相同。
  - 类型名 `pi.files.file` 没有公开导出，直接写字符串，由 `live.test.ts` 对真实 Pi 验证；升级上游时要核对。
  - 文件内容由上游在运行时读取，插件不读。
- **`unreadMentions`**（上游 `inputMentions`，`@earendil-works/pi-roam/v1/harness`）：Agent 没能读到的引用的 `label`，即 `outcome` 为 `unavailable` 或 `failed` 的项，按出现顺序，去重。没有时省略。

### 2.8 S7 扩展：文件树与更改 (`v1` 向后兼容扩展)

| 位置 | 新增 |
| :--- | :--- |
| `files.tree` 参数 | `hidden?: boolean` |
| `files.tree` 的快照与 `replace_tree` | `home?: string`、`access?: "use"\|"read"`、`reach?: string[]`；条目增加 `link?: true` |
| 方法 `files.list` | `{ session: string, path: string, hidden?: boolean }` -> `{ path, total?: number, entries }`，`entries` 与 `files.tree` 相同 |
| 方法 `files.info` | `{ session: string, path: string }` -> `{ path: string, kind: "file"\|"dir", size?: number }` |
| `git.status` 参数 | `scope` 增加取值 `"auto"`；`commit?: string` |
| `git.status` 的快照与 `replace_git` | `rev?: number`、`scope?: "uncommitted"\|"branch"`、`commit?: string`、`machine?: string`、`root?: string`、`range?: { from: string, to: string }`、`commits?: Array<{ id, short, title, author?, at? }>`、`commitsCut?: true`；`changedFiles[]` 增加 `previous?: string` |
| 方法 `git.patch` | `{ session, machine, root, from, to, path, previous? }`（均为字符串）-> `{ text: string, cut?: true }` |

以下契约在上游 1.10.0 与 1.11.0 中完全相同。

- **`files.tree` 与 `files.list`**（上游 `FolderListing`）：
  - `files.tree` 只负责树的根目录，展开的子目录各发一次 `files.list`。上游的列表除了上传文件之外不会自己变化，所以子目录不需要订阅。
  - `hidden` 原样传给上游，缺省为 `false`。哪些名字算隐藏由上游决定，插件与界面都不另写规则。
  - 上游每页 200 项。插件用 `more` 继续取，最多 2000 项，整帧 JSON 不超过 `768 KiB`；`total` 仍是目录里的总数，界面用它说明还有多少项没显示。
  - `link: true`：上游 `kind` 为 `symlink` 的条目，`kind` 仍是 `"file"`。它指向什么由 `files.info` 回答。
  - `files.list` 读不到目录时返回 `error`，`message` 是上游 `ReadFailure.details` 或拒绝的原文。首次读取还没完成时等它完成，不返回空列表。
- **`home`、`access` 与 `reach`**（上游 `Files.home` 与 `Files.access`）：
  - `home` 是那台机器的主目录（`HomeRead.kind === "found"`），用来把路径写成 `~`。读不到时省略。
  - `reach` 只在当前用户对机器只有读权限（`FilesReach.kind === "read"`）时带上，内容是能到达的目录；有使用权限时省略，表示整台机器都能到达。
  - `access` 是当前用户对那台机器的权限，读到 `Files.access` 之后才带上。带上时 `reach` 以这一帧为准：`"use"` 没有边界，`"read"` 的边界就是 `reach`（可以是空数组）。
  - 三项都不能推迟首个 `snap`，也不能让它失败：来不及就先发列表，读到后用 `replace_tree` 补上。所以**没有 `home` 或 `access` 只表示还没读到**，客户端沿用同一个会话里上一次的值，不能当成已经清空。
- **`files.info`**（上游 `Files.info`）：`path` 是解析链接之后的完整路径。链接失效、没有权限时返回上游的 `error` 原文。
- **`git.status` 的 `scope: "auto"` 与 `commit`**（上游 `Stack.revisions`）：
  - `"auto"`：有未提交的更改时等于 `"uncommitted"`，否则等于 `"branch"`，与上游界面默认的选择相同。结果里的 `scope` 是实际使用的范围，每次重读都重新判断。
  - `commit` 是 `commits[].id`，只看这一个提交（`from` 与 `to` 都是它），优先于 `scope`。提交已经不在 `revisions` 里（例如变基之后）就忽略它，按 `"branch"` 返回。生效时结果带同名字段 `commit`，且 `scope` 为 `"branch"`。
- **`git.status` 的其余字段**：
  - `machine`、`root`、`range` 是读这份列表时用的机器、仓库根目录（`Stack.root`）与范围，客户端原样传给 `git.patch`，两边因此总是同一个仓库和同一段修改。没有可显示的范围时省略 `range`。
  - `commits` 是 `revisions` 里 `kind: "commit"` 的项，新的在前，不含工作区；`id` 是 `revision`，`short` 是短哈希，`at` 是毫秒整数。`commitsCut` 来自 `Stack.cut`。
  - `previous` 是重命名或复制之前的路径。
  - `rev` 从 1 开始，插件每重读一次加 1，并且**每次重读都推送** `replace_git`：文件内容变了而增删行数没变时，列表看不出区别，客户端靠 `rev` 知道要重读差异。重读期间又有活动时，合并成结束后的一次。
  - 整帧 JSON 超过 `768 KiB` 时从末尾去掉文件并置 `cut: true`。
- **`git.patch`**（上游 `Vcs.patch`）：
  - `text` 是上游返回的 unified diff 原文，由客户端解析。不再拆成逐行对象，每行的 JSON 开销会让大文件更早被截断。
  - `cut: true`：上游已截断（`PATCH_MAX`，`1 MiB`），或编码后超过 `768 KiB` 由插件在行尾截断。
  - 重命名与复制的文件必须带 `previous`。不带时 git 只看到新路径，会把整个文件当成新增。
  - 客户端同时最多发 4 个，与上游界面相同。
- **`git.diff`**：保留给旧客户端，不再扩展，重制版从 S7-B 起不再订阅。它不带 `previous`，重命名的文件会显示成整份新增。
