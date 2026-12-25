package pi_odin_ime

import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

// Pre-edit IME composition, UTF-8 text buffer, shared word boundary rules, and undo/redo history
// driven by `NSTextInputClient` (macOS) and `IMM32` / `CoreTextEditContext` (WinUI 3).

UNDO_MAX_BYTES :: 4 * 1024 * 1024 // 4 MiB total retained history cap (S6-A A1)

Composition :: struct {
	active:    bool,
	marked:    string,
	sel_start: i32,
	sel_len:   i32,
}

Caret_Rect :: struct {
	x: f32,
	y: f32,
	w: f32,
	h: f32,
}

Char_Class :: enum u8 {
	Whitespace = 0,
	Word_Ascii,
	CJK,
	Punct,
}

Edit_Source :: enum u8 {
	Typing = 0,
	Paste,
	Ime_Commit,
	Quote,
	Backspace,
	Delete_Forward,
	Cut,
	Atomic,
}

Undo_Kind :: enum u8 {
	Atomic = 0,
	Typing,
	Backspace,
	Delete_Forward,
}

Undo_Entry :: struct {
	pos:                   int,
	deleted:               string,
	inserted:              string,
	before_cursor:         int,
	before_anchor:         int,
	after_cursor:          int,
	after_anchor:          int,
	kind:                  Undo_Kind,
	typing_saw_whitespace: bool,
}

Undo_History :: struct {
	undo_stack: [dynamic]Undo_Entry,
	redo_stack: [dynamic]Undo_Entry,
	undo_bytes: int,
	redo_bytes: int,
	can_merge:  bool,
}

Text_Buffer :: struct {
	data:    [dynamic]u8,
	cursor:  int, // byte offset into `data`, always UTF-8 rune-aligned
	anchor:  int, // selection anchor byte offset
	version: u64, // incremented whenever `data` changes
	history: Undo_History,
}

// ============================================================================
// Shared Word Boundary Classification (reused by `ui/selection.odin` & `Text_Buffer`)
// ============================================================================

is_cjk_word_rune :: proc(r: rune) -> bool {
	// CJK ideographs, Hiragana, Katakana, Hangul, Bopomofo (excluding CJK punctuation 0x3000..0x303F, FF00..FF60).
	if (r >= 0x4E00 && r <= 0x9FFF) ||
	   (r >= 0x3400 && r <= 0x4DBF) ||
	   (r >= 0xF900 && r <= 0xFAFF) ||
	   (r >= 0x20000 && r <= 0x2FA1F) ||
	   (r >= 0x3040 && r <= 0x309F) ||
	   (r >= 0x30A0 && r <= 0x30FF) ||
	   (r >= 0x31F0 && r <= 0x31FF) ||
	   (r >= 0xAC00 && r <= 0xD7AF) ||
	   (r >= 0x1100 && r <= 0x11FF) ||
	   (r >= 0x3130 && r <= 0x318F) ||
	   (r >= 0x3100 && r <= 0x312F) {
		return true
	}
	return false
}

classify_rune :: proc(r: rune) -> Char_Class {
	if r == ' ' || r == '\t' || r == '\n' || r == '\r' || r == 0x00A0 || r == 0x3000 {
		return .Whitespace
	}
	if is_cjk_word_rune(r) {
		return .CJK
	}
	if r == '_' || (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
		return .Word_Ascii
	}
	if r >= 0x80 && (unicode.is_letter(r) || unicode.is_digit(r)) {
		return .Word_Ascii
	}
	return .Punct
}

snap_rune_boundary :: proc(s: string, byte_off: int) -> int {
	off := clamp(byte_off, 0, len(s))
	for off > 0 && off < len(s) && (s[off] & 0xC0) == 0x80 {
		off -= 1
	}
	return off
}

prev_rune_in_string :: proc(s: string, offset: int) -> (r: rune, start: int) {
	if offset <= 0 || len(s) == 0 do return 0, 0
	i := min(offset, len(s)) - 1
	for i > 0 && (s[i] & 0xC0) == 0x80 {
		i -= 1
	}
	rr, _ := utf8.decode_rune_in_string(s[i:])
	return rr, i
}

