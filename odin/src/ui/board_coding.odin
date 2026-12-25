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

@(private)
anchor_matches_transcript_entry :: proc(anchor: proto.Inbox_Anchor, session_id, transcript_conv, entry_id: string) -> bool {
	if len(session_id) == 0 || len(entry_id) == 0 do return false
	if anchor.session != session_id || anchor.entry_id != entry_id do return false
	if len(anchor.conversation) == 0 || len(transcript_conv) == 0 do return false
	return anchor.conversation == transcript_conv
}

build_chat_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// Scrollable Transcript Stream (`max 760dp` centered column)
	tr_scroll := ui_scroll_begin(&sh.ui, "##transcript_scroll", {20.0, 14.0, 20.0, 10.0}, 10.0)
	sh.transcript_scroll_box = tr_scroll

	col := ui_make_box_s(&sh.ui, "##transcript_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {760.0, 0}
	col.style.align_self = {.Center, .None}
	col.style.direction = .Y
	col.style.gap = 12.0
	ui_push_parent(&sh.ui, col)

	tr_status := proto.store_topic_status(store, .Transcript_Entries)
	tr_error := proto.store_topic_error(store, .Transcript_Entries)
	sess_status := proto.store_topic_status(store, .Sessions_List)
	sess_error := proto.store_topic_error(store, .Sessions_List)
	rt := proto.resolve_coding_route_target(store)

	// W9: Pre-filter Inbox requests belonging to the current session so large transcripts
	// avoid O(entries * total_requests) scanning every frame.
	session_waiting := make([dynamic]int, 0, 4, context.temp_allocator)
	anchored_waiting := make([dynamic]int, 0, 4, context.temp_allocator)
	anchored_history := make([dynamic]int, 0, 4, context.temp_allocator)
	if len(store.active_session_id) > 0 {
		for w, wi in store.inbox_waiting {
			if w.has_anchor && w.anchor.session == store.active_session_id {
				append(&session_waiting, wi)
				if len(w.anchor.entry_id) > 0 && len(store.transcript_conv) > 0 && w.anchor.conversation == store.transcript_conv {
					append(&anchored_waiting, wi)
				}
			}
		}
		if len(store.transcript_conv) > 0 {
			for h, hi in store.inbox_history {
				if h.has_anchor && h.anchor.session == store.active_session_id &&
				   len(h.anchor.entry_id) > 0 && h.anchor.conversation == store.transcript_conv {
					append(&anchored_history, hi)
				}
			}
		}
	}
	placed_waiting := make([]bool, len(store.inbox_waiting), context.temp_allocator)
	has_session_waiting := len(session_waiting) > 0
	has_session_queue := len(store.active_session_id) > 0 && store.transcript_session == store.active_session_id && len(store.transcript_queue) > 0

	if len(store.transcript_entries) == 0 {
		show_empty_hero := !((has_session_waiting && store.connected && store.hello_valid && tr_status == .Ready && rt.kind != .Unresolved_Id) ||
			(has_session_queue && proto.store_topic_showable(store, .Transcript_Entries) && rt.kind != .Unresolved_Id))
		if show_empty_hero {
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
			} else if rt.kind == .Unresolved_Id && sess_status == .Failed {
				hic := ui_make_box_s(&sh.ui, "##hero_ic_sess_err", {.Draw_Background, .Draw_Border, .No_Touchy})
				hic.icon = .Alert_Circle
				hic.icon_size = 20.0
				hic.icon_color = sh.theme.status_red
				hic.style.size = {ui_px(42.0), ui_px(42.0)}
				hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
				hic.style.background_color = color_with_alpha(sh.theme.status_red, 0.14)
				hic.style.border_color = color_with_alpha(sh.theme.status_red, 0.35)

				ht := ui_make_box_s(&sh.ui, "##hero_sess_err_title", {.Draw_Text, .No_Touchy})
				ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Load_Failed))
				ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
				ht.style.font = {size_dp = 15.0, weight = 600}
				ht.style.text_color = sh.theme.text_color
				ht.style.text_align = .Center

				if len(sess_error) > 0 {
					hs := ui_make_box_s(&sh.ui, "##hero_sess_err_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
					hs.text = ui_frame_string(&sh.ui, sess_error)
					hs.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
					hs.style.font = {size_dp = 11.5}
					hs.style.text_color = sh.theme.text_muted_color
					hs.style.text_align = .Center
				}

				rsig := ui_button(&sh.ui, &sh.theme, "##chat_retry_sessions", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Default)
				if rsig.clicked {
					if !store.connected || !store.hello_valid {
						shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
					} else {
						shell_request_topic_retry(sh, .Sessions_List)
					}
					sh.effects.dirty = true
				}
			} else if (len(store.active_session_id) > 0 && tr_status != .Ready) || rt.kind == .Unresolved_Id {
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
		}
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
			entry_box := build_transcript_entry_box(sh, store, entry, idx, now_s)
			if sh.pending_jump.active &&
			   store.active_session_id == sh.pending_jump.session_id &&
			   len(entry.id) > 0 && entry.id == sh.pending_jump.entry_id &&
			   (len(sh.pending_jump.conversation) == 0 || (len(store.transcript_conv) > 0 && sh.pending_jump.conversation == store.transcript_conv)) {
				sh.pending_jump_target_box = entry_box
			}
			// B6/W9: Anchored waiting & settled cards right after their transcript entry (only when present).
			if len(anchored_waiting) > 0 && len(entry.id) > 0 {
				for wi in anchored_waiting {
					if placed_waiting[wi] do continue
					w := store.inbox_waiting[wi]
					if w.anchor.entry_id == entry.id {
						placed_waiting[wi] = true
						build_request_card(sh, store, w, .Chat_Inline, now_s)
					}
				}
			}
			if len(anchored_history) > 0 && len(entry.id) > 0 {
				for hi in anchored_history {
					h := store.inbox_history[hi]
					if h.anchor.entry_id == entry.id {
						build_settled_request_card(sh, h)
					}
				}
			}
		}
	}

	// B6: Unplaced waiting requests for this session (subagent conversations, unmatched entryId, or 0 entries yet).
	for wi in session_waiting {
		if placed_waiting[wi] do continue
		placed_waiting[wi] = true
		build_request_card(sh, store, store.inbox_waiting[wi], .Chat_Inline, now_s)
	}

	if store.transcript_run == .Failed && store.transcript_has_run_error {
		err_card := ui_make_box_s(&sh.ui, "##chat_run_error", {.Draw_Background, .Draw_Border})
		err_card.role = .Status
		err_card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		err_card.style.direction = .X
		err_card.style.align = {.Start, .Start}
		err_card.style.padding = {12.0, 9.0, 12.0, 9.0}
		err_card.style.gap = 8.0
		err_card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		err_card.style.background_color = color_with_alpha(sh.theme.status_red, 0.10)
		err_card.style.border_color = color_with_alpha(sh.theme.status_red, 0.30)
		err_card.style.border_width = 1.0
		ui_push_parent(&sh.ui, err_card)

		ric := ui_make_box_s(&sh.ui, "##chat_run_err_ic", {.No_Touchy})
		ric.icon = .Alert_Circle
		ric.icon_size = 14.0
		ric.icon_color = sh.theme.status_red
		ric.style.size = {ui_px(15.0), ui_px(18.0)}

		rcol := ui_make_box_s(&sh.ui, "##chat_run_err_col", {})
		rcol.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
		rcol.style.direction = .Y
		rcol.style.gap = 2.0
		ui_push_parent(&sh.ui, rcol)

		rtitle := ui_make_box_s(&sh.ui, "##chat_run_err_title", {.Draw_Text, .No_Touchy})
		rtitle.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Status_Failed))
		rtitle.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
		rtitle.style.font = {size_dp = 11.5, weight = 600}
		rtitle.style.text_color = sh.theme.status_red

		run_msg := len(store.transcript_run_error.detail) > 0 ? store.transcript_run_error.detail : store.transcript_run_error.reason
		if len(run_msg) > 0 {
			rdet := ui_make_box_s(&sh.ui, "##chat_run_err_detail", {.Draw_Text, .Text_Wrap})
			rdet.text = ui_frame_string(&sh.ui, run_msg)
			rdet.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			rdet.style.font = {size_dp = 11.5}
			rdet.style.text_color = sh.theme.text_color
		}
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
	}

	// C2: Queued messages sit at the very tail of the transcript, after waiting request cards and run errors.
	if has_session_queue {
		avail_w := rect_w(tr_scroll.rect) > 60.0 ? min(760.0, rect_w(tr_scroll.rect) - 40.0) : 720.0
		for q in store.transcript_queue {
			build_queued_message_bubble(sh, store, q, avail_w)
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

	has_modal := shell_has_blocking_overlay(sh, store)
	comp_active := sh.composer_focused && !has_modal

	// A6: Static compacting status bar above the Composer (zero idle frames; shown only on the compacting session).
	if !is_start && len(store.active_session_id) > 0 && shell_is_compacting(sh, store.active_session_id) {
		cmp_bar := ui_make_box_s(&sh.ui, "##composer_compacting", {.Draw_Background, .Draw_Border})
		cmp_bar.role = .Status
		cmp_bar.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
		cmp_bar.style.direction = .X
		cmp_bar.style.align = {.Start, .Center}
		cmp_bar.style.padding = {10.0, 0, 10.0, 0}
		cmp_bar.style.gap = 6.0
		cmp_bar.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		cmp_bar.style.background_color = color_with_alpha(sh.theme.accent_color, 0.10)
		cmp_bar.style.border_color = color_with_alpha(sh.theme.accent_color, 0.28)
		cmp_bar.style.border_width = 1.0
		ui_push_parent(&sh.ui, cmp_bar)

		cic := ui_make_box_s(&sh.ui, "##composer_compacting_ic", {.No_Touchy})
		cic.icon = .Clock
		cic.icon_size = 12.0
		cic.icon_color = sh.theme.accent_color
		cic.style.size = {ui_px(13.0), ui_px(13.0)}

		clbl := ui_make_box_s(&sh.ui, "##composer_compacting_lbl", {.Draw_Text, .No_Touchy})
		clbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Compact_Compacting))
		clbl.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		clbl.style.font = {size_dp = 11.0}
		clbl.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
	}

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
		shell_blur_inbox_answer(sh)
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
		shell_blur_inbox_answer(sh)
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
		stop_disabled := !store.connected || !store.hello_valid || shell_is_stopping(sh, store.active_session_id)
		stop_flags := stop_disabled ? UI_Box_Flags{.Disabled} : UI_Box_Flags{}
		stop_sig := ui_button(&sh.ui, &sh.theme, "##composer_stop", shell_tr(sh, .Composer_Stop), .Square_Stop, .Ghost, .Default, false, stop_flags, a11y.NODE_BTN_STOP)
		if !stop_disabled && stop_sig.clicked && len(store.active_session_id) > 0 {
			_ = shell_stop_session(sh, store, store.active_session_id)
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
	send_disabled := shell_is_composer_composing(sh, store)
	send_sig := ui_button(&sh.ui, &sh.theme, "##composer_send", send_lbl, .Arrow_Up, .Primary, .Default, false, send_disabled ? UI_Box_Flags{.Disabled} : UI_Box_Flags{}, a11y.NODE_BTN_SEND)
	if !send_disabled && send_sig.clicked {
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

	// A2: Composer bottom bar (Model & Thinking Level) — only on active Coding sessions, reserving 24dp before first snap.
	if !is_start && len(store.active_session_id) > 0 {
		foot := ui_make_box_s(&sh.ui, "##composer_footer", {})
		foot.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		foot.style.direction = .X
		foot.style.align = {.Start, .Center}
		foot.style.padding = {4.0, 0, 4.0, 0}
		foot.style.gap = 8.0
		ui_push_parent(&sh.ui, foot)

		ml_status := proto.store_topic_status(store, .Models_List)
		models_showable := proto.store_topic_showable(store, .Models_List) && store.models_session == store.active_session_id
		disabled_fg := color_lerp(sh.theme.text_muted_color, sh.theme.background, 0.45)

		if ml_status == .Failed || (models_showable && store.models_state == .Unavailable) {
			reason := ml_status == .Failed ? proto.store_topic_error(store, .Models_List) : store.models_error
			unav := ui_make_box_s(&sh.ui, "##composer_models_unavail", {.Draw_Text, .Text_Truncate, .Disabled})
			unav.text = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Models_Unavailable))
			unav.aria.label = unav.text
			unav.aria.disabled = true
			if len(reason) > 0 {
				unav.aria.description = ui_frame_string(&sh.ui, reason)
			}
			unav.style.size = {ui_text_sz(6.0, 0.0), ui_px(20.0)}
			unav.style.max_size = {360.0, 20.0}
			unav.style.font = {size_dp = 11.0}
			unav.style.text_color = disabled_fg
		} else if models_showable && store.models_state == .Normal {
			model_lbl := shell_tr(sh, .Composer_No_Model)
			if store.models_has_current {
				cur_row, _, found := models_find_current(store)
				if found && len(cur_row.name) > 0 {
					model_lbl = cur_row.name
				} else if len(store.models_current.model) > 0 {
					model_lbl = store.models_current.model
				}
			}

			show_thinking := models_thinking_levels_shown(store)
			cur_thinking := len(store.models_current.thinking) > 0 ? store.models_current.thinking : DEFAULT_THINKING_LEVEL
			thinking_lbl := show_thinking ? thinking_level_label(&sh.i18n, cur_thinking) : ""

			can_set := store.models_can_set
			pending := shell_is_model_switch_pending(sh, store.active_session_id)
			triggers_disabled := pending || !store.connected || !store.hello_valid || ml_status != .Ready

			if !can_set {
				mlbl := ui_make_box_s(&sh.ui, "##composer_model_static", {.Draw_Text, .Text_Truncate, .No_Touchy})
				mlbl.text = ui_frame_string(&sh.ui, model_lbl)
				mlbl.style.size = {ui_text_sz(6.0, 0.0), ui_px(20.0)}
				mlbl.style.max_size = {260.0, 20.0}
				mlbl.style.font = {size_dp = 11.0}
				mlbl.style.text_color = sh.theme.text_muted_color

				if show_thinking {
					trow := ui_make_box_s(&sh.ui, "##composer_thinking_static", {.No_Touchy})
					trow.style.size = {ui_children_sum(1.0), ui_px(20.0)}
					trow.style.direction = .X
					trow.style.align = {.Start, .Center}
					trow.style.gap = 4.0
					ui_push_parent(&sh.ui, trow)

					tic := ui_make_box_s(&sh.ui, "##composer_thinking_sic", {.No_Touchy})
					tic.icon = .Brain
					tic.icon_size = 11.5
					tic.icon_color = sh.theme.text_muted_color
					tic.style.size = {ui_px(12.0), ui_px(12.0)}

					tlbl := ui_make_box_s(&sh.ui, "##composer_thinking_slbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
					tlbl.text = ui_frame_string(&sh.ui, thinking_lbl)
					tlbl.style.size = {ui_text_sz(4.0, 0.0), ui_px(20.0)}
					tlbl.style.max_size = {160.0, 20.0}
					tlbl.style.font = {size_dp = 11.0}
					tlbl.style.text_color = sh.theme.text_muted_color
					ui_pop_parent(&sh.ui)
				}
			} else {
				mflags: UI_Box_Flags = triggers_disabled ? {.Draw_Background, .Disabled} : {.Clickable, .Hoverable, .Draw_Background}
				mbtn := ui_make_box_s(&sh.ui, "##composer_model_btn", mflags)
				mbtn.role = .Button
				mbtn.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Status_Model_Changed, {{key = "name", value = model_lbl}}))
				mbtn.aria.expanded = sh.dropdown.open && sh.dropdown.kind == .Model
				mbtn.aria.disabled = triggers_disabled
				mbtn.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
				mbtn.style.max_size = {280.0, 24.0}
				mbtn.style.direction = .X
				mbtn.style.align = {.Start, .Center}
				mbtn.style.padding = {6.0, 0, 5.0, 0}
				mbtn.style.gap = 4.0
				mbtn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
				mbtn.style.cursor = triggers_disabled ? .Default : .Pointer
				msig := ui_signal_from_box(&sh.ui, mbtn)
				m_open := sh.dropdown.open && sh.dropdown.kind == .Model
				mbtn.style.background_color = triggers_disabled ? Color{} : color_with_alpha(sh.theme.overlay_tint_color, m_open ? 0.10 : 0.08 * mbtn.hot_t)
				if !triggers_disabled && msig.clicked {
					dropdown_open(&sh.dropdown, .Model, mbtn.rect, sh.win_w, sh.win_h, now_s, "", store, &sh.i18n, sh.send_mode, store.active_session_id)
					sh.effects.dirty = true
				}
				ui_push_parent(&sh.ui, mbtn)

				mlbl := ui_make_box_s(&sh.ui, "##composer_model_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
				mlbl.text = ui_frame_string(&sh.ui, model_lbl)
				mlbl.style.size = {ui_text_sz(0, 0.0), ui_px(18.0)}
				mlbl.style.max_size = {244.0, 18.0}
				mlbl.style.font = {size_dp = 11.0}
				mlbl.style.text_color = triggers_disabled ? disabled_fg : color_lerp(sh.theme.text_muted_color, sh.theme.text_color, max(mbtn.hot_t, m_open ? f32(1.0) : f32(0.0)))

				mch := ui_make_box_s(&sh.ui, "##composer_model_ch", {.No_Touchy})
				mch.icon = .Chevron_Down
				mch.icon_size = 11.0
				mch.icon_color = triggers_disabled ? disabled_fg : sh.theme.text_muted_color
				mch.icon_rotation = f32(math.PI) * ui_anim_toward(&sh.ui, mch, m_open ? 1.0 : 0.0, DROPDOWN_CHEVRON_DURATION_S)
				mch.style.size = {ui_px(12.0), ui_px(12.0)}
				ui_pop_parent(&sh.ui)

				if show_thinking {
					tflags: UI_Box_Flags = triggers_disabled ? {.Draw_Background, .Disabled} : {.Clickable, .Hoverable, .Draw_Background}
					tbtn := ui_make_box_s(&sh.ui, "##composer_thinking_btn", tflags)
					tbtn.role = .Button
					tbtn.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Status_Thinking_Changed, {{key = "level", value = thinking_lbl}}))
					tbtn.aria.expanded = sh.dropdown.open && sh.dropdown.kind == .Thinking_Level
					tbtn.aria.disabled = triggers_disabled
					tbtn.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
					tbtn.style.max_size = {180.0, 24.0}
					tbtn.style.direction = .X
					tbtn.style.align = {.Start, .Center}
					tbtn.style.padding = {6.0, 0, 5.0, 0}
					tbtn.style.gap = 4.0
					tbtn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
					tbtn.style.cursor = triggers_disabled ? .Default : .Pointer
					tsig := ui_signal_from_box(&sh.ui, tbtn)
					t_open := sh.dropdown.open && sh.dropdown.kind == .Thinking_Level
					tbtn.style.background_color = triggers_disabled ? Color{} : color_with_alpha(sh.theme.overlay_tint_color, t_open ? 0.10 : 0.08 * tbtn.hot_t)
					if !triggers_disabled && tsig.clicked {
						dropdown_open(&sh.dropdown, .Thinking_Level, tbtn.rect, sh.win_w, sh.win_h, now_s, "", store, &sh.i18n, sh.send_mode, store.active_session_id)
						sh.effects.dirty = true
					}
					ui_push_parent(&sh.ui, tbtn)

					tic := ui_make_box_s(&sh.ui, "##composer_thinking_ic", {.No_Touchy})
					tic.icon = .Brain
					tic.icon_size = 11.5
					tic.icon_color = triggers_disabled ? disabled_fg : sh.theme.text_muted_color
					tic.style.size = {ui_px(12.0), ui_px(12.0)}

					tlbl := ui_make_box_s(&sh.ui, "##composer_thinking_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
					tlbl.text = ui_frame_string(&sh.ui, thinking_lbl)
					tlbl.style.size = {ui_text_sz(0, 0.0), ui_px(18.0)}
					tlbl.style.max_size = {130.0, 18.0}
					tlbl.style.font = {size_dp = 11.0}
					tlbl.style.text_color = triggers_disabled ? disabled_fg : color_lerp(sh.theme.text_muted_color, sh.theme.text_color, max(tbtn.hot_t, t_open ? f32(1.0) : f32(0.0)))

					tch := ui_make_box_s(&sh.ui, "##composer_thinking_ch", {.No_Touchy})
					tch.icon = .Chevron_Down
					tch.icon_size = 11.0
					tch.icon_color = triggers_disabled ? disabled_fg : sh.theme.text_muted_color
					tch.icon_rotation = f32(math.PI) * ui_anim_toward(&sh.ui, tch, t_open ? 1.0 : 0.0, DROPDOWN_CHEVRON_DURATION_S)
					tch.style.size = {ui_px(12.0), ui_px(12.0)}
					ui_pop_parent(&sh.ui)
				}
			}
		}

		ui_pop_parent(&sh.ui) // foot
	}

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
build_transcript_entry_box :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: proto.Transcript_Entry, idx: int, now_s: f64) -> ^UI_Box {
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
		return wrap

	case "tool":
		entry_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__tool_%d", idx)
		has_output := len(entry.text) > 0
		tool_open := has_output && shell_is_tool_expanded(sh, entry_key, entry.tool_status)

		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##msg_t_%d", idx)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)

		thdr_flags := has_output ? UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} : UI_Box_Flags{}
		thdr := ui_make_box_f(&sh.ui, thdr_flags, "##msg_th_%d", idx)
		thdr.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
		thdr.style.direction = .X
		thdr.style.align = {.Start, .Center}
		thdr.style.padding = {10.0, 0, 10.0, 0}
		thdr.style.gap = 8.0
		if has_output {
			thdr.role = .Button
			thdr.aria.label = ui_frame_string(&sh.ui, len(entry.tool_name) > 0 ? entry.tool_name : shell_tr(sh, .Transcript_Output))
			thdr.aria.expanded = tool_open
			thdr.style.cursor = .Pointer
			tsig := ui_signal_from_box(&sh.ui, thdr)
			thdr.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * thdr.hot_t)
			if tsig.clicked {
				shell_set_tool_expanded(sh, entry_key, !tool_open)
				sh.effects.dirty = true
			}
		}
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

		if has_output {
			tchev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_tchev_%d", idx)
			tchev.icon = tool_open ? .Chevron_Down : .Chevron_Right
			tchev.icon_size = 12.0
			tchev.icon_color = sh.theme.text_muted_color
			tchev.style.size = {ui_px(13.0), ui_px(13.0)}
		}
		ui_pop_parent(&sh.ui) // thdr

		if tool_open {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##msg_td_%d", idx), true, true)
			tb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_tb_%d", idx)
			tb.text = ui_frame_string(&sh.ui, entry.text)
			tb.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			tb.style.padding = {12.0, 6.0, 12.0, 6.0}
			tb.style.font = {size_dp = 11.0, is_mono = true}
			tb.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui)
		return card

	case:
		entry_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__asst_%d", idx)
		grp := ui_make_box_f(&sh.ui, {}, "##msg_a_%d", idx)
		grp.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		grp.style.direction = .Y
		grp.style.gap = 6.0
		ui_push_parent(&sh.ui, grp)

		if len(entry.thinking) > 0 {
			thk_open := shell_is_thinking_expanded(sh, entry_key)
			th_hdr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##msg_thk_hdr_%d", idx)
			th_hdr.role = .Button
			th_hdr.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Thought))
			th_hdr.aria.expanded = thk_open
			th_hdr.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
			th_hdr.style.direction = .X
			th_hdr.style.align = {.Start, .Center}
			th_hdr.style.gap = 5.0
			th_hdr.style.cursor = .Pointer
			tsig := ui_signal_from_box(&sh.ui, th_hdr)
			if tsig.clicked {
				shell_set_thinking_expanded(sh, entry_key, !thk_open)
				sh.effects.dirty = true
			}
			ui_push_parent(&sh.ui, th_hdr)
			chev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_thk_c_%d", idx)
			chev.icon = thk_open ? .Chevron_Down : .Chevron_Right
			chev.icon_size = 12.0
			chev.icon_color = sh.theme.text_muted_color
			chev.style.size = {ui_px(13.0), ui_px(13.0)}
			tl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_thk_l_%d", idx)
			tl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Thought))
			tl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			tl.style.font = {size_dp = 10.5}
			tl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, th_hdr.hot_t)
			ui_pop_parent(&sh.ui)

			if thk_open {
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
				shell_blur_inbox_answer(sh)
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
		return grp
	}
}

