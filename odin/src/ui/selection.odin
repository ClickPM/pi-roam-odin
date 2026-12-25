package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import ime "../ime"
import proto "../proto"

// S5-D (D6, D7, D8, D9, D11): Content-coordinate text selection, mouse interaction
// (drag deadzone, word/paragraph multi-click, Shift+Click, edge auto-scroll, link-drag suppression),
// width-independent copy & fenced-code quote extraction, and accent selection highlight drawing.

SEL_DRAG_THRESHOLD_DP :: f32(3.0)
SEL_EMPTY_LINE_W_DP   :: f32(6.0)
SEL_AUTOSCROLL_MIN_V  :: f32(60.0)
SEL_AUTOSCROLL_MAX_V  :: f32(1200.0)
SEL_AUTOSCROLL_GAIN   :: f32(6.0)

Selection_Region :: enum u8 {
	None = 0,
	Transcript,
	File,
	Diff,
}

Transcript_Part :: enum u8 {
	User_Text      = 0,
	Thinking       = 1,
	Assistant_Body = 2,
	Tool_Body      = 3,
}

Sel_Drag_Granularity :: enum u8 {
	Char = 0,
	Word,
	Paragraph_Or_Line,
}

Diff_Side :: enum u8 {
	Unified = 0,
	Left,
	Right,
}

Selection_Pos :: struct {
	// Transcript coordinates
	entry_id:    string, // owned in persistent `Content_Selection` fields
	entry_idx:   int,    // cached index; re-resolved by `entry_id` during validation
	part:        Transcript_Part,
	block_idx:   int,    // 0 for plain-wrap parts; block index in Markdown for `.Assistant_Body`
	byte_offset: int,    // byte offset in block `plain_text` / entry text (Transcript) or source line (File/Diff)

	// File coordinates (1-based source line number + line-relative `byte_offset`)
	file_line:   u32,

	// Diff coordinates (row index in `Parsed_Patch.rows` + line-relative `byte_offset` + side for Split)
	diff_row:    u32,
	diff_side:   Diff_Side,
}

Sel_Target_Kind :: enum u8 {
	Md_Body = 0,
	Plain_Wrap,
	File_Viewer,
	Diff_Viewer,
}

Sel_Target :: struct {
	kind:        Sel_Target_Kind,
	region:      Selection_Region,
	scroll_box:  ^UI_Box,
	content_box: ^UI_Box,
	layer:       i32,
	// Transcript metadata
	entry_id:    string, // frame-arena string
	entry_idx:   int,
	part:        Transcript_Part,
	md_fd:       ^Md_Body_Frame_Data,
	plain_fd:    ^Plain_Wrap_Frame_Data,
	// File / Diff metadata
	pane_idx:         int,
	file_cache:       ^Virtual_File_Cache,
	diff_file_path:   string, // frame-arena string
	diff_patch:       ^proto.Parsed_Patch,
	diff_wrap:        ^Section_Wrap_Cache,
	diff_content_rev: u64,
	diff_range_key:   string,              // frame-arena string
	diff_gutter_w:    f32,                 // S7-C C10: per-file gutter width (min 90dp for Unified)
	diff_layout:      Changes_Diff_Layout, // S7-C C14: Unified vs Split hit-testing
	diff_num_col_w:   f32,                 // S7-C C14: per-side line-number width in Split
	code_font:        UI_Font_Spec,
}

Content_Selection :: struct {
	active:             bool,
	region:             Selection_Region,
	anchor:             Selection_Pos,
	focus:              Selection_Pos,

	has_caret_anchor:   bool,
	caret_region:       Selection_Region,
	caret_anchor:       Selection_Pos,

	dragging:           bool,
	pending_press:      bool,
	press_in_selection: bool,
	press_pos:          Vec2,
	press_region:       Selection_Region,
	press_content_pos:  Selection_Pos,

	granularity:        Sel_Drag_Granularity,
	anchor_lo:          Selection_Pos,
	anchor_hi:          Selection_Pos,

	// E2: Clock-driven edge auto-scroll state (independent of pointer event rate)
	autoscroll_active:  bool,
	autoscroll_last_s:  f64,

	// Scope & invalidation stamps (D6 / S7-B B14)
	session_id:         string,
	file_path:          string,
	file_rev:           u64,
	diff_path:          string, // owned
	diff_content_rev:   u64,
	diff_range_key:     string, // owned
	press_diff_path:    string, // owned
	caret_diff_path:    string, // owned
	selected_hash:      u64,
	selected_len:       int,
	validated_sig:      u64,
}

Code_Line_Draw_Data :: struct {
	sh:             ^Shell,
	is_diff:        bool,
	diff_side:      Diff_Side, // S7-C C14: Unified / Left / Right
	file_line:      u32,
	diff_file_path: string, // frame-arena string
	diff_row:       u32,
	line_rel_start: u32, // byte offset of this visual segment within its source line
	line_rel_end:   u32,
	full_line_len:  int,
	no_newline_end: bool,
}

@(private)
selection_pos_destroy :: proc(p: ^Selection_Pos) {
	if len(p.entry_id) > 0 {
		delete(p.entry_id)
		p.entry_id = ""
	}
	p^ = {}
}

@(private)
selection_pos_assign :: proc(dst: ^Selection_Pos, src: Selection_Pos) {
	if dst.entry_id == src.entry_id && len(dst.entry_id) > 0 {
		saved := dst.entry_id
		dst^ = src
		dst.entry_id = saved
		return
	}
	if len(dst.entry_id) > 0 {
		delete(dst.entry_id)
	}
	dst^ = src
	dst.entry_id = len(src.entry_id) > 0 ? strings.clone(src.entry_id) : ""
}

content_selection_destroy :: proc(sel: ^Content_Selection) {
	selection_pos_destroy(&sel.anchor)
	selection_pos_destroy(&sel.focus)
	selection_pos_destroy(&sel.caret_anchor)
	selection_pos_destroy(&sel.press_content_pos)
	selection_pos_destroy(&sel.anchor_lo)
	selection_pos_destroy(&sel.anchor_hi)
	if len(sel.session_id) > 0 do delete(sel.session_id)
	if len(sel.file_path) > 0 do delete(sel.file_path)
	if len(sel.diff_path) > 0 do delete(sel.diff_path)
	if len(sel.diff_range_key) > 0 do delete(sel.diff_range_key)
	if len(sel.press_diff_path) > 0 do delete(sel.press_diff_path)
	if len(sel.caret_diff_path) > 0 do delete(sel.caret_diff_path)
	sel^ = {}
}

@(private)
sel_set_owned_str :: proc(dst: ^string, src: string) {
	if dst^ == src do return
	if len(dst^) > 0 {
		delete(dst^)
		dst^ = ""
	}
	if len(src) > 0 {
		dst^ = strings.clone(src)
	}
}

shell_set_selection_range :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	region: Selection_Region,
	anchor: Selection_Pos,
	focus: Selection_Pos,
	diff_file_path: string = "",
) {
	shell_clear_selection(sh)
	if region == .None || store == nil do return
	sel := &sh.selection
	sel.region = region
	if region == .Diff && len(diff_file_path) > 0 {
		sel_set_owned_str(&sel.diff_path, diff_file_path)
	}
	selection_pos_assign(&sel.anchor, anchor)
	selection_pos_assign(&sel.focus, focus)
	sel.active = selection_pos_compare(sel.anchor, sel.focus, region, store) != 0
	sh.diff_select_all_eligible = (region == .Diff)
	if sel.active {
		shell_clear_text_input_selections(sh, store)
		sel_record_stamp(sh, store)
	}
	sh.effects.dirty = true
}

shell_clear_selection :: proc(sh: ^Shell, keep_caret: bool = false) {
	sel := &sh.selection
	was_active := sel.active || sel.dragging
	sel.active = false
	sel.region = .None
	sel.dragging = false
	sel.pending_press = false
	sel.press_in_selection = false
	sel.granularity = .Char
	sel.autoscroll_active = false
	sel.autoscroll_last_s = 0
	sh.transcript_sel_started_at_bottom = false
	sh.transcript_sel_scrolled = false
	selection_pos_destroy(&sel.anchor)
	selection_pos_destroy(&sel.focus)
	selection_pos_destroy(&sel.press_content_pos)
	selection_pos_destroy(&sel.anchor_lo)
	selection_pos_destroy(&sel.anchor_hi)
	sel_set_owned_str(&sel.press_diff_path, "")
	if !keep_caret {
		sel.has_caret_anchor = false
		sel.caret_region = .None
		selection_pos_destroy(&sel.caret_anchor)
		sel_set_owned_str(&sel.caret_diff_path, "")
	}
	sel_set_owned_str(&sel.session_id, "")
	sel_set_owned_str(&sel.file_path, "")
	sel_set_owned_str(&sel.diff_path, "")
	sel_set_owned_str(&sel.diff_range_key, "")
	sel.file_rev = 0
	sel.diff_content_rev = 0
	sel.selected_hash = 0
	sel.selected_len = 0
	sel.validated_sig = 0
	if was_active {
		sh.effects.dirty = true
	}
}

shell_clear_text_input_selections :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if ime.text_buffer_has_selection(&sh.composer) {
		ime.text_buffer_clear_selection(&sh.composer)
		sh.effects.dirty = true
	}
	if ime.text_buffer_has_selection(&sh.palette.query) {
		ime.text_buffer_clear_selection(&sh.palette.query)
		sh.effects.dirty = true
	}
	if store != nil {
		if draft, ok := shell_focused_answer_draft(sh, store); ok && ime.text_buffer_has_selection(&draft.text) {
			ime.text_buffer_clear_selection(&draft.text)
			sh.effects.dirty = true
		}
	}
}

shell_selection_suppresses_link_click :: proc(sh: ^Shell) -> bool {
	sel := &sh.selection
	if sel.dragging do return true
	if sel.pending_press {
		dx := sh.ui.mouse.x - sel.press_pos.x
		dy := sh.ui.mouse.y - sel.press_pos.y
		if dx * dx + dy * dy > SEL_DRAG_THRESHOLD_DP * SEL_DRAG_THRESHOLD_DP {
			return true
		}
	}
	return false
}

// ============================================================================
// Ordering, Hashing, Resolution & Validation (D6)
// ============================================================================

@(private)
sel_fnv1a_string :: proc(s: string) -> u64 {
	h: u64 = 14695981039346656037
	for i := 0; i < len(s); i += 1 {
		h ~= u64(s[i])
		h *= 1099511628211
	}
	return h
}

@(private)
sel_hash_u64 :: #force_inline proc(h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

@(private)
sel_entry_key :: proc(entry: proto.Transcript_Entry, idx: int) -> string {
	return len(entry.id) > 0 ? entry.id : fmt.tprintf("__idx_%d", idx)
}

@(private)
sel_fold_key :: proc(entry: proto.Transcript_Entry, idx: int) -> string {
	if len(entry.id) > 0 do return entry.id
	if entry.role == "tool" do return fmt.tprintf("__tool_%d", idx)
	return fmt.tprintf("__asst_%d", idx)
}

@(private)
sel_resolve_entry_idx :: proc(store: ^proto.Stream_Store, pos: Selection_Pos) -> (int, bool) {
	if store == nil do return -1, false
	if pos.entry_idx >= 0 && pos.entry_idx < len(store.transcript_entries) {
		if sel_entry_key(store.transcript_entries[pos.entry_idx], pos.entry_idx) == pos.entry_id {
			return pos.entry_idx, true
		}
	}
	for e, idx in store.transcript_entries {
		if sel_entry_key(e, idx) == pos.entry_id {
			return idx, true
		}
	}
	return -1, false
}

