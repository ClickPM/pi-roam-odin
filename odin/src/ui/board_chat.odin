package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Board 1: Chat / Transcript Pane & Composer
// - Chat / Transcript Pane: real transcript entries with Copy (clipboard), Quote (into Composer),
//   collapsible Thinking & Tool cards, Share (opens session in Classic), inline request cards,
//   queued messages, and flagship Composer with native CJK IME, Stop, Send Mode, and Model/Thinking selectors.

@(private)
anchor_matches_transcript_entry :: proc(anchor: proto.Inbox_Anchor, session_id, transcript_conv, entry_id: string) -> bool {
	if len(session_id) == 0 || len(entry_id) == 0 do return false
	if anchor.session != session_id || anchor.entry_id != entry_id do return false
	if len(anchor.conversation) == 0 || len(transcript_conv) == 0 do return false
	return anchor.conversation == transcript_conv
}

// Custom draw data for the 3-dot subagent working mark (`4x4` squares, `1dp` gap).
Dock_Dots_Draw_Data :: struct {
	alphas: [3]f32,
}

@(private)
ui_dock_dots_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Dock_Dots_Draw_Data)(box.custom_user)
	if d == nil do return
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	colors := [3]Color{COLOR_PI_DOT_SKY, COLOR_PI_DOT_CORAL, COLOR_PI_DOT_GOLD}
	cy := math.round((r.y0 + r.y1 - 4.0) * 0.5)
	for i in 0 ..< 3 {
		x0 := math.round(r.x0 + f32(i) * 5.0)
		dr := Rect{x0, cy, x0 + 4.0, cy + 4.0}
		a := clamp(d.alphas[i], 0.0, 1.0) * box.draw_opacity
		dl_push_rect(dl, dr, color_with_alpha(colors[i], a), 0.0, clip)
	}
}

@(private)
ui_transcript_fade_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	theme := (^Theme)(box.custom_user)
	if theme == nil do return
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	top_col := color_with_alpha(theme.background, 0.0)
	bot_col := color_with_alpha(theme.background, 1.0 * box.draw_opacity)
	dl_push_rect_gradient_v(dl, r, top_col, bot_col, {0, 0, 0, 0}, clip)
}

@(private)
composer_current_width_dp :: proc(sh: ^Shell, store: ^proto.Stream_Store, wrap: ^UI_Box) -> f32 {
	// Derive current-frame Composer width directly from pane geometry so breakpoints match on frame 1 and during resize.
	vp := shell_panes_visible(sh, store)
	avail := max(0.0, sh.win_w - shell_effective_rail_width(sh, store) - PANE_MARGIN_DP)
	pane_w := avail
	if vp.show_two {
		left_weight, bounds := shell_effective_split_weights(sh, store)
		chat_in_group_1 := sh.panes.groups[1].active_tab == .Chat && sh.panes.groups[0].active_tab != .Chat
		pane_w = chat_in_group_1 ? bounds.avail_inner_w * (1.0 - left_weight) : bounds.avail_inner_w * left_weight
	}
	est := min(f32(760.0), max(f32(0.0), pane_w - 28.0))
	if est > 0.0 do return est
	if wrap != nil && rect_w(wrap.rect) > 1.0 do return rect_w(wrap.rect)
	return 760.0
}

