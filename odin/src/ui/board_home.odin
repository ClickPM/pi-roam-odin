package pi_odin_ui

import "core:fmt"
import "core:math"
import proto "../proto"

// Board 5: Start / Project Screen & Home Launcher
// - Start / Project Screen: centered `760dp` column, multicolor geometric Pi emblem (`52dp`),
//   headline, real project selector pill derived from `~new/<workspace>`, aligned flagship
//   Composer, and gradient-bordered "Show me around" capsule opening onboarding in Classic.
// - Home Launcher: full canvas Welcome Hero (Pi emblem `68dp` + `"R O A M"` brand header +
//   tagline), Application Entry Cards (`Coding` with real active/waiting session count and
//   `Show me around` opening onboarding in Classic), Global Things (`home.overview`), and
//   Model Providers (`settings.overview`).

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
wordmark_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	r := box.draw_rect
	if rect_is_empty(r) do return
	clip := box.scissor_rect
	if rect_is_empty(clip) do return
	col := color_with_alpha(box.style.text_color, box.style.text_color.a * box.draw_opacity)
	dl_push_wordmark(dl, r, col, clip)
}

@(private)
around_gradient_border_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return
	op := box.draw_opacity
	c_gold := color_with_alpha(PI_GOLD, op)
	c_coral := color_with_alpha(PI_CORAL, op)
	c_sky := color_with_alpha(PI_SKY, op)
	mid_x := (r.x0 + r.x1) * 0.5
	bw: f32 = 1.0
	// Square 1dp border with 3-stop horizontal gradient: Gold -> Coral -> Sky.
	dl_push_rect_gradient_h(dl, Rect{r.x0, r.y0, mid_x, r.y0 + bw}, c_gold, c_coral, {}, clip)
	dl_push_rect_gradient_h(dl, Rect{mid_x, r.y0, r.x1, r.y0 + bw}, c_coral, c_sky, {}, clip)
	dl_push_rect_gradient_h(dl, Rect{r.x0, r.y1 - bw, mid_x, r.y1}, c_gold, c_coral, {}, clip)
	dl_push_rect_gradient_h(dl, Rect{mid_x, r.y1 - bw, r.x1, r.y1}, c_coral, c_sky, {}, clip)
	dl_push_rect(dl, Rect{r.x0, r.y0 + bw, r.x0 + bw, r.y1 - bw}, c_gold, 0.0, clip)
	dl_push_rect(dl, Rect{r.x1 - bw, r.y0 + bw, r.x1, r.y1 - bw}, c_sky, 0.0, clip)
}

// ============================================================================
// Board 5A: Start / Project Screen
// ============================================================================

