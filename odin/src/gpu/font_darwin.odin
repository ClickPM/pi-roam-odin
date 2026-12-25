#+build darwin
package pi_odin_gpu

import "core:c"
import "core:math"
import "core:strings"
import CF "core:sys/darwin/CoreFoundation"
import CG "core:sys/darwin/CoreGraphics"
import CT "core:sys/darwin/CoreText"

// Native macOS CoreText + CoreGraphics Glyph Rasterizer.
// Resolves:
// - M-02: Loads genuine `PingFangSC-Regular` & `PingFangSC-Semibold` via CoreText asset catalog
//   (never falling back to Traditional Chinese `STHeiti Medium.ttc`!).
// - M-03: True SF Pro Semibold (`EmphasizedSystem`) and PingFang SC Semibold weights.
// - M-04/M-05/M-06: CSS em-mapped sizing, automatic SF Pro Text optical sizing, exact integer
//   bounding rects (`xoff`, `yoff`), and 4-phase 1/4-px subpixel rasterization.
// - M-18: Authentic `SFMono-Regular` / `Menlo-Regular` monospace weight.

CT_Size_Bucket :: struct {
	ui_reg:   CT.FontRef,
	ui_bold:  CT.FontRef,
	cjk_reg:  CT.FontRef,
	cjk_bold: CT.FontRef,
	mono:     CT.FontRef,
	symbol:   CT.FontRef,
}

Font_Platform_State :: struct {
	ready:   bool,
	gray_cs: CG.ColorSpaceRef,
	buckets: map[u16]CT_Size_Bucket,
}

font_platform_init :: proc(ps: ^Font_Platform_State) {
	ps.gray_cs = CG.ColorSpaceCreateDeviceGray()
	ps.ready = ps.gray_cs != nil
}

font_platform_destroy :: proc(ps: ^Font_Platform_State) {
	for _, b in ps.buckets {
		release_ct_font(b.ui_reg)
		release_ct_font(b.ui_bold)
		release_ct_font(b.cjk_reg)
		release_ct_font(b.cjk_bold)
		release_ct_font(b.mono)
		release_ct_font(b.symbol)
	}
	delete(ps.buckets)
	if ps.gray_cs != nil {
		CG.ColorSpaceRelease(ps.gray_cs)
		ps.gray_cs = nil
	}
	ps.ready = false
}

font_platform_is_ready :: proc(ps: ^Font_Platform_State) -> bool {
	return ps.ready && ps.gray_cs != nil
}

font_platform_handles_all :: proc(ps: ^Font_Platform_State) -> bool {
	return font_platform_is_ready(ps)
}

font_platform_handles_rune :: proc(ps: ^Font_Platform_State, codepoint: rune, is_mono, is_bold: bool) -> bool {
	_ = codepoint
	_ = is_mono
	_ = is_bold
	return font_platform_is_ready(ps)
}

font_platform_ascent_ratio :: proc(ps: ^Font_Platform_State, size_px: u16, is_mono, is_bold: bool) -> f32 {
	b := get_or_create_bucket(ps, size_px)
	f := is_mono ? b.mono : (is_bold ? b.ui_bold : b.ui_reg)
	if f == nil || size_px == 0 do return 0.84
	asc := f32(CT.FontGetAscent(f))
	desc := f32(CT.FontGetDescent(f))
	if asc + desc <= 0.1 do return 0.84
	// Optical centering of ascent/descent inside CSS em-height box
	return clamp(asc / f32(size_px) * 0.88, 0.78, 0.88)
}

