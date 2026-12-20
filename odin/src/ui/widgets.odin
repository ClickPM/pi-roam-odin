package pi_odin_ui

import "core:fmt"
import ime "../ime"
import proto "../proto"

// Glass-Odin Design System v1.0 Immediate-Mode Widget Library (`docs/design-system.md` §7.2).
// Built purely on the retained-key `UI_Box` + flex layout engine with exact `overlay_tint`
// alpha ramps (`0.06 / 0.10 / 0.12 / 0.18`), `1.5px` Lucide icons, and direct `UI_Aria` roles.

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

	flags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + extra_flags
	if len(label) > 0 do flags += {.Draw_Text}
	box := ui_make_box_s(ctx, id, flags)
	box.text = ui_frame_string(ctx, label)
	box.icon = icon
	box.icon_size = size == .Small ? 12.0 : 14.0
	box.role = .Button
	box.aria.label = len(label) > 0 ? box.text : ui_display_part(id)
	box.a11y_id = a11y_id
	box.style.size = {ui_text_sz(0, 1.0), ui_px(h, 1.0)}
	box.style.padding = {pad_x, 0, pad_x, 0}
	box.style.border_radius = {rad, rad, rad, rad}
	box.style.font = {size_dp = fsz}
	box.style.text_align = .Center
	box.style.cursor = .Pointer

	sig := ui_signal_from_box(ctx, box)

	// Glass-Odin exact `overlay_tint` alpha ramp: 0.06 / 0.10 / 0.12 / 0.18
	switch variant {
	case .Ghost:
		a: f32 = active ? 0.14 : 0.0
		if sig.hovered do a = 0.10
		if sig.pressed do a = 0.18
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
		box.style.text_color = (sig.hovered || active) ? theme.text_color : theme.text_muted_color
		box.icon_color = box.style.text_color

	case .Secondary:
		a: f32 = active ? 0.14 : 0.06
		if sig.hovered do a = 0.12
		if sig.pressed do a = 0.18
		box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
		box.style.text_color = (sig.hovered || active) ? theme.text_color : theme.text_muted_color
		box.icon_color = box.style.text_color

	case .Primary:
		col := theme.accent_color
		if sig.pressed {
			col = color_lerp(theme.accent_color, Color{0, 0, 0, 1}, 0.12)
		} else if sig.hovered {
			col = color_lerp(theme.accent_color, theme.overlay_tint_color, 0.12)
		}
		box.style.background_color = col
		box.style.text_color = theme.on_accent_color
		box.icon_color = theme.on_accent_color

	case .Danger:
		a: f32 = 0.16
		if sig.hovered do a = 0.24
		if sig.pressed do a = 0.32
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
	box := ui_make_box_s(ctx, id, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + extra_flags)
	box.icon = icon
	box.icon_size = size_dp <= 24.0 ? 13.0 : 15.0
	box.role = .Button
	box.aria.label = ui_frame_string(ctx, aria_label)
	box.aria.expanded = active
	box.a11y_id = a11y_id
	box.style.size = {ui_px(size_dp, 1.0), ui_px(size_dp, 1.0)}
	box.style.border_radius = {rad, rad, rad, rad}
	box.style.cursor = .Pointer

	sig := ui_signal_from_box(ctx, box)
	a: f32 = active ? 0.14 : 0.0
	if sig.hovered do a = 0.10
	if sig.pressed do a = 0.18
	box.style.background_color = color_with_alpha(theme.overlay_tint_color, a)
	box.icon_color = (sig.hovered || active) ? theme.text_color : theme.text_muted_color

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

ui_pill_badge :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string, tone: Pill_Tone = .Neutral) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Background, .Draw_Text, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_text_sz(0, 1.0), ui_px(20.0, 1.0)}
	box.style.padding = {8.0, 0, 8.0, 0}
	box.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	box.style.font = {size_dp = 9.5}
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
		box.style.background_color = color_with_alpha(theme.status_yellow, 0.18)
		box.style.text_color = theme.status_yellow
	case .Red:
		box.style.background_color = color_with_alpha(theme.status_red, 0.18)
		box.style.text_color = theme.status_red
	}
	return box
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

ui_section_heading :: proc(ctx: ^UI_Context, theme: ^Theme, id, text: string) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Draw_Text, .No_Touchy})
	box.text = ui_frame_string(ctx, text)
	box.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
	box.style.padding = {10.0, 6.0, 8.0, 2.0}
	box.style.font = {size_dp = 9.5, weight = 600}
	box.style.text_color = color_with_alpha(theme.text_muted_color, 0.72)
	box.style.text_align = .Center_Left
	return box
}

ui_scroll_begin :: proc(ctx: ^UI_Context, id: string, pad: [4]f32 = {0, 0, 0, 0}, gap: f32 = 0) -> ^UI_Box {
	box := ui_make_box_s(ctx, id, {.Clip, .Scroll_Y})
	box.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	box.style.direction = .Y
	box.style.padding = pad
	box.style.gap = gap
	_ = ui_signal_from_box(ctx, box) // Handles mouse wheel scroll on this container
	ui_push_parent(ctx, box)
	return box
}

ui_scroll_end :: proc(ctx: ^UI_Context) {
	ui_pop_parent(ctx)
}