// ============================================================================
// Shared Coding Pane State View & Path Helpers (K2, K3, K4, K5)
// ============================================================================

@(private)
build_pane_state_view :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	id_prefix: string,
	icon: Icon_Kind,
	icon_color: Color,
	title: string,
	subtitle: string = "",
	detail: string = "",
	retry_topics: proto.Topic_Set = {},
	retry_file_read: bool = false,
	classic_route: string = "",
	fill_height: bool = true,
) {
	wrap := ui_make_box_f(&sh.ui, {}, "%s_wrap", id_prefix)
	wrap.style.size = {ui_pct(1.0, 0.0), fill_height ? ui_grow(1.0, 0.0) : ui_children_sum(1.0)}
	wrap.style.direction = .Y
	wrap.style.align = {.Center, .Center}
	wrap.style.padding = {24.0, 32.0, 24.0, 32.0}
	wrap.style.gap = 10.0
	ui_push_parent(&sh.ui, wrap)

	ic := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "%s_ic", id_prefix)
	ic.icon = icon
	ic.icon_size = 18.0
	ic.icon_color = icon_color
	ic.style.size = {ui_px(38.0), ui_px(38.0)}
	ic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	ic.style.background_color = color_with_alpha(icon_color, 0.13)
	ic.style.border_color = color_with_alpha(icon_color, 0.30)

	ht := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .Text_Balance, .No_Touchy}, "%s_title", id_prefix)
	ht.text = ui_frame_string(&sh.ui, title)
	ht.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	ht.style.max_size = {420.0, 0}
	ht.style.font = {size_dp = 13.5, weight = 600}
	ht.style.text_color = sh.theme.text_color
	ht.style.text_align = .Center

	if len(subtitle) > 0 {
		sub := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .Text_Balance, .No_Touchy}, "%s_sub", id_prefix)
		sub.text = ui_frame_string(&sh.ui, subtitle)
		sub.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		sub.style.max_size = {420.0, 0}
		sub.style.font = {size_dp = 11.5}
		sub.style.text_color = sh.theme.text_muted_color
		sub.style.text_align = .Center
	}

	if len(detail) > 0 {
		dt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_detail", id_prefix)
		dt.text = ui_frame_string(&sh.ui, detail)
		dt.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		dt.style.max_size = {440.0, 0}
		dt.style.font = {size_dp = 10.5, is_mono = true}
		dt.style.text_color = sh.theme.text_muted_color
		dt.style.text_align = .Center
	}

	has_retry := retry_topics != {} || retry_file_read
	has_classic := len(classic_route) > 0
	if has_retry || has_classic {
		acts := ui_make_box_f(&sh.ui, {}, "%s_acts", id_prefix)
		acts.style.size = {ui_children_sum(1.0), ui_px(30.0, 1.0)}
		acts.style.direction = .X
		acts.style.align = {.Center, .Center}
		acts.style.gap = 8.0
		ui_push_parent(&sh.ui, acts)

		if has_retry {
			rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s_retry", id_prefix), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Default)
			if rsig.clicked {
				if !store.connected || !store.hello_valid {
					shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
				} else if retry_file_read {
					_ = shell_request_file_read(sh, store, store.open_file_req_path)
				} else {
					for tk in proto.Topic_Kind {
						if tk in retry_topics {
							shell_request_topic_retry(sh, tk)
						}
					}
				}
				sh.effects.dirty = true
			}
		}

		if has_classic {
			csig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s_classic", id_prefix), shell_tr(sh, .Classic_Open), .Sparkles, .Ghost, .Default)
			if csig.clicked {
				open_in_classic(sh, store, classic_route)
				sh.effects.dirty = true
			}
		}
		ui_pop_parent(&sh.ui)
	}

	ui_pop_parent(&sh.ui)
}

