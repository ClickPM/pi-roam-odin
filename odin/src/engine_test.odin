package pi_odin

import "base:runtime"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import a11y "a11y"
import gpu "gpu"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// Mock Host Harness for End-to-End C ABI Verification
// ============================================================================

Mock_Host_State :: struct {
	test_ctx:            runtime.Context,
	request_frame_count: int,
	a11y_changed_count:  int,
	ime_caret_count:     int,
	last_caret:          Rect,
	last_cursor:         c.int32_t,
	titlebar_rects:      [dynamic]Rect,
	page_sends:          [dynamic]string,
	transport_sends:     [dynamic]string,
	logs:                [dynamic]string,
	clipboard:           string,
}

mock_host_destroy :: proc(m: ^Mock_Host_State) {
	delete(m.titlebar_rects)
	for s in m.page_sends do delete(s)
	delete(m.page_sends)
	for s in m.transport_sends do delete(s)
	delete(m.transport_sends)
	for s in m.logs do delete(s)
	delete(m.logs)
	if len(m.clipboard) > 0 do delete(m.clipboard)
}

make_mock_callbacks :: proc(state: ^Mock_Host_State) -> Host_Callbacks {
	state.test_ctx = context
	return Host_Callbacks{
		struct_size = size_of(Host_Callbacks),
		user_data   = state,
		request_frame = proc "c" (ud: rawptr, _view: ^View) {
			s := (^Mock_Host_State)(ud)
			s.request_frame_count += 1
		},
		transport_send = proc "c" (ud: rawptr, _view: ^View, bytes: [^]u8, length: c.size_t, _is_text: bool) {
			s := (^Mock_Host_State)(ud)
			context = s.test_ctx
			if bytes != nil && length > 0 {
				append(&s.transport_sends, strings.clone(string(bytes[:length])))
			}
		},
		page_send = proc "c" (ud: rawptr, _view: ^View, msg: Str) {
			s := (^Mock_Host_State)(ud)
			context = s.test_ctx
			if msg.ptr != nil && msg.len > 0 {
				append(&s.page_sends, strings.clone(string(msg.ptr[:msg.len])))
			}
		},
		titlebar_controls = proc "c" (ud: rawptr, _view: ^View, rects: [^]Rect, count: c.size_t) {
			s := (^Mock_Host_State)(ud)
			context = s.test_ctx
			clear(&s.titlebar_rects)
			if rects != nil && count > 0 {
				for r in rects[:count] {
					append(&s.titlebar_rects, r)
				}
			}
		},
		set_cursor = proc "c" (ud: rawptr, _view: ^View, cursor: c.int32_t) {
			s := (^Mock_Host_State)(ud)
			s.last_cursor = cursor
		},
		ime_caret = proc "c" (ud: rawptr, _view: ^View, caret: Rect) {
			s := (^Mock_Host_State)(ud)
			s.ime_caret_count += 1
			s.last_caret = caret
		},
		clipboard_set = proc "c" (ud: rawptr, text: Str) {
			s := (^Mock_Host_State)(ud)
			context = s.test_ctx
			if len(s.clipboard) > 0 do delete(s.clipboard)
			s.clipboard = text.ptr != nil && text.len > 0 ? strings.clone(string(text.ptr[:text.len])) : ""
		},
		clipboard_get = proc "c" (ud: rawptr, buf: [^]u8, cap: c.size_t) -> c.size_t {
			s := (^Mock_Host_State)(ud)
			n := c.size_t(len(s.clipboard))
			if buf != nil && cap >= n && n > 0 {
				copy(buf[:n], transmute([]u8)s.clipboard)
			}
			return n
		},
		a11y_changed = proc "c" (ud: rawptr, _view: ^View) {
			s := (^Mock_Host_State)(ud)
			s.a11y_changed_count += 1
		},
		log = proc "c" (ud: rawptr, _level: c.int32_t, msg: Str) {
			s := (^Mock_Host_State)(ud)
			context = s.test_ctx
			if msg.ptr != nil && msg.len > 0 {
				append(&s.logs, strings.clone(string(msg.ptr[:msg.len])))
			}
		},
	}
}

click_at :: proc(view: ^View, x, y: f32, t_s: f64 = 1.0) {
	mv := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = x, y = y, timestamp_sec = t_s}
	_ = pi_odin_view_pointer(view, &mv)
	dn := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x, y = y, timestamp_sec = t_s + 0.005}
	_ = pi_odin_view_pointer(view, &dn)
	up := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x, y = y, timestamp_sec = t_s + 0.010}
	_ = pi_odin_view_pointer(view, &up)
}

// ============================================================================
// 1. C ABI Struct Sizes, Alignment & Null/Size Guards
// ============================================================================

@(test)
test_abi_struct_layout_and_guards :: proc(t: ^testing.T) {
	testing.expect_value(t, pi_odin_abi_version(), u32(1))
	testing.expect_value(t, size_of(Str), 16)
	testing.expect_value(t, size_of(Rect), 16)
	testing.expect_value(t, size_of(Surface_Desc), 32)
	testing.expect_value(t, size_of(Host_Callbacks), 104)
	testing.expect_value(t, size_of(Pointer_Event), 56)
	testing.expect_value(t, size_of(Key_Event), 24)
	testing.expect_value(t, size_of(gpu.R_Instance), 144)

	bad_host := Host_Callbacks{struct_size = 4}
	testing.expect(t, pi_odin_engine_create(&bad_host) == nil, "undersized host struct should fail")

	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	testing.expect(t, eng != nil, "engine should create with valid struct_size")
	defer pi_odin_engine_destroy(eng)

	bad_desc := Surface_Desc{struct_size = 8}
	testing.expect(t, pi_odin_view_create(eng, &bad_desc) == nil, "undersized surface desc should fail")
}

// ============================================================================
// 2. Strict 0% GPU in Classic Mode, On-Demand Dirty Frames & Glass Ordering
// ============================================================================

@(test)
test_classic_mode_zero_gpu_and_ondemand_frames :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{
		struct_size   = size_of(Surface_Desc),
		kind          = .Swap_Chain_Panel,
		native_handle = nil,
		width         = 1280,
		height        = 800,
		scale         = 1.5,
	}
	view := pi_odin_view_create(eng, &desc)
	testing.expect(t, view != nil, "headless view creation should succeed")
	defer pi_odin_view_destroy(view)
	view_set_language_pref(view, .En)

	// Classic mode (`active == false`): MUST render 0 frames and return false
	testing.expect(t, !pi_odin_view_frame(view, 1.0), "inactive view must return false")
	testing.expect_value(t, view.frames_rendered, u64(0))
	testing.expect_value(t, view.gpu_presents, u64(0))

	// Activate Remastered mode: first frame renders and settles (returns false when no animation active)
	pi_odin_view_set_active(view, true)
	testing.expect(t, !pi_odin_view_frame(view, 1.0), "idle static frame must return false")
	testing.expect_value(t, view.frames_rendered, u64(1))

	// Second call while clean & idle: MUST NOT re-render
	testing.expect(t, !pi_odin_view_frame(view, 1.016), "clean idle view must not render")
	testing.expect_value(t, view.frames_rendered, u64(1))

	// Zero-sized view must never render even when active & dirty
	pi_odin_view_resize(view, 0, 0, 1.0)
	testing.expect(t, !pi_odin_view_frame(view, 2.0), "zero-sized view must return false")
	testing.expect_value(t, view.frames_rendered, u64(1))

	// Restore size and open Command Palette (Ctrl+K) -> 100ms reveal returns true while active, then false!
	pi_odin_view_resize(view, 1280, 800, 1.0)
	_ = pi_odin_view_frame(view, 2.0)

	key_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = 0x4B, modifiers = 2}
	testing.expect(t, pi_odin_view_key(view, &key_k), "Ctrl+K should open command palette")
	testing.expect(t, view.shell.palette.open, "palette should be open")

	// During 100ms reveal (`2.033s`): frame returns true (next vsync needed)
	testing.expect(t, pi_odin_view_frame(view, 2.033), "active 100ms popup reveal must request next frame")
	// After 100ms reveal completes (`2.120s`): frame returns false (idle again)
	testing.expect(t, !pi_odin_view_frame(view, 2.120), "completed popup reveal must return false")

	// Verify `.Capture -> Scrim & Shadow -> .Draw` ordering inside Draw_List (`R_Backdrop_Part`)!
	cap_idx, scrim_idx, shadow_idx, draw_idx := -1, -1, -1, -1
	for cmd, idx in view.shell.draw_list.cmds {
		if cmd.kind == .Backdrop_Blur && cmd.backdrop.part == .Capture && cap_idx < 0 do cap_idx = idx
		if cmd.kind == .Backdrop_Blur && cmd.backdrop.part == .Draw && draw_idx < 0 do draw_idx = idx
		if cap_idx >= 0 && draw_idx < 0 && cmd.kind == .Quad {
			if cmd.quad.softness_dp > 0 && shadow_idx < 0 {
				shadow_idx = idx
			} else if ui.rect_w(cmd.quad.rect) >= 1279.0 && scrim_idx < 0 {
				scrim_idx = idx
			}
		}
	}
	testing.expect(t, cap_idx >= 0 && scrim_idx > cap_idx && shadow_idx > cap_idx && draw_idx > shadow_idx,
		"Command Palette must strictly order Backdrop_Capture -> Scrim & Shadow -> Backdrop_Draw")
}

// ============================================================================
// 3. Retained `UI_Box` Flex Layout Solver & Z-Order Layer Buckets
// ============================================================================

@(test)
test_ui_box_flex_layout_and_layer_buckets :: proc(t: ^testing.T) {
	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	theme := ui.make_default_dark_theme()
	ui.ui_begin_frame(&ctx, 1000, 600, 1.0, 1.0)

	// Horizontal container: 240px left rail + Grow right pane + 6px gap
	left := ui.ui_make_box_s(&ctx, "##left", {.Draw_Background})
	left.style.size = {ui.ui_px(240), ui.ui_pct(1.0)}
	left.style.background_color = theme.surface_color

	right := ui.ui_make_box_s(&ctx, "##right", {.Draw_Background})
	right.style.size = {ui.ui_grow(1.0), ui.ui_pct(1.0)}
	right.style.background_color = theme.background

	// Push high-layer floating menu (1008) before a mid-layer palette (1002) -> Z-bucket sort MUST put 1002 before 1008!
	ui.ui_push_layer(&ctx, ui.LAYER_CONTEXT_MENU)
	menu_box := ui.ui_make_box_s(&ctx, "##menu_l", {.Float_X, .Float_Y, .Draw_Background})
	menu_box.float_pos = {100, 100}
	menu_box.style.size = {ui.ui_px(200), ui.ui_px(120)}
	menu_box.style.background_color = ui.Color{1, 0, 0, 1}
	ui.ui_pop_layer(&ctx)

	ui.ui_push_layer(&ctx, ui.LAYER_COMMAND_PALETTE)
	pal_box := ui.ui_make_box_s(&ctx, "##pal_l", {.Float_X, .Float_Y, .Draw_Background})
	pal_box.float_pos = {200, 80}
	pal_box.style.size = {ui.ui_px(560), ui.ui_px(300)}
	pal_box.style.background_color = ui.Color{0, 1, 0, 1}
	ui.ui_pop_layer(&ctx)

	ui.ui_layout(&ctx)
	testing.expect(t, math.abs(ui.rect_w(left.rect) - 240.0) < 0.5, "left rail must be 240dp")
	testing.expect(t, math.abs(ui.rect_w(right.rect) - 760.0) < 0.5, "grow right pane must fill remaining 760dp")
	testing.expect(t, math.abs(right.rect.x0 - 240.0) < 0.5, "right pane must start at x=240")

	dl: ui.Draw_List
	defer ui.draw_list_destroy(&dl)
	ui.draw_list_reset(&dl, 1000, 600, 1.0, theme.background)
	ui.ui_emit_draw_list(&ctx, &dl, &theme)

	pal_draw_idx, menu_draw_idx := -1, -1
	for cmd, idx in dl.cmds {
		if cmd.kind != .Quad do continue
		if cmd.quad.colors[0] == (ui.Color{0, 1, 0, 1}) do pal_draw_idx = idx
		if cmd.quad.colors[0] == (ui.Color{1, 0, 0, 1}) do menu_draw_idx = idx
	}
	testing.expect(t, pal_draw_idx >= 0 && menu_draw_idx > pal_draw_idx, "layer 1002 must draw strictly before layer 1008")
	ui.ui_end_frame(&ctx)
}

// ============================================================================
// 4. Protocol v1 Handshake, Subscriptions, Snap/Ops & Fallback
// ============================================================================

