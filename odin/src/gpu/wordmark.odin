package pi_odin_gpu

import "core:c"
import "core:math"
import "core:strconv"
import stbtt "vendor:stb/truetype"
import ui "../ui"

// Vector wordmark ("ROAM") rasterized on demand into `Font_Atlas` via `stb_truetype.Rasterize`.
//
// Source & License:
//   Upstream paths: `vendor/pi/apps/roam/plugins/home/intro-blocks.ts` (`ROAM_LETTERS`)
//   Upstream viewBox: `vendor/pi/apps/roam/plugins/home/hero.tsx` (`WORDMARK_VIEW = "0 -579.1 2393.2 591.4"`)
//   Typeface: Marcellus Regular (SIL Open Font License 1.1, Brian J. Bonislawsky),
//   converted to outlines with fontTools and kerned with HarfBuzz in upstream Pi Roam.

WORDMARK_CANONICAL_W_DP :: f32(298.0)
WORDMARK_VIEW_X         :: f32(0.0)
WORDMARK_VIEW_Y         :: f32(-579.1)
WORDMARK_VIEW_W         :: f32(2393.2)
WORDMARK_VIEW_H         :: f32(591.4)

// Safe vertical bounds covering A's apex (-581.5) and O's bottom overshoot (+12.3).
WORDMARK_Y_MIN          :: f32(-582.0)
WORDMARK_Y_MAX          :: f32(13.0)
WORDMARK_SPAN_Y         :: WORDMARK_Y_MAX - WORDMARK_Y_MIN
WORDMARK_VSCALE         :: f32(10.0)

