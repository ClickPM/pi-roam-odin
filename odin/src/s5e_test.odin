package pi_odin

import "core:fmt"
import "core:strings"
import "core:testing"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// S5-E Regression & Acceptance Tests (E1-E7)
// ============================================================================

@(private)
s5e_build_n_entries_snap :: proc(n: int, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, 0, n * 120, allocator)
	strings.write_string(&b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 0 ..< n {
		if i > 0 do strings.write_byte(&b, ',')
		if i % 2 == 0 {
			strings.write_string(&b, `{"id":"u`)
			fmt.sbprintf(&b, "%d", i)
			strings.write_string(&b, `","role":"user","text":"User prompt `)
			fmt.sbprintf(&b, "%d", i)
			strings.write_string(&b, ` for occlusion scan test."}`)
		} else {
			strings.write_string(&b, `{"id":"a`)
			fmt.sbprintf(&b, "%d", i)
			strings.write_string(&b, `","role":"assistant","text":"Assistant reply `)
			fmt.sbprintf(&b, "%d", i)
			strings.write_string(&b, ` with **bold** and ` + "`code`" + `."}`)
		}
	}
	strings.write_string(&b, `]}`)
	return strings.to_string(b)
}

// ============================================================================
// E1: Occlusion query scans scale linearly (O(N), not O(N^2)) and cache
//     invalidates accurately on pointer move, overlay open/close, and frame change
// ============================================================================

@(test)
test_s5e_e1_occlusion_cache_scans_and_invalidation :: proc(t: ^testing.T) {
	measure_scans :: proc(n: int) -> (scans: u64, box_count: int, ok: bool) {
		hs: S5B_Host_State
		defer s5b_host_destroy(&hs)
		eng, v := s5b_setup_chat_view(&hs, 1200, 760, 1.0)
		defer view_destroy(v)
		defer engine_destroy(eng)

		s5b_send_transcript_snap(v, s5e_build_n_entries_snap(n))
		_ = view_render_frame(v, 1.0)
		sb := v.shell.transcript_scroll_box
		if sb == nil do return 0, 0, false

		mx := (sb.rect.x0 + sb.rect.x1) * 0.5
		my := (sb.rect.y0 + sb.rect.y1) * 0.5
		_ = s5d_pointer_ex(v, 0, 0, mx, my, 1.02)
		v.dirty = true
		_ = view_render_frame(v, 1.05)

		// Measure a single steady frame with the mouse resting over the transcript.
		v.shell.ui.occlusion_box_scans = 0
		v.dirty = true
		_ = view_render_frame(v, 1.10)
		return v.shell.ui.occlusion_box_scans, len(v.shell.ui.box_cache), true
	}

	scans_200, boxes_200, ok200 := measure_scans(200)
	scans_800, boxes_800, ok800 := measure_scans(800)
	testing.expect(t, ok200 && ok800)
	if !ok200 || !ok800 do return

	// Before E1, 800 messages scanned box_cache ~800+ times per frame (>1.6M visits).
	// With caching + geometry-first exclusion, a resting hover frame scans box_cache at most 2x.
	testing.expectf(t, scans_200 <= u64(boxes_200 * 2),
		"E1: 200-msg frame scanned %d boxes (expected <= %d)", scans_200, boxes_200 * 2)
	testing.expectf(t, scans_800 <= u64(boxes_800 * 2),
		"E1: 800-msg frame scanned %d boxes (expected <= %d)", scans_800, boxes_800 * 2)

	// Verify cache invalidates on pointer change, overlay open/close, and Scroll-to-Bottom toggle.
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 520, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, s5e_build_n_entries_snap(40))
	_ = view_render_frame(v, 1.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return

	// Scroll up so the Scroll-to-Bottom button (`LAYER_MAIN + 1`) becomes visible and interactive.
	cx := (sb.rect.x0 + sb.rect.x1) * 0.5
	cy := (sb.rect.y0 + sb.rect.y1) * 0.5
	_ = s5d_wheel(v, cx, cy, 0, 8.0, 1.05)
	for step in 1 ..= 30 {
		_ = view_render_frame(v, 1.05 + f64(step) * 0.03)
	}
	stb := v.shell.transcript_stb_btn
	testing.expect(t, stb != nil && !(.Hidden in stb.flags))
	if stb == nil do return

	stb_pt := ui.Vec2{(stb.rect.x0 + stb.rect.x1) * 0.5, (stb.rect.y0 + stb.rect.y1) * 0.5}
	free_pt := ui.Vec2{sb.rect.x0 + 40.0, sb.rect.y0 + 40.0}

	// Same frame, two different positions: cache MUST distinguish them accurately!
	testing.expect(t, !ui.ui_point_occluded(&v.shell.ui, free_pt, ui.LAYER_MAIN, include_local_controls = true),
		"E1: free transcript point must not be occluded")
	testing.expect(t, ui.ui_point_occluded(&v.shell.ui, stb_pt, ui.LAYER_MAIN, include_local_controls = true),
		"E1: point over Scroll-to-Bottom button must be occluded for local controls")
	testing.expect(t, !ui.ui_point_occluded(&v.shell.ui, stb_pt, ui.LAYER_MAIN, include_local_controls = false),
		"E1: STB button must not occlude overlay-only queries")

	// Open command palette -> cache invalidates on next frame and free_pt becomes occluded!
	s5d_set_platform(v, .MacOS)
	_ = s5d_key(v, .MacOS, .K, 8)
	v.dirty = true
	_ = view_render_frame(v, 2.1)
	testing.expect(t, ui.ui_point_occluded(&v.shell.ui, free_pt, ui.LAYER_MAIN, include_local_controls = false),
		"E1: opening command palette must invalidate cache and occlude transcript")

	// Close command palette -> cache invalidates and free_pt is unoccluded again!
	_ = s5d_key(v, .MacOS, .Escape, 0)
	v.dirty = true
	_ = view_render_frame(v, 2.2)
	testing.expect(t, !ui.ui_point_occluded(&v.shell.ui, free_pt, ui.LAYER_MAIN, include_local_controls = false),
		"E1: closing command palette must invalidate cache")
}