@(test)
test_protocol_v1_stream_and_control_plane :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1200, height = 800, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)

	// Incompatible hello -> must emit `{"type":"fallback",...}` via `page_send`
	pi_odin_view_transport_open(view)
	bad_hello := `{"kind":"hello","v":2,"p4":"2.0.0"}`
	pi_odin_view_transport_recv(view, raw_data(bad_hello), c.size_t(len(bad_hello)), true)
	found_fallback := false
	for msg in mock.page_sends {
		if strings.contains(msg, `"type":"fallback"`) do found_fallback = true
	}
	testing.expect(t, found_fallback, "incompatible hello must trigger fallback page_send")

	// Valid hello (`v == 1`, `p4` starts with `"1.11."` or `"1.10."`) -> auto-subscribes `sessions.list` & `inbox.list`
	testing.expect(t, proto.is_compatible_hello(1, "1.10.0"), "hello v1 + p4 1.10.0 must be compatible")
	testing.expect(t, proto.is_compatible_hello(1, "1.11.x"), "hello v1 + p4 1.11.x must be compatible")
	testing.expect(t, !proto.is_compatible_hello(1, "1.12.0"), "hello v1 + p4 1.12.0 must be rejected")

	good_hello := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"Test Pi","rootWorkspace":"ws_main"}`
	pi_odin_view_transport_recv(view, raw_data(good_hello), c.size_t(len(good_hello)), true)
	testing.expect(t, view.store.hello_valid, "hello v1 + p4 1.11.x must validate")

	sub_sessions, sub_inbox := false, false
	for frame in mock.transport_sends {
		if strings.contains(frame, `"topic":"sessions.list"`) do sub_sessions = true
		if strings.contains(frame, `"topic":"inbox.list"`) do sub_inbox = true
	}
	testing.expect(t, sub_sessions && sub_inbox, "valid hello must subscribe to sessions.list and inbox.list")

	// Sessions snapshot + incremental ops
	snap_sess := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"pi-roam"}],"rows":[{"id":"ses_1","title":"Glass Renderer","projectId":"p1","pinned":true,"run":"idle"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_sess), c.size_t(len(snap_sess)), true)
	testing.expect_value(t, len(view.store.sessions), 1)
	testing.expect_value(t, view.store.active_session_id, "ses_1")

	ops_sess := `{"kind":"ops","subId":"s1","ops":[{"op":"upsert_session","id":"ses_2","title":"中文会话测试","run":"busy"},{"op":"remove_session","id":"ses_nonexistent"}]}`
	pi_odin_view_transport_recv(view, raw_data(ops_sess), c.size_t(len(ops_sess)), true)
	testing.expect_value(t, len(view.store.sessions), 2)

	// Transcript snapshot + streaming append_text + append_thinking + set_run
	snap_tr := `{"kind":"snap","subId":"s3","topic":"transcript.entries","data":{"session":"ses_1","run":"busy","entries":[{"id":"m1","role":"user","text":"你好"},{"id":"m2","role":"assistant","text":"Hello"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_tr), c.size_t(len(snap_tr)), true)
	testing.expect_value(t, len(view.store.transcript_entries), 2)

	ops_tr := `{"kind":"ops","subId":"s3","ops":[{"op":"append_text","entryId":"m2","delta":" 世界"},{"op":"append_thinking","entryId":"m2","delta":"step 1"},{"op":"set_run","run":"idle"}]}`
	pi_odin_view_transport_recv(view, raw_data(ops_tr), c.size_t(len(ops_tr)), true)
	testing.expect_value(t, view.store.transcript_entries[1].text, "Hello 世界")
	testing.expect_value(t, view.store.transcript_entries[1].thinking, "step 1")
	testing.expect_value(t, view.store.transcript_run, proto.Run_State.Idle)

	// Dynamic theme switch & uncovered route progressive fallback
	light_msg := `{"type":"theme","resolved":"light"}`
	pi_odin_view_page_message(view, string_to_str(light_msg))
	testing.expect(t, !view.shell.theme.is_dark, "theme message resolved=light must switch to Light theme")
	testing.expect(t, abs(view.shell.theme.backdrop_lift - 0.4) < 0.01, "Light theme must set backdrop_lift=0.4")

	route_settings := `{"type":"route","entry":"/w/ws_main/~settings"}`
	pi_odin_view_page_message(view, string_to_str(route_settings))
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Settings_Center)

	route_plugins := `{"type":"route","entry":"/w/ws_main/~plugins"}`
	pi_odin_view_page_message(view, string_to_str(route_plugins))
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Plugins_Page)

	route_acct := `{"type":"route","entry":"/w/ws_main/ses_1?modal=pi.chrome.me/shortcuts"}`
	pi_odin_view_page_message(view, string_to_str(route_acct))
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Account_Modal)

	route_fallback := `{"type":"route","entry":"/w/ws_main/~fallback/custom"}`
	pi_odin_view_page_message(view, string_to_str(route_fallback))
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Fallback_Classic)
}

// ============================================================================
// 5. OKLab + WCAG Theme Derivation, 43 Catalog Palettes & 11 Easing Curves
// ============================================================================

@(test)
test_oklab_wcag_theme_and_easings :: proc(t: ^testing.T) {
	cat: ui.Theme_Catalog
	ui.theme_catalog_init(&cat)
	defer ui.theme_catalog_destroy(&cat)

	testing.expect_value(t, len(cat.palettes), 43)

	dd, ok_dd := ui.theme_catalog_find(&cat, "default_dark")
	dl, ok_dl := ui.theme_catalog_find(&cat, "default_light")
	md, ok_md := ui.theme_catalog_find(&cat, "merino_dark")
	ml, ok_ml := ui.theme_catalog_find(&cat, "merino_light")
	testing.expect(t, ok_dd && ok_dl && ok_md && ok_ml, "4 core themes must load from embedded design-tokens.json")
	testing.expect(t, dd.is_dark && abs(dd.backdrop_lift - 0.0) < 0.001, "Default Dark lift must be 0.0")
	testing.expect(t, !dl.is_dark && abs(dl.backdrop_lift - 0.4) < 0.001, "Default Light lift must be 0.4")

	synth_dark := ui.derive_theme_from_base("custom_d", "Custom Dark", ui.color_hex(0x14171e), ui.color_hex(0xd8dee9), ui.color_hex(0x5b9cff))
	testing.expect(t, synth_dark.is_dark, "dark base must classify as dark")
	testing.expect(t, ui.wcag_contrast_ratio(synth_dark.text_muted_color, synth_dark.background) >= 4.45, "dark muted text must meet WCAG AA 4.5:1")
	testing.expect(t, ui.wcag_contrast_ratio(synth_dark.divider_color, synth_dark.background) >= 1.65, "dark divider must meet 1.7:1 target")
	testing.expect(t, ui.wcag_contrast_ratio(synth_dark.scrollbar_active_color, synth_dark.background) >= 2.05, "scrollbar active must meet 2.1:1 target")

	synth_light := ui.derive_theme_from_base("custom_l", "Custom Light", ui.color_hex(0xfafafa), ui.color_hex(0x1f2328), ui.color_hex(0x0969da))
	testing.expect(t, !synth_light.is_dark, "light base must classify as light")
	testing.expect(t, abs(synth_light.backdrop_lift - 0.4) < 0.01, "synthesized light theme must get backdrop_lift=0.4")
	testing.expect(t, ui.wcag_contrast_ratio(synth_light.text_muted_color, synth_light.background) >= 4.45, "light muted text must meet WCAG AA 4.5:1")

	for kind in ui.Easing_Kind {
		testing.expect(t, abs(ui.eval_easing(kind, 0.0)) < 1e-4, "easing(0) must be 0")
		testing.expect(t, abs(ui.eval_easing(kind, 1.0) - 1.0) < 1e-4, "easing(1) must be 1")
	}
	rev33 := ui.eval_popup_reveal(0.033)
	testing.expect(t, rev33.layered && rev33.opacity > 0.69 && rev33.opacity < 0.72, "at 33ms Ease_Out_Cubic should be ~70.4%")
	rev100 := ui.eval_popup_reveal(0.100)
	testing.expect(t, !rev100.layered && rev100.scale == 1.0 && rev100.opacity == 1.0, "at 100ms reveal must finish")
}

// ============================================================================
// 6. Safe Triangle (`8dp / 200ms`) & Wakeup Scheduling
// ============================================================================

@(test)
test_safe_triangle_and_wakeup :: proc(t: ^testing.T) {
	tr := ui.Safe_Triangle_Tracker{
		active_parent_idx = 3,
		has_open_submenu  = true,
		submenu_on_left   = false,
		submenu_rect      = ui.Rect{x0 = 300, y0 = 100, x1 = 500, y1 = 260},
		aim_point         = {200, 140},
		aim_timestamp_s   = 10.0,
	}

	resolved, wakeup := ui.update_menu_safe_triangle(&tr, 4, {220, 152}, 10.050, 1.0)
	testing.expect_value(t, resolved, 3)
	testing.expect(t, math.abs(wakeup - 10.250) < 0.001, "progressing cursor should refresh 200ms wakeup deadline")

	resolved2, wakeup2 := ui.update_menu_safe_triangle(&tr, 4, {220, 152}, 10.260, 1.0)
	testing.expect_value(t, resolved2, 4)
	testing.expect_value(t, wakeup2, f64(0))

	tr.active_parent_idx = 3
	tr.aim_point = {200, 140}
	tr.aim_timestamp_s = 20.0
	resolved3, wakeup3 := ui.update_menu_safe_triangle(&tr, 5, {180, 290}, 20.010, 1.0)
	testing.expect_value(t, resolved3, 5)
	testing.expect_value(t, wakeup3, f64(0))

	wjson := proto.build_page_wakeup(200)
	defer delete(wjson)
	testing.expect_value(t, wjson, `{"type":"wakeup","delayMs":200}`)
	wval, werr := json.parse_string(wjson)
	testing.expect_value(t, werr, json.Error.None)
	defer json.destroy_value(wval)

	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	// Open frosted glass cascading menu via right-click at (200, 100)
	rclick := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 200, y = 100, timestamp_sec = 1.0}
	testing.expect(t, pi_odin_view_pointer(view, &rclick), "right-click must open frosted glass menu")
	testing.expect(t, view.shell.menu.open, "menu should be open")

	// Hover item 3 ("Theme" submenu) -> opens level-1 submenu to the right
	mv_theme := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 240, y = 100 + 5 + 24 * 2 + 9 + 12, timestamp_sec = 1.15}
	_ = pi_odin_view_pointer(view, &mv_theme)
	testing.expect(t, view.shell.menu.levels[1].open, "hovering Theme item must open level-1 submenu")

	// Move diagonally inside 8dp safe triangle -> locks parent 3 and emits `{"type":"wakeup","delayMs":...}`!
	mv_diag := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 320, y = 100 + 5 + 24 * 3 + 9 + 12, timestamp_sec = 1.18}
	_ = pi_odin_view_pointer(view, &mv_diag)
	testing.expect_value(t, view.shell.menu.levels[0].hovered_idx, 3)

	found_wakeup := false
	for msg in mock.page_sends {
		if strings.contains(msg, `"type":"wakeup"`) && strings.contains(msg, `"delayMs":`) do found_wakeup = true
	}
	testing.expect(t, found_wakeup, "moving inside safe triangle must emit wakeup message via host.page_send")

	// After 200ms hardware wakeup fires at 1.40s, `pi_odin_view_frame` auto-switches to sibling item 4!
	_ = pi_odin_view_frame(view, 1.40)
	testing.expect_value(t, view.shell.menu.levels[0].hovered_idx, 4)
}

// ============================================================================
// 7. Hit-Testing, Titlebar Controls, IME Caret, Composer Send & A11y Snapshot
// ============================================================================

@(test)
test_hit_test_titlebar_ime_and_a11y :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	host_msg := `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`
	pi_odin_view_page_message(view, string_to_str(host_msg))
	testing.expect(t, len(mock.titlebar_rects) >= 3, "must report interactive titlebar controls")

	// Hit-test: out-of-bounds (.None), open titlebar drag spacer (.Drag), titlebar button (.Control), composer (.Text)
	testing.expect_value(t, pi_odin_view_hit_test(view, -5, 10), Hit_Kind.None)
	testing.expect_value(t, pi_odin_view_hit_test(view, 560, 18), Hit_Kind.Drag)
	classic_ctrl := mock.titlebar_rects[len(mock.titlebar_rects) - 1] // Classic / 经典 button inside segmented pill
	testing.expect_value(t, pi_odin_view_hit_test(view, classic_ctrl.x + 8, classic_ctrl.y + 8), Hit_Kind.Control)
	testing.expect_value(
		t,
		pi_odin_view_hit_test(view, view.shell.composer_text_rect.x0 + 10, view.shell.composer_text_rect.y0 + 10),
		Hit_Kind.Text,
	)

	// Clicking Classic toggle pill emits `{"type":"toggle"}`
	click_at(view, classic_ctrl.x + 12, classic_ctrl.y + 10, 1.0)
	found_toggle := false
	for m in mock.page_sends {
		if m == `{"type":"toggle"}` do found_toggle = true
	}
	testing.expect(t, found_toggle, "Classic pill click must emit toggle control message")

	// Live stream session + IME composition + commit + Enter sends `transcript.send`
	good_hello := `{"kind":"hello","v":1,"p4":"1.10.0"}`
	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(good_hello), c.size_t(len(good_hello)), true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_ime","title":"IME测试","run":"idle"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

	pi_odin_view_ime_compose(view, string_to_str("nihao"), 0, 5)
	_ = pi_odin_view_frame(view, 3.0)
	testing.expect(t, mock.ime_caret_count > 0, "IME compose must emit host.ime_caret")
	pi_odin_view_ime_commit(view, string_to_str("你好世界"))
	_ = pi_odin_view_frame(view, 3.05)

	// Accessibility snapshot size query & auto-exported live UI_Box semantic JSON
	needed := pi_odin_view_a11y_snapshot(view, nil, 0)
	testing.expect(t, needed > 64, "a11y snapshot size query must return required byte length")

	small: [16]u8
	testing.expect_value(t, pi_odin_view_a11y_snapshot(view, &small[0], 16), needed)

	buf := make([]u8, int(needed))
	defer delete(buf)
	written := pi_odin_view_a11y_snapshot(view, raw_data(buf), needed)
	testing.expect_value(t, written, needed)

	parsed, err := json.parse(buf)
	if err != .None {
		testing.expectf(t, false, "invalid a11y JSON (%v): %s", err, string(buf))
	}
	defer json.destroy_value(parsed)

	snap_str := string(buf)
	testing.expect(t, strings.contains(snap_str, "Classic / 经典"), "a11y tree must include titlebar Classic button")
	testing.expect(t, strings.contains(snap_str, "IME测试"), "a11y tree must include session row")
	testing.expect(t, strings.contains(snap_str, "Message Composer"), "a11y tree must include composer input")
	testing.expect(t, strings.contains(snap_str, "你好世界"), "a11y composer value must reflect committed UTF-8 CJK text")
	testing.expect(t, mock.a11y_changed_count > 0, "a11y_changed must be signaled on structural updates")

	// Enter submits composer text over transport
	enter_key := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = 0x0D}
	testing.expect(t, pi_odin_view_key(view, &enter_key), "Enter should submit composer")
	found_send := false
	for frame in mock.transport_sends {
		if strings.contains(frame, `"method":"transcript.send"`) && strings.contains(frame, "你好世界") {
			found_send = true
		}
	}
	testing.expect(t, found_send, "Enter in composer must emit transcript.send with committed UTF-8 CJK text")

	// A11y action on Classic button triggers toggle
	prev_sends := len(mock.page_sends)
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_CLASSIC, c.int32_t(a11y.Action_Kind.Press))
	testing.expect(t, len(mock.page_sends) > prev_sends, "a11y press on Classic button must emit toggle")
}

