package pi_odin

import "core:c"
import "core:fmt"
import "core:strings"
import "core:testing"
import stbtt "vendor:stb/truetype"
import gpu "gpu"
import proto "proto"
import ui "ui"

// SD-D Verification Suite (D2–D11):
// Exact coordinate & icon assertions for Settings/Account modals, Plugins, Home (+ vector wordmark),
// Start, Session Info, Inbox, Terminals, and Files tree on both macOS and Windows (`1440x900`),
// plus narrow-window overflow checks (`480x600`). Every box lookup MUST succeed; nil boxes fail.

@(private = "file")
sdd_find_box :: proc(v: ^View, key_str: string) -> ^ui.UI_Box {
	is_global := strings.has_prefix(key_str, "###")
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		seed := (is_global || b.parent == nil) ? ui.ui_key_null() : b.parent.key
		if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, key_str)) {
			return b
		}
	}
	return nil
}

@(private = "file")
sdd_require_box :: proc(t: ^testing.T, v: ^View, id: string, ctx: string) -> (^ui.UI_Box, bool) {
	b := sdd_find_box(v, id)
	testing.expectf(t, b != nil, "%s: required box %q not found", ctx, id)
	return b, b != nil
}

@(private = "file")
sdd_expect_near :: proc(t: ^testing.T, got, want, tol: f32, label: string) {
	testing.expectf(
		t,
		abs(got - want) <= tol,
		"%s: got %.2f, want %.2f (tol %.2f)",
		label,
		got,
		want,
		tol,
	)
}

