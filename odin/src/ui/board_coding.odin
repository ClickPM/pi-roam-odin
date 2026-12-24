package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Board 1: Coding Session Multi-Pane Workspace Views
// - Chat / Transcript Pane: real transcript entries with Copy (clipboard), Quote (into Composer),
//   collapsible Thinking & Tool cards, Share (opens session in Classic), and flagship Composer
//   with native CJK IME, Stop, and Send Mode dropdown.
// - ChangesPane, FilesPane, TerminalsPane: store-reading renderers preserved for S2; when store
//   has no subscribed data yet, display honest Classic Mode fallback cards with Appendix B routes.
// - Summary & Session Settings Panes: Classic Mode fallback cards.

build_chat_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// Scrollable Transcript Stream (`max 760dp` centered column)
	_ = ui_scroll_begin(&sh.ui, "##transcript_scroll", {20.0, 14.0, 20.0, 10.0}, 10.0)

	col := ui_make_box_s(&sh.ui, "##transcript_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {760.0, 0}
	col.style.align_self = {.Center, .None}
	col.style.direction = .Y
	col.style.gap = 12.0
	ui_push_parent(&sh.ui, col)

	tr_status := proto.store_topic_status(store, .Transcript_Entries)
	tr_error := proto.store_topic_error(store, .Transcript_Entries)

	if len(store.transcript_entries) == 0 {
		hero_box := ui_make_box_s(&sh.ui, "##start_hero", {})
		hero_box.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		hero_box.style.direction = .Y
		hero_box.style.align = {.Center, .Start}
		hero_box.style.padding = {16.0, 48.0, 16.0, 24.0}
		hero_box.style.gap = 10.0
		ui_push_parent(&sh.ui, hero_box)

		if tr_status == .Failed {
			hic := ui_make_box_s(&sh.ui, "##hero_ic_err", {.Draw_Background, .Draw_Border, .No_Touchy})
			hic.icon = .Alert_Circle
			hic.icon_size = 20.0
			hic.icon_color = sh.theme.status_red
			hic.style.size = {ui_px(42.0), ui_px(42.0)}
			hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
			hic.style.background_color = color_with_alpha(sh.theme.status_red, 0.14)
			hic.style.border_color = color_with_alpha(sh.theme.status_red, 0.35)

			ht := ui_make_box_s(&sh.ui, "##hero_err_title", {.Draw_Text, .No_Touchy})
			ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Load_Failed))
			ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
			ht.style.font = {size_dp = 15.0, weight = 600}
			ht.style.text_color = sh.theme.text_color
			ht.style.text_align = .Center

			if len(tr_error) > 0 {
				hs := ui_make_box_s(&sh.ui, "##hero_err_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
				hs.text = ui_frame_string(&sh.ui, tr_error)
				hs.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
				hs.style.font = {size_dp = 11.5}
				hs.style.text_color = sh.theme.text_muted_color
				hs.style.text_align = .Center
			}

			if len(store.active_session_id) > 0 {
				rsig := ui_button(&sh.ui, &sh.theme, "##chat_retry_sub", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Default)
				if rsig.clicked {
					if !store.connected || !store.hello_valid {
						shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
					} else {
						shell_request_topic_retry(sh, .Transcript_Entries)
					}
					sh.effects.dirty = true
				}
			}
		} else if !store.connected || !store.hello_valid {
			hic := ui_make_box_s(&sh.ui, "##hero_ic_off", {.Draw_Background, .Draw_Border, .No_Touchy})
			hic.icon = .Alert_Circle
			hic.icon_size = 20.0
			hic.icon_color = sh.theme.text_muted_color
			hic.style.size = {ui_px(42.0), ui_px(42.0)}
			hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
			hic.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08)
			hic.style.border_color = sh.theme.hairline_color

			ht := ui_make_box_s(&sh.ui, "##hero_off_title", {.Draw_Text, .No_Touchy})
			ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Status_Not_Connected))
			ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
			ht.style.font = {size_dp = 15.0, weight = 600}
			ht.style.text_color = sh.theme.text_color
			ht.style.text_align = .Center

			hs := ui_make_box_s(&sh.ui, "##hero_off_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
			hs.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Waiting_Connection))
			hs.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			hs.style.font = {size_dp = 12.0}
			hs.style.text_color = sh.theme.text_muted_color
			hs.style.text_align = .Center
		} else if len(store.active_session_id) > 0 && tr_status != .Ready {
			hic := ui_make_box_s(&sh.ui, "##hero_ic_load", {.Draw_Background, .Draw_Border, .No_Touchy})
			hic.icon = .Clock
			hic.icon_size = 20.0
			hic.icon_color = sh.theme.accent_color
			hic.style.size = {ui_px(42.0), ui_px(42.0)}
			hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
			hic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.12)
			hic.style.border_color = color_with_alpha(sh.theme.accent_color, 0.30)

			ht := ui_make_box_s(&sh.ui, "##hero_load_title", {.Draw_Text, .No_Touchy})
			ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Loading))
			ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
			ht.style.font = {size_dp = 14.0, weight = 600}
			ht.style.text_color = sh.theme.text_muted_color
			ht.style.text_align = .Center
		} else {
			hic := ui_make_box_s(&sh.ui, "##hero_ic", {.Draw_Background, .Draw_Border, .No_Touchy})
			hic.icon = .Sparkles
			hic.icon_size = 20.0
			hic.icon_color = sh.theme.accent_color
			hic.style.size = {ui_px(42.0), ui_px(42.0)}
			hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
			hic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)
			hic.style.border_color = color_with_alpha(sh.theme.accent_color, 0.35)

			ht := ui_make_box_s(&sh.ui, "##hero_title", {.Draw_Text, .No_Touchy})
			ht.text = ui_frame_string(&sh.ui, len(store.pi_name) > 0 ? store.pi_name : shell_tr(sh, .Window_App_Title))
			ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
			ht.style.font = {size_dp = 17.0, weight = 600}
			ht.style.text_color = sh.theme.text_color
			ht.style.text_align = .Center

			hs := ui_make_box_s(&sh.ui, "##hero_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
			hs.text = ui_frame_string(&sh.ui, shell_tr(sh, .Start_Hero_Empty_Hint))
			hs.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			hs.style.font = {size_dp = 12.0}
			hs.style.text_color = sh.theme.text_muted_color
			hs.style.text_align = .Center
		}
		ui_pop_parent(&sh.ui)
	} else {
		if tr_status == .Failed {
			err_bar := ui_make_box_s(&sh.ui, "##chat_err_banner", {.Draw_Background, .Draw_Border})
			err_bar.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			err_bar.style.direction = .X
			err_bar.style.align = {.Start, .Center}
			err_bar.style.padding = {12.0, 8.0, 10.0, 8.0}
			err_bar.style.gap = 8.0
			err_bar.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			err_bar.style.background_color = color_with_alpha(sh.theme.status_red, 0.10)
			err_bar.style.border_color = color_with_alpha(sh.theme.status_red, 0.30)
			err_bar.style.border_width = 1.0
			ui_push_parent(&sh.ui, err_bar)

			eic := ui_make_box_s(&sh.ui, "##chat_err_ic", {.No_Touchy})
			eic.icon = .Alert_Circle
			eic.icon_size = 14.0
			eic.icon_color = sh.theme.status_red
			eic.style.size = {ui_px(15.0), ui_px(15.0)}

			et := ui_make_box_s(&sh.ui, "##chat_err_txt", {.Draw_Text, .Text_Wrap, .No_Touchy})
			et.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Load_Failed))
			et.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
			et.style.font = {size_dp = 11.5, weight = 600}
			et.style.text_color = sh.theme.text_color

			rsig := ui_button(&sh.ui, &sh.theme, "##chat_retry_sub_inline", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
			if rsig.clicked {
				if !store.connected || !store.hello_valid {
					shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
				} else {
					shell_request_topic_retry(sh, .Transcript_Entries)
				}
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		}
		for entry, idx in store.transcript_entries {
			build_transcript_entry_box(sh, store, entry, idx, now_s)
		}
	}

	ui_pop_parent(&sh.ui) // col
	ui_scroll_end(&sh.ui)

	// Bottom Dock: optional Share action (when a session is active) + Flagship Composer
	dock := ui_make_box_s(&sh.ui, "##composer_dock", {})
	dock.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	dock.style.padding = {14.0, 4.0, 14.0, 8.0}
	dock.style.gap = 6.0
	dock.style.direction = .Y
	dock.style.align = {.Center, .Start}
	ui_push_parent(&sh.ui, dock)

	if len(store.active_session_id) > 0 {
		sub_row := ui_make_box_s(&sh.ui, "##subagents_row", {})
		sub_row.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		sub_row.style.max_size = {760.0, 24.0}
		sub_row.style.direction = .X
		sub_row.style.align = {.Start, .Center}
		sub_row.style.gap = 6.0
		ui_push_parent(&sh.ui, sub_row)

		sp := ui_make_box_s(&sh.ui, "##sub_sp", {.No_Touchy})
		sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

		sh_btn := ui_icon_button(&sh.ui, &sh.theme, "##sub_share", .Users, shell_tr(sh, .Common_Share), 24.0)
		if sh_btn.clicked {
			open_in_classic(sh, store, proto.route_session(store.active_session_id))
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui) // sub_row
	}

	build_composer_widget(sh, store, now_s, is_start = false)
	ui_pop_parent(&sh.ui) // dock
}