// ============================================================================
// 8. Real `vendor:wgpu` DX12/Metal Unified `R_Instance` + `R_Backdrop_Part` Smoke Test
// ============================================================================

@(test)
test_wgpu_shaders_and_glass_pipeline_smoke :: proc(t: ^testing.T) {
	// Run DX12/Metal device & pipeline smoke on a worker thread so Windows DX12/DXC
	// internal first-chance C++ exceptions (`0xE06D7363`) are handled by DX12's SEH
	// rather than intercepted by Odin's test runner VEH on the test thread.
	Smoke_Job :: struct {
		dl:          ^ui.Draw_List,
		ok:          bool,
		readback_ok: bool,
		non_zero_px: int,
	}

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	sh: ui.Shell
	ui.shell_init(&sh, 640, 400, 1.0)
	defer ui.shell_destroy(&sh)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	ui.palette_open(&sh.palette, 1.0, sh.theme.id, &store, &sh.catalog)
	ui.shell_layout_and_build(&sh, &store, &tree, 1.05)

	job := Smoke_Job{dl = &sh.draw_list}
	worker := thread.create_and_start_with_data(&job, proc(raw: rawptr) {
		j := (^Smoke_Job)(raw)
		ctx: gpu.Gpu_Context
		gpu.gpu_context_init(&ctx)
		defer gpu.gpu_context_destroy(&ctx)
		j.ok = gpu.gpu_smoke_test_offscreen(&ctx, j.dl)

		rgba := make([]u8, 640 * 400 * 4)
		defer delete(rgba)
		j.readback_ok = gpu.gpu_render_offscreen_rgba(&ctx, j.dl, 640, 400, {0.10, 0.13, 0.20, 1.0}, rgba)
		if j.readback_ok {
			for i := 0; i < len(rgba); i += 4 {
				if (rgba[i] | rgba[i + 1] | rgba[i + 2]) != 0 && rgba[i + 3] == 255 {
					j.non_zero_px += 1
				}
			}
		}
	})
	thread.join(worker)
	thread.destroy(worker)

	testing.expect(t, job.ok, "DX12/Metal wgpu shaders (ui_uber.wgsl, glass_blur.wgsl, blit.wgsl), Lucide icons, CJK font atlas, and 3-step glass blur must execute cleanly")
	testing.expect(t, job.readback_ok && job.non_zero_px > 10000, "gpu_render_offscreen_rgba must read back valid composited RGBA8 pixels")
}

// ============================================================================
// 9. Phase 3 Protocol §2.4 Extensions, 3-Level Menu, Palette Chips & Multi-Pane
// ============================================================================

@(test)
test_phase3_protocol_and_7board_interactions :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	good_hello := `{"kind":"hello","v":1,"p4":"1.10.0"}`
	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(good_hello), c.size_t(len(good_hello)), true)

	// §2.4 topics: inbox.list (waiting + history), files.tree, git.status, git.diff, terminals.list, session.info, home.overview, settings.overview
	snap_inbox := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"waiting":[{"id":"in1","sessionId":"ses_1","sessionTitle":"Glass Renderer","kind":"pi.things.elevation","title":"Run cargo test","summary":"cargo test --workspace","createdAt":1766560000000}],"history":[{"id":"in0","sessionId":"ses_1","sessionTitle":"Glass Renderer","kind":"pi.things.question","title":"Pick blur radius","decision":"approved","resolvedAt":1766556400000}],"unreadCount":1}}`
	pi_odin_view_transport_recv(view, raw_data(snap_inbox), c.size_t(len(snap_inbox)), true)
	testing.expect_value(t, len(view.store.inbox_waiting), 1)
	testing.expect_value(t, len(view.store.inbox_history), 1)
	testing.expect_value(t, view.store.inbox_waiting[0].created_at_ms, i64(1766560000000))
	testing.expect_value(t, view.store.inbox_history[0].resolved_at_ms, i64(1766556400000))

	snap_files := `{"kind":"snap","subId":"s4","topic":"files.tree","data":{"session":"ses_1","path":"odin/src","entries":[{"path":"odin/src/ui/shell.odin","name":"shell.odin","kind":"file","size":42000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_files), c.size_t(len(snap_files)), true)
	testing.expect_value(t, len(view.store.files_entries), 1)

	snap_git_st := `{"kind":"snap","subId":"s5a","topic":"git.status","data":{"branch":"feat/p3-odin-7boards","baseBranch":"main","changedFiles":[{"path":"odin/src/gpu/font.odin","status":"M","additions":64,"deletions":12}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_git_st), c.size_t(len(snap_git_st)), true)
	testing.expect_value(t, view.store.git_branch, "feat/p3-odin-7boards")
	testing.expect_value(t, len(view.store.git_changed_files), 1)

	snap_git_df := `{"kind":"snap","subId":"s5b","topic":"git.diff","data":{"branch":"feat/p3-odin-7boards","baseBranch":"main","path":"odin/src/gpu/font.odin","hunks":[{"header":"@@ -1,4 +1,5 @@","lines":[{"kind":"add","oldLine":0,"newLine":42,"text":"oversample = 2"}]}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_git_df), c.size_t(len(snap_git_df)), true)
	testing.expect_value(t, len(view.store.git_hunks), 1)

	snap_terms := `{"kind":"snap","subId":"s6","topic":"terminals.list","data":{"rows":[{"id":"t1","title":"pwsh — odin test","running":true}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_terms), c.size_t(len(snap_terms)), true)
	testing.expect_value(t, len(view.store.terminals), 1)

	snap_info := `{"kind":"snap","subId":"s7","topic":"session.info","data":{"session":"ses_1","overview":{"model":"Claude Opus 5.5","thinking":"High","tokensUsed":62400,"tokensLimit":200000,"costUsd":0.42},"trace":[{"id":"st1","step":"gpu.build","ms":340,"status":"ok"}],"tasks":[{"id":"tk1","title":"Verify 12 GPU frames","status":"done"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_info), c.size_t(len(snap_info)), true)
	testing.expect_value(t, view.store.session_info.overview.tokens_used, 62400)
	testing.expect_value(t, len(view.store.session_info.trace), 1)

	snap_settings := `{"kind":"snap","subId":"s8","topic":"settings.overview","data":{"pluginsCount":1,"pendingApply":1,"providers":[{"id":"p1","name":"Anthropic","connected":true,"modelsCount":6}],"plugins":[{"id":"pl1","title":"pi-roam-odin","source":"yours","enabled":true,"pending":true}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_settings), c.size_t(len(snap_settings)), true)
	testing.expect_value(t, len(view.store.settings_plugins), 1)
	testing.expect_value(t, view.store.settings_pending_apply, 1)

	// §2.4 RPC builders (on a tracking-allocator store so leak checker verifies 100% cleanup)
	local_store: proto.Stream_Store
	proto.store_init(&local_store)
	defer proto.store_destroy(&local_store)

	rpc_plg := proto.build_call_settings_toggle_plugin(&local_store, "pl1", false)
	defer delete(rpc_plg)
	testing.expect(t, strings.contains(rpc_plg, `"method":"settings.toggle_plugin"`), "settings.toggle_plugin RPC must serialize")

	// Local Shell (same tracking allocator) to verify Board 2/3/7 interactions with 0 leaks
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	// Board 2: 3-level cascading menu (Root_Board2 -> Switch Theme [idx 5] -> Dark 28 palettes [idx 5])
	ui.menu_open_quick(&sh.menu, {240, 80}, 1440, 900, 2.0, sh.theme.id, sh.backdrop, false, &sh.catalog, true)
	testing.expect(t, sh.menu.open && sh.menu.show_search, "Board 2 menu must open with embedded search")
	ui.menu_expand_item(&sh.menu, 0, 5, 1440, 900, 2.05, sh.theme.id, sh.backdrop, false, &sh.catalog)
	ui.menu_expand_item(&sh.menu, 1, 5, 1440, 900, 2.10, sh.theme.id, sh.backdrop, false, &sh.catalog)
	testing.expect(t, sh.menu.levels[0].open && sh.menu.levels[1].open && sh.menu.levels[2].open, "3-level cascading glass menu must open all 3 levels")
	testing.expect_value(t, len(sh.menu.levels[2].items), 28)
	_ = ui.menu_close(&sh.menu)

	// Board 3: Unified Command Palette multi-level breadcrumb Chip stack + Backspace pop
	ui.palette_open(&sh.palette, 3.0, sh.theme.id, &local_store, &sh.catalog)
	ui.palette_push_page(&sh.palette, .Search_Messages, &local_store, &sh.catalog)
	testing.expect_value(t, len(sh.palette.page_stack), 1)
	testing.expect(t, ui.palette_pop_page(&sh.palette, &local_store, &sh.catalog), "popping chip must succeed")
	testing.expect_value(t, len(sh.palette.page_stack), 0)
	_ = ui.palette_close(&sh.palette)

	// Board 7: Multi-pane split + tab switching + zoom toggle
	ui.panes_open_tab(&sh.panes, .Markdown, 0)
	ui.panes_split_right(&sh.panes, .Session_Info)
	testing.expect_value(t, sh.panes.split_count, 2)
	testing.expect_value(t, sh.panes.groups[0].active_tab, ui.Pane_Kind.Markdown)
	testing.expect_value(t, sh.panes.groups[1].active_tab, ui.Pane_Kind.Session_Info)
	ui.panes_toggle_zoom(&sh.panes)
	testing.expect(t, sh.panes.zoomed, "zoom toggle must activate")

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)
	ui.shell_layout_and_build(&sh, &local_store, &tree, 3.2)
}

// ============================================================================
// 10. Stage 2 Cross-Platform Visual & Interaction Regression Suite
// ============================================================================

@(test)
test_stage2_regressions_wcag_clip_hit_order_and_toolbar_safe_areas :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	// 1. M-12 / W-06: All 43 palettes' `text_muted_color` must pass WCAG AA (>= 4.5:1) against both bg & surface!
	testing.expect(t, len(sh.catalog.palettes) == 43, "43 built-in palettes must load")
	for p in sh.catalog.palettes {
		r_bg := ui.wcag_contrast_ratio(p.text_muted_color, p.background)
		r_sf := ui.wcag_contrast_ratio(p.text_muted_color, p.surface_color)
		testing.expect(t, r_bg >= 4.50, "text_muted_color must meet >= 4.5:1 against background")
		testing.expect(t, r_sf >= 4.50, "text_muted_color must meet >= 4.5:1 against surface")
	}

	// 2. M-07: Empty clip rect must discard draw commands rather than expanding to full viewport!
	dl: ui.Draw_List
	defer ui.draw_list_destroy(&dl)
	ui.draw_list_reset(&dl, 800, 600, 1.0, {})
	empty_clip := ui.rect_intersect(ui.Rect{0, 0, 100, 100}, ui.Rect{200, 200, 300, 300})
	testing.expect(t, ui.rect_is_empty(empty_clip), "disjoint intersection must be empty")
	ui.dl_push_rect(&dl, ui.Rect{10, 10, 50, 50}, ui.Color{1, 0, 0, 1}, 0, empty_clip)
	ui.dl_push_text(&dl, 10, 10, "invisible", 12, ui.Color{1, 1, 1, 1}, false, empty_clip)
	testing.expect_value(t, len(dl.cmds), 0)

	// 3. M-09 / W-05: Word-aware line wrapper must keep ASCII identifiers & flags intact!
	ui.ui_begin_frame(&sh.ui, 1440, 900, 1.0, 1.0)
	lines := ui.ui_wrap_text_lines(&sh.ui, "调整亮色 backdrop_lift 到 0.40 并运行 --apply", 150.0, ui.UI_Font_Spec{size_dp = 11.5})
	for ln in lines {
		testing.expect(t, !strings.has_suffix(ln, "ba") && !strings.has_suffix(ln, "--"), "must not split backdrop_lift or --apply mid-token")
	}
	ui.ui_end_frame(&sh.ui)

	// 4. W-01: Switching Dark -> Light inside Odin must emit `{"type":"theme","dark":false}`!
	ui.shell_effects_clear(&sh.effects)
	_ = ui.shell_set_theme_by_id(&sh, "default_light")
	emitted_light := false
	for msg in sh.effects.page_messages {
		if msg == `{"type":"theme","dark":false}` do emitted_light = true
	}
	testing.expect(t, emitted_light, "switching to light theme must emit host theme sync message")

	// 5. M-34: Deterministic modal button hit-testing — child buttons inside Settings `.Mouse_Sink` dialog MUST always win clicks!
	store.host_ctx = proto.Host_Context{platform = .MacOS, dark = true, backdrop = .Vibrancy, received = true}
	store.route_kind = .Settings_Center
	sh.settings_section = .Appearance
	ui.shell_layout_and_build(&sh, &store, &tree, 2.0)

	// Locate Acrylic (`##app_bd_1`) and Opaque (`##app_bd_3`) buttons and click them across repeated rounds
	btn_rects: [2]ui.Rect
	found_btns := 0
	for _, b in sh.ui.box_cache {
		if b.aria.label == "Acrylic" {
			btn_rects[0] = b.rect
			found_btns += 1
		} else if b.aria.label == "Opaque" {
			btn_rects[1] = b.rect
			found_btns += 1
		}
	}
	testing.expect_value(t, found_btns, 2)
	for round in 0 ..< 6 {
		t_base := 2.1 + f64(round) * 0.2
		ac_pt := ui.Vec2{(btn_rects[0].x0 + btn_rects[0].x1) * 0.5, (btn_rects[0].y0 + btn_rects[0].y1) * 0.5}
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 0, x = ac_pt.x, y = ac_pt.y, timestamp_s = t_base})
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 1, button = 1, x = ac_pt.x, y = ac_pt.y, timestamp_s = t_base + 0.02})
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 2, button = 1, x = ac_pt.x, y = ac_pt.y, timestamp_s = t_base + 0.04})
		testing.expect_value(t, sh.backdrop, proto.Backdrop_Kind.Acrylic)

		op_pt := ui.Vec2{(btn_rects[1].x0 + btn_rects[1].x1) * 0.5, (btn_rects[1].y0 + btn_rects[1].y1) * 0.5}
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 0, x = op_pt.x, y = op_pt.y, timestamp_s = t_base + 0.06})
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 1, button = 1, x = op_pt.x, y = op_pt.y, timestamp_s = t_base + 0.08})
		_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 2, button = 1, x = op_pt.x, y = op_pt.y, timestamp_s = t_base + 0.10})
		testing.expect_value(t, sh.backdrop, proto.Backdrop_Kind.None)
	}

	// 6. M-29 / M-11 / M-30: macOS 329dp unified native toolbar must clear pane 0 tabs & move sidebar header to row 2!
	store.route_kind = .Coding_Session
	store.areas = proto.Safe_Areas{inset_top = 52, inset_left = 78, titlebar_x = 329, titlebar_y = 0, titlebar_w = 771, titlebar_h = 52, dpr = 2, received = true}
	sh.win_w = 1100
	sh.win_h = 720
	sh.rail_collapsed = false
	ui.shell_layout_and_build(&sh, &store, &tree, 4.0)
	chat_tab_x0: f32 = 0
	search_btn_y0: f32 = 0
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.role == .Tab && b.aria.label == "Chat" {
			chat_tab_x0 = b.rect.x0
		}
		if b.a11y_id == a11y.NODE_BTN_SIDEBAR_SEARCH {
			search_btn_y0 = b.rect.y0
		}
	}
	testing.expect(t, chat_tab_x0 >= 328.5, "macOS pane 0 Chat tab must start at or past 329dp native toolbar boundary")
	testing.expect(t, search_btn_y0 >= 51.5, "macOS sidebar header must drop below 52dp native toolbar when left_safe > rail_w - 110")

	// Collapsed rail (48dp): expand button must ALSO start >= 329dp!
	sh.rail_collapsed = true
	ui.shell_layout_and_build(&sh, &store, &tree, 4.1)
	expand_x0: f32 = 0
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.a11y_id == a11y.NODE_BTN_TOGGLE_RAIL {
			expand_x0 = b.rect.x0
		}
	}
	testing.expect(t, expand_x0 >= 328.5, "collapsed sidebar expand button must clear macOS 329dp native toolbar")

	// 7. W-02: 4 tabs in right split pane must keep `+` button at full 22dp width and have zero overlapping titlebar controls!
	sh.win_w = 1440
	sh.win_h = 900
	sh.rail_collapsed = false
	sh.panes.divider.ratio = 0.50
	store.host_ctx = proto.Host_Context{platform = .Windows, dark = true, backdrop = .Mica, received = true}
	store.areas = proto.Safe_Areas{titlebar_x = 0, titlebar_y = 0, titlebar_w = 1302, titlebar_h = 38, dpr = 1, received = true}
	ui.panes_open_tab(&sh.panes, .Session_Info, 1)
	ui.shell_layout_and_build(&sh, &store, &tree, 4.2)
	add_btn_w: f32 = 0
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.aria.label == "Add a view" && b.rect.x0 > 800.0 {
			vis := ui.rect_intersect(b.rect, b.scissor_rect)
			add_btn_w = ui.rect_w(vis)
		}
	}
	testing.expect(t, add_btn_w >= 21.5, "right pane + button must stay at full 22dp width when 4 tabs are open")
	for i in 0 ..< len(sh.titlebar_rects) {
		for j in i + 1 ..< len(sh.titlebar_rects) {
			ov := ui.rect_intersect(sh.titlebar_rects[i], sh.titlebar_rects[j])
			testing.expect(t, ui.rect_w(ov) < 1.0 || ui.rect_h(ov) < 1.0, "titlebar controls must never overlap")
		}
	}

	// 8. Stage 4 regressions:
	//    - W-NEW-01: Modal scrim blocks background titlebar controls & outside dismiss never clicks background!
	//    - M-35: Narrow 480dp macOS window moves Chat tab cleanly to Row 2 & keeps Classic button unclipped!
	//    - M-36 / W-NEW-02: `ellipsize_text` +0.5dp tolerance prevents false-positive `Termin…` truncation!
	//    - W-NEW-03: Context menu search receives Chinese IME commit without leaking into Composer!
	//    - W-NEW-05: `cycle_backdrop` skips non-native backdrop kinds on Windows & macOS!
	//    - M-43: Settings nav rows & palette cards expose semantic A11y nodes!
	store.route_kind = .Settings_Center
	sh.settings_section = .Appearance
	ui.shell_layout_and_build(&sh, &store, &tree, 5.0)
	testing.expect_value(t, len(sh.titlebar_rects), 0)
	found_nav_a11y := false
	found_pal_a11y := false
	for n in tree.nodes {
		if n.name == "Model Providers" && n.role == .List_Item do found_nav_a11y = true
		if n.name == "Merino Dark" && n.role == .Button do found_pal_a11y = true
	}
	testing.expect(t, found_nav_a11y, "Settings nav rows must expose A11y nodes (M-43)")
	testing.expect(t, found_pal_a11y, "Settings palette cards must expose A11y button nodes (M-43)")

	// Outside click dismisses Settings (no return route & no active session -> falls back to Home) without leaking click to underlying sidebar!
	_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 1, button = 1, x = 20, y = 20, timestamp_s = 5.05})
	_ = ui.shell_handle_pointer(&sh, &store, &tree, ui.Pointer_Input{phase = 2, button = 1, x = 20, y = 20, timestamp_s = 5.08})
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Home_Launcher)

	// Narrow 480dp macOS window with 329dp native toolbar -> Chat tab on Row 2 (`y >= 52`), Classic unclipped (`x1 <= 480`)!
	store.route_kind = .Coding_Session
	store.host_ctx = proto.Host_Context{platform = .MacOS, dark = true, backdrop = .Vibrancy, received = true}
	store.areas = proto.Safe_Areas{inset_top = 52, inset_left = 78, titlebar_x = 329, titlebar_y = 0, titlebar_w = 151, titlebar_h = 52, dpr = 2, received = true}
	sh.win_w = 480
	sh.win_h = 720
	sh.rail_collapsed = false
	ui.shell_layout_and_build(&sh, &store, &tree, 5.2)
	narrow_chat_y0: f32 = 0
	narrow_classic_w: f32 = 0
	narrow_classic_x1: f32 = 0
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.role == .Tab && b.aria.label == "Chat" {
			narrow_chat_y0 = b.rect.y0
		}
		if b.a11y_id == a11y.NODE_BTN_CLASSIC {
			vis := ui.rect_intersect(b.rect, b.scissor_rect)
			narrow_classic_w = ui.rect_w(vis)
			narrow_classic_x1 = b.rect.x1
		}
	}
	testing.expect(t, narrow_chat_y0 >= 51.5, "480dp narrow macOS window must move Chat tab cleanly onto Row 2 (M-35)")
	testing.expect(t, narrow_classic_w >= 34.0 && narrow_classic_x1 <= 480.5, "480dp narrow macOS window must keep Classic pill unclipped (M-35)")

	// Menu search IME commit routes into `sh.menu.search_query` and never leaks into `sh.composer` (W-NEW-03)
	ui.menu_open_quick(&sh.menu, ui.Vec2{120, 120}, 1440, 900, 5.3, sh.theme.id, sh.backdrop, false, &sh.catalog, true)
	ime.text_buffer_clear(&sh.composer)
	ui.shell_ime_commit(&sh, &store, "主题")
	testing.expect_value(t, sh.menu.search_query, "主题")
	testing.expect_value(t, ime.text_buffer_string(&sh.composer), "")
	_ = ui.menu_close(&sh.menu)

	// Platform-filtered `cycle_backdrop`: Windows must never land on `.Vibrancy`, macOS never on `.Mica` (W-NEW-05)
	store.host_ctx.platform = .Windows
	sh.backdrop = .Mica
	for _ in 0 ..< 4 {
		ui.shell_handle_a11y_action(&sh, &store, a11y.NODE_BTN_BACKDROP, .Press)
		testing.expect(t, sh.backdrop != .Vibrancy, "Windows backdrop cycle must never select Vibrancy")
	}
	store.host_ctx.platform = .MacOS
	sh.backdrop = .Vibrancy
	for _ in 0 ..< 4 {
		ui.shell_handle_a11y_action(&sh, &store, a11y.NODE_BTN_BACKDROP, .Press)
		testing.expect(t, sh.backdrop != .Mica, "macOS backdrop cycle must never select Mica")
	}
}

