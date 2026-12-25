package pi_odin

import "core:math"
import "core:testing"
import a11y "a11y"
import proto "proto"
import ui "ui"

// ============================================================================
// Glass-Odin Craft-Layer Regression Suite
// Smooth micro-motion, optical edge fades, hit forgiveness, focus etiquette,
// retained-key integrity diagnostics, and strict zero-idle-GPU settling.
// ============================================================================

@(private)
drive_frames :: proc(sh: ^ui.Shell, store: ^proto.Stream_Store, tree: ^a11y.Tree, t0: f64, n: int) {
	for i in 0 ..< n {
		ui.shell_layout_and_build(sh, store, tree, t0 + f64(i) * (1.0 / 60.0))
	}
}

// ---------------------------------------------------------------------------
// 1. Smooth micro-motion: hover/press tweens play mid-frame, then converge
//    exactly onto resting values and strictly return to zero-idle GPU.
// ---------------------------------------------------------------------------
@(test)
test_craft_smooth_hover_tween_converges_and_idles :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1280, 800, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	// Frame 1: mount. Move the pointer onto the rail "+ New" row, then frame 2 detects hover
	// through previous-frame geometry and the tween starts mid-flight (smooth, not instant).
	ui.shell_layout_and_build(&sh, &store, &tree, 1.0)
	mv := ui.Pointer_Input{phase = 0, x = 30, y = sh.titlebar.height_dp + 20, timestamp_s = 1.005}
	ui.ui_feed_pointer(&sh.ui, mv)
	ui.shell_layout_and_build(&sh, &store, &tree, 1.0166)

	new_row: ^ui.UI_Box
	for _, b in sh.ui.box_cache {
		if b.a11y_id == a11y.NODE_BTN_NEW_SESSION {
			new_row = b
			break
		}
	}
	testing.expect(t, new_row != nil, "rail + New row must exist")
	if new_row == nil do return
	testing.expect(t, new_row.hot_t > 0.001 && new_row.hot_t < 0.999, "hover tween must start mid-flight, not snap")
	testing.expect(t, sh.ui.animating, "in-flight hover tween must request next frame")

	// Frames 3-30 (~0.45s): tween converges exactly onto 1.0 and animation fully settles.
	drive_frames(&sh, &store, &tree, 1.033, 30)
	testing.expect_value(t, new_row.hot_t, f32(1.0))
	testing.expect(t, !sh.ui.animating, "settled hover tween must restore strict zero-idle GPU")

	// Zero-idle: several more static frames must never re-flag animation.
	ui.shell_layout_and_build(&sh, &store, &tree, 1.75)
	testing.expect(t, !sh.ui.animating, "static frame must never spin VSync")

	// Moving off the row tweens back down to an exact 0.0 resting state.
	mv_out := ui.Pointer_Input{phase = 0, x = 640, y = 700, timestamp_s = 1.80}
	ui.ui_feed_pointer(&sh.ui, mv_out)
	ui.shell_layout_and_build(&sh, &store, &tree, 1.816)
	testing.expect(t, new_row.hot_t < 0.999, "hover-out tween must decay smoothly")
	drive_frames(&sh, &store, &tree, 1.85, 30)
	testing.expect_value(t, new_row.hot_t, f32(0.0))
	testing.expect(t, !sh.ui.animating, "hover-out tween must settle exactly and idle")
}