@(private)
build_pane_notice_banner :: proc(sh: ^Shell, id: string, text: string, accent_color: Color) {
	bar := ui_make_box_s(&sh.ui, id, {.Draw_Background, .Draw_Border})
	bar.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	bar.style.direction = .X
	bar.style.align = {.Start, .Center}
	bar.style.padding = {12.0, 6.0, 12.0, 6.0}
	bar.style.gap = 8.0
	bar.style.background_color = color_with_alpha(accent_color, 0.10)
	bar.style.border_color = color_with_alpha(accent_color, 0.28)
	bar.style.border_width = 1.0
	ui_push_parent(&sh.ui, bar)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s_ic", id)
	ic.icon = .Alert_Circle
	ic.icon_size = 13.0
	ic.icon_color = accent_color
	ic.style.size = {ui_px(14.0), ui_px(14.0)}

	lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_lbl", id)
	lbl.text = ui_frame_string(&sh.ui, text)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	lbl.style.font = {size_dp = 11.0}
	lbl.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	gap := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s_gap", id)
	gap.style.size = {ui_pct(1.0, 0.0), ui_px(4.0, 1.0)}
}

@(private)
changes_status_badge :: proc(sh: ^Shell, status: string) -> (label: string, tone: Pill_Tone, ok: bool) {
	switch status {
	case "A", "added", "??":
		return shell_tr(sh, .Changes_Status_Added), .Green, true
	case "M", "modified":
		return shell_tr(sh, .Changes_Status_Modified), .Accent, true
	case "D", "deleted":
		return shell_tr(sh, .Changes_Status_Deleted), .Red, true
	case "R", "renamed":
		return shell_tr(sh, .Changes_Status_Renamed), .Yellow, true
	case "C", "copied":
		return shell_tr(sh, .Changes_Status_Copied), .Accent, true
	case "T", "typechange":
		return shell_tr(sh, .Changes_Status_Typechange), .Neutral, true
	}
	return "", .Neutral, false
}

