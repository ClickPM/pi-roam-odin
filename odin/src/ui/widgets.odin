package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import ime "../ime"
import proto "../proto"

// Glass-Odin Design System v1.0 Immediate-Mode Widget Library (`docs/design-system.md` §7.2).
// Built purely on the retained-key `UI_Box` + flex layout engine with exact `overlay_tint`
// alpha ramps (`0.06 / 0.10 / 0.12 / 0.18`), `1.5px` Lucide icons, checkboxes, toggle switches,
// segmented controls, dropdown triggers (`120ms` rotating chevron), avatars, and GPU arc rings.

Button_Variant :: enum u8 {
	Ghost,
	Secondary,
	Primary,
	Danger,
}

Button_Size :: enum u8 {
	Small,   // 22dp, r=4, font=10.5
	Default, // 28dp, r=6, font=11.0
	Large,   // 34dp, r=7, font=12.0
}

Pill_Tone :: enum u8 {
	Neutral,
	Accent,
	Green,
	Yellow,
	Red,
}

ui_button :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	label: string,
	icon: Icon_Kind = .None,
	variant: Button_Variant = .Secondary,
	size: Button_Size = .Default,
	active: bool = false,
	extra_flags: UI_Box_Flags = {},
	a11y_id: u64 = 0,
) -> UI_Signal {
	h: f32 = 28.0
	rad: f32 = 6.0
	fsz: f32 = 11.0
	pad_x: f32 = 10.0
	switch size {
	case .Small:
		h = 22.0; rad = 4.0; fsz = 10.5; pad_x = 8.0
	case .Default:
		h = 28.0; rad = 6.0; fsz = 11.0; pad_x = 10.0
	case .Large:
		h = 34.0; rad = 7.0; fsz = 12.0; pad_x = 14.0
	}

	disabled := .Disabled in extra_flags
	flags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + extra_flags
	if len(label) > 0 do flags += {.Draw_Text}
	box := ui_make_box_s(ctx, id, flags)
	box.text = ui_frame_string(ctx, label)
	box.icon = icon
	box.icon_size = size == .Small ? 12.0 : 14.0
	box.role = .Button
	box.aria.label = len(label) > 0 ? box.text : ui_display_part(id)
	box.aria.disabled = disabled
	box.a11y_id = a11y_id
	box.style.size = {ui_text_sz(0, 1.0), ui_px(h, 1.0)}
	box.style.padding = {pad_x, 0, pad_x, 0}
	box.style.border_radius = {rad, rad, rad, rad}
	box.style.font = {size_dp = fsz, weight = variant == .Primary ? 600 : 400}
	box.style.text_align = .Center
	box.style.cursor = disabled ? .Default : .Pointer

	sig := ui_signal_from_box(ctx, box)

	if disabled {
		fg := color_lerp(theme.text_muted_color, theme.surface_color, 0.50)
		box.style.background_color = variant == .Ghost ? Color{} : color_with_alpha(theme.overlay_tint_color, 0.04)
		box.style.text_color = fg
		box.icon_color = fg
		return sig
	}

	// Glass-Odin exact `overlay_tint` alpha ramp (0.06 / 0.10 / 0.12 / 0.18), animated via
	// retained `hot_t` / `active_t` — resting states land exactly on the spec alphas.
	active_f: f32 = active ? 1.0 : 0.0
	switch variant {
	case .Ghost:
		a: f32 = active ? 0.14 : 0.0
		if !active do a = max(a, 0.10 * box.hot_t)
		a = max(a, 0.18 * box.active_t)
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
		fg_t := max(box.hot_t, active_f)
		box.style.text_color = color_lerp(theme.text_muted_color, theme.text_color, fg_t)
		box.icon_color = box.style.text_color

	case .Secondary:
		a: f32 = active ? 0.14 : 0.06
		if !active do a += (0.12 - 0.06) * box.hot_t
		a = max(a, 0.18 * box.active_t)
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
		fg_t := max(box.hot_t, active_f)
		box.style.text_color = color_lerp(theme.text_muted_color, theme.text_color, fg_t)
		box.icon_color = box.style.text_color

	case .Primary:
		col := color_lerp(theme.accent_color, theme.overlay_tint_color, 0.12 * box.hot_t)
		col = color_lerp(col, Color{0, 0, 0, 1}, 0.12 * box.active_t)
		box.style.background_color = col
		box.style.text_color = theme.on_accent_color
		box.icon_color = theme.on_accent_color

	case .Danger:
		a: f32 = 0.16 + (0.24 - 0.16) * box.hot_t
		a = max(a, 0.32 * box.active_t)
		fg := theme.is_dark ? color_lerp(theme.danger_color, Color{1.0, 0.76, 0.78, 1.0}, 0.45) : color_lerp(theme.danger_color, Color{0.52, 0.05, 0.08, 1.0}, 0.22)
		box.flags += {.Draw_Border}
		box.style.background_color = color_with_alpha(theme.danger_color, a)
		box.style.border_color = color_with_alpha(theme.danger_color, theme.is_dark ? 0.38 : 0.32)
		box.style.border_width = 1.0
		box.style.text_color = fg
		box.icon_color = fg
	}

	return sig
}

ui_icon_button :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	icon: Icon_Kind,
	aria_label: string,
	size_dp: f32 = 28.0,
	active: bool = false,
	show_badge_dot: bool = false,
	extra_flags: UI_Box_Flags = {},
	a11y_id: u64 = 0,
	icon_size_dp: f32 = 0.0,
) -> UI_Signal {
	rad: f32 = size_dp <= 24.0 ? 4.0 : 6.0
	disabled := .Disabled in extra_flags
	box := ui_make_box_s(ctx, id, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + extra_flags)
	box.icon = icon
	box.icon_size = icon_size_dp > 0.0 ? icon_size_dp : (size_dp <= 24.0 ? 13.0 : 15.0)
	box.role = .Button
	box.aria.label = ui_frame_string(ctx, aria_label)
	box.aria.expanded = active
	box.aria.disabled = disabled
	box.a11y_id = a11y_id
	box.style.size = {ui_px(size_dp, 1.0), ui_px(size_dp, 1.0)}
	box.style.border_radius = {rad, rad, rad, rad}
	box.style.cursor = disabled ? .Default : .Pointer

	sig := ui_signal_from_box(ctx, box)
	if disabled {
		box.style.background_color = Color{}
		box.icon_color = color_lerp(theme.text_muted_color, theme.surface_color, 0.50)
	} else {
		a: f32 = active ? 0.14 : 0.0
		if !active do a = max(a, 0.10 * box.hot_t)
		a = max(a, 0.18 * box.active_t)
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
		active_f: f32 = active ? 1.0 : 0.0
		box.icon_color = color_lerp(theme.text_muted_color, theme.text_color, max(box.hot_t, active_f))
	}

	// Hit forgiveness: compact icon buttons (<= 24dp) get a forgiving invisible hit target
	// so dense toolbars never feel twitchy — the visual rect is strictly unchanged.
	if size_dp <= 24.0 {
		m: f32 = min(3.0, (24.0 - size_dp) * 0.5 + 2.0)
		box.style.hit_overflow = {m, m, m, m}
	}

	if show_badge_dot {
		ui_push_parent(ctx, box)
		dot := ui_make_box_f(ctx, {.Float_X, .Float_Y, .Draw_Background, .No_Touchy}, "%s##dot", id)
		dot.float_pos = {size_dp - 9.0, 3.0}
		dot.style.size = {ui_px(6.0), ui_px(6.0)}
		dot.style.border_radius = {3.0, 3.0, 3.0, 3.0}
		dot.style.background_color = theme.accent_color
		ui_pop_parent(ctx)
	}
	return sig
}