// Unified word boundary rules (D7 & S6-A A1):
// - Contiguous ASCII/Latin letters, digits, and `_` form one word;
// - Contiguous CJK text forms one segment until punctuation or whitespace;
// - Punctuation selects a single rune.
word_bounds_in_text :: proc(text: string, byte_off: int) -> (lo, hi: int) {
	if len(text) == 0 do return 0, 0
	off := snap_rune_boundary(text, byte_off)
	// If clicking right at the end (or on '\n'), look at the preceding rune if on the same line.
	r: rune
	rlen: int
	r_start := off
	if off >= len(text) || text[off] == '\n' {
		if off > 0 && text[off - 1] != '\n' {
			r, r_start = prev_rune_in_string(text, off)
			rlen = off - r_start
		} else {
			return off, off
		}
	} else {
		r, rlen = utf8.decode_rune_in_string(text[off:])
		if rlen <= 0 do rlen = 1
	}
	r_end := min(len(text), r_start + rlen)
	cls := classify_rune(r)

	if cls == .Punct {
		return r_start, r_end
	}

	lo = r_start
	for lo > 0 {
		pr, pstart := prev_rune_in_string(text, lo)
		if pr == '\n' || classify_rune(pr) != cls do break
		lo = pstart
	}
	hi = r_end
	for hi < len(text) {
		nr, nlen := utf8.decode_rune_in_string(text[hi:])
		if nlen <= 0 do break
		if nr == '\n' || classify_rune(nr) != cls do break
		hi += nlen
	}
	return lo, hi
}

// Hard-newline paragraph bounds `[lo, hi)` (excluding '\n') for triple-click selection.
paragraph_bounds_in_text :: proc(text: string, byte_off: int) -> (lo, hi: int) {
	if len(text) == 0 do return 0, 0
	off := snap_rune_boundary(text, byte_off)
	lo = off
	for lo > 0 && text[lo - 1] != '\n' {
		lo -= 1
	}
	hi = off
	for hi < len(text) && text[hi] != '\n' {
		hi += 1
	}
	return lo, hi
}

word_left_offset :: proc(text: string, byte_off: int) -> int {
	i := snap_rune_boundary(text, byte_off)
	if i <= 0 do return 0
	r, prev := prev_rune_in_string(text, i)
	if r == '\n' do return prev
	for i > 0 {
		pr, pstart := prev_rune_in_string(text, i)
		if pr == '\n' || classify_rune(pr) != .Whitespace do break
		i = pstart
	}
	if i <= 0 do return 0
	r2, prev2 := prev_rune_in_string(text, i)
	if r2 == '\n' do return i
	lo, _ := word_bounds_in_text(text, prev2)
	return lo
}

// macOS `⌥→` / `⌥⌦`: stops at the end of the word.
word_right_end_offset :: proc(text: string, byte_off: int) -> int {
	i := snap_rune_boundary(text, byte_off)
	if i >= len(text) do return len(text)
	if text[i] == '\n' do return i + 1
	for i < len(text) {
		if text[i] == '\n' do return i
		r, rlen := utf8.decode_rune_in_string(text[i:])
		if rlen <= 0 do rlen = 1
		if classify_rune(r) != .Whitespace do break
		i += rlen
	}
	if i >= len(text) || text[i] == '\n' do return i
	_, hi := word_bounds_in_text(text, i)
	return hi
}

// Windows `Ctrl+→` / `Ctrl+Delete`: stops at the start of the next word.
word_right_next_start_offset :: proc(text: string, byte_off: int) -> int {
	i := snap_rune_boundary(text, byte_off)
	if i >= len(text) do return len(text)
	if text[i] == '\n' do return i + 1
	r, _ := utf8.decode_rune_in_string(text[i:])
	if classify_rune(r) != .Whitespace {
		_, hi := word_bounds_in_text(text, i)
		i = hi
	}
	for i < len(text) {
		if text[i] == '\n' do break
		nr, rlen := utf8.decode_rune_in_string(text[i:])
		if rlen <= 0 do rlen = 1
		if classify_rune(nr) != .Whitespace do break
		i += rlen
	}
	return i
}

