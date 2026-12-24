package pi_odin_ui

import "core:math"
import "core:strings"
import proto "../proto"

// K7: Virtualized Visible-Line Layout Cache for large Files & Diffs (up to 512 KiB / 10,000+ lines).
// - Computes prefix-sum Y offsets across all lines (accounting for `pre-wrap` wrapping of long lines).
// - Only rebuilds when content revision, available code column width, font size, or DPI scale changes.
// - Provides O(log N) binary search to find the exact visible row range `[first, last)` for any scroll offset,
//   so UI_Box creation per frame is strictly O(visible rows) rather than O(total lines).

Virtual_Layout_Sig :: struct {
	win_w:       f32,
	rail_w:      f32,
	split_ratio: f32,
	split_count: int,
	zoomed:      bool,
}

Virtual_File_Line :: struct {
	start: u32,
	end:   u32,
}

Virtual_File_Cache :: struct {
	rev:           u64,
	avail_w:       f32,
	font_size:     f32,
	dpi_scale:     f32,
	layout_sig:    Virtual_Layout_Sig,
	lines:         [dynamic]Virtual_File_Line,
	y_offsets:     [dynamic]f32, // len == len(lines) + 1; y_offsets[len(lines)] == total_height
	prev_scroll_y: f32,
}

Virtual_Diff_Row_Kind :: enum u8 {
	Hunk_Header = 0,
	Diff_Line,
}

Virtual_Diff_Row :: struct {
	kind:     Virtual_Diff_Row_Kind,
	hunk_idx: u32,
	line_idx: u32,
}

Virtual_Diff_Cache :: struct {
	rev:           u64,
	avail_w:       f32,
	font_size:     f32,
	dpi_scale:     f32,
	layout_sig:    Virtual_Layout_Sig,
	rows:          [dynamic]Virtual_Diff_Row,
	y_offsets:     [dynamic]f32, // len == len(rows) + 1; y_offsets[len(rows)] == total_height
	prev_scroll_y: f32,
}

virtual_file_cache_destroy :: proc(c: ^Virtual_File_Cache) {
	delete(c.lines)
	delete(c.y_offsets)
}

virtual_diff_cache_destroy :: proc(c: ^Virtual_Diff_Cache) {
	delete(c.rows)
	delete(c.y_offsets)
}

// Fast monospace single-line check + exact `ui_wrap_text_lines` fallback for long / non-ASCII lines.
// Matches `layout_wrap_text_pass` height calculation (`max(font_size * 1.52, 16.0) * wrapped_count + pad_y`).
@(private)
measure_prewrap_row_height :: proc(
	ctx: ^UI_Context,
	text: string,
	avail_w: f32,
	font: UI_Font_Spec,
	mono_char_w: f32,
	min_row_h: f32,
	pad_y: f32,
) -> f32 {
	line_h := max(font.size_dp * 1.52, 16.0)
	if len(text) == 0 {
		return max(min_row_h, line_h + pad_y)
	}
	limit := max(avail_w, 48.0)

	// O(len) fast path for short pure-ASCII lines (avoids allocating wrap slices for 99% of lines).
	is_ascii_no_tab := true
	for i := 0; i < len(text); i += 1 {
		b := text[i]
		if b >= 0x80 || b == '\t' {
			is_ascii_no_tab = false
			break
		}
	}
	if is_ascii_no_tab && f32(len(text)) * mono_char_w <= limit * 0.90 {
		return max(min_row_h, line_h + pad_y)
	}

	wrapped := ui_wrap_text_lines(ctx, text, limit, font)
	return max(min_row_h, f32(max(len(wrapped), 1)) * line_h + pad_y)
}

virtual_file_cache_sync :: proc(
	c: ^Virtual_File_Cache,
	ctx: ^UI_Context,
	content: string,
	rev: u64,
	avail_w: f32,
	font: UI_Font_Spec,
) {
	clamped_w := math.round(max(avail_w, 48.0))
	if c.rev == rev &&
	   abs(c.avail_w - clamped_w) < 0.5 &&
	   abs(c.font_size - font.size_dp) < 0.01 &&
	   abs(c.dpi_scale - ctx.dpi_scale) < 0.01 &&
	   len(c.y_offsets) == len(c.lines) + 1 &&
	   (len(content) == 0 || len(c.lines) > 0) {
		return
	}

	clear(&c.lines)
	clear(&c.y_offsets)
	c.rev = rev
	c.avail_w = clamped_w
	c.font_size = font.size_dp
	c.dpi_scale = ctx.dpi_scale

	append(&c.y_offsets, 0.0)
	if len(content) == 0 {
		return
	}

	mono_w := max(ui_measure_text(ctx, "M", font), 1.0)
	y: f32 = 0.0
	pos := 0
	for pos <= len(content) {
		rel := strings.index_byte(content[pos:], '\n')
		end := rel >= 0 ? pos + rel : len(content)
		line_end := end
		if line_end > pos && content[line_end - 1] == '\r' {
			line_end -= 1
		}
		// Skip a single trailing empty line after a final '\n' (matching `strings.split_lines_iterator`).
		if rel < 0 && pos == len(content) && len(c.lines) > 0 {
			break
		}
		line := content[pos:line_end]
		append(&c.lines, Virtual_File_Line{start = u32(pos), end = u32(line_end)})
		row_h := measure_prewrap_row_height(ctx, line, clamped_w, font, mono_w, 20.0, 4.0)
		y += row_h
		append(&c.y_offsets, y)
		if rel < 0 {
			break
		}
		pos = end + 1
	}
}

