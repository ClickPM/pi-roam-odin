package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"
import "core:unicode/utf8"
import proto "proto"
import ui "ui"

// ============================================================================
// S5-C Tests: C1–C12
// ============================================================================

@(private)
MD_CASES_JSON :: #load("../../plugin/test/fixtures/markdown.cases.json", string)

@(private)
s5c_escape_dump :: proc(text: string, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, 0, len(text) + 8, allocator)
	i := 0
	for i < len(text) {
		if text[i] == '\\' {
			strings.write_string(&b, `\\`)
			i += 1
			continue
		}
		if text[i] == '\n' {
			strings.write_string(&b, `\n`)
			i += 1
			continue
		}
		// U+00A0 (NBSP) is UTF-8 0xC2 0xA0 -> rendered as ASCII space in gen.mjs
		if text[i] == 0xC2 && i + 1 < len(text) && text[i + 1] == 0xA0 {
			strings.write_byte(&b, ' ')
			i += 2
			continue
		}
		strings.write_byte(&b, text[i])
		i += 1
	}
	return strings.to_string(b)
}

@(private)
s5c_dump_runs :: proc(spans: []ui.Md_Span, allocator := context.temp_allocator) -> string {
	Run_Item :: struct {
		is_break: bool,
		flags:    string,
		url:      string,
		text:     strings.Builder,
	}
	items := make([dynamic]Run_Item, 0, len(spans), context.temp_allocator)

	push_run :: proc(items: ^[dynamic]Run_Item, flags, url, text: string) {
		if len(text) == 0 do return
		if len(items^) > 0 {
			last := &items^[len(items^) - 1]
			if !last.is_break && last.flags == flags && last.url == url {
				strings.write_string(&last.text, text)
				return
			}
		}
		it := Run_Item{flags = flags, url = url}
		strings.builder_init(&it.text, 0, len(text), context.temp_allocator)
		strings.write_string(&it.text, text)
		append(items, it)
	}

	for sp in spans {
		if sp.is_break {
			append(&items, Run_Item{is_break = true})
			continue
		}
		if len(sp.text) == 0 do continue
		// Alphabetical flags matching gen.mjs: b, c, i, s
		fb: [4]u8
		fn := 0
		if sp.bold   { fb[fn] = 'b'; fn += 1 }
		if sp.code   { fb[fn] = 'c'; fn += 1 }
		if sp.italic { fb[fn] = 'i'; fn += 1 }
		if sp.strike { fb[fn] = 's'; fn += 1 }
		fstr := strings.clone(string(fb[:fn]), context.temp_allocator)
		if sp.code {
			push_run(&items, fstr, sp.link_url, sp.text)
		} else {
			// Split any embedded '\n' into ⏎
			pos := 0
			part_idx := 0
			for pos <= len(sp.text) {
				rel := strings.index_byte(sp.text[pos:], '\n')
				end := rel >= 0 ? pos + rel : len(sp.text)
				if part_idx > 0 {
					append(&items, Run_Item{is_break = true})
				}
				if end > pos {
					push_run(&items, fstr, sp.link_url, sp.text[pos:end])
				}
				if rel < 0 do break
				pos = end + 1
				part_idx += 1
			}
		}
	}

	out: strings.Builder
	strings.builder_init(&out, 0, 64, allocator)
	for &it in items {
		if it.is_break {
			strings.write_string(&out, "⏎")
		} else {
			strings.write_byte(&out, '{')
			strings.write_string(&out, it.flags)
			if len(it.url) > 0 {
				strings.write_byte(&out, '@')
				strings.write_string(&out, it.url)
			}
			strings.write_byte(&out, '|')
			strings.write_string(&out, s5c_escape_dump(strings.to_string(it.text), context.temp_allocator))
			strings.write_byte(&out, '}')
		}
	}
	return strings.to_string(out)
}

@(private)
s5c_dump_blocks :: proc(blocks: []ui.Md_Block, pad: string, out: ^[dynamic]string) {
	child_pad := strings.concatenate({pad, " "}, context.temp_allocator)
	for &b in blocks {
		switch b.kind {
		case .Paragraph:
			append(out, fmt.tprintf("%sP %s", pad, s5c_dump_runs(b.inlines[:])))
		case .Heading:
			append(out, fmt.tprintf("%sH%d %s", pad, b.heading_level, s5c_dump_runs(b.inlines[:])))
		case .Thematic_Break:
			append(out, fmt.tprintf("%sHR", pad))
		case .Block_Quote:
			append(out, fmt.tprintf("%sQ", pad))
			s5c_dump_blocks(b.children[:], child_pad, out)
		case .Code_Block:
			append(out, fmt.tprintf("%sC %s|%s", pad, b.language, s5c_escape_dump(b.code)))
		case .List:
			for &it, ii in b.items {
				task_s := it.is_task ? (it.checked ? " [x]" : " [ ]") : ""
				if b.ordered {
					append(out, fmt.tprintf("%sI %d.%s", pad, b.list_start + ii, task_s))
				} else {
					append(out, fmt.tprintf("%sI *%s", pad, task_s))
				}
				s5c_dump_blocks(it.children[:], child_pad, out)
			}
		case .Table:
			dump_trow :: proc(row: ^ui.Md_Table_Row, aligns: []ui.Md_Table_Align) -> string {
				rb: strings.Builder
				strings.builder_init(&rb, 0, 64, context.temp_allocator)
				for &cell, ci in row.cells {
					al_ch: u8 = '-'
					if ci < len(aligns) {
						switch aligns[ci] {
						case .None:   al_ch = '-'
						case .Left:   al_ch = 's'
						case .Center: al_ch = 'c'
						case .Right:  al_ch = 'e'
						}
					}
					strings.write_byte(&rb, '[')
					strings.write_byte(&rb, al_ch)
					strings.write_string(&rb, s5c_dump_runs(cell.inlines[:]))
					strings.write_byte(&rb, ']')
				}
				return strings.to_string(rb)
			}
			append(out, fmt.tprintf("%sT %d", pad, len(b.table_aligns)))
			append(out, fmt.tprintf("%s H %s", pad, dump_trow(&b.table_head, b.table_aligns[:])))
			for &tr in b.table_rows {
				append(out, fmt.tprintf("%s R %s", pad, dump_trow(&tr, b.table_aligns[:])))
			}
		}
	}
}

@(private)
s5c_dump_doc :: proc(doc: ^ui.Md_Doc, allocator := context.temp_allocator) -> string {
	lines := make([dynamic]string, 0, 8, context.temp_allocator)
	s5c_dump_blocks(doc.blocks[:], "", &lines)
	return strings.join(lines[:], "\n", allocator)
}

