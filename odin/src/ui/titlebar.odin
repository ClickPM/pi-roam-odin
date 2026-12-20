package pi_odin_ui

import "core:fmt"
import a11y "../a11y"
import proto "../proto"

// L1 Translucent Titlebar (`Glass-Odin v1.0`: `38dp` default, respects `areas.titlebar` / `areas.insets`
// and `host.platform` for macOS `78dp` left traffic-lights vs Windows `138dp` right caption buttons).
// Supports fused multi-pane tab bars (`Chat`, `Changes`, `Files`, `Terminals`, `+`), Plugins status pill,
// Account avatar (`Click`), Theme button, and `[ 重制 | Classic / 经典 ]` segmented engine toggle.

TITLEBAR_DEFAULT_H_DP :: f32(38.0)
MACOS_TRAFFIC_INSET   :: f32(78.0)
WINDOWS_CAPTION_INSET :: f32(138.0)

Titlebar_Action :: enum u8 {
	None,
	Toggle_Classic,
	Cycle_Theme,
	Toggle_Quick_Menu,
	Open_Palette,
	Toggle_Rail,
	Open_Account,
	Open_Plugins,
	Go_Home,
}

Titlebar_State :: struct {
	height_dp:      f32,
	last_reported:  [dynamic]Rect,
	quick_btn_rect: Rect,
}

titlebar_destroy :: proc(tb: ^Titlebar_State) {
	delete(tb.last_reported)
}

titlebar_compute_height :: proc(areas: proto.Safe_Areas) -> f32 {
	if areas.received && areas.titlebar_h >= 24.0 && areas.titlebar_h <= 80.0 {
		return areas.titlebar_h
	}
	return TITLEBAR_DEFAULT_H_DP
}

titlebar_compute_windows_right_inset :: proc(win_w: f32, host_ctx: proto.Host_Context, areas: proto.Safe_Areas) -> f32 {
	if host_ctx.platform == .MacOS {
		return max(10.0, areas.inset_right)
	}
	win_cap := WINDOWS_CAPTION_INSET
	if areas.received && areas.titlebar_w > 0 && win_w > areas.titlebar_x + areas.titlebar_w {
		win_cap = max(win_cap, win_w - (areas.titlebar_x + areas.titlebar_w))
	}
	return max(win_cap, areas.inset_right)
}

titlebar_compute_macos_left_inset :: proc(host_ctx: proto.Host_Context, areas: proto.Safe_Areas) -> f32 {
	if host_ctx.platform == .MacOS {
		return max(MACOS_TRAFFIC_INSET, areas.inset_left, areas.titlebar_x)
	}
	return max(10.0, areas.inset_left)
}