// ============================================================================
// 11. S1-A10: i18n Token Catalog Invariants, Locale Selection, Placeholders & Switching
// ============================================================================

@(private)
extract_placeholders :: proc(s: string, allocator := context.temp_allocator) -> []string {
	out := make([dynamic]string, allocator)
	i := 0
	for i < len(s) {
		if s[i] == '{' {
			rel := strings.index_byte(s[i + 1:], '}')
			if rel > 0 {
				name := s[i + 1 : i + 1 + rel]
				dup := false
				for existing in out {
					if existing == name { dup = true; break }
				}
				if !dup do append(&out, name)
				i += rel + 2
				continue
			}
		}
		i += 1
	}
	slice.sort(out[:])
	return out[:]
}

@(test)
test_i18n_catalog_integrity :: proc(t: ^testing.T) {
	val, err := json.parse_string(ui.I18N_TOKENS_JSON)
	testing.expect_value(t, err, json.Error.None)
	if err != .None do return
	defer json.destroy_value(val)

	root, ok_root := val.(json.Object)
	testing.expect(t, ok_root, "i18n-tokens.json root must be a JSON object")
	if !ok_root do return

	tokens_v, has_tokens := root["tokens"]
	testing.expect(t, has_tokens, "i18n-tokens.json must contain tokens object")
	tokens_obj, ok_tokens := tokens_v.(json.Object)
	testing.expect(t, ok_tokens, "tokens must be an object")
	if !ok_tokens do return

	// 1. Both locales non-empty, matching placeholder sets, paired .one / .other
	for key_name, entry_v in tokens_obj {
		entry_obj, ok_e := entry_v.(json.Object)
		testing.expectf(t, ok_e, "token %q must be an object", key_name)
		if !ok_e do continue

		en_s, zh_s: string
		if v, ok := entry_obj["en"]; ok {
			if s, is_s := v.(json.String); is_s do en_s = string(s)
		}
		if v, ok := entry_obj["zh-Hans"]; ok {
			if s, is_s := v.(json.String); is_s do zh_s = string(s)
		}
		testing.expectf(t, len(en_s) > 0, "token %q must have non-empty en text", key_name)
		testing.expectf(t, len(zh_s) > 0, "token %q must have non-empty zh-Hans text", key_name)

		en_ph := extract_placeholders(en_s)
		zh_ph := extract_placeholders(zh_s)
		testing.expectf(t, len(en_ph) == len(zh_ph), "token %q placeholder count mismatch (en=%v zh=%v)", key_name, en_ph, zh_ph)
		if len(en_ph) == len(zh_ph) {
			for idx in 0 ..< len(en_ph) {
				testing.expectf(t, en_ph[idx] == zh_ph[idx], "token %q placeholder set mismatch (en=%v zh=%v)", key_name, en_ph, zh_ph)
			}
		}

		if strings.has_suffix(key_name, ".one") {
			other_key := strings.concatenate({key_name[:len(key_name) - 4], ".other"}, context.temp_allocator)
			_, has_other := tokens_obj[other_key]
			testing.expectf(t, has_other, "plural token %q missing paired %q", key_name, other_key)
		} else if strings.has_suffix(key_name, ".other") {
			one_key := strings.concatenate({key_name[:len(key_name) - 6], ".one"}, context.temp_allocator)
			_, has_one := tokens_obj[one_key]
			testing.expectf(t, has_one, "plural token %q missing paired %q", key_name, one_key)
		}
	}

	// 2. Every I18n_Key enum variant exists in JSON and loads into both locales
	state: ui.I18n_State
	ui.i18n_init(&state)
	defer ui.i18n_destroy(&state)
	for k in ui.I18n_Key {
		name := ui.I18N_KEY_NAMES[k]
		_, exists := tokens_obj[name]
		testing.expectf(t, exists, "I18n_Key.%v (%q) missing from docs/i18n-tokens.json", k, name)
		testing.expectf(t, len(state.entries[k][.En]) > 0, "I18n_Key.%v en entry empty", k)
		testing.expectf(t, len(state.entries[k][.Zh_Hans]) > 0, "I18n_Key.%v zh-Hans entry empty", k)
	}
}