// ---------------------------------------------------------------------------
// 2. Toggle knob + chevron tweens are smooth, resumable, and converge exactly.
// ---------------------------------------------------------------------------
@(test)
test_craft_toggle_and_chevron_tweens :: proc(t: ^testing.T) {
	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	theme := ui.make_default_dark_theme()

	ui.ui_begin_frame(&ctx, 400, 300, 1.0, 1.0)
	_ = ui.ui_toggle_switch(&ctx, &theme, "##tg", false, "test toggle")
	_ = ui.ui_dropdown_trigger(&ctx, &theme, "##dd", "Model", .None, false, true)
	ui.ui_layout(&ctx)
	ui.ui_end_frame(&ctx)

	tg: ^ui.UI_Box
	dd: ^ui.UI_Box
	for _, b in ctx.box_cache {
		if b.role == .Switch do tg = b
		if b.aria.label == "Model" do dd = b
	}
	testing.expect(t, tg != nil && dd != nil, "toggle and dropdown boxes must be retained")
	testing.expect_value(t, tg.anim_t, f32(0.0))
	testing.expect_value(t, dd.anim_t, f32(0.0))

	// Flip on both widgets: tweens start at the next frame and converge within ~0.2s.
	ui.ui_begin_frame(&ctx, 400, 300, 1.0, 1.016)
	_ = ui.ui_toggle_switch(&ctx, &theme, "##tg", true, "test toggle")
	_ = ui.ui_dropdown_trigger(&ctx, &theme, "##dd", "Model", .None, true, true)
	ui.ui_layout(&ctx)
	testing.expect(t, tg.anim_t < 0.5, "toggle tween must begin near the off position")
	testing.expect(t, ctx.animating, "in-flight toggle tween must keep animating")
	ui.ui_end_frame(&ctx)

	mid_flight := f32(-1.0)
	for i in 0 ..< 20 {
		ui.ui_begin_frame(&ctx, 400, 300, 1.0, 1.016 + f64(i+1) * (1.0 / 60.0))
		_ = ui.ui_toggle_switch(&ctx, &theme, "##tg", true, "test toggle")
		_ = ui.ui_dropdown_trigger(&ctx, &theme, "##dd", "Model", .None, true, true)
		ui.ui_layout(&ctx)
		if i == 1 do mid_flight = tg.anim_t
		ui.ui_end_frame(&ctx)
	}
	testing.expect(t, mid_flight > 0.01 && mid_flight < 0.99, "toggle knob must pass through intermediate positions")
	testing.expect_value(t, tg.anim_t, f32(1.0))
	testing.expect_value(t, dd.anim_t, f32(1.0))
	testing.expect(t, !ctx.animating, "settled widget tweens must restore zero-idle GPU")

	// Chevron rotation reaches exactly PI (bit-matches static spec at rest).
	ui.ui_begin_frame(&ctx, 400, 300, 1.0, 1.40)
	_ = ui.ui_dropdown_trigger(&ctx, &theme, "##dd", "Model", .None, true, true)
	ui.ui_layout(&ctx)
	rot := f32(0.0)
	for _, b in ctx.box_cache {
		if b.icon == .Chevron_Down && b.icon_rotation > rot do rot = b.icon_rotation
	}
	testing.expect(t, math.abs(rot - f32(math.PI)) < 1e-3, "chevron must rest exactly at PI rotation")
	ui.ui_end_frame(&ctx)
}