// ============================================================================
// Undo / Redo History Management
// ============================================================================

@(private)
undo_entry_destroy :: proc(e: ^Undo_Entry) {
	if len(e.deleted) > 0 {
		delete(e.deleted)
		e.deleted = ""
	}
	if len(e.inserted) > 0 {
		delete(e.inserted)
		e.inserted = ""
	}
}

@(private)
undo_entry_size :: #force_inline proc(e: Undo_Entry) -> int {
	return size_of(Undo_Entry) + len(e.deleted) + len(e.inserted)
}

undo_history_clear :: proc(h: ^Undo_History) {
	for &e in h.undo_stack do undo_entry_destroy(&e)
	clear(&h.undo_stack)
	for &e in h.redo_stack do undo_entry_destroy(&e)
	clear(&h.redo_stack)
	h.undo_bytes = 0
	h.redo_bytes = 0
	h.can_merge = false
}

undo_history_destroy :: proc(h: ^Undo_History) {
	undo_history_clear(h)
	delete(h.undo_stack)
	delete(h.redo_stack)
	h^ = {}
}

// Moves ownership of `src` into `dst` (destroying any previous entries in `dst`) and empties `src`.
undo_history_move :: proc(dst, src: ^Undo_History) {
	if dst == src do return
	undo_history_destroy(dst)
	dst^ = src^
	src^ = {}
}

undo_history_total_bytes :: proc(h: ^Undo_History) -> int {
	return h.undo_bytes + h.redo_bytes
}

@(private)
undo_history_clear_redo :: proc(h: ^Undo_History) {
	for &e in h.redo_stack do undo_entry_destroy(&e)
	clear(&h.redo_stack)
	h.redo_bytes = 0
}

@(private)
undo_history_trim_to_cap :: proc(h: ^Undo_History) {
	for len(h.undo_stack) > 0 && (h.undo_bytes + h.redo_bytes) > UNDO_MAX_BYTES {
		oldest := h.undo_stack[0]
		h.undo_bytes -= undo_entry_size(oldest)
		undo_entry_destroy(&oldest)
		ordered_remove(&h.undo_stack, 0)
	}
	if h.undo_bytes < 0 do h.undo_bytes = 0
}

@(private)
is_all_whitespace :: proc(s: string) -> bool {
	if len(s) == 0 do return false
	for r in s {
		if classify_rune(r) != .Whitespace do return false
	}
	return true
}

// ============================================================================
// Text_Buffer Core & Undo-Tracked Mutations
// ============================================================================

text_buffer_destroy :: proc(buf: ^Text_Buffer) {
	delete(buf.data)
	undo_history_destroy(&buf.history)
	buf.cursor = 0
	buf.anchor = 0
	buf.version = 0
}

text_buffer_clear :: proc(buf: ^Text_Buffer) {
	if len(buf.data) > 0 {
		clear(&buf.data)
		buf.version += 1
	}
	buf.cursor = 0
	buf.anchor = 0
	undo_history_clear(&buf.history)
}

text_buffer_clear_history :: proc(buf: ^Text_Buffer) {
	undo_history_clear(&buf.history)
}

text_buffer_break_undo :: proc(buf: ^Text_Buffer) {
	buf.history.can_merge = false
}

// Replaces buffer bytes without pushing an undo record (used when loading a saved draft or migrating).
text_buffer_load_raw :: proc(buf: ^Text_Buffer, text: string, cursor, anchor: int) {
	clear(&buf.data)
	if len(text) > 0 {
		bytes := transmute([]u8)text
		append(&buf.data, ..bytes)
	}
	s := string(buf.data[:])
	buf.cursor = snap_rune_boundary(s, cursor)
	buf.anchor = snap_rune_boundary(s, anchor)
	buf.version += 1
}

