package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Glass-Odin Design System v1.0 Overlays:
// - Board 2: Multi-Level 3-Cascade Frosted Glass Context Menu (`layer = 1008`) with top `4dp`
//   instant search filter box, 43-palette live hover preview, `8dp / 200ms` Safe Triangle + `wakeup`
//   timer, and optional Safe-Triangle geometry visualizer; plus Dropdown Popup (`layer = 1005`).
// - Board 3: Unified Search & `⌘K` Command Palette (`layer = 1002`) with `0.35` scrim drawn AFTER
//   `.Capture`, multi-level breadcrumb Chip stack (`[Search messages ×]`, `[Change model ×]`,
//   `[Switch theme ×]`), yellow `highlight_color` substring matching, and cross-session message hits.

SAFE_TRIANGLE_FORGIVENESS_DP :: f32(8.0)
SAFE_TRIANGLE_TIMEOUT_S      :: f64(0.200)

MENU_MAX_LEVELS       :: 3
MENU_ITEM_HEIGHT_DP   :: f32(24.0)
MENU_SEARCH_HEIGHT_DP :: f32(28.0)
MENU_PADDING_DP       :: f32(5.0)
MENU_CORNER_RAD_DP    :: f32(6.0)
MENU_ITEM_RAD_DP      :: f32(4.0)
MENU_MIN_WIDTH_DP     :: f32(216.0)
MENU_BLUR_SIGMA_DP    :: f32(8.0)
MENU_GLASS_ALPHA      :: f32(0.60)

Safe_Triangle_Tracker :: struct {
	active_parent_idx: int,
	has_open_submenu:  bool,
	submenu_on_left:   bool,
	submenu_rect:      Rect,
	aim_point:         Vec2,
	aim_timestamp_s:   f64,
}

point_in_triangle :: proc(p, a, b, c: Vec2) -> bool {
	cross_z :: #force_inline proc(p1, p2, p3: Vec2) -> f32 {
		return (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
	}
	d1 := cross_z(p, a, b)
	d2 := cross_z(p, b, c)
	d3 := cross_z(p, c, a)
	return !(((d1 < 0) || (d2 < 0) || (d3 < 0)) && ((d1 > 0) || (d2 > 0) || (d3 > 0)))
}

update_menu_safe_triangle :: proc(
	tr:          ^Safe_Triangle_Tracker,
	hovered_idx: int,
	cursor:      Vec2,
	now_s:       f64,
	dpi_scale:   f32 = 1.0,
) -> (resolved_idx: int, schedule_wakeup_at_s: f64) {
	if !tr.has_open_submenu || hovered_idx == tr.active_parent_idx || hovered_idx < 0 {
		tr.aim_point = cursor
		tr.aim_timestamp_s = now_s
		return hovered_idx >= 0 ? hovered_idx : tr.active_parent_idx, 0
	}

	forgiveness := SAFE_TRIANGLE_FORGIVENESS_DP
	apex, c_top, c_bot: Vec2
	progressing: bool
	if !tr.submenu_on_left {
		apex = {tr.aim_point.x - forgiveness, tr.aim_point.y}
		c_top = {tr.submenu_rect.x0, tr.submenu_rect.y0}
		c_bot = {tr.submenu_rect.x0, tr.submenu_rect.y1}
		progressing = cursor.x > tr.aim_point.x + 0.5
	} else {
		apex = {tr.aim_point.x + forgiveness, tr.aim_point.y}
		c_top = {tr.submenu_rect.x1, tr.submenu_rect.y0}
		c_bot = {tr.submenu_rect.x1, tr.submenu_rect.y1}
		progressing = cursor.x < tr.aim_point.x - 0.5
	}

	if point_in_triangle(cursor, apex, c_top, c_bot) {
		if progressing {
			tr.aim_point = cursor
			tr.aim_timestamp_s = now_s
		}
		deadline := tr.aim_timestamp_s + SAFE_TRIANGLE_TIMEOUT_S
		if now_s < deadline {
			return tr.active_parent_idx, deadline
		}
	}

	tr.active_parent_idx = hovered_idx
	tr.aim_point = cursor
	tr.aim_timestamp_s = now_s
	return hovered_idx, 0
}

// ============================================================================
// Multi-Level Instance-Keyed Submenu Engine (`UI__ContextMenu_%d_%llu`)
// ============================================================================

Menu_Action_Kind :: enum u8 {
	None,
	Toggle_Classic,
	New_Session,
	Open_Command_Palette,
	Open_Inbox,
	Open_Home,
	Open_Start,
	Open_Settings,
	Open_Account,
	Open_Plugins,
	Toggle_Rail,
	Toggle_Things,
	Set_Theme,
	Set_Backdrop,
	Set_Model,
	Set_Thinking,
	Set_Send_Mode,
	Set_Start_Project,
	Open_Pane_View,
	Split_Pane_Right,
	Toggle_Zoom_Pane,
	Pin_Session,
	Archive_Session,
	Navigate_Route,
	Select_Session,
}

Menu_Action :: struct {
	kind:      Menu_Action_Kind,
	arg_str:   string,
	arg_bool:  bool,
	pane:      Pane_Kind,
	backdrop:  proto.Backdrop_Kind,
	send_mode: proto.Send_Mode,
}

Menu_Submenu_Id :: enum u64 {
	None            = 0,
	Root_Quick      = 1,
	Root_Session    = 2,
	Root_Add_View   = 3,
	Root_Board2     = 4,
	Sub_Theme       = 10,
	Sub_Theme_Dark  = 11,
	Sub_Theme_Light = 12,
	Sub_Backdrop    = 20,
	Sub_Workspace   = 30,
	Sub_Split       = 40,
	Sub_Add_View    = 50,
	Sub_Things      = 51,
}

Menu_Item :: struct {
	label:      string,
	shortcut:   string,
	icon:       Icon_Kind,
	separator:  bool,
	disabled:   bool,
	danger:     bool,
	checked:    bool,
	radio:      bool,
	has_swatch: bool,
	swatch:     [3]Color,
	submenu_id: Menu_Submenu_Id,
	action:     Menu_Action,
}

Menu_Level :: struct {
	open:              bool,
	items_id:          u64, // Instance key `(level_index, items_id)` drives `UI__ContextMenu_%d_%llu`
	open_time_s:       f64,
	rect:              Rect,
	on_left:           bool,
	hovered_idx:       int,
	pending_hover_idx: int,
	safe_tri:          Safe_Triangle_Tracker,
	items:             [dynamic]Menu_Item,
}

Menu_State :: struct {
	open:                      bool,
	show_search:               bool,
	show_safe_triangle_visual: bool,
	search_query:              string,
	context_session_id:        string,
	root_sub_id:               Menu_Submenu_Id,
	platform:                  proto.Platform_Kind,
	levels:                    [MENU_MAX_LEVELS]Menu_Level,
	last_cursor:               Vec2,
	scheduled_wakeup_at_s:     f64,
	pending_wakeup_ms:         int,
	preview_theme_id:          string,
	saved_theme_id:            string,
}

menu_destroy :: proc(m: ^Menu_State) {
	if len(m.context_session_id) > 0 {
		delete(m.context_session_id)
		m.context_session_id = ""
	}
	if len(m.search_query) > 0 {
		delete(m.search_query)
		m.search_query = ""
	}
	if len(m.preview_theme_id) > 0 {
		delete(m.preview_theme_id)
		m.preview_theme_id = ""
	}
	if len(m.saved_theme_id) > 0 {
		delete(m.saved_theme_id)
		m.saved_theme_id = ""
	}
	for &lvl in m.levels {
		clear_menu_level_items(&lvl)
		delete(lvl.items)
	}
}

menu_close :: proc(m: ^Menu_State) -> (restore_theme_id: string) {
	m.open = false
	m.show_search = false
	m.show_safe_triangle_visual = false
	m.scheduled_wakeup_at_s = 0
	m.pending_wakeup_ms = 0
	if len(m.search_query) > 0 {
		delete(m.search_query)
		m.search_query = ""
	}
	if len(m.preview_theme_id) > 0 {
		delete(m.preview_theme_id)
		m.preview_theme_id = ""
		if len(m.saved_theme_id) > 0 {
			restore_theme_id = strings.clone(m.saved_theme_id, context.temp_allocator)
		}
	}
	for &lvl in m.levels {
		lvl.open = false
		lvl.items_id = 0
		lvl.hovered_idx = -1
		lvl.pending_hover_idx = -1
		lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1}
		clear_menu_level_items(&lvl)
	}
	return restore_theme_id
}

menu_open_quick :: proc(
	m: ^Menu_State,
	anchor: Vec2,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
	with_search: bool = false,
) {
	_ = menu_close(m)
	m.open = true
	m.show_search = with_search
	m.last_cursor = anchor
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(with_search ? Menu_Submenu_Id.Root_Board2 : Menu_Submenu_Id.Root_Quick)
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	sub := with_search ? Menu_Submenu_Id.Root_Board2 : Menu_Submenu_Id.Root_Quick
	m.root_sub_id = sub
	populate_submenu_items(lvl, sub, theme_id, backdrop, rail_collapsed, "", false, catalog, m.platform)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = with_search)
}

menu_open_add_view :: proc(
	m: ^Menu_State,
	anchor: Vec2,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) {
	_ = menu_close(m)
	m.open = true
	m.show_search = true
	m.last_cursor = anchor
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Add_View)
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	m.root_sub_id = .Root_Add_View
	populate_submenu_items(lvl, .Root_Add_View, theme_id, backdrop, rail_collapsed, "", false, catalog, m.platform)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = true)
}

menu_open_session_context :: proc(
	m: ^Menu_State,
	anchor: Vec2,
	win_w, win_h: f32,
	now_s: f64,
	session_id: string,
	is_pinned: bool,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) {
	_ = menu_close(m)
	m.open = true
	m.show_search = false
	m.last_cursor = anchor
	if len(m.context_session_id) > 0 do delete(m.context_session_id)
	m.context_session_id = strings.clone(session_id)
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Session)
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	m.root_sub_id = .Root_Session
	populate_submenu_items(lvl, .Root_Session, theme_id, backdrop, rail_collapsed, session_id, is_pinned, catalog, m.platform)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = false)
}

