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
//   timer; plus Dropdown Popup (`layer = 1005`).
// - Board 3: Unified Search & `⌘K` Command Palette (`layer = 1002`) with `0.35` scrim drawn AFTER
//   `.Capture`, multi-level breadcrumb Chip stack, and yellow `highlight_color` substring matching.

SAFE_TRIANGLE_FORGIVENESS_DP :: f32(8.0)
SAFE_TRIANGLE_TIMEOUT_S      :: f64(0.200)

MENU_MAX_LEVELS       :: 3
MENU_ITEM_HEIGHT_DP   :: f32(24.0)
MENU_SEARCH_HEIGHT_DP :: f32(28.0)
MENU_PADDING_DP       :: f32(5.0)
MENU_CORNER_RAD_DP    :: f32(6.0)
MENU_ITEM_RAD_DP      :: f32(4.0)
MENU_MIN_WIDTH_DP      :: f32(188.0)
MENU_ADD_VIEW_WIDTH_DP :: f32(200.0)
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
	_ = dpi_scale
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
	Open_Session_Settings,
	Open_Account,
	Open_Plugins,
	Toggle_Rail,
	Set_Theme,
	Set_Backdrop,
	Set_Send_Mode,
	Set_Start_Project,
	Set_Language,
	Set_Model,
	Set_Thinking_Level,
	Compact_Session,
	Rename_Session,
	Open_Rename_Palette,
	Open_Pane_View,
	Split_Pane,
	Move_Pane,
	Toggle_Zoom_Pane,
	Close_Active_Pane,
	Pin_Session,
	Archive_Session,
	Navigate_Route,
	Select_Session,
	Copy_Selection,
	Quote_Selection,
	Edit_Cut,
	Edit_Copy,
	Edit_Paste,
	Files_Set_Browse_Path,
	Files_Toggle_Hidden,
}

Menu_Action :: struct {
	kind:             Menu_Action_Kind,
	arg_str:          string,
	arg_str2:         string,
	arg_str3:         string,
	arg_bool:         bool,
	pane:             Pane_Kind,
	split_edge:       Pane_Edge,
	move_dir:         Pane_Direction,
	has_target_group: bool,
	target_group:     int,
	backdrop:         proto.Backdrop_Kind,
	send_mode:        proto.Send_Mode,
}

menu_action_clone :: proc(act: Menu_Action, allocator := context.allocator) -> Menu_Action {
	out := act
	if len(act.arg_str) > 0 do out.arg_str = strings.clone(act.arg_str, allocator)
	if len(act.arg_str2) > 0 do out.arg_str2 = strings.clone(act.arg_str2, allocator)
	if len(act.arg_str3) > 0 do out.arg_str3 = strings.clone(act.arg_str3, allocator)
	return out
}

menu_action_destroy :: proc(act: ^Menu_Action) {
	if len(act.arg_str) > 0 {
		delete(act.arg_str)
		act.arg_str = ""
	}
	if len(act.arg_str2) > 0 {
		delete(act.arg_str2)
		act.arg_str2 = ""
	}
	if len(act.arg_str3) > 0 {
		delete(act.arg_str3)
		act.arg_str3 = ""
	}
}

// ============================================================================
// Model, Thinking Level & UTF-16 Validation Helpers (S4-A)
// ============================================================================

THINKING_LEVELS :: [7]string{"off", "minimal", "low", "medium", "high", "xhigh", "max"}
DEFAULT_THINKING_LEVEL :: "medium"
RENAME_MAX_UTF16_UNITS :: 200

thinking_level_is_known :: proc(level: string) -> bool {
	for lvl in THINKING_LEVELS {
		if lvl == level do return true
	}
	return false
}

thinking_level_label :: proc(i18n: ^I18n_State, level: string) -> string {
	if i18n == nil do return level
	switch level {
	case "off":     return i18n_tr(i18n, .Common_Off)
	case "minimal": return i18n_tr(i18n, .Common_Level_Minimal)
	case "low":     return i18n_tr(i18n, .Common_Level_Low)
	case "medium":  return i18n_tr(i18n, .Common_Level_Medium)
	case "high":    return i18n_tr(i18n, .Common_Level_High)
	case "xhigh":   return i18n_tr(i18n, .Common_Level_Xhigh)
	case "max":     return i18n_tr(i18n, .Common_Level_Max)
	}
	// Preserve unrecognized upstream thinking levels verbatim.
	return level
}

// Compact token window count (e.g. `1M`, `272K`, `128K`, `32.8K`) matching English compact notation.
format_context_window :: proc(tokens: int, allocator := context.temp_allocator) -> string {
	if tokens <= 0 do return ""
	if tokens >= 999_500 {
		tenths := (tokens + 50_000) / 100_000
		if tenths % 10 == 0 {
			return fmt.aprintf("%dM", tenths / 10, allocator = allocator)
		}
		return fmt.aprintf("%d.%dM", tenths / 10, tenths % 10, allocator = allocator)
	}
	if tokens >= 1_000 {
		if tokens >= 100_000 || tokens % 1_000 == 0 {
			return fmt.aprintf("%dK", (tokens + 500) / 1_000, allocator = allocator)
		}
		tenths := (tokens + 50) / 100
		if tenths % 10 == 0 {
			return fmt.aprintf("%dK", tenths / 10, allocator = allocator)
		}
		return fmt.aprintf("%d.%dK", tenths / 10, tenths % 10, allocator = allocator)
	}
	return fmt.aprintf("%d", tokens, allocator = allocator)
}

// Compact token count for Composer figures (`0` renders as `"0"`, positive counts reuse `format_context_window`).
format_token_count :: proc(tokens: int, allocator := context.temp_allocator) -> string {
	if tokens <= 0 do return "0"
	return format_context_window(tokens, allocator)
}

// Comma-grouped integer for accessible labels (e.g. `124000` -> `"124,000"`).
format_int_grouped :: proc(n: int, allocator := context.temp_allocator) -> string {
	raw := fmt.tprintf("%d", max(0, n))
	if len(raw) <= 3 do return strings.clone(raw, allocator)
	b: strings.Builder
	strings.builder_init(&b, allocator)
	first_group := len(raw) % 3
	if first_group == 0 do first_group = 3
	strings.write_string(&b, raw[:first_group])
	for i := first_group; i < len(raw); i += 3 {
		strings.write_byte(&b, ',')
		strings.write_string(&b, raw[i:i + 3])
	}
	return strings.to_string(b)
}

// Short conversation cost matching upstream `plugins/transcript/messages.ts`'s `costFigure`:
// `0` -> `"$0.00"`, `(0, 0.01)` -> `"<$0.01"`, `< 99.995` -> `"$0.42"`, `< 999.5` -> `"$123"`, `>= 999.5` -> `"$1.2K"`.
format_cost_short :: proc(amount: f64, allocator := context.temp_allocator) -> string {
	a := max(0.0, amount)
	if a > 0.0 && a < 0.01 {
		return strings.clone("<$0.01", allocator)
	}
	if a < 99.995 {
		return fmt.aprintf("$%.2f", a, allocator = allocator)
	}
	if a < 999.5 {
		return fmt.aprintf("$%d", int(math.round(a)), allocator = allocator)
	}
	if a >= 999_500.0 {
		tenths := int(math.round(a / 100_000.0))
		if tenths % 10 == 0 {
			return fmt.aprintf("$%dM", tenths / 10, allocator = allocator)
		}
		return fmt.aprintf("$%d.%dM", tenths / 10, tenths % 10, allocator = allocator)
	}
	tenths := int(math.round(a / 100.0))
	if tenths % 10 == 0 {
		return fmt.aprintf("$%dK", tenths / 10, allocator = allocator)
	}
	return fmt.aprintf("$%d.%dK", tenths / 10, tenths % 10, allocator = allocator)
}

// Exact dollar formatting for screen-reader labels (matching upstream `exactDollars`).
format_cost_exact :: proc(amount: f64, allocator := context.temp_allocator) -> string {
	a := max(0.0, amount)
	if a == 0.0 || a >= 0.1 {
		return fmt.aprintf("$%.2f", a, allocator = allocator)
	}
	raw: string
	if a >= 0.01 {
		raw = fmt.tprintf("%.3f", a)
	} else if a >= 0.001 {
		raw = fmt.tprintf("%.4f", a)
	} else {
		raw = fmt.tprintf("%.6f", a)
	}
	end := len(raw)
	for end > 4 && raw[end - 1] == '0' {
		end -= 1
	}
	return fmt.aprintf("$%s", raw[:end], allocator = allocator)
}

// Cache hit rate percentage rounded to whole percent (e.g. `0.97` -> `"97%"`).
format_cache_hit_pct :: proc(rate: f64, allocator := context.temp_allocator) -> string {
	pct := int(math.round(clamp(rate, 0.0, 1.0) * 100.0))
	return fmt.aprintf("%d%%", pct, allocator = allocator)
}

// Counts UTF-16 code units (matching JavaScript `string.length`, where supplementary runes like emoji count as 2).
utf16_code_unit_len :: proc(s: string) -> int {
	units := 0
	for r in s {
		units += r > 0xFFFF ? 2 : 1
	}
	return units
}

models_find_current :: proc(store: ^proto.Stream_Store) -> (row: proto.Model_Row, provider_name: string, found: bool) {
	if store == nil || !store.models_has_current do return {}, "", false
	for pr in store.models_providers {
		if pr.provider != store.models_current.provider do continue
		for m in pr.models {
			if m.model == store.models_current.model {
				pname := len(pr.provider_name) > 0 ? pr.provider_name : (len(pr.name) > 0 ? pr.name : pr.provider)
				return m, pname, true
			}
		}
	}
	return {}, "", false
}

// Matches upstream `levelsShown(chosen)`: show thinking levels iff a current model is selected
// AND either it is not in `providers` or `chosen.reasoning` is true.
models_thinking_levels_shown :: proc(store: ^proto.Stream_Store) -> bool {
	if store == nil || !store.models_has_current do return false
	row, _, found := models_find_current(store)
	return !found || row.reasoning
}

models_has_any_offered :: proc(store: ^proto.Stream_Store) -> bool {
	if store == nil do return false
	for pr in store.models_providers {
		if len(pr.models) > 0 do return true
	}
	return false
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
	Sub_Move        = 45,
	Sub_Add_View    = 50,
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
	sub_id:            Menu_Submenu_Id,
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
	context_is_pinned:         bool,
	root_sub_id:               Menu_Submenu_Id,
	platform:                  proto.Platform_Kind,
	in_coding:                 bool,
	can_zoom_pane:             bool,
	can_close_pane:            bool,
	can_split_edges:           [Pane_Edge]bool,
	move_targets:              [Pane_Direction]bool,
	has_move_targets:          bool,
	rail_forced_mini:          bool,
	open_panes:                bit_set[Pane_Kind],
	add_view_has_target:       bool,
	add_view_target_group:     int,
	has_selection_copy:        bool,
	has_selection_quote:       bool,
	has_editor_edit:           bool,
	editor_has_selection:      bool,
	editor_can_edit:           bool,
	editor_is_composer:        bool,
	editor_answer_req_id:      string,
	built_locale:              Locale,
	built_pseudo:              bool,
	levels:                    [MENU_MAX_LEVELS]Menu_Level,
	last_cursor:               Vec2,
	scheduled_wakeup_at_s:     f64,
	pending_wakeup_ms:         int,
	preview_theme_id:          string,
	saved_theme_id:            string,
}

