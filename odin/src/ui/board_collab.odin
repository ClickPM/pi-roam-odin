package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 7: Collaborative Content Views & Live Session Info Debugger (M6)
// Markdown, Canvas, and HTML Widget open in Classic mode until S8+ adds native editors.
// Session Info reads live `session.info` with 4 tabs (Overview, Trace, Prompt, Tasks),
// hiding Context/Data tabs, omitting missing fields, labeling `tokensUsed` as cumulative
// without dividing by `tokensLimit` or drawing a usage ring, hiding `0 ms` durations, and
// rendering prompts through L1's wrapped-row `Virtual_File_Cache`.

Session_Info_Tab :: enum u8 {
	Overview = 0,
	Trace,
	Prompt,
	Tasks,
}

build_markdown_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_md_%d", pane_idx),
		shell_tr(sh, .Tab_Markdown),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_canvas_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_canvas_%d", pane_idx),
		shell_tr(sh, .Tab_Canvas),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_widget_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_widget_%d", pane_idx),
		shell_tr(sh, .Tab_Widget),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

@(private)
sinfo_status_badge :: proc(sh: ^Shell, raw_status: string) -> (label: string, tone: Pill_Tone, show: bool) {
	switch raw_status {
	// Trace steps carry upstream `StopReason` values, tasks carry `RunState` kinds or live tool states.
	case "running", "busy", "in_progress", "pending":
		return shell_tr(sh, .Transcript_Step_Running), .Accent, true
	case "error", "failed":
		return shell_tr(sh, .Transcript_Status_Failed), .Red, true
	case "ok", "done", "completed", "idle", "stop", "toolUse", "deferred":
		return shell_tr(sh, .Common_Done), .Green, true
	case "stopped", "aborted":
		return shell_tr(sh, .Transcript_Stopped), .Neutral, true
	case "length":
		return shell_tr(sh, .Session_Info_Status_Length), .Yellow, true
	}
	return "", .Neutral, false
}

@(private)
format_sinfo_duration :: proc(sh: ^Shell, ms: int) -> string {
	if ms <= 0 do return ""
	if ms < 1000 {
		return shell_tr_fmt(sh, .Common_Time_Ms, {{key = "value", value = fmt.tprintf("%d", ms)}})
	}
	sec := f64(ms) / 1000.0
	return shell_tr_fmt(sh, .Common_Time_Seconds, {{key = "value", value = fmt.tprintf("%.2f", sec)}})
}

@(private)
format_sinfo_cost :: proc(cost_usd: f64) -> string {
	if cost_usd < 0.01 {
		return fmt.tprintf("$%.4f", cost_usd)
	}
	return fmt.tprintf("$%.2f", cost_usd)
}