build_chat_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	has_dock := len(store.active_session_id) > 0
	sh.transcript_has_dock = has_dock

	// Wrapper holding the scrollable transcript (extending down to Composer's top edge),
	// the 64dp bottom fade, the floating Dock (8dp above Composer), and the Scroll-to-Bottom button.
	tr_wrap := ui_make_box_s(&sh.ui, "##transcript_wrap", {})
	tr_wrap.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	tr_wrap.style.direction = .Y
	ui_push_parent(&sh.ui, tr_wrap)

	// Scrollable Transcript Stream (`max 760dp` centered column; 52dp bottom reserve when Dock floats above Composer)
	tr_scroll := ui_scroll_begin(&sh.ui, "##transcript_scroll", {20.0, 14.0, 20.0, has_dock ? 52.0 : 10.0}, 10.0)
	// D2: Restore reader scroll position when `##transcript_scroll` is rebuilt for the same session
	// (after switching tabs/routes, splitting, zooming, or closing modals) so frame 1 lands in place.
	if tr_scroll.first_frame_touched == sh.ui.frame_index && !sh.transcript_scroll_reset_next && sh.transcript_scroll_mode != .Follow_Bottom {
		tr_scroll.scroll.y = sh.transcript_prev_scroll_y
		tr_scroll.scroll_target.y = sh.transcript_prev_scroll_y
	}
	sh.transcript_pre_layout_target_y = tr_scroll.scroll_target.y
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
		// Keep transcript caches synced with the active session (clears on session switch).
		shell_prune_transcript_caches(sh, store, prune_missing = false)
		for entry, idx in store.transcript_entries {
			is_jump_target := sh.pending_jump.active &&
			   store.active_session_id == sh.pending_jump.session_id &&
			   len(entry.id) > 0 && entry.id == sh.pending_jump.entry_id &&
			   (len(sh.pending_jump.conversation) == 0 || (len(store.transcript_conv) > 0 && sh.pending_jump.conversation == store.transcript_conv))
			entry_box := build_transcript_entry_box(sh, store, entry, idx, tr_scroll, is_jump_target, now_s)
			ek := len(entry.id) > 0 ? entry.id : fmt.tprintf("__idx_%d", idx)
			append(&sh.transcript_rows, Transcript_Row_Ref{
				anchor = ui_frame_string(&sh.ui, fmt.tprintf("e:%s", ek)),
				box    = entry_box,
			})
			if is_jump_target {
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

	// S6-B B9: 64dp vertical fade at transcript bottom (transparent -> solid background),
	// leaving 10dp on the right for the scrollbar; above transcript content, below Dock, never blocks clicks.
	ui_push_layer(&sh.ui, LAYER_MAIN + 1)
	fade_box := ui_make_box_s(&sh.ui, "##transcript_bottom_fade", {.Float_X, .Float_Y, .No_Touchy})
	fade_box.style.size = {ui_px(1.0, 1.0), ui_px(64.0, 1.0)}
	fade_box.custom_draw = ui_transcript_fade_custom_draw
	fade_box.custom_user = &sh.theme
	sh.transcript_fade_box = fade_box

	// S6-B B9: Floating Dock 8dp above Composer top edge, horizontally aligned with Composer (max 760dp, 14dp side pad).
	if has_dock {
		dock_outer := ui_make_box_s(&sh.ui, "##chat_dock_outer", {.Float_X, .Float_Y, .No_Touchy})
		dock_outer.float_pos = {0.0, max(0.0, rect_h(tr_scroll.rect) - 32.0)}
		dock_outer.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		dock_outer.style.padding = {14.0, 0.0, 14.0, 0.0}
		dock_outer.style.direction = .Y
		dock_outer.style.align = {.Center, .Start}
		sh.transcript_dock_outer = dock_outer
		ui_push_parent(&sh.ui, dock_outer)

		dock_row := ui_make_box_s(&sh.ui, "##chat_dock", {.No_Touchy})
		dock_row.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		dock_row.style.max_size = {760.0, 24.0}
		dock_row.style.direction = .X
		dock_row.style.align = {.Start, .Center}
		dock_row.style.gap = 6.0
		ui_push_parent(&sh.ui, dock_row)

		dock_matches := store.session_dock.session == store.active_session_id
		solid_bg := color_with_alpha(sh.theme.background, 1.0)
		solid_hover := color_with_alpha(sh.theme.surface_hover_color, 1.0)

		// Left: Subagents capsule (shown only when total > 0)
		if dock_matches && store.session_dock.has_subagents && store.session_dock.subagents.total > 0 {
			sub := store.session_dock.subagents
			if sub.running > 0 {
				sh.dock_pulse_running_this_frame = true
			}
			// Compute 3-dot pulse alphas (1.4s period, 0.15s stagger, min alpha 0.35; static when resting/unfocused).
			dot_alphas := [3]f32{1.0, 1.0, 1.0}
			if sub.running > 0 && sh.window_focused && !sh.ui.animations_disabled {
				elapsed := max(0.0, now_s - sh.dock_pulse_start_s)
				for i in 0 ..< 3 {
					shifted := elapsed - f64(i) * DOCK_PULSE_STAGGER_S
					rem := math.mod(shifted, DOCK_PULSE_PERIOD_S)
					if rem < 0 do rem += DOCK_PULSE_PERIOD_S
					phase := rem / DOCK_PULSE_PERIOD_S
					wave := 0.5 + 0.5 * f32(math.cos(2.0 * math.PI * phase))
					dot_alphas[i] = DOCK_PULSE_MIN_ALPHA + (1.0 - DOCK_PULSE_MIN_ALPHA) * wave
				}
			}
			sh.dock_dots_draw_data.alphas = dot_alphas

			has_only_name := sub.total == 1 && len(sub.name) > 0
			title_str := has_only_name ? sub.name : shell_tr(sh, .Composer_Subagents_Title)
			quiet := has_only_name && sub.running == 0 && sub.failed == 0

			first_word := ""
			failed_word := ""
			if !quiet {
				if sub.running > 0 {
					first_word = shell_tr_fmt(sh, .Composer_Subagents_Running_Count, {{key = "count", value = fmt.tprintf("%d", sub.running)}})
				} else {
					first_word = fmt.tprintf("%d", sub.total)
				}
				if sub.failed > 0 {
					failed_word = shell_tr_fmt(sh, .Composer_Subagents_Failed_Count, {{key = "count", value = fmt.tprintf("%d", sub.failed)}})
				}
			}

			sub_aria := title_str
			if !quiet {
				counts_aria := len(failed_word) > 0 ? fmt.tprintf("%s, %s", first_word, failed_word) : first_word
				sub_aria = shell_tr_fmt(sh, .Composer_Subagents_Summary_Label, {
					{key = "title", value = title_str},
					{key = "counts", value = counts_aria},
				})
			}

			sbtn := ui_make_box_s(&sh.ui, "##dock_subagents", {.Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Border, .Draw_Outline})
			sbtn.role = .Button
			sbtn.aria.label = ui_frame_string(&sh.ui, sub_aria)
			sbtn.style.size = {ui_children_sum(0.0), ui_px(24.0, 1.0)}
			sbtn.style.max_size = {460.0, 24.0}
			sbtn.style.direction = .X
			sbtn.style.align = {.Start, .Center}
			sbtn.style.padding = {8.0, 0.0, 8.0, 0.0}
			sbtn.style.gap = 6.0
			sbtn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			sbtn.style.border_width = 1.0
			sbtn.style.border_color = sh.theme.divider_color
			sbtn.style.cursor = .Pointer
			ssig := ui_signal_from_box(&sh.ui, sbtn)
			sbtn.style.background_color = color_lerp(solid_bg, solid_hover, sbtn.hot_t)
			sbtn.style.outline_color = ssig.focused ? sh.theme.outline_color : Color{}
			if ssig.clicked {
				shell_open_session_info_tab(sh, .Tasks)
			}
			ui_push_parent(&sh.ui, sbtn)

			dots := ui_make_box_s(&sh.ui, "##dock_sub_dots", {.No_Touchy})
			dots.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			dots.custom_draw = ui_dock_dots_custom_draw
			dots.custom_user = &sh.dock_dots_draw_data

			sub_fg := color_lerp(sh.theme.text_muted_color, sh.theme.text_color, sbtn.hot_t)
			slbl := ui_make_box_s(&sh.ui, "##dock_sub_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
			slbl.text = ui_frame_string(&sh.ui, title_str)
			slbl.style.size = {ui_text_sz(0, 0.0), ui_px(18.0)}
			slbl.style.font = {size_dp = 11.5}
			slbl.style.text_color = sub_fg
			slbl.style.text_align = .Center_Left

			if !quiet {
				sep1 := ui_make_box_s(&sh.ui, "##dock_sub_sep", {.Draw_Text, .No_Touchy})
				sep1.text = ui_frame_string(&sh.ui, "·")
				sep1.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				sep1.style.font = {size_dp = 11.5}
				sep1.style.text_color = sub_fg
				sep1.style.text_align = .Center_Left

				clbl := ui_make_box_s(&sh.ui, "##dock_sub_cnt", {.Draw_Text, .No_Touchy})
				clbl.text = ui_frame_string(&sh.ui, first_word)
				clbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				clbl.style.font = {size_dp = 11.5}
				clbl.style.text_color = sub_fg
				clbl.style.text_align = .Center_Left
			}

			if len(failed_word) > 0 {
				sep := ui_make_box_s(&sh.ui, "##dock_sub_fsep", {.Draw_Text, .No_Touchy})
				sep.text = ui_frame_string(&sh.ui, "·")
				sep.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				sep.style.font = {size_dp = 11.5}
				sep.style.text_color = sub_fg
				sep.style.text_align = .Center_Left

				flbl := ui_make_box_s(&sh.ui, "##dock_sub_fail", {.Draw_Text, .No_Touchy})
				flbl.text = ui_frame_string(&sh.ui, failed_word)
				flbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				flbl.style.font = {size_dp = 11.5}
				flbl.style.text_color = sh.theme.status_red
				flbl.style.text_align = .Center_Left
			}
			ui_pop_parent(&sh.ui) // sbtn
		}

		sp := ui_make_box_s(&sh.ui, "##chat_dock_sp", {.No_Touchy})
		sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

		// Right: Elevations capsule (shown only when elevations > 0)
		if dock_matches && store.session_dock.has_elevations && store.session_dock.elevations > 0 {
			cnt_str := fmt.tprintf("%d", store.session_dock.elevations)
			ebtn := ui_make_box_s(&sh.ui, "##dock_elevations", {.Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Border, .Draw_Outline})
			ebtn.role = .Button
			ebtn.aria.label = ui_frame_string(&sh.ui, shell_tr_count(sh, .Rail_Elevated_Admin_One, .Rail_Elevated_Admin_Other, store.session_dock.elevations))
			ebtn.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
			ebtn.style.direction = .X
			ebtn.style.align = {.Center, .Center}
			ebtn.style.padding = {8.0, 0.0, 8.0, 0.0}
			ebtn.style.gap = 4.0
			ebtn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			ebtn.style.border_width = 1.0
			ebtn.style.border_color = sh.theme.divider_color
			ebtn.style.cursor = .Pointer
			esig := ui_signal_from_box(&sh.ui, ebtn)
			ebtn.style.background_color = color_lerp(solid_bg, solid_hover, ebtn.hot_t)
			ebtn.style.outline_color = esig.focused ? sh.theme.outline_color : Color{}
			if esig.clicked {
				open_in_classic(sh, store, proto.route_session(store.active_session_id))
				sh.effects.dirty = true
			}
			ui_push_parent(&sh.ui, ebtn)

			eic := ui_make_box_s(&sh.ui, "##dock_elev_ic", {.No_Touchy})
			eic.icon = .Zap
			eic.icon_size = 12.5
			eic.icon_color = sh.theme.text_color
			eic.style.size = {ui_px(13.0), ui_px(13.0)}

			elbl := ui_make_box_s(&sh.ui, "##dock_elev_lbl", {.Draw_Text, .No_Touchy})
			elbl.text = ui_frame_string(&sh.ui, cnt_str)
			elbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			elbl.style.font = {size_dp = 11.5}
			elbl.style.text_color = sh.theme.text_color
			elbl.style.text_align = .Center_Left
			ui_pop_parent(&sh.ui) // ebtn
		}

		// Right: Share capsule (`user-plus` icon + Share label, opens session in Classic)
		sh_btn := ui_make_box_s(&sh.ui, "##dock_share", {.Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Border, .Draw_Outline})
		sh_btn.role = .Button
		sh_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Share))
		sh_btn.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
		sh_btn.style.direction = .X
		sh_btn.style.align = {.Center, .Center}
		sh_btn.style.padding = {8.0, 0.0, 8.0, 0.0}
		sh_btn.style.gap = 6.0
		sh_btn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		sh_btn.style.border_width = 1.0
		sh_btn.style.border_color = sh.theme.divider_color
		sh_btn.style.cursor = .Pointer
		sh_sig := ui_signal_from_box(&sh.ui, sh_btn)
		sh_btn.style.background_color = color_lerp(solid_bg, solid_hover, sh_btn.hot_t)
		sh_btn.style.outline_color = sh_sig.focused ? sh.theme.outline_color : Color{}
		if sh_sig.clicked {
			open_in_classic(sh, store, proto.route_session(store.active_session_id))
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, sh_btn)

		sh_fg := color_lerp(sh.theme.text_muted_color, sh.theme.text_color, sh_btn.hot_t)
		sh_ic := ui_make_box_s(&sh.ui, "##dock_share_ic", {.No_Touchy})
		sh_ic.icon = .User_Plus
		sh_ic.icon_size = 12.5
		sh_ic.icon_color = sh_fg
		sh_ic.style.size = {ui_px(13.0), ui_px(13.0)}

		sh_lbl := ui_make_box_s(&sh.ui, "##dock_share_lbl", {.Draw_Text, .No_Touchy})
		sh_lbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Share))
		sh_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		sh_lbl.style.font = {size_dp = 11.5}
		sh_lbl.style.text_color = sh_fg
		sh_lbl.style.text_align = .Center_Left
		ui_pop_parent(&sh.ui) // sh_btn

		ui_pop_parent(&sh.ui) // dock_row
		ui_pop_parent(&sh.ui) // dock_outer
	}

	// C9/B9: Circular 28dp Scroll-to-Bottom button, centered 8dp above Dock (or 8dp above bottom without Dock).
	// Built at LAYER_MAIN + 1 so clicks never fall through to links underneath; final visibility,
	// fade alpha, and exact rect are synced on the same frame in `shell_sync_transcript_scroll`.
	stb_interactive := sh.transcript_scroll_mode == .Reader_Place && sh.transcript_stb_alpha > 0.01
	stb_flags: UI_Box_Flags = {.Float_X, .Float_Y, .Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Outline}
	if !stb_interactive {
		stb_flags += {.Hidden}
	}
	stb_btn := ui_make_box_s(&sh.ui, "##transcript_scroll_to_bottom", stb_flags)
	stb_btn.role = stb_interactive ? .Button : .None
	stb_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Scroll_To_Bottom))
	stb_btn.style.size = {ui_px(28.0, 1.0), ui_px(28.0, 1.0)}
	stb_btn.style.border_radius = {14.0, 14.0, 14.0, 14.0}
	stb_btn.style.border_width = 1.0
	stb_btn.style.border_color = sh.theme.divider_color
	stb_btn.style.shadow = UI_Shadow{
		offset      = {0, 2.0},
		blur_radius = 8.0,
		color       = Color{0, 0, 0, sh.theme.is_dark ? 0.34 : 0.16},
	}
	stb_btn.style.cursor = .Pointer
	stb_btn.icon = .Arrow_Down
	stb_btn.icon_size = 14.0
	stb_sig := ui_signal_from_box(&sh.ui, stb_btn)
	stb_base_bg := sh.theme.surface_color
	stb_hover_bg := sh.theme.surface_hover_color
	stb_bg := color_lerp(stb_base_bg, stb_hover_bg, stb_btn.hot_t)
	if stb_btn.active_t > 0.01 {
		stb_bg = color_lerp(stb_bg, sh.theme.overlay_tint_color, 0.14 * stb_btn.active_t)
	}
	stb_btn.style.background_color = stb_bg
	stb_btn.icon_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, stb_btn.hot_t)
	stb_btn.style.outline_color = stb_sig.focused ? sh.theme.outline_color : Color{}
	if stb_interactive && stb_sig.clicked {
		shell_start_transcript_glide(sh, now_s)
	}
	sh.transcript_stb_btn = stb_btn
	ui_pop_layer(&sh.ui)

	ui_pop_parent(&sh.ui) // tr_wrap

	// Bottom Composer container (transcript extends right to Composer top edge)
	dock := ui_make_box_s(&sh.ui, "##composer_dock", {})
	dock.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	dock.style.padding = {14.0, 0.0, 14.0, 8.0}
	dock.style.gap = 6.0
	dock.style.direction = .Y
	dock.style.align = {.Center, .Start}
	ui_push_parent(&sh.ui, dock)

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
	comp_card.style.padding = {12.0, 10.0, 8.0, 8.0}
	comp_card.style.gap = 6.0
	comp_card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	comp_card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
	comp_card.style.border_color = comp_active ? sh.theme.outline_color : sh.theme.divider_color
	comp_card.style.border_width = 1.0
	if !is_start {
		sh.composer_card_box = comp_card
	}
	csig := ui_signal_from_box(&sh.ui, comp_card)
	if csig.pressed && sh.ui.mouse_pressed[1] {
		shell_blur_inbox_answer(sh)
		sh.composer_focused = true
		sh.composer_restore_focus = false
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, comp_card)

	// S6-A A3: Multi-line editable text input (24dp single-line .. 180dp max / 40% short pane >= 64dp)
	pane_h := max(160.0, sh.win_h - sh.titlebar.height_dp - PANE_MARGIN_DP * 2.0)
	max_ed_h := editor_max_height_for_pane(pane_h)
	ed := ui_make_box_s(&sh.ui, "##composer_input", {.Text_Input, .Clickable, .Focusable, .Scroll_Y, .Clip})
	ed.role = .Textbox
	ed.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Message_Label))
	ed.aria.value_text = ui_frame_string(&sh.ui, ime.text_buffer_string(&sh.composer))
	ed.a11y_id = a11y.NODE_COMPOSER_INPUT
	ed.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	ed.style.min_size = {0, COMPOSER_MIN_H_DP}
	ed.style.max_size = {0, max_ed_h}
	ed.style.direction = .Y
	ed.style.padding = {0.0, 2.0, 10.0, 2.0}
	ed.style.cursor = .IBeam

	if sh.composer_editor.restore_scroll_y || ed.first_frame_touched == sh.ui.frame_index {
		ed.scroll.y = sh.composer_editor.scroll_y
		ed.scroll_target.y = sh.composer_editor.scroll_y
		sh.composer_editor.restore_scroll_y = false
	}

	ui_push_parent(&sh.ui, ed)
	ed_sp := ui_make_box_s(&sh.ui, "##composer_input_sp", {.No_Touchy})
	ed_sp.style.size = {ui_px(1.0, 1.0), ui_px(EDITOR_LINE_H_DP, 1.0)}
	ui_pop_parent(&sh.ui)

	esig := ui_signal_from_box(&sh.ui, ed)
	if esig.pressed && sh.ui.mouse_pressed[1] {
		shell_handle_editor_press(sh, store, &sh.composer_editor, &sh.composer, ed, is_composer = true, answer_req_id = "")
		comp_active = sh.composer_focused && !has_modal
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

	mention_spans: []Mention_Span = nil
	if !is_start && len(store.active_session_id) > 0 {
		sm := shell_get_session_mentions(sh, store.active_session_id)
		mention_highlight_cache_sync(&sh.composer_mention_cache, ime.text_buffer_string(&sh.composer), sh.composer.version, store.active_session_id, sm)
		mention_spans = sh.composer_mention_cache.spans[:]
	}

	sh.composer_editor.draw_data = Multiline_Editor_Draw_Data{
		state         = &sh.composer_editor,
		buf           = &sh.composer,
		comp          = comp_active ? &sh.ime_comp : nil,
		theme         = &sh.theme,
		placeholder   = ui_frame_string(&sh.ui, placeholder),
		font_size     = EDITOR_FONT_SIZE_DP,
		focused       = comp_active,
		caret_out     = comp_active ? &sh.live_caret : nil,
		mention_spans = mention_spans,
	}
	ed.measure_height = ui_multiline_editor_measure_height
	ed.measure_user = &sh.composer_editor.draw_data
	ed.custom_draw = ui_multiline_editor_custom_draw
	ed.custom_user = &sh.composer_editor.draw_data
	sh.composer_editor.last_box = ed
	sh.composer_text_rect = ed.rect

	// Composer Action Bar (`@` mention button in active sessions, spacer, Stop when busy, Send / Send Mode split button)
	cbar := ui_make_box_s(&sh.ui, "##composer_bar", {})
	cbar.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	cbar.style.direction = .X
	cbar.style.align = {.Start, .Center}
	cbar.style.gap = 3.0
	ui_push_parent(&sh.ui, cbar)

	// S6-C C7: `@` Mention files button (28x28, muted, disabled when disconnected; active Coding sessions only).
	if !is_start && len(store.active_session_id) > 0 {
		mention_disabled := !store.connected || !store.hello_valid
		m_flags: UI_Box_Flags = {.Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Outline}
		if mention_disabled do m_flags += {.Disabled}
		at_btn := ui_make_box_s(&sh.ui, "##composer_mention_btn", m_flags)
		at_btn.role = .Button
		at_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Mention_Files))
		at_btn.aria.disabled = mention_disabled
		at_btn.style.size = {ui_px(28.0, 1.0), ui_px(28.0, 1.0)}
		at_btn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		at_btn.style.cursor = mention_disabled ? .Default : .Pointer
		at_btn.icon = .At_Sign
		at_btn.icon_size = 16.0
		at_sig := ui_signal_from_box(&sh.ui, at_btn)
		if mention_disabled {
			at_btn.style.background_color = Color{}
			at_btn.icon_color = color_lerp(sh.theme.text_muted_color, sh.theme.surface_color, 0.50)
		} else {
			a: f32 = max(0.10 * at_btn.hot_t, 0.18 * at_btn.active_t)
			at_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, a)
			at_btn.icon_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, at_btn.hot_t)
		}
		at_btn.style.outline_color = at_sig.focused ? sh.theme.outline_color : Color{}
		if !mention_disabled && at_sig.clicked {
			shell_trigger_mention_button(sh, store)
		}
	}

	sp := ui_make_box_s(&sh.ui, "##comp_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	is_busy := store.transcript_run == .Busy && !is_start
	if is_busy {
		stop_disabled := !store.connected || !store.hello_valid || shell_is_stopping(sh, store.active_session_id)
		stop_flags: UI_Box_Flags = {.Clickable, .Hoverable, .Draw_Background}
		if stop_disabled do stop_flags += {.Disabled}
		stop_box := ui_make_box_s(&sh.ui, "##composer_stop", stop_flags)
		stop_box.role = .Button
		stop_box.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Stop))
		stop_box.aria.disabled = stop_disabled
		stop_box.a11y_id = a11y.NODE_BTN_STOP
		stop_box.style.size = {ui_children_sum(1.0), ui_px(28.0, 1.0)}
		stop_box.style.direction = .X
		stop_box.style.align = {.Center, .Center}
		stop_box.style.padding = {10.0, 0, 10.0, 0}
		stop_box.style.gap = 6.0
		stop_box.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		stop_box.style.cursor = stop_disabled ? .Default : .Pointer
		stop_sig := ui_signal_from_box(&sh.ui, stop_box)
		stop_fg: Color
		if stop_disabled {
			stop_box.style.background_color = Color{}
			stop_fg = color_lerp(sh.theme.text_muted_color, sh.theme.surface_color, 0.50)
		} else {
			a: f32 = max(0.10 * stop_box.hot_t, 0.18 * stop_box.active_t)
			stop_box.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, a)
			stop_fg = color_lerp(sh.theme.text_color, sh.theme.text_color, stop_box.hot_t)
		}
		ui_push_parent(&sh.ui, stop_box)
		stop_ic := ui_make_box_s(&sh.ui, "##composer_stop_ic", {.No_Touchy})
		stop_ic.icon = .Square_Stop
		stop_ic.icon_size = 12.0
		stop_ic.icon_color = stop_fg
		stop_ic.style.size = {ui_px(12.0), ui_px(12.0)}

		stop_lbl := ui_make_box_s(&sh.ui, "##composer_stop_lbl", {.Draw_Text, .No_Touchy})
		stop_lbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Stop))
		stop_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(28.0, 1.0)}
		stop_lbl.style.font = {size_dp = 11.0}
		stop_lbl.style.text_color = stop_fg
		stop_lbl.style.text_align = .Center_Left

		// B6: Show muted `Esc` hint only when pressing `Esc` will actually stop this run.
		if shell_esc_can_stop_run(sh, store) {
			esc_hint := ui_make_box_s(&sh.ui, "##composer_stop_esc", {.Draw_Text, .No_Touchy})
			esc_hint.text = ui_frame_string(&sh.ui, "Esc")
			esc_hint.style.size = {ui_text_sz(0, 1.0), ui_px(28.0, 1.0)}
			esc_hint.style.font = {size_dp = 11.0}
			esc_hint.style.text_color = sh.theme.text_muted_color
			esc_hint.style.text_align = .Center_Left
		}
		ui_pop_parent(&sh.ui)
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

	// A2 + S6-B B8: Composer bottom bar (left: Model & Thinking Level; right: Context ring, Cache Hit Rate, Cost).
	// Only on active Coding sessions, reserving 24dp before first snap.
	if !is_start && len(store.active_session_id) > 0 {
		foot := ui_make_box_s(&sh.ui, "##composer_footer", {})
		foot.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		foot.style.direction = .X
		foot.style.align = {.Start, .Center}
		foot.style.padding = {4.0, 0, 4.0, 0}
		foot.style.gap = 8.0
		ui_push_parent(&sh.ui, foot)

		// Left group takes remaining width and truncates the model name before right-side figures ever shrink.
		foot_left := ui_make_box_s(&sh.ui, "##composer_footer_left", {.Clip})
		foot_left.style.size = {ui_grow(1.0, 0.0), ui_px(24.0, 1.0)}
		foot_left.style.direction = .X
		foot_left.style.align = {.Start, .Center}
		foot_left.style.gap = 8.0
		ui_push_parent(&sh.ui, foot_left)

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
				mbtn.style.size = {ui_children_sum(0.0), ui_px(24.0, 1.0)}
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
				mch.style.size = {ui_px(12.0, 1.0), ui_px(12.0, 1.0)}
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
					tic.style.size = {ui_px(12.0, 1.0), ui_px(12.0, 1.0)}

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
					tch.style.size = {ui_px(12.0, 1.0), ui_px(12.0, 1.0)}
					ui_pop_parent(&sh.ui)
				}
			}
		}
		ui_pop_parent(&sh.ui) // foot_left

		// Right group: Context button, Cache Hit Rate, Cost (only when committed `usage` is present for active session)
		if store.transcript_has_usage && store.transcript_session == store.active_session_id {
			usage := store.transcript_usage
			comp_w := composer_current_width_dp(sh, store, wrap)
			show_cache := comp_w > 560.0
			show_cost := comp_w > 430.0

			ctx_limit := 0
			if store.models_session == store.active_session_id && store.models_has_current {
				cur_row, _, found := models_find_current(store)
				if found && cur_row.context_window > 0 {
					ctx_limit = cur_row.context_window
				}
			}

			figs := ui_make_box_s(&sh.ui, "##composer_figures", {})
			figs.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
			figs.style.direction = .X
			figs.style.align = {.End, .Center}
			figs.style.gap = 10.0
			ui_push_parent(&sh.ui, figs)

			// 1. Context button: 14dp ring + `124K/1M`, opens Session Info -> Overview
			has_ratio := usage.has_context_tokens && ctx_limit > 0
			ratio: f32 = has_ratio ? clamp(f32(usage.context_tokens) / f32(ctx_limit), 0.0, 1.0) : 0.0
			arc_col := sh.theme.accent_color
			if ratio >= 0.95 {
				arc_col = sh.theme.status_red
			} else if ratio >= 0.80 {
				arc_col = sh.theme.status_yellow
			}
			sh.composer_ctx_ring_data = Ring_Draw_Data{
				fraction  = ratio,
				track_col = color_with_alpha(sh.theme.text_muted_color, 0.25),
				arc_col   = arc_col,
				thickness = 2.0,
			}

			used_str := usage.has_context_tokens ? format_token_count(usage.context_tokens) : "–"
			limit_str := ctx_limit > 0 ? format_token_count(ctx_limit) : "–"
			ctx_display := fmt.tprintf("%s/%s", used_str, limit_str)
			ctx_aria: string
			if !usage.has_context_tokens {
				ctx_aria = shell_tr(sh, .Composer_Usage_Context_Unknown_Name)
			} else if ctx_limit > 0 {
				ctx_aria = shell_tr_fmt(sh, .Composer_Usage_Context_Figure_Name, {
					{key = "used", value = format_int_grouped(usage.context_tokens)},
					{key = "size", value = format_int_grouped(ctx_limit)},
				})
			} else {
				ctx_aria = shell_tr_fmt(sh, .Composer_Usage_Context_Figure_No_Size, {
					{key = "used", value = format_int_grouped(usage.context_tokens)},
				})
			}

			ctx_btn := ui_make_box_s(&sh.ui, "##composer_ctx_btn", {.Clickable, .Hoverable, .Focusable, .Draw_Background, .Draw_Outline})
			ctx_btn.role = .Button
			ctx_btn.aria.label = ui_frame_string(&sh.ui, ctx_aria)
			ctx_btn.style.size = {ui_children_sum(1.0), ui_px(22.0, 1.0)}
			ctx_btn.style.direction = .X
			ctx_btn.style.align = {.Center, .Center}
			ctx_btn.style.padding = {6.0, 0.0, 6.0, 0.0}
			ctx_btn.style.gap = 5.0
			ctx_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			ctx_btn.style.cursor = .Pointer
			ctx_sig := ui_signal_from_box(&sh.ui, ctx_btn)
			ctx_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * ctx_btn.hot_t)
			ctx_btn.style.outline_color = ctx_sig.focused ? sh.theme.outline_color : Color{}
			if ctx_sig.clicked {
				shell_open_session_info_tab(sh, .Overview)
			}
			ui_push_parent(&sh.ui, ctx_btn)

			ring_box := ui_make_box_s(&sh.ui, "##composer_ctx_ring", {.No_Touchy})
			ring_box.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			ring_box.custom_draw = ui_ring_custom_draw
			ring_box.custom_user = &sh.composer_ctx_ring_data

			ctx_lbl := ui_make_box_s(&sh.ui, "##composer_ctx_lbl", {.Draw_Text, .No_Touchy})
			ctx_lbl.text = ui_frame_string(&sh.ui, ctx_display)
			ctx_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			ctx_lbl.style.font = {size_dp = 11.0}
			ctx_lbl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, ctx_btn.hot_t)
			ctx_lbl.style.text_align = .Center_Left
			ui_pop_parent(&sh.ui) // ctx_btn

			// 2. Cache hit rate text (non-clickable; hidden when composer <= 560dp)
			if show_cache {
				rate_str := usage.has_cache_hit_rate ? format_cache_hit_pct(usage.cache_hit_rate) : "–"
				cache_display := shell_tr_fmt(sh, .Composer_Usage_Cache_Hit, {{key = "rate", value = rate_str}})
				cache_aria: string
				if usage.has_cache_hit_rate {
					cache_aria = shell_tr_fmt(sh, .Composer_Usage_Cache_Figure_Name, {{key = "rate", value = rate_str}})
				} else {
					cache_aria = shell_tr(sh, .Composer_Usage_Cache_No_Request)
				}
				cache_lbl := ui_make_box_s(&sh.ui, "##composer_cache_lbl", {.Draw_Text, .No_Touchy})
				cache_lbl.role = .Text
				cache_lbl.aria.label = ui_frame_string(&sh.ui, cache_aria)
				cache_lbl.text = ui_frame_string(&sh.ui, cache_display)
				cache_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				cache_lbl.style.font = {size_dp = 11.0}
				cache_lbl.style.text_color = sh.theme.text_muted_color
				cache_lbl.style.text_align = .Center_Left
			}

			// 3. Cost text (non-clickable; hidden when composer <= 430dp) + optional dimmer `(sub)`
			if show_cost {
				cost_short := format_cost_short(usage.cost_usd)
				cost_exact := format_cost_exact(usage.cost_usd)
				cost_aria := shell_tr_fmt(sh, .Composer_Usage_Cost_Figure_Name, {{key = "amount", value = cost_exact}})
				is_sub := store.models_session == store.active_session_id && store.models_has_current && store.models_current.billing == "subscription"

				cost_wrap := ui_make_box_s(&sh.ui, "##composer_cost_wrap", {.No_Touchy})
				cost_wrap.role = .Text
				cost_wrap.aria.label = ui_frame_string(&sh.ui, cost_aria)
				cost_wrap.style.size = {ui_children_sum(1.0), ui_px(18.0)}
				cost_wrap.style.direction = .X
				cost_wrap.style.align = {.Start, .Center}
				cost_wrap.style.gap = 3.0
				ui_push_parent(&sh.ui, cost_wrap)

				cost_lbl := ui_make_box_s(&sh.ui, "##composer_cost_lbl", {.Draw_Text, .No_Touchy})
				cost_lbl.text = ui_frame_string(&sh.ui, cost_short)
				cost_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
				cost_lbl.style.font = {size_dp = 11.0}
				cost_lbl.style.text_color = sh.theme.text_muted_color
				cost_lbl.style.text_align = .Center_Left

				if is_sub {
					sub_lbl := ui_make_box_s(&sh.ui, "##composer_cost_sub", {.Draw_Text, .No_Touchy})
					sub_lbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Composer_Billing_Subscription))
					sub_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
					sub_lbl.style.font = {size_dp = 11.0}
					sub_lbl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.background, 0.35)
					sub_lbl.style.text_align = .Center_Left
				}
				ui_pop_parent(&sh.ui) // cost_wrap
			}

			ui_pop_parent(&sh.ui) // figs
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
transcript_entry_near_viewport :: proc(sh: ^Shell, tr_scroll: ^UI_Box, entry_box: ^UI_Box) -> bool {
	if tr_scroll == nil || entry_box == nil do return true
	if entry_box.first_frame_touched == sh.ui.frame_index do return true
	if rect_is_empty(tr_scroll.rect) || rect_is_empty(entry_box.rect) do return true
	scroll_delta := tr_scroll.scroll.y - sh.transcript_prev_scroll_y
	est_y0 := entry_box.rect.y0 - scroll_delta
	est_y1 := entry_box.rect.y1 - scroll_delta
	return est_y1 >= tr_scroll.rect.y0 - MD_OVERSCAN_DP && est_y0 <= tr_scroll.rect.y1 + MD_OVERSCAN_DP
}

