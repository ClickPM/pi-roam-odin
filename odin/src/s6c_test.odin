package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:math/rand"
import "core:strings"
import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// S6-C Verification Suite (C1, C2, C4 shared fixtures, C5–C8, C10):
// - C1: 64dp bottom fade leaves 1dp for pane left border (single & split panes, dark & light)
// - C2: Cache hit rate and Cost export `.Static` nodes into the real A11y tree
// - C4: Shared cross-end fixtures (`files.search.json`, `transcript.entries.mentions.json`)
// - C5: Boundaries, longest match, CJK/emoji, UTF-16 send offsets, edit/undo recovery, 100-item cap,
//       atomic Backspace/Delete, idle zero-recompute, and 5000-step random edit fuzz
// - C6: `@` & full-width `＠` trigger, non-blocking popup, IME guard, out-of-order / cancelled / wrong-session
//       results, disconnect, blocking overlay close, pending Enter/Tab while loading, empty/partial/error Enter send,
//       Esc closes popup without stopping busy run, and 0 idle frames
// - C7: `@` button placement, spacing, disabled when disconnected; mention persistence across put-back
// - C8: Unread mentions warning line below user bubble (en & zh-Hans) + off-screen placeholder height parity

FILES_SEARCH_FIXTURE     :: #load("../../plugin/test/fixtures/files.search.json", string)
MENTIONS_ENTRIES_FIXTURE :: #load("../../plugin/test/fixtures/transcript.entries.mentions.json", string)

