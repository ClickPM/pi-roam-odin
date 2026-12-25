package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:log"
import "core:strings"
import "core:testing"
import "core:time"
import ime "ime"
import proto "proto"
import ui "ui"

// S7-C Verification Suite:
// - C1–C10: Regression tests for S7-B review findings (written to fail before fixes).
// - C11–C17: Split diff layout, narrow pane navigator, open-file link, stress & fuzz.

@(private)
s7c_build_status_body :: proc(
	b: ^strings.Builder,
	files: int,
	scope := "uncommitted",
	from := "HEAD",
	to := "working",
	extra := "",
	add := 40,
) {
	fmt.sbprintf(
		b,
		`"rev":1,"scope":"%s","machine":"m1","root":"/repo","range":{{"from":"%s","to":"%s"}},"branch":"feat/s7c","baseBranch":"main"%s,"changedFiles":[`,
		scope, from, to, extra,
	)
	for i in 0 ..< files {
		if i > 0 do strings.write_byte(b, ',')
		fmt.sbprintf(b, `{{"path":"src/f_%03d.odin","status":"modified","additions":%d,"deletions":0}}`, i, add)
	}
	strings.write_string(b, `]`)
}

@(private)
s7c_send_snap :: proc(v: ^View, files: int, scope := "uncommitted", from := "HEAD", to := "working", extra := "", add := 40) {
	b := strings.builder_make(0, 1024, context.temp_allocator)
	sid := proto.store_topic_sub_id(&v.store, .Git_Status)
	fmt.sbprintf(&b, `{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1",`, sid)
	s7c_build_status_body(&b, files, scope, from, to, extra, add)
	strings.write_string(&b, `}}`)
	raw := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)raw, true)
}

@(private)
s7c_send_replace :: proc(v: ^View, files: int, scope := "uncommitted", from := "HEAD", to := "working", extra := "", add := 40) {
	b := strings.builder_make(0, 1024, context.temp_allocator)
	sid := proto.store_topic_sub_id(&v.store, .Git_Status)
	fmt.sbprintf(&b, `{{"kind":"ops","subId":"%s","ops":[{{"op":"replace_git",`, sid)
	s7c_build_status_body(&b, files, scope, from, to, extra, add)
	strings.write_string(&b, `}]}`)
	raw := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)raw, true)
}

@(private)
s7c_settle :: proc(v: ^View, now: ^f64, n := 4) {
	for _ in 0 ..< n {
		now^ += 0.2
		v.dirty = true
		_ = view_render_frame(v, now^)
	}
}

@(private)
s7c_answer_all_patches :: proc(v: ^View, hs: ^Mock_Host_State, from_idx: int, lines := 40, prefix := "code") -> int {
	idx := from_idx
	for {
		n := len(hs.transport_sends)
		cids, paths := s7b_collect_patch_calls(hs, idx)
		idx = n
		if len(cids) == 0 do break
		for c, i in cids {
			s7b_send_patch_result(v, c, s7b_make_simple_patch(paths[i], lines, prefix))
		}
	}
	return idx
}

@(private)
s7c_top_diff_text :: proc(v: ^View) -> (text: string, rel_y: f32) {
	sb := s7b_find_diff_scroll(v)
	if sb == nil do return "", 0
	best := f32(1e9)
	out := ""
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if len(b.text) == 0 do continue
		if !(strings.contains(b.text, "code_") || strings.contains(b.text, "new_") || strings.contains(b.text, "src/f_")) do continue
		if b.rect.x0 < sb.rect.x0 do continue
		if b.rect.y0 < sb.rect.y0 + 31.0 do continue
		if b.rect.y0 < best {
			best = b.rect.y0
			out = b.text
		}
	}
	return out, best - sb.rect.y0
}

@(private)
s7c_ptr :: proc(v: ^View, phase: u32, x, y: f32, now: f64) {
	_ = view_handle_pointer(v, Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = type_of(Pointer_Event{}.phase)(phase),
		button        = (phase == 1 || phase == 2) ? 1 : 0,
		x             = x,
		y             = y,
		click_count   = 1,
		timestamp_sec = now,
	})
}

// C1: Switching scope while 4 git.patch calls are in flight, receiving their results/errors
// before the new snap arrives, then returning to the original scope must NOT leave those
// sections stuck in Loading or occupying concurrency slots.
@(test)
test_s7c_c1_scope_roundtrip_clears_stale_inflight :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		_ = view_render_frame(v, now)
		s7c_send_snap(v, 6)
		s7c_settle(v, &now)

		cids, paths := s7b_collect_patch_calls(hs, 0)
		testing.expect_value(t, len(cids), 4)

		// Switch to Branch before results arrive; 2 results + 2 errors arrive while store has no range.
		ui.shell_set_git_scope(&v.shell, &v.store, .Branch)
		flush_shell_effects(v)
		s7c_settle(v, &now, 1)
		for c, i in cids {
			if i < 2 {
				s7b_send_patch_result(v, c, s7b_make_simple_patch(paths[i], 10))
			} else {
				s7b_send_patch_error(v, c, "stale err")
			}
		}

		// Stale results must NOT have written content or error into patches, and none may stay .Loading.
		for p in paths {
			pe := v.shell.changes.patches[p]
			testing.expect(t, pe.status != .Loading, fmt.tprintf("C1: %s stuck in Loading after stale response", p))
			testing.expect(t, !pe.has_loaded, fmt.tprintf("C1: %s must not accept stale patch body", p))
			testing.expect_value(t, pe.error_msg, "")
		}

		// Switch back to Uncommitted and deliver snap -> must re-request patches (not stuck with 0 asks)!
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		s7c_settle(v, &now, 1)
		mark := len(hs.transport_sends)
		s7c_send_snap(v, 6)
		s7c_settle(v, &now, 6)

		c2, _ := s7b_collect_patch_calls(hs, mark)
		testing.expect(t, len(c2) == 4, fmt.tprintf("C1: expected 4 fresh patch requests after returning to scope, got %d", len(c2)))

		// Also verify a stale call_id cannot cancel a newer request for the same file.
		if len(c2) > 0 && len(cids) > 0 {
			s7b_send_patch_result(v, cids[0], s7b_make_simple_patch(paths[0], 5))
			pe0 := v.shell.changes.patches[paths[0]]
			testing.expect_value(t, pe0.status, ui.Patch_Load_Status.Loading)
		}
	}
}

// C2: In Branch scope, when only `from`/`to` moves (e.g. c5 -> working) while session/machine/root/scope/commit
// stay identical, UI state (old diffs, scroll, large_shown, many_files_picked, selection if raw unchanged)
// must be preserved, while in-flight requests with old from/to are invalidated and re-requested.
@(test)
test_s7c_c2_range_endpoint_change_preserves_state :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 8, "branch", "c1", "c5")
		idx := 0
		s7c_settle(v, &now)
		for _ in 0 ..< 4 {
			idx = s7c_answer_all_patches(v, hs, idx)
			s7c_settle(v, &now, 2)
		}

		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do return
		sb.scroll.y = 1200
		sb.scroll_target.y = 1200
		s7c_settle(v, &now)
		idx = s7c_answer_all_patches(v, hs, idx)
		s7c_settle(v, &now)
		top_before_raw, _ := s7c_top_diff_text(v)
		top_before := strings.clone(top_before_raw, context.temp_allocator)
		scroll_before := sb.scroll.y

		// Set large_shown for a file and create a Diff selection on a visible section.
		v.shell.changes.large_shown[strings.clone("src/f_000.odin")] = true
		vis_path := ""
		for tgt in v.shell.sel_targets {
			if tgt.kind == .Diff_Viewer && len(tgt.diff_file_path) > 0 {
				vis_path = strings.clone(tgt.diff_file_path, context.temp_allocator)
				break
			}
		}
		testing.expect(t, len(vis_path) > 0)
		ui.shell_set_selection_range(
			&v.shell,
			&v.store,
			.Diff,
			ui.Selection_Pos{diff_row = 1, byte_offset = 0},
			ui.Selection_Pos{diff_row = 1, byte_offset = 4},
			diff_file_path = vis_path,
		)
		testing.expect(t, v.shell.selection.active)

		// Endpoint moves: c5 -> working!
		mark := len(hs.transport_sends)
		s7c_send_replace(v, 8, "branch", "c1", "working")
		now += 0.02
		_ = view_render_frame(v, now)

		top_after, _ := s7c_top_diff_text(v)
		testing.expect(t, !s7a_has_text(v, "Loading…"), "C2: moving to=working must NOT clear diffs to Loading")
		testing.expect(t, abs(sb.scroll.y - scroll_before) < 2.0, fmt.tprintf("C2: scroll jumped from %.0f to %.0f", scroll_before, sb.scroll.y))
		testing.expect_value(t, top_after, top_before)
		testing.expect(t, v.shell.changes.large_shown["src/f_000.odin"], "C2: large_shown must persist across endpoint move")
		testing.expect(t, v.shell.selection.active, "C2: selection must persist across endpoint move while raw text unchanged")

		// Nearby sections must be re-requested with the new to="working".
		c_new, p_new := s7b_collect_patch_calls(hs, mark)
		testing.expect(t, len(c_new) > 0, "C2: nearby sections must re-request with new range endpoint")
		// Answering with identical patch text keeps selection intact!
		for c, i in c_new {
			s7b_send_patch_result(v, c, s7b_make_simple_patch(p_new[i], 40))
		}
		s7c_settle(v, &now, 1)
		testing.expect(t, v.shell.selection.active, "C2: identical raw patch after endpoint move keeps selection")
	}
}

// C3: Collapsing a section from its sticky header (Viewed or chevron) keeps that section's
// collapsed header at the top of the viewport, with the next file immediately below it.
@(test)
test_s7c_c3_collapse_from_sticky_header_pins_top :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 10)
		idx := 0
		s7c_settle(v, &now)
		for y := f32(0); y < 10000; y += 500 {
			sb := s7b_find_diff_scroll(v)
			sb.scroll.y = y
			sb.scroll_target.y = y
			s7c_settle(v, &now, 2)
			idx = s7c_answer_all_patches(v, hs, idx)
		}

		sb := s7b_find_diff_scroll(v)
		ui.changes_jump_to_file(&v.shell, &v.store, "src/f_005.odin")
		s7c_settle(v, &now)
		ui.changes_clear_jump(&v.shell.changes)
		f5_top := sb.scroll.y
		sb.scroll.y = f5_top + 400.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now)

		// Click the sticky header's Viewed button (real pointer press + release).
		viewed_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button &&
			   strings.contains(b.aria.label, "Viewed") && strings.contains(b.aria.label, "src/f_005.odin") &&
			   b.rect.y0 >= sb.rect.y0 - 1.0 && b.rect.y1 <= sb.rect.y0 + 34.0 {
				viewed_btn = b
				break
			}
		}
		testing.expect(t, viewed_btn != nil, "C3: sticky header Viewed button must be present")
		if viewed_btn != nil {
			cx := (viewed_btn.rect.x0 + viewed_btn.rect.x1) * 0.5
			cy := (viewed_btn.rect.y0 + viewed_btn.rect.y1) * 0.5
			_ = view_handle_pointer(v, Pointer_Event{x = cx, y = cy, phase = 1, button = 1})
			_ = view_handle_pointer(v, Pointer_Event{x = cx, y = cy, phase = 2, button = 1})
		}
		now += 0.02
		_ = view_render_frame(v, now)

		testing.expect(t, abs(sb.scroll.y - f5_top) < 2.0,
			fmt.tprintf("C3: expected scroll pinned to f_005 top (%.0f), got %.0f", f5_top, sb.scroll.y))
		// f_006's header must immediately follow f_005's 32dp header on the exact same frame!
		found_f6_hdr := false
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.text == "src/f_006.odin" &&
			   b.rect.y0 >= sb.rect.y0 + 28.0 && b.rect.y0 <= sb.rect.y0 + 44.0 {
				found_f6_hdr = true
				break
			}
		}
		testing.expect(t, found_f6_hdr, "C3: f_006 header must sit immediately below collapsed f_005 header")

		// Now un-view f_005, scroll into its middle again, and collapse via sticky header chevron!
		ui.changes_set_viewed(&v.shell, "src/f_005.odin", false)
		flush_shell_effects(v)
		s7c_settle(v, &now, 2)
		sb.scroll.y = f5_top + 400.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now, 2)

		chev_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button &&
			   strings.contains(b.aria.label, "Collapse") && strings.contains(b.aria.label, "src/f_005.odin") &&
			   b.rect.y0 >= sb.rect.y0 - 1.0 && b.rect.y1 <= sb.rect.y0 + 34.0 {
				chev_btn = b
				break
			}
		}
		testing.expect(t, chev_btn != nil, "C3: sticky header Collapse chevron must be present")
		if chev_btn != nil {
			cx := (chev_btn.rect.x0 + chev_btn.rect.x1) * 0.5
			cy := (chev_btn.rect.y0 + chev_btn.rect.y1) * 0.5
			_ = view_handle_pointer(v, Pointer_Event{x = cx, y = cy, phase = 1, button = 1})
			_ = view_handle_pointer(v, Pointer_Event{x = cx, y = cy, phase = 2, button = 1})
		}
		now += 0.02
		_ = view_render_frame(v, now)
		testing.expect(t, abs(sb.scroll.y - f5_top) < 2.0,
			fmt.tprintf("C3 chevron: expected scroll pinned to f_005 top (%.0f), got %.0f", f5_top, sb.scroll.y))
	}
}

// C4: Top-row scroll anchoring preserves exact reading line when lines are inserted above
// inside the SAME section OR when pane width changes (re-wrapping lines).
@(test)
test_s7c_c4_top_row_anchor_inner_growth_and_resize :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 1, add = 200)
		s7c_settle(v, &now)
		idx := s7c_answer_all_patches(v, hs, 0, lines = 200)
		s7c_settle(v, &now)

		sb := s7b_find_diff_scroll(v)
		sb.scroll.y = 1500
		sb.scroll_target.y = 1500
		s7c_settle(v, &now)

		top_before_raw, rel_y_before := s7c_top_diff_text(v)
		top_before := strings.clone(top_before_raw, context.temp_allocator)
		testing.expect(t, strings.has_prefix(top_before, "code_"), fmt.tprintf("C4 setup: expected code_* line at top, got %q", top_before))

		// Insert 10 new lines at the top of the SAME file -> top visible line must stay at the exact same height!
		s7c_send_replace(v, 1, add = 210)
		s7c_settle(v, &now, 1)
		cids, _ := s7b_collect_patch_calls(hs, idx)
		idx = len(hs.transport_sends)
		pb := strings.builder_make(0, 4096, context.temp_allocator)
		strings.write_string(&pb, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,1 +1,210 @@\n")
		for i in 0 ..< 10 do fmt.sbprintf(&pb, "+new_%d\n", i)
		for i in 0 ..< 200 do fmt.sbprintf(&pb, "+code_%d\n", i)
		for c in cids do s7b_send_patch_result(v, c, strings.to_string(pb))
		now += 0.02
		_ = view_render_frame(v, now)

		top_after_ins, rel_y_after_ins := s7c_top_diff_text(v)
		testing.expect_value(t, top_after_ins, top_before)
		testing.expect(t, abs(rel_y_after_ins - rel_y_before) < 2.0,
			fmt.tprintf("C4 inner growth: top line moved from y=%.1f to y=%.1f", rel_y_before, rel_y_after_ins))

		// Part 2: Narrowing window causes long lines to wrap -> same line must stay at top in the SAME frame!
		s7c_send_replace(v, 1, add = 300)
		s7c_settle(v, &now, 1)
		cids2, _ := s7b_collect_patch_calls(hs, idx)
		pb2 := strings.builder_make(0, 32768, context.temp_allocator)
		strings.write_string(&pb2, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,1 +1,300 @@\n")
		filler := strings.repeat("word ", 25, context.temp_allocator)
		for i in 0 ..< 300 do fmt.sbprintf(&pb2, "+code_%d %s\n", i, filler)
		for c in cids2 do s7b_send_patch_result(v, c, strings.to_string(pb2))
		s7c_settle(v, &now)

		sb.scroll.y = 3500
		sb.scroll_target.y = 3500
		s7c_settle(v, &now)
		top_wide_raw, _ := s7c_top_diff_text(v)
		top_wide := strings.clone(top_wide_raw, context.temp_allocator)
		prefix_wide := len(top_wide) >= 10 ? top_wide[:10] : top_wide

		view_resize(v, 860, 600, 1.0)
		now += 0.02
		_ = view_render_frame(v, now)
		top_narrow, _ := s7c_top_diff_text(v)
		prefix_narrow := len(top_narrow) >= 10 ? top_narrow[:10] : top_narrow
		testing.expect_value(t, prefix_narrow, prefix_wide)
	}
}

// C5: A failed section scrolled away then refreshed must reset to unread and re-request when scrolled back.
@(test)
test_s7c_c5_failed_section_rereads_after_refresh :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 500)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 20)
		s7c_settle(v, &now)
		idx := 0
		for _ in 0 ..< 10 {
			n := len(hs.transport_sends)
			cids, paths := s7b_collect_patch_calls(hs, idx)
			idx = n
			for c, i in cids {
				if paths[i] == "src/f_000.odin" {
					s7b_send_patch_error(v, c, "boom")
				} else {
					s7b_send_patch_result(v, c, s7b_make_simple_patch(paths[i], 60))
				}
			}
			s7c_settle(v, &now, 2)
		}
		testing.expect_value(t, v.shell.changes.patches["src/f_000.odin"].status, ui.Patch_Load_Status.Failed)

		// Scroll far away from f_000, then refresh via replace_git.
		sb := s7b_find_diff_scroll(v)
		sb.scroll.y = 5000
		sb.scroll_target.y = 5000
		s7c_settle(v, &now)
		idx = s7c_answer_all_patches(v, hs, idx, lines = 60)
		s7c_settle(v, &now)

		s7c_send_replace(v, 20)
		s7c_settle(v, &now)
		idx = s7c_answer_all_patches(v, hs, idx, lines = 60)
		s7c_settle(v, &now)

		// Scroll back near f_000 -> MUST re-request f_000 (not stuck in Failed)!
		mark := len(hs.transport_sends)
		sb.scroll.y = 520
		sb.scroll_target.y = 520
		s7c_settle(v, &now, 6)
		_, asked_paths := s7b_collect_patch_calls(hs, mark)
		found_f0 := false
		for p in asked_paths {
			if p == "src/f_000.odin" do found_f0 = true
		}
		testing.expect(t, found_f0, "C5: failed section scrolled away must re-request after refresh when scrolled back")
	}
}

// C6: When only new folders exist (no changedFiles), do NOT say "No changes in this scope.";
// show the Classic-mode note for new folders instead.
@(test)
test_s7c_c6_only_new_folder_shows_classic_note :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 0, extra = `,"folders":[{"path":"gen","files":120}]`)
		s7c_settle(v, &now)

		testing.expect(t, s7a_has_text(v, "gen"), "C6: folder row must appear")
		testing.expect(t, !s7a_has_text(v, "No changes in this scope."), "C6: must NOT show No changes when new folders exist")
		testing.expect(t, s7a_has_text(v, "Classic"), "C6: must show Classic-mode note for new folders")
	}
}

