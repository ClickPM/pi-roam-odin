# Pi Roam Remastered (`pi-roam-odin`)

> **专注重制官方 Pi Roam 原生自带 GUI，并通过官方标准插件提供数据支撑、100% 零分叉 (Zero-Fork) 接入上游后端与桌面外壳；后续在重制版官方 GUI 之上叠加专属原生 GUI 定制。**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Upstream: pi v1.11.0](https://img.shields.io/badge/Upstream-pi%20v1.11.0-informational.svg)](https://github.com/earendil-works/pi/releases/tag/v1.11.0)

---

## 项目定位

[Pi Roam (`apps/roam`)](https://github.com/earendil-works/pi/tree/v1.11.0/apps/roam) 拥有优秀的本机智能体运行时、多会话隔离进程、权限与工作区模型（Things），以及精细打磨的 macOS SwiftUI (`apps/roam-mac`) 与 Windows WinUI 3 (`apps/roam-windows`) 原生窗口外壳。

**`pi-roam-odin`** 坚守两大铁律——**只重制官方自带 GUI（并在此基础上做额外 GUI 定制）**、**绝不 Fork 上游项目**：

1. **专注官方内置 GUI 重制与定制**：用 **Odin** 与 **WebGPU (`vendor:wgpu`)** 硬件加速引擎重新打磨官方自带核心工作台（Coding 会话、文件树、Git Diff、收件箱、持久终端、Home 与设置等），并在重制版 GUI 之上演进专属视觉工艺与交互定制；官方生态中由智能体动态热改/生成的第三方插件视图与 `html-widgets` 仍由底层经典 WebView 原样承接。
2. **插件提供数据、100% 零分叉**：上游仓库 [`earendil-works/pi`](https://github.com/earendil-works/pi) 作为只读子模块 (`vendor/pi`，当前跟踪 **`v1.11.0`**) 挂载，不改上游任何一行源码。所有面向重制版 GUI 的实时数据流与控制面 RPC 均由标准插件 [`clickpm.odin`](plugin/) 通过 `@earendil-works/pi-roam/v1/*` 官方契约提供；macOS 宿主直接 `import PiKit` (`apps/roam-mac/PiKit`)；Windows 宿主直接引用 `Pi.Core` (`apps/roam-windows/Pi.Core`) 并原样链接 `PiWindow`。
3. **保留官方外壳与双引擎同窗锁步切换**：进程生命周期、多实例切换器 (`PiSwitcher`)、Radius 远程实例、登录遮罩 (`Cover`) 全部沿用官方实现。同一窗口内按下 `F5`（macOS 另支持 `⌥⌘G`，Windows 另支持 `Ctrl+Alt+G`）或点击标题栏按钮即可在「Odin 重制版 GUI」与「官方经典 WebView」之间无闪烁瞬切，共享同一登录会话与导航路由。重制模式下支持四向多窗格分屏（右/下/左/上：`⌘\` / `⇧⌘\` / `⌥⌘←` / `⌥⌘↑`，Windows 对应 `Ctrl+\` / `Ctrl+Shift+\` / `Ctrl+Alt+←` / `Ctrl+Alt+↑`），正文、文件与 Diff 支持拖选复制（`⌘C` / `Ctrl+C`），对话选区支持引用回复（`⌥⌘Q` / `Ctrl+Alt+Q`）。Windows 界面非等宽文字通过 Win32 GDI 使用 `Segoe UI Variable Text`（缺失时退回 `Segoe UI`），macOS 通过 CoreText 使用 `SF Pro Text` 与 `PingFang SC`。

---

## 架构总览

```mermaid
flowchart TB
    subgraph HostWindow["原生外壳窗口 (macOS SwiftUI PiWindow / Windows WinUI 3 PiWindow)"]
        ChromeBar["顶部共享标题栏行 (窗口控制键 + 前进/后退/主页 + PiSwitcher + 重制/经典切换键 + 账户入口)"]
        OdinView["顶层：Odin 原生图形层 (CAMetalLayer / SwapChainPanel)\n经典模式下暂停帧调度与交换链呈现 (0% GPU 占用)"]
        ClassicView["底层：官方经典 WebView (WKWebView / WebView2)\n重制模式下隐藏但保持存活，维护权威导航历史与标题栏命中镜像"]
    end

    subgraph PiDaemon["原版 pi-roam 服务端进程 (Node >= 26.15.1)"]
        BuiltinPlugins["官方内置插件集 (sessions / transcript / terminals / files / git / things ...)"]
        OdinPlugin["clickpm.odin 服务端切面 (/x/clickpm.odin/stream)"]
        BuiltinPlugins <-->|"Chord 进程内契约持有"| OdinPlugin
    end

    WebProbe["clickpm.odin 网页探针\n(pageHold + TitleBarItem + DOM 标题栏命中镜像)"]
    ClassicView --- WebProbe
    ClassicView <-->|"原版 Chord 二进制协议"| BuiltinPlugins
    WebProbe <-->|"窗口内控制通道 (piOdin / PostWebMessage)"| HostWindow
    HostWindow <-->|"宿主持有 WebSocket (单次 URL 票据 + Radius Cookie)"| OdinPlugin
    HostWindow <-->|"嵌入式 C ABI v1 (pi_odin.h)"| OdinView
```

---

## 核心工程设计要点

| 领域 | 设计决策 | 解决的核心问题 |
| :--- | :--- | :--- |
| **零分叉构建隔离** | 根目录 `Directory.Build.props` 将编译产物重定向至 `.artifacts/`；`scripts/check-zero-fork.sh` 校验子模块零改动 | 防止编译 `Pi.Core` 时在只读 `vendor/pi` 内生成 `bin/` 或 `obj/` |
| **单次票据鉴权** | 复用 `SignIns.urlToken` 签发绑定当前登录态的单次 `/x/clickpm.odin/stream` 地址 | 避免重新申请 `owner-link` 导致官方外壳已有登录态被吊销 |
| **宿主持有传输层** | 由 Swift `URLSessionWebSocketTask` 与 C# `ClientWebSocket` 持有数据连接，经 C 应用程序二进制接口 (Application Binary Interface, ABI) 喂帧给 Odin | 规避 Odin 标准库无内置传输层安全协议 (Transport Layer Security, TLS) 的限制，无缝复用 macOS Radius `view` Cookie |
| **标题栏拖拽与点击同步** | 网页探针挂载文档对象模型 (Document Object Model, DOM) `--app-region` 镜像；Windows 叠加 `NonClientRegionKind.Passthrough` | 防止原版 `TitlebarDrag.swift` 与 Win32 `HTCAPTION` 在系统层吞掉 Odin 标题栏控件点击 |
| **嵌入式渲染适配** | macOS 采用纯 `CAMetalLayer` + 实时缩放 `presentsWithTransaction`；Windows 采用 `SurfaceSourceSwapChainPanel` + 逆向高分屏缩放比例 (Dots Per Inch, DPI) 变换 | 消除窗口边缘拖拽黑边、避免与 `MTKView` 争抢帧缓存、修复 `wgpu` 未设置 `SetMatrixTransform` 的缩放偏移 |
| **两阶段无闪烁切换** | 切回经典模式时先取消隐藏网页视图，待两次 `requestAnimationFrame` 回传 `painted` 后再隐藏 Odin 层 | 彻底消除双引擎切换瞬间的白屏或旧帧闪烁 |

---

## 仓库目录结构

```text
pi-roam-odin/
├── vendor/pi/                   # [只读子模块] 上游 earendil-works/pi 源码
├── docs/
│   ├── architecture.md          # 最终定稿系统架构设计规范
│   ├── protocol.md              # 窗口内控制面与 WebSocket 数据面 v1 协议规范
│   └── audit-report.md          # OMP Claude Opus 5.5 (xhigh) 源码级审计报告与 P0 实验清单
├── odin/
│   ├── abi/pi_odin.h            # 跨平台嵌入式引擎 C ABI v1 头文件 (Swift & C# 共用)
│   ├── src/                     # Odin 核心包 (ABI 导出、脏帧调度器、wgpu 画布、协议、输入法与无障碍)
│   ├── Makefile                 # macOS 静态库 (libpi_odin.a) 构建与头文件严格语法校验
│   └── build.ps1                # Windows 动态库 (pi_odin.dll) 构建脚本
├── plugin/                      # 标准 Pi Roam 桥接插件 (@clickpm/pi-odin, 插件名 clickpm.odin)
│   ├── plugin.json              # 插件清单
│   ├── contract.ts              # OdinBridge 远程单次票据契约
│   ├── server.ts                # SignIns.urlToken 签发与 /x/clickpm.odin/stream 数据流服务
│   └── web.tsx                  # 宿主环境探针、F5/⌥⌘G/Ctrl+Alt+G 切换、TitleBarItem 按钮与 DOM 命中镜像
├── hosts/
│   ├── macos/                   # macOS 零分叉薄宿主 (SwiftPM 依赖 vendor/pi/apps/roam-mac/PiKit)
│   └── windows/                 # Windows 零分叉薄宿主 (引用 Pi.Core + 原样链接 PiWindow + SwapChainPanel)
├── scripts/
│   ├── check-zero-fork.sh       # POSIX 零分叉守卫与 C11/C++20 ABI 校验脚本
│   └── check-zero-fork.ps1      # PowerShell 零分叉守卫与目录校验脚本
└── Directory.Build.props        # .NET 编译产物外置规则
```

---

## 快速克隆与校验

上游仓库较大，克隆时推荐使用浅层子模块 (`--shallow-submodules`)：

### macOS

```bash
git clone --recurse-submodules --shallow-submodules https://github.com/ClickPM/pi-roam-odin.git ~/Projects/pi-roam-odin
cd ~/Projects/pi-roam-odin
bash scripts/check-zero-fork.sh
```

### Windows (PowerShell)

```powershell
git clone --recurse-submodules --shallow-submodules https://github.com/ClickPM/pi-roam-odin.git D:\variFlight_work\pi-roam-odin
cd D:\variFlight_work\pi-roam-odin
.\scripts\check-zero-fork.ps1
```

---

## 文档导航

- **[可用化改造分阶段路线图 (`docs/usability-roadmap.md`)](docs/usability-roadmap.md)**：M1–M4 四阶段任务拆解、去伪存真清单与各阶段验收标准。
- **[迭代执行计划 (`docs/iterations.md`)](docs/iterations.md)**：S1–S8 与 SD（设计对齐）的执行顺序、文件分工、完成标准，以及 G1–G10 归属、画板与代码对照。
- **[待办清单与基线 (`docs/todo.md`)](docs/todo.md)**：当前工程进展基线与优先级待办总览。
- **[系统架构设计规范 (`docs/architecture.md`)](docs/architecture.md)**：三端零分叉导入拓扑、双引擎生命周期、输入法编辑器 (Input Method Editor, IME) 与无障碍桥接、渐进式回退机制。
- **[双平面通信协议规范 (`docs/protocol.md`)](docs/protocol.md)**：窗口内控制消息与 `/x/clickpm.odin/stream` 数据帧定义。
- **[架构审计报告与实验清单 (`docs/audit-report.md`)](docs/audit-report.md)**：针对上游源码逐行核验的 14 项阻断修正记录及 8 项平台实测验证点。

---

## 开源许可

本项目采用 [MIT License](LICENSE) 开源；子模块 `vendor/pi` 归属 Earendil Inc.，同样遵循 MIT License。
