package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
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
) -> UI_Signal {
	rad: f32 = size_dp <= 24.0 ? 4.0 : 6.0
	disabled := .Disabled in extra_flags
	box := ui_make_box_s(ctx, id, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + extra_flags)
	box.icon = icon
	box.icon_size = size_dp <= 24.0 ? 13.0 : 15.0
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
	box.style.size = {ui_children_sum(1.0), ui_px(h, 1.0)}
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
	lbl := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, label)
	lbl.style.size = {ui_text_sz(0, 1.0), ui_px(h, 1.0)}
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

// Formats macOS-style shortcut strings (`⌘N`, `⇧⌘F`, `⌥⌘Q`, `⌫`) for Windows (`Ctrl+N`, `Shift+Ctrl+F`, `Alt+Ctrl+Q`, `Bksp`).
format_shortcut :: proc(platform: proto.Platform_Kind, mac_str: string, allocator := context.temp_allocator) -> string {
	if len(mac_str) == 0 || platform == .MacOS {
		return mac_str
	}
	if mac_str == "⌫" {
		return "Bksp"
	}
	b: strings.Builder
	strings.builder_init(&b, allocator)
	for r in mac_str {
		switch r {
		case '⌥': strings.write_string(&b, "Alt+")
		case '⇧': strings.write_string(&b, "Shift+")
		case '⌘': strings.write_string(&b, "Ctrl+")
		case '⌫': strings.write_string(&b, "Bksp")
		case:     strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b)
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
	box.style.size = {ui_text_sz(0, 1.0), ui_px(19.0, 1.0)}
	box.style.padding = {6.0, 0, 6.0, 0}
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
	box.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
	box.style.direction = .X
	box.style.align = {.Start, .Center}
	box.style.padding = {indented ? 26.0 : 8.0, 0, 8.0, 0}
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

	// Status dot (`7dp` circle)
	dot := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "%s##dot", id)
	dot.style.size = {ui_px(7.0), ui_px(7.0)}
	dot.style.border_radius = {3.5, 3.5, 3.5, 3.5}
	switch row.run {
	case .Busy:    dot.style.background_color = theme.accent_color
	case .Failed:  dot.style.background_color = theme.status_red
	case .Stopped: dot.style.background_color = theme.status_yellow
	case .Idle:    dot.style.background_color = row.unread ? theme.accent_color : theme.status_green
	}

	lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, title)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
	lbl.style.font = {size_dp = 11.5, weight = is_active ? 600 : 400}
	active_f: f32 = is_active ? 1.0 : 0.0
	lbl.style.text_color = color_lerp(theme.text_muted_color, theme.text_color, max(box.hot_t, active_f))
	lbl.style.text_align = .Center_Left

	if sig.hovered {
		more := ui_make_box_f(ctx, {.No_Touchy}, "%s##more", id)
		more.icon = .Ellipsis
		more.icon_size = 13.0
		more.icon_color = theme.text_muted_color
		more.style.size = {ui_px(18.0), ui_px(18.0)}
	} else {
		if len(updated_label) > 0 {
			ts := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "%s##ts", id)
			ts.text = ui_frame_string(ctx, updated_label)
			ts.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
			ts.style.font = {size_dp = 9.5}
			ts.style.text_color = theme.text_muted_color
			ts.style.text_align = .Center_Right
		}
		if row.pinned && !indented {
			pin := ui_make_box_f(ctx, {.No_Touchy}, "%s##pin", id)
			pin.icon = .Pin
			pin.icon_size = 10.5
			pin.icon_color = theme.text_muted_color
			pin.style.size = {ui_px(12.0), ui_px(12.0)}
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
