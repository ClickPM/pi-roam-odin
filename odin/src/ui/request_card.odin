package pi_odin_ui

import "core:fmt"
import "core:strings"
import ime "../ime"
import proto "../proto"

// Shared Inbox & Chat-inline Request Card renderer and per-request draft state (S4-B B2/B3/B4/B5/B6).
// State is keyed by request id on `Shell` so Inbox detail and Chat inline cards always share
// the same draft, choice selection, submit state, and inline error, and never collide in `UI_Key`.

REQUEST_ANSWER_MAX_UTF16 :: 4000

Request_Submit_State :: enum u8 {
	Idle = 0,
	Sending,
	Accepted,
	Disconnected,
}

Request_Card_Scope :: enum u8 {
	Inbox_Detail = 0,
	Chat_Inline,
}

Request_Draft :: struct {
	selected_choice: string,
	text:            ime.Text_Buffer,
	editor:          Multiline_Editor_State,
	submit_state:    Request_Submit_State,
	error_msg:       string,
	accepted_sig:    u64,
}

request_draft_destroy :: proc(d: ^Request_Draft) {
	if d == nil do return
	if len(d.selected_choice) > 0 {
		delete(d.selected_choice)
		d.selected_choice = ""
	}
	ime.text_buffer_destroy(&d.text)
	multiline_editor_destroy(&d.editor)
	if len(d.error_msg) > 0 {
		delete(d.error_msg)
		d.error_msg = ""
	}
	free(d)
}

shell_get_request_draft :: proc(sh: ^Shell, req_id: string) -> ^Request_Draft {
	if len(req_id) == 0 do return nil
	if d, ok := sh.request_drafts[req_id]; ok {
		return d
	}
	return nil
}

shell_get_or_create_request_draft :: proc(sh: ^Shell, req_id: string) -> ^Request_Draft {
	if len(req_id) == 0 do return nil
	if d, ok := sh.request_drafts[req_id]; ok {
		return d
	}
	d := new(Request_Draft)
	sh.request_drafts[strings.clone(req_id)] = d
	return d
}

shell_remove_request_draft :: proc(sh: ^Shell, req_id: string) {
	if len(req_id) == 0 do return
	if k, d := delete_key(&sh.request_drafts, req_id); len(k) > 0 {
		delete(k)
		request_draft_destroy(d)
	}
}

shell_clear_request_drafts :: proc(sh: ^Shell) {
	for k, d in sh.request_drafts {
		delete(k)
		request_draft_destroy(d)
	}
	clear(&sh.request_drafts)
}

request_draft_set_error :: proc(d: ^Request_Draft, msg: string) {
	if d == nil do return
	if len(d.error_msg) > 0 {
		delete(d.error_msg)
		d.error_msg = ""
	}
	if len(msg) > 0 {
		d.error_msg = strings.clone(msg)
	}
}

request_draft_set_choice :: proc(d: ^Request_Draft, choice: string) {
	if d == nil do return
	if d.selected_choice == choice do return
	if len(d.selected_choice) > 0 {
		delete(d.selected_choice)
		d.selected_choice = ""
	}
	if len(choice) > 0 {
		d.selected_choice = strings.clone(choice)
	}
}

inbox_item_can_answer :: proc(item: proto.Inbox_Item) -> bool {
	return !item.has_can_answer || item.can_answer
}

inbox_item_is_question :: proc(item: proto.Inbox_Item) -> bool {
	return item.kind == "pi.things.question"
}

inbox_item_dedup_choices :: proc(choices: []string, allocator := context.temp_allocator) -> []string {
	if len(choices) == 0 do return nil
	out := make([dynamic]string, 0, len(choices), allocator)
	seen := make(map[string]bool, len(choices) * 2 + 1, context.temp_allocator)
	for ch in choices {
		if len(strings.trim_space(ch)) == 0 do continue
		if ch in seen do continue
		seen[ch] = true
		append(&out, ch)
	}
	return out[:]
}

