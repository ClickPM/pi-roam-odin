package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import proto "../proto"

// Board 1: Coding Review Panes (ChangesPane & FilesPane)
// - ChangesPane: live git.status + git.diff, per-session Uncommitted/Branch scope, and virtualized hunks.
// - FilesPane: live files.tree + files.read, directory navigation, and virtualized code viewer.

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

// S7-A A4: Returns true when `cur` can step up to a parent folder within `boundary`
// (when `boundary` is empty, any non-root full path can go up to its filesystem root).
files_can_go_up :: proc(cur, boundary: string) -> bool {
	if len(cur) == 0 do return false
	if len(boundary) > 0 {
		depth, ok := proto.path_is_below(boundary, cur)
		return ok && depth > 0
	}
	parts, ok := proto.path_parts(cur, "", context.temp_allocator)
	return ok && len(parts.names) > 0
}

// S7-A A4: Computes parent folder of `cur` clamped at `boundary` (using `context.temp_allocator`).
// When `boundary` is non-empty and the parent equals `boundary`, returns `boundary` (or `""` if caller maps working dir).
files_parent_path :: proc(cur, boundary: string) -> string {
	if !files_can_go_up(cur, boundary) do return ""
	parent, ok := proto.path_parent(cur, context.temp_allocator)
	if !ok do return ""
	if len(boundary) > 0 {
		if depth, is_b := proto.path_is_below(boundary, parent); !is_b || depth == 0 {
			return ""
		}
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
			append(&sh.sel_targets, Sel_Target{
				kind        = .Diff_Viewer,
				region      = .Diff,
				scroll_box  = scroll_box,
				content_box = vlist,
				layer       = ui_top_layer(&sh.ui),
				pane_idx    = pane_idx,
				diff_cache  = dcache,
				code_font   = code_font,
			})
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
					cd := ui_make_box_f(&sh.ui, {.No_Touchy}, "##dlnc_%d_%d", pane_idx, row_idx)
					cd.text = ui_frame_string(&sh.ui, seg_txt)
					cd.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
					cd.style.padding = {4.0, 0, 8.0, 0}
					cd.style.font = code_font
					cd.style.text_color = sh.theme.foreground
					cd.style.text_align = .Center_Left
					cd_draw := ui_frame_new(&sh.ui, Code_Line_Draw_Data)
					cd_draw^ = Code_Line_Draw_Data{
						sh             = sh,
						is_diff        = true,
						diff_hunk      = vr.hunk_idx,
						diff_line      = vr.line_idx,
						line_rel_start = vr.seg_start,
						line_rel_end   = vr.seg_end,
						full_line_len  = len(dl_item.text),
					}
					cd.custom_draw = code_line_custom_draw
					cd.custom_user = cd_draw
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
// FilesPane (S7-A A5–A7: Tree with lazy `files.list`, Breadcrumbs + PathMenu,
//            Symlinks via `files.info`, Refresh preserving scroll/selection,
//            and O(1) virtualized rows for thousands of expanded entries)
// ============================================================================

FILES_TREE_ROW_H_DP   :: f32(26.0)
FILES_TREE_ROW_GAP_DP :: f32(1.0)
FILES_TREE_STRIDE_DP  :: FILES_TREE_ROW_H_DP + FILES_TREE_ROW_GAP_DP
FILES_TREE_MAX_DEPTH  :: 64

Files_Dir_Status :: enum u8 {
	Idle = 0,
	Loading,
	Ready,
	Failed,
}

Files_Dir_Cache :: struct {
	status:         Files_Dir_Status,
	has_loaded:     bool,
	entries:        [dynamic]proto.File_Entry, // owned strings
	has_total:      bool,
	total:          int,
	error_msg:      string, // owned
	latest_call_id: string, // owned
	req_hidden:     bool,
}

Files_Flat_Row_Kind :: enum u8 {
	Entry = 0,
	Loading,
	Failed,
	Empty,
	More_Hidden,
}

Files_Flat_Row :: struct {
	kind:        Files_Flat_Row_Kind,
	depth:       int,
	name:        string, // owned
	path:        string, // owned (entry path for .Entry, owning folder path for status rows)
	is_dir:      bool,
	is_link:     bool,
	is_expanded: bool,
	remaining:   int,    // for .More_Hidden
	error_msg:   string, // owned (for .Failed)
}

Files_Tree_State :: struct {
	session_id:         string, // owned
	expanded:           map[string]bool,
	dirs:               map[string]Files_Dir_Cache,

	// Cached flattened rows: recomputed only when tree state or root snapshot changes (0 work on idle frames).
	tree_version:       u64,
	flat_valid:         bool,
	flat_tree_version:  u64,
	flat_root_rev:      u64,
	flat_root_path:     string, // owned
	flat_rows:          [dynamic]Files_Flat_Row,
	flat_recompute_cnt: u64,
	prev_scroll_y:      f32,

	// A7: Link lookup (`files.info`) — latest click wins, discarded on session switch.
	link_call_id:       string, // owned
	link_session_id:    string, // owned
	link_path:          string, // owned
	link_error:         string, // owned
	link_failed:        bool,
}

@(private)
files_dir_cache_free_entries :: proc(dc: ^Files_Dir_Cache) {
	for &e in dc.entries {
		if len(e.name) > 0 do delete(e.name)
		if len(e.path) > 0 do delete(e.path)
		if len(e.kind) > 0 do delete(e.kind)
	}
	clear(&dc.entries)
}

@(private)
files_dir_cache_destroy :: proc(dc: ^Files_Dir_Cache) {
	files_dir_cache_free_entries(dc)
	delete(dc.entries)
	if len(dc.error_msg) > 0 do delete(dc.error_msg)
	if len(dc.latest_call_id) > 0 do delete(dc.latest_call_id)
	dc^ = {}
}

@(private)
files_flat_rows_clear :: proc(ft: ^Files_Tree_State) {
	for &r in ft.flat_rows {
		if len(r.name) > 0 do delete(r.name)
		if len(r.path) > 0 do delete(r.path)
		if len(r.error_msg) > 0 do delete(r.error_msg)
	}
	clear(&ft.flat_rows)
	ft.flat_valid = false
}

files_tree_clear_link :: proc(ft: ^Files_Tree_State) {
	if len(ft.link_call_id) > 0 {
		delete(ft.link_call_id)
		ft.link_call_id = ""
	}
	if len(ft.link_session_id) > 0 {
		delete(ft.link_session_id)
		ft.link_session_id = ""
	}
	if len(ft.link_path) > 0 {
		delete(ft.link_path)
		ft.link_path = ""
	}
	if len(ft.link_error) > 0 {
		delete(ft.link_error)
		ft.link_error = ""
	}
	ft.link_failed = false
}

files_tree_clear :: proc(ft: ^Files_Tree_State) {
	if len(ft.session_id) > 0 {
		delete(ft.session_id)
		ft.session_id = ""
	}
	for k in ft.expanded {
		delete(k)
	}
	clear(&ft.expanded)
	for k, &dc in ft.dirs {
		files_dir_cache_destroy(&dc)
		delete(k)
	}
	clear(&ft.dirs)
	files_flat_rows_clear(ft)
	if len(ft.flat_root_path) > 0 {
		delete(ft.flat_root_path)
		ft.flat_root_path = ""
	}
	ft.flat_root_rev = 0
	ft.flat_tree_version = 0
	ft.tree_version += 1
	ft.prev_scroll_y = 0
	files_tree_clear_link(ft)
}

files_tree_destroy :: proc(ft: ^Files_Tree_State) {
	files_tree_clear(ft)
	delete(ft.expanded)
	delete(ft.dirs)
	delete(ft.flat_rows)
	ft^ = {}
}

// Mirrors upstream `files-tree.tsx` `reached(root, path, expanded)`:
// true iff `path` is strictly below `root` AND every intermediate folder between `root` and `path` is expanded.
files_tree_is_reached :: proc(root, path: string, expanded: ^map[string]bool) -> bool {
	if len(root) == 0 || len(path) == 0 do return false
	below, ok := proto.path_below(root, path, context.temp_allocator)
	if !ok || len(below) == 0 do return false
	cur := root
	for i := 0; i < len(below) - 1; i += 1 {
		next, ok_a := proto.path_appended(cur, below[i], context.temp_allocator)
		if !ok_a do return false
		if !(next in expanded^) do return false
		cur = next
	}
	return true
}

@(private)
files_tree_get_or_create_dir :: proc(ft: ^Files_Tree_State, path: string) -> ^Files_Dir_Cache {
	if dc, ok := &ft.dirs[path]; ok {
		return dc
	}
	ft.dirs[strings.clone(path)] = Files_Dir_Cache{}
	return &ft.dirs[path]
}

@(private)
files_tree_set_owned_str :: proc(dst: ^string, src: string) {
	if len(dst^) > 0 {
		delete(dst^)
		dst^ = ""
	}
	if len(src) > 0 {
		dst^ = strings.clone(src)
	}
}

files_tree_request_dir :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) {
	if store == nil || len(path) == 0 || len(store.active_session_id) == 0 do return
	ft := &sh.files_tree
	if len(ft.session_id) == 0 {
		files_tree_set_owned_str(&ft.session_id, store.active_session_id)
	}
	dc := files_tree_get_or_create_dir(ft, path)
	if !store.connected || !store.hello_valid {
		files_tree_set_owned_str(&dc.latest_call_id, "")
		if !dc.has_loaded {
			dc.status = .Failed
			files_tree_set_owned_str(&dc.error_msg, shell_tr(sh, .Status_Not_Connected))
		}
		ft.tree_version += 1
		sh.effects.dirty = true
		return
	}
	frame := proto.build_call_files_list(store, store.active_session_id, path, sh.files_show_hidden)
	cid := proto.last_pending_call_id(store)
	files_tree_set_owned_str(&dc.latest_call_id, cid)
	dc.req_hidden = sh.files_show_hidden
	if !dc.has_loaded {
		dc.status = .Loading
		files_tree_set_owned_str(&dc.error_msg, "")
	}
	emit_transport_msg(sh, frame)
	ft.tree_version += 1
	sh.effects.dirty = true
}

files_tree_toggle_dir :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) {
	if store == nil || len(path) == 0 do return
	ft := &sh.files_tree
	if len(ft.session_id) == 0 && len(store.active_session_id) > 0 {
		files_tree_set_owned_str(&ft.session_id, store.active_session_id)
	}

	if path in ft.expanded {
		// Collapse `path` and every expanded descendant beneath it.
		to_remove := make([dynamic]string, 0, 8, context.temp_allocator)
		for k in ft.expanded {
			if k == path {
				append(&to_remove, k)
				continue
			}
			if _, ok := proto.path_is_below(path, k); ok {
				append(&to_remove, k)
			}
		}
		for k in to_remove {
			if old_k, _ := delete_key(&ft.expanded, k); len(old_k) > 0 {
				if dc, has_dc := &ft.dirs[old_k]; has_dc {
					files_tree_set_owned_str(&dc.latest_call_id, "")
					if dc.status == .Loading {
						dc.status = dc.has_loaded ? .Ready : .Idle
					}
				}
				delete(old_k)
			}
		}
		ft.tree_version += 1
		sh.effects.dirty = true
		return
	}

	// Expand `path` in-place and lazily fetch its children via `files.list`.
	ft.expanded[strings.clone(path)] = true
	files_tree_request_dir(sh, store, path)
}

