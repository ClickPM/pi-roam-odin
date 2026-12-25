package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:math/rand"
import "core:strings"
import "core:testing"
import proto "proto"
import ui "ui"

// S7-A Verification Suite (A4–A7, A9 + Shared Live Fixtures from A3):
// - A4: Cross-platform path table (POSIX, Windows drive, UNC, roots, trailing/mixed seps,
//       prefix siblings, exact byte case comparison, `~` home boundaries, home == root)
// - A5: In-place expand/collapse/re-expand, cascading collapse, out-of-order / wrong-session /
//       post-collapse / wrong-hidden results, failed dir + click retry, disconnect/reconnect,
//       hidden files toggle, refresh preserves old content & scroll/selection when unchanged
// - A6: Breadcrumbs with/without `reach` (multiple reach -> outermost), narrow left-side `…`
//       ellipsis & last-crumb truncation, PathMenu items/actions/disabled state/keyboard/auto-close
// - A7: Symlink `.Link` icon, `files.info` dir/file/error+retry, latest click wins, session switch
//       discards in-flight, refresh re-reads open file, italic muted filename header without lang pill
// - Shared live fixtures from A3: `files.tree.live.json`, `files.list.json`, `git.status.live.json`,
//   `git.patch.json` (verifies Odin parses new fields and tolerates unknown git.status fields)
// - Stress: 5 dirs x 2000 items = 10,000 rows all expanded -> bounded box count per frame,
//   scrollable to the very last row, 0 idle frames over 1s at rest, 0 flat_recompute_cnt on idle, 0 leaks
// - Fuzz: 3,000 deterministic random steps (expand, collapse, change root, toggle hidden,
//   out-of-order list results/errors, disconnect/reconnect) -> flat_rows always equals reference

LIVE_FILES_TREE_FIXTURE :: #load("../../plugin/test/fixtures/files.tree.live.json", string)
LIVE_FILES_LIST_FIXTURE :: #load("../../plugin/test/fixtures/files.list.json", string)
LIVE_GIT_STATUS_FIXTURE :: #load("../../plugin/test/fixtures/git.status.live.json", string)
LIVE_GIT_PATCH_FIXTURE  :: #load("../../plugin/test/fixtures/git.patch.json", string)

@(private)
s7a_setup_files_view :: proc(
	platform: proto.Platform_Kind = .MacOS,
	lang: ui.Language_Pref = .En,
	win_w: f32 = 1280.0,
	win_h: f32 = 800.0,
) -> (eng: ^Engine, v: ^View, hs: ^Mock_Host_State) {
	hs = new(Mock_Host_State)
	cb := make_mock_callbacks(hs)
	eng = engine_create(cb)
	v = view_create(eng, Surface_Desc{struct_size = size_of(Surface_Desc), width = win_w, height = win_h, scale = 1.0})
	view_set_active(v, true)
	view_set_focus(v, true)
	view_set_language_pref(v, lang)

	plat_str := platform == .Windows ? "windows" : "macos"
	view_handle_page_message(v, tjson_id(`{"type":"host","platform":"%s","dark":true,"backdrop":"none"}`, plat_str))
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Demo","rootWorkspace":"ws_root","userName":"Ann"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"One","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Two","run":"idle","updatedAt":1766563100000}]}}`, sess_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)

	v.shell.panes.split_count = 2
	v.shell.panes.groups[0].active_tab = .Chat
	v.shell.panes.groups[1].active_tab = .Files
	v.shell.panes.active_group = 1
	v.dirty = true
	_ = view_render_frame(v, 1.0)
	return eng, v, hs
}

@(private)
s7a_teardown :: proc(eng: ^Engine, v: ^View, hs: ^Mock_Host_State) {
	view_destroy(v)
	engine_destroy(eng)
	mock_host_destroy(hs)
	free(hs)
}

@(private)
s7a_send_sub_snap :: proc(v: ^View, tk: proto.Topic_Kind, tpl: string) {
	sid := proto.store_topic_sub_id(&v.store, tk)
	if len(sid) == 0 do return
	frame, _ := strings.replace(tpl, "$SUB", sid, 1, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s7a_find_call_id :: proc(hs: ^Mock_Host_State, method, needle: string, from_idx := 0) -> (cid: string, idx: int) {
	m_needle := fmt.tprintf(`"method":"%s"`, method)
	for i := len(hs.transport_sends) - 1; i >= from_idx; i -= 1 {
		msg := hs.transport_sends[i]
		if !strings.contains(msg, m_needle) do continue
		if len(needle) > 0 && !strings.contains(msg, needle) do continue
		val, err := json.parse_string(msg)
		if err != .None do continue
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			if cstr, cok := obj["callId"].(json.String); cok {
				return strings.clone(cstr, context.temp_allocator), i
			}
		}
	}
	return "", -1
}

@(private)
s7a_click :: proc(v: ^View, x, y: f32, t_s: f64) {
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 0, x = x, y = y, timestamp_sec = t_s})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x, y = y, timestamp_sec = t_s + 0.01})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x, y = y, timestamp_sec = t_s + 0.02})
}

@(private)
s7a_press_key :: proc(v: ^View, platform: proto.Platform_Kind, key: ui.Key_Id, mods: u32 = 0) -> bool {
	return view_handle_key(v, Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(platform, key),
		modifiers   = mods,
	})
}

@(private)
s7a_find_box_by_text :: proc(v: ^View, txt: string) -> (r: ui.Rect, ok: bool) {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == txt && ui.rect_w(b.rect) > 0 && ui.rect_h(b.rect) > 0 {
			return b.rect, true
		}
	}
	return {}, false
}

@(private)
s7a_find_box_by_aria :: proc(v: ^View, label: string) -> (r: ui.Rect, ok: bool) {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.aria.label == label && ui.rect_w(b.rect) > 0 && ui.rect_h(b.rect) > 0 {
			return b.rect, true
		}
	}
	return {}, false
}

@(private)
s7a_has_text :: proc(v: ^View, needle: string) -> bool {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if strings.contains(b.text, needle) do return true
	}
	return false
}

// ============================================================================
// A4: Table-driven cross-platform path rules (independent of host ODIN_OS)
// ============================================================================

