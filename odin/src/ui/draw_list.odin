package pi_odin_ui

import "core:math"
import "core:strings"

// Platform-independent Draw Command List uniting `R_Instance` (rounded-rect SDF, 4-corner color,
// 1px inset border, 4-strip `erf()` Gaussian drop shadows, rotated 1.5px Lucide vector strokes,
// and textured high-DPI text glyphs) with `R_Backdrop_Part` 3-step shadow-free frosted glass.

Vec2 :: [2]f32

Rect :: struct {
	x0: f32,
	y0: f32,
	x1: f32,
	y1: f32,
}

rect_xywh :: #force_inline proc(x, y, w, h: f32) -> Rect {
	return Rect{x0 = x, y0 = y, x1 = x + w, y1 = y + h}
}

rect_w :: #force_inline proc(r: Rect) -> f32 { return max(0.0, r.x1 - r.x0) }
rect_h :: #force_inline proc(r: Rect) -> f32 { return max(0.0, r.y1 - r.y0) }

rect_contains :: #force_inline proc(r: Rect, p: Vec2) -> bool {
	return p.x >= r.x0 && p.x <= r.x1 && p.y >= r.y0 && p.y <= r.y1
}

rect_intersect :: proc(a, b: Rect) -> Rect {
	x0 := max(a.x0, b.x0)
	y0 := max(a.y0, b.y0)
	x1 := min(a.x1, b.x1)
	y1 := min(a.y1, b.y1)
	if x1 < x0 do x1 = x0
	if y1 < y0 do y1 = y0
	return Rect{x0, y0, x1, y1}
}

rect_is_empty :: #force_inline proc(r: Rect) -> bool {
	return r.x1 <= r.x0 || r.y1 <= r.y0
}

// Per-edge expansion: `{left, top, right, bottom}` in logical dp.
// Used for ergonomic hit targets (`UI_Style.hit_overflow`) and clip forgiveness (`UI_Style.clip_overflow`).
rect_expand_edges :: #force_inline proc(r: Rect, e: [4]f32) -> Rect {
	return Rect{r.x0 - e[0], r.y0 - e[1], r.x1 + e[2], r.y1 + e[3]}
}

// Explicit sentinel for "no clip passed" so an empty intersection rect NEVER falls back to full viewport!
NO_CLIP :: Rect{-1e9, -1e9, 1e9, 1e9}

resolve_draw_clip :: #force_inline proc(dl: ^Draw_List, clip: Rect) -> (resolved: Rect, visible: bool) {
	if clip == NO_CLIP {
		return dl_full_clip(dl), true
	}
	if rect_is_empty(clip) {
		return {}, false
	}
	return clip, true
}

Text_Measure_Proc :: #type proc(user_data: rawptr, text: string, font_size_dp: f32, is_mono: bool, is_bold: bool) -> f32

// 3-step shadow-free backdrop blur split contract (`docs/design-system.md` §3.2)
R_Backdrop_Part :: enum u8 {
	Both    = 0,
	Capture = 1,
	Draw    = 2,
}

Draw_Cmd_Kind :: enum u8 {
	Quad,
	Text,
	Backdrop_Blur,
	Wordmark,
}

Quad_Cmd :: struct {
	rect:             Rect,     // Logical CSS dp of the shape itself (before shadow pad)
	colors:           [4]Color, // TL, BL, TR, BR straight RGBA
	radii:            [4]f32,   // TL, TR, BR, BL in CSS dp
	border_thickness: f32,      // 0 = fill/shadow; >0 = inset SDF border in physical px (or dp*scale)
	border_in_dp:     bool,     // true = scale border_thickness by dpi_scale (vector strokes); false = exact physical px (1px borders)
	softness_dp:      f32,      // 0 = crisp SDF AA; >0 = Gaussian shadow blur diameter in CSS dp
	rotation_rad:     f32,      // Rotation around rect center (used for Lucide vector strokes & 120ms rotating chevron)
	is_arc:           bool,     // true = analytical circular arc/ring SDF (`tex_mode = 2.0`)
	arc_start_rad:    f32,      // Start angle in radians (0 = top 12-o'clock, clockwise)
	arc_sweep_rad:    f32,      // Sweep angle in radians [0..2*PI]
	arc_thickness_dp: f32,      // Ring stroke thickness in CSS dp
	clip_rect:        Rect,     // CSS dp scissor clip
}

Text_Cmd :: struct {
	x:            f32,
	y:            f32, // Top of line box in CSS dp
	text_offset:  u32,
	text_len:     u32,
	font_size_dp: f32,
	color:        Color,
	is_mono:      bool,
	is_bold:      bool,
	is_italic:    bool,
	clip_rect:    Rect,
}