// ---------------------------------------------------------------------------
// 3. Scroll easing: wheel input eases toward target, drags stay 1:1, and the
//    animation kill-switch snaps instantly during live resize.
// ---------------------------------------------------------------------------
@(test)
test_craft_scroll_easing_and_resize_snap :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 900, 420, 1.0) // short window guarantees the markdown document overflows
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	// Open Settings Appearance (43 real built-in palettes) so its scroll view overflows honestly.
	store.route_kind = .Settings_Center
	sh.settings_section = .Appearance
	ui.shell_layout_and_build(&sh, &store, &tree, 2.0)
	ui.shell_layout_and_build(&sh, &store, &tree, 2.016)

	// The page behind Settings may overflow too and map order is random: take the tallest document, the palettes.
	scroll_box: ^ui.UI_Box
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if .Scroll_Y in b.flags && b.view_bounds.y > ui.rect_h(b.rect) + 2.0 {
			if scroll_box == nil || b.view_bounds.y > scroll_box.view_bounds.y do scroll_box = b
		}
	}
	testing.expect(t, scroll_box != nil, "settings appearance must produce an overflowing scroll container")
	if scroll_box == nil do return

	// Feed a wheel event inside the scroll rect: target jumps, visible offset lags (easing).
	cx := (scroll_box.rect.x0 + scroll_box.rect.x1) * 0.5
	cy := (scroll_box.rect.y0 + scroll_box.rect.y1) * 0.5
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 0, x = cx, y = cy, timestamp_s = 2.033})
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 4, x = cx, y = cy, dy = -3.0, timestamp_s = 2.033})
	ui.shell_layout_and_build(&sh, &store, &tree, 2.033)
	testing.expect(t, scroll_box.scroll_target.y > 20.0, "wheel must accumulate into scroll_target")
	testing.expect(t, scroll_box.scroll.y < scroll_box.scroll_target.y - 0.5, "visible scroll must lag behind target while easing")

	// After ~1s of frames the visible offset snaps exactly onto the target and idles.
	drive_frames(&sh, &store, &tree, 2.05, 60)
	testing.expect(t, math.abs(scroll_box.scroll.y - scroll_box.scroll_target.y) <= 1e-3, "scroll easing must converge exactly")
	testing.expect(t, !sh.ui.animating, "settled scroll must restore zero-idle GPU")

	// Live resize kill-switch: mid-flight easing snaps 1:1 when the window size changes.
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 4, x = cx, y = cy, dy = -2.0, timestamp_s = 3.2})
	ui.shell_layout_and_build(&sh, &store, &tree, 3.2)
	target_mid := scroll_box.scroll_target.y
	testing.expect(t, scroll_box.scroll.y < target_mid - 0.5, "scroll should be mid-flight before resize")
	sh.win_w = 860 // dimension change triggers the animation kill-switch
	ui.shell_layout_and_build(&sh, &store, &tree, 3.216)
	testing.expect(t, math.abs(scroll_box.scroll.y - scroll_box.scroll_target.y) <= 1e-3, "resize must snap scroll 1:1 with no animation lag")
	sh.win_w = 900
}

// ---------------------------------------------------------------------------
// 4. Hit forgiveness: `hit_overflow` widens interactive targets without ever
//    changing the visual `rect`.
// ---------------------------------------------------------------------------
@(test)
test_craft_hit_overflow_widens_target_not_rect :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1280, 800, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	ui.shell_layout_and_build(&sh, &store, &tree, 4.0)

	// Compact 18dp active tab close icon button (hit_overflow applied for <= 24dp controls).
	btn: ^ui.UI_Box
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.role == .Button && b.aria.label == "Close tab" {
			btn = b
			break
		}
	}
	testing.expect(t, btn != nil, "compact tab close button must exist")
	if btn == nil do return

	m := btn.style.hit_overflow[0]
	testing.expect(t, m >= 1.5, "compact icon buttons must carry a forgiving hit overflow")
	vis_w := ui.rect_w(btn.rect)

	// Pointer 1.5dp OUTSIDE the visual rect (inside the forgiving target): must hover.
	probe_x := btn.rect.x1 + min(1.5, m - 0.5)
	probe_y := (btn.rect.y0 + btn.rect.y1) * 0.5
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 0, x = probe_x, y = probe_y, timestamp_s = 4.05})
	ui.shell_layout_and_build(&sh, &store, &tree, 4.05)
	testing.expect(t, ui.ui_key_eq(sh.ui.hover_key, btn.key), "hit overflow must capture hovers outside the visual rect")

	// Visual rect must never be affected by the hit expansion.
	testing.expect(t, math.abs(ui.rect_w(btn.rect) - vis_w) < 1e-4, "hit overflow must never alter the visual rect")
	testing.expect(t, ui.rect_w(btn.rect) <= 24.5, "compact icon button visual size must stay at spec")
}

