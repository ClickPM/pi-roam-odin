package pi_odin

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import ime "ime"
import proto "proto"
import ui "ui"

// S6-B comprehensive verification suite (B1–B12) across both macOS and Windows platforms.

SHARED_FIXTURE_TRANSCRIPT_USAGE :: #load("../../plugin/test/fixtures/transcript.entries.usage.json")
SHARED_FIXTURE_SESSION_DOCK     :: #load("../../plugin/test/fixtures/session.dock.json")

S6B_Host_State :: struct {
	base:           Mock_Host_State,
	alloc:          runtime.Allocator,
	open_externals: [dynamic]string,
}

@(private = "file")
s6b_host_destroy :: proc(hs: ^S6B_Host_State) {
	mock_host_destroy(&hs.base)
	for s in hs.open_externals do delete(s)
	delete(hs.open_externals)
}

@(private = "file")
s6b_make_callbacks :: proc(hs: ^S6B_Host_State) -> Host_Callbacks {
	hs.alloc = context.allocator
	cb := make_mock_callbacks(&hs.base)
	cb.user_data = hs
	cb.open_external = proc "c" (ud: rawptr, url: Str) {
		st := (^S6B_Host_State)(ud)
		context = runtime.default_context()
		context.allocator = st.alloc
		append(&st.open_externals, strings.clone(str_to_string(url)))
	}
	return cb
}

@(private = "file")
s6b_set_text :: proc(buf: ^ime.Text_Buffer, text: string) {
	ime.text_buffer_clear(buf)
	if len(text) > 0 {
		ime.text_buffer_insert(buf, text, .Paste)
	}
}

@(private = "file")
s6b_setup_view :: proc(hs: ^S6B_Host_State, platform: proto.Platform_Kind, w: f32 = 1440.0, h: f32 = 900.0) -> (eng: ^Engine, v: ^View) {
	cb := s6b_make_callbacks(hs)
	eng = engine_create(cb)
	desc := Surface_Desc{
		struct_size = size_of(Surface_Desc),
		kind        = platform == .Windows ? .Swap_Chain_Panel : .Metal_Layer,
		width       = w,
		height      = h,
		scale       = 1.0,
	}
	v = view_create(eng, desc)
	ui.shell_set_language_pref(&v.shell, .En)
	view_set_active(v, true)
	view_set_focus(v, true)

	ctx_msg := platform == .Windows ? `{"type":"host","platform":"windows","dark":true,"backdrop":"none"}` : `{"type":"host","platform":"macos","dark":true,"backdrop":"none"}`
	view_handle_page_message(v, ctx_msg)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Test Pi","rootWorkspace":"ws_root","userName":"Ann"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"Alpha"}],"rows":[{"id":"ses_1","title":"Alpha Session","projectId":"p1","run":"idle","updatedAt":1766563200000,"mainConversation":"1"},{"id":"ses_2","title":"Beta Session","projectId":"p1","run":"idle","updatedAt":1766563100000,"mainConversation":"1"}]}}`, s_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
	v.shell.composer_focused = true
	v.dirty = true
	_ = view_render_frame(v, 1.0)
	return eng, v
}

@(private = "file")
s6b_destroy_view :: proc(eng: ^Engine, v: ^View, hs: ^S6B_Host_State) {
	view_destroy(v)
	engine_destroy(eng)
	s6b_host_destroy(hs)
}

@(private = "file")
s6b_find_box :: proc(v: ^View, id: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
		if ui.ui_key_eq(ui.ui_key_from_string(seed, id), b.key) {
			return b
		}
	}
	return nil
}

@(private = "file")
s6b_find_menu_item_box :: proc(v: ^View, label: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Menuitem && b.aria.label == label {
			return b
		}
	}
	return nil
}

// ============================================================================
// B1: Selected text hidden during IME preedit (forward, backward, multi-line, palette, cancel, 1-step undo)
// ============================================================================

@(test)
test_s6b_b1_selection_hidden_during_ime_preedit :: proc(t: ^testing.T) {
	buf: ime.Text_Buffer
	comp: ime.Composition
	defer {
		ime.text_buffer_destroy(&buf)
		ime.composition_destroy(&comp)
	}

	s6b_set_text(&buf, "hello world")

	// 1. Forward selection ("world": anchor=6, cursor=11) + preedit "shijie" -> displays "hello shijie"
	ime.text_buffer_set_selection(&buf, 6, 11)
	ime.composition_set(&comp, "shijie", 6, 0)
	disp := ime.build_display_text(&buf, &comp, context.temp_allocator)
	testing.expect_value(t, disp.full_text, "hello shijie")
	testing.expect_value(t, disp.preedit_start, 6)
	testing.expect_value(t, disp.preedit_end, 12)
	testing.expect_value(t, disp.caret_byte, 12)
	// Underlying buffer & selection remain untouched until commit!
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world")
	testing.expect_value(t, buf.anchor, 6)
	testing.expect_value(t, buf.cursor, 11)

	// Cancel composition -> original text & selection intact!
	ime.composition_destroy(&comp)
	disp2 := ime.build_display_text(&buf, &comp, context.temp_allocator)
	testing.expect_value(t, disp2.full_text, "hello world")
	testing.expect_value(t, buf.anchor, 6)
	testing.expect_value(t, buf.cursor, 11)

	// 2. Backward selection (anchor=11, cursor=6) + preedit "shijie" -> displays "hello shijie"
	ime.text_buffer_set_selection(&buf, 11, 6)
	ime.composition_set(&comp, "shijie", 6, 0)
	disp_b := ime.build_display_text(&buf, &comp, context.temp_allocator)
	testing.expect_value(t, disp_b.full_text, "hello shijie")
	testing.expect_value(t, disp_b.preedit_start, 6)
	testing.expect_value(t, disp_b.caret_byte, 12)

	// Commit replaces selection in ONE undo step!
	ime.composition_destroy(&comp)
	ime.text_buffer_insert(&buf, "世界", .Ime_Commit)
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello 世界")
	testing.expect(t, ime.text_buffer_undo(&buf), "B1: IME commit replacing selection must undo in 1 step")
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world")

	// 3. Multi-line selection hidden during preedit
	s6b_set_text(&buf, "line1 alpha\nline2 beta\nline3 gamma")
	a := strings.index(ime.text_buffer_string(&buf), "alpha")
	b := strings.index(ime.text_buffer_string(&buf), "beta") + len("beta")
	ime.text_buffer_set_selection(&buf, a, b)
	ime.composition_set(&comp, "nihao", 5, 0)
	disp_ml := ime.build_display_text(&buf, &comp, context.temp_allocator)
	testing.expect_value(t, disp_ml.full_text, "line1 nihao\nline3 gamma")
	testing.expect_value(t, disp_ml.preedit_start, a)

	// 4. Command Palette uses the same `build_display_text`
	hs: S6B_Host_State
	eng, v := s6b_setup_view(&hs, .MacOS)
	defer s6b_destroy_view(eng, v, &hs)
	ui.palette_open(&v.shell.palette, 2.0, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Root)
	s6b_set_text(&v.shell.palette.query, "open file")
	ime.text_buffer_set_selection(&v.shell.palette.query, 5, 9) // "file"
	view_set_ime_composition(v, "wenjian", 7, 0)
	pdisp := ime.build_display_text(&v.shell.palette.query, &v.shell.ime_comp, context.temp_allocator)
	testing.expect_value(t, pdisp.full_text, "open wenjian")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "open file")
}