// Live instant search filtering across menu levels (`W-19`).
menu_update_search_query :: proc(
	m: ^Menu_State,
	new_query: string,
	win_w, win_h: f32,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) {
	if !m.open || !m.show_search do return
	if len(m.search_query) > 0 do delete(m.search_query)
	m.search_query = strings.clone(new_query)

	for k := 1; k < MENU_MAX_LEVELS; k += 1 {
		m.levels[k].open = false
		m.levels[k].items_id = 0
		clear_menu_level_items(&m.levels[k])
	}
	lvl := &m.levels[0]
	lvl.safe_tri.has_open_submenu = false
	anchor := Vec2{lvl.rect.x0, lvl.rect.y0}

	q := strings.trim_space(m.search_query)
	if len(q) == 0 {
		sub := m.root_sub_id != .None ? m.root_sub_id : Menu_Submenu_Id.Root_Board2
		populate_submenu_items(lvl, sub, theme_id, backdrop, rail_collapsed, m.context_session_id, false, catalog, m.platform)
	} else {
		lq := strings.to_lower(q, context.temp_allocator)
		clear_menu_level_items(lvl)
		sub_pool := [?]Menu_Submenu_Id{
			m.root_sub_id != .None ? m.root_sub_id : Menu_Submenu_Id.Root_Board2,
			.Sub_Split, .Sub_Add_View, .Sub_Things, .Sub_Backdrop, .Sub_Workspace, .Sub_Theme_Dark, .Sub_Theme_Light,
		}
		tmp: Menu_Level
		defer {
			clear_menu_level_items(&tmp)
			delete(tmp.items)
		}
		for sid in sub_pool {
			populate_submenu_items(&tmp, sid, theme_id, backdrop, rail_collapsed, m.context_session_id, false, catalog, m.platform)
			for it in tmp.items {
				if it.separator || it.submenu_id != .None do continue
				ll := strings.to_lower(it.label, context.temp_allocator)
				if !strings.contains(ll, lq) do continue
				dup := false
				for existing in lvl.items {
					if existing.label == it.label { dup = true; break }
				}
				if dup do continue
				cloned := it
				if len(cloned.label) > 0 do cloned.label = strings.clone(cloned.label)
				if len(cloned.shortcut) > 0 do cloned.shortcut = strings.clone(cloned.shortcut)
				if len(cloned.action.arg_str) > 0 do cloned.action.arg_str = strings.clone(cloned.action.arg_str)
				append(&lvl.items, cloned)
				if len(lvl.items) >= 16 do break
			}
			if len(lvl.items) >= 16 do break
		}
	}
	lvl.hovered_idx = len(lvl.items) > 0 ? 0 : -1
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = true)
}

// Programmatically opens a specific submenu path for Board 2 showcase & verification.
menu_expand_item :: proc(
	m: ^Menu_State,
	level_idx: int,
	item_idx: int,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) {
	if !m.open || level_idx < 0 || level_idx >= MENU_MAX_LEVELS do return
	lvl := &m.levels[level_idx]
	if !lvl.open || item_idx < 0 || item_idx >= len(lvl.items) do return
	lvl.hovered_idx = item_idx
	lvl.pending_hover_idx = item_idx
	row_y := menu_item_y(m, level_idx, item_idx)
	m.last_cursor = {lvl.rect.x0 + rect_w(lvl.rect) * 0.55, row_y + MENU_ITEM_HEIGHT_DP * 0.5}
	sync_child_submenu(m, level_idx, item_idx, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog)
}

menu_is_animating :: proc(m: ^Menu_State, now_s: f64) -> bool {
	if !m.open do return false
	for lvl in m.levels {
		if lvl.open && (now_s - lvl.open_time_s) < POPUP_REVEAL_DURATION_S {
			return true
		}
	}
	return false
}

menu_tick :: proc(
	m: ^Menu_State,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) -> bool {
	if !m.open do return false
	if m.scheduled_wakeup_at_s > 0 && now_s >= m.scheduled_wakeup_at_s {
		m.scheduled_wakeup_at_s = 0
		return menu_pointer_move(m, m.last_cursor, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog)
	}
	return false
}

menu_pointer_move :: proc(
	m: ^Menu_State,
	pos: Vec2,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) -> (dirty: bool) {
	if !m.open do return false
	m.last_cursor = pos

	hit_level := -1
	for li := MENU_MAX_LEVELS - 1; li >= 0; li -= 1 {
		if m.levels[li].open && rect_contains(m.levels[li].rect, pos) {
			hit_level = li
			break
		}
	}
	if hit_level < 0 do return false

	lvl := &m.levels[hit_level]
	raw_idx := menu_hit_item_index(m, hit_level, pos)
	if raw_idx == lvl.pending_hover_idx && (!lvl.safe_tri.has_open_submenu || now_s < m.scheduled_wakeup_at_s) {
		if lvl.safe_tri.has_open_submenu && raw_idx >= 0 && raw_idx != lvl.safe_tri.active_parent_idx {
			resolved, wakeup_at := update_menu_safe_triangle(&lvl.safe_tri, raw_idx, pos, now_s, 1.0)
			if wakeup_at > now_s {
				schedule_menu_wakeup(m, wakeup_at, now_s)
			}
			if resolved != lvl.hovered_idx {
				lvl.hovered_idx = resolved
				sync_child_submenu(m, hit_level, resolved, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog)
				update_menu_hover_preview(m, hit_level, resolved)
				return true
			}
		}
		return false
	}

	lvl.pending_hover_idx = raw_idx
	resolved := raw_idx
	if lvl.safe_tri.has_open_submenu && hit_level + 1 < MENU_MAX_LEVELS && m.levels[hit_level + 1].open {
		lvl.safe_tri.submenu_rect = m.levels[hit_level + 1].rect
		lvl.safe_tri.submenu_on_left = m.levels[hit_level + 1].on_left
		wakeup_at: f64
		resolved, wakeup_at = update_menu_safe_triangle(&lvl.safe_tri, raw_idx, pos, now_s, 1.0)
		if wakeup_at > now_s {
			schedule_menu_wakeup(m, wakeup_at, now_s)
		}
	}

	if resolved != lvl.hovered_idx {
		lvl.hovered_idx = resolved
		sync_child_submenu(m, hit_level, resolved, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog)
		update_menu_hover_preview(m, hit_level, resolved)
		return true
	}
	return false
}

@(private)
update_menu_hover_preview :: proc(m: ^Menu_State, level_idx, item_idx: int) {
	if level_idx < 0 || level_idx >= MENU_MAX_LEVELS do return
	lvl := &m.levels[level_idx]
	if item_idx >= 0 && item_idx < len(lvl.items) {
		it := lvl.items[item_idx]
		if it.action.kind == .Set_Theme && len(it.action.arg_str) > 0 {
			if len(m.preview_theme_id) > 0 do delete(m.preview_theme_id)
			m.preview_theme_id = strings.clone(it.action.arg_str)
		}
	}
}

menu_pointer_click :: proc(m: ^Menu_State, pos: Vec2) -> (consumed: bool, action: Menu_Action, restore_theme: string) {
	if !m.open do return false, {}, ""

	for li := MENU_MAX_LEVELS - 1; li >= 0; li -= 1 {
		lvl := &m.levels[li]
		if !lvl.open do continue
		if rect_contains(lvl.rect, pos) {
			idx := menu_hit_item_index(m, li, pos)
			if idx >= 0 && idx < len(lvl.items) {
				item := lvl.items[idx]
				if item.separator || item.disabled || item.submenu_id != .None {
					return true, {}, ""
				}
				act := item.action
				if len(act.arg_str) > 0 {
					act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
				}
				if act.kind == .Set_Theme {
					if len(m.preview_theme_id) > 0 {
						delete(m.preview_theme_id)
						m.preview_theme_id = ""
					}
				}
				restore := menu_close(m)
				return true, act, restore
			}
			return true, {}, ""
		}
	}

	restore := menu_close(m)
	return true, {}, restore
}

menu_contains_point :: proc(m: ^Menu_State, pos: Vec2) -> bool {
	if !m.open do return false
	for lvl in m.levels {
		if lvl.open && rect_contains(lvl.rect, pos) {
			return true
		}
	}
	return false
}

// Custom draw for Board 2 safe-triangle visualization overlay (`show_safe_triangle_visual`).
Safe_Tri_Draw_Data :: struct {
	apex:    Vec2,
	aim:     Vec2,
	c_top:   Vec2,
	c_bot:   Vec2,
	par_x0:  f32,
	par_x1:  f32,
	par_y1:  f32,
	accent:  Color,
	tip_bg:  Color,
	tip_bd:  Color,
	tip_txt: Color,
	on_left: bool,
}

@(private)
safe_tri_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Safe_Tri_Draw_Data)(box.custom_user)
	if d == nil do return
	clip := Rect{0, 0, dl.width_dp, dl.height_dp}
	// Drawn underneath menu panels (`LAYER_CONTEXT_MENU - 1`) so geometry never obscures menu text!
	edge_col := color_with_alpha(d.accent, 0.52)
	dl_push_stroke_segment(dl, d.apex, d.c_top, 1.25, edge_col, clip)
	dl_push_stroke_segment(dl, d.apex, d.c_bot, 1.25, edge_col, clip)
	dl_push_stroke_segment(dl, d.c_top, d.c_bot, 1.25, color_with_alpha(d.accent, 0.35), clip)
	// 8dp forgiveness segment (`apex <-> aim`)
	dl_push_stroke_segment(dl, d.apex, d.aim, 1.75, color_with_alpha(d.accent, 0.72), clip)
	// Anchor `aim -8 dp` badge cleanly below Level 0's bottom edge over open canvas (never crossing sidebar divider!)
	lbl := d.on_left ? "aim +8 dp" : "aim -8 dp"
	lx := clamp(d.par_x0 + 4.0, 6.0, max(6.0, dl.width_dp - 70.0))
	ly := clamp(d.par_y1 + 6.0, 6.0, max(6.0, dl.height_dp - 24.0))
	pill_r := Rect{lx, ly, lx + 64.0, ly + 18.0}
	dl_push_rect(dl, pill_r, d.tip_bg, 4.0, clip)
	dl_push_border(dl, pill_r, d.tip_bd, 4.0, 1.0, clip)
	dl_push_text(dl, lx + 5.0, ly + 3.5, lbl, 9.5, d.tip_txt, true, clip)
}

