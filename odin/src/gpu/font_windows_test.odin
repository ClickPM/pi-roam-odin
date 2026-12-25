#+build windows
package pi_odin_gpu

import "core:math"
import "core:os"
import "core:testing"
import win32 "core:sys/windows"

// Windows-only tests for C10 (`Segoe UI Variable Text` GDI rasterizer).

foreign import user32_font_test "system:User32.lib"

GR_GDIOBJECTS :: win32.DWORD(0)

@(default_calling_convention = "system")
foreign user32_font_test {
	GetGuiResources :: proc(hProcess: win32.HANDLE, uiFlags: win32.DWORD) -> win32.DWORD ---
}

@(private = "file")
win_glyph_centroid_x :: proc(fa: ^Font_Atlas, g: Glyph_Entry) -> f64 {
	if !g.has_bitmap || g.w <= 0 || g.h <= 0 do return 0
	x0 := int(math.round(g.u0 * f32(ATLAS_SIZE)))
	y0 := int(math.round(g.v0 * f32(ATLAS_SIZE)))
	gw := int(math.round(g.w))
	gh := int(math.round(g.h))
	num: f64 = 0
	den: f64 = 0
	for y in 0 ..< gh {
		row := (y0 + y) * ATLAS_SIZE + x0
		for x in 0 ..< gw {
			v := f64(fa.pixels[row + x])
			num += v * (f64(g.xoff) + f64(x) + 0.5)
			den += v
		}
	}
	if den <= 0 do return 0
	return num / den
}