// ============================================================================
// B2: Double-click hits character under cursor (mixed ASCII/CJK, soft wrap, Transcript, File, Diff, single-click unchanged)
// ============================================================================

@(test)
test_s6b_b2_double_click_character_hit_and_soft_wrap :: proc(t: ^testing.T) {
	hs: S6B_Host_State
	eng, v := s6b_setup_view(&hs, .MacOS)
	defer s6b_destroy_view(eng, v, &hs)

	ed_font := ui.UI_Font_Spec{size_dp = ui.EDITOR_FONT_SIZE_DP}

	// 1. Composer: mixed ASCII/CJK line — double-clicking left & right halves of every character selects the same word.
	line_txt := "alpha 世界 beta"
	s6b_set_text(&v.shell.composer, line_txt)
	v.shell.composer_focused = true
	v.dirty = true
	_ = view_render_frame(v, 2.0)

	ed_box := v.shell.composer_editor.last_box
	testing.expect(t, ed_box != nil)
	if ed_box == nil do return

	y_mid := ed_box.rect.y0 + ed_box.style.padding[1] + ui.EDITOR_LINE_H_DP * 0.5
	x_origin := ed_box.rect.x0 + ed_box.style.padding[0]
	for off := 0; off < len(line_txt); {
		r, rlen := utf8.decode_rune_in_string(line_txt[off:])
		if rlen <= 0 do break
		x0 := ui.ui_measure_text(&v.shell.ui, line_txt[:off], ed_font)
		x1 := ui.ui_measure_text(&v.shell.ui, line_txt[:off + rlen], ed_font)
		cw := x1 - x0
		if cw > 2.0 {
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x_origin + x0 + cw * 0.25, y = y_mid, click_count = 2, timestamp_sec = 2.1})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x_origin + x0 + cw * 0.25, y = y_mid, click_count = 2, timestamp_sec = 2.11})
			lo_l, hi_l := ime.text_buffer_selection_range(&v.shell.composer)
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x_origin + x0 + cw * 0.75, y = y_mid, click_count = 2, timestamp_sec = 2.2})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x_origin + x0 + cw * 0.75, y = y_mid, click_count = 2, timestamp_sec = 2.21})
			lo_r, hi_r := ime.text_buffer_selection_range(&v.shell.composer)
			testing.expectf(t, lo_l == lo_r && hi_l == hi_r, "B2: left/right half of rune %q at byte %d must select same word (%d..%d vs %d..%d)", r, off, lo_l, hi_l, lo_r, hi_r)
			exp_lo, exp_hi := ime.word_bounds_in_text(line_txt, off)
			testing.expectf(t, lo_r == exp_lo && hi_r == exp_hi, "B2: right half of rune %q must select %q (got %q)", r, line_txt[exp_lo:exp_hi], line_txt[lo_r:hi_r])
		}
		off += rlen
	}

	// Single-click still uses nearest boundary: left half of 'w' -> before 'w', right half of 'w' -> after 'w'.
	s6b_set_text(&v.shell.composer, "world")
	v.dirty = true
	_ = view_render_frame(v, 2.3)
	ed_box = v.shell.composer_editor.last_box
	x_origin = ed_box.rect.x0 + ed_box.style.padding[0]
	y_mid = ed_box.rect.y0 + ed_box.style.padding[1] + ui.EDITOR_LINE_H_DP * 0.5
	w0 := ui.ui_measure_text(&v.shell.ui, "w", ed_font)
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x_origin + w0 * 0.2, y = y_mid, click_count = 1, timestamp_sec = 2.31})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x_origin + w0 * 0.2, y = y_mid, click_count = 1, timestamp_sec = 2.32})
	testing.expect_value(t, v.shell.composer.cursor, 0)
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = x_origin + w0 * 0.8, y = y_mid, click_count = 1, timestamp_sec = 2.33})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = x_origin + w0 * 0.8, y = y_mid, click_count = 1, timestamp_sec = 2.34})
	testing.expect_value(t, v.shell.composer.cursor, 1)

	// 2. Soft-wrapped line: double-clicking right of first wrapped line selects THAT line's last word.
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.35, 0)
	wrap_txt := "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen"
	s6b_set_text(&v.shell.composer, wrap_txt)
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	ed_box = v.shell.composer_editor.last_box
	testing.expect(t, len(v.shell.composer_editor.wrap.lines) >= 2, "B2: text must soft-wrap to >=2 lines")
	if len(v.shell.composer_editor.wrap.lines) >= 2 {
		ln0 := v.shell.composer_editor.wrap.lines[0]
		ln0_trimmed := strings.trim_right(wrap_txt[ln0.start:ln0.end], " \t")
		last_sp := strings.last_index_byte(ln0_trimmed, ' ')
		expected_last_word := last_sp >= 0 ? ln0_trimmed[last_sp + 1:] : ln0_trimmed
		y0_mid := ed_box.rect.y0 + ed_box.style.padding[1] + ui.EDITOR_LINE_H_DP * 0.5
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = ed_box.rect.x1 - 4.0, y = y0_mid, click_count = 2, timestamp_sec = 2.51})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = ed_box.rect.x1 - 4.0, y = y0_mid, click_count = 2, timestamp_sec = 2.52})
		lo, hi := ime.text_buffer_selection_range(&v.shell.composer)
		testing.expect_value(t, wrap_txt[lo:hi], expected_last_word)
	}

	// 3. Transcript Markdown double-click on right half of word's last rune selects the word (not following space).
	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	tr_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[{"id":"m1","role":"assistant","text":"hello world next"}]}}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)tr_snap, true)
	ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
	v.dirty = true
	_ = view_render_frame(v, 2.7)
	found_tr := false
	md_font := ui.UI_Font_Spec{size_dp = 12.0}
	for tgt in v.shell.sel_targets {
		if tgt.region == .Transcript && tgt.md_fd != nil && tgt.md_fd.cache != nil && len(tgt.md_fd.cache.blocks) > 0 && tgt.content_box != nil {
			cb := &tgt.md_fd.cache.blocks[0]
			if len(cb.lines) > 0 {
				ln := cb.lines[0]
				w_hell := ui.ui_measure_text(&v.shell.ui, "hell", md_font)
				w_hello := ui.ui_measure_text(&v.shell.ui, "hello", md_font)
				px := tgt.content_box.rect.x0 + w_hell + (w_hello - w_hell) * 0.85
				py := tgt.content_box.rect.y0 + ln.y0 + (ln.y1 - ln.y0) * 0.5
				_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 2.71})
				_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 2.72})
				_ = view_render_frame(v, 2.73)
				_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .C), modifiers = 8})
				testing.expect_value(t, hs.base.clipboard, "hello")
				found_tr = true
				break
			}
		}
	}
	testing.expect(t, found_tr, "B2: transcript target must be hit-tested")

	// 4. File Viewer double-click on right half of word's last rune selects "token" (not following space).
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.50, 1)
	v.dirty = true
	_ = view_render_frame(v, 2.75)
	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"files.tree","data":{"session":"ses_1","path":"/repo","entries":[{"name":"demo.odin","path":"/repo/demo.odin","kind":"file","size":24}]}}`, ft_sub)
	view_handle_transport_frame(v, transmute([]u8)ft_snap, true)
	v.store.open_file_session = strings.clone("ses_1")
	v.store.open_file_path = strings.clone("/repo/demo.odin")
	v.store.open_file_content = strings.clone("token value\nsecond line\n")
	v.store.open_file_status = .Ready
	v.store.open_file_rev += 1
	v.dirty = true
	_ = view_render_frame(v, 2.8)
	found_file := false
	for tgt in v.shell.sel_targets {
		if tgt.region == .File && tgt.content_box != nil && tgt.file_cache != nil && len(tgt.file_cache.lines) > 0 {
			w_toke := ui.ui_measure_text(&v.shell.ui, "toke", tgt.code_font)
			w_token := ui.ui_measure_text(&v.shell.ui, "token", tgt.code_font)
			code_x0 := tgt.content_box.rect.x0 + 38.0
			px := code_x0 + w_toke + (w_token - w_toke) * 0.85
			py := tgt.content_box.rect.y0 + tgt.file_cache.y_offsets[0] + 8.0
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 2.81})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 2.82})
			_ = view_render_frame(v, 2.83)
			_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .C), modifiers = 8})
			testing.expect_value(t, hs.base.clipboard, "token")
			found_file = true
			break
		}
	}
	testing.expect(t, found_file, "B2: File viewer target must be hit-tested")

	// 5. Diff Viewer double-click on right half of word's last rune selects "delta" (not following space).
	v.shell.panes.groups[1].active_tab = .Changes
	v.dirty = true
	_ = view_render_frame(v, 2.85)
	gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status), context.temp_allocator)
	gs_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"git.status","data":{"session":"ses_1","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"main","changedFiles":[{"path":"a.odin","status":"M","additions":1,"deletions":0}]}}`, gs_sub)
	view_handle_transport_frame(v, transmute([]u8)gs_snap, true)
	v.dirty = true
	_ = view_render_frame(v, 2.86)
	_ = view_render_frame(v, 3.05) // 150ms dwell wakeup dispatches git.patch
	gp_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	testing.expect(t, len(gp_cid) > 0, "B2: git.patch call must be dispatched after dwell")
	gp_res := tjson_id(`{"kind":"result","callId":"%s","data":{"text":"diff --git a/a.odin b/a.odin\n--- a/a.odin\n+++ b/a.odin\n@@ -1,1 +1,2 @@\n+delta gamma\n","cut":false}}`, gp_cid)
	view_handle_transport_frame(v, transmute([]u8)gp_res, true)
	v.dirty = true
	_ = view_render_frame(v, 3.10)
	found_diff := false
	for tgt in v.shell.sel_targets {
		if tgt.region == .Diff && tgt.content_box != nil && tgt.diff_wrap != nil && len(tgt.diff_wrap.rows) >= 2 {
			w_delt := ui.ui_measure_text(&v.shell.ui, "delt", tgt.code_font)
			w_delta := ui.ui_measure_text(&v.shell.ui, "delta", tgt.code_font)
			code_x0 := tgt.content_box.rect.x0 + ui.CHANGES_GUTTER_TOTAL_W_DP + 4.0
			px := code_x0 + w_delt + (w_delta - w_delt) * 0.85
			py := tgt.content_box.rect.y0 + tgt.diff_wrap.y_offsets[1] + 8.0
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 3.11})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = px, y = py, click_count = 2, timestamp_sec = 3.12})
			_ = view_render_frame(v, 3.13)
			_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .C), modifiers = 8})
			testing.expect_value(t, hs.base.clipboard, "delta")
			found_diff = true
			break
		}
	}
	testing.expect(t, found_diff, "B2: Diff viewer target must be hit-tested")
}

