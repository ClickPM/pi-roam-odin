# Pi Roam Remastered 系统架构设计规范

本文档定义 `pi-roam-odin` 的最终定稿架构。方案经过上游 `earendil-works/pi` 源码逐行核对与 Oh My Pi (`omp`) `Claude Opus 5.5 (xhigh)` 深度审计收敛，严格满足两大硬性约束：

1. **100% 零分叉 (Zero-Fork) 纯导入**：`vendor/pi` 保持只读子模块状态，不修改任何字节。
2. **保留官方 Swift 与 WinUI 3 外壳并支持同窗瞬时双模切换**：在同一窗口内实现 Odin 原生用户界面 (User Interface, UI)（「重制模式」）与官方经典网页视图 (WebView)（「经典模式」）的无闪烁锁步切换。

---

## 1. 三端零分叉导入机制

### 1.1 服务端与前端桥接插件 (`plugin/` -> `clickpm.odin`)

- **命名与清单规范**：插件标识符采用带命名空间的点分名称 `clickpm.odin`（NPM 包名 `@clickpm/pi-odin`），规避连字符在工具命名映射中的告警，并通过 `pi-roam plugin check` 的全部校验项（必填 `version`、`title`、`description`、`README.md` 首行 `# <title>`、`"type": "module"`，且不在 `dependencies` 中重复声明任何宿主包）。
- **内置契约内联机制**：`@earendil-works/pi-roam` 在 `package.json` 的 `exports` 中公开导出了 `./v1/*`、`./v1/server/*` 与 `./v1/web/*`。Chord 插件构建器在打包时直接从**当前运行中 Pi 的源码目录 (`REAL_ROOT`)** 内联对应契约定义。
- **版本偏移保护**：`peerDependencies` 锁定 `>=1.10.0 <1.12.0`（同步兼容 macOS 正式版 `1.10.0` 运行时与 `v1.11.0`）；数据流握手首帧携带服务端版本范围，若检测到不兼容演进，外壳自动锁定在经典模式，绝不静默崩溃。
- **普通浏览器零副作用**：`web.tsx` 启动时检测 `window.__piOdinHost`。在普通浏览器标签页中直接返回，不注册快捷键、不挂载探针，可安全安装至机器共享插件目录 `~/.config/pi/plugins/`。

### 1.2 macOS 宿主 (`hosts/macos/`)

- **Swift Package 原样依赖**：上游 `vendor/pi/apps/roam-mac/PiKit/Package.swift` 已将 `PiWindow`、`PiAppDelegate`、`LocalPis`、`PiDirectory`、`Downloads`、`OpenWindows` 及全部菜单栏命令组 (`*Commands`) 声明为 `public`。`hosts/macos` 直接声明本地包依赖 `../../vendor/pi/apps/roam-mac/PiKit`。
- **Odin 静态链接**：macOS 端将 Odin 编译为静态库 `libpi_odin.a`（`-build-mode:static`），经 `CPiOdin` 模块头文件桥接，省去动态库路径 (`@rpath`) 与嵌套代码签名负担。
- **运行时查找与零污染打包**：
  - 开发态 (`Debug`)：在 `Info.plist` 中配置 `PiCheckout = $(SRCROOT)/../../vendor/pi`，直接驱动 `PiKit` 内置的 `PiRoamCommand.swift` 以 `--conditions=source` 启动源码服务。
  - 发布态 (`Release`)：通过 `git -C vendor/pi worktree add` 在仓库外临时目录构建 Node 与 `pi-roam` 运行时载荷并生成 `<sha256> <size> <path>` 格式的 `Contents/Resources/runtime/MANIFEST`，使用独立包标识 `com.clickpm.pi-roam-odin` 签名，确保 `vendor/pi` 始终干净。

### 1.3 Windows 宿主 (`hosts/windows/`)

- **工程引用与源码级链接**：
  - `<ProjectReference>` 直接引用 `vendor/pi/apps/roam-windows/Pi.Core/Pi.Core.csproj`。
  - 通过构建系统 (MSBuild) `<Compile Include="$(PiWin)Pi\*.cs" Exclude="$(PiWin)Pi\App.xaml.cs" />` 与 `<Page Include="$(PiWin)Pi\PiWindow.xaml" Link="PiWindow.xaml" />` 将上游窗口实现原封不动编入 `PiRemastered` 程序集，同时映射 `Assets\Pi.ico` 与 `StandIn\*` 静态资源。
  - 仓库根目录 `Directory.Build.props` 开启 `UseArtifactsOutput` 并将 `ArtifactsPath` 指向 `.artifacts\dotnet`，确保构建 `Pi.Core` 时绝不在 `vendor/pi` 内产生任何构建副产物。