Backdrop_Blur_Cmd :: struct {
	part:          R_Backdrop_Part, // .Capture (before scrim/shadow) or .Draw (after scrim/shadow)
	rect:          Rect,            // CSS dp bounds
	radii:         [4]f32,          // TL, TR, BR, BL in CSS dp
	sigma_dp:      f32,             // Standard deviation in CSS dp (8.0dp in Glass-Odin v1.0)
	opacity:       f32,             // Synchronized with 100ms popup reveal opacity
	backdrop_lift: f32,             // 0.4 for Light theme, 0.0 for Dark theme
}

Wordmark_Cmd :: struct {
	rect:      Rect,  // Logical CSS dp: width is wordmark span, y1 is SVG baseline (y = 0)
	color:     Color,
	clip_rect: Rect,
}

Draw_Cmd :: struct {
	kind:     Draw_Cmd_Kind,
	quad:     Quad_Cmd,
	text:     Text_Cmd,
	backdrop: Backdrop_Blur_Cmd,
	wordmark: Wordmark_Cmd,
}

Draw_List :: struct {
	width_dp:    f32,
	height_dp:   f32,
	dpi_scale:   f32,
	clear_color: Color, // Straight RGBA (renderer converts to premultiplied clear)
	cmds:        [dynamic]Draw_Cmd,
	text_arena:  [dynamic]u8,
}

draw_list_destroy :: proc(dl: ^Draw_List) {
	delete(dl.cmds)
	delete(dl.text_arena)
}

draw_list_reset :: proc(dl: ^Draw_List, w_dp, h_dp, dpi_scale: f32, clear_color: Color) {
	dl.width_dp = w_dp
	dl.height_dp = h_dp
	dl.dpi_scale = dpi_scale > 0 ? dpi_scale : 1.0
	dl.clear_color = clear_color
	clear(&dl.cmds)
	clear(&dl.text_arena)
}

draw_list_text_slice :: proc(dl: ^Draw_List, cmd: Text_Cmd) -> string {
	start := int(cmd.text_offset)
	end := start + int(cmd.text_len)
	if start < 0 || end > len(dl.text_arena) || end < start {
		return ""
	}
	return string(dl.text_arena[start:end])
}

dl_full_clip :: #force_inline proc(dl: ^Draw_List) -> Rect {
	return Rect{0, 0, dl.width_dp, dl.height_dp}
}

dl_push_rect :: proc(dl: ^Draw_List, rect: Rect, color: Color, radius: f32 = 0, clip := NO_CLIP) {
	dl_push_rect_radii(dl, rect, color, {radius, radius, radius, radius}, clip)
}

dl_push_rect_radii :: proc(dl: ^Draw_List, rect: Rect, color: Color, radii: [4]f32, clip := NO_CLIP) {
	if color.a <= 0.0001 || rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect      = rect,
			colors    = {color, color, color, color},
			radii     = radii,
			clip_rect = c,
		},
	})
}

// Pushes a crisp physical `1px` (or `thickness_px`) inset SDF rounded-rect border (`ui_uber.wgsl`).
dl_push_border :: proc(dl: ^Draw_List, rect: Rect, color: Color, radius: f32 = 0, thickness_px: f32 = 1.0, clip := NO_CLIP) {
	dl_push_border_radii(dl, rect, color, {radius, radius, radius, radius}, thickness_px, false, clip)
}

dl_push_border_radii :: proc(dl: ^Draw_List, rect: Rect, color: Color, radii: [4]f32, thickness: f32 = 1.0, in_dp: bool = false, clip := NO_CLIP) {
	if color.a <= 0.0001 || rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect             = rect,
			colors           = {color, color, color, color},
			radii            = radii,
			border_thickness = max(thickness, 0.5),
			border_in_dp     = in_dp,
			clip_rect        = c,
		},
	})
}

// Pushes a 4-corner gradient inset SDF rounded-rect border (TL, BL, TR, BR).
dl_push_border_gradient_radii :: proc(dl: ^Draw_List, rect: Rect, colors: [4]Color, radii: [4]f32, thickness: f32 = 1.25, in_dp: bool = false, clip := NO_CLIP) {
	if rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect             = rect,
			colors           = colors,
			radii            = radii,
			border_thickness = max(thickness, 0.5),
			border_in_dp     = in_dp,
			clip_rect        = c,
		},
	})
}

