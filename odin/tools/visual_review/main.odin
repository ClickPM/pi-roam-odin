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
import ime "../../src/ime"
import proto "../../src/proto"
import ui "../../src/ui"

// Standalone 12-Frame GPU Offscreen Visual & Interaction Review Harness for Pi Roam Remastered.
// Renders all 7 Glass-Odin Design System boards (11 frames @ 1440x900 1x + 1 frame @ 2880x1800 2x HiDPI)
// through the real `pi_odin` C ABI / Engine + DX12/Metal `vendor:wgpu` pipelines and writes
// PNG snapshots + `report.json` into `.artifacts/visual-review/`.
//
// `vendor:stb/image` is imported ONLY by this CLI tool, keeping `pi_odin.dll` / `libpi_odin.a`
// completely free of image-encoding dependencies.

DARK_BACKDROP  :: [4]f32{0.08, 0.11, 0.17, 1.0}
MERINO_BACKDROP :: [4]f32{0.10, 0.09, 0.08, 1.0}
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

send_key :: proc(v: ^pi.View, id: ui.Key_Id, modifiers: u32 = 0) -> bool {
	ev := pi.Key_Event{
		struct_size = size_of(pi.Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(v.store.host_ctx.platform, id),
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

g_only_filters: [dynamic]string

vr_matches_only :: proc(name: string) -> bool {
	if len(g_only_filters) == 0 do return true
	for f in g_only_filters {
		if len(f) > 0 && strings.contains(name, f) do return true
	}
	return false
}

vr_set_single_chat :: proc(pt: ^ui.Pane_Tree) {
	ui.panes_set_single_group(pt, {.Chat}, .Chat)
}

vr_set_two_cols :: proc(pt: ^ui.Pane_Tree, ratio: f64 = 0.462) {
	right_tabs := ui.pane_group_tabs(&pt.groups[1])
	if len(right_tabs) == 0 {
		ui.panes_set_two_columns(pt, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, ratio, pt.active_group == 1 ? 1 : 0)
		return
	}
	l_buf: [ui.PANE_MAX_TABS]ui.Pane_Kind
	l_n := 0
	for t in ui.pane_group_tabs(&pt.groups[0]) {
		if l_n < ui.PANE_MAX_TABS { l_buf[l_n] = t; l_n += 1 }
	}
	if l_n == 0 { l_buf[0] = .Chat; l_n = 1 }
	r_buf: [ui.PANE_MAX_TABS]ui.Pane_Kind
	r_n := 0
	for t in right_tabs {
		if r_n < ui.PANE_MAX_TABS { r_buf[r_n] = t; r_n += 1 }
	}
	ui.panes_set_two_columns(pt, l_buf[:l_n], pt.groups[0].active_tab, r_buf[:r_n], pt.groups[1].active_tab, ratio, pt.active_group == 1 ? 1 : 0)
}

capture_and_save_png :: proc(
	v: ^pi.View,
	out_dir: string,
	filename: string,
	backdrop_rgba: [4]f32,
	rgba_scratch: ^[dynamic]u8,
) -> (abs_path: string, w_px: u32, h_px: u32, render_ms: f64, ok: bool) {
	if !vr_matches_only(filename) {
		return "", 0, 0, 0, true
	}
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

send_sub_snap :: proc(v: ^pi.View, tk: proto.Topic_Kind, tpl: string) {
	sid := proto.store_topic_sub_id(&v.store, tk)
	if len(sid) == 0 do return
	frame, _ := strings.replace(tpl, "$SUB", sid, 1, context.temp_allocator)
	send_stream_frame(v, frame)
}

vr_seed_patch :: proc(v: ^pi.View, path, raw: string, cut: bool = false, fail_msg: string = "") {
	ch := &v.shell.changes
	if ch.last_read_seq != v.store.git_read_seq {
		ui.changes_on_git_status_updated(&v.shell, &v.store)
	}
	if old_k, old_pe := delete_key(&ch.patches, path); len(old_k) > 0 {
		pe_mut := old_pe
		proto.parsed_patch_destroy(&pe_mut.parsed)
		if len(pe_mut.error_msg) > 0 do delete(pe_mut.error_msg)
		if len(pe_mut.latest_call_id) > 0 do delete(pe_mut.latest_call_id)
		if len(pe_mut.req_session) > 0 do delete(pe_mut.req_session)
		if len(pe_mut.req_machine) > 0 do delete(pe_mut.req_machine)
		if len(pe_mut.req_root) > 0 do delete(pe_mut.req_root)
		if len(pe_mut.req_from) > 0 do delete(pe_mut.req_from)
		if len(pe_mut.req_to) > 0 do delete(pe_mut.req_to)
		if len(pe_mut.req_path) > 0 do delete(pe_mut.req_path)
		delete(old_k)
	}
	if len(fail_msg) > 0 {
		ch.patches[strings.clone(path)] = ui.Patch_Entry{
			status          = .Failed,
			error_msg       = strings.clone(fail_msg),
			loaded_read_seq = v.store.git_read_seq,
			want_read_seq   = v.store.git_read_seq,
		}
		return
	}
	ch.patches[strings.clone(path)] = ui.Patch_Entry{
		status          = .Ready,
		has_loaded      = true,
		parsed          = proto.parse_patch(raw, clone_raw = true),
		cut             = cut,
		raw_hash        = ui.ui_hash_str64(raw),
		raw_len         = len(raw),
		content_rev     = 1,
		loaded_read_seq = v.store.git_read_seq,
		want_read_seq   = v.store.git_read_seq,
	}
}

feed_changes_uncommitted :: proc(v: ^pi.View) {
	send_sub_snap(v, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/s2c-coding","baseBranch":"main","changedFiles":[{"path":"odin/src/gpu/font.odin","status":"M","additions":68,"deletions":14},{"path":"odin/src/gpu/shaders/ui_uber.wgsl","status":"M","additions":42,"deletions":8},{"path":"odin/src/ui/virtual_lines.odin","status":"A","additions":254,"deletions":0},{"path":"odin/src/ui/board_coding.odin","status":"M","additions":312,"deletions":96}]}}`)
	vr_seed_patch(v, "odin/src/gpu/font.odin",
		"diff --git a/odin/src/gpu/font.odin b/odin/src/gpu/font.odin\n--- a/odin/src/gpu/font.odin\n+++ b/odin/src/gpu/font.odin\n@@ -162,4 +162,8 @@ rasterize_glyph :: proc(atlas: ^Font_Atlas, key: Glyph_Key)\n     scale := stbtt.ScaleForPixelHeight(&face.info, size_px)\n-    stbtt.MakeGlyphBitmap(&face.info, dst, w, h, w, scale, scale, glyph_idx)\n+    if size_px <= 40.0 {\n+        // 2x2 oversampled rasterization + box filter for print-sharp 9dp-12dp CJK\n+        stbtt.MakeGlyphBitmap(&face.info, os_buf, ow, oh, ow, scale*2, scale*2, glyph_idx)\n+        downsample_2x2_box(os_buf, dst, w, h, ow, oh)\n+    }\n     atlas_upload_region(atlas, gx, gy, w, h, dst)\n")
	vr_seed_patch(v, "odin/src/gpu/shaders/ui_uber.wgsl",
		"diff --git a/odin/src/gpu/shaders/ui_uber.wgsl b/odin/src/gpu/shaders/ui_uber.wgsl\n--- a/odin/src/gpu/shaders/ui_uber.wgsl\n+++ b/odin/src/gpu/shaders/ui_uber.wgsl\n@@ -88,3 +88,5 @@ fn fs_main(in: VsOut) -> @location(0) vec4<f32>\n     let dist = sd_rounded_box(p, half_size, radius);\n-    let alpha = 1.0 - smoothstep(-0.5, 0.5, dist);\n+    let aa = max(fwidth(dist), 0.5);\n+    let alpha = 1.0 - smoothstep(-aa, aa, dist);\n     return vec4<f32>(color.rgb, color.a * alpha);\n")
	vr_seed_patch(v, "odin/src/ui/virtual_lines.odin",
		"diff --git a/odin/src/ui/virtual_lines.odin b/odin/src/ui/virtual_lines.odin\n--- /dev/null\n+++ b/odin/src/ui/virtual_lines.odin\n@@ -0,0 +1,4 @@\n+package pi_odin_ui\n+\n+// K7: Virtualized Visible-Line Layout Cache\n+Virtual_File_Cache :: struct {\n")
	vr_seed_patch(v, "odin/src/ui/board_coding.odin",
		"diff --git a/odin/src/ui/board_coding.odin b/odin/src/ui/board_coding.odin\n--- a/odin/src/ui/board_coding.odin\n+++ b/odin/src/ui/board_coding.odin\n@@ -12,2 +12,3 @@ build_pane_state_view\n     box.style.align = {.Center, .Center}\n+    box.style.gap = 8.0\n")
}

feed_changes_branch :: proc(v: ^pi.View) {
	now_ms := time.to_unix_nanoseconds(time.now()) / 1_000_000
	snap := fmt.tprintf(`{{"kind":"snap","subId":"$SUB","topic":"git.status","data":{{"session":"ses_deploy","rev":1,"scope":"branch","machine":"mach_local","root":"/work/pi-roam-odin","range":{{"from":"base_main","to":"head_s2c"}},"branch":"feat/s2c-coding","baseBranch":"main","cut":true,"commits":[{{"id":"c90363a5","short":"90363a5","title":"Phase 3: 2x2 oversampled CJK atlas & specular glass","author":"Click","at":%d}},{{"id":"c72a91bc","short":"72a91bc","title":"K7: virtualized line cache for 10k-line diffs","author":"Click","at":%d}}],"folders":[{{"path":"docs/generated-snapshots","files":124}}],"changedFiles":[{{"path":"odin/src/ui/virtual_lines.odin","status":"A","additions":264,"deletions":0}},{{"path":"odin/src/ui/board_coding.odin","status":"M","additions":418,"deletions":112}},{{"path":"odin/src/ui/legacy_pane.odin","status":"D","additions":0,"deletions":88}},{{"path":"odin/src/proto/stream.odin","status":"R","previous":"odin/src/proto/old_stream.odin","additions":94,"deletions":18}}]}}}}`, now_ms - 18 * 60 * 1000, now_ms - 3 * 3600 * 1000)
	send_sub_snap(v, .Git_Status, snap)
	vr_seed_patch(v, "odin/src/ui/virtual_lines.odin",
		"diff --git a/odin/src/ui/virtual_lines.odin b/odin/src/ui/virtual_lines.odin\n--- /dev/null\n+++ b/odin/src/ui/virtual_lines.odin\n@@ -1,4 +1,6 @@ package pi_odin_ui\n package pi_odin_ui\n+// K7: Virtualized Visible-Line Layout Cache\n+Virtual_File_Cache :: struct {\n     y_offsets: [dynamic]f32,\n@@ -190,3 +194,5 @@ virtual_visible_range\n-    return 0, len(y_offsets) - 1\n+    lo_y := max(0.0, vis_y0 - overscan)\n+    hi_y := max(lo_y, vis_y1 + overscan)\n", cut = true)
	vr_seed_patch(v, "odin/src/ui/board_coding.odin",
		"diff --git a/odin/src/ui/board_coding.odin b/odin/src/ui/board_coding.odin\n--- a/odin/src/ui/board_coding.odin\n+++ b/odin/src/ui/board_coding.odin\n@@ -40,2 +40,3 @@\n     pane.style.direction = .Y\n+    pane.style.gap = 6.0\n")
	vr_seed_patch(v, "odin/src/ui/legacy_pane.odin",
		"diff --git a/odin/src/ui/legacy_pane.odin b/odin/src/ui/legacy_pane.odin\n--- a/odin/src/ui/legacy_pane.odin\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-package pi_odin_ui\n-// removed legacy pane\n")
	vr_seed_patch(v, "odin/src/proto/stream.odin",
		"diff --git a/odin/src/proto/old_stream.odin b/odin/src/proto/stream.odin\nrename from odin/src/proto/old_stream.odin\nrename to odin/src/proto/stream.odin\n--- a/odin/src/proto/old_stream.odin\n+++ b/odin/src/proto/stream.odin\n@@ -10,2 +10,3 @@\n Stream_Store :: struct {\n+    git_read_seq: u64,\n")
}

feed_files_root_and_text :: proc(v: ^pi.View) {
	send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"/work/pi-roam-odin","entries":[{"name":"odin","path":"/work/pi-roam-odin/odin","kind":"dir","size":0},{"name":"plugin","path":"/work/pi-roam-odin/plugin","kind":"dir","size":0},{"name":"docs","path":"/work/pi-roam-odin/docs","kind":"dir","size":0},{"name":"README.md","path":"/work/pi-roam-odin/README.md","kind":"file","size":4820},{"name":"AGENTS.md","path":"/work/pi-roam-odin/AGENTS.md","kind":"file","size":6210}]}}`)
	req := proto.build_call_files_read(&v.store, v.store.active_session_id, "/work/pi-roam-odin/README.md")
	defer delete(req)
	cid := ""
	if val, err := json.parse_string(req); err == .None {
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			if cstr, cok := obj["callId"].(json.String); cok {
				cid = strings.clone(cstr, context.temp_allocator)
			}
		}
	}
	if len(cid) > 0 {
		res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/work/pi-roam-odin/README.md","language":"markdown","binary":false,"size":248,"content":"# Pi Roam Remastered\n\nNative Odin + WebGPU UI layer for Pi Roam.\n\n## Features\n- Live Changes, Files, and Terminals panes\n- Virtualized 10,000-line file & diff rendering\n- Strict zero-idle-frame rendering at rest\n"}}`, "$CID", cid, 1, context.temp_allocator)
		send_stream_frame(v, res)
	}
}

feed_deploy_transcript :: proc(v: ^pi.View) {
	send_sub_snap(v, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"请核验 Glass-Odin v1.0 的 7 块设计板：L3 浅色毛玻璃、2x 过采样中文字形、多窗格分屏、以及安全三角形 wakeup 定时器。","createdAt":1766536320000},{"id":"m2","role":"assistant","thinking":"正在核对 ui_uber.wgsl 解析圆弧 SDF、2x2 过采样字形图集以及 glass_blur.wgsl 的 .Capture -> Scrim/Shadow -> .Draw 顺序…","text":"已完成 Glass-Odin v1.0 全管线核验：L1 50% 透明壳体透出原生 Mica/Vibrancy，L2 6dp 实心阅读舱提供清晰视觉锚点，L3 悬浮面板叠加 1px 顶部高光棱线并严格先 .Capture 再绘制遮罩与 erf() 阴影。","createdAt":1766536380000},{"id":"m3","role":"tool","toolName":"wgpu.verify_pipeline","toolStatus":"done","text":"DX12 / Metal offscreen readback PASS — 2x oversampled CJK + arc SDF + glass blur (0 leaks)","createdAt":1766536380000},{"id":"m4","role":"user","text":"太棒了，请对比 Git Diff 并检查 2x HiDPI 下暗色与浅色界面的层次感。","createdAt":1766536440000}]}}`)
}

feed_terminals_list :: proc(v: ^pi.View) {
	send_sub_snap(v, .Terminals_List, `{"kind":"snap","subId":"$SUB","topic":"terminals.list","data":{"rows":[{"id":"term_1","title":"zsh — odin test","running":true},{"id":"term_2","title":"wgpu-inspect — metal","running":true},{"id":"term_3","title":"git status — worktree","running":false}]}}`)
}

feed_inbox_list :: proc(v: ^pi.View) {
	// Inbox waiting requests & history (§2.4–§2.5, using real upstream kinds, outcomes & millisecond timestamps)
	send_sub_snap(v, .Inbox_List, `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":3,"waiting":[{"id":"inb_1","sessionId":"ses_blur","sessionTitle":"WebGPU 毛玻璃双通道模糊调优","kind":"pi.things.question","title":"是否在集显设备上启用全分辨率 2-Pass Separable Gaussian Blur？","summary":"4K 分辨率下 scissor 裁剪后实测仅增加 0.14 ms 帧耗，建议默认开启以保持 L3 浅色主题通透感。","createdAt":1766563200000},{"id":"inb_2","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"pi.things.elevation","title":"Run production schema migration & drop legacy index shim?","summary":"Deploy pipeline is paused at step 3/5 waiting for approval before executing db_migrate --apply.","createdAt":1766563020000},{"id":"inb_3","sessionId":"ses_cjk","sessionTitle":"中英文混排字形图集与 IME 对齐","kind":"pi.things.elevation","title":"Enable 2x2 oversampled glyph rasterization for CJK <= 14dp?","summary":"Improves 9dp-12dp small label sharpness by ~40% with +1.8MB R8 atlas memory budget.","createdAt":1766562540000}],"history":[{"id":"inb_h1","sessionId":"ses_blur","sessionTitle":"WebGPU 毛玻璃双通道模糊调优","kind":"pi.things.elevation","title":"Lock Light backdrop_lift = 0.40 in design-tokens.json","decision":"approved","outcome":"resolved","resolvedAt":1766559600000},{"id":"inb_h2","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"pi.things.question","title":"Use 8dp / 200ms safe triangle grace window","decision":"rejected","outcome":"declined","resolvedAt":1766552400000},{"id":"inb_h3","sessionId":"ses_cjk","sessionTitle":"中英文混排字形图集与 IME 对齐","kind":"pi.things.question","title":"Which release branch should receive the font atlas patch?","outcome":"expired","resolvedAt":1766548800000},{"id":"inb_h4","sessionId":"ses_winui","sessionTitle":"WinUI 3 SwapChainPanel Mica 透传","kind":"pi.things.question","title":"Keep legacy acrylic fallback for Windows 10 builds?","outcome":"closed","closedWhy":"asker-gone","resolvedAt":1766545200000}]}}`)
}

feed_realistic_pi_data :: proc(v: ^pi.View, lang_pref: ui.Language_Pref) {
	pi.pi_odin_view_transport_open(v)

	// 1. Handshake v1 + p4 1.11.0 (with userName="Ann" for A2/A10 account capsule verification)
	send_stream_frame(v, `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Pi Roam · ClickPM","userName":"Ann","rootWorkspace":"ws_clickpm"}`)

	// 2. Sessions list with Chinese & English projects and rows (Pinned + Project folders + Archive)
	send_stream_frame(v, `{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"p_glass","name":"pi-roam-odin"},{"id":"p_render","name":"glass-renderer"}],"rows":[{"id":"ses_deploy","title":"Deploy fix & multi-pane audit","projectId":"p_glass","pinned":true,"run":"busy","updatedAt":1766563200000,"mainConversation":"conv_deploy"},{"id":"ses_blur","title":"WebGPU 毛玻璃双通道模糊调优","projectId":"p_render","pinned":true,"run":"idle","unread":true,"updatedAt":1766563080000,"mainConversation":"conv_blur"},{"id":"ses_cjk","title":"中英文混排字形图集与 IME 对齐","projectId":"p_glass","pinned":false,"run":"idle","updatedAt":1766562360000,"mainConversation":"conv_cjk"},{"id":"ses_winui","title":"WinUI 3 SwapChainPanel Mica 透传","projectId":"p_glass","pinned":false,"run":"idle","updatedAt":1766559600000,"mainConversation":"conv_winui"},{"id":"ses_macos","title":"AppKit CAMetalLayer 实时缩放同步","projectId":"p_render","pinned":false,"run":"idle","updatedAt":1766552400000,"mainConversation":"conv_macos"},{"id":"ses_old","title":"Legacy WebView2 bridge cleanup","projectId":"p_glass","archived":true,"run":"idle","updatedAt":1766390400000,"mainConversation":"conv_old"}]}}`)

	// 3. Inbox waiting requests & history
	feed_inbox_list(v)

	// 4. Transcript snapshot + streaming ops
	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries))
	defer delete(tr_sub)
	tr_snap := strings.concatenate({`{"kind":"snap","subId":"`, tr_sub, `","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"m1","role":"user","text":"请核验 Glass-Odin v1.0 的 7 块设计板：L3 浅色毛玻璃、2x 过采样中文字形、多窗格分屏、以及安全三角形 wakeup 定时器。","createdAt":1766536320000},{"id":"m2","role":"assistant","thinking":"正在核对 ui_uber.wgsl 解析圆弧 SDF、2x2 过采样字形图集以及 glass_blur.wgsl 的 .Capture -> Scrim/Shadow -> .Draw 顺序…","text":"已完成 Glass-Odin v1.0 全管线核验：L1 50% 透明壳体透出原生 Mica/Vibrancy，L2 6dp 实心阅读舱提供清晰视觉锚点，L3 悬浮面板叠加 1px 顶部高光棱线并严格先 .Capture 再绘制遮罩与 erf() 阴影。","createdAt":1766536380000},{"id":"m3","role":"tool","toolName":"wgpu.verify_pipeline","toolStatus":"ok","text":"DX12 / Metal offscreen readback PASS — 2x oversampled CJK + arc SDF + glass blur (0 leaks)","createdAt":1766536380000},{"id":"m4","role":"user","text":"太棒了，请对比 Git Diff 并检查 2x HiDPI 下暗色与浅色界面的层次感。","createdAt":1766536440000}]}}`})
	defer delete(tr_snap)
	send_stream_frame(v, tr_snap)
	tr_ops := strings.concatenate({`{"kind":"ops","subId":"`, tr_sub, `","ops":[{"op":"append_thinking","entryId":"m2","delta":" 已确认 Light 主题 backdrop_lift = 0.40 且全部 43 套调色板通过 WCAG 2.1 对比度校验。"},{"op":"append_text","entryId":"m2","delta":" 全部 9 项单元与渲染测试零泄漏通过。"},{"op":"set_run","run":"idle"}]}`})
	defer delete(tr_ops)
	send_stream_frame(v, tr_ops)

	// 5. Phase 3 §2.4 topics: live subIds for enabled topics
	feed_changes_uncommitted(v)

	if lang_pref == .Zh_Hans {
		send_sub_snap(v, .Preferences, `{"kind":"snap","subId":"$SUB","topic":"preferences","data":{"language":"zh-Hans"}}`)
	} else {
		send_sub_snap(v, .Preferences, `{"kind":"snap","subId":"$SUB","topic":"preferences","data":{"language":"en"}}`)
	}
}

feed_home_and_settings_live :: proc(v: ^pi.View) {
	send_sub_snap(v, .Home_Overview, `{"kind":"snap","subId":"$SUB","topic":"home.overview","data":{"piName":"Pi Roam · ClickPM","apps":[],"globalThings":[{"id":"prov_anth","kind":"pi.providers.anthropic","title":"Anthropic","status":"active"},{"id":"tools_cod","kind":"pi.coding.tools","title":"Coding tools","status":"active"},{"id":"mcp_git","kind":"pi.mcp.git","title":"GitHub MCP","status":"blocked"}]}}`)
	send_sub_snap(v, .Settings_Overview, `{"kind":"snap","subId":"$SUB","topic":"settings.overview","data":{"pluginsCount":4,"pendingApply":1,"things":[],"providers":[{"id":"prov_anth","name":"Anthropic","connected":true,"status":"signedIn","modelsCount":6},{"id":"prov_oai","name":"OpenAI","connected":true,"status":"signInAgain","modelsCount":8},{"id":"prov_goog","name":"Google Gemini","connected":true,"modelsCount":5}],"plugins":[{"id":"clickpm.odin","title":"Pi Roam Remastered","source":"yours","enabled":true,"pending":true,"state":"changed","locked":false,"errors":["build warning: check manifest"]},{"id":"pl_glass","title":"glass-inspector","source":"yours","enabled":true,"pending":false,"state":"loaded","locked":false},{"id":"pi.backup","title":"Backup","source":"builtin","enabled":true,"pending":false,"state":"loaded","locked":true},{"id":"pi.translations","title":"Translations","source":"builtin","enabled":false,"pending":true,"state":"off_pending","locked":false}]}}`)
}

