package pi_odin_gpu

import "core:c"
import "core:math"
import "core:os"
import stbtt "vendor:stb/truetype"
import "vendor:wgpu"
import ui "../ui"

// Cross-platform High-DPI UTF-8 & CJK Font Atlas.
// - Windows (`ODIN_OS == .Windows`): Win32 GDI (`font_windows.odin`) for non-mono UI text
//   (`Segoe UI Variable Text` Regular/Semibold with 4x horizontal oversampling, 4-phase subpixel
//   positioning, and unrounded design-unit advances), falling back per-rune to `vendor:stb/truetype`
//   for CJK (`msyh.ttc`), Mono (`CascadiaMono.ttf`), Symbols (`seguisym.ttf`), missing glyphs, or
//   systems without `SegUIVar.ttf` (`segoeui.ttf`).
// - macOS (`ODIN_OS == .Darwin`): native CoreText + CoreGraphics rasterizer (`font_darwin.odin`)
//   for authentic PingFang SC Regular/Semibold, SF Pro Text Regular/Semibold, SF Mono/Menlo Regular,
//   and automatic system fallback.
// - GPU sync: dirty-row partial `QueueWriteTexture` uploads & frame-boundary deferred atlas reset.

ATLAS_SIZE     :: 2048
ATLAS_PAD      :: 2
OVERSAMPLE_MAX :: u16(40)
SUBPIXEL_MAX   :: u16(20)
ITALIC_SHEAR   :: f32(0.2)

Font_Platform_Result :: enum u8 {
	Fallback_Stb = 0, // Rune not owned by platform path; fall through to stb_truetype
	Handled,          // Platform path handled it; cache normally
	Atlas_Full,       // Platform path owns it, but atlas needs reset; do NOT fall back or cache
}

Font_Face :: struct {
	loaded:  bool,
	data:    []u8,
	info:    stbtt.fontinfo,
	ascent:  i32,
	descent: i32,
	linegap: i32,
}

Glyph_Key :: struct {
	codepoint: rune,
	size_px:   u16,
	sub_x:     u8, // 0..3 -> 0.00, 0.25, 0.50, 0.75 px horizontal phase
	is_mono:   bool,
	is_bold:   bool,
	is_italic: bool,
}

Glyph_Entry :: struct {
	u0, v0, u1, v1: f32,
	xoff, yoff:     f32,
	w, h:           f32,
	advance_px:     f32,
	has_bitmap:     bool,
}

Font_Atlas :: struct {
	ui_face:       Font_Face,
	ui_bold_face:  Font_Face,
	cjk_face:      Font_Face,
	cjk_bold_face: Font_Face,
	mono_face:     Font_Face,
	symbol_face:   Font_Face,
	platform:      Font_Platform_State,

	pixels:        []u8,
	os_scratch:    [dynamic]u8, // Reusable oversampling / CoreGraphics raster scratch buffer
	pen_x:         int,
	pen_y:         int,
	row_h:         int,
	dirty_gpu:     bool,
	dirty_y0:      int,
	dirty_y1:      int,
	needs_reset:   bool,
	glyphs:        map[Glyph_Key]Glyph_Entry,
	wordmark:      Wordmark_Cache,

	gpu_ready:     bool,
	texture:       wgpu.Texture,
	tex_view:      wgpu.TextureView,
	sampler:       wgpu.Sampler,
}

@(private)
floor_even :: #force_inline proc(v: int) -> int {
	return v & ~int(1)
}

@(private)
ceil_even :: #force_inline proc(v: int) -> int {
	return (v + 1) & ~int(1)
}

font_atlas_mark_dirty_rows :: proc(fa: ^Font_Atlas, y0, y1: int) {
	cy0 := clamp(y0, 0, ATLAS_SIZE)
	cy1 := clamp(y1, 0, ATLAS_SIZE)
	if cy1 <= cy0 do return
	if !fa.dirty_gpu {
		fa.dirty_y0 = cy0
		fa.dirty_y1 = cy1
		fa.dirty_gpu = true
	} else {
		if cy0 < fa.dirty_y0 do fa.dirty_y0 = cy0
		if cy1 > fa.dirty_y1 do fa.dirty_y1 = cy1
	}
}

