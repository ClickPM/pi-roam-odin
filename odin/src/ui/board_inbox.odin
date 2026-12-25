package pi_odin_ui

import "core:fmt"
import "core:strings"
import proto "../proto"

// Board 4: Inbox Dual-Pane Split Approval Center
// - Left L2 Pod: `Waiting for me` (with accent count badge) & `History` tabs, honest request rows
//   with real kind icon, session title, timestamp, decline status badge, and hover Decline action.
// - Right L2 Pod: scrollable request detail with Previous/Next navigation, counter, `Open conversation`
//   for that request's own session, real kind/status badges, real title/summary/session/time,
//   and honest actions (`Decline` with 5s undo / retry + `Handle in Classic`).

@(private)
inbox_kind_info :: proc(sh: ^Shell, kind: string) -> (label: string, icon: Icon_Kind, is_question: bool) {
	low := strings.to_lower(strings.trim_space(kind), context.temp_allocator)
	if strings.contains(low, "question") {
		return shell_tr(sh, .Inbox_Kind_Question), .Message_Square, true
	}
	if strings.contains(low, "elevation") {
		return shell_tr(sh, .Inbox_Kind_Elevation), .Shield, false
	}
	if strings.contains(low, "mcp") || strings.contains(low, "sign-in") || strings.contains(low, "sign_in") {
		return shell_tr(sh, .Inbox_Kind_Mcp_Sign_In), .Key_Round, false
	}
	if strings.contains(low, "perm") || strings.contains(low, "approv") {
		return shell_tr(sh, .Inbox_Kind_Permission), .Shield, false
	}
	if low == "thing" || strings.has_suffix(low, ".thing") || strings.contains(low, "things.make") {
		return shell_tr(sh, .Inbox_Kind_Thing), .Layers, false
	}
	return shell_tr(sh, .Inbox_Kind_Other), .Inbox, false
}

