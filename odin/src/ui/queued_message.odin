package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import proto "../proto"

// Queued message bubble rendered at the tail of the Chat transcript (`QueuedMessage.dc.html`, S4-C C2/C6).
// Queue membership strictly follows `snap` and `set_queue` — clicking Edit or Cancel never removes
// the bubble optimistically; it only disables this item's buttons until the item leaves the queue.

@(private)
queued_message_snippet :: proc(text: string, max_runes: int = 40, allocator := context.temp_allocator) -> string {
	if len(text) == 0 do return ""
	single := sanitize_single_line_text(text, context.temp_allocator)
	trimmed := strings.trim_space(single)
	if len(trimmed) == 0 do return ""
	count := 0
	cut := len(trimmed)
	truncated := false
	for _, bi in trimmed {
		if count == max_runes {
			cut = bi
			truncated = true
			break
		}
		count += 1
	}
	if !truncated do return strings.clone(trimmed, allocator)
	return strings.concatenate({trimmed[:cut], "…"}, allocator)
}

@(private)
queued_message_max_line_width :: proc(ctx: ^UI_Context, text: string, font: UI_Font_Spec) -> f32 {
	if len(text) == 0 do return 0
	best: f32 = 0
	iter := text
	for line in strings.split_lines_iterator(&iter) {
		w := ui_measure_text(ctx, line, font)
		if w > best do best = w
	}
	return best
}

build_queued_message_bubble :: proc(sh: ^Shell, store: ^proto.Stream_Store, q: proto.Queued_Input, avail_col_w: f32) {
	mode_lbl := q.mode == "steer" ? shell_tr(sh, .Composer_Queued_Steer) : shell_tr(sh, .Composer_Queued_Follow_Up)
	meta_lbl := (!q.mine && len(q.author) > 0) ? shell_tr_fmt(sh, .Composer_Queued_Author_Mode, {
		{key = "author", value = q.author},
		{key = "status", value = mode_lbl},
	}) : mode_lbl

	// C6: Accessibility label for the queued message node includes status, sender (when present), and body.
	node_aria := len(q.author) > 0 ? shell_tr_fmt(sh, .Composer_Queued_Author_Mode, {
		{key = "author", value = q.author},
		{key = "status", value = mode_lbl},
	}) : mode_lbl
	if len(q.text) > 0 {
		if len(q.author) > 0 {
			node_aria = shell_tr_fmt(sh, .Composer_Queued_A11y_Item_Author, {
				{key = "author", value = q.author},
				{key = "status", value = mode_lbl},
				{key = "text", value = q.text},
			})
		} else {
			node_aria = shell_tr_fmt(sh, .Composer_Queued_A11y_Item, {
				{key = "status", value = mode_lbl},
				{key = "text", value = q.text},
			})
		}
	}

	wrap := ui_make_box_f(&sh.ui, {}, "##qm_wrap_%d", q.item)
	wrap.role = .Group
	wrap.aria.label = ui_frame_string(&sh.ui, node_aria)
	wrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	wrap.style.direction = .Y
	wrap.style.align = {.End, .Start}
	wrap.style.gap = 3.0
	ui_push_parent(&sh.ui, wrap)

	// Right-aligned bubble, max-width 84%, `overlay_tint 0.04` fill + `1px` inset hairline border.
	max_bub_w := max(180.0, avail_col_w * 0.84)
	text_font := UI_Font_Spec{size_dp = 12.0}
	meta_font := UI_Font_Spec{size_dp = 9.5}
	text_w := queued_message_max_line_width(&sh.ui, q.text, text_font)
	meta_w := ui_measure_text(&sh.ui, meta_lbl, meta_font) + 16.0
	desired_w := max(text_w, meta_w) + 24.0 + 2.0

	bub := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##qm_bub_%d", q.item)
	if desired_w >= max_bub_w {
		bub.style.size = {ui_pct(0.84, 0.0), ui_children_sum(1.0)}
	} else {
		bub.style.size = {ui_px(math.ceil(desired_w), 0.0), ui_children_sum(1.0)}
		bub.style.max_size = {max_bub_w, 0}
	}
	bub.style.direction = .Y
	bub.style.padding = {12.0, 8.0, 12.0, 8.0}
	bub.style.gap = 2.0
	bub.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	bub.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.04)
	bub.style.border_color = sh.theme.hairline_color
	bub.style.border_width = 1.0
	ui_push_parent(&sh.ui, bub)

	if len(q.text) > 0 {
		body := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##qm_txt_%d", q.item)
		body.text = ui_frame_string(&sh.ui, q.text)
		body.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		body.style.font = text_font
		body.style.text_color = sh.theme.text_muted_color
	}

	meta := ui_make_box_f(&sh.ui, {.No_Touchy}, "##qm_meta_%d", q.item)
	meta.style.size = {ui_pct(1.0, 0.0), ui_px(15.0)}
	meta.style.direction = .X
	meta.style.align = {.End, .Center}
	meta.style.gap = 4.0
	ui_push_parent(&sh.ui, meta)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##qm_ic_%d", q.item)
	ic.icon = .Clock
	ic.icon_size = 11.0
	ic.icon_color = sh.theme.text_muted_color
	ic.style.size = {ui_px(11.0), ui_px(11.0)}

	st := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##qm_st_%d", q.item)
	st.text = ui_frame_string(&sh.ui, meta_lbl)
	st.style.size = {ui_text_sz(0, 1.0), ui_px(14.0)}
	st.style.font = meta_font
	st.style.text_color = sh.theme.text_muted_color
	st.style.text_align = .Center_Right
	ui_pop_parent(&sh.ui) // meta
	ui_pop_parent(&sh.ui) // bub

	// Own queued messages carry Edit (when text is non-empty) and Cancel; both call the same withdraw procedure.
	if q.mine {
		acts := ui_make_box_f(&sh.ui, {}, "##qm_acts_%d", q.item)
		acts.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
		acts.style.direction = .X
		acts.style.align = {.End, .Center}
		acts.style.gap = 2.0
		ui_push_parent(&sh.ui, acts)

		withdrawing := shell_is_queued_item_withdrawing(sh, store.active_session_id, q.item)
		btn_disabled := !store.connected || !store.hello_valid || withdrawing
		btn_flags := btn_disabled ? UI_Box_Flags{.Disabled} : UI_Box_Flags{}
		snip := queued_message_snippet(q.text)

		if len(q.text) > 0 {
			esig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##qm_edit_%d", q.item), shell_tr(sh, .Common_Edit), .Pencil, .Ghost, .Small, false, btn_flags)
			esig.box.style.padding = {6.0, 0, 6.0, 0}
			esig.box.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Composer_Queued_A11y_Edit, {{key = "text", value = snip}}))
			if !btn_disabled && esig.clicked {
				_ = shell_withdraw_queued_message(sh, store, store.active_session_id, q.item, q.text)
			}
		}

		csig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##qm_cancel_%d", q.item), shell_tr(sh, .Common_Cancel), .X, .Ghost, .Small, false, btn_flags)
		csig.box.style.padding = {6.0, 0, 6.0, 0}
		if len(snip) > 0 {
			csig.box.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Composer_Queued_A11y_Cancel, {{key = "text", value = snip}}))
		} else {
			csig.box.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Queued_A11y_Cancel_Empty))
		}
		if !btn_disabled && csig.clicked {
			_ = shell_withdraw_queued_message(sh, store, store.active_session_id, q.item, q.text)
		}
		ui_pop_parent(&sh.ui) // acts
	}

	ui_pop_parent(&sh.ui) // wrap
}