// C7: Pressing mouse in diff area immediately cancels jump hold so drag-selection can auto-scroll.
@(test)
test_s7c_c7_pointer_down_ends_jump_hold_for_drag :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 6, add = 100)
		s7c_settle(v, &now)
		idx := s7c_answer_all_patches(v, hs, 0, lines = 100)
		s7c_settle(v, &now)
		idx = s7c_answer_all_patches(v, hs, idx, lines = 100)
		s7c_settle(v, &now)

		ui.changes_jump_to_file(&v.shell, &v.store, "src/f_001.odin")
		s7c_settle(v, &now)
		testing.expect(t, v.shell.changes.jump_active, "C7 setup: jump hold should be active")

		sb := s7b_find_diff_scroll(v)
		// Find a visible code box inside diff_scroll
		code_box: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && strings.has_prefix(b.text, "code_") && b.rect.y0 > sb.rect.y0 + 40.0 && b.rect.y1 < sb.rect.y1 - 8.0 {
				code_box = b
				break
			}
		}
		testing.expect(t, code_box != nil)
		if code_box == nil do return

		y0 := sb.scroll.y
		s7c_ptr(v, 1, code_box.rect.x0 + 20.0, code_box.rect.y0 + 8.0, now)
		now += 0.02
		_ = view_render_frame(v, now)
		testing.expect(t, !v.shell.changes.jump_active, "C7: pressing in diff area must end jump hold immediately")

		// Drag below bottom edge -> must auto-scroll down!
		for _ in 0 ..< 25 {
			s7c_ptr(v, 0, code_box.rect.x0 + 60.0, sb.rect.y1 + 20.0, now)
			now += 0.05
			v.dirty = true
			_ = view_render_frame(v, now)
		}
		testing.expect(t, sb.scroll.y > y0 + 20.0, fmt.tprintf("C7: drag at bottom edge must auto-scroll (%.0f -> %.0f)", y0, sb.scroll.y))
		s7c_ptr(v, 2, code_box.rect.x0 + 60.0, sb.rect.y1 + 20.0, now)
	}
}

// C8: (1) Typing in Composer after clicking Diff gives Cmd/Ctrl+A back to Composer;
//     (2) PageDown / arrows do NOT scroll Changes when Chat is the active pane.
@(test)
test_s7c_c8_keyboard_does_not_steal_from_composer_or_chat :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1400, 700)
		defer s7a_teardown(eng, v, hs)

		v.shell.panes.split_count = 2
		clear(&v.shell.panes.groups[0].tabs)
		append(&v.shell.panes.groups[0].tabs, ui.Pane_Kind.Chat)
		v.shell.panes.groups[0].active_tab = .Chat
		clear(&v.shell.panes.groups[1].tabs)
		append(&v.shell.panes.groups[1].tabs, ui.Pane_Kind.Changes)
		v.shell.panes.groups[1].active_tab = .Changes

		now := 2.0
		v.dirty = true
		_ = view_render_frame(v, now)
		sync_subscriptions(v)
		s7c_send_snap(v, 2)
		s7c_settle(v, &now)
		_ = s7c_answer_all_patches(v, hs, 0)
		s7c_settle(v, &now)

		sb := s7b_find_diff_scroll(v)
		code_box: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && strings.has_prefix(b.text, "code_") && b.rect.y0 > sb.rect.y0 + 40.0 && b.rect.y1 < sb.rect.y1 - 8.0 {
				code_box = b
				break
			}
		}
		testing.expect(t, code_box != nil)
		if code_box == nil do return

		// Click Diff, then type in Composer, then press Cmd/Ctrl+A -> must select Composer text, NOT Diff!
		v.shell.composer_focused = true
		s7c_ptr(v, 1, code_box.rect.x0 + 20.0, code_box.rect.y0 + 8.0, now)
		s7c_ptr(v, 2, code_box.rect.x0 + 20.0, code_box.rect.y0 + 8.0, now)
		s7c_settle(v, &now)

		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hello")
		s7c_settle(v, &now, 1)

		pri_mod: u32 = plat == .MacOS ? 8 : 2
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(plat, .A), modifiers = pri_mod})
		s7c_settle(v, &now, 1)

		testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer), "C8: Cmd/Ctrl+A after typing must select Composer text")
		testing.expect(t, !(v.shell.selection.active && v.shell.selection.region == .Diff), "C8: Cmd/Ctrl+A after typing must NOT select Diff")

		// Part 2: PageDown when Chat is active pane must NOT scroll Changes!
		ui.shell_clear_selection(&v.shell)
		v.shell.composer_focused = false
		v.shell.panes.active_group = 0
		y0 := sb.scroll.y
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(plat, .Page_Down)})
		testing.expect(t, abs(sb.scroll.y - y0) < 0.5, fmt.tprintf("C8: PageDown with Chat active must NOT scroll Changes (%.0f -> %.0f)", y0, sb.scroll.y))
	}
}

// C9: Clicking the already-highlighted scope (when auto-picked) keeps content and scroll position without flashing Loading.
@(test)
test_s7c_c9_clicking_highlighted_scope_no_loading_flash :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 6)
		s7c_settle(v, &now)
		_ = s7c_answer_all_patches(v, hs, 0)
		s7c_settle(v, &now)

		sb := s7b_find_diff_scroll(v)
		sb.scroll.y = 700
		sb.scroll_target.y = 700
		s7c_settle(v, &now)

		// Currently sh.git_scope == .Auto and server returned actual_scope == .Uncommitted.
		// Clicking "Uncommitted" must remember explicit choice without clearing files, showing Loading, or resetting scroll!
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		now += 0.02
		v.dirty = true
		_ = view_render_frame(v, now)

		testing.expect(t, !s7a_has_text(v, "Loading…"), "C9: clicking already-highlighted scope must NOT flash Loading")
		testing.expect_value(t, len(v.store.git_changed_files), 6)
		testing.expect(t, abs(sb.scroll.y - 700.0) < 2.0, fmt.tprintf("C9: scroll must stay at 700, got %.0f", sb.scroll.y))

		// When the explicit-scope snap arrives, scroll must STILL remain at 700!
		s7c_send_snap(v, 6)
		s7c_settle(v, &now)
		testing.expect(t, abs(sb.scroll.y - 700.0) < 2.0, fmt.tprintf("C9: scroll after snap must stay at 700, got %.0f", sb.scroll.y))
	}
}

// C10: Small fixes — sticky header full width + scrollbar visible, PathText truncates folder before filename,
//      navigator bottom cut note reachable, 5/6-digit line numbers widen gutter, viewport-intersecting
//      files prioritized ahead of offscreen files, chevron & Viewed a11y labels include file path.
@(test)
test_s7c_c10_small_fixes :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1200, 600)
	defer s7a_teardown(eng, v, hs)

	// 1. Navigator bottom cut note must be fully reachable when scrolled to bottom.
	now := 2.0
	s7c_send_snap(v, 300, "branch", "c1", "c5", `,"cut":true`)
	s7c_settle(v, &now)
	nav: ^ui.UI_Box
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && (.Scroll_Y in b.flags) && ui.rect_w(b.rect) > 208.0 && ui.rect_w(b.rect) < 216.0 {
			nav = b
			break
		}
	}
	testing.expect(t, nav != nil)
	if nav != nil {
		nav.scroll.y = 1e6
		nav.scroll_target.y = 1e6
		s7c_settle(v, &now)
		found_cut := false
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && strings.contains(b.text, "More files changed") {
				found_cut = true
				testing.expect(t, b.rect.y1 <= nav.rect.y1 + 1.0,
					fmt.tprintf("C10: nav cut note clipped at bottom (y1=%.1f > nav.y1=%.1f)", b.rect.y1, nav.rect.y1))
				break
			}
		}
		testing.expect(t, found_cut, "C10: nav cut note must exist")
	}

	// 2. Sticky header covers full diff_scroll width AND chevron/Viewed a11y labels include file path
	//    AND 6-digit line numbers widen the line-number column beyond 38dp.
	ui.changes_clear_session(&v.shell.changes)
	ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
	flush_shell_effects(v)
	s7c_send_snap(v, 2, "uncommitted", "HEAD", "working", "", 100)
	s7c_settle(v, &now)
	// Inject a patch starting at line 120000 so line numbers have 6 digits!
	big_ln_patch := strings.builder_make(0, 4096, context.temp_allocator)
	strings.write_string(&big_ln_patch, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -120000,1 +120000,80 @@\n")
	for i in 0 ..< 80 do fmt.sbprintf(&big_ln_patch, "+line_%d\n", i)
	cids, paths := s7b_collect_patch_calls(hs, 0)
	for c, i in cids {
		if paths[i] == "src/f_000.odin" {
			s7b_send_patch_result(v, c, strings.to_string(big_ln_patch))
		} else {
			s7b_send_patch_result(v, c, s7b_make_simple_patch(paths[i], 80))
		}
	}
	s7c_settle(v, &now)

	sb := s7b_find_diff_scroll(v)
	sb.scroll.y = 300
	sb.scroll_target.y = 300
	s7c_settle(v, &now)

	// Check sticky header spans full diff_scroll width (within 1dp)
	found_sticky_full := false
	found_a11y_viewed := false
	found_a11y_collapse := false
	found_wide_lnum := false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if (.Float_Y in b.flags) && b.rect.y0 <= sb.rect.y0 + 1.0 && ui.rect_h(b.rect) >= 31.0 && ui.rect_h(b.rect) <= 33.0 {
			if abs(ui.rect_w(b.rect) - ui.rect_w(sb.rect)) < 1.5 {
				found_sticky_full = true
			}
		}
		if b.role == .Button && strings.contains(b.aria.label, "src/f_000.odin") {
			if strings.contains(b.aria.label, "Viewed") do found_a11y_viewed = true
			if strings.contains(b.aria.label, "Collapse") do found_a11y_collapse = true
		}
		if b.text == "120015" && ui.rect_w(b.rect) > 38.5 {
			found_wide_lnum = true
		}
	}
	testing.expect(t, found_sticky_full, "C10: sticky header background must span full diff viewport width")
	testing.expect(t, found_a11y_viewed, "C10: Viewed button a11y label must include file path")
	testing.expect(t, found_a11y_collapse, "C10: Collapse button a11y label must include file path")
	testing.expect(t, found_wide_lnum, "C10: 6-digit line number must widen gutter column past 38dp")

	// 3. PathText truncates folder prefix before filename when section header is narrow.
	deep_path := "packages/very/deeply/nested/workspace/subdirectory/components/target_file.odin"
	view_resize(v, 700, 600, 1.0)
	{
		sid := proto.store_topic_sub_id(&v.store, .Git_Status)
		snap := fmt.tprintf(
			`{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1","rev":2,"scope":"uncommitted","machine":"m1","root":"/repo","range":{{"from":"HEAD","to":"working"}},"changedFiles":[{{"path":"%s","status":"modified","additions":12,"deletions":3}}]}}}}`,
			sid, deep_path,
		)
		view_handle_transport_frame(v, transmute([]u8)snap, true)
	}
	s7c_settle(v, &now)
	saw_intact_filename := false
	saw_truncated_dir := false
	for cmd in v.shell.draw_list.cmds {
		if cmd.kind == .Text {
			tc := cmd.text
			txt := string(v.shell.draw_list.text_arena[tc.text_offset : tc.text_offset + tc.text_len])
			if txt == "target_file.odin" do saw_intact_filename = true
			if strings.contains(txt, "packages/") && strings.contains(txt, "…") do saw_truncated_dir = true
		}
	}
	testing.expect(t, saw_intact_filename, "C10 PathText: filename must remain intact while folder truncates first")
	testing.expect(t, saw_truncated_dir, "C10 PathText: muted folder prefix must truncate with ellipsis before filename")

	// 4. Priority queue: a section intersecting the viewport must be requested before offscreen near sections,
	//    even when its top edge is scrolled far above the viewport (tall file).
	view_resize(v, 1200, 600, 1.0)
	s7c_settle(v, &now, 1)
	ui.changes_clear_session(&v.shell.changes)
	flush_shell_effects(v)
	mark_prio := len(hs.transport_sends)
	{
		// f_000 has 400 lines (~8000dp est? wait: capped at 8000dp) so scroll=1500 is inside f_000,
		// while f_001..f_006 are below viewport or near.
		sid := proto.store_topic_sub_id(&v.store, .Git_Status)
		b := strings.builder_make(0, 1024, context.temp_allocator)
		fmt.sbprintf(&b, `{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1","rev":3,"scope":"uncommitted","machine":"m1","root":"/repo","range":{{"from":"HEAD","to":"working"}},"changedFiles":[`, sid)
		// f_000: 60 lines (~1200dp), f_001..f_006: 5 lines each (~132dp each)
		strings.write_string(&b, `{"path":"src/tall_vis.odin","status":"modified","additions":60,"deletions":0}`)
		for i in 1 ..< 7 {
			fmt.sbprintf(&b, `,{{"path":"src/off_%02d.odin","status":"modified","additions":5,"deletions":0}}`, i)
		}
		strings.write_string(&b, `]}}`)
		raw := strings.to_string(b)
		view_handle_transport_frame(v, transmute([]u8)raw, true)
	}
	// Jump scroll straight to y=700 (still inside tall_vis, which spans 0..~1232, while off_01..off_06 sit below at 1232..2000!)
	sb2 := s7b_find_diff_scroll(v)
	if sb2 != nil {
		sb2.scroll.y = 700
		sb2.scroll_target.y = 700
	}
	s7c_settle(v, &now, 3)
	_, p_prio := s7b_collect_patch_calls(hs, mark_prio)
	testing.expect(t, len(p_prio) > 0 && p_prio[0] == "src/tall_vis.odin",
		fmt.tprintf("C10 priority: viewport-intersecting file must be dispatched first, got %v", p_prio))
}

// ============================================================================
// C11–C17: Split Diff Layout, Split Selection, Narrow Pane, Open File, Stress & Fuzz
// ============================================================================

// C11: Unified/Split segmented control defaults to Unified, persists across sessions without
// sending any server message, and preserves the top visible reading line via C4.
@(test)
test_s7c_c11_layout_toggle_and_session_persistence :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 720)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		// Seed 2 sessions so we can switch between them.
		s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		sess_snap := fmt.tprintf(`{{"kind":"snap","subId":"%s","topic":"sessions.list","data":{{"projects":[],"rows":[{{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563200000}},{{"id":"ses_2","title":"S2","run":"idle","updatedAt":1766563100000}}]}}}}`, s_sub)
		view_handle_transport_frame(v, transmute([]u8)sess_snap, true)

		s7c_send_snap(v, 1, add = 120)
		s7c_settle(v, &now)
		// Patch with alternating remove/add + same lines so Unified and Split have different row counts!
		pb := strings.builder_make(0, 8192, context.temp_allocator)
		strings.write_string(&pb, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,80 +1,80 @@\n")
		for i in 0 ..< 40 {
			fmt.sbprintf(&pb, "-old_pair_%03d\n+new_pair_%03d\n keep_ctx_%03d\n", i, i, i)
		}
		cids, _ := s7b_collect_patch_calls(hs, 0)
		for c in cids do s7b_send_patch_result(v, c, strings.to_string(pb))
		s7c_settle(v, &now)

		testing.expect_value(t, v.shell.changes_layout, ui.Changes_Diff_Layout.Unified)
		// Verify Split button sits left of Refresh button in header row.
		split_btn, ref_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == .Button && b.text == "Split" do split_btn = b
			if b.role == .Button && b.aria.label == "Refresh" do ref_btn = b
		}
		testing.expect(t, split_btn != nil && ref_btn != nil, "C11: Split and Refresh buttons must exist")
		if split_btn != nil && ref_btn != nil {
			testing.expect(t, split_btn.rect.x1 <= ref_btn.rect.x0 + 1.0, "C11: Unified/Split must be to the left of Refresh")
		}

		// Scroll into middle of file and record top visible line.
		sb := s7b_find_diff_scroll(v)
		sb.scroll.y = 700.0
		sb.scroll_target.y = 700.0
		s7c_settle(v, &now, 2)
		anchor_row_before := v.shell.changes.anchor.patch_row_idx
		testing.expect(t, v.shell.changes.anchor.valid && anchor_row_before > 10, "C11 setup: anchor must be inside file")

		// Click Split button -> must NOT send any transport messages and must anchor same row on SAME frame!
		mark := len(hs.transport_sends)
		if split_btn != nil {
			cx := (split_btn.rect.x0 + split_btn.rect.x1) * 0.5
			cy := (split_btn.rect.y0 + split_btn.rect.y1) * 0.5
			s7c_ptr(v, 1, cx, cy, now)
			s7c_ptr(v, 2, cx, cy, now + 0.01)
		}
		now += 0.02
		_ = view_render_frame(v, now)
		testing.expect_value(t, v.shell.changes_layout, ui.Changes_Diff_Layout.Split)
		testing.expect_value(t, len(hs.transport_sends), mark)
		// C4 across layout switch: anchored patch row stays at top (scroll adjusted because pairs collapsed vertically)!
		testing.expect(t, v.shell.changes.anchor.valid && v.shell.changes.anchor.layout == .Split, "C11: anchor must track Split layout")
		diff_pr := abs(int(v.shell.changes.anchor.patch_row_idx) - int(anchor_row_before))
		testing.expect(t, diff_pr <= 2, fmt.tprintf("C11+C4: layout switch drifted anchor row (%d -> %d)", anchor_row_before, v.shell.changes.anchor.patch_row_idx))

		// Switch session ses_1 -> ses_2 -> layout MUST stay Split!
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
		s7c_settle(v, &now, 2)
		testing.expect_value(t, v.shell.changes_layout, ui.Changes_Diff_Layout.Split)
	}
}

// C12: `proto.patch_split_rows` matches upstream `diff-lines.tsx:splitRows` on every case in `patch.cases.json`.
@(test)
test_s7c_c12_split_rows_upstream_parity :: proc(t: ^testing.T) {
	val, err := json.parse_string(PATCH_CASES_FIXTURE)
	testing.expect_value(t, err, json.Error.None)
	if err != .None do return
	defer json.destroy_value(val)

	root := val.(json.Object)
	cases := root["cases"].(json.Array)
	testing.expect(t, len(cases) >= 20, "C12: patch.cases.json must include split cases")

	saw_uneven_case := false
	for cval in cases {
		co := cval.(json.Object)
		cname := string(co["name"].(json.String))
		if cname == "split_add_then_remove_and_uneven_runs" do saw_uneven_case = true
		raw_patch := string(co["patch"].(json.String))
		exp_split := co["split"].(json.Array)

		parsed := proto.parse_patch(raw_patch)
		defer proto.parsed_patch_destroy(&parsed)

		got := proto.patch_split_rows(parsed.rows[:])
		defer delete(got)

		testing.expectf(t, len(got) == len(exp_split), "C12 case %s: split len got %d want %d", cname, len(got), len(exp_split))
		if len(got) != len(exp_split) do continue

		for sv, si in exp_split {
			so := sv.(json.Object)
			ek := string(so["kind"].(json.String))
			gs := got[si]
			if ek == "hunk" {
				testing.expectf(t, gs.kind == .Hunk, "C12 case %s[%d]: want hunk", cname, si)
				testing.expectf(t, gs.row == int(so["row"].(json.Float)), "C12 case %s[%d]: hunk row mismatch", cname, si)
			} else {
				testing.expectf(t, gs.kind == .Pair, "C12 case %s[%d]: want pair", cname, si)
				lv, has_l := so["left"]
				rv, has_r := so["right"]
				testing.expectf(t, gs.has_left == has_l, "C12 case %s[%d]: has_left mismatch", cname, si)
				testing.expectf(t, gs.has_right == has_r, "C12 case %s[%d]: has_right mismatch", cname, si)
				if has_l do testing.expectf(t, gs.left == int(lv.(json.Float)), "C12 case %s[%d]: left mismatch", cname, si)
				if has_r do testing.expectf(t, gs.right == int(rv.(json.Float)), "C12 case %s[%d]: right mismatch", cname, si)
			}
		}
	}
	testing.expect(t, saw_uneven_case, "C12: split_add_then_remove_and_uneven_runs fixture must exist")
}