@(private)
build_inbox_empty_state :: proc(sh: ^Shell, store: ^proto.Stream_Store, is_history: bool, now_s: f64) {
	id_prefix := is_history ? "##inb_hist_st" : "##inb_wait_st"
	wrap := ui_make_box_f(&sh.ui, {}, "%s_wrap", id_prefix)
	wrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	wrap.style.direction = .Y
	wrap.style.align = {.Center, .Center}
	wrap.style.padding = {12.0, 28.0, 12.0, 24.0}
	wrap.style.gap = 8.0
	ui_push_parent(&sh.ui, wrap)

	inb_status := proto.store_topic_status(store, .Inbox_List)
	inb_err := proto.store_topic_error(store, .Inbox_List)

	title_txt := ""
	sub_txt := ""
	if inb_status == .Failed {
		title_txt = shell_tr(sh, .Inbox_Load_Failed)
		sub_txt = inb_err
	} else if inb_status == .Disconnected || !store.connected || !store.hello_valid {
		title_txt = shell_tr(sh, .Status_Not_Connected)
	} else if inb_status == .Loading {
		title_txt = shell_tr(sh, .Common_Loading)
	} else {
		title_txt = is_history ? shell_tr(sh, .Inbox_History_Empty) : shell_tr(sh, .Inbox_Empty)
	}

	em := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_lbl", id_prefix)
	em.text = ui_frame_string(&sh.ui, title_txt)
	em.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	em.style.font = {size_dp = 11.5}
	em.style.text_color = sh.theme.text_muted_color
	em.style.text_align = .Center

	if len(sub_txt) > 0 {
		sub := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_sub", id_prefix)
		sub.text = ui_frame_string(&sh.ui, sub_txt)
		sub.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		sub.style.font = {size_dp = 10.5}
		sub.style.text_color = sh.theme.text_muted_color
		sub.style.text_align = .Center
	}

	if inb_status == .Failed {
		rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s_retry", id_prefix), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Default)
		if rsig.clicked {
			if !store.connected || !store.hello_valid {
				shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
			} else {
				shell_request_topic_retry(sh, .Inbox_List)
			}
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)
}

@(private)
build_inbox_error_banner :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	inb_err := proto.store_topic_error(store, .Inbox_List)
	bar := ui_make_box_s(&sh.ui, "##inb_err_banner", {.Draw_Background, .Draw_Border})
	bar.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	bar.style.direction = .X
	bar.style.align = {.Start, .Center}
	bar.style.padding = {10.0, 6.0, 8.0, 6.0}
	bar.style.gap = 8.0
	bar.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	bar.style.background_color = color_with_alpha(sh.theme.status_red, 0.10)
	bar.style.border_color = color_with_alpha(sh.theme.status_red, 0.30)
	bar.style.border_width = 1.0
	ui_push_parent(&sh.ui, bar)

	eic := ui_make_box_s(&sh.ui, "##inb_err_ic", {.No_Touchy})
	eic.icon = .Alert_Circle
	eic.icon_size = 13.0
	eic.icon_color = sh.theme.status_red
	eic.style.size = {ui_px(14.0), ui_px(14.0)}

	col := ui_make_box_s(&sh.ui, "##inb_err_col", {})
	col.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	col.style.direction = .Y
	col.style.gap = 2.0
	ui_push_parent(&sh.ui, col)

	et := ui_make_box_s(&sh.ui, "##inb_err_txt", {.Draw_Text, .Text_Wrap, .No_Touchy})
	et.text = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Load_Failed))
	et.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	et.style.font = {size_dp = 11.0, weight = 600}
	et.style.text_color = sh.theme.text_color

	if len(inb_err) > 0 {
		es := ui_make_box_s(&sh.ui, "##inb_err_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
		es.text = ui_frame_string(&sh.ui, inb_err)
		es.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		es.style.font = {size_dp = 10.0}
		es.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui)

	rsig := ui_button(&sh.ui, &sh.theme, "##inb_err_retry", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
	if rsig.clicked {
		if !store.connected || !store.hello_valid {
			shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
		} else {
			shell_request_topic_retry(sh, .Inbox_List)
		}
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)
}

build_inbox_split_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	// Split Container with `6dp` L1 translucent gap between the two L2 solid reading pods
	split := ui_make_box_s(&sh.ui, "##inbox_split", {})
	split.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	split.style.direction = .X
	split.style.padding = {0, 0, PANE_MARGIN_DP, PANE_MARGIN_DP}
	split.style.gap = PANE_MARGIN_DP
	ui_push_parent(&sh.ui, split)

	// =========================================================================
	// Left Pod: Waiting for me / History Tab List
	// =========================================================================
	left := ui_make_box_s(&sh.ui, "##inbox_left_pod", {.Clip, .Draw_Background, .Draw_Border})
	left.style.size = {ui_px(min(390.0, max(300.0, sh.win_w * 0.28)), 1.0), ui_pct(1.0, 0.0)}
	left.style.direction = .Y
	left.style.background_color = sh.theme.background
	left.style.border_color = sh.theme.hairline_color
	left.style.border_width = 1.0
	left.style.border_radius = {0.0, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	ui_push_parent(&sh.ui, left)

	// Tabs strip (`38dp`)
	tabs := ui_make_box_s(&sh.ui, "##inbox_utabs", {})
	tabs.style.size = {ui_pct(1.0, 0.0), ui_px(38.0, 1.0)}
	tabs.style.direction = .X
	tabs.style.align = {.Start, .Center}
	tabs.style.padding = {14.0, 0, 14.0, 0}
	tabs.style.gap = 16.0
	ui_push_parent(&sh.ui, tabs)

	build_inbox_tab_btn(sh, "##inb_tab_wait", shell_tr(sh, .Inbox_Waiting_For_Me), len(store.inbox_waiting), !sh.inbox_history_tab, false)
	build_inbox_tab_btn(sh, "##inb_tab_hist", shell_tr(sh, .Inbox_History), len(store.inbox_history), sh.inbox_history_tab, true)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##inbox_tdiv", true, true)

	// Scrollable Request List
	_ = ui_scroll_begin(&sh.ui, "##inbox_list_scroll", {8.0, 8.0, 8.0, 8.0}, 4.0)
	if !sh.inbox_history_tab {
		if len(store.inbox_waiting) == 0 {
			build_inbox_empty_state(sh, store, is_history = false, now_s = now_s)
		} else {
			if proto.store_topic_status(store, .Inbox_List) == .Failed {
				build_inbox_error_banner(sh, store, now_s)
			}
			sel_idx := shell_find_inbox_waiting_idx(store, sh.inbox_selected_id)
			for item, idx in store.inbox_waiting {
				_ = shell_a11y_id_for_inbox_reject(sh, item.id)
				build_inbox_waiting_row(sh, store, item, idx, idx == sel_idx)
			}
		}
	} else {
		if len(store.inbox_history) == 0 {
			build_inbox_empty_state(sh, store, is_history = true, now_s = now_s)
		} else {
			if proto.store_topic_status(store, .Inbox_List) == .Failed {
				build_inbox_error_banner(sh, store, now_s)
			}
			sel_idx := shell_find_inbox_history_idx(store, sh.inbox_selected_id)
			for h, hi in store.inbox_history {
				build_inbox_history_row(sh, h, hi, hi == sel_idx)
			}
		}
	}
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui) // left

	// =========================================================================
	// Right Pod (`Grow`): Scrollable Request Detail Pane
	// =========================================================================
	right := ui_make_box_s(&sh.ui, "##inbox_right_pod", {.Clip, .Draw_Background, .Draw_Border})
	right.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	right.style.direction = .Y
	right.style.background_color = sh.theme.background
	right.style.border_color = sh.theme.hairline_color
	right.style.border_width = 1.0
	right.style.border_radius = {PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	ui_push_parent(&sh.ui, right)

	total_cnt := sh.inbox_history_tab ? len(store.inbox_history) : len(store.inbox_waiting)
	sel_idx := sh.inbox_history_tab ? shell_find_inbox_history_idx(store, sh.inbox_selected_id) : shell_find_inbox_waiting_idx(store, sh.inbox_selected_id)

	selected_session_id := ""
	if !sh.inbox_history_tab && sel_idx >= 0 && sel_idx < len(store.inbox_waiting) {
		selected_session_id = store.inbox_waiting[sel_idx].session_id
	} else if sh.inbox_history_tab && sel_idx >= 0 && sel_idx < len(store.inbox_history) {
		selected_session_id = store.inbox_history[sel_idx].session_id
	}

	// Detail Top Navigation Header (`42dp`): Prev / Next + Counter + Open conversation
	dhdr := ui_make_box_s(&sh.ui, "##inbox_dhdr", {})
	dhdr.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	dhdr.style.direction = .X
	dhdr.style.align = {.Start, .Center}
	dhdr.style.padding = {12.0, 0, 12.0, 0}
	dhdr.style.gap = 6.0
	ui_push_parent(&sh.ui, dhdr)

	can_prev := total_cnt > 0 && sel_idx > 0
	can_next := total_cnt > 0 && (sel_idx < 0 || sel_idx + 1 < total_cnt)
	prev_sig := ui_icon_button(&sh.ui, &sh.theme, "##inb_prev", .Chevron_Up, shell_tr(sh, .Inbox_Previous_Request), 24.0, false, false, can_prev ? {} : {.Disabled})
	if prev_sig.clicked && can_prev {
		if sh.inbox_history_tab {
			shell_set_inbox_selected_id(sh, store.inbox_history[sel_idx - 1].id)
		} else {
			shell_set_inbox_selected_id(sh, store.inbox_waiting[sel_idx - 1].id)
		}
		sh.effects.dirty = true
	}
	next_sig := ui_icon_button(&sh.ui, &sh.theme, "##inb_next", .Chevron_Down, shell_tr(sh, .Inbox_Next_Request), 24.0, false, false, can_next ? {} : {.Disabled})
	if next_sig.clicked && can_next {
		if sh.inbox_history_tab && len(store.inbox_history) > 0 {
			next_i := sel_idx < 0 ? 0 : min(sel_idx + 1, len(store.inbox_history) - 1)
			shell_set_inbox_selected_id(sh, store.inbox_history[next_i].id)
			sh.effects.dirty = true
		} else if !sh.inbox_history_tab && len(store.inbox_waiting) > 0 {
			next_i := sel_idx < 0 ? 0 : min(sel_idx + 1, len(store.inbox_waiting) - 1)
			shell_set_inbox_selected_id(sh, store.inbox_waiting[next_i].id)
			sh.effects.dirty = true
		}
	}

	cnt_lbl := ui_make_box_s(&sh.ui, "##inb_counter", {.Draw_Text, .No_Touchy})
	cnt_lbl.text = ui_frame_string(&sh.ui, (total_cnt > 0 && sel_idx >= 0) ? fmt.tprintf("%d / %d", sel_idx + 1, total_cnt) : fmt.tprintf("0 / %d", total_cnt))
	cnt_lbl.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	cnt_lbl.style.font = {size_dp = 10.5}
	cnt_lbl.style.text_color = sh.theme.text_muted_color

	sp := ui_make_box_s(&sh.ui, "##inb_dh_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	if len(selected_session_id) > 0 {
		oc_sig := ui_button(&sh.ui, &sh.theme, "##inb_open_conv", shell_tr(sh, .Inbox_Open_Conversation), .Message_Square, .Ghost, .Default)
		if oc_sig.clicked {
			select_session_by_id(sh, store, selected_session_id)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // dhdr

	_ = ui_divider(&sh.ui, &sh.theme, "##inb_ddiv", true, true)

	// Scrollable Detail Body
	_ = ui_scroll_begin(&sh.ui, "##inbox_det_scroll", {28.0, 22.0, 28.0, 36.0}, 12.0)
	doc := ui_make_box_s(&sh.ui, "##inbox_doc", {})
	doc.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	doc.style.max_size = {640.0, 0}
	doc.style.align_self = {.Center, .None}
	doc.style.direction = .Y
	doc.style.gap = 12.0
	ui_push_parent(&sh.ui, doc)

	if !sh.inbox_history_tab && sel_idx >= 0 && sel_idx < len(store.inbox_waiting) {
		build_inbox_waiting_detail(sh, store, store.inbox_waiting[sel_idx])
	} else if sh.inbox_history_tab && sel_idx >= 0 && sel_idx < len(store.inbox_history) {
		build_inbox_history_detail(sh, store, store.inbox_history[sel_idx])
	} else {
		em := ui_make_box_s(&sh.ui, "##inb_det_empty", {.Draw_Text, .No_Touchy})
		em.text = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Select_Request))
		em.style.size = {ui_pct(1.0, 0.0), ui_px(80.0)}
		em.style.font = {size_dp = 12.0}
		em.style.text_color = sh.theme.text_muted_color
		em.style.text_align = .Center
	}

	ui_pop_parent(&sh.ui) // doc
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui) // right
	ui_pop_parent(&sh.ui) // split
}