@(private)
attach_cached_plain_wrap :: proc(
	sh: ^Shell,
	box: ^UI_Box,
	tr_scroll: ^UI_Box,
	cache_key: string,
	entry_key: string,
	entry_idx: int,
	part: Transcript_Part,
	text: string,
	content_version: u64,
	font: UI_Font_Spec,
	color: Color,
) {
	pc := shell_get_plain_wrap_cache(sh, cache_key)
	fd := ui_frame_new(&sh.ui, Plain_Wrap_Frame_Data)
	ek_frame := ui_frame_string(&sh.ui, entry_key)
	fd^ = Plain_Wrap_Frame_Data{
		sh              = sh,
		cache           = pc,
		entry_key       = ek_frame,
		entry_idx       = entry_idx,
		part            = part,
		source_text     = text,
		content_version = content_version,
		font            = font,
		color           = color,
	}
	box.measure_height = plain_wrap_measure_height
	box.measure_user = fd
	box.custom_draw = plain_wrap_custom_draw
	box.custom_user = fd
	append(&sh.sel_targets, Sel_Target{
		kind        = .Plain_Wrap,
		region      = .Transcript,
		scroll_box  = tr_scroll,
		content_box = box,
		layer       = ui_top_layer(&sh.ui),
		entry_id    = ek_frame,
		entry_idx   = entry_idx,
		part        = part,
		plain_fd    = fd,
	})
}

