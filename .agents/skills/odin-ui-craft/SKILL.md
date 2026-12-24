---
name: odin-ui-craft
description: >-
  Native Odin UI engineering craft and taste guidelines distilled from production
  Odin desktop UI systems (immediate-mode retained-key UI_Box + GPU SDF/WebGPU/D3D11).
  Use whenever writing, refactoring, polishing, or reviewing Odin GUI code, widgets,
  layout solvers, animations, overlays, shaders, or input handling. Elevates visual
  refinement, motion feel, optical hygiene, ergonomic forgiveness, and zero-garbage
  Odin engineering WITHOUT ever breaking or overriding project design mockups,
  design systems, or design tokens.
---

# Odin UI Craft (`odin-ui-craft`)

Build native Odin desktop interfaces that feel like precision instruments—crisp, responsive, optically balanced, and zero-idle-cost—while strictly honoring the project's visual design specification.

---

## 1. Rule of Precedence: Design Authority First

Always separate **what the design specifies** from **how the UI engine crafts it**:

| Layer | Authority | Rule |
| :--- | :--- | :--- |
| **Design Spec Layer** (mockups, `design-system.md`, `design-tokens.json`, layout structure, brand palette, typography scale, explicit radii/spacing/shadows) | **Project Design Spec (Read-Only Truth)** | **Never override.** Do not invent new colors, alter layout hierarchy, shift explicit token values, or replace intentional visual structure. |
| **Craft & Taste Layer** (inter-frame motion, optical boundaries, hit-target forgiveness, keyboard/pointer etiquette, material compositing invariants, key stability, memory/idle hygiene) | **This Skill** | Apply everywhere the static mockup leaves implicit: between states, at edges/clips, on fractional DPI, under fast pointer/keyboard input, and at rest. |

When a project token or spec explicitly defines a parameter (e.g., exact radius, opacity, font size, or duration), obey the project spec verbatim.

---

## 2. Six Core UI Craft Dimensions

### 2.1 Optical Hygiene & Zero-Cliff Edges

1. **Edge Fade Over Hard Scissor Cliffs (`edge_fade: [4]f32`)**:
   - Overflowing scroll viewports, horizontal tab strips, and clipped text containers should fade gracefully across a short edge ramp (typically `8–16dp`, active only when content actually overflows on that edge) rather than cutting glyphs in half at a hard clip boundary.
2. **Clip Overflow Margin (`clip_overflow: [4]f32`)**:
   - Allow `1–2dp` clip expansion around scrolled or clipped containers when needed so `1px` inset borders, keyboard focus rings, and subtle card shadows are never shaved off by tight parent `.Clip` rects.
3. **Balanced Multi-Line Wrapping (`Text_Balance`)**:
   - For short multi-line headings, modal descriptions, tooltips, and empty-state copy (2–4 lines), balance line widths (e.g., binary-searching minimal wrap width that preserves line count) so a single orphan word never dangles on the final line.
4. **Fractional-DPI Pixel Snapping**:
   - Convert logical `dp * dpi_scale` with explicit rounding (`math.round`) for 1px borders, hairline dividers, icon centers, and control dimensions so `125%`, `150%`, and `175%` displays never exhibit mushy half-pixel gray seams.
5. **True Inset SDF Borders**:
   - Compute inner corner radii as `r_inner = max(0, r_outer - border_width)` inside the fragment shader so `1px` borders stay concentric around rounded corners instead of bulging at diagonals.
6. **Luminance-Adaptive Text Sharpness & Translucent Fallback**:
   - Tune glyph coverage/stem contrast by foreground luminance so light-on-dark text does not bloat and dark-on-light text does not thin out.
   - When rendering text onto highly translucent surfaces (`opacity < 0.50`), fall back from RGB subpixel AA to grayscale coverage to eliminate color fringing.

### 2.2 Ergonomic Forgiveness & Fitts's Law