ROAM_WORDMARK_PATHS := [4]string{
	// R
	"M140.6 -155.3Q140.6 -121.5 141.6 -96.3Q142.6 -71.1 144 -52.8Q145.4 -34.6 147.6 -22.2Q149.7 -9.9 152.1 -1.6V0H56.8V-1.6Q59.2 -9.9 61.4 -22.2Q63.6 -34.6 64.9 -52.8Q66.3 -71.1 67.3 -96.1Q68.3 -121.1 68.3 -155.3V-413.9Q68.3 -447.7 67.3 -472.9Q66.3 -498.1 64.9 -516.4Q63.6 -534.6 61.4 -547.2Q59.2 -559.7 56.8 -568V-569.6L73.5 -568Q81 -567.2 90.4 -567Q99.7 -566.8 109.6 -566.8Q125.1 -566.8 151.5 -570.6Q178 -574.4 218.9 -574.4Q257 -574.4 289.4 -564Q321.7 -553.7 345.6 -533.9Q369.4 -514 382.7 -485.2Q396 -456.4 396 -419.9Q396 -391.3 388.7 -366.8Q381.3 -342.4 368 -322.5Q354.7 -302.7 336 -287.4Q317.4 -272.1 294.3 -261.8L433.8 -65.9Q444.1 -51.2 453 -40.5Q462 -29.8 470.1 -22Q478.2 -14.3 485.8 -9.3Q493.3 -4.4 501.3 -1.6V0H386.5Q385.3 -7.5 378.7 -20.1Q372.2 -32.6 363.4 -44.9L222.8 -243.1Q213.7 -242.3 204.6 -241.7Q195.4 -241.1 185.9 -241.1Q174.8 -241.1 163.5 -241.9Q152.1 -242.7 140.6 -244.7ZM140.6 -275.7Q151.3 -273.3 162.5 -272.3Q173.6 -271.3 183.9 -271.3Q213.7 -271.3 238.3 -280.2Q263 -289.2 280.2 -307.4Q297.5 -325.7 307 -352.9Q316.6 -380.1 316.6 -416.7Q316.6 -446.5 309.8 -470.7Q303.1 -494.9 289.8 -511.8Q276.5 -528.7 256.2 -538Q235.9 -547.4 208.9 -547.4Q181.5 -547.4 165.2 -544.6Q149 -541.8 140.6 -538.6Z",
	// O
	"M767 -579.1Q833.3 -579.1 889.6 -557.5Q945.8 -535.8 986.7 -496.7Q1027.6 -457.6 1050.6 -402.8Q1073.7 -348 1073.7 -281.6Q1073.7 -243.9 1064.9 -207.3Q1056.2 -170.8 1039.3 -138.2Q1022.4 -105.7 997.8 -78.1Q973.2 -50.4 941.6 -30.4Q910 -10.3 871.9 1Q833.7 12.3 789.7 12.3Q723.3 12.3 667.1 -8.9Q610.9 -30.2 570 -69.1Q529.1 -108 506 -162.7Q483 -217.3 483 -284Q483 -321.7 491.7 -358.3Q500.5 -394.8 517.4 -427.8Q534.2 -460.8 558.7 -488.4Q583.1 -516 614.7 -536.2Q646.3 -556.5 684.6 -567.8Q722.9 -579.1 767 -579.1ZM789.7 -23.4Q833.7 -23.4 870.3 -39.3Q906.8 -55.2 933.2 -85.4Q959.7 -115.6 974.4 -159.1Q989.1 -202.6 989.1 -257.8Q989.1 -319 975 -371.2Q960.9 -423.4 933 -461.8Q905.2 -500.1 863.7 -521.7Q822.2 -543.4 767 -543.4Q722.9 -543.4 686.4 -527.7Q649.8 -512 623.4 -482.2Q597 -452.4 582.3 -409.1Q567.6 -365.8 567.6 -310.6Q567.6 -249.8 581.5 -197.2Q595.4 -144.6 623.2 -106.1Q651 -67.5 692.7 -45.5Q734.4 -23.4 789.7 -23.4Z",
	// A
	"M1526.9 0V-1.6Q1527.7 -3.6 1528.1 -7.5Q1528.5 -11.5 1528.5 -14.7Q1528.5 -27 1525.1 -41.9Q1521.7 -56.8 1512.2 -79L1464.1 -187.1Q1441.9 -187.9 1404.9 -187.9Q1368 -187.9 1325.1 -187.9Q1293.7 -187.9 1264.5 -187.9Q1235.3 -187.9 1211.9 -187.1L1166.2 -82.2Q1160.3 -67.5 1153.5 -50Q1146.7 -32.6 1146.7 -14.7Q1146.7 -9.5 1147.5 -6.2Q1148.3 -2.8 1149.1 -1.6V0H1068.1V-1.6Q1075.2 -9.1 1086 -28.4Q1096.7 -47.7 1109.4 -76.7L1337 -581.5H1368.8L1584.5 -96.1Q1592 -79 1600.2 -63Q1608.3 -46.9 1615.5 -34.2Q1622.6 -21.4 1628.2 -12.7Q1633.7 -4 1635.7 -1.6V0ZM1269.5 -222Q1292.5 -222 1316.8 -222.2Q1341 -222.4 1364.2 -222.6Q1387.5 -222.8 1408.9 -223Q1430.4 -223.2 1447.8 -223.6L1336.2 -475.9L1226.6 -222Z",
	// M
	"M1626.2 -1.6Q1630.5 -7.9 1636.1 -20.5Q1641.7 -33 1644.8 -52Q1649.2 -79.8 1654.6 -114.6Q1659.9 -149.4 1665.7 -187.5Q1671.5 -225.6 1677.2 -265.5Q1683 -305.5 1688.3 -344.2Q1693.7 -382.9 1698.7 -418.9Q1703.6 -454.8 1707.6 -484.6Q1711.6 -514.4 1714.2 -536.4Q1716.7 -558.5 1717.9 -569.6H1768.4L2018.2 -102.5L2266.1 -569.6H2303.8L2369 -97.7Q2371.7 -75.5 2374.9 -59.6Q2378.1 -43.7 2381.3 -32.4Q2384.5 -21.1 2387.4 -13.7Q2390.4 -6.4 2393.2 -1.6V0H2293.1V-1.6Q2295.1 -6 2296.9 -15.9Q2298.7 -25.8 2298.7 -39.7Q2298.7 -44.9 2298.3 -50.2Q2297.9 -55.6 2297.1 -62L2246.6 -442.5L2012.3 -1.6L1984.9 -4.8L1748.9 -446.5Q1735 -352.3 1724.7 -272.5Q1720.3 -238.3 1715.9 -204.4Q1711.6 -170.4 1708.2 -141Q1704.8 -111.6 1702.8 -89.2Q1700.9 -66.7 1700.9 -56Q1700.9 -42.5 1701.7 -32.2Q1702.4 -21.8 1703.2 -14.7Q1704.4 -6.4 1705.6 0H1626.2Z",
}

