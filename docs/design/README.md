# Pi Roam Remastered (`pi-roam-odin`) 定稿 UI 设计交付指南

本目录存放 **Pi Roam Remastered (`pi-roam-odin`)** 最终采纳的交互式桌面端设计稿（由 Claude Code `claude-opus-5-5` `high` 产出）、需求规格与上游 `b525f59` 实景参考截图，作为下一阶段 Odin + `vendor:wgpu` 原生 UI 开发的唯一视觉与交互基准真源。

---

## 核心文件索引

| 文件 / 目录 | 说明 |
| :--- | :--- |
| [`prototype/index.html`](./prototype/index.html) | **定稿交互设计原型（单文件离线可打开，`205 KB`）**：完整覆盖 7 张 `1440×900` 桌面画板，支持 `#board-1` 至 `#board-7` 锚点直达、4 套主题实时切换（`Default Dark/Light`、`Merino Dark/Light`）、`Mica / Acrylic` 背板切换、`macOS / Windows` 窗控切换、`字号 1:1 dp` 切换、三级安全三角实时体验（含 10× 慢放与「演示斜移」）与全链路可操作流程。 |
| [`../design-system.md`](../design-system.md) | **完整工程级设计系统规范 (`Glass-Odin v1.0`)**：含 19+5 语义色彩令牌、OKLab+WCAG 派生公式、三层半透明与无阴影污染毛玻璃管线、`glass_blur.wgsl` 与 `ui_uber.wgsl`（4 条带 `erf` 阴影）完整着色器代码、Odin 浮层入场与 `8dp / 200ms` 安全三角实现代码、11 条缓动曲线及 15 类组件精确度量。 |
| [`../design-tokens.json`](../design-tokens.json) | **机器可读全量设计令牌 JSON**：43 套内置调色板（28 暗 + 15 亮）、毛玻璃参数矩阵、圆角/间距/层级栈与缓动曲线定义。 |
| [`requirements.md`](./requirements.md) | **产品设计需求说明书**：7 张核心画板功能清单、双模切换（重制/经典）约束与评审维度。 |
| [`../upstream-frontend-audit.md`](../upstream-frontend-audit.md) | **上游 `b525f59` 前端全量分析**：82 个新增提交演进、4 大应用、1 全局账户模态路由、10 大会话分屏窗格、3 类协作实体、25 类配置实体与 77 项命令清单（直接对照仓库内 `vendor/pi/apps/p4/` 源码）。 |
| [`screenshots/`](./screenshots/) | **15 张上游 `b525f59` 真实运行 `1440×900` 实景参考截图**（零告警全功能基线，含暗色与亮色对照）。 |

---

## Odin UI 开发落地注意事项（来自定稿设计稿的 4 项工程提示）

1. **中文字号可读性与 `1:1 dp` 基准**：定稿原型默认将中文界面字号在严格 `dp` 规范上微增 `+2px` 以提升汉字锐度，同时保持代码与终端严格 `12px`；原型顶栏内置「字号 1:1 dp」开关可供实现阶段精确对照两套密度。
2. **亮色主题模态暗幕与毛玻璃采样次序**：在亮色主题（`backdrop_lift = 0.4`）下，若全屏暗幕画在毛玻璃采样之前，高斯模糊会把灰黑暗幕吸入玻璃内部导致浮层发灰。Odin `vendor:wgpu` 渲染器必须在绘制暗幕与外阴影**之前**完成 `.Capture` 局部背景拷贝。
3. **品牌矢量图形替换**：原型中的第三方模型提供商徽标目前为字母占位，`ROAM` 字标为系统衬线体占位；工程实现阶段直接替换为正式 SVG 图标资源与上游 `vendor/pi/apps/p4/src/web/public/icons/` 品牌资产。
4. **示例数据替换**：原型中展示的会话标题、耗时数字、代码 Diff 与基准数据均为演示样例，开发时全部接入 [`../protocol.md`](../protocol.md) 定义的 `/x/clickpm.odin/stream` 真实数据平面帧。
