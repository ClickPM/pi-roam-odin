package pi_odin

import "core:c"
import "core:math"
import "core:strings"
import "core:testing"
import a11y "a11y"
import proto "proto"
import ui "ui"

// ============================================================================
// SD-A Design Alignment Verification Suite (A1–A11)
// ============================================================================

@(private)
sda_find_box :: proc(v: ^View, id: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
		if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, id)) {
			return b
		}
	}
	return nil
}

@(private)
sda_click_box :: proc(v: ^View, b: ^ui.UI_Box, t: f64) {
	cx := (b.rect.x0 + b.rect.x1) * 0.5
	cy := (b.rect.y0 + b.rect.y1) * 0.5
	click_at(v, cx, cy, t)
	_ = pi_odin_view_frame(v, t + 0.05)
}

@(private)
sda_make_view :: proc(hs: ^Mock_Host_State, platform: proto.Platform_Kind, w: f32 = 1440.0, h: f32 = 900.0) -> (^Engine, ^View) {
	cb := make_mock_callbacks(hs)
	eng := pi_odin_engine_create(&cb)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = w, height = h, scale = 1.0}
	v := pi_odin_view_create(eng, &desc)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)
	pi_odin_view_focus(v, true)
	host_json := `{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}` if platform == .MacOS else `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`
	pi_odin_view_page_message(v, string_to_str(host_json))
	return eng, v
}

// ----------------------------------------------------------------------------
// A1: Titlebar height & right inset across macOS / Windows (unreceived, normal, fullscreen)
// ----------------------------------------------------------------------------
@(test)
test_sda_a1_titlebar_height_and_right_insets :: proc(t: ^testing.T) {
	mac_ctx := proto.Host_Context{platform = .MacOS, dark = true, received = true}
	win_ctx := proto.Host_Context{platform = .Windows, dark = true, received = true}

	// 1. Unreceived safe areas
	empty_areas := proto.Safe_Areas{}
	testing.expect_value(t, ui.titlebar_compute_height(mac_ctx, empty_areas), f32(38.0))
	testing.expect_value(t, ui.titlebar_compute_height(win_ctx, empty_areas), f32(48.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, mac_ctx, empty_areas), f32(6.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, win_ctx, empty_areas), f32(146.0))

	// 2. Normal safe areas (including B4: macOS native toolbar ending before win_w for Downloads button)
	mac_norm := proto.Safe_Areas{titlebar_x = 76, titlebar_w = 1364, titlebar_h = 52, inset_left = 76, inset_right = 0, received = true}
	mac_downloads := proto.Safe_Areas{titlebar_x = 76, titlebar_w = 1320, titlebar_h = 52, inset_left = 76, inset_right = 0, received = true}
	win_norm_small := proto.Safe_Areas{titlebar_x = 0, titlebar_w = 1302, titlebar_h = 48, inset_right = 138, received = true}
	win_norm_large := proto.Safe_Areas{titlebar_x = 0, titlebar_w = 1280, titlebar_h = 48, inset_right = 160, received = true}
	testing.expect_value(t, ui.titlebar_compute_height(mac_ctx, mac_norm), f32(52.0))
	testing.expect_value(t, ui.titlebar_compute_height(win_ctx, win_norm_small), f32(48.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, mac_ctx, mac_norm), f32(6.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, mac_ctx, mac_downloads), f32(44.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, win_ctx, win_norm_small), f32(146.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, win_ctx, win_norm_large), f32(160.0))

	// 3. Fullscreen (`titlebar_h == 0`): macOS -> 38, Windows -> 48 and drops 146 caption reserve!
	fs_areas := proto.Safe_Areas{titlebar_x = 0, titlebar_w = 0, titlebar_h = 0, inset_right = 0, received = true}
	testing.expect_value(t, ui.titlebar_compute_height(mac_ctx, fs_areas), f32(38.0))
	testing.expect_value(t, ui.titlebar_compute_height(win_ctx, fs_areas), f32(48.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, mac_ctx, fs_areas), f32(6.0))
	testing.expect_value(t, ui.titlebar_compute_right_inset(1440.0, win_ctx, fs_areas), f32(6.0))

	// Live view verification in Windows fullscreen: Account right edge aligns to `1440 - 6 = 1434`, Classic remains clickable.
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .Windows, 1440.0, 900.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	fs_msg := `{"type":"areas","titlebar":{"x":0,"y":0,"w":0,"h":0},"insets":{"top":0,"right":0,"bottom":0,"left":0},"dpr":1.0}`
	pi_odin_view_page_message(v, string_to_str(fs_msg))
	_ = pi_odin_view_frame(v, 1.0)

	testing.expect_value(t, v.shell.titlebar.height_dp, f32(48.0))
	acct := sda_find_box(v, "##tb_acct_btn")
	cls := sda_find_box(v, "##tb_engine_classic")
	testing.expect(t, acct != nil && cls != nil, "fullscreen titlebar must render Account and Classic controls")
	if acct != nil {
		testing.expect(t, abs(acct.rect.x1 - 1434.0) <= 1.0, "Windows fullscreen Account right edge must align with 6dp right margin (1434)")
	}
	if cls != nil {
		sda_click_box(v, cls, 1.1)
		saw_toggle := false
		for m in hs.page_sends {
			if m == `{"type":"toggle"}` do saw_toggle = true
		}
		testing.expect(t, saw_toggle, "Windows fullscreen Classic button must remain clickable")
	}
}

