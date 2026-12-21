package pi_odin_ui

import "core:fmt"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Glass-Odin v1.0 7-Board Native Shell Orchestrator (`docs/design/prototype/index.html`).
// Coordinates:
// - L1 `50%` translucent shell (Titlebar w/ fused pane tabs + collapsible Project Tree Rail + Rail Footer)
// - L2 solid `6dp` rounded multi-pane reading pods separated by `6dp` draggable L1 breathing gaps
// - L3 Frosted Glass Overlays (`⌘K` Command Palette `1002`, Account `1002`, Settings `80%` `1003`,
//   Dropdown `1005`, 3-Level Cascading Menus `1008`, 5-Second Undo Toast `1009`).

RAIL_DEFAULT_W_DP   :: f32(240.0)
RAIL_MIN_W_DP       :: f32(180.0)
RAIL_MAX_W_DP       :: f32(360.0)
RAIL_COLLAPSED_W_DP :: f32(48.0)
PANE_MARGIN_DP      :: f32(6.0)
PANE_RADIUS_DP      :: f32(6.0)

Ui_Hit_Kind :: enum i32 {
	None    = 0,
	Drag    = 1,
	Control = 2,
	Text    = 3,
}

Ui_Cursor_Kind :: enum i32 {
	Default   = 0,
	Pointer   = 1,
	IBeam     = 2,
	Resize_EW = 3,
	Resize_NS = 4,
}

Pointer_Input :: struct {
	phase:        i32, // 0=move, 1=down, 2=up, 3=cancel, 4=wheel
	button:       i32, // 0=none, 1=primary, 2=secondary, 3=middle
	pointer_type: i32,
	x:            f32,
	y:            f32,
	dx:           f32,
	dy:           f32,
	modifiers:    u32, // bit0=shift, bit1=ctrl, bit2=alt, bit3=meta
	click_count:  u32,
	timestamp_s:  f64,
}

Key_Input :: struct {
	phase:     i32, // 1=down, 2=up
	key_code:  u32,
	scan_code: u32,
	modifiers: u32, // bit0=shift, bit1=ctrl, bit2=alt, bit3=meta
	is_repeat: bool,
}

Shell_Effects :: struct {
	page_messages:      [dynamic]string,
	transport_messages: [dynamic]string,
	titlebar_changed:   bool,
	caret_changed:      bool,
	caret_rect:         ime.Caret_Rect,
	cursor_changed:     bool,
	cursor:             Ui_Cursor_Kind,
	a11y_changed:       bool,
	clipboard_set:      string,
	request_paste:      bool,
	dirty:              bool,
}

Shell :: struct {
	ui:                  UI_Context,
	catalog:             Theme_Catalog,
	theme:               Theme,
	backdrop:            proto.Backdrop_Kind,

	win_w:               f32,
	win_h:               f32,
	dpi_scale:           f32,
	last_now_s:          f64,
	prev_route_kind:     i32, // major route/mode transition detector (snaps animation state 1:1)

	// Sidebar Rail state
	rail_width:          f32,
	rail_collapsed:      bool,
	show_things:         bool,
	archive_expanded:    bool,
	collapsed_projects:  map[string]bool,

	// Multi-pane Split Engine (Board 1 & Board 7)
	panes:               Pane_Tree,
	diff_split_mode:     bool,
	thinking_expanded:   bool,
	selected_file_name:  string,
	active_terminal_idx: int,
	md_edit_mode:        bool,
	widget_version:      int,
	session_info_tab:    int,

	// Composer & Dropdown state
	selected_model:      string,
	selected_thinking:   string,
	send_mode:           string,
	start_project_name:  string,
	dropdown:            Dropdown_State,
	context_ring_draw:   Ring_Draw_Data,
	undo_ring_draw:      Ring_Draw_Data,

	// Board 4 Inbox state
	inbox_history_tab:     bool,
	inbox_selected_idx:    int,
	inbox_radio_pick:      int,
	inbox_remember_choice: bool,

	// Board 6 Settings / Account / Plugins state
	settings_section:      Settings_Section,
	account_section:       Account_Section,
	modal_open_time_s:     f64,
	settings_checks:       [4]bool,
	plugin_toggles:        [6]bool,
	plugins_pending_count: int,

	// Custom draw structs (frame-stable addresses)
	logo_draw_main:      Pi_Logo_Draw,
	logo_draw_mini:      Pi_Logo_Draw,
	logo_draw_radius:    Pi_Logo_Draw,
	glyph_coding:        Pixel_Glyph_Draw,
	glyph_around:        Pixel_Glyph_Draw,
	canvas_draw:         Canvas_Draw_Data,
	safe_tri_draw:       Safe_Tri_Draw_Data,
	pod_bridge_draws:    [2]Tab_Bridge_Draw,
	last_reported_dark:  bool,
	has_reported_dark:   bool,
	last_modal_open:     bool,

	titlebar:            Titlebar_State,
	titlebar_rects:      [dynamic]Rect,
	menu:                Menu_State,
	palette:             Command_Palette,

	composer:            ime.Text_Buffer,
	ime_comp:            ime.Composition,
	composer_focused:    bool,
	composer_draw:       Text_Input_Draw_Data,
	live_caret:          ime.Caret_Rect,
	last_caret:          ime.Caret_Rect,
	last_cursor:         Ui_Cursor_Kind,
	composer_text_rect:  Rect,

	// Toast feedback (`layer 1009`, `150ms` reveal, 2.6s normal or 5.0s Undo Toast)
	toast_msg:           string,
	toast_undo_id:       string,
	toast_start_s:       f64,
	toast_duration_s:    f64,
	toast_active:        bool,

	draw_list:           Draw_List,
	effects:             Shell_Effects,

	measure_fn:          Text_Measure_Proc,
	measure_ud:          rawptr,
}

shell_init :: proc(sh: ^Shell, w, h, scale: f32) {
	ui_ctx_init(&sh.ui)
	theme_catalog_init(&sh.catalog)
	sh.theme = theme_catalog_get_for_appearance(&sh.catalog, dark = true)
	sh.backdrop = .Mica
	when ODIN_OS == .Darwin {
		sh.backdrop = .Vibrancy
	}
	sh.win_w = max(w, 1.0)
	sh.win_h = max(h, 1.0)
	sh.dpi_scale = scale > 0 ? scale : 1.0
	sh.rail_width = RAIL_DEFAULT_W_DP
	sh.composer_focused = true

	panes_init(&sh.panes)
	sh.thinking_expanded = true
	sh.selected_file_name = "menu.odin"
	sh.selected_model = "Claude Opus 5.5"
	sh.selected_thinking = "High"
	sh.send_mode = "Steer"
	sh.start_project_name = "pi-roam-odin"
	sh.widget_version = 3
	sh.session_info_tab = 1 // Trace tab default for rich Gantt visualization
	sh.settings_section = .Appearance
	sh.account_section = .Shortcuts
	sh.settings_checks = {true, true, true, false}
	sh.plugin_toggles = {true, true, true, true, true, false}
	sh.plugins_pending_count = 1
}

shell_destroy :: proc(sh: ^Shell) {
	ui_ctx_destroy(&sh.ui)
	theme_catalog_destroy(&sh.catalog)
	titlebar_destroy(&sh.titlebar)
	delete(sh.titlebar_rects)
	menu_destroy(&sh.menu)
	dropdown_destroy(&sh.dropdown)
	palette_destroy(&sh.palette)
	panes_destroy(&sh.panes)
	for k in sh.collapsed_projects {
		delete(k)
	}
	delete(sh.collapsed_projects)
	ime.text_buffer_destroy(&sh.composer)
	ime.composition_destroy(&sh.ime_comp)
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	if len(sh.toast_undo_id) > 0 do delete(sh.toast_undo_id)
	draw_list_destroy(&sh.draw_list)
	shell_effects_clear(&sh.effects)
	delete(sh.effects.page_messages)
	delete(sh.effects.transport_messages)
}

shell_effects_clear :: proc(fx: ^Shell_Effects) {
	for s in fx.page_messages do delete(s)
	clear(&fx.page_messages)
	for s in fx.transport_messages do delete(s)
	clear(&fx.transport_messages)
	if len(fx.clipboard_set) > 0 {
		delete(fx.clipboard_set)
		fx.clipboard_set = ""
	}
	fx.titlebar_changed = false
	fx.caret_changed = false
	fx.cursor_changed = false
	fx.a11y_changed = false
	fx.request_paste = false
	fx.dirty = false
}

shell_apply_theme :: proc(sh: ^Shell, next: Theme, notify_host: bool = true) {
	sh.theme = next
	sh.effects.dirty = true
	if notify_host && (!sh.has_reported_dark || sh.last_reported_dark != next.is_dark) {
		sh.last_reported_dark = next.is_dark
		sh.has_reported_dark = true
		emit_page_msg(sh, proto.build_page_theme(next.is_dark))
	}
}

shell_set_theme_by_id :: proc(sh: ^Shell, id: string, notify_host: bool = true) -> bool {
	if t, ok := theme_catalog_find(&sh.catalog, id); ok {
		shell_apply_theme(sh, t, notify_host)
		return true
	}
	return false
}

shell_sync_appearance :: proc(sh: ^Shell, dark: bool) {
	prefer_merino := strings.has_prefix(sh.theme.id, "merino_")
	sh.theme = theme_catalog_get_for_appearance(&sh.catalog, dark, prefer_merino)
	sh.last_reported_dark = sh.theme.is_dark
	sh.has_reported_dark = true
	sh.effects.dirty = true
}

shell_show_toast :: proc(sh: ^Shell, msg: string, now_s: f64) {
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	if len(sh.toast_undo_id) > 0 {
		delete(sh.toast_undo_id)
		sh.toast_undo_id = ""
	}
	sh.toast_msg = strings.clone(msg)
	sh.toast_start_s = now_s
	sh.toast_duration_s = 2.6
	sh.toast_active = true
	sh.effects.dirty = true
}

shell_show_undo_toast :: proc(sh: ^Shell, msg, undo_item_id: string, now_s: f64) {
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	if len(sh.toast_undo_id) > 0 do delete(sh.toast_undo_id)
	sh.toast_msg = strings.clone(msg)
	sh.toast_undo_id = strings.clone(undo_item_id)
	sh.toast_start_s = now_s
	sh.toast_duration_s = 5.0
	sh.toast_active = true
	sh.effects.dirty = true
}

// Returns `true` ONLY when an active animation needs the next vsync frame!
shell_needs_next_frame :: proc(sh: ^Shell, now_s: f64) -> bool {
	if sh.ui.animating do return true
	if menu_is_animating(&sh.menu, now_s) do return true
	if palette_is_animating(&sh.palette, now_s) do return true
	if sh.dropdown.open && (now_s - sh.dropdown.open_time_s) < POPUP_REVEAL_DURATION_S do return true
	if sh.toast_active {
		elapsed := now_s - sh.toast_start_s
		if elapsed < TOAST_REVEAL_DURATION_S {
			return true
		}
		if elapsed >= sh.toast_duration_s {
			sh.toast_active = false
		}
	}
	return false
}