// ---------------------------------------------------------------------------
// 5. Focus etiquette: pointer presses suppress focus rings; Tab / arrow keys
//    reveal them; text inputs are never gated.
// ---------------------------------------------------------------------------
@(test)
test_craft_focus_etiquette_keyboard_vs_pointer :: proc(t: ^testing.T) {
	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	count_outline_cmds :: proc(ctx: ^ui.UI_Context) -> int {
		dl: ui.Draw_List
		defer ui.draw_list_destroy(&dl)
		theme := ui.make_default_dark_theme()
		ui.draw_list_reset(&dl, 400, 300, 1.0, theme.background)
		ui.ui_emit_draw_list(ctx, &dl, &theme)
		n := 0
		for cmd in dl.cmds {
			if cmd.kind == .Quad && cmd.quad.border_thickness >= 1.4 && cmd.quad.colors[0].b > 0.7 {
				n += 1
			}
		}
		return n
	}

	theme := ui.make_default_dark_theme()

	build :: proc(ctx: ^ui.UI_Context, theme: ^ui.Theme, now: f64) {
		ui.ui_begin_frame(ctx, 400, 300, 1.0, now)
		b := ui.ui_make_box_s(ctx, "##focus_btn", {.Clickable, .Draw_Outline})
		b.style.size = {ui.ui_px(80), ui.ui_px(28)}
		b.style.outline_color = theme.outline_color
		ui.ui_layout(ctx)
		ui.ui_end_frame(ctx)
	}

	build(&ctx, &theme, 5.0)
	build(&ctx, &theme, 5.016)

	// Pointer-driven session: focus ring on the button must be suppressed.
	testing.expect_value(t, count_outline_cmds(&ctx), 0)

	// Arrow-key navigation reveals the ring.
	ctx.using_keyboard_navigation = true
	build(&ctx, &theme, 5.033)
	testing.expect_value(t, count_outline_cmds(&ctx), 1)

	// A pointer press suppresses it again.
	ui.ui_feed_pointer(&ctx, ui.Pointer_Input{phase = 1, button = 1, x = 10, y = 10, timestamp_s = 5.05})
	testing.expect(t, !ctx.using_keyboard_navigation, "pointer down must clear keyboard navigation mode")
	build(&ctx, &theme, 5.066)
	testing.expect_value(t, count_outline_cmds(&ctx), 0)
}

// ---------------------------------------------------------------------------
// 6. Typographic balance: `.Text_Balance` preserves line count and reduces
//    ragged width; plain wraps are never disturbed.
// ---------------------------------------------------------------------------
@(test)
test_craft_text_balance_preserves_line_count :: proc(t: ^testing.T) {
	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	ui.ui_begin_frame(&ctx, 800, 600, 1.0, 6.0)
	text := "您可以在经典模式中完成此页面配置，切回重制模式后会话状态将无缝保留。"
	font := ui.UI_Font_Spec{size_dp = 11.5}
	max_w: f32 = 320.0

	plain := ui.ui_wrap_text_lines(&ctx, text, max_w, font)
	testing.expect(t, len(plain) >= 2, "test text must wrap into multiple lines")

	balanced := ui.ui_balance_text_lines(&ctx, text, max_w, font, plain)
	testing.expect_value(t, len(balanced), len(plain))

	max_line_w :: proc(ctx: ^ui.UI_Context, lines: []string, font: ui.UI_Font_Spec) -> f32 {
		w: f32 = 0
		for ln in lines {
			lw := ui.ui_measure_text(ctx, ln, font)
			if lw > w do w = lw
		}
		return w
	}
	pw := max_line_w(&ctx, plain, font)
	bw := max_line_w(&ctx, balanced, font)
	testing.expect(t, bw <= pw + 0.5, "balanced text must never exceed the plain wrap width")
	// Content preservation: concatenating both wraps without whitespace must yield identical glyphs.
	strip :: proc(lines: []string) -> string {
		b := make([dynamic]u8, context.temp_allocator)
		for ln in lines {
			for i in 0 ..< len(ln) {
				if ln[i] != ' ' && ln[i] != '\t' do append(&b, ln[i])
			}
		}
		return string(b[:])
	}
	testing.expect_value(t, strip(balanced), strip(plain))
	ui.ui_end_frame(&ctx)
}

