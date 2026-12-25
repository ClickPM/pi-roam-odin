package pi_odin_ui

import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import ime "../ime"
import proto "../proto"

// S6-C File Mentions (`@path`):
// - Per-session remembered `{label, machine, path}` registry (max 100, FIFO eviction, latest wins per label)
// - Single shared matcher (`mention_find_matches`) used by BOTH editor highlighting and `transcript.send`
// - Non-blocking `@` / `＠` search popup anchored above the Composer, styled to match `Dropdown_State`

MENTIONS_MAX                 :: 100
MENTION_SEARCH_QUERY_MAX_U16 :: 200
MENTION_POPUP_ROW_H_DP       :: DROPDOWN_OPTION_H_DP
MENTION_POPUP_MIN_ROWS       :: 3
MENTION_POPUP_MAX_ROWS       :: 8
MENTION_POPUP_GAP_DP         :: f32(6.0)

Session_Mention :: struct {
	label:   string, // owned
	machine: string, // owned
	path:    string, // owned
}

Session_Mentions :: struct {
	items:   [dynamic]Session_Mention,
	version: u64,
}

Mention_Span :: struct {
	start: int, // byte offset in display/source text
	end:   int, // byte offset right after label
}

Mention_Match :: struct {
	byte_start: int, // byte offset of '@'
	byte_end:   int, // byte offset right after label
	item_idx:   int, // index into Session_Mentions.items
}

Mention_Highlight_Cache :: struct {
	valid:            bool,
	buf_version:      u64,
	session_id:       string, // owned
	mentions_version: u64,
	matches:          [dynamic]Mention_Match,
	spans:            [dynamic]Mention_Span,
	// Incremented ONLY when matches actually recompute (0 on idle frames).
	recompute_count:  u64,
}

Mention_Trigger :: struct {
	active:        bool,
	trigger_start: int,    // byte offset of '@' or '＠'
	query_start:   int,    // byte offset immediately after '@' or '＠'
	trigger_end:   int,    // byte offset of cursor
	query:         string, // slice into source text
}

Mention_Sync_Reason :: enum u8 {
	Sync_Only = 0, // programmatic / per-frame sync (layout, put-back, draft switch, pre-key, IME compose); only updates or closes an open popup
	User_Edit,     // user cursor move, click, paste, delete, cut, undo/redo, Shift+Enter; may open popup (subject to D3 & E2)
	Typing_Commit, // user typed text or committed IME text; may open popup inside/after recognized mention (subject to E2)
	Force_Open,    // `@` button (clears dismissed trigger and opens popup)
}

Mention_Popup_State :: struct {
	open:                    bool,
	open_time_s:             f64,
	trigger_start:           int,
	trigger_end:             int,
	has_dismissed_trigger:   bool,
	dismissed_trigger_start: int,

	// D1: Unified sync snapshot ("content version + cursor + selection + session + eligibility + IME")
	// so idle frames do O(1) zero work and any path modifying Composer re-syncs automatically.
	sync_valid:              bool,
	synced_buf_version:      u64,
	synced_cursor:           int,
	synced_anchor:           int,
	synced_session_id:       string, // owned
	synced_eligible:         bool,
	synced_composing:        bool,

	session_id:              string, // owned
	latest_call_id:          string, // owned
	last_query:              string, // owned
	has_sent_query:          bool,

	loading:                 bool,
	has_ever_loaded:         bool,
	partial:                 bool,
	error_msg:               string, // owned
	pending_pick_on_load:    bool,

	items:                   [dynamic]proto.File_Search_Item, // strings owned
	highlighted_idx:         int,
	scroll_to_idx:           int,

	rect:                    Rect,
	panel_box:               ^UI_Box,
}

// ============================================================================
// Lifecycle & Ownership
// ============================================================================

@(private)
session_mention_free :: proc(m: ^Session_Mention) {
	if len(m.label) > 0 {
		delete(m.label)
		m.label = ""
	}
	if len(m.machine) > 0 {
		delete(m.machine)
		m.machine = ""
	}
	if len(m.path) > 0 {
		delete(m.path)
		m.path = ""
	}
}

session_mentions_destroy :: proc(sm: ^Session_Mentions) {
	for &m in sm.items {
		session_mention_free(&m)
	}
	delete(sm.items)
	sm^ = {}
}

// Remembers `{label, machine, path}` for a session: latest choice wins for the same label,
// capped at `MENTIONS_MAX` (100) by evicting the oldest entry.
session_mentions_remember :: proc(sm: ^Session_Mentions, label, machine, path: string) {
	if len(label) == 0 || len(machine) == 0 || len(path) == 0 do return
	for i := 0; i < len(sm.items); i += 1 {
		if sm.items[i].label == label {
			session_mention_free(&sm.items[i])
			ordered_remove(&sm.items, i)
			break
		}
	}
	for len(sm.items) >= MENTIONS_MAX {
		session_mention_free(&sm.items[0])
		ordered_remove(&sm.items, 0)
	}
	append(&sm.items, Session_Mention{
		label   = strings.clone(label),
		machine = strings.clone(machine),
		path    = strings.clone(path),
	})
	sm.version += 1
}

mention_highlight_cache_destroy :: proc(c: ^Mention_Highlight_Cache) {
	if len(c.session_id) > 0 {
		delete(c.session_id)
		c.session_id = ""
	}
	delete(c.matches)
	delete(c.spans)
	c^ = {}
}