@(private = "file")
sdd_setup_view :: proc(
	is_win: bool,
	w: f32 = 1440.0,
	h: f32 = 900.0,
	lang: ui.Language_Pref = .En,
) -> (
	eng: ^Engine,
	v: ^View,
	mock: ^Mock_Host_State,
) {
	mock = new(Mock_Host_State)
	cb := make_mock_callbacks(mock)
	eng = engine_create(cb)
	desc := Surface_Desc{
		struct_size = size_of(Surface_Desc),
		kind        = .Swap_Chain_Panel,
		width       = w,
		height      = h,
		scale       = 1.0,
	}
	v = view_create(eng, desc)
	view_set_language_pref(v, lang)
	pi_odin_view_set_active(v, true)

	host_msg := is_win ? `{"type":"host","platform":"windows","backdrop":"mica","dark":true}` : `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`
	pi_odin_view_page_message(v, string_to_str(host_msg))

	areas := ""
	if is_win {
		tw := max(100, int(w) - 146)
		areas = fmt.tprintf(`{{"type":"areas","titlebar":{{"x":0,"y":0,"w":%d,"h":48}},"insets":{{"top":0,"right":146,"bottom":0,"left":0}},"dpr":1.0}}`, tw)
	} else {
		tw := max(100, int(w) - 76)
		areas = fmt.tprintf(`{{"type":"areas","titlebar":{{"x":76,"y":0,"w":%d,"h":38}},"insets":{{"top":0,"right":0,"bottom":0,"left":76}},"dpr":1.0}}`, tw)
	}
	pi_odin_view_page_message(v, string_to_str(areas))
	pi_odin_view_transport_open(v)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","userName":"Ann","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	_ = pi_odin_view_frame(v, 0.02)
	s_id := proto.store_topic_sub_id(&v.store, .Sessions_List)
	sess := strings.concatenate({
		`{"kind":"snap","subId":"`,
		s_id,
		`","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"pi-roam-odin"}],"rows":[{"id":"ses_1","title":"Deploy fix & multi-pane audit","projectId":"p1","run":"idle","updatedAt":1766563200000}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(sess), c.size_t(len(sess)), true)
	_ = pi_odin_view_frame(v, 0.04)
	return
}

@(private = "file")
sdd_teardown :: proc(eng: ^Engine, v: ^View, mock: ^Mock_Host_State) {
	view_destroy(v)
	engine_destroy(eng)
	mock_host_destroy(mock)
	free(mock)
}

// ============================================================================
// D2 + D3: Settings & Account Modal Navigation, Group Headings, Cards & Rows
// ============================================================================
@(test)
test_sdd_d2_d3_settings_and_account_modals :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		plat := is_win ? "Windows" : "macOS"
		eng, v, mock := sdd_setup_view(is_win)
		defer sdd_teardown(eng, v, mock)

		// Open Settings -> Model Providers with real provider data
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
		v.shell.settings_section = .Providers
		_ = pi_odin_view_frame(v, 1.0)
		so_sub := proto.store_topic_sub_id(&v.store, .Settings_Overview)
		testing.expectf(t, len(so_sub) > 0, "%s: settings.overview must be subscribed", plat)
		so_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			so_sub,
			`","topic":"settings.overview","data":{"providers":[{"id":"prov_anth","name":"Anthropic","modelsCount":3,"status":"signedIn"},{"id":"prov_oai","name":"OpenAI","modelsCount":2,"status":"signInAgain"}],"plugins":[{"id":"clickpm.odin","title":"Pi Odin","source":"yours","enabled":true,"state":"loaded"}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(so_snap), c.size_t(len(so_snap)), true)
		_ = pi_odin_view_frame(v, 1.5)
		_ = pi_odin_view_frame(v, 1.6)

		// Modal stays at (220, 112), 1000x676 on both macOS and Windows
		dlg, ok_dlg := sdd_require_box(t, v, "###UI__SettingsDialog", plat)
		if !ok_dlg do return
		sdd_expect_near(t, dlg.rect.x0, 220.0, 1.0, fmt.tprintf("%s Settings dlg x0", plat))
		sdd_expect_near(t, dlg.rect.y0, 112.0, 1.0, fmt.tprintf("%s Settings dlg y0", plat))
		sdd_expect_near(t, ui.rect_w(dlg.rect), 1000.0, 1.0, fmt.tprintf("%s Settings dlg w", plat))
		sdd_expect_near(t, ui.rect_h(dlg.rect), 676.0, 1.0, fmt.tprintf("%s Settings dlg h", plat))

		nav, ok_nav := sdd_require_box(t, v, "##set_nav", plat)
		body, ok_body := sdd_require_box(t, v, "##set_body", plat)
		if !ok_nav || !ok_body do return
		sdd_expect_near(t, ui.rect_w(nav.rect), 212.0, 1.0, fmt.tprintf("%s Settings nav w", plat))
		sdd_expect_near(t, body.rect.x0, 432.0, 1.0, fmt.tprintf("%s Settings body x0", plat))

		// D2 Settings navigation Y table (relative to modal y0 = 112)
		set_nav_cases := [?]struct {
			id: string,
			y:  f32,
			h:  f32,
		}{
			{"##set_nav_h", 12.0, 25.0},
			{"##sng_0", 37.0, 32.0},
			{"##sn_0", 69.0, 28.0},
			{"##sn_1", 97.0, 28.0},
			{"##sng_2", 125.0, 32.0},
			{"##sn_2", 157.0, 28.0},
			{"##sn_3", 185.0, 28.0},
			{"##sng_4", 213.0, 32.0},
			{"##sn_4", 245.0, 28.0},
			{"##sng_5", 273.0, 32.0},
			{"##sn_5", 305.0, 28.0},
			{"##sn_6", 333.0, 28.0},
			{"##set_go_acc", 608.0, 28.0},
			{"##set_go_plg", 636.0, 28.0},
		}
		for nc in set_nav_cases {
			b, ok_b := sdd_require_box(t, v, nc.id, plat)
			if !ok_b do continue
			sdd_expect_near(t, b.rect.y0 - dlg.rect.y0, nc.y, 1.0, fmt.tprintf("%s Settings %s rel y", plat, nc.id))
			sdd_expect_near(t, ui.rect_h(b.rect), nc.h, 1.0, fmt.tprintf("%s Settings %s h", plat, nc.id))
		}
		// Nav item text starts at nav_x0 + 39
		if sn0_txt, ok := sdd_require_box(t, v, "##sn_0##lbl", plat); ok {
			sdd_expect_near(t, sn0_txt.rect.x0 - nav.rect.x0, 39.0, 1.0, fmt.tprintf("%s Settings nav text x offset", plat))
		}

		// D3 Model Providers body: heading 164..196, card y0 = 202, 26x26 initial badge, 49/48dp rows, pill 12dp from right
		prov_h, ok1 := sdd_require_box(t, v, "##set_prov##sec_h", plat)
		prov_card, ok2 := sdd_require_box(t, v, "##set_prov##list", plat)
		prov_r0, ok3 := sdd_require_box(t, v, "##set_prov##prow_0", plat)
		prov_r1, ok4 := sdd_require_box(t, v, "##set_prov##prow_1", plat)
		prov_ic0, ok5 := sdd_require_box(t, v, "##set_prov##pic_0", plat)
		prov_st0, ok6 := sdd_require_box(t, v, "##set_prov##pst_0", plat)
		if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6) do return
		sdd_expect_near(t, prov_h.rect.y0, 164.0, 1.0, fmt.tprintf("%s Providers heading y0", plat))
		sdd_expect_near(t, prov_h.rect.y1, 196.0, 1.0, fmt.tprintf("%s Providers heading y1", plat))
		sdd_expect_near(t, prov_card.rect.y0, 202.0, 1.0, fmt.tprintf("%s Providers card y0", plat))
		sdd_expect_near(t, prov_r1.rect.y0 - prov_r0.rect.y0, 49.0, 1.0, fmt.tprintf("%s Providers row pitch", plat))
		sdd_expect_near(t, ui.rect_w(prov_ic0.rect), 26.0, 1.0, fmt.tprintf("%s Providers initial badge w", plat))
		sdd_expect_near(t, ui.rect_h(prov_ic0.rect), 26.0, 1.0, fmt.tprintf("%s Providers initial badge h", plat))
		testing.expect_value(t, prov_ic0.text, "A")
		testing.expect_value(t, prov_ic0.icon, ui.Icon_Kind.None)
		sdd_expect_near(t, ui.rect_h(prov_st0.rect), 20.0, 1.0, fmt.tprintf("%s Providers status pill h", plat))
		sdd_expect_near(t, prov_card.rect.x1 - prov_st0.rect.x1, 12.0, 1.0, fmt.tprintf("%s Providers pill right inset", plat))

		// Fallback section without heading: card also starts at y0 = 202
		v.shell.settings_section = .Defaults
		v.dirty = true
		_ = pi_odin_view_frame(v, 1.7)
		if fb_card, ok := sdd_require_box(t, v, "##set_fb_1_card", plat); ok {
			sdd_expect_near(t, fb_card.rect.y0, 202.0, 1.0, fmt.tprintf("%s Fallback card y0", plat))
		}

		// Open Account -> Preferences
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&~account=1"}`))
		v.shell.account_section = .Preferences
		v.dirty = true
		_ = pi_odin_view_frame(v, 2.0)
		_ = pi_odin_view_frame(v, 2.1)

		adlg, ok_adlg := sdd_require_box(t, v, "###UI__AccountModal", plat)
		anav, ok_anav := sdd_require_box(t, v, "##acc_nav", plat)
		abody, ok_abody := sdd_require_box(t, v, "##acc_body", plat)
		if !(ok_adlg && ok_anav && ok_abody) do return
		sdd_expect_near(t, adlg.rect.x0, 220.0, 1.0, fmt.tprintf("%s Account dlg x0", plat))
		sdd_expect_near(t, adlg.rect.y0, 112.0, 1.0, fmt.tprintf("%s Account dlg y0", plat))
		sdd_expect_near(t, ui.rect_w(anav.rect), 212.0, 1.0, fmt.tprintf("%s Account nav w", plat))
		sdd_expect_near(t, abody.rect.x0, 432.0, 1.0, fmt.tprintf("%s Account body x0", plat))

		// D2 Account navigation Y table
		acc_nav_cases := [?]struct {
			id: string,
			y:  f32,
			h:  f32,
		}{
			{"##acc_head", 12.0, 38.0},
			{"##ang_0", 50.0, 32.0},
			{"##an_0", 82.0, 28.0},
			{"##ang_1", 110.0, 32.0},
			{"##an_1", 142.0, 28.0},
			{"##an_2", 170.0, 28.0},
			{"##ang_3", 198.0, 32.0},
			{"##an_3", 230.0, 28.0},
		}
		for nc in acc_nav_cases {
			b, ok_b := sdd_require_box(t, v, nc.id, plat)
			if !ok_b do continue
			sdd_expect_near(t, b.rect.y0 - adlg.rect.y0, nc.y, 1.0, fmt.tprintf("%s Account %s rel y", plat, nc.id))
			sdd_expect_near(t, ui.rect_h(b.rect), nc.h, 1.0, fmt.tprintf("%s Account %s h", plat, nc.id))
		}
		if acc_av, ok := sdd_require_box(t, v, "##acc_av", plat); ok {
			sdd_expect_near(t, ui.rect_w(acc_av.rect), 32.0, 1.0, fmt.tprintf("%s Account avatar w", plat))
			sdd_expect_near(t, acc_av.rect.y0 - adlg.rect.y0, 14.0, 1.0, fmt.tprintf("%s Account avatar rel y", plat))
		}

		// D3 Preferences: theme cards 202..304, backdrop card y0 = 314 h = 44, language heading & Languages icon (D10)
		app_h, ok_ah := sdd_require_box(t, v, "##acc_pref_app_h", plat)
		fc0, ok_fc0 := sdd_require_box(t, v, "##acc_feat_0", plat)
		fc1, ok_fc1 := sdd_require_box(t, v, "##acc_feat_1", plat)
		bd_card, ok_bd := sdd_require_box(t, v, "##app_bd_card", plat)
		reg_h, ok_rh := sdd_require_box(t, v, "##acc_pref_reg_h", plat)
		lang_ic, ok_li := sdd_require_box(t, v, "##acc_lang_ic", plat)
		if !(ok_ah && ok_fc0 && ok_fc1 && ok_bd && ok_rh && ok_li) do return
		sdd_expect_near(t, app_h.rect.y0, 164.0, 1.0, fmt.tprintf("%s Pref Appearance heading y0", plat))
		sdd_expect_near(t, fc0.rect.y0, 202.0, 1.0, fmt.tprintf("%s Pref theme card y0", plat))
		sdd_expect_near(t, fc0.rect.y1, 304.0, 1.0, fmt.tprintf("%s Pref theme card y1", plat))
		sdd_expect_near(t, fc1.rect.x0 - fc0.rect.x1, 10.0, 1.0, fmt.tprintf("%s Pref theme card gap", plat))
		sdd_expect_near(t, bd_card.rect.y0, 314.0, 1.0, fmt.tprintf("%s Pref backdrop card y0", plat))
		sdd_expect_near(t, ui.rect_h(bd_card.rect), 44.0, 1.0, fmt.tprintf("%s Pref backdrop card h", plat))
		sdd_expect_near(t, reg_h.rect.y0, 358.0, 1.0, fmt.tprintf("%s Pref Language heading y0", plat))
		testing.expect_value(t, lang_ic.icon, ui.Icon_Kind.Languages)

		// D3 Keyboard shortcuts: Coding 202..642 (40dp pitch), Panes heading 642..674, Panes card 680
		v.shell.account_section = .Shortcuts
		v.dirty = true
		_ = pi_odin_view_frame(v, 2.2)
		_ = pi_odin_view_frame(v, 2.3)

		kgh0, ok_kh0 := sdd_require_box(t, v, "##akg_h_0", plat)
		kgc0, ok_kc0 := sdd_require_box(t, v, "##akg_c_0", plat)
		kgh1, ok_kh1 := sdd_require_box(t, v, "##akg_h_1", plat)
		kgc1, ok_kc1 := sdd_require_box(t, v, "##akg_c_1", plat)
		ak_r0, ok_ar0 := sdd_require_box(t, v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.Command_Menu)), plat)
		ak_r1, ok_ar1 := sdd_require_box(t, v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.New_Session)), plat)
		if !(ok_kh0 && ok_kc0 && ok_kh1 && ok_kc1 && ok_ar0 && ok_ar1) do return
		sdd_expect_near(t, kgh0.rect.y0, 164.0, 1.0, fmt.tprintf("%s Keys Coding heading y0", plat))
		sdd_expect_near(t, kgh0.rect.y1, 196.0, 1.0, fmt.tprintf("%s Keys Coding heading y1", plat))
		sdd_expect_near(t, kgc0.rect.y0, 202.0, 1.0, fmt.tprintf("%s Keys Coding card y0", plat))
		sdd_expect_near(t, kgc0.rect.y1, 642.0, 1.0, fmt.tprintf("%s Keys Coding card y1", plat))
		sdd_expect_near(t, kgh1.rect.y0, 642.0, 1.0, fmt.tprintf("%s Keys Panes heading y0", plat))
		sdd_expect_near(t, kgh1.rect.y1, 674.0, 1.0, fmt.tprintf("%s Keys Panes heading y1", plat))
		sdd_expect_near(t, kgc1.rect.y0, 680.0, 1.0, fmt.tprintf("%s Keys Panes card y0", plat))
		sdd_expect_near(t, ak_r1.rect.y0 - ak_r0.rect.y0, 40.0, 0.5, fmt.tprintf("%s Keys row pitch", plat))
	}
}

