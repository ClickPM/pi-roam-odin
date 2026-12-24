package pi_odin_ui

import proto "../proto"

// Board 5: Start / Project Screen & Home Launcher
// - Start / Project Screen: centered `760dp` column, multicolor geometric Pi emblem (`52dp`),
//   headline, real project selector pill derived from `~new/<workspace>`, aligned flagship
//   Composer, and gradient-bordered "Show me around" capsule opening onboarding in Classic.
// - Home Launcher: full canvas Welcome Hero (Pi emblem `68dp` + `"R O A M"` brand header +
//   tagline), Application Entry Cards (`Coding` with real active/waiting session count and
//   `Show me around` opening onboarding in Classic), and Classic fallback cards for Global
//   Things and Model Providers until S2 connects `home.overview`.

Pi_Logo_Draw :: struct {
	size_dp:    f32,
	multicolor: bool,
	mono_color: Color,
}

@(private)
pi_logo_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Pi_Logo_Draw)(box.custom_user)
	if d == nil do return
	r := box.draw_rect
	sz := min(rect_w(r), rect_h(r))
	if d.size_dp > 0 do sz = min(sz, d.size_dp)
	ox := r.x0 + (rect_w(r) - sz) * 0.5
	oy := r.y0 + (rect_h(r) - sz) * 0.5
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	draw_pi_logo(dl, ox, oy, sz, d.multicolor, color_with_alpha(d.mono_color, d.mono_color.a * box.draw_opacity), clip)
}

Pixel_Glyph_Draw :: struct {
	is_coding: bool,
	unit:      f32,
}

@(private)
pixel_glyph_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Pixel_Glyph_Draw)(box.custom_user)
	if d == nil do return
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	draw_home_pixel_glyph(dl, r.x0, r.y0, d.unit, d.is_coding, clip)
}

@(private)
around_gradient_border_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	op := box.draw_opacity
	cols := [4]Color{
		color_with_alpha(PI_GOLD, op),  // TL
		color_with_alpha(PI_CORAL, op), // BL
		color_with_alpha(PI_SKY, op),   // TR
		color_with_alpha(PI_AQUA, op),  // BR
	}
	dl_push_border_gradient_radii(dl, r, cols, {17.0, 17.0, 17.0, 17.0}, 1.35, true, clip)
}

// ============================================================================
// Board 5A: Start / Project Screen
// ============================================================================

build_start_project_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	center := ui_make_box_s(&sh.ui, "##start_center", {.Clip, .Scroll_Y})
	center.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	center.style.direction = .Y
	center.style.align = {.Center, .Center}
	center.style.padding = {24.0, 32.0, 24.0, 48.0}
	ui_push_parent(&sh.ui, center)

	col := ui_make_box_s(&sh.ui, "##start_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {760.0, 0}
	col.style.direction = .Y
	col.style.align = {.Center, .Start}
	col.style.gap = 14.0
	ui_push_parent(&sh.ui, col)

	// Multicolor Geometric Pi Emblem (`52dp`)
	sh.logo_draw_main = Pi_Logo_Draw{size_dp = 52.0, multicolor = true}
	emblem := ui_make_box_s(&sh.ui, "##start_pi_logo", {.No_Touchy})
	emblem.style.size = {ui_px(56.0), ui_px(56.0)}
	emblem.custom_draw = pi_logo_custom_draw
	emblem.custom_user = &sh.logo_draw_main

	// Headline
	h := ui_make_box_s(&sh.ui, "##start_h2", {.Draw_Text, .No_Touchy})
	h.text = ui_frame_string(&sh.ui, shell_tr(sh, .Start_What_To_Do))
	h.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
	h.style.font = {size_dp = 18.0, weight = 600}
	h.style.text_color = sh.theme.text_color
	h.style.text_align = .Center

	// Project Selector Pill (derived from `~new/<workspace>` route; project name looked up from store)
	proj_id := current_start_project_id(store)
	proj_name := find_project_name(store, proj_id)
	proj_lbl := len(proj_name) > 0 ? shell_tr_fmt(sh, .Start_Work_On, {{key = "place", value = proj_name}}) : shell_tr(sh, .Start_Work_Without_Project)
	psig := ui_dropdown_trigger(&sh.ui, &sh.theme, "##start_proj_sel", proj_lbl, .Folder, sh.dropdown.open && sh.dropdown.kind == .Project, true)
	if psig.clicked {
		dropdown_open(&sh.dropdown, .Project, psig.box.rect, sh.win_w, sh.win_h, now_s, proj_id, store, &sh.i18n)
		sh.effects.dirty = true
	}

	// Aligned Full Composer
	build_composer_widget(sh, store, now_s, is_start = true)

	// Spacer + "Show me around" Gradient-Bordered Capsule Button (opens onboarding in Classic)
	sp := ui_make_box_s(&sh.ui, "##start_sp", {.No_Touchy})
	sp.style.size = {ui_px(1.0), ui_px(16.0)}

	around_lbl := shell_tr(sh, .Home_Show_Around)
	ar := ui_make_box_s(&sh.ui, "##start_around", {.Clickable, .Hoverable, .Draw_Background})
	ar.role = .Button
	ar.aria.label = ui_frame_string(&sh.ui, around_lbl)
	ar.style.size = {ui_children_sum(1.0), ui_px(34.0, 1.0)}
	ar.style.direction = .X
	ar.style.align = {.Center, .Center}
	ar.style.padding = {12.0, 0, 16.0, 0}
	ar.style.gap = 8.0
	ar.style.border_radius = {17.0, 17.0, 17.0, 17.0}
	ar.style.cursor = .Pointer
	ar.custom_draw = around_gradient_border_draw
	asig := ui_signal_from_box(&sh.ui, ar)
	ar.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, asig.hovered ? 0.08 : 0.02)
	if asig.clicked {
		open_in_classic(sh, store, proto.route_onboarding())
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, ar)
	sh.logo_draw_mini = Pi_Logo_Draw{size_dp = 15.0, multicolor = true}
	mlo := ui_make_box_s(&sh.ui, "##start_ar_lo", {.No_Touchy})
	mlo.style.size = {ui_px(16.0), ui_px(16.0)}
	mlo.custom_draw = pi_logo_custom_draw
	mlo.custom_user = &sh.logo_draw_mini
	atxt := ui_make_box_s(&sh.ui, "##start_ar_t", {.Draw_Text, .No_Touchy})
	atxt.text = ui_frame_string(&sh.ui, around_lbl)
	atxt.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	atxt.style.font = {size_dp = 11.5, weight = 600}
	atxt.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	ui_pop_parent(&sh.ui) // col
	ui_pop_parent(&sh.ui) // center
}

