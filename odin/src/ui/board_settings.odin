package pi_odin_ui

import "core:fmt"
import "core:strings"
import proto "../proto"

// Board 6: Settings Center (`80%` High-Readability Glass, `layer 1003`),
// Account Modal (`layer 1002` — Profile, Preferences, Keyboard Shortcuts, Sign-ins),
// and live Plugins Page (`settings.overview`, toggle/apply RPCs, self-disable confirmation).

Settings_Section :: enum u8 {
	Providers = 0,
	Defaults,
	Agents_Skills,
	Mcp_Servers,
	Coding_Tools,
	Device,
	Vault,
}

Account_Section :: enum u8 {
	Profile = 0,
	Preferences,
	Shortcuts,
	Signins,
}

@(private)
settings_target_route :: proc(store: ^proto.Stream_Store) -> string {
	if len(store.root_workspace) > 0 {
		return proto.route_settings(store.root_workspace)
	}
	return proto.route_home()
}

// ============================================================================
// Board 6A: Settings Center (`80%` Frosted Glass Modal, `layer = 1003`)
// ============================================================================

build_settings_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_SETTINGS)
	defer ui_pop_layer(&sh.ui)

	max_mw := max(240.0, sh.win_w - 24.0)
	max_mh := max(200.0, sh.win_h - 24.0)
	mw := min(max_mw, min(1000.0, max(640.0, sh.win_w - 120.0)))
	mh := min(max_mh, min(676.0, max(440.0, sh.win_h - 110.0)))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}
	compact_nav := sh.win_w < 620.0

	// Full-viewport transparent `.Mouse_Sink` blocks background hover & click-through (`W-NEW-01`)
	scrim := ui_make_box_s(&sh.ui, "###UI__SettingsScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(sh.win_w, 1.0), ui_px(sh.win_h, 1.0)}
	_ = ui_signal_from_box(&sh.ui, scrim)

	if sh.ui.mouse_pressed[1] && !rect_contains(mrect, sh.ui.mouse) {
		sh.ui.active_key = {}
		close_settings(sh, store)
		sh.effects.dirty = true
		return
	}

	panel := ui_make_box_s(&sh.ui, "###UI__SettingsDialog", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Title))
	panel.float_pos = {mx, my}
	panel.style.size = {ui_px(mw, 1.0), ui_px(mh, 1.0)}
	panel.style.direction = .X
	panel.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	panel.style.border_color = sh.theme.divider_color
	panel.style.border_width = 1.0
	// `0.45` scrim drawn strictly AFTER `.Capture` inside `emit_box_subtree`
	panel.style.scrim_color = Color{0, 0, 0, 0.45}
	panel.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, 0.35}}
	// High-readability dense-form frosted glass: `max(bg_opacity, 0.80)`
	glass_a := max(sh.theme.background_opacity, 0.80)
	ui_set_backdrop_blur(&sh.ui, panel, sh.theme.surface_color, MENU_BLUR_SIGMA_DP, glass_a)
	panel.first_time_touched = sh.modal_open_time_s
	_ = ui_popup_reveal(&sh.ui, panel, Vec2{0.5, 0.5}, is_modal = true, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, panel)

	// ---- Left Grouped Navigation (`212dp` total including 1dp right divider so body starts at `432dp`) ----
	nav := ui_make_box_s(&sh.ui, "##set_nav", {})
	nav.style.size = {ui_px(compact_nav ? 52.0 : 212.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .X
	ui_push_parent(&sh.ui, nav)

	nav_sc := ui_make_box_s(&sh.ui, "##set_nav_sc", {.Clip, .Scroll_Y})
	nav_sc.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	nav_sc.style.direction = .Y
	nav_sc.style.align = {compact_nav ? .Center : .Start, .Start}
	nav_sc.style.padding = compact_nav ? [4]f32{6.0, 6.0, 6.0, 6.0} : [4]f32{8.0, 12.0, 8.0, 12.0}
	nav_sc.style.gap = compact_nav ? 2.0 : 0.0
	ui_push_parent(&sh.ui, nav_sc)

	if compact_nav {
		nh := ui_make_box_s(&sh.ui, "##set_nav_h", {.No_Touchy})
		nh.icon = .Settings; nh.icon_size = 16.0; nh.icon_color = sh.theme.text_color
		nh.style.size = {ui_px(36.0, 1.0), ui_px(24.0, 1.0)}
	} else {
		nh := ui_make_box_s(&sh.ui, "##set_nav_h", {.No_Touchy})
		nh.style.size = {ui_pct(1.0, 0.0), ui_px(25.0, 1.0)}
		nh.style.direction = .X
		nh.style.align = {.Start, .Center}
		nh.style.padding = {8.0, 0.0, 8.0, 0.0}
		nh.style.gap = 8.0
		ui_push_parent(&sh.ui, nh)
		nh_ic := ui_make_box_s(&sh.ui, "##set_nav_hic", {.No_Touchy})
		nh_ic.icon = .Settings; nh_ic.icon_size = 15.0; nh_ic.icon_color = sh.theme.text_color
		nh_ic.style.size = {ui_px(15.0, 1.0), ui_px(15.0, 1.0)}
		nh_lbl := ui_make_box_s(&sh.ui, "##set_nav_hlbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
		nh_lbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Title))
		nh_lbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0, 1.0)}
		nh_lbl.style.font = {size_dp = 12.5, weight = 600}
		nh_lbl.style.text_color = sh.theme.text_color
		nh_lbl.style.text_align = .Center_Left
		ui_pop_parent(&sh.ui)
	}

	Nav_Item :: struct { sec: Settings_Section, has_grp: bool, grp_key: I18n_Key, ic: Icon_Kind, lbl_key: I18n_Key }
	items := [?]Nav_Item{
		{.Providers, true, .Settings_Group_Model_Agent, .Cpu, .Settings_Nav_Model_Providers},
		{.Defaults, false, .Common_Close, .Sliders, .Settings_Nav_Session_Defaults},
		{.Agents_Skills, true, .Settings_Group_Prompts_Extensions, .File_Text, .Settings_Nav_Agents_Skills},
		{.Mcp_Servers, false, .Common_Close, .Plug, .Settings_Nav_Mcp_Servers},
		{.Coding_Tools, true, .Settings_Group_Tools, .Wrench, .Settings_Nav_Coding_Tools},
		{.Device, true, .Settings_Group_Environment_Security, .Laptop, .Common_This_Device},
		{.Vault, false, .Common_Close, .Key_Round, .Settings_Nav_Vault_Backup},
	}
	for it, i in items {
		if it.has_grp && !compact_nav {
			_ = ui_nav_group_heading(&sh.ui, &sh.theme, fmt.tprintf("##sng_%d", i), shell_tr(sh, it.grp_key))
		}
		on := sh.settings_section == it.sec
		s := ui_nav_row(&sh.ui, &sh.theme, fmt.tprintf("##sn_%d", i), it.ic, shell_tr(sh, it.lbl_key), on, compact_nav)
		if s.clicked {
			sh.settings_section = it.sec
			sh.effects.dirty = true
		}
	}

	nsp := ui_make_box_s(&sh.ui, "##set_nsp", {.No_Touchy})
	nsp.style.size = {ui_px(1.0), ui_grow(1.0, 0.0)}

	acc_b := ui_nav_row(&sh.ui, &sh.theme, "##set_go_acc", .User, shell_tr(sh, .Settings_Nav_Your_Settings), false, compact_nav, .Button)
	if acc_b.clicked {
		sh.account_section = .Preferences
		open_account_modal(sh, store, now_s)
		sh.effects.dirty = true
	}
	plg_b := ui_nav_row(&sh.ui, &sh.theme, "##set_go_plg", .Puzzle, shell_tr(sh, .Plugins_Title), false, compact_nav, .Button)
	if plg_b.clicked {
		navigate_to_route(sh, store, proto.route_plugins())
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // nav_sc

	_ = ui_divider(&sh.ui, &sh.theme, "##set_vdiv", false, true)
	ui_pop_parent(&sh.ui) // nav

	// ---- Right Form Panel ----
	body := ui_make_box_s(&sh.ui, "##set_body", {})
	body.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	body.style.direction = .Y
	ui_push_parent(&sh.ui, body)

	body_pad_x: f32 = compact_nav ? 14.0 : 24.0
	bh := ui_make_box_s(&sh.ui, "##set_bhdr", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(compact_nav ? 42.0 : 52.0, 1.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = compact_nav ? [4]f32{body_pad_x, 0, 12.0, 0} : [4]f32{body_pad_x, 14.0, 12.0, 10.0}
	ui_push_parent(&sh.ui, bh)
	sec_title_keys := [Settings_Section]I18n_Key{
		.Providers     = .Settings_Nav_Model_Providers,
		.Defaults      = .Settings_Nav_Session_Defaults,
		.Agents_Skills = .Settings_Nav_Agents_Skills,
		.Mcp_Servers   = .Settings_Nav_Mcp_Servers,
		.Coding_Tools  = .Settings_Nav_Coding_Tools,
		.Device        = .Common_This_Device,
		.Vault         = .Settings_Nav_Vault_Backup,
	}
	sec_title := shell_tr(sh, sec_title_keys[sh.settings_section])
	bt := ui_make_box_s(&sh.ui, "##set_btitle", {.Draw_Text, .Text_Truncate, .No_Touchy})
	bt.text = ui_frame_string(&sh.ui, sec_title)
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(26.0)}
	bt.style.font = {size_dp = compact_nav ? 14.0 : 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##set_close", .X, shell_tr(sh, .Common_Close), 28.0)
	if xsig.clicked {
		close_settings(sh, store)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // bh

	_ = ui_scroll_begin(&sh.ui, "##set_scroll", {body_pad_x, 0.0, body_pad_x, compact_nav ? 16.0 : 24.0}, 0.0)
	if sh.settings_section == .Providers {
		build_providers_list_section(sh, store, "##set_prov", show_header = false, show_section_heading = true, card_radius = 8.0, top_offset_when_no_heading = compact_nav ? 12.0 : 38.0)
	} else {
		_ = ui_vspacer(&sh.ui, "##set_fb_top", compact_nav ? 4.0 : 30.0)
		target := settings_target_route(store)
		fb_body := sh.settings_section == .Vault ? shell_tr_fmt(sh, .Classic_Vault_Backup_Note, {{key = "shortcut", value = "F5"}}) : shell_tr(sh, .Classic_Fallback_Body)
		fb_prefix := fmt.tprintf("##set_fb_%d", int(sh.settings_section))
		build_classic_fallback_card(sh, store, fb_prefix, sec_title, fb_body, target, fill_height = false)
	}
	ui_scroll_end(&sh.ui)

	ui_pop_parent(&sh.ui) // body
	ui_pop_parent(&sh.ui) // panel
}

// Shared Model Providers view used by BOTH Home right column and Settings Center -> Model Providers (M3/D3).
build_providers_list_section :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	id_prefix: string,
	show_header: bool,
	show_section_heading: bool = false,
	card_radius: f32 = 8.0,
	top_offset_when_no_heading: f32 = 0.0,
	card_bg: Color = {},
) {
	st := proto.store_topic_status(store, .Settings_Overview)
	prov_route := settings_target_route(store)

	sec := ui_make_box_f(&sh.ui, {}, "%s##sec", id_prefix)
	sec.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	sec.style.direction = .Y
	sec.style.gap = 0.0
	ui_push_parent(&sh.ui, sec)

	if show_header {
		ht := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "%s##hdr", id_prefix)
		ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Nav_Model_Providers))
		ht.style.size = {ui_pct(1.0, 0.0), ui_px(23.0, 1.0)}
		ht.style.font = {size_dp = 12.5, weight = 600}
		ht.style.text_color = sh.theme.text_color
		_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##hdr_sp", id_prefix), 12.0)
	}

	if !store.connected || !store.hello_valid {
		if !show_header && top_offset_when_no_heading > 0.0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##top_sp", id_prefix), top_offset_when_no_heading)
		}
		build_settings_status_card(sh, store, fmt.tprintf("%s##disc", id_prefix), shell_tr(sh, .Status_Not_Connected), "", false, {}, "", card_radius, card_bg)
		ui_pop_parent(&sh.ui)
		return
	}

	if proto.store_topic_waiting(store, .Settings_Overview) {
		if !show_header && top_offset_when_no_heading > 0.0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##top_sp", id_prefix), top_offset_when_no_heading)
		}
		build_settings_status_card(sh, store, fmt.tprintf("%s##load", id_prefix), shell_tr(sh, .Common_Loading), "", false, {}, "", card_radius, card_bg)
		ui_pop_parent(&sh.ui)
		return
	}

	if st == .Failed {
		if !show_header && top_offset_when_no_heading > 0.0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##top_sp", id_prefix), top_offset_when_no_heading)
		}
		err_msg := proto.store_topic_error(store, .Settings_Overview)
		build_settings_status_card(sh, store, fmt.tprintf("%s##err", id_prefix), shell_tr(sh, .Settings_Load_Failed), err_msg, true, {.Settings_Overview}, "", card_radius, card_bg)
		if !store.settings_has_providers || len(store.settings_providers) == 0 {
			ui_pop_parent(&sh.ui)
			return
		}
		_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##err_sp", id_prefix), 8.0)
	}

	if !store.settings_has_providers {
		if !show_header && top_offset_when_no_heading > 0.0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##top_sp", id_prefix), top_offset_when_no_heading)
		}
		build_settings_status_card(sh, store, fmt.tprintf("%s##noacc", id_prefix), shell_tr(sh, .Settings_Providers_No_Access), "", false, {}, prov_route, card_radius, card_bg)
		ui_pop_parent(&sh.ui)
		return
	}

	if len(store.settings_providers) == 0 {
		if !show_header && top_offset_when_no_heading > 0.0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("%s##top_sp", id_prefix), top_offset_when_no_heading)
		}
		build_settings_status_card(sh, store, fmt.tprintf("%s##empty", id_prefix), shell_tr(sh, .Settings_Providers_Empty), shell_tr(sh, .Settings_Providers_Classic_Hint), false, {}, prov_route, card_radius, card_bg)
		ui_pop_parent(&sh.ui)
		return
	}

	if show_section_heading {
		_ = ui_group_heading(&sh.ui, &sh.theme, fmt.tprintf("%s##sec_h", id_prefix), shell_tr(sh, .Settings_Providers_Section))
	}

	// Real Model Providers list using shared card & row widgets (D3)
	_ = ui_card_begin(&sh.ui, &sh.theme, fmt.tprintf("%s##list", id_prefix), radius = card_radius, bg = card_bg)
	n_prov := len(store.settings_providers)
	for p, pi in store.settings_providers {
		is_last := pi == n_prov - 1
		disp_name := len(p.name) > 0 ? p.name : p.id
		_ = ui_card_row_begin(&sh.ui, &sh.theme, fmt.tprintf("%s##prow_%d", id_prefix, pi), is_last ? 48.0 : 49.0, show_bottom_divider = !is_last, fixed_height = false, direction = .X, pad_y = 7.0, gap = 12.0)

		ic := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .No_Touchy}, "%s##pic_%d", id_prefix, pi)
		ic.text = ui_frame_string(&sh.ui, user_avatar_initial(disp_name))
		ic.style.size = {ui_px(26.0, 1.0), ui_px(26.0, 1.0)}
		ic.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		ic.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10)
		ic.style.font = {size_dp = 11.5, weight = 600}
		ic.style.text_color = sh.theme.text_color
		ic.style.text_align = .Center

		info := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##pinfo_%d", id_prefix, pi)
		info.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
		info.style.direction = .Y
		info.style.gap = 1.0
		ui_push_parent(&sh.ui, info)

		nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##pnm_%d", id_prefix, pi)
		nm.text = ui_frame_string(&sh.ui, disp_name)
		nm.style.size = {ui_pct(1.0, 0.0), ui_px(17.0, 1.0)}
		nm.style.font = {size_dp = 11.5, weight = 400}
		nm.style.text_color = sh.theme.text_color

		if p.models_count > 0 {
			mc := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##pmc_%d", id_prefix, pi)
			mc.text = ui_frame_string(&sh.ui, shell_tr_count(sh, .Home_Provider_Models_Count_One, .Home_Provider_Models_Count_Other, p.models_count))
			mc.style.size = {ui_pct(1.0, 0.0), ui_px(16.0, 1.0)}
			mc.style.font = {size_dp = 10.0}
			mc.style.text_color = sh.theme.text_muted_color
		}
		ui_pop_parent(&sh.ui) // info

		// Only show login status badge when backend explicitly reported it; never guess.
		switch p.status {
		case .Signed_In:
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("%s##pst_%d", id_prefix, pi), shell_tr(sh, .Home_Provider_Status_Signed_In), .Green)
		case .Sign_In_Again:
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("%s##pst_%d", id_prefix, pi), shell_tr(sh, .Home_Provider_Status_Sign_In_Again), .Yellow)
		case .Unknown:
		}

		ui_card_row_end(&sh.ui)
	}
	ui_card_end(&sh.ui)

	// Classic link for adding/signing in providers
	foot := ui_make_box_f(&sh.ui, {}, "%s##pfoot", id_prefix)
	foot.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	foot.style.direction = .X
	foot.style.align = {.Start, .Center}
	foot.style.padding = {2.0, 10.0, 2.0, 0.0}
	foot.style.gap = 8.0
	ui_push_parent(&sh.ui, foot)

	hint := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##phint", id_prefix)
	hint.text = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Providers_Classic_Hint))
	hint.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	hint.style.font = {size_dp = 10.5}
	hint.style.text_color = sh.theme.text_muted_color

	cl := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s##pcl", id_prefix), shell_tr(sh, .Classic_Open), .App_Window, .Secondary, .Small)
	if cl.clicked {
		open_in_classic(sh, store, prov_route)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // foot
	ui_pop_parent(&sh.ui) // sec
}

