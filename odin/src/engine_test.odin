package pi_odin

import "base:runtime"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:log"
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
	allow_invalid_json:  bool,
}

mock_host_destroy :: proc(m: ^Mock_Host_State) {
	if !m.allow_invalid_json {
		for s in m.logs {
			if strings.has_prefix(s, "Invalid JSON in ") {
				log.errorf("unexpected invalid JSON warning: %s", s)
			}
		}
	}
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
	testing.expect_value(t, size_of(Host_Callbacks), 112)
	testing.expect_value(t, offset_of(Host_Callbacks, log), 96)
	testing.expect_value(t, offset_of(Host_Callbacks, ime_cancel), 104)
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

	kb_k := ui.shortcut_binding_for(view.store.host_ctx.platform, .Command_Menu).first
	key_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, kb_k.key), modifiers = kb_k.mods}
	testing.expect(t, pi_odin_view_key(view, &key_k), "Command_Menu shortcut should open command palette")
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
	tr_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(tr_sub)
	snap_tr := strings.concatenate({`{"kind":"snap","subId":"`, tr_sub, `","topic":"transcript.entries","data":{"session":"ses_1","run":"busy","entries":[{"id":"m1","role":"user","text":"你好"},{"id":"m2","role":"assistant","text":"Hello"}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(view, raw_data(snap_tr), c.size_t(len(snap_tr)), true)
	testing.expect_value(t, len(view.store.transcript_entries), 2)

	ops_tr := strings.concatenate({`{"kind":"ops","subId":"`, tr_sub, `","ops":[{"op":"append_text","entryId":"m2","delta":" 世界"},{"op":"append_thinking","entryId":"m2","delta":"step 1"},{"op":"set_run","run":"idle"}]}`}, context.temp_allocator)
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

	// Hover "Switch theme" submenu -> opens level-1 submenu to the right.
	// C7 middle-section order on split Coding page: Split pane, Switch theme, Move to, System backdrop, Add a view.
	theme_idx := ui.menu_find_submenu_idx(&view.shell.menu, 0, .Sub_Theme)
	testing.expect(t, theme_idx >= 0, "Root_Quick must contain Sub_Theme")
	move_idx := ui.menu_find_submenu_idx(&view.shell.menu, 0, .Sub_Move)
	testing.expect(t, move_idx == theme_idx + 1, "Sub_Move must follow Sub_Theme when a neighbour group exists")
	backdrop_idx := ui.menu_find_submenu_idx(&view.shell.menu, 0, .Sub_Backdrop)
	testing.expect(t, backdrop_idx == move_idx + 1, "Sub_Backdrop must follow Sub_Move")

	mv_theme := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 240, y = ui.menu_item_center_y(&view.shell.menu, 0, theme_idx), timestamp_sec = 1.15}
	_ = pi_odin_view_pointer(view, &mv_theme)
	testing.expect(t, view.shell.menu.levels[1].open, "hovering Theme item must open level-1 submenu")

	// Move diagonally inside 8dp safe triangle -> locks parent `theme_idx` and emits `{"type":"wakeup","delayMs":...}`!
	mv_diag := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = 320, y = ui.menu_item_center_y(&view.shell.menu, 0, move_idx), timestamp_sec = 1.18}
	_ = pi_odin_view_pointer(view, &mv_diag)
	testing.expect_value(t, view.shell.menu.levels[0].hovered_idx, theme_idx)

	found_wakeup := false
	for msg in mock.page_sends {
		if strings.contains(msg, `"type":"wakeup"`) && strings.contains(msg, `"delayMs":`) do found_wakeup = true
	}
	testing.expect(t, found_wakeup, "moving inside safe triangle must emit wakeup message via host.page_send")

	// After 200ms hardware wakeup fires at 1.40s, `pi_odin_view_frame` auto-switches to sibling item `move_idx`!
	_ = pi_odin_view_frame(view, 1.40)
	testing.expect_value(t, view.shell.menu.levels[0].hovered_idx, move_idx)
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
	classic_box: ^ui.UI_Box = nil
	acct_box: ^ui.UI_Box = nil
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched != view.shell.ui.frame_index do continue
		if b.a11y_id == a11y.NODE_BTN_CLASSIC do classic_box = b
		if b.role == .Button && b.aria.label == "Account and preferences" do acct_box = b
	}
	testing.expect(t, classic_box != nil, "titlebar Classic button must exist")
	testing.expect(t, acct_box != nil, "titlebar Account button must exist")
	if classic_box != nil && acct_box != nil {
		testing.expect(t, classic_box.rect.x1 < acct_box.rect.x0, "SD-A A2: Remastered/Classic toggle must sit to the left of Account")
	}
	classic_cx := classic_box != nil ? (classic_box.rect.x0 + classic_box.rect.x1) * 0.5 : 0
	classic_cy := classic_box != nil ? (classic_box.rect.y0 + classic_box.rect.y1) * 0.5 : 0
	testing.expect_value(t, pi_odin_view_hit_test(view, classic_cx, classic_cy), Hit_Kind.Control)
	testing.expect_value(
		t,
		pi_odin_view_hit_test(view, view.shell.composer_text_rect.x0 + 10, view.shell.composer_text_rect.y0 + 10),
		Hit_Kind.Text,
	)

	// Clicking Classic toggle pill emits `{"type":"toggle"}`
	click_at(view, classic_cx, classic_cy, 1.0)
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
	testing.expect(t, strings.contains(snap_str, "Switch to Classic"), "a11y tree must include titlebar Classic button")
	testing.expect(t, strings.contains(snap_str, "IME测试"), "a11y tree must include session row")
	testing.expect(t, strings.contains(snap_str, `"name":"Message"`), "a11y tree must include composer input")
	testing.expect(t, strings.contains(snap_str, "你好世界"), "a11y composer value must reflect committed UTF-8 CJK text")
	testing.expect(t, mock.a11y_changed_count > 0, "a11y_changed must be signaled on structural updates")

	// Enter submits composer text over transport
	enter_key := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Enter)}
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

PI_ODIN_ALLOW_SKIP_NO_GPU :: #config(PI_ODIN_ALLOW_SKIP_NO_GPU, false)

@(test)
test_wgpu_shaders_and_glass_pipeline_smoke :: proc(t: ^testing.T) {
	// Run DX12/Metal device & pipeline smoke on a worker thread so Windows DX12/DXC
	// internal first-chance C++ exceptions (`0xE06D7363`) are handled by DX12's SEH
	// rather than intercepted by Odin's test runner VEH on the test thread.
	Smoke_Job :: struct {
		dl:          ^ui.Draw_List,
		no_adapter:  bool,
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

	ui.palette_open(&sh.palette, 1.0, sh.theme.id, &store, &sh.catalog, &sh.i18n)
	ui.shell_layout_and_build(&sh, &store, &tree, 1.05)

	job := Smoke_Job{dl = &sh.draw_list}
	worker := thread.create_and_start_with_data(&job, proc(raw: rawptr) {
		j := (^Smoke_Job)(raw)
		ctx: gpu.Gpu_Context
		gpu.gpu_context_init(&ctx)
		defer gpu.gpu_context_destroy(&ctx)

		if !gpu.gpu_context_ensure_device(&ctx, nil) {
			j.no_adapter = true
			return
		}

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

	when PI_ODIN_ALLOW_SKIP_NO_GPU {
		if job.no_adapter {
			fmt.println("[SKIP] test_wgpu_shaders_and_glass_pipeline_smoke: no DX12/Metal GPU adapter available on this runner")
			return
		}
	}

	testing.expect(t, !job.no_adapter, "DX12/Metal GPU adapter must be available")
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

	{
		context = view.ctx
		proto.store_begin_topic_sub(&view.store, .Files_Tree, "s4")
	}
	snap_files := `{"kind":"snap","subId":"s4","topic":"files.tree","data":{"session":"ses_1","path":"odin/src","entries":[{"path":"odin/src/ui/shell.odin","name":"shell.odin","kind":"file","size":42000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_files), c.size_t(len(snap_files)), true)
	testing.expect_value(t, len(view.store.files_entries), 1)

	{
		context = view.ctx
		proto.store_begin_topic_sub(&view.store, .Git_Status, "s5a")
	}
	snap_git_st := `{"kind":"snap","subId":"s5a","topic":"git.status","data":{"branch":"feat/p3-odin-7boards","baseBranch":"main","changedFiles":[{"path":"odin/src/gpu/font.odin","status":"M","additions":64,"deletions":12}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_git_st), c.size_t(len(snap_git_st)), true)
	testing.expect_value(t, view.store.git_branch, "feat/p3-odin-7boards")
	testing.expect_value(t, len(view.store.git_changed_files), 1)

	{
		context = view.ctx
		proto.store_begin_topic_sub(&view.store, .Terminals_List, "s6")
	}
	snap_terms := `{"kind":"snap","subId":"s6","topic":"terminals.list","data":{"rows":[{"id":"t1","title":"pwsh — odin test","running":true}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_terms), c.size_t(len(snap_terms)), true)
	testing.expect_value(t, len(view.store.terminals), 1)

	{
		context = view.ctx
		proto.store_begin_topic_sub(&view.store, .Session_Info, "s7")
	}
	snap_info := `{"kind":"snap","subId":"s7","topic":"session.info","data":{"session":"ses_1","overview":{"model":"Claude Opus 5.5","thinking":"High","tokensUsed":62400,"tokensLimit":200000,"costUsd":0.42},"trace":[{"id":"st1","step":"gpu.build","ms":340,"status":"ok"}],"tasks":[{"id":"tk1","title":"Verify 12 GPU frames","status":"done"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_info), c.size_t(len(snap_info)), true)
	testing.expect_value(t, view.store.session_info.overview.tokens_used, 62400)
	testing.expect_value(t, len(view.store.session_info.trace), 1)

	{
		context = view.ctx
		proto.store_begin_topic_sub(&view.store, .Settings_Overview, "s8")
	}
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

	// Board 2: 3-level cascading menu (Root_Board2 -> Sub_Theme -> Sub_Theme_Dark) looked up by submenu_id
	ui.menu_open_quick(&sh.menu, {240, 80}, 1440, 900, 2.0, sh.theme.id, sh.backdrop, false, &sh.catalog, &sh.i18n, true)
	testing.expect(t, sh.menu.open && sh.menu.show_search, "Board 2 menu must open with embedded search")
	testing.expect(t, ui.menu_expand_submenu(&sh.menu, 0, .Sub_Theme, 1440, 900, 2.05, sh.theme.id, sh.backdrop, false, &sh.catalog, &sh.i18n), "Sub_Theme must exist")
	testing.expect(t, ui.menu_expand_submenu(&sh.menu, 1, .Sub_Theme_Dark, 1440, 900, 2.10, sh.theme.id, sh.backdrop, false, &sh.catalog, &sh.i18n), "Sub_Theme_Dark must exist")
	testing.expect(t, sh.menu.levels[0].open && sh.menu.levels[1].open && sh.menu.levels[2].open, "3-level cascading glass menu must open all 3 levels")
	expected_dark := 0
	for p in sh.catalog.palettes {
		if p.is_dark do expected_dark += 1
	}
	testing.expect_value(t, len(sh.menu.levels[2].items), expected_dark)
	_ = ui.menu_close(&sh.menu)

	// Board 3: Unified Command Palette multi-level breadcrumb Chip stack + Backspace pop
	ui.palette_open(&sh.palette, 3.0, sh.theme.id, &local_store, &sh.catalog, &sh.i18n)
	ui.palette_push_page(&sh.palette, .Switch_Theme, &local_store, &sh.catalog, &sh.i18n)
	testing.expect_value(t, len(sh.palette.page_stack), 1)
	testing.expect(t, ui.palette_pop_page(&sh.palette, &local_store, &sh.catalog, &sh.i18n), "popping chip must succeed")
	testing.expect_value(t, len(sh.palette.page_stack), 0)
	_ = ui.palette_close(&sh.palette)

	// Board 7: Multi-pane split + tab switching + zoom toggle
	ui.panes_open_tab(&sh.panes, .Markdown, 0)
	ui.panes_open_tab(&sh.panes, .Session_Info, 1)
	testing.expect_value(t, ui.panes_group_count(&sh.panes), 2)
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

	// 5. M-34 / B10: Deterministic modal button hit-testing — child buttons inside Account Preferences `.Mouse_Sink` dialog MUST always win clicks!
	store.host_ctx = proto.Host_Context{platform = .MacOS, dark = true, backdrop = .Vibrancy, received = true}
	store.route_kind = .Account_Modal
	sh.account_section = .Preferences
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

	// Collapsed rail (48dp): Chat tab must STILL start >= 329dp, and expand button lives at the bottom of the 48dp rail!
	sh.rail_collapsed = true
	ui.shell_layout_and_build(&sh, &store, &tree, 4.1)
	collapsed_chat_x0: f32 = 0
	expand_x0: f32 = 0
	expand_y0: f32 = 0
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if b.role == .Tab && b.aria.label == "Chat" {
			collapsed_chat_x0 = b.rect.x0
		}
		if b.a11y_id == a11y.NODE_BTN_TOGGLE_RAIL {
			expand_x0 = b.rect.x0
			expand_y0 = b.rect.y0
		}
	}
	testing.expect(t, collapsed_chat_x0 >= 328.5, "collapsed sidebar Chat tab must still clear macOS 329dp native toolbar")
	testing.expect(t, expand_x0 >= 0 && expand_x0 < 48.0 && expand_y0 > 500.0, "collapsed sidebar expand button must live at the bottom of the 48dp rail")

	// 7. W-02 / SD-A A3: 4 tabs in right split pane must keep `+` button at full 26dp width and have zero overlapping titlebar controls!
	sh.win_w = 1440
	sh.win_h = 900
	sh.rail_collapsed = false
	ui.panes_set_root_ratio(&sh.panes, 0.50)
	store.host_ctx = proto.Host_Context{platform = .Windows, dark = true, backdrop = .Mica, received = true}
	store.areas = proto.Safe_Areas{titlebar_x = 0, titlebar_y = 0, titlebar_w = 1294, titlebar_h = 48, inset_right = 146, dpr = 1, received = true}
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
	testing.expect(t, add_btn_w >= 25.5, "right pane + button must stay at full 26dp width when 4 tabs are open")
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
	sh.settings_section = .Providers
	ui.shell_layout_and_build(&sh, &store, &tree, 5.0)
	testing.expect_value(t, len(sh.titlebar_rects), 0)
	found_nav_a11y := false
	for n in tree.nodes {
		if n.name == "Model Providers" && n.role == .List_Item do found_nav_a11y = true
	}
	testing.expect(t, found_nav_a11y, "Settings nav rows must expose A11y nodes (M-43)")

	// Palette cards now live in Account -> Preferences (B10) and must still expose A11y button nodes!
	store.route_kind = .Account_Modal
	sh.account_section = .Preferences
	ui.shell_layout_and_build(&sh, &store, &tree, 5.02)
	testing.expect_value(t, len(sh.titlebar_rects), 0)
	found_pal_a11y := false
	for n in tree.nodes {
		if n.name == "Merino Dark" && n.role == .Button do found_pal_a11y = true
	}
	testing.expect(t, found_pal_a11y, "Account Preferences palette cards must expose A11y button nodes (M-43/B10)")

	store.route_kind = .Settings_Center
	sh.settings_section = .Providers
	ui.shell_layout_and_build(&sh, &store, &tree, 5.03)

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
	ui.menu_open_quick(&sh.menu, ui.Vec2{120, 120}, 1440, 900, 5.3, sh.theme.id, sh.backdrop, false, &sh.catalog, &sh.i18n, true)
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
		} else if strings.has_suffix(key_name, ".other") && strings.contains(en_s, "{count}") {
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

	proto.store_begin_topic_sub(&store, .Sessions_List, "s1")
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

	// 0 ms -> empty string (never 1970)
	testing.expect_value(t, ui.format_timestamp_ms(0, now_utc, &tz_plus8), "")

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

	// core:time/timezone reports a UTC machine as (nil, true) and an unknown zone as (nil, false)
	testing.expect_value(t, ui.format_timestamp_ms(same_ms, now_utc, nil), "06:30")
	sh := new(ui.Shell)
	defer free(sh)
	sh.wall_now_utc = now_utc
	testing.expect_value(t, ui.shell_format_time(sh, same_ms), "")
	sh.local_tz_known = true
	testing.expect_value(t, ui.shell_format_time(sh, same_ms), "06:30")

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

	// Settings reached by the hidden page (Classic, deep link) also returns to the page it covered
	_ = proto.parse_page_message(&store, `{"type":"route","entry":"/at/w/ws_1/settings"}`)
	store.active_session_id = strings.clone("ses_active")
	ui.close_settings(&sh, &store)
	testing.expect_value(t, store.route, "/-/~inbox?app=pi.coding.app")
	testing.expect_value(t, store.settings_return_route, "")

	// A page that started on Settings has no origin: closing falls back to the active session, then Home
	delete(store.route)
	store.route = ""
	store.route_kind = .Coding_Session
	_ = proto.parse_page_message(&store, `{"type":"route","entry":"/at/w/ws_1/settings"}`)
	testing.expect_value(t, store.settings_return_route, "")
	ui.close_settings(&sh, &store)
	testing.expect_value(t, store.route, "/at/w/ses_active?app=pi.coding.app")

	delete(store.route)
	store.route = ""
	store.route_kind = .Coding_Session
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
	sub_s := proto.build_sub_sessions(&store)
	delete(sub_s)
	sub_i := proto.build_sub_inbox(&store)
	delete(sub_i)
	sub_t := proto.build_sub_transcript(&store, "ses_alpha_1", "1")
	delete(sub_t)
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

	// 2. inbox.list: waiting question + elevation (with S3 fields), history approved + rejected + expired + closed
	ev_i := proto.parse_stream_frame(&store, SHARED_FIXTURE_INBOX_LIST, true)
	testing.expect_value(t, ev_i.kind, proto.Stream_Event_Kind.Inbox_Updated)
	testing.expect_value(t, store.inbox_unread_count, 2)
	testing.expect_value(t, len(store.inbox_waiting), 2)
	testing.expect_value(t, store.inbox_waiting[0].id, "req_question_1")
	testing.expect_value(t, store.inbox_waiting[0].kind, "pi.things.question")
	testing.expect_value(t, store.inbox_waiting[0].why, "Choose a deployment target before running verification.")
	testing.expect_value(t, store.inbox_waiting[0].asker, "Refactor build pipeline's agent")
	testing.expect_value(t, store.inbox_waiting[0].question, "Select target environment")
	testing.expect(t, store.inbox_waiting[0].has_choices, "question waiting item must parse choices")
	testing.expect_value(t, len(store.inbox_waiting[0].choices), 2)
	testing.expect_value(t, store.inbox_waiting[0].choices[0], "Staging")
	testing.expect_value(t, store.inbox_waiting[0].choices[1], "Production")
	testing.expect(t, store.inbox_waiting[0].has_expires_at, "waiting item must parse expiresAt")
	testing.expect_value(t, store.inbox_waiting[0].expires_at_ms, i64(1767168300000))
	testing.expect(t, store.inbox_waiting[0].has_can_answer, "waiting item must parse canAnswer")
	testing.expect_value(t, store.inbox_waiting[0].can_answer, true)
	testing.expect(t, store.inbox_waiting[0].has_anchor, "waiting item must parse anchor")
	testing.expect_value(t, store.inbox_waiting[0].anchor.session, "ses_alpha_1")
	testing.expect_value(t, store.inbox_waiting[0].anchor.conversation, "1")
	testing.expect_value(t, store.inbox_waiting[0].anchor.entry_id, "tool_tc_ask")
	testing.expect_value(t, store.inbox_waiting[0].created_at_ms, i64(1766563500000))

	testing.expect_value(t, store.inbox_waiting[1].id, "req_elevation_1")
	testing.expect_value(t, store.inbox_waiting[1].kind, "pi.things.elevation")
	testing.expect(t, !store.inbox_waiting[1].has_choices, "elevation waiting item omits choices")
	testing.expect(t, store.inbox_waiting[1].has_can_answer, "elevation item has explicit canAnswer=false")
	testing.expect_value(t, store.inbox_waiting[1].can_answer, false)
	testing.expect(t, !store.inbox_waiting[1].has_anchor, "elevation item omits anchor")
	testing.expect_value(t, store.inbox_waiting[1].created_at_ms, i64(1766563600000))

	testing.expect_value(t, len(store.inbox_history), 4)
	testing.expect_value(t, store.inbox_history[0].id, "req_hist_approved")
	testing.expect_value(t, store.inbox_history[0].decision, "approved")
	testing.expect_value(t, store.inbox_history[0].outcome, "resolved")
	testing.expect_value(t, store.inbox_history[0].why, "Confirmed test suite target.")
	testing.expect_value(t, store.inbox_history[0].asker, "Refactor build pipeline's agent")
	testing.expect_value(t, store.inbox_history[0].by, "Ann")
	testing.expect_value(t, store.inbox_history[0].answer, "Yes, run all")
	testing.expect(t, store.inbox_history[0].has_anchor, "history item must parse anchor")
	testing.expect_value(t, store.inbox_history[0].anchor.session, "ses_alpha_1")
	testing.expect_value(t, store.inbox_history[0].anchor.conversation, "1")
	testing.expect_value(t, store.inbox_history[0].anchor.entry_id, "tool_tc_tests")
	testing.expect_value(t, store.inbox_history[0].resolved_at_ms, i64(1766559000000))
	testing.expect_value(t, store.inbox_history[1].id, "req_hist_rejected")
	testing.expect_value(t, store.inbox_history[1].decision, "rejected")
	testing.expect_value(t, store.inbox_history[1].outcome, "declined")
	testing.expect_value(t, store.inbox_history[1].why, "Declined temporary privilege request.")
	testing.expect_value(t, store.inbox_history[1].asker, "Release notes check's agent")
	testing.expect_value(t, store.inbox_history[1].by, "Ann")
	testing.expect_value(t, store.inbox_history[1].answer, "")
	testing.expect(t, !store.inbox_history[1].has_anchor)
	testing.expect_value(t, store.inbox_history[1].resolved_at_ms, i64(1766558000000))
	testing.expect_value(t, store.inbox_history[2].id, "req_hist_expired")
	testing.expect_value(t, store.inbox_history[2].decision, "")
	testing.expect_value(t, store.inbox_history[2].outcome, "expired")
	testing.expect_value(t, store.inbox_history[2].resolved_at_ms, i64(1766557000000))
	testing.expect_value(t, store.inbox_history[3].id, "req_hist_closed")
	testing.expect_value(t, store.inbox_history[3].decision, "")
	testing.expect_value(t, store.inbox_history[3].outcome, "closed")
	testing.expect_value(t, store.inbox_history[3].closed_why, "withdrawn")
	testing.expect_value(t, store.inbox_history[3].resolved_at_ms, i64(1766556000000))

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
		inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List), context.temp_allocator)
		snap_still := strings.concatenate({`{"kind":"snap","subId":"`, inb_sub, `","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"S1","kind":"pi.things.question","title":"Q1","createdAt":1766563500000}]}}`}, context.temp_allocator)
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

		inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List), context.temp_allocator)
		snap_gone := strings.concatenate({`{"kind":"snap","subId":"`, inb_sub, `","topic":"inbox.list","data":{"unreadCount":0,"waiting":[]}}`}, context.temp_allocator)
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
		// (The Inbox detail pane still keeps its own Retry action while state is Not_Sent.)
		_ = pi_odin_view_frame(view, 12.1)
		testing.expect(t, !view.shell.decline.toast_visible, "Not_Sent toast must auto-dismiss")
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
		proto.store_set_active_session(&view.store, "ses_1")
		sync_subscriptions(view)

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

		// Send again, then user types new text before error arrives -> D2 prepends failed send on its own line!
		clear_sends(&mock)
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid2 := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid2)
		view_insert_text(view, "New draft")
		err2 := strings.concatenate({`{"kind":"error","callId":"`, cid2, `","code":"internal","message":"failed"}`})
		defer delete(err2)
		pi_odin_view_transport_recv(view, raw_data(err2), c.size_t(len(err2)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "Explain module\nNew draft")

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
	proto.store_begin_topic_sub(&store, .Sessions_List, "s1")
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

// ============================================================================
// 22. S1-C0.1 - C0.7 Regression Suite
// ============================================================================

@(test)
test_c0_1_new_session_entries_open_start_route :: proc(t: ^testing.T) {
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
	snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"}],"rows":[{"id":"ses_p","title":"In Alpha","projectId":"proj_a","run":"idle","updatedAt":1766563200000},{"id":"ses_u","title":"Ungrouped","run":"idle","updatedAt":1766563100000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
	_ = pi_odin_view_frame(view, 1.0)

	clear_msgs :: proc(m: ^Mock_Host_State) {
		for s in m.page_sends do delete(s)
		clear(&m.page_sends)
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}
	has_create_call :: proc(sends: []string) -> bool {
		for m in sends {
			if strings.contains(m, `"method":"sessions.create"`) do return true
		}
		return false
	}

	// 1. Active session belongs to proj_a -> Ctrl+N opens ~new/proj_a without sending sessions.create
	route_p := `{"type":"route","entry":"/at/w/ses_p?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_p))
	clear_msgs(&mock)
	kb_n := ui.shortcut_binding_for(view.store.host_ctx.platform, .New_Session).first
	key_n := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, kb_n.key), modifiers = kb_n.mods}
	testing.expect(t, pi_odin_view_key(view, &key_n), "New_Session shortcut must be handled")
	testing.expect(t, !has_create_call(mock.transport_sends[:]), "Ctrl+N must not send sessions.create immediately")
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Start_Project)
	testing.expect_value(t, view.store.route, "/at/w/ws_root/-/~new/proj_a?app=pi.coding.app")

	// 2. A11y NODE_BTN_NEW_SESSION from ses_p also opens ~new/proj_a without sending sessions.create
	pi_odin_view_page_message(view, string_to_str(route_p))
	clear_msgs(&mock)
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_NEW_SESSION, c.int32_t(a11y.Action_Kind.Press))
	testing.expect(t, !has_create_call(mock.transport_sends[:]), "a11y New Session must not send sessions.create immediately")
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Start_Project)
	testing.expect_value(t, view.store.route, "/at/w/ws_root/-/~new/proj_a?app=pi.coding.app")

	// 3. Quick menu New Session item opens ~new/proj_a without sending sessions.create
	pi_odin_view_page_message(view, string_to_str(route_p))
	_ = pi_odin_view_frame(view, 1.5)
	rclick := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 400, y = 200, timestamp_sec = 1.6}
	_ = pi_odin_view_pointer(view, &rclick)
	testing.expect(t, view.shell.menu.open, "quick menu must open")
	clear_msgs(&mock)
	// Click item 0 ("New Session") in level 0
	lvl0 := view.shell.menu.levels[0].rect
	click_at(view, lvl0.x0 + 40, lvl0.y0 + ui.MENU_PADDING_DP + ui.MENU_ITEM_HEIGHT_DP * 0.5, 1.65)
	testing.expect(t, !has_create_call(mock.transport_sends[:]), "quick menu New Session must not send sessions.create immediately")
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Start_Project)
	testing.expect_value(t, view.store.route, "/at/w/ws_root/-/~new/proj_a?app=pi.coding.app")

	// 4. Active session without project -> Ctrl+N opens ~new/<root>
	route_u := `{"type":"route","entry":"/at/w/ses_u?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_u))
	clear_msgs(&mock)
	testing.expect(t, pi_odin_view_key(view, &key_n), "Ctrl+N from ungrouped session must be handled")
	testing.expect(t, !has_create_call(mock.transport_sends[:]), "Ctrl+N must not send sessions.create")
	testing.expect_value(t, view.store.route, "/at/w/ws_root/-/~new/ws_root?app=pi.coding.app")

	// 5. Sending first message on ~new page finally emits sessions.create
	clear_msgs(&mock)
	view_insert_text(view, "Hello first message")
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
	testing.expect(t, has_create_call(mock.transport_sends[:]), "sending first message on ~new must emit sessions.create")
}

@(test)
test_c0_2_disconnected_writes_guarded_in_shared_exit :: proc(t: ^testing.T) {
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

	// Populate a session while connected, then disconnect so we can trigger real UI writes offline.
	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Busy Session","run":"busy","updatedAt":1766563200000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
	view.store.transcript_run = .Busy
	_ = pi_odin_view_frame(view, 1.0)

	// Disconnect transport
	pi_odin_view_transport_closed(view, 1006)
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	view.shell.toast_active = false

	// 1. Stop via a11y while disconnected -> must NOT send or add pending_calls, must show Not connected
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_STOP, c.int32_t(a11y.Action_Kind.Press))
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, len(view.store.pending_calls), 0)
	testing.expect_value(t, view.shell.toast_msg, "Not connected")

	// 2. Stop via Esc while busy & disconnected -> must NOT send or add pending_calls
	view.shell.toast_active = false
	esc_key := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Escape)}
	_ = pi_odin_view_key(view, &esc_key)
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, len(view.store.pending_calls), 0)
	testing.expect_value(t, view.shell.toast_msg, "Not connected")

	// 3. Pin via session context menu while disconnected -> must NOT send or add pending_calls
	view.shell.toast_active = false
	ui.menu_open_session_context(&view.shell.menu, ui.Vec2{120, 120}, 1280, 800, 1.5, "ses_1", false, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n)
	lvl0 := view.shell.menu.levels[0].rect
	// Item 1 in Root_Session is Pin Session
	pin_y := lvl0.y0 + ui.MENU_PADDING_DP + ui.MENU_ITEM_HEIGHT_DP * 1.5
	click_at(view, lvl0.x0 + 40, pin_y, 1.6)
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, len(view.store.pending_calls), 0)
	testing.expect_value(t, view.shell.toast_msg, "Not connected")
}

@(test)
test_c0_3_transcript_sub_error_clears_sub_id_and_allows_retry :: proc(t: ^testing.T) {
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
	snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Session One","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
	_ = pi_odin_view_frame(view, 1.0)

	testing.expect_value(t, view.store.active_session_id, "ses_1")
	orig_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(orig_sub)
	testing.expect(t, len(orig_sub) > 0, "transcript subscription must be active")

	// Unrelated subId error must NOT clear current transcript subId
	other_err := `{"kind":"error","subId":"s_other","code":"unavailable","message":"other topic failed"}`
	pi_odin_view_transport_recv(view, raw_data(other_err), c.size_t(len(other_err)), true)
	testing.expect_value(t, proto.store_topic_sub_id(&view.store, .Transcript_Entries), orig_sub)

	// E9: Error for current transcript subId marks topic Failed, emits unsub, and does NOT show "Operation failed" toast.
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	tr_err := strings.concatenate({`{"kind":"error","subId":"`, orig_sub, `","code":"internal","message":"transcript load failed"}`})
	defer delete(tr_err)
	pi_odin_view_transport_recv(view, raw_data(tr_err), c.size_t(len(tr_err)), true)
	testing.expect_value(t, proto.store_topic_sub_id(&view.store, .Transcript_Entries), "")
	testing.expect_value(t, proto.store_topic_status(&view.store, .Transcript_Entries), proto.Topic_Status.Failed)
	testing.expect_value(t, proto.store_topic_error(&view.store, .Transcript_Entries), "transcript load failed")
	testing.expect(t, !view.shell.toast_active, "subscription error must NOT trigger generic Operation failed toast (E9)")
	unsub_sent := false
	for m in mock.transport_sends {
		if strings.contains(m, `"kind":"unsub"`) && strings.contains(m, orig_sub) {
			unsub_sent = true
		}
	}
	testing.expect(t, unsub_sent, "errored subscription must send unsub before allowing retry (E9)")

	// Clicking the same session again must now resubscribe to transcript.entries!
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	pi_odin_view_a11y_action(view, a11y.NODE_SESSION_BASE + 0, c.int32_t(a11y.Action_Kind.Press))
	found_resub := false
	for m in mock.transport_sends {
		if strings.contains(m, `"topic":"transcript.entries"`) && strings.contains(m, `"session":"ses_1"`) {
			found_resub = true
		}
	}
	testing.expect(t, found_resub, "clicking failed session again must resubscribe to transcript.entries")
	testing.expect(t, len(proto.store_topic_sub_id(&view.store, .Transcript_Entries)) > 0, "new transcript subId must be recorded")
}

@(test)
test_c0_4_failed_draft_scoped_to_target_and_preserves_multiple :: proc(t: ^testing.T) {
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
		snap := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"},{"id":"proj_b","name":"Beta"}],"rows":[{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"S2","run":"idle","updatedAt":1766563100000}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap), c.size_t(len(snap)), true)
		route_1 := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_1))
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view
	}

	// Case 1: Switch away from ses_1 to ses_2 -> error arrives -> NOT placed in ses_2 -> switch back to ses_1 -> restored!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_insert_text(view, "draft for ses_1")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)

		route_2 := `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_2))
		_ = pi_odin_view_frame(view, 1.1)

		err_f := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"internal","message":"boom"}`})
		defer delete(err_f)
		pi_odin_view_transport_recv(view, raw_data(err_f), c.size_t(len(err_f)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")

		// Switch back to ses_1 -> restored into empty composer
		route_1 := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_1))
		_ = pi_odin_view_frame(view, 1.2)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft for ses_1")
	}

	// Case 2 (updated for D2): Drafts are isolated per session — typing in ses_2 stays in ses_2,
	// while ses_1's failed send is placed back into ses_1's own draft (prepended before any text in ses_1).
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_insert_text(view, "lost in ses_1")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)

		view_insert_text(view, "still typing in ses_1")

		route_2 := `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_2))
		_ = pi_odin_view_frame(view, 1.1)
		view_insert_text(view, "typing elsewhere")

		err_f := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"internal","message":"boom"}`})
		defer delete(err_f)
		pi_odin_view_transport_recv(view, raw_data(err_f), c.size_t(len(err_f)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "typing elsewhere")

		// Returning to ses_1 shows ses_1's failed message prepended before its existing draft, while ses_2 keeps its own.
		route_1 := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_1))
		_ = pi_odin_view_frame(view, 1.2)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "lost in ses_1\nstill typing in ses_1")

		pi_odin_view_page_message(view, string_to_str(route_2))
		_ = pi_odin_view_frame(view, 1.3)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "typing elsewhere")
	}

	// Case 3: Two messages in flight on disconnect -> BOTH preserved in send order!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_insert_text(view, "first message")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		view_insert_text(view, "second message")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))

		pi_odin_view_transport_closed(view, 1006)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "first message\nsecond message")
	}

	// Case 4: Target is ~new/<workspace> -> scoped to exact workspace!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		route_new_a := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_new_a))
		_ = pi_odin_view_frame(view, 1.1)

		view_insert_text(view, "new alpha task")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)

		route_new_b := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_b?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_new_b))
		_ = pi_odin_view_frame(view, 1.2)

		err_f := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"internal","message":"failed"}`})
		defer delete(err_f)
		pi_odin_view_transport_recv(view, raw_data(err_f), c.size_t(len(err_f)), true)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")

		pi_odin_view_page_message(view, string_to_str(route_new_a))
		_ = pi_odin_view_frame(view, 1.3)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "new alpha task")
	}
}

@(test)
test_c0_5_disconnect_while_creating_session_updates_toast :: proc(t: ^testing.T) {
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
	route_new := `{"type":"route","entry":"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_new))
	_ = pi_odin_view_frame(view, 1.0)

	view_insert_text(view, "Create a session")
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
	testing.expect_value(t, view.shell.toast_msg, "Creating session…")

	pi_odin_view_transport_closed(view, 1006)
	testing.expect(t, view.shell.toast_msg != "Creating session…", "disconnect must replace 'Creating session…'")
	lower := strings.to_lower(view.shell.toast_msg, context.temp_allocator)
	testing.expect(t, !strings.contains(lower, "failed"), "disconnect notice must not claim send failed")
	testing.expect(t, strings.contains(lower, "connection") || strings.contains(lower, "disconnect"), "disconnect notice must mention connection lost")
	testing.expect(t, strings.contains(lower, "delivered") || strings.contains(lower, "may have"), "disconnect notice must explain message may have been delivered")
}

@(test)
test_c0_6_handle_in_classic_cancels_same_pending_decline :: proc(t: ^testing.T) {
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
	count_rejects :: proc(msgs: []string, id: string) -> int {
		n := 0
		for m in msgs {
			if strings.contains(m, `"method":"inbox.respond"`) && strings.contains(m, `"decision":"reject"`) && strings.contains(m, id) {
				n += 1
			}
		}
		return n
	}

	// 1. Handle same request in Classic -> cancels pending decline BEFORE switching!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)

		ui.open_in_classic(&view.shell, &view.store, proto.route_inbox_request("req_1"))
		flush_shell_effects(view)
		pi_odin_view_set_active(view, false)

		testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_1"), ui.Inbox_Decline_State.None)
		testing.expect_value(t, count_rejects(mock.transport_sends[:], "req_1"), 0)
		testing.expect_value(t, len(mock.page_sends), 2)
	}

	// 2. Plain F5 toggle still flushes pending decline immediately (A5)
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		f5 := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .F5)}
		_ = pi_odin_view_key(view, &f5)
		pi_odin_view_set_active(view, false)
		testing.expect_value(t, count_rejects(mock.transport_sends[:], "req_1"), 1)
	}

	// 3. Handle a DIFFERENT request (req_2) in Classic still flushes req_1's pending decline
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view := setup(&mock)
		defer engine_destroy(eng)
		defer view_destroy(view)

		view_start_inbox_decline(view, "req_1")
		_ = pi_odin_view_frame(view, 2.0)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		ui.open_in_classic(&view.shell, &view.store, proto.route_inbox_request("req_2"))
		flush_shell_effects(view)
		pi_odin_view_set_active(view, false)
		testing.expect_value(t, count_rejects(mock.transport_sends[:], "req_1"), 1)
	}
}