- **`App.End` 与分部类 (`partial class`) 扩展**：
  - 自有 `App.xaml(.cs)` 保持 `x:Class="Pi.App"` 并提供 `public static void End(Exception)` 崩溃日志落盘方法，满足上游链接文件的静态调用契约。
  - 自有 `PiWindow.Remastered.cs` 利用同程序集 `public sealed partial class PiWindow` 安全暴露 `Root`、`page?.View` 与 `layout.Areas`，无需反射或修改上游访问修饰符；若上游未来重命名字段，编译期即刻报错报警。

---

## 2. 双引擎同窗架构与两阶段无闪烁切换

```mermaid
sequenceDiagram
    participant User as 用户 (F5 / ⌥⌘G / 标题栏按钮)
    participant Host as 原生外壳 (WindowLink / OdinLayer)
    participant Probe as 经典页探针 (web.tsx)
    participant Odin as Odin 引擎 (libpi_odin)

    Note over Host,Odin: 初始态：经典模式显示，Odin 层隐藏且不获取交换链帧
    Probe->>Host: live + route + areas
    Host->>Probe: ticket 请求
    Probe->>Host: ticket { url: "/x/clickpm.odin/stream?pi-roam-token=..." }
    Host->>Odin: 建立宿主持有 WebSocket 并灌入 hello / snap 帧

    User->>Host: 触发切换至「重制模式」
    Host->>Odin: pi_odin_view_set_active(true) + 立即渲染首帧
    Host->>Probe: engine { remastered: true } (挂载标题栏 DOM 命中镜像)
    Host->>Host: 显示 Odin 层，隐藏 WebView (isHidden=true / Collapsed)，移交键盘焦点

    User->>Host: 触发切回「经典模式」（两阶段防闪烁）
    Host->>Host: 阶段 1：取消隐藏 WebView，发送 engine { remastered: false } + reveal
    Probe->>Probe: 等待连续 2 次 requestAnimationFrame 完成重绘
    Probe->>Host: painted
    Host->>Odin: 阶段 2：pi_odin_view_set_active(false)，隐藏 Odin 层，焦点归还 WebView
```

### 2.1 状态与遮罩职责划分

- **上游封面优先原则**：当窗口处于连接中 (`connecting`)、未登录 (`signedOut`) 或故障回退 (`trouble`) 状态时，统一交由上游原生封面（macOS `PiPage` 的 `Cover`、Windows `ZIndex=1` 的 `PageCoverView`）接管渲染与焦点；**仅当经典页进入已显示状态且 `clickpm.odin` 探针上报 `live` 后，才允许激活 Odin 图层**。
- **Windows 视觉树与无障碍顺序**：`OdinLayer` 通过 `Root.Children.Insert(1, focusHost)` 插入在索引 `1`（位于 `KeyboardHold` 之后、`Cover` 与 `UpdateBar` 之前），并设置 `Canvas.ZIndex = 1`：
  - 同一 `ZIndex = 1` 下，后声明的 `Cover` 自然盖在 `OdinLayer` 之上；
  - `UpdateBar`（`ZIndex = 2`）始终浮于最顶层；
  - `OdinLayer` 高于动态追加在末尾的 `WebView2`（默认 `ZIndex = 0`），且在用户界面自动化 (UI Automation, UIA) 子树遍历中排在 `WebView2` 之前，避免被 `WebView2` 截断无障碍树。

### 2.2 权威路由锁步

- **隐藏网页为唯一路由权威**：所有地址变更统一由隐藏经典页的浏览器导航接口 (Navigation API) 维护。
  - 读取：探针监听 `window.navigation` 的 `currententrychange` 事件实时同步给宿主与 Odin。
  - 写入：Odin 内部发生页面跳转时，发消息给探针调用 `@earendil-works/pi-roam/v1/web` 的 `navigate()`（入栈）或 `replaceAddress()`（原地替换）。
