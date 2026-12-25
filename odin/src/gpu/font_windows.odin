#+build windows
package pi_odin_gpu

import "core:strings"
import win32 "core:sys/windows"

// Native Windows Win32 GDI rasterizer for `Segoe UI Variable Text` (Regular & Semibold).
// Only non-mono UI glyphs present in `Segoe UI Variable Text` (below U+2300) take this path;
// CJK, symbols, monospace, missing glyphs, and systems without `SegUIVar.ttf` fall back per-rune
// to `stb_truetype` in `font.odin`.

foreign import gdi32_font_ext "system:Gdi32.lib"

GDI_ERROR                  :: win32.DWORD(0xFFFFFFFF)
GGI_MARK_NONEXISTING_GLYPHS :: win32.DWORD(0x0001)
GGO_METRICS                :: win32.UINT(0)
GGO_GRAY8_BITMAP           :: win32.UINT(6)
GGO_GLYPH_INDEX            :: win32.UINT(0x0080)
GGO_UNHINTED               :: win32.UINT(0x0100)

GDI_FIXED :: struct {
	fract: win32.WORD,
	value: win32.SHORT,
}

GDI_MAT2 :: struct {
	eM11: GDI_FIXED,
	eM12: GDI_FIXED,
	eM21: GDI_FIXED,
	eM22: GDI_FIXED,
}

GDI_GLYPHMETRICS :: struct {
	gmBlackBoxX:     win32.UINT,
	gmBlackBoxY:     win32.UINT,
	gmptGlyphOrigin: win32.POINT,
	gmCellIncX:      win32.SHORT,
	gmCellIncY:      win32.SHORT,
}

GDI_OUTLINETEXTMETRICW_HEAD :: struct {
	otmSize:           win32.UINT,
	otmTextMetrics:    win32.TEXTMETRICW,
	otmFiller:         win32.BYTE,
	otmPanoseNumber:   [10]win32.BYTE,
	otmfsSelection:    win32.UINT,
	otmfsType:         win32.UINT,
	otmsCharSlopeRise: win32.INT,
	otmsCharSlopeRun:  win32.INT,
	otmItalicAngle:    win32.INT,
	otmEMSquare:       win32.UINT,
}

@(default_calling_convention = "system")
foreign gdi32_font_ext {
	GetTextFaceW           :: proc(hdc: win32.HDC, c: win32.INT, lpName: win32.LPWSTR) -> win32.INT ---
	GetGlyphIndicesW       :: proc(hdc: win32.HDC, lpstr: win32.LPCWSTR, c: win32.INT, pgi: [^]win32.WORD, fl: win32.DWORD) -> win32.DWORD ---
	GetGlyphOutlineW       :: proc(hdc: win32.HDC, uChar: win32.UINT, fuFormat: win32.UINT, lpgm: ^GDI_GLYPHMETRICS, cjBuffer: win32.DWORD, pvBuffer: win32.LPVOID, lpmat2: ^GDI_MAT2) -> win32.DWORD ---
	GetOutlineTextMetricsW :: proc(hdc: win32.HDC, cjCopy: win32.UINT, potm: rawptr) -> win32.UINT ---
}

GDI_FACE_REGULAR  :: "Segoe UI Variable Text"
GDI_FACE_SEMIBOLD :: "Segoe UI Variable Text Semibold"

GDI_MAT2_IDENTITY :: GDI_MAT2{
	eM11 = {0, 1}, eM12 = {0, 0},
	eM21 = {0, 0}, eM22 = {0, 1},
}

GDI_MAT2_4X :: GDI_MAT2{
	eM11 = {0, 4}, eM12 = {0, 0},
	eM21 = {0, 0}, eM22 = {0, 1},
}

GDI_Size_Bucket :: struct {
	reg:  win32.HFONT,
	bold: win32.HFONT,
}

Font_Platform_State :: struct {
	ready:         bool,
	hdc:           win32.HDC,
	orig_obj:      win32.HGDIOBJ,
	em_square_reg: u32,
	em_square_bld: u32,
	design_reg:    win32.HFONT,
	design_bold:   win32.HFONT,
	buckets:       map[u16]GDI_Size_Bucket,
	glyph_indices: map[u32]u16, // key: u32(rune) | (is_bold ? 0x10000 : 0); 0xFFFF = not in GDI face
	design_adv:    map[u32]i16, // key: u32(glyph_idx) | (is_bold ? 0x10000 : 0); design-unit advance
	gdi_scratch:   [dynamic]u8,
}