// ============================================================================
// E2: Edge auto-scroll distance depends ONLY on elapsed time, never on pointer
//     event frequency; holding still continues scrolling; release stops frames
// ============================================================================

@(test)
test_s5e_e2_edge_autoscroll_independent_of_pointer_event_rate :: proc(t: ^testing.T) {
	run_trial :: proc(events_per_frame: int) -> (scrolled_dp: f32, idle_after_release: bool, ok: bool) {
		hs: S5B_Host_State
		defer s5b_host_destroy(&hs)
		eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
		defer view_destroy(v)
		defer engine_destroy(eng)

		s5b_send_transcript_snap(v, s5e_build_n_entries_snap(80))
		_ = view_render_frame(v, 1.0)
		sb := v.shell.transcript_scroll_box
		if sb == nil || sb.scroll.y < 1500.0 do return 0, false, false

		start_sy := sb.scroll.y
		last_tgt := v.shell.sel_targets[len(v.shell.sel_targets) - 1]
		px := last_tgt.content_box.rect.x0 + 40.0
		py := min(sb.rect.y1 - 12.0, last_tgt.content_box.rect.y0 + 10.0)
		edge_y := sb.rect.y0 - 40.0

		// Press and move outside the top edge at t = 2.00
		_ = s5d_pointer_ex(v, 1, 1, px, py, 1.98)
		_ = s5d_pointer_ex(v, 0, 0, px, edge_y, 2.00)

		// Simulate exactly 1.0 second at 60 Hz with `events_per_frame` extra move events per frame
		dt := 1.0 / 60.0
		t_cur := 2.00
		for frame in 1 ..= 60 {
			next_t := 2.00 + f64(frame) * dt
			if events_per_frame > 0 {
				sub_dt := dt / f64(events_per_frame + 1)
				for e in 1 ..= events_per_frame {
					// Slight horizontal jitter keeping exact same vertical distance outside edge
					jx := px + f32(e % 2) * 0.5
					_ = s5d_pointer_ex(v, 0, 0, jx, edge_y, t_cur + f64(e) * sub_dt)
				}
			}
			_ = view_render_frame(v, next_t)
			t_cur = next_t
		}
		end_sy := v.shell.transcript_scroll_box.scroll.y

		// Release mouse and verify zero idle frames once settled
		_ = s5d_pointer_ex(v, 2, 1, px, edge_y, t_cur + 0.01)
		for step in 1 ..= 6 {
			_ = view_render_frame(v, t_cur + 0.01 + f64(step) * 0.05)
		}
		more := view_render_frame(v, t_cur + 0.5)
		return start_sy - end_sy, !more, true
	}

	d0, idle0, ok0 := run_trial(0)
	d1, idle1, ok1 := run_trial(1)
	d8, idle8, ok8 := run_trial(8)
	testing.expect(t, ok0 && ok1 && ok8)
	if !ok0 || !ok1 || !ok8 do return

	// Holding still (0 events/frame) MUST still auto-scroll at ~300 dp/s (60 + 40*6 = 300 dp/s).
	testing.expectf(t, d0 > 250.0 && d0 < 350.0, "E2: expected ~300dp over 1s when held still, got %.2f", d0)
	// 1 event/frame and 8 events/frame MUST scroll the exact same distance as 0 events/frame!
	testing.expectf(t, abs(d1 - d0) < 1.0, "E2: 1 ev/frame scrolled %.2f vs 0 ev/frame %.2f", d1, d0)
	testing.expectf(t, abs(d8 - d0) < 1.0, "E2: 8 ev/frame scrolled %.2f vs 0 ev/frame %.2f", d8, d0)
	testing.expect(t, idle0 && idle1 && idle8, "E2: releasing drag must settle to zero idle frames")
}