font_platform_rasterize_glyph :: proc(
	fa: ^Font_Atlas,
	codepoint: rune,
	size_px: u16,
	sub_x: u8,
	is_mono: bool,
	is_bold: bool,
) -> (Glyph_Entry, Font_Platform_Result) {
	b := get_or_create_bucket(&fa.platform, size_px)

	// Encode Unicode codepoint to 1 or 2 UTF-16 code units
	u16_buf: [2]CF.UniChar
	u16_len: CF.Index = 0
	if u32(codepoint) <= 0xFFFF {
		u16_buf[0] = CF.UniChar(codepoint)
		u16_len = 1
	} else {
		v := u32(codepoint) - 0x10000
		u16_buf[0] = CF.UniChar(0xD800 + (v >> 10))
		u16_buf[1] = CF.UniChar(0xDC00 + (v & 0x3FF))
		u16_len = 2
	}

	// Pick best matching CoreText font face
	order: [6]CT.FontRef
	if is_mono {
		order = {b.mono, b.ui_reg, b.cjk_reg, b.symbol, b.ui_bold, b.cjk_bold}
	} else if codepoint >= 0x2E80 {
		if is_bold {
			order = {b.cjk_bold, b.cjk_reg, b.ui_bold, b.ui_reg, b.symbol, b.mono}
		} else {
			order = {b.cjk_reg, b.ui_reg, b.symbol, b.mono, b.cjk_bold, b.ui_bold}
		}
	} else {
		if is_bold {
			order = {b.ui_bold, b.ui_reg, b.symbol, b.cjk_bold, b.cjk_reg, b.mono}
		} else {
			order = {b.ui_reg, b.symbol, b.cjk_reg, b.mono, b.ui_bold, b.cjk_bold}
		}
	}

	chosen: CT.FontRef = nil
	temp_fallback: CT.FontRef = nil
	defer release_ct_font(temp_fallback)

	glyphs: [2]CG.Glyph
	for f in order {
		if f == nil do continue
		glyphs = {}
		if CT.FontGetGlyphsForCharacters(f, &u16_buf[0], &glyphs[0], u16_len) && glyphs[0] != 0 {
			chosen = f
			break
		}
	}

	// Automatic Apple system fallback via `CTFontCreateForString` for rare symbols/emoji
	if chosen == nil {
		base := is_mono ? b.mono : (is_bold ? b.ui_bold : b.ui_reg)
		if base != nil {
			cf_str := CF.StringCreateWithCharacters(nil, &u16_buf[0], u16_len)
			if cf_str != nil {
				defer CF.Release(cast(CF.TypeRef)cf_str)
				fb := CT.FontCreateForString(base, cf_str, CF.Range{location = 0, length = u16_len})
				if fb != nil {
					temp_fallback = fb
					glyphs = {}
					if CT.FontGetGlyphsForCharacters(fb, &u16_buf[0], &glyphs[0], u16_len) && glyphs[0] != 0 {
						chosen = fb
					}
				}
			}
		}
	}

	if chosen == nil || glyphs[0] == 0 {
		adv := f32(size_px) * (codepoint >= 0x2E80 ? 1.0 : 0.55)
		return Glyph_Entry{advance_px = adv, has_bitmap = false}, .Handled
	}

	glyph := glyphs[0]
	adv_sz: CG.Size
	_ = CT.FontGetAdvancesForGlyphs(chosen, .Horizontal, &glyph, &adv_sz, 1)
	adv_px := f32(adv_sz.width)

	bbox: CG.Rect
	_ = CT.FontGetBoundingRectsForGlyphs(chosen, .Horizontal, &glyph, &bbox, 1)
	if bbox.size.width <= 0.001 || bbox.size.height <= 0.001 {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, .Handled
	}

	shift_x := f64(sub_x & 3) * 0.25
	// Pad by 1px on each side for crisp CoreGraphics AA edges, snapping bounds to exact integers!
	bx0 := int(math.floor(f64(bbox.origin.x) + shift_x)) - 1
	by0 := int(math.floor(f64(bbox.origin.y))) - 1
	bx1 := int(math.ceil(f64(bbox.origin.x) + f64(bbox.size.width) + shift_x)) + 1
	by1 := int(math.ceil(f64(bbox.origin.y) + f64(bbox.size.height))) + 1

	gw := bx1 - bx0
	gh := by1 - by0
	if gw <= 0 || gh <= 0 || gw > 256 || gh > 256 {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, .Handled
	}

	dst_x, dst_y, alloc_ok := font_atlas_alloc_rect(fa, gw, gh)
	if !alloc_ok {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, fa.needs_reset ? .Atlas_Full : .Handled
	}

	needed := gw * gh
	if len(fa.os_scratch) < needed {
		resize(&fa.os_scratch, needed)
	}
	for i in 0 ..< needed do fa.os_scratch[i] = 0

	cg_ctx := CG.BitmapContextCreate(
		raw_data(fa.os_scratch),
		c.size_t(gw),
		c.size_t(gh),
		8,
		c.size_t(gw),
		fa.platform.gray_cs,
		CG.BitmapInfo(CG.ImageAlphaInfo.None),
	)
	if cg_ctx == nil {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}, .Handled
	}
	defer CG.ContextRelease(cg_ctx)

	CG.ContextSetAllowsAntialiasing(cg_ctx, true)
	CG.ContextSetShouldAntialias(cg_ctx, true)
	CG.ContextSetAllowsFontSmoothing(cg_ctx, false)
	CG.ContextSetShouldSmoothFonts(cg_ctx, false)
	CG.ContextSetAllowsFontSubpixelPositioning(cg_ctx, true)
	CG.ContextSetShouldSubpixelPositionFonts(cg_ctx, true)
	CG.ContextSetAllowsFontSubpixelQuantization(cg_ctx, false)
	CG.ContextSetShouldSubpixelQuantizeFonts(cg_ctx, false)
	CG.ContextSetGrayFillColor(cg_ctx, 1.0, 1.0)

	pos := CG.Point{
		x = CG.Float(shift_x - f64(bx0)),
		y = CG.Float(-f64(by0)),
	}
	CT.FontDrawGlyphs(chosen, &glyph, &pos, 1, cg_ctx)

	for y in 0 ..< gh {
		src_row := y * gw
		dst_row := (dst_y + y) * ATLAS_SIZE + dst_x
		for x in 0 ..< gw {
			fa.pixels[dst_row + x] = fa.os_scratch[src_row + x]
		}
	}
	font_atlas_mark_dirty_rows(fa, dst_y, dst_y + gh)

	inv := f32(1.0) / f32(ATLAS_SIZE)
	return Glyph_Entry{
		u0         = f32(dst_x) * inv,
		v0         = f32(dst_y) * inv,
		u1         = f32(dst_x + gw) * inv,
		v1         = f32(dst_y + gh) * inv,
		xoff       = f32(bx0),
		yoff       = -f32(by1),
		w          = f32(gw),
		h          = f32(gh),
		advance_px = adv_px,
		has_bitmap = true,
	}, .Handled
}