@(private)
s6c_setup_coding_view :: proc(platform: proto.Platform_Kind = .MacOS, lang: ui.Language_Pref = .En) -> (eng: ^Engine, v: ^View, hs: ^Mock_Host_State, tr_sub: string, dk_sub: string) {
	hs = new(Mock_Host_State)
	cb := make_mock_callbacks(hs)
	eng = engine_create(cb)
	v = view_create(eng, Surface_Desc{struct_size = size_of(Surface_Desc), width = 1280, height = 800, scale = 2.0})
	view_set_active(v, true)
	view_set_focus(v, true)
	view_set_language_pref(v, lang)
	plat_str := platform == .Windows ? "windows" : "macos"
	view_handle_page_message(v, tjson_id(`{"type":"host","platform":"%s","dark":true,"backdrop":"none"}`, plat_str))
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1"}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"Demo","rootWorkspace":"ws_root","userName":"Ann"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Main Session","run":"idle","updatedAt":1766563100000,"mainConversation":"1"},{"id":"ses_2","title":"Other Session","run":"idle","updatedAt":1766563000000,"mainConversation":"1"}]}}`, sess_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)

	tr_sub = strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	dk_sub = strings.clone(proto.store_topic_sub_id(&v.store, .Session_Dock), context.temp_allocator)
	tr_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[{"id":"e1","role":"assistant","text":"Hello!","createdAt":1766563100000}],"usage":{"contextTokens":124000,"cacheHitRate":0.97,"costUsd":0.42}}}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)tr_snap, true)

	v.dirty = true
	_ = view_render_frame(v, 1.0)
	return eng, v, hs, tr_sub, dk_sub
}

@(private)
s6c_teardown :: proc(eng: ^Engine, v: ^View, hs: ^Mock_Host_State) {
	view_destroy(v)
	engine_destroy(eng)
	mock_host_destroy(hs)
	free(hs)
}

@(private)
s6c_press_key :: proc(v: ^View, platform: proto.Platform_Kind, key: ui.Key_Id, mods: u32 = 0) -> bool {
	return view_handle_key(v, Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(platform, key),
		modifiers   = mods,
	})
}

@(private)
s6c_last_transport_method :: proc(hs: ^Mock_Host_State, method: string) -> (frame: string, found: bool) {
	needle := fmt.tprintf(`"method":"%s"`, method)
	for i := len(hs.transport_sends) - 1; i >= 0; i -= 1 {
		if strings.contains(hs.transport_sends[i], needle) {
			return hs.transport_sends[i], true
		}
	}
	return "", false
}

@(private)
s6c_count_transport_method :: proc(hs: ^Mock_Host_State, method: string) -> int {
	needle := fmt.tprintf(`"method":"%s"`, method)
	count := 0
	for s in hs.transport_sends {
		if strings.contains(s, needle) do count += 1
	}
	return count
}

@(private)
s6c_draw_list_contains_text :: proc(dl: ^ui.Draw_List, needle: string) -> bool {
	for cmd in dl.cmds {
		if cmd.kind == .Text {
			if strings.contains(ui.draw_list_text_slice(dl, cmd.text), needle) {
				return true
			}
		}
	}
	return false
}

@(test)
test_s6c_c1_c2_fade_left_border_and_usage_a11y :: proc(t: ^testing.T) {
	eng, v, hs, _, _ := s6c_setup_coding_view(.MacOS, .En)
	defer s6c_teardown(eng, v, hs)

	// C1: Single pane dark — fade leaves 1dp on left for pane border and 10dp on right for scrollbar.
	sb := v.shell.transcript_scroll_box
	fade := v.shell.transcript_fade_box
	testing.expect(t, sb != nil && fade != nil)
	if sb != nil && fade != nil {
		testing.expectf(t, abs((fade.rect.x0 - sb.rect.x0) - 1.0) < 0.01, "C1 single dark: expected left inset 1dp, got %.2f", fade.rect.x0 - sb.rect.x0)
		testing.expectf(t, abs((sb.rect.x1 - fade.rect.x1) - 10.0) < 0.01, "C1 single dark: expected right inset 10dp, got %.2f", sb.rect.x1 - fade.rect.x1)
	}

	// C1: Split pane light — both left-pane Chat and right-pane Chat leave 1dp on left.
	view_handle_page_message(v, `{"type":"theme","resolved":"light"}`)
	v.shell.panes.split_count = 2
	v.shell.panes.groups[0].active_tab = .Chat
	v.shell.panes.groups[1].active_tab = .Files
	v.dirty = true
	_ = view_render_frame(v, 1.2)
	sb = v.shell.transcript_scroll_box
	fade = v.shell.transcript_fade_box
	if sb != nil && fade != nil {
		testing.expectf(t, abs((fade.rect.x0 - sb.rect.x0) - 1.0) < 0.01, "C1 split left light: expected left inset 1dp, got %.2f", fade.rect.x0 - sb.rect.x0)
	}

	v.shell.panes.groups[0].active_tab = .Files
	v.shell.panes.groups[1].active_tab = .Chat
	v.shell.panes.active_group = 1
	v.dirty = true
	_ = view_render_frame(v, 1.3)
	sb = v.shell.transcript_scroll_box
	fade = v.shell.transcript_fade_box
	if sb != nil && fade != nil {
		testing.expectf(t, abs((fade.rect.x0 - sb.rect.x0) - 1.0) < 0.01, "C1 split right light: expected left inset 1dp, got %.2f", fade.rect.x0 - sb.rect.x0)
	}

	// C2: Exported A11y tree includes both Cache hit rate and Cost as `.Static` nodes.
	v.shell.panes.split_count = 1
	v.shell.panes.groups[0].active_tab = .Chat
	v.shell.panes.active_group = 0
	v.dirty = true
	_ = view_render_frame(v, 1.4)

	found_cache := false
	found_cost := false
	for node in v.a11y_tree.nodes {
		if node.role == .Static && strings.contains(node.name, "Cache hit rate: 97%") {
			found_cache = true
		}
		if node.role == .Static && strings.contains(node.name, "Cost of this conversation: $0.42") {
			found_cost = true
		}
	}
	testing.expect(t, found_cache, "C2: Cache hit rate must export into a11y tree with static role")
	testing.expect(t, found_cost, "C2: Cost must export into a11y tree with static role")

	// Also verify zh-Hans locale a11y names.
	view_set_language_pref(v, .Zh_Hans)
	v.dirty = true
	_ = view_render_frame(v, 1.5)
	found_cache_zh := false
	found_cost_zh := false
	for node in v.a11y_tree.nodes {
		if node.role == .Static && strings.contains(node.name, "缓存命中率：97%") {
			found_cache_zh = true
		}
		if node.role == .Static && strings.contains(node.name, "此对话的费用：$0.42") {
			found_cost_zh = true
		}
	}
	testing.expect(t, found_cache_zh, "C2 zh-Hans: Cache hit rate must export into a11y tree")
	testing.expect(t, found_cost_zh, "C2 zh-Hans: Cost must export into a11y tree")
}

@(test)
test_s6c_c4_shared_fixtures :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. files.search.json (shared with plugin live.test.ts)
	req := proto.build_call_files_search(&store, "ses_live", "")
	defer delete(req)
	testing.expect(t, strings.contains(req, `"callId":"c1"`))
	testing.expect(t, strings.contains(req, `"method":"files.search"`))

	ev := proto.parse_stream_frame(&store, transmute([]u8)string(FILES_SEARCH_FIXTURE), true)
	testing.expect_value(t, ev.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev.call_kind, proto.Pending_Call_Kind.Files_Search)
	testing.expect_value(t, len(ev.call_search_files), 3)
	if len(ev.call_search_files) == 3 {
		testing.expect_value(t, ev.call_search_files[0].label, "src/")
		testing.expect_value(t, ev.call_search_files[0].machine, "mach_live")
		testing.expect_value(t, ev.call_search_files[0].path, "/work/src")
		testing.expect_value(t, ev.call_search_files[0].is_dir, true)
		testing.expect_value(t, ev.call_search_files[1].label, "gone.txt")
		testing.expect_value(t, ev.call_search_files[1].is_dir, false)
		testing.expect_value(t, ev.call_search_files[2].label, "notes.txt")
		testing.expect_value(t, ev.call_search_files[2].path, "/work/notes.txt")
	}

	// 2. transcript.entries.mentions.json (shared with plugin live.test.ts)
	store.next_sub_num = 2
	sub_req := proto.build_sub_transcript(&store, "ses_live", "1")
	defer delete(sub_req)
	ev2 := proto.parse_stream_frame(&store, transmute([]u8)string(MENTIONS_ENTRIES_FIXTURE), true)
	testing.expect_value(t, ev2.kind, proto.Stream_Event_Kind.Transcript_Updated)
	testing.expect_value(t, len(store.transcript_entries), 6)
	if len(store.transcript_entries) == 6 {
		testing.expect_value(t, len(store.transcript_entries[2].unread_mentions), 0)
		testing.expect_value(t, len(store.transcript_entries[4].unread_mentions), 1)
		if len(store.transcript_entries[4].unread_mentions) == 1 {
			testing.expect_value(t, store.transcript_entries[4].unread_mentions[0], "gone.txt")
		}
	}
}

@(test)
test_s6c_c5_matching_rules_utf16_atomic_delete_and_fuzz :: proc(t: ^testing.T) {
	// 1. Table-driven boundary & longest-match tests.
	sm: ui.Session_Mentions
	defer ui.session_mentions_destroy(&sm)
	ui.session_mentions_remember(&sm, "src/main", "m1", "/w/src/main")
	ui.session_mentions_remember(&sm, "src/main.odin", "m1", "/w/src/main.odin")
	ui.session_mentions_remember(&sm, "src/", "m1", "/w/src")
	ui.session_mentions_remember(&sm, "设计 文档/说明.md", "m1", "/w/设计 文档/说明.md")

	Case :: struct {
		text:  string,
		count: int,
		label: string,
	}
	cases := [?]Case{
		{"@src/main", 1, "src/main"},
		{" @src/main ", 1, "src/main"},
		{"(@src/main)", 1, "src/main"},
		{"查看@src/main。", 1, "src/main"},
		{"😀@src/main!", 1, "src/main"},
		{"❤️@src/main", 1, "src/main"},
		{"@src/main.", 1, "src/main"},
		{"@src/main. next", 1, "src/main"},
		{"@src/main.odin", 1, "src/main.odin"}, // longest match wins
		{"@src/main.txt", 0, ""},               // `.t` invalidates `@src/main`
		{"@src/main_2", 0, ""},                 // `_` invalidates
		{"@src/main-a", 0, ""},                 // `-` invalidates
		{"@src/main/x", 0, ""},                 // `/` invalidates
		{"@src/main\\x", 0, ""},                // `\` invalidates
		{"foo@src/main", 0, ""},                // ASCII letter before `@` invalidates
		{"1@src/main", 0, ""},                  // digit before `@` invalidates
		{"@src/foo.ts", 0, ""},                 // folder `@src/` followed by `f` must not match
		{"@src/ ok", 1, "src/"},                // folder followed by space matches
		{"看@设计 文档/说明.md。", 1, "设计 文档/说明.md"},
	}

	matches: [dynamic]ui.Mention_Match
	defer delete(matches)
	for tc in cases {
		ui.mention_find_matches(tc.text, sm.items[:], &matches)
		testing.expectf(t, len(matches) == tc.count, "C5 case %q: expected %d matches, got %d", tc.text, tc.count, len(matches))
		if tc.count == 1 && len(matches) == 1 {
			got_lbl := sm.items[matches[0].item_idx].label
			testing.expectf(t, got_lbl == tc.label, "C5 case %q: expected label %q, got %q", tc.text, tc.label, got_lbl)
		}
	}

	// Same label re-remembered -> latest wins; >100 remembered evicts oldest.
	ui.session_mentions_remember(&sm, "src/main", "m2", "/new/src/main")
	ui.mention_find_matches("@src/main", sm.items[:], &matches)
	testing.expect_value(t, len(matches), 1)
	if len(matches) == 1 {
		testing.expect_value(t, sm.items[matches[0].item_idx].machine, "m2")
		testing.expect_value(t, sm.items[matches[0].item_idx].path, "/new/src/main")
	}

	sm_cap: ui.Session_Mentions
	defer ui.session_mentions_destroy(&sm_cap)
	for i in 0 ..< 105 {
		lbl := fmt.tprintf("f%d.txt", i)
		ui.session_mentions_remember(&sm_cap, lbl, "m1", fmt.tprintf("/w/%s", lbl))
	}
	testing.expect_value(t, len(sm_cap.items), ui.MENTIONS_MAX)
	testing.expect_value(t, sm_cap.items[0].label, "f5.txt")

	// >100 occurrences in a single message: capped at 100 (101st+ stays plain text).
	sb_many: strings.Builder
	strings.builder_init(&sb_many)
	defer strings.builder_destroy(&sb_many)
	for i in 0 ..< 105 {
		if i > 0 do strings.write_byte(&sb_many, ' ')
		strings.write_string(&sb_many, "@f50.txt")
	}
	ui.mention_find_matches(strings.to_string(sb_many), sm_cap.items[:], &matches)
	testing.expect_value(t, len(matches), ui.MENTIONS_MAX)

	// 2. Live Composer edit -> break mention -> undo restores -> atomic Backspace/Delete -> UTF-16 send.
	eng, v, hs, _, _ := s6c_setup_coding_view(.MacOS, .En)
	defer s6c_teardown(eng, v, hs)

	ui.shell_remember_session_mention(&v.shell, "ses_1", "设计 文档/说明.md", "m1", "/w/设计 文档/说明.md")
	ui.shell_remember_session_mention(&v.shell, "ses_1", "src/main.odin", "m1", "/w/src/main.odin")

	view_insert_text(v, "  😀 @设计 文档/说明.md 和 @src/main.odin  ")
	v.dirty = true
	_ = view_render_frame(v, 2.0)
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 2)
	recomp_after_1 := v.shell.composer_mention_cache.recompute_count

	// Idle frames must NOT recompute mention matches (recompute_count stays identical).
	_ = view_render_frame(v, 2.1)
	v.dirty = true
	_ = view_render_frame(v, 2.2)
	testing.expect_value(t, v.shell.composer_mention_cache.recompute_count, recomp_after_1)

	// Edit one character inside `@src/main.odin` -> breaks mention; Undo (`⌘Z`) restores it.
	ime.text_buffer_set_cursor(&v.shell.composer, len(ime.text_buffer_string(&v.shell.composer)) - 2, false) // right after `.odin`
	_ = s6c_press_key(v, .MacOS, .Backspace)
	v.dirty = true
	_ = view_render_frame(v, 2.3)
	// Atomic Backspace right after `@src/main.odin` deleted the whole `@src/main.odin`!
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "  😀 @设计 文档/说明.md 和   ")
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 1)

	// Undo restores the whole `@src/main.odin` in ONE step!
	_ = s6c_press_key(v, .MacOS, .Z, 8)
	v.dirty = true
	_ = view_render_frame(v, 2.4)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "  😀 @设计 文档/说明.md 和 @src/main.odin  ")
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 2)

	// Atomic Delete right before `@src/main.odin` deletes the whole mention in ONE step; Undo restores.
	at_pos := strings.index(ime.text_buffer_string(&v.shell.composer), "@src/main.odin")
	ime.text_buffer_set_cursor(&v.shell.composer, at_pos, false)
	_ = s6c_press_key(v, .MacOS, .Delete)
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "  😀 @设计 文档/说明.md 和   ")
	_ = s6c_press_key(v, .MacOS, .Z, 8)
	v.dirty = true
	_ = view_render_frame(v, 2.6)
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 2)

	// Typing inside the mention label (e.g., inserting 'x' before `.odin`) breaks it; Undo restores it.
	dot_pos := strings.index(ime.text_buffer_string(&v.shell.composer), ".odin")
	ime.text_buffer_set_cursor(&v.shell.composer, dot_pos, false)
	view_insert_text(v, "x")
	v.dirty = true
	_ = view_render_frame(v, 2.7)
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 1)
	_ = s6c_press_key(v, .MacOS, .Z, 8)
	v.dirty = true
	_ = view_render_frame(v, 2.8)
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 2)

	// Submit Composer: sent JSON carries exact trimmed text and UTF-16 `at` offsets (`😀 ` = 3 UTF-16 units).
	ui.submit_composer(&v.shell, &v.store, 2.9)
	flush_shell_effects(v)
	send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
	testing.expect(t, ok_send, "C5: expected transcript.send frame")
	if ok_send {
		parsed, err := json.parse_string(send_frame, parse_integers = true)
		defer json.destroy_value(parsed)
		testing.expect(t, err == .None)
		if err == .None {
			root := parsed.(json.Object)
			params := root["params"].(json.Object)
			sent_text := string(params["text"].(json.String))
			testing.expect_value(t, sent_text, "😀 @设计 文档/说明.md 和 @src/main.odin")
			ms := params["mentions"].(json.Array)
			testing.expect_value(t, len(ms), 2)
			if len(ms) == 2 {
				m0 := ms[0].(json.Object)
				m1 := ms[1].(json.Object)
				// "😀 " -> surrogate pair (2) + space (1) = 3 UTF-16 units!
				testing.expect_value(t, int(m0["at"].(json.Integer)), 3)
				testing.expect_value(t, string(m0["label"].(json.String)), "设计 文档/说明.md")
				// "😀 @设计 文档/说明.md 和 " -> 2 + 1 + 1 + 10 + 3 = 17 UTF-16 units!
				expected_at1 := ui.mention_utf16_offset(sent_text, strings.index(sent_text, "@src/main.odin"))
				testing.expect_value(t, int(m1["at"].(json.Integer)), expected_at1)
				testing.expect_value(t, string(m1["label"].(json.String)), "src/main.odin")
			}
		}
	}

	// 3. 5,000-step deterministic random edit fuzz: cached spans ALWAYS equal fresh `mention_find_matches`.
	rng := rand.create(0x56C0_5000)
	gen := rand.default_random_generator(&rng)
	tokens := [?]string{" ", "\n", "a", "中", "😀", "@src/main.odin", "@设计 文档/说明.md", ".", "/", "x"}
	fresh: [dynamic]ui.Mention_Match
	defer delete(fresh)
	sm_ref := ui.shell_get_session_mentions(&v.shell, "ses_1")
	testing.expect(t, sm_ref != nil)
	if sm_ref != nil {
		for step in 0 ..< 5000 {
			op := int(rand.uint64(gen) % 7)
			switch op {
			case 0, 1, 2:
				tok := tokens[int(rand.uint64(gen) % u64(len(tokens)))]
				if len(ime.text_buffer_string(&v.shell.composer)) < 240 {
					ime.text_buffer_insert(&v.shell.composer, tok, .Typing)
				}
			case 3:
				_ = ime.text_buffer_backspace(&v.shell.composer)
			case 4:
				_ = ime.text_buffer_delete_forward(&v.shell.composer)
			case 5:
				cur := ime.text_buffer_string(&v.shell.composer)
				if len(cur) > 0 {
					pos := int(rand.uint64(gen) % u64(len(cur) + 1))
					ime.text_buffer_set_cursor(&v.shell.composer, pos, false)
				}
			case 6:
				if step % 2 == 0 {
					_ = ime.text_buffer_undo(&v.shell.composer)
				} else {
					_ = ime.text_buffer_redo(&v.shell.composer)
				}
			}

			cur_txt := ime.text_buffer_string(&v.shell.composer)
			ui.mention_highlight_cache_sync(&v.shell.composer_mention_cache, cur_txt, v.shell.composer.version, "ses_1", sm_ref)
			ui.mention_find_matches(cur_txt, sm_ref.items[:], &fresh)
			testing.expect_value(t, len(v.shell.composer_mention_cache.spans), len(fresh))
			if len(v.shell.composer_mention_cache.spans) == len(fresh) {
				for m, i in fresh {
					sp := v.shell.composer_mention_cache.spans[i]
					if sp.start != m.byte_start || sp.end != m.byte_end {
						testing.expectf(t, false, "fuzz step %d mismatch at %d: cached=[%d,%d) fresh=[%d,%d)", step, i, sp.start, sp.end, m.byte_start, m.byte_end)
						break
					}
				}
			}
		}
	}
}

@(test)
test_s6c_c6_popup_lifecycle_keys_races_and_idle :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, tr_sub, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)

		// 1. Start page (`~new`) does NOT open mention popup on `@`.
		view_handle_page_message(v, `{"type":"route","entry":"/-/~new/ws_root?app=pi.coding.app"}`)
		v.dirty = true
		_ = view_render_frame(v, 1.1)
		view_insert_text(v, "@foo")
		testing.expect(t, !v.shell.mention_popup.open, "C6: Start page must not open mention popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), 0)

		// Back to active session ses_1.
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1"}`)
		v.dirty = true
		_ = view_render_frame(v, 1.2)
		ime.text_buffer_clear(&v.shell.composer)

		// 2. IME composition does NOT search or trigger popup; committing full-width `＠` DOES open popup!
		view_set_ime_composition(v, "＠", 1, 0)
		testing.expect(t, !v.shell.mention_popup.open, "C6: IME preedit must not open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), 0)
		view_commit_ime_text(v, "＠")
		testing.expect(t, v.shell.mention_popup.open, "C6: committed full-width ＠ must open popup")
		testing.expect(t, !ui.shell_has_blocking_overlay(&v.shell, &v.store), "C6: mention popup is non-blocking")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), 1)
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)

		// 3. Typing continues into Composer, sends a second search; out-of-order c1 result & cancelled error are ignored!
		view_insert_text(v, "src")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), 2)
		cid2 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		testing.expect(t, cid2 != cid1)

		// Cancelled error for cid1 -> silently discarded, NO toast!
		cancel_err := tjson_id(`{"kind":"error","callId":"%s","code":"cancelled","message":"superseded"}`, cid1)
		view_handle_transport_frame(v, transmute([]u8)cancel_err, true)
		testing.expect(t, !v.shell.toast_active, "C6: cancelled search must not show toast")
		testing.expect(t, v.shell.mention_popup.loading, "C6: latest search still loading")

		// Late/stale result for cid1 -> silently discarded!
		stale_res := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[{"label":"stale.txt","machine":"m1","path":"/w/stale.txt","kind":"file"}]}}`, cid1)
		view_handle_transport_frame(v, transmute([]u8)stale_res, true)
		testing.expect_value(t, len(v.shell.mention_popup.items), 0)
		testing.expect(t, v.shell.mention_popup.loading)

		// 4. Pressing Enter while loading does NOT send message; queues pending_pick_on_load -> picks first on arrival!
		send_before := s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before)
		testing.expect(t, v.shell.mention_popup.pending_pick_on_load)

		// Changing query cancels pending_pick_on_load!
		view_insert_text(v, "/")
		testing.expect(t, !v.shell.mention_popup.pending_pick_on_load)
		cid3 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		_ = s6c_press_key(v, plat, .Tab) // pending again via Tab
		testing.expect(t, v.shell.mention_popup.pending_pick_on_load)

		// Deliver cid3 result -> auto-picks item 0 ("src/a.odin") replacing `＠src/` with `@src/a.odin `!
		res3 := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[{"label":"src/a.odin","machine":"m1","path":"/w/src/a.odin","kind":"file"},{"label":"src/b.odin","machine":"m1","path":"/w/src/b.odin","kind":"file"}]}}`, cid3)
		view_handle_transport_frame(v, transmute([]u8)res3, true)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.odin ")

		// Undo (`⌘Z` / `Ctrl+Z`) reverts the pick in one step!
		pri: u32 = plat == .MacOS ? 8 : 2
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "＠src/")

		// 5. Open popup, deliver 2 items, test Up/Down wrap-around, idle 0 frames over 1 second, and Esc while busy!
		ime.text_buffer_clear(&v.shell.composer)
		busy_op := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_run","run":"busy"}]}`, tr_sub)
		view_handle_transport_frame(v, transmute([]u8)busy_op, true)
		view_insert_text(v, "@s")
		cid4 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		res4 := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[{"label":"src/","machine":"m1","path":"/w/src","kind":"directory"},{"label":"src/b.odin","machine":"m1","path":"/w/src/b.odin","kind":"file"}]}}`, cid4)
		view_handle_transport_frame(v, transmute([]u8)res4, true)
		testing.expect(t, v.shell.mention_popup.open)
		testing.expect_value(t, v.shell.mention_popup.highlighted_idx, 0)
		_ = s6c_press_key(v, plat, .Up) // wrap 0 -> 1
		testing.expect_value(t, v.shell.mention_popup.highlighted_idx, 1)
		_ = s6c_press_key(v, plat, .Down) // wrap 1 -> 0
		testing.expect_value(t, v.shell.mention_popup.highlighted_idx, 0)

		// Settle popup reveal (100ms), then assert 0 idle frames for 1.0s!
		v.dirty = true
		_ = view_render_frame(v, 5.0)
		_ = view_render_frame(v, 5.15)
		frames_before := v.frames_rendered
		for k in 1 ..= 10 {
			more := view_render_frame(v, 5.15 + f64(k) * 0.1)
			testing.expect(t, !more, "C10: settled mention popup must request 0 idle frames")
		}
		testing.expect_value(t, v.frames_rendered, frames_before)

		// Esc closes popup, does NOT stop busy run, and same `@` does NOT reopen while typing more!
		stop_before := s6c_count_transport_method(hs, "transcript.stop")
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.stop"), stop_before)
		view_insert_text(v, "rc")
		testing.expect(t, !v.shell.mention_popup.open, "C6: dismissed @ trigger must stay closed")

		// 6. Empty result & search error -> Enter sends message as usual!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hi @missing")
		cid5 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		res5 := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[],"partial":true}}`, cid5)
		view_handle_transport_frame(v, transmute([]u8)res5, true)
		testing.expect(t, v.shell.mention_popup.open && len(v.shell.mention_popup.items) == 0 && v.shell.mention_popup.partial)
		send_before = s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		testing.expect(t, !v.shell.mention_popup.open)

		// Search error -> inline error (no toast), Enter sends message as usual!
		view_insert_text(v, "hi @errfile")
		cid6 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		err6 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"machine offline"}`, cid6)
		view_handle_transport_frame(v, transmute([]u8)err6, true)
		testing.expect(t, v.shell.mention_popup.open && v.shell.mention_popup.error_msg == "machine offline")
		testing.expect(t, !v.shell.toast_active, "C6: files.search error must not show toast")
		send_before = s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)

		// 6b. Opening a blocking overlay (Command Palette) closes the mention popup;
		//     clicking outside closes popup and keeps the same `@` dismissed.
		view_insert_text(v, "@paltest")
		testing.expect(t, v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 6.0)
		testing.expect(t, v.shell.palette.open)
		testing.expect(t, !v.shell.mention_popup.open, "C6: opening blocking overlay must close mention popup")
		_ = s6c_press_key(v, plat, .Escape) // close palette
		v.dirty = true
		_ = view_render_frame(v, 6.1)

		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@outclick")
		v.dirty = true
		_ = view_render_frame(v, 6.2)
		testing.expect(t, v.shell.mention_popup.open)
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = 500, y = 120, click_count = 1, timestamp_sec = 6.3})
		testing.expect(t, !v.shell.mention_popup.open, "C6: outside click must close mention popup")
		// Clicking back inside composer & typing more on the same `@` keeps it dismissed.
		v.shell.composer_focused = true
		view_insert_text(v, "2")
		testing.expect(t, !v.shell.mention_popup.open, "C6: outside-click dismissed @ must not auto-reopen")

		// 7. Session switch closes popup and discards late result for old session; disconnect closes popup.
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@switchtest")
		cid7 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		testing.expect(t, v.shell.mention_popup.open)
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2"}`)
		testing.expect(t, !v.shell.mention_popup.open, "C6: session switch must close popup")
		// Even if ses_2 opens its own popup, cid7 from ses_1 must never write into ses_2's list!
		view_insert_text(v, "@newses")
		testing.expect(t, v.shell.mention_popup.open)
		late7 := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[{"label":"old_ses.txt","machine":"m1","path":"/w/old_ses.txt","kind":"file"}]}}`, cid7)
		view_handle_transport_frame(v, transmute([]u8)late7, true)
		testing.expect_value(t, len(v.shell.mention_popup.items), 0)

		// Inbox answer box ignores `@` completely.
		view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		v.dirty = true
		_ = view_render_frame(v, 6.5)
		inb_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Inbox_List), context.temp_allocator)
		inb_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_q","sessionId":"ses_1","sessionTitle":"Main Session","kind":"pi.things.question","title":"Q","question":"Enter details","canAnswer":true,"createdAt":1766563200000}],"history":[]}}`, inb_sub)
		view_handle_transport_frame(v, transmute([]u8)inb_snap, true)
		v.dirty = true
		_ = view_render_frame(v, 6.6)
		search_before_inb := s6c_count_transport_method(hs, "files.search")
		view_insert_text(v, "@not_a_mention")
		testing.expect(t, !v.shell.mention_popup.open, "C6: Inbox answer box must not open mention popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), search_before_inb)

		// Back to ses_2, open popup, then disconnect closes popup.
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2"}`)
		v.dirty = true
		_ = view_render_frame(v, 6.7)
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@disc")
		testing.expect(t, v.shell.mention_popup.open)
		view_handle_transport_closed(v, 1006)
		testing.expect(t, !v.shell.mention_popup.open, "C6: disconnect must close popup")
	}
}

