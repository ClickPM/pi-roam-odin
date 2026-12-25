package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import proto "../proto"

// Board 1: Changes Pane (S7-B B8–B14)
// - Data plane: `git.status` (§2.8: auto/uncommitted/branch, commit, machine/root/range, commits, previous)
//   + on-demand `git.patch` (150ms dwell near viewport via host wakeup timer, max 4 concurrent, priority queue).
// - Per-file sections with collapsible & "Viewed" state, sticky section headers (single a11y/clickable instance),
//   2000-line auto-collapse, 256 KB large-diff gate, rename/binary/mode-only/cut notes, and same-frame scroll
//   anchoring & clamping.
// - Uncommitted scope (<=100 files): flat file list above diffs in one scroller (`ChangesPane` board).
// - Branch scope (and >100 uncommitted files): 212dp left navigator with commits + folded file tree (`CodingBranch`).

CHANGES_PATCH_CONCURRENCY_MAX :: 4
CHANGES_DWELL_S               :: f64(0.150)
CHANGES_MANY_FILES_LIMIT      :: 100
CHANGES_MANY_LINES_LIMIT      :: 2000
CHANGES_LARGE_PATCH_BYTES     :: 256 * 1024
CHANGES_FOLDED_COMMITS        :: 5

CHANGES_NAV_WIDTH_DP          :: f32(212.0)
CHANGES_NARROW_PANE_W_DP      :: f32(560.0)
CHANGES_NARROW_BAR_H_DP       :: f32(32.0)
CHANGES_SECTION_HEADER_H_DP   :: f32(32.0)
CHANGES_HUNK_ROW_H_DP         :: f32(22.0)
CHANGES_CODE_ROW_H_DP         :: f32(20.0)
CHANGES_SUMMARY_ROW_H_DP      :: f32(26.0)
CHANGES_TREE_FOLDER_H_DP      :: f32(24.0)
CHANGES_TREE_FILE_H_DP        :: f32(26.0)
CHANGES_GUTTER_OLD_W_DP       :: f32(38.0)
CHANGES_GUTTER_NEW_W_DP       :: f32(38.0)
CHANGES_GUTTER_SIGN_W_DP      :: f32(14.0)
CHANGES_GUTTER_TOTAL_W_DP     :: CHANGES_GUTTER_OLD_W_DP + CHANGES_GUTTER_NEW_W_DP + CHANGES_GUTTER_SIGN_W_DP

Changes_Diff_Layout :: enum u8 {
	Unified = 0,
	Split,
}

Patch_Load_Status :: enum u8 {
	Idle = 0,
	Queued,
	Loading,
	Ready,
	Failed,
}

Patch_Entry :: struct {
	status:          Patch_Load_Status,
	has_loaded:      bool,
	parsed:          proto.Parsed_Patch,
	cut:             bool,
	error_msg:       string, // owned
	raw_hash:        u64,
	raw_len:         int,
	content_rev:     u64, // increments ONLY when raw text or cut actually changes

	loaded_read_seq: u64,
	want_read_seq:   u64,
	req_read_seq:    u64, // read_seq when `latest_call_id` was dispatched
	latest_call_id:  string, // owned
	req_session:     string, // owned
	req_machine:     string, // owned
	req_root:        string, // owned
	req_from:        string, // owned
	req_to:          string, // owned
	req_path:        string, // owned

	near_since_s:     f64,  // valid when `has_near_since` is true
	has_near_since:   bool,
	near_in_viewport: bool, // S7-C C10: intersecting viewport always sorts ahead of offscreen
	near_dist:        f32,  // distance from viewport (smaller = higher priority)
	near_now:         bool,
}

Section_Visual_Row_Kind :: enum u8 {
	Hunk = 0,
	Line,
}

Section_Visual_Row :: struct {
	kind:            Section_Visual_Row_Kind,
	patch_row_idx:   u32,  // Unified: row index; Split: left row index (or hunk row index)
	seg_start:       u32,  // Unified / Split-left byte offset within the line's text
	seg_end:         u32,
	is_first:        bool,
	is_last:         bool,
	// S7-C C13: Split layout fields (ignored when `Section_Wrap_Cache.layout == .Unified`)
	has_left:        bool,
	left_has_seg:    bool,
	has_right:       bool,
	right_has_seg:   bool,
	right_row_idx:   u32,
	right_seg_start: u32,
	right_seg_end:   u32,
	right_is_first:  bool,
	right_is_last:   bool,
}

Section_Wrap_Cache :: struct {
	valid:       bool,
	layout:      Changes_Diff_Layout, // S7-C C13: cache key includes layout
	content_rev: u64,
	avail_w:     f32,
	num_col_w:   f32, // S7-C C10: per-file line number column width (>= 38dp)
	font_size:   f32,
	dpi_scale:   f32,
	rows:        [dynamic]Section_Visual_Row,
	y_offsets:   [dynamic]f32, // len == len(rows) + 1
	wrap_count:  u64,
}

Changes_Tree_Row_Kind :: enum u8 {
	Folder = 0,
	New_Folder,
	File,
}

Changes_Tree_Row :: struct {
	kind:       Changes_Tree_Row_Kind,
	depth:      int,
	name:       string, // owned (folded name for folders, filename for files)
	path:       string, // owned (full repo path)
	file_count: int,    // for New_Folder / Folder
	file_idx:   int,    // index into store.git_changed_files for .File (-1 otherwise)
	is_open:    bool,   // for .Folder
}

Section_Metric :: struct {
	file_idx:      int,
	open:          bool,
	is_viewed:     bool,
	y0:            f32,
	y1:            f32,
	header_h:      f32,
	renamed_h:     f32,
	body_y0:       f32,
	rows_y0:       f32,
	rows_h:        f32,
	cut_h:         f32,
	num_col_w:     f32,
	show_rows:     bool,
	show_large:    bool,
	show_binary:   bool,
	show_no_text:  bool,
	show_loading:  bool,
	show_failed:   bool,
	large_kb:      int,
}

Diff_Anchor_Row_Kind :: enum u8 {
	None = 0,
	Summary_Row,
	Section_Header,
	Hunk,
	Line,
}

Changes_Scroll_Anchor :: struct {
	valid:          bool,
	path:           string, // owned
	row_kind:       Diff_Anchor_Row_Kind,
	abs_y0:         f32,                 // absolute Y in diff_scroll content when captured
	row_y0_in_sec:  f32,                 // offset inside section rows_y0 for O(1) fast path
	content_rev:    u64,                 // fast-path stamp (rev when abs_y0 / row_y0_in_sec were captured)
	wrap_w:         f32,                 // fast-path stamp
	layout:         Changes_Diff_Layout, // fast-path stamp (C13 layout switch)
	patch_row_idx:  u32,                 // original row index when captured
	mapped_rev:     u64,                 // `pe.content_rev` that `mapped_row_idx` corresponds to
	mapped_row_idx: int,                 // row index mapped across patch updates before next render
}

Changes_Path_Draw_Data :: struct {
	dir_part:       string, // frame-arena string (includes trailing '/')
	name_part:      string, // frame-arena string
	dir_color:      Color,
	name_color:     Color,
	font:           UI_Font_Spec,
	underline_name: bool,
}

Changes_State :: struct {
	session_id:            string, // owned

	// Per-session remembered UI state (persists across scope switches, cleared on session switch)
	viewed:                map[string]bool,
	opened:                map[string]bool,
	large_shown:           map[string]bool,
	folders_closed:        map[string]bool,
	commits_unfolded:      bool,

	// Current scope/read state
	last_read_seq:         u64,
	range_key:             string, // owned (session + machine + root + actual_scope + actual_commit)
	nav_scope_key:         string, // owned (session + machine + root + actual_scope — excludes commit for C15)
	many_files_picked:     string, // owned
	last_picked_file:      string, // owned (C15 narrow bar current file label)
	narrow_nav_has_choice: bool,   // C15: true after manual toggle or file pick in current scope
	narrow_nav_open:       bool,   // C15: explicit narrow navigator state when `narrow_nav_has_choice`

	// On-demand patch cache & scheduler
	patches:               map[string]Patch_Entry,
	section_wraps:         map[string]Section_Wrap_Cache,
	total_wrap_count:      u64,
	dwell_deadline_s:      f64, // cached earliest 150ms dwell deadline (0 = none)

	// Jump hold (clicking a file in summary list / tree keeps it at top until user scrolls/presses)
	jump_active:           bool,
	jump_target_path:      string, // owned

	// Unified same-frame scroll positioning (C3 sticky collapse pin + C4/D1 top-row anchor + D5 disappeared file)
	pin_section_path:            string, // owned (one-shot pin to section top on sticky collapse)
	sticky_section_path:         string, // owned (section currently pinned sticky on last frame)
	last_sticky_header_rect:     Rect,   // C10/D2: blocks starting diff text selection under sticky header (empty when not drawn)
	anchor:                      Changes_Scroll_Anchor,
	last_diff_scroll_key:        UI_Key,
	last_diff_scroll_rect:       Rect,   // D2: empty when diff_scroll is not drawn on the frame
	sticky_header_box:           ^UI_Box, // frame-only pointer synced to last_sticky_header_rect after ui_layout
	diff_scroll_box:             ^UI_Box, // frame-only pointer synced after ui_layout
	nav_scroll_box:              ^UI_Box, // frame-only pointer synced after ui_layout

	// D3: Saved scroll positions restored on first frame when scroller reappears (bound to range_key/picked)
	saved_diff_scroll_y:         f32,
	has_saved_diff_scroll:       bool,
	saved_diff_scroll_range_key: string, // owned
	saved_diff_scroll_picked:    string, // owned
	saved_nav_scroll_y:          f32,
	has_saved_nav_scroll:        bool,
	saved_nav_scroll_range_key:  string, // owned

	// D5: Ordered list of displayed file paths from the last rendered frame (updated only when list changes)
	displayed_paths:             [dynamic]string, // owned strings
	displayed_paths_read_seq:    u64,
	displayed_paths_single:      bool,

	// E1: Ordered list of summary-list row paths (files, then new folders) from last rendered frame
	// (updated only when list changes; 0 work on normal scroll frames).
	summary_paths:               [dynamic]string, // owned strings
	summary_paths_read_seq:      u64,

	// Cached folded file tree for Branch / >100 files navigator
	tree_version:          u64,
	tree_valid:            bool,
	tree_read_seq:         u64,
	tree_cached_ver:       u64,
	tree_rows:             [dynamic]Changes_Tree_Row,
	tree_y_offsets:        [dynamic]f32, // len == len(tree_rows) + 1
}

@(private)
changes_set_owned_str :: proc(dst: ^string, src: string) {
	if len(dst^) > 0 {
		delete(dst^)
		dst^ = ""
	}
	if len(src) > 0 {
		dst^ = strings.clone(src)
	}
}

@(private)
patch_entry_destroy :: proc(pe: ^Patch_Entry) {
	proto.parsed_patch_destroy(&pe.parsed)
	if len(pe.error_msg) > 0 do delete(pe.error_msg)
	if len(pe.latest_call_id) > 0 do delete(pe.latest_call_id)
	if len(pe.req_session) > 0 do delete(pe.req_session)
	if len(pe.req_machine) > 0 do delete(pe.req_machine)
	if len(pe.req_root) > 0 do delete(pe.req_root)
	if len(pe.req_from) > 0 do delete(pe.req_from)
	if len(pe.req_to) > 0 do delete(pe.req_to)
	if len(pe.req_path) > 0 do delete(pe.req_path)
	pe^ = {}
}

@(private)
section_wrap_cache_destroy :: proc(wc: ^Section_Wrap_Cache) {
	delete(wc.rows)
	delete(wc.y_offsets)
	wc^ = {}
}

@(private)
changes_free_patches :: proc(ch: ^Changes_State) {
	for k, &pe in ch.patches {
		patch_entry_destroy(&pe)
		delete(k)
	}
	clear(&ch.patches)
	for k, &wc in ch.section_wraps {
		section_wrap_cache_destroy(&wc)
		delete(k)
	}
	clear(&ch.section_wraps)
}

@(private)
changes_free_tree_rows :: proc(ch: ^Changes_State) {
	for &r in ch.tree_rows {
		if len(r.name) > 0 do delete(r.name)
		if len(r.path) > 0 do delete(r.path)
	}
	clear(&ch.tree_rows)
	clear(&ch.tree_y_offsets)
	ch.tree_valid = false
}

changes_clear_jump :: proc(ch: ^Changes_State) {
	ch.jump_active = false
	changes_set_owned_str(&ch.jump_target_path, "")
}

changes_clear_anchor :: proc(ch: ^Changes_State) {
	if len(ch.anchor.path) > 0 {
		delete(ch.anchor.path)
	}
	ch.anchor = {}
}

@(private)
changes_clear_saved_scrolls :: proc(ch: ^Changes_State) {
	ch.saved_diff_scroll_y = 0
	ch.has_saved_diff_scroll = false
	changes_set_owned_str(&ch.saved_diff_scroll_range_key, "")
	changes_set_owned_str(&ch.saved_diff_scroll_picked, "")
	ch.saved_nav_scroll_y = 0
	ch.has_saved_nav_scroll = false
	changes_set_owned_str(&ch.saved_nav_scroll_range_key, "")
}

@(private)
changes_clear_displayed_paths :: proc(ch: ^Changes_State) {
	for p in ch.displayed_paths {
		if len(p) > 0 do delete(p)
	}
	clear(&ch.displayed_paths)
	ch.displayed_paths_read_seq = 0
	ch.displayed_paths_single = false
}

@(private)
changes_clear_summary_paths :: proc(ch: ^Changes_State) {
	for p in ch.summary_paths {
		if len(p) > 0 do delete(p)
	}
	clear(&ch.summary_paths)
	ch.summary_paths_read_seq = 0
}

changes_clear_session :: proc(ch: ^Changes_State) {
	changes_set_owned_str(&ch.session_id, "")
	for k in ch.viewed do delete(k)
	clear(&ch.viewed)
	for k in ch.opened do delete(k)
	clear(&ch.opened)
	for k in ch.large_shown do delete(k)
	clear(&ch.large_shown)
	for k in ch.folders_closed do delete(k)
	clear(&ch.folders_closed)
	ch.commits_unfolded = false
	ch.last_read_seq = 0
	changes_set_owned_str(&ch.range_key, "")
	changes_set_owned_str(&ch.nav_scope_key, "")
	changes_set_owned_str(&ch.many_files_picked, "")
	changes_set_owned_str(&ch.last_picked_file, "")
	ch.narrow_nav_has_choice = false
	ch.narrow_nav_open = false
	changes_free_patches(ch)
	ch.dwell_deadline_s = 0
	changes_clear_jump(ch)
	changes_clear_anchor(ch)
	changes_clear_saved_scrolls(ch)
	changes_clear_displayed_paths(ch)
	changes_clear_summary_paths(ch)
	changes_set_owned_str(&ch.pin_section_path, "")
	changes_set_owned_str(&ch.sticky_section_path, "")
	ch.last_sticky_header_rect = {}
	ch.last_diff_scroll_key = {}
	ch.last_diff_scroll_rect = {}
	ch.sticky_header_box = nil
	ch.diff_scroll_box = nil
	ch.nav_scroll_box = nil
	changes_free_tree_rows(ch)
	ch.tree_version += 1
}

changes_destroy :: proc(ch: ^Changes_State) {
	changes_clear_session(ch)
	delete(ch.viewed)
	delete(ch.opened)
	delete(ch.large_shown)
	delete(ch.folders_closed)
	delete(ch.patches)
	delete(ch.section_wraps)
	delete(ch.tree_rows)
	delete(ch.tree_y_offsets)
	delete(ch.displayed_paths)
	delete(ch.summary_paths)
	ch^ = {}
}

changes_total_file_count :: proc(store: ^proto.Stream_Store) -> int {
	if store == nil do return 0
	total := len(store.git_changed_files)
	for fl in store.git_changed_folders {
		total += fl.files
	}
	return total
}

changes_actual_scope :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> proto.Git_Scope {
	if store != nil && store.git_has_actual_scope && store.git_actual_scope != .Auto {
		return store.git_actual_scope
	}
	if sh != nil && sh.git_scope == .Branch {
		return .Branch
	}
	return .Uncommitted
}

changes_section_is_viewed :: proc(ch: ^Changes_State, path: string) -> bool {
	return ch.viewed[path]
}

changes_section_is_open :: proc(ch: ^Changes_State, cf: proto.Git_Changed_File, single_mode: bool) -> bool {
	if ch.viewed[cf.path] do return false
	if v, ok := ch.opened[cf.path]; ok {
		return v
	}
	if single_mode do return true
	return cf.additions + cf.deletions <= CHANGES_MANY_LINES_LIMIT
}

changes_set_viewed :: proc(sh: ^Shell, path: string, viewed: bool) {
	ch := &sh.changes
	if len(path) == 0 do return
	if viewed {
		if _, ok := ch.viewed[path]; !ok {
			ch.viewed[strings.clone(path)] = true
		} else {
			ch.viewed[path] = true
		}
		// S7-C C3: Collapsing a section whose top is already scrolled past the viewport pins its
		// collapsed header to the top of the viewport so the next file follows immediately below.
		if len(ch.sticky_section_path) > 0 && ch.sticky_section_path == path {
			changes_set_owned_str(&ch.pin_section_path, path)
			changes_clear_jump(ch)
		}
		// Collapsing/viewing a section cancels any queued (unsent) patch load and resets dwell.
		if pe, has_pe := &ch.patches[path]; has_pe {
			pe.near_now = false
			pe.has_near_since = false
			pe.near_since_s = 0
			if pe.status == .Queued {
				pe.status = pe.has_loaded ? .Ready : .Idle
			}
		}
	} else {
		if old_k, _ := delete_key(&ch.viewed, path); len(old_k) > 0 {
			delete(old_k)
		}
		// Un-viewing also ensures the section re-opens if it wasn't explicitly collapsed.
		if _, ok := ch.opened[path]; !ok {
			ch.opened[strings.clone(path)] = true
		} else {
			ch.opened[path] = true
		}
	}
	sh.effects.dirty = true
}

changes_set_opened :: proc(sh: ^Shell, path: string, open: bool) {
	ch := &sh.changes
	if len(path) == 0 do return
	if _, ok := ch.opened[path]; !ok {
		ch.opened[strings.clone(path)] = open
	} else {
		ch.opened[path] = open
	}
	if !open {
		// S7-C C3: Collapsing from sticky header pins its collapsed header at the viewport top.
		if len(ch.sticky_section_path) > 0 && ch.sticky_section_path == path {
			changes_set_owned_str(&ch.pin_section_path, path)
			changes_clear_jump(ch)
		}
		if pe, has_pe := &ch.patches[path]; has_pe {
			pe.near_now = false
			pe.has_near_since = false
			pe.near_since_s = 0
			if pe.status == .Queued {
				pe.status = pe.has_loaded ? .Ready : .Idle
			}
		}
	}
	sh.effects.dirty = true
}

changes_toggle_section_open :: proc(sh: ^Shell, cf: proto.Git_Changed_File, single_mode: bool) {
	if changes_section_is_viewed(&sh.changes, cf.path) {
		changes_set_viewed(sh, cf.path, false)
	} else {
		cur := changes_section_is_open(&sh.changes, cf, single_mode)
		changes_set_opened(sh, cf.path, !cur)
	}
}

