package pi_odin

import "base:runtime"
import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:math/rand"
import "core:strings"
import "core:testing"
import "core:time"
import "core:unicode/utf8"
import a11y "a11y"
import gpu "gpu"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// S5-B Markdown Tests: B1 Parser & B2 Streaming Open-End Repair
// ============================================================================

@(private)
s5b_collect_block_text :: proc(b: ^ui.Md_Block, out: ^strings.Builder) {
	switch b.kind {
	case .Paragraph, .Heading:
		for sp in b.inlines {
			if sp.is_break {
				strings.write_byte(out, '\n')
			} else {
				strings.write_string(out, sp.text)
			}
		}
	case .Code_Block:
		strings.write_string(out, b.code)
	case .Block_Quote:
		for &ch in b.children {
			s5b_collect_block_text(&ch, out)
		}
	case .List:
		for &it in b.items {
			for &ch in it.children {
				s5b_collect_block_text(&ch, out)
			}
		}
	case .Thematic_Break:
	case .Table:
		for &c in b.table_head.cells {
			for sp in c.inlines do strings.write_string(out, sp.text)
		}
		for &r in b.table_rows {
			for &c in r.cells {
				for sp in c.inlines do strings.write_string(out, sp.text)
			}
		}
	}
}

@(private)
s5b_doc_plain_text :: proc(doc: ^ui.Md_Doc, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	for &blk in doc.blocks {
		s5b_collect_block_text(&blk, &b)
	}
	return strings.to_string(b)
}

@(test)
test_s5b_b1_blocks_headings_lists_quotes_hr_code :: proc(t: ^testing.T) {
	src := `# Title 1
## Title 2 ##
### Title 3

Setext One
===

Setext Two
---

First paragraph
with soft break.

---

- item one
  - nested bullet
- [ ] todo unchecked
- [x] todo checked

3. third ordered
4. fourth ordered

> Outer quote
> > Nested quote
> > - quote list

` + "```odin extra info\nfoo := 1\nbar := 2\n```\n\n~~~\ntilde code\n~~~\n\n    indented_line()\n    second_line()\n"

	doc := ui.md_parse(src)
	defer ui.md_doc_destroy(&doc)

	testing.expect_value(t, len(doc.blocks), 13)
	if len(doc.blocks) < 13 do return

	// ATX Headings 1..3
	testing.expect_value(t, doc.blocks[0].kind, ui.Md_Block_Kind.Heading)
	testing.expect_value(t, doc.blocks[0].heading_level, u8(1))
	testing.expect_value(t, doc.blocks[0].inlines[0].text, "Title 1")

	testing.expect_value(t, doc.blocks[1].kind, ui.Md_Block_Kind.Heading)
	testing.expect_value(t, doc.blocks[1].heading_level, u8(2))
	testing.expect_value(t, doc.blocks[1].inlines[0].text, "Title 2")

	testing.expect_value(t, doc.blocks[2].kind, ui.Md_Block_Kind.Heading)
	testing.expect_value(t, doc.blocks[2].heading_level, u8(3))

	// Setext headings
	testing.expect_value(t, doc.blocks[3].kind, ui.Md_Block_Kind.Heading)
	testing.expect_value(t, doc.blocks[3].heading_level, u8(1))
	testing.expect_value(t, doc.blocks[3].inlines[0].text, "Setext One")

	testing.expect_value(t, doc.blocks[4].kind, ui.Md_Block_Kind.Heading)
	testing.expect_value(t, doc.blocks[4].heading_level, u8(2))
	testing.expect_value(t, doc.blocks[4].inlines[0].text, "Setext Two")

	// Paragraph with single-newline break (`breaks: true`)
	testing.expect_value(t, doc.blocks[5].kind, ui.Md_Block_Kind.Paragraph)
	testing.expect_value(t, len(doc.blocks[5].inlines), 3)
	testing.expect_value(t, doc.blocks[5].inlines[0].text, "First paragraph")
	testing.expect(t, doc.blocks[5].inlines[1].is_break, "single newline must produce line break")
	testing.expect_value(t, doc.blocks[5].inlines[2].text, "with soft break.")

	// Thematic break
	testing.expect_value(t, doc.blocks[6].kind, ui.Md_Block_Kind.Thematic_Break)

	// Unordered + nested + task list
	ul := &doc.blocks[7]
	testing.expect_value(t, ul.kind, ui.Md_Block_Kind.List)
	testing.expect(t, !ul.ordered, "unordered list")
	testing.expect_value(t, len(ul.items), 3)
	testing.expect_value(t, len(ul.items[0].children), 2)
	testing.expect_value(t, ul.items[0].children[1].kind, ui.Md_Block_Kind.List)
	testing.expect(t, ul.items[1].is_task && !ul.items[1].checked, "unchecked task item")
	testing.expect(t, ul.items[2].is_task && ul.items[2].checked, "checked task item")

	// Ordered list preserving start number 3
	ol := &doc.blocks[8]
	testing.expect_value(t, ol.kind, ui.Md_Block_Kind.List)
	testing.expect(t, ol.ordered, "ordered list")
	testing.expect_value(t, ol.list_start, 3)
	testing.expect_value(t, len(ol.items), 2)

	// Nested blockquote with nested list
	bq := &doc.blocks[9]
	testing.expect_value(t, bq.kind, ui.Md_Block_Kind.Block_Quote)
	testing.expect(t, len(bq.children) >= 2, "blockquote should have paragraph + nested blockquote")
	testing.expect_value(t, bq.children[1].kind, ui.Md_Block_Kind.Block_Quote)

	// Fenced backtick code block with first word language
	cb1 := &doc.blocks[10]
	testing.expect_value(t, cb1.kind, ui.Md_Block_Kind.Code_Block)
	testing.expect_value(t, cb1.language, "odin")
	testing.expect_value(t, cb1.code, "foo := 1\nbar := 2")
	testing.expect(t, cb1.fence_closed, "fence should be closed")

	// Tilde code block
	cb2 := &doc.blocks[11]
	testing.expect_value(t, cb2.kind, ui.Md_Block_Kind.Code_Block)
	testing.expect_value(t, cb2.language, "")
	testing.expect_value(t, cb2.code, "tilde code")

	// Indented code block
	cb3 := &doc.blocks[12]
	testing.expect_value(t, cb3.kind, ui.Md_Block_Kind.Code_Block)
	testing.expect_value(t, cb3.code, "indented_line()\nsecond_line()")
}