@(test)
test_s7a_a4_paths_table :: proc(t: ^testing.T) {
	// 1. Normalization, roots, trailing & mixed separators, UNC, parent
	Norm_Case :: struct {
		raw:        string,
		valid:      bool,
		root:       string,
		normal:     string,
		parent:     string,
		has_parent: bool,
		last_name:  string,
	}
	norm_cases := []Norm_Case{
		// POSIX
		{"/", true, "/", "/", "/", true, ""},
		{"///", true, "/", "/", "/", true, ""},
		{"/Users/dev/repo/", true, "/", "/Users/dev/repo", "/Users/dev", true, "repo"},
		{"/Users//dev///repo/", true, "/", "/Users/dev/repo", "/Users/dev", true, "repo"},
		{"/repo", true, "/", "/repo", "/", true, "repo"},
		// Windows drive
		{`C:\`, true, `C:\`, `C:\`, `C:\`, true, ""},
		{`C:/`, true, `C:\`, `C:\`, `C:\`, true, ""},
		{`c:\Users/dev\repo/`, true, `c:\`, `c:\Users\dev\repo`, `c:\Users\dev`, true, "repo"},
		{`D:\work\\sub\`, true, `D:\`, `D:\work\sub`, `D:\work`, true, "sub"},
		{`C:\repo`, true, `C:\`, `C:\repo`, `C:\`, true, "repo"},
		// Windows UNC (matching full-paths.ts: root ends in `\`, `\\server/share` is Windows, `//server/share` starts with `/` so POSIX)
		{`\\server\share`, true, `\\server\share\`, `\\server\share\`, `\\server\share\`, true, ""},
		{`\\server\share\`, true, `\\server\share\`, `\\server\share\`, `\\server\share\`, true, ""},
		{`\\server\share\dir/sub\`, true, `\\server\share\`, `\\server\share\dir\sub`, `\\server\share\dir`, true, "sub"},
		{`\\server/share/dir`, true, `\\server\share\`, `\\server\share\dir`, `\\server\share\`, true, "dir"},
		{`//server/share/dir`, true, "/", "/server/share/dir", "/server/share", true, "dir"},
		// Relative / invalid
		{"", false, "", "", "", false, ""},
		{"relative/path", false, "", "", "", false, ""},
		{"C:relative", false, "", "", "", false, ""},
		{`\\serveronly`, false, "", "", "", false, ""},
	}
	for tc in norm_cases {
		parts, ok := proto.path_parts(tc.raw, "", context.temp_allocator)
		testing.expect_value(t, ok, tc.valid)
		if !tc.valid do continue
		testing.expect_value(t, parts.root, tc.root)
		norm, norm_ok := proto.path_normal(tc.raw, context.temp_allocator)
		testing.expect(t, norm_ok, "path_normal should succeed for valid path")
		testing.expect_value(t, norm, tc.normal)
		par, pok := proto.path_parent(tc.raw, context.temp_allocator)
		testing.expect_value(t, pok, tc.has_parent)
		if tc.has_parent {
			testing.expect_value(t, par, tc.parent)
		}
		testing.expect_value(t, proto.path_last_name(tc.raw), tc.last_name)
	}

	// 2. Prefix-sibling & case-sensitive byte containment (`path_is_below`, `path_below`)
	Below_Case :: struct {
		base:  string,
		path:  string,
		ok:    bool,
		depth: int,
	}
	below_cases := []Below_Case{
		{"/repo", "/repo", true, 0},
		{"/repo", "/repo/src", true, 1},
		{"/repo", "/repo/src/ui", true, 2},
		{"/repo", "/repo2", false, 0},           // prefix sibling!
		{"/repo", "/Repo/src", false, 0},        // case-sensitive exact bytes!
		{"/", "/repo", true, 1},
		{"/", "/", true, 0},
		{`C:\repo`, `C:\repo\src`, true, 1},
		{`C:\repo`, `C:/repo/src/`, true, 1},    // mixed seps
		{`C:\repo`, `C:\repo2`, false, 0},       // prefix sibling
		{`C:\repo`, `c:\repo\src`, false, 0},    // exact byte comparison (drive case differs)
		{`\\srv\sh`, `\\srv\sh\a\b`, true, 2},
		{`\\srv\sh`, `\\srv\sh2\a`, false, 0},
	}
	for bc in below_cases {
		d, ok := proto.path_is_below(bc.base, bc.path)
		testing.expect_value(t, ok, bc.ok)
		if bc.ok {
			testing.expect_value(t, d, bc.depth)
		}
	}

	// 3. `~` home boundaries, including home == root (`/` and `C:\`)
	Home_Case :: struct {
		path:   string,
		home:   string,
		reach:  string,
		first:  string,
		count:  int,
		last:   string,
	}
	home_cases := []Home_Case{
		// Inside POSIX home
		{"/Users/dev/Projects/app", "/Users/dev", "", "~", 3, "app"},
		// At POSIX home itself
		{"/Users/dev", "/Users/dev", "", "~", 1, "~"},
		// Prefix sibling of home: `/Users/dev2` is NOT inside `/Users/dev`!
		{"/Users/dev2/app", "/Users/dev", "", "/", 4, "app"},
		// Outside POSIX home
		{"/etc/hosts", "/Users/dev", "", "/", 3, "hosts"},
		// Home == root `/`: NEVER abbreviate `/` as `~`
		{"/work/app", "/", "", "/", 3, "app"},
		// Inside Windows home
		{`C:\Users\dev\Projects\app`, `C:\Users\dev`, "", "~", 3, "app"},
		// Windows home == root `C:\`: NEVER abbreviate `C:\` as `~`
		{`C:\work\app`, `C:\`, "", `C:\`, 3, "app"},
		// Reach clamps breadcrumbs inside home (first crumb is the reach folder's own name `Projects`)
		{"/Users/dev/Projects/app/src", "/Users/dev", "/Users/dev/Projects", "Projects", 3, "src"},
		// Reach outside home (first crumb is the reach folder's own name `log`)
		{"/var/log/app", "/Users/dev", "/var/log", "log", 2, "app"},
	}
	for hc in home_cases {
		crumbs := proto.path_breadcrumbs(hc.path, hc.home, hc.reach, context.temp_allocator)
		testing.expect_value(t, len(crumbs), hc.count)
		if len(crumbs) > 0 {
			testing.expect_value(t, crumbs[0].name, hc.first)
			testing.expect_value(t, crumbs[len(crumbs) - 1].name, hc.last)
		}
	}

	// Multiple reach: outermost enclosing reach wins
	reaches := []string{"/Users/dev/Projects/app", "/Users/dev/Projects", "/tmp"}
	outer, has_outer := proto.path_outermost_reach(reaches, "/Users/dev/Projects/app/src")
	testing.expect(t, has_outer, "should match outermost enclosing reach")
	testing.expect_value(t, outer, "/Users/dev/Projects")

	// Path outside all reach folders -> restricted to itself as floor (matching upstream `topOf`)
	floor_top, has_floor := proto.path_outermost_reach(reaches, "/etc/nginx")
	testing.expect(t, has_floor, "path outside non-empty reach is restricted to itself as floor")
	testing.expect_value(t, floor_top, "/etc/nginx")

	// `path_ancestors` without boundary reaches filesystem root
	anc_posix := proto.path_ancestors("/repo", "", context.temp_allocator)
	testing.expect_value(t, len(anc_posix), 2)
	testing.expect_value(t, anc_posix[1].path, "/")
	anc_root := proto.path_ancestors("/", "", context.temp_allocator)
	testing.expect_value(t, len(anc_root), 1)
	anc_win := proto.path_ancestors(`C:\work`, "", context.temp_allocator)
	testing.expect_value(t, len(anc_win), 2)
	testing.expect_value(t, anc_win[1].path, `C:\`)
	anc_win_root := proto.path_ancestors(`C:\`, "", context.temp_allocator)
	testing.expect_value(t, len(anc_win_root), 1)
}

// ============================================================================
// A5: File tree expand/collapse/re-expand, races, error/retry, disconnect/reconnect,
//     hidden toggle, refresh preserving old content & scroll/selection
// ============================================================================

@(test)
test_s7a_a5_tree_lifecycle_both_platforms :: proc(t: ^testing.T) {
	platforms := []proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs := s7a_setup_files_view(plat)
		defer s7a_teardown(eng, v, hs)
		t_now: f64 = 2.0

		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","total":3,"entries":[{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"readme.md","path":"/repo/readme.md","kind":"file","size":40}]}}`)
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/repo","home":"/Users/dev","access":"use","total":3,"entries":[{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"readme.md","path":"/repo/readme.md","kind":"file","size":40}]}]}`)
		_ = view_render_frame(v, t_now); t_now += 0.1

		// 1. Expand `a` -> Loading row shown -> reply with nested dir `sub` and file `f1.odin`
		ar, aok := s7a_find_box_by_text(v, "a")
		testing.expect(t, aok, "dir a should be rendered")
		s7a_click(v, (ar.x0 + ar.x1) * 0.5, (ar.y0 + ar.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, "/repo/a" in v.shell.files_tree.expanded, "dir a must be expanded")
		testing.expect(t, s7a_has_text(v, "Loading…"), "expanded dir must show Loading row while in-flight")

		cid_a1, idx_a1 := s7a_find_call_id(hs, "files.list", "/repo/a")
		testing.expect(t, idx_a1 >= 0, "files.list for /repo/a must be sent")
		res_a1 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/a","total":2,"entries":[{"name":"sub","path":"/repo/a/sub","kind":"dir"},{"name":"f1.odin","path":"/repo/a/f1.odin","kind":"file"}]}}`, cid_a1)
		view_handle_transport_frame(v, transmute([]u8)res_a1, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, "sub") && s7a_has_text(v, "f1.odin"), "children of a must be visible")

		// 2. Expand nested `sub`, then collapse `a` -> cascading collapse removes `/repo/a/sub` too!
		sr, sok := s7a_find_box_by_text(v, "sub")
		testing.expect(t, sok, "nested dir sub should be rendered")
		s7a_click(v, (sr.x0 + sr.x1) * 0.5, (sr.y0 + sr.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_sub_late, _ := s7a_find_call_id(hs, "files.list", "/repo/a/sub")
		testing.expect(t, "/repo/a/sub" in v.shell.files_tree.expanded, "sub should be expanded")

		// Collapse `a` BEFORE `sub`'s reply arrives -> cascading collapse + late result discarded
		ar2, _ := s7a_find_box_by_text(v, "a")
		s7a_click(v, (ar2.x0 + ar2.x1) * 0.5, (ar2.y0 + ar2.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, !("/repo/a" in v.shell.files_tree.expanded), "dir a must be collapsed")
		testing.expect(t, !("/repo/a/sub" in v.shell.files_tree.expanded), "nested dir sub must cascade-collapse with a")

		// Late result for collapsed `sub` arrives -> must NOT populate sub
		late_sub := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/a/sub","entries":[{"name":"ghost.txt","path":"/repo/a/sub/ghost.txt","kind":"file"}]}}`, cid_sub_late)
		view_handle_transport_frame(v, transmute([]u8)late_sub, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, !s7a_has_text(v, "ghost.txt"), "late result after collapse must be discarded")

		// 3. Re-expand `a` and test out-of-order results (older callId arriving after newer callId)
		ar3, _ := s7a_find_box_by_text(v, "a")
		s7a_click(v, (ar3.x0 + ar3.x1) * 0.5, (ar3.y0 + ar3.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_old, idx_old := s7a_find_call_id(hs, "files.list", "/repo/a", idx_a1 + 1)
		testing.expect(t, idx_old > idx_a1, "re-expanding a must issue a fresh files.list call")

		// Trigger a refresh -> sends a newer files.list for `/repo/a`
		ui.shell_refresh_files_pane(&v.shell, &v.store)
		_ = view_render_frame(v, t_now); t_now += 0.1
		// Root snap arrives -> triggers unified reread of visible expanded dir `/repo/a`
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","total":3,"entries":[{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"readme.md","path":"/repo/readme.md","kind":"file","size":40}]}}`)
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_new, idx_new := s7a_find_call_id(hs, "files.list", "/repo/a", idx_old + 1)
		testing.expect(t, idx_new > idx_old, "root snap refresh must re-request expanded /repo/a")

		// Old content from previous load MUST still be on screen during refresh!
		testing.expect(t, s7a_has_text(v, "f1.odin"), "old content must stay visible on screen during refresh")

		// Newer result arrives first, then stale older result arrives later -> stale MUST be ignored
		res_new := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/a","entries":[{"name":"fresh.odin","path":"/repo/a/fresh.odin","kind":"file"}]}}`, cid_new)
		view_handle_transport_frame(v, transmute([]u8)res_new, true)
		res_old := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/a","entries":[{"name":"stale.odin","path":"/repo/a/stale.odin","kind":"file"}]}}`, cid_old)
		view_handle_transport_frame(v, transmute([]u8)res_old, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, "fresh.odin"), "newer files.list result must win")
		testing.expect(t, !s7a_has_text(v, "stale.odin"), "out-of-order older files.list result must be discarded")

		// 4. Failed dir -> error + Retry row -> clicking Retry re-requests and succeeds
		br, bok := s7a_find_box_by_text(v, "b")
		testing.expect(t, bok, "dir b should be rendered")
		s7a_click(v, (br.x0 + br.x1) * 0.5, (br.y0 + br.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_b1, idx_b1 := s7a_find_call_id(hs, "files.list", "/repo/b")
		err_b1 := tjson_id(`{"kind":"error","callId":"%s","code":"forbidden","message":"EACCES: denied"}`, cid_b1)
		view_handle_transport_frame(v, transmute([]u8)err_b1, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, "EACCES: denied"), "failed dir must show raw error reason")
		testing.expect(t, s7a_has_text(v, "Retry"), "failed dir must show Retry label")

		rr, rok := s7a_find_box_by_aria(v, "EACCES: denied · Retry")
		testing.expect(t, rok, "failed dir retry button must have combined aria label")
		s7a_click(v, (rr.x0 + rr.x1) * 0.5, (rr.y0 + rr.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_b2, idx_b2 := s7a_find_call_id(hs, "files.list", "/repo/b", idx_b1 + 1)
		testing.expect(t, idx_b2 > idx_b1, "clicking Retry row must issue a fresh files.list call")
		res_b2 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/b","entries":[]}}`, cid_b2)
		view_handle_transport_frame(v, transmute([]u8)res_b2, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, "This folder is empty."), "empty subdir must show empty folder row")

		// 5. Toggle hidden files: old content stays visible until fresh snap arrives, and re-reads expanded dirs with hidden:true
		send_cnt_before_hidden := len(hs.transport_sends)
		ui.shell_toggle_files_hidden(&v.shell, &v.store)
		flush_shell_effects(v)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, v.shell.files_show_hidden, "files_show_hidden must toggle true")
		testing.expect(t, s7a_has_text(v, "fresh.odin"), "toggling hidden must keep old entries on screen until new snap arrives")
		found_hidden_sub := false
		for i := send_cnt_before_hidden; i < len(hs.transport_sends); i += 1 {
			if strings.contains(hs.transport_sends[i], `"topic":"files.tree"`) && strings.contains(hs.transport_sends[i], `"hidden":true`) {
				found_hidden_sub = true
			}
		}
		testing.expect(t, found_hidden_sub, "toggling hidden must resubscribe files.tree with hidden:true")

		// New snap arrives -> re-requests `/repo/a` and `/repo/b` with hidden:true
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","total":4,"entries":[{"name":".env","path":"/repo/.env","kind":"file"},{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"readme.md","path":"/repo/readme.md","kind":"file"}]}}`)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, ".env"), "hidden file .env must appear in root snap")
		cid_a_hid, idx_a_hid := s7a_find_call_id(hs, "files.list", `"hidden":true`, send_cnt_before_hidden)
		testing.expect(t, idx_a_hid >= send_cnt_before_hidden && len(cid_a_hid) > 0, "expanded dirs must re-request with hidden:true")

		// 6. Disconnect while a dir is Loading -> must NOT stay stuck in Loading; reconnect auto-rereads!
		view_handle_transport_closed(v, 1006)
		_ = view_render_frame(v, t_now); t_now += 0.1
		for _, dc in v.shell.files_tree.dirs {
			testing.expect(t, dc.status != .Loading, "disconnect must clear in-flight Loading state so dirs are never stuck")
		}
		// Reconnect
		send_before_rec := len(hs.transport_sends)
		view_handle_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Demo","rootWorkspace":"ws_root","userName":"Ann"}`
		view_handle_transport_frame(v, transmute([]u8)hello, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"a","path":"/repo/a","kind":"dir"}]}}`)
		_ = view_render_frame(v, t_now); t_now += 0.1
		cid_rec, idx_rec := s7a_find_call_id(hs, "files.list", "/repo/a", send_before_rec)
		testing.expect(t, idx_rec >= send_before_rec && len(cid_rec) > 0, "reconnect root snap must auto-reread visible expanded dir")

		// 7. Session switch clears tree state and discards late results from previous session
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect_value(t, len(v.shell.files_tree.expanded), 0)
		testing.expect_value(t, len(v.shell.files_tree.dirs), 0)
		late_ses1 := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/a","entries":[{"name":"from_ses1.odin","path":"/repo/a/from_ses1.odin","kind":"file"}]}}`, cid_rec)
		view_handle_transport_frame(v, transmute([]u8)late_ses1, true)
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect_value(t, len(v.shell.files_tree.dirs), 0)
	}
}

// ============================================================================
// A6: Breadcrumbs (with/without reach, narrow left ellipsis) & PathMenu
//     (items, actions, disabled state, keyboard navigation, auto-close)
// ============================================================================

@(test)
test_s7a_a6_breadcrumbs_and_path_menu_both_platforms :: proc(t: ^testing.T) {
	platforms := []proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs := s7a_setup_files_view(plat, .En, 1280.0, 800.0)
		defer s7a_teardown(eng, v, hs)
		t_now: f64 = 2.0

		// 1. With `reach`: snap without home/access/reach, then replace_tree delivers home + access:"read" + reach
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/Projects/pi-roam-odin","entries":[{"name":"odin","path":"/Users/dev/Projects/pi-roam-odin/odin","kind":"dir"}]}}`)
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/Projects/pi-roam-odin","home":"/Users/dev","access":"read","reach":["/Users/dev/Projects","/Users/dev/Projects/pi-roam-odin"],"entries":[{"name":"odin","path":"/Users/dev/Projects/pi-roam-odin/odin","kind":"dir"}]}]}`)
		_ = view_render_frame(v, t_now); t_now += 0.1

		// Open PathMenu by clicking Parent folders button
		pmr, pmok := s7a_find_box_by_aria(v, "Parent folders")
		testing.expect(t, pmok, "Parent folders trigger button must exist")
		s7a_click(v, (pmr.x0 + pmr.x1) * 0.5, (pmr.y0 + pmr.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, v.shell.dropdown.open && v.shell.dropdown.kind == .Files_Path, "PathMenu must open")

		// Check ancestor list stops at reach `/Users/dev/Projects` (NOT `/Users/dev`, `/Users`, `/`)
		has_root_slash := false
		has_reach_proj := false
		working_disabled := false
		has_show_hidden := false
		has_upload := false
		for opt in v.shell.dropdown.options {
			if opt.action.arg_str == "/" do has_root_slash = true
			if opt.action.arg_str == "/Users/dev/Projects" do has_reach_proj = true
			if opt.label == "Working folder" do working_disabled = opt.is_disabled
			if opt.label == "Show hidden files" do has_show_hidden = true
			if strings.contains(opt.label, "Upload") do has_upload = true
		}
		testing.expect(t, has_reach_proj, "PathMenu must include outermost reach folder")
		testing.expect(t, !has_root_slash, "PathMenu must stop at reach and NOT list `/`")
		testing.expect(t, working_disabled, "Working folder item must be disabled when already at working folder")
		testing.expect(t, has_show_hidden, "PathMenu must include Show hidden files")
		testing.expect(t, !has_upload, "Upload here must NOT appear in S7-A")

		// Keyboard navigation: Down moves to `/Users/dev/Projects`, Enter navigates to it!
		testing.expect(t, s7a_press_key(v, plat, .Down), "Down arrow must move PathMenu highlight")
		testing.expect(t, s7a_press_key(v, plat, .Enter), "Enter must activate highlighted PathMenu item")
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, !v.shell.dropdown.open, "PathMenu must close after Enter")
		testing.expect_value(t, v.shell.files_browse_path, "/Users/dev/Projects")

		// Deliver snap for `/Users/dev/Projects`, then replace_tree with `access: "use"` -> full ancestors up to `/` appear & Working folder is enabled!
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/Projects","entries":[{"name":"pi-roam-odin","path":"/Users/dev/Projects/pi-roam-odin","kind":"dir"}]}}`)
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/Projects","home":"/Users/dev","access":"use","entries":[{"name":"pi-roam-odin","path":"/Users/dev/Projects/pi-roam-odin","kind":"dir"}]}]}`)
		_ = view_render_frame(v, t_now); t_now += 0.1

		pmr2, _ := s7a_find_box_by_aria(v, "Parent folders")
		s7a_click(v, (pmr2.x0 + pmr2.x1) * 0.5, (pmr2.y0 + pmr2.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		has_root_slash = false
		working_disabled = true
		for opt in v.shell.dropdown.options {
			if opt.action.arg_str == "/" do has_root_slash = true
			if opt.label == "Working folder" do working_disabled = opt.is_disabled
		}
		testing.expect(t, has_root_slash, "Without reach, PathMenu must allow navigating all the way up to `/`")
		testing.expect(t, !working_disabled, "Working folder item must be enabled when browsed away from working dir")

		// Click "Show hidden files" -> toggles hidden & closes; re-open shows "Hide hidden files"
		sh_r, sh_ok := s7a_find_box_by_text(v, "Show hidden files")
		testing.expect(t, sh_ok, "Show hidden files menu item must be rendered")
		s7a_click(v, (sh_r.x0 + sh_r.x1) * 0.5, (sh_r.y0 + sh_r.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, v.shell.files_show_hidden, "clicking Show hidden files must enable hidden files")

		pmr3, _ := s7a_find_box_by_aria(v, "Parent folders")
		s7a_click(v, (pmr3.x0 + pmr3.x1) * 0.5, (pmr3.y0 + pmr3.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, s7a_has_text(v, "Hide hidden files"), "when hidden files are shown, item label must say Hide hidden files")

		// Click "Working folder" -> returns browse_path to ""
		wf_r, wf_ok := s7a_find_box_by_text(v, "Working folder")
		testing.expect(t, wf_ok, "Working folder item must be rendered")
		s7a_click(v, (wf_r.x0 + wf_r.x1) * 0.5, (wf_r.y0 + wf_r.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect_value(t, v.shell.files_browse_path, "")

		// Esc closes PathMenu; pane hide / disconnect / session switch also close PathMenu
		pmr4, _ := s7a_find_box_by_aria(v, "Parent folders")
		s7a_click(v, (pmr4.x0 + pmr4.x1) * 0.5, (pmr4.y0 + pmr4.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, v.shell.dropdown.open, "PathMenu open before Esc")
		_ = s7a_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.dropdown.open, "Esc must close PathMenu")

		// Re-open, then hide Files pane (switch tab to Changes) -> PathMenu must auto-close
		s7a_click(v, (pmr4.x0 + pmr4.x1) * 0.5, (pmr4.y0 + pmr4.y1) * 0.5, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, v.shell.dropdown.open, "PathMenu open before pane hide")
		v.shell.panes.groups[1].active_tab = .Changes
		v.dirty = true
		_ = view_render_frame(v, t_now); t_now += 0.1
		testing.expect(t, !v.shell.dropdown.open, "hiding Files pane must close PathMenu")

		// 2. Narrow pane left-side `…` ellipsis: deep path drops left crumbs first while keeping last crumb visible
		v.shell.panes.groups[1].active_tab = .Files
		view_resize(v, 520.0, 600.0, 1.0)
		v.shell.panes.split_count = 1
		v.shell.panes.groups[0].active_tab = .Files
		v.shell.panes.active_group = 0
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/Users/dev/very-long-workspace-folder/alpha-subsystem/beta-module/gamma-components/final-target-dir","entries":[]}}`)
		s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/Users/dev/very-long-workspace-folder/alpha-subsystem/beta-module/gamma-components/final-target-dir","home":"/Users/dev","access":"use","entries":[]}]}`)
		_ = view_render_frame(v, t_now); t_now += 0.1
		_ = view_render_frame(v, t_now); t_now += 0.1 // 2nd frame uses measured bc_nav.rect
		testing.expect(t, s7a_has_text(v, "…"), "narrow pane with deep breadcrumbs must show left-side ellipsis `…`")
		testing.expect(t, s7a_has_text(v, "final-target-dir"), "last breadcrumb segment must always remain visible")
	}
}

// ============================================================================
// A7: Symlinks (`files.info` dir/file/error+retry, latest wins, session switch)
//     & Refresh re-reading open file preserving scroll + Italic muted viewer header
// ============================================================================

@(test)
test_s7a_a7_links_refresh_and_viewer_header :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS)
	defer s7a_teardown(eng, v, hs)
	t_now: f64 = 2.0

	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"to-dir","path":"/repo/to-dir","kind":"file","link":true},{"name":"to-file","path":"/repo/to-file","kind":"file","link":true},{"name":"broken-link","path":"/repo/broken-link","kind":"file","link":true},{"name":"app.odin","path":"/repo/app.odin","kind":"file","size":120}]}}`)
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"ops","subId":"$SUB","ops":[{"op":"replace_tree","path":"/repo","home":"/Users/dev","access":"use","entries":[{"name":"to-dir","path":"/repo/to-dir","kind":"file","link":true},{"name":"to-file","path":"/repo/to-file","kind":"file","link":true},{"name":"broken-link","path":"/repo/broken-link","kind":"file","link":true},{"name":"app.odin","path":"/repo/app.odin","kind":"file","size":120}]}]}`)
	_ = view_render_frame(v, t_now); t_now += 0.1

	// 1. Symlink rows must use `.Link` icon
	found_link_icon := false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.icon == .Link {
			found_link_icon = true
			break
		}
	}
	testing.expect(t, found_link_icon, "symlink entries must render with .Link icon")

	// 2. Click `to-dir` then immediately click `to-file` -> latest click wins; late `to-dir` reply discarded!
	dr, dok := s7a_find_box_by_text(v, "to-dir")
	testing.expect(t, dok, "to-dir link row rendered")
	s7a_click(v, (dr.x0 + dr.x1) * 0.5, (dr.y0 + dr.y1) * 0.5, t_now); t_now += 0.1
	_ = view_render_frame(v, t_now); t_now += 0.1
	cid_dir, idx_dir := s7a_find_call_id(hs, "files.info", "/repo/to-dir")
	testing.expect(t, idx_dir >= 0, "clicking link must send files.info")

	fr, fok := s7a_find_box_by_text(v, "to-file")
	testing.expect(t, fok, "to-file link row rendered")
	s7a_click(v, (fr.x0 + fr.x1) * 0.5, (fr.y0 + fr.y1) * 0.5, t_now); t_now += 0.1
	_ = view_render_frame(v, t_now); t_now += 0.1
	cid_file, idx_file := s7a_find_call_id(hs, "files.info", "/repo/to-file", idx_dir + 1)
	testing.expect(t, idx_file > idx_dir, "clicking second link must send new files.info")

	// Late reply for `to-dir` arrives -> MUST NOT change browse path!
	late_dir_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/real-dir","kind":"dir"}}`, cid_dir)
	view_handle_transport_frame(v, transmute([]u8)late_dir_res, true)
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect_value(t, v.shell.files_browse_path, "")

	// Reply for `to-file` arrives -> sends `files.read` for resolved target `/repo/real-target.odin`
	file_info_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/real-target.odin","kind":"file"}}`, cid_file)
	view_handle_transport_frame(v, transmute([]u8)file_info_res, true)
	_ = view_render_frame(v, t_now); t_now += 0.1
	cid_read, idx_read := s7a_find_call_id(hs, "files.read", "/repo/real-target.odin")
	testing.expect(t, idx_read >= 0, "file symlink resolution must request files.read on resolved path")

	// Deliver file content -> check italic muted filename header (`real-target.odin`), full path in aria.label, NO language pill!
	read_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/real-target.odin","language":"odin","binary":false,"size":64,"content":"package main\n// line 2\n// line 3\n"}}`, cid_read)
	view_handle_transport_frame(v, transmute([]u8)read_res, true)
	_ = view_render_frame(v, t_now); t_now += 0.1

	found_italic_hdr := false
	found_lang_pill := false
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == "real-target.odin" && b.style.font.is_italic && b.aria.label == "/repo/real-target.odin" {
			found_italic_hdr = true
		}
		if b.text == "odin" {
			found_lang_pill = true
		}
	}
	testing.expect(t, found_italic_hdr, "viewer header must show italic filename with full path in aria.label")
	testing.expect(t, !found_lang_pill, "viewer header must NOT render a language pill")

	// 3. Refresh re-reads open file while keeping old content & open_file_rev unchanged when content matches!
	rev_before := v.store.open_file_rev
	sends_before_ref := len(hs.transport_sends)
	ui.shell_refresh_files_pane(&v.shell, &v.store)
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect(t, v.store.open_file_status == .Ready && len(v.store.open_file_content) > 0, "refresh must keep old file content on screen while re-reading")
	cid_ref_read, idx_ref_read := s7a_find_call_id(hs, "files.read", "/repo/real-target.odin", sends_before_ref)
	testing.expect(t, idx_ref_read >= sends_before_ref, "refresh must re-read open file")
	same_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/real-target.odin","language":"odin","binary":false,"size":64,"content":"package main\n// line 2\n// line 3\n"}}`, cid_ref_read)
	view_handle_transport_frame(v, transmute([]u8)same_res, true)
	testing.expect_value(t, v.store.open_file_rev, rev_before)

	// 4. Broken link -> error in right pane + Retry button re-calls `files.info`
	br, bok := s7a_find_box_by_text(v, "broken-link")
	testing.expect(t, bok, "broken-link row rendered")
	s7a_click(v, (br.x0 + br.x1) * 0.5, (br.y0 + br.y1) * 0.5, t_now); t_now += 0.1
	_ = view_render_frame(v, t_now); t_now += 0.1
	cid_brk1, idx_brk1 := s7a_find_call_id(hs, "files.info", "/repo/broken-link")
	brk_err := tjson_id(`{"kind":"error","callId":"%s","code":"not_found","message":"ENOENT: broken symlink"}`, cid_brk1)
	view_handle_transport_frame(v, transmute([]u8)brk_err, true)
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect(t, v.shell.files_tree.link_failed, "broken link must set link_failed")
	testing.expect(t, s7a_has_text(v, "ENOENT: broken symlink"), "broken link error reason must display in viewer")
	rbtn, rbtn_ok := s7a_find_box_by_text(v, "Retry")
	testing.expect(t, rbtn_ok, "broken link error view must show Retry button")
	s7a_click(v, (rbtn.x0 + rbtn.x1) * 0.5, (rbtn.y0 + rbtn.y1) * 0.5, t_now); t_now += 0.1
	_ = view_render_frame(v, t_now); t_now += 0.1
	cid_brk2, idx_brk2 := s7a_find_call_id(hs, "files.info", "/repo/broken-link", idx_brk1 + 1)
	testing.expect(t, idx_brk2 > idx_brk1 && len(cid_brk2) > 0, "Retry must re-call files.info for broken link")

	// Resolving to a directory navigates browse path to that resolved directory!
	dir_ok_res := tjson_id(`{"kind":"result","callId":"%s","data":{"path":"/repo/resolved-dir","kind":"dir"}}`, cid_brk2)
	view_handle_transport_frame(v, transmute([]u8)dir_ok_res, true)
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect_value(t, v.shell.files_browse_path, "/repo/resolved-dir")
	testing.expect(t, !v.shell.files_tree.link_failed, "successful dir link must clear link_failed")
}

