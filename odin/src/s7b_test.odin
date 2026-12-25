package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:testing"
import proto "proto"
import ui "ui"

// S7-B Verification Suite (B1–B7 S7-A Fixes + B8–B15 Changes Pane).

PATCH_CASES_FIXTURE   :: #load("../../plugin/test/fixtures/patch.cases.json", string)
GIT_STATUS_LIVE_FIX   :: #load("../../plugin/test/fixtures/git.status.live.json")
GIT_PATCH_LIVE_FIX    :: #load("../../plugin/test/fixtures/git.patch.json")

@(private)
s7b_find_files_tree_box :: proc(v: ^View) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if (.Scroll_Y in b.flags) && ui.rect_w(b.rect) > 190.0 && ui.rect_w(b.rect) < 205.0 {
			return b
		}
	}
	return nil
}

@(private)
s7b_find_files_viewer_box :: proc(v: ^View) -> ^ui.UI_Box {
	tree := s7b_find_files_tree_box(v)
	if tree == nil do return nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if (.Scroll_Y in b.flags) && b != tree && b.rect.x0 >= tree.rect.x1 - 2.0 && ui.rect_w(b.rect) > 200.0 {
			return b
		}
	}
	return nil
}

@(private)
s7b_make_files_snap :: proc(sub_id, path: string, count: int, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(0, count * 64 + 128, allocator)
	fmt.sbprintf(&b, `{{"kind":"snap","subId":"%s","topic":"files.tree","data":{{"session":"ses_1","path":"%s","entries":[`, sub_id, path)
	for i := 0; i < count; i += 1 {
		if i > 0 do strings.write_byte(&b, ',')
		fmt.sbprintf(&b, `{{"name":"file_%03d.odin","path":"%s/file_%03d.odin","kind":"file","size":10}}`, i, path, i)
	}
	strings.write_string(&b, `]}}`)
	return strings.to_string(b)
}

@(private)
s7b_make_files_replace :: proc(sub_id, path: string, count: int, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(0, count * 64 + 128, allocator)
	fmt.sbprintf(&b, `{{"kind":"ops","subId":"%s","ops":[{{"op":"replace_tree","path":"%s","entries":[`, sub_id, path)
	for i := 0; i < count; i += 1 {
		if i > 0 do strings.write_byte(&b, ',')
		fmt.sbprintf(&b, `{{"name":"file_%03d.odin","path":"%s/file_%03d.odin","kind":"file","size":10}}`, i, path, i)
	}
	strings.write_string(&b, `]}]}`)
	return strings.to_string(b)
}

// B1: Scrolling file tree to row 40 then shrinking to 35 items must clamp scroll before computing visible rows.
@(test)
test_s7b_b1_files_tree_shrink_scroll :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	sub_id := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	snap60 := s7b_make_files_snap(sub_id, "/repo", 60)
	view_handle_transport_frame(v, transmute([]u8)snap60, true)
	_ = view_render_frame(v, 1.1)

	tree := s7b_find_files_tree_box(v)
	testing.expect(t, tree != nil, "files tree scroll container must exist")
	if tree == nil do return

	// Scroll to row 40 (40 * 27 = 1080) and settle.
	tree.scroll.y = 40.0 * ui.FILES_TREE_STRIDE_DP
	tree.scroll_target.y = tree.scroll.y
	v.dirty = true
	_ = view_render_frame(v, 1.2)
	testing.expect(t, tree.scroll.y > 700.0, "tree should be scrolled down")

	// Shrink directory to 35 items via replace_tree and render ONE frame (no mouse move).
	rep35 := s7b_make_files_replace(sub_id, "/repo", 35)
	view_handle_transport_frame(v, transmute([]u8)rep35, true)
	_ = view_render_frame(v, 1.3)

	// Count rendered file rows visible in the tree on this very frame.
	drawn_files := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if strings.has_prefix(b.text, "file_") && strings.has_suffix(b.text, ".odin") {
			drawn_files += 1
		}
	}
	// Viewport is ~730dp -> ~27 rows fit; previously only ~6 rows were drawn leaving huge blank space.
	testing.expect(t, drawn_files >= 22, fmt.tprintf("B1: expected >=22 rendered file rows after shrink, got %d (scroll.y=%.1f)", drawn_files, tree.scroll.y))
	testing.expect(t, s7a_has_text(v, "file_034.odin"), "B1: last item must be visible")
	testing.expect(t, s7a_has_text(v, "file_015.odin"), "B1: middle items filling viewport must be visible on the same frame")
}

// B2: `home` and `access`/`reach` persist across refresh & dir change; breadcrumbs show target while loading.
@(test)
test_s7b_b2_breadcrumbs_no_flash_and_access :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	// Realistic plugin order: snap has NO home/access/reach, then replace_tree supplies them.
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/Projects/app","entries":[{"name":"src","path":"/Users/dev/Projects/app/src","kind":"dir"}]}}`)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/Projects/app","home":"/Users/dev","access":"read","reach":["/Users/dev/Projects"],"entries":[{"name":"src","path":"/Users/dev/Projects/app/src","kind":"dir"}]}]}`)
	_ = view_render_frame(v, 1.1)
	testing.expect(t, s7a_has_text(v, "Projects"), "Projects crumb visible")
	testing.expect(t, s7a_has_text(v, "app"), "app crumb visible")
	testing.expect(t, !s7a_has_text(v, "~"), "reach=/Users/dev/Projects hides ~")

	// Refresh sends a new snap WITHOUT home/access/reach -> must keep previous home & reach (no flash to / > Users > dev)!
	ui.shell_refresh_files_pane(&v.shell, &v.store)
	_ = view_render_frame(v, 1.2)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/Projects/app","entries":[{"name":"src","path":"/Users/dev/Projects/app/src","kind":"dir"}]}}`)
	_ = view_render_frame(v, 1.3)
	testing.expect(t, !s7a_has_text(v, "Users"), "B2: refresh snap without home/access must NOT flash /Users/dev")
	testing.expect(t, !s7a_has_text(v, "~"), "B2: refresh snap without access must keep reach boundary")
	testing.expect(t, s7a_has_text(v, "Projects"), "B2: Projects crumb remains visible")

	// Switch to /Users/dev/Projects -> while loading (before snap arrives), breadcrumbs show target directly!
	ui.shell_set_files_browse_path(&v.shell, &v.store, "/Users/dev/Projects")
	_ = view_render_frame(v, 1.4)
	testing.expect(t, s7a_has_text(v, "Projects"), "B2: target dir shown while loading")
	testing.expect(t, !s7a_has_text(v, "Working folder"), "B2: must not flash Working folder")

	// Return to working folder ("") -> while loading, breadcrumbs show files_root_path, never "Working folder"!
	ui.shell_set_files_browse_path(&v.shell, &v.store, "")
	_ = view_render_frame(v, 1.5)
	testing.expect(t, s7a_has_text(v, "app"), "B2: working folder uses known files_root_path while loading")
	testing.expect(t, !s7a_has_text(v, "Working folder"), "B2: must not flash Working folder when returning to root")

	// Updating access to "use" removes reach restriction; access "read" with empty reach clamps to current dir.
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/Projects/app","entries":[]}}`)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/Projects/app","home":"/Users/dev","access":"use","entries":[]}]}`)
	_ = view_render_frame(v, 1.6)
	testing.expect(t, s7a_has_text(v, "~"), "B2: access=use clears reach so ~ appears")

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/Projects/app","access":"read","reach":[],"entries":[]}]}`)
	_ = view_render_frame(v, 1.7)
	testing.expect(t, !s7a_has_text(v, "~"), "B2: access=read with empty reach clamps to current folder")
	testing.expect(t, !s7a_has_text(v, "Projects"), "B2: access=read with empty reach hides parent crumbs")
	testing.expect(t, s7a_has_text(v, "app"), "B2: current folder still shown")
}