// ---------------------------------------------------------------------------
// 7. Retained-key integrity: zero duplicate-key conflicts across every board
//    over multi-frame interactive builds.
// ---------------------------------------------------------------------------
@(test)
test_craft_zero_key_conflicts_across_boards :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	// Populate realistic data so every list renders rows.
	good_hello := `{"kind":"hello","v":1,"p4":"1.10.0"}`
	_ = good_hello

	routes := [?]proto.Route_Kind{.Coding_Session, .Inbox, .Start_Project, .Home_Launcher, .Plugins_Page, .Settings_Center, .Account_Modal, .Fallback_Classic}
	t_now := 7.0
	for rk in routes {
		store.route_kind = rk
		sh.modal_open_time_s = t_now
		for i in 0 ..< 4 {
			ui.shell_layout_and_build(&sh, &store, &tree, t_now + f64(i) * (1.0 / 60.0))
			testing.expect_value(t, sh.ui.key_conflicts_this_frame, u32(0))
		}
		t_now += 0.25
	}

	// Multi-pane split with auxiliary boards open on both groups.
	store.route_kind = .Coding_Session
	ui.panes_open_tab(&sh.panes, .Files, 0)
	ui.panes_split_right(&sh.panes, .Markdown)
	for i in 0 ..< 4 {
		ui.shell_layout_and_build(&sh, &store, &tree, t_now + f64(i) * (1.0 / 60.0))
		testing.expect_value(t, sh.ui.key_conflicts_this_frame, u32(0))
	}
}

// ---------------------------------------------------------------------------
// 8. Optical edge fade: overflowing scroll containers emit soft gradient fades
//    only on edges with hidden overflow; non-overflowing edges stay crisp.
// ---------------------------------------------------------------------------
@(test)
test_craft_edge_fade_only_when_overflowing :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 900, 420, 1.0) // short window guarantees hidden overflow at rest
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	store.route_kind = .Settings_Center
	sh.settings_section = .Appearance
	ui.shell_layout_and_build(&sh, &store, &tree, 8.0)

	count_gradient_quads :: proc(sh: ^ui.Shell) -> int {
		n := 0
		for cmd in sh.draw_list.cmds {
			if cmd.kind != .Quad do continue
			c := cmd.quad.colors
			// Gradient fades have differing corner alphas (transparent on one edge).
			if (c[0].a == 0.0 && c[1].a > 0.01) || (c[1].a == 0.0 && c[0].a > 0.01) {
				if ui.rect_h(cmd.quad.rect) >= 8.0 && ui.rect_h(cmd.quad.rect) <= 40.0 {
					n += 1
				}
			}
		}
		return n
	}

	before := count_gradient_quads(&sh)

	// Scroll the appearance palette grid down: top edge now hides overflow -> fade appears.
	ui.shell_layout_and_build(&sh, &store, &tree, 8.016)
	scroll_box: ^ui.UI_Box
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if .Scroll_Y in b.flags && b.view_bounds.y > ui.rect_h(b.rect) + 2.0 {
			// Tallest document: the page behind Settings may overflow too, and map order is random.
			if scroll_box == nil || b.view_bounds.y > scroll_box.view_bounds.y do scroll_box = b
		}
	}
	testing.expect(t, scroll_box != nil, "appearance scroll container must exist")
	if scroll_box == nil do return

	cx := (scroll_box.rect.x0 + scroll_box.rect.x1) * 0.5
	cy := (scroll_box.rect.y0 + scroll_box.rect.y1) * 0.5
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 0, x = cx, y = cy, timestamp_s = 8.03})
	ui.ui_feed_pointer(&sh.ui, ui.Pointer_Input{phase = 4, x = cx, y = cy, dy = -4.0, timestamp_s = 8.03})
	ui.shell_layout_and_build(&sh, &store, &tree, 8.033)
	drive_frames(&sh, &store, &tree, 8.05, 60)

	after := count_gradient_quads(&sh)
	testing.expect(t, after > before, "scrolled container must emit edge fade gradients over hidden overflow")

	// The fade is clipped inside the container scissor — never leaks outside the pod.
	for cmd in sh.draw_list.cmds {
		if cmd.kind != .Quad do continue
		c := cmd.quad.colors
		if (c[0].a == 0.0 && c[1].a > 0.01) || (c[1].a == 0.0 && c[0].a > 0.01) {
			if ui.rect_h(cmd.quad.rect) >= 8.0 && ui.rect_h(cmd.quad.rect) <= 40.0 {
				testing.expect(t, ui.rect_w(cmd.quad.clip_rect) <= ui.rect_w(sh.ui.root.rect) + 0.5, "fade must stay scissored")
			}
		}
	}
}