build_start_project_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	pad_x: f32 = sh.win_w < 560.0 ? 16.0 : 24.0
	avail_w := max(200.0, sh.win_w - pad_x * 2.0)

	center := ui_make_box_s(&sh.ui, "##start_center", {.Clip, .Scroll_Y})
	center.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	center.style.direction = .Y
	center.style.align = {.Center, .Center}
	center.style.padding = {pad_x, 32.0, pad_x, 48.0}
	ui_push_parent(&sh.ui, center)

	col := ui_make_box_s(&sh.ui, "##start_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {760.0, 0}
	col.style.direction = .Y
	col.style.align = {.Center, .Start}
	col.style.gap = 0.0
	ui_push_parent(&sh.ui, col)

	// Multicolor Geometric Pi Emblem (`52dp`)
	sh.logo_draw_main = Pi_Logo_Draw{size_dp = 52.0, multicolor = true}
	emblem := ui_make_box_s(&sh.ui, "##start_pi_logo", {.No_Touchy})
	emblem.style.size = {ui_px(52.0, 1.0), ui_px(52.0, 1.0)}
	emblem.custom_draw = pi_logo_custom_draw
	emblem.custom_user = &sh.logo_draw_main

	ui_vspacer(&sh.ui, "##start_sp1", 16.0)

	// Headline (`25dp` high)
	h := ui_make_box_s(&sh.ui, "##start_h2", {.Draw_Text, .No_Touchy})
	h.text = ui_frame_string(&sh.ui, shell_tr(sh, .Start_What_To_Do))
	h.style.size = {ui_pct(1.0, 0.0), ui_px(25.0, 1.0)}
	h.style.font = {size_dp = 18.0, weight = 600}
	h.style.text_color = sh.theme.text_color
	h.style.text_align = .Center

	ui_vspacer(&sh.ui, "##start_sp2", 26.0)

	// Project Selector Row (`28dp` tall, radius `6`, no folder icon, hover-only background, bold `{place}`)
	proj_id := current_start_project_id(store)
	proj_name := find_project_name(store, proj_id)
	proj_expanded := sh.dropdown.open && sh.dropdown.kind == .Project
	proj_aria := len(proj_name) > 0 ? shell_tr_fmt(sh, .Start_Work_On, {{key = "place", value = proj_name}}) : shell_tr(sh, .Start_Work_Without_Project)

	psel := ui_make_box_s(&sh.ui, "##start_proj_sel", {.Clickable, .Hoverable, .Draw_Background})
	psel.role = .Button
	psel.aria.label = ui_frame_string(&sh.ui, proj_aria)
	psel.aria.expanded = proj_expanded
	psel.style.size = {ui_children_sum(1.0), ui_px(28.0, 1.0)}
	psel.style.max_size = {min(760.0, avail_w), 0}
	psel.style.direction = .X
	psel.style.align = {.Center, .Center}
	psel.style.padding = {6.0, 0, 6.0, 0}
	psel.style.gap = 6.0
	psel.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	psel.style.cursor = .Pointer
	psig := ui_signal_from_box(&sh.ui, psel)
	expanded_f: f32 = proj_expanded ? 1.0 : 0.0
	emphasis := max(psel.hot_t, expanded_f)
	bg_a := max(0.10 * emphasis, 0.18 * psel.active_t)
	psel.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, bg_a)
	if psig.clicked {
		dropdown_open(&sh.dropdown, .Project, psel.rect, sh.win_w, sh.win_h, now_s, proj_id, store, &sh.i18n)
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, psel)

	txt_col := color_lerp(sh.theme.text_muted_color, sh.theme.text_color, emphasis)
	if len(proj_name) > 0 {
		pre, suf, ok := i18n_split_template(&sh.i18n, .Start_Work_On, "place", proj_name)
		if ok {
			trow := ui_make_box_s(&sh.ui, "##start_proj_txt", {.No_Touchy})
			trow.style.size = {ui_children_sum(0.0), ui_px(28.0, 1.0)}
			trow.style.direction = .X
			trow.style.align = {.Start, .Center}
			trow.style.gap = 0.0
			ui_push_parent(&sh.ui, trow)
			if len(pre) > 0 {
				pb := ui_make_box_s(&sh.ui, "##start_proj_pre", {.Draw_Text, .No_Touchy})
				pb.text = ui_frame_string(&sh.ui, pre)
				pb.style.size = {ui_text_sz(0, 1.0), ui_px(28.0, 1.0)}
				pb.style.font = {size_dp = 11.5, weight = 400}
				pb.style.text_color = txt_col
				pb.style.text_align = .Center_Left
			}
			nb := ui_make_box_s(&sh.ui, "##start_proj_name", {.Draw_Text, .Text_Truncate, .No_Touchy})
			nb.text = ui_frame_string(&sh.ui, proj_name)
			nb.style.size = {ui_text_sz(0, 0.0), ui_px(28.0, 1.0)}
			nb.style.font = {size_dp = 11.5, weight = 600}
			nb.style.text_color = sh.theme.text_color
			nb.style.text_align = .Center_Left
			if len(suf) > 0 {
				sb := ui_make_box_s(&sh.ui, "##start_proj_suf", {.Draw_Text, .No_Touchy})
				sb.text = ui_frame_string(&sh.ui, suf)
				sb.style.size = {ui_text_sz(0, 1.0), ui_px(28.0, 1.0)}
				sb.style.font = {size_dp = 11.5, weight = 400}
				sb.style.text_color = txt_col
				sb.style.text_align = .Center_Left
			}
			ui_pop_parent(&sh.ui)
		} else {
			fb := ui_make_box_s(&sh.ui, "##start_proj_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
			fb.text = ui_frame_string(&sh.ui, proj_aria)
			fb.style.size = {ui_text_sz(0, 0.0), ui_px(28.0, 1.0)}
			fb.style.font = {size_dp = 11.5, weight = 400}
			fb.style.text_color = txt_col
			fb.style.text_align = .Center_Left
		}
	} else {
		np := ui_make_box_s(&sh.ui, "##start_proj_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
		np.text = ui_frame_string(&sh.ui, proj_aria)
		np.style.size = {ui_text_sz(0, 0.0), ui_px(28.0, 1.0)}
		np.style.font = {size_dp = 11.5, weight = 400}
		np.style.text_color = txt_col
		np.style.text_align = .Center_Left
	}

	chev_t := ui_anim_toward(&sh.ui, psel, expanded_f, DROPDOWN_CHEVRON_DURATION_S)
	ch := ui_make_box_s(&sh.ui, "##start_proj_chev", {.No_Touchy})
	ch.icon = .Chevron_Down
	ch.icon_size = 14.0
	ch.icon_color = sh.theme.text_muted_color
	ch.icon_rotation = chev_t * f32(math.PI)
	ch.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
	ui_pop_parent(&sh.ui) // psel

	ui_vspacer(&sh.ui, "##start_sp3", 10.0)

	// Aligned Full Composer
	build_composer_widget(sh, store, now_s, is_start = true)

	ui_vspacer(&sh.ui, "##start_sp4", 34.0)

	// "Show me around" Square Gradient-Bordered Button (`32dp` high, Gold -> Coral -> Sky border)
	around_lbl := shell_tr(sh, .Home_Show_Around)
	ar := ui_make_box_s(&sh.ui, "##start_around", {.Clickable, .Hoverable, .Draw_Background})
	ar.role = .Button
	ar.aria.label = ui_frame_string(&sh.ui, around_lbl)
	ar.style.size = {ui_children_sum(1.0), ui_px(32.0, 1.0)}
	ar.style.direction = .X
	ar.style.align = {.Center, .Center}
	ar.style.padding = {10.0, 0, 14.0, 0}
	ar.style.gap = 8.0
	ar.style.border_radius = {0.0, 0.0, 0.0, 0.0}
	ar.style.cursor = .Pointer
	ar.custom_draw = around_gradient_border_draw
	asig := ui_signal_from_box(&sh.ui, ar)
	ar.style.background_color = color_lerp(sh.theme.background, sh.theme.overlay_tint_color, 0.06 * ar.hot_t)
	if asig.clicked {
		open_in_classic(sh, store, proto.route_onboarding())
		sh.effects.dirty = true
	}
	ui_push_parent(&sh.ui, ar)
	sh.logo_draw_mini = Pi_Logo_Draw{size_dp = 15.0, multicolor = true}
	mlo := ui_make_box_s(&sh.ui, "##start_ar_lo", {.No_Touchy})
	mlo.style.size = {ui_px(15.0, 1.0), ui_px(15.0, 1.0)}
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
	pad_x: f32 = sh.win_w < 560.0 ? 16.0 : 24.0
	avail_w := max(240.0, sh.win_w - pad_x * 2.0)
	narrow_stack := avail_w < 740.0

	scroll := ui_make_box_s(&sh.ui, "##home_scroll", {.Clip, .Scroll_Y})
	scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	scroll.style.direction = .Y
	scroll.style.align = {.Center, .Start}
	scroll.style.padding = {pad_x, 92.0, pad_x, 48.0}
	scroll.style.gap = 0.0
	ui_push_parent(&sh.ui, scroll)

	// 1. Welcome Hero: Geometric Multicolor Pi Emblem (`72dp`) + `22dp` gap + Vector "ROAM" Wordmark (`298dp`)
	hero_scale: f32 = avail_w < 392.0 ? clamp(avail_w / 392.0, 0.55, 1.0) : 1.0
	emblem_sz := 72.0 * hero_scale
	wm_w := 298.0 * hero_scale
	hero_gap := 22.0 * hero_scale

	hero_row := ui_make_box_s(&sh.ui, "##home_hero", {})
	hero_row.style.size = {ui_children_sum(1.0), ui_px(emblem_sz, 1.0)}
	hero_row.style.direction = .X
	hero_row.style.align = {.Center, .End}
	hero_row.style.gap = hero_gap
	ui_push_parent(&sh.ui, hero_row)

	sh.logo_draw_main = Pi_Logo_Draw{size_dp = emblem_sz, multicolor = true}
	hlogo := ui_make_box_s(&sh.ui, "##home_pi_logo", {.No_Touchy})
	hlogo.style.size = {ui_px(emblem_sz, 1.0), ui_px(emblem_sz, 1.0)}
	hlogo.custom_draw = pi_logo_custom_draw
	hlogo.custom_user = &sh.logo_draw_main

	brand := ui_make_box_s(&sh.ui, "##home_roam", {.No_Touchy})
	brand.role = .Text
	brand.aria.label = "Pi Roam"
	brand.style.size = {ui_px(wm_w, 1.0), ui_px(emblem_sz, 1.0)}
	brand.style.text_color = sh.theme.text_color
	brand.custom_draw = wordmark_custom_draw
	ui_pop_parent(&sh.ui)

	_ = ui_vspacer(&sh.ui, "##home_hero_sp", 24.0)

	// Tagline (`30dp` high on desktop; wraps cleanly on very narrow viewports)
	wrap_tag := avail_w < 440.0
	tagline := ui_make_box_s(&sh.ui, "##home_tagline", wrap_tag ? UI_Box_Flags{.Draw_Text, .Text_Wrap, .No_Touchy} : UI_Box_Flags{.Draw_Text, .No_Touchy})
	tagline.text = ui_frame_string(&sh.ui, shell_tr(sh, .Home_Tagline))
	tagline.style.size = {ui_pct(1.0, 0.0), wrap_tag ? ui_text_sz(0, 1.0) : ui_px(30.0, 1.0)}
	tagline.style.font = {size_dp = avail_w < 440.0 ? 17.0 : 20.0, weight = 600}
	tagline.style.text_color = sh.theme.text_color
	tagline.style.text_align = .Center

	_ = ui_vspacer(&sh.ui, "##home_tag_sp", 30.0)

	// 2. Two-Column Dashboard (`446dp` Left + `44dp` gap + `424dp` Right = `914dp` centered at x=263 on 1440dp)
	cols := ui_make_box_s(&sh.ui, "##home_cols", {})
	if narrow_stack {
		cols.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		cols.style.max_size = {446.0, 0.0}
		cols.style.direction = .Y
		cols.style.align = {.Center, .Start}
		cols.style.gap = 24.0
	} else {
		cols_w := min(914.0, avail_w)
		cols.style.size = {ui_px(cols_w, 1.0), ui_children_sum(1.0)}
		cols.style.direction = .X
		cols.style.align = {.Start, .Start}
		cols.style.gap = avail_w >= 914.0 ? 44.0 : 24.0
	}
	ui_push_parent(&sh.ui, cols)

	// ---- Left Column: App Entry Cards (`218x128`, r=6, unit=8) + Global Things ----
	lcol := ui_make_box_s(&sh.ui, "##home_lcol", {})
	if narrow_stack {
		lcol.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	} else if avail_w >= 914.0 {
		lcol.style.size = {ui_px(446.0, 1.0), ui_children_sum(1.0)}
	} else {
		lcol.style.size = {ui_grow(446.0 / 870.0, 0.0), ui_children_sum(1.0)}
	}
	lcol.style.direction = .Y
	lcol.style.gap = 0.0
	ui_push_parent(&sh.ui, lcol)

	// Two App Entry Tiles (`Coding` & `Show me around`: `218x128`, gap `10`, radius `6`)
	stack_tiles := avail_w < 340.0
	tiles := ui_make_box_s(&sh.ui, "##home_tiles", {})
	tiles.style.size = {ui_pct(1.0, 0.0), stack_tiles ? ui_children_sum(1.0) : ui_px(128.0, 1.0)}
	tiles.style.direction = stack_tiles ? .Y : .X
	tiles.style.gap = 10.0
	ui_push_parent(&sh.ui, tiles)

	sh.glyph_coding = Pixel_Glyph_Draw{is_coding = true, unit = 8.0}
	sh.glyph_around = Pixel_Glyph_Draw{is_coding = false, unit = 8.0}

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

	build_home_app_tile(sh, store, "##tile_coding", shell_tr(sh, .Common_Coding), coding_sub, &sh.glyph_coding, true, stack_tiles)
	build_home_app_tile(sh, store, "##tile_around", shell_tr(sh, .Home_Show_Around), shell_tr(sh, .Home_Tour_Subtitle), &sh.glyph_around, false, stack_tiles)
	ui_pop_parent(&sh.ui) // tiles

	_ = ui_vspacer(&sh.ui, "##home_tiles_sp", 22.0)

	// Global Things (`home.overview`)
	build_home_global_things_section(sh, store)

	ui_pop_parent(&sh.ui) // lcol

	// ---- Right Column: Model Providers (`424dp`, shared D3 provider row, radius `6`) ----
	rcol := ui_make_box_s(&sh.ui, "##home_rcol", {})
	if narrow_stack {
		rcol.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	} else if avail_w >= 914.0 {
		rcol.style.size = {ui_px(424.0, 1.0), ui_children_sum(1.0)}
	} else {
		rcol.style.size = {ui_grow(424.0 / 870.0, 0.0), ui_children_sum(1.0)}
	}
	rcol.style.direction = .Y
	rcol.style.gap = 0.0
	ui_push_parent(&sh.ui, rcol)

	build_providers_list_section(sh, store, "##home_prov", show_header = true, show_section_heading = false, card_radius = 6.0, card_bg = sh.theme.background)

	ui_pop_parent(&sh.ui) // rcol
	ui_pop_parent(&sh.ui) // cols
	ui_pop_parent(&sh.ui) // scroll
}

@(private)
build_home_global_things_section :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	home_st := proto.store_topic_status(store, .Home_Overview)
	sec := ui_make_box_s(&sh.ui, "##home_global_sec", {})
	sec.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	sec.style.direction = .Y
	sec.style.gap = 0.0
	ui_push_parent(&sh.ui, sec)

	// Header row: `Global` (weight 600, `text_color`) + `8dp` gap + count right next to it
	hdr := ui_make_box_s(&sh.ui, "##home_global_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(18.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	ht := ui_make_box_s(&sh.ui, "##home_global_title", {.Draw_Text, .No_Touchy})
	ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Common_Global))
	ht.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
	ht.style.font = {size_dp = 11.5, weight = 600}
	ht.style.text_color = sh.theme.text_color

	if store.connected && store.hello_valid &&
	   (proto.store_topic_showable(store, .Home_Overview) || (home_st == .Failed && len(store.home_things) > 0)) &&
	   store.home_things_state == .Normal {
		cnt := ui_make_box_s(&sh.ui, "##home_global_cnt", {.Draw_Text, .No_Touchy})
		cnt.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Home_Things_Count_One, .Home_Things_Count_Other, len(store.home_things)))
		cnt.style.size = {ui_text_sz(0, 1.0), ui_px(18.0, 1.0)}
		cnt.style.font = {size_dp = 10.5}
		cnt.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui) // hdr

	_ = ui_vspacer(&sh.ui, "##home_global_sp", 8.0)

	if !store.connected || !store.hello_valid {
		build_home_status_card(sh, store, "##home_global_disc", shell_tr(sh, .Status_Not_Connected), "", false, {})
		ui_pop_parent(&sh.ui)
		return
	}

	if proto.store_topic_waiting(store, .Home_Overview) {
		build_home_status_card(sh, store, "##home_global_load", shell_tr(sh, .Common_Loading), "", false, {})
		ui_pop_parent(&sh.ui)
		return
	}

	if home_st == .Failed {
		err_msg := proto.store_topic_error(store, .Home_Overview)
		build_home_status_card(sh, store, "##home_global_err", shell_tr(sh, .Home_Load_Failed), err_msg, true, {.Home_Overview})
		if len(store.home_things) == 0 {
			ui_pop_parent(&sh.ui)
			return
		}
		_ = ui_vspacer(&sh.ui, "##home_global_err_sp", 8.0)
	}

	if store.home_things_state == .Unavailable {
		card := ui_make_box_s(&sh.ui, "##home_global_unavail", {.Draw_Background, .Draw_Border})
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.align = {.Start, .Start}
		card.style.padding = {14.0, 12.0, 14.0, 12.0}
		card.style.gap = 8.0
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = sh.theme.background
		card.style.border_color = sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)

		ut := ui_make_box_s(&sh.ui, "##home_global_unavail_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		ut.text = ui_frame_string(&sh.ui, shell_tr(sh, .Home_Global_No_Access))
		ut.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		ut.style.font = {size_dp = 11.0}
		ut.style.text_color = sh.theme.text_muted_color

		cb := ui_button(&sh.ui, &sh.theme, "##home_global_unavail_cl", shell_tr(sh, .Classic_Open), .App_Window, .Secondary, .Small)
		if cb.clicked {
			open_in_classic(sh, store, proto.route_home())
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
		return
	}

	if len(store.home_things) == 0 {
		build_home_status_card(sh, store, "##home_global_empty", shell_tr(sh, .Home_Global_Empty), "", false, {})
		ui_pop_parent(&sh.ui)
		return
	}

	// Real Global Things list card (radius `6` per D5)
	_ = ui_card_begin(&sh.ui, &sh.theme, "##home_global_list", radius = 6.0, bg = sh.theme.background)
	n_things := len(store.home_things)
	for thing, i in store.home_things {
		is_last := i == n_things - 1
		_ = ui_card_row_begin(&sh.ui, &sh.theme, fmt.tprintf("##home_gt_%d", i), 36.0, show_bottom_divider = !is_last, fixed_height = true, direction = .X, pad_y = 0.0, gap = 8.0)

		dot := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##home_gt_d_%d", i)
		dot.style.size = {ui_px(7.0, 1.0), ui_px(7.0, 1.0)}
		dot.style.border_radius = {3.5, 3.5, 3.5, 3.5}
		if thing.status == "unavailable" {
			dot.style.background_color = sh.theme.status_red
		} else if thing.status == "blocked" {
			dot.style.background_color = sh.theme.status_yellow
		} else {
			dot.style.background_color = sh.theme.status_green
		}

		lbl := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##home_gt_t_%d", i)
		lbl.text = ui_frame_string(&sh.ui, len(thing.title) > 0 ? thing.title : thing.kind)
		lbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		lbl.style.font = {size_dp = 11.5, weight = 400}
		lbl.style.text_color = sh.theme.text_color

		if thing.status == "unavailable" {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##home_gt_st_%d", i), shell_tr(sh, .Common_Unavailable), .Red)
		}
		ui_card_row_end(&sh.ui)
	}

	ui_card_end(&sh.ui) // list_card
	ui_pop_parent(&sh.ui) // sec
}

