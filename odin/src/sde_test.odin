package pi_odin

import "core:c"
import "core:fmt"
import "core:strings"
import "core:testing"
import gpu "gpu"
import proto "proto"
import ui "ui"
import "vendor:wgpu"

// SD-E Verification Suite (E2, E3, E4, E5, E6, E7, E8, E9, E11):
// - E2: Inbox detail width sweep (480..1440 step 20, Waiting & History, EN & zh-Hans, macOS & Windows),
//       incompressible link, line 1/2 truncation priority, a11y full kind/time preservation, monotonic left_w,
//       right pod >= 220dp, and Inbox-only rail auto-collapse.
// - E3: Invalid JSON warning guard, byte-count-only privacy (no payload leakage), and non-text/empty/unknown exemptions.
// - E4: Font atlas full -> 1 catchup frame -> missing glyphs drawn -> 0 idle frames; single-frame overflow cap;
//       GPU surface texture status classification & retry budget (max 3 retries, reset on success, dirty=false on give-up).
// - E5 & E9: Session Info header fit at 300/340/480/900dp (EN & zh-Hans) and content padding (24/28 vs 16/28).
// - E6, E7, E8: Elevation `.Zap` icon (vs permission `.Shield`), history row `why` line, Home right-column `background` fill.

@(private = "file")
sde_find_box :: proc(v: ^View, key_str: string) -> ^ui.UI_Box {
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
sde_require_box :: proc(t: ^testing.T, v: ^View, id: string, ctx: string) -> (^ui.UI_Box, bool) {
	b := sde_find_box(v, id)
	testing.expectf(t, b != nil, "%s: required box %q not found", ctx, id)
	return b, b != nil
}

@(private = "file")
sde_send_areas :: proc(v: ^View, is_win: bool, w: f32) {
	if is_win {
		tw := max(100, int(w) - 146)
		areas := fmt.tprintf(`{{"type":"areas","titlebar":{{"x":0,"y":0,"w":%d,"h":48}},"insets":{{"top":0,"right":146,"bottom":0,"left":0}},"dpr":1.0}}`, tw)
		pi_odin_view_page_message(v, string_to_str(areas))
	} else {
		tw := max(100, int(w) - 76)
		areas := fmt.tprintf(`{{"type":"areas","titlebar":{{"x":76,"y":0,"w":%d,"h":38}},"insets":{{"top":0,"right":0,"bottom":0,"left":76}},"dpr":1.0}}`, tw)
		pi_odin_view_page_message(v, string_to_str(areas))
	}
}

@(private = "file")
sde_setup_view :: proc(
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
	sde_send_areas(v, is_win, w)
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
sde_teardown :: proc(eng: ^Engine, v: ^View, mock: ^Mock_Host_State) {
	view_destroy(v)
	engine_destroy(eng)
	mock_host_destroy(mock)
	free(mock)
}

// ============================================================================
// E2 + E11: Inbox Detail Width Sweep (480..1440 step 20, Waiting & History,
//           EN & zh-Hans, macOS & Windows), Truncation Priority & Rail Rule
// ============================================================================

@(test)
test_sde_e2_inbox_width_sweep_and_header_invariants :: proc(t: ^testing.T) {
	for is_win in ([?]bool{false, true}) {
		for lang in ([?]ui.Language_Pref{.En, .Zh_Hans}) {
			eng, v, mock := sde_setup_view(is_win, 1440.0, 900.0, lang)
			defer sde_teardown(eng, v, mock)

			pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
			_ = pi_odin_view_frame(v, 0.5)
			inb_sub := proto.store_topic_sub_id(&v.store, .Inbox_List)
			testing.expect(t, len(inb_sub) > 0, "E2: inbox.list must be subscribed")
			inb_snap := strings.concatenate({
				`{"kind":"snap","subId":"`,
				inb_sub,
				`","topic":"inbox.list","data":{"unreadCount":2,"waiting":[`,
				`{"id":"req_1","sessionId":"ses_1","sessionTitle":"Deploy fix & multi-pane audit · pi-roam-odin","kind":"pi.things.elevation","title":"Grant temporary Admin on build-mac.local","why":"macOS signing requires admin access.","asker":"Pi","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563200000},`,
				`{"id":"req_long_asker","sessionId":"ses_1","sessionTitle":"Short session","kind":"pi.things.question","title":"Long requester check","why":"Testing line 1 shrink order.","asker":"ExtremelyLongRequesterNameThatWillOverflowNarrowDetailHeader","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563200000}`,
				`],"history":[`,
				`{"id":"h_1","sessionId":"ses_1","sessionTitle":"Deploy fix & multi-pane audit · pi-roam-odin","kind":"pi.things.elevation","title":"Temporary Admin on build host","why":"Update build cache policy.","outcome":"resolved","by":"Ann","asker":"Pi","anchor":{"session":"ses_1","conversation":"c1","entryId":"e2"},"resolvedAt":1766563100000}`,
				`]}}`,
			}, context.temp_allocator)
			pi_odin_view_transport_recv(v, raw_data(inb_snap), c.size_t(len(inb_snap)), true)
			_ = pi_odin_view_frame(v, 0.6)

			open_lbl := ui.shell_tr(&v.shell, .Inbox_Open_In_Session)
			nat_link_w := v.shell.measure_fn(v.shell.measure_ud, open_lbl, 10.0, false, false)
			testing.expect(t, nat_link_w > 20.0, "E2: natural link width must be positive")

			t_now := 1.0
			for is_hist in ([?]bool{false, true}) {
				v.shell.inbox_history_tab = is_hist
				ui.shell_set_inbox_selected_id(&v.shell, is_hist ? "h_1" : "req_1")
				pfx := is_hist ? "inb_h_h_1" : "inb_rc_req_1"
				pill_id := is_hist ? "##inb_hpstat_h_1" : "##inb_rc_req_1_pstat"

				have_prev := false
				prev_mini := false
				prev_left_w: f32 = 0

				for wi := 480; wi <= 1440; wi += 20 {
					w := f32(wi)
					ctx := fmt.tprintf("E2 %s/%v/%s@%d", is_win ? "Win" : "Mac", lang, is_hist ? "Hist" : "Wait", wi)
					pi_odin_view_resize(v, w, 800.0, 1.0)
					sde_send_areas(v, is_win, w)
					v.dirty = true
					_ = pi_odin_view_frame(v, t_now)
					t_now += 0.05

					lpod, ok_l := sde_require_box(t, v, "##inbox_left_pod", ctx)
					rpod, ok_r := sde_require_box(t, v, "##inbox_right_pod", ctx)
					dhdr, ok_h := sde_require_box(t, v, fmt.tprintf("##%s_dhdr", pfx), ctx)
					tile, ok_t := sde_require_box(t, v, fmt.tprintf("##%s_ictile", pfx), ctx)
					lnk, ok_k := sde_require_box(t, v, fmt.tprintf("##%s_open_sess", pfx), ctx)
					pill, ok_p := sde_require_box(t, v, pill_id, ctx)
					dl2, ok_l2 := sde_require_box(t, v, fmt.tprintf("##%s_dl2", pfx), ctx)
					dkind, ok_dk := sde_require_box(t, v, fmt.tprintf("##%s_dkind", pfx), ctx)
					dts, ok_dt := sde_require_box(t, v, fmt.tprintf("##%s_dts", pfx), ctx)
					if !(ok_l && ok_r && ok_h && ok_t && ok_k && ok_p && ok_l2 && ok_dk && ok_dt) do return

					left_w := ui.rect_w(lpod.rect)
					right_w := ui.rect_w(rpod.rect)

					// 1) Right pod width >= 220dp across all widths
					testing.expectf(t, right_w >= 219.5, "%s: right pod width %.2f < 220", ctx, right_w)

					// 2) Monotonic left column width while rail mini state is unchanged
					cur_mini := v.shell.rail_collapsed || ui.shell_rail_is_forced_mini(&v.shell, &v.store)
					if have_prev && cur_mini == prev_mini {
						testing.expectf(t, left_w >= prev_left_w - 0.01, "%s: left_w decreased from %.2f to %.2f with same rail state", ctx, prev_left_w, left_w)
					}
					have_prev = true
					prev_mini = cur_mini
					prev_left_w = left_w

					// 3) Link width >= natural width (never compressed)
					testing.expectf(t, ui.rect_w(lnk.rect) >= nat_link_w - 0.5, "%s: link width %.2f < natural %.2f", ctx, ui.rect_w(lnk.rect), nat_link_w)

					// 4) All header controls stay inside right_pod
					hdr_boxes := [?]^ui.UI_Box{dhdr, tile, lnk, pill, dl2, dkind, dts}
					for hb in hdr_boxes {
						testing.expectf(t, hb.rect.x0 >= rpod.rect.x0 - 0.5 && hb.rect.x1 <= rpod.rect.x1 + 0.5,
							"%s: header box [%.1f..%.1f] outside right_pod [%.1f..%.1f]", ctx, hb.rect.x0, hb.rect.x1, rpod.rect.x0, rpod.rect.x1)
					}

					// 5) Narrow header (< 420dp detail content width) wraps status pill below icon tile, left-aligned with tile
					doc_pad_x: f32 = right_w < 360.0 ? 14.0 : 28.0
					detail_w := max(0.0, min(640.0, right_w) - doc_pad_x * 2.0)
					if detail_w < 420.0 {
						testing.expectf(t, pill.rect.y0 >= tile.rect.y1 - 0.5, "%s: narrow pill must wrap below tile (detail_w=%.1f)", ctx, detail_w)
						testing.expectf(t, abs(pill.rect.x0 - tile.rect.x0) <= 1.0, "%s: narrow pill x0 %.1f must align with tile x0 %.1f", ctx, pill.rect.x0, tile.rect.x0)
					} else {
						testing.expectf(t, pill.rect.x0 > tile.rect.x1, "%s: wide pill must sit on same row as tile (detail_w=%.1f)", ctx, detail_w)
					}

					// 6) Full kind & time remain in a11y labels and exported a11y tree even when visually truncated
					want_kind := ui.shell_tr(&v.shell, .Inbox_Kind_Elevation)
					testing.expectf(t, dkind.aria.label == want_kind, "%s: kind aria.label must hold full kind", ctx)
					testing.expectf(t, len(dts.aria.label) > 0 && dts.aria.label == dts.text, "%s: time aria.label must hold full time", ctx)
					found_kind_a11y, found_time_a11y := false, false
					for n in v.a11y_tree.nodes {
						if n.name == want_kind do found_kind_a11y = true
						if n.name == dts.aria.label do found_time_a11y = true
					}
					testing.expectf(t, found_kind_a11y && found_time_a11y, "%s: a11y tree must export full kind (%v) and time (%v)", ctx, found_kind_a11y, found_time_a11y)
				}
			}

			// 7) Line 1 truncation priority: session title shrinks first; asker shrinks only after session collapses
			v.shell.inbox_history_tab = false
			ui.shell_set_inbox_selected_id(&v.shell, "req_1")
			pi_odin_view_resize(v, 480.0, 800.0, 1.0)
			sde_send_areas(v, is_win, 480.0)
			v.dirty = true
			_ = pi_odin_view_frame(v, t_now); t_now += 0.05
			ak1, ok_ak1 := sde_require_box(t, v, "##inb_rc_req_1_asker", "E2 line1 short asker")
			sm1, ok_sm1 := sde_require_box(t, v, "##inb_rc_req_1_sess", "E2 line1 long sess")
			if ok_ak1 && ok_sm1 {
				nat_ak1 := v.shell.measure_fn(v.shell.measure_ud, "Pi", 11.0, false, true)
				testing.expectf(t, ui.rect_w(ak1.rect) >= nat_ak1 - 0.5, "E2 line1: short asker must stay full width (got %.1f, nat %.1f)", ui.rect_w(ak1.rect), nat_ak1)
				testing.expectf(t, ui.rect_w(sm1.rect) > 10.0, "E2 line1: session title takes remaining space")
			}

			ui.shell_set_inbox_selected_id(&v.shell, "req_long_asker")
			v.dirty = true
			_ = pi_odin_view_frame(v, t_now); t_now += 0.05
			ak2, ok_ak2 := sde_require_box(t, v, "##inb_rc_req_long_asker_asker", "E2 line1 huge asker")
			sm2, ok_sm2 := sde_require_box(t, v, "##inb_rc_req_long_asker_sess", "E2 line1 collapsed sess")
			rpod2, ok_rp2 := sde_require_box(t, v, "##inbox_right_pod", "E2 line1 rpod")
			if ok_ak2 && ok_sm2 && ok_rp2 {
				testing.expectf(t, ui.rect_w(sm2.rect) <= 0.5, "E2 line1: session must collapse to 0 before asker shrinks, got %.1f", ui.rect_w(sm2.rect))
				testing.expectf(t, ak2.rect.x1 <= rpod2.rect.x1 + 0.5, "E2 line1: long asker must stay inside right pod")
			}

			// 8) Inbox-only rail auto-collapse: at 560dp on macOS, Inbox forces mini rail while Coding does NOT
			if !is_win && lang == .En {
				pi_odin_view_resize(v, 560.0, 800.0, 1.0)
				sde_send_areas(v, false, 560.0)
				v.shell.rail_collapsed = false
				v.dirty = true
				_ = pi_odin_view_frame(v, t_now); t_now += 0.05
				testing.expect(t, ui.shell_rail_is_forced_mini(&v.shell, &v.store), "E2: Inbox at 560dp must force mini rail")

				pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
				v.dirty = true
				_ = pi_odin_view_frame(v, t_now); t_now += 0.05
				testing.expect(t, !ui.shell_rail_is_forced_mini(&v.shell, &v.store), "E2: Coding at 560dp must NOT be affected by Inbox rail rule")
			}
		}
	}
}

// ============================================================================
// E3: Invalid JSON Guard, Privacy (Source + Byte Count Only) & Exemptions
// ============================================================================

@(test)
test_sde_e3_invalid_json_guard_and_privacy :: proc(t: ^testing.T) {
	eng, v, mock := sde_setup_view(false)
	mock.allow_invalid_json = true
	defer sde_teardown(eng, v, mock)

	testing.expect_value(t, v.store.bad_page_json_count, u64(0))
	testing.expect_value(t, v.store.bad_stream_json_count, u64(0))

	// 1) Invalid page JSON logs warning with source & byte count ONLY — never payload contents!
	bad_page := `{"type":"route","secret":"SECRET_PAGE_TOKEN_12345"`
	pi_odin_view_page_message(v, string_to_str(bad_page))
	testing.expect_value(t, v.store.bad_page_json_count, u64(1))
	want_page_log := fmt.tprintf("Invalid JSON in page message (%d bytes)", len(bad_page))
	found_page_log := false
	for lg in mock.logs {
		testing.expect(t, !strings.contains(lg, "SECRET_PAGE_TOKEN_12345"), "E3: page warning must never log message content")
		if lg == want_page_log do found_page_log = true
	}
	testing.expect(t, found_page_log, "E3: invalid page JSON must log source and byte count")

	// 2) Invalid stream frame JSON logs warning with source & byte count ONLY — never payload contents!
	bad_stream := `{"kind":"snap","secret":"SECRET_STREAM_TOKEN_67890"`
	pi_odin_view_transport_recv(v, raw_data(bad_stream), c.size_t(len(bad_stream)), true)
	testing.expect_value(t, v.store.bad_stream_json_count, u64(1))
	want_stream_log := fmt.tprintf("Invalid JSON in stream frame (%d bytes)", len(bad_stream))
	found_stream_log := false
	for lg in mock.logs {
		testing.expect(t, !strings.contains(lg, "SECRET_STREAM_TOKEN_67890"), "E3: stream warning must never log message content")
		if lg == want_stream_log do found_stream_log = true
	}
	testing.expect(t, found_stream_log, "E3: invalid stream JSON must log source and byte count")

	// 3) Exemptions: non-text frames, empty messages, and valid JSON with unknown type/kind are NOT bad JSON!
	logs_before := len(mock.logs)
	pi_odin_view_page_message(v, string_to_str(""))
	pi_odin_view_page_message(v, string_to_str(`{"type":"unknown_future_control_msg","x":1}`))
	bin_payload := `{not json binary payload`
	pi_odin_view_transport_recv(v, raw_data(bin_payload), c.size_t(len(bin_payload)), false)
	pi_odin_view_transport_recv(v, nil, 0, true)
	unk_stream := `{"kind":"unknown_future_frame","v":99}`
	pi_odin_view_transport_recv(v, raw_data(unk_stream), c.size_t(len(unk_stream)), true)

	testing.expect_value(t, v.store.bad_page_json_count, u64(1))
	testing.expect_value(t, v.store.bad_stream_json_count, u64(1))
	for i := logs_before; i < len(mock.logs); i += 1 {
		testing.expectf(t, !strings.has_prefix(mock.logs[i], "Invalid JSON in "), "E3: exempt input logged invalid JSON: %s", mock.logs[i])
	}
}

// ============================================================================
// E4: Font Atlas Full Catchup (Max 1 Frame) & GPU Surface Retry (Max 3 Retries)
// ============================================================================

@(private = "file")
Sde_E4_Atlas_Ctx :: struct {
	emitted_per_frame: [4]int,
	calls:             int,
}

@(private = "file")
g_sde_e4_atlas: Sde_E4_Atlas_Ctx

@(private = "file")
sde_e4_atlas_emit_hook :: proc(v: ^View) -> gpu.Gpu_Frame_Result {
	insts := make([dynamic]gpu.R_Instance, 0, 32, context.temp_allocator)
	gpu.font_atlas_emit_text_instances(&v.engine.gpu_ctx.font, &insts, 10, 10, "AtlasCatchup0123", 24.0, {1, 1, 1, 1}, false, 1.0, false, false)
	if g_sde_e4_atlas.calls < len(g_sde_e4_atlas.emitted_per_frame) {
		g_sde_e4_atlas.emitted_per_frame[g_sde_e4_atlas.calls] = len(insts)
	}
	g_sde_e4_atlas.calls += 1
	return .Presented
}

@(private = "file")
sde_e4_always_overflow_atlas_hook :: proc(v: ^View) -> gpu.Gpu_Frame_Result {
	v.engine.gpu_ctx.font.needs_reset = true
	return .Presented
}

@(private = "file")
Sde_E4_Retry_Ctx :: struct {
	seq:   []gpu.Gpu_Frame_Result,
	calls: int,
}

@(private = "file")
g_sde_e4_retry: Sde_E4_Retry_Ctx

@(private = "file")
sde_e4_retry_hook :: proc(v: ^View) -> gpu.Gpu_Frame_Result {
	_ = v
	idx := g_sde_e4_retry.calls
	g_sde_e4_retry.calls += 1
	if idx < len(g_sde_e4_retry.seq) {
		return g_sde_e4_retry.seq[idx]
	}
	return .Presented
}

@(test)
test_sde_e4_atlas_catchup_and_gpu_retry :: proc(t: ^testing.T) {
	// Part 1: SurfaceGetCurrentTextureStatus classification
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.SuccessOptimal, true), gpu.Gpu_Frame_Result.Presented)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.SuccessSuboptimal, true), gpu.Gpu_Frame_Result.Presented)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.SuccessOptimal, false), gpu.Gpu_Frame_Result.Skipped)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.Outdated, false), gpu.Gpu_Frame_Result.Needs_Retry)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.Lost, false), gpu.Gpu_Frame_Result.Needs_Retry)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.Timeout, false), gpu.Gpu_Frame_Result.Needs_Retry)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.Occluded, false), gpu.Gpu_Frame_Result.Skipped)
	testing.expect_value(t, gpu.gpu_classify_surface_texture_status(.Error, false), gpu.Gpu_Frame_Result.Skipped)

	// Part 2: Mid-frame atlas full -> requests exactly 1 catchup frame, missing glyphs filled, then 0 idle frames
	{
		eng, v, mock := sde_setup_view(false, 800.0, 600.0)
		defer sde_teardown(eng, v, mock)
		// Settle initial view
		_ = pi_odin_view_frame(v, 1.0)
		_ = pi_odin_view_frame(v, 1.05)

		// Force atlas near full so the next uncached 24dp text glyphs overflow mid-frame
		fa := &v.engine.gpu_ctx.font
		fa.pen_x = gpu.ATLAS_SIZE - 4
		fa.pen_y = gpu.ATLAS_SIZE - 4
		fa.row_h = 2

		g_sde_e4_atlas = {}
		v.test_gpu_render_fn = sde_e4_atlas_emit_hook
		view_mark_dirty(v)

		// Frame 1: overflows mid-frame -> missing glyphs (emitted < 16), returns true and keeps v.dirty = true!
		more1 := pi_odin_view_frame(v, 2.0)
		testing.expect(t, more1, "E4: atlas overflow mid-frame must request a catchup frame")
		testing.expect(t, v.dirty, "E4: atlas overflow must keep v.dirty = true so catchup frame actually renders")
		testing.expect(t, fa.needs_reset, "E4: atlas must have needs_reset = true after overflow")
		testing.expectf(t, g_sde_e4_atlas.emitted_per_frame[0] < 16, "E4: frame 1 should have missed glyphs when atlas filled (got %d)", g_sde_e4_atlas.emitted_per_frame[0])

		// Frame 2: font_atlas_begin_frame resets atlas -> all 16 glyphs drawn, needs_reset = false, returns false!
		more2 := pi_odin_view_frame(v, 2.016)
		testing.expect(t, !more2, "E4: catchup frame must settle and return false")
		testing.expect(t, !v.dirty, "E4: v.dirty must be false after successful catchup")
		testing.expect(t, !fa.needs_reset, "E4: needs_reset must be cleared after catchup")
		testing.expect_value(t, g_sde_e4_atlas.emitted_per_frame[1], 16)
		testing.expect_value(t, g_sde_e4_atlas.calls, 2)

		// Frame 3 (idle): must NOT render!
		frames_settled := v.frames_rendered
		rf_settled := mock.request_frame_count
		testing.expect(t, !pi_odin_view_frame(v, 2.032), "E4: settled view after atlas catchup must return false")
		testing.expect_value(t, v.frames_rendered, frames_settled)
		testing.expect_value(t, mock.request_frame_count, rf_settled)
	}

	// Part 3: Single frame inherently exceeds atlas -> at most 1 catchup frame, then stops with v.dirty = false (no infinite loop)
	{
		eng, v, mock := sde_setup_view(false, 800.0, 600.0)
		defer sde_teardown(eng, v, mock)
		_ = pi_odin_view_frame(v, 1.0)
		v.test_gpu_render_fn = sde_e4_always_overflow_atlas_hook
		view_mark_dirty(v)

		// Frame 1: first overflow -> schedules 1 catchup frame
		testing.expect(t, pi_odin_view_frame(v, 2.0), "E4: first overflow schedules 1 catchup frame")
		testing.expect(t, v.dirty, "E4: v.dirty must be true for catchup frame")

		// Frame 2: consecutive overflow -> gives up (max 1 catchup), returns false, v.dirty = false!
		testing.expect(t, !pi_odin_view_frame(v, 2.016), "E4: consecutive atlas overflow must stop requesting frames")
		testing.expect(t, !v.dirty, "E4: v.dirty must be false after atlas catchup budget exhausted")

		// Frame 3 (idle): 0 frames rendered!
		frames_after := v.frames_rendered
		testing.expect(t, !pi_odin_view_frame(v, 2.032), "E4: idle after giving up must return false")
		testing.expect_value(t, v.frames_rendered, frames_after)

		// Subsequent view_mark_dirty still works!
		rf_before := mock.request_frame_count
		view_mark_dirty(v)
		testing.expect_value(t, mock.request_frame_count, rf_before + 1)
	}

	// Part 4: GPU surface retry — up to 3 retries succeed and reset counter
	{
		eng, v, mock := sde_setup_view(false, 800.0, 600.0)
		defer sde_teardown(eng, v, mock)
		_ = pi_odin_view_frame(v, 1.0)

		seq := [?]gpu.Gpu_Frame_Result{.Needs_Retry, .Needs_Retry, .Needs_Retry, .Presented}
		g_sde_e4_retry = {seq = seq[:], calls = 0}
		defer g_sde_e4_retry = {}
		v.test_gpu_render_fn = sde_e4_retry_hook
		view_mark_dirty(v)

		// Initial + 2 retries return true & keep v.dirty = true so the next view_render_frame actually retries!
		for i in 0 ..< 3 {
			fr_before := v.frames_rendered
			more := pi_odin_view_frame(v, 2.0 + f64(i) * 0.016)
			testing.expectf(t, more, "E4: retry #%d must return true", i + 1)
			testing.expectf(t, v.dirty, "E4: retry #%d must keep v.dirty = true", i + 1)
			testing.expect_value(t, v.frames_rendered, fr_before + 1)
			testing.expect_value(t, v.gpu_retry_count, i + 1)
			testing.expect_value(t, v.gpu_presents, u64(0))
		}
		// 4th call (retry #3): succeeds! Presents, clears retry count & dirty, returns false!
		more_ok := pi_odin_view_frame(v, 2.048)
		testing.expect(t, !more_ok, "E4: successful retry #3 must return false")
		testing.expect(t, !v.dirty, "E4: v.dirty must be false after presentation")
		testing.expect_value(t, v.gpu_retry_count, 0)
		testing.expect_value(t, v.gpu_presents, u64(1))
		testing.expect_value(t, g_sde_e4_retry.calls, 4)

		// Idle after success: 0 frames rendered
		fr_done := v.frames_rendered
		testing.expect(t, !pi_odin_view_frame(v, 2.064), "E4: idle after retry success must return false")
		testing.expect_value(t, v.frames_rendered, fr_done)
	}

	// Part 5: GPU surface retry exhaustion (4 consecutive Needs_Retry) -> gives up with v.dirty = false,
	//         and future view_mark_dirty still calls host.request_frame!
	{
		eng, v, mock := sde_setup_view(false, 800.0, 600.0)
		defer sde_teardown(eng, v, mock)
		_ = pi_odin_view_frame(v, 1.0)

		seq := [?]gpu.Gpu_Frame_Result{.Needs_Retry, .Needs_Retry, .Needs_Retry, .Needs_Retry}
		g_sde_e4_retry = {seq = seq[:], calls = 0}
		defer g_sde_e4_retry = {}
		v.test_gpu_render_fn = sde_e4_retry_hook
		view_mark_dirty(v)

		for i in 0 ..< 3 {
			testing.expect(t, pi_odin_view_frame(v, 3.0 + f64(i) * 0.016), "E4: first 3 Needs_Retry must request retry")
			testing.expect(t, v.dirty, "E4: v.dirty must stay true while retries remain")
		}
		// 4th consecutive Needs_Retry: gives up!
		more_giveup := pi_odin_view_frame(v, 3.048)
		testing.expect(t, !more_giveup, "E4: 4th consecutive Needs_Retry must give up and return false")
		testing.expect(t, !v.dirty, "E4: giving up MUST clear v.dirty = false so view_mark_dirty is not wedged")
		testing.expect_value(t, v.gpu_retry_count, 0)
		testing.expect_value(t, v.gpu_presents, u64(0))

		// Idle check: must not spin
		fr_gaveup := v.frames_rendered
		testing.expect(t, !pi_odin_view_frame(v, 3.064), "E4: idle after give-up must return false")
		testing.expect_value(t, v.frames_rendered, fr_gaveup)

		// Critical: view_mark_dirty MUST still request a frame after giving up!
		rf_before := mock.request_frame_count
		view_mark_dirty(v)
		testing.expect_value(t, mock.request_frame_count, rf_before + 1)
		testing.expect(t, v.dirty, "E4: view_mark_dirty after give-up must mark dirty again")
	}

	// Part 6: Skipped (Occluded / Error) does NOT retry
	{
		eng, v, mock := sde_setup_view(false, 800.0, 600.0)
		defer sde_teardown(eng, v, mock)
		_ = pi_odin_view_frame(v, 1.0)
		seq := [?]gpu.Gpu_Frame_Result{.Skipped}
		g_sde_e4_retry = {seq = seq[:], calls = 0}
		defer g_sde_e4_retry = {}
		v.test_gpu_render_fn = sde_e4_retry_hook
		view_mark_dirty(v)

		testing.expect(t, !pi_odin_view_frame(v, 4.0), "E4: Skipped (Occluded/Error) must NOT retry")
		testing.expect(t, !v.dirty, "E4: v.dirty must be false after Skipped")
		testing.expect_value(t, v.gpu_retry_count, 0)
	}
}