@(test)
test_s5c_c1_temp_allocator_links_no_bad_free :: proc(t: ^testing.T) {
	// C1 regression: links with adjacent same-style text pieces previously called delete(prev.text)
	// with the default allocator while parsing link labels with context.temp_allocator.
	for src in ([]string{
		"[a*b](https://a.b)",
		"[x_1 * y](https://a.b)",
		"[**a** *b](https://a.b)",
		"[a &amp; b \\* c](https://a.b)",
	}) {
		doc := ui.md_parse(src)
		testing.expect_value(t, len(doc.blocks), 1)
		ui.md_doc_destroy(&doc)

		// Also verify passing an explicit allocator (temp_allocator) to md_parse works cleanly.
		doc_tmp := ui.md_parse(src, context.temp_allocator)
		testing.expect_value(t, len(doc_tmp.blocks), 1)
	}
}

@(test)
test_s5c_c3_shrink_above_materializes_entry_same_frame :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 500, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Entry 0 has a huge expanded thinking block pushing entry 1 well below the viewport.
	big_think_b: strings.Builder
	strings.builder_init(&big_think_b, context.temp_allocator)
	for i in 0 ..< 80 {
		if i > 0 do strings.write_byte(&big_think_b, '\n')
		fmt.sbprintf(&big_think_b, "Thinking line %02d with enough text to occupy vertical space.", i)
	}
	snap := strings.concatenate({
		`{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a0","role":"assistant","thinking":"`,
		s5b_json_escape(strings.to_string(big_think_b)),
		`","text":"Top reply."},{"id":"t1","role":"tool","toolName":"verify_c3_tool","toolStatus":"done","text":"ok"},{"id":"a1","role":"assistant","text":"Bottom reply C3.","createdAt":1766563200000}]}`,
	}, context.temp_allocator)
	s5b_send_transcript_snap(v, snap)
	testing.expect_value(t, len(v.store.transcript_entries), 3)
	ui.shell_set_thinking_expanded(&v.shell, "a0", true)
	_ = view_render_frame(v, 1.0)
	// Jump to top (Reader_Place at scroll.y = 0) so t1 and a1 are offscreen below the viewport.
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("c1"),
		entry_id     = strings.clone("a0"),
	}
	v.dirty = true
	_ = view_render_frame(v, 1.05)
	// Second frame at rest after scroll-to-bottom button fade settles: t1 and a1 build as placeholders.
	v.dirty = true
	_ = view_render_frame(v, 1.2)
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "verify_c3_tool"), "t1 should start offscreen below viewport")

	// Collapse a0's thinking block -> t1 and a1 move UP into the viewport on THIS VERY FRAME!
	ui.shell_set_thinking_expanded(&v.shell, "a0", false)
	v.dirty = true
	_ = view_render_frame(v, 1.3)
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "verify_c3_tool"), "C3: tool header must materialize on the same frame when thinking collapses above")
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Bottom reply C3."), "C3: assistant body must appear on the same frame")
	testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))
	// Once button fade settles (100ms), zero idle frames are requested.
	more := view_render_frame(v, 1.45)
	testing.expect(t, !more, "C3: must not request extra frames when settled")
}

@(test)
test_s5c_c6_cross_span_line_breaking :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 900, 700, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Punctuation after bold (`**重点**，`) must never appear at the start of a wrapped line.
	// 2. Opening bracket before bold (`（**重点**）`) must never dangle at the end of a wrapped line.
	// 3. Word with mid-word style switch (`**bold**ly`) must never split mid-word when it fits on next line.
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"c6a","role":"assistant","text":"这是一段用来测试样式切换处断行规则的中文段落**重点**，还有（**括号**）以及英文单词 **bold**ly 测试。"}]}`)
	_ = view_render_frame(v, 1.0)

	ec := v.shell.md_caches["c6a"]
	testing.expect(t, ec != nil)
	if ec == nil do return

	// Sweep many narrow widths to force line breaks right at EVERY style boundary!
	for w := f32(100.0); w <= 360.0; w += 7.0 {
		ui.md_entry_cache_sync(ec, &v.shell.ui, v.store.transcript_entries[0].text, 1, false, w, nil)
		testing.expect_value(t, len(ec.blocks), 1)
		cb := &ec.blocks[0]
		for ln in cb.lines {
			if ln.text_end <= ln.text_start || int(ln.text_end) > len(cb.plain_text) do continue
			line_txt := cb.plain_text[ln.text_start:ln.text_end]
			first_r, _ := utf8.decode_rune_in_string(line_txt)
			last_r, _ := utf8.decode_last_rune_in_string(line_txt)
			testing.expectf(t, first_r != '，' && first_r != '。' && first_r != '）',
				"C6 at w=%.0f: line %q must not start with closing/clause punctuation", w, line_txt)
			testing.expectf(t, last_r != '（',
				"C6 at w=%.0f: line %q must not end with opening bracket", w, line_txt)
			// `boldly` must stay together as one word (never `bold` at end of line followed by `ly` on next)
			testing.expectf(t, !strings.has_suffix(line_txt, "bold"),
				"C6 at w=%.0f: line %q split **bold**ly mid-word", w, line_txt)
			testing.expectf(t, !strings.has_prefix(line_txt, "ly"),
				"C6 at w=%.0f: line %q started with tail of **bold**ly", w, line_txt)
		}
	}
}

@(test)
test_s5c_c7_a11y_name_is_plain_text :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 700, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a1","role":"assistant","text":"Check **bold** and *italic* and [docs](https://example.com/secret) now."}]}`)
	_ = view_render_frame(v, 1.0)

	needed := view_a11y_snapshot(v, nil, 0)
	buf := make([]u8, int(needed), context.temp_allocator)
	_ = view_a11y_snapshot(v, raw_data(buf), needed)
	parsed, perr := json.parse_string(string(buf))
	testing.expect_value(t, perr, json.Error.None)
	if perr != .None do return
	defer json.destroy_value(parsed)

	nodes := parsed.(json.Object)["nodes"].(json.Array)
	found_plain := false
	for nv in nodes {
		no := nv.(json.Object)
		name_s := no["name"].(json.String)
		testing.expectf(t, !strings.contains(name_s, "**bold**"), "C7: a11y name leaked raw markdown **: %q", name_s)
		testing.expectf(t, !strings.contains(name_s, "https://example.com/secret"), "C7: a11y name leaked raw link URL: %q", name_s)
		if name_s == "Check bold and italic and docs now." {
			found_plain = true
		}
	}
	testing.expect(t, found_plain, "C7: assistant paragraph a11y name must be rendered plain text")
}

