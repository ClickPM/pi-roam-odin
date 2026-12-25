package pi_odin_ui

import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import a11y "../a11y"
import proto "../proto"

// L1 Translucent Titlebar (`38dp` macOS default, `48dp` Windows default, respects `areas.titlebar`
// and `areas.insets` for macOS `76dp` left traffic-lights vs Windows `146dp` right caption buttons
// = `138dp` three caption keys + `8dp` gap).
// Right cluster displays only `[ Remastered | Classic ]` and the Account pill (`WindowActions.dc.html`).

TITLEBAR_DEFAULT_H_DP         :: f32(38.0)
TITLEBAR_WINDOWS_DEFAULT_H_DP :: f32(48.0)
MACOS_TRAFFIC_INSET           :: f32(76.0)
MACOS_RIGHT_MARGIN_DP         :: f32(6.0)
WINDOWS_CAPTION_INSET         :: f32(146.0)

Titlebar_Action :: enum u8 {
	None,
	Toggle_Classic,
	Open_Account,
	Go_Home,
}

Titlebar_State :: struct {
	height_dp:     f32,
	last_reported: [dynamic]Rect,
}

titlebar_destroy :: proc(tb: ^Titlebar_State) {
	delete(tb.last_reported)
}

titlebar_is_macos :: proc(host_ctx: proto.Host_Context) -> bool {
	return host_ctx.platform == .MacOS || (host_ctx.platform == .Unknown && ODIN_OS == .Darwin)
}

titlebar_compute_height :: proc(host_ctx: proto.Host_Context, areas: proto.Safe_Areas) -> f32 {
	if areas.received && areas.titlebar_h >= 24.0 && areas.titlebar_h <= 80.0 {
		return areas.titlebar_h
	}
	return titlebar_is_macos(host_ctx) ? TITLEBAR_DEFAULT_H_DP : TITLEBAR_WINDOWS_DEFAULT_H_DP
}

titlebar_compute_right_inset :: proc(win_w: f32, host_ctx: proto.Host_Context, areas: proto.Safe_Areas) -> f32 {
	if titlebar_is_macos(host_ctx) {
		inset := max(MACOS_RIGHT_MARGIN_DP, areas.inset_right)
		if areas.received && areas.titlebar_w > 0 && win_w > areas.titlebar_x + areas.titlebar_w {
			inset = max(inset, win_w - (areas.titlebar_x + areas.titlebar_w))
		}
		return inset
	}
	// Windows fullscreen reports titlebar_h == 0 (no caption buttons): reserve only the standard right margin.
	if areas.received && areas.titlebar_h <= 0.0 {
		return max(MACOS_RIGHT_MARGIN_DP, areas.inset_right)
	}
	win_cap := WINDOWS_CAPTION_INSET
	if areas.received && areas.titlebar_w > 0 && win_w > areas.titlebar_x + areas.titlebar_w {
		win_cap = max(win_cap, win_w - (areas.titlebar_x + areas.titlebar_w))
	}
	return max(win_cap, areas.inset_right)
}

titlebar_compute_macos_left_inset :: proc(host_ctx: proto.Host_Context, areas: proto.Safe_Areas) -> f32 {
	if titlebar_is_macos(host_ctx) {
		if areas.received {
			reported := max(areas.inset_left, areas.titlebar_x)
			if reported > 0 || areas.titlebar_h <= 0 {
				return reported
			}
		}
		return MACOS_TRAFFIC_INSET
	}
	return max(0.0, areas.inset_left)
}

user_avatar_initial :: proc(user_name: string, allocator := context.temp_allocator) -> string {
	trimmed := strings.trim_space(user_name)
	if len(trimmed) == 0 do return ""
	r, _ := utf8.decode_rune_in_string(trimmed)
	if r == utf8.RUNE_ERROR do return ""
	up := unicode.to_upper(r)
	buf, n := utf8.encode_rune(up)
	return strings.clone(string(buf[:n]), allocator)
}

titlebar_measure_right_controls_width :: proc(
	ctx: ^UI_Context,
	i18n: ^I18n_State,
	user_name: string,
	hide_user_name: bool,
	classic_only: bool = false,
) -> f32 {
	seg_font := UI_Font_Spec{size_dp = 10.0}
	cls_w := ui_measure_text(ctx, i18n_tr(i18n, .Window_Engine_Classic), seg_font) + 16.0
	seg_w: f32 = 4.0 + cls_w
	if !classic_only {
		rem_w := ui_measure_text(ctx, i18n_tr(i18n, .Window_Engine_Remastered), seg_font) + 16.0
		seg_w += rem_w
	}

	acct_w: f32 = 26.0
	trimmed := strings.trim_space(user_name)
	if len(trimmed) > 0 && !hide_user_name {
		name_w := min(f32(96.0), ui_measure_text(ctx, trimmed, UI_Font_Spec{size_dp = 11.0}))
		acct_w = 3.0 + 20.0 + 6.0 + name_w + 8.0
	}
	// Left spacing 10dp + engine toggle + 6dp gap + account control
	return 10.0 + seg_w + 6.0 + acct_w
}