Wordmark_Cache :: struct {
	valid:           bool,
	failed_for_w_px: int, // Remember unallocatable width so we never retry every frame
	target_w_px:     int, // Canonical target width in physical px (round(298 * dpi))
	bmp_w:           int,
	bmp_h:           int,
	pad_px:          int,
	u0, v0, u1, v1:  f32,
	baseline_frac:   f32, // Fraction of bmp_h from top to SVG baseline (y = 0)
	rasterize_count: int, // Monotonic counter for tests verifying single rasterization
}

@(private)
svg_skip_ws_comma :: proc(s: string, pos: ^int) {
	for pos^ < len(s) {
		ch := s[pos^]
		if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == ',' {
			pos^ += 1
		} else {
			break
		}
	}
}

@(private)
svg_is_num_start :: proc(s: string, pos: int) -> bool {
	if pos >= len(s) do return false
	ch := s[pos]
	return (ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.'
}

@(private)
svg_read_f32 :: proc(s: string, pos: ^int) -> (val: f32, ok: bool) {
	svg_skip_ws_comma(s, pos)
	start := pos^
	if start >= len(s) do return 0, false
	i := start
	if s[i] == '-' || s[i] == '+' {
		i += 1
	}
	has_digit := false
	for i < len(s) && s[i] >= '0' && s[i] <= '9' {
		has_digit = true
		i += 1
	}
	if i < len(s) && s[i] == '.' {
		i += 1
		for i < len(s) && s[i] >= '0' && s[i] <= '9' {
			has_digit = true
			i += 1
		}
	}
	if !has_digit do return 0, false
	v, parsed := strconv.parse_f32(s[start:i])
	if !parsed do return 0, false
	pos^ = i
	return v, true
}

// Parses an SVG path containing only the absolute commands used by `ROAM_WORDMARK_PATHS`
// (`M`, `L`, `H`, `V`, `Q`, `Z`) into `stb_truetype.vertex` records scaled by `WORDMARK_VSCALE`
// and shifted vertically by `-WORDMARK_Y_MIN`. Returns `false` on any unsupported command or syntax error.
wordmark_parse_svg_path :: proc(path: string, out: ^[dynamic]stbtt.vertex) -> bool {
	to_vx :: #force_inline proc(x: f32) -> stbtt.vertex_type {
		return stbtt.vertex_type(math.round(x * WORDMARK_VSCALE))
	}
	to_vy :: #force_inline proc(y: f32) -> stbtt.vertex_type {
		return stbtt.vertex_type(math.round((y - WORDMARK_Y_MIN) * WORDMARK_VSCALE))
	}

	pos := 0
	cmd: u8 = 0
	cur_x, cur_y: f32 = 0, 0
	start_x, start_y: f32 = 0, 0
	has_start := false

	for {
		svg_skip_ws_comma(path, &pos)
		if pos >= len(path) do break

		ch := path[pos]
		if (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') {
			cmd = ch
			pos += 1
		} else if cmd == 0 {
			return false
		}

		switch cmd {
		case 'M':
			x, ok1 := svg_read_f32(path, &pos)
			y, ok2 := svg_read_f32(path, &pos)
			if !ok1 || !ok2 do return false
			cur_x, cur_y = x, y
			start_x, start_y = x, y
			has_start = true
			append(out, stbtt.vertex{
				x    = to_vx(cur_x),
				y    = to_vy(cur_y),
				type = u8(stbtt.vmove.vmove),
			})
			// Subsequent implicit coordinate pairs after M are treated as L per SVG spec.
			cmd = 'L'

		case 'L':
			x, ok1 := svg_read_f32(path, &pos)
			y, ok2 := svg_read_f32(path, &pos)
			if !ok1 || !ok2 do return false
			cur_x, cur_y = x, y
			append(out, stbtt.vertex{
				x    = to_vx(cur_x),
				y    = to_vy(cur_y),
				type = u8(stbtt.vmove.vline),
			})

		case 'H':
			x, ok1 := svg_read_f32(path, &pos)
			if !ok1 do return false
			cur_x = x
			append(out, stbtt.vertex{
				x    = to_vx(cur_x),
				y    = to_vy(cur_y),
				type = u8(stbtt.vmove.vline),
			})

		case 'V':
			y, ok1 := svg_read_f32(path, &pos)
			if !ok1 do return false
			cur_y = y
			append(out, stbtt.vertex{
				x    = to_vx(cur_x),
				y    = to_vy(cur_y),
				type = u8(stbtt.vmove.vline),
			})

		case 'Q':
			cx, ok1 := svg_read_f32(path, &pos)
			cy, ok2 := svg_read_f32(path, &pos)
			x, ok3 := svg_read_f32(path, &pos)
			y, ok4 := svg_read_f32(path, &pos)
			if !ok1 || !ok2 || !ok3 || !ok4 do return false
			cur_x, cur_y = x, y
			append(out, stbtt.vertex{
				x    = to_vx(cur_x),
				y    = to_vy(cur_y),
				cx   = to_vx(cx),
				cy   = to_vy(cy),
				type = u8(stbtt.vmove.vcurve),
			})

		case 'Z':
			if has_start && (to_vx(cur_x) != to_vx(start_x) || to_vy(cur_y) != to_vy(start_y)) {
				append(out, stbtt.vertex{
					x    = to_vx(start_x),
					y    = to_vy(start_y),
					type = u8(stbtt.vmove.vline),
				})
			}
			cur_x, cur_y = start_x, start_y
			cmd = 0

		case:
			// Unsupported SVG command (must fail loudly in tests rather than silently mis-rendering).
			return false
		}
	}
	return len(out^) > 0
}