@(test)
test_s5b_b1_inlines_cjk_escapes_entities_links :: proc(t: ^testing.T) {
	// Bold, italic, bold+italic, strikethrough, multi-backtick code, escapes, entities, snake_case, CJK
	src := "**bold** *italic* ***both*** ~~strike~~ ~notstrike~ ``a `b` c`` \\*lit\\* &amp;&lt;&gt;&quot;&#65;&#x42;&nbsp; snake_case_name **重要。**然后 https://example.com。后面"
	doc := ui.md_parse(src)
	defer ui.md_doc_destroy(&doc)

	testing.expect_value(t, len(doc.blocks), 1)
	spans := doc.blocks[0].inlines[:]

	found_bold := false
	found_italic := false
	found_both := false
	found_strike := false
	found_code := false
	found_cjk_bold := false
	found_url := false
	found_after_url := false
	found_snake_plain := false
	found_entities := false

	for sp in spans {
		if sp.text == "bold" && sp.bold && !sp.italic do found_bold = true
		if sp.text == "italic" && sp.italic && !sp.bold do found_italic = true
		if sp.text == "both" && sp.bold && sp.italic do found_both = true
		if sp.text == "strike" && sp.strike do found_strike = true
		if sp.text == "a `b` c" && sp.code do found_code = true
		if sp.text == "重要。" && sp.bold do found_cjk_bold = true
		if sp.text == "https://example.com" && sp.link_url == "https://example.com" do found_url = true
		if strings.contains(sp.text, "。后面") && len(sp.link_url) == 0 do found_after_url = true
		if strings.contains(sp.text, "snake_case_name") && !sp.italic do found_snake_plain = true
		if strings.contains(sp.text, `*lit* &<>"AB`) && strings.contains(sp.text, "\u00A0") do found_entities = true
		testing.expect(t, !(sp.text == "notstrike" && sp.strike), "single tilde must not strike")
	}

	testing.expect(t, found_bold, "bold span")
	testing.expect(t, found_italic, "italic span")
	testing.expect(t, found_both, "bold+italic span")
	testing.expect(t, found_strike, "strikethrough span")
	testing.expect(t, found_code, "multi-backtick inline code")
	testing.expect(t, found_cjk_bold, "CJK bold next to punctuation (**重要。**然后)")
	testing.expect(t, found_url, "bare URL stops before CJK punctuation")
	testing.expect(t, found_after_url, "CJK punctuation after bare URL stays plain text")
	testing.expect(t, found_snake_plain, "snake_case_name must not be italic")
	testing.expect(t, found_entities, "escapes and HTML entities decoded")

	// Links, images-as-links, angle autolinks, unsafe schemes
	link_src := `[docs](https://example.com/文档 "Title") ![diagram](https://example.com/a.png) <mailto:a@b.com> [bad](javascript:alert(1)) [local](./foo.md) [frag](#sec) [proto](//evil.com)`
	doc2 := ui.md_parse(link_src)
	defer ui.md_doc_destroy(&doc2)

	testing.expect_value(t, len(doc2.blocks), 1)
	docs_ok := false
	img_ok := false
	mail_ok := false
	for sp in doc2.blocks[0].inlines {
		if sp.text == "docs" {
			docs_ok = sp.link_url == "https://example.com/%E6%96%87%E6%A1%A3"
		}
		if sp.text == "diagram" {
			img_ok = sp.link_url == "https://example.com/a.png"
		}
		if sp.text == "mailto:a@b.com" {
			mail_ok = sp.link_url == "mailto:a@b.com"
		}
		if strings.contains(sp.text, "bad") || strings.contains(sp.text, "local") || strings.contains(sp.text, "frag") || strings.contains(sp.text, "proto") {
			testing.expect_value(t, sp.link_url, "")
		}
	}
	testing.expect(t, docs_ok, "non-ASCII URL percent-encoded")
	testing.expect(t, img_ok, "image rendered as link with alt text")
	testing.expect(t, mail_ok, "mailto angle autolink")
}

@(test)
test_s5b_b1_unsupported_preserves_text_and_safe_href :: proc(t: ^testing.T) {
	// Unsupported syntax (table, HTML tags, math, reference link, footnote) must not drop text
	src := "| Col A | Col B |\n| --- | --- |\n| 1 | 2 |\n\n<div class=\"x\">hello</div>\n\n$E = mc^2$ and [ref][1] and note[^1]."
	doc := ui.md_parse(src)
	defer ui.md_doc_destroy(&doc)

	plain := s5b_doc_plain_text(&doc)
	testing.expect(t, strings.contains(plain, "Col A"), "table text preserved")
	testing.expect(t, strings.contains(plain, "<div class=\"x\">hello</div>"), "raw HTML text preserved")
	testing.expect(t, strings.contains(plain, "$E = mc^2$"), "math text preserved")
	testing.expect(t, strings.contains(plain, "[ref][1]"), "ref link text preserved")
	testing.expect(t, strings.contains(plain, "[^1]"), "footnote text preserved")

	// Safe href rules (matches safety.js)
	u1, ok1 := ui.md_safe_href("  \tHTTPS://Example.com/path%20ok/中文\n ")
	defer delete(u1)
	testing.expect(t, ok1, "HTTPS with whitespace and UTF-8 allowed")
	testing.expect_value(t, u1, "HTTPS://Example.com/path%20ok/%E4%B8%AD%E6%96%87")

	// Already percent-encoded `%20` must NOT double-encode; bare `%` encodes to `%25`
	u2, ok2 := ui.md_safe_href("https://example.com/a%20b%zz")
	defer delete(u2)
	testing.expect(t, ok2, "percent encoding rule")
	testing.expect_value(t, u2, "https://example.com/a%20b%25zz")

	for bad in ([]string{
		"javascript:alert(1)",
		"  java\tscript:alert(1)",
		"file:///etc/passwd",
		"data:text/html,<script>",
		"//evil.com/x",
		"/local/path",
		"#anchor",
		"./rel.md",
		"",
	}) {
		s, ok := ui.md_safe_href(bad)
		defer delete(s)
		testing.expectf(t, !ok, "expected %q to be rejected by md_safe_href", bad)
	}
}