// Emits the right-side Titlebar Controls cluster (`WindowActions.dc.html`):
// `[ Remastered | Classic ]` segmented engine toggle (or `[ Classic ]` when `classic_only`) +
// Account capsule (avatar + name or User icon).
titlebar_build_right_controls :: proc(
	tb: ^Titlebar_State,
	ctx: ^UI_Context,
	theme: ^Theme,
	i18n: ^I18n_State,
	user_name: string,
	hide_user_name: bool = false,
	classic_only: bool = false,
) -> (action: Titlebar_Action) {
	_ = tb
	cluster := ui_make_box_s(ctx, "##tb_right_cluster", {})
	cluster.style.size = {ui_children_sum(1.0), ui_pct(1.0, 0.0)}
	cluster.style.direction = .X
	cluster.style.align = {.Start, .Center}
	cluster.style.padding = {10.0, 0, 0, 0}
	cluster.style.gap = 6.0
	ui_push_parent(ctx, cluster)

	// 1. Segmented Engine Toggle Pill: [ Remastered | Classic ] (`24dp` high, `r=6`, `pad=2`, no border)
	eng_pill := ui_make_box_s(ctx, "##tb_engine_seg", {.Draw_Background})
	eng_pill.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	eng_pill.style.direction = .X
	eng_pill.style.align = {.Start, .Center}
	eng_pill.style.padding = {2.0, 2.0, 2.0, 2.0}
	eng_pill.style.gap = 0.0
	eng_pill.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	eng_pill.style.background_color = color_with_alpha(theme.overlay_tint_color, theme.is_dark ? 0.06 : 0.05)

	ui_push_parent(ctx, eng_pill)
	if !classic_only {
		rem_box := ui_make_box_s(ctx, "##tb_engine_rem", {.Draw_Background, .Draw_Text, .Titlebar_Control})
		rem_box.text = ui_frame_string(ctx, i18n_tr(i18n, .Window_Engine_Remastered))
		rem_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
		rem_box.style.padding = {8.0, 0, 8.0, 0}
		rem_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		rem_box.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.14)
		rem_box.style.font = {size_dp = 10.0}
		rem_box.style.text_color = theme.text_color
		rem_box.style.text_align = .Center
	}

	cls_box := ui_make_box_s(ctx, "##tb_engine_classic", {.Clickable, .Hoverable, .Draw_Background, .Draw_Text, .Titlebar_Control})
	cls_box.text = ui_frame_string(ctx, i18n_tr(i18n, .Window_Engine_Classic))
	cls_box.role = .Button
	cls_box.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Window_Engine_Switch_To_Classic))
	cls_box.a11y_id = a11y.NODE_BTN_CLASSIC
	cls_box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	cls_box.style.padding = {8.0, 0, 8.0, 0}
	cls_box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	cls_box.style.font = {size_dp = 10.0}
	cls_box.style.text_align = .Center
	cls_box.style.cursor = .Pointer

	sig_cls := ui_signal_from_box(ctx, cls_box)
	cls_box.style.background_color = color_with_alpha(theme.overlay_tint_color, sig_cls.pressed ? 0.18 : (sig_cls.hovered ? 0.10 : 0.0))
	cls_box.style.text_color = color_lerp(theme.l1_muted_color, theme.text_color, cls_box.hot_t)
	if sig_cls.clicked do action = .Toggle_Classic
	ui_pop_parent(ctx) // eng_pill

	// 2. Account Control: Avatar + Name capsule (`26dp`, `r=13`) when `user_name` is present,
	//    or `26dp` User icon button when `user_name` is empty.
	trimmed_user := strings.trim_space(user_name)
	if len(trimmed_user) == 0 {
		acct_btn := ui_make_box_s(ctx, "##tb_acct_btn", {.Clickable, .Hoverable, .Draw_Background, .Titlebar_Control})
		acct_btn.icon = .User
		acct_btn.icon_size = 15.0
		acct_btn.role = .Button
		acct_btn.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Window_Account_Preferences))
		acct_btn.style.size = {ui_px(26.0, 1.0), ui_px(26.0, 1.0)}
		acct_btn.style.border_radius = {13.0, 13.0, 13.0, 13.0}
		acct_btn.style.cursor = .Pointer
		sig_acct := ui_signal_from_box(ctx, acct_btn)
		acct_btn.style.background_color = color_with_alpha(theme.overlay_tint_color, max(0.10 * acct_btn.hot_t, 0.18 * acct_btn.active_t))
		acct_btn.icon_color = color_lerp(theme.l1_muted_color, theme.text_color, acct_btn.hot_t)
		if sig_acct.clicked do action = .Open_Account
	} else {
		acct_pill := ui_make_box_s(ctx, "##tb_acct_btn", {.Clickable, .Hoverable, .Draw_Background, .Titlebar_Control})
		acct_pill.role = .Button
		acct_pill.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Window_Account_Preferences))
		acct_pill.style.direction = .X
		acct_pill.style.align = {.Center, .Center}
		acct_pill.style.border_radius = {13.0, 13.0, 13.0, 13.0}
		acct_pill.style.cursor = .Pointer
		if hide_user_name {
			acct_pill.style.size = {ui_px(26.0, 1.0), ui_px(26.0, 1.0)}
			acct_pill.style.padding = {3.0, 0, 3.0, 0}
			acct_pill.style.gap = 0.0
		} else {
			acct_pill.style.size = {ui_children_sum(1.0), ui_px(26.0, 1.0)}
			acct_pill.style.padding = {3.0, 0, 8.0, 0}
			acct_pill.style.gap = 6.0
		}
		sig_acct := ui_signal_from_box(ctx, acct_pill)
		acct_pill.style.background_color = color_with_alpha(theme.overlay_tint_color, max(0.10 * acct_pill.hot_t, 0.18 * acct_pill.active_t))
		if sig_acct.clicked do action = .Open_Account

		ui_push_parent(ctx, acct_pill)
		av := ui_make_box_s(ctx, "##tb_acct_avatar", {.Draw_Background, .Draw_Text, .No_Touchy})
		av.text = ui_frame_string(ctx, user_avatar_initial(trimmed_user))
		av.style.size = {ui_px(20.0, 1.0), ui_px(20.0, 1.0)}
		av.style.border_radius = {10.0, 10.0, 10.0, 10.0}
		av.style.background_color = COLOR_PI_DOT_SKY
		av.style.font = {size_dp = 10.0, weight = 600}
		av.style.text_color = color_hex(0x071018)
		av.style.text_align = .Center

		if !hide_user_name {
			nm := ui_make_box_s(ctx, "##tb_acct_name", {.Draw_Text, .Text_Truncate, .No_Touchy})
			nm.text = ui_frame_string(ctx, trimmed_user)
			nm.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
			nm.style.max_size = {96.0, 22.0}
			nm.style.font = {size_dp = 11.0}
			nm.style.text_color = color_lerp(theme.l1_muted_color, theme.text_color, acct_pill.hot_t)
			nm.style.text_align = .Center_Left
		}
		ui_pop_parent(ctx) // acct_pill
	}

	ui_pop_parent(ctx) // cluster
	return action
}