@(private)
strip_trailing_sep :: proc(p: string) -> string {
	s := p
	for len(s) > 1 && (s[len(s) - 1] == '/' || s[len(s) - 1] == '\\') {
		// Preserve Windows drive roots such as `C:\`.
		if len(s) == 3 && s[1] == ':' do break
		s = s[:len(s) - 1]
	}
	return s
}

// K4: Returns true ONLY when `cur` is strictly inside `root` (never allows navigating above session working directory).
files_can_go_up :: proc(cur, root: string) -> bool {
	if len(cur) == 0 || len(root) == 0 do return false
	c := strip_trailing_sep(cur)
	r := strip_trailing_sep(root)
	if len(c) <= len(r) || c == r do return false
	if !strings.has_prefix(c, r) do return false
	// Root might end with `/` (e.g. `/` or `C:\`) or require separator right after `r`.
	if r[len(r) - 1] == '/' || r[len(r) - 1] == '\\' {
		return true
	}
	sep := c[len(r)]
	return sep == '/' || sep == '\\'
}

// K4: Computes parent folder of `cur` clamped at `root`; returns "" when reaching `root` so `files.tree` subscribes root.
files_parent_path :: proc(cur, root: string) -> string {
	if !files_can_go_up(cur, root) do return ""
	c := strip_trailing_sep(cur)
	r := strip_trailing_sep(root)
	last_sep := -1
	for i := len(c) - 1; i >= 0; i -= 1 {
		if c[i] == '/' || c[i] == '\\' {
			last_sep = i
			break
		}
	}
	if last_sep < 0 do return ""
	parent := c[:last_sep]
	if len(parent) == 0 && c[0] == '/' do parent = "/"
	if len(parent) == 2 && parent[1] == ':' do parent = c[:3]
	if strip_trailing_sep(parent) == r || len(strip_trailing_sep(parent)) <= len(r) {
		return ""
	}
	return parent
}

// L2: Human-readable file size formatter (uses `context.temp_allocator`).
@(private)
format_file_size :: proc(bytes: int) -> string {
	if bytes < 1024 {
		return fmt.tprintf("%d B", max(bytes, 0))
	}
	if bytes < 1024 * 1024 {
		return fmt.tprintf("%.1f KB", f64(bytes) / 1024.0)
	}
	return fmt.tprintf("%.1f MB", f64(bytes) / (1024.0 * 1024.0))
}

// ============================================================================
// ChangesPane (K2, K3, K7, L6, L7: Live git.status + git.diff, per-session scope, virtualized hunks)
// ============================================================================