// Builds L3 Frosted Glass Cascading Menu levels as genuine `UI_Box` trees at `layer = 1008`!
menu_build_ui :: proc(m: ^Menu_State, ctx: ^UI_Context, theme: ^Theme, tri_draw: ^Safe_Tri_Draw_Data) {
	if !m.open do return

	// Optional Board 2 Safe-Triangle geometric overlay drawn BELOW menu panels (`LAYER_CONTEXT_MENU - 1`)
	if m.show_safe_triangle_visual && tri_draw != nil && m.levels[0].open && m.levels[1].open {
		ui_push_layer(ctx, LAYER_CONTEXT_MENU - 1)
		par := &m.levels[0]
		sub := &m.levels[1]
		forg := SAFE_TRIANGLE_FORGIVENESS_DP
		aim := par.safe_tri.aim_point
		apex := sub.on_left ? Vec2{aim.x + forg, aim.y} : Vec2{aim.x - forg, aim.y}
		nx := sub.on_left ? sub.rect.x1 : sub.rect.x0
		tri_draw^ = Safe_Tri_Draw_Data{
			apex    = apex,
			aim     = aim,
			c_top   = {nx, sub.rect.y0},
			c_bot   = {nx, sub.rect.y1},
			par_x0  = par.rect.x0,
			par_x1  = par.rect.x1,
			par_y1  = par.rect.y1,
			accent  = theme.accent_color,
			tip_bg  = theme.tooltip_background_color,
			tip_bd  = theme.tooltip_border_color,
			tip_txt = theme.tooltip_text_color,
			on_left = sub.on_left,
		}
		ov := ui_make_box_s(ctx, "###UI__SafeTriOverlay", {.Float_X, .Float_Y, .No_Touchy, .No_Clip})
		ov.float_pos = {0, 0}
		ov.style.size = {ui_px(ctx.win_w), ui_px(ctx.win_h)}
		ov.custom_draw = safe_tri_custom_draw
		ov.custom_user = tri_draw
		ui_pop_layer(ctx)
	}

	ui_push_layer(ctx, LAYER_CONTEXT_MENU)
	defer ui_pop_layer(ctx)

	for li in 0 ..< MENU_MAX_LEVELS {
		lvl := &m.levels[li]
		if !lvl.open do continue

		panel_id := fmt.tprintf("###UI__ContextMenu_%d_%d", li, lvl.items_id)
		panel := ui_make_box_s(ctx, panel_id, {
			.Float_X, .Float_Y, .Clip, .Mouse_Sink,
			.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
		})
		panel.role = .Menu
		panel.aria.label = li == 0 ? "Context Menu" : "Submenu"
		if li == 0 do panel.a11y_id = a11y.NODE_MENU_ROOT
		panel.float_pos = {lvl.rect.x0, lvl.rect.y0}
		panel.style.size = {ui_px(rect_w(lvl.rect), 1.0), ui_px(rect_h(lvl.rect), 1.0)}
		panel.style.direction = .Y
		panel.style.padding = {MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP}
		panel.style.border_radius = {MENU_CORNER_RAD_DP, MENU_CORNER_RAD_DP, MENU_CORNER_RAD_DP, MENU_CORNER_RAD_DP}
		panel.style.border_color = theme.divider_color
		panel.style.border_width = 1.0
		panel.style.shadow = UI_Shadow{
			offset      = {0, 6.0},
			blur_radius = 16.0,
			color       = Color{0, 0, 0, theme.is_dark ? 0.50 : 0.22},
		}
		ui_set_backdrop_blur(ctx, panel, theme.surface_color, MENU_BLUR_SIGMA_DP, MENU_GLASS_ALPHA)

		panel.first_time_touched = lvl.open_time_s
		anchor := lvl.on_left ? Vec2{1.0, 0.0} : Vec2{0.0, 0.0}
		_ = ui_popup_reveal(ctx, panel, anchor, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)

		ui_push_parent(ctx, panel)

		// Board 2 top embedded `4dp` instant search filter box on level 0
		if li == 0 && m.show_search {
			sbox := ui_make_box_s(ctx, "##menu_search_box", {.Draw_Background, .Draw_Border, .Text_Input})
			sbox.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
			sbox.style.direction = .X
			sbox.style.align = {.Start, .Center}
			sbox.style.padding = {7.0, 0, 7.0, 0}
			sbox.style.gap = 6.0
			sbox.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			sbox.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.07)
			sbox.style.border_color = len(m.search_query) > 0 ? theme.outline_color : theme.hairline_color
			sbox.style.border_width = 1.0
			ui_push_parent(ctx, sbox)
			sic := ui_make_box_s(ctx, "##menu_sic", {.No_Touchy})
			sic.icon = .Search
			sic.icon_size = 12.0
			sic.icon_color = theme.text_muted_color
			sic.style.size = {ui_px(13.0), ui_px(13.0)}
			stxt := ui_make_box_s(ctx, "##menu_stxt", {.Draw_Text, .Text_Truncate, .No_Touchy})
			stxt.text = len(m.search_query) > 0 ? ui_frame_string(ctx, m.search_query) : "Search actions…"
			stxt.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			stxt.style.font = {size_dp = 10.5}
			stxt.style.text_color = len(m.search_query) > 0 ? theme.text_color : theme.text_muted_color
			ui_pop_parent(ctx)

			sp := ui_make_box_s(ctx, "##menu_search_gap", {.No_Touchy})
			sp.style.size = {ui_pct(1.0, 0.0), ui_px(4.0, 1.0)}
		}

		// Wrap long submenus (e.g., 28 dark palettes) in a scrollable viewport with right gutter so scrollbar never covers row hover!
		need_scroll := len(lvl.items) > 16
		if need_scroll {
			_ = ui_scroll_begin(ctx, fmt.tprintf("##menu_sc_%d", li), {0, 0, 10.0, 0}, 0.0)
		}

		for item, idx in lvl.items {
			if item.separator {
				sep_wrap := ui_make_box_f(ctx, {.No_Touchy}, "##msep_%d_%d", li, idx)
				sep_wrap.style.size = {ui_pct(1.0, 0.0), ui_px(9.0, 1.0)}
				sep_wrap.style.padding = {6.0, 4.0, 6.0, 4.0}
				ui_push_parent(ctx, sep_wrap)
				_ = ui_divider(ctx, theme, fmt.tprintf("##msepl_%d_%d", li, idx), true, false)
				ui_pop_parent(ctx)
				continue
			}

			is_hi := idx == lvl.hovered_idx && !item.disabled
			row := ui_make_box_f(ctx, {.Hoverable, .Clickable, .Draw_Background}, "##mitem_%d_%d", li, idx)
			row.role = .Menuitem
			row.aria.label = ui_frame_string(ctx, item.label)
			row.aria.disabled = item.disabled
			row.aria.selected = is_hi
			row.a11y_id = a11y.NODE_MENU_ITEM_BASE + u64(li * 100 + idx)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.padding = {6.0, 0, 6.0, 0}
			row.style.gap = 6.0
			row.style.border_radius = {MENU_ITEM_RAD_DP, MENU_ITEM_RAD_DP, MENU_ITEM_RAD_DP, MENU_ITEM_RAD_DP}
			row.style.cursor = item.disabled ? .Default : .Pointer
			row.style.background_color = is_hi ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}

			txt_col := theme.text_color
			if item.disabled {
				txt_col = color_lerp(theme.text_muted_color, theme.surface_color, 0.50)
			} else if item.danger {
				txt_col = theme.status_red
			}

			ui_push_parent(ctx, row)

			// Left slot (`14dp`): Checkmark / Radio dot / Lucide icon
			slot := ui_make_box_f(ctx, {.No_Touchy}, "##mslot_%d_%d", li, idx)
			slot.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			if item.checked {
				slot.icon = item.radio ? .Radio_Dot : .Check
				slot.icon_size = 13.0
				slot.icon_color = theme.accent_color
			} else if item.icon != .None {
				slot.icon = item.icon
				slot.icon_size = 13.0
				slot.icon_color = item.danger ? theme.status_red : theme.text_muted_color
			}

			// Optional 3-stripe theme palette swatch with rounded outer caps & crisp top-layer `1px` border
			if item.has_swatch {
				sw := ui_make_box_f(ctx, {.Clip, .No_Touchy}, "##msw_%d_%d", li, idx)
				sw.style.size = {ui_px(24.0, 1.0), ui_px(13.0, 1.0)}
				sw.style.direction = .X
				sw.style.border_radius = {3.0, 3.0, 3.0, 3.0}
				ui_push_parent(ctx, sw)
				for ci in 0 ..< 3 {
					st := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "##mswc_%d_%d_%d", li, idx, ci)
					st.style.size = {ui_px(8.0), ui_px(13.0)}
					st.style.background_color = item.swatch[ci]
					if ci == 0 do st.style.border_radius = {3.0, 0, 0, 3.0}
					else if ci == 2 do st.style.border_radius = {0, 3.0, 3.0, 0}
				}
				sw_bd := ui_make_box_f(ctx, {.Float_X, .Float_Y, .Draw_Border, .No_Touchy}, "##mswb_%d_%d", li, idx)
				sw_bd.float_pos = {0, 0}
				sw_bd.style.size = {ui_px(24.0), ui_px(13.0)}
				sw_bd.style.border_radius = {3.0, 3.0, 3.0, 3.0}
				sw_bd.style.border_color = theme.divider_color
				sw_bd.style.border_width = 1.0
				ui_pop_parent(ctx)
			}

			lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##mlbl_%d_%d", li, idx)
			lbl.text = ui_frame_string(ctx, item.label)
			lbl.style.size = {ui_grow(1.0, 0.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
			lbl.style.font = {size_dp = 11.0}
			lbl.style.text_color = txt_col
			lbl.style.text_align = .Center_Left

			if item.submenu_id != .None {
				chev := ui_make_box_f(ctx, {.No_Touchy}, "##mchev_%d_%d", li, idx)
				chev.icon = .Chevron_Right
				chev.icon_size = 13.0
				chev.icon_color = theme.text_muted_color
				chev.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			} else if len(item.shortcut) > 0 {
				sc := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##msc_%d_%d", li, idx)
				sc.text = ui_frame_string(ctx, format_shortcut(m.platform, item.shortcut))
				sc.style.size = {ui_text_sz(2.0, 1.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
				sc.style.font = {size_dp = 9.5}
				sc.style.text_color = theme.text_muted_color
				sc.style.text_align = .Center_Right
			}

			ui_pop_parent(ctx) // row
		}
		if need_scroll {
			ui_scroll_end(ctx)
		}
		ui_pop_parent(ctx) // panel
	}
}

@(private)
schedule_menu_wakeup :: proc(m: ^Menu_State, wakeup_at_s, now_s: f64) {
	if wakeup_at_s <= now_s do return
	if m.scheduled_wakeup_at_s > 0 && abs(m.scheduled_wakeup_at_s - wakeup_at_s) < 0.015 {
		return
	}
	m.scheduled_wakeup_at_s = wakeup_at_s
	ms := int(math.round((wakeup_at_s - now_s) * 1000.0))
	m.pending_wakeup_ms = clamp(ms, 10, 200)
}

@(private)
sync_child_submenu :: proc(
	m: ^Menu_State,
	parent_level: int,
	item_idx: int,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
) {
	parent := &m.levels[parent_level]
	child_idx := parent_level + 1
	if child_idx >= MENU_MAX_LEVELS do return

	sub_id := Menu_Submenu_Id.None
	if item_idx >= 0 && item_idx < len(parent.items) {
		it := parent.items[item_idx]
		if !it.separator && !it.disabled {
			sub_id = it.submenu_id
		}
	}

	if sub_id == .None {
		for k := child_idx; k < MENU_MAX_LEVELS; k += 1 {
			m.levels[k].open = false
			m.levels[k].items_id = 0
			m.levels[k].hovered_idx = -1
			m.levels[k].safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1}
			clear_menu_level_items(&m.levels[k])
		}
		parent.safe_tri.has_open_submenu = false
		return
	}

	child := &m.levels[child_idx]
	key := (u64(child_idx) << 32) | u64(sub_id)
	is_new_instance := !child.open || child.items_id != key

	if is_new_instance {
		for k := child_idx + 1; k < MENU_MAX_LEVELS; k += 1 {
			m.levels[k].open = false
			m.levels[k].items_id = 0
			clear_menu_level_items(&m.levels[k])
		}
		clear_menu_level_items(child)
		populate_submenu_items(child, sub_id, theme_id, backdrop, rail_collapsed, m.context_session_id, false, catalog, m.platform)
		child.open = true
		child.items_id = key
		child.open_time_s = now_s
		child.hovered_idx = -1
		child.pending_hover_idx = -1
		child.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = m.last_cursor, aim_timestamp_s = now_s}

		row_y := menu_item_y(m, parent_level, item_idx)
		child.rect, child.on_left = layout_menu_rect(
			child.items[:],
			Vec2{parent.rect.x1 - 2.0, row_y - MENU_PADDING_DP},
			win_w,
			win_h,
			is_submenu = true,
			parent_rect = parent.rect,
			has_search = false,
		)
	}

	parent.safe_tri.active_parent_idx = item_idx
	parent.safe_tri.has_open_submenu = true
	parent.safe_tri.submenu_on_left = child.on_left
	parent.safe_tri.submenu_rect = child.rect
	parent.safe_tri.aim_point = m.last_cursor
	parent.safe_tri.aim_timestamp_s = now_s
}