@(private = "file")
gdi_ascii_to_wbuf :: proc(s: string, buf: ^[32]win32.WCHAR) -> win32.LPCWSTR {
	n := min(len(s), len(buf) - 1)
	for i in 0 ..< n {
		buf[i] = win32.WCHAR(s[i])
	}
	buf[n] = 0
	return win32.LPCWSTR(&buf[0])
}

@(private = "file")
gdi_create_verified_font :: proc(hdc: win32.HDC, face_name: string, height_px: i32, weight: win32.INT) -> win32.HFONT {
	wbuf: [32]win32.WCHAR
	wname := gdi_ascii_to_wbuf(face_name, &wbuf)
	hf := win32.CreateFontW(
		-win32.INT(height_px),
		0,
		0,
		0,
		weight,
		0,
		0,
		0,
		win32.DEFAULT_CHARSET,
		win32.OUT_TT_ONLY_PRECIS,
		win32.CLIP_DEFAULT_PRECIS,
		win32.ANTIALIASED_QUALITY,
		win32.DEFAULT_PITCH,
		wname,
	)
	if hf == nil do return nil

	prev := win32.SelectObject(hdc, win32.HGDIOBJ(hf))
	if prev == nil {
		win32.DeleteObject(win32.HGDIOBJ(hf))
		return nil
	}
	defer _ = win32.SelectObject(hdc, prev)

	// GDI silently substitutes a fallback font when the requested face does not exist; verify exact name.
	actual_w: [64]win32.WCHAR
	got_len := int(GetTextFaceW(hdc, win32.INT(len(actual_w)), win32.LPWSTR(&actual_w[0])))
	if got_len <= 0 {
		win32.DeleteObject(win32.HGDIOBJ(hf))
		return nil
	}
	// Strip trailing NUL if included in returned count.
	for got_len > 0 && actual_w[got_len - 1] == 0 {
		got_len -= 1
	}
	if got_len != len(face_name) {
		win32.DeleteObject(win32.HGDIOBJ(hf))
		return nil
	}
	actual_ascii: [64]u8
	for i in 0 ..< got_len {
		if actual_w[i] > 127 {
			win32.DeleteObject(win32.HGDIOBJ(hf))
			return nil
		}
		actual_ascii[i] = u8(actual_w[i])
	}
	if !strings.equal_fold(string(actual_ascii[:got_len]), face_name) {
		win32.DeleteObject(win32.HGDIOBJ(hf))
		return nil
	}
	return hf
}

@(private = "file")
gdi_query_em_square :: proc(hdc: win32.HDC, hf: win32.HFONT) -> u32 {
	prev := win32.SelectObject(hdc, win32.HGDIOBJ(hf))
	if prev == nil do return 0
	defer _ = win32.SelectObject(hdc, prev)

	sz := GetOutlineTextMetricsW(hdc, 0, nil)
	if sz < win32.UINT(size_of(GDI_OUTLINETEXTMETRICW_HEAD)) do return 0
	buf := make([]u8, int(sz), context.temp_allocator)
	if GetOutlineTextMetricsW(hdc, sz, raw_data(buf)) == 0 do return 0
	otm := (^GDI_OUTLINETEXTMETRICW_HEAD)(raw_data(buf))
	return u32(otm.otmEMSquare)
}

@(private = "file")
gdi_floor_div4 :: #force_inline proc(v: int) -> int {
	if v >= 0 do return v >> 2
	return -((-v + 3) >> 2)
}