backdrop_display_label :: proc(i18n: ^I18n_State, bd: proto.Backdrop_Kind) -> string {
	switch bd {
	case .Mica:     return i18n_tr(i18n, .Menu_Backdrop_Mica)
	case .Acrylic:  return i18n_tr(i18n, .Menu_Backdrop_Acrylic)
	case .Vibrancy: return i18n_tr(i18n, .Menu_Backdrop_Vibrancy)
	case .None:     return i18n_tr(i18n, .Menu_Backdrop_Opaque)
	}
	return i18n_tr(i18n, .Menu_Backdrop_Opaque)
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
	if len(m.editor_answer_req_id) > 0 {
		delete(m.editor_answer_req_id)
		m.editor_answer_req_id = ""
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
	m.has_selection_copy = false
	m.has_selection_quote = false
	m.add_view_has_target = false
	m.add_view_target_group = 0
	m.has_editor_edit = false
	m.editor_has_selection = false
	m.editor_can_edit = false
	m.editor_is_composer = false
	if len(m.editor_answer_req_id) > 0 {
		delete(m.editor_answer_req_id)
		m.editor_answer_req_id = ""
	}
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
		lvl.sub_id = .None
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
	i18n: ^I18n_State,
	with_search: bool = false,
	has_sel_copy: bool = false,
	has_sel_quote: bool = false,
	has_editor_edit: bool = false,
	editor_has_selection: bool = false,
	editor_can_edit: bool = true,
	editor_is_composer: bool = true,
	editor_answer_req_id: string = "",
) {
	_ = menu_close(m)
	m.open = true
	m.show_search = with_search
	m.has_selection_copy = has_sel_copy
	m.has_selection_quote = has_sel_quote
	m.has_editor_edit = has_editor_edit
	m.editor_has_selection = editor_has_selection
	m.editor_can_edit = editor_can_edit
	m.editor_is_composer = editor_is_composer
	if len(editor_answer_req_id) > 0 {
		m.editor_answer_req_id = strings.clone(editor_answer_req_id)
	}
	m.last_cursor = anchor
	m.context_is_pinned = false
	if i18n != nil {
		m.built_locale = i18n.locale
		m.built_pseudo = i18n.pseudo_mode
	}
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	sub := with_search ? Menu_Submenu_Id.Root_Board2 : Menu_Submenu_Id.Root_Quick
	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(sub)
	lvl.sub_id = sub
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	m.root_sub_id = sub
	populate_submenu_items(m, lvl, sub, theme_id, backdrop, rail_collapsed, "", false, catalog, i18n)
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
	i18n: ^I18n_State,
	target_group: int = -1,
) {
	_ = menu_close(m)
	if !panes_mask_has_addable_views(m.open_panes) do return
	m.open = true
	m.show_search = false
	m.add_view_has_target = target_group >= 0
	m.add_view_target_group = target_group >= 0 ? target_group : 0
	m.last_cursor = anchor
	m.context_is_pinned = false
	if i18n != nil {
		m.built_locale = i18n.locale
		m.built_pseudo = i18n.pseudo_mode
	}
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Add_View)
	lvl.sub_id = .Root_Add_View
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	m.root_sub_id = .Root_Add_View
	populate_submenu_items(m, lvl, .Root_Add_View, theme_id, backdrop, rail_collapsed, "", false, catalog, i18n)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = false, min_width_dp = MENU_ADD_VIEW_WIDTH_DP)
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
	i18n: ^I18n_State,
) {
	_ = menu_close(m)
	m.open = true
	m.show_search = false
	m.last_cursor = anchor
	m.context_is_pinned = is_pinned
	if i18n != nil {
		m.built_locale = i18n.locale
		m.built_pseudo = i18n.pseudo_mode
	}
	if len(m.context_session_id) > 0 do delete(m.context_session_id)
	m.context_session_id = strings.clone(session_id)
	if len(m.saved_theme_id) > 0 do delete(m.saved_theme_id)
	m.saved_theme_id = strings.clone(theme_id)

	lvl := &m.levels[0]
	lvl.open = true
	lvl.items_id = u64(Menu_Submenu_Id.Root_Session)
	lvl.sub_id = .Root_Session
	lvl.open_time_s = now_s
	lvl.hovered_idx = -1
	lvl.pending_hover_idx = -1
	lvl.safe_tri = Safe_Triangle_Tracker{active_parent_idx = -1, aim_point = anchor, aim_timestamp_s = now_s}

	m.root_sub_id = .Root_Session
	populate_submenu_items(m, lvl, .Root_Session, theme_id, backdrop, rail_collapsed, session_id, is_pinned, catalog, i18n)
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = false)
}

// Re-populates open menu levels when active locale or pseudo-locale changes.
menu_refresh_locale :: proc(
	m: ^Menu_State,
	win_w, win_h: f32,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
	i18n: ^I18n_State,
) {
	if !m.open || i18n == nil do return
	if m.built_locale == i18n.locale && m.built_pseudo == i18n.pseudo_mode do return
	m.built_locale = i18n.locale
	m.built_pseudo = i18n.pseudo_mode

	if m.show_search && len(strings.trim_space(m.search_query)) > 0 {
		q_copy := strings.clone(m.search_query, context.temp_allocator)
		menu_update_search_query(m, q_copy, win_w, win_h, theme_id, backdrop, rail_collapsed, catalog, i18n)
		return
	}

	for li in 0 ..< MENU_MAX_LEVELS {
		lvl := &m.levels[li]
		if !lvl.open || lvl.sub_id == .None do continue
		populate_submenu_items(m, lvl, lvl.sub_id, theme_id, backdrop, rail_collapsed, m.context_session_id, m.context_is_pinned, catalog, i18n)
	}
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
	i18n: ^I18n_State,
) {
	if !m.open || !m.show_search do return
	if len(m.search_query) > 0 do delete(m.search_query)
	m.search_query = strings.clone(new_query)
	if i18n != nil {
		m.built_locale = i18n.locale
		m.built_pseudo = i18n.pseudo_mode
	}

	for k := 1; k < MENU_MAX_LEVELS; k += 1 {
		m.levels[k].open = false
		m.levels[k].items_id = 0
		m.levels[k].sub_id = .None
		clear_menu_level_items(&m.levels[k])
	}
	lvl := &m.levels[0]
	lvl.safe_tri.has_open_submenu = false
	anchor := Vec2{lvl.rect.x0, lvl.rect.y0}

	q := strings.trim_space(m.search_query)
	if len(q) == 0 {
		sub := m.root_sub_id != .None ? m.root_sub_id : Menu_Submenu_Id.Root_Board2
		lvl.sub_id = sub
		populate_submenu_items(m, lvl, sub, theme_id, backdrop, rail_collapsed, m.context_session_id, m.context_is_pinned, catalog, i18n)
	} else {
		lq := strings.to_lower(q, context.temp_allocator)
		clear_menu_level_items(lvl)
		sub_pool := [?]Menu_Submenu_Id{
			m.root_sub_id != .None ? m.root_sub_id : Menu_Submenu_Id.Root_Board2,
			.Sub_Split, .Sub_Move, .Sub_Add_View, .Sub_Backdrop, .Sub_Workspace, .Sub_Theme_Dark, .Sub_Theme_Light,
		}
		tmp: Menu_Level
		defer {
			clear_menu_level_items(&tmp)
			delete(tmp.items)
		}
		for sid in sub_pool {
			if sid == .Sub_Split && !m.in_coding do continue
			if sid == .Sub_Move && (!m.in_coding || !m.has_move_targets) do continue
			if sid == .Sub_Add_View && (!m.in_coding || !panes_mask_has_addable_views(m.open_panes)) do continue
			populate_submenu_items(m, &tmp, sid, theme_id, backdrop, rail_collapsed, m.context_session_id, m.context_is_pinned, catalog, i18n)
			for it in tmp.items {
				if it.separator || it.disabled || it.submenu_id != .None do continue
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
				cloned.action = menu_action_clone(cloned.action)
				append(&lvl.items, cloned)
				if len(lvl.items) >= 16 do break
			}
			if len(lvl.items) >= 16 do break
		}
	}
	lvl.hovered_idx = len(lvl.items) > 0 ? 0 : -1
	lvl.rect, lvl.on_left = layout_menu_rect(lvl.items[:], anchor, win_w, win_h, is_submenu = false, parent_rect = {}, has_search = true)
}

menu_find_submenu_idx :: proc(m: ^Menu_State, level_idx: int, sub_id: Menu_Submenu_Id) -> int {
	if !m.open || level_idx < 0 || level_idx >= MENU_MAX_LEVELS do return -1
	lvl := &m.levels[level_idx]
	if !lvl.open do return -1
	for it, idx in lvl.items {
		if it.submenu_id == sub_id do return idx
	}
	return -1
}

menu_item_center_y :: proc(m: ^Menu_State, level_idx, item_idx: int) -> f32 {
	return menu_item_y(m, level_idx, item_idx) + MENU_ITEM_HEIGHT_DP * 0.5
}

// Programmatically opens a specific submenu path by item index.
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
	i18n: ^I18n_State,
) {
	if !m.open || level_idx < 0 || level_idx >= MENU_MAX_LEVELS do return
	lvl := &m.levels[level_idx]
	if !lvl.open || item_idx < 0 || item_idx >= len(lvl.items) do return
	lvl.hovered_idx = item_idx
	lvl.pending_hover_idx = item_idx
	row_y := menu_item_y(m, level_idx, item_idx)
	m.last_cursor = {lvl.rect.x0 + rect_w(lvl.rect) * 0.55, row_y + MENU_ITEM_HEIGHT_DP * 0.5}
	sync_child_submenu(m, level_idx, item_idx, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog, i18n)
}

// Expands a submenu by its stable `Menu_Submenu_Id` (avoids brittle index assumptions).
menu_expand_submenu :: proc(
	m: ^Menu_State,
	level_idx: int,
	sub_id: Menu_Submenu_Id,
	win_w, win_h: f32,
	now_s: f64,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	catalog: ^Theme_Catalog,
	i18n: ^I18n_State,
) -> bool {
	idx := menu_find_submenu_idx(m, level_idx, sub_id)
	if idx < 0 do return false
	menu_expand_item(m, level_idx, idx, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog, i18n)
	return true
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
	i18n: ^I18n_State,
) -> bool {
	if !m.open do return false
	if m.scheduled_wakeup_at_s > 0 && now_s >= m.scheduled_wakeup_at_s {
		m.scheduled_wakeup_at_s = 0
		return menu_pointer_move(m, m.last_cursor, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog, i18n)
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
	i18n: ^I18n_State,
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
				sync_child_submenu(m, hit_level, resolved, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog, i18n)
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
		sync_child_submenu(m, hit_level, resolved, win_w, win_h, now_s, theme_id, backdrop, rail_collapsed, catalog, i18n)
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
				act := menu_action_clone(item.action, context.temp_allocator)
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
// Draws only subtle geometric strokes (no debug `aim ±8 dp` text pill on screen).
Safe_Tri_Draw_Data :: struct {
	apex:    Vec2,
	aim:     Vec2,
	c_top:   Vec2,
	c_bot:   Vec2,
	accent:  Color,
}

@(private)
safe_tri_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Safe_Tri_Draw_Data)(box.custom_user)
	if d == nil do return
	clip := Rect{0, 0, dl.width_dp, dl.height_dp}
	// Drawn underneath menu panels (`LAYER_CONTEXT_MENU - 1`) so geometry never obscures menu text.
	edge_col := color_with_alpha(d.accent, 0.52)
	dl_push_stroke_segment(dl, d.apex, d.c_top, 1.25, edge_col, clip)
	dl_push_stroke_segment(dl, d.apex, d.c_bot, 1.25, edge_col, clip)
	dl_push_stroke_segment(dl, d.c_top, d.c_bot, 1.25, color_with_alpha(d.accent, 0.35), clip)
	dl_push_stroke_segment(dl, d.apex, d.aim, 1.75, color_with_alpha(d.accent, 0.72), clip)
}