font_atlas_reset_contents :: proc(fa: ^Font_Atlas) {
	clear(&fa.glyphs)
	fa.wordmark.valid = false
	fa.wordmark.failed_for_w_px = 0
	for i in 0 ..< len(fa.pixels) do fa.pixels[i] = 0
	// Seed 2x2 solid white texel at (0,0)
	fa.pixels[0] = 255
	fa.pixels[1] = 255
	fa.pixels[ATLAS_SIZE] = 255
	fa.pixels[ATLAS_SIZE + 1] = 255
	fa.pen_x = ATLAS_PAD + 4
	fa.pen_y = ATLAS_PAD
	fa.row_h = 0
	fa.needs_reset = false
	fa.dirty_gpu = true
	fa.dirty_y0 = 0
	fa.dirty_y1 = ATLAS_SIZE
}

font_atlas_begin_frame :: proc(fa: ^Font_Atlas) {
	if fa.needs_reset {
		font_atlas_reset_contents(fa)
	}
}

font_atlas_alloc_rect :: proc(fa: ^Font_Atlas, gw, gh: int) -> (dst_x, dst_y: int, ok: bool) {
	if gw <= 0 || gh <= 0 || gw + ATLAS_PAD * 2 > ATLAS_SIZE || gh + ATLAS_PAD * 2 > ATLAS_SIZE {
		return 0, 0, false
	}
	if fa.needs_reset {
		// Defer clearing until start of next frame so already-emitted UVs this frame remain valid!
		return 0, 0, false
	}
	if fa.pen_x + gw + ATLAS_PAD > ATLAS_SIZE {
		fa.pen_x = ATLAS_PAD
		fa.pen_y += fa.row_h + ATLAS_PAD
		fa.row_h = 0
	}
	if fa.pen_y + gh + ATLAS_PAD > ATLAS_SIZE {
		fa.needs_reset = true
		return 0, 0, false
	}
	dst_x = fa.pen_x
	dst_y = fa.pen_y
	fa.pen_x += gw + ATLAS_PAD
	if gh > fa.row_h do fa.row_h = gh
	return dst_x, dst_y, true
}