// C13: Split rendering — equal halves with center hairline, empty half secondary fill (alpha 0.4),
// independent wrapping per side with max height, full-width hunk, 6-digit gutter width, and edge notes.
@(test)
test_s7c_c13_split_rendering_wrap_and_empty_halves :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 720)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		ui.shell_set_changes_layout(&v.shell, .Split)
		sid := proto.store_topic_sub_id(&v.store, .Git_Status)
		snap := fmt.tprintf(
			`{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{{"from":"HEAD","to":"working"}},"branch":"feat/split","baseBranch":"main","changedFiles":[{{"path":"src/paired.odin","status":"M","additions":4,"deletions":2}},{{"path":"assets/pic.png","status":"M","additions":0,"deletions":0,"binary":true}}]}}}}`,
			sid,
		)
		view_handle_transport_frame(v, transmute([]u8)snap, true)
		s7c_settle(v, &now)

		long_right := strings.repeat("long_right_token_", 14, context.temp_allocator)
		patch := fmt.tprintf(
			"diff --git a/src/paired.odin b/src/paired.odin\n--- a/src/paired.odin\n+++ b/src/paired.odin\n@@ -100000,3 +100000,5 @@ split_fn\n keep_before\n-short_old\n+%s\n+extra_added_only\n keep_after\n",
			long_right,
		)
		cids, _ := s7b_collect_patch_calls(hs, 0)
		for c in cids do s7b_send_patch_result(v, c, patch)
		s7c_settle(v, &now)

		// Verify wrap cache is in Split layout and `short_old` paired with wrapped `long_right` produced multiple visual sub-rows!
		wc, has_wc := v.shell.changes.section_wraps["src/paired.odin"]
		testing.expect(t, has_wc && wc.layout == .Split, "C13: wrap cache must record Split layout")
		if has_wc {
			testing.expect(t, wc.num_col_w > 38.5, fmt.tprintf("C13: 6-digit line number must widen Split gutter, got %.1f", wc.num_col_w))
			// Pair with `short_old` (left) + wrapped `long_right` (right) must have continuation sub-rows where left_has_seg == false!
			saw_wrap_cont := false
			saw_empty_left := false
			for vr in wc.rows {
				if vr.kind == .Line && vr.has_left && !vr.left_has_seg && vr.has_right && vr.right_has_seg {
					saw_wrap_cont = true
				}
				if vr.kind == .Line && !vr.has_left && vr.has_right {
					saw_empty_left = true
				}
			}
			testing.expect(t, saw_wrap_cont, "C13: long right line paired with short left line must wrap and match taller height")
			testing.expect(t, saw_empty_left, "C13: extra added line must leave left half empty")
		}

		// Verify binary file still renders Binary note in Split mode, and hunk spans full width.
		testing.expect(t, s7a_has_text(v, "Binary file"), "C13: binary notice must match Unified")
		sb := s7b_find_diff_scroll(v)
		found_hunk_full := false
		found_empty_fill := false
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if strings.has_prefix(b.text, "@@ -100000") && abs(ui.rect_w(b.rect) - ui.rect_w(sb.rect)) < 2.0 {
				found_hunk_full = true
			}
			if abs(b.style.background_color.a - 0.4) < 0.02 && ui.rect_h(b.rect) == ui.CHANGES_CODE_ROW_H_DP &&
			   ui.rect_w(b.rect) > ui.rect_w(sb.rect) * 0.45 && ui.rect_w(b.rect) < ui.rect_w(sb.rect) * 0.52 {
				found_empty_fill = true
			}
		}
		testing.expect(t, found_hunk_full, "C13: hunk row must span full diff width in Split layout")
		testing.expect(t, found_empty_fill, "C13: empty half must paint secondary surface at 0.4 opacity")
	}
}

// C14: Split-side selection stays strictly on pressed side even when dragged across center divider;
// copied text omits empty halves and opposite-side lines; Cmd/Ctrl+A selects active side (default Right);
// switching layout clears Diff selection.
@(test)
test_s7c_c14_split_side_selection_copy_and_select_all :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 720)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		ui.shell_set_changes_layout(&v.shell, .Split)
		s7c_send_snap(v, 1, add = 6)
		s7c_settle(v, &now)

		patch := "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,4 +1,5 @@\n same_top\n-old_only_1\n-old_only_2\n+new_only_1\n+new_only_2\n+new_only_3\n same_bot\n"
		cids, _ := s7b_collect_patch_calls(hs, 0)
		for c in cids do s7b_send_patch_result(v, c, patch)
		s7c_settle(v, &now)

		// Find Diff_Viewer target rect
		tgt_rect: ui.Rect
		for tgt in v.shell.sel_targets {
			if tgt.kind == .Diff_Viewer && tgt.content_box != nil {
				tgt_rect = tgt.content_box.rect
				break
			}
		}
		testing.expect(t, !ui.rect_is_empty(tgt_rect), "C14 setup: Diff_Viewer target must exist")
		half_w := (ui.rect_w(tgt_rect) - 1.0) * 0.5
		left_code_x := tgt_rect.x0 + 60.0
		right_code_x := tgt_rect.x0 + half_w + 1.0 + 60.0

		// 1. Default Cmd/Ctrl+A without clicking any side -> selects NEW (Right) side!
		ok_all := ui.shell_select_all_in_diff_section(&v.shell, &v.store)
		testing.expect(t, ok_all, "C14: Cmd/Ctrl+A must select in Split")
		testing.expect_value(t, v.shell.selection.anchor.diff_side, ui.Diff_Side.Right)
		right_all := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect_value(t, right_all, "same_top\nnew_only_1\nnew_only_2\nnew_only_3\nsame_bot")

		// 2. Drag starting on LEFT side (`same_top`) down and ACROSS center divider onto RIGHT side (`same_bot`)!
		//    Selection MUST remain strictly `.Left` and copy must NOT contain `new_only_*` or blank lines!
		y_row1 := tgt_rect.y0 + ui.CHANGES_HUNK_ROW_H_DP + 10.0 // same_top
		y_row5 := tgt_rect.y0 + ui.CHANGES_HUNK_ROW_H_DP + 4.0 * ui.CHANGES_CODE_ROW_H_DP + 10.0 // same_bot
		s7c_ptr(v, 1, left_code_x, y_row1, now)
		s7c_ptr(v, 0, right_code_x + 80.0, y_row5, now + 0.02)
		s7c_ptr(v, 2, right_code_x + 80.0, y_row5, now + 0.04)
		now += 0.06
		_ = view_render_frame(v, now)

		testing.expect(t, v.shell.selection.active, "C14: left drag must create selection")
		testing.expect_value(t, v.shell.selection.anchor.diff_side, ui.Diff_Side.Left)
		testing.expect_value(t, v.shell.selection.focus.diff_side, ui.Diff_Side.Left)
		left_copied := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect(t, strings.contains(left_copied, "old_only_1") && strings.contains(left_copied, "old_only_2"),
			fmt.tprintf("C14: left drag copy must include old lines, got %q", left_copied))
		testing.expect(t, !strings.contains(left_copied, "new_only"),
			fmt.tprintf("C14: left drag copy must NEVER include right-side lines, got %q", left_copied))
		testing.expect(t, !strings.contains(left_copied, "\n\n"),
			fmt.tprintf("C14: left drag copy must NOT emit blank lines for empty half, got %q", left_copied))

		// 3. Cmd/Ctrl+A after interacting with Left side -> selects LEFT side!
		ok_all_left := ui.shell_select_all_in_diff_section(&v.shell, &v.store)
		testing.expect(t, ok_all_left)
		testing.expect_value(t, v.shell.selection.anchor.diff_side, ui.Diff_Side.Left)
		left_all := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect_value(t, left_all, "same_top\nold_only_1\nold_only_2\nsame_bot")

		// 4. Switching layout (Split -> Unified) MUST clear selection!
		ui.shell_set_changes_layout(&v.shell, .Unified)
		testing.expect(t, !v.shell.selection.active, "C14: switching layout must clear Diff selection")
	}
}

// C15: Narrow pane (< 560dp) collapses Branch / >100-file navigator into a 32dp top bar;
// expands above diffs capped at 60% remaining height; file pick closes, commit pick keeps open;
// default open when >100 unpicked or 0 files; scope change resets rule; widening restores 2 columns;
// Uncommitted <= 100 files unaffected.
@(test)
test_s7c_c15_narrow_pane_navigator :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		// Split 2 panes at 1100x700 -> rail ~240 + 2 panes -> Changes pane width ~420dp (< 560dp)!
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1100, 700)
		defer s7a_teardown(eng, v, hs)

		v.shell.panes.split_count = 2
		clear(&v.shell.panes.groups[0].tabs)
		append(&v.shell.panes.groups[0].tabs, ui.Pane_Kind.Chat)
		v.shell.panes.groups[0].active_tab = .Chat
		clear(&v.shell.panes.groups[1].tabs)
		append(&v.shell.panes.groups[1].tabs, ui.Pane_Kind.Changes)
		v.shell.panes.groups[1].active_tab = .Changes

		now := 2.0
		// 1. Uncommitted <= 100 files: NO narrow bar!
		s7c_send_snap(v, 3, "uncommitted", "HEAD", "working")
		s7c_settle(v, &now)
		testing.expect(t, !s7a_has_text(v, "Commits and files"), "C15: Uncommitted <= 100 files must not show narrow navigator bar")

		// 2. Branch scope with commits & files: 32dp bar appears, collapsed by default!
		ui.shell_set_git_scope(&v.shell, &v.store, .Branch)
		flush_shell_effects(v)
		commits_extra := `,"commits":[{"id":"c1","short":"1111111","title":"Fix narrow bar","author":"Ann","at":1766563200000},{"id":"c2","short":"2222222","title":"Init split","author":"Ben","at":1766563100000}]`
		s7c_send_snap(v, 5, "branch", "main", "c1", commits_extra)
		s7c_settle(v, &now)

		find_bar :: proc(v: ^View) -> ^ui.UI_Box {
			for _, b in v.shell.ui.box_cache {
				if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button && b.aria.label == "Commits and files" {
					return b
				}
			}
			return nil
		}
		find_nav :: proc(v: ^View) -> ^ui.UI_Box {
			for _, b in v.shell.ui.box_cache {
				if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Group && b.aria.label == "Commits and files" {
					return b
				}
			}
			return nil
		}

		bar := find_bar(v)
		testing.expect(t, bar != nil, "C15: narrow Branch pane must show 32dp Commits and files bar")
		if bar != nil {
			testing.expect(t, abs(ui.rect_h(bar.rect) - 32.0) < 1.0, fmt.tprintf("C15: bar height must be 32dp, got %.1f", ui.rect_h(bar.rect)))
			testing.expect(t, !bar.aria.expanded, "C15: narrow bar must be collapsed by default when files > 0")
		}
		testing.expect(t, find_nav(v) == nil, "C15: navigator must be hidden while collapsed")

		// 3. Click bar -> expands navigator ABOVE diffs, height <= 60% of remaining space!
		if bar != nil {
			s7c_ptr(v, 1, (bar.rect.x0 + bar.rect.x1) * 0.5, (bar.rect.y0 + bar.rect.y1) * 0.5, now)
			s7c_ptr(v, 2, (bar.rect.x0 + bar.rect.x1) * 0.5, (bar.rect.y0 + bar.rect.y1) * 0.5, now + 0.01)
		}
		s7c_settle(v, &now, 2)
		nav := find_nav(v)
		sb := s7b_find_diff_scroll(v)
		testing.expect(t, nav != nil && sb != nil, "C15: expanded navigator and diff scroll must both exist")
		if nav != nil && sb != nil {
			testing.expect(t, nav.rect.y1 <= sb.rect.y0 + 2.0, "C15: expanded navigator must sit ABOVE diffs")
			avail := (sb.rect.y1 - nav.rect.y0)
			testing.expect(t, ui.rect_h(nav.rect) <= avail * 0.60 + 2.0,
				fmt.tprintf("C15: expanded navigator height %.1f exceeded 60%% of %.1f", ui.rect_h(nav.rect), avail))
		}

		// 4. Pick a commit -> navigator STAYS OPEN and commit title appears on bar!
		ui.shell_set_git_commit(&v.shell, &v.store, "c1")
		flush_shell_effects(v)
		s7c_send_snap(v, 5, "branch", "c2", "c1", fmt.tprintf(`,"commit":"c1"%s`, commits_extra))
		s7c_settle(v, &now, 2)
		testing.expect(t, find_nav(v) != nil, "C15: picking a commit must NOT collapse narrow navigator")
		testing.expect(t, s7a_has_text(v, "Fix narrow bar"), "C15: picked commit title must appear on narrow bar")

		// 5. Pick a file -> navigator COLLAPSES and file path appears on bar!
		ui.changes_jump_to_file(&v.shell, &v.store, "src/f_002.odin")
		s7c_settle(v, &now, 2)
		testing.expect(t, find_nav(v) == nil, "C15: picking a file must collapse narrow navigator")

		// 6. Switching scope resets narrow_nav_has_choice back to default rule!
		//    In Branch with 0 changed files (but commits present), default MUST be expanded!
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		s7c_send_snap(v, 2, "uncommitted", "HEAD", "working")
		s7c_settle(v, &now, 1)
		ui.shell_set_git_scope(&v.shell, &v.store, .Branch)
		flush_shell_effects(v)
		s7c_send_snap(v, 0, "branch", "main", "c1", commits_extra)
		s7c_settle(v, &now, 2)
		testing.expect(t, find_nav(v) != nil, "C15: after scope switch, 0-file Branch must default to expanded")

		// 7. >100 files unpicked in narrow pane -> defaults to expanded!
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		s7c_send_snap(v, 105, "uncommitted", "HEAD", "working")
		s7c_settle(v, &now, 2)
		testing.expect(t, find_nav(v) != nil, "C15: >100 files unpicked in narrow pane must default to expanded")

		// 8. Widening pane >= 560dp restores 2-column side-by-side layout!
		view_resize(v, 1600, 700, 1.0)
		s7c_settle(v, &now, 2)
		testing.expect(t, find_bar(v) == nil, "C15: widening pane >= 560dp must hide narrow bar")
		wide_nav := find_nav(v)
		wide_sb := s7b_find_diff_scroll(v)
		testing.expect(t, wide_nav != nil && wide_sb != nil && wide_nav.rect.x1 <= wide_sb.rect.x0 + 2.0,
			"C15: widening pane >= 560dp must restore left/right 2-column layout")
	}
}