@(test)
test_c0_7_inbox_selection_and_a11y_actions_by_id :: proc(t: ^testing.T) {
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
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"First Session","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Second Session","run":"idle","updatedAt":1766563100000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	snap_i := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"req_1","sessionId":"ses_1","sessionTitle":"First Session","kind":"pi.things.question","title":"Question One","createdAt":1766563500000},{"id":"req_2","sessionId":"ses_2","sessionTitle":"Second Session","kind":"pi.things.elevation","title":"Elevation Two","createdAt":1766563600000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_i), c.size_t(len(snap_i)), true)
	route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route))

	// Render frame 1 with [ses_1, ses_2] and [req_1, req_2]; select req_2 via J key
	_ = pi_odin_view_frame(view, 1.0)
	// Find a11y IDs for ses_1 and ses_2 from rendered tree
	ses1_a11y, ses2_a11y: u64
	for n in view.a11y_tree.nodes {
		if n.name == "First Session" do ses1_a11y = n.id
		if n.name == "Second Session" do ses2_a11y = n.id
	}
	testing.expect(t, ses1_a11y >= a11y.NODE_SESSION_BASE && ses2_a11y >= a11y.NODE_SESSION_BASE && ses1_a11y != ses2_a11y, "session a11y IDs must be present and distinct")

	// Move selection to req_2 and render so req_2's Decline button gets an a11y_id
	key_j := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .J)}
	_ = pi_odin_view_key(view, &key_j)
	_ = pi_odin_view_frame(view, 1.1)
	req2_reject_a11y: u64
	for n in view.a11y_tree.nodes {
		if n.id >= a11y.NODE_INBOX_REJECT_BASE && n.id < a11y.NODE_MENU_ITEM_BASE {
			req2_reject_a11y = n.id
			break
		}
	}
	testing.expect(t, req2_reject_a11y >= a11y.NODE_INBOX_REJECT_BASE, "req_2 decline button must have an a11y id")

	// 1. Delete req_1 BEFORE next frame (req_2 shifts from index 1 to index 0), then invoke req_2's old a11y_id!
	rm_req1 := `{"kind":"ops","subId":"s2","ops":[{"op":"remove_inbox","id":"req_1"}]}`
	pi_odin_view_transport_recv(view, raw_data(rm_req1), c.size_t(len(rm_req1)), true)
	pi_odin_view_a11y_action(view, req2_reject_a11y, c.int32_t(a11y.Action_Kind.Press))
	testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_2"), ui.Inbox_Decline_State.Pending)
	view_undo_inbox_decline(view)

	// 2. Insert a new req_0 at head via snapshot while req_2 is selected -> detail must STILL be req_2; then remove req_2 -> selection clears (does NOT fall onto req_0)!
	snap_ins := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"req_0","sessionId":"ses_1","sessionTitle":"First Session","kind":"pi.things.question","title":"Inserted Zero","createdAt":1766563700000},{"id":"req_2","sessionId":"ses_2","sessionTitle":"Second Session","kind":"pi.things.elevation","title":"Elevation Two","createdAt":1766563600000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_ins), c.size_t(len(snap_ins)), true)
	_ = pi_odin_view_frame(view, 1.2)
	saw_elev2 := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched == view.shell.ui.frame_index && b.text == "Elevation Two" && b.style.font.size_dp >= 16.0 {
			saw_elev2 = true
		}
	}
	testing.expect(t, saw_elev2, "inserting req_0 before req_2 must keep req_2 selected in detail pane")

	rm_req2 := `{"kind":"ops","subId":"s2","ops":[{"op":"remove_inbox","id":"req_2"}]}`
	pi_odin_view_transport_recv(view, raw_data(rm_req2), c.size_t(len(rm_req2)), true)
	_ = pi_odin_view_frame(view, 1.3)
	saw_zero_detail := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched == view.shell.ui.frame_index && b.text == "Inserted Zero" && b.style.font.size_dp >= 16.0 {
			saw_zero_detail = true
		}
	}
	testing.expect(t, !saw_zero_detail, "when selected req_2 disappears, selection must clear rather than falling onto req_0")

	// 3. Session list a11y action after deleting ses_1 before next frame: ses1_a11y must NOT select ses_2, ses2_a11y MUST select ses_2!
	rm_ses1 := `{"kind":"ops","subId":"s1","ops":[{"op":"remove_session","id":"ses_1"}]}`
	pi_odin_view_transport_recv(view, raw_data(rm_ses1), c.size_t(len(rm_ses1)), true)
	delete(view.store.active_session_id)
	view.store.active_session_id = ""
	for s in mock.page_sends do delete(s)
	clear(&mock.page_sends)
	pi_odin_view_a11y_action(view, ses1_a11y, c.int32_t(a11y.Action_Kind.Press))
	testing.expect_value(t, len(mock.page_sends), 0)
	pi_odin_view_a11y_action(view, ses2_a11y, c.int32_t(a11y.Action_Kind.Press))
	testing.expect_value(t, view.store.active_session_id, "ses_2")
}

// ============================================================================
// 23. S1-C1: Inbox All 5 Real Kinds, No Approve Entries, History & Decline States
// ============================================================================

@(test)
test_c1_inbox_five_kinds_no_approve_and_history_navigation :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_transport_open(view)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_a","title":"Alpha","run":"idle","updatedAt":1766563200000},{"id":"ses_b","title":"Beta","run":"idle","updatedAt":1766563100000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route))

	Kind_Case :: struct {
		wire_kind:   string,
		en_expected: string,
		zh_expected: string,
	}
	cases := [?]Kind_Case{
		{"pi.things.question", "Question", "提问"},
		{"pi.things.permission", "Permission", "权限请求"},
		{"pi.things.elevation", "Admin for an agent", "Agent 申请管理员权限"},
		{"pi.things.thing", "Thing request", "条目请求"},
		{"pi.mcp.sign-in", "MCP sign-in", "MCP 登录"},
	}

	frame_has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == needle || b.aria.label == needle do return true
		}
		return false
	}

	t_now: f64 = 1.0
	for kc, ci in cases {
		req_id := fmt.aprintf("req_k_%d", ci)
		defer delete(req_id)
		ci_str := fmt.aprintf("%d", ci)
		defer delete(ci_str)
		snap_i := strings.concatenate({
			`{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"`,
			req_id,
			`","sessionId":"ses_a","sessionTitle":"Alpha","kind":"`,
			kc.wire_kind,
			`","title":"Title `,
			ci_str,
			`","summary":"Summary `,
			ci_str,
			`","createdAt":1766563500000}]}}`,
		})
		defer delete(snap_i)
		pi_odin_view_transport_recv(view, raw_data(snap_i), c.size_t(len(snap_i)), true)
		testing.expect_value(t, len(view.store.inbox_waiting), 1)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Inbox)
		ui.shell_set_inbox_selected_id(&view.shell, req_id)

		// English check
		view_set_language_pref(view, .En)
		_ = pi_odin_view_frame(view, t_now); t_now += 0.1
		testing.expectf(t, frame_has_text(view, kc.en_expected), "kind %s must render EN label %q", kc.wire_kind, kc.en_expected)
		testing.expect(t, frame_has_text(view, "Decline"), "must show Decline button")
		if kc.wire_kind == "pi.things.question" {
			// S4-B: `pi.things.question` is answered natively via Submit (no Approve/Handle in Classic).
			testing.expect(t, frame_has_text(view, "Submit"), "question kind must show Submit button")
			testing.expect(t, !frame_has_text(view, "Handle in Classic"), "question kind must not show Handle in Classic")
			forbidden_q := [?]string{"Approve", "Allow once", "Allow for this session"}
			for fb in forbidden_q {
				testing.expectf(t, !frame_has_text(view, fb), "kind %s UI must not contain approve entry %q", kc.wire_kind, fb)
			}
			for n in view.a11y_tree.nodes {
				for fb in forbidden_q {
					testing.expectf(t, n.name != fb, "kind %s a11y tree must not contain approve node %q", kc.wire_kind, fb)
				}
			}
		} else {
			testing.expect(t, frame_has_text(view, "Handle in Classic"), "must show Handle in Classic button")
			// Zero approve entry points in UI and A11y tree for non-question kinds!
			forbidden_approve := [?]string{"Approve", "Allow once", "Allow for this session", "Submit"}
			for fb in forbidden_approve {
				testing.expectf(t, !frame_has_text(view, fb), "kind %s UI must not contain approve entry %q", kc.wire_kind, fb)
			}
			for n in view.a11y_tree.nodes {
				for fb in forbidden_approve {
					testing.expectf(t, n.name != fb, "kind %s a11y tree must not contain approve node %q", kc.wire_kind, fb)
				}
			}
		}

		// Simplified Chinese check
		view_set_language_pref(view, .Zh_Hans)
		_ = pi_odin_view_frame(view, t_now); t_now += 0.1
		testing.expectf(t, frame_has_text(view, kc.zh_expected), "kind %s must render zh-Hans label %q", kc.wire_kind, kc.zh_expected)
	}

	// Verify Pending (Undo), Sending, and Not_Sent (Retry) states render cleanly in detail view
	view_set_language_pref(view, .En)
	ui.shell_set_inbox_selected_id(&view.shell, "req_k_4")
	view_start_inbox_decline(view, "req_k_4")
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	testing.expect(t, frame_has_text(view, "Declining in 5 seconds"), "detail must show Pending state")
	testing.expect(t, frame_has_text(view, "Undo"), "detail must show Undo button while Pending")

	pi_odin_view_transport_closed(view, 1006)
	ui.shell_flush_pending_decline(&view.shell, &view.store)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	testing.expect(t, frame_has_text(view, "Not sent"), "detail must show Not_Sent state")
	testing.expect(t, frame_has_text(view, "Retry"), "detail must show Retry button while Not_Sent")

	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	view_retry_inbox_decline(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	testing.expect(t, frame_has_text(view, "Declining request…"), "detail must show Sending state")

	// History tab: selection, J/K navigation, and Open conversation target that item's own session
	inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List))
	defer delete(inb_sub)
	inb_repl := strings.concatenate({`"subId": "`, inb_sub, `"`})
	defer delete(inb_repl)
	inb_fx, _ := strings.replace_all(string(SHARED_FIXTURE_INBOX_LIST), `"subId": "s2"`, inb_repl)
	defer delete(inb_fx)
	pi_odin_view_transport_recv(view, raw_data(inb_fx), c.size_t(len(inb_fx)), true)
	// Also make sure sessions from fixture exist so select_session_by_id can route them cleanly
	sess_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Sessions_List))
	defer delete(sess_sub)
	sess_repl := strings.concatenate({`"subId": "`, sess_sub, `"`})
	defer delete(sess_repl)
	sess_fx, _ := strings.replace_all(string(SHARED_FIXTURE_SESSIONS_LIST), `"subId": "s1"`, sess_repl)
	defer delete(sess_fx)
	pi_odin_view_transport_recv(view, raw_data(sess_fx), c.size_t(len(sess_fx)), true)
	view.shell.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&view.shell, "req_hist_approved")
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	testing.expect(t, frame_has_text(view, "Run integration tests?"), "history detail must show selected item title")

	// J moves to second history item (`req_hist_rejected`, session `ses_ungrouped`)
	key_j := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .J)}
	testing.expect(t, pi_odin_view_key(view, &key_j), "J in history tab must navigate")
	testing.expect_value(t, view.shell.inbox_selected_id, "req_hist_rejected")
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	testing.expect(t, frame_has_text(view, "Grant Admin access to workspace"), "second history item detail must render")

	// Click "Open in session" -> must navigate to `ses_ungrouped` (NOT `ses_alpha_1`)!
	oc_rect: ui.Rect
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched == view.shell.ui.frame_index && b.text == "Open in session" {
			oc_rect = b.rect
			break
		}
	}
	testing.expect(t, ui.rect_w(oc_rect) > 10.0, "Open in session button must be visible for history item with session_id")
	for s in mock.page_sends do delete(s)
	clear(&mock.page_sends)
	click_at(view, (oc_rect.x0 + oc_rect.x1) * 0.5, (oc_rect.y0 + oc_rect.y1) * 0.5, t_now)
	testing.expect_value(t, view.store.active_session_id, "ses_ungrouped")
	testing.expect(t, strings.contains(view.store.route, "/at/w/ses_ungrouped"), "Open in session must target that history item's own session")

	// K navigates back to first history item
	pi_odin_view_page_message(view, string_to_str(route))
	view.shell.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&view.shell, "req_hist_rejected")
	key_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .K)}
	testing.expect(t, pi_odin_view_key(view, &key_k), "K in history tab must navigate up")
	testing.expect_value(t, view.shell.inbox_selected_id, "req_hist_approved")
}

// ============================================================================
// 24. S1-C2/C3/C4: Classic Fallback Cards (Appendix B), Honest Chat & Menu Actions
// ============================================================================

@(test)
test_c2_c3_c4_classic_fallback_cards_and_honest_actions :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_transport_open(view)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	tr_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries), context.temp_allocator)
	tr_frame, _ := strings.replace(string(SHARED_FIXTURE_TRANSCRIPT_ENTRIES), `"subId": "s3"`, fmt.tprintf(`"subId": "%s"`, tr_sub), 1, context.temp_allocator)
	pi_odin_view_transport_recv(view, raw_data(tr_frame), c.size_t(len(tr_frame)), true)

	sess_route := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(sess_route))

	find_box_rect :: proc(v: ^View, label: string) -> (r: ui.Rect, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == label || b.aria.label == label {
				return b.rect, true
			}
		}
		return {}, false
	}

	clear_page_sends :: proc(m: ^Mock_Host_State) {
		for s in m.page_sends do delete(s)
		clear(&m.page_sends)
	}

	t_now: f64 = 1.0

	// 1. Verify every Coding fallback pane emits `navigate` (exact Appendix B URL) followed by `toggle`.
	Pane_Case :: struct {
		kind:     ui.Pane_Kind,
		expected: string,
	}
	pane_cases := [?]Pane_Case{
		{.Changes, "/at/w/ses_alpha_1/-/~side/pi.vcs.changes?app=pi.coding.app"},
		{.Files, "/at/w/ses_alpha_1/-/~side/pi.files.pane?app=pi.coding.app"},
		{.Terminals, "/at/w/ses_alpha_1/-/~side/pi.terminals.pane?app=pi.coding.app"},
		{.Session_Info, "/at/w/ses_alpha_1/-/~side/pi.debug.session-info?app=pi.coding.app"},
		{.Session_Settings, "/at/w/ses_alpha_1/-/~side/pi.coding.session-settings?app=pi.coding.app"},
		{.Markdown, "/at/w/ses_alpha_1?app=pi.coding.app"},
		{.Canvas, "/at/w/ses_alpha_1?app=pi.coding.app"},
		{.Html_Widget, "/at/w/ses_alpha_1?app=pi.coding.app"},
		{.Summary, "/at/w/ses_alpha_1?app=pi.coding.app"},
	}

	for pc in pane_cases {
		pi_odin_view_page_message(view, string_to_str(sess_route))
		ui.panes_set_single_group(&view.shell.panes, {pc.kind}, pc.kind)
		sync_subscriptions(view)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, t_now); t_now += 0.1

		br, found := find_box_rect(view, "Open in Classic")
		testing.expectf(t, found, "pane %v must render Open in Classic button", pc.kind)
		if !found do continue

		clear_page_sends(&mock)
		click_at(view, (br.x0 + br.x1) * 0.5, (br.y0 + br.y1) * 0.5, t_now); t_now += 0.1
		nav_idx, tog_idx := -1, -1
		for msg, mi in mock.page_sends {
			if strings.contains(msg, `"type":"navigate"`) && strings.contains(msg, pc.expected) && nav_idx < 0 do nav_idx = mi
			if msg == `{"type":"toggle"}` && tog_idx < 0 do tog_idx = mi
		}
		testing.expectf(t, nav_idx >= 0 && tog_idx > nav_idx, "pane %v must emit navigate(%q) then toggle, got %v", pc.kind, pc.expected, mock.page_sends)
	}

	// 2. Plugins page renders Classic fallback card targeting `/?app=pi.chrome.plugins` and has NO toggle/Apply controls.
	plug_route := `{"type":"route","entry":"/?app=pi.chrome.plugins"}`
	pi_odin_view_page_message(view, string_to_str(plug_route))
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	for n in view.a11y_tree.nodes {
		testing.expect(t, !strings.contains(n.name, "Apply"), "Plugins page must have no Apply entry in a11y tree")
	}
	pbr, pfound := find_box_rect(view, "Open in Classic")
	testing.expect(t, pfound, "Plugins page must render Open in Classic button")
	clear_page_sends(&mock)
	click_at(view, (pbr.x0 + pbr.x1) * 0.5, (pbr.y0 + pbr.y1) * 0.5, t_now); t_now += 0.1
	testing.expect(t, len(mock.page_sends) >= 2 && strings.contains(mock.page_sends[0], `/?app=pi.chrome.plugins`) && mock.page_sends[1] == `{"type":"toggle"}`, "Plugins fallback must navigate then toggle")

	// 3. Start page "Show me around" opens `/?app=pi.onboarding.app` in Classic mode.
	start_route := `{"type":"route","entry":"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(start_route))
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1
	ar, afound := find_box_rect(view, "Show me around")
	testing.expect(t, afound, "Start page must render Show me around button")
	clear_page_sends(&mock)
	click_at(view, (ar.x0 + ar.x1) * 0.5, (ar.y0 + ar.y1) * 0.5, t_now); t_now += 0.1
	testing.expect(t, len(mock.page_sends) >= 2 && strings.contains(mock.page_sends[0], `/?app=pi.onboarding.app`) && mock.page_sends[1] == `{"type":"toggle"}`, "Show me around must open onboarding in Classic")

	// 4. Chat Copy writes clipboard, Quote inserts into Composer, Share opens session in Classic.
	pi_odin_view_page_message(view, string_to_str(sess_route))
	ui.panes_set_single_group(&view.shell.panes, {.Chat}, .Chat)
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.1

	if cpr, ok := find_box_rect(view, "Copy"); ok {
		click_at(view, (cpr.x0 + cpr.x1) * 0.5, (cpr.y0 + cpr.y1) * 0.5, t_now); t_now += 0.1
		testing.expect(t, len(mock.clipboard) > 0, "Chat Copy button must write assistant message to clipboard")
	} else {
		testing.expect(t, false, "Chat assistant entry must render Copy button")
	}

	if qtr, ok := find_box_rect(view, "Quote"); ok {
		click_at(view, (qtr.x0 + qtr.x1) * 0.5, (qtr.y0 + qtr.y1) * 0.5, t_now); t_now += 0.1
		testing.expect(t, strings.has_prefix(ime.text_buffer_string(&view.shell.composer), "> "), "Chat Quote button must insert quoted text into Composer")
	} else {
		testing.expect(t, false, "Chat assistant entry must render Quote button")
	}

	if shr, ok := find_box_rect(view, "Share"); ok {
		clear_page_sends(&mock)
		click_at(view, (shr.x0 + shr.x1) * 0.5, (shr.y0 + shr.y1) * 0.5, t_now); t_now += 0.1
		testing.expect(t, len(mock.page_sends) >= 2 && strings.contains(mock.page_sends[0], "/at/w/ses_alpha_1") && mock.page_sends[1] == `{"type":"toggle"}`, "Chat Share must open session in Classic")
	} else {
		testing.expect(t, false, "Chat dock must render Share button for active session")
	}

	// 5. Split menu `Close pane` closes the active tab (B7); when right group has a single tab it collapses the split, and static view settles to zero idle frames.
	ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Files}, .Files, 0.462, 1)
	testing.expect_value(t, ui.panes_group_count(&view.shell.panes), 2)
	view.shell.menu.in_coding = true
	view.shell.menu.can_zoom_pane = true
	view.shell.menu.can_close_pane = true
	ui.menu_open_quick(&view.shell.menu, {200, 120}, 1440, 900, t_now, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n, false)
	testing.expect(t, ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, t_now, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n), "Sub_Split must expand")
	close_idx := -1
	for it, i in view.shell.menu.levels[1].items {
		if it.action.kind == .Close_Active_Pane {
			close_idx = i
			break
		}
	}
	testing.expect(t, close_idx >= 0, "Sub_Split must contain Close_Active_Pane action")
	if close_idx >= 0 {
		lvl1 := view.shell.menu.levels[1].rect
		cy := ui.menu_item_center_y(&view.shell.menu, 1, close_idx)
		click_at(view, (lvl1.x0 + lvl1.x1) * 0.5, cy, t_now); t_now += 0.2
		testing.expect_value(t, ui.panes_group_count(&view.shell.panes), 1)
	}

	// Settle all toasts / animations and confirm zero idle frames.
	_ = pi_odin_view_frame(view, t_now + 0.1)
	_ = pi_odin_view_frame(view, t_now + 4.0)
	testing.expect(t, !pi_odin_view_frame(view, t_now + 4.2), "static view must not request idle frames")
}

// ============================================================================
// S1-D1: Session switch clears stale transcript/run/error, filters by subId,
//        and distinguishes loading / failed / offline / empty states.
// ============================================================================

@(test)
test_d1_session_switch_isolation_and_states :: proc(t: ^testing.T) {
	setup_ab :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View, string) {
		cb := make_mock_callbacks(mock)
		eng := engine_create(cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)

		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_a","title":"Session A","run":"busy","updatedAt":1766563200000,"mainConversation":"c_a"},{"id":"ses_b","title":"Session B","run":"idle","updatedAt":1766563100000,"mainConversation":"c_b"}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
		route_a := `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_a))
		sub_a := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
		snap_a := strings.concatenate({`{"kind":"snap","subId":"`, sub_a, `","topic":"transcript.entries","data":{"session":"ses_a","conversation":"c_a","run":"busy","entries":[{"id":"ea1","role":"user","text":"Secret from A","createdAt":1766563200000}]}}`})
		defer delete(snap_a)
		pi_odin_view_transport_recv(view, raw_data(snap_a), c.size_t(len(snap_a)), true)
		_ = pi_odin_view_frame(view, 1.0)
		return eng, view, sub_a
	}

	has_rendered_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) || strings.contains(b.aria.label, needle) {
				return true
			}
		}
		return false
	}

	has_stop_button :: proc(v: ^View) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.a11y_id == a11y.NODE_BTN_STOP do return true
		}
		return false
	}

	// 1. A -> B while B snapshot has not arrived yet: A's message & Stop must be gone, Loading shown (not empty start hint).
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, sub_a := setup_ab(&mock)
		defer delete(sub_a)
		defer engine_destroy(eng)
		defer view_destroy(view)

		testing.expect(t, has_rendered_text(view, "Secret from A"), "precondition: A renders its message")
		testing.expect(t, has_stop_button(view), "precondition: A renders Stop while busy")

		route_b := `{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_b))
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, len(view.store.transcript_entries), 0)
		testing.expect_value(t, view.store.transcript_run, proto.Run_State.Idle)
		testing.expect(t, !has_rendered_text(view, "Secret from A"), "B must not show A's message before B's snapshot arrives")
		testing.expect(t, !has_stop_button(view), "B must not show A's Stop button before B's snapshot arrives")
		testing.expect(t, !has_rendered_text(view, "Select a session on the left"), "loading state must not show empty start hint")

		// 2. Late snap & ops from A's old subId must be ignored while viewing B.
		late_snap_a := strings.concatenate({`{"kind":"snap","subId":"`, sub_a, `","topic":"transcript.entries","data":{"session":"ses_a","conversation":"c_a","run":"busy","entries":[{"id":"ea2","role":"assistant","text":"Late reply from A","createdAt":1766563250000}]}}`})
		defer delete(late_snap_a)
		pi_odin_view_transport_recv(view, raw_data(late_snap_a), c.size_t(len(late_snap_a)), true)
		late_ops_a := strings.concatenate({`{"kind":"ops","subId":"`, sub_a, `","ops":[{"op":"upsert_entry","entry":{"id":"ea3","role":"assistant","text":"Late op from A"}},{"op":"set_run","run":"busy"}]}`})
		defer delete(late_ops_a)
		pi_odin_view_transport_recv(view, raw_data(late_ops_a), c.size_t(len(late_ops_a)), true)
		_ = pi_odin_view_frame(view, 1.2)

		testing.expect_value(t, len(view.store.transcript_entries), 0)
		testing.expect_value(t, view.store.transcript_run, proto.Run_State.Idle)
		testing.expect(t, !has_rendered_text(view, "Late reply from A"), "late snap from A must not overwrite B")
		testing.expect(t, !has_rendered_text(view, "Late op from A"), "late ops from A must not overwrite B")
		testing.expect(t, !has_stop_button(view), "late busy op from A must not show Stop on B")

		// 3. Empty snapshot for B's current subId -> now shows empty start hint.
		sub_b := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
		defer delete(sub_b)
		empty_snap_b := strings.concatenate({`{"kind":"snap","subId":"`, sub_b, `","topic":"transcript.entries","data":{"session":"ses_b","conversation":"c_b","run":"idle","entries":[]}}`})
		defer delete(empty_snap_b)
		pi_odin_view_transport_recv(view, raw_data(empty_snap_b), c.size_t(len(empty_snap_b)), true)
		_ = pi_odin_view_frame(view, 1.3)
		testing.expect(t, has_rendered_text(view, "Select a session on the left"), "loaded empty session B must show start hint")
	}

	// 4. A -> B when B subscription fails: B shows error + Retry button (not A's content, not start hint), Retry resubscribes.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, sub_a := setup_ab(&mock)
		defer delete(sub_a)
		defer engine_destroy(eng)
		defer view_destroy(view)

		route_b := `{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_b))
		sub_b := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
		defer delete(sub_b)

		err_b := strings.concatenate({`{"kind":"error","subId":"`, sub_b, `","code":"internal","message":"session B unavailable"}`})
		defer delete(err_b)
		pi_odin_view_transport_recv(view, raw_data(err_b), c.size_t(len(err_b)), true)
		_ = pi_odin_view_frame(view, 1.2)

		testing.expect_value(t, len(view.store.transcript_entries), 0)
		testing.expect(t, !has_rendered_text(view, "Secret from A"), "failed B must not show A's messages")
		testing.expect(t, !has_stop_button(view), "failed B must not show Stop")
		testing.expect(t, has_rendered_text(view, "session B unavailable"), "failed B must display load failure reason")
		testing.expect(t, has_rendered_text(view, "Retry"), "failed B must offer a Retry button")
		testing.expect(t, !has_rendered_text(view, "Select a session on the left"), "failed B must not show empty start hint")

		// Clicking Retry resubscribes to ses_b.
		retry_rect: ui.Rect
		found_retry := false
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched != view.shell.ui.frame_index do continue
			if b.text == "Retry" {
				retry_rect = b.rect
				found_retry = true
				break
			}
		}
		testing.expect(t, found_retry, "Retry button must exist")
		if found_retry {
			for s in mock.transport_sends do delete(s)
			clear(&mock.transport_sends)
			click_at(view, (retry_rect.x0 + retry_rect.x1) * 0.5, (retry_rect.y0 + retry_rect.y1) * 0.5, 1.3)
			resub := false
			for m in mock.transport_sends {
				if strings.contains(m, `"topic":"transcript.entries"`) && strings.contains(m, `"session":"ses_b"`) {
					resub = true
				}
			}
			testing.expect(t, resub, "clicking Retry must resubscribe to ses_b")
		}
	}

	// 5. A -> B while offline: clears A's messages & Stop, shows Not connected (not empty start hint).
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, sub_a := setup_ab(&mock)
		defer delete(sub_a)
		defer engine_destroy(eng)
		defer view_destroy(view)

		pi_odin_view_transport_closed(view, 1006)
		// Switch to ses_b via session list a11y action while offline
		b_node := ui.shell_a11y_id_for_session(&view.shell, "ses_b")
		pi_odin_view_a11y_action(view, b_node, c.int32_t(a11y.Action_Kind.Press))
		_ = pi_odin_view_frame(view, 1.4)

		testing.expect_value(t, view.store.active_session_id, "ses_b")
		testing.expect_value(t, len(view.store.transcript_entries), 0)
		testing.expect_value(t, view.store.transcript_run, proto.Run_State.Idle)
		testing.expect(t, !has_rendered_text(view, "Secret from A"), "offline switch to B must clear A's messages")
		testing.expect(t, !has_stop_button(view), "offline switch to B must clear A's Stop button")
		testing.expect(t, has_rendered_text(view, "Not connected"), "offline session view must show Not connected")
		testing.expect(t, !has_rendered_text(view, "Select a session on the left"), "offline session view must not show empty start hint")
	}
}

// ============================================================================
// S1-D2: Per-target Composer drafts with cursor restoration, IME cancellation,
//        and ordered put-back before existing text on send failure.
// ============================================================================

@(test)
test_d2_per_target_composer_drafts_and_ordered_put_back :: proc(t: ^testing.T) {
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
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"}],"rows":[{"id":"ses_a","title":"A","run":"idle","updatedAt":1766563200000},{"id":"ses_b","title":"B","run":"idle","updatedAt":1766563100000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

	route_a := `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`
	route_b := `{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`
	route_new_root := `{"type":"route","entry":"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app"}`
	route_new_proj := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app"}`

	// 1. Write draft in A, move cursor to middle, start IME composition -> switch to B:
	//    B must be empty and IME composition cancelled; switch back to A -> text & cursor restored!
	pi_odin_view_page_message(view, string_to_str(route_a))
	_ = pi_odin_view_frame(view, 1.0)
	view_insert_text(view, "hello world")
	ime.text_buffer_move_left(&view.shell.composer, false)
	ime.text_buffer_move_left(&view.shell.composer, false) // cursor at "hello wor|ld" (byte 9)
	testing.expect_value(t, view.shell.composer.cursor, 9)
	view_set_ime_composition(view, "nihao", 5, 0)
	testing.expect(t, view.shell.ime_comp.active, "precondition: IME composition active")

	pi_odin_view_page_message(view, string_to_str(route_b))
	_ = pi_odin_view_frame(view, 1.1)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
	testing.expect(t, !view.shell.ime_comp.active, "switching sessions must cancel active IME composition")

	// Write a separate draft in B, then switch back to A -> A restores its text and cursor!
	view_insert_text(view, "draft in B")
	pi_odin_view_page_message(view, string_to_str(route_a))
	_ = pi_odin_view_frame(view, 1.2)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "hello world")
	testing.expect_value(t, view.shell.composer.cursor, 9)

	// Switch back to B -> B still has its own draft!
	pi_odin_view_page_message(view, string_to_str(route_b))
	_ = pi_odin_view_frame(view, 1.3)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft in B")

	// 2. New-session drafts are scoped per workspace (root vs proj_a) and isolated from sessions.
	pi_odin_view_page_message(view, string_to_str(route_new_root))
	_ = pi_odin_view_frame(view, 1.4)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
	view_insert_text(view, "root start draft")

	pi_odin_view_page_message(view, string_to_str(route_new_proj))
	_ = pi_odin_view_frame(view, 1.5)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
	view_insert_text(view, "proj_a start draft")

	pi_odin_view_page_message(view, string_to_str(route_new_root))
	_ = pi_odin_view_frame(view, 1.6)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "root start draft")

	// 3. Send two messages in A, type more text in A, switch to B, fail #2 then #1 (out of order):
	//    B's draft must stay untouched; A's draft must become "first\nsecond\ncurrent in A"!
	pi_odin_view_page_message(view, string_to_str(route_a))
	_ = pi_odin_view_frame(view, 1.7)
	ime.text_buffer_clear(&view.shell.composer)
	view_insert_text(view, "first")
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
	cid1 := strings.clone(proto.last_pending_call_id(&view.store))
	defer delete(cid1)

	view_insert_text(view, "second")
	pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
	cid2 := strings.clone(proto.last_pending_call_id(&view.store))
	defer delete(cid2)

	view_insert_text(view, "current in A")

	pi_odin_view_page_message(view, string_to_str(route_b))
	_ = pi_odin_view_frame(view, 1.8)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft in B")

	// Return errors out of order: cid2 first, then cid1.
	err2 := strings.concatenate({`{"kind":"error","callId":"`, cid2, `","code":"internal","message":"fail2"}`})
	defer delete(err2)
	pi_odin_view_transport_recv(view, raw_data(err2), c.size_t(len(err2)), true)
	err1 := strings.concatenate({`{"kind":"error","callId":"`, cid1, `","code":"internal","message":"fail1"}`})
	defer delete(err1)
	pi_odin_view_transport_recv(view, raw_data(err1), c.size_t(len(err1)), true)

	// B must remain completely untouched!
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft in B")

	// Switch back to A -> failed sends prepended on their own lines in send order before "current in A"!
	pi_odin_view_page_message(view, string_to_str(route_a))
	_ = pi_odin_view_frame(view, 1.9)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "first\nsecond\ncurrent in A")
}

// ============================================================================
// S1-D3: Leaving ~new before sessions.create completes must NOT hijack route,
//        active session, or transcript subscription.
// ============================================================================

@(test)
test_d3_session_created_after_leaving_start_page_does_not_hijack :: proc(t: ^testing.T) {
	setup_start :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View, string) {
		cb := make_mock_callbacks(mock)
		eng := engine_create(cb)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_transport_open(view)

		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"},{"id":"proj_b","name":"Beta"}],"rows":[{"id":"ses_existing","title":"Existing","run":"idle","updatedAt":1766563200000,"mainConversation":"c_ex"}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

		// Open ~new/proj_a and submit first message
		route_new_a := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_new_a))
		_ = pi_odin_view_frame(view, 1.0)
		view_insert_text(view, "create me")
		pi_odin_view_a11y_action(view, a11y.NODE_BTN_SEND, c.int32_t(a11y.Action_Kind.Press))
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		return eng, view, cid
	}

	// Case 1: User switches to an existing session before sessions.create resolves -> route, active session, sub unchanged!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, cid := setup_start(&mock)
		defer delete(cid)
		defer engine_destroy(eng)
		defer view_destroy(view)

		route_ex := `{"type":"route","entry":"/at/w/ses_existing?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_ex))
		_ = pi_odin_view_frame(view, 1.1)

		orig_route := strings.clone(view.store.route)
		defer delete(orig_route)
		orig_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
		defer delete(orig_sub)

		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_1","route":"/at/w/ses_new_1?app=pi.coding.app"}}`})
		defer delete(res)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)

		testing.expect_value(t, view.store.route, orig_route)
		testing.expect_value(t, view.store.active_session_id, "ses_existing")
		testing.expect_value(t, proto.store_topic_sub_id(&view.store, .Transcript_Entries), orig_sub)
		testing.expect_value(t, len(mock.page_sends), 0)
		testing.expect_value(t, len(mock.transport_sends), 0)
	}

	// Case 2: User switches to a different ~new workspace (~new/proj_b) before result arrives -> no hijack!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, cid := setup_start(&mock)
		defer delete(cid)
		defer engine_destroy(eng)
		defer view_destroy(view)

		route_new_b := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_b?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_new_b))
		_ = pi_odin_view_frame(view, 1.1)

		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_2","route":"/at/w/ses_new_2?app=pi.coding.app"}}`})
		defer delete(res)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)

		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Start_Project)
		testing.expect_value(t, proto.extract_new_session_project_id(view.store.route, view.store.root_workspace), "proj_b")
		testing.expect_value(t, len(mock.page_sends), 0)
		testing.expect_value(t, len(mock.transport_sends), 0)
	}

	// Case 3: User stays on ~new/proj_a when result arrives -> navigates and subscribes to the newly created session!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, view, cid := setup_start(&mock)
		defer delete(cid)
		defer engine_destroy(eng)
		defer view_destroy(view)

		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_3","route":"/at/w/ses_new_3?app=pi.coding.app"}}`})
		defer delete(res)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)

		testing.expect_value(t, view.store.active_session_id, "ses_new_3")
		nav_sent := false
		for m in mock.page_sends {
			if strings.contains(m, `"type":"navigate"`) && strings.contains(m, "/at/w/ses_new_3") {
				nav_sent = true
			}
		}
		testing.expect(t, nav_sent, "staying on initiating start page must navigate to newly created session")
		sub_sent := false
		for m in mock.transport_sends {
			if strings.contains(m, `"topic":"transcript.entries"`) && strings.contains(m, `"session":"ses_new_3"`) {
				sub_sent = true
			}
		}
		testing.expect(t, sub_sent, "staying on initiating start page must subscribe to newly created session")
	}
}

// ============================================================================
// S1-D4: Inbox inline Decline button stays present across pointer move/down/up
//        inside the row card and triggers delayed decline via real pointer events.
// ============================================================================

@(test)
test_d4_inbox_inline_decline_via_pointer_events :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_transport_open(view)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_INBOX_LIST), c.size_t(len(SHARED_FIXTURE_INBOX_LIST)), true)
	inbox_route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(inbox_route))

	t_now: f64 = 1.0
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	// Locate the first waiting card (`req_question_1`, canAnswer: true) and second (`req_elevation_1`, canAnswer: false).
	card_rect: ui.Rect
	found_card := false
	ro_card_rect: ui.Rect
	found_ro_card := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched != view.shell.ui.frame_index do continue
		if b.text == "Select target environment" && b.parent != nil && b.rect.x0 < 600.0 {
			card_rect = b.parent.rect
			found_card = true
		} else if b.text == "Grant Admin access to Alpha Service" && b.parent != nil && b.rect.x0 < 600.0 {
			ro_card_rect = b.parent.rect
			found_ro_card = true
		}
	}
	testing.expect(t, found_card, "must locate answerable inbox waiting card")
	testing.expect(t, found_ro_card, "must locate read-only inbox waiting card")
	if !found_card do return

	find_inline_decline :: proc(v: ^View, card_r: ui.Rect) -> (r: ui.Rect, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == "Decline" &&
			   b.rect.x0 >= card_r.x0 - 1.0 && b.rect.x1 <= card_r.x1 + 1.0 &&
			   b.rect.y0 >= card_r.y0 - 1.0 && b.rect.y1 <= card_r.y1 + 1.0 {
				return b.rect, true
			}
		}
		return {}, false
	}

	// Hovering read-only (`canAnswer: false`) card must NOT reveal an inline Decline button (S4-B B2).
	if found_ro_card {
		mv_ro := Pointer_Event{
			struct_size = size_of(Pointer_Event),
			phase = 0, button = 0,
			x = ro_card_rect.x0 + 24.0,
			y = ro_card_rect.y0 + 18.0,
			timestamp_sec = t_now,
		}
		_ = pi_odin_view_pointer(view, &mv_ro)
		_ = pi_odin_view_frame(view, t_now); t_now += 0.05
		_, ro_found_btn := find_inline_decline(view, ro_card_rect)
		testing.expect(t, !ro_found_btn, "hovering canAnswer=false waiting card must NOT reveal inline Decline button")
	}

	// Step 1: Move pointer onto the answerable card -> advance frame -> inline Decline button appears inside the card.
	mv_card := Pointer_Event{
		struct_size = size_of(Pointer_Event),
		phase = 0, button = 0,
		x = card_rect.x0 + 24.0,
		y = card_rect.y0 + 18.0,
		timestamp_sec = t_now,
	}
	_ = pi_odin_view_pointer(view, &mv_card)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	btn_r, found_btn := find_inline_decline(view, card_rect)
	testing.expect(t, found_btn, "hovering waiting card must reveal inline Decline button")
	if !found_btn do return

	bx := (btn_r.x0 + btn_r.x1) * 0.5
	by := (btn_r.y0 + btn_r.y1) * 0.5

	// Step 2: Move pointer directly onto the inline Decline button -> advance frame -> button MUST stay present!
	mv_btn := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 0, x = bx, y = by, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &mv_btn)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	_, still_there_hover := find_inline_decline(view, card_rect)
	testing.expect(t, still_there_hover, "moving pointer onto inline Decline button must NOT make it disappear")

	// Step 3: Press primary mouse button on Decline -> advance frame -> button stays present while pressed.
	down_btn := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = bx, y = by, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &down_btn)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	_, still_there_down := find_inline_decline(view, card_rect)
	testing.expect(t, still_there_down, "pressing inline Decline button must keep it alive")

	// Step 4: Release primary mouse button -> advance frame -> triggers pending delayed decline for req_question_1!
	up_btn := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = bx, y = by, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &up_btn)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	testing.expect_value(t, ui.shell_inbox_decline_state(&view.shell, "req_question_1"), ui.Inbox_Decline_State.Pending)
}

