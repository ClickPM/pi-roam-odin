package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 5: Start / Project Screen & Home Launcher
// - Start / Project Screen: centered `760dp` column, multicolor geometric Pi emblem (`52dp`),
//   `"What do you want to do?"`, project selector pill, location/folder/branch context badges,
//   aligned flagship Composer, quick suggestion chips, and bordered `"Show me around"` capsule.
// - Home Launcher: full canvas Welcome Hero (Pi emblem `68dp` + `"ROAM"` brand header +
//   `"Craft anything, with anyone, anywhere"`), Application Entry Cards (`Coding` / `Show me around`
//   with pixel-art glyphs), 7x3 Global Things square grid, and Model Providers selector column.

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
// Board 5A: Start / Project Screen (Aligned Composer + Suggestions)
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
	col.style.gap = 12.0
	ui_push_parent(&sh.ui, col)

	// Multicolor Geometric Pi Emblem (`52dp`)
	sh.logo_draw_main = Pi_Logo_Draw{size_dp = 52.0, multicolor = true}
	emblem := ui_make_box_s(&sh.ui, "##start_pi_logo", {.No_Touchy})
	emblem.style.size = {ui_px(56.0), ui_px(56.0)}
	emblem.custom_draw = pi_logo_custom_draw
	emblem.custom_user = &sh.logo_draw_main

	// Headline
	h := ui_make_box_s(&sh.ui, "##start_h2", {.Draw_Text, .No_Touchy})
	h.text = "What do you want to do?"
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

	// Machine / Path / Branch Context Badges
	if len(proj_name) > 0 {
		brow := ui_make_box_s(&sh.ui, "##start_ctx_row", {})
		brow.style.size = {ui_children_sum(1.0), ui_px(24.0)}
		brow.style.direction = .X
		brow.style.align = {.Center, .Center}
		brow.style.gap = 12.0
		ui_push_parent(&sh.ui, brow)

		badges := [?]struct{ ic: Icon_Kind, t: string }{
			{.Laptop, "This device"},
			{.Folder, fmt.tprintf("~/Projects/%s", proj_name)},
			{.Git_Branch, "feat/glass-menu"},
		}
		for b, bi in badges {
			it := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##start_bdg_%d", bi)
			it.icon = b.ic
			it.icon_size = 12.5
			it.icon_color = sh.theme.text_muted_color
			it.text = ui_frame_string(&sh.ui, b.t)
			it.style.size = {ui_text_sz(18.0, 1.0), ui_px(22.0)}
			it.style.padding = {4.0, 0, 8.0, 0}
			it.style.font = {size_dp = 10.5}
			it.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui)
	}

	// Aligned Full Composer
	build_composer_widget(sh, store, now_s, is_start = true)

	// Quick Suggestion Chips
	srow := ui_make_box_s(&sh.ui, "##start_sugs", {})
	srow.style.size = {ui_children_sum(1.0), ui_px(32.0)}
	srow.style.direction = .X
	srow.style.align = {.Center, .Center}
	srow.style.gap = 8.0
	ui_push_parent(&sh.ui, srow)

	sugs := [?]struct{ ic: Icon_Kind, t: string }{
		{.Git_Compare, "评审 feat/glass-menu 的改动"},
		{.Activity, "跑一轮浮层帧耗时基准"},
		{.File_Text, "起草 1.10 发布说明"},
	}
	for sg, si in sugs {
		cb := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##start_sug_%d", si), sg.t, sg.ic, .Secondary, .Default)
		if cb.clicked {
			shell_insert_text(sh, store, sg.t)
		}
	}
	ui_pop_parent(&sh.ui)

	// Spacer + "Show me around" Gradient-Bordered Capsule Button
	sp := ui_make_box_s(&sh.ui, "##start_sp", {.No_Touchy})
	sp.style.size = {ui_px(1.0), ui_px(16.0)}

	ar := ui_make_box_s(&sh.ui, "##start_around", {.Clickable, .Hoverable, .Draw_Background})
	ar.role = .Button
	ar.aria.label = "Show me around"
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
		navigate_to_route(sh, store, proto.route_home())
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, ar)
	sh.logo_draw_mini = Pi_Logo_Draw{size_dp = 15.0, multicolor = true}
	mlo := ui_make_box_s(&sh.ui, "##start_ar_lo", {.No_Touchy})
	mlo.style.size = {ui_px(16.0), ui_px(16.0)}
	mlo.custom_draw = pi_logo_custom_draw
	mlo.custom_user = &sh.logo_draw_mini
	atxt := ui_make_box_s(&sh.ui, "##start_ar_t", {.Draw_Text, .No_Touchy})
	atxt.text = "Show me around"
	atxt.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	atxt.style.font = {size_dp = 11.5, weight = 600}
	atxt.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	ui_pop_parent(&sh.ui) // col
	ui_pop_parent(&sh.ui) // center
}