files_tree_on_root_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store, is_snapshot: bool) {
	if store == nil do return
	ft := &sh.files_tree
	if len(ft.session_id) > 0 && len(store.active_session_id) > 0 && ft.session_id != store.active_session_id {
		files_tree_clear(ft)
	}
	if len(ft.session_id) == 0 && len(store.active_session_id) > 0 {
		files_tree_set_owned_str(&ft.session_id, store.active_session_id)
	}
	ft.tree_version += 1

	// Unified refresh path for Refresh button, Reconnect, Pane re-show, and Toggle hidden files:
	// whenever a fresh root `snap` arrives, re-read every currently visible expanded directory while
	// keeping existing rows on screen until the new `files.list` answers arrive.
	if is_snapshot && store.files_state == .Normal && len(store.files_path) > 0 && store.connected && store.hello_valid {
		reached_dirs := make([dynamic]string, 0, len(ft.expanded), context.temp_allocator)
		for k in ft.expanded {
			if files_tree_is_reached(store.files_path, k, &ft.expanded) {
				append(&reached_dirs, k)
			}
		}
		if len(reached_dirs) > 1 {
			slice.sort(reached_dirs[:])
		}
		for dir_path in reached_dirs {
			files_tree_request_dir(sh, store, dir_path)
		}
	}

	// Keep PathMenu synchronized if open when `home`/`reach`/`path` updates arrive.
	if sh.dropdown.open && sh.dropdown.kind == .Files_Path {
		cur_path := len(store.files_path) > 0 ? store.files_path : sh.files_browse_path
		root_for_session := (len(store.files_root_session) == 0 || store.files_root_session == store.active_session_id) ? store.files_root_path : ""
		files_tree_set_owned_str(&sh.dropdown.active_val, cur_path)
		files_tree_set_owned_str(&sh.dropdown.files_working_folder, root_for_session)
		sh.dropdown.files_show_hidden = sh.files_show_hidden
		prev_key := (sh.dropdown.highlighted_idx >= 0 && sh.dropdown.highlighted_idx < len(sh.dropdown.options)) ? strings.clone(sh.dropdown.options[sh.dropdown.highlighted_idx].identity_key, context.temp_allocator) : ""
		dropdown_populate_options(&sh.dropdown, store, &sh.i18n)
		dropdown_compute_rect(&sh.dropdown)
		dropdown_restore_highlight(&sh.dropdown, prev_key)
	}
}