// Standardized Checkbox / Radio row (`docs/design/prototype/index.html` `.ck`).
ui_checkbox_row :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	title: string,
	subtitle: string,
	checked: bool,
	is_radio: bool = false,
	disabled: bool = false,
) -> UI_Signal {
	flags := UI_Box_Flags{.Clickable, .Hoverable}
	if disabled do flags += {.Disabled}
	row := ui_make_box_s(ctx, id, flags)
	row.role = .Checkbox
	row.aria.label = ui_frame_string(ctx, title)
	row.aria.checked = checked
	row.aria.has_checked = true
	row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Start}
	row.style.padding = {2.0, 6.0, 2.0, 6.0}
	row.style.gap = 10.0
	row.style.cursor = disabled ? .Default : .Pointer

	sig := ui_signal_from_box(ctx, row)
	ui_push_parent(ctx, row)

	rad: f32 = is_radio ? 8.0 : 4.0
	bx := ui_make_box_f(ctx, {.Draw_Background, .Draw_Border, .No_Touchy}, "%s##bx", id)
	bx.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
	bx.style.border_radius = {rad, rad, rad, rad}
	if checked {
		bx.style.background_color = theme.accent_color
		bx.style.border_color = Color{}
		bx.icon = is_radio ? .Radio_Dot : .Check
		bx.icon_size = is_radio ? 9.5 : 11.5
		bx.icon_color = theme.on_accent_color
	} else {
		bx.style.background_color = Color{}
		bx.style.border_color = sig.hovered ? theme.text_color : theme.text_muted_color
		bx.style.border_width = 1.5
	}

	col := ui_make_box_f(ctx, {.No_Touchy}, "%s##txt", id)
	col.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	col.style.direction = .Y
	col.style.gap = 2.0
	ui_push_parent(ctx, col)

	ttl := ui_make_box_f(ctx, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##t", id)
	ttl.text = ui_frame_string(ctx, title)
	ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	ttl.style.font = {size_dp = 11.5, weight = 600}
	// Disabled text is always opaque (never translucent over frosted glass): pre-blend
	// the muted color 50% toward the local surface so it stays crisp everywhere.
	ttl.style.text_color = disabled ? color_lerp(theme.text_muted_color, theme.surface_color, 0.50) : theme.text_color

	if len(subtitle) > 0 {
		sub := ui_make_box_f(ctx, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##s", id)
		sub.text = ui_frame_string(ctx, subtitle)
		sub.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		sub.style.font = {size_dp = 10.0}
		sub.style.text_color = disabled ? color_lerp(theme.text_muted_color, theme.surface_color, 0.50) : theme.text_muted_color
	}
	ui_pop_parent(ctx) // col
	ui_pop_parent(ctx) // row
	return sig
}

// Animated Toggle Switch (`32x18dp`, `9dp` pill, `Ease_In_Out_Quad` knob slide).
ui_toggle_switch :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	checked: bool,
	aria_label: string = "",
	disabled: bool = false,
) -> UI_Signal {
	flags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background}
	if disabled do flags += {.Disabled}
	sw := ui_make_box_s(ctx, id, flags)
	sw.role = .Switch
	sw.aria.label = ui_frame_string(ctx, aria_label)
	sw.aria.checked = checked
	sw.aria.has_checked = true
	sw.aria.disabled = disabled
	sw.style.size = {ui_px(32.0, 1.0), ui_px(18.0, 1.0)}
	sw.style.border_radius = {9.0, 9.0, 9.0, 9.0}
	sw.style.cursor = disabled ? .Default : .Pointer

	sig := ui_signal_from_box(ctx, sw)

	// Animated knob slide + track crossfade through retained box state (`anim_t`):
	// resumable mid-flight, snaps exactly onto endpoints, idle GPU once settled.
	t := ui_anim_toward(ctx, sw, checked ? 1.0 : 0.0, 0.140)
	accent_track := theme.accent_color
	gray_track := color_with_alpha(theme.overlay_tint_color, 0.18)
	track_col := color_lerp(gray_track, accent_track, t)
	if disabled do track_col = color_with_alpha(track_col, track_col.a * 0.45)
	sw.style.background_color = track_col

	knob_x: f32 = 2.0 + (16.0 - 2.0) * t
	ui_push_parent(ctx, sw)
	knob := ui_make_box_f(ctx, {.Float_X, .Float_Y, .Draw_Background, .No_Touchy}, "%s##knob", id)
	knob.float_pos = {knob_x, 2.0}
	knob.style.size = {ui_px(14.0), ui_px(14.0)}
	knob.style.border_radius = {7.0, 7.0, 7.0, 7.0}
	knob.style.background_color = Color{1.0, 1.0, 1.0, disabled ? 0.65 : 1.0}
	ui_pop_parent(ctx)
	return sig
}

// Compact Dropdown trigger button with `120ms` rotating chevron (`docs/design-system.md` §6.1).
ui_dropdown_trigger :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	label: string,
	icon: Icon_Kind = .None,
	expanded: bool = false,
	bare: bool = false,
	disabled: bool = false,
	width_dp: f32 = 0.0,
) -> UI_Signal {
	h: f32 = bare ? 24.0 : 28.0
	rad: f32 = bare ? 4.0 : 6.0
	flags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background}
	if !bare do flags += {.Draw_Border}
	if disabled do flags += {.Disabled}
	box := ui_make_box_s(ctx, id, flags)
	box.role = .Button
	box.aria.label = ui_frame_string(ctx, label)
	box.aria.expanded = expanded && !disabled
	box.aria.disabled = disabled
	box.style.size = {width_dp > 0.0 ? ui_px(width_dp, 1.0) : ui_children_sum(1.0), ui_px(h, 1.0)}
	box.style.direction = .X
	box.style.align = {.Start, .Center}
	box.style.padding = {bare ? 6.0 : 10.0, 0, bare ? 6.0 : 8.0, 0}
	box.style.gap = 5.0
	box.style.border_radius = {rad, rad, rad, rad}
	box.style.cursor = disabled ? .Default : .Pointer

	sig := ui_signal_from_box(ctx, box)
	expanded_f: f32 = (expanded && !disabled) ? 1.0 : 0.0
	emphasis := disabled ? f32(0.0) : max(box.hot_t, expanded_f)
	a: f32 = bare ? 0.0 : (disabled ? 0.03 : 0.06)
	if !disabled {
		if bare {
			a = max(a, 0.10 * emphasis)
		} else {
			a += (0.12 - 0.06) * emphasis
		}
		a = max(a, 0.18 * box.active_t)
	}
	box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
	box.style.border_color = theme.hairline_color
	box.style.border_width = 1.0

	fg_t: f32 = (!bare || expanded) ? 1.0 : emphasis
	fg := disabled ? color_lerp(theme.text_muted_color, theme.surface_color, 0.50) : color_lerp(theme.text_muted_color, theme.text_color, fg_t)
	ui_push_parent(ctx, box)
	if icon != .None {
		ic := ui_make_box_f(ctx, {.No_Touchy}, "%s##ic", id)
		ic.icon = icon
		ic.icon_size = 13.0
		ic.icon_color = fg
		ic.style.size = {ui_px(14.0), ui_px(14.0)}
	}
	lbl_flags := width_dp > 0.0 ? UI_Box_Flags{.Draw_Text, .Text_Truncate, .No_Touchy} : UI_Box_Flags{.Draw_Text, .No_Touchy}
	lbl := ui_make_box_f(ctx, lbl_flags, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, label)
	lbl.style.size = {width_dp > 0.0 ? ui_grow(1.0, 0.0) : ui_text_sz(0, 1.0), ui_px(h, 1.0)}
	lbl.style.font = {size_dp = bare ? 10.5 : 11.0}
	lbl.style.text_color = fg
	lbl.style.text_align = .Center_Left

	// 120ms rotating chevron (`Ease_Out_Cubic` positional bias, resumable mid-flight)
	chev_t := ui_anim_toward(ctx, box, expanded_f, DROPDOWN_CHEVRON_DURATION_S)
	ch := ui_make_box_f(ctx, {.No_Touchy}, "%s##chev", id)
	ch.icon = .Chevron_Down
	ch.icon_size = 12.0
	ch.icon_color = theme.text_muted_color
	ch.icon_rotation = chev_t * f32(math.PI)
	ch.style.size = {ui_px(13.0), ui_px(13.0)}
	ui_pop_parent(ctx)
	return sig
}

// Circular colored avatar pill (`20dp` default, `32dp` large).
ui_avatar :: proc(ctx: ^UI_Context, id: string, initial: string, bg: Color, size_dp: f32 = 20.0) -> ^UI_Box {
	av := ui_make_box_s(ctx, id, {.Draw_Background, .Draw_Text, .No_Touchy})
	av.text = ui_frame_string(ctx, initial)
	r := size_dp * 0.5
	av.style.size = {ui_px(size_dp, 1.0), ui_px(size_dp, 1.0)}
	av.style.border_radius = {r, r, r, r}
	av.style.background_color = bg
	av.style.font = {size_dp = max(9.5, size_dp * 0.48), weight = 600}
	av.style.text_color = Color{0.03, 0.06, 0.10, 1.0}
	av.style.text_align = .Center
	return av
}

// Analytical GPU circular progress ring (`ui_uber.wgsl` `tex_mode = 2.0`) used for Composer Context Meter & Undo Toast.
Ring_Draw_Data :: struct {
	fraction:  f32,
	track_col: Color,
	arc_col:   Color,
	thickness: f32,
}

ui_ring_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Ring_Draw_Data)(box.custom_user)
	if d == nil do return
	r := box.draw_rect
	center := Vec2{(r.x0 + r.x1) * 0.5, (r.y0 + r.y1) * 0.5}
	rad := max(min(rect_w(r), rect_h(r)) * 0.5 - d.thickness * 0.5 - 0.5, 2.0)
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	dl_push_circle_stroke(dl, center, rad, d.thickness, color_with_alpha(d.track_col, d.track_col.a * box.draw_opacity), clip)
	sweep := clamp(d.fraction, 0.0, 1.0) * f32(2.0 * math.PI)
	if sweep > 0.02 {
		dl_push_arc_ring(dl, center, rad, d.thickness, 0.0, sweep, color_with_alpha(d.arc_col, d.arc_col.a * box.draw_opacity), clip)
	}
}