@(test)
test_s5b_b1_hostile_input_linear_time_and_nesting_cap :: proc(t: ^testing.T) {
	// 1. Nesting > 32 levels of blockquotes and lists must not overflow stack or lose text
	{
		b: strings.Builder
		strings.builder_init(&b, context.temp_allocator)
		for _ in 0 ..< 80 do strings.write_string(&b, "> ")
		strings.write_string(&b, "deep_quote_leaf")
		doc := ui.md_parse(strings.to_string(b))
		defer ui.md_doc_destroy(&doc)
		plain := s5b_doc_plain_text(&doc)
		testing.expect(t, strings.contains(plain, "deep_quote_leaf"), "deep quote text preserved")
	}

	// 2. Thousands of unclosed `*`, `[`, `` ` ``, `~~`, `>` must finish rapidly (O(N)) and keep text intact
	{
		b: strings.Builder
		strings.builder_init(&b, context.temp_allocator)
		for _ in 0 ..< 4000 do strings.write_string(&b, "*[a`~")
		hostile := strings.to_string(b)

		t0 := time.tick_now()
		doc := ui.md_parse(hostile)
		defer ui.md_doc_destroy(&doc)
		elapsed_ms := time.duration_milliseconds(time.tick_since(t0))
		testing.expectf(t, elapsed_ms < 250.0, "hostile 20KB parse took %.1fms (must be linear)", elapsed_ms)

		// Unmatchable openings: every single character must remain in output
		b2: strings.Builder
		strings.builder_init(&b2, context.temp_allocator)
		for _ in 0 ..< 4000 do strings.write_string(&b2, "[a ")
		unclosed := strings.to_string(b2)
		t1 := time.tick_now()
		doc2 := ui.md_parse(unclosed)
		defer ui.md_doc_destroy(&doc2)
		elapsed2_ms := time.duration_milliseconds(time.tick_since(t1))
		testing.expectf(t, elapsed2_ms < 250.0, "unclosed brackets parse took %.1fms (must be linear)", elapsed2_ms)
		plain2 := s5b_doc_plain_text(&doc2)
		testing.expect_value(t, len(plain2), len(strings.trim_right(unclosed, " ")))
	}

	// 3. Deterministic fuzz + byte-by-byte truncation on UTF-8 / Markdown mix
	{
		rng := rand.create(0x55B1_2026)
		rgen := rand.default_random_generator(&rng)
		alphabet := []string{"#", "*", "_", "~", "`", "[", "]", "(", ")", ">", "-", "1. ", "\n", " ", "\\", "&amp;", "中", "文", "🚀", "https://a.co", "a"}
		sb: strings.Builder
		strings.builder_init(&sb, context.temp_allocator)
		for _ in 0 ..< 256 {
			idx := int(rand.uint64(rgen) % u64(len(alphabet)))
			strings.write_string(&sb, alphabet[idx])
		}
		fuzz := strings.to_string(sb)

		// Byte-by-byte truncation (including mid-UTF-8 cuts!) must never panic or go out of bounds
		for cut := 0; cut <= len(fuzz); cut += 1 {
			sub := fuzz[:cut]
			rep := ui.md_repair_open_end(sub)
			doc := ui.md_parse(rep.text)
			ui.md_doc_destroy(&doc)
			ui.md_repaired_destroy(&rep)
		}

		// Valid UTF-8 rune-prefix truncation: repaired `text` and `held` must stay valid UTF-8
		for _, bi in fuzz {
			if bi == 0 do continue
			sub := fuzz[:bi]
			rep := ui.md_repair_open_end(sub)
			testing.expect(t, utf8.valid_string(rep.text), "repaired text must stay valid UTF-8")
			testing.expect(t, utf8.valid_string(rep.held), "held tail must stay valid UTF-8")
			ui.md_repaired_destroy(&rep)
		}
	}
}

@(test)
test_s5b_b2_streaming_open_end_repair :: proc(t: ^testing.T) {
	// 1. Unclosed emphasis / strong / strike / inline code closed cleanly; opener alone is held
	{
		r1 := ui.md_repair_open_end("Hello **wor")
		defer ui.md_repaired_destroy(&r1)
		testing.expect_value(t, r1.text, "Hello **wor**")
		testing.expect_value(t, r1.held, "")

		r2 := ui.md_repair_open_end("Hello **")
		defer ui.md_repaired_destroy(&r2)
		testing.expect_value(t, r2.text, "Hello ")
		testing.expect_value(t, r2.held, "**")

		r3 := ui.md_repair_open_end("Run `odin te")
		defer ui.md_repaired_destroy(&r3)
		testing.expect_value(t, r3.text, "Run `odin te`")

		r4 := ui.md_repair_open_end("Old ~~text")
		defer ui.md_repaired_destroy(&r4)
		testing.expect_value(t, r4.text, "Old ~~text~~")

		// Trailing space stays outside closing markers
		r5 := ui.md_repair_open_end("Hello **world ")
		defer ui.md_repaired_destroy(&r5)
		testing.expect_value(t, r5.text, "Hello **world** ")
	}

	// 2. Half-typed link held from `[`
	{
		r1 := ui.md_repair_open_end("See [the docs](https://ex")
		defer ui.md_repaired_destroy(&r1)
		testing.expect_value(t, r1.text, "See ")
		testing.expect_value(t, r1.held, "[the docs](https://ex")

		// Once `)` arrives, full link shows
		r2 := ui.md_repair_open_end("See [the docs](https://example.com)")
		defer ui.md_repaired_destroy(&r2)
		testing.expect_value(t, r2.text, "See [the docs](https://example.com)")
		testing.expect_value(t, r2.held, "")
	}

	// 3. Markers-only last lines (`- `, `> `, `## `) and potential setext underlines held
	{
		r1 := ui.md_repair_open_end("Intro\n\n- ")
		defer ui.md_repaired_destroy(&r1)
		testing.expect_value(t, r1.text, "Intro\n\n")
		testing.expect_value(t, r1.held, "- ")

		r2 := ui.md_repair_open_end("Intro\n\n## ")
		defer ui.md_repaired_destroy(&r2)
		testing.expect_value(t, r2.text, "Intro\n\n")
		testing.expect_value(t, r2.held, "## ")

		r3 := ui.md_repair_open_end("Intro\n\n> ")
		defer ui.md_repaired_destroy(&r3)
		testing.expect_value(t, r3.text, "Intro\n\n")
		testing.expect_value(t, r3.held, "> ")

		r4 := ui.md_repair_open_end("Title\n---")
		defer ui.md_repaired_destroy(&r4)
		testing.expect_value(t, r4.text, "Title\n")
		testing.expect_value(t, r4.held, "---")
	}

	// 4. Fenced code block: opening without code held; open with code shows as code block; partial closing fence held
	{
		r1 := ui.md_repair_open_end("Done:\n\n```odin\n")
		defer ui.md_repaired_destroy(&r1)
		testing.expect_value(t, r1.text, "Done:\n\n")
		testing.expect_value(t, r1.held, "```odin\n")

		r2 := ui.md_repair_open_end("Done:\n\n```odin\nx := 1\n")
		defer ui.md_repaired_destroy(&r2)
		testing.expect_value(t, r2.text, "Done:\n\n```odin\nx := 1\n")
		testing.expect_value(t, r2.held, "")
		doc2 := ui.md_parse(r2.text)
		defer ui.md_doc_destroy(&doc2)
		testing.expect_value(t, len(doc2.blocks), 2)
		testing.expect_value(t, doc2.blocks[1].kind, ui.Md_Block_Kind.Code_Block)
		testing.expect_value(t, doc2.blocks[1].code, "x := 1")

		// Partial closing fence `` `` `` held so backticks don't flash inside code block
		r3 := ui.md_repair_open_end("Done:\n\n```odin\nx := 1\n``")
		defer ui.md_repaired_destroy(&r3)
		testing.expect_value(t, r3.text, "Done:\n\n```odin\nx := 1\n")
		testing.expect_value(t, r3.held, "``")
	}

	// 5. Character-by-character streaming of nested list + long link + code block never flashes raw syntax
	{
		stream := "Check:\n\n- **first** item\n  - nested [guide](https://example.com/long/path)\n\n```odin\nfmt.println(\"hi\")\n```\n\nAll done."
		for _, bi in stream {
			if bi == 0 do continue
			prefix := stream[:bi]
			rep := ui.md_repair_open_end(prefix)
			doc := ui.md_parse(rep.text)
			plain := s5b_doc_plain_text(&doc)
			// Raw syntax tokens must never leak into rendered text while streaming
			testing.expectf(t, !strings.contains(plain, "**"), "leaked `**` at prefix %q -> plain %q", prefix, plain)
			testing.expectf(t, !strings.contains(plain, "[guide]("), "leaked half link at prefix %q -> plain %q", prefix, plain)
			testing.expectf(t, !strings.contains(plain, "```"), "leaked fence at prefix %q -> plain %q", prefix, plain)
			ui.md_doc_destroy(&doc)
			ui.md_repaired_destroy(&rep)
		}
	}
}