ui_session_row :: proc(
	ctx: ^UI_Context,
	theme: ^Theme,
	row: proto.Session_Row,
	idx: int,
	is_active: bool,
	a11y_id: u64,
) -> UI_Signal {
	id := fmt.tprintf("##sess_row_%s_%d", row.id, idx)
	box := ui_make_box_s(ctx, id, {.Clickable, .Hoverable, .Draw_Background})
	box.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	box.style.direction = .X
	box.style.align = {.Start, .Center}
	box.style.padding = {8.0, 0, 8.0, 0}
	box.style.gap = 8.0
	box.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	box.style.cursor = .Pointer
	box.role = .Option
	title := len(row.title) > 0 ? row.title : row.id
	box.aria.label = ui_frame_string(ctx, title)
	box.aria.value_text = ui_frame_string(ctx, proto.run_state_to_string(row.run))
	box.aria.selected = is_active
	box.a11y_id = a11y_id

	sig := ui_signal_from_box(ctx, box)
	bg_a: f32 = is_active ? 0.12 : 0.0
	if !is_active && sig.hovered do bg_a = 0.06
	if sig.pressed do bg_a = 0.16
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

	// Title label (truncated cleanly via flex `.Grow`)
	lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##lbl", id)
	lbl.text = ui_frame_string(ctx, title)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(24.0, 1.0)}
	lbl.style.font = {size_dp = 11.5}
	lbl.style.text_color = (is_active || sig.hovered) ? theme.text_color : theme.text_muted_color
	lbl.style.text_align = .Center_Left

	// Right accessory: hover `⋯`, or subtle timestamp + optional pin icon
	if sig.hovered {
		more := ui_make_box_f(ctx, {.No_Touchy}, "%s##more", id)
		more.icon = .Ellipsis
		more.icon_size = 13.0
		more.icon_color = theme.text_muted_color
		more.style.size = {ui_px(18.0), ui_px(18.0)}
	} else {
		if len(row.updated_at) > 0 {
			ts := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "%s##ts", id)
			ts.text = ui_frame_string(ctx, row.updated_at)
			ts.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
			ts.style.font = {size_dp = 9.5}
			ts.style.text_color = color_with_alpha(theme.text_muted_color, 0.68)
			ts.style.text_align = .Center_Right
		}
		if row.pinned {
			pin := ui_make_box_f(ctx, {.No_Touchy}, "%s##pin", id)
			pin.icon = .Pin
			pin.icon_size = 10.5
			pin.icon_color = color_with_alpha(theme.text_muted_color, 0.62)
			pin.style.size = {ui_px(12.0), ui_px(12.0)}
		}
	}

	ui_pop_parent(ctx)
	return sig
}

// Custom draw payload for editable text inputs (Composer & Command Palette search input).
Text_Input_Draw_Data :: struct {
	buf:         ^ime.Text_Buffer,
	comp:        ^ime.Composition,
	theme:       ^Theme,
	placeholder: string,
	font_size:   f32,
	focused:     bool,
	caret_out:   ^ime.Caret_Rect,
}

ui_text_input_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Text_Input_Draw_Data)(box.custom_user)
	if d == nil || d.buf == nil || d.theme == nil do return

	r := box.draw_rect
	pad_l := box.style.padding[0]
	pad_t := box.style.padding[1]
	tx := r.x0 + pad_l
	ty := r.y0 + pad_t
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do clip = r

	empty_comp: ime.Composition
	comp_ptr := d.comp != nil ? d.comp : &empty_comp
	disp := ime.build_display_text(d.buf, comp_ptr, context.temp_allocator)
	font := UI_Font_Spec{size_dp = d.font_size}

	if len(disp.full_text) == 0 {
		if len(d.placeholder) > 0 {
			dl_push_text(dl, tx, ty, d.placeholder, d.font_size, color_with_alpha(d.theme.text_muted_color, 0.65 * box.draw_opacity), false, clip)
		}
	} else {
		// Text selection highlight (`selection_background` `#1b3fa2`)
		if ime.text_buffer_has_selection(d.buf) && !comp_ptr.active {
			lo, hi := ime.text_buffer_selection_range(d.buf)
			src := ime.text_buffer_string(d.buf)
			sx0 := tx + ui_measure_text(ctx, src[:lo], font)
			sx1 := tx + ui_measure_text(ctx, src[:hi], font)
			dl_push_rect(dl, Rect{sx0, ty - 1.0, max(sx0 + 2.0, sx1), ty + d.font_size + 4.0}, color_with_alpha(d.theme.selection_background, box.draw_opacity), 3.0, clip)
		}

		dl_push_text(dl, tx, ty, disp.full_text, d.font_size, color_with_alpha(d.theme.text_color, box.draw_opacity), false, clip)

		// Active IME pre-edit underline
		if disp.preedit_end > disp.preedit_start {
			px0 := tx + ui_measure_text(ctx, disp.full_text[:disp.preedit_start], font)
			px1 := tx + ui_measure_text(ctx, disp.full_text[:disp.preedit_end], font)
			dl_push_rect(dl, Rect{px0, ty + d.font_size + 3.0, max(px0 + 4.0, px1), ty + d.font_size + 5.0}, d.theme.accent_color, 1.0, clip)
		}
	}

	// Caret bar + live CSS-px caret report for native IME candidate window positioning
	if d.focused {
		prefix := disp.full_text[:clamp(disp.caret_byte, 0, len(disp.full_text))]
		cx := tx + ui_measure_text(ctx, prefix, font)
		dl_push_rect(dl, Rect{cx, ty - 1.0, cx + 1.8, ty + d.font_size + 3.5}, color_with_alpha(d.theme.accent_color, box.draw_opacity), 1.0, clip)
		if d.caret_out != nil {
			d.caret_out^ = ime.Caret_Rect{
				x = cx,
				y = ty - 1.0,
				w = 2.0,
				h = d.font_size + 5.0,
			}
		}
	}
}