// ============================================================================
// S1-D5: Global settings targets root workspace; right-clicking session B
//        while active session is A opens session B's settings route.
// ============================================================================

@(test)
test_d5_global_and_session_settings_targets :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_transport_open(view)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_a","title":"Session A","run":"idle","updatedAt":1766563200000},{"id":"ses_b","title":"Session B","run":"idle","updatedAt":1766563100000}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

	route_a := `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_a))
	t_now: f64 = 1.0
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect_value(t, view.store.active_session_id, "ses_a")

	// 1. Global settings via Cmd+, while in ses_a must open /at/w/ws_root/settings (NOT ses_a).
	for s in mock.page_sends do delete(s)
	clear(&mock.page_sends)
	b_settings := ui.shortcut_binding_for(view.store.host_ctx.platform, .Open_Settings)
	cmd_comma := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, b_settings.first.key), modifiers = b_settings.first.mods}
	_ = pi_odin_view_key(view, &cmd_comma)
	testing.expect_value(t, view.store.route, "/at/w/ws_root/settings")

	// Settings fallback card (e.g. Defaults) must also target root workspace /at/w/ws_root/settings.
	view.shell.settings_section = .Defaults
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	has_root_settings_route := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched != view.shell.ui.frame_index do continue
		if b.text == "/at/w/ws_root/settings" {
			has_root_settings_route = true
			break
		}
	}
	testing.expect(t, has_root_settings_route, "Settings Center fallback card must display root workspace settings URL")

	// Close settings back to ses_a.
	esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Escape)}
	_ = pi_odin_view_key(view, &esc)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect_value(t, view.store.active_session_id, "ses_a")

	// 2. While active session is A, right-click session B -> click "Open session settings":
	//    must navigate to /at/w/ses_b/-/~side/pi.coding.session-settings?app=pi.coding.app!
	b_node := ui.shell_a11y_id_for_session(&view.shell, "ses_b")
	b_rect: ui.Rect
	found_b := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched != view.shell.ui.frame_index do continue
		if b.a11y_id == b_node {
			b_rect = b.rect
			found_b = true
			break
		}
	}
	testing.expect(t, found_b, "must find session B row in sidebar")
	if !found_b do return

	rclick := Pointer_Event{
		struct_size = size_of(Pointer_Event),
		phase = 1, button = 2,
		x = (b_rect.x0 + b_rect.x1) * 0.5,
		y = (b_rect.y0 + b_rect.y1) * 0.5,
		timestamp_sec = t_now,
	}
	_ = pi_odin_view_pointer(view, &rclick)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, view.shell.menu.open, "right-clicking session B must open session context menu")

	// Find "Open Session Settings" item in level 0 and click it.
	set_idx := -1
	for it, idx in view.shell.menu.levels[0].items {
		if it.label == "Open Session Settings" {
			set_idx = idx
			break
		}
	}
	testing.expect(t, set_idx >= 0, "session context menu must include Open session settings")
	if set_idx < 0 do return

	for s in mock.page_sends do delete(s)
	clear(&mock.page_sends)
	lvl0 := view.shell.menu.levels[0].rect
	cy := ui.menu_item_center_y(&view.shell.menu, 0, set_idx)
	click_at(view, (lvl0.x0 + lvl0.x1) * 0.5, cy, t_now); t_now += 0.05

	expected_b_settings := "/at/w/ses_b/-/~side/pi.coding.session-settings?app=pi.coding.app"
	testing.expect_value(t, view.store.route, expected_b_settings)
	testing.expect_value(t, view.store.active_session_id, "ses_b")
	nav_b := false
	for msg in mock.page_sends {
		if strings.contains(msg, `"type":"navigate"`) && strings.contains(msg, expected_b_settings) {
			nav_b = true
		}
	}
	testing.expect(t, nav_b, "must emit navigate to session B's session-settings URL")
}

// ============================================================================
// S1-D6: Pane menu visibility and Close Pane behavior across Chat, Right Pane,
//        and Home routes.
// ============================================================================

@(test)
test_d6_pane_menu_visibility_and_close_right_pane :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	has_submenu :: proc(m: ^ui.Menu_State, sub: ui.Menu_Submenu_Id) -> bool {
		return ui.menu_find_submenu_idx(m, 0, sub) >= 0
	}
	has_action_in_lvl1 :: proc(m: ^ui.Menu_State, kind: ui.Menu_Action_Kind) -> (idx: int) {
		if !m.levels[1].open do return -1
		for it, i in m.levels[1].items {
			if it.action.kind == kind do return i
		}
		return -1
	}

	t_now: f64 = 1.0

	// 1. Home route: pane menu items (Split pane / Zoom / Close) must NOT appear at all.
	home_route := `{"type":"route","entry":"/?app=pi.home.app"}`
	pi_odin_view_page_message(view, string_to_str(home_route))
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	rclick_home := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 500, y = 400, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &rclick_home)
	testing.expect(t, view.shell.menu.open, "right-click on Home opens quick menu")
	testing.expect(t, !has_submenu(&view.shell.menu, .Sub_Split), "Split pane submenu must NOT appear on Home")
	_ = ui.menu_close(&view.shell.menu)

	// 2. Coding route, Right Pane focused with multiple tabs (Changes, Files, Terminals):
	//    Close the pane closes ONLY the active tab (B7); closing the last tab in group 1 collapses the split.
	coding_route := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(coding_route))
	ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 1)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	tabs_before := view.shell.panes.groups[1].tab_count
	testing.expect(t, tabs_before >= 2, "precondition: right pane has multiple tabs")

	rclick_right := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 1000, y = 400, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &rclick_right)
	testing.expect(t, has_submenu(&view.shell.menu, .Sub_Split), "Split pane submenu must appear on Coding")
	testing.expect(t, ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, t_now, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n), "Sub_Split must expand on Coding")
	testing.expect(t, has_action_in_lvl1(&view.shell.menu, .Toggle_Zoom_Pane) >= 0, "Zoom must appear when split")
	close_idx := has_action_in_lvl1(&view.shell.menu, .Close_Active_Pane)
	testing.expect(t, close_idx >= 0, "Close pane must appear when active tab is closable")
	if close_idx >= 0 {
		lvl1 := view.shell.menu.levels[1].rect
		cy := ui.menu_item_center_y(&view.shell.menu, 1, close_idx)
		click_at(view, (lvl1.x0 + lvl1.x1) * 0.5, cy, t_now); t_now += 0.05
		testing.expect_value(t, ui.panes_group_count(&view.shell.panes), 2)
		testing.expect_value(t, view.shell.panes.groups[1].tab_count, tabs_before - 1)
	}

	// Close remaining tabs in group 1 until it collapses to single pane.
	for ui.panes_group_count(&view.shell.panes) == 2 {
		_ = ui.panes_close_active_tab(&view.shell.panes, ui.shell_panes_visible(&view.shell, &view.store))
	}
	testing.expect_value(t, ui.panes_group_count(&view.shell.panes), 1)
	testing.expect_value(t, view.shell.panes.active_group, 0)

	// 3. Coding route, Chat only (single group): Close pane must NOT appear (Chat cannot be closed).
	rclick_chat_single := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 500, y = 400, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &rclick_chat_single)
	testing.expect(t, ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, t_now, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n), "Sub_Split must expand when single pane")
	testing.expect(t, has_action_in_lvl1(&view.shell.menu, .Close_Active_Pane) < 0, "Close pane must NOT appear when active tab is Chat")
	_ = ui.menu_close(&view.shell.menu)

	// 4. Coding route, split again and focused on Chat (active_group == 0): Chat is unclosable so Close pane must NOT appear (B7)!
	ui.panes_open_tab(&view.shell.panes, .Files)
	view.shell.panes.active_group = 0
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	rclick_chat_split := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = 420, y = 400, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(view, &rclick_chat_split)
	testing.expect(t, ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, t_now, view.shell.theme.id, view.shell.backdrop, false, &view.shell.catalog, &view.shell.i18n), "Sub_Split must expand from Chat")
	testing.expect(t, has_action_in_lvl1(&view.shell.menu, .Close_Active_Pane) < 0, "Close pane must NOT appear when active tab is Chat even when split")
	_ = ui.menu_close(&view.shell.menu)
}

// ============================================================================
// S1-D7: Composer horizontal scroll keeps caret & IME popup inside input box,
//        click-to-position accounts for scroll_x, and Quote starts on a new line.
// ============================================================================

@(test)
test_d7_composer_horizontal_scroll_ime_and_quote_newline :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 960, height = 700, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)
	pi_odin_view_focus(view, true)
	pi_odin_view_transport_open(view)

	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	tr_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries), context.temp_allocator)
	tr_frame, _ := strings.replace(string(SHARED_FIXTURE_TRANSCRIPT_ENTRIES), `"subId": "s3"`, fmt.tprintf(`"subId": "%s"`, tr_sub), 1, context.temp_allocator)
	pi_odin_view_transport_recv(view, raw_data(tr_frame), c.size_t(len(tr_frame)), true)
	route := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route))

	t_now: f64 = 1.0
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	// 1. Insert very long text exceeding composer width -> caret & IME rect must stay strictly inside input box!
	long_txt := strings.repeat("abcdefghij0123456789 ", 12, context.temp_allocator)
	view_insert_text(view, long_txt)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	ed_r := view.shell.composer_text_rect
	testing.expect(t, ui.rect_w(ed_r) > 50.0, "composer text rect must have valid width")
	testing.expect(t, view.shell.live_caret.x >= ed_r.x0 && view.shell.live_caret.x <= ed_r.x1, "caret X for long text must remain inside composer input rect")

	// 2. Active CJK IME preedit at the end of long text -> IME candidate rect must remain inside composer input rect!
	view_set_ime_composition(view, "中文输入法测试词组", 9, 0)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, view.shell.live_caret.x >= ed_r.x0 && view.shell.live_caret.x <= ed_r.x1, "IME candidate rect X must remain inside composer input rect")
	view_commit_ime_text(view, "完成")
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	// 3. Click near the left edge of the scrolled input -> cursor must land on an interior character (scroll_x accounted for), NOT byte 0!
	click_x := ed_r.x0 + 12.0
	click_y := (ed_r.y0 + ed_r.y1) * 0.5
	click_at(view, click_x, click_y, t_now); t_now += 0.05
	testing.expect(t, view.shell.composer.cursor > 10 && view.shell.composer.cursor < len(view.shell.composer.data), "clicking scrolled input must map X + scroll_x to interior cursor offset")

	// 4. Quote button with existing text "abc" must start quote on a new line ("abc\n> ..."), not "abc> ...".
	ime.text_buffer_clear(&view.shell.composer)
	view_insert_text(view, "abc")
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	qt_rect: ui.Rect
	found_qt := false
	for _, b in view.shell.ui.box_cache {
		if b.last_frame_touched != view.shell.ui.frame_index do continue
		if b.aria.label == "Quote" {
			qt_rect = b.rect
			found_qt = true
			break
		}
	}
	testing.expect(t, found_qt, "assistant message must render Quote button")
	if found_qt {
		click_at(view, (qt_rect.x0 + qt_rect.x1) * 0.5, (qt_rect.y0 + qt_rect.y1) * 0.5, t_now); t_now += 0.05
		got := ime.text_buffer_string(&view.shell.composer)
		testing.expect(t, strings.has_prefix(got, "abc\n> "), "Quote after existing text must start on a new line")
	}

	// Settle and verify zero idle frames.
	_ = pi_odin_view_frame(view, t_now + 0.2)
	_ = pi_odin_view_frame(view, t_now + 4.0)
	testing.expect(t, !pi_odin_view_frame(view, t_now + 4.2), "scrolled composer must settle to zero idle frames")
}

// ============================================================================
// S1-D8 & S1-D9 & S1-D10: Tool status localization, unknown inbox kind,
//   answered question history, disabled Prev/Next at ends, honest Inbox states,
//   and Not Connected feedback before hello on Cmd+N / Cmd+,.
// ============================================================================

@(test)
test_d8_d9_d10_labels_inbox_states_and_pre_hello_shortcuts :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	has_text :: proc(v: ^View, exact: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == exact do return true
		}
		return false
	}

	find_box_by_aria :: proc(v: ^View, label: string) -> ^ui.UI_Box {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.aria.label == label do return b
		}
		return nil
	}

	t_now: f64 = 1.0

	// --- D10: Before hello, Cmd+N and Cmd+, must surface "Not connected" toast ---
	b_new := ui.shortcut_binding_for(view.store.host_ctx.platform, .New_Session)
	cmd_n := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, b_new.first.key), modifiers = b_new.first.mods}
	_ = pi_odin_view_key(view, &cmd_n)
	testing.expect_value(t, view.shell.toast_msg, "Not connected")

	view.shell.toast_active = false
	if len(view.shell.toast_msg) > 0 {
		delete(view.shell.toast_msg)
		view.shell.toast_msg = ""
	}
	b_settings := ui.shortcut_binding_for(view.store.host_ctx.platform, .Open_Settings)
	cmd_comma := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, b_settings.first.key), modifiers = b_settings.first.mods}
	_ = pi_odin_view_key(view, &cmd_comma)
	testing.expect_value(t, view.shell.toast_msg, "Not connected")

	// --- D9: Inbox states (Not connected -> Loading -> Empty waiting vs Empty history) ---
	inbox_route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(inbox_route))
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, !has_text(view, "All caught up"), "disconnected Inbox must NOT claim All caught up")
	testing.expect(t, has_text(view, "Not connected"), "disconnected Inbox must show Not connected")

	// Connect + hello, before inbox.list snapshot arrives -> Loading (NOT All caught up)
	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, !has_text(view, "All caught up"), "loading Inbox before snapshot must NOT claim All caught up")
	testing.expect(t, has_text(view, "Loading…"), "loading Inbox must show Loading…")

	// Empty inbox snapshot arrives -> Waiting says "All caught up", History uses its own empty text!
	empty_inbox := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":0,"waiting":[],"history":[]}}`
	pi_odin_view_transport_recv(view, raw_data(empty_inbox), c.size_t(len(empty_inbox)), true)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, has_text(view, "All caught up"), "loaded empty waiting Inbox must show All caught up")

	view.shell.inbox_history_tab = true
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, !has_text(view, "All caught up"), "empty Inbox History must NOT reuse All caught up")

	// --- D8: Unknown request kind, Answered question history, Prev/Next disabled at ends ---
	custom_inbox := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"r1","sessionId":"s1","sessionTitle":"S1","kind":"pi.future.custom_thingy","title":"Future request","summary":"Mystery","createdAt":1766563500000},{"id":"r2","sessionId":"s1","sessionTitle":"S1","kind":"pi.things.question","title":"Question 2","summary":"Pick one","createdAt":1766563600000}],"history":[{"id":"h1","sessionId":"s1","sessionTitle":"S1","kind":"pi.things.question","title":"Answered Q","decision":"approved","resolvedAt":1766559000000}]}}`
	pi_odin_view_transport_recv(view, raw_data(custom_inbox), c.size_t(len(custom_inbox)), true)

	// Check unknown kind uses neutral "Request" (NOT "Permission") and Prev disabled at index 0, Next enabled.
	view.shell.inbox_history_tab = false
	ui.shell_set_inbox_selected_id(&view.shell, "r1")
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, !has_text(view, "Permission"), "unknown request kind must NOT display as Permission")
	testing.expect(t, has_text(view, "Request"), "unknown request kind must display neutral Request label")

	prev_btn := find_box_by_aria(view, "Previous request")
	next_btn := find_box_by_aria(view, "Next request")
	testing.expect(t, prev_btn != nil && (.Disabled in prev_btn.flags), "Previous button must be disabled at first item")
	testing.expect(t, next_btn != nil && !(.Disabled in next_btn.flags), "Next button must be enabled before last item")

	// Move to last item -> Next disabled, Prev enabled.
	ui.shell_set_inbox_selected_id(&view.shell, "r2")
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	prev_btn = find_box_by_aria(view, "Previous request")
	next_btn = find_box_by_aria(view, "Next request")
	testing.expect(t, prev_btn != nil && !(.Disabled in prev_btn.flags), "Previous button must be enabled after first item")
	testing.expect(t, next_btn != nil && (.Disabled in next_btn.flags), "Next button must be disabled at last item")

	// Check History answered question shows "Answered" (NOT "Approved").
	view.shell.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&view.shell, "h1")
	view_mark_dirty(view)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05
	testing.expect(t, has_text(view, "Answered"), "approved question in history must display Answered")
	testing.expect(t, !has_text(view, "Approved"), "approved question in history must NOT display Approved")

	// --- D8: Tool status uses localized UI text; unknown status hides pill ---
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_t","title":"Tools","run":"idle","updatedAt":1766563200000,"mainConversation":"c1"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	route_t := `{"type":"route","entry":"/at/w/ses_t?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_t))
	sub_t := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(sub_t)
	tr_snap := strings.concatenate({`{"kind":"snap","subId":"`, sub_t, `","topic":"transcript.entries","data":{"session":"ses_t","conversation":"c1","run":"idle","entries":[{"id":"t1","role":"tool","toolName":"tool_a","toolStatus":"running","text":"a"},{"id":"t2","role":"tool","toolName":"tool_b","toolStatus":"done","text":"b"},{"id":"t3","role":"tool","toolName":"tool_c","toolStatus":"error","text":"c"},{"id":"t4","role":"tool","toolName":"tool_d","toolStatus":"mystery_raw_state","text":"d"}]}}`})
	defer delete(tr_snap)
	pi_odin_view_transport_recv(view, raw_data(tr_snap), c.size_t(len(tr_snap)), true)
	view_set_language_pref(view, .Zh_Hans)
	_ = pi_odin_view_frame(view, t_now); t_now += 0.05

	testing.expect(t, !has_text(view, "running"), "raw 'running' tool status must not appear in zh-Hans UI")
	testing.expect(t, !has_text(view, "done"), "raw 'done' tool status must not appear in zh-Hans UI")
	testing.expect(t, !has_text(view, "error"), "raw 'error' tool status must not appear in zh-Hans UI")
	testing.expect(t, !has_text(view, "mystery_raw_state"), "unknown tool status must not render a badge")
	testing.expect(t, has_text(view, "正在运行"), "running tool status must render localized zh-Hans label")
	testing.expect(t, has_text(view, "完成"), "done tool status must render localized zh-Hans label")
	testing.expect(t, has_text(view, "失败"), "error tool status must render localized zh-Hans label")

	// Settle and verify zero idle frames.
	_ = pi_odin_view_frame(view, t_now + 0.2)
	_ = pi_odin_view_frame(view, t_now + 4.0)
	testing.expect(t, !pi_odin_view_frame(view, t_now + 4.2), "D8-D10 states must settle to zero idle frames")
}

// ============================================================================
// S1-D11: Palette placeholder honesty + session a11y ID recycling without
//         same-frame reuse.
// ============================================================================

@(test)
test_d11_palette_placeholder_and_a11y_id_recycling :: proc(t: ^testing.T) {
	// 1. Command palette placeholder must NOT claim it searches documents (both en and zh-Hans).
	{
		st: ui.I18n_State
		ui.i18n_init(&st)
		defer ui.i18n_destroy(&st)

		ui.i18n_set_pref(&st, .En)
		en_ph := ui.i18n_tr(&st, .Palette_Search_Placeholder)
		en_lbl := ui.i18n_tr(&st, .Palette_Search_Label)
		testing.expect(t, !strings.contains(strings.to_lower(en_ph, context.temp_allocator), "document"), "en palette placeholder must not mention documents")
		testing.expect(t, !strings.contains(strings.to_lower(en_lbl, context.temp_allocator), "document"), "en palette label must not mention documents")

		ui.i18n_set_pref(&st, .Zh_Hans)
		zh_ph := ui.i18n_tr(&st, .Palette_Search_Placeholder)
		zh_lbl := ui.i18n_tr(&st, .Palette_Search_Label)
		testing.expect(t, !strings.contains(zh_ph, "文档"), "zh-Hans palette placeholder must not mention 文档")
		testing.expect(t, !strings.contains(zh_lbl, "文档"), "zh-Hans palette label must not mention 文档")
	}

	// 2. Session a11y ID recycling: after >1000 transient sessions come and go, new sessions still get valid IDs,
	//    and a retired ID is NEVER reassigned to a different session within the same frame!
	{
		sh: ui.Shell
		ui.shell_init(&sh, 1280, 800, 1.0)
		defer ui.shell_destroy(&sh)

		store: proto.Stream_Store
		proto.store_init(&store)
		defer proto.store_destroy(&store)

		tree: a11y.Tree
		defer a11y.tree_destroy(&tree)

		// Exhaust the initial 1000 IDs across multiple frames with small batches of transient sessions.
		t_now: f64 = 1.0
		for batch in 0 ..< 11 {
			// Replace store.sessions with 100 fresh sessions each batch
			for &r in store.sessions {
				if len(r.id) > 0 do delete(r.id)
				if len(r.title) > 0 do delete(r.title)
			}
			clear(&store.sessions)
			for i in 0 ..< 100 {
				sid := fmt.aprintf("ses_b%d_%d", batch, i)
				append(&store.sessions, proto.Session_Row{
					id    = sid,
					title = strings.clone(sid),
				})
			}
			ui.shell_layout_and_build(&sh, &store, &tree, t_now)
			t_now += 0.05
		}

		// After 1100 unique sessions have lived across frames, current sessions MUST have non-zero valid IDs!
		for row in store.sessions {
			nid := ui.shell_a11y_id_for_session(&sh, row.id)
			testing.expectf(t, nid >= a11y.NODE_SESSION_BASE && nid < a11y.NODE_INBOX_REJECT_BASE, "recycled session %s must receive valid a11y ID, got %d", row.id, nid)
			testing.expect_value(t, ui.shell_session_id_for_a11y(&sh, nid), row.id)
		}

		// Same-frame non-reuse test: record ID of current session `old_id`, swap it out for `new_id` in the SAME frame.
		old_id := strings.clone(store.sessions[0].id)
		defer delete(old_id)
		old_nid := ui.shell_a11y_id_for_session(&sh, old_id)
		testing.expect(t, old_nid >= a11y.NODE_SESSION_BASE, "precondition: old session has valid ID")

		delete(store.sessions[0].id)
		delete(store.sessions[0].title)
		store.sessions[0].id = strings.clone("ses_same_frame_new")
		store.sessions[0].title = strings.clone("ses_same_frame_new")

		ui.shell_layout_and_build(&sh, &store, &tree, t_now)
		t_now += 0.05
		new_nid_same_frame := ui.shell_a11y_id_for_session(&sh, "ses_same_frame_new")
		testing.expect(t, new_nid_same_frame != old_nid, "retired session a11y ID must NEVER be reassigned to another session in the same frame")

		// Next frame: the new session must definitely have a valid ID (even if pool had been temporarily full).
		ui.shell_layout_and_build(&sh, &store, &tree, t_now)
		new_nid_next := ui.shell_a11y_id_for_session(&sh, "ses_same_frame_new")
		testing.expect(t, new_nid_next >= a11y.NODE_SESSION_BASE && new_nid_next < a11y.NODE_INBOX_REJECT_BASE, "new session must have valid a11y ID by next frame")
	}

	// 3. Saturated pool (all 1000 slots active): replacing 1 session in the same frame must NOT reuse its ID
	//    until the NEXT frame!
	{
		sh: ui.Shell
		ui.shell_init(&sh, 1280, 800, 1.0)
		defer ui.shell_destroy(&sh)

		store: proto.Stream_Store
		proto.store_init(&store)
		defer proto.store_destroy(&store)

		tree: a11y.Tree
		defer a11y.tree_destroy(&tree)

		for i in 0 ..< 1000 {
			sid := fmt.aprintf("full_%d", i)
			append(&store.sessions, proto.Session_Row{id = sid, title = strings.clone(sid)})
		}
		ui.shell_layout_and_build(&sh, &store, &tree, 1.0)
		id0 := ui.shell_a11y_id_for_session(&sh, "full_0")
		testing.expect(t, id0 >= a11y.NODE_SESSION_BASE, "full_0 must have valid ID")

		// Replace full_0 with full_replacement in the same frame: pool is exhausted, id0 is cooling down!
		delete(store.sessions[0].id)
		delete(store.sessions[0].title)
		store.sessions[0].id = strings.clone("full_replacement")
		store.sessions[0].title = strings.clone("full_replacement")
		ui.shell_layout_and_build(&sh, &store, &tree, 1.1)
		same_frame_id := ui.shell_a11y_id_for_session(&sh, "full_replacement")
		testing.expect(t, same_frame_id != id0, "retired ID must NEVER be reassigned to another session in the same frame even when pool is full")

		// Next frame: id0 finishes cooldown and is safely recycled to full_replacement!
		ui.shell_layout_and_build(&sh, &store, &tree, 1.2)
		next_frame_id := ui.shell_a11y_id_for_session(&sh, "full_replacement")
		testing.expect_value(t, next_frame_id, id0)
	}
}

// ============================================================================
// S2-A E2: User input never disappears across pre-hello typing ("/", session
//          route, root ~new), zero-session create failure, and modal overlays.
// ============================================================================

@(test)
test_e2_user_input_never_disappears :: proc(t: ^testing.T) {
	// Case 1a: Typing at "/" before connect -> hello + sessions.list arrive -> text stays, no auto-select.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)

		route_root := `{"type":"route","entry":"/"}`
		pi_odin_view_page_message(view, string_to_str(route_root))
		view_insert_text(view, "draft at root")
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft at root")

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft at root")
		testing.expect_value(t, view.store.active_session_id, "")
	}

	// Case 1b: Active IME composition (empty committed buffer) at "/" -> sessions.list does NOT auto-select or cancel preedit.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)

		route_root := `{"type":"route","entry":"/"}`
		pi_odin_view_page_message(view, string_to_str(route_root))
		view_set_ime_composition(view, "nihao", 5, 0)
		_ = pi_odin_view_frame(view, 1.0)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, view.store.active_session_id, "")
		testing.expect(t, view.shell.ime_comp.active && view.shell.ime_comp.marked == "nihao", "preedit must remain intact when sessions arrive")
	}

	// Case 2: Typing at a session URL before connect -> hello + sessions.list arrive -> text stays in composer.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)

		route_ses := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(route_ses))
		view_insert_text(view, "draft for alpha")
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft for alpha")

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, view.store.active_session_id, "ses_alpha_1")
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft for alpha")
	}

	// Case 3: Typing at root ~new before connect -> hello arrives -> key stays consistent & text remains,
	//         and shares draft with "/" (sessionless Coding).
	for route_entry in ([?]string{
		"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app",
		"/-/~new/ws_root?app=pi.coding.app",
	}) {
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)

		route_msg := strings.concatenate({`{"type":"route","entry":"`, route_entry, `"}`}, context.temp_allocator)
		pi_odin_view_page_message(view, string_to_str(route_msg))
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Start_Project)
		view_insert_text(view, "draft at root new")
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft at root new")

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft at root new")

		// Switching to sessionless Coding ("/") shares the exact same root draft.
		root_msg := `{"type":"route","entry":"/"}`
		pi_odin_view_page_message(view, string_to_str(root_msg))
		_ = pi_odin_view_frame(view, 1.2)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "draft at root new")
	}

	// Case 4: Account with 0 sessions -> create session fails -> failed text returns to current composer.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)
		pi_odin_view_focus(view, true)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		empty_sess := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[],"rows":[]}}`
		pi_odin_view_transport_recv(view, raw_data(empty_sess), c.size_t(len(empty_sess)), true)
		_ = pi_odin_view_frame(view, 1.0)

		view_insert_text(view, "first prompt ever")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(view, &enter)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)
		testing.expect(t, len(cid) > 0, "sessions.create call must be pending")

		err_frame := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"unavailable","message":"offline"}`}, context.temp_allocator)
		pi_odin_view_transport_recv(view, raw_data(err_frame), c.size_t(len(err_frame)), true)
		_ = pi_odin_view_frame(view, 1.1)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "first prompt ever")
	}

	// Case 5: Opening and closing Settings modal and Account modal preserves composer text & cursor throughout.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)
		pi_odin_view_focus(view, true)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
		_ = pi_odin_view_frame(view, 1.0)

		view_insert_text(view, "hello world")
		// Move cursor left 5 bytes -> cursor at 6 ("hello |world")
		left_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Left)}
		for _ in 0 ..< 5 {
			_ = pi_odin_view_key(view, &left_k)
		}
		testing.expect_value(t, view.shell.composer.cursor, 6)

		// Open Settings modal (Cmd+,) -> underlying composer keeps text and cursor!
		b_settings := ui.shortcut_binding_for(view.store.host_ctx.platform, .Open_Settings)
		cmd_comma := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, b_settings.first.key), modifiers = b_settings.first.mods}
		_ = pi_odin_view_key(view, &cmd_comma)
		_ = pi_odin_view_frame(view, 1.1)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Settings_Center)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "hello world")
		testing.expect_value(t, view.shell.composer.cursor, 6)

		// Close Settings modal (Esc) -> text and cursor still unchanged!
		esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Escape)}
		_ = pi_odin_view_key(view, &esc)
		_ = pi_odin_view_frame(view, 1.2)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Coding_Session)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "hello world")
		testing.expect_value(t, view.shell.composer.cursor, 6)

		// Open Account modal -> underlying composer keeps text and cursor!
		acct_route := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app&modal=pi.chrome.me"}`
		pi_odin_view_page_message(view, string_to_str(acct_route))
		_ = pi_odin_view_frame(view, 1.3)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Account_Modal)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "hello world")
		testing.expect_value(t, view.shell.composer.cursor, 6)

		// Close Account modal (Esc) -> text and cursor unchanged!
		_ = pi_odin_view_key(view, &esc)
		_ = pi_odin_view_frame(view, 1.4)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Coding_Session)
		testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "hello world")
		testing.expect_value(t, view.shell.composer.cursor, 6)
	}
}

// ============================================================================
// S2-A E3: Same-session reconnect keeps messages visible until new snapshot
//          replaces them, and Stop is disabled while disconnected.
// ============================================================================

@(test)
test_e3_reconnect_keeps_messages_and_disables_stop :: proc(t: ^testing.T) {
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

	has_text :: proc(v: ^View, exact: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == exact do return true
		}
		return false
	}

	find_stop_box :: proc(v: ^View) -> ^ui.UI_Box {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.a11y_id == a11y.NODE_BTN_STOP do return b
		}
		return nil
	}

	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)

	route_a := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_a))
	sub1 := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(sub1)

	snap1 := strings.concatenate({`{"kind":"snap","subId":"`, sub1, `","topic":"transcript.entries","data":{"session":"ses_alpha_1","conversation":"1","run":"busy","entries":[{"id":"m1","role":"user","text":"Old user message"},{"id":"m2","role":"assistant","text":"Old assistant reply"}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(view, raw_data(snap1), c.size_t(len(snap1)), true)
	_ = pi_odin_view_frame(view, 1.0)
	testing.expect(t, has_text(view, "Old assistant reply"), "initial message must be visible")
	stop_online := find_stop_box(view)
	testing.expect(t, stop_online != nil && !(.Disabled in stop_online.flags), "Stop must be enabled when connected & busy")

	// 1. Disconnect -> existing messages remain visible, and Stop button is disabled.
	pi_odin_view_transport_closed(view, 1006)
	_ = pi_odin_view_frame(view, 1.1)
	testing.expect_value(t, len(view.store.transcript_entries), 2)
	testing.expect(t, has_text(view, "Old assistant reply"), "messages must remain visible while disconnected")
	stop_offline := find_stop_box(view)
	testing.expect(t, stop_offline != nil && (.Disabled in stop_offline.flags), "Stop must be disabled while disconnected")

	// 2. Reconnect + hello -> same session resubscribes, messages MUST stay visible until new snapshot arrives!
	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(view, 1.2)
	testing.expect_value(t, len(view.store.transcript_entries), 2)
	testing.expect(t, has_text(view, "Old assistant reply"), "same-session reconnect must keep messages visible before new snapshot arrives")

	// 3. New snapshot arrives on the new subId -> replaces old messages cleanly.
	sub2 := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(sub2)
	testing.expect(t, len(sub2) > 0 && sub2 != sub1, "reconnect must issue a fresh subId")
	snap2 := strings.concatenate({`{"kind":"snap","subId":"`, sub2, `","topic":"transcript.entries","data":{"session":"ses_alpha_1","conversation":"1","run":"idle","entries":[{"id":"m1","role":"user","text":"Old user message"},{"id":"m3","role":"assistant","text":"Fresh reconnected reply"}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(view, raw_data(snap2), c.size_t(len(snap2)), true)
	_ = pi_odin_view_frame(view, 1.3)
	testing.expect_value(t, len(view.store.transcript_entries), 2)
	testing.expect(t, !has_text(view, "Old assistant reply"), "old message must be replaced by fresh snapshot")
	testing.expect(t, has_text(view, "Fresh reconnected reply"), "fresh snapshot message must be visible")
}

// ============================================================================
// S2-A E4: Late route report for an earlier navigate is ignored (session,
//          draft, and subscription stay on B); Classic navigation to C follows.
// ============================================================================

@(test)
test_e4_stale_route_report_ignored_classic_followed :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	pi_odin_view_set_active(view, true)

	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_a","title":"Session A","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"},{"id":"ses_b","title":"Session B","projectId":"proj_1","run":"idle","updatedAt":1766563200000,"mainConversation":"1"},{"id":"ses_c","title":"Session C","projectId":"proj_1","run":"idle","updatedAt":1766563100000,"mainConversation":"1"}]}}`
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	_ = pi_odin_view_frame(view, 1.0)

	// Start on Inbox so clicking A then B emits two pending navigations: A -> B.
	inbox_route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(inbox_route))
	_ = pi_odin_view_frame(view, 1.05)

	a_node := ui.shell_a11y_id_for_session(&view.shell, "ses_a")
	b_node := ui.shell_a11y_id_for_session(&view.shell, "ses_b")
	testing.expect(t, a_node > 0 && b_node > 0, "sessions A and B must have a11y IDs")

	// Rapidly click A then B before hidden page reports either route.
	pi_odin_view_a11y_action(view, a_node, 1)
	pi_odin_view_a11y_action(view, b_node, 1)
	testing.expect_value(t, view.store.active_session_id, "ses_b")

	// Type a draft while on B.
	view_insert_text(view, "typing in B")
	_ = pi_odin_view_frame(view, 1.1)

	sub_b_before := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(sub_b_before)
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)

	// Late Classic-expanded route report for A arrives -> MUST be ignored!
	late_a := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(late_a))
	_ = pi_odin_view_frame(view, 1.2)

	testing.expect_value(t, view.store.active_session_id, "ses_b")
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "typing in B")
	testing.expect_value(t, proto.store_topic_sub_id(&view.store, .Transcript_Entries), sub_b_before)
	testing.expect_value(t, len(mock.transport_sends), 0)

	// Now Classic actively navigates to unrelated C (while B is still pending) -> MUST follow C!
	classic_c := `{"type":"route","entry":"/w/ws_root/proj_1/ses_c?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(classic_c))
	_ = pi_odin_view_frame(view, 1.3)

	testing.expect_value(t, view.store.active_session_id, "ses_c")
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
	sub_c := proto.store_topic_sub_id(&view.store, .Transcript_Entries)
	testing.expect(t, sub_c != sub_b_before && len(sub_c) > 0, "following Classic navigation to C must subscribe to C")

	// Also verify latest route report clears pending queue cleanly (after B is confirmed, Classic navigating to A is accepted).
	pi_odin_view_a11y_action(view, a_node, 1)
	pi_odin_view_a11y_action(view, b_node, 1)
	latest_b := `{"type":"route","entry":"/w/ws_root/proj_1/ses_b?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(latest_b))
	_ = pi_odin_view_frame(view, 1.4)
	testing.expect_value(t, view.store.active_session_id, "ses_b")
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "typing in B")
	classic_a := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(classic_a))
	_ = pi_odin_view_frame(view, 1.5)
	testing.expect_value(t, view.store.active_session_id, "ses_a")
}

// ============================================================================
// S2-A E5: Untitled sessions never leak raw IDs in sidebar/palette/title;
//          creating a session while Account modal is open over ~new enters it.
// ============================================================================