changes_jump_to_file :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) {
	ch := &sh.changes
	if len(path) == 0 do return
	many := store != nil && len(store.git_changed_files) > CHANGES_MANY_FILES_LIMIT
	// S7-C C15: Picking a file remembers it for the narrow bar and collapses the narrow navigator.
	changes_set_owned_str(&ch.last_picked_file, path)
	ch.narrow_nav_has_choice = true
	ch.narrow_nav_open = false
	// B12: Expand collapsed section; keep "Viewed" state untouched!
	if !ch.viewed[path] {
		changes_set_opened(sh, path, true)
	}
	if many {
		changes_set_owned_str(&ch.many_files_picked, path)
		changes_clear_jump(ch)
		changes_clear_anchor(ch)
		ch.saved_diff_scroll_y = 0
		ch.has_saved_diff_scroll = false
		changes_set_owned_str(&ch.saved_diff_scroll_picked, "")
		if ch.last_diff_scroll_key.u64 != 0 {
			if sb, ok := sh.ui.box_cache[ch.last_diff_scroll_key]; ok && sb != nil {
				sb.scroll.y = 0
				sb.scroll_target.y = 0
			}
		}
	} else {
		ch.jump_active = true
		changes_set_owned_str(&ch.jump_target_path, path)
	}
	sh.effects.dirty = true
}

// S7-C C16: Open a changed file from its diff section header in the Files pane.
// Uses `proto.path_appended(git_root, rel_path)`, leaves `files_browse_path` untouched,
// and still opens deleted files so Files pane shows the real read failure.
changes_open_file_in_files_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, rel_path: string, pane_idx: int) -> bool {
	if sh == nil || store == nil || len(store.git_root) == 0 || len(rel_path) == 0 do return false
	full_path, ok := proto.path_appended(store.git_root, rel_path, context.temp_allocator)
	if !ok || len(full_path) == 0 do return false
	shell_set_selected_file_name(sh, proto.path_last_name(full_path))
	panes_open_tab(&sh.panes, .Files, pane_idx)
	_ = shell_request_file_read(sh, store, full_path)
	shell_sync_composer_visibility(sh, store)
	sh.effects.dirty = true
	return true
}

@(private)
changes_compute_nav_scope_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, allocator := context.temp_allocator) -> string {
	if store == nil || store.git_status_state != .Normal || !store.git_has_range {
		return ""
	}
	eff_scope := changes_actual_scope(sh, store)
	return fmt.aprintf(
		"%s\x1f%s\x1f%s\x1f%d",
		store.git_status_session,
		store.git_machine,
		store.git_root,
		int(eff_scope),
		allocator = allocator,
	)
}

// S7-C C2: Scope identity (session, machine, root, effective scope, actual commit) is separated from
// range endpoints (`from`/`to`) so a branch refresh whose endpoint moves (`c5 -> working`) is treated
// as a same-scope refresh and preserves diffs, scroll position, large_shown, selection, etc.
@(private)
changes_compute_range_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, allocator := context.temp_allocator) -> string {
	if store == nil || store.git_status_state != .Normal || !store.git_has_range {
		return ""
	}
	eff_scope := changes_actual_scope(sh, store)
	return fmt.aprintf(
		"%s\x1f%s\x1f%s\x1f%d\x1f%s",
		store.git_status_session,
		store.git_machine,
		store.git_root,
		int(eff_scope),
		store.git_actual_commit,
		allocator = allocator,
	)
}

@(private)
changes_in_flight_count :: proc(ch: ^Changes_State) -> int {
	n := 0
	for _, pe in ch.patches {
		if pe.status == .Loading && len(pe.latest_call_id) > 0 {
			n += 1
		}
	}
	return n
}

@(private)
changes_find_file :: proc(store: ^proto.Stream_Store, path: string) -> (cf: proto.Git_Changed_File, ok: bool) {
	if store == nil do return {}, false
	for f in store.git_changed_files {
		if f.path == path do return f, true
	}
	return {}, false
}

@(private)
changes_dispatch_queued_patches :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> int {
	if sh == nil || store == nil || !store.connected || !store.hello_valid do return 0
	if store.git_status_state != .Normal || !store.git_has_range do return 0
	if len(store.active_session_id) == 0 || len(store.git_machine) == 0 || len(store.git_root) == 0 do return 0
	ch := &sh.changes
	if len(ch.range_key) == 0 do return 0

	in_flight := changes_in_flight_count(ch)
	if in_flight >= CHANGES_PATCH_CONCURRENCY_MAX do return 0

	Candidate :: struct {
		path:        string,
		in_viewport: bool,
		dist:        f32,
	}
	cands := make([dynamic]Candidate, 0, 16, context.temp_allocator)
	for k, &pe in ch.patches {
		if pe.status != .Queued do continue
		if !pe.near_now {
			pe.status = pe.has_loaded ? .Ready : .Idle
			pe.has_near_since = false
			pe.near_since_s = 0
			continue
		}
		append(&cands, Candidate{path = k, in_viewport = pe.near_in_viewport, dist = pe.near_dist})
	}
	if len(cands) == 0 do return 0

	// S7-C C10: Any section intersecting the viewport ALWAYS sorts strictly ahead of offscreen sections;
	// within each bucket sort by edge distance, with deterministic tiebreak by path.
	slice.sort_by(cands[:], proc(a, b: Candidate) -> bool {
		if a.in_viewport != b.in_viewport do return a.in_viewport
		if abs(a.dist - b.dist) > 0.5 do return a.dist < b.dist
		return a.path < b.path
	})

	sent := 0
	for cand in cands {
		if in_flight >= CHANGES_PATCH_CONCURRENCY_MAX do break
		cf, found := changes_find_file(store, cand.path)
		if !found || cf.binary do continue
		pe, has_pe := &ch.patches[cand.path]
		if !has_pe || pe.status != .Queued do continue

		frame := proto.build_call_git_patch(
			store,
			store.active_session_id,
			store.git_machine,
			store.git_root,
			store.git_range_from,
			store.git_range_to,
			cf.path,
			cf.previous,
		)
		cid := proto.last_pending_call_id(store)
		pe.status = .Loading
		pe.req_read_seq = store.git_read_seq
		changes_set_owned_str(&pe.latest_call_id, cid)
		changes_set_owned_str(&pe.req_session, store.active_session_id)
		changes_set_owned_str(&pe.req_machine, store.git_machine)
		changes_set_owned_str(&pe.req_root, store.git_root)
		changes_set_owned_str(&pe.req_from, store.git_range_from)
		changes_set_owned_str(&pe.req_to, store.git_range_to)
		changes_set_owned_str(&pe.req_path, cf.path)
		changes_set_owned_str(&pe.error_msg, "")
		emit_transport_msg(sh, frame)
		in_flight += 1
		sent += 1
	}
	return sent
}

// Earliest 150ms dwell wakeup deadline across open near sections that still need a patch request.
// Returns 0 when nothing is waiting to dwell or when offline / no range (zero idle wakeup spam!).
changes_next_dwell_deadline :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> f64 {
	if sh == nil || store == nil || !store.connected || !store.hello_valid do return 0
	if store.git_status_state != .Normal || !store.git_has_range do return 0
	ch := &sh.changes
	if len(ch.range_key) == 0 do return 0

	best: f64 = 0
	for _, pe in ch.patches {
		if !pe.near_now || !pe.has_near_since do continue
		if pe.status == .Loading || pe.status == .Queued || pe.status == .Failed do continue
		needs := !pe.has_loaded || pe.loaded_read_seq < store.git_read_seq
		if !needs do continue
		dl := pe.near_since_s + CHANGES_DWELL_S
		if best <= 0 || dl < best {
			best = dl
		}
	}
	return best
}

changes_refresh_dwell_deadline :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh == nil do return
	sh.changes.dwell_deadline_s = changes_next_dwell_deadline(sh, store)
}

// Called on host wakeup when only a Changes dwell timer is due; promotes eligible sections and
// dispatches up to 4 concurrent `git.patch` requests WITHOUT forcing a redundant visual frame.
changes_tick_dwell_wakeup :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) -> (sent_count: int) {
	if sh == nil || store == nil || !store.connected || !store.hello_valid {
		if sh != nil do sh.changes.dwell_deadline_s = 0
		return 0
	}
	if store.git_status_state != .Normal || !store.git_has_range {
		sh.changes.dwell_deadline_s = 0
		return 0
	}
	ch := &sh.changes
	if len(ch.range_key) == 0 {
		ch.dwell_deadline_s = 0
		return 0
	}

	for _, &pe in ch.patches {
		if !pe.near_now || !pe.has_near_since do continue
		if pe.status == .Loading || pe.status == .Queued || pe.status == .Failed do continue
		needs := !pe.has_loaded || pe.loaded_read_seq < store.git_read_seq
		if !needs do continue
		if now_s + 1e-4 >= pe.near_since_s + CHANGES_DWELL_S {
			pe.status = .Queued
			pe.want_read_seq = store.git_read_seq
		}
	}
	sent := changes_dispatch_queued_patches(sh, store)
	changes_refresh_dwell_deadline(sh, store)
	return sent
}

// Keyboard scroll handling for the Changes diff scroller: scrolls AND immediately cancels jump hold (B12).
// S7-C C8: Only handled when the active pane group's active tab is `.Changes`.
changes_handle_scroll_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, key_id: Key_Id) -> bool {
	if sh == nil || store == nil || store.route_kind != .Coding_Session do return false
	vp := panes_visible(&sh.panes, sh.win_w)
	if !(.Changes in vp.mask) do return false
	active_g := vp.show_two ? clamp(sh.panes.active_group, 0, 1) : vp.primary_group
	if len(sh.panes.groups[active_g].tabs) == 0 || sh.panes.groups[active_g].active_tab != .Changes {
		return false
	}
	ch := &sh.changes
	if ch.last_diff_scroll_key.u64 == 0 do return false
	sb, ok := sh.ui.box_cache[ch.last_diff_scroll_key]
	if !ok || sb == nil || rect_is_empty(sb.rect) do return false

	vh := rect_h(sb.rect)
	max_sy := max(0.0, sb.view_bounds.y - vh)
	line_step := f32(60.0)
	page_step := max(120.0, vh * 0.85)
	next_y := sb.scroll.y

	#partial switch key_id {
	case .Up:        next_y -= line_step
	case .Down:      next_y += line_step
	case .Page_Up:   next_y -= page_step
	case .Page_Down: next_y += page_step
	case .Home:      next_y = 0
	case .End:       next_y = max_sy
	case:
		return false
	}

	next_y = clamp(next_y, 0.0, max_sy)
	was_jump := ch.jump_active
	changes_clear_jump(ch)
	if abs(next_y - sb.scroll.y) > 0.01 || was_jump {
		sb.scroll.y = next_y
		sb.scroll_target.y = next_y
		if len(ch.range_key) > 0 {
			ch.saved_diff_scroll_y = next_y
			ch.has_saved_diff_scroll = true
			changes_set_owned_str(&ch.saved_diff_scroll_range_key, ch.range_key)
			changes_set_owned_str(&ch.saved_diff_scroll_picked, ch.many_files_picked)
		}
		sh.effects.dirty = true
		return true
	}
	return false
}

changes_on_git_status_updated :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh == nil || store == nil do return
	ch := &sh.changes

	if len(ch.session_id) > 0 && len(store.active_session_id) > 0 && ch.session_id != store.active_session_id {
		changes_clear_session(ch)
	}
	if len(ch.session_id) == 0 && len(store.active_session_id) > 0 {
		changes_set_owned_str(&ch.session_id, store.active_session_id)
	}

	// B8: If the requested commit disappeared from the stack (e.g. after rebase), clear it and stay on Branch/All changes.
	if len(sh.git_commit) > 0 &&
	   store.git_status_state == .Normal &&
	   store.git_status_session == store.active_session_id &&
	   store.git_actual_commit != sh.git_commit {
		delete(sh.git_commit)
		sh.git_commit = ""
		sh.git_scope = .Branch
		if len(store.active_session_id) > 0 {
			if _, exists := sh.session_git_scopes[store.active_session_id]; exists {
				sh.session_git_scopes[store.active_session_id] = .Branch
			} else {
				sh.session_git_scopes[strings.clone(store.active_session_id)] = .Branch
			}
		}
	}

	ch.last_read_seq = store.git_read_seq
	ch.tree_version += 1

	// S7-C C15: Reset narrow navigator open/close override ONLY when scope/session/machine/root changes
	// (picking a commit inside Branch scope must NOT collapse or reset the narrow navigator!).
	new_nsk := changes_compute_nav_scope_key(sh, store, context.temp_allocator)
	if new_nsk != ch.nav_scope_key {
		changes_set_owned_str(&ch.nav_scope_key, new_nsk)
		ch.narrow_nav_has_choice = false
		ch.narrow_nav_open = false
		changes_set_owned_str(&ch.last_picked_file, "")
	}

	new_rk := changes_compute_range_key(sh, store, context.temp_allocator)
	if new_rk != ch.range_key {
		// Scope/commit/repo/session changed: drop old patches, saved scrolls, displayed list & jump/anchor state.
		changes_set_owned_str(&ch.range_key, new_rk)
		changes_free_patches(ch)
		ch.dwell_deadline_s = 0
		changes_set_owned_str(&ch.many_files_picked, "")
		changes_set_owned_str(&ch.last_picked_file, "")
		for k in ch.large_shown do delete(k)
		clear(&ch.large_shown)
		changes_clear_jump(ch)
		changes_clear_anchor(ch)
		changes_clear_saved_scrolls(ch)
		changes_clear_displayed_paths(ch)
		changes_clear_summary_paths(ch)
		changes_set_owned_str(&ch.pin_section_path, "")
		changes_set_owned_str(&ch.sticky_section_path, "")
		if ch.last_diff_scroll_key.u64 != 0 {
			if sb, ok := sh.ui.box_cache[ch.last_diff_scroll_key]; ok && sb != nil {
				sb.scroll.y = 0
				sb.scroll_target.y = 0
			}
		}
		return
	}

	// Same scope reread (B10 + S7-C C2 + C5): keep existing diffs on screen; prune removed files;
	// invalidate in-flight requests whose from/to is now stale; reset failed sections to unread; re-read nearby.
	present := make(map[string]bool, len(store.git_changed_files), context.temp_allocator)
	for cf in store.git_changed_files {
		present[cf.path] = true
	}

	if len(ch.many_files_picked) > 0 && !(ch.many_files_picked in present) {
		changes_set_owned_str(&ch.many_files_picked, "")
	}
	if len(ch.last_picked_file) > 0 && !(ch.last_picked_file in present) {
		changes_set_owned_str(&ch.last_picked_file, "")
	}
	if ch.jump_active && len(ch.jump_target_path) > 0 && !(ch.jump_target_path in present) {
		changes_clear_jump(ch)
	}

	stale_keys := make([dynamic]string, 0, 8, context.temp_allocator)
	for k in ch.patches {
		if !(k in present) {
			append(&stale_keys, k)
		}
	}
	for k in stale_keys {
		if old_k, pe := delete_key(&ch.patches, k); len(old_k) > 0 {
			pe_mut := pe
			patch_entry_destroy(&pe_mut)
			delete(old_k)
		}
		if old_wk, wc := delete_key(&ch.section_wraps, k); len(old_wk) > 0 {
			wc_mut := wc
			section_wrap_cache_destroy(&wc_mut)
			delete(old_wk)
		}
	}

	// Mark remaining entries for the new read_seq. Nearby sections queue immediately so refreshes
	// don't wait another 150ms; far-away sections stay unread/ready until scrolled near.
	for k, &pe in ch.patches {
		pe.want_read_seq = store.git_read_seq
		if cf, ok := changes_find_file(store, k); ok && cf.binary {
			pe.status = .Idle
			changes_set_owned_str(&pe.latest_call_id, "")
			continue
		}
		// S7-C C2: Invalidate any in-flight request issued for an older from/to range so it re-requests.
		if pe.status == .Loading && (pe.req_from != store.git_range_from || pe.req_to != store.git_range_to) {
			changes_set_owned_str(&pe.latest_call_id, "")
			pe.status = pe.has_loaded ? .Ready : .Idle
			pe.has_near_since = false
			pe.near_since_s = 0
		}
		// S7-C C5: A fresh git.status read resets failed sections back to unread so they retry when near.
		if pe.status == .Failed {
			changes_set_owned_str(&pe.error_msg, "")
			pe.status = pe.has_loaded ? .Ready : .Idle
			pe.has_near_since = false
			pe.near_since_s = 0
		}
		if pe.near_now {
			if pe.status != .Loading {
				pe.status = .Queued
			}
		} else {
			if pe.status == .Queued {
				pe.status = pe.has_loaded ? .Ready : .Idle
			}
			pe.has_near_since = false
			pe.near_since_s = 0
		}
	}
	_ = changes_dispatch_queued_patches(sh, store)
	changes_refresh_dwell_deadline(sh, store)
}

changes_on_disconnect :: proc(sh: ^Shell) {
	ch := &sh.changes
	changed := false
	for _, &pe in ch.patches {
		if len(pe.latest_call_id) > 0 || pe.status == .Loading || pe.status == .Queued {
			changes_set_owned_str(&pe.latest_call_id, "")
			if pe.has_loaded {
				pe.status = .Ready
			} else {
				pe.status = .Idle
			}
			pe.has_near_since = false
			pe.near_since_s = 0
			changed = true
		}
	}
	ch.dwell_deadline_s = 0
	if changed {
		sh.effects.dirty = true
	}
}

changes_handle_patch_result :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, path, patch_text: string,
	patch_cut: bool,
) {
	if sh == nil || store == nil || len(call_id) == 0 || len(path) == 0 do return
	ch := &sh.changes
	pe, ok := &ch.patches[path]
	// S7-C C1: A request can only be ended by its own call_id (never touches a newer request).
	if !ok || pe.latest_call_id != call_id do return

	// Always end this in-flight request's call_id regardless of whether identity check passes.
	changes_set_owned_str(&pe.latest_call_id, "")

	// B10: Verify all 6 identity fields (session, machine, root, from, to, path + call_id).
	valid := session_id == store.active_session_id &&
		pe.req_session == store.active_session_id &&
		pe.req_machine == store.git_machine &&
		pe.req_root == store.git_root &&
		pe.req_from == store.git_range_from &&
		pe.req_to == store.git_range_to &&
		pe.req_path == path &&
		store.git_status_state == .Normal &&
		store.git_has_range
	if !valid {
		// S7-C C1: Discard stale payload, clear in-flight state back to unread/ready so it never
		// stays stuck in Loading or holds a concurrency slot.
		pe.status = pe.has_loaded ? .Ready : .Idle
		pe.has_near_since = false
		pe.near_since_s = 0
		_ = changes_dispatch_queued_patches(sh, store)
		changes_refresh_dwell_deadline(sh, store)
		sh.effects.dirty = true
		return
	}

	changes_set_owned_str(&pe.error_msg, "")

	new_hash := ui_hash_str64(patch_text)
	new_len := len(patch_text)
	unchanged := pe.has_loaded &&
		pe.raw_hash == new_hash &&
		pe.raw_len == new_len &&
		pe.cut == patch_cut &&
		pe.parsed.raw == patch_text

	pe.status = .Ready
	pe.loaded_read_seq = pe.req_read_seq > 0 ? pe.req_read_seq : pe.want_read_seq
	if !unchanged {
		new_parsed := proto.parse_patch(patch_text, clone_raw = true)
		next_rev := pe.content_rev + 1
		// D1: Map anchored row from old patch to new patch BEFORE freeing `pe.parsed`!
		if pe.has_loaded &&
		   ch.anchor.valid &&
		   (ch.anchor.row_kind == .Hunk || ch.anchor.row_kind == .Line) &&
		   ch.anchor.path == path &&
		   ch.anchor.mapped_rev == pe.content_rev {
			ch.anchor.mapped_row_idx = changes_map_row_between_patches(&pe.parsed, &new_parsed, ch.anchor.mapped_row_idx)
			ch.anchor.mapped_rev = next_rev
		}
		proto.parsed_patch_destroy(&pe.parsed)
		pe.parsed = new_parsed
		pe.has_loaded = true
		pe.cut = patch_cut
		pe.raw_hash = new_hash
		pe.raw_len = new_len
		pe.content_rev = next_rev
		sh.effects.dirty = true
	}

	// If another git_read_seq arrived while this patch was in flight and section is still near, re-queue it.
	if pe.loaded_read_seq < store.git_read_seq && pe.near_now {
		pe.want_read_seq = store.git_read_seq
		pe.status = .Queued
	}

	if changes_dispatch_queued_patches(sh, store) > 0 {
		sh.effects.dirty = true
	}
	changes_refresh_dwell_deadline(sh, store)
}