@(test)
test_s5c_c4_hostile_linear_scaling :: proc(t: ^testing.T) {
	// C4: Check 4x length scaling stays roughly linear (ratio < 10, vs 15-28x for quadratic)
	// across &, [, <, ![, *a ... b*, ~~a ... b~~.
	// Warm up each length once and take the minimum across multiple runs so OS scheduling
	// jitter on CI cannot cause spurious single-sample spikes.
	patterns := []string{"&", "[", "<", "![", "*a ", "~~a "}
	tails    := []string{"",  "",  "",  "",   "b*",  "b~~"}
	REPS :: 5
	measure_min_us :: proc(input: string) -> f64 {
		// Warm up once before timing.
		warm := ui.md_parse(input)
		ui.md_doc_destroy(&warm)

		best: f64 = 1e18
		for _ in 0 ..< REPS {
			t0 := time.tick_now()
			d := ui.md_parse(input)
			dt := max(time.duration_microseconds(time.tick_since(t0)), 1.0)
			ui.md_doc_destroy(&d)
			if dt < best do best = dt
		}
		return best
	}

	for pi in 0 ..< len(patterns) {
		build_input :: proc(pat, tail: string, total_bytes: int) -> string {
			b: strings.Builder
			strings.builder_init(&b, 0, total_bytes + 64, context.temp_allocator)
			if len(tail) > 0 {
				reps := total_bytes / (len(pat) + len(tail))
				for _ in 0 ..< reps do strings.write_string(&b, pat)
				for _ in 0 ..< reps do strings.write_string(&b, tail)
			} else {
				reps := total_bytes / len(pat)
				for _ in 0 ..< reps do strings.write_string(&b, pat)
			}
			return strings.to_string(b)
		}

		small := build_input(patterns[pi], tails[pi], 12_000)
		large := build_input(patterns[pi], tails[pi], 48_000)

		dt_small := measure_min_us(small)
		dt_large := measure_min_us(large)

		ratio := dt_large / dt_small
		testing.expectf(t, ratio < 10.0, "C4 pattern %q: 4x input scaled by %.2fx (min small=%.1fus, min large=%.1fus)", patterns[pi], ratio, dt_small, dt_large)
	}
}

@(test)
test_s5c_c5_upstream_markdown_cases :: proc(t: ^testing.T) {
	parsed, perr := json.parse_string(MD_CASES_JSON)
	testing.expect_value(t, perr, json.Error.None)
	if perr != .None do return
	defer json.destroy_value(parsed)

	root := parsed.(json.Object)
	cases_arr := root["cases"].(json.Array)
	streams_arr := root["streams"].(json.Array)

	case_mismatches := 0
	for cv, ci in cases_arr {
		co := cv.(json.Object)
		src := co["source"].(json.String)
		exp := strings.trim_space(co["final"].(json.String))
		doc := ui.md_parse(src)
		got := strings.trim_space(s5c_dump_doc(&doc))
		ui.md_doc_destroy(&doc)
		if got != exp {
			case_mismatches += 1
			if case_mismatches <= 10 {
				fmt.eprintf("[CASE %d] src=%q\n  EXP: %q\n  GOT: %q\n", ci, src, exp, got)
			}
		}
	}

	stream_mismatches := 0
	for sv, si in streams_arr {
		so := sv.(json.Object)
		src := so["source"].(json.String)
		writing_arr := so["writing"].(json.Array)

		Got_Step :: struct { count: int, dump: string }
		got_steps := make([dynamic]Got_Step, 0, len(writing_arr), context.temp_allocator)
		rune_count := 0
		prev_shown := ""
		i := 0
		for i < len(src) {
			_, rlen := utf8.decode_rune_in_string(src[i:])
			i += max(rlen, 1)
			rune_count += 1
			prefix := src[:i]
			rep := ui.md_repair_open_end(prefix, context.temp_allocator)
			doc := ui.md_parse(rep.text)
			shown := strings.trim_space(s5c_dump_doc(&doc))
			ui.md_doc_destroy(&doc)
			if shown != prev_shown {
				append(&got_steps, Got_Step{count = rune_count, dump = shown})
				prev_shown = shown
			}
		}

		ok_stream := len(got_steps) == len(writing_arr)
		if ok_stream {
			for wv, wi in writing_arr {
				wa := wv.(json.Array)
				exp_cnt := 0
				if iv, ok_i := wa[0].(json.Integer); ok_i {
					exp_cnt = int(iv)
				} else if fv, ok_f := wa[0].(json.Float); ok_f {
					exp_cnt = int(fv)
				}
				exp_dump := strings.trim_space(wa[1].(json.String))
				if got_steps[wi].count != exp_cnt || got_steps[wi].dump != exp_dump {
					ok_stream = false
					break
				}
			}
		}
		if !ok_stream {
			stream_mismatches += 1
			if stream_mismatches <= 10 {
				fmt.eprintf("[STREAM %d] src=%q (exp=%d steps, got=%d steps)\n", si, src, len(writing_arr), len(got_steps))
			}
		}
	}

	testing.expect_value(t, case_mismatches, 0)
	testing.expect_value(t, stream_mismatches, 0)
}

@(private)
s5c_dump_cache_blocks :: proc(ec: ^ui.Md_Entry_Cache, allocator := context.temp_allocator) -> string {
	ast_blocks := make([dynamic]ui.Md_Block, 0, len(ec.blocks), context.temp_allocator)
	for &cb in ec.blocks {
		append(&ast_blocks, cb.ast)
	}
	lines := make([dynamic]string, 0, len(ec.blocks) * 2, context.temp_allocator)
	s5c_dump_blocks(ast_blocks[:], "", &lines)
	return strings.join(lines[:], "\n", allocator)
}