// ============================================================================
// S5-B Integration Test Harness (Self-Contained Host Capture)
// ============================================================================

@(private)
S5B_Host_State :: struct {
	alloc:          runtime.Allocator,
	clipboard_sets: [dynamic]string,
	open_externals: [dynamic]string,
	last_cursor:    c.int32_t,
	request_frames: int,
}

@(private)
s5b_host_destroy :: proc(h: ^S5B_Host_State) {
	for s in h.clipboard_sets do delete(s)
	delete(h.clipboard_sets)
	for s in h.open_externals do delete(s)
	delete(h.open_externals)
}

@(private)
s5b_make_host_callbacks :: proc(h: ^S5B_Host_State) -> Host_Callbacks {
	h.alloc = context.allocator
	return Host_Callbacks{
		struct_size = size_of(Host_Callbacks),
		user_data   = h,
		request_frame = proc "c" (ud: rawptr, _v: ^View) {
			(^S5B_Host_State)(ud).request_frames += 1
		},
		set_cursor = proc "c" (ud: rawptr, _v: ^View, cursor: c.int32_t) {
			(^S5B_Host_State)(ud).last_cursor = cursor
		},
		clipboard_set = proc "c" (ud: rawptr, text: Str) {
			hs := (^S5B_Host_State)(ud)
			context = runtime.default_context()
			context.allocator = hs.alloc
			append(&hs.clipboard_sets, strings.clone(str_to_string(text)))
		},
		open_external = proc "c" (ud: rawptr, url: Str) {
			hs := (^S5B_Host_State)(ud)
			context = runtime.default_context()
			context.allocator = hs.alloc
			append(&hs.open_externals, strings.clone(str_to_string(url)))
		},
	}
}

@(private)
s5b_setup_chat_view :: proc(h: ^S5B_Host_State, w: f32 = 1280, h_dp: f32 = 820, scale: f32 = 1.0) -> (^Engine, ^View) {
	cb := s5b_make_host_callbacks(h)
	eng := engine_create(cb)
	v := view_create(eng, Surface_Desc{
		struct_size = size_of(Surface_Desc),
		kind        = .Metal_Layer,
		width       = w,
		height      = h_dp,
		scale       = scale,
	})
	ui.shell_set_language_pref(&v.shell, .En)
	view_set_active(v, true)
	view_handle_page_message(v, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Alpha","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Beta","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	v.shell.panes.split_count = 1
	v.shell.panes.groups[0].active_tab = .Chat
	v.shell.panes.active_group = 0
	return eng, v
}

@(private)
s5b_send_transcript_snap :: proc(v: ^View, data_json: string) {
	sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	msg := strings.concatenate({`{"kind":"snap","subId":"`, sub, `","topic":"transcript.entries","data":`, data_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)msg, true)
}

@(private)
s5b_send_transcript_ops :: proc(v: ^View, ops_json: string) {
	sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	msg := strings.concatenate({`{"kind":"ops","subId":"`, sub, `","topic":"transcript.entries","ops":`, ops_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)msg, true)
}

@(private)
s5b_json_escape :: proc(s: string, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, 0, len(s) + 8, allocator)
	for i := 0; i < len(s); i += 1 {
		switch s[i] {
		case '\\': strings.write_string(&b, `\\`)
		case '"':  strings.write_string(&b, `\"`)
		case '\n': strings.write_string(&b, `\n`)
		case '\r': strings.write_string(&b, `\r`)
		case '\t': strings.write_string(&b, `\t`)
		case:      strings.write_byte(&b, s[i])
		}
	}
	return strings.to_string(b)
}

@(private)
s5b_pointer :: proc(v: ^View, phase, button: i32, x, y: f32, now_s: f64) {
	_ = view_handle_pointer(v, Pointer_Event{
		struct_size   = size_of(Pointer_Event),
		phase         = c.int32_t(phase),
		button        = c.int32_t(button),
		x             = x,
		y             = y,
		timestamp_sec = now_s,
	})
}

@(private)
s5b_dl_contains_text :: proc(dl: ^ui.Draw_List, needle: string) -> bool {
	for cmd in dl.cmds {
		if cmd.kind != .Text do continue
		if strings.contains(ui.draw_list_text_slice(dl, cmd.text), needle) do return true
	}
	return false
}

@(private)
s5b_dl_text_count :: proc(dl: ^ui.Draw_List) -> int {
	n := 0
	for cmd in dl.cmds {
		if cmd.kind == .Text do n += 1
	}
	return n
}

// ============================================================================
// B2 Integration: Streaming Stability & Run Completion
// ============================================================================