// ============================================================================
// Shared Real-Pi Fixtures from A3 (files.tree.live, files.list, git.status.live, git.patch)
// ============================================================================

@(test)
test_s7a_shared_live_fixtures_parse :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS)
	defer s7a_teardown(eng, v, hs)

	// 1. Parse `files.tree.live.json` (`ops` frame with `replace_tree`, `home`, `reach`, `link:true`) through full engine path
	ft_sub := proto.store_topic_sub_id(&v.store, .Files_Tree)
	// First put files.tree in Ready state with initial snap, then apply raw live `replace_tree` ops fixture
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/home/ann/work","entries":[]}}`)
	ft_frame, _ := strings.replace(LIVE_FILES_TREE_FIXTURE, `"subId": "s8"`, fmt.tprintf(`"subId": "%s"`, ft_sub), 1, context.temp_allocator)
	testing.expect(t, strings.contains(ft_frame, ft_sub), "files.tree.live fixture must target active subId")
	view_handle_transport_frame(v, transmute([]u8)ft_frame, true)
	testing.expect(t, len(v.store.files_entries) > 0, "files.tree.live fixture must yield entries")
	testing.expect_value(t, v.store.files_home, "/home/ann")
	testing.expect(t, len(v.store.files_reach) >= 2, "files.tree.live fixture must populate files_reach")
	has_live_link := false
	for fe in v.store.files_entries {
		if fe.link do has_live_link = true
	}
	testing.expect(t, has_live_link, "files.tree.live fixture must contain at least one link:true entry")

	// 2. Parse `files.list.json` via real Pending_Call dispatch through full engine + Files_Tree_State
	fl_path := "/home/ann/work/sub"
	ui.files_tree_toggle_dir(&v.shell, &v.store, fl_path)
	flush_shell_effects(v)
	fl_cid, fl_idx := s7a_find_call_id(hs, "files.list", fl_path)
	testing.expect(t, fl_idx >= 0 && len(fl_cid) > 0, "toggling fixture dir must send files.list")
	fl_frame, _ := strings.replace(LIVE_FILES_LIST_FIXTURE, `"callId": "c1"`, fmt.tprintf(`"callId": "%s"`, fl_cid), 1, context.temp_allocator)
	testing.expect(t, strings.contains(fl_frame, fl_cid), "files.list fixture must target active callId")
	view_handle_transport_frame(v, transmute([]u8)fl_frame, true)
	dc, has_dc := v.shell.files_tree.dirs[fl_path]
	testing.expect(t, has_dc && len(dc.entries) == 2, "files.list.json live fixture must populate 2 entries")
	has_sub_link := false
	for e in dc.entries {
		if e.name == "sub_link" && e.link do has_sub_link = true
	}
	testing.expect(t, has_sub_link, "files.list.json live fixture must preserve link:true on sub_link")

	// 3. Parse `git.status.live.json` (contains S7-A §2.8 unknown fields: rev, scope, machine, root, range, commits, previous)
	v.shell.panes.groups[1].active_tab = .Changes
	v.dirty = true
	_ = view_render_frame(v, 2.0)
	gs_sub := proto.store_topic_sub_id(&v.store, .Git_Status)
	gs_frame, _ := strings.replace(LIVE_GIT_STATUS_FIXTURE, `"subId": "s4"`, fmt.tprintf(`"subId": "%s"`, gs_sub), 1, context.temp_allocator)
	testing.expect(t, strings.contains(gs_frame, gs_sub), "git.status.live fixture must target active subId")
	view_handle_transport_frame(v, transmute([]u8)gs_frame, true)
	testing.expect(t, len(v.store.git_changed_files) > 0, "Odin must parse git.status.live.json cleanly despite unknown §2.8 fields")
	testing.expect(t, len(v.store.git_branch) > 0, "git_branch must be populated from live fixture")

	// 4. Verify `git.patch.json` is valid JSON with real rename patch data (`data.text`)
	gp_val, gp_err := json.parse_string(LIVE_GIT_PATCH_FIXTURE)
	testing.expect_value(t, gp_err, json.Error.None)
	defer json.destroy_value(gp_val)
	gp_data := gp_val.(json.Object)["data"].(json.Object)
	gp_text := gp_data["text"].(json.String)
	testing.expect(t, strings.contains(gp_text, "rename from ") && strings.contains(gp_text, "rename to "), "git.patch.json live fixture must carry real rename patch")
}