build_session_info_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.debug.session-info") : proto.route_home()
	si_status := proto.store_topic_status(store, .Session_Info)

	if !store.connected || !store.hello_valid {
		build_pane_state_view(sh, store, fmt.tprintf("##si_disc_%d", pane_idx), .Activity, sh.theme.text_muted_color, shell_tr(sh, .Session_Info_Title), shell_tr(sh, .Status_Not_Connected), "", {}, false, classic_target)
		return
	}

	if len(store.active_session_id) == 0 {
		build_pane_state_view(sh, store, fmt.tprintf("##si_nosess_%d", pane_idx), .Activity, sh.theme.text_muted_color, shell_tr(sh, .Session_Info_Title), shell_tr(sh, .Pane_No_Session))
		return
	}

	has_info := store.session_info.session == store.active_session_id
	if proto.store_topic_waiting(store, .Session_Info) || ((si_status == .Loading || si_status == .Disconnected) && !has_info) {
		build_pane_state_view(sh, store, fmt.tprintf("##si_load_%d", pane_idx), .Activity, sh.theme.text_muted_color, shell_tr(sh, .Session_Info_Title), shell_tr(sh, .Common_Loading), classic_route = classic_target)
		return
	}

	if si_status == .Failed && !has_info {
		build_pane_state_view(
			sh,
			store,
			fmt.tprintf("##si_fail_%d", pane_idx),
			.Alert_Circle,
			sh.theme.danger_color,
			shell_tr(sh, .Session_Info_Load_Failed),
			"",
			proto.store_topic_error(store, .Session_Info),
			{.Session_Info},
			false,
			classic_target,
		)
		return
	}

	if store.session_info.state == .Unavailable {
		build_pane_state_view(
			sh,
			store,
			fmt.tprintf("##si_unavail_%d", pane_idx),
			.Shield,
			sh.theme.text_muted_color,
			shell_tr(sh, .Session_Info_Title),
			shell_tr(sh, .Session_Info_No_Access),
			"",
			{.Session_Info},
			false,
			classic_target,
		)
		return
	}

	slot := clamp(pane_idx, 0, PANE_MAX_GROUPS - 1)
	layout := shell_pane_layout(sh, store)
	lg := layout.groups[slot]
	pane_w := lg.visible ? rect_w(lg.pod_rect) : max(240.0, sh.win_w * 0.42)
	narrow_hdr := pane_w < 340.0
	hdr_pad_x: f32 = narrow_hdr ? 8.0 : 14.0

	// ---- Header: 4 Underline Tabs (Overview, Trace, Prompt, Tasks) + Refresh + Classic ----
	hdr := ui_make_box_f(&sh.ui, {}, "##si_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {hdr_pad_x, 0, hdr_pad_x, 0}
	hdr.style.gap = narrow_hdr ? 4.0 : 8.0
	ui_push_parent(&sh.ui, hdr)

	tabs_row := ui_make_box_f(&sh.ui, {}, "##si_tabs_%d", pane_idx)
	tabs_row.style.size = {ui_children_sum(1.0), ui_px(36.0, 1.0)}
	tabs_row.style.direction = .X
	tabs_row.style.align = {.Start, .End}
	tabs_row.style.gap = narrow_hdr ? 10.0 : 16.0
	ui_push_parent(&sh.ui, tabs_row)

	tab_defs := [?]struct {
		tab: Session_Info_Tab,
		key: I18n_Key,
	}{
		{.Overview, .Session_Info_Tab_Overview},
		{.Trace, .Session_Info_Tab_Trace},
		{.Prompt, .Session_Info_Tab_Prompt},
		{.Tasks, .Session_Info_Tab_Tasks},
	}
	for td, ti in tab_defs {
		active := sh.session_info_tab == td.tab
		sig := ui_underline_tab(&sh.ui, &sh.theme, fmt.tprintf("##si_tab_%d_%d", pane_idx, ti), shell_tr(sh, td.key), active)
		if sig.clicked {
			sh.session_info_tab = td.tab
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // tabs_row

	sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##si_sp_%d", pane_idx)
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	acts_row := ui_make_box_f(&sh.ui, {}, "##si_acts_%d", pane_idx)
	acts_row.style.size = {ui_children_sum(1.0), ui_px(36.0, 1.0)}
	acts_row.style.direction = .X
	acts_row.style.align = {.End, .Center}
	acts_row.style.gap = 4.0
	ui_push_parent(&sh.ui, acts_row)

	refresh_flags: UI_Box_Flags = si_status == .Loading ? {.Disabled} : {}
	ref_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##si_ref_%d", pane_idx), .Refresh_CW, shell_tr(sh, .Common_Refresh), 28.0, extra_flags = refresh_flags, icon_size_dp = 14.0)
	if ref_sig.clicked {
		shell_request_topic_retry(sh, .Session_Info)
	}
	cl_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##si_cl_%d", pane_idx), .App_Window, shell_tr(sh, .Classic_Open), 28.0, icon_size_dp = 14.0)
	if cl_sig.clicked {
		open_in_classic(sh, store, classic_target)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // acts_row
	ui_pop_parent(&sh.ui) // hdr

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_hdiv_%d", pane_idx), true, true)

	// Inline error banner if refresh failed while retaining previous content
	if si_status == .Failed {
		eb := ui_make_box_f(&sh.ui, {.Draw_Background}, "##si_errbar_%d", pane_idx)
		eb.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		eb.style.direction = .X
		eb.style.align = {.Start, .Center}
		eb.style.padding = {12.0, 6.0, 12.0, 6.0}
		eb.style.gap = 8.0
		eb.style.background_color = color_with_alpha(sh.theme.danger_color, 0.10)
		ui_push_parent(&sh.ui, eb)

		et := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##si_errbar_t_%d", pane_idx)
		err_detail := proto.store_topic_error(store, .Session_Info)
		et.text = ui_frame_string(&sh.ui, len(err_detail) > 0 ? err_detail : shell_tr(sh, .Session_Info_Load_Failed))
		et.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		et.style.font = {size_dp = 10.5}
		et.style.text_color = sh.theme.danger_color

		rb := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##si_errbar_r_%d", pane_idx), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
		if rb.clicked {
			shell_request_topic_retry(sh, .Session_Info)
		}
		ui_pop_parent(&sh.ui)
	}

	// ---- Tab Content ----
	switch sh.session_info_tab {
	case .Overview:
		build_sinfo_overview_tab(sh, store, pane_idx, pane_w)
	case .Trace:
		build_sinfo_trace_tab(sh, store, pane_idx, pane_w)
	case .Prompt:
		build_sinfo_prompt_tab(sh, store, pane_idx, pane_w)
	case .Tasks:
		build_sinfo_tasks_tab(sh, store, pane_idx, pane_w)
	}
}

@(private)
build_sinfo_kv_row :: proc(sh: ^Shell, id, label, value: string, is_mono: bool = false) {
	row := ui_make_box_s(&sh.ui, id, {})
	row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Start}
	row.style.padding = {0, 6.0, 0, 6.0}
	row.style.gap = 12.0
	ui_push_parent(&sh.ui, row)

	k := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "%s##k", id)
	k.text = ui_frame_string(&sh.ui, label)
	// Same height as the value's first wrapped line, so the label and value share a baseline.
	k.style.size = {ui_px(130.0, 1.0), ui_px(is_mono ? 16.0 : 16.72)}
	k.style.font = {size_dp = 11.0}
	k.style.text_color = sh.theme.text_muted_color

	v := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##v", id)
	v.text = ui_frame_string(&sh.ui, value)
	v.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	v.style.font = {size_dp = is_mono ? 10.5 : 11.0, weight = 500, is_mono = is_mono}
	v.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)
}