@(test)
test_s6c_c7_at_button_and_putback_mentions :: proc(t: ^testing.T) {
	eng, v, hs, tr_sub, _ := s6c_setup_coding_view(.MacOS, .En)
	defer s6c_teardown(eng, v, hs)

	// 1. `@` button inserts ` @` after word char and `@` after space, opens popup, keeps focus in Composer.
	view_insert_text(v, "check")
	ui.shell_trigger_mention_button(&v.shell, &v.store)
	flush_shell_effects(v)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "check @")
	testing.expect(t, v.shell.mention_popup.open)
	testing.expect(t, v.shell.composer_focused)

	// Pick `notes.txt` via popup.
	cid := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
	res := tjson_id(`{"kind":"result","callId":"%s","data":{"files":[{"label":"notes.txt","machine":"m1","path":"/w/notes.txt","kind":"file"}]}}`, cid)
	view_handle_transport_frame(v, transmute([]u8)res, true)
	ui.shell_pick_mention_item(&v.shell, &v.store, 0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "check @notes.txt ")

	// 2. Send fails -> text put back in Composer STILL highlights & sends as mention!
	ui.submit_composer(&v.shell, &v.store, 2.0)
	flush_shell_effects(v)
	send_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	err_frame := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"temporary"}`, send_cid)
	view_handle_transport_frame(v, transmute([]u8)err_frame, true)
	v.dirty = true
	_ = view_render_frame(v, 2.1)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "check @notes.txt")
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 1)

	// 3. Withdrawn queued message put back in Composer STILL highlights & sends as mention!
	ime.text_buffer_clear(&v.shell.composer)
	q_op := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_run","run":"busy"},{"op":"set_queue","queue":[{"item":7,"mode":"follow-up","text":"recheck @notes.txt","author":"Ann","mine":true}]}]}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)q_op, true)
	_ = ui.shell_withdraw_queued_message(&v.shell, &v.store, "ses_1", 7, "recheck @notes.txt")
	flush_shell_effects(v)
	w_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	w_res := tjson_id(`{"kind":"result","callId":"%s","data":{"result":"withdrawn","text":"recheck @notes.txt"}}`, w_cid)
	view_handle_transport_frame(v, transmute([]u8)w_res, true)
	v.dirty = true
	_ = view_render_frame(v, 2.2)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "recheck @notes.txt")
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 1)

	// Verify re-sending includes the `mentions` payload!
	ui.submit_composer(&v.shell, &v.store, 2.3)
	flush_shell_effects(v)
	resend, ok_resend := s6c_last_transport_method(hs, "transcript.send")
	testing.expect(t, ok_resend && strings.contains(resend, `"mentions":[{"at":8,"label":"notes.txt","machine":"m1","path":"/w/notes.txt"}]`))
	resend_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	resend_ok := tjson_id(`{"kind":"result","callId":"%s","data":{"ok":true}}`, resend_cid)
	view_handle_transport_frame(v, transmute([]u8)resend_ok, true)

	// 4. Stop run returning queued message text STILL highlights & sends as mention!
	ime.text_buffer_clear(&v.shell.composer)
	_ = s6c_press_key(v, .MacOS, .Escape)
	stop_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	stop_res := tjson_id(`{"kind":"result","callId":"%s","data":{"returned":["after stop @notes.txt"]}}`, stop_cid)
	view_handle_transport_frame(v, transmute([]u8)stop_res, true)
	v.dirty = true
	_ = view_render_frame(v, 2.4)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "after stop @notes.txt")
	testing.expect_value(t, len(v.shell.composer_mention_cache.spans), 1)

	// 5. `@` button is disabled when disconnected (does not insert or open popup).
	ime.text_buffer_clear(&v.shell.composer)
	view_handle_transport_closed(v, 1006)
	ui.shell_trigger_mention_button(&v.shell, &v.store)
	flush_shell_effects(v)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	testing.expect(t, !v.shell.mention_popup.open)
}

@(test)
test_s6c_c8_unread_mentions_warning_and_offscreen_height :: proc(t: ^testing.T) {
	eng, v, hs, tr_sub, _ := s6c_setup_coding_view(.MacOS, .En)
	defer s6c_teardown(eng, v, hs)

	// Build a long transcript where entry 0 (off-screen when pinned at bottom) and the last user entry
	// both carry `unreadMentions`.
	eb: strings.Builder
	strings.builder_init(&eb, context.temp_allocator)
	strings.write_string(&eb, `{"kind":"snap","subId":"`)
	strings.write_string(&eb, tr_sub)
	strings.write_string(&eb, `","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[`)
	strings.write_string(&eb, `{"id":"u_top","role":"user","text":"Check @a.md and @b.md please.","unreadMentions":["a.md","b.md"],"createdAt":1766563000000}`)
	for i in 1 ..< 24 {
		id_str := fmt.tprintf("e_%02d", i)
		strings.write_string(&eb, `,{"id":"`)
		strings.write_string(&eb, id_str)
		strings.write_string(&eb, `","role":"assistant","text":"Filler message to push u_top well above the viewport."}`)
	}
	strings.write_string(&eb, `,{"id":"u_bot","role":"user","text":"Also @c.md","unreadMentions":["c.md"],"createdAt":1766563200000}]}}`)
	frame := strings.to_string(eb)
	view_handle_transport_frame(v, transmute([]u8)frame, true)

	v.dirty = true
	_ = view_render_frame(v, 2.0)

	// Check bottom entry warning text in English (`Pi couldn't read c.md`).
	testing.expect(t, s6c_draw_list_contains_text(&v.shell.draw_list, "Pi couldn't read c.md"), "C8 en: expected warning text below user bubble")

	// Record off-screen top entry's measured height BEFORE scrolling to it.
	testing.expect(t, len(v.shell.transcript_rows) >= 1)
	top_h_offscreen := ui.rect_h(v.shell.transcript_rows[0].box.rect)
	testing.expect(t, top_h_offscreen > 40.0)

	// Scroll to top so `u_top` enters viewport and materializes; height must match (no jump!).
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb != nil {
		v.shell.transcript_scroll_mode = .Reader_Place
		sb.scroll.y = 0
		sb.scroll_target.y = 0
		v.dirty = true
		_ = view_render_frame(v, 2.1)
		top_h_onscreen := ui.rect_h(v.shell.transcript_rows[0].box.rect)
		testing.expectf(t, abs(top_h_onscreen - top_h_offscreen) < 0.5,
			"C8: off-screen height (%.2f) must equal on-screen height (%.2f) so scroll never jumps", top_h_offscreen, top_h_onscreen)

		testing.expect(t, s6c_draw_list_contains_text(&v.shell.draw_list, "Pi couldn't read a.md, b.md"), "C8 en: expected 'Pi couldn't read a.md, b.md'")

		// Switch to zh-Hans and check `"Pi 未能读取 a.md、b.md"`.
		view_set_language_pref(v, .Zh_Hans)
		v.dirty = true
		_ = view_render_frame(v, 2.2)
		testing.expect(t, s6c_draw_list_contains_text(&v.shell.draw_list, "Pi 未能读取 a.md、b.md"), "C8 zh-Hans: expected 'Pi 未能读取 a.md、b.md'")
	}
}