changes_handle_patch_error :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id, session_id, path, error_msg: string,
) {
	if sh == nil || store == nil || len(call_id) == 0 || len(path) == 0 do return
	ch := &sh.changes
	pe, ok := &ch.patches[path]
	if !ok || pe.latest_call_id != call_id do return

	// S7-C C1: Always end this in-flight request's call_id.
	changes_set_owned_str(&pe.latest_call_id, "")

	valid := session_id == store.active_session_id &&
		pe.req_session == store.active_session_id &&
		pe.req_machine == store.git_machine &&
		pe.req_root == store.git_root &&
		pe.req_from == store.git_range_from &&
		pe.req_to == store.git_range_to &&
		pe.req_path == path &&
		store.git_status_state == .Normal &&
		store.git_has_range
	if !valid {
		pe.status = pe.has_loaded ? .Ready : .Idle
		pe.has_near_since = false
		pe.near_since_s = 0
		_ = changes_dispatch_queued_patches(sh, store)
		changes_refresh_dwell_deadline(sh, store)
		sh.effects.dirty = true
		return
	}

	pe.status = .Failed
	changes_set_owned_str(&pe.error_msg, len(error_msg) > 0 ? error_msg : shell_tr(sh, .Changes_Diff_Load_Failed))
	sh.effects.dirty = true

	_ = changes_dispatch_queued_patches(sh, store)
	changes_refresh_dwell_deadline(sh, store)
}

changes_retry_patch :: proc(sh: ^Shell, store: ^proto.Stream_Store, path: string) {
	if sh == nil || store == nil || len(path) == 0 do return
	ch := &sh.changes
	pe, ok := &ch.patches[path]
	if !ok {
		ch.patches[strings.clone(path)] = Patch_Entry{}
		pe = &ch.patches[path]
	}
	pe.near_now = true
	pe.near_dist = 0
	pe.want_read_seq = store.git_read_seq
	pe.status = .Queued
	changes_set_owned_str(&pe.error_msg, "")
	_ = changes_dispatch_queued_patches(sh, store)
	changes_refresh_dwell_deadline(sh, store)
	sh.effects.dirty = true
}

// ============================================================================
// Per-Section Wrapped Visual Row Cache (B11: zero re-wrap when width/rev unchanged)
// ============================================================================

@(private)
changes_strip_cr :: #force_inline proc(s: string) -> string {
	if len(s) > 0 && s[len(s) - 1] == '\r' {
		return s[:len(s) - 1]
	}
	return s
}

@(private)
changes_wrap_line_into :: proc(
	ctx: ^UI_Context,
	txt: string,
	clamped_w: f32,
	font: UI_Font_Spec,
	cache: ^UI_Rune_Width_Cache,
	out: ^[dynamic]UI_Wrap_Span,
) {
	clear(out)
	if len(txt) == 0 {
		append(out, UI_Wrap_Span{start = 0, end = 0})
		return
	}
	if fits, is_ascii := ascii_line_fits_cached(ctx, txt, clamped_w, cache); is_ascii && fits {
		append(out, UI_Wrap_Span{start = 0, end = u32(len(txt))})
		return
	}
	ui_wrap_para_spans(ctx, txt, clamped_w, font, cache, out)
	if len(out) == 0 {
		append(out, UI_Wrap_Span{start = 0, end = 0})
	}
}

section_wrap_sync :: proc(
	ch: ^Changes_State,
	path: string,
	ctx: ^UI_Context,
	pe: ^Patch_Entry,
	avail_w: f32,
	font: UI_Font_Spec,
	layout: Changes_Diff_Layout = .Unified,
) -> ^Section_Wrap_Cache {
	wc, ok := &ch.section_wraps[path]
	if !ok {
		ch.section_wraps[strings.clone(path)] = Section_Wrap_Cache{}
		wc = &ch.section_wraps[path]
	}
	clamped_w := math.round(max(avail_w, 48.0))
	if wc.valid &&
	   wc.layout == layout &&
	   wc.content_rev == pe.content_rev &&
	   abs(wc.avail_w - clamped_w) < 0.5 &&
	   abs(wc.font_size - font.size_dp) < 0.01 &&
	   abs(wc.dpi_scale - ctx.dpi_scale) < 0.01 &&
	   len(wc.y_offsets) == len(wc.rows) + 1 {
		return wc
	}

	clear(&wc.rows)
	clear(&wc.y_offsets)
	wc.valid = true
	wc.layout = layout
	wc.content_rev = pe.content_rev
	wc.avail_w = clamped_w
	wc.font_size = font.size_dp
	wc.dpi_scale = ctx.dpi_scale
	wc.wrap_count += 1
	ch.total_wrap_count += 1

	append(&wc.y_offsets, 0.0)
	if len(pe.parsed.rows) == 0 do return wc

	cache: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&cache, font, context.temp_allocator)

	y: f32 = 0.0
	if layout == .Unified {
		spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)
		for r, ri in pe.parsed.rows {
			switch r.kind {
			case .Hunk:
				append(&wc.rows, Section_Visual_Row{
					kind          = .Hunk,
					patch_row_idx = u32(ri),
					is_first      = true,
					is_last       = true,
				})
				y += CHANGES_HUNK_ROW_H_DP
				append(&wc.y_offsets, y)

			case .Line:
				txt := changes_strip_cr(proto.patch_row_text(&pe.parsed, r))
				changes_wrap_line_into(ctx, txt, clamped_w, font, &cache, &spans)
				for sp, si in spans {
					append(&wc.rows, Section_Visual_Row{
						kind          = .Line,
						patch_row_idx = u32(ri),
						seg_start     = sp.start,
						seg_end       = sp.end,
						is_first      = si == 0,
						is_last       = si == len(spans) - 1,
					})
					y += CHANGES_CODE_ROW_H_DP
					append(&wc.y_offsets, y)
				}
			}
		}
		return wc
	}

	// S7-C C13: Split layout — pair via `proto.patch_split_rows`, wrap left & right independently,
	// row height is max(left_lines, right_lines) * CHANGES_CODE_ROW_H_DP.
	split_rows := proto.patch_split_rows(pe.parsed.rows[:], context.temp_allocator)
	l_spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)
	r_spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)
	for sr in split_rows {
		switch sr.kind {
		case .Hunk:
			append(&wc.rows, Section_Visual_Row{
				kind          = .Hunk,
				patch_row_idx = u32(sr.row),
				is_first      = true,
				is_last       = true,
			})
			y += CHANGES_HUNK_ROW_H_DP
			append(&wc.y_offsets, y)

		case .Pair:
			if sr.has_left && sr.has_right && sr.left == sr.right {
				// Same-line optimization: both halves share identical text & width -> wrap once!
				txt := changes_strip_cr(proto.patch_row_text(&pe.parsed, pe.parsed.rows[sr.left]))
				changes_wrap_line_into(ctx, txt, clamped_w, font, &cache, &l_spans)
				for sp, si in l_spans {
					is_f := si == 0
					is_l := si == len(l_spans) - 1
					append(&wc.rows, Section_Visual_Row{
						kind            = .Line,
						patch_row_idx   = u32(sr.left),
						seg_start       = sp.start,
						seg_end         = sp.end,
						is_first        = is_f,
						is_last         = is_l,
						has_left        = true,
						left_has_seg    = true,
						has_right       = true,
						right_has_seg   = true,
						right_row_idx   = u32(sr.right),
						right_seg_start = sp.start,
						right_seg_end   = sp.end,
						right_is_first  = is_f,
						right_is_last   = is_l,
					})
					y += CHANGES_CODE_ROW_H_DP
					append(&wc.y_offsets, y)
				}
				continue
			}

			clear(&l_spans)
			clear(&r_spans)
			if sr.has_left {
				ltxt := changes_strip_cr(proto.patch_row_text(&pe.parsed, pe.parsed.rows[sr.left]))
				changes_wrap_line_into(ctx, ltxt, clamped_w, font, &cache, &l_spans)
			}
			if sr.has_right {
				rtxt := changes_strip_cr(proto.patch_row_text(&pe.parsed, pe.parsed.rows[sr.right]))
				changes_wrap_line_into(ctx, rtxt, clamped_w, font, &cache, &r_spans)
			}
			n_sub := max(1, max(len(l_spans), len(r_spans)))
			for si := 0; si < n_sub; si += 1 {
				vr := Section_Visual_Row{
					kind          = .Line,
					has_left      = sr.has_left,
					has_right     = sr.has_right,
					patch_row_idx = sr.has_left ? u32(sr.left) : (sr.has_right ? u32(sr.right) : 0),
					right_row_idx = sr.has_right ? u32(sr.right) : 0,
				}
				if sr.has_left && si < len(l_spans) {
					vr.left_has_seg = true
					vr.seg_start = l_spans[si].start
					vr.seg_end = l_spans[si].end
					vr.is_first = si == 0
					vr.is_last = si == len(l_spans) - 1
				}
				if sr.has_right && si < len(r_spans) {
					vr.right_has_seg = true
					vr.right_seg_start = r_spans[si].start
					vr.right_seg_end = r_spans[si].end
					vr.right_is_first = si == 0
					vr.right_is_last = si == len(r_spans) - 1
				}
				append(&wc.rows, vr)
				y += CHANGES_CODE_ROW_H_DP
				append(&wc.y_offsets, y)
			}
		}
	}
	return wc
}

// ============================================================================
// Folded File Tree Builder (B13 — mirrors upstream `plugins/vcs/tree-model.ts`)
// ============================================================================

@(private)
Tree_Draft_Kind :: enum u8 {
	Folder = 0,
	New_Folder,
	File,
}

@(private)
Tree_Draft :: struct {
	kind:       Tree_Draft_Kind,
	name:       string,
	file_count: int,
	file_idx:   int,
	children:   [dynamic]^Tree_Draft,
}

@(private)
tree_draft_find_child :: proc(d: ^Tree_Draft, name: string) -> ^Tree_Draft {
	for c in d.children {
		if c.name == name do return c
	}
	return nil
}

@(private)
tree_draft_place :: proc(root: ^Tree_Draft, path: string, kind: Tree_Draft_Kind, file_idx, file_count: int) {
	if len(path) == 0 do return
	cur := root
	cur.file_count += file_count
	rest := path
	for {
		slash := strings.index_byte(rest, '/')
		if slash < 0 {
			leaf := new(Tree_Draft, context.temp_allocator)
			leaf.kind = kind
			leaf.name = rest
			leaf.file_idx = file_idx
			leaf.file_count = file_count
			// Replace if duplicate name exists, else append
			replaced := false
			for &c in cur.children {
				if c.name == rest {
					c = leaf
					replaced = true
					break
				}
			}
			if !replaced {
				append(&cur.children, leaf)
			}
			break
		}
		seg := rest[:slash]
		rest = rest[slash + 1:]
		if len(seg) == 0 do continue
		nxt := tree_draft_find_child(cur, seg)
		if nxt == nil || nxt.kind != .Folder {
			nxt = new(Tree_Draft, context.temp_allocator)
			nxt.kind = .Folder
			nxt.name = seg
			nxt.children = make([dynamic]^Tree_Draft, 0, 4, context.temp_allocator)
			append(&cur.children, nxt)
		}
		nxt.file_count += file_count
		cur = nxt
	}
}

@(private)
tree_draft_emit :: proc(
	ch: ^Changes_State,
	parent: ^Tree_Draft,
	prefix_path: string,
	depth: int,
	y: ^f32,
) {
	if len(parent.children) == 0 do return
	folders := make([dynamic]^Tree_Draft, 0, len(parent.children), context.temp_allocator)
	files := make([dynamic]^Tree_Draft, 0, len(parent.children), context.temp_allocator)
	for c in parent.children {
		if c.kind == .File {
			append(&files, c)
		} else {
			append(&folders, c)
		}
	}
	slice.sort_by(folders[:], proc(a, b: ^Tree_Draft) -> bool { return a.name < b.name })
	slice.sort_by(files[:], proc(a, b: ^Tree_Draft) -> bool { return a.name < b.name })

	for f in folders {
		at := f
		shown_name := f.name
		full_path := len(prefix_path) > 0 ? fmt.tprintf("%s/%s", prefix_path, f.name) : f.name

		// Chain folding: collapse single-folder chains into `a/b/c` (matching `tree-model.ts:folded`).
		for at.kind == .Folder && len(at.children) == 1 && at.children[0].kind != .File {
			only := at.children[0]
			shown_name = fmt.tprintf("%s/%s", shown_name, only.name)
			full_path = fmt.tprintf("%s/%s", full_path, only.name)
			at = only
		}

		if at.kind == .New_Folder {
			append(&ch.tree_rows, Changes_Tree_Row{
				kind       = .New_Folder,
				depth      = depth,
				name       = strings.clone(shown_name),
				path       = strings.clone(full_path),
				file_count = at.file_count,
				file_idx   = -1,
			})
			y^ += CHANGES_TREE_FOLDER_H_DP
			append(&ch.tree_y_offsets, y^)
		} else {
			is_open := !(full_path in ch.folders_closed)
			append(&ch.tree_rows, Changes_Tree_Row{
				kind       = .Folder,
				depth      = depth,
				name       = strings.clone(shown_name),
				path       = strings.clone(full_path),
				file_count = at.file_count,
				file_idx   = -1,
				is_open    = is_open,
			})
			y^ += CHANGES_TREE_FOLDER_H_DP
			append(&ch.tree_y_offsets, y^)
			if is_open {
				tree_draft_emit(ch, at, full_path, depth + 1, y)
			}
		}
	}

	for f in files {
		full_path := len(prefix_path) > 0 ? fmt.tprintf("%s/%s", prefix_path, f.name) : f.name
		append(&ch.tree_rows, Changes_Tree_Row{
			kind     = .File,
			depth    = depth,
			name     = strings.clone(f.name),
			path     = strings.clone(full_path),
			file_idx = f.file_idx,
		})
		y^ += CHANGES_TREE_FILE_H_DP
		append(&ch.tree_y_offsets, y^)
	}
}

changes_sync_file_tree :: proc(ch: ^Changes_State, store: ^proto.Stream_Store) {
	if store == nil do return
	if ch.tree_valid && ch.tree_read_seq == store.git_read_seq && ch.tree_cached_ver == ch.tree_version {
		return
	}
	changes_free_tree_rows(ch)
	append(&ch.tree_y_offsets, 0.0)

	root := new(Tree_Draft, context.temp_allocator)
	root.kind = .Folder
	root.children = make([dynamic]^Tree_Draft, 0, 16, context.temp_allocator)

	for cf, fi in store.git_changed_files {
		tree_draft_place(root, cf.path, .File, fi, 1)
	}
	for fl in store.git_changed_folders {
		tree_draft_place(root, fl.path, .New_Folder, -1, fl.files)
	}

	y: f32 = 0.0
	tree_draft_emit(ch, root, "", 0, &y)

	ch.tree_valid = true
	ch.tree_read_seq = store.git_read_seq
	ch.tree_cached_ver = ch.tree_version
}

// ============================================================================
// Changes Pane Rendering (B10–B14)
// ============================================================================

@(private)
changes_file_icon :: proc(status: string) -> Icon_Kind {
	_ = status
	return .File_Code
}

@(private)
changes_status_pill :: proc(sh: ^Shell, status: string) -> (label: string, tone: Pill_Tone, show: bool) {
	// B11: Modified files show NO status badge.
	switch status {
	case "A", "added", "??":
		return shell_tr(sh, .Changes_Status_Added), .Green, true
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

// S7-C C10: Per-file line-number column width (`>= 38dp`, widens cleanly for 5+ digit line numbers).
@(private)
changes_patch_num_col_w :: proc(ctx: ^UI_Context, pp: ^proto.Parsed_Patch) -> f32 {
	if pp == nil || pp.max_line < 10000 {
		return CHANGES_GUTTER_OLD_W_DP
	}
	num_font := UI_Font_Spec{size_dp = 10.5, is_mono = true}
	w := ui_measure_text(ctx, fmt.tprintf("%d", pp.max_line), num_font)
	return max(CHANGES_GUTTER_OLD_W_DP, math.ceil(w + 16.0))
}

// S7-C C10: PathText custom draw matching upstream `file-section.tsx` (`PathText`) + `vcs.module.css` (`.filePath`):
// Folder prefix renders in muted color and truncates FIRST; filename only truncates if filename alone overflows.
@(private)
changes_path_text_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Changes_Path_Draw_Data)(box.custom_user)
	if d == nil do return
	eff_op := box.draw_opacity
	if eff_op <= 0.001 do return

	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	avail_w := rect_w(r)
	if avail_w <= 0.5 do return

	font := d.font
	is_bold := font.weight >= 600
	ty := r.y0 + (rect_h(r) - font.size_dp) * 0.5 - 0.25
	name_col := color_with_alpha(d.name_color, d.name_color.a * eff_op)
	dir_col := color_with_alpha(d.dir_color, d.dir_color.a * eff_op)

	draw_name_x := r.x0
	draw_name_str := d.name_part
	draw_name_w: f32 = 0.0

	name_w := ui_measure_text(ctx, d.name_part, font)
	if len(d.dir_part) == 0 || name_w >= avail_w - 0.5 {
		draw_name_str = ellipsize_text(d.name_part, avail_w, font.size_dp, font.is_mono, ctx.measure_fn, ctx.measure_ud, is_bold)
		draw_name_w = ui_measure_text(ctx, draw_name_str, font)
		dl_push_text(dl, r.x0, ty, draw_name_str, font.size_dp, name_col, font.is_mono, clip, is_bold, font.is_italic)
	} else {
		dir_avail := avail_w - name_w
		dir_w := ui_measure_text(ctx, d.dir_part, font)
		if dir_w <= dir_avail + 0.5 {
			dl_push_text(dl, r.x0, ty, d.dir_part, font.size_dp, dir_col, font.is_mono, clip, is_bold, font.is_italic)
			draw_name_x = r.x0 + dir_w
		} else {
			trunc_dir := ellipsize_text(d.dir_part, dir_avail, font.size_dp, font.is_mono, ctx.measure_fn, ctx.measure_ud, is_bold)
			td_w := ui_measure_text(ctx, trunc_dir, font)
			if len(trunc_dir) > 0 && td_w + name_w <= avail_w + 0.5 {
				dl_push_text(dl, r.x0, ty, trunc_dir, font.size_dp, dir_col, font.is_mono, clip, is_bold, font.is_italic)
				draw_name_x = r.x0 + td_w
			}
		}
		draw_name_w = name_w
		dl_push_text(dl, draw_name_x, ty, draw_name_str, font.size_dp, name_col, font.is_mono, clip, is_bold, font.is_italic)
	}

	if d.underline_name && draw_name_w > 1.0 {
		uy := ty + font.size_dp + 1.5
		dl_push_rect(dl, Rect{draw_name_x, uy, draw_name_x + draw_name_w, uy + 1.0}, name_col, 0, clip)
	}
}