SINFO_CONTENT_MAX_W_DP :: f32(860.0)

@(private)
sinfo_scroll_begin :: proc(sh: ^Shell, scroll_id: string, inner_id: string, gap: f32, pane_w: f32) -> ^UI_Box {
	scr := ui_make_box_s(&sh.ui, scroll_id, {.Clip, .Scroll_Y})
	scr.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	scr.style.direction = .Y
	scr.style.align = {.Center, .Start}
	ui_push_parent(&sh.ui, scr)

	pad_x: f32 = pane_w < 480.0 ? 16.0 : 24.0
	inner := ui_make_box_s(&sh.ui, inner_id, {})
	inner.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	inner.style.max_size = {SINFO_CONTENT_MAX_W_DP, 0}
	inner.style.direction = .Y
	inner.style.align = {.Start, .Start}
	inner.style.padding = {pad_x, 12.0, pad_x, 28.0}
	inner.style.gap = gap
	ui_push_parent(&sh.ui, inner)
	return scr
}

@(private)
sinfo_scroll_end :: proc(sh: ^Shell) {
	ui_pop_parent(&sh.ui) // inner
	ui_pop_parent(&sh.ui) // scr
}

@(private)
build_sinfo_overview_tab :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, pane_w: f32) {
	ov := store.session_info.overview
	sess_id := len(store.session_info.session) > 0 ? store.session_info.session : store.active_session_id

	has_any := len(sess_id) > 0 || len(ov.model) > 0 || len(ov.thinking) > 0 ||
		len(ov.working_dir) > 0 || len(ov.branch) > 0 || ov.tokens_used > 0 || ov.cost_usd > 0

	_ = sinfo_scroll_begin(sh, fmt.tprintf("##si_ov_scr_%d", pane_idx), fmt.tprintf("##si_ov_inner_%d", pane_idx), 10.0, pane_w)
	if !has_any {
		em := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##si_ov_empty_%d", pane_idx)
		em.text = ui_frame_string(&sh.ui, shell_tr(sh, .Session_Info_Empty))
		em.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		em.style.font = {size_dp = 11.5}
		em.style.text_color = sh.theme.text_muted_color
		sinfo_scroll_end(sh)
		return
	}

	// Details card (only fields that are actually present; never placeholder dashes)
	card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##si_ov_card_%d", pane_idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 6.0, 12.0, 6.0}
	card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	card.style.background_color = sh.theme.background
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	shown := 0
	if len(sess_id) > 0 {
		build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_id_%d", pane_idx), shell_tr(sh, .Session_Info_Session_Id), sess_id, is_mono = true)
		shown += 1
	}
	if len(ov.model) > 0 {
		if shown > 0 do _ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_d_m_%d", pane_idx), true, true)
		build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_m_%d", pane_idx), shell_tr(sh, .Common_Model), ov.model, is_mono = true)
		shown += 1
	}
	if len(ov.thinking) > 0 {
		if shown > 0 do _ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_d_th_%d", pane_idx), true, true)
		build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_th_%d", pane_idx), shell_tr(sh, .Session_Info_Thinking), ov.thinking)
		shown += 1
	}
	if len(ov.working_dir) > 0 {
		if shown > 0 do _ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_d_wd_%d", pane_idx), true, true)
		build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_wd_%d", pane_idx), shell_tr(sh, .Session_Info_Location), ov.working_dir, is_mono = true)
		shown += 1
	}
	if len(ov.branch) > 0 {
		if shown > 0 do _ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_d_br_%d", pane_idx), true, true)
		build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_br_%d", pane_idx), shell_tr(sh, .Common_Branch), ov.branch, is_mono = true)
		shown += 1
	}
	ui_pop_parent(&sh.ui) // card

	// Usage & Cost section: cumulative tokens ONLY (never divided by tokensLimit, no usage ring)
	if ov.tokens_used > 0 || ov.cost_usd > 0 {
		_ = ui_section_heading(&sh.ui, &sh.theme, fmt.tprintf("##si_uc_h_%d", pane_idx), shell_tr(sh, .Session_Info_Section_Usage_Cost))
		ucard := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##si_uc_card_%d", pane_idx)
		ucard.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		ucard.style.direction = .Y
		ucard.style.padding = {12.0, 6.0, 12.0, 6.0}
		ucard.style.border_radius = {8.0, 8.0, 8.0, 8.0}
		ucard.style.background_color = sh.theme.background
		ucard.style.border_color = sh.theme.hairline_color
		ucard.style.border_width = 1.0
		ui_push_parent(&sh.ui, ucard)

		ushown := 0
		if ov.tokens_used > 0 {
			build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_tok_%d", pane_idx), shell_tr(sh, .Session_Info_Tokens_Cumulative), fmt.tprintf("%d", ov.tokens_used), is_mono = true)
			ushown += 1
		}
		if ov.cost_usd > 0 {
			if ushown > 0 do _ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_d_cost_%d", pane_idx), true, true)
			build_sinfo_kv_row(sh, fmt.tprintf("##si_kv_cost_%d", pane_idx), shell_tr(sh, .Session_Info_Estimated_Cost), format_sinfo_cost(ov.cost_usd), is_mono = true)
		}
		ui_pop_parent(&sh.ui)
	}

	sinfo_scroll_end(sh)
}