// ============================================================================
// Board 5B: Home Launcher
// ============================================================================

build_home_launcher_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	scroll := ui_make_box_s(&sh.ui, "##home_scroll", {.Clip, .Scroll_Y})
	scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	scroll.style.direction = .Y
	scroll.style.align = {.Center, .Start}
	scroll.style.padding = {24.0, 56.0, 24.0, 48.0}
	scroll.style.gap = 24.0
	ui_push_parent(&sh.ui, scroll)

	// 1. Welcome Hero: Geometric Multicolor Pi Emblem (`68dp`) + Crisp "R O A M" Brand Header
	hero_row := ui_make_box_s(&sh.ui, "##home_hero", {})
	hero_row.style.size = {ui_children_sum(1.0), ui_px(76.0)}
	hero_row.style.direction = .X
	hero_row.style.align = {.Center, .Center}
	hero_row.style.gap = 20.0
	ui_push_parent(&sh.ui, hero_row)

	sh.logo_draw_main = Pi_Logo_Draw{size_dp = 68.0, multicolor = true}
	hlogo := ui_make_box_s(&sh.ui, "##home_pi_logo", {.No_Touchy})
	hlogo.style.size = {ui_px(68.0), ui_px(68.0)}
	hlogo.custom_draw = pi_logo_custom_draw
	hlogo.custom_user = &sh.logo_draw_main

	brand := ui_make_box_s(&sh.ui, "##home_roam", {.Draw_Text, .No_Touchy})
	brand.text = "R O A M"
	brand.style.size = {ui_text_sz(8.0, 1.0), ui_px(72.0)}
	brand.style.font = {size_dp = 54.0, weight = 600}
	brand.style.text_color = sh.theme.text_color
	brand.style.text_align = .Center
	ui_pop_parent(&sh.ui)

	tagline := ui_make_box_s(&sh.ui, "##home_tagline", {.Draw_Text, .No_Touchy})
	tagline.text = ui_frame_string(&sh.ui, shell_tr(sh, .Home_Tagline))
	tagline.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
	tagline.style.font = {size_dp = 20.0, weight = 600}
	tagline.style.text_color = sh.theme.text_color
	tagline.style.text_align = .Center

	// 2. Two-Column Dashboard (`448dp` Left Apps + Global | `424dp` Right Model Providers)
	cols := ui_make_box_s(&sh.ui, "##home_cols", {})
	cols.style.size = {ui_px(min(920.0, max(640.0, sh.win_w - 80.0)), 0.0), ui_children_sum(1.0)}
	cols.style.direction = .X
	cols.style.align = {.Center, .Start}
	cols.style.gap = 36.0
	ui_push_parent(&sh.ui, cols)

	// ---- Left Column: Real App Entry Cards + Global Things Classic Card ----
	lcol := ui_make_box_s(&sh.ui, "##home_lcol", {})
	lcol.style.size = {ui_px(448.0, 0.0), ui_children_sum(1.0)}
	lcol.style.direction = .Y
	lcol.style.gap = 18.0
	ui_push_parent(&sh.ui, lcol)

	// Two App Entry Tiles (`Coding` & `Show me around`)
	tiles := ui_make_box_s(&sh.ui, "##home_tiles", {})
	tiles.style.size = {ui_pct(1.0, 0.0), ui_px(126.0, 1.0)}
	tiles.style.direction = .X
	tiles.style.gap = 10.0
	ui_push_parent(&sh.ui, tiles)

	sh.glyph_coding = Pixel_Glyph_Draw{is_coding = true, unit = 6.5}
	sh.glyph_around = Pixel_Glyph_Draw{is_coding = false, unit = 6.5}

	active_sessions := 0
	for s in store.sessions {
		if s.archived do continue
		is_waiting := false
		for w in store.inbox_waiting {
			if len(w.session_id) > 0 && w.session_id == s.id {
				is_waiting = true
				break
			}
		}
		if s.run == .Busy || is_waiting {
			active_sessions += 1
		}
	}
	coding_sub := active_sessions > 0 ? shell_tr_count(sh, .Home_Sessions_Active_One, .Home_Sessions_Active_Other, active_sessions) : ""

	build_home_app_tile(sh, store, "##tile_coding", shell_tr(sh, .Common_Coding), coding_sub, &sh.glyph_coding, true)
	build_home_app_tile(sh, store, "##tile_around", shell_tr(sh, .Home_Show_Around), shell_tr(sh, .Home_Tour_Subtitle), &sh.glyph_around, false)
	ui_pop_parent(&sh.ui) // tiles

	// Global Things (Classic fallback until S2 connects `home.overview`)
	build_classic_fallback_card(
		sh,
		store,
		"##home_global_fb",
		shell_tr(sh, .Common_Global),
		shell_tr(sh, .Classic_Fallback_Body),
		proto.route_home(),
		fill_height = false,
	)

	ui_pop_parent(&sh.ui) // lcol

	// ---- Right Column: Model Providers (Classic fallback until S2 connects `home.overview`) ----
	rcol := ui_make_box_s(&sh.ui, "##home_rcol", {})
	rcol.style.size = {ui_px(424.0, 0.0), ui_children_sum(1.0)}
	rcol.style.direction = .Y
	rcol.style.gap = 10.0
	ui_push_parent(&sh.ui, rcol)

	prov_ws := len(store.root_workspace) > 0 ? store.root_workspace : store.active_session_id
	prov_route := len(prov_ws) > 0 ? proto.route_settings(prov_ws) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		"##home_prov_fb",
		shell_tr(sh, .Settings_Nav_Model_Providers),
		shell_tr(sh, .Classic_Fallback_Body),
		prov_route,
		fill_height = false,
	)

	ui_pop_parent(&sh.ui) // rcol
	ui_pop_parent(&sh.ui) // cols
	ui_pop_parent(&sh.ui) // scroll
}