@(private)
changes_attach_path_draw :: proc(
	sh: ^Shell,
	box: ^UI_Box,
	path: string,
	font: UI_Font_Spec,
	dir_color, name_color: Color,
	underline_name: bool = false,
) {
	cut := strings.last_index_byte(path, '/')
	dir_s := cut >= 0 ? path[:cut + 1] : ""
	name_s := cut >= 0 ? path[cut + 1:] : path
	d := ui_frame_new(&sh.ui, Changes_Path_Draw_Data)
	d^ = Changes_Path_Draw_Data{
		dir_part       = ui_frame_string(&sh.ui, dir_s),
		name_part      = ui_frame_string(&sh.ui, name_s),
		dir_color      = dir_color,
		name_color     = name_color,
		font           = font,
		underline_name = underline_name,
	}
	box.custom_draw = changes_path_text_custom_draw
	box.custom_user = d
}

// ============================================================================
// Unified Same-Frame Scroll Positioning Helpers (C3 + C4 + D1)
// ============================================================================

CHANGES_ANCHOR_CTX_RADIUS :: 16

@(private)
changes_patch_rows_equal :: #force_inline proc(
	a_pp: ^proto.Parsed_Patch,
	a_idx: int,
	b_pp: ^proto.Parsed_Patch,
	b_idx: int,
) -> bool {
	ra := a_pp.rows[a_idx]
	rb := b_pp.rows[b_idx]
	if ra.kind != rb.kind do return false
	if ra.kind == .Line {
		if ra.change != rb.change do return false
		ta := changes_strip_cr(proto.patch_row_text(a_pp, ra))
		tb := changes_strip_cr(proto.patch_row_text(b_pp, rb))
		return ta == tb
	}
	// `.Hunk`: compare section text only (ignore old/new hunk line numbers per D1).
	return proto.patch_row_text(a_pp, ra) == proto.patch_row_text(b_pp, rb)
}

@(private)
changes_patch_row_hash :: #force_inline proc(pp: ^proto.Parsed_Patch, idx: int) -> u64 {
	r := pp.rows[idx]
	txt := r.kind == .Line ? changes_strip_cr(proto.patch_row_text(pp, r)) : proto.patch_row_text(pp, r)
	h := ui_hash_str64(txt)
	tag := (u64(r.kind) << 8) | (r.kind == .Line ? u64(r.change) : 0)
	return (h ~ tag) * 1099511628211
}

@(private)
changes_has_adjacent_match :: #force_inline proc(
	old_pp, new_pp: ^proto.Parsed_Patch,
	old_idx, new_idx: int,
) -> bool {
	if old_idx > 0 && new_idx > 0 && changes_patch_rows_equal(old_pp, old_idx - 1, new_pp, new_idx - 1) {
		return true
	}
	if old_idx + 1 < len(old_pp.rows) && new_idx + 1 < len(new_pp.rows) && changes_patch_rows_equal(old_pp, old_idx + 1, new_pp, new_idx + 1) {
		return true
	}
	return false
}

@(private)
changes_pair_hash :: #force_inline proc(h0, h1: u64) -> u64 {
	return (h0 * 1099511628211) ~ (h1 + 0x9e3779b97f4a7c15 + (h0 << 6) + (h0 >> 2))
}

@(private)
changes_find_best_mid_match :: proc(
	old_pp, new_pp: ^proto.Parsed_Patch,
	old_row_idx: int,
	new_lo, new_hi: int,
) -> (best_j: int, best_score: int, match_count: int) {
	old_n := len(old_pp.rows)
	new_n := len(new_pp.rows)
	best_j = -1
	best_score = -1
	best_dist := max(int)

	for j := new_lo; j < new_hi; j += 1 {
		if !changes_patch_rows_equal(old_pp, old_row_idx, new_pp, j) do continue
		match_count += 1

		score := 0
		for d := 1; d <= CHANGES_ANCHOR_CTX_RADIUS; d += 1 {
			if old_row_idx - d < 0 || j - d < 0 do break
			if !changes_patch_rows_equal(old_pp, old_row_idx - d, new_pp, j - d) do break
			score += 1
		}
		for d := 1; d <= CHANGES_ANCHOR_CTX_RADIUS; d += 1 {
			if old_row_idx + d >= old_n || j + d >= new_n do break
			if !changes_patch_rows_equal(old_pp, old_row_idx + d, new_pp, j + d) do break
			score += 1
		}

		dist := abs(j - old_row_idx)
		if score > best_score || (score == best_score && dist < best_dist) {
			best_score = score
			best_dist = dist
			best_j = j
		}
	}
	return best_j, best_score, match_count
}

// D1 + E2: Maps `old_idx` in `old_pp.rows` to its corresponding row index in `new_pp.rows` while both
// patches are alive. Compares kind, change (+/-), and text without line numbers (including `@@` rows):
// 1. Strip identical prefix and suffix -> rows inside either map 1:1 immediately.
// 2. Rows in the changed middle pick the matching row with the most contiguous matching neighboring
//    rows before + after (tie-break: closest to `old_idx`).
// 3. E2: If a row is NOT unique in both old and new middle regions AND has 0 matching adjacent rows,
//    treat it as not found and advance to the next row (same rule for every subsequent row).
// 4. If `old_idx` disappeared (or could not be confirmed), map the nearest confirmable surviving row
//    after it in O(N) via a single temp hash table.
@(private)
changes_map_row_between_patches :: proc(
	old_pp, new_pp: ^proto.Parsed_Patch,
	old_idx: int,
) -> int {
	old_n := len(old_pp.rows)
	new_n := len(new_pp.rows)
	if new_n == 0 do return -1
	if old_n == 0 do return 0
	oi := clamp(old_idx, 0, old_n - 1)

	pre := 0
	max_pre := min(old_n, new_n)
	for pre < max_pre && changes_patch_rows_equal(old_pp, pre, new_pp, pre) {
		pre += 1
	}
	if oi < pre {
		return oi
	}

	suf := 0
	max_suf := min(old_n - pre, new_n - pre)
	for suf < max_suf && changes_patch_rows_equal(old_pp, old_n - 1 - suf, new_pp, new_n - 1 - suf) {
		suf += 1
	}
	old_mid_end := old_n - suf
	new_mid_end := new_n - suf
	if oi >= old_mid_end {
		return new_n - (old_n - oi)
	}

	if new_mid_end > pre {
		if j, score, matches := changes_find_best_mid_match(old_pp, new_pp, oi, pre, new_mid_end); j >= 0 {
			if score >= 1 {
				return j
			}
			// E2: With score == 0, only accept if unique in BOTH old and new middle regions.
			if matches == 1 {
				unique_in_old := true
				for m := pre; m < old_mid_end; m += 1 {
					if m != oi && changes_patch_rows_equal(old_pp, oi, old_pp, m) {
						unique_in_old = false
						break
					}
				}
				if unique_in_old {
					return j
				}
			}
		}

		// Anchor row disappeared (or was non-unique with 0 matching adjacent rows):
		// find the nearest confirmable surviving row after it in O(N).
		Mid_Row_Slot :: struct {
			new_idx:   int, // >= 0 if unique in new middle; -2 if repeated in new middle
			old_count: u32, // occurrences in old middle (capped at 2)
		}
		mid_len := new_mid_end - pre
		idx_map := make(map[u64]Mid_Row_Slot, mid_len, context.temp_allocator)
		for j := pre; j < new_mid_end; j += 1 {
			h := changes_patch_row_hash(new_pp, j)
			if slot, exists := &idx_map[h]; exists {
				slot.new_idx = -2
			} else {
				idx_map[h] = Mid_Row_Slot{new_idx = j}
			}
		}
		for m := pre; m < old_mid_end; m += 1 {
			h := changes_patch_row_hash(old_pp, m)
			if slot, exists := &idx_map[h]; exists && slot.old_count < 2 {
				slot.old_count += 1
			}
		}

		multi_scans := 0
		pair_built := false
		pair_set: map[u64]struct{}
		for k := oi + 1; k < old_mid_end; k += 1 {
			h := changes_patch_row_hash(old_pp, k)
			slot, exists := idx_map[h]
			if !exists do continue
			if slot.new_idx >= 0 {
				if changes_patch_rows_equal(old_pp, k, new_pp, slot.new_idx) {
					if slot.old_count == 1 || changes_has_adjacent_match(old_pp, new_pp, k, slot.new_idx) {
						return slot.new_idx
					}
				}
			} else {
				// Repeated in new middle -> requires at least 1 matching adjacent row (score >= 1).
				if multi_scans >= 4 {
					if !pair_built {
						pair_built = true
						pair_set = make(map[u64]struct{}, mid_len + 1, context.temp_allocator)
						prev_h := pre > 0 ? changes_patch_row_hash(new_pp, pre - 1) : 0
						for j := pre; j < new_mid_end; j += 1 {
							cur_h := changes_patch_row_hash(new_pp, j)
							if j > 0 {
								pair_set[changes_pair_hash(prev_h, cur_h)] = {}
							}
							prev_h = cur_h
						}
						if new_mid_end < new_n {
							pair_set[changes_pair_hash(prev_h, changes_patch_row_hash(new_pp, new_mid_end))] = {}
						}
					}
					has_pair := false
					if k > 0 {
						ph := changes_pair_hash(changes_patch_row_hash(old_pp, k - 1), h)
						if ph in pair_set do has_pair = true
					}
					if !has_pair && k + 1 < old_n {
						ph := changes_pair_hash(h, changes_patch_row_hash(old_pp, k + 1))
						if ph in pair_set do has_pair = true
					}
					if !has_pair do continue
				}
				multi_scans += 1
				if j, score, _ := changes_find_best_mid_match(old_pp, new_pp, k, pre, new_mid_end); j >= 0 && score >= 1 {
					return j
				}
			}
		}
	}

	if suf > 0 {
		return new_mid_end
	}
	return clamp(oi, 0, new_n - 1)
}

@(private)
changes_visual_row_for_patch_idx :: proc(wc: ^Section_Wrap_Cache, target_patch_idx: u32) -> int {
	if wc == nil || len(wc.rows) == 0 do return -1
	if wc.layout == .Unified {
		// Binary search: `wc.rows` is monotonically non-decreasing by `patch_row_idx` in Unified mode.
		lo := 0
		hi := len(wc.rows)
		for lo < hi {
			mid := lo + (hi - lo) / 2
			if wc.rows[mid].patch_row_idx < target_patch_idx {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		if lo < len(wc.rows) && wc.rows[lo].patch_row_idx == target_patch_idx {
			return lo
		}
		return -1
	}
	// Split layout: paired rows may interleave removed (left) and added (right) indices within a run;
	// only called on content/width/layout-change frames, never on normal scroll/idle frames.
	for vr, vri in wc.rows {
		if vr.kind == .Hunk {
			if vr.patch_row_idx == target_patch_idx do return vri
		} else {
			if (vr.has_left && vr.patch_row_idx == target_patch_idx) || (vr.has_right && vr.right_row_idx == target_patch_idx) {
				return vri
			}
		}
	}
	return -1
}

// Emits a single file section header (`32dp`) — used both inline and when floating sticky inside `diff_scroll`!
@(private)
build_changes_section_header :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	cf: proto.Git_Changed_File,
	pane_idx, sec_idx: int,
	open, is_viewed, single_mode, is_sticky: bool,
	sticky_y: f32,
	has_scrollbar: bool,
) -> ^UI_Box {
	ph := ui_hash_str64(cf.path)
	hdr_flags := UI_Box_Flags{.Draw_Background}
	if is_sticky {
		// S7-C C10: Keep sticky header on LAYER_MAIN as the last child of `diff_scroll` so its opaque
		// background spans 100% width while `diff_scroll`'s scrollbar draws ON TOP and stays draggable!
		hdr_flags += {.Float_X, .Float_Y, .Mouse_Sink}
	}
	hdr := ui_make_box_f(&sh.ui, hdr_flags, "##chg_shdr_%d_%016x", pane_idx, ph)
	if is_sticky {
		hdr.float_pos = {0.0, sticky_y}
		hdr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SECTION_HEADER_H_DP, 1.0)}
	} else {
		hdr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SECTION_HEADER_H_DP, 1.0)}
	}
	hdr.style.direction = .Y
	hdr.style.background_color = sh.theme.background
	ui_push_parent(&sh.ui, hdr)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_sh_t_%d_%d", pane_idx, sec_idx), true, true)

	row := ui_make_box_f(&sh.ui, {}, "##chg_sh_r_%d_%d", pane_idx, sec_idx)
	row.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	right_pad: f32 = has_scrollbar ? 16.0 : 12.0
	row.style.padding = {12.0, 0, right_pad, 0}
	row.style.gap = 8.0
	ui_push_parent(&sh.ui, row)

	// Collapse / expand chevron button (C10: a11y label includes file path)
	chev_btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_sh_c_%d_%016x", pane_idx, ph)
	chev_btn.role = .Button
	chev_btn.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, open ? .Changes_Collapse_File : .Changes_Expand_File, {{key = "path", value = cf.path}}))
	chev_btn.aria.expanded = open
	chev_btn.style.size = {ui_px(20.0, 1.0), ui_px(20.0, 1.0)}
	chev_btn.style.align = {.Center, .Center}
	chev_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	chev_btn.style.cursor = .Pointer
	csig := ui_signal_from_box(&sh.ui, chev_btn)
	chev_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10 * chev_btn.hot_t + 0.08 * chev_btn.active_t)
	if csig.clicked {
		changes_toggle_section_open(sh, cf, single_mode)
	}
	ui_push_parent(&sh.ui, chev_btn)
	cic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sh_ci_%d_%d", pane_idx, sec_idx)
	cic.icon = open ? .Chevron_Down : .Chevron_Right
	cic.icon_size = 13.0
	cic.icon_color = csig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
	cic.style.size = {ui_px(14.0), ui_px(14.0)}
	ui_pop_parent(&sh.ui)

	// Monospace PathText button (C10: muted folder, truncates folder first before filename;
	// C16: clickable to open in Files pane, underline filename & tooltip "Open file" on hover).
	pfont := UI_Font_Spec{size_dp = 11.5, is_mono = true}
	full_pw := ui_measure_text(&sh.ui, cf.path, pfont)
	can_open_file := store != nil && len(store.git_root) > 0 && len(cf.path) > 0
	pflags: UI_Box_Flags = can_open_file ? {.Clickable, .Hoverable} : {.No_Touchy}
	plbl := ui_make_box_f(&sh.ui, pflags, "##chg_sh_p_%d_%016x", pane_idx, ph)
	plbl.text = ui_frame_string(&sh.ui, cf.path)
	plbl.style.size = {ui_px(full_pw, 0.0), ui_px(20.0)}
	plbl.style.font = pfont
	path_hovered := false
	if can_open_file {
		plbl.role = .Button
		plbl.style.cursor = .Pointer
		plbl.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Changes_Open_File_Path, {{key = "path", value = cf.path}}))
		psig := ui_signal_from_box(&sh.ui, plbl)
		path_hovered = psig.hovered
		if path_hovered && !rect_is_empty(plbl.rect) {
			sh.hover_tooltip_text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Open_File))
			sh.hover_tooltip_anchor = plbl.rect
		}
		if psig.clicked {
			changes_open_file_in_files_pane(sh, store, cf.path, pane_idx)
		}
	}
	name_col := (is_viewed && !path_hovered) ? sh.theme.text_muted_color : sh.theme.text_color
	changes_attach_path_draw(sh, plbl, cf.path, pfont, sh.theme.text_muted_color, name_col, underline_name = path_hovered)

	// Optional status pill (omitted for Modified)
	if st_lbl, st_tone, show_st := changes_status_pill(sh, cf.status); show_st {
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##chg_sh_st_%d_%d", pane_idx, sec_idx), st_lbl, st_tone)
	}

	sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sh_sp_%d_%d", pane_idx, sec_idx)
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// +add −del (omitted for binary files!)
	if !cf.binary {
		if cf.additions > 0 {
			ab := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_sh_a_%d_%d", pane_idx, sec_idx)
			ab.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", cf.additions))
			ab.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			ab.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
			ab.style.text_color = sh.theme.status_green
		}
		if cf.deletions > 0 {
			db := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_sh_d_%d_%d", pane_idx, sec_idx)
			db.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", cf.deletions))
			db.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			db.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
			db.style.text_color = sh.theme.status_red
		}
	}

	// Viewed toggle button (`22dp`, radius 4; C10: a11y label includes file path)
	vbtn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_sh_v_%d_%016x", pane_idx, ph)
	vbtn.role = .Button
	vbtn.aria.label = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Changes_Viewed_File, {{key = "path", value = cf.path}}))
	vbtn.aria.selected = is_viewed
	vbtn.style.size = {ui_children_sum(1.0), ui_px(22.0, 1.0)}
	vbtn.style.direction = .X
	vbtn.style.align = {.Center, .Center}
	vbtn.style.padding = {8.0, 0, 8.0, 0}
	vbtn.style.gap = 5.0
	vbtn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
	vbtn.style.cursor = .Pointer
	vsig := ui_signal_from_box(&sh.ui, vbtn)
	vbtn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_viewed ? (0.12 + 0.04 * vbtn.hot_t) : (0.10 * vbtn.hot_t + 0.08 * vbtn.active_t))
	if vsig.clicked {
		changes_set_viewed(sh, cf.path, !is_viewed)
	}
	ui_push_parent(&sh.ui, vbtn)
	if is_viewed {
		vic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sh_vi_%d_%d", pane_idx, sec_idx)
		vic.icon = .Check
		vic.icon_size = 12.0
		vic.icon_color = sh.theme.accent_color
		vic.style.size = {ui_px(12.0), ui_px(12.0)}
	}
	vlbl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_sh_vl_%d_%d", pane_idx, sec_idx)
	vlbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Viewed))
	vlbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
	vlbl.style.font = {size_dp = 11.0, weight = is_viewed ? 500 : 400}
	vlbl.style.text_color = (is_viewed || vsig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	ui_pop_parent(&sh.ui) // row
	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_sh_b_%d_%d", pane_idx, sec_idx), true, true)
	ui_pop_parent(&sh.ui) // hdr
	return hdr
}