@(private)
build_sinfo_trace_tab :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, pane_w: f32) {
	_ = sinfo_scroll_begin(sh, fmt.tprintf("##si_tr_scr_%d", pane_idx), fmt.tprintf("##si_tr_inner_%d", pane_idx), 6.0, pane_w)
	if len(store.session_info.trace) == 0 {
		em := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##si_tr_empty_%d", pane_idx)
		em.text = ui_frame_string(&sh.ui, shell_tr(sh, .Session_Info_Trace_Empty))
		em.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		em.style.font = {size_dp = 11.5}
		em.style.text_color = sh.theme.text_muted_color
		sinfo_scroll_end(sh)
		return
	}

	card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##si_tr_card_%d", pane_idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 6.0, 12.0, 6.0}
	card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	card.style.background_color = sh.theme.background
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	for step, i in store.session_info.trace {
		if i > 0 {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_tr_d_%d_%d", pane_idx, i), true, true)
		}
		row := ui_make_box_f(&sh.ui, {}, "##si_tr_r_%d_%d", pane_idx, i)
		row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		row.style.min_size = {0, 32.0}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.padding = {0, 4.0, 0, 4.0}
		row.style.gap = 8.0
		ui_push_parent(&sh.ui, row)

		nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##si_tr_n_%d_%d", pane_idx, i)
		nm.text = ui_frame_string(&sh.ui, step.step)
		nm.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		nm.style.font = {size_dp = 11.0, is_mono = true}
		nm.style.text_color = sh.theme.text_color

		// M1/M6: `ms == 0` means no duration data — never display "0 ms".
		if step.ms > 0 {
			dur := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##si_tr_ms_%d_%d", pane_idx, i)
			dur.text = ui_frame_string(&sh.ui, format_sinfo_duration(sh, step.ms))
			dur.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			dur.style.font = {size_dp = 10.5, is_mono = true}
			dur.style.text_color = sh.theme.text_muted_color
		}

		if blbl, btone, bshow := sinfo_status_badge(sh, step.status); bshow {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##si_tr_st_%d_%d", pane_idx, i), blbl, btone)
		}
		ui_pop_parent(&sh.ui)
	}

	ui_pop_parent(&sh.ui)
	sinfo_scroll_end(sh)
}