@(test)
test_i18n_locale_selection_and_placeholders :: proc(t: ^testing.T) {
	// Language preference resolution
	testing.expect_value(t, ui.resolve_preferred_locale([]string{"zh-Hans-CN"}), ui.Locale.Zh_Hans)
	testing.expect_value(t, ui.resolve_preferred_locale([]string{"zh-CN"}), ui.Locale.Zh_Hans)
	testing.expect_value(t, ui.resolve_preferred_locale([]string{"en-US"}), ui.Locale.En)
	testing.expect_value(t, ui.resolve_preferred_locale([]string{"fr-FR", "zh-Hans"}), ui.Locale.Zh_Hans)
	testing.expect_value(t, ui.resolve_preferred_locale([]string{"fr-FR"}), ui.Locale.En)
	testing.expect_value(t, ui.resolve_preferred_locale([]string{}), ui.Locale.En)
	testing.expect_value(t, ui.resolve_preferred_locale(nil), ui.Locale.En)

	// Placeholder substitution & Han-adjacent space collapsing
	testing.expect_value(t, ui.i18n_format_template("关闭 {view}", {{key = "view", value = "更改"}}), "关闭更改")
	testing.expect_value(t, ui.i18n_format_template("关闭 {view}", {{key = "view", value = "README.md"}}), "关闭 README.md")
	testing.expect_value(t, ui.i18n_format_template("在 {place} 中工作", {{key = "place", value = "主项目"}}), "在主项目中工作")
	testing.expect_value(t, ui.i18n_format_template("在 {place} 中工作", {{key = "place", value = "pi-roam-odin"}}), "在 pi-roam-odin 中工作")
	testing.expect_value(t, ui.i18n_format_template("在 {place} 中工作", {{key = "place", value = "项目 A"}}), "在项目 A 中工作")
	testing.expect_value(t, ui.i18n_format_template("在 {place} 中工作", {{key = "place", value = "Pi 项目"}}), "在 Pi 项目中工作")
	testing.expect_value(t, ui.i18n_format_template("Close {view}", {{key = "view", value = "Changes"}}), "Close Changes")
	testing.expect_value(t, ui.i18n_format_template("Theme: {name}", {{key = "name", value = ""}}), "Theme: ")

	// Plural helper
	state: ui.I18n_State
	ui.i18n_init(&state)
	defer ui.i18n_destroy(&state)
	ui.i18n_set_pref(&state, .En)
	testing.expect_value(t, ui.i18n_tr_count(&state, .Rail_Inbox_Unread_One, .Rail_Inbox_Unread_Other, 1), "Inbox, 1 request waiting")
	testing.expect_value(t, ui.i18n_tr_count(&state, .Rail_Inbox_Unread_One, .Rail_Inbox_Unread_Other, 3), "Inbox, 3 requests waiting")
	ui.i18n_set_pref(&state, .Zh_Hans)
	testing.expect_value(t, ui.i18n_tr_count(&state, .Rail_Inbox_Unread_One, .Rail_Inbox_Unread_Other, 1), "收件箱，1 个请求待处理")
}

@(test)
test_i18n_language_switch_updates_ui_a11y_and_idles :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)
	pi_odin_view_set_active(view, true)

	read_a11y :: proc(v: ^View) -> string {
		needed := pi_odin_view_a11y_snapshot(v, nil, 0)
		buf := make([]u8, int(needed))
		_ = pi_odin_view_a11y_snapshot(v, raw_data(buf), needed)
		return string(buf)
	}

	view_set_language_pref(view, .En)
	_ = pi_odin_view_frame(view, 1.0)
	en_a11y := read_a11y(view)
	defer delete(en_a11y)
	testing.expect(t, strings.contains(en_a11y, "New session"), "English a11y tree must contain 'New session'")
	testing.expect(t, strings.contains(en_a11y, "Projects and sessions"), "English a11y tree must contain sidebar label")

	// Switch to Simplified Chinese -> UI + a11y update, then settle back to zero idle frames
	prev_a11y_count := mock.a11y_changed_count
	view_set_language_pref(view, .Zh_Hans)
	_ = pi_odin_view_frame(view, 1.1)
	zh_a11y := read_a11y(view)
	defer delete(zh_a11y)
	testing.expect(t, mock.a11y_changed_count > prev_a11y_count, "language switch must notify host a11y_changed")
	testing.expect(t, strings.contains(zh_a11y, "新建会话"), "Chinese a11y tree must contain '新建会话'")
	testing.expect(t, strings.contains(zh_a11y, "项目和会话"), "Chinese a11y tree must contain Chinese sidebar label")

	// Verify drawn text also switched to Chinese ("新建", "等待数据流连接…")
	found_zh_draw := false
	for cmd in view.shell.draw_list.cmds {
		if cmd.kind != .Text do continue
		if ui.draw_list_text_slice(&view.shell.draw_list, cmd.text) == "新建" {
			found_zh_draw = true
			break
		}
	}
	testing.expect(t, found_zh_draw, "drawn UI text must switch to Chinese")

	// Subsequent frame must settle cleanly to zero idle frames
	testing.expect(t, !pi_odin_view_frame(view, 1.2), "view must return to zero idle frames after language switch")
}

// ============================================================================
// 12. S1-A1 & A2: Send Modes and New Session Project Routing
// ============================================================================

@(test)
test_send_modes_and_new_session_project :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// All 3 Send_Mode protocol payloads
	m_steer := proto.build_call_transcript_send(&store, "ses_1", "hello", .Steer)
	defer delete(m_steer)
	testing.expect(t, strings.contains(m_steer, `"mode":"steer"`), "Steer must serialize mode=steer")

	m_fu := proto.build_call_transcript_send(&store, "ses_1", "next", .Follow_Up)
	defer delete(m_fu)
	testing.expect(t, strings.contains(m_fu, `"mode":"follow-up"`), "Follow_Up must serialize mode=follow-up")

	m_chat := proto.build_call_transcript_send(&store, "ses_1", "note", .Chat)
	defer delete(m_chat)
	testing.expect(t, strings.contains(m_chat, `"mode":"chat"`), "Chat must serialize mode=chat")

	// Default shell send mode is Steer, and Chat mode updates button label even when idle
	sh: ui.Shell
	ui.shell_init(&sh, 1280, 800, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)
	testing.expect_value(t, sh.send_mode, proto.Send_Mode.Steer)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)
	sh.send_mode = .Chat
	store.route_kind = .Coding_Session
	store.transcript_run = .Idle
	ui.shell_layout_and_build(&sh, &store, &tree, 1.0)
	send_btn_label := ""
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched == sh.ui.frame_index && b.a11y_id == a11y.NODE_BTN_SEND {
			send_btn_label = b.text
			break
		}
	}
	testing.expect_value(t, send_btn_label, "Chat")

	// sessions.create with and without projectId
	c_with := proto.build_call_sessions_create(&store, "proj_alpha", "", "Build it")
	defer delete(c_with)
	testing.expect(t, strings.contains(c_with, `"projectId":"proj_alpha"`), "sessions.create with project must include projectId")
	testing.expect(t, strings.contains(c_with, `"text":"Build it"`), "sessions.create must include text")

	c_without := proto.build_call_sessions_create(&store, "", "", "Scratch task")
	defer delete(c_without)
	testing.expect(t, !strings.contains(c_without, `"projectId"`), "sessions.create without project must omit projectId")

	// Route-based project selection on Start_Project (`~new/<workspace>`)
	store.connected = true
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)hello, true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"},{"id":"proj_b","name":"Beta","archived":true}],"rows":[]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)snap_s, true)

	// Navigate to ~new/proj_a -> submit composer includes projectId="proj_a"
	ui.navigate_to_route(&sh, &store, proto.route_new_session(store.root_workspace, "proj_a"))
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Start_Project)
	testing.expect_value(t, ui.current_start_project_id(&store), "proj_a")
	ui.shell_effects_clear(&sh.effects)
	ui.shell_insert_text(&sh, &store, "Start in Alpha")
	ui.submit_composer(&sh, &store, 2.0)
	testing.expect_value(t, len(sh.effects.transport_messages), 1)
	testing.expect(t, strings.contains(sh.effects.transport_messages[0], `"projectId":"proj_a"`), "Start composer must send selected projectId")

	// Navigate to ~new/<root> -> treated as no project -> omits projectId
	ui.navigate_to_route(&sh, &store, proto.route_new_session(store.root_workspace, ""))
	testing.expect_value(t, ui.current_start_project_id(&store), "")
	ui.shell_effects_clear(&sh.effects)
	ui.shell_insert_text(&sh, &store, "Start without project")
	ui.submit_composer(&sh, &store, 2.5)
	testing.expect_value(t, len(sh.effects.transport_messages), 1)
	testing.expect(t, !strings.contains(sh.effects.transport_messages[0], `"projectId"`), "root workspace on ~new/ must omit projectId")
}

// ============================================================================
// 13. S1-A3: Millisecond Timestamps, Zero, Same-Day, Cross-Day & Timezone Conversion
// ============================================================================

@(test)
test_timestamp_parsing_and_formatting :: proc(t: ^testing.T) {
	// Parse numeric ms timestamps (and reject string / 0 gracefully)
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"s1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"s2","title":"Zero","run":"idle","updatedAt":0},{"id":"s3","title":"Legacy","run":"idle","updatedAt":"2m ago"}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)snap, true)
	testing.expect_value(t, store.sessions[0].updated_at_ms, i64(1766563200000))
	testing.expect_value(t, store.sessions[1].updated_at_ms, i64(0))
	testing.expect_value(t, store.sessions[2].updated_at_ms, i64(0))

	// Construct fixed deterministic TZ_Region: UTC+8 (`Asia/Shanghai`) and UTC-5 (`America/New_York`)
	tz_plus8 := datetime.TZ_Region{
		name  = "UTC+8",
		rrule = datetime.TZ_RRule{std_offset = 8 * 3600, has_dst = false},
	}
	tz_minus5 := datetime.TZ_Region{
		name  = "UTC-5",
		rrule = datetime.TZ_RRule{std_offset = -5 * 3600, has_dst = false},
	}

	// Reference now: 2026-12-24 10:00:00 UTC -> 18:00 in UTC+8, 05:00 in UTC-5
	now_dt, _ := datetime.components_to_datetime(2026, 12, 24, 10, 0, 0)
	now_utc, _ := time.datetime_to_time(now_dt)

	// 0 ms or nil tz -> empty string (never 1970, never fake UTC)
	testing.expect_value(t, ui.format_timestamp_ms(0, now_utc, &tz_plus8), "")
	testing.expect_value(t, ui.format_timestamp_ms(1766563200000, now_utc, nil), "")

	// Same day in UTC+8: 2026-12-24 06:30:00 UTC = 2026-12-24 14:30 in UTC+8
	same_dt, _ := datetime.components_to_datetime(2026, 12, 24, 6, 30, 0)
	same_t, _ := time.datetime_to_time(same_dt)
	same_ms := time.time_to_unix(same_t) * 1000
	testing.expect_value(t, ui.format_timestamp_ms(same_ms, now_utc, &tz_plus8), "14:30")
	// Same instant in UTC-5 is 01:30 on 2026-12-24 (also same day in UTC-5)
	testing.expect_value(t, ui.format_timestamp_ms(same_ms, now_utc, &tz_minus5), "01:30")

	// Timezone day-boundary test: 2026-12-24 02:15:00 UTC
	// In UTC+8: 2026-12-24 10:15 (same day -> "10:15")
	// In UTC-5: 2026-12-23 21:15 (previous day -> "12-23")
	edge_dt, _ := datetime.components_to_datetime(2026, 12, 24, 2, 15, 0)
	edge_t, _ := time.datetime_to_time(edge_dt)
	edge_ms := time.time_to_unix(edge_t) * 1000
	testing.expect_value(t, ui.format_timestamp_ms(edge_ms, now_utc, &tz_plus8), "10:15")
	testing.expect_value(t, ui.format_timestamp_ms(edge_ms, now_utc, &tz_minus5), "12-23")

	// Cross-day in UTC+8: 2026-12-22 10:00:00 UTC -> "12-22"
	prev_dt, _ := datetime.components_to_datetime(2026, 12, 22, 10, 0, 0)
	prev_t, _ := time.datetime_to_time(prev_dt)
	prev_ms := time.time_to_unix(prev_t) * 1000
	testing.expect_value(t, ui.format_timestamp_ms(prev_ms, now_utc, &tz_plus8), "12-22")

	// Also verify local timezone loads cleanly on this OS without leaking
	if local_tz, ok := timezone.region_load("local"); ok {
		defer timezone.region_destroy(local_tz)
		res := ui.format_timestamp_ms(same_ms, now_utc, local_tz)
		testing.expect(t, len(res) == 5, "local timezone formatted timestamp must be HH:MM or MM-DD")
	}
}

// ============================================================================
// 14. S1-A4: Appendix B Route Classification, Deduplication, Settings & Account Open/Close
// ============================================================================

