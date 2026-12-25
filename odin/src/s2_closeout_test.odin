package pi_odin

import "core:c"
import "core:strings"
import "core:testing"
import "ime"
import "proto"
import "ui"

// ============================================================================
// S2 closeout (N1-N7): native key codes, overlay background, retained content
// ============================================================================

SO_SNAP_PLUGINS :: `{"pluginsCount":1,"pendingApply":0,"things":[],"providers":[],"plugins":[{"id":"pi.git","title":"Git plugin row","source":"builtin","enabled":true,"state":"failed","errors":["boom"]}]}`

@(private = "file")
so_recv :: proc(v: ^View, frame: string) {
	pi_odin_view_transport_recv(v, raw_data(frame), c.size_t(len(frame)), true)
}

@(private = "file")
so_page :: proc(v: ^View, msg: string) {
	pi_odin_view_page_message(v, string_to_str(msg))
}

@(private = "file")
so_snap :: proc(v: ^View, tk: proto.Topic_Kind, topic, data: string) {
	sub_id := proto.store_topic_sub_id(&v.store, tk)
	so_recv(v, strings.concatenate({`{"kind":"snap","subId":"`, sub_id, `","topic":"`, topic, `","data":`, data, `}`}, context.temp_allocator))
}

@(private = "file")
so_view :: proc(eng: ^Engine, platform: string, route: string) -> ^View {
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)
	pi_odin_view_focus(v, true)
	so_page(v, strings.concatenate({`{"type":"host","platform":"`, platform, `","dark":true,"backdrop":"none"}`}, context.temp_allocator))
	pi_odin_view_transport_open(v)
	so_recv(v, `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`)
	so_snap(v, .Sessions_List, "sessions.list", `{"projects":[],"rows":[{"id":"ses_a","title":"A","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}`)
	so_page(v, strings.concatenate({`{"type":"route","entry":"`, route, `"}`}, context.temp_allocator))
	return v
}

@(private = "file")
so_frame :: proc(v: ^View, now_s: f64) {
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, now_s)
}

@(private = "file")
so_has_text :: proc(v: ^View, needle: string) -> bool {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && strings.contains(b.text, needle) do return true
	}
	return false
}

@(private = "file")
so_key :: proc(v: ^View, code: u32, mods: u32 = 0) -> bool {
	ev := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = code, modifiers = mods}
	return pi_odin_view_key(v, &ev)
}

@(private = "file")
so_clear_sends :: proc(m: ^Mock_Host_State) {
	for s in m.transport_sends do delete(s)
	clear(&m.transport_sends)
}

// Counts subscription frames only, so unrelated calls cannot hide or fake churn.
@(private = "file")
so_sub_frames :: proc(m: ^Mock_Host_State, topic_filter := "") -> int {
	n := 0
	for s in m.transport_sends {
		if !strings.contains(s, `"kind":"sub"`) && !strings.contains(s, `"kind":"unsub"`) do continue
		if len(topic_filter) > 0 && strings.contains(s, topic_filter) do continue
		n += 1
	}
	return n
}

