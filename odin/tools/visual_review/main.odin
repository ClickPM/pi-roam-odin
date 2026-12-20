package visual_review

import "base:runtime"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import stbi "vendor:stb/image"

import pi "../../src"
import ui "../../src/ui"

// Standalone GPU Offscreen Visual & Interaction Review Harness for Pi Roam Remastered.
// Renders 8 production `vendor:wgpu` frames (7 @ 1440x900 1x + 1 @ 2880x1800 2x HiDPI)
// through the real `pi_odin` C ABI / Engine APIs and writes PNG snapshots + `report.json`
// into `.artifacts/visual-review/`.
//
// `vendor:stb/image` is imported ONLY by this CLI tool, keeping `pi_odin.dll` / `libpi_odin.a`
// completely free of image-encoding dependencies.

DARK_BACKDROP  :: [4]f32{0.10, 0.13, 0.20, 1.0}
LIGHT_BACKDROP :: [4]f32{0.87, 0.90, 0.95, 1.0}

Host_Capture :: struct {
	request_frame_count: int,
	a11y_changed_count:  int,
	cursor:              i32,
	ime_caret:           pi.Rect,
	has_ime_caret:       bool,
	titlebar_rects:      [dynamic]pi.Rect,
	page_sends:          [dynamic]string,
	transport_sends:     [dynamic]string,
	logs:                [dynamic]string,
}

host_capture_destroy :: proc(hc: ^Host_Capture) {
	delete(hc.titlebar_rects)
	for s in hc.page_sends do delete(s)
	delete(hc.page_sends)
	for s in hc.transport_sends do delete(s)
	delete(hc.transport_sends)
	for s in hc.logs do delete(s)
	delete(hc.logs)
}

host_capture_clear_messages :: proc(hc: ^Host_Capture) {
	for s in hc.page_sends do delete(s)
	clear(&hc.page_sends)
	for s in hc.transport_sends do delete(s)
	clear(&hc.transport_sends)
}

make_host_callbacks :: proc(hc: ^Host_Capture) -> pi.Host_Callbacks {
	return pi.Host_Callbacks{
		struct_size = size_of(pi.Host_Callbacks),
		user_data   = hc,
		request_frame = proc "c" (ud: rawptr, _v: ^pi.View) {
			(^Host_Capture)(ud).request_frame_count += 1
		},
		transport_send = proc "c" (ud: rawptr, _v: ^pi.View, bytes: [^]u8, length: c.size_t, _is_text: bool) {
			context = runtime.default_context()
			hc := (^Host_Capture)(ud)
			if bytes != nil && length > 0 {
				append(&hc.transport_sends, strings.clone(string(bytes[:int(length)])))
			}
		},
		page_send = proc "c" (ud: rawptr, _v: ^pi.View, msg: pi.Str) {
			context = runtime.default_context()
			hc := (^Host_Capture)(ud)
			if msg.ptr != nil && msg.len > 0 {
				append(&hc.page_sends, strings.clone(string(msg.ptr[:int(msg.len)])))
			}
		},
		titlebar_controls = proc "c" (ud: rawptr, _v: ^pi.View, rects: [^]pi.Rect, count: c.size_t) {
			context = runtime.default_context()
			hc := (^Host_Capture)(ud)
			clear(&hc.titlebar_rects)
			for i in 0 ..< int(count) {
				append(&hc.titlebar_rects, rects[i])
			}
		},
		set_cursor = proc "c" (ud: rawptr, _v: ^pi.View, cursor: c.int32_t) {
			(^Host_Capture)(ud).cursor = i32(cursor)
		},
		ime_caret = proc "c" (ud: rawptr, _v: ^pi.View, caret: pi.Rect) {
			hc := (^Host_Capture)(ud)
			hc.ime_caret = caret
			hc.has_ime_caret = true
		},
		a11y_changed = proc "c" (ud: rawptr, _v: ^pi.View) {
			(^Host_Capture)(ud).a11y_changed_count += 1
		},
		log = proc "c" (ud: rawptr, _lvl: c.int32_t, msg: pi.Str) {
			context = runtime.default_context()
			hc := (^Host_Capture)(ud)
			if msg.ptr != nil && msg.len > 0 {
				append(&hc.logs, strings.clone(string(msg.ptr[:int(msg.len)])))
			}
		},
	}
}