@(private)
build_sinfo_prompt_tab :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, pane_w: f32) {
	viewer := sinfo_scroll_begin(sh, fmt.tprintf("##si_pr_scr_%d", pane_idx), fmt.tprintf("##si_pr_inner_%d", pane_idx), 0.0, pane_w)

	if len(store.session_info.prompt) == 0 {
		em := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##si_pr_empty_%d", pane_idx)
		em.text = ui_frame_string(&sh.ui, shell_tr(sh, .Session_Info_Prompt_Empty))
		em.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		em.style.font = {size_dp = 11.5}
		em.style.text_color = sh.theme.text_muted_color
		sinfo_scroll_end(sh)
		return
	}

	// M6: Render potentially 64 KB system prompt using L1's wrapped-row virtualization cache.
	slot := clamp(pane_idx, 0, PANE_MAX_GROUPS - 1)
	pcache := &sh.virtual_prompt[slot]
	prompt_font := UI_Font_Spec{size_dp = 11.0, is_mono = true}

	vlist := ui_make_box_f(&sh.ui, {}, "##si_pr_vlist_%d", pane_idx)
	vlist.style.direction = .Y
	layout := shell_pane_layout(sh, store)
	lg := layout.groups[slot]
	pane_h := lg.visible ? rect_h(lg.pod_rect) : max(200.0, sh.win_h - 100.0)
	inner_w := min(pane_w, SINFO_CONTENT_MAX_W_DP)
	pad_x: f32 = pane_w < 480.0 ? 16.0 : 24.0
	avail_w := rect_w(vlist.rect) > 40.0 ? rect_w(vlist.rect) : max(200.0, inner_w - pad_x * 2.0)
	virtual_file_cache_sync(pcache, &sh.ui, store.session_info.prompt, store.session_info.prompt_rev, avail_w, prompt_font)

	cur_lsig := Virtual_Layout_Sig{
		win_w  = sh.win_w,
		pane_w = pane_w,
		pane_h = pane_h,
		zoomed = sh.panes.zoomed,
	}
	if (rect_is_empty(vlist.rect) || pcache.layout_sig != cur_lsig) && len(pcache.lines) > 0 {
		pcache.layout_sig = cur_lsig
		sh.effects.dirty = true
	}

	total_h := len(pcache.y_offsets) > 0 ? pcache.y_offsets[len(pcache.y_offsets) - 1] : 0.0
	vlist.style.size = {ui_pct(1.0, 0.0), ui_px(total_h, 1.0)}
	vis_y0, vis_y1 := virtual_compute_viewport_y(viewer, vlist, &pcache.prev_scroll_y, sh.win_h)
	first_ln, last_ln := virtual_visible_range(pcache.y_offsets[:], vis_y0, vis_y1)

	ui_push_parent(&sh.ui, vlist)
	top_h := first_ln > 0 ? pcache.y_offsets[first_ln] : 0.0
	if top_h > 0.5 {
		tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##si_pr_top_%d", pane_idx)
		tsp.style.size = {ui_pct(1.0, 0.0), ui_px(top_h, 1.0)}
	}

	for vi := first_ln; vi < last_ln; vi += 1 {
		span := pcache.lines[vi]
		row_h := pcache.y_offsets[vi + 1] - pcache.y_offsets[vi]
		line_txt := store.session_info.prompt[span.start:span.end]
		ln := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##si_pr_ln_%d_%d", pane_idx, vi)
		ln.text = ui_frame_string(&sh.ui, line_txt)
		ln.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
		ln.style.font = prompt_font
		ln.style.text_color = sh.theme.foreground
		ln.style.text_align = .Center_Left
	}

	bot_h := total_h - pcache.y_offsets[last_ln]
	if bot_h > 0.5 {
		bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##si_pr_bot_%d", pane_idx)
		bsp.style.size = {ui_pct(1.0, 0.0), ui_px(bot_h, 1.0)}
	}
	ui_pop_parent(&sh.ui) // vlist
	sinfo_scroll_end(sh)
}