selection_pos_compare :: proc(a, b: Selection_Pos, region: Selection_Region, store: ^proto.Stream_Store) -> int {
	switch region {
	case .None:
		return 0
	case .Transcript:
		ai, aok := sel_resolve_entry_idx(store, a)
		bi, bok := sel_resolve_entry_idx(store, b)
		if !aok do ai = a.entry_idx
		if !bok do bi = b.entry_idx
		if ai != bi do return ai < bi ? -1 : 1
		if a.part != b.part do return int(a.part) < int(b.part) ? -1 : 1
		if a.block_idx != b.block_idx do return a.block_idx < b.block_idx ? -1 : 1
		if a.byte_offset != b.byte_offset do return a.byte_offset < b.byte_offset ? -1 : 1
		return 0
	case .File:
		if a.file_line != b.file_line do return a.file_line < b.file_line ? -1 : 1
		if a.byte_offset != b.byte_offset do return a.byte_offset < b.byte_offset ? -1 : 1
		return 0
	case .Diff:
		if a.diff_row != b.diff_row do return a.diff_row < b.diff_row ? -1 : 1
		if a.byte_offset != b.byte_offset do return a.byte_offset < b.byte_offset ? -1 : 1
		return 0
	}
	return 0
}

@(private)
selection_ordered :: proc(sel: ^Content_Selection, store: ^proto.Stream_Store) -> (lo, hi: Selection_Pos) {
	if selection_pos_compare(sel.anchor, sel.focus, sel.region, store) <= 0 {
		return sel.anchor, sel.focus
	}
	return sel.focus, sel.anchor
}

@(private)
sel_transcript_part_is_visible :: proc(sh: ^Shell, entry: proto.Transcript_Entry, idx: int, part: Transcript_Part) -> bool {
	fk := sel_fold_key(entry, idx)
	switch part {
	case .User_Text:
		return entry.role == "user" && len(entry.text) > 0
	case .Tool_Body:
		return entry.role == "tool" && len(entry.text) > 0 && shell_is_tool_expanded(sh, fk, entry.tool_status)
	case .Thinking:
		return entry.role != "user" && entry.role != "tool" && len(entry.thinking) > 0 && shell_is_thinking_expanded(sh, fk)
	case .Assistant_Body:
		return entry.role != "user" && entry.role != "tool" && len(entry.text) > 0
	}
	return false
}

@(private)
sel_compute_transcript_sig :: proc(sh: ^Shell, store: ^proto.Stream_Store, lo_idx, hi_idx: int) -> u64 {
	h: u64 = 14695981039346656037
	h = sel_hash_u64(h, u64(len(store.transcript_entries)))
	h = sel_hash_u64(h, store.transcript_run == .Busy ? 1 : 0)
	for ei := lo_idx; ei <= hi_idx && ei < len(store.transcript_entries); ei += 1 {
		e := store.transcript_entries[ei]
		h = sel_hash_u64(h, e.content_version)
		h = sel_hash_u64(h, e.thinking_version)
		h = sel_hash_u64(h, u64(len(e.text)))
		h = sel_hash_u64(h, u64(len(e.thinking)))
		fk := sel_fold_key(e, ei)
		h = sel_hash_u64(h, shell_is_thinking_expanded(sh, fk) ? 1 : 0)
		h = sel_hash_u64(h, shell_is_tool_expanded(sh, fk, e.tool_status) ? 1 : 0)
	}
	return h
}

// Resolves a transcript entry's Markdown blocks for selection/copy, falling back to a temp AST
// build when the entry is offscreen and has no valid `Md_Entry_Cache` (D8).
@(private)
Sel_Md_Block_View :: struct {
	plain_text:  string,
	list_items:  []Md_List_Item_Meta,
	code_ranges: []Md_Code_Range,
}

@(private)
sel_get_assistant_blocks_temp :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	entry_idx: int,
) -> []Sel_Md_Block_View {
	if store == nil || entry_idx < 0 || entry_idx >= len(store.transcript_entries) do return nil
	entry := store.transcript_entries[entry_idx]
	if len(entry.text) == 0 do return nil
	entry_key := sel_entry_key(entry, entry_idx)
	is_streaming := store.transcript_run == .Busy && entry_idx == len(store.transcript_entries) - 1 && entry.role == "assistant"

	if ec, ok := sh.md_caches[entry_key]; ok && ec != nil && ec.valid &&
	   ec.content_version == entry.content_version && ec.streaming == is_streaming {
		out := make([]Sel_Md_Block_View, len(ec.blocks), context.temp_allocator)
		for &cb, bi in ec.blocks {
			if cb.laid_out {
				out[bi] = Sel_Md_Block_View{
					plain_text  = cb.plain_text,
					list_items  = cb.list_items[:],
					code_ranges = cb.code_ranges[:],
				}
			} else {
				pb: strings.Builder
				strings.builder_init(&pb, 0, 64, context.temp_allocator)
				li := make([dynamic]Md_List_Item_Meta, 0, 4, context.temp_allocator)
				cr := make([dynamic]Md_Code_Range, 0, 2, context.temp_allocator)
				md_block_build_plain_text(&cb.ast, &pb, &li, &cr, context.temp_allocator)
				out[bi] = Sel_Md_Block_View{
					plain_text  = strings.to_string(pb),
					list_items  = li[:],
					code_ranges = cr[:],
				}
			}
		}
		return out
	}

	// Offscreen entry without a synced cache: parse on temp allocator so zero memory persists.
	effective_src: string
	if is_streaming {
		rep := md_repair_open_end(entry.text, context.temp_allocator)
		effective_src = rep.text
	} else {
		effective_src = md_normalize_line_breaks(entry.text, context.temp_allocator)
	}
	blocks := make([dynamic]Md_Block, 0, 8, context.temp_allocator)
	next_lid: u32 = 1
	md_parse_blocks_into(effective_src, 0, &blocks, &next_lid, context.temp_allocator)
	out := make([]Sel_Md_Block_View, len(blocks), context.temp_allocator)
	for &blk, bi in blocks {
		pb: strings.Builder
		strings.builder_init(&pb, 0, 64, context.temp_allocator)
		li := make([dynamic]Md_List_Item_Meta, 0, 4, context.temp_allocator)
		cr := make([dynamic]Md_Code_Range, 0, 2, context.temp_allocator)
		md_block_build_plain_text(&blk, &pb, &li, &cr, context.temp_allocator)
		out[bi] = Sel_Md_Block_View{
			plain_text  = strings.to_string(pb),
			list_items  = li[:],
			code_ranges = cr[:],
		}
	}
	return out
}

@(private)
sel_endpoint_in_bounds :: proc(sh: ^Shell, store: ^proto.Stream_Store, pos: Selection_Pos) -> bool {
	ei, ok := sel_resolve_entry_idx(store, pos)
	if !ok do return false
	entry := store.transcript_entries[ei]
	if !sel_transcript_part_is_visible(sh, entry, ei, pos.part) do return false
	switch pos.part {
	case .User_Text, .Tool_Body:
		return pos.block_idx == 0 && pos.byte_offset >= 0 && pos.byte_offset <= len(entry.text)
	case .Thinking:
		return pos.block_idx == 0 && pos.byte_offset >= 0 && pos.byte_offset <= len(entry.thinking)
	case .Assistant_Body:
		blks := sel_get_assistant_blocks_temp(sh, store, ei)
		if pos.block_idx < 0 || pos.block_idx >= len(blks) do return false
		return pos.byte_offset >= 0 && pos.byte_offset <= len(blks[pos.block_idx].plain_text)
	}
	return false
}

@(private)
sel_record_stamp :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	sel := &sh.selection
	if !sel.active || store == nil do return
	if len(sel.session_id) > 0 do delete(sel.session_id)
	sel.session_id = len(store.active_session_id) > 0 ? strings.clone(store.active_session_id) : ""

	switch sel.region {
	case .None:
	case .Transcript:
		lo, hi := selection_ordered(sel, store)
		lo_i, lok := sel_resolve_entry_idx(store, lo)
		hi_i, hok := sel_resolve_entry_idx(store, hi)
		if lok && hok {
			txt := shell_extract_selection_text(sh, store, for_quote = false, allocator = context.temp_allocator)
			sel.selected_hash = sel_fnv1a_string(txt)
			sel.selected_len = len(txt)
			sel.validated_sig = sel_compute_transcript_sig(sh, store, lo_i, hi_i)
		}
	case .File:
		if len(sel.file_path) > 0 do delete(sel.file_path)
		sel.file_path = len(store.open_file_path) > 0 ? strings.clone(store.open_file_path) : ""
		sel.file_rev = store.open_file_rev
	case .Diff:
		if pe, ok := sh.changes.patches[sel.diff_path]; ok && pe.has_loaded {
			sel.diff_content_rev = pe.content_rev
		} else {
			sel.diff_content_rev = 0
		}
		sel_set_owned_str(&sel.diff_range_key, sh.changes.range_key)
	}
}

@(private)
shell_selection_region_displayed :: proc(sh: ^Shell, region: Selection_Region) -> bool {
	for tgt in sh.sel_targets {
		if tgt.region != region do continue
		if region == .Diff && len(sh.selection.diff_path) > 0 && tgt.diff_file_path != sh.selection.diff_path do continue
		if tgt.content_box == nil || (.Hidden in tgt.content_box.flags) do continue
		if tgt.scroll_box != nil && ((.Hidden in tgt.scroll_box.flags) || rect_is_empty(tgt.scroll_box.rect)) do continue
		return true
	}
	return false
}

// D6/E3: Validates active selection against live store state and whether its region is displayed.
// - Streaming appends outside the selected range keep the selection intact;
// - Overlays (Settings, Account, Palette, Menu, Dropdown, Confirm modal) keep rendering the
//   underlying page so `sel_targets` retains the region and selection is preserved;
// - Hiding the selection's region (tab switch, pane close/zoom, page switch), mutating the
//   selected text, missing entries, collapsing anchor/focus parts, session switches, file
//   switches/revisions, or diff updates clear the selection.
shell_validate_selection :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	sel := &sh.selection
	if !sel.active do return
	if store == nil {
		shell_clear_selection(sh)
		return
	}
	if store.active_session_id != sel.session_id {
		shell_clear_selection(sh)
		return
	}
	if sh.ui.frame_index > 0 && sh.sel_targets_built_frame == sh.ui.frame_index {
		if !shell_selection_region_displayed(sh, sel.region) {
			shell_clear_selection(sh)
			return
		}
	}

	switch sel.region {
	case .None:
		shell_clear_selection(sh)
	case .Transcript:
		ai, aok := sel_resolve_entry_idx(store, sel.anchor)
		fi, fok := sel_resolve_entry_idx(store, sel.focus)
		if !aok || !fok {
			shell_clear_selection(sh)
			return
		}
		sel.anchor.entry_idx = ai
		sel.focus.entry_idx = fi
		if !sel_transcript_part_is_visible(sh, store.transcript_entries[ai], ai, sel.anchor.part) ||
		   !sel_transcript_part_is_visible(sh, store.transcript_entries[fi], fi, sel.focus.part) {
			shell_clear_selection(sh)
			return
		}
		lo_i := min(ai, fi)
		hi_i := max(ai, fi)
		cur_sig := sel_compute_transcript_sig(sh, store, lo_i, hi_i)
		if cur_sig != sel.validated_sig {
			if !sel_endpoint_in_bounds(sh, store, sel.anchor) || !sel_endpoint_in_bounds(sh, store, sel.focus) {
				shell_clear_selection(sh)
				return
			}
			txt := shell_extract_selection_text(sh, store, for_quote = false, allocator = context.temp_allocator)
			if len(txt) != sel.selected_len || sel_fnv1a_string(txt) != sel.selected_hash {
				shell_clear_selection(sh)
				return
			}
			sel.validated_sig = cur_sig
		}

	case .File:
		if store.open_file_status != .Ready ||
		   store.open_file_binary ||
		   store.open_file_too_large ||
		   store.open_file_path != sel.file_path ||
		   store.open_file_rev != sel.file_rev {
			shell_clear_selection(sh)
			return
		}

	case .Diff:
		// S7-B B14 + S7-C C14: Preserve selection when reread leaves patch raw text unchanged;
		// clear if range/content/layout changed or file gone.
		if len(sel.diff_path) == 0 ||
		   store.git_status_state != .Normal ||
		   sh.changes.range_key != sel.diff_range_key {
			shell_clear_selection(sh)
			return
		}
		is_split := sh.changes_layout == .Split
		if (sel.anchor.diff_side != .Unified) != is_split {
			shell_clear_selection(sh)
			return
		}
		pe, ok := sh.changes.patches[sel.diff_path]
		if !ok || !pe.has_loaded || pe.content_rev != sel.diff_content_rev || len(pe.parsed.rows) == 0 {
			shell_clear_selection(sh)
			return
		}
	}
}