Scenario_Report :: struct {
	name:                        string,
	file:                        string,
	width_px:                    u32,
	height_px:                   u32,
	scale:                       f32,
	render_ms:                   f64,
	inactive_frame_returned:     bool,
	active_dirty_frame_returned: bool,
	idle_frame_returned:         bool,
	titlebar_controls:           [dynamic]pi.Rect,
	hit_drag_ok:                 bool,
	hit_control_ok:              bool,
	hit_text_ok:                 bool,
	has_ime_caret:               bool,
	ime_caret:                   pi.Rect,
	a11y_node_count:             int,
	a11y_bytes:                  int,
	wakeup_delay_ms:             int,
	toggle_emitted:              bool,
	navigate_emitted:            bool,
	transport_send_emitted:      bool,
	assertions_passed:           bool,
}

cstr_temp :: proc(s: string) -> cstring {
	return strings.clone_to_cstring(s, context.temp_allocator)
}

send_page_msg :: proc(v: ^pi.View, s: string) {
	pi.pi_odin_view_page_message(v, pi.Str{ptr = raw_data(s), len = c.size_t(len(s))})
}

send_stream_frame :: proc(v: ^pi.View, s: string) {
	pi.pi_odin_view_transport_recv(v, raw_data(s), c.size_t(len(s)), true)
}

send_pointer :: proc(v: ^pi.View, phase, button: i32, x, y: f32, now_s: f64) -> bool {
	ev := pi.Pointer_Event{
		struct_size   = size_of(pi.Pointer_Event),
		phase         = c.int32_t(phase),
		button        = c.int32_t(button),
		x             = x,
		y             = y,
		timestamp_sec = now_s,
	}
	return pi.pi_odin_view_pointer(v, &ev)
}

send_key :: proc(v: ^pi.View, key_code: u32, modifiers: u32 = 0) -> bool {
	ev := pi.Key_Event{
		struct_size = size_of(pi.Key_Event),
		phase       = 1,
		key_code    = key_code,
		modifiers   = modifiers,
	}
	return pi.pi_odin_view_key(v, &ev)
}

send_text :: proc(v: ^pi.View, s: string) {
	pi.pi_odin_view_text(v, pi.Str{ptr = raw_data(s), len = c.size_t(len(s))})
}

send_ime_compose :: proc(v: ^pi.View, marked: string, sel_start, sel_len: i32) {
	pi.pi_odin_view_ime_compose(v, pi.Str{ptr = raw_data(marked), len = c.size_t(len(marked))}, c.int32_t(sel_start), c.int32_t(sel_len))
}

extract_wakeup_delay_ms :: proc(msgs: []string) -> int {
	for m in msgs {
		if !strings.contains(m, `"type":"wakeup"`) do continue
		val, err := json.parse_string(m)
		if err != .None do continue
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			if dv, has_d := obj["delayMs"]; has_d {
				#partial switch n in dv {
				case json.Integer: return int(n)
				case json.Float:   return int(n)
				}
			}
		}
	}
	return 0
}

query_a11y_metrics :: proc(v: ^pi.View) -> (node_count: int, total_bytes: int, valid_json: bool) {
	needed := pi.pi_odin_view_a11y_snapshot(v, nil, 0)
	if needed == 0 do return 0, 0, false
	// Allocate on heap (not temp_allocator) since `pi_odin_view_a11y_snapshot` frees its temp arena on exit.
	buf := make([]u8, int(needed))
	defer delete(buf)
	written := pi.pi_odin_view_a11y_snapshot(v, raw_data(buf), needed)
	if written != needed do return 0, int(needed), false

	val, err := json.parse_string(string(buf[:int(written)]))
	if err != .None {
		raw_str := string(buf[:int(written)])
		fmt.eprintf("warn: a11y json parse error: %v (len=%d) head=%s\n", err, int(written), raw_str[:min(240, len(raw_str))])
		return 0, int(written), false
	}
	defer json.destroy_value(val)

	if obj, ok := val.(json.Object); ok {
		if nv, has_n := obj["nodes"]; has_n {
			if arr, is_arr := nv.(json.Array); is_arr {
				return len(arr), int(written), true
			}
		}
	}
	return 0, int(written), false
}