mention_popup_clear_items :: proc(p: ^Mention_Popup_State) {
	for &it in p.items {
		if len(it.label) > 0 do delete(it.label)
		if len(it.machine) > 0 do delete(it.machine)
		if len(it.path) > 0 do delete(it.path)
	}
	clear(&p.items)
}

mention_popup_set_items :: proc(p: ^Mention_Popup_State, items: []proto.File_Search_Item) {
	mention_popup_clear_items(p)
	for it in items {
		append(&p.items, proto.File_Search_Item{
			label   = strings.clone(it.label),
			machine = strings.clone(it.machine),
			path    = strings.clone(it.path),
			is_dir  = it.is_dir,
		})
	}
}

mention_popup_close :: proc(p: ^Mention_Popup_State, dismiss_trigger: bool = false) {
	if dismiss_trigger && p.open {
		p.has_dismissed_trigger = true
		p.dismissed_trigger_start = p.trigger_start
	}
	p.open = false
	p.loading = false
	p.has_ever_loaded = false
	p.partial = false
	p.pending_pick_on_load = false
	p.has_sent_query = false
	p.highlighted_idx = -1
	p.scroll_to_idx = -1
	p.rect = {}
	p.panel_box = nil
	if len(p.session_id) > 0 {
		delete(p.session_id)
		p.session_id = ""
	}
	if len(p.latest_call_id) > 0 {
		delete(p.latest_call_id)
		p.latest_call_id = ""
	}
	if len(p.last_query) > 0 {
		delete(p.last_query)
		p.last_query = ""
	}
	if len(p.error_msg) > 0 {
		delete(p.error_msg)
		p.error_msg = ""
	}
	mention_popup_clear_items(p)
}

mention_popup_destroy :: proc(p: ^Mention_Popup_State) {
	mention_popup_close(p, dismiss_trigger = false)
	if len(p.synced_session_id) > 0 {
		delete(p.synced_session_id)
		p.synced_session_id = ""
	}
	delete(p.items)
	p^ = {}
}

// ============================================================================
// Boundary & Trigger Matching (aligned with Elanor `composer/editor/match.js`)
// ============================================================================

@(private)
is_ascii_alnum :: #force_inline proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9')
}

@(private)
mention_rune_is_emoji :: proc(r: rune) -> bool {
	if (r >= 0x1F000 && r <= 0x1FAFF) || // Mahjong, Playing Cards, Misc Pictographs, Emoticons, Transport, Symbols
	   (r >= 0x2600 && r <= 0x27BF) ||   // Misc Symbols & Dingbats
	   (r >= 0x2300 && r <= 0x23FF) ||   // Misc Technical (watch, hourglass, etc.)
	   (r >= 0x2B00 && r <= 0x2BFF) ||   // Misc Symbols and Arrows
	   (r >= 0x1F3FB && r <= 0x1F3FF) || // Emoji Modifiers (skin tones)
	   (r >= 0x1F1E6 && r <= 0x1F1FF) || // Regional Indicator Symbols (flags)
	   r == 0x20E3 ||                    // Combining Enclosing Keycap
	   (r >= 0xE0020 && r <= 0xE007F) {  // Tag characters
		return true
	}
	switch r {
	case 0x00A9, 0x00AE, 0x203C, 0x2049, 0x2122, 0x2139, 0x2194..=0x2199, 0x21A9, 0x21AA, 0x24C2, 0x25AA, 0x25AB, 0x25B6, 0x25C0, 0x25FB..=0x25FE, 0x3030, 0x303D, 0x3297, 0x3299:
		return true
	}
	return false
}

@(private)
mention_rune_is_unspaced_script :: proc(r: rune) -> bool {
	return (r >= 0x4E00 && r <= 0x9FFF) ||   // CJK Unified Ideographs
	       (r >= 0x3400 && r <= 0x4DBF) ||   // CJK Extension A
	       (r >= 0x20000 && r <= 0x323AF) || // CJK Extensions B–I
	       (r >= 0xF900 && r <= 0xFAFF) ||   // CJK Compatibility Ideographs
	       (r >= 0x3000 && r <= 0x303F) ||   // CJK Symbols & Punctuation (。、「」々 etc.)
	       (r >= 0x3040 && r <= 0x309F) ||   // Hiragana
	       (r >= 0x30A0 && r <= 0x30FF) ||   // Katakana (incl. ー)
	       (r >= 0x31F0 && r <= 0x31FF) ||   // Katakana Phonetic Extensions
	       (r >= 0x3100 && r <= 0x312F) ||   // Bopomofo
	       (r >= 0x31A0 && r <= 0x31BF) ||   // Bopomofo Extended
	       (r >= 0xFF01 && r <= 0xFF9F)      // Fullwidth forms & Halfwidth Katakana/punctuation
}