@(private)
build_user_timestamp_box :: proc(sh: ^Shell, u_ts: string, idx: int, entry_key: string) -> ^UI_Box {
	who := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_u_who_%d_%s", idx, entry_key)
	who.text = ui_frame_string(&sh.ui, u_ts)
	who.style.size = {ui_text_sz(0, 1.0), ui_px(14.0)}
	who.style.font = {size_dp = 9.5}
	who.style.text_color = sh.theme.text_muted_color
	return who
}

@(private)
build_tool_header_box :: proc(sh: ^Shell, entry: proto.Transcript_Entry, idx: int, entry_key, fold_key: string, has_output, tool_open: bool) -> ^UI_Box {
	thdr_flags := has_output ? UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} : UI_Box_Flags{}
	thdr := ui_make_box_f(&sh.ui, thdr_flags, "##msg_th_%d_%s", idx, entry_key)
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
			shell_set_tool_expanded(sh, fold_key, !tool_open)
			sh.effects.dirty = true
		}
	}
	ui_push_parent(&sh.ui, thdr)

	tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_tic_%d_%s", idx, entry_key)
	tic.icon = .Terminal
	tic.icon_size = 13.0
	tic.icon_color = sh.theme.text_muted_color
	tic.style.size = {ui_px(14.0), ui_px(14.0)}

	tn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##msg_tn_%d_%s", idx, entry_key)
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
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##msg_ts_%d_%s", idx, entry_key), st_lbl, st_tone)
		}
	}

	if has_output {
		tchev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_tchev_%d_%s", idx, entry_key)
		tchev.icon = tool_open ? .Chevron_Down : .Chevron_Right
		tchev.icon_size = 12.0
		tchev.icon_color = sh.theme.text_muted_color
		tchev.style.size = {ui_px(13.0), ui_px(13.0)}
	}
	ui_pop_parent(&sh.ui) // thdr
	return thdr
}