@(test)
test_e5_untitled_session_label_and_create_under_account_modal :: proc(t: ^testing.T) {
	// Case 1: Leave start page before create resolves -> sidebar and command palette show localized UI text, never raw ID.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)

		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)
		pi_odin_view_focus(view, true)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"}],"rows":[{"id":"ses_existing","title":"Existing","projectId":"proj_a","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

		start_route := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(start_route))
		_ = pi_odin_view_frame(view, 1.0)
		view_insert_text(view, "create untitled")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(view, &enter)
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)

		// Leave start page to existing session before create resolves.
		ses_route := `{"type":"route","entry":"/at/w/ses_existing?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(ses_route))
		_ = pi_odin_view_frame(view, 1.05)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_raw_xyz","route":"/at/w/ses_new_raw_xyz?app=pi.coding.app"}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)
		_ = pi_odin_view_frame(view, 1.1)

		// Sidebar must NOT display raw ID "ses_new_raw_xyz" anywhere (text or a11y label), and must show localized "Session".
		saw_session_fallback := false
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched != view.shell.ui.frame_index do continue
			testing.expectf(t, !strings.contains(b.text, "ses_new_raw_xyz"), "sidebar text leaked raw session ID: %q", b.text)
			testing.expectf(t, !strings.contains(b.aria.label, "ses_new_raw_xyz"), "sidebar aria leaked raw session ID: %q", b.aria.label)
			if b.text == "Session" do saw_session_fallback = true
		}
		testing.expect(t, saw_session_fallback, "untitled session row must display localized 'Session' label in English")

		// Command Palette (Root & Switch_Session) must also show localized text and never raw ID.
		ui.palette_open(&view.shell.palette, 1.15, view.shell.theme.id, &view.store, &view.shell.catalog, &view.shell.i18n, .Switch_Session)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.2)
		for entry in view.shell.palette.entries {
			testing.expectf(t, !strings.contains(entry.title, "ses_new_raw_xyz"), "palette entry leaked raw session ID: %q", entry.title)
		}
		_ = ui.palette_close(&view.shell.palette)

		// zh-Hans check
		view_set_language_pref(view, .Zh_Hans)
		_ = pi_odin_view_frame(view, 1.3)
		saw_zh_fallback := false
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched != view.shell.ui.frame_index do continue
			testing.expectf(t, !strings.contains(b.text, "ses_new_raw_xyz"), "zh-Hans UI leaked raw session ID: %q", b.text)
			if b.text == "会话" do saw_zh_fallback = true
		}
		testing.expect(t, saw_zh_fallback, "untitled session row must display localized '会话' label in zh-Hans")
	}

	// Case 2: Account modal open over ~new/proj_a -> create resolves -> enters the newly created session!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)

		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		pi_odin_view_set_active(view, true)
		pi_odin_view_focus(view, true)

		pi_odin_view_transport_open(view)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
		snap_s := `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"proj_a","name":"Alpha"}],"rows":[]}}`
		pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)

		start_route := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app"}`
		pi_odin_view_page_message(view, string_to_str(start_route))
		_ = pi_odin_view_frame(view, 1.0)
		view_insert_text(view, "create under modal")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(view, &enter)
		cid := strings.clone(proto.last_pending_call_id(&view.store))
		defer delete(cid)

		// Open Account modal over the same start page.
		acct_route := `{"type":"route","entry":"/at/w/ws_root/-/~new/proj_a?app=pi.coding.app&modal=pi.chrome.me"}`
		pi_odin_view_page_message(view, string_to_str(acct_route))
		_ = pi_odin_view_frame(view, 1.05)
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Account_Modal)

		for s in mock.page_sends do delete(s)
		clear(&mock.page_sends)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_modal","route":"/at/w/ses_new_modal?app=pi.coding.app"}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(view, raw_data(res), c.size_t(len(res)), true)
		_ = pi_odin_view_frame(view, 1.1)

		testing.expect_value(t, view.store.active_session_id, "ses_new_modal")
		testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Coding_Session)
		nav_sent := false
		for m in mock.page_sends {
			if strings.contains(m, `"type":"navigate"`) && strings.contains(m, "/at/w/ses_new_modal") {
				nav_sent = true
			}
		}
		testing.expect(t, nav_sent, "create succeeding under Account modal over start page must navigate to new session")
	}
}

// ============================================================================
// S2-A E6: Single-pane mode (zoomed left, zoomed right, narrow 800dp window)
//          renders the active pane, switches to newly opened views, and can
//          switch back to the other side via the tab strip.
// ============================================================================

@(test)
test_e6_single_pane_shows_active_and_switches_back :: proc(t: ^testing.T) {
	has_box_text :: proc(v: ^View, exact: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == exact do return true
		}
		return false
	}

	has_composer_box :: proc(v: ^View) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.a11y_id == a11y.NODE_COMPOSER_INPUT do return true
		}
		return false
	}

	find_tab_by_label :: proc(v: ^View, label: string) -> (r: ui.Rect, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == .Tab && b.aria.label == label && !ui.rect_is_empty(b.rect) {
				return b.rect, true
			}
		}
		return {}, false
	}

	// Case 1: Zoomed left (Chat) -> open Session Settings -> content visible -> click Chat tab -> back to Chat.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)

		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)

		ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
		view.shell.panes.zoomed = true
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect(t, has_composer_box(view), "zoomed left must show Chat composer")

		// Open Session Settings view while zoomed -> switches to Session Settings and shows its content!
		ui.panes_open_tab(&view.shell.panes, .Session_Settings)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.1)
		testing.expect(t, !has_composer_box(view), "after opening Session Settings in zoomed single-pane, Chat must give way to active right pane")
		testing.expect(t, has_box_text(view, "Session Settings"), "Session Settings content must be visible")

		// Click Chat tab in the tab strip -> switches back to Chat!
		chat_r, found_chat := find_tab_by_label(view, "Chat")
		testing.expect(t, found_chat, "single-pane tab strip must include Chat tab to switch back")
		if found_chat {
			click_at(view, (chat_r.x0 + chat_r.x1) * 0.5, (chat_r.y0 + chat_r.y1) * 0.5, 1.2)
			_ = pi_odin_view_frame(view, 1.25)
			testing.expect(t, has_composer_box(view), "clicking Chat tab must switch back to Chat")
		}
	}

	// Case 2: Zoomed right (Changes) -> right pane content visible (not Chat!) -> open Files -> switch back to Chat.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)

		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)

		ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 1)
		view.shell.panes.zoomed = true
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect(t, !has_composer_box(view), "zoomed right must NOT fall back to Chat")
		testing.expect(t, has_box_text(view, "Changes"), "zoomed right must show Changes content")

		// Open Files view -> Files content becomes visible.
		ui.panes_open_tab(&view.shell.panes, .Files)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.1)
		testing.expect(t, has_box_text(view, "Files"), "opening Files in zoomed right must show Files content")

		// Switch back to Chat via tab strip.
		chat_r, found_chat := find_tab_by_label(view, "Chat")
		testing.expect(t, found_chat, "zoomed right tab strip must offer Chat tab to switch back")
		if found_chat {
			click_at(view, (chat_r.x0 + chat_r.x1) * 0.5, (chat_r.y0 + chat_r.y1) * 0.5, 1.2)
			_ = pi_odin_view_frame(view, 1.25)
			testing.expect(t, has_composer_box(view), "clicking Chat tab must return to Chat")
		}
	}

	// Case 3: Narrow 800dp window -> open Session Info -> visible -> switch back to Chat via tab strip.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		cb := make_mock_callbacks(&mock)
		eng := engine_create(cb)
		defer engine_destroy(eng)

		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 800, height = 700, scale = 1.0}
		view := view_create(eng, desc)
		defer view_destroy(view)
		view_set_language_pref(view, .En)
		pi_odin_view_set_active(view, true)

		ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.0)
		testing.expect(t, has_composer_box(view), "800dp narrow window starts on Chat")

		// Open Session Info view -> becomes visible in single pane!
		ui.panes_open_tab(&view.shell.panes, .Session_Info)
		view_mark_dirty(view)
		_ = pi_odin_view_frame(view, 1.1)
		testing.expect(t, !has_composer_box(view), "800dp window opening Session Info must switch away from Chat")
		testing.expect(t, has_box_text(view, "Session Info"), "800dp window must display opened Session Info content")

		// Switch back to Chat via tab strip.
		chat_r, found_chat := find_tab_by_label(view, "Chat")
		testing.expect(t, found_chat, "800dp tab strip must allow switching back to Chat")
		if found_chat {
			click_at(view, (chat_r.x0 + chat_r.x1) * 0.5, (chat_r.y0 + chat_r.y1) * 0.5, 1.2)
			_ = pi_odin_view_frame(view, 1.25)
			testing.expect(t, has_composer_box(view), "clicking Chat tab in 800dp window must return to Chat")
		}
	}
}

// ============================================================================
// S2-B H1: Replacing an open transport without a prior `closed` callback must
//          run the exact disconnect teardown: restore in-flight draft, block
//          sends before the new `hello`, and resubscribe every enabled topic
//          exactly once after the new `hello`.
// ============================================================================

@(test)
test_h1_transport_replace_without_close :: proc(t: ^testing.T) {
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
	pi_odin_view_focus(view, true)

	// 1. Open initial connection, receive hello + sessions.list, open ses_1 and send a message (left unanswered).
	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	sess_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Sessions_List))
	defer delete(sess_sub)
	snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Alpha","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`})
	defer delete(snap_s)
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	_ = pi_odin_view_frame(view, 1.0)
	testing.expect_value(t, view.store.active_session_id, "ses_1")

	// Send an in-flight message that never gets a result on the old socket.
	view_insert_text(view, "in-flight before reload")
	enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(view.store.host_ctx.platform, .Enter)}
	_ = pi_odin_view_key(view, &enter)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "")
	testing.expect(t, len(view.store.pending_calls) == 1, "in-flight send call must be pending")

	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)

	// 2. Host replaces the transport directly (page reloaded -> live -> new ticket -> open) WITHOUT calling closed!
	pi_odin_view_transport_open(view)

	// Unanswered text MUST return to composer, pending calls cleared, handshake reset, topics disconnected!
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "in-flight before reload")
	testing.expect_value(t, len(view.store.pending_calls), 0)
	testing.expect(t, !view.store.hello_valid, "new connection must await fresh hello before hello_valid becomes true")
	testing.expect_value(t, proto.store_topic_status(&view.store, .Sessions_List), proto.Topic_Status.Disconnected)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Disconnected)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Transcript_Entries), proto.Topic_Status.Disconnected)

	// Pressing Enter before the new `hello` MUST send ZERO frames and keep composer text!
	_ = pi_odin_view_key(view, &enter)
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, ime.text_buffer_string(&view.shell.composer), "in-flight before reload")

	// 3. New `hello` arrives -> every enabled topic (3 original + preferences) resubscribes exactly ONCE!
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)

	sessions_subs := 0
	inbox_subs := 0
	transcript_subs := 0
	preferences_subs := 0
	for m in mock.transport_sends {
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"sessions.list"`) do sessions_subs += 1
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"inbox.list"`) do inbox_subs += 1
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"transcript.entries"`) do transcript_subs += 1
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"preferences"`) do preferences_subs += 1
	}
	testing.expect_value(t, sessions_subs, 1)
	testing.expect_value(t, inbox_subs, 1)
	testing.expect_value(t, transcript_subs, 1)
	testing.expect_value(t, preferences_subs, 1)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Sessions_List), proto.Topic_Status.Loading)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Loading)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Transcript_Entries), proto.Topic_Status.Loading)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Preferences), proto.Topic_Status.Loading)
}

// ============================================================================
// S2-B H2: Route report cursor matching handles double reports (/at/w/<id>
//          then /w/.../<id>), A confirmed -> C -> A full URL, A->B->A,
//          last-only report, and Classic navigations (including after live /
//          active==false) while keeping session & draft ownership exact.
// ============================================================================

@(test)
test_h2_route_reports_double_echo_aba_and_classic :: proc(t: ^testing.T) {
	setup_view :: proc(eng: ^Engine) -> ^View {
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)
		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_a","title":"A","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"},{"id":"ses_b","title":"B","projectId":"proj_1","run":"idle","updatedAt":1766563200000,"mainConversation":"1"},{"id":"ses_c","title":"C","projectId":"proj_1","run":"idle","updatedAt":1766563100000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
		_ = pi_odin_view_frame(v, 1.0)
		inbox_r := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(inbox_r))
		_ = pi_odin_view_frame(v, 1.05)
		return v
	}

	// Case 1: Click A then B -> receive BOTH A reports (/at/w/ses_a AND /w/ws_root/proj_1/ses_a).
	// Must stay on B and keep draft under B.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := setup_view(eng)
		defer view_destroy(v)

		a_node := ui.shell_a11y_id_for_session(&v.shell, "ses_a")
		b_node := ui.shell_a11y_id_for_session(&v.shell, "ses_b")
		pi_odin_view_a11y_action(v, a_node, 1)
		pi_odin_view_a11y_action(v, b_node, 1)
		view_insert_text(v, "draft_in_B")
		_ = pi_odin_view_frame(v, 1.1)

		r_a1 := `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`
		r_a2 := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_a1))
		pi_odin_view_page_message(v, string_to_str(r_a2))
		_ = pi_odin_view_frame(v, 1.2)

		testing.expect_value(t, v.store.active_session_id, "ses_b")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_b")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft_in_B")
	}

	// Case 2: Click A, A confirmed (/at/w/ses_a), click C, then A's expanded full URL arrives.
	// Must stay on C and keep draft under C.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := setup_view(eng)
		defer view_destroy(v)

		a_node := ui.shell_a11y_id_for_session(&v.shell, "ses_a")
		c_node := ui.shell_a11y_id_for_session(&v.shell, "ses_c")
		pi_odin_view_a11y_action(v, a_node, 1)
		r_a1 := `{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_a1))
		testing.expect_value(t, v.store.active_session_id, "ses_a")

		pi_odin_view_a11y_action(v, c_node, 1)
		view_insert_text(v, "draft_in_C")
		_ = pi_odin_view_frame(v, 1.1)

		r_a2 := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_a2))
		_ = pi_odin_view_frame(v, 1.2)

		testing.expect_value(t, v.store.active_session_id, "ses_c")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_c")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft_in_C")
	}

	// Case 3: A -> B -> A rapid clicks; receiving A(x2), B(x2), A(x2) keeps UI on A & draft on A throughout.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := setup_view(eng)
		defer view_destroy(v)

		a_node := ui.shell_a11y_id_for_session(&v.shell, "ses_a")
		b_node := ui.shell_a11y_id_for_session(&v.shell, "ses_b")
		pi_odin_view_a11y_action(v, a_node, 1)
		pi_odin_view_a11y_action(v, b_node, 1)
		pi_odin_view_a11y_action(v, a_node, 1)
		view_insert_text(v, "draft_in_A_final")
		_ = pi_odin_view_frame(v, 1.1)

		seq := [?]string{
			`{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`,
			`{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`,
			`{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`,
			`{"type":"route","entry":"/w/ws_root/proj_1/ses_b?app=pi.coding.app"}`,
			`{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`,
			`{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`,
		}
		for msg in seq {
			pi_odin_view_page_message(v, string_to_str(msg))
			testing.expect_value(t, v.store.active_session_id, "ses_a")
			testing.expect_value(t, v.shell.active_draft_key, "session:ses_a")
			testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft_in_A_final")
		}
	}

	// Case 4: Click A then B, hidden page coalesces and ONLY reports B -> B confirmed,
	//         and a subsequent real Classic jump back to A MUST be followed!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := setup_view(eng)
		defer view_destroy(v)

		a_node := ui.shell_a11y_id_for_session(&v.shell, "ses_a")
		b_node := ui.shell_a11y_id_for_session(&v.shell, "ses_b")
		pi_odin_view_a11y_action(v, a_node, 1)
		view_insert_text(v, "draft_A")
		pi_odin_view_a11y_action(v, b_node, 1)
		view_insert_text(v, "draft_B")
		_ = pi_odin_view_frame(v, 1.1)

		r_b := `{"type":"route","entry":"/w/ws_root/proj_1/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_b))
		testing.expect_value(t, v.store.active_session_id, "ses_b")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft_B")

		// Real Classic jump to A after B was confirmed -> cursor moved past A, so A is NOT ignored!
		r_a := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_a))
		testing.expect_value(t, v.store.active_session_id, "ses_a")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_a")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft_A")
	}

	// Case 5: Switching to Classic (`active == false`) and `live` reload both clear pending navigates
	//         so real Classic navigation back to an earlier target is always followed.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		v := setup_view(eng)
		defer view_destroy(v)

		a_node := ui.shell_a11y_id_for_session(&v.shell, "ses_a")
		b_node := ui.shell_a11y_id_for_session(&v.shell, "ses_b")
		pi_odin_view_a11y_action(v, a_node, 1)
		pi_odin_view_a11y_action(v, b_node, 1)
		// Toggle to Classic -> clears pending navigates!
		pi_odin_view_set_active(v, false)
		r_a := `{"type":"route","entry":"/w/ws_root/proj_1/ses_a?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_a))
		testing.expect_value(t, v.store.active_session_id, "ses_a")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_a")

		// Re-activate, click B then C, then probe reloads (`live`) -> route report to B MUST be followed!
		pi_odin_view_set_active(v, true)
		c_node := ui.shell_a11y_id_for_session(&v.shell, "ses_c")
		pi_odin_view_a11y_action(v, b_node, 1)
		pi_odin_view_a11y_action(v, c_node, 1)
		live_msg := `{"type":"live"}`
		pi_odin_view_page_message(v, string_to_str(live_msg))
		r_b := `{"type":"route","entry":"/w/ws_root/proj_1/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_b))
		testing.expect_value(t, v.store.active_session_id, "ses_b")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_b")
	}
}

// ============================================================================
// S2-B H5: Draft key, send target, and transcript.entries subscription are
//          strictly derived from the current route. Before sessions.list is
//          ready, an unknown route ID never sends (neither to stale ses_a nor
//          as sessions.create) and keeps text; after sessions.list is ready,
//          any non-project ID is treated as a session and known projects are
//          treated as project workspaces.
// ============================================================================

@(test)
test_h5_unlisted_route_session_before_and_after_list_ready :: proc(t: ^testing.T) {
	// Case 1: Already on ses_a (list ready) -> Classic routes to unlisted ses_b ->
	//         switches immediately to ses_b (never sends to ses_a, never creates root session).
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		view_set_language_pref(v, .En)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_a","title":"A","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
		_ = pi_odin_view_frame(v, 1.0)
		testing.expect_value(t, v.store.active_session_id, "ses_a")

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		route_b := `{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(route_b))
		_ = pi_odin_view_frame(v, 1.1)

		testing.expect_value(t, v.store.active_session_id, "ses_b")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_b")
		subbed_b := false
		for m in mock.transport_sends {
			if strings.contains(m, `"topic":"transcript.entries"`) && strings.contains(m, `"session":"ses_b"`) {
				subbed_b = true
			}
		}
		testing.expect(t, subbed_b, "unlisted route session after list ready must subscribe transcript.entries to ses_b")

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		view_insert_text(v, "msg for unlisted b")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(v, &enter)
		sent_to_b := false
		sent_wrong := false
		for m in mock.transport_sends {
			if strings.contains(m, `"method":"transcript.send"`) && strings.contains(m, `"session":"ses_b"`) {
				sent_to_b = true
			}
			if strings.contains(m, `"session":"ses_a"`) || strings.contains(m, `"method":"sessions.create"`) {
				sent_wrong = true
			}
		}
		testing.expect(t, sent_to_b, "Enter on unlisted ses_b after list ready must send transcript.send to ses_b")
		testing.expect(t, !sent_wrong, "must never send to stale ses_a or create a root session")
	}

	// Case 2: Route is /at/w/ses_b BEFORE sessions.list is ready (with NO prior active session).
	//         Before list ready: draft key is session:ses_b, Enter does NOT send (no sessions.create!),
	//         keeps text, shows explanation toast. After list ready (without ses_b): subscribes to ses_b
	//         and Enter sends transcript.send to ses_b!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		view_set_language_pref(v, .En)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		route_b := `{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(route_b))
		_ = pi_odin_view_frame(v, 1.0)

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)

		view_insert_text(v, "wait for list")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_b")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(v, &enter)
		_ = pi_odin_view_frame(v, 1.05)

		testing.expect_value(t, len(mock.transport_sends), 0)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "wait for list")
		testing.expect(t, v.shell.toast_active && len(v.shell.toast_msg) > 0, "blocked send before list ready must explain why")

		// Now sessions.list arrives (Ready), listing only ses_a & proj_1 (NOT ses_b).
		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_a","title":"A","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
		_ = pi_odin_view_frame(v, 1.1)

		testing.expect_value(t, v.store.active_session_id, "ses_b")
		testing.expect_value(t, v.shell.active_draft_key, "session:ses_b")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "wait for list")

		subbed_b := false
		for m in mock.transport_sends {
			if strings.contains(m, `"topic":"transcript.entries"`) && strings.contains(m, `"session":"ses_b"`) {
				subbed_b = true
			}
		}
		testing.expect(t, subbed_b, "once list is ready, non-project route id ses_b must subscribe transcript.entries")

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		_ = pi_odin_view_key(v, &enter)
		sent_to_b := false
		for m in mock.transport_sends {
			if strings.contains(m, `"method":"transcript.send"`) && strings.contains(m, `"session":"ses_b"`) {
				sent_to_b = true
			}
		}
		testing.expect(t, sent_to_b, "Enter after list ready must send transcript.send to ses_b")
	}

	// Case 3: Route is /at/w/proj_1 BEFORE list ready -> Enter blocked -> list ready identifies proj_1 as project ->
	//         draft migrates to new:proj_1, no transcript.entries sub for proj_1, Enter creates session in proj_1.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		view_set_language_pref(v, .En)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		route_p := `{"type":"route","entry":"/at/w/proj_1?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(route_p))
		_ = pi_odin_view_frame(v, 1.0)

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		view_insert_text(v, "new in project")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(v, &enter)
		testing.expect_value(t, len(mock.transport_sends), 0)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "new in project")

		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_a","title":"A","projectId":"proj_1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
		_ = pi_odin_view_frame(v, 1.1)

		testing.expect_value(t, v.store.active_session_id, "")
		testing.expect_value(t, v.shell.active_draft_key, "new:proj_1")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "new in project")
		for m in mock.transport_sends {
			testing.expect(t, !strings.contains(m, `"topic":"transcript.entries"`), "known project route must not subscribe transcript.entries")
		}

		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		_ = pi_odin_view_key(v, &enter)
		created_in_proj := false
		for m in mock.transport_sends {
			if strings.contains(m, `"method":"sessions.create"`) && strings.contains(m, `"projectId":"proj_1"`) {
				created_in_proj = true
			}
		}
		testing.expect(t, created_in_proj, "Enter on known project route must send sessions.create for proj_1")
	}
}

// ============================================================================
// S2-B H3: When Chat is not visible in single-pane mode (Files or Session
//          Settings active), composer loses focus and ignores typing, paste,
//          IME compose/commit, and Enter (zero sends); switching back to Chat
//          restores input. Creating a session in a narrow window shows Chat.
// ============================================================================

@(test)
test_h3_hidden_chat_blocks_input_and_narrow_create_shows_chat :: proc(t: ^testing.T) {
	// Case 1: Single-pane showing Files (narrow 800dp) and Session Settings (zoomed) blocks all composer input.
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		mock.clipboard = strings.clone("pasted text")
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 800, height = 700, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		view_set_language_pref(v, .En)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)
		_ = pi_odin_view_frame(v, 1.0)

		// Put existing draft in Chat, then switch single-pane to Files.
		view_insert_text(v, "keep me")
		_ = pi_odin_view_frame(v, 1.05)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "keep me")

		for hidden_tab in ([?]ui.Pane_Kind{.Files, .Session_Settings}) {
			ui.panes_open_tab(&v.shell.panes, hidden_tab, 1)
			view_mark_dirty(v)
			_ = pi_odin_view_frame(v, 1.1)
			testing.expect(t, !v.shell.composer_focused, "composer must not stay focused when Chat is hidden")

			for s in mock.transport_sends do delete(s)
			clear(&mock.transport_sends)

			// Focus event while Chat hidden must NOT re-focus hidden composer.
			pi_odin_view_focus(v, true)
			testing.expect(t, !v.shell.composer_focused, "focus event while Chat hidden must not focus composer")

			// Typing, paste (Cmd/Ctrl+V), IME compose, IME commit, and Enter must all be ignored!
			view_insert_text(v, "ghost")
			b_paste := ui.shortcut_binding_for(v.store.host_ctx.platform, .Edit_Paste)
			paste_ev := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, b_paste.first.key), modifiers = b_paste.first.mods}
			_ = pi_odin_view_key(v, &paste_ev)
			view_set_ime_composition(v, "ni", 2, 0)
			view_commit_ime_text(v, "你好")
			enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
			_ = pi_odin_view_key(v, &enter)

			testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "keep me")
			testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "IME composition must not activate while Chat is hidden")
			testing.expect_value(t, len(mock.transport_sends), 0)
		}

		// Switch back to Chat -> composer focus & input resume!
		ui.panes_open_tab(&v.shell.panes, .Chat, 0)
		view_mark_dirty(v)
		_ = pi_odin_view_frame(v, 1.2)
		testing.expect(t, v.shell.composer_focused, "returning to Chat must restore composer focus")
		view_insert_text(v, " ok")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "keep me ok")
	}

	// Case 2: Narrow 800dp window with Files previously active -> go to ~new, create session -> lands on Chat!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 800, height = 700, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		view_set_language_pref(v, .En)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(snap_s), c.size_t(len(snap_s)), true)

		// Open Files pane while in narrow Coding view.
		ui.panes_open_tab(&v.shell.panes, .Files, 1)
		_ = pi_odin_view_frame(v, 1.0)
		testing.expect_value(t, v.shell.panes.active_group, 1)

		// Navigate to ~new, type prompt, press Enter.
		start_r := `{"type":"route","entry":"/at/w/ws_root/-/~new/ws_root?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(start_r))
		_ = pi_odin_view_frame(v, 1.05)
		view_insert_text(v, "hello new narrow")
		enter := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
		_ = pi_odin_view_key(v, &enter)
		cid := strings.clone(proto.last_pending_call_id(&v.store))
		defer delete(cid)

		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"id":"ses_new_narrow","route":"/at/w/ses_new_narrow?app=pi.coding.app"}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(res), c.size_t(len(res)), true)
		_ = pi_odin_view_frame(v, 1.1)

		vp := ui.shell_panes_visible(&v.shell, &v.store)
		testing.expect(t, .Chat in vp.mask, "creating session in narrow window must show Chat pane, not previous Files pane")
		testing.expect_value(t, v.shell.panes.active_group, 0)
	}
}

// ============================================================================
// S2-B H4: Sidebar renders 4 distinct states for `topics[.Sessions_List]`:
//          Disconnected, Loading, Failed (with clickable Retry & preserving
//          existing session rows), and truly Empty (only when Ready).
// ============================================================================

@(test)
test_h4_sidebar_sessions_four_states_and_retry :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	find_rail_text :: proc(v: ^View, exact: string) -> (r: ui.Rect, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.rect.x1 <= v.shell.rail_width + 20.0 && b.text == exact {
				return b.rect, true
			}
		}
		return {}, false
	}

	// 1. Disconnected -> shows waiting connection, NEVER "No sessions yet".
	_ = pi_odin_view_frame(v, 1.0)
	_, has_wait := find_rail_text(v, "Waiting for data stream connection…")
	_, has_empty_disc := find_rail_text(v, "No sessions yet. Press + to create one.")
	testing.expect(t, has_wait, "disconnected sidebar must show waiting connection message")
	testing.expect(t, !has_empty_disc, "disconnected sidebar must NOT claim no sessions yet")

	// 2. Connected + hello -> sessions.list is Loading -> shows "Loading…", NEVER "No sessions yet".
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(v, 1.1)
	testing.expect_value(t, proto.store_topic_status(&v.store, .Sessions_List), proto.Topic_Status.Loading)
	_, has_loading := find_rail_text(v, "Loading…")
	_, has_empty_load := find_rail_text(v, "No sessions yet. Press + to create one.")
	testing.expect(t, has_loading, "loading sidebar must show Loading…")
	testing.expect(t, !has_empty_load, "loading sidebar must NOT claim no sessions yet")

	// 3. Initial load fails -> shows load_failed + clickable Retry, NEVER "No sessions yet".
	sub1 := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sub1)
	err1 := strings.concatenate({`{"kind":"error","subId":"`, sub1, `","code":"unavailable","message":"sessions backend timeout"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err1), c.size_t(len(err1)), true)
	_ = pi_odin_view_frame(v, 1.2)
	testing.expect_value(t, proto.store_topic_status(&v.store, .Sessions_List), proto.Topic_Status.Failed)
	_, has_failed := find_rail_text(v, "Could not load sessions.")
	retry_r, has_retry := find_rail_text(v, "Retry")
	_, has_empty_fail := find_rail_text(v, "No sessions yet. Press + to create one.")
	testing.expect(t, has_failed, "failed sidebar must show load failed message")
	testing.expect(t, has_retry, "failed sidebar must show Retry button")
	testing.expect(t, !has_empty_fail, "failed sidebar must NOT claim no sessions yet")

	// Click Retry -> resubscribes sessions.list!
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	if has_retry {
		click_at(v, (retry_r.x0 + retry_r.x1) * 0.5, (retry_r.y0 + retry_r.y1) * 0.5, 1.3)
		_ = pi_odin_view_frame(v, 1.35)
	}
	resubbed := false
	for m in mock.transport_sends {
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"sessions.list"`) {
			resubbed = true
		}
	}
	testing.expect(t, resubbed, "clicking Retry in sidebar must resubscribe sessions.list")

	// 4. Empty snapshot arrives (Ready) -> NOW shows "No sessions yet. Select New to create one."
	sub2 := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sub2)
	snap_empty := strings.concatenate({`{"kind":"snap","subId":"`, sub2, `","topic":"sessions.list","data":{"projects":[],"rows":[]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_empty), c.size_t(len(snap_empty)), true)
	_ = pi_odin_view_frame(v, 1.4)
	testing.expect_value(t, proto.store_topic_status(&v.store, .Sessions_List), proto.Topic_Status.Ready)
	_, has_empty_ready := find_rail_text(v, "No sessions yet. Select New to create one.")
	testing.expect(t, has_empty_ready, "truly empty Ready sidebar must show empty sessions hint")

	// 5. Populated list then fails -> keeps existing session rows visible AND shows error + Retry!
	snap_pop := strings.concatenate({`{"kind":"snap","subId":"`, sub2, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_keep","title":"Keep Me Visible","run":"idle","updatedAt":1766563200000,"mainConversation":"1"}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_pop), c.size_t(len(snap_pop)), true)
	err2 := strings.concatenate({`{"kind":"error","subId":"`, sub2, `","code":"unavailable","message":"refresh failed"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err2), c.size_t(len(err2)), true)
	_ = pi_odin_view_frame(v, 1.5)

	_, has_row := find_rail_text(v, "Keep Me Visible")
	_, has_fail_banner := find_rail_text(v, "Could not load sessions.")
	retry_r2, has_retry2 := find_rail_text(v, "Retry")
	testing.expect(t, has_row, "failed sessions.list must preserve existing session rows in sidebar")
	testing.expect(t, has_fail_banner, "failed populated sidebar must show error banner")
	testing.expect(t, has_retry2, "failed populated sidebar must show Retry button")
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	if has_retry2 {
		click_at(v, (retry_r2.x0 + retry_r2.x1) * 0.5, (retry_r2.y0 + retry_r2.y1) * 0.5, 1.6)
		_ = pi_odin_view_frame(v, 1.65)
	}
	resubbed2 := false
	for m in mock.transport_sends {
		if strings.contains(m, `"kind":"sub"`) && strings.contains(m, `"topic":"sessions.list"`) {
			resubbed2 = true
		}
	}
	testing.expect(t, resubbed2, "clicking Retry on populated failed sidebar must resubscribe sessions.list")
}

// ============================================================================
// S2-B H6: Draft merge on hello preserves both sides; IME commit/compose on
//          Settings page does not enter hidden composer; known root_workspace
//          does not misclassify `/w/ws_proj/-/~new/ws_proj` as root.
// ============================================================================

@(test)
test_h6_draft_merge_settings_ime_and_new_project_id :: proc(t: ^testing.T) {
	// 1. Draft merge when hello arrives: both `new:` and `new:ws_root` have text -> BOTH preserved!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		// Pre-hello: type on "/" (stored under "new:"), then navigate to "/-/~new/ws_root" (stored under "new:ws_root").
		r_root := `{"type":"route","entry":"/"}`
		pi_odin_view_page_message(v, string_to_str(r_root))
		view_insert_text(v, "first half")
		_ = pi_odin_view_frame(v, 1.0)

		r_new := `{"type":"route","entry":"/-/~new/ws_root?app=pi.coding.app"}`
		pi_odin_view_page_message(v, string_to_str(r_new))
		view_insert_text(v, "second half")
		_ = pi_odin_view_frame(v, 1.05)

		// Now hello arrives revealing rootWorkspace="ws_root" -> both drafts merge without losing either!
		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		_ = pi_odin_view_frame(v, 1.1)

		merged := ime.text_buffer_string(&v.shell.composer)
		testing.expect(t, strings.contains(merged, "first half"), "merged draft must preserve text from new:")
		testing.expect(t, strings.contains(merged, "second half"), "merged draft must preserve text from new:ws_root")
		testing.expect(t, strings.contains(merged, "\n"), "merged draft must separate both sides with a newline")
	}

	// 2. Settings page: IME compose and commit must NOT enter hidden composer!
	{
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng := engine_create(make_mock_callbacks(&mock))
		defer engine_destroy(eng)
		desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
		v := view_create(eng, desc)
		defer view_destroy(v)
		pi_odin_view_set_active(v, true)
		pi_odin_view_focus(v, true)

		pi_odin_view_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
		view_insert_text(v, "existing")
		_ = pi_odin_view_frame(v, 1.0)

		settings_r := `{"type":"route","entry":"/at/w/ws_root/settings"}`
		pi_odin_view_page_message(v, string_to_str(settings_r))
		_ = pi_odin_view_frame(v, 1.05)
		testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)

		view_set_ime_composition(v, "zhong", 5, 0)
		testing.expect(t, !v.shell.ime_comp.active, "IME compose on Settings page must not activate")
		view_commit_ime_text(v, "中文提交")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "existing")
	}

	// 3. `extract_new_session_project_id`: when root_workspace is known, `/w/ws_proj/-/~new/ws_proj`
	//    must return "ws_proj" (NOT ""), while shape guessing still applies when root_workspace is unknown.
	testing.expect_value(t, proto.extract_new_session_project_id("/w/ws_proj/-/~new/ws_proj?app=pi.coding.app", "ws_root"), "ws_proj")
	testing.expect_value(t, proto.extract_new_session_project_id("/at/w/ws_proj/-/~new/ws_proj?app=pi.coding.app", "ws_root"), "ws_proj")
	testing.expect_value(t, proto.extract_new_session_project_id("/w/ws_root/-/~new/ws_root?app=pi.coding.app", "ws_root"), "")
	testing.expect_value(t, proto.extract_new_session_project_id("/w/ws_root/-/~new/ws_root?app=pi.coding.app", ""), "")
	testing.expect_value(t, proto.extract_new_session_project_id("/at/w/ws_root/-/~new/ws_root?app=pi.coding.app", ""), "")
	testing.expect_value(t, proto.extract_new_session_project_id("/at/w/ws_root/-/~new/ws_proj?app=pi.coding.app", ""), "ws_proj")
}

// ============================================================================
// S2-B P5: Cross-end shared JSON fixtures for git.status, git.diff,
//          settings.overview, and preferences + request builders + old-plugin
//          backward compatibility.
// ============================================================================

SHARED_FIXTURE_GIT_STATUS        :: #load("../../plugin/test/fixtures/git.status.json")
SHARED_FIXTURE_SETTINGS_OVERVIEW :: #load("../../plugin/test/fixtures/settings.overview.json")
SHARED_FIXTURE_PREFERENCES       :: #load("../../plugin/test/fixtures/preferences.json")

@(test)
test_p5_shared_fixtures_request_builders_and_backward_compat :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. Shared fixtures parsed into Stream_Store with exact field fidelity.
	proto.store_begin_topic_sub(&store, .Git_Status, "s4")
	ev_gs := proto.parse_stream_frame(&store, SHARED_FIXTURE_GIT_STATUS, true)
	testing.expect_value(t, ev_gs.kind, proto.Stream_Event_Kind.Git_Updated)
	testing.expect_value(t, store.git_status_state, proto.Git_Read_State.Normal)
	testing.expect_value(t, store.git_branch, "feat/s2b")
	testing.expect_value(t, store.git_base_branch, "main")
	testing.expect_value(t, len(store.git_changed_files), 1)
	testing.expect_value(t, store.git_changed_files[0].path, "plugin/stream.ts")
	testing.expect_value(t, len(store.git_changed_folders), 1)
	testing.expect_value(t, store.git_changed_folders[0].path, "dist/generated")
	testing.expect_value(t, store.git_changed_folders[0].files, 142)
	testing.expect(t, store.git_status_cut, "git.status fixture cut=true must be parsed")

	proto.store_begin_topic_sub(&store, .Settings_Overview, "s6")
	ev_set := proto.parse_stream_frame(&store, SHARED_FIXTURE_SETTINGS_OVERVIEW, true)
	testing.expect_value(t, ev_set.kind, proto.Stream_Event_Kind.Settings_Updated)
	testing.expect_value(t, len(store.settings_providers), 3)
	testing.expect_value(t, store.settings_providers[0].status, proto.Provider_Sign_In_Status.Signed_In)
	testing.expect_value(t, store.settings_providers[0].connected, true)
	testing.expect_value(t, store.settings_providers[1].status, proto.Provider_Sign_In_Status.Sign_In_Again)
	testing.expect_value(t, store.settings_providers[1].connected, false)
	testing.expect_value(t, store.settings_providers[2].status, proto.Provider_Sign_In_Status.Unknown)
	testing.expect_value(t, store.settings_providers[2].connected, false)

	proto.store_begin_topic_sub(&store, .Preferences, "s7")
	ev_pref := proto.parse_stream_frame(&store, SHARED_FIXTURE_PREFERENCES, true)
	testing.expect_value(t, ev_pref.kind, proto.Stream_Event_Kind.Preferences_Updated)
	testing.expect(t, store.pref_language_known, "preferences fixture must mark pref_language_known")
	testing.expect_value(t, store.pref_language, "zh-Hans")

	// 2. replace_git state transitions (noRepository, unavailable) & old-plugin omission compatibility.
	ops_norepo := `{"kind":"ops","subId":"s4","ops":[{"op":"replace_git","state":"noRepository","changedFiles":[]}]}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)ops_norepo, true)
	testing.expect_value(t, store.git_status_state, proto.Git_Read_State.No_Repository)
	testing.expect_value(t, len(store.git_changed_folders), 0)
	testing.expect(t, !store.git_status_cut, "cleared cut must reset to false")

	// Legacy plugin payload omitting all S2-B optional fields preserves existing behavior.
	legacy_set := `{"kind":"snap","subId":"s6","topic":"settings.overview","data":{"things":[],"providers":[{"id":"p_old","name":"Old","connected":true}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)legacy_set, true)
	testing.expect_value(t, len(store.settings_providers), 1)
	testing.expect_value(t, store.settings_providers[0].connected, true)
	testing.expect_value(t, store.settings_providers[0].status, proto.Provider_Sign_In_Status.Unknown)

	// 3. Request builders emit exact wire JSON for git scope/commit, git.patch, preferences sub, and preferences.set_language.
	sub_gs_auto := proto.build_sub_git_status(&store, "ses_1")
	defer delete(sub_gs_auto)
	testing.expect(t, strings.contains(sub_gs_auto, `"topic":"git.status"`) && strings.contains(sub_gs_auto, `"scope":"auto"`), "default git.status sub must include scope=auto")

	sub_gs_br := proto.build_sub_git_status(&store, "ses_1", .Branch, "abc123")
	defer delete(sub_gs_br)
	testing.expect(t, strings.contains(sub_gs_br, `"scope":"branch"`) && strings.contains(sub_gs_br, `"commit":"abc123"`), "git.status Branch sub must include scope=branch and commit")

	call_gp := proto.build_call_git_patch(&store, "ses_1", "m1", "/repo", "base", "head", "b.ts", "a.ts")
	defer delete(call_gp)
	testing.expect(t, strings.contains(call_gp, `"method":"git.patch"`) && strings.contains(call_gp, `"previous":"a.ts"`), "git.patch call must encode machine, root, from, to, path, previous")

	sub_pref := proto.build_sub_preferences(&store)
	defer delete(sub_pref)
	testing.expect(t, strings.contains(sub_pref, `"topic":"preferences"`) && strings.contains(sub_pref, `"params":{}`), "preferences sub must have empty params")

	call_zh := proto.build_call_preferences_set_language(&store, "zh-Hans")
	defer delete(call_zh)
	testing.expect(t, strings.contains(call_zh, `"method":"preferences.set_language"`) && strings.contains(call_zh, `"language":"zh-Hans"`), "set_language zh-Hans must encode string")

	call_null := proto.build_call_preferences_set_language(&store, "")
	defer delete(call_null)
	testing.expect(t, strings.contains(call_null, `"method":"preferences.set_language"`) && strings.contains(call_null, `"language":null`), "set_language empty string must encode null")
}

// ============================================================================
// S2-B P5: `preferences` subscribes automatically after hello, immediately
//          switches UI language for zh-Hans / en / other (displays en without
//          writing back) / null (system), ignores errors silently without
//          toast, and settles to zero idle frames.
// ============================================================================

@(test)
test_p5_preferences_live_language_switch_and_zero_idle :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	pref_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Preferences))
	defer delete(pref_sub)
	testing.expect(t, len(pref_sub) > 0, "hello must automatically subscribe preferences")

	// 1. Push zh-Hans via snap -> UI immediately switches to Simplified Chinese!
	snap_zh := strings.concatenate({`{"kind":"snap","subId":"`, pref_sub, `","topic":"preferences","data":{"language":"zh-Hans"}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_zh), c.size_t(len(snap_zh)), true)
	testing.expect_value(t, v.shell.i18n.pref, ui.Language_Pref.Zh_Hans)
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.Zh_Hans)
	testing.expect_value(t, ui.i18n_raw(&v.shell.i18n, .Rail_New), "新建")

	// 2. Push en via replace_preferences op -> UI immediately switches to English!
	ops_en := strings.concatenate({`{"kind":"ops","subId":"`, pref_sub, `","ops":[{"op":"replace_preferences","language":"en"}]}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ops_en), c.size_t(len(ops_en)), true)
	testing.expect_value(t, v.shell.i18n.pref, ui.Language_Pref.En)
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.En)
	testing.expect_value(t, ui.i18n_raw(&v.shell.i18n, .Rail_New), "New")

	// 3. Push unsupported language ("de") -> UI displays English and NEVER writes back preferences.set_language!
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	ops_de := strings.concatenate({`{"kind":"ops","subId":"`, pref_sub, `","ops":[{"op":"replace_preferences","language":"de"}]}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ops_de), c.size_t(len(ops_de)), true)
	testing.expect_value(t, v.shell.i18n.pref, ui.Language_Pref.En)
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.En)
	testing.expect_value(t, v.store.pref_language, "de")
	for m in mock.transport_sends {
		testing.expect(t, !strings.contains(m, `"preferences.set_language"`), "unsupported language tag must NEVER be overwritten")
	}

	// 4. Push null -> switches back to .System (follows system preference)!
	ops_null := strings.concatenate({`{"kind":"ops","subId":"`, pref_sub, `","ops":[{"op":"replace_preferences","language":null}]}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ops_null), c.size_t(len(ops_null)), true)
	testing.expect_value(t, v.shell.i18n.pref, ui.Language_Pref.System)
	testing.expect_value(t, v.store.pref_language, "")

	// 5. Subscription error (unavailable) keeps current language and shows NO toast!
	view_set_language_pref(v, .Zh_Hans)
	v.shell.toast_active = false
	err_pref := strings.concatenate({`{"kind":"error","subId":"`, pref_sub, `","code":"unavailable","message":"unregistered"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err_pref), c.size_t(len(err_pref)), true)
	testing.expect_value(t, v.shell.i18n.pref, ui.Language_Pref.Zh_Hans)
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.Zh_Hans)
	testing.expect(t, !v.shell.toast_active, "preferences subscription error must not pop toast")

	// 6. Settle and confirm zero idle frames!
	_ = pi_odin_view_frame(v, 5.0)
	_ = pi_odin_view_frame(v, 5.5)
	req_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, 6.0), "view must stop requesting frames after language switch settles")
	testing.expect_value(t, mock.request_frame_count, req_before)
}