@(test)
test_s5b_b2_streaming_layout_stability_and_run_end :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"a1","role":"assistant","text":""}]}`)
	t_now: f64 = 1.0
	_ = view_render_frame(v, t_now); t_now += 0.05

	stream := "Intro paragraph settled.\n\n- **first** item\n  - nested [documentation guide](https://example.com/docs/streaming)\n\n```odin\nline_one := 1\nline_two := 2\n```\n\nTrailing prose."
	seen_code_block := false
	saved_para_y0: f32 = -1
	saved_code_y0: f32 = -1
	saved_code_line0_y0: f32 = -1

	// Stream rune-by-rune through real `append_text` ops
	prev_bi := 0
	for _, bi in stream {
		if bi == 0 do continue
		delta := stream[prev_bi:bi]
		prev_bi = bi
		op := strings.concatenate({`[{"op":"append_text","entryId":"a1","delta":"`, s5b_json_escape(delta), `"}]`}, context.temp_allocator)
		s5b_send_transcript_ops(v, op)
		_ = view_render_frame(v, t_now); t_now += 0.02

		// Never leak raw syntax tokens into rendered draw commands while busy
		testing.expectf(t, !s5b_dl_contains_text(&v.shell.draw_list, "**"), "leaked `**` at byte %d", bi)
		testing.expectf(t, !s5b_dl_contains_text(&v.shell.draw_list, "[documentation guide]("), "leaked half link at byte %d", bi)
		testing.expectf(t, !s5b_dl_contains_text(&v.shell.draw_list, "```"), "leaked fence at byte %d", bi)

		if ec, ok := v.shell.md_caches["a1"]; ok && len(ec.blocks) >= 1 {
			if saved_para_y0 < 0 {
				saved_para_y0 = ec.blocks[0].y0
			} else {
				testing.expectf(t, abs(ec.blocks[0].y0 - saved_para_y0) < 0.01, "block 0 Y jumped during stream at byte %d", bi)
			}
			// Once the open code block appears, its top Y and line 0 Y must stay rock-steady
			// even as closing fence arrives and trailing prose follows!
			if len(ec.blocks) >= 3 && ec.blocks[2].ast.kind == .Code_Block && len(ec.blocks[2].lines) >= 1 {
				if !seen_code_block {
					seen_code_block = true
					saved_code_y0 = ec.blocks[2].y0
					saved_code_line0_y0 = ec.blocks[2].lines[0].y0
				} else {
					testing.expectf(t, abs(ec.blocks[2].y0 - saved_code_y0) < 0.01, "code block Y jumped at byte %d", bi)
					testing.expectf(t, abs(ec.blocks[2].lines[0].y0 - saved_code_line0_y0) < 0.01, "code line 0 Y jumped at byte %d", bi)
				}
			}
		}
	}
	// Final character
	{
		delta := stream[prev_bi:]
		op := strings.concatenate({`[{"op":"append_text","entryId":"a1","delta":"`, s5b_json_escape(delta), `"}]`}, context.temp_allocator)
		s5b_send_transcript_ops(v, op)
		_ = view_render_frame(v, t_now); t_now += 0.02
	}
	testing.expect(t, seen_code_block, "code block must have rendered while still streaming")

	// Append a held incomplete tail `[unfinished` while still busy -> hidden; then run -> idle -> shows verbatim!
	s5b_send_transcript_ops(v, `[{"op":"append_text","entryId":"a1","delta":" [unfinished"}]`)
	_ = view_render_frame(v, t_now); t_now += 0.02
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "[unfinished"), "unfinished link must stay held while busy")

	s5b_send_transcript_ops(v, `[{"op":"set_run","run":"idle"}]`)
	_ = view_render_frame(v, t_now); t_now += 0.02
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "[unfinished"), "when run ends, full text must display without hiding anything")
	testing.expect(t, !view_render_frame(v, t_now + 0.1), "idle after run end must request zero frames")
}

// ============================================================================
// B3 Integration: Cache Counters, Incremental Reuse, Invalidation & Virtualization
// ============================================================================