@(private)
build_thinking_header_box :: proc(sh: ^Shell, idx: int, entry_key, fold_key: string, thk_open: bool) -> ^UI_Box {
	th_hdr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##msg_thk_hdr_%d_%s", idx, entry_key)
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
		shell_set_thinking_expanded(sh, fold_key, !thk_open)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, th_hdr)
	chev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_thk_c_%d_%s", idx, entry_key)
	chev.icon = thk_open ? .Chevron_Down : .Chevron_Right
	chev.icon_size = 12.0
	chev.icon_color = sh.theme.text_muted_color
	chev.style.size = {ui_px(13.0), ui_px(13.0)}
	tl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_thk_l_%d_%s", idx, entry_key)
	tl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Transcript_Thought))
	tl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
	tl.style.font = {size_dp = 10.5}
	tl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, th_hdr.hot_t)
	ui_pop_parent(&sh.ui)
	return th_hdr
}

// Shared quote insertion path used by both Assistant footer Quote button and D9 (`⌥⌘Q` / `Ctrl+Alt+Q` / context menu).
shell_quote_text_into_composer :: proc(sh: ^Shell, store: ^proto.Stream_Store, text: string) {
	if len(text) == 0 do return
	shell_blur_inbox_answer(sh)
	shell_sync_composer_draft(sh, store)
	shell_cancel_ime_composition(sh)
	quoted := build_quoted_reply(text)
	cur_txt := ime.text_buffer_string(&sh.composer)
	lo, _ := ime.text_buffer_selection_range(&sh.composer)
	to_insert := quoted
	if lo > 0 && cur_txt[lo - 1] != '\n' {
		to_insert = strings.concatenate({"\n", quoted}, context.temp_allocator)
	}
	sh.composer_focused = true
	sh.composer_restore_focus = false
	shell_insert_text(sh, store, to_insert, .Quote)
	sh.effects.dirty = true
}