// ============================================================================
// E5 & E9 + E11: Session Info Header Fit at 300/340/480/900dp (EN & zh-Hans)
//                and Content Padding (24/28 >= 480, 16/28 < 480, max_w 860)
// ============================================================================

@(test)
test_sde_e5_e9_session_info_widths_and_padding :: proc(t: ^testing.T) {
	widths := [?]f32{300.0, 340.0, 480.0, 900.0}
	tabs := [?]struct {
		tab:      ui.Session_Info_Tab,
		inner_id: string,
	}{
		{.Overview, "##si_ov_inner_0"},
		{.Trace, "##si_tr_inner_0"},
		{.Prompt, "##si_pr_inner_0"},
		{.Tasks, "##si_tk_inner_0"},
	}

	for lang in ([?]ui.Language_Pref{.En, .Zh_Hans}) {
		eng, v, mock := sde_setup_view(false, 1000.0, 800.0, lang)
		defer sde_teardown(eng, v, mock)

		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
		v.shell.rail_collapsed = true // rail = 48dp, right margin = 6dp -> pod_w = win_w - 54
		ui.panes_set_single_group(&v.shell.panes, {.Chat, .Session_Info}, .Session_Info)
		_ = pi_odin_view_frame(v, 0.5)

		si_sub := proto.store_topic_sub_id(&v.store, .Session_Info)
		testing.expect(t, len(si_sub) > 0, "E5: session.info must be subscribed")
		si_snap := strings.concatenate({
			`{"kind":"snap","subId":"`,
			si_sub,
			`","topic":"session.info","data":{"session":"ses_1","overview":{"model":"claude-opus-4-6","thinking":"high","workingDir":"/repo","branch":"main","tokensUsed":12000,"costUsd":0.15},"trace":[{"step":"llm","ms":420,"status":"ok"}],"prompt":"System prompt line 1\nSystem prompt line 2","tasks":[{"id":"t1","title":"Check narrow pane","status":"running"}]}}`,
		}, context.temp_allocator)
		pi_odin_view_transport_recv(v, raw_data(si_snap), c.size_t(len(si_snap)), true)

		t_now := 1.0
		for target_pw in widths {
			// Single-group pod width = win_w - RAIL_COLLAPSED_W_DP (48) - PANE_MARGIN_DP (6) = win_w - 54
			win_w := target_pw + ui.RAIL_COLLAPSED_W_DP + ui.PANE_MARGIN_DP
			pi_odin_view_resize(v, win_w, 720.0, 1.0)
			sde_send_areas(v, false, win_w)

			for td in tabs {
				v.shell.session_info_tab = td.tab
				v.dirty = true
				_ = pi_odin_view_frame(v, t_now); t_now += 0.05

				ctx := fmt.tprintf("E5/E9 %v pw=%.0f tab=%v", lang, target_pw, td.tab)
				pod, ok_p := sde_require_box(t, v, "##pane_pod_0", ctx)
				hdr, ok_h := sde_require_box(t, v, "##si_hdr_0", ctx)
				t0, ok_0 := sde_require_box(t, v, "##si_tab_0_0", ctx)
				t1, ok_1 := sde_require_box(t, v, "##si_tab_0_1", ctx)
				t2, ok_2 := sde_require_box(t, v, "##si_tab_0_2", ctx)
				t3, ok_3 := sde_require_box(t, v, "##si_tab_0_3", ctx)
				ref_b, ok_r := sde_require_box(t, v, "##si_ref_0", ctx)
				cl_b, ok_c := sde_require_box(t, v, "##si_cl_0", ctx)
				inner, ok_in := sde_require_box(t, v, td.inner_id, ctx)
				if !(ok_p && ok_h && ok_0 && ok_1 && ok_2 && ok_3 && ok_r && ok_c && ok_in) do return

				testing.expectf(t, abs(ui.rect_w(pod.rect) - target_pw) <= 0.5, "%s: pod width %.1f != %.1f", ctx, ui.rect_w(pod.rect), target_pw)

				// E5: header padding & tab gap rules, and every header control stays strictly inside padding!
				want_hdr_pad: f32 = target_pw < 340.0 ? 8.0 : 14.0
				want_tab_gap: f32 = target_pw < 340.0 ? 10.0 : 16.0
				testing.expectf(t, abs(hdr.style.padding[0] - want_hdr_pad) <= 0.1 && abs(hdr.style.padding[2] - want_hdr_pad) <= 0.1,
					"%s: header pad_x got %.1f/%.1f want %.1f", ctx, hdr.style.padding[0], hdr.style.padding[2], want_hdr_pad)
				testing.expectf(t, abs((t1.rect.x0 - t0.rect.x1) - want_tab_gap) <= 0.5,
					"%s: tab gap got %.1f want %.1f", ctx, t1.rect.x0 - t0.rect.x1, want_tab_gap)

				min_x := hdr.rect.x0 + want_hdr_pad - 0.5
				max_x := hdr.rect.x1 - want_hdr_pad + 0.5
				ctrls := [?]^ui.UI_Box{t0, t1, t2, t3, ref_b, cl_b}
				for cb in ctrls {
					testing.expectf(t, cb.rect.x0 >= min_x && cb.rect.x1 <= max_x,
						"%s: header control [%.1f..%.1f] outside inner bounds [%.1f..%.1f]", ctx, cb.rect.x0, cb.rect.x1, min_x, max_x)
				}
				testing.expectf(t, t3.rect.x1 <= ref_b.rect.x0 + 0.5, "%s: tabs must not overlap action buttons (t3.x1=%.1f, ref.x0=%.1f)", ctx, t3.rect.x1, ref_b.rect.x0)

				// E9: content padding (24/28 for >= 480, 16/28 for < 480) & max_w 860 unchanged
				want_pad_x: f32 = target_pw < 480.0 ? 16.0 : 24.0
				testing.expectf(t, abs(inner.style.padding[0] - want_pad_x) <= 0.1 && abs(inner.style.padding[2] - want_pad_x) <= 0.1,
					"%s: inner pad_x got %.1f/%.1f want %.1f", ctx, inner.style.padding[0], inner.style.padding[2], want_pad_x)
				testing.expectf(t, abs(inner.style.padding[3] - 28.0) <= 0.1,
					"%s: inner pad_bottom got %.1f want 28.0", ctx, inner.style.padding[3])
				testing.expectf(t, abs(inner.style.max_size.x - 860.0) <= 0.1,
					"%s: inner max_size.x got %.1f want 860.0", ctx, inner.style.max_size.x)
			}
		}
	}
}