build_composer_widget :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, is_start: bool) {
	wrap := ui_make_box_s(&sh.ui, is_start ? "##start_comp_wrap" : "##chat_comp_wrap", {})
	wrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	wrap.style.max_size = {760.0, 0}
	wrap.style.direction = .Y
	wrap.style.gap = 5.0
	ui_push_parent(&sh.ui, wrap)

	has_modal := sh.palette.open || (sh.menu.open && sh.menu.show_search) || store.route_kind == .Settings_Center || store.route_kind == .Account_Modal
	comp_active := sh.composer_focused && !has_modal

	comp_card := ui_make_box_s(&sh.ui, "##composer_card", {.Clickable, .Draw_Background, .Draw_Border})
	comp_card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	comp_card.style.direction = .Y
	comp_card.style.padding = {12.0, 9.0, 9.0, 8.0}
	comp_card.style.gap = 6.0
	comp_card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	comp_card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
	comp_card.style.border_color = comp_active ? sh.theme.outline_color : sh.theme.divider_color
	comp_card.style.border_width = 1.0
	csig := ui_signal_from_box(&sh.ui, comp_card)
	if csig.pressed {
		sh.composer_focused = true
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, comp_card)

	// Editable text input with native CJK IME pre-edit & live caret reporting
	ed := ui_make_box_s(&sh.ui, "##composer_input", {.Text_Input, .Clickable, .Focusable, .Clip})
	ed.role = .Textbox
	ed.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Message_Label))
	ed.aria.value_text = ui_frame_string(&sh.ui, ime.text_buffer_string(&sh.composer))
	ed.a11y_id = a11y.NODE_COMPOSER_INPUT
	ed.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	ed.style.padding = {2.0, 4.0, 2.0, 4.0}
	ed.style.cursor = .IBeam
	esig := ui_signal_from_box(&sh.ui, ed)
	if esig.pressed {
		sh.composer_focused = true
		if !rect_is_empty(ed.rect) {
			local_x := sh.ui.mouse.x - (ed.rect.x0 + ed.style.padding[0]) + sh.composer_scroll_x
			hit_off := ui_text_input_hit_byte_offset(&sh.ui, ime.text_buffer_string(&sh.composer), UI_Font_Spec{size_dp = 12.0}, local_x)
			if sh.ui.mouse_pressed[1] {
				ime.composition_destroy(&sh.ime_comp)
				sh.composer.cursor = hit_off
				sh.composer.anchor = hit_off
			} else if sh.ui.mouse_down[1] {
				sh.composer.cursor = hit_off
			}
			sh.effects.dirty = true
		}
	}
	if comp_active {
		sh.ui.focus_key = ed.key
	}

	placeholder: string
	if is_start {
		start_proj_name := find_project_name(store, current_start_project_id(store))
		placeholder = len(start_proj_name) > 0 ? shell_tr_fmt(sh, .Start_Composer_Placeholder, {{key = "place", value = start_proj_name}}) : shell_tr(sh, .Composer_Placeholder)
	} else if sh.send_mode == .Chat {
		placeholder = shell_tr(sh, .Composer_Placeholder_Chat)
	} else {
		placeholder = shell_tr(sh, .Composer_Placeholder)
	}

	sh.composer_draw = Text_Input_Draw_Data{
		buf         = &sh.composer,
		comp        = has_modal ? nil : &sh.ime_comp,
		theme       = &sh.theme,
		placeholder = ui_frame_string(&sh.ui, placeholder),
		font_size   = 12.0,
		focused     = comp_active,
		caret_out   = has_modal ? nil : &sh.live_caret,
		scroll_x    = &sh.composer_scroll_x,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &sh.composer_draw
	sh.composer_text_rect = ed.rect

	// Composer Action Bar (spacer, Stop when busy, Send / Send Mode split button)
	cbar := ui_make_box_s(&sh.ui, "##composer_bar", {})
	cbar.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	cbar.style.direction = .X
	cbar.style.align = {.Start, .Center}
	cbar.style.gap = 3.0
	ui_push_parent(&sh.ui, cbar)

	sp := ui_make_box_s(&sh.ui, "##comp_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	is_busy := store.transcript_run == .Busy && !is_start
	if is_busy {
		stop_disabled := !store.connected || !store.hello_valid
		stop_flags := stop_disabled ? UI_Box_Flags{.Disabled} : UI_Box_Flags{}
		stop_sig := ui_button(&sh.ui, &sh.theme, "##composer_stop", shell_tr(sh, .Composer_Stop), .Square_Stop, .Ghost, .Default, false, stop_flags, a11y.NODE_BTN_STOP)
		if !stop_disabled && stop_sig.clicked && len(store.active_session_id) > 0 {
			_ = shell_send_write_call(sh, store, Write_Call{kind = .Transcript_Stop, session_id = store.active_session_id})
			sh.effects.dirty = true
		}
	}

	// Primary Send button (with Send Mode dropdown only in active Coding session; `sessions.create` has no `mode` param)
	send_pill := ui_make_box_s(&sh.ui, "##composer_send_pill", {.Draw_Background})
	send_pill.style.size = {ui_children_sum(1.0), ui_px(28.0, 1.0)}
	send_pill.style.direction = .X
	send_pill.style.align = {.Start, .Center}
	send_pill.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	send_pill.style.background_color = sh.theme.accent_color
	ui_push_parent(&sh.ui, send_pill)

	send_lbl := shell_tr(sh, .Composer_Send)
	if !is_start {
		if sh.send_mode == .Chat {
			send_lbl = shell_tr(sh, .Composer_Mode_Chat)
		} else if is_busy {
			send_lbl = send_mode_label(sh, sh.send_mode)
		}
	}
	send_sig := ui_button(&sh.ui, &sh.theme, "##composer_send", send_lbl, .Arrow_Up, .Primary, .Default, false, {}, a11y.NODE_BTN_SEND)
	if send_sig.clicked {
		submit_composer(sh, store, now_s)
		sh.effects.dirty = true
	}

	if !is_start {
		sdiv := ui_make_box_s(&sh.ui, "##send_split_div", {.Draw_Background, .No_Touchy})
		sdiv.style.size = {ui_px(1.0), ui_px(16.0)}
		sdiv.style.background_color = color_with_alpha(sh.theme.on_accent_color, 0.25)

		mbtn := ui_make_box_s(&sh.ui, "##composer_mode_btn", {.Clickable, .Hoverable, .Draw_Background})
		mbtn.style.size = {ui_px(24.0, 1.0), ui_px(28.0, 1.0)}
		mbtn.style.border_radius = {0, 6.0, 6.0, 0}
		mbtn.style.cursor = .Pointer
		mbtn.icon = .Chevron_Down
		mbtn.icon_size = 12.0
		mbtn.icon_color = sh.theme.on_accent_color
		mbtn.icon_rotation = f32(math.PI) * ui_anim_toward(&sh.ui, mbtn, (sh.dropdown.open && sh.dropdown.kind == .Send_Mode) ? 1.0 : 0.0, DROPDOWN_CHEVRON_DURATION_S)
		msig := ui_signal_from_box(&sh.ui, mbtn)
		mbtn.style.background_color = color_with_alpha(sh.theme.on_accent_color, 0.14 * mbtn.hot_t)
		if msig.clicked {
			dropdown_open(&sh.dropdown, .Send_Mode, mbtn.rect, sh.win_w, sh.win_h, now_s, "", store, &sh.i18n, sh.send_mode)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // send_pill
	ui_pop_parent(&sh.ui) // cbar
	ui_pop_parent(&sh.ui) // comp_card
	ui_pop_parent(&sh.ui) // wrap
}

@(private)
build_quoted_reply :: proc(text: string, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	iter := text
	for line in strings.split_lines_iterator(&iter) {
		strings.write_string(&b, "> ")
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	strings.write_byte(&b, '\n')
	return strings.to_string(b)
}

@(private)
build_transcript_entry_box :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: proto.Transcript_Entry, idx: int, now_s: f64) {
	switch entry.role {
	case "user":
		wrap := ui_make_box_f(&sh.ui, {}, "##msg_u_wrap_%d", idx)
		wrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		wrap.style.direction = .Y
		wrap.style.align = {.End, .Start}
		wrap.style.gap = 4.0
		ui_push_parent(&sh.ui, wrap)

		u_ts := shell_format_time(sh, entry.created_at_ms)
		if len(u_ts) > 0 {
			who := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_u_who_%d", idx)
			who.text = ui_frame_string(&sh.ui, u_ts)
			who.style.size = {ui_text_sz(0, 1.0), ui_px(14.0)}
			who.style.font = {size_dp = 9.5}
			who.style.text_color = sh.theme.text_muted_color
		}

		bub := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap}, "##msg_u_%d", idx)
		bub.text = ui_frame_string(&sh.ui, entry.text)
		bub.role = .Paragraph
		bub.style.size = {ui_pct(0.82, 0.0), ui_text_sz(0, 1.0)}
		bub.style.padding = {12.0, 8.0, 12.0, 8.0}
		bub.style.border_radius = {8.0, 8.0, 8.0, 8.0}
		bub.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, sh.theme.is_dark ? 0.08 : 0.06)
		bub.style.border_color = sh.theme.hairline_color
		bub.style.border_width = 1.0
		bub.style.font = {size_dp = 12.0}
		bub.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)

	case "tool":
		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##msg_t_%d", idx)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)

		thdr := ui_make_box_f(&sh.ui, {}, "##msg_th_%d", idx)
		thdr.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		thdr.style.direction = .X
		thdr.style.align = {.Start, .Center}
		thdr.style.padding = {10.0, 0, 10.0, 0}
		thdr.style.gap = 8.0
		ui_push_parent(&sh.ui, thdr)

		tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_tic_%d", idx)
		tic.icon = .Terminal
		tic.icon_size = 13.0
		tic.icon_color = sh.theme.text_muted_color
		tic.style.size = {ui_px(14.0), ui_px(14.0)}

		tn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##msg_tn_%d", idx)
		tn.text = ui_frame_string(&sh.ui, len(entry.tool_name) > 0 ? entry.tool_name : shell_tr(sh, .Common_Details))
		tn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		tn.style.font = {size_dp = 11.0, is_mono = true}
		tn.style.text_color = sh.theme.text_color

		if len(entry.tool_status) > 0 {
			st_lbl := ""
			st_tone := Pill_Tone.Neutral
			switch entry.tool_status {
			case "running":
				st_lbl = shell_tr(sh, .Transcript_Step_Running)
				st_tone = .Accent
			case "done", "ok":
				st_lbl = shell_tr(sh, .Common_Done)
				st_tone = .Green
			case "error", "failed":
				st_lbl = shell_tr(sh, .Transcript_Status_Failed)
				st_tone = .Red
			}
			if len(st_lbl) > 0 {
				_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##msg_ts_%d", idx), st_lbl, st_tone)
			}
		}
		ui_pop_parent(&sh.ui) // thdr

		if len(entry.text) > 0 {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##msg_td_%d", idx), true, true)
			tb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_tb_%d", idx)
			tb.text = ui_frame_string(&sh.ui, entry.text)
			tb.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			tb.style.padding = {12.0, 6.0, 12.0, 6.0}
			tb.style.font = {size_dp = 11.0, is_mono = true}
			tb.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui)

	case:
		grp := ui_make_box_f(&sh.ui, {}, "##msg_a_%d", idx)
		grp.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		grp.style.direction = .Y
		grp.style.gap = 6.0
		ui_push_parent(&sh.ui, grp)

		if len(entry.thinking) > 0 {
			th_hdr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##msg_thk_hdr_%d", idx)
			th_hdr.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
			th_hdr.style.direction = .X
			th_hdr.style.align = {.Start, .Center}
			th_hdr.style.gap = 5.0
			th_hdr.style.cursor = .Pointer
			tsig := ui_signal_from_box(&sh.ui, th_hdr)
			if tsig.clicked {
				sh.thinking_expanded = !sh.thinking_expanded
				sh.effects.dirty = true
			}
			ui_push_parent(&sh.ui, th_hdr)
			chev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_thk_c_%d", idx)
			chev.icon = sh.thinking_expanded ? .Chevron_Down : .Chevron_Right
			chev.icon_size = 12.0
			chev.icon_color = sh.theme.text_muted_color
			chev.style.size = {ui_px(13.0), ui_px(13.0)}
			tl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_thk_l_%d", idx)
			tl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Thought))
			tl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			tl.style.font = {size_dp = 10.5}
			tl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, th_hdr.hot_t)
			ui_pop_parent(&sh.ui)

			if sh.thinking_expanded {
				th_row := ui_make_box_f(&sh.ui, {}, "##msg_thk_row_%d", idx)
				th_row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
				th_row.style.direction = .X
				th_row.style.padding = {6.0, 0, 0, 2.0}
				th_row.style.gap = 10.0
				ui_push_parent(&sh.ui, th_row)

				bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##msg_thk_bar_%d", idx)
				bar.style.size = {ui_px(2.0), ui_pct(1.0, 0.0)}
				bar.style.border_radius = {1.0, 1.0, 1.0, 1.0}
				bar.style.background_color = color_with_alpha(sh.theme.accent_color, 0.50)

				th_txt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_thk_txt_%d", idx)
				th_txt.text = ui_frame_string(&sh.ui, entry.thinking)
				th_txt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
				th_txt.style.font = {size_dp = 10.5}
				th_txt.style.text_color = sh.theme.text_muted_color
				ui_pop_parent(&sh.ui)
			}
		}

		if len(entry.text) > 0 {
			body := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_a_txt_%d", idx)
			body.text = ui_frame_string(&sh.ui, entry.text)
			body.role = .Paragraph
			body.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			body.style.font = {size_dp = 12.0}
			body.style.text_color = sh.theme.foreground

			// Footer actions: Copy to clipboard, Quote into Composer, real timestamp
			ft := ui_make_box_f(&sh.ui, {}, "##msg_a_ft_%d", idx)
			ft.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
			ft.style.direction = .X
			ft.style.align = {.Start, .Center}
			ft.style.gap = 4.0
			ui_push_parent(&sh.ui, ft)

			cp_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_cp_%d", idx), .Copy, shell_tr(sh, .Common_Copy), 20.0)
			if cp_sig.clicked {
				if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
				sh.effects.clipboard_set = strings.clone(entry.text)
				shell_show_toast(sh, shell_tr(sh, .Common_Copied), now_s)
				sh.effects.dirty = true
			}

			qt_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_qt_%d", idx), .Quote, shell_tr(sh, .Common_Quote), 20.0)
			if qt_sig.clicked {
				shell_sync_composer_draft(sh, store)
				quoted := build_quoted_reply(entry.text)
				cur_txt := ime.text_buffer_string(&sh.composer)
				lo, _ := ime.text_buffer_selection_range(&sh.composer)
				to_insert := quoted
				if lo > 0 && cur_txt[lo - 1] != '\n' {
					to_insert = strings.concatenate({"\n", quoted}, context.temp_allocator)
				}
				sh.composer_focused = true
				shell_insert_text(sh, store, to_insert)
				sh.effects.dirty = true
			}

			a_ts := shell_format_time(sh, entry.created_at_ms)
			if len(a_ts) > 0 {
				st := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_st_%d", idx)
				st.text = ui_frame_string(&sh.ui, a_ts)
				st.style.size = {ui_text_sz(4.0, 1.0), ui_px(18.0)}
				st.style.font = {size_dp = 9.5}
				st.style.text_color = sh.theme.text_muted_color
			}
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui)
	}
}