font_atlas_init_cpu :: proc(fa: ^Font_Atlas) {
	fa.pixels = make([]u8, ATLAS_SIZE * ATLAS_SIZE)
	font_atlas_reset_contents(fa)

	font_platform_init(&fa.platform)

	when ODIN_OS == .Windows {
		load_first_font(&fa.ui_face, {
			`C:\Windows\Fonts\segoeui.ttf`,
			`C:\Windows\Fonts\arial.ttf`,
		}, 0)
		load_first_font(&fa.ui_bold_face, {
			`C:\Windows\Fonts\seguisb.ttf`,
			`C:\Windows\Fonts\segoeuib.ttf`,
			`C:\Windows\Fonts\arialbd.ttf`,
		}, 0)
		load_first_font(&fa.cjk_face, {
			`C:\Windows\Fonts\msyh.ttc`,
			`C:\Windows\Fonts\Deng.ttf`,
			`C:\Windows\Fonts\simhei.ttf`,
			`C:\Windows\Fonts\simsun.ttc`,
		}, 0)
		load_first_font(&fa.cjk_bold_face, {
			`C:\Windows\Fonts\msyhbd.ttc`,
			`C:\Windows\Fonts\Dengb.ttf`,
			`C:\Windows\Fonts\msyh.ttc`,
		}, 0)
		load_first_font(&fa.mono_face, {
			`C:\Windows\Fonts\CascadiaMono.ttf`,
			`C:\Windows\Fonts\consola.ttf`,
			`C:\Windows\Fonts\lucon.ttf`,
		}, 0)
		load_first_font(&fa.symbol_face, {
			`C:\Windows\Fonts\seguisym.ttf`,
			`C:\Windows\Fonts\segmdl2.ttf`,
		}, 0)
	} else when ODIN_OS == .Darwin {
		// Fallback stb_truetype faces only if CoreText is somehow unavailable.
		if !font_platform_is_ready(&fa.platform) {
			load_first_font(&fa.ui_face, {
				"/System/Library/Fonts/SFNS.ttf",
				"/System/Library/Fonts/Helvetica.ttc",
				"/Library/Fonts/Arial.ttf",
			}, 0)
			load_first_font(&fa.ui_bold_face, {
				"/System/Library/Fonts/Helvetica.ttc",
				"/Library/Fonts/Arial Bold.ttf",
				"/System/Library/Fonts/SFNS.ttf",
			}, 1)
			load_first_font(&fa.cjk_face, {
				"/System/Library/Fonts/Hiragino Sans GB.ttc",
				"/System/Library/Fonts/PingFang.ttc",
			}, 0)
			load_first_font(&fa.cjk_bold_face, {
				"/System/Library/Fonts/Hiragino Sans GB.ttc",
				"/System/Library/Fonts/PingFang.ttc",
			}, 2)
			load_first_font(&fa.mono_face, {
				"/System/Library/Fonts/Menlo.ttc",
				"/System/Library/Fonts/SFNSMono.ttf",
				"/System/Library/Fonts/Monaco.ttf",
			}, 0)
			load_first_font(&fa.symbol_face, {
				"/System/Library/Fonts/Apple Symbols.ttf",
				"/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
			}, 0)
		}
	}
}

font_atlas_init_gpu :: proc(fa: ^Font_Atlas, device: wgpu.Device) -> bool {
	if device == nil do return false
	if fa.gpu_ready do return true

	fa.texture = wgpu.DeviceCreateTexture(device, &wgpu.TextureDescriptor{
		label         = "pi_odin_font_atlas",
		usage         = {.TextureBinding, .CopyDst},
		dimension     = ._2D,
		size          = {ATLAS_SIZE, ATLAS_SIZE, 1},
		format        = .R8Unorm,
		mipLevelCount = 1,
		sampleCount   = 1,
	})
	if fa.texture == nil do return false

	fa.tex_view = wgpu.TextureCreateView(fa.texture)
	fa.sampler = wgpu.DeviceCreateSampler(device, &wgpu.SamplerDescriptor{
		label         = "pi_odin_font_sampler",
		addressModeU  = .ClampToEdge,
		addressModeV  = .ClampToEdge,
		addressModeW  = .ClampToEdge,
		magFilter     = .Linear,
		minFilter     = .Linear,
		mipmapFilter  = .Nearest,
		lodMaxClamp   = 1.0,
		maxAnisotropy = 1,
	})
	fa.dirty_gpu = true
	fa.dirty_y0 = 0
	fa.dirty_y1 = ATLAS_SIZE
	fa.gpu_ready = fa.tex_view != nil && fa.sampler != nil
	return fa.gpu_ready
}

font_atlas_destroy :: proc(fa: ^Font_Atlas) {
	if fa.sampler != nil do wgpu.SamplerRelease(fa.sampler)
	if fa.tex_view != nil do wgpu.TextureViewRelease(fa.tex_view)
	if fa.texture != nil do wgpu.TextureRelease(fa.texture)

	font_platform_destroy(&fa.platform)
	delete(fa.glyphs)
	delete(fa.pixels)
	delete(fa.os_scratch)
	free_face(&fa.ui_face)
	free_face(&fa.ui_bold_face)
	free_face(&fa.cjk_face)
	free_face(&fa.cjk_bold_face)
	free_face(&fa.mono_face)
	free_face(&fa.symbol_face)
	fa^ = {}
}