@(private)
build_inbox_waiting_detail :: proc(sh: ^Shell, store: ^proto.Stream_Store, item: proto.Inbox_Item) {
	kind_lbl, _, is_question := inbox_kind_info(sh, item.kind)
	dec_state := shell_inbox_decline_state(sh, item.id)
	item_reject_a11y := shell_a11y_id_for_inbox_reject(sh, item.id)

	// Pill Status Row
	prow := ui_make_box_s(&sh.ui, "##inb_pills", {})
	prow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
	prow.style.direction = .X
	prow.style.align = {.Start, .Center}
	prow.style.gap = 8.0
	ui_push_parent(&sh.ui, prow)
	_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pkind", kind_lbl, .Neutral)
	switch dec_state {
	case .None:
		_ = ui_pill_badge(
			&sh.ui,
			&sh.theme,
			"##inb_pstat",
			is_question ? shell_tr(sh, .Inbox_Status_Waiting_Answer) : shell_tr(sh, .Inbox_Status_Waiting_Approval),
			.Yellow,
		)
	case .Pending:
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pstat", shell_tr(sh, .Inbox_Decline_Pending), .Accent)
	case .Sending:
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pstat", shell_tr(sh, .Inbox_Declining), .Accent)
	case .Not_Sent:
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pstat", shell_tr(sh, .Inbox_Not_Sent), .Red)
	}
	ui_pop_parent(&sh.ui)

	// Title (`19dp` bold)
	if len(item.title) > 0 {
		ttl := ui_make_box_s(&sh.ui, "##inb_det_title", {.Draw_Text, .Text_Wrap, .No_Touchy})
		ttl.text = ui_frame_string(&sh.ui, item.title)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = 19.0, weight = 600}
		ttl.style.text_color = sh.theme.text_color
	}

	// Session & Timestamp metadata (only fields present from backend)
	det_ts := shell_format_time(sh, item.created_at_ms)
	if len(item.session_title) > 0 || len(det_ts) > 0 {
		arow := ui_make_box_s(&sh.ui, "##inb_det_meta", {})
		arow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		arow.style.direction = .X
		arow.style.align = {.Start, .Center}
		arow.style.gap = 8.0
		ui_push_parent(&sh.ui, arow)
		if len(item.session_title) > 0 {
			sm := ui_make_box_s(&sh.ui, "##inb_det_sess", {.Draw_Text, .Text_Truncate, .No_Touchy})
			sm.text = ui_frame_string(&sh.ui, item.session_title)
			sm.style.size = {ui_text_sz(0, 0.0), ui_px(20.0)}
			sm.style.font = {size_dp = 10.5, weight = 600}
			sm.style.text_color = sh.theme.text_muted_color
		}
		if len(det_ts) > 0 {
			tm := ui_make_box_s(&sh.ui, "##inb_det_ts", {.Draw_Text, .No_Touchy})
			tm.text = ui_frame_string(&sh.ui, det_ts)
			tm.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
			tm.style.font = {size_dp = 10.5}
			tm.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui)
	}

	// Real summary body (only when provided)
	if len(item.summary) > 0 {
		bd := ui_make_box_s(&sh.ui, "##inb_det_body", {.Draw_Text, .Text_Wrap, .No_Touchy})
		bd.text = ui_frame_string(&sh.ui, item.summary)
		bd.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		bd.style.font = {size_dp = 12.5}
		bd.style.text_color = sh.theme.foreground
	}

	_ = ui_divider(&sh.ui, &sh.theme, "##inb_act_div", true, true)

	// Honest Action Row: Decline (or Undo / Retry based on decline state) + Handle in Classic
	acts := ui_make_box_s(&sh.ui, "##inb_acts", {})
	acts.style.size = {ui_pct(1.0, 0.0), ui_px(36.0)}
	acts.style.direction = .X
	acts.style.align = {.End, .Center}
	acts.style.gap = 8.0
	ui_push_parent(&sh.ui, acts)

	switch dec_state {
	case .None:
		dsig := ui_button(&sh.ui, &sh.theme, "##inb_decline", shell_tr(sh, .Common_Decline), .X, .Danger, .Large, false, {}, item_reject_a11y)
		if dsig.clicked {
			shell_start_inbox_decline(sh, store, item.id)
		}
	case .Pending:
		usig := ui_button(&sh.ui, &sh.theme, "##inb_det_undo", shell_tr(sh, .Common_Undo), .Undo, .Secondary, .Large)
		if usig.clicked {
			shell_undo_inbox_decline(sh)
		}
	case .Sending:
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_det_sending", shell_tr(sh, .Inbox_Declining), .Accent)
	case .Not_Sent:
		rsig := ui_button(&sh.ui, &sh.theme, "##inb_det_retry", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Danger, .Large, false, {}, item_reject_a11y)
		if rsig.clicked {
			shell_retry_inbox_decline(sh, store)
		}
	}

	csig := ui_button(&sh.ui, &sh.theme, "##inb_handle_classic", shell_tr(sh, .Classic_Handle), .Globe, .Primary, .Large)
	if csig.clicked {
		open_in_classic(sh, store, proto.route_inbox_request(item.id))
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	// Real Session Attribution link card (only when session_id & session_title exist)
	if len(item.session_id) > 0 && len(item.session_title) > 0 {
		_ = ui_section_heading(&sh.ui, &sh.theme, "##inb_ctx_h", shell_tr(sh, .Inbox_Context_Source))
		cbtn := ui_make_box_s(&sh.ui, "##inb_ctx_row", {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
		cbtn.role = .Button
		cbtn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Open_Conversation))
		cbtn.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		cbtn.style.direction = .X
		cbtn.style.align = {.Start, .Center}
		cbtn.style.padding = {12.0, 10.0, 12.0, 10.0}
		cbtn.style.gap = 10.0
		cbtn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		cbtn.style.border_color = sh.theme.hairline_color
		cbtn.style.cursor = .Pointer
		cs := ui_signal_from_box(&sh.ui, cbtn)
		cbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, cs.hovered ? 0.08 : 0.03)
		if cs.clicked {
			select_session_by_id(sh, store, item.session_id)
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, cbtn)
		cic := ui_make_box_s(&sh.ui, "##inb_ctx_ic", {.No_Touchy})
		cic.icon = .Message_Square; cic.icon_size = 14.0; cic.icon_color = sh.theme.text_muted_color
		cic.style.size = {ui_px(15.0), ui_px(15.0)}
		ct := ui_make_box_s(&sh.ui, "##inb_ctx_t", {.Draw_Text, .Text_Truncate, .No_Touchy})
		ct.text = ui_frame_string(&sh.ui, item.session_title)
		ct.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		ct.style.font = {size_dp = 11.0}
		ct.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
	}
}