files_tree_handle_list_result :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, req_path: string,
	req_hidden: bool,
	has_total: bool,
	total: int,
	entries: []proto.File_Entry,
) {
	if store == nil do return
	ft := &sh.files_tree
	if len(call_id) == 0 || len(req_path) == 0 do return
	if session_id != store.active_session_id || (len(ft.session_id) > 0 && session_id != ft.session_id) do return
	if req_hidden != sh.files_show_hidden do return
	if !(req_path in ft.expanded) do return

	dc, ok := &ft.dirs[req_path]
	if !ok || dc.latest_call_id != call_id do return

	files_tree_set_owned_str(&dc.latest_call_id, "")
	files_dir_cache_free_entries(dc)
	for e in entries {
		append(&dc.entries, proto.File_Entry{
			name = strings.clone(e.name),
			path = strings.clone(e.path),
			kind = strings.clone(e.kind),
			size = e.size,
			link = e.link,
		})
	}
	dc.has_total = has_total
	dc.total = total
	files_tree_set_owned_str(&dc.error_msg, "")
	dc.status = .Ready
	dc.has_loaded = true
	ft.tree_version += 1
	sh.effects.dirty = true
}

files_tree_handle_list_error :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, req_path: string,
	req_hidden: bool,
	error_msg: string,
) {
	if store == nil do return
	ft := &sh.files_tree
	if len(call_id) == 0 || len(req_path) == 0 do return
	if session_id != store.active_session_id || (len(ft.session_id) > 0 && session_id != ft.session_id) do return
	if req_hidden != sh.files_show_hidden do return
	if !(req_path in ft.expanded) do return

	dc, ok := &ft.dirs[req_path]
	if !ok || dc.latest_call_id != call_id do return

	files_tree_set_owned_str(&dc.latest_call_id, "")
	dc.status = .Failed
	files_tree_set_owned_str(&dc.error_msg, len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable))
	ft.tree_version += 1
	sh.effects.dirty = true
}