font_platform_init :: proc(ps: ^Font_Platform_State) {
	ps^ = {}
	hdc := win32.CreateCompatibleDC(nil)
	if hdc == nil do return
	ps.hdc = hdc

	// Probe Regular and Semibold named instances of `Segoe UI Variable Text`.
	probe_reg := gdi_create_verified_font(hdc, GDI_FACE_REGULAR, 64, win32.FW_NORMAL)
	if probe_reg == nil {
		font_platform_destroy(ps)
		return
	}
	defer win32.DeleteObject(win32.HGDIOBJ(probe_reg))

	probe_bld := gdi_create_verified_font(hdc, GDI_FACE_SEMIBOLD, 64, win32.FW_SEMIBOLD)
	if probe_bld == nil {
		font_platform_destroy(ps)
		return
	}
	defer win32.DeleteObject(win32.HGDIOBJ(probe_bld))

	em_reg := gdi_query_em_square(hdc, probe_reg)
	em_bld := gdi_query_em_square(hdc, probe_bld)
	if em_reg == 0 || em_bld == 0 || em_reg > 16384 || em_bld > 16384 {
		font_platform_destroy(ps)
		return
	}
	ps.em_square_reg = em_reg
	ps.em_square_bld = em_bld

	// Create design-unit reference fonts (`cHeight = -otmEMSquare`) for exact unrounded advances.
	ps.design_reg = gdi_create_verified_font(hdc, GDI_FACE_REGULAR, i32(em_reg), win32.FW_NORMAL)
	ps.design_bold = gdi_create_verified_font(hdc, GDI_FACE_SEMIBOLD, i32(em_bld), win32.FW_SEMIBOLD)
	if ps.design_reg == nil || ps.design_bold == nil {
		font_platform_destroy(ps)
		return
	}

	// Capture stock font object so `font_platform_destroy` always restores it before deleting HFONTs.
	ps.orig_obj = win32.SelectObject(hdc, win32.HGDIOBJ(ps.design_reg))
	if ps.orig_obj == nil {
		font_platform_destroy(ps)
		return
	}

	// Smoke-verify glyph index + design-unit outline metrics on 'A'.
	probe_ch := win32.WCHAR('A')
	gi: win32.WORD = 0xFFFF
	if GetGlyphIndicesW(hdc, win32.LPCWSTR(&probe_ch), 1, &gi, GGI_MARK_NONEXISTING_GLYPHS) == GDI_ERROR || gi == 0xFFFF {
		font_platform_destroy(ps)
		return
	}
	gm: GDI_GLYPHMETRICS
	mat := GDI_MAT2_IDENTITY
	if GetGlyphOutlineW(hdc, win32.UINT(gi), GGO_METRICS | GGO_GLYPH_INDEX | GGO_UNHINTED, &gm, 0, nil, &mat) == GDI_ERROR || gm.gmCellIncX <= 0 {
		font_platform_destroy(ps)
		return
	}

	// Restore stock object right away so no custom HFONT stays pinned.
	_ = win32.SelectObject(hdc, ps.orig_obj)
	ps.ready = true
}

font_platform_destroy :: proc(ps: ^Font_Platform_State) {
	if ps.hdc != nil && ps.orig_obj != nil {
		_ = win32.SelectObject(ps.hdc, ps.orig_obj)
	}
	for _, b in ps.buckets {
		if b.reg != nil do win32.DeleteObject(win32.HGDIOBJ(b.reg))
		if b.bold != nil do win32.DeleteObject(win32.HGDIOBJ(b.bold))
	}
	delete(ps.buckets)
	delete(ps.glyph_indices)
	delete(ps.design_adv)
	delete(ps.gdi_scratch)
	if ps.design_reg != nil {
		win32.DeleteObject(win32.HGDIOBJ(ps.design_reg))
		ps.design_reg = nil
	}
	if ps.design_bold != nil {
		win32.DeleteObject(win32.HGDIOBJ(ps.design_bold))
		ps.design_bold = nil
	}
	if ps.hdc != nil {
		win32.DeleteDC(ps.hdc)
		ps.hdc = nil
	}
	ps^ = {}
}

font_platform_is_ready :: proc(ps: ^Font_Platform_State) -> bool {
	return ps.ready && ps.hdc != nil
}

font_platform_handles_all :: proc(ps: ^Font_Platform_State) -> bool {
	_ = ps
	return false
}