@(test)
test_sdc_c10_windows_gdi_ui_font :: proc(t: ^testing.T) {
	fa: Font_Atlas
	font_atlas_init_cpu(&fa)
	defer font_atlas_destroy(&fa)

	// 1. When SegUIVar.ttf exists, GDI path MUST be active.
	_, stat_err := os.stat(`C:\Windows\Fonts\SegUIVar.ttf`, context.temp_allocator)
	if stat_err == nil {
		testing.expect(t, font_platform_is_ready(&fa.platform), "C10: SegUIVar.ttf exists, so GDI platform font must be ready")
	}
	if !font_platform_is_ready(&fa.platform) {
		return
	}

	// 2. Uppercase, lowercase, digits, punctuation must produce non-empty bitmaps via GDI.
	samples := "AZaz09.,!?;:-/()"
	for r in samples {
		testing.expectf(t, font_platform_handles_rune(&fa.platform, r, false, false), "C10: GDI must handle %r", r)
		g := font_atlas_get_glyph(&fa, r, 14, 0, false, false)
		testing.expectf(t, g.has_bitmap && g.w > 0 && g.h > 0 && g.advance_px > 0, "C10: glyph %r must have bitmap and advance", r)
	}

	// 3. Semibold must differ from Regular (different bitmap or advance width).
	g_reg := font_atlas_get_glyph(&fa, 'H', 16, 0, false, false)
	g_bld := font_atlas_get_glyph(&fa, 'H', 16, 0, false, true)
	testing.expect(t, g_reg.has_bitmap && g_bld.has_bitmap)
	diff_found := abs(g_reg.advance_px - g_bld.advance_px) > 0.05 || g_reg.w != g_bld.w || g_reg.h != g_bld.h
	if !diff_found {
		rx0 := int(math.round(g_reg.u0 * f32(ATLAS_SIZE)))
		ry0 := int(math.round(g_reg.v0 * f32(ATLAS_SIZE)))
		bx0 := int(math.round(g_bld.u0 * f32(ATLAS_SIZE)))
		by0 := int(math.round(g_bld.v0 * f32(ATLAS_SIZE)))
		gw := int(math.round(g_reg.w))
		gh := int(math.round(g_reg.h))
		for y in 0 ..< gh {
			for x in 0 ..< gw {
				if fa.pixels[(ry0 + y) * ATLAS_SIZE + rx0 + x] != fa.pixels[(by0 + y) * ATLAS_SIZE + bx0 + x] {
					diff_found = true
					break
				}
			}
			if diff_found do break
		}
	}
	testing.expect(t, diff_found, "C10: Semibold glyph must differ from Regular")

	// 4. Four 1/4-px subpixel positions shift centroid right by ~0.25 px each.
	c0 := win_glyph_centroid_x(&fa, font_atlas_get_glyph(&fa, 'H', 14, 0, false, false))
	c1 := win_glyph_centroid_x(&fa, font_atlas_get_glyph(&fa, 'H', 14, 1, false, false))
	c2 := win_glyph_centroid_x(&fa, font_atlas_get_glyph(&fa, 'H', 14, 2, false, false))
	c3 := win_glyph_centroid_x(&fa, font_atlas_get_glyph(&fa, 'H', 14, 3, false, false))
	testing.expectf(t, abs((c1 - c0) - 0.25) < 0.08, "C10: subpixel 0->1 shift expected ~0.25, got %.3f", c1 - c0)
	testing.expectf(t, abs((c2 - c1) - 0.25) < 0.08, "C10: subpixel 1->2 shift expected ~0.25, got %.3f", c2 - c1)
	testing.expectf(t, abs((c3 - c2) - 0.25) < 0.08, "C10: subpixel 2->3 shift expected ~0.25, got %.3f", c3 - c2)

	// 5. Measured width of a long string equals sum of glyph advances and matches design-unit width within < 0.5 px.
	phrase := "Model Providers & Keyboard shortcuts: Settings 1234567890"
	size_px :: u16(14)
	measured := font_atlas_measure_text(&fa, phrase, f32(size_px), false, 1.0, false)
	sum_adv: f32 = 0
	design_sum: i64 = 0
	for r in phrase {
		g := font_atlas_get_glyph(&fa, r, size_px, 0, false, false)
		sum_adv += g.advance_px
		gi, ok := gdi_lookup_glyph_index(&fa.platform, r, false)
		testing.expect(t, ok)
		dadv, dok := gdi_get_design_advance(&fa.platform, gi, false)
		testing.expect(t, dok)
		design_sum += i64(dadv)
	}
	want_design_w := f32(design_sum) * f32(size_px) / f32(fa.platform.em_square_reg)
	testing.expectf(t, abs(measured - sum_adv) < 0.01, "C10: measure_text (%.3f) must equal sum of advances (%.3f)", measured, sum_adv)
	testing.expectf(t, abs(measured - want_design_w) < 0.5, "C10: measured width (%.3f) must match design width (%.3f) within 0.5px", measured, want_design_w)

	// 6. CJK characters must NOT use GDI and must still produce valid bitmaps via stb_truetype.
	testing.expect(t, !font_platform_handles_rune(&fa.platform, '中', false, false), "C10: CJK must stay on stb_truetype path")
	testing.expect(t, !font_platform_handles_rune(&fa.platform, 'A', true, false), "C10: mono must stay on stb_truetype path")
	g_cjk := font_atlas_get_glyph(&fa, '中', 14, 0, false, false)
	testing.expect(t, g_cjk.has_bitmap && g_cjk.w > 0 && g_cjk.h > 0, "C10: CJK rune must render bitmap via stb_truetype")

	// 7. Repeated create/destroy must not leak GDI handles.
	proc_h := win32.GetCurrentProcess()
	// Warm up one cycle first so lazy DLL/process GDI init settles.
	{
		warm: Font_Atlas
		font_atlas_init_cpu(&warm)
		_ = font_atlas_get_glyph(&warm, 'A', 12, 0, false, false)
		_ = font_atlas_get_glyph(&warm, 'B', 16, 0, false, true)
		font_atlas_destroy(&warm)
	}
	before := GetGuiResources(proc_h, GR_GDIOBJECTS)
	for _ in 0 ..< 16 {
		tmp: Font_Atlas
		font_atlas_init_cpu(&tmp)
		_ = font_atlas_get_glyph(&tmp, 'A', 12, 0, false, false)
		_ = font_atlas_get_glyph(&tmp, 'B', 14, 1, false, true)
		_ = font_atlas_get_glyph(&tmp, 'C', 18, 2, false, false)
		font_atlas_destroy(&tmp)
	}
	after := GetGuiResources(proc_h, GR_GDIOBJECTS)
	testing.expect_value(t, after, before)
}
