package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Glass-Odin Design System v1.0 Multi-Level Cascading Context Menu (`layer = 1008`),
// `8dp / 200ms` Safe Triangle (`update_menu_safe_triangle`), and Unified `⌘K` Command Palette (`layer = 1002`).
// Both overlays are built as genuine `UI_Box` trees with `ui_set_backdrop_blur` & `ui_popup_reveal`.

SAFE_TRIANGLE_FORGIVENESS_DP :: f32(8.0)
SAFE_TRIANGLE_TIMEOUT_S      :: f64(0.200)

MENU_MAX_LEVELS     :: 3
MENU_ITEM_HEIGHT_DP :: f32(24.0)
MENU_PADDING_DP     :: f32(5.0)
MENU_CORNER_RAD_DP  :: f32(6.0)
MENU_ITEM_RAD_DP    :: f32(4.0)
MENU_MIN_WIDTH_DP   :: f32(210.0)
MENU_BLUR_SIGMA_DP  :: f32(8.0)
MENU_GLASS_ALPHA    :: f32(0.60)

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

	forgiveness := SAFE_TRIANGLE_FORGIVENESS_DP * max(dpi_scale, 1.0)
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
	Toggle_Rail,
	Set_Theme,
	Set_Backdrop,
	Pin_Session,
	Archive_Session,
	Navigate_Route,
	Select_Session,
}

Menu_Action :: struct {
	kind:     Menu_Action_Kind,
	arg_str:  string,
	arg_bool: bool,
	backdrop: proto.Backdrop_Kind,
}

Menu_Submenu_Id :: enum u64 {
	None          = 0,
	Root_Quick    = 1,
	Root_Session  = 2,
	Sub_Theme     = 10,
	Sub_Theme_All = 11,
	Sub_Backdrop  = 20,
	Sub_Workspace = 30,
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
	open:                  bool,
	context_session_id:    string,
	levels:                [MENU_MAX_LEVELS]Menu_Level,
	last_cursor:           Vec2,
	scheduled_wakeup_at_s: f64,
	pending_wakeup_ms:     int,
}

menu_destroy :: proc(m: ^Menu_State) {
	if len(m.context_session_id) > 0 {
		delete(m.context_session_id)
		m.context_session_id = ""
	}
	for &lvl in m.levels {
		clear_menu_level_items(&lvl)
		delete(lvl.items)
	}
}

