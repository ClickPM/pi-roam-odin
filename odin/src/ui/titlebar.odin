package pi_odin_ui

import a11y "../a11y"
import proto "../proto"

// L1 Translucent Titlebar (`Glass-Odin v1.0`: `38dp` default, respects `areas.titlebar` / `areas.insets`
// and `host.platform` for macOS left traffic-lights vs Windows right caption buttons).
// Built purely on retained `UI_Box` nodes tagged `.Titlebar_Control` / `.Titlebar_Drag` so
// `host.titlebar_controls` and hit-testing derive directly from the live flex layout!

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
}

Titlebar_State :: struct {
	height_dp:     f32,
	last_reported: [dynamic]Rect,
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

// Builds the L1 translucent Titlebar `UI_Box` inside the right main column (aligned flush above the L2 pod).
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
) -> (action: Titlebar_Action) {
	tb.height_dp = titlebar_compute_height(areas)
	right_safe := titlebar_compute_windows_right_inset(ctx.win_w, host_ctx, areas)

	row := ui_make_box_s(ctx, "##titlebar_row", {.Titlebar_Drag})
	row.role = .Toolbar
	row.aria.label = "Titlebar"
	row.a11y_id = a11y.NODE_TITLEBAR
	row.style.size = {ui_pct(1.0, 0.0), ui_px(tb.height_dp, 1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.padding = {0, 0, right_safe, 0}
	row.style.gap = 6.0

	ui_push_parent(ctx, row)

	// Optional Rail Expand icon button when sidebar is collapsed
	if rail_collapsed {
		sig := ui_icon_button(ctx, theme, "##tb_rail_toggle", .Panel_Left, "Expand Sidebar", 26.0, false, false, {.Titlebar_Control}, a11y.NODE_BTN_TOGGLE_RAIL)
		if sig.clicked do action = .Toggle_Rail
	}

	// Fused L2 active session tab (`6dp` top radius, flush with solid L2 Reading Pod beneath)
	tab := ui_make_box_s(ctx, "##tb_active_tab", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Truncate, .Titlebar_Drag})
	tab.style.size = {ui_text_sz(8.0, 0.3), ui_px(min(32.0, tb.height_dp - 4.0), 1.0)}
	tab.style.min_size = {120.0, 28.0}
	tab.style.max_size = {256.0, 34.0}
	tab.style.align_self = {.None, .End}
	tab.style.padding = {12.0, 0, 12.0, 0}
	tab.style.border_radius = {6.0, 6.0, 0.0, 0.0}
	tab.style.background_color = theme.background
	tab.style.border_color = theme.hairline_color
	tab.style.border_width = 1.0
	tab.style.font = {size_dp = 11.5}
	tab.style.text_color = theme.text_color
	tab.style.text_align = .Center_Left
	tab.icon = active_icon
	tab.icon_size = 13.0
	tab.icon_color = theme.accent_color
	title := len(active_title) > 0 ? active_title : (len(pi_name) > 0 ? pi_name : "Pi Roam · Remastered")
	tab.text = ui_frame_string(ctx, title)

	// Flexible drag spacer filling remaining titlebar width (`Hit_Kind.Drag`)
	spacer := ui_make_box_s(ctx, "##tb_drag_spacer", {.Titlebar_Drag})
	spacer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}

	// `+` Quick Menu button (opens L3 frosted glass cascading menu)
	sig_plus := ui_icon_button(ctx, theme, "##tb_quick_menu", .Plus, "Quick Menu", 26.0, menu_open, false, {.Titlebar_Control}, a11y.NODE_BTN_QUICK_MENU)
	tb.quick_btn_rect = sig_plus.box.rect
	if sig_plus.pressed do action = .Toggle_Quick_Menu

	// Theme toggle pill (Lucide Moon/Sun + active theme family)
	theme_lbl := theme.is_dark ? "Dark" : "Light"
	if theme.id == "merino_dark" || theme.id == "merino_light" {
		theme_lbl = "Merino"
	}
	theme_icon := theme.is_dark ? Icon_Kind.Moon : Icon_Kind.Sun
	sig_theme := ui_button(ctx, theme, "##tb_theme_toggle", theme_lbl, theme_icon, .Secondary, .Small, false, {.Titlebar_Control}, a11y.NODE_BTN_THEME)
	if sig_theme.clicked do action = .Cycle_Theme

	// Segmented Engine Toggle Pill matching `.engine` in `docs/design/prototype/index.html`:
	// [ 重制 | 经典 ] — clicking `Classic / 经典` emits `{"type":"toggle"}`!
	eng_pill := ui_make_box_s(ctx, "##tb_engine_seg", {.Draw_Background, .Draw_Border, .Titlebar_Control})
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
	// Active "Remastered" half
	rem_box := ui_make_box_s(ctx, "##tb_engine_rem", {.Draw_Background, .Draw_Text, .No_Touchy})
	rem_box.text = "重制"
	rem_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	rem_box.style.padding = {7.0, 0, 7.0, 0}
	rem_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	rem_box.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.14)
	rem_box.style.font = {size_dp = 10.0}
	rem_box.style.text_color = theme.text_color
	rem_box.style.text_align = .Center

	// Clickable "Classic / 经典" half
	cls_box := ui_make_box_s(ctx, "##tb_engine_classic", {.Clickable, .Hoverable, .Draw_Background, .Draw_Text, .Titlebar_Control})
	cls_box.text = "Classic / 经典"
	cls_box.role = .Button
	cls_box.aria.label = "Classic / 经典"
	cls_box.a11y_id = a11y.NODE_BTN_CLASSIC
	cls_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	cls_box.style.padding = {7.0, 0, 7.0, 0}
	cls_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	cls_box.style.font = {size_dp = 10.0}
	cls_box.style.text_align = .Center
	cls_box.style.cursor = .Pointer

	sig_cls := ui_signal_from_box(ctx, cls_box)
	cls_box.style.background_color = color_with_alpha(theme.overlay_tint_color, sig_cls.pressed ? 0.18 : (sig_cls.hovered ? 0.10 : 0.0))
	cls_box.style.text_color = sig_cls.hovered ? theme.text_color : theme.text_muted_color
	if sig_cls.clicked do action = .Toggle_Classic

	ui_pop_parent(ctx) // eng_pill
	ui_pop_parent(ctx) // row
	return action
}

// Compares freshly collected `.Titlebar_Control` rects against `last_reported` and returns true if changed.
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