// Rasterizes the vector "ROAM" wordmark once per `(canonical_width_dp * dpi)` into `Font_Atlas`.
// Re-generates automatically after atlas reset or DPI change. If it cannot fit in the atlas,
// records `failed_for_w_px` so it neither crashes nor retries on every subsequent frame.
font_atlas_get_wordmark :: proc(fa: ^Font_Atlas, dpi_scale: f32) -> (wm: Wordmark_Cache, ok: bool) {
	if fa == nil || len(fa.pixels) == 0 do return {}, false
	dpi := dpi_scale > 0 ? dpi_scale : 1.0
	target_w_px := max(1, int(math.round(WORDMARK_CANONICAL_W_DP * dpi)))

	if fa.wordmark.valid && fa.wordmark.target_w_px == target_w_px {
		return fa.wordmark, true
	}
	if fa.wordmark.failed_for_w_px == target_w_px {
		return {}, false
	}

	px_per_unit := f32(target_w_px) / WORDMARK_VIEW_W
	pad := 1
	bmp_w := target_w_px + pad * 2
	bmp_h := max(1, int(math.ceil(WORDMARK_SPAN_Y * px_per_unit)) + pad * 2)

	dst_x, dst_y, alloc_ok := font_atlas_alloc_rect(fa, bmp_w, bmp_h)
	if !alloc_ok {
		fa.wordmark.valid = false
		fa.wordmark.failed_for_w_px = target_w_px
		return {}, false
	}

	verts := make([dynamic]stbtt.vertex, 0, 512, context.temp_allocator)
	for p in ROAM_WORDMARK_PATHS {
		if !wordmark_parse_svg_path(p, &verts) {
			fa.wordmark.valid = false
			fa.wordmark.failed_for_w_px = target_w_px
			return {}, false
		}
	}

	need := bmp_w * bmp_h
	if len(fa.os_scratch) < need {
		resize(&fa.os_scratch, need)
	}
	for i in 0 ..< need do fa.os_scratch[i] = 0

	bmp := stbtt._bitmap{
		w      = c.int(bmp_w),
		h      = c.int(bmp_h),
		stride = c.int(bmp_w),
		pixels = raw_data(fa.os_scratch),
	}
	vscale := px_per_unit / WORDMARK_VSCALE
	stbtt.Rasterize(
		&bmp,
		0.35,
		raw_data(verts),
		c.int(len(verts)),
		vscale,
		vscale,
		f32(pad),
		f32(pad),
		0,
		0,
		false, // SVG coordinates are already Y-down
		nil,
	)

	for row in 0 ..< bmp_h {
		src_off := row * bmp_w
		dst_off := (dst_y + row) * ATLAS_SIZE + dst_x
		copy(fa.pixels[dst_off : dst_off + bmp_w], fa.os_scratch[src_off : src_off + bmp_w])
	}
	font_atlas_mark_dirty_rows(fa, dst_y, dst_y + bmp_h)

	inv := f32(1.0) / f32(ATLAS_SIZE)
	fa.wordmark.valid = true
	fa.wordmark.failed_for_w_px = 0
	fa.wordmark.target_w_px = target_w_px
	fa.wordmark.bmp_w = bmp_w
	fa.wordmark.bmp_h = bmp_h
	fa.wordmark.pad_px = pad
	fa.wordmark.u0 = f32(dst_x) * inv
	fa.wordmark.v0 = f32(dst_y) * inv
	fa.wordmark.u1 = f32(dst_x + bmp_w) * inv
	fa.wordmark.v1 = f32(dst_y + bmp_h) * inv
	fa.wordmark.baseline_frac = (f32(pad) + (-WORDMARK_Y_MIN) * px_per_unit) / f32(bmp_h)
	fa.wordmark.rasterize_count += 1
	return fa.wordmark, true
}