// ----------------------------------------------------------------------------
// A2: Titlebar right controls (Engine toggle + Account capsule/icon, narrow collapse, alt entries intact)
// ----------------------------------------------------------------------------
@(test)
test_sda_a2_titlebar_right_controls_and_alt_entries :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1440.0, 900.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	pi_odin_view_transport_open(v)
	// Empty userName -> User icon button, no avatar/name
	hello_empty := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello_empty), c.size_t(len(hello_empty)), true)
	_ = pi_odin_view_frame(v, 1.0)

	testing.expect(t, sda_find_box(v, "##tb_quick_menu") == nil, "titlebar + quick menu must be removed")
	testing.expect(t, sda_find_box(v, "##tb_plugins_pill") == nil, "titlebar plugins pill must be removed")
	testing.expect(t, sda_find_box(v, "##tb_theme_toggle") == nil, "titlebar theme toggle must be removed")

	acct_empty := sda_find_box(v, "##tb_acct_btn")
	testing.expect(t, acct_empty != nil && acct_empty.icon == .User, "empty userName must show User icon button")
	testing.expect(t, sda_find_box(v, "##tb_acct_avatar") == nil && sda_find_box(v, "##tb_acct_name") == nil, "empty userName must not fabricate name or avatar")

	// Non-empty userName -> uppercase initial in 20dp sky circle + name, positioned right of engine toggle (6dp gap)
	hello_ann := `{"kind":"hello","v":1,"p4":"1.11.0","userName":"ann","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello_ann), c.size_t(len(hello_ann)), true)
	_ = pi_odin_view_frame(v, 1.2)

	seg := sda_find_box(v, "##tb_engine_seg")
	rem := sda_find_box(v, "##tb_engine_rem")
	acct := sda_find_box(v, "##tb_acct_btn")
	av := sda_find_box(v, "##tb_acct_avatar")
	nm := sda_find_box(v, "##tb_acct_name")
	testing.expect(t, seg != nil && rem != nil && acct != nil && av != nil && nm != nil, "userName='ann' must render full engine toggle and account capsule")
	if seg != nil && rem != nil && acct != nil && av != nil && nm != nil {
		testing.expect(t, !(.Draw_Border in seg.flags) && !(.Draw_Border in rem.flags), "engine toggle must have no border")
		testing.expect(t, abs(ui.rect_h(seg.rect) - 24.0) <= 0.5, "engine toggle height must be 24dp")
		testing.expect(t, abs(ui.rect_h(acct.rect) - 26.0) <= 0.5, "account capsule height must be 26dp")
		testing.expect(t, abs((acct.rect.x0 - seg.rect.x1) - 6.0) <= 1.0, "gap between engine toggle and account must be 6dp")
		testing.expect_value(t, av.text, "A")
		testing.expect_value(t, nm.text, "ann")
	}

	// Narrow window shrinks account name first before collapsing inactive tabs
	pi_odin_view_resize(v, 940.0, 720.0, 1.0)
	_ = pi_odin_view_frame(v, 1.4)
	testing.expect(t, sda_find_box(v, "##tb_acct_avatar") != nil, "narrow window must keep avatar")
	testing.expect(t, sda_find_box(v, "##tb_acct_name") == nil, "narrow window must collapse account name first")
	cls_narrow := sda_find_box(v, "##tb_engine_classic")
	testing.expect(t, cls_narrow != nil && ui.rect_w(ui.rect_intersect(cls_narrow.rect, cls_narrow.scissor_rect)) >= 30.0, "Classic button must remain complete in narrow window")

	// Confirm Plugins & Theme entries still exist in right-click menu, Command Palette, and Settings
	pi_odin_view_resize(v, 1440.0, 900.0, 1.0)
	_ = pi_odin_view_frame(v, 1.5)
	// Trigger right-click menu via real pointer event so allocations stay in `v.ctx`.
	rc_down := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 400, y = 200, timestamp_sec = 1.55}
	_ = pi_odin_view_pointer(v, &rc_down)
	_ = pi_odin_view_frame(v, 1.56)
	testing.expect(t, v.shell.menu.open, "right-click must open context menu")
	has_menu_theme := ui.menu_find_submenu_idx(&v.shell.menu, 0, .Sub_Theme) >= 0
	has_menu_ws := false
	has_menu_plugins := false
	{
		context = v.ctx
		has_menu_ws = ui.menu_expand_submenu(&v.shell.menu, 0, .Sub_Workspace, 1440, 900, 1.6, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n)
		if has_menu_ws {
			for it in v.shell.menu.levels[1].items {
				if it.action.kind == .Open_Plugins do has_menu_plugins = true
			}
		}
		_ = ui.menu_close(&v.shell.menu)
	}
	testing.expect(t, has_menu_theme && has_menu_plugins, "right-click menu must retain Theme and Plugins entries")

	// Open Command Palette via Cmd+K and confirm Switch Theme command is present.
	cmd_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .K), modifiers = 8}
	_ = pi_odin_view_key(v, &cmd_k)
	_ = pi_odin_view_frame(v, 1.66)
	testing.expect(t, v.shell.palette.open, "Cmd+K must open Command Palette")
	has_pal_theme := false
	for pe in v.shell.palette.entries {
		if pe.subpage == .Switch_Theme do has_pal_theme = true
	}
	testing.expect(t, has_pal_theme, "Command Palette must retain Switch Theme command")
	esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .Escape)}
	_ = pi_odin_view_key(v, &esc)
	_ = pi_odin_view_frame(v, 1.70)
}

// ----------------------------------------------------------------------------
// A8: L1 secondary & tertiary text colors across all 43 palettes
// ----------------------------------------------------------------------------
@(test)
test_sda_a8_l1_text_colors_all_43_palettes :: proc(t: ^testing.T) {
	cat: ui.Theme_Catalog
	ui.theme_catalog_init(&cat)
	defer ui.theme_catalog_destroy(&cat)

	testing.expect_value(t, len(cat.palettes), 43)

	check_hex :: proc(t: ^testing.T, got: ui.Color, hex: u32, label: string) {
		want := ui.color_hex(hex)
		ok := abs(got.r - want.r) < 0.005 && abs(got.g - want.g) < 0.005 && abs(got.b - want.b) < 0.005 && got.a > 0.99
		testing.expectf(t, ok, "%s color mismatch", label)
	}

	for p in cat.palettes {
		testing.expectf(t, p.l1_muted_color.a > 0.99 && p.l1_dim_color.a > 0.99, "palette %s missing L1 text colors", p.id)

		switch p.id {
		case "default_dark":
			check_hex(t, p.l1_muted_color, 0xdcdce4, "default_dark l1_muted")
			check_hex(t, p.l1_dim_color, 0xc0c2cc, "default_dark l1_dim")
		case "default_light":
			check_hex(t, p.l1_muted_color, 0x3d4149, "default_light l1_muted")
			check_hex(t, p.l1_dim_color, 0x4b4f57, "default_light l1_dim")
		case "merino_dark":
			check_hex(t, p.l1_muted_color, 0xe0e7ee, "merino_dark l1_muted")
			check_hex(t, p.l1_dim_color, 0xc2c9d1, "merino_dark l1_dim")
		case "merino_light":
			check_hex(t, p.l1_muted_color, 0x3b3f45, "merino_light l1_muted")
			check_hex(t, p.l1_dim_color, 0x474b51, "merino_light l1_dim")
		}

		cr_muted := ui.wcag_contrast_ratio(p.l1_muted_color, p.background)
		cr_dim := ui.wcag_contrast_ratio(p.l1_dim_color, p.background)
		cr_base_muted := ui.wcag_contrast_ratio(p.text_muted_color, p.background)
		testing.expectf(t, cr_muted + 0.02 >= cr_dim, "palette %s: l1_muted (%.2f) must not be weaker than l1_dim (%.2f)", p.id, cr_muted, cr_dim)
		testing.expectf(t, cr_muted + 0.02 >= cr_base_muted, "palette %s: l1_muted (%.2f) must not be weaker than text_muted (%.2f)", p.id, cr_muted, cr_base_muted)
		// Default Dark & Default Light use the §7.3 table (`#c0c2cc` = 10.1:1 vs `text_muted` `#d1d1db` = 11.8:1;
		// `#4b4f57` = 7.87:1 vs `#464a52` = 8.52:1) where l1_dim strengthens CSS `--dim`, not `--muted`.
		if p.id != "default_dark" && p.id != "default_light" {
			testing.expectf(t, cr_dim + 0.02 >= cr_base_muted, "palette %s: l1_dim (%.2f) must not be weaker than text_muted (%.2f)", p.id, cr_dim, cr_base_muted)
		} else {
			min_core_dim: f32 = p.is_dark ? 10.0 : 7.8
			testing.expectf(t, cr_dim >= min_core_dim, "core palette %s: l1_dim (%.2f) below %.1f", p.id, cr_dim, min_core_dim)
		}
	}

	// Custom mid-tone theme where 13:1 is unreachable must fall back cleanly to `text_color`.
	custom := ui.derive_theme_from_base("custom_mid", "Custom Mid", ui.color_hex(0x3a3f4a), ui.color_hex(0xe8ecf2), ui.color_hex(0x5b9cff))
	testing.expect(t, custom.l1_muted_color == custom.text_color, "unreachable L1 target must fall back to text_color")
}