// B3: Changing root or opening another file cancels in-flight files.info; Refresh retries failed link.
@(test)
test_s7b_b3_stale_link_cancelled_and_refresh_retries :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"lnk","path":"/repo/lnk","kind":"file","link":true},{"name":"a.odin","path":"/repo/a.odin","kind":"file","size":5}]}}`)
	_ = view_render_frame(v, 1.1)

	// 1. Click symlink -> then navigate to /other before files.info returns.
	mark := len(hs.transport_sends)
	testing.expect(t, ui.shell_request_file_info(&v.shell, &v.store, "/repo/lnk"), "should send files.info")
	flush_shell_effects(v)
	cid1, _ := s7a_find_call_id(hs, "files.info", "/repo/lnk", mark)
	testing.expect(t, len(cid1) > 0, "files.info callId expected")

	ui.shell_set_files_browse_path(&v.shell, &v.store, "/other")
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.2)

	// Late files.info result arrives -> must be ignored, browse path stays "/other".
	res1 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/target_dir","kind":"dir"}}`, cid1)
	view_handle_transport_frame(v, transmute([]u8)res1, true)
	_ = view_render_frame(v, 1.3)
	testing.expect_value(t, v.shell.files_browse_path, "/other")

	// 2. Click symlink -> then open another file before files.info returns.
	ui.shell_set_files_browse_path(&v.shell, &v.store, "")
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.4)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"lnk","path":"/repo/lnk","kind":"file","link":true},{"name":"a.odin","path":"/repo/a.odin","kind":"file","size":5}]}}`)
	_ = view_render_frame(v, 1.5)

	mark2 := len(hs.transport_sends)
	_ = ui.shell_request_file_info(&v.shell, &v.store, "/repo/lnk")
	flush_shell_effects(v)
	cid2, _ := s7a_find_call_id(hs, "files.info", "/repo/lnk", mark2)
	_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/a.odin")
	flush_shell_effects(v)
	res2 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/target_dir","kind":"dir"}}`, cid2)
	view_handle_transport_frame(v, transmute([]u8)res2, true)
	_ = view_render_frame(v, 1.6)
	testing.expect_value(t, v.shell.files_browse_path, "")

	// 3. Failed link -> Refresh retries files.info.
	mark3 := len(hs.transport_sends)
	_ = ui.shell_request_file_info(&v.shell, &v.store, "/repo/lnk")
	flush_shell_effects(v)
	cid3, _ := s7a_find_call_id(hs, "files.info", "/repo/lnk", mark3)
	err3 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"ENOENT: dangling"}`, cid3)
	view_handle_transport_frame(v, transmute([]u8)err3, true)
	_ = view_render_frame(v, 1.7)
	testing.expect(t, v.shell.files_tree.link_failed, "link should be marked failed")

	mark4 := len(hs.transport_sends)
	ui.shell_refresh_files_pane(&v.shell, &v.store)
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.8)
	cid4, _ := s7a_find_call_id(hs, "files.info", "/repo/lnk", mark4)
	testing.expect(t, len(cid4) > 0, "B3: Refresh must re-query failed link via files.info")
	testing.expect(t, !v.shell.files_tree.link_failed, "B3: link_failed cleared when retry begins")
}

// B4: Retrying a previously loaded folder that failed on refresh immediately leaves Failed state.
@(test)
test_s7b_b4_dir_retry_immediate_feedback :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"sub","path":"/repo/sub","kind":"dir"}]}}`)
	_ = view_render_frame(v, 1.1)

	// Expand /repo/sub -> loads a.txt successfully.
	mark := len(hs.transport_sends)
	ui.files_tree_toggle_dir(&v.shell, &v.store, "/repo/sub")
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.2)
	cid1, _ := s7a_find_call_id(hs, "files.list", "/repo/sub", mark)
	res1 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/sub","entries":[{"name":"a.txt","path":"/repo/sub/a.txt","kind":"file","size":3}]}}`, cid1)
	view_handle_transport_frame(v, transmute([]u8)res1, true)
	_ = view_render_frame(v, 1.3)
	testing.expect(t, s7a_has_text(v, "a.txt"), "initial child visible")

	// Refresh root -> triggers files.list for /repo/sub, which fails.
	mark2 := len(hs.transport_sends)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"sub","path":"/repo/sub","kind":"dir"}]}}`)
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.4)
	cid2, _ := s7a_find_call_id(hs, "files.list", "/repo/sub", mark2)
	err2 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"EACCES denied"}`, cid2)
	view_handle_transport_frame(v, transmute([]u8)err2, true)
	_ = view_render_frame(v, 1.5)
	testing.expect(t, s7a_has_text(v, "EACCES denied"), "failed refresh shows error")

	// Retry /repo/sub -> BEFORE result returns, must immediately leave Failed state and show old content `a.txt`!
	ui.files_tree_request_dir(&v.shell, &v.store, "/repo/sub")
	flush_shell_effects(v)
	_ = view_render_frame(v, 1.6)
	testing.expect(t, !s7a_has_text(v, "EACCES denied"), "B4: error must disappear immediately on retry")
	testing.expect(t, s7a_has_text(v, "a.txt"), "B4: previously loaded entries must reappear immediately while retrying")
}

// B5: Refreshing the currently open file with changed content preserves scroll position (clamped to new length).
@(test)
test_s7b_b5_file_refresh_preserves_scroll :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"big.odin","path":"/repo/big.odin","kind":"file","size":4000},{"name":"other.odin","path":"/repo/other.odin","kind":"file","size":100}]}}`)
	_ = view_render_frame(v, 1.1)

	make_content :: proc(prefix: string, lines: int) -> string {
		b := strings.builder_make(0, lines * 24, context.temp_allocator)
		for i := 1; i <= lines; i += 1 {
			fmt.sbprintf(&b, "%s line %d\\n", prefix, i)
		}
		return strings.to_string(b)
	}

	mark := len(hs.transport_sends)
	_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/big.odin")
	flush_shell_effects(v)
	cid1, _ := s7a_find_call_id(hs, "files.read", "/repo/big.odin", mark)
	r1 := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/big.odin","content":"%s"}}}}`, cid1, make_content("v1", 200))
	view_handle_transport_frame(v, transmute([]u8)r1, true)
	_ = view_render_frame(v, 1.2)

	viewer := s7b_find_files_viewer_box(v)
	testing.expect(t, viewer != nil, "files viewer must exist")
	if viewer == nil do return

	viewer.scroll.y = 800.0
	viewer.scroll_target.y = 800.0
	v.dirty = true
	_ = view_render_frame(v, 1.3)
	testing.expect(t, abs(viewer.scroll.y - 800.0) < 2.0, "viewer scrolled to 800")

	// Refresh same file with updated content (200 lines) -> scroll must stay at 800!
	mark2 := len(hs.transport_sends)
	_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/big.odin", preserve_existing = true)
	flush_shell_effects(v)
	cid2, _ := s7a_find_call_id(hs, "files.read", "/repo/big.odin", mark2)
	r2 := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/big.odin","content":"%s"}}}}`, cid2, make_content("v2", 200))
	view_handle_transport_frame(v, transmute([]u8)r2, true)
	_ = view_render_frame(v, 1.4)
	testing.expect(t, abs(viewer.scroll.y - 800.0) < 2.0, fmt.tprintf("B5: refresh of same path must keep scroll (~800), got %.1f", viewer.scroll.y))

	// Refresh same file with shorter content (50 lines -> ~1000dp total, viewport ~730dp -> max ~300dp) -> clamps at end!
	mark3 := len(hs.transport_sends)
	_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/big.odin", preserve_existing = true)
	flush_shell_effects(v)
	cid3, _ := s7a_find_call_id(hs, "files.read", "/repo/big.odin", mark3)
	r3 := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/big.odin","content":"%s"}}}}`, cid3, make_content("v3", 50))
	view_handle_transport_frame(v, transmute([]u8)r3, true)
	_ = view_render_frame(v, 1.5)
	testing.expect(t, viewer.scroll.y > 100.0 && viewer.scroll.y < 500.0, fmt.tprintf("B5: shorter refreshed file must clamp to new end, got %.1f", viewer.scroll.y))
	testing.expect(t, s7a_has_text(v, "v3 line 50"), "B5: end line of shorter file must be rendered on the same frame")

	// Open a DIFFERENT file -> scroll resets to 0.
	mark4 := len(hs.transport_sends)
	_ = ui.shell_request_file_read(&v.shell, &v.store, "/repo/other.odin")
	flush_shell_effects(v)
	cid4, _ := s7a_find_call_id(hs, "files.read", "/repo/other.odin", mark4)
	r4 := fmt.tprintf(`{{"kind":"result","callId":"%s","data":{{"path":"/repo/other.odin","content":"%s"}}}}`, cid4, make_content("other", 200))
	view_handle_transport_frame(v, transmute([]u8)r4, true)
	_ = view_render_frame(v, 1.6)
	testing.expect(t, viewer.scroll.y < 1.0, fmt.tprintf("B5: switching to another file must reset scroll to 0, got %.1f", viewer.scroll.y))
}