@(private)
populate_submenu_items :: proc(
	lvl: ^Menu_Level,
	sub_id: Menu_Submenu_Id,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	session_id: string,
	is_pinned: bool,
	catalog: ^Theme_Catalog,
	platform: proto.Platform_Kind = .Unknown,
) {
	clear_menu_level_items(lvl)
	push :: proc(lvl: ^Menu_Level, item: Menu_Item) {
		it := item
		if len(it.label) > 0 do it.label = strings.clone(it.label)
		if len(it.shortcut) > 0 do it.shortcut = strings.clone(it.shortcut)
		if len(it.action.arg_str) > 0 do it.action.arg_str = strings.clone(it.action.arg_str)
		append(&lvl.items, it)
	}
	push_theme :: proc(lvl: ^Menu_Level, t: Theme, active_id: string) {
		push(lvl, Menu_Item{
			label      = t.name,
			checked    = active_id == t.id,
			radio      = true,
			has_swatch = true,
			swatch     = {t.background, t.surface_color, t.accent_color},
			action     = {kind = .Set_Theme, arg_str = t.id},
		})
	}

	switch sub_id {
	case .None:
		return

	case .Root_Quick:
		push(lvl, Menu_Item{label = "新建会话 / New Session", shortcut = "⌘N", icon = .Plus, action = {kind = .New_Session}})
		push(lvl, Menu_Item{label = "命令面板 / Command Palette", shortcut = "⌘K", icon = .Command, action = {kind = .Open_Command_Palette}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "主题外观 / Switch Theme", icon = .Palette, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = "系统背板 / Backdrop", icon = .Layers, submenu_id = .Sub_Backdrop})
		push(lvl, Menu_Item{label = "分屏窗格 / Split Pane", icon = .Columns_2, submenu_id = .Sub_Split})
		push(lvl, Menu_Item{label = "添加视图 / Add View", icon = .Plus, submenu_id = .Sub_Add_View})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "工作区视图 / Workspace", icon = .Panel_Left, submenu_id = .Sub_Workspace})
		push(lvl, Menu_Item{label = "切换到经典模式 / Classic", shortcut = "F5", icon = .Globe, action = {kind = .Toggle_Classic}})

	case .Root_Board2:
		push(lvl, Menu_Item{label = "Copy", shortcut = "⌘C", icon = .Copy})
		push(lvl, Menu_Item{label = "Quote in reply", shortcut = "⌥⌘Q", icon = .Quote})
		push(lvl, Menu_Item{label = "Comment on line…", shortcut = "⌘/", icon = .Message_Square})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "分屏窗格 / Split Pane", icon = .Columns_2, submenu_id = .Sub_Split})
		push(lvl, Menu_Item{label = "主题外观 / Switch Theme", icon = .Palette, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = "添加视图 / Add View", icon = .Plus, submenu_id = .Sub_Add_View})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "Blame line", icon = .Git_Commit, disabled = true})
		push(lvl, Menu_Item{label = "Open in Classic", shortcut = "F5", icon = .Globe, action = {kind = .Toggle_Classic}})
		push(lvl, Menu_Item{label = "Revert change…", icon = .Undo, danger = true})

	case .Root_Add_View, .Sub_Add_View:
		push(lvl, Menu_Item{label = "Files", icon = .Folder, action = {kind = .Open_Pane_View, pane = .Files}})
		push(lvl, Menu_Item{label = "Terminals", icon = .Terminal, action = {kind = .Open_Pane_View, pane = .Terminals}})
		push(lvl, Menu_Item{label = "Changes", icon = .Git_Compare, action = {kind = .Open_Pane_View, pane = .Changes}})
		push(lvl, Menu_Item{label = "Session Info", icon = .Activity, action = {kind = .Open_Pane_View, pane = .Session_Info}})
		push(lvl, Menu_Item{label = "Session Settings", icon = .Settings, action = {kind = .Open_Pane_View, pane = .Session_Settings}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "Things here", icon = .Layers, submenu_id = .Sub_Things})

	case .Sub_Things:
		push(lvl, Menu_Item{label = "Glass spec.md", icon = .File_Text, action = {kind = .Open_Pane_View, pane = .Markdown}})
		push(lvl, Menu_Item{label = "Menu flow (Canvas)", icon = .Pencil, action = {kind = .Open_Pane_View, pane = .Canvas}})
		push(lvl, Menu_Item{label = "Frame budget (Widget)", icon = .App_Window, action = {kind = .Open_Pane_View, pane = .Html_Widget}})

	case .Sub_Split:
		push(lvl, Menu_Item{label = "Split Right", shortcut = "⌘\\", icon = .Columns_2, action = {kind = .Split_Pane_Right}})
		push(lvl, Menu_Item{label = "Split Down", shortcut = "⇧⌘\\", icon = .Layers, action = {kind = .Split_Pane_Right}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "Zoom the pane", shortcut = "⌘; Z", icon = .Maximize, action = {kind = .Toggle_Zoom_Pane}})
		push(lvl, Menu_Item{label = "Close the pane", shortcut = "⌘W", icon = .X})

	case .Root_Session:
		push(lvl, Menu_Item{label = "Open Session Settings", icon = .Settings, action = {kind = .Open_Pane_View, pane = .Session_Settings}})
		push(lvl, Menu_Item{
			label   = is_pinned ? "取消置顶 / Unpin" : "置顶会话 / Pin Session",
			icon    = .Pin,
			checked = is_pinned,
			action  = {kind = .Pin_Session, arg_str = session_id, arg_bool = !is_pinned},
		})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "主题外观 / Theme", icon = .Palette, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = "系统背板 / Backdrop", icon = .Layers, submenu_id = .Sub_Backdrop})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{
			label  = "归档会话 / Archive",
			icon   = .Archive,
			danger = true,
			action = {kind = .Archive_Session, arg_str = session_id, arg_bool = true},
		})

	case .Sub_Theme:
		for cid in CORE_THEME_CYCLE {
			if t, ok := theme_catalog_find(catalog, cid); ok {
				push_theme(lvl, t, theme_id)
			}
		}
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "深色主题 / Dark (28)", icon = .Moon, submenu_id = .Sub_Theme_Dark})
		push(lvl, Menu_Item{label = "浅色主题 / Light (15)", icon = .Sun, submenu_id = .Sub_Theme_Light})

	case .Sub_Theme_Dark:
		for p in catalog.palettes {
			if !p.is_dark do continue
			push_theme(lvl, p, theme_id)
		}

	case .Sub_Theme_Light:
		for p in catalog.palettes {
			if p.is_dark do continue
			push_theme(lvl, p, theme_id)
		}

	case .Sub_Backdrop:
		if platform != .MacOS {
			push(lvl, Menu_Item{label = "Mica (Windows 11)", checked = backdrop == .Mica, radio = true, action = {kind = .Set_Backdrop, backdrop = .Mica}})
		}
		push(lvl, Menu_Item{label = "Acrylic (Translucent)", checked = backdrop == .Acrylic, radio = true, action = {kind = .Set_Backdrop, backdrop = .Acrylic}})
		if platform != .Windows {
			push(lvl, Menu_Item{label = "Vibrancy (macOS)", checked = backdrop == .Vibrancy, radio = true, action = {kind = .Set_Backdrop, backdrop = .Vibrancy}})
		}
		push(lvl, Menu_Item{label = "Opaque / None", checked = backdrop == .None, radio = true, action = {kind = .Set_Backdrop, backdrop = .None}})

	case .Sub_Workspace:
		push(lvl, Menu_Item{label = rail_collapsed ? "展开侧边栏 / Expand Rail" : "折叠侧边栏 / Collapse Rail", icon = .Panel_Left, action = {kind = .Toggle_Rail}})
		push(lvl, Menu_Item{label = "收件箱 / Open Inbox", icon = .Inbox, action = {kind = .Open_Inbox}})
		push(lvl, Menu_Item{label = "Home 启动器", icon = .Pi_Logo, action = {kind = .Open_Home}})
		push(lvl, Menu_Item{label = "设置中心 / Settings", shortcut = "⌘,", icon = .Settings, action = {kind = .Open_Settings}})
		push(lvl, Menu_Item{label = "插件管理 / Plugins", icon = .Puzzle, action = {kind = .Open_Plugins}})
	}
}

@(private)
clear_menu_level_items :: proc(lvl: ^Menu_Level) {
	for &it in lvl.items {
		if len(it.label) > 0 do delete(it.label)
		if len(it.shortcut) > 0 do delete(it.shortcut)
		if len(it.action.arg_str) > 0 do delete(it.action.arg_str)
	}
	clear(&lvl.items)
}

@(private)
menu_item_y :: proc(m: ^Menu_State, level_idx, target_idx: int) -> f32 {
	lvl := &m.levels[level_idx]
	y := lvl.rect.y0 + MENU_PADDING_DP
	if level_idx == 0 && m.show_search {
		y += MENU_SEARCH_HEIGHT_DP
	}
	for it, idx in lvl.items {
		if idx == target_idx do return y
		y += it.separator ? 9.0 : MENU_ITEM_HEIGHT_DP
	}
	return y
}

@(private)
menu_hit_item_index :: proc(m: ^Menu_State, level_idx: int, pos: Vec2) -> int {
	lvl := &m.levels[level_idx]
	if !rect_contains(lvl.rect, pos) do return -1
	y := lvl.rect.y0 + MENU_PADDING_DP
	if level_idx == 0 && m.show_search {
		y += MENU_SEARCH_HEIGHT_DP
	}
	for it, idx in lvl.items {
		h := it.separator ? f32(9.0) : MENU_ITEM_HEIGHT_DP
		if pos.y >= y && pos.y < y + h {
			return it.separator ? -1 : idx
		}
		y += h
	}
	return -1
}