build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.vcs.changes") : proto.route_home()
	gs_status := proto.store_topic_status(store, .Git_Status)
	gs_error := proto.store_topic_error(store, .Git_Status)
	gd_status := proto.store_topic_status(store, .Git_Diff)
	gd_error := proto.store_topic_error(store, .Git_Diff)

	// State 1: Disconnected
	if !store.connected || !store.hello_valid {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_off_%d", pane_idx),
			.Alert_Circle, sh.theme.text_muted_color,
			shell_tr(sh, .Status_Not_Connected),
			shell_tr(sh, .Rail_Waiting_Connection),
			classic_route = classic_target,
		)
		return
	}

	// L6: Connected, but no active session (e.g., Project route)
	if len(store.active_session_id) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_nosess_%d", pane_idx),
			.Git_Compare, sh.theme.text_muted_color,
			shell_tr(sh, .Pane_No_Session),
		)
		return
	}

	if gs_status == .Disconnected && proto.store_topic_waiting(store, .Git_Status) {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_wait_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
		)
		return
	}

	// State 3: Subscription failure
	if gs_status == .Failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Changes_Load_Failed),
			detail = gs_error,
			retry_topics = {.Git_Status, .Git_Diff},
			classic_route = classic_target,
		)
		return
	}

	// Non-repository state (`changes.no_repository`)
	gs_showable := proto.store_topic_showable(store, .Git_Status)
	if gs_showable && store.git_status_state == .No_Repository {
		folder_lbl := len(store.files_root_path) > 0 ? store.files_root_path : shell_tr(sh, .Files_Working_Folder)
		msg := shell_tr_fmt(sh, .Changes_No_Repository, {{key = "folder", value = folder_lbl}})
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_norepo_%d", pane_idx),
			.Git_Branch, sh.theme.text_muted_color,
			msg,
			retry_topics = {.Git_Status, .Git_Diff},
			classic_route = classic_target,
		)
		return
	}

	// L7: Only `reason == .No_Folder` uses `changes.nowhere`; all other unavailable reasons use `changes.load_failed` + raw error
	if gs_showable && store.git_status_state == .Unavailable {
		is_no_folder := store.git_status_reason == .No_Folder
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_unavail_%d", pane_idx),
			.Alert_Circle, sh.theme.status_yellow,
			shell_tr(sh, is_no_folder ? .Changes_Nowhere : .Changes_Load_Failed),
			detail = is_no_folder ? "" : store.git_status_error,
			retry_topics = {.Git_Status, .Git_Diff},
			classic_route = classic_target,
		)
		return
	}

	// 1. Branch Header (`36dp`, no Unified/Split until S7)
	hdr := ui_make_box_f(&sh.ui, {}, "##diff_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 8.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	bic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_bic_%d", pane_idx)
	bic.icon = .Git_Branch
	bic.icon_size = 13.5
	bic.icon_color = sh.theme.accent_color
	bic.style.size = {ui_px(14.0), ui_px(14.0)}

	if len(store.git_branch) > 0 {
		br_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##diff_br_%d", pane_idx)
		br_lbl.text = ui_frame_string(&sh.ui, store.git_branch)
		br_lbl.style.size = {ui_text_sz(0, 0.5), ui_px(22.0)}
		br_lbl.style.max_size = {260.0, 22.0}
		br_lbl.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
		br_lbl.style.text_color = sh.theme.text_color
	} else {
		tl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_title_%d", pane_idx)
		tl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Title))
		tl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
		tl.style.font = {size_dp = 11.5, weight = 600}
		tl.style.text_color = sh.theme.text_color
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

	// Content stays on screen while refreshing, so the button itself shows that a read is in flight.
	refresh_flags: UI_Box_Flags = (gs_status == .Loading || gd_status == .Loading) ? {.Disabled} : {}
	ref_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##diff_refresh_%d", pane_idx), .Rotate_CCW, shell_tr(sh, .Common_Refresh), 26.0, extra_flags = refresh_flags)
	if ref_sig.clicked {
		shell_request_topic_retry(sh, .Git_Status)
		shell_request_topic_retry(sh, .Git_Diff)
		sh.effects.dirty = true
	}

	cls_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##diff_classic_%d", pane_idx), .Sparkles, shell_tr(sh, .Classic_Open), 26.0)
	if cls_sig.clicked {
		open_in_classic(sh, store, classic_target)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div1_%d", pane_idx), true, true)

	// 2. Scope & Stats Sub-bar (`36dp`, per-session `Uncommitted / Branch`)
	sub := ui_make_box_f(&sh.ui, {}, "##diff_sub_%d", pane_idx)
	sub.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	sub.style.direction = .X
	sub.style.align = {.Start, .Center}
	sub.style.padding = {12.0, 0, 10.0, 0}
	sub.style.gap = 8.0
	ui_push_parent(&sh.ui, sub)

	seg := ui_make_box_f(&sh.ui, {.Draw_Background}, "##diff_scope_seg_%d", pane_idx)
	seg.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	seg.style.direction = .X
	seg.style.align = {.Start, .Center}
	seg.style.padding = {2.0, 2.0, 2.0, 2.0}
	seg.style.gap = 2.0
	seg.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	seg.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	ui_push_parent(&sh.ui, seg)

	scope_items := [2]struct {
		scope: proto.Git_Scope,
		key:   I18n_Key,
	}{
		{.Uncommitted, .Changes_Scope_Uncommitted},
		{.Branch, .Common_Branch},
	}
	for sc, si in scope_items {
		on := sh.git_scope == sc.scope
		bflags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Text}
		if on && !sh.theme.is_dark do bflags += {.Draw_Border}
		b := ui_make_box_f(&sh.ui, bflags, "##diff_scope_%d_%d", pane_idx, si)
		b.role = .Button
		b.aria.selected = on
		b.text = ui_frame_string(&sh.ui, shell_tr(sh, sc.key))
		b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		b.style.padding = {9.0, 0, 9.0, 0}
		b.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		b.style.font = {size_dp = 10.5, weight = on ? 600 : 400}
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
		if s.clicked && !on {
			shell_set_git_scope(sh, store, sc.scope)
		}
	}
	ui_pop_parent(&sh.ui) // seg

	sp2 := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_sp2_%d", pane_idx)
	sp2.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	if gs_showable && (len(store.git_changed_files) > 0 || len(store.git_changed_folders) > 0) {
		tot_add := 0
		tot_del := 0
		for cf in store.git_changed_files {
			tot_add += cf.additions
			tot_del += cf.deletions
		}
		fc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_fc_%d", pane_idx)
		fc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Changed_One, .Changes_Files_Changed_Other, len(store.git_changed_files)))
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
	}
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div2_%d", pane_idx), true, true)

	// State 2: Loading
	if proto.store_topic_waiting(store, .Git_Status) {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
		)
		return
	}

	// State 4: Genuinely empty (`changes.no_changes`)
	if len(store.git_changed_files) == 0 && len(store.git_changed_folders) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_empty_%d", pane_idx),
			.Git_Compare, sh.theme.text_muted_color,
			shell_tr(sh, .Changes_No_Changes),
			classic_route = classic_target,
		)
		return
	}

	// State 5: Content — Scrollable Changed File List + Collapsed New Folders + Virtualized Diff Hunks
	scroll_box := ui_scroll_begin(&sh.ui, fmt.tprintf("##diff_scroll_%d", pane_idx), {0, 0, 0, 12.0}, 0)

	if store.git_status_cut {
		build_pane_notice_banner(sh, fmt.tprintf("##diff_cut_%d", pane_idx), shell_tr(sh, .Changes_List_Cut), sh.theme.status_yellow)
	}

	sel_path := len(sh.git_diff_path) > 0 ? sh.git_diff_path : store.git_diff_path

	if len(store.git_changed_files) > 0 || len(store.git_changed_folders) > 0 {
		flist := ui_make_box_f(&sh.ui, {}, "##diff_flist_%d", pane_idx)
		flist.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		flist.style.direction = .Y
		flist.style.padding = {8.0, 4.0, 8.0, 6.0}
		flist.style.gap = 1.0
		ui_push_parent(&sh.ui, flist)

		for cf, fi in store.git_changed_files {
			is_sel := len(sel_path) > 0 && cf.path == sel_path
			fr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##df_row_%d_%d", pane_idx, fi)
			fr.role = .Button
			fr.aria.label = ui_frame_string(&sh.ui, cf.path)
			fr.aria.selected = is_sel
			fr.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			fr.style.direction = .X
			fr.style.align = {.Start, .Center}
			fr.style.padding = {8.0, 0, 8.0, 0}
			fr.style.gap = 7.0
			fr.style.border_radius = {5.0, 5.0, 5.0, 5.0}
			fr.style.cursor = .Pointer
			fs := ui_signal_from_box(&sh.ui, fr)
			fr.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.06 * fr.hot_t)
			if fs.clicked && cf.path != sh.git_diff_path {
				shell_select_git_diff_path(sh, store, cf.path)
			}
			ui_push_parent(&sh.ui, fr)

			fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_ic_%d_%d", pane_idx, fi)
			fic.icon = .File_Code
			fic.icon_size = 13.0
			fic.icon_color = is_sel ? sh.theme.accent_color : sh.theme.text_muted_color
			fic.style.size = {ui_px(14.0), ui_px(14.0)}

			fp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_p_%d_%d", pane_idx, fi)
			fp.text = ui_frame_string(&sh.ui, cf.path)
			fp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fp.style.font = {size_dp = 11.0, is_mono = true, weight = is_sel ? 600 : 400}
			fp.style.text_color = (is_sel || fs.hovered) ? sh.theme.text_color : sh.theme.foreground

			if st_lbl, st_tone, has_st := changes_status_badge(sh, cf.status); has_st {
				_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##df_st_%d_%d", pane_idx, fi), st_lbl, st_tone)
			}

			if cf.additions > 0 || cf.deletions == 0 {
				fa := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_a_%d_%d", pane_idx, fi)
				fa.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", cf.additions))
				fa.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				fa.style.font = {size_dp = 10.0, is_mono = true}
				fa.style.text_color = sh.theme.status_green
			}
			if cf.deletions > 0 {
				fd := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_d_%d_%d", pane_idx, fi)
				fd.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", cf.deletions))
				fd.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				fd.style.font = {size_dp = 10.0, is_mono = true}
				fd.style.text_color = sh.theme.status_red
			}
			ui_pop_parent(&sh.ui)
		}

		// Collapsed new folders (`folders: Array<{ path, files }>`)
		for fl, fli in store.git_changed_folders {
			flr := ui_make_box_f(&sh.ui, {}, "##df_fld_%d_%d", pane_idx, fli)
			flr.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			flr.style.direction = .X
			flr.style.align = {.Start, .Center}
			flr.style.padding = {8.0, 0, 8.0, 0}
			flr.style.gap = 7.0
			ui_push_parent(&sh.ui, flr)

			flic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_flic_%d_%d", pane_idx, fli)
			flic.icon = .Folder
			flic.icon_size = 13.0
			flic.icon_color = sh.theme.status_green
			flic.style.size = {ui_px(14.0), ui_px(14.0)}

			flp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_flp_%d_%d", pane_idx, fli)
			flp.text = ui_frame_string(&sh.ui, fl.path)
			flp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			flp.style.font = {size_dp = 11.0, is_mono = true}
			flp.style.text_color = sh.theme.text_color

			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##df_flb_%d_%d", pane_idx, fli), shell_tr(sh, .Changes_New_Folder), .Green)

			flc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_flc_%d_%d", pane_idx, fli)
			flc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Count_One, .Changes_Files_Count_Other, fl.files))
			flc.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			flc.style.font = {size_dp = 10.0}
			flc.style.text_color = sh.theme.text_muted_color
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui) // flist
	}

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div3_%d", pane_idx), true, true)

	// Diff Body Area
	if proto.store_topic_waiting(store, .Git_Diff) {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##diff_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
			fill_height = false,
		)
	} else if gd_status == .Failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##diff_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Changes_Diff_Load_Failed),
			detail = gd_error,
			retry_topics = {.Git_Diff},
			fill_height = false,
		)
	} else if store.git_diff_state == .Unavailable {
		is_no_folder := store.git_diff_reason == .No_Folder
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##diff_unavail_%d", pane_idx),
			.Alert_Circle, sh.theme.status_yellow,
			shell_tr(sh, is_no_folder ? .Changes_Nowhere : .Changes_Diff_Load_Failed),
			detail = is_no_folder ? "" : store.git_diff_error,
			retry_topics = {.Git_Diff},
			fill_height = false,
		)
	} else {
		shown_path := len(store.git_diff_path) > 0 ? store.git_diff_path : sel_path
		if len(shown_path) > 0 {
			fh := ui_make_box_f(&sh.ui, {.Draw_Background}, "##diff_fh0_%d", pane_idx)
			fh.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
			fh.style.direction = .X
			fh.style.align = {.Start, .Center}
			fh.style.padding = {12.0, 0, 10.0, 0}
			fh.style.gap = 7.0
			fh.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
			ui_push_parent(&sh.ui, fh)
			fn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_fn0_%d", pane_idx)
			fn.text = ui_frame_string(&sh.ui, shown_path)
			fn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fn.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
			fn.style.text_color = sh.theme.text_color
			ui_pop_parent(&sh.ui)
		}

		if len(store.git_hunks) > 0 {
			// K7: Virtualized multi-hunk Diff rendering (only creates UI_Boxes for visible rows)
			slot := clamp(pane_idx, 0, 1)
			dcache := &sh.virtual_diff[slot]
			vlist := ui_make_box_f(&sh.ui, {}, "##diff_vlist_%d", pane_idx)
			vlist.style.direction = .Y
			code_font := UI_Font_Spec{size_dp = 11.0, is_mono = true}
			row_w := !rect_is_empty(vlist.rect) ? rect_w(vlist.rect) : max(sh.win_w * 0.5 - 32.0, 240.0)
			code_avail_w := max(48.0, row_w - 2.5 - 32.0 - 32.0 - 14.0 - 12.0)

			virtual_diff_cache_sync(dcache, &sh.ui, store.git_hunks[:], store.git_diff_rev, code_avail_w, code_font)
			cur_lsig := Virtual_Layout_Sig{
				win_w       = sh.win_w,
				rail_w      = sh.rail_width,
				split_ratio = sh.panes.divider.ratio,
				split_count = sh.panes.split_count,
				zoomed      = sh.panes.zoomed,
			}
			if (rect_is_empty(vlist.rect) || dcache.layout_sig != cur_lsig) && len(dcache.rows) > 0 {
				dcache.layout_sig = cur_lsig
				sh.effects.dirty = true
			}

			total_h := len(dcache.y_offsets) > 0 ? dcache.y_offsets[len(dcache.y_offsets) - 1] : 0.0
			vlist.style.size = {ui_pct(1.0, 0.0), ui_px(total_h, 1.0)}
			vis_y0, vis_y1 := virtual_compute_viewport_y(scroll_box, vlist, &dcache.prev_scroll_y, sh.win_h)
			first_row, last_row := virtual_visible_range(dcache.y_offsets[:], vis_y0, vis_y1)

			ui_push_parent(&sh.ui, vlist)
			top_h := first_row > 0 ? dcache.y_offsets[first_row] : 0.0
			if top_h > 0.5 {
				tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_vsp_top_%d", pane_idx)
				tsp.style.size = {ui_pct(1.0, 0.0), ui_px(top_h, 1.0)}
			}

			add_bg := color_with_alpha(sh.theme.status_green, sh.theme.is_dark ? 0.13 : 0.11)
			del_bg := color_with_alpha(sh.theme.status_red, sh.theme.is_dark ? 0.13 : 0.10)

			for row_idx := first_row; row_idx < last_row; row_idx += 1 {
				vr := dcache.rows[row_idx]
				row_h := dcache.y_offsets[row_idx + 1] - dcache.y_offsets[row_idx]
				switch vr.kind {
				case .Hunk_Header:
					hunk := store.git_hunks[vr.hunk_idx]
					hk := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy}, "##diff_hunk_%d_%d", pane_idx, vr.hunk_idx)
					hk.text = ui_frame_string(&sh.ui, hunk.header)
					hk.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
					hk.style.padding = {12.0, 0, 10.0, 0}
					hk.style.background_color = color_with_alpha(sh.theme.accent_color, 0.08)
					hk.style.font = {size_dp = 10.5, is_mono = true}
					hk.style.text_color = sh.theme.text_muted_color

				case .Diff_Line:
					dl_item := store.git_hunks[vr.hunk_idx].lines[vr.line_idx]
					k: u8 = ' '
					if dl_item.kind == "add" || dl_item.kind == "+" do k = '+'
					else if dl_item.kind == "del" || dl_item.kind == "-" do k = '-'

					ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##dln_%d_%d", pane_idx, row_idx)
					ln.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
					ln.style.direction = .X
					ln.style.align = {.Start, .Center}
					ln.style.background_color = k == '+' ? add_bg : (k == '-' ? del_bg : Color{})
					ui_push_parent(&sh.ui, ln)

					st := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##dlns_%d_%d", pane_idx, row_idx)
					st.style.size = {ui_px(2.5), ui_px(row_h, 1.0)}
					st.style.background_color = k == '+' ? sh.theme.status_green : (k == '-' ? sh.theme.status_red : Color{})

					lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlno_%d_%d", pane_idx, row_idx)
					lo.text = (vr.is_first && dl_item.old_line > 0) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.old_line)) : ""
					lo.style.size = {ui_px(32.0), ui_px(row_h, 1.0)}
					lo.style.padding = {0, 0, 6.0, 0}
					lo.style.font = {size_dp = 10.0, is_mono = true}
					lo.style.text_color = sh.theme.line_number_color
					lo.style.text_align = .Center_Right

					lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnn_%d_%d", pane_idx, row_idx)
					lnew.text = (vr.is_first && dl_item.new_line > 0) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.new_line)) : ""
					lnew.style.size = {ui_px(32.0), ui_px(row_h, 1.0)}
					lnew.style.padding = {0, 0, 6.0, 0}
					lnew.style.font = {size_dp = 10.0, is_mono = true}
					lnew.style.text_color = sh.theme.line_number_color
					lnew.style.text_align = .Center_Right

					pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnpm_%d_%d", pane_idx, row_idx)
					pm.text = vr.is_first ? (k == '+' ? "+" : (k == '-' ? "−" : " ")) : " "
					pm.style.size = {ui_px(14.0), ui_px(row_h, 1.0)}
					pm.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
					pm.style.text_color = k == '+' ? sh.theme.status_green : (k == '-' ? sh.theme.status_red : sh.theme.text_muted_color)
					pm.style.text_align = .Center

					seg_txt := dl_item.text[vr.seg_start:vr.seg_end]
					cd := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnc_%d_%d", pane_idx, row_idx)
					cd.text = ui_frame_string(&sh.ui, seg_txt)
					cd.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
					cd.style.padding = {4.0, 0, 8.0, 0}
					cd.style.font = code_font
					cd.style.text_color = sh.theme.foreground
					cd.style.text_align = .Center_Left
					ui_pop_parent(&sh.ui)
				}
			}

			bot_h := total_h - dcache.y_offsets[last_row]
			if bot_h > 0.5 {
				bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_vsp_bot_%d", pane_idx)
				bsp.style.size = {ui_pct(1.0, 0.0), ui_px(bot_h, 1.0)}
			}
			ui_pop_parent(&sh.ui) // vlist

			if store.git_diff_truncated {
				build_pane_notice_banner(sh, fmt.tprintf("##diff_trunc_%d", pane_idx), shell_tr(sh, .Changes_Patch_Cut), sh.theme.status_yellow)
			}
		} else if len(shown_path) > 0 {
			// Binary or no-text-change explanation (never blank!)
			is_bin := false
			for cf in store.git_changed_files {
				if cf.path == shown_path {
					is_bin = cf.binary
					break
				}
			}
			msg_key: I18n_Key = is_bin ? .Changes_Binary : .Changes_No_Text_Change
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##diff_notext_%d", pane_idx),
				.File_Text, sh.theme.text_muted_color,
				shell_tr(sh, msg_key),
				fill_height = false,
			)
		}
	}

	ui_scroll_end(&sh.ui)
}