// ============================================================================
// Immediate-Mode UI Tree Build -> 5-Pass Flex Layout -> Z-Ordered Draw List
// ============================================================================

shell_layout_and_build :: proc(sh: ^Shell, store: ^proto.Stream_Store, a11y_tree: ^a11y.Tree, now_s: f64) {
	sh.last_now_s = now_s
	sh.ui.measure_fn = sh.measure_fn
	sh.ui.measure_ud = sh.measure_ud
	sh.menu.platform = store.host_ctx.platform

	// Craft: major route/mode transitions snap all continuous animation state 1:1 this frame.
	if sh.prev_route_kind != i32(store.route_kind) {
		sh.ui.disable_animations_this_frame = true
		sh.prev_route_kind = i32(store.route_kind)
	}

	if menu_tick(&sh.menu, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog) {
		sh.effects.dirty = true
	}
	flush_menu_wakeup(sh)

	// Apply live hover theme preview when browsing themes inside Level 2/3 menus
	if sh.menu.open && len(sh.menu.preview_theme_id) > 0 && sh.menu.preview_theme_id != sh.theme.id {
		_ = shell_set_theme_by_id(sh, sh.menu.preview_theme_id)
	}

	ui_begin_frame(&sh.ui, sh.win_w, sh.win_h, sh.dpi_scale, now_s)
	sh.ui.root.aria.label = len(store.pi_name) > 0 ? ui_frame_string(&sh.ui, store.pi_name) : "Pi Roam Remastered"
	// Reset live caret every frame so non-text routes (Inbox, Home) clear stale IME coordinates (`M-14`, `W-04`)!
	sh.live_caret = {}

	no_rail := store.route_kind == .Home_Launcher || store.route_kind == .Plugins_Page
	cur_rail_w := no_rail ? f32(0.0) : shell_effective_rail_width(sh)

	// 1. Left L1 Translucent Sidebar Rail (hidden on Home Launcher & Plugins Page)
	if !no_rail {
		build_sidebar_rail(sh, store, now_s)
	}

	// 2. Right Main Column (`Grow`, `.Y`)
	main_col := ui_make_box_s(&sh.ui, "##main_col", {})
	main_col.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	main_col.style.direction = .Y
	ui_push_parent(&sh.ui, main_col)

	switch store.route_kind {
	case .Coding_Session, .Settings_Center, .Account_Modal:
		build_multipane_workspace(sh, store, now_s)

	case .Inbox:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, "Inbox · 审批中心", .Inbox, store.pi_name, sh.rail_collapsed, sh.menu.open, false, false, sh.plugins_pending_count, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_inbox_split_board(sh, store, now_s)

	case .Start_Project:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, "", .None, store.pi_name, sh.rail_collapsed, sh.menu.open, false, false, sh.plugins_pending_count, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
			build_start_project_board(sh, store, now_s)
		}, store, now_s)

	case .Home_Launcher:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, "", .None, store.pi_name, false, sh.menu.open, true, false, sh.plugins_pending_count, 0.0)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_home_launcher_board(sh, store, now_s)

	case .Plugins_Page:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, "", .None, store.pi_name, false, sh.menu.open, true, true, sh.plugins_pending_count, 0.0)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
			build_plugins_page_board(sh, store, now_s)
		}, store, now_s, full_pad_left = true)

	case .Fallback_Classic:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, "经典模式视图", .Layers, store.pi_name, sh.rail_collapsed, sh.menu.open, false, false, sh.plugins_pending_count, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, _now_s: f64) {
			build_fallback_view(sh, store)
		}, store, now_s)
	}

	ui_pop_parent(&sh.ui) // main_col

	// 3. L3 Frosted Glass Overlays (strict Z-layer buckets: 1002 -> 1003 -> 1005 -> 1008 -> 1009)
	if store.route_kind == .Settings_Center {
		build_settings_modal_overlay(sh, store, now_s)
	} else if store.route_kind == .Account_Modal {
		build_account_modal_overlay(sh, store, now_s)
	}

	if sh.palette.open {
		activated, pact, hov_changed, dismissed := palette_build_ui(&sh.palette, &sh.ui, &sh.theme, store, &sh.catalog, &sh.ime_comp, &sh.live_caret)
		if dismissed {
			ime.composition_destroy(&sh.ime_comp)
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
			sh.effects.dirty = true
		} else if activated {
			ime.composition_destroy(&sh.ime_comp)
			execute_menu_action(sh, store, pact, now_s)
			sh.effects.dirty = true
		} else if hov_changed {
			preview_palette_selection(sh)
			sh.effects.dirty = true
		}
	}

	if sh.dropdown.open {
		chosen, dact, dismissed := dropdown_build_ui(&sh.dropdown, &sh.ui, &sh.theme)
		if dismissed {
			dropdown_close(&sh.dropdown)
			sh.effects.dirty = true
		} else if chosen {
			dropdown_close(&sh.dropdown)
			execute_menu_action(sh, store, dact, now_s)
			sh.effects.dirty = true
		}
	}

	if sh.menu.open {
		menu_build_ui(&sh.menu, &sh.ui, &sh.theme, &sh.safe_tri_draw)
	}

	if sh.toast_active && len(sh.toast_msg) > 0 {
		elapsed := now_s - sh.toast_start_s
		if elapsed < sh.toast_duration_s {
			build_toast_overlay(sh, store, now_s)
		} else {
			sh.toast_active = false
		}
	}

	// Notify host when modal scrim state changes (allows macOS host to dim/disable native toolbar, `M-32`)
	modal_open := sh.palette.open || store.route_kind == .Settings_Center || store.route_kind == .Account_Modal
	if modal_open != sh.last_modal_open {
		sh.last_modal_open = modal_open
		emit_page_msg(sh, proto.build_page_modal(modal_open))
	}

	// 3.5 Craft Diagnostics: duplicate-key warning badge (purely diagnostic, bottom-left,
	// `LAYER_TOAST` so it floats above everything; inert in shipping UI since conflicts are 0).
	if sh.ui.key_conflicts_this_frame > 0 {
		ui_push_layer(&sh.ui, LAYER_TOAST)
		badge := ui_make_box_s(&sh.ui, "##keyconf_badge", {.Float_X, .Float_Y, .Draw_Background, .Draw_Text, .No_Touchy})
		badge.float_pos = {12.0, sh.win_h - 30.0}
		badge.style.size = {ui_text_sz(14.0, 0.0), ui_px(22.0, 1.0)}
		badge.style.padding = {8.0, 0, 8.0, 0}
		badge.style.border_radius = {5.0, 5.0, 5.0, 5.0}
		badge.style.background_color = color_with_alpha(sh.theme.status_red, 0.85)
		badge.text = ui_frame_string(&sh.ui, fmt.tprintf("KEY CONFLICTS x%d", sh.ui.key_conflicts_this_frame))
		badge.style.font = {size_dp = 10.0, weight = 700}
		badge.style.text_color = sh.theme.on_accent_color
		ui_pop_layer(&sh.ui)
	}

	// 4. 5-Pass Flex Layout Solver
	ui_layout(&sh.ui)

	// 5. Reset Draw_List with L1 premultiplied translucent clear (`theme.background * 0.50`)
	l1_alpha: f32 = sh.backdrop == .None ? 1.0 : sh.theme.background_opacity
	draw_list_reset(&sh.draw_list, sh.win_w, sh.win_h, sh.dpi_scale, color_with_alpha(sh.theme.background, l1_alpha))

	// 6. Emit Z-ordered layer buckets with `.Capture -> Scrim/Shadow -> .Draw` + 1px glass top sheen
	ui_emit_draw_list(&sh.ui, &sh.draw_list, &sh.theme)

	// 7. Extract `.Titlebar_Control` rects & notify host (suppress `LAYER_MAIN` during modal scrim, `W-NEW-01`)
	ui_collect_titlebar_rects(&sh.ui, &sh.titlebar_rects, modal_open)
	if titlebar_sync_reported_rects(&sh.titlebar, sh.titlebar_rects[:]) {
		sh.effects.titlebar_changed = true
	}

	// 8. Report IME caret rect if moved
	if ime.caret_rect_changed(sh.live_caret, sh.last_caret) {
		sh.last_caret = sh.live_caret
		sh.effects.caret_changed = true
		sh.effects.caret_rect = sh.live_caret
	}

	// 9. Report cursor changes
	if sh.ui.desired_cursor != sh.last_cursor {
		sh.last_cursor = sh.ui.desired_cursor
		sh.effects.cursor_changed = true
		sh.effects.cursor = sh.ui.desired_cursor
	}

	// 10. Export Accessibility Tree
	if a11y_tree != nil {
		if ui_export_a11y_tree(&sh.ui, a11y_tree) {
			sh.effects.a11y_changed = true
		}
	}

	// 11. Finalize retained frame
	ui_end_frame(&sh.ui)
}

// ============================================================================
// Real Multi-Pane Workspace Builder (Board 1 & Board 7)
// ============================================================================

@(private)
build_multipane_workspace :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	tb_h := titlebar_compute_height(store.areas)
	sh.titlebar.height_dp = tb_h
	right_safe := titlebar_compute_windows_right_inset(sh.win_w, store.host_ctx, store.areas)

	show_two := sh.panes.split_count > 1 && !sh.panes.zoomed && sh.win_w >= 860.0
	panes_row := ui_make_box_s(&sh.ui, "##panes_row", {})
	panes_row.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	panes_row.style.direction = .X
	panes_row.style.padding = {0, 0, PANE_MARGIN_DP, PANE_MARGIN_DP}
	ui_push_parent(&sh.ui, panes_row)

	// ---- Pane Group 0 (Left) ----
	left_weight := show_two ? clamp(sh.panes.divider.ratio, 0.28, 0.72) : 1.0
	build_pane_group_column(sh, store, 0, left_weight, tb_h, !show_two, right_safe, now_s)

	if show_two {
		// Draggable `6dp` L1 Translucent Split Divider (`Pane_Divider`) — hit forgiveness:
		// the invisible grab target extends 3dp into each pod while the visual stays 6dp.
		div := ui_make_box_s(&sh.ui, "##pane_split_divider", {.Draggable, .Hoverable, .Draw_Background})
		div.style.size = {ui_px(PANE_MARGIN_DP, 1.0), ui_pct(1.0, 0.0)}
		div.style.hit_overflow = {3.0, 0.0, 3.0, 0.0} // 6dp visual + 3dp overflow each side = full 6dp forgiving reach from the seam
		div.style.cursor = .Resize_EW
		dsig := ui_signal_from_box(&sh.ui, div)
		sh.panes.divider.dragging = dsig.dragging
		sh.panes.divider.rect = div.rect
		div.style.background_color = (dsig.hovered || dsig.dragging) ? color_with_alpha(sh.theme.scrollbar_active_color, 0.40) : Color{}
		if dsig.dragging {
			avail_w := max(400.0, sh.win_w - (sh.rail_collapsed ? RAIL_COLLAPSED_W_DP : sh.rail_width))
			sh.panes.divider.ratio = clamp(sh.panes.divider.ratio + dsig.drag_delta.x / avail_w, 0.28, 0.72)
			sh.effects.dirty = true
		}

		// ---- Pane Group 1 (Right) ----
		build_pane_group_column(sh, store, 1, 1.0 - left_weight, tb_h, true, right_safe, now_s)
	}

	ui_pop_parent(&sh.ui) // panes_row
}