// ============================================================================
// S6 收尾 Verification Suite (D1–D6, D8):
// - D1: Put-back (taken-back, failed send, pending_pick_on_load) never eats text; stale/mismatched pick closes safely;
//       Esc-dismissed `@` shifts on put-back and does not reopen; idle 0 frames & 0 recomputes
// - D2: Drag selection closes open mention popup immediately during drag (before release)
// - D3: Cursor entering/landing on recognized mention via arrows/click/delete/undo/paste does not open popup;
//       typing/IME commit, already-open popup, and plain unrecognized `@query` keep existing behavior
// - D4: Trailing space/tab advances caret past it without duplicating; trailing newline appends space; single undo
// - D5: Starting IME cancels pending_pick_on_load; clicking popup item while composing cancels OS IME via
//       `shell_cancel_ime_composition` and discards uncommitted preedit
// - D6: `@` button reopens popup without duplicating `@` when caret is right after an empty valid `@`/`＠` trigger
// - D8: 5,000-step deterministic random test verifying exact pick invariant across mixed edits/drag/IME/put-back
// ============================================================================

@(private = "file")
S6D_Ime_Mock :: struct {
	base:             Mock_Host_State,
	ime_cancel_count: int,
}

@(private = "file")
s6d_setup_ime_coding_view :: proc(mock: ^S6D_Ime_Mock, platform: proto.Platform_Kind) -> (eng: ^Engine, v: ^View) {
	cb := make_mock_callbacks(&mock.base)
	cb.user_data = mock
	cb.ime_cancel = proc "c" (ud: rawptr, _view: ^View) {
		st := (^S6D_Ime_Mock)(ud)
		st.ime_cancel_count += 1
	}
	eng = engine_create(cb)
	v = view_create(eng, Surface_Desc{struct_size = size_of(Surface_Desc), width = 1280, height = 800, scale = 2.0})
	view_set_active(v, true)
	view_set_focus(v, true)
	view_set_language_pref(v, .En)
	plat_str := platform == .Windows ? "windows" : "macos"
	view_handle_page_message(v, tjson_id(`{"type":"host","platform":"%s","dark":true,"backdrop":"none"}`, plat_str))
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1"}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"Demo","rootWorkspace":"ws_root","userName":"Ann"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	sess_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Main Session","run":"idle","updatedAt":1766563100000,"mainConversation":"1"}]}}`, sess_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)

	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	tr_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[{"id":"e1","role":"assistant","text":"Hello!","createdAt":1766563100000}]}}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)tr_snap, true)

	v.dirty = true
	_ = view_render_frame(v, 1.0)
	return eng, v
}

@(private = "file")
s6d_deliver_search :: proc(v: ^View, call_id: string, files_json: string) {
	frame := strings.concatenate({`{"kind":"result","callId":"`, call_id, `","data":{"files":`, files_json, `}}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(test)
