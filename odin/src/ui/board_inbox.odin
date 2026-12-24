package pi_odin_ui

import "core:fmt"
import "core:strings"
import a11y "../a11y"
import proto "../proto"

// Board 4: Inbox Dual-Pane Split Approval Center
// - Left L2 Pod (`360dp`): `Waiting for me` (with accent count badge) & `History` tabs, request rows
//   with icon, agent/author, session + workspace path, timestamp, hover `⋯` quick reject triggering
//   bottom-center 5-second Undo Toast (`inbox.undo`).
// - Right L2 Pod (`Grow`): scrollable approval/question detail with `Previous (K)` / `Next (J)` arrows,
//   counter, `Open conversation` button, pill status badges, command box or radio choices,
//   interactive Answer / Approve / Reject actions, and Context link card.

build_inbox_split_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// Split Container with `6dp` L1 translucent gap between the two L2 solid reading pods
	split := ui_make_box_s(&sh.ui, "##inbox_split", {})
	split.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	split.style.direction = .X
	split.style.padding = {0, 0, PANE_MARGIN_DP, PANE_MARGIN_DP}
	split.style.gap = PANE_MARGIN_DP
	ui_push_parent(&sh.ui, split)

	// =========================================================================
	// Left Pod (`380dp`): Waiting for me / History Tab List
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

	build_inbox_tab_btn(sh, "##inb_tab_wait", "Waiting for me", len(store.inbox_waiting), !sh.inbox_history_tab, false)
	build_inbox_tab_btn(sh, "##inb_tab_hist", "History", len(store.inbox_history), sh.inbox_history_tab, true)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##inbox_tdiv", true, true)

	// Scrollable Request List
	_ = ui_scroll_begin(&sh.ui, "##inbox_list_scroll", {8.0, 8.0, 8.0, 8.0}, 4.0)
	if !sh.inbox_history_tab {
		if len(store.inbox_waiting) == 0 {
			em := ui_make_box_s(&sh.ui, "##inb_empty", {.Draw_Text, .No_Touchy})
			em.text = "没有等待你的请求 / All caught up"
			em.style.size = {ui_pct(1.0, 0.0), ui_px(80.0)}
			em.style.font = {size_dp = 11.5}
			em.style.text_color = sh.theme.text_muted_color
			em.style.text_align = .Center
		} else {
			sh.inbox_selected_idx = clamp(sh.inbox_selected_idx, 0, len(store.inbox_waiting) - 1)
			for item, idx in store.inbox_waiting {
				build_inbox_waiting_row(sh, store, item, idx, idx == sh.inbox_selected_idx, now_s)
			}
		}
	} else {
		if len(store.inbox_history) == 0 {
			// Show realistic history samples if none arrived over stream yet
			Sample_Hist :: struct { who, sess, title, decision, at: string, ok: bool }
			samples := [?]Sample_Hist{
				{"Pi", "⌘K 面板合并 b525f59", "Push branch feat/unified-search to origin?", "Answered by Click", "11:02", true},
				{"Pi", "安全三角容差调参", "安全三角超时取 200 ms 还是 250 ms？", "Answered by Lin", "昨天", true},
				{"blur-bench", "σ=8dp 模糊核基准", "Install mesa-vulkan-drivers on radius-eu-1?", "Declined by Click", "昨天", false},
			}
			for sm, si in samples {
				build_inbox_history_row(sh, si, sm.who, sm.sess, sm.title, sm.decision, sm.at, sm.ok, si == sh.inbox_selected_idx)
			}
		} else {
			sh.inbox_selected_idx = clamp(sh.inbox_selected_idx, 0, len(store.inbox_history) - 1)
			for h, hi in store.inbox_history {
				ok := h.decision == "approved"
				dec_lbl := ok ? "Approved" : "Rejected"
				build_inbox_history_row(sh, hi, "Pi", h.session_title, h.title, dec_lbl, shell_format_time(sh, h.resolved_at_ms), ok, hi == sh.inbox_selected_idx)
			}
		}
	}
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui) // left

	// =========================================================================
	// Right Pod (`Grow`): Scrollable Approval / Question Detail Pane
	// =========================================================================
	right := ui_make_box_s(&sh.ui, "##inbox_right_pod", {.Clip, .Draw_Background, .Draw_Border})
	right.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	right.style.direction = .Y
	right.style.background_color = sh.theme.background
	right.style.border_color = sh.theme.hairline_color
	right.style.border_width = 1.0
	right.style.border_radius = {PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	ui_push_parent(&sh.ui, right)

	total_cnt := sh.inbox_history_tab ? max(len(store.inbox_history), 3) : len(store.inbox_waiting)

	// Detail Top Navigation Header (`42dp`): Prev (K) / Next (J) + Counter + Open conversation
	dhdr := ui_make_box_s(&sh.ui, "##inbox_dhdr", {})
	dhdr.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	dhdr.style.direction = .X
	dhdr.style.align = {.Start, .Center}
	dhdr.style.padding = {12.0, 0, 12.0, 0}
	dhdr.style.gap = 6.0
	ui_push_parent(&sh.ui, dhdr)

	prev_sig := ui_icon_button(&sh.ui, &sh.theme, "##inb_prev", .Chevron_Up, "Previous request (K)", 24.0)
	if prev_sig.clicked && sh.inbox_selected_idx > 0 {
		sh.inbox_selected_idx -= 1
		sh.effects.dirty = true
	}
	next_sig := ui_icon_button(&sh.ui, &sh.theme, "##inb_next", .Chevron_Down, "Next request (J)", 24.0)
	if next_sig.clicked && sh.inbox_selected_idx + 1 < total_cnt {
		sh.inbox_selected_idx += 1
		sh.effects.dirty = true
	}

	cnt_lbl := ui_make_box_s(&sh.ui, "##inb_counter", {.Draw_Text, .No_Touchy})
	cnt_lbl.text = ui_frame_string(&sh.ui, total_cnt > 0 ? fmt.tprintf("%d / %d", sh.inbox_selected_idx + 1, total_cnt) : "0 / 0")
	cnt_lbl.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	cnt_lbl.style.font = {size_dp = 10.5}
	cnt_lbl.style.text_color = sh.theme.text_muted_color

	sp := ui_make_box_s(&sh.ui, "##inb_dh_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	oc_sig := ui_button(&sh.ui, &sh.theme, "##inb_open_conv", "Open conversation", .Message_Square, .Ghost, .Default)
	if oc_sig.clicked {
		if !sh.inbox_history_tab && len(store.inbox_waiting) > 0 {
			sel := clamp(sh.inbox_selected_idx, 0, len(store.inbox_waiting) - 1)
			if len(store.inbox_waiting[sel].session_id) > 0 {
				select_session_by_id(sh, store, store.inbox_waiting[sel].session_id)
			} else {
				navigate_to_coding(sh, store)
			}
		} else {
			navigate_to_coding(sh, store)
		}
		sh.effects.dirty = true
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

	if !sh.inbox_history_tab && len(store.inbox_waiting) > 0 {
		sel := clamp(sh.inbox_selected_idx, 0, len(store.inbox_waiting) - 1)
		item := store.inbox_waiting[sel]
		is_perm := strings.contains(strings.to_lower(item.kind, context.temp_allocator), "approv") ||
		           strings.contains(strings.to_lower(item.kind, context.temp_allocator), "perm")

		// Pill Status Row
		prow := ui_make_box_s(&sh.ui, "##inb_pills", {})
		prow.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
		prow.style.direction = .X
		prow.style.align = {.Start, .Center}
		prow.style.gap = 8.0
		ui_push_parent(&sh.ui, prow)
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pkind", is_perm ? "Permission" : "Question", .Neutral)
		_ = ui_pill_badge(&sh.ui, &sh.theme, "##inb_pstat", is_perm ? "Waiting for approval" : "Waiting for an answer", .Yellow)
		ui_pop_parent(&sh.ui)

		// Title (`19dp` bold)
		ttl := ui_make_box_s(&sh.ui, "##inb_det_title", {.Draw_Text, .Text_Wrap, .No_Touchy})
		ttl.text = ui_frame_string(&sh.ui, item.title)
		ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ttl.style.font = {size_dp = 19.0, weight = 600}
		ttl.style.text_color = sh.theme.text_color

		// Author & Session Attribution Row
		arow := ui_make_box_s(&sh.ui, "##inb_det_auth", {})
		arow.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
		arow.style.direction = .X
		arow.style.align = {.Start, .Center}
		arow.style.gap = 8.0
		ui_push_parent(&sh.ui, arow)
		_ = ui_avatar(&sh.ui, "##inb_det_av", is_perm ? "B" : "P", is_perm ? PI_GOLD : PI_AQUA, 20.0)
		au := ui_make_box_s(&sh.ui, "##inb_det_who", {.Draw_Text, .No_Touchy})
		au.text = is_perm ? "blur-bench" : "Pi"
		au.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		au.style.font = {size_dp = 11.0, weight = 600}
		au.style.text_color = sh.theme.text_color
		sm := ui_make_box_s(&sh.ui, "##inb_det_sess", {.Draw_Text, .Text_Truncate, .No_Touchy})
		det_ts := shell_format_time(sh, item.created_at_ms)
		if len(item.session_title) > 0 && len(det_ts) > 0 {
			sm.text = ui_frame_string(&sh.ui, fmt.tprintf("%s · %s", item.session_title, det_ts))
		} else if len(item.session_title) > 0 {
			sm.text = ui_frame_string(&sh.ui, item.session_title)
		} else {
			sm.text = ui_frame_string(&sh.ui, det_ts)
		}
		sm.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		sm.style.font = {size_dp = 10.5}
		sm.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)

		// Summary Body
		if len(item.summary) > 0 {
			bd := ui_make_box_s(&sh.ui, "##inb_det_body", {.Draw_Text, .Text_Wrap, .No_Touchy})
			bd.text = ui_frame_string(&sh.ui, item.summary)
			bd.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			bd.style.font = {size_dp = 12.5}
			bd.style.text_color = sh.theme.foreground
		}

		if is_perm {
			// Command / File Write Preview Box
			cmdbox := ui_make_box_s(&sh.ui, "##inb_cmdbox", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .No_Touchy})
			cmdbox.text = "$ odin run bench/popup_reveal -- --gpu=integrated\n写入  ~/Projects/glass-renderer/config/glass.json\n  integrated_gpu.blur = \"full\""
			cmdbox.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			cmdbox.style.padding = {12.0, 10.0, 12.0, 10.0}
			cmdbox.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			cmdbox.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
			cmdbox.style.border_color = sh.theme.hairline_color
			cmdbox.style.font = {size_dp = 11.5, is_mono = true}
			cmdbox.style.text_color = sh.theme.foreground

			rem_sig := ui_checkbox_row(&sh.ui, &sh.theme, "##inb_remember", "对此会话记住这个选择", "之后同类命令不再询问", sh.inbox_remember_choice)
			if rem_sig.clicked {
				sh.inbox_remember_choice = !sh.inbox_remember_choice
				sh.effects.dirty = true
			}

			// Action Buttons
			acts := ui_make_box_s(&sh.ui, "##inb_perm_acts", {})
			acts.style.size = {ui_pct(1.0, 0.0), ui_px(36.0)}
			acts.style.direction = .X
			acts.style.align = {.End, .Center}
			acts.style.gap = 8.0
			ui_push_parent(&sh.ui, acts)
			dsig := ui_button(&sh.ui, &sh.theme, "##inb_decline_p", "Decline", .X, .Danger, .Large, false, {}, a11y.NODE_INBOX_REJECT_BASE + u64(sel))
			if dsig.clicked {
				shell_start_inbox_decline(sh, store, item.id)
			}
			ssig := ui_button(&sh.ui, &sh.theme, "##inb_allow_sess", "Allow for this session", .None, .Secondary, .Large)
			if ssig.clicked {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, item.id, "approve", "session"))
				shell_show_toast(sh, "已允许此会话执行 / Allowed for session", now_s)
				sh.effects.dirty = true
			}
			asig := ui_button(&sh.ui, &sh.theme, "##inb_allow_once", "Allow once", .Check, .Primary, .Large)
			if asig.clicked {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, item.id, "approve", "once"))
				shell_show_toast(sh, "已批准请求 / Allowed once", now_s)
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		} else {
			// Interactive Question Radio Options + Note Box + Submit/Decline (matched dynamically to item, `W-12`)
			_ = ui_divider(&sh.ui, &sh.theme, "##inb_qdiv", true, true)
			is_blur_q := strings.contains(strings.to_lower(item.title, context.temp_allocator), "blur") ||
			             strings.contains(item.title, "毛玻璃") ||
			             strings.contains(item.session_title, "毛玻璃")
			opts := is_blur_q ? [2][2]string{
				{"全分辨率 2-Pass 高斯模糊（推荐）", "4K 下 scissor 裁剪仅增 0.14 ms，亮色 L3 保持通透"},
				{"集显降级半分辨率模糊", "进一步降低显存带宽占用，但浅色毛玻璃边缘略软"},
			} : [2][2]string{
				{"保留 7 天兼容层", "旧客户端继续可用，到期后自动清理旧会话索引"},
				{"立即删除旧索引", "释放约 1.2 GB 存储，1.9 之前的客户端需重新登录"},
			}
			for op, oi in opts {
				osig := ui_checkbox_row(&sh.ui, &sh.theme, fmt.tprintf("##inb_opt_%d", oi), op[0], op[1], sh.inbox_radio_pick == oi, is_radio = true)
				if osig.clicked {
					sh.inbox_radio_pick = oi
					sh.effects.dirty = true
				}
			}

			nlbl := ui_make_box_s(&sh.ui, "##inb_nlbl", {.Draw_Text, .No_Touchy})
			nlbl.text = "补充说明"
			nlbl.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
			nlbl.style.font = {size_dp = 11.0, weight = 600}
			nlbl.style.text_color = sh.theme.text_color

			ta := ui_make_box_s(&sh.ui, "##inb_note_ta", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .Text_Input})
			ta.text = is_blur_q ? "优先保障浅色主题 backdrop_lift = 0.40 质感，若帧耗超过 1.5 ms 再回退。" : "请在兼容层到期前 24 小时发送提醒到 Inbox。"
			ta.style.size = {ui_pct(1.0, 0.0), ui_px(64.0, 1.0)}
			ta.style.padding = {10.0, 8.0, 10.0, 8.0}
			ta.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			ta.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
			ta.style.border_color = sh.theme.hairline_color
			ta.style.font = {size_dp = 11.5}
			ta.style.text_color = sh.theme.foreground
			ta.style.text_align = .Top_Left

			acts := ui_make_box_s(&sh.ui, "##inb_q_acts", {})
			acts.style.size = {ui_pct(1.0, 0.0), ui_px(36.0)}
			acts.style.direction = .X
			acts.style.align = {.End, .Center}
			acts.style.gap = 8.0
			ui_push_parent(&sh.ui, acts)
			dsig := ui_button(&sh.ui, &sh.theme, "##inb_decline_q", "Decline", .X, .Danger, .Large, false, {}, a11y.NODE_INBOX_REJECT_BASE + u64(sel))
			if dsig.clicked {
				shell_start_inbox_decline(sh, store, item.id)
			}
			ssig := ui_button(&sh.ui, &sh.theme, "##inb_submit_q", "Submit", .Check, .Primary, .Large)
			if ssig.clicked {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, item.id, "approve", opts[sh.inbox_radio_pick][0]))
				shell_show_toast(sh, "已提交回答 / Answer submitted", now_s)
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		}

		// Context Attribution Card (consistent with selected item!)
		_ = ui_section_heading(&sh.ui, &sh.theme, "##inb_ctx_h", "CONTEXT · 上下文溯源")
		cbtn := ui_make_box_s(&sh.ui, "##inb_ctx_row", {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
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
			if len(item.session_id) > 0 {
				select_session_by_id(sh, store, item.session_id)
			} else {
				navigate_to_coding(sh, store)
			}
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, cbtn)
		cic := ui_make_box_s(&sh.ui, "##inb_ctx_ic", {.No_Touchy})
		cic.icon = .Message_Square; cic.icon_size = 14.0; cic.icon_color = sh.theme.text_muted_color
		cic.style.size = {ui_px(15.0), ui_px(15.0)}
		ct := ui_make_box_s(&sh.ui, "##inb_ctx_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		ctx_quote := len(item.summary) > 0 ? fmt.tprintf("“来自会话「%s」：%s”", item.session_title, item.summary) : "“迁移脚本第 3/5 步需要决定旧会话索引的处理方式，我先暂停部署等待你在 Inbox 中确认。”"
		ct.text = ui_frame_string(&sh.ui, ctx_quote)
		ct.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		ct.style.font = {size_dp = 11.0}
		ct.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
	} else {
		em := ui_make_box_s(&sh.ui, "##inb_det_empty", {.Draw_Text, .No_Touchy})
		em.text = "选择左侧的一条请求查看详情 / Select a request on the left"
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
build_inbox_tab_btn :: proc(sh: ^Shell, id, label: string, count: int, active: bool, is_history: bool) {
	b := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable})
	b.style.size = {ui_children_sum(1.0), ui_px(38.0, 1.0)}
	b.style.direction = .Y
	b.style.align = {.Center, .End}
	b.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, b)
	if sig.clicked {
		sh.inbox_history_tab = is_history
		sh.inbox_selected_idx = 0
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
	tl.text = label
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
build_inbox_waiting_row :: proc(sh: ^Shell, store: ^proto.Stream_Store, item: proto.Inbox_Item, idx: int, selected: bool, now_s: f64) {
	card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##inb_wrow_%d", idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 11.0, 12.0, 11.0}
	card.style.gap = 5.0
	card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	card.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, card)
	card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, selected ? 0.10 : 0.05 * card.hot_t)
	if sig.clicked {
		sh.inbox_selected_idx = idx
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, card)

	is_perm := strings.contains(strings.to_lower(item.kind, context.temp_allocator), "approv") ||
	           strings.contains(strings.to_lower(item.kind, context.temp_allocator), "perm")

	// Top meta line: icon, author, session + path, timestamp / quick-reject `⋯`
	m := ui_make_box_f(&sh.ui, {}, "##inb_wm_%d", idx)
	m.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
	m.style.direction = .X
	m.style.align = {.Start, .Center}
	m.style.gap = 6.0
	ui_push_parent(&sh.ui, m)

	ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##inb_wic_%d", idx)
	ic.icon = is_perm ? .Shield : .Message_Square
	ic.icon_size = 13.0
	ic.icon_color = is_perm ? sh.theme.status_yellow : sh.theme.accent_color
	ic.style.size = {ui_px(14.0), ui_px(14.0)}

	who := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##inb_wwho_%d", idx)
	who.text = is_perm ? "Pi Agent" : "Pi"
	who.style.size = {ui_text_sz(4.0, 1.0), ui_px(16.0)}
	who.style.font = {size_dp = 10.0, weight = 600}
	who.style.text_color = sh.theme.text_muted_color

	ss := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##inb_wss_%d", idx)
	ss.text = ui_frame_string(&sh.ui, fmt.tprintf("%s · ~/Projects/pi-roam-odin", item.session_title))
	ss.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
	ss.style.font = {size_dp = 9.5}
	ss.style.text_color = sh.theme.text_muted_color

	if sig.hovered {
		qrej := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##inb_qrej_%d", idx), .Ellipsis, "Quick reject", 20.0)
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
	ttl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##inb_wttl_%d", idx)
	ttl.text = ui_frame_string(&sh.ui, item.title)
	ttl.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	ttl.style.font = {size_dp = 11.5, weight = 600}
	ttl.style.text_color = sh.theme.text_color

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
build_inbox_history_row :: proc(sh: ^Shell, idx: int, who, sess, title, decision, at: string, ok, selected: bool) {
	card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##inb_hrow_%d", idx)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.padding = {12.0, 10.0, 12.0, 10.0}
	card.style.gap = 5.0
	card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	card.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, card)
	card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, selected ? 0.10 : 0.05 * card.hot_t)
	if sig.clicked {
		sh.inbox_selected_idx = idx
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, card)

	m := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##inb_hm_%d", idx)
	m.text = ui_frame_string(&sh.ui, len(at) > 0 ? fmt.tprintf("%s · %s · %s", who, sess, at) : fmt.tprintf("%s · %s", who, sess))
	m.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
	m.style.font = {size_dp = 9.5}
	m.style.text_color = sh.theme.text_muted_color

	t := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##inb_ht_%d", idx)
	t.text = ui_frame_string(&sh.ui, title)
	t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	t.style.font = {size_dp = 11.5, weight = 600}
	t.style.text_color = sh.theme.text_color

	_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##inb_hp_%d", idx), decision, ok ? .Green : .Neutral)
	ui_pop_parent(&sh.ui)
}