// The codes below are the literal `kVK_*` / `VK_*` values the hosts send, not `ui.key_code_for`,
// so a wrong table entry fails here.
@(test)
test_n1_letter_keys_are_not_other_platforms_control_keys :: proc(t: ^testing.T) {
	Letter :: struct { name: string, code: u32 }
	mac_letters := [?]Letter{
		{"a", 0}, {"c", 8}, {"v", 9}, {"b", 11}, {"w", 13}, {"-", 27}, {"u", 32}, {"[", 33}, {"i", 34}, {"p", 35},
		{"l", 37}, {"j", 38}, {"'", 39}, {"k", 40}, {",", 43}, {"n", 45}, {"m", 46}, {"space", 49},
	}
	win_letters := [?]Letter{{"0", 48}, {"1", 49}, {"3", 51}, {"5", 53}, {"K", 0x4B}, {"L", 0x4C}, {"V", 0x56}, {"space", 0x20}, {"numpad *", 0x6A}, {"{", 0xDB}}

	for platform in ([?]string{"macos", "windows"}) {
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := so_view(eng, platform, "/at/w/ses_a?app=pi.coding.app")
		defer view_destroy(v)
		so_frame(v, 1.0)
		so_clear_sends(&mock)

		letters := platform == "macos" ? mac_letters[:] : win_letters[:]
		for l in letters {
			ime.text_buffer_clear(&v.shell.composer)
			ime.text_buffer_insert(&v.shell.composer, "ab")
			cursor := v.shell.composer.cursor
			used := so_key(v, l.code)
			testing.expectf(t, !used, "%s: %q must reach text input, not be consumed as a control key", platform, l.name)
			testing.expectf(t, ime.text_buffer_string(&v.shell.composer) == "ab", "%s: %q must not edit the composer", platform, l.name)
			testing.expectf(t, v.shell.composer.cursor == cursor, "%s: %q must not move the cursor", platform, l.name)
			testing.expectf(t, len(mock.transport_sends) == 0, "%s: %q must not send", platform, l.name)
		}

		// The platform's real control keys still work.
		backspace: u32 = platform == "macos" ? 51 : 0x08
		left: u32 = platform == "macos" ? 123 : 0x25
		enter: u32 = platform == "macos" ? 36 : 0x0D
		testing.expectf(t, so_key(v, backspace), "%s: Backspace must be handled", platform)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "a")
		testing.expectf(t, so_key(v, left), "%s: Left must be handled", platform)
		testing.expect_value(t, v.shell.composer.cursor, 0)
		testing.expectf(t, so_key(v, enter), "%s: Enter must be handled", platform)
		sent := false
		for s in mock.transport_sends {
			if strings.contains(s, `"kind":"call"`) do sent = true
		}
		testing.expectf(t, sent, "%s: Enter must send the message", platform)
	}
}