@(private)
layout_menu_rect :: proc(items: []Menu_Item, anchor: Vec2, win_w, win_h: f32, is_submenu: bool, parent_rect: Rect, has_search: bool) -> (r: Rect, on_left: bool) {
	total_h: f32 = MENU_PADDING_DP * 2.0 + (has_search ? MENU_SEARCH_HEIGHT_DP : 0.0)
	max_w: f32 = MENU_MIN_WIDTH_DP
	for it in items {
		if it.separator {
			total_h += 9.0
		} else {
			total_h += MENU_ITEM_HEIGHT_DP
			lw := fallback_measure_text(it.label, 11.0, false) + (it.has_swatch ? 84.0 : 58.0)
			if len(it.shortcut) > 0 {
				lw += fallback_measure_text(it.shortcut, 9.5, false) + 18.0
			}
			if lw > max_w do max_w = min(lw, 310.0)
		}
	}

	x := anchor.x
	y := anchor.y
	if is_submenu {
		if x + max_w > win_w - 8.0 {
			x = parent_rect.x0 - max_w + 2.0
			on_left = true
		}
	} else {
		if x + max_w > win_w - 8.0 {
			x = max(8.0, win_w - max_w - 8.0)
			on_left = true
		}
	}
	max_h := is_submenu ? min(440.0, max(160.0, win_h - 48.0)) : max(160.0, win_h - 48.0)
	total_h = min(total_h, max_h)
	if y + total_h > win_h - 8.0 {
		y = max(8.0, win_h - total_h - 8.0)
	}
	x = max(8.0, x)
	y = max(8.0, y)
	return Rect{x, y, x + max_w, y + total_h}, on_left
}

// ============================================================================
// Dropdown Popup (`layer = 1005`, `(0.5, 0)` `100ms` reveal, `8dp` glass)
// ============================================================================

Dropdown_Kind :: enum u8 {
	None = 0,
	Model,
	Thinking,
	Send_Mode,
	Project,
}

Dropdown_Option :: struct {
	label:    string,
	note:     string,
	shortcut: string,
	icon:     Icon_Kind,
	selected: bool,
	action:   Menu_Action,
}

Dropdown_State :: struct {
	open:        bool,
	kind:        Dropdown_Kind,
	open_time_s: f64,
	rect:        Rect,
	anchor_rect: Rect,
	options:     [dynamic]Dropdown_Option,
}

@(private)
dropdown_clear_options :: proc(dd: ^Dropdown_State) {
	for &opt in dd.options {
		if len(opt.label) > 0 do delete(opt.label)
		if len(opt.note) > 0 do delete(opt.note)
		if len(opt.shortcut) > 0 do delete(opt.shortcut)
		if len(opt.action.arg_str) > 0 do delete(opt.action.arg_str)
	}
	clear(&dd.options)
}

@(private)
dropdown_append_opt :: proc(dd: ^Dropdown_State, opt: Dropdown_Option) {
	owned := opt
	if len(opt.label) > 0 do owned.label = strings.clone(opt.label)
	if len(opt.note) > 0 do owned.note = strings.clone(opt.note)
	if len(opt.shortcut) > 0 do owned.shortcut = strings.clone(opt.shortcut)
	if len(opt.action.arg_str) > 0 do owned.action.arg_str = strings.clone(opt.action.arg_str)
	append(&dd.options, owned)
}

dropdown_destroy :: proc(dd: ^Dropdown_State) {
	dropdown_clear_options(dd)
	delete(dd.options)
}

dropdown_close :: proc(dd: ^Dropdown_State) {
	dd.open = false
	dd.kind = .None
	dropdown_clear_options(dd)
}

dropdown_open :: proc(
	dd: ^Dropdown_State,
	kind: Dropdown_Kind,
	anchor_rect: Rect,
	win_w, win_h: f32,
	now_s: f64,
	active_val: string,
	store: ^proto.Stream_Store = nil,
	i18n: ^I18n_State = nil,
	active_mode: proto.Send_Mode = .Steer,
) {
	if dd.open && dd.kind == kind {
		dropdown_close(dd)
		return
	}
	dropdown_clear_options(dd)
	dd.open = true
	dd.kind = kind
	dd.open_time_s = now_s
	dd.anchor_rect = anchor_rect

	switch kind {
	case .None:
	case .Model:
		dropdown_append_opt(dd, Dropdown_Option{label = "Claude Opus 5.5", note = "200K", icon = .Cpu, selected = active_val == "Claude Opus 5.5", action = {kind = .Set_Model, arg_str = "Claude Opus 5.5"}})
		dropdown_append_opt(dd, Dropdown_Option{label = "Claude Sonnet 5.5", note = "200K", icon = .Cpu, selected = active_val == "Claude Sonnet 5.5", action = {kind = .Set_Model, arg_str = "Claude Sonnet 5.5"}})
		dropdown_append_opt(dd, Dropdown_Option{label = "Claude Haiku 5.5", note = "200K", icon = .Cpu, selected = active_val == "Claude Haiku 5.5", action = {kind = .Set_Model, arg_str = "Claude Haiku 5.5"}})
		dropdown_append_opt(dd, Dropdown_Option{label = "GPT-5", note = "400K", icon = .Cpu, selected = active_val == "GPT-5", action = {kind = .Set_Model, arg_str = "GPT-5"}})
		dropdown_append_opt(dd, Dropdown_Option{label = "Gemini 2.5 Pro", note = "1M", icon = .Cpu, selected = active_val == "Gemini 2.5 Pro", action = {kind = .Set_Model, arg_str = "Gemini 2.5 Pro"}})
	case .Thinking:
		for lvl in ([5]string{"Off", "Low", "Medium", "High", "Max"}) {
			dropdown_append_opt(dd, Dropdown_Option{label = lvl, icon = .Brain, selected = active_val == lvl, action = {kind = .Set_Thinking, arg_str = lvl}})
		}
	case .Send_Mode:
		steer_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Steer) : "Steer"
		steer_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Steer_Desc) : "Steer the current turn"
		fu_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Follow_Up) : "Queue"
		fu_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Follow_Up_Desc) : "Queue for after this turn"
		chat_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Chat) : "Chat"
		chat_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Chat_Desc) : "Send to people without waking Pi"
		dropdown_append_opt(dd, Dropdown_Option{label = steer_lbl, note = steer_desc, shortcut = "⏎", icon = .Send, selected = active_mode == .Steer, action = {kind = .Set_Send_Mode, send_mode = .Steer}})
		dropdown_append_opt(dd, Dropdown_Option{label = fu_lbl, note = fu_desc, icon = .Clock, selected = active_mode == .Follow_Up, action = {kind = .Set_Send_Mode, send_mode = .Follow_Up}})
		dropdown_append_opt(dd, Dropdown_Option{label = chat_lbl, note = chat_desc, icon = .Users, selected = active_mode == .Chat, action = {kind = .Set_Send_Mode, send_mode = .Chat}})
	case .Project:
		if store != nil {
			for proj in store.projects {
				if proj.archived do continue
				dropdown_append_opt(dd, Dropdown_Option{
					label    = len(proj.name) > 0 ? proj.name : proj.id,
					icon     = .Folder,
					selected = len(active_val) > 0 && active_val == proj.id,
					action   = {kind = .Set_Start_Project, arg_str = proj.id},
				})
			}
		}
		no_proj_lbl := i18n != nil ? i18n_tr(i18n, .Start_No_Project) : "No project"
		dropdown_append_opt(dd, Dropdown_Option{
			label    = no_proj_lbl,
			icon     = .Message_Square,
			selected = len(active_val) == 0,
			action   = {kind = .Set_Start_Project, arg_str = ""},
		})
	}

	w := max(rect_w(anchor_rect), 240.0)
	h := MENU_PADDING_DP * 2.0 + f32(len(dd.options)) * 26.0
	x := clamp(anchor_rect.x0, 8.0, max(8.0, win_w - w - 8.0))
	y := anchor_rect.y1 + 4.0
	if y + h > win_h - 8.0 {
		y = max(8.0, anchor_rect.y0 - h - 4.0)
	}
	dd.rect = Rect{x, y, x + w, y + h}
}