@(private)
inbox_history_status_info :: proc(sh: ^Shell, item: proto.Inbox_History_Item, is_question: bool) -> (label: string, tone: Pill_Tone) {
	if len(item.outcome) > 0 {
		switch item.outcome {
		case "resolved":
			return is_question ? shell_tr(sh, .Inbox_Status_Answered) : shell_tr(sh, .Inbox_Status_Approved), .Green
		case "declined":
			return shell_tr(sh, .Inbox_Declined), .Neutral
		case "expired":
			return shell_tr(sh, .Inbox_Status_Expired), .Neutral
		case "closed":
			return shell_tr(sh, .Inbox_Status_Closed), .Neutral
		case:
			// Unknown outcome: keep raw value in neutral tone without guessing.
			return item.outcome, .Neutral
		}
	}
	// Legacy plugin without `outcome`: fall back to `decision`.
	switch item.decision {
	case "approved":
		return is_question ? shell_tr(sh, .Inbox_Status_Answered) : shell_tr(sh, .Inbox_Status_Approved), .Green
	case "rejected":
		return shell_tr(sh, .Inbox_Declined), .Neutral
	case:
		// Neither outcome nor known decision: keep raw value (or empty) in neutral tone without guessing.
		return item.decision, .Neutral
	}
}

@(private)
inbox_closed_why_label :: proc(sh: ^Shell, closed_why: string) -> string {
	switch closed_why {
	case "withdrawn":  return shell_tr(sh, .Inbox_Status_Withdrawn)
	case "asker-gone": return shell_tr(sh, .Inbox_Closed_Why_Asker_Gone)
	case "place-gone": return shell_tr(sh, .Inbox_Closed_Why_Place_Gone)
	}
	return ""
}