// Emits the right-side Titlebar Controls cluster: `+` Quick Menu, Plugins pill, Theme button,
// Account avatar, and `[ 重制 | Classic ]` segmented engine toggle (kept last for deterministic a11y/control order).
titlebar_build_right_controls :: proc(
	tb: ^Titlebar_State,
	ctx: ^UI_Context,
	theme: ^Theme,
	menu_open: bool,
	pending_plugins: int,
	compact: bool = false,
	ultra_compact: bool = false,
) -> (action: Titlebar_Action) {
	cluster := ui_make_box_s(ctx, "##tb_right_cluster", {})
	cluster.style.size = {ui_children_sum(1.0), ui_pct(1.0, 0.0)}
	cluster.style.direction = .X
	cluster.style.align = {.Start, .Center}
	cluster.style.gap = compact ? 3.0 : 5.0
	ui_push_parent(ctx, cluster)

	// `+` Quick Menu, Plugins & Theme icons hide gracefully in ultra-narrow windows (`<560dp` macOS) so `[重制|Classic]` never clips (`M-35`)
	btn_sz: f32 = compact ? 23.0 : 26.0
	if !ultra_compact {
		sig_plus := ui_icon_button(ctx, theme, "##tb_quick_menu", .Plus, "Quick Menu", btn_sz, menu_open, false, {.Titlebar_Control}, a11y.NODE_BTN_QUICK_MENU)
		tb.quick_btn_rect = sig_plus.box.rect
		if sig_plus.pressed do action = .Toggle_Quick_Menu

		// Plugins status pill / icon
		if compact {
			sig_plg := ui_icon_button(ctx, theme, "##tb_plugins_pill", .Puzzle, "Plugins", btn_sz, false, pending_plugins > 0, {.Titlebar_Control})
			if sig_plg.clicked do action = .Open_Plugins
		} else {
			plg_lbl := pending_plugins > 0 ? fmt.tprintf("Plugins (%d)", pending_plugins) : "Plugins"
			sig_plg := ui_button(ctx, theme, "##tb_plugins_pill", plg_lbl, .Puzzle, .Ghost, .Small, false, {.Titlebar_Control})
			if sig_plg.clicked do action = .Open_Plugins
		}

		// Theme toggle pill / icon
		theme_icon := theme.is_dark ? Icon_Kind.Moon : Icon_Kind.Sun
		if compact {
			sig_theme := ui_icon_button(ctx, theme, "##tb_theme_toggle", theme_icon, "Switch Theme", btn_sz, false, false, {.Titlebar_Control}, a11y.NODE_BTN_THEME)
			if sig_theme.clicked do action = .Cycle_Theme
		} else {
			theme_lbl := theme.is_dark ? "Dark" : "Light"
			if theme.id == "merino_dark" || theme.id == "merino_light" {
				theme_lbl = "Merino"
			}
			sig_theme := ui_button(ctx, theme, "##tb_theme_toggle", theme_lbl, theme_icon, .Secondary, .Small, false, {.Titlebar_Control}, a11y.NODE_BTN_THEME)
			if sig_theme.clicked do action = .Cycle_Theme
		}
	}

	// Account Avatar Button (`Click`)
	acct := ui_make_box_s(ctx, "##tb_acct_btn", {.Clickable, .Hoverable, .Draw_Background, .Titlebar_Control})
	acct.role = .Button
	acct.aria.label = "Account & Preferences"
	acct.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	acct.style.direction = .X
	acct.style.align = {.Start, .Center}
	acct.style.padding = compact ? {2.0, 0, 2.0, 0} : {2.0, 0, 7.0, 0}
	acct.style.gap = 5.0
	acct.style.border_radius = {12.0, 12.0, 12.0, 12.0}
	acct.style.cursor = .Pointer
	asig := ui_signal_from_box(ctx, acct)
	acct.style.background_color = color_with_alpha(theme.overlay_tint_color, asig.hovered ? 0.10 : 0.0)
	if asig.clicked do action = .Open_Account
	ui_push_parent(ctx, acct)
	_ = ui_avatar(ctx, "##tb_acct_av", "C", PI_SKY, 19.0)
	if !compact {
		al := ui_make_box_s(ctx, "##tb_acct_lbl", {.Draw_Text, .No_Touchy})
		al.text = "Click"
		al.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		al.style.font = {size_dp = 10.5}
		al.style.text_color = asig.hovered ? theme.text_color : theme.text_muted_color
	}
	ui_pop_parent(ctx)

	// Segmented Engine Toggle Pill: [ 重制 | Classic ] (individual halves mark `.Titlebar_Control` without overlap!)
	eng_pill := ui_make_box_s(ctx, "##tb_engine_seg", {.Draw_Background, .Draw_Border})
	eng_pill.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	eng_pill.style.direction = .X
	eng_pill.style.align = {.Start, .Center}
	eng_pill.style.padding = {2.0, 2.0, 2.0, 2.0}
	eng_pill.style.gap = 2.0
	eng_pill.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	eng_pill.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.06)
	eng_pill.style.border_color = color_with_alpha(theme.divider_color, theme.divider_color.a * 0.7)
	eng_pill.style.border_width = 1.0

	ui_push_parent(ctx, eng_pill)
	rem_flags := UI_Box_Flags{.Draw_Background, .Draw_Text, .Titlebar_Control}
	if !theme.is_dark do rem_flags += {.Draw_Border}
	rem_box := ui_make_box_s(ctx, "##tb_engine_rem", rem_flags)
	rem_box.text = "重制"
	rem_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	rem_box.style.padding = {compact ? 5.0 : 7.0, 0, compact ? 5.0 : 7.0, 0}
	rem_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	rem_box.style.background_color = theme.is_dark ? color_with_alpha(theme.overlay_tint_color, 0.14) : Color{1.0, 1.0, 1.0, 1.0}
	rem_box.style.border_color = theme.hairline_color
	rem_box.style.border_width = 1.0
	rem_box.style.font = {size_dp = 10.0, weight = 600}
	rem_box.style.text_color = theme.text_color
	rem_box.style.text_align = .Center

	cls_box := ui_make_box_s(ctx, "##tb_engine_classic", {.Clickable, .Hoverable, .Draw_Background, .Draw_Text, .Titlebar_Control})
	cls_box.text = compact ? "Classic" : "Classic / 经典"
	cls_box.role = .Button
	cls_box.aria.label = "Classic / 经典"
	cls_box.a11y_id = a11y.NODE_BTN_CLASSIC
	cls_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	cls_box.style.padding = {compact ? 5.0 : 7.0, 0, compact ? 5.0 : 7.0, 0}
	cls_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	cls_box.style.font = {size_dp = 10.0}
	cls_box.style.text_align = .Center
	cls_box.style.cursor = .Pointer

	sig_cls := ui_signal_from_box(ctx, cls_box)
	cls_box.style.background_color = color_with_alpha(theme.overlay_tint_color, sig_cls.pressed ? 0.18 : (sig_cls.hovered ? 0.10 : 0.0))
	cls_box.style.text_color = sig_cls.hovered ? theme.text_color : theme.text_muted_color
	if sig_cls.clicked do action = .Toggle_Classic

	ui_pop_parent(ctx) // eng_pill
	ui_pop_parent(ctx) // cluster
	return action
}

