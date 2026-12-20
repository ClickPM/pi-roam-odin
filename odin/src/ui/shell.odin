package pi_odin_ui

import "core:fmt"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Phase 1 Glass-Odin Native Shell UI (`docs/design/prototype/index.html` Board 1 fidelity).
// Built 100% on the retained-key immediate-mode `UI_Box` + 5-pass Flex Layout + Z-Layer Bucket engine:
// - L1 `50%` translucent shell (Titlebar + resizable/collapsible `240dp` Rail + `6dp` breathing gaps)
// - L2 solid `6dp` rounded Content Reading Pod (live streaming `transcript.entries`, Composer + IME, Inbox, Fallback)
// - L3 Frosted Glass Overlays (`⌘K` Command Palette `layer 1002`, Multi-level `+` Menu `layer 1008`, Toast `layer 1009`)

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
	// Retained-key immediate-mode UI engine
	ui:                UI_Context,
	catalog:           Theme_Catalog,
	theme:             Theme,
	backdrop:          proto.Backdrop_Kind,

	win_w:             f32,
	win_h:             f32,
	dpi_scale:         f32,
	last_now_s:        f64,

	rail_width:        f32,
	rail_collapsed:    bool,

	titlebar:          Titlebar_State,
	titlebar_rects:    [dynamic]Rect,
	menu:              Menu_State,
	palette:           Command_Palette,

	composer:          ime.Text_Buffer,
	ime_comp:          ime.Composition,
	composer_focused:  bool,
	composer_draw:     Text_Input_Draw_Data,
	live_caret:        ime.Caret_Rect,
	last_caret:        ime.Caret_Rect,
	last_cursor:       Ui_Cursor_Kind,
	composer_text_rect: Rect,

	// Toast feedback (`layer 1009`, `150ms` reveal, auto-dismiss after 2.6s)
	toast_msg:         string,
	toast_start_s:     f64,
	toast_active:      bool,

	draw_list:         Draw_List,
	effects:           Shell_Effects,

	measure_fn:        Text_Measure_Proc,
	measure_ud:        rawptr,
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
}