1. **Invisible Hit-Target Expansion (`hit_overflow: [4]f32`)**:
   - Keep visual chrome slender while expanding hit rectangles across narrow seams: adjacent tabs, pane splitters (`6dp` visual gap -> generous grab target), compact icon buttons, and scrollbar thumbs. Zero dead-click pixel gaps between neighboring controls.
2. **Cascading Submenu Safe-Triangle + Hardware Wakeup**:
   - Maintain a safe aiming triangle from the cursor to the open submenu edge, with the apex pushed **`8dp` backward** away from the submenu to forgive wrist jitter at motion start.
   - Lock sibling hover while inside the triangle for up to **`200ms`**, and **immediately schedule a one-shot wakeup timer** at `aim_time + 200ms` so resting still on a sibling auto-switches without forcing the user to wiggle the mouse. Vertical travel outside the triangle switches in `0ms`.
3. **Drag Deadzone & Exclusions**:
   - Record `pressed_at` on pointer-down and require movement past a small deadzone (`>= 4dp`) before transitioning a click into a drag (tabs, panes, reorderable rows).
   - Support layer-aware hit exclusion regions (`UI_Exclusion`) so floating overlays or OS caption zones never bleed clicks through.
4. **Asymmetric Auto-Hide Hysteresis**:
   - Auto-hiding toolbars or pane headers must use separate show/hide delays (`show_at` / `hide_at`) and a `suppressed` lock: never collapse chrome while a dropdown, context menu, or text focus owned by that chrome is active.

### 2.3 Restrained, Declarative Motion Discipline

1. **No `0/1` Snapping on Interactive Controls**:
   - Smoothly interpolate hover (`hot_t`), press (`active_t`), toggle switch knobs, dropdown chevron rotation (`120ms Ease_Out_Cubic`), active pane focus indicators, and wheel scrolling (`Continuous` exponential damping: `next = lerp(cur, target, 1 - exp(-rate * dt))`).
2. **Front-Loaded Popup Reveals (`100ms Ease_Out_Cubic`)**:
   - Mount-triggered popups use `Ease_Out_Cubic` (`1 - (1 - t)^3`), which completes **70.4% of travel in the first 33ms** (instant legibility, tactile landing tail).
   - Pin scaling to the semantic origin anchor: `(0, 0)` (or `(1, 0)` when flipped) for context menus/submenus, `(0.5, 0)` for dropdowns & command palettes, `(0.5, 0.5)` for centered modals, `(0.5, 1)` for bottom toasts.
   - Use `0.95 -> 1.0` for compact menus/popovers and **`0.96 -> 1.0`** for large modals/settings windows to keep outer-edge displacement subtle.
   - Synchronize `box.opacity` with backdrop blur opacity (`u_params.y`) so glass, border, shadow, and content emerge as one unified layer.
3. **Mandatory `disable_animations_this_frame`**:
   - Set a one-frame animation bypass during live window resizing (`in_live_resize`), initial cold layout, and engine/route mode switches so panels track the window frame 1:1 with zero rubbery lag.
4. **Post-Drop Settle & Live-Preview Rollback**:
   - When dropping dragged tabs or reordered rows, animate from release position to settled slot (`settle_from` -> target) rather than teleporting.
   - Any live hover preview (theme picker, appearance setting) must snapshot the prior value on open and restore cleanly on `Escape` or outside dismiss.
5. **Zero-Idle Frame Discipline**:
   - Request the next frame (`animating = true`) **only** while an active tween/scroll delta exceeds epsilon (`> 1e-3`). Snap to the exact target once settled so static screens drop cleanly to **0% GPU/CPU usage**.

### 2.4 Keyboard vs. Pointer Etiquette

1. **Dual-Track Focus Visibility (`using_keyboard_navigation`)**:
   - Set `using_keyboard_navigation = false` on pointer press and `true` on `Tab` / arrow / shortcut navigation.
   - Render keyboard focus rings (`outline_color`) **only** when `using_keyboard_navigation` is true (unless the control is an active text input)—never pollute clean mouse clicks with lingering blue rectangles.