@(test)
test_s5b_b3_cache_counters_invalidation_and_incremental_reuse :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1280, 820, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[
		{"id":"u1","role":"user","text":"User prompt text for plain wrap caching."},
		{"id":"t1","role":"tool","toolName":"test","toolStatus":"running","text":"Tool stdout line 1\nTool stdout line 2"},
		{"id":"a1","role":"assistant","thinking":"Thinking trace line","text":"Block zero settled.\n\nBlock one settled.\n\nBlock two growing"}
	]}`)
	ui.shell_set_thinking_expanded(&v.shell, "a1", true)

	// Cold frame: parses 3 blocks, wraps 3 blocks + 3 plain caches (user, tool, thinking)
	ui.shell_md_stats_reset(&v.shell)
	_ = view_render_frame(v, 1.0)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(3))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(3))
	testing.expect_value(t, v.shell.md_stats.plain_wraps, u64(3))

	// Idle frame: ZERO parses, ZERO wraps, ZERO plain wraps, and zero next-frame request!
	ui.shell_md_stats_reset(&v.shell)
	v.dirty = true
	more := view_render_frame(v, 1.1)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.plain_wraps, u64(0))
	testing.expect(t, !more, "static view must not request another frame")
	testing.expect(t, !view_render_frame(v, 1.2), "subsequent clean idle frame must return false")

	// Incremental streaming append to block 2: ONLY block 2 re-parses & re-wraps; blocks 0 & 1 reused!
	ui.shell_md_stats_reset(&v.shell)
	s5b_send_transcript_ops(v, `[{"op":"append_text","entryId":"a1","delta":" more words"}]`)
	_ = view_render_frame(v, 1.3)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(1))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(1))
	testing.expect_value(t, v.shell.md_stats.plain_wraps, u64(0))

	// Width change: ZERO re-parses (AST reused), re-wraps at EXACT new width on the SAME frame!
	ui.shell_md_stats_reset(&v.shell)
	view_resize(v, 700, 820, 1.0)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(3))
	h_after_resize := v.shell.md_caches["a1"].total_height
	// Next frame at same width must NOT change height or re-wrap (same-frame exactness!)
	ui.shell_md_stats_reset(&v.shell)
	_ = view_render_frame(v, 1.4)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(0))
	testing.expect_value(t, v.shell.md_caches["a1"].total_height, h_after_resize)

	// DPI change: invalidates layout cache (re-wraps without re-parsing)
	ui.shell_md_stats_reset(&v.shell)
	view_resize(v, 700, 820, 2.0)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(3))

	// Upsert replacement with same entry id invalidates cache and renders new content
	ui.shell_md_stats_reset(&v.shell)
	s5b_send_transcript_ops(v, `[{"op":"upsert_entry","entry":{"id":"a1","role":"assistant","text":"Replaced via upsert"}}]`)
	_ = view_render_frame(v, 1.5)
	testing.expect(t, v.shell.md_stats.parse_blocks >= 1, "upsert_entry must re-parse replaced entry")
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Replaced via upsert"), "replaced text must render")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "Block zero settled"), "old text must be gone")

	// Reconnect + fresh snapshot prunes disappeared entries & refreshes surviving ones
	view_handle_transport_closed(v, 1006)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Alpha","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Beta","run":"idle","updatedAt":1766563100000}]}}`, s_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"a1","role":"assistant","text":"Reconnected reply"}]}`)
	_ = view_render_frame(v, 1.6)
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Reconnected reply"), "reconnected content must render")
	testing.expect_value(t, len(v.shell.md_caches), 1)
	testing.expect_value(t, len(v.shell.plain_wrap_caches), 0)

	// Switching session clears caches completely
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	testing.expect_value(t, len(v.shell.md_caches), 0)
	testing.expect_value(t, len(v.shell.plain_wrap_caches), 0)
}

@(test)
test_s5b_b3_viewport_virtualization_large_transcript_and_code :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 1280, 720, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build a transcript with 120 entries + a 500-line fenced code block inside entry 0
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	strings.write_string(&b, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"big_code","role":"assistant","text":"`)
	strings.write_string(&b, "```odin\\n")
	for ln in 0 ..< 500 {
		strings.write_string(&b, fmt.tprintf("line_%03d := %d\\n", ln, ln))
	}
	strings.write_string(&b, "```")
	strings.write_string(&b, `"}`)
	for i in 1 ..< 120 {
		idx_s := fmt.tprintf("%d", i)
		strings.write_string(&b, `,{"id":"m_`)
		strings.write_string(&b, idx_s)
		strings.write_string(&b, `","role":"assistant","text":"Entry `)
		strings.write_string(&b, idx_s)
		strings.write_string(&b, ` content paragraph."}`)
	}
	strings.write_string(&b, `]}`)

	s5b_send_transcript_snap(v, strings.to_string(b))
	_ = view_render_frame(v, 2.0)

	// Draw list MUST virtualize: opening at bottom (C8) draws tail entries, far fewer than 120 text cmds!
	txt_cmds := s5b_dl_text_count(&v.shell.draw_list)
	testing.expectf(t, txt_cmds < 120, "expected virtualized text cmds < 120, got %d", txt_cmds)
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Entry 119"), "opening session at bottom must draw tail entry")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "line_000"), "offscreen top code lines must NOT be drawn at bottom")

	// Jump to top entry `big_code`: top code lines draw while bottom code lines stay virtualized offscreen!
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("c1"),
		entry_id     = strings.clone("big_code"),
	}
	v.dirty = true
	_ = view_render_frame(v, 2.05)
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "line_000"), "top code lines must be drawn")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "line_499"), "offscreen bottom code lines must NOT be drawn")

	// Pending jump to far-down entry m_100 still lands accurately on the same frame!
	v.shell.pending_jump = ui.Pending_Transcript_Jump{
		active       = true,
		session_id   = strings.clone("ses_1"),
		conversation = strings.clone("c1"),
		entry_id     = strings.clone("m_100"),
	}
	v.dirty = true
	_ = view_render_frame(v, 2.1)
	testing.expect(t, !v.shell.pending_jump.active, "pending_jump must resolve")
	testing.expect(t, v.shell.transcript_scroll_box.scroll.y > 5000.0, "must have scrolled past 500-line code block + 99 entries")
	testing.expect(t, s5b_dl_contains_text(&v.shell.draw_list, "Entry 100"), "jumped entry must be visible immediately")
	testing.expect(t, !s5b_dl_contains_text(&v.shell.draw_list, "line_000"), "scrolled-past code block must no longer draw")

	// Idle frame after jump & 100ms scroll-to-bottom button fade: zero parses, zero wraps, zero idle animation!
	ui.shell_md_stats_reset(&v.shell)
	v.dirty = true
	more := view_render_frame(v, 2.25)
	testing.expect_value(t, v.shell.md_stats.parse_blocks, u64(0))
	testing.expect_value(t, v.shell.md_stats.wrap_blocks, u64(0))
	testing.expect(t, !more, "must settle to zero idle frames")
}

// ============================================================================
// B4 Integration: Synthetic Italics (Glyph Atlas) & Typography
// ============================================================================