shell_destroy :: proc(sh: ^Shell) {
	ui_ctx_destroy(&sh.ui)
	theme_catalog_destroy(&sh.catalog)
	titlebar_destroy(&sh.titlebar)
	delete(sh.titlebar_rects)
	menu_destroy(&sh.menu)
	palette_destroy(&sh.palette)
	ime.text_buffer_destroy(&sh.composer)
	ime.composition_destroy(&sh.ime_comp)
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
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

shell_set_theme_by_id :: proc(sh: ^Shell, id: string) -> bool {
	if t, ok := theme_catalog_find(&sh.catalog, id); ok {
		sh.theme = t
		sh.effects.dirty = true
		return true
	}
	return false
}

shell_sync_appearance :: proc(sh: ^Shell, dark: bool) {
	prefer_merino := strings.has_prefix(sh.theme.id, "merino_")
	sh.theme = theme_catalog_get_for_appearance(&sh.catalog, dark, prefer_merino)
	sh.effects.dirty = true
}

shell_show_toast :: proc(sh: ^Shell, msg: string, now_s: f64) {
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	sh.toast_msg = strings.clone(msg)
	sh.toast_start_s = now_s
	sh.toast_active = true
	sh.effects.dirty = true
}

// Returns `true` ONLY when an active animation needs the next vsync frame!
shell_needs_next_frame :: proc(sh: ^Shell, now_s: f64) -> bool {
	if sh.ui.animating do return true
	if menu_is_animating(&sh.menu, now_s) do return true
	if palette_is_animating(&sh.palette, now_s) do return true
	if sh.toast_active {
		elapsed := now_s - sh.toast_start_s
		if elapsed < TOAST_REVEAL_DURATION_S {
			return true
		}
		if elapsed >= 2.6 {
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

	// Re-evaluate safe-triangle timer if hardware wakeup just fired
	if menu_tick(&sh.menu, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog) {
		sh.effects.dirty = true
	}
	flush_menu_wakeup(sh)

	// Begin retained-key immediate-mode UI frame
	ui_begin_frame(&sh.ui, sh.win_w, sh.win_h, sh.dpi_scale, now_s)
	sh.ui.root.aria.label = len(store.pi_name) > 0 ? sh.ui.root.aria.label : "Pi Roam Remastered"
	if len(store.pi_name) > 0 {
		sh.ui.root.aria.label = ui_frame_string(&sh.ui, store.pi_name)
	}
	sh.live_caret = sh.last_caret

	// 1. Left L1 Translucent Sidebar Rail (resizable & collapsible)
	build_sidebar_rail(sh, store, now_s)

	// 2. Right Main Column (`Grow`, `.Y`): L1 Titlebar + L2 Solid `6dp` Reading Pod
	main_col := ui_make_box_s(&sh.ui, "##main_col", {})
	main_col.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	main_col.style.direction = .Y
	ui_push_parent(&sh.ui, main_col)

	active_title := get_active_session_title(store)
	tab_title := active_title
	tab_icon := Icon_Kind.Message_Square
	switch store.route_kind {
	case .Inbox:
		tab_title = "收件箱 · Inbox"
		tab_icon = .Inbox
	case .Fallback_Classic:
		tab_title = "经典模式视图"
		tab_icon = .Layers
	case .Coding_Session:
	}
	tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, store.host_ctx, store.areas, tab_title, tab_icon, store.pi_name, sh.rail_collapsed, sh.menu.open)
	handle_titlebar_action(sh, store, tb_act, now_s)

	// L2 Content Area with exact `6dp` L1 breathing gap on right & bottom (`docs/design-system.md` §1)
	content_wrap := ui_make_box_s(&sh.ui, "##content_wrap", {})
	content_wrap.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	content_wrap.style.padding = {0.0, 0.0, PANE_MARGIN_DP, PANE_MARGIN_DP}
	content_wrap.style.direction = .X
	ui_push_parent(&sh.ui, content_wrap)

	// L2 Solid `6dp` Rounded Content Reading Pod (`100%` opaque `theme.background` + `1px` inset hairline border)
	// Top-left radius is `0dp` so the active titlebar tab fuses seamlessly into the solid L2 reading pod.
	pod := ui_make_box_s(&sh.ui, "##content_pod", {.Clip, .Draw_Background, .Draw_Border})
	pod.role = .Group
	pod.aria.label = "Workspace Content"
	pod.a11y_id = a11y.NODE_CONTENT_POD
	pod.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	pod.style.direction = .Y
	pod.style.background_color = sh.theme.background
	pod.style.border_color = sh.theme.hairline_color
	pod.style.border_width = 1.0
	pod.style.border_radius = {0.0, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	ui_push_parent(&sh.ui, pod)

	switch store.route_kind {
	case .Fallback_Classic:
		build_fallback_view(sh, store)
	case .Inbox:
		build_inbox_view(sh, store, now_s)
	case .Coding_Session:
		build_coding_view(sh, store, active_title, now_s)
	}

	ui_pop_parent(&sh.ui) // pod
	ui_pop_parent(&sh.ui) // content_wrap
	ui_pop_parent(&sh.ui) // main_col

	// 3. L3 Frosted Glass Overlays (rendered in strict `layer_index` Z-buckets)
	if sh.palette.open {
		activated, pact, hov_changed, dismissed := palette_build_ui(&sh.palette, &sh.ui, &sh.theme, &sh.ime_comp, &sh.live_caret)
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

	if sh.menu.open {
		menu_build_ui(&sh.menu, &sh.ui, &sh.theme)
	}

	// Toast Notification (`layer = 1009`, bottom-center `24dp`, `150ms` reveal)
	if sh.toast_active && len(sh.toast_msg) > 0 {
		elapsed := now_s - sh.toast_start_s
		if elapsed < 2.6 {
			build_toast_overlay(sh)
		} else {
			sh.toast_active = false
		}
	}

	// 4. Run 5-Pass Flex Layout Solver on the live `UI_Box` tree
	ui_layout(&sh.ui)

	// 5. Reset Draw_List with L1 premultiplied translucent clear (`theme.background * 0.50`, or `1.0` when backdrop == .None)
	l1_alpha: f32 = sh.backdrop == .None ? 1.0 : sh.theme.background_opacity
	draw_list_reset(&sh.draw_list, sh.win_w, sh.win_h, sh.dpi_scale, color_with_alpha(sh.theme.background, l1_alpha))

	// 6. Emit Z-ordered layer buckets (`0 -> 1002 -> 1005 -> 1007 -> 1008 -> 1009`) with `.Capture -> Scrim/Shadow -> .Draw`!
	ui_emit_draw_list(&sh.ui, &sh.draw_list, &sh.theme)

	// 7. Extract `.Titlebar_Control` rects automatically & notify host if changed
	ui_collect_titlebar_rects(&sh.ui, &sh.titlebar_rects)
	if titlebar_sync_reported_rects(&sh.titlebar, sh.titlebar_rects[:]) {
		sh.effects.titlebar_changed = true
	}

	// 8. Report IME caret rect if moved
	if ime.caret_rect_changed(sh.live_caret, sh.last_caret) {
		sh.last_caret = sh.live_caret
		sh.effects.caret_changed = true
		sh.effects.caret_rect = sh.live_caret
	}

	// 9. Report platform cursor changes
	if sh.ui.desired_cursor != sh.last_cursor {
		sh.last_cursor = sh.ui.desired_cursor
		sh.effects.cursor_changed = true
		sh.effects.cursor = sh.ui.desired_cursor
	}

	// 10. Export Accessibility Tree automatically from the live `UI_Box` tree!
	if a11y_tree != nil {
		if ui_export_a11y_tree(&sh.ui, a11y_tree) {
			sh.effects.a11y_changed = true
		}
	}

	// 11. Finalize retained frame (prunes unmounted boxes, clears edge triggers)
	ui_end_frame(&sh.ui)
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

	// Feed pointer event to retained UI_Context
	ui_feed_pointer(&sh.ui, ev)

	// Handle L3 cascading menu pointer tracking (safe triangle & click) before normal widgets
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
			consumed, action := menu_pointer_click(&sh.menu, p)
			if consumed {
				execute_menu_action(sh, store, action, now_s)
				// Clear press so underlying button doesn't also fire
				sh.ui.mouse_pressed[1] = false
				sh.ui.mouse_down[1] = false
				sh.effects.dirty = true
				return true
			}
		}
	}

	// Right-click on empty area opens Quick Menu immediately (session rows override via right_clicked)
	if ev.phase == 1 && ev.button == 2 && !sh.palette.open {
		// Check if hovering a session row first (handled via `sig.right_clicked` or open directly)
		hovered_session := false
		for row, idx in store.sessions {
			if row.archived do continue
			k := ui_key_from_string(sh.ui.root != nil ? sh.ui.root.key : ui_key_null(), fmt.tprintf("##sess_row_%s_%d", row.id, idx))
			_ = k
			// Geometric check across cached boxes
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
			menu_open_quick(&sh.menu, p, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
		}
		sh.effects.dirty = true
		shell_layout_and_build(sh, store, a11y_tree, now_s)
		return true
	}

	// Run immediate UI frame so button clicks, rail drags, and scroll deltas execute synchronously!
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
	is_a := (ev.key_code == 0x41) || (is_mac && ev.key_code == 0)
	is_c := (ev.key_code == 0x43) || (is_mac && ev.key_code == 8)
	is_v := (ev.key_code == 0x56) || (is_mac && ev.key_code == 9)
	is_enter := (ev.key_code == 0x0D) || (is_mac && (ev.key_code == 36 || ev.key_code == 76))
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

	if is_f5 {
		emit_page_msg(sh, proto.build_page_toggle())
		return true
	}

	if primary_mod && is_k {
		menu_close(&sh.menu)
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

	if primary_mod && is_n && !sh.palette.open {
		create_new_session(sh, store, "")
		sh.effects.dirty = true
		return true
	}

	if is_esc {
		if sh.menu.open {
			menu_close(&sh.menu)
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
		if store.transcript_run == .Busy && len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_transcript_stop(store, store.active_session_id))
			sh.effects.dirty = true
			return true
		}
		return false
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
		if is_enter {
			act := palette_activate_selected(&sh.palette)
			execute_menu_action(sh, store, act, now_s)
			sh.effects.dirty = true
			return true
		}
		if is_bs {
			if ime.text_buffer_backspace(&sh.palette.query) {
				palette_rebuild_entries(&sh.palette, store, &sh.catalog)
				sh.effects.dirty = true
			}
			return true
		}
		return false
	}

	if sh.composer_focused && store.route_kind == .Coding_Session {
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
	if sh.palette.open {
		ime.text_buffer_insert(&sh.palette.query, utf8_text)
		palette_rebuild_entries(&sh.palette, store, &sh.catalog)
		sh.effects.dirty = true
		return
	}
	if store.route_kind == .Coding_Session {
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
	if sh.palette.open {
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
		sh.theme = theme_catalog_next_core(&sh.catalog, sh.theme.id)
	case a11y.NODE_BTN_QUICK_MENU:
		if sh.menu.open {
			menu_close(&sh.menu)
		} else {
			menu_open_quick(&sh.menu, Vec2{sh.win_w - 240.0, sh.titlebar.height_dp + 4.0}, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog)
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
		cycle_backdrop(sh, now_s)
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
// UI_Box Builders for Sidebar Rail, Coding Pod, Inbox, Fallback & Toast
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

	// Rail Top (`38dp` titlebar row inside Rail, respects macOS left traffic-light inset)
	rtop := ui_make_box_s(&sh.ui, "##rail_top", {.Titlebar_Drag})
	rtop.style.size = {ui_pct(1.0, 0.0), ui_px(tb_h, 1.0)}
	rtop.style.direction = .X
	rtop.style.align = {.Start, .Center}
	rtop.style.padding = {mini ? 8.0 : left_safe, 0, 8.0, 0}
	rtop.style.gap = 6.0
	ui_push_parent(&sh.ui, rtop)

	if !mini {
		brand := ui_make_box_s(&sh.ui, "##rail_brand", {.Draw_Text, .Text_Truncate, .Titlebar_Drag})
		brand.text = len(store.pi_name) > 0 ? ui_frame_string(&sh.ui, store.pi_name) : "Pi Roam"
		brand.style.size = {ui_grow(1.0, 0.0), ui_px(24.0, 1.0)}
		brand.style.font = {size_dp = 12.0, weight = 600}
		brand.style.text_color = sh.theme.text_color
		brand.style.text_align = .Center_Left
		if store.host_ctx.platform == .MacOS {
			// `rtop` already indents by `left_safe` (`78dp`), keeping brand cleanly right of traffic lights.
			brand.text = "Pi Roam"
			brand.style.text_color = sh.theme.text_muted_color
		}
	}
	ui_pop_parent(&sh.ui) // rtop

	// Rail Quick Tool Row: Search (`⌘K`) + Inbox (with `6dp` accent unread badge)
	if !mini {
		qrow := ui_make_box_s(&sh.ui, "##rail_quick_row", {})
		qrow.style.size = {ui_pct(1.0, 0.0), ui_px(34.0, 1.0)}
		qrow.style.direction = .X
		qrow.style.align = {.Start, .Center}
		qrow.style.padding = {8.0, 2.0, 8.0, 4.0}
		qrow.style.gap = 6.0
		ui_push_parent(&sh.ui, qrow)

		// Search (`⌘K`) flexible pill button
		sbtn := ui_make_box_s(&sh.ui, "##rail_search_btn", {.Clickable, .Hoverable, .Draw_Background})
		sbtn.role = .Button
		sbtn.aria.label = "Search Commands (Cmd+K)"
		sbtn.a11y_id = a11y.NODE_BTN_SIDEBAR_SEARCH
		sbtn.style.size = {ui_grow(1.0, 0.0), ui_px(28.0, 1.0)}
		sbtn.style.direction = .X
		sbtn.style.align = {.Start, .Center}
		sbtn.style.padding = {8.0, 0, 6.0, 0}
		sbtn.style.gap = 6.0
		sbtn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		sbtn.style.cursor = .Pointer
		ssig := ui_signal_from_box(&sh.ui, sbtn)
		sbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, ssig.pressed ? 0.16 : (ssig.hovered ? 0.12 : 0.06))
		if ssig.clicked {
			ime.composition_destroy(&sh.ime_comp)
			palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog)
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, sbtn)
		sic := ui_make_box_s(&sh.ui, "##rail_sic", {.No_Touchy})
		sic.icon = .Search
		sic.icon_size = 13.0
		sic.icon_color = ssig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
		sic.style.size = {ui_px(14.0), ui_px(14.0)}
		slbl := ui_make_box_s(&sh.ui, "##rail_slbl", {.Draw_Text, .No_Touchy})
		slbl.text = "搜索"
		slbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		slbl.style.font = {size_dp = 11.0}
		slbl.style.text_color = ssig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
		_ = ui_kbd_chip(&sh.ui, &sh.theme, "##rail_skbd", "⌘K")
		ui_pop_parent(&sh.ui) // sbtn

		// Inbox icon button with `6dp` accent unread badge
		isig := ui_icon_button(
			&sh.ui,
			&sh.theme,
			"##rail_inbox_btn",
			.Inbox,
			fmt.tprintf("Inbox (%d unread)", store.inbox_unread_count),
			28.0,
			store.route_kind == .Inbox,
			store.inbox_unread_count > 0,
			{},
			a11y.NODE_BTN_SIDEBAR_INBOX,
		)
		if isig.clicked {
			navigate_to_route(sh, store, "/~inbox")
			sh.effects.dirty = true
		}

		ui_pop_parent(&sh.ui) // qrow

		// `+ New` action row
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
		nrow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, nsig.pressed ? 0.16 : (nsig.hovered ? 0.09 : 0.0))
		if nsig.clicked {
			create_new_session(sh, store, "")
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, nrow)
		nic := ui_make_box_s(&sh.ui, "##rail_nic", {.No_Touchy})
		nic.icon = .Plus
		nic.icon_size = 14.0
		nic.icon_color = nsig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
		nic.style.size = {ui_px(15.0), ui_px(15.0)}
		nlbl := ui_make_box_s(&sh.ui, "##rail_nlbl", {.Draw_Text, .No_Touchy})
		nlbl.text = "新建会话 / New"
		nlbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		nlbl.style.font = {size_dp = 11.5}
		nlbl.style.text_color = nsig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
		ui_pop_parent(&sh.ui) // nrow
		ui_pop_parent(&sh.ui) // new_wrap

		// Scrollable Session List (Pinned + Active Projects/Sessions)
		slist := ui_scroll_begin(&sh.ui, "##rail_sessions_scroll", {8.0, 4.0, 8.0, 6.0}, 2.0)
		slist.role = .Listbox
		slist.aria.label = "Sessions"
		slist.a11y_id = a11y.NODE_SESSION_LIST

		has_pinned := false
		for row in store.sessions {
			if row.pinned && !row.archived {
				has_pinned = true
				break
			}
		}
		if has_pinned {
			_ = ui_section_heading(&sh.ui, &sh.theme, "##sec_pinned", "PINNED · 置顶")
			for row, idx in store.sessions {
				if !row.pinned || row.archived do continue
				is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
				rsig := ui_session_row(&sh.ui, &sh.theme, row, idx, is_act, a11y.NODE_SESSION_BASE + u64(idx))
				if rsig.clicked {
					select_session_by_id(sh, store, row.id)
					sh.effects.dirty = true
				}
			}
		}

		_ = ui_section_heading(&sh.ui, &sh.theme, "##sec_sessions", "SESSIONS · 会话")
		if len(store.sessions) == 0 {
			empty := ui_make_box_s(&sh.ui, "##rail_empty_msg", {.Draw_Text, .No_Touchy})
			empty.text = store.connected ? "暂无会话 · 点击 + 新建" : "等待数据流连接…"
			empty.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
			empty.style.padding = {10.0, 4.0, 8.0, 4.0}
			empty.style.font = {size_dp = 11.0}
			empty.style.text_color = color_with_alpha(sh.theme.text_muted_color, 0.68)
		} else {
			for row, idx in store.sessions {
				if row.pinned || row.archived do continue
				is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
				rsig := ui_session_row(&sh.ui, &sh.theme, row, idx, is_act, a11y.NODE_SESSION_BASE + u64(idx))
				if rsig.clicked {
					select_session_by_id(sh, store, row.id)
					sh.effects.dirty = true
				}
			}
		}
		ui_scroll_end(&sh.ui)
	} else {
		// Mini collapsed rail icon stack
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
		if s3.clicked do create_new_session(sh, store, "")
		ui_pop_parent(&sh.ui)
	}

	// Rail Footer Bar (`42dp`): Collapse toggle + Live stream status + Backdrop material button
	rfoot := ui_make_box_s(&sh.ui, "##rail_foot", {})
	rfoot.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	rfoot.style.direction = .X
	rfoot.style.align = {mini ? .Center : .Start, .Center}
	rfoot.style.padding = {8.0, 4.0, 8.0, 6.0}
	rfoot.style.gap = 6.0
	ui_push_parent(&sh.ui, rfoot)

	rt_sig := ui_icon_button(&sh.ui, &sh.theme, "##rail_collapse_btn", .Panel_Left, mini ? "Expand Sidebar" : "Collapse Sidebar", 28.0, false, false, {}, a11y.NODE_BTN_TOGGLE_RAIL)
	if rt_sig.clicked {
		sh.rail_collapsed = !sh.rail_collapsed
		sh.effects.dirty = true
	}

	if !mini {
		// Stream connection dot & status label
		sdot := ui_make_box_s(&sh.ui, "##rail_sdot", {.Draw_Background, .No_Touchy})
		sdot.style.size = {ui_px(6.0), ui_px(6.0)}
		sdot.style.border_radius = {3.0, 3.0, 3.0, 3.0}
		sdot.style.background_color = store.hello_valid ? sh.theme.status_green : (store.connected ? sh.theme.status_yellow : color_with_alpha(sh.theme.text_muted_color, 0.45))

		stxt := ui_make_box_s(&sh.ui, "##rail_stxt", {.Draw_Text, .No_Touchy})
		stxt.text = store.hello_valid ? "已连接" : (store.connected ? "握手中" : "离线")
		stxt.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		stxt.style.font = {size_dp = 10.0}
		stxt.style.text_color = sh.theme.text_muted_color

		bd_lbl := strings.to_upper(proto.backdrop_to_string(sh.backdrop), context.temp_allocator)
		bsig := ui_button(&sh.ui, &sh.theme, "##rail_backdrop_btn", bd_lbl, .None, .Secondary, .Small, false, {}, a11y.NODE_BTN_BACKDROP)
		if bsig.clicked {
			cycle_backdrop(sh, now_s)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // rfoot

	// Right-edge interactive resize grip (`8dp` hit zone, `Resize_EW` cursor) when expanded
	if !mini {
		grip := ui_make_box_s(&sh.ui, "##rail_resize_grip", {.Float_X, .Float_Y, .Draggable, .Hoverable, .Draw_Background})
		grip.float_pos = {rail_w - 4.0, tb_h}
		grip.style.size = {ui_px(6.0), ui_px(max(40.0, sh.win_h - tb_h - 6.0))}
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

@(private)
build_coding_view :: proc(sh: ^Shell, store: ^proto.Stream_Store, active_title: string, now_s: f64) {
	// 1. Pod Header (`36dp`, `1px` bottom hairline)
	ph := ui_make_box_s(&sh.ui, "##pod_header", {})
	ph.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	ph.style.direction = .X
	ph.style.align = {.Start, .Center}
	ph.style.padding = {14.0, 0, 12.0, 0}
	ph.style.gap = 8.0
	ui_push_parent(&sh.ui, ph)

	pt := ui_make_box_s(&sh.ui, "##pod_title", {.Draw_Text, .Text_Truncate, .No_Touchy})
	pt.text = ui_frame_string(&sh.ui, len(active_title) > 0 ? active_title : "新对话 / Coding Session")
	pt.style.size = {ui_grow(1.0, 0.0), ui_px(24.0)}
	pt.style.font = {size_dp = 12.0, weight = 600}
	pt.style.text_color = sh.theme.text_color

	tone := Pill_Tone.Neutral
	switch store.transcript_run {
	case .Busy:    tone = .Accent
	case .Failed:  tone = .Red
	case .Stopped: tone = .Yellow
	case .Idle:    tone = store.hello_valid ? .Green : .Neutral
	}
	_ = ui_pill_badge(&sh.ui, &sh.theme, "##pod_run_badge", proto.run_state_to_string(store.transcript_run), tone)
	ui_pop_parent(&sh.ui) // ph

	_ = ui_divider(&sh.ui, &sh.theme, "##pod_hdr_div", true, true)

	// 2. Scrollable Transcript Stream (`Grow`, `Scroll_Y`, centered `max 760dp` column)
	_ = ui_scroll_begin(&sh.ui, "##transcript_scroll", {22.0, 16.0, 22.0, 12.0}, 12.0)

	col := ui_make_box_s(&sh.ui, "##transcript_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {760.0, 0}
	col.style.align_self = {.Center, .None}
	col.style.direction = .Y
	col.style.gap = 12.0
	ui_push_parent(&sh.ui, col)

	if len(store.transcript_entries) == 0 {
		// Clean Board 1 / Start hero state
		hero_box := ui_make_box_s(&sh.ui, "##start_hero", {})
		hero_box.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		hero_box.style.direction = .Y
		hero_box.style.align = {.Center, .Start}
		hero_box.style.padding = {16.0, 52.0, 16.0, 24.0}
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

		if len(store.fallback_reason) > 0 {
			hw := ui_make_box_s(&sh.ui, "##hero_warn", {.Draw_Text, .No_Touchy})
			hw.text = ui_frame_string(&sh.ui, fmt.tprintf("协议告警: %s", store.fallback_reason))
			hw.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
			hw.style.font = {size_dp = 11.0}
			hw.style.text_color = sh.theme.status_red
			hw.style.text_align = .Center
		}
		ui_pop_parent(&sh.ui) // hero_box
	} else {
		for entry, idx in store.transcript_entries {
			build_transcript_entry_box(sh, entry, idx)
		}
	}

	ui_pop_parent(&sh.ui) // col
	ui_scroll_end(&sh.ui)

	// 3. Bottom Composer Dock (`8dp` rounded card, `1px divider_color` -> `1px outline_color` on focus)
	dock := ui_make_box_s(&sh.ui, "##composer_dock", {})
	dock.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	dock.style.padding = {16.0, 4.0, 16.0, 12.0}
	dock.style.direction = .Y
	dock.style.align = {.Center, .Start}
	ui_push_parent(&sh.ui, dock)

	comp_card := ui_make_box_s(&sh.ui, "##composer_card", {.Clickable, .Draw_Background, .Draw_Border})
	comp_card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	comp_card.style.max_size = {760.0, 0}
	comp_card.style.direction = .Y
	comp_card.style.padding = {12.0, 10.0, 10.0, 8.0}
	comp_card.style.gap = 8.0
	comp_card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	comp_card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.05)
	comp_card.style.border_color = sh.composer_focused ? sh.theme.outline_color : sh.theme.divider_color
	comp_card.style.border_width = 1.0
	csig := ui_signal_from_box(&sh.ui, comp_card)
	if csig.pressed {
		sh.composer_focused = true
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, comp_card)

	// Editable Composer text area with IME pre-edit & live caret reporting
	ed := ui_make_box_s(&sh.ui, "##composer_input", {.Text_Input, .Clickable, .Focusable, .Clip})
	ed.role = .Textbox
	ed.aria.label = "Message Composer"
	ed.aria.value_text = ui_frame_string(&sh.ui, ime.text_buffer_string(&sh.composer))
	ed.a11y_id = a11y.NODE_COMPOSER_INPUT
	ed.style.size = {ui_pct(1.0, 0.0), ui_px(34.0, 1.0)}
	ed.style.padding = {2.0, 4.0, 2.0, 4.0}
	ed.style.cursor = .IBeam
	esig := ui_signal_from_box(&sh.ui, ed)
	if esig.pressed {
		sh.composer_focused = true
	}
	if sh.composer_focused && !sh.palette.open {
		sh.ui.focus_key = ed.key
	}
	sh.composer_draw = Text_Input_Draw_Data{
		buf         = &sh.composer,
		comp        = sh.palette.open ? nil : &sh.ime_comp,
		theme       = &sh.theme,
		placeholder = "输入消息发送给智能体… (Enter 发送 · Shift+Enter 换行 · ⌘K 命令面板)",
		font_size   = 12.5,
		focused     = sh.composer_focused && !sh.palette.open,
		caret_out   = sh.palette.open ? nil : &sh.live_caret,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &sh.composer_draw
	sh.composer_text_rect = ed.rect

	// Composer Bottom Action Bar
	cbar := ui_make_box_s(&sh.ui, "##composer_bar", {})
	cbar.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
	cbar.style.direction = .X
	cbar.style.align = {.Start, .Center}
	cbar.style.gap = 8.0
	ui_push_parent(&sh.ui, cbar)

	hint := ui_make_box_s(&sh.ui, "##composer_hint", {.Draw_Text, .No_Touchy})
	hint.text = "Enter 发送 · Shift+Enter 换行"
	hint.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
	hint.style.font = {size_dp = 10.0}
	hint.style.text_color = color_with_alpha(sh.theme.text_muted_color, 0.72)

	is_busy := store.transcript_run == .Busy
	if is_busy {
		stop_sig := ui_button(&sh.ui, &sh.theme, "##composer_stop", "停止", .Square_Stop, .Secondary, .Default, false, {}, a11y.NODE_BTN_STOP)
		if stop_sig.clicked && len(store.active_session_id) > 0 {
			emit_transport_msg(sh, proto.build_call_transcript_stop(store, store.active_session_id))
			sh.effects.dirty = true
		}
	} else {
		send_sig := ui_button(&sh.ui, &sh.theme, "##composer_send", "发送", .Arrow_Up, .Primary, .Default, false, {}, a11y.NODE_BTN_SEND)
		if send_sig.clicked {
			submit_composer(sh, store, now_s)
			sh.effects.dirty = true
		}
	}

	ui_pop_parent(&sh.ui) // cbar
	ui_pop_parent(&sh.ui) // comp_card
	ui_pop_parent(&sh.ui) // dock
}

@(private)
build_transcript_entry_box :: proc(sh: ^Shell, entry: proto.Transcript_Entry, idx: int) {
	switch entry.role {
	case "user":
		row := ui_make_box_f(&sh.ui, {}, "##msg_u_row_%d", idx)
		row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		row.style.direction = .X
		row.style.align = {.End, .Start}
		ui_push_parent(&sh.ui, row)

		bub := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap}, "##msg_u_%d", idx)
		bub.text = ui_frame_string(&sh.ui, entry.text)
		bub.role = .Paragraph
		bub.style.size = {ui_pct(0.76, 0.0), ui_text_sz(0, 1.0)}
		bub.style.padding = {14.0, 10.0, 14.0, 10.0}
		bub.style.border_radius = {10.0, 10.0, 10.0, 10.0}
		bub.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, sh.theme.is_dark ? 0.08 : 0.06)
		bub.style.border_color = sh.theme.hairline_color
		bub.style.border_width = 1.0
		bub.style.font = {size_dp = 12.5}
		bub.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)

	case "tool":
		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##msg_t_%d", idx)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.035)
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)

		thdr := ui_make_box_f(&sh.ui, {}, "##msg_th_%d", idx)
		thdr.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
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
		tn.text = ui_frame_string(&sh.ui, len(entry.tool_name) > 0 ? entry.tool_name : "tool")
		tn.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		tn.style.font = {size_dp = 11.5, is_mono = true}
		tn.style.text_color = sh.theme.text_color

		if len(entry.tool_status) > 0 {
			st_tone := Pill_Tone.Neutral
			if entry.tool_status == "error" || entry.tool_status == "failed" {
				st_tone = .Red
			} else if entry.tool_status == "ok" || entry.tool_status == "done" {
				st_tone = .Green
			}
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##msg_ts_%d", idx), entry.tool_status, st_tone)
		}
		ui_pop_parent(&sh.ui) // thdr

		if len(entry.text) > 0 {
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##msg_td_%d", idx), true, true)
			tb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_tb_%d", idx)
			tb.text = ui_frame_string(&sh.ui, entry.text)
			tb.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			tb.style.padding = {12.0, 8.0, 12.0, 8.0}
			tb.style.font = {size_dp = 11.5, is_mono = true}
			tb.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui) // card

	case:
		// Assistant / System message
		grp := ui_make_box_f(&sh.ui, {}, "##msg_a_%d", idx)
		grp.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		grp.style.direction = .Y
		grp.style.gap = 8.0
		ui_push_parent(&sh.ui, grp)

		if len(entry.thinking) > 0 {
			th_row := ui_make_box_f(&sh.ui, {}, "##msg_thk_row_%d", idx)
			th_row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			th_row.style.direction = .X
			th_row.style.gap = 10.0
			ui_push_parent(&sh.ui, th_row)

			bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##msg_thk_bar_%d", idx)
			bar.style.size = {ui_px(2.0), ui_pct(1.0, 0.0)}
			bar.style.border_radius = {1.0, 1.0, 1.0, 1.0}
			bar.style.background_color = color_with_alpha(sh.theme.accent_color, 0.45)

			th_txt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_thk_txt_%d", idx)
			th_txt.text = ui_frame_string(&sh.ui, entry.thinking)
			th_txt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
			th_txt.style.padding = {0, 2.0, 0, 2.0}
			th_txt.style.font = {size_dp = 11.0}
			th_txt.style.text_color = sh.theme.text_muted_color
			ui_pop_parent(&sh.ui)
		}

		if len(entry.text) > 0 {
			body := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##msg_a_txt_%d", idx)
			body.text = ui_frame_string(&sh.ui, entry.text)
			body.role = .Paragraph
			body.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			body.style.font = {size_dp = 12.5}
			body.style.text_color = sh.theme.foreground
		}
		ui_pop_parent(&sh.ui)
	}
}

@(private)
build_inbox_view :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ph := ui_make_box_s(&sh.ui, "##inbox_hdr", {})
	ph.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	ph.style.direction = .X
	ph.style.align = {.Start, .Center}
	ph.style.padding = {16.0, 0, 14.0, 0}
	ph.style.gap = 8.0
	ui_push_parent(&sh.ui, ph)

	t := ui_make_box_s(&sh.ui, "##inbox_ttl", {.Draw_Text, .No_Touchy})
	t.text = "收件箱 · Inbox"
	t.style.size = {ui_text_sz(4.0, 1.0), ui_px(24.0)}
	t.style.font = {size_dp = 12.5, weight = 600}
	t.style.text_color = sh.theme.text_color
	_ = ui_pill_badge(&sh.ui, &sh.theme, "##inbox_cnt", fmt.tprintf("%d waiting", len(store.inbox_waiting)), len(store.inbox_waiting) > 0 ? .Accent : .Neutral)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##inbox_div", true, true)

	_ = ui_scroll_begin(&sh.ui, "##inbox_scroll", {22.0, 18.0, 22.0, 18.0}, 12.0)
	icol := ui_make_box_s(&sh.ui, "##inbox_col", {})
	icol.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	icol.style.max_size = {760.0, 0}
	icol.style.align_self = {.Center, .None}
	icol.style.direction = .Y
	icol.style.gap = 12.0
	ui_push_parent(&sh.ui, icol)
	if len(store.inbox_waiting) == 0 {
		em := ui_make_box_s(&sh.ui, "##inbox_empty", {.Draw_Text, .No_Touchy})
		em.text = "当前没有待审批项 / All caught up"
		em.style.size = {ui_pct(1.0, 0.0), ui_px(40.0)}
		em.style.font = {size_dp = 12.5}
		em.style.text_color = sh.theme.text_muted_color
	} else {
		for item, idx in store.inbox_waiting {
			card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##inbox_card_%d", idx)
			card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			card.style.direction = .X
			card.style.align = {.Start, .Center}
			card.style.padding = {16.0, 14.0, 16.0, 14.0}
			card.style.gap = 14.0
			card.style.border_radius = {8.0, 8.0, 8.0, 8.0}
			card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.045)
			card.style.border_color = sh.theme.hairline_color
			card.style.border_width = 1.0
			ui_push_parent(&sh.ui, card)

			info := ui_make_box_f(&sh.ui, {}, "##inbox_info_%d", idx)
			info.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
			info.style.direction = .Y
			info.style.gap = 5.0
			ui_push_parent(&sh.ui, info)

			it_t := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##inbox_it_%d", idx)
			it_t.text = ui_frame_string(&sh.ui, item.title)
			it_t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			it_t.style.font = {size_dp = 13.0, weight = 600}
			it_t.style.text_color = sh.theme.text_color

			it_m := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate}, "##inbox_im_%d", idx)
			it_m.text = ui_frame_string(&sh.ui, fmt.tprintf("%s · %s · %s", item.session_title, item.kind, len(item.created_at) > 0 ? item.created_at : "now"))
			it_m.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
			it_m.style.font = {size_dp = 10.5}
			it_m.style.text_color = sh.theme.text_muted_color

			if len(item.summary) > 0 {
				it_s := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap}, "##inbox_is_%d", idx)
				it_s.text = ui_frame_string(&sh.ui, item.summary)
				it_s.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
				it_s.style.font = {size_dp = 11.5}
				it_s.style.text_color = sh.theme.foreground
			}
			ui_pop_parent(&sh.ui) // info

			asig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##inbox_app_%d", idx), "批准", .Check, .Primary, .Default, false, {}, a11y.NODE_INBOX_APPROVE_BASE + u64(idx))
			if asig.clicked {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, item.id, "approve"))
				shell_show_toast(sh, "已批准请求 / Approved", now_s)
				sh.effects.dirty = true
			}
			rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##inbox_rej_%d", idx), "拒绝", .X, .Danger, .Default, false, {}, a11y.NODE_INBOX_REJECT_BASE + u64(idx))
			if rsig.clicked {
				emit_transport_msg(sh, proto.build_call_inbox_respond(store, item.id, "reject"))
				shell_show_toast(sh, "已拒绝请求 / Rejected", now_s)
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui) // card
		}
	}
	ui_pop_parent(&sh.ui) // icol
	ui_scroll_end(&sh.ui)
}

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
	card.style.shadow = UI_Shadow{
		offset      = {0, 8.0},
		blur_radius = 24.0,
		color       = Color{0, 0, 0, sh.theme.is_dark ? 0.35 : 0.14},
	}
	ui_push_parent(&sh.ui, card)

	ic := ui_make_box_s(&sh.ui, "##fb_ic", {.Draw_Background, .No_Touchy})
	ic.icon = .Layers
	ic.icon_size = 20.0
	ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(40.0), ui_px(40.0)}
	ic.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	ic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)

	h := ui_make_box_s(&sh.ui, "##fb_heading", {.Draw_Text, .No_Touchy})
	h.text = "此视图暂由经典模式提供完整支持"
	h.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
	h.style.font = {size_dp = 14.0, weight = 600}
	h.style.text_color = sh.theme.text_color
	h.style.text_align = .Center

	sub := ui_make_box_s(&sh.ui, "##fb_sub", {.Draw_Text, .Text_Wrap, .No_Touchy})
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

	ui_pop_parent(&sh.ui) // card
	ui_pop_parent(&sh.ui) // center
}

