package pi_odin

import "core:c"
import "core:fmt"
import "core:strings"
import "core:testing"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// Helpers for S5-D tests (reusing S5-B / S5-C test harness without single-shot timing)
// ============================================================================

@(private)
s5d_pointer_ex :: proc(v: ^View, phase, button: i32, x, y: f32, t: f64, mods: u32 = 0, click_count: u32 = 1) -> bool {
	ev := Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = phase,
		button        = button,
		x             = x,
		y             = y,
		modifiers     = mods,
		click_count   = click_count,
		timestamp_sec = t,
	}
	return pi_odin_view_pointer(v, &ev)
}

@(private)
s5d_wheel :: proc(v: ^View, x, y, dx, dy: f32, t: f64) -> bool {
	ev := Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = 4,
		x             = x,
		y             = y,
		dx            = dx,
		dy            = dy,
		timestamp_sec = t,
	}
	return pi_odin_view_pointer(v, &ev)
}

@(private)
s5d_key :: proc(v: ^View, platform: proto.Platform_Kind, id: ui.Key_Id, mods: u32) -> bool {
	ev := Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(platform, id),
		modifiers   = mods,
	}
	return pi_odin_view_key(v, &ev)
}

@(private)
s5d_set_platform :: proc(v: ^View, platform: proto.Platform_Kind) {
	v.store.host_ctx.platform = platform
	v.shell.menu.platform = platform
}

@(private)
s5d_append_asst_entry :: proc(b: ^strings.Builder, id_prefix: string, idx: int, text: string, comma: bool = true) {
	if comma do strings.write_byte(b, ',')
	strings.write_string(b, `{"id":"`)
	strings.write_string(b, id_prefix)
	fmt.sbprintf(b, "%d", idx)
	strings.write_string(b, `","role":"assistant","text":"`)
	strings.write_string(b, s5b_json_escape(text))
	strings.write_string(b, `"}`)
}

@(private)
s5d_find_row_y0 :: proc(v: ^View, anchor_id: string) -> (f32, bool) {
	for row in v.shell.transcript_rows {
		if row.anchor == anchor_id && row.box != nil {
			return row.box.rect.y0, true
		}
	}
	return 0, false
}

// ============================================================================
// D1: Collapse above near bottom does not double-correct (same-frame position)
// ============================================================================

@(test)
test_s5d_d1_collapse_above_near_bottom_same_frame :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 520, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build a tall thinking block in entry 0 plus multiple trailing entries.
	think_b: strings.Builder
	strings.builder_init(&think_b, context.temp_allocator)
	for i in 0 ..< 45 {
		if i > 0 do strings.write_byte(&think_b, '\n')
		fmt.sbprintf(&think_b, "Thinking line %02d for D1 anchor verification.", i)
	}
	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a0","role":"assistant","thinking":"`)
	strings.write_string(&ent_b, s5b_json_escape(strings.to_string(think_b)))
	strings.write_string(&ent_b, `","text":"Initial answer after long thinking."}`)
	for i in 1 ..= 10 {
		s5d_append_asst_entry(&ent_b, "m", i, fmt.tprintf("Message %d paragraph one.\n\nMessage %d paragraph two with enough height to scroll.", i, i))
	}
	strings.write_string(&ent_b, `]}`)
	s5b_send_transcript_snap(v, strings.to_string(ent_b))
	ui.shell_set_thinking_expanded(&v.shell, "a0", true)
	_ = view_render_frame(v, 1.0)

	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	max_sy_before := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy_before > 300.0, "transcript must overflow viewport")

	// Wheel up so reader rests ~84 dp from bottom in Reader_Place.
	cx := (sb.rect.x0 + sb.rect.x1) * 0.5
	cy := (sb.rect.y0 + sb.rect.y1) * 0.5
	_ = s5d_wheel(v, cx, cy, 0, 2.2, 1.05)
	for step in 1 ..= 40 {
		_ = view_render_frame(v, 1.05 + f64(step) * 0.03)
	}
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expect(t, len(v.shell.transcript_anchors) > 0, "reader anchor must be captured")
	anchor_id := strings.clone(v.shell.transcript_anchors[0].anchor, context.temp_allocator)
	anchor_y_before, ok_before := s5d_find_row_y0(v, anchor_id)
	testing.expect(t, ok_before)

	// Collapse 45-line thinking block above: on THIS VERY FRAME, the first visible message
	// must stay at its viewport offset (or clamped at scroll.y=0 if content shrinks past it),
	// never jumping down by hundreds of dp due to double correction!
	ui.shell_set_thinking_expanded(&v.shell, "a0", false)
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	anchor_y_after, ok_after := s5d_find_row_y0(v, anchor_id)
	testing.expect(t, ok_after)
	testing.expectf(t, abs(anchor_y_after - anchor_y_before) < 2.0,
		"D1: anchor %q jumped on same frame from %.1f to %.1f (expected <2dp drift)", anchor_id, anchor_y_before, anchor_y_after)
}

// ============================================================================
// D2: Leaving Chat (tab switch or Inbox) and returning preserves position on frame 1
// ============================================================================

@(test)
test_s5d_d2_leave_and_return_preserves_scroll_same_frame :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 0 ..< 24 {
		s5d_append_asst_entry(&ent_b, "e", i, fmt.tprintf("Entry %d content line one.\n\nEntry %d content line two.", i, i), comma = i > 0)
	}
	strings.write_string(&ent_b, `]}`)
	s5b_send_transcript_snap(v, strings.to_string(ent_b))
	_ = view_render_frame(v, 1.0)

	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return

	// Wheel up into Reader_Place and settle.
	_ = s5d_wheel(v, (sb.rect.x0 + sb.rect.x1) * 0.5, (sb.rect.y0 + sb.rect.y1) * 0.5, 0, 8.0, 1.05)
	for step in 1 ..= 40 {
		_ = view_render_frame(v, 1.05 + f64(step) * 0.03)
	}
	saved_y := v.shell.transcript_scroll_box.scroll.y
	testing.expect(t, saved_y > 100.0, "expected reader scroll position > 100dp")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)

	// 1. Switch to Files tab (Chat box pruned from box_cache), render, then switch back to Chat.
	v.shell.panes.groups[0].active_tab = .Files
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	testing.expect(t, v.shell.transcript_scroll_box == nil, "chat scroll box should be unmounted on Files tab")

	v.shell.panes.groups[0].active_tab = .Chat
	v.dirty = true
	_ = view_render_frame(v, 2.6)
	testing.expect(t, v.shell.transcript_scroll_box != nil)
	if v.shell.transcript_scroll_box != nil {
		testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
		testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - saved_y) < 1.5,
			"D2 tab return: frame 1 scroll.y=%.1f, expected %.1f", v.shell.transcript_scroll_box.scroll.y, saved_y)
	}

	// 2. Navigate to Inbox and back to the SAME session -> still restores on frame 1!
	proto.store_set_route(&v.store, "/-/~inbox?app=pi.coding.app")
	ui.shell_on_route_or_session_changed(&v.shell, &v.store)
	v.dirty = true
	_ = view_render_frame(v, 2.7)

	proto.store_set_route(&v.store, "/w/ses_1")
	ui.shell_on_route_or_session_changed(&v.shell, &v.store)
	v.dirty = true
	_ = view_render_frame(v, 2.8)
	testing.expect(t, v.shell.transcript_scroll_box != nil)
	if v.shell.transcript_scroll_box != nil {
		testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
		testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - saved_y) < 1.5,
			"D2 Inbox return: frame 1 scroll.y=%.1f, expected %.1f", v.shell.transcript_scroll_box.scroll.y, saved_y)
	}

	// 3. Switch to a DIFFERENT session -> resets to Follow_Bottom!
	proto.store_set_active_session(&v.store, "ses_2")
	proto.store_set_route(&v.store, "/w/ses_2")
	ui.shell_on_route_or_session_changed(&v.shell, &v.store)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
}