ui_pill_badge :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string, tone: Pill_Tone = .Neutral) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Background, .Draw_Text, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	box.style.padding = {8.0, 0, 8.0, 0}
	box.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	box.style.font = {size_dp = 9.5, weight = 600}
	box.style.text_align = .Center

	switch tone {
	case .Neutral:
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.07)
		box.style.text_color = theme.text_muted_color
	case .Accent:
		box.style.background_color = color_with_alpha(theme.accent_color, 0.18)
		box.style.text_color = theme.accent_color
	case .Green:
		box.style.background_color = color_with_alpha(theme.status_green, 0.18)
		box.style.text_color = theme.status_green
	case .Yellow:
		box.style.background_color = color_with_alpha(theme.status_yellow, 0.20)
		box.style.text_color = theme.status_yellow
	case .Red:
		box.style.background_color = color_with_alpha(theme.status_red, 0.18)
		box.style.text_color = theme.status_red
	}
	return box
}

@(private)
kbd_chip_depth_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	// Subtle 1px bottom tactile shadow edge inside keycap matching prototype `.kbd`
	bar := Rect{r.x0 + 2.0, r.y1 - 1.5, r.x1 - 2.0, r.y1 - 0.5}
	if rect_w(bar) > 2.0 {
		dl_push_rect(dl, bar, color_with_alpha(box.style.border_color, box.style.border_color.a * 0.75 * box.draw_opacity), 0.5, clip)
	}
}

ui_kbd_chip :: proc(ctx: ^UI_Context, theme: ^Theme, id, keys: string) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Background, .Draw_Border, .Draw_Text, .No_Touchy})
	box.text = ui_frame_string(ctx, keys)
	box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	box.style.min_size = {20.0, 20.0}
	box.style.padding = {5.0, 0, 5.0, 0}
	box.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	box.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.06)
	box.style.border_color = color_with_alpha(theme.divider_color, theme.divider_color.a * 0.9)
	box.style.border_width = 1.0
	box.style.font = {size_dp = 10.0}
	box.style.text_color = theme.text_muted_color
	box.style.text_align = .Center
	box.custom_draw = kbd_chip_depth_draw
	return box
}

ui_divider :: proc(ctx: ^UI_Context, theme: ^Theme, id: string, horizontal: bool = true, use_hairline: bool = true) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Background, .No_Touchy})
	if horizontal {
		box.style.size = {ui_pct(1.0, 0.0), ui_px(1.0, 1.0)}
	} else {
		box.style.size = {ui_px(1.0, 1.0), ui_pct(1.0, 0.0)}
	}
	box.style.background_color = use_hairline ? theme.hairline_color : theme.divider_color
	return box
}

ui_section_heading :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string, left_pad: f32 = 0.0) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Text, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
	box.style.padding = {left_pad, 6.0, 8.0, 2.0}
	box.style.font = {size_dp = 9.5, weight = 600}
	box.style.text_color = theme.text_muted_color
	box.style.text_align = .Center_Left
	return box
}

ui_vspacer :: proc(ctx: ^UI_Context, id: string, h_dp: f32) -> ^UI_Box {
	sp := ui_make_box_s(ctx, id, {.No_Touchy})
	sp.style.size = {ui_px(1.0), ui_px(h_dp, 1.0)}
	return sp
}

// Shared Settings / Account modal navigation group heading (`32dp`, padding `8 12 8 4`, weight 400).
ui_nav_group_heading :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Text, .Text_Truncate, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	box.style.padding = {8.0, 12.0, 8.0, 4.0}
	box.style.font = {size_dp = 10.5, weight = 400}
	box.style.text_color = theme.text_muted_color
	box.style.text_align = .Bottom_Left
	return box
}

// Shared Settings / Account modal navigation row (`28dp` tall, `15dp` icon at x+8, `8dp` gap -> text at nav+39).
ui_nav_row :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	icon: Icon_Kind,
	label: string,
	selected: bool,
	compact: bool,
	role: UI_Role = .Option,
) -> UI_Signal {
	row := ui_make_box_s(ctx, id, {.Clickable, .Hoverable, .Draw_Background})
	row.role = role
	row.aria.label = ui_frame_string(ctx, label)
	if role == .Option {
		row.aria.selected = selected
	}
	row.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	row.style.cursor = .Pointer

	if compact {
		row.icon = icon
		row.icon_size = 14.0
		row.style.size = {ui_px(36.0, 1.0), ui_px(26.0, 1.0)}
		row.style.align = {.Center, .Center}
		sig := ui_signal_from_box(ctx, row)
		fg := (selected || sig.hovered) ? theme.text_color : theme.text_muted_color
		row.icon_color = fg
		row.style.background_color = selected ? color_with_alpha(theme.overlay_tint_color, 0.12) : (sig.hovered ? color_with_alpha(theme.overlay_tint_color, 0.06) : Color{})
		return sig
	}

	row.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.padding = {8.0, 0.0, 8.0, 0.0}
	row.style.gap = 8.0
	sig := ui_signal_from_box(ctx, row)
	fg := (selected || sig.hovered) ? theme.text_color : theme.text_muted_color
	row.style.background_color = selected ? color_with_alpha(theme.overlay_tint_color, 0.12) : (sig.hovered ? color_with_alpha(theme.overlay_tint_color, 0.06) : Color{})

	ui_push_parent(ctx, row)
	ic := ui_make_box_f(ctx, {.No_Touchy}, "%s##ic", id)
	ic.icon = icon
	ic.icon_size = 15.0
	ic.icon_color = fg
	ic.style.size = {ui_px(15.0, 1.0), ui_px(15.0, 1.0)}

	lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, label)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0, 1.0)}
	lbl.style.font = {size_dp = 11.0, weight = selected ? 600 : 400}
	lbl.style.text_color = fg
	lbl.style.text_align = .Center_Left
	ui_pop_parent(ctx)
	return sig
}

// Shared body group heading for Settings/Account modals and Plugins (`32dp`, bottom-aligned, `6dp` gap to card).
ui_group_heading :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Text, .Text_Truncate, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	box.style.padding = {0.0, 16.0, 0.0, 2.0}
	box.style.font = {size_dp = 10.5, weight = 400}
	box.style.text_color = theme.text_muted_color
	box.style.text_align = .Bottom_Left
	_ = ui_vspacer(ctx, fmt.tprintf("%s##gap", id), 6.0)
	return box
}

// Draws an edge-to-edge 1dp bottom hairline inside a card row using `box.style.border_color`.
ui_card_row_bottom_divider_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	r := box.draw_rect
	if rect_w(r) <= 0.0 || rect_h(r) <= 1.0 do return
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	c := color_with_alpha(box.style.border_color, box.style.border_color.a * box.draw_opacity)
	dl_push_rect(dl, Rect{r.x0, r.y1 - 1.0, r.x1, r.y1}, c, 0.0, clip)
}

// Shared bordered card container (`radius = 8` default, `6` on Home, 1px hairline border, zero padding).
ui_card_begin :: proc(ctx: ^UI_Context, theme: ^Theme, id: string, radius: f32 = 8.0, bg: Color = {}) -> ^UI_Box {
	flags := UI_Box_Flags{.Clip, .Draw_Border}
	if bg.a > 0.001 do flags += {.Draw_Background}
	card := ui_make_box_s(ctx, id, flags)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.border_radius = {radius, radius, radius, radius}
	card.style.background_color = bg
	card.style.border_color = theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(ctx, card)
	return card
}

ui_card_end :: proc(ctx: ^UI_Context) {
	ui_pop_parent(ctx)
}

// Shared card row with optional 1dp bottom hairline included in row height (`40` / `44` / `48+1=49` dp).
ui_card_row_begin :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	row_h: f32,
	show_bottom_divider: bool,
	fixed_height: bool = false,
	direction: UI_Axis = .X,
	pad_y: f32 = 7.0,
	gap: f32 = 12.0,
) -> ^UI_Box {
	row := ui_make_box_s(ctx, id, {})
	if fixed_height {
		row.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
	} else {
		row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		row.style.min_size = {0.0, row_h}
	}
	row.style.direction = direction
	row.style.align = direction == .X ? UI_Align2{.Start, .Center} : UI_Align2{.Start, .Start}
	pad_b := show_bottom_divider ? pad_y + 1.0 : pad_y
	row.style.padding = {12.0, pad_y, 12.0, pad_b}
	row.style.gap = gap
	if show_bottom_divider {
		row.style.border_color = theme.hairline_color
		row.custom_draw = ui_card_row_bottom_divider_draw
	}
	ui_push_parent(ctx, row)
	return row
}

ui_card_row_end :: proc(ctx: ^UI_Context) {
	ui_pop_parent(ctx)
}