@(private)
get_or_create_bucket :: proc(ps: ^Font_Platform_State, size_px: u16) -> ^CT_Size_Bucket {
	if b, ok := &ps.buckets[size_px]; ok {
		return b
	}
	sz := CG.Float(size_px)
	ui_reg := CT.FontCreateUIFontForLanguage(.System, sz, nil)
	ui_bold := CT.FontCreateUIFontForLanguage(.EmphasizedSystem, sz, nil)
	if ui_bold == nil && ui_reg != nil {
		ui_bold = CT.FontCreateCopyWithSymbolicTraits(ui_reg, sz, nil, {.Bold}, {.Bold})
	}
	cjk_reg := create_verified_ct_font({"PingFangSC-Regular", "HiraginoSansGB-W3", "STHeitiSC-Light"}, {"PingFang", "Hiragino", "Heiti"}, sz)
	cjk_bold := create_verified_ct_font({"PingFangSC-Semibold", "PingFangSC-Medium", "HiraginoSansGB-W6"}, {"PingFang", "Hiragino"}, sz)
	mono := create_verified_ct_font({"Menlo-Regular", "SFMono-Regular", ".SFNSMono-Regular", "Monaco"}, {"Menlo", "SFMono", "SFNSMono", "Monaco"}, sz)
	if mono == nil {
		mono = CT.FontCreateUIFontForLanguage(.UserFixedPitch, sz, nil)
	}
	symbol := create_verified_ct_font({"AppleSymbols"}, {"AppleSymbols"}, sz)

	ps.buckets[size_px] = CT_Size_Bucket{
		ui_reg   = ui_reg,
		ui_bold  = ui_bold,
		cjk_reg  = cjk_reg,
		cjk_bold = cjk_bold,
		mono     = mono,
		symbol   = symbol,
	}
	return &ps.buckets[size_px]
}

@(private)
create_verified_ct_font :: proc(names: []string, expected_substrings: []string, size: CG.Float) -> CT.FontRef {
	for name, idx in names {
		cf_name := make_cf_string(name)
		if cf_name == nil do continue
		f := CT.FontCreateWithName(cf_name, size, nil)
		CF.Release(cast(CF.TypeRef)cf_name)
		if f == nil do continue

		// CoreText silently substitutes Helvetica if a PostScript name is unavailable; verify actual font!
		ps_cf := CT.FontCopyPostScriptName(f)
		matched := false
		if ps_cf != nil {
			buf: [128]u8
			if bool(CF.StringGetCString(ps_cf, cstring(&buf[0]), CF.Index(len(buf)), CF.StringEncoding(CF.StringBuiltInEncodings.UTF8))) {
				ps_str := string(cstring(&buf[0]))
				want := idx < len(expected_substrings) ? expected_substrings[idx] : name
				if strings.contains(ps_str, want) {
					matched = true
				}
			}
			CF.Release(cast(CF.TypeRef)ps_cf)
		}
		if matched {
			return f
		}
		CF.Release(cast(CF.TypeRef)f)
	}
	return nil
}

@(private)
make_cf_string :: proc(s: string) -> CF.StringRef {
	if len(s) == 0 do return nil
	return CF.StringCreateWithBytes(
		nil,
		cast(^CF.UInt8)raw_data(s),
		CF.Index(len(s)),
		CF.StringEncoding(CF.StringBuiltInEncodings.UTF8),
		false,
	)
}

@(private)
release_ct_font :: proc(f: CT.FontRef) {
	if f != nil {
		CF.Release(cast(CF.TypeRef)f)
	}
}