// ----------------------------------------------------------------------------
// A3 + A5: Tabs, borderless pods, concave fillets, collapsed-rail offset (macOS +28, Windows 0)
// ----------------------------------------------------------------------------
@(test)
test_sda_a3_a5_tabs_pods_fillets_and_collapsed_offset :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1440.0, 900.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	_ = pi_odin_view_frame(v, 1.0)

	// Expanded macOS: rail 252, Chat flush left (x0=252, y0=6, w=64), pod 0 TL radius = 0, borderless
	pod0 := sda_find_box(v, "##pane_pod_0")
	pod1 := sda_find_box(v, "##pane_pod_1")
	tab0 := sda_find_box(v, "##ptab_0_0")
	add0 := sda_find_box(v, "##pane_add_0")
	testing.expect(t, pod0 != nil && pod1 != nil && tab0 != nil && add0 != nil, "split coding workspace boxes must exist")
	if pod0 != nil && pod1 != nil && tab0 != nil && add0 != nil {
		testing.expect(t, !(.Draw_Border in pod0.flags) && !(.Draw_Border in pod1.flags), "L2 pods must have no borders")
		testing.expect(t, !(.Draw_Border in tab0.flags), "active tab must have no border")
		testing.expect_value(t, pod0.style.border_radius[0], f32(0.0))
		testing.expect_value(t, pod1.style.border_radius[0], f32(0.0))
		testing.expect(t, abs(tab0.rect.x0 - 252.0) <= 1.0 && abs(tab0.rect.y0 - 6.0) <= 1.0, "macOS expanded Chat tab at (252, 6)")
		testing.expect(t, abs(ui.rect_w(tab0.rect) - 64.0) <= 1.0 && abs(ui.rect_h(tab0.rect) - 32.0) <= 1.0, "Chat tab size 64x32")
		testing.expect(t, abs(add0.rect.x0 - 318.0) <= 1.0 && abs(ui.rect_w(add0.rect) - 26.0) <= 0.5, "+ button 26x26 at 2dp after Chat tab")
	}

	// Collapsed macOS: rail 48, no ##tb_rail_toggle in titlebar, Chat shifts +28 -> x0=76, pod 0 TL radius = 6
	v.shell.rail_collapsed = true
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.2)
	testing.expect(t, sda_find_box(v, "##tb_rail_toggle") == nil, "A5: ##tb_rail_toggle must be removed from titlebar")
	tab0_mac_col := sda_find_box(v, "##ptab_0_0")
	pod0_mac_col := sda_find_box(v, "##pane_pod_0")
	testing.expect(t, tab0_mac_col != nil && abs(tab0_mac_col.rect.x0 - 76.0) <= 1.0, "A5: macOS collapsed rail shifts first tab +28dp to x=76")
	testing.expect(t, pod0_mac_col != nil && pod0_mac_col.style.border_radius[0] == ui.PANE_RADIUS_DP, "A3: shifted active tab restores pod top-left 6dp radius")

	// Collapsed Windows: rail 48, Chat stays flush left (x0=48, y0=16), pod 0 TL radius = 0
	win_host := `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`
	pi_odin_view_page_message(v, string_to_str(win_host))
	_ = pi_odin_view_frame(v, 1.4)
	tab0_win_col := sda_find_box(v, "##ptab_0_0")
	pod0_win_col := sda_find_box(v, "##pane_pod_0")
	testing.expect(t, tab0_win_col != nil && abs(tab0_win_col.rect.x0 - 48.0) <= 1.0 && abs(tab0_win_col.rect.y0 - 16.0) <= 1.0, "A5: Windows collapsed rail keeps first tab flush at (48, 16)")
	testing.expect(t, pod0_win_col != nil && pod0_win_col.style.border_radius[0] == 0.0, "A3: flush Windows collapsed tab squares pod top-left corner")
}