capture_and_save_png :: proc(
	v: ^pi.View,
	out_dir: string,
	filename: string,
	backdrop_rgba: [4]f32,
	rgba_scratch: ^[dynamic]u8,
) -> (abs_path: string, w_px: u32, h_px: u32, render_ms: f64, ok: bool) {
	scale := v.surface.scale > 0 ? v.surface.scale : 1.0
	w := u32(v.surface.width * scale + 0.5)
	h := u32(v.surface.height * scale + 0.5)
	needed := int(w) * int(h) * 4
	if len(rgba_scratch^) < needed {
		resize(rgba_scratch, needed)
	}

	t0 := time.tick_now()
	got_w, got_h, rendered := pi.view_render_offscreen_rgba(v, backdrop_rgba, rgba_scratch^[:needed])
	elapsed_ms := time.duration_milliseconds(time.tick_since(t0))
	if !rendered || got_w == 0 || got_h == 0 {
		return "", 0, 0, elapsed_ms, false
	}

	full_path, _ := filepath.join({out_dir, filename}, context.temp_allocator)
	cpath := cstr_temp(full_path)
	wrote := stbi.write_png(cpath, c.int(got_w), c.int(got_h), 4, raw_data(rgba_scratch^), auto_cast (got_w * 4))
	if wrote == 0 {
		return full_path, got_w, got_h, elapsed_ms, false
	}
	return strings.clone(full_path), got_w, got_h, elapsed_ms, true
}

feed_realistic_pi_data :: proc(v: ^pi.View) {
	pi.pi_odin_view_transport_open(v)

	// 1. Handshake v1 + p4 1.10.2
	send_stream_frame(v, `{"kind":"hello","v":1,"p4":"1.10.2","piName":"Pi Roam · ClickPM","rootWorkspace":"ws_clickpm"}`)

	// 2. Sessions list with Chinese & English projects and rows
	send_stream_frame(v, `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"p_glass","name":"pi-roam-odin"},{"id":"p_render","name":"glass-renderer"}],"rows":[{"id":"ses_deploy","title":"Deploy fix & multi-pane audit","projectId":"p_glass","pinned":true,"run":"busy","updatedAt":"now","mainConversation":"conv_deploy"},{"id":"ses_blur","title":"WebGPU 毛玻璃双通道模糊调优","projectId":"p_render","pinned":true,"run":"idle","unread":true,"updatedAt":"2m","mainConversation":"conv_blur"},{"id":"ses_cjk","title":"中英文混排字形图集与 IME 对齐","projectId":"p_glass","pinned":false,"run":"idle","updatedAt":"14m","mainConversation":"conv_cjk"},{"id":"ses_winui","title":"WinUI 3 SwapChainPanel Mica 透传","projectId":"p_glass","pinned":false,"run":"idle","updatedAt":"1h","mainConversation":"conv_winui"},{"id":"ses_macos","title":"AppKit CAMetalLayer 实时缩放同步","projectId":"p_render","pinned":false,"run":"idle","updatedAt":"3h","mainConversation":"conv_macos"}]}}`)

	// 3. Inbox waiting approvals & questions
	send_stream_frame(v, `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":2,"waiting":[{"id":"inb_1","sessionId":"ses_blur","sessionTitle":"WebGPU 毛玻璃双通道模糊调优","kind":"question","title":"是否在集显设备上启用全分辨率 2-Pass Separable Gaussian Blur？","summary":"4K 分辨率下 scissor 裁剪后实测仅增加 0.14 ms 帧耗，是否默认开启？","createdAt":"now"},{"id":"inb_2","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"approval","title":"Should the migration drop legacy session indices or keep a 7-day compatibility shim?","summary":"Deploy pipeline is paused at step 3/5 waiting for confirmation before altering production tables.","createdAt":"3m"}]}}`)

	// 4. Transcript snapshot + streaming ops (`append_thinking` & `append_text`)
	send_stream_frame(v, `{"kind":"snap","subId":"s3","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"m1","role":"user","text":"请检查 Glass-Odin v1.0 的 L3 浅色主题毛玻璃渲染管线，并确认中英文混排、IME 预编辑以及安全三角形 wakeup 定时器是否全部就绪。","createdAt":"08:32"},{"id":"m2","role":"assistant","thinking":"正在核对 ui_uber.wgsl 4-strip erf() 阴影与 glass_blur.wgsl 的 .Capture -> Scrim/Shadow -> .Draw 顺序…","text":"已完成 Glass-Odin v1.0 核心渲染与交互管线核验：L1 50% 透明壳体透出原生 Mica/Vibrancy，L2 6dp 实心阅读容器提供清晰视觉锚点，L3 悬浮面板先执行 .Capture 再绘制遮罩与 erf() 阴影，避免浅色主题下发灰。","createdAt":"08:33"},{"id":"m3","role":"tool","toolName":"wgpu.verify_pipeline","toolStatus":"ok","text":"DX12 / Metal offscreen readback PASS — ui_uber + glass_blur + stb_truetype atlas (0 leaks)","createdAt":"08:33"},{"id":"m4","role":"user","text":"太棒了，请继续验证安全三角形和 2x HiDPI 下的中英文字体清晰度。","createdAt":"08:34"}]}}`)

	send_stream_frame(v, `{"kind":"ops","subId":"s3","ops":[{"op":"append_thinking","entryId":"m2","delta":" 已确认 Light 主题 backdrop_lift = 0.40 且阴影与毛玻璃完全隔离。"},{"op":"append_text","entryId":"m2","delta":" 所有 8 项自动化测试与 Zero-Fork 校验均已通过。"},{"op":"set_run","run":"idle"}]}`)
}