@(private)
build_assistant_footer_box :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: proto.Transcript_Entry, idx: int, entry_key: string, now_s: f64) -> ^UI_Box {
	ft := ui_make_box_f(&sh.ui, {}, "##msg_a_ft_%d_%s", idx, entry_key)
	ft.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	ft.style.direction = .X
	ft.style.align = {.Start, .Center}
	ft.style.gap = 4.0
	ui_push_parent(&sh.ui, ft)

	cp_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_cp_%d_%s", idx, entry_key), .Copy, shell_tr(sh, .Common_Copy), 20.0)
	if cp_sig.clicked {
		if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
		sh.effects.clipboard_set = strings.clone(entry.text)
		shell_show_toast(sh, shell_tr(sh, .Common_Copied), now_s)
		sh.effects.dirty = true
	}

	qt_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_qt_%d_%s", idx, entry_key), .Quote, shell_tr(sh, .Common_Quote), 20.0)
	if qt_sig.clicked {
		shell_quote_text_into_composer(sh, store, entry.text)
	}

	a_ts := shell_format_time(sh, entry.created_at_ms)
	if len(a_ts) > 0 {
		st := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##msg_st_%d_%s", idx, entry_key)
		st.text = ui_frame_string(&sh.ui, a_ts)
		st.style.size = {ui_text_sz(4.0, 1.0), ui_px(18.0)}
		st.style.font = {size_dp = 9.5}
		st.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui)
	return ft
}