text_buffer_string :: proc(buf: ^Text_Buffer) -> string {
	return string(buf.data[:])
}

text_buffer_has_selection :: proc(buf: ^Text_Buffer) -> bool {
	return buf.cursor != buf.anchor
}

text_buffer_selection_range :: proc(buf: ^Text_Buffer) -> (lo, hi: int) {
	c := clamp(buf.cursor, 0, len(buf.data))
	a := clamp(buf.anchor, 0, len(buf.data))
	if c < a {
		return c, a
	}
	return a, c
}

text_buffer_selected_string :: proc(buf: ^Text_Buffer) -> string {
	lo, hi := text_buffer_selection_range(buf)
	if lo >= hi {
		return ""
	}
	return string(buf.data[lo:hi])
}

text_buffer_set_cursor :: proc(buf: ^Text_Buffer, byte_off: int, extend_sel: bool) {
	pos := snap_rune_boundary(string(buf.data[:]), byte_off)
	buf.cursor = pos
	if !extend_sel {
		buf.anchor = pos
	}
	buf.history.can_merge = false
}

text_buffer_set_selection :: proc(buf: ^Text_Buffer, anchor_off, cursor_off: int) {
	s := string(buf.data[:])
	buf.anchor = snap_rune_boundary(s, anchor_off)
	buf.cursor = snap_rune_boundary(s, cursor_off)
	buf.history.can_merge = false
}

text_buffer_clear_selection :: proc(buf: ^Text_Buffer) {
	buf.anchor = buf.cursor
	buf.history.can_merge = false
}