// C16: Clicking a diff section path opens that file in Files pane using `path_appended(git_root, path)`
// on both POSIX and Windows roots, leaves `files_browse_path` untouched, underlines filename & shows
// "Open file" hover tooltip with 0 idle frames, and works for deleted files too.
@(test)
test_s7c_c16_open_file_from_diff_header :: proc(t: ^testing.T) {
	cases := [2]struct {
		plat:     proto.Platform_Kind,
		git_root: string,
		rel_path: string,
		expected: string,
	}{
		{.MacOS, "/work/repo", "src/ui/widget.odin", "/work/repo/src/ui/widget.odin"},
		{.Windows, `C:\work\repo`, "src/ui/widget.odin", `C:\work\repo\src\ui\widget.odin`},
	}

	for tc in cases {
		eng, v, hs := s7b_setup_changes_view(tc.plat, .En, 1280, 720)
		defer s7a_teardown(eng, v, hs)

		// Set an existing files_browse_path to confirm C16 does NOT modify it.
		ui.shell_set_files_browse_path(&v.shell, &v.store, "/other/tree/root")
		flush_shell_effects(v)

		now := 2.0
		sid := proto.store_topic_sub_id(&v.store, .Git_Status)
		escaped_root, _ := strings.replace_all(tc.git_root, `\`, `\\`, context.temp_allocator)
		snap := fmt.tprintf(
			`{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"%s","range":{{"from":"HEAD","to":"working"}},"changedFiles":[{{"path":"%s","status":"D","additions":0,"deletions":12}}]}}}}`,
			sid, escaped_root, tc.rel_path,
		)
		view_handle_transport_frame(v, transmute([]u8)snap, true)
		s7c_settle(v, &now)

		// Find section header path button
		path_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button &&
			   strings.contains(b.aria.label, "Open file") && b.text == tc.rel_path {
				path_btn = b
				break
			}
		}
		testing.expect(t, path_btn != nil, "C16: diff section path must be a clickable Open file button")
		if path_btn == nil do continue

		// Hover path -> must show "Open file" tooltip, underline filename, and settle to 0 idle frames!
		cx := (path_btn.rect.x0 + path_btn.rect.x1) * 0.5
		cy := (path_btn.rect.y0 + path_btn.rect.y1) * 0.5
		s7c_ptr(v, 0, cx, cy, now)
		now += 0.05
		_ = view_render_frame(v, now)
		testing.expect(t, s7a_has_text(v, "Open file"), "C16: hovering path must show Open file tooltip")
		// Settle hover tween, then check 0 idle frames!
		for _ in 0 ..< 15 {
			now += 0.05
			if !view_render_frame(v, now) do break
		}
		more := view_render_frame(v, now + 0.5)
		testing.expect(t, !more, "C16: settled hover tooltip must produce 0 idle frames")

		// Click deleted file path -> opens Files tab, sends files.read with path_appended(git_root, rel_path), preserves files_browse_path!
		mark := len(hs.transport_sends)
		s7c_ptr(v, 1, cx, cy, now + 0.6)
		s7c_ptr(v, 2, cx, cy, now + 0.61)
		now += 0.65
		_ = view_render_frame(v, now)

		testing.expect_value(t, v.shell.panes.groups[v.shell.panes.active_group].active_tab, ui.Pane_Kind.Files)
		testing.expect_value(t, v.shell.files_browse_path, "/other/tree/root")
		escaped_expected, _ := strings.replace_all(tc.expected, `\`, `\\`, context.temp_allocator)
		cid, _ := s7a_find_call_id(hs, "files.read", escaped_expected, mark)
		testing.expect(t, len(cid) > 0, fmt.tprintf("C16: expected files.read for %q", tc.expected))

		// Feed files.tree snap (mirroring real server response when Files tab opens) and error for deleted file.
		ft_sub := proto.store_topic_sub_id(&v.store, .Files_Tree)
		if len(ft_sub) > 0 {
			ft_snap := fmt.tprintf(`{{"kind":"snap","subId":"%s","topic":"files.tree","data":{{"session":"ses_1","path":"/other/tree/root","entries":[]}}}}`, ft_sub)
			view_handle_transport_frame(v, transmute([]u8)ft_snap, true)
		}
		if len(cid) > 0 {
			err_frame := fmt.tprintf(`{{"kind":"error","callId":"%s","code":"not_found","message":"ENOENT: deleted file"}}`, cid)
			view_handle_transport_frame(v, transmute([]u8)err_frame, true)
			now += 0.05
			_ = view_render_frame(v, now)
			testing.expect(t, s7a_has_text(v, "ENOENT: deleted file"), "C16: deleted file read error must appear in Files pane")
		}
	}
}

// C17: 100 files x 500 lines = 50,000 lines in Split layout:
// bounded UI_Box count, scrollable to bottom, 0 idle frames over 1s, 0 re-wraps when width unchanged, 0 leaks.
@(test)
test_s7c_c17_split_50k_lines_stress_and_idle :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1280, 760)
	defer s7a_teardown(eng, v, hs)

	now := 2.0
	ui.shell_set_changes_layout(&v.shell, .Split)
	s7c_send_snap(v, 100, "uncommitted", "HEAD", "working", "", 500)
	s7c_settle(v, &now, 2)

	// Build one 500-line patch template (250 removed + 250 added -> paired + context = 500 lines) and seed all 100 files = 50,000 lines!
	pb := strings.builder_make(0, 16384, context.temp_allocator)
	strings.write_string(&pb, "diff --git a/src/bulk.odin b/src/bulk.odin\n--- a/src/bulk.odin\n+++ b/src/bulk.odin\n@@ -1,350 +1,350 @@\n")
	for i in 0 ..< 100 {
		fmt.sbprintf(&pb, " ctx_%03d := %d\n-old_a_%03d := %d\n-old_b_%03d := %d\n+new_a_%03d := %d\n+new_b_%03d := %d\n",
			i, i, i, i, i, i, i, i, i, i)
	}
	big_patch := strings.to_string(pb) // 500 Diff_Row lines per file -> 50,000 lines total!

	for fi in 0 ..< 100 {
		path := fmt.tprintf("src/f_%03d.odin", fi)
		pe, ok := &v.shell.changes.patches[path]
		if !ok {
			v.shell.changes.patches[strings.clone(path)] = ui.Patch_Entry{}
			pe = &v.shell.changes.patches[path]
		}
		pe.parsed = proto.parse_patch(big_patch, clone_raw = true)
		pe.has_loaded = true
		pe.status = .Ready
		pe.content_rev = 1
		pe.loaded_read_seq = v.store.git_read_seq
		pe.want_read_seq = v.store.git_read_seq
	}

	v.dirty = true
	now += 0.05
	_ = view_render_frame(v, now)

	// Record wrap count after initial layout of all 100 files (50,000 lines).
	wraps_after_init := v.shell.changes.total_wrap_count
	testing.expect(t, wraps_after_init == 100, fmt.tprintf("C17 50k: expected 100 initial wraps, got %d", wraps_after_init))

	sb := s7b_find_diff_scroll(v)
	testing.expect(t, sb != nil)
	if sb == nil do return

	// Scroll across multiple positions all the way to the very bottom without changing width.
	max_live_boxes := 0
	max_diff_only_boxes := 0
	for frac in ([?]f32{0.0, 0.25, 0.5, 0.75, 1.0}) {
		max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
		sb.scroll.y = max_sy * frac
		sb.scroll_target.y = sb.scroll.y
		v.dirty = true
		now += 0.05
		_ = view_render_frame(v, now)
		live := 0
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index do live += 1
		}
		if live > max_live_boxes do max_live_boxes = live
		if frac > 0.0 && live > max_diff_only_boxes do max_diff_only_boxes = live
	}

	// Strictly bounded regardless of 50,000 lines (at frac=0 includes 100 summary rows; scrolled into diffs < 700 boxes).
	testing.expect(t, max_live_boxes < 1200, fmt.tprintf("C17 50k Split: live UI_Box count exploded to %d (must stay < 1200)", max_live_boxes))
	testing.expect(t, max_diff_only_boxes < 700, fmt.tprintf("C17 50k Split: diff-only live UI_Box count %d >= 700", max_diff_only_boxes))
	testing.expect_value(t, v.shell.changes.total_wrap_count, wraps_after_init) // 0 re-wraps when width unchanged!
	testing.expect(t, s7a_has_text(v, "src/f_099.odin"), "C17 50k Split: must scroll all the way to last file")

	// Settle any animations, then verify strict 0 idle frames over 1.0s!
	for _ in 0 ..< 20 {
		now += 0.05
		if !view_render_frame(v, now) do break
	}
	frames_before := v.frames_rendered
	for _ in 0 ..< 20 {
		now += 0.05
		more := view_render_frame(v, now)
		testing.expect(t, !more, "C17 50k Split: idle view must return false")
	}
	testing.expect_value(t, v.frames_rendered, frames_before)
}

// C17: Expanded randomized fuzz across scope/commit/endpoint changes, layout toggles, width resizes
// (crossing 560dp), scrolling, collapse/view, and stale out-of-order patch replies.
// At the end of every round, drains all pending requests and asserts 0 near-viewport Loading sections and 0 in-flight!
@(test)
test_s7c_c17_expanded_random_fuzz :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1200, 680)
	defer s7a_teardown(eng, v, hs)

	rng: u64 = 0x57c_f022_cafe_1234
	next_u32 :: proc(state: ^u64) -> u32 {
		x := state^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		state^ = x
		return u32(x & 0xffff_ffff)
	}

	In_Flight_Rec :: struct {
		cid:  string,
		path: string,
	}
	in_flight := make([dynamic]In_Flight_Rec)
	defer {
		for r in in_flight {
			delete(r.cid)
			delete(r.path)
		}
		delete(in_flight)
	}

	file_pool := [12]string{
		"src/a.odin", "src/b.odin", "src/c.odin", "src/d.odin",
		"src/ui/e.odin", "src/ui/f.odin", "src/ui/g.odin", "src/ui/h.odin",
		"bin/icon.png", "scripts/mode.sh", "docs/readme.md", "src/last.odin",
	}
	commits_pool := [3]string{"", "c1", "c2"}
	widths_pool := [4]f32{500, 740, 1100, 1440}

	send_status :: proc(
		v: ^View,
		scope: proto.Git_Scope,
		commit: string,
		n_files: int,
		rev: int,
		pool: []string,
		from_ref, to_ref: string,
		is_replace: bool,
	) {
		b := strings.builder_make(0, 2048, context.temp_allocator)
		scope_s := scope == .Branch ? "branch" : "uncommitted"
		sub_id := proto.store_topic_sub_id(&v.store, .Git_Status)
		if is_replace {
			fmt.sbprintf(&b, `{{"kind":"ops","subId":"%s","ops":[{{"op":"replace_git",`, sub_id)
		} else {
			fmt.sbprintf(&b, `{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1",`, sub_id)
		}
		fmt.sbprintf(&b, `"rev":%d,"scope":"%s","machine":"m1","root":"/repo","range":{{"from":"%s","to":"%s"}},"branch":"feat/fuzz","baseBranch":"main"`, rev, scope_s, from_ref, to_ref)
		if len(commit) > 0 do fmt.sbprintf(&b, `,"commit":"%s"`, commit)
		if scope == .Branch {
			strings.write_string(&b, `,"commits":[{"id":"c1","short":"1111111","title":"C1","author":"A","at":1766563200000},{"id":"c2","short":"2222222","title":"C2","author":"B","at":1766563100000}]`)
		}
		strings.write_string(&b, `,"changedFiles":[`)
		for i := 0; i < n_files && i < len(pool); i += 1 {
			if i > 0 do strings.write_byte(&b, ',')
			if pool[i] == "bin/icon.png" {
				fmt.sbprintf(&b, `{{"path":"%s","status":"M","additions":0,"deletions":0,"binary":true}}`, pool[i])
			} else {
				fmt.sbprintf(&b, `{{"path":"%s","status":"M","additions":%d,"deletions":2}}`, pool[i], 6 + (i % 5))
			}
		}
		if is_replace {
			strings.write_string(&b, `]}]}`)
		} else {
			strings.write_string(&b, `]}}`)
		}
		raw := strings.to_string(b)
		view_handle_transport_frame(v, transmute([]u8)raw, true)
	}

	cur_scope := proto.Git_Scope.Uncommitted
	cur_commit := ""
	cur_rev := 1
	cur_n_files := 8
	cur_from := "HEAD"
	cur_to := "working"
	t_now: f64 = 2.0
	send_cursor := len(hs.transport_sends)

	send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_from, cur_to, false)
	_ = view_render_frame(v, t_now)

	// 6 rounds x 250 steps = 1,500 randomized steps; end of EVERY round drains all requests & verifies zero stuck Loading!
	for round in 0 ..< 6 {
		for step in 0 ..< 250 {
			t_now += 0.03
			op := next_u32(&rng) % 14
			switch op {
			case 0: // Switch scope (Uncommitted <-> Branch) WITHOUT clearing in_flight so stale replies test C1!
				cur_scope = cur_scope == .Uncommitted ? .Branch : .Uncommitted
				cur_commit = ""
				cur_rev = 1
				cur_from = cur_scope == .Branch ? "main" : "HEAD"
				cur_to = cur_scope == .Branch ? "c1" : "working"
				ui.shell_set_git_scope(&v.shell, &v.store, cur_scope)
				flush_shell_effects(v)
				send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_from, cur_to, false)
			case 1: // Pick commit in Branch scope
				if cur_scope == .Branch {
					cur_commit = commits_pool[next_u32(&rng) % u32(len(commits_pool))]
					cur_rev = 1
					cur_from = "main"
					cur_to = len(cur_commit) > 0 ? cur_commit : "c1"
					ui.shell_set_git_commit(&v.shell, &v.store, cur_commit)
					flush_shell_effects(v)
					send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_from, cur_to, false)
				}
			case 2: // Same-scope endpoint move (from/to changes, tests C2!)
				cur_rev += 1
				cur_to = (step % 2 == 0) ? "working" : fmt.tprintf("c_%d", step)
				cur_n_files = int(4 + (next_u32(&rng) % 9))
				send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_from, cur_to, true)
			case 3: // Toggle Unified <-> Split layout (tests C11/C13/C14!)
				next_l := v.shell.changes_layout == .Unified ? ui.Changes_Diff_Layout.Split : ui.Changes_Diff_Layout.Unified
				ui.shell_set_changes_layout(&v.shell, next_l)
			case 4: // Resize window width (crosses 560dp narrow breakpoint, tests C4/C15!)
				w := widths_pool[next_u32(&rng) % u32(len(widths_pool))]
				view_resize(v, w, 680, 1.0)
			case 5: // Toggle open/collapsed
				p := file_pool[next_u32(&rng) % u32(len(file_pool))]
				ui.changes_set_opened(&v.shell, p, !v.shell.changes.opened[p])
			case 6: // Toggle Viewed
				p := file_pool[next_u32(&rng) % u32(len(file_pool))]
				ui.changes_set_viewed(&v.shell, p, !ui.changes_section_is_viewed(&v.shell.changes, p))
			case 7: // Random scroll
				if sb := s7b_find_diff_scroll(v); sb != nil {
					sb.scroll.y = f32(next_u32(&rng) % 1000)
					sb.scroll_target.y = sb.scroll.y
					ui.changes_clear_jump(&v.shell.changes)
					v.dirty = true
				}
			case 8: // Jump to file
				if len(v.store.git_changed_files) > 0 {
					idx := int(next_u32(&rng) % u32(len(v.store.git_changed_files)))
					ui.changes_jump_to_file(&v.shell, &v.store, v.store.git_changed_files[idx].path)
				}
			case 9, 10, 11: // Out-of-order patch reply (including stale replies from earlier scopes!)
				if len(in_flight) > 0 {
					idx := int(next_u32(&rng) % u32(len(in_flight)))
					rec := in_flight[idx]
					ordered_remove(&in_flight, idx)
					if op == 11 {
						s7b_send_patch_error(v, rec.cid, "transient err")
					} else {
						n_lines := int(4 + (next_u32(&rng) % 20))
						s7b_send_patch_result(v, rec.cid, s7b_make_simple_patch(rec.path, n_lines, fmt.tprintf("r%ds%d", round, step)))
					}
					delete(rec.cid)
					delete(rec.path)
				}
			case 12: // Advance past 150ms dwell
				t_now += 0.16
			case 13: // Toggle narrow nav open/closed manually if narrow
				v.shell.changes.narrow_nav_has_choice = true
				v.shell.changes.narrow_nav_open = !v.shell.changes.narrow_nav_open
				v.dirty = true
			}

			_ = view_render_frame(v, t_now)
			new_cids, new_paths := s7b_collect_patch_calls(hs, send_cursor)
			send_cursor = len(hs.transport_sends)
			for i := 0; i < len(new_cids); i += 1 {
				append(&in_flight, In_Flight_Rec{
					cid  = strings.clone(new_cids[i]),
					path = strings.clone(new_paths[i]),
				})
			}

			// Invariant: in-flight concurrency NEVER exceeds 4 and 0 UI key conflicts!
			active_loading := 0
			for _, pe in v.shell.changes.patches {
				if pe.status == .Loading && len(pe.latest_call_id) > 0 do active_loading += 1
			}
			testing.expectf(t, active_loading <= ui.CHANGES_PATCH_CONCURRENCY_MAX,
				"C17 fuzz r%d s%d: active_loading=%d > 4", round, step, active_loading)
			testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))

			if len(hs.transport_sends) > 256 {
				for s in hs.transport_sends do delete(s)
				clear(&hs.transport_sends)
				send_cursor = 0
			}
			free_all(context.temp_allocator)
		}

		// End of round: answer ALL pending requests (and any follow-ups dispatched after them) until quiet!
		for drain in 0 ..< 24 {
			t_now += 0.2
			v.dirty = true
			_ = view_render_frame(v, t_now)
			new_cids, new_paths := s7b_collect_patch_calls(hs, send_cursor)
			send_cursor = len(hs.transport_sends)
			for i := 0; i < len(new_cids); i += 1 {
				append(&in_flight, In_Flight_Rec{
					cid  = strings.clone(new_cids[i]),
					path = strings.clone(new_paths[i]),
				})
			}
			if len(in_flight) == 0 do break
			for rec in in_flight {
				s7b_send_patch_result(v, rec.cid, s7b_make_simple_patch(rec.path, 12, fmt.tprintf("drain_%d_%d", round, drain)))
				delete(rec.cid)
				delete(rec.path)
			}
			clear(&in_flight)
			free_all(context.temp_allocator)
		}
		t_now += 0.2
		v.dirty = true
		_ = view_render_frame(v, t_now)

		// Round-end assertions: ZERO in-flight requests AND ZERO near-viewport sections stuck in Loading!
		in_flight_left := 0
		stuck_near_loading := 0
		for _, pe in v.shell.changes.patches {
			if pe.status == .Loading && len(pe.latest_call_id) > 0 do in_flight_left += 1
			if pe.near_now && pe.status == .Loading do stuck_near_loading += 1
		}
		testing.expectf(t, in_flight_left == 0, "C17 fuzz round %d end: %d requests still in-flight", round, in_flight_left)
		testing.expectf(t, stuck_near_loading == 0, "C17 fuzz round %d end: %d near-viewport sections stuck Loading", round, stuck_near_loading)
	}
}

// ============================================================================
// S7 Closing Round (D1–D6) Verification Suite
// ============================================================================

@(private)
s7d_find_changes_nav :: proc(v: ^View) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && (.Scroll_Y in b.flags) &&
		   ui.rect_w(b.rect) > 208.0 && ui.rect_w(b.rect) < 216.0 {
			return b
		}
	}
	return nil
}

@(private)
s7d_find_diff_line_rel_y :: proc(v: ^View, needle: string) -> (rel_y: f32, found: bool) {
	sb := s7b_find_diff_scroll(v)
	if sb == nil do return 0, false
	best := f32(1e9)
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text != needle do continue
		if b.rect.x0 < sb.rect.x0 do continue
		if b.rect.y0 < best {
			best = b.rect.y0
			found = true
		}
	}
	if !found do return 0, false
	return best - sb.rect.y0, true
}

@(private)
s7d_build_added_file_patch :: proc(path: string, lines: []string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(0, len(lines) * 24 + 128, allocator)
	fmt.sbprintf(&b, "diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n", path, path, path, len(lines))
	for ln in lines {
		strings.write_byte(&b, '+')
		strings.write_string(&b, ln)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// D1: Duplicate lines (empty lines / `}`) at the viewport top must NOT mismatch by line number
// when lines are inserted above or in both prefix and suffix; holds for both Unified and Split.
@(test)
test_s7d_d1_duplicate_lines_anchor_matches_correctly :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		for lay in ([?]ui.Changes_Diff_Layout{.Unified, .Split}) {
			eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
			defer s7a_teardown(eng, v, hs)

			now := 2.0
			ui.shell_set_changes_layout(&v.shell, lay)

			// Build an added file where 1/3 of lines are `}` or "" interleaved with unique lines.
			// Pattern per 3 lines: "fn_NNN() {", "}", "" -> every 3rd line is `}` or "".
			base_lines := make([dynamic]string, 0, 180, context.temp_allocator)
			for i in 0 ..< 60 {
				append(&base_lines, fmt.tprintf("uniq_fn_%03d() {{", i))
				append(&base_lines, "}")
				append(&base_lines, "")
			}

			s7c_send_snap(v, 1, add = len(base_lines))
			s7c_settle(v, &now)
			idx := 0
			cids, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", base_lines[:]))
			}
			s7c_settle(v, &now)

			sb := s7b_find_diff_scroll(v)
			testing.expect(t, sb != nil)
			if sb == nil do continue

			// Scroll so a `}` line (block 25, line index 76) is right at the sticky bottom!
			// Each code row is 20dp; locate "uniq_fn_025() {" then scroll 20dp past it so `}` is at top!
			sb.scroll.y = 1520.0
			sb.scroll_target.y = 1520.0
			s7c_settle(v, &now)
			u25_y, ok_u25 := s7d_find_diff_line_rel_y(v, "uniq_fn_025() {")
			testing.expect(t, ok_u25, "D1 setup: uniq_fn_025 should be visible")
			if !ok_u25 do continue
			// Shift so `uniq_fn_025() {` is 20dp ABOVE sticky bottom (32dp) -> `}` sits right at sticky bottom (32dp)!
			sb.scroll.y = sb.scroll.y + (u25_y - 32.0) + 20.0
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)

			u26_y_before, ok_u26_before := s7d_find_diff_line_rel_y(v, "uniq_fn_026() {")
			testing.expect(t, ok_u26_before, "D1 setup: uniq_fn_026 should be visible right below `}` and blank line")
			if !ok_u26_before do continue

			// Case 1: Insert 10 lines (including `}` and blank) at the top of the file!
			ins_lines := make([dynamic]string, 0, len(base_lines) + 10, context.temp_allocator)
			for k in 0 ..< 10 {
				if k % 3 == 1 {
					append(&ins_lines, "}")
				} else if k % 3 == 2 {
					append(&ins_lines, "")
				} else {
					append(&ins_lines, fmt.tprintf("prepended_%d()", k))
				}
			}
			for ln in base_lines do append(&ins_lines, ln)

			s7c_send_replace(v, 1, add = len(ins_lines))
			s7c_settle(v, &now, 1)
			cids2, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids2 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", ins_lines[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			u26_y_after1, ok_u26_after1 := s7d_find_diff_line_rel_y(v, "uniq_fn_026() {")
			testing.expect(t, ok_u26_after1, fmt.tprintf("D1 (%v/%v) prefix insert: uniq_fn_026 vanished from viewport!", plat, lay))
			testing.expect(t, abs(u26_y_after1 - u26_y_before) < 2.0,
				fmt.tprintf("D1 (%v/%v) prefix insert: uniq_fn_026 jumped from y=%.1f to y=%.1f", plat, lay, u26_y_before, u26_y_after1))

			// Case 2: Middle-region edit (insert 6 lines above AND 6 lines below simultaneously) while top row is `}`!
			mid_lines := make([dynamic]string, 0, len(ins_lines) + 12, context.temp_allocator)
			for k in 0 ..< 6 do append(&mid_lines, fmt.tprintf("top_edit_%d()", k))
			for ln in ins_lines do append(&mid_lines, ln)
			for k in 0 ..< 6 do append(&mid_lines, fmt.tprintf("bot_edit_%d()", k))

			s7c_send_replace(v, 1, add = len(mid_lines))
			s7c_settle(v, &now, 1)
			cids3, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids3 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", mid_lines[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			u26_y_after2, ok_u26_after2 := s7d_find_diff_line_rel_y(v, "uniq_fn_026() {")
			testing.expect(t, ok_u26_after2, fmt.tprintf("D1 (%v/%v) middle edit: uniq_fn_026 vanished from viewport!", plat, lay))
			testing.expect(t, abs(u26_y_after2 - u26_y_before) < 2.0,
				fmt.tprintf("D1 (%v/%v) middle edit: uniq_fn_026 jumped from y=%.1f to y=%.1f", plat, lay, u26_y_before, u26_y_after2))

			// Case 3: Deleted anchor row falls back to the nearest surviving row after it!
			// Locate `uniq_fn_026() {` right at sticky bottom (32dp), then delete `uniq_fn_026() {`!
			sb.scroll.y = sb.scroll.y + (u26_y_after2 - 32.0)
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)
			u27_y_before, ok_u27_before := s7d_find_diff_line_rel_y(v, "uniq_fn_027() {")
			testing.expect(t, ok_u27_before)
			del_lines := make([dynamic]string, 0, len(mid_lines), context.temp_allocator)
			for ln in mid_lines {
				if ln == "uniq_fn_026() {" do continue
				append(&del_lines, ln)
			}
			s7c_send_replace(v, 1, add = len(del_lines))
			s7c_settle(v, &now, 1)
			cids4, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids4 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", del_lines[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)
			// Deleting `uniq_fn_026() {` shifts the surviving line immediately after it (`}`) to the anchor spot,
			// so `uniq_fn_027() {` moves up by exactly 1 line (20dp), not jumping to another section!
			u27_y_after, ok_u27_after := s7d_find_diff_line_rel_y(v, "uniq_fn_027() {")
			testing.expect(t, ok_u27_after, "D1 deleted anchor: uniq_fn_027 must remain visible")
			testing.expect(t, abs(u27_y_after - (u27_y_before - 20.0)) < 2.0,
				fmt.tprintf("D1 (%v/%v) deleted anchor: expected uniq_fn_027 at y=%.1f, got %.1f", plat, lay, u27_y_before - 20.0, u27_y_after))

			// Case 4: `@@` hunk row participates in D1 matching (ignoring hunk line numbers)!
			pb_hunk1 := strings.builder_make(0, 4096, context.temp_allocator)
			strings.write_string(&pb_hunk1, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,40 +1,40 @@ func_top\n")
			for i in 0 ..< 40 do fmt.sbprintf(&pb_hunk1, "+h1_line_%02d\n", i)
			strings.write_string(&pb_hunk1, "@@ -100,40 +100,40 @@ func_mid\n")
			for i in 0 ..< 40 do fmt.sbprintf(&pb_hunk1, "+h2_line_%02d\n", i)
			s7c_send_replace(v, 1, add = 80)
			s7c_settle(v, &now, 1)
			cids5, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids5 do s7b_send_patch_result(v, c, strings.to_string(pb_hunk1))
			s7c_settle(v, &now)

			// Position `@@ -100,40 +100,40 @@ func_mid` right at sticky bottom (32dp).
			sb.scroll.y = 850.0
			sb.scroll_target.y = 850.0
			s7c_settle(v, &now)
			h2_y_before, ok_h2_before := s7d_find_diff_line_rel_y(v, "h2_line_00")
			testing.expect(t, ok_h2_before)
			if ok_h2_before {
				// Shift so the `@@` hunk row (22dp above h2_line_00) sits right at sticky bottom (32dp).
				sb.scroll.y = sb.scroll.y + (h2_y_before - 22.0 - 32.0)
				sb.scroll_target.y = sb.scroll.y
				s7c_settle(v, &now)
				h2_y_pinned, ok_h2_p := s7d_find_diff_line_rel_y(v, "h2_line_00")
				testing.expect(t, ok_h2_p)

				// Insert 8 lines in hunk 1 AND change hunk 2 line numbers from 100 to 108!
				pb_hunk2 := strings.builder_make(0, 4096, context.temp_allocator)
				strings.write_string(&pb_hunk2, "diff --git a/src/f_000.odin b/src/f_000.odin\n--- a/src/f_000.odin\n+++ b/src/f_000.odin\n@@ -1,48 +1,48 @@ func_top\n")
				for i in 0 ..< 8 do fmt.sbprintf(&pb_hunk2, "+h1_ins_%02d\n", i)
				for i in 0 ..< 40 do fmt.sbprintf(&pb_hunk2, "+h1_line_%02d\n", i)
				strings.write_string(&pb_hunk2, "@@ -108,40 +108,40 @@ func_mid\n")
				for i in 0 ..< 40 do fmt.sbprintf(&pb_hunk2, "+h2_line_%02d\n", i)
				s7c_send_replace(v, 1, add = 88)
				s7c_settle(v, &now, 1)
				cids6, _ := s7b_collect_patch_calls(hs, idx)
				idx = len(hs.transport_sends)
				for c in cids6 do s7b_send_patch_result(v, c, strings.to_string(pb_hunk2))
				now += 0.02
				_ = view_render_frame(v, now)

				h2_y_after, ok_h2_a := s7d_find_diff_line_rel_y(v, "h2_line_00")
				testing.expect(t, ok_h2_a, "D1 hunk anchor: h2_line_00 must stay visible")
				testing.expect(t, abs(h2_y_after - h2_y_pinned) < 2.0,
					fmt.tprintf("D1 (%v/%v) hunk anchor: h2_line_00 jumped from %.1f to %.1f", plat, lay, h2_y_pinned, h2_y_after))
			}
		}
	}
}