@(private)
build_settings_status_card :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	id: string,
	title: string,
	detail: string,
	show_retry: bool,
	retry_topics: proto.Topic_Set,
	classic_route: string,
	radius: f32 = 8.0,
	bg: Color = {},
) {
	flags := UI_Box_Flags{.Draw_Border}
	if bg.a > 0.001 do flags += {.Draw_Background}
	card := ui_make_box_s(&sh.ui, id, flags)
	card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	card.style.direction = .Y
	card.style.align = {.Start, .Start}
	card.style.padding = {14.0, 12.0, 14.0, 12.0}
	card.style.gap = 8.0
	card.style.border_radius = {radius, radius, radius, radius}
	card.style.background_color = bg
	card.style.border_color = sh.theme.hairline_color
	card.style.border_width = 1.0
	ui_push_parent(&sh.ui, card)

	t := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##t", id)
	t.text = ui_frame_string(&sh.ui, title)
	t.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	t.style.font = {size_dp = 11.5, weight = show_retry ? 600 : 400}
	t.style.text_color = show_retry ? sh.theme.text_color : sh.theme.text_muted_color

	if len(detail) > 0 {
		d := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##d", id)
		d.text = ui_frame_string(&sh.ui, detail)
		d.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		d.style.font = {size_dp = 10.5}
		d.style.text_color = sh.theme.text_muted_color
	}

	if show_retry || len(classic_route) > 0 {
		acts := ui_make_box_f(&sh.ui, {}, "%s##acts", id)
		acts.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		acts.style.direction = .X
		acts.style.align = {.Start, .Center}
		acts.style.gap = 8.0
		ui_push_parent(&sh.ui, acts)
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
		if len(classic_route) > 0 {
			cb := ui_button(&sh.ui, &sh.theme, fmt.tprintf("%s##classic", id), shell_tr(sh, .Classic_Open), .App_Window, .Secondary, .Small)
			if cb.clicked {
				open_in_classic(sh, store, classic_route)
				sh.effects.dirty = true
			}
		}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui)
}

