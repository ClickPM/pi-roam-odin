package pi_odin

import "base:runtime"
import "core:fmt"
import "core:math/rand"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import ime "ime"
import proto "proto"
import ui "ui"

// S6-A Comprehensive Test Suite (A1–A8, A10):
// - A1: Text_Buffer editing (word move/delete, delete-to-line-start, cut, undo/redo coalescing, 4 MiB cap, 2000-step deterministic fuzz)
// - A2: Unified wrap cache (CJK, long words, trailing spaces, trailing newline, empty text, tabs, click->coord round-trip, soft-wrap End & affinity, goal_x)
// - A3: Same-frame height (1/5/200 lines, short pane 40% >= 64dp, answer box min 2 lines), follow-bottom & reader-place stability, wheel scroll not overridden, 0 wraps & 0 frames at rest
// - A4: Platform-specific macOS & Windows shortcuts, exact modifier matching (AltGr safety), Ctrl+A line start on macOS, answer Enter vs Cmd/Ctrl+Enter, Command Palette edit keys, IME composing guard
// - A5: Mouse click, Shift+click, drag, double-click word, triple-click paragraph, drag extension, time-based edge auto-scroll, cross-selection clearing
// - A6: C ABI `ime_cancel` callback (exactly once on target switch / session switch / overlay / no-target compose; 0 on host commit / empty compose; click during compose keeps text + cancels once; late commit after cancel ignored; legacy 104-byte host struct accepted without crashing)
// - A7: `ime_caret` line tracking on line 1, wrap point (segmented underline), line 5, and clamped when scrolled out of view
// - A8: 200-line paste with `\r\n`, `\r`, `\t`, control char stripping, single undo; > 1 MiB clipboard shows `composer.paste_too_large`; session switch preserves undo; draft merge & send clear undo

S6A_Ime_Cancel_Mock :: struct {
	base:              Mock_Host_State,
	ime_cancel_count:  int,
	ime_carets:        [dynamic]Rect,
}

@(private = "file")
s6a_mock_destroy :: proc(m: ^S6A_Ime_Cancel_Mock) {
	mock_host_destroy(&m.base)
	delete(m.ime_carets)
}

@(private = "file")
s6a_make_callbacks :: proc(m: ^S6A_Ime_Cancel_Mock) -> Host_Callbacks {
	cb := make_mock_callbacks(&m.base)
	cb.user_data = m
	cb.ime_cancel = proc "c" (ud: rawptr, _view: ^View) {
		st := (^S6A_Ime_Cancel_Mock)(ud)
		st.ime_cancel_count += 1
	}
	cb.ime_caret = proc "c" (ud: rawptr, _view: ^View, caret: Rect) {
		context = {}
		st := (^S6A_Ime_Cancel_Mock)(ud)
		st.base.last_caret = caret
		// Track via base.last_caret (avoid allocating in C callback without restored context)
	}
	return cb
}

@(private = "file")
s6a_feed_stream :: proc(v: ^View, frame: string) {
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private = "file")
s6a_setup_chat_view :: proc(
	m: ^S6A_Ime_Cancel_Mock,
	platform: proto.Platform_Kind = .MacOS,
	w: f32 = 1100.0,
	h: f32 = 760.0,
) -> (^Engine, ^View) {
	cb := s6a_make_callbacks(m)
	eng := engine_create(cb)
	desc := Surface_Desc{
		struct_size = size_of(Surface_Desc),
		kind        = platform == .Windows ? .Swap_Chain_Panel : .Metal_Layer,
		width       = w,
		height      = h,
		scale       = 2.0,
	}
	v := view_create(eng, desc)
	ui.shell_set_language_pref(&v.shell, .En)
	view_set_active(v, true)
	view_set_focus(v, true)

	host_json := platform == .Windows ? `{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}` : `{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}`
	view_handle_page_message(v, host_json)
	view_handle_transport_open(v)
	s6a_feed_stream(v, `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Pi","rootWorkspace":"ws_root"}`)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	s6a_feed_stream(v, tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Alpha","run":"idle","updatedAt":1766563200000,"mainConversation":"c1"},{"id":"ses_2","title":"Beta","run":"idle","updatedAt":1766563100000,"mainConversation":"c2"}]}}`, s_sub))
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.0)
	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	// Build enough transcript entries so transcript overflows vertically for follow-bottom/reader-place checks.
	tb: strings.Builder
	strings.builder_init(&tb, context.temp_allocator)
	strings.write_string(&tb, `{"kind":"snap","subId":"`)
	strings.write_string(&tb, tr_sub)
	strings.write_string(&tb, `","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 1 ..= 24 {
		if i > 1 do strings.write_byte(&tb, ',')
		role := (i % 2 == 1) ? "user" : "assistant"
		strings.write_string(&tb, `{"id":"e`)
		fmt.sbprintf(&tb, "%d", i)
		strings.write_string(&tb, `","role":"`)
		strings.write_string(&tb, role)
		strings.write_string(&tb, `","text":"Transcript line `)
		fmt.sbprintf(&tb, "%d", i)
		strings.write_string(&tb, ` with enough text to occupy vertical height cleanly.","createdAt":`)
		fmt.sbprintf(&tb, "%d", i64(1766563000000) + i64(i) * 1000)
		strings.write_byte(&tb, '}')
	}
	strings.write_string(&tb, `]}}`)
	s6a_feed_stream(v, strings.to_string(tb))
	_ = view_render_frame(v, 1.1)
	_ = view_render_frame(v, 1.2)
	return eng, v
}

@(private = "file")
s6a_key :: proc(v: ^View, platform: proto.Platform_Kind, id: ui.Key_Id, mods: u32 = 0) -> bool {
	return view_handle_key(v, Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(platform, id),
		modifiers   = mods,
	})
}

@(private = "file")
s6a_pointer :: proc(v: ^View, phase, button: i32, x, y: f32, mods: u32 = 0, clicks: u32 = 1, t: f64 = 2.0, dy: f32 = 0) {
	_ = view_handle_pointer(v, Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = phase,
		button        = button,
		x             = x,
		y             = y,
		dy            = dy,
		modifiers     = mods,
		click_count   = clicks,
		timestamp_sec = t,
	})
}

// ============================================================================
// 1. A1: Text_Buffer Undo/Redo Coalescing, 4 MiB Cap, Word Ops & 2000-Step Fuzz
// ============================================================================