@(private)
sel_diff_row_on_side :: #force_inline proc(r: proto.Diff_Row, side: Diff_Side) -> bool {
	if r.kind != .Line do return false
	switch side {
	case .Unified: return true
	case .Left:    return r.change != .Add
	case .Right:   return r.change != .Remove
	}
	return false
}

// S7-B B14 + S7-C C14: Select all selectable code lines inside the active/focused Diff file section.
// In Split layout, selects the currently active/clicked side, defaulting to `.Right` (new side) if unclicked.
shell_select_all_in_diff_section :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	if sh == nil || store == nil || store.route_kind != .Coding_Session do return false
	vp := panes_visible(&sh.panes, sh.win_w)
	if !(.Changes in vp.mask) do return false

	target_path := ""
	if sh.selection.active && sh.selection.region == .Diff && len(sh.selection.diff_path) > 0 {
		target_path = sh.selection.diff_path
	} else if sh.selection.has_caret_anchor && sh.selection.caret_region == .Diff && len(sh.selection.caret_diff_path) > 0 {
		target_path = sh.selection.caret_diff_path
	} else {
		// Fall back to the first visible Diff_Viewer target if pointer/focus is in Changes.
		for tgt in sh.sel_targets {
			if tgt.kind == .Diff_Viewer && len(tgt.diff_file_path) > 0 {
				target_path = tgt.diff_file_path
				break
			}
		}
	}
	if len(target_path) == 0 do return false
	path_copy := strings.clone(target_path, context.temp_allocator)
	pe, ok := &sh.changes.patches[path_copy]
	if !ok || !pe.has_loaded || len(pe.parsed.rows) == 0 do return false

	side := Diff_Side.Unified
	if sh.changes_layout == .Split {
		if sh.selection.active && sh.selection.region == .Diff && sh.selection.diff_path == path_copy &&
		   (sh.selection.anchor.diff_side == .Left || sh.selection.anchor.diff_side == .Right) {
			side = sh.selection.anchor.diff_side
		} else if sh.selection.has_caret_anchor && sh.selection.caret_region == .Diff && sh.selection.caret_diff_path == path_copy &&
		          (sh.selection.caret_anchor.diff_side == .Left || sh.selection.caret_anchor.diff_side == .Right) {
			side = sh.selection.caret_anchor.diff_side
		} else {
			side = .Right
		}
	}

	first_row := -1
	last_row := -1
	last_len := 0
	for r, ri in pe.parsed.rows {
		if !sel_diff_row_on_side(r, side) do continue
		if first_row < 0 do first_row = ri
		last_row = ri
		last_len = len(changes_strip_cr(proto.patch_row_text(&pe.parsed, r)))
	}
	if first_row < 0 || last_row < 0 do return false

	anchor := Selection_Pos{diff_row = u32(first_row), byte_offset = 0, diff_side = side}
	focus := Selection_Pos{diff_row = u32(last_row), byte_offset = last_len, diff_side = side}
	shell_set_selection_range(sh, store, .Diff, anchor, focus, diff_file_path = path_copy)
	sh.selection.has_caret_anchor = true
	sh.selection.caret_region = .Diff
	selection_pos_assign(&sh.selection.caret_anchor, anchor)
	sel_set_owned_str(&sh.selection.caret_diff_path, path_copy)
	return sh.selection.active
}

// ============================================================================
// Copy & Quote Extraction (D8 & D9)
// ============================================================================

@(private)
sel_write_spaces :: proc(out: ^strings.Builder, count: int) {
	for _ in 0 ..< count {
		strings.write_byte(out, ' ')
	}
}

@(private)
sel_write_fenced_code :: proc(out: ^strings.Builder, code: string, language: string, indent: int = 0) {
	// Choose a backtick fence strictly longer than any backtick run inside `code`.
	max_ticks := 0
	cur_ticks := 0
	for i := 0; i < len(code); i += 1 {
		if code[i] == '`' {
			cur_ticks += 1
			if cur_ticks > max_ticks do max_ticks = cur_ticks
		} else {
			cur_ticks = 0
		}
	}
	fence_len := max(3, max_ticks + 1)
	sel_write_spaces(out, indent)
	for _ in 0 ..< fence_len do strings.write_byte(out, '`')
	if len(language) > 0 do strings.write_string(out, language)
	strings.write_byte(out, '\n')
	trimmed := code
	if strings.has_suffix(trimmed, "\n") {
		trimmed = trimmed[:len(trimmed) - 1]
	}
	if indent > 0 {
		pos := 0
		for pos <= len(trimmed) {
			rel := strings.index_byte(trimmed[pos:], '\n')
			end := rel >= 0 ? pos + rel : len(trimmed)
			if end > pos {
				sel_write_spaces(out, indent)
				strings.write_string(out, trimmed[pos:end])
			}
			strings.write_byte(out, '\n')
			if rel < 0 do break
			pos = end + 1
		}
	} else {
		strings.write_string(out, trimmed)
		strings.write_byte(out, '\n')
	}
	sel_write_spaces(out, indent)
	for _ in 0 ..< fence_len do strings.write_byte(out, '`')
}

// E6: Computes the outermost list indentation among all list items whose start falls inside `[full_lo, full_hi)`.
@(private)
sel_compute_list_base_indent :: proc(list_items: []Md_List_Item_Meta, full_lo, full_hi: int) -> (base_indent: int, has_opened: bool) {
	for li in list_items {
		if li.text_end <= li.text_start do continue
		istart := int(li.text_start)
		if istart < full_lo || istart >= full_hi do continue
		ind := int(li.indent_cols)
		if !has_opened || ind < base_indent {
			base_indent = ind
			has_opened = true
		}
	}
	return base_indent, has_opened
}

// E6: Returns the continuation indentation (relative to `base_indent`) for content at byte `pos`
// inside the deepest list item opened within `[full_lo, full_hi)`. Returns 0 when `pos` is not
// inside an opened list item (e.g., selection began mid-item).
@(private)
sel_opened_list_content_indent :: proc(
	list_items: []Md_List_Item_Meta,
	full_lo, full_hi, base_indent, pos: int,
) -> int {
	content_indent := 0
	for li in list_items {
		if li.text_end <= li.text_start do continue
		istart := int(li.text_start)
		iend := int(li.text_end)
		if istart < full_lo || istart >= full_hi do continue
		if istart <= pos && pos < iend {
			content_indent = max(0, int(li.indent_cols) - base_indent) + int(li.marker_width)
		}
	}
	return content_indent
}

@(private)
sel_emit_list_markers_at :: proc(
	out: ^strings.Builder,
	list_items: []Md_List_Item_Meta,
	full_lo, full_hi, base_indent, pos: int,
) -> bool {
	emitted := false
	for li in list_items {
		if li.text_end <= li.text_start do continue
		istart := int(li.text_start)
		if istart < full_lo || istart >= full_hi do continue
		if istart > pos do break
		if istart == pos {
			if emitted {
				strings.write_byte(out, '\n')
			}
			sel_write_spaces(out, max(0, int(li.indent_cols) - base_indent))
			strings.write_string(out, li.prefix)
			emitted = true
		}
	}
	return emitted
}

@(private)
sel_extract_block_slice :: proc(
	out: ^strings.Builder,
	bv: Sel_Md_Block_View,
	s0, s1: int,
	for_quote: bool,
) {
	lo := clamp(s0, 0, len(bv.plain_text))
	hi := clamp(s1, lo, len(bv.plain_text))
	if lo >= hi do return

	base_indent, has_opened_list := sel_compute_list_base_indent(bv.list_items, lo, hi)

	if for_quote && len(bv.code_ranges) > 0 {
		// Emit non-code segments with list prefixes & continuation indentation, and wrap code
		// sub-ranges in markdown fences indented to stay inside any opened enclosing list item.
		pos := lo
		for cr in bv.code_ranges {
			c0 := int(cr.text_start)
			c1 := int(cr.text_end)
			if c1 <= pos do continue
			if c0 >= hi do break
			if c0 > pos {
				sel_extract_block_plain_with_lists(out, bv, pos, min(c0, hi), lo, hi, base_indent, has_opened_list, indent_continuations = true)
			}
			clo := max(pos, c0)
			chi := min(hi, c1)
			if clo < chi {
				if has_opened_list && clo == c0 {
					// List item whose very first child is a code block: emit its marker before the fenced block.
					if sel_emit_list_markers_at(out, bv.list_items, lo, hi, base_indent, clo) {
						strings.write_byte(out, '\n')
					}
				}
				code_indent := has_opened_list ? sel_opened_list_content_indent(bv.list_items, lo, hi, base_indent, clo) : 0
				sel_write_fenced_code(out, bv.plain_text[clo:chi], cr.language, indent = code_indent)
			}
			pos = chi
		}
		if pos < hi {
			sel_extract_block_plain_with_lists(out, bv, pos, hi, lo, hi, base_indent, has_opened_list, indent_continuations = true)
		}
		return
	}

	sel_extract_block_plain_with_lists(out, bv, lo, hi, lo, hi, base_indent, has_opened_list, indent_continuations = for_quote)
}

@(private)
sel_extract_block_plain_with_lists :: proc(
	out: ^strings.Builder,
	bv: Sel_Md_Block_View,
	seg_lo, seg_hi: int,
	full_lo, full_hi: int,
	base_indent: int,
	has_opened_list: bool,
	indent_continuations: bool,
) {
	if seg_lo >= seg_hi do return
	if !has_opened_list || len(bv.list_items) == 0 {
		strings.write_string(out, bv.plain_text[seg_lo:seg_hi])
		return
	}
	// Advance `li_idx` to the first opened list item at or after `seg_lo`.
	li_idx := 0
	for li_idx < len(bv.list_items) {
		li := bv.list_items[li_idx]
		if li.text_end > li.text_start && int(li.text_start) >= seg_lo {
			break
		}
		li_idx += 1
	}

	txt := bv.plain_text
	chunk_start := seg_lo
	for i := seg_lo; i < seg_hi; i += 1 {
		// Check if one or more opened list items begin at offset `i`.
		starts_item := false
		for li_idx < len(bv.list_items) {
			li := bv.list_items[li_idx]
			if li.text_end <= li.text_start {
				li_idx += 1
				continue
			}
			istart := int(li.text_start)
			if istart < i {
				li_idx += 1
				continue
			}
			if istart == i && istart >= full_lo && istart < full_hi {
				if !starts_item {
					if i > chunk_start {
						strings.write_string(out, txt[chunk_start:i])
					}
					chunk_start = i
				} else {
					strings.write_byte(out, '\n')
				}
				sel_write_spaces(out, max(0, int(li.indent_cols) - base_indent))
				strings.write_string(out, li.prefix)
				starts_item = true
				li_idx += 1
				continue
			}
			break
		}
		if starts_item do continue

		// E6: When quoting, indent non-empty continuation lines (e.g. subsequent paragraphs)
		// that belong to an opened enclosing list item so Markdown keeps them inside the item.
		if indent_continuations && i > full_lo && txt[i - 1] == '\n' && txt[i] != '\n' {
			ci := sel_opened_list_content_indent(bv.list_items, full_lo, full_hi, base_indent, i)
			if ci > 0 {
				if i > chunk_start {
					strings.write_string(out, txt[chunk_start:i])
				}
				sel_write_spaces(out, ci)
				chunk_start = i
			}
		}
	}
	if seg_hi > chunk_start {
		strings.write_string(out, txt[chunk_start:seg_hi])
	}
}