// Shared 36dp underline tab used by Inbox (`Waiting`/`History`) and Session Info tabs.
ui_underline_tab :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	id: string,
	label: string,
	active: bool,
	badge_count: int = 0,
) -> UI_Signal {
	b := ui_make_box_s(ctx, id, {.Clickable, .Hoverable})
	b.role = .Button
	b.aria.label = ui_frame_string(ctx, label)
	b.aria.selected = active
	b.style.size = {ui_children_sum(1.0), ui_px(36.0, 1.0)}
	b.style.direction = .Y
	b.style.align = {.Center, .End}
	b.style.cursor = .Pointer
	sig := ui_signal_from_box(ctx, b)
	ui_push_parent(ctx, b)

	row := ui_make_box_f(ctx, {.No_Touchy}, "%s##r", id)
	row.style.size = {ui_children_sum(1.0), ui_px(32.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.gap = 6.0
	ui_push_parent(ctx, row)

	tl := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "%s##l", id)
	tl.text = ui_frame_string(ctx, label)
	tl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	tl.style.font = {size_dp = 11.5, weight = active ? 600 : 400}
	tl.style.text_color = (active || sig.hovered) ? theme.text_color : theme.text_muted_color

	if badge_count > 0 {
		cnt := ui_make_box_f(ctx, {.Draw_Background, .Draw_Text, .No_Touchy}, "%s##c", id)
		cnt.text = ui_frame_string(ctx, fmt.tprintf("%d", badge_count))
		cnt.style.size = {ui_text_sz(0, 1.0), ui_px(17.0)}
		cnt.style.min_size = {18.0, 17.0}
		cnt.style.padding = {5.0, 0, 5.0, 0}
		cnt.style.border_radius = {8.5, 8.5, 8.5, 8.5}
		cnt.style.background_color = theme.accent_color
		cnt.style.font = {size_dp = 9.5, weight = 600}
		cnt.style.text_color = theme.on_accent_color
		cnt.style.text_align = .Center
	}
	ui_pop_parent(ctx)

	// Active bottom accent bar (`2dp`)
	bar := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "%s##bar", id)
	bar.style.size = {ui_pct(1.0, 0.0), ui_px(2.0)}
	bar.style.background_color = active ? theme.accent_color : Color{}
	ui_pop_parent(ctx)
	return sig
}

ui_scroll_begin :: proc(ctx: ^UI_Context, id: string, pad: [4]f32 = {0, 0, 0, 0}, gap: f32 = 0) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Clip, .Scroll_Y})
	box.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	box.style.direction = .Y
	box.style.padding = pad
	box.style.gap = gap
	// Craft optical hygiene: soft gradient fades on vertical scroll edges whenever
	// content is actually hidden — replacing hard scissor cliffs everywhere this helper is used.
	box.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(ctx, box)
	ui_push_parent(ctx, box)
	return box
}

ui_scroll_end :: proc(ctx: ^UI_Context) {
	ui_pop_parent(ctx)
}

session_display_title :: proc(row: proto.Session_Row, i18n: ^I18n_State) -> string {
	if len(strings.trim_space(row.title)) > 0 {
		return row.title
	}
	return i18n_tr(i18n, .Common_Session)
}

ui_session_row :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	i18n: ^I18n_State,
	row: proto.Session_Row,
	idx: int,
	is_active: bool,
	a11y_id: u64,
	indented: bool = false,
	updated_label: string = "",
) -> UI_Signal {
	id := fmt.tprintf("##sess_row_%s_%d", row.id, idx)
	box := ui_make_box_s(ctx, id, {.Clickable, .Hoverable, .Draw_Background})
	box.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	box.style.direction = .X
	box.style.align = {.Start, .Center}
	box.style.padding = {indented ? 32.0 : 8.0, 0, 8.0, 0}
	box.style.gap = 8.0
	box.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	box.style.cursor = .Pointer
	box.role = .Option
	title := session_display_title(row, i18n)
	box.aria.label = ui_frame_string(ctx, title)
	box.aria.value_text = ui_frame_string(ctx, proto.run_state_to_string(row.run))
	box.aria.selected = is_active
	box.a11y_id = a11y_id

	sig := ui_signal_from_box(ctx, box)
	bg_a: f32 = is_active ? 0.12 : 0.0
	if !is_active do bg_a = max(bg_a, 0.06 * box.hot_t)
	bg_a = max(bg_a, 0.16 * box.active_t)
	box.style.background_color = color_with_alpha(theme.overlay_tint_color, bg_a)

	ui_push_parent(ctx, box)

	lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, title)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
	lbl.style.font = {size_dp = 11.5, weight = is_active ? 600 : 400}
	active_f: f32 = is_active ? 1.0 : 0.0
	lbl.style.text_color = color_lerp(theme.l1_muted_color, theme.text_color, max(box.hot_t, active_f))
	lbl.style.text_align = .Center_Left

	if sig.hovered {
		more := ui_make_box_f(ctx, {.No_Touchy}, "%s##more", id)
		more.icon = .Ellipsis
		more.icon_size = 14.0
		more.icon_color = theme.l1_muted_color
		more.style.size = {ui_px(18.0), ui_px(18.0)}
	} else {
		has_dot := false
		dot_color: Color
		switch row.run {
		case .Busy:
			has_dot = true
			dot_color = theme.accent_color
		case .Failed:
			has_dot = true
			dot_color = theme.status_red
		case .Stopped:
			has_dot = true
			dot_color = theme.status_yellow
		case .Idle:
			if row.unread {
				has_dot = true
				dot_color = theme.accent_color
			}
		}

		if has_dot {
			// Static 7dp status dot with 3dp horizontal margin on each side (`Rail.dc.html`).
			dot_wrap := ui_make_box_f(ctx, {.No_Touchy}, "%s##dotw", id)
			dot_wrap.style.size = {ui_px(13.0, 1.0), ui_px(13.0, 1.0)}
			dot_wrap.style.align = {.Center, .Center}
			ui_push_parent(ctx, dot_wrap)
			dot := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "%s##dot", id)
			dot.style.size = {ui_px(7.0, 1.0), ui_px(7.0, 1.0)}
			dot.style.border_radius = {3.5, 3.5, 3.5, 3.5}
			dot.style.background_color = dot_color
			ui_pop_parent(ctx)
		} else if len(updated_label) > 0 {
			ts := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "%s##ts", id)
			ts.text = ui_frame_string(ctx, updated_label)
			ts.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
			ts.style.font = {size_dp = 9.5}
			ts.style.text_color = theme.l1_dim_color
			ts.style.text_align = .Center_Right
		}
	}

	ui_pop_parent(ctx)
	return sig
}

// Custom draw payload for editable text inputs (Composer, Command Palette & Menu Search).
Text_Input_Draw_Data :: struct {
	buf:         ^ime.Text_Buffer,
	comp:        ^ime.Composition,
	theme:       ^Theme,
	placeholder: string,
	font_size:   f32,
	focused:     bool,
	caret_out:   ^ime.Caret_Rect,
	scroll_x:    ^f32,
}

// Maps an x-coordinate relative to text origin (already adjusted by `scroll_x`) to the nearest UTF-8 rune boundary.
ui_text_input_hit_byte_offset :: proc(ctx: ^UI_Context, text: string, font: UI_Font_Spec, local_x: f32) -> int {
	if len(text) == 0 || local_x <= 0 do return 0
	prev_x: f32 = 0
	prev_bi := 0
	for _, bi in text {
		if bi == 0 do continue
		x := ui_measure_text(ctx, text[:bi], font)
		if local_x < (prev_x + x) * 0.5 {
			return prev_bi
		}
		prev_x = x
		prev_bi = bi
	}
	end_x := ui_measure_text(ctx, text, font)
	if local_x < (prev_x + end_x) * 0.5 {
		return prev_bi
	}
	return len(text)
}