Tab_Bridge_Draw :: struct {
	tab_box: ^UI_Box,
	bg:      Color,
}

@(private)
pane_pod_tab_bridge_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Tab_Bridge_Draw)(box.custom_user)
	if d == nil || d.tab_box == nil do return
	tr := d.tab_box.rect
	if rect_is_empty(tr) do return
	pod_r := box.draw_rect
	x0 := max(pod_r.x0 + 1.0, tr.x0 + 1.0)
	x1 := min(pod_r.x1 - 1.0, tr.x1 - 1.0)
	if x1 <= x0 + 2.0 do return
	// Paint seamless 3dp solid L2 bridge directly over the tab bottom + pod top 1px hairline!
	bridge := Rect{x0, pod_r.y0 - 1.5, x1, pod_r.y0 + 1.5}
	dl_push_rect(dl, bridge, color_with_alpha(d.bg, d.bg.a * box.draw_opacity), 0, NO_CLIP)
}

@(private)
shell_effective_rail_width :: proc(sh: ^Shell) -> f32 {
	mini := sh.rail_collapsed || sh.win_w < 540.0
	return mini ? RAIL_COLLAPSED_W_DP : clamp(sh.rail_width, RAIL_MIN_W_DP, min(RAIL_MAX_W_DP, sh.win_w * 0.42))
}

@(private)
build_pane_group_column :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	g_idx: int,
	weight: f32,
	tb_h: f32,
	has_right_controls: bool,
	right_safe: f32,
	now_s: f64,
) {
	grp := &sh.panes.groups[g_idx]
	col := ui_make_box_f(&sh.ui, {}, "##pane_col_%d", g_idx)
	col.style.size = {ui_grow(weight, 0.0), ui_pct(1.0, 0.0)}
	col.style.direction = .Y
	ui_push_parent(&sh.ui, col)

	// Respect real macOS left toolbar safe inset (e.g., 78dp traffic lights or 329dp unified toolbar) minus sidebar rail width!
	rail_w := shell_effective_rail_width(sh)
	mac_left_safe := titlebar_compute_macos_left_inset(store.host_ctx, store.areas)
	left_pad: f32 = (g_idx == 0 && store.host_ctx.platform == .MacOS) ? max(0.0, mac_left_safe - rail_w) : 0.0
	right_pad: f32 = has_right_controls ? max(0.0, right_safe - PANE_MARGIN_DP) : 0.0
	ultra_compact := (store.host_ctx.platform == .MacOS && sh.win_w < 560.0) || (store.host_ctx.platform != .MacOS && sh.win_w < 500.0)
	right_ctrl_est: f32 = has_right_controls ? (ultra_compact ? 106.0 : 180.0) : 0.0
	est_pane_w := max(120.0, (sh.win_w - rail_w - PANE_MARGIN_DP) * weight)
	est_strip_w := est_pane_w - left_pad - right_pad - right_ctrl_est
	// In ultra-narrow macOS windows (`480–530dp` with `329dp` native toolbar), move tabs cleanly to Row 2 (`M-35`)!
	tabs_on_row2 := g_idx == 0 && has_right_controls && est_strip_w < 96.0

	// Fused L1 Titlebar (`tb_h`) — controls center at `tb_h / 2` to match macOS traffic lights & capsules (`M-42`),
	// while bottom-anchored tabs (`align_self = .End`) remain cleanly bridged to the L2 reading pod!
	tbar := ui_make_box_f(&sh.ui, {.Titlebar_Drag}, "##pane_tbar_%d", g_idx)
	if g_idx == 0 {
		tbar.role = .Toolbar
		tbar.aria.label = "Titlebar"
		tbar.a11y_id = a11y.NODE_TITLEBAR
	}
	tbar.style.size = {ui_pct(1.0, 0.0), ui_px(tb_h, 1.0)}
	tbar.style.direction = .X
	tbar.style.align = {.Start, .Center}
	tbar.style.padding = {left_pad, 0, right_pad, 0}
	tbar.style.gap = 4.0
	ui_push_parent(&sh.ui, tbar)

	active_tab_box: ^UI_Box = nil
	close_tab_kind := Pane_Kind.Chat
	want_close_tab := false
	multi_tabs := len(grp.tabs) > 1
	crowded := len(grp.tabs) >= 4
	// Switch inactive tabs to crisp icon-only mode based on actual per-tab width (handles 3 tabs at 960–1100dp
	// AND 4 tabs at 1440dp while keeping full 3-tab labels at 1440dp! `M-37`)
	per_tab_w := (est_strip_w - 26.0) / f32(max(len(grp.tabs), 1))
	icon_only_inactive := len(grp.tabs) >= 3 && !tabs_on_row2 && per_tab_w < 90.0

	emit_pane_tab_strip_contents :: proc(
		sh: ^Shell,
		store: ^proto.Stream_Store,
		grp: ^Pane_Group,
		g_idx: int,
		in_titlebar: bool,
		multi_tabs, crowded, icon_only_inactive: bool,
		now_s: f64,
		active_tab_box: ^^UI_Box,
		want_close_tab: ^bool,
		close_tab_kind: ^Pane_Kind,
	) {
		ctrl_flag := in_titlebar ? UI_Box_Flags{.Titlebar_Control} : UI_Box_Flags{}
		if g_idx == 0 && sh.rail_collapsed {
			sig := ui_icon_button(&sh.ui, &sh.theme, "##tb_rail_toggle", .Panel_Left, "Expand Sidebar", 24.0, false, false, ctrl_flag, a11y.NODE_BTN_TOGGLE_RAIL)
			if sig.clicked {
				sh.rail_collapsed = false
				sh.effects.dirty = true
			}
		}

		// Render each fused tab in `grp.tabs`:
		// - Icon-only inactive tabs when 4+ tabs share a narrow split (`M-37`) so active tab stays readable
		// - `×` close button only on active non-Chat tab so hovering inactive tabs NEVER shifts sibling tabs (`M-37`)
		for tk, ti in grp.tabs {
			on := tk == grp.active_tab
			compact_icon := icon_only_inactive && !on && tk != .Chat
			tab := ui_make_box_f(&sh.ui, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Border} + ctrl_flag, "##ptab_%d_%d", g_idx, ti)
			tab.role = .Tab
			tab.aria.label = pane_kind_label(tk)
			tab.aria.selected = on
			tab_strict: f32 = compact_icon ? 1.0 : (multi_tabs ? (on ? (icon_only_inactive ? 0.85 : (crowded ? 0.55 : 0.65)) : (crowded ? 0.05 : 0.15)) : 1.0)
			tab.style.size = {UI_Size{kind = .Children_Sum, strictness = tab_strict}, ui_px(32.0, 1.0)}
			tab.style.min_size = {compact_icon ? 24.0 : (on ? (crowded ? 84.0 : 58.0) : (crowded ? 40.0 : 46.0)), 28.0}
			tab.style.max_size = {crowded ? 168.0 : 180.0, 34.0}
			tab.style.align_self = {.None, .End}
			tab.style.direction = .X
			tab.style.align = {.Center, .Center}
			hpad: f32 = compact_icon ? 5.5 : ((crowded || icon_only_inactive) ? 6.0 : 8.0)
			tab.style.padding = {hpad, 0, (tk != .Chat && on) ? 4.0 : hpad, 0}
			tab.style.gap = (crowded || icon_only_inactive) ? 3.0 : 4.0
			tab.style.border_radius = {6.0, 6.0, 0.0, 0.0}
			tab.style.cursor = .Pointer

			sig := ui_signal_from_box(&sh.ui, tab)
			if on {
				active_tab_box^ = tab
				tab.style.background_color = sh.theme.background
				tab.style.border_color = sh.theme.hairline_color
				tab.style.border_width = 1.0
			} else {
				tab.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * tab.hot_t)
				tab.style.border_color = Color{}
			}
			if sig.clicked {
				grp.active_tab = tk
				sh.panes.active_group = g_idx
				sh.effects.dirty = true
			}

			ui_push_parent(&sh.ui, tab)
			if tk != .Chat {
				ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ptabic_%d_%d", g_idx, ti)
				ic.icon = pane_kind_icon(tk)
				ic.icon_size = 12.0
				ic.icon_color = on ? sh.theme.accent_color : sh.theme.text_muted_color
				ic.style.size = {ui_px(13.0, 1.0), ui_px(13.0, 1.0)}
			}
			if !compact_icon {
				lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ptabl_%d_%d", g_idx, ti)
				lbl.text = pane_kind_label(tk)
				lbl.style.size = {UI_Size{kind = .Text_Content, value = 0, strictness = 0.0}, ui_px(22.0, 1.0)}
				lbl.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
				on_f: f32 = on ? 1.0 : 0.0
				lbl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, max(tab.hot_t, on_f))
				lbl.style.text_align = tk == .Chat ? .Center : .Center_Left
			}

			if tk == .Changes {
				em := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##ptab_cnt_%d_%d", g_idx, ti)
				em.text = len(store.git_changed_files) > 0 ? ui_frame_string(&sh.ui, fmt.tprintf("%d", len(store.git_changed_files))) : "3"
				em.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
				em.style.font = {size_dp = 9.5}
				em.style.text_color = sh.theme.accent_color
			}
			if tk != .Chat && on {
				xbtn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ptabx_%d_%d", g_idx, ti)
				xbtn.role = .Button
				xbtn.aria.label = "Close tab"
				xbtn.style.size = {ui_px(15.0, 1.0), ui_px(15.0, 1.0)}
				xbtn.style.border_radius = {3.0, 3.0, 3.0, 3.0}
				xbtn.style.cursor = .Pointer
				xbtn.icon = .X
				xbtn.icon_size = 9.5
				xsig := ui_signal_from_box(&sh.ui, xbtn)
				xbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.14 * xbtn.hot_t)
				xbtn.icon_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, xbtn.hot_t)
				if xsig.clicked {
					want_close_tab^ = true
					close_tab_kind^ = tk
				}
			}
			ui_pop_parent(&sh.ui)
		}

		// `+` Add View trigger right next to tabs (rigid width = 22dp so it NEVER shrinks or clips!)
		add_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##pane_add_%d", g_idx), .Plus, "Add view", 22.0, false, false, ctrl_flag)
		grp.add_rect = add_sig.box.rect
		if add_sig.clicked {
			menu_open_add_view(&sh.menu, Vec2{add_sig.box.rect.x0, add_sig.box.rect.y1 + 4.0}, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
			sh.effects.dirty = true
		}
	}

	// Left clipped tab strip (stays empty drag spacer when tabs drop cleanly to Row 2 on ultra-narrow macOS windows!)
	tstrip := ui_make_box_f(&sh.ui, {.Clip, .Titlebar_Drag}, "##pane_tstrip_%d", g_idx)
	tstrip.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	tstrip.style.direction = .X
	tstrip.style.align = {.Start, .Center}
	tstrip.style.gap = 3.0
	ui_push_parent(&sh.ui, tstrip)
	if !tabs_on_row2 {
		emit_pane_tab_strip_contents(sh, store, grp, g_idx, true, multi_tabs, crowded, icon_only_inactive, now_s, &active_tab_box, &want_close_tab, &close_tab_kind)
	}
	sp := ui_make_box_f(&sh.ui, {.Titlebar_Drag}, "##pane_sp_%d", g_idx)
	sp.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	ui_pop_parent(&sh.ui) // tstrip

	// Rightmost group gets Titlebar right controls (unified compact style, ultra_compact below 560dp macOS!)
	if has_right_controls {
		tb_act := titlebar_build_right_controls(&sh.titlebar, &sh.ui, &sh.theme, sh.menu.open, sh.plugins_pending_count, compact = true, ultra_compact = ultra_compact)
		handle_titlebar_action(sh, store, tb_act, now_s)
	}
	ui_pop_parent(&sh.ui) // tbar

	// Row-2 tab bar below the native toolbar band for ultra-narrow windows (`480–530dp`, `M-35`)
	if tabs_on_row2 {
		r2 := ui_make_box_f(&sh.ui, {.Clip}, "##pane_tstrip_row2_%d", g_idx)
		r2.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		r2.style.direction = .X
		r2.style.align = {.Start, .Center}
		r2.style.gap = 3.0
		ui_push_parent(&sh.ui, r2)
		emit_pane_tab_strip_contents(sh, store, grp, g_idx, false, multi_tabs, crowded, false, now_s, &active_tab_box, &want_close_tab, &close_tab_kind)
		ui_pop_parent(&sh.ui)
	}

	if want_close_tab {
		panes_close_tab(&sh.panes, g_idx, close_tab_kind)
		sh.effects.dirty = true
	}

	// L2 Solid `6dp` Rounded Reading Pod (active pane gets subtle accent border + seamless active-tab bridge!)
	is_active_pane := sh.panes.active_group == g_idx
	pod := ui_make_box_f(&sh.ui, {.Clip, .Draw_Background, .Draw_Border, .Clickable}, "##pane_pod_%d", g_idx)
	if g_idx == 0 {
		pod.role = .Group
		pod.aria.label = "Workspace Content"
		pod.a11y_id = a11y.NODE_CONTENT_POD
	}
	pod.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	pod.style.direction = .Y
	pod.style.background_color = sh.theme.background
	pod.style.border_color = is_active_pane ? color_with_alpha(sh.theme.accent_color, sh.theme.is_dark ? 0.30 : 0.25) : sh.theme.hairline_color
	pod.style.border_width = 1.0
	pod.style.border_radius = {0.0, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	// Clip forgiveness: the pod's own 1px border and focus accents at pane edges are never shaved.
	pod.style.clip_overflow = {1.0, 1.0, 1.0, 1.0}
	sh.pod_bridge_draws[g_idx] = Tab_Bridge_Draw{tab_box = active_tab_box, bg = sh.theme.background}
	pod.custom_draw = pane_pod_tab_bridge_draw
	pod.custom_user = &sh.pod_bridge_draws[g_idx]
	psig := ui_signal_from_box(&sh.ui, pod)
	if psig.pressed {
		sh.panes.active_group = g_idx
	}
	grp.rect = pod.rect

	ui_push_parent(&sh.ui, pod)
	switch grp.active_tab {
	case .Chat:             build_chat_pane(sh, store, now_s)
	case .Changes:          build_changes_pane(sh, store, now_s)
	case .Files:            build_files_pane(sh, store)
	case .Terminals:        build_terminals_pane(sh, store, now_s)
	case .Markdown:         build_markdown_pane(sh, now_s)
	case .Canvas:           build_canvas_pane(sh, now_s)
	case .Html_Widget:      build_widget_pane(sh, now_s)
	case .Session_Info:     build_session_info_pane(sh, store, now_s)
	case .Session_Settings: build_session_settings_pane(sh)
	case .Summary:          build_summary_pane(sh)
	}
	ui_pop_parent(&sh.ui) // pod
	ui_pop_parent(&sh.ui) // col
}