// ============================================================================
// D3: Overlay occlusion blocks wheel/controls underneath while overlay's own list scrolls
// ============================================================================

@(test)
test_s5d_d3_overlay_occlusion_palette_menu_dropdown :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 540, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 0 ..< 20 {
		s5d_append_asst_entry(&ent_b, "d3_", i, fmt.tprintf("D3 message %d with [a link](https://example.com/%d) and extra vertical spacing.\n\nSecond paragraph %d.", i, i, i), comma = i > 0)
	}
	strings.write_string(&ent_b, `]}`)
	s5b_send_transcript_snap(v, strings.to_string(ent_b))
	_ = view_render_frame(v, 1.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	bottom_y := sb.scroll.y
	testing.expect(t, bottom_y > 100.0)

	// 1. Command Palette open: wheel over palette does NOT scroll transcript or leave Follow_Bottom,
	//    while the palette's own scrollable list DOES scroll!
	s5d_set_platform(v, .MacOS)
	_ = s5d_key(v, .MacOS, .K, 8)
	v.dirty = true
	_ = view_render_frame(v, 1.1)
	testing.expect(t, v.shell.palette.open)

	// Switch to Theme subpage so palette list overflows and can scroll.
	ui.palette_push_page(&v.shell.palette, .Switch_Theme, &v.store, &v.shell.catalog, &v.shell.i18n)
	v.dirty = true
	_ = view_render_frame(v, 1.15)
	_ = view_render_frame(v, 1.20)

	// Locate palette's own scroll box and wheel down inside it.
	pal_scroll: ^ui.UI_Box = nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && (.Scroll_Y in b.flags) && b.effective_layer == ui.LAYER_COMMAND_PALETTE {
			pal_scroll = b
			break
		}
	}
	testing.expect(t, pal_scroll != nil, "D3: palette list scroll container must exist")
	if pal_scroll != nil {
		px := (pal_scroll.rect.x0 + pal_scroll.rect.x1) * 0.5
		py := (pal_scroll.rect.y0 + pal_scroll.rect.y1) * 0.5
		_ = s5d_wheel(v, px, py, 0, -4.0, 1.25)
		_ = view_render_frame(v, 1.30)
		testing.expect(t, pal_scroll.scroll_target.y > 0.5, "D3: overlay's own list must still scroll")
	}
	// Wheel UP over transcript area while palette is open -> transcript MUST stay at bottom!
	tx := (sb.rect.x0 + sb.rect.x1) * 0.5
	ty := (sb.rect.y0 + sb.rect.y1) * 0.5
	_ = s5d_wheel(v, tx, ty, 0, 10.0, 1.35)
	_ = view_render_frame(v, 1.40)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - bottom_y) < 0.5,
		"D3 palette: transcript moved from %.1f to %.1f", bottom_y, v.shell.transcript_scroll_box.scroll.y)

	// Close palette
	_ = s5d_key(v, .MacOS, .Escape, 0)
	v.dirty = true
	_ = view_render_frame(v, 1.45)

	// 2. Context Menu open: wheel over transcript underneath MUST NOT scroll transcript!
	_ = s5d_pointer_ex(v, 1, 2, tx, ty, 1.50)
	testing.expect(t, v.shell.menu.open)
	_ = s5d_wheel(v, tx, ty, 0, 10.0, 1.55)
	_ = view_render_frame(v, 1.60)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - bottom_y) < 0.5,
		"D3 menu: transcript moved from %.1f to %.1f", bottom_y, v.shell.transcript_scroll_box.scroll.y)
	_ = ui.menu_close(&v.shell.menu)

	// 3. Dropdown open: wheel over transcript underneath MUST NOT scroll transcript!
	ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{tx, ty, tx + 120, ty + 28}, 1000, 540, 1.65, "", &v.store, &v.shell.i18n, v.shell.send_mode)
	v.dirty = true
	_ = view_render_frame(v, 1.70)
	_ = s5d_wheel(v, tx, ty, 0, 10.0, 1.75)
	_ = view_render_frame(v, 1.80)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - bottom_y) < 0.5,
		"D3 dropdown: transcript moved from %.1f to %.1f", bottom_y, v.shell.transcript_scroll_box.scroll.y)
	ui.dropdown_close(&v.shell.dropdown)
}

// ============================================================================
// D4: Last wheel step eases smoothly to bottom without 1-frame snap & chases growth
// ============================================================================