// D2: `last_sticky_header_rect` and `last_diff_scroll_rect` must be empty on any frame where
// Changes does not draw them (switching to Files, empty state, route switch), so Files text at the
// same Y coordinate remains selectable.
@(test)
test_s7d_d2_sticky_header_rect_cleared_when_not_drawn :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 3, add = 80)
		s7c_settle(v, &now)
		_ = s7c_answer_all_patches(v, hs, 0, lines = 80)
		s7c_settle(v, &now)

		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do continue
		sb.scroll.y = 400.0
		sb.scroll_target.y = 400.0
		s7c_settle(v, &now)

		sticky_r := v.shell.changes.last_sticky_header_rect
		testing.expect(t, !ui.rect_is_empty(sticky_r), "D2 setup: sticky header rect must be active while scrolled in Changes")
		testing.expect(t, !ui.rect_is_empty(v.shell.changes.last_diff_scroll_rect), "D2 setup: diff_scroll rect must be active")

		// Click the sticky header path button to jump into Files pane (exact repro path).
		path_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button &&
			   b.text == "src/f_000.odin" && b.rect.y0 >= sb.rect.y0 - 1.0 && b.rect.y1 <= sb.rect.y0 + 34.0 {
				path_btn = b
				break
			}
		}
		testing.expect(t, path_btn != nil, "D2 setup: sticky header path button must exist")
		if path_btn == nil do continue

		mark := len(hs.transport_sends)
		px := (path_btn.rect.x0 + path_btn.rect.x1) * 0.5
		py := (path_btn.rect.y0 + path_btn.rect.y1) * 0.5
		s7c_ptr(v, 1, px, py, now)
		s7c_ptr(v, 2, px, py, now + 0.01)
		now += 0.05
		_ = view_render_frame(v, now)

		// Deliver Files tree + multi-line file content so text fills the exact Y band where sticky_r was!
		ft_sub := proto.store_topic_sub_id(&v.store, .Files_Tree)
		if len(ft_sub) > 0 {
			ft_snap := fmt.tprintf(`{{"kind":"snap","subId":"%s","topic":"files.tree","data":{{"session":"ses_1","path":"/repo","entries":[{{"name":"f_000.odin","path":"/repo/src/f_000.odin","kind":"file","size":800}}]}}}}`, ft_sub)
			view_handle_transport_frame(v, transmute([]u8)ft_snap, true)
		}
		cid, _ := s7a_find_call_id(hs, "files.read", "/repo/src/f_000.odin", mark)
		testing.expect(t, len(cid) > 0)
		fb := strings.builder_make(0, 2048, context.temp_allocator)
		for i in 0 ..< 40 {
			fmt.sbprintf(&fb, "selectable_file_line_%02d := 12345\\n", i)
		}
		res := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/src/f_000.odin","content":"%s","size":1000,"binary":false,"truncated":false}}}}`, cid, strings.to_string(fb))
		view_handle_transport_frame(v, transmute([]u8)res, true)
		s7c_settle(v, &now, 2)

		// Both Changes rects MUST be cleared now that Files is displayed!
		testing.expect(t, ui.rect_is_empty(v.shell.changes.last_sticky_header_rect), "D2: last_sticky_header_rect must be empty on Files tab")
		testing.expect(t, ui.rect_is_empty(v.shell.changes.last_diff_scroll_rect), "D2: last_diff_scroll_rect must be empty on Files tab")

		// Drag-select in Files viewer right inside the Y range that used to hold the Changes sticky header!
		viewer := s7b_find_files_viewer_box(v)
		testing.expect(t, viewer != nil)
		if viewer == nil do continue
		drag_y := clamp((sticky_r.y0 + sticky_r.y1) * 0.5, viewer.rect.y0 + 36.0, viewer.rect.y1 - 10.0)
		// If sticky_r overlaps viewer's top lines (typical: viewer top is 38+36=74, sticky_r is 38+36+36=110..142 -> exact overlap!)
		if sticky_r.y0 >= viewer.rect.y0 + 30.0 && sticky_r.y1 <= viewer.rect.y1 {
			drag_y = (sticky_r.y0 + sticky_r.y1) * 0.5
		}
		drag_x0 := viewer.rect.x0 + 50.0
		drag_x1 := viewer.rect.x0 + 160.0
		s7c_ptr(v, 1, drag_x0, drag_y, now + 0.05)
		s7c_ptr(v, 0, drag_x1, drag_y, now + 0.06)
		s7c_ptr(v, 2, drag_x1, drag_y, now + 0.07)
		s7c_settle(v, &now, 1)

		testing.expect(t, v.shell.selection.active && v.shell.selection.region == .File,
			fmt.tprintf("D2 (%v): dragging in Files viewer at sticky header Y=%.1f must select text", plat, drag_y))

		// Switch back to Changes and enter an empty state -> rects must also be empty!
		ui.panes_open_tab(&v.shell.panes, .Changes, 1)
		s7c_settle(v, &now, 1)
		s7c_send_snap(v, 0)
		s7c_settle(v, &now, 2)
		testing.expect(t, ui.rect_is_empty(v.shell.changes.last_sticky_header_rect), "D2: sticky rect must be empty in Changes empty state")
		testing.expect(t, ui.rect_is_empty(v.shell.changes.last_diff_scroll_rect), "D2: diff_scroll rect must be empty in Changes empty state")
	}
}

// D3: Switching tabs (Changes <-> Files) must restore scroll positions on the VERY FIRST frame
// for all 4 scrollers: Changes diffs (with D1 anchor on update), Changes left nav, Files tree, Files viewer;
// while scope/commit/file/root/session changes still reset to 0.
@(test)
test_s7d_d3_tab_switch_preserves_scroll_positions :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 640)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		// Branch scope with 30 files -> both ##chg_nav_ and ##diff_scroll_ are tall and scrollable.
		commits_extra := `,"commits":[{"id":"c1","short":"1111111","title":"Commit 1","author":"Dev","at":1766563200000},{"id":"c2","short":"2222222","title":"Commit 2","author":"Dev","at":1766563100000}]`
		s7c_send_snap(v, 30, "branch", "main", "c1", commits_extra, add = 40)
		idx := 0
		s7c_settle(v, &now)
		for _ in 0 ..< 4 {
			idx = s7c_answer_all_patches(v, hs, idx, lines = 40)
			s7c_settle(v, &now, 2)
		}

		sb := s7b_find_diff_scroll(v)
		nav := s7d_find_changes_nav(v)
		testing.expect(t, sb != nil && nav != nil)
		if sb == nil || nav == nil do continue

		sb.scroll.y = 1200.0
		sb.scroll_target.y = 1200.0
		nav.scroll.y = 260.0
		nav.scroll_target.y = 260.0
		s7c_settle(v, &now)
		idx = s7c_answer_all_patches(v, hs, idx, lines = 40)
		s7c_settle(v, &now)

		diff_y_before := sb.scroll.y
		nav_y_before := nav.scroll.y
		testing.expect(t, diff_y_before > 1000.0 && nav_y_before > 200.0, "D3 setup: Changes diff & nav must be scrolled")

		// Switch to Files tab -> let Changes boxes get pruned!
		ui.panes_open_tab(&v.shell.panes, .Files, 1)
		s7c_settle(v, &now, 2)

		// Populate Files tree (60 items) + open file (120 lines), scroll both!
		ft_sub := proto.store_topic_sub_id(&v.store, .Files_Tree)
		if len(ft_sub) > 0 {
			snap60 := s7b_make_files_snap(ft_sub, "/repo", 60)
			view_handle_transport_frame(v, transmute([]u8)snap60, true)
		}
		mark := len(hs.transport_sends)
		_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/file_000.odin")
		flush_shell_effects(v)
		fcid, _ := s7a_find_call_id(hs, "files.read", "/repo/file_000.odin", mark)
		fb := strings.builder_make(0, 4096, context.temp_allocator)
		for i in 0 ..< 120 {
			fmt.sbprintf(&fb, "file_code_line_%03d := %d\\n", i, i)
		}
		fres := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/file_000.odin","content":"%s","size":3000,"binary":false,"truncated":false}}}}`, fcid, strings.to_string(fb))
		view_handle_transport_frame(v, transmute([]u8)fres, true)
		s7c_settle(v, &now, 2)

		tree := s7b_find_files_tree_box(v)
		viewer := s7b_find_files_viewer_box(v)
		testing.expect(t, tree != nil && viewer != nil)
		if tree == nil || viewer == nil do continue
		tree.scroll.y = 700.0
		tree.scroll_target.y = 700.0
		viewer.scroll.y = 900.0
		viewer.scroll_target.y = 900.0
		s7c_settle(v, &now, 2)
		tree_y_before := tree.scroll.y
		viewer_y_before := viewer.scroll.y
		testing.expect(t, tree_y_before > 600.0 && viewer_y_before > 800.0, "D3 setup: Files tree & viewer must be scrolled")

		// Switch back to Changes and render ONE frame -> diff & nav MUST restore on frame 1!
		ui.panes_open_tab(&v.shell.panes, .Changes, 1)
		now += 0.02
		v.dirty = true
		_ = view_render_frame(v, now)

		sb2 := s7b_find_diff_scroll(v)
		nav2 := s7d_find_changes_nav(v)
		testing.expect(t, sb2 != nil && nav2 != nil)
		if sb2 != nil && nav2 != nil {
			testing.expect(t, abs(sb2.scroll.y - diff_y_before) < 2.0,
				fmt.tprintf("D3 (%v): Changes diff scroll lost on tab return (%.1f -> %.1f)", plat, diff_y_before, sb2.scroll.y))
			testing.expect(t, abs(nav2.scroll.y - nav_y_before) < 2.0,
				fmt.tprintf("D3 (%v): Changes nav scroll lost on tab return (%.1f -> %.1f)", plat, nav_y_before, nav2.scroll.y))
		}
		// Verify zero idle frames after restoring scroll positions!
		for _ in 0 ..< 15 {
			now += 0.05
			if !view_render_frame(v, now) do break
		}
		testing.expect(t, !view_render_frame(v, now + 0.5), "D3: restored Changes scrollers must produce 0 idle frames")

		// Test update-while-hidden: capture anchored file & top line, switch to Files, update anchored patch (+5 lines at top),
		// switch back to Changes -> frame 1 must restore AND apply D1 anchor so top line stays at same Y!
		if sb2 != nil && v.shell.changes.anchor.valid && v.shell.changes.anchor.row_kind == .Line {
			anc_path := strings.clone(v.shell.changes.anchor.path, context.temp_allocator)
			top_txt_raw, top_rel_before := s7c_top_diff_text(v)
			top_txt := strings.clone(top_txt_raw, context.temp_allocator)
			if len(top_txt) > 0 && strings.has_prefix(top_txt, "code_") {
				ui.panes_open_tab(&v.shell.panes, .Files, 1)
				s7c_settle(v, &now, 2)
				// Simulate patch update arriving for the anchored file while Changes was hidden.
				if pe, has_pe := &v.shell.changes.patches[anc_path]; has_pe {
					pb_upd := strings.builder_make(0, 2048, context.temp_allocator)
					fmt.sbprintf(&pb_upd, "diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1,1 +1,45 @@\n", anc_path, anc_path, anc_path, anc_path)
					for k in 0 ..< 5 do fmt.sbprintf(&pb_upd, "+new_hidden_%d\n", k)
					for k in 0 ..< 40 do fmt.sbprintf(&pb_upd, "+code_%d\n", k)
					// Mark synthetic call_id matching pe's request identity so changes_handle_patch_result accepts it.
					if len(pe.latest_call_id) > 0 do delete(pe.latest_call_id)
					pe.latest_call_id = strings.clone("d3_hidden_upd")
					ui.changes_handle_patch_result(&v.shell, &v.store, "d3_hidden_upd", "ses_1", anc_path, strings.to_string(pb_upd), false)
					flush_shell_effects(v)
				}
				ui.panes_open_tab(&v.shell.panes, .Changes, 1)
				now += 0.02
				v.dirty = true
				_ = view_render_frame(v, now)
				top_rel_after, ok_top_after := s7d_find_diff_line_rel_y(v, top_txt)
				testing.expect(t, ok_top_after && abs(top_rel_after - top_rel_before) < 2.0,
					fmt.tprintf("D3 (%v): hidden diff update must restore + D1-anchor %q (%.1f -> %.1f)", plat, top_txt, top_rel_before, top_rel_after))
			}
		}

		// Switch back to Files and render ONE frame -> tree & viewer MUST restore on frame 1!
		ui.panes_open_tab(&v.shell.panes, .Files, 1)
		now += 0.02
		v.dirty = true
		_ = view_render_frame(v, now)

		tree2 := s7b_find_files_tree_box(v)
		viewer2 := s7b_find_files_viewer_box(v)
		testing.expect(t, tree2 != nil && viewer2 != nil)
		if tree2 != nil && viewer2 != nil {
			testing.expect(t, abs(tree2.scroll.y - tree_y_before) < 2.0,
				fmt.tprintf("D3 (%v): Files tree scroll lost on tab return (%.1f -> %.1f)", plat, tree_y_before, tree2.scroll.y))
			testing.expect(t, abs(viewer2.scroll.y - viewer_y_before) < 2.0,
				fmt.tprintf("D3 (%v): Files viewer scroll lost on tab return (%.1f -> %.1f)", plat, viewer_y_before, viewer2.scroll.y))
		}

		// Opening ANOTHER file must still reset viewer to 0 while keeping tree at 700!
		mark2 := len(hs.transport_sends)
		_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/file_001.odin")
		flush_shell_effects(v)
		fcid2, _ := s7a_find_call_id(hs, "files.read", "/repo/file_001.odin", mark2)
		fres2 := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/file_001.odin","content":"%s","size":3000,"binary":false,"truncated":false}}}}`, fcid2, strings.to_string(fb))
		view_handle_transport_frame(v, transmute([]u8)fres2, true)
		now += 0.02
		_ = view_render_frame(v, now)
		viewer3 := s7b_find_files_viewer_box(v)
		testing.expect(t, viewer3 != nil && viewer3.scroll.y < 1.0, "D3: opening another file must reset viewer scroll to 0")

		// Changing Files root folder must reset tree scroll to 0!
		ui.shell_set_files_browse_path(&v.shell, &v.store, "/repo/sub")
		flush_shell_effects(v)
		s7c_settle(v, &now, 1)
		ft_sub2 := proto.store_topic_sub_id(&v.store, .Files_Tree)
		if len(ft_sub2) > 0 {
			snap_sub := s7b_make_files_snap(ft_sub2, "/repo/sub", 60)
			view_handle_transport_frame(v, transmute([]u8)snap_sub, true)
		}
		now += 0.02
		_ = view_render_frame(v, now)
		tree3 := s7b_find_files_tree_box(v)
		testing.expect(t, tree3 != nil && tree3.scroll.y < 1.0, "D3: changing root folder must reset tree scroll to 0")

		// Switching Changes scope must reset Changes diff scroll to 0!
		ui.panes_open_tab(&v.shell.panes, .Changes, 1)
		ui.shell_set_git_scope(&v.shell, &v.store, .Uncommitted)
		flush_shell_effects(v)
		s7c_send_snap(v, 10, "uncommitted", "HEAD", "working", add = 40)
		now += 0.02
		_ = view_render_frame(v, now)
		sb3 := s7b_find_diff_scroll(v)
		testing.expect(t, sb3 != nil && sb3.scroll.y < 1.0, "D3: switching scope must reset Changes diff scroll to 0")
	}
}