// D8 + D9: Extracts selected content text directly from content coordinates (handles visible AND
// offscreen messages/lines, preserves verbatim tabs in code/files/diffs, skips collapsed parts).
shell_extract_selection_text :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	for_quote: bool = false,
	allocator := context.temp_allocator,
) -> string {
	sel := &sh.selection
	if !sel.active || store == nil do return ""
	lo, hi := selection_ordered(sel, store)
	if selection_pos_compare(lo, hi, sel.region, store) == 0 do return ""

	out: strings.Builder
	strings.builder_init(&out, 0, 128, allocator)

	switch sel.region {
	case .None:
		return ""

	case .File:
		content := store.open_file_content
		if len(content) == 0 do return ""
		pos := 0
		src_line: u32 = 0
		emitted := false
		for pos <= len(content) {
			rel := strings.index_byte(content[pos:], '\n')
			end := rel >= 0 ? pos + rel : len(content)
			line_end := end
			if line_end > pos && content[line_end - 1] == '\r' {
				line_end -= 1
			}
			if rel < 0 && pos == len(content) && src_line > 0 {
				break
			}
			src_line += 1
			if src_line >= lo.file_line && src_line <= hi.file_line {
				line := content[pos:line_end]
				s0 := src_line == lo.file_line ? clamp(lo.byte_offset, 0, len(line)) : 0
				s1 := src_line == hi.file_line ? clamp(hi.byte_offset, s0, len(line)) : len(line)
				if emitted {
					strings.write_byte(&out, '\n')
				}
				if s1 > s0 {
					strings.write_string(&out, line[s0:s1])
				}
				emitted = true
			}
			if src_line >= hi.file_line || rel < 0 {
				break
			}
			pos = end + 1
		}
		return strings.to_string(out)

	case .Diff:
		pe, ok := &sh.changes.patches[sel.diff_path]
		if !ok || !pe.has_loaded || len(pe.parsed.rows) == 0 do return ""
		side := sel.anchor.diff_side
		emitted := false
		r_start := clamp(int(lo.diff_row), 0, len(pe.parsed.rows) - 1)
		r_end := clamp(int(hi.diff_row), r_start, len(pe.parsed.rows) - 1)
		for ri := r_start; ri <= r_end; ri += 1 {
			r := pe.parsed.rows[ri]
			if !sel_diff_row_on_side(r, side) do continue
			txt := changes_strip_cr(proto.patch_row_text(&pe.parsed, r))
			s0 := ri == int(lo.diff_row) ? clamp(lo.byte_offset, 0, len(txt)) : 0
			s1 := ri == int(hi.diff_row) ? clamp(hi.byte_offset, s0, len(txt)) : len(txt)
			if emitted {
				strings.write_byte(&out, '\n')
			}
			if s1 > s0 {
				strings.write_string(&out, txt[s0:s1])
			}
			emitted = true
		}
		return strings.to_string(out)

	case .Transcript:
		lo_idx, lok := sel_resolve_entry_idx(store, lo)
		hi_idx, hok := sel_resolve_entry_idx(store, hi)
		if !lok || !hok || lo_idx > hi_idx do return ""

		emitted_any := false
		write_sep_if_needed :: proc(out: ^strings.Builder, emitted_any: ^bool) {
			if emitted_any^ {
				strings.write_string(out, "\n\n")
			}
		}

		for ei := lo_idx; ei <= hi_idx; ei += 1 {
			entry := store.transcript_entries[ei]
			p_start := ei == lo_idx ? int(lo.part) : 0
			p_end := ei == hi_idx ? int(hi.part) : int(Transcript_Part.Tool_Body)

			for pi := p_start; pi <= p_end; pi += 1 {
				part := Transcript_Part(pi)
				if !sel_transcript_part_is_visible(sh, entry, ei, part) do continue

				is_lo_part := ei == lo_idx && part == lo.part
				is_hi_part := ei == hi_idx && part == hi.part

				switch part {
				case .User_Text, .Tool_Body:
					src := entry.text
					s0 := is_lo_part ? clamp(lo.byte_offset, 0, len(src)) : 0
					s1 := is_hi_part ? clamp(hi.byte_offset, s0, len(src)) : len(src)
					if s1 > s0 {
						write_sep_if_needed(&out, &emitted_any)
						strings.write_string(&out, src[s0:s1])
						emitted_any = true
					}

				case .Thinking:
					src := entry.thinking
					s0 := is_lo_part ? clamp(lo.byte_offset, 0, len(src)) : 0
					s1 := is_hi_part ? clamp(hi.byte_offset, s0, len(src)) : len(src)
					if s1 > s0 {
						write_sep_if_needed(&out, &emitted_any)
						strings.write_string(&out, src[s0:s1])
						emitted_any = true
					}

				case .Assistant_Body:
					blks := sel_get_assistant_blocks_temp(sh, store, ei)
					if len(blks) == 0 do continue
					b_start := is_lo_part ? clamp(lo.block_idx, 0, len(blks) - 1) : 0
					b_end := is_hi_part ? clamp(hi.block_idx, 0, len(blks) - 1) : len(blks) - 1
					for bi := b_start; bi <= b_end; bi += 1 {
						bv := blks[bi]
						if len(bv.plain_text) == 0 do continue
						s0 := (is_lo_part && bi == lo.block_idx) ? clamp(lo.byte_offset, 0, len(bv.plain_text)) : 0
						s1 := (is_hi_part && bi == hi.block_idx) ? clamp(hi.byte_offset, s0, len(bv.plain_text)) : len(bv.plain_text)
						if s1 > s0 {
							write_sep_if_needed(&out, &emitted_any)
							sel_extract_block_slice(&out, bv, s0, s1, for_quote)
							emitted_any = true
						}
					}
				}
			}
		}
		return strings.to_string(out)
	}
	return ""
}

shell_copy_content_selection :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) -> bool {
	shell_validate_selection(sh, store)
	if !sh.selection.active do return false
	txt := shell_extract_selection_text(sh, store, for_quote = false, allocator = context.temp_allocator)
	if len(txt) == 0 do return false
	if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
	sh.effects.clipboard_set = strings.clone(txt)
	shell_show_toast(sh, shell_tr(sh, .Common_Copied), now_s)
	sh.effects.dirty = true
	return true
}

shell_quote_content_selection :: proc(sh: ^Shell, store: ^proto.Stream_Store) -> bool {
	shell_validate_selection(sh, store)
	if !sh.selection.active || sh.selection.region != .Transcript do return false
	txt := shell_extract_selection_text(sh, store, for_quote = true, allocator = context.temp_allocator)
	if len(txt) == 0 do return false
	shell_quote_text_into_composer(sh, store, txt)
	return true
}

// Checks whether a screen-space point lies inside the active selection's region container (D9).
shell_point_in_selection_region :: proc(sh: ^Shell, pos: Vec2) -> bool {
	if !sh.selection.active do return false
	for tgt in sh.sel_targets {
		if tgt.region != sh.selection.region do continue
		sb := tgt.scroll_box
		if sb != nil && !rect_is_empty(sb.rect) && rect_contains(sb.rect, pos) {
			return true
		}
		cb := tgt.content_box
		if cb != nil && !rect_is_empty(cb.rect) && rect_contains(cb.rect, pos) {
			return true
		}
	}
	return false
}

// ============================================================================
// Word & Paragraph/Line Expansion (D7 — delegates to shared `ime` word rules)
// ============================================================================

sel_word_bounds_in_text :: #force_inline proc(text: string, byte_off: int) -> (lo, hi: int) {
	return ime.word_bounds_in_text(text, byte_off)
}

@(private)
sel_unit_text_for_pos :: proc(sh: ^Shell, store: ^proto.Stream_Store, region: Selection_Region, pos: Selection_Pos) -> string {
	if store == nil do return ""
	switch region {
	case .None:
		return ""
	case .File:
		content := store.open_file_content
		p := 0
		src_line: u32 = 0
		for p <= len(content) {
			rel := strings.index_byte(content[p:], '\n')
			end := rel >= 0 ? p + rel : len(content)
			le := end
			if le > p && content[le - 1] == '\r' do le -= 1
			if rel < 0 && p == len(content) && src_line > 0 do break
			src_line += 1
			if src_line == pos.file_line do return content[p:le]
			if rel < 0 do break
			p = end + 1
		}
		return ""
	case .Diff:
		dpath := len(sh.selection.diff_path) > 0 ? sh.selection.diff_path : sh.selection.press_diff_path
		if pe, ok := &sh.changes.patches[dpath]; ok && pe.has_loaded && int(pos.diff_row) < len(pe.parsed.rows) {
			r := pe.parsed.rows[pos.diff_row]
			if r.kind == .Line {
				return changes_strip_cr(proto.patch_row_text(&pe.parsed, r))
			}
		}
		return ""
	case .Transcript:
		ei, ok := sel_resolve_entry_idx(store, pos)
		if !ok do return ""
		entry := store.transcript_entries[ei]
		switch pos.part {
		case .User_Text, .Tool_Body:
			return entry.text
		case .Thinking:
			return entry.thinking
		case .Assistant_Body:
			blks := sel_get_assistant_blocks_temp(sh, store, ei)
			if pos.block_idx >= 0 && pos.block_idx < len(blks) {
				return blks[pos.block_idx].plain_text
			}
		}
	}
	return ""
}

@(private)
sel_expand_by_granularity :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	region: Selection_Region,
	pos: Selection_Pos,
	gran: Sel_Drag_Granularity,
) -> (lo, hi: Selection_Pos) {
	lo = pos
	hi = pos
	if gran == .Char do return lo, hi

	txt := sel_unit_text_for_pos(sh, store, region, pos)
	if gran == .Word {
		w0, w1 := sel_word_bounds_in_text(txt, pos.byte_offset)
		lo.byte_offset = w0
		hi.byte_offset = w1
		return lo, hi
	}

	// .Paragraph_Or_Line (D7 triple-click / click_count >= 3)
	switch region {
	case .None:
	case .File, .Diff:
		lo.byte_offset = 0
		hi.byte_offset = len(txt)
	case .Transcript:
		off := clamp(pos.byte_offset, 0, len(txt))
		// Check if inside a Markdown table cell (delimited by '\t' or '\n')
		is_table := false
		if pos.part == .Assistant_Body {
			if ei, ok := sel_resolve_entry_idx(store, pos); ok {
				ek := sel_entry_key(store.transcript_entries[ei], ei)
				if ec, has_ec := sh.md_caches[ek]; has_ec && ec != nil && pos.block_idx >= 0 && pos.block_idx < len(ec.blocks) {
					is_table = ec.blocks[pos.block_idx].ast.kind == .Table
				}
			}
		}
		p0 := off
		for p0 > 0 {
			b := txt[p0 - 1]
			if b == '\n' || (is_table && b == '\t') do break
			p0 -= 1
		}
		p1 := off
		for p1 < len(txt) {
			b := txt[p1]
			if b == '\n' || (is_table && b == '\t') do break
			p1 += 1
		}
		lo.byte_offset = p0
		hi.byte_offset = p1
	}
	return lo, hi
}

// ============================================================================
// Pointer Hit-Testing Against Selectable Targets (D7)
// ============================================================================