- **收益**：系统菜单栏的刷新 (`⌘R`)、历史前进/后退 (`⌘[` / `⌘]`)、鼠标侧键与主页按钮全部原样工作，Odin 视图自动跟随，零历史栈分叉。

---

## 3. 鉴权与双平面传输设计

### 3.1 为什么采用单次 URL 票据而非 `owner-link`

上游每次生成新的 `owner-link` 都会立即作废前一个链接（macOS `SignInGroup.swift` 专门为此做了单飞互斥）。若 Odin 私自申请 `owner-link`，会直接踢掉外壳 `WebView` 的登录态。

正确路径是完全复用内置 `pi.terminals` 的单次票据模式：
1. 已完成登录（支持本机与远程 Radius）的经典页调用远程契约 `OdinBridge.ticket()`；
2. `server.ts` 读取当前请求上下文 `ctx.principal.signIn`，调用 `SignIns.urlToken({ signIn, path: "/x/clickpm.odin/stream", lasts: "once" })`；
3. 返回的单次地址有效期 60 秒且绑定同一 `signIn`（一旦该登录会话被吊销，数据流同步失效）；断线重连时向经典页重新索取新票据即可。

### 3.2 为什么由宿主持有 WebSocket

1. Odin 标准库不包含跨平台传输层安全协议 (Transport Layer Security, TLS) 客户端；
2. macOS 访问远程 Radius 实例（`https://<label>.rdtun.com`）必须在握手中附带 `WKWebsiteDataStore` 内每 6 小时自动续期的 `view` Cookie。

因此，数据面连接由宿主原生网络栈持有（macOS 使用同步了 `WKHTTPCookieStore` 的 `URLSessionWebSocketTask`，Windows 使用 `ClientWebSocket`，且不发送外域 `Origin` 请求头以免触发 Chord `403` 拦截），Odin 仅通过 C 应用程序二进制接口 (Application Binary Interface, ABI) 纯粹收发字节/文本帧。

---

## 4. 标题栏命中测试、快捷键与嵌入式 GPU 细节

### 4.1 跨平台标题栏拖拽与按钮点击协同

上游外壳接管了全尺寸内容窗口顶部的拖拽判定：
- **macOS**：AppKit 将标题栏行的鼠标按下直接派发给 `WKWebView`，且 `PiKit` 的 `TitlebarDrag.swift` 安装了窗口级 `NSEvent.addLocalMonitorForEvents`，根据网页 `--app-region` 应答直接调用 `window.performDrag` 吞掉事件。
- **Windows**：`PiWindow.xaml.cs` 的 `MarkCaption` 根据网页每 16ms 的光标轮询应答，调用 `InputNonClientPointerSource` 动态设置系统级 `NonClientRegionKind.Caption`。

**双保险解法**：
1. **文档对象模型 (Document Object Model, DOM) 标题栏命中镜像**：重制模式激活期间，网页探针在顶层挂载高度等于标题栏的透明固定层（根元素 `--app-region: drag`，并按 Odin `titlebar_controls` 回调上报的逻辑像素矩形生成 `--app-region: no-drag` 子节点），使双端外壳的底层拖拽判定与 Odin 布局严格一致。
2. **平台级直通增强**：
   - macOS 宿主安装不依赖执行顺序的本地事件监听器，在重制模式下将标题栏行内命中 `PI_ODIN_HIT_CONTROL` 的鼠标按下/拖拽/滚轮事件直接转发给 `pi_odin_view_pointer`；
   - Windows 宿主对 Odin 标题栏控件物理像素矩形额外设置 `SetRegionRects(NonClientRegionKind.Passthrough, rects)`，切回经典模式时清空。

### 4.2 切换入口与全局快捷键