// Core undo-tracked mutation primitive: every modification to `buf.data` flows through here.
text_buffer_replace_range :: proc(buf: ^Text_Buffer, lo_in, hi_in: int, utf8_text: string, source: Edit_Source = .Atomic) -> bool {
	s := string(buf.data[:])
	lo := snap_rune_boundary(s, lo_in)
	hi := snap_rune_boundary(s, hi_in)
	if hi < lo do lo, hi = hi, lo
	if lo == hi && len(utf8_text) == 0 {
		return false
	}

	before_cursor := clamp(buf.cursor, 0, len(buf.data))
	before_anchor := clamp(buf.anchor, 0, len(buf.data))
	deleted_slice := lo < hi ? string(buf.data[lo:hi]) : ""
	deleted_copy := len(deleted_slice) > 0 ? strings.clone(deleted_slice) : ""

	if lo < hi {
		remove_range(&buf.data, lo, hi)
	}
	if len(utf8_text) > 0 {
		bytes := transmute([]u8)utf8_text
		inject_at_elems(&buf.data, lo, ..bytes)
	}
	buf.cursor = lo + len(utf8_text)
	buf.anchor = buf.cursor
	buf.version += 1

	h := &buf.history
	undo_history_clear_redo(h)

	// Coalescing rules (S6-A A1):
	// - Contiguous typing coalesces, breaking on whitespace->non-whitespace (word boundary), newline, cursor move, or edit kind change.
	// - Contiguous single-step Backspace (and Delete_Forward) coalesce.
	// - Paste, IME commit, Cut, Quote, Atomic are each a single undoable step and never coalesce.
	merged := false
	has_nl := strings.index_byte(utf8_text, '\n') >= 0
	is_ws := is_all_whitespace(utf8_text)

	if source == .Typing && len(deleted_copy) == 0 && len(utf8_text) > 0 && !has_nl {
		if h.can_merge && len(h.undo_stack) > 0 {
			top := &h.undo_stack[len(h.undo_stack) - 1]
			if top.kind == .Typing && lo == top.pos + len(top.inserted) {
				if !(top.typing_saw_whitespace && !is_ws) {
					combined := strings.concatenate({top.inserted, utf8_text})
					delete(top.inserted)
					top.inserted = combined
					top.after_cursor = buf.cursor
					top.after_anchor = buf.anchor
					if is_ws {
						top.typing_saw_whitespace = true
					}
					h.undo_bytes += len(utf8_text)
					merged = true
				}
			}
		}
		if !merged {
			entry := Undo_Entry{
				pos                   = lo,
				deleted               = "",
				inserted              = strings.clone(utf8_text),
				before_cursor         = before_cursor,
				before_anchor         = before_anchor,
				after_cursor          = buf.cursor,
				after_anchor          = buf.anchor,
				kind                  = .Typing,
				typing_saw_whitespace = is_ws,
			}
			append(&h.undo_stack, entry)
			h.undo_bytes += undo_entry_size(entry)
		}
		h.can_merge = true
		undo_history_trim_to_cap(h)
		return true
	}

	if source == .Backspace && len(utf8_text) == 0 && len(deleted_copy) > 0 {
		if h.can_merge && len(h.undo_stack) > 0 {
			top := &h.undo_stack[len(h.undo_stack) - 1]
			if top.kind == .Backspace && len(top.inserted) == 0 && hi == top.pos {
				combined := strings.concatenate({deleted_copy, top.deleted})
				delete(top.deleted)
				delete(deleted_copy)
				top.deleted = combined
				top.pos = lo
				top.after_cursor = buf.cursor
				top.after_anchor = buf.anchor
				h.undo_bytes += (hi - lo)
				merged = true
			}
		}
		if !merged {
			entry := Undo_Entry{
				pos           = lo,
				deleted       = deleted_copy,
				inserted      = "",
				before_cursor = before_cursor,
				before_anchor = before_anchor,
				after_cursor  = buf.cursor,
				after_anchor  = buf.anchor,
				kind          = .Backspace,
			}
			append(&h.undo_stack, entry)
			h.undo_bytes += undo_entry_size(entry)
		}
		h.can_merge = true
		undo_history_trim_to_cap(h)
		return true
	}

	if source == .Delete_Forward && len(utf8_text) == 0 && len(deleted_copy) > 0 {
		if h.can_merge && len(h.undo_stack) > 0 {
			top := &h.undo_stack[len(h.undo_stack) - 1]
			if top.kind == .Delete_Forward && len(top.inserted) == 0 && lo == top.pos {
				combined := strings.concatenate({top.deleted, deleted_copy})
				delete(top.deleted)
				delete(deleted_copy)
				top.deleted = combined
				top.after_cursor = buf.cursor
				top.after_anchor = buf.anchor
				h.undo_bytes += (hi - lo)
				merged = true
			}
		}
		if !merged {
			entry := Undo_Entry{
				pos           = lo,
				deleted       = deleted_copy,
				inserted      = "",
				before_cursor = before_cursor,
				before_anchor = before_anchor,
				after_cursor  = buf.cursor,
				after_anchor  = buf.anchor,
				kind          = .Delete_Forward,
			}
			append(&h.undo_stack, entry)
			h.undo_bytes += undo_entry_size(entry)
		}
		h.can_merge = true
		undo_history_trim_to_cap(h)
		return true
	}

	// Non-coalescing atomic entry (newline, selection replacement, paste, IME commit, cut, quote, word/line delete).
	entry := Undo_Entry{
		pos           = lo,
		deleted       = deleted_copy,
		inserted      = len(utf8_text) > 0 ? strings.clone(utf8_text) : "",
		before_cursor = before_cursor,
		before_anchor = before_anchor,
		after_cursor  = buf.cursor,
		after_anchor  = buf.anchor,
		kind          = .Atomic,
	}
	append(&h.undo_stack, entry)
	h.undo_bytes += undo_entry_size(entry)
	h.can_merge = false
	undo_history_trim_to_cap(h)
	return true
}

text_buffer_delete_selection :: proc(buf: ^Text_Buffer, source: Edit_Source = .Atomic) -> bool {
	lo, hi := text_buffer_selection_range(buf)
	if lo >= hi {
		return false
	}
	return text_buffer_replace_range(buf, lo, hi, "", source)
}