// ============================================================================
// D4: Plugins Page Coordinates, Apply Bar & Narrow Overflow
// ============================================================================
@(test)
test_sdd_d4_plugins_page :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		plat := is_win ? "Windows" : "macOS"
		tb_h: f32 = is_win ? 48.0 : 38.0
		eng, v, mock := sdd_setup_view(is_win)
		defer sdd_teardown(eng, v, mock)

		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.chrome.plugins"}`))
		_ = pi_odin_view_frame(v, 1.0)
		so_sub := proto.store_topic_sub_id(&v.store, .Settings_Overview)
		testing.expectf(t, len(so_sub) > 0, "%s: settings.overview must be subscribed on Plugins", plat)
		so_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			so_sub,
			`","topic":"settings.overview","data":{"pendingApply":1,"providers":[],"plugins":[{"id":"clickpm.odin","title":"Pi Odin Remastered","source":"yours","enabled":true,"pending":true,"state":"changed"},{"id":"earendil.coding","title":"Coding App","source":"builtin","enabled":true,"state":"loaded"}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(so_snap), c.size_t(len(so_snap)), true)
		_ = pi_odin_view_frame(v, 1.2)
		_ = pi_odin_view_frame(v, 1.3)

		col, ok1 := sdd_require_box(t, v, "##plug_col", plat)
		hdr, ok2 := sdd_require_box(t, v, "##plug_hdr", plat)
		hic, ok3 := sdd_require_box(t, v, "##plug_hic", plat)
		abar, ok4 := sdd_require_box(t, v, "##plug_apply_bar", plat)
		aic, ok5 := sdd_require_box(t, v, "##plug_apply_ic", plat)
		abtn, ok6 := sdd_require_box(t, v, "##plug_apply_btn", plat)
		card, ok7 := sdd_require_box(t, v, "##plug_grp_yours##card", plat)
		nm, ok8 := sdd_require_box(t, v, "##plug_grp_yours##nm_0", plat)
		sw, ok9 := sdd_require_box(t, v, "##plug_sw_clickpm.odin", plat)
		if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9) do return

		sdd_expect_near(t, col.rect.x0, 380.0, 1.0, fmt.tprintf("%s Plugins col x0", plat))
		sdd_expect_near(t, col.rect.x1, 1060.0, 1.0, fmt.tprintf("%s Plugins col x1", plat))
		sdd_expect_near(t, hdr.rect.y0, tb_h + 22.0, 1.0, fmt.tprintf("%s Plugins hdr y0", plat))
		sdd_expect_near(t, ui.rect_h(hdr.rect), 42.0, 1.0, fmt.tprintf("%s Plugins hdr h", plat))
		sdd_expect_near(t, ui.rect_w(hic.rect), 40.0, 1.0, fmt.tprintf("%s Plugins icon tile w", plat))
		sdd_expect_near(t, ui.rect_h(hic.rect), 40.0, 1.0, fmt.tprintf("%s Plugins icon tile h", plat))
		sdd_expect_near(t, abar.rect.y0 - hdr.rect.y1, 16.0, 1.0, fmt.tprintf("%s Plugins hdr->apply gap", plat))
		testing.expectf(t, ui.rect_h(abar.rect) >= 43.5, "%s Plugins apply bar h >= 44, got %.1f", plat, ui.rect_h(abar.rect))
		testing.expect_value(t, aic.icon, ui.Icon_Kind.Puzzle)
		sdd_expect_near(t, ui.rect_h(abtn.rect), 28.0, 1.0, fmt.tprintf("%s Plugins apply btn h", plat))
		testing.expect_value(t, abtn.icon, ui.Icon_Kind.None)
		sdd_expect_near(t, nm.rect.x0 - card.rect.x0, 40.0, 1.0, fmt.tprintf("%s Plugins text x offset", plat))
		sdd_expect_near(t, ui.rect_w(sw.rect), 32.0, 1.0, fmt.tprintf("%s Plugins switch w", plat))
		sdd_expect_near(t, ui.rect_h(sw.rect), 18.0, 1.0, fmt.tprintf("%s Plugins switch h", plat))
		sdd_expect_near(t, card.rect.x1 - sw.rect.x1, 12.0, 1.0, fmt.tprintf("%s Plugins switch right inset", plat))

		// Narrow 480x600 with very long plugin name + error: switch must never overflow card
		pi_odin_view_resize(v, 480, 600, 1.0)
		long_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			so_sub,
			`","topic":"settings.overview","data":{"providers":[],"plugins":[{"id":"com.example.extremely.long.plugin.identifier.name","title":"An Extremely Long Plugin Display Name That Should Truncate Cleanly","source":"yours","enabled":true,"state":"failed","errors":"Failed to initialize plugin runtime in narrow viewport"}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(long_snap), c.size_t(len(long_snap)), true)
		_ = pi_odin_view_frame(v, 1.5)
		_ = pi_odin_view_frame(v, 1.6)

		ncard, ok_nc := sdd_require_box(t, v, "##plug_grp_yours##card", plat)
		nsw, ok_ns := sdd_require_box(t, v, "##plug_sw_com.example.extremely.long.plugin.identifier.name", plat)
		if !(ok_nc && ok_ns) do return
		testing.expectf(t, ncard.rect.x1 <= 480.5, "%s Narrow Plugins card must not overflow 480 (x1=%.1f)", plat, ncard.rect.x1)
		testing.expectf(t, nsw.rect.x1 <= ncard.rect.x1 - 11.0, "%s Narrow Plugins switch must stay inside card (sw.x1=%.1f card.x1=%.1f)", plat, nsw.rect.x1, ncard.rect.x1)
	}
}