- **标题栏按钮**：`PiKit` 的 `ChromeTracker` 仅测量内置的 4 个私有标识控件，外部追加的 SwiftUI `.toolbar` 项不会计入网页安全区。因此经典模式下统一通过 `pageHold` + `TitleBarItem` 在网页自身标题栏内渲染切换按钮；重制模式下标题栏右侧仅保留「重制 / 经典」切换控件与账户入口，由 Odin 原生绘制。
- **快捷键**：
  - 经典模式：通过 `/v1/web` 的 `command(self, ToggleEngine)` 注册默认键位（通用 `F5`，macOS 额外绑定 `⌥⌘G` 以避开系统查找上一个 `⌘⇧G`），自动集成至 `⌘K` 命令面板并阻止浏览器默认 `F5` 刷新。Windows 的 `Ctrl+Alt+G` 由 `web.tsx` 的 `keydown` 监听单独处理（校验 `!getModifierState("AltGraph")` 以避开 `AltGr` 冲突，不写入 `ToggleEngine.keys`）。
  - 重制模式：所有快捷键的判断与标注统一出自 `odin/src/ui/shortcuts.odin` 单一表并执行精确修饰键匹配。`F5`、macOS `⌥⌘G` 与 Windows `Ctrl+Alt+G`（依赖宿主 `StripAltGrModifiers` 过滤 `AltGr`，不新增 `KeyboardAccelerator`）在任意弹层上均直接触发双引擎切换；macOS 菜单栏 `EngineCommands` 与 Windows 包裹层 `KeyboardAccelerator` / 窗口子类热键（避开上游已占用的热键 ID `1`）作为宿主兜底。对话选区引用回复使用 `⌥⌘Q`（macOS，会话页内无选区时亦拦截以免落到系统「退出并保留窗口」）与 `Ctrl+Alt+Q`（Windows，仅在存在对话选区时拦截，且 `AltGr` 组合键打出可见字符时不触发快捷键）。Coding 工作区支持多叉四向分屏（`⌘\` / `⇧⌘\` / `⌥⌘←` / `⌥⌘↑`，Windows 对应 `Ctrl+\` / `Ctrl+Shift+\` / `Ctrl+Alt+←` / `Ctrl+Alt+↑`），窗格树与上游 `layout/tree.ts` 保持结构一致，由单一布局计算输出各组与分隔条矩形。

### 4.3 嵌入式 `vendor:wgpu` 渲染避坑规范

| 平台 | 画布载体 | 核心技术规范 |
| :--- | :--- | :--- |
| **macOS** | 普通图层托管 `NSView` + `CAMetalLayer` | 严禁使用 `MTKView`（避免争抢帧调度）；由于 `wgpu-hal` 将 `allowsNextDrawableTimeout` 设为 `false`，仅在激活、未遮挡 (`occlusionState.visible`)、非最小化且宽高非零时请求帧；`viewWillStartLiveResize` 期间开启 `presentsWithTransaction = true` 消除缩放撕裂；空闲时挂起 `CADisplayLink`。 |
| **Windows** | 可获焦 `ContentControl` 包裹 `SwapChainPanel` | 使用 `SurfaceSourceSwapChainPanel`（`0x00030009`），所有配置与呈现严格固定在主线程；因 `wgpu` 未调用 `IDXGISwapChain2::SetMatrixTransform`，交换链按物理像素创建，并对面板施加 `ScaleTransform(1 / CompositionScaleX, 1 / CompositionScaleY)` 逆向高分屏缩放比例 (Dots Per Inch, DPI) 补偿；仅在脏标记触发时按需订阅单帧渲染，绝不常驻挂载 `CompositionTarget.Rendering`。 |

---

## 5. 输入法编辑器 (IME)、无障碍与第三方插件渐进回退

- **原生中文输入法**：Odin 通过 `ime_caret` 回调实时上报光标矩形（CSS 像素）。macOS `OdinSurfaceNSView` 实现 `NSTextInputClient` 协议；Windows 在窗口子类过程里处理 `WM_IME_*`（IMM32），把矩形换算为窗口物理坐标后设置候选窗位置，确保中日韩预编辑下划线与候选词弹窗跟随光标。Odin 主动丢弃组字（例如换了输入框）时，通过 `ime_cancel` 回调让宿主结束系统输入法的组字，宿主不提交任何文字。
- **无障碍访问 (Accessibility)**：Odin 按需序列化轻量语义树快照（`pi_odin_view_a11y_snapshot`），宿主据此映射为 macOS `NSAccessibilityElement` 与 Windows 自定义 `AutomationPeer`。
- **渐进式回退**：遇到尚未实现原生视图的设置页或第三方 React 插件自定义视图（如 `html-widgets`、`canvas`）时，Odin 渲染清晰的原生引导卡片并提供一键切至经典模式按钮，不做高耦合的局部网页挖洞混排，保证架构边界干净且从第一天起即可覆盖 100% 业务功能。
