# 架构审计报告（OMP Claude Opus 5.5 `xhigh`）

> 本报告由 Oh My Pi (`omp`) 的 `Claude Opus 5.5 (thinking: xhigh)` 直接对照上游 `earendil-works/pi` 源码（`apps/p4`、`apps/p4-mac`、`apps/p4-windows`、`packages/chord`、`packages/env`）以及 `odin-lang/Odin` `vendor:wgpu`、`gfx-rs/wgpu` 实现逐项核验生成。正文中所有发现均已合入本仓库的最终定稿方案（`docs/architecture.md`）与工程骨架。

---

## 0. 核心假设核验总表

| 初始草案假设 | 源码核验结论 |
| :--- | :--- |
| `odin-bridge` 名称会导致 `plugin check` 失败 | **不会报错，但会产生告警**。单段短横线名合法，含 `-` 仅提示工具名转下划线告警；最终定名为带命名空间的 `clickpm.odin` |
| 第三方插件可导入 `/v1/sessions` 等内置契约 | **可行**。契约并非宿主运行时包 (Host Package)，而是在插件构建时从运行中 Pi 的源码目录 (`REAL_ROOT`) 内联打入 |
| Chord `Http` 路由仅支持普通请求/响应 | **已证伪**。`Http` 原生支持 `sockets` WebSocket 升级，内置 `pi.terminals` 插件正是如此实现 |
| `web.tsx` 直接导出 `return null` 组件并用原生 `navigation` 写路由 | **需修正**。网页切面入口是 `defineFacet` 而非组件；挂载常驻探针应走 `pageHold`，写路由必须调用 `/v1/web` 的 `navigate` / `replaceAddress` |
| macOS 宿主可直接从 Swift 读取 `PiKit` 内部令牌与路由 | **不可行**。`PiKit` 内部模型均为 `internal`，需通过视图树定位 `WKWebView` 建立窗口内消息桥 |
| `ZStack` 叠在 `PiWindow` 上即可接收标题栏点击 | **不可行**。AppKit 将标题栏点击直派给 `WKWebView`，且 `TitlebarDrag` 本地事件监听器会先行吞掉点击触发拖窗 |
| Windows 将 `SwapChainPanel` 插入 `Root` 即可在标题栏交互 | **不可行**。`MarkCaption` 会根据隐藏页应答设置系统级 `HTCAPTION` 区域，点击在到达 XAML 前即被系统消费 |
| Odin 自行调用 `owner-link` 完成登录 | **致命冲突**。新签发的 `owner-link` 会立即作废上一个，与官方外壳登录态互踢；改为复用 `SignIns.urlToken` 签发单次流票据 |
| Odin `vendor:wgpu` 支持 WinUI 3 `SwapChainPanel` | **原生支持**（`SType = 0x00030009`），但必须固定主线程调用、补充逆向高分屏缩放比例 (Dots Per Inch, DPI) 变换并匹配 WinUI 3 接口标识符 (Interface Identifier, IID) |

---

## 1. 源码级阻断项与定稿修正记录（B1 – B14）

### B1：插件命名与 `pi-roam plugin check` 硬性校验项
- **上游依据**：`vendor/pi/apps/p4/src/plugin-manifest.ts`、`vendor/pi/apps/p4/src/plugin-kit/check.ts`。
- **核验细节**：非官方插件禁止使用 `pi.` 与 `earendil.` 前缀；`version`、`title`、`description` 必填；`README.md` 首行必须精确为 `# <title>` 且后跟正文段落；`package.json` 必须为 `"type": "module"`，且任何宿主共享包（`react`、`@earendil-works/elanor-react` 等）不得出现在 `dependencies` 中。
- **落地方案**：`plugin/` 统一采用 `clickpm.odin`，路由通过 `odinPlugin.route("stream")` 生成 `/x/clickpm.odin/stream`。

### B2：内置契约打包机制与演进防护
- **上游依据**：`vendor/pi/apps/p4/src/app.ts`、`vendor/pi/apps/p4/src/install.ts`、`vendor/pi/packages/chord/src/node/plugins/README.md`。
- **落地方案**：最小化引用契约面，`peerDependencies` 限定 `>=1.10.0 <1.11.0`，数据流握手首帧下发 `hello { v, p4 }` 供 Odin 校验版本兼容性。