// Emits a single textured R8Unorm instance for the vector "ROAM" wordmark, aligning SVG baseline `y = 0`
// with `rect_dp.y1` and spanning `[rect_dp.x0, rect_dp.x1]`.
font_atlas_emit_wordmark_instance :: proc(
	fa: ^Font_Atlas,
	out: ^[dynamic]R_Instance,
	rect_dp: ui.Rect,
	color: ui.Color,
	dpi_scale: f32,
) {
	if color.a <= 0.001 || ui.rect_is_empty(rect_dp) do return
	dpi := dpi_scale > 0 ? dpi_scale : 1.0
	wm, ok := font_atlas_get_wordmark(fa, dpi)
	if !ok || wm.bmp_w <= 0 || wm.bmp_h <= 0 || wm.target_w_px <= 0 do return

	draw_w_px := (rect_dp.x1 - rect_dp.x0) * dpi
	scale := draw_w_px / f32(wm.target_w_px)
	quad_w_px := f32(wm.bmp_w) * scale
	quad_h_px := f32(wm.bmp_h) * scale
	gx0 := math.round(rect_dp.x0 * dpi - f32(wm.pad_px) * scale)
	baseline_y_px := math.round(rect_dp.y1 * dpi)
	gy0 := math.round(baseline_y_px - quad_h_px * wm.baseline_frac)
	gx1 := gx0 + quad_w_px
	gy1 := gy0 + quad_h_px

	append(out, R_Instance{
		dst_rect      = {gx0, gy0, gx1, gy1},
		uv_rect       = {wm.u0, wm.v0, wm.u1, wm.v1},
		color_tl      = color,
		color_bl      = color,
		color_tr      = color,
		color_br      = color,
		box_center    = {(gx0 + gx1) * 0.5, (gy0 + gy1) * 0.5},
		box_half_size = {quad_w_px * 0.5, quad_h_px * 0.5},
		corner_radii  = {0, 0, 0, 0},
		params        = {0, 0, 0, 1.0}, // tex_mode = 1.0 (R8Unorm atlas coverage)
	})
}