@(private)
mention_rune_is_word_start :: proc(r: rune) -> bool {
	if unicode.is_white_space(r) do return true
	switch r {
	// ASCII punctuation in WORD_START: Ps, quotes, backtick, < , ; ! ?
	case '(', '[', '{', '"', '\'', '`', '<', ',', ';', '!', '?':
		return true
	// Unicode opening brackets (Ps) & initial quotes (Pi)
	case 0x00AB, 0x2018, 0x201B, 0x201C, 0x201F, 0x2039,
	     0x2045, 0x207D, 0x208D, 0x2308, 0x230A, 0x2329,
	     0x2768..=0x2775, 0x27C5, 0x27E6, 0x27E8, 0x27EA, 0x27EC, 0x27EE,
	     0x2983, 0x2985, 0x2987, 0x2989, 0x298B, 0x298D, 0x298F, 0x2991, 0x2993, 0x2995, 0x2997,
	     0x29D8, 0x29DA, 0x29FC, 0x2E22, 0x2E24, 0x2E26, 0x2E28, 0x2E42,
	     0x3008, 0x300A, 0x300C, 0x300E, 0x3010, 0x3014, 0x3016, 0x3018, 0x301A, 0x301D,
	     0xFD3E, 0xFE17, 0xFE35, 0xFE37, 0xFE39, 0xFE3B, 0xFE3D, 0xFE3F, 0xFE41, 0xFE43, 0xFE47,
	     0xFE59, 0xFE5B, 0xFE5D, 0xFF08, 0xFF3B, 0xFF5B, 0xFF5F, 0xFF62:
		return true
	}
	return mention_rune_is_emoji(r) || mention_rune_is_unspaced_script(r)
}

// Checks whether the rune immediately preceding `at_byte` satisfies Elanor's `WORD_START`
// (skipping variation selectors U+FE0E/U+FE0F just like `pointBefore` in `match.js`).
mention_is_word_start_before :: proc(text: string, at_byte: int) -> bool {
	if at_byte <= 0 do return true
	end := min(at_byte, len(text))
	r, rlen := utf8.decode_last_rune_in_string(text[:end])
	if rlen <= 0 do return true
	if r == 0xFE0E || r == 0xFE0F {
		end -= rlen
		if end <= 0 do return true
		r, rlen = utf8.decode_last_rune_in_string(text[:end])
		if rlen <= 0 do return true
	}
	return mention_rune_is_word_start(r)
}

// Exact `WORD_END` from Elanor `composer/editor/match.js`: ends an active `@query`.
mention_rune_is_word_end :: proc(r: rune) -> bool {
	if unicode.is_white_space(r) do return true
	switch r {
	case ',', ';', ':', '!', '?', '"',
	     '、', '。', '，', '．', '！', '？', '：', '；', '｡', '､',
	     '」', '』', '）', '】', '〕', '〉', '》', '｣', '］', '｝', '〗', '〙', '〛':
		return true
	}
	return false
}

// Exact `endsQuery` from Elanor `composer/editor/match.js`: an unmatched ASCII closing bracket ends the query,
// while balanced pairs like `app/(marketing)/page.tsx` stay one query.
@(private)
mention_query_has_unmatched_closer :: proc(query: string) -> bool {
	open: [3]int
	for i := 0; i < len(query); i += 1 {
		switch query[i] {
		case '(': open[0] += 1
		case '[': open[1] += 1
		case '{': open[2] += 1
		case ')':
			if open[0] == 0 do return true
			open[0] -= 1
		case ']':
			if open[1] == 0 do return true
			open[1] -= 1
		case '}':
			if open[2] == 0 do return true
			open[2] -= 1
		}
	}
	return false
}

// C5 end boundary after `@label`:
// Not followed by ASCII letter/digit/`_`/`-`/`/`/`\`, nor by `.` followed by a letter/digit.
mention_is_valid_end_after :: proc(text: string, end_byte: int) -> bool {
	if end_byte >= len(text) do return true
	c := text[end_byte]
	if is_ascii_alnum(c) || c == '_' || c == '-' || c == '/' || c == '\\' {
		return false
	}
	if c == '.' && end_byte + 1 < len(text) {
		r, rlen := utf8.decode_rune_in_string(text[end_byte + 1:])
		if rlen > 0 && (unicode.is_letter(r) || unicode.is_digit(r)) {
			return false
		}
	}
	return true
}

// Single shared matching procedure used by BOTH editor highlighting and `transcript.send` (S6-C C5).
// Returns at most `MENTIONS_MAX` (100) non-overlapping matches in ascending byte order (longest label wins).
mention_find_matches :: proc(text: string, items: []Session_Mention, out: ^[dynamic]Mention_Match) {
	clear(out)
	if len(text) == 0 || len(items) == 0 do return

	i := 0
	for i < len(text) {
		if text[i] == '@' && mention_is_word_start_before(text, i) {
			best_idx := -1
			best_len := 0
			for item, idx in items {
				ll := len(item.label)
				if ll <= best_len do continue
				end_byte := i + 1 + ll
				if end_byte > len(text) do continue
				if text[i + 1 : end_byte] != item.label do continue
				if !mention_is_valid_end_after(text, end_byte) do continue
				best_idx = idx
				best_len = ll
			}
			if best_idx >= 0 {
				end_byte := i + 1 + best_len
				append(out, Mention_Match{
					byte_start = i,
					byte_end   = end_byte,
					item_idx   = best_idx,
				})
				i = end_byte
				if len(out) >= MENTIONS_MAX {
					break
				}
				continue
			}
		}
		i += 1
	}
}

// Converts a byte offset in `text` to its UTF-16 code-unit offset (protocol §2.7 `mentions[].at`).
mention_utf16_offset :: proc(text: string, byte_off: int) -> int {
	end := clamp(byte_off, 0, len(text))
	return utf16_code_unit_len(text[:end])
}