font_atlas_upload_if_dirty :: proc(fa: ^Font_Atlas, queue: wgpu.Queue) {
	if !fa.gpu_ready || !fa.dirty_gpu || queue == nil || fa.texture == nil do return
	y0 := clamp(fa.dirty_y0, 0, ATLAS_SIZE)
	y1 := clamp(fa.dirty_y1, y0, ATLAS_SIZE)
	rows := y1 - y0
	if rows <= 0 {
		fa.dirty_gpu = false
		return
	}
	byte_offset := y0 * ATLAS_SIZE
	byte_len := uint(rows * ATLAS_SIZE)
	wgpu.QueueWriteTexture(
		queue,
		&wgpu.TexelCopyTextureInfo{
			texture  = fa.texture,
			mipLevel = 0,
			origin   = {0, u32(y0), 0},
			aspect   = .All,
		},
		&fa.pixels[byte_offset],
		byte_len,
		&wgpu.TexelCopyBufferLayout{
			offset       = 0,
			bytesPerRow  = ATLAS_SIZE,
			rowsPerImage = u32(rows),
		},
		&wgpu.Extent3D{ATLAS_SIZE, u32(rows), 1},
	)
	fa.dirty_gpu = false
	fa.dirty_y0 = 0
	fa.dirty_y1 = 0
}

font_atlas_measure_text :: proc(fa: ^Font_Atlas, text: string, font_size_dp: f32, is_mono: bool, dpi_scale: f32, is_bold: bool = false) -> f32 {
	if len(text) == 0 do return 0
	platform_ready := font_platform_is_ready(&fa.platform)
	if !platform_ready && !fa.ui_face.loaded && !fa.cjk_face.loaded && !fa.mono_face.loaded {
		return ui.fallback_measure_text(text, font_size_dp, is_mono, is_bold)
	}
	use_all_platform := font_platform_handles_all(&fa.platform)
	s := dpi_scale > 0 ? dpi_scale : 1.0
	size_px := u16(clamp(int(math.round(font_size_dp * s)), 8, 128))
	total_px: f32 = 0
	prev_r: rune = 0
	prev_platform := false
	for r in text {
		if r == '\n' || r == '\r' {
			prev_r = 0
			prev_platform = false
			continue
		}
		if r == '\t' {
			g := font_atlas_get_glyph(fa, ' ', size_px, 0, is_mono, is_bold)
			total_px += g.advance_px * 4.0
			prev_r = 0
			prev_platform = false
			continue
		}
		cur_platform := use_all_platform || (platform_ready && font_platform_handles_rune(&fa.platform, r, is_mono, is_bold))
		if prev_r != 0 && !is_mono && !prev_platform && !cur_platform {
			total_px += stb_kern_advance_px(fa, prev_r, r, size_px, is_mono, is_bold)
		}
		g := font_atlas_get_glyph(fa, r, size_px, 0, is_mono, is_bold)
		total_px += g.advance_px
		prev_r = r
		prev_platform = cur_platform
	}
	return total_px / s
}

