# Pi Roam Remastered (`pi-roam-odin`) 定稿 UI 设计交付指南

本目录存放 **Pi Roam Remastered (`pi-roam-odin`)** 的交互式桌面端设计稿与需求规格，是 Odin + `vendor:wgpu` 原生 UI 开发的唯一视觉与交互基准真源。

- **基线**：上游正式 Release `v1.11.0`（`968e93846`，`apps/roam`）
- **定位**：重制官方自带的核心 GUI，完整可用后再叠加额外的原生 GUI 定制；第三方插件的动态视图与 `html-widgets` 由同窗经典 WebView 承接（`F5` 切换，macOS 另有 `⌥⌘G`，Windows 另有 `Ctrl+Alt+G`）
- **零分叉**：`vendor/pi` 只读，数据流与控制面全部由 `plugin/`（`clickpm.odin`）供给
- **以稿子为准**：代码与设计稿不一致时改代码（[`iterations.md`](../iterations.md) 的 D5）。布局、控件与度量先看 `canvas/`，画布上是静态画面的交互看 `prototype/`，Windows 外壳只看 `canvas/` 的 `Win*` 画板。画板里的会话、模型、费用等是示例内容，不写进代码

---

## 核心文件索引

| 文件 / 目录 | 说明 |
| :--- | :--- |
| [`prototype/index.html`](./prototype/index.html) | **定稿交互设计原型（单文件离线可打开，约 `260 KB`）**：完整覆盖 7 张 `1440×900` 桌面画板，支持 `#board-1` 至 `#board-7` 锚点直达、4 套主题实时切换（`Default Dark/Light`、`Merino Dark/Light`）、`Mica / Acrylic` 背板切换、`macOS / Windows` 窗控切换、`字号 1:1 dp` 切换、三级安全三角实时体验（含 10× 慢放与「演示斜移」）与全链路可操作流程。画板 01 另有「单人 / 协作」切换。 |
| [`canvas/`](./canvas/README.md) | **设计画布源文件（121 张 `.dc.html` 画板）**：由原型拆分的 30 张界面，macOS 与 Windows 两套外壳各一份，另有 30 个组件、元素状态表、基础规范与主题对照，附 `glass-odin.css` 主题变量和四张背板图。需在 Claude 设计画布中查看，交互以原型为准。 |
| [`gap-signoff-v1.11.md`](./gap-signoff-v1.11.md) | **G1–G10 缺口核销对照表**：每项缺口落在哪些画板与文档，以及需要同步给 `plugin/` 和 `odin/src/ui/` 的后续工作。 |
| [`../design-system.md`](../design-system.md) | **完整工程级设计系统规范 (`Glass-Odin v1.0`)**：含 19+5 语义色彩令牌、OKLab+WCAG 派生公式、三层半透明与无阴影污染毛玻璃管线、`glass_blur.wgsl` 与 `ui_uber.wgsl`（4 条带 `erf` 阴影）完整着色器代码、Odin 浮层入场与 `8dp / 200ms` 安全三角实现代码、11 条缓动曲线及 15 类组件精确度量。 |
| [`../design-tokens.json`](../design-tokens.json) | **机器可读全量设计令牌 JSON**：43 套内置调色板（28 暗 + 15 亮）、毛玻璃参数矩阵、圆角/间距/层级栈与缓动曲线定义。 |
| [`../i18n-tokens.json`](../i18n-tokens.json) | **中英文界面文案对照表**：每个键对应 `en` 与 `zh-Hans` 两种文字，中文术语沿用上游官方翻译。画板里的中英混排只是示意，界面文字以此为准。 |
| [`requirements.md`](./requirements.md) | **产品设计需求说明书**：7 张核心画板功能清单、双模切换（重制/经典）约束与评审维度。 |
| [`../upstream-frontend-audit.md`](../upstream-frontend-audit.md) | **上游 `v1.11.0` 前端全量分析**：相对 `b525f59` 的逐模块演进与提交全清单、4 大应用、1 个全局个人设置模态路由、10 大会话分屏窗格、3 类协作实体与配置实体清单（直接对照仓库内 `vendor/pi/apps/roam/` 源码）。 |
| [`screenshots/`](./screenshots/) | **15 张上游 `b525f59` 真实运行 `1440×900` 实景参考截图**（含暗色与亮色对照）。未随 `v1.11.0` 重拍，侧栏、标签栏、Dock、Inbox 等已变化的部分以原型为准。 |

---

## Odin UI 开发落地注意事项（来自定稿设计稿的 5 项工程提示）

1. **中文字号可读性与 `1:1 dp` 基准**：定稿原型默认将中文界面字号在严格 `dp` 规范上微增 `+2px` 以提升汉字锐度，同时保持代码与终端严格 `12px`；原型顶栏内置「字号 1:1 dp」开关可供实现阶段精确对照两套密度。
2. **亮色主题模态暗幕与毛玻璃采样次序**：在亮色主题（`backdrop_lift = 0.4`）下，若全屏暗幕画在毛玻璃采样之前，高斯模糊会把灰黑暗幕吸入玻璃内部导致浮层发灰。Odin `vendor:wgpu` 渲染器必须在绘制暗幕与外阴影**之前**完成 `.Capture` 局部背景拷贝。
3. **品牌矢量图形替换**：原型中的第三方模型提供商徽标目前为字母占位，`ROAM` 字标为系统衬线体占位；工程实现阶段直接替换为正式 SVG 图标资源与上游 `vendor/pi/apps/roam/src/web/public/icons/` 品牌资产。
4. **示例数据替换**：原型中展示的会话标题、耗时数字、代码 Diff 与基准数据均为演示样例，开发时全部接入 [`../protocol.md`](../protocol.md) 定义的 `/x/clickpm.odin/stream` 真实数据平面帧。`v1.11.0` 新增交互所需的协议扩展见 [`gap-signoff-v1.11.md`](./gap-signoff-v1.11.md)。
5. **系统背板上的次级文字**：Acrylic 背板的亮度随壁纸变化，Merino 两套主题的次级文字直接放在 L1 上会低于 `4.5:1`。原型在 L1（Rail、标题栏、标签条、Home）使用加强一档的次级色，数值见 [`design-system.md`](../design-system.md) §7.3。