dropdown_build_ui :: proc(dd: ^Dropdown_State, ctx: ^UI_Context, theme: ^Theme) -> (chosen: bool, act: Menu_Action, dismissed: bool) {
	if !dd.open do return

	ui_push_layer(ctx, LAYER_DROPDOWN)
	defer ui_pop_layer(ctx)

	// Full-viewport transparent `.Mouse_Sink` catches hovers/clicks outside dropdown (`W-NEW-01`)
	scrim := ui_make_box_s(ctx, "###UI__DropdownScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(ctx.win_w, 1.0), ui_px(ctx.win_h, 1.0)}
	_ = ui_signal_from_box(ctx, scrim)

	if ctx.mouse_pressed[1] && !rect_contains(dd.rect, ctx.mouse) && !rect_contains(dd.anchor_rect, ctx.mouse) {
		ctx.active_key = {}
		dismissed = true
		return
	}

	panel := ui_make_box_s(ctx, fmt.tprintf("###UI__Dropdown_%d", int(dd.kind)), {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.float_pos = {dd.rect.x0, dd.rect.y0}
	panel.style.size = {ui_px(rect_w(dd.rect), 1.0), ui_px(rect_h(dd.rect), 1.0)}
	panel.style.direction = .Y
	panel.style.padding = {MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP}
	panel.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	panel.style.border_color = theme.divider_color
	panel.style.border_width = 1.0
	panel.style.shadow = UI_Shadow{offset = {0, 4.0}, blur_radius = 12.0, color = Color{0, 0, 0, theme.is_dark ? 0.35 : 0.16}}
	ui_set_backdrop_blur(ctx, panel, theme.surface_color, MENU_BLUR_SIGMA_DP, MENU_GLASS_ALPHA)
	panel.first_time_touched = dd.open_time_s
	_ = ui_popup_reveal(ctx, panel, Vec2{0.5, 0.0}, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(ctx, panel)
	for opt, i in dd.options {
		row := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##dd_opt_%d", i)
		row.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.padding = {6.0, 0, 6.0, 0}
		row.style.gap = 6.0
		row.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		row.style.cursor = .Pointer
		sig := ui_signal_from_box(ctx, row)
		row.style.background_color = color_with_alpha(theme.overlay_tint_color, 0.12 * row.hot_t)
		if sig.clicked {
			chosen = true
			act = opt.action
			if len(act.arg_str) > 0 {
				act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
			}
		}

		ui_push_parent(ctx, row)
		sl := ui_make_box_f(ctx, {.No_Touchy}, "##dd_sl_%d", i)
		sl.style.size = {ui_px(14.0), ui_px(14.0)}
		if opt.selected {
			sl.icon = .Check
			sl.icon_size = 13.0
			sl.icon_color = theme.accent_color
		} else if opt.icon != .None {
			sl.icon = opt.icon
			sl.icon_size = 13.0
			sl.icon_color = theme.text_muted_color
		}
		l := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##dd_l_%d", i)
		l.text = ui_frame_string(ctx, opt.label)
		l.style.size = {ui_grow(1.0, 0.0), ui_px(24.0)}
		l.style.font = {size_dp = 11.0}
		l.style.text_color = theme.text_color
		if len(opt.note) > 0 {
			n := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##dd_n_%d", i)
			n.text = ui_frame_string(ctx, opt.note)
			n.style.size = {ui_text_sz(2.0, 1.0), ui_px(24.0)}
			n.style.font = {size_dp = 9.5}
			n.style.text_color = theme.text_muted_color
		}
		if len(opt.shortcut) > 0 {
			s := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##dd_s_%d", i)
			s.text = ui_frame_string(ctx, opt.shortcut)
			s.style.size = {ui_text_sz(2.0, 1.0), ui_px(24.0)}
			s.style.font = {size_dp = 9.5}
			s.style.text_color = theme.text_muted_color
		}
		ui_pop_parent(ctx)
	}
	ui_pop_parent(ctx)
	return
}

// ============================================================================
// Board 3: Unified Search & `⌘K` Command Palette (`layer = 1002`)
// ============================================================================

PALETTE_WIDTH_DP      :: f32(560.0)
PALETTE_CORNER_RAD_DP :: f32(10.0)
PALETTE_INPUT_H_DP    :: f32(44.0)
PALETTE_ITEM_H_DP     :: f32(34.0)
PALETTE_HIT_H_DP      :: f32(58.0)
PALETTE_MAX_VISIBLE   :: 8

Palette_Page :: enum u8 {
	Root = 0,
	Search_Messages,
	Switch_Session,
	Change_Model,
	Switch_Theme,
	Thinking_Level,
}

palette_page_label :: proc(pg: Palette_Page) -> string {
	switch pg {
	case .Root:            return ""
	case .Search_Messages: return "Search messages"
	case .Switch_Session:  return "Switch session"
	case .Change_Model:    return "Change model"
	case .Switch_Theme:    return "Switch theme"
	case .Thinking_Level:  return "Thinking level"
	}
	return ""
}

Palette_Entry :: struct {
	group:       string,
	title:       string,
	subtitle:    string,
	shortcut:    string,
	icon:        Icon_Kind,
	is_hit:      bool,
	hit_author:  string,
	hit_session: string,
	hit_time:    string,
	hit_avatar:  Color,
	has_swatch:  bool,
	swatch:      [3]Color,
	is_checked:  bool,
	subpage:     Palette_Page, // non-.Root pushes breadcrumb chip!
	action:      Menu_Action,
}

Palette_Hit_Draw :: struct {
	text:      string,
	query:     string,
	color:     Color,
	highlight: Color,
	font_size: f32,
	is_bold:   bool,
}

@(private)
palette_highlight_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Palette_Hit_Draw)(box.custom_user)
	if d == nil || len(d.text) == 0 do return
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	fs := d.font_size * box.draw_scale
	ty := r.y0 + max(0.0, (rect_h(r) - fs) * 0.5 - 0.25)
	col := color_with_alpha(d.color, d.color.a * box.draw_opacity)
	hi := color_with_alpha(d.highlight, d.highlight.a * box.draw_opacity)
	// Ellipsize long summaries cleanly before highlighted draw so text never hard-clips mid-glyph (`M-40`, `W-NEW-04`)
	disp := ellipsize_text(d.text, max(0.0, rect_w(r)), fs, false, ctx.measure_fn, ctx.measure_ud, d.is_bold)
	dl_push_highlighted_text(ctx, dl, r.x0, ty, disp, d.query, fs, col, hi, clip, d.is_bold)
}

Command_Palette :: struct {
	open:             bool,
	open_time_s:      f64,
	page_stack:       [dynamic]Palette_Page,
	query:            ime.Text_Buffer,
	selected_idx:     int,
	panel_rect:       Rect,
	input_rect:       Rect,
	entries:          [dynamic]Palette_Entry,
	saved_theme_id:   string,
	previewing_theme: bool,
	input_draw_data:  Text_Input_Draw_Data,
	hl_draws:         [dynamic]Palette_Hit_Draw,
}

palette_destroy :: proc(p: ^Command_Palette) {
	ime.text_buffer_destroy(&p.query)
	palette_clear_entries(p)
	delete(p.entries)
	delete(p.page_stack)
	delete(p.hl_draws)
	if len(p.saved_theme_id) > 0 {
		delete(p.saved_theme_id)
		p.saved_theme_id = ""
	}
}

palette_open :: proc(p: ^Command_Palette, now_s: f64, current_theme_id: string, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, initial_page: Palette_Page = .Root) {
	p.open = true
	p.open_time_s = now_s
	clear(&p.page_stack)
	if initial_page != .Root {
		append(&p.page_stack, initial_page)
	}
	ime.text_buffer_clear(&p.query)
	p.selected_idx = 0
	p.previewing_theme = false
	if len(p.saved_theme_id) > 0 do delete(p.saved_theme_id)
	p.saved_theme_id = strings.clone(current_theme_id)
	palette_rebuild_entries(p, store, catalog)
}

palette_push_page :: proc(p: ^Command_Palette, pg: Palette_Page, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) {
	if pg == .Root do return
	append(&p.page_stack, pg)
	ime.text_buffer_clear(&p.query)
	p.selected_idx = 0
	palette_rebuild_entries(p, store, catalog)
}

palette_pop_page :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) -> bool {
	if len(p.page_stack) == 0 do return false
	pop(&p.page_stack)
	ime.text_buffer_clear(&p.query)
	p.selected_idx = 0
	palette_rebuild_entries(p, store, catalog)
	return true
}

palette_close :: proc(p: ^Command_Palette) -> (restore_theme_id: string) {
	p.open = false
	clear(&p.page_stack)
	ime.text_buffer_clear(&p.query)
	if p.previewing_theme && len(p.saved_theme_id) > 0 {
		p.previewing_theme = false
		return p.saved_theme_id
	}
	p.previewing_theme = false
	return ""
}

palette_is_animating :: proc(p: ^Command_Palette, now_s: f64) -> bool {
	return p.open && (now_s - p.open_time_s) < POPUP_REVEAL_DURATION_S
}

palette_current_page :: proc(p: ^Command_Palette) -> Palette_Page {
	if len(p.page_stack) == 0 do return .Root
	return p.page_stack[len(p.page_stack) - 1]
}

palette_rebuild_entries :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) {
	palette_clear_entries(p)
	q_raw := ime.text_buffer_string(&p.query)
	q := strings.to_lower(q_raw, context.temp_allocator)
	pg := palette_current_page(p)

	add_entry :: proc(p: ^Command_Palette, q: string, e: Palette_Entry) {
		if len(q) > 0 {
			lt := strings.to_lower(e.title, context.temp_allocator)
			ls := strings.to_lower(e.subtitle, context.temp_allocator)
			lh := strings.to_lower(e.hit_session, context.temp_allocator)
			if !strings.contains(lt, q) && !strings.contains(ls, q) && !strings.contains(lh, q) {
				return
			}
		}
		ne := e
		if len(ne.group) > 0 do ne.group = strings.clone(ne.group)
		if len(ne.title) > 0 do ne.title = strings.clone(ne.title)
		if len(ne.subtitle) > 0 do ne.subtitle = strings.clone(ne.subtitle)
		if len(ne.shortcut) > 0 do ne.shortcut = strings.clone(ne.shortcut)
		if len(ne.hit_author) > 0 do ne.hit_author = strings.clone(ne.hit_author)
		if len(ne.hit_session) > 0 do ne.hit_session = strings.clone(ne.hit_session)
		if len(ne.hit_time) > 0 do ne.hit_time = strings.clone(ne.hit_time)
		if len(ne.action.arg_str) > 0 do ne.action.arg_str = strings.clone(ne.action.arg_str)
		append(&p.entries, ne)
	}

	Message_Sample :: struct {
		author, session, at, body: string,
		av: Color,
	}
	msg_hits := [?]Message_Sample{
		{"Lin", "WebGPU frosted glass pass", "14:02", "亮色 glass_blur.wgsl 发灰是因为缺少 Rec.709 亮度抬升，backdrop_lift = 0.40 后 Light glass 清晰通透。", PI_CORAL},
		{"Pi", "Glass-Odin v1.0 渲染核验", "14:32", "已完成 Glass-Odin 三层毛玻璃管线验证：L3 glass 面板叠加 1px 顶部高光棱线并严格先 .Capture 再绘制阴影。", PI_AQUA},
		{"Click", "安全三角容差调参", "昨天 17:20", "glass 3级级联菜单安全三角超时调至 200 ms，并补充单次 wakeup 定时器，斜移误切率归零。", PI_SKY},
		{"blur-bench", "σ=8dp 模糊核基准", "昨天 15:41", "4K@2x 下 glass_blur.wgsl 双 Pass 高斯模糊总耗时 0.14 ms，p99 为 0.21 ms。", PI_GOLD},
		{"Pi", "⌘K 面板合并 b525f59", "11:06", "侧栏 Search 与 ⌘K 合并为统一命令面板，Search messages 作为面包屑二级页支持跨会话命中。", PI_AQUA},
	}

	switch pg {
	case .Search_Messages:
		for h in msg_hits {
			add_entry(p, q, Palette_Entry{
				group       = "Messages",
				title       = h.body,
				is_hit      = true,
				hit_author  = h.author,
				hit_session = h.session,
				hit_time    = h.at,
				hit_avatar  = h.av,
				action      = {kind = .Select_Session, arg_str = len(store.sessions) > 0 ? store.sessions[0].id : ""},
			})
		}

	case .Switch_Theme:
		for t in catalog.palettes {
			add_entry(p, q, Palette_Entry{
				group      = t.is_dark ? "Dark Themes" : "Light Themes",
				title      = t.name,
				subtitle   = t.is_dark ? "Dark" : "Light",
				has_swatch = true,
				swatch     = {t.background, t.surface_color, t.accent_color},
				is_checked = t.id == p.saved_theme_id,
				action     = {kind = .Set_Theme, arg_str = t.id},
			})
		}

	case .Change_Model:
		models := [?][2]string{
			{"Claude Opus 5.5", "Anthropic · 200K"},
			{"Claude Sonnet 5.5", "Anthropic · 200K"},
			{"Claude Haiku 5.5", "Anthropic · 200K"},
			{"GPT-5", "OpenAI · 400K"},
			{"Gemini 2.5 Pro", "Google · 1M"},
		}
		for m in models {
			add_entry(p, q, Palette_Entry{
				group    = "Models",
				title    = m[0],
				subtitle = m[1],
				icon     = .Cpu,
				action   = {kind = .Set_Model, arg_str = m[0]},
			})
		}

	case .Thinking_Level:
		for lvl in ([5]string{"Off", "Low", "Medium", "High", "Max"}) {
			add_entry(p, q, Palette_Entry{
				group  = "Thinking Level",
				title  = lvl,
				icon   = .Brain,
				action = {kind = .Set_Thinking, arg_str = lvl},
			})
		}

	case .Switch_Session:
		for row in store.sessions {
			if row.archived do continue
			title := len(row.title) > 0 ? row.title : row.id
			add_entry(p, q, Palette_Entry{
				group    = "Sessions",
				title    = title,
				subtitle = len(row.project_name) > 0 ? row.project_name : "Session",
				icon     = .Message_Square,
				action   = {kind = .Select_Session, arg_str = row.id},
			})
		}

	case .Root:
		// Priority-ranked Commands
		add_entry(p, q, Palette_Entry{group = "Commands", title = "New session", subtitle = "新建会话", shortcut = "⌘N", icon = .Plus, action = {kind = .Open_Start}})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Search messages…", subtitle = "跨会话消息搜索", shortcut = "⇧⌘F", icon = .Search, subpage = .Search_Messages})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Switch session…", subtitle = "切换会话", shortcut = "⌘J", icon = .Message_Square, subpage = .Switch_Session})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Change model…", subtitle = "切换模型", shortcut = "⇧⌘M", icon = .Cpu, subpage = .Change_Model})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Thinking level…", subtitle = "思考深度", icon = .Brain, subpage = .Thinking_Level})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Switch theme…", subtitle = "43 套主题实时预览", icon = .Palette, subpage = .Switch_Theme})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Open inbox", subtitle = "收件箱审批", shortcut = "⇧⌘I", icon = .Inbox, action = {kind = .Open_Inbox}})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Open settings", subtitle = "全局设置中心", shortcut = "⌘,", icon = .Settings, action = {kind = .Open_Settings}})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Toggle Remastered / Classic", subtitle = "无闪烁引擎切换", shortcut = "F5", icon = .Globe, action = {kind = .Toggle_Classic}})
		add_entry(p, q, Palette_Entry{group = "Commands", title = "Hide sidebar", subtitle = "折叠/展开侧栏", shortcut = "⌘B", icon = .Panel_Left, action = {kind = .Toggle_Rail}})

		// Sessions
		sess_added := 0
		for row in store.sessions {
			if row.archived do continue
			if len(q) == 0 && sess_added >= 3 do break
			title := len(row.title) > 0 ? row.title : row.id
			add_entry(p, q, Palette_Entry{
				group    = "Sessions",
				title    = title,
				subtitle = len(row.project_name) > 0 ? row.project_name : "pi-roam-odin",
				icon     = .Message_Square,
				action   = {kind = .Select_Session, arg_str = row.id},
			})
			sess_added += 1
		}

		// Documents
		add_entry(p, q, Palette_Entry{group = "Documents", title = "Glass spec.md", subtitle = "pi-roam-odin", icon = .File_Text, action = {kind = .Open_Pane_View, pane = .Markdown}})
		add_entry(p, q, Palette_Entry{group = "Documents", title = "Menu flow", subtitle = "Canvas", icon = .Pencil, action = {kind = .Open_Pane_View, pane = .Canvas}})
		add_entry(p, q, Palette_Entry{group = "Documents", title = "Frame budget", subtitle = "HTML Widget", icon = .App_Window, action = {kind = .Open_Pane_View, pane = .Html_Widget}})

		// Cross-session Messages when typing query
		if len(q) >= 2 {
			for h in msg_hits {
				add_entry(p, q, Palette_Entry{
					group       = "Messages",
					title       = h.body,
					is_hit      = true,
					hit_author  = h.author,
					hit_session = h.session,
					hit_time    = h.at,
					hit_avatar  = h.av,
					action      = {kind = .Select_Session, arg_str = len(store.sessions) > 0 ? store.sessions[0].id : ""},
				})
			}
		}
	}

	if len(p.entries) == 0 {
		p.selected_idx = 0
	} else {
		p.selected_idx = clamp(p.selected_idx, 0, len(p.entries) - 1)
	}
}