### B3：数据平面采用 `Http.sockets` 而非自起本地端口或直连 `/chord`
- **上游依据**：`vendor/pi/apps/p4/plugins/terminals/attach.ts`、`vendor/pi/packages/chord/src/node/http/README.md`。
- **落地方案**：不私开本地回环端口（否则绕过 Chord 权限准入且无法穿透 Radius 远程连接），也不在 Odin 中重造 Chord 第 5 版二进制增量协议；统一通过 `self.contribute(Http, { sockets: ... })` 暴露受鉴权的扁平数据流。

### B4：单次 URL 票据鉴权交接 (`SignIns.urlToken`)
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Page/SignInGroup.swift`、`vendor/pi/apps/p4/plugins/sign-in/contract.server.ts`、`vendor/pi/apps/p4/plugins/terminals/terminals-object.ts`。
- **落地方案**：经典页通过已登录上下文请求 `OdinBridge.ticket()`，服务端调用 `SignIns.urlToken({ signIn: ctx.principal.signIn, path: "/x/clickpm.odin/stream", lasts: "once" })` 签发 60 秒单次票据交给宿主连接，与当前登录会话同生共死。

### B5：macOS 同窗口 `WKWebView` 发现与切换重绑定
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Window/PiWindowModel.swift`、`vendor/pi/apps/p4-mac/PiKit/Sources/Window/PiWindow.swift`。
- **落地方案**：SwiftUI `WebView` 底层依然挂载 `WKWebView`。宿主在同一 `NSWindow.contentView` 子树中定位 `WKWebView` 注入 `piOdin` 消息处理器与启动脚本；因 `PiWindow` 使用 `.id(value.pi)`，在 `onChange(of: value.pi)` 时自动重新绑定。

### B6：macOS 标题栏点击吞没与文档对象模型 (DOM) 命中镜像
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Window/TitlebarDrag.swift`、`vendor/pi/apps/p4/plugins/host-bridge/controls.ts`。
- **落地方案**：重制模式下在隐藏网页顶层渲染透明固定层（根 `--app-region: drag` + Odin 控件矩形 `--app-region: no-drag`），配合宿主本地事件监听器转发控件区输入，不依赖多个监听器之间的未文档化执行顺序。

### B7：macOS 切换按钮放入页面 `TitleBarItem`
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Window/ToolbarControl.swift`、`vendor/pi/apps/p4/plugins/chrome/frame.tsx`。
- **落地方案**：`ChromeTracker` 仅测量内置 4 个私有标识工具栏项，自定义原生 `.toolbar` 按钮不计入网页安全区会导致重叠。统一使用 `pageHold` 挂载 `TitleBarItem` 在网页标题栏内渲染切换键。

### B8：macOS `PiCheckout` 开发态与临时工作树 (`git worktree`) 打包
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Pi/RuntimeCopies.swift`、`vendor/pi/apps/p4-mac/PiKit/Sources/Pi/P4Command.swift`、`vendor/pi/apps/p4-mac/scripts/payload.sh`。
- **落地方案**：开发态配置 `Info.plist` `PiCheckout` 直连 `vendor/pi`；发布态在仓库外临时 `git worktree` 中构建载荷并用自有包名签名，绝不污染 `vendor/pi`。

### B9：Windows 零分叉链接 `PiWindow` 的五项编译约束
- **上游依据**：`vendor/pi/apps/p4-windows/Pi/Pi.csproj`、`vendor/pi/apps/p4-windows/Pi/App.xaml.cs`、`vendor/pi/apps/p4-windows/Pi/PiWindow.xaml.cs`。
- **落地方案**：① 自有 `App.xaml(.cs)` 声明 `x:Class="Pi.App"` 并实现 `public static void End(Exception)`；② `PiWindow.xaml` 设根级 `Link="PiWindow.xaml"` 保证 `ms-appx:///PiWindow.xaml` 路径一致；③ 映射 `Assets\Pi.ico` 与 `StandIn\*`；④ 对齐 SDK 与 `EnableMsixTooling` 属性；⑤ 用同程序集 `partial class PiWindow` 访问私有字段。

### B10：Windows `InputNonClientPointerSource` 标题栏穿透
- **上游依据**：`vendor/pi/apps/p4-windows/Pi/PiWindow.xaml.cs` (`MarkCaption`)、`vendor/pi/apps/p4-windows/Pi.Core/TitlebarLayout.cs`。
- **落地方案**：除共用 DOM 命中镜像外，重制模式下对 Odin 标题栏控件物理像素矩形额外设置 `NonClientRegionKind.Passthrough`，切回经典模式时清空。