files_tree_handle_info_result :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, info_path, info_kind: string,
) {
	if store == nil do return
	ft := &sh.files_tree
	if len(call_id) == 0 || ft.link_call_id != call_id do return
	if session_id != store.active_session_id || session_id != ft.link_session_id do return

	files_tree_clear_link(ft)
	if len(info_path) == 0 do return

	if info_kind == "dir" || info_kind == "directory" {
		shell_set_files_browse_path(sh, store, info_path)
	} else {
		shell_set_selected_file_name(sh, proto.path_last_name(info_path))
		_ = shell_request_file_read(sh, store, info_path)
	}
	sh.effects.dirty = true
}

files_tree_handle_info_error :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, error_msg: string,
) {
	if store == nil do return
	ft := &sh.files_tree
	if len(call_id) == 0 || ft.link_call_id != call_id do return
	if session_id != store.active_session_id || session_id != ft.link_session_id do return

	files_tree_set_owned_str(&ft.link_call_id, "")
	ft.link_failed = true
	files_tree_set_owned_str(&ft.link_error, len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable))
	sh.effects.dirty = true
}

files_tree_on_disconnect :: proc(sh: ^Shell) {
	ft := &sh.files_tree
	changed := false
	for _, &dc in ft.dirs {
		if len(dc.latest_call_id) > 0 || dc.status == .Loading {
			files_tree_set_owned_str(&dc.latest_call_id, "")
			if dc.has_loaded {
				dc.status = .Ready
			} else {
				dc.status = .Failed
				files_tree_set_owned_str(&dc.error_msg, shell_tr(sh, .Status_Not_Connected))
			}
			changed = true
		}
	}
	if len(ft.link_call_id) > 0 {
		files_tree_set_owned_str(&ft.link_call_id, "")
		ft.link_failed = true
		files_tree_set_owned_str(&ft.link_error, shell_tr(sh, .Status_Not_Connected))
		changed = true
	}
	if changed {
		ft.tree_version += 1
		sh.effects.dirty = true
	}
}

@(private)
files_tree_append_entries :: proc(
	ft: ^Files_Tree_State,
	dir_path: string,
	entries: []proto.File_Entry,
	has_total: bool,
	total: int,
	depth: int,
) {
	if depth > FILES_TREE_MAX_DEPTH do return
	for fe in entries {
		is_dir := fe.kind == "dir" || fe.kind == "directory"
		is_exp := is_dir && (fe.path in ft.expanded)
		append(&ft.flat_rows, Files_Flat_Row{
			kind        = .Entry,
			depth       = depth,
			name        = strings.clone(fe.name),
			path        = strings.clone(fe.path),
			is_dir      = is_dir,
			is_link     = fe.link,
			is_expanded = is_exp,
		})
		if is_exp {
			dc, has_dc := &ft.dirs[fe.path]
			if !has_dc || dc.status == .Loading || dc.status == .Idle {
				if has_dc && dc.has_loaded {
					if len(dc.entries) == 0 {
						append(&ft.flat_rows, Files_Flat_Row{
							kind  = .Empty,
							depth = depth + 1,
							path  = strings.clone(fe.path),
						})
					} else {
						files_tree_append_entries(ft, fe.path, dc.entries[:], dc.has_total, dc.total, depth + 1)
					}
				} else {
					append(&ft.flat_rows, Files_Flat_Row{
						kind  = .Loading,
						depth = depth + 1,
						path  = strings.clone(fe.path),
					})
				}
			} else if dc.status == .Failed {
				append(&ft.flat_rows, Files_Flat_Row{
					kind      = .Failed,
					depth     = depth + 1,
					path      = strings.clone(fe.path),
					error_msg = strings.clone(dc.error_msg),
				})
			} else {
				// .Ready
				if len(dc.entries) == 0 {
					append(&ft.flat_rows, Files_Flat_Row{
						kind  = .Empty,
						depth = depth + 1,
						path  = strings.clone(fe.path),
					})
				} else {
					files_tree_append_entries(ft, fe.path, dc.entries[:], dc.has_total, dc.total, depth + 1)
				}
			}
		}
	}
	if has_total && total > len(entries) {
		append(&ft.flat_rows, Files_Flat_Row{
			kind      = .More_Hidden,
			depth     = depth,
			path      = strings.clone(dir_path),
			remaining = total - len(entries),
		})
	}
}