@(test)
test_routes_appendix_b_and_settings_account_lifecycle :: proc(t: ^testing.T) {
	// Every route from docs/iterations.md Appendix B
	testing.expect_value(t, proto.classify_route("/at/w/ses_123?app=pi.coding.app"), proto.Route_Kind.Coding_Session)
	testing.expect_value(t, proto.classify_route("/at/w/ses_123/-/~c/conv_1/~entry/4?app=pi.coding.app"), proto.Route_Kind.Coding_Session)
	testing.expect_value(t, proto.classify_route("/-/~inbox?app=pi.coding.app"), proto.Route_Kind.Inbox)
	testing.expect_value(t, proto.classify_route("/-/~inbox/req_9?app=pi.coding.app"), proto.Route_Kind.Inbox)
	testing.expect_value(t, proto.classify_route("/at/w/ws_root/-/~new/ws_proj?app=pi.coding.app"), proto.Route_Kind.Start_Project)
	testing.expect_value(t, proto.classify_route("/at/w/ws_proj/settings"), proto.Route_Kind.Settings_Center)
	testing.expect_value(t, proto.classify_route("/at/w/ws_proj/settings?tab=tools"), proto.Route_Kind.Settings_Center)
	testing.expect_value(t, proto.classify_route("/?app=pi.home.app"), proto.Route_Kind.Home_Launcher)
	testing.expect_value(t, proto.classify_route("/?app=pi.chrome.plugins"), proto.Route_Kind.Plugins_Page)
	testing.expect_value(t, proto.classify_route("/at/w/ses_123?app=pi.coding.app&modal=pi.chrome.me"), proto.Route_Kind.Account_Modal)
	testing.expect_value(t, proto.classify_route("/at/w/ws_proj/settings?modal=pi.chrome.me"), proto.Route_Kind.Account_Modal)
	testing.expect_value(t, proto.classify_route("/?app=pi.home.app&modal=pi.chrome.me"), proto.Route_Kind.Account_Modal)

	// Account modal query parameter placement (always LAST) & removal
	testing.expect_value(t, proto.route_with_account_modal("/at/w/ses_1?app=pi.coding.app"), "/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me")
	testing.expect_value(t, proto.route_without_account_modal("/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"), "/at/w/ses_1?app=pi.coding.app")
	testing.expect_value(t, proto.route_without_account_modal("/at/w/ses_1?modal=pi.chrome.me&app=pi.coding.app"), "/at/w/ses_1?app=pi.coding.app")
	testing.expect_value(t, proto.route_without_account_modal("/?modal=pi.chrome.me"), "/")

	sh: ui.Shell
	ui.shell_init(&sh, 1280, 800, 1.0)
	defer ui.shell_destroy(&sh)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// Deduplication: navigating twice to the same route emits only ONE navigate message
	ui.navigate_to_route(&sh, &store, proto.route_inbox())
	ui.navigate_to_route(&sh, &store, proto.route_inbox())
	testing.expect_value(t, len(sh.effects.page_messages), 1)
	testing.expect(t, strings.contains(sh.effects.page_messages[0], `/-/`) && strings.contains(sh.effects.page_messages[0], `~inbox?app=pi.coding.app`), "inbox route must match Appendix B")

	// Open Settings from Inbox -> Close Settings returns to Inbox!
	store.root_workspace = strings.clone("ws_root")
	ui.shell_effects_clear(&sh.effects)
	ui.navigate_to_settings(&sh, &store, 1.0)
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Settings_Center)
	testing.expect(t, strings.has_suffix(store.route, "/settings"), "settings route must end with /settings")

	ui.close_settings(&sh, &store)
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Inbox)
	testing.expect_value(t, store.route, "/-/~inbox?app=pi.coding.app")

	// Open Account on Inbox -> appends modal=pi.chrome.me at end; Close Account strips it back to Inbox
	ui.open_account_modal(&sh, &store, 2.0)
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Account_Modal)
	testing.expect_value(t, store.route, "/-/~inbox?app=pi.coding.app&modal=pi.chrome.me")
	ui.close_account_modal(&sh, &store)
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Inbox)
	testing.expect_value(t, store.route, "/-/~inbox?app=pi.coding.app")

	// Close Settings with no saved return route falls back to active session, then Home
	_ = proto.parse_page_message(&store, `{"type":"route","entry":"/at/w/ws_1/settings"}`)
	store.active_session_id = strings.clone("ses_active")
	ui.close_settings(&sh, &store)
	testing.expect_value(t, store.route, "/at/w/ses_active?app=pi.coding.app")

	_ = proto.parse_page_message(&store, `{"type":"route","entry":"/at/w/ws_1/settings"}`)
	delete(store.active_session_id)
	store.active_session_id = ""
	ui.close_settings(&sh, &store)
	testing.expect_value(t, store.route, "/?app=pi.home.app")
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Home_Launcher)

	// open_in_classic sends navigate first, then toggle
	ui.shell_effects_clear(&sh.effects)
	ui.open_in_classic(&sh, &store, "/-/~inbox/req_7?app=pi.coding.app")
	testing.expect_value(t, len(sh.effects.page_messages), 2)
	testing.expect(t, strings.contains(sh.effects.page_messages[0], `"type":"navigate"`), "open_in_classic must send navigate first")
	testing.expect_value(t, sh.effects.page_messages[1], `{"type":"toggle"}`)
}

// ============================================================================
// 15. S1-A5 & A6: Delayed Decline State Machine, Unified Wakeup, Zero-Idle & No Approve A11y
// ============================================================================