// ============================================================================
// S2-C J1: Active session absent from `sessions.list` (e.g., shared session)
//          stays subscribed and sendable across `sessions.list` errors and
//          silent reconnects, while project routes are still never treated as sessions.
// ============================================================================

@(test)
test_j1_shared_session_survives_list_error_and_silent_reconnect :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	// Open a shared session route that is NOT in sessions.list.
	route_shared := `{"type":"route","entry":"/at/w/ses_shared?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_shared))

	// List arrives with only proj_1 and ses_other (ses_shared absent).
	sess_sub1 := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sess_sub1)
	snap_sessions := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub1, `","topic":"sessions.list","data":{"projects":[{"id":"proj_1","name":"Alpha"}],"rows":[{"id":"ses_other","title":"Other","run":"idle","updatedAt":1766563200000}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_sessions), c.size_t(len(snap_sessions)), true)

	testing.expect_value(t, v.store.active_session_id, "ses_shared")
	tr_sub1 := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries))
	defer delete(tr_sub1)
	testing.expect(t, len(tr_sub1) > 0, "shared session must subscribe transcript.entries once sessions.list is ready")

	// Clear recorded sends, then fail sessions.list.
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	err_sessions := strings.concatenate({`{"kind":"error","subId":"`, sess_sub1, `","code":"unavailable","message":"list down"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err_sessions), c.size_t(len(err_sessions)), true)

	// Transcript subscription MUST stay intact (not unsubscribed!) and target must remain .Session.
	rt_after_err := proto.resolve_coding_route_target(&v.store)
	testing.expect_value(t, rt_after_err.kind, proto.Coding_Route_Target_Kind.Session)
	testing.expect_value(t, rt_after_err.id, "ses_shared")
	testing.expect_value(t, proto.store_topic_sub_id(&v.store, .Transcript_Entries), tr_sub1)
	unsub_tr := strings.concatenate({`"subId":"`, tr_sub1, `"`}, context.temp_allocator)
	for s in mock.transport_sends {
		testing.expect(t, !(strings.contains(s, `"kind":"unsub"`) && strings.contains(s, unsub_tr)), "sessions.list error must NOT unsubscribe active shared transcript")
	}

	// Sending a message while sessions.list is Failed MUST still send to ses_shared!
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	pi_odin_view_text(v, string_to_str("still works during list error"))
	enter_ev := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
	_ = pi_odin_view_key(v, &enter_ev)
	sent_shared := false
	for s in mock.transport_sends {
		if strings.contains(s, `"method":"transcript.send"`) && strings.contains(s, `"session":"ses_shared"`) {
			sent_shared = true
		}
	}
	testing.expect(t, sent_shared, "must still send to already-opened shared session when sessions.list fails")

	// Silent reconnect (transport_open without closed + hello) BEFORE sessions.list arrives:
	// ses_shared must immediately resubscribe transcript.entries and stay sendable!
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	pi_odin_view_transport_open(v)
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	resub_tr := false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"transcript.entries"`) && strings.contains(s, `"session":"ses_shared"`) {
			resub_tr = true
		}
	}
	testing.expect(t, resub_tr, "silent reconnect must immediately resubscribe already-opened shared session without waiting for sessions.list")

	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	pi_odin_view_text(v, string_to_str("works right after reconnect"))
	_ = pi_odin_view_key(v, &enter_ev)
	sent_after_reconn := false
	for s in mock.transport_sends {
		if strings.contains(s, `"method":"transcript.send"`) && strings.contains(s, `"session":"ses_shared"`) {
			sent_after_reconn = true
		}
	}
	testing.expect(t, sent_after_reconn, "must still send to already-opened shared session right after silent reconnect")

	// H5 non-regression: navigating to a project route (proj_1) while list is NOT ready or once ready
	// must NEVER treat it as a session!
	route_proj := `{"type":"route","entry":"/at/w/proj_1?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_proj))
	rt_proj := proto.resolve_coding_route_target(&v.store)
	testing.expect_value(t, rt_proj.kind, proto.Coding_Route_Target_Kind.Project_Workspace)
	testing.expect_value(t, v.store.active_session_id, "")

	// Unseen ID while sessions.list is Loading must remain Unresolved_Id and block sending.
	route_unknown := `{"type":"route","entry":"/at/w/id_not_loaded_yet?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_unknown))
	rt_unknown := proto.resolve_coding_route_target(&v.store)
	testing.expect_value(t, rt_unknown.kind, proto.Coding_Route_Target_Kind.Unresolved_Id)
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	pi_odin_view_text(v, string_to_str("hold until list ready"))
	_ = pi_odin_view_key(v, &enter_ev)
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hold until list ready")
}

// ============================================================================
// S2-C J2: While route points to an unresolved Coding ID, chat pane shows
//          Loading (while sessions.list loads) or rail.load_failed + Retry
//          (retrying sessions.list) instead of "Select a session" empty hero.
// ============================================================================

@(test)
test_j2_unresolved_coding_route_shows_loading_or_list_retry :: proc(t: ^testing.T) {
	drawn_has :: proc(v: ^View, needle: string) -> bool {
		for cmd in v.shell.draw_list.cmds {
			if cmd.kind != .Text do continue
			if strings.contains(ui.draw_list_text_slice(&v.shell.draw_list, cmd.text), needle) do return true
		}
		return false
	}

	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	// Navigate to a session URL while sessions.list is still Loading.
	route_msg := `{"type":"route","entry":"/at/w/ses_pending?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_msg))
	_ = pi_odin_view_frame(v, 1.0)

	testing.expect(t, drawn_has(v, "Loading"), "unresolved route while sessions.list loads must show Loading")
	testing.expect(t, !drawn_has(v, "Select a session"), "unresolved route must NOT show start hero hint")

	// Fail sessions.list -> chat area must show rail.load_failed and Retry button that retries sessions.list!
	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sess_sub)
	err_msg := strings.concatenate({`{"kind":"error","subId":"`, sess_sub, `","code":"unavailable","message":"sessions backend offline"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err_msg), c.size_t(len(err_msg)), true)
	_ = pi_odin_view_frame(v, 1.5)

	testing.expect(t, drawn_has(v, "Could not load sessions."), "failed sessions.list must show rail.load_failed in chat pane")
	testing.expect(t, !drawn_has(v, "Select a session"), "failed sessions.list must NOT show start hero hint")

	// Find and click the chat pane's sessions retry button (`##chat_retry_sessions`).
	retry_box: ^ui.UI_Box = nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && b.text == "Retry" && b.rect.x0 > 260.0 {
			retry_box = b
			break
		}
	}
	testing.expect(t, retry_box != nil, "chat pane must render a Retry button for failed sessions.list")
	if retry_box != nil {
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		cx := (retry_box.rect.x0 + retry_box.rect.x1) * 0.5
		cy := (retry_box.rect.y0 + retry_box.rect.y1) * 0.5
		click_at(v, cx, cy, 2.0)
		retried_sessions := false
		for s in mock.transport_sends {
			if strings.contains(s, `"topic":"sessions.list"`) {
				retried_sessions = true
			}
		}
		testing.expect(t, retried_sessions, "clicking chat pane Retry must resubscribe sessions.list")
	}
}

// ============================================================================
// S2-C J3: Switching apps (window blur + refocus) while Composer is hidden
//          (Command Palette, Files pane in narrow mode, or Settings) preserves
//          composer focus restoration once Composer becomes visible again.
// ============================================================================

@(test)
test_j3_window_refocus_while_composer_hidden_restores_focus :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	route_coding := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_coding))
	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sess_sub)
	snap_sessions := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_sessions), c.size_t(len(snap_sessions)), true)

	// 1. Open Command Palette (hides Composer), blur window, refocus window, close palette with Esc.
	b_pal := ui.shortcut_binding_for(v.store.host_ctx.platform, .Command_Menu)
	cmd_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, b_pal.first.key), modifiers = b_pal.first.mods}
	_ = pi_odin_view_key(v, &cmd_k)
	testing.expect(t, v.shell.palette.open, "Cmd+K must open palette")

	view_set_focus(v, false)
	view_set_focus(v, true)

	esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Escape)}
	_ = pi_odin_view_key(v, &esc)
	testing.expect(t, !v.shell.palette.open, "Esc must close palette")
	_ = pi_odin_view_frame(v, 1.0)
	testing.expect(t, v.shell.composer_focused, "Composer focus must restore after closing palette following app switch")

	// Verify Backspace & Enter actually operate on Composer right away.
	pi_odin_view_text(v, string_to_str("ab"))
	bs := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Backspace)}
	_ = pi_odin_view_key(v, &bs)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "a")

	// 2. Narrow window showing Files pane (Composer hidden), blur + refocus, switch back to Chat.
	pi_odin_view_resize(v, 760, 800, 1.0)
	ui.panes_open_tab(&v.shell.panes, .Files)
	_ = pi_odin_view_frame(v, 1.5)
	testing.expect(t, !ui.shell_composer_visible(&v.shell, &v.store), "Composer must be hidden on Files pane in narrow window")

	view_set_focus(v, false)
	view_set_focus(v, true)

	ui.panes_open_tab(&v.shell.panes, .Chat, 0)
	_ = pi_odin_view_frame(v, 2.0)
	testing.expect(t, v.shell.composer_focused, "Composer focus must restore when returning from Files pane after app switch")

	// 3. Settings page (Composer hidden), blur + refocus, close Settings with Esc.
	b_settings := ui.shortcut_binding_for(v.store.host_ctx.platform, .Open_Settings)
	cmd_comma := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, b_settings.first.key), modifiers = b_settings.first.mods}
	_ = pi_odin_view_key(v, &cmd_comma)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	view_set_focus(v, false)
	view_set_focus(v, true)
	_ = pi_odin_view_key(v, &esc)
	_ = pi_odin_view_frame(v, 2.5)
	testing.expect(t, v.shell.composer_focused, "Composer focus must restore when returning from Settings after app switch")
}

// ============================================================================
// S2-C J4: Draft typed on a project route BEFORE sessions.list arrives is
//          migrated from `session:<proj>` to `new:<proj>` even if the user
//          navigated away before sessions.list became ready.
// ============================================================================

@(test)
test_j4_early_project_draft_migrated_after_leaving_route :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng := engine_create(make_mock_callbacks(&mock))
	defer engine_destroy(eng)
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	// 1. Navigate to proj_alpha BEFORE sessions.list arrives and type a draft.
	route_proj := `{"type":"route","entry":"/at/w/proj_alpha?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_proj))
	pi_odin_view_text(v, string_to_str("early project draft"))
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "early project draft")

	// 2. Leave proj_alpha (go to Inbox) BEFORE sessions.list arrives.
	route_inbox := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_inbox))

	// 3. sessions.list arrives confirming proj_alpha is a project.
	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List))
	defer delete(sess_sub)
	snap_sessions := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[{"id":"proj_alpha","name":"Alpha"}],"rows":[]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(snap_sessions), c.size_t(len(snap_sessions)), true)

	// 4. Return to proj_alpha -> early draft MUST be visible in the Composer!
	pi_odin_view_page_message(v, string_to_str(route_proj))
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "early project draft")
}

// ============================================================================
// S2-C K1: Cross-end shared fixtures for `files.tree`, `terminals.list`,
//          and `files.read` (including unavailable, error, total, truncated).
// ============================================================================

SHARED_FIXTURE_FILES_TREE             :: #load("../../plugin/test/fixtures/files.tree.json")
SHARED_FIXTURE_FILES_TREE_UNAVAILABLE :: #load("../../plugin/test/fixtures/files.tree.unavailable.json")
SHARED_FIXTURE_TERMINALS_LIST         :: #load("../../plugin/test/fixtures/terminals.list.json")
SHARED_FIXTURE_TERMINALS_UNAVAILABLE  :: #load("../../plugin/test/fixtures/terminals.list.unavailable.json")
SHARED_FIXTURE_FILES_READ             :: #load("../../plugin/test/fixtures/files.read.json")

@(test)
test_k1_shared_fixtures_and_protocol_parsing :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. files.tree fixture with `total` > len(entries)
	proto.store_begin_topic_sub(&store, .Files_Tree, "s8")
	ev_ft := proto.parse_stream_frame(&store, SHARED_FIXTURE_FILES_TREE, true)
	testing.expect_value(t, ev_ft.kind, proto.Stream_Event_Kind.Files_Updated)
	testing.expect_value(t, store.files_state, proto.Files_Read_State.Normal)
	testing.expect_value(t, store.files_path, "/repo")
	testing.expect_value(t, store.files_has_total, true)
	testing.expect_value(t, store.files_total, 245)
	testing.expect_value(t, len(store.files_entries), 2)

	// 2. files.tree unavailable fixture with raw upstream error
	proto.store_begin_topic_sub(&store, .Files_Tree, "s9")
	ev_ftu := proto.parse_stream_frame(&store, SHARED_FIXTURE_FILES_TREE_UNAVAILABLE, true)
	testing.expect_value(t, ev_ftu.kind, proto.Stream_Event_Kind.Files_Updated)
	testing.expect_value(t, store.files_state, proto.Files_Read_State.Unavailable)
	testing.expect_value(t, store.files_error, "EACCES: permission denied")
	testing.expect_value(t, store.files_has_total, false)

	// replace_tree op transitions back to normal with total
	op_rt := `{"kind":"ops","subId":"s9","ops":[{"op":"replace_tree","path":"/repo","total":12,"entries":[{"name":"main.odin","path":"/repo/main.odin","kind":"file","size":42}]}]}`
	ev_rt := proto.parse_stream_frame(&store, transmute([]u8)op_rt, true)
	testing.expect_value(t, ev_rt.kind, proto.Stream_Event_Kind.Files_Updated)
	testing.expect_value(t, store.files_state, proto.Files_Read_State.Normal)
	testing.expect_value(t, store.files_error, "")
	testing.expect_value(t, store.files_total, 12)

	// 3. terminals.list normal & unavailable fixtures + replace_terminals op
	proto.store_begin_topic_sub(&store, .Terminals_List, "s10")
	ev_tl := proto.parse_stream_frame(&store, SHARED_FIXTURE_TERMINALS_LIST, true)
	testing.expect_value(t, ev_tl.kind, proto.Stream_Event_Kind.Terminals_Updated)
	testing.expect_value(t, store.terminals_state, proto.Terminals_Read_State.Normal)
	testing.expect_value(t, len(store.terminals), 2)
	testing.expect_value(t, store.terminals[0].title, "zsh")
	testing.expect_value(t, store.terminals[0].running, true)
	testing.expect_value(t, store.terminals[1].running, false)

	proto.store_begin_topic_sub(&store, .Terminals_List, "s11")
	ev_tlu := proto.parse_stream_frame(&store, SHARED_FIXTURE_TERMINALS_UNAVAILABLE, true)
	testing.expect_value(t, ev_tlu.kind, proto.Stream_Event_Kind.Terminals_Updated)
	testing.expect_value(t, store.terminals_state, proto.Terminals_Read_State.Unavailable)
	testing.expect_value(t, len(store.terminals), 0)

	op_term := `{"kind":"ops","subId":"s11","ops":[{"op":"replace_terminals","rows":[]}]}`
	ev_top := proto.parse_stream_frame(&store, transmute([]u8)op_term, true)
	testing.expect_value(t, ev_top.kind, proto.Stream_Event_Kind.Terminals_Updated)
	testing.expect_value(t, store.terminals_state, proto.Terminals_Read_State.Normal)

	// 4. files.read fixture + truncated + stale-reply rejection
	call_req := proto.build_call_files_read(&store, "ses_alpha_1", "/repo/README.md")
	defer delete(call_req)
	testing.expect_value(t, store.open_file_status, proto.Topic_Status.Loading)
	ev_fr := proto.parse_stream_frame(&store, SHARED_FIXTURE_FILES_READ, true)
	testing.expect_value(t, ev_fr.kind, proto.Stream_Event_Kind.File_Content_Loaded)
	testing.expect_value(t, store.open_file_status, proto.Topic_Status.Ready)
	testing.expect_value(t, store.open_file_content, "# Demo\nLine 2\n")
	testing.expect_value(t, store.open_file_binary, false)
	testing.expect_value(t, store.open_file_truncated, false)
	testing.expect_value(t, store.open_file_size, 14)

	// Truncated files.read
	call_req2 := proto.build_call_files_read(&store, "ses_alpha_1", "/repo/big.log")
	defer delete(call_req2)
	trunc_res := `{"kind":"result","callId":"c2","data":{"path":"/repo/big.log","content":"abc","binary":false,"size":600000,"truncated":true}}`
	ev_fr2 := proto.parse_stream_frame(&store, transmute([]u8)trunc_res, true)
	testing.expect_value(t, ev_fr2.kind, proto.Stream_Event_Kind.File_Content_Loaded)
	testing.expect_value(t, store.open_file_truncated, true)
	testing.expect_value(t, store.open_file_size, 600000)
}

tjson_id :: proc(tpl, id: string) -> string {
	out, _ := strings.replace(tpl, "%s", id, 1, context.temp_allocator)
	return out
}

// ============================================================================
// S2-C K2: Coding Panes (Changes, Files, Terminals) — 5 states + unavailable
// ============================================================================

@(test)
test_k2_coding_pane_five_states_and_unavailable :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) || strings.contains(b.aria.label, needle) {
				return true
			}
		}
		return false
	}
	find_button :: proc(v: ^View, label: string) -> (ui.Rect, bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if (.Clickable in b.flags) && (b.text == label || b.aria.label == label) {
				return b.rect, true
			}
		}
		return {}, false
	}
	clear_sends :: proc(m: ^Mock_Host_State) {
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	t_now: f64 = 1.0

	// 1. Disconnected state for all three panes
	for kind in ([3]ui.Pane_Kind{.Changes, .Files, .Terminals}) {
		v.shell.panes.groups[1].active_tab = kind
		view_mark_dirty(v)
		_ = pi_odin_view_frame(v, t_now); t_now += 0.1
		testing.expectf(t, has_text(v, "Not connected"), "pane %v disconnected must show Not connected", kind)
	}

	// Connect + hello + sessions.list + open ses_alpha_1
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	route_s1 := `{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(route_s1))

	// ---- A. Changes: Loading, Failed+Retry, noRepository, Unavailable+Retry, Empty, Content ----
	v.shell.panes.groups[1].active_tab = .Changes
	sync_subscriptions(v)
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Changes loading state must show Loading")

	// Failed + Retry
	gs_err := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"git daemon unreachable"}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_err), c.size_t(len(gs_err)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load changes."), "Changes failed state must show error title")
	testing.expect(t, has_text(v, "git daemon unreachable"), "Changes failed state must show raw error")
	clear_sends(&mock)
	rbtn, rok := find_button(v, "Retry")
	testing.expect(t, rok, "Changes failed state must render Retry button")
	if rok {
		click_at(v, (rbtn.x0 + rbtn.x1) * 0.5, (rbtn.y0 + rbtn.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_gs := false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"git.status"`) && strings.contains(s, `"kind":"sub"`) do resub_gs = true
	}
	testing.expect(t, resub_gs, "Changes Retry must re-subscribe git.status")

	// noRepository
	gs_norepo := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"","baseBranch":"","state":"noRepository","changedFiles":[]}}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_norepo), c.size_t(len(gs_norepo)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "is not in a repository"), "Changes noRepository must show no_repository copy")

	// unavailable (reason="noFolder") + Retry
	gs_unavail := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"","baseBranch":"","state":"unavailable","reason":"noFolder","changedFiles":[]}}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_unavail), c.size_t(len(gs_unavail)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "does not work in a folder"), "Changes unavailable (noFolder) must show nowhere copy")
	clear_sends(&mock)
	ubtn, uok := find_button(v, "Retry")
	testing.expect(t, uok, "Changes unavailable must render Retry button")
	if uok {
		click_at(v, (ubtn.x0 + ubtn.x1) * 0.5, (ubtn.y0 + ubtn.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_gs = false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"git.status"`) && strings.contains(s, `"kind":"sub"`) do resub_gs = true
	}
	testing.expect(t, resub_gs, "Changes unavailable Retry must re-subscribe git.status")

	// Empty
	gs_empty := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"main","baseBranch":"main","changedFiles":[]}}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_empty), c.size_t(len(gs_empty)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "No changes"), "Changes empty must show No changes")

	// Content
	gs_data := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"feat/s2c","baseBranch":"main","changedFiles":[{"path":"src/app.odin","status":"M","additions":3,"deletions":1}]}}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_data), c.size_t(len(gs_data)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "src/app.odin"), "Changes content must render changed file path")

	// ---- B. Files: Loading, Failed+Retry, Unavailable+Retry, Empty, Content ----
	v.shell.panes.groups[1].active_tab = .Files
	sync_subscriptions(v)
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Files loading state must show Loading")

	ft_err := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"folder watch failed"}`, proto.store_topic_sub_id(&v.store, .Files_Tree))
	pi_odin_view_transport_recv(v, raw_data(ft_err), c.size_t(len(ft_err)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load folder."), "Files failed state must show error title")
	testing.expect(t, has_text(v, "folder watch failed"), "Files failed state must show raw error")
	clear_sends(&mock)
	if fb, fok := find_button(v, "Retry"); fok {
		click_at(v, (fb.x0 + fb.x1) * 0.5, (fb.y0 + fb.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_ft := false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"files.tree"`) && strings.contains(s, `"kind":"sub"`) do resub_ft = true
	}
	testing.expect(t, resub_ft, "Files failed Retry must re-subscribe files.tree")

	ft_unavail := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","state":"unavailable","error":"EACCES: denied","entries":[]}}`, proto.store_topic_sub_id(&v.store, .Files_Tree))
	pi_odin_view_transport_recv(v, raw_data(ft_unavail), c.size_t(len(ft_unavail)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load folder."), "Files unavailable must show load_failed copy (L7)")
	testing.expect(t, has_text(v, "EACCES: denied"), "Files unavailable must show raw upstream error")
	clear_sends(&mock)
	if fb, fok := find_button(v, "Retry"); fok {
		click_at(v, (fb.x0 + fb.x1) * 0.5, (fb.y0 + fb.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_ft = false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"files.tree"`) && strings.contains(s, `"kind":"sub"`) do resub_ft = true
	}
	testing.expect(t, resub_ft, "Files unavailable Retry must re-subscribe files.tree")

	ft_empty := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[]}}`, proto.store_topic_sub_id(&v.store, .Files_Tree))
	pi_odin_view_transport_recv(v, raw_data(ft_empty), c.size_t(len(ft_empty)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "This folder is empty"), "Files empty must show empty folder copy")

	ft_ok := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"main.odin","path":"/repo/main.odin","kind":"file","size":120}]}}`, proto.store_topic_sub_id(&v.store, .Files_Tree))
	pi_odin_view_transport_recv(v, raw_data(ft_ok), c.size_t(len(ft_ok)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "main.odin"), "Files content must render file entry")

	// ---- C. Terminals: Loading, Failed+Retry, Unavailable+Retry, Empty, Content (non-clickable rows + Classic card) ----
	v.shell.panes.groups[1].active_tab = .Terminals
	sync_subscriptions(v)
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Terminals loading state must show Loading")

	tm_err := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"terminal hub offline"}`, proto.store_topic_sub_id(&v.store, .Terminals_List))
	pi_odin_view_transport_recv(v, raw_data(tm_err), c.size_t(len(tm_err)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load terminals."), "Terminals failed state must show error title")
	testing.expect(t, has_text(v, "terminal hub offline"), "Terminals failed state must show raw error")
	clear_sends(&mock)
	if tb, tok := find_button(v, "Retry"); tok {
		click_at(v, (tb.x0 + tb.x1) * 0.5, (tb.y0 + tb.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_tm := false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"terminals.list"`) && strings.contains(s, `"kind":"sub"`) do resub_tm = true
	}
	testing.expect(t, resub_tm, "Terminals failed Retry must re-subscribe terminals.list")

	tm_unavail := tjson_id(`{"kind":"snap","subId":"%s","topic":"terminals.list","data":{"state":"unavailable","rows":[]}}`, proto.store_topic_sub_id(&v.store, .Terminals_List))
	pi_odin_view_transport_recv(v, raw_data(tm_unavail), c.size_t(len(tm_unavail)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "no working location"), "Terminals unavailable must show nowhere copy")
	clear_sends(&mock)
	if tb, tok := find_button(v, "Retry"); tok {
		click_at(v, (tb.x0 + tb.x1) * 0.5, (tb.y0 + tb.y1) * 0.5, t_now); t_now += 0.1
	}
	resub_tm = false
	for s in mock.transport_sends {
		if strings.contains(s, `"topic":"terminals.list"`) && strings.contains(s, `"kind":"sub"`) do resub_tm = true
	}
	testing.expect(t, resub_tm, "Terminals unavailable Retry must re-subscribe terminals.list")

	tm_empty := tjson_id(`{"kind":"snap","subId":"%s","topic":"terminals.list","data":{"rows":[]}}`, proto.store_topic_sub_id(&v.store, .Terminals_List))
	pi_odin_view_transport_recv(v, raw_data(tm_empty), c.size_t(len(tm_empty)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "No terminals in this session"), "Terminals empty must show empty copy")

	tm_ok := tjson_id(`{"kind":"snap","subId":"%s","topic":"terminals.list","data":{"rows":[{"id":"t1","title":"zsh — build","running":true},{"id":"t2","title":"test-runner","running":false}]}}`, proto.store_topic_sub_id(&v.store, .Terminals_List))
	pi_odin_view_transport_recv(v, raw_data(tm_ok), c.size_t(len(tm_ok)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "zsh — build"), "Terminals content must show real title")
	testing.expect(t, has_text(v, "Running"), "Terminals content must show Running status")
	testing.expect(t, has_text(v, "Exited"), "Terminals content must show Exited status")
	testing.expect(t, has_text(v, "Open in Classic"), "Terminals content must include Classic screen card")
	// K5 + SD-D D9: Terminal list rows are hover-only (0.06 tint) and must NOT be clickable/selectable.
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == "zsh — build" || b.text == "test-runner" {
			testing.expect(t, !(.Clickable in b.flags) && !(.Hoverable in b.flags), "Terminal list row text must not be clickable/hoverable")
			if b.parent != nil && b.parent.parent != nil {
				row := b.parent.parent
				testing.expect(t, !(.Clickable in row.flags) && (.Hoverable in row.flags), "Terminal list row card must be hover-only and non-clickable")
			}
		}
	}
}

// ============================================================================
// S2-C K2: Pane visibility unsub/resub, 3-session switch sub count, stale subId
// ============================================================================

@(test)
test_k2_coding_pane_subscription_lifecycle_and_stale_subid :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	// Simulated server tracking active subId -> topic
	server_subs := make(map[string]string)
	defer {
		for k, val in server_subs {
			delete(k)
			delete(val)
		}
		delete(server_subs)
	}
	processed := 0
	apply_server_frames :: proc(m: ^Mock_Host_State, processed: ^int, subs: ^map[string]string) {
		for processed^ < len(m.transport_sends) {
			raw := m.transport_sends[processed^]
			processed^ += 1
			val, err := json.parse_string(raw)
			if err != .None do continue
			defer json.destroy_value(val)
			obj, ok := val.(json.Object)
			if !ok do continue
			kind, _ := obj["kind"].(json.String)
			sid, _ := obj["subId"].(json.String)
			if kind == "sub" && len(sid) > 0 {
				topic, _ := obj["topic"].(json.String)
				if prev, exists := subs^[sid]; exists {
					delete(prev)
					subs^[sid] = strings.clone(topic)
				} else {
					subs^[strings.clone(sid)] = strings.clone(topic)
				}
			} else if kind == "unsub" && len(sid) > 0 {
				if prev_k, prev_v := delete_key(subs, sid); len(prev_k) > 0 {
					delete(prev_k)
					delete(prev_v)
				}
			}
		}
	}
	count_topic :: proc(subs: ^map[string]string, topic: string) -> int {
		n := 0
		for _, v in subs {
			if v == topic do n += 1
		}
		return n
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	three_sess := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Two","run":"idle","updatedAt":1766563100000},{"id":"ses_3","title":"Three","run":"idle","updatedAt":1766563000000}]}}`, s_sub)
	pi_odin_view_transport_recv(v, raw_data(three_sess), c.size_t(len(three_sess)), true)

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)

	// Open ses_1 with Changes visible -> sessions.list + inbox.list + preferences + transcript + models.list + session.dock + git.status = 7 (S7-B removed git.diff)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
	apply_server_frames(&mock, &processed, &server_subs)
	testing.expect_value(t, len(server_subs), 7)
	testing.expect_value(t, count_topic(&server_subs, "models.list"), 1)
	testing.expect_value(t, count_topic(&server_subs, "session.dock"), 1)
	testing.expect_value(t, count_topic(&server_subs, "git.status"), 1)
	testing.expect_value(t, count_topic(&server_subs, "git.diff"), 0)

	old_gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status))
	defer delete(old_gs_sub)

	// Hide Changes by switching right pane to Files -> git.status & git.diff unsub, files.tree sub (total = 7)
	v.shell.panes.groups[1].active_tab = .Files
	sync_subscriptions(v)
	apply_server_frames(&mock, &processed, &server_subs)
	testing.expect_value(t, len(server_subs), 7)
	testing.expect_value(t, count_topic(&server_subs, "git.status"), 0)
	testing.expect_value(t, count_topic(&server_subs, "git.diff"), 0)
	testing.expect_value(t, count_topic(&server_subs, "files.tree"), 1)

	// Switch to Terminals -> files.tree unsub, terminals.list sub (total = 7)
	v.shell.panes.groups[1].active_tab = .Terminals
	sync_subscriptions(v)
	apply_server_frames(&mock, &processed, &server_subs)
	testing.expect_value(t, len(server_subs), 7)
	testing.expect_value(t, count_topic(&server_subs, "files.tree"), 0)
	testing.expect_value(t, count_topic(&server_subs, "terminals.list"), 1)

	// Collapse to single pane (Chat only) -> terminals.list unsub (total = 6)
	ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
	sync_subscriptions(v)
	apply_server_frames(&mock, &processed, &server_subs)
	testing.expect_value(t, len(server_subs), 6)
	testing.expect_value(t, count_topic(&server_subs, "terminals.list"), 0)

	// Restore split with Changes and switch across 3 sessions: ses_1 -> ses_2 -> ses_3
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	sync_subscriptions(v)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`))
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_3?app=pi.coding.app"}`))
	apply_server_frames(&mock, &processed, &server_subs)
	testing.expect_value(t, len(server_subs), 7)
	testing.expect_value(t, count_topic(&server_subs, "models.list"), 1)
	testing.expect_value(t, count_topic(&server_subs, "session.dock"), 1)
	testing.expect_value(t, count_topic(&server_subs, "transcript.entries"), 1)
	testing.expect_value(t, count_topic(&server_subs, "git.status"), 1)
	testing.expect_value(t, count_topic(&server_subs, "git.diff"), 0)

	// Late snap with old ses_1 subId must be completely discarded!
	stale_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"stale-branch","baseBranch":"main","changedFiles":[{"path":"stale.odin","status":"M","additions":9,"deletions":0}]}}`, old_gs_sub)
	pi_odin_view_transport_recv(v, raw_data(stale_snap), c.size_t(len(stale_snap)), true)
	testing.expect_value(t, len(v.store.git_changed_files), 0)
	testing.expect_value(t, v.store.git_branch, "")
	testing.expect_value(t, proto.store_topic_status(&v.store, .Git_Status), proto.Topic_Status.Loading)
}

// ============================================================================
// S2-C K3: Changes scope per-session, file select, multi-hunk, statuses,
//          folders/cut/truncated, binary/no-text-change, tab badge, no Unified/Split
// ============================================================================

@(test)
test_k3_changes_scope_persistence_hunks_statuses_and_edge_cases :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) || strings.contains(b.aria.label, needle) {
				return true
			}
		}
		return false
	}
	find_box :: proc(v: ^View, exact: string) -> (ui.Rect, bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if (.Clickable in b.flags) && (b.text == exact || b.aria.label == exact) {
				return b.rect, true
			}
		}
		return {}, false
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_a","title":"A","run":"idle","updatedAt":1766563200000},{"id":"ses_b","title":"B","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	pi_odin_view_transport_recv(v, raw_data(sess_snap), c.size_t(len(sess_snap)), true)

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	t_now: f64 = 1.0

	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// S7-C C11: Unified/Split segmented control is now live and defaults to Unified.
	testing.expect(t, has_text(v, "Unified"), "Changes must show live Unified control")
	testing.expect(t, has_text(v, "Split"), "Changes must show live Split control")
	testing.expect_value(t, v.shell.changes_layout, ui.Changes_Diff_Layout.Unified)
	testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Auto)

	// Feed git.status with statuses + folders + cut + binary file + mode-only file (S7-B data plane)
	gs_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_a","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/k3","baseBranch":"main","cut":true,"folders":[{"path":"assets/generated","files":140}],"changedFiles":[{"path":"a.odin","status":"A","additions":10,"deletions":0},{"path":"m.odin","status":"M","additions":4,"deletions":2},{"path":"d.odin","status":"D","additions":0,"deletions":5},{"path":"r.odin","status":"R","previous":"old_r.odin","additions":1,"deletions":1},{"path":"c.odin","status":"C","additions":2,"deletions":0},{"path":"t.odin","status":"T","additions":0,"deletions":0},{"path":"icon.png","status":"M","additions":0,"deletions":0,"binary":true},{"path":"mode.sh","status":"M","additions":0,"deletions":0}]}}`, proto.store_topic_sub_id(&v.store, .Git_Status))
	pi_odin_view_transport_recv(v, raw_data(gs_snap), c.size_t(len(gs_snap)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.2
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1 // 150ms dwell dispatches git.patch calls

	// Reply to git.patch for a.odin (multi-hunk truncated) and mode.sh (no text change)
	for msg in mock.transport_sends {
		if !strings.contains(msg, `"method":"git.patch"`) do continue
		pval, perr := json.parse_string(msg)
		if perr != .None do continue
		defer json.destroy_value(pval)
		obj, ok := pval.(json.Object)
		if !ok do continue
		cid, _ := obj["callId"].(json.String)
		params, _ := obj["params"].(json.Object)
		path, _ := params["path"].(json.String)
		if path == "a.odin" {
			res := tjson_id(`{"kind":"result","callId":"%s","data":{"text":"diff --git a/a.odin b/a.odin\n--- /dev/null\n+++ b/a.odin\n@@ -1,2 +1,3 @@\n package demo\n+x := 1\n@@ -20,2 +21,2 @@\n-old_fn()\n+new_fn()\n","cut":true}}`, cid)
			pi_odin_view_transport_recv(v, raw_data(res), c.size_t(len(res)), true)
		} else if path == "mode.sh" {
			res := tjson_id(`{"kind":"result","callId":"%s","data":{"text":"diff --git a/mode.sh b/mode.sh\nold mode 100644\nnew mode 100755\n","cut":false}}`, cid)
			pi_odin_view_transport_recv(v, raw_data(res), c.size_t(len(res)), true)
		}
	}
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// Verify statuses (Modified has NO pill per B11), folders, cut, multi-hunks, truncated notice, binary & no-text notes
	testing.expect(t, has_text(v, "Added"), "Added status badge")
	testing.expect(t, !has_text(v, "Modified"), "B11: Modified files must NOT show status badge")
	testing.expect(t, has_text(v, "Deleted"), "Deleted status badge")
	testing.expect(t, has_text(v, "Renamed"), "Renamed status badge")
	testing.expect(t, has_text(v, "Copied"), "Copied status badge")
	testing.expect(t, has_text(v, "Type changed"), "Typechange status badge")
	testing.expect(t, has_text(v, "assets/generated"), "Collapsed folder path")
	testing.expect(t, has_text(v, "140 files"), "Collapsed folder count")
	testing.expect(t, has_text(v, "More files changed than are listed."), "Cut banner")
	testing.expect(t, has_text(v, "@@ -1 +1 @@"), "First hunk header")
	testing.expect(t, has_text(v, "@@ -20 +21 @@"), "Second hunk header")
	testing.expect(t, has_text(v, "This diff is too large"), "Truncated diff banner")
	testing.expect(t, has_text(v, "Binary file"), "Binary diff must show binary explanation")

	// Switch scope to Branch -> clears old content immediately, enters Loading, resubscribes with scope="branch"
	old_gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status))
	defer delete(old_gs_sub)
	prev_sends := len(mock.transport_sends)
	if bbtn, ok := find_box(v, "Branch"); ok {
		click_at(v, (bbtn.x0 + bbtn.x1) * 0.5, (bbtn.y0 + bbtn.y1) * 0.5, t_now); t_now += 0.1
	} else {
		testing.fail_now(t, "Branch scope button not found")
	}
	testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Branch)
	testing.expect_value(t, len(v.store.git_changed_files), 0)
	testing.expect_value(t, proto.store_topic_status(&v.store, .Git_Status), proto.Topic_Status.Loading)
	saw_branch_sub := false
	for i := prev_sends; i < len(mock.transport_sends); i += 1 {
		if strings.contains(mock.transport_sends[i], `"topic":"git.status"`) && strings.contains(mock.transport_sends[i], `"scope":"branch"`) {
			saw_branch_sub = true
		}
	}
	testing.expect(t, saw_branch_sub, "Switching to Branch must re-subscribe git.status with scope=branch")

	// Late snap for old Uncommitted subId must be discarded
	late_uncomm := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"branch":"feat/k3","baseBranch":"main","changedFiles":[{"path":"late.odin","status":"M","additions":1,"deletions":0}]}}`, old_gs_sub)
	pi_odin_view_transport_recv(v, raw_data(late_uncomm), c.size_t(len(late_uncomm)), true)
	testing.expect_value(t, len(v.store.git_changed_files), 0)

	// Switch to ses_b -> defaults to Auto (B8); switch back to ses_a -> remembers Branch!
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_b?app=pi.coding.app"}`))
	testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Auto)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_a?app=pi.coding.app"}`))
	testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Branch)
}