// Pushes an analytic 4-strip `erf()` Gaussian drop shadow (`ui_uber.wgsl`).
dl_push_shadow :: proc(dl: ^Draw_List, rect: Rect, offset_x_dp, offset_y_dp, blur_dp: f32, color: Color, radii: [4]f32, clip := NO_CLIP) {
	if color.a <= 0.0001 || blur_dp <= 0.01 || rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	shifted := Rect{rect.x0 + offset_x_dp, rect.y0 + offset_y_dp, rect.x1 + offset_x_dp, rect.y1 + offset_y_dp}
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect        = shifted,
			colors      = {color, color, color, color},
			radii       = radii,
			softness_dp = blur_dp,
			clip_rect   = c,
		},
	})
}

// Pushes a rounded-cap `1.5px` vector stroke segment from `p0` to `p1` using rotated SDF capsule.
dl_push_stroke_segment :: proc(dl: ^Draw_List, p0, p1: Vec2, thickness_dp: f32, color: Color, clip := NO_CLIP) {
	if color.a <= 0.0001 || thickness_dp <= 0.01 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	dx := p1.x - p0.x
	dy := p1.y - p0.y
	seg_len := math.sqrt_f32(dx * dx + dy * dy)
	r := thickness_dp * 0.5
	mx := (p0.x + p1.x) * 0.5
	my := (p0.y + p1.y) * 0.5
	hw := seg_len * 0.5 + r
	hh := r
	angle := seg_len > 0.0001 ? math.atan2_f32(dy, dx) : 0.0
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect         = Rect{mx - hw, my - hh, mx + hw, my + hh},
			colors       = {color, color, color, color},
			radii        = {r, r, r, r},
			rotation_rad = angle,
			clip_rect    = c,
		},
	})
}

// Pushes a crisp vector circle ring (e.g., Search magnifying lens, Sun core, Settings ring).
dl_push_circle_stroke :: proc(dl: ^Draw_List, center: Vec2, radius_dp, thickness_dp: f32, color: Color, clip := NO_CLIP) {
	if color.a <= 0.0001 || radius_dp <= 0.1 do return
	outer_r := radius_dp + thickness_dp * 0.5
	r := Rect{center.x - outer_r, center.y - outer_r, center.x + outer_r, center.y + outer_r}
	dl_push_border_radii(dl, r, color, {outer_r, outer_r, outer_r, outer_r}, thickness_dp, true, clip)
}

// Pushes a razor-sharp GPU-evaluated circular arc / progress ring (`tex_mode = 2.0`).
// `start_rad = 0` starts at 12-o'clock and sweeps clockwise by `sweep_rad` in `[0, 2*PI]`.
dl_push_arc_ring :: proc(
	dl: ^Draw_List,
	center: Vec2,
	radius_dp: f32,
	thickness_dp: f32,
	start_rad: f32,
	sweep_rad: f32,
	color: Color,
	clip := NO_CLIP,
) {
	if color.a <= 0.0001 || radius_dp <= 0.5 || thickness_dp <= 0.1 || sweep_rad <= 0.001 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	outer_r := radius_dp + thickness_dp * 0.5 + 1.0
	r := Rect{center.x - outer_r, center.y - outer_r, center.x + outer_r, center.y + outer_r}
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect             = r,
			colors           = {color, color, color, color},
			is_arc           = true,
			arc_start_rad    = start_rad,
			arc_sweep_rad    = clamp(sweep_rad, 0.0, f32(2.0 * math.PI)),
			arc_thickness_dp = thickness_dp,
			clip_rect        = c,
		},
	})
}

// Pushes a 2-color vertical gradient rectangle (useful for specular highlights, banners, glass polish).
dl_push_rect_gradient_v :: proc(dl: ^Draw_List, rect: Rect, top_color, bot_color: Color, radii: [4]f32, clip := NO_CLIP) {
	if (top_color.a <= 0.0001 && bot_color.a <= 0.0001) || rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect      = rect,
			colors    = {top_color, bot_color, top_color, bot_color},
			radii     = radii,
			clip_rect = c,
		},
	})
}

// Pushes a 2-color horizontal gradient rectangle (used for soft-fading L3 glass top edge sheen).
dl_push_rect_gradient_h :: proc(dl: ^Draw_List, rect: Rect, left_color, right_color: Color, radii: [4]f32 = {}, clip := NO_CLIP) {
	if (left_color.a <= 0.0001 && right_color.a <= 0.0001) || rect_w(rect) <= 0 || rect_h(rect) <= 0 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind = .Quad,
		quad = Quad_Cmd{
			rect      = rect,
			colors    = {left_color, left_color, right_color, right_color},
			radii     = radii,
			clip_rect = c,
		},
	})
}