// ============================================================================
// D5: Home Page Coordinates, Vector Wordmark Rasterize/Reset/DPI/Failure & Idle
// ============================================================================
@(test)
test_sdd_d5_home_and_wordmark :: proc(t: ^testing.T) {
	// Part 1: SVG parser rejects unsupported commands; all 4 ROAM paths parse cleanly
	{
		verts := make([dynamic]stbtt.vertex, 0, 64, context.temp_allocator)
		for path_str, i in gpu.ROAM_WORDMARK_PATHS {
			clear(&verts)
			ok := gpu.wordmark_parse_svg_path(path_str, &verts)
			testing.expectf(t, ok && len(verts) > 0, "ROAM path %d must parse cleanly", i)
		}
		clear(&verts)
		bad_cubic := gpu.wordmark_parse_svg_path("M 0 0 C 1 2 3 4 5 6 Z", &verts)
		testing.expect(t, !bad_cubic, "Unsupported SVG command C must fail parsing")
		clear(&verts)
		bad_arc := gpu.wordmark_parse_svg_path("M 0 0 A 5 5 0 0 1 10 10 Z", &verts)
		testing.expect(t, !bad_arc, "Unsupported SVG command A must fail parsing")
	}

	// Part 2: Atlas rasterize once, re-generate after reset & DPI change, fail gracefully without retrying
	{
		atlas: gpu.Font_Atlas
		gpu.font_atlas_init_cpu(&atlas)
		defer gpu.font_atlas_destroy(&atlas)

		r1, ok1 := gpu.font_atlas_get_wordmark(&atlas, 1.0)
		testing.expect(t, ok1 && r1.target_w_px == 298 && r1.bmp_h > 40, "First wordmark rasterization must succeed")
		testing.expect_value(t, atlas.wordmark.rasterize_count, 1)
		// Verify non-zero alpha coverage in rasterized region
		ax0 := int(r1.u0 * f32(gpu.ATLAS_SIZE) + 0.5)
		ay0 := int(r1.v0 * f32(gpu.ATLAS_SIZE) + 0.5)
		nonzero := 0
		for py := ay0; py < ay0 + r1.bmp_h; py += 1 {
			for px := ax0; px < ax0 + r1.bmp_w; px += 1 {
				if atlas.pixels[py * gpu.ATLAS_SIZE + px] > 0 do nonzero += 1
			}
		}
		testing.expectf(t, nonzero > 500, "Wordmark bitmap must have visible inked pixels, got %d", nonzero)

		// Second call at same DPI must NOT re-rasterize
		r2, ok2 := gpu.font_atlas_get_wordmark(&atlas, 1.0)
		testing.expect(t, ok2 && r2.u0 == r1.u0 && r2.v0 == r1.v0, "Cached wordmark must be reused")
		testing.expect_value(t, atlas.wordmark.rasterize_count, 1)

		// Atlas reset must regenerate on next call
		gpu.font_atlas_reset_contents(&atlas)
		_, ok3 := gpu.font_atlas_get_wordmark(&atlas, 1.0)
		testing.expect(t, ok3, "Wordmark must regenerate after font_atlas_reset_contents")
		testing.expect_value(t, atlas.wordmark.rasterize_count, 2)

		// DPI change must regenerate at higher pixel resolution
		r4, ok4 := gpu.font_atlas_get_wordmark(&atlas, 2.0)
		testing.expect(t, ok4 && r4.target_w_px == 596, "Wordmark must regenerate on DPI change to 2.0")
		testing.expect_value(t, atlas.wordmark.rasterize_count, 3)

		// Atlas full / impossible size: must fail without crashing and NOT retry on subsequent frames
		_, ok_fail1 := gpu.font_atlas_get_wordmark(&atlas, 20.0)
		testing.expect(t, !ok_fail1, "Oversized wordmark must fail allocation gracefully")
		rc_after_fail := atlas.wordmark.rasterize_count
		_, ok_fail2 := gpu.font_atlas_get_wordmark(&atlas, 20.0)
		testing.expect(t, !ok_fail2, "Repeated oversized wordmark call must stay failed")
		testing.expect_value(t, atlas.wordmark.rasterize_count, rc_after_fail)
	}

	// Part 3: Layout coordinates on macOS & Windows + zero idle frames + narrow 480x600
	for is_win in ([?]bool{false, true}) {
		plat := is_win ? "Windows" : "macOS"
		tb_h: f32 = is_win ? 48.0 : 38.0
		eng, v, mock := sdd_setup_view(is_win)
		defer sdd_teardown(eng, v, mock)

		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.home.app"}`))
		_ = pi_odin_view_frame(v, 1.0)
		ho_sub := proto.store_topic_sub_id(&v.store, .Home_Overview)
		ho_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			ho_sub,
			`","topic":"home.overview","data":{"globalThings":[{"id":"t1","kind":"doc","title":"Architecture.md","status":"available"}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(ho_snap), c.size_t(len(ho_snap)), true)
		so_sub := proto.store_topic_sub_id(&v.store, .Settings_Overview)
		so_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			so_sub,
			`","topic":"settings.overview","data":{"providers":[{"id":"prov_anth","name":"Anthropic","modelsCount":3,"status":"signedIn"}],"plugins":[]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(so_snap), c.size_t(len(so_snap)), true)
		_ = pi_odin_view_frame(v, 1.2)
		_ = pi_odin_view_frame(v, 1.3)

		hero, ok1 := sdd_require_box(t, v, "##home_hero", plat)
		logo, ok2 := sdd_require_box(t, v, "##home_pi_logo", plat)
		roam, ok3 := sdd_require_box(t, v, "##home_roam", plat)
		tag, ok4 := sdd_require_box(t, v, "##home_tagline", plat)
		cols, ok5 := sdd_require_box(t, v, "##home_cols", plat)
		lcol, ok6 := sdd_require_box(t, v, "##home_lcol", plat)
		rcol, ok7 := sdd_require_box(t, v, "##home_rcol", plat)
		c_cod, ok8 := sdd_require_box(t, v, "##tile_coding", plat)
		c_tour, ok9 := sdd_require_box(t, v, "##tile_around", plat)
		if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9) do return

		sdd_expect_near(t, hero.rect.y0, tb_h + 92.0, 1.0, fmt.tprintf("%s Home hero y0", plat))
		sdd_expect_near(t, hero.rect.y1, tb_h + 164.0, 1.0, fmt.tprintf("%s Home hero y1", plat))
		sdd_expect_near(t, ui.rect_w(logo.rect), 72.0, 1.0, fmt.tprintf("%s Home emblem w", plat))
		sdd_expect_near(t, ui.rect_w(roam.rect), 298.0, 1.0, fmt.tprintf("%s Home wordmark w", plat))
		sdd_expect_near(t, roam.rect.x0 - logo.rect.x1, 22.0, 1.0, fmt.tprintf("%s Home hero gap", plat))
		testing.expect_value(t, roam.aria.label, "Pi Roam")
		sdd_expect_near(t, tag.rect.y0, tb_h + 188.0, 1.0, fmt.tprintf("%s Home tagline y0", plat))
		sdd_expect_near(t, tag.rect.y1, tb_h + 218.0, 1.0, fmt.tprintf("%s Home tagline y1", plat))
		sdd_expect_near(t, cols.rect.y0, tb_h + 248.0, 1.0, fmt.tprintf("%s Home cols y0", plat))
		sdd_expect_near(t, lcol.rect.x0, 263.0, 1.0, fmt.tprintf("%s Home left col x0", plat))
		sdd_expect_near(t, ui.rect_w(lcol.rect), 446.0, 1.0, fmt.tprintf("%s Home left col w", plat))
		sdd_expect_near(t, rcol.rect.x0, 753.0, 1.0, fmt.tprintf("%s Home right col x0", plat))
		sdd_expect_near(t, ui.rect_w(rcol.rect), 424.0, 1.0, fmt.tprintf("%s Home right col w", plat))
		sdd_expect_near(t, rcol.rect.x0 - lcol.rect.x1, 44.0, 1.0, fmt.tprintf("%s Home cols gap", plat))
		sdd_expect_near(t, ui.rect_w(c_cod.rect), 218.0, 1.0, fmt.tprintf("%s Home coding tile w", plat))
		sdd_expect_near(t, ui.rect_h(c_cod.rect), 128.0, 1.0, fmt.tprintf("%s Home coding tile h", plat))
		sdd_expect_near(t, ui.rect_w(c_tour.rect), 218.0, 1.0, fmt.tprintf("%s Home tour tile w", plat))
		sdd_expect_near(t, c_tour.rect.x0 - c_cod.rect.x1, 10.0, 1.0, fmt.tprintf("%s Home tiles gap", plat))

		// Idle frame discipline: settled Home must request 0 frames
		idle := pi_odin_view_frame(v, 2.0)
		testing.expectf(t, !idle, "%s Home must not request idle frames when static", plat)

		// Narrow 480x600: no horizontal overflow
		pi_odin_view_resize(v, 480, 600, 1.0)
		_ = pi_odin_view_frame(v, 2.2)
		_ = pi_odin_view_frame(v, 2.3)
		nlcol, ok_nl := sdd_require_box(t, v, "##home_lcol", plat)
		nrcol, ok_nr := sdd_require_box(t, v, "##home_rcol", plat)
		if !(ok_nl && ok_nr) do return
		testing.expectf(t, nlcol.rect.x1 <= 480.5, "%s Narrow Home left col must fit 480 (x1=%.1f)", plat, nlcol.rect.x1)
		testing.expectf(t, nrcol.rect.x1 <= 480.5, "%s Narrow Home right col must fit 480 (x1=%.1f)", plat, nrcol.rect.x1)
	}
}

