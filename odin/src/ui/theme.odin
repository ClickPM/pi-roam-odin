package pi_odin_ui

import "core:encoding/json"
import "core:math"
import "core:strings"

// Glass-Odin Design System v1.0 Theme & OKLab + WCAG 2.1 Color Synthesizer.
// Embeds `docs/design-tokens.json` (43 palettes + semantic tokens) as single source of truth.

DESIGN_TOKENS_JSON :: #load("../../../docs/design-tokens.json", string)

Color :: [4]f32 // Straight sRGB RGBA in [0, 1]

OKLab :: struct {
	l: f32,
	a: f32,
	b: f32,
}

DARK_LIGHT_LUMINANCE_SPLIT :: f32(0.21)
BACKDROP_LIFT_LIGHT        :: f32(0.40)
BACKDROP_LIFT_DARK         :: f32(0.00)

// 5 Global Cross-Theme Functional Defaults (`docs/design-system.md` §2.1)
COLOR_DANGER               :: Color{0.8600, 0.1500, 0.1800, 1.0} // #db262e
COLOR_OUTLINE              :: Color{0.1843, 0.4353, 0.9216, 1.0} // #2f6feb
COLOR_HIGHLIGHT            :: Color{1.0000, 0.8392, 0.0392, 0.45} // rgba(255,214,10,0.45)
COLOR_SELECTION_BG         :: Color{0.1059, 0.2471, 0.6353, 1.0} // #1b3fa2
COLOR_SELECTION_FG         :: Color{1.0000, 1.0000, 1.0000, 1.0} // #ffffff

// Subagent working-mark dot colors (`ChatDock.dc.html`, `docs/design-system.md` §7.3)
COLOR_PI_DOT_SKY           :: Color{0.3020, 0.5922, 0.7490, 1.0} // #4d97bf
COLOR_PI_DOT_CORAL         :: Color{0.9333, 0.5608, 0.5294, 1.0} // #ee8f87
COLOR_PI_DOT_GOLD          :: Color{0.9569, 0.7490, 0.3098, 1.0} // #f4bf4f

Theme :: struct {
	id:                            string,
	name:                          string,
	is_dark:                       bool,
	backdrop_lift:                 f32,
	background_opacity:            f32,

	// 19 Core UI Semantic Tokens
	background:                    Color,
	foreground:                    Color,
	background_color:              Color,
	surface_color:                 Color,
	surface_hover_color:           Color,
	divider_color:                 Color,
	text_color:                    Color,
	text_muted_color:              Color,
	overlay_tint_color:            Color,
	accent_color:                  Color,
	scrollbar_bar_color:           Color,
	scrollbar_active_color:        Color,
	tooltip_background_color:      Color,
	tooltip_border_color:          Color,
	tooltip_text_color:            Color,
	tooltip_alt_text_color:        Color,
	cursor:                        Color,
	cursor_text:                   Color,
	terminal_selection_background: Color,

	// 5 Global Functional Defaults
	danger_color:                  Color,
	outline_color:                 Color,
	highlight_color:               Color,
	selection_background:          Color,
	selection_foreground:          Color,

	// Derived convenience tokens
	on_accent_color:               Color,
	hairline_color:                Color,
	line_number_color:             Color,
	l1_muted_color:                Color,
	l1_dim_color:                  Color,
	status_green:                  Color,
	status_yellow:                 Color,
	status_red:                    Color,

	ansi: [16]Color,
}

Theme_Catalog :: struct {
	palettes: [dynamic]Theme,
}

// ============================================================================
// Color Math: sRGB <-> Linear <-> OKLab & WCAG 2.1 Contrast
// ============================================================================

color_rgba :: #force_inline proc(r, g, b, a: f32) -> Color {
	return Color{r, g, b, a}
}

color_with_alpha :: #force_inline proc(c: Color, a: f32) -> Color {
	return Color{c.r, c.g, c.b, clamp(a, 0.0, 1.0)}
}

color_lerp :: #force_inline proc(a, b: Color, t: f32) -> Color {
	u := clamp(t, 0.0, 1.0)
	return Color{
		a.r + (b.r - a.r) * u,
		a.g + (b.g - a.g) * u,
		a.b + (b.b - a.b) * u,
		a.a + (b.a - a.a) * u,
	}
}