@(private)
build_home_app_tile :: proc(sh: ^Shell, store: ^proto.Stream_Store, id, title, desc: string, gd: ^Pixel_Glyph_Draw, is_coding: bool) {
	t := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
	t.role = .Button
	t.aria.label = ui_frame_string(&sh.ui, title)
	if len(desc) > 0 {
		t.aria.value_text = ui_frame_string(&sh.ui, desc)
	}
	t.style.size = {ui_grow(1.0, 0.0), ui_px(126.0, 1.0)}
	t.style.direction = .Y
	t.style.align = {.Start, .Space_Between}
	t.style.padding = {16.0, 16.0, 16.0, 16.0}
	t.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	t.style.background_color = sh.theme.background
	t.style.border_width = 1.0
	t.style.cursor = .Pointer
	sig := ui_signal_from_box(&sh.ui, t)
	t.style.border_color = sig.hovered ? sh.theme.divider_color : sh.theme.hairline_color
	if sig.clicked {
		if is_coding {
			navigate_to_coding(sh, store)
		} else {
			open_in_classic(sh, store, proto.route_onboarding())
		}
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, t)

	gb := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##g", id)
	gb.style.size = {ui_px(is_coding ? 62.0 : 38.0), ui_px(36.0)}
	gb.custom_draw = pixel_glyph_custom_draw
	gb.custom_user = gd

	txt := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##tb", id)
	txt.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	txt.style.direction = .Y
	txt.style.gap = 2.0
	ui_push_parent(&sh.ui, txt)
	t1 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "%s##t1", id)
	t1.text = ui_frame_string(&sh.ui, title)
	t1.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	t1.style.font = {size_dp = 14.5, weight = 600}
	t1.style.text_color = sh.theme.text_color
	if len(desc) > 0 {
		t2 := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##t2", id)
		t2.text = ui_frame_string(&sh.ui, desc)
		t2.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
		t2.style.font = {size_dp = 10.0}
		t2.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}