@(private)
build_home_status_card :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	id: string,
	title: string,
	detail: string,
	show_retry: bool,
	retry_topics: proto.Topic_Set,
) {
	_ = store
	card := ui_make_box_s(&sh.ui, id, {.Draw_Background, .Draw_Border})
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.align = {.Start, .Start}
	card.style.padding = {14.0, 12.0, 14.0, 12.0}
	card.style.gap = 6.0
	card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	card.style.background_color = sh.theme.background
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	t := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##t", id)
	t.text = ui_frame_string(&sh.ui, title)
	t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	t.style.font = {size_dp = 11.0, weight = show_retry ? 600 : 400}
	t.style.text_color = show_retry ? sh.theme.text_color : sh.theme.text_muted_color

	if len(detail) > 0 {
		d := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##d", id)
		d.text = ui_frame_string(&sh.ui, detail)
		d.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		d.style.font = {size_dp = 10.0}
		d.style.text_color = sh.theme.text_muted_color
	}

	if show_retry && retry_topics != {} {
		rb := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s##retry", id), shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
		if rb.clicked {
			for tk in proto.Topic_Kind {
				if tk in retry_topics {
					shell_request_topic_retry(sh, tk)
				}
			}
		}
	}
	ui_pop_parent(&sh.ui)
}