@(private)
build_single_pod_wrapper :: proc(
	sh: ^Shell,
	body_fn: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64),
	store: ^proto.Stream_Store,
	now_s: f64,
	full_pad_left: bool = false,
) {
	wrap := ui_make_box_s(&sh.ui, "##single_wrap", {})
	wrap.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	wrap.style.padding = {full_pad_left ? PANE_MARGIN_DP : 0.0, 0.0, PANE_MARGIN_DP, PANE_MARGIN_DP}
	wrap.style.direction = .X
	ui_push_parent(&sh.ui, wrap)

	pod := ui_make_box_s(&sh.ui, "##content_pod", {.Clip, .Draw_Background, .Draw_Border})
	pod.role = .Group
	pod.aria.label = "Workspace Content"
	pod.a11y_id = a11y.NODE_CONTENT_POD
	pod.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	pod.style.direction = .Y
	pod.style.background_color = sh.theme.background
	pod.style.border_color = sh.theme.hairline_color
	pod.style.border_width = 1.0
	pod.style.border_radius = {full_pad_left ? PANE_RADIUS_DP : 0.0, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	pod.style.clip_overflow = {1.0, 1.0, 1.0, 1.0}
	ui_push_parent(&sh.ui, pod)
	body_fn(sh, store, now_s)
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Sidebar Rail (Collapsible Project Folder Tree + Authentic Rail Footer)
// ============================================================================

@(private)
build_sidebar_rail :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	mini := sh.rail_collapsed || sh.win_w < 540.0
	rail_w := mini ? RAIL_COLLAPSED_W_DP : clamp(sh.rail_width, RAIL_MIN_W_DP, min(RAIL_MAX_W_DP, sh.win_w * 0.42))
	tb_h := titlebar_compute_height(store.areas)
	left_safe := titlebar_compute_macos_left_inset(store.host_ctx, store.areas)

	rail := ui_make_box_s(&sh.ui, "##sidebar_rail", {.Clip})
	rail.role = .Group
	rail.aria.label = "Sidebar"
	rail.a11y_id = a11y.NODE_SIDEBAR
	rail.style.size = {ui_px(rail_w, 1.0), ui_pct(1.0, 0.0)}
	rail.style.direction = .Y
	ui_push_parent(&sh.ui, rail)

	// Rail Top (`tb_h`, respects macOS traffic lights & unified native toolbar!)
	// When macOS native toolbar extends across the sidebar (`left_safe > rail_w - 110dp`, e.g., 329dp > 130dp),
	// keep `rtop` clear underneath the native toolbar and render Brand + Search + Inbox cleanly on row 2 (`M-30`)!
	use_second_row := !mini && store.host_ctx.platform == .MacOS && left_safe > (rail_w - 110.0)

	rtop := ui_make_box_s(&sh.ui, "##rail_top", {.Titlebar_Drag})
	rtop.style.size = {ui_pct(1.0, 0.0), ui_px(tb_h, 1.0)}
	rtop.style.direction = .X
	rtop.style.align = {.Start, .Center}
	rtop.style.padding = {mini ? 8.0 : left_safe, 0, 8.0, 0}
	rtop.style.gap = 4.0
	ui_push_parent(&sh.ui, rtop)

	emit_rail_header_items :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, in_titlebar: bool) {
		brand := ui_make_box_s(&sh.ui, "##rail_brand", in_titlebar ? UI_Box_Flags{.Draw_Text, .Text_Truncate, .Titlebar_Drag} : UI_Box_Flags{.Draw_Text, .Text_Truncate, .No_Touchy})
		brand.text = store.host_ctx.platform == .MacOS ? "Pi Roam" : (len(store.pi_name) > 0 ? ui_frame_string(&sh.ui, store.pi_name) : "Pi Roam")
		brand.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
		brand.style.font = {size_dp = 12.0, weight = 600}
		brand.style.text_color = store.host_ctx.platform == .MacOS ? sh.theme.text_muted_color : sh.theme.text_color
		brand.style.text_align = .Center_Left

		btn_flags := in_titlebar ? UI_Box_Flags{.Titlebar_Control} : UI_Box_Flags{}
		s_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_top_search", .Search, "Search Commands (Cmd+K)", 24.0, false, false, btn_flags, a11y.NODE_BTN_SIDEBAR_SEARCH)
		if s_sig.clicked {
			ime.composition_destroy(&sh.ime_comp)
			palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
			sh.effects.dirty = true
		}
		i_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_top_inbox", .Inbox, fmt.tprintf("Inbox (%d unread)", store.inbox_unread_count), 24.0, store.route_kind == .Inbox, store.inbox_unread_count > 0, btn_flags, a11y.NODE_BTN_SIDEBAR_INBOX)
		if i_sig.clicked {
			navigate_to_route(sh, store, "/~inbox")
			sh.effects.dirty = true
		}
	}

	if !mini && !use_second_row {
		emit_rail_header_items(sh, store, now_s, in_titlebar = true)
	}
	ui_pop_parent(&sh.ui) // rtop

	if use_second_row {
		rsub := ui_make_box_s(&sh.ui, "##rail_subtop", {})
		rsub.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		rsub.style.direction = .X
		rsub.style.align = {.Start, .Center}
		rsub.style.padding = {12.0, 0, 8.0, 0}
		rsub.style.gap = 4.0
		ui_push_parent(&sh.ui, rsub)
		emit_rail_header_items(sh, store, now_s, in_titlebar = false)
		ui_pop_parent(&sh.ui)
	}

	if !mini {
		// `+ New` Quick Row
		new_wrap := ui_make_box_s(&sh.ui, "##rail_new_wrap", {})
		new_wrap.style.size = {ui_pct(1.0, 0.0), ui_px(34.0, 1.0)}
		new_wrap.style.padding = {8.0, 2.0, 8.0, 2.0}
		ui_push_parent(&sh.ui, new_wrap)

		nrow := ui_make_box_s(&sh.ui, "##rail_new_btn", {.Clickable, .Hoverable, .Draw_Background})
		nrow.role = .Button
		nrow.aria.label = "New Session"
		nrow.a11y_id = a11y.NODE_BTN_NEW_SESSION
		nrow.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
		nrow.style.direction = .X
		nrow.style.align = {.Start, .Center}
		nrow.style.padding = {8.0, 0, 8.0, 0}
		nrow.style.gap = 8.0
		nrow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		nrow.style.cursor = .Pointer
		nsig := ui_signal_from_box(&sh.ui, nrow)
		nrow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, store.route_kind == .Start_Project ? 0.12 : 0.08 * nrow.hot_t)
		if nsig.clicked {
			store.route_kind = .Start_Project
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, nrow)
		nic := ui_make_box_s(&sh.ui, "##rail_nic", {.No_Touchy})
		nic.icon = .Plus; nic.icon_size = 14.0
		nic.icon_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, nrow.hot_t)
		nic.style.size = {ui_px(15.0), ui_px(15.0)}
		nlbl := ui_make_box_s(&sh.ui, "##rail_nlbl", {.Draw_Text, .No_Touchy})
		nlbl.text = "New"
		nlbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		nlbl.style.font = {size_dp = 11.5}
		nlbl.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, nrow.hot_t)
		_ = ui_kbd_chip(&sh.ui, &sh.theme, "##rail_nkbd", format_shortcut(store.host_ctx.platform, "⌘N"))
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)

		// Scrollable Tree: Pinned + Collapsible Project Folder Tree + Ungrouped Sessions + Archive
		slist := ui_scroll_begin(&sh.ui, "##rail_sessions_scroll", {8.0, 2.0, 8.0, 6.0}, 2.0)
		// Clip forgiveness: pinned rows & project chevrons hugging the rail edge keep their
		// full 1px borders instead of being shaved by the scissor.
		slist.style.clip_overflow = {0.0, 1.0, 0.0, 1.0}
		slist.role = .Listbox
		slist.aria.label = "Sessions"
		slist.a11y_id = a11y.NODE_SESSION_LIST

		// Pinned Group
		has_pinned := false
		for row in store.sessions {
			if row.pinned && !row.archived { has_pinned = true; break }
		}
		if has_pinned {
			_ = ui_section_heading(&sh.ui, &sh.theme, "##sec_pinned", "Pinned", 10.0)
			for row, idx in store.sessions {
				if !row.pinned || row.archived do continue
				is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
				rsig := ui_session_row(&sh.ui, &sh.theme, row, idx, is_act, a11y.NODE_SESSION_BASE + u64(idx), false)
				if rsig.clicked {
					select_session_by_id(sh, store, row.id)
					sh.effects.dirty = true
				}
			}
		}

		// Collapsible Project Folder Tree (`pi-roam-odin`, `glass-renderer`, etc.)
		if len(store.projects) > 0 {
			_ = ui_section_heading(&sh.ui, &sh.theme, "##sec_projects", "Projects", 10.0)
			for proj, pi in store.projects {
				if proj.archived do continue
				shut := sh.collapsed_projects[proj.id]
				prow := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##proj_row_%d", pi)
				prow.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
				prow.style.direction = .X
				prow.style.align = {.Start, .Center}
				prow.style.padding = {6.0, 0, 8.0, 0}
				prow.style.gap = 6.0
				prow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
				prow.style.cursor = .Pointer
				psig := ui_signal_from_box(&sh.ui, prow)
				prow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * prow.hot_t)
				if psig.clicked {
					if shut {
						sh.collapsed_projects[proj.id] = false
					} else {
						if _, exists := sh.collapsed_projects[proj.id]; !exists {
							sh.collapsed_projects[strings.clone(proj.id)] = true
						} else {
							sh.collapsed_projects[proj.id] = true
						}
					}
					sh.effects.dirty = true
				}
				ui_push_parent(&sh.ui, prow)
				ch := ui_make_box_f(&sh.ui, {.No_Touchy}, "##proj_ch_%d", pi)
				ch.icon = shut ? .Chevron_Right : .Chevron_Down
				ch.icon_size = 11.0; ch.icon_color = sh.theme.text_muted_color
				ch.style.size = {ui_px(11.0), ui_px(11.0)}
				fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##proj_ic_%d", pi)
				fic.icon = shut ? .Folder : .Folder_Open
				fic.icon_size = 14.0; fic.icon_color = sh.theme.text_muted_color
				fic.style.size = {ui_px(15.0), ui_px(15.0)}
				pn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##proj_nm_%d", pi)
				pn.text = ui_frame_string(&sh.ui, proj.name)
				pn.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
				pn.style.font = {size_dp = 11.5, weight = 600}
				pn.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, prow.hot_t)
				ui_pop_parent(&sh.ui)

				if !shut {
					for row, idx in store.sessions {
						if row.archived || row.pinned || row.project_id != proj.id do continue
						is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
						rsig := ui_session_row(&sh.ui, &sh.theme, row, idx, is_act, a11y.NODE_SESSION_BASE + u64(idx), true)
						if rsig.clicked {
							select_session_by_id(sh, store, row.id)
							sh.effects.dirty = true
						}
					}
					// When `Things` toggle is on for primary project, list collaborative Things directly!
					if sh.show_things && pi == 0 {
						things := [?]struct{ ic: Icon_Kind, t: string, p: Pane_Kind }{
							{.File_Text, "Glass spec.md", .Markdown},
							{.Pencil, "Menu flow", .Canvas},
							{.App_Window, "Frame budget", .Html_Widget},
						}
						for th, ti in things {
							tr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##rthing_%d", ti)
							tr.icon = th.ic; tr.icon_size = 13.0; tr.icon_color = sh.theme.text_muted_color
							tr.text = th.t
							tr.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
							tr.style.padding = {28.0, 0, 8.0, 0}
							tr.style.border_radius = {5.0, 5.0, 5.0, 5.0}
							tr.style.font = {size_dp = 11.0}
							tr.style.cursor = .Pointer
							ts := ui_signal_from_box(&sh.ui, tr)
							tr.style.background_color = ts.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{}
							tr.style.text_color = ts.hovered ? sh.theme.text_color : sh.theme.text_muted_color
							if ts.clicked {
								store.route_kind = .Coding_Session
								panes_open_tab(&sh.panes, th.p)
								sh.effects.dirty = true
							}
						}
					}
				}
			}
		}

		// Ungrouped Sessions
		has_ungrouped := false
		for row in store.sessions {
			if !row.pinned && !row.archived && len(row.project_id) == 0 {
				has_ungrouped = true
				break
			}
		}
		if has_ungrouped || len(store.sessions) == 0 {
			_ = ui_section_heading(&sh.ui, &sh.theme, "##sec_sessions", "Sessions")
			if len(store.sessions) == 0 {
				empty := ui_make_box_s(&sh.ui, "##rail_empty_msg", {.Draw_Text, .No_Touchy})
				empty.text = store.connected ? "暂无会话 · 点击 + 新建" : "等待数据流连接…"
				empty.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
				empty.style.padding = {10.0, 4.0, 8.0, 4.0}
				empty.style.font = {size_dp = 11.0}
				empty.style.text_color = sh.theme.text_muted_color
			} else {
				for row, idx in store.sessions {
					if row.pinned || row.archived || len(row.project_id) > 0 do continue
					is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
					rsig := ui_session_row(&sh.ui, &sh.theme, row, idx, is_act, a11y.NODE_SESSION_BASE + u64(idx), false)
					if rsig.clicked {
						select_session_by_id(sh, store, row.id)
						sh.effects.dirty = true
					}
				}
			}
		}

		// Archive Section Row
		arch := ui_make_box_s(&sh.ui, "##rail_archive", {.Clickable, .Hoverable, .Draw_Background})
		arch.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		arch.style.direction = .X
		arch.style.align = {.Start, .Center}
		arch.style.padding = {8.0, 0, 8.0, 0}
		arch.style.gap = 8.0
		arch.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		arch.style.cursor = .Pointer
		asig := ui_signal_from_box(&sh.ui, arch)
		arch.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * arch.hot_t)
		if asig.clicked {
			sh.archive_expanded = !sh.archive_expanded
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, arch)
		aic := ui_make_box_s(&sh.ui, "##rail_arch_ic", {.No_Touchy})
		aic.icon = .Archive; aic.icon_size = 14.0; aic.icon_color = sh.theme.text_muted_color
		aic.style.size = {ui_px(15.0), ui_px(15.0)}
		albl := ui_make_box_s(&sh.ui, "##rail_arch_l", {.Draw_Text, .No_Touchy})
		albl.text = "Archive"
		albl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		albl.style.font = {size_dp = 11.0}
		albl.style.text_color = sh.theme.text_muted_color
		ach := ui_make_box_s(&sh.ui, "##rail_arch_ch", {.No_Touchy})
		ach.icon = sh.archive_expanded ? .Chevron_Down : .Chevron_Right
		ach.icon_size = 12.0; ach.icon_color = sh.theme.text_muted_color
		ach.style.size = {ui_px(13.0), ui_px(13.0)}
		ui_pop_parent(&sh.ui)

		ui_scroll_end(&sh.ui)
	} else {
		mini_col := ui_make_box_s(&sh.ui, "##rail_mini_col", {})
		mini_col.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
		mini_col.style.direction = .Y
		mini_col.style.align = {.Center, .Start}
		mini_col.style.padding = {0, 6.0, 0, 6.0}
		mini_col.style.gap = 6.0
		ui_push_parent(&sh.ui, mini_col)

		s1 := ui_icon_button(&sh.ui, &sh.theme, "##mini_search", .Search, "Search Commands (Cmd+K)", 28.0, false, false, {}, a11y.NODE_BTN_SIDEBAR_SEARCH)
		if s1.clicked do palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
		s2 := ui_icon_button(&sh.ui, &sh.theme, "##mini_inbox", .Inbox, "Inbox", 28.0, store.route_kind == .Inbox, store.inbox_unread_count > 0, {}, a11y.NODE_BTN_SIDEBAR_INBOX)
		if s2.clicked do navigate_to_route(sh, store, "/~inbox")
		s3 := ui_icon_button(&sh.ui, &sh.theme, "##mini_new", .Plus, "New Session", 28.0, false, false, {}, a11y.NODE_BTN_NEW_SESSION)
		if s3.clicked { store.route_kind = .Start_Project; sh.effects.dirty = true }
		ui_pop_parent(&sh.ui)
	}

	// Authentic Rail Footer Bar (`42dp`): Pi Geometric Logo (-> Home) | Collapse Rail | spacer | Things | Settings Gear
	rfoot := ui_make_box_s(&sh.ui, "##rail_foot", {})
	rfoot.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	rfoot.style.direction = .X
	rfoot.style.align = {mini ? .Center : .Start, .Center}
	rfoot.style.padding = {8.0, 4.0, 8.0, 6.0}
	rfoot.style.gap = 4.0
	ui_push_parent(&sh.ui, rfoot)

	if !mini {
		home_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_home_btn", .Pi_Logo, "Home Launcher", 28.0, store.route_kind == .Home_Launcher)
		if home_sig.clicked {
			store.route_kind = .Home_Launcher
			sh.effects.dirty = true
		}
	}

	rt_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_collapse_btn", .Panel_Left, mini ? "Expand Sidebar" : "Collapse Sidebar", 28.0, false, false, {}, mini ? 0 : a11y.NODE_BTN_TOGGLE_RAIL)
	if rt_sig.clicked {
		sh.rail_collapsed = !sh.rail_collapsed
		sh.effects.dirty = true
	}

	if !mini {
		fsp := ui_make_box_s(&sh.ui, "##rail_fsp", {.No_Touchy})
		fsp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

		th_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_things_btn", .Layers, "Toggle Things", 28.0, sh.show_things)
		if th_sig.clicked {
			sh.show_things = !sh.show_things
			sh.effects.dirty = true
		}

		set_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_settings_btn", .Settings, "Global Settings (Cmd+,)", 28.0, store.route_kind == .Settings_Center)
		if set_sig.clicked {
			store.route_kind = .Settings_Center
			sh.modal_open_time_s = now_s
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // rfoot

	// Right-edge interactive rail resize grip (`6dp`, `Resize_EW`)
	if !mini {
		grip := ui_make_box_s(&sh.ui, "##rail_resize_grip", {.Float_X, .Float_Y, .Draggable, .Hoverable, .Draw_Background})
		grip.float_pos = {rail_w - 4.0, tb_h}
		grip.style.size = {ui_px(6.0), ui_px(max(40.0, sh.win_h - tb_h - 6.0))}
		grip.style.hit_overflow = {3.0, 0.0, 3.0, 0.0} // 6dp visual + 3dp overflow each side = full 6dp forgiving reach from the seam
		grip.style.cursor = .Resize_EW
		gsig := ui_signal_from_box(&sh.ui, grip)
		grip.style.background_color = (gsig.hovered || gsig.dragging) ? color_with_alpha(sh.theme.scrollbar_active_color, 0.45) : Color{}
		if gsig.dragging {
			sh.rail_width = clamp(sh.rail_width + gsig.drag_delta.x, RAIL_MIN_W_DP, RAIL_MAX_W_DP)
			sh.effects.dirty = true
		}
	}

	ui_pop_parent(&sh.ui) // rail
}

// ============================================================================
// Progressive Fallback Card & 5-Second Undo Toast Overlay (`layer = 1009`)
// ============================================================================

@(private)
build_fallback_view :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	center := ui_make_box_s(&sh.ui, "##fb_center", {})
	center.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	center.style.direction = .Y
	center.style.align = {.Center, .Center}
	center.style.padding = {24.0, 24.0, 24.0, 24.0}
	ui_push_parent(&sh.ui, center)

	card := ui_make_box_s(&sh.ui, "##fb_card", {.Draw_Background, .Draw_Border, .Draw_Drop_Shadow})
	card.style.size = {ui_px(min(460.0, max(300.0, sh.win_w - 300.0)), 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.align = {.Center, .Start}
	card.style.padding = {24.0, 26.0, 24.0, 24.0}
	card.style.gap = 12.0
	card.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	card.style.background_color = sh.theme.surface_color
	card.style.border_color = sh.theme.divider_color
	card.style.border_width = 1.0
	card.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, sh.theme.is_dark ? 0.35 : 0.14}}
	ui_push_parent(&sh.ui, card)

	ic := ui_make_box_s(&sh.ui, "##fb_ic", {.Draw_Background, .No_Touchy})
	ic.icon = .Layers; ic.icon_size = 20.0; ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(40.0), ui_px(40.0)}
	ic.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	ic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)

	h := ui_make_box_s(&sh.ui, "##fb_heading", {.Draw_Text, .No_Touchy})
	h.text = "此视图暂由经典模式提供完整支持"
	h.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
	h.style.font = {size_dp = 14.0, weight = 600}
	h.style.text_color = sh.theme.text_color
	h.style.text_align = .Center

	sub := ui_make_box_s(&sh.ui, "##fb_sub", {.Draw_Text, .Text_Wrap, .Text_Balance, .No_Touchy})
	sub.text = "您可以在经典模式中完成此页面配置，切回重制模式后会话状态将无缝保留。"
	sub.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	sub.style.font = {size_dp = 11.5}
	sub.style.text_color = sh.theme.text_muted_color
	sub.style.text_align = .Center

	route_str := len(store.route) > 0 ? store.route : "(custom route)"
	rp := ui_make_box_s(&sh.ui, "##fb_route", {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy})
	rp.text = ui_frame_string(&sh.ui, route_str)
	rp.style.size = {ui_text_sz(8.0, 0.0), ui_px(24.0)}
	rp.style.max_size = {400.0, 24.0}
	rp.style.padding = {10.0, 0, 10.0, 0}
	rp.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	rp.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	rp.style.font = {size_dp = 11.0, is_mono = true}
	rp.style.text_color = sh.theme.text_muted_color
	rp.style.text_align = .Center

	bsig := ui_button(&sh.ui, &sh.theme, "##fb_classic_btn", "在经典模式中打开", .Sparkles, .Primary, .Large, false, {}, a11y.NODE_BTN_FALLBACK_CLASSIC)
	if bsig.clicked {
		emit_page_msg(sh, proto.build_page_toggle())
		sh.effects.dirty = true
	}

	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