@(private)
sel_hit_test_x_in_text :: proc(ctx: ^UI_Context, text: string, font: UI_Font_Spec, start_x, target_x: f32, for_word: bool = false) -> int {
	if len(text) == 0 || target_x <= start_x do return 0
	// Measure prefixes using the font's exact metric so kerning & tabs match rendered glyphs.
	cur_x := start_x
	last_rune_start := 0
	i := 0
	for i < len(text) {
		last_rune_start = i
		_, rlen := utf8.decode_rune_in_string(text[i:])
		if rlen <= 0 do rlen = 1
		next_i := min(len(text), i + rlen)
		next_x := start_x + ui_measure_text(ctx, text[:next_i], font)
		if for_word {
			if target_x < next_x {
				return i
			}
		} else {
			mid_x := (cur_x + next_x) * 0.5
			if target_x < mid_x {
				return i
			}
		}
		cur_x = next_x
		i = next_i
	}
	return for_word ? last_rune_start : len(text)
}

@(private)
sel_hit_test_md_line :: proc(
	ctx: ^UI_Context,
	plain_text: string,
	ln: Md_Layout_Line,
	runs: []Md_Layout_Run,
	base_x: f32,
	target_x: f32,
	for_word: bool = false,
) -> int {
	if ln.run_count == 0 do return int(ln.text_start)
	first_run := runs[ln.run_start]
	if target_x <= base_x + first_run.x0 {
		return int(ln.text_start)
	}
	r_end := ln.run_start + ln.run_count
	for ri := ln.run_start; ri < r_end; ri += 1 {
		run := runs[ri]
		rx1 := base_x + run.x1
		hit_run := for_word ? (target_x < rx1 || ri == r_end - 1) : (target_x <= rx1 || ri == r_end - 1)
		if hit_run {
			if run.text_end <= run.text_start || int(run.text_end) > len(plain_text) {
				return int(run.text_start)
			}
			rfont := UI_Font_Spec{
				size_dp   = run.font_size,
				weight    = run.bold ? 600 : 400,
				is_mono   = run.is_mono,
				is_italic = run.italic,
			}
			rel := sel_hit_test_x_in_text(ctx, plain_text[run.text_start:run.text_end], rfont, base_x + run.text_x, target_x, for_word)
			return int(run.text_start) + rel
		}
	}
	return int(ln.text_end)
}

@(private)
sel_hit_test_target :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	tgt: Sel_Target,
	mouse: Vec2,
	clamp_to_bounds: bool,
	for_word: bool = false,
	restrict_diff_side: Diff_Side = .Unified,
) -> (pos: Selection_Pos, ok: bool) {
	box := tgt.content_box
	if box == nil || rect_is_empty(box.rect) do return {}, false
	clip := rect_intersect(box.rect, box.scissor_rect)
	if !clamp_to_bounds {
		if rect_is_empty(clip) || !rect_contains(clip, mouse) do return {}, false
	}

	switch tgt.kind {
	case .Md_Body:
		fd := tgt.md_fd
		if fd == nil || fd.cache == nil || len(fd.cache.blocks) == 0 do return {}, false
		rel_y := mouse.y - box.rect.y0

		// Find block matching `rel_y` (or nearest block with selectable text when clamping).
		blk_idx := -1
		best_dist: f32 = 1e9
		for &cb, bi in fd.cache.blocks {
			if !cb.laid_out do continue
			if len(cb.lines) == 0 && len(cb.tables) == 0 do continue
			if rel_y >= cb.y0 && rel_y <= cb.y1 {
				blk_idx = bi
				break
			}
			if clamp_to_bounds {
				d := rel_y < cb.y0 ? (cb.y0 - rel_y) : (rel_y - cb.y1)
				if d < best_dist {
					best_dist = d
					blk_idx = bi
				}
			}
		}
		if blk_idx < 0 do return {}, false

		cb := &fd.cache.blocks[blk_idx]
		by := box.rect.y0 + cb.y0
		bx := box.rect.x0
		local_y := mouse.y - by

		// Exclude code-block headers (`cbox.y0 .. cbox.header_y1`) on initial press / hover!
		if !clamp_to_bounds {
			for &cbox in cb.code_blocks {
				if local_y >= cbox.y0 && local_y <= cbox.header_y1 {
					return {}, false
				}
			}
		}

		// Table block hit-testing
		if len(cb.tables) > 0 {
			tb := &cb.tables[0]
			if !clamp_to_bounds && tb.has_hscroll && local_y > tb.y0 + tb.table_h {
				return {}, false // Horizontal scrollbar track is not selectable text
			}
			view_w := max(1.0, tb.x1 - tb.x0)
			max_sx := tb.has_hscroll ? max(0.0, tb.content_w - view_w) : 0.0
			tkey := tb.has_hscroll ? fmt.tprintf("%s:%d", fd.entry_key, tb.table_ordinal) : ""
			sx := tb.has_hscroll ? shell_get_table_scroll_x(sh, tkey, max_sx) : 0.0
			t_x0 := bx + tb.x0
			local_x := (mouse.x - t_x0) + sx

			best_cell := -1
			best_cd: f32 = 1e9
			for &cell, ci in tb.cells {
				if local_y >= cell.y0 && local_y <= cell.y1 && local_x >= cell.x0 && local_x <= cell.x1 {
					best_cell = ci
					break
				}
				dy: f32 = local_y < cell.y0 ? (cell.y0 - local_y) : (local_y > cell.y1 ? (local_y - cell.y1) : 0.0)
				dx: f32 = local_x < cell.x0 ? (cell.x0 - local_x) : (local_x > cell.x1 ? (local_x - cell.x1) : 0.0)
				d := dy * 100.0 + dx
				if d < best_cd {
					best_cd = d
					best_cell = ci
				}
			}
			if best_cell < 0 do return {}, false
			cell := tb.cells[best_cell]
			byte_off := int(cell.text_start)
			if cell.line_count > 0 {
				l_idx := cell.line_start
				best_ld: f32 = 1e9
				for li := cell.line_start; li < cell.line_start + cell.line_count; li += 1 {
					ln := tb.lines[li]
					if local_y >= ln.y0 && local_y <= ln.y1 {
						l_idx = li
						break
					}
					d := local_y < ln.y0 ? (ln.y0 - local_y) : (local_y - ln.y1)
					if d < best_ld {
						best_ld = d
						l_idx = li
					}
				}
				byte_off = sel_hit_test_md_line(&sh.ui, cb.plain_text, tb.lines[l_idx], tb.runs[:], t_x0 - sx, mouse.x, for_word)
			}
			return Selection_Pos{
				entry_id    = tgt.entry_id,
				entry_idx   = tgt.entry_idx,
				part        = .Assistant_Body,
				block_idx   = blk_idx,
				byte_offset = byte_off,
			}, true
		}

		if len(cb.lines) == 0 do return {}, false
		// Find line matching `local_y`
		best_l := -1
		best_ld: f32 = 1e9
		for ln, li in cb.lines {
			if local_y >= ln.y0 && local_y <= ln.y1 {
				best_l = li
				break
			}
			d := local_y < ln.y0 ? (ln.y0 - local_y) : (local_y - ln.y1)
			if d < best_ld {
				best_ld = d
				best_l = li
			}
		}
		if best_l < 0 do return {}, false
		ln := cb.lines[best_l]
		if !clamp_to_bounds {
			// Require pointer within reasonable vertical range of the line (not far in a gap)
			if local_y < ln.y0 - 4.0 || local_y > ln.y1 + 4.0 do return {}, false
		}
		byte_off := sel_hit_test_md_line(&sh.ui, cb.plain_text, ln, cb.runs[:], bx, mouse.x, for_word)
		return Selection_Pos{
			entry_id    = tgt.entry_id,
			entry_idx   = tgt.entry_idx,
			part        = .Assistant_Body,
			block_idx   = blk_idx,
			byte_offset = byte_off,
		}, true

	case .Plain_Wrap:
		fd := tgt.plain_fd
		if fd == nil || fd.cache == nil || len(fd.cache.lines) == 0 || fd.cache.line_h <= 0 do return {}, false
		content_y0 := box.rect.y0 + box.style.padding[1]
		tx := box.rect.x0 + box.style.padding[0]
		li := int(math.floor((mouse.y - content_y0) / fd.cache.line_h))
		if !clamp_to_bounds && (li < 0 || li >= len(fd.cache.lines)) do return {}, false
		li = clamp(li, 0, len(fd.cache.lines) - 1)
		sp := fd.cache.lines[li]
		seg := (sp.end > sp.start && int(sp.end) <= len(fd.source_text)) ? fd.source_text[sp.start:sp.end] : ""
		rel := sel_hit_test_x_in_text(&sh.ui, seg, fd.font, tx, mouse.x, for_word)
		return Selection_Pos{
			entry_id    = tgt.entry_id,
			entry_idx   = tgt.entry_idx,
			part        = tgt.part,
			block_idx   = 0,
			byte_offset = int(sp.start) + rel,
		}, true

	case .File_Viewer:
		fc := tgt.file_cache
		if fc == nil || len(fc.lines) == 0 || len(fc.y_offsets) != len(fc.lines) + 1 do return {}, false
		code_x0 := box.rect.x0 + 38.0
		if !clamp_to_bounds && mouse.x < code_x0 do return {}, false // Line-number gutter is not selectable
		rel_y := mouse.y - box.rect.y0
		total_h := fc.y_offsets[len(fc.lines)]
		if !clamp_to_bounds && (rel_y < 0 || rel_y > total_h) do return {}, false
		cy := clamp(rel_y, 0.0, max(0.0, total_h - 0.1))
		// Binary search `fc.y_offsets` for row containing `cy`
		lo := 0
		hi := len(fc.lines) - 1
		for lo < hi {
			mid := lo + (hi - lo) / 2
			if fc.y_offsets[mid + 1] <= cy {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		span := fc.lines[lo]
		seg := (span.end > span.start && int(span.end) <= len(store.open_file_content)) ? store.open_file_content[span.start:span.end] : ""
		rel := sel_hit_test_x_in_text(&sh.ui, seg, tgt.code_font, code_x0, mouse.x, for_word)
		return Selection_Pos{
			file_line   = span.source_line,
			byte_offset = int(span.start - span.line_start) + rel,
		}, true

	case .Diff_Viewer:
		wc := tgt.diff_wrap
		pp := tgt.diff_patch
		if wc == nil || pp == nil || len(wc.rows) == 0 || len(wc.y_offsets) != len(wc.rows) + 1 do return {}, false
		rel_y := mouse.y - box.rect.y0
		total_h := wc.y_offsets[len(wc.rows)]
		if !clamp_to_bounds && (rel_y < 0 || rel_y > total_h) do return {}, false
		cy := clamp(rel_y, 0.0, max(0.0, total_h - 0.1))
		lo := 0
		hi := len(wc.rows) - 1
		for lo < hi {
			mid := lo + (hi - lo) / 2
			if wc.y_offsets[mid + 1] <= cy {
				lo = mid + 1
			} else {
				hi = mid
			}
		}

		if tgt.diff_layout == .Split {
			// S7-C C14: Split-side isolated hit-testing; dragging across the center divider clamps strictly to pressed side.
			total_w := rect_w(box.rect)
			half_w := max(1.0, (total_w - 1.0) * 0.5)
			left_x0 := box.rect.x0
			left_x1 := left_x0 + half_w
			right_x0 := left_x1 + 1.0
			num_w := tgt.diff_num_col_w > 0 ? tgt.diff_num_col_w : CHANGES_GUTTER_OLD_W_DP
			half_gutter := num_w + CHANGES_GUTTER_SIGN_W_DP

			side: Diff_Side
			if clamp_to_bounds && (restrict_diff_side == .Left || restrict_diff_side == .Right) {
				side = restrict_diff_side
			} else if mouse.x < left_x1 {
				if mouse.x < left_x0 + half_gutter do return {}, false
				side = .Left
			} else if mouse.x >= right_x0 {
				if mouse.x < right_x0 + half_gutter do return {}, false
				side = .Right
			} else {
				return {}, false // On center 1dp divider
			}

			is_left := side == .Left
			vr := wc.rows[lo]
			row_has_seg :: #force_inline proc(r: Section_Visual_Row, left_side: bool) -> bool {
				if r.kind != .Line do return false
				return left_side ? (r.has_left && r.left_has_seg) : (r.has_right && r.right_has_seg)
			}

			if !row_has_seg(vr, is_left) {
				// If hovering/clicking continuation blank padding of a wrapped line on this side, step up to its last segment.
				if vr.kind == .Line && (is_left ? vr.has_left : vr.has_right) {
					target_pr := is_left ? vr.patch_row_idx : vr.right_row_idx
					snapped := -1
					for k := lo - 1; k >= 0; k -= 1 {
						cand := wc.rows[k]
						if cand.kind != .Line do break
						c_pr := is_left ? cand.patch_row_idx : cand.right_row_idx
						if c_pr != target_pr do break
						if row_has_seg(cand, is_left) {
							snapped = k
							break
						}
					}
					if snapped >= 0 {
						vr = wc.rows[snapped]
					} else if !clamp_to_bounds {
						return {}, false
					}
				} else if !clamp_to_bounds {
					return {}, false // Empty half or hunk row is not selectable on initial press/hover
				}

				if !row_has_seg(vr, is_left) {
					// Drag clamp: snap to nearest visual row that has a segment on `side`.
					best_idx := -1
					best_d: f32 = 1e9
					for r_i in 0 ..< len(wc.rows) {
						if !row_has_seg(wc.rows[r_i], is_left) do continue
						ry0 := wc.y_offsets[r_i]
						ry1 := wc.y_offsets[r_i + 1]
						d := cy < ry0 ? (ry0 - cy) : (cy > ry1 ? (cy - ry1) : 0.0)
						if d < best_d {
							best_d = d
							best_idx = r_i
						}
					}
					if best_idx < 0 do return {}, false
					vr = wc.rows[best_idx]
				}
			}

			pr_idx := is_left ? vr.patch_row_idx : vr.right_row_idx
			if int(pr_idx) >= len(pp.rows) do return {}, false
			pr := pp.rows[pr_idx]
			txt := changes_strip_cr(proto.patch_row_text(pp, pr))
			s0 := is_left ? vr.seg_start : vr.right_seg_start
			s1 := is_left ? vr.seg_end : vr.right_seg_end
			seg := (s1 > s0 && int(s1) <= len(txt)) ? txt[s0:s1] : ""
			code_x0 := (is_left ? left_x0 : right_x0) + half_gutter + 4.0
			probe_x := mouse.x
			if clamp_to_bounds {
				if is_left && probe_x > left_x1 do probe_x = left_x1 + 1000.0
				if !is_left && probe_x < right_x0 do probe_x = right_x0 - 1.0
			}
			rel := sel_hit_test_x_in_text(&sh.ui, seg, tgt.code_font, code_x0, probe_x, for_word)
			return Selection_Pos{
				diff_row    = pr_idx,
				byte_offset = int(s0) + rel,
				diff_side   = side,
			}, true
		}

		// Unified layout: gutter is 2 * num_col_w + sign (14) (min 90dp); code box has 4dp left padding.
		gutter_w := tgt.diff_gutter_w > 0 ? tgt.diff_gutter_w : CHANGES_GUTTER_TOTAL_W_DP
		gutter_x1 := box.rect.x0 + gutter_w
		code_x0 := gutter_x1 + 4.0
		if !clamp_to_bounds && mouse.x < gutter_x1 do return {}, false // Line numbers & +/- are not selectable
		vr := wc.rows[lo]
		if vr.kind != .Line {
			if !clamp_to_bounds do return {}, false // Hunk header is not selectable on press/hover
			// During drag, snap to nearest selectable code line within THIS file section!
			found := false
			best_idx := -1
			best_d: f32 = 1e9
			for r_i in 0 ..< len(wc.rows) {
				if wc.rows[r_i].kind != .Line do continue
				ry0 := wc.y_offsets[r_i]
				ry1 := wc.y_offsets[r_i + 1]
				d := cy < ry0 ? (ry0 - cy) : (cy > ry1 ? (cy - ry1) : 0.0)
				if d < best_d {
					best_d = d
					best_idx = r_i
					found = true
				}
			}
			if !found do return {}, false
			vr = wc.rows[best_idx]
		}
		if int(vr.patch_row_idx) >= len(pp.rows) do return {}, false
		pr := pp.rows[vr.patch_row_idx]
		txt := changes_strip_cr(proto.patch_row_text(pp, pr))
		seg := (vr.seg_end > vr.seg_start && int(vr.seg_end) <= len(txt)) ? txt[vr.seg_start:vr.seg_end] : ""
		rel := sel_hit_test_x_in_text(&sh.ui, seg, tgt.code_font, code_x0, mouse.x, for_word)
		return Selection_Pos{
			diff_row    = vr.patch_row_idx,
			byte_offset = int(vr.seg_start) + rel,
			diff_side   = .Unified,
		}, true
	}
	return {}, false
}

@(private)
sel_hit_test_region :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	region: Selection_Region,
	mouse: Vec2,
	clamp_to_bounds: bool,
	for_word: bool = false,
	restrict_diff_path: string = "",
	restrict_diff_side: Diff_Side = .Unified,
) -> (pos: Selection_Pos, hit_region: Selection_Region, hit_diff_path: string, ok: bool) {
	// 1. Exact hit first: reject by visible geometry before querying occlusion (E1).
	for tgt in sh.sel_targets {
		if region != .None && tgt.region != region do continue
		if region == .Diff && len(restrict_diff_path) > 0 && tgt.diff_file_path != restrict_diff_path do continue
		box := tgt.content_box
		if box == nil || rect_is_empty(box.rect) do continue
		clip := rect_intersect(box.rect, box.scissor_rect)
		if rect_is_empty(clip) || !rect_contains(clip, mouse) do continue
		if !clamp_to_bounds && ui_point_occluded(&sh.ui, mouse, tgt.layer, include_local_controls = true) {
			continue
		}
		clamp_in_box := clamp_to_bounds && tgt.kind == .Diff_Viewer && restrict_diff_side != .Unified
		if p, hit := sel_hit_test_target(sh, store, tgt, mouse, clamp_to_bounds = clamp_in_box, for_word = for_word, restrict_diff_side = restrict_diff_side); hit {
			return p, tgt.region, tgt.diff_file_path, true
		}
	}
	if !clamp_to_bounds || region == .None do return {}, .None, "", false

	// 2. Clamped drag hit: find nearest target vertically in `region` (for .Diff, strictly restricted to the SAME file section per B14!).
	best_idx := -1
	best_dist: f32 = 1e9
	for tgt, ti in sh.sel_targets {
		if tgt.region != region || tgt.content_box == nil || rect_is_empty(tgt.content_box.rect) do continue
		if region == .Diff && len(restrict_diff_path) > 0 && tgt.diff_file_path != restrict_diff_path do continue
		r := tgt.content_box.rect
		dy: f32 = mouse.y < r.y0 ? (r.y0 - mouse.y) : (mouse.y > r.y1 ? (mouse.y - r.y1) : 0.0)
		if dy < best_dist {
			best_dist = dy
			best_idx = ti
		}
	}
	if best_idx < 0 do return {}, .None, "", false
	tgt := sh.sel_targets[best_idx]
	// Clamp probe point into the target's vertical range and snap X when mouse is strictly above/below target.
	probe := mouse
	r := tgt.content_box.rect
	if mouse.y < r.y0 {
		probe = {r.x0 - 1.0, r.y0 + 1.0}
	} else if mouse.y > r.y1 {
		probe = {r.x1 + 1000.0, r.y1 - 1.0}
	}
	if p, hit := sel_hit_test_target(sh, store, tgt, probe, clamp_to_bounds = true, for_word = for_word, restrict_diff_side = restrict_diff_side); hit {
		return p, tgt.region, tgt.diff_file_path, true
	}
	return {}, .None, "", false
}