// ============================================================================
// B4: macOS Cmd+Backspace at line start deletes preceding newline line-by-line
// ============================================================================

@(test)
test_s6b_b4_macos_cmd_backspace_line_start :: proc(t: ^testing.T) {
	hs: S6B_Host_State
	eng, v := s6b_setup_view(&hs, .MacOS)
	defer s6b_destroy_view(eng, v, &hs)

	s6b_set_text(&v.shell.composer, "first\nsecond\n")
	testing.expect_value(t, v.shell.composer.cursor, len("first\nsecond\n"))

	bksp := ui.key_code_for(.MacOS, .Backspace)
	consumed1 := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = bksp, modifiers = 8})
	testing.expect(t, consumed1)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first\nsecond")
	consumed2 := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = bksp, modifiers = 8})
	testing.expect(t, consumed2)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first\n")
	consumed3 := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = bksp, modifiers = 8})
	testing.expect(t, consumed3)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first")
}

// ============================================================================
// B5: Editor right-click context menu (Composer & Answer, both macOS & Windows)
// ============================================================================

@(test)
test_s6b_b5_editor_right_click_context_menu :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		hs: S6B_Host_State
		eng, v := s6b_setup_view(&hs, plat)
		defer s6b_destroy_view(eng, v, &hs)

		s6b_set_text(&v.shell.composer, "hello world")
		ime.text_buffer_set_selection(&v.shell.composer, 6, 11) // "world"
		v.shell.composer_focused = true
		v.dirty = true
		_ = view_render_frame(v, 2.0)

		cr := v.shell.composer_text_rect
		rx := cr.x0 + 30.0
		ry := (cr.y0 + cr.y1) * 0.5

		// Right-click with selection: menu opens with Cut/Copy/Paste enabled, selection preserved!
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = rx, y = ry, timestamp_sec = 2.1})
		testing.expect(t, v.shell.menu.open, "B5: right-click in Composer must open menu")
		testing.expect(t, v.shell.menu.has_editor_edit && v.shell.menu.editor_has_selection)
		lo, hi := ime.text_buffer_selection_range(&v.shell.composer)
		testing.expect_value(t, lo, 6)
		testing.expect_value(t, hi, 11)
		testing.expect(t, len(v.shell.menu.levels[0].items) >= 4)
		testing.expect_value(t, v.shell.menu.levels[0].items[0].action.kind, ui.Menu_Action_Kind.Edit_Cut)
		testing.expect_value(t, v.shell.menu.levels[0].items[1].action.kind, ui.Menu_Action_Kind.Edit_Copy)
		testing.expect_value(t, v.shell.menu.levels[0].items[2].action.kind, ui.Menu_Action_Kind.Edit_Paste)
		testing.expect(t, v.shell.menu.levels[0].items[3].separator)
		testing.expect(t, !v.shell.menu.levels[0].items[0].disabled && !v.shell.menu.levels[0].items[1].disabled && !v.shell.menu.levels[0].items[2].disabled)

		// Click Copy -> writes "world" to clipboard and restores Composer focus!
		_ = view_render_frame(v, 2.15)
		copy_box := s6b_find_menu_item_box(v, ui.shell_tr(&v.shell, .Common_Copy))
		testing.expect(t, copy_box != nil)
		if copy_box != nil {
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = (copy_box.rect.x0 + copy_box.rect.x1) * 0.5, y = (copy_box.rect.y0 + copy_box.rect.y1) * 0.5, timestamp_sec = 2.2})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = (copy_box.rect.x0 + copy_box.rect.x1) * 0.5, y = (copy_box.rect.y0 + copy_box.rect.y1) * 0.5, timestamp_sec = 2.21})
		}
		testing.expect_value(t, hs.base.clipboard, "world")
		testing.expect(t, v.shell.composer_focused)

		// Right-click again and click Cut -> removes "world" and copies it!
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = rx, y = ry, timestamp_sec = 2.3})
		_ = view_render_frame(v, 2.35)
		cut_box := s6b_find_menu_item_box(v, ui.shell_tr(&v.shell, .Common_Cut))
		testing.expect(t, cut_box != nil)
		if cut_box != nil {
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = (cut_box.rect.x0 + cut_box.rect.x1) * 0.5, y = (cut_box.rect.y0 + cut_box.rect.y1) * 0.5, timestamp_sec = 2.4})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = (cut_box.rect.x0 + cut_box.rect.x1) * 0.5, y = (cut_box.rect.y0 + cut_box.rect.y1) * 0.5, timestamp_sec = 2.41})
		}
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello ")
		testing.expect(t, v.shell.composer_focused)

		// Right-click with NO selection -> Cut & Copy disabled, Paste enabled!
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = rx, y = ry, timestamp_sec = 2.5})
		testing.expect(t, v.shell.menu.open && v.shell.menu.has_editor_edit && !v.shell.menu.editor_has_selection)
		testing.expect(t, v.shell.menu.levels[0].items[0].disabled)
		testing.expect(t, v.shell.menu.levels[0].items[1].disabled)
		testing.expect(t, !v.shell.menu.levels[0].items[2].disabled)

		// Click Paste -> pastes clipboard ("world") back into Composer!
		_ = view_render_frame(v, 2.55)
		paste_box := s6b_find_menu_item_box(v, ui.shell_tr(&v.shell, .Common_Paste))
		testing.expect(t, paste_box != nil)
		if paste_box != nil {
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = (paste_box.rect.x0 + paste_box.rect.x1) * 0.5, y = (paste_box.rect.y0 + paste_box.rect.y1) * 0.5, timestamp_sec = 2.6})
			_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = (paste_box.rect.x0 + paste_box.rect.x1) * 0.5, y = (paste_box.rect.y0 + paste_box.rect.y1) * 0.5, timestamp_sec = 2.61})
		}
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello world")
		testing.expect(t, v.shell.composer_focused)
	}
}