@(private)
build_inbox_history_detail :: proc(sh: ^Shell, store: ^proto.Stream_Store, item: proto.Inbox_History_Item) {
	kind_lbl, _, is_question := inbox_kind_info(sh, item.kind)
	status_lbl, status_tone := inbox_history_status_info(sh, item, is_question)

	// Pill Status Row
	prow := ui_make_box_s(&sh.ui, "##inb_hpills", {})
	prow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
	prow.style.direction = .X
	prow.style.align = {.Start, .Center}
	prow.style.gap = 8.0
	ui_push_parent(&sh.ui, prow)
	_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_hpkind", kind_lbl, .Neutral)
	if len(status_lbl) > 0 {
		stat_pill := ui_pill_badge(&sh.ui, &sh.theme, "##inb_hpstat", status_lbl, status_tone)
		stat_pill.role = .Status
		stat_pill.aria.label = ui_frame_string(&sh.ui, status_lbl)
	}
	ui_pop_parent(&sh.ui)

	if len(item.title) > 0 {
		ttl := ui_make_box_s(&sh.ui, "##inb_hdet_title", {.Draw_Text, .Text_Wrap, .No_Touchy})
		ttl.text = ui_frame_string(&sh.ui, item.title)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = 19.0, weight = 600}
		ttl.style.text_color = sh.theme.text_color
	}

	det_ts := shell_format_time(sh, item.resolved_at_ms)
	if len(item.session_title) > 0 || len(det_ts) > 0 {
		arow := ui_make_box_s(&sh.ui, "##inb_hdet_meta", {})
		arow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		arow.style.direction = .X
		arow.style.align = {.Start, .Center}
		arow.style.gap = 8.0
		ui_push_parent(&sh.ui, arow)
		if len(item.session_title) > 0 {
			sm := ui_make_box_s(&sh.ui, "##inb_hdet_sess", {.Draw_Text, .Text_Truncate, .No_Touchy})
			sm.text = ui_frame_string(&sh.ui, item.session_title)
			sm.style.size = {ui_text_sz(0, 0.0), ui_px(20.0)}
			sm.style.font = {size_dp = 10.5, weight = 600}
			sm.style.text_color = sh.theme.text_muted_color
		}
		if len(det_ts) > 0 {
			tm := ui_make_box_s(&sh.ui, "##inb_hdet_ts", {.Draw_Text, .No_Touchy})
			ts_lbl := shell_tr_fmt(sh, .Inbox_Closed_At, {{key = "time", value = det_ts}})
			tm.text = ui_frame_string(&sh.ui, ts_lbl)
			tm.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
			tm.style.font = {size_dp = 10.5}
			tm.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui)
	}

	if item.outcome == "closed" {
		if why_lbl := inbox_closed_why_label(sh, item.closed_why); len(why_lbl) > 0 {
			wl := ui_make_box_s(&sh.ui, "##inb_hdet_why", {.Draw_Text, .Text_Wrap, .No_Touchy})
			wl.role = .Status
			wl.text = ui_frame_string(&sh.ui, why_lbl)
			wl.aria.label = ui_frame_string(&sh.ui, why_lbl)
			wl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			wl.style.font = {size_dp = 12.0}
			wl.style.text_color = sh.theme.text_muted_color
		}
	}

	if len(item.session_id) > 0 && len(item.session_title) > 0 {
		_ = ui_section_heading(&sh.ui, &sh.theme, "##inb_hctx_h", shell_tr(sh, .Inbox_Context_Source))
		cbtn := ui_make_box_s(&sh.ui, "##inb_hctx_row", {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
		cbtn.role = .Button
		cbtn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Inbox_Open_Conversation))
		cbtn.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		cbtn.style.direction = .X
		cbtn.style.align = {.Start, .Center}
		cbtn.style.padding = {12.0, 10.0, 12.0, 10.0}
		cbtn.style.gap = 10.0
		cbtn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		cbtn.style.border_color = sh.theme.hairline_color
		cbtn.style.cursor = .Pointer
		cs := ui_signal_from_box(&sh.ui, cbtn)
		cbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, cs.hovered ? 0.08 : 0.03)
		if cs.clicked {
			select_session_by_id(sh, store, item.session_id)
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, cbtn)
		cic := ui_make_box_s(&sh.ui, "##inb_hctx_ic", {.No_Touchy})
		cic.icon = .Message_Square; cic.icon_size = 14.0; cic.icon_color = sh.theme.text_muted_color
		cic.style.size = {ui_px(15.0), ui_px(15.0)}
		ct := ui_make_box_s(&sh.ui, "##inb_hctx_t", {.Draw_Text, .Text_Truncate, .No_Touchy})
		ct.text = ui_frame_string(&sh.ui, item.session_title)
		ct.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		ct.style.font = {size_dp = 11.0}
		ct.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
	}
}