inbox_item_has_choices :: proc(item: proto.Inbox_Item) -> bool {
	if !item.has_choices || len(item.choices) == 0 do return false
	return len(inbox_item_dedup_choices(item.choices[:])) > 0
}

inbox_item_has_choice_value :: proc(item: proto.Inbox_Item, val: string) -> bool {
	if len(val) == 0 || !item.has_choices do return false
	for ch in item.choices {
		if ch == val do return true
	}
	return false
}

// Fingerprint of an `Inbox_Item`'s visible state so incremental updates to an `.Accepted`
// request can release its submitting lock if the server keeps it waiting with updated fields.
inbox_item_signature :: proc(item: proto.Inbox_Item) -> u64 {
	h: u64 = 14695981039346656037
	mix_bytes :: proc(h: ^u64, s: string) {
		for i := 0; i < len(s); i += 1 {
			h^ ~= u64(s[i])
			h^ *= 1099511628211
		}
		h^ ~= 0xff
		h^ *= 1099511628211
	}
	mix_u64 :: proc(h: ^u64, v: u64) {
		h^ ~= v
		h^ *= 1099511628211
	}
	mix_bytes(&h, item.id)
	mix_bytes(&h, item.kind)
	mix_bytes(&h, item.title)
	mix_bytes(&h, item.summary)
	mix_bytes(&h, item.why)
	mix_bytes(&h, item.asker)
	mix_bytes(&h, item.question)
	mix_u64(&h, item.has_choices ? 1 : 0)
	for ch in item.choices {
		mix_bytes(&h, ch)
	}
	mix_u64(&h, item.has_can_answer ? 1 : 0)
	mix_u64(&h, item.can_answer ? 1 : 0)
	mix_u64(&h, item.has_expires_at ? 1 : 0)
	mix_u64(&h, u64(item.expires_at_ms))
	mix_u64(&h, item.has_anchor ? 1 : 0)
	if item.has_anchor {
		mix_bytes(&h, item.anchor.session)
		mix_bytes(&h, item.anchor.conversation)
		mix_bytes(&h, item.anchor.entry_id)
	}
	return h
}

request_draft_effective_answer :: proc(item: proto.Inbox_Item, draft: ^Request_Draft) -> (raw: string, can_submit: bool, too_long: bool) {
	if !inbox_item_is_question(item) || !inbox_item_can_answer(item) || draft == nil {
		return "", false, false
	}
	if inbox_item_has_choices(item) {
		if len(draft.selected_choice) > 0 && inbox_item_has_choice_value(item, draft.selected_choice) {
			return draft.selected_choice, true, false
		}
		return "", false, false
	}
	raw_txt := ime.text_buffer_string(&draft.text)
	over := utf16_code_unit_len(raw_txt) > REQUEST_ANSWER_MAX_UTF16
	valid := !over && len(strings.trim_space(raw_txt)) > 0
	return raw_txt, valid, over
}

// Formats the secondary outcome line for settled requests in Inbox History and Chat inline cards (B5).
// Never fabricates an actor or translates backend values; returns `""` when no detail exists.
inbox_history_outcome_line :: proc(sh: ^Shell, item: proto.Inbox_History_Item, is_question: bool) -> string {
	eff := item.outcome
	if len(eff) == 0 {
		if item.decision == "approved" {
			eff = "resolved"
		} else if item.decision == "rejected" {
			eff = "declined"
		}
	}

	switch eff {
	case "closed":
		return inbox_closed_why_label(sh, item.closed_why)
	case "declined":
		if len(item.by) > 0 {
			return shell_tr_fmt(sh, .Inbox_Declined_By, {{key = "name", value = item.by}})
		}
		return ""
	case "resolved":
		if is_question {
			if len(item.by) > 0 && len(item.answer) > 0 {
				return shell_tr_fmt(sh, .Inbox_Answered_By_With_Answer, {
					{key = "name", value = item.by},
					{key = "answer", value = item.answer},
				})
			}
			if len(item.by) > 0 {
				return shell_tr_fmt(sh, .Inbox_Answered_By, {{key = "name", value = item.by}})
			}
			if len(item.answer) > 0 {
				return item.answer
			}
			return ""
		}
		if len(item.by) > 0 {
			return shell_tr_fmt(sh, .Inbox_Approved_By, {{key = "name", value = item.by}})
		}
		return ""
	case "expired":
		return ""
	}
	return ""
}