dl_push_backdrop_capture :: proc(dl: ^Draw_List, rect: Rect, sigma_dp: f32 = 8.0) {
	if rect_w(rect) <= 0 || rect_h(rect) <= 0 || sigma_dp <= 0 do return
	append(&dl.cmds, Draw_Cmd{
		kind     = .Backdrop_Blur,
		backdrop = Backdrop_Blur_Cmd{part = .Capture, rect = rect, sigma_dp = sigma_dp, opacity = 1.0},
	})
}

dl_push_backdrop_draw :: proc(dl: ^Draw_List, rect: Rect, radii: [4]f32, sigma_dp, opacity, backdrop_lift: f32) {
	if opacity <= 0.0001 || rect_w(rect) <= 0 || rect_h(rect) <= 0 || sigma_dp <= 0 do return
	append(&dl.cmds, Draw_Cmd{
		kind     = .Backdrop_Blur,
		backdrop = Backdrop_Blur_Cmd{
			part          = .Draw,
			rect          = rect,
			radii         = radii,
			sigma_dp      = sigma_dp,
			opacity       = clamp(opacity, 0.0, 1.0),
			backdrop_lift = backdrop_lift,
		},
	})
}

dl_push_wordmark :: proc(dl: ^Draw_List, rect: Rect, color: Color, clip := NO_CLIP) {
	if color.a <= 0.0001 || rect_is_empty(rect) do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	append(&dl.cmds, Draw_Cmd{
		kind     = .Wordmark,
		wordmark = Wordmark_Cmd{rect = rect, color = color, clip_rect = c},
	})
}

dl_push_text :: proc(dl: ^Draw_List, x, y: f32, text: string, font_size_dp: f32, color: Color, is_mono: bool = false, clip := NO_CLIP, is_bold: bool = false, is_italic: bool = false) {
	if len(text) == 0 || color.a <= 0.0001 do return
	c, ok := resolve_draw_clip(dl, clip)
	if !ok do return
	off := u32(len(dl.text_arena))
	append(&dl.text_arena, ..(transmute([]u8)text))
	append(&dl.cmds, Draw_Cmd{
		kind = .Text,
		text = Text_Cmd{
			x            = x,
			y            = y,
			text_offset  = off,
			text_len     = u32(len(text)),
			font_size_dp = font_size_dp,
			color        = color,
			is_mono      = is_mono,
			is_bold      = is_bold,
			is_italic    = is_italic,
			clip_rect    = c,
		},
	})
}

// Deterministic fallback UTF-8 text width estimation used in headless tests without system fonts.
fallback_measure_text :: proc(text: string, font_size_dp: f32, is_mono: bool, is_bold: bool = false) -> f32 {
	w: f32 = 0
	bold_scale: f32 = is_bold && !is_mono ? 1.04 : 1.0
	for r in text {
		if r == '\t' {
			w += font_size_dp * 2.4
		} else if r >= 0x2E80 {
			w += font_size_dp * 1.02
		} else if is_mono {
			w += font_size_dp * 0.60
		} else if r == ' ' || r == 'i' || r == 'l' || r == 'I' || r == '.' || r == ',' || r == ':' {
			w += font_size_dp * 0.34 * bold_scale
		} else if r >= 'A' && r <= 'Z' {
			w += font_size_dp * 0.66 * bold_scale
		} else {
			w += font_size_dp * 0.54 * bold_scale
		}
	}
	return w
}

ellipsize_text :: proc(
	text: string,
	max_width_dp: f32,
	font_size_dp: f32,
	is_mono: bool,
	measure_fn: Text_Measure_Proc,
	measure_ud: rawptr,
	is_bold: bool = false,
	allocator := context.temp_allocator,
) -> string {
	measure := proc(s: string, sz: f32, mono: bool, bold: bool, fn: Text_Measure_Proc, ud: rawptr) -> f32 {
		if fn != nil do return fn(ud, s, sz, mono, bold)
		return fallback_measure_text(s, sz, mono, bold)
	}
	if max_width_dp <= 0 || measure(text, font_size_dp, is_mono, is_bold, measure_fn, measure_ud) <= max_width_dp + 0.5 {
		return text
	}
	ellipsis := "…"
	ew := measure(ellipsis, font_size_dp, is_mono, is_bold, measure_fn, measure_ud)
	avail := max(0.0, max_width_dp - ew)

	last_ok := 0
	for _, byte_idx in text {
		if byte_idx == 0 do continue
		if measure(text[:byte_idx], font_size_dp, is_mono, is_bold, measure_fn, measure_ud) <= avail {
			last_ok = byte_idx
		} else {
			break
		}
	}
	if last_ok <= 0 {
		return ellipsis
	}
	return strings.concatenate({text[:last_ok], ellipsis}, allocator)
}