test_s6c_d1_putback_and_stale_pick :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)

		// 1a. Popup open with results -> queued message put back -> Enter picks ONLY `@src`, keeping all text!
		view_insert_text(v, "hey @src")
		testing.expect(t, v.shell.mention_popup.open)
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid1, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		testing.expect(t, v.shell.mention_popup.open)

		ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "queued long message text", focus_composer = true)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued long message text\nhey @src")
		testing.expect(t, v.shell.mention_popup.open, "D1: popup stays open after put-back with same query")

		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, !v.shell.mention_popup.open)
		expected_1a := "queued long message text\nhey @src/a.md "
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), expected_1a)
		testing.expect_value(t, v.shell.composer.cursor, len(expected_1a))

		// Submit and verify `transcript.send` carries full text + exact UTF-16 mention offset.
		_ = s6c_press_key(v, plat, .Enter)
		send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_send)
		if ok_send {
			parsed, err := json.parse_string(send_frame, parse_integers = true)
			defer json.destroy_value(parsed)
			testing.expect(t, err == .None)
			if err == .None {
				params := parsed.(json.Object)["params"].(json.Object)
				sent_text := string(params["text"].(json.String))
				testing.expect_value(t, sent_text, "queued long message text\nhey @src/a.md")
				ms := params["mentions"].(json.Array)
				testing.expect_value(t, len(ms), 1)
				if len(ms) == 1 {
					m0 := ms[0].(json.Object)
					testing.expect_value(t, int(m0["at"].(json.Integer)), strings.index(sent_text, "@src/a.md"))
					testing.expect_value(t, string(m0["label"].(json.String)), "src/a.md")
				}
			}
		}

		// 1b. Failed send put back while popup is open -> Enter picks cleanly without eating text.
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hey @src")
		cid2 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid2, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		ui.shell_record_failed_draft(&v.shell, &v.store, false, "ses_1", "earlier failed prompt", send_seq = 1)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "earlier failed prompt\nhey @src")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "earlier failed prompt\nhey @src/a.md ")

		// 1c. Enter pressed while loading (`pending_pick_on_load`), THEN put-back arrives, THEN search result arrives!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hey @src")
		cid3 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		testing.expect(t, v.shell.mention_popup.open && v.shell.mention_popup.loading)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, v.shell.mention_popup.pending_pick_on_load)
		ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "queued while loading", focus_composer = false)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued while loading\nhey @src")
		s6d_deliver_search(v, cid3, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued while loading\nhey @src/a.md ")

		// 1d. Stale / mismatched query at pick time -> closes popup, modifies ZERO bytes!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hey @src")
		cid4 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid4, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		testing.expect(t, v.shell.mention_popup.open)
		// Mutate Composer directly to a different query without re-syncing, then pick:
		ime.text_buffer_load_raw(&v.shell.composer, "hey @other", 10, 10)
		ui.shell_pick_mention_item(&v.shell, &v.store, 0)
		testing.expect(t, !v.shell.mention_popup.open, "D1: mismatched query pick must close popup")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hey @other")
		// Also when no active `@` trigger exists at all:
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hey @src")
		cid5 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid5, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		ime.text_buffer_load_raw(&v.shell.composer, "plain text", 10, 10)
		ui.shell_pick_mention_item(&v.shell, &v.store, 0)
		testing.expect(t, !v.shell.mention_popup.open, "D1: missing trigger pick must close popup")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "plain text")

		// 1e. Esc-dismissed `@` followed by put-back (even twice!) must stay dismissed, and typing more keeps it closed!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hey @src")
		testing.expect(t, v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)

		ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "queued long message text", focus_composer = true)
		flush_shell_effects(v)
		testing.expect(t, !v.shell.mention_popup.open, "D1: Esc-dismissed @ must NOT reopen after put-back")

		ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "second queued line", focus_composer = false)
		flush_shell_effects(v)
		testing.expect(t, !v.shell.mention_popup.open, "D1: Esc-dismissed @ must stay closed after second put-back")

		view_insert_text(v, "2")
		testing.expect(t, !v.shell.mention_popup.open, "D1: typing more on shifted dismissed @ must stay closed")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued long message text\nsecond queued line\nhey @src2")

		// 1f. Idle zero frames after settled state.
		v.dirty = true
		_ = view_render_frame(v, 3.0)
		_ = view_render_frame(v, 3.15)
		frames_before := v.frames_rendered
		recomp_before := v.shell.composer_mention_cache.recompute_count
		for k in 1 ..= 5 {
			more := view_render_frame(v, 3.15 + f64(k) * 0.1)
			testing.expect(t, !more, "D1: settled idle frames must return false")
		}
		testing.expect_value(t, v.frames_rendered, frames_before)
		testing.expect_value(t, v.shell.composer_mention_cache.recompute_count, recomp_before)
	}
}

@(test)
test_s6c_d2_drag_selection_closes_popup :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)

		view_insert_text(v, "hello world @src")
		cid := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		v.dirty = true
		_ = view_render_frame(v, 2.0)
		testing.expect(t, v.shell.mention_popup.open)

		ed_r := v.shell.composer_text_rect
		testing.expect(t, ui.rect_w(ed_r) > 100.0)
		y_mid := ed_r.y0 + 12.0

		// Press near right end of `"hello world @src"`, then drag left while button is still held down.
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = ed_r.x1 - 12.0, y = y_mid, click_count = 1, timestamp_sec = 2.1})
		testing.expect(t, v.shell.composer_editor.dragging)
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 1, x = ed_r.x0 + 40.0, y = y_mid, click_count = 0, timestamp_sec = 2.15})

		// Popup MUST be closed already DURING the drag (while mouse button is still pressed)!
		testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer), "D2: drag must create selection")
		testing.expect(t, !v.shell.mention_popup.open, "D2: popup must close while dragging a selection")

		// Release mouse; popup stays closed and Enter sends plain text instead of picking `@src/a.md`.
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = ed_r.x0 + 40.0, y = y_mid, click_count = 1, timestamp_sec = 2.2})
		testing.expect(t, !v.shell.mention_popup.open)

		send_before := s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_send && strings.contains(send_frame, `"text":"hello world @src"`))
	}
}

@(test)
test_s6c_d3_recognized_mention_no_auto_reopen :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)
		pri: u32 = plat == .MacOS ? 8 : 2

		// Pick `@src/a.md` on line 2 so `src/a.md` is recognized.
		view_insert_text(v, "line1\n@s")
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid1, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "line1\n@src/a.md ")
		searches_before := s6c_count_transport_method(hs, "files.search")

		// 1. Press Left (`←`) so caret lands immediately after `@src/a.md` -> popup must NOT open!
		_ = s6c_press_key(v, plat, .Left)
		testing.expect_value(t, v.shell.composer.cursor, len("line1\n@src/a.md"))
		testing.expect(t, !v.shell.mention_popup.open, "D3: Left onto recognized mention end must not open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// 2. Press Up (`↑`) -> moves caret to line 1 (not hijacked by popup)!
		v.dirty = true
		_ = view_render_frame(v, 2.0)
		_ = s6c_press_key(v, plat, .Up)
		testing.expect(t, v.shell.composer.cursor <= len("line1"), "D3: Up must move cursor to line 1")
		testing.expect(t, !v.shell.mention_popup.open)

		// 3. Move back down onto `@src/a.md`, click inside it -> popup must NOT open!
		_ = s6c_press_key(v, plat, .Down)
		testing.expect(t, !v.shell.mention_popup.open, "D3: Down onto recognized mention must not open popup")
		ed_r := v.shell.composer_text_rect
		// Click inside `@src/a.md` on line 2 (around x0 + 36dp, y0 + 26dp).
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = ed_r.x0 + 36.0, y = ed_r.y0 + 26.0, click_count = 1, timestamp_sec = 2.1})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = ed_r.x0 + 36.0, y = ed_r.y0 + 26.0, click_count = 1, timestamp_sec = 2.12})
		testing.expect(t, v.shell.composer.cursor > len("line1\n") && v.shell.composer.cursor <= len("line1\n@src/a.md"))
		testing.expect(t, !v.shell.mention_popup.open, "D3: clicking inside recognized mention must not open popup")

		// 4. Backspace the trailing space after `@src/a.md ` -> lands right after `@src/a.md`, popup must NOT open!
		ime.text_buffer_set_cursor(&v.shell.composer, len("line1\n@src/a.md "), false)
		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "line1\n@src/a.md")
		testing.expect(t, !v.shell.mention_popup.open, "D3: Backspace deleting space after mention must not open popup")

		// 5. Atomic Backspace removes `@src/a.md`, then Undo restores it -> popup must NOT open!
		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "line1\n")
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "line1\n@src/a.md")
		testing.expect(t, !v.shell.mention_popup.open, "D3: Undo restoring recognized mention must not open popup")

		// 6. Enter right after `@src/a.md` sends the message with mention payload!
		send_before := s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_send && strings.contains(send_frame, `"label":"src/a.md"`))

		// 7. Pasting a recognized `@src/a.md` does NOT open popup!
		if len(hs.clipboard) > 0 do delete(hs.clipboard)
		hs.clipboard = strings.clone("@src/a.md")
		_ = s6c_press_key(v, plat, .V, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.md")
		testing.expect(t, !v.shell.mention_popup.open, "D3: pasting recognized mention must not open popup")

		// 8. Typing or IME commit inside/after recognized mention DOES open popup!
		view_insert_text(v, "x")
		testing.expect(t, v.shell.mention_popup.open, "D3: typing after recognized mention must open popup")
		_ = s6c_press_key(v, plat, .Escape)

		ime.text_buffer_clear(&v.shell.composer)
		ui.shell_insert_text(&v.shell, &v.store, "@src/a.md", .Paste)
		flush_shell_effects(v)
		testing.expect(t, !v.shell.mention_popup.open)
		view_commit_ime_text(v, "z")
		testing.expect(t, v.shell.mention_popup.open, "D3: IME commit after recognized mention must open popup")

		// 9. Already-open popup stays open when typing into a remembered directory mention (`src/`).
		ui.shell_remember_session_mention(&v.shell, "ses_1", "src/", "m1", "/w/src")
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@")
		testing.expect(t, v.shell.mention_popup.open)
		view_insert_text(v, "src/")
		testing.expect(t, v.shell.mention_popup.open, "D3: already-open popup must stay open on remembered @src/")

		// 10. Plain UNRECOGNIZED `@plain ` still opens popup on Left and Backspace (existing C6 behavior unchanged).
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@plain ")
		testing.expect(t, !v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Left)
		testing.expect(t, v.shell.mention_popup.open, "D3: Left onto unrecognized @plain must still open popup")
		_ = s6c_press_key(v, plat, .Right)
		testing.expect(t, !v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect(t, v.shell.mention_popup.open, "D3: Backspace onto unrecognized @plain must still open popup")
	}
}