text_buffer_insert :: proc(buf: ^Text_Buffer, utf8_text: string, source: Edit_Source = .Typing) {
	if len(utf8_text) == 0 {
		return
	}
	lo, hi := text_buffer_selection_range(buf)
	eff_source := source
	if lo < hi && eff_source == .Typing {
		// Replacing a selection breaks typing coalescing so undo restores the replaced selection.
		eff_source = .Atomic
	}
	_ = text_buffer_replace_range(buf, lo, hi, utf8_text, eff_source)
}

text_buffer_backspace :: proc(buf: ^Text_Buffer) -> bool {
	if text_buffer_has_selection(buf) {
		return text_buffer_delete_selection(buf, .Atomic)
	}
	if buf.cursor <= 0 || len(buf.data) == 0 {
		return false
	}
	prev := prev_rune_offset(buf.data[:], buf.cursor)
	return text_buffer_replace_range(buf, prev, buf.cursor, "", .Backspace)
}

text_buffer_delete_forward :: proc(buf: ^Text_Buffer) -> bool {
	if text_buffer_has_selection(buf) {
		return text_buffer_delete_selection(buf, .Atomic)
	}
	if buf.cursor >= len(buf.data) {
		return false
	}
	next := next_rune_offset(buf.data[:], buf.cursor)
	return text_buffer_replace_range(buf, buf.cursor, next, "", .Delete_Forward)
}

text_buffer_delete_word_backward :: proc(buf: ^Text_Buffer) -> bool {
	if text_buffer_has_selection(buf) {
		return text_buffer_delete_selection(buf, .Atomic)
	}
	if buf.cursor <= 0 || len(buf.data) == 0 {
		return false
	}
	target := word_left_offset(string(buf.data[:]), buf.cursor)
	if target >= buf.cursor do return false
	return text_buffer_replace_range(buf, target, buf.cursor, "", .Atomic)
}

text_buffer_delete_word_forward :: proc(buf: ^Text_Buffer, to_next_word_start: bool = false) -> bool {
	if text_buffer_has_selection(buf) {
		return text_buffer_delete_selection(buf, .Atomic)
	}
	if buf.cursor >= len(buf.data) {
		return false
	}
	src := string(buf.data[:])
	target := to_next_word_start ? word_right_next_start_offset(src, buf.cursor) : word_right_end_offset(src, buf.cursor)
	if target <= buf.cursor do return false
	return text_buffer_replace_range(buf, buf.cursor, target, "", .Atomic)
}

text_buffer_hard_line_start :: proc(buf: ^Text_Buffer) -> int {
	lo, _ := paragraph_bounds_in_text(string(buf.data[:]), buf.cursor)
	return lo
}

text_buffer_delete_to_line_start :: proc(buf: ^Text_Buffer, line_start_byte: int = -1) -> bool {
	if text_buffer_has_selection(buf) {
		return text_buffer_delete_selection(buf, .Atomic)
	}
	if buf.cursor <= 0 || len(buf.data) == 0 {
		return false
	}
	start := line_start_byte >= 0 ? line_start_byte : text_buffer_hard_line_start(buf)
	start = snap_rune_boundary(string(buf.data[:]), start)
	if start >= buf.cursor {
		// B4: On macOS, ⌘⌫ at line start deletes the preceding rune (typically '\n'),
		// allowing repeated presses to delete upward line by line.
		prev := prev_rune_offset(buf.data[:], buf.cursor)
		return text_buffer_replace_range(buf, prev, buf.cursor, "", .Atomic)
	}
	return text_buffer_replace_range(buf, start, buf.cursor, "", .Atomic)
}

// Cuts selected text into `allocator` as a single undoable edit; returns `("", false)` when no selection exists.
text_buffer_cut :: proc(buf: ^Text_Buffer, allocator := context.temp_allocator) -> (cut: string, ok: bool) {
	lo, hi := text_buffer_selection_range(buf)
	if lo >= hi {
		return "", false
	}
	cut = strings.clone(string(buf.data[lo:hi]), allocator)
	_ = text_buffer_replace_range(buf, lo, hi, "", .Cut)
	return cut, true
}