@(test)
test_s6a_a1_undo_coalescing_rules_and_word_ops :: proc(t: ^testing.T) {
	buf: ime.Text_Buffer
	defer ime.text_buffer_destroy(&buf)

	// 1. Contiguous typing coalesces; whitespace -> non-whitespace breaks at word boundary!
	for r in "hello" {
		s := fmt.tprintf("%r", r)
		ime.text_buffer_insert(&buf, s, .Typing)
	}
	ime.text_buffer_insert(&buf, " ", .Typing)
	for r in "world" {
		s := fmt.tprintf("%r", r)
		ime.text_buffer_insert(&buf, s, .Typing)
	}
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world")
	testing.expect_value(t, len(buf.history.undo_stack), 2)

	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello ")
	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "")
	testing.expect(t, !ime.text_buffer_undo(&buf))

	testing.expect(t, ime.text_buffer_redo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello ")
	testing.expect(t, ime.text_buffer_redo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world")

	// 2. Cursor move breaks typing coalescing; newline breaks coalescing.
	ime.text_buffer_move_left(&buf, false)
	ime.text_buffer_move_right(&buf, false)
	ime.text_buffer_insert(&buf, "!", .Typing)
	testing.expect_value(t, len(buf.history.undo_stack), 3)
	ime.text_buffer_insert(&buf, "\n", .Typing)
	ime.text_buffer_insert(&buf, "ab", .Typing)
	testing.expect_value(t, len(buf.history.undo_stack), 5)
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nab")

	// 3. Consecutive Backspaces coalesce into a single undo entry; switching to typing breaks it.
	testing.expect(t, ime.text_buffer_backspace(&buf))
	testing.expect(t, ime.text_buffer_backspace(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\n")
	testing.expect_value(t, len(buf.history.undo_stack), 6)
	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nab")

	// 4. Editing after undo clears redo stack.
	testing.expect(t, ime.text_buffer_can_redo(&buf))
	ime.text_buffer_insert(&buf, "c", .Typing)
	testing.expect(t, !ime.text_buffer_can_redo(&buf), "A1: editing after undo must clear redo stack")

	// 5. Paste, IME commit, Cut, Quote are each single atomic undo steps.
	ime.text_buffer_insert(&buf, "PASTE_BLOCK", .Paste)
	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nabc")

	comp: ime.Composition
	defer ime.composition_destroy(&comp)
	ime.composition_set(&comp, "zhongwen", 8, 0)
	ime.composition_commit(&comp, &buf, "中文词语")
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nabc中文词语")
	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nabc")

	// Cut without selection returns false & does not mutate.
	cut_empty, ok_empty := ime.text_buffer_cut(&buf, context.temp_allocator)
	testing.expect(t, !ok_empty && len(cut_empty) == 0)

	// Cut with selection removes selection in one undoable step.
	ime.text_buffer_set_selection(&buf, 0, 5)
	cut_val, ok_cut := ime.text_buffer_cut(&buf, context.temp_allocator)
	testing.expect(t, ok_cut && cut_val == "hello")
	testing.expect_value(t, ime.text_buffer_string(&buf), " world!\nabc")
	testing.expect(t, ime.text_buffer_undo(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "hello world!\nabc")
	testing.expect_value(t, buf.anchor, 0)
	testing.expect_value(t, buf.cursor, 5)

	// 6. Word movement differences: macOS stops at word end, Windows stops at next word start.
	ime.text_buffer_clear(&buf)
	ime.text_buffer_insert(&buf, "alpha beta，中文 test", .Paste)
	ime.text_buffer_move_home(&buf, false)

	// macOS word-right -> word ends
	ime.text_buffer_move_word_right(&buf, false, to_next_word_start = false)
	testing.expect_value(t, buf.cursor, len("alpha"))
	ime.text_buffer_move_word_right(&buf, false, to_next_word_start = false)
	testing.expect_value(t, buf.cursor, len("alpha beta"))

	// Windows word-right -> start of next word
	ime.text_buffer_move_home(&buf, false)
	ime.text_buffer_move_word_right(&buf, false, to_next_word_start = true)
	testing.expect_value(t, buf.cursor, len("alpha "))
	ime.text_buffer_move_word_right(&buf, false, to_next_word_start = true)
	testing.expect_value(t, buf.cursor, len("alpha beta"))
	ime.text_buffer_move_word_right(&buf, false, to_next_word_start = true)
	testing.expect_value(t, buf.cursor, len("alpha beta，"))

	// Delete word backward / forward & delete to line start
	ime.text_buffer_move_end(&buf, false)
	testing.expect(t, ime.text_buffer_delete_word_backward(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "alpha beta，中文 ")
	ime.text_buffer_move_home(&buf, false)
	testing.expect(t, ime.text_buffer_delete_word_forward(&buf, to_next_word_start = true))
	testing.expect_value(t, ime.text_buffer_string(&buf), "beta，中文 ")
	ime.text_buffer_move_end(&buf, false)
	testing.expect(t, ime.text_buffer_delete_to_line_start(&buf))
	testing.expect_value(t, ime.text_buffer_string(&buf), "")

	// 7. 4 MiB history cap drops oldest entries without exceeding cap.
	ime.text_buffer_clear(&buf)
	chunk := strings.repeat("A", 512 * 1024, context.temp_allocator) // 512 KiB
	for _ in 0 ..< 12 {
		ime.text_buffer_insert(&buf, chunk, .Paste)
	}
	testing.expect(t, ime.undo_history_total_bytes(&buf.history) <= ime.UNDO_MAX_BYTES, "A1: undo history must never exceed 4 MiB")
	testing.expect(t, len(buf.history.undo_stack) < 12, "A1: oldest undo entries must be evicted past 4 MiB")
}

@(test)
test_s6a_a1_random_2000_edits_undo_redo_utf8_invariants :: proc(t: ^testing.T) {
	buf: ime.Text_Buffer
	defer ime.text_buffer_destroy(&buf)

	rng := rand.create(0x56A0_2026_1225)
	rgen := rand.default_random_generator(&rng)
	initial := "初始文本\nLine 2 with 😀 emoji & tabs\t!"
	ime.text_buffer_load_raw(&buf, initial, len(initial), len(initial))

	tokens := [?]string{"a", " ", "bc", "中", "文词", "\n", "\t", "😀", "，", "xyz_1"}
	prev_ver := buf.version

	for _ in 0 ..< 2000 {
		op := rand.int_max(12, rgen)
		switch op {
		case 0, 1, 2:
			tok := tokens[rand.int_max(len(tokens), rgen)]
			ime.text_buffer_insert(&buf, tok, .Typing)
		case 3:
			tok := tokens[rand.int_max(len(tokens), rgen)]
			ime.text_buffer_insert(&buf, tok, .Paste)
		case 4:
			_ = ime.text_buffer_backspace(&buf)
		case 5:
			_ = ime.text_buffer_delete_forward(&buf)
		case 6:
			_ = ime.text_buffer_delete_word_backward(&buf)
		case 7:
			_ = ime.text_buffer_delete_word_forward(&buf, rand.int_max(2, rgen) == 1)
		case 8:
			ime.text_buffer_move_left(&buf, rand.int_max(2, rgen) == 1)
		case 9:
			ime.text_buffer_move_right(&buf, rand.int_max(2, rgen) == 1)
		case 10:
			// Random cursor jump (tests snap_rune_boundary safety on arbitrary byte offsets!)
			if len(buf.data) > 0 {
				off := rand.int_max(len(buf.data) + 1, rgen)
				ime.text_buffer_set_cursor(&buf, off, rand.int_max(2, rgen) == 1)
			}
		case 11:
			_, _ = ime.text_buffer_cut(&buf, context.temp_allocator)
		}

		// Invariants on every single step: valid UTF-8, rune-aligned cursor & anchor, monotonic version.
		cur_s := ime.text_buffer_string(&buf)
		testing.expect(t, utf8.valid_string(cur_s), "A1 fuzz: buffer must remain valid UTF-8")
		testing.expect(t, buf.cursor >= 0 && buf.cursor <= len(cur_s))
		testing.expect(t, buf.anchor >= 0 && buf.anchor <= len(cur_s))
		if buf.cursor < len(cur_s) {
			testing.expect(t, (cur_s[buf.cursor] & 0xC0) != 0x80, "A1 fuzz: cursor must stay UTF-8 rune-aligned")
		}
		if buf.anchor < len(cur_s) {
			testing.expect(t, (cur_s[buf.anchor] & 0xC0) != 0x80, "A1 fuzz: anchor must stay UTF-8 rune-aligned")
		}
		testing.expect(t, buf.version >= prev_ver)
		prev_ver = buf.version
	}

	final_text := strings.clone(ime.text_buffer_string(&buf))
	defer delete(final_text)

	// Undo all the way back to initial text.
	undo_steps := 0
	for ime.text_buffer_undo(&buf) {
		undo_steps += 1
		testing.expect(t, utf8.valid_string(ime.text_buffer_string(&buf)))
	}
	testing.expect(t, undo_steps > 0)
	testing.expect_value(t, ime.text_buffer_string(&buf), initial)

	// Redo all the way forward to exact final text.
	redo_steps := 0
	for ime.text_buffer_redo(&buf) {
		redo_steps += 1
		testing.expect(t, utf8.valid_string(ime.text_buffer_string(&buf)))
	}
	testing.expect_value(t, redo_steps, undo_steps)
	testing.expect_value(t, ime.text_buffer_string(&buf), final_text)
}

// ============================================================================
// 2. A2: Unified Wrap Cache, Round-Trip Hit Testing, Soft-Wrap End & Goal X
// ============================================================================

@(test)
test_s6a_a2_wrap_roundtrip_trailing_spaces_tabs_and_soft_wrap_end :: proc(t: ^testing.T) {
	ctx: ui.UI_Context
	ui.ui_ctx_init(&ctx)
	defer ui.ui_ctx_destroy(&ctx)

	cache: ui.Editor_Wrap_Cache
	defer ui.editor_wrap_cache_destroy(&cache)

	buf: ime.Text_Buffer
	defer ime.text_buffer_destroy(&buf)

	// 1. Empty text -> 1 visual line.
	ui.editor_sync_wrap_cache(&ctx, &cache, &buf, nil, 240.0, ui.EDITOR_FONT_SIZE_DP)
	testing.expect_value(t, len(cache.lines), 1)
	testing.expect_value(t, cache.wrap_count, u64(1))

	// Idle sync (nothing changed) -> 0 additional wraps!
	ui.editor_sync_wrap_cache(&ctx, &cache, &buf, nil, 240.0, ui.EDITOR_FONT_SIZE_DP)
	testing.expect_value(t, cache.wrap_count, u64(1))

	// 2. Trailing newline -> produces trailing empty visual line.
	ime.text_buffer_insert(&buf, "first\n", .Paste)
	ui.editor_sync_wrap_cache(&ctx, &cache, &buf, nil, 240.0, ui.EDITOR_FONT_SIZE_DP)
	testing.expect_value(t, len(cache.lines), 2)
	testing.expect(t, cache.lines[0].hard_break && !cache.lines[1].hard_break)
	testing.expect_value(t, cache.lines[1].start, cache.lines[1].end)

	// 3. Mixed CJK, long English word, trailing spaces, and tabs:
	//    Verify click at start/middle/end of EVERY line round-trips back to the EXACT same line!
	sample := "中文自动折行边界测试不需要空格也能准确分行\nsupercalifragilisticexpialidocious_long_identifier_token\nwords with trailing spaces   next\n\tindented\tline\n"
	ime.text_buffer_clear(&buf)
	ime.text_buffer_insert(&buf, sample, .Paste)
	ui.editor_sync_wrap_cache(&ctx, &cache, &buf, nil, 180.0, ui.EDITOR_FONT_SIZE_DP)
	testing.expect(t, len(cache.lines) >= 6, "A2: sample must wrap across multiple visual lines")

	// Verify tab width equals 4 spaces.
	font := ui.UI_Font_Spec{size_dp = ui.EDITOR_FONT_SIZE_DP}
	four_sp := ui.ui_measure_text(&ctx, "    ", font)
	testing.expect(t, abs(cache.tab_w - four_sp) < 0.01, "A2/A8: tab width must equal 4 spaces")

	for ln, li in cache.lines {
		cy := f32(li) * ui.EDITOR_LINE_H_DP + ui.EDITOR_LINE_H_DP * 0.5
		xs := [3]f32{0.0, ln.width_dp * 0.5, ln.width_dp + 40.0}
		for x in xs {
			byte_off, aff, hit_li := ui.editor_hit_test_local(&ctx, &cache, x, cy)
			testing.expect_value(t, hit_li, li)
			rt_li, rt_x := ui.editor_caret_line_and_x(&ctx, &cache, byte_off, aff)
			testing.expect_value(t, rt_li, li)
			testing.expect(t, rt_x >= 0.0 && rt_x <= cache.avail_w, "A2: caret X (including trailing spaces) must stay within visible width")
		}
	}

	// 4. Soft-wrap boundary End & Up/Down goal_x preservation via full View keyboard handling!
	mock: S6A_Ime_Cancel_Mock
	defer s6a_mock_destroy(&mock)
	eng, v := s6a_setup_chat_view(&mock, .MacOS, 600.0, 600.0)
	defer engine_destroy(eng)
	defer view_destroy(v)

	// Narrow text that soft-wraps CJK without spaces.
	cjk_wrap := "一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十"
	view_insert_text(v, cjk_wrap)
	_ = view_render_frame(v, 2.0)
	testing.expect(t, len(v.shell.composer_editor.wrap.lines) >= 2, "A2: CJK string must soft-wrap in 600dp window")

	// Move to document start (Cmd+Up), then press End -> caret must stay at end of visual line 0 (Upstream affinity), NOT jump to line 1!
	_ = s6a_key(v, .MacOS, .Up, 8)
	_ = s6a_key(v, .MacOS, .End)
	li_end, _ := ui.editor_caret_line_and_x(&v.shell.ui, &v.shell.composer_editor.wrap, v.shell.composer.cursor, v.shell.composer_editor.affinity)
	testing.expect_value(t, li_end, 0)
	testing.expect_value(t, v.shell.composer_editor.affinity, ui.Editor_Caret_Affinity.Upstream)

	// Goal X across a short middle line: line 0 long, line 1 short ("x"), line 2 long.
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "0123456789abcdef\nx\n0123456789abcdef")
	_ = view_render_frame(v, 2.1)
	// Place caret at col 12 of line 0.
	ime.text_buffer_set_cursor(&v.shell.composer, 12, false)
	v.shell.composer_editor.has_goal_x = false
	_ = s6a_key(v, .MacOS, .Down) // lands on line 1 end (after 'x')
	testing.expect_value(t, v.shell.composer.cursor, len("0123456789abcdef\nx"))
	_ = s6a_key(v, .MacOS, .Down) // must remember original goal_x and land near col 12 of line 2!
	line2_start := len("0123456789abcdef\nx\n")
	testing.expect(t, v.shell.composer.cursor >= line2_start + 10 && v.shell.composer.cursor <= line2_start + 14, "A4: Down across short middle line must preserve goal_x")

	// Down on last line -> doc end; Up on first line -> doc start.
	_ = s6a_key(v, .MacOS, .Down)
	testing.expect_value(t, v.shell.composer.cursor, len(v.shell.composer.data))
	ime.text_buffer_set_cursor(&v.shell.composer, 5, false)
	_ = s6a_key(v, .MacOS, .Up)
	testing.expect_value(t, v.shell.composer.cursor, 0)
}

// ============================================================================
// 3. A3: Same-Frame Height, Short Pane Clamp, Transcript Follow-Bottom, Wheel Stability, 0 Idle Wraps/Frames
// ============================================================================

@(test)
test_s6a_a3_height_follow_bottom_wheel_stability_and_idle_zero :: proc(t: ^testing.T) {
	mock: S6A_Ime_Cancel_Mock
	defer s6a_mock_destroy(&mock)
	eng, v := s6a_setup_chat_view(&mock, .MacOS, 1100.0, 760.0)
	defer engine_destroy(eng)
	defer view_destroy(v)

	// 1. 1 line -> exact 24dp height on frame 1!
	testing.expect(t, abs(ui.rect_h(v.shell.composer_text_rect) - 24.0) < 0.5, "A3: 1-line Composer height must be 24dp")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)

	// 2. 5 lines -> exact 5*20 + 4 = 104dp on THE SAME FRAME, and transcript stays pinned to bottom!
	view_insert_text(v, "L1\nL2\nL3\nL4\nL5")
	_ = view_render_frame(v, 2.0)
	testing.expect(t, abs(ui.rect_h(v.shell.composer_text_rect) - 104.0) < 0.5, "A3: 5-line Composer must be 104dp on the same frame")
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb != nil {
		max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
		testing.expect(t, abs(sb.scroll.y - max_sy) <= 1.0, "A3: transcript in Follow_Bottom must stay at bottom when Composer grows")
	}

	// 3. Reader-place stability: scroll transcript up, then grow Composer to 200 lines (180dp cap) -> reader anchor stays put!
	if sb != nil {
		s6a_pointer(v, 4, 0, sb.rect.x0 + 100.0, sb.rect.y0 + 100.0, 0, 0, 2.1, dy = 8.0)
		for step in 1 ..= 12 {
			_ = view_render_frame(v, 2.1 + f64(step) * 0.05)
		}
		testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
		testing.expect(t, len(v.shell.transcript_anchors) > 0)
		anchor_before := strings.clone(v.shell.transcript_anchors[0].anchor, context.temp_allocator)
		top_before := v.shell.transcript_anchors[0].top_dp

		// Paste 200 lines into Composer -> height clamps to 180dp on the same frame!
		b200: strings.Builder
		strings.builder_init(&b200, context.temp_allocator)
		for i in 1 ..= 200 {
			if i > 1 do strings.write_string(&b200, "\r\n")
			fmt.sbprintf(&b200, "Row %03d", i)
		}
		ui.shell_insert_text(&v.shell, &v.store, strings.to_string(b200), .Paste)
		_ = view_render_frame(v, 3.0)
		testing.expect(t, abs(ui.rect_h(v.shell.composer_text_rect) - 180.0) < 0.5, "A3: 200-line Composer must clamp to 180dp")
		testing.expect(t, len(v.shell.transcript_anchors) > 0 && v.shell.transcript_anchors[0].anchor == anchor_before, "A3: reader anchor must stay on the same message when Composer grows")
		testing.expect(t, abs(v.shell.transcript_anchors[0].top_dp - top_before) <= 2.0, "A3: reader visible message Y must not jump when Composer grows")
	}

	// 4. Wheel scroll Composer UP away from caret -> must NOT snap back to caret on subsequent frames!
	ed_r := v.shell.composer_text_rect
	ed_box := v.shell.composer_editor.last_box
	testing.expect(t, ed_box != nil && ed_box.scroll.y > 100.0, "A3: caret at line 200 must scroll Composer down")
	sy_at_bottom := ed_box.scroll.y
	s6a_pointer(v, 4, 0, ed_r.x0 + 40.0, ed_r.y0 + 40.0, 0, 0, 3.2, dy = 12.0)
	for step in 1 ..= 20 {
		_ = view_render_frame(v, 3.2 + f64(step) * 0.05)
	}
	testing.expect(t, ed_box.scroll.y < sy_at_bottom - 50.0, "A3: wheeling Composer away from caret must stay scrolled away")

	// 5. Idle frame: 0 wraps AND returns false (no further frames requested)!
	wraps_before := v.shell.composer_editor.wrap.wrap_count
	wants_more := view_render_frame(v, 5.0)
	testing.expect(t, !wants_more, "A3: settled Composer must request 0 idle frames")
	testing.expect_value(t, v.shell.composer_editor.wrap.wrap_count, wraps_before)

	// 6. Short pane clamp: <= 40% of pane height, at least 64dp!
	view_resize(v, 800.0, 260.0, 2.0)
	_ = view_render_frame(v, 5.2)
	short_h := ui.rect_h(v.shell.composer_text_rect)
	testing.expect(t, short_h >= 64.0 && short_h <= 100.0, "A3: short pane must clamp Composer max height to 40% (>= 64dp)")

	view_resize(v, 800.0, 180.0, 2.0)
	_ = view_render_frame(v, 5.3)
	tiny_h := ui.rect_h(v.shell.composer_text_rect)
	testing.expect(t, abs(tiny_h - 64.0) < 0.5, "A3: very short pane must enforce 64dp floor on max height")
}

// ============================================================================
// 4. A4 & A5: Shortcuts (macOS + Windows + AltGr), Answer Box, Palette, Mouse Multi-Click & Edge Scroll
// ============================================================================

@(test)
test_s6a_a4_platform_shortcuts_altgr_palette_and_answer_keys :: proc(t: ^testing.T) {
	// --- macOS shortcuts ---
	{
		mock: S6A_Ime_Cancel_Mock
		defer s6a_mock_destroy(&mock)
		eng, v := s6a_setup_chat_view(&mock, .MacOS, 1000.0, 700.0)
		defer engine_destroy(eng)
		defer view_destroy(v)

		view_insert_text(v, "first line\nsecond word")
		_ = view_render_frame(v, 2.0)

		// Ctrl+A on macOS moves to visual line start (NOT Select All!).
		_ = s6a_key(v, .MacOS, .A, 2) // Ctrl
		testing.expect(t, !ime.text_buffer_has_selection(&v.shell.composer), "A4: Ctrl+A on macOS must NOT select all")
		testing.expect_value(t, v.shell.composer.cursor, len("first line\n"))

		// Ctrl+E moves to visual line end.
		_ = s6a_key(v, .MacOS, .E, 2)
		testing.expect_value(t, v.shell.composer.cursor, len("first line\nsecond word"))

		// Cmd+Backspace deletes to visual line start.
		_ = s6a_key(v, .MacOS, .Backspace, 8) // Meta
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first line\n")

		// Cmd+Z undoes, Shift+Cmd+Z redoes.
		_ = s6a_key(v, .MacOS, .Z, 8)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first line\nsecond word")
		_ = s6a_key(v, .MacOS, .Z, 8 | 1)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first line\n")
		_ = s6a_key(v, .MacOS, .Z, 8)

		// Cmd+X with no selection must NOT touch clipboard!
		mock.base.clipboard = strings.clone("PRESERVED")
		_ = s6a_key(v, .MacOS, .X, 8)
		testing.expect_value(t, mock.base.clipboard, "PRESERVED")

		// Shift+Opt+Left selects word, Cmd+X cuts it into clipboard, Cmd+Z restores.
		_ = s6a_key(v, .MacOS, .Left, 4 | 1) // Alt+Shift
		_ = s6a_key(v, .MacOS, .X, 8)
		testing.expect_value(t, mock.base.clipboard, "word")
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first line\nsecond ")
		_ = s6a_key(v, .MacOS, .Z, 8)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "first line\nsecond word")

		// Cmd+Up / Cmd+Down jump to doc start / doc end.
		_ = s6a_key(v, .MacOS, .Up, 8)
		testing.expect_value(t, v.shell.composer.cursor, 0)
		_ = s6a_key(v, .MacOS, .Down, 8)
		testing.expect_value(t, v.shell.composer.cursor, len("first line\nsecond word"))

		// During active IME composition: editing/undo keys must NOT mutate text or undo!
		view_set_ime_composition(v, "nihao", 5, 0)
		ver_before := v.shell.composer.version
		_ = s6a_key(v, .MacOS, .Z, 8)
		_ = s6a_key(v, .MacOS, .Backspace, 0)
		_ = s6a_key(v, .MacOS, .X, 8)
		testing.expect_value(t, v.shell.composer.version, ver_before)
		view_commit_ime_text(v, "你好")

		// Command Palette: supports Cut, Undo, Word Move, Word Delete while Up/Down still move entry selection.
		_ = s6a_key(v, .MacOS, .K, 8)
		_ = view_render_frame(v, 2.5)
		testing.expect(t, v.shell.palette.open)
		view_insert_text(v, "alpha beta")
		_ = s6a_key(v, .MacOS, .Backspace, 4) // Opt+Backspace deletes "beta"
		testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "alpha ")
		_ = s6a_key(v, .MacOS, .Z, 8) // Cmd+Z restores "alpha beta"
		testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "alpha beta")
		_ = s6a_key(v, .MacOS, .A, 8) // Cmd+A
		_ = s6a_key(v, .MacOS, .X, 8) // Cmd+X
		testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "")
		testing.expect_value(t, mock.base.clipboard, "alpha beta")
		_ = s6a_key(v, .MacOS, .Z, 8)
		testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "alpha beta")
		_ = s6a_key(v, .MacOS, .Escape)
	}

	// --- Windows shortcuts, AltGr safety & Answer box Enter vs Ctrl+Enter ---
	{
		mock: S6A_Ime_Cancel_Mock
		defer s6a_mock_destroy(&mock)
		eng, v := s6a_setup_chat_view(&mock, .Windows, 1000.0, 700.0)
		defer engine_destroy(eng)
		defer view_destroy(v)

		view_insert_text(v, "one two\nthree four")
		_ = view_render_frame(v, 2.0)

		// Windows AltGr (Ctrl+Alt = 2|4 = 6) MUST NOT trigger Ctrl+A, Ctrl+Z, Ctrl+X, Ctrl+Left!
		_ = s6a_key(v, .Windows, .A, 2 | 4)
		testing.expect(t, !ime.text_buffer_has_selection(&v.shell.composer), "A4: Windows Ctrl+Alt+A (AltGr) must not select all")
		ver0 := v.shell.composer.version
		_ = s6a_key(v, .Windows, .Z, 2 | 4)
		testing.expect_value(t, v.shell.composer.version, ver0)

		// Ctrl+Home / Ctrl+End, Ctrl+Backspace, Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z
		_ = s6a_key(v, .Windows, .Home, 2)
		testing.expect_value(t, v.shell.composer.cursor, 0)
		_ = s6a_key(v, .Windows, .Right, 2) // Windows Ctrl+Right -> start of "two"
		testing.expect_value(t, v.shell.composer.cursor, len("one "))
		_ = s6a_key(v, .Windows, .End, 2)
		_ = s6a_key(v, .Windows, .Backspace, 2) // Ctrl+Backspace -> removes "four"
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "one two\nthree ")
		_ = s6a_key(v, .Windows, .Z, 2) // Ctrl+Z
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "one two\nthree four")
		_ = s6a_key(v, .Windows, .Y, 2) // Ctrl+Y redo
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "one two\nthree ")
		_ = s6a_key(v, .Windows, .Z, 2)
		_ = s6a_key(v, .Windows, .Z, 2 | 1) // Ctrl+Shift+Z redo
		testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "one two\nthree ")

		// Answer box: Enter & Numpad_Enter insert newline; Ctrl+Enter & Ctrl+Numpad_Enter submit!
		inb_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Inbox_List), context.temp_allocator)
		s6a_feed_stream(v, tjson_id(`{"kind":"snap","subId":"%s","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"req_w","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Notes?","question":"Enter notes","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e24"},"createdAt":1766563600000}],"history":[]}}`, inb_sub))
		_ = view_render_frame(v, 2.5)
		ui.shell_focus_inbox_answer(&v.shell, "req_w")
		view_insert_text(v, "lineA")
		_ = s6a_key(v, .Windows, .Enter, 0)
		view_insert_text(v, "lineB")
		_ = s6a_key(v, .Windows, .Numpad_Enter, 0)
		view_insert_text(v, "lineC")
		d := ui.shell_get_request_draft(&v.shell, "req_w")
		testing.expect(t, d != nil)
		testing.expect_value(t, ime.text_buffer_string(&d.text), "lineA\nlineB\nlineC")
		// Check min 2-line height >= 56dp!
		_ = view_render_frame(v, 2.6)
		testing.expect(t, d.editor.last_box != nil && ui.rect_h(d.editor.last_box.rect) >= ui.ANSWER_MIN_H_DP - 0.5)

		// Ctrl+Numpad_Enter submits!
		s4a_clear_mock(&mock.base)
		_ = s6a_key(v, .Windows, .Numpad_Enter, 2)
		_, payload, sent := s4a_extract_last_call(&mock.base, "inbox.respond")
		testing.expect(t, sent && strings.contains(payload, `"note":"lineA\nlineB\nlineC"`), "A4: Ctrl+Numpad_Enter must submit multi-line answer")
	}
}