// C3: After layout (and any same-frame scroll correction), materialize any placeholder entry
// that moved into the viewport (e.g., after collapsing thinking/tool output above, jumping,
// or pinning to bottom) in-place on the SAME frame with zero extra frame requests.
shell_materialize_visible_placeholders :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	tr_scroll := sh.transcript_scroll_box
	if tr_scroll == nil || rect_is_empty(tr_scroll.rect) || len(sh.transcript_placeholders) == 0 {
		return
	}
	vis_y0 := tr_scroll.rect.y0 - MD_OVERSCAN_DP
	vis_y1 := tr_scroll.rect.y1 + MD_OVERSCAN_DP

	for ph in sh.transcript_placeholders {
		if ph.entry_box == nil || ph.entry_idx < 0 || ph.entry_idx >= len(store.transcript_entries) {
			continue
		}
		if ph.entry_box.rect.y1 < vis_y0 || ph.entry_box.rect.y0 > vis_y1 {
			continue
		}

		entry := store.transcript_entries[ph.entry_idx]
		idx := ph.entry_idx
		entry_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__idx_%d", idx)
		clip := ph.entry_box.scissor_rect

		ui_push_parent(&sh.ui, ph.entry_box)
		switch entry.role {
		case "user":
			if ph.who_sp != nil {
				u_ts := shell_format_time(sh, entry.created_at_ms)
				if len(u_ts) > 0 {
					slot := Rect{ph.entry_box.rect.x0, ph.who_sp.rect.y0, ph.entry_box.rect.x1, ph.who_sp.rect.y1}
					who := build_user_timestamp_box(sh, u_ts, idx, entry_key)
					ui_replace_child_box(&sh.ui, ph.entry_box, ph.who_sp, who)
					ui_layout_box_in_slot(&sh.ui, who, slot, .End, clip)
				}
			}
			if ph.bub_box != nil {
				ph.bub_box.text = ui_frame_string(&sh.ui, entry.text)
			}

		case "tool":
			fold_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__tool_%d", idx)
			has_output := len(entry.text) > 0
			tool_open := has_output && shell_is_tool_expanded(sh, fold_key, entry.tool_status)
			if ph.thdr_sp != nil {
				slot := ph.thdr_sp.rect
				thdr := build_tool_header_box(sh, entry, idx, entry_key, fold_key, has_output, tool_open)
				ui_replace_child_box(&sh.ui, ph.entry_box, ph.thdr_sp, thdr)
				ui_layout_box_in_slot(&sh.ui, thdr, slot, .Start, clip)
			}
			if ph.tb_box != nil {
				ph.tb_box.text = ui_frame_string(&sh.ui, entry.text)
			}

		case:
			fold_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__asst_%d", idx)
			if ph.thk_sp != nil {
				thk_open := shell_is_thinking_expanded(sh, fold_key)
				slot := ph.thk_sp.rect
				th_hdr := build_thinking_header_box(sh, idx, entry_key, fold_key, thk_open)
				ui_replace_child_box(&sh.ui, ph.entry_box, ph.thk_sp, th_hdr)
				ui_layout_box_in_slot(&sh.ui, th_hdr, slot, .Start, clip)
			}
			if ph.thk_txt_box != nil {
				ph.thk_txt_box.text = ui_frame_string(&sh.ui, entry.thinking)
			}
			if ph.ft_sp != nil {
				slot := ph.ft_sp.rect
				ft := build_assistant_footer_box(sh, store, entry, idx, entry_key, now_s)
				ui_replace_child_box(&sh.ui, ph.entry_box, ph.ft_sp, ft)
				ui_layout_box_in_slot(&sh.ui, ft, slot, .Start, clip)
			}
		}
		ui_pop_parent(&sh.ui)
	}
}