// ============================================================================
// S2-C K4: Files directory nav bounds, hidden count, files.read states & stale reply
// ============================================================================

@(test)
test_k4_files_navigation_bounds_and_read_states :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) || strings.contains(b.aria.label, needle) {
				return true
			}
		}
		return false
	}
	find_btn :: proc(v: ^View, exact: string) -> (ui.Rect, bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if (.Clickable in b.flags) && (b.text == exact || b.aria.label == exact) {
				return b.rect, true
			}
		}
		return {}, false
	}
	last_call_id :: proc(m: ^Mock_Host_State) -> string {
		for i := len(m.transport_sends) - 1; i >= 0; i -= 1 {
			if !strings.contains(m.transport_sends[i], `"method":"files.read"`) do continue
			val, err := json.parse_string(m.transport_sends[i])
			if err != .None do continue
			defer json.destroy_value(val)
			if obj, ok := val.(json.Object); ok {
				if cid, cok := obj["callId"].(json.String); cok {
					return strings.clone(cid, context.temp_allocator)
				}
			}
		}
		return ""
	}

	// Unit boundary check on actual path helpers (`path_is_below` / `path_parent`)
	d_eq, ok_eq := proto.path_is_below("/repo", "/repo")
	testing.expect(t, ok_eq && d_eq == 0, "at root has depth 0")
	_, ok_sib := proto.path_is_below("/repo", "/repo2")
	testing.expect(t, !ok_sib, "prefix sibling is not a child")
	d_ch, ok_ch := proto.path_is_below("/repo", "/repo/src")
	testing.expect(t, ok_ch && d_ch == 1, "child is below root")
	par1, _ := proto.path_parent("/repo/src", context.temp_allocator)
	testing.expect_value(t, par1, "/repo")
	par2, _ := proto.path_parent("/repo/src/ui", context.temp_allocator)
	testing.expect_value(t, par2, "/repo/src")

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Two","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	pi_odin_view_transport_recv(v, raw_data(sess_snap), c.size_t(len(sess_snap)), true)

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	t_now: f64 = 1.0
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))

	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	root_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_1","path":"/repo","total":205,"entries":[{"name":"src","path":"/repo/src","kind":"dir","size":0},{"name":"main.odin","path":"/repo/main.odin","kind":"file","size":80},{"name":"logo.png","path":"/repo/logo.png","kind":"file","size":512}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(root_snap), c.size_t(len(root_snap)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// S7-A A5/A6: At working folder root: old "Parent folder" button is gone, replaced by "Parent folders" PathMenu trigger; hidden count notice shown (205 - 3 = 202)
	_, has_up := find_btn(v, "Parent folder")
	testing.expect(t, !has_up, "Old Parent folder button must NOT appear")
	testing.expect(t, has_text(v, "202 more not shown"), "Hidden items count notice must appear when total > len(entries)")

	// S7-A A5: Clicking directory `src` expands it in-place via files.list instead of changing root
	if dr, ok := find_btn(v, "src"); ok {
		click_at(v, (dr.x0 + dr.x1) * 0.5, (dr.y0 + dr.y1) * 0.5, t_now); t_now += 0.1
	} else {
		testing.fail_now(t, "src folder row not found")
	}
	testing.expect_value(t, v.shell.files_browse_path, "")
	testing.expect(t, "/repo/src" in v.shell.files_tree.expanded, "Clicking src must expand /repo/src in-place")
	// Extract the files.list callId and reply with app.odin
	cid_list := ""
	for i := len(mock.transport_sends) - 1; i >= 0; i -= 1 {
		if !strings.contains(mock.transport_sends[i], `"method":"files.list"`) do continue
		val, err := json.parse_string(mock.transport_sends[i])
		if err != .None do continue
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			if cid, cok := obj["callId"].(json.String); cok {
				cid_list = strings.clone(cid, context.temp_allocator)
				break
			}
		}
	}
	testing.expect(t, len(cid_list) > 0, "Expanding src must send a files.list call")
	list_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/src","entries":[{"name":"app.odin","path":"/repo/src/app.odin","kind":"file","size":50}]}}`, cid_list)
	pi_odin_view_transport_recv(v, raw_data(list_res), c.size_t(len(list_res)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "app.odin"), "Expanded src must display app.odin in-place")

	// Collapse `src` again before testing file reads
	if dr, ok := find_btn(v, "src"); ok {
		click_at(v, (dr.x0 + dr.x1) * 0.5, (dr.y0 + dr.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect(t, !("/repo/src" in v.shell.files_tree.expanded), "Clicking expanded src must collapse it")
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// Click main.odin -> files.read Loading -> test stale reply discarded when switching to logo.png
	if fr, ok := find_btn(v, "main.odin"); ok {
		click_at(v, (fr.x0 + fr.x1) * 0.5, (fr.y0 + fr.y1) * 0.5, t_now); t_now += 0.1
	}
	cid_main := strings.clone(last_call_id(&mock))
	defer delete(cid_main)
	testing.expect_value(t, v.store.open_file_status, proto.Topic_Status.Loading)

	// Immediately click logo.png before main.odin replies
	if lr, ok := find_btn(v, "logo.png"); ok {
		click_at(v, (lr.x0 + lr.x1) * 0.5, (lr.y0 + lr.y1) * 0.5, t_now); t_now += 0.1
	}
	cid_logo := strings.clone(last_call_id(&mock))
	defer delete(cid_logo)

	// Late reply for main.odin must be discarded!
	late_main := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/main.odin","content":"package stale\n","binary":false,"size":14}}`, cid_main)
	pi_odin_view_transport_recv(v, raw_data(late_main), c.size_t(len(late_main)), true)
	testing.expect_value(t, v.store.open_file_status, proto.Topic_Status.Loading)
	testing.expect_value(t, v.store.open_file_content, "")

	// Reply for logo.png (binary)
	res_bin := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/logo.png","content":"","binary":true,"size":512}}`, cid_logo)
	pi_odin_view_transport_recv(v, raw_data(res_bin), c.size_t(len(res_bin)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Binary file"), "Binary files.read must show binary explanation")

	// Click main.odin again -> truncated text + uniform foreground color (no keyword color guessing)
	if fr, ok := find_btn(v, "main.odin"); ok {
		click_at(v, (fr.x0 + fr.x1) * 0.5, (fr.y0 + fr.y1) * 0.5, t_now); t_now += 0.1
	}
	cid_trunc := strings.clone(last_call_id(&mock))
	defer delete(cid_trunc)
	res_trunc := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/main.odin","content":"package main\n// comment\nimport \"core:fmt\"\n","binary":false,"size":600000,"truncated":true}}`, cid_trunc)
	pi_odin_view_transport_recv(v, raw_data(res_trunc), c.size_t(len(res_trunc)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "512 KB"), "Truncated file must show 512 KB banner")
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == "package main" || b.text == "// comment" || b.text == `import "core:fmt"` {
			testing.expect_value(t, b.style.text_color, v.shell.theme.foreground)
		}
	}

	// Failed files.read + Retry
	if fr, ok := find_btn(v, "main.odin"); ok {
		click_at(v, (fr.x0 + fr.x1) * 0.5, (fr.y0 + fr.y1) * 0.5, t_now); t_now += 0.1
	}
	cid_err := strings.clone(last_call_id(&mock))
	defer delete(cid_err)
	err_res := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"ENOENT: missing"}`, cid_err)
	pi_odin_view_transport_recv(v, raw_data(err_res), c.size_t(len(err_res)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not read file."), "Failed files.read must show read_failed copy")
	testing.expect(t, has_text(v, "ENOENT: missing"), "Failed files.read must show raw error")
	prev_sends := len(mock.transport_sends)
	if rbtn, ok := find_btn(v, "Retry"); ok {
		click_at(v, (rbtn.x0 + rbtn.x1) * 0.5, (rbtn.y0 + rbtn.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect(t, len(mock.transport_sends) > prev_sends && strings.contains(mock.transport_sends[len(mock.transport_sends) - 1], `"method":"files.read"`), "Files read Retry must resend files.read")

	// Disconnect while files.read is Loading -> must transition to Failed (retryable, never stuck Loading)
	testing.expect_value(t, v.store.open_file_status, proto.Topic_Status.Loading)
	pi_odin_view_transport_closed(v, 1006)
	testing.expect_value(t, v.store.open_file_status, proto.Topic_Status.Failed)

	// Reconnect, request files.read in ses_1, then switch to ses_2 -> late reply from ses_1 must be discarded!
	pi_odin_view_transport_open(v)
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	sess_snap2 := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Two","run":"idle","updatedAt":1766563100000}]}}`, proto.store_topic_sub_id(&v.store, .Sessions_List))
	pi_odin_view_transport_recv(v, raw_data(sess_snap2), c.size_t(len(sess_snap2)), true)
	req_s1 := proto.build_call_files_read(&v.store, "ses_1", "/repo/main.odin")
	defer delete(req_s1)
	s1_cid := ""
	defer delete(s1_cid)
	if val, err := json.parse_string(req_s1); err == .None {
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			if cid, cok := obj["callId"].(json.String); cok {
				s1_cid = strings.clone(cid)
			}
		}
	}
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`))
	late_s1 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/main.odin","content":"stale from ses_1","binary":false,"size":16}}`, s1_cid)
	pi_odin_view_transport_recv(v, raw_data(late_s1), c.size_t(len(late_s1)), true)
	testing.expect_value(t, v.store.open_file_content, "")
	testing.expect_value(t, v.store.open_file_status, proto.Topic_Status.Disconnected)
}

// ============================================================================
// S2-C K6: Tool & Thinking independent folding, defaults, streaming & reconnect
// ============================================================================

@(test)
test_k6_tool_and_thinking_independent_folding :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) {
				return true
			}
		}
		return false
	}
	find_nth_clickable_by_label :: proc(v: ^View, label: string, nth: int) -> (ui.Rect, bool) {
		matches := make([dynamic]ui.Rect, context.temp_allocator)
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if (.Clickable in b.flags) && b.aria.label == label {
				append(&matches, b.rect)
			}
		}
		// Sort top-to-bottom by y0
		for i := 0; i < len(matches); i += 1 {
			for j := i + 1; j < len(matches); j += 1 {
				if matches[j].y0 < matches[i].y0 {
					matches[i], matches[j] = matches[j], matches[i]
				}
			}
		}
		if nth >= 0 && nth < len(matches) {
			return matches[nth], true
		}
		return {}, false
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Two","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	pi_odin_view_transport_recv(v, raw_data(sess_snap), c.size_t(len(sess_snap)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))

	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	tr_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"a1","role":"assistant","thinking":"THK_ONE","text":"Answer 1"},{"id":"a2","role":"assistant","thinking":"THK_TWO","text":"Answer 2"},{"id":"t_done","role":"tool","toolName":"grep","toolStatus":"done","text":"OUT_DONE"},{"id":"t_run","role":"tool","toolName":"build","toolStatus":"running","text":"OUT_RUN"},{"id":"t_err","role":"tool","toolName":"deploy","toolStatus":"error","text":"OUT_ERR"}]}}`, tr_sub)
	pi_odin_view_transport_recv(v, raw_data(tr_snap), c.size_t(len(tr_snap)), true)

	t_now: f64 = 1.0
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// Defaults: both Thinking collapsed; done tool collapsed; running & error tools expanded
	testing.expect(t, !has_text(v, "THK_ONE"), "Thinking a1 must be collapsed by default")
	testing.expect(t, !has_text(v, "THK_TWO"), "Thinking a2 must be collapsed by default")
	testing.expect(t, !has_text(v, "OUT_DONE"), "Done tool output must be collapsed by default")
	testing.expect(t, has_text(v, "OUT_RUN"), "Running tool output must be expanded by default")
	testing.expect(t, has_text(v, "OUT_ERR"), "Error tool output must be expanded by default")

	// Expand a1 Thinking -> ONLY a1 expands, a2 stays collapsed
	if r, ok := find_nth_clickable_by_label(v, "Thought", 0); ok {
		click_at(v, (r.x0 + r.x1) * 0.5, (r.y0 + r.y1) * 0.5, t_now); t_now += 0.1
	} else {
		testing.fail_now(t, "a1 thinking header not found")
	}
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "THK_ONE"), "a1 thinking must expand after click")
	testing.expect(t, !has_text(v, "THK_TWO"), "a2 thinking must remain collapsed")

	// Expand t_done (`grep`) and collapse t_run (`build`) independently
	if r, ok := find_nth_clickable_by_label(v, "grep", 0); ok {
		click_at(v, (r.x0 + r.x1) * 0.5, (r.y0 + r.y1) * 0.5, t_now); t_now += 0.1
	} else {
		testing.fail_now(t, "grep tool header not found")
	}
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	if r, ok := find_nth_clickable_by_label(v, "build", 0); ok {
		click_at(v, (r.x0 + r.x1) * 0.5, (r.y0 + r.y1) * 0.5, t_now); t_now += 0.1
	} else {
		testing.fail_now(t, "build tool header not found")
	}
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "OUT_DONE"), "t_done must expand after click")
	testing.expect(t, !has_text(v, "OUT_RUN"), "t_run must collapse after click")
	testing.expect(t, has_text(v, "OUT_ERR"), "t_err must remain expanded")

	// Streaming ops (append_thinking + upsert_entry changing t_run status to done) must preserve user overrides
	tr_ops := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"append_thinking","entryId":"a1","delta":"_MORE"},{"op":"upsert_entry","entry":{"id":"t_run","role":"tool","toolName":"build","toolStatus":"done","text":"OUT_RUN_FINAL"}}]}`, proto.store_topic_sub_id(&v.store, .Transcript_Entries))
	pi_odin_view_transport_recv(v, raw_data(tr_ops), c.size_t(len(tr_ops)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "THK_ONE_MORE"), "a1 thinking must stay expanded across streaming append")
	testing.expect(t, has_text(v, "OUT_DONE"), "t_done must stay expanded across streaming ops")
	testing.expect(t, !has_text(v, "OUT_RUN_FINAL"), "t_run must stay collapsed across upsert_entry")

	// Disconnect + reconnect on same session preserves user overrides
	pi_odin_view_transport_closed(v, 1006)
	pi_odin_view_transport_open(v)
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	tr_sub2 := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	tr_snap2 := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a1","role":"assistant","thinking":"THK_ONE_MORE","text":"Answer 1"},{"id":"t_done","role":"tool","toolName":"grep","toolStatus":"done","text":"OUT_DONE"}]}}`, tr_sub2)
	pi_odin_view_transport_recv(v, raw_data(tr_snap2), c.size_t(len(tr_snap2)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "THK_ONE_MORE"), "a1 thinking must remain expanded after reconnect")
	testing.expect(t, has_text(v, "OUT_DONE"), "t_done must remain expanded after reconnect")

	// Switching to ses_2 clears per-entry overrides
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`))
	testing.expect_value(t, len(v.shell.thinking_fold_overrides), 0)
	testing.expect_value(t, len(v.shell.tool_fold_overrides), 0)
}

// ============================================================================
// S2-C K7: 10,000-line File & 10,000-line Diff virtualization, pre-wrap resize,
//          scroll-to-bottom visibility, and zero idle frames
// ============================================================================

@(test)
test_k7_virtualized_10000_lines_file_and_diff :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) {
				return true
			}
		}
		return false
	}
	settle_frames :: proc(v: ^View, t_now: ^f64) {
		for _ in 0 ..< 10 {
			if !pi_odin_view_frame(v, t_now^) do break
			t_now^ += 0.1
		}
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))

	// ---- Part A: 10,000-line File with long pre-wrap lines ----
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	sync_subscriptions(v)

	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"huge.txt","path":"/repo/huge.txt","kind":"file","size":300000}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(ft_snap), c.size_t(len(ft_snap)), true)

	// Build a 10,000-line file where every 50th line is a long line that wraps when narrow
	fb: strings.Builder
	strings.builder_init(&fb)
	defer strings.builder_destroy(&fb)
	for i in 1 ..= 10000 {
		if i % 50 == 0 {
			fmt.sbprintf(&fb, "line_%d long wrapped segment alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega\n", i)
		} else {
			fmt.sbprintf(&fb, "line_%d content\n", i)
		}
	}
	v.store.open_file_status = .Ready
	delete(v.store.open_file_session); v.store.open_file_session = strings.clone("ses_alpha_1")
	delete(v.store.open_file_path); v.store.open_file_path = strings.clone("/repo/huge.txt")
	delete(v.store.open_file_content); v.store.open_file_content = strings.clone(strings.to_string(fb))
	v.store.open_file_rev += 1

	t_now: f64 = 1.0
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	// 1. Box count strictly capped (< 450 boxes vs 10,000 lines * 3 boxes = 30,000!)
	box_count_top := len(v.shell.ui.box_cache)
	testing.expectf(t, box_count_top < 450, "10,000-line file must cap UI boxes per frame, got %d", box_count_top)
	testing.expect(t, has_text(v, "line_1 content"), "Top of 10,000-line file must show line_1")
	testing.expect(t, !has_text(v, "line_10000 content"), "Line 10000 must not be materialized when scrolled to top")

	find_largest_scroll_box :: proc(v: ^View) -> (^ui.UI_Box, bool) {
		best: ^ui.UI_Box = nil
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if .Scroll_Y in b.flags {
				if best == nil || b.view_bounds.y > best.view_bounds.y {
					best = b
				}
			}
		}
		return best, best != nil
	}

	// 2. Measure total height at 1440dp, resize narrower to 920dp, verify height increases due to pre-wrap!
	viewer_box, vok := find_largest_scroll_box(v)
	testing.expect(t, vok, "files viewer scroll box must exist")
	h_wide := viewer_box.view_bounds.y
	testing.expect(t, h_wide > 180000.0, "10,000-line file total scroll height must reflect all lines")

	pi_odin_view_resize(v, 920, 900, 1.0)
	settle_frames(v, &t_now)
	viewer_box, _ = find_largest_scroll_box(v)
	h_narrow := viewer_box.view_bounds.y
	testing.expectf(t, h_narrow > h_wide + 100.0, "Narrower window must increase wrapped height (wide=%.1f, narrow=%.1f)", h_wide, h_narrow)

	// Restore width, scroll to bottom, verify last line `line_10000` is visible & box count still capped
	pi_odin_view_resize(v, 1440, 900, 1.0)
	settle_frames(v, &t_now)
	viewer_box, _ = find_largest_scroll_box(v)
	max_scroll := max(0.0, viewer_box.view_bounds.y - ui.rect_h(viewer_box.rect))
	viewer_box.scroll.y = max_scroll
	viewer_box.scroll_target.y = max_scroll
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	box_count_bot := len(v.shell.ui.box_cache)
	testing.expectf(t, box_count_bot < 450, "10,000-line file scrolled to bottom must still cap UI boxes, got %d", box_count_bot)
	testing.expect(t, has_text(v, "line_10000"), "Scrolling to bottom of 10,000-line file must show line 10000")

	// Zero idle frames after settling
	rf_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 0.016), "Settled 10,000-line file must not render idle frames")
	testing.expect_value(t, mock.request_frame_count, rf_before)

	// ---- Part B: 10,000-line Multi-Hunk Diff (S7-B git.patch) ----
	v.shell.panes.groups[1].active_tab = .Changes
	sync_subscriptions(v)
	gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status))
	defer delete(gs_sub)
	gs_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_alpha_1","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/big","baseBranch":"main","changedFiles":[{"path":"big.odin","status":"M","additions":10000,"deletions":0}]}}`, gs_sub)
	pi_odin_view_transport_recv(v, raw_data(gs_snap), c.size_t(len(gs_snap)), true)
	// >2000 lines defaults to collapsed; explicitly open and allow >256KB display to test 10,000-line virtualization.
	ui.changes_set_opened(&v.shell, "big.odin", true)
	v.shell.changes.large_shown[strings.clone("big.odin")] = true

	// Build unified patch with 10 hunks x 1,000 lines = 10,000 diff lines
	pb: strings.Builder
	strings.builder_init(&pb)
	defer strings.builder_destroy(&pb)
	strings.write_string(&pb, "diff --git a/big.odin b/big.odin\n--- a/big.odin\n+++ b/big.odin\n")
	for hi in 0 ..< 10 {
		fmt.sbprintf(&pb, "@@ -%d,1 +%d,1000 @@\n", hi * 1000 + 1, hi * 1000 + 1)
		for li in 0 ..< 1000 {
			num := hi * 1000 + li + 1
			if num % 100 == 0 {
				fmt.sbprintf(&pb, "+diff_line_%d very long wrapped code expression alpha_beta_gamma delta_epsilon_zeta eta_theta_iota kappa_lambda_mu nu_xi_omicron\n", num)
			} else {
				fmt.sbprintf(&pb, "+diff_line_%d\n", num)
			}
		}
	}
	view_mark_dirty(v)
	settle_frames(v, &t_now)
	t_now += 0.2
	_ = pi_odin_view_frame(v, t_now)
	gp_cid := ""
	for i := len(mock.transport_sends) - 1; i >= 0; i -= 1 {
		if strings.contains(mock.transport_sends[i], `"method":"git.patch"`) {
			if pval, perr := json.parse_string(mock.transport_sends[i]); perr == .None {
				defer json.destroy_value(pval)
				if obj, ok := pval.(json.Object); ok {
					if cid, cok := obj["callId"].(json.String); cok {
						gp_cid = strings.clone(cid, context.temp_allocator)
						break
					}
				}
			}
		}
	}
	testing.expect(t, len(gp_cid) > 0, "10k diff test must dispatch git.patch")
	ui.changes_handle_patch_result(&v.shell, &v.store, gp_cid, "ses_alpha_1", "big.odin", strings.to_string(pb), false)

	view_mark_dirty(v)
	settle_frames(v, &t_now)

	dbox_top := len(v.shell.ui.box_cache)
	testing.expectf(t, dbox_top < 500, "10,000-line diff must cap UI boxes per frame, got %d", dbox_top)
	testing.expect(t, has_text(v, "diff_line_1"), "Top of 10,000-line diff must show diff_line_1")
	testing.expect(t, !has_text(v, "diff_line_10000"), "diff_line_10000 must not be materialized when scrolled to top")

	diff_scroll, dok := find_largest_scroll_box(v)
	testing.expect(t, dok, "diff scroll box must exist")
	dmax := max(0.0, diff_scroll.view_bounds.y - ui.rect_h(diff_scroll.rect))
	diff_scroll.scroll.y = dmax
	diff_scroll.scroll_target.y = dmax
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	dbox_bot := len(v.shell.ui.box_cache)
	testing.expectf(t, dbox_bot < 500, "10,000-line diff at bottom must still cap UI boxes, got %d", dbox_bot)
	testing.expect(t, has_text(v, "diff_line_10000"), "Scrolling to bottom of 10,000-line diff must show diff_line_10000")

	rf_before = mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 0.016), "Settled 10,000-line diff must not render idle frames")
	testing.expect_value(t, mock.request_frame_count, rf_before)
}

// ============================================================================
// S2-D L1: O(N) ui_wrap_text_lines parity, 512 KB single-line File & Diff
//          virtualization, and 11,000-line tabbed file width change
// ============================================================================

@(test)
test_l1_wrap_text_parity_and_linear_measurements :: proc(t: ^testing.T) {
	// Reference copy of the pre-L1 `ui_wrap_text_lines` algorithm to assert 100% break-point parity.
	legacy_is_cjk :: proc(r: rune) -> bool {
		return (r >= 0x2E80 && r <= 0x9FFF) || (r >= 0xF900 && r <= 0xFAFF) || (r >= 0xFF00 && r <= 0xFFEF) || (r >= 0x3000 && r <= 0x303F)
	}
	legacy_no_start :: proc(r: rune) -> bool {
		switch r {
		case '，', '。', '、', '；', '：', '！', '？', '）', '》', '】', '」', '』', '”', '’',
		     '.', ',', ';', ':', '!', '?', ')', ']', '}':
			return true
		}
		return false
	}
	legacy_no_end :: proc(r: rune) -> bool {
		switch r {
		case '（', '《', '【', '「', '『', '“', '‘', '(', '[', '{':
			return true
		}
		return false
	}
	legacy_can_break :: proc(prev_prev_r, prev_r, cur_r: rune) -> bool {
		if legacy_no_start(cur_r) || legacy_no_end(prev_r) do return false
		if prev_r == ' ' || prev_r == '\t' do return true
		if prev_r == '/' || prev_r == '·' || prev_r == '，' || prev_r == '。' || prev_r == '、' ||
		   prev_r == '；' || prev_r == '：' || prev_r == '！' || prev_r == '？' ||
		   prev_r == '）' || prev_r == '》' || prev_r == '】' || prev_r == '」' || prev_r == '』' {
			return true
		}
		if prev_r == '-' && cur_r != '-' && prev_prev_r != '-' && prev_prev_r != ' ' && prev_prev_r != 0 do return true
		if legacy_is_cjk(prev_r) || legacy_is_cjk(cur_r) do return true
		return false
	}
	legacy_wrap :: proc(ctx: ^ui.UI_Context, text: string, max_w: f32, font: ui.UI_Font_Spec) -> []string {
		lines := make([dynamic]string, context.temp_allocator)
		if len(text) == 0 {
			append(&lines, "")
			return lines[:]
		}
		limit := max(max_w, 48.0)
		para_iter := text
		for para in strings.split_lines_iterator(&para_iter) {
			if len(para) == 0 {
				append(&lines, "")
				continue
			}
			if ui.ui_measure_text(ctx, para, font) <= limit {
				append(&lines, para)
				continue
			}
			start := 0
			for start < len(para) {
				if ui.ui_measure_text(ctx, para[start:], font) <= limit {
					append(&lines, para[start:])
					break
				}
				last_ok := start
				last_break := start
				prev_r: rune = 0
				prev_prev_r: rune = 0
				cut := len(para)
				for r, rel_bi in para[start:] {
					bi := start + rel_bi
					if bi > start {
						w := ui.ui_measure_text(ctx, para[start:bi], font)
						if w <= limit {
							last_ok = bi
							if legacy_can_break(prev_prev_r, prev_r, r) {
								last_break = bi
							}
						} else {
							if last_break > start {
								cut = last_break
							} else if last_ok > start {
								cut = last_ok
							} else {
								cut = bi
							}
							break
						}
					}
					prev_prev_r = prev_r
					prev_r = r
				}
				if cut == len(para) {
					if last_break > start {
						cut = last_break
					} else if last_ok > start {
						cut = last_ok
					}
				}
				if cut <= start {
					for _, rel_bi in para[start:] {
						if rel_bi > 0 {
							cut = start + rel_bi
							break
						}
					}
					if cut <= start do cut = len(para)
				}
				append(&lines, strings.trim_right(para[start:cut], " \t"))
				next_start := cut
				for next_start < len(para) && (para[next_start] == ' ' || para[next_start] == '\t') {
					next_start += 1
				}
				start = next_start
			}
		}
		if len(lines) == 0 do append(&lines, "")
		return lines[:]
	}

	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	samples := [?]string{
		"",
		"   ",
		"你好世界，这是一段测试文本！（包含括号、标点与顿号，确保不断在行首或行尾。）",
		"The quick brown fox jumps over the lazy dog with hyphenated-word -- double-dash and foo/bar/baz.",
		"在 Pi Roam Remastered 里编辑 odin/src/ui/core.odin，确保 120Hz 流畅运行。",
		"alpha    beta      gamma   delta     ",
		"\t\tindented\twith\t\tmultiple\ttabs\t\ttrailing\t",
		"abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",
		"🚀🎉🔥Hello世界👍🏽✨🚀🎉🔥Hello世界👍🏽✨end",
		"line1\n\nline3 with trailing spaces   \nfinal",
		"          ",
	}
	widths := [?]f32{48.0, 90.0, 160.0, 280.0}
	fonts := [?]ui.UI_Font_Spec{
		{size_dp = 11.5, weight = 400, is_mono = false},
		{size_dp = 11.5, weight = 600, is_mono = false},
		{size_dp = 11.5, weight = 400, is_mono = true},
	}

	for sample in samples {
		for w in widths {
			for f in fonts {
				old_lines := legacy_wrap(&ctx, sample, w, f)
				new_lines := ui.ui_wrap_text_lines(&ctx, sample, w, f)
				testing.expectf(
					t,
					len(old_lines) == len(new_lines),
					"Wrap line count mismatch for width=%.0f mono=%v sample=%q: old=%d new=%d",
					w, f.is_mono, sample, len(old_lines), len(new_lines),
				)
				for i in 0 ..< min(len(old_lines), len(new_lines)) {
					testing.expectf(
						t,
						old_lines[i] == new_lines[i],
						"Wrap line %d mismatch for width=%.0f mono=%v sample=%q: old=%q new=%q",
						i, w, f.is_mono, sample, old_lines[i], new_lines[i],
					)
				}
			}
		}
	}

	// Linearity check: count total `measure_fn` calls and measured bytes on 4 KB vs 16 KB single line.
	Measure_Stats :: struct {
		calls: int,
		bytes: i64,
	}
	counting_measure :: proc(ud: rawptr, text: string, font_size_dp: f32, is_mono: bool, is_bold: bool) -> f32 {
		st := (^Measure_Stats)(ud)
		st.calls += 1
		st.bytes += i64(len(text))
		return ui.fallback_measure_text(text, font_size_dp, is_mono, is_bold)
	}

	stats: Measure_Stats
	ctx.measure_fn = counting_measure
	ctx.measure_ud = &stats

	make_long_line :: proc(n: int) -> string {
		b := make([]u8, n)
		for i in 0 ..< n {
			b[i] = u8('a' + (i % 26))
		}
		return string(b)
	}
	s_4k := make_long_line(4096)
	defer delete(s_4k)
	s_16k := make_long_line(16384)
	defer delete(s_16k)

	mono_font := ui.UI_Font_Spec{size_dp = 11.5, is_mono = true}
	stats = {}
	_ = ui.ui_wrap_text_lines(&ctx, s_4k, 320.0, mono_font)
	bytes_4k := stats.bytes
	calls_4k := stats.calls

	stats = {}
	_ = ui.ui_wrap_text_lines(&ctx, s_16k, 320.0, mono_font)
	bytes_16k := stats.bytes
	calls_16k := stats.calls

	// Must not scale quadratically (on O(N^2) code, 4x length causes ~16x bytes and >16000 calls).
	testing.expectf(t, calls_16k <= 16384 * 2, "16 KB wrap calls must be <= O(N), got %d", calls_16k)
	testing.expectf(t, bytes_16k <= 16384 * 4, "16 KB measured bytes must be <= O(N), got %d (4k=%d)", bytes_16k, bytes_4k)
	_ = calls_4k
}