@(private)
build_toast_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_TOAST)
	defer ui_pop_layer(&sh.ui)

	has_undo := len(sh.toast_undo_id) > 0
	tw := ui_measure_text(&sh.ui, sh.toast_msg, UI_Font_Spec{size_dp = 11.5}) + (has_undo ? 168.0 : 52.0)
	tbox := ui_make_box_s(&sh.ui, "###UI__Toast", {.Float_X, .Float_Y, .Mouse_Sink, .Draw_Background, .Draw_Border, .Draw_Drop_Shadow})
	tbox.role = .Status
	tbox.aria.live = true
	tbox.float_pos = {(sh.win_w - tw) * 0.5, sh.win_h - 60.0}
	tbox.style.size = {ui_px(tw, 1.0), ui_px(36.0, 1.0)}
	tbox.style.direction = .X
	tbox.style.align = {.Start, .Center}
	tbox.style.padding = {12.0, 0, 8.0, 0}
	tbox.style.gap = 10.0
	tbox.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	tbox.style.background_color = sh.theme.tooltip_background_color
	tbox.style.border_color = sh.theme.tooltip_border_color
	tbox.style.border_width = 1.0
	tbox.style.shadow = UI_Shadow{offset = {0, 4.0}, blur_radius = 12.0, color = Color{0, 0, 0, 0.25}}
	tbox.first_time_touched = sh.toast_start_s
	_ = ui_popup_reveal(&sh.ui, tbox, Vec2{0.5, 1.0}, is_modal = false, duration_s = TOAST_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, tbox)
	if has_undo {
		rem := clamp(f32(1.0 - (now_s - sh.toast_start_s) / max(sh.toast_duration_s, 1.0)), 0.05, 1.0)
		sh.undo_ring_draw = Ring_Draw_Data{
			fraction  = rem,
			track_col = sh.theme.tooltip_border_color,
			arc_col   = sh.theme.accent_color,
			thickness = 2.0,
		}
		rb := ui_make_box_s(&sh.ui, "##toast_ring", {.No_Touchy})
		rb.style.size = {ui_px(18.0), ui_px(18.0)}
		rb.custom_draw = ui_ring_custom_draw
		rb.custom_user = &sh.undo_ring_draw
	} else {
		ic := ui_make_box_s(&sh.ui, "##toast_ic", {.No_Touchy})
		ic.icon = .Check; ic.icon_size = 14.0; ic.icon_color = sh.theme.status_green
		ic.style.size = {ui_px(15.0), ui_px(15.0)}
	}

	lbl := ui_make_box_s(&sh.ui, "##toast_lbl", {.Draw_Text, .No_Touchy})
	lbl.text = ui_frame_string(&sh.ui, sh.toast_msg)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	lbl.style.font = {size_dp = 11.5}
	lbl.style.text_color = sh.theme.tooltip_text_color

	if has_undo {
		usig := ui_button(&sh.ui, &sh.theme, "##toast_undo_btn", "撤销 / Undo", .Undo, .Ghost, .Small)
		if usig.clicked {
			emit_transport_msg(sh, proto.build_call_inbox_undo(store, sh.toast_undo_id))
			sh.toast_active = false
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Hit-Testing & Pointer / Keyboard / Text / A11y Dispatch
// ============================================================================

shell_hit_test :: proc(sh: ^Shell, x, y: f32) -> Ui_Hit_Kind {
	return ui_hit_test(&sh.ui, x, y)
}

shell_handle_pointer :: proc(sh: ^Shell, store: ^proto.Stream_Store, a11y_tree: ^a11y.Tree, ev: Pointer_Input) -> bool {
	p := Vec2{ev.x, ev.y}
	now_s := ev.timestamp_s > 0 ? ev.timestamp_s : sh.last_now_s
	if now_s > sh.last_now_s do sh.last_now_s = now_s

	ui_feed_pointer(&sh.ui, ev)

	if sh.menu.open {
		if ev.phase == 0 {
			if menu_pointer_move(&sh.menu, p, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog) {
				sh.effects.dirty = true
			}
			flush_menu_wakeup(sh)
			sh.effects.dirty = true
			return true
		}
		if ev.phase == 1 && ev.button == 1 {
			consumed, action, restore_theme := menu_pointer_click(&sh.menu, p)
			if consumed {
				if len(restore_theme) > 0 do shell_set_theme_by_id(sh, restore_theme)
				execute_menu_action(sh, store, action, now_s)
				sh.ui.mouse_pressed[1] = false
				sh.ui.mouse_down[1] = false
				sh.effects.dirty = true
				return true
			}
		}
	}

	if ev.phase == 1 && ev.button == 2 && !sh.palette.open {
		hovered_session := false
		for row, idx in store.sessions {
			if row.archived do continue
			for _, b in sh.ui.box_cache {
				if b.a11y_id == a11y.NODE_SESSION_BASE + u64(idx) && rect_contains(b.rect, p) {
					menu_open_session_context(&sh.menu, p, sh.win_w, sh.win_h, now_s, row.id, row.pinned, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
					hovered_session = true
					break
				}
			}
			if hovered_session do break
		}
		if !hovered_session {
			menu_open_quick(&sh.menu, p, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, with_search = false)
		}
		sh.effects.dirty = true
		shell_layout_and_build(sh, store, a11y_tree, now_s)
		return true
	}

	prev_hover := sh.ui.hover_key
	shell_layout_and_build(sh, store, a11y_tree, now_s)
	if !ui_key_eq(prev_hover, sh.ui.hover_key) || ev.phase != 0 {
		sh.effects.dirty = true
	}

	return ui_hit_test(&sh.ui, p.x, p.y) != .Drag
}

shell_handle_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, ev: Key_Input) -> bool {
	if ev.phase != 1 do return false
	now_s := sh.last_now_s
	shift := (ev.modifiers & 1) != 0
	ctrl := (ev.modifiers & 2) != 0
	meta := (ev.modifiers & 8) != 0
	primary_mod := ctrl || meta
	is_mac := store.host_ctx.platform == .MacOS

	is_k := (ev.key_code == 0x4B) || (is_mac && ev.key_code == 40)
	is_n := (ev.key_code == 0x4E) || (is_mac && ev.key_code == 45)
	is_b := (ev.key_code == 0x42) || (is_mac && ev.key_code == 11)
	is_j := (ev.key_code == 0x4A) || (is_mac && ev.key_code == 38)
	is_a := (ev.key_code == 0x41) || (is_mac && ev.key_code == 0)
	is_c := (ev.key_code == 0x43) || (is_mac && ev.key_code == 8)
	is_v := (ev.key_code == 0x56) || (is_mac && ev.key_code == 9)
	is_comma := (ev.key_code == 0xBC) || (is_mac && ev.key_code == 43)
	is_enter := (ev.key_code == 0x0D) || (is_mac && (ev.key_code == 36 || ev.key_code == 76))
	is_tab := (ev.key_code == 0x09) || (is_mac && ev.key_code == 48)
	is_esc := (ev.key_code == 0x1B) || (is_mac && ev.key_code == 53)
	is_bs := (ev.key_code == 0x08) || (is_mac && ev.key_code == 51)
	is_del := (ev.key_code == 0x2E) || (is_mac && ev.key_code == 117)
	is_left := (ev.key_code == 0x25) || (is_mac && ev.key_code == 123)
	is_right := (ev.key_code == 0x27) || (is_mac && ev.key_code == 124)
	is_up := (ev.key_code == 0x26) || (is_mac && ev.key_code == 126)
	is_down := (ev.key_code == 0x28) || (is_mac && ev.key_code == 125)
	is_home := (ev.key_code == 0x24) || (is_mac && ev.key_code == 115)
	is_end := (ev.key_code == 0x23) || (is_mac && ev.key_code == 119)
	is_f5 := (ev.key_code == 0x74) || (is_mac && ev.key_code == 96)

	// Focus etiquette: directional / Tab navigation reveals keyboard focus rings
	// (pointer presses suppress them again in `ui_feed_pointer`).
	if is_tab || is_left || is_right || is_up || is_down {
		sh.ui.using_keyboard_navigation = true
	}

	if is_f5 {
		emit_page_msg(sh, proto.build_page_toggle())
		return true
	}

	if primary_mod && is_k {
		restore := menu_close(&sh.menu)
		if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
		dropdown_close(&sh.dropdown)
		ime.composition_destroy(&sh.ime_comp)
		if sh.palette.open {
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
		} else {
			palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
		}
		sh.effects.dirty = true
		return true
	}

	if primary_mod && is_comma {
		store.route_kind = .Settings_Center
		sh.modal_open_time_s = now_s
		sh.effects.dirty = true
		return true
	}

	if primary_mod && is_b && !sh.palette.open {
		sh.rail_collapsed = !sh.rail_collapsed
		sh.effects.dirty = true
		return true
	}

	if primary_mod && is_n && !sh.palette.open {
		create_new_session(sh, store, "")
		sh.effects.dirty = true
		return true
	}

	if is_esc {
		if sh.menu.open {
			restore := menu_close(&sh.menu)
			if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
			sh.effects.dirty = true
			return true
		}
		if sh.dropdown.open {
			dropdown_close(&sh.dropdown)
			sh.effects.dirty = true
			return true
		}
		if sh.palette.open {
			ime.composition_destroy(&sh.ime_comp)
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
			sh.effects.dirty = true
			return true
		}
		if store.route_kind == .Settings_Center || store.route_kind == .Account_Modal {
			store.route_kind = .Coding_Session
			sh.effects.dirty = true
			return true
		}
		if store.transcript_run == .Busy && len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_transcript_stop(store, store.active_session_id))
			sh.effects.dirty = true
			return true
		}
		return false
	}

	if sh.menu.open && sh.menu.show_search {
		if is_bs && len(sh.menu.search_query) > 0 {
			cut := 0
			for _, bi in sh.menu.search_query {
				cut = bi
			}
			next_q := strings.clone(sh.menu.search_query[:cut], context.temp_allocator)
			menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
			sh.effects.dirty = true
			return true
		}
		if is_enter && sh.menu.levels[0].open && sh.menu.levels[0].hovered_idx >= 0 && sh.menu.levels[0].hovered_idx < len(sh.menu.levels[0].items) {
			it := sh.menu.levels[0].items[sh.menu.levels[0].hovered_idx]
			if !it.separator && !it.disabled && it.submenu_id == .None {
				act := it.action
				if len(act.arg_str) > 0 do act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
				_ = menu_close(&sh.menu)
				execute_menu_action(sh, store, act, now_s)
				sh.effects.dirty = true
				return true
			}
		}
	}

	if sh.palette.open {
		if is_up && len(sh.palette.entries) > 0 {
			sh.palette.selected_idx = (sh.palette.selected_idx - 1 + len(sh.palette.entries)) % len(sh.palette.entries)
			preview_palette_selection(sh)
			sh.effects.dirty = true
			return true
		}
		if is_down && len(sh.palette.entries) > 0 {
			sh.palette.selected_idx = (sh.palette.selected_idx + 1) % len(sh.palette.entries)
			preview_palette_selection(sh)
			sh.effects.dirty = true
			return true
		}
		if is_enter || is_tab {
			closed, act := palette_activate_selected(&sh.palette, store, &sh.catalog)
			if closed do execute_menu_action(sh, store, act, now_s)
			sh.effects.dirty = true
			return true
		}
		if is_bs {
			if len(ime.text_buffer_string(&sh.palette.query)) == 0 && len(sh.palette.page_stack) > 0 {
				if palette_pop_page(&sh.palette, store, &sh.catalog) {
					sh.effects.dirty = true
				}
				return true
			}
			if ime.text_buffer_backspace(&sh.palette.query) {
				palette_rebuild_entries(&sh.palette, store, &sh.catalog)
				sh.effects.dirty = true
			}
			return true
		}
		return false
	}

	// Inbox J / K navigation when not typing
	if store.route_kind == .Inbox && !primary_mod {
		if is_j && sh.inbox_selected_idx + 1 < len(store.inbox_waiting) {
			sh.inbox_selected_idx += 1
			sh.effects.dirty = true
			return true
		}
		if is_k && sh.inbox_selected_idx > 0 {
			sh.inbox_selected_idx -= 1
			sh.effects.dirty = true
			return true
		}
	}

	if sh.composer_focused && (store.route_kind == .Coding_Session || store.route_kind == .Start_Project) {
		if primary_mod && is_a {
			ime.text_buffer_select_all(&sh.composer)
			sh.effects.dirty = true
			return true
		}
		if primary_mod && is_c {
			sel := ime.text_buffer_selected_string(&sh.composer)
			if len(sel) == 0 do sel = ime.text_buffer_string(&sh.composer)
			if len(sel) > 0 {
				if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
				sh.effects.clipboard_set = strings.clone(sel)
			}
			return true
		}
		if primary_mod && is_v {
			sh.effects.request_paste = true
			return true
		}
		if is_enter {
			if shift {
				ime.text_buffer_insert(&sh.composer, "\n")
			} else {
				submit_composer(sh, store, now_s)
			}
			sh.effects.dirty = true
			return true
		}
		if is_bs {
			ime.text_buffer_backspace(&sh.composer)
			sh.effects.dirty = true
			return true
		}
		if is_del {
			ime.text_buffer_delete_forward(&sh.composer)
			sh.effects.dirty = true
			return true
		}
		if is_left {
			ime.text_buffer_move_left(&sh.composer, shift)
			sh.effects.dirty = true
			return true
		}
		if is_right {
			ime.text_buffer_move_right(&sh.composer, shift)
			sh.effects.dirty = true
			return true
		}
		if is_home {
			ime.text_buffer_move_home(&sh.composer, shift)
			sh.effects.dirty = true
			return true
		}
		if is_end {
			ime.text_buffer_move_end(&sh.composer, shift)
			sh.effects.dirty = true
			return true
		}
	}

	return false
}