// Builds L3 Frosted Glass Cascading Menu levels as genuine `UI_Box` trees at `layer = 1008`!
menu_build_ui :: proc(m: ^Menu_State, ctx: ^UI_Context, theme: ^Theme, i18n: ^I18n_State, tri_draw: ^Safe_Tri_Draw_Data) {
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
			apex   = apex,
			aim    = aim,
			c_top  = {nx, sub.rect.y0},
			c_bot  = {nx, sub.rect.y1},
			accent = theme.accent_color,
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
		panel.aria.label = ui_frame_string(ctx, li == 0 ? i18n_tr(i18n, .Menu_Context_Menu) : i18n_tr(i18n, .Menu_Submenu))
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

		// Top embedded `4dp` instant search filter box on level 0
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
			stxt.text = len(m.search_query) > 0 ? ui_frame_string(ctx, m.search_query) : ui_frame_string(ctx, i18n_tr(i18n, .Menu_Search_Actions))
			stxt.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			stxt.style.font = {size_dp = 10.5}
			stxt.style.text_color = len(m.search_query) > 0 ? theme.text_color : theme.text_muted_color
			ui_pop_parent(ctx)

			sp := ui_make_box_s(ctx, "##menu_search_gap", {.No_Touchy})
			sp.style.size = {ui_pct(1.0, 0.0), ui_px(4.0, 1.0)}
		}

		// Wrap long submenus in a scrollable viewport with right gutter so scrollbar never covers row hover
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
				slot.icon_color = item.disabled ? txt_col : (item.danger ? theme.status_red : theme.text_muted_color)
			}

			// Optional 3-stripe theme palette swatch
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
				sc.text = ui_frame_string(ctx, item.shortcut)
				sc.style.size = {ui_text_sz(2.0, 1.0), ui_px(MENU_ITEM_HEIGHT_DP, 1.0)}
				sc.style.font = {size_dp = 9.5}
				sc.style.text_color = item.disabled ? txt_col : theme.text_muted_color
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
	i18n: ^I18n_State,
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
			m.levels[k].sub_id = .None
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
			m.levels[k].sub_id = .None
			clear_menu_level_items(&m.levels[k])
		}
		clear_menu_level_items(child)
		populate_submenu_items(m, child, sub_id, theme_id, backdrop, rail_collapsed, m.context_session_id, m.context_is_pinned, catalog, i18n)
		child.open = true
		child.items_id = key
		child.sub_id = sub_id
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
	m: ^Menu_State,
	lvl: ^Menu_Level,
	sub_id: Menu_Submenu_Id,
	theme_id: string,
	backdrop: proto.Backdrop_Kind,
	rail_collapsed: bool,
	session_id: string,
	is_pinned: bool,
	catalog: ^Theme_Catalog,
	i18n: ^I18n_State,
) {
	platform := m != nil ? m.platform : proto.Platform_Kind.Unknown
	in_coding := m != nil ? m.in_coding : false
	can_zoom_pane := m != nil ? m.can_zoom_pane : false
	can_close_pane := m != nil ? m.can_close_pane : false
	can_split_edges := m != nil ? m.can_split_edges : [Pane_Edge]bool{}
	move_targets := m != nil ? m.move_targets : [Pane_Direction]bool{}
	has_move_targets := m != nil ? m.has_move_targets : false
	rail_forced_mini := m != nil ? m.rail_forced_mini : false
	open_panes := m != nil ? m.open_panes : bit_set[Pane_Kind]{}
	add_view_has_target := m != nil ? m.add_view_has_target : false
	add_view_target_group := m != nil ? m.add_view_target_group : 0
	has_sel_copy := m != nil ? m.has_selection_copy : false
	has_sel_quote := m != nil ? m.has_selection_quote : false
	has_editor_edit := m != nil ? m.has_editor_edit : false
	editor_has_selection := m != nil ? m.editor_has_selection : false
	editor_can_edit := m != nil ? m.editor_can_edit : true
	editor_is_composer := m != nil ? m.editor_is_composer : true
	editor_answer_req_id := m != nil ? m.editor_answer_req_id : ""

	clear_menu_level_items(lvl)
	tr :: proc(i18n: ^I18n_State, key: I18n_Key) -> string {
		if i18n == nil do return ""
		return i18n_tr(i18n, key)
	}
	sc :: proc(platform: proto.Platform_Kind, cmd: Shortcut_Command) -> string {
		return shortcut_format(platform, cmd, context.temp_allocator)
	}
	push :: proc(lvl: ^Menu_Level, item: Menu_Item) {
		it := item
		if len(it.label) > 0 do it.label = strings.clone(it.label)
		if len(it.shortcut) > 0 do it.shortcut = strings.clone(it.shortcut)
		it.action = menu_action_clone(it.action)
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
		if has_editor_edit {
			push(lvl, Menu_Item{
				label    = tr(i18n, .Common_Cut),
				shortcut = sc(platform, .Edit_Cut),
				icon     = .Scissors,
				disabled = !editor_has_selection || !editor_can_edit,
				action   = {kind = .Edit_Cut, arg_bool = editor_is_composer, arg_str = editor_answer_req_id},
			})
			push(lvl, Menu_Item{
				label    = tr(i18n, .Common_Copy),
				shortcut = sc(platform, .Edit_Copy),
				icon     = .Copy,
				disabled = !editor_has_selection,
				action   = {kind = .Edit_Copy, arg_bool = editor_is_composer, arg_str = editor_answer_req_id},
			})
			push(lvl, Menu_Item{
				label    = tr(i18n, .Common_Paste),
				shortcut = sc(platform, .Edit_Paste),
				icon     = .Clipboard,
				disabled = !editor_can_edit,
				action   = {kind = .Edit_Paste, arg_bool = editor_is_composer, arg_str = editor_answer_req_id},
			})
			push(lvl, Menu_Item{separator = true})
		} else if has_sel_copy {
			push(lvl, Menu_Item{label = tr(i18n, .Common_Copy), shortcut = sc(platform, .Edit_Copy), icon = .Copy, action = {kind = .Copy_Selection}})
			if has_sel_quote {
				push(lvl, Menu_Item{label = tr(i18n, .Menu_Quote_In_Reply), shortcut = sc(platform, .Quote_Reply), icon = .Quote, action = {kind = .Quote_Selection}})
			}
			push(lvl, Menu_Item{separator = true})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Rail_New_Session), shortcut = sc(platform, .New_Session), icon = .Plus, action = {kind = .New_Session}})
		push(lvl, Menu_Item{label = tr(i18n, .Palette_Title), shortcut = sc(platform, .Command_Menu), icon = .Command, action = {kind = .Open_Command_Palette}})
		push(lvl, Menu_Item{separator = true})
		// C7 middle section order matching ContextMenu.dc.html: Split pane, Switch theme, Move to, System backdrop, Add a view.
		if in_coding {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Split_Pane), icon = .Columns_2, submenu_id = .Sub_Split})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Switch_Theme), icon = .Palette, submenu_id = .Sub_Theme})
		if in_coding && has_move_targets {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_To), icon = .Layers, submenu_id = .Sub_Move})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop), icon = .Layers, submenu_id = .Sub_Backdrop})
		if in_coding && panes_mask_has_addable_views(open_panes) {
			push(lvl, Menu_Item{label = tr(i18n, .Tab_Add_View), icon = .Plus, submenu_id = .Sub_Add_View})
		}
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Workspace_View), icon = .Panel_Left, submenu_id = .Sub_Workspace})
		push(lvl, Menu_Item{label = tr(i18n, .Window_Engine_Switch_To_Classic), shortcut = sc(platform, .Toggle_Engine), icon = .Globe, action = {kind = .Toggle_Classic}})

	case .Root_Board2:
		if in_coding {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Split_Pane), icon = .Columns_2, submenu_id = .Sub_Split})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Switch_Theme), icon = .Palette, submenu_id = .Sub_Theme})
		if in_coding && has_move_targets {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_To), icon = .Layers, submenu_id = .Sub_Move})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop), icon = .Layers, submenu_id = .Sub_Backdrop})
		if in_coding && panes_mask_has_addable_views(open_panes) {
			push(lvl, Menu_Item{label = tr(i18n, .Tab_Add_View), icon = .Plus, submenu_id = .Sub_Add_View})
		}
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = tr(i18n, .Classic_Open), shortcut = sc(platform, .Toggle_Engine), icon = .Globe, action = {kind = .Toggle_Classic}})

	case .Root_Add_View, .Sub_Add_View:
		for pk in ADD_VIEW_CANDIDATES {
			if pk in open_panes do continue
			push(lvl, Menu_Item{
				label  = pane_kind_label(pk, i18n),
				icon   = pane_kind_icon(pk),
				action = {
					kind             = .Open_Pane_View,
					pane             = pk,
					has_target_group = add_view_has_target,
					target_group     = add_view_target_group,
				},
			})
		}

	case .Sub_Split:
		if !in_coding do return
		push(lvl, Menu_Item{
			label    = tr(i18n, .Menu_Split_Right),
			shortcut = sc(platform, .Split_Right),
			icon     = .Columns_2,
			disabled = !can_split_edges[.Right],
			action   = {kind = .Split_Pane, split_edge = .Right},
		})
		push(lvl, Menu_Item{
			label    = tr(i18n, .Menu_Split_Down),
			shortcut = sc(platform, .Split_Down),
			icon     = .Rows_2,
			disabled = !can_split_edges[.Bottom],
			action   = {kind = .Split_Pane, split_edge = .Bottom},
		})
		push(lvl, Menu_Item{
			label    = tr(i18n, .Menu_Split_Left),
			shortcut = sc(platform, .Split_Left),
			icon     = .Panel_Left,
			disabled = !can_split_edges[.Left],
			action   = {kind = .Split_Pane, split_edge = .Left},
		})
		push(lvl, Menu_Item{
			label    = tr(i18n, .Menu_Split_Up),
			shortcut = sc(platform, .Split_Up),
			icon     = .Split_Up,
			disabled = !can_split_edges[.Top],
			action   = {kind = .Split_Pane, split_edge = .Top},
		})
		if can_zoom_pane || can_close_pane {
			push(lvl, Menu_Item{separator = true})
		}
		if can_zoom_pane {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Zoom_Pane), shortcut = sc(platform, .Zoom_Pane), icon = .Maximize, action = {kind = .Toggle_Zoom_Pane}})
		}
		if can_close_pane {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Close_Pane), shortcut = sc(platform, .Close_Pane), icon = .X, action = {kind = .Close_Active_Pane}})
		}

	case .Sub_Move:
		if !in_coding || !has_move_targets do return
		if move_targets[.Left] {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_Group_Left), icon = .Panel_Left, action = {kind = .Move_Pane, move_dir = .Left}})
		}
		if move_targets[.Right] {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_Group_Right), icon = .Columns_2, action = {kind = .Move_Pane, move_dir = .Right}})
		}
		if move_targets[.Up] {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_Group_Up), icon = .Split_Up, action = {kind = .Move_Pane, move_dir = .Up}})
		}
		if move_targets[.Down] {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Move_Group_Down), icon = .Rows_2, action = {kind = .Move_Pane, move_dir = .Down}})
		}

	case .Root_Session:
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Rename_Session), icon = .Pencil, action = {kind = .Open_Rename_Palette, arg_str = session_id}})
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Open_Session_Settings), icon = .Settings, action = {kind = .Open_Session_Settings, arg_str = session_id}})
		push(lvl, Menu_Item{
			label   = is_pinned ? tr(i18n, .Menu_Unpin_Session) : tr(i18n, .Menu_Pin_Session),
			icon    = .Pin,
			checked = is_pinned,
			action  = {kind = .Pin_Session, arg_str = session_id, arg_bool = !is_pinned},
		})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Switch_Theme), icon = .Palette, submenu_id = .Sub_Theme})
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop), icon = .Layers, submenu_id = .Sub_Backdrop})
		push(lvl, Menu_Item{separator = true})
		push(lvl, Menu_Item{
			label  = tr(i18n, .Common_Archive),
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
		dark_cnt, light_cnt := 0, 0
		for p in catalog.palettes {
			if p.is_dark do dark_cnt += 1
			else do light_cnt += 1
		}
		push(lvl, Menu_Item{separator = true})
		dark_lbl := i18n != nil ? i18n_tr_fmt(i18n, .Menu_Theme_Dark_Group_Count, {{key = "count", value = fmt.tprintf("%d", dark_cnt)}}) : ""
		light_lbl := i18n != nil ? i18n_tr_fmt(i18n, .Menu_Theme_Light_Group_Count, {{key = "count", value = fmt.tprintf("%d", light_cnt)}}) : ""
		push(lvl, Menu_Item{label = dark_lbl, icon = .Moon, submenu_id = .Sub_Theme_Dark})
		push(lvl, Menu_Item{label = light_lbl, icon = .Sun, submenu_id = .Sub_Theme_Light})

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
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop_Mica), checked = backdrop == .Mica, radio = true, action = {kind = .Set_Backdrop, backdrop = .Mica}})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop_Acrylic), checked = backdrop == .Acrylic, radio = true, action = {kind = .Set_Backdrop, backdrop = .Acrylic}})
		if platform != .Windows {
			push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop_Vibrancy), checked = backdrop == .Vibrancy, radio = true, action = {kind = .Set_Backdrop, backdrop = .Vibrancy}})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Backdrop_Opaque), checked = backdrop == .None, radio = true, action = {kind = .Set_Backdrop, backdrop = .None}})

	case .Sub_Workspace:
		if !rail_forced_mini {
			push(lvl, Menu_Item{label = rail_collapsed ? tr(i18n, .Rail_Expand) : tr(i18n, .Rail_Collapse), shortcut = sc(platform, .Toggle_Sidebar), icon = .Panel_Left, action = {kind = .Toggle_Rail}})
		}
		push(lvl, Menu_Item{label = tr(i18n, .Rail_Open_Inbox), shortcut = sc(platform, .Open_Inbox), icon = .Inbox, action = {kind = .Open_Inbox}})
		push(lvl, Menu_Item{label = tr(i18n, .Rail_Open_Home), icon = .Pi_Logo, action = {kind = .Open_Home}})
		push(lvl, Menu_Item{label = tr(i18n, .Rail_Open_Settings), shortcut = sc(platform, .Open_Settings), icon = .Settings, action = {kind = .Open_Settings}})
		push(lvl, Menu_Item{label = tr(i18n, .Menu_Open_Plugins), icon = .Puzzle, action = {kind = .Open_Plugins}})
	}
}