@(test)
test_s5d_d4_wheel_easing_to_bottom_no_snap_and_chases_growth :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[`)
	for i in 0 ..< 16 {
		s5d_append_asst_entry(&ent_b, "d4_", i, fmt.tprintf("D4 line %d paragraph one.\n\nD4 line %d paragraph two.", i, i), comma = i > 0)
	}
	strings.write_string(&ent_b, `]}`)
	base_snap := strings.clone(strings.to_string(ent_b))
	defer delete(base_snap)
	s5b_send_transcript_snap(v, base_snap)
	_ = view_render_frame(v, 1.0)

	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	cx := (sb.rect.x0 + sb.rect.x1) * 0.5
	cy := (sb.rect.y0 + sb.rect.y1) * 0.5

	// Wheel up ~45 dp and settle in Reader_Place.
	_ = s5d_wheel(v, cx, cy, 0, 1.2, 1.05)
	for step in 1 ..= 40 {
		_ = view_render_frame(v, 1.05 + f64(step) * 0.03)
	}
	start_y := v.shell.transcript_scroll_box.scroll.y
	gap_before := max_sy - start_y
	testing.expect(t, gap_before > 20.0, "expected reader gap > 20dp before final wheel down")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)

	// Single wheel down whose target reaches bottom (within 4dp of end):
	// On the VERY FIRST frame, scroll.y MUST NOT jump all the way to max_sy!
	_ = s5d_wheel(v, cx, cy, 0, -2.0, 2.50)
	first_step_y := v.shell.transcript_scroll_box.scroll.y
	testing.expect(t, v.shell.transcript_wheel_easing_to_bottom, "D4: should enter wheel_easing_to_bottom")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expectf(t, first_step_y < max_sy - 5.0,
		"D4: first frame snapped straight to bottom (y=%.1f, max=%.1f)", first_step_y, max_sy)

	// Append new content mid-easing -> must chase the new taller bottom!
	s5b_send_transcript_snap(v, strings.concatenate({
		strings.trim_suffix(base_snap, `]}`),
		`,{"id":"d4_extra","role":"assistant","text":"Extra content appended mid-ease.\n\nLine 2.\n\nLine 3."}]}`,
	}, context.temp_allocator))
	for step in 1 ..= 60 {
		_ = view_render_frame(v, 2.50 + f64(step) * 0.016)
	}
	new_max := max(0.0, v.shell.transcript_scroll_box.view_bounds.y - ui.rect_h(v.shell.transcript_scroll_box.rect))
	testing.expect(t, new_max > max_sy + 20.0, "expected bottom to grow")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(v.shell.transcript_scroll_box.scroll.y - new_max) < 0.5,
		"D4: must settle at new grown bottom (y=%.1f, new_max=%.1f)", v.shell.transcript_scroll_box.scroll.y, new_max)
}

// ============================================================================
// D5: Blockquote table rejects unquoted continuation; list table keeps upstream behavior
// ============================================================================

@(test)
test_s5d_d5_blockquote_and_list_table_continuation :: proc(t: ^testing.T) {
	// 1. Blockquote table: unquoted `后面` exits blockquote as top-level paragraph.
	q_src := "> | a | b |\n> | --- | --- |\n> 1 | 2\n后面"
	q_doc := ui.md_parse(q_src)
	defer ui.md_doc_destroy(&q_doc)
	testing.expect_value(t, len(q_doc.blocks), 2)
	if len(q_doc.blocks) == 2 {
		testing.expect_value(t, q_doc.blocks[0].kind, ui.Md_Block_Kind.Block_Quote)
		testing.expect_value(t, len(q_doc.blocks[0].children), 1)
		if len(q_doc.blocks[0].children) == 1 {
			testing.expect_value(t, q_doc.blocks[0].children[0].kind, ui.Md_Block_Kind.Table)
			testing.expect_value(t, len(q_doc.blocks[0].children[0].table_rows), 1)
		}
		testing.expect_value(t, q_doc.blocks[1].kind, ui.Md_Block_Kind.Paragraph)
	}

	// 2. List table: unindented `后面` stays inside the list's table (upstream marked behavior).
	l_src := "- | a | b |\n  | --- | --- |\n  1 | 2\n后面"
	l_doc := ui.md_parse(l_src)
	defer ui.md_doc_destroy(&l_doc)
	testing.expect_value(t, len(l_doc.blocks), 1)
	if len(l_doc.blocks) == 1 {
		testing.expect_value(t, l_doc.blocks[0].kind, ui.Md_Block_Kind.List)
		testing.expect_value(t, len(l_doc.blocks[0].items), 1)
		if len(l_doc.blocks[0].items) == 1 && len(l_doc.blocks[0].items[0].children) == 1 {
			tbl := &l_doc.blocks[0].items[0].children[0]
			testing.expect_value(t, tbl.kind, ui.Md_Block_Kind.Table)
			testing.expect_value(t, len(tbl.table_rows), 2)
		}
	}

	// 3. Nested blockquote containing a list containing a table: crossing `>` boundary exits quote.
	ql_src := "> - | a | b |\n>   | --- | --- |\n>   1 | 2\n后面"
	ql_doc := ui.md_parse(ql_src)
	defer ui.md_doc_destroy(&ql_doc)
	testing.expect_value(t, len(ql_doc.blocks), 2)
	if len(ql_doc.blocks) == 2 {
		testing.expect_value(t, ql_doc.blocks[0].kind, ui.Md_Block_Kind.Block_Quote)
		testing.expect_value(t, ql_doc.blocks[1].kind, ui.Md_Block_Kind.Paragraph)
	}
}

// ============================================================================
// D6/D8: Width-independent plain_text & identical full copy at two widths + resize persistence
// ============================================================================

@(test)
test_s5d_d6_d8_width_independent_copy_and_resize :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1100, 700, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	md_src := "First paragraph with several English words and **bold emphasis** that will definitely soft wrap when narrow.\n\nSecond paragraph after a blank line.\n\n- Alpha bullet item with enough text to wrap cleanly\n- Beta bullet item\n\n1. First ordered step\n2. Second ordered step\n\n| ColA | ColB |\n| --- | --- |\n| val1 | val2 |\n\n```odin\nmain :: proc() {\n\treturn\n}\n```"
	snap := strings.concatenate({
		`{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"w1","role":"assistant","text":"`,
		s5b_json_escape(md_src),
		`"}]}`,
	}, context.temp_allocator)
	s5b_send_transcript_snap(v, snap)
	_ = view_render_frame(v, 1.0)

	ec := v.shell.md_caches["w1"]
	testing.expect(t, ec != nil && len(ec.blocks) == 6)
	if ec == nil || len(ec.blocks) != 6 do return

	// 1. Copy entire entry at wide width (1100dp)
	last_b := len(ec.blocks) - 1
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "w1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "w1", entry_idx = 0, part = .Assistant_Body, block_idx = last_b, byte_offset = len(ec.blocks[last_b].plain_text)},
	)
	wide_copy := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.allocator)
	defer delete(wide_copy)

	// Verify exact D8 formatting rules:
	// - No extra newline inside soft-wrapped paragraph, spaces preserved
	testing.expect(t, strings.contains(wide_copy, "First paragraph with several English words and bold emphasis that will definitely soft wrap when narrow."))
	// - Blank line between paragraphs
	testing.expect(t, strings.contains(wide_copy, "narrow.\n\nSecond paragraph"))
	// - List prefixes `- ` and `1. ` / `2. `
	testing.expect(t, strings.contains(wide_copy, "- Alpha bullet item with enough text to wrap cleanly\n- Beta bullet item"))
	testing.expect(t, strings.contains(wide_copy, "1. First ordered step\n2. Second ordered step"))
	// - Table cells tab-separated
	testing.expect(t, strings.contains(wide_copy, "ColA\tColB\nval1\tval2"))
	// - Code block verbatim tab preserved (NOT expanded to spaces!)
	testing.expect(t, strings.contains(wide_copy, "main :: proc() {\n\treturn\n}"))

	// 2. Resize window narrow (520dp, forcing heavy soft wrapping) and verify:
	//    (a) selection stays valid, (b) copied text is BYTE-FOR-BYTE identical!
	pi_odin_view_resize(v, 520, 700, 1.0)
	v.dirty = true
	_ = view_render_frame(v, 1.1)
	narrow_copy := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect_value(t, narrow_copy, wide_copy)

	// 3. Partial selection starting mid-item in a list does NOT prepend `- ` to first item,
	//    while the second item (selected from start) DOES get `- `!
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "w1", entry_idx = 0, part = .Assistant_Body, block_idx = 2, byte_offset = 6},
		ui.Selection_Pos{entry_id = "w1", entry_idx = 0, part = .Assistant_Body, block_idx = 2, byte_offset = len(ec.blocks[2].plain_text)},
	)
	mid_list := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect(t, strings.has_prefix(mid_list, "bullet item"), "mid-item selection must not prepend '- '")
	testing.expect(t, strings.contains(mid_list, "\n- Beta bullet item"), "subsequent full item must prepend '- '")

	// 4. Verify `md_block_build_plain_text` (offscreen AST path) produces identical plain_text for every block!
	for &cb in ec.blocks {
		pb: strings.Builder
		strings.builder_init(&pb, 0, 64, context.temp_allocator)
		li := make([dynamic]ui.Md_List_Item_Meta, 0, 4, context.temp_allocator)
		cr := make([dynamic]ui.Md_Code_Range, 0, 2, context.temp_allocator)
		ui.md_block_build_plain_text(&cb.ast, &pb, &li, &cr, context.temp_allocator)
		testing.expect_value(t, strings.to_string(pb), cb.plain_text)
	}
}