build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, pane_w: f32 = 0, pane_h: f32 = 0) {
	classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.vcs.changes") : proto.route_home()
	gs_status := proto.store_topic_status(store, .Git_Status)
	gs_error := proto.store_topic_error(store, .Git_Status)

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

	// Connected, no active session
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

	// Subscription failure
	if gs_status == .Failed {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_err_%d", pane_idx),
			.Alert_Circle, sh.theme.status_red,
			shell_tr(sh, .Changes_Load_Failed),
			detail = gs_error,
			retry_topics = {.Git_Status},
			classic_route = classic_target,
		)
		return
	}

	gs_showable := proto.store_topic_showable(store, .Git_Status)

	// Non-repository state
	if gs_showable && store.git_status_state == .No_Repository {
		folder_lbl := len(store.files_root_path) > 0 ? store.files_root_path : shell_tr(sh, .Files_Working_Folder)
		msg := shell_tr_fmt(sh, .Changes_No_Repository, {{key = "folder", value = folder_lbl}})
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_norepo_%d", pane_idx),
			.Git_Branch, sh.theme.text_muted_color,
			msg,
			retry_topics = {.Git_Status},
			classic_route = classic_target,
		)
		return
	}

	// Unavailable state
	if gs_showable && store.git_status_state == .Unavailable {
		is_no_folder := store.git_status_reason == .No_Folder
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_unavail_%d", pane_idx),
			.Alert_Circle, sh.theme.status_yellow,
			shell_tr(sh, is_no_folder ? .Changes_Nowhere : .Changes_Load_Failed),
			detail = is_no_folder ? "" : store.git_status_error,
			retry_topics = {.Git_Status},
			classic_route = classic_target,
		)
		return
	}

	// 1. Branch Header (`36dp` — with C11 Unified/Split segmented control to the left of Refresh)
	hdr := ui_make_box_f(&sh.ui, {}, "##diff_hdr_%d", pane_idx)
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 8.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	bic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_bic_%d", pane_idx)
	bic.icon = .Git_Branch
	bic.icon_size = 14.0
	bic.icon_color = sh.theme.text_muted_color
	bic.style.size = {ui_px(14.0), ui_px(14.0)}

	// B14: Show branch name, or "Detached" when branch is empty and status is ready.
	branch_text := ""
	if len(store.git_branch) > 0 {
		branch_text = store.git_branch
	} else if gs_showable {
		branch_text = shell_tr(sh, .Changes_Detached)
	} else {
		branch_text = shell_tr(sh, .Changes_Title)
	}
	br_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##diff_br_%d", pane_idx)
	br_lbl.text = ui_frame_string(&sh.ui, branch_text)
	br_lbl.style.size = {ui_text_sz(0, 0.5), ui_px(22.0)}
	br_lbl.style.max_size = {260.0, 22.0}
	br_lbl.style.font = {size_dp = 12.0, is_mono = len(store.git_branch) > 0, weight = 500}
	br_lbl.style.text_color = sh.theme.text_color

	if len(store.git_base_branch) > 0 {
		to_lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_to_%d", pane_idx)
		to_lbl.text = ui_frame_string(&sh.ui, fmt.tprintf("→ %s", store.git_base_branch))
		to_lbl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
		to_lbl.style.font = {size_dp = 11.5, is_mono = true}
		to_lbl.style.text_color = sh.theme.text_muted_color
	}

	sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_sp_%d", pane_idx)
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// C11: Unified / Split segmented control (same dimensions as scope control, left of Refresh)
	lseg := ui_make_box_f(&sh.ui, {.Draw_Background}, "##diff_layout_seg_%d", pane_idx)
	lseg.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	lseg.style.direction = .X
	lseg.style.align = {.Start, .Center}
	lseg.style.padding = {2.0, 2.0, 2.0, 2.0}
	lseg.style.gap = 2.0
	lseg.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	lseg.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	ui_push_parent(&sh.ui, lseg)

	layout_items := [2]struct {
		layout: Changes_Diff_Layout,
		key:    I18n_Key,
	}{
		{.Unified, .Changes_Layout_Unified},
		{.Split, .Changes_Layout_Split},
	}
	for li, lidx in layout_items {
		on := sh.changes_layout == li.layout
		bflags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Text}
		if on && !sh.theme.is_dark do bflags += {.Draw_Border}
		b := ui_make_box_f(&sh.ui, bflags, "##diff_layout_%d_%d", pane_idx, lidx)
		b.role = .Button
		b.aria.selected = on
		b.text = ui_frame_string(&sh.ui, shell_tr(sh, li.key))
		b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		b.style.padding = {9.0, 0, 9.0, 0}
		b.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		b.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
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
			shell_set_changes_layout(sh, li.layout)
		}
	}
	ui_pop_parent(&sh.ui) // lseg

	refresh_flags: UI_Box_Flags = gs_status == .Loading ? {.Disabled} : {}
	ref_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##diff_refresh_%d", pane_idx), .Rotate_CCW, shell_tr(sh, .Common_Refresh), 28.0, extra_flags = refresh_flags)
	if ref_sig.clicked {
		shell_request_topic_retry(sh, .Git_Status)
		sh.effects.dirty = true
	}

	cls_sig := ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##diff_classic_%d", pane_idx), .Sparkles, shell_tr(sh, .Classic_Open), 28.0)
	if cls_sig.clicked {
		open_in_classic(sh, store, classic_target)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	// B14: Quiet notice below header when no base branch is found.
	if gs_showable && store.git_status_state == .Normal && len(store.git_base_branch) == 0 {
		nb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##diff_nobase_%d", pane_idx)
		nb.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_No_Base))
		nb.style.size = {ui_pct(1.0, 0.0), ui_px(22.0, 1.0)}
		nb.style.padding = {12.0, 0, 12.0, 4.0}
		nb.style.font = {size_dp = 11.0}
		nb.style.text_color = sh.theme.text_muted_color
	}

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div1_%d", pane_idx), true, true)

	// 2. Scope & Summary Sub-bar (`36dp`, highlighting server's ACTUAL scope per B8!)
	actual_scope := changes_actual_scope(sh, store)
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
		on := actual_scope == sc.scope
		bflags := UI_Box_Flags{.Clickable, .Hoverable, .Draw_Background, .Draw_Text}
		if on && !sh.theme.is_dark do bflags += {.Draw_Border}
		b := ui_make_box_f(&sh.ui, bflags, "##diff_scope_%d_%d", pane_idx, si)
		b.role = .Button
		b.aria.selected = on
		b.text = ui_frame_string(&sh.ui, shell_tr(sh, sc.key))
		b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		b.style.padding = {9.0, 0, 9.0, 0}
		b.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		b.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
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
		if s.clicked && (!on || sh.git_scope != sc.scope || len(sh.git_commit) > 0) {
			shell_set_git_scope(sh, store, sc.scope)
		}
	}
	ui_pop_parent(&sh.ui) // seg

	sp2 := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_sp2_%d", pane_idx)
	sp2.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// B14: File count includes files inside `folders[]`.
	total_files := len(store.git_changed_files)
	tot_add := 0
	tot_del := 0
	for cf in store.git_changed_files {
		tot_add += cf.additions
		tot_del += cf.deletions
	}
	for fl in store.git_changed_folders {
		total_files += fl.files
	}
	if gs_showable && total_files > 0 {
		fc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_fc_%d", pane_idx)
		fc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Changed_One, .Changes_Files_Changed_Other, total_files))
		fc.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		fc.style.font = {size_dp = 11.0}
		fc.style.text_color = sh.theme.text_muted_color

		add_b := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_add_tot_%d", pane_idx)
		add_b.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", tot_add))
		add_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		add_b.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
		add_b.style.text_color = sh.theme.status_green

		del_b := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##diff_del_tot_%d", pane_idx)
		del_b.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", tot_del))
		del_b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		del_b.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
		del_b.style.text_color = sh.theme.status_red
	}
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_div2_%d", pane_idx), true, true)

	// Waiting for initial git.status snapshot
	if proto.store_topic_waiting(store, .Git_Status) {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_load_%d", pane_idx),
			.Clock, sh.theme.accent_color,
			shell_tr(sh, .Common_Loading),
		)
		return
	}

	// Ensure `Changes_State` is synced even if a test injected data directly into store.
	if sh.changes.last_read_seq != store.git_read_seq {
		changes_on_git_status_updated(sh, store)
	}

	many_files := len(store.git_changed_files) > CHANGES_MANY_FILES_LIMIT
	show_left_nav := actual_scope == .Branch || many_files

	// Empty state when there are no files/folders and (in Branch scope) no commits to pick
	if len(store.git_changed_files) == 0 && len(store.git_changed_folders) == 0 && (actual_scope != .Branch || len(store.git_commits) == 0) {
		build_pane_state_view(
			sh, store,
			fmt.tprintf("##changes_empty_%d", pane_idx),
			.Git_Compare, sh.theme.text_muted_color,
			shell_tr(sh, .Changes_No_Changes),
			classic_route = classic_target,
		)
		return
	}

	// Main Body:
	// - Wide (>= 560dp) with Branch or >100 files: 212dp left navigator + right diff viewport.
	// - Narrow (< 560dp) with Branch or >100 files (C15): 32dp collapsible bar on top; when expanded,
	//   navigator renders above diffs capped at 60% of remaining height with its own scroll.
	// - Uncommitted <= 100 files: no navigator, unaffected.
	has_nobase_notice := gs_showable && store.git_status_state == .Normal && len(store.git_base_branch) == 0
	top_chrome_h: f32 = 36.0 + (has_nobase_notice ? 22.0 : 0.0) + 1.0 + 36.0 + 1.0
	eff_pane_w := pane_w > 1.0 ? pane_w : max(sh.win_w * 0.5, 260.0)
	eff_pane_h := pane_h > 1.0 ? pane_h : max(sh.win_h - 60.0, 260.0)
	body_h := max(60.0, eff_pane_h - top_chrome_h)

	is_narrow_nav := show_left_nav && eff_pane_w < CHANGES_NARROW_PANE_W_DP

	body := ui_make_box_f(&sh.ui, {}, "##chg_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = is_narrow_nav ? .Y : .X
	ui_push_parent(&sh.ui, body)

	diff_vp_w := eff_pane_w
	diff_vp_h := body_h

	if is_narrow_nav {
		ch := &sh.changes
		default_open := (many_files && len(ch.many_files_picked) == 0) || len(store.git_changed_files) == 0
		nav_open := ch.narrow_nav_has_choice ? ch.narrow_nav_open : default_open

		// Current selected file or commit label shown on right side of the 32dp bar.
		bar_right_txt := ""
		bar_right_is_path := false
		if len(ch.many_files_picked) > 0 {
			bar_right_txt = ch.many_files_picked
			bar_right_is_path = true
		} else if len(ch.last_picked_file) > 0 {
			bar_right_txt = ch.last_picked_file
			bar_right_is_path = true
		} else if len(store.git_actual_commit) > 0 {
			for cm in store.git_commits {
				if cm.id == store.git_actual_commit {
					bar_right_txt = len(cm.title) > 0 ? cm.title : (len(cm.short) > 0 ? cm.short : cm.id)
					break
				}
			}
			if len(bar_right_txt) == 0 {
				bar_right_txt = store.git_actual_commit
			}
		}

		// 32dp collapsible navigator bar
		nbar := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_nbar_%d", pane_idx)
		nbar.role = .Button
		nbar.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Commits_And_Files))
		nbar.aria.expanded = nav_open
		nbar.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_NARROW_BAR_H_DP, 1.0)}
		nbar.style.direction = .X
		nbar.style.align = {.Start, .Center}
		nbar.style.padding = {12.0, 0, 12.0, 0}
		nbar.style.gap = 6.0
		nbar.style.cursor = .Pointer
		nsig := ui_signal_from_box(&sh.ui, nbar)
		nbar.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06 * nbar.hot_t + 0.05 * nbar.active_t)
		if nsig.clicked {
			ch.narrow_nav_has_choice = true
			ch.narrow_nav_open = !nav_open
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, nbar)

		nic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_nbar_ic_%d", pane_idx)
		nic.icon = nav_open ? .Chevron_Down : .Chevron_Right
		nic.icon_size = 13.0
		nic.icon_color = nsig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
		nic.style.size = {ui_px(14.0), ui_px(14.0)}

		nlbl := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_nbar_l_%d", pane_idx)
		nlbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Commits_And_Files))
		nlbl.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		nlbl.style.font = {size_dp = 11.5, weight = 500}
		nlbl.style.text_color = sh.theme.text_color

		if len(bar_right_txt) > 0 {
			bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_nbar_sp_%d", pane_idx)
			bsp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

			br := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_nbar_r_%d", pane_idx)
			br.text = ui_frame_string(&sh.ui, bar_right_txt)
			br.style.size = {ui_text_sz(0, 0.0), ui_px(18.0)}
			br.style.font = {size_dp = 11.0, is_mono = bar_right_is_path}
			br.style.text_color = sh.theme.text_muted_color
			br.style.text_align = .Center_Right
		}
		ui_pop_parent(&sh.ui) // nbar

		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_nbar_div_%d", pane_idx), true, true)
		avail_below_bar := max(60.0, body_h - CHANGES_NARROW_BAR_H_DP - 1.0)
		diff_vp_h = avail_below_bar

		if nav_open {
			max_nav_h := math.floor(avail_below_bar * 0.60)
			used_nav_h := build_changes_navigator(sh, store, pane_idx, actual_scope == .Branch, eff_pane_w, max_nav_h, is_narrow = true)
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_nav_div_%d", pane_idx), true, true)
			diff_vp_h = max(48.0, avail_below_bar - used_nav_h - 1.0)
		}
	} else if show_left_nav {
		_ = build_changes_navigator(sh, store, pane_idx, actual_scope == .Branch, CHANGES_NAV_WIDTH_DP, body_h, is_narrow = false)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_nav_div_%d", pane_idx), false, true)
		diff_vp_w = max(80.0, eff_pane_w - CHANGES_NAV_WIDTH_DP - 1.0)
	}

	build_changes_diffs_area(sh, store, pane_idx, show_left_nav, many_files, diff_vp_w, diff_vp_h, is_narrow_nav)

	ui_pop_parent(&sh.ui) // body
}

// ============================================================================
// Navigator: Commits (Branch only) + Folded File Tree (B13 + C15 narrow mode)
// ============================================================================