@(private)
build_appearance_palettes_grid :: proc(sh: ^Shell, id_prefix: string, now_s: f64) {
	pal_cnt := fmt.tprintf("%d", len(sh.catalog.palettes))
	_ = ui_group_heading(&sh.ui, &sh.theme, fmt.tprintf("%s##pal_h", id_prefix), shell_tr_fmt(sh, .Settings_Appearance_Palettes_Count, {{key = "count", value = pal_cnt}}))
	grid := ui_make_box_f(&sh.ui, {}, "%s##pal_grid", id_prefix)
	grid.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	grid.style.direction = .Y
	grid.style.gap = 8.0
	ui_push_parent(&sh.ui, grid)
	cols := sh.win_w < 620.0 ? 2 : 4
	total := len(sh.catalog.palettes)
	rows := (total + cols - 1) / cols
	for ri in 0 ..< rows {
		prow := ui_make_box_f(&sh.ui, {}, "%s##pal_gr_%d", id_prefix, ri)
		prow.style.size = {ui_pct(1.0, 0.0), ui_px(54.0, 1.0)}
		prow.style.direction = .X
		prow.style.gap = 8.0
		ui_push_parent(&sh.ui, prow)
		for ci in 0 ..< cols {
			idx := ri * cols + ci
			if idx >= total {
				sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##pal_sp_%d_%d", id_prefix, ri, ci)
				sp.style.size = {ui_grow(1.0, 0.0), ui_px(54.0)}
				continue
			}
			pal := sh.catalog.palettes[idx]
			on := pal.id == sh.theme.id
			card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border}, "%s##pal_sw_%d", id_prefix, idx)
			card.role = .Button
			card.aria.label = ui_frame_string(&sh.ui, pal.name)
			card.aria.selected = on
			card.style.size = {ui_grow(1.0, 0.0), ui_px(54.0, 1.0)}
			card.style.direction = .Y
			card.style.padding = {8.0, 7.0, 8.0, 6.0}
			card.style.gap = 5.0
			card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			card.style.background_color = pal.background
			card.style.border_color = on ? sh.theme.accent_color : sh.theme.divider_color
			card.style.border_width = on ? 1.8 : 1.0
			card.style.cursor = .Pointer
			sig := ui_signal_from_box(&sh.ui, card)
			if sig.clicked {
				shell_apply_theme(sh, pal)
				shell_show_toast(sh, shell_tr_fmt(sh, .Status_Theme_Changed, {{key = "name", value = pal.name}}), now_s)
			}
			ui_push_parent(&sh.ui, card)
			// Mini swatch color bar with crisp `1px` border so surface swatch stays distinct from matching card bg (`M-16`)
			sbar := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##pal_sb_%d", id_prefix, idx)
			sbar.style.size = {ui_pct(1.0, 0.0), ui_px(12.0)}
			sbar.style.direction = .X
			sbar.style.align = {.Start, .Center}
			sbar.style.gap = 4.0
			ui_push_parent(&sh.ui, sbar)
			for sc, sci in ([3]Color{pal.surface_color, pal.accent_color, pal.foreground}) {
				dot := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "%s##pal_d_%d_%d", id_prefix, idx, sci)
				dot.style.size = {ui_px(sci == 0 ? 22.0 : 12.0), ui_px(9.0)}
				dot.style.border_radius = {2.5, 2.5, 2.5, 2.5}
				dot.style.background_color = sc
				dot.style.border_color = pal.divider_color
				dot.style.border_width = 1.0
			}
			ui_pop_parent(&sh.ui)
			nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##pal_nm_%d", id_prefix, idx)
			nm.text = ui_frame_string(&sh.ui, pal.name)
			nm.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
			nm.style.font = {size_dp = 10.0, weight = on ? 600 : 400}
			nm.style.text_color = pal.text_color
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui) // grid
}

// ============================================================================
// Board 6B: Account Modal (`Profile`, `Preferences`, `Keyboard shortcuts`, `Sign-ins`)
// ============================================================================