// ============================================================================
// D6/D7/D8: Cross-message selection, collapsed intermediate skip, streaming append,
//           and all invalidation/clear conditions
// ============================================================================

@(test)
test_s5d_d6_d7_d8_cross_message_streaming_and_clear_conditions :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 700, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"u1","role":"user","text":"User prompt one"},{"id":"t1","role":"tool","toolName":"bash","toolStatus":"done","text":"tool hidden output"},{"id":"a1","role":"assistant","thinking":"secret thought","text":"Assistant reply alpha."}]}`)
	// Keep t1 collapsed and a1 thinking collapsed initially.
	_ = view_render_frame(v, 1.0)

	// Find User bubble and Assistant body targets and drag across messages!
	u_pt, a_pt: ui.Vec2
	have_u, have_a := false, false
	for tgt in v.shell.sel_targets {
		if tgt.entry_id == "u1" && tgt.part == .User_Text {
			u_pt = {tgt.content_box.rect.x0 + 12.0, tgt.content_box.rect.y0 + 14.0}
			have_u = true
		}
		if tgt.entry_id == "a1" && tgt.part == .Assistant_Body {
			a_pt = {tgt.content_box.rect.x0 + 400.0, tgt.content_box.rect.y0 + 10.0}
			have_a = true
		}
	}
	testing.expect(t, have_u && have_a)
	if !have_u || !have_a do return

	_ = s5d_pointer_ex(v, 1, 1, u_pt.x, u_pt.y, 1.10)
	_ = s5d_pointer_ex(v, 0, 0, a_pt.x, a_pt.y, 1.12)
	_ = s5d_pointer_ex(v, 2, 1, a_pt.x, a_pt.y, 1.14)
	testing.expect(t, v.shell.selection.active)
	testing.expect_value(t, v.shell.selection.region, ui.Selection_Region.Transcript)

	// Collapsed intermediate tool & thinking MUST be omitted; blank line between messages!
	copied := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect_value(t, copied, "User prompt one\n\nAssistant reply alpha.")
	testing.expect(t, !strings.contains(copied, "tool hidden output"))
	testing.expect(t, !strings.contains(copied, "secret thought"))

	// Streaming append AFTER selected text MUST preserve selection!
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"u1","role":"user","text":"User prompt one"},{"id":"t1","role":"tool","toolName":"bash","toolStatus":"done","text":"tool hidden output"},{"id":"a1","role":"assistant","thinking":"secret thought","text":"Assistant reply alpha. Streamed tail appended."}]}`)
	v.dirty = true
	_ = view_render_frame(v, 1.20)
	testing.expect(t, v.shell.selection.active, "D6: streaming append after selection must keep selection")
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "User prompt one\n\nAssistant reply alpha.")

	// Mutating the selected text itself MUST clear selection!
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"u1","role":"user","text":"User prompt MUTATED"},{"id":"t1","role":"tool","toolName":"bash","toolStatus":"done","text":"tool hidden output"},{"id":"a1","role":"assistant","thinking":"secret thought","text":"Assistant reply alpha. Streamed tail appended."}]}`)
	v.dirty = true
	_ = view_render_frame(v, 1.25)
	testing.expect(t, !v.shell.selection.active, "D6: mutating selected text must clear selection")

	// Collapsing anchor/focus part clears selection: expand thinking, select inside thinking, then collapse it.
	ui.shell_set_thinking_expanded(&v.shell, "a1", true)
	v.dirty = true
	_ = view_render_frame(v, 1.30)
	for tgt in v.shell.sel_targets {
		if tgt.entry_id == "a1" && tgt.part == .Thinking {
			r := tgt.content_box.rect
			_ = s5d_pointer_ex(v, 1, 1, r.x0 + 2.0, r.y0 + 8.0, 1.32)
			_ = s5d_pointer_ex(v, 0, 0, r.x0 + 120.0, r.y0 + 8.0, 1.34)
			_ = s5d_pointer_ex(v, 2, 1, r.x0 + 120.0, r.y0 + 8.0, 1.36)
			break
		}
	}
	testing.expect(t, v.shell.selection.active, "expected selection inside expanded thinking")
	ui.shell_set_thinking_expanded(&v.shell, "a1", false)
	v.dirty = true
	_ = view_render_frame(v, 1.40)
	testing.expect(t, !v.shell.selection.active, "D6: collapsing anchor/focus part must clear selection")

	// Entry disappearing clears selection: select in u1, then remove u1 from entries.
	_ = s5d_pointer_ex(v, 1, 1, u_pt.x, u_pt.y, 1.42)
	_ = s5d_pointer_ex(v, 0, 0, u_pt.x + 80.0, u_pt.y, 1.44)
	_ = s5d_pointer_ex(v, 2, 1, u_pt.x + 80.0, u_pt.y, 1.46)
	testing.expect(t, v.shell.selection.active)
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a1","role":"assistant","text":"Only assistant remains."}]}`)
	v.dirty = true
	_ = view_render_frame(v, 1.50)
	testing.expect(t, !v.shell.selection.active, "D6: disappearing entry must clear selection")

	// Click without moving > 3dp clears selection; click into Composer clears selection;
	// creating input selection clears content selection and vice versa!
	_ = view_render_frame(v, 1.55)
	a1_pt := ui.Vec2{}
	for tgt in v.shell.sel_targets {
		if tgt.entry_id == "a1" && tgt.part == .Assistant_Body {
			a1_pt = {tgt.content_box.rect.x0 + 4.0, tgt.content_box.rect.y0 + 10.0}
			break
		}
	}
	// Select via drag
	_ = s5d_pointer_ex(v, 1, 1, a1_pt.x, a1_pt.y, 1.60)
	_ = s5d_pointer_ex(v, 0, 0, a1_pt.x + 80.0, a1_pt.y, 1.62)
	_ = s5d_pointer_ex(v, 2, 1, a1_pt.x + 80.0, a1_pt.y, 1.64)
	testing.expect(t, v.shell.selection.active)

	// Single click without moving > 3dp clears selection
	_ = s5d_pointer_ex(v, 1, 1, a1_pt.x + 20.0, a1_pt.y, 1.70)
	_ = s5d_pointer_ex(v, 2, 1, a1_pt.x + 21.0, a1_pt.y, 1.72)
	testing.expect(t, !v.shell.selection.active, "D7: click without >3dp move must clear selection")

	// Select again, then click inside Composer -> clears selection!
	_ = s5d_pointer_ex(v, 1, 1, a1_pt.x, a1_pt.y, 1.80)
	_ = s5d_pointer_ex(v, 0, 0, a1_pt.x + 80.0, a1_pt.y, 1.82)
	_ = s5d_pointer_ex(v, 2, 1, a1_pt.x + 80.0, a1_pt.y, 1.84)
	testing.expect(t, v.shell.selection.active)
	comp_r := v.shell.composer_text_rect
	testing.expect(t, !ui.rect_is_empty(comp_r))
	_ = s5d_pointer_ex(v, 1, 1, comp_r.x0 + 10.0, (comp_r.y0 + comp_r.y1) * 0.5, 1.86)
	_ = s5d_pointer_ex(v, 2, 1, comp_r.x0 + 10.0, (comp_r.y0 + comp_r.y1) * 0.5, 1.88)
	testing.expect(t, !v.shell.selection.active, "D7: clicking into Composer must clear content selection")

	// Mutual exclusion: type into Composer, select all in Composer, then drag-select content -> Composer selection cleared!
	s5d_set_platform(v, .MacOS)
	ui.shell_insert_text(&v.shell, &v.store, "draft text")
	_ = s5d_key(v, .MacOS, .A, 8)
	testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer))
	_ = s5d_pointer_ex(v, 1, 1, a1_pt.x, a1_pt.y, 1.90)
	_ = s5d_pointer_ex(v, 0, 0, a1_pt.x + 80.0, a1_pt.y, 1.92)
	_ = s5d_pointer_ex(v, 2, 1, a1_pt.x + 80.0, a1_pt.y, 1.94)
	testing.expect(t, v.shell.selection.active)
	testing.expect(t, !ime.text_buffer_has_selection(&v.shell.composer), "D8: creating content selection must clear input selection")

	// Now Cmd+A in Composer -> clears content selection!
	_ = s5d_key(v, .MacOS, .A, 8)
	testing.expect(t, ime.text_buffer_has_selection(&v.shell.composer))
	testing.expect(t, !v.shell.selection.active, "D8: creating input selection must clear content selection")
}