@(test)
test_s6c_d4_trailing_space_tab_newline :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)
		pri: u32 = plat == .MacOS ? 8 : 2

		// 1. Followed by space: `see @s please` -> `see @src/a.md please`, caret AFTER space, typing `and ` keeps mention valid!
		view_insert_text(v, "see  please")
		ime.text_buffer_set_cursor(&v.shell.composer, 4, false)
		view_insert_text(v, "@s")
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid1, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @src/a.md please")
		testing.expect_value(t, v.shell.composer.cursor, len("see @src/a.md "))

		// Single Undo restores `see @s please` with caret at 6; Redo restores caret after space!
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @s please")
		testing.expect_value(t, v.shell.composer.cursor, 6)
		// Redo (`⇧⌘Z` on macOS, `Ctrl+Y` on Windows)
		if plat == .MacOS {
			_ = s6c_press_key(v, plat, .Z, 8 | 1)
		} else {
			_ = s6c_press_key(v, plat, .Y, 2)
		}
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @src/a.md please")
		testing.expect_value(t, v.shell.composer.cursor, len("see @src/a.md "))

		// Typing `and ` right after pick produces `see @src/a.md and please` and sends valid mention!
		view_insert_text(v, "and ")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @src/a.md and please")
		_ = s6c_press_key(v, plat, .Enter)
		send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_send && strings.contains(send_frame, `"text":"see @src/a.md and please"`) && strings.contains(send_frame, `"label":"src/a.md"`))

		// 2. Followed by tab: `see @s\tplease` -> `see @src/a.md\tplease`, caret AFTER tab, single undo!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "see \tplease")
		ime.text_buffer_set_cursor(&v.shell.composer, 4, false)
		view_insert_text(v, "@s")
		cid2 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid2, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @src/a.md\tplease")
		testing.expect_value(t, v.shell.composer.cursor, len("see @src/a.md\t"))
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @s\tplease")
		testing.expect_value(t, v.shell.composer.cursor, 6)

		// 3. Followed by newline: `see @s\nplease` -> appends a space before `\n`: `see @src/a.md \nplease`, single undo!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "see \nplease")
		ime.text_buffer_set_cursor(&v.shell.composer, 4, false)
		view_insert_text(v, "@s")
		cid3 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid3, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @src/a.md \nplease")
		testing.expect_value(t, v.shell.composer.cursor, len("see @src/a.md "))
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "see @s\nplease")
		testing.expect_value(t, v.shell.composer.cursor, 6)
	}
}

@(test)
test_s6c_d5_ime_composition_and_popup :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		mock: S6D_Ime_Mock
		defer mock_host_destroy(&mock.base)
		eng, v := s6d_setup_ime_coding_view(&mock, plat)
		defer view_destroy(v)
		defer engine_destroy(eng)

		// 5a. Press Enter while loading -> start IME composition -> cancels `pending_pick_on_load` immediately!
		view_insert_text(v, "@src")
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		testing.expect(t, v.shell.mention_popup.open && v.shell.mention_popup.loading)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, v.shell.mention_popup.pending_pick_on_load)

		view_set_ime_composition(v, "ni", 2, 0)
		testing.expect(t, !v.shell.mention_popup.pending_pick_on_load, "D5: starting IME must invalidate pending_pick_on_load")
		s6d_deliver_search(v, cid1, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		testing.expect(t, v.shell.mention_popup.open, "D5: result arriving during IME must NOT auto-pick")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src")
		testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "ni")

		// Also verify: even if IME ends before result arrives, starting IME already invalidated pending pick.
		view_set_ime_composition(v, "", 0, 0)
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@sr")
		cid2 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect(t, v.shell.mention_popup.pending_pick_on_load)
		view_set_ime_composition(v, "ha", 2, 0)
		testing.expect(t, !v.shell.mention_popup.pending_pick_on_load)
		view_set_ime_composition(v, "", 0, 0)
		s6d_deliver_search(v, cid2, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		testing.expect(t, v.shell.mention_popup.open, "D5: pending pick must remain cancelled after IME ends")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@sr")

		// 5b. Mouse click on popup item while IME is composing -> calls `ime_cancel` via `shell_cancel_ime_composition`,
		//     discards uncommitted preedit, and replaces `@sr` with `@src/a.md `!
		v.dirty = true
		_ = view_render_frame(v, 2.0)
		view_set_ime_composition(v, "pinyin", 6, 0)
		v.dirty = true
		_ = view_render_frame(v, 2.05)
		testing.expect(t, v.shell.mention_popup.open && v.shell.ime_comp.active)

		pop_r := v.shell.mention_popup.rect
		testing.expect(t, ui.rect_w(pop_r) > 20.0 && ui.rect_h(pop_r) > 20.0)
		click_x := pop_r.x0 + 24.0
		click_y := pop_r.y0 + ui.MENU_PADDING_DP + ui.MENTION_POPUP_ROW_H_DP * 0.5
		cancel_before := mock.ime_cancel_count

		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = click_x, y = click_y, click_count = 1, timestamp_sec = 2.1})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = click_x, y = click_y, click_count = 1, timestamp_sec = 2.12})

		testing.expect_value(t, mock.ime_cancel_count, cancel_before + 1)
		testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "D5: IME composition must be cleared")
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.md ")
		testing.expect_value(t, v.shell.composer.cursor, len("@src/a.md "))

		_ = s6c_press_key(v, plat, .Enter)
		send_frame, ok_send := s6c_last_transport_method(&mock.base, "transcript.send")
		testing.expect(t, ok_send && strings.contains(send_frame, `"text":"@src/a.md"`) && strings.contains(send_frame, `"label":"src/a.md"`))
	}
}

@(test)
test_s6c_d6_at_button_no_duplicate :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)

		// 1. `@` -> Esc -> click `@` button -> reopens popup, text remains `@` (NOT `@ @`).
		view_insert_text(v, "@")
		testing.expect(t, v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)

		searches_before := s6c_count_transport_method(hs, "files.search")
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@")
		testing.expect_value(t, v.shell.composer.cursor, 1)
		testing.expect(t, v.shell.mention_popup.open, "D6: @ button must reopen popup after Esc")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)

		// 2. Full-width `＠` -> Esc -> click `@` button -> reopens popup, text remains `＠`.
		ime.text_buffer_clear(&v.shell.composer)
		view_commit_ime_text(v, "＠")
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "＠")
		testing.expect(t, v.shell.mention_popup.open)

		// 3. `hello @` -> Esc -> click `@` button -> reopens popup, text remains `hello @`.
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "hello @")
		_ = s6c_press_key(v, plat, .Escape)
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello @")
		testing.expect(t, v.shell.mention_popup.open)

		// 4. Non-empty query `@src` -> Esc -> click `@` button -> inserts ` @` -> `@src @`.
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@src")
		_ = s6c_press_key(v, plat, .Escape)
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src @")
		testing.expect(t, v.shell.mention_popup.open)

		// 5. Invalid boundary `foo@` -> click `@` button -> inserts ` @` -> `foo@ @`.
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "foo@")
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "foo@ @")
		testing.expect(t, v.shell.mention_popup.open)
	}
}

