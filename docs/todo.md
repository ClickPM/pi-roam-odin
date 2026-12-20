# `pi-roam-odin`（Pi Roam Remastered）待办与 1.0 收尾路线图

> **当前基线**：Phase 0–3 四路开发、双端跨机视觉交叉验证与全量精修收尾已完成（上游只读子模块 `vendor/pi` 严格锁定在 `b525f59` 且零修改）。
> 本文档记录距离 1.0 可发布生产成品的剩余收尾与精修待办，由主控统筹推进。

---

## P0 — 跨机视觉交叉验证与实窗端到端硬件联调

- [x] **双端真实 GPU 渲染帧交叉视觉审查（Windows DX12 vs macOS Metal）**
  - [x] macOS 端（Claude Code `opus-5-5` `high`）：已完成 Stage 1 初审 + Stage 1b 实窗实测 + Stage 3 复审（12 帧 Metal 均分 `7.3 → 8.8 (+1.6)`，真实 `libpi_odin.a` 静态链接 `swift build/test` 全绿，实窗验证原生 `CoreText` 简体 PingFang/SF Pro/Menlo 字体、L1 `CAMetalLayer.isOpaque=false` 透光、329dp 原生工具栏避让与第二行侧栏、6 轮 72/72 弹窗点击无丢单、模态工具栏拦截压暗及窄窗降级）。
  - [x] Windows 端（Antigravity `carbon` `medium`）：已完成 Stage 1 初审 + Stage 3 复审（12 帧 DX12 均分 `8.3 → 9.6 (+1.3)`，10/10 Odin 单测、9/9 `PiRemastered.Tests` 与 Debug/Release x64 0 警告全绿，覆盖偶数 2×2 过采样与 4 相位子像素字体、WCAG AA 全 43 套调色板保底、`InputNonClientPointerSource` TextScale/DPI 换算与 IMM32 预编辑时序闭环）。
  - [x] 主控汇总双端交叉审查报告，按 `P0 阻断 / P1 视觉瑕疵 / P2 微调抛光` 完成 Stage 2 集中精修与 Stage 4 终轮收尾（清零全部 P0/P1 与高质感 P2 残留项）。
- [ ] **Windows 11 实窗端到端联调（连接真实本地 `pi-roam` + `clickpm.odin`）**
  - [ ] 实窗验证 `PiRemastered.exe` 首次加载 `ms-appx:///PiWindow.xaml` 与 `SwapChainPanel` + `MicaBackdrop`/`DesktopAcrylicBackdrop` 合成效果。
  - [ ] 实窗验证 `InputNonClientPointerSource` `Passthrough`（标题栏按钮点击）与 `Caption`（空白区拖窗、双击最大化、Snap Layouts）在 `100% / 125% / 150% / 200%` DPI 下的表现。
  - [ ] 实窗验证 `F5` 与标题栏按钮两阶段无闪烁双模切换（`reveal → 2x rAF → painted`）、`WebView2` 隐藏后焦点/屏幕阅读器完全隔离。
  - [ ] 实窗验证微软拼音中文 IME 预编辑下划线、候选框坐标追踪及 `Ctrl+K` / `Tab` / `Esc` 快捷键无冲突。
- [ ] **macOS 27.2 实窗 `.app` 端到端联调**
  - [ ] 使用 `hosts/macos/scripts/bundle-app.sh` 打出签名 Debug `.app` 连入本地及远程 Radius Pi 实例。
  - [ ] 实机硬件验证 `WKWebView.isHidden = true` 时 AppKit 标题栏真实左键点击（`PI_ODIN_HIT_CONTROL`）与拖窗/双击缩放（`PI_ODIN_HIT_DRAG`）协同（闭环 Audit Report Spike #2 真机项）。
  - [ ] 实机测量窗口边缘交互拖拽缩放时的 `CAMetalLayer.presentsWithTransaction` 帧耗时与视觉无撕裂（闭环 Spike #8 真机项）。
  - [ ] 实机验证远程 Radius `wss://` 携带 `WKHTTPCookieStore` `view` Cookie 鉴权、重连续票与中文输入法候选框定位。

---

## P1 — 核心深度功能补强

- [ ] **终端窗格实时交互 PTY 字节流（`TerminalsPane`）**
  - [ ] 插件侧补充受鉴权 PTY 字节流升级端点（如 `/x/clickpm.odin/pty` 或二进制数据面帧），打通双向键盘输入、窗口 `resize` (`cols×rows`) 与实时流式输出。
  - [ ] Odin 侧升级 `TerminalsPane` 接入完整 VT100/ANSI 解析与滚屏选区复制（或嵌入轻量终端状态机），满足高频终端交互无需切回经典模式。
- [ ] **中英文混排断词与精细排印增强**
  - [x] 优化 `odin/src/ui/core.odin` 文本换行算法，英文标识符按词/连字符断行（保持 `backdrop_lift` / `1px` / `--apply` 完整），中文标点避头尾、汉字自由换行（Stage 2 已合入并双端核销）。
  - [ ] 补充可选程序化微触感音效（`docs/design-system.md` §4.2 `Tap` / `Success` / `Attention`）及减少动态效果 (`prefers-reduced-motion`) 系统开关同步。
- [ ] **第三方插件与重交互协作视图体验完善**
  - [ ] 完善 Board 7 Markdown 文档真实编辑态落盘、Canvas 基础矢量标注同步，以及无法原生承载的第三方插件视图（如沙箱 `html-widgets`、复杂 CRDT 协同）一键切入经典模式并自动回到对应路由的无缝体验。

---

## P2 — 发布态打包、签名与跨平台 CI

- [ ] **Windows Native AOT 发布与安装包**
  - [ ] 实测 `dotnet publish hosts/windows/PiRemastered.csproj -c Release -r win-x64`（及 `win-arm64`）Native AOT 完整裁剪发布，核验零裁剪告警与冷启动耗时。
  - [ ] 配套自动先编译 `odin/build.ps1 -Configuration Release` 并将 `pi_odin.dll` 与 `StandIn\*` / `Assets\Pi.ico` 打入便携分发包/安装器。
- [ ] **macOS Release 无污染打包与公证**
  - [ ] 完善 `hosts/macos/scripts/` Release 打包脚本：在仓库外临时 `git -C vendor/pi worktree add` 构建 Node + `p4` 运行时载荷并生成 `<sha256> <size> <path>` `Contents/Resources/runtime/MANIFEST`，签名独立包名 `com.clickpm.pi-roam-odin`（确保 `vendor/pi` 全程零污染）。
- [ ] **GitHub Actions 跨平台 CI 矩阵（`.github/workflows/ci.yml`）**
  - [ ] 扩展现有 Ubuntu 零分叉守卫，增加 `windows-latest`（Odin 单元测试 + `pi_odin.dll` + `PiRemastered` 构建与 `PiRemastered.Tests`）和 `macos-latest`（Odin 单元测试 + `libpi_odin.a` + `swift build/test` + `plugin` `tsc`/`biome`/`check.ts`/`npm test`）双端自动化流水线。