// B7: Filenames containing `###` must not collide in UI_Key and clicking each must work; English more_hidden is concise.
@(test)
test_s7b_b7_triple_hash_filename_and_more_hidden :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"a###dup.txt","path":"/repo/a###dup.txt","kind":"file","size":1},{"name":"b###dup.txt","path":"/repo/b###dup.txt","kind":"file","size":2}]}}`)
	_ = view_render_frame(v, 1.1)

	testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))
	r1, ok1 := s7a_find_box_by_text(v, "a###dup.txt")
	r2, ok2 := s7a_find_box_by_text(v, "b###dup.txt")
	testing.expect(t, ok1 && ok2, "B7: both ### files must render")
	testing.expect(t, r2.y0 > r1.y0 + 10.0, fmt.tprintf("B7: ### files must be distinct rows (r1.y0=%.1f, r2.y0=%.1f)", r1.y0, r2.y0))

	mark := len(hs.transport_sends)
	s7a_click(v, (r2.x0 + r2.x1) * 0.5, (r2.y0 + r2.y1) * 0.5, 1.2)
	_ = view_render_frame(v, 1.3)
	cid, _ := s7a_find_call_id(hs, "files.read", "/repo/b###dup.txt", mark)
	testing.expect(t, len(cid) > 0, "B7: clicking second ### file must request files.read for b###dup.txt")

	// Short English copy for files.more_hidden.*
	more_str := ui.shell_tr_count(&v.shell, .Files_More_Hidden_One, .Files_More_Hidden_Other, 2537)
	testing.expect_value(t, more_str, "2537 more not shown")
}

// B9: Unified diff parser matches upstream `patch.ts` `parsePatch` on every case in `patch.cases.json`.
@(test)
test_s7b_b9_patch_parser_upstream_parity :: proc(t: ^testing.T) {
	val, err := json.parse_string(PATCH_CASES_FIXTURE)
	testing.expect_value(t, err, json.Error.None)
	if err != .None do return
	defer json.destroy_value(val)

	root := val.(json.Object)
	cases := root["cases"].(json.Array)
	testing.expect(t, len(cases) >= 18, "patch.cases.json must have comprehensive cases")

	for cval in cases {
		co := cval.(json.Object)
		cname := string(co["name"].(json.String))
		raw_patch := string(co["patch"].(json.String))
		exp_notes := co["notes"].(json.Array)
		exp_rows := co["rows"].(json.Array)

		parsed := proto.parse_patch(raw_patch)
		defer proto.parsed_patch_destroy(&parsed)

		testing.expect(t, len(parsed.notes) == len(exp_notes), fmt.tprintf("case %s: notes len got %d want %d", cname, len(parsed.notes), len(exp_notes)))
		if len(parsed.notes) == len(exp_notes) {
			for nval, ni in exp_notes {
				no := nval.(json.Object)
				ek := string(no["kind"].(json.String))
				gn := parsed.notes[ni]
				switch ek {
				case "binary":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.Binary)
				case "renamed":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.Renamed)
					testing.expect_value(t, proto.patch_note_from(&parsed, gn), string(no["from"].(json.String)))
				case "copied":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.Copied)
					testing.expect_value(t, proto.patch_note_from(&parsed, gn), string(no["from"].(json.String)))
				case "mode":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.Mode)
					testing.expect_value(t, proto.patch_note_from(&parsed, gn), string(no["from"].(json.String)))
					testing.expect_value(t, proto.patch_note_to(&parsed, gn), string(no["to"].(json.String)))
				case "new":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.New_File)
					testing.expect_value(t, proto.patch_note_mode(&parsed, gn), string(no["mode"].(json.String)))
				case "deleted":
					testing.expect_value(t, gn.kind, proto.Patch_Note_Kind.Deleted_File)
					testing.expect_value(t, proto.patch_note_mode(&parsed, gn), string(no["mode"].(json.String)))
				}
			}
		}

		testing.expect(t, len(parsed.rows) == len(exp_rows), fmt.tprintf("case %s: rows len got %d want %d", cname, len(parsed.rows), len(exp_rows)))
		if len(parsed.rows) == len(exp_rows) {
			for rval, ri in exp_rows {
				ro := rval.(json.Object)
				rk := string(ro["kind"].(json.String))
				gr := parsed.rows[ri]
				if rk == "hunk" {
					testing.expect_value(t, gr.kind, proto.Diff_Row_Kind.Hunk)
					testing.expect_value(t, gr.old_line, int(ro["oldStart"].(json.Float)))
					testing.expect_value(t, gr.new_line, int(ro["newStart"].(json.Float)))
					testing.expect_value(t, proto.patch_row_text(&parsed, gr), string(ro["section"].(json.String)))
				} else {
					testing.expect_value(t, gr.kind, proto.Diff_Row_Kind.Line)
					ec := string(ro["change"].(json.String))
					want_c: proto.Diff_Change = .Same
					if ec == "add" do want_c = .Add
					else if ec == "remove" do want_c = .Remove
					testing.expect_value(t, gr.change, want_c)
					if ov, has_o := ro["old"]; has_o {
						testing.expect(t, gr.has_old, fmt.tprintf("case %s row %d: expected old line", cname, ri))
						testing.expect_value(t, gr.old_line, int(ov.(json.Float)))
					} else {
						testing.expect(t, !gr.has_old, fmt.tprintf("case %s row %d: expected no old line", cname, ri))
					}
					if nv, has_n := ro["new"]; has_n {
						testing.expect(t, gr.has_new, fmt.tprintf("case %s row %d: expected new line", cname, ri))
						testing.expect_value(t, gr.new_line, int(nv.(json.Float)))
					} else {
						testing.expect(t, !gr.has_new, fmt.tprintf("case %s row %d: expected no new line", cname, ri))
					}
					testing.expect_value(t, proto.patch_row_text(&parsed, gr), string(ro["text"].(json.String)))
					testing.expect_value(t, gr.no_newline, bool(ro["noNewline"].(json.Boolean)))
				}
			}
		}
	}
}

// ============================================================================
// S7-B Changes Pane Helpers (B8–B15)
// ============================================================================

@(private)
s7b_setup_changes_view :: proc(platform: proto.Platform_Kind, lang: ui.Language_Pref, w: f32 = 1280, h: f32 = 800) -> (^Engine, ^View, ^Mock_Host_State) {
	hs := new(Mock_Host_State)
	eng := engine_create(make_mock_callbacks(hs))
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = w, height = h, scale = 1.0}
	v := view_create(eng, desc)
	view_set_language_pref(v, lang)
	view_set_active(v, true)

	plat_str := platform == .MacOS ? "macos" : "windows"
	host_msg := fmt.tprintf(`{{"type":"host","platform":"%s","dark":true,"backdrop":"mica"}}`, plat_str)
	view_handle_page_message(v, host_msg)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Session 1","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Session 2","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)

	v.shell.panes.split_count = 1
	v.shell.panes.active_group = 0
	clear(&v.shell.panes.groups[0].tabs)
	append(&v.shell.panes.groups[0].tabs, ui.Pane_Kind.Changes)
	v.shell.panes.groups[0].active_tab = .Changes

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.0)
	return eng, v, hs
}

@(private)
s7b_find_diff_scroll :: proc(v: ^View) -> ^ui.UI_Box {
	if v.shell.changes.last_diff_scroll_key.u64 == 0 do return nil
	sb, ok := v.shell.ui.box_cache[v.shell.changes.last_diff_scroll_key]
	return ok ? sb : nil
}

@(private)
s7b_collect_patch_calls :: proc(hs: ^Mock_Host_State, from_idx: int, allocator := context.temp_allocator) -> (cids: [dynamic]string, paths: [dynamic]string) {
	cids = make([dynamic]string, 0, 8, allocator)
	paths = make([dynamic]string, 0, 8, allocator)
	for i := from_idx; i < len(hs.transport_sends); i += 1 {
		raw := hs.transport_sends[i]
		if !strings.contains(raw, `"method":"git.patch"`) do continue
		pval, perr := json.parse_string(raw)
		if perr != .None do continue
		defer json.destroy_value(pval)
		obj, ok := pval.(json.Object)
		if !ok do continue
		cid, _ := obj["callId"].(json.String)
		params, _ := obj["params"].(json.Object)
		path, _ := params["path"].(json.String)
		if len(cid) > 0 && len(path) > 0 {
			append(&cids, strings.clone(string(cid), allocator))
			append(&paths, strings.clone(string(path), allocator))
		}
	}
	return cids, paths
}

@(private)
s7b_send_patch_result :: proc(v: ^View, call_id, patch_text: string, cut: bool = false) {
	b := strings.builder_make(0, len(patch_text) + 96, context.temp_allocator)
	fmt.sbprintf(&b, `{{"kind":"result","callId":"%s","data":{{"text":`, call_id)
	proto.write_json_string(&b, patch_text)
	fmt.sbprintf(&b, `,"cut":%s}}}}`, cut ? "true" : "false")
	raw := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)raw, true)
}

@(private)
s7b_send_patch_error :: proc(v: ^View, call_id, msg: string) {
	b := strings.builder_make(0, len(msg) + 96, context.temp_allocator)
	fmt.sbprintf(&b, `{{"kind":"error","callId":"%s","code":"internal","message":`, call_id)
	proto.write_json_string(&b, msg)
	strings.write_string(&b, `}`)
	raw := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)raw, true)
}

@(private)
s7b_make_simple_patch :: proc(path: string, lines: int, prefix: string = "code", allocator := context.temp_allocator) -> string {
	b := strings.builder_make(0, lines * 24 + 128, allocator)
	fmt.sbprintf(&b, "diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1,1 +1,%d @@\n", path, path, path, path, lines)
	for i := 0; i < lines; i += 1 {
		fmt.sbprintf(&b, "+%s_%d\n", prefix, i)
	}
	return strings.to_string(b)
}

// ============================================================================
// B8: Data Plane — auto scope, actual scope/commit highlight, stale commit clear,
//     monotonic git_read_seq, and shared real Pi live fixtures
// ============================================================================

@(test)
test_s7b_b8_data_plane_auto_scope_stale_commit_and_live_fixtures :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En)
		defer s7a_teardown(eng, v, hs)

		// Default requested scope is .Auto
		testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Auto)

		// Parse real live git.status fixture (from live.test.ts) & git.patch fixture
		{
			st: proto.Stream_Store
			proto.store_init(&st)
			defer proto.store_destroy(&st)
			proto.store_begin_topic_sub(&st, .Git_Status, "s4")
			ev := proto.parse_stream_frame(&st, GIT_STATUS_LIVE_FIX, true)
			testing.expect_value(t, ev.kind, proto.Stream_Event_Kind.Git_Updated)
			testing.expect_value(t, st.git_status_state, proto.Git_Read_State.Normal)
			testing.expect(t, st.git_has_range, "live git.status fixture must carry range")
			testing.expect(t, len(st.git_machine) > 0 && len(st.git_root) > 0, "live git.status must carry machine & root")
			testing.expect(t, len(st.git_commits) > 0, "live git.status must carry commits")
			testing.expect_value(t, st.git_read_seq, u64(1))

			// Parse real live git.patch fixture (rename + edit)
			gp_frame := proto.build_call_git_patch(&st, "ses_1", st.git_machine, st.git_root, st.git_range_from, st.git_range_to, "renamed_file.txt", "rename_me.txt")
			delete(gp_frame)
			evp := proto.parse_stream_frame(&st, GIT_PATCH_LIVE_FIX, true)
			testing.expect_value(t, evp.kind, proto.Stream_Event_Kind.Call_Result)
			testing.expect_value(t, evp.call_kind, proto.Pending_Call_Kind.Git_Patch)
			testing.expect(t, strings.contains(evp.call_patch_text, "rename from rename_me.txt"), "live git.patch fixture must contain rename header")
			pp := proto.parse_patch(evp.call_patch_text, clone_raw = true)
			defer proto.parsed_patch_destroy(&pp)
			has_ren := false
			for note in pp.notes {
				if note.kind == .Renamed do has_ren = true
			}
			testing.expect(t, has_ren, "parsed live git.patch must have Renamed note")
			testing.expect(t, len(pp.rows) > 0, "parsed live git.patch must have diff rows")
		}

		// Server responds to `auto` with actual scope = "branch" -> UI highlights Branch even though requested was Auto!
		s7a_send_sub_snap(v, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base1","to":"head1"},"branch":"feat/b8","baseBranch":"main","commits":[{"id":"c_aaa","short":"aaaa111","title":"First commit","author":"Alice","at":1766563200000},{"id":"c_bbb","short":"bbbb222","title":"Second commit","author":"Bob","at":1766563100000}],"changedFiles":[{"path":"src/a.odin","status":"M","additions":2,"deletions":1}]}}`)
		_ = view_render_frame(v, 1.1)
		testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Auto)
		testing.expect_value(t, ui.changes_actual_scope(&v.shell, &v.store), proto.Git_Scope.Branch)
		testing.expect(t, s7a_has_text(v, "All changes"), "Branch actual scope must show left navigator")
		testing.expect(t, s7a_has_text(v, "First commit"), "Branch commits must be rendered")
		testing.expect_value(t, v.store.git_read_seq, u64(1))

		// Pick commit c_aaa -> requests commit=c_aaa
		ui.shell_set_git_commit(&v.shell, &v.store, "c_aaa")
		flush_shell_effects(v)
		testing.expect_value(t, v.shell.git_commit, "c_aaa")
		testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Branch)

		// Server responds WITHOUT commit (commit vanished after rebase) with rev=1 again!
		// Must clear sh.git_commit back to "" AND git_read_seq must STILL monotonically increase (1 -> 2)!
		s7a_send_sub_snap(v, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base1","to":"head2"},"branch":"feat/b8","baseBranch":"main","commits":[{"id":"c_bbb","short":"bbbb222","title":"Second commit","author":"Bob","at":1766563100000}],"changedFiles":[{"path":"src/a.odin","status":"M","additions":2,"deletions":1}]}}`)
		_ = view_render_frame(v, 1.2)
		testing.expect_value(t, v.shell.git_commit, "")
		testing.expect_value(t, v.store.git_read_seq, u64(2))

		// Subsequent replace_git must increment git_read_seq (2 -> 3) and must NOT jump back to c_aaa!
		s7a_send_sub_snap(v, .Git_Status, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_git","session":"ses_1","rev":2,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base1","to":"head2"},"branch":"feat/b8","baseBranch":"main","commits":[{"id":"c_bbb","short":"bbbb222","title":"Second commit","author":"Bob","at":1766563100000}],"changedFiles":[{"path":"src/a.odin","status":"M","additions":2,"deletions":1}]}]}`)
		_ = view_render_frame(v, 1.3)
		testing.expect_value(t, v.shell.git_commit, "")
		testing.expect_value(t, v.store.git_read_seq, u64(3))

		// Switch session: ses_2 defaults to .Auto; returning to ses_1 remembers explicit .Branch
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
		testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Auto)
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
		testing.expect_value(t, v.shell.git_scope, proto.Git_Scope.Branch)
	}
}

// ============================================================================
// B10: On-Demand git.patch Scheduler — 150ms dwell via wakeup (0 idle frames,
//      0 frames if nothing sendable), max 4 concurrent, priority queue, cancel
//      on scroll away, reread preserves old diff & unchanged raw keeps scroll,
//      6-field identity validation, disconnect/reconnect, single-file failure+Retry
// ============================================================================

@(test)
test_s7b_b10_patch_scheduler_dwell_concurrency_priority_disconnect_retry :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 600)
		defer s7a_teardown(eng, v, hs)

		// Build 12 changed files in Uncommitted scope
		sb := strings.builder_make(0, 1024, context.temp_allocator)
		strings.write_string(&sb, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/b10","baseBranch":"main","changedFiles":[`)
		for i := 0; i < 12; i += 1 {
			if i > 0 do strings.write_byte(&sb, ',')
			fmt.sbprintf(&sb, `{{"path":"f%02d.odin","status":"M","additions":3,"deletions":0}}`, i)
		}
		strings.write_string(&sb, `]}}`)
		s7a_send_sub_snap(v, .Git_Status, strings.to_string(sb))

		send_start := len(hs.transport_sends)
		page_start := len(hs.page_sends)
		_ = view_render_frame(v, 10.0)

		// Immediately at t=10.0: 0 git.patch calls sent (waiting 150ms dwell), wakeup message armed!
		cids0, _ := s7b_collect_patch_calls(hs, send_start)
		testing.expect_value(t, len(cids0), 0)
		saw_wakeup := false
		for i := page_start; i < len(hs.page_sends); i += 1 {
			if strings.contains(hs.page_sends[i], `"type":"wakeup"`) {
				saw_wakeup = true
			}
		}
		testing.expect(t, saw_wakeup, "B10: 150ms dwell must arm host wakeup timer")

		// While waiting before 150ms (t=10.05, 10.10): ZERO frames requested/rendered!
		fr_before := v.frames_rendered
		testing.expect(t, !view_render_frame(v, 10.05), "B10: no frame while waiting for 150ms dwell")
		testing.expect(t, !view_render_frame(v, 10.10), "B10: no frame while waiting for 150ms dwell")
		testing.expect_value(t, v.frames_rendered, fr_before)
		cids_wait, _ := s7b_collect_patch_calls(hs, send_start)
		testing.expect_value(t, len(cids_wait), 0)

		// At t=10.16 (wakeup fires): dispatches at most 4 concurrent requests, with ZERO visual frames!
		fr_before = v.frames_rendered
		_ = view_render_frame(v, 10.16)
		testing.expect_value(t, v.frames_rendered, fr_before)
		cids1, paths1 := s7b_collect_patch_calls(hs, send_start)
		testing.expect_value(t, len(cids1), 4)
		// Priority: f00..f03 are closest to viewport center at top
		testing.expect_value(t, paths1[0], "f00.odin")

		// Another wakeup tick while all 4 slots full and nothing else sendable -> 0 frames, 0 new calls!
		fr_before = v.frames_rendered
		send_mid := len(hs.transport_sends)
		_ = view_render_frame(v, 10.35)
		testing.expect_value(t, v.frames_rendered, fr_before)
		cids_mid, _ := s7b_collect_patch_calls(hs, send_mid)
		testing.expect_value(t, len(cids_mid), 0)

		// Complete f00 with valid patch, fail f01 with error -> next queued file immediately dispatches!
		send_after_f00 := len(hs.transport_sends)
		s7b_send_patch_result(v, cids1[0], s7b_make_simple_patch("f00.odin", 3, "alpha"))
		s7b_send_patch_error(v, cids1[1], "git show failed")
		_ = view_render_frame(v, 10.40)
		testing.expect(t, s7a_has_text(v, "alpha_0"), "f00 diff must render")
		testing.expect(t, s7a_has_text(v, "git show failed"), "f01 failure must render inline without affecting f00")
		testing.expect(t, s7a_has_text(v, "Retry"), "f01 failure must show Retry button")
		cids_next, _ := s7b_collect_patch_calls(hs, send_after_f00)
		testing.expect(t, len(cids_next) >= 2, "Finishing 2 in-flight requests must promote queued sections")

		// Retry f01 -> leaves Failed immediately and sends new git.patch for f01
		send_retry := len(hs.transport_sends)
		ui.changes_retry_patch(&v.shell, &v.store, "f01.odin")
		flush_shell_effects(v)
		testing.expect(t, v.shell.changes.patches["f01.odin"].status != .Failed, "Retry must leave Failed state immediately")

		// Late stale response for old cids1[0] must be discarded (f00 stays alpha_0)
		s7b_send_patch_result(v, cids1[0], s7b_make_simple_patch("f00.odin", 3, "STALE_DATA"))
		_ = view_render_frame(v, 10.50)
		testing.expect(t, s7a_has_text(v, "alpha_0") && !s7a_has_text(v, "STALE_DATA"), "Stale callId must be discarded")

		// Wrong-session / wrong-range patch result (even with matching latest_call_id) must be discarded!
		if pe_f02, has_f02 := v.shell.changes.patches["f02.odin"]; has_f02 && len(pe_f02.latest_call_id) > 0 {
			ui.changes_handle_patch_result(&v.shell, &v.store, pe_f02.latest_call_id, "ses_wrong", "f02.odin", s7b_make_simple_patch("f02.odin", 2, "WRONG_SES"), false)
			testing.expect(t, !v.shell.changes.patches["f02.odin"].has_loaded, "Wrong session patch result must be discarded")
		}

		// Same-range reread (replace_git): keeps old f00 diff on screen; unchanged raw preserves content_rev!
		prev_rev := v.shell.changes.patches["f00.odin"].content_rev
		send_reread := len(hs.transport_sends)
		rep := strings.builder_make(0, 1024, context.temp_allocator)
		strings.write_string(&rep, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_git","session":"ses_1","rev":2,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/b10","baseBranch":"main","changedFiles":[`)
		for i := 0; i < 12; i += 1 {
			if i > 0 do strings.write_byte(&rep, ',')
			fmt.sbprintf(&rep, `{{"path":"f%02d.odin","status":"M","additions":3,"deletions":0}}`, i)
		}
		strings.write_string(&rep, `]}]}`)
		s7a_send_sub_snap(v, .Git_Status, strings.to_string(rep))
		_ = view_render_frame(v, 10.60)
		testing.expect(t, s7a_has_text(v, "alpha_0"), "Reread must keep existing diff on screen")
		// Find f00 reread call and reply with IDENTICAL raw text -> content_rev unchanged!
		cids_rr, paths_rr := s7b_collect_patch_calls(hs, send_reread)
		for p, idx in paths_rr {
			if p == "f00.odin" {
				s7b_send_patch_result(v, cids_rr[idx], s7b_make_simple_patch("f00.odin", 3, "alpha"))
				break
			}
		}
		testing.expect_value(t, v.shell.changes.patches["f00.odin"].content_rev, prev_rev)
		_ = send_retry

		// Disconnect while requests in flight -> clears Loading so nothing stays stuck, then reconnect re-reads!
		view_handle_transport_closed(v, 1006)
		for _, pe in v.shell.changes.patches {
			testing.expect(t, pe.status != .Loading && len(pe.latest_call_id) == 0, "Disconnect must clear in-flight patch requests")
		}
		view_handle_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
		view_handle_transport_frame(v, transmute([]u8)hello, true)
		s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
		sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Session 1","run":"idle","updatedAt":1766563200000}]}}`, s_sub)
		view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
		send_reconn := len(hs.transport_sends)
		s7a_send_sub_snap(v, .Git_Status, strings.to_string(sb))
		_ = view_render_frame(v, 11.0)
		_ = view_render_frame(v, 11.2)
		cids_rc, _ := s7b_collect_patch_calls(hs, send_reconn)
		testing.expect(t, len(cids_rc) > 0, "Reconnect must automatically re-read nearby patches")
	}
}