// Emits UTF-8 / CJK glyph quads directly into the unified `R_Instance` batch (`tex_mode = 1.0`).
font_atlas_emit_text_instances :: proc(
	fa: ^Font_Atlas,
	out: ^[dynamic]R_Instance,
	x_dp, y_dp: f32,
	text: string,
	font_size_dp: f32,
	color: ui.Color,
	is_mono: bool,
	dpi_scale: f32,
	is_bold: bool = false,
	is_italic: bool = false,
) {
	if len(text) == 0 do return
	s := dpi_scale > 0 ? dpi_scale : 1.0
	size_px := u16(clamp(int(math.round(font_size_dp * s)), 8, 128))
	platform_ready := font_platform_is_ready(&fa.platform)
	use_all_platform := font_platform_handles_all(&fa.platform)

	// Optically balanced CSS em-box baseline (`0.84 * em` centers both Latin caps and CJK ideographs cleanly!)
	ascent_ratio: f32 = 0.84
	if platform_ready {
		ascent_ratio = font_platform_ascent_ratio(&fa.platform, size_px, is_mono, is_bold)
	}

	pen_x := math.round(x_dp * s)
	baseline_y := math.round(y_dp * s + f32(size_px) * ascent_ratio)
	prev_r: rune = 0
	prev_platform := false

	for r in text {
		if r == '\n' || r == '\r' {
			prev_r = 0
			prev_platform = false
			continue
		}
		if r == '\t' {
			g := font_atlas_get_glyph(fa, ' ', size_px, 0, is_mono, is_bold)
			pen_x += g.advance_px * 4.0
			prev_r = 0
			prev_platform = false
			continue
		}
		cur_platform := use_all_platform || (platform_ready && font_platform_handles_rune(&fa.platform, r, is_mono, is_bold))
		if prev_r != 0 && !is_mono && !prev_platform && !cur_platform {
			pen_x += stb_kern_advance_px(fa, prev_r, r, size_px, is_mono, is_bold)
		}

		sub_x: u8 = 0
		px_floor := math.floor(pen_x)
		if size_px <= SUBPIXEL_MAX {
			q := int(math.floor((pen_x - px_floor) * 4.0 + 0.5))
			if q >= 4 {
				px_floor += 1.0
				q = 0
			}
			sub_x = u8(q)
		} else {
			px_floor = math.round(pen_x)
		}

		g := font_atlas_get_glyph(fa, r, size_px, sub_x, is_mono, is_bold, is_italic)
		if g.has_bitmap && g.w > 0 && g.h > 0 {
			gx0 := px_floor + g.xoff
			gy0 := baseline_y + g.yoff
			gx1 := gx0 + g.w
			gy1 := gy0 + g.h
			append(out, R_Instance{
				dst_rect      = {gx0, gy0, gx1, gy1},
				uv_rect       = {g.u0, g.v0, g.u1, g.v1},
				color_tl      = color,
				color_bl      = color,
				color_tr      = color,
				color_br      = color,
				box_center    = {(gx0 + gx1) * 0.5, (gy0 + gy1) * 0.5},
				box_half_size = {g.w * 0.5, g.h * 0.5},
				corner_radii  = {0, 0, 0, 0},
				params        = {0, 0, 0, 1.0}, // tex_mode = 1.0 (R8Unorm glyph coverage)
			})
		}
		pen_x += g.advance_px
		prev_r = r
		prev_platform = cur_platform
	}
}