feed_session_info_live :: proc(v: ^pi.View) {
	send_sub_snap(v, .Session_Info, `{"kind":"snap","subId":"$SUB","topic":"session.info","data":{"session":"ses_deploy","overview":{"model":"claude-opus-5-6","thinking":"high","tokensUsed":64200,"tokensLimit":1000000,"costUsd":0.48,"workingDir":"/work/pi-roam-odin","branch":"feat/s2d-boards"},"trace":[{"id":"tr1","step":"user","ms":0,"status":"ok"},{"id":"tr2","step":"claude-opus-5-6","ms":1450,"status":"ok"},{"id":"tr3","step":"read","ms":120,"status":"ok"},{"id":"tr4","step":"odin test","ms":890,"status":"running"}],"prompt":"You are Pi Roam Remastered's engineering assistant.\n\nFollow zero-fork rules:\n- Never modify vendor/pi.\n- Render real backend snapshots without fabricated placeholders.\n- Virtualize large files, diffs, and system prompts with O(N) single-pass wrapping.\n","tasks":[{"id":"tk1","title":"2x2 oversampled CJK & Bold faces","status":"done"},{"id":"tk2","title":"odin test — all packages","status":"running"}]}}`)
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

run_locale_suite :: proc(
	eng: ^pi.Engine,
	hc: ^Host_Capture,
	out_dir: string,
	lang_tag: string,
	lang_pref: ui.Language_Pref,
	reports: ^[dynamic]Scenario_Report,
	rgba_scratch: ^[dynamic]u8,
) -> bool {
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
		return false
	}
	defer pi.pi_odin_view_destroy(view)

	// Explicitly set language so screenshots never depend on the host OS locale.
	pi.view_set_language_pref(view, lang_pref)

	// Prove strict 0% GPU in Classic mode (`active == false`) before activating
	inactive_ret := pi.pi_odin_view_frame(view, 0.5)

	// Configure Windows host context + safe areas (`WinShell.dc.html`: 48dp tall, 146dp right reserve) + Dark theme
	send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
	send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
	send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
	send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
	feed_realistic_pi_data(view, lang_pref)

	pi.pi_odin_view_set_active(view, true)
	pi.pi_odin_view_focus(view, true)

	all_passed := true

	scenario_name :: proc(base, lang_tag: string) -> string {
		return fmt.aprintf("%s-%s", base, lang_tag)
	}

	scenario_png :: proc(base, lang_tag: string) -> string {
		return fmt.tprintf("%s-%s.png", base, lang_tag)
	}

	record_common :: proc(sr: ^Scenario_Report, view: ^pi.View, hc: ^Host_Capture, now_s: f64) {
		sr.active_dirty_frame_returned = pi.pi_odin_view_frame(view, now_s)
		if !vr_matches_only(sr.name) {
			sr.idle_frame_returned = false
			sr.hit_drag_ok = true
			sr.hit_control_ok = true
			sr.hit_text_ok = true
			return
		}
		settle_now := now_s
		settle_ret := true
		for _ in 0 ..< 8 {
			if !settle_ret do break
			settle_now += 0.1
			settle_ret = pi.pi_odin_view_frame(view, settle_now)
		}
		sr.idle_frame_returned = pi.pi_odin_view_frame(view, settle_now + 0.016)
		sr.scale = view.surface.scale
		for r in hc.titlebar_rects {
			append(&sr.titlebar_controls, r)
		}
		tb_y := view.shell.titlebar.height_dp * 0.5
		drag_x := view.shell.rail_width + 320.0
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
		cnt, bytes, _ := query_a11y_metrics(view)
		sr.a11y_node_count = cnt
		sr.a11y_bytes = bytes
	}

	// =========================================================================
	// 1. 01-board1-coding-multipane-dark
	// =========================================================================
	{
		vr_set_two_cols(&view.shell.panes, 0.462)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		_ = pi.pi_odin_view_frame(view, 1.0)
		_ = send_pointer(view, 0, 0, 120, 148, 1.05)
		send_text(view, "请确认 ")
		send_ime_compose(view, "毛玻璃对比度", 0, 6)

		base := "01-board1-coding-multipane-dark"
		sr := Scenario_Report{
			name                    = scenario_name(base, lang_tag),
			inactive_frame_returned = inactive_ret,
		}
		record_common(&sr, view, hc, 1.10)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !sr.inactive_frame_returned && !sr.idle_frame_returned &&
			sr.hit_drag_ok && sr.hit_control_ok && sr.hit_text_ok &&
			sr.has_ime_caret && sr.a11y_node_count >= 5 && len(sr.titlebar_controls) >= 3
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 1/28] %s (%dx%d, %.1fms, a11y=%d, tb=%d, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.a11y_node_count, len(sr.titlebar_controls), sr.assertions_passed)
	}

	// =========================================================================
	// 2. 02-board1-coding-multipane-light
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.shell.panes.groups[1].active_tab = .Files
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 1.95)
		feed_files_root_and_text(view)
		view.dirty = true

		base := "02-board1-coding-multipane-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 2.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !sr.idle_frame_returned && !view.shell.theme.is_dark &&
			abs(view.shell.theme.backdrop_lift - 0.4) < 0.01 && sr.a11y_node_count >= 5
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 2/28] %s (%dx%d, %.1fms, lift=%.2f, ok=%v)\n", lang_tag, sr.name, w, h, ms, view.shell.theme.backdrop_lift, sr.assertions_passed)
	}

	// =========================================================================
	// 3. 03-board2-glass-3level-menu-dark
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		_ = pi.pi_odin_view_frame(view, 3.0)
		host_capture_clear_messages(hc)

		ui.menu_open_quick(&view.shell.menu, ui.Vec2{286, 138}, 1440, 900, 3.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n, true)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Theme, 1440, 900, 3.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		_ = ui.menu_expand_submenu(&view.shell.menu, 1, .Sub_Theme_Dark, 1440, 900, 3.06, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.shell.menu.levels[2].hovered_idx = 4
		view.shell.menu.show_safe_triangle_visual = true

		lvl0 := view.shell.menu.levels[0].rect
		theme_idx := ui.menu_find_submenu_idx(&view.shell.menu, 0, .Sub_Theme)
		theme_y := ui.menu_item_center_y(&view.shell.menu, 0, theme_idx)
		_ = send_pointer(view, 0, 0, lvl0.x1 - 22.0, theme_y + ui.MENU_ITEM_HEIGHT_DP * 0.85, 3.08)
		wakeup_ms := extract_wakeup_delay_ms(hc.page_sends[:])
		view.dirty = true

		lvl2 := view.shell.menu.levels[2].rect
		_ = send_pointer(view, 0, 0, (lvl2.x0 + lvl2.x1) * 0.5, (lvl2.y0 + lvl2.y1) * 0.5, 3.19)

		base := "03-board2-glass-3level-menu-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag), wakeup_delay_ms = wakeup_ms}
		record_common(&sr, view, hc, 3.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.menu.open &&
			view.shell.menu.levels[0].open && view.shell.menu.levels[1].open && view.shell.menu.levels[2].open &&
			wakeup_ms > 0 && wakeup_ms <= 200 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 3/28] %s (%dx%d, %.1fms, wakeup=%dms, lvls=3, ok=%v)\n", lang_tag, sr.name, w, h, ms, wakeup_ms, sr.assertions_passed)
	}

	// =========================================================================
	// 4. 04-board2-glass-3level-menu-light
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		ui.menu_open_quick(&view.shell.menu, ui.Vec2{286, 138}, 1440, 900, 4.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n, true)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Theme, 1440, 900, 4.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		_ = ui.menu_expand_submenu(&view.shell.menu, 1, .Sub_Theme_Light, 1440, 900, 4.06, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.shell.menu.levels[2].hovered_idx = 2
		view.shell.menu.show_safe_triangle_visual = true
		view.dirty = true

		base := "04-board2-glass-3level-menu-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 4.22)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.menu.open && view.shell.menu.levels[2].open &&
			!view.shell.theme.is_dark && abs(view.shell.theme.backdrop_lift - 0.4) < 0.01 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 4/28] %s (%dx%d, %.1fms, lift=%.2f, ok=%v)\n", lang_tag, sr.name, w, h, ms, view.shell.theme.backdrop_lift, sr.assertions_passed)
	}

	// =========================================================================
	// 5. 05-board3-command-palette-dark
	// =========================================================================
	{
		_ = ui.menu_close(&view.shell.menu)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		_ = pi.pi_odin_view_frame(view, 5.0)
		_ = send_key(view, .K, 2)
		ui.palette_push_page(&view.shell.palette, .Switch_Theme, &view.store, &view.shell.catalog, &view.shell.i18n)
		send_text(view, "merino")
		mid_anim := pi.pi_odin_view_frame(view, 5.035)

		base := "05-board3-command-palette-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 5.20)
		sr.active_dirty_frame_returned = mid_anim
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && len(view.shell.palette.page_stack) == 1 && mid_anim && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 5/28] %s (%dx%d, %.1fms, chips=%d, midAnim=%v, ok=%v)\n", lang_tag, sr.name, w, h, ms, len(view.shell.palette.page_stack), mid_anim, sr.assertions_passed)
	}

	// =========================================================================
	// 6. 06-board3-command-palette-light
	// =========================================================================
	{
		_ = send_key(view, .Escape, 0)
		_ = send_key(view, .Escape, 0)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		_ = pi.pi_odin_view_frame(view, 6.0)
		_ = send_key(view, .K, 2)
		_ = send_key(view, .Down, 0)
		mid_anim := pi.pi_odin_view_frame(view, 6.035)

		base := "06-board3-command-palette-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 6.20)
		sr.active_dirty_frame_returned = mid_anim
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && !view.shell.theme.is_dark &&
			abs(view.shell.theme.backdrop_lift - 0.4) < 0.01 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 6/28] %s (%dx%d, %.1fms, lift=%.2f, ok=%v)\n", lang_tag, sr.name, w, h, ms, view.shell.theme.backdrop_lift, sr.assertions_passed)
	}

	// =========================================================================
	// 7. 07-board4-inbox-split-dark (uses real delayed decline flow)
	// =========================================================================
	{
		_ = send_key(view, .Escape, 0)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		ui.shell_set_inbox_selected_id(&view.shell, "inb_1")
		pi.view_start_inbox_decline(view, "inb_2")
		view.dirty = true

		base := "07-board4-inbox-split-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 7.35)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox && len(view.store.inbox_waiting) == 3 && view.shell.decline.state == .Pending && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 7/28] %s (%dx%d, %.1fms, waiting=%d, declinePending=%v, ok=%v)\n", lang_tag, sr.name, w, h, ms, len(view.store.inbox_waiting), view.shell.decline.state == .Pending, sr.assertions_passed)
	}

	// =========================================================================
	// 8. 08-board5-home-launcher-dark
	// =========================================================================
	{
		pi.view_undo_inbox_decline(view)
		view.shell.toast_active = false
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app"}`)
		view.dirty = true

		base := "08-board5-home-launcher-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 8.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Home_Launcher && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 8/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 9. 09-board5-start-composer-dark
	// =========================================================================
	{
		ime.text_buffer_clear(&view.shell.composer)
		ime.composition_destroy(&view.shell.ime_comp)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_clickpm/-/~new/p_glass?app=pi.coding.app"}`)
		view.dirty = true

		base := "09-board5-start-composer-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 9.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Start_Project && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 9/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 10. 10-board6-settings-glass-dark (B10: Settings defaults to Model Providers)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_clickpm/settings"}`)
		view.shell.settings_section = .Providers
		view.shell.modal_open_time_s = 10.0
		view.dirty = true

		base := "10-board6-settings-glass-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 10.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Settings_Center && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 10/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 11. 11-board7-collab-debug-dark
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_two_cols(&view.shell.panes, 0.50)
		view.shell.panes.zoomed = false
		ui.panes_open_tab(&view.shell.panes, .Markdown, 0)
		ui.panes_open_tab(&view.shell.panes, .Session_Info, 1)
		view.shell.panes.active_group = 0
		view.dirty = true

		base := "11-board7-collab-debug-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 11.0)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms

		// 11a. Click Classic toggle pill in titlebar -> `{"type":"toggle"}`
		host_capture_clear_messages(hc)
		if cls := vr_find_box(view, "##tb_engine_classic"); cls != nil {
			cx := (cls.rect.x0 + cls.rect.x1) * 0.5
			cy := (cls.rect.y0 + cls.rect.y1) * 0.5
			_ = send_pointer(view, 1, 1, cx, cy, 11.10)
			_ = send_pointer(view, 2, 1, cx, cy, 11.12)
		}
		for m in hc.page_sends {
			if strings.contains(m, `"type":"toggle"`) do sr.toggle_emitted = true
		}

		// 11b. Click second pinned session row (`ses_blur`) in Rail -> `{"type":"navigate",...}`
		host_capture_clear_messages(hc)
		if row_blur := vr_find_box(view, "##sess_row_ses_blur_1"); row_blur != nil {
			rx := (row_blur.rect.x0 + row_blur.rect.x1) * 0.5
			ry := (row_blur.rect.y0 + row_blur.rect.y1) * 0.5
			_ = send_pointer(view, 1, 1, rx, ry, 11.20)
			_ = send_pointer(view, 2, 1, rx, ry, 11.22)
		}
		for m in hc.page_sends {
			if strings.contains(m, `"type":"navigate"`) do sr.navigate_emitted = true
		}

		// 11c. Switch back to Chat tab, commit IME text & press Enter -> `transcript.send`
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 11.30)
		pi.pi_odin_view_focus(view, true)
		host_capture_clear_messages(hc)
		commit_txt := "确认通过"
		pi.pi_odin_view_ime_commit(view, pi.Str{ptr = raw_data(commit_txt), len = c.size_t(len(commit_txt))})
		_ = send_key(view, .Enter, 0)
		for m in hc.transport_sends {
			if strings.contains(m, `"method":"transcript.send"`) do sr.transport_send_emitted = true
		}

		sr.assertions_passed = ok && sr.toggle_emitted && sr.navigate_emitted && sr.transport_send_emitted && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 11/28] %s (%dx%d, %.1fms, toggle=%v, nav=%v, send=%v, ok=%v)\n",
			lang_tag, sr.name, w, h, ms, sr.toggle_emitted, sr.navigate_emitted, sr.transport_send_emitted, sr.assertions_passed)
	}

	// =========================================================================
	// 12. 12-macos-hidpi-multipane-dark
	// =========================================================================
	{
		pi.pi_odin_view_resize(view, 1440, 900, 2.0)
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":329,"y":0,"w":1111,"h":52},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":2.0}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		_ = ui.shell_set_theme_by_id(&view.shell, "merino_dark")
		ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Terminals, 0.462, 0)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 12.02)
		feed_deploy_transcript(view)
		feed_terminals_list(view)
		view.dirty = true
		_ = send_pointer(view, 0, 0, 120, 148, 12.05)

		base := "12-macos-hidpi-multipane-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 12.10)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), MERINO_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		fallback_emitted := false
		for m in hc.page_sends {
			if strings.contains(m, `"type":"fallback"`) do fallback_emitted = true
		}
		sr.assertions_passed = ok && w == 2880 && h == 1800 && view.shell.theme.id == "merino_dark" &&
			!fallback_emitted && !sr.idle_frame_returned && sr.hit_drag_ok && sr.hit_control_ok && sr.a11y_node_count >= 5
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 12/28] %s (%dx%d, %.1fms, theme=%s, scale=%.1f, ok=%v)\n", lang_tag, sr.name, w, h, ms, view.shell.theme.id, sr.scale, sr.assertions_passed)
	}

	// Reset viewport back to 1440x900 1x Windows Dark for D11 additional coverage scenarios (13..20).
	pi.pi_odin_view_resize(view, 1440, 900, 1.0)
	send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
	send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
	send_page_msg(view, `{"type":"theme","resolved":"dark"}`)

	// =========================================================================
	// 13. 13-board6-settings-providers-dark (Settings non-Appearance fallback)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_clickpm/settings"}`)
		view.shell.settings_section = .Providers
		view.shell.modal_open_time_s = 13.0
		view.dirty = true

		base := "13-board6-settings-providers-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 13.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Settings_Center && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 13/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 14. 14-board6-settings-vault-dark (Settings Vault & Backup fallback)
	// =========================================================================
	{
		view.shell.settings_section = .Vault
		view.dirty = true

		base := "14-board6-settings-vault-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 14.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Settings_Center && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 14/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 15. 15-board6-account-shortcuts-dark (Account Modal — Keyboard shortcuts)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app&modal=pi.chrome.me"}`)
		view.shell.account_section = .Shortcuts
		view.shell.modal_open_time_s = 15.0
		view.dirty = true

		base := "15-board6-account-shortcuts-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 15.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Account_Modal && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 15/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 16. 16-board6-account-profile-dark (Account Modal — Profile Classic card)
	// =========================================================================
	{
		view.shell.account_section = .Profile
		view.dirty = true

		base := "16-board6-account-profile-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 16.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Account_Modal && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 16/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 17. 17-board6-plugins-dark (Plugins Page Classic fallback card)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		view.dirty = true

		base := "17-board6-plugins-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 17.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Plugins_Page && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 17/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 18. 18-board4-inbox-history-dark (Inbox History tab with Answered/Declined)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "inb_h1")
		view.dirty = true

		base := "18-board4-inbox-history-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 18.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox && view.shell.inbox_history_tab && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 18/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 19. 19-board1-coding-loading-dark (Coding session awaiting transcript snap)
	// =========================================================================
	{
		view.shell.inbox_history_tab = false
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		// Switch to a session whose transcript snapshot has NOT arrived yet -> Loading state (D1)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_cjk?app=pi.coding.app"}`)
		view.dirty = true

		base := "19-board1-coding-loading-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 19.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Coding_Session && proto.store_topic_status(&view.store, .Transcript_Entries) == .Loading && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 19/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 20. 20-board1-coding-offline-dark (Coding session while disconnected)
	// =========================================================================
	{
		pi.pi_odin_view_transport_closed(view, 1006)
		view.shell.toast_active = false
		view.dirty = true

		base := "20-board1-coding-offline-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 20.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Coding_Session && !view.store.connected && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 20/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 21. 21-board4-inbox-failed-retry-dark (S2-A E9: Inbox error banner + Retry keeping items)
	// =========================================================================
	{
		pi.pi_odin_view_transport_open(view)
		send_stream_frame(view, `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Pi Roam · ClickPM","userName":"Ann","rootWorkspace":"ws_clickpm"}`)
		inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List))
		defer delete(inb_sub)
		inb_err := strings.concatenate({`{"kind":"error","subId":"`, inb_sub, `","code":"unavailable","message":"Inbox refresh failed (timeout)"}`})
		defer delete(inb_err)
		send_stream_frame(view, inb_err)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		if len(view.store.inbox_waiting) > 0 {
			ui.shell_set_inbox_selected_id(&view.shell, view.store.inbox_waiting[0].id)
		}
		view.dirty = true

		base := "21-board4-inbox-failed-retry-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 21.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox &&
			proto.store_topic_status(&view.store, .Inbox_List) == .Failed &&
			len(view.store.inbox_waiting) > 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 21/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 22. 22-board1-coding-narrow-800dp-dark (S2-A E6: 800dp single-pane switched to right view)
	// =========================================================================
	{
		pi.pi_odin_view_resize(view, 800, 700, 1.0)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":654,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_two_cols(&view.shell.panes)
		view.shell.panes.zoomed = false
		ui.panes_open_tab(&view.shell.panes, .Changes, 1)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 22.10)
		feed_changes_uncommitted(view)
		view.dirty = true

		base := "22-board1-coding-narrow-800dp-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 22.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && w == 800 && h == 700 && view.shell.panes.active_group == 1 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 22/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 23. 23-board1-rail-sessions-failed-dark (S2-B H4: Rail sessions load-failed + Retry keeping rows)
	// =========================================================================
	{
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_two_cols(&view.shell.panes, 0.462)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0

		// Trigger sessions.list refresh failure on the active post-reconnect subscription while preserving rows.
		sess_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Sessions_List))
		defer delete(sess_sub)
		sess_err := strings.concatenate({`{"kind":"error","subId":"`, sess_sub, `","code":"unavailable","message":"Sessions refresh failed (timeout)"}`})
		defer delete(sess_err)
		send_stream_frame(view, sess_err)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 23.10)
		feed_changes_uncommitted(view)
		view.dirty = true

		base := "23-board1-rail-sessions-failed-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 23.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Coding_Session &&
			proto.store_topic_status(&view.store, .Sessions_List) == .Failed &&
			len(view.store.sessions) > 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 23/28] %s (%dx%d, %.1fms, rows=%d, ok=%v)\n", lang_tag, sr.name, w, h, ms, len(view.store.sessions), sr.assertions_passed)
	}

	// Restore sessions.list Ready state for S2-C K8 Coding pane scenarios (24..28)
	ui.shell_request_topic_retry(&view.shell, .Sessions_List)
	view.dirty = true
	_ = pi.pi_odin_view_frame(view, 23.50)
	send_sub_snap(view, .Sessions_List, `{"kind":"snap","subId":"$SUB","topic":"sessions.list","data":{"projects":[{"id":"p_glass","name":"pi-roam-odin"},{"id":"p_render","name":"glass-renderer"}],"rows":[{"id":"ses_deploy","title":"Deploy fix & multi-pane audit","projectId":"p_glass","pinned":true,"run":"busy","updatedAt":1766563200000,"mainConversation":"conv_deploy"},{"id":"ses_blur","title":"WebGPU 毛玻璃双通道模糊调优","projectId":"p_render","pinned":true,"run":"idle","unread":true,"updatedAt":1766563080000,"mainConversation":"conv_blur"}]}}`)
	feed_deploy_transcript(view)

	// =========================================================================
	// 24. 24-s2c-changes-branch-dark (K8: Changes Branch scope + folders + cut + truncated + multi-hunk)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_two_cols(&view.shell.panes, 0.462)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.shell_set_git_scope(&view.shell, &view.store, .Branch)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 24.05)
		feed_changes_branch(view)
		view.dirty = true

		base := "24-s2c-changes-branch-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 24.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		pe_vl, has_vl := view.shell.changes.patches["odin/src/ui/virtual_lines.odin"]
		sr.assertions_passed = ok && view.shell.git_scope == .Branch && len(view.store.git_changed_folders) == 1 && has_vl && pe_vl.cut && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 24/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 25. 25-s2c-changes-norepo-light (K8: Changes noRepository state in Light theme)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 25.05)
		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"branch":"","baseBranch":"","state":"noRepository","changedFiles":[]}}`)
		view.dirty = true

		base := "25-s2c-changes-norepo-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 25.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.git_status_state == .No_Repository && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 25/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 26. 26-s2c-files-dir-text-dark (K8: Files subdirectory + Parent folder + hidden count + text)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		view.shell.panes.groups[1].active_tab = .Files
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 26.02)
		// Establish root path first, then descend into `/work/pi-roam-odin/odin/src`
		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"/work/pi-roam-odin","entries":[{"name":"odin","path":"/work/pi-roam-odin/odin","kind":"dir","size":0}]}}`)
		ui.shell_set_files_browse_path(&view.shell, &view.store, "/work/pi-roam-odin/odin/src")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 26.06)
		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"/work/pi-roam-odin/odin/src","total":186,"entries":[{"name":"ui","path":"/work/pi-roam-odin/odin/src/ui","kind":"dir","size":0},{"name":"proto","path":"/work/pi-roam-odin/odin/src/proto","kind":"dir","size":0},{"name":"engine.odin","path":"/work/pi-roam-odin/odin/src/engine.odin","kind":"file","size":24120},{"name":"subscriptions.odin","path":"/work/pi-roam-odin/odin/src/subscriptions.odin","kind":"file","size":11840}]}}`)
		req := proto.build_call_files_read(&view.store, view.store.active_session_id, "/work/pi-roam-odin/odin/src/subscriptions.odin")
		defer delete(req)
		cid := ""
		if val, err := json.parse_string(req); err == .None {
			defer json.destroy_value(val)
			if obj, ok := val.(json.Object); ok {
				if cstr, cok := obj["callId"].(json.String); cok {
					cid = strings.clone(cstr, context.temp_allocator)
				}
			}
		}
		if len(cid) > 0 {
			res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/work/pi-roam-odin/odin/src/subscriptions.odin","language":"odin","binary":false,"size":620000,"truncated":true,"content":"package pi_odin\n\n// Unified declarative subscription manager (S2-A / S2-C)\nENABLED_TOPICS :: proto.Topic_Set{\n    .Sessions_List,\n    .Inbox_List,\n    .Transcript_Entries,\n    .Files_Tree,\n    .Git_Status,\n    .Git_Diff,\n    .Terminals_List,\n    .Preferences,\n}\n"}}`, "$CID", cid, 1, context.temp_allocator)
			send_stream_frame(view, res)
		}
		view.dirty = true

		base := "26-s2c-files-dir-text-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 26.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.files_total == 186 && view.store.open_file_truncated && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 26/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 27. 27-s2c-files-binary-light (K8: Files binary preview explanation in Light theme)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		req := proto.build_call_files_read(&view.store, view.store.active_session_id, "/work/pi-roam-odin/assets/app-icon.png")
		defer delete(req)
		cid := ""
		if val, err := json.parse_string(req); err == .None {
			defer json.destroy_value(val)
			if obj, ok := val.(json.Object); ok {
				if cstr, cok := obj["callId"].(json.String); cok {
					cid = strings.clone(cstr, context.temp_allocator)
				}
			}
		}
		if len(cid) > 0 {
			res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/work/pi-roam-odin/assets/app-icon.png","binary":true,"size":48200,"content":""}}`, "$CID", cid, 1, context.temp_allocator)
			send_stream_frame(view, res)
		}
		view.dirty = true

		base := "27-s2c-files-binary-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 27.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.open_file_binary && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 27/28] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 28. 28-s2c-terminals-list-light (K8: Terminals real list + Classic screen card in Light theme)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.shell.panes.groups[1].active_tab = .Terminals
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 28.05)
		feed_terminals_list(view)
		view.dirty = true

		base := "28-s2c-terminals-list-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 28.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && len(view.store.terminals) == 3 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 28/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 29. 29-s2d-home-live-dark (M7: Live Home Global Things + Model Providers, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 29.05)
		feed_home_and_settings_live(view)
		view.dirty = true

		base := "29-s2d-home-live-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 29.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.home_things) == 3 && len(view.store.settings_providers) == 3 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 29/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 30. 30-s2d-providers-settings-light (M7: Settings Model Providers live, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_clickpm/settings"}`)
		view.shell.settings_section = .Providers
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 30.05)
		feed_home_and_settings_live(view)
		view.dirty = true

		base := "30-s2d-providers-settings-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 30.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.settings_section == .Providers && len(view.store.settings_providers) == 3 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 30/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 31. 31-s2d-plugins-owner-dark (M7: Plugins Owner with Apply, Changed, Locked, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 31.05)
		feed_home_and_settings_live(view)
		view.dirty = true

		base := "31-s2d-plugins-owner-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 31.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.settings_has_plugins && len(view.store.settings_plugins) == 4 && view.store.settings_pending_apply == 1 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 31/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 32. 32-s2d-plugins-nonowner-light (M7: Plugins Non-Owner notice + Classic, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_sub_snap(view, .Settings_Overview, `{"kind":"snap","subId":"$SUB","topic":"settings.overview","data":{"things":[],"providers":[]}}`)
		view.dirty = true

		base := "32-s2d-plugins-nonowner-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 32.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && !view.store.settings_has_plugins && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 32/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 33. 33-s2d-account-preferences-dark (M7: Account Preferences Appearance + Language, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app&modal=pi.chrome.me"}`)
		view.shell.account_section = .Preferences
		if lang_pref == .Zh_Hans {
			send_sub_snap(view, .Preferences, `{"kind":"snap","subId":"$SUB","topic":"preferences","data":{"language":"zh-Hans"}}`)
		} else {
			send_sub_snap(view, .Preferences, `{"kind":"snap","subId":"$SUB","topic":"preferences","data":{"language":"en"}}`)
		}
		view.dirty = true

		base := "33-s2d-account-preferences-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 33.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Account_Modal && view.shell.account_section == .Preferences && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 33/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 34. 34-s2d-session-info-overview-light (M7: Session Info Overview tab, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_two_cols(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		ui.panes_open_tab(&view.shell.panes, .Session_Info, 1)
		view.shell.panes.active_group = 1
		view.shell.session_info_tab = .Overview
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 34.05)
		feed_deploy_transcript(view)
		feed_session_info_live(view)
		view.dirty = true

		base := "34-s2d-session-info-overview-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 34.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.session_info.overview.tokens_used == 64200 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 34/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 35. 35-s2d-session-info-trace-dark (M7: Session Info Trace tab, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		view.shell.session_info_tab = .Trace
		view.dirty = true

		base := "35-s2d-session-info-trace-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 35.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.session_info.trace) == 4 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 35/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 36. 36-s2d-session-info-prompt-light (M7: Session Info Prompt tab, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.shell.session_info_tab = .Prompt
		view.dirty = true

		base := "36-s2d-session-info-prompt-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 36.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && len(view.store.session_info.prompt) > 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 36/37] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 37. 37-s2d-session-info-tasks-dark (M7: Session Info Tasks tab, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		view.shell.session_info_tab = .Tasks
		view.dirty = true

		base := "37-s2d-session-info-tasks-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 37.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.session_info.tasks) == 2 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 37/39] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 38. 38-s3-inbox-history-expired-dark (S3-3 Q4: Inbox History Expired state, Dark)
	// =========================================================================
	{
		// T5: Recover Inbox_List from Scene 21's error via retry + a fresh `snap` frame instead of mutating store.topics.
		ui.shell_request_topic_retry(&view.shell, .Inbox_List)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 38.05)
		feed_inbox_list(view)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "inb_h3")
		view.dirty = true

		base := "38-s3-inbox-history-expired-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 38.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox && view.shell.inbox_history_tab &&
			proto.store_topic_status(&view.store, .Inbox_List) == .Ready && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 38/39] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 39. 39-s3-inbox-history-closed-light (S3-3 Q4: Inbox History Closed + closedWhy, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "inb_h4")
		view.dirty = true

		base := "39-s3-inbox-history-closed-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 39.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.route_kind == .Inbox && view.shell.inbox_history_tab && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 39/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// S4-A Visual Review Scenarios (40..48: Composer footer, Model/Thinking dropdowns,
	// 4 Palette subpages, Compacting bar, Run failed card — Dark + Light + Windows shell)
	// =========================================================================

	// =========================================================================
	// 40. 40-s4a-composer-footer-compacting-dark (A2 normal footer + A6 compacting bar, Dark)
	// =========================================================================
	{
		view.shell.inbox_history_tab = false
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 40.02)
		feed_deploy_transcript(view)
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_anth","model":"claude-sonnet-4-6","thinking":"high"},"canSet":true,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-opus-4-6","name":"Claude Opus 4.6","reasoning":true,"contextWindow":1000000},{"model":"claude-sonnet-4-6","name":"Claude Sonnet 4.6","reasoning":true,"contextWindow":200000},{"model":"claude-haiku-4-5","name":"Claude Haiku 4.5","reasoning":false,"contextWindow":200000}]}]}}`)
		// Trigger active compaction state on ses_deploy (A6)
		view.shell.compact_calls[strings.clone("vr_cmp_1")] = strings.clone("ses_deploy")
		view.dirty = true

		base := "40-s4a-composer-footer-compacting-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 40.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ui.shell_is_compacting(&view.shell, "ses_deploy") && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if ck, cv := delete_key(&view.shell.compact_calls, "vr_cmp_1"); len(ck) > 0 {
			delete(ck)
			delete(cv)
		}
		fmt.printf("[%s 40/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 41. 41-s4a-composer-readonly-run-failed-light (A2 canSet:false + A7 runError card, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_anth","model":"claude-sonnet-4-6","thinking":"medium"},"canSet":false,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-sonnet-4-6","name":"Claude Sonnet 4.6","reasoning":true,"contextWindow":200000}]}]}}`)
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"failed","runError":{"reason":"rate_limit","detail":"Provider rate limit exceeded — retry in 30s"},"entries":[{"id":"m1","role":"user","text":"Run the full visual regression suite and summarize failures.","createdAt":1766536320000}]}}`)
		view.dirty = true

		base := "41-s4a-composer-readonly-run-failed-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 41.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.transcript_run == .Failed && view.store.transcript_has_run_error && !view.store.models_can_set && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 41/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 42. 42-s4a-composer-nomodel-dark (A2 current == null -> "No model selected", Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		feed_deploy_transcript(view)
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":null,"canSet":true,"providers":[]}}`)
		view.dirty = true

		base := "42-s4a-composer-nomodel-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 42.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.store.models_has_current && view.store.models_can_set && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 42/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 43. 43-s4a-dropdown-models-scrolled-dark (A3: 2 providers, >320dp scrolled to current, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_oai","model":"gpt-5.4-codex","thinking":"high"},"canSet":true,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-opus-4-6","name":"Claude Opus 4.6","reasoning":true,"contextWindow":1000000},{"model":"claude-sonnet-4-6","name":"Claude Sonnet 4.6","reasoning":true,"contextWindow":200000},{"model":"claude-haiku-4-5","name":"Claude Haiku 4.5","reasoning":false,"contextWindow":200000},{"model":"claude-3-7-sonnet","name":"Claude 3.7 Sonnet","reasoning":true,"contextWindow":200000},{"model":"claude-3-5-sonnet","name":"Claude 3.5 Sonnet","reasoning":false,"contextWindow":200000},{"model":"claude-3-5-haiku","name":"Claude 3.5 Haiku","reasoning":false,"contextWindow":200000},{"model":"claude-3-opus","name":"Claude 3 Opus","reasoning":false,"contextWindow":200000},{"model":"claude-3-sonnet","name":"Claude 3 Sonnet","reasoning":false,"contextWindow":200000}]},{"provider":"prov_oai","name":"OpenAI","providerName":"OpenAI","models":[{"model":"gpt-5.4","name":"GPT-5.4","reasoning":true,"contextWindow":272000},{"model":"gpt-5.4-mini","name":"GPT-5.4 Mini","reasoning":true,"contextWindow":272000},{"model":"gpt-5.3","name":"GPT-5.3","reasoning":true,"contextWindow":200000},{"model":"gpt-5.2","name":"GPT-5.2","reasoning":true,"contextWindow":200000},{"model":"o3-pro","name":"o3 Pro","reasoning":true,"contextWindow":200000},{"model":"o4-mini","name":"o4-mini","reasoning":true,"contextWindow":200000},{"model":"gpt-5.4-codex","name":"GPT-5.4 Codex","reasoning":true,"contextWindow":272000},{"model":"gpt-4o","name":"GPT-4o","reasoning":false,"contextWindow":128000}]}]}}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 43.05)
		anchor := ui.Rect{468, 860, 588, 884}
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched == view.shell.ui.frame_index && b.role == .Button && strings.contains(b.aria.label, "GPT-5.4 Codex") {
				anchor = b.rect
				break
			}
		}
		ui.dropdown_open(&view.shell.dropdown, .Model, anchor, 1440, 900, 43.08, "", &view.store, &view.shell.i18n, view.shell.send_mode, "ses_deploy")
		view.dirty = true

		base := "43-s4a-dropdown-models-scrolled-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 43.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.dropdown.open && view.shell.dropdown.last_scroll_y > 50.0 && ui.rect_h(view.shell.dropdown.rect) <= ui.DROPDOWN_MAX_H_DP + 0.5 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		ui.dropdown_close(&view.shell.dropdown)
		fmt.printf("[%s 43/48] %s (%dx%d, %.1fms, scrollY=%.1f, ok=%v)\n", lang_tag, sr.name, w, h, ms, view.shell.dropdown.last_scroll_y, sr.assertions_passed)
	}

	// =========================================================================
	// 44. 44-s4a-dropdown-thinking-light (A3: Thinking level dropdown, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 44.05)
		anchor := ui.Rect{596, 860, 676, 884}
		t_lbl := ui.thinking_level_label(&view.shell.i18n, "high")
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched == view.shell.ui.frame_index && b.role == .Button && strings.contains(b.aria.label, t_lbl) {
				anchor = b.rect
				break
			}
		}
		ui.dropdown_open(&view.shell.dropdown, .Thinking_Level, anchor, 1440, 900, 44.08, "", &view.store, &view.shell.i18n, view.shell.send_mode, "ses_deploy")
		view.dirty = true

		base := "44-s4a-dropdown-thinking-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 44.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.dropdown.open && len(view.shell.dropdown.options) == 7 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		ui.dropdown_close(&view.shell.dropdown)
		fmt.printf("[%s 44/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 45. 45-s4a-palette-change-model-dark (A5: Palette Change Model subpage, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.palette_open(&view.shell.palette, 45.05, view.shell.theme.id, &view.store, &view.shell.catalog, &view.shell.i18n, .Change_Model, "ses_deploy")
		view.dirty = true

		base := "45-s4a-palette-change-model-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 45.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && len(view.shell.palette.entries) == 16 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		_ = ui.palette_close(&view.shell.palette)
		fmt.printf("[%s 45/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 46. 46-s4a-palette-thinking-level-light (A5: Palette Thinking Level subpage, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		ui.palette_open(&view.shell.palette, 46.05, view.shell.theme.id, &view.store, &view.shell.catalog, &view.shell.i18n, .Thinking_Level, "ses_deploy")
		view.dirty = true

		base := "46-s4a-palette-thinking-level-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 46.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.palette.open && len(view.shell.palette.entries) == 7 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		_ = ui.palette_close(&view.shell.palette)
		fmt.printf("[%s 46/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 47. 47-s4a-palette-compact-dark (A5: Palette Compact Context parameter subpage, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.palette_open(&view.shell.palette, 47.05, view.shell.theme.id, &view.store, &view.shell.catalog, &view.shell.i18n, .Compact_Context, "ses_deploy")
		send_text(view, lang_pref == .Zh_Hans ? "保留协议字段与测试结论" : "Keep protocol fields and test results")
		view.dirty = true

		base := "47-s4a-palette-compact-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 47.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.palette.open && len(view.shell.palette.entries) == 1 && !view.shell.palette.entries[0].disabled && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		_ = ui.palette_close(&view.shell.palette)
		fmt.printf("[%s 47/48] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 48. 48-s4a-palette-rename-light (A5: Palette Rename Session subpage, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		ui.palette_open_rename(&view.shell.palette, 48.05, view.shell.theme.id, "ses_deploy", &view.store, &view.shell.catalog, &view.shell.i18n)
		send_text(view, lang_pref == .Zh_Hans ? " · 已复核" : " (verified)")
		view.dirty = true

		base := "48-s4a-palette-rename-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 48.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.palette.open && len(view.shell.palette.entries) == 1 && !view.shell.palette.entries[0].disabled && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		_ = ui.palette_close(&view.shell.palette)
		fmt.printf("[%s 48/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// S4-B Visual Review Scenarios (49..59: Inbox radio unselected/selected,
	// free-text, >4000 too long, submitting, submit failed, elevation, read-only,
	// 5 states history, Chat inline waiting+settled dark, Windows Light spot-check)
	// =========================================================================

	s4b_inbox_json := lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":4,"waiting":[{"id":"req_s4b_radio","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"迁移是否保留 7 天兼容索引？","question":"迁移是否保留 7 天兼容索引？","why":"部署流水线暂停在第 3/5 步，修改生产表前需要确认。","asker":"发布流水线的 Agent","choices":["保留 7 天兼容层","立即删除旧索引"],"canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"m1"},"createdAt":1766536320000},{"id":"req_s4b_free","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"本次发布的变更说明是什么？","question":"本次发布的变更说明是什么？","why":"将写入本次发布记录与通知。","asker":"发布流水线的 Agent","canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_subagent","entryId":"m1"},"createdAt":1766536380000},{"id":"req_s4b_elev","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.elevation","title":"申请发布环境的管理员权限","why":"需要更新运行器配置与发布密钥。","asker":"发布流水线的 Agent","canAnswer":true,"createdAt":1766536440000},{"id":"req_s4b_ro","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"确认只读观察者看到的请求样式","question":"确认只读观察者看到的请求样式","why":"当前账号没有答复权限，仅显示内容。","asker":"发布流水线的 Agent","choices":["选项 A","选项 B"],"canAnswer":false,"createdAt":1766536500000}],"history":[{"id":"h_s4b_ans","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"是否运行完整回归测试？","outcome":"resolved","by":"Ann","answer":"全部运行","why":"需要确认测试范围。","asker":"发布流水线的 Agent","anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"m1"},"resolvedAt":1766536100000},{"id":"h_s4b_app","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.elevation","title":"临时授予构建节点管理员权限","outcome":"resolved","by":"Ann","why":"更新构建缓存策略。","asker":"发布流水线的 Agent","resolvedAt":1766536000000},{"id":"h_s4b_dec","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.elevation","title":"修改生产数据库参数","outcome":"declined","by":"Vic","resolvedAt":1766535900000},{"id":"h_s4b_exp","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"是否跳过预热阶段？","outcome":"expired","resolvedAt":1766535800000},{"id":"h_s4b_cls","sessionId":"ses_deploy","sessionTitle":"发布流水线","kind":"pi.things.question","title":"是否继续等待构建？","outcome":"closed","closedWhy":"withdrawn","resolvedAt":1766535700000}]}}` : `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":4,"waiting":[{"id":"req_s4b_radio","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"Keep a 7-day compatibility shim for legacy indices?","question":"Keep a 7-day compatibility shim for legacy indices?","why":"Deploy pipeline is paused at step 3/5 waiting for confirmation before altering production tables.","asker":"Deploy pipeline's agent","choices":["Keep 7-day compatibility shim","Drop legacy indices immediately"],"canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"m1"},"createdAt":1766536320000},{"id":"req_s4b_free","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"What should the release note say?","question":"What should the release note say?","why":"Included in the rollout summary sent to the team.","asker":"Deploy pipeline's agent","canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_subagent","entryId":"m1"},"createdAt":1766536380000},{"id":"req_s4b_elev","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.elevation","title":"Request temporary Admin access for build runner","why":"Needs workspace admin access to rotate runner tokens.","asker":"Deploy pipeline's agent","canAnswer":true,"createdAt":1766536440000},{"id":"req_s4b_ro","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"Confirm viewer read-only request presentation","question":"Confirm viewer read-only request presentation","why":"Current account does not have permission to answer this request.","asker":"Deploy pipeline's agent","choices":["Option A","Option B"],"canAnswer":false,"createdAt":1766536500000}],"history":[{"id":"h_s4b_ans","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"Run full regression suite?","outcome":"resolved","by":"Ann","answer":"Yes, run all checks","why":"Confirming test scope before deploy.","asker":"Deploy pipeline's agent","anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"m1"},"resolvedAt":1766536100000},{"id":"h_s4b_app","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.elevation","title":"Temporary Admin on build host","outcome":"resolved","by":"Ann","why":"Update build cache policy.","asker":"Deploy pipeline's agent","resolvedAt":1766536000000},{"id":"h_s4b_dec","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.elevation","title":"Modify production database parameters","outcome":"declined","by":"Vic","resolvedAt":1766535900000},{"id":"h_s4b_exp","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"Skip warmup stage?","outcome":"expired","resolvedAt":1766535800000},{"id":"h_s4b_cls","sessionId":"ses_deploy","sessionTitle":"Deploy pipeline","kind":"pi.things.question","title":"Continue waiting for build?","outcome":"closed","closedWhy":"withdrawn","resolvedAt":1766535700000}]}}`

	// =========================================================================
	// 49. 49-s4b-inbox-radio-unselected-dark (B2: choices unselected, Submit disabled, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		send_sub_snap(view, .Inbox_List, s4b_inbox_json)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		view.dirty = true

		base := "49-s4b-inbox-radio-unselected-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 49.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.store.route_kind == .Inbox && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 49/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 50. 50-s4b-inbox-radio-selected-light (B2: choice selected, Submit enabled, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		dr := ui.shell_get_or_create_request_draft(&view.shell, "req_s4b_radio")
		ui.request_draft_set_choice(dr, lang_pref == .Zh_Hans ? "保留 7 天兼容层" : "Keep 7-day compatibility shim")
		view.dirty = true

		base := "50-s4b-inbox-radio-selected-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 50.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && len(dr.selected_choice) > 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 50/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 51. 51-s4b-inbox-freetext-dark (B2/B4: free-text answer input focused with caret, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_free")
		df := ui.shell_get_or_create_request_draft(&view.shell, "req_s4b_free")
		ime.text_buffer_clear(&df.text)
		ime.text_buffer_insert(&df.text, lang_pref == .Zh_Hans ? "修复索引迁移并保留 7 天回滚方案" : "Ship index migration with 7-day rollback window")
		ui.shell_focus_inbox_answer(&view.shell, "req_s4b_free")
		view.dirty = true

		base := "51-s4b-inbox-freetext-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 51.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.focused_answer_request_id == "req_s4b_free" && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 51/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 52. 52-s4b-inbox-freetext-toolong-dark (B2: >4000 UTF-16 code units inline error, Dark)
	// =========================================================================
	{
		df := ui.shell_get_or_create_request_draft(&view.shell, "req_s4b_free")
		ime.text_buffer_clear(&df.text)
		lb: strings.Builder
		strings.builder_init(&lb, context.temp_allocator)
		for _ in 0 ..< 4005 {
			strings.write_byte(&lb, 'x')
		}
		ime.text_buffer_insert(&df.text, strings.to_string(lb))
		view.dirty = true

		base := "52-s4b-inbox-freetext-toolong-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 52.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 52/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 53. 53-s4b-inbox-submitting-dark (B3: submitting lock state, Dark)
	// =========================================================================
	{
		ui.shell_blur_inbox_answer(&view.shell)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		dr := ui.shell_get_or_create_request_draft(&view.shell, "req_s4b_radio")
		dr.submit_state = .Sending
		view.dirty = true

		base := "53-s4b-inbox-submitting-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 53.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && dr.submit_state == .Sending && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		dr.submit_state = .Idle
		fmt.printf("[%s 53/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 54. 54-s4b-inbox-submit-failed-light (B3: submit failed inline backend error, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_free")
		df := ui.shell_get_or_create_request_draft(&view.shell, "req_s4b_free")
		ime.text_buffer_clear(&df.text)
		ime.text_buffer_insert(&df.text, lang_pref == .Zh_Hans ? "保留 7 天回滚方案" : "Keep 7-day rollback plan")
		df.submit_state = .Idle
		ui.request_draft_set_error(df, "Choose one of the offered answers or retry: request state changed.")
		view.dirty = true

		base := "54-s4b-inbox-submit-failed-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 54.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && len(df.error_msg) > 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		ui.request_draft_set_error(df, "")
		fmt.printf("[%s 54/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 55. 55-s4b-inbox-other-kind-elevation-dark (B2: non-question elevation -> Decline + Classic, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_elev")
		view.dirty = true

		base := "55-s4b-inbox-other-kind-elevation-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 55.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 55/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 56. 56-s4b-inbox-readonly-dark (B2: canAnswer=false content only, no action buttons, Dark)
	// =========================================================================
	{
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_ro")
		view.dirty = true

		base := "56-s4b-inbox-readonly-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 56.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 56/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 57. 57-s4b-inbox-five-states-history-light (B5: History all settled states + Open in session, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "h_s4b_ans")
		view.dirty = true

		base := "57-s4b-inbox-five-states-history-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 57.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.inbox_history_tab && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		view.shell.inbox_history_tab = false
		fmt.printf("[%s 57/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 58. 58-s4b-chat-inline-requests-dark (B6: Chat inline waiting + settled + subagent bottom, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 58.02)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"开始执行数据库索引迁移前的检查。","createdAt":1766536200000},{"id":"m2","role":"assistant","text":"已确认需要迁移的索引列表，等待答复后继续。","createdAt":1766536300000}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"Run the pre-migration checks for the legacy session indices.","createdAt":1766536200000},{"id":"m2","role":"assistant","text":"Pre-migration checks finished; awaiting your confirmation to proceed.","createdAt":1766536300000}]}}`)
		view.dirty = true

		base := "58-s4b-chat-inline-requests-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 58.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 58/59] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 59. 59-s4b-win-chat-inline-requests-light (B6/B8: Windows shell + Light theme spot-check)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.dirty = true

		base := "59-s4b-win-chat-inline-requests-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 59.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.host_ctx.platform == .Windows && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 59/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 60. 60-s4c-queued-own-and-others-dark (C2: Own steer/follow-up + others' with/without author, Dark)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1440,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		ime.text_buffer_clear(&view.shell.composer)
		send_sub_snap(view, .Inbox_List, `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":0,"waiting":[],"history":[]}}`)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"检查并发迁移与回滚路径，并跑一遍回归测试。","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"正在检查迁移脚本并运行回归测试…","createdAt":1766536260000}],"queue":[{"item":101,"mode":"steer","text":"同时核对 Windows 端的快捷键对照表。","author":"Alice","mine":true},{"item":102,"mode":"follow-up","text":"修完后再跑一遍完整的画板截图检查。","author":"Alice","mine":true},{"item":103,"mode":"steer","text":"顺便看看浅色主题下气泡边框的对比度。","author":"Pat","mine":false},{"item":104,"mode":"follow-up","text":"测试全部通过后直接汇总结果即可。","mine":false}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"Audit the concurrent migration rollback path and run the regression suite.","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"Inspecting migration scripts and running the regression suite…","createdAt":1766536260000}],"queue":[{"item":101,"mode":"steer","text":"Also check the Windows shortcut table while you are there.","author":"Alice","mine":true},{"item":102,"mode":"follow-up","text":"Run the full visual review pass once the fix lands.","author":"Alice","mine":true},{"item":103,"mode":"steer","text":"Check the hairline border contrast in light theme too.","author":"Pat","mine":false},{"item":104,"mode":"follow-up","text":"Summarize the verification results once everything is green.","mine":false}]}}`)
		view.dirty = true

		base := "60-s4c-queued-own-and-others-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 60.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.transcript_queue) == 4 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 60/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 61. 61-s4c-queued-withdrawing-dark (C3: First item mid-withdrawal disabled, second still enabled, Dark)
	// =========================================================================
	{
		_ = ui.shell_withdraw_queued_message(&view.shell, &view.store, "ses_deploy", 101, view.store.transcript_queue[0].text)
		view.dirty = true

		base := "61-s4c-queued-withdrawing-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 61.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ui.shell_is_queued_item_withdrawing(&view.shell, "ses_deploy", 101) && !ui.shell_is_queued_item_withdrawing(&view.shell, "ses_deploy", 102) && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		// Clear in-flight withdraw via error/result cleanup (simulate set_queue removal after result)
		cid := strings.clone(proto.last_pending_call_id(&view.store), context.temp_allocator)
		res_b: strings.Builder
		strings.builder_init(&res_b, context.temp_allocator)
		strings.write_string(&res_b, `{"kind":"error","callId":"`)
		strings.write_string(&res_b, cid)
		strings.write_string(&res_b, `","code":"aborted","message":""}`)
		send_stream_frame(view, strings.to_string(res_b))
		view.shell.toast_active = false
		fmt.printf("[%s 61/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 62. 62-s4c-queued-long-multiline-dark (C2: Long 84%-wrapped multiline + empty-text Cancel-only, Dark)
	// =========================================================================
	{
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"检查并发迁移与回滚路径。","createdAt":1766536200000}],"queue":[{"item":201,"mode":"follow-up","text":"这是一条较长的多行排队消息，用来验证气泡在最大 84% 宽度处的自动折行与显式换行保留：\n1. 第一项：核对撤回后的草稿顺序（在失败发送之前，不覆盖已有输入）。\n2. 第二项：核对断线重连后三种未确认撤回分支的处理是否准确无误。","author":"Alice","mine":true},{"item":202,"mode":"follow-up","text":"","author":"Alice","mine":true}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"Audit the concurrent migration rollback path.","createdAt":1766536200000}],"queue":[{"item":201,"mode":"follow-up","text":"This is a longer multi-line queued message verifying 84% max-width wrapping and preserved explicit line breaks:\n1. First: verify withdrawn drafts prepend before failed sends without overwriting user input.\n2. Second: verify all three post-disconnect reconciliation cases settle cleanly on reconnect.","author":"Alice","mine":true},{"item":202,"mode":"follow-up","text":"","author":"Alice","mine":true}]}}`)
		view.dirty = true

		base := "62-s4c-queued-long-multiline-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 62.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.transcript_queue) == 2 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 62/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 63. 63-s4c-queued-with-request-card-dark (C2 + W8: Inline RequestCard + queued bubble at tail, Dark)
	// =========================================================================
	{
		send_sub_snap(view, .Inbox_List, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_s4c_inline","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"pi.things.question","title":"迁移前是否先清理旧索引？","question":"迁移前是否先清理旧索引？","why":"生产库上有 3 张历史表仍带旧命名索引。","asker":"迁移助手","choices":["先保留旧索引，验证后再删","迁移前立即清理"],"canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"q1"},"createdAt":1766536300000}],"history":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_s4c_inline","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"pi.things.question","title":"Drop legacy indices before migrating?","question":"Drop legacy indices before migrating?","why":"Three production tables still carry the old index naming convention.","asker":"Migration helper","choices":["Keep legacy indices until verified","Drop before migrating"],"canAnswer":true,"anchor":{"session":"ses_deploy","conversation":"conv_deploy","entryId":"q1"},"createdAt":1766536300000}],"history":[]}}`)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"开始执行数据库索引迁移前的检查。","createdAt":1766536200000}],"queue":[{"item":301,"mode":"steer","text":"回答完上面的提问后，请直接把检查报告写进 notes。","author":"Alice","mine":true}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"Run the pre-migration checks for the legacy session indices.","createdAt":1766536200000}],"queue":[{"item":301,"mode":"steer","text":"After I answer the question above, write the audit summary to notes.","author":"Alice","mine":true}]}}`)
		view.dirty = true

		base := "63-s4c-queued-with-request-card-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 63.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && len(view.store.inbox_waiting) == 1 && len(view.store.transcript_queue) == 1 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 63/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 64. 64-s4c-queued-putback-composer-light (C3: Put-back into existing Composer draft, Light)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_sub_snap(view, .Inbox_List, `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":0,"waiting":[],"history":[]}}`)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"检查并发迁移与回滚路径。","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"正在核对回滚步骤…","createdAt":1766536260000}],"queue":[{"item":401,"mode":"follow-up","text":"等测试全绿后再通知发布团队。","author":"Pat","mine":false}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"Audit the concurrent migration rollback path.","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"Reviewing rollback steps…","createdAt":1766536260000}],"queue":[{"item":401,"mode":"follow-up","text":"Ping the release channel once all checks pass.","author":"Pat","mine":false}]}}`)
		ime.text_buffer_clear(&view.shell.composer)
		ime.text_buffer_insert(&view.shell.composer, lang_pref == .Zh_Hans ? "补充：顺便验证一下离线重连。" : "Note: also verify offline reconnect.")
		ui.shell_record_taken_back_draft(&view.shell, &view.store, "ses_deploy", lang_pref == .Zh_Hans ? "同时核对 Windows 端的快捷键对照表。" : "Also check the Windows shortcut table.", focus_composer = true)
		view.dirty = true

		base := "64-s4c-queued-putback-composer-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 64.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.composer_focused && strings.contains(ime.text_buffer_string(&view.shell.composer), "\n") && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		ime.text_buffer_clear(&view.shell.composer)
		fmt.printf("[%s 64/65] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 65. 65-s4c-win-queued-light (C2/C7: Windows shell + Light theme queued bubbles & inline card)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"检查并发迁移与回滚路径。","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"正在检查回滚步骤…","createdAt":1766536260000}],"queue":[{"item":501,"mode":"steer","text":"把 Windows 外壳的浅色主题对比度也确认一下。","author":"Alice","mine":true},{"item":502,"mode":"follow-up","text":"收到，马上补充验证。","author":"Pat","mine":false}]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"q1","role":"user","text":"Audit the concurrent migration rollback path.","createdAt":1766536200000},{"id":"q2","role":"assistant","text":"Reviewing rollback steps…","createdAt":1766536260000}],"queue":[{"item":501,"mode":"steer","text":"Verify Windows shell light theme contrast too.","author":"Alice","mine":true},{"item":502,"mode":"follow-up","text":"Will check right after this pass.","author":"Pat","mine":false}]}}`)
		view.dirty = true

		base := "65-s4c-win-queued-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 65.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.host_ctx.platform == .Windows && len(view.store.transcript_queue) == 2 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 65/68] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 66. 66-s5b-markdown-rich-dark (B7: Dark, headings, nested lists, blockquote, inline styles, HR)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1440,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		ime.text_buffer_clear(&view.shell.composer)
		send_sub_snap(view, .Inbox_List, `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":0,"waiting":[],"history":[]}}`)
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md66_u","role":"user","text":"总结一下这次 Markdown 排版引擎的核心改动。","createdAt":1766536200000},{"id":"md66_a","role":"assistant","text":"# 排版引擎摘要\n\n本次更新覆盖了 **加粗**、*斜体*、***加粗斜体***、~~删除线~~ 与行内代码 ` + "`md_entry_cache_sync`" + `，同时支持中文标点旁的 **重要。**然后 以及 ` + "`snake_case_name`" + `。\n\n## 结构与嵌套\n\n1. 顶层有序项，折行后与正文左缘保持对齐，避免挂在编号下方。\n2. 嵌套无序列表：\n   - 二级条目支持 *中文合成斜体* 与 **加粗强调**。\n   - 三级嵌套：\n     - 超过 32 层时退回纯文本，不丢字也不溢出栈。\n\n---\n\n### 引用说明\n\n> 静止帧的解析与折行次数为 0，静止后不再请求帧。\n> > 二级引用：宽窄切换与 DPI 变化都在同一帧算准高度。","createdAt":1766536260000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md66_u","role":"user","text":"Summarize the core changes in the native Markdown layout engine.","createdAt":1766536200000},{"id":"md66_a","role":"assistant","text":"# Layout Engine Summary\n\nThis update renders **bold**, *italic*, ***bold italic***, ~~strikethrough~~, and inline code ` + "`md_entry_cache_sync`" + `, while preserving ` + "`snake_case_name`" + ` and CJK-adjacent **重要。**然后 emphasis.\n\n## Structure & Nesting\n\n1. Ordered items align wrapped continuation lines cleanly under the text start rather than hanging beneath the number.\n2. Nested unordered lists:\n   - Second-level items support *synthetic italic* and **strong emphasis**.\n   - Third-level nesting:\n     - Nesting past 32 levels degrades safely to literal text without dropping characters.\n\n---\n\n### Design Note\n\n> Idle frames perform zero parses and zero wraps and request zero frames.\n> > Nested quote: width and DPI changes compute exact height in the very same frame.","createdAt":1766536260000}],"queue":[]}}`)
		view.dirty = true

		base := "66-s5b-markdown-rich-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 66.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 66/68] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 67. 67-s5b-markdown-code-links-tasks-light (B7: Light, narrow split pane, code block, long links, task list)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.50)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Files
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md67_u","role":"user","text":"给出代码块、长链接与任务清单的窄窗格检查样例。","createdAt":1766536300000},{"id":"md67_a","role":"assistant","text":"## 验收清单\n\n- [x] 代码块复制原文（不含围栏），支持 4 空格制表符\n- [x] 只允许 [官方文档与安全链接说明（长链接在窄分屏窗格中自动折行，每一段都可点击且联动悬停下划线）](https://example.com/docs/markdown/safety/long-wrapped-link-check) 与 <mailto:team@example.com>\n- [ ] 表格渲染留待 S5-C 完成\n\n直接网址 https://example.com/path。后面文字不进链接，危险地址 [忽略](javascript:alert(1)) 只显示文字。\n\n` + "```odin\\nmd_safe_href :: proc(href: string) -> (safe: string, ok: bool) {\\n\\t// Long line verifying wrapping inside a narrow split pane without horizontal overflow\\n\\treturn normalize_scheme_and_percent_encode(href)\\n}\\n```" + `","createdAt":1766536360000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md67_u","role":"user","text":"Show a narrow split-pane sample with code blocks, long links, and task lists.","createdAt":1766536300000},{"id":"md67_a","role":"assistant","text":"## Verification Checklist\n\n- [x] Code block copies raw source without fences and expands tabs to 4 spaces\n- [x] Allow only [documentation and safe external link specification wrapping cleanly across multiple lines inside a narrow split pane](https://example.com/docs/markdown/safety/long-wrapped-link-check) and <mailto:team@example.com>\n- [ ] Tables remain scheduled for S5-C\n\nBare URL https://example.com/path stops cleanly; unsafe [ignored](javascript:alert(1)) renders as plain text.\n\n` + "```odin\\nmd_safe_href :: proc(href: string) -> (safe: string, ok: bool) {\\n\\t// Long line verifying wrapping inside a narrow split pane without horizontal overflow\\n\\treturn normalize_scheme_and_percent_encode(href)\\n}\\n```" + `","createdAt":1766536360000}],"queue":[]}}`)
		view.dirty = true

		base := "67-s5b-markdown-code-links-tasks-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 67.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 67/68] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 68. 68-s5b-markdown-streaming-unclosed-code-dark (B7: Dark, run=busy, unclosed fenced code block at tail)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"md68_u","role":"user","text":"写一个带缓存检查的流式解析示例。","createdAt":1766536400000},{"id":"md68_a","role":"assistant","text":"正在生成流式修复示例，**前面的段落已经稳定**：\n\n- 没闭合的围栏持续按代码块显示\n- 正在输入的结束围栏先隐藏，避免闪烁\n\n` + "```odin\\nstream_update :: proc(cache: ^Md_Entry_Cache, delta: string) {\\n\\trepaired := md_repair_open_end(delta)\\n\\t// 仍在输出下一行…\\n``" + `","createdAt":1766536460000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"md68_u","role":"user","text":"Write a streaming repair example with cache verification.","createdAt":1766536400000},{"id":"md68_a","role":"assistant","text":"Generating the streaming repair example; **earlier blocks are already settled**:\n\n- Unclosed fenced code renders continuously as a code block\n- A half-typed closing fence is held back so raw backticks never flash\n\n` + "```odin\\nstream_update :: proc(cache: ^Md_Entry_Cache, delta: string) {\\n\\trepaired := md_repair_open_end(delta)\\n\\t// still streaming next line…\\n``" + `","createdAt":1766536460000}],"queue":[]}}`)
		view.dirty = true

		base := "68-s5b-markdown-streaming-unclosed-code-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 68.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.transcript_run == .Busy && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 68/71] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 69. 69-s5c-scroll-to-bottom-list-code-dark (C11: Dark, scrolled away from bottom showing Scroll-to-Bottom button + list with nested code block)
	// =========================================================================
	{
		ui.shell_reset_transcript_scroll(&view.shell)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md69_u1","role":"user","text":"给出列表嵌套代码块的分步迁移指南，并说明贴底滚动的锚点规则。","createdAt":1766536500000},{"id":"md69_a1","role":"assistant","text":"## 分步迁移指南\n\n1. **准备增量缓存前缀**\n\n   列表与引用在后面又出现两个顶层块前不提前定稿，避免把缩进代码块拆成独立顶层块：\n\n   ` + "```odin\\n   md_entry_cache_sync :: proc(ec: ^Md_Entry_Cache, src: string) {\\n       // Keep open containers unsettled until two blocks follow\\n       ensure_prefix_equivalence(ec, src)\\n   }\\n   ```" + `\n\n2. **检查嵌套子项与缩进代码**\n   - 有序列表项里的围栏代码块对齐正文左缘。\n   - 列表结束后回归正常段距：\n\n     ` + "```sh\\n     odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1\\n     ```" + `\n\n3. **验证贴底与锚点**\n   - 读者向上滚轮或拖动滚动条 1 px 即离开底部，并固定第一条可见消息。\n   - 滚回距底部 4 dp 内自动恢复跟随。","createdAt":1766536560000},{"id":"md69_u2","role":"user","text":"那如果上方有工具输出或思考过程突然收起，视口里的消息会缺内容吗？","createdAt":1766536600000},{"id":"md69_a2","role":"assistant","text":"不会。布局阶段完成后，如果视口中存在尚未展开的占位条目，会在**同一帧**补齐真实控件与排版内容，不会画出一帧空白占位。\n\n### 验证清单\n\n1. 收起上方的长工具输出。\n2. 停留在读者锚点时，第一条可见消息保持在同一屏幕纵坐标。\n3. 点击底部的向下箭头按钮，300 ms 内减速滑到底部；静止后不再请求帧。","createdAt":1766536660000},{"id":"md69_u3","role":"user","text":"好的，我们把这条最新回复推到最底部来测试向上滚动后的按钮位置。","createdAt":1766536700000},{"id":"md69_a3","role":"assistant","text":"最新一条回复已追加在对话底部。\n\n> 当用户向上滚动离开底部后，消息区底部居中会出现 28 dp 圆形「滚动到底部」按钮，距消息区底部 8 dp，不遮挡输入框和排队消息按钮，点击时也不会误触底下的链接。\n\n如果此时还有新内容持续追加，按钮会一直保留，点击后按 300 ms 减速追到新的底部；超过一屏时会先跳到距底部一屏处再平滑滑入。","createdAt":1766536760000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md69_u1","role":"user","text":"Walk through the list-with-nested-code migration steps and the follow-bottom anchor rules.","createdAt":1766536500000},{"id":"md69_a1","role":"assistant","text":"## Step-by-Step Guide\n\n1. **Preserve incremental prefix equivalence**\n\n   Lists and block quotes remain unsettled until two subsequent top-level blocks confirm they are closed, so indented code blocks stay attached:\n\n   ` + "```odin\\n   md_entry_cache_sync :: proc(ec: ^Md_Entry_Cache, src: string) {\\n       // Keep open containers unsettled until two blocks follow\\n       ensure_prefix_equivalence(ec, src)\\n   }\\n   ```" + `\n\n2. **Verify nested items and code blocks**\n   - Fenced code inside a list item aligns cleanly under the item body.\n   - Run the full suite after updating the parser:\n\n     ` + "```sh\\n     odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1\\n     ```" + `\n\n3. **Check follow-bottom and reader anchors**\n   - Scrolling up by even 1 px detaches from the bottom and pins the first visible row.\n   - Returning within 4 dp of the end resumes follow-bottom automatically.","createdAt":1766536560000},{"id":"md69_u2","role":"user","text":"What if a tall tool output or thinking block collapses above the viewport?","createdAt":1766536600000},{"id":"md69_a2","role":"assistant","text":"Any virtualized placeholder that enters the viewport after layout or scroll sync is materialized in the **same frame**, so no blank frame is ever drawn.\n\n### Checks\n\n1. Collapse a tall tool output above the current reader anchor.\n2. Verify the first visible row stays fixed at its screen Y position.\n3. Click the circular down-arrow button to glide back to the bottom in 300 ms.","createdAt":1766536660000},{"id":"md69_u3","role":"user","text":"Great—append one more turn at the end so we can scroll up and inspect the floating button.","createdAt":1766536700000},{"id":"md69_a3","role":"assistant","text":"Latest reply appended at the bottom of the transcript.\n\n> Whenever the reader scrolls away from the bottom, a 28 dp circular Scroll-to-Bottom button fades in centered 8 dp above the bottom edge of the transcript pane without covering the composer or triggering links underneath.\n\nIf new content streams in during the glide, the animation chases the moving bottom smoothly and stops immediately if the reader wheels or presses inside the transcript.","createdAt":1766536760000}],"queue":[]}}`)
		view.dirty = true

		// First render at bottom, then wheel UP so we leave bottom and show the Scroll-to-Bottom button.
		_ = pi.pi_odin_view_frame(view, 69.0)
		if sb := view.shell.transcript_scroll_box; sb != nil {
			cx := (sb.rect.x0 + sb.rect.x1) * 0.5
			cy := (sb.rect.y0 + sb.rect.y1) * 0.5
			wev := pi.Pointer_Event{
				struct_size   = size_of(pi.Pointer_Event),
				phase         = 4,
				x             = cx,
				y             = cy,
				dy            = 16.0,
				timestamp_sec = 69.05,
			}
			_ = pi.pi_odin_view_pointer(view, &wev)
		}
		// Advance past 100ms Scroll-to-Bottom fade and scroll easing so the frame is fully settled.
		for step in 1 ..= 25 {
			t := 69.05 + f64(step) * 0.04
			_ = pi.pi_odin_view_frame(view, t)
		}
		view.dirty = true

		base := "69-s5c-scroll-to-bottom-list-code-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 70.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.transcript_scroll_mode == .Reader_Place && view.shell.transcript_stb_alpha >= 0.99 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 69/71] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 70. 70-s5c-table-fit-light (C11: Light, table fitting body width with alignment, inline code, links, wrapping)
	// =========================================================================
	{
		ui.shell_reset_transcript_scroll(&view.shell)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md70_u","role":"user","text":"列出 S5-C 渲染参数表，包含对齐方式、行内代码、链接和较长的折行说明。","createdAt":1766536800000},{"id":"md70_a","role":"assistant","text":"## 渲染参数对照\n\n下表在正文宽度内自适应铺满，演示左对齐、居中对齐与右对齐，以及行内代码、链接与单元格自动折行：\n\n| 组件 | 对齐 | 默认值 | 说明与规范链接 |\n| :--- | :---: | ---: | :--- |\n| 表格正文 | 左 | ` + "`11 dp`" + ` | 行高 ` + "`18 dp`" + `，单元格内边距上下 5、右 8、左 0；首列最多 24 字符、其余列最多 16 字符不折行，更宽列按剩余宽度自动折行，详见 [排版规范文档](https://example.com/docs/markdown#table) |\n| 回到底部 | 中 | ` + "`28 dp`" + ` | 距消息区底部 ` + "`8 dp`" + ` 居中悬浮，点击后按 300 ms 减速滑入底部，距离超过一屏时先跳到距底部一屏处，且按下时不误触下方链接 |\n| 贴底阈值 | 右 | ` + "`4 dp`" + ` | 读者滚回距底部 4 dp 内自动恢复跟随，鼠标按着滚动条时不改写滚动位置；参考 [上游列表实现](https://example.com/docs/transcript/plain-list) |\n| 单元格上限 | 中 | ` + "`20,000`" + ` | 最多支持 64 列与 20,000 个单元格，超出上限的部分安全退回纯文本展示，不丢字也不引起卡顿 |","createdAt":1766536860000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md70_u","role":"user","text":"Summarize the S5-C rendering parameters in a table with alignment, inline code, links, and wrapped descriptions.","createdAt":1766536800000},{"id":"md70_a","role":"assistant","text":"## Rendering Parameter Summary\n\nThis table fits within the transcript body width and demonstrates left, center, and right alignment alongside inline code, links, and wrapped cell copy:\n\n| Component | Align | Default | Notes & Reference |\n| :--- | :---: | ---: | :--- |\n| Table cell | Left | ` + "`11 dp`" + ` | Line height ` + "`18 dp`" + `, padding 5 / 8 / 5 / 0; columns past 24 / 16 chars share remaining width and wrap cleanly—see the [Markdown layout specification](https://example.com/docs/markdown#table) |\n| Scroll button | Center | ` + "`28 dp`" + ` | Centered ` + "`8 dp`" + ` above the transcript bottom; glides smoothly over 300 ms (jumping to one viewport away first when farther) without triggering links underneath |\n| Bottom snap | Right | ` + "`4 dp`" + ` | Resumes follow-bottom within 4 dp of the end while never overwriting scroll position while dragging the thumb; matches [upstream plain-list](https://example.com/docs/transcript/plain-list) |\n| Table limits | Center | ` + "`20,000`" + ` | Caps at 64 columns and 20,000 cells; any excess columns or trailing rows degrade safely to plain text without dropping characters |","createdAt":1766536860000}],"queue":[]}}`)
		view.dirty = true

		base := "70-s5c-table-fit-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 71.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 70/71] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 71. 71-s5c-table-hscroll-split-dark (C11: Dark, narrow split pane with horizontally scrolled wide table)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_two_cols(&view.shell.panes, 0.42)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Files
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md71_u","role":"user","text":"在分屏窄窗格里检查宽表格的横向滚动与裁剪效果。","createdAt":1766536900000},{"id":"md71_a","role":"assistant","text":"## 宽表格横向滚动检查\n\n当多列表格超过窄窗格正文宽度时，表格自身独立横向滚动，不撑宽消息气泡，下方出现可拖动细滚动条：\n\n| 服务模块名称 | 协议订阅方法 | 运行状态 | P50 耗时 | P99 耗时 | 缓存命中率 | 所属工作区 | 文档与链路追踪 |\n| :--- | :--- | :---: | ---: | ---: | ---: | :--- | :--- |\n| ` + "`transcript.engine`" + ` | ` + "`entries.snap`" + ` | 正常 | 1.2 ms | 3.8 ms | 99.4% | ` + "`pi-roam-odin`" + ` | [查看详情](https://example.com/trace/transcript) |\n| ` + "`markdown.layout`" + ` | ` + "`cache.sync`" + ` | 正常 | 0.4 ms | 1.1 ms | 99.8% | ` + "`pi-roam-odin`" + ` | [基准报告](https://example.com/trace/markdown) |\n| ` + "`composer.queue`" + ` | ` + "`queue.withdraw`" + ` | 正常 | 2.6 ms | 6.4 ms | 98.1% | ` + "`pi-roam-odin`" + ` | [操作日志](https://example.com/trace/composer) |\n| ` + "`wgpu.glyph_atlas`" + ` | ` + "`glyph.shear`" + ` | 正常 | 0.2 ms | 0.7 ms | 99.9% | ` + "`glass-renderer`" + ` | [图集分析](https://example.com/trace/atlas) |","createdAt":1766536960000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md71_u","role":"user","text":"Check a wide table inside a narrow split pane with horizontal scrolling and clipping.","createdAt":1766536900000},{"id":"md71_a","role":"assistant","text":"## Wide Table Horizontal Scroll\n\nWhen a multi-column table exceeds the narrow split-pane width, it scrolls horizontally on its own with a draggable thin scrollbar without widening the message:\n\n| Service Module Name | Subscription RPC | State | P50 Latency | P99 Latency | Cache Hit | Workspace | Trace & Reference |\n| :--- | :--- | :---: | ---: | ---: | ---: | :--- | :--- |\n| ` + "`transcript.engine`" + ` | ` + "`entries.snap`" + ` | OK | 1.2 ms | 3.8 ms | 99.4% | ` + "`pi-roam-odin`" + ` | [Details](https://example.com/trace/transcript) |\n| ` + "`markdown.layout`" + ` | ` + "`cache.sync`" + ` | OK | 0.4 ms | 1.1 ms | 99.8% | ` + "`pi-roam-odin`" + ` | [Bench](https://example.com/trace/markdown) |\n| ` + "`composer.queue`" + ` | ` + "`queue.withdraw`" + ` | OK | 2.6 ms | 6.4 ms | 98.1% | ` + "`pi-roam-odin`" + ` | [Logs](https://example.com/trace/composer) |\n| ` + "`wgpu.glyph_atlas`" + ` | ` + "`glyph.shear`" + ` | OK | 0.2 ms | 0.7 ms | 99.9% | ` + "`glass-renderer`" + ` | [Atlas](https://example.com/trace/atlas) |","createdAt":1766536960000}],"queue":[]}}`)
		view.dirty = true

		// Render once to compute table layout, then scroll table partway right so clipping & scrollbar offset are visible.
		_ = pi.pi_odin_view_frame(view, 72.0)
		ui.shell_set_table_scroll_x(&view.shell, "md71_a:0", 140.0)
		view.dirty = true

		base := "71-s5c-table-hscroll-split-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 72.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		ec71 := view.shell.md_caches["md71_a"]
		has_hscroll_71 := ec71 != nil && len(ec71.blocks) >= 3 && len(ec71.blocks[2].tables) == 1 && ec71.blocks[2].tables[0].has_hscroll
		sr.assertions_passed = ok && view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && has_hscroll_71 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 71/73] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 72. 72-s5d-transcript-selection-menu-dark (D12: Dark, selection across paragraph + list + code block + context menu)
	// =========================================================================
	{
		ui.shell_clear_selection(&view.shell)
		_ = ui.menu_close(&view.shell.menu)
		ui.shell_reset_transcript_scroll(&view.shell)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, lang_pref == .Zh_Hans ? `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md72_u","role":"user","text":"检查跨段落、列表和代码块的选区绘制与右键菜单项。","createdAt":1766537000000},{"id":"md72_a","role":"assistant","text":"选区只记录与排版宽度无关的内容坐标，缩放或重排后仍指向同一段文字：\n\n- 跨自动折行复制时保持空格，不插入多余换行。\n- 从头选中的列表项自动保留前缀标记。\n- 代码块按原文复制，制表符不被改写成空格。\n\n` + "```odin\\nselect_range :: proc(buf: string, lo, hi: int) -> string {\\n\\tif lo >= hi do return \\\"\\\"\\n\\treturn buf[lo:hi]\\n}\\n```" + `\n\n按下右键会保留当前选区，并在菜单顶部显示复制与引用回复。","createdAt":1766537060000}],"queue":[]}}` : `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"md72_u","role":"user","text":"Verify text selection across a paragraph, list, and code block with the selection context menu open.","createdAt":1766537000000},{"id":"md72_a","role":"assistant","text":"Selection endpoints store width-independent content coordinates so resizing never drifts the highlighted text:\n\n- Soft-wrapped paragraphs preserve spaces without inserting hard breaks.\n- List items selected from the start keep their bullet or number prefix.\n- Code blocks copy verbatim source text with tabs preserved intact.\n\n` + "```odin\\nselect_range :: proc(buf: string, lo, hi: int) -> string {\\n\\tif lo >= hi do return \\\"\\\"\\n\\treturn buf[lo:hi]\\n}\\n```" + `\n\nRight-clicking inside the transcript keeps the selection active and prepends Copy and Quote in reply.","createdAt":1766537060000}],"queue":[]}}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 73.0)

		// Find paragraph block (block 0) and code block (block 2) coordinates inside md72_a and drag-select across them.
		drag_ok := false
		menu_pt := ui.Vec2{640.0, 320.0}
		for tgt in view.shell.sel_targets {
			if tgt.kind != .Md_Body || tgt.entry_id != "md72_a" || tgt.md_fd == nil || tgt.md_fd.cache == nil do continue
			ec := tgt.md_fd.cache
			if len(ec.blocks) >= 3 && len(ec.blocks[0].lines) > 0 && len(ec.blocks[2].lines) >= 2 {
				box := tgt.content_box
				b0 := &ec.blocks[0]
				b2 := &ec.blocks[2]
				start_x := box.rect.x0 + 90.0
				start_y := box.rect.y0 + b0.y0 + (b0.lines[0].y0 + b0.lines[0].y1) * 0.5
				end_ln := b2.lines[min(2, len(b2.lines) - 1)]
				end_x := box.rect.x0 + 180.0
				end_y := box.rect.y0 + b2.y0 + (end_ln.y0 + end_ln.y1) * 0.5
				menu_pt = {box.rect.x0 + 440.0, box.rect.y0 + b2.y0 + 28.0}

				p_down := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 1, button = 1, x = start_x, y = start_y, click_count = 1, timestamp_sec = 73.05}
				p_move := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 0, button = 0, x = end_x, y = end_y, timestamp_sec = 73.08}
				p_up := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 2, button = 1, x = end_x, y = end_y, timestamp_sec = 73.10}
				_ = pi.pi_odin_view_pointer(view, &p_down)
				_ = pi.pi_odin_view_pointer(view, &p_move)
				_ = pi.pi_odin_view_pointer(view, &p_up)
				drag_ok = true
				break
			}
		}

		// Right-click inside the transcript to open the context menu with Copy & Quote in reply at the top.
		r_down := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 1, button = 2, x = menu_pt.x, y = menu_pt.y, click_count = 1, timestamp_sec = 73.15}
		_ = pi.pi_odin_view_pointer(view, &r_down)
		// Advance past 100ms popup reveal animation so the screenshot is fully settled.
		for step in 1 ..= 10 {
			_ = pi.pi_odin_view_frame(view, 73.15 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "72-s5d-transcript-selection-menu-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 73.80)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && drag_ok && view.shell.theme.is_dark && view.shell.selection.active && view.shell.selection.region == .Transcript && view.shell.menu.open && view.shell.menu.has_selection_copy && view.shell.menu.has_selection_quote && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 72/73] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 73. 73-s5d-diff-selection-split-light (D12: Light, split pane, right Diff multi-line selection across add/del)
	// =========================================================================
	{
		_ = ui.menu_close(&view.shell.menu)
		ui.shell_clear_selection(&view.shell)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.46)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 73.90)
		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/s5d-selection","baseBranch":"main","changedFiles":[{"path":"odin/src/gpu/font.odin","status":"M","additions":5,"deletions":1},{"path":"odin/src/ui/selection.odin","status":"A","additions":720,"deletions":0},{"path":"odin/src/ui/markdown.odin","status":"M","additions":180,"deletions":24}]}}`)
		vr_seed_patch(view, "odin/src/gpu/font.odin",
			"diff --git a/odin/src/gpu/font.odin b/odin/src/gpu/font.odin\n--- a/odin/src/gpu/font.odin\n+++ b/odin/src/gpu/font.odin\n@@ -162,4 +162,8 @@ rasterize_glyph :: proc(atlas: ^Font_Atlas, key: Glyph_Key)\n \tscale := stbtt.ScaleForPixelHeight(&face.info, size_px)\n-\tstbtt.MakeGlyphBitmap(&face.info, dst, w, h, w, scale, scale, glyph_idx)\n+\tif size_px <= 40.0 {\n+\t\t// 2x2 oversampled rasterization + box filter for crisp CJK\n+\t\tstbtt.MakeGlyphBitmap(&face.info, os_buf, ow, oh, ow, scale*2, scale*2, glyph_idx)\n+\t\tdownsample_2x2_box(os_buf, dst, w, h, ow, oh)\n+\t}\n \tatlas_upload_region(atlas, gx, gy, w, h, dst)\n")
		vr_seed_patch(view, "odin/src/ui/selection.odin",
			"diff --git a/odin/src/ui/selection.odin b/odin/src/ui/selection.odin\n--- /dev/null\n+++ b/odin/src/ui/selection.odin\n@@ -0,0 +1,2 @@\n+package pi_odin_ui\n+Selection_Region :: enum u8 { None, Transcript, File, Diff }\n")
		vr_seed_patch(view, "odin/src/ui/markdown.odin",
			"diff --git a/odin/src/ui/markdown.odin b/odin/src/ui/markdown.odin\n--- a/odin/src/ui/markdown.odin\n+++ b/odin/src/ui/markdown.odin\n@@ -1,2 +1,3 @@\n package pi_odin_ui\n+// markdown selection\n")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 74.0)
		_ = pi.pi_odin_view_frame(view, 74.05)

		diff_drag_ok := false
		for tgt in view.shell.sel_targets {
			if tgt.kind != .Diff_Viewer || tgt.diff_file_path != "odin/src/gpu/font.odin" || tgt.diff_wrap == nil || tgt.content_box == nil do continue
			wc := tgt.diff_wrap
			// Row 0 is hunk header, Row 1 is ctx, Row 2 is del, Row 3..6 are add lines!
			if len(wc.rows) >= 6 && len(wc.y_offsets) >= 7 {
				box := tgt.content_box
				code_x0 := box.rect.x0 + ui.CHANGES_GUTTER_TOTAL_W_DP
				start_x := code_x0 + 24.0
				start_y := box.rect.y0 + (wc.y_offsets[2] + wc.y_offsets[3]) * 0.5 // del line
				end_x := code_x0 + 210.0
				end_y := box.rect.y0 + (wc.y_offsets[5] + wc.y_offsets[6]) * 0.5 // 3rd add line

				p_down := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 1, button = 1, x = start_x, y = start_y, click_count = 1, timestamp_sec = 74.10}
				p_move := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 0, button = 0, x = end_x, y = end_y, timestamp_sec = 74.12}
				p_up := pi.Pointer_Event{struct_size = size_of(pi.Pointer_Event), phase = 2, button = 1, x = end_x, y = end_y, timestamp_sec = 74.14}
				_ = pi.pi_odin_view_pointer(view, &p_down)
				_ = pi.pi_odin_view_pointer(view, &p_move)
				_ = pi.pi_odin_view_pointer(view, &p_up)
				diff_drag_ok = true
				break
			}
		}
		view.dirty = true

		base := "73-s5d-diff-selection-split-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 74.40)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && diff_drag_ok && !view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && view.shell.selection.active && view.shell.selection.region == .Diff && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 73/73] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)

		ui.shell_clear_selection(&view.shell)
		_ = ui.menu_close(&view.shell.menu)
	}

	// =========================================================================
	// 74. 74-s6a-composer-multiline-sel-dark (A9: Dark, 5-line mixed CJK/English Composer with wrap & selection)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		ui.shell_blur_inbox_answer(&view.shell)
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		sample := "第 1 行：检查多行 Composer 在中英混排时的自动折行与高度联动效果，确保对话保持在底部；这段文字足够长以便在 760dp 宽度下自然折成两行，清晰呈现软折行与硬换行的排版层次。\n第 2 行：Verify wrapped line selection highlight and hard-newline tail.\n第 3 行：\t制表符按 4 个空格宽对齐\n第 4 行：最后一行展示选区跨行与光标定位。"
		pi.view_insert_text(view, sample)
		// Select across lines 2 and 3 (including the hard newline between them)
		sel_a := strings.index(sample, "wrapped")
		sel_b := strings.index(sample, "对齐")
		if sel_a >= 0 && sel_b > sel_a {
			ime.text_buffer_set_selection(&view.shell.composer, sel_a, sel_b)
		}
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 75.0 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "74-s6a-composer-multiline-sel-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 75.50)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		ed_h := ui.rect_h(view.shell.composer_text_rect)
		sr.assertions_passed = ok && view.shell.theme.is_dark && len(view.shell.composer_editor.wrap.lines) >= 5 && ed_h >= 100.0 && ed_h <= 180.5 && ime.text_buffer_has_selection(&view.shell.composer) && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 74/77] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 75. 75-s6a-composer-scroll-split-light (A9: Light split pane, >180dp overflow scrolled to middle)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.50)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		long_b: strings.Builder
		strings.builder_init(&long_b, context.temp_allocator)
		for li in 1 ..= 20 {
			if li > 1 do strings.write_byte(&long_b, '\n')
			fmt.sbprintf(&long_b, "Line %02d — 多行滚动检查与 180dp 上限校验 (item %d)", li, li)
		}
		pi.view_insert_text(view, strings.to_string(long_b))
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 76.0)
		// Scroll composer to the middle via wheel / scroll offset and verify it stays there on subsequent frames.
		if ed_box := view.shell.composer_editor.last_box; ed_box != nil {
			max_sy := max(0.0, ed_box.view_bounds.y - ui.rect_h(ed_box.rect))
			mid_sy := max_sy * 0.5
			ed_box.scroll.y = mid_sy
			ed_box.scroll_target.y = mid_sy
			view.shell.composer_editor.scroll_y = mid_sy
		}
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 76.1 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "75-s6a-composer-scroll-split-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 76.60)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		ed_h := ui.rect_h(view.shell.composer_text_rect)
		sr.assertions_passed = ok && !view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && abs(ed_h - 180.0) <= 1.0 && view.shell.composer_editor.scroll_y > 40.0 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 75/77] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 76. 76-s6a-answer-multiline-dark (A9: Dark, Inbox request answer box with 4 lines)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.active_group = 0
		ime.text_buffer_clear(&view.shell.composer)
		send_sub_snap(view, .Inbox_List, `{"kind":"snap","subId":"$SUB","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_s6a_ml","sessionId":"ses_deploy","sessionTitle":"Deploy fix & multi-pane audit","kind":"pi.things.question","title":"Provide release checklist notes","question":"List the manual checks to run before tagging v1.11.0.","why":"Release pipeline waits for sign-off notes.","asker":"Release Bot","canAnswer":true,"createdAt":1766563600000}],"history":[]}}`)
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		ui.shell_set_inbox_selected_id(&view.shell, "req_s6a_ml")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 77.0)
		ui.shell_focus_inbox_answer(&view.shell, "req_s6a_ml")
		pi.view_insert_text(view, "1. 验证 macOS 与 Windows 中文输入法候选框位置\n2. 核对 200 行粘贴一次撤销\n3. 检查分屏窄窗格与短窗格上限\n4. 确认静止后 0 帧空闲")
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 77.1 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "76-s6a-answer-multiline-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 77.60)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		ans_d := ui.shell_get_request_draft(&view.shell, "req_s6a_ml")
		ans_lines := ans_d != nil ? len(ans_d.editor.wrap.lines) : 0
		sr.assertions_passed = ok && view.shell.theme.is_dark && ans_lines >= 4 && view.shell.focused_answer_request_id == "req_s6a_ml" && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 76/77] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 77. 77-s6a-ime-wrap-underline-dark (A9: Dark, active IME preedit wrapping across 2 lines with split underline)
	// =========================================================================
	{
		ui.shell_blur_inbox_answer(&view.shell)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_two_cols(&view.shell.panes, 0.42)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		pi.view_insert_text(view, "测试在自动折行边界处开始输入中文拼音，观察组字文字跨行：")
		pi.view_set_ime_composition(view, "shu ru fa zu zi kua er hang xian shi xia hua xian", 32, 0)
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 78.0 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "77-s6a-ime-wrap-underline-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 78.60)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		wc := &view.shell.composer_editor.wrap
		pre_lines := 0
		for ln in wc.lines {
			if max(wc.preedit_start, int(ln.start)) < min(wc.preedit_end, int(ln.end)) {
				pre_lines += 1
			}
		}
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.ime_comp.active && pre_lines >= 2 && sr.has_ime_caret && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 77/77] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)

		ime.composition_destroy(&view.shell.ime_comp)
		ime.text_buffer_clear(&view.shell.composer)
	}

	// =========================================================================
	// S6-B Visual Review Scenarios (78..82: Floating Dock + Fade + Footer Usage,
	// Narrow <=560 / <=430 Composer breakpoints, B1 Selection + IME Preedit, B5 Editor Context Menu)
	// =========================================================================

	// =========================================================================
	// 78. 78-s6b-dock-usage-busy-dark (B11: Dark, Agent busy, all 3 Dock capsules + 64dp fade + all footer figures)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.shell.window_focused = true
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 79.0)

		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_anth","model":"claude-opus-4-6","thinking":"high","billing":"subscription"},"canSet":true,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-opus-4-6","name":"Claude Opus 4.6","reasoning":true,"contextWindow":1000000}]}]}}`)
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"busy","entries":[{"id":"m1","role":"user","text":"检查悬浮 Dock、64dp 底部渐隐与底栏右侧上下文用量显示。","createdAt":1766536320000},{"id":"m2","role":"assistant","text":"已完成协议扩展与前端实现：\n\n1. transcript.entries 仅在已提交条目或账目变化时下发 usage（上下文 Token、缓存命中率与账目费用），流式输出期间不发送 set_usage。\n2. models.list 异步补充 current.billing，不阻塞首帧列表渲染。\n3. session.dock 独立订阅子 Agent 与提权数，停止运行后保持 1.5 秒防闪烁，并以 150 ms 定时唤醒驱动三点脉动动画。\n\n继续核对窄宽断点与无障碍标签。","createdAt":1766536380000},{"id":"m3","role":"tool","toolName":"odin.test","toolStatus":"running","text":"Running full verification suite across macOS & plugin live Pi tests...","createdAt":1766536420000}],"usage":{"contextTokens":124000,"cacheHitRate":0.97,"costUsd":0.42}}}`)
		send_sub_snap(view, .Session_Dock, `{"kind":"snap","subId":"$SUB","topic":"session.dock","data":{"session":"ses_deploy","subagents":{"total":3,"running":2,"failed":1},"elevations":2}}`)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 79.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "78-s6b-dock-usage-busy-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 79.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.transcript_has_usage && view.store.session_dock.has_subagents && view.store.session_dock.has_elevations && view.shell.dock_pulse_active && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 78/82] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 79. 79-s6b-dock-narrow-560-light (B11: Light split, Composer <=560dp, single named subagent, 85% warning ring)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.45)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_anth","model":"claude-sonnet-4-6","thinking":"medium","billing":"api-key"},"canSet":true,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-sonnet-4-6","name":"Claude Sonnet 4.6","reasoning":true,"contextWindow":200000}]}]}}`)
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"检查分屏窄宽度下（<= 560dp）缓存命中率自动隐藏与 85% 警告环。","createdAt":1766536320000},{"id":"m2","role":"assistant","text":"已切换到浅色分屏布局：左侧 Composer 宽度约 506 dp，命中率自动隐藏，仅保留上下文按钮与费用，单个静息子 Agent 仅显示名称。","createdAt":1766536380000}],"usage":{"contextTokens":170000,"cacheHitRate":0.91,"costUsd":12.40}}}`)
		send_sub_snap(view, .Session_Dock, `{"kind":"snap","subId":"$SUB","topic":"session.dock","data":{"session":"ses_deploy","subagents":{"total":1,"running":0,"failed":0,"name":"Explore auth"},"elevations":0}}`)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 80.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "79-s6b-dock-narrow-560-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 80.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && !view.shell.dock_pulse_active && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 79/82] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 80. 80-s6b-composer-narrow-430-dark (B11: Dark split, Composer <=430dp, 96% error ring, context-only figure)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_two_cols(&view.shell.panes, 0.35)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Models_List, `{"kind":"snap","subId":"$SUB","topic":"models.list","data":{"session":"ses_deploy","current":{"provider":"prov_anth","model":"claude-sonnet-4-6-extended-preview","thinking":"high"},"canSet":true,"providers":[{"provider":"prov_anth","name":"Anthropic","providerName":"Anthropic","models":[{"model":"claude-sonnet-4-6-extended-preview","name":"Claude Sonnet 4.6 Extended Context Preview","reasoning":true,"contextWindow":200000}]}]}}`)
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"检查极窄分屏（<= 430dp）只保留上下文 96% 错误环，左侧模型名自动省略。","createdAt":1766536320000},{"id":"m2","role":"assistant","text":"当前上下文已达 96%（192K/200K），右侧仅显示上下文按钮且不压缩，左侧长模型名自动省略号截断。","createdAt":1766536380000}],"usage":{"contextTokens":192000,"cacheHitRate":0.88,"costUsd":0.004}}}`)
		send_sub_snap(view, .Session_Dock, `{"kind":"snap","subId":"$SUB","topic":"session.dock","data":{"session":"ses_deploy","subagents":{"total":0,"running":0,"failed":0},"elevations":0}}`)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 81.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "80-s6b-composer-narrow-430-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 81.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && ui.panes_group_count(&view.shell.panes) == 2 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 80/82] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 81. 81-s6b-sel-ime-preedit-dark (B11/B1: Dark, selected "world" hidden during active IME preedit "shijie")
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		pi.view_insert_text(view, "hello world")
		ime.text_buffer_set_selection(&view.shell.composer, 6, 11) // select "world"
		pi.view_set_ime_composition(view, "shijie", 6, 0)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 82.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "81-s6b-sel-ime-preedit-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 82.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		disp := ime.build_display_text(&view.shell.composer, &view.shell.ime_comp, context.temp_allocator)
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.ime_comp.active && disp.full_text == "hello shijie" && ime.text_buffer_string(&view.shell.composer) == "hello world" && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 81/82] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ime.composition_destroy(&view.shell.ime_comp)
	}

	// =========================================================================
	// 82. 82-s6b-editor-context-menu-dark (B11/B5: Dark, Composer selection + right-click Cut/Copy/Paste menu)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		pi.view_insert_text(view, "hello world")
		ime.text_buffer_set_selection(&view.shell.composer, 6, 11) // select "world"
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 83.0)
		cr := view.shell.composer_text_rect
		rx := cr.x0 + 48.0
		ry := (cr.y0 + cr.y1) * 0.5
		_ = pi.view_handle_pointer(view, pi.Pointer_Event{
			struct_size   = size_of(pi.Pointer_Event),
			phase         = 1,
			button        = 2,
			x             = rx,
			y             = ry,
			timestamp_sec = 83.05,
		})
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 83.10 + f64(step) * 0.03)
		}
		view.dirty = true

		base := "82-s6b-editor-context-menu-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 83.30)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.menu.open && view.shell.menu.has_editor_edit && view.shell.menu.editor_has_selection && ime.text_buffer_has_selection(&view.shell.composer) && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 82/82] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ui.menu_close(&view.shell.menu)
		ime.text_buffer_clear(&view.shell.composer)
	}

	// =========================================================================
	// 83. 83-s6c-mentions-popup-dark (C9: Dark, mention popup open with 2nd item highlighted + existing mention in Composer)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"Check @src/ui/shell.odin and compare with the new mentions popup.","createdAt":1766536320000},{"id":"m2","role":"assistant","text":"Ready — mention any additional files below to include their context.","createdAt":1766536380000}],"usage":{"contextTokens":64000,"cacheHitRate":0.95,"costUsd":0.18}}}`)
		send_sub_snap(view, .Session_Dock, `{"kind":"snap","subId":"$SUB","topic":"session.dock","data":{"session":"ses_deploy","subagents":{"total":1,"running":0,"failed":0,"name":"review-agent"},"elevations":0}}`)
		ui.shell_remember_session_mention(&view.shell, "ses_deploy", "src/ui/shell.odin", "mach_local", "/work/src/ui/shell.odin")
		ime.text_buffer_clear(&view.shell.composer)
		pi.view_insert_text(view, "Compare @src/ui/shell.odin with @ui")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 84.0)
		// Deliver files.search result matching the latest callId and highlight the 2nd item.
		cid := view.shell.mention_popup.latest_call_id
		if len(cid) > 0 {
			res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"files":[{"label":"src/ui/","machine":"mach_local","path":"/work/src/ui","kind":"directory"},{"label":"src/ui/mentions.odin","machine":"mach_local","path":"/work/src/ui/mentions.odin","kind":"file"},{"label":"src/ui/board_chat.odin","machine":"mach_local","path":"/work/src/ui/board_chat.odin","kind":"file"},{"label":"src/ui/widgets.odin","machine":"mach_local","path":"/work/src/ui/widgets.odin","kind":"file"}]}}`, "$CID", cid, 1, context.temp_allocator)
			send_stream_frame(view, res)
		}
		_ = ui.mention_popup_move_highlight(&view.shell.mention_popup, 1) // highlight 2nd item
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 84.05 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "83-s6c-mentions-popup-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 84.30)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.mention_popup.open && view.shell.mention_popup.highlighted_idx == 1 && len(view.shell.composer_mention_cache.spans) == 1 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 83/85] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ui.mention_popup_close(&view.shell.mention_popup, dismiss_trigger = false)
		ime.text_buffer_clear(&view.shell.composer)
	}

	// =========================================================================
	// 84. 84-s6c-mentions-empty-narrow-light (C9: Light narrow window, mention popup showing Nothing found)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		pi.view_resize(view, 560.0, 620.0, 1.0)
		view.shell.rail_collapsed = true
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		view.shell.composer_focused = true
		ime.text_buffer_clear(&view.shell.composer)
		pi.view_insert_text(view, "Look at @no_such_file")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 85.0)
		cid := view.shell.mention_popup.latest_call_id
		if len(cid) > 0 {
			res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"files":[]}}`, "$CID", cid, 1, context.temp_allocator)
			send_stream_frame(view, res)
		}
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 85.05 + f64(step) * 0.04)
		}
		view.dirty = true

		base := "84-s6c-mentions-empty-narrow-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 85.30)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.mention_popup.open && len(view.shell.mention_popup.items) == 0 && !view.shell.mention_popup.loading && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 84/85] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ui.mention_popup_close(&view.shell.mention_popup, dismiss_trigger = false)
		ime.text_buffer_clear(&view.shell.composer)
		view.shell.rail_collapsed = false
		pi.view_resize(view, 1440.0, 900.0, 1.0)
	}

	// =========================================================================
	// 85. 85-s6c-unread-mentions-dark (C9/C8: Dark, sent user message carrying unreadMentions warning)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_single_chat(&view.shell.panes)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.active_group = 0
		send_sub_snap(view, .Transcript_Entries, `{"kind":"snap","subId":"$SUB","topic":"transcript.entries","data":{"session":"ses_deploy","conversation":"conv_deploy","run":"idle","entries":[{"id":"m1","role":"user","text":"Review @docs/spec.md and @src/missing.odin before releasing.","unreadMentions":["docs/spec.md","src/missing.odin"],"createdAt":1766536320000},{"id":"m2","role":"assistant","text":"I could not access those two files. Please check their paths and try again.","createdAt":1766536380000}],"usage":{"contextTokens":12400,"cacheHitRate":0.91,"costUsd":0.04}}}`)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 86.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "85-s6c-unread-mentions-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 86.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && len(view.store.transcript_entries) == 2 && len(view.store.transcript_entries[0].unread_mentions) == 2 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 85/89] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// Helpers for S7-A Files pane scenarios (86..89)
	find_last_call_id_by_method :: proc(hc: ^Host_Capture, method_needle, path_needle: string) -> string {
		for i := len(hc.transport_sends) - 1; i >= 0; i -= 1 {
			msg := hc.transport_sends[i]
			if !strings.contains(msg, method_needle) do continue
			if len(path_needle) > 0 && !strings.contains(msg, path_needle) do continue
			val, err := json.parse_string(msg)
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

	find_box_center_by_text :: proc(v: ^pi.View, txt: string) -> (x, y: f32, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == txt && ui.rect_w(b.rect) > 0 && ui.rect_h(b.rect) > 0 {
				return (b.rect.x0 + b.rect.x1) * 0.5, (b.rect.y0 + b.rect.y1) * 0.5, true
			}
		}
		return 0, 0, false
	}

	find_box_center_by_aria :: proc(v: ^pi.View, label: string) -> (x, y: f32, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.aria.label == label && ui.rect_w(b.rect) > 0 && ui.rect_h(b.rect) > 0 {
				return (b.rect.x0 + b.rect.x1) * 0.5, (b.rect.y0 + b.rect.y1) * 0.5, true
			}
		}
		return 0, 0, false
	}

	click_now :: proc(v: ^pi.View, x, y: f32, t_s: f64) {
		_ = send_pointer(v, 0, 0, x, y, t_s)
		_ = send_pointer(v, 1, 1, x, y, t_s + 0.01)
		_ = send_pointer(v, 2, 1, x, y, t_s + 0.02)
	}

	// =========================================================================
	// 86. 86-s7a-files-tree-macos-dark (A8: Dark macOS, 2 levels expanded, open file, breadcrumbs inside home)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.dropdown_close(&view.shell.dropdown)
		vr_set_two_cols(&view.shell.panes, 0.36)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Files
		view.shell.panes.active_group = 1
		delete(view.store.files_root_path)
		view.store.files_root_path = ""
		ui.files_tree_clear(&view.shell.files_tree)
		ui.shell_set_files_browse_path(&view.shell, &view.store, "")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 87.00)

		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"/Users/dev/Projects/pi-roam-odin","home":"/Users/dev","total":6,"entries":[{"name":"odin","path":"/Users/dev/Projects/pi-roam-odin/odin","kind":"dir","size":0},{"name":"plugin","path":"/Users/dev/Projects/pi-roam-odin/plugin","kind":"dir","size":0},{"name":"docs","path":"/Users/dev/Projects/pi-roam-odin/docs","kind":"dir","size":0},{"name":"README.md","path":"/Users/dev/Projects/pi-roam-odin/README.md","kind":"file","size":4820},{"name":"AGENTS.md","path":"/Users/dev/Projects/pi-roam-odin/AGENTS.md","kind":"file","size":6210},{"name":"current-log","path":"/Users/dev/Projects/pi-roam-odin/current-log","kind":"file","size":0,"link":true}]}}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 87.04)

		// Expand level 1: odin
		if x, y, ok := find_box_center_by_text(view, "odin"); ok {
			click_now(view, x, y, 87.06)
			_ = pi.pi_odin_view_frame(view, 87.10)
			if cid := find_last_call_id_by_method(hc, `"method":"files.list"`, "/odin"); len(cid) > 0 {
				res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/Users/dev/Projects/pi-roam-odin/odin","total":3,"entries":[{"name":"src","path":"/Users/dev/Projects/pi-roam-odin/odin/src","kind":"dir","size":0},{"name":"abi","path":"/Users/dev/Projects/pi-roam-odin/odin/abi","kind":"dir","size":0},{"name":"Makefile","path":"/Users/dev/Projects/pi-roam-odin/odin/Makefile","kind":"file","size":2140}]}}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, res)
			}
			_ = pi.pi_odin_view_frame(view, 87.14)
		}

		// Expand level 2: src
		if x, y, ok := find_box_center_by_text(view, "src"); ok {
			click_now(view, x, y, 87.16)
			_ = pi.pi_odin_view_frame(view, 87.20)
			if cid := find_last_call_id_by_method(hc, `"method":"files.list"`, "/odin/src"); len(cid) > 0 {
				res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/Users/dev/Projects/pi-roam-odin/odin/src","total":4,"entries":[{"name":"ui","path":"/Users/dev/Projects/pi-roam-odin/odin/src/ui","kind":"dir","size":0},{"name":"proto","path":"/Users/dev/Projects/pi-roam-odin/odin/src/proto","kind":"dir","size":0},{"name":"engine.odin","path":"/Users/dev/Projects/pi-roam-odin/odin/src/engine.odin","kind":"file","size":24120},{"name":"subscriptions.odin","path":"/Users/dev/Projects/pi-roam-odin/odin/src/subscriptions.odin","kind":"file","size":11840}]}}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, res)
			}
			_ = pi.pi_odin_view_frame(view, 87.24)
		}

		// Open engine.odin
		if x, y, ok := find_box_center_by_text(view, "engine.odin"); ok {
			click_now(view, x, y, 87.26)
			_ = pi.pi_odin_view_frame(view, 87.30)
			if cid := find_last_call_id_by_method(hc, `"method":"files.read"`, "engine.odin"); len(cid) > 0 {
				res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/Users/dev/Projects/pi-roam-odin/odin/src/engine.odin","language":"odin","binary":false,"size":24120,"content":"package pi_odin\n\nimport \"core:c\"\nimport \"proto\"\nimport \"ui\"\n\n// On-demand frame driver: zero frames requested once settled.\nview_frame :: proc(v: ^View, now_s: f64) -> bool {\n\tif v == nil || !v.active do return false\n\tflush_shell_effects(v)\n\tif !v.dirty && !v.animating do return false\n\treturn render_frame(v, now_s)\n}\n"}}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, res)
			}
		}
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 87.34 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "86-s7a-files-tree-macos-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 87.50)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.host_ctx.platform == .MacOS &&
			("/Users/dev/Projects/pi-roam-odin/odin" in view.shell.files_tree.expanded) &&
			("/Users/dev/Projects/pi-roam-odin/odin/src" in view.shell.files_tree.expanded) &&
			view.store.open_file_path == "/Users/dev/Projects/pi-roam-odin/odin/src/engine.odin" &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 86/89] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 87. 87-s7a-files-path-menu-macos-light (A8: Light macOS, PathMenu open)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":false}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 88.00)
		pf_label := ui.shell_tr(&view.shell, .Files_Parent_Folders)
		if x, y, ok := find_box_center_by_aria(view, pf_label); ok {
			click_now(view, x, y, 88.04)
		}
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 88.08 + f64(step) * 0.03)
		}
		view.dirty = true

		base := "87-s7a-files-path-menu-macos-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 88.35)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.host_ctx.platform == .MacOS &&
			view.shell.dropdown.open && view.shell.dropdown.kind == .Files_Path &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 87/89] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ui.dropdown_close(&view.shell.dropdown)
	}

	// =========================================================================
	// 88. 88-s7a-files-path-menu-win-dark (A8: Dark Windows, PathMenu open with C:\Users\... paths)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		delete(view.store.files_root_path)
		view.store.files_root_path = ""
		ui.files_tree_clear(&view.shell.files_tree)
		ui.shell_set_files_browse_path(&view.shell, &view.store, "")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 89.00)

		// Establish working folder C:\Users\dev\Projects\pi-roam-odin, then browse into \odin so Working folder is enabled
		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"C:\\Users\\dev\\Projects\\pi-roam-odin","home":"C:\\Users\\dev","total":4,"entries":[{"name":"odin","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\odin","kind":"dir","size":0},{"name":"plugin","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\plugin","kind":"dir","size":0}]}}`)
		ui.shell_set_files_browse_path(&view.shell, &view.store, `C:\Users\dev\Projects\pi-roam-odin\odin`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 89.04)
		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\odin","home":"C:\\Users\\dev","total":3,"entries":[{"name":"src","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\odin\\src","kind":"dir","size":0},{"name":"abi","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\odin\\abi","kind":"dir","size":0},{"name":"build.ps1","path":"C:\\Users\\dev\\Projects\\pi-roam-odin\\odin\\build.ps1","kind":"file","size":3820}]}}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 89.08)

		pf_label := ui.shell_tr(&view.shell, .Files_Parent_Folders)
		if x, y, ok := find_box_center_by_aria(view, pf_label); ok {
			click_now(view, x, y, 89.10)
		}
		view.dirty = true
		for step in 1 ..= 6 {
			_ = pi.pi_odin_view_frame(view, 89.14 + f64(step) * 0.03)
		}
		view.dirty = true

		base := "88-s7a-files-path-menu-win-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 89.40)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.host_ctx.platform == .Windows &&
			view.shell.dropdown.open && view.shell.dropdown.kind == .Files_Path &&
			len(view.shell.dropdown.options) >= 8 && strings.has_prefix(view.shell.dropdown.options[1].label, `C:\Users\`) &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 88/89] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		ui.dropdown_close(&view.shell.dropdown)
	}

	// =========================================================================
	// 89. 89-s7a-files-states-light (A8: Light, one dir failed, one empty, one with unshown items)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		delete(view.store.files_root_path)
		view.store.files_root_path = ""
		ui.files_tree_clear(&view.shell.files_tree)
		ui.shell_set_files_browse_path(&view.shell, &view.store, "")
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 90.00)

		send_sub_snap(view, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_deploy","path":"/Users/dev/Projects/pi-roam-odin","home":"/Users/dev","total":5,"entries":[{"name":"restricted","path":"/Users/dev/Projects/pi-roam-odin/restricted","kind":"dir","size":0},{"name":"empty_dir","path":"/Users/dev/Projects/pi-roam-odin/empty_dir","kind":"dir","size":0},{"name":"many_files","path":"/Users/dev/Projects/pi-roam-odin/many_files","kind":"dir","size":0},{"name":"README.md","path":"/Users/dev/Projects/pi-roam-odin/README.md","kind":"file","size":4820},{"name":"docs-link","path":"/Users/dev/Projects/pi-roam-odin/docs-link","kind":"file","size":0,"link":true}]}}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 90.04)

		// Expand restricted -> error
		if x, y, ok := find_box_center_by_text(view, "restricted"); ok {
			click_now(view, x, y, 90.06)
			_ = pi.pi_odin_view_frame(view, 90.10)
			if cid := find_last_call_id_by_method(hc, `"method":"files.list"`, "/restricted"); len(cid) > 0 {
				err_frame, _ := strings.replace(`{"kind":"error","callId":"$CID","code":"forbidden","message":"EACCES: permission denied"}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, err_frame)
			}
			_ = pi.pi_odin_view_frame(view, 90.14)
		}

		// Expand empty_dir -> empty
		if x, y, ok := find_box_center_by_text(view, "empty_dir"); ok {
			click_now(view, x, y, 90.16)
			_ = pi.pi_odin_view_frame(view, 90.20)
			if cid := find_last_call_id_by_method(hc, `"method":"files.list"`, "/empty_dir"); len(cid) > 0 {
				res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/Users/dev/Projects/pi-roam-odin/empty_dir","total":0,"entries":[]}}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, res)
			}
			_ = pi.pi_odin_view_frame(view, 90.24)
		}

		// Expand many_files -> 2540 total with 3 entries shown -> 2537 more items not shown
		if x, y, ok := find_box_center_by_text(view, "many_files"); ok {
			click_now(view, x, y, 90.26)
			_ = pi.pi_odin_view_frame(view, 90.30)
			if cid := find_last_call_id_by_method(hc, `"method":"files.list"`, "/many_files"); len(cid) > 0 {
				res, _ := strings.replace(`{"kind":"result","callId":"$CID","data":{"path":"/Users/dev/Projects/pi-roam-odin/many_files","total":2540,"entries":[{"name":"chunk_0001.bin","path":"/Users/dev/Projects/pi-roam-odin/many_files/chunk_0001.bin","kind":"file","size":4096},{"name":"chunk_0002.bin","path":"/Users/dev/Projects/pi-roam-odin/many_files/chunk_0002.bin","kind":"file","size":4096},{"name":"chunk_0003.bin","path":"/Users/dev/Projects/pi-roam-odin/many_files/chunk_0003.bin","kind":"file","size":4096}]}}`, "$CID", cid, 1, context.temp_allocator)
				send_stream_frame(view, res)
			}
		}

		_ = send_pointer(view, 0, 0, 120, 148, 90.33)
		view.dirty = true
		for step in 1 ..= 4 {
			_ = pi.pi_odin_view_frame(view, 90.34 + f64(step) * 0.02)
		}
		view.dirty = true

		has_err_row := false
		has_empty_row := false
		has_more_row := false
		for r in view.shell.files_tree.flat_rows {
			if r.kind == .Failed do has_err_row = true
			if r.kind == .Empty do has_empty_row = true
			if r.kind == .More_Hidden && r.remaining == 2537 do has_more_row = true
		}

		base := "89-s7a-files-states-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 90.50)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark &&
			has_err_row && has_empty_row && has_more_row &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 89/94] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 90. 90-s7b-changes-uncommitted-macos-dark (B15: Dark macOS, Uncommitted scope, 2 files)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		ui.dropdown_close(&view.shell.dropdown)
		ui.shell_clear_selection(&view.shell)
		vr_set_two_cols(&view.shell.panes, 0.42)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 91.00)

		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/s7b-changes","baseBranch":"main","changedFiles":[{"path":"odin/src/proto/patch.odin","status":"A","additions":14,"deletions":0},{"path":"odin/src/ui/board_changes.odin","status":"M","additions":8,"deletions":3}]}}`)
		vr_seed_patch(view, "odin/src/proto/patch.odin",
			"diff --git a/odin/src/proto/patch.odin b/odin/src/proto/patch.odin\n--- /dev/null\n+++ b/odin/src/proto/patch.odin\n@@ -0,0 +1,9 @@\n+package pi_odin_proto\n+\n+// Zero-copy unified diff parser matching upstream patch.ts.\n+parse_patch :: proc(raw: string, clone_raw := true) -> Parsed_Patch {\n+\tout := Parsed_Patch{raw = clone_raw ? strings.clone(raw) : raw, owns_raw = clone_raw}\n+\treturn out\n+}\n")
		vr_seed_patch(view, "odin/src/ui/board_changes.odin",
			"diff --git a/odin/src/ui/board_changes.odin b/odin/src/ui/board_changes.odin\n--- a/odin/src/ui/board_changes.odin\n+++ b/odin/src/ui/board_changes.odin\n@@ -42,5 +42,7 @@ build_changes_diffs_area\n \tscroll_y := diff_scroll.scroll.y\n-\tsticky_si := -1\n+\t// Single sticky section header pinned to top of diff viewport\n+\tsticky_si := find_sticky_section(metrics, scroll_y)\n \tif sticky_si >= 0 {\n+\t\temit_sticky_header(sh, metrics[sticky_si])\n \t}\n")
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 91.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "90-s7b-changes-uncommitted-macos-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 91.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.host_ctx.platform == .MacOS &&
			len(view.store.git_changed_files) == 2 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 90/94] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 91. 91-s7b-changes-branch-macos-light (B15: Light macOS, Branch scope, commits + folded file tree + diffs)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.34)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Branch)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 92.00)

		now_ms := time.to_unix_nanoseconds(time.now()) / 1_000_000
		br_snap := fmt.tprintf(`{{"kind":"snap","subId":"$SUB","topic":"git.status","data":{{"session":"ses_deploy","rev":1,"scope":"branch","machine":"mach_local","root":"/work/pi-roam-odin","range":{{"from":"main_base","to":"feat_head"}},"branch":"feat/s7b-changes","baseBranch":"main","commitsCut":false,"commits":[{{"id":"c1","short":"a84f2c1","title":"Wire sticky section headers and dwell scheduler","author":"Click","at":%d}},{{"id":"c2","short":"5d19e04","title":"Add unified diff parser with upstream parity","author":"Click","at":%d}},{{"id":"c3","short":"1b7c93e","title":"Fix file tree shrink scroll and symlink cancel","author":"Click","at":%d}}],"folders":[{{"path":"vendor/generated","files":128}}],"changedFiles":[{{"path":"odin/src/proto/patch.odin","status":"A","additions":286,"deletions":0}},{{"path":"odin/src/ui/board_changes.odin","status":"M","additions":640,"deletions":48}},{{"path":"odin/src/ui/selection.odin","status":"M","additions":112,"deletions":64}},{{"path":"plugin/stream.ts","status":"M","additions":24,"deletions":8}}]}}}}`,
			now_ms - 12 * 60 * 1000, now_ms - 2 * 3600 * 1000, now_ms - 26 * 3600 * 1000)
		send_sub_snap(view, .Git_Status, br_snap)
		vr_seed_patch(view, "odin/src/proto/patch.odin",
			"diff --git a/odin/src/proto/patch.odin b/odin/src/proto/patch.odin\n--- /dev/null\n+++ b/odin/src/proto/patch.odin\n@@ -0,0 +1,7 @@\n+package pi_odin_proto\n+\n+Diff_Row :: struct {\n+\tkind:       Diff_Row_Kind,\n+\tchange:     Diff_Change,\n+\tno_newline: bool,\n+}\n")
		vr_seed_patch(view, "odin/src/ui/board_changes.odin",
			"diff --git a/odin/src/ui/board_changes.odin b/odin/src/ui/board_changes.odin\n--- a/odin/src/ui/board_changes.odin\n+++ b/odin/src/ui/board_changes.odin\n@@ -120,4 +120,6 @@ changes_dispatch_queued_patches\n \tin_flight := changes_in_flight_count(ch)\n-\tif in_flight >= 8 do return 0\n+\tif in_flight >= CHANGES_PATCH_CONCURRENCY_MAX do return 0\n+\t// Priority: closest to viewport center first\n \tslice.sort_by(cands[:], sort_by_dist)\n")
		vr_seed_patch(view, "odin/src/ui/selection.odin",
			"diff --git a/odin/src/ui/selection.odin b/odin/src/ui/selection.odin\n--- a/odin/src/ui/selection.odin\n+++ b/odin/src/ui/selection.odin\n@@ -540,2 +540,3 @@ sel_hit_test_region\n \tif region == .Diff && len(restrict_diff_path) > 0 && tgt.diff_file_path != restrict_diff_path do continue\n+\t// Clamped drag strictly remains inside the starting file section\n")
		vr_seed_patch(view, "plugin/stream.ts",
			"diff --git a/plugin/stream.ts b/plugin/stream.ts\n--- a/plugin/stream.ts\n+++ b/plugin/stream.ts\n@@ -3200,2 +3200,3 @@ subscribeGitStatus\n \t// Watch workspace activity BEFORE initial read so no turn is missed\n+\tconst unwatch = watchActivity()\n")
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 92.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "91-s7b-changes-branch-macos-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 92.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.store.host_ctx.platform == .MacOS &&
			len(view.store.git_commits) == 3 && len(view.shell.changes.tree_rows) > 0 &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 91/94] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 92. 92-s7b-changes-sticky-viewed-win-dark (B15: Dark Windows, scrolled to middle of 2nd section with sticky header + 1 Viewed section)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_two_cols(&view.shell.panes, 0.40)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 93.00)

		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_win","root":"C:\\Users\\dev\\pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/s7b-sticky","baseBranch":"main","changedFiles":[{"path":"odin/src/proto/paths.odin","status":"M","additions":6,"deletions":2},{"path":"odin/src/ui/board_changes.odin","status":"M","additions":36,"deletions":4},{"path":"odin/src/ui/shell.odin","status":"M","additions":12,"deletions":3}]}}`)
		vr_seed_patch(view, "odin/src/proto/paths.odin",
			"diff --git a/odin/src/proto/paths.odin b/odin/src/proto/paths.odin\n--- a/odin/src/proto/paths.odin\n+++ b/odin/src/proto/paths.odin\n@@ -1,3 +1,5 @@\n package pi_odin_proto\n+path_is_below :: proc(child, parent: string) -> bool {\n+\treturn true\n+}\n")
		pb92 := strings.builder_make(0, 2048, context.temp_allocator)
		strings.write_string(&pb92, "diff --git a/odin/src/ui/board_changes.odin b/odin/src/ui/board_changes.odin\n--- a/odin/src/ui/board_changes.odin\n+++ b/odin/src/ui/board_changes.odin\n@@ -210,4 +210,36 @@ build_changes_diffs_area\n")
		for li := 1; li <= 32; li += 1 {
			if li % 5 == 0 {
				fmt.sbprintf(&pb92, "-    old_step_%02d := compute_legacy_offset(metrics, %d)\n", li, li)
				fmt.sbprintf(&pb92, "+    new_step_%02d := compute_anchored_offset(metrics, scroll_y, %d)\n", li, li)
			} else if li % 3 == 0 {
				fmt.sbprintf(&pb92, "+    sticky_row_%02d := clamp_visible_row(wc, sec_vis_y0, %d)\n", li, li)
			} else {
				fmt.sbprintf(&pb92, "     context_line_%02d := metrics[si].y0 + f32(%d)\n", li, li)
			}
		}
		vr_seed_patch(view, "odin/src/ui/board_changes.odin", strings.to_string(pb92))
		vr_seed_patch(view, "odin/src/ui/shell.odin",
			"diff --git a/odin/src/ui/shell.odin b/odin/src/ui/shell.odin\n--- a/odin/src/ui/shell.odin\n+++ b/odin/src/ui/shell.odin\n@@ -80,2 +80,6 @@ shell_next_wakeup_deadline\n+\tif sh.changes.dwell_deadline_s > 0 {\n+\t\tconsider(&best, sh.changes.dwell_deadline_s)\n+\t}\n")
		// Mark 1st file Viewed (collapsed) so the 3rd section or sticky 2nd section + Viewed state are clearly shown;
		// actually mark 3rd file Viewed so while scrolled into middle of 2nd section, sticky 2nd header is pinned at top AND 3rd Viewed section appears below!
		ui.changes_set_viewed(&view.shell, "odin/src/ui/shell.odin", true)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 93.05)
		_ = pi.pi_odin_view_frame(view, 93.08)

		// Scroll into the middle of 2nd section (`board_changes.odin`) so its header floats sticky at top!
		if sb, ok := view.shell.ui.box_cache[view.shell.changes.last_diff_scroll_key]; ok && sb != nil {
			sb.scroll.y = 420.0
			sb.scroll_target.y = 420.0
		}
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 93.10 + f64(step) * 0.02)
		}
		view.dirty = true

		has_sticky_hdr := false
		diff_sb_y0 := f32(0)
		if dsb, ok_d := view.shell.ui.box_cache[view.shell.changes.last_diff_scroll_key]; ok_d && dsb != nil {
			diff_sb_y0 = dsb.rect.y0
		}
		for _, b in view.shell.ui.box_cache {
			if b.last_frame_touched == view.shell.ui.frame_index && (.Float_Y in b.flags) && b.rect.y0 <= diff_sb_y0 + 2.0 && ui.rect_h(b.rect) >= 31.0 && ui.rect_h(b.rect) <= 33.0 {
				has_sticky_hdr = true
				break
			}
		}

		base := "92-s7b-changes-sticky-viewed-win-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 93.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.store.host_ctx.platform == .Windows &&
			has_sticky_hdr && ui.changes_section_is_viewed(&view.shell.changes, "odin/src/ui/shell.odin") &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 92/94] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 93. 93-s7b-changes-edge-sections-light (B15: Light, 5 sections: renamed, binary, mode-only, >256KB large gate, failed + Retry)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		vr_set_two_cols(&view.shell.panes, 0.36)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 94.00)

		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/s7b-edges","baseBranch":"main","changedFiles":[{"path":"src/renamed_target.odin","status":"R","previous":"src/legacy_name.odin","additions":1,"deletions":1},{"path":"assets/app-icon.png","status":"M","additions":0,"deletions":0,"binary":true},{"path":"scripts/deploy.sh","status":"M","additions":0,"deletions":0},{"path":"dist/bundle.min.js","status":"M","additions":4,"deletions":1},{"path":"src/broken_patch.odin","status":"M","additions":8,"deletions":2}]}}`)
		vr_seed_patch(view, "src/renamed_target.odin",
			"diff --git a/src/legacy_name.odin b/src/renamed_target.odin\nsimilarity index 92%\nrename from src/legacy_name.odin\nrename to src/renamed_target.odin\n--- a/src/legacy_name.odin\n+++ b/src/renamed_target.odin\n@@ -1,3 +1,3 @@\n package demo\n-old_entry()\n+new_entry()\n\\ No newline at end of file\n")
		vr_seed_patch(view, "scripts/deploy.sh",
			"diff --git a/scripts/deploy.sh b/scripts/deploy.sh\nold mode 100644\nnew mode 100755\n")
		large_blob := strings.repeat("x", 280 * 1024, context.temp_allocator)
		vr_seed_patch(view, "dist/bundle.min.js",
			fmt.tprintf("diff --git a/dist/bundle.min.js b/dist/bundle.min.js\n--- a/dist/bundle.min.js\n+++ b/dist/bundle.min.js\n@@ -1,1 +1,1 @@\n+%s\n", large_blob))
		vr_seed_patch(view, "src/broken_patch.odin", "", fail_msg = "git diff exited with status 128")

		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 94.05 + f64(step) * 0.02)
		}
		// Scroll slightly past the summary list so all 5 special sections sit prominently in view!
		if sb, ok := view.shell.ui.box_cache[view.shell.changes.last_diff_scroll_key]; ok && sb != nil {
			sb.scroll.y = 140.0
			sb.scroll_target.y = 140.0
		}
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 94.15 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "93-s7b-changes-edge-sections-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 94.30)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && len(view.store.git_changed_files) == 5 &&
			view.shell.changes.patches["src/broken_patch.odin"].status == .Failed &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 93/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 94. 94-s7b-changes-many-files-dark (B15: Dark, >100 files with one file picked & shown on right)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		vr_set_two_cols(&view.shell.panes, 0.34)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 95.00)

		mb := strings.builder_make(0, 8192, context.temp_allocator)
		strings.write_string(&mb, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/bulk-refactor","baseBranch":"main","changedFiles":[`)
		for fi := 0; fi < 105; fi += 1 {
			if fi > 0 do strings.write_byte(&mb, ',')
			folder := fi < 40 ? "odin/src/ui" : (fi < 80 ? "odin/src/proto" : "plugin/lib")
			fmt.sbprintf(&mb, `{{"path":"%s/module_%03d.odin","status":"M","additions":%d,"deletions":%d}}`, folder, fi, (fi % 9) + 1, fi % 4)
		}
		strings.write_string(&mb, `]}}`)
		send_sub_snap(view, .Git_Status, strings.to_string(mb))
		picked_path := "odin/src/proto/module_043.odin"
		vr_seed_patch(view, picked_path,
			"diff --git a/odin/src/proto/module_043.odin b/odin/src/proto/module_043.odin\n--- a/odin/src/proto/module_043.odin\n+++ b/odin/src/proto/module_043.odin\n@@ -18,4 +18,7 @@ handle_module_update\n \tif state == nil do return\n-\tstate.version += 1\n+\t// Monotonic counter survives resubscribe\n+\tstate.read_seq += 1\n+\tstate.dirty = true\n \tsync_layout(state)\n")
		ui.changes_jump_to_file(&view.shell, &view.store, picked_path)
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 95.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "94-s7b-changes-many-files-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 95.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && len(view.store.git_changed_files) == 105 &&
			view.shell.changes.many_files_picked == picked_path &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 94/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 95. 95-s7c-changes-split-dark (C17: Dark macOS, Split diff with paired lines, one-side-empty rows, wrapped lines)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1362,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		vr_set_two_cols(&view.shell.panes, 0.28)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_git_scope(&view.shell, &view.store, .Uncommitted)
		ui.shell_set_changes_layout(&view.shell, .Split)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 96.00)

		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"uncommitted","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"HEAD","to":"working"},"branch":"feat/split-diff","baseBranch":"main","changedFiles":[{"path":"odin/src/ui/board_changes.odin","status":"M","additions":9,"deletions":4},{"path":"odin/src/proto/patch.odin","status":"M","additions":5,"deletions":0}]}}`)
		vr_seed_patch(view, "odin/src/ui/board_changes.odin",
			"diff --git a/odin/src/ui/board_changes.odin b/odin/src/ui/board_changes.odin\n--- a/odin/src/ui/board_changes.odin\n+++ b/odin/src/ui/board_changes.odin\n@@ -240,9 +240,14 @@ build_changes_diffs_area :: proc(sh: ^Shell, store: ^proto.Stream_Store) {\n \tcode_font := UI_Font_Spec{size_dp = 11.5, is_mono = true}\n-\tgutter_total := 2.0 * m.num_col_w + CHANGES_GUTTER_SIGN_W_DP\n-\tcode_avail_w := max(64.0, vp_w - gutter_total - 26.0)\n+\tif sh.changes_layout == .Split {\n+\t\thalf_w := max(48.0, (vp_w - 1.0) * 0.5)\n+\t\tcode_avail_w = max(48.0, half_w - m.num_col_w - CHANGES_GUTTER_SIGN_W_DP - 20.0) // wrap left and right halves independently inside split columns\n+\t} else {\n+\t\tcode_avail_w = max(64.0, vp_w - (2.0 * m.num_col_w + CHANGES_GUTTER_SIGN_W_DP) - 26.0)\n+\t}\n \twc := section_wrap_sync(ch, cf.path, &sh.ui, pe, code_avail_w, code_font, sh.changes_layout)\n-\t// Legacy single-column scroll anchor skipped wrapped lines on resize\n-\tanchor_old_section(ch, m.y0)\n+\t// Unified same-frame scroll anchoring pins the exact top visible reading row across content edits, width changes, and Unified/Split switches\n \tfor vri := r_first; vri < r_last; vri += 1 {\n+\t\temit_diff_visual_row(sh, wc, vri)\n \t}\n")
		vr_seed_patch(view, "odin/src/proto/patch.odin",
			"diff --git a/odin/src/proto/patch.odin b/odin/src/proto/patch.odin\n--- a/odin/src/proto/patch.odin\n+++ b/odin/src/proto/patch.odin\n@@ -305,2 +305,7 @@ patch_split_rows :: proc(rows: []Diff_Row)\n \treturn p\n }\n+\n+// Pairs consecutive removals with following additions for split view.\n+patch_split_rows :: proc(rows: []Diff_Row, allocator := context.allocator) -> [dynamic]Split_Row {\n+\treturn found\n+}\n")
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 96.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "95-s7c-changes-split-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 96.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && view.shell.changes_layout == .Split &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 95/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 96. 96-s7c-changes-split-selection-win-light (C17: Light Windows, Split diff with active selection on one side)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		vr_set_two_cols(&view.shell.panes, 0.28)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.shell_set_changes_layout(&view.shell, .Split)
		view.dirty = true
		for step in 1 ..= 2 {
			_ = pi.pi_odin_view_frame(view, 97.00 + f64(step) * 0.02)
		}
		// Select right-side lines 4..10 in board_changes.odin so selection highlight appears strictly on the new (right) half!
		ui.shell_set_selection_range(
			&view.shell,
			&view.store,
			.Diff,
			ui.Selection_Pos{diff_row = 4, byte_offset = 1, diff_side = .Right},
			ui.Selection_Pos{diff_row = 10, byte_offset = 42, diff_side = .Right},
			diff_file_path = "odin/src/ui/board_changes.odin",
		)
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 97.08 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "96-s7c-changes-split-selection-win-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 97.25)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.changes_layout == .Split &&
			view.shell.selection.active && view.shell.selection.anchor.diff_side == .Right &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 96/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 97. 97-s7c-changes-narrow-collapsed-dark (C17: Dark, narrow Changes pane < 560dp, navigator bar collapsed)
	// =========================================================================
	{
		ui.shell_clear_selection(&view.shell)
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":78,"y":0,"w":1122,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1200, 820, 1.0)
		vr_set_two_cols(&view.shell.panes, 0.54) // Changes pane ~420dp (< 560dp)
		view.shell.panes.groups[0].active_tab = .Chat
		view.shell.panes.groups[1].active_tab = .Changes
		view.shell.panes.active_group = 1
		ui.changes_clear_session(&view.shell.changes)
		ui.shell_set_changes_layout(&view.shell, .Unified)
		ui.shell_set_git_scope(&view.shell, &view.store, .Branch)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 98.00)

		send_sub_snap(view, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_deploy","rev":1,"scope":"branch","machine":"mach_local","root":"/work/pi-roam-odin","range":{"from":"main","to":"c1"},"branch":"feat/s7c-narrow","baseBranch":"main","commits":[{"id":"c1","short":"9a1b2c3","title":"Fold navigator below 560dp","author":"Lin","at":1766563200000},{"id":"c2","short":"4d5e6f7","title":"Add Split diff layout","author":"Sam","at":1766559600000},{"id":"c3","short":"8a9b0c1","title":"Anchor top reading row","author":"Lin","at":1766556000000}],"changedFiles":[{"path":"odin/src/ui/board_changes.odin","status":"M","additions":18,"deletions":6},{"path":"odin/src/ui/selection.odin","status":"M","additions":12,"deletions":3},{"path":"odin/src/proto/patch.odin","status":"M","additions":24,"deletions":0}]}}`)
		vr_seed_patch(view, "odin/src/ui/board_changes.odin",
			"diff --git a/odin/src/ui/board_changes.odin b/odin/src/ui/board_changes.odin\n--- a/odin/src/ui/board_changes.odin\n+++ b/odin/src/ui/board_changes.odin\n@@ -1920,5 +1920,9 @@ build_changes_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store) {\n \tshow_left_nav := actual_scope == .Branch || many_files\n+\tis_narrow_nav := show_left_nav && eff_pane_w < CHANGES_NARROW_PANE_W_DP\n \tbody := ui_make_box_f(&sh.ui, {}, \"##chg_body_%d\", pane_idx)\n-\tbody.style.direction = .X\n+\tbody.style.direction = is_narrow_nav ? .Y : .X\n \tui_push_parent(&sh.ui, body)\n")
		vr_seed_patch(view, "odin/src/ui/selection.odin",
			"diff --git a/odin/src/ui/selection.odin b/odin/src/ui/selection.odin\n--- a/odin/src/ui/selection.odin\n+++ b/odin/src/ui/selection.odin\n@@ -1460,3 +1460,5 @@ sel_hit_test_target\n \tcase .Diff_Viewer:\n+\t\tif tgt.diff_layout == .Split {\n+\t\t\t// Restrict drag strictly to pressed side\n+\t\t}\n")
		vr_seed_patch(view, "odin/src/proto/patch.odin",
			"diff --git a/odin/src/proto/patch.odin b/odin/src/proto/patch.odin\n--- a/odin/src/proto/patch.odin\n+++ b/odin/src/proto/patch.odin\n@@ -310,2 +310,6 @@ patch_split_rows\n \tfound := make([dynamic]Split_Row, 0, len(rows), allocator)\n+\tfor at < len(rows) {\n+\t\tr := rows[at]\n+\t\t// Pair removals with following additions\n+\t}\n")
		ui.changes_jump_to_file(&view.shell, &view.store, "odin/src/ui/board_changes.odin")
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 98.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "97-s7c-changes-narrow-collapsed-dark"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 98.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && view.shell.theme.is_dark && !view.shell.changes.narrow_nav_open &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 97/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 98. 98-s7c-changes-narrow-expanded-light (C17: Light, narrow Changes pane < 560dp, navigator expanded above diffs)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":false}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		view.shell.changes.narrow_nav_has_choice = true
		view.shell.changes.narrow_nav_open = true
		view.dirty = true
		for step in 1 ..= 3 {
			_ = pi.pi_odin_view_frame(view, 99.05 + f64(step) * 0.02)
		}
		view.dirty = true

		base := "98-s7c-changes-narrow-expanded-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 99.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && !view.shell.theme.is_dark && view.shell.changes.narrow_nav_open &&
			view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 98/98] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		// Restore default 1440x900 & Unified layout cleanly for SD-A design-alignment scenes (99..109)
		ui.shell_set_changes_layout(&view.shell, .Unified)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
	}

	// =========================================================================
	// SD-A A10: Canvas-aligned 1440x900 shell/tab/rail geometry audit (99..109)
	// =========================================================================
	Sda_Geo_Expect :: struct {
		canvas_source:    string,
		tb_h:             f32,
		rail_w:           f32,
		check_tabs:       bool,
		first_tab_x0:     f32,
		first_tab_y0:     f32,
		add_btn_x0:       f32,
		acct_x1:          f32,
		collapsed_rail:   bool,
		expect_user_name: bool,
	}

	vr_find_box :: proc(v: ^pi.View, id: string) -> ^ui.UI_Box {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
			if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, id)) {
				return b
			}
		}
		return nil
	}

	vr_check_sda_geo :: proc(v: ^pi.View, scene: string, exp: Sda_Geo_Expect) -> bool {
		ok := true
		near :: proc(got, want: f32) -> bool {
			return abs(got - want) <= 1.0
		}

		if !near(v.shell.titlebar.height_dp, exp.tb_h) {
			fmt.eprintf("  [SDA-GEO FAIL] %s (%s): tb_h got=%.2f want=%.2f\n", scene, exp.canvas_source, v.shell.titlebar.height_dp, exp.tb_h)
			ok = false
		}

		rail := vr_find_box(v, "##sidebar_rail")
		if rail == nil || !near(ui.rect_w(rail.rect), exp.rail_w) {
			got := rail != nil ? ui.rect_w(rail.rect) : -1.0
			fmt.eprintf("  [SDA-GEO FAIL] %s (%s): rail_w got=%.2f want=%.2f\n", scene, exp.canvas_source, got, exp.rail_w)
			ok = false
		}

		if exp.check_tabs {
			t0 := vr_find_box(v, "##ptab_0_0")
			if t0 == nil || !near(t0.rect.x0, exp.first_tab_x0) || !near(t0.rect.y0, exp.first_tab_y0) {
				gx := t0 != nil ? t0.rect.x0 : -1.0
				gy := t0 != nil ? t0.rect.y0 : -1.0
				fmt.eprintf("  [SDA-GEO FAIL] %s (%s): first_tab got=(%.2f,%.2f) want=(%.2f,%.2f)\n", scene, exp.canvas_source, gx, gy, exp.first_tab_x0, exp.first_tab_y0)
				ok = false
			}
			add0 := vr_find_box(v, "##pane_add_0")
			if add0 == nil || !near(add0.rect.x0, exp.add_btn_x0) {
				gx := add0 != nil ? add0.rect.x0 : -1.0
				fmt.eprintf("  [SDA-GEO FAIL] %s (%s): add_btn_x0 got=%.2f want=%.2f\n", scene, exp.canvas_source, gx, exp.add_btn_x0)
				ok = false
			}
		}

		// Right controls from `WindowActions.dc.html` + `Main.dc.html` / `WinShell.dc.html`:
		// Account right edge = exp.acct_x1; width = 26dp (avatar/icon) or 3+20+6+measure(name)+8;
		// Engine toggle right edge = acct.x0 - 6dp; width = 4 + (measure(rem)+16) + (measure(cls)+16).
		seg := vr_find_box(v, "##tb_engine_seg")
		acct := vr_find_box(v, "##tb_acct_btn")
		if seg == nil || acct == nil {
			fmt.eprintf("  [SDA-GEO FAIL] %s (%s): missing right controls seg=%v acct=%v\n", scene, exp.canvas_source, seg != nil, acct != nil)
			ok = false
		} else {
			want_acct_w: f32 = 26.0
			if exp.expect_user_name && vr_find_box(v, "##tb_acct_name") != nil {
				name_w := min(f32(96.0), ui.ui_measure_text(&v.shell.ui, strings.trim_space(v.store.user_name), ui.UI_Font_Spec{size_dp = 11.0}))
				want_acct_w = 3.0 + 20.0 + 6.0 + name_w + 8.0
			}
			want_acct_x0 := exp.acct_x1 - want_acct_w
			seg_font := ui.UI_Font_Spec{size_dp = 10.0}
			want_seg_w := 4.0 +
				(ui.ui_measure_text(&v.shell.ui, ui.i18n_tr(&v.shell.i18n, .Window_Engine_Remastered), seg_font) + 16.0) +
				(ui.ui_measure_text(&v.shell.ui, ui.i18n_tr(&v.shell.i18n, .Window_Engine_Classic), seg_font) + 16.0)
			want_seg_x1 := want_acct_x0 - 6.0
			want_seg_x0 := want_seg_x1 - want_seg_w
			if !near(acct.rect.x1, exp.acct_x1) || !near(acct.rect.x0, want_acct_x0) {
				fmt.eprintf("  [SDA-GEO FAIL] %s (%s): acct x=[%.2f,%.2f] want=[%.2f,%.2f]\n", scene, exp.canvas_source, acct.rect.x0, acct.rect.x1, want_acct_x0, exp.acct_x1)
				ok = false
			}
			if !near(seg.rect.x0, want_seg_x0) || !near(seg.rect.x1, want_seg_x1) {
				fmt.eprintf("  [SDA-GEO FAIL] %s (%s): seg x=[%.2f,%.2f] want=[%.2f,%.2f]\n", scene, exp.canvas_source, seg.rect.x0, seg.rect.x1, want_seg_x0, want_seg_x1)
				ok = false
			}
		}

		// Rail footer button left edges from `Rail.dc.html` (252dp, pad-x=8, gap=2, btn=28)
		// and `RailCompact.dc.html` (48dp, centered 32dp buttons -> x0=8).
		if exp.collapsed_rail {
			for id in ([4]string{"##mini_inbox", "##mini_settings", "##rail_collapse_btn", "##mini_home"}) {
				b := vr_find_box(v, id)
				if b == nil || !near(b.rect.x0, 8.0) {
					gx := b != nil ? b.rect.x0 : -1.0
					fmt.eprintf("  [SDA-GEO FAIL] %s (%s): footer %s x0=%.2f want=8.00\n", scene, exp.canvas_source, id, gx)
					ok = false
				}
			}
		} else {
			Exp_Btn :: struct { id: string, want_x0: f32 }
			// From `Rail.dc.html`: Home=8, Collapse=8+28+2=38, Settings=252-8-28=216, Inbox=216-2-28=186 (Things omitted until S8+).
			for eb in ([4]Exp_Btn{
				{"##rail_home_btn", 8.0},
				{"##rail_collapse_btn", 38.0},
				{"##rail_foot_inbox", 186.0},
				{"##rail_settings_btn", 216.0},
			}) {
				b := vr_find_box(v, eb.id)
				if b == nil || !near(b.rect.x0, eb.want_x0) {
					gx := b != nil ? b.rect.x0 : -1.0
					fmt.eprintf("  [SDA-GEO FAIL] %s (%s): footer %s x0=%.2f want=%.2f\n", scene, exp.canvas_source, eb.id, gx, eb.want_x0)
					ok = false
				}
			}
		}
		return ok
	}

	sda_reset_coding_split :: proc(v: ^pi.View, right_tab: ui.Pane_Kind, collapsed: bool) {
		_ = ui.menu_close(&v.shell.menu)
		ui.dropdown_close(&v.shell.dropdown)
		_ = ui.palette_close(&v.shell.palette)
		ui.shell_clear_selection(&v.shell)
		// Park pointer in neutral content area so leftover rail hover does not replace status dots with `⋯`.
		_ = send_pointer(v, 0, 0, 720, 450, 99.0)
		v.shell.rail_collapsed = collapsed
		v.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, right_tab, 0.462, 0) // Main.dc.html: flex 0.86 / (0.86 + 1.0) = 0.46236
		ui.shell_set_changes_layout(&v.shell, .Unified)
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		send_page_msg(v, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
	}

	// =========================================================================
	// 99. 99-sda-main-macos (`Main.dc.html`: 1440x900, macOS, Dark, expanded rail 252)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 100.05)
		feed_changes_uncommitted(view)
		view.dirty = true

		base := "99-sda-main-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 100.20)
		// Canvas: `Main.dc.html` + `Rail.dc.html` + `WindowActions.dc.html`
		// tb_h=38, rail=252, first_tab=(252, 38-32=6), +=252+64+2=318, acct_x1=1440-6=1434
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "Main.dc.html",
			tb_h = 38.0, rail_w = 252.0, check_tabs = true,
			first_tab_x0 = 252.0, first_tab_y0 = 6.0, add_btn_x0 = 318.0,
			acct_x1 = 1434.0, collapsed_rail = false, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 99/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 100. 100-sda-win-main (`WinMain.dc.html` / `Main.dc.html` Windows: 1440x900, Dark, tb=48, right=146)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true

		base := "100-sda-win-main"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 101.20)
		// Canvas: `WinMain.dc.html` + `WinShell.dc.html` + `Rail.dc.html` + `WindowActions.dc.html`
		// tb_h=48, rail=252, first_tab=(252, 48-32=16), +=252+64+2=318, acct_x1=1440-146=1294
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinMain.dc.html",
			tb_h = 48.0, rail_w = 252.0, check_tabs = true,
			first_tab_x0 = 252.0, first_tab_y0 = 16.0, add_btn_x0 = 318.0,
			acct_x1 = 1294.0, collapsed_rail = false, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 100/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 101. 101-sda-coding-compact-macos (`CodingCompact.dc.html`: 1440x900, macOS, collapsed rail 48, first tab +28 -> 76)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = true)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 102.05)
		feed_files_root_and_text(view)
		view.dirty = true

		base := "101-sda-coding-compact-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 102.20)
		// Canvas: `CodingCompact.dc.html` + `RailCompact.dc.html`
		// tb_h=38, rail=48, first_tab=(48+28=76, 6), +=76+64+2=142, acct_x1=1434
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "CodingCompact.dc.html",
			tb_h = 38.0, rail_w = 48.0, check_tabs = true,
			first_tab_x0 = 76.0, first_tab_y0 = 6.0, add_btn_x0 = 142.0,
			acct_x1 = 1434.0, collapsed_rail = true, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 101/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 102. 102-sda-win-coding-compact (`WinCodingCompact.dc.html`: 1440x900, Windows, collapsed rail 48, first tab flush 48)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = true)
		view.dirty = true

		base := "102-sda-win-coding-compact"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 103.20)
		// Canvas: `WinCodingCompact.dc.html` + `RailCompact.dc.html`
		// tb_h=48, rail=48, first_tab=(48+0=48, 16), +=48+64+2=114, acct_x1=1294
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinCodingCompact.dc.html",
			tb_h = 48.0, rail_w = 48.0, check_tabs = true,
			first_tab_x0 = 48.0, first_tab_y0 = 16.0, add_btn_x0 = 114.0,
			acct_x1 = 1294.0, collapsed_rail = true, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 102/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 103. 103-sda-inbox-macos (`Inbox.dc.html`: 1440x900, macOS, expanded rail 252, non-tab header + subtitle)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		if len(view.store.inbox_waiting) > 0 {
			ui.shell_set_inbox_selected_id(&view.shell, view.store.inbox_waiting[0].id)
		}
		view.dirty = true

		base := "103-sda-inbox-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 104.20)
		// Canvas: `Inbox.dc.html` + `Rail.dc.html` + `WindowActions.dc.html`
		// tb_h=38, rail=252, Inbox title at x0=252+12=264, acct_x1=1434
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "Inbox.dc.html",
			tb_h = 38.0, rail_w = 252.0, check_tabs = false,
			acct_x1 = 1434.0, collapsed_rail = false, expect_user_name = true,
		})
		tbox := vr_find_box(view, "##tb_page_title")
		sbox := vr_find_box(view, "##tb_page_subtitle")
		if tbox == nil || sbox == nil || abs(tbox.rect.x0 - 264.0) > 1.0 {
			geo_ok = false
		}
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 103/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 104. 104-sda-win-inbox (`WinInbox.dc.html`: 1440x900, Windows, tb=48, right=146)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		view.dirty = true

		base := "104-sda-win-inbox"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 105.20)
		// Canvas: `WinInbox.dc.html` + `WinShell.dc.html`
		// tb_h=48, rail=252, Inbox title at x0=252+12=264, acct_x1=1294
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinInbox.dc.html",
			tb_h = 48.0, rail_w = 252.0, check_tabs = false,
			acct_x1 = 1294.0, collapsed_rail = false, expect_user_name = true,
		})
		tbox := vr_find_box(view, "##tb_page_title")
		sbox := vr_find_box(view, "##tb_page_subtitle")
		if tbox == nil || sbox == nil || abs(tbox.rect.x0 - 264.0) > 1.0 {
			geo_ok = false
		}
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 104/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 105. 105-sda-menus-macos (`Menus.dc.html`: 1440x900, macOS, collapsed rail 48, frosted cascading menu)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = true)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 106.00)
		ui.menu_open_quick(&view.shell.menu, ui.Vec2{286, 138}, 1440, 900, 106.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n, false)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Theme, 1440, 900, 106.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "105-sda-menus-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 106.25)
		// Canvas: `Menus.dc.html` + `RailCompact.dc.html`
		// tb_h=38, rail=48, first_tab=(76, 6), +=142, acct_x1=1434
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "Menus.dc.html",
			tb_h = 38.0, rail_w = 48.0, check_tabs = true,
			first_tab_x0 = 76.0, first_tab_y0 = 6.0, add_btn_x0 = 142.0,
			acct_x1 = 1434.0, collapsed_rail = true, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.menu.open && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 105/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 106. 106-sda-win-menus (`WinMenus.dc.html`: 1440x900, Windows, collapsed rail 48, frosted cascading menu)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = true)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 107.00)
		ui.menu_open_quick(&view.shell.menu, ui.Vec2{286, 148}, 1440, 900, 107.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n, false)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Theme, 1440, 900, 107.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "106-sda-win-menus"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 107.25)
		// Canvas: `WinMenus.dc.html` + `RailCompact.dc.html`
		// tb_h=48, rail=48, first_tab=(48, 16), +=114, acct_x1=1294
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinMenus.dc.html",
			tb_h = 48.0, rail_w = 48.0, check_tabs = true,
			first_tab_x0 = 48.0, first_tab_y0 = 16.0, add_btn_x0 = 114.0,
			acct_x1 = 1294.0, collapsed_rail = true, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && view.shell.menu.open && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 106/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 107. 107-sda-win-light (`WinLight.dc.html`: 1440x900, Windows, Default Light, expanded rail 252)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":false}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"light"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true

		base := "107-sda-win-light"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 108.20)
		// Canvas: `WinLight.dc.html` + `Main.dc.html` + `WinShell.dc.html`
		// tb_h=48, rail=252, first_tab=(252, 16), +=318, acct_x1=1294
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinLight.dc.html",
			tb_h = 48.0, rail_w = 252.0, check_tabs = true,
			first_tab_x0 = 252.0, first_tab_y0 = 16.0, add_btn_x0 = 318.0,
			acct_x1 = 1294.0, collapsed_rail = false, expect_user_name = true,
		})
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), LIGHT_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && !view.shell.theme.is_dark && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 107/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 108. 108-sda-coding-add-view-macos (`CodingAddView.dc.html` + `AddViewMenu.dc.html`: 200dp, no search, unopened only)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 109.00)
		add1 := vr_find_box(view, "##pane_add_1")
		anchor := add1 != nil ? ui.Vec2{add1.rect.x0, add1.rect.y1 + 4.0} : ui.Vec2{1098.0, 39.0}
		ui.menu_open_add_view(&view.shell.menu, anchor, 1440, 900, 109.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n, 1)
		view.dirty = true

		base := "108-sda-coding-add-view-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 109.25)
		// Canvas: `CodingAddView.dc.html` + `AddViewMenu.dc.html`
		// tb_h=38, rail=252, first_tab=(252, 6), +=318, acct_x1=1434, menu width=200, 2 unopened views
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "CodingAddView.dc.html",
			tb_h = 38.0, rail_w = 252.0, check_tabs = true,
			first_tab_x0 = 252.0, first_tab_y0 = 6.0, add_btn_x0 = 318.0,
			acct_x1 = 1434.0, collapsed_rail = false, expect_user_name = true,
		})
		menu_ok := view.shell.menu.open && !view.shell.menu.show_search &&
			abs(ui.rect_w(view.shell.menu.levels[0].rect) - 200.0) <= 1.0 &&
			len(view.shell.menu.levels[0].items) == 2
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && menu_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 108/109] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// 109. 109-sda-win-fullscreen (Windows fullscreen: titlebar_h=0 -> 48dp fallback, no caption inset -> acct_x1=1434, empty userName -> User icon)
	// =========================================================================
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":0,"h":0},"insets":{"top":0,"right":0,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		send_stream_frame(view, `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Pi Roam · ClickPM","rootWorkspace":"ws_clickpm"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true

		base := "109-sda-win-fullscreen"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 110.20)
		// Canvas / SD-A A1+A2: Windows fullscreen (titlebar_h=0) keeps 48dp height, drops 146dp caption reserve -> acct_x1=1434,
		// empty userName renders 26x26 User icon (no name box).
		geo_ok := vr_check_sda_geo(view, sr.name, Sda_Geo_Expect{
			canvas_source = "WinShell.dc.html (fullscreen)",
			tb_h = 48.0, rail_w = 252.0, check_tabs = true,
			first_tab_x0 = 252.0, first_tab_y0 = 16.0, add_btn_x0 = 318.0,
			acct_x1 = 1434.0, collapsed_rail = false, expect_user_name = false,
		})
		no_name_ok := vr_find_box(view, "##tb_acct_name") == nil && vr_find_box(view, "##tb_acct_avatar") == nil
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && geo_ok && no_name_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 109/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// SD-B Visual Review Scenarios (110–119)
	// =========================================================================
	// Restore user name for SD-B scenarios
	send_stream_frame(view, `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Pi Roam · ClickPM","rootWorkspace":"ws_clickpm","userName":"Alice"}`)

	// 110. 110-sdb-rail-archive-expanded (B1: Expanded Archive with real archived rows + View all in Classic)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		send_sub_snap(view, .Sessions_List, `{"kind":"snap","subId":"$SUB","topic":"sessions.list","data":{"projects":[{"id":"p_glass","name":"pi-roam-odin","archived":false}],"rows":[{"id":"ses_deploy","title":"Deploy visual review","projectId":"p_glass","projectName":"pi-roam-odin","pinned":true,"archived":false,"run":"idle","updatedAt":1776000500000},{"id":"ses_proto","title":"Protocol schema sync","projectId":"p_glass","projectName":"pi-roam-odin","pinned":false,"archived":false,"run":"idle","updatedAt":1776000400000},{"id":"ses_arch_1","title":"Old WebGPU probe notes","pinned":false,"archived":true,"run":"idle","updatedAt":1775950000000},{"id":"ses_arch_2","title":"Prototype layout spikes","pinned":false,"archived":true,"run":"idle","updatedAt":1775860000000}]}}`)
		view.shell.archive_expanded = true
		view.dirty = true

		base := "110-sdb-rail-archive-expanded"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 111.20)
		arch_ok := vr_find_box(view, "##rail_arch_item_2") != nil && vr_find_box(view, "##rail_arch_item_3") != nil && vr_find_box(view, "##rail_arch_classic") != nil
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && arch_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 110/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		view.shell.archive_expanded = false
	}

	// 111. 111-sdb-win-1000x800-split (B2: Windows 1000x800, expanded rail, two panes side-by-side)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":854,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1000, 800, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true

		base := "111-sdb-win-1000x800-split"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 112.20)
		vp := ui.shell_panes_visible(&view.shell, &view.store)
		acct := vr_find_box(view, "##tb_acct_btn")
		win_ok := vp.show_two && acct != nil && acct.rect.x1 <= 1000.0 - 146.0 + 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && win_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 111/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 112. 112-sdb-win-480x600 (B2: Windows 480x600 narrow window, forced mini rail, unclipped tabs & right controls)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":334,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 480, 600, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true

		base := "112-sdb-win-480x600"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 113.20)
		acct := vr_find_box(view, "##tb_acct_btn")
		cls := vr_find_box(view, "##tb_engine_classic")
		n_ok := acct != nil && cls != nil && acct.rect.x1 <= 480.0 - 146.0 + 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && n_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 112/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 113. 113-sdb-mac-480x600-toolbar329 (B2: macOS 480x600 with 329dp native toolbar -> Classic-only + Row-2 tabs)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":329,"y":0,"w":151,"h":52},"insets":{"top":52,"right":0,"bottom":0,"left":78},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 480, 600, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.shell.panes.active_group = 0
		view.dirty = true

		base := "113-sdb-mac-480x600-toolbar329"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 114.20)
		acct := vr_find_box(view, "##tb_acct_btn")
		cls := vr_find_box(view, "##tb_engine_classic")
		m_ok := acct != nil && cls != nil && cls.rect.x0 >= 328.0 && acct.rect.x1 <= 480.0 - 6.0 + 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && m_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 113/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 114. 114-sdb-account-keys-macos (B9: Account -> Shortcuts on macOS)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1204,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1280, 840, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app&~account=1"}`)
		view.shell.account_section = .Shortcuts
		view.shell.modal_open_time_s = 115.0
		view.dirty = true

		base := "114-sdb-account-keys-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 115.25)
		k_ok := view.store.route_kind == .Account_Modal && vr_find_box(view, "##akg_c_0") != nil && vr_find_box(view, "##akg_c_1") != nil && vr_find_box(view, "##akg_c_2") != nil
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && k_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 114/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 115. 115-sdb-account-keys-windows (B9: Account -> Shortcuts on Windows)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1134,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1280, 840, 1.0)
		view.shell.account_section = .Shortcuts
		view.shell.modal_open_time_s = 116.0
		view.dirty = true

		base := "115-sdb-account-keys-windows"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 116.25)
		k_ok := view.store.route_kind == .Account_Modal && vr_find_box(view, "##akg_c_0") != nil && vr_find_box(view, "##akg_c_2") != nil
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && k_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 115/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 116. 116-sdb-account-preferences-backdrop (B10: Account -> Preferences with Backdrop Material visible)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1204,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1280, 840, 1.0)
		view.shell.account_section = .Preferences
		view.shell.modal_open_time_s = 117.0
		view.dirty = true

		base := "116-sdb-account-preferences-backdrop"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 117.25)
		p_ok := view.store.route_kind == .Account_Modal && vr_find_box(view, "##app_bd_row") != nil && vr_find_box(view, "##app_bd_2") != nil
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && p_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 116/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 117. 117-sdb-context-menu-macos (B6/B7: Context menu with macOS shortcut labels + Split submenu expanded)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1204,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1280, 800, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 118.00)
		_ = send_pointer(view, 1, 2, 720, 260, 118.02)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1280, 800, 118.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "117-sdb-context-menu-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 118.25)
		m_ok := view.shell.menu.open && view.shell.menu.levels[1].open
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && m_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 117/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		_ = ui.menu_close(&view.shell.menu)
	}

	// 118. 118-sdb-context-menu-windows (B6/B7: Context menu with Windows shortcut labels + Split submenu expanded)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1134,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1280, 800, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 119.00)
		_ = send_pointer(view, 1, 2, 720, 260, 119.02)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1280, 800, 119.02, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "118-sdb-context-menu-windows"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 119.25)
		m_ok := view.shell.menu.open && view.shell.menu.levels[1].open
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && m_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 118/119] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		_ = ui.menu_close(&view.shell.menu)
	}

	// 119. 119-sdb-settings-narrow-480x360 (B3: Settings modal at 480x360 with compact icon nav & close inside window)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":334,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 480, 360, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_clickpm/settings"}`)
		view.shell.settings_section = .Providers
		view.shell.modal_open_time_s = 120.0
		view.dirty = true

		base := "119-sdb-settings-narrow-480x360"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 120.25)
		sc := vr_find_box(view, "##set_close")
		s_ok := view.store.route_kind == .Settings_Center && sc != nil && sc.rect.x1 <= 480.0 && sc.rect.y1 <= 360.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && s_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		fmt.printf("[%s 119/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// SD-C Visual Review Scenarios (120–129): 4-way split, menus, modals, Inbox
	// =========================================================================

	// 120. 120-sdc-3panes-macos (C6: 3 groups — Chat left, Changes top-right, Files bottom-right, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 121.00)
		feed_changes_uncommitted(view)
		feed_files_root_and_text(view)
		m := ui.shell_pane_layout_metrics(&view.shell, &view.store)
		split_ok := ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.dirty = true

		base := "120-sdc-3panes-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 121.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && split_ok && ui.panes_group_count(&view.shell.panes) == 3 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 120/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 121. 121-sdc-3panes-windows (C6: 3 groups — Chat left, Changes top-right, Files bottom-right, Windows 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 122.00)
		feed_changes_uncommitted(view)
		feed_files_root_and_text(view)
		m := ui.shell_pane_layout_metrics(&view.shell, &view.store)
		split_ok := ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.dirty = true

		base := "121-sdc-3panes-windows"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 122.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && split_ok && ui.panes_group_count(&view.shell.panes) == 3 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 121/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 122. 122-sdc-4panes-macos (C6: 4 groups — 2x2 grid: Chat/Terminals left, Changes/Files right, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = false)
		ui.panes_set_two_columns(&view.shell.panes, {.Chat, .Terminals}, .Terminals, {.Changes, .Files}, .Files, 0.48, 0)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 123.00)
		m := ui.shell_pane_layout_metrics(&view.shell, &view.store)
		s1 := ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.shell.panes.active_group = 1
		s2 := ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.dirty = true

		base := "122-sdc-4panes-macos"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 123.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && s1 && s2 && ui.panes_group_count(&view.shell.panes) == 4 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 122/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 123. 123-sdc-chat-vertical-split (C6: Chat top, Changes bottom — vertical root split, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		ui.panes_set_single_group(&view.shell.panes, {.Chat, .Changes}, .Changes)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 124.00)
		m := ui.shell_pane_layout_metrics(&view.shell, &view.store)
		split_ok := ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.dirty = true

		base := "123-sdc-chat-vertical-split"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 124.20)
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && split_ok && ui.panes_group_count(&view.shell.panes) == 2 && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 123/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 124. 124-sdc-split-menu-enabled (C7: Context menu -> Split pane submenu enabled on multi-tab group)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 125.00)
		pod1 := vr_find_box(view, "##pane_pod_1")
		rx := pod1 != nil ? (pod1.rect.x0 + 120.0) : 920.0
		_ = send_pointer(view, 1, 2, rx, 260, 125.02)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, 125.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "124-sdc-split-menu-enabled"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 125.25)
		en_ok := view.shell.menu.open && view.shell.menu.levels[1].open && len(view.shell.menu.levels[1].items) >= 4 && !view.shell.menu.levels[1].items[0].disabled
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && en_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 124/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		_ = ui.menu_close(&view.shell.menu)
	}

	// 125. 125-sdc-split-menu-disabled (C7: Context menu -> Split pane submenu dimmed/disabled on 1-tab Chat group)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 126.00)
		pod0 := vr_find_box(view, "##pane_pod_0")
		rx := pod0 != nil ? (pod0.rect.x0 + 160.0) : 420.0
		_ = send_pointer(view, 1, 2, rx, 260, 126.02)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Split, 1440, 900, 126.04, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "125-sdc-split-menu-disabled"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 126.25)
		dis_ok := view.shell.menu.open && view.shell.menu.levels[1].open && len(view.shell.menu.levels[1].items) >= 4 && view.shell.menu.levels[1].items[0].disabled
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && dis_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 125/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		_ = ui.menu_close(&view.shell.menu)
	}

	// 126. 126-sdc-move-menu (C7: Context menu -> Move to submenu on bottom-right pane showing Left & Up neighbours)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Files, collapsed = false)
		view.shell.panes.active_group = 1
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 127.00)
		m := ui.shell_pane_layout_metrics(&view.shell, &view.store)
		_ = ui.panes_split_active(&view.shell.panes, .Bottom, m)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 127.02)
		ag := view.shell.panes.active_group
		poda := vr_find_box(view, fmt.tprintf("##pane_pod_%d", ag))
		rx := poda != nil ? (poda.rect.x0 + 120.0) : 920.0
		ry := poda != nil ? (poda.rect.y0 + 80.0) : 560.0
		_ = send_pointer(view, 1, 2, rx, ry, 127.04)
		_ = ui.menu_expand_submenu(&view.shell.menu, 0, .Sub_Move, 1440, 900, 127.06, view.shell.theme.id, view.shell.backdrop, view.shell.rail_collapsed, &view.shell.catalog, &view.shell.i18n)
		view.dirty = true

		base := "126-sdc-move-menu"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 127.25)
		mv_ok := view.shell.menu.open && view.shell.menu.levels[1].open && len(view.shell.menu.levels[1].items) == 2
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && mv_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 126/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		_ = ui.menu_close(&view.shell.menu)
	}

	// 127. 127-sdc-account-shortcuts (C8: Account 1000x676 modal, 212 nav, 32dp avatar, 40dp shortcut rows)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app&~account=1"}`)
		view.shell.account_section = .Shortcuts
		view.shell.modal_open_time_s = 128.0
		view.dirty = true

		base := "127-sdc-account-shortcuts"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 128.25)
		dlg := vr_find_box(view, "###UI__AccountModal")
		nav := vr_find_box(view, "##acc_nav")
		c8_ok := dlg != nil && nav != nil && abs(ui.rect_w(dlg.rect) - 1000.0) <= 1.0 && abs(ui.rect_h(dlg.rect) - 676.0) <= 1.0 && abs(ui.rect_w(nav.rect) - 212.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && c8_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 127/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 128. 128-sdc-account-preferences (C8: Account 1000x676 modal -> Preferences 64dp theme cards, Backdrop & Language cards)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.account_section = .Preferences
		view.shell.modal_open_time_s = 129.0
		view.dirty = true

		base := "128-sdc-account-preferences"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 129.25)
		prev0 := vr_find_box(view, "##acc_fprev_0")
		ldd := vr_find_box(view, "##acc_lang_dd")
		p_ok := prev0 != nil && ldd != nil && abs(ui.rect_h(prev0.rect) - 64.0) <= 1.0 && abs(ui.rect_w(ldd.rect) - 172.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && p_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 128/129] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 129. 129-sdc-inbox-452 (C9: Inbox 1440x900 with 452dp left column, 36dp tabs, 44dp detail header)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		if len(view.store.inbox_waiting) > 0 {
			ui.shell_set_inbox_selected_id(&view.shell, view.store.inbox_waiting[0].id)
		}
		view.dirty = true

		base := "129-sdc-inbox-452"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 130.20)
		inb_l := vr_find_box(view, "##inbox_left_pod")
		inb_ok := inb_l != nil && abs(ui.rect_w(inb_l.rect) - 452.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && inb_ok && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 129/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// SD-D Visual Review Scenarios (130..143, EN + zh-Hans):
	// Settings Providers, Home, Start, Plugins pending, Inbox detail/history,
	// Session Info single-pane, Terminals list, Windows Home/Plugins/Inbox,
	// and narrow 480x600 Home/Plugins/Inbox overflow checks.
	// =========================================================================

	sdd_settings_providers_json := `{"kind":"snap","subId":"$SUB","topic":"settings.overview","data":{"pendingApply":2,"providers":[{"id":"prov_anth","name":"Anthropic","modelsCount":3,"status":"signedIn"},{"id":"prov_oai","name":"OpenAI","modelsCount":4,"status":"signInAgain"},{"id":"prov_goog","name":"Google","modelsCount":2,"status":"signedIn"}],"plugins":[{"id":"clickpm.odin","title":"Pi Odin Remastered","source":"yours","enabled":true,"pending":true,"state":"changed"},{"id":"acme.telemetry","title":"Telemetry Bridge","source":"yours","enabled":false,"pending":true,"state":"turning_off"},{"id":"earendil.coding","title":"Coding App","source":"builtin","enabled":true,"state":"loaded","locked":true},{"id":"earendil.home","title":"Home Launcher","source":"builtin","enabled":true,"state":"loaded"}]}}`
	sdd_home_things_json := `{"kind":"snap","subId":"$SUB","topic":"home.overview","data":{"globalThings":[{"id":"gt1","kind":"doc","title":"Glass spec.md","status":"available"},{"id":"gt2","kind":"canvas","title":"Menu flow","status":"available"},{"id":"gt3","kind":"widget","title":"Frame budget","status":"available"}]}}`

	// 130. 130-sdd-settings-providers (D2/D3: Settings -> Model Providers with real data, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Changes, collapsed = false)
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_root/settings"}`)
		view.shell.settings_section = .Providers
		view.shell.modal_open_time_s = 131.0
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 131.02)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "130-sdd-settings-providers"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 131.25)
		dlg := vr_find_box(view, "###UI__SettingsDialog")
		card := vr_find_box(view, "##set_prov##list")
		ok_g := dlg != nil && card != nil && abs(dlg.rect.y0 - 112.0) <= 1.0 && abs(card.rect.y0 - 202.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 130/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 131. 131-sdd-home (D5: Home with vector ROAM wordmark, Global things & Model Providers, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 132.02)
		send_sub_snap(view, .Home_Overview, sdd_home_things_json)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "131-sdd-home"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 132.25)
		hero := vr_find_box(view, "##home_hero")
		lcol := vr_find_box(view, "##home_lcol")
		rcol := vr_find_box(view, "##home_rcol")
		ok_g := hero != nil && lcol != nil && rcol != nil && abs(hero.rect.y0 - 130.0) <= 1.0 && abs(lcol.rect.x0 - 263.0) <= 1.0 && abs(rcol.rect.x0 - 753.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 131/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 132. 132-sdd-start (D6: Start page with bold project name & square gradient Show me around, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/at/w/ws_root/-/~new/p_glass?app=pi.coding.app"}`)
		view.dirty = true

		base := "132-sdd-start"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 133.25)
		logo := vr_find_box(view, "##start_pi_logo")
		ar := vr_find_box(view, "##start_around")
		ok_g := logo != nil && ar != nil && abs(ui.rect_w(logo.rect) - 52.0) <= 1.0 && abs(ui.rect_h(ar.rect) - 32.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 132/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 133. 133-sdd-plugins-pending (D4: Plugins page with pending apply changes bar, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 134.02)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "133-sdd-plugins-pending"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 134.25)
		col := vr_find_box(view, "##plug_col")
		abar := vr_find_box(view, "##plug_apply_bar")
		ok_g := col != nil && abar != nil && abs(col.rect.x0 - 380.0) <= 1.0 && abs(ui.rect_w(col.rect) - 680.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 133/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 134. 134-sdd-inbox-detail (D8: Inbox Waiting detail with 584dp centered header, macOS 1440x900)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 135.02)
		send_sub_snap(view, .Inbox_List, s4b_inbox_json)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		view.dirty = true

		base := "134-sdd-inbox-detail"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 135.25)
		dhdr := vr_find_box(view, "##inb_rc_req_s4b_radio_dhdr")
		ok_g := dhdr != nil && abs(dhdr.rect.x0 - 780.0) <= 1.0 && abs(ui.rect_w(dhdr.rect) - 584.0) <= 1.0 && abs(dhdr.rect.y0 - 104.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 134/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 135. 135-sdd-inbox-history (D8: Inbox History tab with inline pill+outcome rows & single-row detail header, macOS 1440x900)
	{
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "h_s4b_ans")
		view.dirty = true

		base := "135-sdd-inbox-history"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 136.25)
		hdhdr := vr_find_box(view, "##inb_h_h_s4b_ans_dhdr")
		ok_g := hdhdr != nil && abs(hdhdr.rect.x0 - 780.0) <= 1.0 && abs(ui.rect_w(hdhdr.rect) - 584.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 135/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		view.shell.inbox_history_tab = false
	}

	// 136. 136-sdd-session-info-full (D7: Session Info single-pane full width with 36dp underline tabs & 860dp centered content)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		ui.panes_set_single_group(&view.shell.panes, {.Chat, .Session_Info}, .Session_Info)
		view.shell.session_info_tab = .Overview
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 137.02)
		feed_session_info_live(view)
		view.dirty = true

		base := "136-sdd-session-info-full"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 137.25)
		sihdr := vr_find_box(view, "##si_hdr_0")
		inner := vr_find_box(view, "##si_ov_inner_0")
		ok_g := sihdr != nil && inner != nil && abs(ui.rect_h(sihdr.rect) - 36.0) <= 1.0 && abs(inner.rect.x0 - 413.0) <= 1.0 && abs(ui.rect_w(inner.rect) - 860.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 136/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 137. 137-sdd-terminals-list (D9/D10: Coding split with Terminals 156dp list, 40dp rows & Square_Terminal icons)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":1364,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		sda_reset_coding_split(view, .Terminals, collapsed = false)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 138.02)
		feed_terminals_list(view)
		view.dirty = true

		base := "137-sdd-terminals-list"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 138.25)
		tlist := vr_find_box(view, "##term_list_1")
		r0 := vr_find_box(view, "##tm_r_1_0")
		ok_g := tlist != nil && r0 != nil && abs(ui.rect_w(tlist.rect) - 156.0) <= 1.0 && abs(ui.rect_h(r0.rect) - 40.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 137/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 138. 138-sdd-win-home (D5: Windows 1440x900 Home page with 48dp titlebar)
	{
		send_page_msg(view, `{"type":"host","platform":"windows","backdrop":"mica","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":0,"y":0,"w":1294,"h":48},"insets":{"top":0,"right":146,"bottom":0,"left":0},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1440, 900, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 139.02)
		send_sub_snap(view, .Home_Overview, sdd_home_things_json)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "138-sdd-win-home"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 139.25)
		hero := vr_find_box(view, "##home_hero")
		ok_g := hero != nil && abs(hero.rect.y0 - 140.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 138/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 139. 139-sdd-win-plugins (D4: Windows 1440x900 Plugins page with pending apply)
	{
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 140.02)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "139-sdd-win-plugins"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 140.25)
		hdr := vr_find_box(view, "##plug_hdr")
		ok_g := hdr != nil && abs(hdr.rect.y0 - 70.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 139/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 140. 140-sdd-win-inbox-detail (D8: Windows 1440x900 Inbox detail with 48dp titlebar)
	{
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 141.02)
		send_sub_snap(view, .Inbox_List, s4b_inbox_json)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		view.dirty = true

		base := "140-sdd-win-inbox-detail"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 141.25)
		dhdr := vr_find_box(view, "##inb_rc_req_s4b_radio_dhdr")
		ok_g := dhdr != nil && abs(dhdr.rect.x0 - 780.0) <= 1.0 && abs(dhdr.rect.y0 - 114.0) <= 1.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 140/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 141. 141-sdd-narrow-home (D5/D11: Narrow 480x600 Home page, zero horizontal overflow)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":404,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 480, 600, 1.0)
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.home.app"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 142.02)
		send_sub_snap(view, .Home_Overview, sdd_home_things_json)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "141-sdd-narrow-home"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 142.25)
		lcol := vr_find_box(view, "##home_lcol")
		rcol := vr_find_box(view, "##home_rcol")
		ok_g := lcol != nil && rcol != nil && lcol.rect.x1 <= 480.5 && rcol.rect.x1 <= 480.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 141/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 142. 142-sdd-narrow-plugins (D4/D11: Narrow 480x600 Plugins page, zero horizontal overflow)
	{
		send_page_msg(view, `{"type":"route","entry":"/?app=pi.chrome.plugins"}`)
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 143.02)
		send_sub_snap(view, .Settings_Overview, sdd_settings_providers_json)
		view.dirty = true

		base := "142-sdd-narrow-plugins"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 143.25)
		col := vr_find_box(view, "##plug_col")
		sw := vr_find_box(view, "##plug_sw_clickpm.odin")
		ok_g := col != nil && sw != nil && col.rect.x1 <= 480.5 && sw.rect.x1 <= col.rect.x1 - 11.0
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 142/143] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 143. 143-sdd-narrow-inbox (D8/D11: Narrow 480x600 Inbox detail, zero horizontal overflow)
	{
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 144.02)
		send_sub_snap(view, .Inbox_List, s4b_inbox_json)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		view.dirty = true

		base := "143-sdd-narrow-inbox"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 144.25)
		rpod := vr_find_box(view, "##inbox_right_pod")
		dhdr := vr_find_box(view, "##inb_rc_req_s4b_radio_dhdr")
		ok_g := rpod != nil && dhdr != nil && rpod.rect.x1 <= 480.5 && dhdr.rect.x1 <= rpod.rect.x1 + 0.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 143/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// =========================================================================
	// SD-E Visual Review Scenarios (144..148):
	// Inbox Waiting detail at 640 / 760 / 900w, Inbox History at 760w,
	// and Session Info in a 300dp pane.
	// =========================================================================

	// 144. 144-sde-inbox-detail-640 (E2/E6: Inbox Waiting detail at 640w, auto-collapsed rail, wrapped status pill, full link)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":564,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 640, 800, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		view.shell.inbox_history_tab = false
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 145.02)
		send_sub_snap(view, .Inbox_List, s4b_inbox_json)
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_elev")
		view.dirty = true

		base := "144-sde-inbox-detail-640"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 145.25)
		rpod := vr_find_box(view, "##inbox_right_pod")
		lnk := vr_find_box(view, "##inb_rc_req_s4b_elev_open_sess")
		pill := vr_find_box(view, "##inb_rc_req_s4b_elev_pstat")
		ok_g := rpod != nil && lnk != nil && pill != nil && ui.rect_w(rpod.rect) >= 220.0 && lnk.rect.x1 <= rpod.rect.x1 + 0.5 && pill.rect.x1 <= rpod.rect.x1 + 0.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 144/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 145. 145-sde-inbox-detail-760 (E2/E6: Inbox Waiting detail at 760w, expanded rail, narrow detail header)
	{
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":684,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		pi.pi_odin_view_resize(view, 760, 800, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		view.shell.inbox_history_tab = false
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_elev")
		view.dirty = true

		base := "145-sde-inbox-detail-760"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 146.25)
		rpod := vr_find_box(view, "##inbox_right_pod")
		lnk := vr_find_box(view, "##inb_rc_req_s4b_elev_open_sess")
		pill := vr_find_box(view, "##inb_rc_req_s4b_elev_pstat")
		ok_g := rpod != nil && lnk != nil && pill != nil && ui.rect_w(rpod.rect) >= 220.0 && lnk.rect.x1 <= rpod.rect.x1 + 0.5 && pill.rect.x1 <= rpod.rect.x1 + 0.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 145/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 146. 146-sde-inbox-detail-900 (E2/E6: Inbox Waiting detail at 900w, expanded rail, full link)
	{
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":824,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		pi.pi_odin_view_resize(view, 900, 800, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		view.shell.inbox_history_tab = false
		ui.shell_set_inbox_selected_id(&view.shell, "req_s4b_radio")
		view.dirty = true

		base := "146-sde-inbox-detail-900"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 147.25)
		rpod := vr_find_box(view, "##inbox_right_pod")
		lnk := vr_find_box(view, "##inb_rc_req_s4b_radio_open_sess")
		pill := vr_find_box(view, "##inb_rc_req_s4b_radio_pstat")
		ok_g := rpod != nil && lnk != nil && pill != nil && ui.rect_w(rpod.rect) >= 220.0 && lnk.rect.x1 <= rpod.rect.x1 + 0.5 && pill.rect.x1 <= rpod.rect.x1 + 0.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 146/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	// 147. 147-sde-inbox-history-760 (E2/E6/E7: Inbox History at 760w with history why line & zap icon)
	{
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":684,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		pi.pi_odin_view_resize(view, 760, 800, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		view.shell.inbox_history_tab = true
		ui.shell_set_inbox_selected_id(&view.shell, "h_s4b_app")
		view.dirty = true

		base := "147-sde-inbox-history-760"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 148.25)
		rpod := vr_find_box(view, "##inbox_right_pod")
		lnk := vr_find_box(view, "##inb_h_h_s4b_app_open_sess")
		hwhy := vr_find_box(view, "##inb_hsum_1")
		ok_g := rpod != nil && lnk != nil && hwhy != nil && ui.rect_w(rpod.rect) >= 220.0 && lnk.rect.x1 <= rpod.rect.x1 + 0.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 147/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
		view.shell.inbox_history_tab = false
	}

	// 148. 148-sde-session-info-300 (E5/E9: Session Info in a 300dp pane, compact header & 16dp content padding)
	{
		send_page_msg(view, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
		send_page_msg(view, `{"type":"areas","titlebar":{"x":76,"y":0,"w":924,"h":38},"insets":{"top":0,"right":0,"bottom":0,"left":76},"dpr":1.0}`)
		send_page_msg(view, `{"type":"theme","resolved":"dark"}`)
		pi.pi_odin_view_resize(view, 1000, 760, 1.0)
		view.shell.rail_collapsed = false
		view.shell.rail_width = ui.RAIL_DEFAULT_W_DP
		send_page_msg(view, `{"type":"route","entry":"/at/w/ses_deploy?app=pi.coding.app"}`)
		// area = 1000 - 252 - 6 = 742, gap = 6 -> left + right = 736; left = 436, right = 300 (ratio = 436/736 = 0.5924)
		ui.panes_set_two_columns(&view.shell.panes, {.Chat}, .Chat, {.Session_Info}, .Session_Info, 436.0 / 736.0, 1)
		view.shell.session_info_tab = .Overview
		view.dirty = true
		_ = pi.pi_odin_view_frame(view, 149.02)
		feed_session_info_live(view)
		view.dirty = true

		base := "148-sde-session-info-300"
		sr := Scenario_Report{name = scenario_name(base, lang_tag)}
		record_common(&sr, view, hc, 149.25)
		pod := vr_find_box(view, "##pane_pod_1")
		hdr := vr_find_box(view, "##si_hdr_1")
		cl := vr_find_box(view, "##si_cl_1")
		ok_g := pod != nil && hdr != nil && cl != nil && abs(ui.rect_w(pod.rect) - 300.0) <= 1.0 && cl.rect.x1 <= hdr.rect.x1 - 7.5
		path, w, h, ms, ok := capture_and_save_png(view, out_dir, scenario_png(base, lang_tag), DARK_BACKDROP, rgba_scratch)
		sr.file = path; sr.width_px = w; sr.height_px = h; sr.render_ms = ms
		sr.assertions_passed = ok && ok_g && view.shell.ui.key_conflicts_this_frame == 0 && !sr.idle_frame_returned
		if !sr.assertions_passed do all_passed = false
		append(reports, sr)
		if len(sr.file) > 0 do fmt.printf("[%s 148/148] %s (%dx%d, %.1fms, ok=%v)\n", lang_tag, sr.name, w, h, ms, sr.assertions_passed)
	}

	return all_passed
}

main :: proc() {
	out_dir := ".artifacts/visual-review"
	args := os.args
	defer delete(g_only_filters)
	for i := 1; i < len(args); i += 1 {
		if args[i] == "--out" && i + 1 < len(args) {
			out_dir = args[i + 1]
			i += 1
		} else if args[i] == "--only" && i + 1 < len(args) {
			for part in strings.split(args[i + 1], ",", context.temp_allocator) {
				trimmed := strings.trim_space(part)
				if len(trimmed) > 0 {
					append(&g_only_filters, trimmed)
				}
			}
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

	reports := make([dynamic]Scenario_Report)
	defer {
		for &sr in reports {
			delete(sr.name)
			delete(sr.file)
			delete(sr.titlebar_controls)
		}
		delete(reports)
	}
	rgba_scratch := make([dynamic]u8)
	defer delete(rgba_scratch)

	en_ok := run_locale_suite(eng, &hc, out_dir, "en", .En, &reports, &rgba_scratch)
	zh_ok := run_locale_suite(eng, &hc, out_dir, "zh-Hans", .Zh_Hans, &reports, &rgba_scratch)
	all_passed := en_ok && zh_ok

	// When `--only` is specified, keep only matched (captured) scenarios in `report.json` and exit status.
	filtered_reports := make([dynamic]Scenario_Report)
	defer delete(filtered_reports)
	if len(g_only_filters) > 0 {
		all_passed = true
		for sr in reports {
			if len(sr.file) > 0 {
				append(&filtered_reports, sr)
				if !sr.assertions_passed do all_passed = false
			}
		}
		if len(filtered_reports) == 0 {
			fmt.eprintln("error: --only filter matched 0 scenarios")
			all_passed = false
		}
	} else {
		for sr in reports {
			append(&filtered_reports, sr)
		}
	}

	total_ms := time.duration_milliseconds(time.tick_since(suite_start))
	report_path, _ := filepath.join({out_dir, "report.json"}, context.temp_allocator)
	if !write_json_report(report_path, filtered_reports[:], total_ms, all_passed) {
		fmt.eprintf("error: failed to write report '%s'\n", report_path)
		os.exit(1)
	}

	fmt.printf("\nVisual review complete: %d frames in %.1f ms -> %s (allPassed=%v)\n", len(filtered_reports), total_ms, out_dir, all_passed)
	if !all_passed {
		os.exit(2)
	}
}