text_buffer_can_undo :: proc(buf: ^Text_Buffer) -> bool {
	return len(buf.history.undo_stack) > 0
}

text_buffer_can_redo :: proc(buf: ^Text_Buffer) -> bool {
	return len(buf.history.redo_stack) > 0
}

text_buffer_undo :: proc(buf: ^Text_Buffer) -> bool {
	h := &buf.history
	if len(h.undo_stack) == 0 do return false
	e := pop(&h.undo_stack)
	sz := undo_entry_size(e)
	h.undo_bytes = max(0, h.undo_bytes - sz)

	ins_end := clamp(e.pos + len(e.inserted), 0, len(buf.data))
	pos := clamp(e.pos, 0, len(buf.data))
	if pos < ins_end {
		remove_range(&buf.data, pos, ins_end)
	}
	if len(e.deleted) > 0 {
		bytes := transmute([]u8)e.deleted
		inject_at_elems(&buf.data, pos, ..bytes)
	}
	s := string(buf.data[:])
	buf.cursor = snap_rune_boundary(s, e.before_cursor)
	buf.anchor = snap_rune_boundary(s, e.before_anchor)
	buf.version += 1
	h.can_merge = false

	append(&h.redo_stack, e)
	h.redo_bytes += sz
	return true
}

text_buffer_redo :: proc(buf: ^Text_Buffer) -> bool {
	h := &buf.history
	if len(h.redo_stack) == 0 do return false
	e := pop(&h.redo_stack)
	sz := undo_entry_size(e)
	h.redo_bytes = max(0, h.redo_bytes - sz)

	del_end := clamp(e.pos + len(e.deleted), 0, len(buf.data))
	pos := clamp(e.pos, 0, len(buf.data))
	if pos < del_end {
		remove_range(&buf.data, pos, del_end)
	}
	if len(e.inserted) > 0 {
		bytes := transmute([]u8)e.inserted
		inject_at_elems(&buf.data, pos, ..bytes)
	}
	s := string(buf.data[:])
	buf.cursor = snap_rune_boundary(s, e.after_cursor)
	buf.anchor = snap_rune_boundary(s, e.after_anchor)
	buf.version += 1
	h.can_merge = false

	append(&h.undo_stack, e)
	h.undo_bytes += sz
	return true
}

text_buffer_move_left :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.history.can_merge = false
	if !extend_sel && text_buffer_has_selection(buf) {
		lo, _ := text_buffer_selection_range(buf)
		buf.cursor = lo
		buf.anchor = lo
		return
	}
	buf.cursor = prev_rune_offset(buf.data[:], buf.cursor)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_move_right :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.history.can_merge = false
	if !extend_sel && text_buffer_has_selection(buf) {
		_, hi := text_buffer_selection_range(buf)
		buf.cursor = hi
		buf.anchor = hi
		return
	}
	buf.cursor = next_rune_offset(buf.data[:], buf.cursor)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_move_word_left :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.history.can_merge = false
	if !extend_sel && text_buffer_has_selection(buf) {
		lo, _ := text_buffer_selection_range(buf)
		buf.cursor = lo
		buf.anchor = lo
		return
	}
	buf.cursor = word_left_offset(string(buf.data[:]), buf.cursor)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_move_word_right :: proc(buf: ^Text_Buffer, extend_sel: bool, to_next_word_start: bool = false) {
	buf.history.can_merge = false
	if !extend_sel && text_buffer_has_selection(buf) {
		_, hi := text_buffer_selection_range(buf)
		buf.cursor = hi
		buf.anchor = hi
		return
	}
	src := string(buf.data[:])
	buf.cursor = to_next_word_start ? word_right_next_start_offset(src, buf.cursor) : word_right_end_offset(src, buf.cursor)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_move_home :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.history.can_merge = false
	buf.cursor = 0
	if !extend_sel {
		buf.anchor = 0
	}
}