// ----------------------------------------------------------------------------
// A4: Add View menu (200dp, no search, unopened views only, target group, hide when all 5 open)
// ----------------------------------------------------------------------------
@(test)
test_sda_a4_add_view_menu_unopened_target_group_and_hide :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1440.0, 900.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	_ = pi_odin_view_frame(v, 1.0)
	// Default split: group 0 = [Chat], group 1 = [Changes, Files, Terminals].
	// Unopened views must be exactly [Session Settings, Session Info] in that order!
	add0 := sda_find_box(v, "##pane_add_0")
	testing.expect(t, add0 != nil, "left pane + button must exist")
	if add0 != nil {
		sda_click_box(v, add0, 1.1)
	}
	testing.expect(t, v.shell.menu.open && !v.shell.menu.show_search, "A4: + menu must open with no search box")
	testing.expect(t, abs(ui.rect_w(v.shell.menu.levels[0].rect) - 200.0) <= 1.0, "A4: + menu width must be 200dp")
	testing.expect_value(t, len(v.shell.menu.levels[0].items), 2)
	if len(v.shell.menu.levels[0].items) == 2 {
		testing.expect_value(t, v.shell.menu.levels[0].items[0].action.pane, ui.Pane_Kind.Session_Settings)
		testing.expect_value(t, v.shell.menu.levels[0].items[1].action.pane, ui.Pane_Kind.Session_Info)
		// Pick Session Settings -> must open in group 0 (left pane), NOT right pane!
		item0_y := ui.menu_item_center_y(&v.shell.menu, 0, 0)
		item0_x := (v.shell.menu.levels[0].rect.x0 + v.shell.menu.levels[0].rect.x1) * 0.5
		click_at(v, item0_x, item0_y, 1.2)
		_ = pi_odin_view_frame(v, 1.25)
	}
	found_in_left := false
	for tk in ui.pane_group_tabs(&v.shell.panes.groups[0]) {
		if tk == .Session_Settings do found_in_left = true
	}
	testing.expect(t, found_in_left && v.shell.panes.groups[0].active_tab == .Session_Settings, "A4: clicking left pane + must open chosen view in left pane")

	// Open the 5th view (Session Info) from right pane + -> all 5 optional views open -> + buttons & menu item disappear!
	add1 := sda_find_box(v, "##pane_add_1")
	testing.expect(t, add1 != nil, "right pane + button must still exist while 1 view remains unopened")
	if add1 != nil {
		sda_click_box(v, add1, 1.3)
	}
	testing.expect_value(t, len(v.shell.menu.levels[0].items), 1)
	if len(v.shell.menu.levels[0].items) == 1 {
		testing.expect_value(t, v.shell.menu.levels[0].items[0].action.pane, ui.Pane_Kind.Session_Info)
		item0_y := ui.menu_item_center_y(&v.shell.menu, 0, 0)
		item0_x := (v.shell.menu.levels[0].rect.x0 + v.shell.menu.levels[0].rect.x1) * 0.5
		click_at(v, item0_x, item0_y, 1.4)
		_ = pi_odin_view_frame(v, 1.45)
	}
	testing.expect(t, sda_find_box(v, "##pane_add_0") == nil && sda_find_box(v, "##pane_add_1") == nil, "A4: + buttons must hide when all 5 optional views are open")

	// Right-click menu must also omit `Add a view` when all 5 are open
	rc_down := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 400, y = 200, timestamp_sec = 1.5}
	_ = pi_odin_view_pointer(v, &rc_down)
	_ = pi_odin_view_frame(v, 1.51)
	testing.expect(t, v.shell.menu.open, "right-click must open context menu")
	testing.expect(t, ui.menu_find_submenu_idx(&v.shell.menu, 0, .Sub_Add_View) < 0, "A4: right-click menu must omit Add a view when all 5 are open")
	esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .Escape)}
	_ = pi_odin_view_key(v, &esc)
	_ = pi_odin_view_frame(v, 1.55)

	// Close Files -> + reappears and lists ONLY Files!
	{
		context = v.ctx
		ui.panes_close_tab(&v.shell.panes, 1, .Files)
	}
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.6)
	add1_back := sda_find_box(v, "##pane_add_1")
	testing.expect(t, add1_back != nil, "A4: + button must reappear after closing a view")
	if add1_back != nil {
		sda_click_box(v, add1_back, 1.7)
		testing.expect_value(t, len(v.shell.menu.levels[0].items), 1)
		if len(v.shell.menu.levels[0].items) == 1 {
			testing.expect_value(t, v.shell.menu.levels[0].items[0].action.pane, ui.Pane_Kind.Files)
		}
		_ = pi_odin_view_key(v, &esc)
		_ = pi_odin_view_frame(v, 1.75)
	}

	// Verify all 5 optional views appear in exact spec order when closed, and each opens its view and disappears.
	{
		context = v.ctx
		ui.panes_close_tab(&v.shell.panes, 0, .Session_Settings)
		ui.panes_close_tab(&v.shell.panes, 1, .Changes)
		ui.panes_close_tab(&v.shell.panes, 1, .Terminals)
		ui.panes_close_tab(&v.shell.panes, 1, .Session_Info)
	}
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.80)

	expected_order := [5]ui.Pane_Kind{.Files, .Terminals, .Changes, .Session_Settings, .Session_Info}
	for step_idx in 0 ..< 5 {
		add_btn := sda_find_box(v, "##pane_add_0")
		testing.expectf(t, add_btn != nil, "A4 step %d: + button must exist while views remain", step_idx)
		if add_btn == nil do break
		sda_click_box(v, add_btn, 1.85 + f64(step_idx) * 0.10)
		want_rem := 5 - step_idx
		testing.expect_value(t, len(v.shell.menu.levels[0].items), want_rem)
		if len(v.shell.menu.levels[0].items) == want_rem {
			for k in 0 ..< want_rem {
				testing.expect_value(t, v.shell.menu.levels[0].items[k].action.pane, expected_order[step_idx + k])
			}
			iy := ui.menu_item_center_y(&v.shell.menu, 0, 0)
			ix := (v.shell.menu.levels[0].rect.x0 + v.shell.menu.levels[0].rect.x1) * 0.5
			click_at(v, ix, iy, 1.90 + f64(step_idx) * 0.10)
			_ = pi_odin_view_frame(v, 1.92 + f64(step_idx) * 0.10)
			testing.expect_value(t, v.shell.panes.groups[0].active_tab, expected_order[step_idx])
		}
	}
	testing.expect(t, sda_find_box(v, "##pane_add_0") == nil, "A4: + button must hide once all 5 optional views are reopened")
}