// D4: Pressing mouse anywhere inside a visible pane (buttons, file list rows, scrollbars) must
// make it the active pane group without changing Composer focus; occluded overlays must not activate it.
@(test)
test_s7d_d4_clicking_inside_pane_activates_pane_group :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 640)
		defer s7a_teardown(eng, v, hs)

		// Configure real 2-pane split: Group 0 = Chat, Group 1 = Changes!
		v.shell.panes.split_count = 2
		clear(&v.shell.panes.groups[0].tabs)
		append(&v.shell.panes.groups[0].tabs, ui.Pane_Kind.Chat)
		v.shell.panes.groups[0].active_tab = .Chat
		clear(&v.shell.panes.groups[1].tabs)
		append(&v.shell.panes.groups[1].tabs, ui.Pane_Kind.Changes, ui.Pane_Kind.Files)
		v.shell.panes.groups[1].active_tab = .Changes
		v.shell.panes.active_group = 0
		v.shell.composer_focused = true
		sync_subscriptions(v)

		now := 2.0
		s7c_send_snap(v, 8, add = 60)
		s7c_settle(v, &now)
		_ = s7c_answer_all_patches(v, hs, 0, lines = 60)
		s7c_settle(v, &now)

		testing.expect_value(t, v.shell.panes.active_group, 0)
		testing.expect(t, v.shell.composer_focused, "D4 setup: Composer must be focused")

		// 1. Click a file row button in Changes' summary list (inside group 1).
		file_row_btn: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Button && b.aria.label == "src/f_001.odin" {
				file_row_btn = b
				break
			}
		}
		testing.expect(t, file_row_btn != nil, "D4 setup: summary file row button must exist")
		if file_row_btn == nil do continue

		rx := (file_row_btn.rect.x0 + file_row_btn.rect.x1) * 0.5
		ry := (file_row_btn.rect.y0 + file_row_btn.rect.y1) * 0.5
		s7c_ptr(v, 1, rx, ry, now)
		s7c_ptr(v, 2, rx, ry, now + 0.01)
		now += 0.05
		_ = view_render_frame(v, now)

		testing.expect_value(t, v.shell.panes.active_group, 1)
		testing.expect(t, v.shell.composer_focused, "D4: clicking in Changes must NOT steal Composer focus")

		// Now PageDown must scroll Changes!
		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do continue
		y_before := sb.scroll.y
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(plat, .Page_Down)})
		testing.expect(t, sb.scroll.y > y_before + 50.0,
			fmt.tprintf("D4 (%v): PageDown after clicking file row must scroll Changes (%.0f -> %.0f)", plat, y_before, sb.scroll.y))

		// 2. Press on Changes scrollbar track when group 0 is active -> activates group 1!
		v.shell.panes.active_group = 0
		s7c_settle(v, &now, 1)
		sbar_x := sb.rect.x1 - 4.0
		sbar_y := (sb.rect.y0 + sb.rect.y1) * 0.5
		s7c_ptr(v, 1, sbar_x, sbar_y, now)
		s7c_ptr(v, 2, sbar_x, sbar_y, now + 0.01)
		now += 0.05
		_ = view_render_frame(v, now)
		testing.expect_value(t, v.shell.panes.active_group, 1)

		// 3. When occluded by a context menu, pressing inside group 1 must NOT switch active_group!
		v.shell.panes.active_group = 0
		ui.menu_open_quick(&v.shell.menu, ui.Vec2{200, 200}, v.shell.win_w, v.shell.win_h, now, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n)
		s7c_settle(v, &now, 1)
		testing.expect(t, v.shell.menu.open)
		s7c_ptr(v, 1, sbar_x - 40.0, sbar_y, now)
		s7c_ptr(v, 2, sbar_x - 40.0, sbar_y, now + 0.01)
		now += 0.05
		_ = view_render_frame(v, now)
		testing.expect_value(t, v.shell.panes.active_group, 0)

		// 4. When occluded by a Toast overlapping pane 1, pressing on the Toast must NOT switch active_group!
		v.shell.panes.active_group = 0
		ui.shell_show_toast(&v.shell, "Toast covering pane seam for D4 check", now)
		s7c_settle(v, &now, 1)
		toast_box: ^ui.UI_Box
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Status && !ui.rect_is_empty(b.rect) {
				toast_box = b
				break
			}
		}
		if toast_box != nil && toast_box.rect.x1 > v.shell.panes.groups[1].rect.x0 + 4.0 {
			tx := min(toast_box.rect.x1 - 4.0, (max(toast_box.rect.x0, v.shell.panes.groups[1].rect.x0) + toast_box.rect.x1) * 0.5)
			ty := (toast_box.rect.y0 + toast_box.rect.y1) * 0.5
			s7c_ptr(v, 1, tx, ty, now)
			s7c_ptr(v, 2, tx, ty, now + 0.01)
			now += 0.05
			_ = view_render_frame(v, now)
			testing.expect_value(t, v.shell.panes.active_group, 0)
		}

		// 5. Right-click inside pane 1 still opens context menu without breaking!
		_ = view_handle_pointer(v, Pointer_Event{
			struct_size   = size_of(Pointer_Event),
			phase         = 1,
			button        = 2,
			x             = sbar_x - 40.0,
			y             = sbar_y,
			click_count   = 1,
			timestamp_sec = now + 0.05,
		})
		testing.expect(t, v.shell.menu.open, "D4: right-click inside pane must still open context menu")
	}
}

// D5: When the file currently being read disappears from git_changed_files (committed or reverted),
// the first surviving file after it is pinned to the top of the viewport; if none remain after it,
// scroll goes to the bottom.
@(test)
test_s7d_d5_disappeared_file_pins_next_surviving_file_to_top :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		s7c_send_snap(v, 6, add = 40)
		idx := 0
		s7c_settle(v, &now)
		for y := f32(0); y <= 6000; y += 500 {
			sb := s7b_find_diff_scroll(v)
			sb.scroll.y = y
			sb.scroll_target.y = y
			s7c_settle(v, &now, 2)
			n := len(hs.transport_sends)
			cids, paths := s7b_collect_patch_calls(hs, idx)
			idx = n
			for c, i in cids {
				// Distinct line prefix per file so we can verify exact top visible line of f_004!
				s7b_send_patch_result(v, c, s7b_make_simple_patch(paths[i], 40, paths[i]))
			}
		}

		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do continue

		// Scroll into the middle of f_003 (4th file, ~350dp below its header).
		ui.changes_jump_to_file(&v.shell, &v.store, "src/f_003.odin")
		s7c_settle(v, &now)
		ui.changes_clear_jump(&v.shell.changes)
		sb.scroll.y += 350.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now)

		// Remove f_003 via replace_git -> leaves [f_000, f_001, f_002, f_004, f_005].
		send_subset :: proc(v: ^View, paths: []string) {
			b := strings.builder_make(0, 1024, context.temp_allocator)
			sid := proto.store_topic_sub_id(&v.store, .Git_Status)
			fmt.sbprintf(&b, `{{"kind":"ops","subId":"%s","ops":[{{"op":"replace_git","rev":2,"scope":"uncommitted","machine":"m1","root":"/repo","range":{{"from":"HEAD","to":"working"}},"branch":"feat/s7c","baseBranch":"main","changedFiles":[`, sid)
			for p, i in paths {
				if i > 0 do strings.write_byte(&b, ',')
				fmt.sbprintf(&b, `{{"path":"%s","status":"modified","additions":40,"deletions":0}}`, p)
			}
			strings.write_string(&b, `]}]}`)
			raw := strings.to_string(b)
			view_handle_transport_frame(v, transmute([]u8)raw, true)
		}

		send_subset(v, []string{"src/f_000.odin", "src/f_001.odin", "src/f_002.odin", "src/f_004.odin", "src/f_005.odin"})
		now += 0.02
		_ = view_render_frame(v, now)

		// f_004 MUST sit right at the top of diff_scroll (NOT scrolled past its header into line 17)!
		testing.expect_value(t, v.shell.changes.sticky_section_path, "")
		f4_l0_y, ok_f4_l0 := s7d_find_diff_line_rel_y(v, "src/f_004.odin_0")
		testing.expect(t, ok_f4_l0, fmt.tprintf("D5 (%v): first line of f_004 must be visible at viewport top (not scrolled into middle!)", plat))
		if ok_f4_l0 {
			// Header (32dp) + hunk (22dp) = 54dp -> first line sits right around 54dp!
			testing.expect(t, f4_l0_y >= 50.0 && f4_l0_y <= 60.0,
				fmt.tprintf("D5 (%v): expected f_004 line 0 around y=54dp, got y=%.1f (scroll=%.1f)", plat, f4_l0_y, sb.scroll.y))
		}

		// Now scroll into the middle of the LAST file (f_005) and remove f_005 -> must land at the bottom!
		ui.changes_jump_to_file(&v.shell, &v.store, "src/f_005.odin")
		s7c_settle(v, &now)
		ui.changes_clear_jump(&v.shell.changes)
		sb.scroll.y += 200.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now)

		send_subset(v, []string{"src/f_000.odin", "src/f_001.odin", "src/f_002.odin", "src/f_004.odin"})
		now += 0.02
		_ = view_render_frame(v, now)

		max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
		testing.expect(t, abs(sb.scroll.y - max_sy) < 2.0,
			fmt.tprintf("D5 (%v): removing last file must land at bottom (scroll=%.1f, max=%.1f)", plat, sb.scroll.y, max_sy))
	}
}