// Shared request card rendered both in Inbox Detail (`.Inbox_Detail`) and inline in Chat (`.Chat_Inline`).
build_request_card :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	item: proto.Inbox_Item,
	scope: Request_Card_Scope,
	now_s: f64,
) {
	_ = now_s
	pfx := scope == .Inbox_Detail ? "inb_rc" : "chat_rc"
	kind_lbl, kind_ic, is_q_kind := inbox_kind_info(sh, item.kind)
	is_exact_q := inbox_item_is_question(item)
	can_answer := inbox_item_can_answer(item)
	dec_state := shell_inbox_decline_state(sh, item.id)

	draft: ^Request_Draft
	if is_exact_q && can_answer {
		draft = shell_get_or_create_request_draft(sh, item.id)
	} else {
		draft = shell_get_request_draft(sh, item.id)
	}
	sub_state := (can_answer && draft != nil) ? draft.submit_state : .Idle
	is_submitting := sub_state == .Sending || sub_state == .Accepted
	locked := !can_answer || dec_state == .Pending || dec_state == .Sending || is_submitting || sub_state == .Disconnected

	if scope == .Chat_Inline {
		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##%s_%s_card", pfx, item.id)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.padding = {12.0, 10.0, 12.0, 10.0}
		card.style.gap = 8.0
		card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.025)
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)
	}

	// Header / Pills
	if scope == .Inbox_Detail {
		prow := ui_make_box_f(&sh.ui, {}, "##%s_%s_pills", pfx, item.id)
		prow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		prow.style.direction = .X
		prow.style.align = {.Start, .Center}
		prow.style.gap = 8.0
		ui_push_parent(&sh.ui, prow)
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_pkind", pfx, item.id), kind_lbl, .Neutral)
		build_request_status_pill(sh, pfx, item.id, is_q_kind, dec_state, sub_state)
		ui_pop_parent(&sh.ui)
	} else {
		hdr := ui_make_box_f(&sh.ui, {}, "##%s_%s_hdr", pfx, item.id)
		hdr.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
		hdr.style.direction = .X
		hdr.style.align = {.Start, .Center}
		hdr.style.gap = 7.0
		ui_push_parent(&sh.ui, hdr)

		hic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##%s_%s_hic", pfx, item.id)
		hic.icon = kind_ic
		hic.icon_size = 13.5
		hic.icon_color = is_q_kind ? sh.theme.accent_color : sh.theme.status_yellow
		hic.style.size = {ui_px(14.0), ui_px(14.0)}

		hk := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##%s_%s_hk", pfx, item.id)
		hk.text = ui_frame_string(&sh.ui, kind_lbl)
		hk.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		hk.style.font = {size_dp = 11.0, weight = 600}
		hk.style.text_color = sh.theme.text_muted_color

		if len(item.asker) > 0 {
			hsep := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##%s_%s_hsep", pfx, item.id)
			hsep.text = ui_frame_string(&sh.ui, "·")
			hsep.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			hsep.style.font = {size_dp = 11.0}
			hsep.style.text_color = sh.theme.text_muted_color

			ha := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##%s_%s_hask", pfx, item.id)
			ha.text = ui_frame_string(&sh.ui, item.asker)
			ha.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
			ha.style.font = {size_dp = 11.0}
			ha.style.text_color = sh.theme.text_muted_color
		} else {
			hsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##%s_%s_hsp", pfx, item.id)
			hsp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}
		}

		build_request_inline_status_text(sh, pfx, item.id, is_q_kind, dec_state, sub_state)
		ui_pop_parent(&sh.ui)
	}

	// Primary question / title
	q_text := (is_exact_q && len(item.question) > 0) ? item.question : item.title
	if len(q_text) > 0 {
		ttl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##%s_%s_title", pfx, item.id)
		ttl.text = ui_frame_string(&sh.ui, q_text)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = scope == .Inbox_Detail ? 19.0 : 13.0, weight = 600}
		ttl.style.text_color = sh.theme.text_color
	}

	// Metadata row (Inbox detail shows asker, session title, and timestamp)
	if scope == .Inbox_Detail {
		det_ts := shell_format_time(sh, item.created_at_ms)
		if len(item.asker) > 0 || len(item.session_title) > 0 || len(det_ts) > 0 {
			arow := ui_make_box_f(&sh.ui, {}, "##%s_%s_meta", pfx, item.id)
			arow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
			arow.style.direction = .X
			arow.style.align = {.Start, .Center}
			arow.style.gap = 8.0
			ui_push_parent(&sh.ui, arow)
			if len(item.asker) > 0 {
				ak := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##%s_%s_asker", pfx, item.id)
				ak.text = ui_frame_string(&sh.ui, item.asker)
				ak.style.size = {ui_text_sz(0, 0.0), ui_px(20.0)}
				ak.style.font = {size_dp = 10.5, weight = 600}
				ak.style.text_color = sh.theme.text_color
			}
			if len(item.session_title) > 0 && item.session_title != item.asker {
				sm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##%s_%s_sess", pfx, item.id)
				sm.text = ui_frame_string(&sh.ui, item.session_title)
				sm.style.size = {ui_text_sz(0, 0.0), ui_px(20.0)}
				sm.style.font = {size_dp = 10.5}
				sm.style.text_color = sh.theme.text_muted_color
			}
			if len(det_ts) > 0 {
				tm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##%s_%s_ts", pfx, item.id)
				tm.text = ui_frame_string(&sh.ui, det_ts)
				tm.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
				tm.style.font = {size_dp = 10.5}
				tm.style.text_color = sh.theme.text_muted_color
			}
			ui_pop_parent(&sh.ui)
		}
	}

	// Reason (`why`, fallback `summary`) — omitted when identical to the displayed question/title.
	why_text := len(item.why) > 0 ? item.why : item.summary
	if len(why_text) > 0 && why_text != q_text {
		bd := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##%s_%s_why", pfx, item.id)
		bd.text = ui_frame_string(&sh.ui, why_text)
		bd.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		bd.style.font = {size_dp = scope == .Inbox_Detail ? 12.5 : 12.0}
		bd.style.text_color = scope == .Inbox_Detail ? sh.theme.foreground : sh.theme.text_muted_color
	}

	// Answer controls & actions (hidden completely when `canAnswer` is explicitly `false`).
	if can_answer {
		if is_exact_q && draft != nil {
			choices := inbox_item_dedup_choices(item.choices[:])
			if item.has_choices && len(choices) > 0 {
				list := ui_make_box_f(&sh.ui, {.Clip, .Draw_Background, .Draw_Border}, "##%s_%s_choices", pfx, item.id)
				list.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
				list.style.direction = .Y
				list.style.border_radius = {8.0, 8.0, 8.0, 8.0}
				list.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.02)
				list.style.border_color = sh.theme.hairline_color
				list.style.border_width = 1.0
				ui_push_parent(&sh.ui, list)

				for ch, ci in choices {
					if ci > 0 {
						_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_chdiv_%d", pfx, item.id, ci), true, true)
					}
					selected := draft.selected_choice == ch
					row_flags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background}
					if locked do row_flags += {.Disabled}
					row := ui_make_box_f(&sh.ui, row_flags, "##%s_%s_ch_%d", pfx, item.id, ci)
					row.role = .Checkbox
					row.aria.label = ui_frame_string(&sh.ui, ch)
					row.aria.checked = selected
					row.aria.has_checked = true
					row.aria.disabled = locked
					row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
					row.style.min_size = {0, 40.0}
					row.style.direction = .X
					row.style.align = {.Start, .Center}
					row.style.padding = {12.0, 8.0, 12.0, 8.0}
					row.style.gap = 10.0
					row.style.cursor = locked ? .Default : .Pointer

					rsig := ui_signal_from_box(&sh.ui, row)
					if locked {
						row.style.background_color = selected ? color_with_alpha(sh.theme.overlay_tint_color, 0.04) : Color{}
					} else {
						bg_a: f32 = selected ? 0.08 : 0.0
						if !selected do bg_a = max(bg_a, 0.06 * row.hot_t)
						bg_a = max(bg_a, 0.12 * row.active_t)
						row.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, bg_a)
						if rsig.clicked {
							request_draft_set_choice(draft, ch)
							request_draft_set_error(draft, "")
							shell_leave_inbox_answer(sh, store)
							sh.effects.dirty = true
						}
					}

					ui_push_parent(&sh.ui, row)
					rad := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##%s_%s_chrad_%d", pfx, item.id, ci)
					rad.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
					rad.style.border_radius = {8.0, 8.0, 8.0, 8.0}
					if selected {
						rad.style.background_color = locked ? color_lerp(sh.theme.accent_color, sh.theme.surface_color, 0.45) : sh.theme.accent_color
						rad.style.border_color = Color{}
						rad.icon = .Radio_Dot
						rad.icon_size = 9.5
						rad.icon_color = sh.theme.on_accent_color
					} else {
						rad.style.background_color = Color{}
						rad.style.border_color = (!locked && rsig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
						rad.style.border_width = 1.5
					}

					clbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##%s_%s_chlbl_%d", pfx, item.id, ci)
					clbl.text = ui_frame_string(&sh.ui, ch)
					clbl.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
					clbl.style.font = {size_dp = 12.0, weight = selected ? 600 : 400}
					clbl.style.text_color = locked ? color_lerp(sh.theme.text_muted_color, sh.theme.surface_color, 0.50) : sh.theme.text_color
					ui_pop_parent(&sh.ui)
				}
				ui_pop_parent(&sh.ui)
			} else {
				// S6-A A3: Multi-line answer input (min 2 lines = 56dp, max 180dp / 40% short pane, padding 8x10).
				is_focused := !locked && shell_is_inbox_answer_focused(sh, store, item.id)
				pane_h := max(160.0, sh.win_h - sh.titlebar.height_dp - PANE_MARGIN_DP * 2.0)
				max_ed_h := editor_max_height_for_pane(pane_h)
				ed_flags := UI_Box_Flags{.Text_Input, .Clickable, .Focusable, .Scroll_Y, .Clip, .Draw_Background, .Draw_Border}
				if locked do ed_flags += {.Disabled}
				ed := ui_make_box_f(&sh.ui, ed_flags, "##%s_%s_input", pfx, item.id)
				ed.role = .Textbox
				ed.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Question_Placeholder))
				ed.aria.value_text = ui_frame_string(&sh.ui, ime.text_buffer_string(&draft.text))
				ed.aria.disabled = locked
				ed.a11y_focus_req_id = ui_frame_string(&sh.ui, item.id)
				ed.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
				ed.style.min_size = {0, ANSWER_MIN_H_DP}
				ed.style.max_size = {0, max_ed_h}
				ed.style.direction = .Y
				ed.style.padding = {10.0, 8.0, 10.0, 8.0}
				ed.style.border_radius = {6.0, 6.0, 6.0, 6.0}
				ed.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, locked ? 0.03 : 0.05)
				ed.style.border_color = is_focused ? sh.theme.outline_color : sh.theme.hairline_color
				ed.style.border_width = 1.0
				ed.style.cursor = locked ? .Default : .IBeam

				if draft.editor.restore_scroll_y || ed.first_frame_touched == sh.ui.frame_index {
					ed.scroll.y = draft.editor.scroll_y
					ed.scroll_target.y = draft.editor.scroll_y
					draft.editor.restore_scroll_y = false
				}

				ui_push_parent(&sh.ui, ed)
				ed_sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##%s_%s_input_sp", pfx, item.id)
				ed_sp.style.size = {ui_px(1.0, 1.0), ui_px(EDITOR_LINE_H_DP * 2.0, 1.0)}
				ui_pop_parent(&sh.ui)

				esig := ui_signal_from_box(&sh.ui, ed)
				if !locked && esig.pressed && sh.ui.mouse_pressed[1] {
					shell_handle_editor_press(sh, store, &draft.editor, &draft.text, ed, is_composer = false, answer_req_id = item.id)
					is_focused = shell_is_inbox_answer_focused(sh, store, item.id)
				}
				if is_focused {
					sh.ui.focus_key = ed.key
				}

				draft.editor.draw_data = Multiline_Editor_Draw_Data{
					state       = &draft.editor,
					buf         = &draft.text,
					comp        = is_focused ? &sh.ime_comp : nil,
					theme       = &sh.theme,
					placeholder = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Question_Placeholder)),
					font_size   = EDITOR_FONT_SIZE_DP,
					focused     = is_focused,
					caret_out   = is_focused ? &sh.live_caret : nil,
				}
				ed.measure_height = ui_multiline_editor_measure_height
				ed.measure_user = &draft.editor.draw_data
				ed.custom_draw = ui_multiline_editor_custom_draw
				ed.custom_user = &draft.editor.draw_data
				draft.editor.last_box = ed
			}
		}

		_, can_submit, too_long := request_draft_effective_answer(item, draft)

		// Inline status / validation / error messages
		if sub_state == .Disconnected {
			build_request_inline_notice(sh, fmt.tprintf("##%s_%s_unconf", pfx, item.id), shell_tr(sh, .Inbox_Question_Unconfirmed), sh.theme.status_yellow)
		} else if too_long {
			build_request_inline_notice(sh, fmt.tprintf("##%s_%s_toolong", pfx, item.id), shell_tr(sh, .Inbox_Question_Too_Long), sh.theme.status_red)
		} else if draft != nil && len(draft.error_msg) > 0 {
			build_request_inline_notice(sh, fmt.tprintf("##%s_%s_err", pfx, item.id), draft.error_msg, sh.theme.status_red)
		}

		if scope == .Inbox_Detail {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_act_div", pfx, item.id), true, true)
		}

		// Action row with mutual exclusion between 5s delayed decline and answer submission
		acts := ui_make_box_f(&sh.ui, {}, "##%s_%s_acts", pfx, item.id)
		acts.style.size = {ui_pct(1.0, 0.0), ui_px(36.0)}
		acts.style.direction = .X
		acts.style.align = {.End, .Center}
		acts.style.gap = 8.0
		ui_push_parent(&sh.ui, acts)

		item_reject_a11y := scope == .Inbox_Detail ? shell_a11y_id_for_inbox_reject(sh, item.id) : 0

		if dec_state == .Pending {
			usig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_undo", pfx, item.id), shell_tr(sh, .Common_Undo), .Undo, .Secondary, .Large)
			if usig.clicked {
				shell_undo_inbox_decline(sh)
			}
		} else if dec_state == .Sending {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_declining", pfx, item.id), shell_tr(sh, .Inbox_Declining), .Accent)
		} else if is_submitting {
			_ = ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_decline", pfx, item.id), shell_tr(sh, .Common_Decline), .None, .Ghost, .Large, false, {.Disabled}, item_reject_a11y)
			_ = ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_submit", pfx, item.id), shell_tr(sh, .Inbox_Question_Submitting), .Clock, .Primary, .Large, false, {.Disabled})
		} else if sub_state == .Disconnected {
			_ = ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_decline", pfx, item.id), shell_tr(sh, .Common_Decline), .None, .Ghost, .Large, false, {.Disabled}, item_reject_a11y)
			_ = ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_submit", pfx, item.id), shell_tr(sh, .Common_Submit), .None, .Primary, .Large, false, {.Disabled})
		} else {
			if dec_state == .Not_Sent {
				rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_retry_dec", pfx, item.id), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Large, false, {}, item_reject_a11y)
				if rsig.clicked {
					shell_retry_inbox_decline(sh, store)
				}
			} else {
				dsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_decline", pfx, item.id), shell_tr(sh, .Common_Decline), .None, .Ghost, .Large, false, {}, item_reject_a11y)
				dsig.box.style.text_color = sh.theme.text_color
				if dsig.clicked {
					shell_start_inbox_decline(sh, store, item.id)
				}
			}

			if is_exact_q {
				sub_disabled := !can_submit || !store.connected || !store.hello_valid || shell_is_inbox_answer_composing(sh, store, item.id)
				ssig := ui_button(
					&sh.ui,
					&sh.theme,
					fmt.tprintf("##%s_%s_submit", pfx, item.id),
					shell_tr(sh, .Common_Submit),
					.None,
					.Primary,
					.Large,
					false,
					sub_disabled ? {.Disabled} : {},
				)
				if !sub_disabled && ssig.clicked {
					shell_submit_inbox_answer(sh, store, item.id)
				}
			} else {
				csig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##%s_%s_classic", pfx, item.id), shell_tr(sh, .Classic_Handle), .Globe, .Primary, .Large)
				if csig.clicked {
					open_in_classic(sh, store, proto.route_inbox_request(item.id))
					sh.effects.dirty = true
				}
			}
		}
		ui_pop_parent(&sh.ui) // acts
	}

	if scope == .Chat_Inline {
		ui_pop_parent(&sh.ui) // card
	}
}