// ============================================================================
// Board 5B: Home Launcher (Welcome Hero + App Tiles + Global Things + Providers)
// ============================================================================

build_home_launcher_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	scroll := ui_make_box_s(&sh.ui, "##home_scroll", {.Clip, .Scroll_Y})
	scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	scroll.style.direction = .Y
	scroll.style.align = {.Center, .Start}
	scroll.style.padding = {24.0, 56.0, 24.0, 48.0}
	scroll.style.gap = 24.0
	ui_push_parent(&sh.ui, scroll)

	// 1. Welcome Hero: Geometric Multicolor Pi Emblem (`68dp`) + Crisp "ROAM" Brand Header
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
	tagline.text = "Craft anything, with anyone, anywhere"
	tagline.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
	tagline.style.font = {size_dp = 20.0, weight = 600}
	tagline.style.text_color = sh.theme.text_color
	tagline.style.text_align = .Center

	// 2. Two-Column Dashboard (`448dp` Left Apps + Global Grid | `424dp` Right Model Providers)
	cols := ui_make_box_s(&sh.ui, "##home_cols", {})
	cols.style.size = {ui_px(min(920.0, max(640.0, sh.win_w - 80.0)), 0.0), ui_children_sum(1.0)}
	cols.style.direction = .X
	cols.style.align = {.Center, .Start}
	cols.style.gap = 42.0
	ui_push_parent(&sh.ui, cols)

	// ---- Left Column: App Entry Cards + Global Things 7x3 Square Grid ----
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

	build_home_app_tile(sh, store, "##tile_coding", "Coding", "2 个会话在运行或等待", &sh.glyph_coding, true)
	build_home_app_tile(sh, store, "##tile_around", "Show me around", "5 步认识你的 Pi", &sh.glyph_around, false)
	ui_pop_parent(&sh.ui) // tiles

	// Global Things Grid Header
	gh := ui_make_box_s(&sh.ui, "##home_gh", {})
	gh.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	gh.style.direction = .X
	gh.style.align = {.Start, .Center}
	gh.style.gap = 8.0
	ui_push_parent(&sh.ui, gh)
	gl1 := ui_make_box_s(&sh.ui, "##home_gl1", {.Draw_Text, .No_Touchy})
	gl1.text = "Global"
	gl1.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	gl1.style.font = {size_dp = 12.0, weight = 600}
	gl1.style.text_color = sh.theme.text_color
	gl2 := ui_make_box_s(&sh.ui, "##home_gl2", {.Draw_Text, .No_Touchy})
	gl2.text = "10 things · inherited by all projects"
	gl2.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	gl2.style.font = {size_dp = 10.5}
	gl2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	// 7x3 Global Things Square Grid (`58x58dp` tiles, `6dp` gap)
	grid := ui_make_box_s(&sh.ui, "##home_grid", {})
	grid.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	grid.style.direction = .Y
	grid.style.gap = 6.0
	ui_push_parent(&sh.ui, grid)

	// 3 rows of 7 squares
	Grid_Cell :: struct { ic: Icon_Kind, filled: bool, accent: bool, label: string }
	cells := [3][7]Grid_Cell{
		{
			{.Terminal, true, false, "Coding tools"},
			{.File_Text, true, false, "AGENTS.md"},
			{.Plug, true, false, "mcp.json"},
			{.Wrench, true, false, "Skills"},
			{.None, false, false, ""},
			{.None, false, false, ""},
			{.Plus, true, true, "Add provider"},
		},
		{
			{.File_Code, true, false, "Prompts"},
			{.Settings, true, false, "Defaults"},
			{.Laptop, true, false, "This device"},
			{.None, false, false, ""},
			{.None, false, false, ""},
			{.None, false, false, ""},
			{.None, false, false, ""},
		},
		{
			{.Cloud, true, false, "Backup"},
			{.Key_Round, true, false, "Vault"},
			{.Globe, true, false, "Address"},
			{.None, false, false, ""},
			{.None, false, false, ""},
			{.None, false, false, ""},
			{.None, false, false, ""},
		},
	}

	for r_idx in 0 ..< 3 {
		grow := ui_make_box_f(&sh.ui, {}, "##home_gr_%d", r_idx)
		grow.style.size = {ui_pct(1.0, 0.0), ui_px(58.0, 1.0)}
		grow.style.direction = .X
		grow.style.gap = 6.0
		ui_push_parent(&sh.ui, grow)
		for c_idx in 0 ..< 7 {
			cell := cells[r_idx][c_idx]
			sq := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border}, "##hsq_%d_%d", r_idx, c_idx)
			if cell.filled {
				sq.role = .Button
				sq.aria.label = cell.label
			}
			sq.style.size = {ui_px(58.0, 1.0), ui_px(58.0, 1.0)}
			sq.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			sq.style.cursor = cell.filled ? .Pointer : .Default
			sig := ui_signal_from_box(&sh.ui, sq)

			if cell.accent {
				sq.style.background_color = color_with_alpha(sh.theme.accent_color, 0.16)
				sq.style.border_color = sh.theme.accent_color
				sq.style.border_width = 1.5
				sq.icon = .Plus
				sq.icon_size = 20.0
				sq.icon_color = sh.theme.accent_color
			} else if cell.filled {
				sq.style.background_color = sh.theme.background
				sq.style.border_color = sig.hovered ? sh.theme.divider_color : sh.theme.hairline_color
				sq.style.border_width = 1.0
				sq.icon = cell.ic
				sq.icon_size = 18.0
				sq.icon_color = sig.hovered ? sh.theme.text_color : sh.theme.text_muted_color
				if sig.clicked {
					navigate_to_settings(sh, store, now_s)
					sh.effects.dirty = true
				}
			} else {
				sq.style.background_color = color_with_alpha(sh.theme.background, 0.52)
				sq.style.border_color = Color{}
			}
		}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // grid

	gfoot := ui_make_box_s(&sh.ui, "##home_gfoot", {.Draw_Text, .No_Touchy})
	gfoot.text = "You're adding a thing: a model provider. Every project and session inherits Global."
	gfoot.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	gfoot.style.font = {size_dp = 10.5}
	gfoot.style.text_color = sh.theme.text_muted_color

	ui_pop_parent(&sh.ui) // lcol

	// ---- Right Column: Pick a Model Provider ----
	rcol := ui_make_box_s(&sh.ui, "##home_rcol", {})
	rcol.style.size = {ui_px(424.0, 0.0), ui_children_sum(1.0)}
	rcol.style.direction = .Y
	rcol.style.gap = 10.0
	ui_push_parent(&sh.ui, rcol)

	ph := ui_make_box_s(&sh.ui, "##home_prov_h", {.Draw_Text, .No_Touchy})
	ph.text = "Pick a model provider"
	ph.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
	ph.style.font = {size_dp = 15.5, weight = 600}
	ph.style.text_color = sh.theme.text_color

	// Featured Radius Card (`80dp`)
	rad := ui_make_box_s(&sh.ui, "##home_radius", {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
	rad.role = .Button
	rad.aria.label = "Radius — Inference, Roaming, Multiplayer"
	rad.style.size = {ui_pct(1.0, 0.0), ui_px(80.0, 1.0)}
	rad.style.direction = .X
	rad.style.align = {.Start, .Center}
	rad.style.padding = {16.0, 0, 14.0, 0}
	rad.style.gap = 14.0
	rad.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	rad.style.background_color = sh.theme.background
	rad.style.border_color = sh.theme.divider_color
	rad.style.border_width = 1.0
	rad.style.cursor = .Pointer
	rsig := ui_signal_from_box(&sh.ui, rad)
	if rsig.clicked {
		shell_show_toast(sh, "Radius connected", now_s)
	}
	ui_push_parent(&sh.ui, rad)

	sh.logo_draw_radius = Pi_Logo_Draw{size_dp = 32.0, multicolor = true}
	rlo := ui_make_box_s(&sh.ui, "##home_rad_lo", {.No_Touchy})
	rlo.style.size = {ui_px(36.0), ui_px(36.0)}
	rlo.custom_draw = pi_logo_custom_draw
	rlo.custom_user = &sh.logo_draw_radius

	rinfo := ui_make_box_s(&sh.ui, "##home_rad_info", {.No_Touchy})
	rinfo.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	rinfo.style.direction = .Y
	rinfo.style.gap = 4.0
	ui_push_parent(&sh.ui, rinfo)
	rt1 := ui_make_box_s(&sh.ui, "##home_rad_t1", {.Draw_Text, .No_Touchy})
	rt1.text = "Radius"
	rt1.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	rt1.style.font = {size_dp = 14.5, weight = 600}
	rt1.style.text_color = sh.theme.text_color
	rt2 := ui_make_box_s(&sh.ui, "##home_rad_t2", {.Draw_Text, .No_Touchy})
	rt2.text = "Inference  ·  Roaming  ·  Multiplayer"
	rt2.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
	rt2.style.font = {size_dp = 10.5}
	rt2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	rchev := ui_make_box_s(&sh.ui, "##home_rad_ch", {.No_Touchy})
	rchev.icon = .Chevron_Right; rchev.icon_size = 15.0; rchev.icon_color = sh.theme.text_muted_color
	rchev.style.size = {ui_px(16.0), ui_px(16.0)}
	ui_pop_parent(&sh.ui) // rad

	// Provider List Pod
	plist := ui_make_box_s(&sh.ui, "##home_plist", {.Draw_Background, .Draw_Border})
	plist.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	plist.style.direction = .Y
	plist.style.padding = {6.0, 6.0, 6.0, 6.0}
	plist.style.gap = 2.0
	plist.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	plist.style.background_color = sh.theme.background
	plist.style.border_color = sh.theme.hairline_color
	plist.style.border_width = 1.0
	ui_push_parent(&sh.ui, plist)

	Prov_Row :: struct { badge, name, sub: string, connected: bool }
	provs := [?]Prov_Row{
		{"O", "OpenRouter", "OAuth 登录", false},
		{"A", "Anthropic", "已连接 · 3 models", true},
		{"O", "OpenAI", "已连接 · API key", true},
		{"G", "GitHub Copilot", "OAuth 登录", false},
		{"G", "Google", "API key", false},
	}
	for pv, pi in provs {
		pr := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background}, "##home_pv_%d", pi)
		pr.role = .Button
		pr.aria.label = pv.name
		pr.aria.value_text = pv.sub
		pr.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
		pr.style.direction = .X
		pr.style.align = {.Start, .Center}
		pr.style.padding = {10.0, 0, 10.0, 0}
		pr.style.gap = 12.0
		pr.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		pr.style.cursor = .Pointer
		ps := ui_signal_from_box(&sh.ui, pr)
		pr.style.background_color = ps.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.07) : Color{}
		if ps.clicked {
			shell_show_toast(sh, fmt.tprintf("%s connected", pv.name), now_s)
		}
		ui_push_parent(&sh.ui, pr)
		lm := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .No_Touchy}, "##hpv_lm_%d", pi)
		lm.text = pv.badge
		lm.style.size = {ui_px(26.0), ui_px(26.0)}
		lm.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		lm.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10)
		lm.style.font = {size_dp = 12.0, weight = 600}
		lm.style.text_color = sh.theme.text_color
		lm.style.text_align = .Center

		nm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##hpv_nm_%d", pi)
		nm.text = pv.name
		nm.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
		nm.style.font = {size_dp = 11.5, weight = 600}
		nm.style.text_color = sh.theme.text_color

		sb := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##hpv_sb_%d", pi)
		sb.text = pv.sub
		sb.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		sb.style.font = {size_dp = 10.0}
		sb.style.text_color = pv.connected ? sh.theme.status_green : sh.theme.text_muted_color

		ch := ui_make_box_f(&sh.ui, {.No_Touchy}, "##hpv_ch_%d", pi)
		ch.icon = pv.connected ? .Check : .Chevron_Right
		ch.icon_size = 14.0
		ch.icon_color = pv.connected ? sh.theme.status_green : sh.theme.text_muted_color
		ch.style.size = {ui_px(15.0), ui_px(15.0)}
		ui_pop_parent(&sh.ui)
	}

	// "All model providers" link row
	allp := ui_make_box_s(&sh.ui, "##home_all_prov", {.Clickable, .Hoverable, .Draw_Background})
	allp.role = .Button
	allp.aria.label = "All model providers"
	allp.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	allp.style.direction = .X
	allp.style.align = {.Start, .Center}
	allp.style.padding = {10.0, 0, 10.0, 0}
	allp.style.gap = 12.0
	allp.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	allp.style.cursor = .Pointer
	aps := ui_signal_from_box(&sh.ui, allp)
	allp.style.background_color = aps.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.07) : Color{}
	if aps.clicked {
		navigate_to_settings(sh, store, now_s)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, allp)
	ak := ui_make_box_s(&sh.ui, "##hpv_all_k", {.Draw_Background, .No_Touchy})
	ak.icon = .Key_Round; ak.icon_size = 14.0; ak.icon_color = sh.theme.accent_color
	ak.style.size = {ui_px(26.0), ui_px(26.0)}
	ak.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	ak.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)
	al := ui_make_box_s(&sh.ui, "##hpv_all_l", {.Draw_Text, .No_Touchy})
	al.text = "All model providers"
	al.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	al.style.font = {size_dp = 11.5, weight = 600}
	al.style.text_color = sh.theme.accent_color
	as2 := ui_make_box_s(&sh.ui, "##hpv_all_s", {.Draw_Text, .No_Touchy})
	as2.text = "Or a compatible endpoint"
	as2.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	as2.style.font = {size_dp = 10.0}
	as2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	ui_pop_parent(&sh.ui) // plist
	ui_pop_parent(&sh.ui) // rcol
	ui_pop_parent(&sh.ui) // cols
	ui_pop_parent(&sh.ui) // scroll
}

@(private)
build_home_app_tile :: proc(sh: ^Shell, store: ^proto.Stream_Store, id, title, desc: string, gd: ^Pixel_Glyph_Draw, is_coding: bool) {
	t := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
	t.role = .Button
	t.aria.label = ui_frame_string(&sh.ui, title)
	t.aria.value_text = ui_frame_string(&sh.ui, desc)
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
			navigate_to_route(sh, store, proto.route_new_session(store.root_workspace, ""))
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
	t1.text = title
	t1.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	t1.style.font = {size_dp = 14.5, weight = 600}
	t1.style.text_color = sh.theme.text_color
	t2 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "%s##t2", id)
	t2.text = desc
	t2.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
	t2.style.font = {size_dp = 10.0}
	t2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}