@(test)
test_s6a_a5_mouse_multiclick_shift_click_and_clock_edge_autoscroll :: proc(t: ^testing.T) {
	mock: S6A_Ime_Cancel_Mock
	defer s6a_mock_destroy(&mock)
	eng, v := s6a_setup_chat_view(&mock, .MacOS, 1000.0, 700.0)
	defer engine_destroy(eng)
	defer view_destroy(v)

	view_insert_text(v, "hello_world 中文段落测试\nsecond paragraph line")
	_ = view_render_frame(v, 2.0)

	ed := v.shell.composer_text_rect
	y0 := ed.y0 + 10.0

	// 1. Double-click selects word ("hello_world").
	s6a_pointer(v, 1, 1, ed.x0 + 16.0, y0, 0, clicks = 2, t = 2.1)
	s6a_pointer(v, 2, 1, ed.x0 + 16.0, y0, 0, clicks = 2, t = 2.12)
	testing.expect_value(t, ime.text_buffer_selected_string(&v.shell.composer), "hello_world")

	// 2. Triple-click selects whole hard-newline paragraph ("hello_world 中文段落测试").
	s6a_pointer(v, 1, 1, ed.x0 + 16.0, y0, 0, clicks = 3, t = 2.2)
	s6a_pointer(v, 2, 1, ed.x0 + 16.0, y0, 0, clicks = 3, t = 2.22)
	testing.expect_value(t, ime.text_buffer_selected_string(&v.shell.composer), "hello_world 中文段落测试")

	// 3. Shift+click extends selection from anchor.
	s6a_pointer(v, 1, 1, ed.x0 + 1.0, y0, 0, clicks = 1, t = 2.3)
	s6a_pointer(v, 2, 1, ed.x0 + 1.0, y0, 0, clicks = 1, t = 2.32)
	testing.expect_value(t, v.shell.composer.cursor, 0)
	s6a_pointer(v, 1, 1, ed.x0 + 40.0, y0 + ui.EDITOR_LINE_H_DP, mods = 1, clicks = 1, t = 2.35)
	s6a_pointer(v, 2, 1, ed.x0 + 40.0, y0 + ui.EDITOR_LINE_H_DP, mods = 1, clicks = 1, t = 2.37)
	testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer) && v.shell.composer.anchor == 0 && v.shell.composer.cursor > len("hello_world 中文段落测试\n"))

	// 3b. Cross-selection clearing: creating selection in Composer clears transcript content selection, and vice versa!
	if sb := v.shell.transcript_scroll_box; sb != nil && len(v.shell.sel_targets) > 0 {
		// Find a visible transcript target inside the viewport and double-click it -> creates content selection & clears Composer selection.
		for tgt in v.shell.sel_targets {
			if tgt.region != .Transcript || tgt.content_box == nil do continue
			r := tgt.content_box.rect
			if r.y1 <= sb.rect.y0 + 10.0 || r.y0 >= sb.rect.y1 - 10.0 do continue
			rx := r.x0 + 20.0
			ry := clamp((r.y0 + r.y1) * 0.5, sb.rect.y0 + 10.0, sb.rect.y1 - 10.0)
			s6a_pointer(v, 1, 1, rx, ry, 0, clicks = 2, t = 2.40)
			s6a_pointer(v, 2, 1, rx, ry, 0, clicks = 2, t = 2.42)
			_ = view_render_frame(v, 2.43)
			testing.expect(t, v.shell.selection.active, "A5: double-clicking transcript should create content selection")
			testing.expect(t, !ime.text_buffer_has_selection(&v.shell.composer), "A5: creating content selection must clear Composer selection")
			// Double-click in Composer -> creates Composer selection & clears transcript content selection!
			s6a_pointer(v, 1, 1, ed.x0 + 16.0, y0, 0, clicks = 2, t = 2.45)
			s6a_pointer(v, 2, 1, ed.x0 + 16.0, y0, 0, clicks = 2, t = 2.47)
			testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer), "A5: double-clicking Composer should create Composer selection")
			testing.expect(t, !v.shell.selection.active, "A5: creating Composer selection must clear content selection")
			break
		}
	}

	// 4. Time-based edge auto-scroll: pointer move spam without advancing frame clock must NOT speed up scroll!
	ime.text_buffer_clear(&v.shell.composer)
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for i in 1 ..= 40 {
		if i > 1 do strings.write_byte(&b, '\n')
		fmt.sbprintf(&b, "Line %02d for edge autoscroll test", i)
	}
	ui.shell_insert_text(&v.shell, &v.store, strings.to_string(b), .Paste)
	_ = view_render_frame(v, 3.0)
	ed = v.shell.composer_text_rect
	ed_box := v.shell.composer_editor.last_box
	testing.expect(t, ed_box != nil && ed_box.scroll.y > 200.0)
	start_sy := ed_box.scroll.y

	// Press inside editor and drag above top edge; spam 20 move events at t=3.1 without clock frames!
	s6a_pointer(v, 1, 1, ed.x0 + 30.0, ed.y0 + 30.0, 0, 1, t = 3.1)
	for _ in 0 ..< 20 {
		s6a_pointer(v, 0, 0, ed.x0 + 30.0, ed.y0 - 40.0, 0, 0, t = 3.1)
	}
	testing.expect(t, abs(ed_box.scroll.y - start_sy) < 0.1, "A5/E2: pointer move spam must not advance edge auto-scroll without clock frames")

	// Advance real frames by 0.25s -> scrolls smoothly upward!
	for step in 1 ..= 5 {
		_ = view_render_frame(v, 3.1 + f64(step) * 0.05)
	}
	testing.expect(t, ed_box.scroll.y < start_sy - 20.0, "A5: clock-driven drag above top edge must scroll upward")
	// Release mouse -> stops requesting frames once settled!
	s6a_pointer(v, 2, 1, ed.x0 + 30.0, ed.y0 - 40.0, 0, 1, t = 3.4)
	_ = view_render_frame(v, 3.45)
	testing.expect(t, !v.shell.composer_editor.dragging && !v.shell.composer_editor.autoscroll_active)
	testing.expect(t, !view_render_frame(v, 3.55), "A5: releasing drag must return to zero idle frames")
}