### B11：跨平台快捷键防拦截 (`F5` / `⌥⌘G`)
- **上游依据**：`vendor/pi/apps/p4-windows/Pi/FullScreenKey.cs`、`vendor/pi/apps/p4-mac/PiKit/Sources/Window/SideButtons.swift`。
- **落地方案**：经典模式通过 `/v1/web` `command()` 注册 `f5` 与 macOS `alt+mod+g`（避开系统 `⌘⇧G` 查找上一个）；重制模式通过 `EngineCommands`（macOS）与可获焦包裹控件 `KeyboardAccelerator`（Windows）接管。

### B12：`vendor:wgpu` + WinUI 3 `SwapChainPanel` 线程与逆缩放补偿
- **落地方案**：所有交换链操作固定在 UI 线程；交换链按物理像素配置，同时对 `SwapChainPanel` 施加 `ScaleTransform(1 / CompositionScaleX, 1 / CompositionScaleY)` 抵消系统按逻辑像素合成导致的二次放大。

### B13：`vendor:wgpu` + macOS `CAMetalLayer` 防阻塞与实时缩放同步
- **落地方案**：使用纯图层托管 `NSView` + `CAMetalLayer`（禁用 `MTKView`）；仅在可见、非最小化、宽高非零时取帧；窗口交互缩放期间开启 `presentsWithTransaction = true`。

### B14：宿主持有 WebSocket 兼容传输层安全协议 (TLS) 与 Radius `view` Cookie
- **上游依据**：`vendor/pi/apps/p4-mac/PiKit/Sources/Pi/ViewCookie.swift`。
- **落地方案**：由 Swift `URLSessionWebSocketTask`（同步 `WKHTTPCookieStore`）与 C# `ClientWebSocket` 持有连接，通过 `pi_odin.h` 回调向 Odin 收发帧。

---

## 2. 第一阶段硬件与系统实测验证清单（P0 Spikes）

以下 8 项行为依赖具体操作系统合成器或运行时细节，静态源码审计已标定边界，进入编码首日按序做最小闭环实测：

1. **已挂载 `WKWebView` 动态脚本注入时机**：验证 `WindowTap` 发现 `WKWebView` 后注册 `userContentController` 脚本是否需要在首次附加时补做一次即时 `evaluateJavaScript` 引导（避免首帧文档已开始加载错过 `atDocumentStart`）。
2. **隐藏 `WKWebView` 后的标题栏事件分发**：在 macOS 26.2 上实测 `webView.isHidden = true` 后 AppKit 对标题栏行点击的命中行为与本地事件监听器配合效果。
3. **WinAppSDK 2.7 `Passthrough` 优先级**：实测 `NonClientRegionKind.Passthrough` 与 `NonClientRegionKind.Caption` 重叠时的非客户区命中优先级。
4. **WinUI 3 `WebView2` 合成层遮挡验证**：确认重制模式下将 `WebView2.Visibility = Collapsed` 后焦点、输入与屏幕阅读器完全隔离。
5. **MSBuild 链接 `PiWindow.xaml` 的资源映射 URI**：在 Windows 11 上编译 `hosts/windows/PiRemastered.csproj`，确认 `InitializeComponent()` 加载 `ms-appx:///PiWindow.xaml` 一次通过。
6. **WebView2 内 `F5` 默认刷新拦截**：确认 `/v1/web` 的 `useCommand` `preventDefault()` 能阻止 WebView2 触发页面刷新（若不能则在宿主侧设置 `AreBrowserAcceleratorKeysEnabled` 或 `AcceleratorKeyPressed` 精准拦截 `F5`）。
7. **WinUI 3 `ISwapChainPanelNative` GUID 与变换后指针坐标**：核对 Windows App SDK 2.7 中 `ISwapChainPanelNative` 的 `QueryInterface` GUID，确认 `ScaleTransform` 下指针事件坐标与 CSS 像素的换算关系。
8. **UI 线程 `wgpu` 帧呈现耗时**：实测双端窗口快速拖拽缩放时 `wgpuSurfaceGetCurrentTexture` 与 `Present` 的主线程耗时与帧率稳定性。