build_account_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_MODAL)
	defer ui_pop_layer(&sh.ui)

	max_mw := max(240.0, sh.win_w - 24.0)
	max_mh := max(200.0, sh.win_h - 24.0)
	mw := min(max_mw, min(1000.0, max(640.0, sh.win_w - 120.0)))
	mh := min(max_mh, min(676.0, max(440.0, sh.win_h - 110.0)))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}
	compact_nav := sh.win_w < 620.0

	// Full-viewport transparent `.Mouse_Sink` blocks background hover & click-through (`W-NEW-01`)
	scrim := ui_make_box_s(&sh.ui, "###UI__AccountScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(sh.win_w, 1.0), ui_px(sh.win_h, 1.0)}
	_ = ui_signal_from_box(&sh.ui, scrim)

	if sh.ui.mouse_pressed[1] && !rect_contains(mrect, sh.ui.mouse) {
		sh.ui.active_key = {}
		close_account_modal(sh, store)
		sh.effects.dirty = true
		return
	}

	panel := ui_make_box_s(&sh.ui, "###UI__AccountModal", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Window_Account_Preferences))
	panel.float_pos = {mx, my}
	panel.style.size = {ui_px(mw, 1.0), ui_px(mh, 1.0)}
	panel.style.direction = .X
	panel.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	panel.style.border_color = sh.theme.divider_color
	panel.style.border_width = 1.0
	panel.style.scrim_color = Color{0, 0, 0, 0.45}
	panel.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, 0.35}}
	ui_set_backdrop_blur(&sh.ui, panel, sh.theme.surface_color, MENU_BLUR_SIGMA_DP, max(sh.theme.background_opacity, 0.78))
	panel.first_time_touched = sh.modal_open_time_s
	_ = ui_popup_reveal(&sh.ui, panel, Vec2{0.5, 0.5}, is_modal = true, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, panel)

	// Left Nav (`212dp` total including 1dp right divider so body starts at `432dp`)
	nav := ui_make_box_s(&sh.ui, "##acc_nav", {})
	nav.style.size = {ui_px(compact_nav ? 52.0 : 212.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .X
	ui_push_parent(&sh.ui, nav)

	nav_sc := ui_make_box_s(&sh.ui, "##acc_nav_sc", {.Clip, .Scroll_Y})
	nav_sc.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	nav_sc.style.direction = .Y
	nav_sc.style.align = {compact_nav ? .Center : .Start, .Start}
	nav_sc.style.padding = compact_nav ? [4]f32{6.0, 10.0, 6.0, 10.0} : [4]f32{8.0, 12.0, 8.0, 12.0}
	nav_sc.style.gap = compact_nav ? 4.0 : 0.0
	ui_push_parent(&sh.ui, nav_sc)

	trimmed_user := strings.trim_space(store.user_name)
	pro := ui_make_box_s(&sh.ui, "##acc_head", {})
	pro.style.size = {ui_pct(1.0, 0.0), ui_px(compact_nav ? 34.0 : 38.0, 1.0)}
	pro.style.direction = .X
	pro.style.align = {compact_nav ? .Center : .Start, .Center}
	pro.style.padding = compact_nav ? [4]f32{0, 0, 0, 0} : [4]f32{8.0, 2.0, 8.0, 4.0}
	pro.style.gap = compact_nav ? 0.0 : 10.0
	ui_push_parent(&sh.ui, pro)

	if len(trimmed_user) > 0 {
		av := ui_make_box_s(&sh.ui, "##acc_av", {.Draw_Background, .Draw_Text, .No_Touchy})
		av.text = ui_frame_string(&sh.ui, user_avatar_initial(trimmed_user))
		av.style.size = {ui_px(32.0, 1.0), ui_px(32.0, 1.0)}
		av.style.border_radius = {16.0, 16.0, 16.0, 16.0}
		av.style.background_color = COLOR_PI_DOT_SKY
		av.style.font = {size_dp = 14.0, weight = 600}
		av.style.text_color = Color{0.03, 0.06, 0.10, 1.0}
		av.style.text_align = .Center

		if !compact_nav {
			un := ui_make_box_s(&sh.ui, "##acc_un", {.Draw_Text, .Text_Truncate, .No_Touchy})
			un.text = ui_frame_string(&sh.ui, trimmed_user)
			un.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
			un.style.font = {size_dp = 14.0, weight = 600}
			un.style.text_color = sh.theme.text_color
		}
	} else {
		av := ui_make_box_s(&sh.ui, "##acc_av", {.Draw_Background, .No_Touchy})
		av.icon = .User
		av.icon_size = 15.0
		av.icon_color = sh.theme.text_color
		av.style.size = {ui_px(32.0, 1.0), ui_px(32.0, 1.0)}
		av.style.border_radius = {16.0, 16.0, 16.0, 16.0}
		av.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.12)

		if !compact_nav {
			un := ui_make_box_s(&sh.ui, "##acc_un", {.Draw_Text, .No_Touchy})
			un.text = ui_frame_string(&sh.ui, shell_tr(sh, .Account_Nav_You))
			un.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
			un.style.font = {size_dp = 14.0, weight = 600}
			un.style.text_color = sh.theme.text_color
		}
	}
	ui_pop_parent(&sh.ui)

	Acc_Nav_Item :: struct {
		s:       Account_Section,
		has_grp: bool,
		grp_key: I18n_Key,
		ic:      Icon_Kind,
		key:     I18n_Key,
	}
	acc_items := [?]Acc_Nav_Item{
		{.Profile, true, .Account_Nav_You, .User, .Account_Nav_Profile},
		{.Preferences, true, .Account_Nav_Yours, .Settings, .Account_Nav_Prefs},
		{.Shortcuts, false, .Common_Close, .Keyboard, .Account_Nav_Keys},
		{.Signins, true, .Account_Nav_Security, .Key_Round, .Account_Nav_Signins},
	}
	for it, i in acc_items {
		if it.has_grp && !compact_nav {
			_ = ui_nav_group_heading(&sh.ui, &sh.theme, fmt.tprintf("##ang_%d", i), shell_tr(sh, it.grp_key))
		}
		on := sh.account_section == it.s
		s := ui_nav_row(&sh.ui, &sh.theme, fmt.tprintf("##an_%d", i), it.ic, shell_tr(sh, it.key), on, compact_nav)
		if s.clicked {
			sh.account_section = it.s
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // nav_sc

	_ = ui_divider(&sh.ui, &sh.theme, "##acc_vdiv", false, true)
	ui_pop_parent(&sh.ui) // nav

	// Right Panel
	body := ui_make_box_s(&sh.ui, "##acc_body", {})
	body.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	body.style.direction = .Y
	ui_push_parent(&sh.ui, body)

	sec_keys := [Account_Section]I18n_Key{
		.Profile     = .Account_Nav_Profile,
		.Preferences = .Account_Nav_Prefs,
		.Shortcuts   = .Account_Nav_Keys,
		.Signins     = .Account_Nav_Signins,
	}
	sec_title := shell_tr(sh, sec_keys[sh.account_section])

	body_pad_x: f32 = compact_nav ? 14.0 : 24.0
	bh := ui_make_box_s(&sh.ui, "##acc_bh", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(compact_nav ? 42.0 : 52.0, 1.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = compact_nav ? [4]f32{body_pad_x, 0, 12.0, 0} : [4]f32{body_pad_x, 14.0, 12.0, 10.0}
	ui_push_parent(&sh.ui, bh)
	bt := ui_make_box_s(&sh.ui, "##acc_bt", {.Draw_Text, .Text_Truncate, .No_Touchy})
	bt.text = ui_frame_string(&sh.ui, sec_title)
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(24.0)}
	bt.style.font = {size_dp = compact_nav ? 14.0 : 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##acc_x", .X, shell_tr(sh, .Common_Close), 28.0)
	if xsig.clicked {
		close_account_modal(sh, store)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	scroll_pad_b: f32 = compact_nav ? 16.0 : 24.0
	_ = ui_scroll_begin(&sh.ui, "##acc_scroll", {body_pad_x, 0.0, body_pad_x, scroll_pad_b}, 0.0)
	if sh.account_section == .Preferences {
		build_account_preferences_form(sh, store, now_s, mw - (compact_nav ? 52.0 : 212.0))
	} else if sh.account_section == .Shortcuts {
		build_account_shortcuts_page(sh, store)
	} else {
		_ = ui_vspacer(&sh.ui, "##acc_fb_top", compact_nav ? 4.0 : 30.0)
		base_route := len(store.route) > 0 ? store.route : proto.route_home()
		acc_route := proto.route_with_account_modal(base_route)
		fb_prefix := fmt.tprintf("##acc_fb_%d", int(sh.account_section))
		build_classic_fallback_card(sh, store, fb_prefix, sec_title, shell_tr(sh, .Classic_Fallback_Body), acc_route, fill_height = false)
	}
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

// B9/D3: Keyboard shortcuts page (`AccountKeys.dc.html`): grouped by Coding, Panes, Window,
// driven directly from `SHORTCUT_TABLE`, exact 40dp row pitch (including 1dp hairline).
@(private)
build_account_shortcuts_page :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	Group_Spec :: struct {
		grp:   Shortcut_Group,
		title: I18n_Key,
	}
	groups := [3]Group_Spec{
		{.Coding, .Common_Coding},
		{.Panes, .Account_Keys_Group_Panes},
		{.Window, .Account_Keys_Group_Window},
	}
	plat := store.host_ctx.platform

	for gs, gi in groups {
		_ = ui_group_heading(&sh.ui, &sh.theme, fmt.tprintf("##akg_h_%d", gi), shell_tr(sh, gs.title))
		_ = ui_card_begin(&sh.ui, &sh.theme, fmt.tprintf("##akg_c_%d", gi), radius = 8.0)

		total_in_grp := 0
		for cmd in Shortcut_Command {
			ent := shortcut_entry(cmd)
			if ent.show_in_keys_page && ent.group == gs.grp {
				total_in_grp += 1
			}
		}

		shown := 0
		for cmd in Shortcut_Command {
			ent := shortcut_entry(cmd)
			if !ent.show_in_keys_page || ent.group != gs.grp do continue
			is_last := shown == total_in_grp - 1
			shown += 1

			_ = ui_card_row_begin(&sh.ui, &sh.theme, fmt.tprintf("##ak_%d", int(cmd)), 40.0, show_bottom_divider = !is_last, fixed_height = true, direction = .X, pad_y = 7.0, gap = 12.0)

			l := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##akl_%d", int(cmd))
			l.text = ui_frame_string(&sh.ui, shell_tr(sh, ent.label_key))
			l.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			l.style.font = {size_dp = 11.5}
			l.style.text_color = sh.theme.text_color

			caps := ui_make_box_f(&sh.ui, {.No_Touchy}, "##akc_%d", int(cmd))
			caps.style.size = {ui_children_sum(1.0), ui_px(20.0, 1.0)}
			caps.style.direction = .X
			caps.style.align = {.End, .Center}
			caps.style.gap = 3.0
			ui_push_parent(&sh.ui, caps)

			c1, c2, two := shortcut_format_keycaps(plat, cmd)
			_ = ui_kbd_chip(&sh.ui, &sh.theme, fmt.tprintf("##akk_%d_1", int(cmd)), c1)
			if two {
				_ = ui_kbd_chip(&sh.ui, &sh.theme, fmt.tprintf("##akk_%d_2", int(cmd)), c2)
			}
			ui_pop_parent(&sh.ui) // caps
			ui_card_row_end(&sh.ui)
		}
		ui_card_end(&sh.ui)
	}

	// Footer hint + Classic Mode link for customizing or resetting shortcuts
	base_route := len(store.route) > 0 ? store.route : proto.route_home()
	acc_route := proto.route_with_account_modal(base_route)
	foot := ui_make_box_s(&sh.ui, "##acc_keys_foot", {})
	foot.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	foot.style.direction = .X
	foot.style.align = {.Start, .Center}
	foot.style.padding = {2.0, 12.0, 2.0, 0.0}
	foot.style.gap = 10.0
	ui_push_parent(&sh.ui, foot)

	hint := ui_make_box_s(&sh.ui, "##acc_keys_hint", {.Draw_Text, .Text_Wrap, .No_Touchy})
	hint.text = ui_frame_string(&sh.ui, shell_tr(sh, .Account_Keys_Classic_Hint))
	hint.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
	hint.style.font = {size_dp = 10.5}
	hint.style.text_color = sh.theme.text_muted_color

	cl := ui_button(&sh.ui, &sh.theme, "##acc_keys_classic", shell_tr(sh, .Classic_Open), .App_Window, .Secondary, .Small)
	if cl.clicked {
		open_in_classic(sh, store, acc_route)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // foot
}

// B10 + C8 + D3: Account Preferences — Featured Appearance theme cards (`202–304`),
// OS Backdrop Material card (`314`, `44dp`), Language card (`172dp` dropdown), followed by full palette grid.
@(private)
build_account_preferences_form :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64, body_w: f32) {
	compact_nav := sh.win_w < 620.0
	stack_bd := compact_nav || body_w < 460.0

	// 1. Featured Appearance themes (4 cards matching `AccountPreferences.dc.html`, 202..304)
	_ = ui_group_heading(&sh.ui, &sh.theme, "##acc_pref_app_h", shell_tr(sh, .Account_Preferences_Appearance))
	Featured_Theme :: struct {
		id:        string,
		label_key: I18n_Key,
	}
	featured := [?]Featured_Theme{
		{"default_dark", .Account_Preferences_Theme_Default_Dark},
		{"merino_dark", .Account_Preferences_Theme_Merino_Dark},
		{"default_light", .Account_Preferences_Theme_Default_Light},
		{"merino_light", .Account_Preferences_Theme_Merino_Light},
	}
	feat_cols := compact_nav ? 2 : 4
	feat_rows := (len(featured) + feat_cols - 1) / feat_cols
	for fri in 0 ..< feat_rows {
		if fri > 0 {
			_ = ui_vspacer(&sh.ui, fmt.tprintf("##acc_pref_feat_sp_%d", fri), 10.0)
		}
		frow := ui_make_box_f(&sh.ui, {}, "##acc_pref_feat_%d", fri)
		frow.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		frow.style.direction = .X
		frow.style.gap = 10.0
		ui_push_parent(&sh.ui, frow)
		for fci in 0 ..< feat_cols {
			fi := fri * feat_cols + fci
			if fi >= len(featured) do continue
			ft := featured[fi]
			pal, found := theme_catalog_find(&sh.catalog, ft.id)
			if !found do continue
			on := pal.id == sh.theme.id
			disp_lbl := shell_tr(sh, ft.label_key)
			card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border}, "##acc_feat_%d", fi)
			card.role = .Button
			card.aria.label = ui_frame_string(&sh.ui, disp_lbl)
			card.aria.selected = on
			card.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
			card.style.direction = .Y
			card.style.padding = {6.0, 6.0, 6.0, 6.0}
			card.style.gap = 0.0
			card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			card.style.border_color = on ? sh.theme.accent_color : sh.theme.hairline_color
			card.style.border_width = on ? 1.5 : 1.0
			card.style.cursor = .Pointer
			sig := ui_signal_from_box(&sh.ui, card)
			card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.04 * card.hot_t)
			if sig.clicked {
				shell_apply_theme(sh, pal)
				shell_show_toast(sh, shell_tr_fmt(sh, .Status_Theme_Changed, {{key = "name", value = disp_lbl}}), now_s)
			}
			ui_push_parent(&sh.ui, card)

			// 64dp color preview block with 3 bars (text ink, surface panel, accent)
			prev := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##acc_fprev_%d", fi)
			prev.style.size = {ui_pct(1.0, 0.0), ui_px(64.0, 1.0)}
			prev.style.direction = .Y
			prev.style.padding = {9.0, 9.0, 9.0, 9.0}
			prev.style.gap = 7.0
			prev.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			prev.style.background_color = pal.background
			prev.style.border_color = Color{0.5, 0.5, 0.5, 0.25}
			prev.style.border_width = 1.0
			ui_push_parent(&sh.ui, prev)

			b1 := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##acc_fb1_%d", fi)
			b1.style.size = {ui_pct(0.45, 0.0), ui_px(5.0, 1.0)}
			b1.style.border_radius = {2.0, 2.0, 2.0, 2.0}
			b1.style.background_color = pal.text_color

			b2 := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##acc_fb2_%d", fi)
			b2.style.size = {ui_pct(0.75, 0.0), ui_px(5.0, 1.0)}
			b2.style.border_radius = {2.0, 2.0, 2.0, 2.0}
			b2.style.background_color = pal.surface_color
			b2.style.border_color = Color{0.5, 0.5, 0.5, 0.40}
			b2.style.border_width = 0.5

			b3 := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##acc_fb3_%d", fi)
			b3.style.size = {ui_pct(0.28, 0.0), ui_px(8.0, 1.0)}
			b3.style.border_radius = {2.0, 2.0, 2.0, 2.0}
			b3.style.background_color = pal.accent_color
			ui_pop_parent(&sh.ui) // prev

			// Label + right checkmark when selected (`26dp` high, weight 400 per D3)
			lrow := ui_make_box_f(&sh.ui, {.No_Touchy}, "##acc_flr_%d", fi)
			lrow.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			lrow.style.direction = .X
			lrow.style.align = {.Start, .Center}
			lrow.style.padding = {3.0, 6.0, 3.0, 1.0}
			lrow.style.gap = 4.0
			ui_push_parent(&sh.ui, lrow)

			nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##acc_fnm_%d", fi)
			nm.text = ui_frame_string(&sh.ui, disp_lbl)
			nm.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
			nm.style.font = {size_dp = 11.0, weight = 400}
			nm.style.text_color = sh.theme.text_color

			if on {
				chk := ui_make_box_f(&sh.ui, {.No_Touchy}, "##acc_fchk_%d", fi)
				chk.icon = .Check
				chk.icon_size = 13.0
				chk.icon_color = sh.theme.text_color
				chk.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			}
			ui_pop_parent(&sh.ui) // lrow
			ui_pop_parent(&sh.ui) // card
		}
		ui_pop_parent(&sh.ui)
	}

	_ = ui_vspacer(&sh.ui, "##acc_pref_bd_sp", 10.0)

	// 2. OS Translucent Backdrop Material card (top at `314`, height `44dp` when wide)
	_ = ui_card_begin(&sh.ui, &sh.theme, "##app_bd_card", radius = 8.0)
	_ = ui_card_row_begin(&sh.ui, &sh.theme, "##app_bd_inner", 44.0, show_bottom_divider = false, fixed_height = !stack_bd, direction = stack_bd ? .Y : .X, pad_y = stack_bd ? 8.0 : 0.0, gap = stack_bd ? 8.0 : 12.0)

	bd_head := ui_make_box_s(&sh.ui, "##app_bd_head", {.No_Touchy})
	bd_head.style.size = {stack_bd ? ui_pct(1.0, 0.0) : ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	bd_head.style.direction = .X
	bd_head.style.align = {.Start, .Center}
	bd_head.style.gap = 12.0
	ui_push_parent(&sh.ui, bd_head)

	bd_ic := ui_make_box_s(&sh.ui, "##app_bd_ic", {.No_Touchy})
	bd_ic.icon = .Layers
	bd_ic.icon_size = 16.0
	bd_ic.icon_color = sh.theme.text_muted_color
	bd_ic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}

	bd_lbl := ui_make_box_s(&sh.ui, "##app_bd_h", {.Draw_Text, .Text_Truncate, .No_Touchy})
	bd_lbl.text = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Appearance_Backdrop_Material))
	bd_lbl.style.size = {ui_grow(1.0, 0.0), ui_px(18.0)}
	bd_lbl.style.font = {size_dp = 11.5, weight = 400}
	bd_lbl.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui) // bd_head

	bd_row := ui_make_box_s(&sh.ui, "##app_bd_row", {})
	bd_row.style.size = {ui_children_sum(1.0), ui_px(28.0, 1.0)}
	bd_row.style.direction = .X
	bd_row.style.align = {.End, .Center}
	bd_row.style.gap = 6.0
	ui_push_parent(&sh.ui, bd_row)
	bds := [?]struct{ k: proto.Backdrop_Kind, key: I18n_Key }{
		{.Mica, .Menu_Backdrop_Mica},
		{.Acrylic, .Menu_Backdrop_Acrylic},
		{.Vibrancy, .Menu_Backdrop_Vibrancy},
		{.None, .Menu_Backdrop_Opaque},
	}
	for b, bi in bds {
		if store.host_ctx.platform == .MacOS && b.k == .Mica do continue
		if store.host_ctx.platform == .Windows && b.k == .Vibrancy do continue
		on := sh.backdrop == b.k
		lbl := shell_tr(sh, b.key)
		btn_sz := (compact_nav || body_w < 560.0) ? Button_Size.Small : Button_Size.Default
		sig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##app_bd_%d", bi), lbl, on ? .Check : .Layers, on ? .Primary : .Secondary, btn_sz, on)
		if sig.clicked {
			sh.backdrop = b.k
			emit_page_msg(sh, proto.build_page_backdrop(b.k))
			shell_show_toast(sh, shell_tr_fmt(sh, .Status_Backdrop_Changed, {{key = "name", value = lbl}}), now_s)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // bd_row
	ui_card_row_end(&sh.ui)
	ui_card_end(&sh.ui) // ##app_bd_card

	// 3. Language and region card (`AccountPreferences.dc.html`: icon + title/hint + `172dp` dropdown)
	_ = ui_group_heading(&sh.ui, &sh.theme, "##acc_pref_reg_h", shell_tr(sh, .Account_Preferences_Region))

	pref_st := proto.store_topic_status(store, .Preferences)
	connected := store.connected && store.hello_valid
	pref_unavailable := connected && pref_st == .Failed
	pref_loading := connected && (pref_st == .Loading || pref_st == .Disconnected)
	lang_disabled := !connected || pref_unavailable || pref_loading || sh.pref_lang_saving

	is_other_lang := len(store.pref_language) > 0 && store.pref_language != "zh-Hans" && store.pref_language != "en"
	lang_label := shell_tr(sh, .Account_Preferences_Language_System)
	if !connected {
		lang_label = shell_tr(sh, .Status_Not_Connected)
	} else if pref_loading {
		lang_label = shell_tr(sh, .Common_Loading)
	} else if pref_unavailable {
		lang_label = shell_tr(sh, .Common_Unavailable)
	} else if store.pref_language == "zh-Hans" {
		lang_label = shell_tr(sh, .Account_Preferences_Language_Zh_Hans)
	} else if store.pref_language == "en" {
		lang_label = shell_tr(sh, .Account_Preferences_Language_En)
	} else if is_other_lang {
		lang_label = shell_tr_fmt(sh, .Account_Preferences_Language_Other, {{key = "code", value = store.pref_language}})
	}

	_ = ui_card_begin(&sh.ui, &sh.theme, "##acc_lang_row", radius = 8.0)
	_ = ui_card_row_begin(&sh.ui, &sh.theme, "##acc_lang_inner", 48.0, show_bottom_divider = false, fixed_height = false, direction = .X, pad_y = 7.0, gap = 12.0)

	lang_ic := ui_make_box_s(&sh.ui, "##acc_lang_ic", {.No_Touchy})
	lang_ic.icon = .Languages
	lang_ic.icon_size = 16.0
	lang_ic.icon_color = sh.theme.text_muted_color
	lang_ic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}

	lcol := ui_make_box_s(&sh.ui, "##acc_lang_lcol", {.No_Touchy})
	lcol.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	lcol.style.direction = .Y
	lcol.style.gap = 1.0
	ui_push_parent(&sh.ui, lcol)

	lt := ui_make_box_s(&sh.ui, "##acc_lang_t", {.Draw_Text, .Text_Truncate, .No_Touchy})
	lt.text = ui_frame_string(&sh.ui, shell_tr(sh, .Account_Preferences_Language))
	lt.style.size = {ui_pct(1.0, 0.0), ui_px(17.0, 1.0)}
	lt.style.font = {size_dp = 11.5, weight = 400}
	lt.style.text_color = sh.theme.text_color

	lh := ui_make_box_s(&sh.ui, "##acc_lang_h", {.Draw_Text, .Text_Wrap, .No_Touchy})
	lh.text = ui_frame_string(&sh.ui, shell_tr(sh, .Account_Preferences_Language_Hint))
	lh.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	lh.style.font = {size_dp = 10.5}
	lh.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui) // lcol

	dd_sig := ui_dropdown_trigger(
		&sh.ui,
		&sh.theme,
		"##acc_lang_dd",
		lang_label,
		.None,
		sh.dropdown.open && sh.dropdown.kind == .Language,
		bare = false,
		disabled = lang_disabled,
		width_dp = compact_nav ? 132.0 : 172.0,
	)
	if dd_sig.clicked && !lang_disabled {
		dropdown_open(&sh.dropdown, .Language, dd_sig.box.rect, sh.win_w, sh.win_h, now_s, store.pref_language, store, &sh.i18n)
		sh.effects.dirty = true
	}
	ui_card_row_end(&sh.ui)
	ui_card_end(&sh.ui) // ##acc_lang_row

	// Unavailable / Failed / Save-error notes
	if pref_unavailable {
		_ = ui_vspacer(&sh.ui, "##acc_lang_unavail_sp", 8.0)
		un_row := ui_make_box_s(&sh.ui, "##acc_lang_unavail", {})
		un_row.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		un_row.style.direction = .X
		un_row.style.align = {.Start, .Center}
		un_row.style.gap = 8.0
		ui_push_parent(&sh.ui, un_row)

		ut := ui_make_box_s(&sh.ui, "##acc_lang_unavail_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		err_detail := proto.store_topic_error(store, .Preferences)
		ut.text = ui_frame_string(&sh.ui, len(err_detail) > 0 ? err_detail : shell_tr(sh, .Account_Preferences_Language_Unavailable))
		ut.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		ut.style.font = {size_dp = 10.5}
		ut.style.text_color = sh.theme.text_muted_color

		rb := ui_button(&sh.ui, &sh.theme, "##acc_lang_retry", shell_tr(sh, .Common_Retry), .Rotate_CCW, .Secondary, .Small)
		if rb.clicked {
			shell_request_topic_retry(sh, .Preferences)
		}
		ui_pop_parent(&sh.ui)
	}

	if len(sh.pref_lang_error) > 0 {
		_ = ui_vspacer(&sh.ui, "##acc_lang_err_sp", 8.0)
		er := ui_make_box_s(&sh.ui, "##acc_lang_err", {.Draw_Background, .Draw_Border})
		er.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		er.style.direction = .Y
		er.style.padding = {10.0, 8.0, 10.0, 8.0}
		er.style.gap = 2.0
		er.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		er.style.background_color = color_with_alpha(sh.theme.danger_color, 0.12)
		er.style.border_color = color_with_alpha(sh.theme.danger_color, 0.35)
		er.style.border_width = 1.0
		ui_push_parent(&sh.ui, er)

		et := ui_make_box_s(&sh.ui, "##acc_lang_err_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		et.text = ui_frame_string(&sh.ui, shell_tr_fmt(sh, .Account_Preferences_Language_Save_Failed, {{key = "message", value = sh.pref_lang_error}}))
		et.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		et.style.font = {size_dp = 10.5, weight = 600}
		et.style.text_color = sh.theme.danger_color
		ui_pop_parent(&sh.ui)
	}

	// 4. Full built-in palette grid below the fold (no divider between Language and Palettes per D3)
	build_appearance_palettes_grid(sh, "##acc_pref", now_s)
}

// ============================================================================
// Board 6C: Live Plugins Page (`settings.overview` + toggle/apply RPCs, M4)
// ============================================================================

@(private)
plugin_state_badge :: proc(sh: ^Shell, st: string) -> (label: string, tone: Pill_Tone, show: bool) {
	switch st {
	case "on_pending":              return shell_tr(sh, .Plugins_State_Turning_On), .Accent, true
	case "off_pending":             return shell_tr(sh, .Plugins_State_Turning_Off), .Yellow, true
	case "changed":                 return shell_tr(sh, .Plugins_State_Changed), .Accent, true
	case "failed":                  return shell_tr(sh, .Plugins_State_Failed), .Red, true
	case "needs_install":           return shell_tr(sh, .Plugins_State_Needs_Install), .Yellow, true
	case "refused", "refused_running": return shell_tr(sh, .Plugins_State_Refused), .Red, true
	case "shadowed":                return shell_tr(sh, .Plugins_State_Shadowed), .Neutral, true
	}
	return "", .Neutral, false
}

build_plugins_page_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	st := proto.store_topic_status(store, .Settings_Overview)
	connected := store.connected && store.hello_valid
	pad_x: f32 = sh.win_w < 560.0 ? 16.0 : 20.0

	scroll := ui_make_box_s(&sh.ui, "##plug_scroll", {.Clip, .Scroll_Y})
	scroll.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	scroll.style.direction = .Y
	scroll.style.align = {.Center, .Start}
	scroll.style.padding = {pad_x, 22.0, pad_x, 40.0}
	ui_push_parent(&sh.ui, scroll)

	col := ui_make_box_s(&sh.ui, "##plug_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {680.0, 0}
	col.style.direction = .Y
	col.style.gap = 0.0
	ui_push_parent(&sh.ui, col)

	// Header (`42dp` high: `40x40` rounded-8 icon tile + `14dp` gap + 2-line title/status + right Classic button)
	hdr := ui_make_box_s(&sh.ui, "##plug_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.gap = 14.0
	ui_push_parent(&sh.ui, hdr)

	hic := ui_make_box_s(&sh.ui, "##plug_hic", {.Draw_Background, .No_Touchy})
	hic.icon = .Puzzle
	hic.icon_size = 24.0
	hic.icon_color = sh.theme.text_color
	hic.style.size = {ui_px(40.0, 1.0), ui_px(40.0, 1.0)}
	hic.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	hic.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)

	htxt := ui_make_box_s(&sh.ui, "##plug_htxt", {.No_Touchy})
	htxt.style.size = {ui_grow(1.0, 0.0), ui_px(42.0, 1.0)}
	htxt.style.direction = .Y
	htxt.style.align = {.Start, .Center}
	htxt.style.gap = 1.0
	ui_push_parent(&sh.ui, htxt)

	ht := ui_make_box_s(&sh.ui, "##plug_title", {.Draw_Text, .Text_Truncate, .No_Touchy})
	ht.text = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Title))
	ht.style.size = {ui_pct(1.0, 0.0), ui_px(24.0, 1.0)}
	ht.style.font = {size_dp = 17.0, weight = 600}
	ht.style.text_color = sh.theme.text_color

	// Always show status line when plugin list is available (pending changes count, applying, or nothing to apply).
	if connected && proto.store_topic_showable(store, .Settings_Overview) && store.settings_has_plugins {
		sub_str: string
		if sh.plugin_applying {
			sub_str = shell_tr(sh, .Plugins_Applying)
		} else if store.settings_pending_apply > 0 {
			sub_str = shell_tr_count(sh, .Plugins_Changes_To_Apply_One, .Plugins_Changes_To_Apply_Other, store.settings_pending_apply)
		} else {
			sub_str = shell_tr(sh, .Plugins_Nothing_To_Apply)
		}
		hs := ui_make_box_s(&sh.ui, "##plug_sub", {.Draw_Text, .Text_Truncate, .No_Touchy})
		hs.text = ui_frame_string(&sh.ui, sub_str)
		hs.style.size = {ui_pct(1.0, 0.0), ui_px(17.0, 1.0)}
		hs.style.font = {size_dp = 11.5}
		hs.style.text_color = sh.theme.text_muted_color
	}
	ui_pop_parent(&sh.ui) // htxt

	// Open in Classic shortcut for installing/updating plugins
	cl_btn := ui_button(&sh.ui, &sh.theme, "##plug_open_classic", shell_tr(sh, .Classic_Open), .App_Window, .Secondary, .Small)
	if cl_btn.clicked {
		open_in_classic(sh, store, proto.route_plugins())
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // hdr

	_ = ui_vspacer(&sh.ui, "##plug_hdr_sp", 16.0)

	// Neutral banner if disconnected mid-Apply (no border, min-h 44, r=6, padding 12 8 8 8)
	banners_shown := 0
	if sh.plugin_apply_disconnected {
		banners_shown += 1
		disc_b := ui_make_box_s(&sh.ui, "##plug_apply_disc", {.Draw_Background})
		disc_b.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		disc_b.style.min_size = {0.0, 44.0}
		disc_b.style.direction = .X
		disc_b.style.align = {.Start, .Center}
		disc_b.style.padding = {12.0, 8.0, 8.0, 8.0}
		disc_b.style.gap = 8.0
		disc_b.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		disc_b.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.08)
		ui_push_parent(&sh.ui, disc_b)
		dt := ui_make_box_s(&sh.ui, "##plug_apply_disc_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		dt.text = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Apply_Disconnected))
		dt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		dt.style.font = {size_dp = 11.0}
		dt.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
	}

	if !connected {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_disc_sp", 8.0)
		build_settings_status_card(sh, store, "##plug_disc", shell_tr(sh, .Status_Not_Connected), "", false, {}, "")
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
		return
	}

	if proto.store_topic_waiting(store, .Settings_Overview) {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_load_sp", 8.0)
		build_settings_status_card(sh, store, "##plug_load", shell_tr(sh, .Common_Loading), "", false, {}, "")
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
		return
	}

	if st == .Failed {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_err_sp", 8.0)
		err_msg := proto.store_topic_error(store, .Settings_Overview)
		build_settings_status_card(sh, store, "##plug_err", shell_tr(sh, .Plugins_Load_Failed), err_msg, true, {.Settings_Overview}, "")
		if !store.settings_has_plugins || len(store.settings_plugins) == 0 {
			ui_pop_parent(&sh.ui)
			ui_pop_parent(&sh.ui)
			return
		}
		banners_shown += 1
	}

	// Non-owner (`plugins` field omitted by server)
	if !store.settings_has_plugins {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_noo_sp", 8.0)
		build_settings_status_card(sh, store, "##plug_no_owner", shell_tr(sh, .Plugins_Owner_Only), "", false, {}, proto.route_plugins())
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
		return
	}

	// Apply banner ONLY when pendingApply > 0 or applying (NO border, accent 0.14, left 16dp Puzzle icon, 28dp button without icon)
	if store.settings_pending_apply > 0 || sh.plugin_applying {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_apply_sp", 8.0)
		banners_shown += 1
		ab := ui_make_box_s(&sh.ui, "##plug_apply_bar", {.Draw_Background})
		ab.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		ab.style.min_size = {0.0, 44.0}
		ab.style.direction = .X
		ab.style.align = {.Start, .Center}
		ab.style.padding = {12.0, 8.0, 8.0, 8.0}
		ab.style.gap = 8.0
		ab.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		ab.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)
		ui_push_parent(&sh.ui, ab)

		aic := ui_make_box_s(&sh.ui, "##plug_apply_ic", {.No_Touchy})
		aic.icon = .Puzzle
		aic.icon_size = 16.0
		aic.icon_color = sh.theme.accent_color
		aic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}

		at := ui_make_box_s(&sh.ui, "##plug_apply_txt", {.Draw_Text, .Text_Wrap, .No_Touchy})
		at.text = ui_frame_string(&sh.ui, sh.plugin_applying ? shell_tr(sh, .Plugins_Applying) : shell_tr_count(sh, .Plugins_Changes_To_Apply_One, .Plugins_Changes_To_Apply_Other, store.settings_pending_apply))
		at.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		at.style.font = {size_dp = 11.5, weight = 600}
		at.style.text_color = sh.theme.text_color

		apply_lbl := sh.plugin_applying ? shell_tr(sh, .Plugins_Applying) : shell_tr_count(sh, .Plugins_Apply_Changes_One, .Plugins_Apply_Changes_Other, store.settings_pending_apply)
		apply_flags: UI_Box_Flags = sh.plugin_applying ? {.Disabled} : {}
		asig := ui_button(&sh.ui, &sh.theme, "##plug_apply_btn", apply_lbl, .None, .Primary, .Default, false, apply_flags)
		if asig.clicked && !sh.plugin_applying {
			shell_apply_plugins(sh, store)
		}
		ui_pop_parent(&sh.ui)
	}

	// Restart notice banner (after Apply succeeded with restartNeeded: true; no border, yellow 0.14)
	if sh.plugin_restart_needed {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_rst_sp", 8.0)
		banners_shown += 1
		rb := ui_make_box_s(&sh.ui, "##plug_restart_notice", {.Draw_Background})
		rb.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		rb.style.min_size = {0.0, 44.0}
		rb.style.direction = .X
		rb.style.align = {.Start, .Center}
		rb.style.padding = {12.0, 8.0, 8.0, 8.0}
		rb.style.gap = 8.0
		rb.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		rb.style.background_color = color_with_alpha(sh.theme.status_yellow, 0.14)
		ui_push_parent(&sh.ui, rb)
		rt := ui_make_box_s(&sh.ui, "##plug_restart_notice_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		rt.text = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Apply_Restart_Notice))
		rt.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		rt.style.font = {size_dp = 11.0}
		rt.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
	}

	// Apply error banner (no border, danger 0.14)
	if len(sh.plugin_apply_error) > 0 {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_aerr_sp", 8.0)
		banners_shown += 1
		eb := ui_make_box_s(&sh.ui, "##plug_apply_err", {.Draw_Background})
		eb.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		eb.style.min_size = {0.0, 44.0}
		eb.style.direction = .X
		eb.style.align = {.Start, .Center}
		eb.style.padding = {12.0, 8.0, 8.0, 8.0}
		eb.style.gap = 8.0
		eb.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		eb.style.background_color = color_with_alpha(sh.theme.danger_color, 0.14)
		ui_push_parent(&sh.ui, eb)
		et := ui_make_box_s(&sh.ui, "##plug_apply_err_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
		et.text = ui_frame_string(&sh.ui, sh.plugin_apply_error)
		et.style.size = {ui_grow(1.0, 0.0), ui_text_sz(0, 1.0)}
		et.style.font = {size_dp = 11.0}
		et.style.text_color = sh.theme.danger_color
		ui_pop_parent(&sh.ui)
	}

	if len(store.settings_plugins) == 0 {
		if banners_shown > 0 do _ = ui_vspacer(&sh.ui, "##plug_emp_sp", 8.0)
		build_settings_status_card(sh, store, "##plug_empty", shell_tr(sh, .Plugins_Empty), "", false, {}, "")
		ui_pop_parent(&sh.ui)
		ui_pop_parent(&sh.ui)
		return
	}

	// Group plugins by `source`: "yours" vs "builtin" (Earendil)
	yours_count := 0
	builtin_count := 0
	for p in store.settings_plugins {
		if p.source == "yours" {
			yours_count += 1
		} else {
			builtin_count += 1
		}
	}

	groups_emitted := 0
	if yours_count > 0 {
		build_plugins_group(sh, store, "##plug_grp_yours", shell_tr(sh, .Plugins_Group_Yours), true, yours_count, now_s)
		groups_emitted += 1
	}
	if builtin_count > 0 {
		if groups_emitted > 0 {
			_ = ui_vspacer(&sh.ui, "##plug_grp_sp_1", 10.0)
		}
		build_plugins_group(sh, store, "##plug_grp_earendil", shell_tr(sh, .Plugins_Group_Earendil), false, builtin_count, now_s)
	}

	ui_pop_parent(&sh.ui) // col
	ui_pop_parent(&sh.ui) // scroll
}

@(private)
build_plugins_group :: proc(sh: ^Shell, store: ^proto.Stream_Store, id_prefix, title: string, is_yours: bool, match_count: int, now_s: f64) {
	_ = ui_group_heading(&sh.ui, &sh.theme, fmt.tprintf("%s##h", id_prefix), title)

	_ = ui_card_begin(&sh.ui, &sh.theme, fmt.tprintf("%s##card", id_prefix), radius = 8.0)

	shown := 0
	for p, pi in store.settings_plugins {
		matches := is_yours ? (p.source == "yours") : (p.source != "yours")
		if !matches do continue
		is_last := shown == match_count - 1
		shown += 1

		_ = ui_card_row_begin(&sh.ui, &sh.theme, fmt.tprintf("%s##row_%d", id_prefix, pi), is_last ? 48.0 : 49.0, show_bottom_divider = !is_last, fixed_height = false, direction = .X, pad_y = 7.0, gap = 12.0)

		// Left `16dp` Puzzle icon (`12` left pad + `16` icon + `12` gap -> text starts at `card.x0 + 40`)
		pic := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##pic_%d", id_prefix, pi)
		pic.icon = .Puzzle
		pic.icon_size = 16.0
		pic.icon_color = sh.theme.text_muted_color
		pic.style.size = {ui_px(16.0, 1.0), ui_px(16.0, 1.0)}

		// Title + optional state badge + locked hint + plugin id + inline error
		left := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##left_%d", id_prefix, pi)
		left.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
		left.style.direction = .Y
		left.style.gap = 1.0
		ui_push_parent(&sh.ui, left)

		trow := ui_make_box_f(&sh.ui, {.No_Touchy}, "%s##trow_%d", id_prefix, pi)
		trow.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		trow.style.direction = .X
		trow.style.align = {.Start, .Center}
		trow.style.gap = 8.0
		ui_push_parent(&sh.ui, trow)

		disp_name := len(p.title) > 0 ? p.title : p.id
		nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##nm_%d", id_prefix, pi)
		nm.text = ui_frame_string(&sh.ui, disp_name)
		nm.style.size = {UI_Size{kind = .Text_Content, strictness = 0.0}, ui_px(17.0, 1.0)}
		nm.style.font = {size_dp = 11.5, weight = 400}
		nm.style.text_color = sh.theme.text_color

		if badge_lbl, badge_tone, has_badge := plugin_state_badge(sh, p.state); has_badge {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("%s##st_%d", id_prefix, pi), badge_lbl, badge_tone)
		}
		if p.locked {
			lock_lbl := p.enabled ? shell_tr(sh, .Common_Always_On) : shell_tr(sh, .Plugins_Locked_Hint)
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("%s##lk_%d", id_prefix, pi), lock_lbl, .Neutral)
		}
		ui_pop_parent(&sh.ui) // trow

		if len(p.id) > 0 && p.id != disp_name {
			pid := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "%s##pid_%d", id_prefix, pi)
			pid.text = ui_frame_string(&sh.ui, p.id)
			pid.style.size = {ui_pct(1.0, 0.0), ui_px(16.0, 1.0)}
			pid.style.font = {size_dp = 10.0, is_mono = true}
			pid.style.text_color = sh.theme.text_muted_color
		}

		// Raw upstream error lines from plugin state (untranslated)
		if len(p.errors) > 0 {
			pe := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##perr_%d", id_prefix, pi)
			pe.text = ui_frame_string(&sh.ui, p.errors)
			pe.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			pe.style.padding = {0, 3.0, 0, 0}
			pe.style.font = {size_dp = 10.0, is_mono = true}
			pe.style.text_color = sh.theme.danger_color
		}

		// Inline toggle refusal / RPC error message for this specific plugin
		if row_err, has_re := sh.plugin_row_errors[p.id]; has_re && len(row_err) > 0 {
			re := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "%s##rerr_%d", id_prefix, pi)
			re.text = ui_frame_string(&sh.ui, row_err)
			re.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
			re.style.padding = {0, 3.0, 0, 0}
			re.style.font = {size_dp = 10.5}
			re.style.text_color = sh.theme.danger_color
		}
		ui_pop_parent(&sh.ui) // left

		// Toggle switch (`32x18`, right edge `12dp` from card right edge; disabled while locked/in-flight/applying/offline)
		is_pending := p.id in sh.plugin_pending_toggles
		sw_disabled := p.locked || is_pending || sh.plugin_applying || !store.connected || !store.hello_valid
		sw_sig := ui_toggle_switch(&sh.ui, &sh.theme, fmt.tprintf("##plug_sw_%s", p.id), p.enabled, disp_name, sw_disabled)
		if sw_sig.clicked && !sw_disabled {
			next_enabled := !p.enabled
			if p.id == "clickpm.odin" && !next_enabled {
				// M4: Confirm before disabling this Remastered plugin (`clickpm.odin`), default focus on Cancel.
				sh.plugin_confirm_disable_self = true
				sh.plugin_confirm_focus_cancel = true
				sh.plugin_confirm_open_time_s = now_s
				sh.effects.dirty = true
			} else {
				shell_toggle_plugin(sh, store, p.id, next_enabled)
			}
		}

		ui_card_row_end(&sh.ui)
	}
	ui_card_end(&sh.ui)
}