// ============================================================================
// D6: Start Page Coordinates, Bold {place} Split (EN + zh-Hans) & Square Button
// ============================================================================
@(test)
test_sdd_d6_start_page :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		for lang in ([?]ui.Language_Pref{.En, .Zh_Hans}) {
			eng, v, mock := sdd_setup_view(is_win, 1440.0, 900.0, lang)
			defer sdd_teardown(eng, v, mock)

			pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/-/~new/p1?app=pi.coding.app"}`))
			_ = pi_odin_view_frame(v, 1.0)
			_ = pi_odin_view_frame(v, 1.1)
			ctx := fmt.tprintf("%s/%v", is_win ? "Windows" : "macOS", lang)

			logo, ok1 := sdd_require_box(t, v, "##start_pi_logo", ctx)
			h2, ok2 := sdd_require_box(t, v, "##start_h2", ctx)
			proj, ok3 := sdd_require_box(t, v, "##start_proj_sel", ctx)
			pname, ok4 := sdd_require_box(t, v, "##start_proj_name", ctx)
			comp, ok5 := sdd_require_box(t, v, "##start_comp_wrap", ctx)
			around, ok6 := sdd_require_box(t, v, "##start_around", ctx)
			if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6) do return

			sdd_expect_near(t, ui.rect_w(logo.rect), 52.0, 1.0, fmt.tprintf("%s Start emblem w", ctx))
			sdd_expect_near(t, ui.rect_h(logo.rect), 52.0, 1.0, fmt.tprintf("%s Start emblem h", ctx))
			sdd_expect_near(t, h2.rect.y0 - logo.rect.y1, 16.0, 1.0, fmt.tprintf("%s Start logo->h2 gap", ctx))
			sdd_expect_near(t, ui.rect_h(h2.rect), 25.0, 1.0, fmt.tprintf("%s Start h2 h", ctx))
			sdd_expect_near(t, proj.rect.y0 - h2.rect.y1, 26.0, 1.0, fmt.tprintf("%s Start h2->proj gap", ctx))
			sdd_expect_near(t, ui.rect_h(proj.rect), 28.0, 1.0, fmt.tprintf("%s Start proj h", ctx))
			sdd_expect_near(t, comp.rect.y0 - proj.rect.y1, 10.0, 1.0, fmt.tprintf("%s Start proj->comp gap", ctx))
			sdd_expect_near(t, around.rect.y0 - comp.rect.y1, 34.0, 1.0, fmt.tprintf("%s Start comp->around gap", ctx))
			sdd_expect_near(t, ui.rect_h(around.rect), 32.0, 1.0, fmt.tprintf("%s Start around h", ctx))
			testing.expect_value(t, around.style.border_radius, [4]f32{0, 0, 0, 0})

			// Bold {place} split in both EN and zh-Hans
			testing.expect_value(t, pname.text, "pi-roam-odin")
			testing.expect_value(t, pname.style.font.weight, 600)
			if pre, ok_pre := sdd_require_box(t, v, "##start_proj_pre", ctx); ok_pre {
				testing.expect_value(t, pre.style.font.weight, 400)
			}
			if lang == .Zh_Hans {
				if suf, ok_suf := sdd_require_box(t, v, "##start_proj_suf", ctx); ok_suf {
					testing.expect_value(t, suf.style.font.weight, 400)
					testing.expect(t, strings.contains(suf.text, "中工作"), "zh-Hans suffix must contain 中工作")
				}
			}
		}
	}
}