// ============================================================================
// A9 Stress: 5 dirs x 2000 items = 10,000 rows all expanded ->
//            bounded box count, scrollable to last row, 0 idle frames over 1s, 0 leaks
// ============================================================================

@(test)
test_s7a_a9_stress_10k_rows_and_zero_idle :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS)
	defer s7a_teardown(eng, v, hs)
	t_now: f64 = 2.0

	// Root with 5 directories
	s7a_send_sub_snap(v, .Files_Tree, `{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"/big","entries":[{"name":"d0","path":"/big/d0","kind":"dir"},{"name":"d1","path":"/big/d1","kind":"dir"},{"name":"d2","path":"/big/d2","kind":"dir"},{"name":"d3","path":"/big/d3","kind":"dir"},{"name":"d4","path":"/big/d4","kind":"dir"}]}}`)
	_ = view_render_frame(v, t_now); t_now += 0.1

	// Expand all 5 dirs and populate 2000 files each (total = 5 + 10,000 = 10,005 flat rows)
	for d in 0 ..< 5 {
		dpath := fmt.tprintf("/big/d%d", d)
		ui.files_tree_toggle_dir(&v.shell, &v.store, dpath)
		flush_shell_effects(v)
		cid, idx := s7a_find_call_id(hs, "files.list", dpath)
		testing.expect(t, idx >= 0, "files.list call must exist for stress dir")

		entries := make([]proto.File_Entry, 2000)
		defer {
			for &e in entries {
				delete(e.name)
				delete(e.path)
				delete(e.kind)
			}
			delete(entries)
		}
		for i in 0 ..< 2000 {
			entries[i] = proto.File_Entry{
				name = fmt.aprintf("f_%d_%04d.odin", d, i),
				path = fmt.aprintf("/big/d%d/f_%d_%04d.odin", d, d, i),
				kind = strings.clone("file"),
				size = 128,
			}
		}
		ui.files_tree_handle_list_result(&v.shell, &v.store, cid, "ses_1", dpath, false, true, 2000, entries)
	}

	v.dirty = true
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect_value(t, len(v.shell.files_tree.flat_rows), 10005)

	// 1. Bounded widget count: even with 10,005 rows, touched boxes this frame must stay small (< 400)
	touched := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index do touched += 1
	}
	testing.expect(t, touched < 400, fmt.tprintf("virtualized tree must cap boxes per frame, got %d", touched))

	// 2. Scroll all the way to the very last row (`f_4_1999.odin`) and verify it renders!
	tree_box: ^ui.UI_Box = nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if (.Scroll_Y in b.flags) && ui.rect_w(b.rect) > 190.0 && ui.rect_w(b.rect) < 205.0 {
			tree_box = b
			break
		}
	}
	testing.expect(t, tree_box != nil, "tree scroll container must exist")
	if tree_box == nil do return
	max_scroll := max(0.0, tree_box.view_bounds.y - ui.rect_h(tree_box.rect))
	tree_box.scroll.y = max_scroll
	tree_box.scroll_target.y = max_scroll
	v.dirty = true
	_ = view_render_frame(v, t_now); t_now += 0.1
	v.dirty = true
	_ = view_render_frame(v, t_now); t_now += 0.1
	testing.expect(t, s7a_has_text(v, "f_4_1999.odin"), "scrolling to bottom of 10,005 rows must render the very last row")

	// 3. Zero frames requested over 1 second at rest & zero flat recomputations on idle!
	for _ in 0 ..< 10 {
		if !pi_odin_view_frame(v, t_now) do break
		t_now += 0.05
	}
	req_before := hs.request_frame_count
	recomp_before := v.shell.files_tree.flat_recompute_cnt
	for step in 1 ..= 60 {
		rendered := pi_odin_view_frame(v, t_now + f64(step) * (1.0 / 60.0))
		testing.expect(t, !rendered, "must render 0 frames while settled over 1s at rest")
	}
	testing.expect_value(t, hs.request_frame_count, req_before)
	testing.expect_value(t, v.shell.files_tree.flat_recompute_cnt, recomp_before)
}