// Returns true when `mouse` is over a non-link interactive control (button, collapse header, tab,
// text input, etc.) that should NOT start a text selection drag.
@(private)
sel_point_over_blocking_control :: proc(sh: ^Shell, mouse: Vec2) -> bool {
	if sh.ui.scrollbar_drag_key.u64 != 0 || sh.md_table_drag.active do return true
	// S7-C C10: Sticky section header sits on LAYER_MAIN inside diff_scroll so scrollbar stays visible/draggable;
	// block starting diff text selection on hidden lines underneath the sticky header.
	if !rect_is_empty(sh.changes.last_sticky_header_rect) && rect_contains(sh.changes.last_sticky_header_rect, mouse) {
		return true
	}
	if sh.md_pressed_link.active do return false
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if (.Hidden in b.flags) || (.No_Touchy in b.flags) || (.Disabled in b.flags) do continue
		if !((.Clickable in b.flags) || (.Draggable in b.flags) || (.Text_Input in b.flags)) do continue
		is_ctrl := (.Text_Input in b.flags) || (.Draggable in b.flags) ||
		           b.role == .Button || b.role == .Tab || b.role == .Menuitem ||
		           b.role == .Checkbox || b.role == .Switch || b.role == .Option || b.role == .Textbox
		if !is_ctrl do continue
		// Skip markdown links: pressing on a link and dragging > 3dp MUST select text!
		if b.role == .Button && b.style.cursor == .Pointer && b.parent != nil && b.parent.role == .Paragraph {
			// Code-block Copy buttons have `.Draw_Background`; link segments do NOT.
			if !(.Draw_Background in b.flags) do continue
		}
		if rect_is_empty(b.rect) || rect_is_empty(b.scissor_rect) do continue
		vis := rect_intersect(b.rect, b.scissor_rect)
		if rect_contains(vis, mouse) do return true
	}
	return false
}

@(private)
sel_scroll_box_for_region :: proc(sh: ^Shell, region: Selection_Region) -> ^UI_Box {
	for tgt in sh.sel_targets {
		if tgt.region == region && tgt.scroll_box != nil && !rect_is_empty(tgt.scroll_box.rect) {
			return tgt.scroll_box
		}
	}
	return nil
}

// ============================================================================
// Per-Frame Selection Interaction & Auto-Scroll (D7, E2, E5)
// ============================================================================

@(private)
sel_begin_transcript_drag_tracking :: proc(sh: ^Shell, region: Selection_Region) {
	if region == .Transcript {
		sh.transcript_sel_started_at_bottom = (sh.transcript_scroll_mode == .Follow_Bottom)
		sh.transcript_sel_scrolled = false
		sh.transcript_was_dragging_sel = true
	}
}

