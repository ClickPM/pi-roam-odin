package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 6: Settings Center (`80%` High-Readability Glass, `layer 1003`),
// Account Modal (`layer 1002` — Profile, Preferences, Keyboard Shortcuts, Sign-ins),
// and Plugins Page (Classic fallback card until S2 connects real `settings.overview`).

Settings_Section :: enum u8 {
	Providers = 0,
	Appearance,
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
	ws := len(store.active_session_id) > 0 ? store.active_session_id : store.root_workspace
	if len(ws) > 0 {
		return proto.route_settings(ws)
	}
	return proto.route_home()
}

// ============================================================================
// Board 6A: Settings Center (`80%` Frosted Glass Modal, `layer = 1003`)
// ============================================================================

build_settings_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_SETTINGS)
	defer ui_pop_layer(&sh.ui)

	mw := min(1000.0, max(640.0, sh.win_w - 120.0))
	mh := min(676.0, max(440.0, sh.win_h - 110.0))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}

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

	// ---- Left Grouped Navigation (`216dp`) ----
	nav := ui_make_box_s(&sh.ui, "##set_nav", {.Clip, .Scroll_Y})
	nav.style.size = {ui_px(216.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .Y
	nav.style.padding = {8.0, 14.0, 8.0, 12.0}
	nav.style.gap = 2.0
	ui_push_parent(&sh.ui, nav)

	nh := ui_make_box_s(&sh.ui, "##set_nav_h", {.Draw_Text, .No_Touchy})
	nh.icon = .Settings; nh.icon_size = 15.0; nh.icon_color = sh.theme.text_color
	nh.text = ui_frame_string(&sh.ui, shell_tr(sh, .Settings_Title))
	nh.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
	nh.style.padding = {8.0, 0, 8.0, 4.0}
	nh.style.font = {size_dp = 12.5, weight = 600}
	nh.style.text_color = sh.theme.text_color

	Nav_Item :: struct { sec: Settings_Section, has_grp: bool, grp_key: I18n_Key, ic: Icon_Kind, lbl_key: I18n_Key }
	items := [?]Nav_Item{
		{.Providers, true, .Settings_Group_Model_Agent, .Cpu, .Settings_Nav_Model_Providers},
		{.Appearance, false, .Common_Close, .Palette, .Account_Preferences_Appearance},
		{.Defaults, false, .Common_Close, .Sliders, .Settings_Nav_Session_Defaults},
		{.Agents_Skills, true, .Settings_Group_Prompts_Extensions, .File_Text, .Settings_Nav_Agents_Skills},
		{.Mcp_Servers, false, .Common_Close, .Plug, .Settings_Nav_Mcp_Servers},
		{.Coding_Tools, false, .Common_Close, .Wrench, .Settings_Nav_Coding_Tools},
		{.Device, true, .Settings_Group_Environment_Security, .Laptop, .Common_This_Device},
		{.Vault, false, .Common_Close, .Key_Round, .Settings_Nav_Vault_Backup},
	}
	for it, i in items {
		if it.has_grp {
			// Match Settings nav item `8dp` left padding so section headers align optically (`M-39`)
			_ = ui_section_heading(&sh.ui, &sh.theme, fmt.tprintf("##sng_%d", i), shell_tr(sh, it.grp_key), 8.0)
		}
		on := sh.settings_section == it.sec
		lbl := shell_tr(sh, it.lbl_key)
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##sn_%d", i)
		r.role = .Option
		r.aria.label = ui_frame_string(&sh.ui, lbl)
		r.aria.selected = on
		r.icon = it.ic
		r.icon_size = 14.0
		r.icon_color = on ? sh.theme.accent_color : sh.theme.text_muted_color
		r.text = ui_frame_string(&sh.ui, lbl)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		r.style.padding = {8.0, 0, 8.0, 0}
		r.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		r.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
		r.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.12) : (s.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{})
		r.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.settings_section = it.sec
			sh.effects.dirty = true
		}
	}

	nsp := ui_make_box_s(&sh.ui, "##set_nsp", {.No_Touchy})
	nsp.style.size = {ui_px(1.0), ui_grow(1.0, 0.0)}

	acc_b := ui_button(&sh.ui, &sh.theme, "##set_go_acc", shell_tr(sh, .Window_Account_Preferences), .User, .Ghost, .Default)
	if acc_b.clicked {
		open_account_modal(sh, store, now_s)
		sh.effects.dirty = true
	}
	plg_b := ui_button(&sh.ui, &sh.theme, "##set_go_plg", shell_tr(sh, .Plugins_Title), .Puzzle, .Ghost, .Default)
	if plg_b.clicked {
		navigate_to_route(sh, store, proto.route_plugins())
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // nav

	_ = ui_divider(&sh.ui, &sh.theme, "##set_vdiv", false, true)

	// ---- Right Form Panel ----
	body := ui_make_box_s(&sh.ui, "##set_body", {})
	body.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	body.style.direction = .Y
	body.style.padding = {0, 0, 0, 8.0} // Breathing inset so bottom scroll edge never hard-cuts against modal border (`W-18`)
	ui_push_parent(&sh.ui, body)

	bh := ui_make_box_s(&sh.ui, "##set_bhdr", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(48.0, 1.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = {24.0, 0, 16.0, 0}
	ui_push_parent(&sh.ui, bh)
	sec_title_keys := [Settings_Section]I18n_Key{
		.Providers     = .Settings_Nav_Model_Providers,
		.Appearance    = .Account_Preferences_Appearance,
		.Defaults      = .Settings_Nav_Session_Defaults,
		.Agents_Skills = .Settings_Nav_Agents_Skills,
		.Mcp_Servers   = .Settings_Nav_Mcp_Servers,
		.Coding_Tools  = .Settings_Nav_Coding_Tools,
		.Device        = .Common_This_Device,
		.Vault         = .Settings_Nav_Vault_Backup,
	}
	sec_title := shell_tr(sh, sec_title_keys[sh.settings_section])
	bt := ui_make_box_s(&sh.ui, "##set_btitle", {.Draw_Text, .No_Touchy})
	bt.text = ui_frame_string(&sh.ui, sec_title)
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(26.0)}
	bt.style.font = {size_dp = 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##set_close", .X, shell_tr(sh, .Common_Close), 28.0)
	if xsig.clicked {
		close_settings(sh, store)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // bh

	_ = ui_scroll_begin(&sh.ui, "##set_scroll", {24.0, 4.0, 24.0, 24.0}, 8.0)
	if sh.settings_section == .Appearance {
		build_settings_appearance_form(sh, store, now_s)
	} else {
		target := settings_target_route(store)
		fb_body := sh.settings_section == .Vault ? shell_tr_fmt(sh, .Classic_Vault_Backup_Note, {{key = "shortcut", value = "F5"}}) : shell_tr(sh, .Classic_Fallback_Body)
		fb_prefix := fmt.tprintf("##set_fb_%d", int(sh.settings_section))
		build_classic_fallback_card(sh, store, fb_prefix, sec_title, fb_body, target, fill_height = false)
	}
	ui_scroll_end(&sh.ui)

	ui_pop_parent(&sh.ui) // body
	ui_pop_parent(&sh.ui) // panel
}

@(private)
build_settings_appearance_form :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// 1. OS Translucent Backdrop Material Selector (platform-filtered so Windows hides Vibrancy & macOS hides Mica! `M-27`, `W-18`)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##app_bd_h", shell_tr(sh, .Settings_Appearance_Backdrop_Material))
	bd_row := ui_make_box_s(&sh.ui, "##app_bd_row", {})
	bd_row.style.size = {ui_pct(1.0, 0.0), ui_px(32.0)}
	bd_row.style.direction = .X
	bd_row.style.align = {.Start, .Center}
	bd_row.style.gap = 8.0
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
		sig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##app_bd_%d", bi), lbl, on ? .Check : .Layers, on ? .Primary : .Secondary, .Default, on)
		if sig.clicked {
			sh.backdrop = b.k
			emit_page_msg(sh, proto.build_page_backdrop(b.k))
			shell_show_toast(sh, shell_tr_fmt(sh, .Status_Backdrop_Changed, {{key = "name", value = lbl}}), now_s)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)

	// 2. All Built-In Palettes Swatch Grid
	pal_cnt := fmt.tprintf("%d", len(sh.catalog.palettes))
	_ = ui_section_heading(&sh.ui, &sh.theme, "##app_pal_h", shell_tr_fmt(sh, .Settings_Appearance_Palettes_Count, {{key = "count", value = pal_cnt}}))
	cols := 4
	total := len(sh.catalog.palettes)
	rows := (total + cols - 1) / cols
	for ri in 0 ..< rows {
		prow := ui_make_box_f(&sh.ui, {}, "##pal_gr_%d", ri)
		prow.style.size = {ui_pct(1.0, 0.0), ui_px(54.0, 1.0)}
		prow.style.direction = .X
		prow.style.gap = 8.0
		ui_push_parent(&sh.ui, prow)
		for ci in 0 ..< cols {
			idx := ri * cols + ci
			if idx >= total {
				sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pal_sp_%d_%d", ri, ci)
				sp.style.size = {ui_grow(1.0, 0.0), ui_px(54.0)}
				continue
			}
			pal := sh.catalog.palettes[idx]
			on := pal.id == sh.theme.id
			card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border}, "##pal_sw_%d", idx)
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
			sbar := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pal_sb_%d", idx)
			sbar.style.size = {ui_pct(1.0, 0.0), ui_px(12.0)}
			sbar.style.direction = .X
			sbar.style.align = {.Start, .Center}
			sbar.style.gap = 4.0
			ui_push_parent(&sh.ui, sbar)
			for sc, sci in ([3]Color{pal.surface_color, pal.accent_color, pal.foreground}) {
				dot := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##pal_d_%d_%d", idx, sci)
				dot.style.size = {ui_px(sci == 0 ? 22.0 : 12.0), ui_px(9.0)}
				dot.style.border_radius = {2.5, 2.5, 2.5, 2.5}
				dot.style.background_color = sc
				dot.style.border_color = pal.divider_color
				dot.style.border_width = 1.0
			}
			ui_pop_parent(&sh.ui)
			nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pal_nm_%d", idx)
			nm.text = ui_frame_string(&sh.ui, pal.name)
			nm.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
			nm.style.font = {size_dp = 10.0, weight = on ? 600 : 400}
			nm.style.text_color = pal.text_color
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui)
	}
}