// ============================================================================
// ChangesPane (Store-reading renderer for S2; Classic fallback until subscribed)
// ============================================================================

build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	if len(store.git_changed_files) == 0 && len(store.git_hunks) == 0 {
		target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.vcs.changes") : proto.route_home()
		build_classic_fallback_card(
			sh,
			store,
			fmt.tprintf("##fb_changes_%d", pane_idx),
			shell_tr(sh, .Changes_Title),
			shell_tr(sh, .Classic_Fallback_Body),
			target,
		)
		return
	}

	// 1. Branch & Diff Mode Header (`36dp`)
	hdr := ui_make_box_f(&sh.ui, {}, "##diff_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 10.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	bic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_bic_%d", pane_idx)
	bic.icon = .Git_Branch
	bic.icon_size = 13.5
	bic.icon_color = sh.theme.accent_color
	bic.style.size = {ui_px(14.0), ui_px(14.0)}

	if len(store.git_branch) > 0 {
		br_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_br_%d", pane_idx)
		br_lbl.text = ui_frame_string(&sh.ui, store.git_branch)
		br_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
		br_lbl.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
		br_lbl.style.text_color = sh.theme.text_color
	}

	if len(store.git_base_branch) > 0 {
		to_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_to_%d", pane_idx)
		to_lbl.text = ui_frame_string(&sh.ui, fmt.tprintf("→ %s", store.git_base_branch))
		to_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
		to_lbl.style.font = {size_dp = 11.0, is_mono = true}
		to_lbl.style.text_color = sh.theme.text_muted_color
	}

	sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_sp_%d", pane_idx)
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// Unified / Split segmented toggle
	seg := ui_make_box_f(&sh.ui, {.Draw_Background}, "##diff_seg_%d", pane_idx)
	seg.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	seg.style.direction = .X
	seg.style.align = {.Start, .Center}
	seg.style.padding = {2.0, 2.0, 2.0, 2.0}
	seg.style.gap = 2.0
	seg.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	seg.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	ui_push_parent(&sh.ui, seg)
	mode_keys := [2]I18n_Key{.Changes_Layout_Unified, .Changes_Layout_Split}
	for mk, si in mode_keys {
		on := (si == 1) == sh.diff_split_mode
		bflags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Text}
		if on && !sh.theme.is_dark do bflags += {.Draw_Border}
		b := ui_make_box_f(&sh.ui, bflags, "##diff_m_%d_%d", pane_idx, si)
		b.text = ui_frame_string(&sh.ui, shell_tr(sh, mk))
		b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		b.style.padding = {8.0, 0, 8.0, 0}
		b.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		b.style.font = {size_dp = 10.0, weight = on ? 600 : 400}
		b.style.text_align = .Center
		b.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, b)
		if on {
			b.style.background_color = sh.theme.is_dark ? color_with_alpha(sh.theme.overlay_tint_color, 0.14) : Color{1.0, 1.0, 1.0, 1.0}
			b.style.border_color = sh.theme.hairline_color
			b.style.border_width = 1.0
		} else {
			b.style.background_color = Color{}
		}
		b.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.diff_split_mode = si == 1
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div1_%d", pane_idx), true, true)

	tot_add := 0
	tot_del := 0
	for cf in store.git_changed_files {
		tot_add += cf.additions
		tot_del += cf.deletions
	}

	// 2. Stats Sub-bar (`32dp`)
	sub := ui_make_box_f(&sh.ui, {}, "##diff_sub_%d", pane_idx)
	sub.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	sub.style.direction = .X
	sub.style.align = {.Start, .Center}
	sub.style.padding = {12.0, 0, 10.0, 0}
	sub.style.gap = 8.0
	ui_push_parent(&sh.ui, sub)

	if len(store.git_commits) > 0 {
		cic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_cic_%d", pane_idx)
		cic.icon = .Git_Commit
		cic.icon_size = 13.0
		cic.icon_color = sh.theme.text_muted_color
		cic.style.size = {ui_px(14.0), ui_px(14.0)}

		cl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_cl_%d", pane_idx)
		cl.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Commits_Count_One, .Changes_Commits_Count_Other, len(store.git_commits)))
		cl.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		cl.style.font = {size_dp = 10.5}
		cl.style.text_color = sh.theme.text_muted_color
	}

	sp2 := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_sp2_%d", pane_idx)
	sp2.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	fc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_fc_%d", pane_idx)
	fc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Count_One, .Changes_Files_Count_Other, len(store.git_changed_files)))
	fc.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	fc.style.font = {size_dp = 10.5}
	fc.style.text_color = sh.theme.text_muted_color

	add_b := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_add_tot_%d", pane_idx)
	add_b.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", tot_add))
	add_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	add_b.style.font = {size_dp = 10.5, is_mono = true, weight = 600}
	add_b.style.text_color = sh.theme.status_green

	del_b := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_del_tot_%d", pane_idx)
	del_b.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", tot_del))
	del_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	del_b.style.font = {size_dp = 10.5, is_mono = true, weight = 600}
	del_b.style.text_color = sh.theme.status_red
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div2_%d", pane_idx), true, true)

	// 3. Scrollable Changed File List + Real Diff Hunks
	_ = ui_scroll_begin(&sh.ui, fmt.tprintf("##diff_scroll_%d", pane_idx), {0, 0, 0, 12.0}, 0)

	if len(store.git_changed_files) > 0 {
		flist := ui_make_box_f(&sh.ui, {}, "##diff_flist_%d", pane_idx)
		flist.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		flist.style.direction = .Y
		flist.style.padding = {8.0, 4.0, 8.0, 6.0}
		flist.style.gap = 1.0
		ui_push_parent(&sh.ui, flist)

		for cf, fi in store.git_changed_files {
			is_new := cf.status == "A" || cf.status == "added" || cf.status == "??"
			fr := ui_make_box_f(&sh.ui, {.Hoverable, .Draw_Background}, "##df_row_%d_%d", pane_idx, fi)
			fr.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
			fr.style.direction = .X
			fr.style.align = {.Start, .Center}
			fr.style.padding = {8.0, 0, 8.0, 0}
			fr.style.gap = 7.0
			fr.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			fs := ui_signal_from_box(&sh.ui, fr)
			fr.style.background_color = fs.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{}
			ui_push_parent(&sh.ui, fr)
			fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_ic_%d_%d", pane_idx, fi)
			fic.icon = .File_Code
			fic.icon_size = 13.0
			fic.icon_color = sh.theme.text_muted_color
			fic.style.size = {ui_px(14.0), ui_px(14.0)}
			fp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_p_%d_%d", pane_idx, fi)
			fp.text = ui_frame_string(&sh.ui, cf.path)
			fp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fp.style.font = {size_dp = 11.0, is_mono = true}
			fp.style.text_color = sh.theme.text_color
			if is_new {
				_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##df_new_%d_%d", pane_idx, fi), shell_tr(sh, .Changes_Status_Added), .Green)
			}
			fa := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_a_%d_%d", pane_idx, fi)
			fa.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", cf.additions))
			fa.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			fa.style.font = {size_dp = 10.0, is_mono = true}
			fa.style.text_color = sh.theme.status_green
			if cf.deletions > 0 {
				fd := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_d_%d_%d", pane_idx, fi)
				fd.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", cf.deletions))
				fd.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				fd.style.font = {size_dp = 10.0, is_mono = true}
				fd.style.text_color = sh.theme.status_red
			}
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui) // flist
	}

	if len(store.git_hunks) > 0 {
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div3_%d", pane_idx), true, true)
		if len(store.git_diff_path) > 0 {
			fh := ui_make_box_f(&sh.ui, {.Draw_Background}, "##diff_fh0_%d", pane_idx)
			fh.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
			fh.style.direction = .X
			fh.style.align = {.Start, .Center}
			fh.style.padding = {12.0, 0, 10.0, 0}
			fh.style.gap = 7.0
			fh.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
			ui_push_parent(&sh.ui, fh)
			fn := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_fn0_%d", pane_idx)
			fn.text = ui_frame_string(&sh.ui, store.git_diff_path)
			fn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fn.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
			fn.style.text_color = sh.theme.text_color
			ui_pop_parent(&sh.ui)
		}

		add_bg := color_with_alpha(sh.theme.status_green, sh.theme.is_dark ? 0.13 : 0.11)
		del_bg := color_with_alpha(sh.theme.status_red, sh.theme.is_dark ? 0.13 : 0.10)

		for hunk, hi in store.git_hunks {
			if len(hunk.header) > 0 {
				hk := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy}, "##diff_hunk_%d_%d", pane_idx, hi)
				hk.text = ui_frame_string(&sh.ui, hunk.header)
				hk.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
				hk.style.padding = {12.0, 0, 10.0, 0}
				hk.style.background_color = color_with_alpha(sh.theme.accent_color, 0.08)
				hk.style.font = {size_dp = 10.5, is_mono = true}
				hk.style.text_color = sh.theme.text_muted_color
			}

			for dl_item, ri in hunk.lines {
				k: u8 = ' '
				if dl_item.kind == "add" || dl_item.kind == "+" do k = '+'
				else if dl_item.kind == "del" || dl_item.kind == "-" do k = '-'

				ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##dln_%d_%d_%d", pane_idx, hi, ri)
				ln.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
				ln.style.min_size = {0, 20.0}
				ln.style.direction = .X
				ln.style.align = {.Start, .Start}
				ln.style.background_color = k == '+' ? add_bg : (k == '-' ? del_bg : Color{})
				ui_push_parent(&sh.ui, ln)

				st := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##dlns_%d_%d_%d", pane_idx, hi, ri)
				st.style.size = {ui_px(2.5), ui_pct(1.0, 0.0)}
				st.style.min_size = {2.5, 20.0}
				st.style.background_color = k == '+' ? sh.theme.status_green : (k == '-' ? sh.theme.status_red : Color{})

				lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlno_%d_%d_%d", pane_idx, hi, ri)
				lo.text = dl_item.old_line > 0 ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.old_line)) : ""
				lo.style.size = {ui_px(32.0), ui_px(20.0)}
				lo.style.padding = {0, 2.0, 6.0, 0}
				lo.style.font = {size_dp = 10.0, is_mono = true}
				lo.style.text_color = sh.theme.line_number_color
				lo.style.text_align = .Top_Right

				lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnn_%d_%d_%d", pane_idx, hi, ri)
				lnew.text = dl_item.new_line > 0 ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.new_line)) : ""
				lnew.style.size = {ui_px(32.0), ui_px(20.0)}
				lnew.style.padding = {0, 2.0, 6.0, 0}
				lnew.style.font = {size_dp = 10.0, is_mono = true}
				lnew.style.text_color = sh.theme.line_number_color
				lnew.style.text_align = .Top_Right

				pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnpm_%d_%d_%d", pane_idx, hi, ri)
				pm.text = k == '+' ? "+" : (k == '-' ? "−" : " ")
				pm.style.size = {ui_px(14.0), ui_px(20.0)}
				pm.style.padding = {0, 2.0, 0, 0}
				pm.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
				pm.style.text_color = k == '+' ? sh.theme.status_green : (k == '-' ? sh.theme.status_red : sh.theme.text_muted_color)
				pm.style.text_align = .Top_Center

				cd := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##dlnc_%d_%d_%d", pane_idx, hi, ri)
				cd.text = ui_frame_string(&sh.ui, dl_item.text)
				cd.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
				cd.style.padding = {0, 2.0, 8.0, 2.0}
				cd.style.font = {size_dp = 11.0, is_mono = true}
				cd.style.text_color = sh.theme.foreground
				ui_pop_parent(&sh.ui)
			}
		}
	}

	ui_scroll_end(&sh.ui)
}

