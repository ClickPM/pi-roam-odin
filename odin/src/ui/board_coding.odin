package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Board 1: Coding Session Multi-Pane Workspace Views
// - Chat / Transcript Pane (user bubbles, compaction marker, collapsible thinking & tool cards,
//   SubagentsBar capsule, full Composer with `@` mention chip, model/thinking/send-mode dropdowns,
//   accent-blue Context Meter Ring, and native CJK IME)
// - ChangesPane (Git Diff: branch header, Unified/Split toggle, changed file list, syntax/diff-tinted
//   lines with +/- gutters, and anchored inline review comment thread)
// - FilesPane & FilePane (breadcrumb bar, expandable folder/file tree, italic file tab, line-numbered code viewer)
// - TerminalsPane (crisp monospace ANSI 16-color terminal surface + right terminal list sidebar)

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

	if len(store.transcript_entries) == 0 {
		hero_box := ui_make_box_s(&sh.ui, "##start_hero", {})
		hero_box.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		hero_box.style.direction = .Y
		hero_box.style.align = {.Center, .Start}
		hero_box.style.padding = {16.0, 48.0, 16.0, 24.0}
		hero_box.style.gap = 10.0
		ui_push_parent(&sh.ui, hero_box)

		hic := ui_make_box_s(&sh.ui, "##hero_ic", {.Draw_Background, .Draw_Border, .No_Touchy})
		hic.icon = .Sparkles
		hic.icon_size = 20.0
		hic.icon_color = sh.theme.accent_color
		hic.style.size = {ui_px(42.0), ui_px(42.0)}
		hic.style.border_radius = {10.0, 10.0, 10.0, 10.0}
		hic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)
		hic.style.border_color = color_with_alpha(sh.theme.accent_color, 0.35)

		ht := ui_make_box_s(&sh.ui, "##hero_title", {.Draw_Text, .No_Touchy})
		ht.text = ui_frame_string(&sh.ui, len(store.pi_name) > 0 ? fmt.tprintf("%s · Pi Roam Remastered", store.pi_name) : "Pi Roam Remastered · Glass-Odin v1.0")
		ht.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
		ht.style.font = {size_dp = 17.0, weight = 600}
		ht.style.text_color = sh.theme.text_color
		ht.style.text_align = .Center

		hs := ui_make_box_s(&sh.ui, "##hero_sub", {.Draw_Text, .No_Touchy})
		hs.text = len(store.sessions) > 0 ? "在左侧选择一个会话，或在下方输入框直接开始对话" : "原生 Odin + wgpu 硬件渲染引擎已就绪 · 按 ⌘K 打开毛玻璃命令面板"
		hs.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		hs.style.font = {size_dp = 12.0}
		hs.style.text_color = sh.theme.text_muted_color
		hs.style.text_align = .Center
		ui_pop_parent(&sh.ui)
	} else {
		for entry, idx in store.transcript_entries {
			// Insert clickable Context Compaction marker after the first user turn
			if idx == 1 {
				build_compaction_marker(sh)
			}
			build_transcript_entry_box(sh, entry, idx)
		}
	}

	ui_pop_parent(&sh.ui) // col
	ui_scroll_end(&sh.ui)

	// Bottom Dock: SubagentsBar Capsule + Flagship Composer
	dock := ui_make_box_s(&sh.ui, "##composer_dock", {})
	dock.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	dock.style.padding = {14.0, 4.0, 14.0, 8.0}
	dock.style.gap = 6.0
	dock.style.direction = .Y
	dock.style.align = {.Center, .Start}
	ui_push_parent(&sh.ui, dock)

	// SubagentsBar capsule row
	sub_row := ui_make_box_s(&sh.ui, "##subagents_row", {})
	sub_row.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
	sub_row.style.max_size = {760.0, 24.0}
	sub_row.style.direction = .X
	sub_row.style.align = {.Start, .Center}
	sub_row.style.gap = 6.0
	ui_push_parent(&sh.ui, sub_row)

	sub_cap := ui_make_box_s(&sh.ui, "##subagents_chip", {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
	sub_cap.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	sub_cap.style.direction = .X
	sub_cap.style.align = {.Start, .Center}
	sub_cap.style.padding = {8.0, 0, 8.0, 0}
	sub_cap.style.gap = 6.0
	sub_cap.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	sub_cap.style.border_color = sh.theme.hairline_color
	sub_cap.style.border_width = 1.0
	sub_cap.style.cursor = .Pointer
	sc_sig := ui_signal_from_box(&sh.ui, sub_cap)
	sub_cap.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03 + 0.05 * sub_cap.hot_t)
	if sc_sig.clicked {
		panes_open_tab(&sh.panes, .Session_Info)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, sub_cap)
	// 3 colored pixel dots (Sky / Coral / Gold) matching prototype `.pxs`
	for col, di in ([3]Color{PI_SKY, PI_CORAL, PI_GOLD}) {
		pd := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##sub_dot_%d", di)
		pd.style.size = {ui_px(4.0), ui_px(4.0)}
		pd.style.border_radius = {1.0, 1.0, 1.0, 1.0}
		pd.style.background_color = col
	}
	sl := ui_make_box_s(&sh.ui, "##sub_lbl", {.Draw_Text, .No_Touchy})
	sl.text = "Subagents · 2 running"
	sl.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	sl.style.font = {size_dp = 10.5}
	sl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, sub_cap.hot_t)
	ui_pop_parent(&sh.ui) // sub_cap

	// `@` Mention Context Chip (hide when pane is narrow `<380dp` so right-edge share icon never clips! `M-38`)
	sub_avail_w := sh.win_w - shell_effective_rail_width(sh)
	sub_pane_w := (sh.panes.split_count > 1 && !sh.panes.zoomed && sh.win_w >= 860.0) ? sub_avail_w * clamp(sh.panes.divider.ratio, 0.28, 0.72) : sub_avail_w
	if sub_pane_w >= 380.0 {
		mchip := ui_make_box_s(&sh.ui, "##mention_chip", {.Draw_Background, .No_Touchy})
		mchip.style.size = {ui_children_sum(1.0), ui_px(22.0, 1.0)}
		mchip.style.direction = .X
		mchip.style.align = {.Start, .Center}
		mchip.style.padding = {6.0, 0, 6.0, 0}
		mchip.style.gap = 4.0
		mchip.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		mchip.style.background_color = color_with_alpha(sh.theme.accent_color, 0.16)
		ui_push_parent(&sh.ui, mchip)
		mic := ui_make_box_s(&sh.ui, "##mchip_ic", {.No_Touchy})
		mic.icon = .File_Code
		mic.icon_size = 11.5
		mic.icon_color = sh.theme.accent_color
		mic.style.size = {ui_px(12.0), ui_px(12.0)}
		ml := ui_make_box_s(&sh.ui, "##mchip_l", {.Draw_Text, .No_Touchy})
		ml.text = "@src/ui/menu.odin"
		ml.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		ml.style.font = {size_dp = 10.0, is_mono = true}
		ml.style.text_color = sh.theme.accent_color
		ui_pop_parent(&sh.ui)
	}

	sp := ui_make_box_s(&sh.ui, "##sub_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	sh_btn := ui_icon_button(&sh.ui, &sh.theme, "##sub_share", .Users, "Share session", 24.0)
	if sh_btn.clicked {
		shell_show_toast(sh, "邀请链接已复制 / Invite link copied", now_s)
	}
	ui_pop_parent(&sh.ui) // sub_row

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
	ed.aria.label = "Message Composer"
	ed.aria.value_text = ui_frame_string(&sh.ui, ime.text_buffer_string(&sh.composer))
	ed.a11y_id = a11y.NODE_COMPOSER_INPUT
	ed.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	ed.style.padding = {2.0, 4.0, 2.0, 4.0}
	ed.style.cursor = .IBeam
	esig := ui_signal_from_box(&sh.ui, ed)
	if esig.pressed {
		sh.composer_focused = true
	}
	if comp_active {
		sh.ui.focus_key = ed.key
	}
	start_proj_name := is_start ? find_project_name(store, current_start_project_id(store)) : ""
	start_ph := len(start_proj_name) > 0 ? shell_tr_fmt(sh, .Start_Composer_Placeholder, {{key = "place", value = start_proj_name}}) : shell_tr(sh, .Start_Work_Without_Project)
	sh.composer_draw = Text_Input_Draw_Data{
		buf         = &sh.composer,
		comp        = has_modal ? nil : &sh.ime_comp,
		theme       = &sh.theme,
		placeholder = is_start ? ui_frame_string(&sh.ui, start_ph) : "Message Pi… (Enter 发送 · Shift+Enter 换行)",
		font_size   = 12.0,
		focused     = comp_active,
		caret_out   = has_modal ? nil : &sh.live_caret,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &sh.composer_draw
	sh.composer_text_rect = ed.rect

	// Composer Action Bar (`+`, `@`, Chat mode, spacer, Stop / Send Mode split button)
	cbar := ui_make_box_s(&sh.ui, "##composer_bar", {})
	cbar.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	cbar.style.direction = .X
	cbar.style.align = {.Start, .Center}
	cbar.style.gap = 3.0
	ui_push_parent(&sh.ui, cbar)

	_ = ui_icon_button(&sh.ui, &sh.theme, "##comp_attach", .Paperclip, "Attach files", 26.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##comp_mention", .At_Sign, "Mention file or person", 26.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##comp_chatmode", .Message_Square, "Chat mode", 26.0)

	sp := ui_make_box_s(&sh.ui, "##comp_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	is_busy := store.transcript_run == .Busy && !is_start
	if is_busy {
		stop_sig := ui_button(&sh.ui, &sh.theme, "##composer_stop", "Stop Esc", .Square_Stop, .Ghost, .Default, false, {}, a11y.NODE_BTN_STOP)
		if stop_sig.clicked && len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_transcript_stop(store, store.active_session_id))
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

	// Below-card metadata strip: Model pill, Thinking level pill, Device chip, Context Meter Ring, Cache hit, Cost
	under := ui_make_box_s(&sh.ui, "##composer_under", {})
	under.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
	under.style.direction = .X
	under.style.align = {.Start, .Center}
	under.style.padding = {2.0, 0, 2.0, 0}
	under.style.gap = 4.0
	ui_push_parent(&sh.ui, under)

	if len(sh.selected_model) > 0 {
		msel := ui_dropdown_trigger(&sh.ui, &sh.theme, "##comp_model_dd", sh.selected_model, .None, sh.dropdown.open && sh.dropdown.kind == .Model, true)
		if msel.clicked {
			dropdown_open(&sh.dropdown, .Model, msel.box.rect, sh.win_w, sh.win_h, now_s, sh.selected_model)
			sh.effects.dirty = true
		}
	}
	if len(sh.selected_thinking) > 0 {
		tsel := ui_dropdown_trigger(&sh.ui, &sh.theme, "##comp_think_dd", sh.selected_thinking, .Brain, sh.dropdown.open && sh.dropdown.kind == .Thinking, true)
		if tsel.clicked {
			dropdown_open(&sh.dropdown, .Thinking, tsel.box.rect, sh.win_w, sh.win_h, now_s, sh.selected_thinking)
			sh.effects.dirty = true
		}
	}
	// Responsive footer degradation so narrow / 1100dp split panes never hard-clip right edge (`M-38`)
	avail_main_w := sh.win_w - shell_effective_rail_width(sh)
	split_active := !is_start && sh.panes.split_count > 1 && !sh.panes.zoomed && sh.win_w >= 860.0
	est_pane_w := split_active ? avail_main_w * clamp(sh.panes.divider.ratio, 0.28, 0.72) : avail_main_w
	if !is_start && est_pane_w >= 460.0 {
		loc := ui_make_box_s(&sh.ui, "##comp_loc", {.Draw_Text, .No_Touchy})
		loc.icon = .Laptop
		loc.icon_size = 12.0
		loc.icon_color = sh.theme.text_muted_color
		loc.text = "This device"
		loc.style.size = {ui_text_sz(6.0, 1.0), ui_px(22.0)}
		loc.style.padding = {4.0, 0, 4.0, 0}
		loc.style.font = {size_dp = 10.0}
		loc.style.text_color = sh.theme.text_muted_color
	}

	usp := ui_make_box_s(&sh.ui, "##under_sp", {.No_Touchy})
	usp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	if !is_start {
		// Accent-blue GPU Context Usage Ring (`124K/200K · 62%`)
		ctx_btn := ui_make_box_s(&sh.ui, "##ctx_ring_btn", {.Clickable, .Hoverable, .Draw_Background})
		ctx_btn.style.size = {ui_children_sum(1.0), ui_px(22.0, 1.0)}
		ctx_btn.style.direction = .X
		ctx_btn.style.align = {.Start, .Center}
		ctx_btn.style.padding = {5.0, 0, 5.0, 0}
		ctx_btn.style.gap = 5.0
		ctx_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		ctx_btn.style.cursor = .Pointer
		ctx_sig := ui_signal_from_box(&sh.ui, ctx_btn)
		ctx_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * ctx_btn.hot_t)
		if ctx_sig.clicked {
			panes_open_tab(&sh.panes, .Session_Info)
			sh.session_info_tab = 3 // Context tab
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, ctx_btn)

		used := store.session_info.overview.tokens_used > 0 ? store.session_info.overview.tokens_used : 124000
		lim := store.session_info.overview.tokens_limit > 0 ? store.session_info.overview.tokens_limit : 200000
		sh.context_ring_draw = Ring_Draw_Data{
			fraction  = clamp(f32(used) / f32(max(lim, 1)), 0.05, 1.0),
			track_col = sh.theme.divider_color,
			arc_col   = sh.theme.accent_color,
			thickness = 2.0,
		}
		rbox := ui_make_box_s(&sh.ui, "##ctx_ring_svg", {.No_Touchy})
		rbox.style.size = {ui_px(14.0), ui_px(14.0)}
		rbox.custom_draw = ui_ring_custom_draw
		rbox.custom_user = &sh.context_ring_draw

		rlbl := ui_make_box_s(&sh.ui, "##ctx_ring_lbl", {.Draw_Text, .No_Touchy})
		rlbl.text = ui_frame_string(&sh.ui, fmt.tprintf("%dK/%dK", used / 1000, lim / 1000))
		rlbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		rlbl.style.font = {size_dp = 9.5}
		rlbl.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui) // ctx_btn

		if est_pane_w >= 540.0 {
			meta := ui_make_box_s(&sh.ui, "##ctx_meta", {.Draw_Text, .No_Touchy})
			cost := store.session_info.overview.cost_usd > 0 ? store.session_info.overview.cost_usd : 0.42
			meta.text = ui_frame_string(&sh.ui, fmt.tprintf("CH 91%% · $%.2f", cost))
			meta.style.size = {ui_text_sz(4.0, 1.0), ui_px(18.0)}
			meta.style.font = {size_dp = 9.5}
			meta.style.text_color = sh.theme.text_muted_color
		}
	}
	ui_pop_parent(&sh.ui) // under
	ui_pop_parent(&sh.ui) // wrap
}

@(private)
build_compaction_marker :: proc(sh: ^Shell) {
	row := ui_make_box_s(&sh.ui, "##compact_mark", {.Clickable, .Hoverable})
	row.style.size = {ui_pct(1.0, 0.0), ui_px(20.0, 1.0)}
	row.style.direction = .X
	row.style.align = {.Center, .Center}
	row.style.gap = 10.0
	row.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, row)
	if sig.clicked {
		panes_open_tab(&sh.panes, .Summary)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, row)
	l1 := ui_make_box_s(&sh.ui, "##cm_l1", {.Draw_Background, .No_Touchy})
	l1.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}
	l1.style.background_color = sh.theme.hairline_color

	lbl := ui_make_box_s(&sh.ui, "##cm_lbl", {.Draw_Text, .No_Touchy})
	lbl.text = "Context compacted · Summary #3"
	lbl.style.size = {ui_text_sz(4.0, 1.0), ui_px(18.0)}
	lbl.style.font = {size_dp = 9.5}
	lbl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, row.hot_t)

	l2 := ui_make_box_s(&sh.ui, "##cm_l2", {.Draw_Background, .No_Touchy})
	l2.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}
	l2.style.background_color = sh.theme.hairline_color
	ui_pop_parent(&sh.ui)
}