ui_text_input_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Text_Input_Draw_Data)(box.custom_user)
	if d == nil || d.buf == nil || d.theme == nil do return

	r := box.draw_rect
	pad_l := box.style.padding[0]
	pad_t := box.style.padding[1]
	pad_r := box.style.padding[2]
	pad_b := box.style.padding[3]
	content_x0 := r.x0 + pad_l
	content_x1 := max(content_x0 + 1.0, r.x1 - pad_r)
	avail_w := content_x1 - content_x0
	content_h := max(d.font_size, rect_h(r) - pad_t - pad_b)
	ty := r.y0 + pad_t + (content_h - d.font_size) * 0.5 - 0.25
	clip := rect_intersect(box.scissor_rect, Rect{content_x0, r.y0, content_x1, r.y1})
	if rect_is_empty(clip) do return

	empty_comp: ime.Composition
	comp_ptr := d.comp != nil ? d.comp : &empty_comp
	disp := ime.build_display_text(d.buf, comp_ptr, context.temp_allocator)
	font := UI_Font_Spec{size_dp = d.font_size}

	caret_byte := clamp(disp.caret_byte, 0, len(disp.full_text))
	caret_rel_x := len(disp.full_text) > 0 ? ui_measure_text(ctx, disp.full_text[:caret_byte], font) : f32(0.0)
	total_w := len(disp.full_text) > 0 ? ui_measure_text(ctx, disp.full_text, font) : f32(0.0)

	sx: f32 = 0.0
	if d.scroll_x != nil {
		caret_pad: f32 = 4.0
		if total_w <= avail_w - caret_pad {
			sx = 0.0
		} else {
			max_sx := max(0.0, total_w - avail_w + caret_pad + 2.0)
			sx = clamp(d.scroll_x^, 0.0, max_sx)
			if d.focused || comp_ptr.active {
				visible_right := max(2.0, avail_w - caret_pad - 2.0)
				if caret_rel_x - sx > visible_right {
					sx = caret_rel_x - visible_right
				} else if caret_rel_x - sx < 0.0 {
					sx = max(0.0, caret_rel_x - caret_pad)
				}
			}
			sx = clamp(sx, 0.0, max_sx)
		}
		d.scroll_x^ = sx
	}

	tx := content_x0 - sx
	preedit_x0 := tx
	preedit_w: f32 = 2.0

	if len(disp.full_text) == 0 {
		if len(d.placeholder) > 0 {
			// Offset placeholder cleanly right of focused caret so the cursor never crowds the first letter!
			ph_x := d.focused ? (content_x0 + 5.5) : content_x0
			dl_push_text(dl, ph_x, ty, d.placeholder, d.font_size, color_with_alpha(d.theme.text_muted_color, box.draw_opacity), false, clip)
		}
	} else {
		if ime.text_buffer_has_selection(d.buf) && !comp_ptr.active {
			lo, hi := ime.text_buffer_selection_range(d.buf)
			src := ime.text_buffer_string(d.buf)
			sx0 := tx + ui_measure_text(ctx, src[:lo], font)
			sx1 := tx + ui_measure_text(ctx, src[:hi], font)
			dl_push_rect(dl, Rect{sx0, ty - 1.0, max(sx0 + 2.0, sx1), ty + d.font_size + 4.0}, color_with_alpha(d.theme.selection_background, box.draw_opacity), 3.0, clip)
		}

		dl_push_text(dl, tx, ty, disp.full_text, d.font_size, color_with_alpha(d.theme.text_color, box.draw_opacity), false, clip)

		if disp.preedit_end > disp.preedit_start {
			px0 := tx + ui_measure_text(ctx, disp.full_text[:disp.preedit_start], font)
			px1 := tx + ui_measure_text(ctx, disp.full_text[:disp.preedit_end], font)
			preedit_x0 = px0
			preedit_w = max(4.0, px1 - px0)
			dl_push_rect(dl, Rect{px0, ty + d.font_size + 3.0, max(px0 + 4.0, px1), ty + d.font_size + 5.0}, d.theme.accent_color, 1.0, clip)
		}
	}

	if d.focused {
		cx := clamp(tx + caret_rel_x, content_x0, max(content_x0, content_x1 - 1.8))
		dl_push_rect(dl, Rect{cx, ty - 0.5, cx + 1.8, ty + d.font_size + 2.5}, color_with_alpha(d.theme.accent_color, box.draw_opacity), 1.0, clip)
		if d.caret_out != nil {
			// Anchor IME candidate popup at the START of active preedit span (clamped to visible input box).
			ime_x := cx
			ime_w: f32 = 2.0
			if comp_ptr.active && disp.preedit_end > disp.preedit_start {
				ime_x = clamp(preedit_x0, content_x0, max(content_x0, content_x1 - 2.0))
				ime_w = min(preedit_w, max(2.0, content_x1 - ime_x))
			}
			d.caret_out^ = ime.Caret_Rect{
				x = ime_x,
				y = ty - 0.5,
				w = ime_w,
				h = d.font_size + 4.0,
			}
		}
	}
}

// Draws text with `highlight_color` (`rgba(255, 214, 10, 0.45)`) behind ALL case-insensitive matches of `query`.
dl_push_highlighted_text :: proc(
	ctx: ^UI_Context,
	dl: ^Draw_List,
	x, y: f32,
	text, query: string,
	font_size_dp: f32,
	text_color, highlight_color: Color,
	clip: Rect,
	is_bold: bool = false,
) {
	if len(text) == 0 do return
	if len(query) > 0 {
		lt := strings.to_lower(text, context.temp_allocator)
		lq := strings.to_lower(query, context.temp_allocator)
		font := UI_Font_Spec{size_dp = font_size_dp, weight = is_bold ? 600 : 400}
		if len(lq) > 0 && len(lt) == len(text) {
			pos := 0
			for pos <= len(lt) - len(lq) {
				rel := strings.index(lt[pos:], lq)
				if rel < 0 do break
				idx := pos + rel
				hx0 := x + ui_measure_text(ctx, text[:idx], font)
				hx1 := hx0 + ui_measure_text(ctx, text[idx : idx + len(lq)], font)
				dl_push_rect(dl, Rect{hx0 - 1.5, y + 0.5, hx1 + 1.5, y + font_size_dp + 1.5}, highlight_color, 2.5, clip)
				pos = idx + len(lq)
			}
		}
	}
	dl_push_text(dl, x, y, text, font_size_dp, text_color, false, clip, is_bold)
}

// ============================================================================
// Unified Multi-Line Text Editor Engine (S6-A: A2, A3, A5, A7)
// Single wrap cache shared across measure_height, drawing, click/drag hit-testing,
// vertical/line keyboard navigation, and IME candidate caret placement.
// ============================================================================

EDITOR_FONT_SIZE_DP          :: f32(12.0)
EDITOR_LINE_H_DP             :: f32(20.0)
EDITOR_MAX_H_DP              :: f32(180.0)
EDITOR_SHORT_PANE_MIN_MAX_H  :: f32(64.0)
COMPOSER_MIN_H_DP            :: f32(24.0) // 1 line (20dp) + top 2dp + bottom 2dp
ANSWER_MIN_H_DP              :: f32(56.0) // 2 lines (40dp) + top 8dp + bottom 8dp
EDITOR_HARD_NL_SEL_W_DP      :: f32(6.0)

Editor_Caret_Affinity :: enum u8 {
	Downstream = 0, // at soft-wrap boundary: start of next visual line
	Upstream,       // at soft-wrap boundary: end of previous visual line
}

Editor_Drag_Granularity :: enum u8 {
	Char = 0,
	Word,
	Paragraph,
}

Editor_Visual_Line :: struct {
	start:      u32,  // byte offset in `display_text`
	end:        u32,  // byte offset in `display_text` (includes trailing spaces/tabs before soft wrap)
	hard_break: bool, // true when followed by '\n' in `display_text`
	width_dp:   f32,  // measured visual width of `display_text[start:end]` (tabs = 4 spaces)
}

Editor_Wrap_Cache :: struct {
	valid:            bool,
	buf_version:      u64,
	comp_active:      bool,
	comp_cursor_byte: int,
	comp_anchor_byte: int,
	comp_marked:      string, // owned
	comp_sel_start:   i32,
	comp_sel_len:     i32,
	avail_w:          f32,
	font_size:        f32,
	dpi_scale:        f32,

	display_text:     string, // owned
	preedit_start:    int,
	preedit_end:      int,
	caret_byte:       int,

	lines:            [dynamic]Editor_Visual_Line,
	tab_w:            f32,

	// Incremented ONLY when wrapping actually recomputes (0 on idle frames).
	wrap_count:       u64,
}

Multiline_Editor_Draw_Data :: struct {
	state:         ^Multiline_Editor_State,
	buf:           ^ime.Text_Buffer,
	comp:          ^ime.Composition,
	theme:         ^Theme,
	placeholder:   string,
	font_size:     f32,
	focused:       bool,
	caret_out:     ^ime.Caret_Rect,
	mention_spans: []Mention_Span, // non-owning slice in raw `buf` byte coordinates (S6-C C5)
}

Multiline_Editor_State :: struct {
	wrap:                    Editor_Wrap_Cache,
	affinity:                Editor_Caret_Affinity,
	has_goal_x:              bool,
	goal_x:                  f32,

	scroll_y:                f32,
	scroll_sync_valid:       bool,
	scroll_sync_version:     u64,
	scroll_sync_cursor:      int,
	scroll_sync_affinity:    Editor_Caret_Affinity,
	scroll_sync_comp_active: bool,
	scroll_sync_comp_caret:  int,
	reveal_caret_pending:    bool,
	restore_scroll_y:        bool,

	dragging:                bool,
	drag_granularity:        Editor_Drag_Granularity,
	drag_anchor_lo:          int,
	drag_anchor_hi:          int,
	autoscroll_active:       bool,
	autoscroll_last_s:       f64,

	last_box:                ^UI_Box,
	draw_data:               Multiline_Editor_Draw_Data,
}

editor_wrap_cache_destroy :: proc(c: ^Editor_Wrap_Cache) {
	if len(c.comp_marked) > 0 {
		delete(c.comp_marked)
		c.comp_marked = ""
	}
	if len(c.display_text) > 0 {
		delete(c.display_text)
		c.display_text = ""
	}
	delete(c.lines)
	c^ = {}
}

multiline_editor_destroy :: proc(ed: ^Multiline_Editor_State) {
	editor_wrap_cache_destroy(&ed.wrap)
	ed^ = {}
}

editor_max_height_for_pane :: proc(pane_h: f32) -> f32 {
	if pane_h <= 0 do return EDITOR_MAX_H_DP
	return clamp(math.floor(pane_h * 0.40), EDITOR_SHORT_PANE_MIN_MAX_H, EDITOR_MAX_H_DP)
}

editor_measure_prefix :: proc(ctx: ^UI_Context, line_str: string, rel_byte: int, font: UI_Font_Spec, tab_w: f32) -> f32 {
	if len(line_str) == 0 || rel_byte <= 0 do return 0
	clamped := ime.snap_rune_boundary(line_str, rel_byte)
	sub := line_str[:clamped]
	if strings.index_byte(sub, '\t') < 0 {
		return ui_measure_text(ctx, sub, font)
	}
	total: f32 = 0
	p := 0
	for p < len(sub) {
		rel := strings.index_byte(sub[p:], '\t')
		if rel < 0 {
			total += ui_measure_text(ctx, sub[p:], font)
			break
		}
		if rel > 0 {
			total += ui_measure_text(ctx, sub[p : p + rel], font)
		}
		total += tab_w
		p += rel + 1
	}
	return total
}