@(private)
build_toast_overlay :: proc(sh: ^Shell) {
	ui_push_layer(&sh.ui, LAYER_TOAST)
	defer ui_pop_layer(&sh.ui)

	tw := ui_measure_text(&sh.ui, sh.toast_msg, UI_Font_Spec{size_dp = 11.5}) + 28.0
	tbox := ui_make_box_s(&sh.ui, "###UI__Toast", {.Float_X, .Float_Y, .Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Text, .No_Touchy})
	tbox.text = ui_frame_string(&sh.ui, sh.toast_msg)
	tbox.role = .Status
	tbox.aria.live = true
	tbox.float_pos = {(sh.win_w - tw) * 0.5, sh.win_h - 60.0}
	tbox.style.size = {ui_px(tw, 1.0), ui_px(36.0, 1.0)}
	tbox.style.padding = {14.0, 0, 14.0, 0}
	tbox.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	tbox.style.background_color = sh.theme.tooltip_background_color
	tbox.style.border_color = sh.theme.tooltip_border_color
	tbox.style.border_width = 1.0
	tbox.style.font = {size_dp = 11.5}
	tbox.style.text_color = sh.theme.tooltip_text_color
	tbox.style.text_align = .Center
	tbox.style.shadow = UI_Shadow{offset = {0, 4.0}, blur_radius = 12.0, color = Color{0, 0, 0, 0.22}}
	tbox.first_time_touched = sh.toast_start_s
	_ = ui_popup_reveal(&sh.ui, tbox, Vec2{0.5, 1.0}, is_modal = false, duration_s = TOAST_REVEAL_DURATION_S)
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
		sh.theme = theme_catalog_next_core(&sh.catalog, sh.theme.id)
		shell_show_toast(sh, fmt.tprintf("主题: %s", sh.theme.name), now_s)
	case .Toggle_Quick_Menu:
		if sh.menu.open {
			menu_close(&sh.menu)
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
	case .Toggle_Rail:
		sh.rail_collapsed = !sh.rail_collapsed
	case .Set_Theme:
		if shell_set_theme_by_id(sh, act.arg_str) {
			shell_show_toast(sh, fmt.tprintf("已切换主题: %s", sh.theme.name), now_s)
		}
	case .Set_Backdrop:
		sh.backdrop = act.backdrop
		emit_page_msg(sh, proto.build_page_backdrop(act.backdrop))
		shell_show_toast(sh, fmt.tprintf("背板材质: %s", proto.backdrop_to_string(act.backdrop)), now_s)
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

@(private)
submit_composer :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	txt := strings.trim_space(ime.text_buffer_string(&sh.composer))
	if len(txt) == 0 do return
	owned := strings.clone(txt, context.temp_allocator)
	ime.text_buffer_clear(&sh.composer)
	ime.composition_destroy(&sh.ime_comp)

	if len(store.active_session_id) > 0 {
		emit_transport_msg(sh, proto.build_call_transcript_send(store, store.active_session_id, owned))
	} else {
		create_new_session(sh, store, owned)
		shell_show_toast(sh, "正在创建会话…", now_s)
	}
}

@(private)
cycle_backdrop :: proc(sh: ^Shell, now_s: f64) {
	switch sh.backdrop {
	case .Mica:     sh.backdrop = .Acrylic
	case .Acrylic:  sh.backdrop = .Vibrancy
	case .Vibrancy: sh.backdrop = .None
	case .None:     sh.backdrop = .Mica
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

@(private)
emit_page_msg :: proc(sh: ^Shell, json_msg: string) {
	append(&sh.effects.page_messages, json_msg)
}

@(private)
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
