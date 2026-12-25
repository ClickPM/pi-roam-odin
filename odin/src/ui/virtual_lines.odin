package pi_odin_ui

import "core:math"
import "core:strings"
import proto "../proto"

// K7 + L1: Virtualized Visible-Line Layout Cache for large Files, Diffs, and Session Info Prompts
// (up to 512 KiB / 10,000+ lines, including single-line 512 KiB files).
// - Virtualizes by *wrapped visual row* rather than source line so even a 512 KiB single-line file
//   or diff creates only O(visible visual rows) UI_Boxes per frame.
// - Caches wrapped byte spans inside `Virtual_*_Cache`, invalidated strictly on content revision,
//   available width, font size, or DPI scale; drawing frames do zero re-wrapping.
// - Shares one `UI_Rune_Width_Cache` across the entire cache sync so files with 10,000+ tabbed lines
//   measure each distinct rune at most once.

Virtual_Layout_Sig :: struct {
	win_w:       f32,
	rail_w:      f32,
	split_ratio: f32,
	split_count: int,
	zoomed:      bool,
}

Virtual_File_Line :: struct {
	source_line: u32,  // 1-based source line number (shown only when `is_first` is true)
	line_start:  u32,  // byte offset of the start of `source_line` in `content`
	start:       u32,  // byte offset into `content`
	end:         u32,  // byte offset into `content`
	is_first:    bool, // true for the first wrapped visual row of a source line
}

Virtual_File_Cache :: struct {
	valid:         bool,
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
	kind:      Virtual_Diff_Row_Kind,
	hunk_idx:  u32,
	line_idx:  u32,
	seg_start: u32,  // byte offset into `hunks[hunk_idx].lines[line_idx].text`
	seg_end:   u32,  // byte offset into `hunks[hunk_idx].lines[line_idx].text`
	is_first:  bool, // true for the first wrapped visual row of a diff line
}

Virtual_Diff_Cache :: struct {
	valid:         bool,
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

// Checks whether a pure-ASCII line (including tabs) fits on a single visual row using `cache`.
@(private)
ascii_line_fits_cached :: #force_inline proc(
	ctx: ^UI_Context,
	line: string,
	limit: f32,
	cache: ^UI_Rune_Width_Cache,
) -> (fits: bool, is_ascii: bool) {
	w: f32 = 0
	for i := 0; i < len(line); i += 1 {
		b := line[i]
		if b >= 0x80 {
			return false, false
		}
		if !cache.ascii_has[b] {
			cache.ascii_w[b] = ui_measure_text(ctx, line[i:i + 1], cache.font)
			cache.ascii_has[b] = true
		}
		w += cache.ascii_w[b]
		if w > limit {
			return false, true
		}
	}
	return true, true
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
	if c.valid &&
	   c.rev == rev &&
	   abs(c.avail_w - clamped_w) < 0.5 &&
	   abs(c.font_size - font.size_dp) < 0.01 &&
	   abs(c.dpi_scale - ctx.dpi_scale) < 0.01 &&
	   len(c.y_offsets) == len(c.lines) + 1 {
		return
	}

	clear(&c.lines)
	clear(&c.y_offsets)
	c.valid = true
	c.rev = rev
	c.avail_w = clamped_w
	c.font_size = font.size_dp
	c.dpi_scale = ctx.dpi_scale

	append(&c.y_offsets, 0.0)
	if len(content) == 0 {
		return
	}

	row_h := max(20.0, max(font.size_dp * 1.52, 16.0))
	cache: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&cache, font, context.temp_allocator)
	spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)

	y: f32 = 0.0
	pos := 0
	src_line: u32 = 0
	for pos <= len(content) {
		rel := strings.index_byte(content[pos:], '\n')
		end := rel >= 0 ? pos + rel : len(content)
		line_end := end
		if line_end > pos && content[line_end - 1] == '\r' {
			line_end -= 1
		}
		// Skip a single trailing empty line after a final '\n' (matching `strings.split_lines_iterator`).
		if rel < 0 && pos == len(content) && src_line > 0 {
			break
		}
		src_line += 1
		line := content[pos:line_end]

		if len(line) == 0 {
			append(&c.lines, Virtual_File_Line{
				source_line = src_line,
				line_start  = u32(pos),
				start       = u32(pos),
				end         = u32(line_end),
				is_first    = true,
			})
			y += row_h
			append(&c.y_offsets, y)
		} else if fits, is_ascii := ascii_line_fits_cached(ctx, line, clamped_w, &cache); is_ascii && fits {
			append(&c.lines, Virtual_File_Line{
				source_line = src_line,
				line_start  = u32(pos),
				start       = u32(pos),
				end         = u32(line_end),
				is_first    = true,
			})
			y += row_h
			append(&c.y_offsets, y)
		} else {
			clear(&spans)
			ui_wrap_para_spans(ctx, line, clamped_w, font, &cache, &spans)
			for sp, si in spans {
				append(&c.lines, Virtual_File_Line{
					source_line = src_line,
					line_start  = u32(pos),
					start       = u32(pos) + sp.start,
					end         = u32(pos) + sp.end,
					is_first    = si == 0,
				})
				y += row_h
				append(&c.y_offsets, y)
			}
		}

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
	if c.valid &&
	   c.rev == rev &&
	   abs(c.avail_w - clamped_w) < 0.5 &&
	   abs(c.font_size - font.size_dp) < 0.01 &&
	   abs(c.dpi_scale - ctx.dpi_scale) < 0.01 &&
	   len(c.y_offsets) == len(c.rows) + 1 {
		return
	}

	clear(&c.rows)
	clear(&c.y_offsets)
	c.valid = true
	c.rev = rev
	c.avail_w = clamped_w
	c.font_size = font.size_dp
	c.dpi_scale = ctx.dpi_scale

	append(&c.y_offsets, 0.0)
	if len(hunks) == 0 {
		return
	}

	row_h := max(20.0, max(font.size_dp * 1.52, 16.0))
	cache: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&cache, font, context.temp_allocator)
	spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)

	y: f32 = 0.0
	for hunk, hi in hunks {
		if len(hunk.header) > 0 {
			append(&c.rows, Virtual_Diff_Row{kind = .Hunk_Header, hunk_idx = u32(hi), is_first = true})
			y += 22.0
			append(&c.y_offsets, y)
		}
		for dl_item, ri in hunk.lines {
			txt := dl_item.text
			if len(txt) == 0 {
				append(&c.rows, Virtual_Diff_Row{
					kind     = .Diff_Line,
					hunk_idx = u32(hi),
					line_idx = u32(ri),
					is_first = true,
				})
				y += row_h
				append(&c.y_offsets, y)
			} else if fits, is_ascii := ascii_line_fits_cached(ctx, txt, clamped_w, &cache); is_ascii && fits {
				append(&c.rows, Virtual_Diff_Row{
					kind      = .Diff_Line,
					hunk_idx  = u32(hi),
					line_idx  = u32(ri),
					seg_start = 0,
					seg_end   = u32(len(txt)),
					is_first  = true,
				})
				y += row_h
				append(&c.y_offsets, y)
			} else {
				clear(&spans)
				ui_wrap_para_spans(ctx, txt, clamped_w, font, &cache, &spans)
				for sp, si in spans {
					append(&c.rows, Virtual_Diff_Row{
						kind      = .Diff_Line,
						hunk_idx  = u32(hi),
						line_idx  = u32(ri),
						seg_start = sp.start,
						seg_end   = sp.end,
						is_first  = si == 0,
					})
					y += row_h
					append(&c.y_offsets, y)
				}
			}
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