@(private)
editor_draw_line_text :: proc(
	ctx: ^UI_Context,
	dl: ^Draw_List,
	x0, y: f32,
	line_str: string,
	font: UI_Font_Spec,
	col: Color,
	clip: Rect,
	tab_w: f32,
) {
	if len(line_str) == 0 do return
	if strings.index_byte(line_str, '\t') < 0 {
		dl_push_text(dl, x0, y, line_str, font.size_dp, col, font.is_mono, clip)
		return
	}
	x := x0
	p := 0
	for p < len(line_str) {
		rel := strings.index_byte(line_str[p:], '\t')
		if rel < 0 {
			dl_push_text(dl, x, y, line_str[p:], font.size_dp, col, font.is_mono, clip)
			break
		}
		if rel > 0 {
			seg := line_str[p : p + rel]
			dl_push_text(dl, x, y, seg, font.size_dp, col, font.is_mono, clip)
			x += ui_measure_text(ctx, seg, font)
		}
		x += tab_w
		p += rel + 1
	}
}

editor_hit_byte_in_line :: proc(ctx: ^UI_Context, line_str: string, local_x: f32, font: UI_Font_Spec, tab_w: f32, for_word: bool = false) -> int {
	if len(line_str) == 0 || local_x <= 0 do return 0
	prev_x: f32 = 0
	prev_bi := 0
	last_rune_start := 0
	seg_start := 0
	seg_base_x: f32 = 0
	i := 0
	for i < len(line_str) {
		last_rune_start = i
		r, rlen := utf8.decode_rune_in_string(line_str[i:])
		if rlen <= 0 do rlen = 1
		next_i := min(len(line_str), i + rlen)
		next_x: f32
		if r == '\t' {
			if i > seg_start {
				seg_base_x += ui_measure_text(ctx, line_str[seg_start:i], font)
			}
			seg_base_x += tab_w
			seg_start = next_i
			next_x = seg_base_x
		} else {
			next_x = seg_base_x + ui_measure_text(ctx, line_str[seg_start:next_i], font)
		}
		if for_word {
			if local_x < next_x {
				return i
			}
		} else {
			if local_x < (prev_x + next_x) * 0.5 {
				return prev_bi
			}
		}
		prev_x = next_x
		prev_bi = next_i
		i = next_i
	}
	return for_word ? last_rune_start : len(line_str)
}

// Recomputes wrapped visual lines ONLY when buffer version, active preedit, width, font size, or DPI changed.
editor_sync_wrap_cache :: proc(
	ctx: ^UI_Context,
	cache: ^Editor_Wrap_Cache,
	buf: ^ime.Text_Buffer,
	comp: ^ime.Composition,
	avail_w_in: f32,
	font_size: f32,
) {
	if cache == nil || buf == nil do return
	avail_w := max(avail_w_in, 48.0)
	comp_active := comp != nil && comp.active && len(comp.marked) > 0
	dpi := ctx != nil && ctx.dpi_scale > 0 ? ctx.dpi_scale : f32(1.0)

	if cache.valid &&
	   cache.buf_version == buf.version &&
	   cache.comp_active == comp_active &&
	   abs(cache.avail_w - avail_w) < 0.25 &&
	   abs(cache.font_size - font_size) < 0.01 &&
	   abs(cache.dpi_scale - dpi) < 0.01 {
		if !comp_active {
			cache.caret_byte = clamp(buf.cursor, 0, len(cache.display_text))
			cache.preedit_start = cache.caret_byte
			cache.preedit_end = cache.caret_byte
			return
		}
		if cache.comp_cursor_byte == buf.cursor &&
		   cache.comp_anchor_byte == buf.anchor &&
		   cache.comp_marked == comp.marked &&
		   cache.comp_sel_start == comp.sel_start &&
		   cache.comp_sel_len == comp.sel_len {
			return
		}
	}

	cache.wrap_count += 1

	empty_comp: ime.Composition
	comp_ptr := comp_active ? comp : &empty_comp
	disp := ime.build_display_text(buf, comp_ptr, context.temp_allocator)

	if len(cache.comp_marked) > 0 {
		delete(cache.comp_marked)
		cache.comp_marked = ""
	}
	if comp_active {
		cache.comp_marked = strings.clone(comp.marked)
	}
	if len(cache.display_text) > 0 {
		delete(cache.display_text)
		cache.display_text = ""
	}
	if len(disp.full_text) > 0 {
		cache.display_text = strings.clone(disp.full_text)
	}

	cache.valid = true
	cache.buf_version = buf.version
	cache.comp_active = comp_active
	cache.comp_cursor_byte = buf.cursor
	cache.comp_anchor_byte = buf.anchor
	cache.comp_sel_start = comp_active ? comp.sel_start : 0
	cache.comp_sel_len = comp_active ? comp.sel_len : 0
	cache.avail_w = avail_w
	cache.font_size = font_size
	cache.dpi_scale = dpi
	cache.preedit_start = disp.preedit_start
	cache.preedit_end = disp.preedit_end
	cache.caret_byte = disp.caret_byte

	font := UI_Font_Spec{size_dp = font_size}
	tab_w := ui_measure_text(ctx, "    ", font)
	if tab_w <= 0 do tab_w = font_size * 2.0
	cache.tab_w = tab_w

	clear(&cache.lines)
	text := cache.display_text
	if len(text) == 0 {
		append(&cache.lines, Editor_Visual_Line{start = 0, end = 0, hard_break = false, width_dp = 0})
		return
	}

	rune_cache: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&rune_cache, font, context.temp_allocator)
	// Ensure tabs wrap at 4-space width inside `ui_wrap_para_spans`.
	rune_cache.ascii_has['\t'] = true
	rune_cache.ascii_w['\t'] = tab_w

	spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)
	p := 0
	for {
		nl_rel := strings.index_byte(text[p:], '\n')
		para_end := nl_rel >= 0 ? (p + nl_rel) : len(text)
		has_nl := nl_rel >= 0
		para := text[p:para_end]
		if len(para) == 0 {
			append(&cache.lines, Editor_Visual_Line{
				start      = u32(p),
				end        = u32(p),
				hard_break = has_nl,
				width_dp   = 0,
			})
		} else {
			clear(&spans)
			ui_wrap_para_spans(ctx, para, avail_w, font, &rune_cache, &spans)
			if len(spans) == 0 {
				append(&spans, UI_Wrap_Span{0, u32(len(para))})
			}
			for sp, si in spans {
				// Re-attach trailing spaces/tabs trimmed by `ui_wrap_para_spans` to the end of this visual line
				// so every byte is addressable and the caret can sit inside trailing whitespace.
				ls := p + int(sp.start)
				le := (si + 1 < len(spans)) ? (p + int(spans[si + 1].start)) : para_end
				append(&cache.lines, Editor_Visual_Line{
					start      = u32(ls),
					end        = u32(le),
					hard_break = has_nl && (si == len(spans) - 1),
					width_dp   = editor_measure_prefix(ctx, text[ls:le], le - ls, font, tab_w),
				})
			}
		}
		if !has_nl do break
		p = para_end + 1
	}
	if len(cache.lines) == 0 {
		append(&cache.lines, Editor_Visual_Line{start = 0, end = 0, hard_break = false, width_dp = 0})
	}
}

// Maps `(byte_off, affinity)` in `cache.display_text` to `(line_idx, rel_x)` (clamped within visible width).
editor_caret_line_and_x :: proc(
	ctx: ^UI_Context,
	cache: ^Editor_Wrap_Cache,
	byte_off_in: int,
	affinity: Editor_Caret_Affinity,
) -> (line_idx: int, rel_x: f32) {
	if cache == nil || len(cache.lines) == 0 do return 0, 0
	text := cache.display_text
	byte_off := clamp(byte_off_in, 0, len(text))
	font := UI_Font_Spec{size_dp = cache.font_size > 0 ? cache.font_size : EDITOR_FONT_SIZE_DP}
	max_vis_x := max(0.0, cache.avail_w - 2.0)

	for ln, i in cache.lines {
		s := int(ln.start)
		e := int(ln.end)
		if byte_off >= s && byte_off <= e {
			if byte_off == e && !ln.hard_break && i + 1 < len(cache.lines) && int(cache.lines[i + 1].start) == byte_off {
				if affinity == .Upstream {
					rx := editor_measure_prefix(ctx, text[s:e], byte_off - s, font, cache.tab_w)
					return i, min(rx, max_vis_x)
				}
				continue
			}
			rx := editor_measure_prefix(ctx, text[s:e], byte_off - s, font, cache.tab_w)
			return i, min(rx, max_vis_x)
		}
	}
	last := len(cache.lines) - 1
	ln := cache.lines[last]
	return last, min(ln.width_dp, max_vis_x)
}