@(private)
request_status_label_and_tone :: proc(
	sh: ^Shell,
	is_question: bool,
	dec_state: Inbox_Decline_State,
	sub_state: Request_Submit_State,
) -> (label: string, tone: Pill_Tone) {
	if sub_state == .Sending || sub_state == .Accepted {
		return shell_tr(sh, .Inbox_Question_Submitting), .Accent
	}
	if sub_state == .Disconnected {
		return shell_tr(sh, .Inbox_Status_Unconfirmed), .Yellow
	}
	switch dec_state {
	case .None:
		return is_question ? shell_tr(sh, .Inbox_Status_Waiting_Answer) : shell_tr(sh, .Inbox_Status_Waiting_Approval), .Yellow
	case .Pending:
		return shell_tr(sh, .Inbox_Decline_Pending), .Accent
	case .Sending:
		return shell_tr(sh, .Inbox_Declining), .Accent
	case .Not_Sent:
		return shell_tr(sh, .Inbox_Not_Sent), .Red
	}
	return "", .Neutral
}

@(private)
build_request_status_pill :: proc(
	sh: ^Shell,
	pfx, item_id: string,
	is_question: bool,
	dec_state: Inbox_Decline_State,
	sub_state: Request_Submit_State,
) {
	pid := fmt.tprintf("##%s_%s_pstat", pfx, item_id)
	lbl, tone := request_status_label_and_tone(sh, is_question, dec_state, sub_state)
	_ = ui_pill_badge(&sh.ui, &sh.theme, pid, lbl, tone)
}