// ============================================================================
// E3: Selection clears when its region is no longer displayed (tab switch,
//     page switch, pane close), and is preserved under all floating overlays
// ============================================================================

@(test)
test_s5e_e3_selection_visibility_and_overlay_preservation :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1100, 620, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5d_set_platform(v, .MacOS)
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"assistant","text":"Selectable transcript message for E3 verification."}]}`)
	_ = view_render_frame(v, 1.0)

	ec := v.shell.md_caches["e1"]
	testing.expect(t, ec != nil && len(ec.blocks) == 1)
	if ec == nil || len(ec.blocks) != 1 do return

	select_e1 :: proc(v: ^View, n: int) {
		ui.shell_set_selection_range(
			&v.shell, &v.store, .Transcript,
			ui.Selection_Pos{entry_id = "e1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
			ui.Selection_Pos{entry_id = "e1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = n},
		)
	}

	// 1. Overlays covering Chat MUST preserve the selection:
	//    Command Palette, Context Menu, Dropdown, Settings, Account, Confirm modal.
	select_e1(v, len(ec.blocks[0].plain_text))
	testing.expect(t, v.shell.selection.active)

	// Command Palette
	_ = s5d_key(v, .MacOS, .K, 8)
	testing.expect(t, v.shell.palette.open)
	v.dirty = true
	_ = view_render_frame(v, 1.1)
	testing.expect(t, v.shell.selection.active, "E3: Command Palette must preserve selection")
	_ = s5d_key(v, .MacOS, .Escape, 0)

	// Context Menu
	sb := v.shell.transcript_scroll_box
	_ = s5d_pointer_ex(v, 1, 2, (sb.rect.x0 + sb.rect.x1) * 0.5, (sb.rect.y0 + sb.rect.y1) * 0.5, 1.15)
	testing.expect(t, v.shell.menu.open)
	v.dirty = true
	_ = view_render_frame(v, 1.2)
	testing.expect(t, v.shell.selection.active, "E3: Context Menu must preserve selection")
	_ = ui.menu_close(&v.shell.menu)

	// Dropdown
	ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{100, 100, 220, 128}, 1100, 620, 1.25, "", &v.store, &v.shell.i18n, v.shell.send_mode)
	v.dirty = true
	_ = view_render_frame(v, 1.3)
	testing.expect(t, v.shell.selection.active, "E3: Dropdown must preserve selection")
	ui.dropdown_close(&v.shell.dropdown)

	// Settings modal (opened from Coding page)
	if len(v.store.settings_return_route) > 0 do delete(v.store.settings_return_route)
	v.store.settings_return_route = strings.clone("/at/w/ses_1?app=pi.coding.app")
	proto.store_set_route(&v.store, "/at/w/ws_root/settings")
	v.dirty = true
	_ = view_render_frame(v, 1.4)
	testing.expect(t, v.shell.selection.active, "E3: Settings modal must preserve selection")
	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app")

	// Account modal (opened over Coding page)
	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me")
	v.dirty = true
	_ = view_render_frame(v, 1.5)
	testing.expect(t, v.shell.selection.active, "E3: Account modal must preserve selection")
	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app")

	// Confirm modal
	v.shell.plugin_confirm_disable_self = true
	v.dirty = true
	_ = view_render_frame(v, 1.6)
	testing.expect(t, v.shell.selection.active, "E3: Confirm modal must preserve selection")
	v.shell.plugin_confirm_disable_self = false
	v.dirty = true
	_ = view_render_frame(v, 1.65)
	testing.expect(t, v.shell.selection.active)

	// 2. Switching tab to Files hides Chat -> selection MUST clear and Cmd+C must NOT copy!
	v.shell.panes.groups[0].active_tab = .Files
	v.dirty = true
	_ = view_render_frame(v, 1.7)
	testing.expect(t, !v.shell.selection.active, "E3: switching tab away from Chat must clear Transcript selection")
	clip_before := len(hs.clipboard_sets)
	_ = s5d_key(v, .MacOS, .C, 8)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)

	// 3. Navigating to Inbox hides Chat -> selection MUST clear and Cmd+C must NOT copy!
	v.shell.panes.groups[0].active_tab = .Chat
	v.dirty = true
	_ = view_render_frame(v, 1.8)
	select_e1(v, len(ec.blocks[0].plain_text))
	testing.expect(t, v.shell.selection.active)
	proto.store_set_route(&v.store, proto.route_inbox())
	v.dirty = true
	_ = view_render_frame(v, 1.9)
	testing.expect(t, !v.shell.selection.active, "E3: navigating to Inbox must clear Transcript selection")
	clip_before = len(hs.clipboard_sets)
	_ = s5d_key(v, .MacOS, .C, 8)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)

	// 4. Split pane: select in right Files pane, then close right pane -> File selection MUST clear!
	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app")
	v.shell.panes.split_count = 2
	v.shell.panes.groups[0].active_tab = .Chat
	v.shell.panes.groups[1].active_tab = .Files
	v.shell.panes.active_group = 1
	v.dirty = true
	_ = view_render_frame(v, 2.0) // triggers files.tree sub
	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_msg := strings.concatenate({`{"kind":"snap","subId":"`, ft_sub, `","topic":"files.tree","data":{"path":"/work","entries":[{"name":"a.odin","path":"/work/a.odin","kind":"file"}]}}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)ft_msg, true)
	v.store.open_file_status = .Ready
	if len(v.store.open_file_path) > 0 do delete(v.store.open_file_path)
	v.store.open_file_path = strings.clone("/work/a.odin")
	v.store.open_file_rev = 1
	if len(v.store.open_file_content) > 0 do delete(v.store.open_file_content)
	v.store.open_file_content = strings.clone("package demo\nmain :: proc() {}")
	v.dirty = true
	_ = view_render_frame(v, 2.1)

	ui.shell_set_selection_range(
		&v.shell, &v.store, .File,
		ui.Selection_Pos{file_line = 1, byte_offset = 0},
		ui.Selection_Pos{file_line = 1, byte_offset = len("package demo")},
	)
	testing.expect(t, v.shell.selection.active && v.shell.selection.region == .File)

	// Closing right pane hides Files -> File selection clears!
	v.shell.panes.split_count = 1
	v.shell.panes.active_group = 0
	v.dirty = true
	_ = view_render_frame(v, 2.2)
	testing.expect(t, !v.shell.selection.active, "E3: closing pane containing File selection must clear it")
}