@(test)
test_s5b_b4_synthetic_italics_and_styles :: proc(t: ^testing.T) {
	// 1. Direct Font_Atlas test: upright vs italic share advance_px, have distinct Glyph_Keys,
	//    and italic shears bitmap around baseline for both Latin and CJK!
	fa: gpu.Font_Atlas
	gpu.font_atlas_init_cpu(&fa)
	defer gpu.font_atlas_destroy(&fa)

	for cp in ([]rune{'A', '中'}) {
		g_reg := gpu.font_atlas_get_glyph(&fa, cp, 20, 0, false, false, false)
		g_it := gpu.font_atlas_get_glyph(&fa, cp, 20, 0, false, false, true)
		testing.expectf(t, abs(g_it.advance_px - g_reg.advance_px) < 0.001, "italic advance must equal upright for %r", cp)
		if g_reg.has_bitmap {
			testing.expectf(t, g_it.has_bitmap, "italic bitmap must exist for %r", cp)
			testing.expectf(t, g_it.u0 != g_reg.u0 || g_it.v0 != g_reg.v0, "italic must have distinct atlas slot for %r", cp)
			testing.expectf(t, g_it.w >= g_reg.w, "sheared italic width must be >= upright for %r", cp)
		}
	}

	// 2. End-to-end Draw_List styling check (headings, italic, bold, inline code, code block, non-clickable task)
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s5b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"s1","role":"assistant","text":"# Heading One\n\nNormal *slanted* and ` + "`inline_fn`" + `\n\n## Heading Two\n\n- [x] Done task"}]}`)
	_ = view_render_frame(v, 3.0)

	found_h1 := false
	found_h2 := false
	found_italic := false
	found_icode := false
	for cmd in v.shell.draw_list.cmds {
		if cmd.kind != .Text do continue
		s := ui.draw_list_text_slice(&v.shell.draw_list, cmd.text)
		if s == "Heading One" && abs(cmd.text.font_size_dp - 18.0) < 0.1 && cmd.text.is_bold do found_h1 = true
		if s == "Heading Two" && abs(cmd.text.font_size_dp - 16.0) < 0.1 && cmd.text.is_bold do found_h2 = true
		if s == "slanted" && cmd.text.is_italic do found_italic = true
		if s == "inline_fn" && cmd.text.is_mono && abs(cmd.text.font_size_dp - 10.5) < 0.1 do found_icode = true
	}
	testing.expect(t, found_h1, "H1 must be 18dp bold")
	testing.expect(t, found_h2, "H2 must be 16dp bold")
	testing.expect(t, found_italic, "italic span must emit Text_Cmd.is_italic=true")
	testing.expect(t, found_icode, "inline code must be 10.5dp mono")

	// Heading at start of entry has 0 top margin; H2 after paragraph has 14dp top margin
	ec := v.shell.md_caches["s1"]
	testing.expect(t, ec != nil && len(ec.blocks) >= 3)
	if ec != nil && len(ec.blocks) >= 3 {
		testing.expect_value(t, ec.blocks[0].y0, f32(0.0))
		testing.expect(t, abs((ec.blocks[1].y0 - ec.blocks[0].y1) - 6.0) < 0.1, "H1 bottom gap must be 6dp")
		testing.expect(t, abs((ec.blocks[2].y0 - ec.blocks[1].y1) - 14.0) < 0.1, "H2 top gap must be 14dp")
	}

	// Task checkbox must be read-only (no Checkbox a11y/clickable box)
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		testing.expect(t, b.role != .Checkbox, "task list checkbox must be read-only, never clickable")
	}
}

// ============================================================================
// B5 Integration: Code Block Copy (Raw Code) vs Footer Copy / Quote (Raw MD)
// ============================================================================

@(test)
test_s5b_b5_code_copy_and_footer_raw_markdown :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	eng, v := s5b_setup_chat_view(&hs, 900, 820, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	raw_code := "alpha := 1\n\tvery_long_identifier_line_that_definitely_wraps_inside_the_code_block_container_when_rendered_narrow := alpha + 42"
	raw_md := fmt.tprintf("Summary **bold**:\n\n```odin\n%s\n```", raw_code)
	snap := strings.concatenate({`{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"c1","role":"assistant","text":"`, s5b_json_escape(raw_md), `"}]}`}, context.temp_allocator)
	s5b_send_transcript_snap(v, snap)
	_ = view_render_frame(v, 4.0)

	// Find code block Copy button (key prefix `##md_cp_`, text == "Copy")
	code_cp: ^ui.UI_Box = nil
	footer_cp: ^ui.UI_Box = nil
	footer_qt: ^ui.UI_Box = nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.role == .Button && b.icon == .Copy && len(b.text) > 0 {
			code_cp = b
		} else if b.role == .Button && b.icon == .Copy && len(b.text) == 0 {
			footer_cp = b
		} else if b.role == .Button && b.icon == .Quote {
			footer_qt = b
		}
	}
	testing.expect(t, code_cp != nil && footer_cp != nil && footer_qt != nil, "code copy, footer copy, and footer quote buttons must exist")
	if code_cp == nil || footer_cp == nil || footer_qt == nil do return

	// 1. Click code block Copy -> copies raw code (no fences, no wrap newlines!) + Copied toast
	cx := (code_cp.rect.x0 + code_cp.rect.x1) * 0.5
	cy := (code_cp.rect.y0 + code_cp.rect.y1) * 0.5
	s5b_pointer(v, 0, 0, cx, cy, 4.1)
	s5b_pointer(v, 1, 1, cx, cy, 4.11)
	s5b_pointer(v, 2, 1, cx, cy, 4.12)
	testing.expect_value(t, len(hs.clipboard_sets), 1)
	if len(hs.clipboard_sets) >= 1 {
		testing.expect_value(t, hs.clipboard_sets[0], raw_code)
	}
	testing.expect(t, v.shell.toast_active && strings.contains(v.shell.toast_msg, "Copied"), "Copied toast must show")

	// 2. Click footer Copy -> copies original raw Markdown
	fx := (footer_cp.rect.x0 + footer_cp.rect.x1) * 0.5
	fy := (footer_cp.rect.y0 + footer_cp.rect.y1) * 0.5
	s5b_pointer(v, 0, 0, fx, fy, 4.2)
	s5b_pointer(v, 1, 1, fx, fy, 4.21)
	s5b_pointer(v, 2, 1, fx, fy, 4.22)
	testing.expect_value(t, len(hs.clipboard_sets), 2)
	if len(hs.clipboard_sets) >= 2 {
		testing.expect_value(t, hs.clipboard_sets[1], raw_md)
	}

	// 3. Click footer Quote -> inserts quoted original raw Markdown into Composer
	qx := (footer_qt.rect.x0 + footer_qt.rect.x1) * 0.5
	qy := (footer_qt.rect.y0 + footer_qt.rect.y1) * 0.5
	s5b_pointer(v, 0, 0, qx, qy, 4.3)
	s5b_pointer(v, 1, 1, qx, qy, 4.31)
	s5b_pointer(v, 2, 1, qx, qy, 4.32)
	comp_txt := ime.text_buffer_string(&v.shell.composer)
	testing.expect(t, strings.contains(comp_txt, "> Summary **bold**:"), "Quote must preserve raw Markdown")
	testing.expect(t, strings.contains(comp_txt, "> ```odin"), "Quote must preserve fenced code syntax")
}

// ============================================================================
// B6 Integration: Safe External Links, Multi-Line Wrapping, Drag-Out Cancel & A11y
// ============================================================================