shell_insert_text :: proc(sh: ^Shell, store: ^proto.Stream_Store, utf8_text: string) {
	if len(utf8_text) == 0 do return
	if sh.menu.open && sh.menu.show_search {
		next_q := strings.concatenate({sh.menu.search_query, utf8_text}, context.temp_allocator)
		menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
		sh.effects.dirty = true
		return
	}
	if sh.palette.open {
		ime.text_buffer_insert(&sh.palette.query, utf8_text)
		palette_rebuild_entries(&sh.palette, store, &sh.catalog)
		sh.effects.dirty = true
		return
	}
	if store.route_kind == .Coding_Session || store.route_kind == .Start_Project {
		sh.composer_focused = true
		ime.text_buffer_insert(&sh.composer, utf8_text)
		sh.effects.dirty = true
	}
}

shell_ime_compose :: proc(sh: ^Shell, marked_utf8: string, sel_start, sel_len: i32) {
	ime.composition_set(&sh.ime_comp, marked_utf8, sel_start, sel_len)
	sh.effects.dirty = true
}

shell_ime_commit :: proc(sh: ^Shell, store: ^proto.Stream_Store, committed_utf8: string) {
	if sh.menu.open && sh.menu.show_search {
		ime.composition_destroy(&sh.ime_comp)
		if len(committed_utf8) > 0 {
			next_q := strings.concatenate({sh.menu.search_query, committed_utf8}, context.temp_allocator)
			menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
		}
	} else if sh.palette.open {
		ime.composition_commit(&sh.ime_comp, &sh.palette.query, committed_utf8)
		palette_rebuild_entries(&sh.palette, store, &sh.catalog)
	} else {
		sh.composer_focused = true
		ime.composition_commit(&sh.ime_comp, &sh.composer, committed_utf8)
	}
	sh.effects.dirty = true
}