// M4: Confirmation modal before disabling `clickpm.odin` (default focus on Cancel).
build_plugin_disable_self_confirm_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	ui_push_layer(&sh.ui, LAYER_MODAL)
	defer ui_pop_layer(&sh.ui)

	mw := min(440.0, max(320.0, sh.win_w - 80.0))
	mh: f32 = 178.0
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}

	scrim := ui_make_box_s(&sh.ui, "###UI__PluginConfirmScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(sh.win_w, 1.0), ui_px(sh.win_h, 1.0)}
	_ = ui_signal_from_box(&sh.ui, scrim)

	if sh.ui.mouse_pressed[1] && !rect_contains(mrect, sh.ui.mouse) {
		sh.ui.active_key = {}
		sh.plugin_confirm_disable_self = false
		sh.effects.dirty = true
		return
	}

	panel := ui_make_box_s(&sh.ui, "###UI__PluginConfirmDialog", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Disable_Self_Title))
	panel.float_pos = {mx, my}
	panel.style.size = {ui_px(mw, 1.0), ui_children_sum(1.0)}
	panel.style.min_size = {mw, mh}
	panel.style.direction = .Y
	panel.style.padding = {20.0, 18.0, 20.0, 18.0}
	panel.style.gap = 12.0
	panel.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	panel.style.border_color = sh.theme.divider_color
	panel.style.border_width = 1.0
	panel.style.scrim_color = Color{0, 0, 0, 0.45}
	panel.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, 0.35}}
	ui_set_backdrop_blur(&sh.ui, panel, sh.theme.surface_color, MENU_BLUR_SIGMA_DP, max(sh.theme.background_opacity, 0.85))
	panel.first_time_touched = sh.plugin_confirm_open_time_s
	_ = ui_popup_reveal(&sh.ui, panel, Vec2{0.5, 0.5}, is_modal = true, duration_s = POPUP_REVEAL_DURATION_S)
	ui_push_parent(&sh.ui, panel)

	tt := ui_make_box_s(&sh.ui, "##plug_cfm_t", {.Draw_Text, .Text_Wrap, .No_Touchy})
	tt.text = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Disable_Self_Title))
	tt.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	tt.style.font = {size_dp = 14.5, weight = 600}
	tt.style.text_color = sh.theme.text_color

	bd := ui_make_box_s(&sh.ui, "##plug_cfm_b", {.Draw_Text, .Text_Wrap, .No_Touchy})
	bd.text = ui_frame_string(&sh.ui, shell_tr(sh, .Plugins_Disable_Self_Body))
	bd.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	bd.style.font = {size_dp = 11.5}
	bd.style.text_color = sh.theme.text_muted_color

	btns := ui_make_box_s(&sh.ui, "##plug_cfm_btns", {})
	btns.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	btns.style.direction = .X
	btns.style.align = {.End, .Center}
	btns.style.gap = 8.0
	ui_push_parent(&sh.ui, btns)

	cancel_sig := ui_button(&sh.ui, &sh.theme, "##plug_cfm_cancel", shell_tr(sh, .Common_Cancel), .None, sh.plugin_confirm_focus_cancel ? .Primary : .Secondary, .Default, sh.plugin_confirm_focus_cancel)
	if cancel_sig.clicked {
		sh.plugin_confirm_disable_self = false
		sh.effects.dirty = true
	}

	confirm_sig := ui_button(&sh.ui, &sh.theme, "##plug_cfm_ok", shell_tr(sh, .Plugins_Disable_Self_Confirm), .None, .Danger, .Default, !sh.plugin_confirm_focus_cancel)
	if confirm_sig.clicked {
		sh.plugin_confirm_disable_self = false
		shell_toggle_plugin(sh, store, "clickpm.odin", false)
		sh.effects.dirty = true
	}

	ui_pop_parent(&sh.ui) // btns
	ui_pop_parent(&sh.ui) // panel
}