@(test)
test_s5c_c2_incremental_cache_equals_fresh_parse :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 700, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)
	_ = view_render_frame(v, 1.0)

	parsed, perr := json.parse_string(MD_CASES_JSON)
	testing.expect_value(t, perr, json.Error.None)
	if perr != .None do return
	defer json.destroy_value(parsed)

	root := parsed.(json.Object)
	streams_arr := root["streams"].(json.Array)
	cases_arr := root["cases"].(json.Array)

	check_stream_equivalence :: proc(t: ^testing.T, ctx: ^ui.UI_Context, src: string, avail_w: f32, random_chunks: bool, seed: u64) {
		inc: ui.Md_Entry_Cache
		defer ui.md_entry_cache_destroy(&inc)

		ver: u64 = 1
		pos := 0
		rng := seed
		for pos < len(src) {
			step_runes := 1
			if random_chunks {
				rng = rng * 6364136223846793005 + 1442695040888963407
				step_runes = 1 + int((rng >> 33) % 13)
			}
			for _ in 0 ..< step_runes {
				if pos >= len(src) do break
				_, rlen := utf8.decode_rune_in_string(src[pos:])
				pos += max(rlen, 1)
			}
			prefix := src[:pos]
			ui.md_entry_cache_sync(&inc, ctx, prefix, ver, true, avail_w, nil)

			fresh: ui.Md_Entry_Cache
			ui.md_entry_cache_sync(&fresh, ctx, prefix, ver, true, avail_w, nil)

			inc_dump := s5c_dump_cache_blocks(&inc, context.temp_allocator)
			fresh_dump := s5c_dump_cache_blocks(&fresh, context.temp_allocator)
			h_diff := abs(inc.total_height - fresh.total_height)
			ui.md_entry_cache_destroy(&fresh)

			testing.expectf(t, inc_dump == fresh_dump, "C2 streaming AST mismatch at pos=%d of %q\nINC:\n%s\nFRESH:\n%s", pos, src, inc_dump, fresh_dump)
			testing.expectf(t, h_diff < 0.01, "C2 streaming height mismatch at pos=%d of %q: inc=%.2f fresh=%.2f", pos, src, inc.total_height, fresh.total_height)
			if inc_dump != fresh_dump || h_diff >= 0.01 do return
			ver += 1
		}

		// Final settled step (streaming = false) must ALSO equal a fresh parse+layout.
		ui.md_entry_cache_sync(&inc, ctx, src, ver, false, avail_w, nil)
		fresh: ui.Md_Entry_Cache
		defer ui.md_entry_cache_destroy(&fresh)
		ui.md_entry_cache_sync(&fresh, ctx, src, ver, false, avail_w, nil)
		inc_dump := s5c_dump_cache_blocks(&inc, context.temp_allocator)
		fresh_dump := s5c_dump_cache_blocks(&fresh, context.temp_allocator)
		testing.expectf(t, inc_dump == fresh_dump, "C2 final AST mismatch for %q\nINC:\n%s\nFRESH:\n%s", src, inc_dump, fresh_dump)
		testing.expectf(t, abs(inc.total_height - fresh.total_height) < 0.01, "C2 final height mismatch for %q: inc=%.2f fresh=%.2f", src, inc.total_height, fresh.total_height)
	}

	// 1. Explicit C2 regressions (loose lists with indented paragraphs/code, numbered lists, indented code across blank lines, tables)
	regressions := []string{
		"1. **第一步**\n\n   说明文字\n\n   ```odin\n   x := 1\n   ```\n\n2. 第二步\n",
		"1. a\n\n1. b\n\n1. c",
		"    line 1\n\n    line 2\n\n    line 3",
		"- a\n\n  continuation para\n\n  - nested\n\n- b",
		"> quote 1\n\n> quote 2\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |",
	}
	for src, ri in regressions {
		check_stream_equivalence(t, &v.shell.ui, src, 540.0, false, u64(ri + 1))
		check_stream_equivalence(t, &v.shell.ui, src, 540.0, true, u64(ri + 101))
	}

	// 2. All 78 upstream streams: 1-rune step AND seeded random chunk step
	for sv, si in streams_arr {
		src := sv.(json.Object)["source"].(json.String)
		check_stream_equivalence(t, &v.shell.ui, src, 520.0, false, u64(si + 1000))
		check_stream_equivalence(t, &v.shell.ui, src, 520.0, true, u64(si + 2000))
	}

	// 3. All 449 upstream cases with seeded random chunk step (and 1-rune step on multi-block cases)
	for cv, ci in cases_arr {
		src := cv.(json.Object)["source"].(json.String)
		check_stream_equivalence(t, &v.shell.ui, src, 500.0, true, u64(ci + 3000))
		if strings.contains(src, "\n\n") && len(src) <= 160 {
			check_stream_equivalence(t, &v.shell.ui, src, 500.0, false, u64(ci + 4000))
		}
	}

	// 4. Verify settled prefix blocks are genuinely reused (not reparsing the entire document on every append)
	prefix_ec: ui.Md_Entry_Cache
	defer ui.md_entry_cache_destroy(&prefix_ec)
	stats: ui.Md_Stats
	base_doc := "# Title\n\nPara 1 settled.\n\nPara 2 settled.\n\nPara 3 settled.\n\nTail "
	ui.md_entry_cache_sync(&prefix_ec, &v.shell.ui, base_doc, 1, true, 540.0, &stats)
	testing.expect(t, len(prefix_ec.blocks) == 5)
	stats = {}
	appended := strings.concatenate({base_doc, "more streaming words"}, context.temp_allocator)
	ui.md_entry_cache_sync(&prefix_ec, &v.shell.ui, appended, 2, true, 540.0, &stats)
	testing.expect_value(t, stats.parse_blocks, u64(1))
	testing.expect_value(t, stats.wrap_blocks, u64(1))
}

@(private)
s5c_pointer :: proc(v: ^View, ev: Pointer_Event) -> bool {
	e := ev
	return pi_odin_view_pointer(v, &e)
}

@(private)
s5c_make_long_transcript_snap :: proc(session_id: string, count: int, run := "idle", extra_entry := "", queue_json := "[]") -> string {
	b: strings.Builder
	strings.builder_init(&b, 0, count * 160 + 256, context.temp_allocator)
	strings.write_string(&b, `{"session":"`)
	strings.write_string(&b, session_id)
	strings.write_string(&b, `","conversation":"conv_`)
	strings.write_string(&b, session_id)
	strings.write_string(&b, `","run":"`)
	strings.write_string(&b, run)
	strings.write_string(&b, `","entries":[`)
	for i in 0 ..< count {
		if i > 0 do strings.write_byte(&b, ',')
		role := i % 2 == 0 ? "user" : "assistant"
		strings.write_string(&b, `{"id":"e_`)
		fmt.sbprintf(&b, "%d", i)
		strings.write_string(&b, `","role":"`)
		strings.write_string(&b, role)
		strings.write_string(&b, `","text":"Message `)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, ` body with enough words to create multiple lines and scroll range in the transcript pane."}`)
	}
	if len(extra_entry) > 0 {
		if count > 0 do strings.write_byte(&b, ',')
		strings.write_string(&b, extra_entry)
	}
	strings.write_string(&b, `],"queue":`)
	strings.write_string(&b, queue_json)
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