@(test)
test_l1_virtualized_512kb_single_line_and_11k_tabs :: proc(t: ^testing.T) {
	Measure_Stats :: struct {
		calls: int,
		bytes: i64,
	}
	counting_measure :: proc(ud: rawptr, text: string, font_size_dp: f32, is_mono: bool, is_bold: bool) -> f32 {
		st := (^Measure_Stats)(ud)
		st.calls += 1
		st.bytes += i64(len(text))
		return ui.fallback_measure_text(text, font_size_dp, is_mono, is_bold)
	}

	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	stats: Measure_Stats
	v.shell.measure_fn = counting_measure
	v.shell.measure_ud = &stats

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}
	has_exact_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == needle do return true
		}
		return false
	}
	settle_frames :: proc(v: ^View, t_now: ^f64) {
		for _ in 0 ..< 10 {
			if !pi_odin_view_frame(v, t_now^) do break
			t_now^ += 0.1
		}
	}
	find_largest_scroll_box :: proc(v: ^View) -> (^ui.UI_Box, bool) {
		best: ^ui.UI_Box = nil
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if .Scroll_Y in b.flags {
				if best == nil || b.view_bounds.y > best.view_bounds.y {
					best = b
				}
			}
		}
		return best, best != nil
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	sync_subscriptions(v)

	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"bundle.min.js","path":"/repo/bundle.min.js","kind":"file","size":524288}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(ft_snap), c.size_t(len(ft_snap)), true)

	// Build a 512 KiB single-line file (no newlines) with distinct start and end markers.
	make_single_line_payload :: proc(total_bytes: int, prefix, suffix: string) -> string {
		buf := make([]u8, total_bytes)
		copy(buf[0:len(prefix)], prefix)
		body_start := len(prefix)
		body_end := total_bytes - len(suffix)
		for i := body_start; i < body_end; i += 1 {
			buf[i] = (i % 19 == 0) ? ' ' : u8('a' + (i % 26))
		}
		copy(buf[body_end:], suffix)
		return string(buf)
	}

	// ---- Part A: 512 KiB single-line File ----
	s_512k := make_single_line_payload(512 * 1024, "START_OF_512KB_FILE ", " END_OF_512KB_FILE")
	defer delete(s_512k)

	v.store.open_file_status = .Ready
	delete(v.store.open_file_session); v.store.open_file_session = strings.clone("ses_alpha_1")
	delete(v.store.open_file_path); v.store.open_file_path = strings.clone("/repo/bundle.min.js")
	delete(v.store.open_file_content); v.store.open_file_content = strings.clone(s_512k)
	v.store.open_file_rev += 1

	t_now: f64 = 1.0
	stats = {}
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	testing.expectf(t, stats.calls < 4000, "512 KB single-line file wrap must not blow up measure calls, got %d", stats.calls)
	testing.expectf(t, stats.bytes < 512 * 1024, "512 KB single-line file wrap must not re-measure quadratically, got %d bytes", stats.bytes)
	testing.expectf(t, len(v.shell.ui.box_cache) < 450, "512 KB single-line file must cap UI boxes per frame, got %d", len(v.shell.ui.box_cache))
	testing.expect(t, has_text(v, "START_OF_512KB_FILE"), "Top of 512 KB single-line file must show start marker")
	testing.expect(t, has_exact_text(v, "1"), "First visual row of line 1 must show line number 1")
	testing.expect(t, !has_text(v, "END_OF_512KB_FILE"), "Tail of 512 KB single-line file must not be materialized at top")

	// Scroll to bottom: tail visible, box count capped, line number "1" NOT repeated on continuation rows.
	viewer_box, vok := find_largest_scroll_box(v)
	testing.expect(t, vok, "files viewer scroll box must exist")
	max_scroll := max(0.0, viewer_box.view_bounds.y - ui.rect_h(viewer_box.rect))
	testing.expect(t, max_scroll > 50000.0, "512 KB single-line file must wrap into thousands of visual rows")
	viewer_box.scroll.y = max_scroll
	viewer_box.scroll_target.y = max_scroll
	stats = {}
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	testing.expectf(t, len(v.shell.ui.box_cache) < 450, "512 KB single-line file at bottom must cap UI boxes, got %d", len(v.shell.ui.box_cache))
	testing.expect(t, has_text(v, "END_OF_512KB_FILE"), "Scrolling to bottom of 512 KB single-line file must show end marker")
	testing.expect(t, !has_exact_text(v, "1"), "Continuation visual rows at bottom must not repeat line number 1")
	// Cache hit during scroll: measured bytes must be tiny (only chrome/labels, never re-wrapping 512 KB)
	testing.expectf(t, stats.bytes < 16384, "Scrolling 512 KB file must reuse cached wrap spans, got %d measured bytes", stats.bytes)

	// Zero idle frames after settling
	rf_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 0.016), "Settled 512 KB single-line file must not request idle frames")
	testing.expect_value(t, mock.request_frame_count, rf_before)

	// ---- Part B: 512 KiB single-line Diff (S7-B git.patch + large-diff reveal) ----
	v.shell.panes.groups[1].active_tab = .Changes
	sync_subscriptions(v)
	gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status))
	defer delete(gs_sub)
	gs_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_alpha_1","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/min","baseBranch":"main","changedFiles":[{"path":"bundle.min.js","status":"M","additions":1,"deletions":0}]}}`, gs_sub)
	pi_odin_view_transport_recv(v, raw_data(gs_snap), c.size_t(len(gs_snap)), true)
	v.shell.changes.large_shown[strings.clone("bundle.min.js")] = true

	s_diff_512k := make_single_line_payload(512 * 1024, "START_OF_512KB_DIFF ", " END_OF_512KB_DIFF")
	defer delete(s_diff_512k)
	patch_512k := strings.concatenate({"diff --git a/bundle.min.js b/bundle.min.js\n--- /dev/null\n+++ b/bundle.min.js\n@@ -0,0 +42,1 @@\n+", s_diff_512k, "\n"})
	defer delete(patch_512k)

	view_mark_dirty(v)
	settle_frames(v, &t_now)
	t_now += 0.2
	_ = pi_odin_view_frame(v, t_now)
	gp_cid := ""
	for i := len(mock.transport_sends) - 1; i >= 0; i -= 1 {
		if strings.contains(mock.transport_sends[i], `"method":"git.patch"`) {
			if pval, perr := json.parse_string(mock.transport_sends[i]); perr == .None {
				defer json.destroy_value(pval)
				if obj, ok := pval.(json.Object); ok {
					if cid, cok := obj["callId"].(json.String); cok {
						gp_cid = strings.clone(cid, context.temp_allocator)
						break
					}
				}
			}
		}
	}
	testing.expect(t, len(gp_cid) > 0, "512 KB diff test must dispatch git.patch")
	ui.changes_handle_patch_result(&v.shell, &v.store, gp_cid, "ses_alpha_1", "bundle.min.js", patch_512k, false)

	stats = {}
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	testing.expectf(t, stats.bytes < 512 * 1024, "512 KB single-line diff must wrap linearly, got %d bytes", stats.bytes)
	testing.expectf(t, len(v.shell.ui.box_cache) < 500, "512 KB single-line diff must cap UI boxes, got %d", len(v.shell.ui.box_cache))
	testing.expect(t, has_text(v, "START_OF_512KB_DIFF"), "Top of 512 KB diff must show start marker")
	testing.expect(t, has_exact_text(v, "42"), "First visual row of diff line 42 must show line number 42")
	testing.expect(t, !has_text(v, "END_OF_512KB_DIFF"), "Tail of 512 KB diff must not be materialized at top")

	diff_scroll, dok := find_largest_scroll_box(v)
	testing.expect(t, dok, "diff scroll box must exist")
	dmax := max(0.0, diff_scroll.view_bounds.y - ui.rect_h(diff_scroll.rect))
	diff_scroll.scroll.y = dmax
	diff_scroll.scroll_target.y = dmax
	view_mark_dirty(v)
	settle_frames(v, &t_now)

	testing.expectf(t, len(v.shell.ui.box_cache) < 500, "512 KB single-line diff at bottom must cap UI boxes, got %d", len(v.shell.ui.box_cache))
	testing.expect(t, has_text(v, "END_OF_512KB_DIFF"), "Scrolling to bottom of 512 KB single-line diff must show end marker")
	testing.expect(t, !has_exact_text(v, "42"), "Continuation visual rows of diff line 42 must not repeat line number 42")

	rf_before = mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 0.016), "Settled 512 KB single-line diff must not request idle frames")
	testing.expect_value(t, mock.request_frame_count, rf_before)

	// ---- Part C: 11,000-line file with tabs changing width & DPI ----
	v.shell.panes.groups[1].active_tab = .Files
	v.shell.panes.active_group = 1
	sync_subscriptions(v)

	tb: strings.Builder
	strings.builder_init(&tb)
	defer strings.builder_destroy(&tb)
	for i in 1 ..= 11000 {
		fmt.sbprintf(&tb, "\t\tline_%d\tvalue_alpha_beta_gamma_delta_epsilon_zeta_eta\n", i)
	}
	delete(v.store.open_file_content)
	v.store.open_file_content = strings.clone(strings.to_string(tb))
	v.store.open_file_rev += 1

	view_mark_dirty(v)
	settle_frames(v, &t_now)
	viewer_box, _ = find_largest_scroll_box(v)
	h_1440 := viewer_box.view_bounds.y

	// Resize narrower: cache rebuilds using shared rune width cache (only ~60 distinct ASCII bytes!).
	// Use 720dp (single-pane Files width ~456dp < 1440dp split-pane ~629dp on both macOS and Windows).
	stats = {}
	pi_odin_view_resize(v, 720, 900, 1.0)
	settle_frames(v, &t_now)
	viewer_box, _ = find_largest_scroll_box(v)
	h_720 := viewer_box.view_bounds.y

	testing.expectf(t, h_720 > h_1440, "11,000 tabbed lines narrower width must wrap taller (1440=%.1f, 720=%.1f)", h_1440, h_720)
	testing.expectf(t, stats.calls < 5000, "Resizing 11,000 tabbed lines must not measure every line individually, got %d calls", stats.calls)

	// DPI change must invalidate cache cleanly
	pi_odin_view_resize(v, 720, 900, 2.0)
	settle_frames(v, &t_now)
	testing.expectf(t, abs(v.shell.virtual_file[1].dpi_scale - 2.0) < 0.01, "Virtual_File_Cache must track DPI scale")
}

// ============================================================================
// S2-D L4, L5, L6: Files error keeps top bar, root path preserved across
//                  project round-trip & reconnect, no-session pane copy
// ============================================================================

@(test)
test_l4_files_unavailable_and_failed_keep_up_button :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	sync_subscriptions(v)

	// Root directory snapshot establishes working folder `/repo`
	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	root_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"secret","path":"/repo/secret","kind":"dir"}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(root_snap), c.size_t(len(root_snap)), true)
	_ = pi_odin_view_frame(v, 1.0)

	// Enter unreadable subdirectory `/repo/secret`
	ui.shell_set_files_browse_path(&v.shell, &v.store, "/repo/secret")
	sync_subscriptions(v)
	ft_sub2 := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	unavail_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo/secret","state":"unavailable","error":"EACCES: permission denied","entries":[]}}`, ft_sub2)
	pi_odin_view_transport_recv(v, raw_data(unavail_snap), c.size_t(len(unavail_snap)), true)
	_ = pi_odin_view_frame(v, 1.1)

	has_aria :: proc(v: ^View, label: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.aria.label == label do return true
		}
		return false
	}

	// S7-A A6: Header with "Parent folders" trigger & clickable breadcrumb "repo" must remain visible when state is unavailable
	testing.expect(t, has_aria(v, "Parent folders"), "L4/A6: Files pane must keep Parent folders trigger when subdirectory is unavailable")
	testing.expect(t, has_text(v, "repo"), "L4/A6: Files pane must keep parent breadcrumb when subdirectory is unavailable")
	testing.expect(t, has_text(v, "EACCES: permission denied"), "Files pane must still show raw error text")
	testing.expect(t, has_text(v, "Could not load folder."), "L7: Files unavailable must use files.load_failed title, not unreachable")

	// Also verify subscription `.Failed` keeps the Parent folders header
	ft_err := tjson_id(`{"kind":"error","subId":"%s","code":"forbidden","message":"folder denied"}`, ft_sub2)
	pi_odin_view_transport_recv(v, raw_data(ft_err), c.size_t(len(ft_err)), true)
	_ = pi_odin_view_frame(v, 1.2)
	testing.expect(t, has_aria(v, "Parent folders"), "L4/A6: Files pane must keep Parent folders trigger when files.tree subscription fails")
	testing.expect(t, has_text(v, "repo"), "L4/A6: Files pane must keep parent breadcrumb when files.tree subscription fails")
}

@(test)
test_l5_files_root_preserved_across_project_roundtrip_and_reconnect :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	sync_subscriptions(v)

	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	root_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"src","path":"/repo/src","kind":"dir"}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(root_snap), c.size_t(len(root_snap)), true)
	testing.expect_value(t, v.store.files_root_path, "/repo")

	// Browse into `/repo/src`
	ui.shell_set_files_browse_path(&v.shell, &v.store, "/repo/src")
	sync_subscriptions(v)
	ft_sub_src := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	src_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo/src","entries":[{"name":"main.odin","path":"/repo/src/main.odin","kind":"file"}]}}`, ft_sub_src)
	pi_odin_view_transport_recv(v, raw_data(src_snap), c.size_t(len(src_snap)), true)
	testing.expect_value(t, v.store.files_root_path, "/repo")

	// Case 1: Visit Project route, then return to ses_alpha_1
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/proj_alpha?app=pi.coding.app"}`))
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))
	ft_sub_ret := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ret_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo/src","entries":[{"name":"main.odin","path":"/repo/src/main.odin","kind":"file"}]}}`, ft_sub_ret)
	pi_odin_view_transport_recv(v, raw_data(ret_snap), c.size_t(len(ret_snap)), true)
	testing.expect_value(t, v.store.files_root_path, "/repo")
	d_ret, ok_ret := proto.path_is_below(v.store.files_root_path, v.store.files_path)
	testing.expect(t, ok_ret && d_ret > 0, "L5: Must still be below root after returning from Project route")

	// Case 2: Disconnect & reconnect while in `/repo/src` must never overwrite working folder with `/repo/src`
	pi_odin_view_transport_closed(v, 1006)
	pi_odin_view_transport_open(v)
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	ft_sub_rec := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	rec_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo/src","entries":[{"name":"main.odin","path":"/repo/src/main.odin","kind":"file"}]}}`, ft_sub_rec)
	pi_odin_view_transport_recv(v, raw_data(rec_snap), c.size_t(len(rec_snap)), true)
	testing.expect_value(t, v.store.files_root_path, "/repo")
	d_rec, ok_rec := proto.path_is_below(v.store.files_root_path, v.store.files_path)
	testing.expect(t, ok_rec && d_rec > 0, "L5: Must still be below root after reconnect in subdirectory")
}

@(test)
test_l6_panes_without_session_do_not_say_not_connected :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)

	// Navigate to Project route (connected, but NO active session)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/proj_alpha?app=pi.coding.app"}`))
	testing.expect_value(t, v.store.active_session_id, "")

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	tabs := [?]ui.Pane_Kind{.Changes, .Files, .Terminals}
	for tab, idx in tabs {
		v.shell.panes.groups[1].active_tab = tab
		sync_subscriptions(v)
		view_mark_dirty(v)
		_ = pi_odin_view_frame(v, 1.0 + f64(idx) * 0.1)
		testing.expectf(t, !has_text(v, "Not connected"), "L6: Pane %v must not say Not connected when connected on project route", tab)
		testing.expectf(t, has_text(v, "Open a session"), "L6: Pane %v must show no-session guidance", tab)
	}
}

@(test)
test_l2_and_l7_too_large_file_and_changes_error_reasons :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 800, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 0)
	sync_subscriptions(v)

	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_alpha_1","path":"/repo","entries":[{"name":"huge.log","path":"/repo/huge.log","kind":"file","size":1572864}]}}`, ft_sub)
	pi_odin_view_transport_recv(v, raw_data(ft_snap), c.size_t(len(ft_snap)), true)

	// L2: files.read returns `tooLarge: true` (no `binary`) -> shows `files.too_large` + size + Open in Classic, NOT binary!
	read_call := proto.build_call_files_read(&v.store, "ses_alpha_1", "/repo/huge.log")
	defer delete(read_call)
	call_id := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	res_too_large := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/huge.log","content":"","tooLarge":true,"size":1572864}}`, call_id)
	pi_odin_view_transport_recv(v, raw_data(res_too_large), c.size_t(len(res_too_large)), true)
	_ = pi_odin_view_frame(v, 1.0)

	testing.expect(t, has_text(v, "This file cannot be displayed here."), "L2: Too-large file must display files.too_large")
	testing.expect(t, has_text(v, "1.5 MB"), "L2: Too-large file must show human-readable size")
	testing.expect(t, !has_text(v, "Binary file"), "L2: Too-large text file must NOT say Binary file")
	testing.expect(t, has_text(v, "Open in Classic"), "L2: Too-large file must offer Classic fallback")

	// L7: Changes unavailable WITHOUT reason="noFolder" -> shows changes.load_failed + raw error, NOT changes.nowhere
	v.shell.panes.groups[1].active_tab = .Changes
	sync_subscriptions(v)
	gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status))
	defer delete(gs_sub)
	gs_offline := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_alpha_1","state":"unavailable","error":"machine offline","changedFiles":[]}}`, gs_sub)
	pi_odin_view_transport_recv(v, raw_data(gs_offline), c.size_t(len(gs_offline)), true)
	_ = pi_odin_view_frame(v, 1.1)

	testing.expect(t, has_text(v, "Could not load changes."), "L7: Offline Changes must use changes.load_failed")
	testing.expect(t, has_text(v, "machine offline"), "L7: Offline Changes must display raw error text")
	testing.expect(t, !has_text(v, "does not work in a folder"), "L7: Offline Changes must NOT say no folder")

	// L7: Changes unavailable WITH reason="noFolder" -> shows changes.nowhere
	gs_nofolder := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"replace_git","state":"unavailable","reason":"noFolder","changedFiles":[]}]}`, gs_sub)
	pi_odin_view_transport_recv(v, raw_data(gs_nofolder), c.size_t(len(gs_nofolder)), true)
	_ = pi_odin_view_frame(v, 1.2)
	testing.expect(t, has_text(v, "does not work in a folder"), "L7: noFolder Changes must show changes.nowhere")
}

// ============================================================================
// M1 / M3 / M4 / M5 / M6 / M7: Cross-end S2-D Fixtures & Live Screens Tests
// ============================================================================

SHARED_FIXTURE_HOME_OVERVIEW             :: #load("../../plugin/test/fixtures/home.overview.json")
SHARED_FIXTURE_HOME_OVERVIEW_UNAVAIL     :: #load("../../plugin/test/fixtures/home.overview.unavailable.json")
SHARED_FIXTURE_SETTINGS_OVERVIEW_PLUGINS :: #load("../../plugin/test/fixtures/settings.overview.plugins.json")
SHARED_FIXTURE_SESSION_INFO              :: #load("../../plugin/test/fixtures/session.info.json")
SHARED_FIXTURE_SESSION_INFO_UNAVAIL      :: #load("../../plugin/test/fixtures/session.info.unavailable.json")
SHARED_FIXTURE_FILES_READ_TOO_LARGE      :: #load("../../plugin/test/fixtures/files.read.too_large.json")
SHARED_FIXTURE_GIT_STATUS_UNAVAIL        :: #load("../../plugin/test/fixtures/git.status.unavailable.json")

@(test)
test_m1_shared_s2d_fixtures_parsing :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. home.overview (normal)
	proto.store_begin_topic_sub(&store, .Home_Overview, "s7")
	ev_h := proto.parse_stream_frame(&store, SHARED_FIXTURE_HOME_OVERVIEW, true)
	testing.expect_value(t, ev_h.kind, proto.Stream_Event_Kind.Home_Updated)
	testing.expect_value(t, store.home_pi_name, "Demo Pi")
	testing.expect_value(t, store.home_things_state, proto.Home_Things_State.Normal)
	testing.expect_value(t, len(store.home_things), 2)
	testing.expect_value(t, store.home_things[0].title, "Anthropic")

	// 2. home.overview (unavailable)
	proto.store_begin_topic_sub(&store, .Home_Overview, "s8")
	ev_hu := proto.parse_stream_frame(&store, SHARED_FIXTURE_HOME_OVERVIEW_UNAVAIL, true)
	testing.expect_value(t, ev_hu.kind, proto.Stream_Event_Kind.Home_Updated)
	testing.expect_value(t, store.home_things_state, proto.Home_Things_State.Unavailable)
	testing.expect_value(t, len(store.home_things), 0)

	// 3. settings.overview.plugins (providers, state, locked, errors)
	proto.store_begin_topic_sub(&store, .Settings_Overview, "s9")
	ev_s := proto.parse_stream_frame(&store, SHARED_FIXTURE_SETTINGS_OVERVIEW_PLUGINS, true)
	testing.expect_value(t, ev_s.kind, proto.Stream_Event_Kind.Settings_Updated)
	testing.expect(t, store.settings_has_plugins, "settings.overview.plugins must set settings_has_plugins")
	testing.expect(t, store.settings_has_providers, "settings.overview.plugins must set settings_has_providers")
	testing.expect_value(t, store.settings_pending_apply, 1)
	testing.expect_value(t, len(store.settings_providers), 1)
	testing.expect_value(t, store.settings_providers[0].status, proto.Provider_Sign_In_Status.Signed_In)
	testing.expect_value(t, store.settings_providers[0].models_count, 3)
	testing.expect_value(t, len(store.settings_plugins), 3)
	testing.expect_value(t, store.settings_plugins[0].id, "clickpm.odin")
	testing.expect_value(t, store.settings_plugins[0].state, "changed")
	testing.expect(t, !store.settings_plugins[0].locked, "clickpm.odin must not be locked")
	testing.expect(t, strings.contains(store.settings_plugins[0].errors, "build warning"), "plugin errors array must be parsed")
	testing.expect_value(t, store.settings_plugins[1].id, "pi.backup")
	testing.expect(t, store.settings_plugins[1].locked, "pi.backup must be locked")
	testing.expect_value(t, store.settings_plugins[2].state, "off_pending")

	// 4. session.info (normal)
	proto.store_begin_topic_sub(&store, .Session_Info, "s10")
	ev_si := proto.parse_stream_frame(&store, SHARED_FIXTURE_SESSION_INFO, true)
	testing.expect_value(t, ev_si.kind, proto.Stream_Event_Kind.Session_Info_Updated)
	testing.expect_value(t, store.session_info.state, proto.Session_Info_Read_State.Normal)
	testing.expect_value(t, store.session_info.overview.model, "claude-opus-5-6")
	testing.expect_value(t, store.session_info.overview.tokens_used, 24800)
	testing.expect_value(t, store.session_info.overview.tokens_limit, 1000000)
	testing.expect(t, store.session_info.overview.has_context_tokens, "session.info fixture must set has_context_tokens")
	testing.expect_value(t, store.session_info.overview.context_tokens, 24800)
	testing.expect_value(t, store.session_info.overview.billing, "api-key")
	testing.expect_value(t, len(store.session_info.trace), 3)
	testing.expect_value(t, store.session_info.trace[0].ms, 0)
	testing.expect_value(t, store.session_info.trace[1].ms, 1450)
	testing.expect_value(t, store.session_info.prompt, "You are a helpful coding assistant.")
	testing.expect_value(t, len(store.session_info.tasks), 1)

	// 5. session.info (unavailable)
	proto.store_begin_topic_sub(&store, .Session_Info, "s11")
	ev_siu := proto.parse_stream_frame(&store, SHARED_FIXTURE_SESSION_INFO_UNAVAIL, true)
	testing.expect_value(t, ev_siu.kind, proto.Stream_Event_Kind.Session_Info_Updated)
	testing.expect_value(t, store.session_info.state, proto.Session_Info_Read_State.Unavailable)

	// 6. files.read.too_large
	req := proto.build_call_files_read(&store, "ses_alpha_1", "/repo/huge.log")
	defer delete(req)
	cid := strings.clone(store.pending_calls[len(store.pending_calls) - 1].call_id, context.temp_allocator)
	tl_frame, _ := strings.replace(string(SHARED_FIXTURE_FILES_READ_TOO_LARGE), `"callId": "c2"`, fmt.tprintf(`"callId": "%s"`, cid), 1, context.temp_allocator)
	ev_tl := proto.parse_stream_frame(&store, transmute([]u8)tl_frame, true)
	testing.expect_value(t, ev_tl.kind, proto.Stream_Event_Kind.File_Content_Loaded)
	testing.expect(t, store.open_file_too_large, "files.read.too_large fixture must set open_file_too_large")
	testing.expect(t, !store.open_file_binary, "files.read.too_large fixture must NOT set open_file_binary")
	testing.expect_value(t, store.open_file_size, 1572864)

	// 7. git.status.unavailable (reason="noFolder")
	proto.store_begin_topic_sub(&store, .Git_Status, "s12")
	ev_gu := proto.parse_stream_frame(&store, SHARED_FIXTURE_GIT_STATUS_UNAVAIL, true)
	testing.expect_value(t, ev_gu.kind, proto.Stream_Event_Kind.Git_Updated)
	testing.expect_value(t, store.git_status_state, proto.Git_Read_State.Unavailable)
	testing.expect_value(t, store.git_status_reason, proto.Git_Unavailable_Reason.No_Folder)
}

@(test)
test_m3_home_and_providers_all_states :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 820, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}
	find_btn :: proc(v: ^View, exact: string) -> (ui.Rect, bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == .Button && b.text == exact do return b.rect, true
		}
		return {}, false
	}

	t_now := 1.0
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.home.app"}`))

	// 1. Disconnected
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Not connected"), "Home disconnected must show Not connected")

	// 2. Connected + Hello -> Loading
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Home loading must show Loading")

	// 3. Failed + Retry on both home.overview and settings.overview
	ho_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Home_Overview))
	defer delete(ho_sub)
	so_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Settings_Overview))
	defer delete(so_sub)
	err_h := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"home backend down"}`, ho_sub)
	pi_odin_view_transport_recv(v, raw_data(err_h), c.size_t(len(err_h)), true)
	err_s := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"settings backend down"}`, so_sub)
	pi_odin_view_transport_recv(v, raw_data(err_s), c.size_t(len(err_s)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "home backend down"), "Home failed must display raw home error")
	testing.expect(t, has_text(v, "settings backend down"), "Home providers failed must display raw settings error")
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	if rb, ok := find_btn(v, "Retry"); ok {
		click_at(v, (rb.x0 + rb.x1) * 0.5, (rb.y0 + rb.y1) * 0.5, t_now); t_now += 0.1
	}
	sub_manager_request_retry(&v.subs, {.Home_Overview, .Settings_Overview})
	sync_subscriptions(v)
	testing.expect(t, len(mock.transport_sends) >= 1, "Retry must re-subscribe failed overview topics")

	// 4. No permission: home.overview unavailable & settings.overview omits providers
	ho_sub2 := strings.clone(proto.store_topic_sub_id(&v.store, .Home_Overview))
	defer delete(ho_sub2)
	so_sub2 := strings.clone(proto.store_topic_sub_id(&v.store, .Settings_Overview))
	defer delete(so_sub2)
	hu_f, _ := strings.replace(string(SHARED_FIXTURE_HOME_OVERVIEW_UNAVAIL), `"subId": "s8"`, fmt.tprintf(`"subId": "%s"`, ho_sub2), 1, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(hu_f), c.size_t(len(hu_f)), true)
	so_noprov := tjson_id(`{"kind":"snap","subId":"%s","topic":"settings.overview","data":{"things":[]}}`, so_sub2)
	pi_odin_view_transport_recv(v, raw_data(so_noprov), c.size_t(len(so_noprov)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not read global things. You may not have access."), "Home global unavailable must show no_access")
	testing.expect(t, has_text(v, "Could not read model providers. You may not have access."), "Home providers omitted must show no_access")

	// 5. Empty
	ho_empty := tjson_id(`{"kind":"snap","subId":"%s","topic":"home.overview","data":{"piName":"Demo Pi","apps":[],"globalThings":[]}}`, ho_sub2)
	pi_odin_view_transport_recv(v, raw_data(ho_empty), c.size_t(len(ho_empty)), true)
	so_empty := tjson_id(`{"kind":"snap","subId":"%s","topic":"settings.overview","data":{"things":[],"providers":[]}}`, so_sub2)
	pi_odin_view_transport_recv(v, raw_data(so_empty), c.size_t(len(so_empty)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "No global things yet."), "Home empty global must show empty copy")
	testing.expect(t, has_text(v, "No model providers configured yet."), "Home empty providers must show empty copy")

	// 6. Content (normal): signedIn, signInAgain, omitted status (never guessed), models count, global count
	ho_ok, _ := strings.replace(string(SHARED_FIXTURE_HOME_OVERVIEW), `"subId": "s7"`, fmt.tprintf(`"subId": "%s"`, ho_sub2), 1, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ho_ok), c.size_t(len(ho_ok)), true)
	so_rich := tjson_id(`{"kind":"snap","subId":"%s","topic":"settings.overview","data":{"things":[],"providers":[{"id":"p1","name":"Anthropic","connected":true,"status":"signedIn","modelsCount":3},{"id":"p2","name":"OpenAI","connected":true,"status":"signInAgain","modelsCount":1},{"id":"p3","name":"Local Ollama","connected":true}]}}`, so_sub2)
	pi_odin_view_transport_recv(v, raw_data(so_rich), c.size_t(len(so_rich)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "2 things"), "Home global must show real things count")
	testing.expect(t, has_text(v, "Coding tools"), "Home global must show real thing title")
	testing.expect(t, has_text(v, "Anthropic"), "Home providers must show Anthropic")
	testing.expect(t, has_text(v, "3 models"), "Home providers must show models count")
	testing.expect(t, has_text(v, "Signed in"), "Home providers must show Signed in badge")
	testing.expect(t, has_text(v, "Sign in again"), "Home providers must show Sign in again badge")
	testing.expect(t, has_text(v, "Local Ollama"), "Home providers must show provider without status")

	// 7. Settings Center -> Model Providers shares the exact same live data
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
	v.shell.settings_section = .Providers
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Anthropic"), "Settings Providers must display same live provider data")
	testing.expect(t, has_text(v, "Sign in again"), "Settings Providers must display login status badges")
	testing.expect(t, has_text(v, "Open in Classic"), "Settings Providers must link to Classic for adding/signing in")
}