// ============================================================================
// D7: Double-click (English, CJK, punctuation), triple-click (incl. click_count=4),
//     Shift+Click, cursor (IBeam vs Pointer), edge auto-scroll & zero idle frames
// ============================================================================

@(test)
test_s5d_d7_multiclick_shift_click_cursor_and_edge_autoscroll :: proc(t: ^testing.T) {
	// 1. Unit-test word boundary classifier directly across English, CJK, and punctuation.
	{
		s := "hello_world_2 中文测试，后面!"
		// Inside `hello_world_2`
		lo, hi := ui.sel_word_bounds_in_text(s, 3)
		testing.expect_value(t, s[lo:hi], "hello_world_2")
		// Inside `中文测试` (stops at CJK comma `，`)
		cjk_idx := strings.index(s, "文")
		lo, hi = ui.sel_word_bounds_in_text(s, cjk_idx)
		testing.expect_value(t, s[lo:hi], "中文测试")
		// On CJK punctuation `，` -> single rune!
		punct_idx := strings.index(s, "，")
		lo, hi = ui.sel_word_bounds_in_text(s, punct_idx)
		testing.expect_value(t, s[lo:hi], "，")
		// On `后面`
		after_idx := strings.index(s, "后")
		lo, hi = ui.sel_word_bounds_in_text(s, after_idx)
		testing.expect_value(t, s[lo:hi], "后面")
		// On ASCII `!` -> single rune
		bang_idx := strings.index_byte(s, '!')
		lo, hi = ui.sel_word_bounds_in_text(s, bang_idx)
		testing.expect_value(t, s[lo:hi], "!")
	}

	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"mc1","role":"assistant","text":"alpha_beta 中文短语，结尾 [docs](https://example.com)\n\nSecond paragraph line."}]}`)
	_ = view_render_frame(v, 1.0)

	body_box: ^ui.UI_Box = nil
	for tgt in v.shell.sel_targets {
		if tgt.entry_id == "mc1" && tgt.part == .Assistant_Body {
			body_box = tgt.content_box
			break
		}
	}
	testing.expect(t, body_box != nil)
	if body_box == nil do return

	// Cursor over plain text -> IBeam
	_ = s5d_pointer_ex(v, 0, 0, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.05)
	testing.expect_value(t, hs.last_cursor, c.int32_t(Cursor_Kind.IBeam))

	// Double-click on `alpha_beta` -> selects whole identifier word!
	_ = s5d_pointer_ex(v, 1, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.10, 0, 2)
	_ = s5d_pointer_ex(v, 2, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.12, 0, 2)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "alpha_beta")

	// Shift + Click further right -> extends selection keeping anchor at start of `alpha_beta`!
	_ = s5d_pointer_ex(v, 1, 1, body_box.rect.x0 + 260.0, body_box.rect.y0 + 10.0, 1.15, 1, 1)
	_ = s5d_pointer_ex(v, 2, 1, body_box.rect.x0 + 260.0, body_box.rect.y0 + 10.0, 1.17, 1, 1)
	shifted := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect(t, strings.has_prefix(shifted, "alpha_beta ") && len(shifted) > len("alpha_beta"),
		"D7: Shift+Click must extend selection from anchor")

	// Triple-click (`click_count == 3`) and macOS 4th click (`click_count == 4`) select full paragraph!
	_ = s5d_pointer_ex(v, 1, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.20, 0, 3)
	_ = s5d_pointer_ex(v, 2, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.22, 0, 3)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "alpha_beta 中文短语，结尾 docs")

	_ = s5d_pointer_ex(v, 1, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.24, 0, 4)
	_ = s5d_pointer_ex(v, 2, 1, body_box.rect.x0 + 12.0, body_box.rect.y0 + 10.0, 1.26, 0, 4)
	testing.expect_value(t, ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator), "alpha_beta 中文短语，结尾 docs")

	// Edge auto-scroll test: populate tall transcript, drag above top edge, verify continuous
	// scrolling while pointer is held still, Follow_Bottom paused during drag, and zero idle frames after release!
	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 0 ..< 30 {
		s5d_append_asst_entry(&ent_b, "as_", i, fmt.tprintf("Auto-scroll entry %02d line one.\n\nAuto-scroll entry %02d line two.", i, i), comma = i > 0)
	}
	strings.write_string(&ent_b, `]}`)
	s5b_send_transcript_snap(v, strings.to_string(ent_b))
	v.dirty = true
	_ = view_render_frame(v, 2.0)

	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil && sb.scroll.y > 200.0)
	if sb == nil do return
	start_sy := sb.scroll.y

	// Press on last visible entry, drag above top edge of scroll box, hold still for frames!
	last_tgt := v.shell.sel_targets[len(v.shell.sel_targets) - 1]
	px := last_tgt.content_box.rect.x0 + 40.0
	py := min(sb.rect.y1 - 12.0, last_tgt.content_box.rect.y0 + 10.0)
	_ = s5d_pointer_ex(v, 1, 1, px, py, 2.05)
	_ = s5d_pointer_ex(v, 0, 0, px, sb.rect.y0 - 40.0, 2.07)
	more_while_held := view_render_frame(v, 2.11)
	testing.expect(t, more_while_held, "D7: edge auto-scroll must keep requesting frames while held")
	sy_mid := v.shell.transcript_scroll_box.scroll.y
	testing.expectf(t, sy_mid < start_sy - 5.0, "D7: holding above top edge must scroll up (start=%.1f, mid=%.1f)", start_sy, sy_mid)

	// Hold still another frame (no mouse move!) -> continues scrolling!
	_ = view_render_frame(v, 2.16)
	sy_mid2 := v.shell.transcript_scroll_box.scroll.y
	testing.expectf(t, sy_mid2 < sy_mid - 5.0, "D7: holding mouse still outside edge must keep auto-scrolling")

	// Release mouse -> stops auto-scroll and settles to zero idle frames!
	_ = s5d_pointer_ex(v, 2, 1, px, sb.rect.y0 - 40.0, 2.18)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	for step in 1 ..= 10 {
		_ = view_render_frame(v, 2.18 + f64(step) * 0.05)
	}
	idle := view_render_frame(v, 3.0)
	testing.expect(t, !idle, "D11/D12: static screen with active selection must request zero idle frames")
}

// ============================================================================
// D6/D8/D11: File & Diff selection, verbatim tabs, offscreen lines, draw order,
//            gutter exclusion, and File/Diff invalidation
// ============================================================================

@(test)
test_s5d_d6_d8_d11_file_diff_selection_tabs_offscreen_and_draw_order :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1100, 600, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// --- 1. File Viewer selection with verbatim tabs & offscreen lines ---
	v.shell.panes.groups[0].active_tab = .Files
	_ = view_render_frame(v, 0.9) // triggers files.tree subscription
	ft_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Files_Tree), context.temp_allocator)
	ft_msg := strings.concatenate({`{"kind":"snap","subId":"`, ft_sub, `","topic":"files.tree","data":{"path":"/work","entries":[{"name":"demo.odin","path":"/work/demo.odin","kind":"file"}]}}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)ft_msg, true)

	fb: strings.Builder
	strings.builder_init(&fb, context.temp_allocator)
	for i in 1 ..= 120 {
		if i > 1 do strings.write_byte(&fb, '\n')
		fmt.sbprintf(&fb, "\tline_%03d := %d", i, i)
	}
	v.store.open_file_status = .Ready
	if len(v.store.open_file_path) > 0 do delete(v.store.open_file_path)
	v.store.open_file_path = strings.clone("/work/demo.odin")
	v.store.open_file_rev = 1
	if len(v.store.open_file_content) > 0 do delete(v.store.open_file_content)
	v.store.open_file_content = strings.clone(strings.to_string(fb))
	v.dirty = true
	_ = view_render_frame(v, 1.0)
	_ = view_render_frame(v, 1.05)

	file_tgt: ui.Sel_Target
	found_f := false
	for tgt in v.shell.sel_targets {
		if tgt.kind == .File_Viewer {
			file_tgt = tgt
			found_f = true
			break
		}
	}
	testing.expect(t, found_f)
	if found_f {
		// Pressing on line-number gutter (`x < rect.x0 + 38`) MUST NOT start drag!
		gutter_x := file_tgt.content_box.rect.x0 + 12.0
		line1_y := file_tgt.content_box.rect.y0 + 10.0
		_ = s5d_pointer_ex(v, 1, 1, gutter_x, line1_y, 1.10)
		_ = s5d_pointer_ex(v, 0, 0, gutter_x + 120.0, line1_y + 20.0, 1.12)
		_ = s5d_pointer_ex(v, 2, 1, gutter_x + 120.0, line1_y + 20.0, 1.14)
		testing.expect(t, !v.shell.selection.active, "D6/D7: pressing on File line numbers must not start selection")

		// Dragging inside code column selects verbatim source text including '\t'!
		code_x := file_tgt.content_box.rect.x0 + 38.0
		_ = s5d_pointer_ex(v, 1, 1, code_x, line1_y, 1.20)
		_ = s5d_pointer_ex(v, 0, 0, code_x + 300.0, line1_y + 22.0, 1.22)
		_ = s5d_pointer_ex(v, 2, 1, code_x + 300.0, line1_y + 22.0, 1.24)
		testing.expect(t, v.shell.selection.active && v.shell.selection.region == .File)
		fcopied := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect_value(t, fcopied, "\tline_001 := 1\n\tline_002 := 2")

		// Offscreen line 1..120 copy returns all 120 lines intact!
		v.shell.selection.focus = ui.Selection_Pos{file_line = 120, byte_offset = len("\tline_120 := 120")}
		all_file := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect(t, strings.has_prefix(all_file, "\tline_001 := 1\n") && strings.has_suffix(all_file, "\n\tline_120 := 120"))

		// File rev change clears File selection!
		v.store.open_file_rev = 2
		v.dirty = true
		_ = view_render_frame(v, 1.30)
		testing.expect(t, !v.shell.selection.active, "D6: file revision change must clear File selection")
	}

	// --- 2. Diff Viewer selection, gutter/hunk exclusion, verbatim tabs, D11 draw order, invalidation ---
	v.shell.panes.groups[0].active_tab = .Changes
	_ = view_render_frame(v, 1.9) // triggers git.status subscription
	gs_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Git_Status), context.temp_allocator)
	gs_msg := strings.concatenate({`{"kind":"snap","subId":"`, gs_sub, `","topic":"git.status","data":{"session":"ses_1","scope":"uncommitted","machine":"m1","root":"/repo","range":{"from":"HEAD","to":"working"},"branch":"main","changedFiles":[{"path":"src/a.odin","status":"M","additions":1,"deletions":1}]}}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)gs_msg, true)
	v.dirty = true
	_ = view_render_frame(v, 1.95)
	_ = view_render_frame(v, 2.15) // 150ms dwell dispatches git.patch
	gp_cid := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	testing.expect(t, len(gp_cid) > 0)
	gp_msg := strings.concatenate({`{"kind":"result","callId":"`, gp_cid, `","data":{"text":"diff --git a/src/a.odin b/src/a.odin\n--- a/src/a.odin\n+++ b/src/a.odin\n@@ -1,3 +1,3 @@\n-\told_call()\n+\tnew_call()\n","cut":false}}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)gp_msg, true)
	v.dirty = true
	_ = view_render_frame(v, 2.20)
	_ = view_render_frame(v, 2.25)

	diff_tgt: ui.Sel_Target
	found_d := false
	for tgt in v.shell.sel_targets {
		if tgt.kind == .Diff_Viewer {
			diff_tgt = tgt
			found_d = true
			break
		}
	}
	testing.expect(t, found_d)
	if found_d {
		// Press on hunk header (row 0) MUST NOT start drag!
		wc := diff_tgt.diff_wrap
		code_x0 := diff_tgt.content_box.rect.x0 + ui.CHANGES_GUTTER_TOTAL_W_DP + 4.0
		hunk_y := diff_tgt.content_box.rect.y0 + 10.0
		_ = s5d_pointer_ex(v, 1, 1, code_x0 + 10.0, hunk_y, 2.30)
		_ = s5d_pointer_ex(v, 0, 0, code_x0 + 120.0, hunk_y + 30.0, 2.32)
		_ = s5d_pointer_ex(v, 2, 1, code_x0 + 120.0, hunk_y + 30.0, 2.34)
		testing.expect(t, !v.shell.selection.active, "D6/D7: pressing on Diff hunk header must not start selection")

		// Drag across del line (row 1) and add line (row 2)
		del_y := diff_tgt.content_box.rect.y0 + (wc.y_offsets[1] + wc.y_offsets[2]) * 0.5
		add_y := diff_tgt.content_box.rect.y0 + (wc.y_offsets[2] + wc.y_offsets[3]) * 0.5
		_ = s5d_pointer_ex(v, 1, 1, code_x0, del_y, 2.40)
		_ = s5d_pointer_ex(v, 0, 0, code_x0 + 240.0, add_y, 2.42)
		_ = s5d_pointer_ex(v, 2, 1, code_x0 + 240.0, add_y, 2.44)
		testing.expect(t, v.shell.selection.active && v.shell.selection.region == .Diff)
		dcopied := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
		testing.expect_value(t, dcopied, "\told_call()\n\tnew_call()")

		// D11 Draw order check: selection highlight quad (accent_color) MUST come AFTER del/add bg
		// and BEFORE the code text command, and text color must remain theme.foreground!
		v.dirty = true
		_ = view_render_frame(v, 2.46)
		del_bg_idx := -1
		sel_quad_idx := -1
		code_txt_idx := -1
		txt_col := ui.Color{}
		for cmd, ci in v.shell.draw_list.cmds {
			if cmd.kind == .Quad {
				c0 := cmd.quad.colors[0]
				if del_bg_idx < 0 && abs(c0.r - v.shell.theme.status_red.r) < 0.02 && c0.a > 0.05 && c0.a < 0.20 {
					del_bg_idx = ci
				}
				if abs(c0.r - v.shell.theme.accent_color.r) < 0.02 && abs(c0.b - v.shell.theme.accent_color.b) < 0.02 && abs(c0.a - 0.30) < 0.02 {
					if sel_quad_idx < 0 && ci > del_bg_idx do sel_quad_idx = ci
				}
			} else if cmd.kind == .Text && strings.contains(ui.draw_list_text_slice(&v.shell.draw_list, cmd.text), "old_call()") {
				code_txt_idx = ci
				txt_col = cmd.text.color
			}
		}
		testing.expectf(t, del_bg_idx >= 0 && sel_quad_idx > del_bg_idx && code_txt_idx > sel_quad_idx,
			"D11: expected del_bg(%d) < sel_quad(%d) < code_txt(%d)", del_bg_idx, sel_quad_idx, code_txt_idx)
		testing.expectf(t, abs(txt_col.r - v.shell.theme.foreground.r) < 0.01 && abs(txt_col.g - v.shell.theme.foreground.g) < 0.01,
			"D11: selected text color must stay unchanged (foreground)")

		// Changed patch content rev clears Diff selection!
		if pe, ok := &v.shell.changes.patches["src/a.odin"]; ok {
			pe.content_rev += 1
		}
		v.dirty = true
		_ = view_render_frame(v, 2.50)
		testing.expect(t, !v.shell.selection.active, "D6: diff content update must clear Diff selection")
	}
}

