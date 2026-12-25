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

	near_since_s:    f64,  // valid when `has_near_since` is true
	has_near_since:  bool,
	near_dist:       f32, // distance from viewport center (smaller = higher priority)
	near_now:        bool,
}

Section_Visual_Row_Kind :: enum u8 {
	Hunk = 0,
	Line,
}

Section_Visual_Row :: struct {
	kind:          Section_Visual_Row_Kind,
	patch_row_idx: u32,
	seg_start:     u32, // byte offset within the line's text (0..len)
	seg_end:       u32,
	is_first:      bool,
	is_last:       bool,
}

Section_Wrap_Cache :: struct {
	valid:       bool,
	content_rev: u64,
	avail_w:     f32,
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
	show_rows:     bool,
	show_large:    bool,
	show_binary:   bool,
	show_no_text:  bool,
	show_loading:  bool,
	show_failed:   bool,
	large_kb:      int,
}

Changes_State :: struct {
	session_id:            string, // owned

	// Per-session remembered UI state (persists across scope switches, cleared on session switch)
	viewed:                map[string]bool,
	opened:                map[string]bool,
	large_shown:           map[string]bool,
	folders_closed:        map[string]bool,
	commits_unfolded:      bool,

	// Current range/read state
	last_read_seq:         u64,
	range_key:             string, // owned
	many_files_picked:     string, // owned

	// On-demand patch cache & scheduler
	patches:               map[string]Patch_Entry,
	section_wraps:         map[string]Section_Wrap_Cache,
	total_wrap_count:      u64,
	dwell_deadline_s:      f64, // cached earliest 150ms dwell deadline (0 = none)

	// Jump hold (clicking a file in summary list / tree keeps it at top until user scrolls)
	jump_active:           bool,
	jump_target_path:      string, // owned

	// Scroll anchor for same-frame height-change stability above viewport
	has_anchor:            bool,
	anchor_path:           string, // owned
	anchor_sec_y0:         f32,
	last_diff_scroll_key:  UI_Key,
	last_diff_scroll_rect: Rect,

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
	ch.has_anchor = false
	changes_set_owned_str(&ch.anchor_path, "")
	ch.anchor_sec_y0 = 0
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
	changes_set_owned_str(&ch.many_files_picked, "")
	changes_free_patches(ch)
	ch.dwell_deadline_s = 0
	changes_clear_jump(ch)
	changes_clear_anchor(ch)
	ch.last_diff_scroll_key = {}
	ch.last_diff_scroll_rect = {}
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
	// B12: Expand collapsed section; keep "Viewed" state untouched!
	if !ch.viewed[path] {
		changes_set_opened(sh, path, true)
	}
	if many {
		changes_set_owned_str(&ch.many_files_picked, path)
		changes_clear_jump(ch)
		changes_clear_anchor(ch)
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

@(private)
changes_compute_range_key :: proc(store: ^proto.Stream_Store, allocator := context.temp_allocator) -> string {
	if store == nil || store.git_status_state != .Normal || !store.git_has_range {
		return ""
	}
	return fmt.aprintf(
		"%s\x1f%s\x1f%s\x1f%s\x1f%s",
		store.git_status_session,
		store.git_machine,
		store.git_root,
		store.git_range_from,
		store.git_range_to,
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
		path: string,
		dist: f32,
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
		append(&cands, Candidate{path = k, dist = pe.near_dist})
	}
	if len(cands) == 0 do return 0

	// Priority: closest to viewport first, deterministic tiebreak by path.
	slice.sort_by(cands[:], proc(a, b: Candidate) -> bool {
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
changes_handle_scroll_key :: proc(sh: ^Shell, store: ^proto.Stream_Store, key_id: Key_Id) -> bool {
	if sh == nil || store == nil || store.route_kind != .Coding_Session do return false
	vp := panes_visible(&sh.panes, sh.win_w)
	if !(.Changes in vp.mask) do return false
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

	new_rk := changes_compute_range_key(store, context.temp_allocator)
	if new_rk != ch.range_key {
		// Range/scope/commit/repo changed: drop old patches & jump/anchor state.
		changes_set_owned_str(&ch.range_key, new_rk)
		changes_free_patches(ch)
		ch.dwell_deadline_s = 0
		changes_set_owned_str(&ch.many_files_picked, "")
		for k in ch.large_shown do delete(k)
		clear(&ch.large_shown)
		changes_clear_jump(ch)
		changes_clear_anchor(ch)
		if ch.last_diff_scroll_key.u64 != 0 {
			if sb, ok := sh.ui.box_cache[ch.last_diff_scroll_key]; ok && sb != nil {
				sb.scroll.y = 0
				sb.scroll_target.y = 0
			}
		}
		return
	}

	// Same range reread (B10): keep existing diffs on screen; prune removed files; re-read nearby sections.
	present := make(map[string]bool, len(store.git_changed_files), context.temp_allocator)
	for cf in store.git_changed_files {
		present[cf.path] = true
	}

	if len(ch.many_files_picked) > 0 && !(ch.many_files_picked in present) {
		changes_set_owned_str(&ch.many_files_picked, "")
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

	// Mark remaining entries for the new read_seq. Nearby loaded sections queue immediately so refreshes
	// don't wait another 150ms; far-away sections stay idle until scrolled near.
	for k, &pe in ch.patches {
		pe.want_read_seq = store.git_read_seq
		if cf, ok := changes_find_file(store, k); ok && cf.binary {
			pe.status = .Idle
			changes_set_owned_str(&pe.latest_call_id, "")
			continue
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
	if !ok || pe.latest_call_id != call_id do return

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
		return
	}

	changes_set_owned_str(&pe.latest_call_id, "")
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
		proto.parsed_patch_destroy(&pe.parsed)
		pe.parsed = proto.parse_patch(patch_text, clone_raw = true)
		pe.has_loaded = true
		pe.cut = patch_cut
		pe.raw_hash = new_hash
		pe.raw_len = new_len
		pe.content_rev += 1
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

	valid := session_id == store.active_session_id &&
		pe.req_session == store.active_session_id &&
		pe.req_machine == store.git_machine &&
		pe.req_root == store.git_root &&
		pe.req_from == store.git_range_from &&
		pe.req_to == store.git_range_to &&
		pe.req_path == path
	if !valid {
		return
	}

	changes_set_owned_str(&pe.latest_call_id, "")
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
section_wrap_sync :: proc(
	ch: ^Changes_State,
	path: string,
	ctx: ^UI_Context,
	pe: ^Patch_Entry,
	avail_w: f32,
	font: UI_Font_Spec,
) -> ^Section_Wrap_Cache {
	wc, ok := &ch.section_wraps[path]
	if !ok {
		ch.section_wraps[strings.clone(path)] = Section_Wrap_Cache{}
		wc = &ch.section_wraps[path]
	}
	clamped_w := math.round(max(avail_w, 48.0))
	if wc.valid &&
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
	spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)

	y: f32 = 0.0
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
			if len(txt) == 0 {
				append(&wc.rows, Section_Visual_Row{
					kind          = .Line,
					patch_row_idx = u32(ri),
					is_first      = true,
					is_last       = true,
				})
				y += CHANGES_CODE_ROW_H_DP
				append(&wc.y_offsets, y)
			} else if fits, is_ascii := ascii_line_fits_cached(ctx, txt, clamped_w, &cache); is_ascii && fits {
				append(&wc.rows, Section_Visual_Row{
					kind          = .Line,
					patch_row_idx = u32(ri),
					seg_start     = 0,
					seg_end       = u32(len(txt)),
					is_first      = true,
					is_last       = true,
				})
				y += CHANGES_CODE_ROW_H_DP
				append(&wc.y_offsets, y)
			} else {
				clear(&spans)
				ui_wrap_para_spans(ctx, txt, clamped_w, font, &cache, &spans)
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

// Emits a single file section header (`32dp`) — used both inline and when floating sticky at top!
@(private)
build_changes_section_header :: proc(
	sh: ^Shell,
	cf: proto.Git_Changed_File,
	pane_idx, sec_idx: int,
	open, is_viewed, single_mode, is_sticky: bool,
	sticky_y, sticky_w: f32,
) {
	ph := ui_hash_str64(cf.path)
	hdr_flags := UI_Box_Flags{.Draw_Background}
	if is_sticky {
		hdr_flags += {.Float_X, .Float_Y, .Mouse_Sink}
		ui_push_layer(&sh.ui, LAYER_MAIN + 1)
	}
	defer if is_sticky {
		ui_pop_layer(&sh.ui)
	}
	hdr := ui_make_box_f(&sh.ui, hdr_flags, "##chg_shdr_%d_%016x", pane_idx, ph)
	if is_sticky {
		hdr.float_pos = {0.0, sticky_y}
		hdr.style.size = {ui_px(sticky_w, 1.0), ui_px(CHANGES_SECTION_HEADER_H_DP, 1.0)}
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
	row.style.padding = {12.0, 0, 12.0, 0}
	row.style.gap = 8.0
	ui_push_parent(&sh.ui, row)

	// Collapse / expand chevron button
	chev_btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_sh_c_%d_%016x", pane_idx, ph)
	chev_btn.role = .Button
	chev_btn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, open ? .Common_Collapse : .Common_Expand))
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

	// Monospace file path
	plbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##chg_sh_p_%d_%d", pane_idx, sec_idx)
	plbl.text = ui_frame_string(&sh.ui, cf.path)
	plbl.style.size = {ui_text_sz(0, 0.2), ui_px(20.0)}
	plbl.style.font = {size_dp = 11.5, is_mono = true}
	plbl.style.text_color = is_viewed ? sh.theme.text_muted_color : sh.theme.text_color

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

	// Viewed toggle button (`22dp`, radius 4)
	vbtn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##chg_sh_v_%d_%016x", pane_idx, ph)
	vbtn.role = .Button
	vbtn.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Viewed))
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
}

build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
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

	// 1. Branch Header (`36dp` — NO Unified/Split toggle in S7-B!)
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

	// Main Split Body: optional 212dp left navigator + right diff viewport
	body := ui_make_box_f(&sh.ui, {}, "##chg_body_%d", pane_idx)
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	if show_left_nav {
		build_changes_navigator(sh, store, pane_idx, actual_scope == .Branch)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##chg_nav_div_%d", pane_idx), false, true)
	}

	build_changes_diffs_area(sh, store, pane_idx, show_left_nav, many_files)

	ui_pop_parent(&sh.ui) // body
}

// ============================================================================
// Left Navigator (`212dp`): Commits (Branch only) + Folded File Tree (B13)
// ============================================================================

@(private)
build_changes_navigator :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int, show_commits: bool) {
	ch := &sh.changes
	nav := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##chg_nav_%d", pane_idx)
	nav.role = .Group
	nav.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Changes_Commits_And_Files))
	nav.style.size = {ui_px(CHANGES_NAV_WIDTH_DP, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .Y
	nav.style.padding = {6.0, 6.0, 6.0, 6.0}
	nav.style.gap = 2.0
	nav.style.edge_fade = {0.0, 12.0, 0.0, 12.0}
	_ = ui_signal_from_box(&sh.ui, nav)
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

	// File tree (virtualized, scroll-clamped before computing visible rows per B1)
	changes_sync_file_tree(ch, store)
	n_rows := len(ch.tree_rows)
	if n_rows > 0 {
		tree_total_h := ch.tree_y_offsets[n_rows]
		nav_view_h := !rect_is_empty(nav.rect) ? rect_h(nav.rect) : max(sh.win_h - 140.0, 300.0)
		nav_total_h := nav.style.padding[1] + nav.style.padding[3] + commits_prefix_h + tree_total_h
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
}

// ============================================================================
// Right / Main Diffs Viewport: Summary List (Uncommitted), Per-File Sections,
// Virtualized Diff Rows, Sticky Header, Scroll Anchor, & Patch Dwell Scheduler
// ============================================================================

@(private)
build_changes_diffs_area :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	pane_idx: int,
	has_left_nav: bool,
	many_files: bool,
) {
	ch := &sh.changes

	// Viewport wrapper (clips floating sticky section header cleanly!)
	diff_vp := ui_make_box_f(&sh.ui, {.Clip}, "##chg_dvp_%d", pane_idx)
	diff_vp.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	diff_vp.style.direction = .Y
	ui_push_parent(&sh.ui, diff_vp)

	diff_scroll := ui_make_box_f(&sh.ui, {.Clip, .Scroll_Y}, "##diff_scroll_%d", pane_idx)
	diff_scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	diff_scroll.style.direction = .Y
	diff_scroll.style.padding = {0, 0, 0, 12.0}
	diff_scroll.style.edge_fade = {0.0, 12.0, 0.0, 12.0}
	_ = ui_signal_from_box(&sh.ui, diff_scroll)
	ch.last_diff_scroll_key = diff_scroll.key
	ch.last_diff_scroll_rect = diff_scroll.rect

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

	// Code line width for wrapping
	vp_rect_was_empty := rect_is_empty(diff_vp.rect)
	vp_w := !vp_rect_was_empty ? rect_w(diff_vp.rect) : max(sh.win_w * 0.5 - (has_left_nav ? CHANGES_NAV_WIDTH_DP : 0.0) - 24.0, 260.0)
	view_h := !rect_is_empty(diff_scroll.rect) ? rect_h(diff_scroll.rect) : max(sh.win_h - 140.0, 300.0)
	code_font := UI_Font_Spec{size_dp = 12.0, is_mono = true}
	code_avail_w := max(64.0, vp_w - CHANGES_GUTTER_TOTAL_W_DP - 4.0 - 22.0) // 4dp left pad + 8dp right pad + 14dp scrollbar room

	// 1. Compute exact prefix height above sections
	prefix_h: f32 = 0.0
	show_cut_banner := !has_left_nav && store.git_status_cut
	if show_cut_banner do prefix_h += 32.0

	show_all_files_btn := single_mode && !many_files && len(store.git_changed_files) > 0
	if show_all_files_btn do prefix_h += 32.0

	// B12: Uncommitted (no left nav) renders file list inside the same scroller above the sections
	summary_row_count := 0
	if !has_left_nav && (len(store.git_changed_files) > 0 || len(store.git_changed_folders) > 0) {
		summary_row_count = len(store.git_changed_files) + len(store.git_changed_folders)
		prefix_h += 4.0 + 4.0 + f32(summary_row_count) * CHANGES_SUMMARY_ROW_H_DP + 1.0 // padding 4 top/bot + divider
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
					wc := section_wrap_sync(ch, cf.path, &sh.ui, pe, code_avail_w, code_font)
					m.show_rows = true
					m.rows_h = len(wc.y_offsets) > 0 ? wc.y_offsets[len(wc.y_offsets) - 1] : 0.0
					y += m.rows_h
					if vp_rect_was_empty && len(wc.rows) > 0 {
						sh.effects.dirty = true
					}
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

	total_content_h := cur_y + diff_scroll.style.padding[3]
	max_scroll := max(0.0, total_content_h - view_h)

	// 3. Same-frame jump hold OR above-viewport height-change anchoring + scroll clamping (B1/B11/B12)!
	if ch.jump_active && len(ch.jump_target_path) > 0 {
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
	} else if ch.has_anchor && len(ch.anchor_path) > 0 && diff_scroll.scroll.y > 0.5 {
		for m in metrics {
			if store.git_changed_files[m.file_idx].path == ch.anchor_path {
				delta := m.y0 - ch.anchor_sec_y0
				if abs(delta) > 0.25 {
					diff_scroll.scroll.y = max(0.0, diff_scroll.scroll.y + delta)
					diff_scroll.scroll_target.y = max(0.0, diff_scroll.scroll_target.y + delta)
				}
				break
			}
		}
	}

	// Clamp BEFORE computing visible rows & sticky header (B1)!
	diff_scroll.scroll.y = clamp(diff_scroll.scroll.y, 0.0, max_scroll)
	diff_scroll.scroll_target.y = clamp(diff_scroll.scroll_target.y, 0.0, max_scroll)
	scroll_y := diff_scroll.scroll.y

	// Update scroll anchor for next frame (section currently at or just above viewport top).
	changes_clear_anchor(ch)
	if scroll_y > 0.5 && len(metrics) > 0 {
		for m in metrics {
			if m.y1 > scroll_y {
				ch.has_anchor = true
				changes_set_owned_str(&ch.anchor_path, store.git_changed_files[m.file_idx].path)
				ch.anchor_sec_y0 = m.y0
				break
			}
		}
	}

	// 4. Update near-viewport flags, 150ms dwell timers, and dispatch up to 4 concurrent `git.patch` calls (B10)!
	near_lo := scroll_y - view_h
	near_hi := scroll_y + 2.0 * view_h
	vp_center := scroll_y + view_h * 0.5
	now_s := sh.last_now_s

	// Mark all patches not near first; visible/near open non-binary sections set `near_now = true`.
	for _, &pe in ch.patches {
		pe.near_now = false
	}
	for m in metrics {
		cf := store.git_changed_files[m.file_idx]
		if !m.open || cf.binary do continue
		pe, has_pe := &ch.patches[cf.path]
		if !has_pe do continue
		is_near := m.y1 >= near_lo && m.y0 <= near_hi
		if is_near {
			pe.near_now = true
			sec_mid := (m.y0 + m.y1) * 0.5
			if m.y0 <= scroll_y + view_h && m.y1 >= scroll_y {
				pe.near_dist = abs(sec_mid - vp_center) * 0.25 // directly in viewport beats offscreen near
			} else {
				pe.near_dist = abs(sec_mid - vp_center) + view_h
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

	// 5. Find sticky header section (`sec_y0 < scroll_y && scroll_y < sec_y1`) (B11)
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

	// 6. Emit diff_scroll children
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

	// B12: Uncommitted flat summary list (inside the same scroller)
	if summary_row_count > 0 {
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

			fp := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##df_p_%d_%d", pane_idx, fi)
			fp.text = ui_frame_string(&sh.ui, cf.path)
			fp.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			fp.style.font = {size_dp = 11.5}
			fp.style.text_color = fs.hovered ? sh.theme.text_color : (is_v ? sh.theme.text_muted_color : sh.theme.foreground)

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

	// Many-files empty right side prompt (B13) or zero-changes note in Branch scope
	if len(displayed_indices) == 0 {
		if many_files && !single_mode {
			build_pane_state_view(
				sh, store,
				fmt.tprintf("##chg_many_%d", pane_idx),
				.File_Text, sh.theme.text_muted_color,
				shell_tr(sh, .Changes_Many_Files),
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

		// Header: if sticky, put an inert 32dp spacer in flow; the single interactive header floats in `diff_vp` below!
		if si == sticky_si {
			hsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_sh_ph_%d_%d", pane_idx, si)
			hsp.style.size = {ui_pct(1.0, 0.0), ui_px(CHANGES_SECTION_HEADER_H_DP, 1.0)}
		} else {
			build_changes_section_header(sh, cf, pane_idx, si, m.open, m.is_viewed, single_mode, false, 0, 0)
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
				code_font        = code_font,
			})

			// Virtualize rows INSIDE this section against `[scroll_y - m.rows_y0, scroll_y + view_h - m.rows_y0]`!
			sec_vis_y0 := max(0.0, scroll_y - m.rows_y0)
			sec_vis_y1 := max(sec_vis_y0, (scroll_y + view_h) - m.rows_y0)
			r_first, r_last := virtual_visible_range(wc.y_offsets[:], sec_vis_y0, sec_vis_y1, overscan = 120.0)

			ui_push_parent(&sh.ui, vlist)
			if r_first > 0 {
				rtsp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##chg_rt_%d_%d", pane_idx, si)
				rtsp.style.size = {ui_pct(1.0, 0.0), ui_px(wc.y_offsets[r_first], 1.0)}
			}

			for vri := r_first; vri < r_last; vri += 1 {
				vr := wc.rows[vri]
				row_h := wc.y_offsets[vri + 1] - wc.y_offsets[vri]
				pr := pe.parsed.rows[vr.patch_row_idx]
				switch vr.kind {
				case .Hunk:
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
					ln := ui_make_box_f(&sh.ui, {.Draw_Background}, "##chg_ln_%d_%d_%d", pane_idx, si, vri)
					ln.style.size = {ui_pct(1.0, 0.0), ui_px(row_h, 1.0)}
					ln.style.direction = .X
					ln.style.align = {.Start, .Center}
					ln.style.background_color = pr.change == .Add ? add_bg : (pr.change == .Remove ? del_bg : Color{})
					ui_push_parent(&sh.ui, ln)

					lo := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_lo_%d_%d_%d", pane_idx, si, vri)
					lo.text = (vr.is_first && pr.has_old) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.old_line)) : ""
					lo.style.size = {ui_px(CHANGES_GUTTER_OLD_W_DP, 1.0), ui_px(row_h, 1.0)}
					lo.style.padding = {0, 0, 10.0, 0}
					lo.style.font = {size_dp = 10.5, is_mono = true}
					lo.style.text_color = sh.theme.line_number_color
					lo.style.text_align = .Center_Right

					lnew := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##chg_lnw_%d_%d_%d", pane_idx, si, vri)
					lnew.text = (vr.is_first && pr.has_new) ? ui_frame_string(&sh.ui, fmt.tprintf("%d", pr.new_line)) : ""
					lnew.style.size = {ui_px(CHANGES_GUTTER_NEW_W_DP, 1.0), ui_px(row_h, 1.0)}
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

	ui_pop_parent(&sh.ui) // diff_scroll

	// 8. Floating sticky header (single interactive & a11y instance, pinned to top of `diff_vp`!)
	if sticky_si >= 0 && sticky_si < len(metrics) {
		sm := metrics[sticky_si]
		scf := store.git_changed_files[sm.file_idx]
		// Leave room for the scrollbar on the right edge when content overflows.
		sb_w: f32 = max_scroll > 0.5 ? 12.0 : 0.0
		sticky_w := max(80.0, vp_w - sb_w)
		build_changes_section_header(sh, scf, pane_idx, sticky_si, sm.open, sm.is_viewed, single_mode, true, sticky_y, sticky_w)
	}

	ui_pop_parent(&sh.ui) // diff_vp
}