@(test)
test_s5c_c8_follow_bottom_and_reader_anchor :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 520, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Opening a session starts at the bottom in Follow_Bottom mode (same frame).
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 24))
	_ = view_render_frame(v, 1.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	max_sy := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy > 200.0, "test transcript should be taller than viewport")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - max_sy) < 0.5, "C8: must open at bottom on same frame (y=%.2f max=%.2f)", sb.scroll.y, max_sy)

	// 2. While Follow_Bottom: appending text, adding entry, adding queued item, inline request, and window resize
	//    all stay pinned to exact new bottom on the VERY SAME frame.
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 25, "busy"))
	_ = view_render_frame(v, 1.1)
	max_sy_2 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy_2 > max_sy + 10.0)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - max_sy_2) < 0.5, "C8: new entry must pin to bottom same frame (y=%.2f max=%.2f)", sb.scroll.y, max_sy_2)

	// Adding a queued message keeps pinned to bottom same frame.
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 25, "busy", "", `[{"item":9,"mode":"follow-up","text":"Queued follow-up message","mine":true}]`))
	_ = view_render_frame(v, 1.2)
	max_sy_3 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy_3 > max_sy_2 + 10.0)
	testing.expectf(t, abs(sb.scroll.y - max_sy_3) < 0.5, "C8: queued message must pin to bottom same frame")

	// Adding an inline request card keeps pinned to bottom same frame.
	s4b_send_inbox_snap(v, `{"unreadCount":1,"waiting":[{"id":"req_c8","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Approve migration?","question":"Approve migration?","why":"Approve migration?","asker":"Alpha agent","choices":["Yes","No"],"canAnswer":true,"anchor":{"session":"ses_1","conversation":"conv_ses_1","entryId":"e_24"},"createdAt":1766563200000}],"history":[]}`)
	_ = view_render_frame(v, 1.3)
	max_sy_4 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy_4 > max_sy_3 + 20.0)
	testing.expectf(t, abs(sb.scroll.y - max_sy_4) < 0.5, "C8: inline request card must pin to bottom same frame")

	// Window resize shorter keeps pinned to bottom same frame.
	view_resize(v, 1000, 420, 1.0)
	_ = view_render_frame(v, 1.4)
	max_sy_5 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect(t, max_sy_5 > max_sy_4 + 50.0)
	testing.expectf(t, abs(sb.scroll.y - max_sy_5) < 0.5, "C8: resize must pin to bottom same frame")
	view_resize(v, 1000, 520, 1.0)
	_ = view_render_frame(v, 1.45)

	// 3. Downward wheel while Follow_Bottom stays Follow_Bottom even when content grows in the same turn.
	cx := (sb.rect.x0 + sb.rect.x1) * 0.5
	cy := (sb.rect.y0 + sb.rect.y1) * 0.5
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = cx, y = cy, dy = -2.0, timestamp_sec = 1.5})
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 27, "busy"))
	_ = view_render_frame(v, 1.55)
	max_sy_6 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - max_sy_6) < 0.5, "C8: downward wheel short of growing bottom must stay Follow_Bottom")

	// 4. Tiny upward wheel (1 px) immediately leaves bottom -> Reader_Place.
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = cx, y = cy, dy = 0.04, timestamp_sec = 1.6})
	_ = view_render_frame(v, 1.65)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)

	// 5. Scrolling further up, then returning within 4 dp of bottom resumes Follow_Bottom.
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = cx, y = cy, dy = 6.0, timestamp_sec = 1.7})
	for step in 1 ..= 20 do _ = view_render_frame(v, 1.7 + f64(step) * 0.03)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expect(t, sb.scroll.y < max_sy_6 - 50.0)

	// Wheel down all the way to within 4 dp of bottom -> resumes Follow_Bottom!
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = cx, y = cy, dy = -20.0, timestamp_sec = 2.4})
	for step in 1 ..= 25 do _ = view_render_frame(v, 2.4 + f64(step) * 0.03)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)

	// 6. Dragging scrollbar UP leaves bottom; holding scrollbar does NOT overwrite position when new entry arrives;
	//    releasing at bottom resumes Follow_Bottom.
	{
		tx := sb.rect.x1 - 5.0
		ty := sb.rect.y1 - 12.0
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = tx, y = ty, timestamp_sec = 3.2})
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 1, x = tx, y = ty - 40.0, timestamp_sec = 3.25})
		_ = view_render_frame(v, 3.26)
		testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
		held_y := sb.scroll.y
		// New entry arrives while mouse is still holding scrollbar -> scroll.y is not rewritten!
		s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 28, "idle"))
		_ = view_render_frame(v, 3.30)
		testing.expectf(t, abs(sb.scroll.y - held_y) < 1.0, "C8: holding scrollbar must not overwrite position (held=%.1f now=%.1f)", held_y, sb.scroll.y)
		// Drag back to bottom and release -> resumes Follow_Bottom.
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, button = 1, x = tx, y = sb.rect.y1 - 4.0, timestamp_sec = 3.35})
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = tx, y = sb.rect.y1 - 4.0, timestamp_sec = 3.40})
		_ = view_render_frame(v, 3.45)
		testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	}

	// 7. Reader anchor stability: first visible row stays fixed when content ABOVE grows/shrinks AND on resize!
	big_think := "Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6\nLine 7\nLine 8\nLine 9\nLine 10\nLine 11\nLine 12"
	b: strings.Builder
	strings.builder_init(&b, 0, 4096, context.temp_allocator)
	strings.write_string(&b, `{"session":"ses_1","conversation":"conv_ses_1","run":"idle","entries":[`)
	strings.write_string(&b, `{"id":"top_think","role":"assistant","thinking":"`)
	strings.write_string(&b, s5b_json_escape(big_think))
	strings.write_string(&b, `","text":"Top entry with collapsible thinking block."}`)
	for i in 1 ..< 22 {
		strings.write_string(&b, `,{"id":"row_`)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, `","role":"assistant","text":"Row `)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, ` with enough prose to wrap differently when the window width changes across resize events."}`)
	}
	strings.write_string(&b, `],"queue":[]}`)
	s5b_send_transcript_snap(v, strings.to_string(b))
	ui.shell_set_thinking_expanded(&v.shell, "top_think", false)
	_ = view_render_frame(v, 4.0)

	// Jump to row_10 (Reader_Place)
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("conv_ses_1"),
		entry_id     = strings.clone("row_10"),
	}
	v.dirty = true
	_ = view_render_frame(v, 4.05)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expect(t, len(v.shell.transcript_anchors) > 0)
	anchor_id := strings.clone(v.shell.transcript_anchors[0].anchor, context.temp_allocator)
	anchor_off_before := v.shell.transcript_anchors[0].top_dp

	// Expand thinking block ABOVE -> anchor row stays at the exact same screen Y!
	ui.shell_set_thinking_expanded(&v.shell, "top_think", true)
	v.dirty = true
	_ = view_render_frame(v, 4.10)
	testing.expect(t, len(v.shell.transcript_anchors) > 0)
	testing.expect_value(t, v.shell.transcript_anchors[0].anchor, anchor_id)
	testing.expectf(t, abs(v.shell.transcript_anchors[0].top_dp - anchor_off_before) < 1.5,
		"C8: expanding above must keep anchor %q fixed (before=%.1f after=%.1f)", anchor_id, anchor_off_before, v.shell.transcript_anchors[0].top_dp)

	// Resize window narrower -> upper rows wrap taller, anchor row STILL stays at the same screen Y!
	view_resize(v, 680, 520, 1.0)
	_ = view_render_frame(v, 4.15)
	testing.expect(t, len(v.shell.transcript_anchors) > 0)
	testing.expect_value(t, v.shell.transcript_anchors[0].anchor, anchor_id)
	testing.expectf(t, abs(v.shell.transcript_anchors[0].top_dp - anchor_off_before) < 1.5,
		"C8: resize must keep anchor %q fixed (before=%.1f after=%.1f)", anchor_id, anchor_off_before, v.shell.transcript_anchors[0].top_dp)
	view_resize(v, 1000, 520, 1.0)
	_ = view_render_frame(v, 4.20)

	// 8. Reconnect / resubscribe on the SAME session preserves Reader_Place and position!
	pos_before_reconnect := sb.scroll.y
	s5b_send_transcript_snap(v, strings.to_string(b))
	_ = view_render_frame(v, 4.25)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expectf(t, abs(sb.scroll.y - pos_before_reconnect) < 2.0, "C8: reconnect/resubscribe must preserve position")

	// 8b. If the anchored entry disappears, stay near the prior position in Reader_Place (no crash, no jump to bottom).
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 22))
	_ = view_render_frame(v, 4.27)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)
	testing.expectf(t, abs(sb.scroll.y - pos_before_reconnect) < 2.0, "C8: disappearing anchor must keep nearest position")

	// 9. Switching to a DIFFERENT session starts at bottom (Follow_Bottom)!
	send_page_msg :: proc(v: ^View, s: string) {
		pi_odin_view_page_message(v, Str{ptr = raw_data(s), len = len(s)})
	}
	send_page_msg(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	proto.store_set_active_session(&v.store, "ses_2")
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_2", 20))
	_ = view_render_frame(v, 4.30)
	max_sy_s2 := max(0.0, sb.view_bounds.y - ui.rect_h(sb.rect))
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - max_sy_s2) < 0.5, "C8: switching session must start at bottom")

	// 10. pending_jump to bottom-most entry lands in Follow_Bottom.
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_2"),
		conversation = strings.clone("conv_ses_2"),
		entry_id     = strings.clone("e_19"),
	}
	v.dirty = true
	_ = view_render_frame(v, 4.35)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
}