@(test)
test_s6c_d8_random_5000_steps_pick_invariants :: proc(t: ^testing.T) {
	eng, v, hs, _, _ := s6c_setup_coding_view(.MacOS, .En)
	defer s6c_teardown(eng, v, hs)

	rng := rand.create(0x56D8_5000)
	gen := rand.default_random_generator(&rng)

	tokens := [?]string{"@", "＠", "s", "r", "c", "/", " ", "\t", "\n", "a", "中", "😀"}
	labels := [?]string{"src/a.md", "src/", "notes.txt", "设计 文档/说明.md"}
	putbacks := [?]string{"queued msg", "failed line\nsecond", "hello @src"}

	verify_pick_result :: proc(
		t: ^testing.T,
		v: ^View,
		step: int,
		before_text: string,
		before_cursor: int,
		before_has_sel: bool,
		before_has_sent: bool,
		before_query: string,
		chosen_label: string,
	) -> bool {
		after_text := ime.text_buffer_string(&v.shell.composer)
		trig := ui.mention_find_active_trigger(before_text, before_cursor)
		if !before_has_sel && trig.active && before_has_sent && trig.query == before_query {
			prefix := before_text[:trig.trigger_start]
			suffix := before_text[trig.trigger_end:]
			has_ws := len(suffix) > 0 && (suffix[0] == ' ' || suffix[0] == '\t')
			expected := has_ws ? fmt.tprintf("%s@%s%s", prefix, chosen_label, suffix) : fmt.tprintf("%s@%s %s", prefix, chosen_label, suffix)
			expected_cursor := len(prefix) + 1 + len(chosen_label) + 1
			testing.expectf(t, after_text == expected, "D8 step %d: pick text mismatch: before=%q cursor=%d got=%q want=%q", step, before_text, before_cursor, after_text, expected)
			testing.expectf(t, v.shell.composer.cursor == expected_cursor, "D8 step %d: pick cursor mismatch: got=%d want=%d", step, v.shell.composer.cursor, expected_cursor)
			testing.expectf(t, !v.shell.mention_popup.open, "D8 step %d: popup must close after pick", step)
			testing.expectf(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "D8 step %d: IME must be cleared after pick", step)
			return true
		}
		testing.expectf(t, after_text == before_text, "D8 step %d: stale/invalid pick must not modify text: before=%q after=%q", step, before_text, after_text)
		testing.expectf(t, !v.shell.mention_popup.open, "D8 step %d: stale/invalid pick must close popup", step)
		return false
	}

	valid_picks := 0
	stale_picks := 0

	for step in 0 ..< 5000 {
		// Keep Composer bounded so operations stay fast and rich with `@` triggers.
		if len(ime.text_buffer_string(&v.shell.composer)) > 220 {
			ime.text_buffer_clear(&v.shell.composer)
			ui.shell_sync_mention_trigger(&v.shell, &v.store)
			flush_shell_effects(v)
		}

		// Periodically drain accumulated mock transport strings to keep test memory flat.
		if len(hs.transport_sends) > 64 {
			for s in hs.transport_sends do delete(s)
			clear(&hs.transport_sends)
		}

		op := int(rand.uint64(gen) % 13)
		switch op {
		case 0, 1:
			// Typing
			tok := tokens[int(rand.uint64(gen) % u64(len(tokens)))]
			view_insert_text(v, tok)
		case 2:
			// Cursor navigation (arrows or random position)
			cur := ime.text_buffer_string(&v.shell.composer)
			if rand.uint64(gen) % 2 == 0 {
				k := (rand.uint64(gen) % 2 == 0) ? ui.Key_Id.Left : ui.Key_Id.Right
				_ = s6c_press_key(v, .MacOS, k)
			} else if len(cur) > 0 {
				pos := int(rand.uint64(gen) % u64(len(cur) + 1))
				ime.text_buffer_set_cursor(&v.shell.composer, pos, false)
				ui.shell_sync_mention_trigger(&v.shell, &v.store)
				flush_shell_effects(v)
			}
		case 3:
			// Drag / create selection -> popup MUST close immediately on sync!
			cur := ime.text_buffer_string(&v.shell.composer)
			if len(cur) >= 2 {
				a := int(rand.uint64(gen) % u64(len(cur) + 1))
				b := int(rand.uint64(gen) % u64(len(cur) + 1))
				ime.text_buffer_set_selection(&v.shell.composer, a, b)
				ui.shell_sync_mention_trigger(&v.shell, &v.store)
				flush_shell_effects(v)
				if !v.shell.ime_comp.active && ime.text_buffer_has_selection(&v.shell.composer) {
					testing.expectf(t, !v.shell.mention_popup.open, "D8 step %d: selection must close popup", step)
				}
			}
		case 4:
			// IME composition start / clear / commit
			sub := int(rand.uint64(gen) % 3)
			switch sub {
			case 0:
				view_set_ime_composition(v, "pin", 3, 0)
				testing.expectf(t, !v.shell.mention_popup.pending_pick_on_load, "D8 step %d: IME start must clear pending_pick_on_load", step)
			case 1:
				view_set_ime_composition(v, "", 0, 0)
			case 2:
				tok := tokens[int(rand.uint64(gen) % u64(len(tokens)))]
				view_commit_ime_text(v, tok)
			}
		case 5:
			// Put-back (taken-back or failed send)
			pb := putbacks[int(rand.uint64(gen) % u64(len(putbacks)))]
			if rand.uint64(gen) % 2 == 0 {
				ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", pb, focus_composer = true)
			} else {
				ui.shell_record_failed_draft(&v.shell, &v.store, false, "ses_1", pb, send_seq = u64(step + 1))
			}
			flush_shell_effects(v)
		case 6, 7:
			// Search result arrives (latest or stale), possibly with pending_pick_on_load!
			if v.shell.mention_popup.open && len(v.shell.mention_popup.latest_call_id) > 0 {
				lbl := labels[int(rand.uint64(gen) % u64(len(labels)))]
				use_latest := (rand.uint64(gen) % 5) != 0
				cid := use_latest ? strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator) : "c_stale_999"

				if use_latest && v.shell.mention_popup.loading && !v.shell.ime_comp.active && (rand.uint64(gen) % 3 == 0) {
					_ = s6c_press_key(v, .MacOS, .Enter)
				}

				will_auto_pick := use_latest && v.shell.mention_popup.pending_pick_on_load && !v.shell.ime_comp.active
				before_text := strings.clone(ime.text_buffer_string(&v.shell.composer), context.temp_allocator)
				before_cursor := v.shell.composer.cursor
				before_has_sel := ime.text_buffer_has_selection(&v.shell.composer)
				before_has_sent := v.shell.mention_popup.has_sent_query
				before_query := strings.clone(v.shell.mention_popup.last_query, context.temp_allocator)

				files_j := strings.concatenate({`[{"label":"`, lbl, `","machine":"m1","path":"/w/`, lbl, `","kind":"file"}]`}, context.temp_allocator)
				s6d_deliver_search(v, cid, files_j)
				if will_auto_pick {
					if verify_pick_result(t, v, step, before_text, before_cursor, before_has_sel, before_has_sent, before_query, lbl) {
						valid_picks += 1
					} else {
						stale_picks += 1
					}
				}
			}
		case 8, 9:
			// Explicit pick (including occasional pick while composing or after un-synced mutation!)
			if v.shell.mention_popup.open && len(v.shell.mention_popup.items) > 0 {
				pick_idx := int(rand.uint64(gen) % u64(len(v.shell.mention_popup.items)))
				chosen_label := strings.clone(v.shell.mention_popup.items[pick_idx].label, context.temp_allocator)
				// Occasionally inject an un-synced buffer mutation right before pick to stress D1 stale-pick guard!
				if rand.uint64(gen) % 10 == 0 {
					ime.text_buffer_load_raw(&v.shell.composer, "mutated @mismatch", 17, 17)
				}
				before_text := strings.clone(ime.text_buffer_string(&v.shell.composer), context.temp_allocator)
				before_cursor := v.shell.composer.cursor
				before_has_sel := ime.text_buffer_has_selection(&v.shell.composer)
				before_has_sent := v.shell.mention_popup.has_sent_query
				before_query := strings.clone(v.shell.mention_popup.last_query, context.temp_allocator)

				ui.shell_pick_mention_item(&v.shell, &v.store, pick_idx)
				flush_shell_effects(v)
				if verify_pick_result(t, v, step, before_text, before_cursor, before_has_sel, before_has_sent, before_query, chosen_label) {
					valid_picks += 1
				} else {
					stale_picks += 1
				}
			}
		case 10:
			// Esc or `@` button
			if rand.uint64(gen) % 2 == 0 {
				_ = s6c_press_key(v, .MacOS, .Escape)
			} else {
				ui.shell_trigger_mention_button(&v.shell, &v.store)
				flush_shell_effects(v)
			}
		case 11:
			// Backspace / Delete
			k := (rand.uint64(gen) % 2 == 0) ? ui.Key_Id.Backspace : ui.Key_Id.Delete
			_ = s6c_press_key(v, .MacOS, k)
		case 12:
			// Undo / Redo
			if rand.uint64(gen) % 2 == 0 {
				_ = s6c_press_key(v, .MacOS, .Z, 8)
			} else {
				_ = s6c_press_key(v, .MacOS, .Z, 8 | 1)
			}
		}

		if step % 64 == 63 {
			free_all(context.temp_allocator)
		}
	}

	testing.expect(t, valid_picks >= 50, "D8: random test must exercise many valid mention picks")
	testing.expect(t, stale_picks >= 5, "D8: random test must also exercise stale/mismatched picks")
}

// ============================================================================
// S6 第二次收尾 Verification Suite (E1–E3):
// - E1: Programmatic / per-frame sync (put-back, session switch, reconnect, overlay close,
//       window focus regain, layout) never opens the mention popup on its own; only explicit
//       user actions in Composer can open it (still honoring D3 & E2), even right after a
//       per-frame / pre-key sync recorded the same `(version, cursor, anchor)`.
// - E2: Typing punctuation like `.` right after a recognized mention (`@src/a.md.`) keeps the
//       popup closed so Enter sends immediately; continuing with a letter that invalidates the
//       mention (`@src/main.o`) opens the popup normally; already-open popups are unaffected.
// ============================================================================