// ============================================================================
// A9 Fuzz: 3,000 deterministic random steps -> flat_rows always equals
//          a fresh reference recomputation from current state, zero leaks
// ============================================================================

@(private)
s7a_ref_flatten :: proc(
	out: ^[dynamic]string,
	ft: ^ui.Files_Tree_State,
	dir_path: string,
	entries: []proto.File_Entry,
	has_total: bool,
	total: int,
	depth: int,
) {
	if depth > 16 do return
	for fe in entries {
		is_dir := fe.kind == "dir" || fe.kind == "directory"
		is_exp := is_dir && (fe.path in ft.expanded)
		append(out, fmt.tprintf("E|%d|%s|%v|%v", depth, fe.path, is_dir, is_exp))
		if is_exp {
			dc, has_dc := &ft.dirs[fe.path]
			if !has_dc || dc.status == .Loading || dc.status == .Idle {
				if has_dc && dc.has_loaded {
					if len(dc.entries) == 0 {
						append(out, fmt.tprintf("EM|%d|%s", depth + 1, fe.path))
					} else {
						s7a_ref_flatten(out, ft, fe.path, dc.entries[:], dc.has_total, dc.total, depth + 1)
					}
				} else {
					append(out, fmt.tprintf("L|%d|%s", depth + 1, fe.path))
				}
			} else if dc.status == .Failed {
				append(out, fmt.tprintf("F|%d|%s|%s", depth + 1, fe.path, dc.error_msg))
			} else {
				if len(dc.entries) == 0 {
					append(out, fmt.tprintf("EM|%d|%s", depth + 1, fe.path))
				} else {
					s7a_ref_flatten(out, ft, fe.path, dc.entries[:], dc.has_total, dc.total, depth + 1)
				}
			}
		}
	}
	if has_total && total > len(entries) {
		append(out, fmt.tprintf("M|%d|%s|%d", depth, dir_path, total - len(entries)))
	}
}

