package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import a11y "../a11y"
import ime "../ime"
import proto "../proto"

// Glass-Odin v1.0 7-Board Native Shell Orchestrator (`docs/design/prototype/index.html`).
// Coordinates:
// - L1 `50%` translucent shell (Titlebar w/ fused pane tabs + collapsible Project Tree Rail + Rail Footer)
// - L2 solid `6dp` rounded multi-pane reading pods separated by `6dp` draggable L1 breathing gaps
// - L3 Frosted Glass Overlays (`⌘K` Command Palette `1002`, Account `1002`, Settings `80%` `1003`,
//   Dropdown `1005`, 3-Level Cascading Menus `1008`, 5-Second Undo Toast `1009`).

RAIL_DEFAULT_W_DP   :: f32(252.0)
RAIL_MIN_W_DP       :: f32(180.0)
RAIL_MAX_W_DP       :: f32(360.0)
RAIL_COLLAPSED_W_DP :: f32(48.0)
PANE_MARGIN_DP      :: f32(6.0)
PANE_RADIUS_DP                   :: f32(6.0)
INBOX_DECLINE_DELAY_S            :: f64(5.0)
INBOX_NOT_SENT_TOAST_DURATION_S  :: f64(5.0)
TRANSCRIPT_AT_END_DP             :: f32(4.0)
TRANSCRIPT_GLIDE_DUR_S           :: f64(0.300)
TRANSCRIPT_KEPT_ANCHORS          :: 3
DOCK_PULSE_PERIOD_S              :: f64(1.4)
DOCK_PULSE_STAGGER_S             :: f64(0.15)
DOCK_PULSE_MIN_ALPHA             :: f32(0.35)
DOCK_PULSE_STEP_S                :: f64(0.150)

Transcript_Scroll_Mode :: enum u8 {
	Follow_Bottom = 0,
	Reader_Place,
	Glide_To_Bottom,
}

Transcript_Row_Ref :: struct {
	anchor: string,
	box:    ^UI_Box,
}

Transcript_Anchor_Entry :: struct {
	anchor: string,
	top_dp: f32,
}

Inbox_Decline_State :: enum u8 {
	None = 0,
	Pending,
	Sending,
	Not_Sent,
}

Inbox_Decline_Tracker :: struct {
	state:                      Inbox_Decline_State,
	item_id:                    string,
	call_id:                    string,
	deadline_s:                 f64,
	needs_arm:                  bool,
	disconnected_while_sending: bool,
	toast_visible:              bool,
	toast_start_s:              f64,
	toast_needs_arm:            bool,
}

Pending_Transcript_Jump :: struct {
	active:       bool,
	session_id:   string,
	conversation: string,
	entry_id:     string,
}

Transcript_Placeholder :: struct {
	entry_idx:   int,
	entry_box:   ^UI_Box,
	who_sp:      ^UI_Box,
	bub_box:     ^UI_Box,
	thdr_sp:     ^UI_Box,
	tb_box:      ^UI_Box,
	thk_sp:      ^UI_Box,
	thk_txt_box: ^UI_Box,
	ft_sp:       ^UI_Box,
	body_box:    ^UI_Box,
}

Restored_Send :: struct {
	send_seq: u64,
	text:     string,
}

Composer_Draft :: struct {
	text:          string,
	cursor:        int,
	anchor:        int,
	scroll_y:      f32,
	history:       ime.Undo_History,
	restored:      [dynamic]Restored_Send,
	next_send_seq: u64,
}

Write_Call_Kind :: enum u8 {
	Transcript_Send,
	Transcript_Stop,
	Transcript_Withdraw,
	Sessions_Create,
	Sessions_Pin,
	Sessions_Archive,
	Session_Set_Model,
	Session_Compact,
	Sessions_Rename,
}

Write_Call :: struct {
	kind:         Write_Call_Kind,
	session_id:   string,
	project_id:   string,
	title:        string,
	text:         string,
	provider:     string,
	model:        string,
	thinking:     string,
	instructions: string,
	mode:         proto.Send_Mode,
	flag:         bool,
	send_seq:     u64,
	item:         i64,
	// Non-owning slice (caller temp-allocates for the duration of `shell_send_write_call`).
	mentions:     []proto.Send_Mention,
}

Withdraw_Call_Info :: struct {
	call_id:                string,
	session_id:             string,
	item:                   i64,
	text:                   string,
	prior_user_matches:     int,
	awaiting_queue_removal: bool,
}

Unconfirmed_Withdrawal :: struct {
	session_id:         string,
	item:               i64,
	text:               string,
	prior_user_matches: int,
}

Stop_Queued_Snapshot :: struct {
	item:               i64,
	text:               string,
	prior_user_matches: int,
}

Stop_Call_Info :: struct {
	session_id: string,
	own_queued: [dynamic]Stop_Queued_Snapshot,
}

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

// `Key_Id`, `key_code_for`, `key_is`, and `SHORTCUT_TABLE` live in `shortcuts.odin`.

Shell_Effects :: struct {
	page_messages:      [dynamic]string,
	transport_messages: [dynamic]string,
	retry_topics:       proto.Topic_Set,
	titlebar_changed:   bool,
	ime_cancel:         bool,
	caret_changed:      bool,
	caret_rect:         ime.Caret_Rect,
	cursor_changed:     bool,
	cursor:             Ui_Cursor_Kind,
	a11y_changed:       bool,
	clipboard_set:      string,
	open_external_url:  string,
	request_paste:      bool,
	dirty:              bool,
}

Pane_Tab_Scroll_Sig :: struct {
	valid:      bool,
	active_tab: Pane_Kind,
	tabs_hash:  u64,
	view_w_px:  i32,
}

Pane_Tab_Hit :: struct {
	group_idx: int,
	kind:      Pane_Kind,
	box:       ^UI_Box,
	clip_box:  ^UI_Box,
}

Shell :: struct {
	ui:                  UI_Context,
	catalog:             Theme_Catalog,
	theme:               Theme,
	backdrop:            proto.Backdrop_Kind,
	i18n:                I18n_State,
	local_tz:            ^datetime.TZ_Region, // nil is UTC when local_tz_known
	local_tz_known:      bool,
	wall_now_utc:        time.Time,

	win_w:               f32,
	win_h:               f32,
	dpi_scale:           f32,
	last_now_s:          f64,
	prev_route_kind:     i32, // major route/mode transition detector (snaps animation state 1:1)

	// Sidebar Rail state
	rail_width:          f32,
	rail_collapsed:      bool,
	archive_expanded:    bool,
	collapsed_projects:  map[string]bool,

	// Multi-pane Split Engine (Board 1 & Board 7)
	panes:                   Pane_Tree,
	last_coding_session_id:  string,
	session_git_scopes:      map[string]proto.Git_Scope,
	thinking_fold_overrides: map[string]bool,
	tool_fold_overrides:     map[string]bool,
	virtual_file:            [PANE_MAX_GROUPS]Virtual_File_Cache,
	virtual_prompt:          [PANE_MAX_GROUPS]Virtual_File_Cache,
	session_info_tab:        Session_Info_Tab,
	selected_file_name:      string,
	files_browse_path:       string,
	files_show_hidden:       bool,
	files_tree:              Files_Tree_State,
	git_scope:               proto.Git_Scope,
	git_commit:              string,
	changes_layout:          Changes_Diff_Layout, // C11: run-scoped, session-independent, default .Unified
	changes:                 Changes_State,

	// Composer & Dropdown state
	send_mode:           proto.Send_Mode,
	dropdown:            Dropdown_State,
	// S6-C File Mentions (per-session remembered mentions, highlight cache, non-blocking search popup)
	session_mentions:       map[string]Session_Mentions,
	composer_mention_cache: Mention_Highlight_Cache,
	mention_popup:          Mention_Popup_State,
	composer_card_box:      ^UI_Box,
	composer_card_rect:     Rect,
	// In-flight write call maps keyed by call_id -> session_id (kept separate so model switches, compactions, restores, and stops can run concurrently).
	model_switch_calls:      map[string]string,
	compact_calls:           map[string]string,
	restore_session_calls:   map[string]string,
	stop_calls:              map[string]Stop_Call_Info,
	withdraw_calls:          [dynamic]Withdraw_Call_Info,
	unconfirmed_withdrawals: [dynamic]Unconfirmed_Withdrawal,

	// Board 4 Inbox state
	inbox_history_tab:         bool,
	was_on_inbox:              bool,
	inbox_selected_id:         string,
	inbox_selection_cleared:   bool,
	request_drafts:            map[string]^Request_Draft,
	inbox_answer_calls:        map[string]string, // call_id -> request_id
	focused_answer_request_id: string,
	last_answer_page_kind:     proto.Route_Kind,
	last_answer_page_session:  string,
	pending_jump:              Pending_Transcript_Jump,
	transcript_scroll_box:     ^UI_Box,
	pending_jump_target_box:   ^UI_Box,
	transcript_prev_scroll_y:  f32,

	// C8/C9: Follow-bottom, reader-anchored scrolling, and 300ms scroll-to-bottom glide
	transcript_scroll_mode:        Transcript_Scroll_Mode,
	transcript_scroll_reset_next:  bool,
	transcript_anchors:            [dynamic]Transcript_Anchor_Entry,
	transcript_rows:               [dynamic]Transcript_Row_Ref,
	transcript_glide_from_y:       f32,
	transcript_glide_start_s:      f64,
	transcript_glide_pending:      bool,
	transcript_stb_btn:            ^UI_Box,
	transcript_fade_box:           ^UI_Box,
	transcript_dock_outer:         ^UI_Box,
	transcript_has_dock:           bool,
	composer_ctx_ring_data:        Ring_Draw_Data,
	dock_dots_draw_data:           Dock_Dots_Draw_Data,
	dock_pulse_active:             bool,
	dock_pulse_running_this_frame: bool,
	dock_pulse_start_s:            f64,
	dock_pulse_next_wakeup_s:      f64,
	transcript_stb_alpha:          f32,
	transcript_stb_target:         f32,
	transcript_stb_start_alpha:    f32,
	transcript_stb_anim_start_s:   f64,
	transcript_wheel_dy_frame:         f32,
	transcript_reader_scrolled_dn:     bool,
	transcript_wheel_easing_to_bottom: bool,
	transcript_pre_layout_target_y:    f32,
	transcript_was_dragging_sb:        bool,
	transcript_was_dragging_sel:       bool,
	transcript_sel_started_at_bottom:  bool,
	transcript_sel_scrolled:           bool,

	// S5-D/E Content selection & per-frame selectable targets
	selection:                 Content_Selection,
	diff_select_all_eligible:  bool, // S7-C C8: cleared when user types/moves/edits in Composer
	sel_targets:               [dynamic]Sel_Target,
	sel_targets_built_frame:   u64,

	// S5-B/C Markdown & transcript wrap caches (per-entry keyed by entry ID, freed on session switch / shell_destroy)
	md_caches:                 map[string]^Md_Entry_Cache,
	plain_wrap_caches:         map[string]^Plain_Wrap_Cache,
	md_table_scroll_x:         map[string]f32,
	md_table_drag:             Md_Table_HScroll_Drag,
	md_cache_session:          string,
	md_frame_bodies:           [dynamic]^Md_Body_Frame_Data,
	transcript_placeholders:   [dynamic]Transcript_Placeholder,
	md_pressed_link:           Md_Pressed_Link,
	md_stats:                  Md_Stats,

	// Stable ID-keyed accessibility node maps (C0.7 + D11 recycling without same-frame reuse)
	a11y_session_ids:              map[string]u64,
	a11y_session_by_node:          map[u64]string,
	a11y_session_free_ids:         [dynamic]u64,
	a11y_session_retiring_ids:     [dynamic]u64,
	a11y_session_last_sweep_frame: u64,
	next_a11y_session_node:        u64,
	a11y_inbox_reject_ids:   map[string]u64,
	a11y_inbox_by_node:      map[u64]string,
	next_a11y_inbox_node:    u64,

	// Per-target Composer draft store (D2, replaces `saved_drafts`)
	drafts:                  map[string]Composer_Draft,
	active_draft_key:        string,

	// Board 6 Settings / Account / Plugins state (M4, M5)
	settings_section:            Settings_Section,
	account_section:             Account_Section,
	modal_open_time_s:           f64,
	plugin_pending_toggles:      map[string]bool,
	plugin_row_errors:           map[string]string,
	plugin_applying:             bool,
	plugin_apply_error:          string,
	plugin_restart_needed:       bool,
	plugin_apply_disconnected:   bool,
	plugin_confirm_disable_self: bool,
	plugin_confirm_focus_cancel: bool,
	plugin_confirm_open_time_s:  f64,
	pref_lang_saving:            bool,
	pref_lang_error:             string,

	// Custom draw structs (frame-stable addresses)
	logo_draw_main:      Pi_Logo_Draw,
	logo_draw_mini:      Pi_Logo_Draw,
	logo_draw_rail:      Pi_Logo_Draw,
	glyph_coding:        Pixel_Glyph_Draw,
	glyph_around:        Pixel_Glyph_Draw,
	safe_tri_draw:       Safe_Tri_Draw_Data,
	pod_bridge_draws:        [PANE_MAX_GROUPS]Tab_Bridge_Draw,
	pane_pod_boxes:          [PANE_MAX_GROUPS]^UI_Box, // D4: frame-only pointers synced to panes.groups[g].rect after ui_layout
	pane_col_boxes:          [PANE_MAX_GROUPS]^UI_Box, // C3: frame-only pointers synced to pane_col_rects after ui_layout
	pane_col_rects:          [PANE_MAX_GROUPS]Rect,
	pane_tab_scroll_boxes:   [PANE_MAX_GROUPS]^UI_Box, // B2/C2: frame-only pointers synced after ui_layout
	pane_active_tab_boxes:   [PANE_MAX_GROUPS]^UI_Box,
	pane_tab_strip_hashes:   [PANE_MAX_GROUPS]u64,
	pane_tab_strip_actives:  [PANE_MAX_GROUPS]Pane_Kind,
	pane_tab_scroll_sigs:    [PANE_MAX_GROUPS]Pane_Tab_Scroll_Sig,
	pane_tab_hits:           [dynamic]Pane_Tab_Hit,
	last_pane_layout:        Pane_Layout,
	last_reported_dark:      bool,
	has_reported_dark:   bool,
	last_modal_open:     bool,

	titlebar:            Titlebar_State,
	titlebar_rects:      [dynamic]Rect,
	menu:                Menu_State,
	palette:             Command_Palette,

	composer:               ime.Text_Buffer,
	ime_comp:               ime.Composition,
	ime_target_kind:        Active_Text_Target,
	ime_target_id:          string,
	window_focused:         bool,
	composer_focused:       bool,
	composer_restore_focus: bool,
	chord_prefix_active:    bool,
	suppress_next_text_key: bool,
	suppress_text_rune:     rune,
	composer_editor:        Multiline_Editor_State,
	live_caret:          ime.Caret_Rect,
	last_caret:          ime.Caret_Rect,
	last_cursor:         Ui_Cursor_Kind,
	composer_text_rect:  Rect,

	// Toast feedback (`layer 1009`, `150ms` reveal) & unified wakeup / delayed-decline state
	toast_msg:             string,
	toast_start_s:         f64,
	toast_duration_s:      f64,
	toast_active:          bool,
	toast_needs_arm:       bool,
	// Lightweight per-frame hover tooltip (`LAYER_TOOLTIP`, frame-arena text, 0 idle frames)
	hover_tooltip_text:    string,
	hover_tooltip_anchor:  Rect,
	queued_toasts:         [dynamic]string,
	decline:               Inbox_Decline_Tracker,
	scheduled_wakeup_at_s: f64,
	last_wakeup_sent_s:    f64,

	draw_list:           Draw_List,
	effects:             Shell_Effects,

	measure_fn:          Text_Measure_Proc,
	measure_ud:          rawptr,
}

shell_init :: proc(sh: ^Shell, w, h, scale: f32) {
	ui_ctx_init(&sh.ui)
	theme_catalog_init(&sh.catalog)
	i18n_init(&sh.i18n)
	sh.local_tz, sh.local_tz_known = timezone.region_load("local")
	sh.wall_now_utc = time.now()
	sh.theme = theme_catalog_get_for_appearance(&sh.catalog, dark = true)
	sh.backdrop = proto.default_platform() == .MacOS ? .Vibrancy : .Mica
	sh.win_w = max(w, 1.0)
	sh.win_h = max(h, 1.0)
	sh.dpi_scale = scale > 0 ? scale : 1.0
	sh.rail_width = RAIL_DEFAULT_W_DP
	sh.window_focused = true
	sh.composer_focused = true

	panes_init(&sh.panes)
	sh.selected_file_name = ""
	sh.git_scope = .Auto
	sh.send_mode = .Steer
	sh.settings_section = .Providers
	sh.account_section = .Preferences
	sh.next_a11y_session_node = a11y.NODE_SESSION_BASE
	sh.next_a11y_inbox_node = a11y.NODE_INBOX_REJECT_BASE
}

shell_destroy :: proc(sh: ^Shell) {
	ui_ctx_destroy(&sh.ui)
	theme_catalog_destroy(&sh.catalog)
	i18n_destroy(&sh.i18n)
	if sh.local_tz != nil {
		timezone.region_destroy(sh.local_tz)
		sh.local_tz = nil
	}
	sh.local_tz_known = false
	titlebar_destroy(&sh.titlebar)
	delete(sh.titlebar_rects)
	delete(sh.pane_tab_hits)
	menu_destroy(&sh.menu)
	dropdown_destroy(&sh.dropdown)
	mention_popup_destroy(&sh.mention_popup)
	mention_highlight_cache_destroy(&sh.composer_mention_cache)
	for k, &sm in sh.session_mentions {
		delete(k)
		session_mentions_destroy(&sm)
	}
	delete(sh.session_mentions)
	for k, v in sh.model_switch_calls {
		delete(k)
		delete(v)
	}
	delete(sh.model_switch_calls)
	for k, v in sh.compact_calls {
		delete(k)
		delete(v)
	}
	delete(sh.compact_calls)
	for k, v in sh.restore_session_calls {
		delete(k)
		delete(v)
	}
	delete(sh.restore_session_calls)
	for k, &info in sh.stop_calls {
		delete(k)
		stop_call_info_destroy(&info)
	}
	delete(sh.stop_calls)
	for w in sh.withdraw_calls {
		if len(w.call_id) > 0 do delete(w.call_id)
		if len(w.session_id) > 0 do delete(w.session_id)
		if len(w.text) > 0 do delete(w.text)
	}
	delete(sh.withdraw_calls)
	for uw in sh.unconfirmed_withdrawals {
		if len(uw.session_id) > 0 do delete(uw.session_id)
		if len(uw.text) > 0 do delete(uw.text)
	}
	delete(sh.unconfirmed_withdrawals)
	palette_destroy(&sh.palette)
	panes_destroy(&sh.panes)
	for k in sh.collapsed_projects {
		delete(k)
	}
	delete(sh.collapsed_projects)
	if len(sh.last_coding_session_id) > 0 do delete(sh.last_coding_session_id)
	for k in sh.session_git_scopes do delete(k)
	delete(sh.session_git_scopes)
	shell_clear_entry_folds(sh)
	delete(sh.thinking_fold_overrides)
	delete(sh.tool_fold_overrides)
	for &vc in sh.virtual_file do virtual_file_cache_destroy(&vc)
	for &pc in sh.virtual_prompt do virtual_file_cache_destroy(&pc)
	shell_clear_transcript_caches(sh)
	shell_clear_transcript_anchors(sh)
	delete(sh.transcript_anchors)
	delete(sh.transcript_rows)
	delete(sh.md_caches)
	delete(sh.plain_wrap_caches)
	delete(sh.md_table_scroll_x)
	md_table_hscroll_drag_clear(&sh.md_table_drag)
	delete(sh.md_frame_bodies)
	delete(sh.transcript_placeholders)
	content_selection_destroy(&sh.selection)
	delete(sh.sel_targets)
	if len(sh.md_cache_session) > 0 do delete(sh.md_cache_session)
	for k in sh.plugin_pending_toggles do delete(k)
	delete(sh.plugin_pending_toggles)
	for k, v in sh.plugin_row_errors {
		delete(k)
		delete(v)
	}
	delete(sh.plugin_row_errors)
	if len(sh.plugin_apply_error) > 0 do delete(sh.plugin_apply_error)
	if len(sh.pref_lang_error) > 0 do delete(sh.pref_lang_error)
	if len(sh.selected_file_name) > 0 do delete(sh.selected_file_name)
	if len(sh.files_browse_path) > 0 do delete(sh.files_browse_path)
	files_tree_destroy(&sh.files_tree)
	if len(sh.git_commit) > 0 do delete(sh.git_commit)
	changes_destroy(&sh.changes)
	if len(sh.inbox_selected_id) > 0 do delete(sh.inbox_selected_id)
	shell_clear_request_drafts(sh)
	delete(sh.request_drafts)
	for k, v in sh.inbox_answer_calls {
		delete(k)
		delete(v)
	}
	delete(sh.inbox_answer_calls)
	if len(sh.focused_answer_request_id) > 0 do delete(sh.focused_answer_request_id)
	if len(sh.last_answer_page_session) > 0 do delete(sh.last_answer_page_session)
	shell_clear_transcript_jump(sh)
	for k in sh.a11y_session_ids do delete(k)
	delete(sh.a11y_session_ids)
	for _, v in sh.a11y_session_by_node do delete(v)
	delete(sh.a11y_session_by_node)
	delete(sh.a11y_session_free_ids)
	delete(sh.a11y_session_retiring_ids)
	for k in sh.a11y_inbox_reject_ids do delete(k)
	delete(sh.a11y_inbox_reject_ids)
	for _, v in sh.a11y_inbox_by_node do delete(v)
	delete(sh.a11y_inbox_by_node)
	for k, &d in sh.drafts {
		draft_destroy_entry(&d)
		delete(k)
	}
	delete(sh.drafts)
	if len(sh.active_draft_key) > 0 do delete(sh.active_draft_key)
	ime.text_buffer_destroy(&sh.composer)
	multiline_editor_destroy(&sh.composer_editor)
	ime.composition_destroy(&sh.ime_comp)
	if len(sh.ime_target_id) > 0 do delete(sh.ime_target_id)
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	for q in sh.queued_toasts do delete(q)
	delete(sh.queued_toasts)
	if len(sh.decline.item_id) > 0 do delete(sh.decline.item_id)
	if len(sh.decline.call_id) > 0 do delete(sh.decline.call_id)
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
	if len(fx.open_external_url) > 0 {
		delete(fx.open_external_url)
		fx.open_external_url = ""
	}
	fx.retry_topics = {}
	fx.titlebar_changed = false
	fx.ime_cancel = false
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

shell_set_language_pref :: proc(sh: ^Shell, pref: Language_Pref) {
	i18n_set_pref(&sh.i18n, pref)
	sh.ui.disable_animations_this_frame = true
	sh.effects.dirty = true
	sh.effects.a11y_changed = true
}

shell_set_pseudo_locale :: proc(sh: ^Shell, enabled: bool) {
	i18n_set_pseudo_locale(&sh.i18n, enabled)
	sh.ui.disable_animations_this_frame = true
	sh.effects.dirty = true
	sh.effects.a11y_changed = true
}

shell_tr :: proc(sh: ^Shell, key: I18n_Key) -> string {
	return i18n_tr(&sh.i18n, key, context.temp_allocator)
}

shell_tr_fmt :: proc(sh: ^Shell, key: I18n_Key, args: []I18n_Arg) -> string {
	return i18n_tr_fmt(&sh.i18n, key, args, context.temp_allocator)
}

shell_tr_count :: proc(sh: ^Shell, one_key, other_key: I18n_Key, count: int) -> string {
	return i18n_tr_count(&sh.i18n, one_key, other_key, count, context.temp_allocator)
}

shell_format_time :: proc(sh: ^Shell, ts_ms: i64) -> string {
	if !sh.local_tz_known {
		return "" // never present UTC as if it were local time
	}
	return format_timestamp_ms(ts_ms, sh.wall_now_utc, sh.local_tz, context.temp_allocator)
}

shell_format_relative_time :: proc(sh: ^Shell, ts_ms: i64) -> string {
	return format_relative_time_ms(&sh.i18n, ts_ms, sh.wall_now_utc, sh.local_tz_known ? sh.local_tz : nil, context.temp_allocator)
}

@(private)
decline_banner_visible :: proc(sh: ^Shell) -> bool {
	#partial switch sh.decline.state {
	case .Pending, .Sending:
		return true
	case .Not_Sent:
		return sh.decline.toast_visible
	}
	return false
}

@(private)
shell_promote_queued_toast :: proc(sh: ^Shell) {
	if decline_banner_visible(sh) || sh.toast_active || len(sh.queued_toasts) == 0 {
		return
	}
	next_msg := sh.queued_toasts[0]
	ordered_remove(&sh.queued_toasts, 0)
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	sh.toast_msg = next_msg
	sh.toast_start_s = 0
	sh.toast_duration_s = 2.6
	sh.toast_active = true
	sh.toast_needs_arm = true
	sh.effects.dirty = true
}

shell_show_toast :: proc(sh: ^Shell, msg: string, now_s: f64 = 0) {
	_ = now_s
	if len(msg) == 0 do return
	if decline_banner_visible(sh) || len(sh.queued_toasts) > 0 {
		if len(sh.queued_toasts) >= 8 {
			delete(sh.queued_toasts[0])
			ordered_remove(&sh.queued_toasts, 0)
		}
		append(&sh.queued_toasts, strings.clone(msg))
		if !decline_banner_visible(sh) && !sh.toast_active {
			shell_promote_queued_toast(sh)
		}
		sh.effects.dirty = true
		return
	}
	if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
	sh.toast_msg = strings.clone(msg)
	sh.toast_start_s = 0
	sh.toast_duration_s = 2.6
	sh.toast_active = true
	sh.toast_needs_arm = true
	sh.effects.dirty = true
}

@(private)
shell_clear_decline :: proc(sh: ^Shell) {
	sh.decline.state = .None
	if len(sh.decline.item_id) > 0 {
		delete(sh.decline.item_id)
		sh.decline.item_id = ""
	}
	if len(sh.decline.call_id) > 0 {
		delete(sh.decline.call_id)
		sh.decline.call_id = ""
	}
	sh.decline.deadline_s = 0
	sh.decline.needs_arm = false
	sh.decline.disconnected_while_sending = false
	sh.decline.toast_visible = false
	sh.decline.toast_start_s = 0
	sh.decline.toast_needs_arm = false
}

@(private)
inbox_item_in_waiting :: proc(store: ^proto.Stream_Store, item_id: string) -> bool {
	if len(item_id) == 0 do return false
	for item in store.inbox_waiting {
		if item.id == item_id do return true
	}
	return false
}

@(private)
shell_find_inbox_waiting_item :: proc(store: ^proto.Stream_Store, item_id: string) -> (proto.Inbox_Item, bool) {
	if store == nil || len(item_id) == 0 do return {}, false
	for item in store.inbox_waiting {
		if item.id == item_id do return item, true
	}
	return {}, false
}

// Query API for C1 (`board_inbox.odin`) to render pending/sending/not-sent status per request id.
shell_inbox_decline_state :: proc(sh: ^Shell, item_id: string) -> Inbox_Decline_State {
	if len(item_id) == 0 || sh.decline.item_id != item_id do return .None
	return sh.decline.state
}

// Single entry point shared by pointer click and a11y action to decline an Inbox request with 5s undo.
// Does NOT anchor the deadline to stale `sh.last_now_s`; the deadline is armed on the next frame.
shell_start_inbox_decline :: proc(sh: ^Shell, store: ^proto.Stream_Store, item_id: string) {
	item, found := shell_find_inbox_waiting_item(store, item_id)
	if !found || !inbox_item_can_answer(item) do return

	// Mutual exclusion: cannot decline while an answer submission for this request is in flight or unconfirmed.
	if draft := shell_get_request_draft(sh, item_id); draft != nil && draft.submit_state != .Idle {
		return
	}

	// Repeated click on the same pending/sending item is a no-op.
	if sh.decline.item_id == item_id && (sh.decline.state == .Pending || sh.decline.state == .Sending) {
		return
	}

	// Declining a different item within the 5s window flushes the previous pending decline immediately.
	if sh.decline.state == .Pending && sh.decline.item_id != item_id {
		shell_flush_pending_decline(sh, store)
	}

	if sh.focused_answer_request_id == item_id {
		shell_leave_inbox_answer(sh, store)
	}

	shell_clear_decline(sh)
	sh.decline.state = .Pending
	sh.decline.item_id = strings.clone(item_id)
	sh.decline.deadline_s = 0
	sh.decline.needs_arm = true
	sh.decline.toast_visible = true
	sh.decline.toast_start_s = 0
	sh.decline.toast_needs_arm = true
	sh.toast_active = false
	sh.toast_needs_arm = false
	sh.effects.dirty = true
}

shell_submit_inbox_answer :: proc(sh: ^Shell, store: ^proto.Stream_Store, item_id: string) -> bool {
	item, found := shell_find_inbox_waiting_item(store, item_id)
	if !found || !inbox_item_is_question(item) || !inbox_item_can_answer(item) do return false
	if !store.connected || !store.hello_valid do return false
	if shell_is_inbox_answer_composing(sh, store, item_id) do return false

	// Mutual exclusion with delayed decline on the same request.
	dec := shell_inbox_decline_state(sh, item_id)
	if dec == .Pending || dec == .Sending do return false

	draft := shell_get_request_draft(sh, item_id)
	if draft == nil || draft.submit_state != .Idle do return false

	raw, can_submit, _ := request_draft_effective_answer(item, draft)
	if !can_submit do return false

	request_draft_set_error(draft, "")
	emit_transport_msg(sh, proto.build_call_inbox_respond(store, item_id, "approve", raw))
	call_id := proto.last_pending_call_id(store)
	if len(call_id) > 0 {
		sh.inbox_answer_calls[strings.clone(call_id)] = strings.clone(item_id)
	}
	draft.submit_state = .Sending
	// W3: Record item fingerprint at send time so an update arriving before `result` releases the lock.
	draft.accepted_sig = inbox_item_signature(item)
	if sh.focused_answer_request_id == item_id {
		shell_leave_inbox_answer(sh, store)
	}
	sh.effects.dirty = true
	return true
}

shell_undo_inbox_decline :: proc(sh: ^Shell) {
	if sh.decline.state != .Pending do return
	shell_clear_decline(sh)
	sh.toast_active = false
	sh.toast_needs_arm = false
	shell_promote_queued_toast(sh)
	sh.effects.dirty = true
}

shell_cancel_decline_if_gone :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.decline.state != .Pending && sh.decline.state != .Not_Sent do return
	if !inbox_item_in_waiting(store, sh.decline.item_id) {
		shell_clear_decline(sh)
		shell_promote_queued_toast(sh)
		sh.effects.dirty = true
	}
}

shell_restore_composer_if_empty :: proc(sh: ^Shell, text: string) -> bool {
	if len(text) == 0 do return false
	if len(ime.text_buffer_string(&sh.composer)) > 0 || len(sh.ime_comp.marked) > 0 {
		return false
	}
	ime.text_buffer_insert(&sh.composer, text)
	sh.effects.dirty = true
	return true
}

shell_composer_is_empty :: proc(sh: ^Shell) -> bool {
	return len(ime.text_buffer_string(&sh.composer)) == 0 && !sh.ime_comp.active && len(sh.ime_comp.marked) == 0
}

@(private)
current_composer_target :: proc(store: ^proto.Stream_Store) -> (valid: bool, is_new: bool, target_id: string) {
	if store.route_kind == .Coding_Session {
		rt := proto.resolve_coding_route_target(store)
		switch rt.kind {
		case .Session, .Unresolved_Id:
			return true, false, rt.id
		case .Project_Workspace:
			return true, true, rt.id
		case .Root_New_Session:
			return true, true, ""
		case .None:
			return false, false, ""
		}
	}
	if store.route_kind == .Start_Project {
		return true, true, current_start_project_id(store)
	}
	return false, false, ""
}

@(private)
draft_key_for_target :: proc(is_new: bool, target_id: string, allocator := context.temp_allocator) -> string {
	if is_new {
		return fmt.aprintf("new:%s", target_id, allocator = allocator)
	}
	if len(target_id) == 0 do return ""
	return fmt.aprintf("session:%s", target_id, allocator = allocator)
}

@(private)
current_draft_key :: proc(store: ^proto.Stream_Store, allocator := context.temp_allocator) -> string {
	valid, is_new, target_id := current_composer_target(store)
	if !valid do return ""
	return draft_key_for_target(is_new, target_id, allocator)
}

@(private)
draft_get_or_create :: proc(sh: ^Shell, key: string) -> ^Composer_Draft {
	if ptr, ok := &sh.drafts[key]; ok {
		return ptr
	}
	owned_k := strings.clone(key)
	sh.drafts[owned_k] = Composer_Draft{}
	return &sh.drafts[owned_k]
}

@(private)
draft_clear_restored :: proc(d: ^Composer_Draft) {
	for r in d.restored {
		if len(r.text) > 0 do delete(r.text)
	}
	clear(&d.restored)
}

@(private)
draft_destroy_entry :: proc(d: ^Composer_Draft) {
	if len(d.text) > 0 {
		delete(d.text)
		d.text = ""
	}
	ime.undo_history_destroy(&d.history)
	draft_clear_restored(d)
	delete(d.restored)
}

// Migrates `old_key` into `new_key`, preserving BOTH sides (joined with '\n') when both have text.
// Preserves undo history when moving a single draft; clears history when two non-empty drafts merge (A1).
shell_migrate_draft_key :: proc(sh: ^Shell, old_key, new_key: string) {
	if len(old_key) == 0 || len(new_key) == 0 || old_key == new_key do return
	was_on_old := sh.active_draft_key == old_key
	was_on_new := sh.active_draft_key == new_key
	if was_on_old || was_on_new {
		save_live_composer_to_draft(sh, move_history = true)
	}
	if was_on_old {
		delete(sh.active_draft_key)
		sh.active_draft_key = strings.clone(new_key)
		if sh.ime_target_kind == .Composer && sh.ime_target_id == old_key {
			delete(sh.ime_target_id)
			sh.ime_target_id = strings.clone(new_key)
		}
	}
	if _, exists := sh.drafts[old_key]; !exists {
		if was_on_new {
			if dst_same, ok := &sh.drafts[new_key]; ok {
				load_draft_to_live_composer(sh, dst_same, move_history = true)
			}
		}
		return
	}
	k_owned, old_val := delete_key(&sh.drafts, old_key)
	delete(k_owned)
	if dst, has_dst := &sh.drafts[new_key]; has_dst {
		dst.next_send_seq = max(dst.next_send_seq, old_val.next_send_seq)
		if len(dst.text) > 0 && len(old_val.text) > 0 {
			merged := strings.concatenate({dst.text, "\n", old_val.text})
			delete(dst.text)
			dst.text = merged
			dst.cursor = len(dst.text)
			dst.anchor = len(dst.text)
			dst.scroll_y = 0
			ime.undo_history_clear(&dst.history)
			draft_clear_restored(dst)
			draft_destroy_entry(&old_val)
		} else if len(dst.text) == 0 && len(old_val.text) > 0 {
			draft_destroy_entry(dst)
			dst^ = old_val
		} else {
			draft_destroy_entry(&old_val)
		}
		if sh.active_draft_key == new_key {
			load_draft_to_live_composer(sh, dst, move_history = true)
			sh.effects.dirty = true
		}
	} else {
		sh.drafts[strings.clone(new_key)] = old_val
		if sh.active_draft_key == new_key {
			if dst_new, ok := &sh.drafts[new_key]; ok {
				load_draft_to_live_composer(sh, dst_new, move_history = true)
				sh.effects.dirty = true
			}
		}
	}
}

@(private)
migrate_draft_key_to_root :: proc(sh: ^Shell, old_key: string) {
	shell_migrate_draft_key(sh, old_key, "new:")
}

// J4: Migrates all pre-list drafts stored under `session:<project>` into `new:<project>`,
// regardless of which route the user is currently viewing.
shell_migrate_project_drafts :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	for p in store.projects {
		if len(p.id) == 0 do continue
		old_key := fmt.tprintf("session:%s", p.id)
		new_key := fmt.tprintf("new:%s", p.id)
		shell_migrate_draft_key(sh, old_key, new_key)
	}
}

// Normalizes pre-hello draft keys that referenced `root_workspace` explicitly (e.g. `/-/~new/ws_root`)
// onto the canonical root draft key `"new:"` without disturbing the live composer buffer or cursor.
shell_on_hello_received :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if len(store.root_workspace) > 0 {
		old_new := fmt.tprintf("new:%s", store.root_workspace)
		migrate_draft_key_to_root(sh, old_new)
		old_ses := fmt.tprintf("session:%s", store.root_workspace)
		migrate_draft_key_to_root(sh, old_ses)
	}
	shell_sync_composer_draft(sh, store)
}

@(private)
save_live_composer_to_draft :: proc(sh: ^Shell, move_history: bool = false) {
	if len(sh.active_draft_key) == 0 do return
	d := draft_get_or_create(sh, sh.active_draft_key)
	live := ime.text_buffer_string(&sh.composer)
	if d.text != live {
		if len(d.text) > 0 {
			delete(d.text)
			d.text = ""
		}
		if len(live) > 0 {
			d.text = strings.clone(live)
		}
	}
	d.cursor = clamp(sh.composer.cursor, 0, len(sh.composer.data))
	d.anchor = clamp(sh.composer.anchor, 0, len(sh.composer.data))
	d.scroll_y = sh.composer_editor.scroll_y
	if move_history {
		ime.undo_history_move(&d.history, &sh.composer.history)
	}
}

@(private)
load_draft_to_live_composer :: proc(sh: ^Shell, d: ^Composer_Draft, move_history: bool = false) {
	ime.text_buffer_clear(&sh.composer)
	if d != nil {
		ime.text_buffer_load_raw(&sh.composer, d.text, d.cursor, d.anchor)
		if move_history {
			ime.undo_history_move(&sh.composer.history, &d.history)
		}
		sh.composer_editor.scroll_y = d.scroll_y
	} else {
		sh.composer_editor.scroll_y = 0
	}
	sh.composer_editor.restore_scroll_y = true
	sh.composer_editor.affinity = .Downstream
	sh.composer_editor.has_goal_x = false
	sh.composer_editor.scroll_sync_valid = false
	sh.composer_editor.dragging = false
	sh.composer_editor.autoscroll_active = false
	sh.composer_editor.autoscroll_last_s = 0
}

// Synchronizes live `sh.composer` with the active session or `~new/<workspace>` target.
// Modals (Settings / Account) sit on top of the active workspace and do NOT switch draft targets.
// Saves current text + cursor + scroll + undo history on switch, cancels any active IME composition,
// and restores the new target's saved draft.
shell_sync_composer_draft :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if store.route_kind == .Settings_Center || store.route_kind == .Account_Modal {
		return
	}
	next_key := current_draft_key(store, context.temp_allocator)
	if next_key == sh.active_draft_key do return

	// Cancel in-progress IME preedit when leaving a target (D2 + A6).
	shell_cancel_ime_composition(sh)

	// Persist current composer state & undo history into its target slot before switching away.
	save_live_composer_to_draft(sh, move_history = true)

	if len(sh.active_draft_key) > 0 {
		delete(sh.active_draft_key)
		sh.active_draft_key = ""
	}
	if len(next_key) > 0 {
		sh.active_draft_key = strings.clone(next_key)
	}

	if len(sh.active_draft_key) > 0 {
		if d, ok := &sh.drafts[sh.active_draft_key]; ok {
			load_draft_to_live_composer(sh, d, move_history = true)
		} else {
			load_draft_to_live_composer(sh, nil, move_history = false)
		}
	} else {
		load_draft_to_live_composer(sh, nil, move_history = false)
	}
	shell_sync_mention_trigger(sh, store)
	sh.effects.dirty = true
}

// Mirrors upstream `plugins/transcript/draft.ts` `afterLines`:
// Returns the suffix of `value` after `restored` (each on its own line) when still intact.
@(private)
after_restored_lines :: proc(value: string, restored: []Restored_Send) -> (rest: string, intact: bool) {
	if len(restored) == 0 do return value, true
	pos := 0
	for each, idx in restored {
		if idx > 0 {
			if pos >= len(value) || value[pos] != '\n' do return "", false
			pos += 1
		}
		if pos + len(each.text) > len(value) do return "", false
		if value[pos : pos + len(each.text)] != each.text do return "", false
		pos += len(each.text)
	}
	if pos == len(value) do return "", true
	if value[pos] != '\n' do return "", false
	return value[pos + 1:], true
}

// Shared draft put-back helper mirroring upstream `plugins/transcript/draft.ts` `putBack` / `takenBack`:
// - `is_taken_back = true` uses `send_seq = 0`, placing withdrawn/stopped messages BEFORE all failed
//   sends (`send_seq >= 1`) while preserving insertion order among multiple taken-back messages.
// - Never overwrites existing user text; preserves live IME preedit when the Composer is composing;
//   writes into `target_id`'s draft without disturbing the active Composer or focus when viewing
//   another session.
@(private)
shell_put_back_draft :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	is_new: bool,
	target_id: string,
	text: string,
	is_taken_back: bool,
	send_seq: u64 = 0,
	focus_composer: bool = false,
) {
	if len(text) == 0 do return
	shell_sync_composer_draft(sh, store)

	key := draft_key_for_target(is_new, target_id, context.temp_allocator)
	if len(key) == 0 do return

	is_current := key == sh.active_draft_key
	was_composing := is_current && shell_is_composer_composing(sh, store)
	if is_current {
		save_live_composer_to_draft(sh)
	}

	d := draft_get_or_create(sh, key)
	old_len := len(d.text)

	rest, intact := after_restored_lines(d.text, d.restored[:])
	rest_copy := len(rest) > 0 ? strings.clone(rest, context.temp_allocator) : ""
	if !intact {
		rest_copy = len(d.text) > 0 ? strings.clone(d.text, context.temp_allocator) : ""
		draft_clear_restored(d)
	}

	eff_seq: u64 = 0
	if !is_taken_back {
		eff_seq = send_seq
		if eff_seq == 0 {
			d.next_send_seq += 1
			eff_seq = d.next_send_seq
		} else if eff_seq > d.next_send_seq {
			d.next_send_seq = eff_seq
		}
	}

	insert_at := len(d.restored)
	for existing, i in d.restored {
		if existing.send_seq > eff_seq {
			insert_at = i
			break
		}
	}
	// D1: Byte offset in old `d.text` where the prepended/inserted restored line lands.
	insert_byte_pos := 0
	if intact {
		for k := 0; k < insert_at; k += 1 {
			if k > 0 do insert_byte_pos += 1
			insert_byte_pos += len(d.restored[k].text)
		}
	}
	inject_at(&d.restored, insert_at, Restored_Send{
		send_seq = eff_seq,
		text     = strings.clone(text),
	})

	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for each, i in d.restored {
		if i > 0 do strings.write_byte(&b, '\n')
		strings.write_string(&b, each.text)
	}
	if len(rest_copy) > 0 {
		if len(d.restored) > 0 do strings.write_byte(&b, '\n')
		strings.write_string(&b, rest_copy)
	} else if was_composing && len(d.restored) > 0 {
		// Keep in-progress IME preedit on its own line below the restored text so committing never merges lines.
		strings.write_byte(&b, '\n')
	}

	new_text := strings.to_string(b)
	if len(d.text) > 0 do delete(d.text)
	d.text = len(new_text) > 0 ? strings.clone(new_text) : ""

	// Preserve caret position relative to the user's existing text (or place at end when draft was empty).
	delta := len(d.text) - old_len
	if old_len == 0 {
		d.cursor = len(d.text)
		d.anchor = len(d.text)
	} else {
		d.cursor = clamp(d.cursor + delta, 0, len(d.text))
		d.anchor = clamp(d.anchor + delta, 0, len(d.text))
	}

	if is_current {
		// D1: Shift any Esc-dismissed `@` position along with the existing text so put-back cannot reopen it.
		if sh.mention_popup.has_dismissed_trigger {
			if old_len == 0 {
				sh.mention_popup.has_dismissed_trigger = false
			} else if sh.mention_popup.dismissed_trigger_start >= insert_byte_pos {
				sh.mention_popup.dismissed_trigger_start = clamp(sh.mention_popup.dismissed_trigger_start + delta, 0, len(d.text))
			}
		}
		// Apply via undo-tracked `text_buffer_replace_range` so prior undo entries remain valid (A1).
		_ = ime.text_buffer_replace_range(&sh.composer, 0, len(sh.composer.data), d.text, .Atomic)
		ime.text_buffer_set_selection(&sh.composer, d.anchor, d.cursor)
		if len(sh.composer.history.undo_stack) > 0 {
			top := &sh.composer.history.undo_stack[len(sh.composer.history.undo_stack) - 1]
			top.after_cursor = sh.composer.cursor
			top.after_anchor = sh.composer.anchor
		}
		sh.composer_editor.affinity = .Downstream
		sh.composer_editor.has_goal_x = false
		sh.composer_editor.reveal_caret_pending = true
		shell_sync_answer_focus(sh, store)
		// X3: Never steal focus or disturb IME composition while a request answer input holds focus.
		if focus_composer && len(sh.focused_answer_request_id) == 0 && shell_composer_visible(sh, store) && !shell_has_blocking_overlay(sh, store) {
			shell_focus_composer_or_arm_restore(sh, store)
		}
		shell_sync_mention_trigger(sh, store)
		sh.effects.dirty = true
	} else {
		// Off-screen draft bytes shifted; clear stale history offsets so undo cannot corrupt text.
		ime.undo_history_clear(&d.history)
	}
}

// Mirrors upstream `plugins/transcript/draft.ts` `putBack`:
// Prepends a failed send on its own line before the target's existing text, ordered by `send_seq` (>= 1).
shell_record_failed_draft :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	is_new: bool,
	target_id: string,
	text: string,
	send_seq: u64 = 0,
) {
	shell_put_back_draft(sh, store, is_new, target_id, text, is_taken_back = false, send_seq = send_seq, focus_composer = false)
}

// Mirrors upstream `plugins/transcript/draft.ts` `takenBack`:
// Prepends a withdrawn or stop-returned queued message (`send_seq = 0`, before all failed sends).
shell_record_taken_back_draft :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	session_id: string,
	text: string,
	focus_composer: bool = false,
) {
	shell_put_back_draft(sh, store, false, session_id, text, is_taken_back = true, send_seq = 0, focus_composer = focus_composer)
}

@(private)
transcript_queue_has_item :: proc(store: ^proto.Stream_Store, item: i64) -> bool {
	if store == nil do return false
	for q in store.transcript_queue {
		if q.item == item do return true
	}
	return false
}

@(private)
withdraw_call_info_destroy :: proc(w: ^Withdraw_Call_Info) {
	if len(w.call_id) > 0 {
		delete(w.call_id)
		w.call_id = ""
	}
	if len(w.session_id) > 0 {
		delete(w.session_id)
		w.session_id = ""
	}
	if len(w.text) > 0 {
		delete(w.text)
		w.text = ""
	}
}

@(private)
unconfirmed_withdrawal_destroy :: proc(uw: ^Unconfirmed_Withdrawal) {
	if len(uw.session_id) > 0 {
		delete(uw.session_id)
		uw.session_id = ""
	}
	if len(uw.text) > 0 {
		delete(uw.text)
		uw.text = ""
	}
}

@(private)
stop_call_info_destroy :: proc(info: ^Stop_Call_Info) {
	if len(info.session_id) > 0 {
		delete(info.session_id)
		info.session_id = ""
	}
	for &q in info.own_queued {
		if len(q.text) > 0 {
			delete(q.text)
			q.text = ""
		}
	}
	delete(info.own_queued)
}

@(private)
shell_has_unconfirmed_withdrawal :: proc(sh: ^Shell, session_id: string, item: i64) -> bool {
	for uw in sh.unconfirmed_withdrawals {
		if uw.session_id == session_id && uw.item == item do return true
	}
	return false
}

@(private)
shell_append_unconfirmed_withdrawal :: proc(sh: ^Shell, session_id: string, item: i64, text: string, prior_user_matches: int) {
	if len(session_id) == 0 || item < 1 do return
	if shell_has_unconfirmed_withdrawal(sh, session_id, item) do return
	append(&sh.unconfirmed_withdrawals, Unconfirmed_Withdrawal{
		session_id         = strings.clone(session_id),
		item               = item,
		text               = len(text) > 0 ? strings.clone(text) : "",
		prior_user_matches = prior_user_matches,
	})
}

@(private)
shell_is_withdraw_awaiting_removal :: proc(sh: ^Shell, session_id: string, item: i64) -> bool {
	for w in sh.withdraw_calls {
		if w.awaiting_queue_removal && w.session_id == session_id && w.item == item do return true
	}
	return false
}

@(private)
shell_stop_calls_remove_item :: proc(sh: ^Shell, session_id: string, item: i64) {
	if len(session_id) == 0 || item < 1 do return
	for _, &info in sh.stop_calls {
		if info.session_id != session_id do continue
		qi := 0
		for qi < len(info.own_queued) {
			if info.own_queued[qi].item == item {
				if len(info.own_queued[qi].text) > 0 do delete(info.own_queued[qi].text)
				ordered_remove(&info.own_queued, qi)
				continue
			}
			qi += 1
		}
	}
}

// True while a queued message has an in-flight withdrawal, an accepted withdrawal waiting for `set_queue`,
// or an unconfirmed post-disconnect withdrawal waiting for reconnect `snap`.
shell_is_queued_item_withdrawing :: proc(sh: ^Shell, session_id: string, item: i64) -> bool {
	if len(session_id) == 0 || item < 1 do return false
	for w in sh.withdraw_calls {
		if w.session_id == session_id && w.item == item do return true
	}
	for uw in sh.unconfirmed_withdrawals {
		if uw.session_id == session_id && uw.item == item do return true
	}
	return false
}

// C3: Shared withdrawal path used by both "Edit" and "Cancel" on own queued messages.
shell_withdraw_queued_message :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string, item: i64, text: string) -> bool {
	if len(session_id) == 0 || item < 1 do return false
	if shell_is_queued_item_withdrawing(sh, session_id, item) do return false

	prior_matches := 0
	if len(text) > 0 && store.transcript_session == session_id {
		for e in store.transcript_entries {
			if e.role == "user" && e.text == text {
				prior_matches += 1
			}
		}
	}

	if !shell_send_write_call(sh, store, Write_Call{
		kind       = .Transcript_Withdraw,
		session_id = session_id,
		item       = item,
	}) {
		return false
	}

	cid := proto.last_pending_call_id(store)
	append(&sh.withdraw_calls, Withdraw_Call_Info{
		call_id            = len(cid) > 0 ? strings.clone(cid) : "",
		session_id         = strings.clone(session_id),
		item               = item,
		text               = len(text) > 0 ? strings.clone(text) : "",
		prior_user_matches = prior_matches,
	})
	sh.effects.dirty = true
	return true
}

shell_is_stopping :: proc(sh: ^Shell, session_id: string) -> bool {
	if len(session_id) == 0 do return false
	for _, info in sh.stop_calls {
		if info.session_id == session_id do return true
	}
	return false
}

// C4 / X2: Unified stop path shared by the Stop button, Esc shortcut, and a11y NODE_BTN_STOP.
// Snapshots own non-empty queued messages in queue order so disconnect before result can recover them via C5.
shell_stop_session :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string) -> bool {
	if len(session_id) == 0 do return false
	if shell_is_stopping(sh, session_id) do return false
	if !shell_send_write_call(sh, store, Write_Call{
		kind       = .Transcript_Stop,
		session_id = session_id,
	}) {
		return false
	}
	cid := proto.last_pending_call_id(store)
	if len(cid) > 0 {
		info := Stop_Call_Info{
			session_id = strings.clone(session_id),
		}
		if store.transcript_session == session_id && len(store.transcript_queue) > 0 {
			user_counts := make(map[string]int, 16, context.temp_allocator)
			for e in store.transcript_entries {
				if e.role == "user" && len(e.text) > 0 {
					user_counts[e.text] = user_counts[e.text] + 1
				}
			}
			for q in store.transcript_queue {
				if !q.mine || len(q.text) == 0 || q.item < 1 do continue
				if shell_is_withdraw_awaiting_removal(sh, session_id, q.item) do continue
				append(&info.own_queued, Stop_Queued_Snapshot{
					item               = q.item,
					text               = strings.clone(q.text),
					prior_user_matches = user_counts[q.text],
				})
			}
		}
		sh.stop_calls[strings.clone(cid)] = info
	}
	sh.effects.dirty = true
	return true
}

// C3/C5: Reconciles completed withdrawals waiting for queue removal and post-disconnect
// unconfirmed withdrawals when `transcript.entries` updates or snapshots.
shell_on_transcript_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store, is_snapshot: bool) {
	if store == nil || len(store.transcript_session) == 0 do return
	shell_prune_transcript_caches(sh, store, is_snapshot)

	// Prune accepted/gone withdrawals once the item has left the session's queue.
	wi := 0
	for wi < len(sh.withdraw_calls) {
		w := &sh.withdraw_calls[wi]
		if w.awaiting_queue_removal && w.session_id == store.transcript_session && !transcript_queue_has_item(store, w.item) {
			withdraw_call_info_destroy(w)
			ordered_remove(&sh.withdraw_calls, wi)
			sh.effects.dirty = true
			continue
		}
		wi += 1
	}

	// C5: On the first snapshot after reconnect for a session with unconfirmed withdrawals:
	// 1. Still in queue -> restore buttons;
	// 2. Not in queue & user transcript gained another matching message -> delivered, do not put back;
	// 3. Otherwise -> put text back into draft & notify unconfirmed.
	// Records for other sessions are preserved until their snapshot arrives.
	if !is_snapshot || len(sh.unconfirmed_withdrawals) == 0 do return

	user_counts := make(map[string]int, 16, context.temp_allocator)
	for e in store.transcript_entries {
		if e.role == "user" && len(e.text) > 0 {
			user_counts[e.text] = user_counts[e.text] + 1
		}
	}
	consumed := make(map[string]int, 8, context.temp_allocator)

	restored_any := false
	ui_idx := 0
	for ui_idx < len(sh.unconfirmed_withdrawals) {
		uw := &sh.unconfirmed_withdrawals[ui_idx]
		if uw.session_id != store.transcript_session {
			ui_idx += 1
			continue
		}
		if transcript_queue_has_item(store, uw.item) {
			// Case 1: Still queued -> buttons recover immediately.
			unconfirmed_withdrawal_destroy(uw)
			ordered_remove(&sh.unconfirmed_withdrawals, ui_idx)
			sh.effects.dirty = true
			continue
		}
		if len(uw.text) > 0 && user_counts[uw.text] > uw.prior_user_matches + consumed[uw.text] {
			// Case 2: Delivered to the transcript -> do not duplicate into draft.
			consumed[uw.text] = consumed[uw.text] + 1
			unconfirmed_withdrawal_destroy(uw)
			ordered_remove(&sh.unconfirmed_withdrawals, ui_idx)
			sh.effects.dirty = true
			continue
		}
		// Case 3: Gone from queue and not delivered -> put back so no user text is lost.
		sid_tmp := strings.clone(uw.session_id, context.temp_allocator)
		txt_tmp := len(uw.text) > 0 ? strings.clone(uw.text, context.temp_allocator) : ""
		unconfirmed_withdrawal_destroy(uw)
		ordered_remove(&sh.unconfirmed_withdrawals, ui_idx)
		if len(txt_tmp) > 0 {
			shell_record_taken_back_draft(sh, store, sid_tmp, txt_tmp, focus_composer = false)
			restored_any = true
		}
		sh.effects.dirty = true
	}

	if restored_any {
		shell_show_toast(sh, shell_tr(sh, .Composer_Queued_Unconfirmed), 0)
	}
}

shell_clear_transcript_caches :: proc(sh: ^Shell) {
	for k, ec in sh.md_caches {
		if ec != nil {
			md_entry_cache_destroy(ec)
			free(ec)
		}
		delete(k)
	}
	clear(&sh.md_caches)
	for k, pc in sh.plain_wrap_caches {
		if pc != nil {
			plain_wrap_cache_destroy(pc)
			free(pc)
		}
		delete(k)
	}
	clear(&sh.plain_wrap_caches)
	for k in sh.md_table_scroll_x {
		delete(k)
	}
	clear(&sh.md_table_scroll_x)
	md_table_hscroll_drag_clear(&sh.md_table_drag)
	md_pressed_link_clear(&sh.md_pressed_link)
}

shell_get_table_scroll_x :: proc(sh: ^Shell, key: string, max_sx: f32) -> f32 {
	if len(key) == 0 || max_sx <= 0.0 do return 0.0
	if cur, ok := sh.md_table_scroll_x[key]; ok {
		return clamp(cur, 0.0, max_sx)
	}
	return 0.0
}

shell_set_table_scroll_x :: proc(sh: ^Shell, key: string, val: f32) {
	if len(key) == 0 do return
	clamped := max(0.0, val)
	if _, ok := sh.md_table_scroll_x[key]; ok {
		sh.md_table_scroll_x[key] = clamped
		return
	}
	sh.md_table_scroll_x[strings.clone(key)] = clamped
}

shell_md_stats_reset :: proc(sh: ^Shell) {
	sh.md_stats = {}
}

shell_open_external :: proc(sh: ^Shell, url: string) {
	safe, ok := md_safe_href(url, context.allocator)
	if !ok do return
	if len(sh.effects.open_external_url) > 0 {
		delete(sh.effects.open_external_url)
	}
	sh.effects.open_external_url = safe
	sh.effects.dirty = true
}

shell_get_md_cache :: proc(sh: ^Shell, entry_key: string) -> ^Md_Entry_Cache {
	if ec, ok := sh.md_caches[entry_key]; ok {
		return ec
	}
	ec := new(Md_Entry_Cache)
	sh.md_caches[strings.clone(entry_key)] = ec
	return ec
}

shell_get_plain_wrap_cache :: proc(sh: ^Shell, cache_key: string) -> ^Plain_Wrap_Cache {
	if pc, ok := sh.plain_wrap_caches[cache_key]; ok {
		return pc
	}
	pc := new(Plain_Wrap_Cache)
	sh.plain_wrap_caches[strings.clone(cache_key)] = pc
	return pc
}

shell_prune_transcript_caches :: proc(sh: ^Shell, store: ^proto.Stream_Store, prune_missing: bool) {
	cur_sess := len(store.transcript_session) > 0 ? store.transcript_session : store.active_session_id
	if cur_sess != sh.md_cache_session {
		shell_clear_transcript_caches(sh)
		if len(sh.md_cache_session) > 0 {
			delete(sh.md_cache_session)
			sh.md_cache_session = ""
		}
		if len(cur_sess) > 0 {
			sh.md_cache_session = strings.clone(cur_sess)
		}
		return
	}
	if !prune_missing do return
	if len(sh.md_caches) == 0 && len(sh.plain_wrap_caches) == 0 do return

	live_md := make(map[string]bool, len(store.transcript_entries) + 1, context.temp_allocator)
	live_plain := make(map[string]bool, len(store.transcript_entries) * 2 + 1, context.temp_allocator)
	for e, idx in store.transcript_entries {
		ek := len(e.id) > 0 ? e.id : fmt.tprintf("__idx_%d", idx)
		if e.role == "user" {
			live_plain[fmt.tprintf("u:%s", ek)] = true
		} else if e.role == "tool" {
			if len(e.text) > 0 do live_plain[fmt.tprintf("t:%s", ek)] = true
		} else {
			if len(e.text) > 0 do live_md[ek] = true
			if len(e.thinking) > 0 do live_plain[fmt.tprintf("k:%s", ek)] = true
		}
	}

	stale_md := make([dynamic]string, 0, 4, context.temp_allocator)
	for k in sh.md_caches {
		if !live_md[k] do append(&stale_md, k)
	}
	for k in stale_md {
		if ec, ok := sh.md_caches[k]; ok {
			if ec != nil {
				md_entry_cache_destroy(ec)
				free(ec)
			}
			delete_key(&sh.md_caches, k)
			delete(k)
		}
	}

	stale_plain := make([dynamic]string, 0, 4, context.temp_allocator)
	for k in sh.plain_wrap_caches {
		if !live_plain[k] do append(&stale_plain, k)
	}
	for k in stale_plain {
		if pc, ok := sh.plain_wrap_caches[k]; ok {
			if pc != nil {
				plain_wrap_cache_destroy(pc)
				free(pc)
			}
			delete_key(&sh.plain_wrap_caches, k)
			delete(k)
		}
	}

	stale_tbl := make([dynamic]string, 0, 4, context.temp_allocator)
	for k in sh.md_table_scroll_x {
		colon := strings.last_index_byte(k, ':')
		ek := colon > 0 ? k[:colon] : k
		if !live_md[ek] do append(&stale_tbl, k)
	}
	for k in stale_tbl {
		if sh.md_table_drag.active && sh.md_table_drag.key == k {
			md_table_hscroll_drag_clear(&sh.md_table_drag)
		}
		delete_key(&sh.md_table_scroll_x, k)
		delete(k)
	}
}

Active_Text_Target :: enum u8 {
	None = 0,
	Menu_Search,
	Palette,
	Inbox_Answer,
	Composer,
}

shell_clear_transcript_jump :: proc(sh: ^Shell) {
	sh.pending_jump.active = false
	if len(sh.pending_jump.session_id) > 0 {
		delete(sh.pending_jump.session_id)
		sh.pending_jump.session_id = ""
	}
	if len(sh.pending_jump.conversation) > 0 {
		delete(sh.pending_jump.conversation)
		sh.pending_jump.conversation = ""
	}
	if len(sh.pending_jump.entry_id) > 0 {
		delete(sh.pending_jump.entry_id)
		sh.pending_jump.entry_id = ""
	}
}

shell_clear_transcript_anchors :: proc(sh: ^Shell) {
	for a in sh.transcript_anchors {
		if len(a.anchor) > 0 do delete(a.anchor)
	}
	clear(&sh.transcript_anchors)
}

shell_reset_transcript_scroll :: proc(sh: ^Shell) {
	sh.transcript_scroll_mode = .Follow_Bottom
	sh.transcript_scroll_reset_next = true
	sh.transcript_glide_pending = false
	sh.transcript_glide_from_y = 0
	sh.transcript_glide_start_s = 0
	sh.transcript_stb_alpha = 0
	sh.transcript_stb_target = 0
	sh.transcript_stb_start_alpha = 0
	sh.transcript_stb_anim_start_s = 0
	sh.transcript_wheel_dy_frame = 0
	sh.transcript_reader_scrolled_dn = false
	sh.transcript_wheel_easing_to_bottom = false
	sh.transcript_pre_layout_target_y = 0
	sh.transcript_was_dragging_sb = false
	sh.transcript_was_dragging_sel = false
	sh.transcript_sel_started_at_bottom = false
	sh.transcript_sel_scrolled = false
	sh.transcript_prev_scroll_y = 0
	shell_clear_transcript_anchors(sh)
}

shell_start_transcript_glide :: proc(sh: ^Shell, now_s: f64) {
	shell_clear_transcript_jump(sh)
	sh.transcript_glide_pending = true
	sh.transcript_glide_start_s = now_s
	sh.transcript_reader_scrolled_dn = false
	sh.effects.dirty = true
}

@(private)
shell_capture_transcript_anchors :: proc(sh: ^Shell, sb: ^UI_Box) {
	if len(sh.transcript_rows) == 0 || sb == nil || rect_is_empty(sb.rect) do return
	shell_clear_transcript_anchors(sh)
	view_top := sb.rect.y0
	for row in sh.transcript_rows {
		if row.box == nil do continue
		if row.box.rect.y1 <= view_top + 0.5 do continue
		append(&sh.transcript_anchors, Transcript_Anchor_Entry{
			anchor = strings.clone(row.anchor),
			top_dp = row.box.rect.y0 - view_top,
		})
		if len(sh.transcript_anchors) >= TRANSCRIPT_KEPT_ANCHORS do break
	}
}

// C8 + C9: Synchronizes transcript scroll position on the SAME frame after `ui_layout`
// (follow-bottom pinning, reader-anchor preservation, 300ms glide, B7 jump, and C9 button).
@(private)
shell_sync_transcript_scroll :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	sb := sh.transcript_scroll_box
	if sb == nil || rect_is_empty(sb.rect) {
		sh.transcript_wheel_dy_frame = 0
		return
	}

	if sh.transcript_scroll_reset_next {
		sh.transcript_scroll_reset_next = false
		ui_shift_scroll_children_y(sb, 0.0)
		sb.scroll_target.y = 0.0
	}

	vh := rect_h(sb.rect)
	max_sy := max(0.0, sb.view_bounds.y - vh)
	dragging_sb := ui_key_eq(sh.ui.scrollbar_drag_key, sb.key)
	dragging_sel := sh.selection.dragging && sh.selection.region == .Transcript && sh.ui.mouse_down[1] && !sh.ui.mouse_released[1]

	// 1. Newly triggered C9 Scroll-to-Bottom click
	if sh.transcript_glide_pending {
		sh.transcript_glide_pending = false
		sh.transcript_wheel_easing_to_bottom = false
		if sh.ui.animations_disabled || sh.ui.disable_animations_this_frame || sh.ui.in_live_resize {
			ui_shift_scroll_children_y(sb, max_sy)
			sb.scroll_target.y = sb.scroll.y
			sh.transcript_scroll_mode = .Follow_Bottom
		} else {
			// If more than one viewport away from bottom, jump to one viewport away first (glide.ts).
			from := max(sb.scroll.y, max(0.0, max_sy - vh))
			sh.transcript_glide_from_y = from
			sh.transcript_glide_start_s = now_s
			sh.transcript_scroll_mode = .Glide_To_Bottom
			ui_shift_scroll_children_y(sb, from)
			sb.scroll_target.y = sb.scroll.y
			if abs(max_sy - sb.scroll.y) <= 0.25 {
				ui_shift_scroll_children_y(sb, max_sy)
				sb.scroll_target.y = sb.scroll.y
				sh.transcript_scroll_mode = .Follow_Bottom
			} else {
				sh.ui.animating = true
			}
		}
	} else if sh.pending_jump.active &&
	   store.route_kind == .Coding_Session &&
	   store.active_session_id == sh.pending_jump.session_id &&
	   proto.store_topic_status(store, .Transcript_Entries) == .Ready &&
	   store.transcript_session == sh.pending_jump.session_id {
		// 2. B7 Open-in-Session jump: counts as reader's place, or Follow_Bottom if at bottom.
		new_sy := max_sy
		if sh.pending_jump_target_box != nil {
			target_content_y := (sh.pending_jump_target_box.rect.y0 - sb.rect.y0) + sb.scroll.y
			new_sy = clamp(target_content_y - 24.0, 0.0, max_sy)
		}
		ui_shift_scroll_children_y(sb, new_sy)
		sb.scroll_target.y = sb.scroll.y
		shell_clear_transcript_jump(sh)
		sh.transcript_scroll_mode = (max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP) ? .Follow_Bottom : .Reader_Place
		sh.transcript_reader_scrolled_dn = false
		sh.transcript_wheel_easing_to_bottom = false
	} else if dragging_sel {
		// D7/E5: Pause transcript follow-bottom during active text drag selection.
		// Track whether the viewport actually scrolled while dragging.
		if abs(sb.scroll.y - sh.transcript_prev_scroll_y) > 0.5 {
			sh.transcript_sel_scrolled = true
		}
		sh.transcript_wheel_easing_to_bottom = false
		if sh.transcript_scroll_mode == .Glide_To_Bottom {
			sh.transcript_scroll_mode = .Reader_Place
		}
		sh.transcript_was_dragging_sel = true
	} else if sh.transcript_was_dragging_sel {
		// D7/E5: After text drag release, resume Follow_Bottom on the SAME frame if the drag
		// started in Follow_Bottom without scrolling; otherwise re-evaluate the C8 bottom rule.
		sh.transcript_was_dragging_sel = false
		sh.transcript_wheel_easing_to_bottom = false
		resume_follow := (sh.transcript_sel_started_at_bottom && !sh.transcript_sel_scrolled) ||
		                 (max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP)
		sh.transcript_sel_started_at_bottom = false
		sh.transcript_sel_scrolled = false
		if resume_follow {
			sh.transcript_scroll_mode = .Follow_Bottom
			ui_shift_scroll_children_y(sb, max_sy)
			sb.scroll_target.y = sb.scroll.y
		} else {
			sh.transcript_scroll_mode = .Reader_Place
		}
	} else if dragging_sb {
		// 3. Mouse holding scrollbar thumb: never rewrite scroll position; detect upward drag.
		sh.transcript_wheel_easing_to_bottom = false
		if sh.transcript_scroll_mode == .Glide_To_Bottom {
			sh.transcript_scroll_mode = .Reader_Place
		} else if sh.transcript_scroll_mode == .Follow_Bottom && max_sy > TRANSCRIPT_AT_END_DP && sb.scroll.y < sh.transcript_prev_scroll_y - 0.5 {
			sh.transcript_scroll_mode = .Reader_Place
		}
		sh.transcript_was_dragging_sb = true
	} else if sh.transcript_was_dragging_sb {
		// 4. Scrollbar thumb released: resume Follow_Bottom if within 4dp of end.
		sh.transcript_was_dragging_sb = false
		sh.transcript_wheel_easing_to_bottom = false
		if max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP {
			sh.transcript_scroll_mode = .Follow_Bottom
			ui_shift_scroll_children_y(sb, max_sy)
			sb.scroll_target.y = sb.scroll.y
		} else {
			sh.transcript_scroll_mode = .Reader_Place
		}
	} else {
		switch sh.transcript_scroll_mode {
		case .Follow_Bottom:
			// Pin to exact bottom on the SAME frame (no easing, no stale-position frame).
			sh.transcript_wheel_easing_to_bottom = false
			ui_shift_scroll_children_y(sb, max_sy)
			sb.scroll_target.y = sb.scroll.y

		case .Glide_To_Bottom:
			sh.transcript_wheel_easing_to_bottom = false
			if sh.ui.animations_disabled || sh.ui.disable_animations_this_frame || sh.ui.in_live_resize {
				ui_shift_scroll_children_y(sb, max_sy)
				sb.scroll_target.y = sb.scroll.y
				sh.transcript_scroll_mode = .Follow_Bottom
			} else {
				elapsed := max(0.0, now_s - sh.transcript_glide_start_s)
				t := clamp(f32(elapsed / TRANSCRIPT_GLIDE_DUR_S), 0.0, 1.0)
				eased := ease_out_cubic(t)
				cur_y := sh.transcript_glide_from_y + (max_sy - sh.transcript_glide_from_y) * eased
				ui_shift_scroll_children_y(sb, cur_y)
				sb.scroll_target.y = sb.scroll.y
				if t >= 1.0 || abs(max_sy - sb.scroll.y) < 0.25 {
					ui_shift_scroll_children_y(sb, max_sy)
					sb.scroll_target.y = sb.scroll.y
					sh.transcript_scroll_mode = .Follow_Bottom
				} else {
					sh.ui.animating = true
				}
			}

		case .Reader_Place:
			// D4: Do not jump to bottom when downward wheel target lands within 4dp of end;
			// let wheel easing finish first while chasing any bottom growth in the meantime.
			if sh.transcript_wheel_dy_frame < -0.001 && max_sy - sb.scroll_target.y <= TRANSCRIPT_AT_END_DP {
				sh.transcript_wheel_easing_to_bottom = true
			}

			// D1: Compute the reader's new scroll position directly from
			// (anchor's new content Y - its prior viewport offset), then clamp to [0, max_sy],
			// preserving any unfinished wheel easing distance (never double-applying layout's clamp).
			rem_ease := sh.transcript_pre_layout_target_y - sh.transcript_prev_scroll_y
			anchor_found := false
			for saved in sh.transcript_anchors {
				for row in sh.transcript_rows {
					if row.anchor != saved.anchor || row.box == nil do continue
					anchor_content_y := (row.box.rect.y0 - sb.rect.y0) + sb.scroll.y
					old_anchor_content_y := saved.top_dp + sh.transcript_prev_scroll_y
					delta_content_y := anchor_content_y - old_anchor_content_y
					if abs(delta_content_y) >= 0.5 {
						base_sy := clamp(anchor_content_y - saved.top_dp, 0.0, max_sy)
						target_sy := clamp(base_sy + rem_ease, 0.0, max_sy)
						sb.scroll_target.y = target_sy
						new_sy := base_sy
						if sh.ui.disable_animations_this_frame {
							new_sy = target_sy
						} else if abs(target_sy - base_sy) > 1e-3 {
							next_y, active := step_continuous(base_sy, target_sy, 16.0, sh.ui.dt_s)
							new_sy = next_y
							if active do sh.ui.animating = true
						} else {
							new_sy = target_sy
						}
						ui_shift_scroll_children_y(sb, new_sy)
					}
					anchor_found = true
					break
				}
				if anchor_found do break
			}

			if sh.transcript_wheel_easing_to_bottom {
				sb.scroll_target.y = max_sy
				if sh.ui.disable_animations_this_frame {
					ui_shift_scroll_children_y(sb, max_sy)
					sb.scroll_target.y = sb.scroll.y
				} else if abs(sb.scroll_target.y - sb.scroll.y) > 1e-3 {
					if abs(sb.scroll.y - sh.transcript_prev_scroll_y) < 1e-4 {
						next_y, active := step_continuous(sb.scroll.y, max_sy, 16.0, sh.ui.dt_s)
						ui_shift_scroll_children_y(sb, next_y)
						if active do sh.ui.animating = true
					} else {
						sh.ui.animating = true
					}
				}
				if abs(sb.scroll_target.y - sb.scroll.y) <= 1e-3 {
					sh.transcript_wheel_easing_to_bottom = false
					sh.transcript_reader_scrolled_dn = false
					if max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP {
						sh.transcript_scroll_mode = .Follow_Bottom
						ui_shift_scroll_children_y(sb, max_sy)
						sb.scroll_target.y = sb.scroll.y
					}
				}
			} else if sh.transcript_reader_scrolled_dn && abs(sb.scroll_target.y - sb.scroll.y) <= 1e-3 {
				sh.transcript_reader_scrolled_dn = false
				if max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP {
					sh.transcript_scroll_mode = .Follow_Bottom
					ui_shift_scroll_children_y(sb, max_sy)
					sb.scroll_target.y = sb.scroll.y
				}
			}
		}
	}

	sh.transcript_prev_scroll_y = sb.scroll.y
	sh.transcript_wheel_dy_frame = 0
	shell_capture_transcript_anchors(sh, sb)

	// C9: Sync Scroll-to-Bottom button visibility, 100ms fade alpha, and bottom-center rect.
	away := sh.transcript_scroll_mode == .Reader_Place && max_sy > TRANSCRIPT_AT_END_DP && (max_sy - sb.scroll.y) > TRANSCRIPT_AT_END_DP
	target_a: f32 = away ? 1.0 : 0.0
	if sh.ui.animations_disabled || sh.ui.disable_animations_this_frame {
		sh.transcript_stb_alpha = target_a
		sh.transcript_stb_target = target_a
		sh.transcript_stb_start_alpha = target_a
	} else {
		if target_a != sh.transcript_stb_target {
			sh.transcript_stb_start_alpha = sh.transcript_stb_alpha
			sh.transcript_stb_target = target_a
			sh.transcript_stb_anim_start_s = now_s
		}
		if abs(sh.transcript_stb_alpha - sh.transcript_stb_target) > 1e-3 {
			elapsed := max(0.0, now_s - sh.transcript_stb_anim_start_s)
			t := clamp(f32(elapsed / POPUP_REVEAL_DURATION_S), 0.0, 1.0)
			if t >= 1.0 {
				sh.transcript_stb_alpha = sh.transcript_stb_target
			} else {
				sh.transcript_stb_alpha = sh.transcript_stb_start_alpha + (sh.transcript_stb_target - sh.transcript_stb_start_alpha) * ease_out_cubic(t)
				sh.ui.animating = true
			}
		} else {
			sh.transcript_stb_alpha = sh.transcript_stb_target
		}
	}

	if stb := sh.transcript_stb_btn; stb != nil {
		cx := (sb.rect.x0 + sb.rect.x1) * 0.5
		by1 := sh.transcript_has_dock ? (sb.rect.y1 - 40.0) : (sb.rect.y1 - 8.0)
		stb.rect = Rect{math.round(cx - 14.0), math.round(by1 - 28.0), math.round(cx + 14.0), math.round(by1)}
		stb.computed_size = {28.0, 28.0}
		stb.scissor_rect = sb.scissor_rect
		if sh.transcript_stb_alpha <= 0.001 || vh < 48.0 {
			stb.flags += {.Hidden}
			stb.role = .None
		} else {
			stb.flags -= {.Hidden}
			stb.style.opacity = sh.transcript_stb_alpha
			if away {
				stb.flags -= {.No_Touchy}
				stb.role = .Button
			} else {
				stb.flags += {.No_Touchy}
				stb.role = .None
			}
		}
		ui_invalidate_occlusion_cache(&sh.ui)
	}

	// S6-B B9 / S6-C C1: Position 64dp bottom fade (leaving 1dp on left for pane border and 10dp on right for scrollbar) and floating Dock (8dp above Composer top) on the same frame.
	if fade := sh.transcript_fade_box; fade != nil {
		fade_h := min(f32(64.0), vh)
		fade_x0 := min(sb.rect.x1, sb.rect.x0 + 1.0)
		fade_x1 := max(fade_x0, sb.rect.x1 - 10.0)
		fade.rect = Rect{fade_x0, sb.rect.y1 - fade_h, fade_x1, sb.rect.y1}
		fade.computed_size = {rect_w(fade.rect), rect_h(fade.rect)}
		fade.scissor_rect = sb.scissor_rect
	}
	if dock_outer := sh.transcript_dock_outer; dock_outer != nil {
		target_y0 := math.round(sb.rect.y1 - 8.0 - 24.0)
		dy := target_y0 - dock_outer.rect.y0
		ui_shift_box_y_and_clip(dock_outer, dy, sb.scissor_rect)
		ui_invalidate_occlusion_cache(&sh.ui)
	}
}

@(private)
ui_shift_box_y_and_clip :: proc(box: ^UI_Box, dy: f32, clip: Rect) {
	if box == nil do return
	box.rect.y0 += dy
	box.rect.y1 += dy
	box.scissor_rect = rect_intersect(box.scissor_rect, clip)
	for c := box.first_child; c != nil; c = c.next {
		ui_shift_box_y_and_clip(c, dy, clip)
	}
}

// Opens Session Info on `tab`, reusing an existing Session Info tab if already open.
shell_open_session_info_tab :: proc(sh: ^Shell, tab: Session_Info_Tab) {
	sh.session_info_tab = tab
	panes_open_tab(&sh.panes, .Session_Info)
	sh.panes.zoomed = false
	sh.effects.dirty = true
}

// A6: Single entry point whenever Odin actively discards an in-progress IME composition.
// Clears Odin's preedit state and requests the host to cancel the OS IME without committing.
shell_cancel_ime_composition :: proc(sh: ^Shell, notify_host: bool = true) -> bool {
	was_composing := shell_is_ime_composing(sh)
	ime.composition_destroy(&sh.ime_comp)
	if was_composing {
		if notify_host {
			sh.effects.ime_cancel = true
		}
		sh.effects.dirty = true
	}
	return was_composing
}

shell_focus_inbox_answer :: proc(sh: ^Shell, req_id: string) {
	if len(req_id) == 0 do return
	if sh.focused_answer_request_id != req_id {
		shell_cancel_ime_composition(sh)
		if len(sh.focused_answer_request_id) > 0 do delete(sh.focused_answer_request_id)
		sh.focused_answer_request_id = strings.clone(req_id)
	}
	sh.composer_focused = false
	sh.composer_restore_focus = false
	sh.effects.dirty = true
}

shell_blur_inbox_answer :: proc(sh: ^Shell) {
	if len(sh.focused_answer_request_id) == 0 do return
	delete(sh.focused_answer_request_id)
	sh.focused_answer_request_id = ""
	shell_cancel_ime_composition(sh)
	sh.effects.dirty = true
}

@(private)
shell_focus_composer_or_arm_restore :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.window_focused && shell_composer_visible(sh, store) {
		sh.composer_focused = true
		sh.composer_restore_focus = false
	} else {
		sh.composer_focused = false
		sh.composer_restore_focus = true
	}
}

// X1 / X5: User voluntarily leaves a focused answer input (submit, Esc, option click, Decline, or page/session switch).
// Hands focus to Composer when visible, or arms `composer_restore_focus` until Composer becomes visible.
// No-op when no answer input currently holds focus so passive-loss state is never disturbed.
shell_leave_inbox_answer :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if len(sh.focused_answer_request_id) == 0 do return
	shell_blur_inbox_answer(sh)
	shell_focus_composer_or_arm_restore(sh, store)
}

shell_has_blocking_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	if sh.palette.open || sh.menu.open || sh.dropdown.open || sh.plugin_confirm_disable_self {
		return true
	}
	if store != nil && (store.route_kind == .Settings_Center || store.route_kind == .Account_Modal) {
		return true
	}
	return false
}

// D3: Populates the single shared overlay blocker list on `sh.ui` so wheel routing, scrollbars,
// transcript follow-bottom, table h-scroll, links, and selection all check the same rule.
shell_sync_overlay_blockers :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	ui_clear_overlay_blockers(&sh.ui)
	win_r := Rect{0, 0, sh.win_w, sh.win_h}
	if store != nil && store.route_kind == .Account_Modal {
		ui_push_overlay_blocker(&sh.ui, LAYER_MODAL, win_r)
	}
	if store != nil && store.route_kind == .Settings_Center {
		ui_push_overlay_blocker(&sh.ui, LAYER_SETTINGS, win_r)
	}
	if sh.plugin_confirm_disable_self {
		ui_push_overlay_blocker(&sh.ui, LAYER_MODAL, win_r)
	}
	if sh.palette.open {
		ui_push_overlay_blocker(&sh.ui, LAYER_COMMAND_PALETTE, win_r)
	}
	if sh.dropdown.open {
		ui_push_overlay_blocker(&sh.ui, LAYER_DROPDOWN, win_r)
	}
	if sh.menu.open {
		ui_push_overlay_blocker(&sh.ui, LAYER_CONTEXT_MENU, win_r)
	}
	if sh.mention_popup.open && !rect_is_empty(sh.mention_popup.rect) {
		ui_push_overlay_blocker(&sh.ui, LAYER_DROPDOWN, sh.mention_popup.rect)
	}
}

shell_is_ime_composing :: proc(sh: ^Shell) -> bool {
	return sh.ime_comp.active || len(sh.ime_comp.marked) > 0
}

shell_is_composer_composing :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	return shell_is_ime_composing(sh) && shell_active_text_target(sh, store) == .Composer
}

shell_is_inbox_answer_composing :: proc(sh: ^Shell, store: ^proto.Stream_Store, req_id: string) -> bool {
	return len(req_id) > 0 && shell_is_ime_composing(sh) && shell_active_text_target(sh, store) == .Inbox_Answer && sh.focused_answer_request_id == req_id
}

@(private)
shell_answer_request_valid_on_page :: proc(sh: ^Shell, store: ^proto.Stream_Store, req_id: string) -> (^Request_Draft, bool) {
	if store == nil || len(req_id) == 0 do return nil, false
	item, found := shell_find_inbox_waiting_item(store, req_id)
	if !found || !inbox_item_is_question(item) || !inbox_item_can_answer(item) || inbox_item_has_choices(item) {
		return nil, false
	}
	_, page_kind := proto.overlay_page_route(store, context.temp_allocator)
	visible := false
	if page_kind == .Inbox {
		visible = !sh.inbox_history_tab && sh.inbox_selected_id == item.id
	} else if page_kind == .Coding_Session {
		vp := shell_panes_visible(sh, store)
		visible = (.Chat in vp.mask) && len(store.active_session_id) > 0 && item.has_anchor && item.anchor.session == store.active_session_id
	}
	if !visible do return nil, false
	dec := shell_inbox_decline_state(sh, item.id)
	if dec == .Pending || dec == .Sending do return nil, false
	draft := shell_get_or_create_request_draft(sh, item.id)
	if draft == nil || draft.submit_state != .Idle do return nil, false
	return draft, true
}

shell_focused_answer_draft :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> (^Request_Draft, bool) {
	if store == nil || len(sh.focused_answer_request_id) == 0 do return nil, false
	if shell_has_blocking_overlay(sh, store) do return nil, false
	return shell_answer_request_valid_on_page(sh, store, sh.focused_answer_request_id)
}

shell_is_inbox_answer_focused :: proc(sh: ^Shell, store: ^proto.Stream_Store, req_id: string) -> bool {
	if len(req_id) == 0 || sh.focused_answer_request_id != req_id do return false
	_, ok := shell_focused_answer_draft(sh, store)
	return ok
}

// W4: Preserves `focused_answer_request_id` while a blocking overlay (palette/menu/dropdown/modal)
// is open on top of the page, blurring it only if the underlying request vanished, became
// unanswerable, or the underlying page/session changed.
shell_sync_answer_focus :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if len(sh.focused_answer_request_id) == 0 do return
	if _, valid := shell_answer_request_valid_on_page(sh, store, sh.focused_answer_request_id); !valid {
		shell_blur_inbox_answer(sh)
	}
}

shell_composer_visible :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	if store == nil do return false
	if shell_has_blocking_overlay(sh, store) do return false
	if store.route_kind == .Start_Project do return true
	if store.route_kind == .Coding_Session {
		vp := shell_panes_visible(sh, store)
		return .Chat in vp.mask
	}
	return false
}

shell_active_text_target :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> Active_Text_Target {
	if sh.menu.open && sh.menu.show_search do return .Menu_Search
	if sh.palette.open do return .Palette
	if shell_has_blocking_overlay(sh, store) do return .None
	if _, ok := shell_focused_answer_draft(sh, store); ok do return .Inbox_Answer
	// Y1: Window blur is not a text-input switch; keep Composer as the IME target while unfocused
	// when Composer held focus (`composer_restore_focus`) so late host commits still land in Composer.
	if (sh.composer_focused || (!sh.window_focused && sh.composer_restore_focus)) && shell_composer_visible(sh, store) do return .Composer
	return .None
}

@(private)
shell_text_target_id :: proc(sh: ^Shell, store: ^proto.Stream_Store, kind: Active_Text_Target, allocator := context.temp_allocator) -> string {
	switch kind {
	case .Inbox_Answer:
		return sh.focused_answer_request_id
	case .Composer:
		return current_draft_key(store, allocator)
	case .None, .Menu_Search, .Palette:
		return ""
	}
	return ""
}

// X4: Single place that detects active text input target changes and ends in-progress IME composition.
// Preserves active composition when the target is unchanged (e.g. C3 put-back while composing in Composer).
shell_sync_ime_target :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> (changed: bool, canceled_comp: bool) {
	next_kind := shell_active_text_target(sh, store)
	next_id := shell_text_target_id(sh, store, next_kind, context.temp_allocator)
	if next_kind == sh.ime_target_kind && next_id == sh.ime_target_id {
		return false, false
	}
	had_comp := shell_is_ime_composing(sh)
	if had_comp {
		shell_cancel_ime_composition(sh)
	}
	sh.ime_target_kind = next_kind
	if len(sh.ime_target_id) > 0 {
		delete(sh.ime_target_id)
		sh.ime_target_id = ""
	}
	if len(next_id) > 0 {
		sh.ime_target_id = strings.clone(next_id)
	}
	return true, had_comp
}

shell_sync_composer_visibility :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	shell_sync_answer_focus(sh, store)
	vis := shell_composer_visible(sh, store)
	if !vis {
		if sh.composer_focused {
			sh.composer_focused = false
			sh.composer_restore_focus = true
		}
	} else {
		if sh.composer_restore_focus && sh.window_focused && len(sh.focused_answer_request_id) == 0 {
			sh.composer_focused = true
			sh.composer_restore_focus = false
		}
	}
	shell_sync_ime_target(sh, store)
}

shell_clear_entry_folds :: proc(sh: ^Shell) {
	for k in sh.thinking_fold_overrides do delete(k)
	clear(&sh.thinking_fold_overrides)
	for k in sh.tool_fold_overrides do delete(k)
	clear(&sh.tool_fold_overrides)
}

shell_is_thinking_expanded :: proc(sh: ^Shell, entry_id: string) -> bool {
	if val, ok := sh.thinking_fold_overrides[entry_id]; ok {
		return val
	}
	return false
}

shell_set_thinking_expanded :: proc(sh: ^Shell, entry_id: string, expanded: bool) {
	if len(entry_id) == 0 do return
	if _, exists := sh.thinking_fold_overrides[entry_id]; exists {
		sh.thinking_fold_overrides[entry_id] = expanded
	} else {
		sh.thinking_fold_overrides[strings.clone(entry_id)] = expanded
	}
}

shell_is_tool_expanded :: proc(sh: ^Shell, entry_id, tool_status: string) -> bool {
	if val, ok := sh.tool_fold_overrides[entry_id]; ok {
		return val
	}
	return tool_status == "running" || tool_status == "error" || tool_status == "failed"
}

shell_set_tool_expanded :: proc(sh: ^Shell, entry_id: string, expanded: bool) {
	if len(entry_id) == 0 do return
	if _, exists := sh.tool_fold_overrides[entry_id]; exists {
		sh.tool_fold_overrides[entry_id] = expanded
	} else {
		sh.tool_fold_overrides[strings.clone(entry_id)] = expanded
	}
}

shell_set_git_scope :: proc(sh: ^Shell, store: ^proto.Stream_Store, scope: proto.Git_Scope) {
	changed := sh.git_scope != scope || len(sh.git_commit) > 0
	// S7-C C9: If the server's currently displayed effective scope & commit already match what was clicked
	// (e.g. Auto resolved to Uncommitted and the user clicks Uncommitted), remember the choice without
	// clearing data, flashing Loading, or resetting scroll.
	same_effective := store != nil &&
		proto.store_topic_showable(store, .Git_Status) &&
		store.git_status_state == .Normal &&
		store.git_has_actual_scope &&
		store.git_actual_scope == scope &&
		len(store.git_actual_commit) == 0
	sh.git_scope = scope
	if len(store.active_session_id) > 0 && scope != .Auto {
		if _, exists := sh.session_git_scopes[store.active_session_id]; exists {
			sh.session_git_scopes[store.active_session_id] = scope
		} else {
			sh.session_git_scopes[strings.clone(store.active_session_id)] = scope
		}
	}
	if changed {
		if len(sh.git_commit) > 0 {
			delete(sh.git_commit)
			sh.git_commit = ""
		}
		if !same_effective {
			changes_clear_jump(&sh.changes)
			changes_clear_anchor(&sh.changes)
			sh.changes.narrow_nav_has_choice = false
			sh.changes.narrow_nav_open = false
			proto.store_clear_topic_data(store, .Git_Status)
			if store.connected && store.hello_valid {
				store.topics[.Git_Status].status = .Loading
			}
		}
		sh.effects.dirty = true
	}
}

shell_set_git_commit :: proc(sh: ^Shell, store: ^proto.Stream_Store, commit: string) {
	if sh.git_commit == commit && (len(commit) == 0 || sh.git_scope == .Branch) do return
	same_effective := store != nil &&
		proto.store_topic_showable(store, .Git_Status) &&
		store.git_status_state == .Normal &&
		store.git_has_actual_scope &&
		store.git_actual_scope == .Branch &&
		store.git_actual_commit == commit
	if len(sh.git_commit) > 0 {
		delete(sh.git_commit)
		sh.git_commit = ""
	}
	if len(commit) > 0 {
		sh.git_commit = strings.clone(commit)
		sh.git_scope = .Branch
		if len(store.active_session_id) > 0 {
			if _, exists := sh.session_git_scopes[store.active_session_id]; exists {
				sh.session_git_scopes[store.active_session_id] = .Branch
			} else {
				sh.session_git_scopes[strings.clone(store.active_session_id)] = .Branch
			}
		}
	}
	if !same_effective {
		changes_clear_jump(&sh.changes)
		changes_clear_anchor(&sh.changes)
	}
	sh.effects.dirty = true
}

shell_on_git_status_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	changes_on_git_status_updated(sh, store)
}

// S7-C C11/C14: Switch Changes diff layout (Unified / Split). Run-scoped across all sessions,
// clears any active Diff selection or Diff caret anchor, keeps scroll anchor so C4 pins top line.
shell_set_changes_layout :: proc(sh: ^Shell, layout: Changes_Diff_Layout) {
	if sh == nil || sh.changes_layout == layout do return
	sh.changes_layout = layout
	if sh.selection.region == .Diff || (sh.selection.has_caret_anchor && sh.selection.caret_region == .Diff) {
		shell_clear_selection(sh)
	}
	sh.diff_select_all_eligible = false
	sh.effects.dirty = true
}

shell_tick_changes_dwell :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) -> int {
	sent := changes_tick_dwell_wakeup(sh, store, now_s)
	shell_sync_wakeup(sh, now_s)
	return sent
}

shell_has_non_changes_wakeup_due :: proc(sh: ^Shell, now_s: f64) -> bool {
	if sh.menu.open && sh.menu.scheduled_wakeup_at_s > 0 && now_s >= sh.menu.scheduled_wakeup_at_s do return true
	if sh.decline.state == .Pending && !sh.decline.needs_arm && sh.decline.deadline_s > 0 && now_s >= sh.decline.deadline_s do return true
	if sh.decline.state == .Not_Sent && sh.decline.toast_visible && !sh.decline.toast_needs_arm && sh.decline.toast_start_s > 0 && now_s >= sh.decline.toast_start_s + INBOX_NOT_SENT_TOAST_DURATION_S do return true
	if !decline_banner_visible(sh) && sh.toast_active && !sh.toast_needs_arm && sh.toast_duration_s > 0 && now_s >= sh.toast_start_s + sh.toast_duration_s do return true
	if sh.dock_pulse_active && sh.dock_pulse_next_wakeup_s > 0 && now_s >= sh.dock_pulse_next_wakeup_s do return true
	return false
}

shell_set_files_browse_path :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) {
	// S7-B B3: Changing root cancels any in-flight or failed symlink lookup.
	files_tree_clear_link(&sh.files_tree)
	if sh.files_browse_path == path do return
	files_tree_clear_saved_tree_scroll(&sh.files_tree)
	if len(sh.files_browse_path) > 0 {
		delete(sh.files_browse_path)
		sh.files_browse_path = ""
	}
	if len(path) > 0 {
		sh.files_browse_path = strings.clone(path)
	}
	proto.store_clear_topic_data(store, .Files_Tree)
	if store.connected && store.hello_valid {
		store.topics[.Files_Tree].status = .Loading
	}
	sh.effects.dirty = true
}

shell_set_selected_file_name :: proc(sh: ^Shell, name: string) {
	if sh.selected_file_name == name do return
	if len(sh.selected_file_name) > 0 {
		delete(sh.selected_file_name)
		sh.selected_file_name = ""
	}
	if len(name) > 0 {
		sh.selected_file_name = strings.clone(name)
	}
}

shell_request_file_read :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string, preserve_existing: bool = false) -> bool {
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return false
	}
	if len(store.active_session_id) == 0 || len(path) == 0 do return false
	// S7-B B3 + D3: Opening another file cancels any in-flight or failed symlink lookup and
	// invalidates the previous file's saved viewer scroll position.
	if !preserve_existing {
		files_tree_clear_link(&sh.files_tree)
		if sh.files_tree.has_saved_viewer_scroll && sh.files_tree.saved_viewer_scroll_path != path {
			files_tree_clear_saved_viewer_scroll(&sh.files_tree)
		}
	}
	emit_transport_msg(sh, proto.build_call_files_read(store, store.active_session_id, path, preserve_existing))
	sh.effects.dirty = true
	return true
}

shell_request_file_info :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) -> bool {
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return false
	}
	if len(store.active_session_id) == 0 || len(path) == 0 do return false
	frame := proto.build_call_files_info(store, store.active_session_id, path)
	cid := proto.last_pending_call_id(store)
	files_tree_clear_link(&sh.files_tree)
	sh.files_tree.link_call_id = strings.clone(cid)
	sh.files_tree.link_session_id = strings.clone(store.active_session_id)
	sh.files_tree.link_path = strings.clone(path)
	emit_transport_msg(sh, frame)
	sh.effects.dirty = true
	return true
}

shell_toggle_files_hidden :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	sh.files_show_hidden = !sh.files_show_hidden
	// Keep old root & expanded folder contents on screen until the new snapshot arrives.
	_ = store
	sh.effects.dirty = true
}

shell_refresh_files_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if store == nil do return
	shell_request_topic_retry(sh, .Files_Tree)
	if store.connected && store.hello_valid && len(store.active_session_id) > 0 {
		if sh.files_tree.link_failed && len(sh.files_tree.link_path) > 0 {
			// S7-B B3: Refresh retries a failed symlink lookup.
			retry_path := strings.clone(sh.files_tree.link_path, context.temp_allocator)
			_ = shell_request_file_info(sh, store, retry_path)
		} else if store.open_file_status == .Ready && len(store.open_file_path) > 0 && store.open_file_session == store.active_session_id {
			_ = shell_request_file_read(sh, store, store.open_file_path, preserve_existing = true)
		} else if store.open_file_status == .Failed && len(store.open_file_req_path) > 0 {
			_ = shell_request_file_read(sh, store, store.open_file_req_path, preserve_existing = false)
		}
	}
	sh.effects.dirty = true
}

shell_on_files_tree_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store, is_snapshot: bool) {
	files_tree_on_root_updated(sh, store, is_snapshot)
}

@(private)
shell_sync_coding_session_state :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if store == nil do return
	if store.route_kind == .Settings_Center || store.route_kind == .Account_Modal do return
	cur := store.active_session_id
	if len(cur) == 0 || cur == sh.last_coding_session_id do return

	// Save outgoing session's explicit git scope before switching (only if user chose one).
	if len(sh.last_coding_session_id) > 0 {
		if sh.git_scope != .Auto {
			if _, exists := sh.session_git_scopes[sh.last_coding_session_id]; exists {
				sh.session_git_scopes[sh.last_coding_session_id] = sh.git_scope
			} else {
				sh.session_git_scopes[strings.clone(sh.last_coding_session_id)] = sh.git_scope
			}
		}
		delete(sh.last_coding_session_id)
		sh.last_coding_session_id = ""
	}
	sh.last_coding_session_id = strings.clone(cur)

	// Restore incoming session's remembered explicit scope (defaulting to .Auto per B8).
	if saved, ok := sh.session_git_scopes[cur]; ok {
		sh.git_scope = saved
	} else {
		sh.git_scope = .Auto
	}

	// Reset per-session browse/changes state, files tree state, and entry fold overrides.
	if len(sh.files_browse_path) > 0 {
		delete(sh.files_browse_path)
		sh.files_browse_path = ""
	}
	if len(sh.selected_file_name) > 0 {
		delete(sh.selected_file_name)
		sh.selected_file_name = ""
	}
	files_tree_clear(&sh.files_tree)
	for &vc in sh.virtual_file {
		if len(vc.last_path) > 0 {
			delete(vc.last_path)
			vc.last_path = ""
		}
		vc.prev_scroll_y = 0
	}
	if sh.dropdown.open && sh.dropdown.kind == .Files_Path {
		dropdown_close(&sh.dropdown)
	}
	if len(sh.git_commit) > 0 {
		delete(sh.git_commit)
		sh.git_commit = ""
	}
	changes_clear_session(&sh.changes)
	shell_clear_entry_folds(sh)
	shell_clear_selection(sh)
	shell_reset_transcript_scroll(sh)
}

@(private)
shell_sync_palette_pending :: proc(sh: ^Shell, store: ^proto.Stream_Store, rebuild_if_open: bool = false) {
	sid := ""
	if sh.palette.open && len(sh.palette.target_session_id) > 0 {
		sid = sh.palette.target_session_id
	} else if store != nil {
		sid = store.active_session_id
	}
	next_pending := shell_is_model_switch_pending(sh, sid)
	next_forced := shell_rail_is_forced_mini(sh, store)
	m := shell_pane_layout_metrics(sh, store)
	in_coding := store != nil && store.route_kind == .Coding_Session
	next_split_r := in_coding && panes_can_split_active(&sh.panes, .Right, m)
	next_split_d := in_coding && panes_can_split_active(&sh.panes, .Bottom, m)
	changed := sh.palette.model_switch_pending != next_pending ||
		sh.palette.rail_collapsed != sh.rail_collapsed ||
		sh.palette.rail_forced_mini != next_forced ||
		sh.palette.can_split_right != next_split_r ||
		sh.palette.can_split_down != next_split_d
	sh.palette.model_switch_pending = next_pending
	sh.palette.rail_collapsed = sh.rail_collapsed
	sh.palette.rail_forced_mini = next_forced
	sh.palette.can_split_right = next_split_r
	sh.palette.can_split_down = next_split_d
	if rebuild_if_open && changed && sh.palette.open && store != nil {
		palette_rebuild_entries(&sh.palette, store, &sh.catalog, &sh.i18n)
		sh.effects.dirty = true
	}
}

@(private)
shell_open_palette :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, initial_page: Palette_Page = .Root, session_id: string = "") {
	sh.palette.rail_collapsed = sh.rail_collapsed
	sh.palette.rail_forced_mini = shell_rail_is_forced_mini(sh, store)
	m := shell_pane_layout_metrics(sh, store)
	in_coding := store != nil && store.route_kind == .Coding_Session
	sh.palette.can_split_right = in_coding && panes_can_split_active(&sh.panes, .Right, m)
	sh.palette.can_split_down = in_coding && panes_can_split_active(&sh.panes, .Bottom, m)
	sh.palette.model_switch_pending = shell_is_model_switch_pending(sh, len(session_id) > 0 ? session_id : (store != nil ? store.active_session_id : ""))
	palette_open(&sh.palette, now_s, sh.theme.id, store, &sh.catalog, &sh.i18n, initial_page, session_id)
}

@(private)
shell_session_exists_in_list :: proc(store: ^proto.Stream_Store, session_id: string) -> bool {
	if store == nil || len(session_id) == 0 do return false
	for row in store.sessions {
		if row.id == session_id && !row.archived do return true
	}
	return false
}

@(private)
shell_close_palette :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if !sh.palette.open do return
	shell_cancel_ime_composition(sh)
	restore_id := palette_close(&sh.palette)
	if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
	shell_sync_composer_visibility(sh, store)
	sh.effects.dirty = true
}

shell_on_sessions_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.palette.open && palette_current_page(&sh.palette) == .Rename_Session && sh.palette.rename_independent {
		if !shell_session_exists_in_list(store, sh.palette.target_session_id) {
			shell_close_palette(sh, store)
		}
	}
}

shell_on_route_or_session_changed :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	sh.chord_prefix_active = false
	shell_sync_coding_session_state(sh, store)
	shell_prune_transcript_caches(sh, store, prune_missing = false)
	shell_sync_composer_draft(sh, store)
	// X5: Switching underlying page or session blurs any focused answer input as a voluntary leave;
	// overlays (Settings / Account) keep the same underlying page and do NOT blur it.
	page_route, page_kind := proto.overlay_page_route(store, context.temp_allocator)
	page_session := ""
	if page_kind == .Coding_Session {
		rt := proto.resolve_coding_route_target_for(store, page_route, page_kind)
		page_session = rt.kind == .Session ? rt.id : store.active_session_id
	}
	if page_kind != sh.last_answer_page_kind || page_session != sh.last_answer_page_session {
		if len(sh.focused_answer_request_id) > 0 {
			shell_leave_inbox_answer(sh, store)
		} else if !sh.composer_focused && !sh.composer_restore_focus {
			// Y2: Passive unfocused state only applies to the current page/session;
			// navigating to a different underlying page or session restores Composer focus when visible.
			shell_focus_composer_or_arm_restore(sh, store)
		}
		sh.last_answer_page_kind = page_kind
		if len(sh.last_answer_page_session) > 0 {
			delete(sh.last_answer_page_session)
			sh.last_answer_page_session = ""
		}
		if len(page_session) > 0 {
			sh.last_answer_page_session = strings.clone(page_session)
		}
	}
	shell_sync_composer_visibility(sh, store)
	// W9: Re-entering Inbox from another page selects the first waiting request instead of staying on a previously settled item.
	on_inbox := page_kind == .Inbox
	if on_inbox && !sh.was_on_inbox {
		if !sh.inbox_history_tab && shell_find_inbox_waiting_idx(store, sh.inbox_selected_id) < 0 {
			if len(store.inbox_waiting) > 0 {
				shell_set_inbox_selected_id(sh, store.inbox_waiting[0].id)
			} else {
				if len(sh.inbox_selected_id) > 0 {
					delete(sh.inbox_selected_id)
					sh.inbox_selected_id = ""
				}
				sh.inbox_selection_cleared = false
			}
		}
	}
	sh.was_on_inbox = on_inbox
	if sh.pending_jump.active {
		if store.route_kind != .Coding_Session || store.active_session_id != sh.pending_jump.session_id {
			shell_clear_transcript_jump(sh)
		}
	}
	// Close session-scoped Composer dropdowns when leaving the session they were opened for.
	if sh.dropdown.open && (sh.dropdown.kind == .Model || sh.dropdown.kind == .Thinking_Level) {
		if store.route_kind != .Coding_Session || sh.dropdown.session_id != store.active_session_id {
			dropdown_close(&sh.dropdown)
			sh.effects.dirty = true
		}
	}
	// S6-C C6: Always close mention popup when switching route or session (late results for old session are discarded).
	if sh.mention_popup.open {
		if store.route_kind != .Coding_Session || sh.mention_popup.session_id != store.active_session_id {
			mention_popup_close(&sh.mention_popup, dismiss_trigger = false)
			sh.mention_popup.has_dismissed_trigger = false
			sh.effects.dirty = true
		}
	} else {
		sh.mention_popup.has_dismissed_trigger = false
	}
	// V1: Close session-scoped Command Palette subpages on route/session change.
	// Right-click rename for another session stays open while that session remains in the list.
	if sh.palette.open {
		pg := palette_current_page(&sh.palette)
		if pg == .Change_Model || pg == .Thinking_Level || pg == .Compact_Context || pg == .Rename_Session {
			if pg == .Rename_Session && sh.palette.rename_independent {
				if !shell_session_exists_in_list(store, sh.palette.target_session_id) {
					shell_close_palette(sh, store)
				}
			} else if store.route_kind != .Coding_Session || sh.palette.target_session_id != store.active_session_id {
				shell_close_palette(sh, store)
			}
		}
	}
	shell_sync_palette_pending(sh, store, rebuild_if_open = true)
	// The disable-self confirmation belongs to the Plugins page; leaving the page dismisses it unanswered.
	if sh.plugin_confirm_disable_self && page_kind != .Plugins_Page {
		sh.plugin_confirm_disable_self = false
	}
}

shell_is_model_switch_pending :: proc(sh: ^Shell, session_id: string) -> bool {
	if len(session_id) == 0 do return false
	for _, sid in sh.model_switch_calls {
		if sid == session_id do return true
	}
	return false
}

shell_is_compacting :: proc(sh: ^Shell, session_id: string) -> bool {
	if len(session_id) == 0 do return false
	for _, sid in sh.compact_calls {
		if sid == session_id do return true
	}
	return false
}

shell_on_models_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.dropdown.open && (sh.dropdown.kind == .Model || sh.dropdown.kind == .Thinking_Level) {
		dropdown_refresh_models(&sh.dropdown, store, &sh.i18n)
	}
	if sh.palette.open {
		shell_sync_palette_pending(sh, store)
		if palette_refresh_models(&sh.palette, store, &sh.catalog, &sh.i18n) {
			shell_cancel_ime_composition(sh)
			shell_sync_composer_visibility(sh, store)
		}
	}
	sh.effects.dirty = true
}

// Reclaims accessibility node IDs of sessions that disappeared from `store.sessions`.
// IDs retired during frame F stay in `a11y_session_retiring_ids` until frame F+1 so a retired
// ID is NEVER reassigned to a different session within the same frame (D11).
@(private)
shell_reclaim_a11y_session_ids :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.a11y_session_last_sweep_frame == sh.ui.frame_index && sh.ui.frame_index > 0 {
		return
	}
	sh.a11y_session_last_sweep_frame = sh.ui.frame_index

	// Promote IDs retired in earlier frames into the reusable pool.
	for id in sh.a11y_session_retiring_ids {
		append(&sh.a11y_session_free_ids, id)
	}
	clear(&sh.a11y_session_retiring_ids)

	if len(sh.a11y_session_ids) == 0 do return

	live := make(map[string]bool, len(store.sessions) * 2 + 1, context.temp_allocator)
	for row in store.sessions {
		if len(row.id) > 0 {
			live[row.id] = true
		}
	}

	stale_keys := make([dynamic]string, context.temp_allocator)
	for sid in sh.a11y_session_ids {
		if !live[sid] {
			append(&stale_keys, sid)
		}
	}

	for sid in stale_keys {
		if _, exists := sh.a11y_session_ids[sid]; exists {
			k_owned, nid := delete_key(&sh.a11y_session_ids, sid)
			delete(k_owned)
			if _, rev_exists := sh.a11y_session_by_node[nid]; rev_exists {
				_, v_owned := delete_key(&sh.a11y_session_by_node, nid)
				delete(v_owned)
			}
			append(&sh.a11y_session_retiring_ids, nid)
		}
	}
}

// Stable ID-keyed a11y node allocation so list mutations between frame & action never hit the wrong row.
shell_a11y_id_for_session :: proc(sh: ^Shell, session_id: string) -> u64 {
	if len(session_id) == 0 do return 0
	if existing, ok := sh.a11y_session_ids[session_id]; ok {
		return existing
	}
	nid: u64 = 0
	if sh.next_a11y_session_node < a11y.NODE_INBOX_REJECT_BASE - 1000 {
		nid = sh.next_a11y_session_node
		sh.next_a11y_session_node += 1
	} else if len(sh.a11y_session_free_ids) > 0 {
		nid = pop(&sh.a11y_session_free_ids)
	} else {
		// All 1000 slots are either currently active or cooling down in the current frame.
		return 0
	}
	sh.a11y_session_ids[strings.clone(session_id)] = nid
	sh.a11y_session_by_node[nid] = strings.clone(session_id)
	return nid
}

shell_session_id_for_a11y :: proc(sh: ^Shell, node_id: u64) -> string {
	if sid, ok := sh.a11y_session_by_node[node_id]; ok {
		return sid
	}
	return ""
}

shell_a11y_id_for_inbox_reject :: proc(sh: ^Shell, item_id: string) -> u64 {
	if len(item_id) == 0 do return 0
	if existing, ok := sh.a11y_inbox_reject_ids[item_id]; ok {
		return existing
	}
	if sh.next_a11y_inbox_node >= a11y.NODE_MENU_ITEM_BASE {
		return 0
	}
	nid := sh.next_a11y_inbox_node
	sh.next_a11y_inbox_node += 1
	sh.a11y_inbox_reject_ids[strings.clone(item_id)] = nid
	sh.a11y_inbox_by_node[nid] = strings.clone(item_id)
	return nid
}

shell_inbox_id_for_a11y :: proc(sh: ^Shell, node_id: u64) -> string {
	if id, ok := sh.a11y_inbox_by_node[node_id]; ok {
		return id
	}
	return ""
}

shell_set_inbox_selected_id :: proc(sh: ^Shell, id: string) {
	if len(sh.focused_answer_request_id) > 0 && sh.focused_answer_request_id != id {
		shell_blur_inbox_answer(sh)
	}
	if len(sh.inbox_selected_id) > 0 {
		delete(sh.inbox_selected_id)
		sh.inbox_selected_id = ""
	}
	if len(id) > 0 {
		sh.inbox_selected_id = strings.clone(id)
		sh.inbox_selection_cleared = false
	} else {
		sh.inbox_selection_cleared = true
	}
}

shell_find_inbox_waiting_idx :: proc(store: ^proto.Stream_Store, id: string) -> int {
	if len(id) == 0 do return -1
	for item, idx in store.inbox_waiting {
		if item.id == id do return idx
	}
	return -1
}

shell_find_inbox_history_idx :: proc(store: ^proto.Stream_Store, id: string) -> int {
	if len(id) == 0 do return -1
	for item, idx in store.inbox_history {
		if item.id == id do return idx
	}
	return -1
}

shell_sync_inbox_selection :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.inbox_history_tab {
		if len(sh.inbox_selected_id) > 0 {
			if shell_find_inbox_history_idx(store, sh.inbox_selected_id) < 0 {
				shell_set_inbox_selected_id(sh, "")
			}
		} else if !sh.inbox_selection_cleared && len(store.inbox_history) > 0 {
			shell_set_inbox_selected_id(sh, store.inbox_history[0].id)
		}
	} else {
		if len(sh.inbox_selected_id) > 0 {
			// B5: If the currently viewed request settled and moved to history, keep it selected
			// so the detail pane transitions in-place instead of jumping away.
			if shell_find_inbox_waiting_idx(store, sh.inbox_selected_id) < 0 &&
			   shell_find_inbox_history_idx(store, sh.inbox_selected_id) < 0 {
				shell_set_inbox_selected_id(sh, "")
			}
		} else if !sh.inbox_selection_cleared && len(store.inbox_waiting) > 0 {
			shell_set_inbox_selected_id(sh, store.inbox_waiting[0].id)
		}
	}
}

shell_handle_transport_closed :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.mention_popup.open {
		mention_popup_close(&sh.mention_popup, dismiss_trigger = false)
		sh.effects.dirty = true
	}
	if sh.dropdown.open && sh.dropdown.kind == .Files_Path {
		dropdown_close(&sh.dropdown)
		sh.effects.dirty = true
	}
	files_tree_on_disconnect(sh)
	changes_on_disconnect(sh)
	if sh.decline.state == .Sending {
		sh.decline.disconnected_while_sending = true
		if len(sh.decline.call_id) > 0 {
			delete(sh.decline.call_id)
			sh.decline.call_id = ""
		}
	}

	// B3: Mark in-flight Inbox answer submissions as unconfirmed across disconnect; keep drafts intact.
	if len(sh.inbox_answer_calls) > 0 {
		for k, req_id in sh.inbox_answer_calls {
			if draft := shell_get_request_draft(sh, req_id); draft != nil && draft.submit_state == .Sending {
				draft.submit_state = .Disconnected
			}
			delete(k)
			delete(req_id)
		}
		clear(&sh.inbox_answer_calls)
		sh.effects.dirty = true
	}

	// M4/M5: Never leave toggle switches, Apply button, or Language selector stuck in-flight across disconnect.
	for k in sh.plugin_pending_toggles do delete(k)
	clear(&sh.plugin_pending_toggles)
	// The notice cannot outlive the connection: the server may be back because it was just restarted.
	sh.plugin_restart_needed = false
	if sh.plugin_applying {
		sh.plugin_applying = false
		sh.plugin_apply_disconnected = true
		if len(sh.plugin_apply_error) > 0 {
			delete(sh.plugin_apply_error)
			sh.plugin_apply_error = ""
		}
		sh.effects.dirty = true
	}
	if sh.pref_lang_saving {
		sh.pref_lang_saving = false
		sh.effects.dirty = true
	}
	// S4-A: Clear in-flight model switch and compaction tracking on disconnect so buttons never stay stuck.
	if len(sh.model_switch_calls) > 0 {
		for k, v in sh.model_switch_calls {
			delete(k)
			delete(v)
		}
		clear(&sh.model_switch_calls)
		shell_sync_palette_pending(sh, store, rebuild_if_open = true)
		sh.effects.dirty = true
	}
	if len(sh.compact_calls) > 0 {
		for k, v in sh.compact_calls {
			delete(k)
			delete(v)
		}
		clear(&sh.compact_calls)
		sh.effects.dirty = true
	}
	if len(sh.restore_session_calls) > 0 {
		for k, v in sh.restore_session_calls {
			delete(k)
			delete(v)
		}
		clear(&sh.restore_session_calls)
		sh.effects.dirty = true
	}
	// C4 / X2: Promote own queued messages from in-flight stop calls (preserving queue order and deduplicating
	// by item with single-item withdrawals) before clearing stop tracking so Stop button recovers.
	if len(sh.stop_calls) > 0 {
		for k, &info in sh.stop_calls {
			for q in info.own_queued {
				if shell_is_withdraw_awaiting_removal(sh, info.session_id, q.item) do continue
				shell_append_unconfirmed_withdrawal(sh, info.session_id, q.item, q.text, q.prior_user_matches)
			}
			delete(k)
			stop_call_info_destroy(&info)
		}
		clear(&sh.stop_calls)
		sh.effects.dirty = true
	}
	// C5 / X2: Promote unconfirmed in-flight single-item withdrawals (deduplicated against stop snapshots).
	if len(sh.withdraw_calls) > 0 {
		for &w in sh.withdraw_calls {
			if !w.awaiting_queue_removal {
				shell_append_unconfirmed_withdrawal(sh, w.session_id, w.item, w.text, w.prior_user_matches)
			}
			withdraw_call_info_destroy(&w)
		}
		clear(&sh.withdraw_calls)
		sh.effects.dirty = true
	}

	had_in_flight_send := false
	for pc in store.pending_calls {
		if (pc.kind == .Send_Message || pc.kind == .Create_Session) && len(pc.text) > 0 {
			had_in_flight_send = true
			shell_record_failed_draft(sh, store, pc.target_is_new, pc.target_id, pc.text, pc.send_seq)
		}
	}

	creating_msg := shell_tr(sh, .Start_Creating_Session)
	// Strip any queued "Creating session…" notice on disconnect.
	qi := 0
	for qi < len(sh.queued_toasts) {
		if sh.queued_toasts[qi] == creating_msg {
			delete(sh.queued_toasts[qi])
			ordered_remove(&sh.queued_toasts, qi)
		} else {
			qi += 1
		}
	}
	if had_in_flight_send || (sh.toast_active && sh.toast_msg == creating_msg) {
		disc_msg := shell_tr(sh, .Status_Disconnected_In_Flight)
		if decline_banner_visible(sh) {
			shell_show_toast(sh, disc_msg, 0)
		} else {
			if len(sh.toast_msg) > 0 do delete(sh.toast_msg)
			sh.toast_msg = strings.clone(disc_msg)
			sh.toast_start_s = 0
			sh.toast_duration_s = 4.0
			sh.toast_active = true
			sh.toast_needs_arm = true
			sh.effects.dirty = true
		}
	}
}

shell_on_inbox_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store, is_snapshot: bool) {
	if is_snapshot && sh.decline.state == .Sending && sh.decline.disconnected_while_sending {
		if inbox_item_in_waiting(store, sh.decline.item_id) {
			sh.decline.state = .Not_Sent
			sh.decline.disconnected_while_sending = false
			sh.decline.toast_visible = true
			sh.decline.toast_start_s = 0
			sh.decline.toast_needs_arm = true
			sh.effects.dirty = true
		} else {
			shell_clear_decline(sh)
			sh.toast_active = false
			sh.toast_needs_arm = false
			shell_promote_queued_toast(sh)
			sh.effects.dirty = true
		}
	}

	// B2/B3: Reconcile per-request drafts with the updated waiting list.
	if len(sh.request_drafts) > 0 {
		stale_ids := make([dynamic]string, context.temp_allocator)
		for req_id, draft in sh.request_drafts {
			item, still_waiting := shell_find_inbox_waiting_item(store, req_id)
			if !still_waiting {
				append(&stale_ids, req_id)
				continue
			}
			if draft.submit_state == .Disconnected && is_snapshot {
				draft.submit_state = .Idle
				sh.effects.dirty = true
			} else if draft.submit_state == .Accepted {
				if is_snapshot || inbox_item_signature(item) != draft.accepted_sig {
					draft.submit_state = .Idle
					draft.accepted_sig = 0
					sh.effects.dirty = true
				}
			}
			if len(draft.selected_choice) > 0 && !inbox_item_has_choice_value(item, draft.selected_choice) {
				request_draft_set_choice(draft, "")
				sh.effects.dirty = true
			}
			if !inbox_item_can_answer(item) {
				if draft.submit_state == .Accepted {
					draft.submit_state = .Idle
					draft.accepted_sig = 0
					sh.effects.dirty = true
				}
				if sh.focused_answer_request_id == req_id {
					shell_blur_inbox_answer(sh)
				}
				if sh.decline.item_id == req_id && sh.decline.state == .Pending {
					shell_clear_decline(sh)
				}
			}
		}
		for req_id in stale_ids {
			if sh.focused_answer_request_id == req_id {
				shell_blur_inbox_answer(sh)
			}
			shell_remove_request_draft(sh, req_id)
			sh.effects.dirty = true
		}
	}

	// Also clean up pending decline or answer focus if a waiting item became read-only without an existing draft.
	for item in store.inbox_waiting {
		if !inbox_item_can_answer(item) {
			if sh.focused_answer_request_id == item.id {
				shell_blur_inbox_answer(sh)
			}
			if sh.decline.item_id == item.id && sh.decline.state == .Pending {
				shell_clear_decline(sh)
			}
		}
	}

	shell_cancel_decline_if_gone(sh, store)
	shell_sync_inbox_selection(sh, store)
	shell_sync_answer_focus(sh, store)
	shell_sync_ime_target(sh, store)
}

// Immediately dispatches a pending delayed decline (called on 5s expiry, second decline, or view deactivation).
shell_flush_pending_decline :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.decline.state != .Pending do return
	if !inbox_item_in_waiting(store, sh.decline.item_id) {
		shell_clear_decline(sh)
		shell_promote_queued_toast(sh)
		sh.effects.dirty = true
		return
	}

	if !store.connected || !store.hello_valid {
		sh.decline.state = .Not_Sent
		sh.decline.deadline_s = 0
		sh.decline.needs_arm = false
		sh.decline.toast_visible = true
		sh.decline.toast_start_s = 0
		sh.decline.toast_needs_arm = true
		sh.effects.dirty = true
		return
	}

	emit_transport_msg(sh, proto.build_call_inbox_respond(store, sh.decline.item_id, "reject"))
	if len(sh.decline.call_id) > 0 do delete(sh.decline.call_id)
	sh.decline.call_id = strings.clone(proto.last_pending_call_id(store))
	sh.decline.state = .Sending
	sh.decline.deadline_s = 0
	sh.decline.needs_arm = false
	sh.decline.toast_visible = true
	sh.decline.toast_start_s = 0
	sh.decline.toast_needs_arm = true
	sh.effects.dirty = true
}

shell_retry_inbox_decline :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh.decline.state != .Not_Sent do return
	if !inbox_item_in_waiting(store, sh.decline.item_id) {
		shell_clear_decline(sh)
		shell_promote_queued_toast(sh)
		sh.effects.dirty = true
		return
	}
	if !store.connected || !store.hello_valid {
		sh.decline.toast_visible = true
		sh.decline.toast_start_s = 0
		sh.decline.toast_needs_arm = true
		sh.effects.dirty = true
		return
	}

	emit_transport_msg(sh, proto.build_call_inbox_respond(store, sh.decline.item_id, "reject"))
	if len(sh.decline.call_id) > 0 do delete(sh.decline.call_id)
	sh.decline.call_id = strings.clone(proto.last_pending_call_id(store))
	sh.decline.state = .Sending
	sh.decline.toast_visible = true
	sh.decline.toast_start_s = 0
	sh.decline.toast_needs_arm = true
	sh.effects.dirty = true
}

@(private)
shell_clear_plugin_pending :: proc(sh: ^Shell, plugin_id: string) {
	if len(plugin_id) == 0 do return
	if k, _ := delete_key(&sh.plugin_pending_toggles, plugin_id); len(k) > 0 {
		delete(k)
	}
}

@(private)
shell_set_plugin_row_error :: proc(sh: ^Shell, plugin_id, msg: string) {
	if len(plugin_id) == 0 do return
	if k, v := delete_key(&sh.plugin_row_errors, plugin_id); len(k) > 0 {
		delete(k)
		delete(v)
	}
	if len(msg) > 0 {
		sh.plugin_row_errors[strings.clone(plugin_id)] = strings.clone(msg)
	}
}

shell_clear_pref_lang_error :: proc(sh: ^Shell) {
	if len(sh.pref_lang_error) > 0 {
		delete(sh.pref_lang_error)
		sh.pref_lang_error = ""
	}
}

shell_toggle_plugin :: proc(sh: ^Shell, store: ^proto.Stream_Store, plugin_id: string, next_enabled: bool) {
	if len(plugin_id) == 0 do return
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return
	}
	if plugin_id in sh.plugin_pending_toggles || sh.plugin_applying do return
	sh.plugin_apply_disconnected = false
	shell_set_plugin_row_error(sh, plugin_id, "")
	sh.plugin_pending_toggles[strings.clone(plugin_id)] = true
	emit_transport_msg(sh, proto.build_call_settings_toggle_plugin(store, plugin_id, next_enabled))
	sh.effects.dirty = true
}

shell_apply_plugins :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return
	}
	if sh.plugin_applying do return
	sh.plugin_applying = true
	sh.plugin_restart_needed = false
	sh.plugin_apply_disconnected = false
	if len(sh.plugin_apply_error) > 0 {
		delete(sh.plugin_apply_error)
		sh.plugin_apply_error = ""
	}
	emit_transport_msg(sh, proto.build_call_settings_apply_plugins(store))
	sh.effects.dirty = true
}

shell_set_language_preference :: proc(sh: ^Shell, store: ^proto.Stream_Store, language: string) {
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return
	}
	if sh.pref_lang_saving do return
	sh.pref_lang_saving = true
	shell_clear_pref_lang_error(sh)
	emit_transport_msg(sh, proto.build_call_preferences_set_language(store, language))
	sh.effects.dirty = true
}

shell_handle_call_result :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id: string,
	call_kind: proto.Pending_Call_Kind,
	call_decision: string = "",
	call_target_id: string = "",
	restart_needed: bool = false,
	call_withdraw_result: string = "",
	call_text: string = "",
	call_returned: []string = nil,
	call_stop_error: string = "",
	call_search_files: []proto.File_Search_Item = nil,
	call_search_partial: bool = false,
	call_file_path: string = "",
	call_hidden: bool = false,
	call_list_path: string = "",
	call_list_has_total: bool = false,
	call_list_total: int = 0,
	call_list_entries: []proto.File_Entry = nil,
	call_info_path: string = "",
	call_info_kind: string = "",
	call_info_size: int = 0,
	call_patch_text: string = "",
	call_patch_cut: bool = false,
) {
	if call_kind == .Files_Search {
		shell_handle_files_search_result(sh, store, call_id, call_target_id, call_search_files, call_search_partial)
		return
	}
	if call_kind == .Files_List {
		req_path := len(call_file_path) > 0 ? call_file_path : call_list_path
		files_tree_handle_list_result(sh, store, call_id, call_target_id, req_path, call_hidden, call_list_has_total, call_list_total, call_list_entries)
		return
	}
	if call_kind == .Files_Info {
		_ = call_info_size
		files_tree_handle_info_result(sh, store, call_id, call_target_id, call_info_path, call_info_kind)
		return
	}
	if call_kind == .Git_Patch {
		changes_handle_patch_result(sh, store, call_id, call_target_id, call_file_path, call_patch_text, call_patch_cut)
		return
	}
	// B3: Only match reject results as decline success; approve results must never trigger "Declined".
	is_reject := call_kind == .Inbox_Respond && call_decision == "reject"
	if sh.decline.state == .Sending && (sh.decline.call_id == call_id || (len(sh.decline.call_id) == 0 && is_reject)) {
		shell_clear_decline(sh)
		shell_show_toast(sh, shell_tr(sh, .Inbox_Declined), 0)
	}
	if call_kind == .Inbox_Respond && !is_reject {
		if k, req_id := delete_key(&sh.inbox_answer_calls, call_id); len(k) > 0 {
			defer delete(k)
			defer delete(req_id)
			if draft := shell_get_request_draft(sh, req_id); draft != nil {
				item, ok := shell_find_inbox_waiting_item(store, req_id)
				if !ok || !inbox_item_can_answer(item) || inbox_item_signature(item) != draft.accepted_sig {
					// W3: Request already changed (or became read-only) while the call was in flight -> release immediately.
					draft.submit_state = .Idle
					draft.accepted_sig = 0
				} else {
					draft.submit_state = .Accepted
				}
				request_draft_set_error(draft, "")
			}
			sh.effects.dirty = true
		}
	}
	if call_kind == .Settings_Toggle_Plugin {
		shell_clear_plugin_pending(sh, call_target_id)
		shell_set_plugin_row_error(sh, call_target_id, "")
		sh.effects.dirty = true
	} else if call_kind == .Settings_Apply_Plugins {
		sh.plugin_applying = false
		sh.plugin_apply_disconnected = false
		if len(sh.plugin_apply_error) > 0 {
			delete(sh.plugin_apply_error)
			sh.plugin_apply_error = ""
		}
		sh.plugin_restart_needed = restart_needed
		if restart_needed {
			shell_show_toast(sh, shell_tr(sh, .Plugins_Apply_Restart_Notice), 0)
		} else {
			shell_show_toast(sh, shell_tr(sh, .Plugins_Changes_Applied), 0)
		}
		sh.effects.dirty = true
	} else if call_kind == .Preferences_Set_Language {
		sh.pref_lang_saving = false
		shell_clear_pref_lang_error(sh)
		sh.effects.dirty = true
	} else if call_kind == .Session_Set_Model {
		if k, v := delete_key(&sh.model_switch_calls, call_id); len(k) > 0 {
			delete(k)
			delete(v)
		}
		shell_sync_palette_pending(sh, store, rebuild_if_open = true)
		sh.effects.dirty = true
	} else if call_kind == .Session_Compact {
		if k, v := delete_key(&sh.compact_calls, call_id); len(k) > 0 {
			delete(k)
			delete(v)
		}
		sh.effects.dirty = true
	} else if call_kind == .Archive_Session {
		if k, sid := delete_key(&sh.restore_session_calls, call_id); len(k) > 0 {
			sid_tmp := strings.clone(sid, context.temp_allocator)
			delete(k)
			delete(sid)
			if len(sid_tmp) > 0 {
				select_session_by_id(sh, store, sid_tmp)
			}
			sh.effects.dirty = true
		}
	} else if call_kind == .Transcript_Withdraw {
		found_idx := -1
		for w, idx in sh.withdraw_calls {
			if len(call_id) > 0 && w.call_id == call_id {
				found_idx = idx
				break
			}
		}
		orig_sid := call_target_id
		item_id: i64 = 0
		saved_text := ""
		if found_idx >= 0 {
			orig_sid = strings.clone(sh.withdraw_calls[found_idx].session_id, context.temp_allocator)
			item_id = sh.withdraw_calls[found_idx].item
			saved_text = len(sh.withdraw_calls[found_idx].text) > 0 ? strings.clone(sh.withdraw_calls[found_idx].text, context.temp_allocator) : ""
		}

		if call_withdraw_result == "withdrawn" {
			shell_stop_calls_remove_item(sh, orig_sid, item_id)
			put_text := len(call_text) > 0 ? call_text : saved_text
			if len(put_text) > 0 && len(orig_sid) > 0 {
				shell_record_taken_back_draft(sh, store, orig_sid, put_text, focus_composer = true)
			}
		} else if call_withdraw_result == "gone" {
			shell_stop_calls_remove_item(sh, orig_sid, item_id)
			shell_session_error_toast(sh, store, orig_sid, shell_tr(sh, .Composer_Queued_Gone))
		}

		if found_idx >= 0 {
			still_in_active_queue := store != nil && store.transcript_session == orig_sid && transcript_queue_has_item(store, item_id)
			different_session := store == nil || store.transcript_session != orig_sid
			if still_in_active_queue || different_session {
				// Keep buttons disabled until `set_queue` or `snap` removes the item from the queue.
				if len(sh.withdraw_calls[found_idx].call_id) > 0 {
					delete(sh.withdraw_calls[found_idx].call_id)
					sh.withdraw_calls[found_idx].call_id = ""
				}
				sh.withdraw_calls[found_idx].awaiting_queue_removal = true
			} else {
				withdraw_call_info_destroy(&sh.withdraw_calls[found_idx])
				ordered_remove(&sh.withdraw_calls, found_idx)
			}
		}
		sh.effects.dirty = true
	} else if call_kind == .Stop_Run {
		orig_sid := call_target_id
		if k, info := delete_key(&sh.stop_calls, call_id); len(k) > 0 {
			info_mut := info
			orig_sid = strings.clone(info_mut.session_id, context.temp_allocator)
			delete(k)
			stop_call_info_destroy(&info_mut)
		}
		if len(call_returned) > 0 && len(orig_sid) > 0 {
			for txt in call_returned {
				if len(txt) > 0 {
					shell_record_taken_back_draft(sh, store, orig_sid, txt, focus_composer = false)
				}
			}
		}
		if len(call_stop_error) > 0 {
			shell_session_error_toast(sh, store, orig_sid, call_stop_error)
		}
		sh.effects.dirty = true
	}
}

@(private)
shell_session_error_toast :: proc(sh: ^Shell, store: ^proto.Stream_Store, orig_sid, error_msg: string) {
	raw := len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable)
	showing_this_session := store != nil && store.route_kind == .Coding_Session && store.active_session_id == orig_sid
	if len(orig_sid) > 0 && !showing_this_session {
		sess_title := shell_tr(sh, .Common_Session)
		if store != nil {
			for row in store.sessions {
				if row.id == orig_sid {
					sess_title = session_display_title(row, &sh.i18n)
					break
				}
			}
		}
		formatted := shell_tr_fmt(sh, .Status_Session_Operation_Failed, {
			{key = "session", value = sess_title},
			{key = "message", value = raw},
		})
		shell_show_toast(sh, formatted, 0)
		return
	}
	shell_show_toast(sh, raw, 0)
}

shell_handle_call_error :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id: string,
	call_kind: proto.Pending_Call_Kind,
	call_decision: string,
	error_msg: string,
	call_target_id: string = "",
	error_code: string = "",
	call_file_path: string = "",
	call_hidden: bool = false,
) -> bool {
	if call_kind == .Files_Search {
		shell_handle_files_search_error(sh, store, call_id, call_target_id, error_code, error_msg)
		return true
	}
	if call_kind == .Files_List {
		files_tree_handle_list_error(sh, store, call_id, call_target_id, call_file_path, call_hidden, error_msg)
		return true
	}
	if call_kind == .Files_Info {
		files_tree_handle_info_error(sh, store, call_id, call_target_id, error_msg)
		return true
	}
	if call_kind == .Git_Patch {
		changes_handle_patch_error(sh, store, call_id, call_target_id, call_file_path, error_msg)
		return true
	}
	is_reject := call_kind == .Inbox_Respond && call_decision == "reject"
	matched_active := sh.decline.state == .Sending && (sh.decline.call_id == call_id || (len(sh.decline.call_id) == 0 && is_reject))
	if matched_active {
		shell_clear_decline(sh)
	}
	if matched_active || is_reject {
		base := shell_tr(sh, .Inbox_Decline_Failed)
		msg := len(error_msg) > 0 ? fmt.tprintf("%s %s", base, error_msg) : base
		shell_show_toast(sh, msg, 0)
		return true
	}
	if call_kind == .Inbox_Respond && !is_reject {
		if k, req_id := delete_key(&sh.inbox_answer_calls, call_id); len(k) > 0 {
			defer delete(k)
			defer delete(req_id)
			if draft := shell_get_request_draft(sh, req_id); draft != nil {
				draft.submit_state = .Idle
				draft.accepted_sig = 0
				request_draft_set_error(draft, len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable))
			}
			sh.effects.dirty = true
			return true
		}
	}
	if call_kind == .Settings_Toggle_Plugin {
		shell_clear_plugin_pending(sh, call_target_id)
		shell_set_plugin_row_error(sh, call_target_id, len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable))
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Settings_Apply_Plugins {
		sh.plugin_applying = false
		sh.plugin_apply_disconnected = false
		if len(sh.plugin_apply_error) > 0 {
			delete(sh.plugin_apply_error)
			sh.plugin_apply_error = ""
		}
		if len(error_msg) > 0 {
			sh.plugin_apply_error = strings.clone(error_msg)
		}
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Preferences_Set_Language {
		sh.pref_lang_saving = false
		shell_clear_pref_lang_error(sh)
		if len(error_msg) > 0 {
			sh.pref_lang_error = strings.clone(error_msg)
		} else {
			sh.pref_lang_error = strings.clone(shell_tr(sh, .Common_Unavailable))
		}
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Session_Set_Model {
		orig_sid := call_target_id
		if k, v := delete_key(&sh.model_switch_calls, call_id); len(k) > 0 {
			orig_sid = strings.clone(v, context.temp_allocator)
			delete(k)
			delete(v)
		}
		shell_sync_palette_pending(sh, store, rebuild_if_open = true)
		shell_session_error_toast(sh, store, orig_sid, error_msg)
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Session_Compact {
		orig_sid := call_target_id
		if k, v := delete_key(&sh.compact_calls, call_id); len(k) > 0 {
			orig_sid = strings.clone(v, context.temp_allocator)
			delete(k)
			delete(v)
		}
		shell_session_error_toast(sh, store, orig_sid, error_msg)
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Sessions_Rename {
		shell_session_error_toast(sh, store, call_target_id, error_msg)
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Archive_Session {
		if k, sid := delete_key(&sh.restore_session_calls, call_id); len(k) > 0 {
			delete(k)
			delete(sid)
			sh.effects.dirty = true
		}
		return false
	}
	if call_kind == .Transcript_Withdraw {
		orig_sid := call_target_id
		for &w, idx in sh.withdraw_calls {
			if len(call_id) > 0 && w.call_id == call_id {
				orig_sid = strings.clone(w.session_id, context.temp_allocator)
				withdraw_call_info_destroy(&w)
				ordered_remove(&sh.withdraw_calls, idx)
				break
			}
		}
		shell_session_error_toast(sh, store, orig_sid, error_msg)
		sh.effects.dirty = true
		return true
	}
	if call_kind == .Stop_Run {
		orig_sid := call_target_id
		if k, info := delete_key(&sh.stop_calls, call_id); len(k) > 0 {
			info_mut := info
			orig_sid = strings.clone(info_mut.session_id, context.temp_allocator)
			delete(k)
			stop_call_info_destroy(&info_mut)
		}
		shell_session_error_toast(sh, store, orig_sid, error_msg)
		sh.effects.dirty = true
		return true
	}
	return false
}

// Earliest upcoming wakeup deadline across menu safe-triangle, delayed decline, and transient toast.
shell_next_wakeup_deadline :: proc(sh: ^Shell) -> f64 {
	best: f64 = 0
	consider :: proc(best: ^f64, t: f64) {
		if t > 0 && (best^ <= 0 || t < best^) {
			best^ = t
		}
	}
	if sh.menu.open && sh.menu.scheduled_wakeup_at_s > 0 {
		consider(&best, sh.menu.scheduled_wakeup_at_s)
	}
	if sh.decline.state == .Pending && !sh.decline.needs_arm && sh.decline.deadline_s > 0 {
		consider(&best, sh.decline.deadline_s)
	}
	if sh.decline.state == .Not_Sent && sh.decline.toast_visible && !sh.decline.toast_needs_arm && sh.decline.toast_start_s > 0 {
		consider(&best, sh.decline.toast_start_s + INBOX_NOT_SENT_TOAST_DURATION_S)
	}
	if !decline_banner_visible(sh) && sh.toast_active && !sh.toast_needs_arm && sh.toast_duration_s > 0 {
		consider(&best, sh.toast_start_s + sh.toast_duration_s)
	}
	if sh.dock_pulse_active && sh.dock_pulse_next_wakeup_s > 0 {
		consider(&best, sh.dock_pulse_next_wakeup_s)
	}
	if sh.changes.dwell_deadline_s > 0 {
		consider(&best, sh.changes.dwell_deadline_s)
	}
	return best
}

shell_is_wakeup_due :: proc(sh: ^Shell, now_s: f64) -> bool {
	if sh.scheduled_wakeup_at_s > 0 && now_s >= sh.scheduled_wakeup_at_s do return true
	next := shell_next_wakeup_deadline(sh)
	return next > 0 && now_s >= next
}

// Emits a single `wakeup` timer message only when the earliest deadline changes (never spams per frame).
shell_sync_wakeup :: proc(sh: ^Shell, now_s: f64) {
	sh.menu.pending_wakeup_ms = 0
	next := shell_next_wakeup_deadline(sh)
	if next <= 0 {
		sh.scheduled_wakeup_at_s = 0
		sh.last_wakeup_sent_s = 0
		return
	}
	if sh.scheduled_wakeup_at_s <= 0 || abs(next - sh.scheduled_wakeup_at_s) > 0.005 {
		delay_ms := max(1, int(math.ceil((next - now_s) * 1000.0 - 1e-6)))
		sh.scheduled_wakeup_at_s = next
		sh.last_wakeup_sent_s = now_s
		emit_page_msg(sh, proto.build_page_wakeup(delay_ms))
	}
}

// Re-arms a one-shot host wakeup timer when the OS fires slightly before the scheduled deadline.
shell_reschedule_early_wakeup :: proc(sh: ^Shell, now_s: f64) -> bool {
	next := shell_next_wakeup_deadline(sh)
	if next <= 0 || sh.scheduled_wakeup_at_s <= 0 do return false
	if now_s >= next || now_s <= sh.last_wakeup_sent_s do return false
	remaining := next - now_s
	if remaining > 0.100 do return false
	delay_ms := max(1, int(math.ceil(remaining * 1000.0 - 1e-6)))
	sh.last_wakeup_sent_s = now_s
	emit_page_msg(sh, proto.build_page_wakeup(delay_ms))
	return true
}

// Returns `true` ONLY when an active animation or un-armed deadline needs the next vsync frame!
shell_needs_next_frame :: proc(sh: ^Shell, now_s: f64) -> bool {
	if sh.ui.animating do return true
	if menu_is_animating(&sh.menu, now_s) do return true
	if palette_is_animating(&sh.palette, now_s) do return true
	if sh.dropdown.open && (now_s - sh.dropdown.open_time_s) < POPUP_REVEAL_DURATION_S do return true
	if sh.decline.state == .Pending && sh.decline.needs_arm do return true
	if decline_banner_visible(sh) {
		if sh.decline.toast_needs_arm do return true
		if (now_s - sh.decline.toast_start_s) < TOAST_REVEAL_DURATION_S do return true
	} else {
		if !sh.toast_active && len(sh.queued_toasts) > 0 do return true
		if sh.toast_active {
			if sh.toast_needs_arm do return true
			if (now_s - sh.toast_start_s) < TOAST_REVEAL_DURATION_S do return true
		}
	}
	return false
}

// ============================================================================
// Immediate-Mode UI Tree Build -> 5-Pass Flex Layout -> Z-Ordered Draw List
// ============================================================================

@(private)
sync_menu_context :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	sh.menu.platform = store.host_ctx.platform
	in_coding := store.route_kind == .Coding_Session
	sh.menu.in_coding = in_coding
	m := shell_pane_layout_metrics(sh, store)
	layout := panes_compute_layout(&sh.panes, m)
	sh.menu.can_zoom_pane = in_coding && (panes_group_count(&sh.panes) > 1 || sh.panes.zoomed)
	sh.menu.can_close_pane = in_coding && panes_can_close_active_tab(&sh.panes, layout.visible)
	for edge in Pane_Edge {
		sh.menu.can_split_edges[edge] = in_coding && panes_can_split_active(&sh.panes, edge, m)
	}
	mt, has_mt := panes_move_targets(&sh.panes, layout)
	for d in Pane_Direction {
		sh.menu.move_targets[d] = in_coding && mt[d] >= 0
	}
	sh.menu.has_move_targets = in_coding && has_mt
	sh.menu.open_panes = panes_open_mask(&sh.panes)
	sh.menu.rail_forced_mini = shell_rail_is_forced_mini(sh, store)
}

shell_is_session_restoring :: proc(sh: ^Shell, session_id: string) -> bool {
	if len(session_id) == 0 do return false
	for _, sid in sh.restore_session_calls {
		if sid == session_id do return true
	}
	return false
}

@(private)
shell_restore_archived_session :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string) -> bool {
	if len(session_id) == 0 || shell_is_session_restoring(sh, session_id) do return false
	if !shell_send_write_call(sh, store, Write_Call{
		kind       = .Sessions_Archive,
		session_id = session_id,
		flag       = false,
	}) {
		return false
	}
	cid := proto.last_pending_call_id(store)
	if len(cid) > 0 {
		sh.restore_session_calls[strings.clone(cid)] = strings.clone(session_id)
	}
	sh.effects.dirty = true
	return true
}

shell_layout_and_build :: proc(sh: ^Shell, store: ^proto.Stream_Store, a11y_tree: ^a11y.Tree, now_s: f64, advance_clock: bool = true) {
	if advance_clock {
		sh.last_now_s = now_s
	}
	sh.wall_now_utc = time.now()
	sh.ui.measure_fn = sh.measure_fn
	sh.ui.measure_ud = sh.measure_ud
	sh.hover_tooltip_text = ""
	sh.hover_tooltip_anchor = {}
	// D2/D3/D4: Clear per-frame box pointers and Changes hit rects at the start of every frame so
	// switching tabs, routes, or entering empty states never leaves stale rects behind.
	sh.changes.sticky_header_box = nil
	sh.changes.diff_scroll_box = nil
	sh.changes.nav_scroll_box = nil
	sh.changes.last_sticky_header_rect = {}
	sh.changes.last_diff_scroll_rect = {}
	sh.files_tree.tree_scroll_box = nil
	sh.files_tree.viewer_scroll_box = nil
	sh.pane_pod_boxes = {}
	sh.pane_col_boxes = {}
	sh.pane_tab_scroll_boxes = {}
	sh.pane_active_tab_boxes = {}
	sh.pane_tab_strip_hashes = {}
	clear(&sh.pane_tab_hits)
	sync_menu_context(sh, store)

	// Craft: major route/mode transitions snap all continuous animation state 1:1 this frame.
	if sh.prev_route_kind != i32(store.route_kind) {
		sh.ui.disable_animations_this_frame = true
		sh.prev_route_kind = i32(store.route_kind)
	}

	// Cancel pending/not-sent decline if the request already left the waiting list, and sync selection by id.
	shell_sync_composer_draft(sh, store)
	shell_sync_composer_visibility(sh, store)
	shell_cancel_decline_if_gone(sh, store)
	shell_sync_inbox_selection(sh, store)

	if advance_clock {
		// Arm delayed decline deadline and banner reveal clock on the first real frame after triggering.
		if sh.decline.state == .Pending && sh.decline.needs_arm {
			sh.decline.deadline_s = now_s + INBOX_DECLINE_DELAY_S
			sh.decline.needs_arm = false
			sh.decline.toast_start_s = now_s
			sh.decline.toast_needs_arm = false
		}
		if decline_banner_visible(sh) && sh.decline.toast_needs_arm {
			sh.decline.toast_start_s = now_s
			sh.decline.toast_needs_arm = false
		}

		// Dispatch pending delayed decline once its 5s undo window expires.
		if sh.decline.state == .Pending && !sh.decline.needs_arm && sh.decline.deadline_s > 0 && now_s >= sh.decline.deadline_s {
			shell_flush_pending_decline(sh, store)
			if decline_banner_visible(sh) && sh.decline.toast_needs_arm {
				sh.decline.toast_start_s = now_s
				sh.decline.toast_needs_arm = false
			}
		}

		// Auto-dismiss the Not_Sent Retry banner after its display window; keep `.Not_Sent` state intact.
		if sh.decline.state == .Not_Sent && sh.decline.toast_visible && !sh.decline.toast_needs_arm &&
		   (now_s - sh.decline.toast_start_s) >= INBOX_NOT_SENT_TOAST_DURATION_S {
			sh.decline.toast_visible = false
			shell_promote_queued_toast(sh)
		}

		// Normal / queued toasts only arm and advance once no decline banner occupies the slot.
		if !decline_banner_visible(sh) {
			if !sh.toast_active && len(sh.queued_toasts) > 0 {
				shell_promote_queued_toast(sh)
			}
			if sh.toast_active && sh.toast_needs_arm {
				sh.toast_start_s = now_s
				sh.toast_needs_arm = false
			} else if sh.toast_active && !sh.toast_needs_arm && sh.toast_duration_s > 0 && (now_s - sh.toast_start_s) >= sh.toast_duration_s {
				sh.toast_active = false
				shell_promote_queued_toast(sh)
				if sh.toast_active && sh.toast_needs_arm {
					sh.toast_start_s = now_s
					sh.toast_needs_arm = false
				}
			}
		}

		if menu_tick(&sh.menu, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n) {
			sh.effects.dirty = true
		}
	}

	// Keep open overlays synchronized if language / pseudo-locale changed.
	if sh.menu.open {
		menu_refresh_locale(&sh.menu, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
	}
	if sh.palette.open {
		palette_refresh_locale(&sh.palette, store, &sh.catalog, &sh.i18n)
	}
	if sh.dropdown.open {
		if sh.dropdown.kind == .Files_Path {
			vp := shell_panes_visible(sh, store)
			if store.route_kind != .Coding_Session || !(.Files in vp.mask) || !store.connected || !store.hello_valid || len(store.active_session_id) == 0 {
				dropdown_close(&sh.dropdown)
			}
		}
		if sh.dropdown.open {
			dropdown_refresh_locale(&sh.dropdown, store, &sh.i18n)
		}
	}

	// Apply live hover theme preview when browsing themes inside Level 2/3 menus
	if sh.menu.open && len(sh.menu.preview_theme_id) > 0 && sh.menu.preview_theme_id != sh.theme.id {
		_ = shell_set_theme_by_id(sh, sh.menu.preview_theme_id)
	}

	ui_begin_frame(&sh.ui, sh.win_w, sh.win_h, sh.dpi_scale, now_s)
	shell_sync_overlay_blockers(sh, store)
	sh.transcript_scroll_box = nil
	sh.transcript_stb_btn = nil
	sh.transcript_fade_box = nil
	sh.transcript_dock_outer = nil
	sh.transcript_has_dock = false
	sh.dock_pulse_running_this_frame = false
	sh.pending_jump_target_box = nil
	sh.composer_card_box = nil
	sh.composer_editor.last_box = nil
	for _, rd in sh.request_drafts {
		if rd != nil do rd.editor.last_box = nil
	}
	clear(&sh.md_frame_bodies)
	clear(&sh.sel_targets)
	clear(&sh.transcript_placeholders)
	clear(&sh.transcript_rows)
	shell_validate_selection(sh, store)
	shell_reclaim_a11y_session_ids(sh, store)
	sh.ui.root.aria.label = len(store.pi_name) > 0 ? ui_frame_string(&sh.ui, store.pi_name) : ui_frame_string(&sh.ui, shell_tr(sh, .Window_App_Title))
	// Reset live caret every frame so non-text routes (Inbox, Home) clear stale IME coordinates (`M-14`, `W-04`)!
	sh.live_caret = {}

	// Settings and Account float above the page they were opened from, so that page keeps rendering.
	_, page_kind := proto.overlay_page_route(store, context.temp_allocator)

	no_rail := page_kind == .Home_Launcher || page_kind == .Plugins_Page
	cur_rail_w := no_rail ? f32(0.0) : shell_effective_rail_width(sh, store)

	// 1. Left L1 Translucent Sidebar Rail (hidden on Home Launcher & Plugins Page)
	if !no_rail {
		build_sidebar_rail(sh, store, now_s)
	}

	// 2. Right Main Column (`Grow`, `.Y`)
	main_col := ui_make_box_s(&sh.ui, "##main_col", {})
	main_col.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	main_col.style.direction = .Y
	ui_push_parent(&sh.ui, main_col)

	switch page_kind {
	case .Coding_Session, .Settings_Center, .Account_Modal:
		build_multipane_workspace(sh, store, now_s)

	case .Inbox:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.host_ctx, store.areas, shell_tr(sh, .Inbox_Title), shell_tr(sh, .Inbox_Subtitle), store.user_name, false, false, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_inbox_split_board(sh, store, now_s)

	case .Start_Project:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.host_ctx, store.areas, "", "", store.user_name, false, false, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
			build_start_project_board(sh, store, now_s)
		}, store, now_s)

	case .Home_Launcher:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.host_ctx, store.areas, "", "", store.user_name, true, false, 0.0)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_home_launcher_board(sh, store, now_s)

	case .Plugins_Page:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.host_ctx, store.areas, "", "", store.user_name, true, true, 0.0)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
			build_plugins_page_board(sh, store, now_s)
		}, store, now_s, full_pad_left = true)

	case .Fallback_Classic:
		tb_act := titlebar_build(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.host_ctx, store.areas, shell_tr(sh, .Classic_View), "", store.user_name, false, false, cur_rail_w)
		handle_titlebar_action(sh, store, tb_act, now_s)
		build_single_pod_wrapper(sh, proc(sh: ^Shell, store: ^proto.Stream_Store, _now_s: f64) {
			build_fallback_view(sh, store)
		}, store, now_s)
	}

	ui_pop_parent(&sh.ui) // main_col

	// X4: Sync IME target before drawing overlays so any button click above (e.g. Add View, Search)
	// ends prior composition before the overlay's search box renders it.
	shell_sync_ime_target(sh, store)

	// 3. L3 Frosted Glass Overlays (strict Z-layer buckets: 1002 -> 1003 -> 1005 -> 1008 -> 1009)
	if store.route_kind == .Settings_Center {
		build_settings_modal_overlay(sh, store, now_s)
	} else if store.route_kind == .Account_Modal {
		build_account_modal_overlay(sh, store, now_s)
	}

	if sh.plugin_confirm_disable_self {
		build_plugin_disable_self_confirm_overlay(sh, store, now_s)
	}

	if sh.palette.open {
		activated, pact, hov_changed, dismissed := palette_build_ui(&sh.palette, &sh.ui, &sh.theme, store, &sh.catalog, &sh.i18n, &sh.ime_comp, &sh.live_caret)
		if dismissed {
			shell_cancel_ime_composition(sh)
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
			shell_sync_composer_visibility(sh, store)
			sh.effects.dirty = true
		} else if activated {
			shell_cancel_ime_composition(sh)
			shell_sync_composer_visibility(sh, store)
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
		menu_build_ui(&sh.menu, &sh.ui, &sh.theme, &sh.i18n, &sh.safe_tri_draw)
	}

	// S6-C C6 / D1-D3: Sync non-blocking file mention search popup from Composer state once per state change
	// (0 work & 0 idle frames when static), then build the popup if open.
	shell_sync_mention_trigger(sh, store)
	if sh.mention_popup.open {
		anchor := sh.composer_card_rect
		if sh.composer_card_box != nil && !rect_is_empty(sh.composer_card_box.rect) {
			anchor = sh.composer_card_box.rect
		}
		top_limit := sh.titlebar.height_dp + PANE_MARGIN_DP
		picked := mention_popup_build_ui(&sh.mention_popup, &sh.ui, &sh.theme, &sh.i18n, anchor, top_limit)
		if picked >= 0 {
			shell_pick_mention_item(sh, store, picked)
		}
	}

	shell_sync_ime_target(sh, store)

	if decline_banner_visible(sh) {
		build_toast_overlay(sh, store, now_s)
	} else if sh.toast_active && len(sh.toast_msg) > 0 {
		if !advance_clock || sh.toast_needs_arm || (now_s - sh.toast_start_s) < sh.toast_duration_s {
			build_toast_overlay(sh, store, now_s)
		} else {
			sh.toast_active = false
		}
	}

	// S6-B B9: Drive subagent 3-dot pulse solely via 150ms host wakeup timer while running and focused (zero VSync spam, zero idle frames).
	if advance_clock {
		want_pulse := sh.dock_pulse_running_this_frame && sh.window_focused && !sh.ui.animations_disabled
		if want_pulse {
			if !sh.dock_pulse_active {
				sh.dock_pulse_start_s = now_s
				sh.dock_pulse_active = true
				sh.dock_pulse_next_wakeup_s = now_s + DOCK_PULSE_STEP_S
			} else if sh.dock_pulse_next_wakeup_s <= 0 || now_s >= sh.dock_pulse_next_wakeup_s - 0.001 {
				sh.dock_pulse_next_wakeup_s = now_s + DOCK_PULSE_STEP_S
			}
		} else {
			sh.dock_pulse_active = false
			sh.dock_pulse_next_wakeup_s = 0
		}
	}

	// C16: Lightweight per-frame hover tooltip (`LAYER_TOOLTIP`, zero idle frames, hidden behind popups/modals).
	if len(sh.hover_tooltip_text) > 0 && !rect_is_empty(sh.hover_tooltip_anchor) &&
	   !sh.menu.open && !sh.dropdown.open && !sh.palette.open && !sh.plugin_confirm_disable_self {
		ui_push_layer(&sh.ui, LAYER_TOOLTIP)
		tfont := UI_Font_Spec{size_dp = 11.0}
		tw := ui_measure_text(&sh.ui, sh.hover_tooltip_text, tfont) + 16.0
		th: f32 = 24.0
		tx := clamp(sh.hover_tooltip_anchor.x0, 8.0, max(8.0, sh.win_w - tw - 8.0))
		ty := sh.hover_tooltip_anchor.y1 + 6.0
		if ty + th > sh.win_h - 8.0 {
			ty = max(8.0, sh.hover_tooltip_anchor.y0 - th - 6.0)
		}
		tt := ui_make_box_s(&sh.ui, "###UI__HoverTooltip", {.Float_X, .Float_Y, .Draw_Background, .Draw_Border, .Draw_Text, .No_Touchy})
		tt.float_pos = {tx, ty}
		tt.text = sh.hover_tooltip_text
		tt.style.size = {ui_px(tw, 1.0), ui_px(th, 1.0)}
		tt.style.padding = {8.0, 0, 8.0, 0}
		tt.style.border_radius = {5.0, 5.0, 5.0, 5.0}
		tt.style.background_color = sh.theme.tooltip_background_color
		tt.style.border_color = sh.theme.tooltip_border_color
		tt.style.border_width = 1.0
		tt.style.font = tfont
		tt.style.text_color = sh.theme.tooltip_text_color
		tt.style.text_align = .Center
		ui_pop_layer(&sh.ui)
	}

	// Synchronize single unified host wakeup timer across menu, delayed decline, toast, and Dock pulse.
	if advance_clock {
		shell_sync_wakeup(sh, now_s)
	}

	// Notify host when modal scrim state changes (allows macOS host to dim/disable native toolbar, `M-32`)
	modal_open := sh.palette.open || sh.plugin_confirm_disable_self || store.route_kind == .Settings_Center || store.route_kind == .Account_Modal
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
		badge.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Window_Key_Conflicts_One, .Window_Key_Conflicts_Other, int(sh.ui.key_conflicts_this_frame)))
		badge.style.font = {size_dp = 10.0, weight = 700}
		badge.style.text_color = sh.theme.on_accent_color
		ui_pop_layer(&sh.ui)
	}

	// 4. 5-Pass Flex Layout Solver (refresh blockers in case an overlay opened/closed during build)
	shell_sync_overlay_blockers(sh, store)
	ui_layout(&sh.ui)
	sh.sel_targets_built_frame = sh.ui.frame_index

	// D2/D4: Sync post-layout Changes hit rects and pane pod rects immediately after `ui_layout`
	// (before selection/pointer checks) so they reflect exactly what was drawn this frame.
	sh.changes.last_sticky_header_rect = sh.changes.sticky_header_box != nil ? sh.changes.sticky_header_box.rect : {}
	sh.changes.last_diff_scroll_rect = sh.changes.diff_scroll_box != nil ? sh.changes.diff_scroll_box.rect : {}
	sh.changes.sticky_header_box = nil
	for g in 0 ..< PANE_MAX_GROUPS {
		sh.panes.groups[g].rect = sh.pane_pod_boxes[g] != nil ? sh.pane_pod_boxes[g].rect : {}
		sh.pane_pod_boxes[g] = nil
		sh.pane_col_rects[g] = sh.pane_col_boxes[g] != nil ? sh.pane_col_boxes[g].rect : {}
		sh.pane_col_boxes[g] = nil
	}

	// B2: Keep the active pane tab 100% visible inside horizontally scrolling tab strips on the same frame.
	shell_sync_pane_tab_scroll(sh)

	// C8/C9/B7: Same-frame follow-bottom, reader-anchor preservation, 300ms glide, jump, and Scroll-to-Bottom button.
	shell_sync_transcript_scroll(sh, store, now_s)

	// C3: Materialize any offscreen placeholder entries that moved into the viewport
	// during this frame's layout or scroll adjustment so no empty placeholder frame draws.
	shell_materialize_visible_placeholders(sh, store, now_s)

	// B5/B6: Populate visible Markdown interactive controls (code Copy buttons & link segments)
	// using finalized post-layout rects so off-screen content allocates zero buttons/a11y nodes.
	shell_finalize_markdown_interactive(sh, now_s)

	// D6/D7/E2: Update text selection drag, multi-click, time-based edge auto-scroll, and IBeam cursor
	// using finalized post-layout rects before emitting the draw list.
	shell_update_selection(sh, store, now_s, advance_clock)

	// S6-A A3/A5: Update multiline editor drag selection, time-based edge auto-scroll, and scroll-to-caret.
	shell_update_editor_interactions(sh, store, now_s, advance_clock)

	// D3: Persist live scroll positions for Changes (diffs & nav) and Files (tree & viewer) after
	// layout, wheel easing, scrollbar drag, and selection edge-autoscroll have all updated `scroll.y`.
	if sh.changes.diff_scroll_box != nil {
		if len(sh.changes.range_key) > 0 {
			sh.changes.saved_diff_scroll_y = sh.changes.diff_scroll_box.scroll.y
			sh.changes.has_saved_diff_scroll = true
			changes_set_owned_str(&sh.changes.saved_diff_scroll_range_key, sh.changes.range_key)
			changes_set_owned_str(&sh.changes.saved_diff_scroll_picked, sh.changes.many_files_picked)
		}
		sh.changes.diff_scroll_box = nil
	}
	if sh.changes.nav_scroll_box != nil {
		if len(sh.changes.range_key) > 0 {
			sh.changes.saved_nav_scroll_y = sh.changes.nav_scroll_box.scroll.y
			sh.changes.has_saved_nav_scroll = true
			changes_set_owned_str(&sh.changes.saved_nav_scroll_range_key, sh.changes.range_key)
		}
		sh.changes.nav_scroll_box = nil
	}
	if sh.files_tree.tree_scroll_box != nil {
		if store != nil && len(store.active_session_id) > 0 && len(store.files_path) > 0 {
			sh.files_tree.saved_tree_scroll_y = sh.files_tree.tree_scroll_box.scroll.y
			sh.files_tree.has_saved_tree_scroll = true
			files_tree_set_owned_str(&sh.files_tree.saved_tree_scroll_session, store.active_session_id)
			files_tree_set_owned_str(&sh.files_tree.saved_tree_scroll_root, store.files_path)
		}
		sh.files_tree.tree_scroll_box = nil
	}
	if sh.files_tree.viewer_scroll_box != nil {
		if store != nil && len(store.active_session_id) > 0 && len(store.open_file_path) > 0 {
			sh.files_tree.saved_viewer_scroll_y = sh.files_tree.viewer_scroll_box.scroll.y
			sh.files_tree.has_saved_viewer_scroll = true
			files_tree_set_owned_str(&sh.files_tree.saved_viewer_scroll_session, store.active_session_id)
			files_tree_set_owned_str(&sh.files_tree.saved_viewer_scroll_path, store.open_file_path)
		}
		sh.files_tree.viewer_scroll_box = nil
	}

	// D1/D2: Re-sync mention popup after drag selection updates so creating a selection closes & hides
	// the popup on the exact same frame (O(1) no-op when Composer state did not change).
	prev_mention_panel := sh.mention_popup.panel_box
	shell_sync_mention_trigger(sh, store)
	if prev_mention_panel != nil && !sh.mention_popup.open {
		prev_mention_panel.flags += {.Hidden}
	}

	// S6-C C6: Cache finalized Composer card rect and align mention popup 6dp above it on the same frame.
	if sh.composer_card_box != nil && !rect_is_empty(sh.composer_card_box.rect) {
		sh.composer_card_rect = sh.composer_card_box.rect
		if sh.mention_popup.open && sh.mention_popup.panel_box != nil {
			top_limit := sh.titlebar.height_dp + PANE_MARGIN_DP
			target_r, _ := mention_popup_compute_rect(sh.composer_card_rect, top_limit, len(sh.mention_popup.items))
			dy := target_r.y0 - sh.mention_popup.panel_box.rect.y0
			if abs(dy) > 0.5 {
				ui_shift_box_y_and_clip(sh.mention_popup.panel_box, dy, Rect{0, 0, sh.win_w, sh.win_h})
			}
			sh.mention_popup.rect = sh.mention_popup.panel_box.rect
		}
	}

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

// Single source of truth for forced-collapsed rail (B2, SD-E E2):
// forced when window < 540dp, OR on Inbox when expanding the rail leaves < 420dp for Inbox,
// OR when expanding the rail leaves less than 124dp for the tab strip.
shell_rail_is_forced_mini :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	if sh == nil do return false
	if sh.win_w < 540.0 do return true
	if store == nil do return false
	exp_rail_w := clamp(sh.rail_width, RAIL_MIN_W_DP, min(RAIL_MAX_W_DP, sh.win_w * 0.42))
	_, page_kind := proto.overlay_page_route(store, context.temp_allocator)
	if page_kind == .Inbox && sh.win_w - exp_rail_w - PANE_MARGIN_DP < 420.0 {
		return true
	}
	left_total := exp_rail_w
	if titlebar_is_macos(store.host_ctx) {
		mac_left := titlebar_compute_macos_left_inset(store.host_ctx, store.areas)
		left_total = max(exp_rail_w, mac_left)
	}
	right_safe := titlebar_compute_right_inset(sh.win_w, store.host_ctx, store.areas)
	right_total := max(PANE_MARGIN_DP, right_safe)
	right_w_classic := titlebar_measure_right_controls_width(&sh.ui, &sh.i18n, store.user_name, true, true)
	avail_tab_strip := sh.win_w - left_total - right_total - right_w_classic
	return avail_tab_strip < TAB_STRIP_MIN_WIDTH_DP
}

shell_effective_rail_width :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> f32 {
	mini := sh.rail_collapsed || shell_rail_is_forced_mini(sh, store)
	return mini ? RAIL_COLLAPSED_W_DP : clamp(sh.rail_width, RAIL_MIN_W_DP, min(RAIL_MAX_W_DP, sh.win_w * 0.42))
}

shell_pane_layout_metrics :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> Pane_Layout_Metrics {
	m: Pane_Layout_Metrics
	if sh == nil do return m
	rail_w := shell_effective_rail_width(sh, store)
	m.area = Rect{
		rail_w,
		0.0,
		max(rail_w, sh.win_w - PANE_MARGIN_DP),
		max(f32(0.0), sh.win_h - PANE_MARGIN_DP),
	}
	m.win_w = sh.win_w
	m.gap_dp = PANE_MARGIN_DP
	m.top_tb_h = store != nil ? titlebar_compute_height(store.host_ctx, store.areas) : TITLEBAR_DEFAULT_H_DP
	m.top_left_min_w = PANE_GROUP_MIN_W_DP
	m.top_right_min_w = PANE_RIGHT_MIN_WIDTH_DP
	m.top_both_min_w = PANE_RIGHT_MIN_WIDTH_DP
	if store != nil {
		right_safe := titlebar_compute_right_inset(sh.win_w, store.host_ctx, store.areas)
		right_w_classic := titlebar_measure_right_controls_width(&sh.ui, &sh.i18n, store.user_name, true, true)
		left_pad: f32 = 0.0
		if titlebar_is_macos(store.host_ctx) {
			mac_left := titlebar_compute_macos_left_inset(store.host_ctx, store.areas)
			left_pad = max(f32(0.0), mac_left - rail_w)
		}
		m.top_left_min_w = max(PANE_GROUP_MIN_W_DP, left_pad + TAB_STRIP_MIN_WIDTH_DP)
		m.top_right_min_w = max(PANE_RIGHT_MIN_WIDTH_DP, right_safe + right_w_classic + TAB_STRIP_MIN_WIDTH_DP)
		m.top_both_min_w = max(PANE_RIGHT_MIN_WIDTH_DP, left_pad + TAB_STRIP_MIN_WIDTH_DP + right_safe + right_w_classic)
	}
	return m
}

// Single source of truth for pane rectangles, divider rectangles, fit checks, and visibility (SD-C C6).
shell_pane_layout :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> Pane_Layout {
	if sh == nil do return {}
	m := shell_pane_layout_metrics(sh, store)
	return panes_compute_layout(&sh.panes, m)
}

// Single source of truth for pane visibility used by rendering, subscriptions, selection, and shortcuts (B2/C6).
shell_panes_visible :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> Visible_Panes {
	if sh == nil do return {}
	return shell_pane_layout(sh, store).visible
}

@(private)
shell_sync_pane_tab_scroll :: proc(sh: ^Shell) {
	for g in 0 ..< PANE_MAX_GROUPS {
		sc := sh.pane_tab_scroll_boxes[g]
		at := sh.pane_active_tab_boxes[g]
		sh.pane_tab_scroll_boxes[g] = nil
		sh.pane_active_tab_boxes[g] = nil
		if sc == nil || !(.Scroll_X in sc.flags) || rect_is_empty(sc.rect) {
			sh.pane_tab_scroll_sigs[g] = {}
			continue
		}
		vw := rect_w(sc.rect)
		max_sx := max(0.0, sc.view_bounds.x - vw)
		cur_sig := Pane_Tab_Scroll_Sig{
			valid      = true,
			active_tab = sh.pane_tab_strip_actives[g],
			tabs_hash  = sh.pane_tab_strip_hashes[g],
			view_w_px  = i32(math.round(vw)),
		}
		prev_sig := sh.pane_tab_scroll_sigs[g]
		sh.pane_tab_scroll_sigs[g] = cur_sig

		// C2: Only auto-scroll the active tab into view when the active tab, displayed tab set,
		// or available viewport width changed. Otherwise let the user scroll freely.
		if !prev_sig.valid || prev_sig != cur_sig {
			if at != nil && !rect_is_empty(at.rect) {
				tab_c0 := (at.rect.x0 - sc.rect.x0) + sc.scroll.x
				tab_c1 := (at.rect.x1 - sc.rect.x0) + sc.scroll.x
				sx := clamp(sc.scroll.x, 0.0, max_sx)
				if tab_c0 < sx {
					sx = tab_c0
				} else if tab_c1 > sx + vw {
					sx = tab_c1 - vw
				}
				sx = clamp(sx, 0.0, max_sx)
				if abs(sx - sc.scroll.x) > 0.25 {
					ui_shift_scroll_children_x(sc, sx)
				}
				sc.scroll_target.x = sx
			}
		} else if sc.scroll.x > max_sx + 0.25 {
			ui_shift_scroll_children_x(sc, max_sx)
			sc.scroll_target.x = min(sc.scroll_target.x, max_sx)
		}
	}
}

@(private)
build_multipane_workspace :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	tb_h := titlebar_compute_height(store.host_ctx, store.areas)
	sh.titlebar.height_dp = tb_h
	right_safe := titlebar_compute_right_inset(sh.win_w, store.host_ctx, store.areas)

	layout := shell_pane_layout(sh, store)
	sh.last_pane_layout = layout

	panes_row := ui_make_box_s(&sh.ui, "##panes_row", {})
	panes_row.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	panes_row.style.direction = .X
	ui_push_parent(&sh.ui, panes_row)

	for oi in 0 ..< layout.order_count {
		slot := layout.order[oi]
		lg := layout.groups[slot]
		if !lg.visible do continue
		build_pane_group_column(sh, store, layout.area, lg, oi == 0, right_safe, now_s)
	}

	// Draggable `6dp` L1 Translucent Split Dividers (horizontal and vertical) with 3dp hit forgiveness.
	for di in 0 ..< layout.divider_count {
		d := layout.dividers[di]
		div := ui_make_box_f(&sh.ui, {.Float_X, .Float_Y, .Draggable, .Hoverable, .Draw_Background}, "##pane_div_%d_%d", d.split_node, d.index)
		div.float_pos = {d.rect.x0 - layout.area.x0, d.rect.y0 - layout.area.y0}
		div.style.size = {ui_px(rect_w(d.rect), 1.0), ui_px(rect_h(d.rect), 1.0)}
		if d.dir == .Row {
			div.style.hit_overflow = {3.0, 0.0, 3.0, 0.0}
			div.style.cursor = .Resize_EW
		} else {
			div.style.hit_overflow = {0.0, 3.0, 0.0, 3.0}
			div.style.cursor = .Resize_NS
		}
		dsig := ui_signal_from_box(&sh.ui, div)
		div.style.background_color = (dsig.hovered || dsig.dragging) ? color_with_alpha(sh.theme.scrollbar_active_color, 0.40) : Color{}
		if dsig.dragging {
			delta := d.dir == .Row ? dsig.drag_delta.x : dsig.drag_delta.y
			if panes_drag_divider(&sh.panes, d, delta) {
				sh.effects.dirty = true
			}
		}
	}

	ui_pop_parent(&sh.ui) // panes_row
}

Tab_Bridge_Draw :: struct {
	tab_box:   ^UI_Box,
	clip_box:  ^UI_Box,
	bg:        Color,
}

@(private)
pane_pod_tab_bridge_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Tab_Bridge_Draw)(box.custom_user)
	if d == nil || d.tab_box == nil do return
	tr := d.tab_box.rect
	if rect_is_empty(tr) do return
	pod_r := box.draw_rect
	if abs(tr.y1 - pod_r.y0) > 2.5 do return
	bg := color_with_alpha(d.bg, d.bg.a * box.draw_opacity)

	lim_x0 := pod_r.x0
	lim_x1 := pod_r.x1
	if d.clip_box != nil && !rect_is_empty(d.clip_box.rect) {
		lim_x0 = max(lim_x0, d.clip_box.rect.x0)
		lim_x1 = min(lim_x1, d.clip_box.rect.x1)
	}

	// Seamless solid overlap across the tab-bottom / pod-top seam.
	x0 := max(lim_x0, tr.x0)
	x1 := min(lim_x1, tr.x1)
	if x1 > x0 {
		dl_push_rect(dl, Rect{x0, pod_r.y0 - 0.5, x1, pod_r.y0 + 1.0}, bg, 0, NO_CLIP)
	}

	// Analytical 6dp concave fillets (`Main.dc.html`, `CodingCompact.dc.html`):
	// a full SDF ring with inner radius `R = 6` (`mid_r = 9`, `thickness = 6`) clipped to the 6x6 corner square.
	R :: f32(6.0)
	if tr.x1 + 0.5 < lim_x1 && tr.x1 > lim_x0 {
		clip_r := Rect{tr.x1, tr.y1 - R, min(lim_x1, tr.x1 + R), tr.y1}
		if rect_w(clip_r) > 0.5 && rect_h(clip_r) > 0.5 {
			dl_push_arc_ring(dl, Vec2{tr.x1 + R, tr.y1 - R}, 9.0, 6.0, 0.0, f32(2.0 * math.PI), bg, clip_r)
		}
	}
	if tr.x0 - lim_x0 >= 1.0 && tr.x0 < lim_x1 {
		clip_l := Rect{max(lim_x0, tr.x0 - R), tr.y1 - R, tr.x0, tr.y1}
		if rect_w(clip_l) > 0.5 && rect_h(clip_l) > 0.5 {
			dl_push_arc_ring(dl, Vec2{tr.x0 - R, tr.y1 - R}, 9.0, 6.0, 0.0, f32(2.0 * math.PI), bg, clip_l)
		}
	}
}

@(private)
build_pane_group_column :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	area: Rect,
	lg: Pane_Layout_Group,
	is_first_visible: bool,
	right_safe: f32,
	now_s: f64,
) {
	g_idx := lg.slot
	grp := &sh.panes.groups[g_idx]
	in_titlebar := lg.touches_top
	has_right_controls := lg.has_right_controls
	merge_other_group := lg.merge_all_tabs

	col := ui_make_box_f(&sh.ui, {.Float_X, .Float_Y}, "##pane_col_%d", g_idx)
	sh.pane_col_boxes[g_idx] = col
	col.float_pos = {lg.col_rect.x0 - area.x0, lg.col_rect.y0 - area.y0}
	col.style.size = {ui_px(rect_w(lg.col_rect), 1.0), ui_px(rect_h(lg.col_rect), 1.0)}
	col.style.direction = .Y
	ui_push_parent(&sh.ui, col)

	// Respect macOS left toolbar safe inset ONLY on the unique top-left group;
	// right controls & safe inset ONLY on the unique top-right group (same group may have both).
	rail_w := shell_effective_rail_width(sh, store)
	mac_left_safe := titlebar_compute_macos_left_inset(store.host_ctx, store.areas)
	left_pad: f32 = (lg.has_left_inset && titlebar_is_macos(store.host_ctx)) ? max(0.0, mac_left_safe - rail_w) : 0.0
	right_pad: f32 = has_right_controls ? max(0.0, right_safe - PANE_MARGIN_DP) : 0.0

	est_pane_w := max(120.0, rect_w(lg.col_rect))

	show_add_btn := panes_has_addable_views(&sh.panes)
	right_w_full := has_right_controls ? titlebar_measure_right_controls_width(&sh.ui, &sh.i18n, store.user_name, false, false) : f32(0.0)
	right_w_avatar := has_right_controls ? titlebar_measure_right_controls_width(&sh.ui, &sh.i18n, store.user_name, true, false) : f32(0.0)
	right_w_classic := has_right_controls ? titlebar_measure_right_controls_width(&sh.ui, &sh.i18n, store.user_name, true, true) : f32(0.0)
	avail_full := est_pane_w - left_pad - right_pad - right_w_full
	avail_avatar := est_pane_w - left_pad - right_pad - right_w_avatar
	avail_classic := est_pane_w - left_pad - right_pad - right_w_classic

	// In ultra-narrow macOS windows (`480–530dp` with `329dp` native toolbar), move tabs cleanly to Row 2.
	tabs_on_row2 := lg.has_left_inset && has_right_controls && avail_classic < TAB_STRIP_MIN_WIDTH_DP

	changes_badge_count :: proc(store: ^proto.Stream_Store) -> int {
		if proto.store_topic_status(store, .Git_Status) == .Ready &&
		   len(store.active_session_id) > 0 &&
		   store.git_status_session == store.active_session_id &&
		   store.git_status_state == .Normal {
			return changes_total_file_count(store)
		}
		return 0
	}

	active_tab_content_mins :: proc(sh: ^Shell, tk: Pane_Kind, ch_cnt: int) -> (no_text_w: f32, with_one_char_w: f32) {
		if tk == .Chat {
			return 64.0, 64.0
		}
		w := f32(12.0 + 8.0 + 14.0 + 7.0 + 18.0) // pad 12+8, icon 14, gap 7, close 18 = 59
		if tk == .Changes && ch_cnt > 0 {
			w += 7.0 + ui_measure_text(&sh.ui, fmt.tprintf("%d", ch_cnt), UI_Font_Spec{size_dp = 9.5})
		}
		first_rune_w := f32(8.0)
		lbl_s := pane_kind_label(tk, &sh.i18n)
		if len(lbl_s) > 0 {
			first_end := len(lbl_s)
			for _, bi in lbl_s {
				if bi > 0 {
					first_end = bi
					break
				}
			}
			first_rune_w = max(6.0, ui_measure_text(&sh.ui, lbl_s[:first_end], UI_Font_Spec{size_dp = 11.0}))
		}
		return w, w + 7.0 + first_rune_w
	}

	measure_tab_w :: proc(sh: ^Shell, tk: Pane_Kind, on: bool, compact_icon: bool, ch_cnt: int) -> f32 {
		if compact_icon && !on && tk != .Chat {
			w := f32(10.0 + 14.0 + 10.0)
			if tk == .Changes && ch_cnt > 0 {
				w += 4.0 + ui_measure_text(&sh.ui, fmt.tprintf("%d", ch_cnt), UI_Font_Spec{size_dp = 9.5})
			}
			return clamp(w, 34.0, 64.0)
		}
		w := f32(12.0 + 8.0)
		if tk != .Chat {
			w += 14.0 + 7.0
		}
		w += ui_measure_text(&sh.ui, pane_kind_label(tk, &sh.i18n), UI_Font_Spec{size_dp = 11.0})
		if tk == .Changes && ch_cnt > 0 {
			w += 7.0 + ui_measure_text(&sh.ui, fmt.tprintf("%d", ch_cnt), UI_Font_Spec{size_dp = 9.5})
		}
		if tk != .Chat && on {
			w += 7.0 + 18.0
		}
		min_w := f32(64.0)
		if on && tk != .Chat {
			nt, _ := active_tab_content_mins(sh, tk, ch_cnt)
			min_w = max(min_w, nt)
		}
		return clamp(w, min_w, 192.0)
	}

	ch_cnt := changes_badge_count(store)
	total_tabs := 0
	tabs_full_w: f32 = 0.0
	tabs_compact_w: f32 = 0.0
	active_tab_full_w: f32 = 0.0
	active_tk := grp.active_tab
	first_tab_is_active := false

	if merge_other_group {
		tab_ord := 0
		g_ord: [PANE_MAX_GROUPS]int
		g_cnt := panes_order_groups(&sh.panes, &g_ord)
		for oi in 0 ..< g_cnt {
			tab_g := g_ord[oi]
			for tk in pane_group_tabs(&sh.panes.groups[tab_g]) {
				on := tab_g == g_idx && tk == grp.active_tab
				if tab_ord == 0 do first_tab_is_active = on
				fw := measure_tab_w(sh, tk, on, false, ch_cnt)
				cw := measure_tab_w(sh, tk, on, true, ch_cnt)
				tabs_full_w += fw
				tabs_compact_w += cw
				if on {
					active_tab_full_w = fw
					active_tk = tk
				}
				tab_ord += 1
			}
		}
		total_tabs = tab_ord
	} else {
		for tk, ti in pane_group_tabs(grp) {
			on := tk == grp.active_tab
			if ti == 0 do first_tab_is_active = on
			fw := measure_tab_w(sh, tk, on, false, ch_cnt)
			cw := measure_tab_w(sh, tk, on, true, ch_cnt)
			tabs_full_w += fw
			tabs_compact_w += cw
			if on {
				active_tab_full_w = fw
				active_tk = tk
			}
		}
		total_tabs = grp.tab_count
	}

	tab_gaps_w := f32(max(0, total_tabs - 1)) * 1.0
	add_slot_w := show_add_btn ? f32(28.0) : f32(0.0) // 1dp strip gap + 1dp wrap pad + 26dp button
	tabs_full_w += tab_gaps_w + add_slot_w
	tabs_compact_w += tab_gaps_w + add_slot_w

	active_no_text_w, active_one_char_w := active_tab_content_mins(sh, active_tk, ch_cnt)
	other_compact_w := max(0.0, tabs_compact_w - active_tab_full_w)
	tabs_min_w := other_compact_w + active_no_text_w

	// B2 shrink order:
	//   1) Collapse account name -> avatar only
	//   2) Collapse inactive non-Chat tabs -> icon only
	//   3) Compress active tab down to content minimum (hide text if < 1 char fits; close button never clips)
	//   4) Collapse [ Remastered | Classic ] -> [ Classic ] only
	//   5) Horizontal scroll (.Scroll_X) on tabs with `+` outside right after it
	hide_user_name := false
	classic_only := false
	icon_only_inactive := false
	compress_active := false
	hide_active_label := false
	need_tab_scroll := false
	active_min_w: f32 = active_no_text_w
	active_max_w: f32 = 192.0
	has_user_name := len(strings.trim_space(store.user_name)) > 0

	if tabs_on_row2 {
		row1_avail := max(0.0, est_pane_w - left_pad - right_pad)
		hide_user_name = has_right_controls && has_user_name && right_w_full > row1_avail
		classic_only = has_right_controls && right_w_avatar > row1_avail
		if classic_only do hide_user_name = true

		eff_avail := max(0.0, est_pane_w - 2.0)
		icon_only_inactive = tabs_full_w > eff_avail
		compress_active = icon_only_inactive && tabs_compact_w > eff_avail
		need_tab_scroll = tabs_min_w > eff_avail
		if need_tab_scroll {
			scroll_vp_w := max(active_no_text_w, eff_avail - add_slot_w)
			if active_tab_full_w <= scroll_vp_w {
				compress_active = false
				hide_active_label = false
				active_min_w = active_no_text_w
				active_max_w = 192.0
			} else if active_tk == .Chat || scroll_vp_w >= active_one_char_w {
				compress_active = true
				hide_active_label = false
				active_min_w = clamp(scroll_vp_w, active_tk == .Chat ? 64.0 : active_one_char_w, active_tab_full_w)
				active_max_w = active_min_w
			} else {
				compress_active = true
				hide_active_label = true
				active_min_w = active_no_text_w
				active_max_w = active_no_text_w
			}
		} else if compress_active {
			budget := max(active_no_text_w, eff_avail - other_compact_w)
			if active_tk != .Chat && budget < active_one_char_w {
				hide_active_label = true
				active_min_w = active_no_text_w
			} else {
				active_min_w = clamp(budget, active_tk == .Chat ? 64.0 : active_one_char_w, active_tab_full_w)
			}
		}
	} else {
		hide_user_name = has_right_controls && has_user_name && tabs_full_w > avail_full - 2.0
		eff_avail := (hide_user_name ? avail_avatar : avail_full) - 2.0
		icon_only_inactive = tabs_full_w > eff_avail
		compress_active = icon_only_inactive && tabs_compact_w > eff_avail
		if has_right_controls && (tabs_min_w > avail_avatar - 2.0 || avail_avatar < 0.0) {
			classic_only = true
			hide_user_name = true
			eff_avail = avail_classic - 2.0
			icon_only_inactive = tabs_full_w > eff_avail
			compress_active = icon_only_inactive && tabs_compact_w > eff_avail
		}
		need_tab_scroll = tabs_min_w > eff_avail
		if need_tab_scroll {
			scroll_vp_w := max(active_no_text_w, eff_avail - add_slot_w)
			if active_tab_full_w <= scroll_vp_w {
				compress_active = false
				hide_active_label = false
				active_min_w = active_no_text_w
				active_max_w = 192.0
			} else if active_tk == .Chat || scroll_vp_w >= active_one_char_w {
				compress_active = true
				hide_active_label = false
				active_min_w = clamp(scroll_vp_w, active_tk == .Chat ? 64.0 : active_one_char_w, active_tab_full_w)
				active_max_w = active_min_w
			} else {
				compress_active = true
				hide_active_label = true
				active_min_w = active_no_text_w
				active_max_w = active_no_text_w
			}
		} else if compress_active {
			budget := max(active_no_text_w, eff_avail - other_compact_w)
			if active_tk != .Chat && budget < active_one_char_w {
				hide_active_label = true
				active_min_w = active_no_text_w
			} else {
				active_min_w = clamp(budget, active_tk == .Chat ? 64.0 : active_one_char_w, active_tab_full_w)
			}
		}
	}

	// Fused L1 Titlebar (`tb_h`) for top-edge groups; plain `32dp` tab bar (NO Titlebar_Drag / Titlebar_Control) for lower groups (C6).
	tbar_drag_flag := in_titlebar ? UI_Box_Flags{.Titlebar_Drag} : UI_Box_Flags{}
	tbar := ui_make_box_f(&sh.ui, tbar_drag_flag, "##pane_tbar_%d", g_idx)
	if lg.has_left_inset {
		tbar.role = .Toolbar
		tbar.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Window_Titlebar))
		tbar.a11y_id = a11y.NODE_TITLEBAR
	}
	tbar.style.size = {ui_pct(1.0, 0.0), ui_px(lg.header_h, 1.0)}
	tbar.style.direction = .X
	tbar.style.align = {.Start, .Center}
	tbar.style.padding = {left_pad, 0, right_pad, 0}
	tbar.style.gap = 0.0
	ui_push_parent(&sh.ui, tbar)

	active_tab_box: ^UI_Box = nil
	tab_scroll_box: ^UI_Box = nil
	close_tab_kind := Pane_Kind.Chat
	close_tab_group := g_idx
	want_close_tab := false

	emit_single_pane_tab :: proc(
		sh: ^Shell,
		store: ^proto.Stream_Store,
		tab_g: int,
		ti: int,
		tk: Pane_Kind,
		on: bool,
		ctrl_flag: UI_Box_Flags,
		icon_only_inactive: bool,
		compress_active: bool,
		hide_active_label: bool,
		need_tab_scroll: bool,
		active_min_w: f32,
		active_max_w: f32,
		ch_cnt: int,
		clip_box: ^UI_Box,
		active_tab_box: ^^UI_Box,
		want_close_tab: ^bool,
		close_tab_group: ^int,
		close_tab_kind: ^Pane_Kind,
	) {
		compact_icon := icon_only_inactive && !on && tk != .Chat
		omit_label := compact_icon || (on && hide_active_label && tk != .Chat)
		tab := ui_make_box_f(&sh.ui, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + ctrl_flag, "##ptab_%d_%d", tab_g, ti)
		tab.role = .Tab
		tab.aria.label = ui_frame_string(&sh.ui, pane_kind_label(tk, &sh.i18n))
		tab.aria.selected = on
		tab_strict: f32 = (on && compress_active && !need_tab_scroll && !omit_label) ? 0.0 : 1.0
		tab.style.size = {UI_Size{kind = .Children_Sum, strictness = tab_strict}, ui_px(32.0, 1.0)}
		if compact_icon {
			tab.style.min_size = {34.0, 32.0}
			tab.style.max_size = {64.0, 32.0}
			tab.style.align = {.Center, .Center}
			tab.style.padding = {10.0, 0, 10.0, 0}
			tab.style.gap = 4.0
		} else {
			tab.style.min_size = {on ? active_min_w : 64.0, 32.0}
			tab.style.max_size = {on ? active_max_w : 192.0, 32.0}
			tab.style.align = {.Start, .Center}
			tab.style.padding = {12.0, 0, 8.0, 0}
			tab.style.gap = 7.0
		}
		tab.style.align_self = {.None, .End}
		tab.style.direction = .X
		tab.style.border_radius = {6.0, 6.0, 0.0, 0.0}
		tab.style.cursor = .Pointer

		sig := ui_signal_from_box(&sh.ui, tab)
		append(&sh.pane_tab_hits, Pane_Tab_Hit{
			group_idx = tab_g,
			kind      = tk,
			box       = tab,
			clip_box  = clip_box,
		})
		if on {
			active_tab_box^ = tab
			tab.style.background_color = sh.theme.background
		} else {
			tab.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * tab.hot_t)
		}
		if sig.clicked {
			sh.panes.groups[tab_g].active_tab = tk
			sh.panes.active_group = tab_g
			shell_sync_composer_visibility(sh, store)
			sh.effects.dirty = true
		}

		on_f: f32 = on ? 1.0 : 0.0
		ink := color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, max(tab.hot_t, on_f))

		ui_push_parent(&sh.ui, tab)
		if tk != .Chat {
			ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##ptabic_%d_%d", tab_g, ti)
			ic.icon = pane_kind_icon(tk)
			ic.icon_size = 14.0
			ic.icon_color = ink
			ic.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
		}
		if !omit_label {
			lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ptabl_%d_%d", tab_g, ti)
			lbl.text = ui_frame_string(&sh.ui, pane_kind_label(tk, &sh.i18n))
			lbl.style.size = {UI_Size{kind = .Text_Content, value = 0, strictness = 0.0}, ui_px(22.0, 1.0)}
			lbl.style.font = {size_dp = 11.0}
			lbl.style.text_color = ink
			lbl.style.text_align = .Center_Left
		}

		if tk == .Changes && ch_cnt > 0 {
			em := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##ptab_cnt_%d_%d", tab_g, ti)
			em.text = ui_frame_string(&sh.ui, fmt.tprintf("%d", ch_cnt))
			em.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
			em.style.font = {size_dp = 9.5}
			em.style.text_color = sh.theme.l1_dim_color
		}
		if tk != .Chat && on {
			xbtn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##ptabx_%d_%d", tab_g, ti)
			xbtn.role = .Button
			xbtn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Tab_Close_Tab))
			xbtn.style.size = {ui_px(18.0, 1.0), ui_px(18.0, 1.0)}
			xbtn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			xbtn.style.hit_overflow = {2.0, 2.0, 2.0, 2.0}
			xbtn.style.cursor = .Pointer
			xbtn.icon = .X
			xbtn.icon_size = 12.0
			xsig := ui_signal_from_box(&sh.ui, xbtn)
			xbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10 * xbtn.hot_t)
			xbtn.icon_color = color_lerp(color_with_alpha(sh.theme.text_color, 0.75), sh.theme.text_color, xbtn.hot_t)
			if xsig.clicked {
				want_close_tab^ = true
				close_tab_group^ = tab_g
				close_tab_kind^ = tk
			}
		}
		ui_pop_parent(&sh.ui)
	}

	emit_pane_tab_strip_contents :: proc(
		sh: ^Shell,
		store: ^proto.Stream_Store,
		grp: ^Pane_Group,
		g_idx: int,
		merge_other_group: bool,
		in_titlebar: bool,
		icon_only_inactive: bool,
		compress_active: bool,
		hide_active_label: bool,
		need_tab_scroll: bool,
		active_min_w: f32,
		active_max_w: f32,
		ch_cnt: int,
		show_add_btn: bool,
		now_s: f64,
		active_tab_box: ^^UI_Box,
		tab_scroll_box: ^^UI_Box,
		want_close_tab: ^bool,
		close_tab_group: ^int,
		close_tab_kind: ^Pane_Kind,
	) {
		ctrl_flag := in_titlebar ? UI_Box_Flags{.Titlebar_Control} : UI_Box_Flags{}

		// Scrollable tab container: only activates `.Scroll_X` when compressed tabs still overflow (B2/C2).
		// `.Wheel_Y_To_X` maps vertical wheel delta to horizontal scroll ONLY for tab strips.
		sc_flags := need_tab_scroll ? UI_Box_Flags{.Clip, .Scroll_X, .Wheel_Y_To_X} : UI_Box_Flags{}
		if in_titlebar && !need_tab_scroll {
			sc_flags += {.Titlebar_Drag}
		}
		tscroll := ui_make_box_f(&sh.ui, sc_flags, "##pane_tscroll_%d", g_idx)
		if need_tab_scroll {
			tscroll.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
			tscroll.style.edge_fade = {10.0, 0.0, 10.0, 0.0}
			_ = ui_signal_from_box(&sh.ui, tscroll)
		} else {
			tscroll.style.size = {UI_Size{kind = .Children_Sum, strictness = compress_active ? 0.0 : 1.0}, ui_pct(1.0, 0.0)}
			tscroll.scroll.x = 0.0
			tscroll.scroll_target.x = 0.0
		}
		tscroll.style.direction = .X
		tscroll.style.align = {.Start, .End}
		tscroll.style.gap = 1.0
		tab_scroll_box^ = tscroll

		strip_hash: u64 = 14695981039346656037
		clip_for_hit := need_tab_scroll ? tscroll : nil
		ui_push_parent(&sh.ui, tscroll)
		if merge_other_group {
			g_ord: [PANE_MAX_GROUPS]int
			g_cnt := panes_order_groups(&sh.panes, &g_ord)
			for oi in 0 ..< g_cnt {
				tab_g := g_ord[oi]
				for tk, ti in pane_group_tabs(&sh.panes.groups[tab_g]) {
					strip_hash = (strip_hash ~ u64((tab_g + 1) * 31 + int(tk) + 1)) * 1099511628211
					on := tab_g == g_idx && tk == grp.active_tab
					emit_single_pane_tab(sh, store, tab_g, ti, tk, on, ctrl_flag, icon_only_inactive, compress_active, hide_active_label, need_tab_scroll, active_min_w, active_max_w, ch_cnt, clip_for_hit, active_tab_box, want_close_tab, close_tab_group, close_tab_kind)
				}
			}
		} else {
			for tk, ti in pane_group_tabs(grp) {
				strip_hash = (strip_hash ~ u64((g_idx + 1) * 31 + int(tk) + 1)) * 1099511628211
				on := tk == grp.active_tab
				emit_single_pane_tab(sh, store, g_idx, ti, tk, on, ctrl_flag, icon_only_inactive, compress_active, hide_active_label, need_tab_scroll, active_min_w, active_max_w, ch_cnt, clip_for_hit, active_tab_box, want_close_tab, close_tab_group, close_tab_kind)
			}
		}
		ui_pop_parent(&sh.ui) // tscroll
		sh.pane_tab_strip_hashes[g_idx] = strip_hash
		sh.pane_tab_strip_actives[g_idx] = grp.active_tab

		// `+` Add View trigger sits OUTSIDE the horizontal scroll container right after it (`B2`).
		// Hidden when all 5 optional views are already open across groups (`A4`).
		if show_add_btn {
			add_wrap := ui_make_box_f(&sh.ui, {}, "##pane_add_wrap_%d", g_idx)
			add_wrap.style.size = {ui_px(27.0, 1.0), ui_px(29.0, 1.0)}
			add_wrap.style.align_self = {.None, .End}
			add_wrap.style.padding = {1.0, 0.0, 0.0, 3.0} // + 1dp strip gap = 2dp from last tab; 3dp from bottom
			ui_push_parent(&sh.ui, add_wrap)

			add_open := sh.menu.open && sh.menu.root_sub_id == .Root_Add_View && sh.menu.add_view_has_target && sh.menu.add_view_target_group == g_idx
			add_btn := ui_make_box_f(&sh.ui, UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background} + ctrl_flag, "##pane_add_%d", g_idx)
			add_btn.icon = .Plus
			add_btn.icon_size = 16.0
			add_btn.role = .Button
			add_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Tab_Add_View))
			add_btn.aria.expanded = add_open
			add_btn.style.size = {ui_px(26.0, 1.0), ui_px(26.0, 1.0)}
			add_btn.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			add_btn.style.cursor = .Pointer
			add_sig := ui_signal_from_box(&sh.ui, add_btn)
			add_a: f32 = add_open ? 0.10 : max(0.10 * add_btn.hot_t, 0.18 * add_btn.active_t)
			add_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, add_a)
			add_btn.icon_color = color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, add_open ? 1.0 : add_btn.hot_t)
			grp.add_rect = add_btn.rect
			if add_sig.clicked {
				sync_menu_context(sh, store)
				menu_open_add_view(&sh.menu, Vec2{add_btn.rect.x0, add_btn.rect.y1 + 4.0}, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n, g_idx)
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		} else {
			grp.add_rect = {}
		}
	}

	// Left clipped tab strip (empty drag spacer when tabs drop to Row 2 on ultra-narrow macOS windows)
	tstrip := ui_make_box_f(&sh.ui, UI_Box_Flags{.Clip} + tbar_drag_flag, "##pane_tstrip_%d", g_idx)
	tstrip.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	tstrip.style.direction = .X
	tstrip.style.align = {.Start, .End}
	tstrip.style.gap = 1.0
	ui_push_parent(&sh.ui, tstrip)
	if !tabs_on_row2 {
		emit_pane_tab_strip_contents(sh, store, grp, g_idx, merge_other_group, in_titlebar, icon_only_inactive, compress_active, hide_active_label, need_tab_scroll, active_min_w, active_max_w, ch_cnt, show_add_btn, now_s, &active_tab_box, &tab_scroll_box, &want_close_tab, &close_tab_group, &close_tab_kind)
	}
	if tabs_on_row2 || !need_tab_scroll {
		sp := ui_make_box_f(&sh.ui, tbar_drag_flag, "##pane_sp_%d", g_idx)
		sp.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	}
	ui_pop_parent(&sh.ui) // tstrip

	// Rightmost group gets Titlebar right controls (`WindowActions.dc.html`)
	if has_right_controls {
		tb_act := titlebar_build_right_controls(&sh.titlebar, &sh.ui, &sh.theme, &sh.i18n, store.user_name, hide_user_name, classic_only)
		handle_titlebar_action(sh, store, tb_act, now_s)
	}
	ui_pop_parent(&sh.ui) // tbar

	// Row-2 tab bar below the native toolbar band for ultra-narrow macOS windows (`480–530dp`)
	if tabs_on_row2 {
		r2 := ui_make_box_f(&sh.ui, {.Clip}, "##pane_tstrip_row2_%d", g_idx)
		r2.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		r2.style.direction = .X
		r2.style.align = {.Start, .End}
		r2.style.gap = 1.0
		ui_push_parent(&sh.ui, r2)
		emit_pane_tab_strip_contents(sh, store, grp, g_idx, merge_other_group, false, icon_only_inactive, compress_active, hide_active_label, need_tab_scroll, active_min_w, active_max_w, ch_cnt, show_add_btn, now_s, &active_tab_box, &tab_scroll_box, &want_close_tab, &close_tab_group, &close_tab_kind)
		ui_pop_parent(&sh.ui)
	}

	sh.pane_tab_scroll_boxes[g_idx] = tab_scroll_box
	sh.pane_active_tab_boxes[g_idx] = active_tab_box

	if want_close_tab {
		panes_close_tab(&sh.panes, close_tab_group, close_tab_kind)
		shell_sync_composer_visibility(sh, store)
		sh.effects.dirty = true
	}

	// L2 Solid `6dp` Rounded Reading Pod — borderless (`Main.dc.html`, `CodingCompact.dc.html`).
	// Top-left corner is square (`0`) ONLY when the active tab's left edge aligns with the pod's left edge.
	strip_left_pad := tabs_on_row2 ? f32(0.0) : left_pad
	active_flush_left := first_tab_is_active && strip_left_pad < 1.0 && (!need_tab_scroll || (tab_scroll_box != nil && tab_scroll_box.scroll.x < 0.5))
	pod := ui_make_box_f(&sh.ui, {.Clip, .Draw_Background, .Clickable}, "##pane_pod_%d", g_idx)
	pod.role = .Group
	if is_first_visible {
		pod.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Window_Workspace_Content))
		pod.a11y_id = a11y.NODE_CONTENT_POD
	}
	pod.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	pod.style.direction = .Y
	pod.style.background_color = sh.theme.background
	pod.style.border_radius = {active_flush_left ? 0.0 : PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	pod.style.clip_overflow = {1.0, 1.0, 1.0, 1.0}
	sh.pod_bridge_draws[g_idx] = Tab_Bridge_Draw{tab_box = active_tab_box, clip_box = need_tab_scroll ? tab_scroll_box : nil, bg = sh.theme.background}
	pod.custom_draw = pane_pod_tab_bridge_draw
	pod.custom_user = &sh.pod_bridge_draws[g_idx]
	psig := ui_signal_from_box(&sh.ui, pod)
	if psig.pressed {
		sh.panes.active_group = g_idx
	}
	grp.rect = pod.rect
	sh.pane_pod_boxes[g_idx] = pod

	ui_push_parent(&sh.ui, pod)
	live_pane_w := rect_w(lg.pod_rect)
	live_pane_h := max(60.0, rect_h(lg.pod_rect) - (tabs_on_row2 ? 32.0 : 0.0))
	switch grp.active_tab {
	case .Chat:             build_chat_pane(sh, store, now_s)
	case .Changes:          build_changes_pane(sh, store, g_idx, live_pane_w, live_pane_h)
	case .Files:            build_files_pane(sh, store, g_idx, live_pane_h)
	case .Terminals:        build_terminals_pane(sh, store, g_idx)
	case .Markdown:         build_markdown_pane(sh, store, g_idx)
	case .Canvas:           build_canvas_pane(sh, store, g_idx)
	case .Html_Widget:      build_widget_pane(sh, store, g_idx)
	case .Session_Info:     build_session_info_pane(sh, store, g_idx)
	case .Session_Settings: build_session_settings_pane(sh, store, g_idx)
	case .Summary:          build_summary_pane(sh, store, g_idx)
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

	pod := ui_make_box_s(&sh.ui, "##content_pod", {.Clip, .Draw_Background})
	pod.role = .Group
	pod.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Window_Workspace_Content))
	pod.a11y_id = a11y.NODE_CONTENT_POD
	pod.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	pod.style.direction = .Y
	pod.style.background_color = sh.theme.background
	pod.style.border_radius = {PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP, PANE_RADIUS_DP}
	pod.style.clip_overflow = {1.0, 1.0, 1.0, 1.0}
	ui_push_parent(&sh.ui, pod)
	body_fn(sh, store, now_s)
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Sidebar Rail (`Rail.dc.html` & `RailCompact.dc.html`)
// ============================================================================

@(private)
build_sidebar_rail :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	forced_mini := shell_rail_is_forced_mini(sh, store)
	mini := sh.rail_collapsed || forced_mini
	rail_w := mini ? RAIL_COLLAPSED_W_DP : clamp(sh.rail_width, RAIL_MIN_W_DP, min(RAIL_MAX_W_DP, sh.win_w * 0.42))
	tb_h := titlebar_compute_height(store.host_ctx, store.areas)

	rail_l1_icon_btn :: proc(
		sh: ^Shell,
		id: string,
		icon: Icon_Kind,
		aria_label: string,
		size_dp: f32,
		active: bool,
		show_badge_dot: bool = false,
		a11y_id: u64 = 0,
	) -> UI_Signal {
		box := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable, .Draw_Background})
		box.icon = icon
		box.icon_size = 16.0
		box.role = .Button
		box.aria.label = ui_frame_string(&sh.ui, aria_label)
		box.aria.selected = active
		box.a11y_id = a11y_id
		box.style.size = {ui_px(size_dp, 1.0), ui_px(size_dp, 1.0)}
		box.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		box.style.cursor = .Pointer

		sig := ui_signal_from_box(&sh.ui, box)
		a: f32 = active ? 0.12 : 0.0
		if !active do a = max(a, 0.10 * box.hot_t)
		a = max(a, 0.18 * box.active_t)
		box.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, a)
		active_f: f32 = active ? 1.0 : 0.0
		box.icon_color = color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, max(box.hot_t, active_f))

		if show_badge_dot {
			ui_push_parent(&sh.ui, box)
			dot := ui_make_box_f(&sh.ui, {.Float_X, .Float_Y, .Draw_Background, .No_Touchy}, "%s##dot", id)
			dot.float_pos = {size_dp - 10.0, 4.0} // right: 4dp, top: 4dp, 6x6 circle
			dot.style.size = {ui_px(6.0, 1.0), ui_px(6.0, 1.0)}
			dot.style.border_radius = {3.0, 3.0, 3.0, 3.0}
			dot.style.background_color = sh.theme.accent_color
			ui_pop_parent(&sh.ui)
		}
		return sig
	}

	rail_home_logo_btn :: proc(sh: ^Shell, id: string, size_dp: f32, active: bool) -> UI_Signal {
		box := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable, .Draw_Background})
		box.role = .Button
		box.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Open_Home))
		box.aria.selected = active
		box.style.size = {ui_px(size_dp, 1.0), ui_px(size_dp, 1.0)}
		box.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		box.style.cursor = .Pointer
		sh.logo_draw_rail = Pi_Logo_Draw{size_dp = 18.0, multicolor = true}
		box.custom_draw = pi_logo_custom_draw
		box.custom_user = &sh.logo_draw_rail

		sig := ui_signal_from_box(&sh.ui, box)
		a: f32 = active ? 0.12 : 0.0
		if !active do a = max(a, 0.10 * box.hot_t)
		a = max(a, 0.18 * box.active_t)
		box.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, a)
		return sig
	}

	rail_section_heading :: proc(sh: ^Shell, id, text: string) {
		hdr := ui_make_box_s(&sh.ui, id, {.Draw_Text, .No_Touchy})
		hdr.text = ui_frame_string(&sh.ui, text)
		hdr.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
		hdr.style.padding = {8.0, 12.0, 8.0, 4.0}
		hdr.style.font = {size_dp = 10.0}
		hdr.style.text_color = sh.theme.l1_dim_color
		hdr.style.text_align = .Top_Left
	}

	rail := ui_make_box_s(&sh.ui, "##sidebar_rail", {.Clip})
	rail.role = .Group
	rail.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_A11y_Label))
	rail.a11y_id = a11y.NODE_SIDEBAR
	rail.style.size = {ui_px(rail_w, 1.0), ui_pct(1.0, 0.0)}
	rail.style.direction = .Y
	ui_push_parent(&sh.ui, rail)

	// Top bar matches titlebar height (`38dp` macOS / `48dp` Windows) and remains blank for window dragging.
	rtop := ui_make_box_s(&sh.ui, "##rail_top", {.Titlebar_Drag})
	rtop.style.size = {ui_pct(1.0, 0.0), ui_px(tb_h, 1.0)}

	inbox_aria := store.inbox_unread_count > 0 ? shell_tr_count(sh, .Rail_Inbox_Unread_One, .Rail_Inbox_Unread_Other, store.inbox_unread_count) : shell_tr(sh, .Inbox_Title)

	if !mini {
		// Single scrollable rail area (`Rail.dc.html`): padding `4px 8px`, zero row gap,
		// containing New, Search, Pinned, Projects, Sessions, and Archive.
		slist := ui_scroll_begin(&sh.ui, "##rail_sessions_scroll", {8.0, 4.0, 8.0, 4.0}, 0.0)
		slist.style.clip_overflow = {0.0, 1.0, 0.0, 1.0}
		slist.role = .Listbox
		slist.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Sessions))
		slist.a11y_id = a11y.NODE_SESSION_LIST

		// 1. `New` full-width row (32dp, no shortcut label, active on Start page)
		new_active := store.route_kind == .Start_Project
		nrow := ui_make_box_s(&sh.ui, "##rail_new_btn", {.Clickable, .Hoverable, .Draw_Background})
		nrow.role = .Button
		nrow.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_New_Session))
		nrow.aria.selected = new_active
		nrow.a11y_id = a11y.NODE_BTN_NEW_SESSION
		nrow.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		nrow.style.direction = .X
		nrow.style.align = {.Start, .Center}
		nrow.style.padding = {8.0, 0, 8.0, 0}
		nrow.style.gap = 8.0
		nrow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		nrow.style.cursor = .Pointer
		nsig := ui_signal_from_box(&sh.ui, nrow)
		nrow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, new_active ? 0.12 : max(0.06 * nrow.hot_t, 0.16 * nrow.active_t))
		if nsig.clicked {
			open_new_session_page(sh, store)
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, nrow)
		new_ink := color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, new_active ? 1.0 : nrow.hot_t)
		nic := ui_make_box_s(&sh.ui, "##rail_nic", {.No_Touchy})
		nic.icon = .Plus
		nic.icon_size = 16.0
		nic.icon_color = new_ink
		nic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
		nlbl := ui_make_box_s(&sh.ui, "##rail_nlbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
		nlbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_New))
		nlbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
		nlbl.style.font = {size_dp = 11.5, weight = new_active ? 600 : 400}
		nlbl.style.text_color = new_ink
		nlbl.style.text_align = .Center_Left
		ui_pop_parent(&sh.ui)

		// 2. `Search` full-width row (32dp, trailing plain shortcut text in L1 dim color)
		srow := ui_make_box_s(&sh.ui, "##rail_search_btn", {.Clickable, .Hoverable, .Draw_Background})
		srow.role = .Button
		srow.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Palette_Search_Label))
		srow.a11y_id = a11y.NODE_BTN_SIDEBAR_SEARCH
		srow.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		srow.style.direction = .X
		srow.style.align = {.Start, .Center}
		srow.style.padding = {8.0, 0, 8.0, 0}
		srow.style.gap = 8.0
		srow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		srow.style.cursor = .Pointer
		ssig := ui_signal_from_box(&sh.ui, srow)
		srow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, max(0.06 * srow.hot_t, 0.16 * srow.active_t))
		if ssig.clicked {
			shell_cancel_ime_composition(sh)
			shell_open_palette(sh, store, now_s)
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, srow)
		search_ink := color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, srow.hot_t)
		sic := ui_make_box_s(&sh.ui, "##rail_sic", {.No_Touchy})
		sic.icon = .Search
		sic.icon_size = 16.0
		sic.icon_color = search_ink
		sic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
		slbl := ui_make_box_s(&sh.ui, "##rail_slbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
		slbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Search))
		slbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
		slbl.style.font = {size_dp = 11.5}
		slbl.style.text_color = search_ink
		slbl.style.text_align = .Center_Left
		skbd := ui_make_box_s(&sh.ui, "##rail_skbd", {.Draw_Text, .No_Touchy})
		skbd.text = ui_frame_string(&sh.ui, shortcut_format(store.host_ctx.platform, .Command_Menu))
		skbd.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
		skbd.style.font = {size_dp = 10.0}
		skbd.style.text_color = sh.theme.l1_dim_color
		skbd.style.text_align = .Center_Right
		ui_pop_parent(&sh.ui)

		sess_status := proto.store_topic_status(store, .Sessions_List)
		sess_error := proto.store_topic_error(store, .Sessions_List)

		build_rail_sessions_error_box :: proc(sh: ^Shell, store: ^proto.Stream_Store, id_prefix: string, err_detail: string, now_s: f64) {
			card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "%s_box", id_prefix)
			card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			card.style.direction = .Y
			card.style.align = {.Start, .Start}
			card.style.padding = {10.0, 8.0, 10.0, 8.0}
			card.style.gap = 6.0
			card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			card.style.background_color = color_with_alpha(sh.theme.status_red, 0.10)
			card.style.border_color = color_with_alpha(sh.theme.status_red, 0.30)
			card.style.border_width = 1.0
			ui_push_parent(&sh.ui, card)

			hdr := ui_make_box_f(&sh.ui, {}, "%s_hdr", id_prefix)
			hdr.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
			hdr.style.direction = .X
			hdr.style.align = {.Start, .Center}
			hdr.style.gap = 6.0
			ui_push_parent(&sh.ui, hdr)

			eic := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s_ic", id_prefix)
			eic.icon = .Alert_Circle
			eic.icon_size = 13.0
			eic.icon_color = sh.theme.status_red
			eic.style.size = {ui_px(14.0), ui_px(14.0)}

			et := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_title", id_prefix)
			et.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Load_Failed))
			et.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
			et.style.font = {size_dp = 11.0, weight = 600}
			et.style.text_color = sh.theme.text_color
			ui_pop_parent(&sh.ui)

			if len(err_detail) > 0 {
				ed := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_detail", id_prefix)
				ed.text = ui_frame_string(&sh.ui, err_detail)
				ed.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
				ed.style.font = {size_dp = 10.5}
				ed.style.text_color = sh.theme.l1_muted_color
			}

			rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s_retry", id_prefix), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
			if rsig.clicked {
				if !store.connected || !store.hello_valid {
					shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
				} else {
					shell_request_topic_retry(sh, .Sessions_List)
				}
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		}

		if sess_status == .Failed && len(store.sessions) > 0 {
			build_rail_sessions_error_box(sh, store, "##rail_sess_err_inline", sess_error, now_s)
		}

		// Pinned Group
		has_pinned := false
		for row in store.sessions {
			if row.pinned && !row.archived { has_pinned = true; break }
		}
		if has_pinned {
			rail_section_heading(sh, "##sec_pinned", shell_tr(sh, .Rail_Pinned))
			for row, idx in store.sessions {
				if !row.pinned || row.archived do continue
				is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
				rsig := ui_session_row(&sh.ui, &sh.theme, &sh.i18n, row, idx, is_act, shell_a11y_id_for_session(sh, row.id), false, shell_format_time(sh, row.updated_at_ms))
				if rsig.clicked {
					select_session_by_id(sh, store, row.id)
					sh.effects.dirty = true
				}
			}
		}

		// Collapsible Project Folder Tree (no leading chevron; Folder / Folder_Open toggles expand state)
		if len(store.projects) > 0 {
			rail_section_heading(sh, "##sec_projects", shell_tr(sh, .Rail_Projects))
			for proj, pi in store.projects {
				if proj.archived do continue
				shut := sh.collapsed_projects[proj.id]
				prow := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##proj_row_%d", pi)
				prow.role = .Button
				prow.aria.label = ui_frame_string(&sh.ui, proj.name)
				prow.aria.expanded = !shut
				prow.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
				prow.style.direction = .X
				prow.style.align = {.Start, .Center}
				prow.style.padding = {8.0, 0, 8.0, 0}
				prow.style.gap = 8.0
				prow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
				prow.style.cursor = .Pointer
				psig := ui_signal_from_box(&sh.ui, prow)
				prow.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, max(0.06 * prow.hot_t, 0.16 * prow.active_t))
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
				proj_ink := color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, prow.hot_t)
				fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##proj_ic_%d", pi)
				fic.icon = shut ? .Folder : .Folder_Open
				fic.icon_size = 16.0
				fic.icon_color = proj_ink
				fic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
				pn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##proj_nm_%d", pi)
				pn.text = ui_frame_string(&sh.ui, proj.name)
				pn.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
				pn.style.font = {size_dp = 11.5}
				pn.style.text_color = proj_ink
				pn.style.text_align = .Center_Left
				ui_pop_parent(&sh.ui)

				if !shut {
					for row, idx in store.sessions {
						if row.archived || row.pinned || row.project_id != proj.id do continue
						is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
						rsig := ui_session_row(&sh.ui, &sh.theme, &sh.i18n, row, idx, is_act, shell_a11y_id_for_session(sh, row.id), true, shell_format_time(sh, row.updated_at_ms))
						if rsig.clicked {
							select_session_by_id(sh, store, row.id)
							sh.effects.dirty = true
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
			rail_section_heading(sh, "##sec_sessions", shell_tr(sh, .Rail_Sessions))
			if len(store.sessions) == 0 {
				if sess_status == .Failed {
					build_rail_sessions_error_box(sh, store, "##rail_sess_err_empty", sess_error, now_s)
				} else if !store.connected || !store.hello_valid || sess_status == .Disconnected {
					empty := ui_make_box_s(&sh.ui, "##rail_empty_msg", {.Draw_Text, .Text_Wrap, .No_Touchy})
					empty.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Waiting_Connection))
					empty.style.size = {ui_pct(1.0, 0.0), ui_text_sz(8.0, 1.0)}
					empty.style.padding = {8.0, 4.0, 8.0, 4.0}
					empty.style.font = {size_dp = 11.0}
					empty.style.text_color = sh.theme.l1_muted_color
				} else if sess_status == .Loading {
					empty := ui_make_box_s(&sh.ui, "##rail_loading_msg", {.Draw_Text, .No_Touchy})
					empty.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Loading))
					empty.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
					empty.style.padding = {8.0, 4.0, 8.0, 4.0}
					empty.style.font = {size_dp = 11.0}
					empty.style.text_color = sh.theme.l1_muted_color
				} else {
					empty := ui_make_box_s(&sh.ui, "##rail_empty_msg", {.Draw_Text, .Text_Wrap, .No_Touchy})
					empty.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Empty_Sessions))
					empty.style.size = {ui_pct(1.0, 0.0), ui_text_sz(8.0, 1.0)}
					empty.style.padding = {8.0, 4.0, 8.0, 4.0}
					empty.style.font = {size_dp = 11.0}
					empty.style.text_color = sh.theme.l1_muted_color
				}
			} else {
				for row, idx in store.sessions {
					if row.pinned || row.archived || len(row.project_id) > 0 do continue
					is_act := row.id == store.active_session_id && store.route_kind == .Coding_Session
					rsig := ui_session_row(&sh.ui, &sh.theme, &sh.i18n, row, idx, is_act, shell_a11y_id_for_session(sh, row.id), false, shell_format_time(sh, row.updated_at_ms))
					if rsig.clicked {
						select_session_by_id(sh, store, row.id)
						sh.effects.dirty = true
					}
				}
			}
		}

		// Archive Section Row (`8dp` top spacing, `32dp` row, `14dp` trailing chevron)
		arch_sp := ui_make_box_s(&sh.ui, "##rail_arch_sp", {.No_Touchy})
		arch_sp.style.size = {ui_pct(1.0, 0.0), ui_px(8.0, 1.0)}

		arch := ui_make_box_s(&sh.ui, "##rail_archive", {.Clickable, .Hoverable, .Draw_Background})
		arch.role = .Button
		arch.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Archive))
		arch.aria.expanded = sh.archive_expanded
		arch.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
		arch.style.direction = .X
		arch.style.align = {.Start, .Center}
		arch.style.padding = {8.0, 0, 8.0, 0}
		arch.style.gap = 8.0
		arch.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		arch.style.cursor = .Pointer
		asig := ui_signal_from_box(&sh.ui, arch)
		arch.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, max(0.06 * arch.hot_t, 0.16 * arch.active_t))
		if asig.clicked {
			sh.archive_expanded = !sh.archive_expanded
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, arch)
		arch_ink := color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, arch.hot_t)
		aic := ui_make_box_s(&sh.ui, "##rail_arch_ic", {.No_Touchy})
		aic.icon = .Archive
		aic.icon_size = 16.0
		aic.icon_color = arch_ink
		aic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
		albl := ui_make_box_s(&sh.ui, "##rail_arch_l", {.Draw_Text, .Text_Truncate, .No_Touchy})
		albl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Archive))
		albl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
		albl.style.font = {size_dp = 11.5}
		albl.style.text_color = arch_ink
		albl.style.text_align = .Center_Left
		ach := ui_make_box_s(&sh.ui, "##rail_arch_ch", {.No_Touchy})
		ach.icon = sh.archive_expanded ? .Chevron_Down : .Chevron_Right
		ach.icon_size = 14.0
		ach.icon_color = arch_ink
		ach.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
		ui_pop_parent(&sh.ui)

		// B1: Expanded archived sessions list (plugin order, click = restore & open, no context menu) + "View all in Classic"
		if sh.archive_expanded {
			arch_count := 0
			for row, idx in store.sessions {
				if !row.archived do continue
				arch_count += 1
				restoring := shell_is_session_restoring(sh, row.id)
				title := session_display_title(row, &sh.i18n)
				aria_lbl := shell_tr_fmt(sh, .Rail_Archive_Restore_And_Open, {{key = "title", value = title}})
				row_flags := restoring ? UI_Box_Flags{.Draw_Background, .Disabled} : UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background}
				arow := ui_make_box_f(&sh.ui, row_flags, "##rail_arch_item_%d", idx)
				arow.role = .Button
				arow.aria.label = ui_frame_string(&sh.ui, aria_lbl)
				arow.aria.disabled = restoring
				arow.style.size = {ui_pct(1.0, 0.0), ui_px(32.0, 1.0)}
				arow.style.direction = .X
				arow.style.align = {.Start, .Center}
				arow.style.padding = {32.0, 0, 8.0, 0}
				arow.style.gap = 8.0
				arow.style.border_radius = {6.0, 6.0, 6.0, 6.0}
				arow.style.cursor = restoring ? .Default : .Pointer
				arsig := ui_signal_from_box(&sh.ui, arow)
				arow.style.background_color = restoring ? Color{} : color_with_alpha(sh.theme.overlay_tint_color, max(0.06 * arow.hot_t, 0.16 * arow.active_t))
				if arsig.clicked && !restoring {
					_ = shell_restore_archived_session(sh, store, row.id)
				}
				ui_push_parent(&sh.ui, arow)
				txt_ink := restoring ? sh.theme.l1_dim_color : color_lerp(sh.theme.l1_muted_color, sh.theme.text_color, arow.hot_t)
				al := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##rail_arch_lbl_%d", idx)
				al.text = ui_frame_string(&sh.ui, title)
				al.style.size = {ui_grow(1.0, 0.0), ui_px(22.0, 1.0)}
				al.style.font = {size_dp = 11.5}
				al.style.text_color = txt_ink
				al.style.text_align = .Center_Left

				if arsig.hovered && !restoring {
					ric := ui_make_box_f(&sh.ui, {.No_Touchy}, "##rail_arch_ric_%d", idx)
					ric.icon = .Rotate_CCW
					ric.icon_size = 14.0
					ric.icon_color = sh.theme.l1_muted_color
					ric.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}
				} else {
					ts := shell_format_time(sh, row.updated_at_ms)
					if len(ts) > 0 {
						ats := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##rail_arch_ts_%d", idx)
						ats.text = ui_frame_string(&sh.ui, ts)
						ats.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
						ats.style.font = {size_dp = 10.0}
						ats.style.text_color = sh.theme.l1_dim_color
						ats.style.text_align = .Center_Right
					}
				}
				ui_pop_parent(&sh.ui)
			}

			if arch_count == 0 {
				aempty := ui_make_box_s(&sh.ui, "##rail_arch_empty", {.Draw_Text, .Text_Wrap, .No_Touchy})
				aempty.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Archive_Empty))
				aempty.style.size = {ui_pct(1.0, 0.0), ui_text_sz(8.0, 1.0)}
				aempty.style.padding = {32.0, 4.0, 8.0, 4.0}
				aempty.style.font = {size_dp = 11.0}
				aempty.style.text_color = sh.theme.l1_dim_color
			}

			acls := ui_make_box_s(&sh.ui, "##rail_arch_classic", {.Clickable, .Hoverable, .Draw_Background, .Draw_Text, .Text_Truncate})
			acls.role = .Button
			acls.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Archive_View_All_Classic))
			acls.text = ui_frame_string(&sh.ui, shell_tr(sh, .Rail_Archive_View_All_Classic))
			acls.style.size = {ui_pct(1.0, 0.0), ui_px(30.0, 1.0)}
			acls.style.padding = {32.0, 0, 8.0, 0}
			acls.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			acls.style.font = {size_dp = 11.0}
			acls.style.text_align = .Center_Left
			acls.style.cursor = .Pointer
			acsig := ui_signal_from_box(&sh.ui, acls)
			acls.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, max(0.06 * acls.hot_t, 0.16 * acls.active_t))
			acls.style.text_color = color_lerp(sh.theme.l1_dim_color, sh.theme.text_color, acls.hot_t)
			if acsig.clicked {
				open_in_classic(sh, store, len(store.route) > 0 ? store.route : proto.route_home())
				sh.effects.dirty = true
			}
		}

		ui_scroll_end(&sh.ui)

		// Expanded Rail Footer (`44dp`, padding `0 8 6 8`, gap `2`, `28dp` buttons):
		// Home (18dp multicolor Pi logo) | Collapse | flex spacer | Inbox (6dp accent dot) | Settings
		rfoot := ui_make_box_s(&sh.ui, "##rail_foot", {})
		rfoot.style.size = {ui_pct(1.0, 0.0), ui_px(44.0, 1.0)}
		rfoot.style.direction = .X
		rfoot.style.align = {.Start, .Center}
		rfoot.style.padding = {8.0, 0.0, 8.0, 6.0}
		rfoot.style.gap = 2.0
		ui_push_parent(&sh.ui, rfoot)

		home_sig := rail_home_logo_btn(sh, "##rail_home_btn", 28.0, store.route_kind == .Home_Launcher)
		if home_sig.clicked {
			navigate_to_route(sh, store, proto.route_home())
			sh.effects.dirty = true
		}

		rt_sig := rail_l1_icon_btn(sh, "##rail_collapse_btn", .Panel_Left, shell_tr(sh, .Rail_Collapse), 28.0, false, false, a11y.NODE_BTN_TOGGLE_RAIL)
		if rt_sig.clicked {
			sh.rail_collapsed = true
			sh.effects.dirty = true
		}

		fsp := ui_make_box_s(&sh.ui, "##rail_fsp", {.No_Touchy})
		fsp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

		inb_sig := rail_l1_icon_btn(sh, "##rail_foot_inbox", .Inbox, inbox_aria, 28.0, store.route_kind == .Inbox, store.inbox_unread_count > 0, a11y.NODE_BTN_SIDEBAR_INBOX)
		if inb_sig.clicked {
			navigate_to_route(sh, store, proto.route_inbox())
			sh.effects.dirty = true
		}

		set_sig := rail_l1_icon_btn(sh, "##rail_settings_btn", .Settings, shell_tr(sh, .Rail_Open_Settings), 28.0, store.route_kind == .Settings_Center)
		if set_sig.clicked {
			navigate_to_settings(sh, store, now_s)
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui) // rfoot
	} else {
		// Collapsed Rail (`RailCompact.dc.html`, `48dp` wide):
		// Top: New, Search (`32dp`, gap `4`, padding `4 0`)
		mini_col := ui_make_box_s(&sh.ui, "##rail_mini_col", {})
		mini_col.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
		mini_col.style.direction = .Y
		mini_col.style.align = {.Center, .Start}
		mini_col.style.padding = {0, 4.0, 0, 4.0}
		mini_col.style.gap = 4.0
		ui_push_parent(&sh.ui, mini_col)

		s_new := rail_l1_icon_btn(sh, "##mini_new", .Plus, shell_tr(sh, .Rail_New_Session), 32.0, store.route_kind == .Start_Project, false, a11y.NODE_BTN_NEW_SESSION)
		if s_new.clicked {
			open_new_session_page(sh, store)
			sh.effects.dirty = true
		}
		s_search := rail_l1_icon_btn(sh, "##mini_search", .Search, shell_tr(sh, .Palette_Search_Label), 32.0, false, false, a11y.NODE_BTN_SIDEBAR_SEARCH)
		if s_search.clicked {
			shell_cancel_ime_composition(sh)
			shell_open_palette(sh, store, now_s)
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui)

		// Bottom: Inbox, Settings, Expand (hidden when forced mini < 540dp), Home (`padding: 4 0 8 0`, gap `4`)
		rfoot := ui_make_box_s(&sh.ui, "##rail_foot", {})
		rfoot.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		rfoot.style.direction = .Y
		rfoot.style.align = {.Center, .End}
		rfoot.style.padding = {0, 4.0, 0, 8.0}
		rfoot.style.gap = 4.0
		ui_push_parent(&sh.ui, rfoot)

		m_inb := rail_l1_icon_btn(sh, "##mini_inbox", .Inbox, inbox_aria, 32.0, store.route_kind == .Inbox, store.inbox_unread_count > 0, a11y.NODE_BTN_SIDEBAR_INBOX)
		if m_inb.clicked {
			navigate_to_route(sh, store, proto.route_inbox())
			sh.effects.dirty = true
		}

		m_set := rail_l1_icon_btn(sh, "##mini_settings", .Settings, shell_tr(sh, .Rail_Open_Settings), 32.0, store.route_kind == .Settings_Center)
		if m_set.clicked {
			navigate_to_settings(sh, store, now_s)
			sh.effects.dirty = true
		}

		if !forced_mini {
			m_exp := rail_l1_icon_btn(sh, "##rail_collapse_btn", .Panel_Left_Open, shell_tr(sh, .Rail_Expand), 32.0, false, false, a11y.NODE_BTN_TOGGLE_RAIL)
			if m_exp.clicked {
				sh.rail_collapsed = false
				sh.effects.dirty = true
			}
		}

		m_home := rail_home_logo_btn(sh, "##mini_home", 32.0, store.route_kind == .Home_Launcher)
		if m_home.clicked {
			navigate_to_route(sh, store, proto.route_home())
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui) // rfoot
	}

	// Right-edge interactive rail resize grip (`6dp`, `Resize_EW`)
	if !mini {
		grip := ui_make_box_s(&sh.ui, "##rail_resize_grip", {.Float_X, .Float_Y, .Draggable, .Hoverable, .Draw_Background})
		grip.float_pos = {rail_w - 4.0, tb_h}
		grip.style.size = {ui_px(6.0), ui_px(max(40.0, sh.win_h - tb_h - 6.0))}
		grip.style.hit_overflow = {3.0, 0.0, 3.0, 0.0}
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

// Reusable Classic Mode fallback card used by unsupported routes and S1-C placeholders.
build_classic_fallback_card :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	id_prefix: string,
	title: string,
	body: string,
	target_route: string,
	a11y_btn_id: u64 = 0,
	fill_height: bool = true,
) {
	center := ui_make_box_f(&sh.ui, {}, "%s_center", id_prefix)
	center.style.size = {ui_pct(1.0, 0.0), fill_height ? ui_grow(1.0, 0.0) : ui_children_sum(1.0)}
	center.style.direction = .Y
	center.style.align = {.Center, .Center}
	center.style.padding = fill_height ? [4]f32{24.0, 24.0, 24.0, 24.0} : [4]f32{0.0, 8.0, 0.0, 8.0}
	ui_push_parent(&sh.ui, center)

	card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .Draw_Drop_Shadow}, "%s_card", id_prefix)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.max_size = {460.0, 0.0}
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

	ic := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "%s_ic", id_prefix)
	ic.icon = .Layers; ic.icon_size = 20.0; ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(40.0), ui_px(40.0)}
	ic.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	ic.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)

	h := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s_heading", id_prefix)
	h.text = ui_frame_string(&sh.ui, title)
	h.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	h.style.font = {size_dp = 14.0, weight = 600}
	h.style.text_color = sh.theme.text_color
	h.style.text_align = .Center

	sub := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .Text_Balance, .No_Touchy}, "%s_sub", id_prefix)
	sub.text = ui_frame_string(&sh.ui, body)
	sub.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	sub.style.font = {size_dp = 11.5}
	sub.style.text_color = sh.theme.text_muted_color
	sub.style.text_align = .Center

	route_str := len(target_route) > 0 ? target_route : shell_tr(sh, .Classic_Custom_Route)
	rp := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy}, "%s_route", id_prefix)
	rp.text = ui_frame_string(&sh.ui, route_str)
	rp.style.size = {ui_text_sz(8.0, 0.0), ui_px(24.0)}
	rp.style.max_size = {380.0, 24.0}
	rp.style.padding = {10.0, 0, 10.0, 0}
	rp.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	rp.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	rp.style.font = {size_dp = 11.0, is_mono = true}
	rp.style.text_color = sh.theme.text_muted_color
	rp.style.text_align = .Center

	btn_id := fmt.tprintf("%s_classic_btn", id_prefix)
	bsig := ui_button(&sh.ui, &sh.theme, btn_id, shell_tr(sh, .Classic_Open), .Sparkles, .Primary, .Large, false, {}, a11y_btn_id)
	if bsig.clicked {
		open_in_classic(sh, store, target_route)
		sh.effects.dirty = true
	}

	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

@(private)
build_fallback_view :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	build_classic_fallback_card(
		sh,
		store,
		"##fb",
		shell_tr(sh, .Classic_Fallback_Title),
		shell_tr(sh, .Classic_Fallback_Body),
		store.route,
		a11y.NODE_BTN_FALLBACK_CLASSIC,
	)
}

@(private)
build_toast_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	ui_push_layer(&sh.ui, LAYER_TOAST)
	defer ui_pop_layer(&sh.ui)

	msg := sh.toast_msg
	btn_label := ""
	btn_icon := Icon_Kind.None
	is_error := false
	is_pending := false
	is_not_sent := false

	banner := decline_banner_visible(sh)
	if banner {
		switch sh.decline.state {
		case .Pending:
			msg = shell_tr(sh, .Inbox_Decline_Pending)
			btn_label = shell_tr(sh, .Common_Undo)
			btn_icon = .Undo
			is_pending = true
		case .Sending:
			msg = shell_tr(sh, .Inbox_Declining)
		case .Not_Sent:
			msg = shell_tr(sh, .Inbox_Not_Sent)
			btn_label = shell_tr(sh, .Common_Retry)
			btn_icon = .Rotate_CCW
			is_error = true
			is_not_sent = true
		case .None:
		}
	}

	if len(msg) == 0 do return

	has_btn := len(btn_label) > 0
	btn_extra: f32 = has_btn ? (ui_measure_text(&sh.ui, btn_label, UI_Font_Spec{size_dp = 10.5}) + 52.0) : 0.0
	tw := ui_measure_text(&sh.ui, msg, UI_Font_Spec{size_dp = 11.5}) + 52.0 + btn_extra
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
	tbox.first_time_touched = banner ? sh.decline.toast_start_s : sh.toast_start_s
	_ = ui_popup_reveal(&sh.ui, tbox, Vec2{0.5, 1.0}, is_modal = false, duration_s = TOAST_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, tbox)
	ic := ui_make_box_s(&sh.ui, "##toast_ic", {.No_Touchy})
	if is_pending || sh.decline.state == .Sending {
		ic.icon = .Clock
		ic.icon_color = sh.theme.accent_color
	} else if is_error {
		ic.icon = .Alert_Circle
		ic.icon_color = sh.theme.status_yellow
	} else {
		ic.icon = .Check
		ic.icon_color = sh.theme.status_green
	}
	ic.icon_size = 14.0
	ic.style.size = {ui_px(15.0), ui_px(15.0)}

	lbl := ui_make_box_s(&sh.ui, "##toast_lbl", {.Draw_Text, .No_Touchy})
	lbl.text = ui_frame_string(&sh.ui, msg)
	lbl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	lbl.style.font = {size_dp = 11.5}
	lbl.style.text_color = sh.theme.tooltip_text_color

	if is_pending {
		usig := ui_button(&sh.ui, &sh.theme, "##toast_undo_btn", btn_label, btn_icon, .Ghost, .Small)
		if usig.clicked {
			shell_undo_inbox_decline(sh)
		}
	} else if is_not_sent {
		rsig := ui_button(&sh.ui, &sh.theme, "##toast_retry_btn", btn_label, btn_icon, .Ghost, .Small)
		if rsig.clicked {
			shell_retry_inbox_decline(sh, store)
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
	if ev.phase == 1 {
		sh.chord_prefix_active = false
	}

	ui_feed_pointer(&sh.ui, ev)
	shell_sync_overlay_blockers(sh, store)

	// B7/C8/C9/D3: User scroll or pointer press inside the transcript updates follow-bottom, glide,
	// and pending jump ONLY when the pointer is not occluded by an overlay.
	if sb := sh.transcript_scroll_box; sb != nil && !rect_is_empty(sb.rect) && rect_contains(sb.rect, p) {
		if ev.phase == 4 && !ui_point_occluded(&sh.ui, p, sb.effective_layer) && !ui_has_scrollable_input_at(&sh.ui, sb, p) {
			if sh.pending_jump.active && (abs(ev.dy) > 0.001 || abs(ev.dx) > 0.001) {
				shell_clear_transcript_jump(sh)
			}
			// Only vertical wheel affects transcript follow-bottom/glide; horizontal wheel (e.g. tables) does not.
			if abs(ev.dy) > 0.001 {
				if sh.selection.dragging && sh.selection.region == .Transcript {
					sh.transcript_sel_scrolled = true
				}
				sh.transcript_wheel_dy_frame += ev.dy
				max_sy := max(0.0, sb.view_bounds.y - rect_h(sb.rect))
				if ev.dy > 0.001 {
					// Reader wheeled UP: immediately leave bottom or stop glide.
					sh.transcript_glide_pending = false
					sh.transcript_reader_scrolled_dn = false
					sh.transcript_wheel_easing_to_bottom = false
					if sh.transcript_scroll_mode == .Glide_To_Bottom {
						sh.transcript_scroll_mode = .Reader_Place
					} else if sh.transcript_scroll_mode == .Follow_Bottom && max_sy > TRANSCRIPT_AT_END_DP {
						sh.transcript_scroll_mode = .Reader_Place
					}
				} else {
					// Reader wheeled DOWN: stop glide at current position; if already Follow_Bottom, stay Follow_Bottom.
					sh.transcript_glide_pending = false
					sh.transcript_reader_scrolled_dn = true
					if sh.transcript_scroll_mode == .Glide_To_Bottom {
						sb.scroll_target.y = sb.scroll.y
						sh.transcript_scroll_mode = (max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP) ? .Follow_Bottom : .Reader_Place
					}
				}
			}
		} else if ev.phase == 1 && sh.transcript_scroll_mode == .Glide_To_Bottom && !ui_point_occluded(&sh.ui, p, sb.effective_layer, include_local_controls = true) {
			// Pressing mouse inside the transcript (outside overlays & Scroll-to-Bottom button) stops the glide where it is.
			max_sy := max(0.0, sb.view_bounds.y - rect_h(sb.rect))
			sb.scroll_target.y = sb.scroll.y
			sh.transcript_glide_pending = false
			sh.transcript_scroll_mode = (max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP) ? .Follow_Bottom : .Reader_Place
		}
	}

	// B12 + S7-C C7: Wheel, touchpad scroll, or pointer down inside the Changes diff viewport
	// immediately ends jump-to-file top hold (matching upstream `READER_SCROLLS`).
	if sh.changes.jump_active && (ev.phase == 1 || (ev.phase == 4 && (abs(ev.dy) > 0.001 || abs(ev.dx) > 0.001))) {
		if !rect_is_empty(sh.changes.last_diff_scroll_rect) && rect_contains(sh.changes.last_diff_scroll_rect, p) && !ui_point_occluded(&sh.ui, p, LAYER_MAIN) {
			changes_clear_jump(&sh.changes)
		}
	}

	// D4 + C3: Pressing primary or secondary mouse inside a visible pane group makes it the active
	// pane group without altering text-input focus. Secondary press on a tab also activates that tab
	// before the context menu opens (including in merged single-strip mode).
	if ev.phase == 1 && (ev.button == 1 || ev.button == 2) && store != nil && store.route_kind == .Coding_Session && !ui_point_occluded(&sh.ui, p, LAYER_MAIN) {
		vp := shell_panes_visible(sh, store)
		handled_tab := false
		if ev.button == 2 {
			for hit in sh.pane_tab_hits {
				if hit.box == nil || hit.box.last_frame_touched != sh.ui.frame_index || rect_is_empty(hit.box.rect) do continue
				hr := hit.box.rect
				if hit.clip_box != nil && !rect_is_empty(hit.clip_box.rect) {
					hr = rect_intersect(hr, hit.clip_box.rect)
				}
				if rect_contains(hr, p) {
					if sh.panes.active_group != hit.group_idx || sh.panes.groups[hit.group_idx].active_tab != hit.kind {
						sh.panes.active_group = hit.group_idx
						sh.panes.groups[hit.group_idx].active_tab = hit.kind
						sh.effects.dirty = true
					}
					handled_tab = true
					break
				}
			}
		}
		if !handled_tab && vp.multi_visible {
			on_divider := false
			for di in 0 ..< sh.last_pane_layout.divider_count {
				d := sh.last_pane_layout.dividers[di]
				hit_d := d.dir == .Row ? Rect{d.rect.x0 - 3.0, d.rect.y0, d.rect.x1 + 3.0, d.rect.y1} : Rect{d.rect.x0, d.rect.y0 - 3.0, d.rect.x1, d.rect.y1 + 3.0}
				if rect_contains(hit_d, p) {
					on_divider = true
					break
				}
			}
			if !on_divider {
				for g in 0 ..< PANE_MAX_GROUPS {
					if !vp.visible_groups[g] do continue
					hit_r := ev.button == 2 ? sh.pane_col_rects[g] : sh.panes.groups[g].rect
					if !rect_is_empty(hit_r) && rect_contains(hit_r, p) {
						if sh.panes.active_group != g {
							sh.panes.active_group = g
							sh.effects.dirty = true
						}
						break
					}
				}
			}
		}
	}

	if ev.phase == 1 && ev.button == 1 && sh.mention_popup.open {
		in_popup := !rect_is_empty(sh.mention_popup.rect) && rect_contains(sh.mention_popup.rect, p)
		in_comp := !rect_is_empty(sh.composer_card_rect) && rect_contains(sh.composer_card_rect, p)
		if !in_popup && !in_comp {
			mention_popup_close(&sh.mention_popup, dismiss_trigger = true)
			sh.effects.dirty = true
		}
	}

	if sh.menu.open {
		if ev.phase == 0 {
			if menu_pointer_move(&sh.menu, p, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n) {
				sh.effects.dirty = true
			}
			shell_sync_wakeup(sh, now_s)
			sh.effects.dirty = true
			return true
		}
		if ev.phase == 1 && ev.button == 1 {
			consumed, action, restore_theme := menu_pointer_click(&sh.menu, p)
			if consumed {
				if len(restore_theme) > 0 do shell_set_theme_by_id(sh, restore_theme)
				execute_menu_action(sh, store, action, now_s)
				shell_sync_ime_target(sh, store)
				sh.ui.mouse_pressed[1] = false
				sh.ui.mouse_down[1] = false
				sh.effects.dirty = true
				return true
			}
		}
	}

	if ev.phase == 1 && ev.button == 2 && !sh.palette.open {
		sync_menu_context(sh, store)
		shell_validate_selection(sh, store)
		hovered_session := false
		for row in store.sessions {
			if row.archived do continue
			sid_node := shell_a11y_id_for_session(sh, row.id)
			for _, b in sh.ui.box_cache {
				if sid_node > 0 && b.a11y_id == sid_node && rect_contains(b.rect, p) {
					menu_open_session_context(&sh.menu, p, sh.win_w, sh.win_h, now_s, row.id, row.pinned, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
					hovered_session = true
					break
				}
			}
			if hovered_session do break
		}
		if !hovered_session {
			// B5: Right-click inside Composer or Request Answer box puts Cut / Copy / Paste at top
			// without disturbing existing selection or cursor.
			hit_editor := false
			ed_has_sel := false
			ed_can_edit := true
			ed_is_comp := true
			ed_ans_id := ""

			if shell_composer_visible(sh, store) && sh.composer_editor.last_box != nil {
				cb := sh.composer_editor.last_box
				if cb.last_frame_touched == sh.ui.frame_index && !(.Hidden in cb.flags) && !rect_is_empty(cb.rect) {
					vis := rect_intersect(cb.rect, cb.scissor_rect)
					if rect_contains(vis, p) && !ui_point_occluded(&sh.ui, p, cb.effective_layer) {
						hit_editor = true
						ed_is_comp = true
						ed_can_edit = !(.Disabled in cb.flags)
						ed_has_sel = ime.text_buffer_has_selection(&sh.composer)
					}
				}
			}
			if !hit_editor {
				for req_id, rd in sh.request_drafts {
					if rd == nil || rd.editor.last_box == nil do continue
					ab := rd.editor.last_box
					if ab.last_frame_touched != sh.ui.frame_index || (.Hidden in ab.flags) || rect_is_empty(ab.rect) do continue
					vis := rect_intersect(ab.rect, ab.scissor_rect)
					if rect_contains(vis, p) && !ui_point_occluded(&sh.ui, p, ab.effective_layer) {
						hit_editor = true
						ed_is_comp = false
						ed_ans_id = req_id
						ed_can_edit = !(.Disabled in ab.flags)
						ed_has_sel = ime.text_buffer_has_selection(&rd.text)
						break
					}
				}
			}

			if hit_editor {
				menu_open_quick(
					&sh.menu, p, sh.win_w, sh.win_h, now_s,
					sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n,
					with_search = false,
					has_editor_edit = true,
					editor_has_selection = ed_has_sel,
					editor_can_edit = ed_can_edit,
					editor_is_composer = ed_is_comp,
					editor_answer_req_id = ed_ans_id,
				)
			} else {
				in_sel_region := shell_point_in_selection_region(sh, p)
				has_sel_copy := sh.selection.active && in_sel_region
				has_sel_quote := has_sel_copy && sh.selection.region == .Transcript
				menu_open_quick(&sh.menu, p, sh.win_w, sh.win_h, now_s, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n, with_search = false, has_sel_copy = has_sel_copy, has_sel_quote = has_sel_quote)
			}
		}
		sh.effects.dirty = true
		shell_layout_and_build(sh, store, a11y_tree, now_s, advance_clock = false)
		return true
	}

	prev_hover := sh.ui.hover_key
	shell_layout_and_build(sh, store, a11y_tree, now_s, advance_clock = false)
	if sh.pending_jump.active && sh.transcript_scroll_box != nil && ui_key_eq(sh.ui.scrollbar_drag_key, sh.transcript_scroll_box.key) {
		shell_clear_transcript_jump(sh)
	}
	if sh.changes.jump_active && sh.changes.last_diff_scroll_key.u64 != 0 && ui_key_eq(sh.ui.scrollbar_drag_key, sh.changes.last_diff_scroll_key) {
		changes_clear_jump(&sh.changes)
	}
	if !ui_key_eq(prev_hover, sh.ui.hover_key) || ev.phase != 0 {
		sh.effects.dirty = true
	}

	return ui_hit_test(&sh.ui, p.x, p.y) != .Drag
}

shell_handle_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, ev: Key_Input) -> bool {
	if ev.phase != 1 {
		if ev.phase == 2 {
			sh.suppress_next_text_key = false
			sh.suppress_text_rune = 0
		}
		return false
	}
	sh.suppress_next_text_key = false
	sh.suppress_text_rune = 0

	shell_sync_ime_target(sh, store)
	defer shell_sync_ime_target(sh, store)
	now_s := sh.last_now_s

	platform := store.host_ctx.platform
	is_mac := shortcut_is_macos(platform)
	mods := ev.modifiers & KEY_MOD_MASK
	composing := shell_is_ime_composing(sh)

	is_c := key_is(platform, ev.key_code, .C)
	is_a := key_is(platform, ev.key_code, .A)
	exact_copy := (is_mac && mods == KEY_MOD_META && is_c) || (!is_mac && mods == KEY_MOD_CTRL && is_c)
	exact_select_all := (is_mac && mods == KEY_MOD_META && is_a) || (!is_mac && mods == KEY_MOD_CTRL && is_a)
	exact_quote := shortcut_matches_first(platform, ev, .Quote_Reply)
	is_enter := key_is(platform, ev.key_code, .Enter) || key_is(platform, ev.key_code, .Numpad_Enter)
	is_tab := key_is(platform, ev.key_code, .Tab)
	is_esc := key_is(platform, ev.key_code, .Escape)
	is_bs := key_is(platform, ev.key_code, .Backspace)
	is_left := key_is(platform, ev.key_code, .Left)
	is_right := key_is(platform, ev.key_code, .Right)
	is_up := key_is(platform, ev.key_code, .Up)
	is_down := key_is(platform, ev.key_code, .Down)
	is_pgup := key_is(platform, ev.key_code, .Page_Up)
	is_pgdn := key_is(platform, ev.key_code, .Page_Down)
	is_home := key_is(platform, ev.key_code, .Home)
	is_end := key_is(platform, ev.key_code, .End)
	is_space := key_is(platform, ev.key_code, .Space)

	// Focus etiquette: directional / Tab navigation reveals keyboard focus rings
	// (pointer presses suppress them again in `ui_feed_pointer`).
	if is_tab || is_left || is_right || is_up || is_down {
		sh.ui.using_keyboard_navigation = true
	}

	// B6 / B8: Engine toggle (`F5` unmodified, `⌥⌘G` on macOS, `Ctrl+Alt+G` on Windows) works even over modals.
	if shortcut_matches_first(platform, ev, .Toggle_Engine) || shortcut_matches_first(platform, ev, .Toggle_Engine_Alt) {
		sh.chord_prefix_active = false
		if !ev.is_repeat {
			emit_page_msg(sh, proto.build_page_toggle())
		}
		return true
	}

	// Modal confirmation: owns every key while open, so global shortcuts cannot navigate away underneath it.
	if sh.plugin_confirm_disable_self {
		sh.chord_prefix_active = false
		if is_esc {
			sh.plugin_confirm_disable_self = false
			sh.effects.dirty = true
		} else if is_tab || is_left || is_right {
			sh.plugin_confirm_focus_cancel = !sh.plugin_confirm_focus_cancel
			sh.effects.dirty = true
		} else if is_enter || is_space {
			cancel := sh.plugin_confirm_focus_cancel
			sh.plugin_confirm_disable_self = false
			if !cancel {
				shell_toggle_plugin(sh, store, "clickpm.odin", false)
			}
			sh.effects.dirty = true
		}
		return true
	}

	// B7: Two-step chord completion (`⌘; Z` / `Ctrl+; Z`).
	// Esc only clears the prefix; matching Z executes zoom and suppresses any follow-up text event for 'z';
	// any other key clears the prefix and falls through normally.
	if sh.chord_prefix_active {
		sh.chord_prefix_active = false
		if is_esc && mods == KEY_MOD_NONE {
			return true
		}
		if !composing &&
		   store.route_kind == .Coding_Session &&
		   !shell_has_blocking_overlay(sh, store) &&
		   !sh.mention_popup.open &&
		   shortcut_matches_second(platform, ev, .Zoom_Pane) {
			if panes_group_count(&sh.panes) > 1 || sh.panes.zoomed {
				panes_toggle_zoom(&sh.panes)
				shell_sync_composer_visibility(sh, store)
				sh.effects.dirty = true
			}
			sh.suppress_next_text_key = true
			sh.suppress_text_rune = 'z'
			return true
		}
	}

	if shortcut_matches_first(platform, ev, .Command_Menu) {
		restore := menu_close(&sh.menu)
		if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
		dropdown_close(&sh.dropdown)
		shell_cancel_ime_composition(sh)
		if sh.palette.open {
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
			shell_sync_composer_visibility(sh, store)
		} else {
			shell_open_palette(sh, store, now_s)
			shell_sync_composer_visibility(sh, store)
		}
		sh.effects.dirty = true
		return true
	}

	if shortcut_matches_first(platform, ev, .Open_Settings) {
		navigate_to_settings(sh, store, now_s)
		sh.effects.dirty = true
		return true
	}

	if shortcut_matches_first(platform, ev, .Toggle_Sidebar) && !sh.palette.open {
		if !shell_rail_is_forced_mini(sh, store) {
			sh.rail_collapsed = !sh.rail_collapsed
			sh.effects.dirty = true
		}
		// C4: Consume Cmd/Ctrl+B even while the sidebar is forced collapsed so the OS does not beep.
		return true
	}

	if shortcut_matches_first(platform, ev, .New_Session) && !sh.palette.open {
		open_new_session_page(sh, store)
		sh.effects.dirty = true
		return true
	}

	if !composing && shortcut_matches_first(platform, ev, .Switch_Session) {
		restore := menu_close(&sh.menu)
		if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
		dropdown_close(&sh.dropdown)
		shell_cancel_ime_composition(sh)
		shell_open_palette(sh, store, now_s, .Switch_Session)
		shell_sync_composer_visibility(sh, store)
		sh.effects.dirty = true
		return true
	}

	if !composing && shortcut_matches_first(platform, ev, .Change_Model) {
		if palette_can_change_model(store) {
			restore := menu_close(&sh.menu)
			if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
			dropdown_close(&sh.dropdown)
			shell_cancel_ime_composition(sh)
			shell_open_palette(sh, store, now_s, .Change_Model, store.active_session_id)
			shell_sync_composer_visibility(sh, store)
			sh.effects.dirty = true
			return true
		}
		return false
	}

	if !composing && shortcut_matches_first(platform, ev, .Open_Inbox) {
		restore := menu_close(&sh.menu)
		if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
		dropdown_close(&sh.dropdown)
		if sh.palette.open {
			shell_close_palette(sh, store)
		}
		shell_cancel_ime_composition(sh)
		navigate_to_route(sh, store, proto.route_inbox())
		sh.effects.dirty = true
		return true
	}

	// B7 / C7: Pane shortcuts (Coding page only, no overlays, no mention popup, not IME composing).
	// Placed before text-editing keys so `⌥⌘←` / `Ctrl+Alt+←` / `⌥⌘↑` / `Ctrl+Alt+↑` are never stolen by word-move.
	if !composing && store.route_kind == .Coding_Session && !shell_has_blocking_overlay(sh, store) && !sh.mention_popup.open {
		Split_Binding :: struct {
			cmd:  Shortcut_Command,
			edge: Pane_Edge,
		}
		for sb in ([4]Split_Binding{{.Split_Right, .Right}, {.Split_Down, .Bottom}, {.Split_Left, .Left}, {.Split_Up, .Top}}) {
			if shortcut_matches_first(platform, ev, sb.cmd) {
				m := shell_pane_layout_metrics(sh, store)
				if panes_split_active(&sh.panes, sb.edge, m) {
					shell_sync_composer_visibility(sh, store)
					sh.effects.dirty = true
				}
				// C7: Always consume on Coding page without overlays even when unable to split.
				return true
			}
		}
		if shortcut_matches_first(platform, ev, .Zoom_Pane) {
			if !ev.is_repeat {
				sh.chord_prefix_active = true
			}
			// Do NOT mark dirty: waiting for the second key must request zero idle frames (B11).
			return true
		}
		if shortcut_matches_first(platform, ev, .Close_Pane) {
			vp := shell_panes_visible(sh, store)
			if panes_close_active_tab(&sh.panes, vp) {
				shell_sync_composer_visibility(sh, store)
				sh.effects.dirty = true
				return true
			}
			return false
		}
		if shortcut_matches_first(platform, ev, .Next_Tab) {
			vp := shell_panes_visible(sh, store)
			if panes_next_tab(&sh.panes, vp) {
				shell_sync_composer_visibility(sh, store)
				sh.effects.dirty = true
			}
			return true
		}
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
		if sh.mention_popup.open {
			if shell_is_ime_composing(sh) {
				return false
			}
			mention_popup_close(&sh.mention_popup, dismiss_trigger = true)
			sh.effects.dirty = true
			return true
		}
		if sh.palette.open {
			shell_cancel_ime_composition(sh)
			restore_id := palette_close(&sh.palette)
			if len(restore_id) > 0 do shell_set_theme_by_id(sh, restore_id)
			shell_sync_composer_visibility(sh, store)
			sh.effects.dirty = true
			return true
		}
		if store.route_kind == .Settings_Center {
			close_settings(sh, store)
			sh.effects.dirty = true
			return true
		}
		if store.route_kind == .Account_Modal {
			close_account_modal(sh, store)
			sh.effects.dirty = true
			return true
		}
		if len(sh.focused_answer_request_id) > 0 {
			shell_leave_inbox_answer(sh, store)
			return true
		}
		// B6: Esc stops an active run ONLY when plain Esc is pressed while Composer is visible and empty (incl. IME).
		if (ev.modifiers & 0xF) == 0 && shell_esc_can_stop_run(sh, store) {
			_ = shell_stop_session(sh, store, store.active_session_id)
			sh.effects.dirty = true
			return true
		}
		return false
	}

	// D9 / E4: Quote transcript selection into Composer (`⌥⌘Q` on macOS, `Ctrl+Alt+Q` on Windows).
	// On macOS Coding page (including when any overlay like command palette, menu, dropdown,
	// settings, or account modal floats above it), always consume `⌥⌘Q` so system "Quit and Keep
	// Windows" cannot fire; when an overlay is open, do nothing.
	if exact_quote {
		_, page_kind := proto.overlay_page_route(store, context.temp_allocator)
		if shell_has_blocking_overlay(sh, store) {
			return is_mac && page_kind == .Coding_Session
		}
		shell_validate_selection(sh, store)
		if sh.selection.active && sh.selection.region == .Transcript && store.route_kind == .Coding_Session {
			_ = shell_quote_content_selection(sh, store)
			return true
		}
		if is_mac && store.route_kind == .Coding_Session {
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
			menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
			sh.effects.dirty = true
			return true
		}
		if is_enter && sh.menu.levels[0].open && sh.menu.levels[0].hovered_idx >= 0 && sh.menu.levels[0].hovered_idx < len(sh.menu.levels[0].items) {
			it := sh.menu.levels[0].items[sh.menu.levels[0].hovered_idx]
			if !it.separator && !it.disabled && it.submenu_id == .None {
				act := menu_action_clone(it.action, context.temp_allocator)
				_ = menu_close(&sh.menu)
				execute_menu_action(sh, store, act, now_s)
				sh.effects.dirty = true
				return true
			}
		}
	}

	// Open dropdowns own directional keys and Enter so they never leak into the Composer underneath.
	if sh.dropdown.open {
		if is_up {
			_ = dropdown_move_highlight(&sh.dropdown, -1)
			sh.effects.dirty = true
			return true
		}
		if is_down {
			_ = dropdown_move_highlight(&sh.dropdown, 1)
			sh.effects.dirty = true
			return true
		}
		if is_home {
			_ = dropdown_jump_highlight(&sh.dropdown, false)
			sh.effects.dirty = true
			return true
		}
		if is_end {
			_ = dropdown_jump_highlight(&sh.dropdown, true)
			sh.effects.dirty = true
			return true
		}
		if is_left || is_right {
			return true
		}
		if is_enter {
			if sh.ime_comp.active || len(sh.ime_comp.marked) > 0 {
				return true
			}
			if ok, act := dropdown_activate_highlighted(&sh.dropdown); ok {
				execute_menu_action(sh, store, act, now_s)
			}
			sh.effects.dirty = true
			return true
		}
	}

	if sh.palette.open {
		if is_up && len(sh.palette.entries) > 0 {
			if palette_move_selection(&sh.palette, -1) {
				preview_palette_selection(sh)
				sh.effects.dirty = true
			}
			return true
		}
		if is_down && len(sh.palette.entries) > 0 {
			if palette_move_selection(&sh.palette, 1) {
				preview_palette_selection(sh)
				sh.effects.dirty = true
			}
			return true
		}
		if is_enter || is_tab {
			if sh.ime_comp.active || len(sh.ime_comp.marked) > 0 {
				return true
			}
			if is_tab {
				if sh.palette.selected_idx >= 0 && sh.palette.selected_idx < len(sh.palette.entries) && sh.palette.entries[sh.palette.selected_idx].subpage != .Root {
					closed, act := palette_activate_selected(&sh.palette, store, &sh.catalog, &sh.i18n)
					if closed {
						shell_sync_composer_visibility(sh, store)
						execute_menu_action(sh, store, act, now_s)
					}
					sh.effects.dirty = true
				}
				return true
			}
			closed, act := palette_activate_selected(&sh.palette, store, &sh.catalog, &sh.i18n)
			if closed {
				shell_sync_composer_visibility(sh, store)
				execute_menu_action(sh, store, act, now_s)
			}
			sh.effects.dirty = true
			return true
		}
		if is_bs && (ev.modifiers & 0xF) == 0 && len(ime.text_buffer_string(&sh.palette.query)) == 0 && len(sh.palette.page_stack) > 0 {
			if !shell_is_ime_composing(sh) && palette_pop_page(&sh.palette, store, &sh.catalog, &sh.i18n) {
				sh.effects.dirty = true
			}
			return true
		}
		before_ver := sh.palette.query.version
		if handle_text_buffer_edit_key(sh, store, &sh.palette.query, nil, platform, ev, now_s) {
			if sh.palette.query.version != before_ver {
				palette_rebuild_entries(&sh.palette, store, &sh.catalog, &sh.i18n)
			}
			return true
		}
		return false
	}

	// B2/B4/S6-A A4: Focused multi-line request answer input:
	// Enter / Numpad_Enter inserts newline; Cmd+Enter (macOS) / Ctrl+Enter (Windows) submits.
	shell_sync_answer_focus(sh, store)
	if answer_draft, answer_focused := shell_focused_answer_draft(sh, store); answer_focused {
		mods := ev.modifiers & 0xF
		if is_enter {
			if shell_is_ime_composing(sh) {
				return true
			}
			exact_submit := (is_mac && mods == 8) || (!is_mac && mods == 2)
			if exact_submit {
				_ = shell_submit_inbox_answer(sh, store, sh.focused_answer_request_id)
				return true
			}
			if mods == 0 || mods == 1 {
				ime.text_buffer_insert(&answer_draft.text, "\n", .Typing)
				answer_draft.editor.affinity = .Downstream
				answer_draft.editor.has_goal_x = false
				answer_draft.editor.reveal_caret_pending = true
				request_draft_set_error(answer_draft, "")
				sh.effects.dirty = true
				return true
			}
			return false
		}
		before_ver := answer_draft.text.version
		if handle_text_buffer_edit_key(sh, store, &answer_draft.text, &answer_draft.editor, platform, ev, now_s) {
			if answer_draft.text.version != before_ver {
				request_draft_set_error(answer_draft, "")
			}
			return true
		}
		return false
	}

	// Inbox J / K navigation when not typing (requires exact zero modifiers per B6)
	if store.route_kind == .Inbox && !composing {
		is_inbox_next := shortcut_matches_first(platform, ev, .Inbox_Next)
		is_inbox_prev := shortcut_matches_first(platform, ev, .Inbox_Previous)
		if sh.inbox_history_tab {
			n := len(store.inbox_history)
			cur := shell_find_inbox_history_idx(store, sh.inbox_selected_id)
			if is_inbox_next && n > 0 {
				next_i := cur < 0 ? 0 : min(cur + 1, n - 1)
				shell_set_inbox_selected_id(sh, store.inbox_history[next_i].id)
				sh.effects.dirty = true
				return true
			}
			if is_inbox_prev && cur > 0 {
				shell_set_inbox_selected_id(sh, store.inbox_history[cur - 1].id)
				sh.effects.dirty = true
				return true
			}
		} else {
			n := len(store.inbox_waiting)
			cur := shell_find_inbox_waiting_idx(store, sh.inbox_selected_id)
			if is_inbox_next && n > 0 {
				next_i := cur < 0 ? 0 : min(cur + 1, n - 1)
				shell_set_inbox_selected_id(sh, store.inbox_waiting[next_i].id)
				sh.effects.dirty = true
				return true
			}
			if is_inbox_prev && cur > 0 {
				shell_set_inbox_selected_id(sh, store.inbox_waiting[cur - 1].id)
				sh.effects.dirty = true
				return true
			}
		}
	}

	shell_sync_composer_visibility(sh, store)
	if sh.composer_focused && shell_composer_visible(sh, store) {
		shell_sync_mention_trigger(sh, store)
		mods := ev.modifiers & 0xF
		// S6-C C6: Non-blocking mention popup keyboard handling (never intercepts while IME is composing).
		if sh.mention_popup.open && !shell_is_composer_composing(sh, store) {
			if mods == 0 && is_up && len(sh.mention_popup.items) > 0 {
				if mention_popup_move_highlight(&sh.mention_popup, -1) {
					sh.effects.dirty = true
				}
				return true
			}
			if mods == 0 && is_down && len(sh.mention_popup.items) > 0 {
				if mention_popup_move_highlight(&sh.mention_popup, 1) {
					sh.effects.dirty = true
				}
				return true
			}
			if mods == 0 && (is_enter || is_tab) {
				if sh.mention_popup.loading {
					// Never send while waiting for search results; pick first item once results arrive.
					sh.mention_popup.pending_pick_on_load = true
					sh.effects.dirty = true
					return true
				}
				if len(sh.mention_popup.items) > 0 {
					idx := clamp(sh.mention_popup.highlighted_idx, 0, len(sh.mention_popup.items) - 1)
					shell_pick_mention_item(sh, store, idx)
					return true
				}
				if is_tab {
					return true
				}
				// Empty result or search error: close popup and let Enter send as usual.
				mention_popup_close(&sh.mention_popup, dismiss_trigger = false)
			}
		}
		if is_enter {
			if shell_is_composer_composing(sh, store) {
				return true
			}
			if mods == 1 {
				ime.text_buffer_insert(&sh.composer, "\n", .Typing)
				sh.composer_editor.affinity = .Downstream
				sh.composer_editor.has_goal_x = false
				sh.composer_editor.reveal_caret_pending = true
				shell_sync_mention_trigger(sh, store, .User_Edit)
				sh.effects.dirty = true
				return true
			}
			// B6: Exact Alt+Enter / ⌥Enter queues as follow-up without changing selected send mode.
			// AltGr (Ctrl+Alt = 6) does not match `KEY_MOD_ALT`. Cmd+Enter / Ctrl+Enter stays unhandled.
			if shortcut_matches_first(platform, ev, .Send_Follow_Up) {
				submit_composer(sh, store, now_s, use_mode_override = true, mode_override = .Follow_Up)
				sh.effects.dirty = true
				return true
			}
			if mods == 0 {
				submit_composer(sh, store, now_s)
				sh.effects.dirty = true
				return true
			}
			return false
		}
		prev_ver := sh.composer.version
		prev_cur := sh.composer.cursor
		prev_anc := sh.composer.anchor
		if handle_text_buffer_edit_key(sh, store, &sh.composer, &sh.composer_editor, platform, ev, now_s) {
			if sh.composer.version != prev_ver || sh.composer.cursor != prev_cur || sh.composer.anchor != prev_anc {
				// S7-C C8: Moving cursor or editing in Composer returns Cmd/Ctrl+A ownership to Composer.
				sh.diff_select_all_eligible = false
				if sh.selection.caret_region == .Diff {
					sh.selection.has_caret_anchor = false
					sh.selection.caret_region = .None
				}
				shell_sync_mention_trigger(sh, store, .User_Edit)
			}
			return true
		}
	}

	// D8: Content selection copy when no text input is focused (`⌘C` on macOS, `Ctrl+C` on Windows).
	if exact_copy && !shell_has_blocking_overlay(sh, store) {
		if shell_copy_content_selection(sh, store, now_s) {
			return true
		}
	}

	// S7-B B14: Select All inside the active/focused Diff file section (`⌘A` / `Ctrl+A`).
	if exact_select_all && !shell_has_blocking_overlay(sh, store) {
		if shell_select_all_in_diff_section(sh, store) {
			return true
		}
	}

	// S7-B B12: Keyboard scrolling in Changes pane immediately cancels jump hold.
	if (ev.modifiers & 0xF) == 0 && !shell_has_blocking_overlay(sh, store) {
		if is_pgup && changes_handle_scroll_key(sh, store, .Page_Up) do return true
		if is_pgdn && changes_handle_scroll_key(sh, store, .Page_Down) do return true
		if is_up && changes_handle_scroll_key(sh, store, .Up) do return true
		if is_down && changes_handle_scroll_key(sh, store, .Down) do return true
		if is_home && changes_handle_scroll_key(sh, store, .Home) do return true
		if is_end && changes_handle_scroll_key(sh, store, .End) do return true
	}

	return false
}

// A5 / A6: Unified mouse press handler for Composer and multi-line Request Answer input.
shell_handle_editor_press :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	ed: ^Multiline_Editor_State,
	buf: ^ime.Text_Buffer,
	box: ^UI_Box,
	is_composer: bool,
	answer_req_id: string,
) {
	if sh == nil || ed == nil || buf == nil || box == nil do return
	if ui_box_point_in_vscrollbar(box, sh.ui.mouse) do return

	was_composing_here := false
	if shell_is_ime_composing(sh) {
		cur_target := shell_active_text_target(sh, store)
		if is_composer {
			was_composing_here = cur_target == .Composer
		} else {
			was_composing_here = cur_target == .Inbox_Answer && sh.focused_answer_request_id == answer_req_id
		}
	}

	if is_composer {
		shell_blur_inbox_answer(sh)
		sh.composer_focused = true
		sh.composer_restore_focus = false
		sh.diff_select_all_eligible = false
		sh.selection.has_caret_anchor = false
		sh.selection.caret_region = .None
	} else {
		shell_focus_inbox_answer(sh, answer_req_id)
	}

	// A6: Clicking inside an actively composing input keeps the marked text in place (undoable),
	// notifies the host to cancel OS IME, then repositions the caret onto the updated text.
	if was_composing_here {
		marked_clean := sanitize_multiline_text(sh.ime_comp.marked, context.temp_allocator)
		if len(marked_clean) > 0 {
			ime.text_buffer_insert(buf, marked_clean, .Ime_Commit)
		}
		shell_cancel_ime_composition(sh)
	}

	if !rect_is_empty(box.rect) {
		pad_l := box.style.padding[0]
		pad_t := box.style.padding[1]
		pad_r := box.style.padding[2]
		avail_w := max(48.0, rect_w(box.rect) - pad_l - pad_r)
		editor_sync_wrap_cache(&sh.ui, &ed.wrap, buf, nil, avail_w, EDITOR_FONT_SIZE_DP)

		local_x := sh.ui.mouse.x - (box.rect.x0 + pad_l)
		local_y := sh.ui.mouse.y - (box.rect.y0 + pad_t) + box.scroll.y
		clicks := sh.ui.mouse_click_count
		hit_byte, hit_aff, _ := editor_hit_test_local(&sh.ui, &ed.wrap, local_x, local_y, for_word = (clicks == 2))

		src := ime.text_buffer_string(buf)
		shift := (sh.ui.mouse_modifiers & 1) != 0

		if clicks >= 3 {
			p_lo, p_hi := ime.paragraph_bounds_in_text(src, hit_byte)
			ime.text_buffer_set_selection(buf, p_lo, p_hi)
			ed.affinity = .Downstream
			ed.dragging = true
			ed.drag_granularity = .Paragraph
			ed.drag_anchor_lo = p_lo
			ed.drag_anchor_hi = p_hi
		} else if clicks == 2 {
			w_lo, w_hi := ime.word_bounds_in_text(src, hit_byte)
			ime.text_buffer_set_selection(buf, w_lo, w_hi)
			ed.affinity = .Downstream
			ed.dragging = true
			ed.drag_granularity = .Word
			ed.drag_anchor_lo = w_lo
			ed.drag_anchor_hi = w_hi
		} else if shift {
			ime.text_buffer_set_cursor(buf, hit_byte, extend_sel = true)
			ed.affinity = hit_aff
			ed.dragging = true
			ed.drag_granularity = .Char
		} else {
			ime.text_buffer_set_cursor(buf, hit_byte, extend_sel = false)
			ed.affinity = hit_aff
			ed.dragging = true
			ed.drag_granularity = .Char
		}
	}

	ed.has_goal_x = false
	ed.autoscroll_active = false
	ed.autoscroll_last_s = 0
	ed.reveal_caret_pending = true
	shell_clear_selection(sh)
	if is_composer {
		shell_sync_mention_trigger(sh, store, .User_Edit)
	}
	sh.effects.dirty = true
}

// A3 / A5: Post-layout drag selection update, time-based edge auto-scroll (same E2 clock rule),
// and scroll-to-caret sync for all visible multi-line editors.
shell_update_editor_interactions :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, advance_clock: bool) {
	update_one :: proc(
		sh: ^Shell,
		ed: ^Multiline_Editor_State,
		buf: ^ime.Text_Buffer,
		comp: ^ime.Composition,
		now_s: f64,
		advance_clock: bool,
	) {
		box := ed.last_box
		if box == nil || rect_is_empty(box.rect) {
			ed.dragging = false
			ed.autoscroll_active = false
			ed.autoscroll_last_s = 0
			return
		}

		if ed.dragging {
			if !sh.ui.mouse_down[1] {
				ed.dragging = false
				ed.autoscroll_active = false
				ed.autoscroll_last_s = 0
			} else {
				mouse := sh.ui.mouse
				in_edge := false
				vh := rect_h(box.rect)
				max_sy := max(0.0, box.view_bounds.y - vh)
				if max_sy > 0.5 && (mouse.y < box.rect.y0 || mouse.y > box.rect.y1) {
					above := mouse.y < box.rect.y0
					can_scroll := above ? (box.scroll.y > 0.01) : (box.scroll.y < max_sy - 0.01)
					if can_scroll {
						in_edge = true
						if !ed.autoscroll_active {
							ed.autoscroll_active = true
							ed.autoscroll_last_s = now_s
						}
						if advance_clock {
							elapsed := now_s > ed.autoscroll_last_s ? (now_s - ed.autoscroll_last_s) : 0.0
							ed.autoscroll_last_s = now_s
							dt := clamp(f32(elapsed), f32(0.0), f32(0.1))
							if dt > 0.0 {
								dist := above ? (box.rect.y0 - mouse.y) : (mouse.y - box.rect.y1)
								speed := clamp(SEL_AUTOSCROLL_MIN_V + dist * SEL_AUTOSCROLL_GAIN, SEL_AUTOSCROLL_MIN_V, SEL_AUTOSCROLL_MAX_V)
								new_sy := clamp(above ? (box.scroll.y - speed * dt) : (box.scroll.y + speed * dt), 0.0, max_sy)
								if abs(new_sy - box.scroll.y) > 0.01 {
									box.scroll.y = new_sy
									box.scroll_target.y = new_sy
									ed.scroll_y = new_sy
									sh.effects.dirty = true
								}
							}
						}
						still_can := above ? (box.scroll.y > 0.01) : (box.scroll.y < max_sy - 0.01)
						if still_can {
							sh.ui.animating = true
						}
					}
				}
				if !in_edge {
					ed.autoscroll_active = false
					ed.autoscroll_last_s = 0
				}

				pad_l := box.style.padding[0]
				pad_t := box.style.padding[1]
				pad_r := box.style.padding[2]
				avail_w := max(48.0, rect_w(box.rect) - pad_l - pad_r)
				editor_sync_wrap_cache(&sh.ui, &ed.wrap, buf, nil, avail_w, EDITOR_FONT_SIZE_DP)
				local_x := mouse.x - (box.rect.x0 + pad_l)
				local_y := clamp(mouse.y, box.rect.y0, box.rect.y1) - (box.rect.y0 + pad_t) + box.scroll.y
				hit_byte, hit_aff, _ := editor_hit_test_local(&sh.ui, &ed.wrap, local_x, local_y, for_word = (ed.drag_granularity == .Word))
				src := ime.text_buffer_string(buf)

				switch ed.drag_granularity {
				case .Char:
					if hit_byte != buf.cursor || hit_aff != ed.affinity {
						ime.text_buffer_set_cursor(buf, hit_byte, extend_sel = true)
						ed.affinity = hit_aff
						sh.effects.dirty = true
					}
				case .Word:
					w_lo, w_hi := ime.word_bounds_in_text(src, hit_byte)
					new_a, new_c: int
					if w_lo < ed.drag_anchor_lo {
						new_a, new_c = ed.drag_anchor_hi, w_lo
					} else if w_hi > ed.drag_anchor_hi {
						new_a, new_c = ed.drag_anchor_lo, w_hi
					} else {
						new_a, new_c = ed.drag_anchor_lo, ed.drag_anchor_hi
					}
					if new_a != buf.anchor || new_c != buf.cursor {
						ime.text_buffer_set_selection(buf, new_a, new_c)
						ed.affinity = .Downstream
						sh.effects.dirty = true
					}
				case .Paragraph:
					p_lo, p_hi := ime.paragraph_bounds_in_text(src, hit_byte)
					new_a, new_c: int
					if p_lo < ed.drag_anchor_lo {
						new_a, new_c = ed.drag_anchor_hi, p_lo
					} else if p_hi > ed.drag_anchor_hi {
						new_a, new_c = ed.drag_anchor_lo, p_hi
					} else {
						new_a, new_c = ed.drag_anchor_lo, ed.drag_anchor_hi
					}
					if new_a != buf.anchor || new_c != buf.cursor {
						ime.text_buffer_set_selection(buf, new_a, new_c)
						ed.affinity = .Downstream
						sh.effects.dirty = true
					}
				}
				if ime.text_buffer_has_selection(buf) {
					shell_clear_selection(sh)
				}
			}
		}

		editor_sync_scroll_to_caret(&sh.ui, ed, buf, comp)
	}

	if sh.composer_editor.last_box != nil {
		sh.composer_text_rect = sh.composer_editor.last_box.rect
		comp_ptr := shell_is_composer_composing(sh, store) ? &sh.ime_comp : nil
		update_one(sh, &sh.composer_editor, &sh.composer, comp_ptr, now_s, advance_clock)
	} else {
		sh.composer_editor.dragging = false
		sh.composer_editor.autoscroll_active = false
	}

	for req_id, rd in sh.request_drafts {
		if rd == nil do continue
		if rd.editor.last_box != nil {
			comp_ptr := shell_is_inbox_answer_composing(sh, store, req_id) ? &sh.ime_comp : nil
			update_one(sh, &rd.editor, &rd.text, comp_ptr, now_s, advance_clock)
		} else {
			rd.editor.dragging = false
			rd.editor.autoscroll_active = false
		}
	}
}

@(private)
ensure_editor_wrap_for_key :: proc(sh: ^Shell, ed: ^Multiline_Editor_State, buf: ^ime.Text_Buffer) {
	if ed == nil do return
	avail_w: f32 = ed.wrap.avail_w > 0 ? ed.wrap.avail_w : 600.0
	if ed.last_box != nil && !rect_is_empty(ed.last_box.rect) {
		avail_w = max(48.0, rect_w(ed.last_box.rect) - ed.last_box.style.padding[0] - ed.last_box.style.padding[2])
	}
	editor_sync_wrap_cache(&sh.ui, &ed.wrap, buf, nil, avail_w, EDITOR_FONT_SIZE_DP)
}

// Shared text-editing key handler for Composer, Request Answer input, and Command Palette (S6-A A4).
// Uses exact modifier matching so Windows AltGr (`Ctrl+Alt`) never misfires editing shortcuts.
@(private)
handle_text_buffer_edit_key :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	buf: ^ime.Text_Buffer,
	ed: ^Multiline_Editor_State,
	platform: proto.Platform_Kind,
	ev: Key_Input,
	now_s: f64,
) -> bool {
	// A4: While IME composition is active, all editing/navigation/undo keys belong to the IME.
	if shell_is_ime_composing(sh) {
		return false
	}

	MOD_SHIFT :: u32(1)
	MOD_CTRL  :: u32(2)
	MOD_ALT   :: u32(4)
	MOD_META  :: u32(8)

	mods := ev.modifiers & 0xF
	is_mac := proto.platform_is_macos(platform)
	pri_mod: u32 = is_mac ? MOD_META : MOD_CTRL
	shift := (mods & MOD_SHIFT) != 0
	non_shift := mods & ~MOD_SHIFT

	// 1. Select All: ⌘A (macOS) / Ctrl+A (Windows). Note: ⌃A on macOS is Line Start!
	if mods == pri_mod && key_is(platform, ev.key_code, .A) {
		// S7-B B14 + S7-C C8: In split view, if the user clicked/selected in Diff and has NOT
		// subsequently typed/edited/moved the cursor in Composer, Select All selects that diff section.
		if buf == &sh.composer && sh.diff_select_all_eligible && !ime.text_buffer_has_selection(buf) &&
		   ((sh.selection.active && sh.selection.region == .Diff) || (sh.selection.has_caret_anchor && sh.selection.caret_region == .Diff)) {
			if shell_select_all_in_diff_section(sh, store) {
				return true
			}
		}
		ime.text_buffer_select_all(buf)
		if buf == &sh.composer {
			sh.diff_select_all_eligible = false
		}
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
		}
		if ime.text_buffer_has_selection(buf) {
			shell_clear_selection(sh)
		}
		sh.effects.dirty = true
		return true
	}

	// 2. Copy: ⌘C (macOS) / Ctrl+C (Windows)
	if mods == pri_mod && key_is(platform, ev.key_code, .C) {
		if shell_editor_copy_selection(sh, buf) {
			return true
		}
		// D8: With no input selection, copy active content selection (if any) without clobbering clipboard.
		if shell_copy_content_selection(sh, store, now_s) {
			return true
		}
		return true
	}

	// 3. Cut: ⌘X (macOS) / Ctrl+X (Windows) — no-op on clipboard when no selection
	if mods == pri_mod && key_is(platform, ev.key_code, .X) {
		_ = shell_editor_cut_selection(sh, buf, ed)
		return true
	}

	// 4. Paste: ⌘V (macOS) / Ctrl+V (Windows)
	if mods == pri_mod && key_is(platform, ev.key_code, .V) {
		sh.effects.request_paste = true
		return true
	}

	// 5. Undo: ⌘Z (macOS) / Ctrl+Z (Windows)
	if mods == pri_mod && key_is(platform, ev.key_code, .Z) {
		if ime.text_buffer_undo(buf) {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
			sh.effects.dirty = true
		}
		return true
	}

	// 6. Redo: ⇧⌘Z (macOS) / Ctrl+Y or Ctrl+Shift+Z (Windows)
	is_redo := (is_mac && mods == (MOD_META | MOD_SHIFT) && key_is(platform, ev.key_code, .Z)) ||
	           (!is_mac && ((mods == MOD_CTRL && key_is(platform, ev.key_code, .Y)) ||
	                        (mods == (MOD_CTRL | MOD_SHIFT) && key_is(platform, ev.key_code, .Z))))
	if is_redo {
		if ime.text_buffer_redo(buf) {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
			sh.effects.dirty = true
		}
		return true
	}

	// 7. Delete to Line Start: macOS ⌘⌫ only
	if is_mac && mods == MOD_META && key_is(platform, ev.key_code, .Backspace) {
		line_start := 0
		if ed != nil {
			ensure_editor_wrap_for_key(sh, ed, buf)
			li, _ := editor_caret_line_and_x(&sh.ui, &ed.wrap, buf.cursor, ed.affinity)
			if li >= 0 && li < len(ed.wrap.lines) {
				line_start = int(ed.wrap.lines[li].start)
			}
		}
		if ime.text_buffer_delete_to_line_start(buf, line_start) {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			sh.effects.dirty = true
		}
		return true
	}

	// 8. Delete Word Backward: ⌥⌫ (macOS) / Ctrl+Backspace (Windows)
	word_del_mod: u32 = is_mac ? MOD_ALT : MOD_CTRL
	if mods == word_del_mod && key_is(platform, ev.key_code, .Backspace) {
		if ime.text_buffer_delete_word_backward(buf) {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			sh.effects.dirty = true
		}
		return true
	}

	// 9. Delete Word Forward: ⌥⌦ (macOS) / Ctrl+Delete (Windows)
	if mods == word_del_mod && key_is(platform, ev.key_code, .Delete) {
		if ime.text_buffer_delete_word_forward(buf, to_next_word_start = !is_mac) {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			sh.effects.dirty = true
		}
		return true
	}

	// 10. Plain Backspace / Delete (unmodified or Shift)
	// S6-C C5: In Composer with no selection, Backspace immediately after a mention or Delete immediately before one
	// deletes the entire mention atomically in one undo step.
	if (mods == 0 || mods == MOD_SHIFT) && key_is(platform, ev.key_code, .Backspace) {
		deleted := false
		if buf == &sh.composer && !ime.text_buffer_has_selection(buf) && store != nil && store.route_kind == .Coding_Session && len(store.active_session_id) > 0 {
			if sm := shell_get_session_mentions(sh, store.active_session_id); sm != nil && len(sm.items) > 0 {
				mention_highlight_cache_sync(&sh.composer_mention_cache, ime.text_buffer_string(buf), buf.version, store.active_session_id, sm)
				for m in sh.composer_mention_cache.matches {
					if m.byte_end == buf.cursor {
						deleted = ime.text_buffer_replace_range(buf, m.byte_start, m.byte_end, "", .Atomic)
						break
					}
				}
			}
		}
		if !deleted {
			deleted = ime.text_buffer_backspace(buf)
		}
		if deleted {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			sh.effects.dirty = true
		}
		return true
	}
	if (mods == 0 || mods == MOD_SHIFT) && key_is(platform, ev.key_code, .Delete) {
		deleted := false
		if buf == &sh.composer && !ime.text_buffer_has_selection(buf) && store != nil && store.route_kind == .Coding_Session && len(store.active_session_id) > 0 {
			if sm := shell_get_session_mentions(sh, store.active_session_id); sm != nil && len(sm.items) > 0 {
				mention_highlight_cache_sync(&sh.composer_mention_cache, ime.text_buffer_string(buf), buf.version, store.active_session_id, sm)
				for m in sh.composer_mention_cache.matches {
					if m.byte_start == buf.cursor {
						deleted = ime.text_buffer_replace_range(buf, m.byte_start, m.byte_end, "", .Atomic)
						break
					}
				}
			}
		}
		if !deleted {
			deleted = ime.text_buffer_delete_forward(buf)
		}
		if deleted {
			if ed != nil {
				ed.affinity = .Downstream
				ed.has_goal_x = false
				ed.reveal_caret_pending = true
			}
			sh.effects.dirty = true
		}
		return true
	}

	// 11. Document Start / End: ⌘↑ / ⌘↓ (macOS), Ctrl+Home / Ctrl+End (Windows), + Shift to select
	is_doc_start := (is_mac && non_shift == MOD_META && key_is(platform, ev.key_code, .Up)) ||
	                (!is_mac && non_shift == MOD_CTRL && key_is(platform, ev.key_code, .Home))
	if is_doc_start {
		ime.text_buffer_move_home(buf, shift)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	is_doc_end := (is_mac && non_shift == MOD_META && key_is(platform, ev.key_code, .Down)) ||
	              (!is_mac && non_shift == MOD_CTRL && key_is(platform, ev.key_code, .End))
	if is_doc_end {
		ime.text_buffer_move_end(buf, shift)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	// 12. Visual Line Start / End:
	// macOS: ⌘← / ⌘→, Home / End, ⌃A / ⌃E (+ Shift); Windows: Home / End (+ Shift)
	is_line_start := (non_shift == 0 && key_is(platform, ev.key_code, .Home)) ||
	                 (is_mac && non_shift == MOD_META && key_is(platform, ev.key_code, .Left)) ||
	                 (is_mac && non_shift == MOD_CTRL && key_is(platform, ev.key_code, .A))
	if is_line_start {
		if ed != nil {
			ensure_editor_wrap_for_key(sh, ed, buf)
			li, _ := editor_caret_line_and_x(&sh.ui, &ed.wrap, buf.cursor, ed.affinity)
			target := (li >= 0 && li < len(ed.wrap.lines)) ? int(ed.wrap.lines[li].start) : 0
			ime.text_buffer_set_cursor(buf, target, shift)
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		} else {
			ime.text_buffer_move_home(buf, shift)
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	is_line_end := (non_shift == 0 && key_is(platform, ev.key_code, .End)) ||
	               (is_mac && non_shift == MOD_META && key_is(platform, ev.key_code, .Right)) ||
	               (is_mac && non_shift == MOD_CTRL && key_is(platform, ev.key_code, .E))
	if is_line_end {
		if ed != nil {
			ensure_editor_wrap_for_key(sh, ed, buf)
			li, _ := editor_caret_line_and_x(&sh.ui, &ed.wrap, buf.cursor, ed.affinity)
			if li >= 0 && li < len(ed.wrap.lines) {
				ln := ed.wrap.lines[li]
				target := int(ln.end)
				ime.text_buffer_set_cursor(buf, target, shift)
				// Stay at end of this visual line on soft-wrap boundaries!
				if !ln.hard_break && li + 1 < len(ed.wrap.lines) && int(ed.wrap.lines[li + 1].start) == target {
					ed.affinity = .Upstream
				} else {
					ed.affinity = .Downstream
				}
			} else {
				ime.text_buffer_move_end(buf, shift)
				ed.affinity = .Downstream
			}
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		} else {
			ime.text_buffer_move_end(buf, shift)
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	// 13. Word Left / Right: ⌥← / ⌥→ (macOS, word end) vs Ctrl+← / Ctrl+→ (Windows, next word start)
	if non_shift == word_del_mod && key_is(platform, ev.key_code, .Left) {
		ime.text_buffer_move_word_left(buf, shift)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}
	if non_shift == word_del_mod && key_is(platform, ev.key_code, .Right) {
		ime.text_buffer_move_word_right(buf, shift, to_next_word_start = !is_mac)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	// 14. Vertical Visual-Line Navigation: ↑ / ↓ (+ Shift) for multi-line editors only
	if ed != nil && non_shift == 0 && (key_is(platform, ev.key_code, .Up) || key_is(platform, ev.key_code, .Down)) {
		going_up := key_is(platform, ev.key_code, .Up)
		ensure_editor_wrap_for_key(sh, ed, buf)
		cur_line, cur_x := editor_caret_line_and_x(&sh.ui, &ed.wrap, buf.cursor, ed.affinity)
		if !ed.has_goal_x {
			ed.goal_x = cur_x
			ed.has_goal_x = true
		}
		if going_up {
			if cur_line <= 0 {
				ime.text_buffer_move_home(buf, shift)
				ed.affinity = .Downstream
			} else {
				target_li := cur_line - 1
				hit_byte, hit_aff, _ := editor_hit_test_local(&sh.ui, &ed.wrap, ed.goal_x, f32(target_li) * EDITOR_LINE_H_DP + EDITOR_LINE_H_DP * 0.5)
				ime.text_buffer_set_cursor(buf, hit_byte, shift)
				ed.affinity = hit_aff
			}
		} else {
			if cur_line >= len(ed.wrap.lines) - 1 {
				ime.text_buffer_move_end(buf, shift)
				ed.affinity = .Downstream
			} else {
				target_li := cur_line + 1
				hit_byte, hit_aff, _ := editor_hit_test_local(&sh.ui, &ed.wrap, ed.goal_x, f32(target_li) * EDITOR_LINE_H_DP + EDITOR_LINE_H_DP * 0.5)
				ime.text_buffer_set_cursor(buf, hit_byte, shift)
				ed.affinity = hit_aff
			}
		}
		ed.reveal_caret_pending = true
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	// 15. Character Left / Right: ← / → (+ Shift)
	if non_shift == 0 && key_is(platform, ev.key_code, .Left) {
		ime.text_buffer_move_left(buf, shift)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}
	if non_shift == 0 && key_is(platform, ev.key_code, .Right) {
		ime.text_buffer_move_right(buf, shift)
		if ed != nil {
			ed.affinity = .Downstream
			ed.has_goal_x = false
			ed.reveal_caret_pending = true
		}
		if ime.text_buffer_has_selection(buf) do shell_clear_selection(sh)
		sh.effects.dirty = true
		return true
	}

	return false
}

// A8: Multi-line text inputs normalize `\r\n` and standalone `\r` to `\n`,
// keep `\n` and `\t`, and strip all other ASCII/C1 control characters.
sanitize_multiline_text :: proc(s: string, allocator := context.temp_allocator) -> string {
	needs_clean := false
	for r in s {
		if r == '\r' || (r < 0x20 && r != '\n' && r != '\t') || r == 0x7F || (r >= 0x80 && r <= 0x9F) {
			needs_clean = true
			break
		}
	}
	if !needs_clean do return s
	b: strings.Builder
	strings.builder_init(&b, allocator)
	i := 0
	for i < len(s) {
		ch := s[i]
		if ch == '\r' {
			strings.write_byte(&b, '\n')
			if i + 1 < len(s) && s[i + 1] == '\n' {
				i += 2
			} else {
				i += 1
			}
			continue
		}
		if ch < 0x80 {
			if ch == '\n' || ch == '\t' || (ch >= 0x20 && ch != 0x7F) {
				strings.write_byte(&b, ch)
			}
			i += 1
			continue
		}
		// Decode multi-byte UTF-8 rune
		r: rune
		for dec in s[i:] {
			r = dec
			break
		}
		rlen := 1
		if ch >= 0xF0 {
			rlen = min(4, len(s) - i)
		} else if ch >= 0xE0 {
			rlen = min(3, len(s) - i)
		} else if ch >= 0xC0 {
			rlen = min(2, len(s) - i)
		}
		if !(r >= 0x80 && r <= 0x9F) {
			strings.write_string(&b, s[i : i + rlen])
		}
		i += rlen
	}
	return strings.to_string(b)
}

// V7: Single-line text inputs (Command Palette, Menu Search) replace `\r\n`, `\n`, `\r` with a space
// and strip other control characters.
sanitize_single_line_text :: proc(s: string, allocator := context.temp_allocator) -> string {
	needs_clean := false
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		if ch < 0x20 || ch == 0x7F {
			needs_clean = true
			break
		}
	}
	if !needs_clean do return s
	b: strings.Builder
	strings.builder_init(&b, allocator)
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		if ch == '\r' {
			strings.write_byte(&b, ' ')
			if i + 1 < len(s) && s[i + 1] == '\n' {
				i += 1
			}
		} else if ch == '\n' {
			strings.write_byte(&b, ' ')
		} else if ch >= 0x20 && ch != 0x7F {
			strings.write_byte(&b, ch)
		}
	}
	return strings.to_string(b)
}

shell_insert_text :: proc(sh: ^Shell, store: ^proto.Stream_Store, utf8_text: string, source: ime.Edit_Source = .Typing) {
	if len(utf8_text) == 0 do return
	// B7: Swallow any follow-up text event emitted by the host for a consumed two-step chord key (e.g. `Z`).
	if sh.suppress_next_text_key {
		sh.suppress_next_text_key = false
		expected := sh.suppress_text_rune
		sh.suppress_text_rune = 0
		if source == .Typing && len(utf8_text) == 1 {
			ch := utf8_text[0]
			if ch >= 'A' && ch <= 'Z' do ch += 'a' - 'A'
			if rune(ch) == expected {
				return
			}
		}
	}
	shell_sync_ime_target(sh, store)
	switch shell_active_text_target(sh, store) {
	case .Menu_Search:
		clean := sanitize_single_line_text(utf8_text)
		next_q := strings.concatenate({sh.menu.search_query, clean}, context.temp_allocator)
		menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
		sh.effects.dirty = true
	case .Palette:
		clean := sanitize_single_line_text(utf8_text)
		if len(clean) > 0 {
			ime.text_buffer_insert(&sh.palette.query, clean, source)
			palette_rebuild_entries(&sh.palette, store, &sh.catalog, &sh.i18n)
			sh.effects.dirty = true
		}
	case .Inbox_Answer:
		if draft, ok := shell_focused_answer_draft(sh, store); ok {
			clean := sanitize_multiline_text(utf8_text)
			if len(clean) > 0 {
				ime.text_buffer_insert(&draft.text, clean, source)
				draft.editor.affinity = .Downstream
				draft.editor.has_goal_x = false
				draft.editor.reveal_caret_pending = true
				request_draft_set_error(draft, "")
				sh.effects.dirty = true
			}
		}
	case .Composer:
		shell_sync_composer_draft(sh, store)
		if sh.window_focused {
			sh.composer_focused = true
			sh.composer_restore_focus = false
		}
		// S7-C C8: Typing/pasting into Composer returns Cmd/Ctrl+A ownership to Composer.
		sh.diff_select_all_eligible = false
		if sh.selection.caret_region == .Diff {
			sh.selection.has_caret_anchor = false
			sh.selection.caret_region = .None
		}
		clean := sanitize_multiline_text(utf8_text)
		if len(clean) > 0 {
			if sh.mention_popup.has_dismissed_trigger {
				sel_lo, sel_hi := ime.text_buffer_selection_range(&sh.composer)
				if (sel_lo <= sh.mention_popup.dismissed_trigger_start && sel_hi > sh.mention_popup.dismissed_trigger_start) ||
				   strings.contains(clean, "@") || strings.contains(clean, "＠") {
					sh.mention_popup.has_dismissed_trigger = false
				}
			}
			ime.text_buffer_insert(&sh.composer, clean, source)
			sh.composer_editor.affinity = .Downstream
			sh.composer_editor.has_goal_x = false
			sh.composer_editor.reveal_caret_pending = true
			sync_reason: Mention_Sync_Reason = .Sync_Only
			switch source {
			case .Typing, .Ime_Commit:
				sync_reason = .Typing_Commit
			case .Quote:
				sync_reason = .Sync_Only
			case .Paste, .Backspace, .Delete_Forward, .Cut, .Atomic:
				sync_reason = .User_Edit
			}
			shell_sync_mention_trigger(sh, store, sync_reason)
			sh.effects.dirty = true
		}
	case .None:
	}
}

shell_ime_compose :: proc(sh: ^Shell, store: ^proto.Stream_Store, marked_utf8: string, sel_start, sel_len: i32) {
	sh.chord_prefix_active = false
	shell_sync_ime_target(sh, store)
	if shell_active_text_target(sh, store) == .None {
		ime.composition_destroy(&sh.ime_comp)
		// A6: Non-empty composition arriving when no text input accepts text must tell host to cancel OS IME.
		if len(marked_utf8) > 0 {
			sh.effects.ime_cancel = true
			sh.effects.dirty = true
		}
		return
	}
	ime.composition_set(&sh.ime_comp, marked_utf8, sel_start, sel_len)
	shell_sync_mention_trigger(sh, store)
	sh.effects.dirty = true
}

shell_ime_commit :: proc(sh: ^Shell, store: ^proto.Stream_Store, committed_utf8: string) {
	_, canceled_comp := shell_sync_ime_target(sh, store)
	if canceled_comp {
		return
	}
	switch shell_active_text_target(sh, store) {
	case .Menu_Search:
		ime.composition_destroy(&sh.ime_comp)
		if len(committed_utf8) > 0 {
			clean := sanitize_single_line_text(committed_utf8)
			next_q := strings.concatenate({sh.menu.search_query, clean}, context.temp_allocator)
			menu_update_search_query(&sh.menu, next_q, sh.win_w, sh.win_h, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
		}
		sh.effects.dirty = true
	case .Palette:
		clean := sanitize_single_line_text(committed_utf8)
		ime.composition_commit(&sh.ime_comp, &sh.palette.query, clean)
		palette_rebuild_entries(&sh.palette, store, &sh.catalog, &sh.i18n)
		sh.effects.dirty = true
	case .Inbox_Answer:
		if draft, ok := shell_focused_answer_draft(sh, store); ok {
			clean := sanitize_multiline_text(committed_utf8)
			ime.composition_commit(&sh.ime_comp, &draft.text, clean)
			draft.editor.affinity = .Downstream
			draft.editor.has_goal_x = false
			draft.editor.reveal_caret_pending = true
			request_draft_set_error(draft, "")
			sh.effects.dirty = true
		} else {
			ime.composition_destroy(&sh.ime_comp)
		}
	case .Composer:
		shell_sync_composer_draft(sh, store)
		if sh.window_focused {
			sh.composer_focused = true
			sh.composer_restore_focus = false
		}
		// S7-C C8: IME commit into Composer returns Cmd/Ctrl+A ownership to Composer.
		sh.diff_select_all_eligible = false
		if sh.selection.caret_region == .Diff {
			sh.selection.has_caret_anchor = false
			sh.selection.caret_region = .None
		}
		clean := sanitize_multiline_text(committed_utf8)
		if sh.mention_popup.has_dismissed_trigger {
			sel_lo, sel_hi := ime.text_buffer_selection_range(&sh.composer)
			if (sel_lo <= sh.mention_popup.dismissed_trigger_start && sel_hi > sh.mention_popup.dismissed_trigger_start) ||
			   strings.contains(clean, "@") || strings.contains(clean, "＠") {
				sh.mention_popup.has_dismissed_trigger = false
			}
		}
		ime.composition_commit(&sh.ime_comp, &sh.composer, clean)
		sh.composer_editor.affinity = .Downstream
		sh.composer_editor.has_goal_x = false
		sh.composer_editor.reveal_caret_pending = true
		shell_sync_mention_trigger(sh, store, len(clean) > 0 ? .Typing_Commit : .Sync_Only)
		sh.effects.dirty = true
	case .None:
		ime.composition_destroy(&sh.ime_comp)
	}
}

@(private)
shell_box_occluded_for_a11y :: proc(sh: ^Shell, target: ^UI_Box) -> bool {
	if sh.menu.open && target.effective_layer < LAYER_CONTEXT_MENU {
		return true
	}
	vis := rect_intersect(target.rect, target.scissor_rect)
	if rect_w(vis) < 1.0 || rect_h(vis) < 1.0 do return true
	center := Vec2{(vis.x0 + vis.x1) * 0.5, (vis.y0 + vis.y1) * 0.5}
	for _, o in sh.ui.box_cache {
		if o.last_frame_touched != sh.ui.frame_index do continue
		if .Hidden in o.flags do continue
		if o.effective_layer <= target.effective_layer do continue
		if o.role == .Dialog {
			return true
		}
		if (.Mouse_Sink in o.flags) || o.role == .Menu {
			if rect_contains(o.rect, center) {
				return true
			}
		}
	}
	return false
}

shell_handle_a11y_action :: proc(sh: ^Shell, store: ^proto.Stream_Store, node_id: u64, action: a11y.Action_Kind) {
	defer shell_sync_ime_target(sh, store)
	now_s := sh.last_now_s
	switch node_id {
	case a11y.NODE_BTN_CLASSIC:
		emit_page_msg(sh, proto.build_page_toggle())
	case a11y.NODE_BTN_FALLBACK_CLASSIC:
		open_in_classic(sh, store, store.route)
	case a11y.NODE_BTN_SEARCH_TOP, a11y.NODE_BTN_SIDEBAR_SEARCH:
		shell_open_palette(sh, store, now_s)
	case a11y.NODE_BTN_SIDEBAR_INBOX:
		navigate_to_route(sh, store, proto.route_inbox())
	case a11y.NODE_BTN_NEW_SESSION:
		open_new_session_page(sh, store)
	case a11y.NODE_BTN_TOGGLE_RAIL:
		if !shell_rail_is_forced_mini(sh, store) {
			sh.rail_collapsed = !sh.rail_collapsed
		}
	case a11y.NODE_BTN_BACKDROP:
		cycle_backdrop(sh, store.host_ctx.platform, now_s)
	case a11y.NODE_COMPOSER_INPUT:
		if shell_composer_visible(sh, store) {
			shell_blur_inbox_answer(sh)
			sh.composer_focused = true
			sh.composer_restore_focus = false
		}
	case a11y.NODE_BTN_SEND:
		if shell_composer_visible(sh, store) {
			submit_composer(sh, store, now_s)
		}
	case a11y.NODE_BTN_STOP:
		if len(store.active_session_id) > 0 {
			_ = shell_stop_session(sh, store, store.active_session_id)
		}
	case:
		if node_id >= a11y.NODE_SESSION_BASE && node_id < a11y.NODE_INBOX_REJECT_BASE {
			sid := shell_session_id_for_a11y(sh, node_id)
			if len(sid) > 0 {
				for row in store.sessions {
					if row.id == sid {
						select_session_by_id(sh, store, sid)
						break
					}
				}
			}
		} else if node_id >= a11y.NODE_INBOX_REJECT_BASE && node_id < a11y.NODE_MENU_ITEM_BASE {
			req_id := shell_inbox_id_for_a11y(sh, node_id)
			if len(req_id) > 0 {
				shell_start_inbox_decline(sh, store, req_id)
			}
		} else if (action == .Press || action == .Focus) && node_id != 0 {
			// V8 / W7: Auto-assigned a11y IDs derived from retained `box.key`:
			// - `.Press` produces a normal `clicked` on the next frame for `.Clickable` boxes;
			// - `.Focus` focuses `.Text_Input` boxes (never triggering clicks on buttons).
			for _, b in sh.ui.box_cache {
				if b.last_frame_touched != sh.ui.frame_index do continue
				if b.a11y_id != 0 || ui_auto_a11y_id(b.key) != node_id do continue
				if (.Hidden in b.flags) || (.Disabled in b.flags) || (.No_Touchy in b.flags) || b.aria.disabled {
					return
				}
				if shell_box_occluded_for_a11y(sh, b) do return
				if action == .Focus {
					if !(.Text_Input in b.flags) || !(.Focusable in b.flags) do return
					if len(b.a11y_focus_req_id) > 0 {
						shell_focus_inbox_answer(sh, b.a11y_focus_req_id)
					}
					sh.ui.focus_key = b.key
					sh.effects.dirty = true
					return
				}
				if !(.Clickable in b.flags) do return
				sh.ui.pending_a11y_click_key = b.key
				sh.effects.dirty = true
				return
			}
			return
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
	case .Open_Account:
		open_account_modal(sh, store, now_s)
		sh.effects.dirty = true
	case .Go_Home:
		navigate_to_route(sh, store, proto.route_home())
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
		open_new_session_page(sh, store)
	case .Open_Command_Palette:
		shell_cancel_ime_composition(sh)
		shell_open_palette(sh, store, now_s)
	case .Open_Inbox:
		navigate_to_route(sh, store, proto.route_inbox())
	case .Open_Home:
		navigate_to_route(sh, store, proto.route_home())
	case .Open_Start:
		open_new_session_page(sh, store)
	case .Open_Settings:
		navigate_to_settings(sh, store, now_s)
	case .Open_Session_Settings:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		if len(sid) > 0 {
			open_session_settings_for_id(sh, store, sid)
		}
	case .Open_Account:
		open_account_modal(sh, store, now_s)
	case .Open_Plugins:
		navigate_to_route(sh, store, proto.route_plugins())
	case .Toggle_Rail:
		if !shell_rail_is_forced_mini(sh, store) {
			sh.rail_collapsed = !sh.rail_collapsed
		}
	case .Set_Theme:
		if shell_set_theme_by_id(sh, act.arg_str) {
			shell_show_toast(sh, shell_tr_fmt(sh, .Status_Theme_Changed, {{key = "name", value = sh.theme.name}}), now_s)
		}
	case .Set_Backdrop:
		sh.backdrop = act.backdrop
		emit_page_msg(sh, proto.build_page_backdrop(act.backdrop))
		shell_show_toast(sh, shell_tr_fmt(sh, .Status_Backdrop_Changed, {{key = "name", value = backdrop_display_label(&sh.i18n, act.backdrop)}}), now_s)
	case .Set_Send_Mode:
		sh.send_mode = act.send_mode
	case .Set_Start_Project:
		target := proto.route_new_session(store.root_workspace, act.arg_str)
		if len(target) == 0 {
			shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
			sh.effects.dirty = true
		} else {
			navigate_to_route(sh, store, target)
		}
	case .Set_Language:
		shell_set_language_preference(sh, store, act.arg_str)
	case .Set_Model:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		if len(sid) == 0 || len(act.arg_str2) == 0 || len(act.arg_str3) == 0 do break
		if shell_is_model_switch_pending(sh, sid) do break
		if store.models_session != sid || store.models_state != .Normal || !store.models_can_set do break
		if store.models_has_current &&
		   store.models_current.provider == act.arg_str2 &&
		   store.models_current.model == act.arg_str3 {
			break
		}
		thinking := DEFAULT_THINKING_LEVEL
		if store.models_has_current && len(store.models_current.thinking) > 0 {
			thinking = store.models_current.thinking
		}
		_ = shell_send_write_call(sh, store, Write_Call{
			kind       = .Session_Set_Model,
			session_id = sid,
			provider   = act.arg_str2,
			model      = act.arg_str3,
			thinking   = thinking,
		})
	case .Set_Thinking_Level:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		if len(sid) == 0 || len(act.arg_str2) == 0 do break
		if shell_is_model_switch_pending(sh, sid) do break
		if store.models_session != sid || store.models_state != .Normal || !store.models_can_set || !store.models_has_current || !models_thinking_levels_shown(store) do break
		if store.models_current.thinking == act.arg_str2 do break
		_ = shell_send_write_call(sh, store, Write_Call{
			kind       = .Session_Set_Model,
			session_id = sid,
			provider   = store.models_current.provider,
			model      = store.models_current.model,
			thinking   = act.arg_str2,
		})
	case .Compact_Session:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		if len(sid) == 0 do break
		_ = shell_send_write_call(sh, store, Write_Call{
			kind         = .Session_Compact,
			session_id   = sid,
			instructions = act.arg_str2,
		})
	case .Rename_Session:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		trimmed := strings.trim_space(act.arg_str2)
		if len(sid) == 0 || len(trimmed) == 0 || utf16_code_unit_len(trimmed) > RENAME_MAX_UTF16_UNITS do break
		_ = shell_send_write_call(sh, store, Write_Call{
			kind       = .Sessions_Rename,
			session_id = sid,
			title      = trimmed,
		})
	case .Open_Rename_Palette:
		sid := len(act.arg_str) > 0 ? act.arg_str : store.active_session_id
		if len(sid) == 0 do break
		restore := menu_close(&sh.menu)
		if len(restore) > 0 do shell_set_theme_by_id(sh, restore)
		dropdown_close(&sh.dropdown)
		shell_cancel_ime_composition(sh)
		palette_open_rename(&sh.palette, now_s, sh.theme.id, sid, store, &sh.catalog, &sh.i18n)
		shell_sync_composer_visibility(sh, store)
	case .Open_Pane_View:
		navigate_to_coding(sh, store)
		tg := act.has_target_group ? act.target_group : sh.panes.active_group
		panes_open_tab(&sh.panes, act.pane, tg)
		shell_sync_composer_visibility(sh, store)
	case .Files_Set_Browse_Path:
		shell_set_files_browse_path(sh, store, act.arg_str)
	case .Files_Toggle_Hidden:
		shell_toggle_files_hidden(sh, store)
	case .Split_Pane:
		navigate_to_coding(sh, store)
		m := shell_pane_layout_metrics(sh, store)
		if panes_split_active(&sh.panes, act.split_edge, m) {
			shell_sync_composer_visibility(sh, store)
		}
	case .Move_Pane:
		if store.route_kind == .Coding_Session {
			layout := shell_pane_layout(sh, store)
			if panes_move_active_to_direction(&sh.panes, act.move_dir, layout) {
				shell_sync_composer_visibility(sh, store)
			}
		}
	case .Toggle_Zoom_Pane:
		if store.route_kind == .Coding_Session && (panes_group_count(&sh.panes) > 1 || sh.panes.zoomed) {
			panes_toggle_zoom(&sh.panes)
			shell_sync_composer_visibility(sh, store)
		}
	case .Close_Active_Pane:
		if store.route_kind == .Coding_Session {
			_ = panes_close_active_tab(&sh.panes, shell_panes_visible(sh, store))
			shell_sync_composer_visibility(sh, store)
		}
	case .Pin_Session:
		_ = shell_send_write_call(sh, store, Write_Call{kind = .Sessions_Pin, session_id = act.arg_str, flag = act.arg_bool})
	case .Archive_Session:
		_ = shell_send_write_call(sh, store, Write_Call{kind = .Sessions_Archive, session_id = act.arg_str, flag = act.arg_bool})
	case .Navigate_Route:
		navigate_to_route(sh, store, act.arg_str)
	case .Select_Session:
		select_session_by_id(sh, store, act.arg_str)
	case .Copy_Selection:
		_ = shell_copy_content_selection(sh, store, now_s)
	case .Quote_Selection:
		_ = shell_quote_content_selection(sh, store)
	case .Edit_Cut, .Edit_Copy, .Edit_Paste:
		shell_execute_editor_context_action(sh, store, act.kind, act.arg_bool, act.arg_str)
	}
}

// B6: Single source of truth for whether pressing plain `Esc` will stop the current run.
// Shared by `shell_handle_key` and the `Esc` hint inside `##composer_stop`.
shell_esc_can_stop_run :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	if sh == nil || store == nil do return false
	if store.route_kind != .Coding_Session do return false
	if store.transcript_run != .Busy || len(store.active_session_id) == 0 do return false
	if !store.connected || !store.hello_valid || shell_is_stopping(sh, store.active_session_id) do return false
	if shell_has_blocking_overlay(sh, store) do return false
	if sh.mention_popup.open do return false
	if len(sh.focused_answer_request_id) > 0 do return false
	if !shell_composer_visible(sh, store) do return false
	if len(ime.text_buffer_string(&sh.composer)) > 0 do return false
	if shell_is_ime_composing(sh) do return false
	return true
}

@(private)
shell_editor_copy_selection :: proc(sh: ^Shell, buf: ^ime.Text_Buffer) -> bool {
	if sh == nil || buf == nil do return false
	sel := ime.text_buffer_selected_string(buf)
	if len(sel) == 0 do return false
	if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
	sh.effects.clipboard_set = strings.clone(sel)
	return true
}

@(private)
shell_editor_cut_selection :: proc(sh: ^Shell, buf: ^ime.Text_Buffer, ed: ^Multiline_Editor_State) -> bool {
	if sh == nil || buf == nil do return false
	cut_txt, ok := ime.text_buffer_cut(buf, context.temp_allocator)
	if !ok do return false
	if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
	sh.effects.clipboard_set = strings.clone(cut_txt)
	if ed != nil {
		ed.affinity = .Downstream
		ed.has_goal_x = false
		ed.reveal_caret_pending = true
	}
	sh.effects.dirty = true
	return true
}

@(private)
shell_execute_editor_context_action :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	kind: Menu_Action_Kind,
	is_composer: bool,
	answer_req_id: string,
) {
	if is_composer {
		if !shell_composer_visible(sh, store) do return
		shell_blur_inbox_answer(sh)
		shell_sync_composer_draft(sh, store)
		sh.composer_focused = true
		sh.composer_restore_focus = false
		#partial switch kind {
		case .Edit_Cut:
			if shell_editor_cut_selection(sh, &sh.composer, &sh.composer_editor) {
				shell_sync_mention_trigger(sh, store, .User_Edit)
			}
		case .Edit_Copy:
			_ = shell_editor_copy_selection(sh, &sh.composer)
		case .Edit_Paste:
			sh.effects.request_paste = true
		}
		sh.effects.dirty = true
		return
	}

	draft := shell_get_request_draft(sh, answer_req_id)
	if draft == nil do return
	editable := false
	for w in store.inbox_waiting {
		if w.id == answer_req_id {
			dec_state := shell_inbox_decline_state(sh, w.id)
			sub_state := draft.submit_state
			is_submitting := sub_state == .Sending || sub_state == .Accepted
			editable = inbox_item_is_question(w) && inbox_item_can_answer(w) &&
			           !inbox_item_has_choices(w) &&
			           dec_state != .Pending && dec_state != .Sending &&
			           !is_submitting && sub_state != .Disconnected
			break
		}
	}
	if editable {
		shell_focus_inbox_answer(sh, answer_req_id)
	}
	#partial switch kind {
	case .Edit_Cut:
		if editable && shell_editor_cut_selection(sh, &draft.text, &draft.editor) {
			request_draft_set_error(draft, "")
		}
	case .Edit_Copy:
		_ = shell_editor_copy_selection(sh, &draft.text)
	case .Edit_Paste:
		if editable {
			sh.effects.request_paste = true
		}
	}
	sh.effects.dirty = true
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

shell_request_topic_retry :: proc(sh: ^Shell, tk: proto.Topic_Kind) {
	sh.effects.retry_topics += {tk}
	sh.effects.dirty = true
}

@(private)
select_session_by_id :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string) {
	if len(session_id) == 0 do return
	same_session := store.active_session_id == session_id
	target := proto.route_session(session_id)
	navigate_to_route(sh, store, target)
	proto.store_set_active_session(store, session_id)
	if same_session && proto.store_topic_status(store, .Transcript_Entries) == .Failed {
		shell_request_topic_retry(sh, .Transcript_Entries)
	}
	shell_on_route_or_session_changed(sh, store)
}

// B7: Opens the session containing an Inbox waiting/history item and schedules a one-shot
// scroll to its anchored transcript entry (or bottom when the entry is absent / in a subagent conv).
shell_open_inbox_item_in_session :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	session_id: string,
	has_anchor: bool,
	anchor: proto.Inbox_Anchor,
) {
	target_sid := (has_anchor && len(anchor.session) > 0) ? anchor.session : session_id
	if len(target_sid) == 0 do return

	panes_open_tab(&sh.panes, .Chat, 0)
	select_session_by_id(sh, store, target_sid)
	shell_clear_transcript_jump(sh)
	if has_anchor {
		sh.pending_jump.active = true
		sh.pending_jump.session_id = strings.clone(target_sid)
		sh.pending_jump.conversation = strings.clone(anchor.conversation)
		sh.pending_jump.entry_id = strings.clone(anchor.entry_id)
	}
	sh.effects.dirty = true
}

navigate_to_route :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: string) {
	if len(entry) == 0 do return
	next_kind := proto.classify_route(entry)
	if proto.routes_same_target(store.route, entry) && store.route_kind == next_kind {
		return
	}
	proto.store_set_route(store, entry)
	proto.store_record_pending_navigate(store, entry)
	emit_page_msg(sh, proto.build_page_navigate(entry))
	shell_on_route_or_session_changed(sh, store)
}

open_in_classic :: proc(sh: ^Shell, store: ^proto.Stream_Store, entry: string) {
	// C0.6: Opening the same Inbox request in Classic cancels its pending delayed decline before switching.
	if sh.decline.state == .Pending {
		req_id := proto.extract_inbox_request_id(entry)
		if len(req_id) > 0 && req_id == sh.decline.item_id {
			shell_undo_inbox_decline(sh)
		}
	}
	if len(entry) > 0 {
		next_kind := proto.classify_route(entry)
		if proto.routes_same_target(store.route, entry) && store.route_kind == next_kind {
			// Still emit `navigate` before `toggle` so Classic WebView lands on `entry` deterministically.
			proto.store_record_pending_navigate(store, entry)
			emit_page_msg(sh, proto.build_page_navigate(entry))
		} else {
			navigate_to_route(sh, store, entry)
		}
	}
	emit_page_msg(sh, proto.build_page_toggle())
}

navigate_to_coding :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if len(store.active_session_id) > 0 {
		navigate_to_route(sh, store, proto.route_session(store.active_session_id))
		return
	}
	for row in store.sessions {
		if !row.archived && len(row.id) > 0 {
			select_session_by_id(sh, store, row.id)
			return
		}
	}
	navigate_to_route(sh, store, "/")
}

@(private)
open_session_settings_for_id :: proc(sh: ^Shell, store: ^proto.Stream_Store, session_id: string) {
	if len(session_id) == 0 do return
	same_session := store.active_session_id == session_id
	target := proto.route_session_settings(session_id)
	navigate_to_route(sh, store, target)
	proto.store_set_active_session(store, session_id)
	if same_session && proto.store_topic_status(store, .Transcript_Entries) == .Failed {
		shell_request_topic_retry(sh, .Transcript_Entries)
	}
	shell_on_route_or_session_changed(sh, store)
	panes_open_tab(&sh.panes, .Session_Settings)
	shell_sync_composer_visibility(sh, store)
}

navigate_to_settings :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ws := store.root_workspace
	target := proto.route_settings(ws)
	if len(target) == 0 {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return
	}
	sh.modal_open_time_s = now_s
	navigate_to_route(sh, store, target)
}

close_settings :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	route, _ := proto.overlay_page_route(store, context.temp_allocator)
	// Cloned: the store frees the recorded origin while the route changes.
	navigate_to_route(sh, store, strings.clone(route, context.temp_allocator))
}

open_account_modal :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	sh.modal_open_time_s = now_s
	base := store.route
	if len(base) == 0 {
		base = len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : "/"
	}
	target := proto.route_with_account_modal(base)
	navigate_to_route(sh, store, target)
}

close_account_modal :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	cleaned := proto.route_without_account_modal(store.route)
	if len(cleaned) > 0 && cleaned != store.route && !strings.contains(cleaned, "~account") {
		navigate_to_route(sh, store, cleaned)
		return
	}
	if len(store.active_session_id) > 0 {
		navigate_to_route(sh, store, proto.route_session(store.active_session_id))
		return
	}
	navigate_to_route(sh, store, proto.route_home())
}

// Shared write-call gate (C0.2): never dispatches or records `pending_calls` while disconnected.
shell_send_write_call :: proc(sh: ^Shell, store: ^proto.Stream_Store, call: Write_Call) -> bool {
	if !store.connected || !store.hello_valid {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return false
	}
	switch call.kind {
	case .Transcript_Send:
		emit_transport_msg(sh, proto.build_call_transcript_send(store, call.session_id, call.text, call.mode, call.send_seq, call.mentions))
	case .Transcript_Stop:
		emit_transport_msg(sh, proto.build_call_transcript_stop(store, call.session_id))
	case .Transcript_Withdraw:
		emit_transport_msg(sh, proto.build_call_transcript_withdraw(store, call.session_id, call.item))
	case .Sessions_Create:
		emit_transport_msg(sh, proto.build_call_sessions_create(store, call.project_id, call.title, call.text, call.send_seq))
	case .Sessions_Pin:
		emit_transport_msg(sh, proto.build_call_sessions_pin(store, call.session_id, call.flag))
	case .Sessions_Archive:
		emit_transport_msg(sh, proto.build_call_sessions_archive(store, call.session_id, call.flag))
	case .Session_Set_Model:
		emit_transport_msg(sh, proto.build_call_session_set_model(store, call.session_id, call.provider, call.model, call.thinking))
		cid := proto.last_pending_call_id(store)
		if len(cid) > 0 && len(call.session_id) > 0 {
			sh.model_switch_calls[strings.clone(cid)] = strings.clone(call.session_id)
			shell_sync_palette_pending(sh, store, rebuild_if_open = true)
		}
	case .Session_Compact:
		emit_transport_msg(sh, proto.build_call_session_compact(store, call.session_id, call.instructions))
		cid := proto.last_pending_call_id(store)
		if len(cid) > 0 && len(call.session_id) > 0 {
			sh.compact_calls[strings.clone(cid)] = strings.clone(call.session_id)
		}
	case .Sessions_Rename:
		emit_transport_msg(sh, proto.build_call_sessions_rename(store, call.session_id, call.title))
	}
	return true
}

// Opens the `~new/<workspace>` page carrying the active session's project_id (or root workspace when none).
open_new_session_page :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	proj_id := ""
	if len(store.active_session_id) > 0 {
		for row in store.sessions {
			if row.id == store.active_session_id {
				proj_id = row.project_id
				break
			}
		}
	}
	target := proto.route_new_session(store.root_workspace, proj_id)
	if len(target) == 0 {
		shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), 0)
		sh.effects.dirty = true
		return
	}
	navigate_to_route(sh, store, target)
}

send_mode_label :: proc(sh: ^Shell, mode: proto.Send_Mode) -> string {
	switch mode {
	case .Steer:     return shell_tr(sh, .Composer_Mode_Steer)
	case .Follow_Up: return shell_tr(sh, .Composer_Mode_Follow_Up)
	case .Chat:      return shell_tr(sh, .Composer_Mode_Chat)
	}
	return shell_tr(sh, .Composer_Mode_Steer)
}

current_start_project_id :: proc(store: ^proto.Stream_Store) -> string {
	page_route, _ := proto.overlay_page_route(store, context.temp_allocator)
	return proto.extract_new_session_project_id(page_route, store.root_workspace)
}

find_project_name :: proc(store: ^proto.Stream_Store, project_id: string) -> string {
	if len(project_id) == 0 do return ""
	for p in store.projects {
		if p.id == project_id {
			return len(p.name) > 0 ? p.name : p.id
		}
	}
	return project_id
}

submit_composer :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, use_mode_override: bool = false, mode_override: proto.Send_Mode = .Steer) {
	if shell_is_composer_composing(sh, store) do return
	shell_sync_composer_draft(sh, store)
	txt := strings.trim_space(ime.text_buffer_string(&sh.composer))
	if len(txt) == 0 do return
	owned := strings.clone(txt, context.temp_allocator)

	is_session_send := false
	session_id := ""
	proj_id := ""

	if store.route_kind == .Coding_Session {
		rt := proto.resolve_coding_route_target(store)
		switch rt.kind {
		case .Session:
			is_session_send = true
			session_id = rt.id
		case .Project_Workspace:
			is_session_send = false
			proj_id = rt.id
		case .Root_New_Session:
			is_session_send = false
			proj_id = ""
		case .Unresolved_Id:
			// Cannot confirm whether route ID is a session or project until sessions.list is ready: keep draft, do not send.
			if !store.connected || !store.hello_valid {
				shell_show_toast(sh, shell_tr(sh, .Status_Not_Connected), now_s)
			} else if proto.store_topic_status(store, .Sessions_List) == .Failed {
				shell_show_toast(sh, shell_tr(sh, .Rail_Load_Failed), now_s)
			} else {
				shell_show_toast(sh, shell_tr(sh, .Status_Sessions_Loading), now_s)
			}
			sh.effects.dirty = true
			return
		case .None:
			return
		}
	} else if store.route_kind == .Start_Project {
		is_session_send = false
		proj_id = current_start_project_id(store)
	} else {
		return
	}

	target_key := draft_key_for_target(!is_session_send, is_session_send ? session_id : proj_id, context.temp_allocator)

	send_seq: u64 = 0
	if store.connected && store.hello_valid && len(target_key) > 0 {
		d := draft_get_or_create(sh, target_key)
		d.next_send_seq += 1
		send_seq = d.next_send_seq
	}

	sent: bool
	if is_session_send {
		eff_mode := use_mode_override ? mode_override : sh.send_mode
		// S6-C C5: Compute sent mentions from the exact same `mention_find_matches` used for highlighting,
		// with UTF-16 offsets against the trimmed sent text.
		send_mentions: []proto.Send_Mention = nil
		if sm := shell_get_session_mentions(sh, session_id); sm != nil && len(sm.items) > 0 {
			matched := make([dynamic]Mention_Match, 0, 8, context.temp_allocator)
			mention_find_matches(owned, sm.items[:], &matched)
			if len(matched) > 0 {
				out_m := make([dynamic]proto.Send_Mention, 0, len(matched), context.temp_allocator)
				for m in matched {
					it := sm.items[m.item_idx]
					append(&out_m, proto.Send_Mention{
						at      = mention_utf16_offset(owned, m.byte_start),
						label   = it.label,
						machine = it.machine,
						path    = it.path,
					})
				}
				send_mentions = out_m[:]
			}
		}
		sent = shell_send_write_call(sh, store, Write_Call{
			kind       = .Transcript_Send,
			session_id = session_id,
			text       = owned,
			mode       = eff_mode,
			send_seq   = send_seq,
			mentions   = send_mentions,
		})
	} else {
		sent = shell_send_write_call(sh, store, Write_Call{
			kind       = .Sessions_Create,
			project_id = proj_id,
			text       = owned,
			send_seq   = send_seq,
		})
		if sent {
			shell_show_toast(sh, shell_tr(sh, .Start_Creating_Session), now_s)
		}
	}
	if sent {
		if sh.mention_popup.open {
			mention_popup_close(&sh.mention_popup, dismiss_trigger = false)
		}
		sh.mention_popup.has_dismissed_trigger = false
		ime.text_buffer_clear(&sh.composer)
		if shell_active_text_target(sh, store) == .Composer {
			shell_cancel_ime_composition(sh)
		}
		sh.composer_editor.scroll_y = 0
		sh.composer_editor.restore_scroll_y = true
		sh.composer_editor.affinity = .Downstream
		sh.composer_editor.has_goal_x = false
		sh.composer_editor.scroll_sync_valid = false
		if len(target_key) > 0 {
			if d, ok := &sh.drafts[target_key]; ok {
				if len(d.text) > 0 {
					delete(d.text)
					d.text = ""
				}
				d.cursor = 0
				d.anchor = 0
				d.scroll_y = 0
				ime.undo_history_clear(&d.history)
				draft_clear_restored(d)
			}
		}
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
	shell_show_toast(sh, shell_tr_fmt(sh, .Status_Backdrop_Changed, {{key = "name", value = proto.backdrop_to_string(sh.backdrop)}}), now_s)
}

emit_page_msg :: proc(sh: ^Shell, json_msg: string) {
	append(&sh.effects.page_messages, json_msg)
}

emit_transport_msg :: proc(sh: ^Shell, json_msg: string) {
	append(&sh.effects.transport_messages, json_msg)
}

@(private)
get_active_session_title :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> string {
	for row in store.sessions {
		if row.id == store.active_session_id {
			return session_display_title(row, &sh.i18n)
		}
	}
	return ""
}