files_tree_sync_flat :: proc(ft: ^Files_Tree_State, store: ^proto.Stream_Store) {
	if store == nil do return
	if ft.flat_valid &&
	   ft.flat_tree_version == ft.tree_version &&
	   ft.flat_root_rev == store.files_snap_rev &&
	   ft.flat_root_path == store.files_path {
		return
	}
	files_flat_rows_clear(ft)
	files_tree_append_entries(ft, store.files_path, store.files_entries[:], store.files_has_total, store.files_total, 0)
	ft.flat_valid = true
	ft.flat_tree_version = ft.tree_version
	ft.flat_root_rev = store.files_snap_rev
	files_tree_set_owned_str(&ft.flat_root_path, store.files_path)
	ft.flat_recompute_cnt += 1
}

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

	// Header Bar (`36dp`): always visible even when entering an unreadable/failed subdirectory (L4).
	cur_path := len(store.files_path) > 0 ? store.files_path : sh.files_browse_path
	root_for_session := (len(store.files_root_session) == 0 || store.files_root_session == store.active_session_id) ? store.files_root_path : ""
	top_boundary := ""
	if len(store.files_reach) > 0 && len(cur_path) > 0 {
		top_boundary, _ = proto.path_outermost_reach(store.files_reach[:], cur_path)
	}

	hdr := ui_make_box_f(&sh.ui, {}, "##files_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {6.0, 0, 8.0, 0}
	hdr.style.gap = 6.0
	ui_push_parent(&sh.ui, hdr)

	// A6: Leftmost "Parent folders" menu trigger (`24dp` tall, `.Folder_Open` + `.Chevron_Down`).
	path_menu_open := sh.dropdown.open && sh.dropdown.kind == .Files_Path
	pm_btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##files_pm_%d", pane_idx)
	pm_btn.role = .Button
	pm_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Parent_Folders))
	pm_btn.aria.expanded = path_menu_open
	pm_btn.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	pm_btn.style.direction = .X
	pm_btn.style.align = {.Center, .Center}
	pm_btn.style.padding = {6.0, 0, 6.0, 0}
	pm_btn.style.gap = 6.0
	pm_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	pm_btn.style.cursor = .Pointer
	pm_sig := ui_signal_from_box(&sh.ui, pm_btn)
	pm_bg_alpha: f32 = path_menu_open ? 0.12 : (0.10 * pm_btn.hot_t + 0.08 * pm_btn.active_t)
	pm_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, pm_bg_alpha)
	if pm_sig.clicked {
		dropdown_open(
			&sh.dropdown,
			.Files_Path,
			pm_btn.rect,
			sh.win_w,
			sh.win_h,
			sh.last_now_s,
			cur_path,
			store,
			&sh.i18n,
			sh.send_mode,
			store.active_session_id,
			root_for_session,
			sh.files_show_hidden,
		)
		sh.effects.dirty = true
	}
	pm_ic_col := (path_menu_open || pm_sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
	ui_push_parent(&sh.ui, pm_btn)
	pm_fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_pm_fic_%d", pane_idx)
	pm_fic.icon = .Folder_Open
	pm_fic.icon_size = 14.0
	pm_fic.icon_color = pm_ic_col
	pm_fic.style.size = {ui_px(14.0), ui_px(14.0)}
	pm_chev := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_pm_ch_%d", pane_idx)
	pm_chev.icon = .Chevron_Down
	pm_chev.icon_size = 12.0
	pm_chev.icon_color = pm_ic_col
	pm_chev.style.size = {ui_px(12.0), ui_px(12.0)}
	ui_pop_parent(&sh.ui)

	// A6: Breadcrumbs (`~` inside non-root home, else root; clamped at `reach`; left-side `…` when narrow;
	// last segment is current folder, non-clickable, truncates if alone wider than available width).
	bc_nav := ui_make_box_f(&sh.ui, {.Clip}, "##files_bc_nav_%d", pane_idx)
	bc_nav.role = .Group
	bc_nav.aria.label = ui_frame_string(&sh.ui, len(cur_path) > 0 ? cur_path : shell_tr(sh, .Files_Working_Folder))
	bc_nav.style.size = {ui_grow(1.0, 0.0), ui_px(24.0, 1.0)}
	bc_nav.style.direction = .X
	bc_nav.style.align = {.Start, .Center}
	bc_nav.style.gap = 2.0
	ui_push_parent(&sh.ui, bc_nav)

	crumbs := proto.path_breadcrumbs(cur_path, store.files_home, top_boundary, context.temp_allocator)
	if len(crumbs) == 0 {
		wf := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_bc_wf_%d", pane_idx)
		wf.text = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Working_Folder))
		wf.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		wf.style.font = {size_dp = 12.0}
		wf.style.text_color = sh.theme.text_color
	} else {
		bc_font := UI_Font_Spec{size_dp = 12.0}
		avail_w := !rect_is_empty(bc_nav.rect) ? rect_w(bc_nav.rect) : max(sh.win_w * 0.5 - 140.0, 80.0)
		sep_w: f32 = 16.0 // 12dp chevron + 2*2dp gap

		crumb_widths := make([dynamic]f32, len(crumbs), context.temp_allocator)
		total_w: f32 = 0.0
		for c, i in crumbs {
			cw := ui_measure_text(&sh.ui, c.name, bc_font) + 8.0
			crumb_widths[i] = cw
			total_w += cw
			if i > 0 do total_w += sep_w
		}

		first_visible := 0
		show_ellipsis := false
		if total_w > avail_w && len(crumbs) > 1 {
			ell_txt := shell_tr(sh, .Files_Ellipsis)
			ell_w := ui_measure_text(&sh.ui, ell_txt, bc_font) + 8.0 + sep_w
			used := ell_w + crumb_widths[len(crumbs) - 1]
			first_visible = len(crumbs) - 1
			for i := len(crumbs) - 2; i >= 0; i -= 1 {
				need := crumb_widths[i] + sep_w
				if used + need <= avail_w {
					used += need
					first_visible = i
				} else {
					break
				}
			}
			show_ellipsis = first_visible > 0
		}

		if show_ellipsis {
			ell_box := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##files_bc_ell_%d", pane_idx)
			ell_box.text = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Ellipsis))
			ell_box.style.size = {ui_text_sz(8.0, 1.0), ui_px(22.0)}
			ell_box.style.padding = {4.0, 0, 4.0, 0}
			ell_box.style.font = bc_font
			ell_box.style.text_color = sh.theme.text_muted_color
			ell_box.style.text_align = .Center

			esep := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_bc_esep_%d", pane_idx)
			esep.icon = .Chevron_Right
			esep.icon_size = 12.0
			esep.icon_color = sh.theme.text_muted_color
			esep.style.size = {ui_px(12.0), ui_px(12.0)}
		}

		for i := first_visible; i < len(crumbs); i += 1 {
			c := crumbs[i]
			is_last := i == len(crumbs) - 1
			if i > first_visible {
				sep := ui_make_box_f(&sh.ui, {.No_Touchy}, "##files_bc_sep_%d_%d", pane_idx, i)
				sep.icon = .Chevron_Right
				sep.icon_size = 12.0
				sep.icon_color = sh.theme.text_muted_color
				sep.style.size = {ui_px(12.0), ui_px(12.0)}
			}
			if is_last {
				cur_b := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_bc_cur_%d", pane_idx)
				cur_b.text = ui_frame_string(&sh.ui, c.name)
				cur_b.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
				cur_b.style.padding = {4.0, 0, 4.0, 0}
				cur_b.style.font = bc_font
				cur_b.style.text_color = sh.theme.text_color
				cur_b.style.text_align = .Center_Left
			} else {
				cb := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##files_bc_btn_%d_%d", pane_idx, i)
				cb.role = .Button
				cb.aria.label = ui_frame_string(&sh.ui, c.path)
				cb.text = ui_frame_string(&sh.ui, c.name)
				cb.style.size = {ui_text_sz(8.0, 1.0), ui_px(22.0)}
				cb.style.padding = {4.0, 0, 4.0, 0}
				cb.style.border_radius = {4.0, 4.0, 4.0, 4.0}
				cb.style.font = bc_font
				cb.style.text_align = .Center
				cb.style.cursor = .Pointer
				csig := ui_signal_from_box(&sh.ui, cb)
				cb.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10 * cb.hot_t + 0.08 * cb.active_t)
				cb.style.text_color = csig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
				if csig.clicked {
					target_path := c.path
					if len(root_for_session) > 0 {
						if depth, ok := proto.path_is_below(root_for_session, c.path); ok && depth == 0 {
							target_path = ""
						}
					}
					shell_set_files_browse_path(sh, store, target_path)
				}
			}
		}
	}
	ui_pop_parent(&sh.ui) // bc_nav

	refresh_flags: UI_Box_Flags = ft_status == .Loading ? {.Disabled} : {}
	ref_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##files_refresh_%d", pane_idx), .Rotate_CCW, shell_tr(sh, .Common_Refresh), 26.0, extra_flags = refresh_flags)
	if ref_sig.clicked {
		shell_refresh_files_pane(sh, store)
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

	// Body: Left virtualized file tree (`196dp`) + Right file viewer
	body := ui_make_box_f(&sh.ui, {}, "##files_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left Directory Tree (`196dp`), O(1) virtualized over cached `flat_rows`.
	tree := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_tree_%d", pane_idx)
	tree.style.size = {ui_px(196.0, 1.0), ui_pct(1.0, 0.0)}
	tree.style.direction = .Y
	tree.style.padding = {6.0, 6.0, 6.0, 6.0}
	tree.style.gap = FILES_TREE_ROW_GAP_DP
	tree.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(&sh.ui, tree)
	ui_push_parent(&sh.ui, tree)

	files_tree_sync_flat(&sh.files_tree, store)
	n_rows := len(sh.files_tree.flat_rows)

	if n_rows == 0 {
		// State 4: Genuinely empty root folder
		emp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##files_empty_%d", pane_idx)
		emp.text = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Empty_Folder))
		emp.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		emp.style.padding = {8.0, 12.0, 8.0, 8.0}
		emp.style.font = {size_dp = 11.5}
		emp.style.text_color = sh.theme.text_muted_color
	} else {
		// O(1) visible slice calculation over uniform `FILES_TREE_STRIDE_DP` rows.
		view_h := !rect_is_empty(tree.rect) ? rect_h(tree.rect) : max(sh.win_h - 120.0, 300.0)
		scroll_y := max(tree.scroll.y, 0.0)
		if abs(scroll_y - sh.files_tree.prev_scroll_y) > 0.25 {
			sh.files_tree.prev_scroll_y = scroll_y
		}
		overscan := 4
		first_idx := max(0, int(math.floor(scroll_y / FILES_TREE_STRIDE_DP)) - overscan)
		last_idx := min(n_rows, int(math.ceil((scroll_y + view_h) / FILES_TREE_STRIDE_DP)) + overscan)
		if first_idx > last_idx do first_idx = last_idx

		top_h := first_idx > 0 ? f32(first_idx) * FILES_TREE_STRIDE_DP - FILES_TREE_ROW_GAP_DP : 0.0
		if top_h > 0.5 {
			tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_sp_top_%d", pane_idx)
			tsp.style.size = {ui_pct(1.0, 0.0), ui_px(top_h, 1.0)}
		}

		for ri := first_idx; ri < last_idx; ri += 1 {
			row := sh.files_tree.flat_rows[ri]
			pad_l := f32(6 + 14 * row.depth)
			switch row.kind {
			case .Entry:
				if row.is_dir {
					r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_d_%d_%s", pane_idx, row.path)
					r.role = .Button
					r.aria.label = ui_frame_string(&sh.ui, row.name)
					r.aria.expanded = row.is_expanded
					r.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
					r.style.direction = .X
					r.style.align = {.Start, .Center}
					r.style.padding = {pad_l, 0, 4.0, 0}
					r.style.gap = 8.0
					r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
					r.style.cursor = .Pointer
					sig := ui_signal_from_box(&sh.ui, r)
					r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * r.hot_t + 0.06 * r.active_t)
					if sig.clicked {
						files_tree_toggle_dir(sh, store, row.path)
					}

					ui_push_parent(&sh.ui, r)
					ch := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ch_%d_%d", pane_idx, ri)
					ch.icon = row.is_expanded ? .Chevron_Down : .Chevron_Right
					ch.icon_size = 12.0
					ch.icon_color = sig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
					ch.style.size = {ui_px(12.0), ui_px(12.0)}

					ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ic_%d_%d", pane_idx, ri)
					ic.icon = row.is_expanded ? .Folder_Open : .Folder
					ic.icon_size = 14.0
					ic.icon_color = sig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
					ic.style.size = {ui_px(14.0), ui_px(14.0)}

					lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_lb_%d_%d", pane_idx, ri)
					lb.text = ui_frame_string(&sh.ui, row.name)
					lb.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
					lb.style.font = {size_dp = 12.0}
					lb.style.text_color = sig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
					ui_pop_parent(&sh.ui)
				} else {
					is_sel := !sh.files_tree.link_failed && len(store.open_file_path) > 0 && store.open_file_path == row.path
					r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_f_%d_%s", pane_idx, row.path)
					r.role = .Button
					r.aria.label = ui_frame_string(&sh.ui, row.name)
					r.aria.selected = is_sel
					r.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
					r.style.direction = .X
					r.style.align = {.Start, .Center}
					r.style.padding = {pad_l + 18.0, 0, 4.0, 0}
					r.style.gap = 8.0
					r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
					r.style.cursor = .Pointer
					sig := ui_signal_from_box(&sh.ui, r)
					r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.08 * r.hot_t + 0.06 * r.active_t)
					if sig.clicked {
						if row.is_link {
							_ = shell_request_file_info(sh, store, row.path)
						} else {
							files_tree_clear_link(&sh.files_tree)
							shell_set_selected_file_name(sh, row.name)
							_ = shell_request_file_read(sh, store, row.path)
						}
					}

					ui_push_parent(&sh.ui, r)
					ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_ic_%d_%d", pane_idx, ri)
					if row.is_link {
						ic.icon = .Link
					} else if strings.has_suffix(row.name, ".md") || strings.has_suffix(row.name, ".txt") {
						ic.icon = .File_Text
					} else {
						ic.icon = .File_Code
					}
					ic.icon_size = 14.0
					ic.icon_color = (is_sel || sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
					ic.style.size = {ui_px(14.0), ui_px(14.0)}

					lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_lb_%d_%d", pane_idx, ri)
					lb.text = ui_frame_string(&sh.ui, row.name)
					lb.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
					lb.style.font = {size_dp = 12.0, weight = is_sel ? 500 : 400}
					lb.style.text_color = (is_sel || sig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
					ui_pop_parent(&sh.ui)
				}

			case .Loading:
				lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_ld_%d_%d", pane_idx, ri)
				lb.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Loading))
				lb.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
				lb.style.padding = {pad_l + 18.0, 0, 4.0, 0}
				lb.style.font = {size_dp = 11.5}
				lb.style.text_color = sh.theme.text_muted_color
				lb.style.text_align = .Center_Left

			case .Empty:
				lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_em_%d_%d", pane_idx, ri)
				lb.text = ui_frame_string(&sh.ui, shell_tr(sh, .Files_Empty_Folder))
				lb.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
				lb.style.padding = {pad_l + 18.0, 0, 4.0, 0}
				lb.style.font = {size_dp = 11.5}
				lb.style.text_color = sh.theme.text_muted_color
				lb.style.text_align = .Center_Left

			case .Failed:
				why := len(row.error_msg) > 0 ? row.error_msg : shell_tr(sh, .Files_Load_Failed)
				fail_txt := shell_tr_fmt(sh, .Files_Failed_Retry, {{key = "why", value = why}})
				r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ft_fl_%d_%s", pane_idx, row.path)
				r.role = .Button
				r.aria.label = ui_frame_string(&sh.ui, fail_txt)
				r.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
				r.style.direction = .X
				r.style.align = {.Start, .Center}
				r.style.padding = {pad_l + 18.0, 0, 4.0, 0}
				r.style.gap = 4.0
				r.style.border_radius = {4.0, 4.0, 4.0, 4.0}
				r.style.cursor = .Pointer
				sig := ui_signal_from_box(&sh.ui, r)
				r.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * r.hot_t + 0.06 * r.active_t)
				if sig.clicked {
					files_tree_request_dir(sh, store, row.path)
				}
				ui_push_parent(&sh.ui, r)
				why_b := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_fl_w_%d_%d", pane_idx, ri)
				why_b.text = ui_frame_string(&sh.ui, why)
				why_b.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
				why_b.style.font = {size_dp = 11.5}
				why_b.style.text_color = sh.theme.status_red
				why_b.style.text_align = .Center_Left

				retry_b := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##ft_fl_r_%d_%d", pane_idx, ri)
				retry_b.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Retry))
				retry_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
				retry_b.style.font = {size_dp = 11.5, weight = 500}
				retry_b.style.text_color = sig.hovered ? sh.theme.text_color : sh.theme.accent_color
				retry_b.style.text_align = .Center_Left
				ui_pop_parent(&sh.ui)

			case .More_Hidden:
				more_txt := shell_tr_count(sh, .Files_More_Hidden_One, .Files_More_Hidden_Other, row.remaining)
				lb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ft_mr_%d_%d", pane_idx, ri)
				lb.text = ui_frame_string(&sh.ui, more_txt)
				lb.style.size = {ui_pct(1.0, 0.0), ui_px(FILES_TREE_ROW_H_DP, 1.0)}
				lb.style.padding = {pad_l + 18.0, 0, 4.0, 0}
				lb.style.font = {size_dp = 10.5}
				lb.style.text_color = sh.theme.text_muted_color
				lb.style.text_align = .Center_Left
			}
		}

		rem_after := n_rows - last_idx
		bot_h := rem_after > 0 ? f32(rem_after) * FILES_TREE_STRIDE_DP - FILES_TREE_ROW_GAP_DP : 0.0
		if bot_h > 0.5 {
			bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ft_sp_bot_%d", pane_idx)
			bsp.style.size = {ui_pct(1.0, 0.0), ui_px(bot_h, 1.0)}
		}
	}
	ui_pop_parent(&sh.ui) // tree

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##files_vdiv_%d", pane_idx), false, true)

	// Right File Viewer (`files.read` + A7 link error + italic muted filename header + K7 virtualized lines)
	viewer := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##files_viewer_%d", pane_idx)
	viewer.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	viewer.style.direction = .Y
	viewer.style.padding = {0, 8.0, 0, 12.0}
	viewer.style.edge_fade = {0.0, 14.0, 0.0, 14.0}
	_ = ui_signal_from_box(&sh.ui, viewer)
	ui_push_parent(&sh.ui, viewer)

	if sh.files_tree.link_failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##files_link_err_%d", pane_idx),
			.Link, sh.theme.status_red,
			shell_tr(sh, .Files_Read_Failed),
			detail = sh.files_tree.link_error,
			retry_link_info = len(sh.files_tree.link_path) > 0,
			classic_route = classic_target,
		)
		ui_pop_parent(&sh.ui) // viewer
		ui_pop_parent(&sh.ui) // body
		return
	}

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
			disp_name := proto.path_last_name(store.open_file_path)
			if len(disp_name) == 0 do disp_name = store.open_file_path
			fn_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_l_name_%d", pane_idx)
			fn_lbl.aria.label = ui_frame_string(&sh.ui, store.open_file_path)
			fn_lbl.text = ui_frame_string(&sh.ui, disp_name)
			fn_lbl.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			fn_lbl.style.padding = {14.0, 2.0, 14.0, 8.0}
			fn_lbl.style.font = {size_dp = 12.0, is_italic = true}
			fn_lbl.style.text_color = sh.theme.text_muted_color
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
		if len(store.open_file_path) > 0 {
			disp_name := proto.path_last_name(store.open_file_path)
			if len(disp_name) == 0 do disp_name = store.open_file_path
			fn_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##files_cur_name_%d", pane_idx)
			fn_lbl.aria.label = ui_frame_string(&sh.ui, store.open_file_path)
			fn_lbl.text = ui_frame_string(&sh.ui, disp_name)
			fn_lbl.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			fn_lbl.style.padding = {14.0, 2.0, 14.0, 8.0}
			fn_lbl.style.font = {size_dp = 12.0, is_italic = true}
			fn_lbl.style.text_color = sh.theme.text_muted_color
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
			append(&sh.sel_targets, Sel_Target{
				kind        = .File_Viewer,
				region      = .File,
				scroll_box  = viewer,
				content_box = vlist,
				layer       = ui_top_layer(&sh.ui),
				pane_idx    = pane_idx,
				file_cache  = fcache,
				code_font   = code_font,
			})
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
				// Find full source line length for selection highlight clamping on wrapped/empty lines
				full_len := int(span.end - span.line_start)
				for k := vi + 1; k < len(fcache.lines) && fcache.lines[k].source_line == span.source_line; k += 1 {
					full_len = int(fcache.lines[k].end - span.line_start)
				}
				build_code_line(sh, &sh.ui, &sh.theme, pane_idx, vi, span.is_first ? int(span.source_line) : 0, span.source_line, span.start - span.line_start, span.end - span.line_start, full_len, line_txt, row_h, code_font)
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
build_code_line :: proc(
	sh: ^Shell,
	ctx: ^UI_Context,
	theme: ^Theme,
	pane_idx, visual_idx, line_num: int,
	source_line, line_rel_start, line_rel_end: u32,
	full_line_len: int,
	text: string,
	row_h: f32,
	code_font: UI_Font_Spec,
) {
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

	cbox := ui_make_box_f(ctx, {.No_Touchy}, "##clnc_%d_%d", pane_idx, visual_idx)
	cbox.text = ui_frame_string(ctx, text)
	cbox.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
	cbox.style.padding = {0, 0, 12.0, 0}
	cbox.style.font = code_font
	cbox.style.text_color = theme.foreground
	cbox.style.text_align = .Center_Left
	cd_draw := ui_frame_new(ctx, Code_Line_Draw_Data)
	cd_draw^ = Code_Line_Draw_Data{
		sh             = sh,
		is_diff        = false,
		file_line      = source_line,
		line_rel_start = line_rel_start,
		line_rel_end   = line_rel_end,
		full_line_len  = full_line_len,
	}
	cbox.custom_draw = code_line_custom_draw
	cbox.custom_user = cd_draw
	ui_pop_parent(ctx)
}