// ============================================================================
// 5. A6 & A7: IME Caret Tracking, Cancel Callback, Click-in-Composition, Legacy 104B Host
// ============================================================================

@(test)
test_s6a_a6_a7_ime_caret_lines_cancel_callback_and_legacy_host :: proc(t: ^testing.T) {
	mock: S6A_Ime_Cancel_Mock
	defer s6a_mock_destroy(&mock)
	eng, v := s6a_setup_chat_view(&mock, .MacOS, 640.0, 700.0)
	defer engine_destroy(eng)
	defer view_destroy(v)

	// 1. IME caret Y tracks line 1, wrap line, and line 5; clamped when scrolled out of view.
	view_set_ime_composition(v, "yi", 2, 0)
	_ = view_render_frame(v, 2.0)
	y_line1 := mock.base.last_caret.y
	testing.expect(t, y_line1 >= v.shell.composer_text_rect.y0 && y_line1 < v.shell.composer_text_rect.y1)

	// Host commits -> must NOT call `ime_cancel`!
	mock.ime_cancel_count = 0
	view_commit_ime_text(v, "第一行内容")
	_ = view_render_frame(v, 2.05)
	testing.expect_value(t, mock.ime_cancel_count, 0)

	// Host clears composition with "" -> must NOT call `ime_cancel`!
	view_set_ime_composition(v, "abc", 3, 0)
	view_set_ime_composition(v, "", 0, 0)
	testing.expect_value(t, mock.ime_cancel_count, 0)

	// Compose spanning wrap boundary -> preedit touches >= 2 lines, caret on line 2 (below text box top)!
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "在接近行尾的地方准备触发自动折行，观察组字跨行定位：")
	view_set_ime_composition(v, "shurufazuzikuaerhangxianshixiahuaxian", 30, 0)
	_ = view_render_frame(v, 2.1)
	y_wrap_rel := mock.base.last_caret.y - v.shell.composer_text_rect.y0
	testing.expect(t, y_wrap_rel >= ui.EDITOR_LINE_H_DP, "A7: wrapped preedit caret must move to the wrapped line")
	view_commit_ime_text(v, "完成")

	// Move between line 1 and line 5 within the same 5-line Composer -> caret Y shifts by 4 line heights!
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "1\n2\n3\n4\n5")
	ime.text_buffer_set_cursor(&v.shell.composer, 1, false)
	view_set_ime_composition(v, "yi", 2, 0)
	_ = view_render_frame(v, 2.18)
	y_5line_row1 := mock.base.last_caret.y
	view_commit_ime_text(v, "一")
	ime.text_buffer_set_cursor(&v.shell.composer, len(v.shell.composer.data), false)
	view_set_ime_composition(v, "wu", 2, 0)
	_ = view_render_frame(v, 2.2)
	y_5line_row5 := mock.base.last_caret.y
	testing.expect(t, y_5line_row5 - y_5line_row1 >= 3.5 * ui.EDITOR_LINE_H_DP, "A7: line 5 IME caret must track line 5")
	view_commit_ime_text(v, "五")

	// Scroll caret out of visible text box -> ime_caret Y clamps to text area edge!
	b30: strings.Builder
	strings.builder_init(&b30, context.temp_allocator)
	for i in 1 ..= 30 {
		if i > 1 do strings.write_byte(&b30, '\n')
		fmt.sbprintf(&b30, "Line %d", i)
	}
	ime.text_buffer_clear(&v.shell.composer)
	ui.shell_insert_text(&v.shell, &v.store, strings.to_string(b30), .Paste)
	_ = view_render_frame(v, 2.3)
	// Manually scroll to top while caret stays on line 30.
	if ed_box := v.shell.composer_editor.last_box; ed_box != nil {
		ed_box.scroll.y = 0
		ed_box.scroll_target.y = 0
		v.shell.composer_editor.scroll_y = 0
	}
	v.dirty = true
	_ = view_render_frame(v, 2.35)
	ed_r := v.shell.composer_text_rect
	testing.expect(t, mock.base.last_caret.y >= ed_r.y0 && mock.base.last_caret.y + mock.base.last_caret.h <= ed_r.y1 + 0.5, "A7: offscreen caret must clamp to visible text area edge")

	// 2. Click inside actively composing Composer -> keeps marked text (undoable), calls `ime_cancel` ONCE, moves caret!
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "hello ")
	view_set_ime_composition(v, "shijie", 6, 0)
	_ = view_render_frame(v, 2.4)
	mock.ime_cancel_count = 0
	ed_r = v.shell.composer_text_rect
	s6a_pointer(v, 1, 1, ed_r.x0 + 2.0, ed_r.y0 + 10.0, 0, 1, t = 2.45)
	s6a_pointer(v, 2, 1, ed_r.x0 + 2.0, ed_r.y0 + 10.0, 0, 1, t = 2.46)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello shijie")
	testing.expect_value(t, mock.ime_cancel_count, 1)
	testing.expect(t, !v.shell.ime_comp.active)
	testing.expect_value(t, v.shell.composer.cursor, 0)
	// Undo removes "shijie" in one step!
	testing.expect(t, ime.text_buffer_undo(&v.shell.composer))
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello ")

	// 3. Switching input target (opening Command Palette) calls `ime_cancel` ONCE,
	//    and a stale commit arriving before the target resyncs must NOT land in the new input!
	view_set_ime_composition(v, "pinyin", 6, 0)
	mock.ime_cancel_count = 0
	_ = s6a_key(v, .MacOS, .K, 8) // opens palette
	testing.expect_value(t, mock.ime_cancel_count, 1)
	testing.expect(t, !v.shell.ime_comp.active)
	// Also test the direct target-mismatch guard in `shell_ime_commit` (stale commit before sync):
	_ = s6a_key(v, .MacOS, .Escape)
	view_set_ime_composition(v, "stale", 5, 0)
	v.shell.palette.open = true
	view_commit_ime_text(v, "stale_commit")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "")
	testing.expect(t, !v.shell.ime_comp.active)
	_ = s6a_key(v, .MacOS, .Escape)

	// Switching session during composition calls `ime_cancel` ONCE!
	view_set_ime_composition(v, "qiehuan", 7, 0)
	mock.ime_cancel_count = 0
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	testing.expect_value(t, mock.ime_cancel_count, 1)

	// Composing when no input target accepts text (e.g. Home page) calls `ime_cancel`!
	view_handle_page_message(v, `{"type":"route","entry":"/?app=pi.home.app"}`)
	_ = view_render_frame(v, 2.6)
	mock.ime_cancel_count = 0
	view_set_ime_composition(v, "orphan", 6, 0)
	testing.expect_value(t, mock.ime_cancel_count, 1)
	testing.expect(t, !v.shell.ime_comp.active)

	// 4. Legacy v1 host struct (104 bytes, missing `ime_cancel`) creates engine cleanly and never calls nil callback!
	legacy_mock: Mock_Host_State
	defer mock_host_destroy(&legacy_mock)
	legacy_cb := make_mock_callbacks(&legacy_mock)
	legacy_cb.struct_size = u32(offset_of(Host_Callbacks, ime_cancel))
	legacy_cb.ime_cancel = proc "c" (_ud: rawptr, _v: ^View) {
		context = runtime.default_context()
		panic("legacy host callback past struct_size must NEVER be copied or called")
	}
	legacy_eng := pi_odin_engine_create(&legacy_cb)
	testing.expect(t, legacy_eng != nil, "A6: legacy 104-byte host struct must be accepted")
	if legacy_eng != nil {
		defer pi_odin_engine_destroy(legacy_eng)
		ldesc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Metal_Layer, width = 800, height = 600, scale = 2.0}
		lv := pi_odin_view_create(legacy_eng, &ldesc)
		defer pi_odin_view_destroy(lv)
		// Open palette to trigger `ime_cancel` via C ABI — must NOT crash or invoke the out-of-bounds pointer!
		pi_odin_view_set_active(lv, true)
		comp_s := string_to_str("abc")
		pi_odin_view_ime_compose(lv, comp_s, 3, 0)
		b_pal := ui.shortcut_binding_for(lv.store.host_ctx.platform, .Command_Menu)
		k_ev := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(lv.store.host_ctx.platform, b_pal.first.key), modifiers = b_pal.first.mods}
		_ = pi_odin_view_key(lv, &k_ev)
	}
}