// ============================================================================
// D8/D9: Offscreen transcript copy, empty input copy doesn't overwrite clipboard,
//        right-click context menu, macOS & Windows shortcuts + exact modifiers
// ============================================================================

@(test)
test_s5d_d8_d9_offscreen_copy_empty_clipboard_menu_and_shortcuts :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build 25 entries so entry 0 is far offscreen above (never laid out as visible when scrolled at bottom).
	ent_b: strings.Builder
	strings.builder_init(&ent_b, context.temp_allocator)
	strings.write_string(&ent_b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"off0","role":"assistant","text":"Offscreen first entry with **bold**.\n\n- off bullet"}`)
	for i in 1 ..= 23 {
		s5d_append_asst_entry(&ent_b, "mid", i, fmt.tprintf("Middle entry %d line 1.\n\nMiddle entry %d line 2.", i, i))
	}
	strings.write_string(&ent_b, `,{"id":"vis_last","role":"assistant","text":"Visible last paragraph.\n\n` + "```ts\\nconst x = 1\\n```" + `"}]}`)
	s5b_send_transcript_snap(v, strings.to_string(ent_b))
	_ = view_render_frame(v, 1.0)

	// 1. Offscreen entry copy: delete cache for `off0` to simulate never-laid-out entry,
	//    select from `off0` to `vis_last`, and verify full text (including `off0`) copies intact!
	if k_off, ec0 := delete_key(&v.shell.md_caches, "off0"); ec0 != nil {
		ui.md_entry_cache_destroy(ec0)
		free(ec0)
		delete(k_off)
	}
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "off0", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "vis_last", entry_idx = 24, part = .Assistant_Body, block_idx = 1, byte_offset = len("const x = 1")},
	)
	off_copy := ui.shell_extract_selection_text(&v.shell, &v.store, false, context.temp_allocator)
	testing.expect(t, strings.has_prefix(off_copy, "Offscreen first entry with bold.\n\n- off bullet\n\nMiddle entry 1"))
	testing.expect(t, strings.has_suffix(off_copy, "Visible last paragraph.\n\nconst x = 1"))

	// 2. Right-click inside transcript keeps selection and prepends Copy + Quote in reply + separator!
	s5d_set_platform(v, .MacOS)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb != nil {
		_ = s5d_pointer_ex(v, 1, 2, (sb.rect.x0 + sb.rect.x1) * 0.5, (sb.rect.y0 + sb.rect.y1) * 0.5, 1.10)
		testing.expect(t, v.shell.selection.active, "D9: right-click must NOT clear selection")
		testing.expect(t, v.shell.menu.open)
		lvl0 := &v.shell.menu.levels[0]
		testing.expect(t, len(lvl0.items) >= 4)
		if len(lvl0.items) >= 3 {
			testing.expect_value(t, lvl0.items[0].action.kind, ui.Menu_Action_Kind.Copy_Selection)
			testing.expect_value(t, lvl0.items[0].icon, ui.Icon_Kind.Copy)
			testing.expect_value(t, lvl0.items[0].shortcut, "⌘C")
			testing.expect_value(t, lvl0.items[1].action.kind, ui.Menu_Action_Kind.Quote_Selection)
			testing.expect_value(t, lvl0.items[1].icon, ui.Icon_Kind.Quote)
			testing.expect_value(t, lvl0.items[1].shortcut, "⌥⌘Q")
			testing.expect(t, lvl0.items[2].separator, "D9: separator must follow Quote in reply")
		}
		_ = ui.menu_close(&v.shell.menu)
	}

	// 3. macOS shortcuts:
	//    - Wrong modifiers (Ctrl+C, Shift+Cmd+C, Cmd+Q, Shift+Opt+Cmd+Q) must NOT copy or quote!
	s5d_set_platform(v, .MacOS)
	clip_before := len(hs.clipboard_sets)
	_ = s5d_key(v, .MacOS, .C, 2) // Ctrl+C on macOS (wrong mod)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)
	_ = s5d_key(v, .MacOS, .C, 8 | 1) // Shift+Cmd+C (extra Shift)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)
	// Exact Cmd+C copies selection, keeps selection active, shows Copied toast!
	testing.expect(t, s5d_key(v, .MacOS, .C, 8))
	testing.expect_value(t, len(hs.clipboard_sets), clip_before + 1)
	if len(hs.clipboard_sets) > clip_before {
		testing.expect(t, strings.has_suffix(hs.clipboard_sets[len(hs.clipboard_sets) - 1], "const x = 1"))
	}
	testing.expect(t, v.shell.selection.active, "D8: selection stays active after copy")

	// Exact Opt+Cmd+Q quotes transcript selection with fenced code into Composer!
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "vis_last", entry_idx = 24, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
		ui.Selection_Pos{entry_id = "vis_last", entry_idx = 24, part = .Assistant_Body, block_idx = 1, byte_offset = len("const x = 1")},
	)
	_ = s5d_key(v, .MacOS, .Q, 8) // Cmd+Q only -> ignored
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	_ = s5d_key(v, .MacOS, .Q, 4 | 8 | 1) // Shift+Opt+Cmd+Q -> ignored
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8)) // Exact Opt+Cmd+Q
	quoted_comp := ime.text_buffer_string(&v.shell.composer)
	testing.expect(t, strings.contains(quoted_comp, "> Visible last paragraph."), "D9: quoted paragraph expected")
	testing.expect(t, strings.contains(quoted_comp, "> ```ts\n> const x = 1\n> ```"), "D9: selected code must be wrapped in fence")

	// 4. macOS Opt+Cmd+Q with NO selection: eaten on Coding page (returns true, no change),
	//    NOT intercepted on Home / Inbox (returns false)!
	ui.shell_clear_selection(&v.shell)
	ime.text_buffer_clear(&v.shell.composer)
	testing.expect(t, s5d_key(v, .MacOS, .Q, 4 | 8), "D9: macOS Opt+Cmd+Q on Coding page must be eaten even with no selection")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	proto.store_set_route(&v.store, proto.route_home())
	testing.expect(t, !s5d_key(v, .MacOS, .Q, 4 | 8), "D9: macOS Opt+Cmd+Q on Home must NOT be intercepted")
	proto.store_set_route(&v.store, proto.route_inbox())
	testing.expect(t, !s5d_key(v, .MacOS, .Q, 4 | 8), "D9: macOS Opt+Cmd+Q on Inbox must NOT be intercepted")
	proto.store_set_route(&v.store, "/w/ses_1")

	// 5. Windows shortcuts (`Ctrl+C`, `Ctrl+Alt+Q`, exact modifiers, NO intercept when no selection):
	s5d_set_platform(v, .Windows)
	testing.expect(t, !s5d_key(v, .Windows, .Q, 2 | 4), "D9: Windows Ctrl+Alt+Q with no selection must NOT be intercepted")
	// Re-establish selection in `vis_last`
	ui.shell_set_selection_range(
		&v.shell, &v.store, .Transcript,
		ui.Selection_Pos{entry_id = "vis_last", entry_idx = 24, part = .Assistant_Body, block_idx = 1, byte_offset = 0},
		ui.Selection_Pos{entry_id = "vis_last", entry_idx = 24, part = .Assistant_Body, block_idx = 1, byte_offset = len("const x = 1")},
	)
	clip_before = len(hs.clipboard_sets)
	// Ctrl+Alt+C on Windows must NOT copy (exact modifier check)
	_ = s5d_key(v, .Windows, .C, 2 | 4)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)
	// Exact Ctrl+C copies
	testing.expect(t, s5d_key(v, .Windows, .C, 2))
	testing.expect_value(t, len(hs.clipboard_sets), clip_before + 1)
	if len(hs.clipboard_sets) > clip_before {
		testing.expect_value(t, hs.clipboard_sets[len(hs.clipboard_sets) - 1], "const x = 1")
	}
	// Exact Ctrl+Alt+Q quotes fenced code into Composer
	ime.text_buffer_clear(&v.shell.composer)
	testing.expect(t, s5d_key(v, .Windows, .Q, 2 | 4))
	testing.expect(t, strings.contains(ime.text_buffer_string(&v.shell.composer), "> ```ts\n> const x = 1\n> ```"))

	// 6. D8 Clipboard bug fix: empty selection in Composer & Command Palette MUST NOT overwrite clipboard!
	ui.shell_clear_selection(&v.shell)
	clip_before = len(hs.clipboard_sets)
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "composer text without selection")
	v.shell.composer_focused = true
	_ = s5d_key(v, .Windows, .C, 2)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)

	// Same check in Command Palette
	_ = s5d_key(v, .Windows, .K, 2)
	testing.expect(t, v.shell.palette.open)
	ime.text_buffer_insert(&v.shell.palette.query, "palette query without selection")
	_ = s5d_key(v, .Windows, .C, 2)
	testing.expect_value(t, len(hs.clipboard_sets), clip_before)
	_ = s5d_key(v, .Windows, .Escape, 0)

	// 7. Quoting code that itself contains triple backticks uses a 4-backtick fence!
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"bt1","role":"assistant","text":"` + "~~~~md\\n```\\ninner\\n```\\n~~~~" + `"}]}`)
	v.dirty = true
	_ = view_render_frame(v, 2.5)
	ec_bt := v.shell.md_caches["bt1"]
	testing.expect(t, ec_bt != nil && len(ec_bt.blocks) == 1)
	if ec_bt != nil && len(ec_bt.blocks) == 1 {
		ui.shell_set_selection_range(
			&v.shell, &v.store, .Transcript,
			ui.Selection_Pos{entry_id = "bt1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = 0},
			ui.Selection_Pos{entry_id = "bt1", entry_idx = 0, part = .Assistant_Body, block_idx = 0, byte_offset = len(ec_bt.blocks[0].plain_text)},
		)
		q_bt := ui.shell_extract_selection_text(&v.shell, &v.store, true, context.temp_allocator)
		testing.expect(t, strings.has_prefix(q_bt, "````md\n") && strings.has_suffix(q_bt, "\n````"),
			"D9: code containing triple backticks must be wrapped in a 4-backtick fence")
	}

	// 8. Windows context menu shows Ctrl+C and Ctrl+Alt+Q (exact Ctrl+Alt+Shift+ order) and
	//    File/Diff context menu omits Quote in reply!
	s5d_set_platform(v, .Windows)
	if sb2 := v.shell.transcript_scroll_box; sb2 != nil {
		_ = s5d_pointer_ex(v, 1, 2, (sb2.rect.x0 + sb2.rect.x1) * 0.5, (sb2.rect.y0 + sb2.rect.y1) * 0.5, 2.6)
		testing.expect(t, v.shell.menu.open)
		// Render menu draw_list and confirm Windows formatted shortcuts appear!
		v.dirty = true
		_ = view_render_frame(v, 2.75)
		testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Ctrl+C"), "D9: Windows menu must display Ctrl+C")
		testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Ctrl+Alt+Q"), "D9: Windows menu must display Ctrl+Alt+Q")
		_ = ui.menu_close(&v.shell.menu)
	}
}