// Single-bar L1 Titlebar for non-split views (Inbox, Home, Start, Plugins, Fallback).
titlebar_build :: proc(
	tb: ^Titlebar_State,
	ctx: ^UI_Context,
	theme: ^Theme,
	host_ctx: proto.Host_Context,
	areas: proto.Safe_Areas,
	active_title: string,
	active_icon: Icon_Kind,
	pi_name: string,
	rail_collapsed: bool,
	menu_open: bool,
	no_rail: bool = false,
	show_back_home: bool = false,
	pending_plugins: int = 0,
	rail_w_dp: f32 = 0.0,
) -> (action: Titlebar_Action) {
	tb.height_dp = titlebar_compute_height(areas)
	right_safe := titlebar_compute_windows_right_inset(ctx.win_w, host_ctx, areas)
	mac_left := titlebar_compute_macos_left_inset(host_ctx, areas)
	left_pad: f32 = 0.0
	if host_ctx.platform == .MacOS {
		left_pad = max(0.0, mac_left - (no_rail ? 0.0 : rail_w_dp))
	} else if no_rail {
		left_pad = max(10.0, areas.inset_left)
	}
	// Center controls vertically at `tb_h / 2` to match macOS traffic lights & native capsules (`M-42`),
	// while bottom-anchored tabs (`align_self = .End`) remain cleanly bridged to the L2 reading pod!
	ultra_compact := (host_ctx.platform == .MacOS && ctx.win_w < 560.0) || (host_ctx.platform != .MacOS && ctx.win_w < 500.0)
	right_ctrl_est: f32 = ultra_compact ? 106.0 : 180.0
	avail_title_w := (ctx.win_w - (no_rail ? 0.0 : rail_w_dp)) - left_pad - right_safe - right_ctrl_est

	row := ui_make_box_s(ctx, "##titlebar_row", {.Titlebar_Drag})
	row.role = .Toolbar
	row.aria.label = "Titlebar"
	row.a11y_id = a11y.NODE_TITLEBAR
	row.style.size = {ui_pct(1.0, 0.0), ui_px(tb.height_dp, 1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.padding = {left_pad, 0, right_safe, 0}
	row.style.gap = 6.0

	ui_push_parent(ctx, row)

	if show_back_home {
		hb := ui_button(ctx, theme, "##tb_back_home", "Home", .Chevron_Left, .Ghost, .Small, false, {.Titlebar_Control})
		if hb.clicked do action = .Go_Home
	} else if rail_collapsed && !no_rail && avail_title_w >= 34.0 {
		sig := ui_icon_button(ctx, theme, "##tb_rail_toggle", .Panel_Left, "Expand Sidebar", 24.0, false, false, {.Titlebar_Control}, a11y.NODE_BTN_TOGGLE_RAIL)
		if sig.clicked do action = .Toggle_Rail
	}

	if len(active_title) > 0 && avail_title_w >= 96.0 {
		tab := ui_make_box_s(ctx, "##tb_active_tab", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Truncate, .Titlebar_Drag})
		tab.style.size = {ui_text_sz(8.0, 0.3), ui_px(32.0, 1.0)}
		tab.style.min_size = {96.0, 28.0}
		tab.style.max_size = {260.0, 34.0}
		tab.style.align_self = {.None, .End}
		tab.style.padding = {12.0, 0, 12.0, 0}
		tab.style.border_radius = {6.0, 6.0, 0.0, 0.0}
		tab.style.background_color = theme.background
		tab.style.border_color = theme.hairline_color
		tab.style.border_width = 1.0
		tab.style.font = {size_dp = 11.5, weight = 600}
		tab.style.text_color = theme.text_color
		tab.style.text_align = .Center_Left
		tab.icon = active_icon
		tab.icon_size = 13.0
		tab.icon_color = theme.accent_color
		tab.text = ui_frame_string(ctx, active_title)
	}

	spacer := ui_make_box_s(ctx, "##tb_drag_spacer", {.Titlebar_Drag})
	spacer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}

	// Keep unified compact right controls consistent across every board (`W-16`, `M-35`).
	ract := titlebar_build_right_controls(tb, ctx, theme, menu_open, pending_plugins, compact = true, ultra_compact = ultra_compact)
	if ract != .None do action = ract

	ui_pop_parent(ctx) // row
	return action
}

titlebar_sync_reported_rects :: proc(tb: ^Titlebar_State, current: []Rect) -> bool {
	changed := len(current) != len(tb.last_reported)
	if !changed {
		for r, i in current {
			p := tb.last_reported[i]
			if abs(r.x0 - p.x0) > 0.5 || abs(r.y0 - p.y0) > 0.5 || abs(r.x1 - p.x1) > 0.5 || abs(r.y1 - p.y1) > 0.5 {
				changed = true
				break
			}
		}
	}
	if changed {
		clear(&tb.last_reported)
		for r in current {
			append(&tb.last_reported, r)
		}
	}
	return changed
}