// Syncs `cache` from `(text, buf_version, session_id, sm)`. Zero work on idle frames!
mention_highlight_cache_sync :: proc(
	cache: ^Mention_Highlight_Cache,
	text: string,
	buf_version: u64,
	session_id: string,
	sm: ^Session_Mentions,
) {
	sm_ver: u64 = sm != nil ? sm.version : 0
	if cache.valid &&
	   cache.buf_version == buf_version &&
	   cache.session_id == session_id &&
	   cache.mentions_version == sm_ver {
		return
	}

	if cache.session_id != session_id {
		if len(cache.session_id) > 0 do delete(cache.session_id)
		cache.session_id = len(session_id) > 0 ? strings.clone(session_id) : ""
	}
	cache.valid = true
	cache.buf_version = buf_version
	cache.mentions_version = sm_ver
	cache.recompute_count += 1

	clear(&cache.spans)
	if sm == nil || len(sm.items) == 0 || len(text) == 0 {
		clear(&cache.matches)
		return
	}

	mention_find_matches(text, sm.items[:], &cache.matches)
	for m in cache.matches {
		append(&cache.spans, Mention_Span{start = m.byte_start, end = m.byte_end})
	}
}

// Detects an active `@` or full-width `＠` trigger ending at `cursor_in` in `text` (S6-C C6).
mention_find_active_trigger :: proc(text: string, cursor_in: int) -> Mention_Trigger {
	cursor := clamp(cursor_in, 0, len(text))
	if cursor == 0 do return {}

	pos := cursor
	for pos > 0 {
		r, rlen := utf8.decode_last_rune_in_string(text[:pos])
		if rlen <= 0 do break
		rstart := pos - rlen
		if mention_rune_is_word_end(r) {
			break
		}
		if (r == '@' || r == 0xFF20) && mention_is_word_start_before(text, rstart) {
			query := text[pos:cursor]
			if mention_query_has_unmatched_closer(query) do return {}
			if utf16_code_unit_len(query) > MENTION_SEARCH_QUERY_MAX_U16 do return {}
			return Mention_Trigger{
				active        = true,
				trigger_start = rstart,
				query_start   = pos,
				trigger_end   = cursor,
				query         = query,
			}
		}
		pos = rstart
	}
	return {}
}

// Splits a relative mention label into filename (preserving trailing '/' for dirs) and parent directory.
mention_split_label :: proc(label: string) -> (name: string, dir: string) {
	if len(label) == 0 do return "", ""
	trimmed := label
	if strings.has_suffix(trimmed, "/") && len(trimmed) > 1 {
		trimmed = trimmed[:len(trimmed) - 1]
	}
	slash := strings.last_index_byte(trimmed, '/')
	if slash < 0 {
		return label, ""
	}
	return label[slash + 1:], trimmed[:slash]
}

// ============================================================================
// Non-Blocking Mention Popup UI (Dropdown visuals, anchored 6dp above Composer)
// ============================================================================

mention_popup_move_highlight :: proc(p: ^Mention_Popup_State, delta: int) -> bool {
	n := len(p.items)
	if n == 0 do return false
	cur := p.highlighted_idx
	if cur < 0 || cur >= n {
		cur = delta >= 0 ? 0 : n - 1
	} else {
		cur = (cur + delta) % n
		if cur < 0 do cur += n
	}
	p.highlighted_idx = cur
	p.scroll_to_idx = cur
	return true
}

mention_popup_compute_rect :: proc(anchor: Rect, top_limit_y: f32, item_count: int) -> (r: Rect, max_rows: int) {
	avail_above := anchor.y0 - MENTION_POPUP_GAP_DP - top_limit_y
	fit_rows := int(math.floor((avail_above - MENU_PADDING_DP * 2.0) / MENTION_POPUP_ROW_H_DP))
	max_rows = clamp(fit_rows, MENTION_POPUP_MIN_ROWS, MENTION_POPUP_MAX_ROWS)
	vis_rows := item_count > 0 ? min(item_count, max_rows) : 1
	h := f32(vis_rows) * MENTION_POPUP_ROW_H_DP + MENU_PADDING_DP * 2.0
	y1 := anchor.y0 - MENTION_POPUP_GAP_DP
	y0 := y1 - h
	if y0 < top_limit_y {
		y0 = top_limit_y
		y1 = y0 + h
	}
	return Rect{math.round(anchor.x0), math.round(y0), math.round(anchor.x1), math.round(y1)}, max_rows
}

