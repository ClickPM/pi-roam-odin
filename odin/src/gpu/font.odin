package pi_odin_gpu

import "core:c"
import "core:math"
import "core:os"
import stbtt "vendor:stb/truetype"
import "vendor:wgpu"
import ui "../ui"

// Cross-platform High-DPI UTF-8 & CJK Font Atlas (`vendor:stb/truetype`).
// Features 2x2 oversampled glyph rasterization for print-sharp 9dp-12dp Latin/CJK/Mono text
// at 1x & 2x DPI, genuine system Regular + Bold font faces, and exact ascent-snapped baselines.

ATLAS_SIZE     :: 2048
ATLAS_PAD      :: 2
OVERSAMPLE_MAX :: u16(40)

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
	is_mono:   bool,
	is_bold:   bool,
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

	pixels:        []u8,
	os_scratch:    [dynamic]u8, // Reusable 2x2 oversampling raster scratch buffer
	pen_x:         int,
	pen_y:         int,
	row_h:         int,
	dirty_gpu:     bool,
	glyphs:        map[Glyph_Key]Glyph_Entry,

	gpu_ready:     bool,
	texture:       wgpu.Texture,
	tex_view:      wgpu.TextureView,
	sampler:       wgpu.Sampler,
}

font_atlas_init_cpu :: proc(fa: ^Font_Atlas) {
	fa.pixels = make([]u8, ATLAS_SIZE * ATLAS_SIZE)
	fa.pen_x = ATLAS_PAD + 4
	fa.pen_y = ATLAS_PAD
	fa.row_h = 0
	fa.dirty_gpu = true

	// Seed 2x2 solid white texel at (0,0)
	fa.pixels[0] = 255
	fa.pixels[1] = 255
	fa.pixels[ATLAS_SIZE] = 255
	fa.pixels[ATLAS_SIZE + 1] = 255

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
		load_first_font(&fa.ui_face, {
			"/System/Library/Fonts/SFNS.ttf",
			"/System/Library/Fonts/Helvetica.ttc",
			"/Library/Fonts/Arial.ttf",
		}, 0)
		load_first_font(&fa.ui_bold_face, {
			"/System/Library/Fonts/SFNS.ttf",
			"/System/Library/Fonts/Helvetica.ttc",
			"/Library/Fonts/Arial Bold.ttf",
		}, 1)
		load_first_font(&fa.cjk_face, {
			"/System/Library/Fonts/PingFang.ttc",
			"/System/Library/Fonts/STHeiti Medium.ttc",
			"/System/Library/Fonts/Hiragino Sans GB.ttc",
		}, 0)
		load_first_font(&fa.cjk_bold_face, {
			"/System/Library/Fonts/PingFang.ttc",
			"/System/Library/Fonts/STHeiti Medium.ttc",
		}, 2)
		load_first_font(&fa.mono_face, {
			"/System/Library/Fonts/SFNSMono.ttf",
			"/System/Library/Fonts/Menlo.ttc",
			"/System/Library/Fonts/Monaco.ttf",
		}, 0)
		load_first_font(&fa.symbol_face, {
			"/System/Library/Fonts/Apple Symbols.ttf",
			"/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
		}, 0)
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
	fa.gpu_ready = fa.tex_view != nil && fa.sampler != nil
	return fa.gpu_ready
}

font_atlas_destroy :: proc(fa: ^Font_Atlas) {
	if fa.sampler != nil do wgpu.SamplerRelease(fa.sampler)
	if fa.tex_view != nil do wgpu.TextureViewRelease(fa.tex_view)
	if fa.texture != nil do wgpu.TextureRelease(fa.texture)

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
	wgpu.QueueWriteTexture(
		queue,
		&wgpu.TexelCopyTextureInfo{
			texture  = fa.texture,
			mipLevel = 0,
			origin   = {0, 0, 0},
			aspect   = .All,
		},
		raw_data(fa.pixels),
		uint(len(fa.pixels)),
		&wgpu.TexelCopyBufferLayout{
			offset       = 0,
			bytesPerRow  = ATLAS_SIZE,
			rowsPerImage = ATLAS_SIZE,
		},
		&wgpu.Extent3D{ATLAS_SIZE, ATLAS_SIZE, 1},
	)
	fa.dirty_gpu = false
}