@(private)
build_request_inline_status_text :: proc(
	sh: ^Shell,
	pfx, item_id: string,
	is_question: bool,
	dec_state: Inbox_Decline_State,
	sub_state: Request_Submit_State,
) {
	lbl, _ := request_status_label_and_tone(sh, is_question, dec_state, sub_state)
	st := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##%s_%s_pstat", pfx, item_id)
	st.text = ui_frame_string(&sh.ui, lbl)
	st.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
	st.style.font = {size_dp = 11.0}
	st.style.text_color = sh.theme.text_muted_color
	st.style.text_align = .Center_Right
}

@(private)
build_request_inline_notice :: proc(sh: ^Shell, id, msg: string, tone_color: Color) {
	row := ui_make_box_s(&sh.ui, id, {.Draw_Background, .Draw_Border})
	row.role = .Status
	row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.padding = {10.0, 6.0, 10.0, 6.0}
	row.style.gap = 7.0
	row.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	row.style.background_color = color_with_alpha(tone_color, 0.10)
	row.style.border_color = color_with_alpha(tone_color, 0.30)
	row.style.border_width = 1.0
	ui_push_parent(&sh.ui, row)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s_ic", id)
	ic.icon = .Alert_Circle
	ic.icon_size = 13.0
	ic.icon_color = tone_color
	ic.style.size = {ui_px(14.0), ui_px(14.0)}

	txt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_txt", id)
	txt.text = ui_frame_string(&sh.ui, msg)
	txt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	txt.style.font = {size_dp = 11.0}
	txt.style.text_color = tone_color
	ui_pop_parent(&sh.ui)
}