// Maps local `(x, y)` (relative to content top-left, already accounting for `scroll.y`) to `(byte_off, affinity, line_idx)`.
editor_hit_test_local :: proc(
	ctx: ^UI_Context,
	cache: ^Editor_Wrap_Cache,
	local_x, local_y: f32,
	for_word: bool = false,
) -> (byte_off: int, affinity: Editor_Caret_Affinity, line_idx: int) {
	if cache == nil || len(cache.lines) == 0 do return 0, .Downstream, 0
	li := int(math.floor(local_y / EDITOR_LINE_H_DP))
	li = clamp(li, 0, len(cache.lines) - 1)
	ln := cache.lines[li]
	s := int(ln.start)
	e := int(ln.end)
	font := UI_Font_Spec{size_dp = cache.font_size > 0 ? cache.font_size : EDITOR_FONT_SIZE_DP}
	line_str := cache.display_text[s:e]
	if for_word && !ln.hard_break && li + 1 < len(cache.lines) {
		// B2: Soft-wrapped line trailing whitespace belongs to the line break; ignore it for
		// word hits so double-clicking to the right of the line selects its last word.
		te := e
		for te > s && (cache.display_text[te - 1] == ' ' || cache.display_text[te - 1] == '\t') {
			te -= 1
		}
		if te > s {
			line_str = cache.display_text[s:te]
		}
	}
	rel := editor_hit_byte_in_line(ctx, line_str, local_x, font, cache.tab_w, for_word)
	off := s + rel
	aff: Editor_Caret_Affinity = .Downstream
	if !for_word && off == e && !ln.hard_break && li + 1 < len(cache.lines) && int(cache.lines[li + 1].start) == off {
		aff = .Upstream
	}
	return off, aff, li
}

// `UI_Measure_Height_Proc` hook run during `layout_wrap_text_pass` once live X width is known.
// Updates `cache` in-place and sets the inner spacer child's height so `.Scroll_Y` `view_bounds.y` is exact!
ui_multiline_editor_measure_height :: proc(ctx: ^UI_Context, box: ^UI_Box, avail_w: f32) -> f32 {
	d := (^Multiline_Editor_Draw_Data)(box.measure_user)
	if d == nil || d.state == nil || d.buf == nil do return EDITOR_LINE_H_DP
	font_sz := d.font_size > 0 ? d.font_size : EDITOR_FONT_SIZE_DP
	editor_sync_wrap_cache(ctx, &d.state.wrap, d.buf, d.comp, avail_w, font_sz)
	total_h := f32(max(len(d.state.wrap.lines), 1)) * EDITOR_LINE_H_DP
	if box.first_child != nil {
		box.first_child.computed_size[1] = total_h
	}
	return total_h
}

// Checks whether a screen point lands inside an overflowing box's vertical scrollbar gutter.
ui_box_point_in_vscrollbar :: proc(box: ^UI_Box, pos: Vec2) -> bool {
	if box == nil || rect_is_empty(box.rect) do return false
	if !(.Scroll_Y in box.flags) || box.view_bounds.y <= rect_h(box.rect) + 2.0 do return false
	return pos.x >= box.rect.x1 - SCROLLBAR_GUTTER_DP && pos.x <= box.rect.x1 && pos.y >= box.rect.y0 && pos.y <= box.rect.y1
}

// Ensures caret is scrolled into view ONLY when text, cursor, affinity, or IME preedit changed
// (or explicitly requested). Never overrides manual wheel / scrollbar scrolling!
editor_sync_scroll_to_caret :: proc(
	ctx: ^UI_Context,
	ed: ^Multiline_Editor_State,
	buf: ^ime.Text_Buffer,
	comp: ^ime.Composition,
) {
	if ed == nil || buf == nil || ed.last_box == nil do return
	box := ed.last_box
	if rect_is_empty(box.rect) do return

	comp_active := comp != nil && comp.active && len(comp.marked) > 0
	pad_x := box.style.padding[0] + box.style.padding[2]
	pad_y := box.style.padding[1] + box.style.padding[3]
	avail_w := max(48.0, rect_w(box.rect) - pad_x)
	font_sz := ed.draw_data.font_size > 0 ? ed.draw_data.font_size : EDITOR_FONT_SIZE_DP
	editor_sync_wrap_cache(ctx, &ed.wrap, buf, comp, avail_w, font_sz)

	cur_caret := comp_active ? ed.wrap.caret_byte : clamp(buf.cursor, 0, len(ed.wrap.display_text))
	if !ed.scroll_sync_valid {
		ed.scroll_sync_valid = true
		ed.scroll_sync_version = buf.version
		ed.scroll_sync_cursor = buf.cursor
		ed.scroll_sync_affinity = ed.affinity
		ed.scroll_sync_comp_active = comp_active
		ed.scroll_sync_comp_caret = cur_caret
		if !ed.reveal_caret_pending {
			ed.scroll_y = box.scroll.y
			return
		}
	}

	changed := ed.reveal_caret_pending ||
	           ed.scroll_sync_version != buf.version ||
	           ed.scroll_sync_cursor != buf.cursor ||
	           ed.scroll_sync_affinity != ed.affinity ||
	           ed.scroll_sync_comp_active != comp_active ||
	           (comp_active && ed.scroll_sync_comp_caret != cur_caret)

	ed.scroll_sync_version = buf.version
	ed.scroll_sync_cursor = buf.cursor
	ed.scroll_sync_affinity = ed.affinity
	ed.scroll_sync_comp_active = comp_active
	ed.scroll_sync_comp_caret = cur_caret
	ed.reveal_caret_pending = false

	dragging_sb := ctx != nil && box.key.u64 != 0 && ui_key_eq(ctx.scrollbar_drag_key, box.key)
	if changed && !dragging_sb && !ed.autoscroll_active {
		eff_aff := comp_active ? Editor_Caret_Affinity.Downstream : ed.affinity
		caret_line, _ := editor_caret_line_and_x(ctx, &ed.wrap, cur_caret, eff_aff)
		caret_top := f32(caret_line) * EDITOR_LINE_H_DP
		caret_bot := caret_top + EDITOR_LINE_H_DP
		vis_h := max(EDITOR_LINE_H_DP, rect_h(box.rect) - pad_y)
		max_sy := max(0.0, box.view_bounds.y - rect_h(box.rect))
		sy := clamp(box.scroll_target.y, 0.0, max_sy)
		if caret_top < sy {
			sy = caret_top
		} else if caret_bot > sy + vis_h {
			sy = caret_bot - vis_h
		}
		sy = clamp(sy, 0.0, max_sy)
		if abs(sy - box.scroll.y) > 0.01 || abs(sy - box.scroll_target.y) > 0.01 {
			box.scroll.y = sy
			box.scroll_target.y = sy
		}
	}
	ed.scroll_y = box.scroll.y
}

@(private)
editor_map_mention_span :: proc(span: Mention_Span, comp_active: bool, comp_sel_lo, comp_sel_hi, pre_len: int) -> (lo, hi: int, ok: bool) {
	if !comp_active {
		return span.start, span.end, span.end > span.start
	}
	if span.end <= comp_sel_lo {
		return span.start, span.end, span.end > span.start
	}
	if span.start >= comp_sel_hi {
		delta := pre_len - (comp_sel_hi - comp_sel_lo)
		return span.start + delta, span.end + delta, span.end > span.start
	}
	return 0, 0, false
}

// Draws one visual line with mention accent highlighting while preserving exact glyph positions
// (never alters glyph advance, wrapping, or hit-test). Selection overrides mention text color.
@(private)
editor_draw_line_with_mentions :: proc(
	ctx: ^UI_Context,
	dl: ^Draw_List,
	content_x0, ty: f32,
	line_str: string,
	line_start, line_end: int,
	font: UI_Font_Spec,
	txt_col, accent_col: Color,
	clip: Rect,
	tab_w: f32,
	has_sel: bool,
	sel_lo, sel_hi: int,
	mention_spans: []Mention_Span,
	comp_active: bool,
	comp_sel_lo, comp_sel_hi, pre_len: int,
) {
	// Fast check: does any mention overlap [line_start, line_end)?
	any_hit := false
	for sp in mention_spans {
		ms, me, ok := editor_map_mention_span(sp, comp_active, comp_sel_lo, comp_sel_hi, pre_len)
		if !ok do continue
		if me <= line_start do continue
		if ms >= line_end do break
		any_hit = true
		break
	}
	if !any_hit {
		editor_draw_line_text(ctx, dl, content_x0, ty, line_str, font, txt_col, clip, tab_w)
		return
	}

	// Walk [line_start, line_end) splitting at mention & selection boundaries.
	p := line_start
	for p < line_end {
		// Determine whether byte `p` is in a mention and/or selection, and find the next boundary.
		in_mention := false
		next_b := line_end
		for sp in mention_spans {
			ms, me, ok := editor_map_mention_span(sp, comp_active, comp_sel_lo, comp_sel_hi, pre_len)
			if !ok do continue
			if me <= p do continue
			if ms > p {
				next_b = min(next_b, ms)
				break
			}
			in_mention = true
			next_b = min(next_b, me)
			break
		}
		in_sel := false
		if has_sel && sel_lo < sel_hi {
			if p < sel_lo {
				next_b = min(next_b, sel_lo)
			} else if p < sel_hi {
				in_sel = true
				next_b = min(next_b, sel_hi)
			}
		}
		if next_b <= p do break

		rel_lo := p - line_start
		rel_hi := next_b - line_start
		seg_col := (in_mention && !in_sel) ? accent_col : txt_col
		rx := content_x0 + editor_measure_prefix(ctx, line_str, rel_lo, font, tab_w)
		editor_draw_line_text(ctx, dl, rx, ty, line_str[rel_lo:rel_hi], font, seg_col, clip, tab_w)
		p = next_b
	}
}

