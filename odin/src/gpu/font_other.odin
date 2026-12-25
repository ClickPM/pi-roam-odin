#+build !darwin
#+build !windows
package pi_odin_gpu

// Fallback stub for platforms without a native platform font backend (uses `stb_truetype` in `font.odin`).

Font_Platform_State :: struct {}

font_platform_init :: proc(ps: ^Font_Platform_State) {
	_ = ps
}

font_platform_destroy :: proc(ps: ^Font_Platform_State) {
	_ = ps
}

font_platform_is_ready :: proc(ps: ^Font_Platform_State) -> bool {
	_ = ps
	return false
}

font_platform_handles_all :: proc(ps: ^Font_Platform_State) -> bool {
	_ = ps
	return false
}

font_platform_handles_rune :: proc(ps: ^Font_Platform_State, codepoint: rune, is_mono, is_bold: bool) -> bool {
	_ = ps
	_ = codepoint
	_ = is_mono
	_ = is_bold
	return false
}

font_platform_ascent_ratio :: proc(ps: ^Font_Platform_State, size_px: u16, is_mono, is_bold: bool) -> f32 {
	_ = ps
	_ = size_px
	_ = is_mono
	_ = is_bold
	return 0.84
}

font_platform_rasterize_glyph :: proc(
	fa: ^Font_Atlas,
	codepoint: rune,
	size_px: u16,
	sub_x: u8,
	is_mono, is_bold: bool,
) -> (Glyph_Entry, Font_Platform_Result) {
	_ = fa
	_ = codepoint
	_ = size_px
	_ = sub_x
	_ = is_mono
	_ = is_bold
	return Glyph_Entry{}, .Fallback_Stb
}