// B10 rapid scroll: scrolling quickly past a section without dwelling 150ms must send 0 requests for it.
@(test)
test_s7b_b10_rapid_scroll_past_sends_zero_requests :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1200, 400)
	defer s7a_teardown(eng, v, hs)

	// 40 files in Uncommitted scope; collapse first 30 so only the ones we scroll past could dwell
	sb := strings.builder_make(0, 2048, context.temp_allocator)
	strings.write_string(&sb, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"main","changedFiles":[`)
	for i := 0; i < 40; i += 1 {
		if i > 0 do strings.write_byte(&sb, ',')
		fmt.sbprintf(&sb, `{{"path":"p%02d.odin","status":"M","additions":2500,"deletions":0}}`, i) // >2000 -> collapsed by default
	}
	strings.write_string(&sb, `]}}`)
	s7a_send_sub_snap(v, .Git_Status, strings.to_string(sb))
	// Explicitly open ONLY p20.odin (far below initial viewport)
	ui.changes_set_opened(&v.shell, "p20.odin", true)
	send_start := len(hs.transport_sends)
	_ = view_render_frame(v, 5.0)

	diff_sb := s7b_find_diff_scroll(v)
	testing.expect(t, diff_sb != nil)
	if diff_sb == nil do return

	// Jump scroll directly over p20 at t=5.02, then immediately jump far away at t=5.06 (< 150ms!)
	diff_sb.scroll.y = 1400.0
	diff_sb.scroll_target.y = 1400.0
	v.dirty = true
	_ = view_render_frame(v, 5.02)

	diff_sb.scroll.y = 0.0
	diff_sb.scroll_target.y = 0.0
	v.dirty = true
	_ = view_render_frame(v, 5.06)

	// Wait past 150ms (t=5.30): p20 left near before 150ms -> ZERO requests sent!
	_ = view_render_frame(v, 5.30)
	cids, _ := s7b_collect_patch_calls(hs, send_start)
	testing.expect_value(t, len(cids), 0)
}

// ============================================================================
// B11 + B12: Per-file sections (no Modified pill, binary/rename/mode-only/large/cut),
//            Viewed persistence across scope & clear on session, sticky header click
//            & single a11y node, scroll stability when above-viewport height grows,
//            jump-to-file top hold + interruption on wheel/scrollbar/keyboard
// ============================================================================

@(test)
test_s7b_b11_b12_sections_sticky_viewed_scroll_anchor_and_jump_hold :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1200, 500)
		defer s7a_teardown(eng, v, hs)

		s7a_send_sub_snap(v, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/b11","baseBranch":"main","changedFiles":[{"path":"top.odin","status":"M","additions":20,"deletions":0},{"path":"mid.odin","status":"R","previous":"old_mid.odin","additions":25,"deletions":0},{"path":"huge_lines.odin","status":"A","additions":2500,"deletions":0},{"path":"large_bytes.odin","status":"M","additions":5,"deletions":0},{"path":"pic.png","status":"M","additions":0,"deletions":0,"binary":true},{"path":"chmod.sh","status":"M","additions":0,"deletions":0}]}}`)

		// >2000 lines file defaults to collapsed
		testing.expect(t, !ui.changes_section_is_open(&v.shell.changes, v.store.git_changed_files[2], false), "B11: >2000 changed lines must default to collapsed")

		send0 := len(hs.transport_sends)
		_ = view_render_frame(v, 2.0)
		_ = view_render_frame(v, 2.2) // dwell triggers git.patch for open near sections

		cids, paths := s7b_collect_patch_calls(hs, send0)
		// Build >256KB patch for large_bytes.odin
		big_raw := strings.repeat("a", 270 * 1024, context.temp_allocator)
		big_patch := fmt.tprintf("diff --git a/large_bytes.odin b/large_bytes.odin\n--- a/large_bytes.odin\n+++ b/large_bytes.odin\n@@ -1,1 +1,1 @@\n+%s\n", big_raw)
		for p, i in paths {
			switch p {
			case "mid.odin":
				s7b_send_patch_result(v, cids[i], s7b_make_simple_patch("mid.odin", 25, "midline"))
			case "large_bytes.odin":
				s7b_send_patch_result(v, cids[i], big_patch)
			case "chmod.sh":
				s7b_send_patch_result(v, cids[i], "diff --git a/chmod.sh b/chmod.sh\nold mode 100644\nnew mode 100755\n")
			}
		}
		_ = view_render_frame(v, 2.3)

		// Verify B11 notes: Renamed from, NO Modified pill; scroll down to check Large diff gate, Binary, and No text changed
		testing.expect(t, !s7a_has_text(v, "Modified"), "B11: Modified must not show status pill")
		testing.expect(t, s7a_has_text(v, "Renamed from old_mid.odin"), "B11: Rename note must appear")

		if diff_sb_check := s7b_find_diff_scroll(v); diff_sb_check != nil {
			diff_sb_check.scroll.y = 700.0
			diff_sb_check.scroll_target.y = 700.0
			v.dirty = true
			_ = view_render_frame(v, 2.32)
			testing.expect(t, s7a_has_text(v, "Show diff"), "B11: >256KB diff must show Show diff gate")
			testing.expect(t, s7a_has_text(v, "Binary file"), "B11: Binary file note must appear")
			testing.expect(t, s7a_has_text(v, "No text changed"), "B11: Mode-only file must show No text changed")
			diff_sb_check.scroll.y = 0
			diff_sb_check.scroll_target.y = 0
			v.dirty = true
			_ = view_render_frame(v, 2.34)
		}

		// B12: Click "mid.odin" in summary list -> jumps to mid.odin and activates jump hold!
		ui.changes_jump_to_file(&v.shell, &v.store, "mid.odin")
		flush_shell_effects(v)
		testing.expect(t, v.shell.changes.jump_active && v.shell.changes.jump_target_path == "mid.odin", "B12: clicking file must activate top jump hold")
		_ = view_render_frame(v, 2.4)
		diff_sb := s7b_find_diff_scroll(v)
		testing.expect(t, diff_sb != nil)
		if diff_sb == nil do return
		scroll_before_top_load := diff_sb.scroll.y

		// Now top.odin (ABOVE mid.odin) finishes loading 40 lines -> mid.odin MUST stay pinned at top (scroll.y increases by ~800dp)!
		for p, i in paths {
			if p == "top.odin" {
				s7b_send_patch_result(v, cids[i], s7b_make_simple_patch("top.odin", 40, "topline"))
				break
			}
		}
		_ = view_render_frame(v, 2.5)
		testing.expectf(t, diff_sb.scroll.y > scroll_before_top_load + 600.0,
			"B12: jump hold must keep mid.odin at top when top.odin above loads (before=%.1f, after=%.1f)", scroll_before_top_load, diff_sb.scroll.y)

		// B12: Wheel over diff viewport immediately ends jump hold!
		_ = view_handle_pointer(v, Pointer_Event{
			struct_size   = size_of(Pointer_Event),
			phase         = 4,
			x             = (diff_sb.rect.x0 + diff_sb.rect.x1) * 0.5,
			y             = (diff_sb.rect.y0 + diff_sb.rect.y1) * 0.5,
			dy            = -30.0,
			timestamp_sec = 2.55,
		})
		testing.expect(t, !v.shell.changes.jump_active, "B12: wheel scroll must immediately end jump hold")

		// B12: Re-arm jump hold, then scrollbar thumb drag must immediately end jump hold!
		ui.changes_jump_to_file(&v.shell, &v.store, "mid.odin")
		flush_shell_effects(v)
		_ = view_render_frame(v, 2.56)
		testing.expect(t, v.shell.changes.jump_active)
		v.shell.ui.scrollbar_drag_key = diff_sb.key
		_ = view_handle_pointer(v, Pointer_Event{
			struct_size   = size_of(Pointer_Event),
			phase         = 0,
			x             = diff_sb.rect.x1 - 4.0,
			y             = diff_sb.rect.y0 + 120.0,
			timestamp_sec = 2.57,
		})
		v.shell.ui.scrollbar_drag_key = {}
		testing.expect(t, !v.shell.changes.jump_active, "B12: scrollbar drag must immediately end jump hold")

		// B12: Re-arm jump hold, then keyboard PageDown must immediately end jump hold!
		ui.changes_jump_to_file(&v.shell, &v.store, "mid.odin")
		flush_shell_effects(v)
		_ = view_render_frame(v, 2.58)
		testing.expect(t, v.shell.changes.jump_active)
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(plat, .Page_Down)})
		testing.expect(t, !v.shell.changes.jump_active, "B12: keyboard scroll must immediately end jump hold")

		// B11: Scroll into middle of mid.odin -> sticky header appears with SINGLE a11y Viewed/Collapse button, and clicking sticky Viewed collapses mid.odin!
		diff_sb.scroll.y = scroll_before_top_load + 900.0
		diff_sb.scroll_target.y = diff_sb.scroll.y
		v.dirty = true
		_ = view_render_frame(v, 2.60)

		// Count sticky Viewed buttons at the top of diff_scroll — must be strictly ONE!
		viewed_btns := 0
		sticky_viewed_rect := ui.Rect{}
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.role == .Button && strings.contains(b.aria.label, "Viewed") && strings.contains(b.aria.label, "mid.odin") && b.rect.y0 <= diff_sb.rect.y0 + 36.0 {
				viewed_btns += 1
				sticky_viewed_rect = b.rect
			}
		}
		testing.expect_value(t, viewed_btns, 1)
		// Also verify a11y tree has no duplicate Viewed button at the top sticky header
		sticky_a11y_viewed := 0
		for n in v.a11y_tree.nodes {
			if n.role == .Button && strings.contains(n.name, "Viewed") && strings.contains(n.name, "mid.odin") && n.y <= diff_sb.rect.y0 + 36.0 {
				sticky_a11y_viewed += 1
			}
		}
		testing.expect_value(t, sticky_a11y_viewed, 1)

		// Click sticky Viewed button -> marks mid.odin Viewed and collapses it!
		cx := (sticky_viewed_rect.x0 + sticky_viewed_rect.x1) * 0.5
		cy := (sticky_viewed_rect.y0 + sticky_viewed_rect.y1) * 0.5
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = cx, y = cy, click_count = 1, timestamp_sec = 2.65})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = cx, y = cy, click_count = 1, timestamp_sec = 2.66})
		_ = view_render_frame(v, 2.70)
		testing.expect(t, ui.changes_section_is_viewed(&v.shell.changes, "mid.odin"), "B11: clicking sticky Viewed must mark mid.odin as Viewed")
		testing.expect(t, !ui.changes_section_is_open(&v.shell.changes, v.store.git_changed_files[1], false), "B11: Viewed section must collapse")

		// B12: Clicking a Viewed file in summary list must NOT un-view it ("已查看的保持原样")!
		ui.changes_jump_to_file(&v.shell, &v.store, "mid.odin")
		flush_shell_effects(v)
		testing.expect(t, ui.changes_section_is_viewed(&v.shell.changes, "mid.odin"), "B12: jumping to Viewed file must keep Viewed state")

		// B11: Scroll stability when section ABOVE viewport collapses (no jump hold active)
		ui.changes_clear_jump(&v.shell.changes)
		// Un-view mid.odin so content below top.odin is tall enough to scroll cleanly without hitting bottom clamp.
		ui.changes_set_viewed(&v.shell, "mid.odin", false)
		flush_shell_effects(v)
		_ = view_render_frame(v, 2.72)
		diff_sb.scroll.y = 1050.0
		diff_sb.scroll_target.y = 1050.0
		v.dirty = true
		_ = view_render_frame(v, 2.75)
		sy_before := diff_sb.scroll.y
		ui.changes_set_opened(&v.shell, "top.odin", false)
		flush_shell_effects(v)
		_ = view_render_frame(v, 2.80)
		testing.expectf(t, diff_sb.scroll.y < sy_before - 700.0 && diff_sb.scroll.y > sy_before - 900.0,
			"B11: collapsing 40-line section (822dp) above viewport must shift scroll_y by ~822dp (before=%.1f, after=%.1f)", sy_before, diff_sb.scroll.y)

		// B11: Re-mark mid.odin Viewed -> persists across scope switch, clears on session switch!
		ui.changes_set_viewed(&v.shell, "mid.odin", true)
		ui.shell_set_git_scope(&v.shell, &v.store, .Branch)
		testing.expect(t, ui.changes_section_is_viewed(&v.shell.changes, "mid.odin"), "B11: Viewed must persist across scope switch")
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
		testing.expect(t, !ui.changes_section_is_viewed(&v.shell.changes, "mid.odin"), "B11: Viewed must clear on session switch")
	}
}