2. **Focus Scopes, Restoration & Scroll-Into-View**:
   - Trap keyboard focus inside open modals/command palettes/menus; save `prev_focus` on open and restore it on close.
   - When keyboard focus moves to an item inside a scroll container, scroll it into view automatically.
3. **Progressive Shortcut Hints**:
   - Keep resting chrome quiet; reveal numeric/modifier shortcut badges only after an uninterrupted modifier hold (e.g., `700ms`) or explicit tooltip hover.

### 2.5 Perceptual Material & Contrast Invariants

1. **Shadow-Free 3-Step Backdrop Blur (`R_Backdrop_Part`)**:
   - Never capture a backdrop after drawing the overlay's own drop shadow or full-viewport scrim—otherwise the blur kernel sucks dark shadow/scrim haze inside the glass edges.
   - Always execute strictly in order:
     1. `.Capture`: copy clean scene within `[rect ± ceil(3σ)]` + Pass 1 horizontal blur;
     2. Draw viewport scrim (if any) and analytic `erf()` outer drop shadow;
     3. `.Draw`: Pass 2 vertical blur + rounded-rect SDF clip + Rec.709 `backdrop_lift` + `box.opacity`;
     4. Draw translucent `surface_color`, `1px` inset `divider_color` border, and children.
   - Prefer full-resolution local-scissor 2-pass blur over downsampled blur to eliminate scroll/movement shimmer.
2. **Light-Theme Perceptual Glass Lift (`backdrop_lift`)**:
   - For light surfaces (`luminance >= 0.21`), lift luminance with `k = exp2(-2 * lift)` (`Y' = 1 - (1 - Y) * k`) while retaining chroma by `sqrt(k)` (`RGB' = Y' + (RGB - Y) * sqrt(k)`). This prevents dark underlying text from turning light glass dirty gray while preserving ~20% more vibrancy.
3. **Density-Adaptive Opacity**:
   - Transient menus/popovers: ~`0.60` surface alpha; dense multi-column forms/settings: `max(bg_opacity, 0.80)`; instant micro-readables (`Tooltip`, `Toast`): opaque `1.0`.
4. **Opaque Blending for Disabled Text (Never Low-Alpha Text on Glass)**:
   - Compute disabled foreground as opaque `lerp(text_muted, surface, 0.50)` (`alpha = 1.0`) rather than reducing text alpha—semi-transparent glyphs look speckled and noisy over translucent/blurred surfaces.
5. **Whisper-Quiet Resting Elevation**:
   - Reserve deep drop shadows (`alpha 0.30–0.50`) strictly for floating L3 overlays. Resting active tabs/cards should use subtle borders or ultra-light lift (`alpha <= 0.03–0.05`).
6. **Perceptual Color Synthesis**:
   - When deriving missing theme tokens from a base palette, shift lightness in OKLab with chroma damping `max(0.72, 1.0 - 0.32 * |L' - 0.5|)` and binary-search WCAG contrast targets (`>= 4.5:1` for muted text, `1.7:1` dark / `1.3:1` light for dividers).

### 2.6 Retained-Key Identity, Procedural Precision & Odin Hygiene

1. **Identity-Driven Lifecycle**:
   - Key swappable overlays by `(level, content_id)` so staying on the same content remains rock-steady while switching content naturally re-triggers the `100ms` reveal without extra state machines.
2. **Collision Diagnostics**:
   - Track `key_conflicts_this_frame` (same `UI_Key` built twice in one frame) and animation key conflicts in debug/test builds—duplicate keys are the primary source of IMGUI hover flicker and animation cross-talk.
3. **Procedural Micro-Geometry**:
   - Draw checkmarks, radio dots, rotating chevrons, close crosses, and circular progress arcs with analytical SDFs or rounded vector stroke segments—never rotate rasterized bitmap font glyphs.