shell_handle_a11y_action :: proc(sh: ^Shell, store: ^proto.Stream_Store, node_id: u64, action: a11y.Action_Kind) {
	_ = action
	now_s := sh.last_now_s
	switch node_id {
	case a11y.NODE_BTN_CLASSIC, a11y.NODE_BTN_FALLBACK_CLASSIC:
		emit_page_msg(sh, proto.build_page_toggle())
	case a11y.NODE_BTN_THEME:
		shell_apply_theme(sh, theme_catalog_next_core(&sh.catalog, sh.theme.id))
	case a11y.NODE_BTN_QUICK_MENU:
		if sh.menu.open {
			_ = menu_close(&sh.menu)
		} else {
			menu_open_quick(&sh.menu, Vec2{sh.win_w - 260.0, sh.titlebar.height_dp + 4.0}, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
		}
	case a11y.NODE_BTN_SEARCH_TOP, a11y.NODE_BTN_SIDEBAR_SEARCH:
		palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
	case a11y.NODE_BTN_SIDEBAR_INBOX:
		navigate_to_route(sh, store, "/~inbox")
	case a11y.NODE_BTN_NEW_SESSION:
		create_new_session(sh, store, "")
	case a11y.NODE_BTN_TOGGLE_RAIL:
		sh.rail_collapsed = !sh.rail_collapsed
	case a11y.NODE_BTN_BACKDROP:
		cycle_backdrop(sh, store.host_ctx.platform, now_s)
	case a11y.NODE_COMPOSER_INPUT:
		sh.composer_focused = true
	case a11y.NODE_BTN_SEND:
		submit_composer(sh, store, now_s)
	case a11y.NODE_BTN_STOP:
		if len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_transcript_stop(store, store.active_session_id))
		}
	case:
		if node_id >= a11y.NODE_SESSION_BASE && node_id < a11y.NODE_INBOX_APPROVE_BASE {
			idx := int(node_id - a11y.NODE_SESSION_BASE)
			if idx >= 0 && idx < len(store.sessions) {
				select_session_by_id(sh, store, store.sessions[idx].id)
			}
		} else if node_id >= a11y.NODE_INBOX_APPROVE_BASE && node_id < a11y.NODE_INBOX_REJECT_BASE {
			idx := int(node_id - a11y.NODE_INBOX_APPROVE_BASE)
			if idx >= 0 && idx < len(store.inbox_waiting) {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, store.inbox_waiting[idx].id, "approve"))
			}
		} else if node_id >= a11y.NODE_INBOX_REJECT_BASE && node_id < a11y.NODE_MENU_ITEM_BASE {
			idx := int(node_id - a11y.NODE_INBOX_REJECT_BASE)
			if idx >= 0 && idx < len(store.inbox_waiting) {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, store.inbox_waiting[idx].id, "reject"))
			}
		}
	}
	sh.effects.dirty = true
}