@(private)
build_transcript_entry_box :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: proto.Transcript_Entry, idx: int, tr_scroll: ^UI_Box, force_full: bool, now_s: f64) -> ^UI_Box {
	entry_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__idx_%d", idx)
	switch entry.role {
	case "user":
		wrap := ui_make_box_f(&sh.ui, {}, "##msg_u_wrap_%d_%s", idx, entry_key)
		wrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		wrap.style.direction = .Y
		wrap.style.align = {.End, .Start}
		wrap.style.gap = 4.0
		near := force_full || transcript_entry_near_viewport(sh, tr_scroll, wrap)
		ui_push_parent(&sh.ui, wrap)

		who_sp: ^UI_Box = nil
		u_ts := shell_format_time(sh, entry.created_at_ms)
		if len(u_ts) > 0 {
			if near {
				_ = build_user_timestamp_box(sh, u_ts, idx, entry_key)
			} else {
				who_sp = ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_u_who_sp_%d_%s", idx, entry_key)
				who_sp.style.size = {ui_px(1.0), ui_px(14.0)}
			}
		}

		bub := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##msg_u_%d_%s", idx, entry_key)
		bub.role = .Paragraph
		if near {
			bub.text = ui_frame_string(&sh.ui, entry.text)
		}
		bub.style.size = {ui_pct(0.82, 0.0), ui_text_sz(0, 1.0)}
		bub.style.padding = {12.0, 8.0, 12.0, 8.0}
		bub.style.border_radius = {8.0, 8.0, 8.0, 8.0}
		bub.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, sh.theme.is_dark ? 0.08 : 0.06)
		bub.style.border_color = sh.theme.hairline_color
		bub.style.border_width = 1.0
		u_font := UI_Font_Spec{size_dp = 12.0}
		bub.style.font = u_font
		bub.style.text_color = sh.theme.text_color
		attach_cached_plain_wrap(sh, bub, tr_scroll, fmt.tprintf("u:%s", entry_key), entry_key, idx, .User_Text, entry.text, entry.content_version, u_font, sh.theme.text_color)
		// S6-C C8: Unread file mentions warning line below user bubble (always built so off-screen height is exact).
		if len(entry.unread_mentions) > 0 {
			sep := sh.i18n.locale == .Zh_Hans ? "、" : ", "
			joined := strings.join(entry.unread_mentions[:], sep, context.temp_allocator)
			unread_msg := shell_tr_fmt(sh, .Transcript_Mention_Unread, {{key = "files", value = joined}})
			um_box := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##msg_u_unread_%d_%s", idx, entry_key)
			um_box.role = .Status
			um_box.text = ui_frame_string(&sh.ui, unread_msg)
			um_box.style.size = {ui_pct(0.82, 0.0), ui_text_sz(0, 1.0)}
			um_box.style.font = {size_dp = 10.5}
			um_box.style.text_color = sh.theme.status_yellow
			um_box.style.text_align = .Top_Right
		}
		if !near {
			append(&sh.transcript_placeholders, Transcript_Placeholder{
				entry_idx = idx,
				entry_box = wrap,
				who_sp    = who_sp,
				bub_box   = bub,
			})
		}
		ui_pop_parent(&sh.ui)
		return wrap

	case "tool":
		fold_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__tool_%d", idx)
		has_output := len(entry.text) > 0
		tool_open := has_output && shell_is_tool_expanded(sh, fold_key, entry.tool_status)

		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##msg_t_%d_%s", idx, entry_key)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		near := force_full || transcript_entry_near_viewport(sh, tr_scroll, card)
		ui_push_parent(&sh.ui, card)

		thdr_sp: ^UI_Box = nil
		if near {
			_ = build_tool_header_box(sh, entry, idx, entry_key, fold_key, has_output, tool_open)
		} else {
			thdr_sp = ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_th_sp_%d_%s", idx, entry_key)
			thdr_sp.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
		}

		tb_box: ^UI_Box = nil
		if tool_open {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##msg_td_%d_%s", idx, entry_key), true, true)
			tb := ui_make_box_f(&sh.ui, {}, "##msg_tb_%d_%s", idx, entry_key)
			if near {
				tb.text = ui_frame_string(&sh.ui, entry.text)
			}
			tb.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			tb.style.padding = {12.0, 6.0, 12.0, 6.0}
			t_font := UI_Font_Spec{size_dp = 11.0, is_mono = true}
			tb.style.font = t_font
			tb.style.text_color = sh.theme.text_muted_color
			attach_cached_plain_wrap(sh, tb, tr_scroll, fmt.tprintf("t:%s", entry_key), entry_key, idx, .Tool_Body, entry.text, entry.content_version, t_font, sh.theme.text_muted_color)
			tb_box = tb
		}
		if !near {
			append(&sh.transcript_placeholders, Transcript_Placeholder{
				entry_idx = idx,
				entry_box = card,
				thdr_sp   = thdr_sp,
				tb_box    = tb_box,
			})
		}
		ui_pop_parent(&sh.ui)
		return card

	case:
		fold_key := len(entry.id) > 0 ? entry.id : fmt.tprintf("__asst_%d", idx)
		grp := ui_make_box_f(&sh.ui, {}, "##msg_a_%d_%s", idx, entry_key)
		grp.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		grp.style.direction = .Y
		grp.style.gap = 6.0
		near := force_full || transcript_entry_near_viewport(sh, tr_scroll, grp)
		ui_push_parent(&sh.ui, grp)

		thk_sp: ^UI_Box = nil
		thk_txt_box: ^UI_Box = nil
		if len(entry.thinking) > 0 {
			thk_open := shell_is_thinking_expanded(sh, fold_key)
			if near {
				_ = build_thinking_header_box(sh, idx, entry_key, fold_key, thk_open)
			} else {
				thk_sp = ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_thk_sp_%d_%s", idx, entry_key)
				thk_sp.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
			}

			if thk_open {
				th_row := ui_make_box_f(&sh.ui, {}, "##msg_thk_row_%d_%s", idx, entry_key)
				th_row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
				th_row.style.direction = .X
				th_row.style.padding = {6.0, 0, 0, 2.0}
				th_row.style.gap = 10.0
				ui_push_parent(&sh.ui, th_row)

				bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##msg_thk_bar_%d_%s", idx, entry_key)
				bar.style.size = {ui_px(2.0), ui_pct(1.0, 0.0)}
				bar.style.border_radius = {1.0, 1.0, 1.0, 1.0}
				bar.style.background_color = color_with_alpha(sh.theme.accent_color, 0.50)

				th_txt := ui_make_box_f(&sh.ui, {}, "##msg_thk_txt_%d_%s", idx, entry_key)
				if near {
					th_txt.text = ui_frame_string(&sh.ui, entry.thinking)
				}
				th_txt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
				k_font := UI_Font_Spec{size_dp = 10.5}
				th_txt.style.font = k_font
				th_txt.style.text_color = sh.theme.text_muted_color
				attach_cached_plain_wrap(sh, th_txt, tr_scroll, fmt.tprintf("k:%s", entry_key), entry_key, idx, .Thinking, entry.thinking, entry.thinking_version, k_font, sh.theme.text_muted_color)
				thk_txt_box = th_txt
				ui_pop_parent(&sh.ui)
			}
		}

		body_box: ^UI_Box = nil
		ft_sp: ^UI_Box = nil
		if len(entry.text) > 0 {
			is_streaming := store.transcript_run == .Busy && idx == len(store.transcript_entries) - 1 && entry.role == "assistant"
			md_cache := shell_get_md_cache(sh, entry_key)
			fd := ui_frame_new(&sh.ui, Md_Body_Frame_Data)
			body := ui_make_box_f(&sh.ui, {}, "##msg_a_txt_%d_%s", idx, entry_key)
			body.role = .Paragraph
			body.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			ek_frame := ui_frame_string(&sh.ui, entry_key)
			fd^ = Md_Body_Frame_Data{
				sh                = sh,
				cache             = md_cache,
				entry_key         = ek_frame,
				entry_idx         = idx,
				source_text       = entry.text,
				content_version   = entry.content_version,
				streaming         = is_streaming,
				body_box          = body,
				hovered_block_idx = -1,
				hovered_link_id   = 0,
			}
			body.measure_height = md_body_measure_height
			body.measure_user = fd
			body.custom_draw = md_body_custom_draw
			body.custom_user = fd
			append(&sh.md_frame_bodies, fd)
			append(&sh.sel_targets, Sel_Target{
				kind        = .Md_Body,
				region      = .Transcript,
				scroll_box  = tr_scroll,
				content_box = body,
				layer       = ui_top_layer(&sh.ui),
				entry_id    = ek_frame,
				entry_idx   = idx,
				part        = .Assistant_Body,
				md_fd       = fd,
			})
			body_box = body

			// Footer actions: Copy to clipboard (raw Markdown), Quote into Composer (raw Markdown), real timestamp
			if near {
				_ = build_assistant_footer_box(sh, store, entry, idx, entry_key, now_s)
			} else {
				ft_sp = ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_a_ft_sp_%d_%s", idx, entry_key)
				ft_sp.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
			}
		}
		if !near {
			append(&sh.transcript_placeholders, Transcript_Placeholder{
				entry_idx   = idx,
				entry_box   = grp,
				thk_sp      = thk_sp,
				thk_txt_box = thk_txt_box,
				ft_sp       = ft_sp,
				body_box    = body_box,
			})
		}
		ui_pop_parent(&sh.ui)
		return grp
	}
}