// ============================================================================
// B13 + B14: Branch 212dp navigator (5 folded commits + Show all N commits +
//            commitsCut + folded file tree + new folder non-clickable), 100 vs
//            101 files boundary, detached HEAD, no base branch, total files
//            including folders, single-file selection clamp + Select All +
//            unchanged reread preserves selection + changed clears selection
// ============================================================================

@(test)
test_s7b_b13_b14_branch_nav_100_101_boundary_header_and_selection :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		eng, v, hs := s7b_setup_changes_view(plat, .En, 1280, 800)
		defer s7a_teardown(eng, v, hs)

		// 1. Branch scope with 7 commits + commitsCut + detached HEAD + no base branch + folded tree + new folder
		s7a_send_sub_snap(v, .Git_Status, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base","to":"head"},"branch":"","baseBranch":"","commitsCut":true,"commits":[{"id":"c1","short":"1111111","title":"Commit 1","author":"Ann","at":1766563200000},{"id":"c2","short":"2222222","title":"Commit 2","author":"Ben","at":1766563100000},{"id":"c3","short":"3333333","title":"Commit 3","author":"Cam","at":1766563000000},{"id":"c4","short":"4444444","title":"Commit 4","author":"Dan","at":1766562900000},{"id":"c5","short":"5555555","title":"Commit 5","author":"Eve","at":1766562800000},{"id":"c6","short":"6666666","title":"Commit 6","author":"Fay","at":1766562700000},{"id":"c7","short":"7777777","title":"Commit 7","author":"Gus","at":1766562600000}],"folders":[{"path":"vendor/big","files":120}],"changedFiles":[{"path":"a/b/c/deep.odin","status":"M","additions":3,"deletions":1},{"path":"z_root.odin","status":"A","additions":2,"deletions":0}]}}`)
		_ = view_render_frame(v, 3.0)

		// B14: Detached HEAD, No base branch note, total file count = 2 + 120 = 122 files, no Shift hint, no Unified/Split
		testing.expect(t, s7a_has_text(v, "Detached"), "B14: empty branch must show Detached")
		testing.expect(t, s7a_has_text(v, "No base branch found"), "B14: missing base branch must show notice")
		testing.expect(t, s7a_has_text(v, "122 files changed"), "B14: file count must include folders[]")
		testing.expect(t, !s7a_has_text(v, "Shift"), "B13: Shift span hint must NOT appear")
		testing.expect(t, s7a_has_text(v, "Unified") && s7a_has_text(v, "Split"), "S7-C C11: Unified/Split toggle must appear")

		// B13: Only newest 5 commits shown initially + "Show all 7 commits"
		testing.expect(t, s7a_has_text(v, "Commit 1") && s7a_has_text(v, "Commit 5"), "B13: newest 5 commits visible")
		testing.expect(t, !s7a_has_text(v, "Commit 6"), "B13: 6th commit hidden until unfolded")
		testing.expect(t, s7a_has_text(v, "Show all 7 commits"), "B13: Show all N commits button visible")

		// Unfold commits -> Commit 6, Commit 7, and commitsCut note appear!
		v.shell.changes.commits_unfolded = true
		v.dirty = true
		_ = view_render_frame(v, 3.05)
		testing.expect(t, s7a_has_text(v, "Commit 7"), "B13: 7th commit visible after unfolding")
		testing.expect(t, s7a_has_text(v, "Older commits aren't listed."), "B13: commitsCut note visible")

		// B13: Folded file tree collapses single-folder chain `a/b/c` into one folder row, folders before files, new folder non-clickable
		testing.expect(t, s7a_has_text(v, "a/b/c"), "B13: single-folder chain must collapse to a/b/c")
		testing.expect(t, s7a_has_text(v, "vendor/big") && s7a_has_text(v, "120 files"), "B14: new folder row with file count")
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == "vendor/big" {
				testing.expect(t, !(.Clickable in b.flags) && (b.parent == nil || !(.Clickable in b.parent.flags)), "B14: new folder row must NOT be clickable")
			}
		}

		// B14: Load patches for BOTH files, test selection restricted within 1 file + Select All + no-newline excluded from copy + unchanged reread preserves selection!
		send_p := len(hs.transport_sends)
		_ = view_render_frame(v, 3.25) // dwell dispatches git.patch for both files
		cids, paths := s7b_collect_patch_calls(hs, send_p)
		patch_deep := "diff --git a/a/b/c/deep.odin b/a/b/c/deep.odin\n--- a/a/b/c/deep.odin\n+++ b/a/b/c/deep.odin\n@@ -1,2 +1,2 @@\n-old_deep\n+new_deep\n\\ No newline at end of file\n"
		patch_z := "diff --git a/z_root.odin b/z_root.odin\n--- /dev/null\n+++ b/z_root.odin\n@@ -0,0 +1,2 @@\n+z_one\n+z_two\n"
		for p, i in paths {
			if p == "a/b/c/deep.odin" do s7b_send_patch_result(v, cids[i], patch_deep)
			if p == "z_root.odin" do s7b_send_patch_result(v, cids[i], patch_z)
		}
		_ = view_render_frame(v, 3.30)

		// Find both Diff_Viewer targets
		var_deep, var_z: ui.Sel_Target
		found_deep, found_z := false, false
		for tgt in v.shell.sel_targets {
			if tgt.kind == .Diff_Viewer {
				if tgt.diff_file_path == "a/b/c/deep.odin" {
					var_deep = tgt
					found_deep = true
				} else if tgt.diff_file_path == "z_root.odin" {
					var_z = tgt
					found_z = true
				}
			}
		}
		testing.expect(t, found_deep && found_z, "B14: both file diff sections must register Diff_Viewer targets")
		if found_deep && found_z {
			// Drag from row 1 of deep.odin all the way DOWN into z_root.odin -> MUST clamp at end of deep.odin (never include z_one/z_two or no-newline marker)!
			x0 := var_deep.content_box.rect.x0 + ui.CHANGES_GUTTER_TOTAL_W_DP + 2.0
			y0 := var_deep.content_box.rect.y0 + (var_deep.diff_wrap.y_offsets[1] + var_deep.diff_wrap.y_offsets[2]) * 0.5
			zy := var_z.content_box.rect.y1 - 4.0
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x0, y = y0, click_count = 1, timestamp_sec = 3.32})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 0, x = x0 + 200.0, y = zy, timestamp_sec = 3.34})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x0 + 200.0, y = zy, timestamp_sec = 3.35})
			testing.expect(t, v.shell.selection.active && v.shell.selection.region == .Diff)
			testing.expect_value(t, v.shell.selection.diff_path, "a/b/c/deep.odin")
			copied := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
			testing.expect_value(t, copied, "old_deep\nnew_deep")

			// Select All (Cmd+A on macOS, Ctrl+A on Windows) selects ALL of deep.odin only!
			pri_mod: u32 = plat == .MacOS ? 8 : 2
			_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(plat, .A), modifiers = pri_mod})
			copied_all := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
			testing.expect_value(t, copied_all, "old_deep\nnew_deep")

			// Reread with UNCHANGED patch raw preserves selection!
			send_rr := len(hs.transport_sends)
			s7a_send_sub_snap(v, .Git_Status, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_git","session":"ses_1","rev":2,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base","to":"head"},"branch":"","baseBranch":"","commitsCut":true,"commits":[],"folders":[{"path":"vendor/big","files":120}],"changedFiles":[{"path":"a/b/c/deep.odin","status":"M","additions":3,"deletions":1},{"path":"z_root.odin","status":"A","additions":2,"deletions":0}]}]}`)
			cids_rr, paths_rr := s7b_collect_patch_calls(hs, send_rr)
			for p, i in paths_rr {
				if p == "a/b/c/deep.odin" do s7b_send_patch_result(v, cids_rr[i], patch_deep)
			}
			_ = view_render_frame(v, 3.40)
			testing.expect(t, v.shell.selection.active && v.shell.selection.diff_path == "a/b/c/deep.odin", "B14: unchanged reread must preserve Diff selection")

			// Reread with CHANGED patch raw clears selection!
			send_rr2 := len(hs.transport_sends)
			s7a_send_sub_snap(v, .Git_Status, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_git","session":"ses_1","rev":3,"scope":"branch","machine":"m1","root":"/repo","range":{"from":"base","to":"head"},"branch":"","baseBranch":"","commitsCut":true,"commits":[],"folders":[{"path":"vendor/big","files":120}],"changedFiles":[{"path":"a/b/c/deep.odin","status":"M","additions":3,"deletions":1},{"path":"z_root.odin","status":"A","additions":2,"deletions":0}]}]}`)
			cids_rr2, paths_rr2 := s7b_collect_patch_calls(hs, send_rr2)
			for p, i in paths_rr2 {
				if p == "a/b/c/deep.odin" do s7b_send_patch_result(v, cids_rr2[i], s7b_make_simple_patch("a/b/c/deep.odin", 2, "changed"))
			}
			_ = view_render_frame(v, 3.45)
			testing.expect(t, !v.shell.selection.active, "B14: changed patch reread must clear Diff selection")
		}

		// 2. B13 100 vs 101 files boundary in Uncommitted scope!
		make_n_uncommitted :: proc(n: int, allocator := context.temp_allocator) -> string {
			b := strings.builder_make(0, n * 64 + 256, allocator)
			strings.write_string(&b, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"main","baseBranch":"main","changedFiles":[`)
			for i := 0; i < n; i += 1 {
				if i > 0 do strings.write_byte(&b, ',')
				fmt.sbprintf(&b, `{{"path":"dir/file_%03d.odin","status":"M","additions":1,"deletions":0}}`, i)
			}
			strings.write_string(&b, `]}}`)
			return strings.to_string(b)
		}

		// 100 files: NO left nav, NO manyFiles prompt
		s7a_send_sub_snap(v, .Git_Status, make_n_uncommitted(100))
		_ = view_render_frame(v, 4.0)
		testing.expect(t, !s7a_has_text(v, "Many files changed"), "B13: 100 files must NOT trigger manyFiles mode")

		// 101 files: switches to left nav (tree only, NO All changes commits) + right shows manyFiles prompt until picked!
		s7a_send_sub_snap(v, .Git_Status, make_n_uncommitted(101))
		_ = view_render_frame(v, 4.1)
		testing.expect(t, s7a_has_text(v, "Many files changed"), "B13: 101 files must show manyFiles prompt")
		testing.expect(t, !s7a_has_text(v, "All changes"), "B13: Uncommitted >100 files left nav must NOT show commits")

		// Pick one file -> shows that file's section on right
		ui.changes_jump_to_file(&v.shell, &v.store, "dir/file_042.odin")
		flush_shell_effects(v)
		_ = view_render_frame(v, 4.2)
		testing.expect(t, !s7a_has_text(v, "Many files changed"), "B13: picking file in >100 mode must show its diff section")
		testing.expect(t, s7a_has_text(v, "dir/file_042.odin"), "B13: picked file header must appear")
	}
}

// ============================================================================
// B15 Stress: 100 files x 500 lines = 50,000 lines all loaded — bounded UI_Box
//             count per frame, scrollable to very last line, 0 idle frames over
//             1s, 0 re-wraps when width unchanged, 0 memory leaks
// ============================================================================

@(test)
test_s7b_b15_stress_100_files_50k_lines :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1280, 800)
	defer s7a_teardown(eng, v, hs)

	// 100 files in Uncommitted scope, 500 lines each = 50,000 diff lines!
	sb := strings.builder_make(0, 8192, context.temp_allocator)
	strings.write_string(&sb, `{"kind":"snap","subId":"$SUB","topic":"git.status","data":{"session":"ses_1","rev":1,"scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"feat/stress","baseBranch":"main","changedFiles":[`)
	for i := 0; i < 100; i += 1 {
		if i > 0 do strings.write_byte(&sb, ',')
		fmt.sbprintf(&sb, `{{"path":"mod_%02d.odin","status":"M","additions":500,"deletions":0}}`, i)
	}
	strings.write_string(&sb, `]}}`)
	s7a_send_sub_snap(v, .Git_Status, strings.to_string(sb))

	// Load all 100 files' 500-line patches directly into Changes_State (matching loaded Ready state)
	for i := 0; i < 100; i += 1 {
		path := fmt.tprintf("mod_%02d.odin", i)
		raw := s7b_make_simple_patch(path, 500, fmt.tprintf("stress_%02d", i))
		pe := ui.Patch_Entry{
			status          = .Ready,
			has_loaded      = true,
			parsed          = proto.parse_patch(raw, clone_raw = true),
			raw_hash        = ui.ui_hash_str64(raw),
			raw_len         = len(raw),
			content_rev     = 1,
			loaded_read_seq = v.store.git_read_seq,
			want_read_seq   = v.store.git_read_seq,
		}
		v.shell.changes.patches[strings.clone(path)] = pe
	}

	_ = view_render_frame(v, 1.0)
	_ = view_render_frame(v, 1.05)

	wraps_after_initial := v.shell.changes.total_wrap_count
	testing.expect(t, wraps_after_initial > 0, "Initial layout must wrap loaded sections")

	// Count live UI boxes touched this frame — must stay strictly bounded (< 700) even with 50,000 diff lines!
	live_top := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index do live_top += 1
	}
	testing.expectf(t, live_top < 700, "B15 stress: expected bounded live UI_Boxes at top (<700), got %d", live_top)

	// Scroll to the very bottom -> must render the very last line `stress_99_499` with bounded boxes & ZERO re-wraps!
	diff_sb := s7b_find_diff_scroll(v)
	testing.expect(t, diff_sb != nil)
	if diff_sb == nil do return
	max_sy := max(0.0, diff_sb.view_bounds.y - ui.rect_h(diff_sb.rect))
	testing.expect(t, max_sy > 900_000.0, fmt.tprintf("B15 stress: expected >900k total height for 50k lines, got %.1f", max_sy))
	diff_sb.scroll.y = max_sy
	diff_sb.scroll_target.y = max_sy
	v.dirty = true
	_ = view_render_frame(v, 1.10)
	_ = view_render_frame(v, 1.12)

	testing.expect(t, s7a_has_text(v, "stress_99_499"), "B15 stress: must scroll all the way to last line stress_99_499")
	live_bot := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index do live_bot += 1
	}
	testing.expectf(t, live_bot < 700, "B15 stress: expected bounded live UI_Boxes at bottom (<700), got %d", live_bot)
	testing.expect_value(t, v.shell.changes.total_wrap_count, wraps_after_initial)

	// Idle for 1 full second -> ZERO frames rendered, ZERO re-wraps!
	fr_before := v.frames_rendered
	for step := 1; step <= 60; step += 1 {
		t_idle := 1.12 + f64(step) * (1.0 / 60.0)
		testing.expect(t, !view_render_frame(v, t_idle), "B15 stress: settled 50k-line Changes view must render 0 idle frames")
	}
	testing.expect_value(t, v.frames_rendered, fr_before)
	testing.expect_value(t, v.shell.changes.total_wrap_count, wraps_after_initial)
}