@(private)
build_inbox_tab_btn :: proc(sh: ^Shell, id, label: string, count: int, active: bool, is_history: bool) {
	b := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable})
	b.role = .Button
	b.aria.label = ui_frame_string(&sh.ui, label)
	b.aria.selected = active
	b.style.size = {ui_children_sum(1.0), ui_px(38.0, 1.0)}
	b.style.direction = .Y
	b.style.align = {.Center, .End}
	b.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, b)
	if sig.clicked {
		sh.inbox_history_tab = is_history
		if len(sh.inbox_selected_id) > 0 {
			delete(sh.inbox_selected_id)
			sh.inbox_selected_id = ""
		}
		sh.inbox_selection_cleared = false
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, b)

	row := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##r", id)
	row.style.size = {ui_children_sum(1.0), ui_px(34.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.gap = 6.0
	ui_push_parent(&sh.ui, row)

	tl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "%s##l", id)
	tl.text = ui_frame_string(&sh.ui, label)
	tl.style.size = {ui_text_sz(6.0, 1.0), ui_px(22.0)}
	tl.style.font = {size_dp = 11.5, weight = active ? 600 : 400}
	tl.style.text_color = (active || sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color

	if !is_history && count > 0 {
		cnt := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .No_Touchy}, "%s##c", id)
		cnt.text = ui_frame_string(&sh.ui, fmt.tprintf("%d", count))
		cnt.style.size = {ui_text_sz(0, 1.0), ui_px(17.0)}
		cnt.style.min_size = {18.0, 17.0}
		cnt.style.padding = {5.0, 0, 5.0, 0}
		cnt.style.border_radius = {8.5, 8.5, 8.5, 8.5}
		cnt.style.background_color = sh.theme.accent_color
		cnt.style.font = {size_dp = 9.5, weight = 600}
		cnt.style.text_color = sh.theme.on_accent_color
		cnt.style.text_align = .Center
	}
	ui_pop_parent(&sh.ui)

	// Active bottom accent bar (`2px`)
	bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "%s##bar", id)
	bar.style.size = {ui_pct(1.0, 0.0), ui_px(2.0)}
	bar.style.background_color = active ? sh.theme.accent_color : Color{}
	ui_pop_parent(&sh.ui)
}