@(private)
build_sinfo_tasks_tab :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, pane_w: f32) {
	_ = sinfo_scroll_begin(sh, fmt.tprintf("##si_tk_scr_%d", pane_idx), fmt.tprintf("##si_tk_inner_%d", pane_idx), 6.0, pane_w)
	if len(store.session_info.tasks) == 0 {
		em := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##si_tk_empty_%d", pane_idx)
		em.text = ui_frame_string(&sh.ui, shell_tr(sh, .Session_Info_Tasks_Empty))
		em.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		em.style.font = {size_dp = 11.5}
		em.style.text_color = sh.theme.text_muted_color
		sinfo_scroll_end(sh)
		return
	}

	_ = ui_section_heading(&sh.ui, &sh.theme, fmt.tprintf("##si_tk_h_%d", pane_idx), shell_tr(sh, .Session_Info_Section_Live_Tasks))
	card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##si_tk_card_%d", pane_idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 6.0, 12.0, 6.0}
	card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	card.style.background_color = sh.theme.background
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	for tk, i in store.session_info.tasks {
		if i > 0 {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##si_tk_d_%d_%d", pane_idx, i), true, true)
		}
		row := ui_make_box_f(&sh.ui, {}, "##si_tk_r_%d_%d", pane_idx, i)
		row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		row.style.min_size = {0, 34.0}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.padding = {0, 4.0, 0, 4.0}
		row.style.gap = 8.0
		ui_push_parent(&sh.ui, row)

		ttl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##si_tk_t_%d_%d", pane_idx, i)
		ttl.text = ui_frame_string(&sh.ui, len(tk.title) > 0 ? tk.title : tk.id)
		ttl.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		ttl.style.font = {size_dp = 11.5, weight = 500}
		ttl.style.text_color = sh.theme.text_color

		if blbl, btone, bshow := sinfo_status_badge(sh, tk.status); bshow {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##si_tk_st_%d_%d", pane_idx, i), blbl, btone)
		}
		ui_pop_parent(&sh.ui)
	}

	ui_pop_parent(&sh.ui)
	sinfo_scroll_end(sh)
}
