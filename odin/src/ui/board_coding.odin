package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 1: Shared Coding Pane Helpers & Auxiliary Panes
// - Shared pane state view and notice banner helpers used across coding panes.
// - TerminalsPane: live terminals.list sidebar with Classic Mode terminal screen card.
// - Summary & Session Settings Panes: Classic Mode fallback cards.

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
	retry_link_info: bool = false,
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

	has_retry := retry_topics != {} || retry_file_read || retry_link_info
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
				} else if retry_link_info {
					_ = shell_request_file_info(sh, store, sh.files_tree.link_path)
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