mention_popup_build_ui :: proc(
	p: ^Mention_Popup_State,
	ctx: ^UI_Context,
	theme: ^Theme,
	i18n: ^I18n_State,
	anchor: Rect,
	top_limit_y: f32,
) -> (picked_idx: int) {
	picked_idx = -1
	p.panel_box = nil
	if !p.open || rect_is_empty(anchor) do return -1

	rect, max_rows := mention_popup_compute_rect(anchor, top_limit_y, len(p.items))
	p.rect = rect

	ui_push_layer(ctx, LAYER_DROPDOWN)
	defer ui_pop_layer(ctx)

	need_scroll := len(p.items) > max_rows
	panel := ui_make_box_s(ctx, "###UI__MentionPopup", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Listbox
	panel.aria.label = ui_frame_string(ctx, i18n_tr(i18n, .Composer_Mention_Suggestions))
	panel.float_pos = {rect.x0, rect.y0}
	panel.style.size = {ui_px(rect_w(rect), 1.0), ui_px(rect_h(rect), 1.0)}
	panel.style.direction = .Y
	panel.style.padding = {MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP, MENU_PADDING_DP}
	panel.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	panel.style.border_color = theme.divider_color
	panel.style.border_width = 1.0
	panel.style.shadow = UI_Shadow{
		offset      = {0, 4.0},
		blur_radius = 12.0,
		color       = Color{0, 0, 0, theme.is_dark ? 0.35 : 0.16},
	}
	ui_set_backdrop_blur(ctx, panel, theme.surface_color, MENU_BLUR_SIGMA_DP, MENU_GLASS_ALPHA)
	panel.first_time_touched = p.open_time_s
	_ = ui_popup_reveal(ctx, panel, {0.5, 1.0}, is_modal = false, duration_s = POPUP_REVEAL_DURATION_S)
	p.panel_box = panel

	ui_push_parent(ctx, panel)
	sc := ui_scroll_begin(ctx, "##mention_popup_scroll", {0, 0, need_scroll ? 10.0 : 0.0, 0}, 0)

	if len(p.items) > 0 {
		view_h := max(MENTION_POPUP_ROW_H_DP, rect_h(rect) - MENU_PADDING_DP * 2.0)
		total_h := f32(len(p.items)) * MENTION_POPUP_ROW_H_DP
		if p.scroll_to_idx >= 0 && p.scroll_to_idx < len(p.items) {
			target_y0 := f32(p.scroll_to_idx) * MENTION_POPUP_ROW_H_DP
			target_y1 := target_y0 + MENTION_POPUP_ROW_H_DP
			max_sy := max(0.0, total_h - view_h)
			cur_sy := sc.scroll_target.y
			if target_y0 < cur_sy {
				next_sy := clamp(target_y0, 0.0, max_sy)
				sc.scroll.y = next_sy
				sc.scroll_target.y = next_sy
			} else if target_y1 > cur_sy + view_h {
				next_sy := clamp(target_y1 - view_h, 0.0, max_sy)
				sc.scroll.y = next_sy
				sc.scroll_target.y = next_sy
			}
			p.scroll_to_idx = -1
		}

		for item, i in p.items {
			is_hi := i == p.highlighted_idx
			row := ui_make_box_f(ctx, {.Clickable, .Hoverable, .Draw_Background}, "##mention_opt_%d", i)
			row.role = .Option
			row.aria.label = ui_frame_string(ctx, item.label)
			row.aria.selected = is_hi
			row.style.size = {ui_pct(1.0, 0.0), ui_px(MENTION_POPUP_ROW_H_DP, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.padding = {6.0, 0, 6.0, 0}
			row.style.gap = 6.0
			row.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			row.style.cursor = .Pointer
			sig := ui_signal_from_box(ctx, row)
			if sig.hovered && ctx.mouse_moved_this_frame && i != p.highlighted_idx {
				p.highlighted_idx = i
				is_hi = true
			}
			row.style.background_color = is_hi ? color_with_alpha(theme.overlay_tint_color, 0.12) : Color{}
			if sig.clicked {
				picked_idx = i
			}

			ui_push_parent(ctx, row)
			ic := ui_make_box_f(ctx, {.No_Touchy}, "##mention_ic_%d", i)
			ic.style.size = {ui_px(14.0, 1.0), ui_px(14.0, 1.0)}
			ic.icon = item.is_dir ? .Folder : .File_Text
			ic.icon_size = 13.0
			ic.icon_color = theme.text_muted_color

			name, dir := mention_split_label(item.label)
			nlbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##mention_name_%d", i)
			nlbl.text = ui_frame_string(ctx, name)
			nlbl.style.size = {ui_text_sz(0, len(dir) > 0 ? 1.0 : 0.0), ui_px(20.0)}
			nlbl.style.max_size = {max(80.0, rect_w(rect) - 44.0), 20.0}
			nlbl.style.font = {size_dp = 11.5}
			nlbl.style.text_color = theme.text_color
			nlbl.style.text_align = .Center_Left

			if len(dir) > 0 {
				dlbl := ui_make_box_f(ctx, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##mention_dir_%d", i)
				dlbl.text = ui_frame_string(ctx, dir)
				dlbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
				dlbl.style.font = {size_dp = 10.5}
				dlbl.style.text_color = theme.text_muted_color
				dlbl.style.text_align = .Center_Left
			}
			ui_pop_parent(ctx) // row
		}
	} else {
		status_text: string
		status_col := theme.text_muted_color
		if p.loading {
			status_text = i18n_tr(i18n, .Composer_Mention_Searching)
		} else if len(p.error_msg) > 0 {
			status_text = p.error_msg
			status_col = theme.status_red
		} else if p.partial {
			status_text = i18n_tr(i18n, .Composer_Mention_Partial)
		} else {
			status_text = i18n_tr(i18n, .Composer_Mention_Nothing_Found)
		}

		srow := ui_make_box_s(ctx, "##mention_status_row", {.No_Touchy})
		srow.role = .Status
		srow.aria.label = ui_frame_string(ctx, status_text)
		srow.style.size = {ui_pct(1.0, 0.0), ui_px(MENTION_POPUP_ROW_H_DP, 1.0)}
		srow.style.direction = .X
		srow.style.align = {.Start, .Center}
		srow.style.padding = {6.0, 0, 6.0, 0}
		ui_push_parent(ctx, srow)

		slbl := ui_make_box_s(ctx, "##mention_status_lbl", {.Draw_Text, .Text_Truncate, .No_Touchy})
		slbl.text = ui_frame_string(ctx, status_text)
		slbl.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		slbl.style.font = {size_dp = 11.0}
		slbl.style.text_color = status_col
		slbl.style.text_align = .Center_Left
		ui_pop_parent(ctx)
	}

	ui_scroll_end(ctx)
	ui_pop_parent(ctx) // panel
	return picked_idx
}

// ============================================================================
// Shell Integration for Session Mentions & Search Popup (S6-C C5–C7)
// ============================================================================

shell_get_session_mentions :: proc(sh: ^Shell, session_id: string) -> ^Session_Mentions {
	if sh == nil || len(session_id) == 0 do return nil
	return &sh.session_mentions[session_id]
}

shell_remember_session_mention :: proc(sh: ^Shell, session_id, label, machine, path: string) {
	if sh == nil || len(session_id) == 0 || len(label) == 0 || len(machine) == 0 || len(path) == 0 do return
	sm, ok := &sh.session_mentions[session_id]
	if !ok {
		k := strings.clone(session_id)
		sh.session_mentions[k] = Session_Mentions{}
		sm = &sh.session_mentions[k]
	}
	session_mentions_remember(sm, label, machine, path)
}

@(private)
mention_popup_record_sync :: proc(
	p: ^Mention_Popup_State,
	sh: ^Shell,
	cur_sid: string,
	eligible: bool,
	composing: bool,
) {
	p.sync_valid = true
	p.synced_buf_version = sh.composer.version
	p.synced_cursor = sh.composer.cursor
	p.synced_anchor = sh.composer.anchor
	p.synced_eligible = eligible
	p.synced_composing = composing
	if p.synced_session_id != cur_sid {
		if len(p.synced_session_id) > 0 {
			delete(p.synced_session_id)
			p.synced_session_id = ""
		}
		if len(cur_sid) > 0 {
			p.synced_session_id = strings.clone(cur_sid)
		}
	}
}

// D3 & E2: Reuses `mention_find_matches` via `composer_mention_cache` (single source of truth)
// to classify how `cursor` relates to an already-recognized mention:
// - `in_or_at_end`: cursor is inside or immediately at the end of a recognized mention (D3)
// - `past_end`: this `@` (`trigger_start`) is already a recognized mention and cursor is past its end (E2)
@(private)
mention_trigger_match_relation :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	src: string,
	trigger_start: int,
	cursor: int,
) -> (in_or_at_end: bool, past_end: bool) {
	if sh == nil || store == nil || len(store.active_session_id) == 0 do return false, false
	sm := shell_get_session_mentions(sh, store.active_session_id)
	if sm == nil || len(sm.items) == 0 do return false, false
	mention_highlight_cache_sync(&sh.composer_mention_cache, src, sh.composer.version, store.active_session_id, sm)
	for m in sh.composer_mention_cache.matches {
		if m.byte_start == trigger_start {
			if cursor > m.byte_start && cursor <= m.byte_end {
				return true, false
			}
			if cursor > m.byte_end {
				return false, true
			}
		} else if cursor > m.byte_start && cursor <= m.byte_end {
			return true, false
		}
	}
	return false, false
}

shell_sync_mention_trigger :: proc(sh: ^Shell, store: ^proto.Stream_Store, reason: Mention_Sync_Reason = .Sync_Only) {
	if sh == nil do return
	p := &sh.mention_popup
	eligible := store != nil &&
		store.route_kind == .Coding_Session &&
		len(store.active_session_id) > 0 &&
		store.connected &&
		store.hello_valid &&
		shell_composer_visible(sh, store) &&
		sh.composer_focused &&
		!shell_has_blocking_overlay(sh, store)
	cur_sid := eligible ? store.active_session_id : ""
	composing := shell_is_ime_composing(sh)

	// D1: Single-place guard on (content version, cursor, anchor, eligibility, session, IME).
	// On idle frames nothing changed -> O(1) return, zero recomputation, zero dirty frames.
	// E1: Only `.Sync_Only` short-circuits on `!changed`, so a subsequent user action (e.g., click
	// at the current caret or `@` button) after a per-frame/pre-key sync can still open the popup.
	changed := !p.sync_valid ||
		p.synced_buf_version != sh.composer.version ||
		p.synced_cursor != sh.composer.cursor ||
		p.synced_anchor != sh.composer.anchor ||
		p.synced_eligible != eligible ||
		p.synced_composing != composing ||
		p.synced_session_id != cur_sid
	if reason == .Sync_Only && !changed {
		return
	}
	mention_popup_record_sync(p, sh, cur_sid, eligible, composing)

	if !eligible {
		if p.open {
			mention_popup_close(p, dismiss_trigger = false)
			sh.effects.dirty = true
		}
		if store == nil || store.route_kind != .Coding_Session || len(store.active_session_id) == 0 {
			p.has_dismissed_trigger = false
		}
		return
	}

	// Never search or open while IME composition is active (S6-C C6).
	// D5: Starting IME composition invalidates any pending Enter/Tab pick waiting for results.
	if composing {
		if p.pending_pick_on_load {
			p.pending_pick_on_load = false
			sh.effects.dirty = true
		}
		return
	}

	// D2: Any active selection in Composer must close the mention popup (including while dragging).
	if ime.text_buffer_has_selection(&sh.composer) {
		if p.open {
			mention_popup_close(p, dismiss_trigger = false)
			sh.effects.dirty = true
		}
		p.has_dismissed_trigger = false
		return
	}

	// E1: Close any popup belonging to a previous session before deciding whether this sync may open one.
	if p.open && p.session_id != store.active_session_id {
		mention_popup_close(p, dismiss_trigger = false)
		p.has_dismissed_trigger = false
		sh.effects.dirty = true
	}

	src := ime.text_buffer_string(&sh.composer)
	trig := mention_find_active_trigger(src, sh.composer.cursor)
	if !trig.active {
		p.has_dismissed_trigger = false
		if p.open {
			mention_popup_close(p, dismiss_trigger = false)
			sh.effects.dirty = true
		}
		return
	}

	if reason == .Force_Open {
		p.has_dismissed_trigger = false
	}
	if p.has_dismissed_trigger {
		if trig.trigger_start == p.dismissed_trigger_start {
			return
		}
		p.has_dismissed_trigger = false
	}

	// E1: Programmatic / per-frame sync may only update or close an already-open popup, never open one.
	if !p.open && reason == .Sync_Only {
		return
	}

	// D3 & E2: Only restrict *opening* the popup (already-open popups and `.Force_Open` behave as before).
	// - E2: If this `@` is already a recognized mention and cursor is past its end (e.g., `@src/a.md.`),
	//       do not open the popup even on typing; once further edits invalidate the mention (e.g., `@src/main.o`),
	//       `mention_find_matches` no longer matches it and the popup opens normally.
	// - D3: Cursor inside or immediately after a recognized mention only opens on typing / IME commit.
	if !p.open && reason != .Force_Open {
		in_or_at_end, past_end := mention_trigger_match_relation(sh, store, src, trig.trigger_start, sh.composer.cursor)
		if past_end {
			return
		}
		if reason == .User_Edit && in_or_at_end {
			return
		}
	}

	was_open := p.open
	same_session := was_open && p.session_id == store.active_session_id
	same_query := same_session && p.has_sent_query && p.last_query == trig.query

	if !was_open || !same_session {
		mention_popup_close(p, dismiss_trigger = false)
		p.open = true
		p.open_time_s = sh.last_now_s
		p.session_id = strings.clone(store.active_session_id)
		sh.effects.dirty = true
	}

	p.trigger_start = trig.trigger_start
	p.trigger_end = trig.trigger_end

	if !same_query {
		frame := proto.build_call_files_search(store, store.active_session_id, trig.query)
		emit_transport_msg(sh, frame)
		cid := proto.last_pending_call_id(store)
		if len(p.latest_call_id) > 0 do delete(p.latest_call_id)
		p.latest_call_id = len(cid) > 0 ? strings.clone(cid) : ""
		if len(p.last_query) > 0 do delete(p.last_query)
		p.last_query = len(trig.query) > 0 ? strings.clone(trig.query) : ""
		p.has_sent_query = true
		p.loading = true
		p.pending_pick_on_load = false
		if len(p.error_msg) > 0 {
			delete(p.error_msg)
			p.error_msg = ""
		}
		sh.effects.dirty = true
	}
}

// S6-C C7 / D6: `@` button inserts `@` (prepending a space if preceding char fails C5 boundary),
// keeps focus in Composer, and opens the search list immediately.
// D6: When caret is already immediately after a valid trigger `@` / `＠` with empty query, just reopens the list.
shell_trigger_mention_button :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	if sh == nil || store == nil do return
	if store.route_kind != .Coding_Session || len(store.active_session_id) == 0 do return
	if !store.connected || !store.hello_valid do return
	shell_blur_inbox_answer(sh)
	shell_sync_composer_draft(sh, store)
	shell_cancel_ime_composition(sh)
	sh.composer_focused = true
	sh.composer_restore_focus = false

	if !ime.text_buffer_has_selection(&sh.composer) {
		trig := mention_find_active_trigger(ime.text_buffer_string(&sh.composer), sh.composer.cursor)
		if trig.active && len(trig.query) == 0 {
			shell_sync_mention_trigger(sh, store, .Force_Open)
			sh.effects.dirty = true
			return
		}
	}

	src := ime.text_buffer_string(&sh.composer)
	lo, _ := ime.text_buffer_selection_range(&sh.composer)
	to_insert := "@"
	if lo > 0 && !mention_is_word_start_before(src, lo) {
		to_insert = " @"
	}
	ime.text_buffer_insert(&sh.composer, to_insert, .Atomic)
	sh.composer_editor.affinity = .Downstream
	sh.composer_editor.has_goal_x = false
	sh.composer_editor.reveal_caret_pending = true
	shell_sync_mention_trigger(sh, store, .Force_Open)
	sh.effects.dirty = true
}

// S6-C C6 / D1 / D4 / D5: Re-locates the active `@query` from live Composer text and replaces it with
// `@label` in one atomic undo step, remembering `{label, machine, path}` for this session.
shell_pick_mention_item :: proc(sh: ^Shell, store: ^proto.Stream_Store, idx: int) {
	if sh == nil || store == nil do return
	p := &sh.mention_popup
	if !p.open || idx < 0 || idx >= len(p.items) do return
	sid := store.active_session_id
	if store.route_kind != .Coding_Session || len(sid) == 0 || p.session_id != sid {
		mention_popup_close(p, dismiss_trigger = false)
		sh.effects.dirty = true
		return
	}

	// D1: Always re-locate `@` from live text & cursor; close without editing if selection exists,
	// no active trigger is found, or its query no longer matches the popup's query.
	if ime.text_buffer_has_selection(&sh.composer) {
		mention_popup_close(p, dismiss_trigger = false)
		mention_popup_record_sync(p, sh, sid, true, shell_is_ime_composing(sh))
		sh.effects.dirty = true
		return
	}
	src := ime.text_buffer_string(&sh.composer)
	trig := mention_find_active_trigger(src, sh.composer.cursor)
	if !trig.active || !p.has_sent_query || trig.query != p.last_query {
		mention_popup_close(p, dismiss_trigger = false)
		mention_popup_record_sync(p, sh, sid, true, shell_is_ime_composing(sh))
		sh.effects.dirty = true
		return
	}

	// D5: Cancel any active OS IME composition before replacing so uncommitted preedit is discarded.
	if shell_is_ime_composing(sh) {
		shell_cancel_ime_composition(sh)
	}

	item := p.items[idx]
	label := strings.clone(item.label, context.temp_allocator)
	machine := strings.clone(item.machine, context.temp_allocator)
	path := strings.clone(item.path, context.temp_allocator)
	shell_remember_session_mention(sh, sid, label, machine, path)

	trig_lo := trig.trigger_start
	trig_hi := trig.trigger_end

	// D4: If immediately followed by ASCII space or tab, skip adding a duplicate space and move
	// caret past that space/tab; if followed by newline or anything else, append a trailing space.
	advance_past_ws := trig_hi < len(src) && (src[trig_hi] == ' ' || src[trig_hi] == '\t')
	replacement := advance_past_ws ? fmt.tprintf("@%s", label) : fmt.tprintf("@%s ", label)
	_ = ime.text_buffer_replace_range(&sh.composer, trig_lo, trig_hi, replacement, .Atomic)
	if advance_past_ws {
		new_cursor := min(sh.composer.cursor + 1, len(sh.composer.data))
		ime.text_buffer_set_cursor(&sh.composer, new_cursor, false)
		if len(sh.composer.history.undo_stack) > 0 {
			top := &sh.composer.history.undo_stack[len(sh.composer.history.undo_stack) - 1]
			top.after_cursor = sh.composer.cursor
			top.after_anchor = sh.composer.anchor
		}
	}

	mention_popup_close(p, dismiss_trigger = false)
	p.has_dismissed_trigger = false
	sh.composer_focused = true
	sh.composer_restore_focus = false
	sh.composer_editor.affinity = .Downstream
	sh.composer_editor.has_goal_x = false
	sh.composer_editor.reveal_caret_pending = true
	mention_popup_record_sync(p, sh, sid, true, false)
	sh.effects.dirty = true
}

shell_handle_files_search_result :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id: string,
	call_session_id: string,
	files: []proto.File_Search_Item,
	partial: bool,
) {
	if sh == nil || store == nil do return
	p := &sh.mention_popup
	// Only accept results matching the latest callId for the currently active open popup & session.
	if !p.open || len(call_id) == 0 || call_id != p.latest_call_id {
		return
	}
	if store.route_kind != .Coding_Session || store.active_session_id != p.session_id ||
	   (len(call_session_id) > 0 && call_session_id != p.session_id) {
		return
	}

	p.loading = false
	p.has_ever_loaded = true
	p.partial = partial
	if len(p.error_msg) > 0 {
		delete(p.error_msg)
		p.error_msg = ""
	}
	mention_popup_set_items(p, files)
	p.highlighted_idx = len(p.items) > 0 ? 0 : -1
	p.scroll_to_idx = len(p.items) > 0 ? 0 : -1

	if p.pending_pick_on_load {
		p.pending_pick_on_load = false
		if !shell_is_ime_composing(sh) && len(p.items) > 0 {
			shell_pick_mention_item(sh, store, 0)
			return
		}
	}
	sh.effects.dirty = true
}

shell_handle_files_search_error :: proc(
	sh: ^Shell,
	store: ^proto.Stream_Store,
	call_id: string,
	call_session_id: string,
	error_code: string,
	error_msg: string,
) {
	if sh == nil || store == nil do return
	// Cancelled, stale, or wrong-session search errors are silently discarded with no toast.
	if error_code == "cancelled" do return
	p := &sh.mention_popup
	if !p.open || len(call_id) == 0 || call_id != p.latest_call_id {
		return
	}
	if store.route_kind != .Coding_Session || store.active_session_id != p.session_id ||
	   (len(call_session_id) > 0 && call_session_id != p.session_id) {
		return
	}

	p.loading = false
	p.has_ever_loaded = true
	p.partial = false
	p.pending_pick_on_load = false
	mention_popup_clear_items(p)
	p.highlighted_idx = -1
	p.scroll_to_idx = -1
	if len(p.error_msg) > 0 do delete(p.error_msg)
	msg := len(error_msg) > 0 ? error_msg : shell_tr(sh, .Common_Unavailable)
	p.error_msg = strings.clone(msg)
	sh.effects.dirty = true
}