4. **Zero-Garbage Odin Engineering**:
   - Read [references/odin-idioms.md](references/odin-idioms.md) before editing allocators, C ABI boundaries, `vendor:wgpu` bindings, or tests.

---

## 3. Component Craft Quick Reference

| Component | Key Craft Details (Non-Breaking Enhancements) |
| :--- | :--- |
| **Buttons / Icon Buttons** | Smooth `hot_t`/`active_t` color interpolation (~`80–120ms`); `hit_overflow` on compact `<24dp` icons; opaque disabled color blend. |
| **Toggle Switch** | Smooth knob X + track color interpolation (`Ease_In_Out_Quad` or `Continuous`); no instant jump on click. |
| **Dropdown** | `120ms Ease_Out_Cubic` procedural chevron rotation synced with `(0.5, 0)` `100ms` popup reveal; hover preview + `Escape` rollback where applicable. |
| **Context Menu & Submenu** | `(level, items_id)` key reveal; `8dp` backward-offset Safe Triangle + `200ms` wakeup timer; `overlay_tint` translucent hover on glass, solid `surface_hover` when glass disabled. |
| **Scroll Containers** | `Continuous` exponential wheel smoothing (`scroll_target -> scroll`); subtle `edge_fade` on overflowing top/bottom; expanded grab hitbox on `6dp` floating thumb (`+4dp` each side). |
| **Text Inputs / Editors** | Offset empty placeholder cleanly past focused caret; anchor IME candidate rect to preedit **start** (not moving end) so candidate popups stay steady while typing. |
| **Modals / Command Palette** | `.Capture` strictly before scrim & shadow; `(0.5, 0.5)` `0.96 -> 1.0` reveal; trap keyboard focus scope & restore `prev_focus` on close. |
| **Split Panes & Tabs** | `hit_overflow` across pane gaps/dividers; `4dp` drag deadzone; smooth post-drop settle; `disable_animations_this_frame` during live resize. |

---

## 4. Pre-Merge Taste Audit Gate (12-Point Checklist)

Run through this checklist after every Odin UI change:

1. **Design Fidelity**: Are all explicit colors, radii, font sizes, spacings, and layout structures 100% faithful to the project's design spec/tokens?
2. **Zero Hard Snaps**: Do interactive states (`hot_t`, `active_t`, toggles, rotating chevrons, wheel scroll) animate smoothly rather than jumping `0 -> 1`?
3. **Resize Snap**: Does live window resizing trigger `disable_animations_this_frame` so nothing lags behind the window border?
4. **Zero Idle Spin**: Once all animations and smooth scrolls reach epsilon, does `ctx.animating` return `false` (0% idle GPU)?
5. **No Dead-Click Seams**: Do narrow splitters, compact icons, scrollbar thumbs, and adjacent tabs use `hit_overflow` so users never mis-click a 2–4px gap?
6. **No Clipped Chrome**: Are `1px` focus rings, shadows, and borders safe from parent `.Clip` truncation (`clip_overflow` or safe inset)?
7. **Overflow Grace**: Do scrollable lists and long labels handle overflow cleanly (`edge_fade`, clean truncation, or balanced wrap) at narrow window widths?
8. **Opaque Disabled Text**: Are disabled labels blended opaquely against surface color (no translucent text over glass)?
9. **Glass Capture Order**: For every frosted overlay, does `.Capture` execute *before* scrim and outer drop shadow?
10. **Focus Etiquette**: Does pointer clicking suppress keyboard focus rings (`using_keyboard_navigation == false`), while `Tab`/arrows reveal them cleanly?
11. **Key Hygiene**: Are all `UI_Key`s unique within a frame (`key_conflicts_this_frame == 0`) and stable across frames?
12. **Odin Verification**: Do `odin check <pkg> -no-entry-point -vet` (or project build command) and `odin test <pkg>` pass with zero warnings and zero tracked memory leaks?