@(private)
clear_menu_level_items :: proc(lvl: ^Menu_Level) {
	for &it in lvl.items {
		if len(it.label) > 0 do delete(it.label)
		if len(it.shortcut) > 0 do delete(it.shortcut)
		menu_action_destroy(&it.action)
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
layout_menu_rect :: proc(items: []Menu_Item, anchor: Vec2, win_w, win_h: f32, is_submenu: bool, parent_rect: Rect, has_search: bool, min_width_dp: f32 = MENU_MIN_WIDTH_DP) -> (r: Rect, on_left: bool) {
	total_h: f32 = MENU_PADDING_DP * 2.0 + (has_search ? MENU_SEARCH_HEIGHT_DP : 0.0)
	max_w: f32 = min_width_dp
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

DROPDOWN_MAX_H_DP      :: f32(320.0)
DROPDOWN_HEADER_H_DP   :: f32(20.0)
DROPDOWN_OPTION_H_DP    :: f32(26.0)
DROPDOWN_PATH_OPT_H_DP  :: f32(24.0)
DROPDOWN_SEPARATOR_H_DP :: f32(9.0)

Dropdown_Kind :: enum u8 {
	None = 0,
	Send_Mode,
	Project,
	Language,
	Model,
	Thinking_Level,
	Files_Path,
}

Dropdown_Option :: struct {
	label:        string,
	note:         string,
	shortcut:     string,
	icon:         Icon_Kind,
	selected:     bool,
	is_header:    bool,
	is_separator: bool,
	is_disabled:  bool,
	identity_key: string,
	action:       Menu_Action,
}

Dropdown_State :: struct {
	open:                 bool,
	kind:                 Dropdown_Kind,
	open_time_s:          f64,
	rect:                 Rect,
	anchor_rect:          Rect,
	opened_above:         bool,
	win_w:                f32,
	win_h:                f32,
	active_val:           string,
	active_mode:          proto.Send_Mode,
	platform:             proto.Platform_Kind,
	session_id:           string,
	files_working_folder: string,
	files_show_hidden:    bool,
	highlighted_idx:      int,
	scroll_to_idx:        int,
	scroll_center_once:   bool,
	last_scroll_y:        f32,
	built_locale:         Locale,
	built_pseudo:         bool,
	options:              [dynamic]Dropdown_Option,
}

@(private)
dropdown_option_selectable :: proc(opt: Dropdown_Option) -> bool {
	return !opt.is_header && !opt.is_separator && !opt.is_disabled
}

@(private)
dropdown_option_height :: proc(dd: ^Dropdown_State, opt: Dropdown_Option) -> f32 {
	if opt.is_separator do return DROPDOWN_SEPARATOR_H_DP
	if opt.is_header do return DROPDOWN_HEADER_H_DP
	if dd.kind == .Files_Path do return DROPDOWN_PATH_OPT_H_DP
	return DROPDOWN_OPTION_H_DP
}

@(private)
dropdown_clear_options :: proc(dd: ^Dropdown_State) {
	for &opt in dd.options {
		if len(opt.label) > 0 do delete(opt.label)
		if len(opt.note) > 0 do delete(opt.note)
		if len(opt.shortcut) > 0 do delete(opt.shortcut)
		if len(opt.identity_key) > 0 do delete(opt.identity_key)
		menu_action_destroy(&opt.action)
	}
	clear(&dd.options)
}

@(private)
dropdown_append_opt :: proc(dd: ^Dropdown_State, opt: Dropdown_Option) {
	owned := opt
	if len(opt.label) > 0 do owned.label = strings.clone(opt.label)
	if len(opt.note) > 0 do owned.note = strings.clone(opt.note)
	if len(opt.shortcut) > 0 do owned.shortcut = strings.clone(opt.shortcut)
	if len(opt.identity_key) > 0 do owned.identity_key = strings.clone(opt.identity_key)
	owned.action = menu_action_clone(opt.action)
	append(&dd.options, owned)
}

dropdown_destroy :: proc(dd: ^Dropdown_State) {
	dropdown_clear_options(dd)
	delete(dd.options)
	if len(dd.active_val) > 0 {
		delete(dd.active_val)
		dd.active_val = ""
	}
	if len(dd.session_id) > 0 {
		delete(dd.session_id)
		dd.session_id = ""
	}
	if len(dd.files_working_folder) > 0 {
		delete(dd.files_working_folder)
		dd.files_working_folder = ""
	}
}

dropdown_close :: proc(dd: ^Dropdown_State) {
	dd.open = false
	dd.kind = .None
	dd.highlighted_idx = -1
	dd.scroll_to_idx = -1
	dd.scroll_center_once = false
	dd.last_scroll_y = 0
	dd.files_show_hidden = false
	dropdown_clear_options(dd)
	if len(dd.active_val) > 0 {
		delete(dd.active_val)
		dd.active_val = ""
	}
	if len(dd.session_id) > 0 {
		delete(dd.session_id)
		dd.session_id = ""
	}
	if len(dd.files_working_folder) > 0 {
		delete(dd.files_working_folder)
		dd.files_working_folder = ""
	}
}

@(private)
dropdown_pick_default_highlight :: proc(dd: ^Dropdown_State) -> int {
	for opt, i in dd.options {
		if opt.selected && dropdown_option_selectable(opt) {
			return i
		}
	}
	for opt, i in dd.options {
		if dropdown_option_selectable(opt) {
			return i
		}
	}
	return -1
}

@(private)
dropdown_compute_rect :: proc(dd: ^Dropdown_State) {
	win_w := dd.win_w > 0 ? dd.win_w : 1440.0
	win_h := dd.win_h > 0 ? dd.win_h : 900.0
	content_h: f32 = MENU_PADDING_DP * 2.0
	min_base: f32 = 240.0
	if dd.kind == .Thinking_Level {
		min_base = 184.0
	} else if dd.kind == .Files_Path {
		min_base = 280.0
	}
	max_w: f32 = max(rect_w(dd.anchor_rect), min_base)
	for opt in dd.options {
		content_h += dropdown_option_height(dd, opt)
		if opt.is_separator do continue
		if opt.is_header {
			lw := fallback_measure_text(opt.label, dd.kind == .Files_Path ? 11.0 : 9.5, false, dd.kind != .Files_Path) + 28.0
			if lw > max_w do max_w = lw
		} else {
			extra: f32 = dd.kind == .Files_Path ? 76.0 : 46.0
			font_sz: f32 = dd.kind == .Files_Path ? 12.0 : 11.0
			lw := fallback_measure_text(opt.label, font_sz, false) + extra
			if len(opt.note) > 0 {
				lw += fallback_measure_text(opt.note, 9.5, false) + 18.0
			}
			if len(opt.shortcut) > 0 {
				lw += fallback_measure_text(opt.shortcut, 9.5, false) + 14.0
			}
			if lw > max_w do max_w = lw
		}
	}
	max_h := min(DROPDOWN_MAX_H_DP, max(80.0, win_h - 16.0))
	need_scroll := content_h > max_h + 0.5
	if need_scroll {
		max_w += 12.0
	}
	cap_w := dd.kind == .Files_Path ? max(180.0, win_w - 16.0) : min(360.0, max(180.0, win_w - 16.0))
	w := min(max_w, cap_w)
	h := min(content_h, max_h)

	avail_below := win_h - dd.anchor_rect.y1 - 8.0
	avail_above := dd.anchor_rect.y0 - 8.0
	x := clamp(dd.anchor_rect.x0, 8.0, max(8.0, win_w - w - 8.0))
	y: f32
	if h <= avail_below {
		y = dd.anchor_rect.y1 + 4.0
		dd.opened_above = false
	} else if avail_above >= avail_below {
		h = min(h, max(60.0, avail_above - 4.0))
		y = max(8.0, dd.anchor_rect.y0 - h - 4.0)
		dd.opened_above = true
	} else {
		h = min(h, max(60.0, avail_below - 4.0))
		y = dd.anchor_rect.y1 + 4.0
		dd.opened_above = false
	}
	dd.rect = Rect{x, y, x + w, y + h}
}

@(private)
dropdown_populate_options :: proc(
	dd: ^Dropdown_State,
	store: ^proto.Stream_Store,
	i18n: ^I18n_State,
) {
	dropdown_clear_options(dd)
	if i18n != nil {
		dd.built_locale = i18n.locale
		dd.built_pseudo = i18n.pseudo_mode
	}
	switch dd.kind {
	case .None:
	case .Send_Mode:
		steer_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Steer) : ""
		steer_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Steer_Desc) : ""
		fu_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Follow_Up) : ""
		fu_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Follow_Up_Desc) : ""
		chat_lbl := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Chat) : ""
		chat_desc := i18n != nil ? i18n_tr(i18n, .Composer_Mode_Chat_Desc) : ""
		fu_sc := shortcut_format(dd.platform, .Send_Follow_Up)
		dropdown_append_opt(dd, Dropdown_Option{label = steer_lbl, note = steer_desc, icon = .Send, selected = dd.active_mode == .Steer, identity_key = "mode:steer", action = {kind = .Set_Send_Mode, send_mode = .Steer}})
		dropdown_append_opt(dd, Dropdown_Option{label = fu_lbl, note = fu_desc, shortcut = fu_sc, icon = .Clock, selected = dd.active_mode == .Follow_Up, identity_key = "mode:follow-up", action = {kind = .Set_Send_Mode, send_mode = .Follow_Up}})
		dropdown_append_opt(dd, Dropdown_Option{label = chat_lbl, note = chat_desc, icon = .Users, selected = dd.active_mode == .Chat, identity_key = "mode:chat", action = {kind = .Set_Send_Mode, send_mode = .Chat}})
	case .Project:
		if store != nil {
			for proj in store.projects {
				if proj.archived do continue
				dropdown_append_opt(dd, Dropdown_Option{
					label        = len(proj.name) > 0 ? proj.name : proj.id,
					icon         = .Folder,
					selected     = len(dd.active_val) > 0 && dd.active_val == proj.id,
					identity_key = fmt.tprintf("proj:%s", proj.id),
					action       = {kind = .Set_Start_Project, arg_str = proj.id},
				})
			}
		}
		no_proj_lbl := i18n != nil ? i18n_tr(i18n, .Start_No_Project) : ""
		dropdown_append_opt(dd, Dropdown_Option{
			label        = no_proj_lbl,
			icon         = .Message_Square,
			selected     = len(dd.active_val) == 0,
			identity_key = "proj:",
			action       = {kind = .Set_Start_Project, arg_str = ""},
		})
	case .Language:
		sys_lbl := i18n != nil ? i18n_tr(i18n, .Account_Preferences_Language_System) : ""
		zh_lbl := i18n != nil ? i18n_tr(i18n, .Account_Preferences_Language_Zh_Hans) : ""
		en_lbl := i18n != nil ? i18n_tr(i18n, .Account_Preferences_Language_En) : ""
		dropdown_append_opt(dd, Dropdown_Option{
			label        = sys_lbl,
			selected     = len(dd.active_val) == 0,
			identity_key = "lang:",
			action       = {kind = .Set_Language, arg_str = ""},
		})
		dropdown_append_opt(dd, Dropdown_Option{
			label        = zh_lbl,
			selected     = dd.active_val == "zh-Hans",
			identity_key = "lang:zh-Hans",
			action       = {kind = .Set_Language, arg_str = "zh-Hans"},
		})
		dropdown_append_opt(dd, Dropdown_Option{
			label        = en_lbl,
			selected     = dd.active_val == "en",
			identity_key = "lang:en",
			action       = {kind = .Set_Language, arg_str = "en"},
		})
	case .Model:
		non_empty_providers := 0
		if store != nil {
			for pr in store.models_providers {
				if len(pr.models) > 0 do non_empty_providers += 1
			}
		}
		show_groups := non_empty_providers > 1
		if store != nil {
			for pr in store.models_providers {
				if len(pr.models) == 0 do continue
				if show_groups {
					grp_lbl := len(pr.provider_name) > 0 ? pr.provider_name : (len(pr.name) > 0 ? pr.name : pr.provider)
					dropdown_append_opt(dd, Dropdown_Option{
						label     = grp_lbl,
						is_header = true,
					})
				}
				for m in pr.models {
					is_cur := store.models_has_current && store.models_current.provider == pr.provider && store.models_current.model == m.model
					lbl := len(m.name) > 0 ? m.name : m.model
					ctx_note := format_context_window(m.context_window)
					dropdown_append_opt(dd, Dropdown_Option{
						label        = lbl,
						note         = ctx_note,
						selected     = is_cur,
						identity_key = fmt.tprintf("m:%s\x1f%s", pr.provider, m.model),
						action       = {kind = .Set_Model, arg_str = dd.session_id, arg_str2 = pr.provider, arg_str3 = m.model},
					})
				}
			}
		}
		if store != nil && store.models_partial {
			dropdown_append_opt(dd, Dropdown_Option{
				label        = i18n != nil ? i18n_tr(i18n, .Composer_Models_Loading) : "",
				icon         = .Clock,
				is_disabled  = true,
				identity_key = "__partial",
			})
		} else if non_empty_providers == 0 {
			dropdown_append_opt(dd, Dropdown_Option{
				label        = i18n != nil ? i18n_tr(i18n, .Settings_Providers_Empty) : "",
				is_disabled  = true,
				identity_key = "__empty",
			})
			dropdown_append_opt(dd, Dropdown_Option{
				label        = i18n != nil ? i18n_tr(i18n, .Rail_Open_Settings) : "",
				icon         = .Settings,
				identity_key = "__open_settings",
				action       = {kind = .Open_Settings},
			})
		}
	case .Thinking_Level:
		cur_lvl := (store != nil && store.models_has_current) ? store.models_current.thinking : ""
		if len(cur_lvl) > 0 && !thinking_level_is_known(cur_lvl) {
			dropdown_append_opt(dd, Dropdown_Option{
				label        = cur_lvl,
				selected     = true,
				identity_key = fmt.tprintf("t:%s", cur_lvl),
				action       = {kind = .Set_Thinking_Level, arg_str = dd.session_id, arg_str2 = cur_lvl},
			})
		}
		for lvl in THINKING_LEVELS {
			dropdown_append_opt(dd, Dropdown_Option{
				label        = thinking_level_label(i18n, lvl),
				selected     = cur_lvl == lvl,
				identity_key = fmt.tprintf("t:%s", lvl),
				action       = {kind = .Set_Thinking_Level, arg_str = dd.session_id, arg_str2 = lvl},
			})
		}
	case .Files_Path:
		hdr_lbl := i18n != nil ? i18n_tr(i18n, .Files_Parent_Folders) : ""
		dropdown_append_opt(dd, Dropdown_Option{label = hdr_lbl, is_header = true, identity_key = "fp:hdr"})
		cur_path := dd.active_val
		if len(cur_path) == 0 && store != nil {
			cur_path = store.files_path
		}
		top := proto.store_files_top_boundary(store, cur_path)
		ancestors := proto.path_ancestors(cur_path, top, context.temp_allocator)
		for anc, idx in ancestors {
			target_arg := anc.path
			if len(dd.files_working_folder) > 0 {
				if depth, ok := proto.path_is_below(dd.files_working_folder, anc.path); ok && depth == 0 {
					target_arg = ""
				}
			}
			dropdown_append_opt(dd, Dropdown_Option{
				label        = anc.path,
				icon         = idx == 0 ? .Folder_Open : .Folder,
				selected     = idx == 0,
				identity_key = fmt.tprintf("fp:anc:%s", anc.path),
				action       = {kind = .Files_Set_Browse_Path, arg_str = target_arg},
			})
		}
		dropdown_append_opt(dd, Dropdown_Option{is_separator = true, identity_key = "fp:sep"})
		at_working := len(dd.files_working_folder) == 0
		if !at_working && len(cur_path) > 0 {
			if depth, ok := proto.path_is_below(dd.files_working_folder, cur_path); ok && depth == 0 {
				at_working = true
			}
		}
		wf_lbl := i18n != nil ? i18n_tr(i18n, .Files_Working_Folder) : ""
		dropdown_append_opt(dd, Dropdown_Option{
			label        = wf_lbl,
			icon         = .Corner_Down_Left,
			is_disabled  = at_working,
			identity_key = "fp:working",
			action       = {kind = .Files_Set_Browse_Path, arg_str = ""},
		})
		hid_lbl := ""
		if i18n != nil {
			hid_lbl = i18n_tr(i18n, dd.files_show_hidden ? .Files_Hide_Hidden : .Files_Show_Hidden)
		}
		dropdown_append_opt(dd, Dropdown_Option{
			label        = hid_lbl,
			icon         = .Eye,
			identity_key = "fp:hidden",
			action       = {kind = .Files_Toggle_Hidden},
		})
	}
}

