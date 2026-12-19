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
| `ticket` | `{ url: string }` | 响应宿主的票据请求，返回带单次 `?pi-roam-token=` 的 `/x/clickpm.odin/stream` 完整地址 |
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

---

## 2. 数据流平面 (`/x/clickpm.odin/stream`)

- **鉴权方式**：单次 URL 查询参数 `?pi-roam-token=<token>`（有效期 60 秒，单次握手即销毁，生命周期绑定当前用户的 `signIn`）。
- **保活与帧上限**：遵循 Chord `Http.sockets` 规范（15 秒空闲自动 Ping，单帧最大 `1 MiB`）。
- **编码格式**：UTF-8 编码的紧凑 JSON 文本帧（后续大吞吐终端字节流可扩展二进制帧，`pi_odin_view_transport_recv` 的 `is_text` 参数已预留区分）。

### 2.1 服务端 → Odin 帧 (`Server -> Odin`)

```jsonc
// 1. 握手首帧（连接建立后立即下发；Odin 校验 v == 1 且 p4 版本兼容，否则通知宿主退回经典模式）
{ "kind": "hello", "v": 1, "p4": "1.10.x" }

// 2. 订阅初始全量快照
{ "kind": "snap", "subId": "s1", "topic": "sessions.list", "data": { "rows": [] } }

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