// ============================================================================
// B6: Send & Stop keys (Alt+Enter / Opt+Enter follow-up, AltGr ignored, Cmd/Ctrl+Enter unhandled,
// Esc stop conditions + Esc label parity, Send Mode menu shortcut)
// ============================================================================

@(test)
test_s6b_b6_send_and_stop_keys_mac_and_win :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		hs: S6B_Host_State
		eng, v := s6b_setup_view(&hs, plat)
		defer s6b_destroy_view(eng, v, &hs)

		tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
		busy_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"busy","entries":[{"id":"e1","role":"user","text":"Start"}]}}`, tr_sub)
		view_handle_transport_frame(v, transmute([]u8)busy_snap, true)
		v.dirty = true
		_ = view_render_frame(v, 2.0)

		enter_k := ui.key_code_for(plat, .Enter)
		kp_enter_k := ui.key_code_for(plat, .Numpad_Enter)
		esc_k := ui.key_code_for(plat, .Escape)

		// 1. Composer empty while Busy: Stop button shows "Esc"
		testing.expect(t, s6b_find_box(v, "##composer_stop_esc") != nil, "B6: Stop button must show Esc when Composer is empty")

		// 2. Composer has text: Stop button hides "Esc", and pressing Esc neither stops nor clears text!
		s6b_set_text(&v.shell.composer, "queued note")
		v.dirty = true
		_ = view_render_frame(v, 2.1)
		testing.expect(t, s6b_find_box(v, "##composer_stop_esc") == nil, "B6: Stop button must hide Esc when Composer has text")
		before_tx := len(hs.base.transport_sends)
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = esc_k, modifiers = 0})
		testing.expect_value(t, len(hs.base.transport_sends), before_tx)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued note")

		// 3. Composer empty with active IME preedit: Stop button hides "Esc", and pressing Esc does NOT stop!
		ime.text_buffer_clear(&v.shell.composer)
		view_set_ime_composition(v, "zhongwen", 8, 0)
		v.dirty = true
		_ = view_render_frame(v, 2.2)
		testing.expect(t, s6b_find_box(v, "##composer_stop_esc") == nil, "B6: Stop button must hide Esc while IME composing")
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = esc_k, modifiers = 0})
		testing.expect_value(t, len(hs.base.transport_sends), before_tx)
		// Opt/Alt+Enter while composing must NOT send!
		_ = view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = enter_k, modifiers = 4})
		testing.expect_value(t, len(hs.base.transport_sends), before_tx)
		ime.composition_destroy(&v.shell.ime_comp)

		// 4. Cmd+Enter (macOS) / Ctrl+Enter (Windows) is NOT handled in Composer!
		s6b_set_text(&v.shell.composer, "test follow up")
		cmd_mod: u32 = plat == .MacOS ? 8 : 2
		cmd_consumed := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = enter_k, modifiers = cmd_mod})
		testing.expect(t, !cmd_consumed, "B6: Cmd/Ctrl+Enter must remain unhandled in Composer")
		testing.expect_value(t, len(hs.base.transport_sends), before_tx)

		// 5. AltGr (Ctrl+Alt, mods=6) must NOT trigger Opt/Alt+Enter!
		altgr_consumed := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = enter_k, modifiers = 6})
		testing.expect(t, !altgr_consumed, "B6: Ctrl+Alt+Enter (AltGr) must not trigger follow-up")
		testing.expect_value(t, len(hs.base.transport_sends), before_tx)

		// 6. Opt/Alt+Enter (mods=4) sends mode="follow-up" without changing `sh.send_mode` (.Steer)!
		v.shell.send_mode = .Steer
		opt_consumed := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = enter_k, modifiers = 4})
		testing.expect(t, opt_consumed)
		testing.expect_value(t, v.shell.send_mode, proto.Send_Mode.Steer)
		testing.expect(t, len(hs.base.transport_sends) == before_tx + 1)
		last_msg := hs.base.transport_sends[len(hs.base.transport_sends) - 1]
		testing.expect(t, strings.contains(last_msg, `"method":"transcript.send"`) && strings.contains(last_msg, `"mode":"follow-up"`),
			"B6: Opt/Alt+Enter must send mode=follow-up")

		// Keypad Enter with mods=4 also sends follow-up without changing .Chat!
		v.shell.send_mode = .Chat
		s6b_set_text(&v.shell.composer, "second follow up")
		kp_consumed := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = kp_enter_k, modifiers = 4})
		testing.expect(t, kp_consumed)
		testing.expect_value(t, v.shell.send_mode, proto.Send_Mode.Chat)
		last_msg2 := hs.base.transport_sends[len(hs.base.transport_sends) - 1]
		testing.expect(t, strings.contains(last_msg2, `"mode":"follow-up"`))

		// 7. Composer is now empty while Busy -> Esc triggers `transcript.stop`!
		before_stop := len(hs.base.transport_sends)
		v.dirty = true
		_ = view_render_frame(v, 2.3)
		testing.expect(t, s6b_find_box(v, "##composer_stop_esc") != nil)
		esc_consumed := view_handle_key(v, Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = esc_k, modifiers = 0})
		testing.expect(t, esc_consumed)
		testing.expect(t, len(hs.base.transport_sends) == before_stop + 1)
		testing.expect(t, strings.contains(hs.base.transport_sends[len(hs.base.transport_sends) - 1], `"method":"transcript.stop"`))

		// 8. Send Mode dropdown shows platform-correct shortcut on follow-up row!
		ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{400, 800, 440, 828}, 1440, 900, 2.4, "", &v.store, &v.shell.i18n, v.shell.send_mode)
		expected_sc := plat == .Windows ? "Alt+Enter" : "⌥Enter"
		found_fu := false
		for opt in v.shell.dropdown.options {
			if opt.action.kind == .Set_Send_Mode && opt.action.send_mode == .Follow_Up {
				testing.expect_value(t, opt.shortcut, expected_sc)
				found_fu = true
			}
		}
		testing.expect(t, found_fu, "B6: Send Mode dropdown must annotate follow-up shortcut")
		ui.dropdown_close(&v.shell.dropdown)
	}
}

// ============================================================================
// B7 & B8: Fixtures, missing fields, session switch clearing, formatting edge cases,
// width breakpoints (>560, <=560, <=430), ring colors (0/unknown/80%/95%), Session Info Overview click
// ============================================================================

@(test)
test_s6b_b7_b8_fixtures_usage_formats_and_breakpoints :: proc(t: ^testing.T) {
	// 1. Formatting edge cases
	testing.expect_value(t, ui.format_token_count(0), "0")
	testing.expect_value(t, ui.format_token_count(980), "980")
	testing.expect_value(t, ui.format_token_count(9300), "9.3K")
	testing.expect_value(t, ui.format_token_count(124000), "124K")
	testing.expect_value(t, ui.format_token_count(1000000), "1M")

	testing.expect_value(t, ui.format_cost_short(0.0), "$0.00")
	testing.expect_value(t, ui.format_cost_short(0.0004), "<$0.01")
	testing.expect_value(t, ui.format_cost_short(0.0099), "<$0.01")
	testing.expect_value(t, ui.format_cost_short(0.01), "$0.01")
	testing.expect_value(t, ui.format_cost_short(0.42), "$0.42")
	testing.expect_value(t, ui.format_cost_short(99.99), "$99.99")
	testing.expect_value(t, ui.format_cost_short(99.995), "$100")
	testing.expect_value(t, ui.format_cost_short(123.4), "$123")
	testing.expect_value(t, ui.format_cost_short(1200.0), "$1.2K")

	// 2. Shared cross-end fixtures (`transcript.entries.usage.json` & `session.dock.json`)
	{
		st: proto.Stream_Store
		proto.store_init(&st)
		defer proto.store_destroy(&st)
		proto.store_begin_topic_sub(&st, .Transcript_Entries, "s20")
		ev1 := proto.parse_stream_frame(&st, SHARED_FIXTURE_TRANSCRIPT_USAGE, true)
		testing.expect_value(t, ev1.kind, proto.Stream_Event_Kind.Transcript_Updated)
		testing.expect(t, st.transcript_has_usage)
		testing.expect(t, st.transcript_usage.has_context_tokens)
		testing.expect_value(t, st.transcript_usage.context_tokens, 124000)
		testing.expect(t, st.transcript_usage.has_cache_hit_rate)
		testing.expect(t, abs(st.transcript_usage.cache_hit_rate - 0.97) < 1e-6)
		testing.expect(t, abs(st.transcript_usage.cost_usd - 0.42) < 1e-6)

		proto.store_begin_topic_sub(&st, .Session_Dock, "s21")
		ev2 := proto.parse_stream_frame(&st, SHARED_FIXTURE_SESSION_DOCK, true)
		testing.expect_value(t, ev2.kind, proto.Stream_Event_Kind.Dock_Updated)
		testing.expect_value(t, st.session_dock.session, "ses_alpha_1")
		testing.expect(t, st.session_dock.has_subagents)
		testing.expect_value(t, st.session_dock.subagents.total, 3)
		testing.expect_value(t, st.session_dock.subagents.running, 2)
		testing.expect_value(t, st.session_dock.subagents.failed, 1)
		testing.expect(t, st.session_dock.has_elevations)
		testing.expect_value(t, st.session_dock.elevations, 2)

		// Omitted fields stay omitted
		_ = proto.parse_stream_frame(&st, transmute([]u8)string(`{"kind":"ops","subId":"s21","ops":[{"op":"replace_dock","session":"ses_alpha_1"}]}`), true)
		testing.expect(t, !st.session_dock.has_subagents && !st.session_dock.has_elevations)

		// Switching active session clears usage & dock immediately
		proto.store_set_active_session(&st, "ses_alpha_1")
		_ = proto.parse_stream_frame(&st, SHARED_FIXTURE_TRANSCRIPT_USAGE, true)
		_ = proto.parse_stream_frame(&st, SHARED_FIXTURE_SESSION_DOCK, true)
		proto.store_set_active_session(&st, "ses_other")
		testing.expect(t, !st.transcript_has_usage)
		testing.expect(t, !st.session_dock.has_subagents && !st.session_dock.has_elevations)
	}

	// 3. Width breakpoints, ring states, (sub) billing, and clicking Context -> Session Info Overview
	hs: S6B_Host_State
	eng, v := s6b_setup_view(&hs, .MacOS, 1440, 900)
	defer s6b_destroy_view(eng, v, &hs)

	ml_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Models_List), context.temp_allocator)
	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	ml_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"models.list","data":{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high","billing":"subscription"},"canSet":true,"providers":[{"provider":"p1","name":"Anthropic","providerName":"Anthropic","models":[{"model":"m1","name":"Claude Opus 4.6","reasoning":true,"contextWindow":1000000}]}]}}`, ml_sub)
	tr_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[],"usage":{"contextTokens":124000,"cacheHitRate":0.97,"costUsd":0.42}}}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)ml_snap, true)
	view_handle_transport_frame(v, transmute([]u8)tr_snap, true)

	// Wide (>560dp): all 3 figures + (sub) visible, accent ring
	ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
	v.dirty = true
	_ = view_render_frame(v, 2.0)
	testing.expect(t, s6b_find_box(v, "##composer_ctx_btn") != nil)
	testing.expect(t, s6b_find_box(v, "##composer_cache_lbl") != nil)
	testing.expect(t, s6b_find_box(v, "##composer_cost_lbl") != nil)
	testing.expect(t, s6b_find_box(v, "##composer_cost_sub") != nil)
	testing.expect_value(t, s6b_find_box(v, "##composer_ctx_lbl").text, "124K/1M")
	testing.expect_value(t, v.shell.composer_ctx_ring_data.arc_col, v.shell.theme.accent_color)

	// Medium (<=560dp and >430dp): cache hidden, context & cost visible
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.45, 0)
	v.dirty = true
	_ = view_render_frame(v, 2.1)
	testing.expect(t, s6b_find_box(v, "##composer_ctx_btn") != nil)
	testing.expect(t, s6b_find_box(v, "##composer_cache_lbl") == nil)
	testing.expect(t, s6b_find_box(v, "##composer_cost_lbl") != nil)

	// Narrow (<=430dp): only context visible
	ui.panes_set_root_ratio(&v.shell.panes, 0.35)
	v.dirty = true
	_ = view_render_frame(v, 2.2)
	testing.expect(t, s6b_find_box(v, "##composer_ctx_btn") != nil)
	testing.expect(t, s6b_find_box(v, "##composer_cache_lbl") == nil)
	testing.expect(t, s6b_find_box(v, "##composer_cost_lbl") == nil)

	// Ring warning (80%) & error (95%) & unknown context & 0 tokens
	_ = proto.parse_stream_frame(&v.store, transmute([]u8)tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_usage","usage":{"contextTokens":800000,"costUsd":0}}]}`, tr_sub), true)
	v.dirty = true
	_ = view_render_frame(v, 2.3)
	testing.expect_value(t, v.shell.composer_ctx_ring_data.arc_col, v.shell.theme.status_yellow)

	_ = proto.parse_stream_frame(&v.store, transmute([]u8)tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_usage","usage":{"contextTokens":950000,"costUsd":0}}]}`, tr_sub), true)
	v.dirty = true
	_ = view_render_frame(v, 2.4)
	testing.expect_value(t, v.shell.composer_ctx_ring_data.arc_col, v.shell.theme.status_red)

	_ = proto.parse_stream_frame(&v.store, transmute([]u8)tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_usage","usage":{"costUsd":0}}]}`, tr_sub), true)
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	testing.expect_value(t, s6b_find_box(v, "##composer_ctx_lbl").text, "–/1M")
	testing.expect_value(t, v.shell.composer_ctx_ring_data.fraction, f32(0.0))

	_ = proto.parse_stream_frame(&v.store, transmute([]u8)tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_usage","usage":{"contextTokens":0,"costUsd":0}}]}`, tr_sub), true)
	v.dirty = true
	_ = view_render_frame(v, 2.6)
	testing.expect_value(t, s6b_find_box(v, "##composer_ctx_lbl").text, "0/1M")

	// Clicking Context button opens Session Info on Overview tab (and clicking again reuses it without duplicating)
	ctx_btn := s6b_find_box(v, "##composer_ctx_btn")
	cx := (ctx_btn.rect.x0 + ctx_btn.rect.x1) * 0.5
	cy := (ctx_btn.rect.y0 + ctx_btn.rect.y1) * 0.5
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = cx, y = cy, timestamp_sec = 2.7})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = cx, y = cy, timestamp_sec = 2.71})
	testing.expect_value(t, v.shell.session_info_tab, ui.Session_Info_Tab.Overview)
	testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Session_Info)
	sinfo_tabs := 0
	for tb in v.shell.panes.groups[1].tabs {
		if tb == .Session_Info do sinfo_tabs += 1
	}
	testing.expect_value(t, sinfo_tabs, 1)
}