// Single-bar L1 Titlebar for non-split views (Inbox, Home, Start, Plugins, Fallback).
titlebar_build :: proc(
	tb: ^Titlebar_State,
	ctx: ^UI_Context,
	theme: ^Theme,
	i18n: ^I18n_State,
	host_ctx: proto.Host_Context,
	areas: proto.Safe_Areas,
	page_title: string,
	page_subtitle: string,
	user_name: string,
	no_rail: bool = false,
	show_back_home: bool = false,
	rail_w_dp: f32 = 0.0,
) -> (action: Titlebar_Action) {
	tb.height_dp = titlebar_compute_height(host_ctx, areas)
	right_safe := titlebar_compute_right_inset(ctx.win_w, host_ctx, areas)
	mac_left := titlebar_compute_macos_left_inset(host_ctx, areas)
	left_pad: f32 = 0.0
	if titlebar_is_macos(host_ctx) {
		left_pad = max(0.0, mac_left - (no_rail ? 0.0 : rail_w_dp))
	} else if no_rail {
		left_pad = max(6.0, areas.inset_left)
	}

	right_w_full := titlebar_measure_right_controls_width(ctx, i18n, user_name, false, false)
	right_w_avatar := titlebar_measure_right_controls_width(ctx, i18n, user_name, true, false)
	right_w_classic := titlebar_measure_right_controls_width(ctx, i18n, user_name, true, true)
	bar_w := max(0.0, ctx.win_w - (no_rail ? 0.0 : rail_w_dp))
	avail_full := bar_w - left_pad - right_safe - right_w_full
	avail_avatar := bar_w - left_pad - right_safe - right_w_avatar
	avail_classic := bar_w - left_pad - right_safe - right_w_classic

	title_font := UI_Font_Spec{size_dp = 11.5, weight = 600}
	sub_font := UI_Font_Spec{size_dp = 11.5}
	title_w := len(page_title) > 0 ? ui_measure_text(ctx, page_title, title_font) : f32(0.0)
	sub_w := len(page_subtitle) > 0 ? ui_measure_text(ctx, page_subtitle, sub_font) : f32(0.0)
	back_w := show_back_home ? (ui_measure_text(ctx, i18n_tr(i18n, .Account_Preferences_Home), UI_Font_Spec{size_dp = 10.5}) + 36.0) : f32(0.0)

	hide_user_name := false
	if len(strings.trim_space(user_name)) > 0 {
		if len(page_title) > 0 {
			need_w := 12.0 + title_w + (len(page_subtitle) > 0 ? (8.0 + sub_w) : 0.0)
			hide_user_name = need_w > avail_full
		} else if show_back_home {
			hide_user_name = back_w > avail_full
		} else {
			hide_user_name = avail_full < 0.0
		}
	}
	classic_only := avail_avatar < 0.0 || (show_back_home && back_w > avail_avatar) || (len(page_title) > 0 && avail_avatar < 48.0)
	if classic_only {
		hide_user_name = true
	}
	avail_left := classic_only ? avail_classic : (hide_user_name ? avail_avatar : avail_full)

	row := ui_make_box_s(ctx, "##titlebar_row", {.Titlebar_Drag})
	row.role = .Toolbar
	row.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Window_Titlebar))
	row.a11y_id = a11y.NODE_TITLEBAR
	row.style.size = {ui_pct(1.0, 0.0), ui_px(tb.height_dp, 1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.padding = {left_pad, 0, right_safe, 0}
	row.style.gap = 0.0

	ui_push_parent(ctx, row)

	if show_back_home {
		hb := ui_button(ctx, theme, "##tb_back_home", i18n_tr(i18n, .Account_Preferences_Home), .Chevron_Left, .Ghost, .Small, false, {.Titlebar_Control})
		hb.box.style.text_color = color_lerp(theme.l1_muted_color, theme.text_color, hb.box.hot_t)
		hb.box.icon_color = hb.box.style.text_color
		if hb.clicked do action = .Go_Home

		spacer := ui_make_box_s(ctx, "##tb_drag_spacer", {.Titlebar_Drag})
		spacer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	} else if len(page_title) > 0 && avail_left > 16.0 {
		// Non-clickable L1 page header (`Inbox.dc.html`): 12dp left pad, bold title + 8dp gap + L1 dim subtitle.
		hdr := ui_make_box_s(ctx, "##tb_page_header", {.Clip, .Titlebar_Drag})
		hdr.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
		hdr.style.direction = .X
		hdr.style.align = {.Start, .Center}
		hdr.style.padding = {12.0, 0, 0, 0}
		hdr.style.gap = 8.0
		ui_push_parent(ctx, hdr)

		avail_text := max(0.0, avail_left - 12.0)
		show_sub := len(page_subtitle) > 0 && avail_text >= title_w + 8.0 + 24.0
		title_box := ui_make_box_s(ctx, "##tb_page_title", {.Draw_Text, .Text_Truncate, .Titlebar_Drag})
		title_box.text = ui_frame_string(ctx, page_title)
		title_box.style.size = {UI_Size{kind = .Text_Content, value = 0, strictness = show_sub ? 1.0 : 0.0}, ui_px(22.0, 1.0)}
		title_box.style.font = title_font
		title_box.style.text_color = theme.text_color
		title_box.style.text_align = .Center_Left

		if show_sub {
			sub_box := ui_make_box_s(ctx, "##tb_page_subtitle", {.Draw_Text, .Text_Truncate, .Titlebar_Drag})
			sub_box.text = ui_frame_string(ctx, page_subtitle)
			sub_box.style.size = {UI_Size{kind = .Text_Content, value = 0, strictness = 0.0}, ui_px(22.0, 1.0)}
			sub_box.style.font = sub_font
			sub_box.style.text_color = theme.l1_dim_color
			sub_box.style.text_align = .Center_Left
		}

		spacer := ui_make_box_s(ctx, "##tb_drag_spacer", {.Titlebar_Drag})
		spacer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
		ui_pop_parent(ctx) // hdr
	} else {
		spacer := ui_make_box_s(ctx, "##tb_drag_spacer", {.Titlebar_Drag})
		spacer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	}

	ract := titlebar_build_right_controls(tb, ctx, theme, i18n, user_name, hide_user_name, classic_only)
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