// ============================================================================
// E4: On macOS Coding page, Opt+Cmd+Q is always consumed even when overlays
//     (Command Palette, Menu, Dropdown, Settings, Account) are open, doing nothing
// ============================================================================

@(test)
test_s5e_e4_macos_opt_cmd_q_consumed_under_overlays :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 560, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5d_set_platform(v, .MacOS)
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"q1","role":"assistant","text":"Quote guard text."}]}`)
	_ = view_render_frame(v, 1.0)

	ec := v.shell.md_caches["q1"]
	testing.expect(t, ec != nil && len(ec.blocks) == 1)
	if ec == nil || len(ec.blocks) != 1 do return

	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "q1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "q1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = len("Quote guard")},
	)
	ime.text_buffer_clear(&v.shell.composer)

	// 1. Command Palette open -> eaten (true), no quote inserted!
	_ = s5d_key(v, .MacOS, .K, 8)
	testing.expect(t, v.shell.palette.open)
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q must be eaten while Command Palette is open")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	_ = s5d_key(v, .MacOS, .Escape, 0)

	// 2. Context Menu open -> eaten (true), no quote inserted!
	sb := v.shell.transcript_scroll_box
	_ = s5d_pointer_ex(v, 1, 2, (sb.rect.x0 + sb.rect.x1) * 0.5, (sb.rect.y0 + sb.rect.y1) * 0.5, 1.1)
	testing.expect(t, v.shell.menu.open)
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q must be eaten while Context Menu is open")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	_ = ui.menu_close(&v.shell.menu)

	// 3. Dropdown open -> eaten (true), no quote inserted!
	ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{100, 100, 220, 128}, 1000, 560, 1.2, "", &v.store, &v.shell.i18n, v.shell.send_mode)
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q must be eaten while Dropdown is open")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	ui.dropdown_close(&v.shell.dropdown)

	// 4. Settings & Account modals opened over Coding page -> eaten (true), no quote inserted!
	if len(v.store.settings_return_route) > 0 do delete(v.store.settings_return_route)
	v.store.settings_return_route = strings.clone("/at/w/ses_1?app=pi.coding.app")
	proto.store_set_route(&v.store, "/at/w/ws_root/settings")
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q must be eaten while Settings is open over Coding")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me")
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q must be eaten while Account is open over Coding")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// 5. On Inbox with Command Palette open -> NOT Coding page, must NOT intercept!
	proto.store_set_route(&v.store, proto.route_inbox())
	_ = s5d_key(v, .MacOS, .K, 8)
	testing.expect(t, !s5d_key(v, .MacOS, .Q, 4 | 8), "E4: macOS Opt+Cmd+Q on Inbox with Palette must not intercept")
	_ = s5d_key(v, .MacOS, .Escape, 0)

	// 6. On Windows Coding page with Command Palette open -> must NOT intercept and must NOT quote!
	proto.store_set_route(&v.store, "/at/w/ses_1?app=pi.coding.app")
	s5d_set_platform(v, .Windows)
	_ = s5d_key(v, .Windows, .K, 2)
	testing.expect(t, !s5d_key(v, .Windows, .Q, 2 | 4), "E4: Windows Ctrl+Alt+Q under overlay must not intercept")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	_ = s5d_key(v, .Windows, .Escape, 0)
}

// ============================================================================
// E5: Double-clicking or dragging without scrolling while at bottom resumes
//     Follow_Bottom on the SAME release frame; scrolling during drag uses C8
// ============================================================================

@(test)
test_s5e_e5_selection_resumes_follow_bottom_unless_scrolled :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, s5e_build_n_entries_snap(30))
	_ = view_render_frame(v, 1.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)

	// 1. Double-click a word at bottom; while button is STILL held, a tall new message arrives.
	last_tgt := v.shell.sel_targets[len(v.shell.sel_targets) - 1]
	wx := last_tgt.content_box.rect.x0 + 20.0
	wy := last_tgt.content_box.rect.y0 + 10.0
	sy_before := sb.scroll.y

	_ = s5d_pointer_ex(v, 1, 1, wx, wy, 1.10, 0, 2)
	testing.expect(t, v.shell.selection.active && v.shell.selection.dragging)
	selected_word := strings.clone(ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), context.temp_allocator)
	testing.expect(t, len(selected_word) > 0)

	// New tall message arrives while mouse is held -> view MUST stay put (D7 rule preserved!)
	s5b_send_transcript_ops(v, `[{"op":"upsert_entry","entry":{"id":"live_1","role":"assistant","text":"Live arrival line 1.\n\nLive arrival line 2.\n\nLive arrival line 3.\n\nLive arrival line 4."}}]`)
	v.dirty = true
	_ = view_render_frame(v, 1.15)
	max_sy_grown := max(0.0, v.shell.transcript_scroll_box.view_bounds.y - ui.rect_h(v.shell.transcript_scroll_box.rect))
	testing.expectf(t, max_sy_grown > sy_before + 40.0, "expected transcript height to grow during hold")
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - sy_before) < 1.0,
		"E5: viewport must NOT move while holding mouse during selection (got %.1f, expected %.1f)",
		v.shell.transcript_scroll_box.scroll.y, sy_before)

	// Release mouse -> MUST snap back to bottom on THIS SAME FRAME and stay in Follow_Bottom!
	_ = s5d_pointer_ex(v, 2, 1, wx, wy, 1.20, 0, 2)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - max_sy_grown) < 1.0,
		"E5: releasing non-scrolled selection must return to bottom on same frame (got %.1f, expected %.1f)",
		v.shell.transcript_scroll_box.scroll.y, max_sy_grown)
	testing.expect(t, v.shell.selection.active, "E5: selected word remains active after release")

	// Subsequent arrival continues following bottom!
	s5b_send_transcript_ops(v, `[{"op":"upsert_entry","entry":{"id":"live_2","role":"assistant","text":"Second live arrival."}}]`)
	v.dirty = true
	_ = view_render_frame(v, 1.25)
	max_sy2 := max(0.0, v.shell.transcript_scroll_box.view_bounds.y - ui.rect_h(v.shell.transcript_scroll_box.rect))
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - max_sy2) < 1.0, "E5: follow-bottom must continue")

	// 2. Drag WITHOUT scrolling while new message arrives -> resumes Follow_Bottom on release frame!
	sy_drag := v.shell.transcript_scroll_box.scroll.y
	last_tgt_d := v.shell.sel_targets[len(v.shell.sel_targets) - 1]
	dx := last_tgt_d.content_box.rect.x0 + 12.0
	dy := min(v.shell.transcript_scroll_box.rect.y1 - 12.0, last_tgt_d.content_box.rect.y0 + 10.0)
	_ = s5d_pointer_ex(v, 1, 1, dx, dy, 1.26)
	_ = s5d_pointer_ex(v, 0, 0, dx + 60.0, dy, 1.27)
	testing.expect(t, v.shell.selection.dragging)
	s5b_send_transcript_ops(v, `[{"op":"upsert_entry","entry":{"id":"live_3","role":"assistant","text":"Third live arrival line 1.\n\nThird live arrival line 2.\n\nThird live arrival line 3."}}]`)
	v.dirty = true
	_ = view_render_frame(v, 1.28)
	max_sy3 := max(0.0, v.shell.transcript_scroll_box.view_bounds.y - ui.rect_h(v.shell.transcript_scroll_box.rect))
	testing.expectf(t, max_sy3 > sy_drag + 30.0, "expected growth during char drag")
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - sy_drag) < 1.0, "E5: char drag must not move view")
	_ = s5d_pointer_ex(v, 2, 1, dx + 60.0, dy, 1.29)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - max_sy3) < 1.0,
		"E5: releasing non-scrolled char drag must return to bottom on same frame")

	// 3. Drag WITH edge auto-scroll up -> releasing follows C8 and stays in Reader_Place!
	last_tgt2 := v.shell.sel_targets[len(v.shell.sel_targets) - 1]
	px := last_tgt2.content_box.rect.x0 + 20.0
	py := min(v.shell.transcript_scroll_box.rect.y1 - 12.0, last_tgt2.content_box.rect.y0 + 10.0)
	_ = s5d_pointer_ex(v, 1, 1, px, py, 1.30)
	_ = s5d_pointer_ex(v, 0, 0, px, v.shell.transcript_scroll_box.rect.y0 - 40.0, 1.32)
	for step in 1 ..= 6 {
		_ = view_render_frame(v, 1.32 + f64(step) * 0.03)
	}
	_ = s5d_pointer_ex(v, 2, 1, px, v.shell.transcript_scroll_box.rect.y0 - 40.0, 1.52)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
}

// ============================================================================
// E6: Nested lists, task items, mid-item starts, continuation paragraphs &
//     code fences in copy vs quote, plus AST offscreen parity
// ============================================================================

@(test)
test_s5e_e6_nested_list_copy_and_quote :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 680, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Nested list (`- ` = 2 cols, `1. ` = 3 cols) + task items + mid-item + sub-tree re-basing
	md_nested := "- a\n  - b\n    1. c\n       - d"
	md_tasks := "- [x] done\n  - [ ] todo\n    1. step"
	md_mid := "- a\n  - hello world\n    - child\n- sibling"
	md_rich := "1. first step\n\n   follow-up paragraph\n\n   ```odin\n   main :: proc() {\n   \treturn\n   }\n   ```\n\n   - nested item\n\n     nested follow-up"

	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	strings.write_string(&b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	s5d_append_asst_entry(&b, "n", 0, md_nested, comma = false)
	s5d_append_asst_entry(&b, "n", 1, md_tasks, comma = true)
	s5d_append_asst_entry(&b, "n", 2, md_mid, comma = true)
	s5d_append_asst_entry(&b, "n", 3, md_rich, comma = true)
	strings.write_string(&b, `]}`)
	s5b_send_transcript_snap(v, strings.to_string(b))
	_ = view_render_frame(v, 1.0)

	// Verify `md_lb_layout_block` and `md_block_build_plain_text` produce identical plain_text & list_items
	for eid in ([]string{"n0", "n1", "n2", "n3"}) {
		ec := v.shell.md_caches[eid]
		testing.expect(t, ec != nil && len(ec.blocks) == 1)
		if ec == nil || len(ec.blocks) != 1 do return
		cb := &ec.blocks[0]
		pb: strings.Builder
		strings.builder_init(&pb, 0, 64, context.temp_allocator)
		li := make([dynamic]ui.Md_List_Item_Meta, 0, 8, context.temp_allocator)
		cr := make([dynamic]ui.Md_Code_Range, 0, 2, context.temp_allocator)
		ui.md_block_build_plain_text(&cb.ast, &pb, &li, &cr, context.temp_allocator)
		testing.expect_value(t, strings.to_string(pb), cb.plain_text)
		testing.expect_value(t, len(li), len(cb.list_items))
		for i in 0 ..< min(len(li), len(cb.list_items)) {
			testing.expect_value(t, li[i].text_start, cb.list_items[i].text_start)
			testing.expect_value(t, li[i].text_end, cb.list_items[i].text_end)
			testing.expect_value(t, li[i].indent_cols, cb.list_items[i].indent_cols)
			testing.expect_value(t, li[i].marker_width, cb.list_items[i].marker_width)
			testing.expect_value(t, li[i].prefix, cb.list_items[i].prefix)
		}
	}

	// (a) Full nested list copy & quote
	ec0 := v.shell.md_caches["n0"]
	testing.expect_value(t, ec0.blocks[0].plain_text, "a\nb\nc\nd") // plain_text unchanged!
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n0", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "n0", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec0.blocks[0].plain_text)},
	)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "- a\n  - b\n    1. c\n       - d")
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, true, context.temp_allocator), "- a\n  - b\n    1. c\n       - d")

	// (b) Sub-tree starting at `b` -> re-based so `b` starts at column 0!
	b_off := strings.index(ec0.blocks[0].plain_text, "b")
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n0", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = b_off},
		ui.Selection_Pos{entry_id = "n0", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec0.blocks[0].plain_text)},
	)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "- b\n  1. c\n     - d")

	// (c) Task items preserve `- [x] ` and `- [ ] ` and indent children by 2 spaces
	ec1 := v.shell.md_caches["n1"]
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n1", entry_idx = 1, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "n1", entry_idx = 1, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec1.blocks[0].plain_text)},
	)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "- [x] done\n  - [ ] todo\n    1. step")
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, true, context.temp_allocator), "- [x] done\n  - [ ] todo\n    1. step")

	// (d) Starting mid-item (`"world"`): no marker and no indent on that item!
	ec2 := v.shell.md_caches["n2"]
	w_off := strings.index(ec2.blocks[0].plain_text, "world")
	c_end := strings.index(ec2.blocks[0].plain_text, "child") + len("child")
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n2", entry_idx = 2, part = .Assistant_Body, block_idx = 0, byte_offset = w_off},
		ui.Selection_Pos{entry_id = "n2", entry_idx = 2, part = .Assistant_Body, block_idx = 0, byte_offset = c_end},
	)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "world\n- child")

	// Extending to outer `- sibling`: outermost opened item is `sibling` (indent 0), so `child` indents 4 spaces while `"world"` still has no marker/indent!
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n2", entry_idx = 2, part = .Assistant_Body, block_idx = 0, byte_offset = w_off},
		ui.Selection_Pos{entry_id = "n2", entry_idx = 2, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec2.blocks[0].plain_text)},
	)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "world\n    - child\n- sibling")

	// (e) Continuation paragraph + code block inside list item:
	//     - Copy: code verbatim (no added indent, tab preserved), nested list indented
	//     - Quote: continuation paragraph & code fence indented under parent marker width (3 spaces for `1. `, 5 spaces for nested `- `)
	ec3 := v.shell.md_caches["n3"]
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "n3", entry_idx = 3, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "n3", entry_idx = 3, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec3.blocks[0].plain_text)},
	)
	rich_copy := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect_value(t, rich_copy, "1. first step\n\nfollow-up paragraph\n\nmain :: proc() {\n\treturn\n}\n   - nested item\n\nnested follow-up")

	rich_quote := ui.shell_extract_selection_text(&v.shell, &v.store, true, context.temp_allocator)
	expected_quote := "1. first step\n\n   follow-up paragraph\n\n   ```odin\n   main :: proc() {\n   \treturn\n   }\n   ```\n   - nested item\n\n     nested follow-up"
	testing.expect_value(t, rich_quote, expected_quote)

	// (f) Offscreen fallback path (no cache) produces the exact same nested copy & quote!
	if k3, old_ec := delete_key(&v.shell.md_caches, "n3"); old_ec != nil {
		ui.md_entry_cache_destroy(old_ec)
		free(old_ec)
		delete(k3)
	}
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), rich_copy)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, true, context.temp_allocator), expected_quote)
}

// ============================================================================
// E7: S5 Acceptance Test — Rune-by-rune streaming of nested list, table,
//     long wrapping link, and unclosed code block:
//     - All preceding blocks keep constant Y position and plain_text;
//     - Total height stays identical when run transitions from busy to idle;
//     - Zero idle frames requested once finished.
// ============================================================================

@(test)
test_s5e_e7_streaming_s5_acceptance_no_jump_and_zero_idle :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 860, 640, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"s5_ok","role":"assistant","text":""}]}`)
	t_now: f64 = 1.0
	_ = view_render_frame(v, t_now)
	t_now += 0.05

	stream := "Intro summary paragraph settled first.\n\n" +
		"- top item\n" +
		"  - nested item\n" +
		"    1. ordered leaf\n\n" +
		"| Module | Status | Notes |\n" +
		"| --- | :---: | ---: |\n" +
		"| `markdown.odin` | Ready | Streaming safe |\n" +
		"| `selection.odin` | Ready | Width independent |\n\n" +
		"Read [the comprehensive S5 streaming layout and selection architecture specification guide](https://example.com/docs/s5/streaming-layout-acceptance) for full details.\n\n" +
		"```odin\n" +
		"render_step :: proc(x: int) -> int {\n" +
		"\treturn x * 2\n" +
		"}\n" +
		"```\n\n" +
		"Final concluding sentence."

	Saved_Block :: struct {
		recorded:   bool,
		y0:         f32,
		y1:         f32,
		plain_text: string,
	}
	saved: [16]Saved_Block
	defer {
		for &sb_it in saved {
			if len(sb_it.plain_text) > 0 do delete(sb_it.plain_text)
		}
	}

	// Stream rune-by-rune through real `append_text` ops while `run == "busy"`.
	prev_bi := 0
	for _, bi in stream {
		if bi == 0 do continue
		delta := stream[prev_bi:bi]
		prev_bi = bi
		op := strings.concatenate({`[{"op":"append_text","entryId":"s5_ok","delta":"`, s5b_json_escape(delta), `"}]`}, context.temp_allocator)
		s5b_send_transcript_ops(v, op)
		_ = view_render_frame(v, t_now)
		t_now += 0.016

		if ec, ok := v.shell.md_caches["s5_ok"]; ok && len(ec.blocks) >= 2 {
			// Check every block BEFORE the last block (`0 ..< len - 1`).
			limit := min(len(ec.blocks) - 1, len(saved))
			for i in 0 ..< limit {
				cb := &ec.blocks[i]
				if !saved[i].recorded {
					saved[i] = Saved_Block{
						recorded   = true,
						y0         = cb.y0,
						y1         = cb.y1,
						plain_text = strings.clone(cb.plain_text),
					}
				} else {
					testing.expectf(t, abs(cb.y0 - saved[i].y0) < 0.01 && abs(cb.y1 - saved[i].y1) < 0.01,
						"E7: block %d position jumped at byte %d: [%.2f..%.2f] vs [%.2f..%.2f]",
						i, bi, cb.y0, cb.y1, saved[i].y0, saved[i].y1)
					testing.expectf(t, cb.plain_text == saved[i].plain_text,
						"E7: block %d plain_text mutated at byte %d: %q vs %q",
						i, bi, cb.plain_text, saved[i].plain_text)
				}
			}
		}
	}
	// Stream final rune
	if prev_bi < len(stream) {
		delta := stream[prev_bi:]
		op := strings.concatenate({`[{"op":"append_text","entryId":"s5_ok","delta":"`, s5b_json_escape(delta), `"}]`}, context.temp_allocator)
		s5b_send_transcript_ops(v, op)
		_ = view_render_frame(v, t_now)
		t_now += 0.016
	}

	ec_busy := v.shell.md_caches["s5_ok"]
	testing.expect(t, ec_busy != nil && len(ec_busy.blocks) == 6, "E7: expected 6 blocks (para, list, table, link para, code, final para)")
	if ec_busy == nil || len(ec_busy.blocks) != 6 do return
	height_before_idle := ec_busy.total_height
	testing.expect(t, height_before_idle > 200.0)

	// Transition run from busy -> idle: total height MUST NOT change!
	s5b_send_transcript_ops(v, `[{"op":"set_run","run":"idle"}]`)
	_ = view_render_frame(v, t_now)
	t_now += 0.05
	testing.expectf(t, abs(ec_busy.total_height - height_before_idle) < 0.01,
		"E7: total height changed on busy->idle (%.2f -> %.2f)", height_before_idle, ec_busy.total_height)

	// Settled idle view MUST NOT request any further frames!
	more := view_render_frame(v, t_now)
	testing.expect(t, !more, "E7: completed stream must request zero idle frames")
}