@(private)
build_changes_navigator :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	pane_idx: int,
	show_commits: bool,
	nav_w, nav_max_h: f32,
	is_narrow: bool,
) -> f32 {
	ch := &sh.changes
	// Pre-compute natural content height so narrow mode sizes cleanly up to 60% max height without empty slack.
	changes_sync_file_tree(ch, store)
	n_rows := len(ch.tree_rows)
	tree_total_h: f32 = n_rows > 0 ? ch.tree_y_offsets[n_rows] : 0.0

	est_commits_h: f32 = 0.0
	if show_commits {
		n_commits := len(store.git_commits)
		shown_commits := ch.commits_unfolded ? n_commits : min(n_commits, CHANGES_FOLDED_COMMITS)
		est_commits_h += 30.0 + f32(shown_commits) * 44.0
		if shown_commits < n_commits do est_commits_h += 28.0
		if store.git_commits_cut && shown_commits == n_commits do est_commits_h += 26.0
		est_commits_h += 8.0
	}

	cut_note_h: f32 = 0.0
	if store.git_status_cut {
		cut_txt := shell_tr(sh, .Changes_List_Cut)
		cut_font := UI_Font_Spec{size_dp = 10.5}
		cut_avail_w := max(48.0, nav_w - 12.0 - 16.0)
		cut_lines := ui_wrap_text_lines(&sh.ui, cut_txt, cut_avail_w, cut_font)
		cut_line_h := max(cut_font.size_dp * 1.52, 16.0)
		cut_note_h = f32(max(1, len(cut_lines))) * cut_line_h + 10.0 + 2.0
	}

	natural_h := 12.0 + est_commits_h + tree_total_h + cut_note_h
	actual_nav_h := is_narrow ? min(max(36.0, nav_max_h), max(44.0, natural_h)) : nav_max_h

	nav := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##chg_nav_%d", pane_idx)
	nav.role = .Group
	nav.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Commits_And_Files))
	if is_narrow {
		nav.style.size = {ui_pct(1.0, 0.0), ui_px(actual_nav_h, 1.0)}
	} else {
		nav.style.size = {ui_px(CHANGES_NAV_WIDTH_DP, 1.0), ui_pct(1.0, 0.0)}
	}
	nav.style.direction = .Y
	nav.style.padding = {6.0, 6.0, 6.0, 6.0}
	nav.style.gap = 2.0
	nav.style.edge_fade = {0.0, 12.0, 0.0, 12.0}
	_ = ui_signal_from_box(&sh.ui, nav)
	// D3: Restore left navigator scroll on the first frame it reappears for the same scope/commit.
	if nav.first_frame_touched == sh.ui.frame_index &&
	   ch.has_saved_nav_scroll &&
	   len(ch.range_key) > 0 &&
	   ch.saved_nav_scroll_range_key == ch.range_key {
		nav.scroll.y = ch.saved_nav_scroll_y
		nav.scroll_target.y = ch.saved_nav_scroll_y
	}
	ch.nav_scroll_box = nav
	ui_push_parent(&sh.ui, nav)

	commits_prefix_h: f32 = 0.0

	if show_commits {
		// 1. "All changes" row
		all_sel := len(store.git_actual_commit) == 0
		all_btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_cm_all_%d", pane_idx)
		all_btn.role = .Button
		all_btn.aria.selected = all_sel
		all_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Scope_All_Changes))
		all_btn.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		all_btn.style.direction = .X
		all_btn.style.align = {.Start, .Center}
		all_btn.style.padding = {8.0, 0, 8.0, 0}
		all_btn.style.gap = 6.0
		all_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		all_btn.style.cursor = .Pointer
		asig := ui_signal_from_box(&sh.ui, all_btn)
		all_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, all_sel ? 0.12 : 0.08 * all_btn.hot_t + 0.06 * all_btn.active_t)
		if asig.clicked && (!all_sel || len(sh.git_commit) > 0) {
			shell_set_git_commit(sh, store, "")
		}
		ui_push_parent(&sh.ui, all_btn)
		albl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_cm_all_l_%d", pane_idx)
		albl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Scope_All_Changes))
		albl.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
		albl.style.font = {size_dp = 11.5, weight = all_sel ? 600 : 400}
		albl.style.text_color = (all_sel || asig.hovered) ? sh.theme.text_color : sh.theme.foreground

		acnt := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_cm_all_c_%d", pane_idx)
		acnt.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Commits_Count_One, .Changes_Commits_Count_Other, len(store.git_commits)))
		acnt.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
		acnt.style.font = {size_dp = 10.5}
		acnt.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)
		commits_prefix_h += 30.0

		// 2. Newest 5 commits (or all if unfolded)
		n_commits := len(store.git_commits)
		shown_commits := ch.commits_unfolded ? n_commits : min(n_commits, CHANGES_FOLDED_COMMITS)
		for ci := 0; ci < shown_commits; ci += 1 {
			c := store.git_commits[ci]
			is_sel := len(store.git_actual_commit) > 0 && store.git_actual_commit == c.id
			cb := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_cm_%d_%d", pane_idx, ci)
			cb.role = .Button
			cb.aria.selected = is_sel
			cb.aria.label = ui_frame_string(&sh.ui, len(c.title) > 0 ? c.title : c.short)
			cb.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
			cb.style.direction = .Y
			cb.style.align = {.Start, .Center}
			cb.style.padding = {8.0, 4.0, 8.0, 4.0}
			cb.style.gap = 2.0
			cb.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			cb.style.cursor = .Pointer
			csig := ui_signal_from_box(&sh.ui, cb)
			cb.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.08 * cb.hot_t + 0.06 * cb.active_t)
			if csig.clicked && (!is_sel || sh.git_commit != c.id) {
				shell_set_git_commit(sh, store, c.id)
			}
			ui_push_parent(&sh.ui, cb)

			ct := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_cmt_%d_%d", pane_idx, ci)
			ct.text = ui_frame_string(&sh.ui, c.title)
			ct.style.size = {ui_pct(1.0, 0.0), ui_px(17.0)}
			ct.style.font = {size_dp = 11.5, weight = is_sel ? 500 : 400}
			ct.style.text_color = (is_sel || csig.hovered) ? sh.theme.text_color : sh.theme.foreground

			meta := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_cmm_%d_%d", pane_idx, ci)
			meta.style.size = {ui_pct(1.0, 0.0), ui_px(15.0)}
			meta.style.direction = .X
			meta.style.align = {.Start, .Center}
			meta.style.gap = 4.0
			ui_push_parent(&sh.ui, meta)

			short_str := len(c.short) > 0 ? c.short : c.id
			left_meta := len(c.author) > 0 ? fmt.tprintf("%s · %s", short_str, c.author) : short_str
			ml := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_cmml_%d_%d", pane_idx, ci)
			ml.text = ui_frame_string(&sh.ui, left_meta)
			ml.style.size = {ui_grow(1.0, 0.0), ui_px(15.0)}
			ml.style.font = {size_dp = 10.0, is_mono = len(c.author) == 0}
			ml.style.text_color = sh.theme.text_muted_color

			rel_t := shell_format_relative_time(sh, c.at_ms)
			if len(rel_t) > 0 {
				mr := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_cmmr_%d_%d", pane_idx, ci)
				mr.text = ui_frame_string(&sh.ui, rel_t)
				mr.style.size = {ui_text_sz(0, 1.0), ui_px(15.0)}
				mr.style.font = {size_dp = 10.0}
				mr.style.text_color = sh.theme.text_muted_color
			}
			ui_pop_parent(&sh.ui) // meta
			ui_pop_parent(&sh.ui) // cb
			commits_prefix_h += 44.0
		}

		// 3. "Show all N commits" button
		if shown_commits < n_commits {
			more_btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##chg_cm_more_%d", pane_idx)
			more_btn.role = .Button
			more_btn.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Show_All_Commits_One, .Changes_Show_All_Commits_Other, n_commits))
			more_btn.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			more_btn.style.padding = {8.0, 0, 8.0, 0}
			more_btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			more_btn.style.font = {size_dp = 11.0, weight = 500}
			more_btn.style.text_color = sh.theme.accent_color
			more_btn.style.text_align = .Center_Left
			more_btn.style.cursor = .Pointer
			msig := ui_signal_from_box(&sh.ui, more_btn)
			more_btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * more_btn.hot_t + 0.06 * more_btn.active_t)
			if msig.clicked {
				ch.commits_unfolded = true
				sh.effects.dirty = true
			}
			commits_prefix_h += 28.0
		}

		// 4. `commitsCut` note when all loaded commits are displayed
		if store.git_commits_cut && shown_commits == n_commits {
			cut_n := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##chg_cm_cut_%d", pane_idx)
			cut_n.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Stack_Cut))
			cut_n.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			cut_n.style.padding = {8.0, 4.0, 8.0, 4.0}
			cut_n.style.font = {size_dp = 10.5}
			cut_n.style.text_color = sh.theme.text_muted_color
			commits_prefix_h += 26.0
		}

		// Divider between commits and file tree
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_cm_div_%d", pane_idx), true, true)
		commits_prefix_h += 8.0
	}

	// File tree (virtualized, scroll-clamped before computing visible rows per B1 + C10 cut note height)
	if n_rows > 0 {
		nav_view_h := actual_nav_h > 1.0 ? actual_nav_h : (!rect_is_empty(nav.rect) ? rect_h(nav.rect) : max(sh.win_h - 140.0, 300.0))
		nav_total_h := nav.style.padding[1] + nav.style.padding[3] + commits_prefix_h + tree_total_h + cut_note_h
		max_nav_scroll := max(0.0, nav_total_h - nav_view_h)
		nav.scroll.y = clamp(nav.scroll.y, 0.0, max_nav_scroll)
		nav.scroll_target.y = clamp(nav.scroll_target.y, 0.0, max_nav_scroll)

		vis_y0 := max(0.0, nav.scroll.y - commits_prefix_h)
		vis_y1 := max(vis_y0, (nav.scroll.y + nav_view_h) - commits_prefix_h)
		first_r, last_r := virtual_visible_range(ch.tree_y_offsets[:], vis_y0, vis_y1, overscan = 120.0)

		tree_wrap := ui_make_box_f(&sh.ui, {}, "##chg_ftree_%d", pane_idx)
		tree_wrap.style.size = {ui_pct(1.0, 0.0), ui_px(tree_total_h, 1.0)}
		tree_wrap.style.direction = .Y
		ui_push_parent(&sh.ui, tree_wrap)

		top_h := first_r > 0 ? ch.tree_y_offsets[first_r] : 0.0
		if top_h > 0.5 {
			tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_ft_top_%d", pane_idx)
			tsp.style.size = {ui_pct(1.0, 0.0), ui_px(top_h, 1.0)}
		}

		active_picked := len(ch.many_files_picked) > 0 ? ch.many_files_picked : (ch.jump_active ? ch.jump_target_path : "")

		for ri := first_r; ri < last_r; ri += 1 {
			row := ch.tree_rows[ri]
			pad_l := f32(8 + 12 * row.depth)
			ph := ui_hash_str64(row.path)
			switch row.kind {
			case .Folder:
				fr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_td_%d_%016x", pane_idx, ph)
				fr.role = .Button
				fr.aria.label = ui_frame_string(&sh.ui, row.name)
				fr.aria.expanded = row.is_open
				fr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_TREE_FOLDER_H_DP, 1.0)}
				fr.style.direction = .X
				fr.style.align = {.Start, .Center}
				fr.style.padding = {pad_l, 0, 6.0, 0}
				fr.style.gap = 6.0
				fr.style.border_radius = {5.0, 5.0, 5.0, 5.0}
				fr.style.cursor = .Pointer
				fsig := ui_signal_from_box(&sh.ui, fr)
				fr.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * fr.hot_t + 0.06 * fr.active_t)
				if fsig.clicked {
					if row.path in ch.folders_closed {
						if old_k, _ := delete_key(&ch.folders_closed, row.path); len(old_k) > 0 {
							delete(old_k)
						}
					} else {
						ch.folders_closed[strings.clone(row.path)] = true
					}
					ch.tree_version += 1
					sh.effects.dirty = true
				}
				ui_push_parent(&sh.ui, fr)
				fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_tdi_%d_%d", pane_idx, ri)
				fic.icon = row.is_open ? .Folder_Open : .Folder
				fic.icon_size = 13.0
				fic.icon_color = fsig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
				fic.style.size = {ui_px(13.0), ui_px(13.0)}

				flb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_tdl_%d_%d", pane_idx, ri)
				flb.text = ui_frame_string(&sh.ui, row.name)
				flb.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
				flb.style.font = {size_dp = 11.5}
				flb.style.text_color = fsig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
				ui_pop_parent(&sh.ui)

			case .New_Folder:
				// B14: New folder row stays in tree with file count, NOT clickable.
				nf := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_tnf_%d_%016x", pane_idx, ph)
				nf.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_TREE_FOLDER_H_DP, 1.0)}
				nf.style.direction = .X
				nf.style.align = {.Start, .Center}
				nf.style.padding = {pad_l, 0, 6.0, 0}
				nf.style.gap = 6.0
				ui_push_parent(&sh.ui, nf)

				nfic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_tnfi_%d_%d", pane_idx, ri)
				nfic.icon = .Folder
				nfic.icon_size = 13.0
				nfic.icon_color = sh.theme.status_green
				nfic.style.size = {ui_px(13.0), ui_px(13.0)}

				nflb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_tnfl_%d_%d", pane_idx, ri)
				nflb.text = ui_frame_string(&sh.ui, row.name)
				nflb.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
				nflb.style.font = {size_dp = 11.5}
				nflb.style.text_color = sh.theme.text_muted_color

				nfc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_tnfc_%d_%d", pane_idx, ri)
				nfc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Count_One, .Changes_Files_Count_Other, row.file_count))
				nfc.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
				nfc.style.font = {size_dp = 10.0}
				nfc.style.text_color = sh.theme.text_muted_color
				ui_pop_parent(&sh.ui)

			case .File:
				is_sel := len(active_picked) > 0 && active_picked == row.path
				is_v := ch.viewed[row.path]
				status := (row.file_idx >= 0 && row.file_idx < len(store.git_changed_files)) ? store.git_changed_files[row.file_idx].status : ""
				fr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_tf_%d_%016x", pane_idx, ph)
				fr.role = .Button
				fr.aria.label = ui_frame_string(&sh.ui, row.path)
				fr.aria.selected = is_sel
				fr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_TREE_FILE_H_DP, 1.0)}
				fr.style.direction = .X
				fr.style.align = {.Start, .Center}
				fr.style.padding = {pad_l, 0, 6.0, 0}
				fr.style.gap = 6.0
				fr.style.border_radius = {5.0, 5.0, 5.0, 5.0}
				fr.style.cursor = .Pointer
				fsig := ui_signal_from_box(&sh.ui, fr)
				fr.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, is_sel ? 0.12 : 0.08 * fr.hot_t + 0.06 * fr.active_t)
				if fsig.clicked {
					changes_jump_to_file(sh, store, row.path)
				}
				ui_push_parent(&sh.ui, fr)

				fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_tfi_%d_%d", pane_idx, ri)
				fic.icon = changes_file_icon(status)
				fic.icon_size = 13.0
				fic.icon_color = (is_sel || fsig.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
				fic.style.size = {ui_px(13.0), ui_px(13.0)}

				flb := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_tfl_%d_%d", pane_idx, ri)
				flb.text = ui_frame_string(&sh.ui, row.name)
				flb.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
				flb.style.font = {size_dp = 11.5, weight = is_sel ? 500 : 400}
				flb.style.text_color = (is_sel || fsig.hovered) ? sh.theme.text_color : (is_v ? sh.theme.text_muted_color : sh.theme.foreground)
				ui_pop_parent(&sh.ui)
			}
		}

		bot_h := tree_total_h - ch.tree_y_offsets[last_r]
		if bot_h > 0.5 {
			bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_ft_bot_%d", pane_idx)
			bsp.style.size = {ui_pct(1.0, 0.0), ui_px(bot_h, 1.0)}
		}
		ui_pop_parent(&sh.ui) // tree_wrap
	}

	if store.git_status_cut {
		cn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##chg_ft_cut_%d", pane_idx)
		cn.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_List_Cut))
		cn.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		cn.style.padding = {8.0, 6.0, 8.0, 4.0}
		cn.style.font = {size_dp = 10.5}
		cn.style.text_color = sh.theme.status_yellow
	}

	ui_pop_parent(&sh.ui) // nav
	return actual_nav_h
}

// ============================================================================
// Right / Main Diffs Viewport: Summary List (Uncommitted), Per-File Sections,
// Virtualized Diff Rows, Sticky Header, Scroll Anchor, & Patch Dwell Scheduler
// ============================================================================

@(private)
changes_summary_row_path :: #force_inline proc(store: ^proto.Stream_Store, idx: int) -> (string, bool) {
	nf := len(store.git_changed_files)
	if idx < 0 do return "", false
	if idx < nf do return store.git_changed_files[idx].path, true
	fi := idx - nf
	if fi < len(store.git_changed_folders) do return store.git_changed_folders[fi].path, true
	return "", false
}