// ============================================================================
// FilesPane (K2, K4, K7, L2, L4, L5, L6, L7: Live files.tree + files.read, directory nav, virtualized viewer)
// ============================================================================

build_files_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.files.pane") : proto.route_home()
	ft_status := proto.store_topic_status(store, .Files_Tree)
	ft_error := proto.store_topic_error(store, .Files_Tree)

	// State 1: Disconnected
	if !store.connected || !store.hello_valid {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_off_%d", pane_idx),
			.Alert_Circle, sh.theme.text_muted_color,
			shell_tr(sh, .Status_Not_Connected),
			shell_tr(sh, .Rail_Waiting_Connection),
			classic_route = classic_target,
		)
		return
	}

	// L6: Connected, but no active session (e.g., Project route)
	if len(store.active_session_id) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_nosess_%d", pane_idx),
			.Folder, sh.theme.text_muted_color,
			shell_tr(sh, .Pane_No_Session),
		)
		return
	}

	// L4: Always render the Header Bar (`36dp`) so Parent folder, path, Refresh, and Classic stay
	// accessible even when entering an unreadable or deleted subdirectory (`Failed` or `Unavailable`).
	cur_path := len(store.files_path) > 0 ? store.files_path : sh.files_browse_path
	root_for_session := (len(store.files_root_session) == 0 || store.files_root_session == store.active_session_id) ? store.files_root_path : ""
	can_up := files_can_go_up(cur_path, root_for_session)

	hdr := ui_make_box_f(&sh.ui, {}, "##files_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {8.0, 0, 8.0, 0}
	hdr.style.gap = 6.0
	ui_push_parent(&sh.ui, hdr)

	if can_up {
		up_sig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##files_up_%d", pane_idx), shell_tr(sh, .Files_Up_Folder), .Chevron_Left, .Ghost, .Small)
		if up_sig.clicked {
			parent := files_parent_path(cur_path, root_for_session)
			shell_set_files_browse_path(sh, store, parent)
		}
	}

	fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_hic_%d", pane_idx)
	fic.icon = .Folder_Open
	fic.icon_size = 14.0
	fic.icon_color = sh.theme.accent_color
	fic.style.size = {ui_px(15.0), ui_px(15.0)}

	bc := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_bc_%d", pane_idx)
	bc.text = ui_frame_string(&sh.ui, len(cur_path) > 0 ? cur_path : shell_tr(sh, .Files_Working_Folder))
	bc.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	bc.style.font = {size_dp = 11.0, is_mono = len(cur_path) > 0}
	bc.style.text_color = sh.theme.text_color

	refresh_flags: UI_Box_Flags = ft_status == .Loading ? {.Disabled} : {}
	ref_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##files_refresh_%d", pane_idx), .Rotate_CCW, shell_tr(sh, .Common_Refresh), 26.0, extra_flags = refresh_flags)
	if ref_sig.clicked {
		shell_request_topic_retry(sh, .Files_Tree)
		sh.effects.dirty = true
	}

	cls_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##files_classic_%d", pane_idx), .Sparkles, shell_tr(sh, .Classic_Open), 26.0)
	if cls_sig.clicked {
		open_in_classic(sh, store, classic_target)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)
	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##files_div_%d", pane_idx), true, true)

	// State 3: Subscription failure (content area only — header stays above!)
	if ft_status == .Failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Files_Load_Failed),
			detail = ft_error,
			retry_topics = {.Files_Tree},
			classic_route = classic_target,
		)
		return
	}

	// L4 + L7: Unavailable (offline / permission denied / folder read failed) uses `files.load_failed` + raw error
	if proto.store_topic_showable(store, .Files_Tree) && store.files_state == .Unavailable {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_unavail_%d", pane_idx),
			.Alert_Circle, sh.theme.status_yellow,
			shell_tr(sh, .Files_Load_Failed),
			detail = store.files_error,
			retry_topics = {.Files_Tree},
			classic_route = classic_target,
		)
		return
	}

	// State 2: Initial loading
	if proto.store_topic_waiting(store, .Files_Tree) && len(store.files_entries) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
		)
		return
	}

	// Body: Left directory listing + Right file viewer
	body := ui_make_box_f(&sh.ui, {}, "##files_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left Directory Listing (`196dp`)
	tree := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_tree_%d", pane_idx)
	tree.style.size = {ui_px(196.0, 1.0), ui_pct(1.0, 0.0)}
	tree.style.direction = .Y
	tree.style.padding = {6.0, 6.0, 6.0, 6.0}
	tree.style.gap = 1.0
	tree.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(&sh.ui, tree)
	ui_push_parent(&sh.ui, tree)

	if len(store.files_entries) == 0 {
		// State 4: Genuinely empty folder
		emp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##files_empty_%d", pane_idx)
		emp.text = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Empty_Folder))
		emp.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		emp.style.padding = {8.0, 12.0, 8.0, 8.0}
		emp.style.font = {size_dp = 11.0}
		emp.style.text_color = sh.theme.text_muted_color
	} else {
		for fe, ni in store.files_entries {
			is_dir := fe.kind == "dir" || fe.kind == "directory"
			is_sel := !is_dir && len(store.open_file_path) > 0 && store.open_file_path == fe.path
			r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_nd_%d_%d", pane_idx, ni)
			r.role = .Button
			r.aria.label = ui_frame_string(&sh.ui, fe.name)
			r.aria.selected = is_sel
			r.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			r.style.direction = .X
			r.style.align = {.Start, .Center}
			r.style.padding = {6.0, 0, 6.0, 0}
			r.style.gap = 6.0
			r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			r.style.cursor = .Pointer
			sig := ui_signal_from_box(&sh.ui, r)
			r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.06 * r.hot_t)
			if sig.clicked {
				if is_dir {
					shell_set_files_browse_path(sh, store, fe.path)
				} else {
					shell_set_selected_file_name(sh, fe.name)
					_ = shell_request_file_read(sh, store, fe.path)
				}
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

		// K1: Show remaining hidden count when upstream `total` exceeds listed page size.
		if store.files_has_total && store.files_total > len(store.files_entries) {
			rem := store.files_total - len(store.files_entries)
			more_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##ft_more_%d", pane_idx)
			more_lbl.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Files_More_Hidden_One, .Files_More_Hidden_Other, rem))
			more_lbl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			more_lbl.style.padding = {6.0, 8.0, 6.0, 6.0}
			more_lbl.style.font = {size_dp = 10.5}
			more_lbl.style.text_color = sh.theme.text_muted_color
		}
	}
	ui_pop_parent(&sh.ui) // tree

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##files_vdiv_%d", pane_idx), false, true)

	// Right File Viewer (`files.read` + K7 virtualized lines)
	viewer := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_viewer_%d", pane_idx)
	viewer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	viewer.style.direction = .Y
	viewer.style.padding = {0, 6.0, 0, 12.0}
	viewer.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(&sh.ui, viewer)
	ui_push_parent(&sh.ui, viewer)

	switch store.open_file_status {
	case .Disconnected:
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_nofile_%d", pane_idx),
			.File_Text, sh.theme.text_muted_color,
			shell_tr(sh, .Files_No_File),
		)

	case .Loading:
		if len(store.open_file_path) > 0 {
			fbar := ui_make_box_f(&sh.ui, {}, "##files_fbar_l_%d", pane_idx)
			fbar.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			fbar.style.direction = .X
			fbar.style.align = {.Start, .Center}
			fbar.style.padding = {12.0, 0, 12.0, 0}
			ui_push_parent(&sh.ui, fbar)
			fn_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_l_name_%d", pane_idx)
			fn_lbl.text = ui_frame_string(&sh.ui, store.open_file_path)
			fn_lbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fn_lbl.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
			fn_lbl.style.text_color = sh.theme.text_color
			ui_pop_parent(&sh.ui)
		}
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_read_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
		)

	case .Failed:
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_read_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Files_Read_Failed),
			detail = store.open_file_error,
			retry_file_read = len(store.open_file_req_path) > 0,
			classic_route = classic_target,
		)

	case .Ready:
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
				fn_lbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
				fn_lbl.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
				fn_lbl.style.text_color = sh.theme.text_color
			}
			if len(store.open_file_language) > 0 {
				_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##files_lang_%d", pane_idx), store.open_file_language, .Neutral)
			}
			ui_pop_parent(&sh.ui)
		}

		if store.open_file_too_large {
			// L2: Files exceeding upstream `FILES_TEXT_MAX` (1 MiB) show `files.too_large` + formatted size + Classic entry.
			size_detail := store.open_file_size > 0 ? fmt.tprintf("%s: %s", shell_tr(sh, .Common_Size), format_file_size(store.open_file_size)) : ""
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##files_large_%d", pane_idx),
				.File_Text, sh.theme.text_muted_color,
				shell_tr(sh, .Files_Too_Large),
				detail = size_detail,
				classic_route = classic_target,
			)
		} else if store.open_file_binary {
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##files_bin_%d", pane_idx),
				.File_Text, sh.theme.text_muted_color,
				shell_tr(sh, .Files_Binary),
				classic_route = classic_target,
			)
		} else {
			if store.open_file_truncated {
				build_pane_notice_banner(sh, fmt.tprintf("##files_trunc_%d", pane_idx), shell_tr(sh, .Files_Truncated), sh.theme.status_yellow)
			}

			// K7: Virtualized File Code Viewer — uniform foreground color (no keyword guessing before S5)
			slot := clamp(pane_idx, 0, 1)
			fcache := &sh.virtual_file[slot]
			vlist := ui_make_box_f(&sh.ui, {}, "##files_vlist_%d", pane_idx)
			vlist.style.direction = .Y
			code_font := UI_Font_Spec{size_dp = 11.5, is_mono = true}
			row_w := !rect_is_empty(vlist.rect) ? rect_w(vlist.rect) : max(sh.win_w * 0.5 - 220.0, 220.0)
			code_avail_w := max(48.0, row_w - 38.0 - 12.0)

			if fcache.rev != store.open_file_rev {
				viewer.scroll.y = 0
				viewer.scroll_target.y = 0
				fcache.prev_scroll_y = 0
			}
			virtual_file_cache_sync(fcache, &sh.ui, store.open_file_content, store.open_file_rev, code_avail_w, code_font)
			cur_lsig := Virtual_Layout_Sig{
				win_w       = sh.win_w,
				rail_w      = sh.rail_width,
				split_ratio = sh.panes.divider.ratio,
				split_count = sh.panes.split_count,
				zoomed      = sh.panes.zoomed,
			}
			if (rect_is_empty(vlist.rect) || fcache.layout_sig != cur_lsig) && len(fcache.lines) > 0 {
				fcache.layout_sig = cur_lsig
				sh.effects.dirty = true
			}

			total_h := len(fcache.y_offsets) > 0 ? fcache.y_offsets[len(fcache.y_offsets) - 1] : 0.0
			vlist.style.size = {ui_pct(1.0, 0.0), ui_px(total_h, 1.0)}
			vis_y0, vis_y1 := virtual_compute_viewport_y(viewer, vlist, &fcache.prev_scroll_y, sh.win_h)
			first_ln, last_ln := virtual_visible_range(fcache.y_offsets[:], vis_y0, vis_y1)

			ui_push_parent(&sh.ui, vlist)
			top_h := first_ln > 0 ? fcache.y_offsets[first_ln] : 0.0
			if top_h > 0.5 {
				tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_vsp_top_%d", pane_idx)
				tsp.style.size = {ui_pct(1.0, 0.0), ui_px(top_h, 1.0)}
			}

			for vi := first_ln; vi < last_ln; vi += 1 {
				span := fcache.lines[vi]
				row_h := fcache.y_offsets[vi + 1] - fcache.y_offsets[vi]
				line_txt := store.open_file_content[span.start:span.end]
				build_code_line(&sh.ui, &sh.theme, pane_idx, vi, span.is_first ? int(span.source_line) : 0, line_txt, row_h, code_font)
			}

			bot_h := total_h - fcache.y_offsets[last_ln]
			if bot_h > 0.5 {
				bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_vsp_bot_%d", pane_idx)
				bsp.style.size = {ui_pct(1.0, 0.0), ui_px(bot_h, 1.0)}
			}
			ui_pop_parent(&sh.ui) // vlist
		}
	}

	ui_pop_parent(&sh.ui) // viewer
	ui_pop_parent(&sh.ui) // body
}

