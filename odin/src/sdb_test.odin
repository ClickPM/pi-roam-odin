package pi_odin

import "core:c"
import "core:fmt"
import "core:strings"
import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// SD-B Verification Suite (B1–B10 + B11 idle/leak discipline)
// ============================================================================

@(private)
sdb_send_key :: proc(v: ^View, key_id: ui.Key_Id, mods: u32 = 0, is_repeat: bool = false, phase: i32 = 1) -> bool {
	ev := Key_Event{
		struct_size = size_of(Key_Event),
		phase       = phase,
		key_code    = ui.key_code_for(v.store.host_ctx.platform, key_id),
		modifiers   = mods,
		is_repeat   = is_repeat,
	}
	return pi_odin_view_key(v, &ev)
}

@(private)
sdb_send_step :: proc(v: ^View, step: ui.Key_Binding_Step, is_repeat: bool = false) -> bool {
	return sdb_send_key(v, step.key, step.mods, is_repeat)
}

@(private)
sdb_clear_msgs :: proc(hs: ^Mock_Host_State) {
	for s in hs.page_sends do delete(s)
	clear(&hs.page_sends)
	for s in hs.transport_sends do delete(s)
	clear(&hs.transport_sends)
}

@(private)
sdb_count_toggles :: proc(hs: ^Mock_Host_State) -> int {
	n := 0
	for s in hs.page_sends {
		if s == `{"type":"toggle"}` do n += 1
	}
	return n
}

@(private)
sdb_connect_coding :: proc(hs: ^Mock_Host_State, v: ^View, sessions_json: string, active_route: string = "/at/w/ses_1?app=pi.coding.app") {
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root","userName":"Alice"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	route_msg := tjson_id(`{"type":"route","entry":"%s"}`, active_route)
	pi_odin_view_page_message(v, string_to_str(route_msg))
	_ = pi_odin_view_frame(v, 1.0)

	sess_sub := v.subs.active[.Sessions_List].sub_id
	if len(sess_sub) > 0 && len(sessions_json) > 0 {
		snap := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":`, sessions_json, `}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap), c.size_t(len(snap)), true)
		_ = pi_odin_view_frame(v, 1.05)
	}
}

// ----------------------------------------------------------------------------
// B1: Sidebar Archive expands real archived sessions, click = restore & open
// ----------------------------------------------------------------------------
@(test)
test_sdb_b1_archive_expand_restore_and_error :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1280.0, 800.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	sessions_data := `{"projects":[],"rows":[` +
		`{"id":"ses_1","title":"Active One","updatedAt":1776000500000,"pinned":false,"archived":false},` +
		`{"id":"ses_arch_new","title":"Archived Newer","updatedAt":1776000400000,"pinned":false,"archived":true},` +
		`{"id":"ses_arch_old","title":"Archived Older","updatedAt":1776000200000,"pinned":false,"archived":true}` +
		`]}`
	sdb_connect_coding(&hs, v, sessions_data)
	sdb_clear_msgs(&hs)

	// 1. Expand Archive
	arch_hdr := sda_find_box(v, "##rail_archive")
	testing.expect(t, arch_hdr != nil, "Archive header row must exist")
	if arch_hdr == nil do return
	sda_click_box(v, arch_hdr, 1.2)
	testing.expect(t, v.shell.archive_expanded, "clicking Archive must expand it")

	row_new := sda_find_box(v, "##rail_arch_item_1")
	row_old := sda_find_box(v, "##rail_arch_item_2")
	cls_row := sda_find_box(v, "##rail_arch_classic")
	testing.expect(t, row_new != nil && row_old != nil, "archived rows must render in plugin order")
	testing.expect(t, cls_row != nil, "View all in Classic row must render when Archive is expanded")
	if row_new == nil || row_old == nil || cls_row == nil do return

	testing.expect(t, row_new.rect.y0 < row_old.rect.y0, "newer archived session must appear before older (plugin order)")
	testing.expect(t, row_old.rect.y0 < cls_row.rect.y0, "View all in Classic must appear at end of archive list")
	testing.expect_value(t, ui.rect_h(row_new.rect), f32(32.0))
	testing.expect_value(t, row_new.style.padding[0], f32(32.0))
	testing.expect(t, strings.contains(row_new.aria.label, "Restore and open"), "archived row aria label must describe restore and open")

	// Right-click on archived row must NOT open session context menu (.Root_Session)
	rclick := Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = 1,
		button        = 2,
		x             = (row_new.rect.x0 + row_new.rect.x1) * 0.5,
		y             = (row_new.rect.y0 + row_new.rect.y1) * 0.5,
		timestamp_sec = 1.3,
	}
	_ = pi_odin_view_pointer(v, &rclick)
	testing.expect(t, v.shell.menu.root_sub_id != .Root_Session, "archived rows must NOT open session context menu")
	_ = sdb_send_key(v, .Escape)
	_ = pi_odin_view_frame(v, 1.35)

	// 2. Click archived row -> sends exactly ONE sessions.archive(archived:false), does NOT navigate before result
	sdb_clear_msgs(&hs)
	row_new = sda_find_box(v, "##rail_arch_item_1")
	sda_click_box(v, row_new, 1.4)

	arch_calls := 0
	for msg in hs.transport_sends {
		if strings.contains(msg, `"method":"sessions.archive"`) &&
		   strings.contains(msg, `"session":"ses_arch_new"`) &&
		   strings.contains(msg, `"archived":false`) {
			arch_calls += 1
		}
	}
	testing.expect_value(t, arch_calls, 1)
	testing.expect_value(t, v.store.active_session_id, "ses_1")

	// Clicking the same row while restore is in-flight must be ignored (disabled)
	row_new = sda_find_box(v, "##rail_arch_item_1")
	testing.expect(t, row_new != nil && row_new.aria.disabled, "in-flight archived row must be disabled")
	sda_click_box(v, row_new, 1.5)
	arch_calls_after := 0
	for msg in hs.transport_sends {
		if strings.contains(msg, `"method":"sessions.archive"`) do arch_calls_after += 1
	}
	testing.expect_value(t, arch_calls_after, 1)

	// 3. Deliver success result -> NOW navigates to ses_arch_new
	cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	ok_res := tjson_id(`{"kind":"result","callId":"%s","data":{}}`, cid)
	pi_odin_view_transport_recv(v, raw_data(ok_res), c.size_t(len(ok_res)), true)
	_ = pi_odin_view_frame(v, 1.6)
	testing.expect_value(t, v.store.active_session_id, "ses_arch_new")
	testing.expect(t, strings.contains(v.store.route, "ses_arch_new"), "must navigate to restored session after success")

	// 4. Click second archived row -> deliver error -> stays on ses_arch_new, shows toast, re-enables row
	sdb_clear_msgs(&hs)
	row_old = sda_find_box(v, "##rail_arch_item_2")
	testing.expect(t, row_old != nil, "second archived row must remain visible")
	sda_click_box(v, row_old, 1.7)
	cid2 := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	err_res := tjson_id(`{"kind":"error","callId":"%s","code":"denied","message":"cannot restore"}`, cid2)
	pi_odin_view_transport_recv(v, raw_data(err_res), c.size_t(len(err_res)), true)
	_ = pi_odin_view_frame(v, 1.8)
	testing.expect_value(t, v.store.active_session_id, "ses_arch_new")
	testing.expect(t, v.shell.toast_active && strings.contains(v.shell.toast_msg, "cannot restore"), "restore error must show error toast")
	row_old = sda_find_box(v, "##rail_arch_item_2")
	testing.expect(t, row_old != nil && !row_old.aria.disabled, "row must be re-enabled after restore error")

	// 5. Empty archived list shows empty notice + View all in Classic (clicking emits toggle)
	sess_sub := v.subs.active[.Sessions_List].sub_id
	empty_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Active One","updatedAt":1776000500000,"pinned":false,"archived":false}]}}`, sess_sub)
	pi_odin_view_transport_recv(v, raw_data(empty_snap), c.size_t(len(empty_snap)), true)
	_ = pi_odin_view_frame(v, 2.0)
	testing.expect(t, sda_find_box(v, "##rail_arch_empty") != nil, "empty archive must render empty notice")
	cls_row = sda_find_box(v, "##rail_arch_classic")
	testing.expect(t, cls_row != nil, "empty archive must still render View all in Classic")
	sdb_clear_msgs(&hs)
	sda_click_box(v, cls_row, 2.1)
	testing.expect_value(t, sdb_count_toggles(&hs), 1)
}