@(private)
build_changes_diffs_area :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	pane_idx: int,
	has_left_nav: bool,
	many_files: bool,
	live_vp_w: f32,
	live_vp_h: f32,
	is_narrow: bool = false,
) {
	ch := &sh.changes
	ch.sticky_header_box = nil
	ch.diff_scroll_box = nil

	// Viewport wrapper (clips floating sticky section header cleanly!)
	diff_vp := ui_make_box_f(&sh.ui, {.Clip}, "##chg_dvp_%d", pane_idx)
	diff_vp.style.size = is_narrow ? {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)} : {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	diff_vp.style.direction = .Y
	ui_push_parent(&sh.ui, diff_vp)

	diff_scroll := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##diff_scroll_%d", pane_idx)
	diff_scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	diff_scroll.style.direction = .Y
	diff_scroll.style.padding = {0, 0, 0, 12.0}
	diff_scroll.style.edge_fade = {0.0, 12.0, 0.0, 12.0}
	_ = ui_signal_from_box(&sh.ui, diff_scroll)
	// D3: Restore diff scroller position on the first frame it reappears for the same scope/commit/picked file
	// (before step 3 so same-frame pin, jump, D1 anchor adjustment, and clamping all compose cleanly!).
	if diff_scroll.first_frame_touched == sh.ui.frame_index &&
	   ch.has_saved_diff_scroll &&
	   len(ch.range_key) > 0 &&
	   ch.saved_diff_scroll_range_key == ch.range_key &&
	   ch.saved_diff_scroll_picked == ch.many_files_picked {
		diff_scroll.scroll.y = ch.saved_diff_scroll_y
		diff_scroll.scroll_target.y = ch.saved_diff_scroll_y
	}
	ch.last_diff_scroll_key = diff_scroll.key
	ch.diff_scroll_box = diff_scroll

	// Determine which files are shown as sections in the diff scroller.
	single_mode := false
	displayed_indices := make([dynamic]int, 0, many_files ? 1 : len(store.git_changed_files), context.temp_allocator)
	if len(ch.many_files_picked) > 0 {
		for cf, fi in store.git_changed_files {
			if cf.path == ch.many_files_picked {
				append(&displayed_indices, fi)
				single_mode = true
				break
			}
		}
	}
	if !single_mode && !many_files {
		for _, fi in store.git_changed_files {
			append(&displayed_indices, fi)
		}
	}

	// Exact current-frame viewport size so resize/layout switches resolve in ONE frame (zero 1-frame lag).
	vp_w := live_vp_w > 1.0 ? live_vp_w : (!rect_is_empty(diff_vp.rect) ? rect_w(diff_vp.rect) : max(sh.win_w * 0.5 - (has_left_nav ? CHANGES_NAV_WIDTH_DP : 0.0) - 24.0, 260.0))
	view_h := live_vp_h > 1.0 ? live_vp_h : (!rect_is_empty(diff_scroll.rect) ? rect_h(diff_scroll.rect) : max(sh.win_h - 140.0, 300.0))
	code_font := UI_Font_Spec{size_dp = 12.0, is_mono = true}

	// 1. Compute exact prefix height above sections
	prefix_h: f32 = 0.0
	show_cut_banner := !has_left_nav && store.git_status_cut
	if show_cut_banner do prefix_h += 32.0

	show_all_files_btn := single_mode && !many_files && len(store.git_changed_files) > 0
	if show_all_files_btn do prefix_h += 32.0

	// B12: Uncommitted (no left nav) renders file list inside the same scroller above the sections
	summary_prefix_h := prefix_h
	summary_row_count := 0
	summary_h: f32 = 0.0
	summary_rows_y0: f32 = 0.0
	if !has_left_nav && (len(store.git_changed_files) > 0 || len(store.git_changed_folders) > 0) {
		summary_row_count = len(store.git_changed_files) + len(store.git_changed_folders)
		summary_rows_y0 = summary_prefix_h + 4.0 // flist top padding = 4dp
		summary_h = 4.0 + 4.0 + f32(summary_row_count) * CHANGES_SUMMARY_ROW_H_DP + 1.0 // padding 4 top/bot + divider
		prefix_h += summary_h
	}

	// 2. Compute exact section geometry for EVERY displayed section BEFORE emitting boxes
	metrics := make([]Section_Metric, len(displayed_indices), context.temp_allocator)
	cur_y := prefix_h
	for fi, si in displayed_indices {
		cf := store.git_changed_files[fi]
		is_v := changes_section_is_viewed(ch, cf.path)
		open := changes_section_is_open(ch, cf, single_mode)

		m := Section_Metric{
			file_idx  = fi,
			open      = open,
			is_viewed = is_v,
			y0        = cur_y,
			header_h  = CHANGES_SECTION_HEADER_H_DP,
			num_col_w = CHANGES_GUTTER_OLD_W_DP,
		}
		y := cur_y + m.header_h
		m.body_y0 = y

		if open {
			if len(cf.previous) > 0 {
				m.renamed_h = 24.0
				y += m.renamed_h
			}
			m.rows_y0 = y
			if cf.binary {
				m.show_binary = true
				m.rows_h = 34.0
				y += m.rows_h
			} else {
				pe, has_pe := &ch.patches[cf.path]
				if !has_pe {
					ch.patches[strings.clone(cf.path)] = Patch_Entry{}
					pe = &ch.patches[cf.path]
				}
				if pe.status == .Failed && !pe.has_loaded {
					m.show_failed = true
					m.rows_h = 38.0
					y += m.rows_h
				} else if pe.status == .Failed && pe.has_loaded {
					// Failed reread keeps error visible with Retry
					m.show_failed = true
					m.rows_h = 38.0
					y += m.rows_h
				} else if !pe.has_loaded {
					m.show_loading = true
					m.rows_h = 34.0
					y += m.rows_h
				} else if len(pe.parsed.raw) > CHANGES_LARGE_PATCH_BYTES && !ch.large_shown[cf.path] {
					m.show_large = true
					m.large_kb = max(1, int(math.round(f64(len(pe.parsed.raw)) / 1024.0)))
					m.rows_h = 40.0
					y += m.rows_h
				} else if proto.patch_is_binary(&pe.parsed) {
					m.show_binary = true
					m.rows_h = 34.0
					y += m.rows_h
				} else if len(pe.parsed.rows) == 0 {
					m.show_no_text = true
					m.rows_h = 34.0
					y += m.rows_h
				} else {
					m.num_col_w = changes_patch_num_col_w(&sh.ui, &pe.parsed)
					code_avail_w: f32
					if sh.changes_layout == .Split {
						half_w := max(48.0, (vp_w - 1.0) * 0.5)
						code_avail_w = max(48.0, half_w - m.num_col_w - CHANGES_GUTTER_SIGN_W_DP - 4.0 - 16.0)
					} else {
						gutter_total := 2.0 * m.num_col_w + CHANGES_GUTTER_SIGN_W_DP
						code_avail_w = max(64.0, vp_w - gutter_total - 4.0 - 22.0) // 4dp left pad + 8dp right pad + 14dp scrollbar room
					}
					wc := section_wrap_sync(ch, cf.path, &sh.ui, pe, code_avail_w, code_font, sh.changes_layout)
					wc.num_col_w = m.num_col_w
					m.show_rows = true
					m.rows_h = len(wc.y_offsets) > 0 ? wc.y_offsets[len(wc.y_offsets) - 1] : 0.0
					y += m.rows_h
				}
				if m.show_rows && pe.cut {
					m.cut_h = 28.0
					y += m.cut_h
				}
			}
		}

		m.y1 = y
		metrics[si] = m
		cur_y = y
	}

	// S7-C C6: New-folders notice at end of diffs area whenever `folders` is non-empty (and not in single/many-files mode).
	show_folders_note := !single_mode && !many_files && len(store.git_changed_folders) > 0 && len(displayed_indices) > 0
	folders_note_h: f32 = show_folders_note ? 32.0 : 0.0

	total_content_h := cur_y + folders_note_h + diff_scroll.style.padding[3]
	max_scroll := max(0.0, total_content_h - view_h)

	// 3. Unified same-frame scroll positioning (C3 sticky collapse pin, B12 jump hold, C4 top-row anchor) + clamping!
	if len(ch.pin_section_path) > 0 {
		for m in metrics {
			if store.git_changed_files[m.file_idx].path == ch.pin_section_path {
				target_sy := clamp(m.y0, 0.0, max_scroll)
				diff_scroll.scroll.y = target_sy
				diff_scroll.scroll_target.y = target_sy
				break
			}
		}
		changes_set_owned_str(&ch.pin_section_path, "")
	} else if ch.jump_active && len(ch.jump_target_path) > 0 {
		found_jump := false
		for m in metrics {
			if store.git_changed_files[m.file_idx].path == ch.jump_target_path {
				target_sy := clamp(m.y0, 0.0, max_scroll)
				diff_scroll.scroll.y = target_sy
				diff_scroll.scroll_target.y = target_sy
				found_jump = true
				break
			}
		}
		if !found_jump {
			changes_clear_jump(ch)
		}
	} else if ch.anchor.valid && len(ch.anchor.path) > 0 && diff_scroll.scroll.y > 0.5 {
		if ch.anchor.row_kind == .Summary_Row {
			// E1: Anchored on a row in the Uncommitted summary list (files first, then new folders).
			if summary_row_count > 0 {
				found_idx := -1
				// O(1) fast path on normal scroll/idle/patch-update frames when list has not changed.
				if ch.anchor.content_rev == store.git_read_seq {
					cand := int(ch.anchor.patch_row_idx)
					if p, ok := changes_summary_row_path(store, cand); ok && p == ch.anchor.path {
						found_idx = cand
					}
				}
				if found_idx < 0 {
					for idx in 0 ..< summary_row_count {
						if p, ok := changes_summary_row_path(store, idx); ok && p == ch.anchor.path {
							found_idx = idx
							break
						}
					}
				}
				if found_idx >= 0 {
					new_abs_y0 := summary_rows_y0 + f32(found_idx) * CHANGES_SUMMARY_ROW_H_DP
					delta := new_abs_y0 - ch.anchor.abs_y0
					if abs(delta) > 0.25 {
						diff_scroll.scroll.y = max(0.0, diff_scroll.scroll.y + delta)
						diff_scroll.scroll_target.y = max(0.0, diff_scroll.scroll_target.y + delta)
					}
				} else if len(ch.summary_paths) > 0 {
					// Anchored summary row disappeared: pin the first surviving row that came after it
					// to the viewport top; if none remain after it, stay at the end of the summary list
					// without entering the diff sections.
					old_pos := -1
					for p, pi in ch.summary_paths {
						if p == ch.anchor.path {
							old_pos = pi
							break
						}
					}
					if old_pos >= 0 {
						cur_idx_by_path := make(map[string]int, summary_row_count, context.temp_allocator)
						for idx in 0 ..< summary_row_count {
							if p, ok := changes_summary_row_path(store, idx); ok {
								cur_idx_by_path[p] = idx
							}
						}
						pinned_next := false
						for pi := old_pos + 1; pi < len(ch.summary_paths); pi += 1 {
							if ci, ok := cur_idx_by_path[ch.summary_paths[pi]]; ok {
								target_sy := clamp(summary_rows_y0 + f32(ci) * CHANGES_SUMMARY_ROW_H_DP, 0.0, max_scroll)
								diff_scroll.scroll.y = target_sy
								diff_scroll.scroll_target.y = target_sy
								pinned_next = true
								break
							}
						}
						if !pinned_next {
							last_row_y0 := summary_rows_y0 + f32(summary_row_count - 1) * CHANGES_SUMMARY_ROW_H_DP
							target_sy := clamp(last_row_y0, 0.0, max_scroll)
							diff_scroll.scroll.y = target_sy
							diff_scroll.scroll_target.y = target_sy
						}
					}
				}
			}
		} else {
			found_anchor_sec := false
			for m in metrics {
				if store.git_changed_files[m.file_idx].path != ch.anchor.path do continue
				found_anchor_sec = true
				new_abs_y0 := m.y0
				if ch.anchor.row_kind != .Section_Header && m.show_rows {
					pe := &ch.patches[ch.anchor.path]
					wc := &ch.section_wraps[ch.anchor.path]
					if pe.content_rev == ch.anchor.content_rev && wc.layout == ch.anchor.layout && abs(wc.avail_w - ch.anchor.wrap_w) < 0.5 {
						// O(1) fast path: zero scanning on normal scroll/idle/other-section-load frames!
						new_abs_y0 = m.rows_y0 + ch.anchor.row_y0_in_sec
					} else {
						// Content, width, or layout changed this frame: locate exact mapped row (D1).
						match_pr := int(ch.anchor.patch_row_idx)
						if pe.content_rev != ch.anchor.content_rev {
							if ch.anchor.mapped_rev == pe.content_rev {
								match_pr = ch.anchor.mapped_row_idx
							} else if len(pe.parsed.rows) > 0 {
								match_pr = clamp(match_pr, 0, len(pe.parsed.rows) - 1)
							} else {
								match_pr = -1
							}
						} else if match_pr >= len(pe.parsed.rows) {
							match_pr = len(pe.parsed.rows) - 1
						}
						if match_pr >= 0 {
							vri := changes_visual_row_for_patch_idx(wc, u32(match_pr))
							if vri >= 0 && vri < len(wc.y_offsets) {
								new_abs_y0 = m.rows_y0 + wc.y_offsets[vri]
							}
						}
					}
				}
				delta := new_abs_y0 - ch.anchor.abs_y0
				if abs(delta) > 0.25 {
					diff_scroll.scroll.y = max(0.0, diff_scroll.scroll.y + delta)
					diff_scroll.scroll_target.y = max(0.0, diff_scroll.scroll_target.y + delta)
				}
				break
			}
			if !found_anchor_sec && len(ch.displayed_paths) > 0 && len(metrics) > 0 {
				// D5: The anchored file disappeared (committed/reverted). Pin the first surviving file
				// that came after it to the top of the viewport; if none remain after it, scroll to bottom.
				old_pos := -1
				for p, pi in ch.displayed_paths {
					if p == ch.anchor.path {
						old_pos = pi
						break
					}
				}
				if old_pos >= 0 {
					metric_by_path := make(map[string]int, len(metrics), context.temp_allocator)
					for m, mi in metrics {
						metric_by_path[store.git_changed_files[m.file_idx].path] = mi
					}
					pinned_next := false
					for pi := old_pos + 1; pi < len(ch.displayed_paths); pi += 1 {
						if mi, ok := metric_by_path[ch.displayed_paths[pi]]; ok {
							target_sy := clamp(metrics[mi].y0, 0.0, max_scroll)
							diff_scroll.scroll.y = target_sy
							diff_scroll.scroll_target.y = target_sy
							pinned_next = true
							break
						}
					}
					if !pinned_next {
						diff_scroll.scroll.y = max_scroll
						diff_scroll.scroll_target.y = max_scroll
					}
				}
			}
		}
	}

	// D5: Record current displayed file order only when the list or mode changes (0 work on normal scroll frames).
	if ch.displayed_paths_read_seq != store.git_read_seq ||
	   ch.displayed_paths_single != single_mode ||
	   len(ch.displayed_paths) != len(displayed_indices) {
		changes_clear_displayed_paths(ch)
		for fi in displayed_indices {
			append(&ch.displayed_paths, strings.clone(store.git_changed_files[fi].path))
		}
		ch.displayed_paths_read_seq = store.git_read_seq
		ch.displayed_paths_single = single_mode
	}

	// E1: Record current summary list row order only when list changes (0 work on normal scroll frames).
	if summary_row_count == 0 {
		if len(ch.summary_paths) > 0 || ch.summary_paths_read_seq != 0 {
			changes_clear_summary_paths(ch)
		}
	} else if ch.summary_paths_read_seq != store.git_read_seq || len(ch.summary_paths) != summary_row_count {
		changes_clear_summary_paths(ch)
		for cf in store.git_changed_files {
			append(&ch.summary_paths, strings.clone(cf.path))
		}
		for fl in store.git_changed_folders {
			append(&ch.summary_paths, strings.clone(fl.path))
		}
		ch.summary_paths_read_seq = store.git_read_seq
	}

	// Clamp BEFORE computing sticky header, anchor, and visible rows (B1 + C3 + C4)!
	diff_scroll.scroll.y = clamp(diff_scroll.scroll.y, 0.0, max_scroll)
	diff_scroll.scroll_target.y = clamp(diff_scroll.scroll_target.y, 0.0, max_scroll)
	scroll_y := diff_scroll.scroll.y

	// 4. Find sticky header section (`sec_y0 < scroll_y && scroll_y < sec_y1`) (B11 + C3)
	sticky_si := -1
	sticky_y: f32 = 0.0
	for m, si in metrics {
		if m.y0 < scroll_y && scroll_y < m.y1 {
			sticky_si = si
			rem := m.y1 - scroll_y
			if rem < CHANGES_SECTION_HEADER_H_DP {
				sticky_y = rem - CHANGES_SECTION_HEADER_H_DP
			}
			break
		}
	}
	if sticky_si >= 0 && sticky_si < len(metrics) {
		changes_set_owned_str(&ch.sticky_section_path, store.git_changed_files[metrics[sticky_si].file_idx].path)
	} else {
		changes_set_owned_str(&ch.sticky_section_path, "")
	}
	// Suppress top edge fade while opaque sticky header covers the top edge (C10).
	diff_scroll.style.edge_fade[1] = sticky_si >= 0 ? 0.0 : 12.0

	// 5. Capture top-row scroll anchor for next frame in O(log N) time (C4 + E1).
	changes_clear_anchor(ch)
	if scroll_y > 0.5 {
		sticky_bottom: f32 = sticky_si >= 0 ? max(0.0, CHANGES_SECTION_HEADER_H_DP + sticky_y) : 0.0
		probe_y := scroll_y + sticky_bottom
		if probe_y < prefix_h {
			// E1: Top is above diff sections. If inside the summary list (below top banner/button
			// and 4dp top padding), anchor that summary row in O(1); if on banner/button above the
			// list, leave anchor cleared so scroll position stays unchanged.
			if summary_row_count > 0 && probe_y >= summary_rows_y0 {
				row_idx := clamp(int((probe_y - summary_rows_y0 + 0.01) / CHANGES_SUMMARY_ROW_H_DP), 0, summary_row_count - 1)
				if apath, ok := changes_summary_row_path(store, row_idx); ok {
					ch.anchor.valid = true
					changes_set_owned_str(&ch.anchor.path, apath)
					ch.anchor.row_kind = .Summary_Row
					ch.anchor.abs_y0 = summary_rows_y0 + f32(row_idx) * CHANGES_SUMMARY_ROW_H_DP
					ch.anchor.content_rev = store.git_read_seq
					ch.anchor.patch_row_idx = u32(row_idx)
				}
			}
		} else if len(metrics) > 0 {
			// Binary search first section with `m.y1 > probe_y`
			lo_s := 0
			hi_s := len(metrics)
			for lo_s < hi_s {
				mid := lo_s + (hi_s - lo_s) / 2
				if metrics[mid].y1 <= probe_y {
					lo_s = mid + 1
				} else {
					hi_s = mid
				}
			}
			if lo_s < len(metrics) {
				m := metrics[lo_s]
				apath := store.git_changed_files[m.file_idx].path
				ch.anchor.valid = true
				changes_set_owned_str(&ch.anchor.path, apath)
				if m.show_rows && probe_y >= m.rows_y0 && probe_y < m.rows_y0 + m.rows_h {
					pe := &ch.patches[apath]
					wc := &ch.section_wraps[apath]
					if len(wc.rows) > 0 && len(wc.y_offsets) == len(wc.rows) + 1 {
						rel_y := clamp(probe_y - m.rows_y0, 0.0, max(0.0, m.rows_h - 0.1))
						r_lo := 0
						r_hi := len(wc.rows) - 1
						for r_lo < r_hi {
							mid := r_lo + (r_hi - r_lo) / 2
							if wc.y_offsets[mid + 1] <= rel_y {
								r_lo = mid + 1
							} else {
								r_hi = mid
							}
						}
						// Step back to first visual row of this logical patch row so wrapped lines anchor cleanly!
						vr0 := wc.rows[r_lo]
						pri := (wc.layout == .Split && vr0.kind == .Line && !vr0.has_left && vr0.has_right) ? vr0.right_row_idx : vr0.patch_row_idx
						for r_lo > 0 {
							prev := wc.rows[r_lo - 1]
							prev_pri := (wc.layout == .Split && prev.kind == .Line && !prev.has_left && prev.has_right) ? prev.right_row_idx : prev.patch_row_idx
							if prev_pri != pri do break
							r_lo -= 1
						}
						ch.anchor.row_kind = wc.rows[r_lo].kind == .Hunk ? .Hunk : .Line
						ch.anchor.row_y0_in_sec = wc.y_offsets[r_lo]
						ch.anchor.abs_y0 = m.rows_y0 + wc.y_offsets[r_lo]
						ch.anchor.content_rev = pe.content_rev
						ch.anchor.wrap_w = wc.avail_w
						ch.anchor.layout = wc.layout
						ch.anchor.patch_row_idx = pri
						ch.anchor.mapped_rev = pe.content_rev
						ch.anchor.mapped_row_idx = int(pri)
					} else {
						ch.anchor.row_kind = .Section_Header
						ch.anchor.abs_y0 = m.y0
					}
				} else {
					ch.anchor.row_kind = .Section_Header
					ch.anchor.abs_y0 = m.y0
				}
			}
		}
	}

	// 6. Update near-viewport flags, 150ms dwell timers, and dispatch up to 4 concurrent `git.patch` calls (B10 + C10)!
	near_lo := scroll_y - view_h
	near_hi := scroll_y + 2.0 * view_h
	now_s := sh.last_now_s

	// Mark all patches not near first; visible/near open non-binary sections set `near_now = true`.
	for _, &pe in ch.patches {
		pe.near_now = false
		pe.near_in_viewport = false
	}
	for m in metrics {
		cf := store.git_changed_files[m.file_idx]
		if !m.open || cf.binary do continue
		pe, has_pe := &ch.patches[cf.path]
		if !has_pe do continue
		is_near := m.y1 >= near_lo && m.y0 <= near_hi
		if is_near {
			pe.near_now = true
			in_vp := m.y0 < scroll_y + view_h && m.y1 > scroll_y
			pe.near_in_viewport = in_vp
			if in_vp {
				// Top-to-bottom within viewport (0 for section crossing top edge).
				pe.near_dist = max(0.0, m.y0 - scroll_y)
			} else if m.y1 <= scroll_y {
				pe.near_dist = scroll_y - m.y1
			} else {
				pe.near_dist = m.y0 - (scroll_y + view_h)
			}
			needs := !pe.has_loaded || pe.loaded_read_seq < store.git_read_seq
			if needs && pe.status != .Loading && pe.status != .Queued && pe.status != .Failed {
				if !pe.has_near_since {
					pe.near_since_s = now_s
					pe.has_near_since = true
				}
				if now_s + 1e-4 >= pe.near_since_s + CHANGES_DWELL_S {
					pe.status = .Queued
					pe.want_read_seq = store.git_read_seq
				}
			}
		} else {
			pe.has_near_since = false
			pe.near_since_s = 0
			if pe.status == .Queued {
				pe.status = pe.has_loaded ? .Ready : .Idle
			}
		}
	}
	// Reset dwell for sections that became closed/collapsed or disappeared from metrics.
	for _, &pe in ch.patches {
		if !pe.near_now {
			pe.has_near_since = false
			pe.near_since_s = 0
			if pe.status == .Queued {
				pe.status = pe.has_loaded ? .Ready : .Idle
			}
		}
	}
	_ = changes_dispatch_queued_patches(sh, store)
	changes_refresh_dwell_deadline(sh, store)

	// 7. Emit diff_scroll children
	ui_push_parent(&sh.ui, diff_scroll)

	if show_cut_banner {
		build_pane_notice_banner(sh, fmt.tprintf("##diff_cut_%d", pane_idx), shell_tr(sh, .Changes_List_Cut), sh.theme.status_yellow)
	}

	if show_all_files_btn {
		ab := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_all_files_%d", pane_idx)
		ab.role = .Button
		ab.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_All_Files))
		ab.style.size = {ui_children_sum(1.0), ui_px(26.0, 1.0)}
		ab.style.direction = .X
		ab.style.align = {.Center, .Center}
		ab.style.padding = {10.0, 3.0, 10.0, 3.0}
		ab.style.gap = 4.0
		ab.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		ab.style.cursor = .Pointer
		asig := ui_signal_from_box(&sh.ui, ab)
		ab.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * ab.hot_t + 0.06 * ab.active_t)
		if asig.clicked {
			changes_set_owned_str(&ch.many_files_picked, "")
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, ab)
		aic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_af_ic_%d", pane_idx)
		aic.icon = .Chevron_Left
		aic.icon_size = 13.0
		aic.icon_color = sh.theme.text_muted_color
		aic.style.size = {ui_px(13.0), ui_px(13.0)}
		al := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_af_l_%d", pane_idx)
		al.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_All_Files))
		al.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
		al.style.font = {size_dp = 11.5}
		al.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
	}

	// B12: Uncommitted flat summary list (inside the same scroller; replaced by spacer when scrolled offscreen)
	if summary_row_count > 0 && scroll_y > prefix_h + 120.0 {
		fsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##diff_flist_sp_%d", pane_idx)
		fsp.style.size = {ui_pct(1.0, 0.0), ui_px(summary_h, 1.0)}
	} else if summary_row_count > 0 {
		flist := ui_make_box_f(&sh.ui, {}, "##diff_flist_%d", pane_idx)
		flist.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		flist.style.direction = .Y
		flist.style.padding = {8.0, 4.0, 8.0, 4.0}
		ui_push_parent(&sh.ui, flist)

		for cf, fi in store.git_changed_files {
			is_v := ch.viewed[cf.path]
			ph := ui_hash_str64(cf.path)
			fr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##df_row_%d_%016x", pane_idx, ph)
			fr.role = .Button
			fr.aria.label = ui_frame_string(&sh.ui, cf.path)
			fr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SUMMARY_ROW_H_DP, 1.0)}
			fr.style.direction = .X
			fr.style.align = {.Start, .Center}
			fr.style.padding = {8.0, 0, 8.0, 0}
			fr.style.gap = 8.0
			fr.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			fr.style.cursor = .Pointer
			fs := ui_signal_from_box(&sh.ui, fr)
			fr.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08 * fr.hot_t + 0.06 * fr.active_t)
			if fs.clicked {
				changes_jump_to_file(sh, store, cf.path)
			}
			ui_push_parent(&sh.ui, fr)

			fic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_ic_%d_%d", pane_idx, fi)
			fic.icon = changes_file_icon(cf.status)
			fic.icon_size = 13.5
			fic.icon_color = fs.hovered ? sh.theme.text_color : sh.theme.text_muted_color
			fic.style.size = {ui_px(14.0), ui_px(14.0)}

			// C10: PathText in flat summary list — muted folder, truncates folder before filename.
			fp_font := UI_Font_Spec{size_dp = 11.5}
			fp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_p_%d_%d", pane_idx, fi)
			fp.text = ui_frame_string(&sh.ui, cf.path)
			fp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fp.style.font = fp_font
			fp_name_col := fs.hovered ? sh.theme.text_color : (is_v ? sh.theme.text_muted_color : sh.theme.foreground)
			changes_attach_path_draw(sh, fp, cf.path, fp_font, sh.theme.text_muted_color, fp_name_col)

			// B12: NO status badge on summary list rows; +add −del omitted for binary.
			if !cf.binary {
				if cf.additions > 0 {
					fa := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_a_%d_%d", pane_idx, fi)
					fa.text = ui_frame_string(&sh.ui, fmt.tprintf("+%d", cf.additions))
					fa.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
					fa.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
					fa.style.text_color = sh.theme.status_green
				}
				if cf.deletions > 0 {
					fd := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_d_%d_%d", pane_idx, fi)
					fd.text = ui_frame_string(&sh.ui, fmt.tprintf("−%d", cf.deletions))
					fd.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
					fd.style.font = {size_dp = 11.0, is_mono = true, weight = 600}
					fd.style.text_color = sh.theme.status_red
				}
			}
			ui_pop_parent(&sh.ui)
		}

		for fl, fli in store.git_changed_folders {
			flr := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_fld_%d_%d", pane_idx, fli)
			flr.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SUMMARY_ROW_H_DP, 1.0)}
			flr.style.direction = .X
			flr.style.align = {.Start, .Center}
			flr.style.padding = {8.0, 0, 8.0, 0}
			flr.style.gap = 8.0
			ui_push_parent(&sh.ui, flr)

			flic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##df_flic_%d_%d", pane_idx, fli)
			flic.icon = .Folder
			flic.icon_size = 13.5
			flic.icon_color = sh.theme.status_green
			flic.style.size = {ui_px(14.0), ui_px(14.0)}

			flp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_flp_%d_%d", pane_idx, fli)
			flp.text = ui_frame_string(&sh.ui, fl.path)
			flp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			flp.style.font = {size_dp = 11.5}
			flp.style.text_color = sh.theme.text_muted_color

			flc := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##df_flc_%d_%d", pane_idx, fli)
			flc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Changes_Files_Count_One, .Changes_Files_Count_Other, fl.files))
			flc.style.size = {ui_text_sz(0, 1.0), ui_px(18.0)}
			flc.style.font = {size_dp = 10.5}
			flc.style.text_color = sh.theme.text_muted_color
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##diff_flist_div_%d", pane_idx), true, true)
	}

	// Many-files empty right side prompt (B13), new-folders Classic note (C6), or zero-changes note in Branch scope
	if len(displayed_indices) == 0 {
		if many_files && !single_mode {
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##chg_many_%d", pane_idx),
				.File_Text, sh.theme.text_muted_color,
				shell_tr(sh, .Changes_Many_Files),
			)
		} else if len(store.git_changed_folders) > 0 {
			// S7-C C6: Never claim "No changes" when new folders with many files exist!
			classic_target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.vcs.changes") : proto.route_home()
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##chg_folders_only_%d", pane_idx),
				.Folder, sh.theme.text_muted_color,
				shell_tr(sh, .Changes_Folders_Classic_Note),
				classic_route = classic_target,
			)
		} else {
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##chg_nochanges_%d", pane_idx),
				.Git_Compare, sh.theme.text_muted_color,
				shell_tr(sh, .Changes_No_Changes),
			)
		}
		ui_pop_parent(&sh.ui) // diff_scroll
		ui_pop_parent(&sh.ui) // diff_vp
		return
	}

	// 7. Virtualize sections: only build sections overlapping `[scroll_y - 120, scroll_y + view_h + 120]`!
	overscan: f32 = 120.0
	vis_top := max(0.0, scroll_y - overscan)
	vis_bot := scroll_y + view_h + overscan

	// Find first and last visible section via binary search
	first_si := len(metrics)
	{
		lo := 0
		hi := len(metrics)
		for lo < hi {
			mid := lo + (hi - lo) / 2
			if metrics[mid].y1 <= vis_top {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		first_si = lo
	}
	last_si := first_si
	{
		lo := first_si
		hi := len(metrics)
		for lo < hi {
			mid := lo + (hi - lo) / 2
			if metrics[mid].y0 < vis_bot {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		last_si = lo
	}

	if first_si > 0 {
		sp_top_h := metrics[first_si].y0 - prefix_h
		if sp_top_h > 0.5 {
			tsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sec_sp_t_%d", pane_idx)
			tsp.style.size = {ui_pct(1.0, 0.0), ui_px(sp_top_h, 1.0)}
		}
	}

	add_bg := color_with_alpha(sh.theme.status_green, sh.theme.is_dark ? 0.13 : 0.11)
	del_bg := color_with_alpha(sh.theme.status_red, sh.theme.is_dark ? 0.12 : 0.10)

	for si := first_si; si < last_si; si += 1 {
		m := metrics[si]
		cf := store.git_changed_files[m.file_idx]
		ph := ui_hash_str64(cf.path)

		// Header: if sticky, put an inert 32dp spacer in flow; the single interactive header floats at end of `diff_scroll`!
		if si == sticky_si {
			hsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sh_ph_%d_%d", pane_idx, si)
			hsp.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SECTION_HEADER_H_DP, 1.0)}
		} else {
			_ = build_changes_section_header(sh, store, cf, pane_idx, si, m.open, m.is_viewed, single_mode, false, 0, max_scroll > 0.5)
		}

		if !m.open do continue

		if m.renamed_h > 0 {
			rn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_rn_%d_%d", pane_idx, si)
			rn.text = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Changes_Renamed_From, {{key = "path", value = cf.previous}}))
			rn.style.size = {ui_pct(1.0, 0.0), ui_px(m.renamed_h, 1.0)}
			rn.style.padding = {12.0, 0, 12.0, 0}
			rn.style.font = {size_dp = 11.0}
			rn.style.text_color = sh.theme.text_muted_color
			rn.style.text_align = .Center_Left
		}

		if m.show_binary {
			bn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_bin_%d_%d", pane_idx, si)
			bn.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Binary))
			bn.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			bn.style.padding = {12.0, 0, 12.0, 0}
			bn.style.font = {size_dp = 11.5}
			bn.style.text_color = sh.theme.text_muted_color
			bn.style.text_align = .Center_Left
		} else if m.show_loading {
			ld := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_ld_%d_%d", pane_idx, si)
			ld.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Loading))
			ld.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			ld.style.padding = {12.0, 0, 12.0, 0}
			ld.style.font = {size_dp = 11.5}
			ld.style.text_color = sh.theme.text_muted_color
			ld.style.text_align = .Center_Left
		} else if m.show_failed {
			pe := &ch.patches[cf.path]
			frow := ui_make_box_f(&sh.ui, {}, "##chg_fl_%d_%d", pane_idx, si)
			frow.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			frow.style.direction = .X
			frow.style.align = {.Start, .Center}
			frow.style.padding = {12.0, 0, 12.0, 0}
			frow.style.gap = 8.0
			ui_push_parent(&sh.ui, frow)
			el := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_fle_%d_%d", pane_idx, si)
			el.text = ui_frame_string(&sh.ui, len(pe.error_msg) > 0 ? pe.error_msg : shell_tr(sh, .Changes_Diff_Load_Failed))
			el.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			el.style.font = {size_dp = 11.5}
			el.style.text_color = sh.theme.status_red
			rsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##chg_flr_%d_%016x", pane_idx, ph), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
			if rsig.clicked {
				changes_retry_patch(sh, store, cf.path)
			}
			ui_pop_parent(&sh.ui)
		} else if m.show_large {
			lrow := ui_make_box_f(&sh.ui, {}, "##chg_lg_%d_%d", pane_idx, si)
			lrow.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			lrow.style.direction = .X
			lrow.style.align = {.Start, .Center}
			lrow.style.padding = {12.0, 0, 12.0, 0}
			lrow.style.gap = 10.0
			ui_push_parent(&sh.ui, lrow)
			ll := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_lgl_%d_%d", pane_idx, si)
			ll.text = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Changes_Large_Diff, {{key = "size", value = fmt.tprintf("%d", m.large_kb)}}))
			ll.style.size = {ui_text_sz(0, 0.5), ui_px(20.0)}
			ll.style.font = {size_dp = 11.5}
			ll.style.text_color = sh.theme.text_muted_color
			ssig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##chg_lgb_%d_%016x", pane_idx, ph), shell_tr(sh, .Changes_Show_Diff), .None, .Secondary, .Small)
			if ssig.clicked {
				if _, ok := ch.large_shown[cf.path]; !ok {
					ch.large_shown[strings.clone(cf.path)] = true
				} else {
					ch.large_shown[cf.path] = true
				}
				sh.effects.dirty = true
			}
			ui_pop_parent(&sh.ui)
		} else if m.show_no_text {
			nt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_nt_%d_%d", pane_idx, si)
			nt.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_No_Text_Change))
			nt.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			nt.style.padding = {12.0, 0, 12.0, 0}
			nt.style.font = {size_dp = 11.5}
			nt.style.text_color = sh.theme.text_muted_color
			nt.style.text_align = .Center_Left
		} else if m.show_rows {
			pe := &ch.patches[cf.path]
			wc := &ch.section_wraps[cf.path]

			vlist := ui_make_box_f(&sh.ui, {}, "##chg_vl_%d_%016x", pane_idx, ph)
			vlist.style.size = {ui_pct(1.0, 0.0), ui_px(m.rows_h, 1.0)}
			vlist.style.direction = .Y
			append(&sh.sel_targets, Sel_Target{
				kind             = .Diff_Viewer,
				region           = .Diff,
				scroll_box       = diff_scroll,
				content_box      = vlist,
				layer            = ui_top_layer(&sh.ui),
				pane_idx         = pane_idx,
				diff_file_path   = ui_frame_string(&sh.ui, cf.path),
				diff_patch       = &pe.parsed,
				diff_wrap        = wc,
				diff_content_rev = pe.content_rev,
				diff_range_key   = ui_frame_string(&sh.ui, ch.range_key),
				diff_gutter_w    = 2.0 * m.num_col_w + CHANGES_GUTTER_SIGN_W_DP,
				diff_layout      = wc.layout,
				diff_num_col_w   = m.num_col_w,
				code_font        = code_font,
			})

			// Virtualize rows INSIDE this section against `[scroll_y - m.rows_y0, scroll_y + view_h - m.rows_y0]`!
			sec_vis_y0 := max(0.0, scroll_y - m.rows_y0)
			sec_vis_y1 := max(sec_vis_y0, (scroll_y + view_h) - m.rows_y0)
			r_first, r_last := virtual_visible_range(wc.y_offsets[:], sec_vis_y0, sec_vis_y1, overscan = 120.0)

			empty_half_bg := color_with_alpha(sh.theme.surface_color, 0.4)

			ui_push_parent(&sh.ui, vlist)
			if r_first > 0 {
				rtsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_rt_%d_%d", pane_idx, si)
				rtsp.style.size = {ui_pct(1.0, 0.0), ui_px(wc.y_offsets[r_first], 1.0)}
			}

			for vri := r_first; vri < r_last; vri += 1 {
				vr := wc.rows[vri]
				row_h := wc.y_offsets[vri + 1] - wc.y_offsets[vri]
				switch vr.kind {
				case .Hunk:
					pr := pe.parsed.rows[vr.patch_row_idx]
					sec_txt := proto.patch_row_text(&pe.parsed, pr)
					hunk_lbl := len(sec_txt) > 0 ? fmt.tprintf("@@ -%d +%d @@ %s", pr.old_line, pr.new_line, sec_txt) : fmt.tprintf("@@ -%d +%d @@", pr.old_line, pr.new_line)
					hk := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_hk_%d_%d_%d", pane_idx, si, vri)
					hk.text = ui_frame_string(&sh.ui, hunk_lbl)
					hk.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
					hk.style.padding = {12.0, 0, 12.0, 0}
					hk.style.background_color = color_with_alpha(sh.theme.accent_color, 0.07)
					hk.style.font = {size_dp = 11.0, is_mono = true}
					hk.style.text_color = sh.theme.text_muted_color
					hk.style.text_align = .Center_Left

				case .Line:
					if wc.layout == .Split {
						// S7-C C13: Two equal halves separated by a 1dp center hairline divider.
						pair_row := ui_make_box_f(&sh.ui, {}, "##chg_sp_%d_%d_%d", pane_idx, si, vri)
						pair_row.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
						pair_row.style.direction = .X
						pair_row.style.align = {.Start, .Stretch}
						ui_push_parent(&sh.ui, pair_row)

						for side_i in 0 ..< 2 {
							if side_i == 1 {
								cdiv := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##chg_sd_%d_%d_%d", pane_idx, si, vri)
								cdiv.style.size = {ui_px(1.0, 1.0), ui_px(row_h, 1.0)}
								cdiv.style.background_color = sh.theme.hairline_color
							}
							is_left := side_i == 0
							has_side := is_left ? vr.has_left : vr.has_right
							half := ui_make_box_f(&sh.ui, {.Draw_Background, .Clip}, "##chg_shf_%d_%d_%d_%d", pane_idx, si, vri, side_i)
							half.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
							half.style.direction = .X
							half.style.align = {.Start, .Center}
							if !has_side {
								half.style.background_color = empty_half_bg
								continue
							}

							side_row_idx := is_left ? vr.patch_row_idx : vr.right_row_idx
							pr := pe.parsed.rows[side_row_idx]
							half.style.background_color = pr.change == .Add ? add_bg : (pr.change == .Remove ? del_bg : Color{})
							ui_push_parent(&sh.ui, half)

							has_seg := is_left ? vr.left_has_seg : vr.right_has_seg
							is_f := is_left ? vr.is_first : vr.right_is_first
							is_l := is_left ? vr.is_last : vr.right_is_last
							s0 := is_left ? vr.seg_start : vr.right_seg_start
							s1 := is_left ? vr.seg_end : vr.right_seg_end

							lnum := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_sn_%d_%d_%d_%d", pane_idx, si, vri, side_i)
							if is_f && has_seg {
								if is_left && pr.has_old {
									lnum.text = ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.old_line))
								} else if !is_left && pr.has_new {
									lnum.text = ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.new_line))
								}
							}
							lnum.style.size = {ui_px(m.num_col_w, 1.0), ui_px(row_h, 1.0)}
							lnum.style.padding = {0, 0, 10.0, 0}
							lnum.style.font = {size_dp = 10.5, is_mono = true}
							lnum.style.text_color = sh.theme.line_number_color
							lnum.style.text_align = .Center_Right

							pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_spm_%d_%d_%d_%d", pane_idx, si, vri, side_i)
							pm.text = (is_f && has_seg) ? (pr.change == .Add ? "+" : (pr.change == .Remove ? "−" : " ")) : " "
							pm.style.size = {ui_px(CHANGES_GUTTER_SIGN_W_DP, 1.0), ui_px(row_h, 1.0)}
							pm.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
							pm.style.text_color = pr.change == .Add ? sh.theme.status_green : (pr.change == .Remove ? sh.theme.status_red : sh.theme.text_muted_color)
							pm.style.text_align = .Center

							if has_seg {
								full_txt := changes_strip_cr(proto.patch_row_text(&pe.parsed, pr))
								seg_txt := (s1 > s0 && int(s1) <= len(full_txt)) ? full_txt[s0:s1] : ""
								cd := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_scd_%d_%d_%d_%d", pane_idx, si, vri, side_i)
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
									diff_side      = is_left ? .Left : .Right,
									diff_file_path = ui_frame_string(&sh.ui, cf.path),
									diff_row       = side_row_idx,
									line_rel_start = s0,
									line_rel_end   = s1,
									full_line_len  = len(full_txt),
									no_newline_end = pr.no_newline && is_l,
								}
								cd.custom_draw = code_line_custom_draw
								cd.custom_user = cd_draw
							} else {
								// Continuation padding when opposite half wrapped onto more visual lines.
								csp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_scp_%d_%d_%d_%d", pane_idx, si, vri, side_i)
								csp.style.size = {ui_grow(1.0, 0.0), ui_px(row_h, 1.0)}
							}
							ui_pop_parent(&sh.ui) // half
						}
						ui_pop_parent(&sh.ui) // pair_row
						continue
					}

					pr := pe.parsed.rows[vr.patch_row_idx]
					ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##chg_ln_%d_%d_%d", pane_idx, si, vri)
					ln.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
					ln.style.direction = .X
					ln.style.align = {.Start, .Center}
					ln.style.background_color = pr.change == .Add ? add_bg : (pr.change == .Remove ? del_bg : Color{})
					ui_push_parent(&sh.ui, ln)

					lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_lo_%d_%d_%d", pane_idx, si, vri)
					lo.text = (vr.is_first && pr.has_old) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.old_line)) : ""
					lo.style.size = {ui_px(m.num_col_w, 1.0), ui_px(row_h, 1.0)}
					lo.style.padding = {0, 0, 10.0, 0}
					lo.style.font = {size_dp = 10.5, is_mono = true}
					lo.style.text_color = sh.theme.line_number_color
					lo.style.text_align = .Center_Right

					lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_lnw_%d_%d_%d", pane_idx, si, vri)
					lnew.text = (vr.is_first && pr.has_new) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.new_line)) : ""
					lnew.style.size = {ui_px(m.num_col_w, 1.0), ui_px(row_h, 1.0)}
					lnew.style.padding = {0, 0, 10.0, 0}
					lnew.style.font = {size_dp = 10.5, is_mono = true}
					lnew.style.text_color = sh.theme.line_number_color
					lnew.style.text_align = .Center_Right

					pm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_pm_%d_%d_%d", pane_idx, si, vri)
					pm.text = vr.is_first ? (pr.change == .Add ? "+" : (pr.change == .Remove ? "−" : " ")) : " "
					pm.style.size = {ui_px(CHANGES_GUTTER_SIGN_W_DP, 1.0), ui_px(row_h, 1.0)}
					pm.style.font = {size_dp = 11.5, is_mono = true, weight = 600}
					pm.style.text_color = pr.change == .Add ? sh.theme.status_green : (pr.change == .Remove ? sh.theme.status_red : sh.theme.text_muted_color)
					pm.style.text_align = .Center

					full_txt := changes_strip_cr(proto.patch_row_text(&pe.parsed, pr))
					seg_txt := (vr.seg_end > vr.seg_start && int(vr.seg_end) <= len(full_txt)) ? full_txt[vr.seg_start:vr.seg_end] : ""
					cd := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_cd_%d_%d_%d", pane_idx, si, vri)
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
						diff_side      = .Unified,
						diff_file_path = ui_frame_string(&sh.ui, cf.path),
						diff_row       = vr.patch_row_idx,
						line_rel_start = vr.seg_start,
						line_rel_end   = vr.seg_end,
						full_line_len  = len(full_txt),
						no_newline_end = pr.no_newline && vr.is_last,
					}
					cd.custom_draw = code_line_custom_draw
					cd.custom_user = cd_draw
					ui_pop_parent(&sh.ui)
				}
			}

			r_bot_h := m.rows_h - wc.y_offsets[r_last]
			if r_bot_h > 0.5 {
				rbsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_rb_%d_%d", pane_idx, si)
				rbsp.style.size = {ui_pct(1.0, 0.0), ui_px(r_bot_h, 1.0)}
			}
			ui_pop_parent(&sh.ui) // vlist
		}

		if m.cut_h > 0 {
			cn := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_cut_%d_%d", pane_idx, si)
			cn.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Patch_Cut))
			cn.style.size = {ui_pct(1.0, 0.0), ui_px(m.cut_h, 1.0)}
			cn.style.padding = {12.0, 0, 12.0, 0}
			cn.style.font = {size_dp = 11.0}
			cn.style.text_color = sh.theme.status_yellow
			cn.style.text_align = .Center_Left
		}
	}

	if last_si < len(metrics) {
		sp_bot_h := cur_y - metrics[last_si].y0
		if sp_bot_h > 0.5 {
			bsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sec_sp_b_%d", pane_idx)
			bsp.style.size = {ui_pct(1.0, 0.0), ui_px(sp_bot_h, 1.0)}
		}
	}

	// S7-C C6: New-folders Classic notice at the tail of the diffs list when folders are present.
	if show_folders_note {
		fn_box := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_folders_tail_%d", pane_idx)
		fn_box.text = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Folders_Classic_Note))
		fn_box.style.size = {ui_pct(1.0, 0.0), ui_px(folders_note_h, 1.0)}
		fn_box.style.padding = {12.0, 4.0, 12.0, 4.0}
		fn_box.style.font = {size_dp = 11.5}
		fn_box.style.text_color = sh.theme.text_muted_color
		fn_box.style.text_align = .Center_Left
	}

	// 8. Floating sticky header (C10: last child of `diff_scroll` on LAYER_MAIN so its opaque background
	//    covers 100% width while `diff_scroll`'s scrollbar draws ON TOP and stays interactive!).
	if sticky_si >= 0 && sticky_si < len(metrics) {
		sm := metrics[sticky_si]
		scf := store.git_changed_files[sm.file_idx]
		shdr := build_changes_section_header(sh, store, scf, pane_idx, sticky_si, sm.open, sm.is_viewed, single_mode, true, sticky_y, max_scroll > 0.5)
		ch.sticky_header_box = shdr
	}

	ui_pop_parent(&sh.ui) // diff_scroll
	ui_pop_parent(&sh.ui) // diff_vp
}