@(test)
test_s7a_a9_fuzz_3000_steps :: proc(t: ^testing.T) {
	eng, v, hs := s7a_setup_files_view(.MacOS)
	defer s7a_teardown(eng, v, hs)

	rng_state := rand.create(0x57A_F022_2026)
	rng := rand.default_random_generator(&rng_state)
	Pending_List :: struct {
		cid:     string,
		session: string,
		path:    string,
		hidden:  bool,
	}
	pending := make([dynamic]Pending_List)
	defer {
		for p in pending {
			delete(p.cid)
			delete(p.session)
			delete(p.path)
		}
		delete(pending)
	}

	roots := []string{"/repo", "/repo/a", "/repo/b"}
	all_dirs := []string{"/repo/a", "/repo/b", "/repo/a/sub1", "/repo/a/sub2", "/repo/b/sub1"}

	send_root_snap :: proc(v: ^View, root_path: string, hidden: bool) {
		entries_json := ""
		if root_path == "/repo" {
			if hidden {
				entries_json = `[{"name":".git","path":"/repo/.git","kind":"dir"},{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"r.md","path":"/repo/r.md","kind":"file"}]`
			} else {
				entries_json = `[{"name":"a","path":"/repo/a","kind":"dir"},{"name":"b","path":"/repo/b","kind":"dir"},{"name":"r.md","path":"/repo/r.md","kind":"file"}]`
			}
		} else if root_path == "/repo/a" {
			entries_json = `[{"name":"sub1","path":"/repo/a/sub1","kind":"dir"},{"name":"sub2","path":"/repo/a/sub2","kind":"dir"},{"name":"x.odin","path":"/repo/a/x.odin","kind":"file"}]`
		} else {
			entries_json = `[{"name":"sub1","path":"/repo/b/sub1","kind":"dir"},{"name":"y.odin","path":"/repo/b/y.odin","kind":"file"}]`
		}
		s7a_send_sub_snap(v, .Files_Tree, fmt.tprintf(`{"kind":"snap","subId":"$SUB","topic":"files.tree","data":{"session":"ses_1","path":"%s","total":5,"entries":%s}}`, root_path, entries_json))
	}

	capture_new_calls :: proc(hs: ^Mock_Host_State, from_idx: ^int, pending: ^[dynamic]Pending_List) {
		for i := from_idx^; i < len(hs.transport_sends); i += 1 {
			msg := hs.transport_sends[i]
			if !strings.contains(msg, `"method":"files.list"`) do continue
			val, err := json.parse_string(msg)
			if err != .None do continue
			defer json.destroy_value(val)
			obj := val.(json.Object)
			cid, ok1 := obj["callId"].(json.String)
			params, ok2 := obj["params"].(json.Object)
			if !ok1 || !ok2 do continue
			sess, _ := params["session"].(json.String)
			path, _ := params["path"].(json.String)
			hid, _ := params["hidden"].(json.Boolean)
			append(pending, Pending_List{
				cid     = strings.clone(cid),
				session = strings.clone(sess),
				path    = strings.clone(path),
				hidden  = bool(hid),
			})
		}
		from_idx^ = len(hs.transport_sends)
	}

	send_root_snap(v, "/repo", false)
	send_cursor := len(hs.transport_sends)

	for step in 0 ..< 3000 {
		free_all(context.temp_allocator)
		op := rand.int_max(7, rng)
		switch op {
		case 0: // Toggle random dir (expand or collapse)
			d := all_dirs[rand.int_max(len(all_dirs), rng)]
			ui.files_tree_toggle_dir(&v.shell, &v.store, d)
			flush_shell_effects(v)
			capture_new_calls(hs, &send_cursor, &pending)

		case 1: // Change root
			nr := roots[rand.int_max(len(roots), rng)]
			ui.shell_set_files_browse_path(&v.shell, &v.store, nr == "/repo" ? "" : nr)
			sync_subscriptions(v)
			send_root_snap(v, nr, v.shell.files_show_hidden)
			flush_shell_effects(v)
			capture_new_calls(hs, &send_cursor, &pending)

		case 2: // Toggle hidden files
			ui.shell_toggle_files_hidden(&v.shell, &v.store)
			sync_subscriptions(v)
			cur_r := len(v.store.files_path) > 0 ? v.store.files_path : "/repo"
			send_root_snap(v, cur_r, v.shell.files_show_hidden)
			flush_shell_effects(v)
			capture_new_calls(hs, &send_cursor, &pending)

		case 3, 4: // Deliver out-of-order files.list result or error
			if len(pending) > 0 {
				pi := rand.int_max(len(pending), rng)
				p := pending[pi]
				ordered_remove(&pending, pi)
				if rand.int_max(4, rng) == 0 {
					err_frame := fmt.tprintf(`{"kind":"error","callId":"%s","code":"forbidden","message":"err_%d"}`, p.cid, step)
					view_handle_transport_frame(v, transmute([]u8)err_frame, true)
				} else {
					body := ""
					if p.path == "/repo/a" {
						body = `{"path":"/repo/a","total":4,"entries":[{"name":"sub1","path":"/repo/a/sub1","kind":"dir"},{"name":"sub2","path":"/repo/a/sub2","kind":"dir"}]}`
					} else if p.path == "/repo/b" {
						body = `{"path":"/repo/b","total":1,"entries":[{"name":"sub1","path":"/repo/b/sub1","kind":"dir"}]}`
					} else if rand.int_max(2, rng) == 0 {
						body = fmt.tprintf(`{"path":"%s","total":0,"entries":[]}`, p.path)
					} else {
						body = fmt.tprintf(`{"path":"%s","total":2,"entries":[{"name":"f.odin","path":"%s/f.odin","kind":"file"}]}`, p.path, p.path)
					}
					res_frame := fmt.tprintf(`{"kind":"result","callId":"%s","data":%s}`, p.cid, body)
					view_handle_transport_frame(v, transmute([]u8)res_frame, true)
				}
				delete(p.cid)
				delete(p.session)
				delete(p.path)
			}

		case 5: // Disconnect & reconnect
			if rand.int_max(4, rng) == 0 {
				view_handle_transport_closed(v, 1006)
				for _, dc in v.shell.files_tree.dirs {
					testing.expect(t, dc.status != .Loading, "fuzz: disconnect must never leave Loading dir")
				}
				view_handle_transport_open(v)
				hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Demo","rootWorkspace":"ws_root"}`
				view_handle_transport_frame(v, transmute([]u8)hello, true)
				sync_subscriptions(v)
				cur_r := len(v.shell.files_browse_path) > 0 ? v.shell.files_browse_path : "/repo"
				send_root_snap(v, cur_r, v.shell.files_show_hidden)
				flush_shell_effects(v)
				capture_new_calls(hs, &send_cursor, &pending)
			}

		case 6: // Refresh root snapshot
			cur_r := len(v.store.files_path) > 0 ? v.store.files_path : "/repo"
			send_root_snap(v, cur_r, v.shell.files_show_hidden)
			flush_shell_effects(v)
			capture_new_calls(hs, &send_cursor, &pending)
		}

		// Sync cached flat_rows and verify it matches a fresh reference computation 100%
		ui.files_tree_sync_flat(&v.shell.files_tree, &v.store)
		ref := make([dynamic]string, 0, len(v.shell.files_tree.flat_rows), context.temp_allocator)
		s7a_ref_flatten(&ref, &v.shell.files_tree, v.store.files_path, v.store.files_entries[:], v.store.files_has_total, v.store.files_total, 0)

		if len(ref) != len(v.shell.files_tree.flat_rows) {
			testing.fail_now(t, fmt.tprintf("step %d: flat_rows len %d != ref len %d", step, len(v.shell.files_tree.flat_rows), len(ref)))
		}
		for r, ri in v.shell.files_tree.flat_rows {
			actual := ""
			switch r.kind {
			case .Entry:       actual = fmt.tprintf("E|%d|%s|%v|%v", r.depth, r.path, r.is_dir, r.is_expanded)
			case .Loading:     actual = fmt.tprintf("L|%d|%s", r.depth, r.path)
			case .Empty:       actual = fmt.tprintf("EM|%d|%s", r.depth, r.path)
			case .Failed:      actual = fmt.tprintf("F|%d|%s|%s", r.depth, r.path, r.error_msg)
			case .More_Hidden: actual = fmt.tprintf("M|%d|%s|%d", r.depth, r.path, r.remaining)
			}
			if actual != ref[ri] {
				testing.fail_now(t, fmt.tprintf("step %d row %d: got %s, want %s", step, ri, actual, ref[ri]))
			}
		}

		// Cap pending queue size so memory stays tiny over 3000 steps
		for len(pending) > 64 {
			p := pending[0]
			ordered_remove(&pending, 0)
			delete(p.cid)
			delete(p.session)
			delete(p.path)
		}
	}
}