ui_multiline_editor_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Multiline_Editor_Draw_Data)(box.custom_user)
	if d == nil || d.state == nil || d.buf == nil || d.theme == nil do return

	r := box.draw_rect
	pad_l := box.style.padding[0]
	pad_t := box.style.padding[1]
	pad_r := box.style.padding[2]
	pad_b := box.style.padding[3]
	content_x0 := r.x0 + pad_l
	content_x1 := max(content_x0 + 1.0, r.x1 - pad_r)
	content_y0 := r.y0 + pad_t
	content_y1 := max(content_y0 + 1.0, r.y1 - pad_b)
	avail_w := max(48.0, content_x1 - content_x0)
	font_sz := d.font_size > 0 ? d.font_size : EDITOR_FONT_SIZE_DP
	font := UI_Font_Spec{size_dp = font_sz}
	line_h := EDITOR_LINE_H_DP
	half_leading := max(0.0, (line_h - font_sz) * 0.5)

	clip := rect_intersect(box.scissor_rect, Rect{r.x0 + 1.0, r.y0 + 1.0, r.x1 - 1.0, r.y1 - 1.0})
	if rect_is_empty(clip) do return

	comp_active := d.comp != nil && d.comp.active && len(d.comp.marked) > 0
	cache := &d.state.wrap
	editor_sync_wrap_cache(ctx, cache, d.buf, d.comp, avail_w, font_sz)

	scroll_y := box.scroll.y
	text := cache.display_text
	op := box.draw_opacity

	if len(text) == 0 {
		if len(d.placeholder) > 0 {
			ph_x := d.focused ? (content_x0 + 5.5) : content_x0
			ty := content_y0 + half_leading - 0.25 - scroll_y
			dl_push_text(dl, ph_x, ty, d.placeholder, font_sz, color_with_alpha(d.theme.text_muted_color, op), false, clip)
		}
	} else {
		has_sel := !comp_active && ime.text_buffer_has_selection(d.buf)
		sel_lo, sel_hi := 0, 0
		if has_sel {
			sel_lo, sel_hi = ime.text_buffer_selection_range(d.buf)
		}
		sel_col := color_with_alpha(d.theme.selection_background, op)
		txt_col := color_with_alpha(d.theme.text_color, op)
		pre_col := color_with_alpha(d.theme.accent_color, op)
		mention_bg := color_with_alpha(d.theme.accent_color, 0.12 * op)
		comp_sel_lo, comp_sel_hi := ime.text_buffer_selection_range(d.buf)
		pre_len := cache.preedit_end - cache.preedit_start

		// Visible line range culling (only draw lines intersecting the clip rect).
		first_vis := max(0, int(math.floor((clip.y0 - content_y0 + scroll_y) / line_h)))
		last_vis := min(len(cache.lines) - 1, int(math.floor((clip.y1 - content_y0 + scroll_y) / line_h)) + 1)

		for li := first_vis; li <= last_vis; li += 1 {
			ln := cache.lines[li]
			s := int(ln.start)
			e := int(ln.end)
			line_str := text[s:e]
			line_y := content_y0 + f32(li) * line_h - scroll_y
			ty := line_y + half_leading - 0.25

			// 0. Mention highlight pills behind text (drawn before selection so selection color wins on overlap).
			if len(d.mention_spans) > 0 {
				for sp in d.mention_spans {
					ms, me, ok := editor_map_mention_span(sp, comp_active, comp_sel_lo, comp_sel_hi, pre_len)
					if !ok do continue
					if me <= s do continue
					if ms >= e do break
					ov_lo := max(ms, s)
					ov_hi := min(me, e)
					if ov_lo < ov_hi {
						mx0 := content_x0 + editor_measure_prefix(ctx, line_str, ov_lo - s, font, cache.tab_w)
						mx1 := content_x0 + editor_measure_prefix(ctx, line_str, ov_hi - s, font, cache.tab_w)
						mx0 = min(mx0, content_x1)
						mx1 = min(max(mx0 + 2.0, mx1), content_x1)
						dl_push_rect(dl, Rect{mx0, line_y + 1.0, mx1, line_y + line_h - 1.0}, mention_bg, 3.0, clip)
					}
				}
			}

			// 1. Selection highlight behind text (with extra stub for selected hard newline).
			if has_sel && sel_lo < sel_hi {
				ov_lo := max(sel_lo, s)
				ov_hi := min(sel_hi, e)
				nl_selected := ln.hard_break && sel_lo <= e && sel_hi > e
				if ov_lo < ov_hi || nl_selected {
					hx0 := content_x0 + editor_measure_prefix(ctx, line_str, max(0, ov_lo - s), font, cache.tab_w)
					hx1 := content_x0 + editor_measure_prefix(ctx, line_str, max(0, ov_hi - s), font, cache.tab_w)
					if nl_selected {
						hx1 += EDITOR_HARD_NL_SEL_W_DP
					}
					hx0 = min(hx0, content_x1)
					hx1 = min(max(hx0 + 2.0, hx1), content_x1)
					dl_push_rect(dl, Rect{hx0, line_y + 1.0, hx1, line_y + line_h - 1.0}, sel_col, 2.0, clip)
				}
			}

			// 2. Line text (with 4-space tab expansion and zero-width-drift mention accent color).
			if len(d.mention_spans) > 0 {
				editor_draw_line_with_mentions(
					ctx, dl, content_x0, ty, line_str, s, e, font, txt_col, pre_col, clip, cache.tab_w,
					has_sel, sel_lo, sel_hi, d.mention_spans, comp_active, comp_sel_lo, comp_sel_hi, pre_len,
				)
			} else {
				editor_draw_line_text(ctx, dl, content_x0, ty, line_str, font, txt_col, clip, cache.tab_w)
			}

			// 3. Segmented IME preedit underline across every wrapped line touched by marked text.
			if comp_active && cache.preedit_end > cache.preedit_start {
				p_lo := max(cache.preedit_start, s)
				p_hi := min(cache.preedit_end, e)
				if p_hi > p_lo {
					px0 := content_x0 + editor_measure_prefix(ctx, line_str, p_lo - s, font, cache.tab_w)
					px1 := content_x0 + editor_measure_prefix(ctx, line_str, p_hi - s, font, cache.tab_w)
					dl_push_rect(dl, Rect{px0, ty + font_sz + 2.5, max(px0 + 4.0, min(px1, content_x1)), ty + font_sz + 4.5}, pre_col, 1.0, clip)
				}
			}
		}
	}

	if d.focused {
		eff_aff := comp_active ? Editor_Caret_Affinity.Downstream : d.state.affinity
		caret_line, caret_rel_x := editor_caret_line_and_x(ctx, cache, cache.caret_byte, eff_aff)
		line_y := content_y0 + f32(caret_line) * line_h - scroll_y
		ty := line_y + half_leading - 0.25
		cx := clamp(content_x0 + caret_rel_x, content_x0, max(content_x0, content_x1 - 1.8))

		// Draw caret only when its line is inside clip.
		if line_y + line_h >= clip.y0 && line_y <= clip.y1 {
			dl_push_rect(dl, Rect{cx, ty - 0.5, cx + 1.8, ty + font_sz + 2.5}, color_with_alpha(d.theme.accent_color, op), 1.0, clip)
		}

		// A7: Report `ime_caret` on the caret's current visual line; when preedit spans lines,
		// anchor X at the start of the preedit segment on that line; clamp into visible text area.
		if d.caret_out != nil {
			ime_x := cx
			ime_w: f32 = 2.0
			if comp_active && cache.preedit_end > cache.preedit_start && caret_line >= 0 && caret_line < len(cache.lines) {
				ln := cache.lines[caret_line]
				s := int(ln.start)
				e := int(ln.end)
				p_lo := max(cache.preedit_start, s)
				p_hi := min(cache.preedit_end, e)
				if p_lo <= e {
					line_str := text[s:e]
					px0 := content_x0 + editor_measure_prefix(ctx, line_str, p_lo - s, font, cache.tab_w)
					px1 := content_x0 + editor_measure_prefix(ctx, line_str, max(p_lo, p_hi) - s, font, cache.tab_w)
					ime_x = clamp(px0, content_x0, max(content_x0, content_x1 - 2.0))
					ime_w = min(max(2.0, px1 - px0), max(2.0, content_x1 - ime_x))
				}
			}
			clamped_y := clamp(line_y, content_y0, max(content_y0, content_y1 - line_h))
			d.caret_out^ = ime.Caret_Rect{
				x = ime_x,
				y = clamped_y,
				w = ime_w,
				h = line_h,
			}
		}
	}
}