shell_update_selection :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, advance_clock: bool = true) {
	shell_validate_selection(sh, store)

	sel := &sh.selection
	mouse := sh.ui.mouse
	occluded := ui_point_occluded(&sh.ui, mouse, LAYER_MAIN, include_local_controls = true)

	// 1. Primary mouse press
	if sh.ui.mouse_pressed[1] {
		// Click on an overlay (menu, palette, dropdown, modal, toast) or scrollbar drag:
		// do not start selection and do not disturb active selection.
		if occluded || sh.ui.scrollbar_drag_key.u64 != 0 || sh.md_table_drag.active {
			sel.pending_press = false
			sel.dragging = false
		} else if sel_point_over_blocking_control(sh, mouse) {
			// Left press on a non-link button / collapse header / Composer / Answer input:
			// never starts drag; clears active selection (D7).
			sel.pending_press = false
			sel.dragging = false
			if sel.active {
				shell_clear_selection(sh)
			}
		} else if hit_pos, hit_reg, hit_dpath, ok := sel_hit_test_region(sh, store, .None, mouse, clamp_to_bounds = false, for_word = (sh.ui.mouse_click_count == 2)); ok {
			shift_held := (sh.ui.mouse_modifiers & 1) != 0
			cc := sh.ui.mouse_click_count

			if cc >= 3 {
				// Triple-click (and macOS click_count >= 3): select paragraph or code line.
				sh.diff_select_all_eligible = hit_reg == .Diff
				if hit_reg == .Diff {
					sel_set_owned_str(&sel.diff_path, hit_dpath)
					sel_set_owned_str(&sel.caret_diff_path, hit_dpath)
				}
				lo, hi := sel_expand_by_granularity(sh, store, hit_reg, hit_pos, .Paragraph_Or_Line)
				sel.region = hit_reg
				sel.granularity = .Paragraph_Or_Line
				selection_pos_assign(&sel.anchor_lo, lo)
				selection_pos_assign(&sel.anchor_hi, hi)
				selection_pos_assign(&sel.anchor, lo)
				selection_pos_assign(&sel.focus, hi)
				selection_pos_assign(&sel.caret_anchor, lo)
				sel.caret_region = hit_reg
				sel.has_caret_anchor = true
				sel.active = selection_pos_compare(lo, hi, hit_reg, store) != 0
				sel.dragging = true
				sel.pending_press = false
				sel.autoscroll_active = false
				sel.autoscroll_last_s = 0
				sel_begin_transcript_drag_tracking(sh, hit_reg)
				if sel.active {
					shell_clear_text_input_selections(sh, store)
					sel_record_stamp(sh, store)
				}
				md_pressed_link_clear(&sh.md_pressed_link)
				sh.effects.dirty = true
			} else if cc == 2 {
				// Double-click: select word and extend by word on continued drag.
				sh.diff_select_all_eligible = hit_reg == .Diff
				if hit_reg == .Diff {
					sel_set_owned_str(&sel.diff_path, hit_dpath)
					sel_set_owned_str(&sel.caret_diff_path, hit_dpath)
				}
				lo, hi := sel_expand_by_granularity(sh, store, hit_reg, hit_pos, .Word)
				sel.region = hit_reg
				sel.granularity = .Word
				selection_pos_assign(&sel.anchor_lo, lo)
				selection_pos_assign(&sel.anchor_hi, hi)
				selection_pos_assign(&sel.anchor, lo)
				selection_pos_assign(&sel.focus, hi)
				selection_pos_assign(&sel.caret_anchor, lo)
				sel.caret_region = hit_reg
				sel.has_caret_anchor = true
				sel.active = selection_pos_compare(lo, hi, hit_reg, store) != 0
				sel.dragging = true
				sel.pending_press = false
				sel.autoscroll_active = false
				sel.autoscroll_last_s = 0
				sel_begin_transcript_drag_tracking(sh, hit_reg)
				if sel.active {
					shell_clear_text_input_selections(sh, store)
					sel_record_stamp(sh, store)
				}
				md_pressed_link_clear(&sh.md_pressed_link)
				sh.effects.dirty = true
			} else if shift_held &&
			          ((sel.active && sel.region == hit_reg && (hit_reg != .Diff || (sel.diff_path == hit_dpath && sel.anchor.diff_side == hit_pos.diff_side))) ||
			           (sel.has_caret_anchor && sel.caret_region == hit_reg && (hit_reg != .Diff || (sel.caret_diff_path == hit_dpath && sel.caret_anchor.diff_side == hit_pos.diff_side)))) {
				// Shift + Click: move focus to clicked position while keeping anchor (same file section for .Diff).
				sh.diff_select_all_eligible = hit_reg == .Diff
				if !sel.active {
					sel.region = hit_reg
					if hit_reg == .Diff {
						sel_set_owned_str(&sel.diff_path, hit_dpath)
					}
					selection_pos_assign(&sel.anchor, sel.caret_anchor)
				}
				sel.granularity = .Char
				selection_pos_assign(&sel.focus, hit_pos)
				sel.active = selection_pos_compare(sel.anchor, sel.focus, hit_reg, store) != 0
				sel.dragging = true
				sel.pending_press = false
				sel.autoscroll_active = false
				sel.autoscroll_last_s = 0
				sel_begin_transcript_drag_tracking(sh, hit_reg)
				if sel.active {
					shell_clear_text_input_selections(sh, store)
					sel_record_stamp(sh, store)
				}
				md_pressed_link_clear(&sh.md_pressed_link)
				sh.effects.dirty = true
			} else {
				// Single press on selectable text: wait for > 3dp movement before starting drag.
				sh.diff_select_all_eligible = hit_reg == .Diff
				in_existing := false
				if sel.active && sel.region == hit_reg && (hit_reg != .Diff || sel.diff_path == hit_dpath) {
					lo, hi := selection_ordered(sel, store)
					in_existing = selection_pos_compare(hit_pos, lo, hit_reg, store) >= 0 &&
					              selection_pos_compare(hit_pos, hi, hit_reg, store) <= 0
				}
				if sel.active && !in_existing {
					shell_clear_selection(sh, keep_caret = true)
				}
				sel.pending_press = true
				sel.press_in_selection = in_existing
				sel.press_pos = mouse
				sel.press_region = hit_reg
				sel_set_owned_str(&sel.press_diff_path, hit_reg == .Diff ? hit_dpath : "")
				selection_pos_assign(&sel.press_content_pos, hit_pos)
				selection_pos_assign(&sel.caret_anchor, hit_pos)
				sel.caret_region = hit_reg
				sel_set_owned_str(&sel.caret_diff_path, hit_reg == .Diff ? hit_dpath : "")
				sel.has_caret_anchor = true
				sel.dragging = false
				sel.granularity = .Char
			}
		} else {
			// Single press outside any selectable text (empty space, margin, etc.): clear selection.
			sh.diff_select_all_eligible = false
			sel.pending_press = false
			sel.dragging = false
			if sel.active {
				shell_clear_selection(sh)
			}
		}
	}

	// 2. Promote pending press into active drag once pointer moves > 3 dp
	if sel.pending_press && sh.ui.mouse_down[1] {
		dx := mouse.x - sel.press_pos.x
		dy := mouse.y - sel.press_pos.y
		if dx * dx + dy * dy > SEL_DRAG_THRESHOLD_DP * SEL_DRAG_THRESHOLD_DP {
			sel.pending_press = false
			sel.dragging = true
			sel.region = sel.press_region
			if sel.press_region == .Diff {
				sel_set_owned_str(&sel.diff_path, sel.press_diff_path)
			}
			sel.granularity = .Char
			sel.autoscroll_active = false
			sel.autoscroll_last_s = 0
			sel_begin_transcript_drag_tracking(sh, sel.press_region)
			selection_pos_assign(&sel.anchor, sel.press_content_pos)
			selection_pos_assign(&sel.focus, sel.press_content_pos)
			// D7: Dragging from a link selects text and cancels link click activation.
			md_pressed_link_clear(&sh.md_pressed_link)
			shell_clear_text_input_selections(sh, store)
			sh.effects.dirty = true
		}
	}

	// 3. Active drag update + clock-driven edge auto-scroll (D7, E2)
	if sel.dragging && sh.ui.mouse_down[1] {
		// E2: Pointer-triggered rebuilds (`advance_clock == false`) never advance scroll distance;
		// scrolling happens strictly on clock-advancing frames using real elapsed time.
		in_autoscroll_edge := false
		if sb := sel_scroll_box_for_region(sh, sel.region); sb != nil && !rect_is_empty(sb.rect) {
			vh := rect_h(sb.rect)
			max_sy := max(0.0, sb.view_bounds.y - vh)
			if max_sy > 0.5 && (mouse.y < sb.rect.y0 || mouse.y > sb.rect.y1) {
				above := mouse.y < sb.rect.y0
				can_scroll := above ? (sb.scroll.y > 0.01) : (sb.scroll.y < max_sy - 0.01)
				if can_scroll {
					in_autoscroll_edge = true
					if !sel.autoscroll_active {
						sel.autoscroll_active = true
						sel.autoscroll_last_s = now_s
					}
					if advance_clock {
						elapsed := now_s > sel.autoscroll_last_s ? (now_s - sel.autoscroll_last_s) : 0.0
						sel.autoscroll_last_s = now_s
						dt := clamp(f32(elapsed), f32(0.0), f32(0.1))
						if dt > 0.0 {
							dist := above ? (sb.rect.y0 - mouse.y) : (mouse.y - sb.rect.y1)
							speed := clamp(SEL_AUTOSCROLL_MIN_V + dist * SEL_AUTOSCROLL_GAIN, SEL_AUTOSCROLL_MIN_V, SEL_AUTOSCROLL_MAX_V)
							step := speed * dt
							new_sy := clamp(above ? (sb.scroll.y - step) : (sb.scroll.y + step), 0.0, max_sy)
							if abs(new_sy - sb.scroll.y) > 0.01 {
								ui_shift_scroll_children_y(sb, new_sy)
								sb.scroll_target.y = new_sy
								if sel.region == .Transcript {
									sh.transcript_prev_scroll_y = new_sy
									sh.transcript_sel_scrolled = true
									if sh.transcript_scroll_mode == .Follow_Bottom {
										sh.transcript_scroll_mode = .Reader_Place
									}
								}
								sh.effects.dirty = true
							}
						}
					}
					still_can_scroll := above ? (sb.scroll.y > 0.01) : (sb.scroll.y < max_sy - 0.01)
					if still_can_scroll {
						sh.ui.animating = true
					}
				}
			}
		}
		if !in_autoscroll_edge {
			sel.autoscroll_active = false
			sel.autoscroll_last_s = 0
		}

		// Update `focus` to current pointer position (with word / paragraph granularity when applicable)
		drag_side := sel.region == .Diff ? sel.anchor.diff_side : Diff_Side.Unified
		if cur_pos, _, _, ok := sel_hit_test_region(sh, store, sel.region, mouse, clamp_to_bounds = true, for_word = (sel.granularity == .Word), restrict_diff_path = sel.diff_path, restrict_diff_side = drag_side); ok {
			if sel.granularity == .Char {
				if selection_pos_compare(cur_pos, sel.focus, sel.region, store) != 0 {
					selection_pos_assign(&sel.focus, cur_pos)
					sh.effects.dirty = true
				}
			} else {
				w_lo, w_hi := sel_expand_by_granularity(sh, store, sel.region, cur_pos, sel.granularity)
				if selection_pos_compare(w_lo, sel.anchor_lo, sel.region, store) < 0 {
					selection_pos_assign(&sel.anchor, sel.anchor_hi)
					selection_pos_assign(&sel.focus, w_lo)
				} else {
					selection_pos_assign(&sel.anchor, sel.anchor_lo)
					selection_pos_assign(&sel.focus, w_hi)
				}
				sh.effects.dirty = true
			}
			sel.active = selection_pos_compare(sel.anchor, sel.focus, sel.region, store) != 0
			if sel.active {
				shell_clear_text_input_selections(sh, store)
				sel_record_stamp(sh, store)
			}
		}
	}

	// 4. Mouse release or pointer cancel
	if sh.ui.mouse_released[1] || !sh.ui.mouse_down[1] {
		if sel.pending_press {
			// Pressed without moving > 3dp: clear any existing selection on release (D7).
			sel.pending_press = false
			if sel.active {
				shell_clear_selection(sh, keep_caret = true)
			}
		}
		if sel.dragging {
			was_transcript := sel.region == .Transcript
			sel.dragging = false
			sel.autoscroll_active = false
			sel.autoscroll_last_s = 0
			if sel.active {
				sel_record_stamp(sh, store)
			}
			// D7/E5: Fallback in case `shell_sync_transcript_scroll` did not already finalize the
			// release on this frame (e.g., single-frame press+release or transient nil scroll box).
			if was_transcript && sh.transcript_was_dragging_sel {
				sh.transcript_was_dragging_sel = false
				resume_follow := sh.transcript_sel_started_at_bottom && !sh.transcript_sel_scrolled
				sh.transcript_sel_started_at_bottom = false
				sh.transcript_sel_scrolled = false
				if sb := sh.transcript_scroll_box; sb != nil && !rect_is_empty(sb.rect) {
					max_sy := max(0.0, sb.view_bounds.y - rect_h(sb.rect))
					if resume_follow || max_sy - sb.scroll.y <= TRANSCRIPT_AT_END_DP {
						sh.transcript_scroll_mode = .Follow_Bottom
						ui_shift_scroll_children_y(sb, max_sy)
						sb.scroll_target.y = sb.scroll.y
						sh.transcript_prev_scroll_y = sb.scroll.y
					} else {
						sh.transcript_scroll_mode = .Reader_Place
					}
				}
			}
			sh.effects.dirty = true
		}
	}

	// 5. Text cursor (`IBeam`) over selectable text when not occluded and not over a link (`Pointer`) (D7)
	if !occluded && sh.ui.desired_cursor == .Default && !sel_point_over_blocking_control(sh, mouse) {
		if sel.dragging {
			sh.ui.desired_cursor = .IBeam
		} else if _, _, _, ok := sel_hit_test_region(sh, store, .None, mouse, clamp_to_bounds = false); ok {
			sh.ui.desired_cursor = .IBeam
		}
	}
}

