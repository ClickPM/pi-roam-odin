package pi_odin_ime

import "core:strings"
import "core:unicode/utf8"

// Pre-edit IME composition and UTF-8 text buffer driven by `NSTextInputClient` (macOS)
// and `CoreTextServicesManager` / `CoreTextEditContext` (WinUI 3).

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

Text_Buffer :: struct {
	data:   [dynamic]u8,
	cursor: int, // byte offset into `data`, always UTF-8 rune-aligned
	anchor: int, // selection anchor byte offset
}

text_buffer_destroy :: proc(buf: ^Text_Buffer) {
	delete(buf.data)
	buf.cursor = 0
	buf.anchor = 0
}

text_buffer_clear :: proc(buf: ^Text_Buffer) {
	clear(&buf.data)
	buf.cursor = 0
	buf.anchor = 0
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

text_buffer_delete_selection :: proc(buf: ^Text_Buffer) -> bool {
	lo, hi := text_buffer_selection_range(buf)
	if lo >= hi {
		return false
	}
	remove_range(&buf.data, lo, hi)
	buf.cursor = lo
	buf.anchor = lo
	return true
}

text_buffer_insert :: proc(buf: ^Text_Buffer, utf8_text: string) {
	if len(utf8_text) == 0 {
		return
	}
	text_buffer_delete_selection(buf)
	pos := clamp(buf.cursor, 0, len(buf.data))
	bytes := transmute([]u8)utf8_text
	inject_at_elems(&buf.data, pos, ..bytes)
	buf.cursor = pos + len(bytes)
	buf.anchor = buf.cursor
}

text_buffer_backspace :: proc(buf: ^Text_Buffer) -> bool {
	if text_buffer_delete_selection(buf) {
		return true
	}
	if buf.cursor <= 0 || len(buf.data) == 0 {
		return false
	}
	prev := prev_rune_offset(buf.data[:], buf.cursor)
	remove_range(&buf.data, prev, buf.cursor)
	buf.cursor = prev
	buf.anchor = prev
	return true
}

text_buffer_delete_forward :: proc(buf: ^Text_Buffer) -> bool {
	if text_buffer_delete_selection(buf) {
		return true
	}
	if buf.cursor >= len(buf.data) {
		return false
	}
	next := next_rune_offset(buf.data[:], buf.cursor)
	remove_range(&buf.data, buf.cursor, next)
	buf.anchor = buf.cursor
	return true
}

text_buffer_move_left :: proc(buf: ^Text_Buffer, extend_sel: bool) {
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

text_buffer_move_home :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.cursor = 0
	if !extend_sel {
		buf.anchor = 0
	}
}

text_buffer_move_end :: proc(buf: ^Text_Buffer, extend_sel: bool) {
	buf.cursor = len(buf.data)
	if !extend_sel {
		buf.anchor = buf.cursor
	}
}

text_buffer_select_all :: proc(buf: ^Text_Buffer) {
	buf.anchor = 0
	buf.cursor = len(buf.data)
}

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
		text_buffer_insert(buf, committed)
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

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, src[:pos])
	pre_start := strings.builder_len(b)
	strings.write_string(&b, comp.marked)
	pre_end := strings.builder_len(b)
	strings.write_string(&b, src[pos:])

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