@(test)
test_m4_plugins_states_toggles_apply_and_disable_self :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 840, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}
	find_box_by_role_label :: proc(v: ^View, role: ui.UI_Role, label: string) -> (^ui.UI_Box, bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == role && b.aria.label == label do return b, true
		}
		return nil, false
	}
	clear_sends :: proc(m: ^Mock_Host_State) {
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}

	t_now := 1.0
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.chrome.plugins"}`))

	// 1. Disconnected
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Not connected"), "Plugins disconnected must show Not connected")

	// 2. Loading
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Plugins loading must show Loading")

	// 3. Failed + Retry
	so_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Settings_Overview))
	defer delete(so_sub)
	err_p := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"plugins watch failed"}`, so_sub)
	pi_odin_view_transport_recv(v, raw_data(err_p), c.size_t(len(err_p)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load plugins."), "Plugins failed must show error title")
	testing.expect(t, has_text(v, "plugins watch failed"), "Plugins failed must show raw error")
	sub_manager_request_retry(&v.subs, {.Settings_Overview})
	sync_subscriptions(v)
	so_sub2 := proto.store_topic_sub_id(&v.store, .Settings_Overview)

	// 4. Non-owner (`plugins` omitted)
	so_sub2_owned := strings.clone(so_sub2)
	defer delete(so_sub2_owned)
	non_owner := tjson_id(`{"kind":"snap","subId":"%s","topic":"settings.overview","data":{"things":[],"providers":[]}}`, so_sub2_owned)
	pi_odin_view_transport_recv(v, raw_data(non_owner), c.size_t(len(non_owner)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Only the Pi owner can manage plugins."), "Non-owner must see owner_only copy")
	testing.expect(t, has_text(v, "Open in Classic"), "Non-owner must have Classic fallback")

	// 5. Empty (`plugins: []`)
	empty_p := tjson_id(`{"kind":"snap","subId":"%s","topic":"settings.overview","data":{"pluginsCount":0,"pendingApply":0,"things":[],"providers":[],"plugins":[]}}`, so_sub2_owned)
	pi_odin_view_transport_recv(v, raw_data(empty_p), c.size_t(len(empty_p)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "No plugins installed."), "Empty plugins must show empty copy")
	testing.expect(t, !has_text(v, "Apply "), "Apply button must NOT appear when pendingApply == 0")

	// 6. Owner populated from shared fixture (`settings.overview.plugins.json`)
	pop_p, _ := strings.replace(string(SHARED_FIXTURE_SETTINGS_OVERVIEW_PLUGINS), `"subId": "s9"`, fmt.tprintf(`"subId": "%s"`, so_sub2_owned), 1, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(pop_p), c.size_t(len(pop_p)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Yours"), "Plugins must group user plugins under Yours")
	testing.expect(t, has_text(v, "Earendil"), "Plugins must group builtin plugins under Earendil")
	testing.expect(t, has_text(v, "Changed"), "Changed plugin must display Changed badge")
	testing.expect(t, has_text(v, "Turning off"), "off_pending plugin must display Turning off badge")
	testing.expect(t, has_text(v, "Always on"), "Locked enabled plugin must show Always on")
	testing.expect(t, has_text(v, "build warning: check manifest"), "Raw plugin error must be visible")
	testing.expect(t, has_text(v, "Apply 1 change"), "Apply banner must appear when pendingApply > 0")

	// 7. Locked switch (`Backup`) is disabled and clicking sends NO RPC
	clear_sends(&mock)
	backup_sw, b_ok := find_box_by_role_label(v, .Switch, "Backup")
	testing.expect(t, b_ok, "Backup switch must exist")
	if b_ok {
		testing.expect(t, backup_sw.aria.disabled, "Locked plugin switch must be disabled")
		click_at(v, (backup_sw.rect.x0 + backup_sw.rect.x1) * 0.5, (backup_sw.rect.y0 + backup_sw.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 8. Toggle normal plugin (`Translations`): sends RPC, disabled while in-flight, handles refusals (`also`, `blocked`, `required`)
	clear_sends(&mock)
	tr_sw, tr_ok := find_box_by_role_label(v, .Switch, "Translations")
	testing.expect(t, tr_ok, "Translations switch must exist")
	if tr_ok {
		click_at(v, (tr_sw.rect.x0 + tr_sw.rect.x1) * 0.5, (tr_sw.rect.y0 + tr_sw.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect_value(t, len(mock.transport_sends), 1)
	testing.expect(t, strings.contains(mock.transport_sends[0], `"method":"settings.toggle_plugin"`), "Switch must send settings.toggle_plugin")
	testing.expect(t, strings.contains(mock.transport_sends[0], `"id":"pi.translations"`), "Switch must send real plugin id")
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	if tr_sw2, ok := find_box_by_role_label(v, .Switch, "Translations"); ok {
		testing.expect(t, tr_sw2.aria.disabled, "In-flight toggle switch must be disabled")
	}

	// Refusal error (`also` / `blocked` / `required`) clears pending and displays inline on that row
	for refusal_msg in ([?]string{
		"Requires also toggling: pi.other",
		"Blocked by: pi.blocker",
		"Required by: base",
	}) {
		if len(v.store.pending_calls) == 0 {
			ui.shell_toggle_plugin(&v.shell, &v.store, "pi.translations", true)
			flush_shell_effects(v)
		}
		cid := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
		err_f := strings.concatenate({`{"kind":"error","callId":"`, cid, `","code":"invalid","message":"`, refusal_msg, `"}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(err_f), c.size_t(len(err_f)), true)
		_ = pi_odin_view_frame(v, t_now); t_now += 0.1
		testing.expectf(t, has_text(v, refusal_msg), "Refusal reason %q must display inline on plugin row", refusal_msg)
		testing.expect(t, !("pi.translations" in v.shell.plugin_pending_toggles), "Pending state must clear on refusal")
	}

	// Toggle success clears row error and pending state
	clear_sends(&mock)
	ui.shell_toggle_plugin(&v.shell, &v.store, "pi.translations", true)
	flush_shell_effects(v)
	cid_ok := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	res_ok := strings.concatenate({`{"kind":"result","callId":"`, cid_ok, `","data":{"ok":true,"pendingApply":1}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(res_ok), c.size_t(len(res_ok)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, !("pi.translations" in v.shell.plugin_pending_toggles), "Pending state must clear on success")
	testing.expect(t, !has_text(v, "Required by: base"), "Row error must clear after successful toggle")

	// 9. Self-disable `clickpm.odin`: opens confirmation modal with default focus on Cancel; Enter cancels without sending RPC
	clear_sends(&mock)
	self_sw, self_ok := find_box_by_role_label(v, .Switch, "Pi Roam Remastered")
	testing.expect(t, self_ok, "clickpm.odin switch must exist")
	if self_ok {
		click_at(v, (self_sw.rect.x0 + self_sw.rect.x1) * 0.5, (self_sw.rect.y0 + self_sw.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect(t, v.shell.plugin_confirm_disable_self, "Toggling clickpm.odin off must open confirmation modal")
	testing.expect(t, v.shell.plugin_confirm_focus_cancel, "Default focus must be on Cancel")
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Disable Remastered plugin?"), "Confirmation modal title must be rendered")

	// Pressing Enter immediately activates Cancel (default focus) and sends NO RPC
	enter_k := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(v.store.host_ctx.platform, .Enter)}
	_ = pi_odin_view_key(v, &enter_k)
	testing.expect(t, !v.shell.plugin_confirm_disable_self, "Enter with default focus on Cancel must dismiss modal")
	testing.expect_value(t, len(mock.transport_sends), 0)

	// Re-open confirmation and click "Disable plugin" -> sends settings.toggle_plugin(clickpm.odin, false)
	if self_ok {
		click_at(v, (self_sw.rect.x0 + self_sw.rect.x1) * 0.5, (self_sw.rect.y0 + self_sw.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	cfm_btn, cfm_ok := find_box_by_role_label(v, .Button, "Disable plugin")
	testing.expect(t, cfm_ok, "Disable plugin confirm button must exist")
	if cfm_ok {
		click_at(v, (cfm_btn.rect.x0 + cfm_btn.rect.x1) * 0.5, (cfm_btn.rect.y0 + cfm_btn.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect(t, !v.shell.plugin_confirm_disable_self, "Confirm button must close modal")
	testing.expect_value(t, len(mock.transport_sends), 1)
	testing.expect(t, strings.contains(mock.transport_sends[0], `"id":"clickpm.odin"`), "Confirm must send toggle for clickpm.odin")
	testing.expect(t, strings.contains(mock.transport_sends[0], `"enabled":false`), "Confirm must send enabled=false")

	// Clear pending toggle via result so Apply can be tested
	cid_self := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	res_self := strings.concatenate({`{"kind":"result","callId":"`, cid_self, `","data":{"ok":true,"pendingApply":1}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(res_self), c.size_t(len(res_self)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	// 10. Apply: click Apply -> in-flight disabled -> restartNeeded -> error -> disconnect mid-Apply
	clear_sends(&mock)
	apply_btn, ap_ok := find_box_by_role_label(v, .Button, "Apply 1 change")
	testing.expect(t, ap_ok, "Apply button must exist")
	if ap_ok {
		click_at(v, (apply_btn.rect.x0 + apply_btn.rect.x1) * 0.5, (apply_btn.rect.y0 + apply_btn.rect.y1) * 0.5, t_now); t_now += 0.1
	}
	testing.expect(t, v.shell.plugin_applying, "Clicking Apply must enter plugin_applying state")
	testing.expect_value(t, len(mock.transport_sends), 1)
	testing.expect(t, strings.contains(mock.transport_sends[0], `"method":"settings.apply_plugins"`), "Must send settings.apply_plugins")
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Applying…"), "Applying state must show Applying…")

	// Result with restartNeeded: true
	cid_ap1 := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	res_ap1 := strings.concatenate({`{"kind":"result","callId":"`, cid_ap1, `","data":{"ok":true,"restartNeeded":true}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(res_ap1), c.size_t(len(res_ap1)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, !v.shell.plugin_applying, "Apply result must clear plugin_applying")
	testing.expect(t, v.shell.plugin_restart_needed, "restartNeeded result must set plugin_restart_needed")
	testing.expect(t, has_text(v, "Restart the server in Classic"), "restartNeeded must display restart notice")

	// Apply error (failed record)
	ui.shell_apply_plugins(&v.shell, &v.store)
	flush_shell_effects(v)
	cid_ap2 := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	err_ap2 := strings.concatenate({`{"kind":"error","callId":"`, cid_ap2, `","code":"internal","message":"Plugin apply failed (build): syntax error"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err_ap2), c.size_t(len(err_ap2)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, !v.shell.plugin_applying, "Apply error must clear plugin_applying")
	testing.expect(t, has_text(v, "Plugin apply failed (build): syntax error"), "Apply error must render inline")

	// Disconnect mid-Apply & mid-Toggle -> neither stuck spinning, neutral disconnect notice (no false success or error)
	ui.shell_toggle_plugin(&v.shell, &v.store, "pi.translations", false)
	ui.shell_apply_plugins(&v.shell, &v.store)
	flush_shell_effects(v)
	pi_odin_view_transport_closed(v, 1006)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, !v.shell.plugin_applying, "Disconnect must clear plugin_applying")
	testing.expect_value(t, len(v.shell.plugin_pending_toggles), 0)
	testing.expect(t, v.shell.plugin_apply_disconnected, "Disconnect mid-Apply must set neutral disconnect notice")
	testing.expect_value(t, v.shell.plugin_apply_error, "")
	testing.expect(t, has_text(v, "Connection lost while applying changes."), "Neutral disconnect notice must render")
}

@(test)
test_m5_account_preferences_theme_and_language :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 840, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}
	clear_sends :: proc(m: ^Mock_Host_State) {
		for s in m.transport_sends do delete(s)
		clear(&m.transport_sends)
	}

	t_now := 1.0
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.home.app&modal=pi.chrome.me"}`))
	v.shell.account_section = .Preferences

	// 1. Disconnected -> Language dropdown disabled
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Not connected"), "Disconnected Preferences must disable language selector")

	// 2. Connect + Hello -> Loading, then Ready with system language (null)
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Loading Preferences must show Loading")

	pref_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Preferences))
	defer delete(pref_sub)
	pref_sys := tjson_id(`{"kind":"snap","subId":"%s","topic":"preferences","data":{"language":null}}`, pref_sub)
	pi_odin_view_transport_recv(v, raw_data(pref_sys), c.size_t(len(pref_sys)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "System language") || has_text(v, "系统语言"), "Null language must show localized System language")

	// 3. Test all 3 language selections (zh-Hans, en, null) — never optimistically flips before server push!
	for tc in ([?]struct{ lang: string, expected_json: string }{
		{"zh-Hans", `"language":"zh-Hans"`},
		{"en", `"language":"en"`},
		{"", `"language":null`},
	}) {
		clear_sends(&mock)
		ui.shell_set_language_preference(&v.shell, &v.store, tc.lang)
		flush_shell_effects(v)
		testing.expect(t, v.shell.pref_lang_saving, "Sending set_language must set pref_lang_saving")
		testing.expect_value(t, len(mock.transport_sends), 1)
		testing.expect(t, strings.contains(mock.transport_sends[0], `"method":"preferences.set_language"`), "Must call preferences.set_language")
		testing.expect(t, strings.contains(mock.transport_sends[0], tc.expected_json), "Must serialize exact language param")
		cid := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
		lang_val := len(tc.lang) == 0 ? "null" : strings.concatenate({`"`, tc.lang, `"`}, context.temp_allocator)
		res := strings.concatenate({`{"kind":"result","callId":"`, cid, `","data":{"language":`, lang_val, `}}`}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(res), c.size_t(len(res)), true)
		testing.expect(t, !v.shell.pref_lang_saving, "Result must clear pref_lang_saving")
	}

	// 4. Failure: shows error inline, re-enables selector, keeps server's authoritative value
	clear_sends(&mock)
	ui.shell_set_language_preference(&v.shell, &v.store, "zh-Hans")
	flush_shell_effects(v)
	cid_fail := strings.clone(v.store.pending_calls[len(v.store.pending_calls) - 1].call_id, context.temp_allocator)
	err_f := strings.concatenate({`{"kind":"error","callId":"`, cid_fail, `","code":"unavailable","message":"preferences store read-only"}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(err_f), c.size_t(len(err_f)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, !v.shell.pref_lang_saving, "Error must clear pref_lang_saving")
	testing.expect(t, has_text(v, "preferences store read-only"), "Language save error must render inline")
	testing.expect_value(t, v.store.pref_language, "")

	// 5. External change pushed from Classic (`ops` `replace_preferences` -> "zh-Hans") updates UI immediately!
	ext_zh := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"replace_preferences","language":"zh-Hans"}]}`, pref_sub)
	pi_odin_view_transport_recv(v, raw_data(ext_zh), c.size_t(len(ext_zh)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.Zh_Hans)
	testing.expect(t, has_text(v, "简体中文"), "External zh-Hans push must update UI to Chinese")

	// 6. Other upstream language tag ("ja"): displays English UI + "Other (ja)" without writing back!
	clear_sends(&mock)
	ext_ja := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"replace_preferences","language":"ja"}]}`, pref_sub)
	pi_odin_view_transport_recv(v, raw_data(ext_ja), c.size_t(len(ext_ja)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect_value(t, v.shell.i18n.locale, ui.Locale.En)
	testing.expect(t, has_text(v, "Other (ja)"), "Unsupported upstream language must show raw tag without rewriting")
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 7. Unavailable / Failed preferences topic -> disabled + unavailable message
	err_pref := tjson_id(`{"kind":"error","subId":"%s","code":"unavailable","message":"prefs unavailable"}`, pref_sub)
	pi_odin_view_transport_recv(v, raw_data(err_pref), c.size_t(len(err_pref)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "prefs unavailable"), "Failed preferences must display error message")

	// 8. Disconnect mid-save clears pref_lang_saving
	v.shell.pref_lang_saving = true
	pi_odin_view_transport_closed(v, 1006)
	testing.expect(t, !v.shell.pref_lang_saving, "Disconnect must clear pref_lang_saving")

	// 9. Theme change in Account Preferences persists across Settings -> Your Settings navigation (B10)
	if len(v.shell.catalog.palettes) >= 2 {
		target_pal := v.shell.catalog.palettes[1]
		ui.shell_apply_theme(&v.shell, target_pal)
		testing.expect_value(t, v.shell.theme.id, target_pal.id)
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
		_ = pi_odin_view_frame(v, t_now); t_now += 0.1
		testing.expect_value(t, v.shell.settings_section, ui.Settings_Section.Providers)
		testing.expect_value(t, v.shell.theme.id, target_pal.id)
	}
}

@(test)
test_m6_session_info_tabs_and_64kb_prompt_virtualization :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 840, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	has_text :: proc(v: ^View, needle: string) -> bool {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.contains(b.text, needle) do return true
		}
		return false
	}

	t_now := 1.0
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals, .Session_Info}, .Session_Info, 0.462, 0)

	// 1. Disconnected
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Not connected"), "Session Info disconnected must show Not connected")

	// 2. Connected, no active session (project route)
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	pi_odin_view_transport_recv(v, raw_data(SHARED_FIXTURE_SESSIONS_LIST), c.size_t(len(SHARED_FIXTURE_SESSIONS_LIST)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/proj_alpha?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Open a session"), "Session Info with no session must show pane.no_session")

	// 3. Active session -> Loading
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_alpha_1?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Loading"), "Session Info loading must show Loading")

	// 4. Failed + Retry
	si_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Session_Info))
	defer delete(si_sub)
	err_si := tjson_id(`{"kind":"error","subId":"%s","code":"internal","message":"session info failed"}`, si_sub)
	pi_odin_view_transport_recv(v, raw_data(err_si), c.size_t(len(err_si)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not load session info."), "Session Info failed must show error title")
	testing.expect(t, has_text(v, "session info failed"), "Session Info failed must show raw error")
	sub_manager_request_retry(&v.subs, {.Session_Info})
	sync_subscriptions(v)
	si_sub2 := proto.store_topic_sub_id(&v.store, .Session_Info)

	// 5. No access (`session.info.unavailable.json`)
	si_sub2_owned := strings.clone(si_sub2)
	defer delete(si_sub2_owned)
	siu, _ := strings.replace(string(SHARED_FIXTURE_SESSION_INFO_UNAVAIL), `"subId": "s11"`, fmt.tprintf(`"subId": "%s"`, si_sub2_owned), 1, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(siu), c.size_t(len(siu)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Could not read this session's info. You may not have access."), "Session Info unavailable must show no_access")

	// 6. Populated (`session.info.json`) across all 4 tabs
	si_ok, _ := strings.replace(string(SHARED_FIXTURE_SESSION_INFO), `"subId": "s10"`, fmt.tprintf(`"subId": "%s"`, si_sub2_owned), 1, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(si_ok), c.size_t(len(si_ok)), true)

	// Overview tab: cumulative tokens shown, never divided by tokensLimit, NO Context/Data tabs
	v.shell.session_info_tab = .Overview
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "Overview") && has_text(v, "Trace") && has_text(v, "Prompt") && has_text(v, "Tasks"), "All 4 tabs must render")
	testing.expect(t, !has_text(v, "Context") && !has_text(v, "Data"), "Context and Data tabs must NOT exist")
	testing.expect(t, has_text(v, "Cumulative tokens"), "tokensUsed must be labeled Cumulative tokens")
	testing.expect(t, has_text(v, "24800"), "tokensUsed value must render")
	testing.expect(t, !has_text(v, "1000000"), "tokensLimit must NOT be divided or displayed as context ratio")
	testing.expect(t, has_text(v, "$0.37"), "Estimated cost must render")

	// Trace tab: 1450 ms -> 1.45 s, 120 ms -> 120 ms, 0 ms -> HIDDEN!
	v.shell.session_info_tab = .Trace
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "1.45 s"), "1450ms trace step must format as 1.45 s")
	testing.expect(t, has_text(v, "120 ms"), "120ms trace step must format as 120 ms")
	has_zero_ms := false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == "0 ms" do has_zero_ms = true
	}
	testing.expect(t, !has_zero_ms, "0ms trace step must NEVER render '0 ms'")

	// Tasks tab: renders task title + localized status
	v.shell.session_info_tab = .Tasks
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "odin test"), "Tasks tab must render live task title")
	testing.expect(t, has_text(v, "Running"), "Tasks tab must map running status to i18n")

	// Prompt tab with 64 KB prompt: virtualized bounded boxes, scroll to bottom sees tail, zero idle frames!
	pb: strings.Builder
	strings.builder_init(&pb)
	defer strings.builder_destroy(&pb)
	for i in 0 ..< 1100 {
		fmt.sbprintf(&pb, "System rule line %04d: keep responses concise and verifiable. ", i)
	}
	strings.write_string(&pb, "PROMPT_TAIL_SENTINEL_64KB")
	long_prompt := strings.to_string(pb)
	testing.expect(t, len(long_prompt) >= 64 * 1024, "test prompt must be >= 64 KB")

	if len(v.store.session_info.prompt) > 0 do delete(v.store.session_info.prompt)
	v.store.session_info.prompt = strings.clone(long_prompt)
	v.store.session_info.prompt_rev += 1
	v.shell.session_info_tab = .Prompt
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1

	active_boxes := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index do active_boxes += 1
	}
	testing.expectf(t, active_boxes < 220, "M6: 64KB prompt must virtualize to bounded boxes, got %d", active_boxes)
	testing.expect(t, len(v.shell.virtual_prompt[1].lines) > 400, "64KB prompt must wrap into hundreds of virtual rows")

	// Scroll to bottom -> tail sentinel visible!
	prompt_scroll: ^ui.UI_Box
	best_h: f32 = 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if .Scroll_Y in b.flags && b.view_bounds.y > best_h {
			best_h = b.view_bounds.y
			prompt_scroll = b
		}
	}
	testing.expect(t, prompt_scroll != nil, "prompt scroll box must exist")
	if prompt_scroll != nil {
		pmax := max(0.0, prompt_scroll.view_bounds.y - ui.rect_h(prompt_scroll.rect))
		prompt_scroll.scroll.y = pmax
		prompt_scroll.scroll_target.y = pmax
	}
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_text(v, "PROMPT_TAIL_SENTINEL_64KB"), "Scrolling 64KB prompt to bottom must render final tail text")

	// Zero idle frames at rest!
	_ = pi_odin_view_frame(v, t_now + 0.5)
	req_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 1.0), "64KB prompt at rest must return false (zero idle frames)")
	testing.expect_value(t, mock.request_frame_count, req_before)
}

// ============================================================================
// S3-3 Q1 / Q2: S3 Shared Fixtures, Optional vs Zero Fields, Ops & Call Builders
// ============================================================================

SHARED_FIXTURE_MODELS_LIST       :: #load("../../plugin/test/fixtures/models.list.json")
SHARED_FIXTURE_TRANSCRIPT_QUEUE  :: #load("../../plugin/test/fixtures/transcript.entries.queue.json")
SHARED_FIXTURE_TRANSCRIPT_FAILED :: #load("../../plugin/test/fixtures/transcript.entries.failed.json")
SHARED_FIXTURE_INBOX_CLOSED      :: #load("../../plugin/test/fixtures/inbox.list.closed.json")

@(test)
test_q1_s3_shared_fixtures_and_semantics :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. hello userName (present vs omitted)
	h_with := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"My Pi","rootWorkspace":"ws_root","userName":"Ann"}`
	ev_hw := proto.parse_stream_frame(&store, transmute([]u8)h_with, true)
	testing.expect_value(t, ev_hw.kind, proto.Stream_Event_Kind.Hello_OK)
	testing.expect_value(t, store.user_name, "Ann")

	h_old := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"My Pi","rootWorkspace":"ws_root"}`
	ev_ho := proto.parse_stream_frame(&store, transmute([]u8)h_old, true)
	testing.expect_value(t, ev_ho.kind, proto.Stream_Event_Kind.Hello_OK)
	testing.expect_value(t, store.user_name, "")

	// 2. Shared models.list fixture + replace_models transitions + current null vs omitted + unknown thinking
	proto.store_begin_topic_sub(&store, .Models_List, "s1")
	ev_m := proto.parse_stream_frame(&store, SHARED_FIXTURE_MODELS_LIST, true)
	testing.expect_value(t, ev_m.kind, proto.Stream_Event_Kind.Models_Updated)
	testing.expect_value(t, store.models_session, "ses_live")
	testing.expect_value(t, store.models_state, proto.Models_Read_State.Normal)
	testing.expect(t, !store.models_partial, "complete models.list must have partial=false")
	testing.expect(t, store.models_current_known, "models.list current must be known")
	testing.expect(t, store.models_has_current, "models.list current object must set has_current")
	testing.expect_value(t, store.models_current.provider, "prov_faux")
	testing.expect_value(t, store.models_current.model, "faux-1")
	testing.expect_value(t, store.models_current.thinking, "medium")
	testing.expect(t, store.models_can_set, "canSet must be true")
	testing.expect_value(t, len(store.models_providers), 1)
	testing.expect_value(t, store.models_providers[0].provider, "prov_faux")
	testing.expect_value(t, store.models_providers[0].provider_name, "Faux")
	testing.expect_value(t, len(store.models_providers[0].models), 2)
	testing.expect_value(t, store.models_providers[0].models[0].model, "faux-1")
	testing.expect_value(t, store.models_providers[0].models[0].reasoning, false)
	testing.expect_value(t, store.models_providers[0].models[0].context_window, 128000)
	testing.expect_value(t, store.models_providers[0].models[1].model, "faux-thinking")
	testing.expect_value(t, store.models_providers[0].models[1].reasoning, true)

	// Stale subId replace_models must be ignored
	stale_m := `{"kind":"ops","subId":"s_stale","ops":[{"op":"replace_models","state":"unavailable","error":"denied","current":null,"canSet":false,"providers":[]}]}`
	ev_stale_m := proto.parse_stream_frame(&store, transmute([]u8)stale_m, true)
	testing.expect_value(t, ev_stale_m.kind, proto.Stream_Event_Kind.None)
	testing.expect_value(t, len(store.models_providers), 1)

	// replace_models with unavailable + partial + current: null
	op_m1 := `{"kind":"ops","subId":"s1","ops":[{"op":"replace_models","state":"unavailable","error":"No model access","partial":true,"current":null,"canSet":false,"providers":[]}]}`
	ev_m1 := proto.parse_stream_frame(&store, transmute([]u8)op_m1, true)
	testing.expect_value(t, ev_m1.kind, proto.Stream_Event_Kind.Models_Updated)
	testing.expect_value(t, store.models_session, "ses_live")
	testing.expect_value(t, store.models_state, proto.Models_Read_State.Unavailable)
	testing.expect_value(t, store.models_error, "No model access")
	testing.expect(t, store.models_partial, "partial:true must be stored")
	testing.expect(t, store.models_current_known, "current:null must set models_current_known=true")
	testing.expect(t, !store.models_has_current, "current:null must set models_has_current=false")
	testing.expect(t, !store.models_can_set, "canSet:false must be stored")
	testing.expect_value(t, len(store.models_providers), 0)

	// replace_models omitting state/error/partial/current clears them and distinguishes omitted current from null
	op_m2 := `{"kind":"ops","subId":"s1","ops":[{"op":"replace_models","canSet":true,"providers":[]}]}`
	ev_m2 := proto.parse_stream_frame(&store, transmute([]u8)op_m2, true)
	testing.expect_value(t, ev_m2.kind, proto.Stream_Event_Kind.Models_Updated)
	testing.expect_value(t, store.models_state, proto.Models_Read_State.Normal)
	testing.expect_value(t, store.models_error, "")
	testing.expect(t, !store.models_partial, "omitted partial must clear models_partial")
	testing.expect(t, !store.models_current_known, "omitted current must set models_current_known=false")
	testing.expect(t, !store.models_has_current, "omitted current must set models_has_current=false")

	// Unknown thinking level preserved verbatim
	op_m3 := `{"kind":"ops","subId":"s1","ops":[{"op":"replace_models","current":{"provider":"p1","model":"m1","thinking":"ultra_future"},"canSet":true,"providers":[]}]}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)op_m3, true)
	testing.expect(t, store.models_current_known && store.models_has_current, "current object must be known")
	testing.expect_value(t, store.models_current.thinking, "ultra_future")

	// 3. Shared transcript.entries.queue fixture + set_queue / set_run isolation
	proto.store_begin_topic_sub(&store, .Transcript_Entries, "s2")
	ev_tq := proto.parse_stream_frame(&store, SHARED_FIXTURE_TRANSCRIPT_QUEUE, true)
	testing.expect_value(t, ev_tq.kind, proto.Stream_Event_Kind.Transcript_Updated)
	testing.expect_value(t, store.transcript_run, proto.Run_State.Busy)
	testing.expect_value(t, len(store.transcript_entries), 4)
	testing.expect_value(t, store.transcript_entries[0].author, "Ann")
	testing.expect_value(t, store.transcript_entries[1].author, "")
	testing.expect_value(t, len(store.transcript_queue), 2)
	testing.expect_value(t, store.transcript_queue[0].item, i64(1))
	testing.expect_value(t, store.transcript_queue[0].mode, "follow-up")
	testing.expect_value(t, store.transcript_queue[0].text, "Then this")
	testing.expect_value(t, store.transcript_queue[0].author, "Ann")
	testing.expect_value(t, store.transcript_queue[0].mine, true)
	testing.expect_value(t, store.transcript_queue[1].item, i64(2))
	testing.expect_value(t, store.transcript_queue[1].mode, "steer")
	testing.expect_value(t, store.transcript_queue[1].author, "Pat")
	testing.expect_value(t, store.transcript_queue[1].mine, false)

	// set_queue must NOT touch entries or run/runError; supports 64-bit item ids
	op_sq := `{"kind":"ops","subId":"s2","ops":[{"op":"set_queue","queue":[{"item":5000000007,"mode":"steer","text":"Updated","mine":true}]}]}`
	ev_sq := proto.parse_stream_frame(&store, transmute([]u8)op_sq, true)
	testing.expect_value(t, ev_sq.kind, proto.Stream_Event_Kind.Transcript_Updated)
	testing.expect_value(t, len(store.transcript_entries), 4)
	testing.expect_value(t, store.transcript_entries[0].text, "Hi")
	testing.expect_value(t, len(store.transcript_queue), 1)
	testing.expect_value(t, store.transcript_queue[0].item, i64(5000000007))
	testing.expect_value(t, store.transcript_queue[0].author, "")

	// set_run with unknown runError reason must preserve verbatim and NOT touch entries or queue
	op_sr_err := `{"kind":"ops","subId":"s2","ops":[{"op":"set_run","run":"failed","runError":{"reason":"custom_quota_code","detail":"Rate limited"}}]}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)op_sr_err, true)
	testing.expect_value(t, store.transcript_run, proto.Run_State.Failed)
	testing.expect(t, store.transcript_has_run_error, "set_run with runError must set transcript_has_run_error")
	testing.expect_value(t, store.transcript_run_error.reason, "custom_quota_code")
	testing.expect_value(t, store.transcript_run_error.detail, "Rate limited")
	testing.expect_value(t, len(store.transcript_entries), 4)
	testing.expect_value(t, len(store.transcript_queue), 1)

	// set_run without runError clears runError and leaves entries & queue intact
	op_sr_clr := `{"kind":"ops","subId":"s2","ops":[{"op":"set_run","run":"idle"}]}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)op_sr_clr, true)
	testing.expect_value(t, store.transcript_run, proto.Run_State.Idle)
	testing.expect(t, !store.transcript_has_run_error, "set_run omitting runError must clear it")
	testing.expect_value(t, store.transcript_run_error.reason, "")
	testing.expect_value(t, len(store.transcript_entries), 4)
	testing.expect_value(t, len(store.transcript_queue), 1)

	// Shared transcript.entries.failed fixture: omits queue (so queue clears to 0) and sets runError
	ev_tf := proto.parse_stream_frame(&store, SHARED_FIXTURE_TRANSCRIPT_FAILED, true)
	testing.expect_value(t, ev_tf.kind, proto.Stream_Event_Kind.Transcript_Updated)
	testing.expect_value(t, store.transcript_run, proto.Run_State.Failed)
	testing.expect(t, store.transcript_has_run_error, "failed fixture must set transcript_has_run_error")
	testing.expect_value(t, store.transcript_run_error.reason, "no_model")
	testing.expect_value(t, store.transcript_run_error.detail, "No model is configured")
	testing.expect_value(t, len(store.transcript_queue), 0)

	// 4. Shared inbox.list.closed fixture + omitted vs zero-value expiresAt/canAnswer + unknown outcome/closedWhy
	proto.store_begin_topic_sub(&store, .Inbox_List, "s3")
	ev_ic := proto.parse_stream_frame(&store, SHARED_FIXTURE_INBOX_CLOSED, true)
	testing.expect_value(t, ev_ic.kind, proto.Stream_Event_Kind.Inbox_Updated)
	testing.expect_value(t, len(store.inbox_history), 2)
	testing.expect_value(t, store.inbox_history[0].id, "req_name")
	testing.expect_value(t, store.inbox_history[0].decision, "")
	testing.expect_value(t, store.inbox_history[0].outcome, "closed")
	testing.expect_value(t, store.inbox_history[0].closed_why, "asker-gone")
	testing.expect_value(t, store.inbox_history[0].asker, "Agent")
	testing.expect_value(t, store.inbox_history[1].id, "req_colour")
	testing.expect_value(t, store.inbox_history[1].decision, "approved")
	testing.expect_value(t, store.inbox_history[1].outcome, "resolved")
	testing.expect_value(t, store.inbox_history[1].why, "I need a colour.")
	testing.expect_value(t, store.inbox_history[1].asker, "Agent")
	testing.expect_value(t, store.inbox_history[1].by, "Ann")
	testing.expect_value(t, store.inbox_history[1].answer, "red")

	inb_edge := `{"kind":"snap","subId":"s3","topic":"inbox.list","data":{"waiting":[{"id":"r_zero","sessionId":"s1","sessionTitle":"S","kind":"pi.things.question","title":"Q1","expiresAt":0,"canAnswer":false,"createdAt":100},{"id":"r_omit","sessionId":"s1","sessionTitle":"S","kind":"pi.things.question","title":"Q2","createdAt":200}],"unreadCount":2,"history":[{"id":"h_unk","sessionId":"s1","sessionTitle":"S","kind":"pi.things.question","title":"Q3","outcome":"future_outcome","closedWhy":"future_why","resolvedAt":300}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)inb_edge, true)
	testing.expect(t, store.inbox_waiting[0].has_expires_at, "expiresAt:0 must set has_expires_at=true")
	testing.expect_value(t, store.inbox_waiting[0].expires_at_ms, i64(0))
	testing.expect(t, store.inbox_waiting[0].has_can_answer, "canAnswer:false must set has_can_answer=true")
	testing.expect_value(t, store.inbox_waiting[0].can_answer, false)
	testing.expect(t, !store.inbox_waiting[1].has_expires_at, "omitted expiresAt must set has_expires_at=false")
	testing.expect(t, !store.inbox_waiting[1].has_can_answer, "omitted canAnswer must set has_can_answer=false")
	testing.expect_value(t, store.inbox_history[0].outcome, "future_outcome")
	testing.expect_value(t, store.inbox_history[0].closed_why, "future_why")

	// 5. session.info contextTokens 0 vs omitted, and unknown billing preserved verbatim
	proto.store_begin_topic_sub(&store, .Session_Info, "s4")
	si_zero := `{"kind":"snap","subId":"s4","topic":"session.info","data":{"session":"ses_1","overview":{"contextTokens":0,"billing":"custom-plan"},"trace":[],"tasks":[]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)si_zero, true)
	testing.expect(t, store.session_info.overview.has_context_tokens, "contextTokens:0 must set has_context_tokens=true")
	testing.expect_value(t, store.session_info.overview.context_tokens, 0)
	testing.expect_value(t, store.session_info.overview.billing, "custom-plan")

	si_omit := `{"kind":"snap","subId":"s4","topic":"session.info","data":{"session":"ses_1","overview":{},"trace":[],"tasks":[]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)si_omit, true)
	testing.expect(t, !store.session_info.overview.has_context_tokens, "omitted contextTokens must set has_context_tokens=false")
	testing.expect_value(t, store.session_info.overview.context_tokens, 0)
	testing.expect_value(t, store.session_info.overview.billing, "")

	// 6. Disconnect preserves queue, runError, and models; session switch clears all three!
	proto.store_set_active_session(&store, "ses_live")
	proto.store_begin_topic_sub(&store, .Transcript_Entries, "s2")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_TRANSCRIPT_QUEUE, true)
	_ = proto.parse_stream_frame(&store, transmute([]u8)op_sr_err, true)
	proto.store_begin_topic_sub(&store, .Models_List, "s1")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_MODELS_LIST, true)

	proto.store_reset_transport(&store, false)
	testing.expect_value(t, len(store.transcript_queue), 2)
	testing.expect(t, store.transcript_has_run_error, "disconnect must preserve runError")
	testing.expect_value(t, len(store.models_providers), 1)
	testing.expect(t, store.models_has_current, "disconnect must preserve models_current")

	proto.store_set_active_session(&store, "ses_next")
	testing.expect_value(t, len(store.transcript_queue), 0)
	testing.expect(t, !store.transcript_has_run_error, "session switch must clear runError")
	testing.expect_value(t, store.transcript_run_error.reason, "")
	testing.expect_value(t, len(store.models_providers), 0)
	testing.expect(t, !store.models_current_known, "session switch must clear models_current_known")
	testing.expect(t, !store.models_has_current, "session switch must clear models_has_current")
}

@(test)
test_q2_s3_request_builders_and_events :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// Populate store so we can verify call results do NOT mutate store directly.
	proto.store_begin_topic_sub(&store, .Sessions_List, "s_init_s")
	sess_snap := `{"kind":"snap","subId":"s_init_s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Original","run":"idle","updatedAt":1000}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)sess_snap, true)

	proto.store_begin_topic_sub(&store, .Transcript_Entries, "s2")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_TRANSCRIPT_QUEUE, true)

	// 1. build_sub_models_list (with escaping)
	sub_m := proto.build_sub_models_list(&store, `ses_"1"`)
	defer delete(sub_m)
	testing.expect(t, strings.contains(sub_m, `"topic":"models.list"`), "build_sub_models_list must set topic")
	testing.expect(t, strings.contains(sub_m, `"session":"ses_\"1\""`), "build_sub_models_list must JSON-escape session")

	// 2. build_call_transcript_withdraw: withdrawn with text + gone without text + error; never mutates queue!
	w_req1 := proto.build_call_transcript_withdraw(&store, "ses_1", 5000000001)
	defer delete(w_req1)
	w_cid1 := strings.clone(proto.last_pending_call_id(&store))
	defer delete(w_cid1)
	testing.expect(t, strings.contains(w_req1, `"method":"transcript.withdraw"`), "withdraw method")
	testing.expect(t, strings.contains(w_req1, `"session":"ses_1"`), "withdraw session")
	testing.expect(t, strings.contains(w_req1, `"item":5000000001`), "withdraw 64-bit item")

	w_res1 := strings.concatenate({`{"kind":"result","callId":"`, w_cid1, `","data":{"result":"withdrawn","text":"Then this"}}`})
	defer delete(w_res1)
	ev_w1 := proto.parse_stream_frame(&store, transmute([]u8)w_res1, true)
	testing.expect_value(t, ev_w1.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev_w1.call_kind, proto.Pending_Call_Kind.Transcript_Withdraw)
	testing.expect_value(t, ev_w1.call_target_id, "ses_1")
	testing.expect_value(t, ev_w1.call_item, i64(5000000001))
	testing.expect_value(t, ev_w1.call_withdraw_result, "withdrawn")
	testing.expect_value(t, ev_w1.call_text, "Then this")
	testing.expect_value(t, len(store.transcript_queue), 2)

	w_req2 := proto.build_call_transcript_withdraw(&store, "ses_1", 2)
	defer delete(w_req2)
	w_cid2 := strings.clone(proto.last_pending_call_id(&store))
	defer delete(w_cid2)
	w_res2 := strings.concatenate({`{"kind":"result","callId":"`, w_cid2, `","data":{"result":"gone"}}`})
	defer delete(w_res2)
	ev_w2 := proto.parse_stream_frame(&store, transmute([]u8)w_res2, true)
	testing.expect_value(t, ev_w2.call_kind, proto.Pending_Call_Kind.Transcript_Withdraw)
	testing.expect_value(t, ev_w2.call_item, i64(2))
	testing.expect_value(t, ev_w2.call_withdraw_result, "gone")
	testing.expect_value(t, ev_w2.call_text, "")

	w_req3 := proto.build_call_transcript_withdraw(&store, "ses_1", 9)
	defer delete(w_req3)
	w_cid3 := strings.clone(proto.last_pending_call_id(&store))
	defer delete(w_cid3)
	w_err := strings.concatenate({`{"kind":"error","callId":"`, w_cid3, `","code":"forbidden","message":"Not your message"}`})
	defer delete(w_err)
	ev_we := proto.parse_stream_frame(&store, transmute([]u8)w_err, true)
	testing.expect_value(t, ev_we.kind, proto.Stream_Event_Kind.Call_Error)
	testing.expect_value(t, ev_we.call_kind, proto.Pending_Call_Kind.Transcript_Withdraw)
	testing.expect_value(t, ev_we.call_target_id, "ses_1")
	testing.expect_value(t, ev_we.call_item, i64(9))
	testing.expect_value(t, ev_we.error_code, "forbidden")
	testing.expect_value(t, ev_we.error_message, "Not your message")

	// 3. build_call_session_set_model: result & error; never mutates models_current!
	proto.store_begin_topic_sub(&store, .Models_List, "s1")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_MODELS_LIST, true)

	sm_req := proto.build_call_session_set_model(&store, "ses_1", "prov_faux", "faux-thinking", "high")
	defer delete(sm_req)
	sm_cid := strings.clone(proto.last_pending_call_id(&store))
	defer delete(sm_cid)
	testing.expect(t, strings.contains(sm_req, `"method":"session.set_model"`), "set_model method")
	testing.expect(t, strings.contains(sm_req, `"provider":"prov_faux"`), "set_model provider")
	testing.expect(t, strings.contains(sm_req, `"model":"faux-thinking"`), "set_model model")
	testing.expect(t, strings.contains(sm_req, `"thinking":"high"`), "set_model thinking")

	sm_res := strings.concatenate({`{"kind":"result","callId":"`, sm_cid, `","data":{"ok":true}}`})
	defer delete(sm_res)
	ev_sm := proto.parse_stream_frame(&store, transmute([]u8)sm_res, true)
	testing.expect_value(t, ev_sm.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev_sm.call_kind, proto.Pending_Call_Kind.Session_Set_Model)
	testing.expect_value(t, ev_sm.call_target_id, "ses_1")
	testing.expect_value(t, store.models_current.model, "faux-1")

	// 4. build_call_session_compact: omits instructions when empty/blank, escapes when non-empty; pending cleared on disconnect!
	c_req_empty := proto.build_call_session_compact(&store, "ses_1", "   \n\t ")
	defer delete(c_req_empty)
	testing.expect(t, strings.contains(c_req_empty, `"method":"session.compact"`), "compact method")
	testing.expect(t, !strings.contains(c_req_empty, `"instructions"`), "blank instructions must be omitted")

	c_req_text := proto.build_call_session_compact(&store, "ses_1", "Keep \"API\"\nnotes")
	defer delete(c_req_text)
	c_cid := strings.clone(proto.last_pending_call_id(&store))
	defer delete(c_cid)
	testing.expect(t, strings.contains(c_req_text, `"instructions":"Keep \"API\"\nnotes"`), "instructions must be JSON-escaped")

	c_err := strings.concatenate({`{"kind":"error","callId":"`, c_cid, `","code":"invalid","message":"nothing to compact"}`})
	defer delete(c_err)
	ev_ce := proto.parse_stream_frame(&store, transmute([]u8)c_err, true)
	testing.expect_value(t, ev_ce.kind, proto.Stream_Event_Kind.Call_Error)
	testing.expect_value(t, ev_ce.call_kind, proto.Pending_Call_Kind.Session_Compact)
	testing.expect_value(t, ev_ce.call_target_id, "ses_1")
	testing.expect_value(t, ev_ce.error_message, "nothing to compact")

	// Still-pending compact call (c_req_empty) has no timeout and is cleared on disconnect.
	testing.expect_value(t, len(store.pending_calls), 1)
	proto.store_reset_transport(&store, false)
	testing.expect_value(t, len(store.pending_calls), 0)

	// 5. build_call_sessions_rename: escapes title; result does NOT mutate store.sessions directly!
	rn_req := proto.build_call_sessions_rename(&store, "ses_1", "Release \"v1\"\nNotes")
	defer delete(rn_req)
	rn_cid := strings.clone(proto.last_pending_call_id(&store))
	defer delete(rn_cid)
	testing.expect(t, strings.contains(rn_req, `"method":"sessions.rename"`), "rename method")
	testing.expect(t, strings.contains(rn_req, `"title":"Release \"v1\"\nNotes"`), "rename title escaped")

	rn_res := strings.concatenate({`{"kind":"result","callId":"`, rn_cid, `","data":{"ok":true}}`})
	defer delete(rn_res)
	ev_rn := proto.parse_stream_frame(&store, transmute([]u8)rn_res, true)
	testing.expect_value(t, ev_rn.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev_rn.call_kind, proto.Pending_Call_Kind.Sessions_Rename)
	testing.expect_value(t, ev_rn.call_target_id, "ses_1")
	testing.expect_value(t, store.sessions[0].title, "Original")
}

@(test)
test_q4_inbox_history_outcomes_and_a11y :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1280, height = 820, scale = 1.0}
	v := view_create(eng, desc)
	defer view_destroy(v)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)

	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"Test Pi","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)

	inb_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Inbox_List))
	defer delete(inb_sub)
	inb_snap := strings.concatenate({
		`{"kind":"snap","subId":"`, inb_sub, `","topic":"inbox.list","data":{"waiting":[],"unreadCount":0,"history":[`,
		`{"id":"h_exp","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Expired question","outcome":"expired","resolvedAt":1766559000000},`,
		`{"id":"h_cls_w","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Withdrawn question","outcome":"closed","closedWhy":"withdrawn","resolvedAt":1766558000000},`,
		`{"id":"h_cls_a","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Asker gone question","outcome":"closed","closedWhy":"asker-gone","resolvedAt":1766557000000},`,
		`{"id":"h_cls_p","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.elevation","title":"Place gone elevation","outcome":"closed","closedWhy":"place-gone","resolvedAt":1766556000000},`,
		`{"id":"h_cls_unk","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Unknown why closed","outcome":"closed","closedWhy":"future_why","resolvedAt":1766555000000},`,
		`{"id":"h_leg_app","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Legacy approved","decision":"approved","resolvedAt":1766554000000},`,
		`{"id":"h_leg_rej","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.elevation","title":"Legacy rejected","decision":"rejected","resolvedAt":1766553000000},`,
		`{"id":"h_unk_out","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"Future outcome","outcome":"deferred_later","resolvedAt":1766552000000},`,
		`{"id":"h_empty","sessionId":"s1","sessionTitle":"Sess","kind":"pi.things.question","title":"No outcome or decision","resolvedAt":1766551000000}`,
		`]}}`,
	})
	defer delete(inb_snap)
	pi_odin_view_transport_recv(v, raw_data(inb_snap), c.size_t(len(inb_snap)), true)

	r_inb := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(v, string_to_str(r_inb))
	v.shell.inbox_history_tab = true

	find_detail_status_box :: proc(v: ^View) -> (text: string, is_neutral: bool, found: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == .Status && b.style.border_radius[0] == 10.0 {
				return b.text, b.style.text_color == v.shell.theme.text_muted_color, true
			}
		}
		return "", false, false
	}

	has_a11y_name :: proc(v: ^View, substr: string) -> bool {
		for n in v.a11y_tree.nodes {
			if strings.contains(n.name, substr) do return true
		}
		return false
	}

	t_now := 1.0
	// 1. Expired (EN) -> "Expired", neutral tone, NOT "Declined"/"Approved"/"Answered", synced in a11y!
	ui.shell_set_inbox_selected_id(&v.shell, "h_exp")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok := find_detail_status_box(v)
	testing.expect(t, st_ok, "expired detail must show status badge")
	testing.expect_value(t, st_txt, "Expired")
	testing.expect(t, st_neutral, "expired badge must use neutral color")
	testing.expect(t, has_a11y_name(v, "Expired question, Expired"), "a11y row label must include Expired")

	// 2. Closed (withdrawn) -> "Closed", neutral, detail shows "Withdrawn"
	ui.shell_set_inbox_selected_id(&v.shell, "h_cls_w")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "Closed" && st_neutral, "closed badge must be neutral Closed")
	testing.expect(t, has_a11y_name(v, "Withdrawn question, Closed"), "a11y row label must include Closed")
	testing.expect(t, has_a11y_name(v, "Withdrawn"), "closed detail must show Withdrawn reason")

	// 3. Closed (asker-gone) -> detail shows "Requester is gone"
	ui.shell_set_inbox_selected_id(&v.shell, "h_cls_a")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_a11y_name(v, "Requester is gone"), "closed detail must show asker-gone reason")

	// 4. Closed (place-gone) -> detail shows "Place is gone"
	ui.shell_set_inbox_selected_id(&v.shell, "h_cls_p")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	testing.expect(t, has_a11y_name(v, "Place is gone"), "closed detail must show place-gone reason")

	// 5. Closed (unknown closedWhy) -> "Closed", unknown reason is NOT rendered
	ui.shell_set_inbox_selected_id(&v.shell, "h_cls_unk")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "Closed" && st_neutral, "closed with unknown why still shows Closed")
	testing.expect(t, !has_a11y_name(v, "future_why"), "unknown closedWhy must not be displayed")

	// 6. Legacy decision without outcome -> Answered (green) / Declined (neutral)
	ui.shell_set_inbox_selected_id(&v.shell, "h_leg_app")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "Answered" && !st_neutral, "legacy approved question must show green Answered")

	ui.shell_set_inbox_selected_id(&v.shell, "h_leg_rej")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "Declined" && st_neutral, "legacy rejected must show neutral Declined")

	// 7. Unknown outcome -> raw neutral label, never guessed!
	ui.shell_set_inbox_selected_id(&v.shell, "h_unk_out")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "deferred_later" && st_neutral, "unknown outcome must render raw value neutrally")

	// 8. Neither outcome nor decision -> no status pill guessed!
	ui.shell_set_inbox_selected_id(&v.shell, "h_empty")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	_, _, st_ok = find_detail_status_box(v)
	testing.expect(t, !st_ok, "missing outcome and decision must not guess a status badge")

	// 9. zh-Hans verification for Expired & Closed + closedWhy
	view_set_language_pref(v, .Zh_Hans)
	ui.shell_set_inbox_selected_id(&v.shell, "h_exp")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "已过期" && st_neutral, "zh-Hans expired must show 已过期")

	ui.shell_set_inbox_selected_id(&v.shell, "h_cls_a")
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.1
	st_txt, st_neutral, st_ok = find_detail_status_box(v)
	testing.expect(t, st_ok && st_txt == "已关闭" && st_neutral, "zh-Hans closed must show 已关闭")
	testing.expect(t, has_a11y_name(v, "发起方已不存在"), "zh-Hans asker-gone must show 发起方已不存在")
}