// E3 (updated from D6): Randomized D1+E2 anchor stability test — 500 Unified + 500 Split iterations
// (both platforms), with a unique monotonic ID assigned to every line.
// ~1/3 of lines are empty lines or `}`; each step applies 1–3 random insertions/deletions of 1–6 lines.
// Verification rules (when scroll is not clamped at top/bottom):
//   - If the anchored top row survived: it must map to ITSELF (`matched_self`).
//     Sole exception (`matched_exception`): it is a non-unique row in the middle region whose BOTH
//     sides were edited (0 matching adjacent rows at its surviving position); then it may map to the
//     nearest confirmable row after it (or another identical row with >= 1 matching adjacent row).
//   - If the anchored top row was deleted (`matched_next`): it must map to the first surviving row
//     after it (or nearest confirmable row after it if the first surviving row is itself a repeated
//     row edited on both sides), or to a row with identical content and >= 1 matching adjacent row.
@(test)
test_s7d_d6_d1_random_edits_anchor_stability :: proc(t: ^testing.T) {
	Tracked_Line :: struct {
		id:   int,
		text: string, // owned in `lines`, temp-cloned in `old_lines`
	}

	rng: u64 = 0x57d6_a11c_0de5_9876
	next_u32 :: proc(state: ^u64) -> u32 {
		x := state^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		state^ = x
		return u32(x & 0xffff_ffff)
	}

	adj_matches :: proc(old_l, new_l: []Tracked_Line, oi, nj: int) -> bool {
		// Row 0 of the patch is `@@`, so line index 0 in both patches shares the `@@` predecessor.
		if (oi == 0 && nj == 0) || (oi > 0 && nj > 0 && old_l[oi - 1].text == new_l[nj - 1].text) {
			return true
		}
		if oi + 1 < len(old_l) && nj + 1 < len(new_l) && old_l[oi + 1].text == new_l[nj + 1].text {
			return true
		}
		return false
	}

	build_tracked_patch :: proc(path: string, lines: []Tracked_Line) -> string {
		b := strings.builder_make(0, len(lines) * 24 + 160, context.temp_allocator)
		fmt.sbprintf(&b, "diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n", path, path, path, len(lines))
		for ln in lines {
			strings.write_byte(&b, '+')
			strings.write_string(&b, ln.text)
			strings.write_byte(&b, '\n')
		}
		return strings.to_string(b)
	}

	layouts := [2]ui.Changes_Diff_Layout{.Unified, .Split}
	plats := [2]proto.Platform_Kind{.MacOS, .Windows}

	total_self := 0
	total_next := 0
	total_exception := 0

	for lay, li in layouts {
		plat := plats[li]
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		ui.shell_set_changes_layout(&v.shell, lay)

		// Maintain a dynamic numbered line buffer where ~1/3 are `""` or `"}"` and ~2/3 are unique `u_<id>`.
		lines := make([dynamic]Tracked_Line, 0, 200)
		defer {
			for ln in lines do delete(ln.text)
			delete(lines)
		}
		next_id := 1
		make_line :: proc(rng: ^u64, uid: ^int) -> Tracked_Line {
			id := uid^
			uid^ += 1
			r := next_u32(rng) % 6
			if r == 0 do return Tracked_Line{id = id, text = strings.clone("")}
			if r == 1 do return Tracked_Line{id = id, text = strings.clone("}")}
			return Tracked_Line{id = id, text = fmt.aprintf("u_%06d := %d", id, id)}
		}
		for _ in 0 ..< 140 {
			append(&lines, make_line(&rng, &next_id))
		}

		s7c_send_snap(v, 1, add = len(lines))
		s7c_settle(v, &now)
		send_idx := 0
		c0, _ := s7b_collect_patch_calls(hs, send_idx)
		send_idx = len(hs.transport_sends)
		for c in c0 {
			s7b_send_patch_result(v, c, build_tracked_patch("src/f_000.odin", lines[:]))
		}
		s7c_settle(v, &now, 2)

		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do continue

		lay_self := 0
		lay_next := 0
		lay_next_exact := 0
		lay_next_same_ctx := 0
		lay_exception := 0
		lay_exception_conf := 0
		lay_exception_same_ctx := 0

		for step in 0 ..< 500 {
			// Pick a mid-file scroll position safely away from top/bottom clamp boundaries.
			max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
			if max_sy < 400.0 do break
			min_pick := f32(220.0)
			max_pick := max(min_pick + 20.0, max_sy - 220.0)
			pick_y := min_pick + f32(next_u32(&rng) % u32(max(1, int(max_pick - min_pick))))
			sb.scroll.y = pick_y
			sb.scroll_target.y = pick_y
			v.dirty = true
			now += 0.02
			_ = view_render_frame(v, now)

			if !v.shell.changes.anchor.valid || v.shell.changes.anchor.row_kind != .Line do continue
			top_idx := int(v.shell.changes.anchor.patch_row_idx) - 1 // row 0 is `@@`
			if top_idx < 0 || top_idx >= len(lines) do continue

			// Snapshot pre-edit numbered lines in temp allocator before mutating `lines`.
			old_lines := make([]Tracked_Line, len(lines), context.temp_allocator)
			for ln, i in lines {
				old_lines[i] = Tracked_Line{
					id   = ln.id,
					text = strings.clone(ln.text, context.temp_allocator),
				}
			}

			// Apply 1–3 random insertions/deletions of 1–6 lines each.
			n_edits := 1 + int(next_u32(&rng) % 3)
			for _ in 0 ..< n_edits {
				do_insert := (next_u32(&rng) % 2) == 0
				if len(lines) < 90 do do_insert = true
				if len(lines) > 190 do do_insert = false
				cnt := 1 + int(next_u32(&rng) % 6)
				if do_insert {
					pos := int(next_u32(&rng) % u32(len(lines) + 1))
					for _ in 0 ..< cnt {
						inject_at(&lines, pos, make_line(&rng, &next_id))
					}
				} else {
					if len(lines) <= cnt + 20 do continue
					pos := int(next_u32(&rng) % u32(len(lines) - cnt))
					for _ in 0 ..< cnt {
						delete(lines[pos].text)
						ordered_remove(&lines, pos)
					}
				}
			}

			// Deliver updated diff via real replace_git + git.patch result flow.
			s7c_send_replace(v, 1, add = len(lines))
			now += 0.02
			v.dirty = true
			_ = view_render_frame(v, now)
			cids, _ := s7b_collect_patch_calls(hs, send_idx)
			send_idx = len(hs.transport_sends)
			for c in cids {
				s7b_send_patch_result(v, c, build_tracked_patch("src/f_000.odin", lines[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			new_max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
			not_clamped := sb.scroll.y > 1.0 && sb.scroll.y < new_max_sy - 1.0
			if not_clamped {
				testing.expectf(t, v.shell.changes.anchor.valid && v.shell.changes.anchor.row_kind == .Line,
					"E3 (%v) step %d: anchor must stay valid on a Line", lay, step)
				got_idx := int(v.shell.changes.anchor.patch_row_idx) - 1
				testing.expectf(t, got_idx >= 0 && got_idx < len(lines),
					"E3 (%v) step %d: got_idx=%d out of range [0,%d)", lay, step, got_idx, len(lines))
				if got_idx >= 0 && got_idx < len(lines) {
					// Build ID -> new index map and stripped middle frequency counts.
					new_pos_by_id := make(map[int]int, len(lines), context.temp_allocator)
					for ln, j in lines {
						new_pos_by_id[ln.id] = j
					}

					pre_l := 0
					max_pre := min(len(old_lines), len(lines))
					for pre_l < max_pre && old_lines[pre_l].text == lines[pre_l].text {
						pre_l += 1
					}
					suf_l := 0
					max_suf := min(len(old_lines) - pre_l, len(lines) - pre_l)
					for suf_l < max_suf && old_lines[len(old_lines) - 1 - suf_l].text == lines[len(lines) - 1 - suf_l].text {
						suf_l += 1
					}
					old_mid_end := len(old_lines) - suf_l
					new_mid_end := len(lines) - suf_l

					old_mid_cnt := make(map[string]int, max(1, old_mid_end - pre_l), context.temp_allocator)
					for i := pre_l; i < old_mid_end; i += 1 {
						old_mid_cnt[old_lines[i].text] = old_mid_cnt[old_lines[i].text] + 1
					}
					new_mid_cnt := make(map[string]int, max(1, new_mid_end - pre_l), context.temp_allocator)
					for j := pre_l; j < new_mid_end; j += 1 {
						new_mid_cnt[lines[j].text] = new_mid_cnt[lines[j].text] + 1
					}

					// Helper: find nearest confirmable surviving row at or after `start_k`
					// (skipping any middle row whose surviving copy was absorbed into the stripped
					// identical prefix/suffix by an identical deleted line).
					nearest_confirmable_after := proc(
						old_l, new_l: []Tracked_Line,
						start_k, pre_l, old_mid_end, new_mid_end: int,
						new_pos_by_id: map[int]int,
						old_mid_cnt, new_mid_cnt: map[string]int,
					) -> (new_pos: int, ok: bool) {
						for k := start_k; k < len(old_l); k += 1 {
							np, alive := new_pos_by_id[old_l[k].id]
							if !alive do continue
							if k < pre_l || k >= old_mid_end do return np, true
							if np < pre_l || np >= new_mid_end do continue // absorbed into identical prefix/suffix
							txt := old_l[k].text
							if old_mid_cnt[txt] == 1 && new_mid_cnt[txt] == 1 do return np, true
							// Check adjacent row match
							if (k == 0 && np == 0) || (k > 0 && np > 0 && old_l[k - 1].text == new_l[np - 1].text) {
								return np, true
							}
							if k + 1 < len(old_l) && np + 1 < len(new_l) && old_l[k + 1].text == new_l[np + 1].text {
								return np, true
							}
						}
						return -1, false
					}

					anchor_txt := old_lines[top_idx].text
					self_pos, survived := new_pos_by_id[old_lines[top_idx].id]
					if survived {
						if got_idx == self_pos {
							lay_self += 1
						} else {
							// Sole allowed exception: repeated row in middle whose BOTH sides were edited
							// (or whose surviving copy was absorbed into stripped prefix/suffix by an identical line).
							in_mid := top_idx >= pre_l && top_idx < old_mid_end
							is_repeated := old_mid_cnt[anchor_txt] > 1 || new_mid_cnt[anchor_txt] > 1 || self_pos < pre_l || self_pos >= new_mid_end
							both_sides_edited := !adj_matches(old_lines, lines[:], top_idx, self_pos) || self_pos < pre_l || self_pos >= new_mid_end
							conf_pos, ok_conf := nearest_confirmable_after(
								old_lines, lines[:], top_idx + 1, pre_l, old_mid_end, new_mid_end,
								new_pos_by_id, old_mid_cnt, new_mid_cnt,
							)
							matched_conf := ok_conf && got_idx == conf_pos
							matched_same_ctx := lines[got_idx].text == anchor_txt && adj_matches(old_lines, lines[:], top_idx, got_idx)
							valid_exception := in_mid && is_repeated && both_sides_edited && (matched_conf || matched_same_ctx)
							testing.expectf(t, valid_exception,
								"E3 (%v) step %d: surviving row id=%d text=%q mapped to wrong idx=%d (expected self=%d; in_mid=%v rep=%v both_edited=%v conf=%d got_txt=%q)",
								lay, step, old_lines[top_idx].id, anchor_txt, got_idx, self_pos, in_mid, is_repeated, both_sides_edited, conf_pos, lines[got_idx].text)
							if valid_exception {
								lay_exception += 1
								if matched_conf do lay_exception_conf += 1
								else do lay_exception_same_ctx += 1
							}
						}
					} else {
						// Deleted anchor row: must map to the first surviving row after it (skipping any
						// surviving copy absorbed into stripped prefix/suffix), OR to a row with identical
						// content and >= 1 matching adjacent row; if the first surviving row is itself a
						// repeated row edited on both sides, it counts as the sole exception.
						first_surv_k := -1
						first_surv_pos := -1
						for k := top_idx + 1; k < len(old_lines); k += 1 {
							if np, alive := new_pos_by_id[old_lines[k].id]; alive {
								if k >= pre_l && k < old_mid_end && (np < pre_l || np >= new_mid_end) {
									continue // absorbed into identical stripped prefix/suffix
								}
								first_surv_k = k
								first_surv_pos = np
								break
							}
						}
						matched_first_surv := first_surv_pos >= 0 && got_idx == first_surv_pos
						matched_same_ctx := lines[got_idx].text == anchor_txt && adj_matches(old_lines, lines[:], top_idx, got_idx)
						matched_del_inter_ctx := false
						if !matched_first_surv && !matched_same_ctx && first_surv_k > top_idx + 1 {
							for k := top_idx + 1; k < first_surv_k; k += 1 {
								if lines[got_idx].text == old_lines[k].text && adj_matches(old_lines, lines[:], k, got_idx) {
									matched_del_inter_ctx = true
									break
								}
							}
						}
						conf_pos, ok_conf := nearest_confirmable_after(
							old_lines, lines[:], top_idx + 1, pre_l, old_mid_end, new_mid_end,
							new_pos_by_id, old_mid_cnt, new_mid_cnt,
						)
						// Check if first surviving row itself was unconfirmable (repeated & both sides edited).
						first_unconfirmable := false
						if first_surv_k >= 0 && first_surv_k >= pre_l && first_surv_k < old_mid_end {
							ftxt := old_lines[first_surv_k].text
							if (old_mid_cnt[ftxt] > 1 || new_mid_cnt[ftxt] > 1) && !adj_matches(old_lines, lines[:], first_surv_k, first_surv_pos) {
								first_unconfirmable = true
							}
						}
						matched_conf_after := first_unconfirmable && ok_conf && got_idx == conf_pos
						matched_unconf_same_ctx := first_unconfirmable &&
							lines[got_idx].text == old_lines[first_surv_k].text &&
							adj_matches(old_lines, lines[:], first_surv_k, got_idx)
						ok_del := matched_first_surv || matched_same_ctx || matched_del_inter_ctx || matched_conf_after || matched_unconf_same_ctx
						testing.expectf(t, ok_del,
							"E3 (%v) step %d: deleted row id=%d text=%q mapped to wrong idx=%d (got_txt=%q, first_surv=%d, conf=%d, first_unconf=%v)",
							lay, step, old_lines[top_idx].id, anchor_txt, got_idx, lines[got_idx].text, first_surv_pos, conf_pos, first_unconfirmable)
						if ok_del {
							if matched_first_surv {
								lay_next += 1
								lay_next_exact += 1
							} else if matched_same_ctx || matched_del_inter_ctx {
								lay_next += 1
								lay_next_same_ctx += 1
							} else {
								lay_exception += 1
								if matched_conf_after do lay_exception_conf += 1
								else do lay_exception_same_ctx += 1
							}
						}
					}
				}
			}

			if len(hs.transport_sends) > 128 {
				for s in hs.transport_sends do delete(s)
				clear(&hs.transport_sends)
				send_idx = 0
			}
			free_all(context.temp_allocator)
		}

		checked := lay_self + lay_next + lay_exception
		log.infof("E3 random (%v/%v): checked=%d, self=%d, next=%d (first_surv=%d, same_ctx=%d), exception=%d (conf_next=%d, same_ctx=%d)",
			plat, lay, checked, lay_self, lay_next, lay_next_exact, lay_next_same_ctx, lay_exception, lay_exception_conf, lay_exception_same_ctx)
		testing.expectf(t, checked >= 450, "E3 (%v): expected >= 450 verified random edit steps, got %d", lay, checked)
		total_self += lay_self
		total_next += lay_next
		total_exception += lay_exception
	}
	log.infof("E3 random TOTAL (1000 steps): self=%d, next=%d, exception=%d", total_self, total_next, total_exception)
}

// D6: 50,000-line ALL-WRAPPED diff single-update latency & correctness benchmark.
// Every single one of the 50,000 lines wraps into >= 2 visual rows (~100,000 visual rows),
// with edits at both ends so the middle-region anchor mapping runs over the full 50,000 rows.
@(test)
test_s7d_d6_50k_wrapped_diff_update_benchmark :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 900, 600)
	defer s7a_teardown(eng, v, hs)

	N_LINES :: 50_000
	// ~130 chars per line -> wraps into 2 visual lines in a 900dp pane (code_avail_w ~ 540dp).
	pad_tail := " alpha_beta_gamma_delta_epsilon_zeta_eta_theta_iota_kappa_lambda_mu_nu_xi_omicron_pi_rho_sigma_tau_upsilon"

	build_50k_patch :: proc(ins_top, ins_bot: int, tail: string) -> string {
		total := N_LINES + ins_top + ins_bot
		b := strings.builder_make(0, total * 130 + 256)
		fmt.sbprintf(&b, "diff --git a/src/f_000.odin b/src/f_000.odin\nnew file mode 100644\n--- /dev/null\n+++ b/src/f_000.odin\n@@ -0,0 +1,%d @@\n", total)
		for i in 0 ..< ins_top {
			fmt.sbprintf(&b, "+top_inserted_wrapped_%05d%s\n", i, tail)
		}
		for i in 0 ..< N_LINES {
			if i % 3 == 1 {
				fmt.sbprintf(&b, "+}} // repeated_wrapped_brace_comment_filler%s\n", tail)
			} else if i % 3 == 2 {
				fmt.sbprintf(&b, "+// repeated_wrapped_blank_separator_line_filler%s\n", tail)
			} else {
				fmt.sbprintf(&b, "+wline_%05d%s\n", i, tail)
			}
		}
		for i in 0 ..< ins_bot {
			fmt.sbprintf(&b, "+bot_inserted_wrapped_%05d%s\n", i, tail)
		}
		return strings.to_string(b)
	}

	patch_v1 := build_50k_patch(0, 0, pad_tail)
	defer delete(patch_v1)
	patch_v2 := build_50k_patch(5, 5, pad_tail)
	defer delete(patch_v2)

	now := 2.0
	ui.changes_set_opened(&v.shell, "src/f_000.odin", true)
	s7c_send_snap(v, 1, add = N_LINES)
	v.shell.changes.large_shown[strings.clone("src/f_000.odin")] = true
	s7c_settle(v, &now)

	send_idx := 0
	c0, _ := s7b_collect_patch_calls(hs, send_idx)
	send_idx = len(hs.transport_sends)
	for c in c0 {
		s7b_send_patch_result(v, c, patch_v1)
	}
	now += 0.02
	_ = view_render_frame(v, now)

	wc := v.shell.changes.section_wraps["src/f_000.odin"]
	testing.expectf(t, len(wc.rows) >= 2 * N_LINES,
		"D6 50k: expected all 50,000 lines to wrap (>= 100,000 visual rows), got %d", len(wc.rows))

	// Scroll to the middle (~line 25,000, on a repeated brace line!) so D1 runs its middle-region matcher.
	sb := s7b_find_diff_scroll(v)
	testing.expect(t, sb != nil)
	if sb == nil do return
	mid_row := 25_000
	mid_vri := 0
	for vr, vri in wc.rows {
		if vr.kind == .Line && int(vr.patch_row_idx) == mid_row {
			mid_vri = vri
			break
		}
	}
	sb.scroll.y = wc.y_offsets[mid_vri] + 80.0
	sb.scroll_target.y = sb.scroll.y
	v.dirty = true
	now += 0.02
	_ = view_render_frame(v, now)
	// Step 1 row further so the repeated `}` line right after wline_24999 is anchored at top!
	top_anchor_before := int(v.shell.changes.anchor.patch_row_idx)
	scroll_before := sb.scroll.y

	// Trigger update via replace_git, then time the FULL update (changes_handle_patch_result + D1 map + re-wrap + render frame)!
	s7c_send_replace(v, 1, add = N_LINES + 10)
	now += 0.02
	v.dirty = true
	_ = view_render_frame(v, now)
	c1, _ := s7b_collect_patch_calls(hs, send_idx)
	testing.expect(t, len(c1) == 1)

	t0 := time.tick_now()
	for c in c1 {
		ui.changes_handle_patch_result(&v.shell, &v.store, c, "ses_1", "src/f_000.odin", patch_v2, false)
	}
	flush_shell_effects(v)
	t_after_patch := time.tick_now()
	now += 0.02
	_ = view_render_frame(v, now)
	t_after_render := time.tick_now()

	handle_ms := time.duration_milliseconds(time.tick_diff(t0, t_after_patch))
	render_ms := time.duration_milliseconds(time.tick_diff(t_after_patch, t_after_render))
	total_ms := time.duration_milliseconds(time.tick_diff(t0, t_after_render))
	wc2 := v.shell.changes.section_wraps["src/f_000.odin"]
	log.infof("D6 50k wrapped diff update: handle+D1_map=%.2f ms, rewrap+render=%.2f ms, total=%.2f ms (visual_rows=%d)",
		handle_ms, render_ms, total_ms, len(wc2.rows))

	// Verify exact shift: +5 wrapped lines inserted above -> anchor patch_row_idx increased by 5,
	// and scroll.y shifted by the exact height of those 5 inserted wrapped lines!
	top_anchor_after := int(v.shell.changes.anchor.patch_row_idx)
	testing.expect_value(t, top_anchor_after, top_anchor_before + 5)
	ins_visual_rows := len(wc2.rows) - len(wc.rows)
	expected_shift := f32(ins_visual_rows / 2) * ui.CHANGES_CODE_ROW_H_DP // 5 inserted at top, 5 at bottom (identical wrap width)
	testing.expectf(t, abs((sb.scroll.y - scroll_before) - expected_shift) < 2.0,
		"D6 50k: expected scroll shift +%.1fdp for 5 wrapped lines above, got %.1fdp", expected_shift, sb.scroll.y - scroll_before)

	// Verify bounded UI_Box count and 0 idle frames after settling!
	live_boxes := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index do live_boxes += 1
	}
	testing.expectf(t, live_boxes < 700, "D6 50k: live UI_Box count %d >= 700", live_boxes)
	for _ in 0 ..< 15 {
		now += 0.05
		if !view_render_frame(v, now) do break
	}
	testing.expect(t, !view_render_frame(v, now + 0.5), "D6 50k: must produce 0 idle frames after settling")
}

// ============================================================================
// S7 Second Follow-up (E1–E3)
// ============================================================================

@(private)
S7e_Folder_Spec :: struct {
	path:  string,
	count: int,
}

@(private)
s7e_send_uncommitted_list :: proc(
	v: ^View,
	is_snap: bool,
	files: []string,
	folders: []S7e_Folder_Spec = nil,
	cut: bool = false,
	add: int = 40,
) {
	b := strings.builder_make(0, 2048, context.temp_allocator)
	sid := proto.store_topic_sub_id(&v.store, .Git_Status)
	if is_snap {
		fmt.sbprintf(&b, `{{"kind":"snap","subId":"%s","topic":"git.status","data":{{"session":"ses_1",`, sid)
	} else {
		fmt.sbprintf(&b, `{{"kind":"ops","subId":"%s","ops":[{{"op":"replace_git",`, sid)
	}
	fmt.sbprintf(
		&b,
		`"rev":2,"scope":"uncommitted","machine":"m1","root":"/repo","range":{{"from":"HEAD","to":"working"}},"branch":"feat/s7e","baseBranch":"main","cut":%s,"changedFiles":[`,
		cut ? "true" : "false",
	)
	for p, i in files {
		if i > 0 do strings.write_byte(&b, ',')
		fmt.sbprintf(&b, `{{"path":"%s","status":"modified","additions":%d,"deletions":0}}`, p, add)
	}
	strings.write_string(&b, `],"folders":[`)
	for fl, i in folders {
		if i > 0 do strings.write_byte(&b, ',')
		fmt.sbprintf(&b, `{{"path":"%s","files":%d}}`, fl.path, fl.count)
	}
	if is_snap {
		strings.write_string(&b, `]}}`)
	} else {
		strings.write_string(&b, `]}]}`)
	}
	raw := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)raw, true)
}

@(private)
s7e_find_summary_row_rel_y :: proc(v: ^View, path: string) -> (rel_y: f32, ok: bool) {
	sb := s7b_find_diff_scroll(v)
	if sb == nil do return 0, false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.role == .Button && b.aria.label == path && b.rect.x0 >= sb.rect.x0 {
			// File summary row `##df_row_...` (height == CHANGES_SUMMARY_ROW_H_DP = 26dp)
			if abs(ui.rect_h(b.rect) - ui.CHANGES_SUMMARY_ROW_H_DP) < 1.0 {
				return b.rect.y0 - sb.rect.y0, true
			}
		}
		if b.text == path && b.parent != nil && b.rect.x0 >= sb.rect.x0 {
			// Folder summary row child `##df_flp_...` inside `##df_fld_...` (height == 26dp)
			if abs(ui.rect_h(b.parent.rect) - ui.CHANGES_SUMMARY_ROW_H_DP) < 1.0 {
				return b.parent.rect.y0 - sb.rect.y0, true
			}
		}
	}
	return 0, false
}