// ============================================================================
// 6. A8: 200-Line Paste + Single Undo, >1 MiB Paste Toast, Draft Undo Persistence, Merge & Send Clear
// ============================================================================

@(test)
test_s6a_a8_paste_200_lines_limit_toast_and_draft_undo_lifecycle :: proc(t: ^testing.T) {
	mock: S6A_Ime_Cancel_Mock
	defer s6a_mock_destroy(&mock)
	eng, v := s6a_setup_chat_view(&mock, .MacOS, 1000.0, 700.0)
	defer engine_destroy(eng)
	defer view_destroy(v)

	// 1. Paste 200 lines with `\r\n`, `\r`, `\t`, and stripped control bytes (\x01, \x07, \x7F) -> intact & single undo!
	view_insert_text(v, "prefix:")
	pb: strings.Builder
	strings.builder_init(&pb, context.temp_allocator)
	expected_b: strings.Builder
	strings.builder_init(&expected_b, context.temp_allocator)
	strings.write_string(&expected_b, "prefix:")
	for i in 1 ..= 200 {
		if i > 1 {
			if i % 2 == 0 {
				strings.write_string(&pb, "\r\n")
			} else {
				strings.write_byte(&pb, '\r')
			}
			strings.write_byte(&expected_b, '\n')
		}
		fmt.sbprintf(&pb, "\tLine %03d\x01\x07中文", i)
		fmt.sbprintf(&expected_b, "\tLine %03d中文", i)
	}
	mock.base.clipboard = strings.clone(strings.to_string(pb))
	_ = s6a_key(v, .MacOS, .V, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), strings.to_string(expected_b))

	// Single Cmd+Z returns cleanly to "prefix:"!
	_ = s6a_key(v, .MacOS, .Z, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "prefix:")

	// 2. Switch to session 2, type, switch back to session 1 -> session 1 undo/redo STILL works!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	view_insert_text(v, "beta draft")
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "prefix:")
	// Redo restores the 200-line paste on session 1!
	_ = s6a_key(v, .MacOS, .Z, 8 | 1)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), strings.to_string(expected_b))
	// Undo back to "prefix:", then undo back to ""!
	_ = s6a_key(v, .MacOS, .Z, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "prefix:")
	_ = s6a_key(v, .MacOS, .Z, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// 3. Sending clears undo history so Cmd+Z CANNOT bring back sent text!
	view_insert_text(v, "send me")
	_ = s6a_key(v, .MacOS, .Enter, 0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	_ = s6a_key(v, .MacOS, .Z, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// 4. Merging two non-empty drafts clears undo history!
	view_insert_text(v, "part1")
	ui.shell_migrate_draft_key(&v.shell, "session:ses_2", "session:ses_1")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "part1\nbeta draft")
	testing.expect(t, !ime.text_buffer_can_undo(&v.shell.composer), "A1: merging two non-empty drafts must clear undo history")

	// 5. Clipboard > 1 MiB must NOT paste and must show `composer.paste_too_large` toast!
	ime.text_buffer_clear(&v.shell.composer)
	delete(mock.base.clipboard)
	mock.base.clipboard = strings.repeat("X", 1024 * 1024 + 1)
	_ = s6a_key(v, .MacOS, .V, 8)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "The clipboard text is too long to paste.", "A8: >1 MiB clipboard must trigger composer.paste_too_large toast")
}