@(private)
build_inbox_waiting_row :: proc(sh: ^Shell, store: ^proto.Stream_Store, item: proto.Inbox_Item, idx: int, selected: bool) {
	card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##inb_wrow_%s_%d", item.id, idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 11.0, 12.0, 11.0}
	card.style.gap = 5.0
	card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	card.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, card)
	card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, selected ? 0.10 : 0.05 * card.hot_t)
	if sig.clicked {
		shell_set_inbox_selected_id(sh, item.id)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, card)

	kind_lbl, kind_ic, is_question := inbox_kind_info(sh, item.kind)
	dec_state := shell_inbox_decline_state(sh, item.id)

	// Top meta line: kind icon, kind label, session title, timestamp or hover Decline button
	m := ui_make_box_f(&sh.ui, {}, "##inb_wm_%d", idx)
	m.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
	m.style.direction = .X
	m.style.align = {.Start, .Center}
	m.style.gap = 6.0
	ui_push_parent(&sh.ui, m)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##inb_wic_%d", idx)
	ic.icon = kind_ic
	ic.icon_size = 13.0
	ic.icon_color = is_question ? sh.theme.accent_color : sh.theme.status_yellow
	ic.style.size = {ui_px(14.0), ui_px(14.0)}

	kl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##inb_wk_%d", idx)
	kl.text = ui_frame_string(&sh.ui, kind_lbl)
	kl.style.size = {ui_text_sz(2.0, 1.0), ui_px(16.0)}
	kl.style.font = {size_dp = 10.0, weight = 600}
	kl.style.text_color = sh.theme.text_muted_color

	ss := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##inb_wss_%d", idx)
	ss.text = ui_frame_string(&sh.ui, item.session_title)
	ss.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
	ss.style.font = {size_dp = 9.5}
	ss.style.text_color = sh.theme.text_muted_color

	qrej_id := fmt.tprintf("##inb_qrej_%s", item.id)
	qrej_key := ui_key_from_string(m.key, qrej_id)
	blocked_by_overlay := false
	if hb, ok := sh.ui.box_cache[sh.ui.hover_key]; ok && hb.effective_layer > LAYER_MAIN {
		blocked_by_overlay = true
	}
	card_has_pointer := !blocked_by_overlay && !rect_is_empty(card.rect) && rect_contains(card.rect, sh.ui.mouse)
	qrej_active := ui_key_eq(sh.ui.active_key, qrej_key)
	show_inline_decline := sig.hovered || card_has_pointer || qrej_active || ui_key_eq(sh.ui.hover_key, qrej_key)

	if dec_state == .Pending {
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##inb_wst_%d", idx), shell_tr(sh, .Inbox_Decline_Pending), .Accent)
	} else if dec_state == .Sending {
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##inb_wst_%d", idx), shell_tr(sh, .Inbox_Declining), .Accent)
	} else if dec_state == .Not_Sent {
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##inb_wst_%d", idx), shell_tr(sh, .Inbox_Not_Sent), .Red)
	} else if show_inline_decline {
		qrej := ui_button(&sh.ui, &sh.theme, qrej_id, shell_tr(sh, .Common_Decline), .X, .Danger, .Small)
		if qrej.clicked {
			shell_start_inbox_decline(sh, store, item.id)
		}
	} else {
		row_ts := shell_format_time(sh, item.created_at_ms)
		if len(row_ts) > 0 {
			tm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##inb_wtm_%d", idx)
			tm.text = ui_frame_string(&sh.ui, row_ts)
			tm.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
			tm.style.font = {size_dp = 9.5}
			tm.style.text_color = sh.theme.text_muted_color
		}
	}
	ui_pop_parent(&sh.ui)

	// Title
	if len(item.title) > 0 {
		ttl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##inb_wttl_%d", idx)
		ttl.text = ui_frame_string(&sh.ui, item.title)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = 11.5, weight = 600}
		ttl.style.text_color = sh.theme.text_color
	}

	// Summary
	if len(item.summary) > 0 {
		sum := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##inb_wsum_%d", idx)
		sum.text = ui_frame_string(&sh.ui, item.summary)
		sum.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		sum.style.font = {size_dp = 10.5}
		sum.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui)
}