palette_activate_selected :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) -> (closed: bool, act: Menu_Action) {
	if !p.open || p.selected_idx < 0 || p.selected_idx >= len(p.entries) {
		p.open = false
		return true, {}
	}
	ent := p.entries[p.selected_idx]
	if ent.subpage != .Root {
		palette_push_page(p, ent.subpage, store, catalog)
		return false, {}
	}
	act = ent.action
	if len(act.arg_str) > 0 {
		act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
	}
	p.previewing_theme = false
	p.open = false
	clear(&p.page_stack)
	return true, act
}

// Builds L3 Frosted Glass Command Palette (`layer = 1002`) with breadcrumb Chips & yellow substring highlights!
palette_build_ui :: proc(
	p: ^Command_Palette,
	ctx: ^UI_Context,
	theme: ^Theme,
	store: ^proto.Stream_Store,
	catalog: ^Theme_Catalog,
	ime_comp: ^ime.Composition,
	caret_out: ^ime.Caret_Rect,
) -> (activated: bool, act: Menu_Action, hovered_changed: bool, dismissed: bool) {
	if !p.open do return

	ui_push_layer(ctx, LAYER_COMMAND_PALETTE)
	defer ui_pop_layer(ctx)

	clear(&p.hl_draws)
	// Reserve enough capacity so pointers into `p.hl_draws` remain stable during this frame
	reserve(&p.hl_draws, max(len(p.entries) * 2 + 4, 32))

	pw := min(PALETTE_WIDTH_DP, max(340.0, ctx.win_w - 48.0))
	pg := palette_current_page(p)
	is_msg_page := pg == .Search_Messages
	est_list_h: f32 = 10.0
	vis_count := 0
	last_grp := ""
	for ent in p.entries {
		if vis_count >= PALETTE_MAX_VISIBLE do break
		if len(ent.group) > 0 && ent.group != last_grp && !is_msg_page {
			est_list_h += 22.0
			last_grp = ent.group
		}
		est_list_h += ent.is_hit ? PALETTE_HIT_H_DP : PALETTE_ITEM_H_DP
		vis_count += 1
	}
	if vis_count == 0 do est_list_h = 56.0
	footer_h: f32 = 32.0
	ph := min(PALETTE_INPUT_H_DP + est_list_h + footer_h + 4.0, max(240.0, ctx.win_h - 110.0))
	px := (ctx.win_w - pw) * 0.5
	py := clamp(ctx.win_h * 0.125, 48.0, 118.0)
	p.panel_rect = Rect{px, py, px + pw, py + ph}
	p.input_rect = Rect{px, py, px + pw, py + PALETTE_INPUT_H_DP}

	// Full-viewport transparent `.Mouse_Sink` blocks background hover & click-through while preserving clean `.Capture` (`W-NEW-01`)
	scrim := ui_make_box_s(ctx, "###UI__PaletteScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(ctx.win_w, 1.0), ui_px(ctx.win_h, 1.0)}
	_ = ui_signal_from_box(ctx, scrim)

	if ctx.mouse_pressed[1] && !rect_contains(p.panel_rect, ctx.mouse) {
		ctx.active_key = {}
		dismissed = true
		return
	}

	panel := ui_make_box_s(ctx, "###UI__CommandPalette", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = "Command Palette"
	panel.a11y_id = a11y.NODE_PALETTE_DIALOG
	panel.float_pos = {px, py}
	panel.style.size = {ui_px(pw, 1.0), ui_px(ph, 1.0)}
	panel.style.direction = .Y
	panel.style.border_radius = {PALETTE_CORNER_RAD_DP, PALETTE_CORNER_RAD_DP, PALETTE_CORNER_RAD_DP, PALETTE_CORNER_RAD_DP}
	panel.style.border_color = theme.divider_color
	panel.style.border_width = 1.0
	// Full-viewport scrim (`0.35`) drawn AFTER `.Capture` inside `emit_box_subtree` so Light glass stays crystal clean!
	panel.style.scrim_color = Color{0, 0, 0, 0.35}
	panel.style.shadow = UI_Shadow{
		offset      = {0, 8.0},
		blur_radius = 24.0,
		color       = Color{0, 0, 0, 0.35},
	}
	ui_set_backdrop_blur(ctx, panel, theme.surface_color, MENU_BLUR_SIGMA_DP, MENU_GLASS_ALPHA)
	panel.first_time_touched = p.open_time_s
	_ = ui_popup_reveal(ctx, panel, Vec2{0.5, 0.0}, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(ctx, panel)

	// Top `44dp` search header with Search icon, Breadcrumb Chip Stack, Input, and Close button
	hdr := ui_make_box_s(ctx, "##pal_hdr", {.Text_Input, .Focusable})
	hdr.role = .Textbox
	hdr.aria.label = "Search Commands"
	hdr.aria.value_text = ui_frame_string(ctx, ime.text_buffer_string(&p.query))
	hdr.a11y_id = a11y.NODE_PALETTE_INPUT
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(PALETTE_INPUT_H_DP, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {14.0, 0, 10.0, 0}
	hdr.style.gap = 8.0
	hdr.style.cursor = .IBeam

	ui_push_parent(ctx, hdr)
	ic := ui_make_box_s(ctx, "##pal_search_ic", {.No_Touchy})
	ic.icon = .Search
	ic.icon_size = 15.0
	ic.icon_color = theme.text_muted_color
	ic.style.size = {ui_px(16.0), ui_px(16.0)}

	// Multi-level Breadcrumb Chip Stack (`[Search messages ×]`, `[Change model ×]`, etc.)
	pop_to_idx := -1
	for crumb_pg, ci in p.page_stack {
		chip := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##pal_crumb_%d", ci)
		chip.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
		chip.style.direction = .X
		chip.style.align = {.Start, .Center}
		chip.style.padding = {8.0, 0, 5.0, 0}
		chip.style.gap = 5.0
		chip.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		chip.style.background_color = color_with_alpha(theme.accent_color, 0.22)
		chip.style.cursor = .Pointer
		csig := ui_signal_from_box(ctx, chip)
		if csig.clicked do pop_to_idx = ci

		ui_push_parent(ctx, chip)
		cl := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_cl_%d", ci)
		cl.text = ui_frame_string(ctx, palette_page_label(crumb_pg))
		cl.style.size = {ui_text_sz(4.0, 1.0), ui_px(22.0)}
		cl.style.font = {size_dp = 10.5, weight = 600}
		cl.style.text_color = theme.text_color
		cx := ui_make_box_f(ctx, {.No_Touchy}, "##pal_cx_%d", ci)
		cx.icon = .X
		cx.icon_size = 11.0
		cx.icon_color = theme.text_muted_color
		cx.style.size = {ui_px(14.0), ui_px(14.0)}
		ui_pop_parent(ctx)
	}
	if pop_to_idx >= 0 {
		resize(&p.page_stack, pop_to_idx)
		ime.text_buffer_clear(&p.query)
		palette_rebuild_entries(p, store, catalog)
	}

	ed := ui_make_box_s(ctx, "##pal_input_ed", {.Text_Input, .Clip})
	ed.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_INPUT_H_DP, 1.0)}
	ed.style.padding = {0, 14.0, 4.0, 10.0}
	ed.style.cursor = .IBeam
	ph_text := "Search commands, sessions, and documents…"
	if pg == .Search_Messages do ph_text = "Enter a word or phrase…"
	else if pg == .Switch_Theme do ph_text = "移动选择即可实时预览主题…"
	else if pg != .Root do ph_text = "Type to filter…"
	p.input_draw_data = Text_Input_Draw_Data{
		buf         = &p.query,
		comp        = ime_comp,
		theme       = theme,
		placeholder = ph_text,
		font_size   = 12.5,
		focused     = true,
		caret_out   = caret_out,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &p.input_draw_data

	xsig := ui_icon_button(ctx, theme, "##pal_close_x", .X, "Close", 22.0)
	if xsig.clicked do dismissed = true
	ui_pop_parent(ctx) // hdr

	_ = ui_divider(ctx, theme, "##pal_div_top", true, false)

	// Scrollable grouped results list (right gutter prevents scrollbar overlapping hover pills)
	q_str := ime.text_buffer_string(&p.query)
	_ = ui_scroll_begin(ctx, "##pal_list", {5.0, 5.0, 12.0, 5.0}, 1.0)
	if len(p.entries) == 0 {
		empty := ui_make_box_s(ctx, "##pal_empty", {.Draw_Text, .No_Touchy})
		empty.text = "没有匹配的命令、会话或消息 / No matches"
		empty.style.size = {ui_pct(1.0, 0.0), ui_px(40.0, 1.0)}
		empty.style.font = {size_dp = 11.5}
		empty.style.text_color = theme.text_muted_color
		empty.style.text_align = .Center
	} else {
		cur_grp := ""
		for ent, i in p.entries {
			if len(ent.group) > 0 && ent.group != cur_grp && !is_msg_page {
				cur_grp = ent.group
				gh := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_grp_%d", i)
				gh.text = ui_frame_string(ctx, ent.group)
				gh.style.size = {ui_pct(1.0, 0.0), ui_px(21.0, 1.0)}
				gh.style.padding = {9.0, 4.0, 8.0, 2.0}
				gh.style.font = {size_dp = 9.5, weight = 600}
				gh.style.text_color = theme.text_muted_color
			}

			is_sel := i == p.selected_idx
			row_h := ent.is_hit ? PALETTE_HIT_H_DP : PALETTE_ITEM_H_DP
			row := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##pal_row_%d", i)
			row.role = .Option
			row.aria.label = ui_frame_string(ctx, ent.title)
			row.aria.selected = is_sel
			row.a11y_id = a11y.NODE_PALETTE_ITEM_BASE + u64(i)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, ent.is_hit ? .Start : .Center}
			row.style.padding = ent.is_hit ? [4]f32{10.0, 8.0, 10.0, 8.0} : [4]f32{9.0, 0, 8.0, 0}
			row.style.gap = 10.0
			row.style.border_radius = {5.0, 5.0, 5.0, 5.0}
			row.style.cursor = .Pointer

			sig := ui_signal_from_box(ctx, row)
			if sig.hovered && i != p.selected_idx {
				p.selected_idx = i
				is_sel = true
				hovered_changed = true
			}
			// Selection stays boolean (keyboard-driven); hover eases in on top through `hot_t`.
			row.style.background_color = color_with_alpha(theme.overlay_tint_color, is_sel ? 0.12 : 0.10 * row.hot_t)
			if sig.clicked {
				p.selected_idx = i
				closed, chosen_act := palette_activate_selected(p, store, catalog)
				if closed {
					act = chosen_act
					activated = true
				}
			}

			ui_push_parent(ctx, row)
			if ent.is_hit {
				init_ch := len(ent.hit_author) > 0 ? strings.to_upper(ent.hit_author[:1], context.temp_allocator) : "P"
				_ = ui_avatar(ctx, fmt.tprintf("##pal_av_%d", i), init_ch, ent.hit_avatar, 22.0)

				hcol := ui_make_box_f(ctx, {.No_Touchy}, "##pal_hcol_%d", i)
				hcol.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
				hcol.style.direction = .Y
				hcol.style.gap = 3.0
				ui_push_parent(ctx, hcol)

				mrow := ui_make_box_f(ctx, {.No_Touchy}, "##pal_hm_%d", i)
				mrow.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
				mrow.style.direction = .X
				mrow.style.align = {.Start, .Center}
				mrow.style.gap = 6.0
				ui_push_parent(ctx, mrow)
				au := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_hau_%d", i)
				au.text = ui_frame_string(ctx, ent.hit_author)
				au.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
				au.style.font = {size_dp = 10.0, weight = 600}
				au.style.text_color = theme.text_color

				ss := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pal_hss_%d", i)
				ss.text = ui_frame_string(ctx, ent.hit_session)
				ss.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
				ss.style.font = {size_dp = 9.5}
				ss.style.text_color = theme.text_muted_color

				tm := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_htm_%d", i)
				tm.text = ui_frame_string(ctx, ent.hit_time)
				tm.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
				tm.style.font = {size_dp = 9.5}
				tm.style.text_color = theme.text_muted_color
				ui_pop_parent(ctx) // mrow

				snip := ui_make_box_f(ctx, {.Clip, .No_Touchy}, "##pal_hsn_%d", i)
				snip.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
				append(&p.hl_draws, Palette_Hit_Draw{
					text      = ui_frame_string(ctx, ent.title),
					query     = ui_frame_string(ctx, q_str),
					color     = theme.text_muted_color,
					highlight = theme.highlight_color,
					font_size = 10.5,
				})
				snip.custom_draw = palette_highlight_custom_draw
				snip.custom_user = &p.hl_draws[len(p.hl_draws) - 1]
				ui_pop_parent(ctx) // hcol
			} else {
				if ent.has_swatch {
					sw := ui_make_box_f(ctx, {.Clip, .No_Touchy}, "##pal_sw_%d", i)
					sw.style.size = {ui_px(30.0, 1.0), ui_px(16.0, 1.0)}
					sw.style.direction = .X
					sw.style.border_radius = {4.0, 4.0, 4.0, 4.0}
					ui_push_parent(ctx, sw)
					for ci in 0 ..< 3 {
						st := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "##pal_swc_%d_%d", i, ci)
						st.style.size = {ui_px(10.0), ui_px(16.0)}
						st.style.background_color = ent.swatch[ci]
						if ci == 0 do st.style.border_radius = {4.0, 0, 0, 4.0}
						else if ci == 2 do st.style.border_radius = {0, 4.0, 4.0, 0}
					}
					sw_bd := ui_make_box_f(ctx, {.Float_X, .Float_Y, .Draw_Border, .No_Touchy}, "##pal_swb_%d", i)
					sw_bd.float_pos = {0, 0}
					sw_bd.style.size = {ui_px(30.0), ui_px(16.0)}
					sw_bd.style.border_radius = {4.0, 4.0, 4.0, 4.0}
					sw_bd.style.border_color = theme.divider_color
					sw_bd.style.border_width = 1.0
					ui_pop_parent(ctx)
				} else {
					ric := ui_make_box_f(ctx, {.No_Touchy}, "##pal_ric_%d", i)
					ric.icon = ent.icon
					ric.icon_size = 14.0
					ric.icon_color = is_sel ? theme.text_color : theme.text_muted_color
					ric.style.size = {ui_px(16.0), ui_px(16.0)}
				}

				if len(q_str) > 0 {
					ttl := ui_make_box_f(ctx, {.Clip, .No_Touchy}, "##pal_ttl_hl_%d", i)
					ttl.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
					append(&p.hl_draws, Palette_Hit_Draw{
						text      = ui_frame_string(ctx, ent.title),
						query     = ui_frame_string(ctx, q_str),
						color     = theme.text_color,
						highlight = theme.highlight_color,
						font_size = 11.5,
					})
					ttl.custom_draw = palette_highlight_custom_draw
					ttl.custom_user = &p.hl_draws[len(p.hl_draws) - 1]
				} else {
					ttl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pal_ttl_%d", i)
					ttl.text = ui_frame_string(ctx, ent.title)
					ttl.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
					ttl.style.font = {size_dp = 11.5}
					ttl.style.text_color = theme.text_color
					ttl.style.text_align = .Center_Left
				}

				if len(ent.subtitle) > 0 {
					sub := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_sub_%d", i)
					sub.text = ui_frame_string(ctx, ent.subtitle)
					sub.style.size = {ui_text_sz(4.0, 1.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
					sub.style.font = {size_dp = 10.0}
					sub.style.text_color = theme.text_muted_color
					sub.style.text_align = .Center_Right
				}
				if ent.is_checked {
					ck := ui_make_box_f(ctx, {.No_Touchy}, "##pal_ck_%d", i)
					ck.icon = .Check
					ck.icon_size = 13.0
					ck.icon_color = theme.accent_color
					ck.style.size = {ui_px(16.0), ui_px(16.0)}
				}
				if len(ent.shortcut) > 0 {
					_ = ui_kbd_chip(ctx, theme, fmt.tprintf("##pal_kbd_%d", i), format_shortcut(store.host_ctx.platform, ent.shortcut))
				}
				if is_sel && ent.group == "Commands" {
					mr := ui_make_box_f(ctx, {.No_Touchy}, "##pal_mr_%d", i)
					mr.icon = .Ellipsis
					mr.icon_size = 13.0
					mr.icon_color = theme.text_muted_color
					mr.style.size = {ui_px(20.0), ui_px(20.0)}
				}
			}
			ui_pop_parent(ctx) // row
		}
	}
	ui_scroll_end(ctx)

	_ = ui_divider(ctx, theme, "##pal_div_bot", true, false)

	// Footer hint bar (`32dp`)
	foot := ui_make_box_s(ctx, "##pal_foot", {.No_Touchy})
	foot.style.size = {ui_pct(1.0, 0.0), ui_px(footer_h, 1.0)}
	foot.style.direction = .X
	foot.style.align = {.Start, .Center}
	foot.style.padding = {12.0, 0, 12.0, 0}
	foot.style.gap = 8.0
	ui_push_parent(ctx, foot)

	hints := [?][2]string{{"↑↓", "选择"}, {"Enter", "打开"}, {"Tab", "子页"}, {format_shortcut(store.host_ctx.platform, "⌫"), "返回"}}
	for h, hi in hints {
		_ = ui_kbd_chip(ctx, theme, fmt.tprintf("##pal_fk_%d", hi), h[0])
		fl := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_fl_%d", hi)
		fl.text = ui_frame_string(ctx, h[1])
		fl.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
		fl.style.font = {size_dp = 9.5}
		fl.style.text_color = theme.text_muted_color
	}
	sp := ui_make_box_s(ctx, "##pal_fsp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	cnt := ui_make_box_s(ctx, "##pal_fcnt", {.Draw_Text, .No_Touchy})
	cnt.text = ui_frame_string(ctx, fmt.tprintf("%d 项", len(p.entries)))
	cnt.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	cnt.style.font = {size_dp = 9.5}
	cnt.style.text_color = theme.text_muted_color
	ui_pop_parent(ctx) // foot

	ui_pop_parent(ctx) // panel
	return
}

@(private)
palette_clear_entries :: proc(p: ^Command_Palette) {
	for &e in p.entries {
		if len(e.group) > 0 do delete(e.group)
		if len(e.title) > 0 do delete(e.title)
		if len(e.subtitle) > 0 do delete(e.subtitle)
		if len(e.shortcut) > 0 do delete(e.shortcut)
		if len(e.hit_author) > 0 do delete(e.hit_author)
		if len(e.hit_session) > 0 do delete(e.hit_session)
		if len(e.hit_time) > 0 do delete(e.hit_time)
		if len(e.action.arg_str) > 0 do delete(e.action.arg_str)
	}
	clear(&p.entries)
}