// ----------------------------------------------------------------------------
// A6 + A7 + A9 + A11: Sidebar expanded/collapsed/narrow, session row static dots,
// Inbox non-tab title + subtitle, and 0-frame idle discipline across all 3 rail layouts.
// ----------------------------------------------------------------------------
@(test)
test_sda_a6_a7_a9_rail_inbox_header_and_zero_idle_frames :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1440.0, 900.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","userName":"Ann","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"pi-roam-odin"}],"rows":[{"id":"s_busy","title":"Busy Task","projectId":"p1","run":"busy","updatedAt":1766563200000},{"id":"s_idle","title":"Idle Task","projectId":"p1","run":"idle","updatedAt":1766563000000}]}}`
	pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
	_ = pi_odin_view_frame(v, 1.0)

	// A6: Expanded rail 252dp, New (no kbd chip), Search (plain ⌘K), project folder (no chevron, aria.expanded),
	// busy row has trailing dot & no time, idle row has time & no dot.
	rail := sda_find_box(v, "##sidebar_rail")
	testing.expect(t, rail != nil && abs(ui.rect_w(rail.rect) - 252.0) <= 0.5, "A6: expanded rail default width must be 252dp")
	testing.expect(t, sda_find_box(v, "##rail_nkbd") == nil, "A6: New row must not display shortcut chip")
	skbd := sda_find_box(v, "##rail_skbd")
	testing.expect(t, skbd != nil && skbd.text == "⌘K" && !(.Draw_Border in skbd.flags), "A6: Search row must show plain ⌘K text")
	proj := sda_find_box(v, "##proj_row_0")
	testing.expect(t, proj != nil && proj.aria.expanded && sda_find_box(v, "##proj_ch_0") == nil, "A6: project row has aria.expanded and no leading chevron")
	testing.expect(t, sda_find_box(v, "##sess_row_s_busy_0##dot") != nil && sda_find_box(v, "##sess_row_s_busy_0##ts") == nil, "A6: busy session shows dot instead of time")
	testing.expect(t, sda_find_box(v, "##sess_row_s_idle_1##dot") == nil && sda_find_box(v, "##sess_row_s_idle_1##ts") != nil, "A6: idle read session shows time and no dot")

	// A7: Narrow < 540dp forces collapsed rail, hides expand button, and Cmd+B does NOT mutate saved `rail_collapsed`.
	v.shell.rail_collapsed = false
	pi_odin_view_resize(v, 500.0, 720.0, 1.0)
	_ = pi_odin_view_frame(v, 1.2)
	testing.expect(t, sda_find_box(v, "##rail_collapse_btn") == nil, "A7: narrow <540dp window must hide expand button")
	cmd_b := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .B), modifiers = 8}
	_ = pi_odin_view_key(v, &cmd_b)
	testing.expect_value(t, v.shell.rail_collapsed, false)

	// A9: Inbox title + subtitle (non-tab, non-clickable); narrow hides subtitle before title.
	pi_odin_view_resize(v, 1440.0, 900.0, 1.0)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.4)
	tbox := sda_find_box(v, "##tb_page_title")
	sbox := sda_find_box(v, "##tb_page_subtitle")
	testing.expect(t, tbox != nil && sbox != nil && !(.Clickable in tbox.flags) && !(.Draw_Background in tbox.flags), "A9: Inbox title and subtitle must be non-tab non-clickable text")
	testing.expect(t, sda_find_box(v, "##tb_active_tab") == nil, "A9: old tab-styled page title must not exist")
	inb_left := sda_find_box(v, "##inbox_left_pod")
	inb_right := sda_find_box(v, "##inbox_right_pod")
	testing.expect(t, inb_left != nil && !(.Draw_Border in inb_left.flags) && inb_left.style.border_radius[0] == ui.PANE_RADIUS_DP, "A3: Inbox left pod borderless with 6dp TL radius")
	testing.expect(t, inb_right != nil && !(.Draw_Border in inb_right.flags), "A3: Inbox right pod borderless")

	// Start / Home / Plugins show no page title; Plugins retains back button.
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.5)
	testing.expect(t, sda_find_box(v, "##tb_page_title") == nil, "A9: Start page must not show titlebar title")

	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/"}`))
	_ = pi_odin_view_frame(v, 1.6)
	testing.expect(t, sda_find_box(v, "##tb_page_title") == nil, "A9: Home page must not show titlebar title")

	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~plugins?app=pi.plugins.app"}`))
	_ = pi_odin_view_frame(v, 1.7)
	testing.expect(t, sda_find_box(v, "##tb_page_title") == nil && sda_find_box(v, "##tb_back_home") != nil, "A9: Plugins has no titlebar title and keeps Back button")

	// A11: Zero-idle-frame check across expanded, collapsed, and narrow (< 540dp) rail layouts!
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/s_busy?app=pi.coding.app"}`))
	check_idle :: proc(t: ^testing.T, v: ^View, label: string, t_start: f64) {
		now := t_start
		wants := true
		for _ in 0 ..< 12 {
			now += 0.25
			wants = pi_odin_view_frame(v, now)
			if !wants do break
		}
		testing.expectf(t, !wants, "A11 zero-idle violation (%s): wants_more stayed true", label)
		testing.expectf(t, !pi_odin_view_frame(v, now + 0.05), "A11 zero-idle violation (%s): static frame requested redraw", label)
	}

	v.shell.rail_collapsed = false
	pi_odin_view_resize(v, 1440.0, 900.0, 1.0)
	check_idle(t, v, "expanded-1440", 2.0)

	v.shell.rail_collapsed = true
	v.dirty = true
	check_idle(t, v, "collapsed-1440", 6.0)

	v.shell.rail_collapsed = false
	pi_odin_view_resize(v, 500.0, 720.0, 1.0)
	check_idle(t, v, "narrow-500", 10.0)
}