@(private)
build_inbox_history_row :: proc(sh: ^Shell, item: proto.Inbox_History_Item, idx: int, selected: bool) {
	kind_lbl, kind_ic, is_question := inbox_kind_info(sh, item.kind)
	status_lbl, status_tone := inbox_history_status_info(sh, item, is_question)
	row_ts := shell_format_time(sh, item.resolved_at_ms)

	card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##inb_hrow_%s_%d", item.id, idx)
	card.role = .Option
	card.aria.selected = selected
	if len(item.title) > 0 && len(status_lbl) > 0 {
		card.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Inbox_History_Row_A11y, {
			{key = "title", value = item.title},
			{key = "status", value = status_lbl},
		}))
	} else if len(item.title) > 0 {
		card.aria.label = ui_frame_string(&sh.ui, item.title)
	} else if len(status_lbl) > 0 {
		card.aria.label = ui_frame_string(&sh.ui, status_lbl)
	}
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 10.0, 12.0, 10.0}
	card.style.gap = 5.0
	card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	card.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, card)
	card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, selected ? 0.10 : 0.05 * card.hot_t)
	if sig.clicked {
		shell_set_inbox_selected_id(sh, item.id)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, card)

	m := ui_make_box_f(&sh.ui, {}, "##inb_hm_%d", idx)
	m.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
	m.style.direction = .X
	m.style.align = {.Start, .Center}
	m.style.gap = 6.0
	ui_push_parent(&sh.ui, m)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##inb_hic_%d", idx)
	ic.icon = kind_ic
	ic.icon_size = 12.5
	ic.icon_color = is_question ? sh.theme.accent_color : sh.theme.text_muted_color
	ic.style.size = {ui_px(13.0), ui_px(13.0)}

	kl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##inb_hk_%d", idx)
	kl.text = ui_frame_string(&sh.ui, kind_lbl)
	kl.style.size = {ui_text_sz(2.0, 1.0), ui_px(16.0)}
	kl.style.font = {size_dp = 9.5, weight = 600}
	kl.style.text_color = sh.theme.text_muted_color

	ss := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##inb_hss_%d", idx)
	ss.text = ui_frame_string(&sh.ui, item.session_title)
	ss.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
	ss.style.font = {size_dp = 9.5}
	ss.style.text_color = sh.theme.text_muted_color

	if len(row_ts) > 0 {
		tm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##inb_htm_%d", idx)
		tm.text = ui_frame_string(&sh.ui, row_ts)
		tm.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
		tm.style.font = {size_dp = 9.5}
		tm.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui)

	if len(item.title) > 0 {
		t := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##inb_ht_%d", idx)
		t.text = ui_frame_string(&sh.ui, item.title)
		t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		t.style.font = {size_dp = 11.5, weight = 600}
		t.style.text_color = sh.theme.text_color
	}

	if len(status_lbl) > 0 {
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##inb_hp_%d", idx), status_lbl, status_tone)
	}
	ui_pop_parent(&sh.ui)
}