// ============================================================================
// D7: Session Info Underline Tabs & Centered 860dp Content
// ============================================================================
@(test)
test_sdd_d7_session_info_tabs_and_center :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		plat := is_win ? "Windows" : "macOS"
		tb_h: f32 = is_win ? 48.0 : 38.0
		eng, v, mock := sdd_setup_view(is_win)
		defer sdd_teardown(eng, v, mock)

		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
		ui.panes_set_single_group(&v.shell.panes, {.Chat, .Session_Info}, .Session_Info)
		v.shell.session_info_tab = .Overview
		_ = pi_odin_view_frame(v, 1.0)
		si_sub := proto.store_topic_sub_id(&v.store, .Session_Info)
		testing.expectf(t, len(si_sub) > 0, "%s: session.info must be subscribed", plat)
		si_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			si_sub,
			`","topic":"session.info","data":{"session":"ses_1","overview":{"model":"claude-opus-4-6","thinking":"high","workingDir":"/repo","branch":"main","tokensUsed":12000,"costUsd":0.15},"trace":[{"step":"llm","ms":420,"status":"ok"}],"prompt":"System prompt line","tasks":[]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(si_snap), c.size_t(len(si_snap)), true)
		_ = pi_odin_view_frame(v, 1.2)
		_ = pi_odin_view_frame(v, 1.3)

		hdr, ok1 := sdd_require_box(t, v, "##si_hdr_0", plat)
		t0, ok2 := sdd_require_box(t, v, "##si_tab_0_0", plat)
		t1, ok3 := sdd_require_box(t, v, "##si_tab_0_1", plat)
		ref_b, ok4 := sdd_require_box(t, v, "##si_ref_0", plat)
		cl_b, ok5 := sdd_require_box(t, v, "##si_cl_0", plat)
		inner, ok6 := sdd_require_box(t, v, "##si_ov_inner_0", plat)
		if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6) do return

		sdd_expect_near(t, hdr.rect.y0, tb_h, 1.0, fmt.tprintf("%s SessionInfo hdr y0", plat))
		sdd_expect_near(t, ui.rect_h(hdr.rect), 36.0, 1.0, fmt.tprintf("%s SessionInfo hdr h", plat))
		sdd_expect_near(t, ui.rect_h(t0.rect), 36.0, 1.0, fmt.tprintf("%s SessionInfo tab h", plat))
		sdd_expect_near(t, t1.rect.x0 - t0.rect.x1, 16.0, 1.0, fmt.tprintf("%s SessionInfo tab gap", plat))
		testing.expect(t, t0.aria.selected && !t1.aria.selected, "Overview tab must be selected in a11y")
		sdd_expect_near(t, ui.rect_w(ref_b.rect), 28.0, 1.0, fmt.tprintf("%s SessionInfo refresh w", plat))
		sdd_expect_near(t, ui.rect_w(cl_b.rect), 28.0, 1.0, fmt.tprintf("%s SessionInfo classic w", plat))
		sdd_expect_near(t, ref_b.icon_size, 14.0, 0.1, fmt.tprintf("%s SessionInfo refresh icon size", plat))
		testing.expect_value(t, ref_b.icon, ui.Icon_Kind.Refresh_CW)
		// Centered 860dp content inside 252..1434 pane -> 413..1273
		sdd_expect_near(t, inner.rect.x0, 413.0, 1.0, fmt.tprintf("%s SessionInfo inner x0", plat))
		sdd_expect_near(t, inner.rect.x1, 1273.0, 1.0, fmt.tprintf("%s SessionInfo inner x1", plat))
		sdd_expect_near(t, ui.rect_w(inner.rect), 860.0, 1.0, fmt.tprintf("%s SessionInfo inner w", plat))
	}
}

// ============================================================================
// D8: Inbox List Rows, Single-Row Detail Header (584dp), Anchor Jump & Narrow
// ============================================================================
@(test)
test_sdd_d8_inbox_detail_and_list :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		plat := is_win ? "Windows" : "macOS"
		tb_h: f32 = is_win ? 48.0 : 38.0
		eng, v, mock := sdd_setup_view(is_win)
		defer sdd_teardown(eng, v, mock)

		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
		_ = pi_odin_view_frame(v, 1.0)
		inb_sub := proto.store_topic_sub_id(&v.store, .Inbox_List)
		testing.expectf(t, len(inb_sub) > 0, "%s: inbox.list must be subscribed", plat)
		inb_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			inb_sub,
			`","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.question","title":"Keep compatibility shim?","question":"Keep compatibility shim?","why":"Paused at step 3/5.","asker":"Pi","choices":["Keep","Drop"],"canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e42"},"createdAt":1766563200000},{"id":"req_nosess","kind":"pi.things.elevation","title":"System elevation","why":"No session attached.","asker":"Pi","canAnswer":true,"createdAt":1766563200000}],"history":[{"id":"h_1","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.question","title":"Run tests?","outcome":"resolved","by":"Ann","answer":"Yes","asker":"Pi","resolvedAt":1766563100000}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(inb_snap), c.size_t(len(inb_snap)), true)
		ui.shell_set_inbox_selected_id(&v.shell, "req_1")
		_ = pi_odin_view_frame(v, 1.2)
		_ = pi_odin_view_frame(v, 1.3)

		// Detail content width 584dp (`780..1364`), header y0 = tb_h + 66 (`104` macOS, `114` Windows)
		dhdr, ok1 := sdd_require_box(t, v, "##inb_rc_req_1_dhdr", plat)
		tile, ok2 := sdd_require_box(t, v, "##inb_rc_req_1_ictile", plat)
		ttl, ok3 := sdd_require_box(t, v, "##inb_rc_req_1_title", plat)
		pstat, ok4 := sdd_require_box(t, v, "##inb_rc_req_1_pstat", plat)
		lnk, ok5 := sdd_require_box(t, v, "##inb_rc_req_1_open_sess", plat)
		if !(ok1 && ok2 && ok3 && ok4 && ok5) do return

		sdd_expect_near(t, dhdr.rect.x0, 780.0, 1.0, fmt.tprintf("%s Inbox detail x0", plat))
		sdd_expect_near(t, dhdr.rect.x1, 1364.0, 1.0, fmt.tprintf("%s Inbox detail x1", plat))
		sdd_expect_near(t, ui.rect_w(dhdr.rect), 584.0, 1.0, fmt.tprintf("%s Inbox detail w", plat))
		sdd_expect_near(t, dhdr.rect.y0, tb_h + 66.0, 1.0, fmt.tprintf("%s Inbox detail header y0", plat))
		sdd_expect_near(t, ui.rect_w(tile.rect), 28.0, 1.0, fmt.tprintf("%s Inbox icon tile w", plat))
		sdd_expect_near(t, ui.rect_h(tile.rect), 28.0, 1.0, fmt.tprintf("%s Inbox icon tile h", plat))
		sdd_expect_near(t, tile.icon_size, 15.0, 0.1, fmt.tprintf("%s Inbox icon tile icon_size", plat))
		sdd_expect_near(t, ttl.rect.y0 - dhdr.rect.y1, 16.0, 1.0, fmt.tprintf("%s Inbox header->title gap", plat))
		testing.expect_value(t, pstat.role, ui.UI_Role.Status)
		testing.expect(t, len(pstat.aria.label) > 0, "Status pill must keep a11y label")

		// Removed legacy controls must not exist
		testing.expect(t, sdd_find_box(v, "##inb_open_conv") == nil, "Top bar Open in session button must be removed")
		testing.expect(t, sdd_find_box(v, "##inb_ctx_h") == nil, "Bottom Context card must be removed")

		// Waiting list row: 14dp muted icon, aria.label includes kind
		wic, ok_w1 := sdd_require_box(t, v, "##inb_wic_0", plat)
		wrow, ok_w2 := sdd_require_box(t, v, "##inb_wrow_req_1_0", plat)
		if !(ok_w1 && ok_w2) do return
		sdd_expect_near(t, wic.icon_size, 14.0, 0.1, fmt.tprintf("%s Inbox list icon size", plat))
		testing.expect(t, strings.contains(wrow.aria.label, "Question"), "Waiting row aria.label must include kind")

		// Clicking header link preserves anchor jump
		cx := (lnk.rect.x0 + lnk.rect.x1) * 0.5
		cy := (lnk.rect.y0 + lnk.rect.y1) * 0.5
		ev_mv := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = cx, y = cy}
		ev_dn := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = cx, y = cy}
		ev_up := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = cx, y = cy}
		_ = pi_odin_view_pointer(v, &ev_mv)
		_ = pi_odin_view_pointer(v, &ev_dn)
		_ = pi_odin_view_pointer(v, &ev_up)
		_ = pi_odin_view_frame(v, 1.41)
		testing.expect(t, v.shell.pending_jump.active && v.shell.pending_jump.entry_id == "e42", "Header link must jump with anchor")

		// Return to Inbox and select item without session_id: link must NOT appear
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
		ui.shell_set_inbox_selected_id(&v.shell, "req_nosess")
		_ = pi_odin_view_frame(v, 1.5)
		_ = pi_odin_view_frame(v, 1.6)
		_, _ = sdd_require_box(t, v, "##inb_rc_req_nosess_dhdr", plat)
		testing.expect(t, sdd_find_box(v, "##inb_rc_req_nosess_open_sess") == nil, "Link must be hidden when session_id is empty")

		// History tab: status pill and outcome on same horizontal line with 8dp gap
		v.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&v.shell, "h_1")
		v.dirty = true
		_ = pi_odin_view_frame(v, 1.7)
		_ = pi_odin_view_frame(v, 1.8)
		hp, ok_hp := sdd_require_box(t, v, "##inb_hp_0", plat)
		hout, ok_ho := sdd_require_box(t, v, "##inb_hout_0", plat)
		if !(ok_hp && ok_ho) do return
		sdd_expect_near(t, hout.rect.x0 - hp.rect.x1, 8.0, 1.0, fmt.tprintf("%s History pill->outcome gap", plat))
		testing.expectf(t, abs((hp.rect.y0 + hp.rect.y1) * 0.5 - (hout.rect.y0 + hout.rect.y1) * 0.5) <= 2.0, "%s History pill and outcome must be on same row", plat)
		_, _ = sdd_require_box(t, v, "##inb_h_h_1_dhdr", plat)
		_, _ = sdd_require_box(t, v, "##inb_h_h_1_open_sess", plat)

		// Narrow 480x600: no horizontal overflow
		v.shell.inbox_history_tab = false
		ui.shell_set_inbox_selected_id(&v.shell, "req_1")
		pi_odin_view_resize(v, 480, 600, 1.0)
		_ = pi_odin_view_frame(v, 2.0)
		_ = pi_odin_view_frame(v, 2.1)
		nrpod, ok_np := sdd_require_box(t, v, "##inbox_right_pod", plat)
		ndhdr, ok_nd := sdd_require_box(t, v, "##inb_rc_req_1_dhdr", plat)
		if !(ok_np && ok_nd) do return
		testing.expectf(t, nrpod.rect.x1 <= 480.5, "%s Narrow Inbox right pod must fit 480 (x1=%.1f)", plat, nrpod.rect.x1)
		testing.expectf(t, ndhdr.rect.x1 <= nrpod.rect.x1 + 0.5, "%s Narrow Inbox detail header must stay inside right pod", plat)
	}
}