@(test)
test_s5c_c9_scroll_to_bottom_button_and_glide :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 460, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build a tall transcript (> 3 viewports tall) with links on every assistant row so we can verify
	// clicking the Scroll-to-Bottom button never triggers a link underneath!
	b: strings.Builder
	strings.builder_init(&b, 0, 8192, context.temp_allocator)
	strings.write_string(&b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for i in 0 ..< 30 {
		if i > 0 do strings.write_byte(&b, ',')
		strings.write_string(&b, `{"id":"g_`)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, `","role":"assistant","text":"Paragraph `)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, ` with [clickable link spanning across the full middle of the transcript viewport to test overlap](https://example.com/row/`)
		fmt.sbprintf(&b, "%02d", i)
		strings.write_string(&b, `) and extra prose."}`)
	}
	strings.write_string(&b, `],"queue":[]}`)
	s5b_send_transcript_snap(v, strings.to_string(b))
	_ = view_render_frame(v, 1.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb == nil do return
	vh := ui.rect_h(sb.rect)
	max_sy := max(0.0, sb.view_bounds.y - vh)
	testing.expect(t, max_sy > vh * 2.0, "need > 2 viewports of scroll range for jump-to-1-viewport test")
	testing.expect(t, v.shell.transcript_stb_alpha < 0.01, "C9: button hidden when at bottom")

	// Jump to top (g_00) so we are > 1 viewport away from bottom.
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("c1"),
		entry_id     = strings.clone("g_00"),
	}
	v.dirty = true
	_ = view_render_frame(v, 1.05)
	// Advance past 100ms button fade-in.
	_ = view_render_frame(v, 1.20)
	testing.expect(t, v.shell.transcript_stb_alpha >= 0.99, "C9: button visible after scrolling away from bottom")
	// Once faded in, zero idle frames!
	idle_after_in := view_render_frame(v, 1.25)
	testing.expect(t, !idle_after_in, "C9: zero idle frames after Scroll-to-Bottom button fades in")

	// Check geometry (28dp circular, centered horizontally, 8dp above floating 24dp Dock / 40dp above transcript bottom per S6-B B9) & a11y name.
	stb := v.shell.transcript_stb_btn
	testing.expect(t, stb != nil)
	if stb == nil do return
	testing.expectf(t, abs(ui.rect_w(stb.rect) - 28.0) < 0.5 && abs(ui.rect_h(stb.rect) - 28.0) < 0.5,
		"C9: button must be 28x28 dp (got %.1fx%.1f)", ui.rect_w(stb.rect), ui.rect_h(stb.rect))
	testing.expectf(t, abs((sb.rect.y1 - stb.rect.y1) - 40.0) < 1.0,
		"C9/S6-B B9: button must sit 8dp above 24dp floating Dock (40dp above transcript bottom; gap=%.1f)", sb.rect.y1 - stb.rect.y1)
	if dock_outer := v.shell.transcript_dock_outer; dock_outer != nil {
		testing.expectf(t, abs((dock_outer.rect.y0 - stb.rect.y1) - 8.0) < 1.0,
			"C9/S6-B B9: button must sit exactly 8dp above Dock top (gap=%.1f)", dock_outer.rect.y0 - stb.rect.y1)
	}
	expected_label := ui.i18n_tr(&v.shell.i18n, .Transcript_Scroll_To_Bottom)
	testing.expect_value(t, stb.aria.label, expected_label)

	// Click the Scroll-to-Bottom button -> must NOT open any link underneath, and must jump to 1 viewport away first!
	bx := (stb.rect.x0 + stb.rect.x1) * 0.5
	by := (stb.rect.y0 + stb.rect.y1) * 0.5
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = bx, y = by, timestamp_sec = 2.0})
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = bx, y = by, timestamp_sec = 2.02})
	testing.expect_value(t, len(hs.open_externals), 0)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Glide_To_Bottom)
	// First glide frame jumped to ~1 viewport away from bottom (`max_sy - vh`)
	testing.expectf(t, sb.scroll.y >= max_sy - vh - 2.0 && sb.scroll.y < max_sy - 10.0,
		"C9: glide from >1 viewport away must start 1 viewport from bottom (y=%.1f max-vh=%.1f max=%.1f)", sb.scroll.y, max_sy - vh, max_sy)

	// Mid-glide, append 2 more entries so bottom grows: glide must chase the NEW bottom!
	s5b_send_transcript_snap(v, s5c_make_long_transcript_snap("ses_1", 34, "busy"))
	_ = view_render_frame(v, 2.15)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Glide_To_Bottom)
	new_max := max(0.0, sb.view_bounds.y - vh)
	testing.expect(t, new_max > max_sy + 20.0)
	// Complete the 300ms glide + 100ms button fade-out.
	_ = view_render_frame(v, 2.35)
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - new_max) < 0.5, "C9: glide must reach new grown bottom (y=%.1f new_max=%.1f)", sb.scroll.y, new_max)
	_ = view_render_frame(v, 2.50)
	testing.expect(t, v.shell.transcript_stb_alpha < 0.01, "C9: button fades out at bottom")
	idle_after_out := view_render_frame(v, 2.55)
	testing.expect(t, !idle_after_out, "C9: zero idle frames after arrival and button fade-out")

	// Interruption by mouse press inside transcript stops glide at current position.
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("conv_ses_1"),
		entry_id     = strings.clone("e_0"),
	}
	v.dirty = true
	_ = view_render_frame(v, 3.0)
	_ = view_render_frame(v, 3.15)
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = bx, y = by, timestamp_sec = 3.20})
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = bx, y = by, timestamp_sec = 3.22})
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Glide_To_Bottom)
	_ = view_render_frame(v, 3.30)
	// Mouse press in middle of transcript interrupts glide!
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = sb.rect.x0 + 80.0, y = sb.rect.y0 + 80.0, timestamp_sec = 3.32})
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = sb.rect.x0 + 80.0, y = sb.rect.y0 + 80.0, timestamp_sec = 3.34})
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Reader_Place)

	// With animations_disabled = true, clicking Scroll-to-Bottom jumps directly to bottom in one frame!
	v.shell.ui.animations_disabled = true
	_ = view_render_frame(v, 3.50)
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = bx, y = by, timestamp_sec = 3.60})
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = bx, y = by, timestamp_sec = 3.62})
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	testing.expectf(t, abs(sb.scroll.y - max(0.0, sb.view_bounds.y - vh)) < 0.5, "C9: animations_disabled must jump directly to bottom")
	idle_no_anim := view_render_frame(v, 3.65)
	testing.expect(t, !idle_no_anim, "C9: zero idle frames when animations_disabled jump completes")
}