virtual_diff_cache_sync :: proc(
	c: ^Virtual_Diff_Cache,
	ctx: ^UI_Context,
	hunks: []proto.Git_Diff_Hunk,
	rev: u64,
	avail_w: f32,
	font: UI_Font_Spec,
) {
	clamped_w := math.round(max(avail_w, 48.0))
	if c.rev == rev &&
	   abs(c.avail_w - clamped_w) < 0.5 &&
	   abs(c.font_size - font.size_dp) < 0.01 &&
	   abs(c.dpi_scale - ctx.dpi_scale) < 0.01 &&
	   len(c.y_offsets) == len(c.rows) + 1 &&
	   (len(hunks) == 0 || len(c.rows) > 0) {
		return
	}

	clear(&c.rows)
	clear(&c.y_offsets)
	c.rev = rev
	c.avail_w = clamped_w
	c.font_size = font.size_dp
	c.dpi_scale = ctx.dpi_scale

	append(&c.y_offsets, 0.0)
	if len(hunks) == 0 {
		return
	}

	mono_w := max(ui_measure_text(ctx, "M", font), 1.0)
	y: f32 = 0.0
	for hunk, hi in hunks {
		if len(hunk.header) > 0 {
			append(&c.rows, Virtual_Diff_Row{kind = .Hunk_Header, hunk_idx = u32(hi)})
			y += 22.0
			append(&c.y_offsets, y)
		}
		for dl_item, ri in hunk.lines {
			append(&c.rows, Virtual_Diff_Row{kind = .Diff_Line, hunk_idx = u32(hi), line_idx = u32(ri)})
			row_h := measure_prewrap_row_height(ctx, dl_item.text, clamped_w, font, mono_w, 20.0, 4.0)
			y += row_h
			append(&c.y_offsets, y)
		}
	}
}

// O(log N) binary search returning the inclusive-exclusive visible row range `[first, last)`
// intersecting `[vis_y0 - overscan, vis_y1 + overscan]`.
virtual_visible_range :: proc(y_offsets: []f32, vis_y0, vis_y1: f32, overscan: f32 = 120.0) -> (first, last: int) {
	n := len(y_offsets) - 1
	if n <= 0 do return 0, 0

	lo_y := max(0.0, vis_y0 - overscan)
	hi_y := max(lo_y, vis_y1 + overscan)

	// Find smallest `i` such that `y_offsets[i + 1] > lo_y`
	lo := 0
	hi := n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if y_offsets[mid + 1] <= lo_y {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	first = clamp(lo, 0, n)

	// Find smallest `i` such that `y_offsets[i] >= hi_y`
	lo = first
	hi = n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if y_offsets[mid] < hi_y {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	last = clamp(lo, first, n)
	return first, last
}

// Computes the visible `[vis_y0, vis_y1]` window inside `vlist_box` from the owning `scroll_box`.
// Uses `scroll_box.scroll.y` directly (combined with `vlist_box`'s previous-frame offset relative to
// `scroll_box`) so both smooth wheel scroll and instant programmatic / scrollbar-thumb jumps render
// the right visible rows on the very same frame.
virtual_compute_viewport_y :: proc(
	scroll_box: ^UI_Box,
	vlist_box: ^UI_Box,
	prev_scroll_y: ^f32,
	fallback_vh: f32,
) -> (vis_y0, vis_y1: f32) {
	vh := !rect_is_empty(scroll_box.rect) ? rect_h(scroll_box.rect) : max(fallback_vh, 400.0)
	prefix_h: f32 = 0.0
	if !rect_is_empty(scroll_box.rect) && !rect_is_empty(vlist_box.rect) {
		prefix_h = max(0.0, (vlist_box.rect.y0 - scroll_box.rect.y0) + prev_scroll_y^)
	}
	cur_scroll := scroll_box.scroll.y
	prev_scroll_y^ = cur_scroll
	vis_y0 = max(0.0, cur_scroll - prefix_h)
	vis_y1 = max(vis_y0, (cur_scroll + vh) - prefix_h)
	return vis_y0, vis_y1
}