@(private)
dropdown_restore_highlight :: proc(dd: ^Dropdown_State, prev_key: string) {
	if len(prev_key) > 0 {
		for opt, i in dd.options {
			if dropdown_option_selectable(opt) && opt.identity_key == prev_key {
				dd.highlighted_idx = i
				return
			}
		}
	}
	dd.highlighted_idx = dropdown_pick_default_highlight(dd)
}

dropdown_refresh_locale :: proc(dd: ^Dropdown_State, store: ^proto.Stream_Store, i18n: ^I18n_State) {
	if !dd.open || i18n == nil do return
	if dd.built_locale == i18n.locale && dd.built_pseudo == i18n.pseudo_mode do return
	prev_key := (dd.highlighted_idx >= 0 && dd.highlighted_idx < len(dd.options)) ? strings.clone(dd.options[dd.highlighted_idx].identity_key, context.temp_allocator) : ""
	dropdown_populate_options(dd, store, i18n)
	dropdown_compute_rect(dd)
	dropdown_restore_highlight(dd, prev_key)
}

// Updates an open Model or Thinking_Level dropdown in-place on live `replace_models` pushes
// without closing or losing the currently highlighted item (A3).
// Closes the dropdown if permissions, availability, or reasoning support are lost (V5).
dropdown_refresh_models :: proc(dd: ^Dropdown_State, store: ^proto.Stream_Store, i18n: ^I18n_State) {
	if !dd.open || (dd.kind != .Model && dd.kind != .Thinking_Level) do return
	if store == nil ||
	   store.models_session != dd.session_id ||
	   store.models_state == .Unavailable ||
	   proto.store_topic_status(store, .Models_List) == .Failed ||
	   !store.models_can_set ||
	   (dd.kind == .Thinking_Level && !models_thinking_levels_shown(store)) {
		dropdown_close(dd)
		return
	}
	prev_key := (dd.highlighted_idx >= 0 && dd.highlighted_idx < len(dd.options)) ? strings.clone(dd.options[dd.highlighted_idx].identity_key, context.temp_allocator) : ""
	dropdown_populate_options(dd, store, i18n)
	dropdown_compute_rect(dd)
	dropdown_restore_highlight(dd, prev_key)
}

dropdown_move_highlight :: proc(dd: ^Dropdown_State, delta: int) -> bool {
	if !dd.open || len(dd.options) == 0 || delta == 0 do return false
	n := len(dd.options)
	step := delta > 0 ? 1 : -1
	start := dd.highlighted_idx
	if start < 0 || start >= n {
		start = step > 0 ? -1 : n
	}
	for k in 1 ..= n {
		idx := ((start + step * k) % n + n) % n
		if dropdown_option_selectable(dd.options[idx]) {
			dd.highlighted_idx = idx
			dd.scroll_to_idx = idx
			dd.scroll_center_once = false
			return true
		}
	}
	return false
}

dropdown_jump_highlight :: proc(dd: ^Dropdown_State, to_end: bool) -> bool {
	if !dd.open || len(dd.options) == 0 do return false
	if to_end {
		for i := len(dd.options) - 1; i >= 0; i -= 1 {
			if dropdown_option_selectable(dd.options[i]) {
				dd.highlighted_idx = i
				dd.scroll_to_idx = i
				dd.scroll_center_once = false
				return true
			}
		}
	} else {
		for i in 0 ..< len(dd.options) {
			if dropdown_option_selectable(dd.options[i]) {
				dd.highlighted_idx = i
				dd.scroll_to_idx = i
				dd.scroll_center_once = false
				return true
			}
		}
	}
	return false
}

dropdown_activate_highlighted :: proc(dd: ^Dropdown_State) -> (ok: bool, act: Menu_Action) {
	if !dd.open || dd.highlighted_idx < 0 || dd.highlighted_idx >= len(dd.options) {
		return false, {}
	}
	opt := dd.options[dd.highlighted_idx]
	if !dropdown_option_selectable(opt) {
		return false, {}
	}
	act = menu_action_clone(opt.action, context.temp_allocator)
	dropdown_close(dd)
	return true, act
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
	session_id: string = "",
	files_working_folder: string = "",
	files_show_hidden: bool = false,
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
	dd.win_w = win_w
	dd.win_h = win_h
	if len(dd.active_val) > 0 do delete(dd.active_val)
	dd.active_val = len(active_val) > 0 ? strings.clone(active_val) : ""
	dd.active_mode = active_mode
	dd.platform = store != nil ? store.host_ctx.platform : .Unknown
	if len(dd.session_id) > 0 do delete(dd.session_id)
	eff_sid := len(session_id) > 0 ? session_id : (store != nil ? store.active_session_id : "")
	dd.session_id = len(eff_sid) > 0 ? strings.clone(eff_sid) : ""
	if len(dd.files_working_folder) > 0 do delete(dd.files_working_folder)
	dd.files_working_folder = len(files_working_folder) > 0 ? strings.clone(files_working_folder) : ""
	dd.files_show_hidden = files_show_hidden

	dropdown_populate_options(dd, store, i18n)
	dropdown_compute_rect(dd)
	dd.highlighted_idx = dropdown_pick_default_highlight(dd)
	dd.scroll_to_idx = dd.highlighted_idx
	dd.scroll_center_once = true
}

