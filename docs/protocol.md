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
{ "kind": "hello", "v": 1, "p4": "1.10.x", "piName": "My Pi", "rootWorkspace": "ws_..." }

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
| `inbox.list`（扩展） | `{}` | 在 Phase 1 基础上可选附带 `history: Array<{ id, sessionId, sessionTitle, kind, title, decision: "approved"\|"rejected", resolvedAt }>` | `upsert_inbox`, `remove_inbox`, `upsert_history` |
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