// E1: While scrolled inside the Uncommitted summary list, anchor on the top summary row (file or
// new folder) by path instead of the first diff section; preserve position on edits below/above,
// advance to the next surviving row if anchored row disappears (staying at list end if none after),
// leave scroll untouched when scrolled on top banner/button, and compose cleanly with D3 tab restore.
@(test)
test_s7e_e1_summary_list_anchor_stability :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		now := 2.0
		files := make([dynamic]string, 0, 70)
		defer {
			for p in files do delete(p)
			delete(files)
		}
		for i in 0 ..< 60 {
			append(&files, fmt.aprintf("src/f_%03d.odin", i))
		}

		s7e_send_uncommitted_list(v, true, files[:])
		s7c_settle(v, &now)

		sb := s7b_find_diff_scroll(v)
		testing.expect(t, sb != nil)
		if sb == nil do continue

		// Scroll into middle of the 60-file summary list (scroll.y = 500 -> row 19 at y0=498, rel_y=-2).
		sb.scroll.y = 500.0
		sb.scroll_target.y = 500.0
		s7c_settle(v, &now, 2)

		y19_before, ok19 := s7e_find_summary_row_rel_y(v, "src/f_019.odin")
		testing.expect(t, ok19, fmt.tprintf("E1 (%v): src/f_019.odin must be visible at scroll=500", plat))
		testing.expectf(t, abs(y19_before - (-2.0)) < 1.0, "E1 (%v): expected f_019 at rel_y=-2, got %.1f", plat, y19_before)

		// Case 1a: Commit/remove the FIRST file -> must NOT jump to diff area (500 -> 1543)!
		// f_019 moves up 1 row, so scroll.y moves 500 -> 474 and f_019 stays at rel_y = -2!
		delete(files[0])
		ordered_remove(&files, 0)
		s7e_send_uncommitted_list(v, false, files[:])
		now += 0.02
		_ = view_render_frame(v, now)

		y19_after_rem0, ok19_a := s7e_find_summary_row_rel_y(v, "src/f_019.odin")
		testing.expect(t, ok19_a, fmt.tprintf("E1 (%v) remove first: f_019 vanished (scroll=%.1f)", plat, sb.scroll.y))
		testing.expectf(t, abs(y19_after_rem0 - y19_before) < 1.0,
			"E1 (%v) remove first: f_019 moved from %.1f to %.1f (scroll=%.1f)", plat, y19_before, y19_after_rem0, sb.scroll.y)
		testing.expectf(t, abs(sb.scroll.y - 474.0) < 1.0,
			"E1 (%v) remove first: expected scroll=474, got %.1f", plat, sb.scroll.y)

		// Case 1b: Append a file at the END -> list below changed, scroll & f_019 must NOT move!
		append(&files, strings.clone("src/f_060.odin"))
		s7e_send_uncommitted_list(v, false, files[:])
		now += 0.02
		_ = view_render_frame(v, now)

		y19_after_append, ok19_b := s7e_find_summary_row_rel_y(v, "src/f_019.odin")
		testing.expect(t, ok19_b)
		testing.expectf(t, abs(y19_after_append - y19_before) < 1.0,
			"E1 (%v) append end: f_019 moved from %.1f to %.1f (scroll=%.1f)", plat, y19_before, y19_after_append, sb.scroll.y)
		testing.expectf(t, abs(sb.scroll.y - 474.0) < 1.0,
			"E1 (%v) append end: expected scroll=474, got %.1f", plat, sb.scroll.y)

		// Case 1c: Prepend a file at the START -> scroll moves +26 (474 -> 500), f_019 stays at rel_y = -2!
		inject_at(&files, 0, strings.clone("src/f_aaa.odin"))
		s7e_send_uncommitted_list(v, false, files[:])
		now += 0.02
		_ = view_render_frame(v, now)

		y19_after_prepend, ok19_c := s7e_find_summary_row_rel_y(v, "src/f_019.odin")
		testing.expect(t, ok19_c)
		testing.expectf(t, abs(y19_after_prepend - y19_before) < 1.0,
			"E1 (%v) prepend start: f_019 moved from %.1f to %.1f (scroll=%.1f)", plat, y19_before, y19_after_prepend, sb.scroll.y)
		testing.expectf(t, abs(sb.scroll.y - 500.0) < 1.0,
			"E1 (%v) prepend start: expected scroll=500, got %.1f", plat, sb.scroll.y)

		// Case 1d: Patch sections loading below must NOT move the summary list!
		_ = s7c_answer_all_patches(v, hs, 0, lines = 80)
		now += 0.02
		_ = view_render_frame(v, now)
		y19_after_patch, ok19_p := s7e_find_summary_row_rel_y(v, "src/f_019.odin")
		testing.expect(t, ok19_p)
		testing.expectf(t, abs(y19_after_patch - y19_before) < 1.0,
			"E1 (%v) patch below: f_019 moved from %.1f to %.1f (scroll=%.1f)", plat, y19_before, y19_after_patch, sb.scroll.y)
		testing.expectf(t, abs(sb.scroll.y - 500.0) < 1.0,
			"E1 (%v) patch below: expected scroll=500, got %.1f", plat, sb.scroll.y)

		// Case 2: Middle anchored row ITSELF disappears (remove f_019) -> f_020 pinned to top (rel_y = 0)!
		rem_idx := -1
		for p, i in files {
			if p == "src/f_019.odin" {
				rem_idx = i
				break
			}
		}
		testing.expect(t, rem_idx >= 0)
		if rem_idx >= 0 {
			delete(files[rem_idx])
			ordered_remove(&files, rem_idx)
		}
		s7e_send_uncommitted_list(v, false, files[:])
		now += 0.02
		_ = view_render_frame(v, now)

		y20, ok20 := s7e_find_summary_row_rel_y(v, "src/f_020.odin")
		testing.expect(t, ok20, fmt.tprintf("E1 (%v) remove anchored middle: f_020 must be visible", plat))
		testing.expectf(t, abs(y20) < 1.0,
			"E1 (%v) remove anchored middle: expected f_020 pinned at top (rel_y=0), got %.1f (scroll=%.1f)", plat, y20, sb.scroll.y)
		testing.expect_value(t, v.shell.changes.sticky_section_path, "")

		// Case 3: New-folder rows at end of summary list!
		folders_2 := []S7e_Folder_Spec{{path = "gen_alpha", count = 120}, {path = "gen_beta", count = 150}}
		s7e_send_uncommitted_list(v, false, files[:], folders_2)
		now += 0.02
		_ = view_render_frame(v, now)

		// Scroll so `gen_alpha` (index == len(files)) is at top with 2dp offset.
		gen_a_y0 := 4.0 + f32(len(files)) * ui.CHANGES_SUMMARY_ROW_H_DP
		sb.scroll.y = gen_a_y0 + 2.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now, 2)

		y_ga_before, ok_ga := s7e_find_summary_row_rel_y(v, "gen_alpha")
		testing.expect(t, ok_ga, fmt.tprintf("E1 (%v) folder row: gen_alpha must be visible", plat))
		testing.expectf(t, abs(y_ga_before - (-2.0)) < 1.0, "E1 (%v) folder row: expected rel_y=-2, got %.1f", plat, y_ga_before)

		// Prepend a file above -> gen_alpha must stay at rel_y = -2!
		inject_at(&files, 0, strings.clone("src/f_aab.odin"))
		s7e_send_uncommitted_list(v, false, files[:], folders_2)
		now += 0.02
		_ = view_render_frame(v, now)
		y_ga_after, ok_ga_a := s7e_find_summary_row_rel_y(v, "gen_alpha")
		testing.expect(t, ok_ga_a)
		testing.expectf(t, abs(y_ga_after - y_ga_before) < 1.0,
			"E1 (%v) folder row prepend: gen_alpha moved from %.1f to %.1f", plat, y_ga_before, y_ga_after)

		// Remove gen_alpha -> next surviving folder gen_beta pinned to top (rel_y = 0)!
		folders_1 := []S7e_Folder_Spec{{path = "gen_beta", count = 150}}
		s7e_send_uncommitted_list(v, false, files[:], folders_1)
		now += 0.02
		_ = view_render_frame(v, now)
		y_gb, ok_gb := s7e_find_summary_row_rel_y(v, "gen_beta")
		testing.expect(t, ok_gb)
		testing.expectf(t, abs(y_gb) < 1.0, "E1 (%v) remove folder: expected gen_beta at top (rel_y=0), got %.1f", plat, y_gb)

		// Remove gen_beta (LAST row of summary list, nothing after it!) -> stay at end of list (last file pinned), do NOT enter diff area!
		s7e_send_uncommitted_list(v, false, files[:], nil)
		now += 0.02
		_ = view_render_frame(v, now)
		last_file := files[len(files) - 1]
		y_last, ok_last := s7e_find_summary_row_rel_y(v, last_file)
		prefix_h := 4.0 + 4.0 + f32(len(files)) * ui.CHANGES_SUMMARY_ROW_H_DP + 1.0
		testing.expect(t, ok_last, fmt.tprintf("E1 (%v) remove last row: last file %s must stay visible", plat, last_file))
		testing.expectf(t, abs(y_last) < 1.0, "E1 (%v) remove last row: expected %s at top (rel_y=0), got %.1f", plat, last_file, y_last)
		testing.expectf(t, sb.scroll.y < prefix_h, "E1 (%v) remove last row: scroll %.1f must stay inside list (< %.1f)", plat, sb.scroll.y, prefix_h)
		testing.expect_value(t, v.shell.changes.sticky_section_path, "")

		// Case 4: Top inside cut banner above summary list -> scroll position must NOT change!
		s7e_send_uncommitted_list(v, false, files[:], nil, cut = true)
		s7c_settle(v, &now, 1)
		sb.scroll.y = 14.0
		sb.scroll_target.y = 14.0
		s7c_settle(v, &now, 2)
		inject_at(&files, 0, strings.clone("src/f_aac.odin"))
		inject_at(&files, 0, strings.clone("src/f_aad.odin"))
		s7e_send_uncommitted_list(v, false, files[:], nil, cut = true)
		now += 0.02
		_ = view_render_frame(v, now)
		testing.expectf(t, abs(sb.scroll.y - 14.0) < 0.5,
			"E1 (%v) top in cut banner: expected scroll to stay at 14.0, got %.1f", plat, sb.scroll.y)

		// Case 5: Tab switch (Changes -> Files -> Changes) while list changes -> restores + anchors on frame 1!
		s7e_send_uncommitted_list(v, false, files[:], nil, cut = false)
		s7c_settle(v, &now, 2)
		idx25 := -1
		for p, i in files {
			if p == "src/f_025.odin" {
				idx25 = i
				break
			}
		}
		testing.expect(t, idx25 > 5)
		sb.scroll.y = 4.0 + f32(idx25) * ui.CHANGES_SUMMARY_ROW_H_DP + 4.0
		sb.scroll_target.y = sb.scroll.y
		s7c_settle(v, &now, 2)
		y25_before, ok25 := s7e_find_summary_row_rel_y(v, "src/f_025.odin")
		testing.expect(t, ok25 && abs(y25_before - (-4.0)) < 1.0)

		// Switch to Files tab so Changes diff_scroll is pruned (and git.status unsubscribes).
		ui.panes_open_tab(&v.shell.panes, .Files, 1)
		s7c_settle(v, &now, 2)

		// Return to Changes tab (re-subscribes git.status; D3 restores saved scroll on frame 1),
		// then deliver the fresh snap with 3 files prepended above f_025!
		ui.panes_open_tab(&v.shell.panes, .Changes, 1)
		now += 0.02
		v.dirty = true
		_ = view_render_frame(v, now)
		inject_at(&files, 0, strings.clone("src/f_tab_0.odin"))
		inject_at(&files, 0, strings.clone("src/f_tab_1.odin"))
		inject_at(&files, 0, strings.clone("src/f_tab_2.odin"))
		s7e_send_uncommitted_list(v, true, files[:], nil, cut = false)
		testing.expect_value(t, len(v.store.git_changed_files), len(files))
		now += 0.02
		_ = view_render_frame(v, now)
		y25_after, ok25_a := s7e_find_summary_row_rel_y(v, "src/f_025.odin")
		testing.expect(t, ok25_a, fmt.tprintf("E1 (%v) tab return: f_025 must be visible", plat))
		testing.expectf(t, abs(y25_after - y25_before) < 1.0,
			"E1 (%v) tab return: expected f_025 at rel_y=%.1f, got %.1f", plat, y25_before, y25_after)

		// Also test tab switch when the anchored summary row ITSELF disappears while on Files tab!
		ui.panes_open_tab(&v.shell.panes, .Files, 1)
		s7c_settle(v, &now, 2)
		ui.panes_open_tab(&v.shell.panes, .Changes, 1)
		now += 0.02
		v.dirty = true
		_ = view_render_frame(v, now)
		rem25 := -1
		for p, i in files {
			if p == "src/f_025.odin" {
				rem25 = i
				break
			}
		}
		if rem25 >= 0 {
			delete(files[rem25])
			ordered_remove(&files, rem25)
		}
		s7e_send_uncommitted_list(v, true, files[:], nil, cut = false)
		testing.expect_value(t, len(v.store.git_changed_files), len(files))
		now += 0.02
		_ = view_render_frame(v, now)
		y26_after, ok26_a := s7e_find_summary_row_rel_y(v, "src/f_026.odin")
		testing.expect(t, ok26_a, fmt.tprintf("E1 (%v) tab return deleted row: f_026 must be visible", plat))
		testing.expectf(t, abs(y26_after) < 1.0,
			"E1 (%v) tab return deleted row: expected f_026 at rel_y=0, got %.1f", plat, y26_after)

		// Zero idle frames after settling.
		for _ in 0 ..< 15 {
			now += 0.05
			if !view_render_frame(v, now) do break
		}
		testing.expect(t, !view_render_frame(v, now + 0.5), "E1: must produce 0 idle frames after settling")
	}
}

// E2: When a non-unique row in the middle region has 0 matching adjacent rows, it must be treated
// as not found and fall back to the next surviving row instead of jumping to an unrelated identical
// row elsewhere in the patch. Applies equally to the anchored row and every subsequent row.
@(test)
test_s7e_e2_deleted_repeated_row_falls_back_to_next_row :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		for lay in ([?]ui.Changes_Diff_Layout{.Unified, .Split}) {
			eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
			defer s7a_teardown(eng, v, hs)

			now := 2.0
			ui.shell_set_changes_layout(&v.shell, lay)

			// Build 60 blocks of 3 lines: unique fn_NNN, "}", unique end_NNN (so `}` has unique neighbors!).
			base_lines := make([dynamic]string, 0, 180, context.temp_allocator)
			for i in 0 ..< 60 {
				append(&base_lines, fmt.tprintf("fn_begin_%03d() {{", i))
				append(&base_lines, "}")
				append(&base_lines, fmt.tprintf("fn_after_%03d()", i))
			}

			s7c_send_snap(v, 1, add = len(base_lines))
			s7c_settle(v, &now)
			idx := 0
			cids, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", base_lines[:]))
			}
			s7c_settle(v, &now)

			sb := s7b_find_diff_scroll(v)
			testing.expect(t, sb != nil)
			if sb == nil do continue

			// Case 1: Anchor on `}` of block 25, then delete that `}` AND insert 1 line at top & bottom
			// so the entire body is in the middle region! Must fall back to `fn_after_025()`, NOT jump to another `}`!
			sb.scroll.y = 1520.0
			sb.scroll_target.y = 1520.0
			s7c_settle(v, &now)
			b25_y, ok_b25 := s7d_find_diff_line_rel_y(v, "fn_begin_025() {")
			testing.expect(t, ok_b25)
			if !ok_b25 do continue
			sb.scroll.y = sb.scroll.y + (b25_y - 32.0) + 20.0 // puts `}` (line 76) at sticky bottom (32dp)
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)

			a25_before, ok_a25 := s7d_find_diff_line_rel_y(v, "fn_after_025()")
			testing.expect(t, ok_a25)
			// Verify `}` is indeed anchored (patch_row_idx = 1 + 76 = 77).
			testing.expect_value(t, int(v.shell.changes.anchor.patch_row_idx), 77)

			upd1 := make([dynamic]string, 0, len(base_lines) + 2, context.temp_allocator)
			append(&upd1, "top_shift_0()")
			for ln, li in base_lines {
				if li == 76 do continue // delete the anchored `}`!
				append(&upd1, ln)
			}
			append(&upd1, "bot_shift_0()")

			s7c_send_replace(v, 1, add = len(upd1))
			s7c_settle(v, &now, 1)
			cids2, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids2 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", upd1[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			// `fn_after_025()` must move up by exactly 1 line (from ~52dp to ~32dp), NOT jump away!
			a25_after, ok_a25_a := s7d_find_diff_line_rel_y(v, "fn_after_025()")
			testing.expect(t, ok_a25_a, fmt.tprintf("E2 (%v/%v) case 1: fn_after_025 vanished (jumped to wrong `}`!)", plat, lay))
			testing.expectf(t, abs(a25_after - (a25_before - 20.0)) < 2.0,
				"E2 (%v/%v) case 1: expected fn_after_025 at y=%.1f, got %.1f", plat, lay, a25_before - 20.0, a25_after)

			// Case 2: Row appears TWICE in old middle (line 10 & line 50) and ONCE in new middle (line 10 deleted,
			// line 50's neighbors edited so score == 0). Must NOT jump 40 lines down to line 50!
			dup2_old := make([dynamic]string, 0, 120, context.temp_allocator)
			for i in 0 ..< 100 {
				if i == 30 || i == 70 {
					append(&dup2_old, "rare_dup_token()")
				} else {
					append(&dup2_old, fmt.tprintf("case2_row_%03d", i))
				}
			}
			s7c_send_replace(v, 1, add = len(dup2_old))
			s7c_settle(v, &now, 1)
			cids3, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids3 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", dup2_old[:]))
			}
			s7c_settle(v, &now)

			// Scroll so line 30 ("rare_dup_token()") is right at sticky bottom (32dp).
			sb.scroll.y = 600.0
			sb.scroll_target.y = 600.0
			s7c_settle(v, &now)
			r29_y, ok_r29 := s7d_find_diff_line_rel_y(v, "case2_row_029")
			testing.expect(t, ok_r29)
			if !ok_r29 do continue
			sb.scroll.y = sb.scroll.y + (r29_y - 32.0) + 20.0
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)
			r31_before, ok_r31 := s7d_find_diff_line_rel_y(v, "case2_row_031")
			testing.expect(t, ok_r31)
			testing.expect_value(t, int(v.shell.changes.anchor.patch_row_idx), 31) // 1 + 30

			// Delete line 30 AND change neighbors of line 70 (69 & 71) + shift top/bot so all is in middle!
			dup2_new := make([dynamic]string, 0, 120, context.temp_allocator)
			append(&dup2_new, "case2_top_ins")
			for ln, li in dup2_old {
				if li == 30 do continue
				if li == 69 {
					append(&dup2_new, "case2_edited_69")
				} else if li == 71 {
					append(&dup2_new, "case2_edited_71")
				} else {
					append(&dup2_new, ln)
				}
			}
			append(&dup2_new, "case2_bot_ins")

			s7c_send_replace(v, 1, add = len(dup2_new))
			s7c_settle(v, &now, 1)
			cids4, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids4 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", dup2_new[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			r31_after, ok_r31_a := s7d_find_diff_line_rel_y(v, "case2_row_031")
			testing.expect(t, ok_r31_a, fmt.tprintf("E2 (%v/%v) case 2: case2_row_031 vanished (jumped to line 70!)", plat, lay))
			testing.expectf(t, abs(r31_after - (r31_before - 20.0)) < 2.0,
				"E2 (%v/%v) case 2: expected case2_row_031 at y=%.1f, got %.1f", plat, lay, r31_before - 20.0, r31_after)

			// Case 3: Deleted anchor followed by 6 deleted repeated rows + surviving repeated `}` (whose next row survived).
			// Includes a closer unrelated `}` ABOVE idx 40 so distance tie-break would jump backward if E2 were missing!
			c3_old := make([dynamic]string, 0, 120, context.temp_allocator)
			for i in 0 ..< 40 {
				if i == 37 {
					append(&c3_old, "}")
				} else {
					append(&c3_old, fmt.tprintf("c3_head_%02d", i))
				}
			}
			append(&c3_old, "}") // idx 40 (anchor, deleted)
			append(&c3_old, "")  // idx 41 (deleted)
			append(&c3_old, "}") // idx 42 (deleted)
			append(&c3_old, "")  // idx 43 (deleted)
			append(&c3_old, "}") // idx 44 (deleted)
			append(&c3_old, "")  // idx 45 (deleted)
			append(&c3_old, "}") // idx 46 (SURVIVES, followed by c3_tail_00!)
			for i in 0 ..< 50 {
				append(&c3_old, fmt.tprintf("c3_tail_%02d", i))
				if i % 4 == 0 {
					append(&c3_old, "}")
					append(&c3_old, "")
				}
			}
			s7c_send_replace(v, 1, add = len(c3_old))
			s7c_settle(v, &now, 1)
			cids5, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids5 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", c3_old[:]))
			}
			s7c_settle(v, &now)

			sb.scroll.y = 800.0
			sb.scroll_target.y = 800.0
			s7c_settle(v, &now)
			h39_y, ok_h39 := s7d_find_diff_line_rel_y(v, "c3_head_39")
			testing.expect(t, ok_h39)
			if !ok_h39 do continue
			sb.scroll.y = sb.scroll.y + (h39_y - 32.0) + 20.0 // anchors idx 40 (`}`) at sticky bottom (32dp)
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)
			testing.expect_value(t, int(v.shell.changes.anchor.patch_row_idx), 41) // 1 + 40

			// Delete idx 40..45 (6 repeated rows!), keep idx 46 (`}`) + c3_tail_00! Shift top & bot so middle runs.
			c3_new := make([dynamic]string, 0, len(c3_old), context.temp_allocator)
			append(&c3_new, "c3_top_ins")
			for ln, li in c3_old {
				if li >= 40 && li <= 45 do continue
				append(&c3_new, ln)
			}
			append(&c3_new, "c3_bot_ins")

			s7c_send_replace(v, 1, add = len(c3_new))
			s7c_settle(v, &now, 1)
			cids6, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids6 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", c3_new[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			// Surviving idx 46 (`}`) is now at index 41 in c3_new (patch_row_idx = 42), right above c3_tail_00!
			// So `c3_tail_00` sits at y = 32 + 20 = 52dp!
			t0_y, ok_t0 := s7d_find_diff_line_rel_y(v, "c3_tail_00")
			testing.expect(t, ok_t0, fmt.tprintf("E2 (%v/%v) case 3: c3_tail_00 vanished!", plat, lay))
			testing.expectf(t, abs(t0_y - 52.0) < 2.0,
				"E2 (%v/%v) case 3: expected c3_tail_00 at y=52dp (below surviving `}`), got %.1f", plat, lay, t0_y)

			// Case 4: Truly UNIQUE row in both old and new middle whose BOTH neighbors changed still matches itself!
			u_old := make([dynamic]string, 0, 100, context.temp_allocator)
			for i in 0 ..< 80 do append(&u_old, fmt.tprintf("u4_row_%03d", i))
			s7c_send_replace(v, 1, add = len(u_old))
			s7c_settle(v, &now, 1)
			cids7, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids7 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", u_old[:]))
			}
			s7c_settle(v, &now)

			sb.scroll.y = 700.0
			sb.scroll_target.y = 700.0
			s7c_settle(v, &now)
			u35_y, ok_u35 := s7d_find_diff_line_rel_y(v, "u4_row_035")
			testing.expect(t, ok_u35)
			if !ok_u35 do continue
			sb.scroll.y = sb.scroll.y + (u35_y - 32.0) // anchor directly on unique u4_row_035 at 32dp
			sb.scroll_target.y = sb.scroll.y
			s7c_settle(v, &now)

			u_new := make([dynamic]string, 0, 105, context.temp_allocator)
			append(&u_new, "u4_top_ins_0", "u4_top_ins_1", "u4_top_ins_2")
			for ln, li in u_old {
				if li == 34 {
					append(&u_new, "u4_edited_prev")
				} else if li == 36 {
					append(&u_new, "u4_edited_next")
				} else {
					append(&u_new, ln)
				}
			}
			append(&u_new, "u4_bot_ins")

			s7c_send_replace(v, 1, add = len(u_new))
			s7c_settle(v, &now, 1)
			cids8, _ := s7b_collect_patch_calls(hs, idx)
			idx = len(hs.transport_sends)
			for c in cids8 {
				s7b_send_patch_result(v, c, s7d_build_added_file_patch("src/f_000.odin", u_new[:]))
			}
			now += 0.02
			_ = view_render_frame(v, now)

			u35_after, ok_u35_a := s7d_find_diff_line_rel_y(v, "u4_row_035")
			testing.expect(t, ok_u35_a, fmt.tprintf("E2 (%v/%v) case 4: unique row u4_row_035 vanished", plat, lay))
			testing.expectf(t, abs(u35_after - 32.0) < 2.0,
				"E2 (%v/%v) case 4: expected unique row u4_row_035 pinned at 32dp, got %.1f", plat, lay, u35_after)
		}
	}
}