// Middle-truncates UTF-8 text (`prefix…suffix`) to fit `max_w` using `ctx` text measurement.
truncate_middle_utf8 :: proc(ctx: ^UI_Context, text: string, max_w: f32, font: UI_Font_Spec, ellipsis: string = "…", allocator := context.temp_allocator) -> string {
	if len(text) == 0 || max_w <= 0 do return text
	if ui_measure_text(ctx, text, font) <= max_w do return text

	// Collect UTF-8 rune byte boundaries.
	starts := make([dynamic]int, 0, len(text) + 1, context.temp_allocator)
	for _, byte_idx in text {
		append(&starts, byte_idx)
	}
	append(&starts, len(text))
	n_runes := len(starts) - 1
	if n_runes <= 2 do return text

	ell_w := ui_measure_text(ctx, ellipsis, font)
	if ell_w >= max_w do return strings.clone(ellipsis, allocator)

	// Binary search total kept runes `k` split evenly between head and tail (slightly favoring tail so filename stays legible).
	lo := 1
	hi := n_runes - 1
	best := 0
	for lo <= hi {
		mid := (lo + hi) / 2
		head_n := mid / 2
		tail_n := mid - head_n
		head := text[:starts[head_n]]
		tail := text[starts[n_runes - tail_n]:]
		cand := fmt.tprintf("%s%s%s", head, ellipsis, tail)
		if ui_measure_text(ctx, cand, font) <= max_w {
			best = mid
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	if best <= 0 do return strings.clone(ellipsis, allocator)
	head_n := best / 2
	tail_n := best - head_n
	return fmt.aprintf("%s%s%s", text[:starts[head_n]], ellipsis, text[starts[n_runes - tail_n]:], allocator = allocator)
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

	total_content_h: f32 = 0.0
	for opt in dd.options {
		total_content_h += dropdown_option_height(dd, opt)
	}
	view_h := max(DROPDOWN_PATH_OPT_H_DP, rect_h(dd.rect) - MENU_PADDING_DP * 2.0)
	need_scroll := total_content_h > view_h + 0.5

	panel := ui_make_box_s(ctx, fmt.tprintf("###UI__Dropdown_%d", int(dd.kind)), {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Listbox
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
	reveal_anchor := dd.opened_above ? Vec2{0.5, 1.0} : Vec2{0.5, 0.0}
	_ = ui_popup_reveal(ctx, panel, reveal_anchor, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(ctx, panel)
	sc := ui_scroll_begin(ctx, fmt.tprintf("##dd_scroll_%d", int(dd.kind)), {0, 0, need_scroll ? 10.0 : 0.0, 0}, 0)

	if dd.scroll_to_idx >= 0 && dd.scroll_to_idx < len(dd.options) {
		target_y0: f32 = 0.0
		for j in 0 ..< dd.scroll_to_idx {
			target_y0 += dropdown_option_height(dd, dd.options[j])
		}
		row_h := dropdown_option_height(dd, dd.options[dd.scroll_to_idx])
		target_y1 := target_y0 + row_h
		max_sy := max(0.0, total_content_h - view_h)
		if dd.scroll_center_once {
			next_sy := clamp(target_y0 - (view_h - row_h) * 0.5, 0.0, max_sy)
			sc.scroll.y = next_sy
			sc.scroll_target.y = next_sy
			dd.scroll_center_once = false
		} else {
			cur_sy := sc.scroll_target.y
			if target_y0 < cur_sy {
				next_sy := clamp(target_y0, 0.0, max_sy)
				sc.scroll.y = next_sy
				sc.scroll_target.y = next_sy
			} else if target_y1 > cur_sy + view_h {
				next_sy := clamp(target_y1 - view_h, 0.0, max_sy)
				sc.scroll.y = next_sy
				sc.scroll_target.y = next_sy
			}
		}
		dd.scroll_to_idx = -1
	}
	dd.last_scroll_y = sc.scroll.y

	is_files_path := dd.kind == .Files_Path
	path_text_max_w := max(60.0, rect_w(dd.rect) - MENU_PADDING_DP * 2.0 - 16.0 - 14.0 - 14.0 - 16.0 - (need_scroll ? 10.0 : 0.0))

	for opt, i in dd.options {
		if opt.is_separator {
			sep_wrap := ui_make_box_f(ctx, {.No_Touchy}, "##dd_sep_%d", i)
			sep_wrap.style.size = {ui_pct(1.0, 0.0), ui_px(DROPDOWN_SEPARATOR_H_DP, 1.0)}
			sep_wrap.style.direction = .X
			sep_wrap.style.align = {.Center, .Center}
			sep_wrap.style.padding = {8.0, 0, 8.0, 0}
			ui_push_parent(ctx, sep_wrap)
			line_b := ui_make_box_f(ctx, {.Draw_Background, .No_Touchy}, "##dd_sepl_%d", i)
			line_b.style.size = {ui_pct(1.0, 0.0), ui_px(1.0, 1.0)}
			line_b.style.background_color = theme.divider_color
			ui_pop_parent(ctx)
			continue
		}

		if opt.is_header {
			gh := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##dd_hdr_%d", i)
			gh.text = ui_frame_string(ctx, opt.label)
			gh.style.size = {ui_pct(1.0, 0.0), ui_px(DROPDOWN_HEADER_H_DP, 1.0)}
			gh.style.padding = is_files_path ? [4]f32{8.0, 4.0, 8.0, 2.0} : [4]f32{6.0, 3.0, 6.0, 1.0}
			gh.style.font = {size_dp = is_files_path ? 11.0 : 9.5, weight = is_files_path ? 400 : 600}
			gh.style.text_color = theme.text_muted_color
			gh.style.text_align = .Center_Left
			continue
		}

		opt_h := dropdown_option_height(dd, opt)

		if opt.is_disabled {
			info_row := ui_make_box_f(ctx, {.No_Touchy}, "##dd_info_%d", i)
			info_row.role = .Option
			info_row.aria.label = ui_frame_string(ctx, opt.label)
			info_row.aria.disabled = true
			info_row.style.size = {ui_pct(1.0, 0.0), ui_px(opt_h, 1.0)}
			info_row.style.direction = .X
			info_row.style.align = {.Start, .Center}
			info_row.style.padding = is_files_path ? [4]f32{8.0, 0, 8.0, 0} : [4]f32{6.0, 0, 6.0, 0}
			info_row.style.gap = is_files_path ? 8.0 : 6.0
			ui_push_parent(ctx, info_row)
			disabled_col := color_lerp(theme.text_muted_color, theme.surface_color, 0.50)
			if is_files_path {
				// Empty check slot matching PathMenu.dc.html alignment.
				chk := ui_make_box_f(ctx, {.No_Touchy}, "##dd_ichk_%d", i)
				chk.style.size = {ui_px(14.0), ui_px(14.0)}
			}
			if opt.icon != .None {
				sl := ui_make_box_f(ctx, {.No_Touchy}, "##dd_isl_%d", i)
				sl.style.size = {ui_px(14.0), ui_px(14.0)}
				sl.icon = opt.icon
				sl.icon_size = is_files_path ? 14.0 : 13.0
				sl.icon_color = disabled_col
			}
			il := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##dd_il_%d", i)
			il.text = ui_frame_string(ctx, opt.label)
			il.style.size = {ui_grow(1.0, 0.0), ui_px(opt_h)}
			il.style.font = {size_dp = is_files_path ? 12.0 : 10.5}
			il.style.text_color = disabled_col
			ui_pop_parent(ctx)
			continue
		}

		is_hi := i == dd.highlighted_idx
		row := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##dd_opt_%d", i)
		row.role = .Option
		row.aria.label = ui_frame_string(ctx, opt.label)
		row.aria.selected = opt.selected
		row.style.size = {ui_pct(1.0, 0.0), ui_px(opt_h, 1.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.padding = is_files_path ? [4]f32{8.0, 0, 8.0, 0} : [4]f32{6.0, 0, 6.0, 0}
		row.style.gap = is_files_path ? 8.0 : 6.0
		row.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		row.style.cursor = .Pointer
		sig := ui_signal_from_box(ctx, row)
		if sig.hovered && ctx.mouse_moved_this_frame && i != dd.highlighted_idx {
			dd.highlighted_idx = i
			is_hi = true
		}
		row.style.background_color = is_hi ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}
		if sig.clicked {
			chosen = true
			act = menu_action_clone(opt.action, context.temp_allocator)
		}

		ui_push_parent(ctx, row)
		if is_files_path {
			chk := ui_make_box_f(ctx, {.No_Touchy}, "##dd_chk_%d", i)
			chk.style.size = {ui_px(14.0), ui_px(14.0)}
			if opt.selected {
				chk.icon = .Check
				chk.icon_size = 14.0
				chk.icon_color = theme.text_muted_color
			}
			ic := ui_make_box_f(ctx, {.No_Touchy}, "##dd_sl_%d", i)
			ic.style.size = {ui_px(14.0), ui_px(14.0)}
			if opt.icon != .None {
				ic.icon = opt.icon
				ic.icon_size = 14.0
				ic.icon_color = theme.text_muted_color
			}
		} else {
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
		}
		lbl_font := UI_Font_Spec{size_dp = is_files_path ? 12.0 : 11.0}
		disp_lbl := opt.label
		if is_files_path && strings.has_prefix(opt.identity_key, "fp:anc:") {
			disp_lbl = truncate_middle_utf8(ctx, opt.label, path_text_max_w, lbl_font, "…", context.temp_allocator)
		}
		l := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##dd_l_%d", i)
		l.text = ui_frame_string(ctx, disp_lbl)
		l.style.size = {ui_grow(1.0, 0.0), ui_px(opt_h)}
		l.style.font = lbl_font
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
	ui_scroll_end(ctx)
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
PALETTE_MAX_VISIBLE   :: 8

Palette_Page :: enum u8 {
	Root = 0,
	Switch_Session,
	Switch_Theme,
	Change_Model,
	Thinking_Level,
	Compact_Context,
	Rename_Session,
}

palette_page_label :: proc(pg: Palette_Page, i18n: ^I18n_State) -> string {
	if i18n == nil do return ""
	switch pg {
	case .Root:            return ""
	case .Switch_Session:  return i18n_tr(i18n, .Palette_Cmd_Switch_Session)
	case .Switch_Theme:    return i18n_tr(i18n, .Menu_Switch_Theme)
	case .Change_Model:    return i18n_tr(i18n, .Palette_Cmd_Change_Model)
	case .Thinking_Level:  return i18n_tr(i18n, .Palette_Cmd_Thinking_Level)
	case .Compact_Context: return i18n_tr(i18n, .Palette_Cmd_Compact_Context)
	case .Rename_Session:  return i18n_tr(i18n, .Common_Rename)
	}
	return ""
}

palette_can_change_model :: proc(store: ^proto.Stream_Store) -> bool {
	return store != nil &&
		store.route_kind == .Coding_Session &&
		len(store.active_session_id) > 0 &&
		proto.store_topic_showable(store, .Models_List) &&
		store.models_session == store.active_session_id &&
		store.models_state == .Normal &&
		store.models_can_set
}

palette_page_is_param_input :: proc(pg: Palette_Page) -> bool {
	return pg == .Compact_Context || pg == .Rename_Session
}

Palette_Entry :: struct {
	group:        string,
	title:        string,
	subtitle:     string,
	shortcut:     string,
	icon:         Icon_Kind,
	has_swatch:   bool,
	swatch:       [3]Color,
	is_checked:   bool,
	disabled:     bool,
	identity_key: string,
	subpage:      Palette_Page, // non-.Root pushes breadcrumb chip
	action:       Menu_Action,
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
	// Ellipsize cleanly before highlighted draw so text never hard-clips mid-glyph (`M-40`, `W-NEW-04`)
	disp := ellipsize_text(d.text, max(0.0, rect_w(r)), fs, false, ctx.measure_fn, ctx.measure_ud, d.is_bold)
	dl_push_highlighted_text(ctx, dl, r.x0, ty, disp, d.query, fs, col, hi, clip, d.is_bold)
}

Command_Palette :: struct {
	open:               bool,
	open_time_s:        f64,
	page_stack:         [dynamic]Palette_Page,
	query:              ime.Text_Buffer,
	query_scroll_x:     f32,
	selected_idx:       int,
	scroll_to_selected: bool,
	last_scroll_y:      f32,
	panel_rect:         Rect,
	input_rect:         Rect,
	entries:            [dynamic]Palette_Entry,
	target_session_id:    string,
	rename_orig_title:    string,
	rename_independent:   bool,
	model_switch_pending: bool,
	rail_collapsed:       bool,
	rail_forced_mini:     bool,
	can_split_right:      bool,
	can_split_down:       bool,
	saved_theme_id:       string,
	previewing_theme:   bool,
	built_locale:       Locale,
	built_pseudo:       bool,
	input_draw_data:    Text_Input_Draw_Data,
	hl_draws:           [dynamic]Palette_Hit_Draw,
}

@(private)
palette_clear_session_target :: proc(p: ^Command_Palette) {
	if len(p.target_session_id) > 0 {
		delete(p.target_session_id)
		p.target_session_id = ""
	}
	if len(p.rename_orig_title) > 0 {
		delete(p.rename_orig_title)
		p.rename_orig_title = ""
	}
}

@(private)
palette_prepare_session_subpage :: proc(p: ^Command_Palette, pg: Palette_Page, session_id: string, store: ^proto.Stream_Store) {
	if pg != .Change_Model && pg != .Thinking_Level && pg != .Compact_Context && pg != .Rename_Session {
		return
	}
	palette_clear_session_target(p)
	eff_sid := len(session_id) > 0 ? session_id : (store != nil ? store.active_session_id : "")
	if len(eff_sid) > 0 {
		p.target_session_id = strings.clone(eff_sid)
	}
	if pg == .Rename_Session && store != nil && len(p.target_session_id) > 0 {
		orig := ""
		for row in store.sessions {
			if row.id == p.target_session_id {
				orig = row.title
				break
			}
		}
		if len(orig) > 0 {
			p.rename_orig_title = strings.clone(orig)
			ime.text_buffer_clear(&p.query)
			ime.text_buffer_insert(&p.query, orig)
		}
	}
}

palette_destroy :: proc(p: ^Command_Palette) {
	ime.text_buffer_destroy(&p.query)
	palette_clear_entries(p)
	palette_clear_session_target(p)
	delete(p.entries)
	delete(p.page_stack)
	delete(p.hl_draws)
	if len(p.saved_theme_id) > 0 {
		delete(p.saved_theme_id)
		p.saved_theme_id = ""
	}
}

palette_open :: proc(p: ^Command_Palette, now_s: f64, current_theme_id: string, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State, initial_page: Palette_Page = .Root, session_id: string = "") {
	p.open = true
	p.open_time_s = now_s
	clear(&p.page_stack)
	palette_clear_session_target(p)
	p.rename_independent = false
	ime.text_buffer_clear(&p.query)
	p.query_scroll_x = 0
	p.selected_idx = 0
	p.scroll_to_selected = true
	p.previewing_theme = false
	if len(p.saved_theme_id) > 0 do delete(p.saved_theme_id)
	p.saved_theme_id = strings.clone(current_theme_id)
	if initial_page != .Root {
		append(&p.page_stack, initial_page)
		palette_prepare_session_subpage(p, initial_page, session_id, store)
	}
	palette_rebuild_entries(p, store, catalog, i18n)
}

palette_open_rename :: proc(p: ^Command_Palette, now_s: f64, current_theme_id: string, session_id: string, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) {
	palette_open(p, now_s, current_theme_id, store, catalog, i18n, .Rename_Session, session_id)
	p.rename_independent = store == nil || session_id != store.active_session_id
}

palette_push_page :: proc(p: ^Command_Palette, pg: Palette_Page, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State, session_id: string = "") {
	if pg == .Root do return
	append(&p.page_stack, pg)
	ime.text_buffer_clear(&p.query)
	p.query_scroll_x = 0
	p.selected_idx = 0
	p.scroll_to_selected = true
	palette_prepare_session_subpage(p, pg, session_id, store)
	palette_rebuild_entries(p, store, catalog, i18n)
}

palette_pop_page :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) -> bool {
	if len(p.page_stack) == 0 do return false
	pop(&p.page_stack)
	if len(p.page_stack) == 0 {
		palette_clear_session_target(p)
		p.rename_independent = false
	}
	ime.text_buffer_clear(&p.query)
	p.query_scroll_x = 0
	p.selected_idx = 0
	p.scroll_to_selected = true
	palette_rebuild_entries(p, store, catalog, i18n)
	return true
}

palette_close :: proc(p: ^Command_Palette) -> (restore_theme_id: string) {
	p.open = false
	clear(&p.page_stack)
	palette_clear_session_target(p)
	p.rename_independent = false
	ime.text_buffer_clear(&p.query)
	p.query_scroll_x = 0
	p.scroll_to_selected = false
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

palette_move_selection :: proc(p: ^Command_Palette, delta: int) -> bool {
	if !p.open || len(p.entries) == 0 || delta == 0 do return false
	n := len(p.entries)
	step := delta > 0 ? 1 : -1
	start := p.selected_idx
	if start < 0 || start >= n {
		start = step > 0 ? -1 : n
	}
	for k in 1 ..= n {
		idx := ((start + step * k) % n + n) % n
		if !p.entries[idx].disabled {
			p.selected_idx = idx
			p.scroll_to_selected = true
			return true
		}
	}
	return false
}

palette_refresh_locale :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) {
	if !p.open || i18n == nil do return
	if p.built_locale == i18n.locale && p.built_pseudo == i18n.pseudo_mode do return
	palette_rebuild_entries(p, store, catalog, i18n)
}

palette_refresh_models :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) -> (closed: bool) {
	if !p.open do return false
	pg := palette_current_page(p)
	if pg != .Root && pg != .Change_Model && pg != .Thinking_Level do return false
	if pg == .Change_Model || pg == .Thinking_Level {
		if store == nil ||
		   store.models_session != p.target_session_id ||
		   store.models_state == .Unavailable ||
		   proto.store_topic_status(store, .Models_List) == .Failed ||
		   !store.models_can_set ||
		   (pg == .Thinking_Level && !models_thinking_levels_shown(store)) {
			_ = palette_close(p)
			return true
		}
	}
	prev_key := (p.selected_idx >= 0 && p.selected_idx < len(p.entries)) ? strings.clone(p.entries[p.selected_idx].identity_key, context.temp_allocator) : ""
	palette_rebuild_entries(p, store, catalog, i18n)
	if len(prev_key) > 0 {
		for ent, i in p.entries {
			if !ent.disabled && ent.identity_key == prev_key {
				p.selected_idx = i
				break
			}
		}
	}
	return false
}

palette_rebuild_entries :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) {
	palette_clear_entries(p)
	if i18n != nil {
		p.built_locale = i18n.locale
		p.built_pseudo = i18n.pseudo_mode
	}
	q_raw := ime.text_buffer_string(&p.query)
	q := strings.to_lower(q_raw, context.temp_allocator)
	pg := palette_current_page(p)

	tr :: proc(i18n: ^I18n_State, key: I18n_Key) -> string {
		if i18n == nil do return ""
		return i18n_tr(i18n, key)
	}

	add_entry :: proc(p: ^Command_Palette, q: string, e: Palette_Entry, extra_search: string = "", bypass_filter: bool = false) {
		if !bypass_filter && len(q) > 0 {
			lt := strings.to_lower(e.title, context.temp_allocator)
			ls := strings.to_lower(e.subtitle, context.temp_allocator)
			le := len(extra_search) > 0 ? strings.to_lower(extra_search, context.temp_allocator) : ""
			if !strings.contains(lt, q) && !strings.contains(ls, q) && !strings.contains(le, q) {
				return
			}
		}
		ne := e
		if len(ne.group) > 0 do ne.group = strings.clone(ne.group)
		if len(ne.title) > 0 do ne.title = strings.clone(ne.title)
		if len(ne.subtitle) > 0 do ne.subtitle = strings.clone(ne.subtitle)
		if len(ne.shortcut) > 0 do ne.shortcut = strings.clone(ne.shortcut)
		if len(ne.identity_key) > 0 do ne.identity_key = strings.clone(ne.identity_key)
		ne.action = menu_action_clone(ne.action)
		append(&p.entries, ne)
	}

	switch pg {
	case .Switch_Theme:
		dark_grp := tr(i18n, .Menu_Theme_Dark_Group)
		light_grp := tr(i18n, .Menu_Theme_Light_Group)
		dark_lbl := tr(i18n, .Common_Dark)
		light_lbl := tr(i18n, .Common_Light)
		for t in catalog.palettes {
			add_entry(p, q, Palette_Entry{
				group        = t.is_dark ? dark_grp : light_grp,
				title        = t.name,
				subtitle     = t.is_dark ? dark_lbl : light_lbl,
				has_swatch   = true,
				swatch       = {t.background, t.surface_color, t.accent_color},
				is_checked   = t.id == p.saved_theme_id,
				identity_key = fmt.tprintf("theme:%s", t.id),
				action       = {kind = .Set_Theme, arg_str = t.id},
			})
		}

	case .Switch_Session:
		sess_grp := tr(i18n, .Rail_Sessions)
		for row in store.sessions {
			if row.archived do continue
			title := session_display_title(row, i18n)
			add_entry(p, q, Palette_Entry{
				group        = sess_grp,
				title        = title,
				subtitle     = row.project_name,
				icon         = .Message_Square,
				identity_key = fmt.tprintf("sess:%s", row.id),
				action       = {kind = .Select_Session, arg_str = row.id},
			})
		}

	case .Change_Model:
		models_grp := tr(i18n, .Palette_Group_Models)
		non_empty_providers := 0
		if store != nil {
			for pr in store.models_providers {
				if len(pr.models) > 0 do non_empty_providers += 1
			}
		}
		multi_prov := non_empty_providers > 1
		if store != nil {
			for pr in store.models_providers {
				if len(pr.models) == 0 do continue
				prov_lbl := len(pr.provider_name) > 0 ? pr.provider_name : (len(pr.name) > 0 ? pr.name : pr.provider)
				grp := multi_prov ? prov_lbl : models_grp
				for m in pr.models {
					is_cur := store.models_has_current && store.models_current.provider == pr.provider && store.models_current.model == m.model
					title := len(m.name) > 0 ? m.name : m.model
					ctx_str := format_context_window(m.context_window)
					search_extra := fmt.tprintf("%s %s", prov_lbl, m.model)
					add_entry(p, q, Palette_Entry{
						group        = grp,
						title        = title,
						subtitle     = ctx_str,
						icon         = .Cpu,
						is_checked   = is_cur,
						disabled     = p.model_switch_pending,
						identity_key = fmt.tprintf("m:%s\x1f%s", pr.provider, m.model),
						action       = {kind = .Set_Model, arg_str = p.target_session_id, arg_str2 = pr.provider, arg_str3 = m.model},
					}, extra_search = search_extra)
				}
			}
		}
		if store != nil && store.models_partial {
			add_entry(p, q, Palette_Entry{
				group        = models_grp,
				title        = tr(i18n, .Composer_Models_Loading),
				icon         = .Clock,
				disabled     = true,
				identity_key = "__partial",
			}, bypass_filter = true)
		} else if non_empty_providers == 0 {
			add_entry(p, q, Palette_Entry{
				group        = models_grp,
				title        = tr(i18n, .Settings_Providers_Empty),
				icon         = .Cpu,
				disabled     = true,
				identity_key = "__empty",
			}, bypass_filter = true)
			add_entry(p, q, Palette_Entry{
				group        = models_grp,
				title        = tr(i18n, .Rail_Open_Settings),
				icon         = .Settings,
				identity_key = "__open_settings",
				action       = {kind = .Open_Settings},
			}, bypass_filter = true)
		}

	case .Thinking_Level:
		grp := tr(i18n, .Common_Thinking_Level)
		if store == nil || !store.models_has_current {
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = tr(i18n, .Composer_No_Model),
				icon         = .Brain,
				disabled     = true,
				identity_key = "__no_model",
			}, bypass_filter = true)
		} else if !models_thinking_levels_shown(store) {
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = tr(i18n, .Composer_No_Thinking_Levels),
				icon         = .Brain,
				disabled     = true,
				identity_key = "__no_levels",
			}, bypass_filter = true)
		} else {
			cur := store.models_current.thinking
			if len(cur) > 0 && !thinking_level_is_known(cur) {
				add_entry(p, q, Palette_Entry{
					group        = grp,
					title        = cur,
					icon         = .Brain,
					is_checked   = true,
					disabled     = p.model_switch_pending,
					identity_key = fmt.tprintf("t:%s", cur),
					action       = {kind = .Set_Thinking_Level, arg_str = p.target_session_id, arg_str2 = cur},
				})
			}
			for lvl in THINKING_LEVELS {
				add_entry(p, q, Palette_Entry{
					group        = grp,
					title        = thinking_level_label(i18n, lvl),
					icon         = .Brain,
					is_checked   = cur == lvl,
					disabled     = p.model_switch_pending,
					identity_key = fmt.tprintf("t:%s", lvl),
					action       = {kind = .Set_Thinking_Level, arg_str = p.target_session_id, arg_str2 = lvl},
				}, extra_search = lvl)
			}
		}

	case .Compact_Context:
		// Input text is the optional summary instructions parameter, NOT a search filter.
		instr := strings.trim_space(q_raw)
		grp := tr(i18n, .Palette_Compact_Title)
		title := len(instr) == 0 ? tr(i18n, .Composer_Compact_Now) : (i18n != nil ? i18n_tr_fmt(i18n, .Palette_Compact_With_Instructions, {{key = "instructions", value = instr}}) : instr)
		add_entry(p, q, Palette_Entry{
			group        = grp,
			title        = title,
			icon         = .Layers,
			identity_key = "__compact",
			action       = {kind = .Compact_Session, arg_str = p.target_session_id, arg_str2 = instr},
		}, bypass_filter = true)

	case .Rename_Session:
		// Input text is the new title parameter, NOT a search filter.
		cur_name := strings.trim_space(p.rename_orig_title)
		heading_name := len(cur_name) > 0 ? cur_name : tr(i18n, .Common_Session)
		grp := i18n != nil ? i18n_tr_fmt(i18n, .Palette_Rename_Heading, {{key = "name", value = heading_name}}) : heading_name
		trimmed := strings.trim_space(q_raw)
		if utf16_code_unit_len(trimmed) > RENAME_MAX_UTF16_UNITS {
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = tr(i18n, .Palette_Rename_Too_Long),
				icon         = .Alert_Circle,
				disabled     = true,
				identity_key = "__rename_invalid",
			}, bypass_filter = true)
		} else if len(trimmed) == 0 {
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = tr(i18n, .Palette_Rename_Empty),
				icon         = .Pencil,
				disabled     = true,
				identity_key = "__rename_invalid",
			}, bypass_filter = true)
		} else if trimmed == cur_name {
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = tr(i18n, .Palette_Rename_Unchanged),
				icon         = .Pencil,
				disabled     = true,
				identity_key = "__rename_invalid",
			}, bypass_filter = true)
		} else {
			title := i18n != nil ? i18n_tr_fmt(i18n, .Palette_Rename_To, {{key = "name", value = trimmed}}) : trimmed
			add_entry(p, q, Palette_Entry{
				group        = grp,
				title        = title,
				icon         = .Pencil,
				identity_key = "__rename_submit",
				action       = {kind = .Rename_Session, arg_str = p.target_session_id, arg_str2 = trimmed},
			}, bypass_filter = true)
		}

	case .Root:
		plat := store != nil ? store.host_ctx.platform : proto.Platform_Kind.Unknown
		sc :: proc(plat: proto.Platform_Kind, cmd: Shortcut_Command) -> string {
			return shortcut_format(plat, cmd, context.temp_allocator)
		}
		cmd_grp := tr(i18n, .Palette_Group_Commands)
		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Rail_New_Session), shortcut = sc(plat, .New_Session), icon = .Plus, identity_key = "cmd:new", action = {kind = .Open_Start}})
		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Switch_Session), shortcut = sc(plat, .Switch_Session), icon = .Message_Square, identity_key = "cmd:switch_session", subpage = .Switch_Session})

		in_coding_session := store != nil && store.route_kind == .Coding_Session && len(store.active_session_id) > 0
		if in_coding_session {
			if palette_can_change_model(store) {
				add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Change_Model), shortcut = sc(plat, .Change_Model), icon = .Cpu, disabled = p.model_switch_pending, identity_key = "cmd:change_model", subpage = .Change_Model})
				if models_thinking_levels_shown(store) {
					add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Thinking_Level), icon = .Brain, disabled = p.model_switch_pending, identity_key = "cmd:thinking_level", subpage = .Thinking_Level})
				}
			}
			add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Compact_Context), icon = .Layers, identity_key = "cmd:compact", subpage = .Compact_Context})
			add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Rename_Session), icon = .Pencil, identity_key = "cmd:rename", subpage = .Rename_Session})
		}

		if store != nil && store.route_kind == .Coding_Session {
			if p.can_split_right {
				add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Menu_Split_Right_Full), shortcut = sc(plat, .Split_Right), icon = .Columns_2, identity_key = "cmd:split_right", action = {kind = .Split_Pane, split_edge = .Right}})
			}
			if p.can_split_down {
				add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Menu_Split_Down_Full), shortcut = sc(plat, .Split_Down), icon = .Rows_2, identity_key = "cmd:split_down", action = {kind = .Split_Pane, split_edge = .Bottom}})
			}
		}

		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Palette_Cmd_Switch_Theme), icon = .Palette, identity_key = "cmd:switch_theme", subpage = .Switch_Theme})
		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Rail_Open_Inbox), shortcut = sc(plat, .Open_Inbox), icon = .Inbox, identity_key = "cmd:inbox", action = {kind = .Open_Inbox}})
		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Rail_Open_Settings), shortcut = sc(plat, .Open_Settings), icon = .Settings, identity_key = "cmd:settings", action = {kind = .Open_Settings}})
		add_entry(p, q, Palette_Entry{group = cmd_grp, title = tr(i18n, .Window_Engine_Toggle), shortcut = sc(plat, .Toggle_Engine), icon = .Globe, identity_key = "cmd:classic", action = {kind = .Toggle_Classic}})
		if !p.rail_forced_mini {
			rail_lbl := p.rail_collapsed ? tr(i18n, .Rail_Expand) : tr(i18n, .Rail_Collapse)
			add_entry(p, q, Palette_Entry{group = cmd_grp, title = rail_lbl, shortcut = sc(plat, .Toggle_Sidebar), icon = .Panel_Left, identity_key = "cmd:rail", action = {kind = .Toggle_Rail}})
		}

		// Real non-archived sessions
		sess_grp := tr(i18n, .Rail_Sessions)
		sess_added := 0
		for row in store.sessions {
			if row.archived do continue
			if len(q) == 0 && sess_added >= 5 do break
			title := session_display_title(row, i18n)
			add_entry(p, q, Palette_Entry{
				group        = sess_grp,
				title        = title,
				subtitle     = row.project_name,
				icon         = .Message_Square,
				identity_key = fmt.tprintf("sess:%s", row.id),
				action       = {kind = .Select_Session, arg_str = row.id},
			})
			sess_added += 1
		}

		// Real non-archived projects
		proj_grp := tr(i18n, .Rail_Projects)
		for proj in store.projects {
			if proj.archived do continue
			title := len(proj.name) > 0 ? proj.name : proj.id
			add_entry(p, q, Palette_Entry{
				group        = proj_grp,
				title        = title,
				icon         = .Folder,
				identity_key = fmt.tprintf("proj:%s", proj.id),
				action       = {kind = .Set_Start_Project, arg_str = proj.id},
			})
		}
	}

	if len(p.entries) == 0 {
		p.selected_idx = 0
	} else {
		p.selected_idx = clamp(p.selected_idx, 0, len(p.entries) - 1)
		// If clamped entry is disabled, land on the first selectable entry if one exists.
		if p.entries[p.selected_idx].disabled {
			for ent, i in p.entries {
				if !ent.disabled {
					p.selected_idx = i
					break
				}
			}
		}
	}
}