text_buffer_move_end :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.history.can_merge = false
	buf.cursor = len(buf.data)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_select_all :: proc(buf: ^Text_Buffer) {
	buf.history.can_merge = false
	buf.anchor = 0
	buf.cursor = len(buf.data)
}

// ============================================================================
// IME Pre-edit Composition
// ============================================================================

composition_destroy :: proc(comp: ^Composition) {
	if len(comp.marked) > 0 {
		delete(comp.marked)
		comp.marked = ""
	}
	comp.active = false
	comp.sel_start = 0
	comp.sel_len = 0
}

composition_set :: proc(comp: ^Composition, marked: string, sel_start, sel_len: i32) {
	if len(comp.marked) > 0 {
		delete(comp.marked)
		comp.marked = ""
	}
	if len(marked) == 0 {
		comp.active = false
		comp.sel_start = 0
		comp.sel_len = 0
		return
	}
	comp.active = true
	comp.marked = strings.clone(marked)
	comp.sel_start = max(0, sel_start)
	comp.sel_len = max(0, sel_len)
}

composition_commit :: proc(comp: ^Composition, buf: ^Text_Buffer, committed: string) {
	composition_destroy(comp)
	if len(committed) > 0 {
		text_buffer_insert(buf, committed, .Ime_Commit)
	}
}

Display_Composition :: struct {
	full_text:     string, // allocated with caller's allocator
	preedit_start: int,    // byte offset in full_text
	preedit_end:   int,    // byte offset in full_text
	caret_byte:    int,    // byte offset in full_text for IME/cursor placement
}

build_display_text :: proc(buf: ^Text_Buffer, comp: ^Composition, allocator := context.temp_allocator) -> Display_Composition {
	src := text_buffer_string(buf)
	pos := clamp(buf.cursor, 0, len(src))
	if !comp.active || len(comp.marked) == 0 {
		return Display_Composition{
			full_text     = strings.clone(src, allocator),
			preedit_start = pos,
			preedit_end   = pos,
			caret_byte    = pos,
		}
	}

	// B1: During active composition with a selection, hide the selected range visually and
	// anchor preedit at selection start. Buffer data/selection remain untouched until commit.
	lo, hi := text_buffer_selection_range(buf)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, src[:lo])
	pre_start := strings.builder_len(b)
	strings.write_string(&b, comp.marked)
	pre_end := strings.builder_len(b)
	strings.write_string(&b, src[hi:])

	// Map `sel_start + sel_len` (UTF-8 rune count from platform IME) to exact byte offset in `comp.marked`.
	rel_caret := rune_index_to_byte_offset(comp.marked, int(comp.sel_start + comp.sel_len))
	caret_byte := pre_start + rel_caret

	return Display_Composition{
		full_text     = strings.to_string(b),
		preedit_start = pre_start,
		preedit_end   = pre_end,
		caret_byte    = caret_byte,
	}
}

@(private)
rune_index_to_byte_offset :: proc(s: string, rune_idx: int) -> int {
	if rune_idx <= 0 || len(s) == 0 do return 0
	count := 0
	for _, bi in s {
		if count == rune_idx {
			return bi
		}
		count += 1
	}
	return len(s)
}

caret_rect_changed :: proc(a, b: Caret_Rect) -> bool {
	return abs(a.x - b.x) > 0.5 || abs(a.y - b.y) > 0.5 || abs(a.w - b.w) > 0.5 || abs(a.h - b.h) > 0.5
}

@(private)
prev_rune_offset :: proc(data: []u8, offset: int) -> int {
	if offset <= 0 || len(data) == 0 {
		return 0
	}
	i := min(offset, len(data)) - 1
	for i > 0 && (data[i] & 0xC0) == 0x80 {
		i -= 1
	}
	return i
}

@(private)
next_rune_offset :: proc(data: []u8, offset: int) -> int {
	if offset >= len(data) {
		return len(data)
	}
	_, size := utf8.decode_rune_in_bytes(data[offset:])
	if size <= 0 {
		return min(offset + 1, len(data))
	}
	return min(offset + size, len(data))
}