@(test)
test_s5b_b6_links_wrapped_drag_cancel_a11y_and_dangerous :: proc(t: ^testing.T) {
	hs: S5B_Host_State
	defer s5b_host_destroy(&hs)
	// Narrow window so the long link definitely wraps across >= 2 lines
	eng, v := s5b_setup_chat_view(&hs, 640, 820, 1.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	md := "Read [this is a very long clickable documentation link that definitely wraps across multiple visual lines in this pane](https://example.com/文档/guide?a=1&b=2) and [email us](mailto:hi@example.com) and ignore [evil](javascript:alert(1)) [local](./x.md) [frag](#s)."
	snap := strings.concatenate({`{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"l1","role":"assistant","text":"`, s5b_json_escape(md), `"}]}`}, context.temp_allocator)
	s5b_send_transcript_snap(v, snap)
	_ = view_render_frame(v, 5.0)

	ec := v.shell.md_caches["l1"]
	testing.expect(t, ec != nil && len(ec.blocks) == 1)
	if ec == nil || len(ec.blocks) != 1 do return
	cb := &ec.blocks[0]

	// Only the 2 safe links exist (unsafe javascript/local/frag links are plain text)
	testing.expect_value(t, len(cb.links), 2)
	if len(cb.links) != 2 do return
	testing.expect_value(t, cb.links[0].url, "https://example.com/%E6%96%87%E6%A1%A3/guide?a=1&b=2")
	testing.expect_value(t, cb.links[1].url, "mailto:hi@example.com")

	// Find body box & segments for link 0 (must wrap into >= 2 segments) and link 1
	body: ^ui.UI_Box = nil
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched == v.shell.ui.frame_index && b.role == .Paragraph && strings.has_prefix(b.aria.label, "Read this") {
			body = b
			break
		}
	}
	testing.expect(t, body != nil, "markdown body box must exist")
	if body == nil do return

	l0_segs := make([dynamic]ui.Rect, context.temp_allocator)
	l1_segs := make([dynamic]ui.Rect, context.temp_allocator)
	for seg in cb.link_segs {
		sr := ui.Rect{
			body.rect.x0 + seg.x0,
			body.rect.y0 + cb.y0 + seg.y0,
			body.rect.x0 + seg.x1,
			body.rect.y0 + cb.y0 + seg.y1,
		}
		if seg.link_idx == 0 {
			append(&l0_segs, sr)
		} else if seg.link_idx == 1 {
			append(&l1_segs, sr)
		}
	}
	testing.expectf(t, len(l0_segs) >= 2, "expected long link to wrap into >= 2 segments, got %d", len(l0_segs))
	testing.expect(t, len(l1_segs) >= 1, "mailto link must have >= 1 segment")
	if len(l0_segs) < 2 || len(l1_segs) < 1 do return

	seg0_x := (l0_segs[0].x0 + l0_segs[0].x1) * 0.5
	seg0_y := (l0_segs[0].y0 + l0_segs[0].y1) * 0.5
	seg1_x := (l0_segs[1].x0 + l0_segs[1].x1) * 0.5
	seg1_y := (l0_segs[1].y0 + l0_segs[1].y1) * 0.5
	l1_x := (l1_segs[0].x0 + l1_segs[0].x1) * 0.5
	l1_y := (l1_segs[0].y0 + l1_segs[0].y1) * 0.5

	// 1. Hovering segment 0 sets Pointer cursor AND draws underline rects on BOTH wrapped segments
	s5b_pointer(v, 0, 0, seg0_x, seg0_y, 5.1)
	testing.expect_value(t, hs.last_cursor, c.int32_t(Cursor_Kind.Pointer))
	underline_hits := 0
	for cmd in v.shell.draw_list.cmds {
		if cmd.kind != .Quad do continue
		if abs(ui.rect_h(cmd.quad.rect) - 1.0) < 0.05 &&
		   abs(cmd.quad.colors[0].r - v.shell.theme.accent_color.r) < 0.01 &&
		   abs(cmd.quad.colors[0].b - v.shell.theme.accent_color.b) < 0.01 {
			underline_hits += 1
		}
	}
	testing.expectf(t, underline_hits >= len(l0_segs), "hovering segment 0 must underline all %d wrapped segments, got %d", len(l0_segs), underline_hits)

	// 2. Click segment 0 directly -> opens ONCE!
	s5b_pointer(v, 1, 1, seg0_x, seg0_y, 5.2)
	s5b_pointer(v, 2, 1, seg0_x, seg0_y, 5.21)
	testing.expect_value(t, len(hs.open_externals), 1)
	if len(hs.open_externals) >= 1 {
		testing.expect_value(t, hs.open_externals[0], "https://example.com/%E6%96%87%E6%A1%A3/guide?a=1&b=2")
	}

	// 2b. D7: Press on segment 0, drag (> 3dp) to segment 1 of the SAME wrapped link -> selects text, MUST NOT open!
	s5b_pointer(v, 1, 1, seg0_x, seg0_y, 5.22)
	s5b_pointer(v, 0, 0, seg1_x, seg1_y, 5.23)
	s5b_pointer(v, 2, 1, seg1_x, seg1_y, 5.24)
	testing.expect_value(t, len(hs.open_externals), 1)
	testing.expect(t, v.shell.selection.active, "D7: dragging across a link must select text instead of opening it")

	// 3. Click segment 1 directly -> opens ONCE!
	s5b_pointer(v, 1, 1, seg1_x, seg1_y, 5.3)
	s5b_pointer(v, 2, 1, seg1_x, seg1_y, 5.31)
	testing.expect_value(t, len(hs.open_externals), 2)

	// 4. Press on link 0, drag away into empty space, release -> MUST NOT OPEN!
	s5b_pointer(v, 1, 1, seg0_x, seg0_y, 5.4)
	s5b_pointer(v, 0, 0, 10.0, 10.0, 5.41)
	s5b_pointer(v, 2, 1, 10.0, 10.0, 5.42)
	testing.expect_value(t, len(hs.open_externals), 2)

	// 5. Press on link 0, drag to link 1 (DIFFERENT link), release -> MUST NOT OPEN!
	s5b_pointer(v, 0, 0, seg0_x, seg0_y, 5.5)
	s5b_pointer(v, 1, 1, seg0_x, seg0_y, 5.51)
	s5b_pointer(v, 0, 0, l1_x, l1_y, 5.52)
	s5b_pointer(v, 2, 1, l1_x, l1_y, 5.53)
	testing.expect_value(t, len(hs.open_externals), 2)

	// 6. Click mailto link -> opens ONCE!
	s5b_pointer(v, 1, 1, l1_x, l1_y, 5.6)
	s5b_pointer(v, 2, 1, l1_x, l1_y, 5.61)
	testing.expect_value(t, len(hs.open_externals), 3)
	if len(hs.open_externals) >= 3 {
		testing.expect_value(t, hs.open_externals[2], "mailto:hi@example.com")
	}

	// 7. Accessibility tree: safe links exposed as `.Button` named by link text; dangerous links NOT exposed;
	//    invoking a11y `.Press` opens the URL ONCE!
	needed := view_a11y_snapshot(v, nil, 0)
	buf := make([]u8, int(needed), context.temp_allocator)
	_ = view_a11y_snapshot(v, raw_data(buf), needed)
	parsed, perr := json.parse_string(string(buf))
	testing.expect_value(t, perr, json.Error.None)
	if perr == .None {
		defer json.destroy_value(parsed)
		root_obj := parsed.(json.Object)
		nodes := root_obj["nodes"].(json.Array)
		mailto_node_id: u64 = 0
		found_evil_btn := false
		for nv in nodes {
			no := nv.(json.Object)
			name_s := no["name"].(json.String)
			role_s := no["role"].(json.String)
			if name_s == "email us" && role_s == "button" {
				if id_i, ok_i := no["id"].(json.Integer); ok_i {
					mailto_node_id = u64(id_i)
				} else if id_f, ok_f := no["id"].(json.Float); ok_f {
					mailto_node_id = u64(id_f)
				}
			}
			if (name_s == "evil" || name_s == "local" || name_s == "frag") && role_s == "button" {
				found_evil_btn = true
			}
		}
		testing.expect(t, mailto_node_id != 0, "safe link must appear as button in a11y tree")
		testing.expect(t, !found_evil_btn, "unsafe/local links must NOT appear as buttons in a11y tree")

		if mailto_node_id != 0 {
			view_a11y_action(v, mailto_node_id, c.int32_t(a11y.Action_Kind.Press))
			_ = view_render_frame(v, 5.7)
			testing.expect_value(t, len(hs.open_externals), 4)
			if len(hs.open_externals) >= 4 {
				testing.expect_value(t, hs.open_externals[3], "mailto:hi@example.com")
			}
		}
	}
}