color_hex :: proc(rgb: u32, a: f32 = 1.0) -> Color {
	return Color{
		f32((rgb >> 16) & 0xFF) / 255.0,
		f32((rgb >> 8) & 0xFF) / 255.0,
		f32(rgb & 0xFF) / 255.0,
		a,
	}
}

// Design-system luminance formula (`0.2126 * R^2.2 + 0.7152 * G^2.2 + 0.0722 * B^2.2`).
design_luminance :: proc(c: Color) -> f32 {
	r := math.pow_f32(clamp(c.r, 0.0, 1.0), 2.2)
	g := math.pow_f32(clamp(c.g, 0.0, 1.0), 2.2)
	b := math.pow_f32(clamp(c.b, 0.0, 1.0), 2.2)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

srgb_to_linear :: #force_inline proc(x: f32) -> f32 {
	c := clamp(x, 0.0, 1.0)
	if c <= 0.04045 {
		return c / 12.92
	}
	return math.pow_f32((c + 0.055) / 1.055, 2.4)
}

linear_to_srgb :: #force_inline proc(x: f32) -> f32 {
	c := clamp(x, 0.0, 1.0)
	if c <= 0.0031308 {
		return 12.92 * c
	}
	return 1.055 * math.pow_f32(c, 1.0 / 2.4) - 0.055
}