// ============================================================================
// D11 Selection Highlight Drawing (Visible Lines Only)
// ============================================================================

selection_highlight_color :: proc(theme: ^Theme, eff_op: f32) -> Color {
	alpha: f32 = (theme.is_dark ? 0.30 : 0.22) * eff_op
	return color_with_alpha(theme.accent_color, alpha)
}

// Returns the selected byte range `[sel_b0, sel_b1)` within a specific Transcript entry/part/block,
// or `has_sel = false` if not selected.
shell_selection_block_range :: proc(
	sh: ^Shell,
	entry_id: string,
	entry_idx: int,
	part: Transcript_Part,
	block_idx: int,
	text_len: int,
) -> (sel_b0, sel_b1: int, has_sel: bool) {
	if sh == nil || !sh.selection.active || sh.selection.region != .Transcript do return 0, 0, false
	sel := &sh.selection

	// Determine endpoint order using cached resolved `entry_idx` (validated before draw).
	a := sel.anchor
	b := sel.focus
	a_before_b := true
	if a.entry_idx != b.entry_idx {
		a_before_b = a.entry_idx < b.entry_idx
	} else if a.part != b.part {
		a_before_b = int(a.part) < int(b.part)
	} else if a.block_idx != b.block_idx {
		a_before_b = a.block_idx < b.block_idx
	} else {
		a_before_b = a.byte_offset <= b.byte_offset
	}
	lo := a_before_b ? a : b
	hi := a_before_b ? b : a

	if entry_idx < lo.entry_idx || entry_idx > hi.entry_idx do return 0, 0, false
	if entry_idx == lo.entry_idx && int(part) < int(lo.part) do return 0, 0, false
	if entry_idx == hi.entry_idx && int(part) > int(hi.part) do return 0, 0, false
	if entry_idx == lo.entry_idx && part == lo.part && block_idx < lo.block_idx do return 0, 0, false
	if entry_idx == hi.entry_idx && part == hi.part && block_idx > hi.block_idx do return 0, 0, false
	_ = entry_id

	s0 := (entry_idx == lo.entry_idx && part == lo.part && block_idx == lo.block_idx) ? clamp(lo.byte_offset, 0, text_len) : 0
	s1 := (entry_idx == hi.entry_idx && part == hi.part && block_idx == hi.block_idx) ? clamp(hi.byte_offset, 0, text_len) : text_len
	if s0 >= s1 && !(entry_idx > lo.entry_idx || part > lo.part || block_idx > lo.block_idx) && !(entry_idx < hi.entry_idx || part < hi.part || block_idx < hi.block_idx) {
		return 0, 0, false
	}
	return s0, s1, true
}

@(private)
sel_run_x_for_byte :: proc(
	ctx: ^UI_Context,
	plain_text: string,
	run: Md_Layout_Run,
	byte_off: int,
	is_end: bool,
) -> f32 {
	if byte_off <= int(run.text_start) do return run.x0
	if byte_off >= int(run.text_end) do return run.x1
	_ = is_end
	rfont := UI_Font_Spec{
		size_dp   = run.font_size,
		weight    = run.bold ? 600 : 400,
		is_mono   = run.is_mono,
		is_italic = run.italic,
	}
	return run.text_x + ui_measure_text(ctx, plain_text[run.text_start:byte_off], rfont)
}

// D11: Draws selection highlight for one visible Markdown line (zero vertical gap via `ln.y0..ln.y1`;
// empty selected lines get a small `6dp` highlight rect).
sel_draw_md_line_highlight :: proc(
	ctx: ^UI_Context,
	dl: ^Draw_List,
	plain_text: string,
	ln: Md_Layout_Line,
	runs: []Md_Layout_Run,
	bx, by: f32,
	sel_b0, sel_b1: int,
	sel_bg: Color,
	clip: Rect,
) {
	if sel_bg.a <= 0.001 do return
	y0 := by + ln.y0
	y1 := by + ln.y1
	lt0 := int(ln.text_start)
	lt1 := int(ln.text_end)

	// Empty line inside selection (e.g., blank line in code block or after hard break)
	if lt0 == lt1 {
		if sel_b0 <= lt0 && sel_b1 > lt0 {
			dl_push_rect(dl, Rect{bx + ln.x0, y0, bx + ln.x0 + SEL_EMPTY_LINE_W_DP, y1}, sel_bg, 0, clip)
		}
		return
	}

	if sel_b1 <= lt0 || sel_b0 >= lt1 do return

	r_end := ln.run_start + ln.run_count
	hx0: f32 = 1e9
	hx1: f32 = -1e9
	for ri := ln.run_start; ri < r_end; ri += 1 {
		run := runs[ri]
		rt0 := int(run.text_start)
		rt1 := int(run.text_end)
		if sel_b1 <= rt0 || sel_b0 >= rt1 do continue
		x0 := sel_run_x_for_byte(ctx, plain_text, run, max(sel_b0, rt0), false)
		x1 := sel_run_x_for_byte(ctx, plain_text, run, min(sel_b1, rt1), true)
		if x0 < hx0 do hx0 = x0
		if x1 > hx1 do hx1 = x1
	}
	if hx1 > hx0 + 0.25 {
		dl_push_rect(dl, Rect{bx + hx0, y0, bx + hx1, y1}, sel_bg, 0, clip)
	}
}

// D11: Draws selection highlight for one visible plain-wrap line (User, Thinking, Tool output).
sel_draw_plain_line_highlight :: proc(
	ctx: ^UI_Context,
	dl: ^Draw_List,
	text: string,
	sp_start, sp_end: u32,
	font: UI_Font_Spec,
	tx, y0, y1: f32,
	sel_b0, sel_b1: int,
	sel_bg: Color,
	clip: Rect,
) {
	if sel_bg.a <= 0.001 do return
	lt0 := int(sp_start)
	lt1 := int(sp_end)
	if lt0 == lt1 {
		if sel_b0 <= lt0 && sel_b1 > lt0 {
			dl_push_rect(dl, Rect{tx, y0, tx + SEL_EMPTY_LINE_W_DP, y1}, sel_bg, 0, clip)
		}
		return
	}
	if sel_b1 <= lt0 || sel_b0 >= lt1 || lt1 > len(text) do return
	lo := max(sel_b0, lt0)
	hi := min(sel_b1, lt1)
	if hi <= lo do return
	x0 := tx + (lo > lt0 ? ui_measure_text(ctx, text[lt0:lo], font) : 0.0)
	x1 := tx + ui_measure_text(ctx, text[lt0:hi], font)
	if x1 > x0 + 0.25 {
		dl_push_rect(dl, Rect{x0, y0, x1, y1}, sel_bg, 0, clip)
	}
}

// D11: Custom draw for File (`cbox`) and Diff (`cd`) code lines so selection highlight paints
// ABOVE the row's Diff green/red background and BELOW the code text with unchanged text color.
code_line_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	d := (^Code_Line_Draw_Data)(box.custom_user)
	if d == nil || d.sh == nil do return
	eff_op := box.draw_opacity
	if eff_op <= 0.001 do return

	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	left_pad := box.style.padding[0]
	tx := r.x0 + left_pad
	font := box.style.font

	// 1. Selection highlight rect (below text, above parent Diff add/del background)
	sel := &d.sh.selection
	if sel.active && ((d.is_diff && sel.region == .Diff && d.diff_file_path == sel.diff_path && d.diff_side == sel.anchor.diff_side) || (!d.is_diff && sel.region == .File)) {
		// Order endpoints directly by line/row coordinates (no store lookup needed at draw time).
		a := sel.anchor
		b := sel.focus
		a_le_b: bool
		if d.is_diff {
			if a.diff_row != b.diff_row do a_le_b = a.diff_row < b.diff_row
			else do a_le_b = a.byte_offset <= b.byte_offset
		} else {
			if a.file_line != b.file_line do a_le_b = a.file_line < b.file_line
			else do a_le_b = a.byte_offset <= b.byte_offset
		}
		lo := a_le_b ? a : b
		hi := a_le_b ? b : a

		in_range := false
		is_lo_line := false
		is_hi_line := false
		if d.is_diff {
			in_range = d.diff_row >= lo.diff_row && d.diff_row <= hi.diff_row
			is_lo_line = d.diff_row == lo.diff_row
			is_hi_line = d.diff_row == hi.diff_row
		} else {
			in_range = d.file_line >= lo.file_line && d.file_line <= hi.file_line
			is_lo_line = d.file_line == lo.file_line
			is_hi_line = d.file_line == hi.file_line
		}

		if in_range {
			sel_b0 := is_lo_line ? clamp(lo.byte_offset, 0, d.full_line_len) : 0
			sel_b1 := is_hi_line ? clamp(hi.byte_offset, 0, d.full_line_len) : d.full_line_len
			sel_bg := selection_highlight_color(&d.sh.theme, eff_op)
			seg0 := int(d.line_rel_start)
			seg1 := int(d.line_rel_end)
			if seg0 == seg1 {
				// Empty source line inside a multi-line selection gets a small highlight strip.
				if !is_lo_line || !is_hi_line {
					dl_push_rect(dl, Rect{tx, r.y0, tx + SEL_EMPTY_LINE_W_DP, r.y1}, sel_bg, 0, clip)
				}
			} else if sel_b1 > seg0 && sel_b0 < seg1 && len(box.text) == seg1 - seg0 {
				l0 := max(sel_b0, seg0) - seg0
				l1 := min(sel_b1, seg1) - seg0
				if l1 > l0 {
					x0 := tx + (l0 > 0 ? ui_measure_text(ctx, box.text[:l0], font) : 0.0)
					x1 := tx + ui_measure_text(ctx, box.text[:l1], font)
					if x1 > x0 + 0.25 {
						dl_push_rect(dl, Rect{x0, r.y0, x1, r.y1}, sel_bg, 0, clip)
					}
				}
			}
		}
	}

	// 2. Code text (exact same baseline & color as `.Draw_Text`)
	ty := r.y0 + (rect_h(r) - font.size_dp) * 0.5 - 0.25
	if len(box.text) > 0 {
		tc := color_with_alpha(box.style.text_color, box.style.text_color.a * eff_op)
		dl_push_text(dl, tx, ty, box.text, font.size_dp, tc, font.is_mono, clip, font.weight >= 600, font.is_italic)
	}
	// 3. Subtle muted no-newline indicator (not selectable, never copied)
	if d.no_newline_end {
		text_w := len(box.text) > 0 ? ui_measure_text(ctx, box.text, font) : 0.0
		marker := shell_tr(d.sh, .Changes_No_Newline)
		mc := color_with_alpha(d.sh.theme.text_muted_color, d.sh.theme.text_muted_color.a * eff_op * 0.75)
		dl_push_text(dl, tx + text_w + 8.0, ty + 0.5, marker, max(9.5, font.size_dp - 1.5), mc, false, clip, false, true)
	}
}