@(private)
build_home_app_tile :: proc(sh: ^Shell, store: ^proto.Stream_Store, id, title, desc: string, gd: ^Pixel_Glyph_Draw, is_coding: bool, full_width: bool) {
	t := ui_make_box_s(&sh.ui, id, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border})
	t.role = .Button
	t.aria.label = ui_frame_string(&sh.ui, title)
	if len(desc) > 0 {
		t.aria.value_text = ui_frame_string(&sh.ui, desc)
	}
	t.style.size = {full_width ? ui_pct(1.0, 0.0) : ui_grow(1.0, 0.0), ui_px(128.0, 1.0)}
	t.style.direction = .Y
	t.style.align = {.Start, .Space_Between}
	t.style.padding = {16.0, 16.0, 16.0, 16.0}
	t.style.border_radius = {6.0, 6.0, 6.0, 6.0}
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
	gb.style.size = {ui_px(is_coding ? 72.0 : 40.0, 1.0), ui_px(40.0, 1.0)}
	gb.custom_draw = pixel_glyph_custom_draw
	gb.custom_user = gd

	txt := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##tb", id)
	txt.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	txt.style.direction = .Y
	txt.style.gap = 2.0
	ui_push_parent(&sh.ui, txt)
	t1 := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##t1", id)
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
