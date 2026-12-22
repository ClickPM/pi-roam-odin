# Pi Roam Remastered (`pi-roam-odin`)

[![Status: Archived](https://img.shields.io/badge/Status-Archived-lightgrey.svg)](#归档说明)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

> **本项目已于 2026-12-21 归档停止开发**，保留作为 **Odin + WebGPU (`wgpu`) 跨平台原生 UI 引擎** 与 **零分叉双引擎桌面宿主架构** 的工程参考样本。

## 归档说明

**为什么在此停止**

官方 Pi Roam 正式版的核心定位已非常明确：**Web-first、可由智能体实时自我改造的插件化 Agentic OS**——智能体可通过 React/Chord 插件直接热替换原版 UI 组件（`replaces: true`）、注入插槽、动态构建独立 `appView` 与版本化沙箱 `html-widgets`，并免重启热生效、同步共享至网页端与移动端。

`pi-roam-odin` 采用静态编译的 Odin 原生图形引擎重写前端界面，虽然保留了 `F5` 同窗切换经典 WebView 的退路，但从架构基因上与“智能体随时热改前端”存在根本取舍；继续投入 [M1–M4 路线图](docs/usability-roadmap.md) 在 Odin 内从零补齐 Markdown、多行编辑器、PTY 终端以追平 Web 端体验的工程性价比不再成立。因此选择在架构与渲染原型验证完成后体面归档，不再推进后续业务开发。

**已验证并可复用的技术沉淀**

本仓库停留在全部架构、渲染底座与视觉工艺验证通过的干净基线（18 项 Odin 零泄漏单测全绿、12 帧 macOS Metal / Windows DX12 真实 GPU 视觉审查通过、`vendor/pi` 零字节改动），以下模块可直接作为后续原生桌面项目的参考底座：

- **Odin + `wgpu` 跨平台嵌入式渲染底座 (`odin/src/gpu/`)**：macOS 纯 `CAMetalLayer` + `presentsWithTransaction` 无撕裂实时缩放；Windows WinUI 3 `SurfaceSourceSwapChainPanel` + HiDPI 逆矩阵补偿 + Native AOT 适配；严格脏帧调度（静息 0% GPU 占用）。
- **原生 UI 与微动效工艺层 (`odin/src/ui/`)**：Retained-box 指数缓动、可打断 `ease_out_cubic` 动画、滚动边缘光学渐隐、命中热区宽容 (`hit_overflow`)、键盘焦点礼仪、中英文混排断词与双端 CoreText / DirectWrite 字形光栅化。
- **跨端 C ABI 与中文 IME / 无障碍桥接 (`odin/abi/pi_odin.h`, `odin/src/ime/`, `odin/src/a11y/`)**：Swift 与 C# 共用头文件，支持中日韩输入法候选框跟随与语义树快照。
- **零分叉导入与同窗双引擎无闪烁切换 (`hosts/`, `plugin/`)**：不修改上游子模块源码即可接入官方原生外壳，通过单次 URL 票据 + 两阶段 `reveal -> painted` 握手实现双引擎无缝瞬切。

> 若希望定制 Pi Roam 外观或交互体验，推荐直接顺应上游体系编写官方 React / Chord 插件，享受免重启热更新与全端共享能力。

---

> **原项目定位**：100% 零分叉 (Zero-Fork) 导入官方 `pi-roam` 后端与原生桌面外壳，支持在同一个窗口内像《暗黑破坏神 II：重制版》一样瞬时切换「Odin 原生图形引擎」与「官方经典网页视图 (WebView)」。

---

## 项目定位

[Pi Roam (`apps/p4`)](https://github.com/earendil-works/pi/tree/main/apps/p4) 拥有极其优秀的本机智能体运行时、多会话隔离进程、权限与工作区模型（Things），以及精细打磨的 macOS SwiftUI 与 Windows WinUI 3 原生窗口外壳。

**`pi-roam-odin`** 在**不修改上游任何一行源码**的前提下，用 **Odin** 与 **WebGPU (`vendor:wgpu`)** 重新设计并实现跨平台原生用户界面 (User Interface, UI) 与交互层：

1. **100% 零分叉纯导入**：上游仓库 [`earendil-works/pi`](https://github.com/earendil-works/pi) 作为只读子模块 (`vendor/pi`) 挂载。后端契约通过 `@earendil-works/p4/v1/*` 官方导出接入；macOS 宿主直接 `import PiKit`；Windows 宿主直接引用 `Pi.Core` 并通过构建系统 (MSBuild) 原样链接 `PiWindow`。
2. **保留官方 Swift / WinUI 3 外壳**：进程生命周期托管、多实例切换器 (`PiSwitcher`)、Radius 远程实例连接、登录遮罩 (`Cover`)、窗口状态恢复与托盘菜单全部沿用官方实现。
3. **双引擎同窗锁步切换**：同一窗口内同时挂载底层经典网页视图与顶层 Odin 原生硬件加速图层。按下 `F5`（macOS 支持 `⌥⌘G`）或点击标题栏按钮即可无闪烁瞬切，双端共享同一登录会话与同一导航路由。

---

## 架构总览

```mermaid
flowchart TB
    subgraph HostWindow["原生外壳窗口 (macOS SwiftUI PiWindow / Windows WinUI 3 PiWindow)"]
        ChromeBar["顶部共享标题栏行 (窗口控制键 + 前进/后退/主页 + PiSwitcher + 重制/经典切换键)"]
        OdinView["顶层：Odin 原生图形层 (CAMetalLayer / SwapChainPanel)\n经典模式下暂停帧调度与交换链呈现 (0% GPU 占用)"]
        ClassicView["底层：官方经典 WebView (WKWebView / WebView2)\n重制模式下隐藏但保持存活，维护权威导航历史与标题栏命中镜像"]
    end

    subgraph PiDaemon["原版 pi-roam 服务端进程 (Node >= 26.3.1)"]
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
│   └── web.tsx                  # 宿主环境探针、F5/⌥⌘G 命令注册、TitleBarItem 按钮与 DOM 命中镜像
├── hosts/
│   ├── macos/                   # macOS 零分叉薄宿主 (SwiftPM 依赖 vendor/pi/apps/p4-mac/PiKit)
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
- **[待办清单与基线 (`docs/todo.md`)](docs/todo.md)**：当前工程进展基线与优先级待办总览。
- **[系统架构设计规范 (`docs/architecture.md`)](docs/architecture.md)**：三端零分叉导入拓扑、双引擎生命周期、输入法编辑器 (Input Method Editor, IME) 与无障碍桥接、渐进式回退机制。
- **[双平面通信协议规范 (`docs/protocol.md`)](docs/protocol.md)**：窗口内控制消息与 `/x/clickpm.odin/stream` 数据帧定义。
- **[架构审计报告与实验清单 (`docs/audit-report.md`)](docs/audit-report.md)**：针对上游源码逐行核验的 14 项阻断修正记录及 8 项平台实测验证点。

---

## 开源许可

本项目采用 [MIT License](LICENSE) 开源；子模块 `vendor/pi` 归属 Earendil Inc.，同样遵循 MIT License。