@(private)
gdi_lookup_glyph_index :: proc(ps: ^Font_Platform_State, codepoint: rune, is_bold: bool) -> (u16, bool) {
	if !ps.ready || ps.hdc == nil do return 0xFFFF, false
	// Only non-symbol BMP UI text below U+2300 uses GDI; symbols (U+2300+), CJK (U+2E80+), and non-BMP use stb.
	if codepoint <= 0 || codepoint >= 0x2300 do return 0xFFFF, false

	key := u32(codepoint) | (is_bold ? u32(0x10000) : 0)
	if gi, ok := ps.glyph_indices[key]; ok {
		return gi, gi != 0xFFFF
	}

	hf := is_bold ? ps.design_bold : ps.design_reg
	if hf == nil {
		ps.glyph_indices[key] = 0xFFFF
		return 0xFFFF, false
	}
	prev := win32.SelectObject(ps.hdc, win32.HGDIOBJ(hf))
	if prev == nil {
		ps.glyph_indices[key] = 0xFFFF
		return 0xFFFF, false
	}
	defer _ = win32.SelectObject(ps.hdc, prev)

	ch := win32.WCHAR(codepoint)
	gi: win32.WORD = 0xFFFF
	res := GetGlyphIndicesW(ps.hdc, win32.LPCWSTR(&ch), 1, &gi, GGI_MARK_NONEXISTING_GLYPHS)
	if res == GDI_ERROR || gi == 0xFFFF || gi == 0 {
		ps.glyph_indices[key] = 0xFFFF
		return 0xFFFF, false
	}
	ps.glyph_indices[key] = u16(gi)
	return u16(gi), true
}

font_platform_handles_rune :: proc(ps: ^Font_Platform_State, codepoint: rune, is_mono, is_bold: bool) -> bool {
	if !ps.ready || is_mono do return false
	_, ok := gdi_lookup_glyph_index(ps, codepoint, is_bold)
	return ok
}

font_platform_ascent_ratio :: proc(ps: ^Font_Platform_State, size_px: u16, is_mono, is_bold: bool) -> f32 {
	_ = ps
	_ = size_px
	_ = is_mono
	_ = is_bold
	// Match stb_truetype baseline ratio (`0.84 * em`) so mixed Latin (GDI) and CJK (stb) align on one baseline.
	return 0.84
}

@(private)
gdi_get_design_advance :: proc(ps: ^Font_Platform_State, glyph_idx: u16, is_bold: bool) -> (i16, bool) {
	key := u32(glyph_idx) | (is_bold ? u32(0x10000) : 0)
	if adv, ok := ps.design_adv[key]; ok {
		return adv, true
	}
	hf := is_bold ? ps.design_bold : ps.design_reg
	if hf == nil do return 0, false
	prev := win32.SelectObject(ps.hdc, win32.HGDIOBJ(hf))
	if prev == nil do return 0, false
	defer _ = win32.SelectObject(ps.hdc, prev)

	gm: GDI_GLYPHMETRICS
	mat := GDI_MAT2_IDENTITY
	res := GetGlyphOutlineW(ps.hdc, win32.UINT(glyph_idx), GGO_METRICS | GGO_GLYPH_INDEX | GGO_UNHINTED, &gm, 0, nil, &mat)
	if res == GDI_ERROR do return 0, false
	adv := i16(gm.gmCellIncX)
	ps.design_adv[key] = adv
	return adv, true
}

@(private = "file")
gdi_get_size_font :: proc(ps: ^Font_Platform_State, size_px: u16, is_bold: bool) -> win32.HFONT {
	b, exists := &ps.buckets[size_px]
	if !exists {
		ps.buckets[size_px] = GDI_Size_Bucket{}
		b = &ps.buckets[size_px]
	}
	if is_bold {
		if b.bold == nil {
			b.bold = gdi_create_verified_font(ps.hdc, GDI_FACE_SEMIBOLD, i32(size_px), win32.FW_SEMIBOLD)
		}
		return b.bold
	}
	if b.reg == nil {
		b.reg = gdi_create_verified_font(ps.hdc, GDI_FACE_REGULAR, i32(size_px), win32.FW_NORMAL)
	}
	return b.reg
}