// ============================================================================
// FilesPane (Store-reading renderer for S2; Classic fallback until subscribed)
// ============================================================================

build_files_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	if len(store.files_entries) == 0 && len(store.open_file_content) == 0 {
		target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.files.pane") : proto.route_home()
		build_classic_fallback_card(
			sh,
			store,
			fmt.tprintf("##fb_files_%d", pane_idx),
			shell_tr(sh, .Files_Title),
			shell_tr(sh, .Classic_Fallback_Body),
			target,
		)
		return
	}

	// Breadcrumb Bar (`36dp`)
	if len(store.files_path) > 0 {
		hdr := ui_make_box_f(&sh.ui, {}, "##files_hdr_%d", pane_idx)
		hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
		hdr.style.direction = .X
		hdr.style.align = {.Start, .Center}
		hdr.style.padding = {12.0, 0, 10.0, 0}
		hdr.style.gap = 6.0
		ui_push_parent(&sh.ui, hdr)

		fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_hic_%d", pane_idx)
		fic.icon = .Folder_Open
		fic.icon_size = 14.0
		fic.icon_color = sh.theme.accent_color
		fic.style.size = {ui_px(15.0), ui_px(15.0)}

		bc := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_bc_%d", pane_idx)
		bc.text = ui_frame_string(&sh.ui, store.files_path)
		bc.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		bc.style.font = {size_dp = 11.0}
		bc.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##files_div_%d", pane_idx), true, true)
	}

	body := ui_make_box_f(&sh.ui, {}, "##files_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left File Tree from `store.files_entries`
	tree := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_tree_%d", pane_idx)
	tree.style.size = {ui_px(192.0, 1.0), ui_pct(1.0, 0.0)}
	tree.style.direction = .Y
	tree.style.padding = {6.0, 6.0, 6.0, 6.0}
	tree.style.gap = 1.0
	ui_push_parent(&sh.ui, tree)

	for fe, ni in store.files_entries {
		is_dir := fe.kind == "dir" || fe.kind == "directory"
		is_sel := !is_dir && (sh.selected_file_name == fe.name || store.open_file_path == fe.path)
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_nd_%d_%d", pane_idx, ni)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(25.0, 1.0)}
		r.style.direction = .X
		r.style.align = {.Start, .Center}
		r.style.padding = {6.0, 0, 6.0, 0}
		r.style.gap = 5.0
		r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		r.style.cursor = .Pointer
		sig := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.06 * r.hot_t)
		if sig.clicked && !is_dir {
			sh.selected_file_name = fe.name
			sh.effects.dirty = true
		}

		ui_push_parent(&sh.ui, r)
		ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ic_%d_%d", pane_idx, ni)
		ic.icon = is_dir ? .Folder : (strings.has_suffix(fe.name, ".md") ? .File_Text : .File_Code)
		ic.icon_size = 13.0
		ic.icon_color = is_sel ? sh.theme.accent_color : sh.theme.text_muted_color
		ic.style.size = {ui_px(14.0), ui_px(14.0)}

		lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_lb_%d_%d", pane_idx, ni)
		lb.text = ui_frame_string(&sh.ui, fe.name)
		lb.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		lb.style.font = {size_dp = 11.0, weight = is_sel ? 600 : 400}
		lb.style.text_color = (is_sel || sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // tree

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##files_vdiv_%d", pane_idx), false, true)

	// Right Code Viewer from `store.open_file_content`
	viewer := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_viewer_%d", pane_idx)
	viewer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	viewer.style.direction = .Y
	viewer.style.padding = {0, 6.0, 0, 12.0}
	ui_push_parent(&sh.ui, viewer)

	if len(store.open_file_path) > 0 || len(store.open_file_language) > 0 {
		fbar := ui_make_box_f(&sh.ui, {}, "##files_fbar_%d", pane_idx)
		fbar.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
		fbar.style.direction = .X
		fbar.style.align = {.Start, .Center}
		fbar.style.padding = {12.0, 0, 12.0, 0}
		fbar.style.gap = 8.0
		ui_push_parent(&sh.ui, fbar)
		if len(store.open_file_path) > 0 {
			fn_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_cur_name_%d", pane_idx)
			fn_lbl.text = ui_frame_string(&sh.ui, store.open_file_path)
			fn_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
			fn_lbl.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
			fn_lbl.style.text_color = sh.theme.text_color
		}
		if len(store.open_file_language) > 0 {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##files_lang_%d", pane_idx), store.open_file_language, .Neutral)
		}
		ui_pop_parent(&sh.ui)
	}

	if len(store.open_file_content) > 0 {
		iter := store.open_file_content
		ln_no := 1
		for line in strings.split_lines_iterator(&iter) {
			build_code_line(&sh.ui, &sh.theme, pane_idx, ln_no, line)
			ln_no += 1
		}
	}

	ui_pop_parent(&sh.ui) // viewer
	ui_pop_parent(&sh.ui) // body
}

@(private)
build_code_line :: proc(ctx: ^UI_Context, theme: ^Theme, pane_idx, num: int, text: string) {
	row := ui_make_box_f(ctx, {}, "##cln_%d_%d", pane_idx, num)
	row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	row.style.min_size = {0, 20.0}
	row.style.direction = .X
	row.style.align = {.Start, .Start}
	ui_push_parent(ctx, row)

	nbox := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##clnn_%d_%d", pane_idx, num)
	nbox.text = ui_frame_string(ctx, fmt.tprintf("%d", num))
	nbox.style.size = {ui_px(38.0), ui_px(20.0)}
	nbox.style.padding = {0, 2.0, 10.0, 0}
	nbox.style.font = {size_dp = 10.5, is_mono = true}
	nbox.style.text_color = theme.line_number_color
	nbox.style.text_align = .Top_Right

	cbox := ui_make_box_f(ctx, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##clnc_%d_%d", pane_idx, num)
	cbox.text = ui_frame_string(ctx, text)
	cbox.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	cbox.style.padding = {0, 2.0, 12.0, 2.0}
	cbox.style.font = {size_dp = 11.5, is_mono = true}
	trimmed := strings.trim_left_space(text)
	col := theme.foreground
	if strings.has_prefix(trimmed, "//") {
		col = theme.text_muted_color
	} else if strings.has_prefix(trimmed, "package ") || strings.has_prefix(trimmed, "if ") || strings.has_prefix(trimmed, "return ") {
		col = theme.ansi[5].a > 0.1 ? theme.ansi[5] : theme.accent_color
	} else if strings.contains(trimmed, ":: proc") {
		col = theme.accent_color
	}
	cbox.style.text_color = col
	ui_pop_parent(ctx)
}

// ============================================================================
// TerminalsPane (Real terminal list for S2; interactive screen always Classic)
// ============================================================================

build_terminals_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.terminals.pane") : proto.route_home()
	if len(store.terminals) == 0 {
		build_classic_fallback_card(
			sh,
			store,
			fmt.tprintf("##fb_term_%d", pane_idx),
			shell_tr(sh, .Terminals_Title),
			shell_tr(sh, .Classic_Terminal_Screen_Note),
			target,
		)
		return
	}

	body := ui_make_box_f(&sh.ui, {}, "##term_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Interactive terminal screen opens in Classic until S8+ PTY support
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_term_scr_%d", pane_idx),
		shell_tr(sh, .Terminals_Title),
		shell_tr(sh, .Classic_Terminal_Screen_Note),
		target,
	)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##term_vdiv_%d", pane_idx), false, true)

	// Right Terminal List Sidebar (`152dp`) reading real `store.terminals`
	tlist := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##term_list_%d", pane_idx)
	tlist.style.size = {ui_px(152.0, 1.0), ui_pct(1.0, 0.0)}
	tlist.style.direction = .Y
	tlist.style.padding = {6.0, 6.0, 6.0, 6.0}
	tlist.style.gap = 3.0
	ui_push_parent(&sh.ui, tlist)

	for tm, ti in store.terminals {
		on := ti == sh.active_terminal_idx
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##tm_r_%d_%d", pane_idx, ti)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(34.0, 1.0)}
		r.style.direction = .X
		r.style.align = {.Start, .Center}
		r.style.padding = {8.0, 0, 6.0, 0}
		r.style.gap = 6.0
		r.style.border_radius = {5.0, 5.0, 5.0, 5.0}
		r.style.cursor = .Pointer
		sig := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, on ? 0.12 : 0.06 * r.hot_t)
		if sig.clicked {
			sh.active_terminal_idx = ti
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, r)
		tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tm_ic_%d_%d", pane_idx, ti)
		tic.icon = .Terminal
		tic.icon_size = 13.0
		tic.icon_color = on ? sh.theme.text_color : sh.theme.text_muted_color
		tic.style.size = {ui_px(14.0), ui_px(14.0)}
		tl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tm_l_%d_%d", pane_idx, ti)
		tl.text = ui_frame_string(&sh.ui, len(tm.title) > 0 ? tm.title : tm.id)
		tl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		tl.style.font = {size_dp = 11.0}
		tl.style.text_color = on ? sh.theme.text_color : sh.theme.text_muted_color
		if tm.running {
			rd := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##tm_d_%d_%d", pane_idx, ti)
			rd.style.size = {ui_px(6.0), ui_px(6.0)}
			rd.style.border_radius = {3.0, 3.0, 3.0, 3.0}
			rd.style.background_color = sh.theme.accent_color
		}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // tlist
	ui_pop_parent(&sh.ui) // body
}

// ============================================================================
// Compaction Summary & Session Settings Panes (Classic Fallback Cards)
// ============================================================================

build_summary_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_summary_%d", pane_idx),
		shell_tr(sh, .Transcript_Compaction_Summary),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_session_settings_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session_settings(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_sset_%d", pane_idx),
		shell_tr(sh, .Session_Settings_Title),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}