@(private)
build_code_line :: proc(ctx: ^UI_Context, theme: ^Theme, pane_idx, visual_idx, line_num: int, text: string, row_h: f32, code_font: UI_Font_Spec) {
	row := ui_make_box_f(ctx, {}, "##cln_%d_%d", pane_idx, visual_idx)
	row.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	ui_push_parent(ctx, row)

	nbox := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##clnn_%d_%d", pane_idx, visual_idx)
	nbox.text = line_num > 0 ? ui_frame_string(ctx, fmt.tprintf("%d", line_num)) : ""
	nbox.style.size = {ui_px(38.0), ui_px(row_h, 1.0)}
	nbox.style.padding = {0, 0, 10.0, 0}
	nbox.style.font = {size_dp = 10.5, is_mono = true}
	nbox.style.text_color = theme.line_number_color
	nbox.style.text_align = .Center_Right

	cbox := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##clnc_%d_%d", pane_idx, visual_idx)
	cbox.text = ui_frame_string(ctx, text)
	cbox.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
	cbox.style.padding = {0, 0, 12.0, 0}
	cbox.style.font = code_font
	cbox.style.text_color = theme.foreground
	cbox.style.text_align = .Center_Left
	ui_pop_parent(ctx)
}

// ============================================================================
// TerminalsPane (K2, K5: Five states + unavailable; non-clickable real list + Classic screen card)
// ============================================================================