@(test)
test_delayed_decline_full_lifecycle_and_no_approve_a11y :: proc(t: ^testing.T) {
	setup_inbox_view :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View) {
		cb := make_mock_callbacks(mock)
		eng := pi_odin_engine_create(&cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := pi_odin_view_create(eng, &desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":0},{"id":"req_2","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.elevation","title":"E2","createdAt":0}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
		route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route))
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view
	}

	count_reject_calls :: proc(sends: []string, item_id: string = "") -> int {
		n := 0
		for msg in sends {
			if strings.contains(msg, `"method":"inbox.respond"`) && strings.contains(msg, `"decision":"reject"`) {
				if len(item_id) == 0 || strings.contains(msg, item_id) {
					n += 1
				}
			}
		}
		return n
	}

	clear_mock_msgs :: proc(m: ^Mock_Host_State) {
		for s in m.page_sends do delete(s)
		clear(&m.page_sends)
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}

	// Case 1: Fires once at 5s deadline, zero idle frames during wait, zero idle after completion, AND no approve node in a11y tree.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		// A6: Verify no a11y node in Inbox can trigger approve (no NODE_INBOX_APPROVE_BASE range 2000..2999).
		needed := pi_odin_view_a11y_snapshot(view, nil, 0)
		buf := make([]u8, int(needed))
		defer delete(buf)
		_ = pi_odin_view_a11y_snapshot(view, raw_data(buf), needed)
		parsed, err := json.parse(buf)
		testing.expect_value(t, err, json.Error.None)
		defer json.destroy_value(parsed)
		if root, ok := parsed.(json.Object); ok {
			if nodes_v, has_n := root["nodes"]; has_n {
				if arr, is_arr := nodes_v.(json.Array); is_arr {
					for nv in arr {
						if no, is_o := nv.(json.Object); is_o {
							if id_v, has_id := no["id"]; has_id {
								if id_n, is_i := id_v.(json.Integer); is_i {
									testing.expect(t, id_n < 2000 || id_n >= 3000, "a11y tree must not contain any approve node IDs (2000..2999)")
								}
							}
						}
					}
				}
			}
		}

		// Calling legacy approve node id (2000) via a11y action must do NOTHING!
		clear_mock_msgs(&mock)
		pi_odin_view_a11y_action(view, 2000, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, len(mock.transport_sends), 0)

		// Trigger decline via a11y after long idle pause (last_now_s = 1.0, trigger at 61.0 -> full 5.0s until 66.0!)
		clear_mock_msgs(&mock)
		pi_odin_view_a11y_action(view, a11y.NODE_INBOX_REJECT_BASE + 0, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Pending)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// First frame at 61.0s arms deadline = 66.0s and emits wakeup(5000ms)
		_ = pi_odin_view_frame(view, 61.0)
		testing.expect(t, math.abs(view.shell.decline.deadline_s - 66.0) < 0.001, "a11y decline after idle must arm full 5s from first frame")
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// After toast 150ms reveal completes (61.25s), waiting period MUST NOT keep requesting frames!
		_ = pi_odin_view_frame(view, 61.25)
		testing.expect(t, !pi_odin_view_frame(view, 61.30), "waiting during 5s decline must return false (zero idle frames)")
		testing.expect(t, !pi_odin_view_frame(view, 65.90), "still before deadline: must not fire early or spin frames")
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// At deadline (66.0s): fires EXACTLY ONCE!
		_ = pi_odin_view_frame(view, 66.0)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)

		// Extra frames do not resend
		_ = pi_odin_view_frame(view, 66.2)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)

		// Result arrives -> transitions to Declined toast, then settles to zero idle frames
		cid := view.shell.decline.call_id
		res_frame := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"ok":true}}`})
		defer delete(res_frame)
		pi_odin_view_transport_recv(view, raw_data(res_frame), c.size_t(len(res_frame)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.None)
		testing.expect_value(t, view.shell.toast_msg, "Declined")
		_ = pi_odin_view_frame(view, 66.3)
		_ = pi_odin_view_frame(view, 66.5)
		testing.expect(t, !pi_odin_view_frame(view, 66.6), "after decline result toast reveal, view must return to zero idle frames")

		// Error result on req_2 -> shows inbox.decline_failed with server reason & restores item
		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_2")
		_ = pi_odin_view_frame(view, 70.0)
		_ = pi_odin_view_frame(view, 75.0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_2"), ui.Inbox_Decline_State.Sending)
		err_cid := view.shell.decline.call_id
		err_frame := strings.concatenate({`{"kind":"error","callId":"`, err_cid, `","code":"forbidden","message":"policy denied"}`})
		defer delete(err_frame)
		pi_odin_view_transport_recv(view, raw_data(err_frame), c.size_t(len(err_frame)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_2"), ui.Inbox_Decline_State.None)
		testing.expect(t, strings.contains(view.shell.toast_msg, "Could not decline that request."), "error toast must use inbox.decline_failed")
		testing.expect(t, strings.contains(view.shell.toast_msg, "policy denied"), "error toast must include server reason")
	}

	// Case 2: Undo cancels without sending
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		view_undo_inbox_decline(view)
		_ = pi_odin_view_frame(view, 8.0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.None)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)
	}

	// Case 3: Menu 200ms wakeup overrides host timer, then after menu fires, remaining decline wakeup is re-emitted!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 10.0) // deadline = 15.0, emits wakeup(5000ms)

		// Open menu and trigger 200ms safe triangle at t = 10.5 -> emits wakeup(200ms)
		rclick := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 200, y = 100, timestamp_sec = 10.5}
		_ = pi_odin_view_pointer(view, &rclick)
		mv_theme := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 240, y = 100 + 5 + 24 * 2 + 9 + 12, timestamp_sec = 10.55}
		_ = pi_odin_view_pointer(view, &mv_theme)
		clear_mock_msgs(&mock)
		mv_diag := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 320, y = 100 + 5 + 24 * 3 + 9 + 12, timestamp_sec = 10.60}
		_ = pi_odin_view_pointer(view, &mv_diag)
		saw_short := false
		for m in mock.page_sends {
			if strings.contains(m, `"type":"wakeup"`) && strings.contains(m, `"delayMs":200`) do saw_short = true
		}
		testing.expect(t, saw_short, "menu safe triangle must schedule 200ms wakeup")

		// Menu wakeup fires at 10.85 -> menu switches sibling, and remaining ~4150ms decline wakeup MUST be re-emitted!
		clear_mock_msgs(&mock)
		_ = pi_odin_view_frame(view, 10.85)
		saw_remaining := false
		for m in mock.page_sends {
			if strings.contains(m, `"type":"wakeup"`) && !strings.contains(m, `"delayMs":200`) {
				saw_remaining = true
			}
		}
		testing.expect(t, saw_remaining, "after menu 200ms wakeup completes, remaining decline wakeup must be rescheduled")
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// Decline still fires on time at 15.0!
		_ = pi_odin_view_frame(view, 15.0)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)
	}

	// Case 4: Switching to Classic mode (`view_set_active(false)`) flushes pending decline immediately!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		pi_odin_view_set_active(view, false)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)
	}

	// Case 5: Disconnected -> marks Not_Sent, does NOT send on reconnect, succeeds on manual Retry!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)

		// Transport drops before 5s expiry
		pi_odin_view_transport_closed(view, 1006)
		_ = pi_odin_view_frame(view, 7.5)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Not_Sent)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// Reconnect & hello -> MUST NOT auto-resend!
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		_ = pi_odin_view_frame(view, 8.0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Not_Sent)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// Manual Retry sends immediately
		view_retry_inbox_decline(view)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)
	}

	// Case 6: Declining a second item flushes the first immediately; repeating same item is ignored.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		// Repeat click on req_1 -> ignored
		view_start_inbox_decline(view, "req_1")
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)

		// Decline req_2 -> flushes req_1 immediately and arms req_2
		view_start_inbox_decline(view, "req_2")
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_1"), 1)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_2"), 0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_2"), ui.Inbox_Decline_State.Pending)

		_ = pi_odin_view_frame(view, 3.0)
		_ = pi_odin_view_frame(view, 8.0)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:], "req_2"), 1)
	}

	// Case 7: Request disappears from waiting list mid-countdown -> cancels without sending.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup_inbox_view(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		clear_mock_msgs(&mock)
		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)

		rm := `{"kind":"ops","subId":"s2","ops":[{"op":"remove_inbox","id":"req_1"}]}`
		pi_odin_view_transport_recv(view, raw_data(rm), c.size_t(len(rm)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.None)

		_ = pi_odin_view_frame(view, 8.0)
		testing.expect_value(t, count_reject_calls(mock.transport_sends[:]), 0)
	}
}

// ============================================================================
// 16. S1-B5: Cross-End Shared Stream Fixtures (`plugin/test/fixtures/*.json`)
// ============================================================================

SHARED_FIXTURE_SESSIONS_LIST :: #load("../../plugin/test/fixtures/sessions.list.json")
SHARED_FIXTURE_INBOX_LIST :: #load("../../plugin/test/fixtures/inbox.list.json")
SHARED_FIXTURE_TRANSCRIPT_ENTRIES :: #load("../../plugin/test/fixtures/transcript.entries.json")

@(test)
test_shared_plugin_fixtures :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. sessions.list: project + session with project + ungrouped session + archived session
	ev_s := proto.parse_stream_frame(&store, SHARED_FIXTURE_SESSIONS_LIST, true)
	testing.expect_value(t, ev_s.kind, proto.Stream_Event_Kind.Sessions_Updated)
	testing.expect_value(t, len(store.projects), 1)
	testing.expect_value(t, store.projects[0].id, "proj_alpha")
	testing.expect_value(t, store.projects[0].name, "Alpha Service")

	testing.expect_value(t, len(store.sessions), 3)
	testing.expect_value(t, store.sessions[0].id, "ses_alpha_1")
	testing.expect_value(t, store.sessions[0].project_id, "proj_alpha")
	testing.expect_value(t, store.sessions[0].project_name, "Alpha Service")
	testing.expect_value(t, store.sessions[0].pinned, true)
	testing.expect_value(t, store.sessions[0].run, proto.Run_State.Busy)
	testing.expect_value(t, store.sessions[0].unread, true)
	testing.expect_value(t, store.sessions[0].updated_at_ms, i64(1766563200000))

	testing.expect_value(t, store.sessions[1].id, "ses_ungrouped")
	testing.expect_value(t, store.sessions[1].project_id, "")
	testing.expect_value(t, store.sessions[1].archived, false)
	testing.expect_value(t, store.sessions[1].run, proto.Run_State.Idle)
	testing.expect_value(t, store.sessions[1].updated_at_ms, i64(1766560000000))

	testing.expect_value(t, store.sessions[2].id, "ses_archived_1")
	testing.expect_value(t, store.sessions[2].archived, true)
	testing.expect_value(t, store.sessions[2].updated_at_ms, i64(1766470000000))

	// 2. inbox.list: waiting question + elevation, history approved + rejected
	ev_i := proto.parse_stream_frame(&store, SHARED_FIXTURE_INBOX_LIST, true)
	testing.expect_value(t, ev_i.kind, proto.Stream_Event_Kind.Inbox_Updated)
	testing.expect_value(t, store.inbox_unread_count, 2)
	testing.expect_value(t, len(store.inbox_waiting), 2)
	testing.expect_value(t, store.inbox_waiting[0].id, "req_question_1")
	testing.expect_value(t, store.inbox_waiting[0].kind, "pi.things.question")
	testing.expect_value(t, store.inbox_waiting[0].created_at_ms, i64(1766563500000))
	testing.expect_value(t, store.inbox_waiting[1].id, "req_elevation_1")
	testing.expect_value(t, store.inbox_waiting[1].kind, "pi.things.elevation")
	testing.expect_value(t, store.inbox_waiting[1].created_at_ms, i64(1766563600000))

	testing.expect_value(t, len(store.inbox_history), 2)
	testing.expect_value(t, store.inbox_history[0].id, "req_hist_approved")
	testing.expect_value(t, store.inbox_history[0].decision, "approved")
	testing.expect_value(t, store.inbox_history[0].resolved_at_ms, i64(1766559000000))
	testing.expect_value(t, store.inbox_history[1].id, "req_hist_rejected")
	testing.expect_value(t, store.inbox_history[1].decision, "rejected")
	testing.expect_value(t, store.inbox_history[1].resolved_at_ms, i64(1766558000000))

	// 3. transcript.entries: user + assistant (with thinking) + tool
	ev_t := proto.parse_stream_frame(&store, SHARED_FIXTURE_TRANSCRIPT_ENTRIES, true)
	testing.expect_value(t, ev_t.kind, proto.Stream_Event_Kind.Transcript_Updated)
	testing.expect_value(t, store.transcript_session, "ses_alpha_1")
	testing.expect_value(t, store.transcript_conv, "1")
	testing.expect_value(t, store.transcript_run, proto.Run_State.Idle)
	testing.expect_value(t, len(store.transcript_entries), 3)

	testing.expect_value(t, store.transcript_entries[0].role, "user")
	testing.expect_value(t, store.transcript_entries[0].created_at_ms, i64(1766563100000))

	testing.expect_value(t, store.transcript_entries[1].role, "assistant")
	testing.expect(t, len(store.transcript_entries[1].thinking) > 0, "assistant fixture entry must include thinking")
	testing.expect_value(t, store.transcript_entries[1].created_at_ms, i64(1766563150000))

	testing.expect_value(t, store.transcript_entries[2].role, "tool")
	testing.expect_value(t, store.transcript_entries[2].tool_name, "run_tests")
	testing.expect_value(t, store.transcript_entries[2].tool_status, "done")
	testing.expect_value(t, store.transcript_entries[2].created_at_ms, i64(1766563150000))
}

// ============================================================================
// 17. S1-B7: Delayed Decline Timing, Early Wakeup Reschedule & Reactivation
// ============================================================================

@(test)
test_b7_decline_timing_early_wakeup_and_reactivation :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := pi_odin_engine_create(&cb)
	defer pi_odin_engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	view := pi_odin_view_create(eng, &desc)
	defer pi_odin_view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":1766563500000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
	route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route))
	_ = pi_odin_view_frame(view, 1.0)

	clear_msgs :: proc(m: ^Mock_Host_State) {
		for s in m.page_sends do delete(s)
		clear(&m.page_sends)
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}
	count_wakeups :: proc(msgs: []string) -> int {
		n := 0
		for m in msgs {
			if strings.contains(m, `"type":"wakeup"`) do n += 1
		}
		return n
	}
	count_rejects :: proc(msgs: []string) -> int {
		n := 0
		for m in msgs {
			if strings.contains(m, `"method":"inbox.respond"`) && strings.contains(m, `"decision":"reject"`) do n += 1
		}
		return n
	}

	// 1. Trigger decline via a11y, then before the first real frame fire resize, areas, host, and language switch.
	clear_msgs(&mock)
	pi_odin_view_a11y_action(view, a11y.NODE_INBOX_REJECT_BASE + 0, c.int32_t(a11y.Action_Kind.Press))
	pi_odin_view_resize(view, 1300, 820, 1.0)
	areas := `{"type":"areas","insets":[38,0,0,0],"titlebar":[0,0,1300,38],"dpr":1}`
	pi_odin_view_page_message(view, string_to_str(areas))
	host := `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`
	pi_odin_view_page_message(view, string_to_str(host))
	view_set_language_pref(view, .En)

	// Stale-clock relayouts must NOT have armed the deadline or emitted a wakeup or sent the decline.
	testing.expect_value(t, view.shell.decline.state, ui.Inbox_Decline_State.Pending)
	testing.expect(t, view.shell.decline.needs_arm, "stale relayouts must not arm decline deadline")
	testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 0)

	// First real frame at t=61.0 arms full 5.0s deadline (66.0) and emits one 5000ms wakeup.
	_ = pi_odin_view_frame(view, 61.0)
	testing.expect(t, math.abs(view.shell.decline.deadline_s - 66.0) < 0.001, "must keep full 5s after stale relayouts")
	testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 1)

	// Subsequent animation frames must NOT spam wakeup.
	clear_msgs(&mock)
	_ = pi_odin_view_frame(view, 61.05)
	_ = pi_odin_view_frame(view, 61.10)
	_ = pi_odin_view_frame(view, 61.25)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 0)
	testing.expect(t, !pi_odin_view_frame(view, 61.25), "must return false once toast reveal settles")

	// 2. Wakeup fires 2ms early (65.998): returns false without sending, but reschedules remaining 2ms wakeup.
	clear_msgs(&mock)
	frames_before := view.frames_rendered
	more := pi_odin_view_frame(view, 65.998)
	testing.expect(t, !more, "early wakeup must return false")
	testing.expect_value(t, view.frames_rendered, frames_before)
	testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 1)
	saw_2ms := false
	for m in mock.page_sends {
		if strings.contains(m, `"delayMs":2`) do saw_2ms = true
	}
	testing.expect(t, saw_2ms, "early wakeup 2ms before deadline must reschedule delayMs=2")

	// 3. Real deadline arrives (66.000): dispatches decline exactly once.
	clear_msgs(&mock)
	_ = pi_odin_view_frame(view, 66.0)
	testing.expect_value(t, count_rejects(mock.transport_sends[:]), 1)
	_ = pi_odin_view_frame(view, 66.2)
	testing.expect_value(t, count_rejects(mock.transport_sends[:]), 1)

	// Complete decline with result -> "Declined" toast active (2.6s duration).
	cid := view.shell.decline.call_id
	res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"ok":true}}`})
	defer delete(res)
	pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)
	clear_msgs(&mock)
	_ = pi_odin_view_frame(view, 70.0) // arms toast expiry at 72.6, emits wakeup(2600)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 1)

	// 4. Deactivate and reactivate view: cleared wakeup record must re-emit remaining wakeup on next frame.
	pi_odin_view_set_active(view, false)
	clear_msgs(&mock)
	pi_odin_view_set_active(view, true)
	_ = pi_odin_view_frame(view, 71.0)
	testing.expect_value(t, count_wakeups(mock.page_sends[:]), 1)
	saw_1600 := false
	for m in mock.page_sends {
		if strings.contains(m, `"delayMs":1600`) do saw_1600 = true
	}
	testing.expect(t, saw_1600, "reactivation must reschedule remaining wakeup (1600ms)")

	// Toast expires cleanly at 72.6 and settles to zero idle frames.
	_ = pi_odin_view_frame(view, 72.6)
	testing.expect(t, !pi_odin_view_frame(view, 72.7), "view must settle to zero idle frames")
}

// ============================================================================
// 18. S1-B6: Disconnect After Decline Sent -> Reconcile on First inbox.list Snap
// ============================================================================

@(test)
test_b6_disconnect_while_sending_decline :: proc(t: ^testing.T) {
	setup :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View) {
		cb := make_mock_callbacks(mock)
		eng := pi_odin_engine_create(&cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := pi_odin_view_create(eng, &desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":1766563500000}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
		route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route))
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view
	}

	count_rejects :: proc(msgs: []string) -> int {
		n := 0
		for m in msgs {
			if strings.contains(m, `"method":"inbox.respond"`) && strings.contains(m, `"decision":"reject"`) do n += 1
		}
		return n
	}

	// Case A: Reconnect snapshot still contains req_1 -> transitions to Not_Sent, never auto-resends, manual retry works.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		_ = pi_odin_view_frame(view, 7.0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)
		testing.expect(t, len(view.store.pending_calls) > 0, "in-flight decline must be tracked in pending_calls")

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		// Disconnect while Sending: pending_calls cleared, state stays Sending (server outcome unknown).
		pi_odin_view_transport_closed(view, 1006)
		testing.expect_value(t, len(view.store.pending_calls), 0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)
		testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)

		// Reconnect & hello: still Sending, still zero auto-resends.
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)
		testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)

		// First inbox.list snapshot still has req_1 -> Not_Sent, zero auto-resends, Retry succeeds.
		snap_still := `{"kind":"snap","subId":"s4","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":1766563500000}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_still), c.size_t(len(snap_still)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Not_Sent)
		testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)

		// Manual retry sends once.
		view_retry_inbox_decline(view)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)
		testing.expect_value(t, count_rejects(mock.transport_sends[:]), 1)

		// Complete retry and settle to zero idle frames.
		cid := view.shell.decline.call_id
		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"ok":true}}`})
		defer delete(res)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)
		_ = pi_odin_view_frame(view, 8.0)
		_ = pi_odin_view_frame(view, 10.7)
		testing.expect(t, !pi_odin_view_frame(view, 10.8), "must return to zero idle frames")
	}

	// Case B: Reconnect snapshot no longer contains req_1 -> clears Sending cleanly without resending.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		_ = pi_odin_view_frame(view, 7.0)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Sending)

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		pi_odin_view_transport_closed(view, 1006)
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)

		snap_gone := `{"kind":"snap","subId":"s4","topic":"inbox.list","data":{"unreadCount":0,"waiting":[]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_gone), c.size_t(len(snap_gone)), true)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.None)
		testing.expect_value(t, count_rejects(mock.transport_sends[:]), 0)

		_ = pi_odin_view_frame(view, 8.0)
		testing.expect(t, !pi_odin_view_frame(view, 8.1), "must return to zero idle frames after clearing state")
	}
}

// ============================================================================
// 19. S1-B8: Toast Timing, Approve vs Reject Error Copy, Queued Failures & Not_Sent Auto-Dismiss
// ============================================================================

@(test)
test_b8_toasts_error_timing_decision_queue_and_not_sent :: proc(t: ^testing.T) {
	setup :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View) {
		cb := make_mock_callbacks(mock)
		eng := engine_create(cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":1766563500000},{"id":"req_2","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.elevation","title":"E2","createdAt":1766563600000}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
		route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route))
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view
	}

	drawn_text_contains :: proc(v: ^View, needle: string) -> bool {
		for cmd in v.shell.draw_list.cmds {
			if cmd.kind != .Text do continue
			if strings.contains(ui.draw_list_text_slice(&v.shell.draw_list, cmd.text), needle) {
				return true
			}
		}
		return false
	}

	// 1. Generic error arriving 3s after last frame (1.0 -> 4.0) must be visible on first display and last 2.6s.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		// Record a generic pending call, then receive error before frame at t=4.0 (3s after last_now_s=1.0).
		msg := proto.build_call_sessions_pin(&view.store, "ses_1", true)
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)
		delete(msg)

		err_f := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"forbidden","message":"pin denied"}`})
		defer delete(err_f)
		pi_odin_view_transport_recv(view, raw_data(err_f), c.size_t(len(err_f)), true)

		_ = pi_odin_view_frame(view, 4.0)  // arms toast_start_s = 4.0
		_ = pi_odin_view_frame(view, 4.16) // reveal completes -> visible
		testing.expect(t, drawn_text_contains(view, "Operation failed: pin denied"), "error arriving 3s after last frame must be visible")
		_ = pi_odin_view_frame(view, 6.0)
		testing.expect(t, drawn_text_contains(view, "Operation failed: pin denied"), "toast must remain visible for 2.6s from first display")
		_ = pi_odin_view_frame(view, 6.7)
		testing.expect(t, !drawn_text_contains(view, "Operation failed: pin denied"), "toast must expire after 2.6s")
		testing.expect(t, !pi_odin_view_frame(view, 6.8), "must settle to zero idle frames")
	}

	// 2. Approve error vs reject error copy must differ.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		approve_call := proto.build_call_inbox_respond(&view.store, "req_1", "approve", "Yes")
		approve_cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(approve_cid)
		delete(approve_call)
		err_a := strings.concatenate({`{"kind":"error","callId":"`, approve_cid, `","code":"unavailable","message":"use classic"}`})
		defer delete(err_a)
		pi_odin_view_transport_recv(view, raw_data(err_a), c.size_t(len(err_a)), true)
		_ = pi_odin_view_frame(view, 10.0)
		_ = pi_odin_view_frame(view, 10.16)
		testing.expect(t, drawn_text_contains(view, "Operation failed: use classic"), "approve failure must use status.operation_failed")
		testing.expect(t, !drawn_text_contains(view, "Could not decline"), "approve failure must NOT say decline failed")

		reject_call := proto.build_call_inbox_respond(&view.store, "req_2", "reject")
		reject_cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(reject_cid)
		delete(reject_call)
		err_r := strings.concatenate({`{"kind":"error","callId":"`, reject_cid, `","code":"forbidden","message":"locked"}`})
		defer delete(err_r)
		pi_odin_view_transport_recv(view, raw_data(err_r), c.size_t(len(err_r)), true)
		_ = pi_odin_view_frame(view, 10.3)
		_ = pi_odin_view_frame(view, 10.46)
		testing.expect(t, drawn_text_contains(view, "Could not decline that request. locked"), "reject failure must use inbox.decline_failed")
		_ = pi_odin_view_frame(view, 13.0)
		testing.expect(t, !pi_odin_view_frame(view, 13.1), "must settle to zero idle frames")
	}

	// 3. Consecutive declines: first fails while second is pending -> Undo stays visible, then first's error is shown.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)

		// Declining req_2 flushes req_1 immediately and arms req_2 pending.
		view_start_inbox_decline(view, "req_2")
		req1_cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(req1_cid)
		_ = pi_odin_view_frame(view, 2.5)

		// req_1 fails while req_2 is still in its 5s undo window.
		err_1 := strings.concatenate({`{"kind":"error","callId":"`, req1_cid, `","code":"forbidden","message":"already closed"}`})
		defer delete(err_1)
		pi_odin_view_transport_recv(view, raw_data(err_1), c.size_t(len(err_1)), true)

		// Undo button for req_2 must NOT be displaced.
		_ = pi_odin_view_frame(view, 3.0)
		testing.expect(t, drawn_text_contains(view, "Undo"), "req_2 pending Undo button must remain visible")

		// Even if req_2 completes normally, req_1's failure reason must be shown to the user!
		_ = pi_odin_view_frame(view, 7.6) // req_2 flushes -> Sending
		req2_cid := strings.clone(view.shell.decline.call_id)
		defer delete(req2_cid)
		res_2 := strings.concatenate({`{"kind":"result","callId":"`, req2_cid, `","data":{"ok":true}}`})
		defer delete(res_2)
		pi_odin_view_transport_recv(view, raw_data(res_2), c.size_t(len(res_2)), true)

		_ = pi_odin_view_frame(view, 8.0)
		_ = pi_odin_view_frame(view, 8.16)
		testing.expect(t, drawn_text_contains(view, "Could not decline that request. already closed"), "first decline failure must be displayed after second decline completes")
		_ = pi_odin_view_frame(view, 10.7) // first error finishes -> "Declined" shows
		_ = pi_odin_view_frame(view, 10.86)
		testing.expect(t, drawn_text_contains(view, "Declined"), "second decline result toast shows after queued error")
		_ = pi_odin_view_frame(view, 13.5) // all toasts finish
		testing.expect(t, !pi_odin_view_frame(view, 13.6), "must settle to zero idle frames")
	}

	// 4. Not_Sent toast auto-dismisses so subsequent toasts can show, state stays Not_Sent, and Decline can be clicked again.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		pi_odin_view_transport_closed(view, 1006)
		_ = pi_odin_view_frame(view, 7.0) // expires while offline -> Not_Sent
		_ = pi_odin_view_frame(view, 7.16)
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Not_Sent)
		testing.expect(t, drawn_text_contains(view, "Retry"), "Not_Sent toast should initially show Retry")

		// After Not_Sent toast auto-dismisses (~5s), toast hides, state remains Not_Sent, and subsequent toast is visible!
		_ = pi_odin_view_frame(view, 12.1)
		testing.expect(t, !drawn_text_contains(view, "Retry"), "Not_Sent toast must auto-dismiss")
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Not_Sent)

		ui.shell_show_toast(&view.shell, "Subsequent notice", 0)
		_ = pi_odin_view_frame(view, 12.2)
		_ = pi_odin_view_frame(view, 12.36)
		testing.expect(t, drawn_text_contains(view, "Subsequent notice"), "subsequent toast must display after Not_Sent dismisses")

		// Same request can still be declined again after Not_Sent toast dismissed.
		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		view_start_inbox_decline(view, "req_1")
		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.Pending)

		view_undo_inbox_decline(view)
		_ = pi_odin_view_frame(view, 15.0)
		testing.expect(t, !pi_odin_view_frame(view, 15.1), "must settle to zero idle frames")
	}
}

// ============================================================================
// 20. S1-B9: Composer Offline Guard & Draft Recovery on Error / Disconnect
// ============================================================================

@(test)
test_b9_composer_offline_and_failure_draft_recovery :: proc(t: ^testing.T) {
	setup :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View) {
		cb := make_mock_callbacks(mock)
		eng := engine_create(cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view
	}

	clear_sends :: proc(m: ^Mock_Host_State) {
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}

	// 1. Offline (!connected and connected-before-hello): keeps composer text, sends 0 requests, shows Not connected.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		view.store.route_kind = .Start_Project
		clear_sends(&mock)
		view_insert_text(view, "Draft before connect")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "Draft before connect")
		testing.expect_value(t, len(mock.transport_sends), 0)
		testing.expect_value(t, view.shell.toast_msg, "Not connected")

		// Transport open but hello not yet received -> still treated as disconnected.
		pi_odin_view_transport_open(view)
		clear_sends(&mock)
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "Draft before connect")
		testing.expect_value(t, len(mock.transport_sends), 0)
		testing.expect_value(t, view.shell.toast_msg, "Not connected")

		_ = pi_odin_view_frame(view, 2.0)
		_ = pi_odin_view_frame(view, 4.7)
		testing.expect(t, !pi_odin_view_frame(view, 4.8), "must settle to zero idle frames")
	}

	// 2. Online transcript.send error restores draft when empty, never overwrites new input; result clears draft.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		view.store.route_kind = .Coding_Session
		view.store.active_session_id = strings.clone("ses_1")

		// Send -> error while composer empty -> draft restored.
		clear_sends(&mock)
		view_insert_text(view, "Explain module")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, len(mock.transport_sends), 1)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")

		cid1 := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid1)
		err1 := strings.concatenate({`{"kind":"error","callId":"`, cid1, `","code":"forbidden","message":"read only"}`})
		defer delete(err1)
		pi_odin_view_transport_recv(view, raw_data(err1), c.size_t(len(err1)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "Explain module")

		// Send again, then user types new text before error arrives -> must NOT overwrite new text!
		clear_sends(&mock)
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid2 := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid2)
		view_insert_text(view, "New draft")
		err2 := strings.concatenate({`{"kind":"error","callId":"`, cid2, `","code":"internal","message":"failed"}`})
		defer delete(err2)
		pi_odin_view_transport_recv(view, raw_data(err2), c.size_t(len(err2)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "New draft")

		// Send -> result succeeds -> subsequent disconnect must NOT restore already-sent text.
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid3 := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid3)
		res3 := strings.concatenate({`{"kind":"result","callId":"`, cid3, `","data":{"ok":true}}`})
		defer delete(res3)
		pi_odin_view_transport_recv(view, raw_data(res3), c.size_t(len(res3)), true)
		pi_odin_view_transport_closed(view, 1006)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")

		_ = pi_odin_view_frame(view, 3.0)
		_ = pi_odin_view_frame(view, 5.7)
		testing.expect(t, !pi_odin_view_frame(view, 5.8), "must settle to zero idle frames")
	}

	// 3. Disconnect mid-flight during sessions.create restores draft when empty and NEVER auto-resends on reconnect.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer pi_odin_engine_destroy(eng)
		defer pi_odin_view_destroy(view)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		view.store.route_kind = .Start_Project

		clear_sends(&mock)
		view_insert_text(view, "Start new task")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, len(mock.transport_sends), 1)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")

		clear_sends(&mock)
		pi_odin_view_transport_closed(view, 1006)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "Start new task")

		// Reconnect must NOT auto-resend sessions.create.
		pi_odin_view_transport_open(view)
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		for m in mock.transport_sends {
			testing.expect(t, !strings.contains(m, `"method":"sessions.create"`), "reconnect must not auto-resend sessions.create")
		}

		_ = pi_odin_view_frame(view, 4.0)
		_ = pi_odin_view_frame(view, 6.7)
		testing.expect(t, !pi_odin_view_frame(view, 6.8), "must settle to zero idle frames")
	}
}

// ============================================================================
// 21. S1-B10 & B11: Unknown Workspace Display, Pre-Hello Routing, Target Dedup & Hidden Things
// ============================================================================

@(test)
test_b10_unknown_project_display_matches_request :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1280, 800, 1.0)
	defer ui.shell_destroy(&sh)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	store.connected = true
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)hello, true)
	snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_known","name":"Alpha"}],"rows":[]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)snap, true)

	testing.expect_value(t, ui.find_project_name(&store, ""), "")
	testing.expect_value(t, ui.find_project_name(&store, "proj_known"), "Alpha")
	testing.expect_value(t, ui.find_project_name(&store, "ws_unknown_42"), "ws_unknown_42")

	ui.navigate_to_route(&sh, &store, proto.route_new_session(store.root_workspace, "ws_unknown_42"))
	pid := ui.current_start_project_id(&store)
	testing.expect_value(t, pid, "ws_unknown_42")
	testing.expect_value(t, ui.find_project_name(&store, pid), "ws_unknown_42")

	ui.shell_effects_clear(&sh.effects)
	ui.shell_insert_text(&sh, &store, "Task in unknown project")
	ui.submit_composer(&sh, &store, 2.0)
	testing.expect_value(t, len(sh.effects.transport_messages), 1)
	testing.expect(t, strings.contains(sh.effects.transport_messages[0], `"projectId":"ws_unknown_42"`), "request projectId must match displayed workspace id")
}

@(test)
test_b11_routing_pre_hello_dedup_and_things_hidden :: proc(t: ^testing.T) {
	// 1. Before hello (root_workspace unknown): no "root" fallback, no navigation, route_kind unchanged.
	{
		sh: ui.Shell
		ui.shell_init(&sh, 1280, 800, 1.0)
		defer ui.shell_destroy(&sh)

		store: proto.Stream_Store
		proto.store_init(&store)
		defer proto.store_destroy(&store)

		testing.expect_value(t, proto.route_new_session("", ""), "")
		testing.expect_value(t, proto.route_new_session("", "proj_1"), "")
		testing.expect_value(t, proto.route_settings(""), "")

		store.route_kind = .Home_Launcher
		ui.shell_effects_clear(&sh.effects)
		ui.navigate_to_route(&sh, &store, proto.route_new_session(store.root_workspace, ""))
		ui.navigate_to_settings(&sh, &store, 1.0)
		testing.expect_value(t, len(sh.effects.page_messages), 0)
		testing.expect_value(t, store.route_kind, proto.Route_Kind.Home_Launcher)
	}

	// 2. Semantic route target matching (no substring collision), expanded-URL dedup, and ~entry distinction.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)

		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_1","title":"One","projectId":"proj_1","run":"idle","updatedAt":1766563200000,"mainConversation":"1"},{"id":"ses_10","title":"Ten","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)

		// Prefix collision: /w/ws_root/proj_1/ses_10 must match ses_10, NOT ses_1!
		route_10 := `{"type":"route","entry":"/w/ws_root/proj_1/ses_10?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_10))
		testing.expect_value(t, proto.match_session_from_route(&view.store), "ses_10")
		testing.expect_value(t, view.store.active_session_id, "ses_10")

		// Settings/Inbox routes containing session id must NOT falsely match a Coding session.
		route_set := `{"type":"route","entry":"/w/ws_root/proj_1/ses_1/settings"}`
		pi_odin_view_page_message(view, string_to_str(route_set))
		testing.expect_value(t, proto.match_session_from_route(&view.store), "")

		// Classic expands /at/w/ses_1 to /w/ws_root/proj_1/ses_1?app=pi.coding.app; clicking ses_1 again must NOT navigate or resubscribe!
		route_1 := `{"type":"route","entry":"/w/ws_root/proj_1/ses_1?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_1))
		testing.expect_value(t, view.store.active_session_id, "ses_1")

		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		pi_odin_view_a11y_action(view, a11y.NODE_SESSION_BASE + 0, c.int32_t(a11y.Action_Kind.Press))
		testing.expect_value(t, len(mock.page_sends), 0)
		testing.expect_value(t, len(mock.transport_sends), 0)

		// Navigating from session home to ~entry on the same session MUST NOT be deduplicated!
		ui.navigate_to_route(&view.shell, &view.store, proto.route_session_entry("ses_1", "1", 4))
		testing.expect_value(t, len(view.shell.effects.page_messages), 1)
		ui.shell_effects_clear(&view.shell.effects)

		// Navigating back from ~entry to session home MUST NOT be deduplicated!
		ui.navigate_to_route(&view.shell, &view.store, proto.route_session("ses_1"))
		testing.expect_value(t, len(view.shell.effects.page_messages), 1)
		ui.shell_effects_clear(&view.shell.effects)

		// Deduplication for expanded ~new/<ws> and /settings routes.
		_ = proto.parse_page_message(&view.store, `{"type":"route","entry":"/w/ws_root/-/~new/proj_1?app=pi.coding.app"}`)
		ui.navigate_to_route(&view.shell, &view.store, proto.route_new_session("ws_root", "proj_1"))
		testing.expect_value(t, len(view.shell.effects.page_messages), 0)
		ui.navigate_to_route(&view.shell, &view.store, proto.route_new_session("ws_root", "ws_root"))
		testing.expect_value(t, len(view.shell.effects.page_messages), 1)
		ui.shell_effects_clear(&view.shell.effects)

		_ = proto.parse_page_message(&view.store, `{"type":"route","entry":"/w/ws_root/proj_1/settings"}`)
		ui.navigate_to_route(&view.shell, &view.store, proto.route_settings("proj_1"))
		testing.expect_value(t, len(view.shell.effects.page_messages), 0)
		ui.navigate_to_route(&view.shell, &view.store, proto.route_settings("ws_root"))
		testing.expect_value(t, len(view.shell.effects.page_messages), 1)
		ui.shell_effects_clear(&view.shell.effects)

		// 3. Sidebar Things button must be hidden until real data is wired.
		_ = proto.parse_page_message(&view.store, `{"type":"route","entry":"/w/ws_root/proj_1/ses_1?app=pi.coding.app"}`)
		view.shell.rail_collapsed = false
		_ = pi_odin_view_frame(view, 2.0)
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched != view.shell.ui.frame_index do continue
			testing.expect(t, b.aria.label != "Toggle things", "sidebar Things button must be hidden")
		}
		testing.expect(t, !pi_odin_view_frame(view, 2.1), "must settle to zero idle frames")
	}
}