// Compact settled request card rendered inline in Chat (`SettledRequest.dc.html`, B6).
build_settled_request_card :: proc(sh: ^Shell, item: proto.Inbox_History_Item) {
	kind_lbl, kind_ic, is_question := inbox_kind_info(sh, item.kind)
	status_lbl, status_tone := inbox_history_status_info(sh, item, is_question)
	outcome_line := inbox_history_outcome_line(sh, item, is_question)

	card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##chat_sr_%s", item.id)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 10.0, 12.0, 10.0}
	card.style.gap = 4.0
	card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.02)
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	hdr := ui_make_box_f(&sh.ui, {}, "##chat_sr_%s_hdr", item.id)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.gap = 7.0
	ui_push_parent(&sh.ui, hdr)

	hic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chat_sr_%s_ic", item.id)
	hic.icon = kind_ic
	hic.icon_size = 13.5
	hic.icon_color = sh.theme.text_muted_color
	hic.style.size = {ui_px(14.0), ui_px(14.0)}

	hk := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chat_sr_%s_k", item.id)
	hk.text = ui_frame_string(&sh.ui, kind_lbl)
	hk.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
	hk.style.font = {size_dp = 11.0, weight = 600}
	hk.style.text_color = sh.theme.text_muted_color

	if len(item.asker) > 0 {
		hsep := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chat_sr_%s_sep", item.id)
		hsep.text = ui_frame_string(&sh.ui, "·")
		hsep.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		hsep.style.font = {size_dp = 11.0}
		hsep.style.text_color = sh.theme.text_muted_color

		ha := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chat_sr_%s_ask", item.id)
		ha.text = ui_frame_string(&sh.ui, item.asker)
		ha.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		ha.style.font = {size_dp = 11.0}
		ha.style.text_color = sh.theme.text_muted_color
	} else {
		hsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chat_sr_%s_sp", item.id)
		hsp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}
	}

	if len(status_lbl) > 0 {
		pill := ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##chat_sr_%s_stat", item.id), status_lbl, status_tone)
		pill.role = .Status
		pill.aria.label = ui_frame_string(&sh.ui, status_lbl)
	}
	ui_pop_parent(&sh.ui) // hdr

	if len(item.title) > 0 {
		ttl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##chat_sr_%s_ttl", item.id)
		ttl.text = ui_frame_string(&sh.ui, item.title)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = 12.0}
		ttl.style.text_color = sh.theme.text_color
	}

	if len(outcome_line) > 0 {
		out := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##chat_sr_%s_out", item.id)
		out.role = .Status
		out.text = ui_frame_string(&sh.ui, outcome_line)
		out.aria.label = ui_frame_string(&sh.ui, outcome_line)
		out.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		out.style.font = {size_dp = 11.0}
		out.style.text_color = sh.theme.text_muted_color
	}

	ui_pop_parent(&sh.ui) // card
}