// ============================================================================
// Board 6B: Account Modal (`Profile`, `Preferences`, `Keyboard shortcuts`, `Sign-ins`)
// ============================================================================

build_account_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	ui_push_layer(&sh.ui, LAYER_MODAL)
	defer ui_pop_layer(&sh.ui)

	mw := min(980.0, max(620.0, sh.win_w - 140.0))
	mh := min(650.0, max(420.0, sh.win_h - 120.0))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}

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

	// Left Nav (`210dp`)
	nav := ui_make_box_s(&sh.ui, "##acc_nav", {})
	nav.style.size = {ui_px(210.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .Y
	nav.style.padding = {10.0, 14.0, 10.0, 12.0}
	nav.style.gap = 3.0
	ui_push_parent(&sh.ui, nav)

	pro := ui_make_box_s(&sh.ui, "##acc_head", {})
	pro.style.size = {ui_pct(1.0, 0.0), ui_px(38.0)}
	pro.style.direction = .X
	pro.style.align = {.Start, .Center}
	pro.style.gap = 10.0
	ui_push_parent(&sh.ui, pro)

	av := ui_make_box_s(&sh.ui, "##acc_av", {.Draw_Background, .No_Touchy})
	av.icon = .User
	av.icon_size = 15.0
	av.icon_color = sh.theme.text_color
	av.style.size = {ui_px(30.0, 1.0), ui_px(30.0, 1.0)}
	av.style.border_radius = {15.0, 15.0, 15.0, 15.0}
	av.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.12)

	un := ui_make_box_s(&sh.ui, "##acc_un", {.Draw_Text, .No_Touchy})
	un.text = ui_frame_string(&sh.ui, shell_tr(sh, .Account_Nav_You))
	un.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	un.style.font = {size_dp = 14.0, weight = 600}
	un.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	acc_items := [?]struct{ s: Account_Section, ic: Icon_Kind, key: I18n_Key }{
		{.Profile, .User, .Account_Nav_Profile},
		{.Preferences, .Settings, .Account_Nav_Prefs},
		{.Shortcuts, .Keyboard, .Account_Nav_Keys},
		{.Signins, .Key_Round, .Account_Nav_Signins},
	}
	for it, i in acc_items {
		on := sh.account_section == it.s
		lbl := shell_tr(sh, it.key)
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##an_%d", i)
		r.role = .Option
		r.aria.label = ui_frame_string(&sh.ui, lbl)
		r.aria.selected = on
		r.icon = it.ic; r.icon_size = 14.0; r.icon_color = on ? sh.theme.accent_color : sh.theme.text_muted_color
		r.text = ui_frame_string(&sh.ui, lbl)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
		r.style.padding = {8.0, 0, 8.0, 0}
		r.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		r.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
		r.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.12) : (s.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{})
		r.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.account_section = it.s
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // nav

	_ = ui_divider(&sh.ui, &sh.theme, "##acc_vdiv", false, true)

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

	bh := ui_make_box_s(&sh.ui, "##acc_bh", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(48.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = {24.0, 0, 16.0, 0}
	ui_push_parent(&sh.ui, bh)
	bt := ui_make_box_s(&sh.ui, "##acc_bt", {.Draw_Text, .No_Touchy})
	bt.text = ui_frame_string(&sh.ui, sec_title)
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(24.0)}
	bt.style.font = {size_dp = 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##acc_x", .X, shell_tr(sh, .Common_Close), 28.0)
	if xsig.clicked {
		close_account_modal(sh, store)
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	_ = ui_scroll_begin(&sh.ui, "##acc_scroll", {24.0, 4.0, 24.0, 24.0}, 4.0)
	if sh.account_section == .Shortcuts {
		// Only shortcuts actually handled by `shell_handle_key` (no dead bindings, no fake Reset buttons).
		Shortcut_Row :: struct { label_key: I18n_Key, chord: string }
		keys := [?]Shortcut_Row{
			{.Palette_Title, "⌘K"},
			{.Rail_New_Session, "⌘N"},
			{.Rail_Hide, "⌘B"},
			{.Rail_Open_Settings, "⌘,"},
			{.Window_Engine_Toggle, "F5"},
			{.Common_Close, "Esc"},
			{.Inbox_Next_Request, "J"},
			{.Inbox_Previous_Request, "K"},
		}
		for k, ki in keys {
			row := ui_make_box_f(&sh.ui, {}, "##ak_%d", ki)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(38.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.gap = 8.0
			ui_push_parent(&sh.ui, row)
			l := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##akl_%d", ki)
			l.text = ui_frame_string(&sh.ui, shell_tr(sh, k.label_key))
			l.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
			l.style.font = {size_dp = 11.5}
			l.style.text_color = sh.theme.text_color
			_ = ui_kbd_chip(&sh.ui, &sh.theme, fmt.tprintf("##akk_%d", ki), format_shortcut(store.host_ctx.platform, k.chord))
			ui_pop_parent(&sh.ui)
			_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##akd_%d", ki), true, true)
		}
	} else {
		base_route := len(store.route) > 0 ? store.route : proto.route_home()
		acc_route := proto.route_with_account_modal(base_route)
		fb_prefix := fmt.tprintf("##acc_fb_%d", int(sh.account_section))
		build_classic_fallback_card(sh, store, fb_prefix, sec_title, shell_tr(sh, .Classic_Fallback_Body), acc_route, fill_height = false)
	}
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Board 6C: Plugins Page (Classic fallback until S2 connects `settings.overview`)
// ============================================================================

build_plugins_page_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = now_s
	build_classic_fallback_card(
		sh,
		store,
		"##plug_fb",
		shell_tr(sh, .Plugins_Title),
		shell_tr(sh, .Classic_Fallback_Body),
		proto.route_plugins(),
	)
}