wcag_relative_luminance :: proc(c: Color) -> f32 {
	r := srgb_to_linear(c.r)
	g := srgb_to_linear(c.g)
	b := srgb_to_linear(c.b)
	return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

wcag_contrast_ratio :: proc(a, b: Color) -> f32 {
	la := wcag_relative_luminance(a)
	lb := wcag_relative_luminance(b)
	hi := max(la, lb)
	lo := min(la, lb)
	return (hi + 0.05) / (lo + 0.05)
}

srgb_to_oklab :: proc(c: Color) -> OKLab {
	r := srgb_to_linear(c.r)
	g := srgb_to_linear(c.g)
	b := srgb_to_linear(c.b)

	l := 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
	m := 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
	s := 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b

	l_ := math.cbrt_f32(max(l, 0.0))
	m_ := math.cbrt_f32(max(m, 0.0))
	s_ := math.cbrt_f32(max(s, 0.0))

	return OKLab{
		l = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
		a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
		b = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
	}
}

oklab_to_srgb :: proc(lab: OKLab, alpha: f32 = 1.0) -> Color {
	l_ := lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b
	m_ := lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b
	s_ := lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b

	l := l_ * l_ * l_
	m := m_ * m_ * m_
	s := s_ * s_ * s_

	r := +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
	g := -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
	b := -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s

	return Color{
		linear_to_srgb(r),
		linear_to_srgb(g),
		linear_to_srgb(b),
		alpha,
	}
}

// Shifts lightness in OKLab with chroma damping `max(0.72, 1.0 - 0.32 * abs(L_new - 0.5))`.
oklab_shift_lightness :: proc(c: Color, target_l: f32) -> Color {
	lab := srgb_to_oklab(c)
	l_new := clamp(target_l, 0.0, 1.0)
	damp := max(f32(0.72), 1.0 - 0.32 * abs(l_new - 0.5))
	return oklab_to_srgb(OKLab{l = l_new, a = lab.a * damp, b = lab.b * damp}, c.a)
}

// Binary search along OKLab L axis to hit target WCAG contrast ratio against `bg`.
solve_oklab_contrast :: proc(base, bg: Color, target_ratio: f32, lighter: bool) -> Color {
	lab := srgb_to_oklab(base)
	lo: f32 = lighter ? lab.l : 0.0
	hi: f32 = lighter ? 1.0 : lab.l

	best := oklab_shift_lightness(base, lighter ? 1.0 : 0.0)
	if wcag_contrast_ratio(best, bg) < target_ratio {
		return best
	}

	for _ in 0 ..< 24 {
		mid := (lo + hi) * 0.5
		cand := oklab_shift_lightness(base, mid)
		ratio := wcag_contrast_ratio(cand, bg)
		if ratio >= target_ratio {
			best = cand
			if lighter {
				hi = mid
			} else {
				lo = mid
			}
		} else {
			if lighter {
				lo = mid
			} else {
				hi = mid
			}
		}
	}
	return best
}

// Synthesizes a full WCAG-compliant Glass-Odin Theme from any (bg, fg, accent) triple.
derive_theme_from_base :: proc(id, name: string, bg, fg, accent: Color) -> Theme {
	y_bg := design_luminance(bg)
	is_dark := y_bg < DARK_LIGHT_LUMINANCE_SPLIT
	bg_lab := srgb_to_oklab(bg)

	surface := oklab_shift_lightness(bg, clamp(bg_lab.l - 0.018, 0.0, 1.0))
	surf_lab := srgb_to_oklab(surface)
	hover_delta: f32 = is_dark ? 0.070 : -0.035
	surface_hover := oklab_shift_lightness(surface, clamp(surf_lab.l + hover_delta, 0.0, 1.0))
	if wcag_contrast_ratio(surface_hover, surface) < 1.08 {
		surface_hover = solve_oklab_contrast(surface, surface, 1.08, is_dark)
	}

	tooltip_delta: f32 = is_dark ? 0.030 : -0.030
	tooltip_bg := oklab_shift_lightness(bg, clamp(bg_lab.l + tooltip_delta, 0.0, 1.0))

	divider_target: f32 = is_dark ? 1.70 : 1.30
	divider := solve_oklab_contrast(bg, bg, divider_target, is_dark)
	div_lab := srgb_to_oklab(divider)
	tooltip_border := oklab_shift_lightness(divider, clamp(div_lab.l + (is_dark ? 0.018 : -0.018), 0.0, 1.0))

	scrollbar_bar := divider
	scrollbar_active := solve_oklab_contrast(bg, bg, 2.10, is_dark)
	text_muted := solve_oklab_contrast(fg, bg, 4.50, is_dark)

	t := Theme{
		id                            = id,
		name                          = name,
		is_dark                       = is_dark,
		background_opacity            = 0.50,
		background                    = bg,
		foreground                    = fg,
		background_color              = Color{0, 0, 0, 0},
		surface_color                 = surface,
		surface_hover_color           = surface_hover,
		divider_color                 = divider,
		text_color                    = fg,
		text_muted_color              = text_muted,
		overlay_tint_color            = is_dark ? Color{1, 1, 1, 1} : Color{0, 0, 0, 1},
		accent_color                  = accent,
		scrollbar_bar_color           = scrollbar_bar,
		scrollbar_active_color        = scrollbar_active,
		tooltip_background_color      = tooltip_bg,
		tooltip_border_color          = tooltip_border,
		tooltip_text_color            = fg,
		tooltip_alt_text_color        = text_muted,
		cursor                        = accent,
		cursor_text                   = bg,
		terminal_selection_background = is_dark ? color_hex(0x3a588c) : color_hex(0xb6d5fb),
	}
	finalize_theme_derived(&t)
	return t
}

finalize_theme_derived :: proc(t: ^Theme) {
	t.danger_color = COLOR_DANGER
	t.outline_color = COLOR_OUTLINE
	t.highlight_color = COLOR_HIGHLIGHT
	t.selection_background = COLOR_SELECTION_BG
	t.selection_foreground = COLOR_SELECTION_FG
	if t.background_opacity <= 0 {
		t.background_opacity = 0.50
	}

	y_surf := design_luminance(t.surface_color)
	t.backdrop_lift = y_surf >= DARK_LIGHT_LUMINANCE_SPLIT ? BACKDROP_LIFT_LIGHT : BACKDROP_LIFT_DARK

	// High-contrast label color on accent pill/button.
	dark_on_accent := Color{0.027, 0.071, 0.122, 1.0}
	light_on_accent := Color{1.0, 1.0, 1.0, 1.0}
	if wcag_contrast_ratio(light_on_accent, t.accent_color) >= wcag_contrast_ratio(dark_on_accent, t.accent_color) {
		t.on_accent_color = light_on_accent
	} else {
		t.on_accent_color = dark_on_accent
	}

	// Guarantee WCAG AA (>= 4.55:1) for `text_muted_color` against both L2 `background` and L3 `surface_color`
	// across all 43 palettes; align Merino Dark muted tone with prototype (`#9098a1`, ~5.5:1).
	min_muted_ratio: f32 = t.id == "merino_dark" ? 5.40 : 4.60
	if wcag_contrast_ratio(t.text_muted_color, t.background) < min_muted_ratio {
		t.text_muted_color = solve_oklab_contrast(t.text_muted_color, t.background, min_muted_ratio, t.is_dark)
	}
	if wcag_contrast_ratio(t.text_muted_color, t.surface_color) < 4.55 {
		t.text_muted_color = solve_oklab_contrast(t.text_muted_color, t.surface_color, 4.55, t.is_dark)
	}
	// Dedicated solid non-body line number color (meets >= 3.3:1 without alpha stacking).
	t.line_number_color = solve_oklab_contrast(t.text_muted_color, t.background, 3.35, t.is_dark)

	// L1 translucent surface text colors (`docs/design-system.md` §7.3).
	// Core four palettes use exact verified values; other palettes solve along OKLab lightness
	// against `background` (falling back to `text_color` if the target ratio is unreachable).
	switch t.id {
	case "default_dark":
		t.l1_muted_color = color_hex(0xdcdce4)
		t.l1_dim_color = color_hex(0xc0c2cc)
	case "default_light":
		t.l1_muted_color = color_hex(0x3d4149)
		t.l1_dim_color = color_hex(0x4b4f57)
	case "merino_dark":
		t.l1_muted_color = color_hex(0xe0e7ee)
		t.l1_dim_color = color_hex(0xc2c9d1)
	case "merino_light":
		t.l1_muted_color = color_hex(0x3b3f45)
		t.l1_dim_color = color_hex(0x474b51)
	case:
		solve_l1 :: proc(base, bg, text_col: Color, target: f32, lighter: bool) -> Color {
			if wcag_contrast_ratio(text_col, bg) < target {
				return text_col
			}
			if wcag_contrast_ratio(base, bg) >= target {
				return base
			}
			cand := solve_oklab_contrast(base, bg, target, lighter)
			if wcag_contrast_ratio(cand, bg) < target - 0.05 {
				return text_col
			}
			return cand
		}
		t.l1_muted_color = solve_l1(t.text_muted_color, t.background, t.text_color, t.is_dark ? 13.0 : 9.8, t.is_dark)
		t.l1_dim_color = solve_l1(t.text_muted_color, t.background, t.text_color, t.is_dark ? 10.0 : 7.8, t.is_dark)
	}

	if t.is_dark {
		t.hairline_color = Color{1, 1, 1, 0.08}
		t.status_green = color_hex(0x3fb950)
		t.status_yellow = color_hex(0xd9a53a)
		t.status_red = color_hex(0xff7b72)
	} else {
		t.hairline_color = Color{0, 0, 0, 0.08}
		t.status_green = color_hex(0x1a7f37)
		t.status_yellow = color_hex(0x8a5200)
		t.status_red = color_hex(0xcf222e)
	}
}

// Hardcoded fallback matching `Default Dark` / `Default Light` in `docs/design-system.md` §2.1.
make_default_dark_theme :: proc() -> Theme {
	t := Theme{
		id                            = "default_dark",
		name                          = "Default Dark",
		is_dark                       = true,
		background_opacity            = 0.50,
		background                    = color_hex(0x14171e),
		foreground                    = color_hex(0xd8dee9),
		background_color              = Color{0, 0, 0, 0},
		surface_color                 = color_hex(0x262626),
		surface_hover_color           = color_hex(0x333333),
		divider_color                 = color_hex(0x404040),
		text_color                    = color_hex(0xffffff),
		text_muted_color              = color_hex(0xd1d1db),
		overlay_tint_color            = color_hex(0xffffff),
		accent_color                  = color_hex(0x5b9cff),
		scrollbar_bar_color           = color_hex(0x474747),
		scrollbar_active_color        = color_hex(0xa3a3a3),
		tooltip_background_color      = color_hex(0x2b2b2b),
		tooltip_border_color          = color_hex(0x454545),
		tooltip_text_color            = color_hex(0xd0d0d0),
		tooltip_alt_text_color        = color_hex(0x8a8a8a),
		cursor                        = color_hex(0x5b9cff),
		cursor_text                   = color_hex(0x14171e),
		terminal_selection_background = color_hex(0x3a588c),
	}
	finalize_theme_derived(&t)
	return t
}

make_default_light_theme :: proc() -> Theme {
	t := Theme{
		id                            = "default_light",
		name                          = "Default Light",
		is_dark                       = false,
		background_opacity            = 0.50,
		background                    = color_hex(0xfafafa),
		foreground                    = color_hex(0x1f2328),
		background_color              = Color{0, 0, 0, 0},
		surface_color                 = color_hex(0xe6e6e9),
		surface_hover_color           = color_hex(0xd7d7dc),
		divider_color                 = Color{0, 0, 0, 0.20},
		text_color                    = color_hex(0x111318),
		text_muted_color              = color_hex(0x464a52),
		overlay_tint_color            = color_hex(0x000000),
		accent_color                  = color_hex(0x0969da),
		scrollbar_bar_color           = color_hex(0xa9abb0),
		scrollbar_active_color        = color_hex(0x6a6d74),
		tooltip_background_color      = color_hex(0xffffff),
		tooltip_border_color          = color_hex(0xa9abb0),
		tooltip_text_color            = color_hex(0x111318),
		tooltip_alt_text_color        = color_hex(0x50545c),
		cursor                        = color_hex(0x0969da),
		cursor_text                   = color_hex(0xffffff),
		terminal_selection_background = color_hex(0xb6d5fb),
	}
	finalize_theme_derived(&t)
	return t
}

// ============================================================================
// Catalog Loader from Embedded `docs/design-tokens.json`
// ============================================================================

theme_catalog_init :: proc(cat: ^Theme_Catalog) {
	val, err := json.parse_string(DESIGN_TOKENS_JSON)
	if err != .None {
		append(&cat.palettes, make_default_dark_theme())
		append(&cat.palettes, make_default_light_theme())
		return
	}
	defer json.destroy_value(val)

	root, ok := val.(json.Object)
	if !ok {
		append(&cat.palettes, make_default_dark_theme())
		append(&cat.palettes, make_default_light_theme())
		return
	}

	palettes_v, has_p := root["palettes"]
	if !has_p {
		append(&cat.palettes, make_default_dark_theme())
		append(&cat.palettes, make_default_light_theme())
		return
	}

	palettes_arr, is_arr := palettes_v.(json.Array)
	if !is_arr {
		append(&cat.palettes, make_default_dark_theme())
		append(&cat.palettes, make_default_light_theme())
		return
	}

	for item in palettes_arr {
		pobj, is_o := item.(json.Object)
		if !is_o do continue
		t, parsed := parse_palette_entry(pobj)
		if parsed {
			append(&cat.palettes, t)
		}
	}

	if len(cat.palettes) == 0 {
		append(&cat.palettes, make_default_dark_theme())
		append(&cat.palettes, make_default_light_theme())
	}
}

theme_catalog_destroy :: proc(cat: ^Theme_Catalog) {
	for &p in cat.palettes {
		if len(p.id) > 0 do delete(p.id)
		if len(p.name) > 0 do delete(p.name)
	}
	delete(cat.palettes)
}

theme_catalog_find :: proc(cat: ^Theme_Catalog, id: string) -> (Theme, bool) {
	for p in cat.palettes {
		if p.id == id {
			return p, true
		}
	}
	return Theme{}, false
}

theme_catalog_get_for_appearance :: proc(cat: ^Theme_Catalog, dark: bool, prefer_merino: bool = false) -> Theme {
	target_id := "default_dark"
	if dark {
		target_id = prefer_merino ? "merino_dark" : "default_dark"
	} else {
		target_id = prefer_merino ? "merino_light" : "default_light"
	}
	if t, ok := theme_catalog_find(cat, target_id); ok {
		return t
	}
	return dark ? make_default_dark_theme() : make_default_light_theme()
}

CORE_THEME_CYCLE := [4]string{"default_dark", "default_light", "merino_dark", "merino_light"}

theme_catalog_next_core :: proc(cat: ^Theme_Catalog, current_id: string) -> Theme {
	next_idx := 0
	for id, i in CORE_THEME_CYCLE {
		if id == current_id {
			next_idx = (i + 1) % len(CORE_THEME_CYCLE)
			break
		}
	}
	if t, ok := theme_catalog_find(cat, CORE_THEME_CYCLE[next_idx]); ok {
		return t
	}
	return next_idx % 2 == 0 ? make_default_dark_theme() : make_default_light_theme()
}

@(private)
parse_palette_entry :: proc(o: json.Object) -> (Theme, bool) {
	id := jstr(o, "id")
	name := jstr(o, "name")
	if len(id) == 0 {
		return Theme{}, false
	}
	appearance := jstr(o, "appearance")
	is_dark := appearance != "light"

	tok_v, has_tok := o["tokens"]
	if !has_tok do return Theme{}, false
	tok, is_obj := tok_v.(json.Object)
	if !is_obj do return Theme{}, false

	t := Theme{
		id                            = strings.clone(id),
		name                          = strings.clone(len(name) > 0 ? name : id),
		is_dark                       = is_dark,
		background_opacity            = 0.50,
		background                    = jcolor(tok, "background", is_dark ? color_hex(0x14171e) : color_hex(0xfafafa)),
		foreground                    = jcolor(tok, "foreground", is_dark ? color_hex(0xd8dee9) : color_hex(0x1f2328)),
		background_color              = Color{0, 0, 0, 0},
		surface_color                 = jcolor(tok, "surface_color", is_dark ? color_hex(0x262626) : color_hex(0xe6e6e9)),
		surface_hover_color           = jcolor(tok, "surface_hover_color", is_dark ? color_hex(0x333333) : color_hex(0xd7d7dc)),
		divider_color                 = jcolor(tok, "divider_color", is_dark ? color_hex(0x404040) : Color{0, 0, 0, 0.20}),
		text_color                    = jcolor(tok, "text_color", is_dark ? color_hex(0xffffff) : color_hex(0x111318)),
		text_muted_color              = jcolor(tok, "text_muted_color", is_dark ? color_hex(0xd1d1db) : color_hex(0x464a52)),
		overlay_tint_color            = jcolor(tok, "overlay_tint_color", is_dark ? Color{1, 1, 1, 1} : Color{0, 0, 0, 1}),
		accent_color                  = jcolor(tok, "accent_color", is_dark ? color_hex(0x5b9cff) : color_hex(0x0969da)),
		scrollbar_bar_color           = jcolor(tok, "scrollbar_bar_color", is_dark ? color_hex(0x474747) : color_hex(0xa9abb0)),
		scrollbar_active_color        = jcolor(tok, "scrollbar_active_color", is_dark ? color_hex(0xa3a3a3) : color_hex(0x6a6d74)),
		tooltip_background_color      = jcolor(tok, "tooltip_background_color", is_dark ? color_hex(0x2b2b2b) : color_hex(0xffffff)),
		tooltip_border_color          = jcolor(tok, "tooltip_border_color", is_dark ? color_hex(0x454545) : color_hex(0xa9abb0)),
		tooltip_text_color            = jcolor(tok, "tooltip_text_color", is_dark ? color_hex(0xd0d0d0) : color_hex(0x111318)),
		tooltip_alt_text_color        = jcolor(tok, "tooltip_alt_text_color", is_dark ? color_hex(0x8a8a8a) : color_hex(0x50545c)),
		cursor                        = jcolor(tok, "cursor", color_hex(0x5b9cff)),
		cursor_text                   = jcolor(tok, "cursor_text", color_hex(0x14171e)),
		terminal_selection_background = jcolor(tok, "terminal_selection_background", is_dark ? color_hex(0x3a588c) : color_hex(0xb6d5fb)),
	}

	if ansi_v, has_ansi := o["ansi_colors"]; has_ansi {
		if arr, is_arr := ansi_v.(json.Array); is_arr {
			count := min(len(arr), 16)
			for i in 0 ..< count {
				if ao, is_ao := arr[i].(json.Object); is_ao {
					t.ansi[i] = jrgba_obj(ao, Color{0.5, 0.5, 0.5, 1.0})
				}
			}
		}
	}

	finalize_theme_derived(&t)
	// Respect precomputed backdrop_lift from design-tokens.json if present.
	if lift_v, has_lift := o["computed_backdrop_lift"]; has_lift {
		t.backdrop_lift = jf32(lift_v)
	}
	return t, true
}

@(private)
jstr :: proc(o: json.Object, key: string) -> string {
	v, ok := o[key]
	if !ok do return ""
	s, is_s := v.(json.String)
	if !is_s do return ""
	return string(s)
}

@(private)
jf32 :: proc(v: json.Value) -> f32 {
	#partial switch n in v {
	case json.Float:   return f32(n)
	case json.Integer: return f32(n)
	}
	return 0
}

@(private)
jrgba_obj :: proc(o: json.Object, fallback: Color) -> Color {
	rv, ok := o["rgba"]
	if !ok do return fallback
	arr, is_arr := rv.(json.Array)
	if !is_arr || len(arr) < 4 do return fallback
	return Color{jf32(arr[0]), jf32(arr[1]), jf32(arr[2]), jf32(arr[3])}
}

@(private)
jcolor :: proc(tok: json.Object, key: string, fallback: Color) -> Color {
	v, ok := tok[key]
	if !ok do return fallback
	o, is_o := v.(json.Object)
	if !is_o do return fallback
	return jrgba_obj(o, fallback)
}