font_atlas_measure_text :: proc(fa: ^Font_Atlas, text: string, font_size_dp: f32, is_mono: bool, dpi_scale: f32, is_bold: bool = false) -> f32 {
	if len(text) == 0 do return 0
	if !fa.ui_face.loaded && !fa.cjk_face.loaded && !fa.mono_face.loaded {
		return ui.fallback_measure_text(text, font_size_dp, is_mono)
	}
	s := dpi_scale > 0 ? dpi_scale : 1.0
	size_px := u16(clamp(int(math.round(font_size_dp * s)), 8, 128))
	total_px: f32 = 0
	for r in text {
		if r == '\n' || r == '\r' do continue
		if r == '\t' {
			g := font_atlas_get_glyph(fa, ' ', size_px, is_mono, is_bold)
			total_px += g.advance_px * 4.0
			continue
		}
		g := font_atlas_get_glyph(fa, r, size_px, is_mono, is_bold)
		total_px += g.advance_px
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
) {
	if len(text) == 0 do return
	s := dpi_scale > 0 ? dpi_scale : 1.0
	size_px := u16(clamp(int(math.round(font_size_dp * s)), 8, 128))

	// Compute real ascent baseline snapped cleanly to physical pixel grid
	ascent_ratio: f32 = 0.80
	ref_face := is_mono ? &fa.mono_face : (is_bold && fa.ui_bold_face.loaded ? &fa.ui_bold_face : &fa.ui_face)
	if ref_face.loaded && ref_face.ascent > ref_face.descent {
		scale := stbtt.ScaleForPixelHeight(&ref_face.info, f32(size_px))
		ascent_ratio = clamp((f32(ref_face.ascent) * scale) / f32(size_px), 0.72, 0.90)
	}

	pen_x := math.round(x_dp * s)
	baseline_y := math.round(y_dp * s + f32(size_px) * ascent_ratio)

	for r in text {
		if r == '\n' || r == '\r' do continue
		if r == '\t' {
			g := font_atlas_get_glyph(fa, ' ', size_px, is_mono, is_bold)
			pen_x += g.advance_px * 4.0
			continue
		}
		g := font_atlas_get_glyph(fa, r, size_px, is_mono, is_bold)
		if g.has_bitmap && g.w > 0 && g.h > 0 {
			gx0 := math.round(pen_x + g.xoff)
			gy0 := math.round(baseline_y + g.yoff)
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
	}
}

font_atlas_get_glyph :: proc(fa: ^Font_Atlas, codepoint: rune, size_px: u16, is_mono: bool, is_bold: bool = false) -> Glyph_Entry {
	key := Glyph_Key{codepoint = codepoint, size_px = size_px, is_mono = is_mono, is_bold = is_bold}
	if existing, ok := fa.glyphs[key]; ok {
		return existing
	}

	face, glyph_idx := pick_face_for_rune(fa, codepoint, is_mono, is_bold)
	if face == nil || glyph_idx == 0 {
		adv := f32(size_px) * (codepoint >= 0x2E80 ? 1.0 : 0.55)
		ent := Glyph_Entry{advance_px = adv, has_bitmap = false}
		fa.glyphs[key] = ent
		return ent
	}

	scale := stbtt.ScaleForPixelHeight(&face.info, f32(size_px))
	adv_i, lsb_i: c.int
	stbtt.GetGlyphHMetrics(&face.info, glyph_idx, &adv_i, &lsb_i)
	adv_px := f32(adv_i) * scale

	// Use 2x2 oversampling for small/medium UI sizes (`<= 40px`) for crisp subpixel-quality stems!
	oversample := size_px <= OVERSAMPLE_MAX ? 2 : 1
	os_f := f32(oversample)

	ix0, iy0, ix1, iy1: c.int
	stbtt.GetGlyphBitmapBox(&face.info, glyph_idx, scale * os_f, scale * os_f, &ix0, &iy0, &ix1, &iy1)
	os_w := int(ix1 - ix0)
	os_h := int(iy1 - iy0)

	if os_w <= 0 || os_h <= 0 {
		ent := Glyph_Entry{advance_px = adv_px, has_bitmap = false}
		fa.glyphs[key] = ent
		return ent
	}

	gw := oversample == 2 ? ((os_w + 1) / 2) : os_w
	gh := oversample == 2 ? ((os_h + 1) / 2) : os_h

	if fa.pen_x + gw + ATLAS_PAD > ATLAS_SIZE {
		fa.pen_x = ATLAS_PAD
		fa.pen_y += fa.row_h + ATLAS_PAD
		fa.row_h = 0
	}
	if fa.pen_y + gh + ATLAS_PAD > ATLAS_SIZE {
		clear(&fa.glyphs)
		for i in 0 ..< len(fa.pixels) do fa.pixels[i] = 0
		fa.pixels[0] = 255
		fa.pixels[1] = 255
		fa.pixels[ATLAS_SIZE] = 255
		fa.pixels[ATLAS_SIZE + 1] = 255
		fa.pen_x = ATLAS_PAD + 4
		fa.pen_y = ATLAS_PAD
		fa.row_h = 0
	}

	dst_x := fa.pen_x
	dst_y := fa.pen_y
	fa.pen_x += gw + ATLAS_PAD
	if gh > fa.row_h do fa.row_h = gh

	if oversample == 2 {
		needed := os_w * os_h
		if len(fa.os_scratch) < needed {
			resize(&fa.os_scratch, needed)
		}
		for i in 0 ..< needed do fa.os_scratch[i] = 0
		stbtt.MakeGlyphBitmap(&face.info, raw_data(fa.os_scratch), c.int(os_w), c.int(os_h), c.int(os_w), scale * 2.0, scale * 2.0, glyph_idx)

		for y in 0 ..< gh {
			sy0 := y * 2
			sy1 := min(sy0 + 1, os_h - 1)
			for x in 0 ..< gw {
				sx0 := x * 2
				sx1 := min(sx0 + 1, os_w - 1)
				sum := u32(fa.os_scratch[sy0 * os_w + sx0]) +
				       u32(fa.os_scratch[sy0 * os_w + sx1]) +
				       u32(fa.os_scratch[sy1 * os_w + sx0]) +
				       u32(fa.os_scratch[sy1 * os_w + sx1])
				fa.pixels[(dst_y + y) * ATLAS_SIZE + (dst_x + x)] = u8((sum + 2) >> 2)
			}
		}
	} else {
		dst_ptr := &fa.pixels[dst_y * ATLAS_SIZE + dst_x]
		stbtt.MakeGlyphBitmap(&face.info, dst_ptr, c.int(gw), c.int(gh), ATLAS_SIZE, scale, scale, glyph_idx)
	}
	fa.dirty_gpu = true

	inv := f32(1.0) / f32(ATLAS_SIZE)
	ent := Glyph_Entry{
		u0         = f32(dst_x) * inv,
		v0         = f32(dst_y) * inv,
		u1         = f32(dst_x + gw) * inv,
		v1         = f32(dst_y + gh) * inv,
		xoff       = f32(ix0) / os_f,
		yoff       = f32(iy0) / os_f,
		w          = f32(gw),
		h          = f32(gh),
		advance_px = adv_px,
		has_bitmap = true,
	}
	fa.glyphs[key] = ent
	return ent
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