palette_activate_selected :: proc(p: ^Command_Palette, store: ^proto.Stream_Store, catalog: ^Theme_Catalog, i18n: ^I18n_State) -> (closed: bool, act: Menu_Action) {
	if !p.open || p.selected_idx < 0 || p.selected_idx >= len(p.entries) {
		return false, {}
	}
	ent := p.entries[p.selected_idx]
	if ent.disabled {
		return false, {}
	}
	if ent.subpage != .Root {
		palette_push_page(p, ent.subpage, store, catalog, i18n)
		return false, {}
	}
	act = menu_action_clone(ent.action, context.temp_allocator)
	p.previewing_theme = false
	p.open = false
	clear(&p.page_stack)
	palette_clear_session_target(p)
	return true, act
}

// Builds L3 Frosted Glass Command Palette (`layer = 1002`) with breadcrumb Chips & yellow substring highlights!
palette_build_ui :: proc(
	p: ^Command_Palette,
	ctx: ^UI_Context,
	theme: ^Theme,
	store: ^proto.Stream_Store,
	catalog: ^Theme_Catalog,
	i18n: ^I18n_State,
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
	est_list_h: f32 = 16.0
	vis_count := 0
	last_grp := ""
	for ent in p.entries {
		if vis_count >= PALETTE_MAX_VISIBLE do break
		if len(ent.group) > 0 && ent.group != last_grp {
			est_list_h += 24.0
			last_grp = ent.group
		}
		est_list_h += PALETTE_ITEM_H_DP + 2.0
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
	panel.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Palette_Title))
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
	hdr.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Palette_Search_Label))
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
	ic.icon = pg == .Rename_Session ? .Pencil : (pg == .Compact_Context ? .Layers : .Search)
	ic.icon_size = 15.0
	ic.icon_color = theme.text_muted_color
	ic.style.size = {ui_px(16.0), ui_px(16.0)}

	// Multi-level Breadcrumb Chip Stack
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
		cl.text = ui_frame_string(ctx, palette_page_label(crumb_pg, i18n))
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
		if len(p.page_stack) == 0 do palette_clear_session_target(p)
		ime.text_buffer_clear(&p.query)
		p.query_scroll_x = 0
		p.scroll_to_selected = true
		palette_rebuild_entries(p, store, catalog, i18n)
		pg = palette_current_page(p)
	}

	ed := ui_make_box_s(ctx, "##pal_input_ed", {.Text_Input, .Clip})
	ed.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_INPUT_H_DP, 1.0)}
	ed.style.padding = {0, 14.0, 4.0, 10.0}
	ed.style.cursor = .IBeam
	ph_text := i18n_tr(i18n, .Palette_Search_Placeholder)
	#partial switch pg {
	case .Switch_Theme:
		ph_text = i18n_tr(i18n, .Palette_Theme_Preview_Hint)
	case .Compact_Context:
		ph_text = i18n_tr(i18n, .Palette_Compact_Placeholder)
	case .Rename_Session:
		ph_text = i18n_tr(i18n, .Palette_Rename_Placeholder)
	case .Switch_Session, .Change_Model, .Thinking_Level:
		ph_text = i18n_tr(i18n, .Palette_Filter_Placeholder)
	}
	p.input_draw_data = Text_Input_Draw_Data{
		buf         = &p.query,
		comp        = ime_comp,
		theme       = theme,
		placeholder = ui_frame_string(ctx, ph_text),
		font_size   = 12.5,
		focused     = true,
		caret_out   = caret_out,
		scroll_x    = &p.query_scroll_x,
	}
	ed.custom_draw = ui_text_input_custom_draw
	ed.custom_user = &p.input_draw_data

	xsig := ui_icon_button(ctx, theme, "##pal_close_x", .X, i18n_tr(i18n, .Common_Close), 22.0)
	if xsig.clicked do dismissed = true
	ui_pop_parent(ctx) // hdr

	_ = ui_divider(ctx, theme, "##pal_div_top", true, false)

	// Scrollable grouped results list
	q_str := ime.text_buffer_string(&p.query)
	highlight_query := !palette_page_is_param_input(pg) && len(q_str) > 0
	cmd_grp := i18n_tr(i18n, .Palette_Group_Commands)
	pal_sc := ui_scroll_begin(ctx, "##pal_list", {5.0, 5.0, 12.0, 5.0}, 1.0)

	// Compute content height and selected item vertical bounds for scroll-into-view (A5).
	if p.scroll_to_selected && len(p.entries) > 0 && p.selected_idx >= 0 && p.selected_idx < len(p.entries) {
		y_cur: f32 = 5.0
		sel_y0: f32 = 0.0
		sel_y1: f32 = 0.0
		scan_grp := ""
		first_child := true
		for ent, i in p.entries {
			if len(ent.group) > 0 && ent.group != scan_grp {
				if !first_child do y_cur += 1.0
				y_cur += 21.0
				first_child = false
				scan_grp = ent.group
			}
			if !first_child do y_cur += 1.0
			if i == p.selected_idx {
				sel_y0 = y_cur
				sel_y1 = y_cur + PALETTE_ITEM_H_DP
			}
			y_cur += PALETTE_ITEM_H_DP
			first_child = false
		}
		total_h := y_cur + 5.0
		list_view_h := !rect_is_empty(pal_sc.rect) ? rect_h(pal_sc.rect) : max(PALETTE_ITEM_H_DP, ph - PALETTE_INPUT_H_DP - footer_h - 4.0)
		max_sy := max(0.0, total_h - list_view_h)
		cur_sy := pal_sc.scroll_target.y
		if sel_y0 < cur_sy {
			next_sy := clamp(sel_y0 - 4.0, 0.0, max_sy)
			pal_sc.scroll.y = next_sy
			pal_sc.scroll_target.y = next_sy
		} else if sel_y1 > cur_sy + list_view_h {
			next_sy := clamp(sel_y1 - list_view_h + 4.0, 0.0, max_sy)
			pal_sc.scroll.y = next_sy
			pal_sc.scroll_target.y = next_sy
		}
		p.scroll_to_selected = false
	}
	p.last_scroll_y = pal_sc.scroll.y

	if len(p.entries) == 0 {
		empty := ui_make_box_s(ctx, "##pal_empty", {.Draw_Text, .No_Touchy})
		empty.text = ui_frame_string(ctx, i18n_tr(i18n, .Palette_No_Matches))
		empty.style.size = {ui_pct(1.0, 0.0), ui_px(40.0, 1.0)}
		empty.style.font = {size_dp = 11.5}
		empty.style.text_color = theme.text_muted_color
		empty.style.text_align = .Center
	} else {
		cur_grp := ""
		for ent, i in p.entries {
			if len(ent.group) > 0 && ent.group != cur_grp {
				cur_grp = ent.group
				gh := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_grp_%d", i)
				gh.text = ui_frame_string(ctx, ent.group)
				gh.style.size = {ui_pct(1.0, 0.0), ui_px(21.0, 1.0)}
				gh.style.padding = {9.0, 4.0, 8.0, 2.0}
				gh.style.font = {size_dp = 9.5, weight = 600}
				gh.style.text_color = theme.text_muted_color
			}

			is_sel := i == p.selected_idx && !ent.disabled
			row_flags := ent.disabled ? UI_Box_Flags{.No_Touchy} : UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background}
			row := ui_make_box_f(ctx, row_flags, "##pal_row_%d", i)
			row.role = .Option
			row.aria.label = ui_frame_string(ctx, ent.title)
			row.aria.selected = is_sel
			row.aria.disabled = ent.disabled
			row.a11y_id = a11y.NODE_PALETTE_ITEM_BASE + u64(i)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.padding = {9.0, 0, 8.0, 0}
			row.style.gap = 10.0
			row.style.border_radius = {5.0, 5.0, 5.0, 5.0}
			row.style.cursor = ent.disabled ? .Default : .Pointer

			if !ent.disabled {
				sig := ui_signal_from_box(ctx, row)
				if sig.hovered && ctx.mouse_moved_this_frame && i != p.selected_idx {
					p.selected_idx = i
					is_sel = true
					hovered_changed = true
				}
				row.style.background_color = is_sel ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}
				if sig.clicked {
					p.selected_idx = i
					closed, chosen_act := palette_activate_selected(p, store, catalog, i18n)
					if closed {
						act = chosen_act
						activated = true
					}
				}
			}

			txt_col := ent.disabled ? color_lerp(theme.text_muted_color, theme.surface_color, 0.50) : theme.text_color

			ui_push_parent(ctx, row)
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
				ric.icon_color = ent.disabled ? txt_col : (is_sel ? theme.text_color : theme.text_muted_color)
				ric.style.size = {ui_px(16.0), ui_px(16.0)}
			}

			if highlight_query && !ent.disabled {
				ttl := ui_make_box_f(ctx, {.Clip, .No_Touchy}, "##pal_ttl_hl_%d", i)
				ttl.style.size = {ui_grow(1.0, 0.0), ui_px(PALETTE_ITEM_H_DP, 1.0)}
				append(&p.hl_draws, Palette_Hit_Draw{
					text      = ui_frame_string(ctx, ent.title),
					query     = ui_frame_string(ctx, q_str),
					color     = txt_col,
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
				ttl.style.text_color = txt_col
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
				_ = ui_kbd_chip(ctx, theme, fmt.tprintf("##pal_kbd_%d", i), ent.shortcut)
			}
			if is_sel && ent.group == cmd_grp && ent.subpage != .Root {
				mr := ui_make_box_f(ctx, {.No_Touchy}, "##pal_mr_%d", i)
				mr.icon = .Chevron_Right
				mr.icon_size = 13.0
				mr.icon_color = theme.text_muted_color
				mr.style.size = {ui_px(16.0), ui_px(16.0)}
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

	hints := [?]struct{ key: string, lbl_key: I18n_Key }{
		{"↑↓", .Common_Select},
		{"Enter", .Common_Open},
		{"Tab", .Palette_Hint_Subpage},
		{shortcut_format(store.host_ctx.platform, .Palette_Back), .Palette_Hint_Back},
	}
	for h, hi in hints {
		_ = ui_kbd_chip(ctx, theme, fmt.tprintf("##pal_fk_%d", hi), h.key)
		fl := ui_make_box_f(ctx, {.Draw_Text, .No_Touchy}, "##pal_fl_%d", hi)
		fl.text = ui_frame_string(ctx, i18n_tr(i18n, h.lbl_key))
		fl.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
		fl.style.font = {size_dp = 9.5}
		fl.style.text_color = theme.text_muted_color
	}
	sp := ui_make_box_s(ctx, "##pal_fsp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	cnt := ui_make_box_s(ctx, "##pal_fcnt", {.Draw_Text, .No_Touchy})
	cnt.text = ui_frame_string(ctx, i18n_tr_count(i18n, .Common_Count_Items_One, .Common_Count_Items_Other, len(p.entries)))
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
		if len(e.identity_key) > 0 do delete(e.identity_key)
		menu_action_destroy(&e.action)
	}
	clear(&p.entries)
}