// ============================================================================
// B9: Floating Dock geometry, 64dp fade, last message above Dock, links clickable under fade/dock gap,
// 150ms wakeup pulse animation <= 8 fps and 0 frames when stopped or unfocused
// ============================================================================

@(test)
test_s6b_b9_dock_fade_scroll_links_and_wakeup_animation :: proc(t: ^testing.T) {
	hs: S6B_Host_State
	eng, v := s6b_setup_view(&hs, .MacOS, 1440, 900)
	defer s6b_destroy_view(eng, v, &hs)

	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	dk_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Session_Dock), context.temp_allocator)
	testing.expect(t, len(dk_sub) > 0, "B9: session.dock must be subscribed on active Coding session")

	// Build a long transcript whose final message contains a clickable link.
	eb: strings.Builder
	strings.builder_init(&eb, context.temp_allocator)
	strings.write_string(&eb, `{"kind":"snap","subId":"`)
	strings.write_string(&eb, tr_sub)
	strings.write_string(&eb, `","topic":"transcript.entries","data":{"session":"ses_1","conversation":"1","run":"idle","entries":[`)
	for i in 0 ..< 24 {
		if i > 0 do strings.write_byte(&eb, ',')
		strings.write_string(&eb, `{"id":"e_`)
		fmt.sbprintf(&eb, "%02d", i)
		if i == 23 {
			strings.write_string(&eb, `","role":"assistant","text":"Final message with [DocsLink](https://example.com/docs) at the very end."}`)
		} else {
			strings.write_string(&eb, `","role":"assistant","text":"Scrollable message #`)
			fmt.sbprintf(&eb, "%d", i)
			strings.write_string(&eb, ` with enough content to push past one full viewport height."}`)
		}
	}
	strings.write_string(&eb, `]}}`)
	tr_frame := strings.to_string(eb)
	view_handle_transport_frame(v, transmute([]u8)tr_frame, true)

	dk_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"session.dock","data":{"session":"ses_1","subagents":{"total":3,"running":2,"failed":1},"elevations":2}}`, dk_sub)
	view_handle_transport_frame(v, transmute([]u8)dk_snap, true)

	v.dirty = true
	_ = view_render_frame(v, 3.0)

	// 1. Last message sits ABOVE the floating Dock when scrolled to bottom; fade leaves 10dp for scrollbar.
	sb := v.shell.transcript_scroll_box
	fade := v.shell.transcript_fade_box
	dock := v.shell.transcript_dock_outer
	testing.expect(t, sb != nil && fade != nil && dock != nil)
	if sb == nil || fade == nil || dock == nil do return

	testing.expectf(t, abs(ui.rect_h(fade.rect) - 64.0) < 0.5, "B9: fade height must be 64dp (got %.1f)", ui.rect_h(fade.rect))
	testing.expectf(t, abs((sb.rect.x1 - fade.rect.x1) - 10.0) < 0.5, "B9: fade must leave 10dp on right for scrollbar (got %.1f)", sb.rect.x1 - fade.rect.x1)
	testing.expectf(t, abs((sb.rect.y1 - dock.rect.y1) - 8.0) < 1.0, "B9: Dock bottom must be 8dp above Composer top (got %.1f)", sb.rect.y1 - dock.rect.y1)

	last_row := v.shell.transcript_rows[len(v.shell.transcript_rows) - 1].box
	testing.expect(t, last_row != nil)
	if last_row != nil {
		testing.expectf(t, last_row.rect.y1 <= dock.rect.y0 + 0.5,
			"B9: scrolled to bottom, last message bottom (%.1f) must sit above Dock top (%.1f)", last_row.rect.y1, dock.rect.y0)
	}

	// 2. Link inside the 64dp fade region is STILL clickable (fade & dock spacer do not block clicks)!
	// Scroll up slightly so the final message's link sits right inside the 64dp fade band above Dock.
	sb.scroll.y = max(0.0, sb.scroll.y - 26.0)
	sb.scroll_target.y = sb.scroll.y
	v.shell.transcript_scroll_mode = .Reader_Place
	v.dirty = true
	_ = view_render_frame(v, 3.05)
	clicked_link := false
	for tgt in v.shell.sel_targets {
		if tgt.region != .Transcript || tgt.md_fd == nil || tgt.md_fd.cache == nil || tgt.content_box == nil do continue
		for &cb in tgt.md_fd.cache.blocks {
			for ln in cb.lines {
				for ri := ln.run_start; ri < ln.run_start + ln.run_count; ri += 1 {
					run := cb.runs[ri]
					if run.link_id == 0 do continue
					seg_txt := cb.plain_text[run.text_start:run.text_end]
					if !strings.contains(seg_txt, "DocsLink") do continue
					lx := tgt.content_box.rect.x0 + run.x0 + (run.x1 - run.x0) * 0.5
					ly := tgt.content_box.rect.y0 + ln.y0 + (ln.y1 - ln.y0) * 0.5
					testing.expect(t, ly >= fade.rect.y0 && ly <= fade.rect.y1, "B9: test link must lie inside 64dp fade zone")
					_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = lx, y = ly, timestamp_sec = 3.06})
					_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = lx, y = ly, timestamp_sec = 3.07})
					clicked_link = true
					break
				}
				if clicked_link do break
			}
			if clicked_link do break
		}
		if clicked_link do break
	}
	testing.expect(t, clicked_link, "B9: DocsLink must be found")
	testing.expect_value(t, len(hs.open_externals), 1)

	// 3. Clicking Subagents capsule opens Session Info -> Tasks tab!
	sub_btn := s6b_find_box(v, "##dock_subagents")
	testing.expect(t, sub_btn != nil)
	if sub_btn != nil {
		sx := (sub_btn.rect.x0 + sub_btn.rect.x1) * 0.5
		sy := (sub_btn.rect.y0 + sub_btn.rect.y1) * 0.5
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = sx, y = sy, timestamp_sec = 3.10})
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = sx, y = sy, timestamp_sec = 3.11})
		testing.expect_value(t, v.shell.session_info_tab, ui.Session_Info_Tab.Tasks)
	}

	// 4. Pulse animation: stepping 60Hz for 1.0s while running & focused emits <= 8 frames;
	//    unfocused or running == 0 emits 0 idle frames!
	ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
	v.shell.window_focused = true
	v.dirty = true
	_ = view_render_frame(v, 10.0)
	for s := 1; s <= 10; s += 1 {
		_ = view_render_frame(v, 10.0 + f64(s) * 0.05)
	}
	frames_before := v.frames_rendered
	min_alpha := f32(2.0)
	max_alpha := f32(0.0)
	for tick := 0; tick < 60; tick += 1 {
		t_now := 11.0 + f64(tick) * (1.0 / 60.0)
		prev_f := v.frames_rendered
		vsync_more := view_render_frame(v, t_now)
		testing.expect(t, !vsync_more, "B9: Dock pulse must use wakeup timer, never request continuous VSync frames")
		if v.frames_rendered > prev_f {
			for a in v.shell.dock_dots_draw_data.alphas {
				min_alpha = min(min_alpha, a)
				max_alpha = max(max_alpha, a)
			}
		}
	}
	frames_in_1s := v.frames_rendered - frames_before
	testing.expectf(t, frames_in_1s >= 5 && frames_in_1s <= 8, "B9: 150ms pulse must emit 5..8 frames/sec (got %d)", frames_in_1s)
	testing.expect(t, max_alpha - min_alpha > 0.15, "B9: dot alphas must pulse during active run")

	// Unfocus window -> 0 idle frames!
	view_set_focus(v, false)
	_ = view_render_frame(v, 12.5)
	unfocused_before := v.frames_rendered
	for tick := 1; tick <= 30; tick += 1 {
		_ = view_render_frame(v, 12.5 + f64(tick) * 0.10)
	}
	testing.expect_value(t, v.frames_rendered - unfocused_before, 0)

	// Refocus & stop running subagents -> 0 idle frames!
	view_set_focus(v, true)
	dk_idle := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"replace_dock","session":"ses_1","subagents":{"total":1,"running":0,"failed":0,"name":"Explore auth"},"elevations":0}]}`, dk_sub)
	view_handle_transport_frame(v, transmute([]u8)dk_idle, true)
	_ = view_render_frame(v, 16.0)
	testing.expect(t, s6b_find_box(v, "##dock_elevations") == nil, "B9: elevations capsule hidden when 0")
	testing.expect_value(t, s6b_find_box(v, "##dock_sub_lbl").text, "Explore auth")
	testing.expect(t, s6b_find_box(v, "##dock_sub_cnt") == nil, "B9: single resting subagent shows name only")
	stopped_before := v.frames_rendered
	for tick := 1; tick <= 30; tick += 1 {
		_ = view_render_frame(v, 16.0 + f64(tick) * 0.10)
	}
	testing.expect_value(t, v.frames_rendered - stopped_before, 0)
}