@(test)
test_s5c_c10_tables_layout_limits_hscroll_and_links :: proc(t: ^testing.T) {
	// 1. Parser limits: >64 columns falls back to plain paragraph; >20,000 cells caps rows and keeps overflow as paragraph.
	{
		hb, db, rb: strings.Builder
		strings.builder_init(&hb, 0, 512, context.temp_allocator)
		strings.builder_init(&db, 0, 512, context.temp_allocator)
		strings.builder_init(&rb, 0, 512, context.temp_allocator)
		strings.write_byte(&hb, '|'); strings.write_byte(&db, '|'); strings.write_byte(&rb, '|')
		for c in 0 ..< 65 {
			fmt.sbprintf(&hb, " C%d |", c)
			strings.write_string(&db, " --- |")
			fmt.sbprintf(&rb, " v%d |", c)
		}
		src65 := strings.concatenate({strings.to_string(hb), "\n", strings.to_string(db), "\n", strings.to_string(rb)}, context.temp_allocator)
		d65 := ui.md_parse(src65)
		defer ui.md_doc_destroy(&d65)
		testing.expect_value(t, len(d65.blocks), 1)
		testing.expect_value(t, d65.blocks[0].kind, ui.Md_Block_Kind.Paragraph)
	}
	{
		// 50 columns -> max 20,000 / 50 = 400 total rows (1 header + 399 body rows); extra 5 rows fall back to text.
		b: strings.Builder
		strings.builder_init(&b, 0, 64 * 1024, context.temp_allocator)
		strings.write_byte(&b, '|')
		for c in 0 ..< 50 do fmt.sbprintf(&b, "H%d|", c)
		strings.write_string(&b, "\n|")
		for _ in 0 ..< 50 do strings.write_string(&b, "-|")
		for r in 0 ..< 404 {
			strings.write_string(&b, "\n|")
			for c in 0 ..< 50 do fmt.sbprintf(&b, "%d|", r + c)
		}
		d20k := ui.md_parse(strings.to_string(b))
		defer ui.md_doc_destroy(&d20k)
		testing.expect(t, len(d20k.blocks) >= 2, "C10: rows past 20,000 cells must fall through as plain text")
		testing.expect_value(t, d20k.blocks[0].kind, ui.Md_Block_Kind.Table)
		testing.expect_value(t, len(d20k.blocks[0].table_rows), 399)
		testing.expect_value(t, d20k.blocks[1].kind, ui.Md_Block_Kind.Paragraph)
	}

	// 2. Layout: fit-to-body expansion, alignment (left / center / right), wrapping, and CJK width.
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1000, 600, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	fit_md := "| Left | Center | Right | Notes |\n| :--- | :---: | ---: | :--- |\n| a | b | c | This description cell is deliberately long enough to wrap cleanly across multiple lines inside the table column even at wide desktop transcript widths so we can assert line wrapping. |"
	s5b_send_transcript_snap(v, strings.concatenate({`{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"t_fit","role":"assistant","text":"`, s5b_json_escape(fit_md), `"}]}`}, context.temp_allocator))
	_ = view_render_frame(v, 1.0)

	ec_fit := v.shell.md_caches["t_fit"]
	testing.expect(t, ec_fit != nil && len(ec_fit.blocks) == 1 && len(ec_fit.blocks[0].tables) == 1)
	if ec_fit != nil && len(ec_fit.blocks) == 1 && len(ec_fit.blocks[0].tables) == 1 {
		tb := &ec_fit.blocks[0].tables[0]
		testing.expect(t, !tb.has_hscroll, "C10: narrow table must fit without horizontal scroll")
		testing.expectf(t, abs(tb.content_w - (tb.x1 - tb.x0)) < 1.5, "C10: table narrower than body must expand to fill body width (content=%.1f avail=%.1f)", tb.content_w, tb.x1 - tb.x0)
		// Body row cells: row 1 -> indices 4, 5, 6, 7
		testing.expect_value(t, len(tb.cells), 8)
		c_left   := tb.cells[4]
		c_center := tb.cells[5]
		c_right  := tb.cells[6]
		c_notes  := tb.cells[7]
		testing.expect(t, c_notes.line_count >= 2, "C10: long cell must wrap to multiple lines")
		// Check alignment offsets relative to each cell's own inner width (`col_w - 8dp` right padding)!
		r_left   := tb.runs[tb.lines[c_left.line_start].run_start]
		r_center := tb.runs[tb.lines[c_center.line_start].run_start]
		r_right  := tb.runs[tb.lines[c_right.line_start].run_start]
		off_left   := r_left.text_x - c_left.x0
		off_center := r_center.text_x - c_center.x0
		off_right  := r_right.text_x - c_right.x0
		exp_center := ((c_center.x1 - c_center.x0 - 8.0) - (r_center.x1 - r_center.x0)) * 0.5
		exp_right  := (c_right.x1 - c_right.x0 - 8.0) - (r_right.x1 - r_right.x0)
		testing.expectf(t, off_left < 1.0, "C10: left-aligned cell must start at cell x0 (off=%.1f)", off_left)
		testing.expectf(t, abs(off_center - exp_center) < 1.5 && off_center > 5.0, "C10: center-aligned cell must be centered (off=%.1f exp=%.1f)", off_center, exp_center)
		testing.expectf(t, abs(off_right - exp_right) < 1.5 && off_right > 10.0, "C10: right-aligned cell must be right-aligned (off=%.1f exp=%.1f)", off_right, exp_right)
	}

	// 3. Wide table in narrow split pane: horizontal scroll, persistence across streaming/resize,
	//    vertical wheel unaffected, cell culling, offscreen link non-clickable, scrolled-in link clickable!
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.42, 0)
	wide_md := "| ColZeroWideHeader | ColOneWideHeader | ColTwoWideHeader | ColThreeWideHeader | ColFourWideHeader | FarRightLinkCol |\n| :--- | :--- | :--- | :--- | :--- | :--- |\n| [LeftLink](https://example.com/left) | val_one_123456 | val_two_123456 | val_three_1234 | val_four_12345 | [FarLink](https://example.com/far) |\n"
	s5b_send_transcript_snap(v, strings.concatenate({`{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"t_wide","role":"assistant","text":"`, s5b_json_escape(wide_md), `"}]}`}, context.temp_allocator))
	_ = view_render_frame(v, 2.0)

	ec_w := v.shell.md_caches["t_wide"]
	testing.expect(t, ec_w != nil && len(ec_w.blocks) == 1 && len(ec_w.blocks[0].tables) == 1)
	if ec_w == nil || len(ec_w.blocks) == 0 || len(ec_w.blocks[0].tables) == 0 do return
	tbw := &ec_w.blocks[0].tables[0]
	testing.expect(t, tbw.has_hscroll, "C10: wide table in narrow split pane must enable horizontal scroll")
	testing.expect(t, tbw.content_w > (tbw.x1 - tbw.x0) + 100.0)
	// Before scrolling right: LeftLink is drawn, FarLink is culled (not drawn)!
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "LeftLink"), "C10: visible left cell must be drawn")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "FarLink"), "C10: scrolled-out right cell must NOT be drawn")

	// Find the Markdown body box hosting the wide table
	body_box: ^ui.UI_Box
	for _, bx in v.shell.ui.box_cache {
		if bx.custom_draw == ui.md_body_custom_draw && bx.last_frame_touched == v.shell.ui.frame_index && bx.rect.y1 > bx.rect.y0 {
			body_box = bx
			break
		}
	}
	testing.expect(t, body_box != nil)
	if body_box == nil do return
	tbl_cx := body_box.rect.x0 + (tbw.x0 + tbw.x1) * 0.5
	tbl_cy := body_box.rect.y0 + (tbw.y0 + tbw.y0 + tbw.table_h) * 0.5

	// Horizontal wheel over table scrolls table right WITHOUT leaving Follow_Bottom!
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = tbl_cx, y = tbl_cy, dx = -30.0, dy = 0.0, timestamp_sec = 2.1})
	_ = view_render_frame(v, 2.12)
	tbw = &v.shell.md_caches["t_wide"].blocks[0].tables[0]
	sx_after := ui.shell_get_table_scroll_x(&v.shell, "t_wide:0", tbw.content_w)
	testing.expect(t, sx_after > 100.0, "C10: horizontal wheel must scroll wide table right")
	testing.expect_value(t, v.shell.transcript_scroll_mode, ui.Transcript_Scroll_Mode.Follow_Bottom)
	// Now FarLink is scrolled into view and drawn, while LeftLink is scrolled out & culled!
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "FarLink"), "C10: scrolled-in right cell must be drawn")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "LeftLink"), "C10: scrolled-out left cell must NOT be drawn")

	// Streaming append another row -> horizontal scroll position is PRESERVED (does not reset to 0)!
	wide_md_2 := strings.concatenate({wide_md, "| row2_left | row2_one | row2_two | row2_three | row2_four | row2_far |\n"}, context.temp_allocator)
	s5b_send_transcript_snap(v, strings.concatenate({`{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"t_wide","role":"assistant","text":"`, s5b_json_escape(wide_md_2), `"}]}`}, context.temp_allocator))
	_ = view_render_frame(v, 2.20)
	tbw = &v.shell.md_caches["t_wide"].blocks[0].tables[0]
	sx_persisted := ui.shell_get_table_scroll_x(&v.shell, "t_wide:0", tbw.content_w)
	testing.expectf(t, abs(sx_persisted - sx_after) < 1.0, "C10: horizontal scroll must persist across streaming (before=%.1f after=%.1f)", sx_after, sx_persisted)

	// Clicking FarLink at its SHIFTED coordinates opens https://example.com/far!
	far_seg_box: ^ui.UI_Box
	for _, bx in v.shell.ui.box_cache {
		if bx.role == .Button && bx.aria.label == "FarLink" {
			far_seg_box = bx
			break
		}
	}
	testing.expect(t, far_seg_box != nil, "C10: visible FarLink must have an interactive link box")
	if far_seg_box != nil {
		lx := (far_seg_box.rect.x0 + far_seg_box.rect.x1) * 0.5
		ly := (far_seg_box.rect.y0 + far_seg_box.rect.y1) * 0.5
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = lx, y = ly, timestamp_sec = 2.30})
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = lx, y = ly, timestamp_sec = 2.32})
		testing.expect_value(t, len(hs.open_externals), 1)
		if len(hs.open_externals) == 1 {
			testing.expect_value(t, hs.open_externals[0], "https://example.com/far")
		}
	}
	// LeftLink is scrolled out -> must have NO active clickable box (cannot be clicked)!
	left_seg_found := false
	for _, bx in v.shell.ui.box_cache {
		if bx.role == .Button && bx.aria.label == "LeftLink" && !(.Hidden in bx.flags) && !ui.rect_is_empty(bx.rect) && bx.last_frame_touched == v.shell.ui.frame_index {
			left_seg_found = true
			break
		}
	}
	testing.expect(t, !left_seg_found, "C10: scrolled-out LeftLink must not be clickable")

	// Dragging the thin horizontal scrollbar back left changes md_table_scroll_x back toward 0.
	tbw = &v.shell.md_caches["t_wide"].blocks[0].tables[0]
	track_y := body_box.rect.y0 + tbw.y0 + tbw.table_h + 4.0
	track_x_left := body_box.rect.x0 + tbw.x0 + 8.0
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = track_x_left, y = track_y, timestamp_sec = 2.40})
	_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = track_x_left, y = track_y, timestamp_sec = 2.42})
	_ = view_render_frame(v, 2.45)
	tbw = &v.shell.md_caches["t_wide"].blocks[0].tables[0]
	sx_dragged := ui.shell_get_table_scroll_x(&v.shell, "t_wide:0", tbw.content_w)
	testing.expect(t, sx_dragged < sx_persisted - 50.0, "C10: dragging thin scrollbar must scroll table horizontally")

	// Vertical wheel over a wide table still scrolls the transcript vertically (and leaves Follow_Bottom).
	tall_prefix := s5c_make_long_transcript_snap("ses_1", 20, "idle", strings.concatenate({`{"id":"t_wide","role":"assistant","text":"`, s5b_json_escape(wide_md_2), `"}`}, context.temp_allocator))
	s5b_send_transcript_snap(v, tall_prefix)
	_ = view_render_frame(v, 3.0)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil && sb.scroll.y > 50.0)
	if sb != nil {
		y_before := sb.scroll.y
		tx := (sb.rect.x0 + sb.rect.x1) * 0.5
		ty := sb.rect.y1 - 40.0
		_ = s5c_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = tx, y = ty, dx = 0.0, dy = 8.0, timestamp_sec = 3.1})
		for step in 1 ..= 15 do _ = view_render_frame(v, 3.1 + f64(step) * 0.03)
		testing.expect(t, sb.scroll.y < y_before - 20.0, "C10: vertical wheel over table must scroll transcript")
	}
}