// Cross-platform synthetic italic: horizontally shears an already-rasterized upright glyph bitmap
// around the baseline (`y = 0`) with slope `ITALIC_SHEAR` (0.2). Advance width stays identical to upright.
@(private)
font_atlas_shear_italic_glyph :: proc(fa: ^Font_Atlas, reg: Glyph_Entry) -> Glyph_Entry {
	if !reg.has_bitmap || reg.w <= 0 || reg.h <= 0 {
		return Glyph_Entry{advance_px = reg.advance_px, has_bitmap = false}
	}
	src_x0 := int(math.round(reg.u0 * f32(ATLAS_SIZE)))
	src_y0 := int(math.round(reg.v0 * f32(ATLAS_SIZE)))
	rw := int(math.round(reg.w))
	rh := int(math.round(reg.h))
	if src_x0 < 0 || src_y0 < 0 || src_x0 + rw > ATLAS_SIZE || src_y0 + rh > ATLAS_SIZE || rw <= 0 || rh <= 0 {
		return Glyph_Entry{advance_px = reg.advance_px, has_bitmap = false}
	}

	// dy is relative to baseline (negative above baseline, positive below baseline).
	// A pixel at (gx, dy) shifts to gx' = gx + (-dy) * ITALIC_SHEAR.
	dy_top := reg.yoff
	dy_bot := reg.yoff + f32(rh)
	shift_top := -dy_top * ITALIC_SHEAR
	shift_bot := -dy_bot * ITALIC_SHEAR
	min_shift := min(shift_top, shift_bot)
	max_shift := max(shift_top, shift_bot)

	out_x0 := int(math.floor(reg.xoff + min_shift)) - 1
	out_x1 := int(math.ceil(reg.xoff + f32(rw) + max_shift)) + 1
	gw := out_x1 - out_x0
	gh := rh
	if gw <= 0 || gh <= 0 || gw > 384 || gh > 384 {
		return Glyph_Entry{advance_px = reg.advance_px, has_bitmap = false}
	}

	dst_x, dst_y, alloc_ok := font_atlas_alloc_rect(fa, gw, gh)
	if !alloc_ok {
		return Glyph_Entry{advance_px = reg.advance_px, has_bitmap = false}
	}

	for y in 0 ..< gh {
		dy := reg.yoff + f32(y) + 0.5
		src_row := (src_y0 + y) * ATLAS_SIZE + src_x0
		dst_row := (dst_y + y) * ATLAS_SIZE + dst_x
		// Inverse map: dest_gx = out_x0 + x + 0.5 -> src_gx = dest_gx + dy * ITALIC_SHEAR
		base_src_fx := f32(out_x0) + dy * ITALIC_SHEAR - reg.xoff
		for x in 0 ..< gw {
			src_fx := base_src_fx + f32(x)
			ix0 := int(math.floor(src_fx))
			frac := src_fx - f32(ix0)
			ix1 := ix0 + 1
			s0: f32 = (ix0 >= 0 && ix0 < rw) ? f32(fa.pixels[src_row + ix0]) : 0.0
			s1: f32 = (ix1 >= 0 && ix1 < rw) ? f32(fa.pixels[src_row + ix1]) : 0.0
			val := s0 * (1.0 - frac) + s1 * frac
			fa.pixels[dst_row + x] = u8(clamp(math.round(val), 0.0, 255.0))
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
		yoff       = reg.yoff,
		w          = f32(gw),
		h          = f32(gh),
		advance_px = reg.advance_px,
		has_bitmap = true,
	}
}

font_atlas_get_glyph :: proc(fa: ^Font_Atlas, codepoint: rune, size_px: u16, sub_x: u8 = 0, is_mono: bool = false, is_bold: bool = false, is_italic: bool = false) -> Glyph_Entry {
	eff_sub := size_px <= SUBPIXEL_MAX ? (sub_x & 3) : 0
	key := Glyph_Key{codepoint = codepoint, size_px = size_px, sub_x = eff_sub, is_mono = is_mono, is_bold = is_bold, is_italic = is_italic}
	if existing, ok := fa.glyphs[key]; ok {
		return existing
	}

	if is_italic {
		reg := font_atlas_get_glyph(fa, codepoint, size_px, eff_sub, is_mono, is_bold, false)
		ent := font_atlas_shear_italic_glyph(fa, reg)
		if !fa.needs_reset {
			fa.glyphs[key] = ent
		}
		return ent
	}

	if font_platform_is_ready(&fa.platform) {
		ent, res := font_platform_rasterize_glyph(fa, codepoint, size_px, eff_sub, is_mono, is_bold)
		switch res {
		case .Handled:
			if !fa.needs_reset {
				fa.glyphs[key] = ent
			}
			return ent
		case .Atlas_Full:
			// Atlas is full and awaiting frame-boundary reset: never fall back to stb and never cache.
			return ent
		case .Fallback_Stb:
			// Rune not handled by platform path: continue to stb_truetype below.
		}
	}

	face, glyph_idx := pick_face_for_rune(fa, codepoint, is_mono, is_bold)
	if face == nil || glyph_idx == 0 {
		adv := f32(size_px) * (codepoint >= 0x2E80 ? 1.0 : 0.55)
		ent := Glyph_Entry{advance_px = adv, has_bitmap = false}
		fa.glyphs[key] = ent
		return ent
	}

	// Use CSS-standard `ScaleForMappingEmToPixels` so Latin, CJK & Mono sizes match `index.html` 1:1!
	scale := stbtt.ScaleForMappingEmToPixels(&face.info, f32(size_px))
	adv_i, lsb_i: c.int
	stbtt.GetGlyphHMetrics(&face.info, glyph_idx, &adv_i, &lsb_i)
	adv_px := f32(adv_i) * scale
	shift_x := f32(eff_sub) * 0.25

	// Use even-aligned, zero-padded 2x2 oversampling for crisp stems with exact integer offsets!
	oversample := size_px <= OVERSAMPLE_MAX ? 2 : 1
	os_f := f32(oversample)

	ix0, iy0, ix1, iy1: c.int
	stbtt.GetGlyphBitmapBoxSubpixel(&face.info, glyph_idx, scale * os_f, scale * os_f, shift_x * os_f, 0.0, &ix0, &iy0, &ix1, &iy1)
	os_w := int(ix1 - ix0)
	os_h := int(iy1 - iy0)

	if os_w <= 0 || os_h <= 0 {
		ent := Glyph_Entry{advance_px = adv_px, has_bitmap = false}
		fa.glyphs[key] = ent
		return ent
	}

	aligned_ix0 := oversample == 2 ? floor_even(int(ix0)) : int(ix0)
	aligned_iy0 := oversample == 2 ? floor_even(int(iy0)) : int(iy0)
	aligned_ix1 := oversample == 2 ? ceil_even(int(ix1)) : int(ix1)
	aligned_iy1 := oversample == 2 ? ceil_even(int(iy1)) : int(iy1)

	buf_w := aligned_ix1 - aligned_ix0
	buf_h := aligned_iy1 - aligned_iy0
	gw := oversample == 2 ? (buf_w / 2) : buf_w
	gh := oversample == 2 ? (buf_h / 2) : buf_h

	dst_x, dst_y, alloc_ok := font_atlas_alloc_rect(fa, gw, gh)
	if !alloc_ok {
		return Glyph_Entry{advance_px = adv_px, has_bitmap = false}
	}

	if oversample == 2 {
		needed := buf_w * buf_h
		if len(fa.os_scratch) < needed {
			resize(&fa.os_scratch, needed)
		}
		for i in 0 ..< needed do fa.os_scratch[i] = 0
		pad_l := int(ix0) - aligned_ix0
		pad_t := int(iy0) - aligned_iy0
		stbtt.MakeGlyphBitmapSubpixel(
			&face.info,
			&fa.os_scratch[pad_t * buf_w + pad_l],
			c.int(os_w),
			c.int(os_h),
			c.int(buf_w),
			scale * 2.0,
			scale * 2.0,
			shift_x * 2.0,
			0.0,
			glyph_idx,
		)

		for y in 0 ..< gh {
			r0 := (y * 2) * buf_w
			r1 := (y * 2 + 1) * buf_w
			dst_row := (dst_y + y) * ATLAS_SIZE + dst_x
			for x in 0 ..< gw {
				sx := x * 2
				sum := u32(fa.os_scratch[r0 + sx]) +
				       u32(fa.os_scratch[r0 + sx + 1]) +
				       u32(fa.os_scratch[r1 + sx]) +
				       u32(fa.os_scratch[r1 + sx + 1])
				fa.pixels[dst_row + x] = u8((sum + 2) >> 2)
			}
		}
	} else {
		dst_ptr := &fa.pixels[dst_y * ATLAS_SIZE + dst_x]
		stbtt.MakeGlyphBitmapSubpixel(&face.info, dst_ptr, c.int(gw), c.int(gh), ATLAS_SIZE, scale, scale, shift_x, 0.0, glyph_idx)
	}
	font_atlas_mark_dirty_rows(fa, dst_y, dst_y + gh)

	inv := f32(1.0) / f32(ATLAS_SIZE)
	ent := Glyph_Entry{
		u0         = f32(dst_x) * inv,
		v0         = f32(dst_y) * inv,
		u1         = f32(dst_x + gw) * inv,
		v1         = f32(dst_y + gh) * inv,
		xoff       = f32(oversample == 2 ? (aligned_ix0 / 2) : aligned_ix0),
		yoff       = f32(oversample == 2 ? (aligned_iy0 / 2) : aligned_iy0),
		w          = f32(gw),
		h          = f32(gh),
		advance_px = adv_px,
		has_bitmap = true,
	}
	fa.glyphs[key] = ent
	return ent
}

@(private)
stb_kern_advance_px :: proc(fa: ^Font_Atlas, prev_r, cur_r: rune, size_px: u16, is_mono, is_bold: bool) -> f32 {
	f1, g1 := pick_face_for_rune(fa, prev_r, is_mono, is_bold)
	f2, g2 := pick_face_for_rune(fa, cur_r, is_mono, is_bold)
	if f1 == nil || f1 != f2 || g1 == 0 || g2 == 0 do return 0
	kern := stbtt.GetGlyphKernAdvance(&f1.info, g1, g2)
	if kern == 0 do return 0
	scale := stbtt.ScaleForMappingEmToPixels(&f1.info, f32(size_px))
	return f32(kern) * scale
}

@(private)
pick_face_for_rune :: proc(fa: ^Font_Atlas, r: rune, is_mono: bool, is_bold: bool) -> (^Font_Face, c.int) {
	order: [6]^Font_Face
	if is_mono {
		order = {&fa.mono_face, &fa.ui_face, &fa.cjk_face, &fa.symbol_face, &fa.ui_bold_face, &fa.cjk_bold_face}
	} else if r >= 0x2E80 {
		if is_bold {
			order = {&fa.cjk_bold_face, &fa.cjk_face, &fa.ui_bold_face, &fa.ui_face, &fa.symbol_face, &fa.mono_face}
		} else {
			order = {&fa.cjk_face, &fa.ui_face, &fa.symbol_face, &fa.mono_face, &fa.cjk_bold_face, &fa.ui_bold_face}
		}
	} else {
		if is_bold {
			order = {&fa.ui_bold_face, &fa.ui_face, &fa.symbol_face, &fa.cjk_bold_face, &fa.cjk_face, &fa.mono_face}
		} else {
			order = {&fa.ui_face, &fa.symbol_face, &fa.cjk_face, &fa.mono_face, &fa.ui_bold_face, &fa.cjk_bold_face}
		}
	}

	for f in order {
		if !f.loaded do continue
		gi := stbtt.FindGlyphIndex(&f.info, r)
		if gi != 0 {
			return f, gi
		}
	}
	return nil, 0
}

@(private)
load_first_font :: proc(face: ^Font_Face, paths: []string, ttc_index: c.int) {
	for path in paths {
		bytes, err := os.read_entire_file(path, context.allocator)
		if err != nil || len(bytes) < 64 {
			if len(bytes) > 0 do delete(bytes)
			continue
		}
		offset := stbtt.GetFontOffsetForIndex(raw_data(bytes), ttc_index)
		if offset < 0 {
			offset = stbtt.GetFontOffsetForIndex(raw_data(bytes), 0)
		}
		if offset < 0 {
			delete(bytes)
			continue
		}
		if !stbtt.InitFont(&face.info, raw_data(bytes), offset) {
			delete(bytes)
			continue
		}
		asc, desc, lg: c.int
		stbtt.GetFontVMetrics(&face.info, &asc, &desc, &lg)
		face.data = bytes
		face.ascent = i32(asc)
		face.descent = i32(desc)
		face.linegap = i32(lg)
		face.loaded = true
		return
	}
}

@(private)
free_face :: proc(face: ^Font_Face) {
	if len(face.data) > 0 {
		delete(face.data)
		face.data = nil
	}
	face.loaded = false
}