// ============================================================================
// Actions & Helpers
// ============================================================================

@(private)
handle_titlebar_action :: proc(sh: ^Shell, store: ^proto.Stream_Store, act: Titlebar_Action, now_s: f64) {
	switch act {
	case .None:
	case .Toggle_Classic:
		emit_page_msg(sh, proto.build_page_toggle())
	case .Cycle_Theme:
		shell_apply_theme(sh, theme_catalog_next_core(&sh.catalog, sh.theme.id))
		shell_show_toast(sh, fmt.tprintf("主题: %s", sh.theme.name), now_s)
	case .Toggle_Quick_Menu:
		if sh.menu.open {
			_ = menu_close(&sh.menu)
		} else {
			anchor := Vec2{sh.win_w - 280.0, sh.titlebar.height_dp + 4.0}
			if !rect_is_empty(sh.titlebar.quick_btn_rect) {
				anchor = Vec2{sh.titlebar.quick_btn_rect.x0, sh.titlebar.quick_btn_rect.y1 + 4.0}
			}
			menu_open_quick(&sh.menu, anchor, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
		}
		sh.effects.dirty = true
	case .Open_Palette:
		ime.composition_destroy(&sh.ime_comp)
		palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
		sh.effects.dirty = true
	case .Toggle_Rail:
		sh.rail_collapsed = !sh.rail_collapsed
		sh.effects.dirty = true
	case .Open_Account:
		store.route_kind = .Account_Modal
		sh.modal_open_time_s = now_s
		sh.effects.dirty = true
	case .Open_Plugins:
		store.route_kind = .Plugins_Page
		sh.effects.dirty = true
	case .Go_Home:
		store.route_kind = .Home_Launcher
		sh.effects.dirty = true
	}
}

@(private)
execute_menu_action :: proc(sh: ^Shell, store: ^proto.Stream_Store, act: Menu_Action, now_s: f64) {
	switch act.kind {
	case .None:
	case .Toggle_Classic:
		emit_page_msg(sh, proto.build_page_toggle())
	case .New_Session:
		create_new_session(sh, store, "")
	case .Open_Command_Palette:
		ime.composition_destroy(&sh.ime_comp)
		palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
	case .Open_Inbox:
		navigate_to_route(sh, store, "/~inbox")
	case .Open_Home:
		store.route_kind = .Home_Launcher
	case .Open_Start:
		store.route_kind = .Start_Project
	case .Open_Settings:
		store.route_kind = .Settings_Center
		sh.modal_open_time_s = now_s
	case .Open_Account:
		store.route_kind = .Account_Modal
		sh.modal_open_time_s = now_s
	case .Open_Plugins:
		store.route_kind = .Plugins_Page
	case .Toggle_Rail:
		sh.rail_collapsed = !sh.rail_collapsed
	case .Toggle_Things:
		sh.show_things = !sh.show_things
	case .Set_Theme:
		if shell_set_theme_by_id(sh, act.arg_str) {
			shell_show_toast(sh, fmt.tprintf("已切换主题: %s", sh.theme.name), now_s)
		}
	case .Set_Backdrop:
		sh.backdrop = act.backdrop
		emit_page_msg(sh, proto.build_page_backdrop(act.backdrop))
		shell_show_toast(sh, fmt.tprintf("背板材质: %s", proto.backdrop_to_string(act.backdrop)), now_s)
	case .Set_Model:
		if len(act.arg_str) > 0 {
			sh.selected_model = act.arg_str
			shell_show_toast(sh, fmt.tprintf("模型: %s", act.arg_str), now_s)
		}
	case .Set_Thinking:
		if len(act.arg_str) > 0 {
			sh.selected_thinking = act.arg_str
			shell_show_toast(sh, fmt.tprintf("Thinking: %s", act.arg_str), now_s)
		}
	case .Set_Send_Mode:
		if len(act.arg_str) > 0 {
			sh.send_mode = act.arg_str
		}
	case .Open_Pane_View:
		store.route_kind = .Coding_Session
		panes_open_tab(&sh.panes, act.pane)
	case .Split_Pane_Right:
		store.route_kind = .Coding_Session
		panes_split_right(&sh.panes, .Session_Info)
	case .Toggle_Zoom_Pane:
		panes_toggle_zoom(&sh.panes)
	case .Pin_Session:
		emit_transport_msg(sh, proto.build_call_sessions_pin(store, act.arg_str, act.arg_bool))
	case .Archive_Session:
		emit_transport_msg(sh, proto.build_call_sessions_archive(store, act.arg_str, act.arg_bool))
	case .Navigate_Route:
		navigate_to_route(sh, store, act.arg_str)
	case .Select_Session:
		select_session_by_id(sh, store, act.arg_str)
	}
}

@(private)
preview_palette_selection :: proc(sh: ^Shell) {
	if sh.palette.selected_idx < 0 || sh.palette.selected_idx >= len(sh.palette.entries) do return
	act := sh.palette.entries[sh.palette.selected_idx].action
	if act.kind == .Set_Theme {
		if shell_set_theme_by_id(sh, act.arg_str) {
			sh.palette.previewing_theme = true
		}
	} else if sh.palette.previewing_theme && len(sh.palette.saved_theme_id) > 0 {
		shell_set_theme_by_id(sh, sh.palette.saved_theme_id)
		sh.palette.previewing_theme = false
	}
}

@(private)
select_session_by_id :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string) {
	if len(session_id) == 0 do return
	ws := len(store.root_workspace) > 0 ? store.root_workspace : "root"
	entry := fmt.tprintf("/w/%s/%s", ws, session_id)
	store.route_kind = .Coding_Session
	emit_page_msg(sh, proto.build_page_navigate(entry))

	if len(store.sub_transcript_id) > 0 {
		emit_transport_msg(sh, proto.build_unsub(store.sub_transcript_id))
	}
	conv := ""
	for row in store.sessions {
		if row.id == session_id {
			conv = row.main_conversation
			break
		}
	}
	emit_transport_msg(sh, proto.build_sub_transcript(store, session_id, conv))
}

@(private)
navigate_to_route :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: string) {
	store.route_kind = proto.classify_route(entry)
	emit_page_msg(sh, proto.build_page_navigate(entry))
}

@(private)
create_new_session :: proc(sh: ^Shell, store: ^proto.Stream_Store, initial_text: string) {
	emit_transport_msg(sh, proto.build_call_sessions_create(store, "", "", initial_text))
}

submit_composer :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	txt := strings.trim_space(ime.text_buffer_string(&sh.composer))
	if len(txt) == 0 do return
	owned := strings.clone(txt, context.temp_allocator)
	ime.text_buffer_clear(&sh.composer)
	ime.composition_destroy(&sh.ime_comp)

	if len(store.active_session_id) > 0 && store.route_kind == .Coding_Session {
		emit_transport_msg(sh, proto.build_call_transcript_send(store, store.active_session_id, owned))
	} else {
		create_new_session(sh, store, owned)
		shell_show_toast(sh, "正在创建会话…", now_s)
	}
}

@(private)
cycle_backdrop :: proc(sh: ^Shell, platform: proto.Platform_Kind, now_s: f64) {
	// Skip non-native backdrop kinds on each platform (`W-NEW-05`)
	if platform == .MacOS {
		switch sh.backdrop {
		case .Vibrancy: sh.backdrop = .Acrylic
		case .Acrylic:  sh.backdrop = .None
		case .None, .Mica: sh.backdrop = .Vibrancy
		}
	} else if platform == .Windows {
		switch sh.backdrop {
		case .Mica:     sh.backdrop = .Acrylic
		case .Acrylic:  sh.backdrop = .None
		case .None, .Vibrancy: sh.backdrop = .Mica
		}
	} else {
		switch sh.backdrop {
		case .Mica:     sh.backdrop = .Acrylic
		case .Acrylic:  sh.backdrop = .Vibrancy
		case .Vibrancy: sh.backdrop = .None
		case .None:     sh.backdrop = .Mica
		}
	}
	emit_page_msg(sh, proto.build_page_backdrop(sh.backdrop))
	shell_show_toast(sh, fmt.tprintf("背板材质: %s", proto.backdrop_to_string(sh.backdrop)), now_s)
}

@(private)
flush_menu_wakeup :: proc(sh: ^Shell) {
	if sh.menu.pending_wakeup_ms > 0 {
		ms := sh.menu.pending_wakeup_ms
		sh.menu.pending_wakeup_ms = 0
		emit_page_msg(sh, proto.build_page_wakeup(ms))
	}
}

emit_page_msg :: proc(sh: ^Shell, json_msg: string) {
	append(&sh.effects.page_messages, json_msg)
}

emit_transport_msg :: proc(sh: ^Shell, json_msg: string) {
	append(&sh.effects.transport_messages, json_msg)
}

@(private)
get_active_session_title :: proc(store: ^proto.Stream_Store) -> string {
	for row in store.sessions {
		if row.id == store.active_session_id {
			return len(row.title) > 0 ? row.title : row.id
		}
	}
	return ""
}