build_terminals_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.terminals.pane") : proto.route_home()
	tm_status := proto.store_topic_status(store, .Terminals_List)
	tm_error := proto.store_topic_error(store, .Terminals_List)

	// State 1: Disconnected
	if !store.connected || !store.hello_valid {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_off_%d", pane_idx),
			.Alert_Circle, sh.theme.text_muted_color,
			shell_tr(sh, .Status_Not_Connected),
			shell_tr(sh, .Rail_Waiting_Connection),
			classic_route = classic_target,
		)
		return
	}

	// L6: Connected, but no active session
	if len(store.active_session_id) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_nosess_%d", pane_idx),
			.Terminal, sh.theme.text_muted_color,
			shell_tr(sh, .Pane_No_Session),
		)
		return
	}

	// State 2: Loading
	if proto.store_topic_waiting(store, .Terminals_List) && len(store.terminals) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
			classic_route = classic_target,
		)
		return
	}

	// State 3: Subscription failure
	if tm_status == .Failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Terminals_Load_Failed),
			detail = tm_error,
			retry_topics = {.Terminals_List},
			classic_route = classic_target,
		)
		return
	}

	// Unavailable (no usable machines or unreachable) with Retry
	if proto.store_topic_showable(store, .Terminals_List) && store.terminals_state == .Unavailable {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_unavail_%d", pane_idx),
			.Alert_Circle, sh.theme.status_yellow,
			shell_tr(sh, .Terminals_Nowhere),
			retry_topics = {.Terminals_List},
			classic_route = classic_target,
		)
		return
	}

	// State 4: Genuinely empty (at least one reachable machine returned 0 terminals)
	if len(store.terminals) == 0 {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##term_empty_%d", pane_idx),
			.Terminal, sh.theme.text_muted_color,
			shell_tr(sh, .Terminals_Empty),
			retry_topics = {.Terminals_List},
			classic_route = classic_target,
		)
		return
	}

	// State 5: Content — Classic screen card + Right non-clickable terminal list
	body := ui_make_box_f(&sh.ui, {}, "##term_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_term_scr_%d", pane_idx),
		shell_tr(sh, .Terminals_Title),
		shell_tr(sh, .Classic_Terminal_Screen_Note),
		classic_target,
	)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##term_vdiv_%d", pane_idx), false, true)

	// Right Terminal List Sidebar (`176dp`): rows are informational only (NOT clickable/hoverable)
	tlist := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##term_list_%d", pane_idx)
	tlist.style.size = {ui_px(176.0, 1.0), ui_pct(1.0, 0.0)}
	tlist.style.direction = .Y
	tlist.style.padding = {8.0, 8.0, 8.0, 8.0}
	tlist.style.gap = 4.0
	tlist.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(&sh.ui, tlist)
	ui_push_parent(&sh.ui, tlist)

	for tm, ti in store.terminals {
		r := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##tm_r_%d_%d", pane_idx, ti)
		r.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		r.style.direction = .Y
		r.style.padding = {8.0, 6.0, 8.0, 6.0}
		r.style.gap = 3.0
		r.style.border_radius = {5.0, 5.0, 5.0, 5.0}
		r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.04)
		r.style.border_color = sh.theme.hairline_color
		r.style.border_width = 1.0
		ui_push_parent(&sh.ui, r)

		top := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tm_top_%d_%d", pane_idx, ti)
		top.style.size = {ui_pct(1.0, 0.0), ui_px(18.0, 1.0)}
		top.style.direction = .X
		top.style.align = {.Start, .Center}
		top.style.gap = 6.0
		ui_push_parent(&sh.ui, top)

		tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tm_ic_%d_%d", pane_idx, ti)
		tic.icon = .Terminal
		tic.icon_size = 13.0
		tic.icon_color = tm.running ? sh.theme.text_color : sh.theme.text_muted_color
		tic.style.size = {ui_px(14.0), ui_px(14.0)}

		tl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tm_l_%d_%d", pane_idx, ti)
		tl.text = ui_frame_string(&sh.ui, len(tm.title) > 0 ? tm.title : tm.id)
		tl.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		tl.style.font = {size_dp = 11.0, weight = 600}
		tl.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)

		st_row := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tm_sr_%d_%d", pane_idx, ti)
		st_row.style.size = {ui_pct(1.0, 0.0), ui_px(16.0, 1.0)}
		st_row.style.direction = .X
		st_row.style.align = {.Start, .Center}
		st_row.style.gap = 5.0
		ui_push_parent(&sh.ui, st_row)

		rd := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##tm_d_%d_%d", pane_idx, ti)
		rd.style.size = {ui_px(6.0), ui_px(6.0)}
		rd.style.border_radius = {3.0, 3.0, 3.0, 3.0}
		rd.style.background_color = tm.running ? sh.theme.status_green : sh.theme.text_muted_color

		sl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##tm_sl_%d_%d", pane_idx, ti)
		sl.text = ui_frame_string(&sh.ui, shell_tr(sh, tm.running ? .Terminals_Running : .Terminals_Exited))
		sl.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
		sl.style.font = {size_dp = 10.0}
		sl.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)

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