// ============================================================================
// B15 Fuzz: 3,000 deterministic random steps mixing scope/commit switches,
//           rereads, collapse/expand, Viewed, scroll, out-of-order/failed
//           patch responses, and disconnect/reconnect.
//           Invariants verified at EVERY step:
//           1. Concurrent in-flight git.patch requests <= 4
//           2. Recomputed section order, total height, and visible sections match
// ============================================================================

@(test)
test_s7b_b15_fuzz_3000_steps :: proc(t: ^testing.T) {
	eng, v, hs := s7b_setup_changes_view(.MacOS, .En, 1200, 600)
	defer s7a_teardown(eng, v, hs)

	rng: u64 = 0x57B0_F022_CAFE_BABE
	next_u32 :: proc(state: ^u64) -> u32 {
		x := state^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		state^ = x
		return u32(x & 0xFFFF_FFFF)
	}

	In_Flight_Rec :: struct {
		cid:  string,
		path: string,
	}
	in_flight := make([dynamic]In_Flight_Rec, 0, 16)
	defer {
		for r in in_flight {
			delete(r.cid)
			delete(r.path)
		}
		delete(in_flight)
	}

	file_pool := [?]string{
		"a.odin", "src/b.odin", "src/sub/c.odin", "d.odin", "e.odin",
		"f.odin", "g.odin", "h.odin", "bin.png", "mode.sh",
	}
	commits_pool := [?]string{"", "c1", "c2"}

	send_status :: proc(v: ^View, scope: proto.Git_Scope, commit: string, n_files: int, rev: int, file_pool: []string, range_tag: string, is_ops: bool) {
		b := strings.builder_make(0, 1024, context.temp_allocator)
		sc_s := scope == .Branch ? "branch" : "uncommitted"
		if is_ops {
			fmt.sbprintf(&b, `{{"kind":"ops","subId":"$SUB","ops":[{{"op":"replace_git","session":"ses_1","rev":%d,"scope":"%s"`, rev, sc_s)
		} else {
			fmt.sbprintf(&b, `{{"kind":"snap","subId":"$SUB","topic":"git.status","data":{{"session":"ses_1","rev":%d,"scope":"%s"`, rev, sc_s)
		}
		if len(commit) > 0 {
			fmt.sbprintf(&b, `,"commit":"%s"`, commit)
		}
		fmt.sbprintf(&b, `,"machine":"m1","root":"/repo","range":{{"from":"f_%s","to":"t_%s"}},"branch":"feat/fuzz","baseBranch":"main","commits":[{{"id":"c1","short":"1111111","title":"One","author":"A","at":1766563200000}},{{"id":"c2","short":"2222222","title":"Two","author":"B","at":1766563100000}}],"changedFiles":[`, range_tag, range_tag)
		for i := 0; i < n_files; i += 1 {
			if i > 0 do strings.write_byte(&b, ',')
			p := file_pool[i]
			is_bin := p == "bin.png"
			fmt.sbprintf(&b, `{{"path":"%s","status":"M","additions":%d,"deletions":0,"binary":%s}}`, p, is_bin ? 0 : (i + 2), is_bin ? "true" : "false")
		}
		if is_ops {
			strings.write_string(&b, `]}]}`)
		} else {
			strings.write_string(&b, `]}}`)
		}
		s7a_send_sub_snap(v, .Git_Status, strings.to_string(b))
	}

	cur_scope: proto.Git_Scope = .Uncommitted
	cur_commit := ""
	cur_n_files := 8
	cur_rev := 1
	cur_range := "r0"
	connected := true
	t_now: f64 = 1.0
	send_cursor := len(hs.transport_sends)

	send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_range, false)
	_ = view_render_frame(v, t_now)

	for step := 0; step < 3000; step += 1 {
		op := next_u32(&rng) % 12
		t_now += 0.04

		switch op {
		case 0: // Toggle scope
			if connected {
				cur_scope = cur_scope == .Uncommitted ? .Branch : .Uncommitted
				cur_commit = ""
				cur_rev = 1
				cur_range = fmt.tprintf("r%d", step)
				ui.shell_set_git_scope(&v.shell, &v.store, cur_scope)
				flush_shell_effects(v)
				send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_range, false)
			}
		case 1: // Pick commit in Branch scope
			if connected && cur_scope == .Branch {
				cur_commit = commits_pool[next_u32(&rng) % u32(len(commits_pool))]
				cur_rev = 1
				cur_range = fmt.tprintf("rc%d", step)
				ui.shell_set_git_commit(&v.shell, &v.store, cur_commit)
				flush_shell_effects(v)
				send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_range, false)
			}
		case 2: // Same-range reread (replace_git) with varying file count
			if connected {
				cur_rev += 1
				cur_n_files = int(1 + (next_u32(&rng) % u32(len(file_pool))))
				send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_range, true)
			}
		case 3: // Toggle open/collapsed on a file
			p := file_pool[next_u32(&rng) % u32(len(file_pool))]
			cur_open := v.shell.changes.opened[p]
			ui.changes_set_opened(&v.shell, p, !cur_open)
		case 4: // Toggle Viewed on a file
			p := file_pool[next_u32(&rng) % u32(len(file_pool))]
			ui.changes_set_viewed(&v.shell, p, !ui.changes_section_is_viewed(&v.shell.changes, p))
		case 5: // Scroll to random y
			if sb := s7b_find_diff_scroll(v); sb != nil {
				sb.scroll.y = f32(next_u32(&rng) % 1200)
				sb.scroll_target.y = sb.scroll.y
				ui.changes_clear_jump(&v.shell.changes)
				v.dirty = true
			}
		case 6: // Jump to a file
			if len(v.store.git_changed_files) > 0 {
				idx := int(next_u32(&rng) % u32(len(v.store.git_changed_files)))
				ui.changes_jump_to_file(&v.shell, &v.store, v.store.git_changed_files[idx].path)
			}
		case 7, 8: // Out-of-order patch response (success or failure)
			if connected && len(in_flight) > 0 {
				idx := int(next_u32(&rng) % u32(len(in_flight)))
				rec := in_flight[idx]
				ordered_remove(&in_flight, idx)
				if op == 7 {
					if rec.path == "mode.sh" {
						s7b_send_patch_result(v, rec.cid, "diff --git a/mode.sh b/mode.sh\nold mode 100644\nnew mode 100755\n")
					} else {
						n_lines := int(2 + (next_u32(&rng) % 15))
						s7b_send_patch_result(v, rec.cid, s7b_make_simple_patch(rec.path, n_lines, fmt.tprintf("s%d", step)))
					}
				} else {
					s7b_send_patch_error(v, rec.cid, "transient err")
				}
				delete(rec.cid)
				delete(rec.path)
			}
		case 9: // Advance past 150ms dwell wakeup
			t_now += 0.16
		case 10: // Retry a failed patch if any
			if connected {
				for p, pe in v.shell.changes.patches {
					if pe.status == .Failed {
						ui.changes_retry_patch(&v.shell, &v.store, p)
						flush_shell_effects(v)
						break
					}
				}
			}
		case 11: // Occasional disconnect / reconnect (~1/4 of case 11)
			if next_u32(&rng) % 4 == 0 {
				if connected {
					view_handle_transport_closed(v, 1006)
					connected = false
					for r in in_flight {
						delete(r.cid)
						delete(r.path)
					}
					clear(&in_flight)
				} else {
					view_handle_transport_open(v)
					hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
					view_handle_transport_frame(v, transmute([]u8)hello, true)
					s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
					sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Session 1","run":"idle","updatedAt":1766563200000}]}}`, s_sub)
					view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
					connected = true
					cur_rev = 1
					send_status(v, cur_scope, cur_commit, cur_n_files, cur_rev, file_pool[:], cur_range, false)
				}
			}
		}

		_ = view_render_frame(v, t_now)

		// Harvest newly dispatched git.patch calls
		new_cids, new_paths := s7b_collect_patch_calls(hs, send_cursor)
		send_cursor = len(hs.transport_sends)
		for i := 0; i < len(new_cids); i += 1 {
			append(&in_flight, In_Flight_Rec{
				cid  = strings.clone(new_cids[i]),
				path = strings.clone(new_paths[i]),
			})
		}

		// Periodically trim hs.transport_sends / hs.page_sends so 3,000 steps stay fast & low-memory
		if len(hs.transport_sends) > 256 {
			for s in hs.transport_sends do delete(s)
			clear(&hs.transport_sends)
			send_cursor = 0
		}
		if len(hs.page_sends) > 256 {
			for s in hs.page_sends do delete(s)
			clear(&hs.page_sends)
		}

		// Invariant 1: Concurrent in-flight patch requests NEVER exceed 4!
		active_loading := 0
		for _, pe in v.shell.changes.patches {
			if pe.status == .Loading && len(pe.latest_call_id) > 0 {
				active_loading += 1
			}
		}
		testing.expectf(t, active_loading <= ui.CHANGES_PATCH_CONCURRENCY_MAX,
			"B15 fuzz step %d: concurrent in-flight patches %d > 4", step, active_loading)

		// Invariant 2: When connected & normal, recomputed section order & scroll bounds match!
		if connected && v.store.git_status_state == .Normal && len(v.store.git_changed_files) > 0 {
			if sb := s7b_find_diff_scroll(v); sb != nil {
				max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
				testing.expectf(t, sb.scroll.y >= -0.5 && sb.scroll.y <= max_sy + 1.0,
					"B15 fuzz step %d: scroll.y=%.1f out of [0, %.1f]", step, sb.scroll.y, max_sy)

				// Verify every visible Diff_Viewer target matches store.git_changed_files order!
				prev_fi := -1
				for tgt in v.shell.sel_targets {
					if tgt.kind != .Diff_Viewer do continue
					fi := -1
					for cf, idx in v.store.git_changed_files {
						if cf.path == tgt.diff_file_path {
							fi = idx
							break
						}
					}
					testing.expectf(t, fi > prev_fi, "B15 fuzz step %d: Diff_Viewer section order mismatch (%s, fi=%d, prev=%d)", step, tgt.diff_file_path, fi, prev_fi)
					prev_fi = fi
				}
			}
		}
		free_all(context.temp_allocator)
	}
}