write_json_report :: proc(path: string, reports: []Scenario_Report, total_ms: f64, all_passed: bool) -> bool {
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	strings.write_string(&b, "{\n")
	fmt.sbprintf(&b, "  \"allPassed\": %v,\n", all_passed)
	fmt.sbprintf(&b, "  \"totalMs\": %.2f,\n", total_ms)
	fmt.sbprintf(&b, "  \"scenarioCount\": %d,\n", len(reports))
	strings.write_string(&b, "  \"scenarios\": [\n")

	for sr, i in reports {
		strings.write_string(&b, "    {\n")
		strings.write_string(&b, "      \"name\": \"")
		strings.write_string(&b, sr.name)
		strings.write_string(&b, "\",\n")
		strings.write_string(&b, "      \"file\": \"")
		for ch in sr.file {
			if ch == '\\' {
				strings.write_string(&b, "\\\\")
			} else if ch == '"' {
				strings.write_string(&b, "\\\"")
			} else {
				strings.write_rune(&b, ch)
			}
		}
		strings.write_string(&b, "\",\n")
		fmt.sbprintf(&b, "      \"widthPx\": %d,\n", sr.width_px)
		fmt.sbprintf(&b, "      \"heightPx\": %d,\n", sr.height_px)
		fmt.sbprintf(&b, "      \"scale\": %.2f,\n", sr.scale)
		fmt.sbprintf(&b, "      \"renderMs\": %.2f,\n", sr.render_ms)
		fmt.sbprintf(&b, "      \"inactiveFrameReturned\": %v,\n", sr.inactive_frame_returned)
		fmt.sbprintf(&b, "      \"activeDirtyFrameReturned\": %v,\n", sr.active_dirty_frame_returned)
		fmt.sbprintf(&b, "      \"idleFrameReturned\": %v,\n", sr.idle_frame_returned)
		strings.write_string(&b, "      \"hitTest\": { ")
		fmt.sbprintf(&b, "\"dragOk\": %v, \"controlOk\": %v, \"textOk\": %v", sr.hit_drag_ok, sr.hit_control_ok, sr.hit_text_ok)
		strings.write_string(&b, " },\n")

		strings.write_string(&b, "      \"titlebarControls\": [")
		for r, ri in sr.titlebar_controls {
			if ri > 0 do strings.write_string(&b, ", ")
			strings.write_byte(&b, '{')
			fmt.sbprintf(&b, "\"x\": %.1f, \"y\": %.1f, \"w\": %.1f, \"h\": %.1f", r.x, r.y, r.w, r.h)
			strings.write_byte(&b, '}')
		}
		strings.write_string(&b, "],\n")

		if sr.has_ime_caret {
			strings.write_string(&b, "      \"imeCaret\": {")
			fmt.sbprintf(&b, "\"x\": %.1f, \"y\": %.1f, \"w\": %.1f, \"h\": %.1f",
				sr.ime_caret.x, sr.ime_caret.y, sr.ime_caret.w, sr.ime_caret.h)
			strings.write_string(&b, "},\n")
		} else {
			strings.write_string(&b, "      \"imeCaret\": null,\n")
		}

		strings.write_string(&b, "      \"a11y\": {")
		fmt.sbprintf(&b, "\"nodeCount\": %d, \"bytes\": %d", sr.a11y_node_count, sr.a11y_bytes)
		strings.write_string(&b, "},\n")
		fmt.sbprintf(&b, "      \"wakeupDelayMs\": %d,\n", sr.wakeup_delay_ms)
		strings.write_string(&b, "      \"interactions\": {")
		fmt.sbprintf(&b, "\"toggleEmitted\": %v, \"navigateEmitted\": %v, \"transportSendEmitted\": %v",
			sr.toggle_emitted, sr.navigate_emitted, sr.transport_send_emitted)
		strings.write_string(&b, "},\n")
		fmt.sbprintf(&b, "      \"assertionsPassed\": %v\n", sr.assertions_passed)
		strings.write_string(&b, i + 1 < len(reports) ? "    },\n" : "    }\n")
	}

	strings.write_string(&b, "  ]\n}\n")
	err := os.write_entire_file(path, strings.to_string(b))
	return err == nil
}