@(test)
test_n7_confirm_dialog_owns_keys_and_closes_with_its_page :: proc(t: ^testing.T) {
	MOD_CTRL :: 1 << 1
	MOD_META :: 1 << 3
	for platform in ([?]string{"macos", "windows"}) {
		is_mac := platform == "macos"
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := so_view(eng, platform, "/?app=pi.chrome.plugins")
		defer view_destroy(v)
		so_snap(v, .Settings_Overview, "settings.overview", `{"pluginsCount":1,"pendingApply":0,"things":[],"providers":[],"plugins":[{"id":"clickpm.odin","title":"Remastered","source":"yours","enabled":true,"state":"loaded"}]}`)
		so_frame(v, 1.0)
		so_clear_sends(&mock)

		open_dialog :: proc(v: ^View, focus_cancel: bool) {
			v.shell.plugin_confirm_disable_self = true
			v.shell.plugin_confirm_focus_cancel = focus_cancel
		}

		// Ordinary characters, including the other platform's Space/Enter codes, never answer the dialog.
		strays := is_mac ? [?]u32{32, 13, 27, 9} : [?]u32{49, 36, 53, 48}
		for code in strays {
			open_dialog(v, false)
			testing.expect(t, so_key(v, code), "the dialog swallows every key")
			testing.expectf(t, v.shell.plugin_confirm_disable_self, "%s: key %d must not answer the dialog", platform, code)
			testing.expectf(t, !v.shell.plugin_confirm_focus_cancel, "%s: key %d must not move focus", platform, code)
		}

		// Global shortcuts do not act underneath it.
		// Not temp-allocated: handling a key may reset the temp allocator.
		route_before := strings.clone(v.store.route)
		defer delete(route_before)
		so_key(v, is_mac ? 45 : 0x4E, is_mac ? MOD_META : MOD_CTRL)
		so_key(v, is_mac ? 40 : 0x4B, is_mac ? MOD_META : MOD_CTRL)
		testing.expect_value(t, v.store.route, route_before)
		testing.expect(t, !v.shell.palette.open, "the palette must not open underneath the dialog")
		testing.expect_value(t, len(mock.transport_sends), 0)

		// Tab moves focus; Esc and Cancel close without a call; only the focused Disable button sends one.
		open_dialog(v, true)
		so_key(v, is_mac ? 48 : 0x09)
		testing.expect(t, !v.shell.plugin_confirm_focus_cancel, "Tab moves focus to Disable")
		so_key(v, is_mac ? 53 : 0x1B)
		testing.expect(t, !v.shell.plugin_confirm_disable_self, "Esc closes the dialog")
		open_dialog(v, true)
		so_key(v, is_mac ? 36 : 0x0D)
		testing.expect(t, !v.shell.plugin_confirm_disable_self, "Enter on Cancel closes the dialog")
		testing.expect_value(t, len(mock.transport_sends), 0)

		// Leaving the page dismisses the question instead of answering it, even when coming back.
		open_dialog(v, false)
		so_page(v, `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`)
		testing.expect(t, !v.shell.plugin_confirm_disable_self, "navigation dismisses the dialog")
		so_page(v, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		testing.expect(t, !v.shell.plugin_confirm_disable_self, "coming back does not reopen it")
		for s in mock.transport_sends {
			testing.expect(t, !strings.contains(s, "settings.toggle_plugin"), "dismissal must not toggle the plugin")
		}

		open_dialog(v, false)
		so_clear_sends(&mock)
		so_key(v, is_mac ? 49 : 0x20)
		testing.expect_value(t, len(mock.transport_sends), 1)
		if len(mock.transport_sends) == 1 {
			testing.expect(t, strings.contains(mock.transport_sends[0], `"settings.toggle_plugin"`), "Space on Disable sends the toggle")
		}
	}
}

@(test)
test_n2_overlays_keep_the_page_they_cover :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	v := so_view(eng, "windows", "/at/w/ses_a?app=pi.coding.app")
	defer view_destroy(v)
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	sync_subscriptions(v)
	so_snap(v, .Git_Status, "git.status", `{"session":"ses_a","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"main","changedFiles":[{"path":"kept_row.txt","status":"modified","additions":1,"deletions":0}]}`)
	so_frame(v, 1.0)
	testing.expect(t, so_has_text(v, "kept_row.txt"), "Changes must list the file")
	so_clear_sends(&mock)

	// Settings over a session: only settings.overview comes and goes; the pane keeps its rows.
	ui.navigate_to_settings(&v.shell, &v.store, 1.1)
	flush_shell_effects(v)
	sync_subscriptions(v)
	so_frame(v, 2.0)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	testing.expect_value(t, so_sub_frames(&mock), 1)
	testing.expect(t, so_has_text(v, "kept_row.txt"), "the pane behind Settings keeps its content")
	so_clear_sends(&mock)
	ui.close_settings(&v.shell, &v.store)
	flush_shell_effects(v)
	sync_subscriptions(v)
	so_frame(v, 3.0)
	testing.expect_value(t, v.store.route, "/at/w/ses_a?app=pi.coding.app")
	testing.expect_value(t, so_sub_frames(&mock), 1)
	testing.expect(t, so_has_text(v, "kept_row.txt"), "closing Settings must not reload the pane")
	so_clear_sends(&mock)

	// Settings over Home, reached from Odin and from the hidden page: Home stays drawn.
	so_page(v, `{"type":"route","entry":"/?app=pi.home.app"}`)
	so_frame(v, 4.0)
	testing.expect(t, so_has_text(v, "Craft anything"), "Home must draw its hero")
	so_clear_sends(&mock)
	ui.open_account_modal(&v.shell, &v.store, 4.1)
	flush_shell_effects(v)
	sync_subscriptions(v)
	so_frame(v, 5.0)
	testing.expect(t, so_has_text(v, "Craft anything"), "Home stays behind the Account modal")
	ui.close_account_modal(&v.shell, &v.store)
	flush_shell_effects(v)
	so_page(v, `{"type":"route","entry":"/at/w/ws_root/settings"}`)
	so_frame(v, 6.0)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	testing.expect(t, so_has_text(v, "Craft anything"), "Home stays behind Settings opened by the hidden page")
	testing.expect_value(t, so_sub_frames(&mock), 0)
	ui.close_settings(&v.shell, &v.store)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Home_Launcher)
}