// ============================================================================
// D9 + D10: Terminals List (156dp / 40dp), Files Tree (26dp pitch) & New Icons
// ============================================================================
@(test)
test_sdd_d9_d10_terminals_files_and_icons :: proc(t: ^testing.T) {
	eng, v, mock := sdd_setup_view(false)
	defer sdd_teardown(eng, v, mock)

	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Terminals, 0.48, 1)
	_ = pi_odin_view_frame(v, 1.0)

	tm_sub := proto.store_topic_sub_id(&v.store, .Terminals_List)
	testing.expect(t, len(tm_sub) > 0, "terminals.list must be subscribed")
	tm_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		tm_sub,
		`","topic":"terminals.list","data":{"rows":[{"id":"t1","title":"zsh","running":true},{"id":"t2","title":"bench","running":false}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(tm_snap), c.size_t(len(tm_snap)), true)
	_ = pi_odin_view_frame(v, 1.2)
	_ = pi_odin_view_frame(v, 1.3)

	tlist, ok1 := sdd_require_box(t, v, "##term_list_1", "Terminals")
	r0, ok2 := sdd_require_box(t, v, "##tm_r_1_0", "Terminals")
	r1, ok3 := sdd_require_box(t, v, "##tm_r_1_1", "Terminals")
	ic0, ok4 := sdd_require_box(t, v, "##tm_ic_1_0", "Terminals")
	dot0, ok5 := sdd_require_box(t, v, "##tm_d_1_0", "Terminals")
	if !(ok1 && ok2 && ok3 && ok4 && ok5) do return
	sdd_expect_near(t, ui.rect_w(tlist.rect), 156.0, 1.0, "Terminals list width")
	sdd_expect_near(t, ui.rect_h(r0.rect), 40.0, 1.0, "Terminal row 0 height")
	sdd_expect_near(t, r1.rect.y0 - r0.rect.y0, 40.0, 0.5, "Terminal row pitch")
	testing.expect_value(t, ic0.icon, ui.Icon_Kind.Square_Terminal)
	sdd_expect_near(t, ic0.icon_size, 14.0, 0.1, "Terminal row icon size")
	sdd_expect_near(t, ui.rect_w(dot0.rect), 7.0, 0.5, "Running dot width")
	testing.expect(t, sdd_find_box(v, "##tm_d_1_1") == nil, "Exited terminal must not show running dot")
	// D10: Terminals tab uses Square_Terminal
	testing.expect_value(t, ui.pane_kind_icon(.Terminals), ui.Icon_Kind.Square_Terminal)

	// Switch to Files and verify 26dp row pitch (0 gap) + Refresh_CW icon
	ui.panes_open_tab(&v.shell.panes, .Files, 1)
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.4)
	ft_sub := proto.store_topic_sub_id(&v.store, .Files_Tree)
	testing.expect(t, len(ft_sub) > 0, "files.tree must be subscribed")
	ft_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		ft_sub,
		`","topic":"files.tree","data":{"path":"/repo","entries":[{"name":"a.odin","path":"/repo/a.odin","isDir":false},{"name":"b.odin","path":"/repo/b.odin","isDir":false}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ft_snap), c.size_t(len(ft_snap)), true)
	_ = pi_odin_view_frame(v, 1.6)
	_ = pi_odin_view_frame(v, 1.7)

	testing.expect_value(t, ui.FILES_TREE_ROW_GAP_DP, f32(0.0))
	testing.expect_value(t, ui.FILES_TREE_STRIDE_DP, f32(26.0))
	f_ref, ok_fr := sdd_require_box(t, v, "##files_refresh_1", "Files")
	fa, ok_fa := sdd_require_box(t, v, fmt.tprintf("##ft_f_1_%016x", ui.ui_hash_str64("/repo/a.odin")), "Files")
	fb, ok_fb := sdd_require_box(t, v, fmt.tprintf("##ft_f_1_%016x", ui.ui_hash_str64("/repo/b.odin")), "Files")
	if !(ok_fr && ok_fa && ok_fb) do return
	testing.expect_value(t, f_ref.icon, ui.Icon_Kind.Refresh_CW)
	sdd_expect_near(t, fb.rect.y0 - fa.rect.y0, 26.0, 0.5, "Files tree row pitch (0 gap)")

	// Switch to Changes and verify Refresh_CW + File_Plus for added/untracked files
	ui.panes_open_tab(&v.shell.panes, .Changes, 1)
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.8)
	gs_sub := proto.store_topic_sub_id(&v.store, .Git_Status)
	testing.expect(t, len(gs_sub) > 0, "git.status must be subscribed")
	gs_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		gs_sub,
		`","topic":"git.status","data":{"state":"normal","branch":"main","root":"/repo","changedFiles":[{"path":"new_file.odin","status":"A","additions":10,"deletions":0},{"path":"old_file.odin","status":"M","additions":2,"deletions":1}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(gs_snap), c.size_t(len(gs_snap)), true)
	_ = pi_odin_view_frame(v, 2.0)
	_ = pi_odin_view_frame(v, 2.1)

	c_ref, ok_cr := sdd_require_box(t, v, "##diff_refresh_1", "Changes")
	if !ok_cr do return
	testing.expect_value(t, c_ref.icon, ui.Icon_Kind.Refresh_CW)
	found_plus := false
	found_code := false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.icon == .File_Plus do found_plus = true
		if b.icon == .File_Code do found_code = true
	}
	testing.expect(t, found_plus, "Added file in Changes must use File_Plus icon")
	testing.expect(t, found_code, "Modified file in Changes must use File_Code icon")
}