main :: proc() {
	out_dir := ".artifacts/visual-review"
	args := os.args
	for i := 1; i < len(args); i += 1 {
		if args[i] == "--out" && i + 1 < len(args) {
			out_dir = args[i + 1]
			i += 1
		}
	}

	if err := os.make_directory_all(out_dir); err != nil && err != .Exist {
		fmt.eprintf("error: failed to create output directory '%s': %v\n", out_dir, err)
		os.exit(1)
	}

	suite_start := time.tick_now()

	hc: Host_Capture
	defer host_capture_destroy(&hc)
	cb := make_host_callbacks(&hc)

	eng := pi.pi_odin_engine_create(&cb)
	if eng == nil {
		fmt.eprintln("error: pi_odin_engine_create returned nil")
		os.exit(1)
	}
	defer pi.pi_odin_engine_destroy(eng)

	desc := pi.Surface_Desc{
		struct_size   = size_of(pi.Surface_Desc),
		kind          = .Swap_Chain_Panel,
		native_handle = nil,
		width         = 1440,
		height        = 900,
		scale         = 1.0,
	}
	view := pi.pi_odin_view_create(eng, &desc)
	if view == nil {
		fmt.eprintln("error: pi_odin_view_create returned nil")
		os.exit(1)
	}
	defer pi.pi_odin_view_destroy(view)

	// Prove strict 0% GPU in Classic mode (`active == false`) before activating
	inactive_ret := pi.pi_odin_view_frame(view, 0.5)

	// Configure Windows host context + safe areas + Dark theme + realistic Pi Roam stream data
	send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
	send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1302,"h":38},"insets":{"top":0,"right":138,"bottom":0,"left":0},"dpr":1.0}`)
	send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
	send_page_msg(view, `{"type":"route","entry":"/w/ws_clickpm/s/ses_deploy"}`)
	feed_realistic_pi_data(view)

	pi.pi_odin_view_set_active(view, true)
	pi.pi_odin_view_focus(view, true)

	reports := make([dynamic]Scenario_Report)
	defer {
		for &sr in reports {
			delete(sr.file)
			delete(sr.titlebar_controls)
		}
		delete(reports)
	}
	rgba_scratch := make([dynamic]u8)
	defer delete(rgba_scratch)

	all_passed := true

	record_common :: proc(sr: ^Scenario_Report, view: ^pi.View, hc: ^Host_Capture, now_s: f64) {
		sr.active_dirty_frame_returned = pi.pi_odin_view_frame(view, now_s)
		sr.idle_frame_returned = pi.pi_odin_view_frame(view, now_s + 0.016)
		sr.scale = view.surface.scale
		for r in hc.titlebar_rects {
			append(&sr.titlebar_controls, r)
		}
		// Titlebar hit test verification: drag spacer vs control button vs composer text
		tb_y := view.shell.titlebar.height_dp * 0.5
		drag_x := view.shell.rail_width + 420.0
		sr.hit_drag_ok = pi.pi_odin_view_hit_test(view, drag_x, tb_y) == .Drag
		if len(hc.titlebar_rects) > 0 {
			cr := hc.titlebar_rects[len(hc.titlebar_rects) - 1]
			sr.hit_control_ok = pi.pi_odin_view_hit_test(view, cr.x + cr.w * 0.5, cr.y + cr.h * 0.5) == .Control
		}
		if ui.rect_w(view.shell.composer_text_rect) > 10 {
			cr := view.shell.composer_text_rect
			sr.hit_text_ok = pi.pi_odin_view_hit_test(view, cr.x0 + 24, (cr.y0 + cr.y1) * 0.5) == .Text
		}
		sr.has_ime_caret = hc.has_ime_caret
		sr.ime_caret = hc.ime_caret
		cnt, bytes, valid := query_a11y_metrics(view)
		sr.a11y_node_count = cnt
		sr.a11y_bytes = bytes
		_ = valid
	}

	// =========================================================================
	// 1. 01-coding-session-dark.png (1440x900 @ 1x, Dark, IME pre-edit + hover)
	// =========================================================================
	{
		// Initial layout so widget rects are known
		_ = pi.pi_odin_view_frame(view, 1.0)
		// Hover second pinned Rail session row (`ses_blur` around y=184)
		_ = send_pointer(view, 0, 0, 120, 184, 1.05)
		// Type Chinese prefix and activate IME pre-edit composition (6 runes)
		send_text(view, "请确认 ")
		send_ime_compose(view, "毛玻璃对比度", 0, 6)

		sr := Scenario_Report{
			name                    = "01-coding-session-dark",
			inactive_frame_returned = inactive_ret,
		}
		record_common(&sr, view, &hc, 1.10)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "01-coding-session-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && !sr.inactive_frame_returned && !sr.idle_frame_returned &&
			sr.hit_drag_ok && sr.hit_control_ok && sr.hit_text_ok &&
			sr.has_ime_caret && sr.a11y_node_count >= 5 && len(sr.titlebar_controls) >= 3
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[1/8] %s (%dx%d, %.1fms, a11y=%d, tb=%d, ok=%v)\n", sr.name, w, h, ms, sr.a11y_node_count, len(sr.titlebar_controls), sr.assertions_passed)
	}

	// =========================================================================
	// 2. 02-coding-session-light.png (1440x900 @ 1x, Default Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		sr := Scenario_Report{name = "02-coding-session-light", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 2.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "02-coding-session-light.png", LIGHT_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && !sr.idle_frame_returned && !view.shell.theme.is_dark &&
			abs(view.shell.theme.backdrop_lift - 0.4) < 0.01 && sr.a11y_node_count >= 5
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[2/8] %s (%dx%d, %.1fms, lift=%.2f, ok=%v)\n", sr.name, w, h, ms, view.shell.theme.backdrop_lift, sr.assertions_passed)
	}

	// =========================================================================
	// 3. 03-command-palette-dark.png (1440x900 @ 1x, Ctrl+K Frosted Glass Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		_ = pi.pi_odin_view_frame(view, 3.0)
		// Open Command Palette via Ctrl+K
		_ = send_key(view, 0x4B, 2)
		send_text(view, "glass")
		mid_anim := pi.pi_odin_view_frame(view, 3.035) // mid-100ms reveal must return true!

		sr := Scenario_Report{name = "03-command-palette-dark", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 3.20) // reveal finished -> idle returns false!
		sr.active_dirty_frame_returned = mid_anim
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "03-command-palette-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && mid_anim && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[3/8] %s (%dx%d, %.1fms, midAnim=%v, idle=%v, ok=%v)\n", sr.name, w, h, ms, mid_anim, sr.idle_frame_returned, sr.assertions_passed)
	}

	// =========================================================================
	// 4. 04-command-palette-light.png (1440x900 @ 1x, Ctrl+K Frosted Glass Light)
	// =========================================================================
	{
		// Close and reopen over Light workspace with empty query showing grouped commands & sessions
		_ = send_key(view, 0x1B, 0) // Esc
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		_ = pi.pi_odin_view_frame(view, 4.0)
		_ = send_key(view, 0x4B, 2) // Ctrl+K
		_ = send_key(view, 0x28, 0) // Down arrow to highlight second item
		mid_anim := pi.pi_odin_view_frame(view, 4.035)

		sr := Scenario_Report{name = "04-command-palette-light", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 4.20)
		sr.active_dirty_frame_returned = mid_anim
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "04-command-palette-light.png", LIGHT_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && !view.shell.theme.is_dark &&
			abs(view.shell.theme.backdrop_lift - 0.4) < 0.01 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[4/8] %s (%dx%d, %.1fms, lift=%.2f, ok=%v)\n", sr.name, w, h, ms, view.shell.theme.backdrop_lift, sr.assertions_passed)
	}

	// =========================================================================
	// 5. 05-submenu-safe-triangle-dark.png (1440x900 @ 1x, + Multi-level Menu)
	// =========================================================================
	{
		_ = send_key(view, 0x1B, 0) // close palette
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		_ = pi.pi_odin_view_frame(view, 5.0)
		host_capture_clear_messages(&hc)

		// Click `+` Quick Menu button in Titlebar!
		qb := view.shell.titlebar.quick_btn_rect
		qcx := (qb.x0 + qb.x1) * 0.5
		qcy := (qb.y0 + qb.y1) * 0.5
		_ = send_pointer(view, 1, 1, qcx, qcy, 5.02)
		_ = send_pointer(view, 2, 1, qcx, qcy, 5.03)
		_ = pi.pi_odin_view_frame(view, 5.05)

		// Hover item index 3 ("外观主题 / Theme" submenu trigger) inside level-0 menu
		lvl0 := view.shell.menu.levels[0].rect
		theme_y := lvl0.y0 + ui.MENU_PADDING_DP + ui.MENU_ITEM_HEIGHT_DP * 2 + 9.0 + ui.MENU_ITEM_HEIGHT_DP * 0.5
		// Approach from center of level 0 to open level-1 submenu
		_ = send_pointer(view, 0, 0, (lvl0.x0 + lvl0.x1) * 0.5, theme_y, 5.08)
		_ = pi.pi_odin_view_frame(view, 5.10)

		// Move diagonally toward level-1 submenu over the row below to trigger `8dp / 200ms` safe triangle + `wakeup`!
		lvl1 := view.shell.menu.levels[1].rect
		diag_x: f32
		if view.shell.menu.levels[1].on_left {
			diag_x = lvl0.x0 + 18.0
		} else {
			diag_x = lvl0.x1 - 18.0
		}
		diag_y := theme_y + ui.MENU_ITEM_HEIGHT_DP * 0.85
		_ = send_pointer(view, 0, 0, diag_x, diag_y, 5.12)
		wakeup_ms := extract_wakeup_delay_ms(hc.page_sends[:])

		// Wait past 100ms reveal while still inside 200ms safe-triangle grace window (5.23s < 5.12 + 0.20 = 5.32s)
		sr := Scenario_Report{
			name                    = "05-submenu-safe-triangle-dark",
			inactive_frame_returned = false,
			wakeup_delay_ms         = wakeup_ms,
		}
		record_common(&sr, view, &hc, 5.23)
		_ = lvl1
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "05-submenu-safe-triangle-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.menu.open && view.shell.menu.levels[1].open &&
			wakeup_ms > 0 && wakeup_ms <= 200 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[5/8] %s (%dx%d, %.1fms, wakeup=%dms, subOpen=%v, ok=%v)\n", sr.name, w, h, ms, wakeup_ms, view.shell.menu.levels[1].open, sr.assertions_passed)
	}

	// =========================================================================
	// 6. 06-inbox-dark.png (1440x900 @ 1x, Inbox view with waiting approvals)
	// =========================================================================
	{
		_ = send_key(view, 0x1B, 0) // close menu
		send_page_msg(view, `{"type":"route","entry":"/w/ws_clickpm/inbox"}`)

		sr := Scenario_Report{name = "06-inbox-dark", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 6.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "06-inbox-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox && len(view.store.inbox_waiting) == 2 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[6/8] %s (%dx%d, %.1fms, waiting=%d, ok=%v)\n", sr.name, w, h, ms, len(view.store.inbox_waiting), sr.assertions_passed)
	}

	// =========================================================================
	// 7. 07-fallback-card-dark.png (1440x900 @ 1x, Uncovered route native card)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/w/ws_clickpm/~settings/providers"}`)

		sr := Scenario_Report{name = "07-fallback-card-dark", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 7.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "07-fallback-card-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms

		// End-to-end interaction verification:
		// 7a. Click Classic / 经典 toggle pill in titlebar -> `{"type":"toggle"}`
		host_capture_clear_messages(&hc)
		if len(hc.titlebar_rects) > 0 {
			cls := hc.titlebar_rects[len(hc.titlebar_rects) - 1]
			cx := cls.x + cls.w * 0.5
			cy := cls.y + cls.h * 0.5
			_ = send_pointer(view, 1, 1, cx, cy, 7.10)
			_ = send_pointer(view, 2, 1, cx, cy, 7.12)
		}
		for m in hc.page_sends {
			if strings.contains(m, `"type":"toggle"`) do sr.toggle_emitted = true
		}

		// 7b. Click second pinned session row in Rail (`ses_blur` around y=184) -> `{"type":"navigate",...}`
		host_capture_clear_messages(&hc)
		_ = send_pointer(view, 1, 1, 120, 184, 7.20)
		_ = send_pointer(view, 2, 1, 120, 184, 7.22)
		for m in hc.page_sends {
			if strings.contains(m, `"type":"navigate"`) do sr.navigate_emitted = true
		}

		// 7c. Return to coding session, commit IME text & press Enter -> `transcript.send` via `transport_send`
		send_page_msg(view, `{"type":"route","entry":"/w/ws_clickpm/s/ses_deploy"}`)
		_ = pi.pi_odin_view_frame(view, 7.30)
		pi.pi_odin_view_focus(view, true)
		host_capture_clear_messages(&hc)
		commit_txt := "确认通过"
		pi.pi_odin_view_ime_commit(view, pi.Str{ptr = raw_data(commit_txt), len = c.size_t(len(commit_txt))})
		_ = send_key(view, 0x0D, 0) // Enter
		for m in hc.transport_sends {
			if strings.contains(m, `"method":"transcript.send"`) do sr.transport_send_emitted = true
		}

		sr.assertions_passed = ok && sr.toggle_emitted && sr.navigate_emitted && sr.transport_send_emitted
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[7/8] %s (%dx%d, %.1fms, toggle=%v, nav=%v, send=%v, ok=%v)\n",
			sr.name, w, h, ms, sr.toggle_emitted, sr.navigate_emitted, sr.transport_send_emitted, sr.assertions_passed)
	}

	// =========================================================================
	// 8. 08-macos-hidpi-dark.png (1440x900 @ 2.0x = 2880x1800 physical px, macOS)
	// =========================================================================
	{
		pi.pi_odin_view_resize(view, 1440, 900, 2.0)
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":2.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/w/ws_clickpm/s/ses_deploy"}`)
		_ = send_pointer(view, 0, 0, 120, 190, 8.05)

		sr := Scenario_Report{name = "08-macos-hidpi-dark", inactive_frame_returned = false}
		record_common(&sr, view, &hc, 8.10)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, "08-macos-hidpi-dark.png", DARK_BACKDROP, &rgba_scratch)
		sr.file = path
		sr.width_px = w
		sr.height_px = h
		sr.render_ms = ms
		sr.assertions_passed = ok && w == 2880 && h == 1800 && !sr.idle_frame_returned &&
			sr.hit_drag_ok && sr.hit_control_ok && sr.a11y_node_count >= 5
		if !sr.assertions_passed do all_passed = false
		append(&reports, sr)
		fmt.printf("[8/8] %s (%dx%d, %.1fms, scale=%.1f, ok=%v)\n", sr.name, w, h, ms, sr.scale, sr.assertions_passed)
	}

	total_ms := time.duration_milliseconds(time.tick_since(suite_start))
	report_path, _ := filepath.join({out_dir, "report.json"}, context.temp_allocator)
	if !write_json_report(report_path, reports[:], total_ms, all_passed) {
		fmt.eprintf("error: failed to write report '%s'\n", report_path)
		os.exit(1)
	}

	fmt.printf("\nVisual review complete: %d frames in %.1f ms -> %s (allPassed=%v)\n", len(reports), total_ms, out_dir, all_passed)
	if !all_passed {
		os.exit(2)
	}
}