@(private)
build_transcript_entry_box :: proc(sh: ^Shell, entry: proto.Transcript_Entry, idx: int) {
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

		thdr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##msg_th_%d", idx)
		thdr.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		thdr.style.direction = .X
		thdr.style.align = {.Start, .Center}
		thdr.style.padding = {10.0, 0, 10.0, 0}
		thdr.style.gap = 8.0
		thdr.style.cursor = .Pointer
		ui_push_parent(&sh.ui, thdr)

		tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##msg_tic_%d", idx)
		tic.icon = .Terminal
		tic.icon_size = 13.0
		tic.icon_color = sh.theme.text_muted_color
		tic.style.size = {ui_px(14.0), ui_px(14.0)}

		tn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##msg_tn_%d", idx)
		tn.text = ui_frame_string(&sh.ui, len(entry.tool_name) > 0 ? entry.tool_name : "tool")
		tn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		tn.style.font = {size_dp = 11.0, is_mono = true}
		tn.style.text_color = sh.theme.text_color

		if len(entry.tool_status) > 0 {
			st_tone := Pill_Tone.Neutral
			if entry.tool_status == "error" || entry.tool_status == "failed" {
				st_tone = .Red
			} else if entry.tool_status == "ok" || entry.tool_status == "done" {
				st_tone = .Green
			} else if entry.tool_status == "running" {
				st_tone = .Accent
			}
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##msg_ts_%d", idx), entry.tool_status, st_tone)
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
			tl.text = "思考了 12 秒"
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

			// Subtle footer actions (Copy, Quote, token & cost stamp)
			ft := ui_make_box_f(&sh.ui, {}, "##msg_a_ft_%d", idx)
			ft.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
			ft.style.direction = .X
			ft.style.align = {.Start, .Center}
			ft.style.gap = 4.0
			ui_push_parent(&sh.ui, ft)
			_ = ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_cp_%d", idx), .Copy, "Copy", 20.0)
			_ = ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##msg_qt_%d", idx), .Quote, "Quote", 20.0)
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
// ChangesPane (Git Diff: Unified / Split + File Tree + Inline Review Thread)
// ============================================================================

build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// 1. Branch & Diff Mode Header (`36dp`)
	hdr := ui_make_box_s(&sh.ui, "##diff_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 10.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	bic := ui_make_box_s(&sh.ui, "##diff_bic", {.No_Touchy})
	bic.icon = .Git_Branch
	bic.icon_size = 13.5
	bic.icon_color = sh.theme.accent_color
	bic.style.size = {ui_px(14.0), ui_px(14.0)}

	branch := len(store.git_branch) > 0 ? store.git_branch : "feat/glass-menu"
	base := len(store.git_base_branch) > 0 ? store.git_base_branch : "main"
	br_lbl := ui_make_box_s(&sh.ui, "##diff_br", {.Draw_Text, .No_Touchy})
	br_lbl.text = ui_frame_string(&sh.ui, branch)
	br_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	br_lbl.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
	br_lbl.style.text_color = sh.theme.text_color

	to_lbl := ui_make_box_s(&sh.ui, "##diff_to", {.Draw_Text, .No_Touchy})
	to_lbl.text = ui_frame_string(&sh.ui, fmt.tprintf("→ %s", base))
	to_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	to_lbl.style.font = {size_dp = 11.0, is_mono = true}
	to_lbl.style.text_color = sh.theme.text_muted_color

	sp := ui_make_box_s(&sh.ui, "##diff_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// Unified / Split segmented toggle (pure white raised card in Light mode matching prototype, `W-17`)
	seg := ui_make_box_s(&sh.ui, "##diff_seg", {.Draw_Background})
	seg.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	seg.style.direction = .X
	seg.style.align = {.Start, .Center}
	seg.style.padding = {2.0, 2.0, 2.0, 2.0}
	seg.style.gap = 2.0
	seg.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	seg.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	ui_push_parent(&sh.ui, seg)
	for lbl, si in ([2]string{"Unified", "Split"}) {
		on := (si == 1) == sh.diff_split_mode
		bflags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Text}
		if on && !sh.theme.is_dark do bflags += {.Draw_Border}
		b := ui_make_box_f(&sh.ui, bflags, "##diff_m_%d", si)
		b.text = lbl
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

	_ = ui_divider(&sh.ui, &sh.theme, "##diff_div1", true, true)

	File_Stat :: struct { path: string, a, d: int, is_new: bool }
	changed_list := make([dynamic]File_Stat, context.temp_allocator)
	tot_add := 0
	tot_del := 0
	if len(store.git_changed_files) > 0 {
		for cf in store.git_changed_files {
			append(&changed_list, File_Stat{
				path   = ui_frame_string(&sh.ui, cf.path),
				a      = cf.additions,
				d      = cf.deletions,
				is_new = cf.status == "A" || cf.status == "added" || cf.status == "??",
			})
			tot_add += cf.additions
			tot_del += cf.deletions
		}
	} else {
		append(&changed_list,
			File_Stat{"odin/src/ui/menu.odin", 14, 5, false},
			File_Stat{"odin/src/gpu/shaders/glass_blur.wgsl", 4, 2, false},
			File_Stat{"odin/src/ui/panes.odin", 9, 0, true},
		)
		tot_add = 27
		tot_del = 7
	}

	// 2. Commit & Stats Sub-bar (`32dp`)
	sub := ui_make_box_s(&sh.ui, "##diff_sub", {})
	sub.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
	sub.style.direction = .X
	sub.style.align = {.Start, .Center}
	sub.style.padding = {12.0, 0, 10.0, 0}
	sub.style.gap = 8.0
	ui_push_parent(&sh.ui, sub)

	cic := ui_make_box_s(&sh.ui, "##diff_cic", {.No_Touchy})
	cic.icon = .Git_Commit
	cic.icon_size = 13.0
	cic.icon_color = sh.theme.text_muted_color
	cic.style.size = {ui_px(14.0), ui_px(14.0)}

	cl := ui_make_box_s(&sh.ui, "##diff_cl", {.Draw_Text, .No_Touchy})
	commit_n := len(store.git_commits) > 0 ? len(store.git_commits) : 3
	cl.text = ui_frame_string(&sh.ui, fmt.tprintf("All changes · %d %s", commit_n, commit_n == 1 ? "commit" : "commits"))
	cl.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	cl.style.font = {size_dp = 10.5}
	cl.style.text_color = sh.theme.text_muted_color

	sp2 := ui_make_box_s(&sh.ui, "##diff_sp2", {.No_Touchy})
	sp2.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	fc := ui_make_box_s(&sh.ui, "##diff_fc", {.Draw_Text, .No_Touchy})
	fc.text = ui_frame_string(&sh.ui, fmt.tprintf("%d files", len(changed_list)))
	fc.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	fc.style.font = {size_dp = 10.5}
	fc.style.text_color = sh.theme.text_muted_color

	add_b := ui_make_box_s(&sh.ui, "##diff_add_tot", {.Draw_Text, .No_Touchy})
	add_b.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", tot_add))
	add_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	add_b.style.font = {size_dp = 10.5, is_mono = true, weight = 600}
	add_b.style.text_color = sh.theme.status_green

	del_b := ui_make_box_s(&sh.ui, "##diff_del_tot", {.Draw_Text, .No_Touchy})
	del_b.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", tot_del))
	del_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	del_b.style.font = {size_dp = 10.5, is_mono = true, weight = 600}
	del_b.style.text_color = sh.theme.status_red
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##diff_div2", true, true)

	// 3. Scrollable File Tree + Diff Hunks + Inline Review Comment Card
	_ = ui_scroll_begin(&sh.ui, "##diff_scroll", {0, 0, 0, 12.0}, 0)

	// Changed Files Summary List (strictly synchronized with `store.git_changed_files`, `W-12`)
	flist := ui_make_box_s(&sh.ui, "##diff_flist", {})
	flist.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	flist.style.direction = .Y
	flist.style.padding = {8.0, 4.0, 8.0, 6.0}
	flist.style.gap = 1.0
	ui_push_parent(&sh.ui, flist)

	for sf, fi in changed_list {
		fr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##df_row_%d", fi)
		fr.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
		fr.style.direction = .X
		fr.style.align = {.Start, .Center}
		fr.style.padding = {8.0, 0, 8.0, 0}
		fr.style.gap = 7.0
		fr.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		fr.style.cursor = .Pointer
		fs := ui_signal_from_box(&sh.ui, fr)
		fr.style.background_color = fs.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{}
		ui_push_parent(&sh.ui, fr)
		fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_ic_%d", fi)
		fic.icon = .File_Code
		fic.icon_size = 13.0
		fic.icon_color = sh.theme.text_muted_color
		fic.style.size = {ui_px(14.0), ui_px(14.0)}
		fp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_p_%d", fi)
		fp.text = sf.path
		fp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		fp.style.font = {size_dp = 11.0, is_mono = true}
		fp.style.text_color = sh.theme.text_color
		if sf.is_new {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##df_new_%d", fi), "Added", .Green)
		}
		fa := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_a_%d", fi)
		fa.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", sf.a))
		fa.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		fa.style.font = {size_dp = 10.0, is_mono = true}
		fa.style.text_color = sh.theme.status_green
		if sf.d > 0 {
			fd := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_d_%d", fi)
			fd.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", sf.d))
			fd.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			fd.style.font = {size_dp = 10.0, is_mono = true}
			fd.style.text_color = sh.theme.status_red
		}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // flist

	_ = ui_divider(&sh.ui, &sh.theme, "##diff_div3", true, true)

	// File Diff Header & Hunks (keep file header strictly consistent with displayed hunks! `W-12`)
	use_store_diff := len(store.git_diff_path) > 0 && len(store.git_hunks) > 0
	fh := ui_make_box_s(&sh.ui, "##diff_fh0", {.Draw_Background})
	fh.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
	fh.style.direction = .X
	fh.style.align = {.Start, .Center}
	fh.style.padding = {12.0, 0, 10.0, 0}
	fh.style.gap = 7.0
	fh.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
	ui_push_parent(&sh.ui, fh)
	fch := ui_make_box_s(&sh.ui, "##df_ch0", {.No_Touchy})
	fch.icon = .Chevron_Down
	fch.icon_size = 13.0
	fch.icon_color = sh.theme.text_muted_color
	fch.style.size = {ui_px(14.0), ui_px(14.0)}
	fn := ui_make_box_s(&sh.ui, "##df_fn0", {.Draw_Text, .No_Touchy})
	fn.text = use_store_diff ? ui_frame_string(&sh.ui, store.git_diff_path) : "odin/src/ui/menu.odin"
	fn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
	fn.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
	fn.style.text_color = sh.theme.text_color
	_ = ui_button(&sh.ui, &sh.theme, "##df_viewed", "Viewed", .Check, .Ghost, .Small)
	ui_pop_parent(&sh.ui)

	// Hunk Header Bar
	hk := ui_make_box_s(&sh.ui, "##diff_hunk0", {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy})
	hk.text = (use_store_diff && len(store.git_hunks[0].header) > 0) ? ui_frame_string(&sh.ui, store.git_hunks[0].header) : "@@ -241,4 +241,12 @@ update_menu_safe_triangle :: proc(tr: ^Safe_Triangle_Tracker)"
	hk.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
	hk.style.padding = {12.0, 0, 10.0, 0}
	hk.style.background_color = color_with_alpha(sh.theme.accent_color, 0.08)
	hk.style.font = {size_dp = 10.5, is_mono = true}
	hk.style.text_color = sh.theme.text_muted_color

	Diff_Row :: struct { kind: u8, o, n: string, code: string }
	rows_dyn := make([dynamic]Diff_Row, context.temp_allocator)
	if use_store_diff {
		for dl_item in store.git_hunks[0].lines {
			k: u8 = ' '
			if dl_item.kind == "add" || dl_item.kind == "+" do k = '+'
			else if dl_item.kind == "del" || dl_item.kind == "-" do k = '-'
			o_str := dl_item.old_line > 0 ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.old_line)) : ""
			n_str := dl_item.new_line > 0 ? ui_frame_string(&sh.ui, fmt.tprintf("%d", dl_item.new_line)) : ""
			append(&rows_dyn, Diff_Row{kind = k, o = o_str, n = n_str, code = ui_frame_string(&sh.ui, dl_item.text)})
		}
	}
	if len(rows_dyn) == 0 {
		sample_rows := [?]Diff_Row{
			{' ', "241", "241", "  hit := menu_hit_item_index(m, hit_level, pos)"},
			{'-', "242", "",    "  if hit != lvl.hovered_idx {"},
			{'-', "243", "",    "    sync_child_submenu(m, hit_level, hit)"},
			{'-', "244", "",    "  }"},
			{'+', "",    "242", "  apex := tr.aim_point - {8.0, 0} // 8dp forgiveness"},
			{'+', "",    "243", "  if point_in_triangle(cursor, apex, c_top, c_bot) {"},
			{'+', "",    "244", "    if now_s < tr.aim_timestamp_s + 0.200 {"},
			{'+', "",    "245", "      schedule_menu_wakeup(m, deadline, now_s)"},
			{'+', "",    "246", "      return tr.active_parent_idx, deadline"},
			{'+', "",    "247", "    }"},
			{'+', "",    "248", "  }"},
			{' ', "245", "249", "  return hovered_idx, 0"},
		}
		for sr in sample_rows do append(&rows_dyn, sr)
	}
	rows := rows_dyn[:]

	add_bg := color_with_alpha(sh.theme.status_green, sh.theme.is_dark ? 0.13 : 0.11)
	del_bg := color_with_alpha(sh.theme.status_red, sh.theme.is_dark ? 0.13 : 0.10)

	for r, ri in rows {
		ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##dln_%d", ri)
		ln.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		ln.style.min_size = {0, 20.0}
		ln.style.direction = .X
		ln.style.align = {.Start, .Start}
		ln.style.background_color = r.kind == '+' ? add_bg : (r.kind == '-' ? del_bg : Color{})
		ui_push_parent(&sh.ui, ln)

		// Left 2.5px diff indicator stripe on +/- rows
		st := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##dlns_%d", ri)
		st.style.size = {ui_px(2.5), ui_pct(1.0, 0.0)}
		st.style.min_size = {2.5, 20.0}
		st.style.background_color = r.kind == '+' ? sh.theme.status_green : (r.kind == '-' ? sh.theme.status_red : Color{})

		lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlno_%d", ri)
		lo.text = r.o
		lo.style.size = {ui_px(32.0), ui_px(20.0)}
		lo.style.padding = {0, 2.0, 6.0, 0}
		lo.style.font = {size_dp = 10.0, is_mono = true}
		lo.style.text_color = sh.theme.line_number_color
		lo.style.text_align = .Top_Right

		lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnn_%d", ri)
		lnew.text = r.n
		lnew.style.size = {ui_px(32.0), ui_px(20.0)}
		lnew.style.padding = {0, 2.0, 6.0, 0}
		lnew.style.font = {size_dp = 10.0, is_mono = true}
		lnew.style.text_color = sh.theme.line_number_color
		lnew.style.text_align = .Top_Right

		pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dlnpm_%d", ri)
		pm.text = r.kind == '+' ? "+" : (r.kind == '-' ? "−" : " ")
		pm.style.size = {ui_px(14.0), ui_px(20.0)}
		pm.style.padding = {0, 2.0, 0, 0}
		pm.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
		pm.style.text_color = r.kind == '+' ? sh.theme.status_green : (r.kind == '-' ? sh.theme.status_red : sh.theme.text_muted_color)
		pm.style.text_align = .Top_Center

		cd := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##dlnc_%d", ri)
		cd.text = r.code
		cd.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		cd.style.padding = {0, 2.0, 8.0, 2.0}
		cd.style.font = {size_dp = 11.0, is_mono = true}
		cd.style.text_color = sh.theme.foreground
		ui_pop_parent(&sh.ui)

		// Anchored Inline Review Comment Card right under line 245 (or last hunk line if shorter)!
		if ri == min(7, len(rows) - 1) {
			twrap := ui_make_box_s(&sh.ui, "##diff_thr_wrap", {})
			twrap.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			twrap.style.padding = {42.0, 6.0, 14.0, 8.0}
			ui_push_parent(&sh.ui, twrap)

			thr := ui_make_box_s(&sh.ui, "##diff_thr", {.Draw_Background, .Draw_Border})
			thr.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			thr.style.direction = .Y
			thr.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			thr.style.background_color = sh.theme.surface_color
			thr.style.border_color = sh.theme.divider_color
			thr.style.border_width = 1.0
			ui_push_parent(&sh.ui, thr)

			cm1 := ui_make_box_s(&sh.ui, "##diff_cm1", {})
			cm1.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			cm1.style.direction = .X
			cm1.style.padding = {10.0, 8.0, 10.0, 8.0}
			cm1.style.gap = 8.0
			ui_push_parent(&sh.ui, cm1)
			_ = ui_avatar(&sh.ui, "##diff_av1", "L", PI_CORAL, 20.0)
			c1b := ui_make_box_s(&sh.ui, "##diff_c1b", {})
			c1b.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
			c1b.style.direction = .Y
			c1b.style.gap = 2.0
			ui_push_parent(&sh.ui, c1b)
			c1h := ui_make_box_s(&sh.ui, "##diff_c1h", {.Draw_Text, .No_Touchy})
			c1h.text = "Lin · 14:30"
			c1h.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
			c1h.style.font = {size_dp = 10.0, weight = 600}
			c1h.style.text_color = sh.theme.text_color
			c1t := ui_make_box_s(&sh.ui, "##diff_c1t", {.Draw_Text, .Text_Wrap, .No_Touchy})
			c1t.text = (use_store_diff && strings.contains(store.git_diff_path, "font")) ? "这里用 2×2 过采样配合 4 相位子像素偏移，9–12dp 中英文字形在 1x 与 2x 屏上都非常锐利。" : "这里用 aim_timestamp_s 配合 200ms 硬件 wakeup，斜移向子菜单时非常跟手。"
			c1t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			c1t.style.font = {size_dp = 10.5}
			c1t.style.text_color = sh.theme.text_muted_color
			ui_pop_parent(&sh.ui)
			ui_pop_parent(&sh.ui)

			_ = ui_divider(&sh.ui, &sh.theme, "##diff_cm_div", true, true)

			cm_act := ui_make_box_s(&sh.ui, "##diff_cm_act", {})
			cm_act.style.size = {ui_pct(1.0, 0.0), ui_px(34.0, 1.0)}
			cm_act.style.direction = .X
			cm_act.style.align = {.Start, .Center}
			cm_act.style.padding = {8.0, 0, 8.0, 0}
			cm_act.style.gap = 6.0
			ui_push_parent(&sh.ui, cm_act)
			rinp := ui_make_box_s(&sh.ui, "##diff_rinp", {.Draw_Background, .Draw_Border, .Draw_Text})
			rinp.text = "Reply to thread…"
			rinp.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
			rinp.style.padding = {8.0, 0, 8.0, 0}
			rinp.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			rinp.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
			rinp.style.border_color = sh.theme.hairline_color
			rinp.style.font = {size_dp = 10.0}
			rinp.style.text_color = sh.theme.text_muted_color
			rsig := ui_button(&sh.ui, &sh.theme, "##diff_reply", "Reply", .None, .Primary, .Small)
			if rsig.clicked do shell_show_toast(sh, "已回复代码评审 / Reply posted", now_s)
			_ = ui_button(&sh.ui, &sh.theme, "##diff_resolve", "Resolve", .None, .Ghost, .Small)
			ui_pop_parent(&sh.ui)

			ui_pop_parent(&sh.ui) // thr
			ui_pop_parent(&sh.ui) // twrap
		}
	}

	// Second file hunk preview (`glass_blur.wgsl`)
	_ = ui_divider(&sh.ui, &sh.theme, "##diff_div4", true, true)
	fh2 := ui_make_box_s(&sh.ui, "##diff_fh1", {.Draw_Background})
	fh2.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
	fh2.style.direction = .X
	fh2.style.align = {.Start, .Center}
	fh2.style.padding = {12.0, 0, 10.0, 0}
	fh2.style.gap = 7.0
	fh2.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
	ui_push_parent(&sh.ui, fh2)
	fch2 := ui_make_box_s(&sh.ui, "##df_ch1", {.No_Touchy})
	fch2.icon = .Chevron_Down
	fch2.icon_size = 13.0
	fch2.icon_color = sh.theme.text_muted_color
	fch2.style.size = {ui_px(14.0), ui_px(14.0)}
	fn2 := ui_make_box_s(&sh.ui, "##df_fn1", {.Draw_Text, .No_Touchy})
	fn2.text = "odin/src/gpu/shaders/glass_blur.wgsl"
	fn2.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
	fn2.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
	fn2.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	rows2 := [?]Diff_Row{
		{' ', "63", "63", "  let y_luma = dot(straight_rgb, vec3<f32>(0.2126, 0.7152, 0.0722));"},
		{'-', "64", "",   "  let rgb_out = straight_rgb;"},
		{'+', "",   "64", "  let k = exp2(-2.0 * max(0.0, u.u_params.w));"},
		{'+', "",   "65", "  let y_lifted = 1.0 - (1.0 - y_luma) * k;"},
		{'+', "",   "66", "  let rgb_out = clamp(vec3(y_lifted) + (straight_rgb - y_luma) * sqrt(k), 0.0, 1.0);"},
	}
	for r, ri in rows2 {
		ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##dln2_%d", ri)
		ln.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		ln.style.min_size = {0, 20.0}
		ln.style.direction = .X
		ln.style.align = {.Start, .Start}
		ln.style.background_color = r.kind == '+' ? add_bg : (r.kind == '-' ? del_bg : Color{})
		ui_push_parent(&sh.ui, ln)
		st := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##dln2s_%d", ri)
		st.style.size = {ui_px(2.5), ui_pct(1.0, 0.0)}
		st.style.min_size = {2.5, 20.0}
		st.style.background_color = r.kind == '+' ? sh.theme.status_green : (r.kind == '-' ? sh.theme.status_red : Color{})
		lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dln2o_%d", ri)
		lo.text = r.o
		lo.style.size = {ui_px(32.0), ui_px(20.0)}
		lo.style.padding = {0, 2.0, 6.0, 0}
		lo.style.font = {size_dp = 10.0, is_mono = true}
		lo.style.text_color = sh.theme.line_number_color
		lo.style.text_align = .Top_Right
		lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dln2n_%d", ri)
		lnew.text = r.n
		lnew.style.size = {ui_px(32.0), ui_px(20.0)}
		lnew.style.padding = {0, 2.0, 6.0, 0}
		lnew.style.font = {size_dp = 10.0, is_mono = true}
		lnew.style.text_color = sh.theme.line_number_color
		lnew.style.text_align = .Top_Right
		pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##dln2p_%d", ri)
		pm.text = r.kind == '+' ? "+" : (r.kind == '-' ? "−" : " ")
		pm.style.size = {ui_px(14.0), ui_px(20.0)}
		pm.style.padding = {0, 2.0, 0, 0}
		pm.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
		pm.style.text_color = r.kind == '+' ? sh.theme.status_green : (r.kind == '-' ? sh.theme.status_red : sh.theme.text_muted_color)
		pm.style.text_align = .Top_Center
		cd := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##dln2c_%d", ri)
		cd.text = r.code
		cd.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		cd.style.padding = {0, 2.0, 8.0, 2.0}
		cd.style.font = {size_dp = 11.0, is_mono = true}
		cd.style.text_color = sh.theme.foreground
		ui_pop_parent(&sh.ui)
	}

	ui_scroll_end(&sh.ui)
}

// ============================================================================
// FilesPane & FilePane (Breadcrumb + Tree + Pending Italic Header + Code Viewer)
// ============================================================================

build_files_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	// Breadcrumb Bar (`36dp`)
	hdr := ui_make_box_s(&sh.ui, "##files_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 10.0, 0}
	hdr.style.gap = 6.0
	ui_push_parent(&sh.ui, hdr)

	fic := ui_make_box_s(&sh.ui, "##files_hic", {.No_Touchy})
	fic.icon = .Folder_Open
	fic.icon_size = 14.0
	fic.icon_color = sh.theme.accent_color
	fic.style.size = {ui_px(15.0), ui_px(15.0)}

	bc := ui_make_box_s(&sh.ui, "##files_bc", {.Draw_Text, .No_Touchy})
	bc.text = "~  ›  pi-roam-odin  ›  odin/src/ui"
	bc.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	bc.style.font = {size_dp = 11.0}
	bc.style.text_color = sh.theme.text_color

	_ = ui_icon_button(&sh.ui, &sh.theme, "##files_eye", .Eye, "Show hidden files", 24.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##files_more", .Ellipsis, "More", 24.0)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##files_div", true, true)

	// Split Body: Left Tree (`190dp`) + Right Line-Numbered Code Viewer
	body := ui_make_box_s(&sh.ui, "##files_body", {})
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left File Tree
	tree := ui_make_box_s(&sh.ui, "##files_tree", {.Clip, .Scroll_Y})
	tree.style.size = {ui_px(192.0, 1.0), ui_pct(1.0, 0.0)}
	tree.style.direction = .Y
	tree.style.padding = {6.0, 6.0, 6.0, 6.0}
	tree.style.gap = 1.0
	ui_push_parent(&sh.ui, tree)

	Tree_Node :: struct { name, path: string, depth: int, is_dir, open: bool }
	nodes := [?]Tree_Node{
		{"odin", "odin", 0, true, true},
		{"src", "odin/src", 1, true, true},
		{"gpu", "odin/src/gpu", 2, true, true},
		{"font.odin", "odin/src/gpu/font.odin", 3, false, false},
		{"glass_blur.wgsl", "odin/src/gpu/shaders/glass_blur.wgsl", 3, false, false},
		{"ui_uber.wgsl", "odin/src/gpu/shaders/ui_uber.wgsl", 3, false, false},
		{"ui", "odin/src/ui", 2, true, true},
		{"menu.odin", "odin/src/ui/menu.odin", 3, false, false},
		{"panes.odin", "odin/src/ui/panes.odin", 3, false, false},
		{"shell.odin", "odin/src/ui/shell.odin", 3, false, false},
		{"theme.odin", "odin/src/ui/theme.odin", 3, false, false},
		{"AGENTS.md", "AGENTS.md", 0, false, false},
		{"README.md", "README.md", 0, false, false},
	}

	for nd, ni in nodes {
		is_sel := !nd.is_dir && (sh.selected_file_name == nd.name)
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_nd_%d", ni)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(25.0, 1.0)}
		r.style.direction = .X
		r.style.align = {.Start, .Center}
		r.style.padding = {f32(6 + nd.depth * 12), 0, 6.0, 0}
		r.style.gap = 5.0
		r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		r.style.cursor = .Pointer
		sig := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.06 * r.hot_t)
		if sig.clicked && !nd.is_dir {
			sh.selected_file_name = nd.name
			if len(store.active_session_id) > 0 {
				emit_transport_msg(sh, proto.build_call_files_read(store, store.active_session_id, nd.path))
			}
			sh.effects.dirty = true
		}

		ui_push_parent(&sh.ui, r)
		if nd.is_dir {
			ch := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ch_%d", ni)
			ch.icon = nd.open ? .Chevron_Down : .Chevron_Right
			ch.icon_size = 11.0
			ch.icon_color = sh.theme.text_muted_color
			ch.style.size = {ui_px(11.0), ui_px(11.0)}
		}
		ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ic_%d", ni)
		ic.icon = nd.is_dir ? (nd.open ? .Folder_Open : .Folder) : (strings.has_suffix(nd.name, ".md") ? .File_Text : .File_Code)
		ic.icon_size = 13.0
		ic.icon_color = is_sel ? sh.theme.accent_color : sh.theme.text_muted_color
		ic.style.size = {ui_px(14.0), ui_px(14.0)}

		lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_lb_%d", ni)
		lb.text = nd.name
		lb.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		lb.style.font = {size_dp = 11.0, weight = is_sel ? 600 : 400}
		lb.style.text_color = (is_sel || sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // tree

	_ = ui_divider(&sh.ui, &sh.theme, "##files_vdiv", false, true)

	// Right Code Viewer
	viewer := ui_make_box_s(&sh.ui, "##files_viewer", {.Clip, .Scroll_Y})
	viewer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	viewer.style.direction = .Y
	viewer.style.padding = {0, 6.0, 0, 12.0}
	ui_push_parent(&sh.ui, viewer)

	// Pending vs Pinned file bar
	fbar := ui_make_box_s(&sh.ui, "##files_fbar", {})
	fbar.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
	fbar.style.direction = .X
	fbar.style.align = {.Start, .Center}
	fbar.style.padding = {12.0, 0, 12.0, 0}
	fbar.style.gap = 8.0
	ui_push_parent(&sh.ui, fbar)
	fn_lbl := ui_make_box_s(&sh.ui, "##files_cur_name", {.Draw_Text, .No_Touchy})
	fn_lbl.text = ui_frame_string(&sh.ui, len(sh.selected_file_name) > 0 ? sh.selected_file_name : "menu.odin")
	fn_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	fn_lbl.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
	fn_lbl.style.text_color = sh.theme.text_color
	_ = ui_pill_badge(&sh.ui, &sh.theme, "##files_lang", "Odin", .Neutral)
	ui_pop_parent(&sh.ui)

	code_lines := [?]string{
		"package pi_odin_ui",
		"",
		"// Instance-keyed 100ms reveal + 8dp / 200ms safe triangle",
		"SAFE_TRIANGLE_FORGIVENESS_DP :: f32(8.0)",
		"SAFE_TRIANGLE_TIMEOUT_S      :: f64(0.200)",
		"",
		"update_menu_safe_triangle :: proc(",
		"    tr: ^Safe_Triangle_Tracker,",
		"    hovered_idx: int,",
		"    cursor: Vec2,",
		"    now_s: f64,",
		"    dpi_scale: f32 = 1.0,",
		") -> (resolved_idx: int, wakeup_at_s: f64) {",
		"    forgiveness := SAFE_TRIANGLE_FORGIVENESS_DP * max(dpi_scale, 1.0)",
		"    apex := Vec2{tr.aim_point.x - forgiveness, tr.aim_point.y}",
		"    if point_in_triangle(cursor, apex, c_top, c_bot) {",
		"        deadline := tr.aim_timestamp_s + SAFE_TRIANGLE_TIMEOUT_S",
		"        if now_s < deadline do return tr.active_parent_idx, deadline",
		"    }",
		"    tr.active_parent_idx = hovered_idx",
		"    return hovered_idx, 0",
		"}",
	}

	if len(store.open_file_content) > 0 {
		iter := store.open_file_content
		ln_no := 1
		for line in strings.split_lines_iterator(&iter) {
			build_code_line(&sh.ui, &sh.theme, ln_no, line)
			ln_no += 1
			if ln_no > 80 do break
		}
	} else {
		for line, li in code_lines {
			build_code_line(&sh.ui, &sh.theme, li + 1, line)
		}
	}

	ui_pop_parent(&sh.ui) // viewer
	ui_pop_parent(&sh.ui) // body
}

@(private)
build_code_line :: proc(ctx: ^UI_Context, theme: ^Theme, num: int, text: string) {
	row := ui_make_box_f(ctx, {}, "##cln_%d", num)
	row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	row.style.min_size = {0, 20.0}
	row.style.direction = .X
	row.style.align = {.Start, .Start}
	ui_push_parent(ctx, row)

	nbox := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##clnn_%d", num)
	nbox.text = ui_frame_string(ctx, fmt.tprintf("%d", num))
	nbox.style.size = {ui_px(38.0), ui_px(20.0)}
	nbox.style.padding = {0, 2.0, 10.0, 0}
	nbox.style.font = {size_dp = 10.5, is_mono = true}
	nbox.style.text_color = theme.line_number_color
	nbox.style.text_align = .Top_Right

	cbox := ui_make_box_f(ctx, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##clnc_%d", num)
	cbox.text = ui_frame_string(ctx, text)
	cbox.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	cbox.style.padding = {0, 2.0, 12.0, 2.0}
	cbox.style.font = {size_dp = 11.5, is_mono = true}
	// Subtle syntax coloring based on line prefix (solid WCAG-compliant colors, `W-06`, `W-11`)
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
// TerminalsPane (ANSI 16-Color Monospace Surface + Terminal List Sidebar)
// ============================================================================

build_terminals_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	body := ui_make_box_s(&sh.ui, "##term_body", {})
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left ANSI 16-Color Terminal Surface
	surf := ui_make_box_s(&sh.ui, "##term_surf", {.Clip, .Scroll_Y})
	surf.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	surf.style.direction = .Y
	surf.style.padding = {14.0, 12.0, 14.0, 12.0}
	surf.style.gap = 2.0
	ui_push_parent(&sh.ui, surf)

	c_cyan := sh.theme.ansi[6].a > 0.1 ? sh.theme.ansi[6] : PI_AQUA
	c_green := sh.theme.ansi[2].a > 0.1 ? sh.theme.ansi[2] : sh.theme.status_green
	c_yellow := sh.theme.ansi[3].a > 0.1 ? sh.theme.ansi[3] : sh.theme.status_yellow
	c_blue := sh.theme.ansi[4].a > 0.1 ? sh.theme.ansi[4] : sh.theme.accent_color

	Term_Line :: struct { text: string, col: Color }
	tlines := [?]Term_Line{
		{"~/pi-roam-odin › git status -sb", c_cyan},
		{"## feat/p3-odin-7boards...origin/feat/p3-odin-7boards", c_green},
		{" M odin/src/gpu/font.odin", c_yellow},
		{" M odin/src/gpu/shaders/ui_uber.wgsl", c_yellow},
		{" M odin/src/ui/menu.odin", c_yellow},
		{"?? odin/src/ui/panes.odin", c_blue},
		{"", sh.theme.foreground},
		{"~/pi-roam-odin › odin test odin/src -all-packages", c_cyan},
		{"Finished 12 tests in 2.84s. All tests were successful.", c_green},
		{"", sh.theme.foreground},
		{"~/pi-roam-odin › visual_review --frames 12 --hidpi 2x", c_cyan},
		{"adapter   Apple M4 / DX12 · 2880×1800 @2x", sh.theme.text_muted_color},
		{"pass                 p50      p99", sh.theme.text_muted_color},
		{"capture + h-blur     0.06 ms  0.09 ms", sh.theme.foreground},
		{"v-blur + sdf clip    0.07 ms  0.10 ms", sh.theme.foreground},
		{"tint + border        0.01 ms  0.02 ms", sh.theme.foreground},
		{"total                0.14 ms  0.21 ms   budget 8.33 ms (120Hz)", c_green},
		{"", sh.theme.foreground},
		{"~/pi-roam-odin › █", c_cyan},
	}

	for tl, ti in tlines {
		row := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tln_%d", ti)
		row.text = tl.text
		row.style.size = {ui_pct(1.0, 0.0), ui_px(19.0, 1.0)}
		row.style.font = {size_dp = 11.5, is_mono = true}
		row.style.text_color = tl.col
	}
	ui_pop_parent(&sh.ui) // surf

	_ = ui_divider(&sh.ui, &sh.theme, "##term_vdiv", false, true)

	// Right Terminal List Sidebar (`152dp`)
	tlist := ui_make_box_s(&sh.ui, "##term_list", {})
	tlist.style.size = {ui_px(152.0, 1.0), ui_pct(1.0, 0.0)}
	tlist.style.direction = .Y
	tlist.style.padding = {6.0, 6.0, 6.0, 6.0}
	tlist.style.gap = 3.0
	ui_push_parent(&sh.ui, tlist)

	// Show live terminals from store, or 2 realistic defaults
	if len(store.terminals) > 0 {
		for tm, ti in store.terminals {
			on := ti == sh.active_terminal_idx
			r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##tm_r_%d", ti)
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
			tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tm_ic_%d", ti)
			tic.icon = .Terminal
			tic.icon_size = 13.0
			tic.icon_color = on ? sh.theme.text_color : sh.theme.text_muted_color
			tic.style.size = {ui_px(14.0), ui_px(14.0)}
			tl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tm_l_%d", ti)
			tl.text = ui_frame_string(&sh.ui, len(tm.title) > 0 ? tm.title : tm.id)
			tl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			tl.style.font = {size_dp = 11.0}
			tl.style.text_color = on ? sh.theme.text_color : sh.theme.text_muted_color
			if tm.running {
				rd := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##tm_d_%d", ti)
				rd.style.size = {ui_px(6.0), ui_px(6.0)}
				rd.style.border_radius = {3.0, 3.0, 3.0, 3.0}
				rd.style.background_color = sh.theme.accent_color
			}
			ui_pop_parent(&sh.ui)
		}
	} else {
		samples := [?][2]string{{"zsh", "~/pi-roam-odin"}, {"bench", "visual_review"}}
		for sm, si in samples {
			on := si == sh.active_terminal_idx
			r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##tms_r_%d", si)
			r.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
			r.style.direction = .X
			r.style.align = {.Start, .Center}
			r.style.padding = {8.0, 0, 6.0, 0}
			r.style.gap = 6.0
			r.style.border_radius = {5.0, 5.0, 5.0, 5.0}
			r.style.cursor = .Pointer
			sig := ui_signal_from_box(&sh.ui, r)
			r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, on ? 0.12 : 0.06 * r.hot_t)
			if sig.clicked {
				sh.active_terminal_idx = si
				sh.effects.dirty = true
			}
			ui_push_parent(&sh.ui, r)
			tic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tms_ic_%d", si)
			tic.icon = .Terminal
			tic.icon_size = 13.0
			tic.icon_color = on ? sh.theme.text_color : sh.theme.text_muted_color
			tic.style.size = {ui_px(14.0), ui_px(14.0)}
			col := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tms_c_%d", si)
			col.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
			col.style.direction = .Y
			ui_push_parent(&sh.ui, col)
			t1 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##tms_t1_%d", si)
			t1.text = sm[0]
			t1.style.size = {ui_pct(1.0, 0.0), ui_px(15.0)}
			t1.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
			t1.style.text_color = on ? sh.theme.text_color : sh.theme.text_muted_color
			t2 := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tms_t2_%d", si)
			t2.text = sm[1]
			t2.style.size = {ui_pct(1.0, 0.0), ui_px(13.0)}
			t2.style.font = {size_dp = 9.0}
			t2.style.text_color = sh.theme.text_muted_color
			ui_pop_parent(&sh.ui)
			if si == 1 {
				rd := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##tms_d_%d", si)
				rd.style.size = {ui_px(6.0), ui_px(6.0)}
				rd.style.border_radius = {3.0, 3.0, 3.0, 3.0}
				rd.style.background_color = sh.theme.accent_color
			}
			ui_pop_parent(&sh.ui)
		}
	}

	nt_sig := ui_button(&sh.ui, &sh.theme, "##term_new_btn", "New terminal", .Plus, .Ghost, .Default)
	if nt_sig.clicked {
		if len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_terminals_create(store, store.active_session_id, "zsh"))
		}
		shell_show_toast(sh, "已创建终端 / Terminal created", now_s)
	}
	ui_pop_parent(&sh.ui) // tlist
	ui_pop_parent(&sh.ui) // body

	// Bottom Status Strip (`28dp`)
	_ = ui_divider(&sh.ui, &sh.theme, "##term_fdiv", true, true)
	ft := ui_make_box_s(&sh.ui, "##term_foot", {})
	ft.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	ft.style.direction = .X
	ft.style.align = {.Start, .Center}
	ft.style.padding = {12.0, 0, 12.0, 0}
	ft.style.gap = 8.0
	ui_push_parent(&sh.ui, ft)
	dot := ui_make_box_s(&sh.ui, "##term_ok", {.Draw_Background, .No_Touchy})
	dot.style.size = {ui_px(6.0), ui_px(6.0)}
	dot.style.border_radius = {3.0, 3.0, 3.0, 3.0}
	dot.style.background_color = sh.theme.status_green
	l1 := ui_make_box_s(&sh.ui, "##term_fl1", {.Draw_Text, .No_Touchy})
	l1.text = "Connected · This device"
	l1.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
	l1.style.font = {size_dp = 10.0}
	l1.style.text_color = sh.theme.text_muted_color
	l2 := ui_make_box_s(&sh.ui, "##term_fl2", {.Draw_Text, .No_Touchy})
	l2.text = "zsh · 120×40"
	l2.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
	l2.style.font = {size_dp = 10.0, is_mono = true}
	l2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Compaction Summary & Session Settings Panes
// ============================================================================

build_summary_pane :: proc(sh: ^Shell) {
	hdr := ui_make_box_s(&sh.ui, "##sum_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {14.0, 0, 14.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)
	ic := ui_make_box_s(&sh.ui, "##sum_ic", {.No_Touchy})
	ic.icon = .Quote; ic.icon_size = 14.0; ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(15.0), ui_px(15.0)}
	t := ui_make_box_s(&sh.ui, "##sum_t", {.Draw_Text, .No_Touchy})
	t.text = "Summary #3"
	t.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	t.style.font = {size_dp = 12.0, weight = 600}
	t.style.text_color = sh.theme.text_color
	s := ui_make_box_s(&sh.ui, "##sum_s", {.Draw_Text, .No_Touchy})
	s.text = "压缩前 178K → 压缩后 41K tokens"
	s.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	s.style.font = {size_dp = 10.5}
	s.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)
	_ = ui_divider(&sh.ui, &sh.theme, "##sum_div", true, true)

	_ = ui_scroll_begin(&sh.ui, "##sum_scroll", {24.0, 18.0, 24.0, 24.0}, 10.0)
	lines := [?][2]string{
		{"目标", "修复级联菜单闪帧与斜移误切，并将亮色主题毛玻璃 backdrop_lift 固化为 0.40。"},
		{"已确认", "• 闪帧源于 popup_key 缺少 items_id 内容键\n• 误切源于安全三角缺少 8dp 后向容差与 200ms 硬件唤醒\n• 2x2 超采样字形图集与顶部 1px 高光边缘已就绪"},
		{"待办", "• 在 12 张真实 DX12 GPU 帧上逐像素复核视觉与交互"},
	}
	for p, pi in lines {
		h := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##sum_h_%d", pi)
		h.text = p[0]
		h.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		h.style.font = {size_dp = 13.5, weight = 600}
		h.style.text_color = sh.theme.text_color
		b := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##sum_b_%d", pi)
		b.text = p[1]
		b.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		b.style.font = {size_dp = 12.0}
		b.style.text_color = sh.theme.foreground
	}
	ui_scroll_end(&sh.ui)
}

build_session_settings_pane :: proc(sh: ^Shell) {
	hdr := ui_make_box_s(&sh.ui, "##sset_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {14.0, 0, 14.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)
	t := ui_make_box_s(&sh.ui, "##sset_t", {.Draw_Text, .No_Touchy})
	t.text = "Session Settings"
	t.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	t.style.font = {size_dp = 12.0, weight = 600}
	t.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)
	_ = ui_divider(&sh.ui, &sh.theme, "##sset_div", true, true)

	_ = ui_scroll_begin(&sh.ui, "##sset_scroll", {20.0, 14.0, 20.0, 20.0}, 8.0)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sset_g1", "THINGS IN THIS SESSION")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sset_ck1", "新会话默认与项目成员共享", "成员可以查看并发送消息", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sset_ck2", "允许成员批准权限请求", "批准操作会记录回答人", false)
	ui_scroll_end(&sh.ui)
}
