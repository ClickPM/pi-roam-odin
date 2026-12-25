# Pi Roam Remastered 原生桌面设计系统与渲染规范 (`Glass-Odin Design System v1.0`)

> **适用目标**：`pi-roam-odin` 跨平台原生桌面客户端（Odin 立即模式 UI + `vendor:wgpu` 硬件渲染，兼容 Windows WinUI 3 与 macOS AppKit 外壳）
> **配套资源**：
> - 机器可读全量令牌：[`design-tokens.json`](./design-tokens.json)（43 套调色板 + 毛玻璃/几何/菜单/缓动常量）
> - 定稿交互设计原型：[`design/prototype/index.html`](./design/prototype/index.html)（7 画板 `1440×900` 离线可交互规范）
> - 设计需求与上游功能盘点：[`design/requirements.md`](./design/requirements.md)、[`upstream-frontend-audit.md`](./upstream-frontend-audit.md)

---

## 目录

1. [设计哲学与分层视觉架构](#1-设计哲学与分层视觉架构)
2. [色彩系统、43 套内置调色板与 OKLab + WCAG 自适应派生算法](#2-色彩系统43-套内置调色板与-oklab--wcag-自适应派生算法)
3. [多层半透明与毛玻璃渲染管线（含完整 WGSL 着色器）](#3-多层半透明与毛玻璃渲染管线含完整-wgsl-着色器)
4. [字体排印、矢量图标与程序化微交互音效](#4-字体排印矢量图标与程序化微交互音效)
5. [几何度量、`layer_index` 空间层级与 4 条带解析高斯阴影 (`erf`)](#5-几何度量layer_index-空间层级与-4-条带解析高斯阴影-erf)
6. [菜单、子菜单与浮层切换交互引擎（含 Odin 参考实现）](#6-菜单子菜单与浮层切换交互引擎含-odin-参考实现)
7. [11 条缓动曲线与 15 类核心 UI 组件全量规范](#7-11-条缓动曲线与-15-类核心-ui-组件全量规范)
8. [`pi-roam-odin` (`Odin` + `vendor:wgpu`) 工程落地架构映射](#8-pi-roam-odin-odin--vendorwgpu-工程落地架构映射)

---

## 1. 设计哲学与分层视觉架构

1. **分层透光景深 (Layered Translucent Depth)**：界面严格划分为三层物理深度，既避免全屏不透明纯色带来的沉闷，也杜绝无节制透底导致的阅读干扰：
   - **L1 系统背板骨架层**：标题栏、左侧导航轨 (`Rail`)、标签栏及分屏窗格之间的 `6 dp` 呼吸缝隙采用 `50%` 主题底色叠染，自然透出底层操作系统云母 (`Mica`) / 亚克力 (`Acrylic`) / macOS 窗口毛玻璃 (`NSVisualEffectView`) 光泽；
   - **L2 实心内容阅读舱**：对话流、代码差异对比 (`Diff`)、文件阅读器与持久终端窗格默认保持 `100%` 不透明 `6 dp` 圆角卡片，在半透骨架上托起清晰悬浮层级并保护亚像素文本锐度；
   - **L3 无阴影污染实时毛玻璃浮层**：右键上下文菜单、多级子菜单、下拉选择器、统一 `⌘K` 命令面板、模态对话框与设置中心统一采用全分辨率可分离高斯毛玻璃（$\sigma = 8\text{ dp}$）与 `1px` 内缩有向距离场 (Signed Distance Field, SDF) 描边。
2. **零冗余镀铬框体 (Zero-Clutter Chrome)**：消除原生标题栏冗余文字与厚重外框；支持窗格顶栏与工具栏按需自动隐藏 (`Auto-Hide`)；全部容器描边严格收敛为 `1px` 内缩圆角描边。
3. **感知对比度守恒 (Perceptual Contrast Conservation)**：通过感知均匀色彩空间 (OKLab Color Space, OKLab) 明度偏移与网页内容无障碍指南 (Web Content Accessibility Guidelines, WCAG) 二分对比度求解器保证任意主题可读性；亮色主题毛玻璃自动施加 `0.4` 档 Rec.709 感知亮度抬升 (`backdrop_lift`)，消除深色背景文字透出导致的浑浊灰感。
4. **零迟滞物理微交互 (Zero-Latency Tactile Micro-Interactions)**：全部浮层在挂载首帧启动 `100 ms` 锚点微缩放入场 (`0.95 -> 1.0`, `Ease_Out_Cubic`)，前 `33 ms` 即显现 `70.4%`；多级子菜单通过实例键控实现切换微入场，并配备 **`8 dp` 后向容差安全瞄准三角形 (`200 ms` 定时唤醒自动切换)**。

```mermaid
flowchart TB
    subgraph Host["L1 操作系统宿主层 (WinUI 3 Mica/Acrylic · macOS NSVisualEffectView)"]
        Backdrop["系统背板材质 (Premultiplied Alpha 交换链)"]
    end

    subgraph UI["Odin 立即模式 UI 引擎 (odin/src/ui/)"]
        Theme["Theme + OKLab/WCAG 色彩派生器"]
        Layout["UI_Box 弹性布局 + layer_index 空间栈"]
        Anim["11 曲线动画器 + 100ms 锚点浮层入场"]
        Menu["多级子菜单实例键控 + 8dp 安全三角 + 200ms 定时唤醒"]
    end

    subgraph GPU["WebGPU 硬件渲染后端 (odin/src/gpu/ · vendor:wgpu)"]
        Split["R_Backdrop_Part 三步无阴影污染分割 (.Capture -> Shadow -> .Draw)"]
        Blur["glass_blur.wgsl: 全分辨率 2-Pass 高斯 + Rec.709 backdrop_lift"]
        Uber["ui_uber.wgsl: 圆角 SDF + 1px 内描边 + 4 条带 erf 解析阴影"]
    end

    Theme --> Layout
    Anim --> Layout
    Menu --> Layout
    Layout --> Split
    Split --> Blur
    Split --> Uber
    Blur --> Backdrop
    Uber --> Backdrop
```

---

## 2. 色彩系统、43 套内置调色板与 OKLab + WCAG 自适应派生算法

### 2.1 `Theme` 语义色彩令牌字典（19 项核心 UI 令牌 + 5 项全局功能令牌）

| 令牌字段 | 语义职责 | `Default Dark` | `Default Light` | `Merino Dark` | `Merino Light` |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `background` | 主阅读舱底色；L1 窗体骨架以 `background_opacity = 0.50` 叠染 | `#14171e` | `#fafafa` | `#0d1117` | `#ffffff` |
| `foreground` | 主内容区与代码阅读基准前景色 | `#d8dee9` | `#1f2328` | `#e6edf3` | `#1f2328` |
| `background_color` | 额外全局罩染层（默认全透明 `#00000000`） | `#00000000` | `#00000000` | `#00000000` | `#00000000` |
| `surface_color` | **浮层卡片基底色**（毛玻璃态乘以 `0.60` 或 `0.80` Alpha） | `#262626` | `#e6e6e9` | `#0b0e13` | `#f9f9f9` |
| `surface_hover_color` | 非毛玻璃态卡片/列表悬停底色 | `#333333` | `#d7d7dc` | `#15191e` | `#f0f0f0` |
| `divider_color` | **全局 `1px` 分割线与全部毛玻璃浮层 `1px` 内描边** | `#404040` | `rgba(0,0,0,0.20)` | `#3c4249` | `#d7d8d9` |
| `text_color` | 一级标题、正文、激活标签与菜单主文字 | `#ffffff` | `#111318` | `#e6edf3` | `#1f2328` |
| `text_muted_color` | 二级说明、快捷键提示、非激活标签（WCAG $\ge 4.5:1$） | `#d1d1db` | `#464a52` | `#797f87` | `#6d7074` |
| `overlay_tint_color` | **半透明交互叠色母色**（按钮/毛玻璃菜单悬停注入 `0.06..0.18` Alpha） | `#ffffff` | `#000000` | `#e6edf3` | `#1f2328` |
| `accent_color` | 品牌强调色（主按钮、激活态、活动窗格边框、收件箱未读点） | `#5b9cff` | `#0969da` | `#2f81f7` | `#0969da` |
| `scrollbar_bar_color` | 滚动条滑块常态颜色 | `#474747` | `#a9abb0` | `#3c4249` | `#d7d8d9` |
| `scrollbar_active_color` | 滚动条滑块悬停/拖拽态颜色 | `#a3a3a3` | `#6a6d74` | `#494e56` | `#a8aaad` |
| `tooltip_background_color` | 工具提示 (`Tooltip`) 不透明底色 | `#2b2b2b` | `#ffffff` | `#1a1e24` | `#ffffff` |
| `tooltip_border_color` | 工具提示 `1px` 内描边色 | `#454545` | `#a9abb0` | `#3c4249` | `#d7d8d9` |
| `tooltip_text_color` | 工具提示主文案颜色 | `#d0d0d0` | `#111318` | `#e6edf3` | `#1f2328` |
| `tooltip_alt_text_color` | 工具提示右侧快捷键标签颜色 | `#8a8a8a` | `#50545c` | `#797f87` | `#6d7074` |
| `cursor` / `cursor_text` | 插入符主体色与块状光标覆盖反色 | 跟随配置 | 跟随配置 | `#2f81f7` / `#6fc1ff` | `#0969da` / `#3c9cff` |
| `terminal_selection_background` | 终端文本选区底色 | `#3a588c` | `#b6d5fb` | `#e6edf3` | `#1f2328` |

**5 项跨主题恒定功能令牌**：

| 令牌名 | 精确值 | 视觉职责 |
| :--- | :---: | :--- |
| `danger_color` | `v4(0.86, 0.15, 0.18, 1.0)` (`#db262e`) | 危险确认按钮、删除项、报错徽标 |
| `outline_color` | `#2f6feb` | 键盘焦点环 (`Focus Ring`)、输入框激活态 `1px` 描边 |
| `highlight_color` | `rgba(255, 214, 10, 0.45)` | 命令面板与正文搜索命中词高亮 |
| `selection_background` | `#1b3fa2` | 原生 UI 输入框文本选区底色 |
| `selection_foreground` | `#ffffff` | 原生 UI 输入框文本选区前景色 |

### 2.2 OKLab + WCAG 自动色彩派生算法

支持从任意自定义主背景色及 16 个美国国家标准学会 (American National Standards Institute, ANSI) 终端色槽位自动合成全套 UI 令牌：

1. **暗/亮色自动判定阈值 (`Y = 0.21`)**：
   $$Y_{\text{bg}} = 0.2126 \cdot R_{\text{bg}}^{2.2} + 0.7152 \cdot G_{\text{bg}}^{2.2} + 0.0722 \cdot B_{\text{bg}}^{2.2}$$
   $Y_{\text{bg}} < 0.21$ 判定为 `Dark`，$Y_{\text{bg}} \ge 0.21$ 判定为 `Light`。
2. **OKLab 明度阶梯与色度阻尼**：在 OKLab 空间 $(L, a, b)$ 调整明度至 $L'$ 时，对色度 $(a, b)$ 乘以阻尼系数 $d(L') = \max(0.72, 1.0 - 0.32 \cdot |L' - 0.5|)$ 避免极明/极暗溢色：
   - `surface_color`：$L' = \text{clamp}(L_{\text{bg}} - 0.018, 0, 1)$；
   - `surface_hover_color`：暗色 $L' = L_{\text{surface}} + 0.070$，亮色 $L' = L_{\text{surface}} - 0.035$，校验 WCAG 对比度 $\ge 1.08:1$；
   - `tooltip_background_color`：暗色 $L' = L_{\text{bg}} + 0.030$，亮色 $L' = L_{\text{bg}} - 0.030$。
3. **WCAG 对比度二分目标**：沿 OKLab 明度轴二分搜索命中目标对比度：
   - `divider_color` / `scrollbar_bar_color`：暗色 `1.70:1`，亮色 `1.30:1`（`tooltip_border_color` 在 `divider_color` 基础上再偏 `+0.018`）；
   - `scrollbar_active_color`：`2.10:1`；
   - `text_muted_color` / `tooltip_alt_text_color`：`4.50:1`（AA 级正文底线）；
   - `adaptive_color_palette` 自适应终端 16 色：对比度低于 `1.50:1` 时自动沿 $L$ 轴推离背景。

> 全部 **43 套内置调色板**（28 套暗色 + 15 套亮色，含完整 19 项 UI 色与 16 项 ANSI 色）均结构化保存在 [`design-tokens.json`](./design-tokens.json)。

---

## 3. 多层半透明与毛玻璃渲染管线（含完整 WGSL 着色器）

### 3.1 7 大毛玻璃表面参数矩阵

所有启用毛玻璃的浮层共享统一的物理像素模糊标准差 $\sigma_{\text{px}} = \text{round}(8.0 \times \text{dpi\_scale})$；当表面色相对亮度 $Y_{\text{surface}} \ge 0.21$（亮色主题）时自动注入 `backdrop_lift = 0.4`（暗色为 `0.0`）：

| 浮层组件 | 基底色 | 模糊 $\sigma$ | `bg_alpha_scale` | 亮色 `lift` | 圆角 | 内描边 | 外投影 `(offsetY, blur, color)` | `layer_index` |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- | :--- | :---: |
| **右键菜单与多级子菜单** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `6 dp` | `1px divider_color` | `(6dp, 16dp, rgba(0,0,0,0.50))` | `1008` |
| **下拉选择器弹层** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `6 dp` | `1px divider_color` | `(4dp, 12dp, rgba(0,0,0,0.30))` | `1005` |
| **⌘K 命令面板** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `10 dp` | `1px divider_color` | `(8dp, 24dp, rgba(0,0,0,0.35))` + `0.35` 暗幕 | `1002` |
| **通用模态对话框** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `10 dp` | `1px divider_color` | `(8dp, 24dp, rgba(0,0,0,0.35))` + `0.45` 暗幕 | `1002` |
| **设置中心对话框** | `surface_color` | `8 dp` | **`max(bg_opacity, 0.80)`** | `0.4` / `0.0` | `10 dp` | `1px divider_color` | `(8dp, 24dp, rgba(0,0,0,0.35))` + `0.45` 暗幕 | `1003` |
| **上传/活动气泡卡片** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `8 dp` | `1px divider_color` | `(6dp, 18dp, rgba(0,0,0,0.35))` | `1005` |
| **引导大卡片** | `surface_color` | `8 dp` | **`0.60`** | `0.4` / `0.0` | `10 dp` | `1px divider_color` | `(8dp, 24dp, rgba(0,0,0,0.35))` | 主页面顶层 |

> [!IMPORTANT]
> **亮色主题模态暗幕与毛玻璃采样顺序约束**：模态框或命令面板开启暗幕 (`scrim`) 时，**必须先在暗幕绘制之前执行 `.Capture` 洁净背景采样**（或将暗幕限制在浮层区域之外），否则毛玻璃会吸入全屏黑灰暗幕导致亮色毛玻璃发灰变脏。

### 3.2 无阴影自污染三步分离渲染管线 (`R_Backdrop_Part`)

```mermaid
sequenceDiagram
    participant Scene as 离屏主场景纹理 (scene_color_tex)
    participant Src as 局部拷贝纹理 (blur_src_tex)
    participant Temp as 水平模糊缓冲 (blur_temp_tex)

    Note over Scene,Temp: 针对任意同时带外阴影与毛玻璃的浮层 UI_Box
    Scene->>Src: 1. Capture 拷贝: 仅复制 [rect ± ceil(3σ)] 局部区域 (阴影落地前洁净背景)
    Src->>Temp: 1b. Pass 1 水平 1D 高斯模糊 (is_final = 0, Scissor = [x0, y0-R, x1, y1+R])
    Scene->>Scene: 2. 绘制 4 条带 erf() 解析高斯外阴影 (ui_uber.wgsl)
    Temp->>Scene: 3. Draw 阶段: Pass 2 垂直高斯 + 圆角 SDF 裁剪 + Rec.709 backdrop_lift + box.opacity
    Scene->>Scene: 4. 叠涂半透明 surface_color + 1px 内缩 divider_color 描边 + 绘制子控件
```

**全分辨率局部裁剪 + Rec.709 感知提亮精确数学**：
- 支撑半径 $R = \lceil 3\sigma \rceil$，自然底高斯权重 $w(i) = \exp\left(-\frac{i^2}{2\sigma^2}\right)$，全程保持 `1:1` 物理分辨率（不降采样，杜绝窗口/列表移动时的双线性闪烁摩尔纹）。
- 亮色提亮因子采用基 2 指数衰减：
  $$k = 2^{-2 \cdot \max(0,\; \text{lift})}, \qquad Y = 0.2126 R + 0.7152 G + 0.0722 B$$
  $$Y' = 1 - (1 - Y)k, \qquad \text{RGB}_{\text{out}} = \text{clamp}\bigl(Y' + (\text{RGB} - Y)\sqrt{k},\; 0,\; 1\bigr)$$
  当亮色主题 $\text{lift} = 0.4$ 时，$k \approx 0.57435$、$\sqrt{k} \approx 0.75786$：纯黑底层像素被抬升至 `42.6%` 柔和浅灰，同时保留 `75.8%` 底层色度活力，既不遮干扰文字阅读又绝不发死灰。
- 亚像素文本抗锯齿边界：当内容区开启透明且 `background_opacity < 0.50` 时，自动关闭亚像素红绿蓝三通道渲染并回退预乘灰度覆盖率抗锯齿，消除半透边缘彩边。

### 3.3 面向 `vendor:wgpu` 的完整 WGSL 毛玻璃着色器 (`glass_blur.wgsl`)

```wgsl
// odin/src/gpu/shaders/glass_blur.wgsl

struct BlurUniforms {
    u_step:   vec4<f32>, // .xy = (1.0 / tex_w, 0.0) 或 (0.0, 1.0 / tex_h)
    u_params: vec4<f32>, // .x = sigma_px, .y = box_opacity, .z = is_final (0 或 1), .w = backdrop_lift
    u_rect:   vec4<f32>, // (x0, y0, x1, y1) 物理像素坐标
    u_radius: vec4<f32>, // (r_tl, r_tr, r_br, r_bl) 物理像素圆角半径
    u_size:   vec4<f32>, // .xy = (tex_w, tex_h) 物理像素尺寸
};

@group(0) @binding(0) var<uniform> u: BlurUniforms;
@group(0) @binding(1) var u_tex: texture_2d<f32>;
@group(0) @binding(2) var u_samp: sampler;

struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> VsOut {
    let bx = f32((vid & 2u) != 0u);
    let by = f32((vid & 1u) != 0u);
    var out: VsOut;
    out.uv  = vec2<f32>(bx, by);
    out.pos = vec4<f32>(bx * 2.0 - 1.0, 1.0 - by * 2.0, 0.0, 1.0);
    return out;
}

fn select_corner_radius(d: vec2<f32>, r: vec4<f32>) -> f32 {
    let pair = select(r.yz, r.xw, d.x < 0.0);
    return select(pair.y, pair.x, d.y < 0.0);
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let sigma = max(u.u_params.x, 0.001);
    let support = i32(ceil(3.0 * sigma));
    let two_sigma_sq = 2.0 * sigma * sigma;

    var acc = vec4<f32>(0.0);
    var w_sum = 0.0;
    for (var i: i32 = -support; i <= support; i = i + 1) {
        let fi = f32(i);
        let w = exp(-(fi * fi) / two_sigma_sq);
        let sample_uv = in.uv + u.u_step.xy * fi;
        acc += textureSampleLevel(u_tex, u_samp, sample_uv, 0.0) * w;
        w_sum += w;
    }
    let blurred = acc / max(w_sum, 1e-6);

    if (u.u_params.z <= 0.5) {
        return blurred;
    }

    let center = (u.u_rect.xy + u.u_rect.zw) * 0.5;
    let half_size = (u.u_rect.zw - u.u_rect.xy) * 0.5;
    let p_rel = in.uv * u.u_size.xy - center;
    let r = select_corner_radius(p_rel, u.u_radius);

    let q = abs(p_rel) - half_size + vec2<f32>(r);
    let sdf = min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
    let edge_alpha = clamp(0.5 - sdf, 0.0, 1.0);

    let lift = max(0.0, u.u_params.w);
    let k = exp2(-2.0 * lift);
    let y_luma = dot(blurred.rgb, vec3<f32>(0.2126, 0.7152, 0.0722));
    let y_lifted = 1.0 - (1.0 - y_luma) * k;
    let rgb_out = clamp(vec3<f32>(y_lifted) + (blurred.rgb - vec3<f32>(y_luma)) * sqrt(k), vec3<f32>(0.0), vec3<f32>(1.0));
    let final_alpha = edge_alpha * u.u_params.y;

    return vec4<f32>(rgb_out * final_alpha, final_alpha);
}
```

---

## 4. 字体排印、矢量图标与程序化微交互音效

### 4.1 跨平台字体栈与 5 级字号阶梯

- **UI 界面字体栈**：macOS 通过 CoreText/CoreGraphics（`font_darwin.odin`）使用 `SF Pro Text`、`PingFang SC`；Windows 通过 Win32 GDI（`font_windows.odin`）为非等宽界面文字按字符加载可变字体命名实例 `Segoe UI Variable Text` 与 `Segoe UI Variable Text Semibold`（`GetTextFaceW` 校验实际选中的字体名，`GetGlyphOutlineW` 4× 横向超采样 + 4 相位 `1/4 px` 亚像素定位 + 设计单位无舍入步进），汉字（`Microsoft YaHei`）、符号（`Segoe UI Symbol`）、等宽字体及缺失字形逐字符回落到 `stb_truetype`；系统缺失 `SegUIVar.ttf`（如 Windows 10）或 GDI 初始化任一步失败时整体退回 `stb_truetype` 的 `Segoe UI`（`segoeui.ttf` / `seguisb.ttf`）。选择 GDI 而非 DirectWrite 是因为 Odin 标准库无现成 DirectWrite COM 绑定，且 GDI 能直接按名称选到可变字体的固定实例。设计稿原型默认内嵌 `HarmonyOS Sans SC`。
- **等宽字体栈**：macOS `SF Mono` / `Menlo`；Windows `Cascadia Mono`, `Consolas`, `Lucida Console`（经 `stb_truetype`）。
- **代码与等宽字体栈**：`Cascadia Mono`, `SF Mono`, `JetBrains Mono`, `Symbols Nerd Font` 回退。
- **字号阶梯**（注意：在中文高密度界面中，原生渲染可将 UI 正文微调 `+1~2 dp` 提升汉字清晰度，代码与终端严格保持 `12 dp`）：
  - `8.5 dp`：标签快捷键角标、迷你徽标
  - `9.0 dp`：快捷键键帽、工具提示副文案、分组大写标题
  - **`10.0 dp`（纯拉丁 UI 基准；中文环境建议 `11~12 dp`）**：侧边栏树、右键菜单项、下拉选项、小号/默认按钮、窗格顶栏
  - `11.0 dp`：大号按钮、模态框正文、设置表单标签、命令面板列表项
  - **`12.0 dp`（内容与代码基准）**：对话正文、代码 Diff、终端与多行编辑器

### 4.2 矢量图标与程序化微触感音效

- **双轨图标体系**：全量 UI 图标统一 `1.5 px` 圆头线性风格（`Lucide` 体系）；高频微控件（菜单勾选折线 `1.5 dp`、单选圆点半径 `2.5 dp`、下拉 `120 ms` 旋转折线箭头）直接由矢量几何生成，杜绝位图旋转模糊。
- **程序化实时合成微音效**（可选增强，零静态音频文件体积）：
  - `Tap`（微动点按）：`880 Hz` (`2ms`) + `2428.8 Hz` (`1ms`) + `4752 Hz` (`1ms`) 三频瞬态叠加；
  - `Loading` (`C4 -> G4`)、`Attention` (`E5 + A5`)、`Success` (`C5 -> E5 -> G5`)、`Warning` (`D4 + F4`)、`Error` (`E3 -> C3`)、`Ready` (`A4 + E5`)。

---

## 5. 几何度量、`layer_index` 空间层级与 4 条带解析高斯阴影 (`erf`)

### 5.1 圆角、间距与 Z 轴层级栈

- **圆角 6 档**：`2 dp`（滚动条滑块） / `4 dp`（菜单项、小按钮、Tooltip、内嵌搜索框、键帽） / **`6 dp`（系统主圆角：菜单外框、下拉弹层、默认按钮、输入框、分屏窗格）** / `7 dp`（大号按钮） / `8 dp`（吐司、气泡浮层、悬浮栏） / **`10 dp`（命令面板、模态对话框、设置中心）**。
- **`layer_index` 层级栈**：主工作区 `0` < 悬浮窗格 `100..500` < 模态对话框 & ⌘K 命令面板 `1002` < 设置中心 `1003` < 下拉弹层 & 气泡卡片 `1005` < 工具提示 `1007` < 右键上下文与多级子菜单 `1008` < 全局吐司 `1009`。

### 5.2 4 条带阿布拉莫维茨-斯特根 (`erf`) 解析高斯阴影着色器 (`ui_uber.wgsl`)

无需离屏阴影贴图，单遍完成圆角矩形填充、四角渐变、`1px` 内缩描边与高保真高斯外投影：

```wgsl
// odin/src/gpu/shaders/ui_uber.wgsl

struct UiGlobals {
    window_size: vec2<f32>,
    _pad:        vec2<f32>,
};

@group(0) @binding(0) var<uniform> g: UiGlobals;

struct QuadInstance {
    @location(0) dst_rect:         vec4<f32>, // (x0, y0, x1, y1) 物理像素外包围盒(含 1.5*softness 外扩)
    @location(1) color_tl:         vec4<f32>,
    @location(2) color_bl:         vec4<f32>,
    @location(3) color_tr:         vec4<f32>,
    @location(4) color_br:         vec4<f32>,
    @location(5) box_center:       vec2<f32>,
    @location(6) box_half_size:    vec2<f32>,
    @location(7) corner_radii:     vec4<f32>, // (TL, TR, BR, BL)
    @location(8) border_thickness: f32,       // 0.0 = 填充/阴影, >0.0 = 内缩圆角描边
    @location(9) softness:         f32,       // 0.0 = 锐利 1px SDF AA, >1.0 = 高斯阴影直径 (2*sigma)
};

struct VsOut {
    @builtin(position) pos:      vec4<f32>,
    @location(0) p_px:           vec2<f32>,
    @location(1) color:          vec4<f32>,
    @location(2) box_center:     vec2<f32>,
    @location(3) box_half_size:  vec2<f32>,
    @location(4) corner_radii:   vec4<f32>,
    @location(5) params:         vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32, inst: QuadInstance) -> VsOut {
    let bx = f32((vid & 2u) != 0u);
    let by = f32((vid & 1u) != 0u);
    let px = mix(inst.dst_rect.x, inst.dst_rect.z, bx);
    let py = mix(inst.dst_rect.y, inst.dst_rect.w, by);
    let c_top = mix(inst.color_tl, inst.color_tr, bx);
    let c_bot = mix(inst.color_bl, inst.color_br, bx);

    var out: VsOut;
    out.p_px          = vec2<f32>(px, py);
    out.color         = mix(c_top, c_bot, by);
    out.box_center    = inst.box_center;
    out.box_half_size = inst.box_half_size;
    out.corner_radii  = inst.corner_radii;
    out.params        = vec2<f32>(inst.border_thickness, inst.softness);

    out.pos = vec4<f32>((px / g.window_size.x) * 2.0 - 1.0, 1.0 - (py / g.window_size.y) * 2.0, 0.0, 1.0);
    return out;
}

fn erf_cdf(z: vec2<f32>) -> vec2<f32> {
    let s = sign(z);
    let a = abs(z);
    let poly = 1.0 + a * (0.278393 + a * (0.230389 + a * 0.078108));
    let poly2 = poly * poly;
    let poly4 = poly2 * poly2;
    return (s - s / poly4) * 0.5 + 0.5;
}

fn pick_radius(d: vec2<f32>, radii: vec4<f32>) -> f32 {
    let pair = select(radii.yz, radii.xw, d.x < 0.0);
    return select(pair.y, pair.x, d.y < 0.0);
}

fn rounded_box_sdf(d: vec2<f32>, half_ext: vec2<f32>, r: f32) -> f32 {
    let q = abs(d) - half_ext + vec2<f32>(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let border_t = in.params.x;
    let softness = in.params.y;
    let pad = max(softness * 2.0 - 1.0, 0.0);
    let d = in.p_px - in.box_center;
    let half_ext = in.box_half_size - vec2<f32>(pad);
    let r = pick_radius(d, in.corner_radii);
    let outer_sdf = rounded_box_sdf(d, half_ext, r);

    var shape_alpha = 0.0;
    if (softness > 0.0) {
        let sigma = 0.5 * softness;
        let inv_sqrt2_sigma = 0.70710678 / sigma;
        let two_sigma_sq = 2.0 * sigma * sigma;
        let norm_y = 1.25331414 * softness;

        let y_lo = max(d.y - half_ext.y, -1.5 * softness);
        let y_hi = min(d.y + half_ext.y,  1.5 * softness);
        let span = max(0.0, y_hi - y_lo);
        let dy = span * 0.25;
        var y_s = y_lo + span * 0.125;
        let inner_half = half_ext - vec2<f32>(r);

        var integral = 0.0;
        for (var i: i32 = 0; i < 4; i = i + 1) {
            let dy_box = min(0.0, inner_half.y - abs(d.y - y_s));
            let x_chord = inner_half.x + sqrt(max(0.0, r * r - dy_box * dy_box));
            let z = (vec2<f32>(d.x) + vec2<f32>(-x_chord, x_chord)) * inv_sqrt2_sigma;
            let cdf = erf_cdf(z);
            integral += (cdf.y - cdf.x) * (exp(-(y_s * y_s) / two_sigma_sq) / norm_y) * dy;
            y_s += dy;
        }
        shape_alpha = mix(clamp(0.5 - outer_sdf, 0.0, 1.0), integral, clamp(softness - 1.0, 0.0, 1.0));
    } else {
        shape_alpha = clamp(0.5 - outer_sdf, 0.0, 1.0);
    }

    var border_mask = 1.0;
    if (border_t > 0.0) {
        let inner_half = half_ext - vec2<f32>(border_t);
        let max_r = min(inner_half.x, inner_half.y);
        let inner_radii = min(vec4<f32>(max_r), max(in.corner_radii - vec4<f32>(border_t), vec4<f32>(0.0)));
        border_mask = clamp(rounded_box_sdf(d, inner_half, pick_radius(d, inner_radii)) + 0.5, 0.0, 1.0);
    }

    let final_a = in.color.a * shape_alpha * border_mask;
    return vec4<f32>(in.color.rgb * final_a, final_a);
}
```

---

## 6. 菜单、子菜单与浮层切换交互引擎（含 Odin 参考实现）

### 6.1 统一锚点微缩放入场 (`100 ms` `Ease_Out_Cubic`)

- **曲线**：$f(t) = 1 - (1 - t)^3$，前 `33 ms` 内即完成 `70.4%` 缩放与淡入，零阻塞体感。
- **毛玻璃同步淡入**：缩放期间 `box.opacity` 同步传入 `glass_blur.wgsl` 的 `u_params.y`，矩形、圆角、阴影、毛玻璃采样框与文字围绕归一化锚点同步过渡。

| 浮层类型 | 归一化缩放锚点 `anchor` | 缩放区间 | 时长 |
| :--- | :---: | :---: | :---: |
| 右键上下文菜单与多级子菜单 | `(0.0, 0.0)`（靠右翻转时 `(1.0, 0.0)`） | `0.95 -> 1.00` | **`100 ms`** |
| 下拉选择器弹层 (`Dropdown`) | `(0.5, 0.0)`（配右侧箭头 `120 ms` 旋转 `180°`） | `0.95 -> 1.00` | **`100 ms`** |
| ⌘K 命令面板 (`CommandPalette`) | `(0.5, 0.0)` | `0.95 -> 1.00` | **`100 ms`** |
| 模态框与设置中心 (`Modal` / `Settings`) | `(0.5, 0.5)` | `0.96 -> 1.00` | **`100 ms`** |
| 底部吐司通知 (`Toast`，距底边 `24 dp`) | `(0.5, 1.0)` | `0.95 -> 1.00` | **`150 ms`** |

### 6.2 多级子菜单键控瞬切 + `8 dp` 安全瞄准三角形 + `200 ms` 定时唤醒

1. **切片/内容实例键控**：每级菜单以 `(level_index, items_id)` 作为 `UI_Key`。停留同一子菜单时完全静止；切换至兄弟项的新子菜单时因 `items_id` 改变自动触发 `100 ms` `0.95 -> 1.0` 微缩放入场。
2. **`8 dp` 后向容差安全三角与 `200 ms` 定时唤醒**：
   - 子菜单在右侧展开时，顶点取 `(aim_point.x - 8dp * scale, aim_point.y)` 连向子菜单左上/左下角（左侧展开时取 `+8dp * scale` 连向右上/右下角）；
   - 光标在三角形内向子菜单推进时刷新 `aim_point` 与 `aim_timestamp_s` 并锁定父级不误切；
   - 进入锁定态的同时向宿主注册 `aim_timestamp_s + 0.200s` 的**单次硬件定时器唤醒**——用户将光标停在兄弟项上静止满 `200 ms` 时自动触发重绘切换，无需再晃动鼠标；若光标垂直离开安全三角则 `0 ms` 即时切换。
3. **毛玻璃感知悬停流光**：菜单项高 `24 dp`、圆角 `4 dp`；毛玻璃开启时悬停填充 **`rgba(overlay_tint_color.rgb, 0.12)`**，关闭时回退实心 `surface_hover_color`；禁用文字取 `lerp(text_muted_color, surface_color, 0.50)`；长菜单内置 `4 dp` 顶部搜索过滤框。

```odin
package pi_odin_ui

Vec2 :: [2]f32
Rect :: struct { x0, y0, x1, y1: f32 }

Popup_Reveal_State :: struct {
    scale:   f32,
    opacity: f32,
    layered: bool,
}

Safe_Triangle_Tracker :: struct {
    active_parent_idx: int,
    has_open_submenu:  bool,
    submenu_on_left:   bool,
    submenu_rect:      Rect,
    aim_point:         Vec2,
    aim_timestamp_s:   f64,
}

SAFE_TRIANGLE_FORGIVENESS_DP :: 8.0
SAFE_TRIANGLE_TIMEOUT_S      :: 0.200
POPUP_REVEAL_DURATION_S      :: 0.100

ease_out_cubic :: #force_inline proc(t: f32) -> f32 {
    u := 1.0 - clamp(t, 0.0, 1.0)
    return 1.0 - u * u * u
}

eval_popup_reveal :: proc(
    elapsed_s:           f64,
    is_modal:            bool = false,
    duration_s:          f64  = POPUP_REVEAL_DURATION_S,
    animations_disabled: bool = false,
) -> Popup_Reveal_State {
    if animations_disabled || elapsed_s >= duration_s {
        return Popup_Reveal_State{scale = 1.0, opacity = 1.0, layered = false}
    }
    t := ease_out_cubic(f32(elapsed_s / max(duration_s, 1e-4)))
    s0: f32 = is_modal ? 0.96 : 0.95
    return Popup_Reveal_State{scale = s0 + (1.0 - s0) * t, opacity = t, layered = true}
}

point_in_triangle :: proc(p, a, b, c: Vec2) -> bool {
    cross_z :: #force_inline proc(p1, p2, p3: Vec2) -> f32 {
        return (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
    }
    d1, d2, d3 := cross_z(p, a, b), cross_z(p, b, c), cross_z(p, c, a)
    return !(((d1 < 0) || (d2 < 0) || (d3 < 0)) && ((d1 > 0) || (d2 > 0) || (d3 > 0)))
}

update_menu_safe_triangle :: proc(
    tr:          ^Safe_Triangle_Tracker,
    hovered_idx: int,
    cursor:      Vec2,
    now_s:       f64,
    dpi_scale:   f32,
) -> (resolved_idx: int, schedule_wakeup_at_s: f64) {
    if !tr.has_open_submenu || hovered_idx == tr.active_parent_idx || hovered_idx < 0 {
        tr.aim_point = cursor
        tr.aim_timestamp_s = now_s
        return hovered_idx >= 0 ? hovered_idx : tr.active_parent_idx, 0
    }

    forgiveness := SAFE_TRIANGLE_FORGIVENESS_DP * max(dpi_scale, 1.0)
    apex, c_top, c_bot: Vec2
    progressing: bool
    if !tr.submenu_on_left {
        apex = {tr.aim_point.x - forgiveness, tr.aim_point.y}
        c_top, c_bot = {tr.submenu_rect.x0, tr.submenu_rect.y0}, {tr.submenu_rect.x0, tr.submenu_rect.y1}
        progressing = cursor.x > tr.aim_point.x + 0.5
    } else {
        apex = {tr.aim_point.x + forgiveness, tr.aim_point.y}
        c_top, c_bot = {tr.submenu_rect.x1, tr.submenu_rect.y0}, {tr.submenu_rect.x1, tr.submenu_rect.y1}
        progressing = cursor.x < tr.aim_point.x - 0.5
    }

    if point_in_triangle(cursor, apex, c_top, c_bot) {
        if progressing {
            tr.aim_point, tr.aim_timestamp_s = cursor, now_s
        }
        deadline := tr.aim_timestamp_s + SAFE_TRIANGLE_TIMEOUT_S
        if now_s < deadline {
            return tr.active_parent_idx, deadline
        }
    }

    tr.active_parent_idx = hovered_idx
    tr.aim_point, tr.aim_timestamp_s = cursor, now_s
    return hovered_idx, 0
}
```

---

## 7. 11 条缓动曲线与 15 类核心 UI 组件全量规范

### 7.1 11 条缓动曲线表（默认时长 `150 ms`，默认 `Ease_Out_Cubic`）

| ID | 名称 | 公式 ($t \in [0, 1]$) | 典型用途 |
| :---: | :--- | :--- | :--- |
| `0` | `Linear` | $t$ | 进度条采样、均匀渐变 |
| `1` | `Ease_In_Quad` | $t^2$ | 退场收起 |
| `2` | `Ease_Out_Quad` | $1 - (1 - t)^2$ | 悬停底色微过渡 |
| `3` | `Ease_In_Out_Quad` | $t < 0.5 ? 2t^2 : 1 - (-2t+2)^2/2$ | Toggle 开关滑移 |
| `4` | `Ease_In_Cubic` | $t^3$ | 模态暗幕卸载 |
| `5` | `Ease_In_Out_Cubic` | $t < 0.5 ? 4t^3 : 1 - (-2t+2)^3/2$ | 侧边栏折叠/展开宽度 |
| **`6`** | **`Ease_Out_Cubic`** | **$1 - (1 - t)^3$** | **所有菜单/下拉/命令面板/模态框 `100 ms` 入场、箭头 `120 ms`、吐司 `150 ms`** |
| `7` | `Ease_Out_Quart` | $1 - (1 - t)^4$ | 大跨度分屏落位 |
| **`8`** | **`Smooth`（临界阻尼弹簧）** | **$\dfrac{1 - (1 + 2\pi t)e^{-2\pi t}}{0.98639905}$** | **物理自然阻尼跟随（$\omega_0 = 2\pi$，在 $t=1$ 严格归 `1`）** |
| `9` | `Ease_Out_Expo` | $t \ge 1 ? 1 : 1 - 2^{-10t}$ | 快速定位高亮闪烁 |
| `10` | `Continuous` | $\text{lerp}(x, x_{\text{target}}, 1 - e^{-k \Delta t})$ | 平滑滚动、光标拖尾与活动窗格焦点框滑动 |

### 7.2 15 类核心 UI 组件度量速查

1. **Titlebar**：macOS `Default/Expanded = 38 dp`、`Compact = 32 dp`，Windows `48 dp`（见 §7.4），实际高度以宿主上报的安全区为准；右侧只放「重制 / 经典」与账户；无粗底线，透出 L1 `0.50` 云母背板；预留平台原生窗控区。
2. **Tab Bar & Icon Cards**：水平宽 `64..192 dp`（上限对应上游 `12rem`，原为 `80..240 dp`），末标签后紧贴 `+`；侧栏行高 `32 dp`（双行 `44 dp`）；左侧可叠放最多 `3` 枚扇形应用卡（偏移 `+0.4x / -0.25y`、景深缩小 `15%`）；修饰键长按 `700 ms` 显示 `8.5 dp` 快捷键角标。
3. **Sidebar Rail**：可拖拽调宽并支持收起为极窄图标轨；顶部 `New`、`Search` 两个整行，树节点悬停以 `⋯` 替代时间/状态点；底栏 Home（彩色标志）+ 折叠 + Inbox（`6px` 蓝点）+ Things 三态 + Settings。度量见 §7.3。
4. **Pane 分屏窗格**：`Comfortable` 间距 `6 dp`、圆角 `6 dp`、内边距 `10 × 6 dp`，非激活窗格支持 `0.35` 柔和压暗；焦点边框支持 `Fade` / `Move` 动画。
5. **Button**：`Small (22dp, r=4)` / `Default (28dp, r=6)` / `Large (34dp, r=7)`；`overlay_tint` 透明度阶梯 `0.06`（次级常态）/ `0.10`（幽灵悬停）/ `0.12`（默认与玻璃菜单悬停）/ `0.18`（按下）；主操作按钮用 `accent_color`，危险操作用 `danger_color`。
6. **Text Input & Composer**：圆角 `6 dp`，常态 `1px divider_color`，焦点态 `1px outline_color` (`#2f6feb`)，选区 `#1b3fa2`；支持 `@` 提及胶囊、附件卡片与发送模式下拉菜单。
7. **Dropdown**：触发器 `28 dp` 高、`6 dp` 圆角、`120 ms` 旋转箭头；弹层 `layer 1005`、`8 dp` 毛玻璃、`0.60` Alpha、`(0.5, 0)` `100 ms` 展开。
8. **Context Menu & Submenu**：`layer 1008`、`6 dp` 外圆角、`4 dp` 内边距、`24 dp` 行高、`4 dp` 项圆角、`rgba(overlay_tint, 0.12)` 悬停流光、内置顶部即时搜索框、`8 dp / 200 ms` 安全三角。
9. **Command Palette (`⌘K`)**：`layer 1002`、全屏 `0.35` 暗幕（毛玻璃在暗幕前采样）、宽 `560 dp`、`10 dp` 圆角、`44 dp` 顶部搜索栏支持面包屑 Chip 栈、实时过滤与主题悬停实时预览。
10. **Modal & Settings Dialog**：全屏 `0.45` 暗幕、`10 dp` 圆角、`(0.5, 0.5)` `0.96 -> 1.0` `100 ms` 入场；普通模态 `0.60` Alpha (`layer 1002`)，双栏设置中心 `max(bg_opacity, 0.80)` (`layer 1003`)。
11. **Inbox Split View**：左侧 `Waiting for me`（数字徽标）/ `History` 36 dp 下划线页签列表（与 Session Info 共用）+ 悬停快捷拒绝与 `5 s` Undo 吐司；右侧独立滚动审批/提问详情页（内容宽 `584 dp`、外层 `640 dp` 居中）配上下切换箭头与单行头部（`28 × 28` 图标块、来历与内联 `Open in session` 链接、右侧状态胶囊）。对话内请求卡片共用同一表单与状态芯片。
12. **Floating Taskbar & Popover Card**：`8 dp` 圆角毛玻璃胶囊/气泡卡片（上传进度、画中画收纳）。
13. **Toast**：`layer 1009`、底边居中距底 `24 dp`、`8 dp` 圆角、实心 `surface_color` + `1px divider_color`、`(0.5, 1.0)` `150 ms` 弹入。
14. **Tooltip**：`layer 1007`、高对比实心 `tooltip_background_color` + `1px tooltip_border_color`、`4 dp` 圆角、极轻阴影 `(0, 2dp, 6dp, rgba(0,0,0,0.05))`。
15. **Scrollbar**：槽宽 `14 dp`、内缩 `4 dp`（滑块宽 `6 dp`）、圆角 `2 dp`；常态 `scrollbar_bar_color`，悬停/拖拽切换至 `scrollbar_active_color`。

### 7.3 `v1.11.0` 新增组件度量

均为对 §7.2 的补充，沿用既有圆角、间距、配色与毛玻璃参数；机器可读版本在 `design-tokens.json` 的 `component_metrics_v1_11`。

| 组件 | 度量 | 行为 |
| :--- | :--- | :--- |
| **收起态 Rail** | 宽 `48 dp`；按钮 `32 dp`、圆角 `6 dp`、间距 `4 dp`；底部内边距 `8 dp` | 顶排与标题栏等高，和标签条连成一行。macOS 窗控保持原生尺寸（直径 `12 dp`、间距 `8 dp`、起点 `14 dp`），首个标签右移 `28 dp` 让位；Windows 不右移。上下两组图标之间不放内容 |
| **`RailAccess` 标记** | 图标 `12 dp`、间距 `3 dp`、次级色 | 位于标题与时间之间，顺序为 `Bolt`、`Lock` 或 `Group`；`Lock` 优先于 `Group`；悬停时不隐藏 |
| **`Things` 三态** | 图标 `16 dp`，1 / 2 / 3 层 | `none -> content -> all -> none`；提示文案写按下后的结果；会话内 Things 缩进 `52 dp`，项目配置类缩进 `32 dp` |
| **`+` 与未打开圆点** | 按钮 `26 dp`，距末标签 `2 dp`；圆点 `6 dp`，距右上角 `3 dp`，`accent_color` | 仅当会话有未打开的 Thing 时显示圆点；菜单一层三段，不带搜索框 |
| **悬浮 Dock** | 距 Composer 顶边 `8 dp`；胶囊高 `24 dp`、圆角 `6 dp`、间距 `6 dp`；底色为实心 `background` + `1px divider_color` | 渐隐遮罩高 `64 dp`，从透明到实底，只在 Composer 顶边处完全不透明；对话流底部预留 `52 dp` |
| **提权浮层** | 宽 `320 dp`、圆角 `8 dp`、`layer 1005`、`0.60` Alpha 毛玻璃 | 位于按钮上方 `6 dp`；每行一个位置与 `Take back`；多于一个位置时才出现 `Take back all` |
| **排队气泡** | 底色 `overlay_tint 0.04` + `1px` 内描边；标记与时间同字号；`Edit` / `Cancel` 高 `22 dp`，与气泡间距 `3 dp` | 标记在气泡内原时间位置；操作右对齐、次级色，悬停恢复主文字色 |
| **`AnswerFoot`** | 图标 `12 dp`、点击区 `22 dp`；与正文间距 `2 dp` | 顺序为 `Copy`、`Quote`、时间 |
| **流式思考** | 最多 `5` 行（行高 `1.65`），顶部 `1.2em` 渐隐 | 始终显示最新的行，结束后折叠 |
| **`RowList` / `PickRow`** | 容器圆角 `8 dp`、`1px` 内描边；行最小高 `44 dp`、内边距 `7 × 12 dp`；下拉触发器 `28 dp` | 行间 `1px` 分割线，末行无线；枚举值一律在行尾用下拉，不用输入框 |
| **状态芯片** | 高 `20 dp`、圆角 `10 dp` | `Approved` / `Resolved` / `Answered` 用绿色 `0.18` 底；`Declined` / `Expired` / `Closed` / `Settled` 用中性底 |
| **引导卡片** | `440 × 184 dp`，垂直居中；操作条 `440 × 44 dp`，在卡片下方 `12 dp` | 步骤切换时两者位置与高度都不变 |
| **窄 Composer** | 断点 `560 dp`、`430 dp` | `<= 560` 隐藏缓存命中率；`<= 430` 只保留 Context 用量 |

**L1 背板上的次级文字**：`text_muted_color` 按 `background` 求解到 `4.5:1`，但 L1 是 `50%` 底色叠在系统材质上，亮度不受主题控制。原型在 L1 使用以下加强色，在 4 套主题与 Mica / Acrylic 示意背板下实测均不低于 `4.5:1`：

| 用途 | `Default Dark` | `Default Light` | `Merino Dark` | `Merino Light` |
| :--- | :---: | :---: | :---: | :---: |
| L1 次级文字 | `#dcdce4` | `#3d4149` | `#e0e7ee` | `#3b3f45` |
| L1 三级文字（时间、分组标题） | `#c0c2cc` | `#4b4f57` | `#c2c9d1` | `#474b51` |

真实系统材质随壁纸变化，原生端接入后需要用实际背板复测。

Merino 两套主题的窗格内次级文字也在原型中略有加强（深色 `#a6aeb7` / `#8d949d`，浅色 `#4f5359` / `#63666b`），因为选中行、附件卡片等叠色表面会压低对比度。令牌 `text_muted_color` 保持原值，43 套调色板未改；是否回写由原生端实测后决定。

### 7.4 Windows 外壳

来源是设计画布的 [`WinShell`](./design/canvas/WinShell.dc.html) 与 `CaptionButtons`，每张界面都有对应的 `Win*` 画板。没有列出的部分与 macOS 相同。

| 项目 | macOS | Windows |
| :--- | :--- | :--- |
| 标题栏高 | `38 dp` | `48 dp`（上游 `TitleBarHeightOption.Tall`） |
| 窗控 | 左侧三圆点，直径 `12 dp`、间距 `8 dp`、起点 `14 dp` | 右侧三键，每键 `46 × 48 dp`，共 `138 dp`，由系统绘制 |
| 窗控旁的留白 | — | 左侧 `8 dp`，因此右侧共让位 `146 dp`（上游 `SafeAreas.Gap`） |
| 侧栏顶排 | 与标题栏等高，放窗控 | 与标题栏等高，留空，用来拖动窗口 |
| 标签 | 高 `32 dp`，贴住下方窗格 | 相同；一行放不下时未选中的只留图标 |
| 侧栏收起时的首个标签 | 右移 `28 dp`，让开窗控 | 不右移；标签与窗格左缘对齐，窗格左上角补成直角 |
| 完整路径 | `/Users/…` | `C:\Users\…`；两端主目录内都写 `~/…` |

**三键颜色**（已实现，关闭键的红色由系统绘制，其余由宿主设置）：图标深色主题为白、浅色主题为黑，失焦时 `50%`；悬停底色深色 `白 8%`、浅色 `黑 6%`，按下分别为 `13%` 与 `11%`；关闭键悬停为 `#c42b1c` 配白色图标。

**快捷键写法**（统一由 `odin/src/ui/shortcuts.odin` 格式化与匹配）

| | macOS | Windows |
| :--- | :--- | :--- |
| 修饰键顺序 | `⌃⌥⇧⌘`，直接相连 | `Ctrl`、`Alt`、`Shift`，用 `+` 连接 |
| 示例 | `⇧⌘M`、`⇧⌘I`、`⌥⌘Q`、`⌥Enter`、`⌃Tab`、`⌘\`、`⇧⌘\`、`⌥⌘←`、`⌥⌘↑` | `Ctrl+Shift+M`、`Ctrl+Shift+I`、`Ctrl+Alt+Q`、`Alt+Enter`、`Ctrl+Tab`、`Ctrl+\`、`Ctrl+Shift+\`、`Ctrl+Alt+←`、`Ctrl+Alt+↑` |
| 按键名 | `Enter`、`Tab`、`Esc`、`⌫` | `Enter`、`Tab`、`Esc`、`Backspace` |
| 两步键 | `⌘; Z`（Shortcuts 页拆为两枚键帽） | `Ctrl+; Z`（Shortcuts 页拆为两枚键帽） |
| 切换重制与经典 | `F5`、`⌥⌘G` | `F5`、`Ctrl+Alt+G`（排除 `AltGr`） |

菜单里的快捷键较长时面板按内容加宽，例如 `Split Pane` 子菜单由 `188 dp` 变为 `194.75 dp`。

---

## 8. `pi-roam-odin` (`Odin` + `vendor:wgpu`) 工程落地架构映射

对接仓库现有 [`architecture.md`](./architecture.md)、[`odin/src/gpu/surface.odin`](../odin/src/gpu/surface.odin) 与 [`odin/src/ui/titlebar.odin`](../odin/src/ui/titlebar.odin)：

| 平台 | 现有宿主载体 | 第一层系统透光背板对接 |
| :--- | :--- | :--- |
| **Windows (`hosts/windows/`)** | `PiWindow.Remastered.cs` + `SwapChainPanel` (`wgpu.SurfaceSourceSwapChainPanel`) | 切入重制模式时挂接 WinUI 3 `MicaBackdrop` / `DesktopAcrylicBackdrop`；`wgpu.SurfaceConfiguration.alphaMode = .Premultiplied`；主清屏色为预乘 `theme.background * 0.50`。 |
| **macOS (`hosts/macos/`)** | `OdinSurfaceNSView` + `CAMetalLayer` (`wgpu.SurfaceSourceMetalLayer`) | 下方垫入 `NSVisualEffectView` (`.underWindowBackground`, `.behindWindow`)，`CAMetalLayer.isOpaque = false`；`alphaMode = .PreMultiplied`；切回经典模式遵循 `painted` 两阶段握手同步隐藏。 |

**推荐 `odin/src/` 实现模块布局**：
- `odin/src/gpu/pipeline_uber.odin` + `shaders/ui_uber.wgsl`（圆角 SDF + `1px` 内描边 + 4 条带 `erf` 解析阴影）
- `odin/src/gpu/pipeline_glass.odin` + `shaders/glass_blur.wgsl`（三张离屏纹理 `scene_color_tex` / `blur_src_tex` / `blur_temp_tex` + `R_Backdrop_Part` 三步无阴影污染分割）
- `odin/src/ui/theme.odin`（加载 `docs/design-tokens.json` 令牌与 OKLab+WCAG 派生器）
- `odin/src/ui/anim.odin`（11 条缓动曲线、`eval_popup_reveal` 与单帧脏唤醒调度）
- `odin/src/ui/shortcuts.odin`（跨平台快捷键单一真相源、精确修饰键匹配与格式化）
- `odin/src/ui/menu.odin`（`(level, items_id)` 键控多级子菜单、`update_menu_safe_triangle` 与内置搜索过滤）
- `odin/src/ui/widgets.odin`（对接 `docs/design/prototype/index.html` 的全量 7 大核心页面组件）