@(test)
test_s6c_e1_no_spontaneous_popup_open :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)
		pri: u32 = plat == .MacOS ? 8 : 2

		// E1a: Send `mail @bob` -> fails -> text put back -> popup stays CLOSED, 0 searches, Enter resends `mail @bob`!
		view_insert_text(v, "mail @bob")
		testing.expect(t, v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)

		send_before := s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		send_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
		searches_before := s6c_count_transport_method(hs, "files.search")

		err_frame := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"temporary"}`, send_cid)
		view_handle_transport_frame(v, transmute([]u8)err_frame, true)
		v.dirty = true
		_ = view_render_frame(v, 2.0)

		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "mail @bob")
		testing.expect(t, !v.shell.mention_popup.open, "E1: failed send put-back must NOT auto-open mention popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Pressing Enter immediately resends `mail @bob` without replacing `@bob`!
		send_before = s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		resend_frame, ok_resend := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_resend && strings.contains(resend_frame, `"text":"mail @bob"`), "E1: Enter after put-back must resend original text")
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Taken-back put-back onto empty composer also must NOT auto-open popup!
		ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "mail @bob", focus_composer = true)
		flush_shell_effects(v)
		v.dirty = true
		_ = view_render_frame(v, 2.1)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "mail @bob")
		testing.expect(t, !v.shell.mention_popup.open, "E1: taken-back put-back must NOT auto-open mention popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// E1b: Esc-dismissed `mail @bob` -> switch to ses_2 and back to ses_1 -> must NOT auto-open or search!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "mail @bob")
		testing.expect(t, v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Escape)
		testing.expect(t, !v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")

		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2"}`)
		v.dirty = true
		_ = view_render_frame(v, 2.2)
		// Also give ses_2 a draft ending with `@alice`, dismiss it, then return to ses_1.
		view_insert_text(v, "hi @alice")
		_ = s6c_press_key(v, plat, .Escape)
		searches_before = s6c_count_transport_method(hs, "files.search")

		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1"}`)
		v.dirty = true
		_ = view_render_frame(v, 2.3)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "mail @bob")
		testing.expect(t, !v.shell.mention_popup.open, "E1: returning to session with @bob must NOT auto-open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Switching directly from ses_1 (with popup OPEN) to ses_2 (whose draft ends with `@alice`) closes ses_1 popup and must NOT open ses_2 popup!
		ui.shell_trigger_mention_button(&v.shell, &v.store)
		flush_shell_effects(v)
		testing.expect(t, v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2"}`)
		v.dirty = true
		_ = view_render_frame(v, 2.4)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hi @alice")
		testing.expect(t, !v.shell.mention_popup.open, "E1: switching into session with @alice draft must NOT auto-open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Back to ses_1 (`mail @bob` — Wait: popup closed on switch, clean up to `mail @bob`).
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1"}`)
		v.dirty = true
		_ = view_render_frame(v, 2.5)
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "mail @bob")
		_ = s6c_press_key(v, plat, .Escape)

		// E1c: Open Command Palette and close it -> must NOT auto-open popup (both after Esc and after open popup)!
		searches_before = s6c_count_transport_method(hs, "files.search")
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 2.6)
		testing.expect(t, v.shell.palette.open)
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 2.7)
		testing.expect(t, !v.shell.palette.open)
		testing.expect(t, !v.shell.mention_popup.open, "E1: closing palette after Esc must NOT auto-open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Same when popup was open before opening palette:
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "mail @bob")
		testing.expect(t, v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 2.8)
		testing.expect(t, !v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 2.9)
		testing.expect(t, !v.shell.mention_popup.open, "E1: closing palette must NOT reopen previously open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// E1d: Window loses focus and regains focus -> must NOT auto-open popup or search!
		view_set_focus(v, false)
		v.dirty = true
		_ = view_render_frame(v, 3.0)
		view_set_focus(v, true)
		v.dirty = true
		_ = view_render_frame(v, 3.1)
		testing.expect(t, !v.shell.mention_popup.open, "E1: regaining window focus must NOT auto-open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Same when popup was open when window lost focus:
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "mail @bob")
		testing.expect(t, v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		view_set_focus(v, false)
		v.dirty = true
		_ = view_render_frame(v, 3.2)
		testing.expect(t, !v.shell.mention_popup.open)
		view_set_focus(v, true)
		v.dirty = true
		_ = view_render_frame(v, 3.3)
		testing.expect(t, !v.shell.mention_popup.open, "E1: regaining window focus must NOT reopen popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// E1e: Disconnect and reconnect -> must NOT auto-open popup or search!
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "mail @bob")
		testing.expect(t, v.shell.mention_popup.open)
		view_handle_transport_closed(v, 1006)
		v.dirty = true
		_ = view_render_frame(v, 3.4)
		testing.expect(t, !v.shell.mention_popup.open)

		searches_before = s6c_count_transport_method(hs, "files.search")
		view_handle_transport_open(v)
		hello := `{"kind":"hello","v":1,"p4":"1.11.x","piName":"Demo","rootWorkspace":"ws_root","userName":"Ann"}`
		view_handle_transport_frame(v, transmute([]u8)hello, true)
		v.dirty = true
		_ = view_render_frame(v, 3.5)
		testing.expect(t, !v.shell.mention_popup.open, "E1: reconnecting must NOT auto-open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// E1f: Explicit user actions in Composer STILL open popup even after per-frame `.Sync_Only`
		// already recorded `(version, cursor, anchor)`!
		// First: Copy (`⌘C` / `Ctrl+C`) is NOT an edit/cursor move -> must NOT open popup!
		_ = s6c_press_key(v, plat, .C, pri)
		testing.expect(t, !v.shell.mention_popup.open, "E1: Copy with no selection must NOT open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Click at the exact end of `mail @bob` (same cursor byte 9 as already synced by frame!) -> OPENS popup!
		ed_r := v.shell.composer_text_rect
		testing.expect(t, ui.rect_w(ed_r) > 60.0)
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = ed_r.x1 - 8.0, y = ed_r.y0 + 10.0, click_count = 1, timestamp_sec = 3.6})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = ed_r.x1 - 8.0, y = ed_r.y0 + 10.0, click_count = 1, timestamp_sec = 3.62})
		testing.expect_value(t, v.shell.composer.cursor, len("mail @bob"))
		testing.expect(t, v.shell.mention_popup.open, "E1: clicking in Composer at current caret must open popup even after frame sync")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)

		// Close popup via palette (so `has_dismissed_trigger` is false), then verify Left, Backspace, Undo, Paste, Cut open popup!
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 3.7)
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 3.8)
		testing.expect(t, !v.shell.mention_popup.open)

		// Cursor move (`←`) opens popup:
		_ = s6c_press_key(v, plat, .Left)
		testing.expect(t, v.shell.mention_popup.open, "E1: Left arrow inside @bob must open popup")

		// Backspace opens popup:
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 3.9)
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 4.0)
		testing.expect(t, !v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect(t, v.shell.mention_popup.open, "E1: Backspace inside @bob must open popup")

		// Undo (`⌘Z` / `Ctrl+Z`) opens popup:
		_ = s6c_press_key(v, plat, .K, pri)
		v.dirty = true
		_ = view_render_frame(v, 4.1)
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 4.2)
		testing.expect(t, !v.shell.mention_popup.open)
		_ = s6c_press_key(v, plat, .Z, pri)
		testing.expect(t, v.shell.mention_popup.open, "E1: Undo restoring @bob must open popup")

		// Paste of unrecognized `@paste` opens popup:
		ime.text_buffer_clear(&v.shell.composer)
		v.dirty = true
		_ = view_render_frame(v, 4.3)
		testing.expect(t, !v.shell.mention_popup.open)
		if len(hs.clipboard) > 0 do delete(hs.clipboard)
		hs.clipboard = strings.clone("@paste")
		_ = s6c_press_key(v, plat, .V, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@paste")
		testing.expect(t, v.shell.mention_popup.open, "E1: pasting unrecognized @paste must open popup")

		// Cut (`⌘X` / `Ctrl+X`) exposing `@bob` opens popup:
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@bob xyz")
		testing.expect(t, !v.shell.mention_popup.open)
		ime.text_buffer_set_selection(&v.shell.composer, 4, 8) // select " xyz"
		v.dirty = true
		_ = view_render_frame(v, 4.4)
		_ = s6c_press_key(v, plat, .X, pri)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@bob")
		testing.expect(t, v.shell.mention_popup.open, "E1: Cut leaving caret at @bob must open popup")

		// E1g: Idle 0 frames after settling.
		_ = s6c_press_key(v, plat, .Escape)
		v.dirty = true
		_ = view_render_frame(v, 5.0)
		_ = view_render_frame(v, 5.15)
		frames_before := v.frames_rendered
		for k in 1 ..= 5 {
			more := view_render_frame(v, 5.15 + f64(k) * 0.1)
			testing.expect(t, !more, "E1: settled idle frames must request 0 frames")
		}
		testing.expect_value(t, v.frames_rendered, frames_before)
	}
}

@(test)
test_s6c_e2_period_after_recognized_mention :: proc(t: ^testing.T) {
	platforms := [?]proto.Platform_Kind{.MacOS, .Windows}
	for plat in platforms {
		eng, v, hs, _, _ := s6c_setup_coding_view(plat, .En)
		defer s6c_teardown(eng, v, hs)

		// E2a: Pick `@src/a.md`, delete trailing space, type `.` -> popup stays CLOSED, 0 searches,
		//      single Enter sends `@src/a.md.` with the mention payload!
		view_insert_text(v, "@s")
		cid1 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid1, `[{"label":"src/a.md","machine":"m1","path":"/w/src/a.md","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.md ")
		testing.expect(t, !v.shell.mention_popup.open)

		searches_before := s6c_count_transport_method(hs, "files.search")
		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.md")
		testing.expect(t, !v.shell.mention_popup.open)
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		view_insert_text(v, ".")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/a.md.")
		testing.expect(t, !v.shell.mention_popup.open, "E2: typing '.' after recognized @src/a.md must NOT open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		// Idle check: settled Composer on `@src/a.md.` requests 0 frames and 0 recomputes!
		v.dirty = true
		_ = view_render_frame(v, 2.0)
		_ = view_render_frame(v, 2.15)
		frames_before := v.frames_rendered
		recomp_before := v.shell.composer_mention_cache.recompute_count
		for k in 1 ..= 5 {
			more := view_render_frame(v, 2.15 + f64(k) * 0.1)
			testing.expect(t, !more, "E2: idle frames after @src/a.md. must return false")
		}
		testing.expect_value(t, v.frames_rendered, frames_before)
		testing.expect_value(t, v.shell.composer_mention_cache.recompute_count, recomp_before)

		// Pressing Enter ONCE sends `@src/a.md.` with the `src/a.md` mention!
		send_before := s6c_count_transport_method(hs, "transcript.send")
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, s6c_count_transport_method(hs, "transcript.send"), send_before + 1)
		send_frame, ok_send := s6c_last_transport_method(hs, "transcript.send")
		testing.expect(t, ok_send)
		if ok_send {
			parsed, err := json.parse_string(send_frame, parse_integers = true)
			defer json.destroy_value(parsed)
			testing.expect(t, err == .None)
			if err == .None {
				params := parsed.(json.Object)["params"].(json.Object)
				testing.expect_value(t, string(params["text"].(json.String)), "@src/a.md.")
				ms := params["mentions"].(json.Array)
				testing.expect_value(t, len(ms), 1)
				if len(ms) == 1 {
					m0 := ms[0].(json.Object)
					testing.expect_value(t, int(m0["at"].(json.Integer)), 0)
					testing.expect_value(t, string(m0["label"].(json.String)), "src/a.md")
				}
			}
		}

		// E2b: Pick `@src/main`, delete space, type `.` (still recognized -> closed, 0 searches),
		//      then type `o` (`@src/main.o` -> no longer recognized -> OPENS popup & searches `src/main.o`)!
		view_insert_text(v, "@m")
		cid2 := strings.clone(v.shell.mention_popup.latest_call_id, context.temp_allocator)
		s6d_deliver_search(v, cid2, `[{"label":"src/main","machine":"m1","path":"/w/src/main","kind":"file"}]`)
		_ = s6c_press_key(v, plat, .Enter)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/main ")
		testing.expect(t, !v.shell.mention_popup.open)

		_ = s6c_press_key(v, plat, .Backspace)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/main")
		searches_before = s6c_count_transport_method(hs, "files.search")

		view_insert_text(v, ".")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/main.")
		testing.expect(t, !v.shell.mention_popup.open, "E2: typing '.' after recognized @src/main must NOT open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)

		view_insert_text(v, "o")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "@src/main.o")
		testing.expect(t, v.shell.mention_popup.open, "E2: typing 'o' breaking @src/main into @src/main.o MUST open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)
		testing.expect_value(t, v.shell.mention_popup.last_query, "src/main.o")

		// Also verify IME commit of `.` after recognized `@src/main` stays closed, then IME commit `o` opens!
		_ = s6c_press_key(v, plat, .Escape)
		ime.text_buffer_clear(&v.shell.composer)
		ui.shell_insert_text(&v.shell, &v.store, "@src/main", .Paste)
		flush_shell_effects(v)
		testing.expect(t, !v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		view_commit_ime_text(v, ".")
		testing.expect(t, !v.shell.mention_popup.open, "E2: IME committing '.' after recognized mention must NOT open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before)
		view_commit_ime_text(v, "o")
		testing.expect(t, v.shell.mention_popup.open, "E2: IME committing 'o' invalidating mention MUST open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)

		// E2c: Already-open popup is NOT affected when typing `.` after remembered `src/main`!
		_ = s6c_press_key(v, plat, .Escape)
		ime.text_buffer_clear(&v.shell.composer)
		view_insert_text(v, "@src/main")
		testing.expect(t, v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		view_insert_text(v, ".")
		testing.expect(t, v.shell.mention_popup.open, "E2: already-open popup must stay open when typing '.'")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)
		testing.expect_value(t, v.shell.mention_popup.last_query, "src/main.")

		// E2d: A recognized mention earlier in the text does NOT suppress a separate `@other` later!
		_ = s6c_press_key(v, plat, .Escape)
		ime.text_buffer_clear(&v.shell.composer)
		ui.shell_insert_text(&v.shell, &v.store, "@src/a.md ", .Paste)
		flush_shell_effects(v)
		testing.expect(t, !v.shell.mention_popup.open)
		searches_before = s6c_count_transport_method(hs, "files.search")
		view_insert_text(v, "@other")
		testing.expect(t, v.shell.mention_popup.open, "E2: separate @other after recognized @src/a.md must open popup")
		testing.expect_value(t, s6c_count_transport_method(hs, "files.search"), searches_before + 1)
		testing.expect_value(t, v.shell.mention_popup.last_query, "other")
	}
}