// ----------------------------------------------------------------------------
// B2: Narrow tab strip matrix sweep (480..1200 step 40 × platforms × locales ×
//     rail states × tab sets + macOS 329 toolbar) + split ratio preservation
// ----------------------------------------------------------------------------
@(test)
test_sdb_b2_narrow_tabs_matrix_and_split_bounds :: proc(t: ^testing.T) {
	check_combo :: proc(t: ^testing.T, v: ^View, win_w: f32, plat: proto.Platform_Kind, mac_toolbar_329: bool, ctx_desc: string) {
		// 1. Check right controls stay in bounds and clear of macOS 329 toolbar & Windows right inset
		cls := sda_find_box(v, "##tb_engine_classic")
		acct := sda_find_box(v, "##tb_acct_btn")
		testing.expect(t, cls != nil && acct != nil, fmt.tprintf("%s: Classic & Account must exist", ctx_desc))
		if cls == nil || acct == nil do return

		right_safe := ui.titlebar_compute_right_inset(win_w, v.store.host_ctx, v.store.areas)
		testing.expect(t, acct.rect.x1 <= win_w - right_safe + 1.5, fmt.tprintf("%s: Account x1=%.1f exceeds right limit %.1f", ctx_desc, acct.rect.x1, win_w - right_safe))
		testing.expect(t, cls.rect.x0 >= 0.0 && acct.rect.x1 <= win_w + 0.5, fmt.tprintf("%s: right controls out of window [0, %.0f]", ctx_desc, win_w))
		if plat == .MacOS && mac_toolbar_329 {
			testing.expect(t, cls.rect.x0 >= 328.0, fmt.tprintf("%s: Classic x0=%.1f intrudes into 329dp macOS toolbar", ctx_desc, cls.rect.x0))
		}

		// 2. Check all active tabs, close buttons, and `+` buttons in the current frame
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if .Hidden in b.flags do continue

			// Active tab must be 100% visible inside its scissor
			if b.role == .Tab && b.aria.selected {
				vis := ui.rect_intersect(b.rect, b.scissor_rect)
				testing.expect(t, ui.rect_w(vis) >= ui.rect_w(b.rect) - 1.5,
					fmt.tprintf("%s: active tab '%s' clipped (vis=%.1f < full=%.1f)", ctx_desc, b.aria.label, ui.rect_w(vis), ui.rect_w(b.rect)))
				if plat == .MacOS && mac_toolbar_329 && b.rect.y0 < 51.0 {
					testing.expect(t, b.rect.x0 >= 328.0, fmt.tprintf("%s: Row-1 tab x0=%.1f y0=%.1f intrudes into 329dp toolbar (areas.x=%.1f h=%.1f recv=%v)", ctx_desc, b.rect.x0, b.rect.y0, v.store.areas.titlebar_x, v.store.areas.titlebar_h, v.store.areas.received))
				}
			}

			// Tab close button must stay inside parent tab AND unclipped
			if b.icon == .X && b.parent != nil && b.parent.role == .Tab {
				vis := ui.rect_intersect(b.rect, b.scissor_rect)
				testing.expect(t, b.rect.x0 >= b.parent.rect.x0 - 0.5 && b.rect.x1 <= b.parent.rect.x1 + 0.5,
					fmt.tprintf("%s: tab close button [%.1f..%.1f] escapes tab [%.1f..%.1f]", ctx_desc, b.rect.x0, b.rect.x1, b.parent.rect.x0, b.parent.rect.x1))
				testing.expect(t, ui.rect_w(vis) >= 17.5,
					fmt.tprintf("%s: tab close button clipped (vis_w=%.1f)", ctx_desc, ui.rect_w(vis)))
			}

			// `+` Add View button must be unclipped and never overlap right controls
			if b.icon == .Plus && b.role == .Button && (b.a11y_id == 0) && b.parent != nil && ui.rect_w(b.rect) > 20.0 && ui.rect_w(b.rect) < 28.0 {
				vis := ui.rect_intersect(b.rect, b.scissor_rect)
				testing.expect(t, ui.rect_w(vis) >= 25.5,
					fmt.tprintf("%s: + button clipped (vis_w=%.1f)", ctx_desc, ui.rect_w(vis)))
				ov_cls := ui.rect_intersect(b.rect, cls.rect)
				ov_acc := ui.rect_intersect(b.rect, acct.rect)
				testing.expect(t, ui.rect_w(ov_cls) < 0.5 || ui.rect_h(ov_cls) < 0.5,
					fmt.tprintf("%s: + button overlaps Classic button", ctx_desc))
				testing.expect(t, ui.rect_w(ov_acc) < 0.5 || ui.rect_h(ov_acc) < 0.5,
					fmt.tprintf("%s: + button overlaps Account button", ctx_desc))
			}
		}
	}

	// Reuse a single view across the entire matrix sweep so it finishes in < 2 seconds.
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .Windows, 1200.0, 800.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"Demo","updatedAt":1776000500000,"pinned":false,"archived":false}]}`)
	// Populate Git_Status with 12 changed files via real snap so Changes tab badge count exercises widest non-Chat tab!
	if git_sub := v.subs.active[.Git_Status].sub_id; len(git_sub) > 0 {
		git_snap := tjson_id(
			`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_1","state":"normal","scope":"uncommitted","changedFiles":[{"path":"a.odin","status":"M"},{"path":"b.odin","status":"M"}],"folders":[{"path":"src","files":10}]}}`,
			git_sub,
		)
		pi_odin_view_transport_recv(v, raw_data(git_snap), c.size_t(len(git_snap)), true)
		_ = pi_odin_view_frame(v, 1.1)
	}

	setup_tabs :: proc(v: ^View, all_five: bool) {
		context = v.ctx
		clear(&v.shell.panes.groups[0].tabs)
		clear(&v.shell.panes.groups[1].tabs)
		v.shell.panes.split_count = 2
		v.shell.panes.zoomed = false
		append(&v.shell.panes.groups[0].tabs, ui.Pane_Kind.Chat)
		v.shell.panes.groups[0].active_tab = .Chat
		if all_five {
			append(&v.shell.panes.groups[1].tabs, ui.Pane_Kind.Changes, ui.Pane_Kind.Files, ui.Pane_Kind.Terminals, ui.Pane_Kind.Session_Settings, ui.Pane_Kind.Session_Info)
			v.shell.panes.groups[1].active_tab = .Session_Settings
		} else {
			append(&v.shell.panes.groups[1].tabs, ui.Pane_Kind.Changes, ui.Pane_Kind.Files, ui.Pane_Kind.Terminals)
			v.shell.panes.groups[1].active_tab = .Changes
		}
		v.shell.panes.active_group = 1
	}

	Config :: struct {
		plat:        proto.Platform_Kind,
		mac_329:     bool,
		host_json:   string,
		areas_json:  string,
		label:       string,
	}
	configs := [3]Config{
		{.Windows, false, `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1054,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`, "win"},
		{.MacOS, false, `{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}`, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1124,"h":38},"insets":{"top":38,"right":0,"bottom":0,"left":76},"dpr":1.0}`, "mac"},
		{.MacOS, true, `{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}`, `{"type":"areas","titlebar":{"x":329,"y":0,"w":871,"h":52},"insets":{"top":52,"right":0,"bottom":0,"left":78},"dpr":1.0}`, "mac329"},
	}
	langs := [2]ui.Language_Pref{.En, .Zh_Hans}

	t_now: f64 = 2.0
	for cfg in configs {
		pi_odin_view_page_message(v, string_to_str(cfg.host_json))
		for lang in langs {
			view_set_language_pref(v, lang)
			for collapsed in ([2]bool{false, true}) {
				for all_five in ([2]bool{false, true}) {
					setup_tabs(v, all_five)
					v.shell.rail_collapsed = collapsed
					for w_i := 480; w_i <= 1200; w_i += 40 {
						win_w := f32(w_i)
						// Keep safe areas titlebar_w consistent with win_w
						if cfg.plat == .Windows {
							a := tjson_id(`{"type":"areas","titlebar":{"x":0,"y":0,"w":%s,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`, fmt.tprintf("%d", max(0, w_i - 146)))
							pi_odin_view_page_message(v, string_to_str(a))
						} else if cfg.mac_329 {
							a := tjson_id(`{"type":"areas","titlebar":{"x":329,"y":0,"w":%s,"h":52},"insets":{"top":52,"right":0,"bottom":0,"left":78},"dpr":1.0}`, fmt.tprintf("%d", max(0, w_i - 329)))
							pi_odin_view_page_message(v, string_to_str(a))
						} else {
							a := tjson_id(`{"type":"areas","titlebar":{"x":76,"y":0,"w":%s,"h":38},"insets":{"top":38,"right":0,"bottom":0,"left":76},"dpr":1.0}`, fmt.tprintf("%d", max(0, w_i - 76)))
							pi_odin_view_page_message(v, string_to_str(a))
						}
						pi_odin_view_resize(v, win_w, 720.0, 1.0)
						_ = pi_odin_view_frame(v, t_now)
						t_now += 0.01

						desc := fmt.tprintf("%s/%v/col=%v/5=%v/w=%d", cfg.label, lang, collapsed, all_five, w_i)
						check_combo(t, v, win_w, cfg.plat, cfg.mac_329, desc)
					}
				}
			}
		}
	}

	// Verify saved divider.ratio is NOT mutated when constrained by lower bounds, and restores when widened!
	pi_odin_view_page_message(v, string_to_str(configs[0].host_json))
	pi_odin_view_page_message(v, string_to_str(`{"type":"areas","titlebar":{"x":0,"y":0,"w":854,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`))
	v.shell.rail_collapsed = false
	v.shell.panes.divider.ratio = 0.68
	pi_odin_view_resize(v, 1000.0, 800.0, 1.0)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	testing.expect_value(t, v.shell.panes.divider.ratio, f32(0.68))

	// At Windows 880dp with expanded rail, two panes cannot fit -> both rendering AND subscriptions agree on single pane!
	pi_odin_view_page_message(v, string_to_str(`{"type":"areas","titlebar":{"x":0,"y":0,"w":734,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`))
	v.shell.panes.active_group = 0
	pi_odin_view_resize(v, 880.0, 800.0, 1.0)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	vp_880 := ui.shell_panes_visible(&v.shell, &v.store)
	testing.expect(t, !vp_880.show_two, "Windows 880dp with expanded rail must collapse to single pane")
	des_880 := derive_desired_subscriptions(&v.store, &v.shell)
	testing.expect(t, !des_880[.Git_Status].wanted, "subscriptions must match shell_panes_visible (no Git_Status when Changes hidden)")
	testing.expect_value(t, v.shell.panes.divider.ratio, f32(0.68))

	// Widen back to 1440 -> split restores with original saved ratio 0.68!
	pi_odin_view_page_message(v, string_to_str(`{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`))
	pi_odin_view_resize(v, 1440.0, 900.0, 1.0)
	_ = pi_odin_view_frame(v, t_now)
	vp_1440 := ui.shell_panes_visible(&v.shell, &v.store)
	testing.expect(t, vp_1440.show_two, "widening back to 1440 must restore two-pane split")
	testing.expect_value(t, v.shell.panes.divider.ratio, f32(0.68))
}

// ----------------------------------------------------------------------------
// B3: Settings & Account modals fit cleanly inside 480x360 with clickable nav & close
// ----------------------------------------------------------------------------
@(test)
test_sdb_b3_narrow_settings_and_account_modals :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .Windows, 480.0, 360.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"Demo","updatedAt":1776000500000,"pinned":false,"archived":false}]}`)

	// 1. Settings modal at 480x360
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
	_ = pi_odin_view_frame(v, 1.2)

	set_panel := sda_find_box(v, "###UI__SettingsDialog")
	set_close := sda_find_box(v, "##set_close")
	testing.expect(t, set_panel != nil && set_close != nil, "Settings modal and close button must render at 480x360")
	if set_panel != nil && set_close != nil {
		testing.expect(t, set_panel.rect.x0 >= 0 && set_panel.rect.y0 >= 0 && set_panel.rect.x1 <= 480.0 && set_panel.rect.y1 <= 360.0, "Settings dialog must stay inside 480x360")
		testing.expect(t, set_close.rect.x0 >= 0 && set_close.rect.y0 >= 0 && set_close.rect.x1 <= 480.0 && set_close.rect.y1 <= 360.0, "Settings close button must stay inside 480x360")
	}

	// Click every nav item (0..6) and confirm it fits inside 480x360 and switches section
	for i in 0 ..< 7 {
		nid := fmt.tprintf("##sn_%d", i)
		nb := sda_find_box(v, nid)
		testing.expect(t, nb != nil, fmt.tprintf("Settings nav item %s must exist at 480x360", nid))
		if nb != nil {
			testing.expect(t, nb.rect.x0 >= 0 && nb.rect.x1 <= 480.0 && nb.rect.y0 >= 0 && nb.rect.y1 <= 360.0, fmt.tprintf("%s must stay inside 480x360", nid))
			sda_click_box(v, nb, 1.3 + f64(i) * 0.1)
			testing.expect_value(t, int(v.shell.settings_section), i)
		}
	}
	set_close = sda_find_box(v, "##set_close")
	if set_close != nil {
		sda_click_box(v, set_close, 2.2)
		testing.expect(t, v.store.route_kind != .Settings_Center, "clicking Settings close button at 480x360 must close modal")
	}

	// 2. Account modal at 480x360
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&~account=1"}`))
	_ = pi_odin_view_frame(v, 2.4)
	acc_panel := sda_find_box(v, "###UI__AccountModal")
	acc_close := sda_find_box(v, "##acc_x")
	testing.expect(t, acc_panel != nil && acc_close != nil, "Account modal and close button must render at 480x360")
	if acc_panel != nil && acc_close != nil {
		testing.expect(t, acc_panel.rect.x0 >= 0 && acc_panel.rect.y0 >= 0 && acc_panel.rect.x1 <= 480.0 && acc_panel.rect.y1 <= 360.0, "Account dialog must stay inside 480x360")
		testing.expect(t, acc_close.rect.x0 >= 0 && acc_close.rect.y0 >= 0 && acc_close.rect.x1 <= 480.0 && acc_close.rect.y1 <= 360.0, "Account close button must stay inside 480x360")
	}
	for i in 0 ..< 4 {
		nid := fmt.tprintf("##an_%d", i)
		nb := sda_find_box(v, nid)
		testing.expect(t, nb != nil, fmt.tprintf("Account nav item %s must exist at 480x360", nid))
		if nb != nil {
			testing.expect(t, nb.rect.x0 >= 0 && nb.rect.x1 <= 480.0 && nb.rect.y0 >= 0 && nb.rect.y1 <= 360.0, fmt.tprintf("%s must stay inside 480x360", nid))
			sda_click_box(v, nb, 2.5 + f64(i) * 0.1)
			testing.expect_value(t, int(v.shell.account_section), i)
		}
	}
	acc_close = sda_find_box(v, "##acc_x")
	if acc_close != nil {
		sda_click_box(v, acc_close, 3.0)
		testing.expect(t, v.store.route_kind != .Account_Modal, "clicking Account close button at 480x360 must close modal")
	}
}

// ----------------------------------------------------------------------------
// B4 & B5: macOS right inset for native Downloads button, Gear icon, a11y selected,
//          Toggle Sidebar dynamic label & forced-mini hiding
// ----------------------------------------------------------------------------
@(test)
test_sdb_b4_b5_macos_right_inset_gear_icon_a11y_and_toggle_rail :: proc(t: ^testing.T) {
	// B4: macOS native toolbar ending 44dp before win_w (e.g. Downloads button on right)
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1100.0, 720.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"Demo","updatedAt":1776000500000,"pinned":false,"archived":false}]}`)
	dl_areas := `{"type":"areas","titlebar":{"x":76,"y":0,"w":980,"h":52},"insets":{"top":52,"right":0,"bottom":0,"left":76},"dpr":2.0}`
	pi_odin_view_page_message(v, string_to_str(dl_areas))
	_ = pi_odin_view_frame(v, 1.2)

	acct := sda_find_box(v, "##tb_acct_btn")
	testing.expect(t, acct != nil, "Account button must render")
	if acct != nil {
		testing.expect(t, acct.rect.x1 <= 1100.0 - 44.0 + 0.5,
			fmt.tprintf("Account button x1=%.1f must stay left of 44dp macOS right native button (1056)", acct.rect.x1))
	}

	// B5.1: Icon_Kind.Settings emits a multi-segment gear silhouette (distinct from .Sun)
	dl_gear, dl_sun: ui.Draw_List
	defer ui.draw_list_destroy(&dl_gear)
	defer ui.draw_list_destroy(&dl_sun)
	ui.draw_list_reset(&dl_gear, 100, 100, 1.0, {})
	ui.draw_list_reset(&dl_sun, 100, 100, 1.0, {})
	ui.draw_vector_icon(&dl_gear, .Settings, {20, 20}, 16.0, ui.Color{1, 1, 1, 1}, ui.NO_CLIP)
	ui.draw_vector_icon(&dl_sun, .Sun, {20, 20}, 16.0, ui.Color{1, 1, 1, 1}, ui.NO_CLIP)
	testing.expect(t, len(dl_gear.cmds) >= 24, "Settings gear must draw closed 24-segment gear outline + inner circle")
	testing.expect(t, len(dl_gear.cmds) != len(dl_sun.cmds), "Settings gear must be visually distinct from Sun icon")

	// B5.2: rail_l1_icon_btn uses aria.selected (NOT aria.expanded) for current route highlight
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.3)
	inb_btn := sda_find_box(v, "##rail_foot_inbox")
	testing.expect(t, inb_btn != nil, "Inbox footer button must exist")
	if inb_btn != nil {
		testing.expect(t, inb_btn.aria.selected, "active Inbox rail button must set aria.selected")
		testing.expect(t, !inb_btn.aria.expanded, "active Inbox rail button must NOT set aria.expanded")
	}

	// B5.3: Command Palette & Context Menu Toggle Sidebar label tracks state and disappears when forced mini
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.4)
	_ = sdb_send_step(v, ui.shortcut_binding_for(.MacOS, .Command_Menu).first)
	_ = pi_odin_view_frame(v, 1.45)

	find_pal_rail :: proc(v: ^View) -> (found: bool, title: string) {
		for e in v.shell.palette.entries {
			if e.identity_key == "cmd:rail" do return true, e.title
		}
		return false, ""
	}
	ok1, title1 := find_pal_rail(v)
	testing.expect(t, ok1 && title1 == "Collapse sidebar", "expanded rail palette item must read Collapse sidebar")
	_ = sdb_send_key(v, .Escape)

	// Collapse rail -> palette must now read Expand sidebar
	v.shell.rail_collapsed = true
	_ = sdb_send_step(v, ui.shortcut_binding_for(.MacOS, .Command_Menu).first)
	_ = pi_odin_view_frame(v, 1.5)
	ok2, title2 := find_pal_rail(v)
	testing.expect(t, ok2 && title2 == "Expand sidebar", "collapsed rail palette item must read Expand sidebar")
	_ = sdb_send_key(v, .Escape)

	// Shrink to 500dp (forced mini) -> Toggle Sidebar hidden from both Command Palette and Sub_Workspace menu
	pi_odin_view_resize(v, 500.0, 720.0, 1.0)
	_ = pi_odin_view_frame(v, 1.55)
	_ = sdb_send_step(v, ui.shortcut_binding_for(.MacOS, .Command_Menu).first)
	_ = pi_odin_view_frame(v, 1.6)
	ok3, _ := find_pal_rail(v)
	testing.expect(t, !ok3, "forced-mini window must omit Toggle Sidebar from Command Palette")
	_ = sdb_send_key(v, .Escape)

	rclick := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 200, y = 200, timestamp_sec = 1.65}
	_ = pi_odin_view_pointer(v, &rclick)
	{
		context = v.ctx
		testing.expect(t, ui.menu_expand_submenu(&v.shell.menu, 0, .Sub_Workspace, 500, 720, 1.65, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n))
	}
	has_toggle_in_menu := false
	for it in v.shell.menu.levels[1].items {
		if it.action.kind == .Toggle_Rail do has_toggle_in_menu = true
	}
	testing.expect(t, !has_toggle_in_menu, "forced-mini window must omit Toggle Sidebar from Workspace submenu")
}

// ----------------------------------------------------------------------------
// B6: Single shortcut table formatting, exact modifier matching, no AltGr/Ctrl leaks
// ----------------------------------------------------------------------------
@(test)
test_sdb_b6_shortcut_table_exact_match_and_formatting :: proc(t: ^testing.T) {
	// 1. Verify exact formatting conventions on both platforms
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Command_Menu), "⌘K")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Command_Menu), "Ctrl+K")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Change_Model), "⇧⌘M")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Change_Model), "Ctrl+Shift+M")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Quote_Reply), "⌥⌘Q")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Quote_Reply), "Ctrl+Alt+Q")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Send_Follow_Up), "⌥Enter")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Send_Follow_Up), "Alt+Enter")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Next_Tab), "⌃Tab")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Next_Tab), "Ctrl+Tab")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Zoom_Pane), "⌘; Z")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Zoom_Pane), "Ctrl+; Z")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Toggle_Engine_Alt), "⌥⌘G")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Toggle_Engine_Alt), "Ctrl+Alt+G")
	testing.expect_value(t, ui.shortcut_format(.MacOS, .Palette_Back), "⌫")
	testing.expect_value(t, ui.shortcut_format(.Windows, .Palette_Back), "Backspace")

	// 2. For EVERY command in SHORTCUT_TABLE on BOTH platforms:
	//    exact modifiers match; +1 extra modifier fails; -1 required modifier fails; AltGr does not match Ctrl-only.
	for cmd in ui.Shortcut_Command {
		for plat in ([2]proto.Platform_Kind{.MacOS, .Windows}) {
			b := ui.shortcut_binding_for(plat, cmd)
			ev_ok := ui.Key_Input{phase = 1, key_code = ui.key_code_for(plat, b.first.key), modifiers = b.first.mods}
			testing.expect(t, ui.shortcut_matches_first(plat, ev_ok, cmd), fmt.tprintf("exact first step must match for %v on %v", cmd, plat))

			for bit in ([4]u32{ui.KEY_MOD_SHIFT, ui.KEY_MOD_CTRL, ui.KEY_MOD_ALT, ui.KEY_MOD_META}) {
				toggled := b.first.mods ~ bit
				ev_bad := ui.Key_Input{phase = 1, key_code = ui.key_code_for(plat, b.first.key), modifiers = toggled}
				testing.expect(t, !ui.shortcut_matches_first(plat, ev_bad, cmd),
					fmt.tprintf("toggling modifier 0x%x must NOT match %v on %v", bit, cmd, plat))
			}

			if plat == .Windows && b.first.mods == ui.KEY_MOD_CTRL {
				ev_altgr := ui.Key_Input{phase = 1, key_code = ui.key_code_for(plat, b.first.key), modifiers = ui.KEY_MOD_CTRL | ui.KEY_MOD_ALT}
				testing.expect(t, !ui.shortcut_matches_first(plat, ev_altgr, cmd),
					fmt.tprintf("AltGr (Ctrl+Alt) must NOT match Ctrl-only %v on Windows", cmd))
			}

			if b.has_second {
				ev2_ok := ui.Key_Input{phase = 1, key_code = ui.key_code_for(plat, b.second.key), modifiers = b.second.mods}
				testing.expect(t, ui.shortcut_matches_second(plat, ev2_ok, cmd), fmt.tprintf("exact second step must match for %v on %v", cmd, plat))
				ev2_bad := ui.Key_Input{phase = 1, key_code = ui.key_code_for(plat, b.second.key), modifiers = b.second.mods | ui.KEY_MOD_SHIFT}
				testing.expect(t, !ui.shortcut_matches_second(plat, ev2_bad, cmd), fmt.tprintf("extra modifier on second step must NOT match %v on %v", cmd, plat))
			}
		}
	}

	// 3. Live macOS check: Ctrl+K, Ctrl+N, Ctrl+B MUST NOT trigger Cmd+K, Cmd+N, Cmd+B; Shift+F5 must NOT toggle.
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1280.0, 800.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)
	sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"Demo","updatedAt":1776000500000,"pinned":false,"archived":false}]}`)
	sdb_clear_msgs(&hs)

	_ = sdb_send_key(v, .K, ui.KEY_MOD_CTRL)
	testing.expect(t, !v.shell.palette.open, "macOS Ctrl+K must NOT open Command Palette")
	_ = sdb_send_key(v, .N, ui.KEY_MOD_CTRL)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	_ = sdb_send_key(v, .B, ui.KEY_MOD_CTRL)
	testing.expect(t, !v.shell.rail_collapsed, "macOS Ctrl+B must NOT toggle sidebar")
	_ = sdb_send_key(v, .F5, ui.KEY_MOD_SHIFT)
	testing.expect_value(t, sdb_count_toggles(&hs), 0)

	// 4. Inbox J/K must require exact zero modifiers
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.5)
	inb_sub := v.subs.active[.Inbox_List].sub_id
	inb_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"inbox.list","data":{"waiting":[{"id":"r1","kind":"question","title":"Q1","status":"waiting","canAnswer":true,"createdAt":1776000500000},{"id":"r2","kind":"question","title":"Q2","status":"waiting","canAnswer":true,"createdAt":1776000400000}],"history":[]}}`, inb_sub)
	pi_odin_view_transport_recv(v, raw_data(inb_snap), c.size_t(len(inb_snap)), true)
	_ = pi_odin_view_frame(v, 1.6)
	testing.expect_value(t, v.shell.inbox_selected_id, "r1")
	_ = sdb_send_key(v, .J, ui.KEY_MOD_SHIFT)
	testing.expect_value(t, v.shell.inbox_selected_id, "r1")
	_ = sdb_send_key(v, .J, ui.KEY_MOD_NONE)
	testing.expect_value(t, v.shell.inbox_selected_id, "r2")
	_ = sdb_send_key(v, .K, ui.KEY_MOD_ALT)
	testing.expect_value(t, v.shell.inbox_selected_id, "r2")
	_ = sdb_send_key(v, .K, ui.KEY_MOD_NONE)
	testing.expect_value(t, v.shell.inbox_selected_id, "r1")
}

// ----------------------------------------------------------------------------
// B7: New shortcut actions (⌘J, ⇧⌘M, ⇧⌘I, ⌘; Z, ⌘W, ⌃Tab), IME guard, zero idle
// ----------------------------------------------------------------------------
@(test)
test_sdb_b7_new_shortcut_actions_ime_guard_and_zero_idle :: proc(t: ^testing.T) {
	for plat in ([2]proto.Platform_Kind{.MacOS, .Windows}) {
		hs: Mock_Host_State
		defer mock_host_destroy(&hs)
		eng, v := sda_make_view(&hs, plat, 1280.0, 800.0)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(v)

		sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"One","updatedAt":1776000500000,"pinned":false,"archived":false},{"id":"ses_2","title":"Two","updatedAt":1776000400000,"pinned":false,"archived":false}]}`)
		// Settle animations so we can test idle frame behavior
		_ = pi_odin_view_frame(v, 2.0)
		_ = pi_odin_view_frame(v, 2.5)

		// 1. Switch_Session (⌘J / Ctrl+J) -> opens palette directly on Switch_Session
		testing.expect(t, sdb_send_step(v, ui.shortcut_binding_for(plat, .Switch_Session).first), "Switch_Session must be handled")
		testing.expect(t, v.shell.palette.open && ui.palette_current_page(&v.shell.palette) == .Switch_Session, "must open Switch_Session subpage")
		_ = sdb_send_key(v, .Escape)

		// 2. Change_Model (⇧⌘M / Ctrl+Shift+M) -> ignored before models ready, opens Change_Model once ready + can_set
		testing.expect(t, !sdb_send_step(v, ui.shortcut_binding_for(plat, .Change_Model).first), "Change_Model must not trigger before models ready")
		testing.expect(t, !v.shell.palette.open)

		mod_sub := v.subs.active[.Models_List].sub_id
		mod_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"models.list","data":{"session":"ses_1","state":"normal","canSet":true,"current":{"provider":"anthropic","model":"claude-sonnet-4","thinking":"medium"},"providers":[{"provider":"anthropic","name":"Anthropic","models":[{"model":"claude-sonnet-4","name":"Claude Sonnet 4","contextWindow":200000,"reasoning":true}]}]}}`, mod_sub)
		pi_odin_view_transport_recv(v, raw_data(mod_snap), c.size_t(len(mod_snap)), true)
		_ = pi_odin_view_frame(v, 2.6)

		testing.expect(t, sdb_send_step(v, ui.shortcut_binding_for(plat, .Change_Model).first), "Change_Model must trigger when models ready & canSet")
		testing.expect(t, v.shell.palette.open && ui.palette_current_page(&v.shell.palette) == .Change_Model, "must open Change_Model subpage")

		// 3. Open_Inbox (⇧⌘I / Ctrl+Shift+I) -> closes open palette and navigates to Inbox
		testing.expect(t, sdb_send_step(v, ui.shortcut_binding_for(plat, .Open_Inbox).first), "Open_Inbox must be handled")
		testing.expect(t, !v.shell.palette.open, "Open_Inbox must close palette")
		testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Inbox)

		// Return to Coding
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
		_ = pi_odin_view_frame(v, 2.7)
		_ = pi_odin_view_frame(v, 3.0)

		// 4. Zoom_Pane two-step chord (⌘; Z / Ctrl+; Z):
		//    - Step 1 alone requests ZERO idle frames (B11)!
		//    - Step 2 toggles zoom AND swallows subsequent text event "z" so Composer text stays untouched!
		zb := ui.shortcut_binding_for(plat, .Zoom_Pane)
		testing.expect(t, sdb_send_step(v, zb.first), "Zoom_Pane step 1 must be consumed")
		testing.expect(t, v.shell.chord_prefix_active, "chord_prefix_active must be set after step 1")
		testing.expect(t, !pi_odin_view_frame(v, 3.1), "waiting after chord prefix must NOT request idle frames (B11)")

		testing.expect(t, sdb_send_step(v, zb.second), "Zoom_Pane step 2 (Z) must be consumed")
		pi_odin_view_text(v, string_to_str("z")) // simulate host forwarding text event for Z
		testing.expect(t, v.shell.panes.zoomed, "Zoom_Pane must toggle zoom on")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

		// Step 1 + Esc cancels prefix cleanly without changing zoom
		testing.expect(t, sdb_send_step(v, zb.first))
		testing.expect(t, sdb_send_key(v, .Escape))
		testing.expect(t, !v.shell.chord_prefix_active)
		testing.expect(t, v.shell.panes.zoomed)

		// Step 1 + window blur cancels prefix
		testing.expect(t, sdb_send_step(v, zb.first))
		pi_odin_view_focus(v, false)
		testing.expect(t, !v.shell.chord_prefix_active)
		pi_odin_view_focus(v, true)

		// Unzoom via chord again
		testing.expect(t, sdb_send_step(v, zb.first))
		testing.expect(t, sdb_send_step(v, zb.second))
		testing.expect(t, !v.shell.panes.zoomed, "second Zoom_Pane must unzoom")

		// 5. Next_Tab (⌃Tab / Ctrl+Tab): cycles within active group when split, and across ALL displayed tabs when merged!
		v.shell.panes.active_group = 1
		v.shell.panes.groups[1].active_tab = .Changes
		nt := ui.shortcut_binding_for(plat, .Next_Tab).first
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Files)
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Terminals)
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Changes)

		// Zoom into single-pane merged strip -> Next_Tab cycles Chat -> Changes -> Files -> Terminals -> Chat
		v.shell.panes.zoomed = true
		v.shell.panes.active_group = 0
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.active_group, 1)
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Changes)
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Files)
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Terminals)
		testing.expect(t, sdb_send_step(v, nt))
		testing.expect_value(t, v.shell.panes.active_group, 0)
		testing.expect_value(t, v.shell.panes.groups[0].active_tab, ui.Pane_Kind.Chat)
		v.shell.panes.zoomed = false

		// 6. Close_Pane (⌘W / Ctrl+W): Chat unclosable (returns false); closes active tab one by one, collapses split on last
		cw := ui.shortcut_binding_for(plat, .Close_Pane).first
		v.shell.panes.active_group = 0
		testing.expect(t, !sdb_send_step(v, cw), "Close_Pane on Chat must return false and not close Chat")
		testing.expect_value(t, v.shell.panes.split_count, 2)

		v.shell.panes.active_group = 1
		v.shell.panes.groups[1].active_tab = .Files
		testing.expect(t, sdb_send_step(v, cw), "Close_Pane on Files must close only Files")
		testing.expect_value(t, len(v.shell.panes.groups[1].tabs), 2)
		testing.expect(t, sdb_send_step(v, cw))
		testing.expect_value(t, len(v.shell.panes.groups[1].tabs), 1)
		testing.expect(t, sdb_send_step(v, cw))
		testing.expect_value(t, v.shell.panes.split_count, 1)

		// 7. IME composition blocks B7 shortcuts so composing never misfires them
		{
			context = v.ctx
			ui.panes_split_right(&v.shell.panes, .Files)
		}
		v.shell.panes.active_group = 0
		_ = pi_odin_view_frame(v, 3.2)
		pi_odin_view_ime_compose(v, string_to_str("nihao"), 5, 0)
		testing.expect(t, !sdb_send_step(v, ui.shortcut_binding_for(plat, .Switch_Session).first), "IME must block Switch_Session")
		testing.expect(t, !sdb_send_step(v, ui.shortcut_binding_for(plat, .Change_Model).first), "IME must block Change_Model")
		testing.expect(t, !sdb_send_step(v, ui.shortcut_binding_for(plat, .Open_Inbox).first), "IME must block Open_Inbox")
		testing.expect(t, !sdb_send_step(v, zb.first), "IME must block Zoom_Pane prefix")
		testing.expect(t, !sdb_send_step(v, nt), "IME must block Next_Tab")
		testing.expect(t, !v.shell.palette.open && v.store.route_kind == .Coding_Session)
	}
}

// ----------------------------------------------------------------------------
// B8: Windows Ctrl+Alt+G and macOS ⌥⌘G toggle (positive & negative cases)
// ----------------------------------------------------------------------------
@(test)
test_sdb_b8_engine_toggle_alt_shortcuts :: proc(t: ^testing.T) {
	// 1. Windows host
	{
		hs: Mock_Host_State
		defer mock_host_destroy(&hs)
		eng, v := sda_make_view(&hs, .Windows, 1280.0, 800.0)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(v)
		sdb_connect_coding(&hs, v, `{"projects":[],"rows":[]}`)
		// Open Settings modal to prove Ctrl+Alt+G still works over overlays
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
		_ = pi_odin_view_frame(v, 1.2)
		sdb_clear_msgs(&hs)

		// Positive: Ctrl+Alt+G fires once
		testing.expect(t, sdb_send_key(v, .G, ui.KEY_MOD_CTRL | ui.KEY_MOD_ALT), "Windows Ctrl+Alt+G must be handled")
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: key repeat consumed without emitting second toggle
		testing.expect(t, sdb_send_key(v, .G, ui.KEY_MOD_CTRL | ui.KEY_MOD_ALT, is_repeat = true))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: extra Shift modifier ignored
		testing.expect(t, !sdb_send_key(v, .G, ui.KEY_MOD_CTRL | ui.KEY_MOD_ALT | ui.KEY_MOD_SHIFT))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: stripped AltGr (mods == 0) does not toggle
		testing.expect(t, !sdb_send_key(v, .G, ui.KEY_MOD_NONE))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: macOS Alt+Meta+G does not toggle on Windows
		testing.expect(t, !sdb_send_key(v, .G, ui.KEY_MOD_ALT | ui.KEY_MOD_META))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)
	}

	// 2. macOS host
	{
		hs: Mock_Host_State
		defer mock_host_destroy(&hs)
		eng, v := sda_make_view(&hs, .MacOS, 1280.0, 800.0)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(v)
		sdb_connect_coding(&hs, v, `{"projects":[],"rows":[]}`)
		sdb_clear_msgs(&hs)

		// Positive: ⌥⌘G fires once
		testing.expect(t, sdb_send_key(v, .G, ui.KEY_MOD_ALT | ui.KEY_MOD_META), "macOS ⌥⌘G must be handled")
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: Windows Ctrl+Alt+G ignored on macOS
		testing.expect(t, !sdb_send_key(v, .G, ui.KEY_MOD_CTRL | ui.KEY_MOD_ALT))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)

		// Negative: key repeat does not emit second toggle
		testing.expect(t, sdb_send_key(v, .G, ui.KEY_MOD_ALT | ui.KEY_MOD_META, is_repeat = true))
		testing.expect_value(t, sdb_count_toggles(&hs), 1)
	}
}

// ----------------------------------------------------------------------------
// B9 & B10: Account Shortcuts page + Merged Appearance/Backdrop in Preferences
// ----------------------------------------------------------------------------
@(test)
test_sdb_b9_b10_shortcuts_page_and_merged_appearance_preferences :: proc(t: ^testing.T) {
	hs: Mock_Host_State
	defer mock_host_destroy(&hs)
	eng, v := sda_make_view(&hs, .MacOS, 1280.0, 840.0)
	defer pi_odin_engine_destroy(eng)
	defer pi_odin_view_destroy(v)

	sdb_connect_coding(&hs, v, `{"projects":[],"rows":[{"id":"ses_1","title":"Demo","updatedAt":1776000500000,"pinned":false,"archived":false}]}`)

	// B10.1: Settings defaults to .Providers, has NO Appearance section, bottom button reads "Your Settings"
	testing.expect_value(t, v.shell.settings_section, ui.Settings_Section.Providers)
	testing.expect_value(t, v.shell.account_section, ui.Account_Section.Preferences)

	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
	_ = pi_odin_view_frame(v, 1.2)
	go_acc := sda_find_box(v, "##set_go_acc")
	testing.expect(t, go_acc != nil, "Settings Your Settings button must exist")
	if go_acc != nil {
		testing.expect_value(t, go_acc.aria.label, "Your Settings")
	}

	// Switch Account section to Shortcuts first, then click "Your Settings" -> must land on Preferences!
	v.shell.account_section = .Shortcuts
	if go_acc != nil {
		sda_click_box(v, go_acc, 1.3)
	}
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Account_Modal)
	testing.expect_value(t, v.shell.account_section, ui.Account_Section.Preferences)

	// B10.2: Preferences shows platform-filtered Backdrop Material (macOS hides Mica) + emits backdrop message + 43 palettes
	testing.expect(t, sda_find_box(v, "##app_bd_0") == nil, "macOS Preferences must hide Mica backdrop")
	bd_acr := sda_find_box(v, "##app_bd_1")
	bd_vib := sda_find_box(v, "##app_bd_2")
	bd_opq := sda_find_box(v, "##app_bd_3")
	testing.expect(t, bd_acr != nil && bd_vib != nil && bd_opq != nil, "macOS Preferences must show Acrylic, Vibrancy, Opaque")
	sdb_clear_msgs(&hs)
	// Wait: after closing Settings, active_session_id is "ses_1", and route is Coding_Session.
	// Also test Account Preferences backdrop message uses `"material":"acrylic"`.
	if bd_acr != nil {
		sda_click_box(v, bd_acr, 1.4)
		testing.expect_value(t, v.shell.backdrop, proto.Backdrop_Kind.Acrylic)
		emitted_bd := false
		for m in hs.page_sends {
			if m == `{"type":"backdrop","material":"acrylic"}` do emitted_bd = true
		}
		testing.expect(t, emitted_bd, "clicking Backdrop button in Preferences must emit backdrop control message")
	}

	// Verify all 43 palettes are rendered & selectable in Preferences
	testing.expect_value(t, len(v.shell.catalog.palettes), 43)
	testing.expect(t, sda_find_box(v, "##acc_pref##pal_sw_0") != nil && sda_find_box(v, "##acc_pref##pal_sw_42") != nil,
		"all 43 palettes must be present in Account Preferences")

	// Windows hides Vibrancy and shows Mica
	pi_odin_view_page_message(v, string_to_str(`{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`))
	_ = pi_odin_view_frame(v, 1.5)
	testing.expect(t, sda_find_box(v, "##app_bd_0") != nil, "Windows Preferences must show Mica backdrop")
	testing.expect(t, sda_find_box(v, "##app_bd_2") == nil, "Windows Preferences must hide Vibrancy backdrop")

	// B9: Switch to Shortcuts section -> 3 groups, dual keycaps for Zoom & Toggle, Classic link works, no search box
	nav_keys := sda_find_box(v, "##an_2")
	testing.expect(t, nav_keys != nil, "Account Shortcuts nav item must exist")
	if nav_keys != nil {
		sda_click_box(v, nav_keys, 1.6)
	}
	testing.expect_value(t, v.shell.account_section, ui.Account_Section.Shortcuts)
	testing.expect(t, sda_find_box(v, "##akg_c_0") != nil && sda_find_box(v, "##akg_c_1") != nil && sda_find_box(v, "##akg_c_2") != nil,
		"Shortcuts page must render Coding, Panes, and Window cards")

	// Verify Windows dual keycaps: Zoom_Pane ([Ctrl+;] [Z]) and Toggle_Engine ([F5] [Ctrl+Alt+G])
	z1 := sda_find_box(v, fmt.tprintf("##akk_%d_1", int(ui.Shortcut_Command.Zoom_Pane)))
	z2 := sda_find_box(v, fmt.tprintf("##akk_%d_2", int(ui.Shortcut_Command.Zoom_Pane)))
	testing.expect(t, z1 != nil && z1.text == "Ctrl+;", "Windows Zoom cap 1 must be Ctrl+;")
	testing.expect(t, z2 != nil && z2.text == "Z", "Windows Zoom cap 2 must be Z")
	e1 := sda_find_box(v, fmt.tprintf("##akk_%d_1", int(ui.Shortcut_Command.Toggle_Engine)))
	e2 := sda_find_box(v, fmt.tprintf("##akk_%d_2", int(ui.Shortcut_Command.Toggle_Engine)))
	testing.expect(t, e1 != nil && e1.text == "F5", "Toggle cap 1 must be F5")
	testing.expect(t, e2 != nil && e2.text == "Ctrl+Alt+G", "Windows Toggle cap 2 must be Ctrl+Alt+G")

	// Switch to macOS -> caps become [⌘;] [Z] and [F5] [⌥⌘G]
	pi_odin_view_page_message(v, string_to_str(`{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}`))
	_ = pi_odin_view_frame(v, 1.7)
	z1 = sda_find_box(v, fmt.tprintf("##akk_%d_1", int(ui.Shortcut_Command.Zoom_Pane)))
	e2 = sda_find_box(v, fmt.tprintf("##akk_%d_2", int(ui.Shortcut_Command.Toggle_Engine)))
	testing.expect(t, z1 != nil && z1.text == "⌘;", "macOS Zoom cap 1 must be ⌘;")
	testing.expect(t, e2 != nil && e2.text == "⌥⌘G", "macOS Toggle cap 2 must be ⌥⌘G")

	// Scroll Shortcuts body to bottom so the footer Classic button is inside the viewport, then click it
	if acc_sc := sda_find_box(v, "##acc_scroll"); acc_sc != nil {
		acc_sc.scroll.y = max(0.0, acc_sc.view_bounds.y - ui.rect_h(acc_sc.rect))
		acc_sc.scroll_target.y = acc_sc.scroll.y
		_ = pi_odin_view_frame(v, 1.75)
	}
	sdb_clear_msgs(&hs)
	keys_cls := sda_find_box(v, "##acc_keys_classic")
	testing.expect(t, keys_cls != nil, "Shortcuts Classic button must exist")
	if keys_cls != nil {
		sda_click_box(v, keys_cls, 1.8)
		testing.expect_value(t, sdb_count_toggles(&hs), 1)
	}

	// B10: Closing Account returns to Settings; closing Settings and reopening Account from titlebar remembers last section (.Shortcuts)
	acc_close := sda_find_box(v, "##acc_x")
	if acc_close != nil {
		sda_click_box(v, acc_close, 1.9)
	}
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	set_close := sda_find_box(v, "##set_close")
	if set_close != nil {
		sda_click_box(v, set_close, 1.95)
	}
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	acct_btn := sda_find_box(v, "##tb_acct_btn")
	testing.expect(t, acct_btn != nil, "Titlebar Account button must exist after closing Settings")
	if acct_btn != nil {
		sda_click_box(v, acct_btn, 2.0)
	}
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Account_Modal)
	testing.expect_value(t, v.shell.account_section, ui.Account_Section.Shortcuts)
}