menu_close :: proc(m: ^Menu_State) {
	m.open = false
	m.scheduled_wakeup_at_s = 0
	m.pending_wakeup_ms = 0
	for &lvl in m.levels {
		lvl.open = false
		lvl.items_id = 0
		lvl.hovered_idx = -1
		lvl.pending_hover_idx = -1
		lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1}
		clear_menu_level_items(&lvl)
	}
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
) {
	menu_close(m)
	m.open = true
	m.last_cursor = anchor

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Quick)
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	populate_submenu_items(lvl, .Root_Quick, theme_id, backdrop, rail_collapsed, "", false, catalog)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {})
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
	menu_close(m)
	m.open = true
	m.last_cursor = anchor
	if len(m.context_session_id) > 0 do delete(m.context_session_id)
	m.context_session_id = strings.clone(session_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Session)
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	populate_submenu_items(lvl, .Root_Session, theme_id, backdrop, rail_collapsed, session_id, is_pinned, catalog)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {})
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
	raw_idx := menu_hit_item_index(lvl, pos)
	if raw_idx == lvl.pending_hover_idx && (!lvl.safe_tri.has_open_submenu || now_s < m.scheduled_wakeup_at_s) {
		if lvl.safe_tri.has_open_submenu && raw_idx >= 0 && raw_idx != lvl.safe_tri.active_parent_idx {
			resolved, wakeup_at := update_menu_safe_triangle(&lvl.safe_tri, raw_idx, pos, now_s, 1.0)
			if wakeup_at > now_s {
				schedule_menu_wakeup(m, wakeup_at, now_s)
			}
			if resolved != lvl.hovered_idx {
				lvl.hovered_idx = resolved
				sync_child_submenu(m, hit_level, resolved, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog)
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
		return true
	}
	return false
}

menu_pointer_click :: proc(m: ^Menu_State, pos: Vec2) -> (consumed: bool, action: Menu_Action) {
	if !m.open do return false, {}

	for li := MENU_MAX_LEVELS - 1; li >= 0; li -= 1 {
		lvl := &m.levels[li]
		if !lvl.open do continue
		if rect_contains(lvl.rect, pos) {
			idx := menu_hit_item_index(lvl, pos)
			if idx >= 0 && idx < len(lvl.items) {
				item := lvl.items[idx]
				if item.separator || item.disabled || item.submenu_id != .None {
					return true, {}
				}
				act := item.action
				if len(act.arg_str) > 0 {
					act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
				}
				menu_close(m)
				return true, act
			}
			return true, {}
		}
	}

	menu_close(m)
	return true, {}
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

// Builds L3 Frosted Glass Cascading Menu levels as genuine `UI_Box` trees at `layer = 1008`!
menu_build_ui :: proc(m: ^Menu_State, ctx: ^UI_Context, theme: ^Theme) {
	if !m.open do return

	ui_push_layer(ctx, LAYER_CONTEXT_MENU)
	defer ui_pop_layer(ctx)

	for li in 0 ..< MENU_MAX_LEVELS {
		lvl := &m.levels[li]
		if !lvl.open do continue

		// Instance-keyed `UI_Key`: switching sibling submenu changes `items_id` -> automatic 100ms reveal!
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

		// Anchor micro-scale `100ms` reveal synchronized with `lvl.open_time_s`
		panel.first_time_touched = lvl.open_time_s
		anchor := lvl.on_left ? Vec2{1.0, 0.0} : Vec2{0.0, 0.0}
		_ = ui_popup_reveal(ctx, panel, anchor, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)

		ui_push_parent(ctx, panel)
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
			// Glass-aware hover highlight: `rgba(overlay_tint, 0.12)`
			row.style.background_color = is_hi ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}

			txt_col := theme.text_color
			if item.disabled {
				txt_col = color_lerp(theme.text_muted_color, theme.surface_color, 0.50)
			} else if item.danger {
				txt_col = theme.danger_color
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
				slot.icon_color = item.danger ? theme.danger_color : theme.text_muted_color
			}

			// Item label
			lbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##mlbl_%d_%d", li, idx)
			lbl.text = ui_frame_string(ctx, item.label)
			lbl.style.size = {ui_grow(1.0, 0.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
			lbl.style.font = {size_dp = 11.0}
			lbl.style.text_color = txt_col
			lbl.style.text_align = .Center_Left

			// Right slot: Submenu Chevron or Shortcut text
			if item.submenu_id != .None {
				chev := ui_make_box_f(ctx, {.No_Touchy}, "##mchev_%d_%d", li, idx)
				chev.icon = .Chevron_Right
				chev.icon_size = 13.0
				chev.icon_color = theme.text_muted_color
				chev.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			} else if len(item.shortcut) > 0 {
				sc := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##msc_%d_%d", li, idx)
				sc.text = ui_frame_string(ctx, item.shortcut)
				sc.style.size = {ui_text_sz(2.0, 1.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
				sc.style.font = {size_dp = 9.5}
				sc.style.text_color = color_with_alpha(theme.text_muted_color, 0.85)
				sc.style.text_align = .Center_Right
			}

			ui_pop_parent(ctx) // row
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
		populate_submenu_items(child, sub_id, theme_id, backdrop, rail_collapsed, m.context_session_id, false, catalog)
		child.open = true
		child.items_id = key
		child.open_time_s = now_s
		child.hovered_idx = -1
		child.pending_hover_idx = -1
		child.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = m.last_cursor, aim_timestamp_s = now_s}

		row_y := menu_item_y(parent, item_idx)
		child.rect, child.on_left = layout_menu_rect(
			child.items[:],
			Vec2{parent.rect.x1 - 2.0, row_y - MENU_PADDING_DP},
			win_w,
			win_h,
			is_submenu = true,
			parent_rect = parent.rect,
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
) {
	clear_menu_level_items(lvl)
	push :: proc(lvl: ^Menu_Level, item: Menu_Item) {
		it := item
		if len(it.label) > 0 do it.label = strings.clone(it.label)
		if len(it.shortcut) > 0 do it.shortcut = strings.clone(it.shortcut)
		if len(it.action.arg_str) > 0 do it.action.arg_str = strings.clone(it.action.arg_str)
		append(&lvl.items, it)
	}

	switch sub_id {
	case .None:
		return

	case .Root_Quick:
		push(lvl, Menu_Item{label = "新建会话 / New Session", shortcut = "⌘N", icon = .Plus, action = {kind = .New_Session}})
		push(lvl, Menu_Item{label = "命令面板 / Command Palette", shortcut = "⌘K", icon = .Command, action = {kind = .Open_Command_Palette}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "主题外观 / Theme", icon = .Sun, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = "系统背板 / Backdrop", icon = .Layers, submenu_id = .Sub_Backdrop})
		push(lvl, Menu_Item{label = "工作区视图 / Workspace", icon = .Panel_Left, submenu_id = .Sub_Workspace})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "切换到经典模式 / Classic", shortcut = "F5", icon = .Sparkles, action = {kind = .Toggle_Classic}})

	case .Root_Session:
		push(lvl, Menu_Item{
			label   = is_pinned ? "取消置顶 / Unpin" : "置顶会话 / Pin Session",
			icon    = .Pin,
			checked = is_pinned,
			action  = {kind = .Pin_Session, arg_str = session_id, arg_bool = !is_pinned},
		})
		push(lvl, Menu_Item{label = "在经典模式中打开 / Classic", shortcut = "F5", icon = .Layers, action = {kind = .Toggle_Classic}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "主题外观 / Theme", icon = .Sun, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = "系统背板 / Backdrop", icon = .Layers, submenu_id = .Sub_Backdrop})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{
			label  = "归档会话 / Archive",
			icon   = .Archive,
			danger = true,
			action = {kind = .Archive_Session, arg_str = session_id, arg_bool = true},
		})

	case .Sub_Theme:
		push(lvl, Menu_Item{label = "Default Dark", checked = theme_id == "default_dark", radio = true, action = {kind = .Set_Theme, arg_str = "default_dark"}})
		push(lvl, Menu_Item{label = "Default Light", checked = theme_id == "default_light", radio = true, action = {kind = .Set_Theme, arg_str = "default_light"}})
		push(lvl, Menu_Item{label = "Merino Dark", checked = theme_id == "merino_dark", radio = true, action = {kind = .Set_Theme, arg_str = "merino_dark"}})
		push(lvl, Menu_Item{label = "Merino Light", checked = theme_id == "merino_light", radio = true, action = {kind = .Set_Theme, arg_str = "merino_light"}})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = "更多调色板 / More Palettes", icon = .Sparkles, submenu_id = .Sub_Theme_All})

	case .Sub_Theme_All:
		shown := 0
		for p in catalog.palettes {
			if p.id == "default_dark" || p.id == "default_light" || p.id == "merino_dark" || p.id == "merino_light" {
				continue
			}
			push(lvl, Menu_Item{
				label   = p.name,
				checked = theme_id == p.id,
				radio   = true,
				action  = {kind = .Set_Theme, arg_str = p.id},
			})
			shown += 1
			if shown >= 10 do break
		}

	case .Sub_Backdrop:
		push(lvl, Menu_Item{label = "Mica (Windows 11)", checked = backdrop == .Mica, radio = true, action = {kind = .Set_Backdrop, backdrop = .Mica}})
		push(lvl, Menu_Item{label = "Acrylic (Translucent)", checked = backdrop == .Acrylic, radio = true, action = {kind = .Set_Backdrop, backdrop = .Acrylic}})
		push(lvl, Menu_Item{label = "Vibrancy (macOS)", checked = backdrop == .Vibrancy, radio = true, action = {kind = .Set_Backdrop, backdrop = .Vibrancy}})
		push(lvl, Menu_Item{label = "Opaque / None", checked = backdrop == .None, radio = true, action = {kind = .Set_Backdrop, backdrop = .None}})

	case .Sub_Workspace:
		push(lvl, Menu_Item{label = rail_collapsed ? "展开侧边栏 / Expand Rail" : "折叠侧边栏 / Collapse Rail", icon = .Panel_Left, action = {kind = .Toggle_Rail}})
		push(lvl, Menu_Item{label = "收件箱 / Open Inbox", icon = .Inbox, action = {kind = .Open_Inbox}})
		push(lvl, Menu_Item{label = "设置中心 / Settings (Classic)", icon = .Settings, action = {kind = .Navigate_Route, arg_str = "/~settings"}})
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
menu_item_y :: proc(lvl: ^Menu_Level, target_idx: int) -> f32 {
	y := lvl.rect.y0 + MENU_PADDING_DP
	for it, idx in lvl.items {
		if idx == target_idx do return y
		y += it.separator ? 9.0 : MENU_ITEM_HEIGHT_DP
	}
	return y
}

@(private)
menu_hit_item_index :: proc(lvl: ^Menu_Level, pos: Vec2) -> int {
	if !rect_contains(lvl.rect, pos) do return -1
	y := lvl.rect.y0 + MENU_PADDING_DP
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
layout_menu_rect :: proc(items: []Menu_Item, anchor: Vec2, win_w, win_h: f32, is_submenu: bool, parent_rect: Rect) -> (r: Rect, on_left: bool) {
	total_h: f32 = MENU_PADDING_DP * 2.0
	max_w: f32 = MENU_MIN_WIDTH_DP
	for it in items {
		if it.separator {
			total_h += 9.0
		} else {
			total_h += MENU_ITEM_HEIGHT_DP
			lw := fallback_measure_text(it.label, 11.0, false) + 58.0
			if len(it.shortcut) > 0 {
				lw += fallback_measure_text(it.shortcut, 9.5, false) + 16.0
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
	if y + total_h > win_h - 8.0 {
		y = max(8.0, win_h - total_h - 8.0)
	}
	x = max(8.0, x)
	y = max(8.0, y)
	return Rect{x, y, x + max_w, y + total_h}, on_left
}

// ============================================================================
// Unified `⌘K` Command Palette (`layer = 1002`, `10dp` radius frosted glass)
// ============================================================================

PALETTE_WIDTH_DP      :: f32(560.0)
PALETTE_CORNER_RAD_DP :: f32(10.0)
PALETTE_INPUT_H_DP    :: f32(44.0)
PALETTE_ITEM_H_DP     :: f32(34.0)
PALETTE_MAX_VISIBLE   :: 9

Palette_Entry :: struct {
	title:    string,
	subtitle: string,
	shortcut: string,
	icon:     Icon_Kind,
	action:   Menu_Action,
}

Command_Palette :: struct {
	open:             bool,
	open_time_s:      f64,
	query:            ime.Text_Buffer,
	selected_idx:     int,
	panel_rect:       Rect,
	input_rect:       Rect,
	entries:          [dynamic]Palette_Entry,
	saved_theme_id:   string,
	previewing_theme: bool,
	input_draw_data:  Text_Input_Draw_Data,
}

palette_destroy :: proc(p: ^Command_Palette) {
	ime.text_buffer_destroy(&p.query)
	palette_clear_entries(p)
	delete(p.entries)
	if len(p.saved_theme_id) > 0 {
		delete(p.saved_theme_id)
		p.saved_theme_id = ""
	}
}

palette_open :: proc(p: ^Command_Palette, now_s: f64, current_theme_id: string, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) {
	p.open = true
	p.open_time_s = now_s
	ime.text_buffer_clear(&p.query)
	p.selected_idx = 0
	p.previewing_theme = false
	if len(p.saved_theme_id) > 0 do delete(p.saved_theme_id)
	p.saved_theme_id = strings.clone(current_theme_id)
	palette_rebuild_entries(p, store, catalog)
}

palette_close :: proc(p: ^Command_Palette) -> (restore_theme_id: string) {
	p.open = false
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

palette_rebuild_entries :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog) {
	palette_clear_entries(p)
	q_raw := ime.text_buffer_string(&p.query)
	q := strings.to_lower(q_raw, context.temp_allocator)

	add_if_match :: proc(p: ^Command_Palette, q, title, subtitle, shortcut: string, icon: Icon_Kind, action: Menu_Action) {
		if len(q) > 0 {
			lt := strings.to_lower(title, context.temp_allocator)
			ls := strings.to_lower(subtitle, context.temp_allocator)
			if !strings.contains(lt, q) && !strings.contains(ls, q) {
				return
			}
		}
		act := action
		if len(act.arg_str) > 0 do act.arg_str = strings.clone(act.arg_str)
		append(&p.entries, Palette_Entry{
			title    = strings.clone(title),
			subtitle = strings.clone(subtitle),
			shortcut = strings.clone(shortcut),
			icon     = icon,
			action   = act,
		})
	}

	add_if_match(p, q, "新建会话 / New Session", "Session", "⌘N", .Plus, {kind = .New_Session})
	add_if_match(p, q, "切换到经典模式 / Switch to Classic UI", "Engine", "F5", .Sparkles, {kind = .Toggle_Classic})
	add_if_match(p, q, "打开收件箱 / Open Inbox", "Workspace", "", .Inbox, {kind = .Open_Inbox})
	add_if_match(p, q, "折叠/展开侧边栏 / Toggle Sidebar Rail", "Layout", "", .Panel_Left, {kind = .Toggle_Rail})

	for row in store.sessions {
		if row.archived do continue
		sub := len(row.project_name) > 0 ? row.project_name : "Session"
		if len(row.project_name) == 0 && len(row.project_id) > 0 {
			for proj in store.projects {
				if proj.id == row.project_id && len(proj.name) > 0 {
					sub = proj.name
					break
				}
			}
		}
		title := len(row.title) > 0 ? row.title : row.id
		add_if_match(p, q, title, sub, "", .Message_Square, {kind = .Select_Session, arg_str = row.id})
	}

	for cid in CORE_THEME_CYCLE {
		if t, ok := theme_catalog_find(catalog, cid); ok {
			add_if_match(p, q, t.name, t.is_dark ? "Theme · Dark" : "Theme · Light", "", t.is_dark ? .Moon : .Sun, {kind = .Set_Theme, arg_str = t.id})
		}
	}
	if len(q) > 0 {
		for t in catalog.palettes {
			if t.id == "default_dark" || t.id == "default_light" || t.id == "merino_dark" || t.id == "merino_light" {
				continue
			}
			add_if_match(p, q, t.name, t.is_dark ? "Theme · Dark" : "Theme · Light", "", t.is_dark ? .Moon : .Sun, {kind = .Set_Theme, arg_str = t.id})
		}
	}

	add_if_match(p, q, "Backdrop: Mica", "System Material", "", .Layers, {kind = .Set_Backdrop, backdrop = .Mica})
	add_if_match(p, q, "Backdrop: Acrylic", "System Material", "", .Layers, {kind = .Set_Backdrop, backdrop = .Acrylic})
	add_if_match(p, q, "Backdrop: Vibrancy", "System Material", "", .Layers, {kind = .Set_Backdrop, backdrop = .Vibrancy})
	add_if_match(p, q, "Backdrop: None (Opaque)", "System Material", "", .Layers, {kind = .Set_Backdrop, backdrop = .None})

	if len(p.entries) == 0 {
		p.selected_idx = 0
	} else {
		p.selected_idx = clamp(p.selected_idx, 0, len(p.entries) - 1)
	}
}

palette_activate_selected :: proc(p: ^Command_Palette) -> Menu_Action {
	if !p.open || p.selected_idx < 0 || p.selected_idx >= len(p.entries) {
		p.open = false
		return {}
	}
	act := p.entries[p.selected_idx].action
	if len(act.arg_str) > 0 {
		act.arg_str = strings.clone(act.arg_str, context.temp_allocator)
	}
	p.previewing_theme = false
	p.open = false
	return act
}

// Builds L3 Frosted Glass Command Palette (`layer = 1002`) using `UI_Box` + `.Capture -> Scrim/Shadow -> .Draw`!
palette_build_ui :: proc(
	p: ^Command_Palette,
	ctx: ^UI_Context,
	theme: ^Theme,
	ime_comp: ^ime.Composition,
	caret_out: ^ime.Caret_Rect,
) -> (activated: bool, act: Menu_Action, hovered_changed: bool, dismissed: bool) {
	if !p.open do return

	ui_push_layer(ctx, LAYER_COMMAND_PALETTE)
	defer ui_pop_layer(ctx)

	pw := min(PALETTE_WIDTH_DP, max(320.0, ctx.win_w - 48.0))
	vis := min(max(len(p.entries), 1), PALETTE_MAX_VISIBLE)
	list_h := f32(vis) * PALETTE_ITEM_H_DP + 10.0
	footer_h: f32 = 30.0
	ph := min(PALETTE_INPUT_H_DP + list_h + footer_h, max(200.0, ctx.win_h - 96.0))
	px := (ctx.win_w - pw) * 0.5
	py := clamp(ctx.win_h * 0.13, 48.0, 120.0)
	p.panel_rect = Rect{px, py, px + pw, py + ph}
	p.input_rect = Rect{px, py, px + pw, py + PALETTE_INPUT_H_DP}

	// Dismiss on outside click
	if ctx.mouse_pressed[1] && !rect_contains(p.panel_rect, ctx.mouse) {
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
	// Full-window scrim (`0.35`) is drawn AFTER `.Capture` inside `emit_box_subtree` so Light theme glass stays crystal clear!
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

	// Top `44dp` search header with Lucide Search icon & live editable input
	hdr := ui_make_box_s(ctx, "##pal_hdr", {.Text_Input, .Focusable})
	hdr.role = .Textbox
	hdr.aria.label = "Search Commands"
	hdr.aria.value_text = ui_frame_string(ctx, ime.text_buffer_string(&p.query))
	hdr.a11y_id = a11y.NODE_PALETTE_INPUT
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(PALETTE_INPUT_H_DP, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {14.0, 0, 12.0, 0}
	hdr.style.gap = 10.0
	hdr.style.cursor = .IBeam

	ui_push_parent(ctx, hdr)
	ic := ui_make_box_s(ctx, "##pal_search_ic", {.No_Touchy})
	ic.icon = .Search
	ic.icon_size = 15.0
	ic.icon_color = theme.text_muted_color
	ic.style.size = {ui_px(16.0), ui_px(16.0)}

	ed := ui_make_box_s(ctx, "##pal_input_ed", {.Text_Input, .Clip})
	ed.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_INPUT_H_DP, 1.0)}
	ed.style.padding = {0, 14.0, 4.0, 10.0}
	ed.style.cursor = .IBeam
	p.input_draw_data = Text_Input_Draw_Data{
		buf         = &p.query,
		comp        = ime_comp,
		theme       = theme,
		placeholder = "搜索会话、主题或命令… (Search sessions, themes, commands)",
		font_size   = 13.0,
		focused     = true,
		caret_out   = caret_out,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &p.input_draw_data
	ui_pop_parent(ctx) // hdr

	_ = ui_divider(ctx, theme, "##pal_div_top", true, false)

	// Scrollable results list
	_ = ui_scroll_begin(ctx, "##pal_list", {5.0, 5.0, 5.0, 5.0}, 1.0)
	if len(p.entries) == 0 {
		empty := ui_make_box_s(ctx, "##pal_empty", {.Draw_Text, .No_Touchy})
		empty.text = "无匹配结果 / No matching commands"
		empty.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		empty.style.font = {size_dp = 11.5}
		empty.style.text_color = theme.text_muted_color
		empty.style.text_align = .Center
	} else {
		for ent, i in p.entries {
			is_sel := i == p.selected_idx
			row := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##pal_row_%d", i)
			row.role = .Option
			row.aria.label = ui_frame_string(ctx, ent.title)
			row.aria.selected = is_sel
			row.a11y_id = a11y.NODE_PALETTE_ITEM_BASE + u64(i)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.padding = {9.0, 0, 9.0, 0}
			row.style.gap = 9.0
			row.style.border_radius = {5.0, 5.0, 5.0, 5.0}
			row.style.cursor = .Pointer

			sig := ui_signal_from_box(ctx, row)
			if sig.hovered && i != p.selected_idx {
				p.selected_idx = i
				is_sel = true
				hovered_changed = true
			}
			row.style.background_color = is_sel ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}
			if sig.clicked {
				p.selected_idx = i
				act = palette_activate_selected(p)
				activated = true
			}

			ui_push_parent(ctx, row)
			ric := ui_make_box_f(ctx, {.No_Touchy}, "##pal_ric_%d", i)
			ric.icon = ent.icon
			ric.icon_size = 14.0
			ric.icon_color = is_sel ? theme.text_color : theme.text_muted_color
			ric.style.size = {ui_px(16.0), ui_px(16.0)}

			ttl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pal_ttl_%d", i)
			ttl.text = ui_frame_string(ctx, ent.title)
			ttl.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
			ttl.style.font = {size_dp = 11.5}
			ttl.style.text_color = theme.text_color
			ttl.style.text_align = .Center_Left

			if len(ent.subtitle) > 0 {
				sub := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_sub_%d", i)
				sub.text = ui_frame_string(ctx, ent.subtitle)
				sub.style.size = {ui_text_sz(4.0, 1.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
				sub.style.font = {size_dp = 10.0}
				sub.style.text_color = color_with_alpha(theme.text_muted_color, 0.78)
				sub.style.text_align = .Center_Right
			}
			if len(ent.shortcut) > 0 {
				_ = ui_kbd_chip(ctx, theme, fmt.tprintf("##pal_kbd_%d", i), ent.shortcut)
			}
			ui_pop_parent(ctx) // row
		}
	}
	ui_scroll_end(ctx)

	_ = ui_divider(ctx, theme, "##pal_div_bot", true, false)

	// Footer hint bar (`30dp`)
	foot := ui_make_box_s(ctx, "##pal_foot", {.No_Touchy})
	foot.style.size = {ui_pct(1.0, 0.0), ui_px(footer_h, 1.0)}
	foot.style.direction = .X
	foot.style.align = {.Start, .Center}
	foot.style.padding = {12.0, 0, 12.0, 0}
	foot.style.gap = 8.0
	ui_push_parent(ctx, foot)
	_ = ui_kbd_chip(ctx, theme, "##pal_f1", "↑↓")
	fl1 := ui_make_box_s(ctx, "##pal_fl1", {.Draw_Text, .No_Touchy})
	fl1.text = "导航"
	fl1.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	fl1.style.font = {size_dp = 9.5}
	fl1.style.text_color = theme.text_muted_color
	_ = ui_kbd_chip(ctx, theme, "##pal_f2", "Enter")
	fl2 := ui_make_box_s(ctx, "##pal_fl2", {.Draw_Text, .No_Touchy})
	fl2.text = "执行"
	fl2.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	fl2.style.font = {size_dp = 9.5}
	fl2.style.text_color = theme.text_muted_color
	_ = ui_kbd_chip(ctx, theme, "##pal_f3", "Esc")
	fl3 := ui_make_box_s(ctx, "##pal_fl3", {.Draw_Text, .No_Touchy})
	fl3.text = "关闭"
	fl3.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	fl3.style.font = {size_dp = 9.5}
	fl3.style.text_color = theme.text_muted_color
	ui_pop_parent(ctx) // foot

	ui_pop_parent(ctx) // panel
	return
}

@(private)
palette_clear_entries :: proc(p: ^Command_Palette) {
	for &e in p.entries {
		if len(e.title) > 0 do delete(e.title)
		if len(e.subtitle) > 0 do delete(e.subtitle)
		if len(e.shortcut) > 0 do delete(e.shortcut)
		if len(e.action.arg_str) > 0 do delete(e.action.arg_str)
	}
	clear(&p.entries)
}