font_platform_rasterize_glyph :: proc(
	fa: ^Font_Atlas,
	codepoint: rune,
	size_px: u16,
	sub_x: u8,
	is_mono: bool,
	is_bold: bool,
) -> (Glyph_Entry, Font_Platform_Result) {
	ps := &fa.platform
	if !ps.ready || is_mono do return Glyph_Entry{}, .Fallback_Stb

	glyph_idx, has_glyph := gdi_lookup_glyph_index(ps, codepoint, is_bold)
	if !has_glyph do return Glyph_Entry{}, .Fallback_Stb

	design_adv, adv_ok := gdi_get_design_advance(ps, glyph_idx, is_bold)
	if !adv_ok do return Glyph_Entry{}, .Fallback_Stb

	em_sq := is_bold ? ps.em_square_bld : ps.em_square_reg
	if em_sq == 0 do return Glyph_Entry{}, .Fallback_Stb
	adv_px := f32(design_adv) * f32(size_px) / f32(em_sq)

	hf := gdi_get_size_font(ps, size_px, is_bold)
	if hf == nil do return Glyph_Entry{}, .Fallback_Stb

	prev := win32.SelectObject(ps.hdc, win32.HGDIOBJ(hf))
	if prev == nil do return Glyph_Entry{}, .Fallback_Stb
	defer _ = win32.SelectObject(ps.hdc, prev)

	gm: GDI_GLYPHMETRICS
	mat := GDI_MAT2_4X
	flags := win32.UINT(GGO_GRAY8_BITMAP | GGO_GLYPH_INDEX | GGO_UNHINTED)
	cb := GetGlyphOutlineW(ps.hdc, win32.UINT(glyph_idx), flags, &gm, 0, nil, &mat)
	if cb == GDI_ERROR {
		return Glyph_Entry{}, .Fallback_Stb
	}
	if cb == 0 || gm.gmBlackBoxX == 0 || gm.gmBlackBoxY == 0 {
		// Whitespace / empty outline glyph (e.g., space): advance width only.
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, .Handled
	}

	if len(ps.gdi_scratch) < int(cb) {
		resize(&ps.gdi_scratch, int(cb))
	}
	cb2 := GetGlyphOutlineW(ps.hdc, win32.UINT(glyph_idx), flags, &gm, cb, raw_data(ps.gdi_scratch), &mat)
	if cb2 == GDI_ERROR {
		return Glyph_Entry{}, .Fallback_Stb
	}

	bb_w := int(gm.gmBlackBoxX)
	bb_h := int(gm.gmBlackBoxY)
	src_stride := (bb_w + 3) & ~int(3)
	if src_stride * bb_h > int(cb) {
		return Glyph_Entry{}, .Fallback_Stb
	}

	// Shift in 4x horizontal space by `sub_x` (0..3 -> 0.00, 0.25, 0.50, 0.75 px) and downsample 4:1.
	sx0 := int(gm.gmptGlyphOrigin.x) + int(sub_x & 3)
	sx1 := sx0 + bb_w
	out_x0 := gdi_floor_div4(sx0)
	out_x1 := gdi_floor_div4(sx1 + 3)
	gw := out_x1 - out_x0
	gh := bb_h
	if gw <= 0 || gh <= 0 || gw > 256 || gh > 256 {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, .Handled
	}

	dst_x, dst_y, alloc_ok := font_atlas_alloc_rect(fa, gw, gh)
	if !alloc_ok {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, fa.needs_reset ? .Atlas_Full : .Handled
	}

	for y in 0 ..< gh {
		src_row := y * src_stride
		dst_row := (dst_y + y) * ATLAS_SIZE + dst_x
		for x in 0 ..< gw {
			base_sx := (out_x0 + x) * 4
			sum: u32 = 0
			for k in 0 ..< 4 {
				local_x := base_sx + k - sx0
				if local_x >= 0 && local_x < bb_w {
					sum += u32(ps.gdi_scratch[src_row + local_x])
				}
			}
			// GGO_GRAY8_BITMAP produces values in 0..64; 4-sample sum is in 0..256 -> map to 0..255.
			fa.pixels[dst_row + x] = u8(min((sum * 255 + 128) >> 8, 255))
		}
	}
	font_atlas_mark_dirty_rows(fa, dst_y, dst_y + gh)

	inv := f32(1.0) / f32(ATLAS_SIZE)
	return Glyph_Entry{
		u0         = f32(dst_x) * inv,
		v0         = f32(dst_y) * inv,
		u1         = f32(dst_x + gw) * inv,
		v1         = f32(dst_y + gh) * inv,
		xoff       = f32(out_x0),
		yoff       = -f32(gm.gmptGlyphOrigin.y),
		w          = f32(gw),
		h          = f32(gh),
		advance_px = adv_px,
		has_bitmap = true,
	}, .Handled
}