@(test)
test_n3_n4_refresh_keeps_content_and_header_stays_honest :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	v := so_view(eng, "windows", "/?app=pi.chrome.plugins")
	defer view_destroy(v)
	so_frame(v, 1.0)
	testing.expect(t, so_has_text(v, "Loading"), "the first load shows Loading")
	testing.expect(t, !so_has_text(v, "No changes to apply"), "nothing is claimed before data arrives")
	so_snap(v, .Settings_Overview, "settings.overview", SO_SNAP_PLUGINS)
	so_frame(v, 1.1)
	testing.expect(t, so_has_text(v, "Git plugin row"), "the plugin row must be listed")
	testing.expect(t, so_has_text(v, "No changes to apply"), "header states only that nothing is pending")

	// Refresh keeps the list until the next snapshot.
	sub_manager_request_retry(&v.subs, {.Settings_Overview})
	sync_subscriptions(v)
	so_frame(v, 1.2)
	testing.expect_value(t, proto.store_topic_status(&v.store, .Settings_Overview), proto.Topic_Status.Loading)
	testing.expect(t, so_has_text(v, "Git plugin row"), "refresh keeps the list")

	// So does a reconnect, which also ends the restart notice: the server it asked for has restarted.
	v.shell.plugin_restart_needed = true
	pi_odin_view_transport_closed(v, 1006)
	testing.expect(t, !v.shell.plugin_restart_needed, "a lost connection clears the restart notice")
	pi_odin_view_transport_open(v)
	so_recv(v, `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`)
	so_frame(v, 1.3)
	testing.expect(t, so_has_text(v, "Git plugin row"), "reconnecting keeps the list")

	// A failed refresh says so above the list it could not replace.
	sub_id := proto.store_topic_sub_id(&v.store, .Settings_Overview)
	so_recv(v, strings.concatenate({`{"kind":"error","subId":"`, sub_id, `","code":"unavailable","message":"boom_read"}`}, context.temp_allocator))
	so_frame(v, 1.4)
	testing.expect(t, so_has_text(v, "boom_read"), "a failed refresh must show its error")
}

@(test)
test_n5_session_info_maps_every_stop_reason :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	v := so_view(eng, "windows", "/at/w/ses_a?app=pi.coding.app")
	defer view_destroy(v)
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals, .Session_Info}, .Session_Info, 0.462, 0)
	v.shell.session_info_tab = .Trace
	sync_subscriptions(v)

	Case :: struct { status, label: string }
	cases := [?]Case{
		{"pending", "Running"}, {"stop", "Done"}, {"toolUse", "Done"}, {"deferred", "Done"},
		{"aborted", "Stopped"}, {"stopped", "Stopped"}, {"length", "Length limit"}, {"error", "Failed"},
	}
	for cs, i in cases {
		so_snap(v, .Session_Info, "session.info", strings.concatenate({`{"session":"ses_a","overview":{"model":"m"},"trace":[{"id":"1","step":"assistant:a","ms":1200,"status":"`, cs.status, `"}],"tasks":[]}`}, context.temp_allocator))
		so_frame(v, 1.0 + f64(i) * 0.1)
		testing.expectf(t, so_has_text(v, cs.label), "trace status %q must show %q", cs.status, cs.label)
	}
}