// ============================================================================
// E6, E7, E8: Elevation Zap Icon, History Row `why` Line, Home Right-Col Card Bg
// ============================================================================

@(test)
test_sde_e6_e7_e8_icons_history_why_and_home_bg :: proc(t: ^testing.T) {
	eng, v, mock := sde_setup_view(false, 1440.0, 900.0, .En)
	defer sde_teardown(eng, v, mock)

	// ---- E6 & E7: Inbox waiting + detail + history + Chat inline ----
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 0.5)
	inb_sub := proto.store_topic_sub_id(&v.store, .Inbox_List)
	testing.expect(t, len(inb_sub) > 0, "E6/E7: inbox.list must be subscribed")
	inb_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		inb_sub,
		`","topic":"inbox.list","data":{"unreadCount":2,"waiting":[`,
		`{"id":"req_elev","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.elevation","title":"Grant Admin on build-mac","why":"Required for signing.","asker":"Pi","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563200000},`,
		`{"id":"req_perm","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.permission","title":"Run deploy script","why":"Needs approval.","asker":"Pi","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563190000}`,
		`],"history":[`,
		`{"id":"h_why","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.elevation","title":"Added build-mac.local","why":"macOS signing only runs on this host.","outcome":"resolved","by":"Ann","asker":"Pi","anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"resolvedAt":1766563100000},`,
		`{"id":"h_empty","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.permission","title":"Push branch","outcome":"resolved","by":"Ann","asker":"Pi","resolvedAt":1766563000000},`,
		`{"id":"h_dup","sessionId":"ses_1","sessionTitle":"Deploy fix","kind":"pi.things.question","title":"Same text","why":"Same text","outcome":"declined","by":"Ann","asker":"Pi","resolvedAt":1766562900000}`,
		`]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(inb_snap), c.size_t(len(inb_snap)), true)
	ui.shell_set_inbox_selected_id(&v.shell, "req_elev")
	_ = pi_odin_view_frame(v, 1.0)
	_ = pi_odin_view_frame(v, 1.1)

	// E6 Waiting list + detail header: elevation -> Zap, permission -> Shield
	wic_elev, ok_we := sde_require_box(t, v, "##inb_wic_0", "E6 waiting elevation icon")
	wic_perm, ok_wp := sde_require_box(t, v, "##inb_wic_1", "E6 waiting permission icon")
	tile_elev, ok_te := sde_require_box(t, v, "##inb_rc_req_elev_ictile", "E6 detail elevation tile")
	if ok_we do testing.expect_value(t, wic_elev.icon, ui.Icon_Kind.Zap)
	if ok_wp do testing.expect_value(t, wic_perm.icon, ui.Icon_Kind.Shield)
	if ok_te do testing.expect_value(t, tile_elev.icon, ui.Icon_Kind.Zap)

	// E6 + E7 History list + detail header
	v.shell.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&v.shell, "h_why")
	v.dirty = true
	_ = pi_odin_view_frame(v, 1.2)
	_ = pi_odin_view_frame(v, 1.3)

	hic_elev, ok_he := sde_require_box(t, v, "##inb_hic_0", "E6 history elevation icon")
	hic_perm, ok_hp := sde_require_box(t, v, "##inb_hic_1", "E6 history permission icon")
	htile_elev, ok_hte := sde_require_box(t, v, "##inb_h_h_why_ictile", "E6 history detail elevation tile")
	if ok_he do testing.expect_value(t, hic_elev.icon, ui.Icon_Kind.Zap)
	if ok_hp do testing.expect_value(t, hic_perm.icon, ui.Icon_Kind.Shield)
	if ok_hte do testing.expect_value(t, htile_elev.icon, ui.Icon_Kind.Zap)

	// E7: History row 0 shows `why` between title and status row; rows 1 (empty why) and 2 (why == title) omit it
	ht0, ok_ht0 := sde_require_box(t, v, "##inb_ht_0", "E7 hist title 0")
	hsum0, ok_hs0 := sde_require_box(t, v, "##inb_hsum_0", "E7 hist why 0")
	hsr0, ok_hr0 := sde_require_box(t, v, "##inb_hsr_0", "E7 hist status row 0")
	if ok_ht0 && ok_hs0 && ok_hr0 {
		testing.expect_value(t, hsum0.text, "macOS signing only runs on this host.")
		testing.expect(t, hsum0.rect.y0 >= ht0.rect.y1 - 0.5 && hsum0.rect.y1 <= hsr0.rect.y0 + 0.5,
			"E7: history why line must sit between title and status row")
		testing.expect_value(t, hsum0.style.font.size_dp, f32(10.5))
		testing.expect_value(t, hsum0.style.text_color, v.shell.theme.text_muted_color)
	}
	testing.expect(t, sde_find_box(v, "##inb_hsum_1") == nil, "E7: history row with empty why must not create why box")
	testing.expect(t, sde_find_box(v, "##inb_hsum_2") == nil, "E7: history row with why == title must not create why box")

	// E6 Chat inline request card for elevation -> Zap
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.4)
	tr_sub := proto.store_topic_sub_id(&v.store, .Transcript_Entries)
	tr_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		tr_sub,
		`","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"assistant","text":"Waiting on admin access."}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(tr_snap), c.size_t(len(tr_snap)), true)
	_ = pi_odin_view_frame(v, 1.5)
	chat_elev_ic, ok_ce := sde_require_box(t, v, "##chat_rc_req_elev_hic", "E6 chat inline elevation icon")
	if ok_ce do testing.expect_value(t, chat_elev_ic.icon, ui.Icon_Kind.Zap)
	chat_perm_ic, ok_cp := sde_require_box(t, v, "##chat_rc_req_perm_hic", "E6 chat inline permission icon")
	if ok_cp do testing.expect_value(t, chat_perm_ic.icon, ui.Icon_Kind.Shield)

	// ---- E8: Home right column provider card & status cards use `background`, Settings stays transparent ----
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/?app=pi.home.app"}`))
	_ = pi_odin_view_frame(v, 1.6)
	// First verify loading status card on Home has `background`
	if hload, ok_hl := sde_require_box(t, v, "##home_prov##load", "E8 Home loading status card"); ok_hl {
		testing.expect(t, .Draw_Background in hload.flags, "E8: Home loading status card must draw background")
		testing.expect_value(t, hload.style.background_color, v.shell.theme.background)
	}

	// Send Home things + empty providers -> empty status card matches left column `background`
	ho_sub := proto.store_topic_sub_id(&v.store, .Home_Overview)
	ho_snap := strings.concatenate({
		`{"kind":"snap","subId":"`,
		ho_sub,
		`","topic":"home.overview","data":{"globalThings":[{"id":"t1","kind":"doc","title":"Architecture.md","status":"available"}]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(ho_snap), c.size_t(len(ho_snap)), true)

	so_sub := proto.store_topic_sub_id(&v.store, .Settings_Overview)
	so_empty := strings.concatenate({
		`{"kind":"snap","subId":"`,
		so_sub,
		`","topic":"settings.overview","data":{"providers":[],"plugins":[]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(so_empty), c.size_t(len(so_empty)), true)
	_ = pi_odin_view_frame(v, 1.7)
	lcard, ok_lc := sde_require_box(t, v, "##home_global_list", "E8 Home left list card")
	hempty, ok_hemp := sde_require_box(t, v, "##home_prov##empty", "E8 Home empty providers card")
	if ok_lc && ok_hemp {
		testing.expect(t, .Draw_Background in hempty.flags, "E8: Home empty providers status card must draw background")
		testing.expect_value(t, hempty.style.background_color, lcard.style.background_color)
	}

	// Send populated providers -> right list card matches left column `background`
	so_full := strings.concatenate({
		`{"kind":"snap","subId":"`,
		so_sub,
		`","topic":"settings.overview","data":{"providers":[{"id":"prov_anth","name":"Anthropic","modelsCount":3,"status":"signedIn"}],"plugins":[]}}`,
	}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(so_full), c.size_t(len(so_full)), true)
	_ = pi_odin_view_frame(v, 1.8)
	lcard2, ok_lc2 := sde_require_box(t, v, "##home_global_list", "E8 Home left list card 2")
	rcard, ok_rc := sde_require_box(t, v, "##home_prov##list", "E8 Home right provider card")
	if ok_lc2 && ok_rc {
		testing.expect(t, .Draw_Background in rcard.flags, "E8: Home right provider card must draw background")
		testing.expect_value(t, rcard.style.background_color, lcard2.style.background_color)
		testing.expect_value(t, rcard.style.background_color, v.shell.theme.background)
	}

	// Verify Settings dialog Model Providers card stays transparent!
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
	v.shell.settings_section = .Providers
	_ = pi_odin_view_frame(v, 1.9)
	_ = pi_odin_view_frame(v, 2.0)
	set_card, ok_sc := sde_require_box(t, v, "##set_prov##list", "E8 Settings provider card")
	if ok_sc {
		testing.expect(t, !(.Draw_Background in set_card.flags), "E8: Settings provider card must stay transparent")
		testing.expect_value(t, set_card.style.background_color.a, f32(0.0))
	}
}
