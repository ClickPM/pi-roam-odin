package pi_odin_ui

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"

// S5-B Markdown Engine:
// - B1: Linear-time, bounded-nesting CommonMark/GFM+CJK block & inline parser (zero third-party deps, zero text loss).
// - B2: Streaming open-end repair (`md_repair_open_end`) matching upstream `@earendil-works/elanor-markdown`.
// - B3/B4/B5/B6: Cached layout, incremental block reuse, viewport-virtualized rendering, code copy, and safe links.

MD_MAX_NESTING           :: 32
MD_MAX_INLINE_NESTING    :: 32
MD_MAX_INLINE_LENGTH     :: 100_000
MD_MAX_ADDRESS_LENGTH    :: 2_048
MD_MAX_HELD_LINK_TEXT    :: 200
MD_REPAIR_MAX_PASSES     :: 4
MD_MAX_TABLE_COLUMNS     :: 64
MD_MAX_TABLE_CELLS       :: 20_000

// ============================================================================
// B1 AST & Data Model
// ============================================================================

Md_Span :: struct {
	text:       string,
	bold:       bool,
	italic:     bool,
	strike:     bool,
	code:       bool,
	is_break:   bool,
	link_url:   string, // Normalized safe href (http/https/mailto), empty if not a link
	link_id:    u32,    // Unique within an entry's block so wrapped segments share hover/click identity
}

Md_Block_Kind :: enum u8 {
	Paragraph = 0,
	Heading,
	Code_Block,
	Block_Quote,
	List,
	Thematic_Break,
	Table,
}

Md_Table_Align :: enum u8 {
	None = 0,
	Left,
	Center,
	Right,
}

Md_Table_Cell :: struct {
	inlines: [dynamic]Md_Span,
}

Md_Table_Row :: struct {
	cells: [dynamic]Md_Table_Cell,
}

Md_List_Item :: struct {
	is_task:  bool,
	checked:  bool,
	children: [dynamic]Md_Block,
}

Md_Block :: struct {
	kind:             Md_Block_Kind,
	heading_level:    u8,     // 1..6 for .Heading
	ordered:          bool,   // for .List
	list_start:       int,    // starting number for ordered .List
	language:         string, // first word of info string for .Code_Block
	code:             string, // raw code text (no fences) for .Code_Block
	fence_closed:     bool,   // true if fenced code block had a closing fence (or is indented)
	is_indented_code: bool,   // true if .Code_Block came from 4-space indentation (can continue across blank lines)
	inlines:          [dynamic]Md_Span,
	children:         [dynamic]Md_Block,     // for .Block_Quote
	items:            [dynamic]Md_List_Item, // for .List
	table_aligns:     [dynamic]Md_Table_Align,
	table_head:       Md_Table_Row,
	table_rows:       [dynamic]Md_Table_Row,

	// Raw source range in normalized input for incremental B3 reuse
	raw_start:        u32,
	raw_end:          u32,
	ends_blank:       bool,
}

Md_Doc :: struct {
	blocks: [dynamic]Md_Block,
}

Md_Repaired_End :: struct {
	text: string,
	held: string,
}

md_span_destroy :: proc(sp: ^Md_Span, allocator := context.allocator) {
	if len(sp.text) > 0 do delete(sp.text, allocator)
	if len(sp.link_url) > 0 do delete(sp.link_url, allocator)
	sp^ = {}
}

md_table_row_destroy :: proc(row: ^Md_Table_Row, allocator := context.allocator) {
	for &cell in row.cells {
		for &sp in cell.inlines do md_span_destroy(&sp, allocator)
		delete(cell.inlines)
	}
	delete(row.cells)
	row^ = {}
}

md_block_destroy :: proc(b: ^Md_Block, allocator := context.allocator) {
	if len(b.language) > 0 do delete(b.language, allocator)
	if len(b.code) > 0 do delete(b.code, allocator)
	for &sp in b.inlines do md_span_destroy(&sp, allocator)
	delete(b.inlines)
	for &ch in b.children do md_block_destroy(&ch, allocator)
	delete(b.children)
	for &it in b.items {
		for &ch in it.children do md_block_destroy(&ch, allocator)
		delete(it.children)
	}
	delete(b.items)
	delete(b.table_aligns)
	md_table_row_destroy(&b.table_head, allocator)
	for &tr in b.table_rows do md_table_row_destroy(&tr, allocator)
	delete(b.table_rows)
	b^ = {}
}

md_doc_destroy :: proc(doc: ^Md_Doc, allocator := context.allocator) {
	for &b in doc.blocks do md_block_destroy(&b, allocator)
	delete(doc.blocks)
	doc^ = {}
}

md_repaired_destroy :: proc(r: ^Md_Repaired_End, allocator := context.allocator) {
	if len(r.text) > 0 do delete(r.text, allocator)
	if len(r.held) > 0 do delete(r.held, allocator)
	r^ = {}
}

// ============================================================================
// Safe Link Normalization (matches upstream `safety.js`)
// ============================================================================

@(private)
is_hex_digit :: #force_inline proc(b: u8) -> bool {
	return (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F')
}

@(private)
is_safe_url_unencoded_byte :: #force_inline proc(b: u8) -> bool {
	if (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') {
		return true
	}
	switch b {
	case ';', '/', '?', ':', '@', '&', '=', '+', '$', ',', '-', '_', '.', '!', '~', '*', '\'', '(', ')', '#':
		return true
	}
	return false
}

// Validates and percent-encodes `href` matching upstream `safety.js`:
// - Strips leading/trailing spaces and C0 controls (<= 0x20) and removes all \t, \n, \r;
// - Checks case-insensitive scheme is strictly `http`, `https`, or `mailto`;
// - Percent-encodes non-ASCII and unsafe ASCII bytes without double-encoding valid `%XX`.
md_safe_href :: proc(href: string, allocator := context.allocator) -> (safe: string, ok: bool) {
	if len(href) == 0 do return "", false

	// Trim leading/trailing <= 0x20
	s := 0
	e := len(href)
	for s < e && href[s] <= 0x20 do s += 1
	for e > s && href[e - 1] <= 0x20 do e -= 1
	if s >= e do return "", false

	// Strip embedded \t, \n, \r into temp buffer
	clean_b: strings.Builder
	strings.builder_init(&clean_b, 0, e - s, context.temp_allocator)
	for i := s; i < e; i += 1 {
		b := href[i]
		if b == '\t' || b == '\n' || b == '\r' do continue
		strings.write_byte(&clean_b, b)
	}
	addr := strings.to_string(clean_b)
	if len(addr) == 0 do return "", false

	// Parse scheme: ^[A-Za-z][A-Za-z0-9+.-]*:
	colon := -1
	if !((addr[0] >= 'A' && addr[0] <= 'Z') || (addr[0] >= 'a' && addr[0] <= 'z')) {
		return "", false
	}
	for i := 1; i < len(addr); i += 1 {
		b := addr[i]
		if b == ':' {
			colon = i
			break
		}
		is_scheme_ch := (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '+' || b == '.' || b == '-'
		if !is_scheme_ch do return "", false
	}
	if colon <= 0 do return "", false

	scheme := strings.to_lower(addr[:colon], context.temp_allocator)
	if scheme != "http" && scheme != "https" && scheme != "mailto" {
		return "", false
	}

	// Percent-encode while preserving valid `%XX` escapes
	hex_chars := "0123456789ABCDEF"
	out: strings.Builder
	strings.builder_init(&out, 0, len(addr) + 16, allocator)
	i := 0
	for i < len(addr) {
		b := addr[i]
		if b == '%' {
			if i + 2 < len(addr) && is_hex_digit(addr[i + 1]) && is_hex_digit(addr[i + 2]) {
				strings.write_string(&out, addr[i:i + 3])
				i += 3
				continue
			}
			strings.write_string(&out, "%25")
			i += 1
			continue
		}
		if b < 0x80 && is_safe_url_unencoded_byte(b) {
			strings.write_byte(&out, b)
			i += 1
			continue
		}
		if b < 0x80 {
			strings.write_byte(&out, '%')
			strings.write_byte(&out, hex_chars[b >> 4])
			strings.write_byte(&out, hex_chars[b & 0x0F])
			i += 1
			continue
		}
		// Multi-byte UTF-8 rune: validate via decode_rune so invalid bytes become %EF%BF%BD
		r, rlen := utf8.decode_rune_in_string(addr[i:])
		if r == utf8.RUNE_ERROR && rlen == 1 {
			strings.write_string(&out, "%EF%BF%BD")
			i += 1
			continue
		}
		for k := 0; k < rlen; k += 1 {
			ub := addr[i + k]
			strings.write_byte(&out, '%')
			strings.write_byte(&out, hex_chars[ub >> 4])
			strings.write_byte(&out, hex_chars[ub & 0x0F])
		}
		i += rlen
	}
	return strings.to_string(out), true
}

// ============================================================================
// Character Classification & Entities (CommonMark + CJK)
// ============================================================================

@(private)
md_normalize_line_breaks :: proc(src: string, allocator := context.temp_allocator) -> string {
	if strings.index_byte(src, '\r') < 0 {
		return src
	}
	b: strings.Builder
	strings.builder_init(&b, 0, len(src), allocator)
	for i := 0; i < len(src); i += 1 {
		if src[i] == '\r' {
			strings.write_byte(&b, '\n')
			if i + 1 < len(src) && src[i + 1] == '\n' {
				i += 1
			}
		} else {
			strings.write_byte(&b, src[i])
		}
	}
	return strings.to_string(b)
}

@(private)
md_is_ascii_punct :: #force_inline proc(r: rune) -> bool {
	if r < 0x21 || r > 0x7E do return false
	return (r >= '!' && r <= '/') || (r >= ':' && r <= '@') || (r >= '[' && r <= '`') || (r >= '{' && r <= '~')
}

@(private)
md_is_whitespace :: #force_inline proc(r: rune) -> bool {
	return r == ' ' || r == '\t' || r == '\n' || r == '\r' || r == '\f' || r == '\v' || r == 0x00A0 || r == 0x3000
}

@(private)
md_is_ascii_alpha :: #force_inline proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

@(private)
md_is_ascii_digit :: #force_inline proc(b: u8) -> bool {
	return b >= '0' && b <= '9'
}

@(private)
md_is_letter_or_digit :: proc(r: rune) -> bool {
	if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') do return true
	if r >= 0x00C0 && r <= 0x024F do return true // Latin extended
	if r >= 0x3040 && r <= 0x309F do return true // Hiragana
	if r >= 0x30A0 && r <= 0x30FF do return true // Katakana
	if r >= 0x3400 && r <= 0x9FFF do return true // CJK Unified Ideographs + Ext A
	if r >= 0xAC00 && r <= 0xD7AF do return true // Hangul
	if r >= 0xF900 && r <= 0xFAFF do return true // CJK Compatibility Ideographs
	if r >= 0x20000 && r <= 0x2FA1F do return true
	return false
}

// Matches upstream `cjk.js` `cjkPunctuation` plus full-width/CJK brackets & quotation marks.
@(private)
md_is_cjk_punct :: proc(r: rune) -> bool {
	if r >= 0x3001 && r <= 0x303F do return true // 、。〃々〆〇〈〉《》「」『』【】〒〓〔〕〖〗〘〙〚〛〜〝〞〟
	if r >= 0xFF01 && r <= 0xFF0F do return true // ！＂＃＄％＆＇（）＊＋，－．／
	if r >= 0xFF1A && r <= 0xFF20 do return true // ：；＜＝＞？＠
	if r >= 0xFF3B && r <= 0xFF40 do return true // ［＼］＾＿｀
	if r >= 0xFF5B && r <= 0xFF65 do return true // ｛｜｝～｟｠｡｢｣､･
	switch r {
	case '“', '”', '‘', '’', '…', '—', '–', '·', '•':
		return true
	}
	return false
}

@(private)
md_prev_rune :: proc(s: string, byte_idx: int) -> rune {
	if byte_idx <= 0 || byte_idx > len(s) do return 0
	r, _ := utf8.decode_last_rune_in_string(s[:byte_idx])
	return r
}

@(private)
md_next_rune :: proc(s: string, byte_idx: int) -> rune {
	if byte_idx < 0 || byte_idx >= len(s) do return 0
	r, _ := utf8.decode_rune_in_string(s[byte_idx:])
	return r
}

// Decodes HTML character reference starting at `s[pos] == '&'`.
// Supports `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`, common typographic entities,
// decimal `&#123;`, and hexadecimal `&#x1A;` / `&#X1a;`.
@(private)
md_decode_entity_at :: proc(s: string, pos: int) -> (decoded: string, consumed: int, ok: bool) {
	if pos >= len(s) || s[pos] != '&' do return "", 0, false
	semi := -1
	max_scan := min(len(s), pos + 34)
	for i := pos + 1; i < max_scan; i += 1 {
		b := s[i]
		if b == ';' {
			semi = i
			break
		}
		if b == '&' || b == ' ' || b == '\n' || b == '\t' || b == '<' {
			break
		}
	}
	if semi <= pos + 1 do return "", 0, false
	body := s[pos + 1:semi]
	total := semi - pos + 1

	if body[0] == '#' {
		if len(body) < 2 do return "", 0, false
		cp: u32 = 0
		if body[1] == 'x' || body[1] == 'X' {
			hex := body[2:]
			if len(hex) == 0 || len(hex) > 6 do return "", 0, false
			for j := 0; j < len(hex); j += 1 {
				b := hex[j]
				d: u32
				if b >= '0' && b <= '9' {
					d = u32(b - '0')
				} else if b >= 'a' && b <= 'f' {
					d = u32(b - 'a' + 10)
				} else if b >= 'A' && b <= 'F' {
					d = u32(b - 'A' + 10)
				} else {
					return "", 0, false
				}
				cp = (cp << 4) | d
			}
		} else {
			dec := body[1:]
			if len(dec) == 0 || len(dec) > 7 do return "", 0, false
			for j := 0; j < len(dec); j += 1 {
				b := dec[j]
				if b < '0' || b > '9' do return "", 0, false
				cp = cp * 10 + u32(b - '0')
			}
		}
		r: rune = utf8.RUNE_ERROR
		if cp != 0 && cp <= 0x10FFFF && (cp < 0xD800 || cp > 0xDFFF) {
			r = rune(cp)
		}
		buf, n := utf8.encode_rune(r)
		return strings.clone(string(buf[:n]), context.temp_allocator), total, true
	}

	switch body {
	case "amp":    return "&", total, true
	case "lt":     return "<", total, true
	case "gt":     return ">", total, true
	case "quot":   return "\"", total, true
	case "apos":   return "'", total, true
	case "nbsp":   return "\u00A0", total, true
	case "ndash":  return "–", total, true
	case "mdash":  return "—", total, true
	case "hellip": return "…", total, true
	case "copy":   return "©", total, true
	case "reg":    return "®", total, true
	case "trade":  return "™", total, true
	case "times":  return "×", total, true
	case "rarr":   return "→", total, true
	case "larr":   return "←", total, true
	case "laquo":  return "«", total, true
	case "raquo":  return "»", total, true
	case "lsquo":  return "‘", total, true
	case "rsquo":  return "’", total, true
	case "ldquo":  return "“", total, true
	case "rdquo":  return "”", total, true
	case "bull":   return "•", total, true
	case "middot": return "·", total, true
	}
	return "", 0, false
}

// Decodes backslash escapes and HTML entities in link destinations / info strings.
@(private)
md_unescape_string :: proc(src: string, allocator := context.temp_allocator) -> string {
	if strings.index_byte(src, '\\') < 0 && strings.index_byte(src, '&') < 0 {
		return src
	}
	b: strings.Builder
	strings.builder_init(&b, 0, len(src), allocator)
	i := 0
	for i < len(src) {
		if src[i] == '\\' && i + 1 < len(src) && md_is_ascii_punct(rune(src[i + 1])) {
			strings.write_byte(&b, src[i + 1])
			i += 2
			continue
		}
		if src[i] == '&' {
			if dec, cons, ok := md_decode_entity_at(src, i); ok {
				strings.write_string(&b, dec)
				i += cons
				continue
			}
		}
		strings.write_byte(&b, src[i])
		i += 1
	}
	return strings.to_string(b)
}

// ============================================================================
// B1 Block Parser
// ============================================================================

@(private)
Md_Line :: struct {
	start: int, // byte offset of line start in normalized text
	end:   int, // byte offset of '\n' (or len(src) if last line without '\n')
	next:  int, // byte offset of next line start (end + 1, or len(src))
}

@(private)
md_split_lines :: proc(src: string, allocator := context.temp_allocator) -> []Md_Line {
	lines := make([dynamic]Md_Line, 0, 16, allocator)
	if len(src) == 0 do return lines[:]
	pos := 0
	for pos < len(src) {
		rel := strings.index_byte(src[pos:], '\n')
		if rel < 0 {
			append(&lines, Md_Line{start = pos, end = len(src), next = len(src)})
			break
		}
		append(&lines, Md_Line{start = pos, end = pos + rel, next = pos + rel + 1})
		pos = pos + rel + 1
	}
	return lines[:]
}

// Returns leading visual column indent (tab -> next multiple of 4) and byte offset of first non-space/tab char.
@(private)
md_line_indent :: proc(line: string) -> (col: int, idx: int) {
	for idx < len(line) {
		b := line[idx]
		if b == ' ' {
			col += 1
			idx += 1
		} else if b == '\t' {
			col += 4 - (col % 4)
			idx += 1
		} else {
			break
		}
	}
	return col, idx
}

// Strips up to `cols` visual columns from the start of `line` (splitting tabs cleanly into spaces if partial).
@(private)
md_strip_indent_cols :: proc(line: string, cols: int, allocator := context.temp_allocator) -> string {
	if cols <= 0 || len(line) == 0 do return line
	col := 0
	i := 0
	for i < len(line) && col < cols {
		if line[i] == ' ' {
			col += 1
			i += 1
		} else if line[i] == '\t' {
			next_col := col + (4 - (col % 4))
			if next_col > cols {
				rem := next_col - cols
				b: strings.Builder
				strings.builder_init(&b, 0, rem + len(line) - i - 1, allocator)
				for _ in 0 ..< rem do strings.write_byte(&b, ' ')
				strings.write_string(&b, line[i + 1:])
				return strings.to_string(b)
			}
			col = next_col
			i += 1
		} else {
			break
		}
	}
	return line[i:]
}

@(private)
md_is_blank_line :: proc(line: string) -> bool {
	_, idx := md_line_indent(line)
	return idx >= len(line)
}

@(private)
md_is_thematic_break :: proc(line: string) -> bool {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) do return false
	ch := line[idx]
	if ch != '-' && ch != '*' && ch != '_' do return false
	count := 0
	for i := idx; i < len(line); i += 1 {
		b := line[i]
		if b == ch {
			count += 1
		} else if b != ' ' && b != '\t' {
			return false
		}
	}
	return count >= 3
}

@(private)
md_setext_underline_level :: proc(line: string) -> u8 {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) do return 0
	ch := line[idx]
	if ch != '=' && ch != '-' do return 0
	i := idx
	for i < len(line) && line[i] == ch do i += 1
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
	if i != len(line) do return 0
	return ch == '=' ? 1 : 2
}

@(private)
md_parse_atx_heading :: proc(line: string) -> (level: u8, content: string, ok: bool) {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) || line[idx] != '#' do return 0, "", false
	i := idx
	for i < len(line) && line[i] == '#' && (i - idx) < 7 do i += 1
	hashes := i - idx
	if hashes < 1 || hashes > 6 do return 0, "", false
	if i < len(line) && line[i] != ' ' && line[i] != '\t' do return 0, "", false

	rest := strings.trim(line[i:], " \t")
	// Strip optional closing sequence of `#` preceded by space/tab (or entire content is `#`)
	end := len(rest)
	for end > 0 && rest[end - 1] == '#' do end -= 1
	if end < len(rest) {
		if end == 0 {
			rest = ""
		} else if rest[end - 1] == ' ' || rest[end - 1] == '\t' {
			rest = strings.trim_right(rest[:end], " \t")
		}
	}
	return u8(hashes), rest, true
}

@(private)
md_parse_fence_open :: proc(line: string) -> (fence_char: u8, fence_len: int, indent: int, language: string, ok: bool) {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) do return 0, 0, 0, "", false
	ch := line[idx]
	if ch != '`' && ch != '~' do return 0, 0, 0, "", false
	i := idx
	for i < len(line) && line[i] == ch do i += 1
	flen := i - idx
	if flen < 3 do return 0, 0, 0, "", false
	info := line[i:]
	if ch == '`' && strings.index_byte(info, '`') >= 0 {
		return 0, 0, 0, "", false
	}
	trimmed := strings.trim(info, " \t")
	lang := trimmed
	for k := 0; k < len(trimmed); k += 1 {
		if trimmed[k] == ' ' || trimmed[k] == '\t' {
			lang = trimmed[:k]
			break
		}
	}
	return ch, flen, col, lang, true
}

@(private)
md_is_fence_close :: proc(line: string, fence_char: u8, min_len: int) -> bool {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) || line[idx] != fence_char do return false
	i := idx
	for i < len(line) && line[i] == fence_char do i += 1
	if (i - idx) < min_len do return false
	for i < len(line) {
		if line[i] != ' ' && line[i] != '\t' do return false
		i += 1
	}
	return true
}

@(private)
md_is_blockquote_line :: proc(line: string) -> (rest: string, ok: bool) {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) || line[idx] != '>' do return "", false
	after := idx + 1
	if after < len(line) {
		if line[after] == ' ' {
			after += 1
		} else if line[after] == '\t' {
			// A tab after `>` counts as 1 optional space plus 3 remaining spaces (or tab stop).
			rem_col := 4 - ((col + 1) % 4)
			if rem_col > 1 {
				b: strings.Builder
				strings.builder_init(&b, 0, (rem_col - 1) + len(line) - after - 1, context.temp_allocator)
				for _ in 0 ..< (rem_col - 1) do strings.write_byte(&b, ' ')
				strings.write_string(&b, line[after + 1:])
				return strings.to_string(b), true
			}
			after += 1
		}
	}
	return line[after:], true
}

@(private)
Md_List_Marker :: struct {
	ordered:     bool,
	delim:       u8,  // '-', '*', '+', '.', ')'
	start:       int,
	content_col: int, // column where item content begins
	rest:        string,
	empty_line:  bool,
}

@(private)
md_parse_list_marker :: proc(line: string) -> (m: Md_List_Marker, ok: bool) {
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) do return {}, false

	ch := line[idx]
	if ch == '-' || ch == '*' || ch == '+' {
		after := idx + 1
		if after < len(line) && line[after] != ' ' && line[after] != '\t' {
			return {}, false
		}
		m.ordered = false
		m.delim = ch
		m.start = 1
		// Compute content column
		after_col := col + 1
		if after >= len(line) {
			m.content_col = after_col + 1
			m.rest = ""
			m.empty_line = true
			return m, true
		}
		sp_col, sp_idx := md_line_indent(line[after:])
		if after + sp_idx >= len(line) {
			m.content_col = after_col + 1
			m.rest = ""
			m.empty_line = true
			return m, true
		}
		if sp_col >= 5 {
			// Indented code inside list item: only 1 column consumed as separator
			m.content_col = after_col + 1
			m.rest = md_strip_indent_cols(line[after:], 1)
		} else {
			m.content_col = after_col + sp_col
			m.rest = line[after + sp_idx:]
		}
		return m, true
	}

	if md_is_ascii_digit(ch) {
		i := idx
		num := 0
		digits := 0
		for i < len(line) && md_is_ascii_digit(line[i]) && digits < 9 {
			num = num * 10 + int(line[i] - '0')
			i += 1
			digits += 1
		}
		if digits == 0 || i >= len(line) do return {}, false
		delim := line[i]
		if delim != '.' && delim != ')' do return {}, false
		after := i + 1
		if after < len(line) && line[after] != ' ' && line[after] != '\t' {
			return {}, false
		}
		m.ordered = true
		m.delim = delim
		m.start = num
		after_col := col + digits + 1
		if after >= len(line) {
			m.content_col = after_col + 1
			m.rest = ""
			m.empty_line = true
			return m, true
		}
		sp_col, sp_idx := md_line_indent(line[after:])
		if after + sp_idx >= len(line) {
			m.content_col = after_col + 1
			m.rest = ""
			m.empty_line = true
			return m, true
		}
		if sp_col >= 5 {
			m.content_col = after_col + 1
			m.rest = md_strip_indent_cols(line[after:], 1)
		} else {
			m.content_col = after_col + sp_col
			m.rest = line[after + sp_idx:]
		}
		return m, true
	}

	return {}, false
}

// Parses Markdown into a tree of `Md_Block`s. Never depends on `UI_Context`.
// Guarantees linear time, nesting capped at `MD_MAX_NESTING`, UTF-8 safety, and zero text loss.
md_parse :: proc(source: string, allocator := context.allocator) -> Md_Doc {
	doc: Md_Doc
	if len(source) == 0 do return doc
	doc.blocks = make([dynamic]Md_Block, 0, 8, allocator)
	norm := md_normalize_line_breaks(source, context.temp_allocator)
	next_link_id: u32 = 1
	md_parse_blocks_into(norm, 0, &doc.blocks, &next_link_id, allocator)
	return doc
}

@(private)
md_make_literal_paragraph :: proc(raw: string, raw_start, raw_end: u32, ends_blank: bool, allocator: runtime.Allocator) -> Md_Block {
	blk := Md_Block{
		kind       = .Paragraph,
		raw_start  = raw_start,
		raw_end    = raw_end,
		ends_blank = ends_blank,
	}
	blk.inlines = make([dynamic]Md_Span, 0, 4, allocator)
	// Preserve line breaks inside literal fallback paragraphs so nothing runs together.
	pos := 0
	for pos < len(raw) {
		nl := strings.index_byte(raw[pos:], '\n')
		if nl < 0 {
			if len(raw[pos:]) > 0 {
				append(&blk.inlines, Md_Span{text = strings.clone(raw[pos:], allocator)})
			}
			break
		}
		if nl > 0 {
			append(&blk.inlines, Md_Span{text = strings.clone(raw[pos:pos + nl], allocator)})
		}
		append(&blk.inlines, Md_Span{is_break = true})
		pos = pos + nl + 1
	}
	return blk
}

// Parses a GFM table delimiter row (`^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$`).
// When `allow_plain_dashes == false` (standard table detection), rejects pure setext underlines
// like `---` / `--` / `-` that have neither `|` nor `:`.
@(private)
md_parse_table_delimiter_row :: proc(line: string, out_aligns: ^[dynamic]Md_Table_Align, allow_plain_dashes: bool = false) -> bool {
	if out_aligns != nil do clear(out_aligns)
	col, idx := md_line_indent(line)
	if col > 3 || idx >= len(line) do return false

	s := strings.trim_right(line[idx:], " \t")
	if len(s) == 0 do return false

	has_pipe := false
	has_colon := false
	if s[0] == '|' {
		has_pipe = true
		s = s[1:]
	}
	if len(s) > 0 && s[len(s) - 1] == '|' {
		has_pipe = true
		s = s[:len(s) - 1]
	}
	if len(s) == 0 do return false

	cols := 0
	pos := 0
	for {
		rel := strings.index_byte(s[pos:], '|')
		seg := rel >= 0 ? s[pos:pos + rel] : s[pos:]
		if rel >= 0 do has_pipe = true

		t := strings.trim(seg, " \t")
		if len(t) == 0 do return false

		left_c := false
		right_c := false
		ti := 0
		te := len(t)
		if t[ti] == ':' {
			left_c = true
			has_colon = true
			ti += 1
		}
		if te > ti && t[te - 1] == ':' {
			right_c = true
			has_colon = true
			te -= 1
		}
		if te <= ti do return false
		for k := ti; k < te; k += 1 {
			if t[k] != '-' do return false
		}

		cols += 1
		if cols > MD_MAX_TABLE_COLUMNS do return false

		if out_aligns != nil {
			al: Md_Table_Align = .None
			if left_c && right_c {
				al = .Center
			} else if left_c {
				al = .Left
			} else if right_c {
				al = .Right
			}
			append(out_aligns, al)
		}

		if rel < 0 do break
		pos = pos + rel + 1
	}

	if cols == 0 do return false
	if !allow_plain_dashes && !has_pipe && !has_colon {
		return false
	}
	return true
}

// Splits a GFM table row into cells matching upstream `marked`'s `splitCells`:
// - Unescaped `|` splits cells even inside inline code or bold;
// - `\|` (odd backslashes before `|`) produces a literal `|` inside the cell;
// - Strips one optional leading and one optional trailing pipe;
// - Trims spaces/tabs around each cell.
@(private)
md_split_table_cells :: proc(line: string, out_cells: ^[dynamic]string, allocator := context.temp_allocator) {
	clear(out_cells)
	s := strings.trim(line, " \t")
	if len(s) == 0 do return

	raw_parts := make([dynamic]string, 0, 8, context.temp_allocator)
	cur: strings.Builder
	strings.builder_init(&cur, 0, len(s), context.temp_allocator)

	started_with_pipe := false
	ended_with_pipe := false
	i := 0
	for i < len(s) {
		if s[i] == '|' {
			// Count consecutive backslashes immediately preceding this `|` in `s`
			bs := 0
			for i - 1 - bs >= 0 && s[i - 1 - bs] == '\\' do bs += 1
			if bs % 2 == 1 {
				// Escaped pipe: remove the single escaping backslash already written to `cur`
				if strings.builder_len(cur) > 0 {
					resize(&cur.buf, strings.builder_len(cur) - 1)
				}
				strings.write_byte(&cur, '|')
				i += 1
				continue
			}
			if i == 0 do started_with_pipe = true
			if i == len(s) - 1 do ended_with_pipe = true
			append(&raw_parts, strings.clone(strings.to_string(cur), context.temp_allocator))
			strings.builder_reset(&cur)
			i += 1
			continue
		}
		strings.write_byte(&cur, s[i])
		i += 1
	}
	append(&raw_parts, strings.clone(strings.to_string(cur), context.temp_allocator))

	lo := 0
	hi := len(raw_parts)
	if started_with_pipe && lo < hi do lo += 1
	if ended_with_pipe && hi > lo do hi -= 1

	for k := lo; k < hi; k += 1 {
		append(out_cells, strings.clone(strings.trim(raw_parts[k], " \t"), allocator))
	}
}

// Checks whether `(header_line, delim_line)` starts a valid GFM table (within column limits).
@(private)
md_can_start_table :: proc(header_line, delim_line: string, out_aligns: ^[dynamic]Md_Table_Align = nil, out_header_cells: ^[dynamic]string = nil) -> bool {
	if md_is_blank_line(header_line) do return false
	// Header row must not have 4+ spaces indent (that's an indented code block)
	if col, _ := md_line_indent(header_line); col >= 4 do return false
	tmp_aligns := make([dynamic]Md_Table_Align, 0, 8, context.temp_allocator)
	if !md_parse_table_delimiter_row(delim_line, &tmp_aligns, allow_plain_dashes = false) {
		return false
	}
	tmp_cells := make([dynamic]string, 0, 8, context.temp_allocator)
	md_split_table_cells(header_line, &tmp_cells, context.temp_allocator)
	if len(tmp_cells) == 0 || len(tmp_cells) != len(tmp_aligns) {
		return false
	}
	if out_aligns != nil {
		clear(out_aligns)
		for al in tmp_aligns do append(out_aligns, al)
	}
	if out_header_cells != nil {
		clear(out_header_cells)
		for c in tmp_cells do append(out_header_cells, c)
	}
	return true
}

@(private)
md_parse_table_row_inlines :: proc(
	raw_cells: []string,
	num_cols: int,
	next_link_id: ^u32,
	allocator: runtime.Allocator,
) -> Md_Table_Row {
	row := Md_Table_Row{
		cells = make([dynamic]Md_Table_Cell, num_cols, num_cols, allocator),
	}
	for c in 0 ..< num_cols {
		row.cells[c].inlines = make([dynamic]Md_Span, 0, 2, allocator)
		if c < len(raw_cells) && len(raw_cells[c]) > 0 {
			md_parse_inlines_into(raw_cells[c], 0, false, &row.cells[c].inlines, next_link_id, allocator)
		}
	}
	return row
}

@(private)
Md_Container_State :: struct {
	open_para:     bool,
	in_fence:      bool,
	f_ch:          u8,
	f_len:         int,
	in_table:      bool,
	table_qdepth:  int,
	has_prev_line: bool,
	prev_line:     string,
}

@(private)
md_container_track_line :: proc(line: string, st: ^Md_Container_State, track_tables: bool, qdepth: int = 0) {
	if st.in_fence {
		if md_is_fence_close(line, st.f_ch, st.f_len) {
			st.in_fence = false
		}
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	if md_is_blank_line(line) {
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	if qrest, ok_q := md_is_blockquote_line(line); ok_q {
		if track_tables && st.in_table && qdepth == st.table_qdepth {
			st.in_table = false
			st.has_prev_line = false
		}
		md_container_track_line(qrest, st, track_tables, qdepth + 1)
		return
	}
	if track_tables && st.in_table {
		col, _ := md_line_indent(line)
		if qdepth == st.table_qdepth && col < 4 && !md_line_starts_block(line, interrupt_para = true) {
			st.open_para = false
			st.has_prev_line = false
			return
		}
		st.in_table = false
		st.has_prev_line = false
	}
	if lm, ok_l := md_parse_list_marker(line); ok_l {
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		if !lm.empty_line {
			md_container_track_line(lm.rest, st, track_tables, qdepth)
		}
		return
	}
	if fc, fl, _, _, ok_f := md_parse_fence_open(line); ok_f {
		st.in_fence = true
		st.f_ch = fc
		st.f_len = fl
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	if !st.open_para {
		if col, _ := md_line_indent(line); col >= 4 {
			st.open_para = false
			st.in_table = false
			st.has_prev_line = false
			return
		}
	}
	if _, _, ok_h := md_parse_atx_heading(line); ok_h {
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	if track_tables && st.open_para && st.has_prev_line && md_can_start_table(st.prev_line, line) {
		st.in_table = true
		st.table_qdepth = qdepth
		st.open_para = false
		st.has_prev_line = false
		return
	}
	if md_is_thematic_break(line) {
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	if st.open_para && md_setext_underline_level(line) > 0 {
		st.open_para = false
		st.in_table = false
		st.has_prev_line = false
		return
	}
	st.open_para = true
	st.has_prev_line = true
	st.prev_line = line
}

@(private)
md_parse_blocks_into :: proc(
	src: string,
	depth: int,
	out: ^[dynamic]Md_Block,
	next_link_id: ^u32,
	allocator: runtime.Allocator,
	lazy_lines: []bool = nil,
) {
	if len(src) == 0 do return

	// Hard nesting limit (upstream `limits.js` `maxNesting = 32`): deeper structures show as literal text.
	if depth >= MD_MAX_NESTING {
		trimmed := strings.trim_right(src, "\n")
		if len(trimmed) > 0 {
			append(out, md_make_literal_paragraph(trimmed, 0, u32(len(src)), false, allocator))
		}
		return
	}

	lines := md_split_lines(src, context.temp_allocator)
	n := len(lines)
	i := 0
	leading_start := 0
	for i < n {
		// Skip leading blank lines (and attach trailing blank lines to previous block for B3 settlement).
		if md_is_blank_line(src[lines[i].start:lines[i].end]) {
			if len(out^) > 0 {
				last := &out^[len(out^) - 1]
				last.raw_end = u32(lines[i].next)
				last.ends_blank = true
			}
			i += 1
			continue
		}

		line_str := src[lines[i].start:lines[i].end]
		block_start := len(out^) == 0 ? leading_start : lines[i].start

		// 1. ATX Heading
		if lvl, hcontent, is_h := md_parse_atx_heading(line_str); is_h {
			blk := Md_Block{
				kind          = .Heading,
				heading_level = lvl,
				inlines       = make([dynamic]Md_Span, 0, 4, allocator),
				raw_start     = u32(block_start),
				raw_end       = u32(lines[i].next),
			}
			md_parse_inlines_into(hcontent, 0, false, &blk.inlines, next_link_id, allocator)
			append(out, blk)
			i += 1
			continue
		}

		// 2. Fenced Code Block
		if fch, flen, findent, flang, is_fence := md_parse_fence_open(line_str); is_fence {
			i += 1
			code_b: strings.Builder
			strings.builder_init(&code_b, 0, 128, context.temp_allocator)
			closed := false
			first_code_line := true
			last_end := lines[i - 1].next
			for i < n {
				cl := src[lines[i].start:lines[i].end]
				if md_is_fence_close(cl, fch, flen) {
					closed = true
					last_end = lines[i].next
					i += 1
					break
				}
				if !first_code_line {
					strings.write_byte(&code_b, '\n')
				}
				first_code_line = false
				strings.write_string(&code_b, md_strip_indent_cols(cl, findent))
				last_end = lines[i].next
				i += 1
			}
			code_str := strings.to_string(code_b)
			if !closed {
				for len(code_str) > 0 && code_str[len(code_str) - 1] == '\n' {
					code_str = code_str[:len(code_str) - 1]
				}
			}
			blk := Md_Block{
				kind         = .Code_Block,
				language     = len(flang) > 0 ? strings.clone(md_unescape_string(flang), allocator) : "",
				code         = strings.clone(code_str, allocator),
				fence_closed = closed,
				raw_start    = u32(block_start),
				raw_end      = u32(last_end),
			}
			append(out, blk)
			continue
		}

		// 3. Thematic Break (checked before list so `- - -` / `* * *` are thematic breaks)
		if md_is_thematic_break(line_str) {
			blk := Md_Block{
				kind      = .Thematic_Break,
				raw_start = u32(block_start),
				raw_end   = u32(lines[i].next),
			}
			append(out, blk)
			i += 1
			continue
		}

		// 4. Block Quote
		if qrest, is_q := md_is_blockquote_line(line_str); is_q {
			qb: strings.Builder
			strings.builder_init(&qb, 0, 128, context.temp_allocator)
			q_lazy := make([dynamic]bool, 0, 8, context.temp_allocator)
			strings.write_string(&qb, qrest)
			append(&q_lazy, false)
			last_end := lines[i].next
			q_st: Md_Container_State
			md_container_track_line(qrest, &q_st, track_tables = true)
			i += 1
			for i < n {
				nl := src[lines[i].start:lines[i].end]
				if r2, is_q2 := md_is_blockquote_line(nl); is_q2 {
					strings.write_byte(&qb, '\n')
					strings.write_string(&qb, r2)
					append(&q_lazy, false)
					md_container_track_line(r2, &q_st, track_tables = true)
					last_end = lines[i].next
					i += 1
					continue
				}
				// Lazy continuation line applies ONLY to an open paragraph inside the blockquote (never tables/fences).
				if q_st.open_para && !q_st.in_fence && !q_st.in_table && !md_is_blank_line(nl) && !md_line_starts_block(nl, interrupt_para = true, for_blockquote = true) {
					strings.write_byte(&qb, '\n')
					strings.write_string(&qb, nl)
					append(&q_lazy, true)
					q_st.has_prev_line = true
					q_st.prev_line = nl
					last_end = lines[i].next
					i += 1
					continue
				}
				break
			}
			blk := Md_Block{
				kind      = .Block_Quote,
				raw_start = u32(block_start),
				raw_end   = u32(last_end),
			}
			if depth + 1 >= MD_MAX_NESTING {
				// Past max nesting: preserve full raw quote source (markers included) as literal text.
				raw_slice := strings.trim_right(src[block_start:last_end], "\n")
				blk = md_make_literal_paragraph(raw_slice, u32(block_start), u32(last_end), false, allocator)
			} else {
				blk.children = make([dynamic]Md_Block, 0, 4, allocator)
				md_parse_blocks_into(strings.to_string(qb), depth + 1, &blk.children, next_link_id, allocator, q_lazy[:])
			}
			append(out, blk)
			continue
		}

		// 5. List (Unordered / Ordered / Task)
		if lm, is_list := md_parse_list_marker(line_str); is_list {
			blk := Md_Block{
				kind       = .List,
				ordered    = lm.ordered,
				list_start = lm.start,
				raw_start  = u32(block_start),
			}
			last_end := lines[i].next

			if depth + 1 >= MD_MAX_NESTING {
				// Collect list lines and emit verbatim as literal paragraph (zero loss, no stack overflow).
				end_i := i + 1
				for end_i < n {
					nl := src[lines[end_i].start:lines[end_i].end]
					if md_is_blank_line(nl) do break
					end_i += 1
				}
				last_end = lines[end_i - 1].next
				raw_slice := strings.trim_right(src[block_start:last_end], "\n")
				append(out, md_make_literal_paragraph(raw_slice, u32(block_start), u32(last_end), false, allocator))
				i = end_i
				continue
			}
			blk.items = make([dynamic]Md_List_Item, 0, 4, allocator)

			for i < n {
				cur_line := src[lines[i].start:lines[i].end]
				if md_is_thematic_break(cur_line) do break
				item_m, ok_m := md_parse_list_marker(cur_line)
				if !ok_m || item_m.ordered != lm.ordered || item_m.delim != lm.delim {
					break
				}

				ib: strings.Builder
				strings.builder_init(&ib, 0, 128, context.temp_allocator)
				i_lazy := make([dynamic]bool, 0, 8, context.temp_allocator)
				strings.write_string(&ib, item_m.rest)
				append(&i_lazy, false)
				item_end := lines[i].next
				i_st: Md_Container_State
				if !item_m.empty_line {
					md_container_track_line(item_m.rest, &i_st, track_tables = false)
				}
				i += 1

				for i < n {
					nl := src[lines[i].start:lines[i].end]
					if md_is_blank_line(nl) {
						// Look ahead to see if blank line is followed by indented continuation or another item of same list.
						j := i + 1
						for j < n && md_is_blank_line(src[lines[j].start:lines[j].end]) do j += 1
						if j >= n do break
						next_nonblank := src[lines[j].start:lines[j].end]
						ncol, _ := md_line_indent(next_nonblank)
						if ncol >= item_m.content_col {
							for k := i; k < j; k += 1 {
								strings.write_byte(&ib, '\n')
								append(&i_lazy, false)
								item_end = lines[k].next
							}
							i_st.open_para = false
							i_st.in_table = false
							i_st.has_prev_line = false
							i = j
							continue
						}
						// Blank line followed by next sibling item of same list -> end this item, let outer loop pick up sibling
						if !md_is_thematic_break(next_nonblank) {
							if sib_m, ok_sib := md_parse_list_marker(next_nonblank); ok_sib && sib_m.ordered == lm.ordered && sib_m.delim == lm.delim {
								item_end = lines[j - 1].next
								i = j
							}
						}
						break
					}

					ncol, _ := md_line_indent(nl)
					if ncol >= item_m.content_col {
						stripped := md_strip_indent_cols(nl, item_m.content_col)
						strings.write_byte(&ib, '\n')
						strings.write_string(&ib, stripped)
						append(&i_lazy, false)
						md_container_track_line(stripped, &i_st, track_tables = false)
						item_end = lines[i].next
						i += 1
						continue
					}

					// Any list marker starts a new sibling item or a new list (never a lazy continuation).
					if _, is_next_item := md_parse_list_marker(nl); is_next_item {
						break
					}

					// Lazy continuation line applies ONLY to an open paragraph inside the list item (not fences or headings).
					if i_st.open_para && !i_st.in_fence && !md_line_starts_block(nl, interrupt_para = true) {
						strings.write_byte(&ib, '\n')
						strings.write_string(&ib, nl)
						append(&i_lazy, true)
						i_st.has_prev_line = true
						i_st.prev_line = nl
						item_end = lines[i].next
						i += 1
						continue
					}
					break
				}

				last_end = item_end
				item_text := strings.to_string(ib)
				item := Md_List_Item{}

				// Task list marker detection at start of item (`[ ] `, `[x] `, `[X] `)
				if len(item_text) >= 3 && item_text[0] == '[' && (item_text[1] == ' ' || item_text[1] == 'x' || item_text[1] == 'X') && item_text[2] == ']' {
					if len(item_text) == 3 || item_text[3] == ' ' || item_text[3] == '\t' || item_text[3] == '\n' {
						item.is_task = true
						item.checked = item_text[1] == 'x' || item_text[1] == 'X'
						cut_at := 3
						if cut_at < len(item_text) && (item_text[cut_at] == ' ' || item_text[cut_at] == '\t') {
							cut_at += 1
						}
						item_text = item_text[cut_at:]
					}
				}

				item.children = make([dynamic]Md_Block, 0, 2, allocator)
				md_parse_blocks_into(item_text, depth + 1, &item.children, next_link_id, allocator, i_lazy[:])
				append(&blk.items, item)
			}

			blk.raw_end = u32(last_end)
			append(out, blk)
			continue
		}

		// 6. Indented Code Block (4+ columns, cannot interrupt a paragraph)
		if col, _ := md_line_indent(line_str); col >= 4 {
			cb: strings.Builder
			strings.builder_init(&cb, 0, 128, context.temp_allocator)
			last_nonblank_i := i
			j := i
			for j < n {
				cl := src[lines[j].start:lines[j].end]
				if md_is_blank_line(cl) {
					j += 1
					continue
				}
				c_col, _ := md_line_indent(cl)
				if c_col >= 4 {
					last_nonblank_i = j
					j += 1
					continue
				}
				break
			}
			for k := i; k <= last_nonblank_i; k += 1 {
				if k > i do strings.write_byte(&cb, '\n')
				cl := src[lines[k].start:lines[k].end]
				strings.write_string(&cb, md_strip_indent_cols(cl, 4))
			}
			blk := Md_Block{
				kind             = .Code_Block,
				code             = strings.clone(strings.to_string(cb), allocator),
				fence_closed     = true,
				is_indented_code = true,
				raw_start        = u32(block_start),
				raw_end          = u32(lines[last_nonblank_i].next),
			}
			append(out, blk)
			i = last_nonblank_i + 1
			continue
		}

		// 7. GFM Table (header row + delimiter row, up to 64 columns & 20,000 cells)
		if i + 1 < n {
			next_line_str := src[lines[i + 1].start:lines[i + 1].end]
			aligns_tmp := make([dynamic]Md_Table_Align, 0, 8, context.temp_allocator)
			hcells_tmp := make([dynamic]string, 0, 8, context.temp_allocator)
			if md_can_start_table(line_str, next_line_str, &aligns_tmp, &hcells_tmp) {
				num_cols := len(aligns_tmp)
				max_body_rows := max(0, (MD_MAX_TABLE_CELLS / num_cols) - 1)

				blk := Md_Block{
					kind         = .Table,
					table_aligns = make([dynamic]Md_Table_Align, num_cols, num_cols, allocator),
					table_head   = md_parse_table_row_inlines(hcells_tmp[:], num_cols, next_link_id, allocator),
					table_rows   = make([dynamic]Md_Table_Row, 0, 4, allocator),
					raw_start    = u32(block_start),
				}
				for c in 0 ..< num_cols {
					blk.table_aligns[c] = aligns_tmp[c]
				}
				last_end := lines[i + 1].next
				i += 2

				rcells_tmp := make([dynamic]string, 0, num_cols, context.temp_allocator)
				for i < n && len(blk.table_rows) < max_body_rows {
					rl := src[lines[i].start:lines[i].end]
					if md_is_blank_line(rl) do break
					if col, _ := md_line_indent(rl); col >= 4 do break
					if md_line_starts_block(rl, interrupt_para = true) do break
					md_split_table_cells(rl, &rcells_tmp, context.temp_allocator)
					append(&blk.table_rows, md_parse_table_row_inlines(rcells_tmp[:], num_cols, next_link_id, allocator))
					last_end = lines[i].next
					i += 1
				}
				blk.raw_end = u32(last_end)
				append(out, blk)
				continue
			}
		}

		// 8. Paragraph (or Setext Heading if followed by `===` / `---`)
		pb: strings.Builder
		strings.builder_init(&pb, 0, 128, context.temp_allocator)
		strings.write_string(&pb, strings.trim_left(line_str, " \t"))
		last_end := lines[i].next
		setext_lvl: u8 = 0
		i += 1
		for i < n {
			nl := src[lines[i].start:lines[i].end]
			if md_is_blank_line(nl) do break
			is_lazy := lazy_lines != nil && i < len(lazy_lines) && lazy_lines[i]
			if !is_lazy {
				if sl := md_setext_underline_level(nl); sl > 0 {
					setext_lvl = sl
					last_end = lines[i].next
					i += 1
					break
				}
			}
			// A GFM table starting at line `i` interrupts the paragraph before line `i`.
			if i + 1 < n && md_can_start_table(nl, src[lines[i + 1].start:lines[i + 1].end]) {
				break
			}
			if md_line_starts_block(nl, interrupt_para = true) do break
			strings.write_byte(&pb, '\n')
			strings.write_string(&pb, strings.trim_left(nl, " \t"))
			last_end = lines[i].next
			i += 1
		}
		para_text := strings.trim_right(strings.to_string(pb), " \t")
		blk := Md_Block{
			kind          = setext_lvl > 0 ? .Heading : .Paragraph,
			heading_level = setext_lvl,
			inlines       = make([dynamic]Md_Span, 0, 4, allocator),
			raw_start     = u32(block_start),
			raw_end       = u32(last_end),
		}
		md_parse_inlines_into(para_text, 0, false, &blk.inlines, next_link_id, allocator)
		append(out, blk)
	}
}

@(private)
md_line_starts_block :: proc(line: string, interrupt_para: bool, for_blockquote: bool = false) -> bool {
	if _, _, ok := md_parse_atx_heading(line); ok do return true
	if _, _, _, _, ok := md_parse_fence_open(line); ok do return true
	if md_is_thematic_break(line) do return true
	if _, ok := md_is_blockquote_line(line); ok do return true
	if lm, ok := md_parse_list_marker(line); ok {
		if !interrupt_para do return true
		// In blockquote lazy continuation (matching marked), even an empty list marker `-` ends the quote.
		if for_blockquote && !lm.ordered do return true
		// CommonMark: empty list item or ordered list with start != 1 does not interrupt a paragraph.
		if lm.empty_line do return false
		if lm.ordered && lm.start != 1 do return false
		return true
	}
	return false
}

// ============================================================================
// B1 Inline Parser (CommonMark Delimiter Stack + CJK-Friendly + Autolinks)
// ============================================================================

@(private)
Md_Inline_Tok_Kind :: enum u8 {
	Text = 0,
	Code,
	Break,
	Delim,
	Link_Open,
	Link_Close,
	Bare_Autolink,
	Image_Link,
	Skip,
}

@(private)
Md_Inline_Tok :: struct {
	kind:       Md_Inline_Tok_Kind,
	text:       string, // slice into `src` or temp-allocated text for .Text / .Code / .Bare_Autolink / .Image_Link
	link_url:   string, // temp-allocated safe href for .Link_Open / .Bare_Autolink / .Image_Link
	link_id:    u32,
	delim_ch:   u8,     // '*', '_', '~'
	delim_orig: int,
	delim_rem:  int,
	can_open:   bool,
	can_close:  bool,
}

@(private)
Md_Delim_Node :: struct {
	tok_idx: int,
	prev:    int,
	next:    int,
}

@(private)
Md_Style_Range :: struct {
	start_tok: int,
	end_tok:   int,
	kind:      u8, // 0=italic, 1=bold, 2=strike
}

@(private)
Md_Bracket :: struct {
	tok_idx:      int,
	delim_bottom: int,
	is_image:     bool,
	active:       bool,
}

@(private)
md_parse_link_dest_and_title :: proc(src: string, from: int, last_rparen: int, last_gt: int, failed_title_quote: ^[3]bool) -> (dest: string, rparen: int, ok: bool) {
	if last_rparen >= 0 && from > last_rparen do return "", -1, false
	i := from
	for i < len(src) && (src[i] == ' ' || src[i] == '\t' || src[i] == '\n') do i += 1
	if i >= len(src) do return "", -1, false

	// Empty destination `()`
	if src[i] == ')' {
		return "", i, true
	}

	dest_start := i
	dest_end := i
	if src[i] == '<' {
		if last_gt >= 0 && i >= last_gt do return "", -1, false
		i += 1
		dest_start = i
		for i < len(src) {
			b := src[i]
			if b == '\\' && i + 1 < len(src) {
				i += 2
				continue
			}
			if b == '<' || b == '\n' do return "", -1, false
			if b == '>' {
				dest_end = i
				i += 1
				break
			}
			i += 1
		}
		if dest_end == dest_start && (i == 0 || src[i - 1] != '>') do return "", -1, false
		if i > len(src) || src[i - 1] != '>' do return "", -1, false
	} else {
		paren_depth := 0
		for i < len(src) {
			b := src[i]
			if b == '\\' && i + 1 < len(src) {
				i += 2
				continue
			}
			if b <= 0x20 do break
			if b == '(' {
				paren_depth += 1
				if paren_depth > 32 do return "", -1, false
			} else if b == ')' {
				if paren_depth == 0 do break
				paren_depth -= 1
			}
			i += 1
		}
		if paren_depth != 0 do return "", -1, false
		dest_end = i
	}

	raw_dest := src[dest_start:dest_end]

	// Optional whitespace + optional title (`"..."`, `'...'`, `(...)`) + `)`
	ws_before_title := 0
	for i < len(src) && (src[i] == ' ' || src[i] == '\t' || src[i] == '\n') {
		ws_before_title += 1
		i += 1
	}
	if i >= len(src) do return "", -1, false
	if src[i] == ')' {
		return raw_dest, i, true
	}
	if ws_before_title == 0 do return "", -1, false

	// Parse optional title
	open_q := src[i]
	close_q: u8 = 0
	q_slot := -1
	switch open_q {
	case '"':  close_q = '"'; q_slot = 0
	case '\'': close_q = '\''; q_slot = 1
	case '(':  close_q = ')'; q_slot = 2
	case:      return "", -1, false
	}
	if failed_title_quote != nil && failed_title_quote[q_slot] {
		return "", -1, false
	}
	i += 1
	found_close_q := false
	for i < len(src) {
		b := src[i]
		if b == '\\' && i + 1 < len(src) {
			i += 2
			continue
		}
		if b == close_q {
			i += 1
			found_close_q = true
			break
		}
		if open_q == '(' && b == '(' do return "", -1, false
		i += 1
	}
	if !found_close_q {
		if failed_title_quote != nil {
			failed_title_quote[q_slot] = true
		}
		return "", -1, false
	}
	for i < len(src) && (src[i] == ' ' || src[i] == '\t' || src[i] == '\n') do i += 1
	if i < len(src) && src[i] == ')' {
		return raw_dest, i, true
	}
	return "", -1, false
}

// Parses `<https://...>`, `<http://...>`, `<mailto:...>`, or `<user@host.tld>` starting at `<`.
@(private)
md_try_angle_autolink :: proc(src: string, pos: int) -> (display: string, safe_url: string, end_pos: int, ok: bool) {
	if pos >= len(src) || src[pos] != '<' do return "", "", pos, false
	limit := min(len(src), pos + MD_MAX_ADDRESS_LENGTH + 2)
	gt := -1
	for i := pos + 1; i < limit; i += 1 {
		b := src[i]
		if b == '>' {
			gt = i
			break
		}
		if b <= 0x20 || b == '<' {
			return "", "", pos, false
		}
	}
	if gt <= pos + 2 do return "", "", pos, false
	inner := src[pos + 1:gt]
	if url, is_safe := md_safe_href(inner, context.temp_allocator); is_safe {
		// Ensure it's not empty after scheme (e.g. `http:`)
		colon := strings.index_byte(inner, ':')
		if colon > 0 && colon + 1 < len(inner) {
			return inner, url, gt + 1, true
		}
	}
	// Email autolink `<user@domain.tld>`
	at := strings.index_byte(inner, '@')
	if at > 0 && at + 3 < len(inner) && strings.index_byte(inner[at + 1:], '@') < 0 {
		dot := strings.index_byte(inner[at + 1:], '.')
		if dot > 0 && at + 1 + dot + 1 < len(inner) {
			mailto := strings.concatenate({"mailto:", inner}, context.temp_allocator)
			if url, is_safe := md_safe_href(mailto, context.temp_allocator); is_safe {
				return inner, url, gt + 1, true
			}
		}
	}
	return "", "", pos, false
}

@(private)
md_has_prefix_ci :: proc(s: string, prefix_lower: string) -> bool {
	if len(s) < len(prefix_lower) do return false
	for i := 0; i < len(prefix_lower); i += 1 {
		b := s[i]
		if b >= 'A' && b <= 'Z' do b += 32
		if b != prefix_lower[i] do return false
	}
	return true
}

// Parses a bare GFM+CJK autolink (`https://...`, `http://...`, `www....`) starting at `pos`.
// Matches upstream `marked` + `cjk.js`: `http://`/`https://` match even immediately after CJK/Latin text,
// while `www.` requires a non-letter/digit boundary before it; stops at CJK punctuation and trims trailing punctuation.
@(private)
md_try_bare_autolink :: proc(src: string, pos: int, stop_at_rbracket: bool) -> (display: string, safe_url: string, end_pos: int, ok: bool) {
	rest := src[pos:]
	is_www := false
	prefix_len := 0
	if md_has_prefix_ci(rest, "https://") {
		prefix_len = 8
	} else if md_has_prefix_ci(rest, "http://") {
		prefix_len = 7
	} else if md_has_prefix_ci(rest, "www.") {
		if pos > 0 {
			prev_r := md_prev_rune(src, pos)
			if !(md_is_whitespace(prev_r) || prev_r == '*' || prev_r == '_' || prev_r == '~' || prev_r == '(') {
				return "", "", pos, false
			}
		}
		prefix_len = 4
		is_www = true
	} else {
		return "", "", pos, false
	}

	limit := min(len(src), pos + MD_MAX_ADDRESS_LENGTH)
	i := pos + prefix_len
	for i < limit {
		r, rlen := utf8.decode_rune_in_string(src[i:])
		if rlen <= 0 do break
		if r <= 0x20 || r == '<' || r == '>' || r == '`' || md_is_whitespace(r) || md_is_cjk_punct(r) {
			break
		}
		if stop_at_rbracket && r == ']' {
			break
		}
		i += rlen
	}
	if i - pos > MD_MAX_ADDRESS_LENGTH {
		return "", "", pos, false
	}

	// Trim trailing GFM punctuation and unbalanced `)` in O(len)
	opens := 0
	closes := 0
	for k := pos; k < i; k += 1 {
		if src[k] == '(' do opens += 1
		else if src[k] == ')' do closes += 1
	}
	end := i
	for end > pos + prefix_len {
		last := src[end - 1]
		switch last {
		case '?', '!', '.', ',', ':', '*', '_', '~', '\'', '"', ';':
			end -= 1
			continue
		case ')':
			if closes > opens {
				closes -= 1
				end -= 1
				continue
			}
		}
		break
	}

	raw := src[pos:end]
	if len(raw) <= prefix_len do return "", "", pos, false

	// Validate host part has at least one dot (or `localhost`) with non-empty labels
	host_part := raw[prefix_len:]
	host_end := len(host_part)
	for k := 0; k < len(host_part); k += 1 {
		b := host_part[k]
		if b == '/' || b == '?' || b == '#' || b == ':' {
			host_end = k
			break
		}
	}
	host := host_part[:host_end]
	if len(host) == 0 do return "", "", pos, false
	dot := strings.index_byte(host, '.')
	if dot <= 0 || dot >= len(host) - 1 {
		if strings.to_lower(host, context.temp_allocator) != "localhost" {
			return "", "", pos, false
		}
	}

	candidate := is_www ? strings.concatenate({"http://", raw}, context.temp_allocator) : raw
	url, is_safe := md_safe_href(candidate, context.temp_allocator)
	if !is_safe do return "", "", pos, false
	return raw, url, end, true
}

MD_MAX_EMAIL_LOCAL_LENGTH :: 64

@(private)
md_is_email_local_byte :: #force_inline proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9') ||
	       b == '.' || b == '_' || b == '+' || b == '-'
}

@(private)
md_is_email_domain_byte :: #force_inline proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9') ||
	       b == '.' || b == '_' || b == '-'
}

// Parses a bare GFM email autolink centered at `@` (`src[at_pos] == '@'`), inspecting at most
// `MD_MAX_EMAIL_LOCAL_LENGTH` (64) bytes backwards in the immediately preceding `.Text` token.
@(private)
md_try_bare_email_at :: proc(src: string, at_pos: int, toks: ^[dynamic]Md_Inline_Tok) -> (disp: string, safe_url: string, end_pos: int, ok: bool) {
	if at_pos <= 0 || at_pos + 3 >= len(src) || len(toks^) == 0 do return "", "", at_pos, false
	prev_tok := &toks^[len(toks^) - 1]
	if prev_tok.kind != .Text || len(prev_tok.text) == 0 do return "", "", at_pos, false

	// Walk backwards over ASCII email local-part characters inside `prev_tok.text`
	pt := prev_tok.text
	loc_start := len(pt)
	for loc_start > 0 && md_is_email_local_byte(pt[loc_start - 1]) {
		loc_start -= 1
		if len(pt) - loc_start > MD_MAX_EMAIL_LOCAL_LENGTH {
			return "", "", at_pos, false
		}
	}
	local := pt[loc_start:]
	if len(local) == 0 do return "", "", at_pos, false

	// Scan domain forward
	limit := min(len(src), at_pos + MD_MAX_ADDRESS_LENGTH)
	j := at_pos + 1
	for j < limit && md_is_email_domain_byte(src[j]) {
		j += 1
	}
	// Trim trailing '.' / '-' / '_'
	dom_end := j
	for dom_end > at_pos + 1 && (src[dom_end - 1] == '.' || src[dom_end - 1] == '-' || src[dom_end - 1] == '_') {
		dom_end -= 1
	}
	domain := src[at_pos + 1:dom_end]
	if len(domain) < 3 do return "", "", at_pos, false

	// Must have at least one dot, no leading dot, no consecutive dots, and last segment must not contain '_'
	last_dot := -1
	for k := 0; k < len(domain); k += 1 {
		if domain[k] == '.' {
			if k == 0 || k == len(domain) - 1 || domain[k - 1] == '.' {
				return "", "", at_pos, false
			}
			last_dot = k
		}
	}
	if last_dot <= 0 do return "", "", at_pos, false
	for k := last_dot + 1; k < len(domain); k += 1 {
		if domain[k] == '_' do return "", "", at_pos, false
	}

	email := strings.concatenate({local, "@", domain}, context.temp_allocator)
	mailto := strings.concatenate({"mailto:", email}, context.temp_allocator)
	url, is_safe := md_safe_href(mailto, context.temp_allocator)
	if !is_safe do return "", "", at_pos, false

	// Trim the consumed local part off the end of `prev_tok.text`
	prev_tok.text = pt[:loc_start]
	return email, url, dom_end, true
}

@(private)
md_push_inline_text_tok :: proc(toks: ^[dynamic]Md_Inline_Tok, s: string) {
	if len(s) == 0 do return
	append(toks, Md_Inline_Tok{kind = .Text, text = s})
}

@(private)
md_delim_unlink :: proc(delims: []Md_Delim_Node, head, tail: ^int, idx: int) {
	p := delims[idx].prev
	n := delims[idx].next
	if p >= 0 {
		delims[p].next = n
	} else {
		head^ = n
	}
	if n >= 0 {
		delims[n].prev = p
	} else {
		tail^ = p
	}
	delims[idx].prev = -1
	delims[idx].next = -1
}

@(private)
md_process_emphasis_range :: proc(
	toks: []Md_Inline_Tok,
	delims: []Md_Delim_Node,
	delim_head: ^int,
	delim_tail: ^int,
	stack_bottom: int,
	matched: ^[dynamic]Md_Style_Range,
	record_styles: bool,
) {
	start_ci := stack_bottom >= 0 ? delims[stack_bottom].next : delim_head^
	if start_ci < 0 do return

	// Indexed by [ch_slot: 0='*', 1='_', 2='~'][closer_orig % 3][closer_can_open ? 1 : 0]
	openers_bottom: [3][3][2]int
	for c in 0 ..< 3 {
		for m in 0 ..< 3 {
			openers_bottom[c][m][0] = stack_bottom
			openers_bottom[c][m][1] = stack_bottom
		}
	}

	delim_ch_slot :: #force_inline proc(ch: u8) -> int {
		if ch == '*' do return 0
		if ch == '_' do return 1
		return 2
	}

	ci := start_ci
	for ci >= 0 {
		c_tok_idx := delims[ci].tok_idx
		closer := &toks[c_tok_idx]
		if !closer.can_close || closer.delim_rem == 0 {
			ci = delims[ci].next
			continue
		}

		slot := delim_ch_slot(closer.delim_ch)
		mod3 := closer.delim_orig % 3
		co := closer.can_open ? 1 : 0
		bottom := openers_bottom[slot][mod3][co]

		oi := delims[ci].prev
		found := false
		for oi >= 0 && oi > stack_bottom && oi > bottom {
			o_tok_idx := delims[oi].tok_idx
			opener := &toks[o_tok_idx]
			if opener.can_open && opener.delim_rem > 0 && opener.delim_ch == closer.delim_ch {
				odd_match := false
				if closer.delim_ch != '~' && (opener.can_close || closer.can_open) {
					if (opener.delim_orig + closer.delim_orig) % 3 == 0 && (opener.delim_orig % 3 != 0 || closer.delim_orig % 3 != 0) {
						odd_match = true
					}
				}
				if !odd_match {
					found = true
					break
				}
			}
			oi = delims[oi].prev
		}

		if !found {
			prev_ci := delims[ci].prev
			openers_bottom[slot][mod3][co] = max(stack_bottom, prev_ci)
			next_ci := delims[ci].next
			if !closer.can_open {
				md_delim_unlink(delims, delim_head, delim_tail, ci)
			}
			ci = next_ci
			continue
		}

		o_tok_idx := delims[oi].tok_idx
		opener := &toks[o_tok_idx]
		use_delims := 1
		if closer.delim_ch == '~' {
			use_delims = 2
		} else if opener.delim_rem >= 2 && closer.delim_rem >= 2 {
			use_delims = 2
		}

		opener.delim_rem -= use_delims
		closer.delim_rem -= use_delims

		if record_styles {
			kind: u8 = closer.delim_ch == '~' ? 2 : (use_delims == 2 ? 1 : 0)
			append(matched, Md_Style_Range{start_tok = o_tok_idx + 1, end_tok = c_tok_idx, kind = kind})
		}

		// Unlink all delimiters strictly between `oi` and `ci` in O(1)
		delims[oi].next = ci
		delims[ci].prev = oi

		if opener.delim_rem == 0 {
			md_delim_unlink(delims, delim_head, delim_tail, oi)
		}
		if closer.delim_rem == 0 {
			next_ci := delims[ci].next
			md_delim_unlink(delims, delim_head, delim_tail, ci)
			ci = next_ci
		}
	}
}

@(private)
md_parse_inlines_into :: proc(
	src: string,
	inline_depth: int,
	in_link: bool,
	out: ^[dynamic]Md_Span,
	next_link_id: ^u32,
	allocator: runtime.Allocator,
) {
	if len(src) == 0 do return

	// Hard limits from `limits.js`: `maxInlineLength = 100_000`, `maxInlineNesting = 32`
	if len(src) > MD_MAX_INLINE_LENGTH || inline_depth >= MD_MAX_INLINE_NESTING {
		pos := 0
		for pos < len(src) {
			nl := strings.index_byte(src[pos:], '\n')
			if nl < 0 {
				append(out, Md_Span{text = strings.clone(src[pos:], allocator)})
				break
			}
			if nl > 0 {
				append(out, Md_Span{text = strings.clone(src[pos:pos + nl], allocator)})
			}
			append(out, Md_Span{is_break = true})
			pos = pos + nl + 1
		}
		return
	}

	toks := make([dynamic]Md_Inline_Tok, 0, 16, context.temp_allocator)
	delims := make([dynamic]Md_Delim_Node, 0, 16, context.temp_allocator)
	delim_head := -1
	delim_tail := -1
	matched_styles := make([dynamic]Md_Style_Range, 0, 16, context.temp_allocator)
	brackets := make([dynamic]Md_Bracket, 0, 8, context.temp_allocator)

	// Linear-time O(N) guards for unclosed backticks, `)`, `>`, and link titles
	no_backtick_len: [64]bool
	no_backtick_long := false
	last_rparen := strings.last_index_byte(src, ')')
	last_gt := strings.last_index_byte(src, '>')
	failed_title_quote: [3]bool

	i := 0
	for i < len(src) {
		b := src[i]

		// 1. Line break (`breaks: true` per upstream `elanor-markdown`)
		if b == '\n' {
			// Trim trailing spaces/tabs before the line break across trailing `.Text` tokens in O(spaces)
			for len(toks) > 0 && toks[len(toks) - 1].kind == .Text {
				trimmed := strings.trim_right(toks[len(toks) - 1].text, " \t")
				if len(trimmed) == len(toks[len(toks) - 1].text) {
					break
				}
				toks[len(toks) - 1].text = trimmed
				if len(trimmed) > 0 do break
				// Keep token slot if a bracket points to it; otherwise safe to leave empty `.Text`
				break
			}
			append(&toks, Md_Inline_Tok{kind = .Break})
			i += 1
			for i < len(src) && (src[i] == ' ' || src[i] == '\t') do i += 1
			continue
		}

		// 2. Backslash escape
		if b == '\\' {
			if i + 1 < len(src) {
				nb := src[i + 1]
				if nb == '\n' {
					append(&toks, Md_Inline_Tok{kind = .Break})
					i += 2
					for i < len(src) && (src[i] == ' ' || src[i] == '\t') do i += 1
					continue
				}
				if md_is_ascii_punct(rune(nb)) {
					md_push_inline_text_tok(&toks, src[i + 1:i + 2])
					i += 2
					continue
				}
			}
			md_push_inline_text_tok(&toks, "\\")
			i += 1
			continue
		}

		// 3. HTML character entity (`&amp;`, `&#123;`, `&#x1A;`, ...)
		if b == '&' {
			if dec, cons, ok := md_decode_entity_at(src, i); ok {
				md_push_inline_text_tok(&toks, dec)
				i += cons
				continue
			}
			md_push_inline_text_tok(&toks, "&")
			i += 1
			continue
		}

		// 4. Inline code span (multiple backticks supported, O(N) guaranteed)
		if b == '`' {
			run := 0
			for i + run < len(src) && src[i + run] == '`' do run += 1
			found_close := -1
			can_scan := (run < 64 && !no_backtick_len[run]) || (run >= 64 && !no_backtick_long)
			if can_scan {
				j := i + run
				for j < len(src) {
					if src[j] == '`' {
						crun := 0
						for j + crun < len(src) && src[j + crun] == '`' do crun += 1
						if crun == run {
							found_close = j
							break
						}
						j += crun
						continue
					}
					j += 1
				}
				if found_close < 0 {
					if run < 64 {
						no_backtick_len[run] = true
					} else {
						no_backtick_long = true
					}
				}
			}
			if found_close >= 0 {
				raw_code := src[i + run:found_close]
				// CommonMark: convert line breaks to spaces; strip 1 leading+trailing space if non-empty & not all spaces
				cb: strings.Builder
				strings.builder_init(&cb, 0, len(raw_code), context.temp_allocator)
				all_spaces := true
				for k := 0; k < len(raw_code); k += 1 {
					c := raw_code[k] == '\n' ? u8(' ') : raw_code[k]
					if c != ' ' do all_spaces = false
					strings.write_byte(&cb, c)
				}
				code_s := strings.to_string(cb)
				if len(code_s) >= 2 && code_s[0] == ' ' && code_s[len(code_s) - 1] == ' ' && !all_spaces {
					code_s = code_s[1:len(code_s) - 1]
				}
				append(&toks, Md_Inline_Tok{kind = .Code, text = code_s})
				i = found_close + run
				continue
			}
			md_push_inline_text_tok(&toks, src[i:i + run])
			i += run
			continue
		}

		// 5. Image opener `![`
		if b == '!' && i + 1 < len(src) && src[i + 1] == '[' {
			tok_idx := len(toks)
			append(&toks, Md_Inline_Tok{kind = .Text, text = "!["})
			append(&brackets, Md_Bracket{
				tok_idx      = tok_idx,
				delim_bottom = delim_tail,
				is_image     = true,
				active       = true,
			})
			i += 2
			continue
		}

		// 6. Link opener `[`
		if b == '[' {
			tok_idx := len(toks)
			append(&toks, Md_Inline_Tok{kind = .Text, text = "["})
			append(&brackets, Md_Bracket{
				tok_idx      = tok_idx,
				delim_bottom = delim_tail,
				is_image     = false,
				active       = !in_link,
			})
			i += 1
			continue
		}

		// 7. Bracket closer `]` — O(N) CommonMark bracket stack
		if b == ']' && len(brackets) > 0 {
			br := pop(&brackets)
			if br.active && i + 1 < len(src) && src[i + 1] == '(' && i + 1 < last_rparen {
				if raw_dest, rp, ok_d := md_parse_link_dest_and_title(src, i + 2, last_rparen, last_gt, &failed_title_quote); ok_d {
					unesc_dest := md_unescape_string(raw_dest, context.temp_allocator)
					safe_url, is_safe := md_safe_href(unesc_dest, context.temp_allocator)

					if br.is_image {
						// Process emphasis inside alt text only to drop consumed delimiter markers, then flatten to plain alt text.
						md_process_emphasis_range(toks[:], delims[:], &delim_head, &delim_tail, br.delim_bottom, &matched_styles, record_styles = false)
						// Unlink any remaining delimiters inside the image
						if br.delim_bottom >= 0 {
							delims[br.delim_bottom].next = -1
							delim_tail = br.delim_bottom
						} else {
							delim_head = -1
							delim_tail = -1
						}
						alt_b: strings.Builder
						strings.builder_init(&alt_b, 0, 32, context.temp_allocator)
						for ti := br.tok_idx + 1; ti < len(toks); ti += 1 {
							tk := toks[ti]
							switch tk.kind {
							case .Text, .Code, .Bare_Autolink, .Image_Link:
								strings.write_string(&alt_b, tk.text)
							case .Delim:
								if tk.delim_rem > 0 {
									strings.write_string(&alt_b, tk.text[:tk.delim_rem])
								}
							case .Break:
								strings.write_byte(&alt_b, ' ')
							case .Link_Open, .Link_Close, .Skip:
							}
						}
						alt := strings.to_string(alt_b)
						label := len(alt) > 0 ? alt : unesc_dest
						resize(&toks, br.tok_idx)
						lid: u32 = 0
						if is_safe {
							lid = next_link_id^
							next_link_id^ += 1
						}
						append(&toks, Md_Inline_Tok{
							kind     = .Image_Link,
							text     = label,
							link_url = is_safe ? safe_url : "",
							link_id  = lid,
						})
						i = rp + 1
						continue
					}

					// Regular link `[text](dest)`
					md_process_emphasis_range(toks[:], delims[:], &delim_head, &delim_tail, br.delim_bottom, &matched_styles, record_styles = true)
					// Unlink remaining delimiters inside the link so outer emphasis cannot cross link boundary
					if br.delim_bottom >= 0 {
						delims[br.delim_bottom].next = -1
						delim_tail = br.delim_bottom
					} else {
						delim_head = -1
						delim_tail = -1
					}
					if is_safe {
						lid := next_link_id^
						next_link_id^ += 1
						toks[br.tok_idx] = Md_Inline_Tok{kind = .Link_Open, link_url = safe_url, link_id = lid}
						append(&toks, Md_Inline_Tok{kind = .Link_Close})
					} else {
						toks[br.tok_idx] = Md_Inline_Tok{kind = .Skip}
					}
					// CommonMark: links cannot contain links; deactivate earlier `[` openers in amortized O(1)
					for bi := len(brackets) - 1; bi >= 0; bi -= 1 {
						if !brackets[bi].is_image {
							if !brackets[bi].active do break
							brackets[bi].active = false
						}
					}
					i = rp + 1
					continue
				}
			}
			md_push_inline_text_tok(&toks, "]")
			i += 1
			continue
		}

		// 8. Angle autolink `<https://...>` / `<mailto:...>`
		if b == '<' && !in_link {
			if i < last_gt {
				if disp, safe_url, end_pos, ok_a := md_try_angle_autolink(src, i); ok_a {
					lid := next_link_id^
					next_link_id^ += 1
					append(&toks, Md_Inline_Tok{kind = .Bare_Autolink, text = disp, link_url = safe_url, link_id = lid})
					// Deactivate earlier non-image `[` openers since angle autolink is already a link
					for bi := len(brackets) - 1; bi >= 0; bi -= 1 {
						if !brackets[bi].is_image {
							if !brackets[bi].active do break
							brackets[bi].active = false
						}
					}
					i = end_pos
					continue
				}
			}
			md_push_inline_text_tok(&toks, "<")
			i += 1
			continue
		}

		// 9. Bare URL autolink (`https://...`, `http://...`, `www....`) and bare email (`a@b.co`)
		if !in_link && (b == 'h' || b == 'H' || b == 'w' || b == 'W') {
			if disp, safe_url, end_pos, ok_u := md_try_bare_autolink(src, i, len(brackets) > 0); ok_u {
				lid := next_link_id^
				next_link_id^ += 1
				append(&toks, Md_Inline_Tok{kind = .Bare_Autolink, text = disp, link_url = safe_url, link_id = lid})
				i = end_pos
				continue
			}
		}
		if !in_link && b == '@' {
			if disp, safe_url, end_pos, ok_e := md_try_bare_email_at(src, i, &toks); ok_e {
				lid := next_link_id^
				next_link_id^ += 1
				append(&toks, Md_Inline_Tok{kind = .Bare_Autolink, text = disp, link_url = safe_url, link_id = lid})
				i = end_pos
				continue
			}
			md_push_inline_text_tok(&toks, "@")
			i += 1
			continue
		}

		// 10. Emphasis / Strong / Strikethrough delimiters (`*`, `_`, `~~`)
		if b == '*' || b == '_' || b == '~' {
			run := 0
			for i + run < len(src) && src[i + run] == b do run += 1
			if b == '~' && run != 2 {
				// Strict GFM strikethrough (matches `strikethrough.js`): only exact `~~`.
				md_push_inline_text_tok(&toks, src[i:i + run])
				i += run
				continue
			}
			before_r := md_prev_rune(src, i)
			after_r := md_next_rune(src, i + run)
			before_ws := before_r == 0 || md_is_whitespace(before_r)
			after_ws := after_r == 0 || md_is_whitespace(after_r)

			can_open := false
			can_close := false
			if b == '~' {
				can_open = !after_ws && after_r != '~'
				can_close = !before_ws && before_r != '~'
			} else {
				before_cjk_p := md_is_cjk_punct(before_r)
				after_cjk_p := md_is_cjk_punct(after_r)
				before_p := before_cjk_p || md_is_ascii_punct(before_r)
				after_p := after_cjk_p || md_is_ascii_punct(after_r)
				left_flank := !after_ws && (!after_p || before_ws || before_p || after_cjk_p)
				right_flank := !before_ws && (!before_p || after_ws || after_p || before_cjk_p)
				if b == '*' {
					can_open = left_flank
					can_close = right_flank
				} else {
					// CommonMark + CJK-friendly `_`: intraword `snake_case_name` and `中文_强调_中文`
					// neither open nor close, while CJK punctuation (`__重要。__然后`, `_（b）_C`) does.
					can_open = left_flank && (!right_flank || before_p || after_cjk_p)
					can_close = right_flank && (!left_flank || after_p || before_cjk_p)
				}
			}

			if can_open || can_close {
				tok_idx := len(toks)
				append(&toks, Md_Inline_Tok{
					kind       = .Delim,
					text       = src[i:i + run],
					delim_ch   = b,
					delim_orig = run,
					delim_rem  = run,
					can_open   = can_open,
					can_close  = can_close,
				})
				d_idx := len(delims)
				append(&delims, Md_Delim_Node{tok_idx = tok_idx, prev = delim_tail, next = -1})
				if delim_tail >= 0 {
					delims[delim_tail].next = d_idx
				} else {
					delim_head = d_idx
				}
				delim_tail = d_idx
			} else {
				md_push_inline_text_tok(&toks, src[i:i + run])
			}
			i += run
			continue
		}

		// 11. Plain text run (UTF-8 rune-safe, stops at special bytes)
		text_start := i
		_, first_rlen := utf8.decode_rune_in_string(src[i:])
		i += max(first_rlen, 1)
		for i < len(src) {
			nb := src[i]
			if nb == '\n' || nb == '\\' || nb == '&' || nb == '`' || nb == '!' || nb == '[' || nb == ']' || nb == '<' || nb == '*' || nb == '_' || nb == '~' || (!in_link && nb == '@') {
				break
			}
			if !in_link && (nb == 'h' || nb == 'H' || nb == 'w' || nb == 'W') {
				if md_has_prefix_ci(src[i:], "http://") || md_has_prefix_ci(src[i:], "https://") || md_has_prefix_ci(src[i:], "www.") {
					break
				}
			}
			if nb < 0x80 {
				i += 1
			} else {
				_, rlen := utf8.decode_rune_in_string(src[i:])
				i += max(rlen, 1)
			}
		}
		md_push_inline_text_tok(&toks, src[text_start:i])
	}

	// Run O(N) CommonMark delimiter matching across all remaining top-level delimiters
	md_process_emphasis_range(toks[:], delims[:], &delim_head, &delim_tail, -1, &matched_styles, record_styles = true)

	// Convert matched style ranges to O(N) prefix-sum deltas
	Style_Delta :: struct {
		bold:   i32,
		italic: i32,
		strike: i32,
	}
	deltas := make([]Style_Delta, len(toks) + 1, context.temp_allocator)
	for r in matched_styles {
		if r.start_tok >= r.end_tok || r.end_tok > len(toks) do continue
		switch r.kind {
		case 0:
			deltas[r.start_tok].italic += 1
			deltas[r.end_tok].italic -= 1
		case 1:
			deltas[r.start_tok].bold += 1
			deltas[r.end_tok].bold -= 1
		case 2:
			deltas[r.start_tok].strike += 1
			deltas[r.end_tok].strike -= 1
		}
	}

	// Linear-time span emitter using a single `strings.Builder` (zero quadratic concatenation, zero wrong-allocator delete)
	Span_Emitter :: struct {
		out:         ^[dynamic]Md_Span,
		allocator:   runtime.Allocator,
		buf:         strings.Builder,
		has_pending: bool,
		p_bold:      bool,
		p_italic:    bool,
		p_strike:    bool,
		p_link_id:   u32,
		p_link_url:  string,
	}

	emitter_flush :: proc(em: ^Span_Emitter) {
		if !em.has_pending do return
		txt := strings.to_string(em.buf)
		if len(txt) > 0 {
			append(em.out, Md_Span{
				text     = strings.clone(txt, em.allocator),
				bold     = em.p_bold,
				italic   = em.p_italic,
				strike   = em.p_strike,
				link_url = len(em.p_link_url) > 0 ? strings.clone(em.p_link_url, em.allocator) : "",
				link_id  = em.p_link_id,
			})
		}
		strings.builder_reset(&em.buf)
		em.has_pending = false
	}

	emitter_push_text :: proc(em: ^Span_Emitter, text: string, bold, italic, strike: bool, link_url: string, link_id: u32) {
		if len(text) == 0 do return
		if em.has_pending &&
		   em.p_bold == bold &&
		   em.p_italic == italic &&
		   em.p_strike == strike &&
		   em.p_link_id == link_id &&
		   em.p_link_url == link_url {
			strings.write_string(&em.buf, text)
			return
		}
		emitter_flush(em)
		em.has_pending = true
		em.p_bold = bold
		em.p_italic = italic
		em.p_strike = strike
		em.p_link_id = link_id
		em.p_link_url = link_url
		strings.write_string(&em.buf, text)
	}

	em := Span_Emitter{out = out, allocator = allocator}
	strings.builder_init(&em.buf, 0, 64, context.temp_allocator)

	bold_depth: i32 = 0
	italic_depth: i32 = 0
	strike_depth: i32 = 0
	cur_link_url := ""
	cur_link_id: u32 = 0

	for tk, ti in toks {
		bold_depth += deltas[ti].bold
		italic_depth += deltas[ti].italic
		strike_depth += deltas[ti].strike
		is_bold := bold_depth > 0
		is_italic := italic_depth > 0
		is_strike := strike_depth > 0

		switch tk.kind {
		case .Skip:
		case .Link_Open:
			cur_link_url = tk.link_url
			cur_link_id = tk.link_id
		case .Link_Close:
			cur_link_url = ""
			cur_link_id = 0
		case .Text:
			emitter_push_text(&em, tk.text, is_bold, is_italic, is_strike, cur_link_url, cur_link_id)
		case .Code:
			emitter_flush(&em)
			if len(tk.text) > 0 {
				append(out, Md_Span{
					text     = strings.clone(tk.text, allocator),
					bold     = is_bold,
					italic   = is_italic,
					strike   = is_strike,
					code     = true,
					link_url = len(cur_link_url) > 0 ? strings.clone(cur_link_url, allocator) : "",
					link_id  = cur_link_id,
				})
			}
		case .Break:
			emitter_flush(&em)
			append(out, Md_Span{is_break = true})
		case .Delim:
			if tk.delim_rem > 0 {
				emitter_push_text(&em, tk.text[:tk.delim_rem], is_bold, is_italic, is_strike, cur_link_url, cur_link_id)
			}
		case .Bare_Autolink, .Image_Link:
			eff_url := cur_link_id != 0 ? cur_link_url : tk.link_url
			eff_id := cur_link_id != 0 ? cur_link_id : tk.link_id
			emitter_push_text(&em, tk.text, is_bold, is_italic, is_strike, eff_url, eff_id)
		}
	}
	emitter_flush(&em)
}

// ============================================================================
// B2 Streaming Open-End Repair (matches upstream `repair.js`)
// ============================================================================

@(private)
Md_Opener :: struct {
	ch:       u8, // '*', '_', '~', '`'
	count:    int,
	pos:      int,
	opening:  int,
}

@(private)
md_line_start_at :: proc(s: string, idx: int) -> int {
	if idx <= 0 do return 0
	clamped := min(idx, len(s))
	nl := strings.last_index_byte(s[:clamped], '\n')
	return nl < 0 ? 0 : nl + 1
}

// Strips leading container markers (`>`, `- `, `* `, `+ `, `1. `) from a line for fence/marker checks.
@(private)
md_strip_container_markers :: proc(line: string) -> (rest: string, had_quote: bool) {
	i := 0
	for i < len(line) {
		if line[i] == ' ' || line[i] == '\t' {
			i += 1
		} else if line[i] == '>' {
			had_quote = true
			i += 1
		} else {
			break
		}
	}
	if i < len(line) {
		ch := line[i]
		if (ch == '-' || ch == '*' || ch == '+') && i + 1 < len(line) && (line[i + 1] == ' ' || line[i + 1] == '\t') {
			i += 2
			for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
		} else if md_is_ascii_digit(ch) {
			j := i
			digits := 0
			for j < len(line) && md_is_ascii_digit(line[j]) && digits < 9 {
				j += 1
				digits += 1
			}
			if j < len(line) && (line[j] == '.' || line[j] == ')') && j + 1 < len(line) && (line[j + 1] == ' ' || line[j + 1] == '\t') {
				i = j + 2
				for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
			}
		}
	}
	return line[i:], had_quote
}

// Checks if a line consists ONLY of block markers (`- `, `> `, `## `, `1. `, `- [ ]`, `--`, etc.).
@(private)
md_is_markers_only_line :: proc(line: string) -> bool {
	if len(line) == 0 do return false
	// Pure thematic break being typed: `--`, `**`, `__`, `- -`
	{
		idx := 0
		for idx < len(line) && (line[idx] == ' ' || line[idx] == '\t') do idx += 1
		if idx < len(line) && (line[idx] == '-' || line[idx] == '*' || line[idx] == '_') {
			ch := line[idx]
			all_same := true
			for k := idx; k < len(line); k += 1 {
				if line[k] != ch && line[k] != ' ' && line[k] != '\t' {
					all_same = false
					break
				}
			}
			if all_same do return true
		}
	}

	i := 0
	matched_any := false
	for i < len(line) {
		for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
		if i >= len(line) do break

		ch := line[i]
		if ch == '>' {
			matched_any = true
			i += 1
			continue
		}
		if ch == '-' || ch == '*' || ch == '+' {
			if i + 1 == len(line) || line[i + 1] == ' ' || line[i + 1] == '\t' {
				matched_any = true
				i += 1
				continue
			}
			return false
		}
		if ch == '#' {
			j := i
			for j < len(line) && line[j] == '#' && (j - i) < 6 do j += 1
			if j == len(line) || line[j] == ' ' || line[j] == '\t' {
				matched_any = true
				i = j
				continue
			}
			return false
		}
		if md_is_ascii_digit(ch) {
			j := i
			digits := 0
			for j < len(line) && md_is_ascii_digit(line[j]) && digits < 9 {
				j += 1
				digits += 1
			}
			if j < len(line) && (line[j] == '.' || line[j] == ')') && (j + 1 == len(line) || line[j + 1] == ' ' || line[j + 1] == '\t') {
				matched_any = true
				i = j + 1
				continue
			}
			return false
		}
		// Task marker being typed: `[`, `[ `, `[x`, `[ ]`, `[x]`
		if ch == '[' {
			j := i + 1
			if j < len(line) && (line[j] == ' ' || line[j] == 'x' || line[j] == 'X') do j += 1
			if j < len(line) && line[j] == ']' do j += 1
			if j == len(line) || line[j] == ' ' || line[j] == '\t' {
				matched_any = true
				i = j
				continue
			}
			return false
		}
		return false
	}
	return matched_any
}

// Finds the last top-level block using the real block parser (matching upstream `repair.js`'s `lastBlock`),
// then inspects that block for an unclosed fence (at any depth inside quotes/lists).
@(private)
md_repair_find_last_block :: proc(src: string) -> (
	found: bool,
	block_start: int,
	block_kind: Md_Block_Kind,
	is_indented_code: bool,
	has_open_fence: bool,
	fence_line_start: int,
	fence_char: u8,
	fence_len: int,
	fence_quoted: bool,
	blank_after: bool,
) {
	if len(src) == 0 do return

	// Parse top-level blocks into temp memory so block boundaries match `md_parse` 1:1
	tmp_blocks := make([dynamic]Md_Block, 0, 8, context.temp_allocator)
	tmp_lid: u32 = 1
	md_parse_blocks_into(src, 0, &tmp_blocks, &tmp_lid, context.temp_allocator)
	if len(tmp_blocks) == 0 do return

	last := &tmp_blocks[len(tmp_blocks) - 1]
	found = true
	block_start = int(last.raw_start)
	block_kind = last.kind
	is_indented_code = last.is_indented_code

	// `blankAfter`: whether the trailing whitespace after the block's last non-whitespace char contains a blank line (`\n[ \t]*\n`)
	block_slice := src[block_start:]
	trimmed_len := len(strings.trim_right(block_slice, " \t\n\r"))
	tail_ws := block_slice[trimmed_len:]
	nl1 := strings.index_byte(tail_ws, '\n')
	if nl1 >= 0 {
		nl2 := strings.index_byte(tail_ws[nl1 + 1:], '\n')
		if nl2 >= 0 do blank_after = true
	}

	if block_kind == .Code_Block && is_indented_code {
		return
	}

	// Scan lines inside `[block_start..len(src))` for an open fence (matching `repair.js`'s `fenceHold`)
	lines := md_split_lines(block_slice, context.temp_allocator)
	in_fence := false
	f_line := 0
	f_ch: u8 = 0
	f_len := 0
	f_quoted := false

	for ln in lines {
		lstr := block_slice[ln.start:ln.end]
		content, quoted := md_strip_container_markers(lstr)
		if !in_fence {
			if fc, fl, _, _, ok_f := md_parse_fence_open(content); ok_f {
				in_fence = true
				f_line = block_start + ln.start
				f_ch = fc
				f_len = fl
				f_quoted = quoted
			}
		} else {
			if md_is_fence_close(content, f_ch, f_len) {
				in_fence = false
			}
		}
	}

	has_open_fence = in_fence
	fence_line_start = f_line
	fence_char = f_ch
	fence_len = f_len
	fence_quoted = f_quoted
	return
}

// Holds back incomplete trailing backslash, web address (`https://...`, `http://...`, `www....`),
// or email address (`name@host...`) being typed at the end of the last word (matching `repair.js`'s `endHold`).
@(private)
md_repair_end_hold :: proc(src: string, start, cut: int) -> int {
	if cut <= start do return cut
	if md_repair_backslashes_before(src, cut) % 2 == 1 {
		return cut - 1
	}

	// Walk back to start of last whitespace-delimited word within `[start, cut)`
	word_start := cut
	for word_start > start {
		r, rlen := utf8.decode_last_rune_in_string(src[start:word_start])
		if rlen <= 0 || md_is_whitespace(r) do break
		word_start -= rlen
	}
	word := src[word_start:cut]
	if len(word) == 0 do return cut

	// Scan `word` for `(?:https?://|www\.)\S*$` (case-insensitive)
	for wi := 0; wi < len(word); wi += 1 {
		b := word[wi]
		if b == 'h' || b == 'H' {
			if md_has_prefix_ci(word[wi:], "http://") || md_has_prefix_ci(word[wi:], "https://") {
				return word_start + wi
			}
		} else if b == 'w' || b == 'W' {
			if md_has_prefix_ci(word[wi:], "www.") {
				return word_start + wi
			}
		}
	}

	// Check for email address being typed `[A-Za-z0-9._+-]+@[A-Za-z0-9.,-]*$`
	at := strings.last_index_byte(word, '@')
	if at > 0 {
		valid_dom := true
		for k := at + 1; k < len(word); k += 1 {
			c := word[k]
			if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == ',' || c == '-') {
				valid_dom = false
				break
			}
		}
		if valid_dom {
			loc := at
			for loc > 0 && md_is_email_local_byte(word[loc - 1]) {
				loc -= 1
			}
			if loc < at {
				return word_start + loc
			}
		}
	}
	return cut
}

@(private)
md_repair_partial_closing_fence :: proc(line: string, fence_char: u8) -> bool {
	content, _ := md_strip_container_markers(line)
	if len(content) == 0 || content[0] != fence_char do return false
	i := 0
	for i < len(content) && content[i] == fence_char do i += 1
	for i < len(content) && (content[i] == ' ' || content[i] == '\t') do i += 1
	return i == len(content)
}

@(private)
md_repair_emphasis_start :: proc(src: string, start, end: int) -> int {
	// Start of the last list item within [start, end), or `start`.
	last := start
	pos := start
	for pos < end {
		nl := strings.index_byte(src[pos:end], '\n')
		lend := nl < 0 ? end : pos + nl
		lstr := src[pos:lend]
		// Strip leading spaces/tabs/`>`
		i := 0
		for i < len(lstr) && (lstr[i] == ' ' || lstr[i] == '\t' || lstr[i] == '>') do i += 1
		if i < len(lstr) {
			ch := lstr[i]
			if (ch == '-' || ch == '*' || ch == '+') && i + 1 < len(lstr) && (lstr[i + 1] == ' ' || lstr[i + 1] == '\t') {
				last = pos
			} else if md_is_ascii_digit(ch) {
				j := i
				digits := 0
				for j < len(lstr) && md_is_ascii_digit(lstr[j]) && digits < 9 {
					j += 1
					digits += 1
				}
				if j < len(lstr) && (lstr[j] == '.' || lstr[j] == ')') && j + 1 < len(lstr) && (lstr[j + 1] == ' ' || lstr[j + 1] == '\t') {
					last = pos
				}
			}
		}
		if nl < 0 do break
		pos = lend + 1
	}
	return last
}

@(private)
md_repair_destination_close :: proc(src: string, from, end: int) -> int {
	depth := 0
	for i := from; i < end; i += 1 {
		b := src[i]
		if b == '\\' {
			i += 1
		} else if b == '\n' {
			return -1
		} else if b == '(' {
			depth += 1
		} else if b == ')' {
			if depth == 0 do return i
			depth -= 1
		}
	}
	return -1
}

@(private)
md_repair_held_bracket :: proc(src: string, brackets: []int, end: int) -> int {
	for pos in brackets {
		if end - pos <= MD_MAX_HELD_LINK_TEXT && strings.index_byte(src[pos:end], '\n') < 0 {
			return pos
		}
	}
	return -1
}

@(private)
md_repair_backslashes_before :: proc(src: string, end: int) -> int {
	s := end
	for s > 0 && src[s - 1] == '\\' do s -= 1
	return end - s
}

@(private)
md_repair_delimiter :: proc(src: string, idx, length, text_end: int, openers: ^[dynamic]Md_Opener) {
	marker := src[idx]
	before_r := idx > 0 ? md_prev_rune(src, idx) : rune(' ')
	after_r := idx + length < text_end ? md_next_rune(src, idx + length) : rune(0)

	can_close := !md_is_whitespace(before_r) && (marker != '_' || !md_is_letter_or_digit(after_r))
	if can_close && len(openers^) > 0 && openers^[len(openers^) - 1].ch == marker {
		rest := length
		for rest > 0 && len(openers^) > 0 && openers^[len(openers^) - 1].ch == marker {
			top := &openers^[len(openers^) - 1]
			closed := min(top.count, rest)
			top.count -= closed
			rest -= closed
			if top.count == 0 {
				pop(openers)
			}
		}
		return
	}

	at_end := after_r == 0
	intraword := md_is_letter_or_digit(before_r) && md_is_letter_or_digit(after_r)
	can_open := !md_is_whitespace(after_r) &&
	            !(marker == '_' && md_is_letter_or_digit(before_r)) &&
	            !(marker == '*' && intraword) &&
	            (at_end || (length <= 3 && (marker != '~' || length == 2)))
	if can_open {
		append(openers, Md_Opener{ch = marker, count = length, pos = idx, opening = length})
	}
}

// Matches upstream `repair.js`'s `tableEnd(source, start)`:
// Holds a pipe-started table header until its delimiter row is complete and terminated by `\n`,
// and holds each pipe-started table row until its `\n` arrives.
@(private)
Md_Table_End_Kind :: enum u8 {
	None = 0,
	Header,
	Rows,
}

@(private)
md_strip_quote_markers :: proc(line: string) -> string {
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '>') do i += 1
	return line[i:]
}

@(private)
md_repair_table_end :: proc(src: string, start: int) -> (kind: Md_Table_End_Kind, has_hold: bool, hold_at: int) {
	sub := src[start:]
	// Split on '\n' preserving a trailing empty element when `sub` ends with '\n' (like JS `.split('\n')`)
	lines := make([dynamic]string, 0, 8, context.temp_allocator)
	offsets := make([dynamic]int, 0, 8, context.temp_allocator)
	pos := 0
	for {
		rel := strings.index_byte(sub[pos:], '\n')
		append(&offsets, start + pos)
		if rel < 0 {
			append(&lines, sub[pos:])
			break
		}
		append(&lines, sub[pos:pos + rel])
		pos = pos + rel + 1
	}

	typed := len(lines) - 1
	last := len(lines[typed]) == 0 ? typed : typed + 1
	header := last
	for header > 0 {
		stripped := md_strip_quote_markers(lines[header - 1])
		if len(stripped) > 0 && stripped[0] == '|' {
			header -= 1
		} else {
			break
		}
	}
	if header == last {
		return .None, false, len(src)
	}
	delim := header + 1 < len(lines) ? lines[header + 1] : ""
	if header + 1 >= typed || !md_parse_table_delimiter_row(md_strip_quote_markers(delim), nil, allow_plain_dashes = true) {
		return .Header, true, offsets[header]
	}
	if len(lines[typed]) == 0 {
		return .Rows, false, len(src)
	}
	return .Rows, true, offsets[typed]
}

@(private)
md_repair_once :: proc(src: string, allocator := context.temp_allocator) -> (text: string, held_start: int) {
	if len(src) == 0 do return "", 0

	found, block_start, block_kind, _, has_open_fence, fence_line, fence_ch, _, fence_quoted, blank_after := md_repair_find_last_block(src)
	if !found || (blank_after && !has_open_fence) {
		return src, len(src)
	}

	cut := len(src)
	has_code := false
	code_opener: Md_Opener
	openers := make([dynamic]Md_Opener, 0, 8, context.temp_allocator)

	if has_open_fence {
		// Check if opening fence line has no `\n` yet
		nl_rel := strings.index_byte(src[fence_line:], '\n')
		if nl_rel < 0 {
			cut = fence_line
		} else {
			code_start := fence_line + nl_rel + 1
			last_ls := md_line_start_at(src, len(src))
			code_end := len(src)
			if last_ls >= code_start && md_repair_partial_closing_fence(src[last_ls:], fence_ch) {
				code_end = last_ls
			}
			// If code so far is empty/blank, hold the entire opening fence line so an empty code block doesn't flash.
			code_body := src[code_start:code_end]
			all_blank := true
			for k := 0; k < len(code_body); k += 1 {
				b := code_body[k]
				if b == ' ' || b == '\t' || b == '\n' || b == '\r' || (fence_quoted && b == '>') {
					continue
				}
				all_blank = false
				break
			}
			if all_blank {
				cut = fence_line
			} else {
				cut = code_end
			}
		}
	} else if block_kind != .Code_Block {
		table_kind, table_has_hold, table_hold := md_repair_table_end(src, block_start)
		if table_kind != .None && table_has_hold {
			cut = table_hold
		}

		// Check setext heading underline being typed on the last line
		last_ls := md_line_start_at(src, cut)
		if cut == len(src) && last_ls > block_start && md_setext_underline_level(src[last_ls:cut]) > 0 {
			prev_ls := md_line_start_at(src, last_ls - 1)
			if !md_is_blank_line(src[prev_ls:last_ls - 1]) {
				cut = last_ls
			}
		}

		plain_from := block_start
		if table_kind != .Rows {
			// Scan inline constructs in [block_start, cut)
			emphasis_from := md_repair_emphasis_start(src, block_start, cut)
			text_end := block_start + len(strings.trim_right(src[block_start:cut], " \t\n\r"))
			brackets := make([dynamic]int, 0, 8, context.temp_allocator)
			no_backtick_len: [64]bool
			hold_at := -1

			i := block_start
			for i < cut {
				b := src[i]
				if b == '\\' {
					i = min(i + 2, cut)
					continue
				}
				if b == '`' {
					run := 0
					for i + run < cut && src[i + run] == '`' do run += 1
					found_bt := -1
					if run >= 64 || !no_backtick_len[run] {
						j := i + run
						for j < cut {
							if src[j] == '`' {
								crun := 0
								for j + crun < cut && src[j + crun] == '`' do crun += 1
								if crun == run {
									found_bt = j
									break
								}
								j += crun
								continue
							}
							j += 1
						}
						if found_bt < 0 && run < 64 do no_backtick_len[run] = true
					}
					if found_bt < 0 {
						hb := md_repair_held_bracket(src, brackets[:], cut)
						if hb >= 0 {
							hold_at = hb
						} else {
							has_code = true
							code_opener = Md_Opener{ch = '`', count = run, pos = i, opening = run}
						}
						break
					}
					i = found_bt + run
					plain_from = i
					continue
				}
				if b == '[' {
					pos := (i > block_start && src[i - 1] == '!') ? i - 1 : i
					append(&brackets, pos)
					i += 1
					continue
				}
				if b == ']' {
					if len(brackets) > 0 {
						opening := pop(&brackets)
						if i + 1 < cut && src[i + 1] == '(' {
							dest_close := md_repair_destination_close(src, i + 2, cut)
							if dest_close < 0 {
								hold_at = opening
								break
							}
							i = dest_close + 1
							plain_from = i
							continue
						}
						// `[text]` right at the end may become `[text](...)`
						if i + 1 == cut {
							hold_at = opening
							break
						}
					}
					i += 1
					continue
				}
				if b == '<' {
					// If `<https://...` is unclosed on the last line, hold from `<`
					if md_has_prefix_ci(src[i + 1:cut], "http://") || md_has_prefix_ci(src[i + 1:cut], "https://") || md_has_prefix_ci(src[i + 1:cut], "mailto:") {
						gt := strings.index_byte(src[i + 1:cut], '>')
						nl := strings.index_byte(src[i + 1:cut], '\n')
						if gt < 0 || (nl >= 0 && nl < gt) {
							hold_at = i
							break
						}
						i = i + 1 + gt + 1
						plain_from = i
						continue
					}
					i += 1
					continue
				}
				// Skip completed bare URLs so `_` inside URLs doesn't open emphasis
				if (b == 'h' || b == 'H' || b == 'w' || b == 'W') &&
				   (md_has_prefix_ci(src[i:cut], "http://") || md_has_prefix_ci(src[i:cut], "https://") || md_has_prefix_ci(src[i:cut], "www.")) {
					prev_r := i > 0 ? md_prev_rune(src, i) : rune(0)
					if !md_is_letter_or_digit(prev_r) {
						j := i
						for j < cut {
							r, rlen := utf8.decode_rune_in_string(src[j:cut])
							if rlen <= 0 || r <= 0x20 || r == '<' || r == '`' || md_is_whitespace(r) || md_is_cjk_punct(r) {
								break
							}
							j += rlen
						}
						// Back off trailing emphasis/sentence punctuation so `https://x.com**` still sees `**`
						for j > i && (src[j - 1] == '*' || src[j - 1] == '_' || src[j - 1] == '~') {
							j -= 1
						}
						i = j
						continue
					}
				}
				if b == '*' || b == '_' || b == '~' {
					run := 0
					for i + run < cut && src[i + run] == b do run += 1
					if i >= emphasis_from {
						md_repair_delimiter(src, i, run, text_end, &openers)
					}
					i += run
					continue
				}
				if b < 0x80 {
					i += 1
				} else {
					_, rlen := utf8.decode_rune_in_string(src[i:cut])
					i += max(rlen, 1)
				}
			}

			if hold_at < 0 && !has_code {
				hold_at = md_repair_held_bracket(src, brackets[:], cut)
			}
			if hold_at >= 0 {
				cut = hold_at
			}
			if has_code {
				// Trim partial closing backticks being typed at the end of an open code span
				content_start := code_opener.pos + code_opener.opening
				content := strings.trim_right(src[content_start:cut], " \t\n\r")
				trailing_bt := 0
				for trailing_bt < len(content) && content[len(content) - 1 - trailing_bt] == '`' {
					trailing_bt += 1
				}
				if trailing_bt > 0 {
					cut = content_start + len(content) - trailing_bt
				}
			}

			// Filter out openers past `cut`
			kept_openers := 0
			for op in openers {
				if op.pos < cut {
					openers[kept_openers] = op
					kept_openers += 1
				}
			}
			resize(&openers, kept_openers)
		}

		// Hold incomplete trailing backslash, web URL, or email address being typed
		if !has_code {
			cut = md_repair_end_hold(src, max(block_start, plain_from), cut)
		}
	}

	// Merge code opener with emphasis openers; hold any opener with nothing non-space after it
	if has_code {
		append(&openers, code_opener)
	}
	for len(openers) > 0 {
		top := openers[len(openers) - 1]
		if top.pos >= cut || len(strings.trim_space(src[top.pos + top.opening:cut])) == 0 {
			cut = min(cut, top.pos)
			pop(&openers)
		} else {
			break
		}
	}

	// Hold a last line containing ONLY block markers (`- `, `> `, `## `, `1. `, `- [ ]`, `--`)
	last_ls := md_line_start_at(src, cut)
	if last_ls >= block_start && cut > last_ls && md_is_markers_only_line(src[last_ls:cut]) {
		cut = last_ls
	}

	// Don't let an odd trailing backslash escape the inserted closing markers
	closing_n := len(openers)
	end := cut
	body := len(strings.trim_right(src[:end], " \t\n\r"))
	for {
		for closing_n > 0 && openers[closing_n - 1].pos >= end {
			closing_n -= 1
		}
		if closing_n == 0 do break
		first := openers[closing_n - 1]
		if first.ch == '`' || md_repair_backslashes_before(src, body) % 2 == 0 {
			break
		}
		end = body - 1
		body = len(strings.trim_right(src[:end], " \t\n\r"))
	}

	if closing_n == 0 {
		return src[:end], end
	}

	out_b: strings.Builder
	strings.builder_init(&out_b, 0, end + 16, allocator)
	strings.write_string(&out_b, src[:body])
	for k := closing_n - 1; k >= 0; k -= 1 {
		op := openers[k]
		for _ in 0 ..< op.count {
			strings.write_byte(&out_b, op.ch)
		}
	}
	strings.write_string(&out_b, src[body:end])
	return strings.to_string(out_b), end
}

// Repairs the open tail of a streaming Markdown message so half-typed syntax never flashes:
// - Closes unclosed bold/italic/strikethrough/inline code before trailing spaces;
// - Holds back half-typed links `[text](…`, markers-only lines (`- `, `> `, `## `),
//   opening fences with no code yet, partial closing fences, and potential setext underlines (`-`, `=`).
md_repair_open_end :: proc(source: string, allocator := context.allocator) -> Md_Repaired_End {
	if len(source) == 0 {
		return Md_Repaired_End{}
	}
	norm := md_normalize_line_breaks(source, context.temp_allocator)

	// Repair ONLY the last top-level block (matching upstream `blocks.update` + `parseBlock(..., open: block === growing)`):
	// multi-pass holds (e.g. `~[docs` -> `[docs` then `~`) run within that block and never back up into earlier completed blocks.
	found, block_start, _, _, _, _, _, _, _, _ := md_repair_find_last_block(norm)
	if !found {
		return Md_Repaired_End{text = strings.clone(norm, allocator)}
	}
	prefix := norm[:block_start]
	block_src := norm[block_start:]

	kept := block_src
	repaired_txt, held_at := md_repair_once(kept, context.temp_allocator)
	for pass := 1; pass < MD_REPAIR_MAX_PASSES && held_at < len(kept); pass += 1 {
		kept = kept[:held_at]
		if len(kept) == 0 {
			repaired_txt = ""
			held_at = 0
			break
		}
		repaired_txt, held_at = md_repair_once(kept, context.temp_allocator)
	}

	full_held_at := block_start + held_at
	out_text := len(prefix) > 0 ? strings.concatenate({prefix, repaired_txt}, allocator) : strings.clone(repaired_txt, allocator)
	return Md_Repaired_End{
		text = out_text,
		held = full_held_at < len(norm) ? strings.clone(norm[full_held_at:], allocator) : "",
	}
}

// ============================================================================
// B3/B4/B5/B6: Cached Layout, Incremental Reuse, Virtualization & Rendering
// ============================================================================

MD_BODY_FONT_SIZE      :: f32(12.0)
MD_BODY_LINE_HEIGHT    :: f32(20.0)
MD_H1_FONT_SIZE        :: f32(18.0)
MD_H2_FONT_SIZE        :: f32(16.0)
MD_H3_FONT_SIZE        :: f32(13.5)
MD_HEADING_LINE_MULT   :: f32(1.3)
MD_INLINE_CODE_SIZE    :: f32(10.5)
MD_INLINE_CODE_PAD_X   :: f32(5.0)
MD_INLINE_CODE_PAD_Y   :: f32(1.0)
MD_INLINE_CODE_RADIUS  :: f32(4.0)
MD_CODE_FONT_SIZE      :: f32(11.0)
MD_CODE_LINE_HEIGHT    :: f32(18.0)
MD_CODE_HEADER_HEIGHT  :: f32(28.0)
MD_CODE_PAD_X          :: f32(12.0)
MD_CODE_PAD_Y          :: f32(8.0)
MD_CODE_RADIUS         :: f32(6.0)
MD_LIST_INDENT         :: f32(18.0)
MD_LIST_MARKER_GAP     :: f32(8.0)
MD_LIST_ITEM_GAP       :: f32(6.0)
MD_QUOTE_BAR_W         :: f32(2.0)
MD_QUOTE_INDENT        :: f32(10.0)
MD_PARA_GAP            :: f32(8.0)
MD_HEADING_TOP_GAP     :: f32(14.0)
MD_HEADING_BOT_GAP     :: f32(6.0)
MD_HR_GAP              :: f32(10.0)
MD_TASK_BOX_SIZE       :: f32(13.0)
MD_OVERSCAN_DP         :: f32(140.0)
MD_TABLE_FONT_SIZE     :: f32(11.0)
MD_TABLE_LINE_HEIGHT   :: f32(18.0)
MD_TABLE_CELL_PAD_Y    :: f32(5.0)
MD_TABLE_CELL_PAD_R    :: f32(8.0)
MD_TABLE_HSCROLL_H     :: f32(10.0)
MD_TABLE_HSCROLL_BAR_H :: f32(4.0)
MD_TABLE_FIRST_COL_MAX :: 24
MD_TABLE_OTHER_COL_MAX :: 16
MD_TABLE_MIN_COL_W     :: f32(32.0)

Md_Stats :: struct {
	parse_blocks: u64,
	wrap_blocks:  u64,
	plain_wraps:  u64,
}

Md_Layout_Run :: struct {
	x0:          f32,
	x1:          f32,
	text_x:      f32,
	text_y:      f32,
	font_size:   f32,
	text_start:  u32, // byte range inside `Md_Cached_Block.plain_text` (reused by S5-D selection)
	text_end:    u32,
	bold:        bool,
	italic:      bool,
	strike:      bool,
	is_mono:     bool,
	has_code_bg: bool,
	is_muted:    bool,
	is_heading:  bool,
	link_id:     u32, // 0 if not a link
	link_idx:    i32, // index into `Md_Cached_Block.links`, or -1
}

Md_Layout_Line :: struct {
	x0:         f32, // left text origin relative to block x0 (for empty-line selection rect)
	y0:         f32, // relative to top-level block y0
	y1:         f32,
	text_y:     f32,
	font_size:  f32,
	text_start: u32, // byte range inside `Md_Cached_Block.plain_text` (reused by S5-D selection)
	text_end:   u32,
	run_start:  u32,
	run_count:  u32,
}

Md_Decoration_Kind :: enum u8 {
	Quote_Bar = 0,
	Thematic_Rule,
	List_Bullet,
	List_Number,
	Task_Checkbox,
}

Md_Decoration :: struct {
	kind:      Md_Decoration_Kind,
	x0:        f32,
	y0:        f32,
	x1:        f32,
	y1:        f32,
	font_size: f32,
	checked:   bool,
	text:      string, // owned for .List_Number
}

Md_Layout_Code_Box :: struct {
	x0:          f32,
	y0:          f32,
	x1:          f32,
	y1:          f32,
	header_y1:   f32,
	language:    string, // owned copy
	code:        string, // owned raw code (without fences) for B5 Copy
}

Md_Layout_Link :: struct {
	link_id:   u32,
	url:       string, // owned normalized safe href
	label:     string, // owned display text for A11y `.Button`
	seg_start: u32,
	seg_count: u32,
}

Md_Link_Seg :: struct {
	link_idx:    u32,
	x0:          f32,
	y0:          f32,
	x1:          f32,
	y1:          f32,
	underline_y: f32,
}

Md_Layout_Table_Cell :: struct {
	col_idx:    int,
	row_idx:    int, // 0 = header, 1.. = body
	x0, x1:     f32, // relative to table content x0 (before scroll_x)
	y0, y1:     f32, // relative to block y0
	text_start: u32, // byte range inside `Md_Cached_Block.plain_text`
	text_end:   u32,
	line_start: u32,
	line_count: u32,
	seg_start:  u32,
	seg_count:  u32,
}

Md_Layout_Table :: struct {
	x0, y0, x1, y1: f32, // viewport box in block coordinates (`y1` includes bottom h-scrollbar track when overflowing)
	content_w:      f32, // total sum of column widths
	table_h:        f32, // height of header + body rows (excluding h-scrollbar track)
	has_hscroll:    bool,
	table_ordinal:  int, // stable 0-based ordinal within entry for persistent scroll_x
	col_x:          [dynamic]f32,
	row_y:          [dynamic]f32,
	cells:          [dynamic]Md_Layout_Table_Cell,
	lines:          [dynamic]Md_Layout_Line,
	runs:           [dynamic]Md_Layout_Run,
	link_segs:      [dynamic]Md_Link_Seg,
}

Md_Table_HScroll_Drag :: struct {
	active:     bool,
	key:        string,
	grab_off_x: f32,
}

Md_List_Item_Meta :: struct {
	text_start:   u32,
	text_end:     u32,
	indent_cols:  u16,    // cumulative indentation columns from parent list markers
	marker_width: u16,    // width of this item's own list marker (`- ` => 2, `1. ` => 3, `10. ` => 4)
	prefix:       string, // owned: "- ", "1. ", "- [ ] ", "- [x] "
}

@(private)
md_list_item_marker_width :: proc(blk: ^Md_Block, it: ^Md_List_Item, item_idx: int) -> int {
	if it.is_task || !blk.ordered {
		return 2
	}
	num := blk.list_start + item_idx
	digits := 1
	v := num
	if v < 0 {
		digits += 1
		v = -v
	}
	for v >= 10 {
		digits += 1
		v /= 10
	}
	return digits + 2 // "<digits>. "
}

@(private)
md_list_item_prefix :: proc(blk: ^Md_Block, it: ^Md_List_Item, item_idx: int, allocator := context.allocator) -> (prefix: string, marker_width: int) {
	if it.is_task {
		return strings.clone(it.checked ? "- [x] " : "- [ ] ", allocator), 2
	}
	if blk.ordered {
		pref := fmt.aprintf("%d. ", blk.list_start + item_idx, allocator = allocator)
		return pref, len(pref)
	}
	return strings.clone("- ", allocator), 2
}

Md_Code_Range :: struct {
	text_start: u32,
	text_end:   u32,
	language:   string, // owned
}

Md_Cached_Block :: struct {
	raw_source:  string,
	settled:     bool,
	ast:         Md_Block,

	laid_out:    bool,
	layout_w:    f32,
	layout_dpi:  f32,
	height:      f32,
	y0:          f32, // relative to entry body top
	y1:          f32,

	plain_text:  string,
	list_items:  [dynamic]Md_List_Item_Meta,
	code_ranges: [dynamic]Md_Code_Range,
	lines:       [dynamic]Md_Layout_Line,
	runs:        [dynamic]Md_Layout_Run,
	decorations: [dynamic]Md_Decoration,
	code_blocks: [dynamic]Md_Layout_Code_Box,
	tables:      [dynamic]Md_Layout_Table,
	links:       [dynamic]Md_Layout_Link,
	link_segs:   [dynamic]Md_Link_Seg,
}

Md_Entry_Cache :: struct {
	valid:           bool,
	content_version: u64,
	streaming:       bool,
	avail_w:         f32,
	dpi_scale:       f32,
	total_height:    f32,
	next_link_id:    u32,
	blocks:          [dynamic]Md_Cached_Block,
}

Md_Pressed_Link :: struct {
	active:    bool,
	entry_key: string,
	block_idx: int,
	link_id:   u32,
	url:       string,
}

Md_Body_Frame_Data :: struct {
	sh:                ^Shell,
	cache:             ^Md_Entry_Cache,
	entry_key:         string, // frame-arena string
	entry_idx:         int,
	source_text:       string, // points into live `store.transcript_entries[idx].text`
	content_version:   u64,
	streaming:         bool,
	body_box:          ^UI_Box,
	hovered_block_idx: int,
	hovered_link_id:   u32,
}

// Cached plain-text line wrap for user messages, thinking text, and tool outputs (B3).
Plain_Wrap_Cache :: struct {
	valid:           bool,
	content_version: u64,
	avail_w:         f32,
	font:            UI_Font_Spec,
	dpi_scale:       f32,
	line_h:          f32,
	total_height:    f32,
	lines:           [dynamic]UI_Wrap_Span,
}

Plain_Wrap_Frame_Data :: struct {
	sh:              ^Shell,
	cache:           ^Plain_Wrap_Cache,
	entry_key:       string, // frame-arena string
	entry_idx:       int,
	part:            Transcript_Part,
	source_text:     string,
	content_version: u64,
	font:            UI_Font_Spec,
	color:           Color,
}

md_pressed_link_clear :: proc(pl: ^Md_Pressed_Link) {
	pl.active = false
	if len(pl.entry_key) > 0 {
		delete(pl.entry_key)
		pl.entry_key = ""
	}
	if len(pl.url) > 0 {
		delete(pl.url)
		pl.url = ""
	}
	pl.block_idx = -1
	pl.link_id = 0
}

md_table_hscroll_drag_clear :: proc(d: ^Md_Table_HScroll_Drag) {
	d.active = false
	if len(d.key) > 0 {
		delete(d.key)
		d.key = ""
	}
	d.grab_off_x = 0
}

md_layout_table_destroy :: proc(t: ^Md_Layout_Table) {
	delete(t.col_x)
	delete(t.row_y)
	delete(t.cells)
	delete(t.lines)
	delete(t.runs)
	delete(t.link_segs)
	t^ = {}
}

md_cached_block_clear_layout :: proc(cb: ^Md_Cached_Block) {
	if len(cb.plain_text) > 0 {
		delete(cb.plain_text)
		cb.plain_text = ""
	}
	for &li in cb.list_items {
		if len(li.prefix) > 0 do delete(li.prefix)
	}
	clear(&cb.list_items)
	for &cr in cb.code_ranges {
		if len(cr.language) > 0 do delete(cr.language)
	}
	clear(&cb.code_ranges)
	clear(&cb.lines)
	clear(&cb.runs)
	for &d in cb.decorations {
		if len(d.text) > 0 do delete(d.text)
	}
	clear(&cb.decorations)
	for &c in cb.code_blocks {
		if len(c.language) > 0 do delete(c.language)
		if len(c.code) > 0 do delete(c.code)
	}
	clear(&cb.code_blocks)
	for &tb in cb.tables {
		md_layout_table_destroy(&tb)
	}
	clear(&cb.tables)
	for &l in cb.links {
		if len(l.url) > 0 do delete(l.url)
		if len(l.label) > 0 do delete(l.label)
	}
	clear(&cb.links)
	clear(&cb.link_segs)
	cb.laid_out = false
	cb.height = 0
}

md_cached_block_destroy :: proc(cb: ^Md_Cached_Block) {
	if len(cb.raw_source) > 0 do delete(cb.raw_source)
	md_block_destroy(&cb.ast)
	md_cached_block_clear_layout(cb)
	delete(cb.list_items)
	delete(cb.code_ranges)
	delete(cb.lines)
	delete(cb.runs)
	delete(cb.decorations)
	delete(cb.code_blocks)
	delete(cb.tables)
	delete(cb.links)
	delete(cb.link_segs)
	cb^ = {}
}

md_entry_cache_destroy :: proc(ec: ^Md_Entry_Cache) {
	for &cb in ec.blocks {
		md_cached_block_destroy(&cb)
	}
	delete(ec.blocks)
	ec^ = {}
}

plain_wrap_cache_destroy :: proc(pc: ^Plain_Wrap_Cache) {
	delete(pc.lines)
	pc^ = {}
}

// ============================================================================
// Block & Inline Layout Engine (B3 + B4)
// ============================================================================

@(private)
md_block_gap :: proc(prev_kind, cur_kind: Md_Block_Kind, in_list_item: bool) -> f32 {
	if cur_kind == .Heading do return MD_HEADING_TOP_GAP
	if prev_kind == .Heading do return MD_HEADING_BOT_GAP
	if prev_kind == .Thematic_Break || cur_kind == .Thematic_Break do return MD_HR_GAP
	if in_list_item do return MD_LIST_ITEM_GAP
	return MD_PARA_GAP
}

@(private)
Md_Layout_Builder :: struct {
	ctx:          ^UI_Context,
	cb:           ^Md_Cached_Block,
	plain_b:      strings.Builder,
	link_map:     map[u32]int, // link_id -> index in `cb.links`
	link_labels:  [dynamic]strings.Builder,
	total_w:      f32,
	// Per-block rune width caches (temp allocated)
	rc_body:      UI_Rune_Width_Cache,
	rc_body_b:    UI_Rune_Width_Cache,
	rc_icode:     UI_Rune_Width_Cache,
	rc_code:      UI_Rune_Width_Cache,
	rc_body_init: bool,
	rc_body_b_in: bool,
	rc_icode_in:  bool,
	rc_code_init: bool,
}

@(private)
md_lb_measure_rune :: proc(lb: ^Md_Layout_Builder, font: UI_Font_Spec, r: rune, r_str: string) -> f32 {
	if font.is_mono && abs(font.size_dp - MD_CODE_FONT_SIZE) < 0.05 {
		if !lb.rc_code_init {
			ui_rune_width_cache_init(&lb.rc_code, font, context.temp_allocator)
			lb.rc_code_init = true
		}
		return ui_rune_width_cached(lb.ctx, &lb.rc_code, r, r_str)
	}
	if font.is_mono && abs(font.size_dp - MD_INLINE_CODE_SIZE) < 0.05 {
		if !lb.rc_icode_in {
			ui_rune_width_cache_init(&lb.rc_icode, font, context.temp_allocator)
			lb.rc_icode_in = true
		}
		return ui_rune_width_cached(lb.ctx, &lb.rc_icode, r, r_str)
	}
	if !font.is_mono && abs(font.size_dp - MD_BODY_FONT_SIZE) < 0.05 {
		if font.weight >= 600 {
			if !lb.rc_body_b_in {
				ui_rune_width_cache_init(&lb.rc_body_b, font, context.temp_allocator)
				lb.rc_body_b_in = true
			}
			return ui_rune_width_cached(lb.ctx, &lb.rc_body_b, r, r_str)
		}
		if !lb.rc_body_init {
			ui_rune_width_cache_init(&lb.rc_body, font, context.temp_allocator)
			lb.rc_body_init = true
		}
		return ui_rune_width_cached(lb.ctx, &lb.rc_body, r, r_str)
	}
	return ui_measure_text(lb.ctx, r_str, font)
}

@(private)
md_lb_ensure_link :: proc(lb: ^Md_Layout_Builder, link_id: u32, url: string) -> i32 {
	if link_id == 0 || len(url) == 0 do return -1
	if idx, ok := lb.link_map[link_id]; ok {
		return i32(idx)
	}
	idx := len(lb.cb.links)
	append(&lb.cb.links, Md_Layout_Link{
		link_id = link_id,
		url     = strings.clone(url),
	})
	lb.link_map[link_id] = idx
	sb: strings.Builder
	strings.builder_init(&sb, 0, 32, context.temp_allocator)
	append(&lb.link_labels, sb)
	return i32(idx)
}

// Lays out inline spans into `lb.cb.lines` and `lb.cb.runs` starting at `(x_indent, y_cur)`.
// C6: Line break positions are decided across the whole logical paragraph regardless of style
// boundaries so punctuation never starts a line (`**重点**，`), opening brackets never dangle at
// line end (`（**重点**）`), and words never split mid-word across style switches (`**bold**ly`).
// Returns the new Y coordinate after the laid-out lines.
// Matches upstream `text-width.js`: East Asian Wide / Fullwidth and emoji take 2 character cells.
@(private)
md_rune_cell_width :: proc(r: rune) -> int {
	// Combining marks, variation selectors, zero-width joiner
	if (r >= 0x0300 && r <= 0x036F) || r == 0x200D || r == 0x200C || r == 0xFE0E || r == 0xFE0F {
		return 0
	}
	if (r >= 0x1100 && r <= 0x115F) ||
	   r == 0x231A || r == 0x231B || r == 0x2329 || r == 0x232A ||
	   (r >= 0x2E80 && r <= 0x303E) ||
	   (r >= 0x3041 && r <= 0x33FF) ||
	   (r >= 0x3400 && r <= 0x4DBF) ||
	   (r >= 0x4E00 && r <= 0x9FFF) ||
	   (r >= 0xA000 && r <= 0xA4CF) ||
	   (r >= 0xA960 && r <= 0xA97F) ||
	   (r >= 0xAC00 && r <= 0xD7A3) ||
	   (r >= 0xF900 && r <= 0xFAFF) ||
	   (r >= 0xFE10 && r <= 0xFE19) ||
	   (r >= 0xFE30 && r <= 0xFE6F) ||
	   (r >= 0xFF00 && r <= 0xFF60) ||
	   (r >= 0xFFE0 && r <= 0xFFE6) ||
	   (r >= 0x16FE0 && r <= 0x18CFF) ||
	   (r >= 0x1B000 && r <= 0x1B2FF) ||
	   (r >= 0x1F300 && r <= 0x1FAFF) ||
	   (r >= 0x20000 && r <= 0x3FFFD) {
		return 2
	}
	return 1
}

md_text_width_cells :: proc(text: string) -> int {
	widest := 0
	cur := 0
	for r in text {
		if r == '\n' {
			if cur > widest do widest = cur
			cur = 0
			continue
		}
		cur += md_rune_cell_width(r)
	}
	if cur > widest do widest = cur
	return widest
}

@(private)
md_spans_width_cells :: proc(spans: []Md_Span) -> int {
	widest := 0
	cur := 0
	for sp in spans {
		if sp.is_break {
			if cur > widest do widest = cur
			cur = 0
			continue
		}
		for r in sp.text {
			if r == '\n' {
				if cur > widest do widest = cur
				cur = 0
				continue
			}
			cur += md_rune_cell_width(r)
		}
	}
	if cur > widest do widest = cur
	return widest
}

@(private)
md_spans_natural_px :: proc(lb: ^Md_Layout_Builder, spans: []Md_Span, font_size: f32) -> f32 {
	code_size := min(MD_INLINE_CODE_SIZE, font_size * 0.875)
	code_font := UI_Font_Spec{size_dp = code_size, weight = 400, is_mono = true}
	pad2 := MD_INLINE_CODE_PAD_X * 2.0
	widest: f32 = 0.0
	cur: f32 = 0.0
	for sp in spans {
		if sp.is_break {
			if cur > widest do widest = cur
			cur = 0.0
			continue
		}
		if len(sp.text) == 0 do continue
		if sp.code {
			cur += ui_measure_text(lb.ctx, sp.text, code_font) + pad2
		} else {
			rf := UI_Font_Spec{size_dp = font_size, weight = sp.bold ? 600 : 400, is_mono = false}
			cur += ui_measure_text(lb.ctx, sp.text, rf)
		}
	}
	if cur > widest do widest = cur
	return widest
}

@(private)
md_lb_layout_inlines :: proc(
	lb: ^Md_Layout_Builder,
	spans: []Md_Span,
	x_indent: f32,
	y_start: f32,
	font_size: f32,
	line_h: f32,
	base_weight: i32,
	is_muted: bool,
	is_heading: bool,
	avail_w_override: f32 = 0.0,
	out_lines_ptr: ^[dynamic]Md_Layout_Line = nil,
	out_runs_ptr: ^[dynamic]Md_Layout_Run = nil,
	out_segs_ptr: ^[dynamic]Md_Link_Seg = nil,
	align: Md_Table_Align = .None,
) -> f32 {
	out_lines := out_lines_ptr != nil ? out_lines_ptr : &lb.cb.lines
	out_runs := out_runs_ptr != nil ? out_runs_ptr : &lb.cb.runs
	out_segs := out_segs_ptr != nil ? out_segs_ptr : &lb.cb.link_segs
	avail_w := avail_w_override > 0 ? max(16.0, avail_w_override) : max(48.0, lb.total_w - x_indent)
	half_leading := max(0.0, (line_h - font_size) * 0.5)
	code_size := min(MD_INLINE_CODE_SIZE, font_size * 0.875)
	if abs(font_size - MD_BODY_FONT_SIZE) < 0.05 {
		code_size = MD_INLINE_CODE_SIZE
	}
	code_y_off := (font_size - code_size) * 0.84
	code_font := UI_Font_Spec{size_dp = code_size, weight = 400, is_mono = true}
	pad2 := MD_INLINE_CODE_PAD_X * 2.0

	Pending_Run :: struct {
		x0, x1:      f32,
		text_x:      f32,
		text_y_off:  f32,
		font_size:   f32,
		text_start:  u32,
		text_end:    u32,
		bold:        bool,
		italic:      bool,
		strike:      bool,
		is_mono:     bool,
		has_code_bg: bool,
		link_id:     u32,
		link_idx:    i32,
	}

	Md_Atom :: struct {
		r:        rune,
		span_idx: int,
		b0, b1:   u32,
		plain_b0: u32, // width-independent byte range in `lb.plain_b`
		plain_b1: u32,
		width:    f32,
		is_code:  bool,
	}

	// Register links & collect link labels in span order first so link order is deterministic.
	span_link_idx := make([]i32, len(spans), context.temp_allocator)
	for sp, si in spans {
		if sp.is_break || len(sp.text) == 0 {
			span_link_idx[si] = -1
			continue
		}
		lidx := md_lb_ensure_link(lb, sp.link_id, sp.link_url)
		span_link_idx[si] = lidx
		if lidx >= 0 {
			strings.write_string(&lb.link_labels[lidx], sp.text)
		}
	}

	line_runs := make([dynamic]Pending_Run, 0, 8, context.temp_allocator)
	atoms := make([dynamic]Md_Atom, 0, 64, context.temp_allocator)
	cur_y := y_start
	emitted_any_line := false

	flush_line :: proc(
		lb: ^Md_Layout_Builder,
		out_lines: ^[dynamic]Md_Layout_Line,
		out_runs: ^[dynamic]Md_Layout_Run,
		out_segs: ^[dynamic]Md_Link_Seg,
		line_runs: ^[dynamic]Pending_Run,
		cur_y: ^f32,
		x_indent, avail_w, font_size, line_h, half_leading: f32,
		is_muted, is_heading: bool,
		align: Md_Table_Align,
		emitted_any: ^bool,
	) {
		text_y := cur_y^ + half_leading - 0.25
		run_start := u32(len(out_runs^))
		line_t0 := u32(strings.builder_len(lb.plain_b))
		line_t1 := line_t0
		shift_x: f32 = 0.0
		if len(line_runs^) > 0 {
			line_t0 = line_runs^[0].text_start
			line_t1 = line_runs^[len(line_runs^) - 1].text_end
			if align == .Center || align == .Right {
				line_w := max(0.0, line_runs^[len(line_runs^) - 1].x1 - x_indent)
				slack := max(0.0, avail_w - line_w)
				shift_x = align == .Right ? slack : slack * 0.5
			}
		}

		prev_link_idx: i32 = -1
		prev_seg_idx := -1

		for pr in line_runs^ {
			ry := text_y + pr.text_y_off
			rx0 := pr.x0 + shift_x
			rx1 := pr.x1 + shift_x
			append(out_runs, Md_Layout_Run{
				x0          = rx0,
				x1          = rx1,
				text_x      = pr.text_x + shift_x,
				text_y      = ry,
				font_size   = pr.font_size,
				text_start  = pr.text_start,
				text_end    = pr.text_end,
				bold        = pr.bold,
				italic      = pr.italic,
				strike      = pr.strike,
				is_mono     = pr.is_mono,
				has_code_bg = pr.has_code_bg,
				is_muted    = is_muted,
				is_heading  = is_heading,
				link_id     = pr.link_id,
				link_idx    = pr.link_idx,
			})
			if pr.link_idx >= 0 {
				if pr.link_idx == prev_link_idx && prev_seg_idx >= 0 {
					out_segs^[prev_seg_idx].x1 = max(out_segs^[prev_seg_idx].x1, rx1)
				} else {
					prev_seg_idx = len(out_segs^)
					prev_link_idx = pr.link_idx
					append(out_segs, Md_Link_Seg{
						link_idx    = u32(pr.link_idx),
						x0          = rx0,
						y0          = cur_y^,
						x1          = rx1,
						y1          = cur_y^ + line_h,
						underline_y = text_y + font_size * 0.96,
					})
				}
			} else {
				prev_link_idx = -1
				prev_seg_idx = -1
			}
		}

		append(out_lines, Md_Layout_Line{
			x0         = x_indent + shift_x,
			y0         = cur_y^,
			y1         = cur_y^ + line_h,
			text_y     = text_y,
			font_size  = font_size,
			text_start = line_t0,
			text_end   = line_t1,
			run_start  = run_start,
			run_count  = u32(len(line_runs^)),
		})
		clear(line_runs)
		cur_y^ += line_h
		emitted_any^ = true
	}

	emit_atom_range :: proc(
		lb: ^Md_Layout_Builder,
		spans: []Md_Span,
		span_link_idx: []i32,
		atoms: []Md_Atom,
		r0, r1: int,
		line_runs: ^[dynamic]Pending_Run,
		x_indent, font_size, code_size, code_y_off, pad2: f32,
		base_weight: i32,
		code_font: UI_Font_Spec,
	) {
		cur_x: f32 = 0.0
		k := r0
		for k < r1 {
			si := atoms[k].span_idx
			end_k := k + 1
			for end_k < r1 && atoms[end_k].span_idx == si {
				end_k += 1
			}
			sp := spans[si]
			piece := sp.text[atoms[k].b0:atoms[end_k - 1].b1]
			lidx := span_link_idx[si]

			// D6: Reference pre-populated width-independent `lb.plain_b` byte offsets directly.
			t0 := atoms[k].plain_b0
			t1 := atoms[end_k - 1].plain_b1

			if sp.code {
				pw := ui_measure_text(lb.ctx, piece, code_font)
				append(line_runs, Pending_Run{
					x0          = x_indent + cur_x,
					x1          = x_indent + cur_x + pw + pad2,
					text_x      = x_indent + cur_x + MD_INLINE_CODE_PAD_X,
					text_y_off  = code_y_off,
					font_size   = code_size,
					text_start  = t0,
					text_end    = t1,
					bold        = sp.bold,
					italic      = sp.italic,
					strike      = sp.strike,
					is_mono     = true,
					has_code_bg = true,
					link_id     = sp.link_id,
					link_idx    = lidx,
				})
				cur_x += pw + pad2
			} else {
				eff_weight: i32 = sp.bold ? 600 : base_weight
				run_font := UI_Font_Spec{size_dp = font_size, weight = eff_weight, is_mono = false}
				pw := ui_measure_text(lb.ctx, piece, run_font)
				append(line_runs, Pending_Run{
					x0         = x_indent + cur_x,
					x1         = x_indent + cur_x + pw,
					text_x     = x_indent + cur_x,
					text_y_off = 0,
					font_size  = font_size,
					text_start = t0,
					text_end   = t1,
					bold       = sp.bold || (base_weight >= 600),
					italic     = sp.italic,
					strike     = sp.strike,
					link_id    = sp.link_id,
					link_idx   = lidx,
				})
				cur_x += pw
			}
			k = end_k
		}
	}

	// Process spans split by explicit `.is_break` boundaries into logical paragraphs.
	si := 0
	for {
		clear(&atoms)
		hit_break := false
		for si < len(spans) {
			sp := spans[si]
			if sp.is_break {
				hit_break = true
				si += 1
				break
			}
			if len(sp.text) > 0 {
				run_font: UI_Font_Spec
				if sp.code {
					run_font = code_font
				} else {
					run_font = UI_Font_Spec{size_dp = font_size, weight = sp.bold ? 600 : base_weight, is_mono = false}
				}
				bi := 0
				for bi < len(sp.text) {
					r, rlen := utf8.decode_rune_in_string(sp.text[bi:])
					if rlen <= 0 do rlen = 1
					r_slice := sp.text[bi:bi + rlen]
					rw := md_lb_measure_rune(lb, run_font, r, r_slice)
					pb0 := u32(strings.builder_len(lb.plain_b))
					strings.write_string(&lb.plain_b, r_slice)
					pb1 := u32(strings.builder_len(lb.plain_b))
					append(&atoms, Md_Atom{
						r        = r,
						span_idx = si,
						b0       = u32(bi),
						b1       = u32(bi + rlen),
						plain_b0 = pb0,
						plain_b1 = pb1,
						width    = rw,
						is_code  = sp.code,
					})
					bi += rlen
				}
			}
			si += 1
		}

		if len(atoms) == 0 {
			if hit_break {
				flush_line(lb, out_lines, out_runs, out_segs, &line_runs, &cur_y, x_indent, avail_w, font_size, line_h, half_leading, is_muted, is_heading, align, &emitted_any_line)
				strings.write_byte(&lb.plain_b, '\n')
			}
		} else {
			start := 0
			for start < len(atoms) {
				last_ok := start
				last_break := start
				accum_w: f32 = 0.0
				cut := len(atoms)
				broke := false

				for k := start; k < len(atoms); k += 1 {
					if k > start {
						if accum_w <= avail_w {
							last_ok = k
							prev_prev_r := k >= start + 2 ? atoms[k - 2].r : rune(0)
							if can_break_between(prev_prev_r, atoms[k - 1].r, atoms[k].r) {
								last_break = k
							}
						} else {
							if last_break > start {
								cut = last_break
							} else if last_ok > start {
								cut = last_ok
							} else {
								cut = k
							}
							broke = true
							break
						}
					}

					// Account for inline-code pill horizontal padding once per visual code run on this line
					if atoms[k].is_code && (k == start || !atoms[k - 1].is_code || atoms[k].span_idx != atoms[k - 1].span_idx) {
						accum_w += pad2
					}
					accum_w += atoms[k].width
				}

				if !broke {
					if accum_w <= avail_w {
						cut = len(atoms)
					} else if last_break > start {
						cut = last_break
						broke = true
					} else if last_ok > start {
						cut = last_ok
						broke = true
					} else {
						cut = min(len(atoms), start + 1)
						broke = true
					}
				}

				if cut <= start {
					cut = min(len(atoms), start + 1)
				}

				seg_end := cut
				if broke {
					for seg_end > start && !atoms[seg_end - 1].is_code && (atoms[seg_end - 1].r == ' ' || atoms[seg_end - 1].r == '\t') {
						seg_end -= 1
					}
				}

				emit_atom_range(lb, spans, span_link_idx, atoms[:], start, seg_end, &line_runs, x_indent, font_size, code_size, code_y_off, pad2, base_weight, code_font)
				flush_line(lb, out_lines, out_runs, out_segs, &line_runs, &cur_y, x_indent, avail_w, font_size, line_h, half_leading, is_muted, is_heading, align, &emitted_any_line)

				next_start := cut
				if broke {
					for next_start < len(atoms) && !atoms[next_start].is_code && (atoms[next_start].r == ' ' || atoms[next_start].r == '\t') {
						next_start += 1
					}
				}
				start = next_start
			}

			if hit_break {
				strings.write_byte(&lb.plain_b, '\n')
			}
		}

		if si >= len(spans) && !hit_break {
			break
		}
	}

	if !emitted_any_line {
		flush_line(lb, out_lines, out_runs, out_segs, &line_runs, &cur_y, x_indent, avail_w, font_size, line_h, half_leading, is_muted, is_heading, align, &emitted_any_line)
	}
	return cur_y
}

@(private)
md_lb_layout_block :: proc(
	lb: ^Md_Layout_Builder,
	blk: ^Md_Block,
	x_indent: f32,
	y_start: f32,
	in_quote: bool,
	in_list_item: bool,
	list_indent: int = 0,
) -> f32 {
	switch blk.kind {
	case .Paragraph:
		return md_lb_layout_inlines(
			lb, blk.inlines[:], x_indent, y_start,
			MD_BODY_FONT_SIZE, MD_BODY_LINE_HEIGHT, 400,
			is_muted = in_quote, is_heading = false,
		)

	case .Heading:
		fs := MD_H3_FONT_SIZE
		if blk.heading_level == 1 {
			fs = MD_H1_FONT_SIZE
		} else if blk.heading_level == 2 {
			fs = MD_H2_FONT_SIZE
		}
		lh := math.round(fs * MD_HEADING_LINE_MULT * 10.0) / 10.0
		return md_lb_layout_inlines(
			lb, blk.inlines[:], x_indent, y_start,
			fs, lh, 600,
			is_muted = false, is_heading = true,
		)

	case .Thematic_Break:
		append(&lb.cb.decorations, Md_Decoration{
			kind = .Thematic_Rule,
			x0   = x_indent,
			y0   = y_start,
			x1   = lb.total_w,
			y1   = y_start + 1.0,
		})
		return y_start + 1.0

	case .Block_Quote:
		inner_x := x_indent + MD_QUOTE_BAR_W + MD_QUOTE_INDENT
		cur_y := y_start
		prev_kind := Md_Block_Kind.Paragraph
		emitted_any := false
		for &ch, ci in blk.children {
			if ci > 0 {
				cur_y += md_block_gap(prev_kind, ch.kind, false)
			}
			before_len := strings.builder_len(lb.plain_b)
			if emitted_any {
				strings.write_string(&lb.plain_b, "\n\n")
			}
			after_sep := strings.builder_len(lb.plain_b)
			cur_y = md_lb_layout_block(lb, &ch, inner_x, cur_y, in_quote = true, in_list_item = false, list_indent = list_indent)
			if strings.builder_len(lb.plain_b) == after_sep {
				resize(&lb.plain_b.buf, before_len)
			} else {
				emitted_any = true
			}
			prev_kind = ch.kind
		}
		if cur_y <= y_start {
			cur_y = y_start + MD_BODY_LINE_HEIGHT
		}
		append(&lb.cb.decorations, Md_Decoration{
			kind = .Quote_Bar,
			x0   = x_indent,
			y0   = y_start + 2.0,
			x1   = x_indent + MD_QUOTE_BAR_W,
			y1   = max(y_start + 4.0, cur_y - 2.0),
		})
		return cur_y

	case .List:
		list_x := in_list_item ? x_indent : x_indent
		// Compute marker width for ordered lists so numbers align cleanly
		marker_w: f32 = 6.0
		num_font := UI_Font_Spec{size_dp = MD_BODY_FONT_SIZE, weight = 400, is_mono = false}
		if blk.ordered {
			marker_w = 0
			for _, ii in blk.items {
				lbl := fmt.tprintf("%d.", blk.list_start + ii)
				w := ui_measure_text(lb.ctx, lbl, num_font)
				if w > marker_w do marker_w = w
			}
		}

		cur_y := y_start
		emitted_any := false
		for &it, ii in blk.items {
			if ii > 0 {
				cur_y += MD_LIST_ITEM_GAP
			}
			item_y0 := cur_y
			item_text_x: f32
			if it.is_task {
				box_y0 := item_y0 + (MD_BODY_LINE_HEIGHT - MD_TASK_BOX_SIZE) * 0.5
				append(&lb.cb.decorations, Md_Decoration{
					kind    = .Task_Checkbox,
					x0      = list_x,
					y0      = box_y0,
					x1      = list_x + MD_TASK_BOX_SIZE,
					y1      = box_y0 + MD_TASK_BOX_SIZE,
					checked = it.checked,
				})
				item_text_x = list_x + MD_TASK_BOX_SIZE + MD_LIST_MARKER_GAP
			} else if blk.ordered {
				lbl := fmt.tprintf("%d.", blk.list_start + ii)
				half_l := max(0.0, (MD_BODY_LINE_HEIGHT - MD_BODY_FONT_SIZE) * 0.5)
				append(&lb.cb.decorations, Md_Decoration{
					kind      = .List_Number,
					x0        = list_x,
					y0        = item_y0 + half_l - 0.25,
					x1        = list_x + marker_w,
					y1        = item_y0 + MD_BODY_LINE_HEIGHT,
					font_size = MD_BODY_FONT_SIZE,
					text      = strings.clone(lbl),
				})
				item_text_x = list_x + marker_w + MD_LIST_MARKER_GAP
			} else {
				// Crisp bullet circle centered vertically on the first line
				append(&lb.cb.decorations, Md_Decoration{
					kind = .List_Bullet,
					x0   = list_x + 2.0,
					y0   = item_y0 + MD_BODY_LINE_HEIGHT * 0.5,
					x1   = 2.2, // radius
					y1   = 0,
				})
				item_text_x = list_x + 6.0 + MD_LIST_MARKER_GAP
			}

			before_item := strings.builder_len(lb.plain_b)
			if emitted_any {
				strings.write_byte(&lb.plain_b, '\n')
			}
			item_t0 := u32(strings.builder_len(lb.plain_b))
			item_slot := len(lb.cb.list_items)
			item_prefix, item_marker_w := md_list_item_prefix(blk, &it, ii)
			append(&lb.cb.list_items, Md_List_Item_Meta{
				text_start   = item_t0,
				text_end     = item_t0,
				indent_cols  = u16(list_indent),
				marker_width = u16(item_marker_w),
				prefix       = item_prefix,
			})

			item_emitted := false
			if len(it.children) == 0 {
				cur_y = item_y0 + MD_BODY_LINE_HEIGHT
			} else {
				prev_ck := Md_Block_Kind.Paragraph
				for &ch, ci in it.children {
					if ci > 0 {
						cur_y += md_block_gap(prev_ck, ch.kind, true)
					}
					before_ch := strings.builder_len(lb.plain_b)
					if item_emitted {
						strings.write_string(&lb.plain_b, ch.kind == .List ? "\n" : "\n\n")
					}
					after_ch_sep := strings.builder_len(lb.plain_b)
					// Nested lists indent by `MD_LIST_INDENT` (18 dp) per level from parent list X
					child_x := ch.kind == .List ? (list_x + MD_LIST_INDENT) : item_text_x
					cur_y = md_lb_layout_block(lb, &ch, child_x, cur_y, in_quote = in_quote, in_list_item = true, list_indent = list_indent + item_marker_w)
					if strings.builder_len(lb.plain_b) == after_ch_sep {
						resize(&lb.plain_b.buf, before_ch)
					} else {
						item_emitted = true
					}
					prev_ck = ch.kind
				}
			}
			item_t1 := u32(strings.builder_len(lb.plain_b))
			if !item_emitted {
				resize(&lb.plain_b.buf, before_item)
				if item_slot < len(lb.cb.list_items) {
					delete(lb.cb.list_items[item_slot].prefix)
					ordered_remove(&lb.cb.list_items, item_slot)
				}
			} else {
				emitted_any = true
				lb.cb.list_items[item_slot].text_end = item_t1
			}
		}
		return cur_y

	case .Code_Block:
		card_x0 := x_indent
		card_x1 := max(card_x0 + 80.0, lb.total_w)
		header_y1 := y_start + MD_CODE_HEADER_HEIGHT
		code_x0 := card_x0 + MD_CODE_PAD_X
		code_avail_w := max(48.0, (card_x1 - card_x0) - MD_CODE_PAD_X * 2.0)
		code_font := UI_Font_Spec{size_dp = MD_CODE_FONT_SIZE, weight = 400, is_mono = true}
		half_l := max(0.0, (MD_CODE_LINE_HEIGHT - MD_CODE_FONT_SIZE) * 0.5)

		if !lb.rc_code_init {
			ui_rune_width_cache_init(&lb.rc_code, code_font, context.temp_allocator)
			lb.rc_code_init = true
		}

		// D6/D8: Write verbatim source code once into `lb.plain_b` (tabs & newlines preserved,
		// 100% independent of wrap width), then point each wrapped line/run at exact offsets.
		code_base := u32(strings.builder_len(lb.plain_b))
		strings.write_string(&lb.plain_b, blk.code)
		code_end := u32(strings.builder_len(lb.plain_b))
		append(&lb.cb.code_ranges, Md_Code_Range{
			text_start = code_base,
			text_end   = code_end,
			language   = len(blk.language) > 0 ? strings.clone(blk.language) : "",
		})

		cur_y := header_y1 + MD_CODE_PAD_Y
		wspans := make([dynamic]UI_Wrap_Span, 0, 4, context.temp_allocator)

		if len(blk.code) == 0 {
			append(&lb.cb.lines, Md_Layout_Line{
				x0         = code_x0,
				y0         = cur_y,
				y1         = cur_y + MD_CODE_LINE_HEIGHT,
				text_y     = cur_y + half_l - 0.25,
				font_size  = MD_CODE_FONT_SIZE,
				text_start = code_base,
				text_end   = code_base,
				run_start  = u32(len(lb.cb.runs)),
				run_count  = 0,
			})
			cur_y += MD_CODE_LINE_HEIGHT
		} else {
			pos := 0
			src_line_idx := 0
			for pos <= len(blk.code) {
				rel := strings.index_byte(blk.code[pos:], '\n')
				end := rel >= 0 ? pos + rel : len(blk.code)
				if rel < 0 && pos == len(blk.code) && src_line_idx > 0 {
					break
				}
				src_line_idx += 1
				raw_line := blk.code[pos:end]
				if len(raw_line) == 0 {
					t_off := code_base + u32(pos)
					append(&lb.cb.lines, Md_Layout_Line{
						x0         = code_x0,
						y0         = cur_y,
						y1         = cur_y + MD_CODE_LINE_HEIGHT,
						text_y     = cur_y + half_l - 0.25,
						font_size  = MD_CODE_FONT_SIZE,
						text_start = t_off,
						text_end   = t_off,
						run_start  = u32(len(lb.cb.runs)),
						run_count  = 0,
					})
					cur_y += MD_CODE_LINE_HEIGHT
				} else {
					clear(&wspans)
					ui_wrap_para_spans(lb.ctx, raw_line, code_avail_w, code_font, &lb.rc_code, &wspans)
					for ws in wspans {
						seg := raw_line[ws.start:ws.end]
						sw := ui_measure_text(lb.ctx, seg, code_font)
						t0 := code_base + u32(pos) + ws.start
						t1 := code_base + u32(pos) + ws.end
						ty := cur_y + half_l - 0.25
						rstart := u32(len(lb.cb.runs))
						append(&lb.cb.runs, Md_Layout_Run{
							x0         = code_x0,
							x1         = code_x0 + sw,
							text_x     = code_x0,
							text_y     = ty,
							font_size  = MD_CODE_FONT_SIZE,
							text_start = t0,
							text_end   = t1,
							is_mono    = true,
						})
						append(&lb.cb.lines, Md_Layout_Line{
							x0         = code_x0,
							y0         = cur_y,
							y1         = cur_y + MD_CODE_LINE_HEIGHT,
							text_y     = ty,
							font_size  = MD_CODE_FONT_SIZE,
							text_start = t0,
							text_end   = t1,
							run_start  = rstart,
							run_count  = 1,
						})
						cur_y += MD_CODE_LINE_HEIGHT
					}
				}
				if rel < 0 do break
				pos = end + 1
			}
		}

		card_y1 := cur_y + MD_CODE_PAD_Y
		append(&lb.cb.code_blocks, Md_Layout_Code_Box{
			x0        = card_x0,
			y0        = y_start,
			x1        = card_x1,
			y1        = card_y1,
			header_y1 = header_y1,
			language  = len(blk.language) > 0 ? strings.clone(blk.language) : "",
			code      = len(blk.code) > 0 ? strings.clone(blk.code) : "",
		})
		return card_y1
	case .Table:
		num_cols := len(blk.table_aligns)
		if num_cols <= 0 do return y_start

		avail_w := max(48.0, lb.total_w - x_indent)
		ref_char_w := ui_measure_text(lb.ctx, "0", UI_Font_Spec{size_dp = MD_TABLE_FONT_SIZE, weight = 400})
		if ref_char_w < 3.0 do ref_char_w = 6.6

		max_chars := make([]int, num_cols, context.temp_allocator)
		max_px := make([]f32, num_cols, context.temp_allocator)
		for c in 0 ..< num_cols {
			if c < len(blk.table_head.cells) {
				ch := md_spans_width_cells(blk.table_head.cells[c].inlines[:])
				px := md_spans_natural_px(lb, blk.table_head.cells[c].inlines[:], MD_TABLE_FONT_SIZE)
				if ch > max_chars[c] do max_chars[c] = ch
				if px > max_px[c] do max_px[c] = px
			}
			for &row in blk.table_rows {
				if c < len(row.cells) {
					ch := md_spans_width_cells(row.cells[c].inlines[:])
					px := md_spans_natural_px(lb, row.cells[c].inlines[:], MD_TABLE_FONT_SIZE)
					if ch > max_chars[c] do max_chars[c] = ch
					if px > max_px[c] do max_px[c] = px
				}
			}
		}

		// Column width allocation (C10):
		// - Col 0 <= 24 chars, other cols <= 16 chars stay unwrapped at natural width;
		// - Wider cols get at least 24/16 chars, then share remaining width before wrapping;
		// - If total width < avail_w, expand proportionally to fill avail_w;
		// - If total min width > avail_w, enable horizontal scroll without widening the message.
		col_w := make([]f32, num_cols, context.temp_allocator)
		desired_w := make([]f32, num_cols, context.temp_allocator)
		sum_min: f32 = 0.0
		for c in 0 ..< num_cols {
			cap_chars := c == 0 ? MD_TABLE_FIRST_COL_MAX : MD_TABLE_OTHER_COL_MAX
			cap_px := f32(cap_chars) * ref_char_w + MD_TABLE_CELL_PAD_R
			nat_px := max(MD_TABLE_MIN_COL_W, math.ceil(max_px[c] + MD_TABLE_CELL_PAD_R))
			desired_w[c] = nat_px
			if max_chars[c] <= cap_chars {
				col_w[c] = nat_px
			} else {
				col_w[c] = max(MD_TABLE_MIN_COL_W, min(nat_px, math.ceil(cap_px)))
			}
			sum_min += col_w[c]
		}

		if sum_min < avail_w {
			extra := avail_w - sum_min
			// Step 1: Give remaining width to wrappable columns up to their natural widths.
			total_want: f32 = 0.0
			for c in 0 ..< num_cols {
				if desired_w[c] > col_w[c] {
					total_want += desired_w[c] - col_w[c]
				}
			}
			if total_want > 0.5 {
				give := min(extra, total_want)
				for c in 0 ..< num_cols {
					if desired_w[c] > col_w[c] {
						share := give * ((desired_w[c] - col_w[c]) / total_want)
						col_w[c] += share
					}
				}
				extra -= give
			}
			// Step 2: If total natural width is still narrower than avail_w, fill avail_w proportionally.
			if extra > 0.5 {
				cur_sum: f32 = 0.0
				for c in 0 ..< num_cols do cur_sum += col_w[c]
				if cur_sum > 0.5 {
					for c in 0 ..< num_cols {
						col_w[c] += extra * (col_w[c] / cur_sum)
					}
				}
			}
		}

		lt := Md_Layout_Table{
			x0    = x_indent,
			y0    = y_start,
			x1    = x_indent + avail_w,
			col_x = make([dynamic]f32, 0, num_cols + 1),
			row_y = make([dynamic]f32, 0, len(blk.table_rows) + 2),
		}
		cx: f32 = 0.0
		append(&lt.col_x, 0.0)
		for c in 0 ..< num_cols {
			cx += col_w[c]
			append(&lt.col_x, cx)
		}
		lt.content_w = cx
		lt.has_hscroll = lt.content_w > avail_w + 0.5

		cur_y := y_start
		append(&lt.row_y, cur_y)

		total_rows := 1 + len(blk.table_rows)
		for ri in 0 ..< total_rows {
			if ri > 0 {
				strings.write_byte(&lb.plain_b, '\n')
			}
			is_header := ri == 0
			row_ptr := is_header ? &blk.table_head : &blk.table_rows[ri - 1]
			row_y0 := cur_y
			cell_top := row_y0 + MD_TABLE_CELL_PAD_Y
			max_cell_end := cell_top + MD_TABLE_LINE_HEIGHT

			first_cell_idx := len(lt.cells)
			for c in 0 ..< num_cols {
				if c > 0 {
					strings.write_byte(&lb.plain_b, '\t')
				}
				cell_x0 := lt.col_x[c]
				cell_x1 := lt.col_x[c + 1]
				inner_w := max(16.0, (cell_x1 - cell_x0) - MD_TABLE_CELL_PAD_R)
				align := c < len(blk.table_aligns) ? blk.table_aligns[c] : Md_Table_Align.None
				l_start := u32(len(lt.lines))
				s_start := u32(len(lt.link_segs))
				cell_t0 := u32(strings.builder_len(lb.plain_b))
				cell_end := cell_top + MD_TABLE_LINE_HEIGHT
				if c < len(row_ptr.cells) && len(row_ptr.cells[c].inlines) > 0 {
					cell_end = md_lb_layout_inlines(
						lb,
						row_ptr.cells[c].inlines[:],
						cell_x0,
						cell_top,
						MD_TABLE_FONT_SIZE,
						MD_TABLE_LINE_HEIGHT,
						400,
						is_muted = is_header || in_quote,
						is_heading = false,
						avail_w_override = inner_w,
						out_lines_ptr = &lt.lines,
						out_runs_ptr = &lt.runs,
						out_segs_ptr = &lt.link_segs,
						align = align,
					)
				}
				cell_t1 := u32(strings.builder_len(lb.plain_b))
				if cell_end > max_cell_end do max_cell_end = cell_end
				append(&lt.cells, Md_Layout_Table_Cell{
					col_idx    = c,
					row_idx    = ri,
					x0         = cell_x0,
					x1         = cell_x1,
					y0         = row_y0,
					y1         = row_y0, // finalized below once row height is known
					text_start = cell_t0,
					text_end   = cell_t1,
					line_start = l_start,
					line_count = u32(len(lt.lines)) - l_start,
					seg_start  = s_start,
					seg_count  = u32(len(lt.link_segs)) - s_start,
				})
			}

			row_y1 := max_cell_end + MD_TABLE_CELL_PAD_Y + 1.0 // +1px bottom hairline
			for ci := first_cell_idx; ci < len(lt.cells); ci += 1 {
				lt.cells[ci].y1 = row_y1
			}
			append(&lt.row_y, row_y1)
			cur_y = row_y1
		}

		lt.table_h = cur_y - y_start
		lt.y1 = cur_y + (lt.has_hscroll ? MD_TABLE_HSCROLL_H : 0.0)
		append(&lb.cb.tables, lt)
		return lt.y1
	}
	return y_start
}

@(private)
md_cached_block_layout :: proc(cb: ^Md_Cached_Block, ctx: ^UI_Context, avail_w: f32, stats: ^Md_Stats) {
	md_cached_block_clear_layout(cb)
	if stats != nil {
		stats.wrap_blocks += 1
	}

	lb := Md_Layout_Builder{
		ctx      = ctx,
		cb       = cb,
		total_w  = avail_w,
		link_map = make(map[u32]int, 4, context.temp_allocator),
	}
	strings.builder_init(&lb.plain_b, 0, 128, context.temp_allocator)
	lb.link_labels = make([dynamic]strings.Builder, 0, 4, context.temp_allocator)

	cb.height = md_lb_layout_block(&lb, &cb.ast, 0.0, 0.0, in_quote = false, in_list_item = false)
	cb.plain_text = strings.clone(strings.to_string(lb.plain_b))

	// Finalize link labels and group link_segs indices
	for &lnk, li in cb.links {
		lbl := strings.to_string(lb.link_labels[li])
		lnk.label = len(lbl) > 0 ? strings.clone(lbl) : strings.clone(lnk.url)
	}

	cb.laid_out = true
	cb.layout_w = avail_w
	cb.layout_dpi = ctx.dpi_scale
}

// Synchronizes `ec` with `(source, content_version, streaming, avail_w, ctx.dpi_scale)`:
// - Idle frame (all parameters match): 0 parses, 0 wraps!
// - Width / DPI change only: 0 parses, re-wraps blocks from cached AST!
// - Streaming append: reuses prefix settled blocks (0 re-parse, 0 re-wrap), only parses & lays out changed tail!
md_entry_cache_sync :: proc(
	ec: ^Md_Entry_Cache,
	ctx: ^UI_Context,
	source: string,
	content_version: u64,
	streaming: bool,
	avail_w: f32,
	stats: ^Md_Stats,
) {
	clamped_w := math.round(max(avail_w, 48.0))
	if ec.valid &&
	   ec.content_version == content_version &&
	   ec.streaming == streaming &&
	   abs(ec.avail_w - clamped_w) < 0.5 &&
	   abs(ec.dpi_scale - ctx.dpi_scale) < 0.01 {
		return
	}

	content_changed := !ec.valid || ec.content_version != content_version || ec.streaming != streaming
	if content_changed {
		effective_src: string
		if streaming {
			rep := md_repair_open_end(source, context.temp_allocator)
			effective_src = rep.text
		} else {
			effective_src = md_normalize_line_breaks(source, context.temp_allocator)
		}

		// Incremental prefix reuse: keep already-settled prefix blocks whose raw source matches verbatim
		reuse_count := 0
		prefix_len := 0
		for i := 0; i < len(ec.blocks); i += 1 {
			cb := &ec.blocks[i]
			if !cb.settled do break
			rlen := len(cb.raw_source)
			if rlen == 0 || prefix_len + rlen > len(effective_src) do break
			if effective_src[prefix_len:prefix_len + rlen] != cb.raw_source do break
			// Always re-parse the tail if nothing follows the settled block.
			if prefix_len + rlen == len(effective_src) {
				break
			}
			prefix_len += rlen
			reuse_count += 1
		}

		// Destroy non-reused tail blocks
		for i := reuse_count; i < len(ec.blocks); i += 1 {
			md_cached_block_destroy(&ec.blocks[i])
		}
		resize(&ec.blocks, reuse_count)

		if ec.next_link_id == 0 {
			ec.next_link_id = 1
		}
		if reuse_count == 0 {
			ec.next_link_id = 1
		}

		tail := effective_src[prefix_len:]
		if len(tail) > 0 {
			new_blocks := make([dynamic]Md_Block, 0, 8, context.temp_allocator)
			md_parse_blocks_into(tail, 0, &new_blocks, &ec.next_link_id, context.allocator)
			n_new := len(new_blocks)
			prefix_settled := true
			for &nb, ni in new_blocks {
				if stats != nil {
					stats.parse_blocks += 1
				}
				r0 := min(int(nb.raw_start), len(tail))
				r1 := min(int(nb.raw_end), len(tail))
				raw_slice := r1 > r0 ? tail[r0:r1] : ""
				// C2: Lists, blockquotes, indented code blocks, and tables can continue across
				// blank lines depending on what arrives later, so they only settle once they end
				// in a blank line AND at least two blocks follow them (matching upstream `blocks.js`).
				// Paragraphs, headings, thematic breaks, and closed fenced code blocks cannot
				// merge across a blank line and settle as soon as a following block separates them.
				can_continue_across_blank := nb.kind == .List || nb.kind == .Block_Quote || nb.kind == .Table || (nb.kind == .Code_Block && nb.is_indented_code)
				block_settled := false
				if prefix_settled {
					if can_continue_across_blank {
						block_settled = nb.ends_blank && ni < n_new - 2
					} else if nb.kind == .Code_Block && nb.fence_closed {
						block_settled = ni < n_new - 1
					} else {
						block_settled = nb.ends_blank && ni < n_new - 1
					}
				}
				if !block_settled {
					prefix_settled = false
				}
				append(&ec.blocks, Md_Cached_Block{
					raw_source = len(raw_slice) > 0 ? strings.clone(raw_slice) : "",
					settled    = block_settled,
					ast        = nb,
				})
			}
		}

		ec.content_version = content_version
		ec.streaming = streaming
	}

	// Layout any block whose width/DPI is stale (or newly parsed), and compute cumulative Y offsets
	cur_y: f32 = 0.0
	prev_kind := Md_Block_Kind.Paragraph
	table_ord := 0
	for &cb, bi in ec.blocks {
		if !cb.laid_out || abs(cb.layout_w - clamped_w) >= 0.5 || abs(cb.layout_dpi - ctx.dpi_scale) >= 0.01 {
			md_cached_block_layout(&cb, ctx, clamped_w, stats)
		}
		for &tb in cb.tables {
			tb.table_ordinal = table_ord
			table_ord += 1
		}
		if bi > 0 {
			cur_y += md_block_gap(prev_kind, cb.ast.kind, false)
		}
		cb.y0 = cur_y
		cb.y1 = cur_y + cb.height
		cur_y = cb.y1
		prev_kind = cb.ast.kind
	}

	ec.valid = true
	ec.avail_w = clamped_w
	ec.dpi_scale = ctx.dpi_scale
	ec.total_height = cur_y
}

// O(log B) binary search for visible top-level cached blocks intersecting `[vis_y0, vis_y1]`.
@(private)
md_visible_block_range :: proc(blocks: []Md_Cached_Block, vis_y0, vis_y1: f32) -> (first, last: int) {
	n := len(blocks)
	if n == 0 do return 0, 0
	lo := 0
	hi := n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if blocks[mid].y1 <= vis_y0 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	first = clamp(lo, 0, n)

	lo = first
	hi = n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if blocks[mid].y0 < vis_y1 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	last = clamp(lo, first, n)
	return first, last
}

// O(log L) binary search for visible lines inside a block intersecting `[rel_y0, rel_y1]`.
@(private)
md_visible_line_range :: proc(lines: []Md_Layout_Line, rel_y0, rel_y1: f32) -> (first, last: int) {
	n := len(lines)
	if n == 0 do return 0, 0
	lo := 0
	hi := n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if lines[mid].y1 <= rel_y0 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	first = clamp(lo, 0, n)

	lo = first
	hi = n
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if lines[mid].y0 < rel_y1 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	last = clamp(lo, first, n)
	return first, last
}

// ============================================================================
// UI_Box Hooks: Markdown Measure, Custom Draw, and Post-Layout Interactive Boxes
// ============================================================================

md_body_measure_height :: proc(ctx: ^UI_Context, box: ^UI_Box, avail_w: f32) -> f32 {
	fd := (^Md_Body_Frame_Data)(box.measure_user)
	if fd == nil || fd.cache == nil do return 0
	md_entry_cache_sync(fd.cache, ctx, fd.source_text, fd.content_version, fd.streaming, avail_w, &fd.sh.md_stats)
	return fd.cache.total_height
}

md_body_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	fd := (^Md_Body_Frame_Data)(box.custom_user)
	if fd == nil || fd.cache == nil || fd.sh == nil do return
	theme := &fd.sh.theme
	eff_op := box.draw_opacity
	if eff_op <= 0.001 do return

	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	vis_y0 := max(0.0, clip.y0 - r.y0)
	vis_y1 := max(vis_y0, clip.y1 - r.y0)

	first_b, last_b := md_visible_block_range(fd.cache.blocks[:], vis_y0, vis_y1)
	code_card_bg := color_with_alpha(theme.overlay_tint_color, 0.03 * eff_op)
	icode_bg := color_with_alpha(theme.overlay_tint_color, (theme.is_dark ? 0.07 : 0.06) * eff_op)
	hair_col := color_with_alpha(theme.hairline_color, theme.hairline_color.a * eff_op)
	div_col := color_with_alpha(theme.divider_color, theme.divider_color.a * eff_op)
	fg_col := color_with_alpha(theme.foreground, theme.foreground.a * eff_op)
	txt_col := color_with_alpha(theme.text_color, theme.text_color.a * eff_op)
	muted_col := color_with_alpha(theme.text_muted_color, theme.text_muted_color.a * eff_op)
	accent_col := color_with_alpha(theme.accent_color, theme.accent_color.a * eff_op)

	for bi := first_b; bi < last_b; bi += 1 {
		cb := &fd.cache.blocks[bi]
		bx := r.x0
		by := r.y0 + cb.y0
		rel_y0 := max(0.0, vis_y0 - cb.y0)
		rel_y1 := max(rel_y0, vis_y1 - cb.y0)

		// 1. Code block frames & headers (drawn behind code lines)
		for &cbox in cb.code_blocks {
			if cbox.y1 < rel_y0 || cbox.y0 > rel_y1 do continue
			fr := Rect{bx + cbox.x0, by + cbox.y0, bx + cbox.x1, by + cbox.y1}
			dl_push_rect(dl, fr, code_card_bg, MD_CODE_RADIUS, clip)
			dl_push_border(dl, fr, hair_col, MD_CODE_RADIUS, 1.0, clip)
			// Header bottom hairline
			hy := by + cbox.header_y1
			if hy >= clip.y0 - 2.0 && hy <= clip.y1 + 2.0 {
				dl_push_rect(dl, Rect{fr.x0 + 1.0, hy, fr.x1 - 1.0, hy + 1.0}, hair_col, 0, clip)
			}
			// Language label (left side of 28dp header; clipped before copy button)
			if len(cbox.language) > 0 && cbox.header_y1 >= rel_y0 && cbox.y0 <= rel_y1 {
				lang_max_w := max(0.0, (cbox.x1 - cbox.x0) - 96.0)
				if lang_max_w > 12.0 {
					lang_clip := rect_intersect(clip, Rect{fr.x0 + MD_CODE_PAD_X, fr.y0, fr.x0 + MD_CODE_PAD_X + lang_max_w, hy})
					if !rect_is_empty(lang_clip) {
						lang_sz: f32 = 10.5
						lang_ty := fr.y0 + (MD_CODE_HEADER_HEIGHT - lang_sz) * 0.5 - 0.25
						dl_push_text(dl, fr.x0 + MD_CODE_PAD_X, lang_ty, cbox.language, lang_sz, muted_col, true, lang_clip, false, false)
					}
				}
			}
		}

		// 2. Structural decorations (quote bars, horizontal rules, list markers, read-only task checkboxes)
		for &dec in cb.decorations {
			switch dec.kind {
			case .Quote_Bar:
				if dec.y1 < rel_y0 || dec.y0 > rel_y1 do continue
				dl_push_rect(dl, Rect{bx + dec.x0, by + dec.y0, bx + dec.x1, by + dec.y1}, div_col, 1.0, clip)
			case .Thematic_Rule:
				if dec.y1 < rel_y0 || dec.y0 > rel_y1 do continue
				dl_push_rect(dl, Rect{bx + dec.x0, by + dec.y0, bx + dec.x1, by + dec.y1}, hair_col, 0, clip)
			case .List_Bullet:
				rad := dec.x1
				if dec.y0 + rad < rel_y0 || dec.y0 - rad > rel_y1 do continue
				cx := bx + dec.x0
				cy := by + dec.y0
				dl_push_rect(dl, Rect{cx - rad, cy - rad, cx + rad, cy + rad}, muted_col, rad, clip)
			case .List_Number:
				if dec.y1 < rel_y0 || dec.y0 > rel_y1 do continue
				dl_push_text(dl, bx + dec.x0, by + dec.y0, dec.text, dec.font_size, muted_col, false, clip, false, false)
			case .Task_Checkbox:
				if dec.y1 < rel_y0 || dec.y0 > rel_y1 do continue
				tr := Rect{bx + dec.x0, by + dec.y0, bx + dec.x1, by + dec.y1}
				if dec.checked {
					dl_push_rect(dl, tr, color_with_alpha(theme.accent_color, 0.20 * eff_op), 3.0, clip)
					dl_push_border(dl, tr, color_with_alpha(theme.accent_color, 0.70 * eff_op), 3.0, 1.0, clip)
					draw_vector_icon(dl, .Check, {(tr.x0 + tr.x1) * 0.5, (tr.y0 + tr.y1) * 0.5}, 9.0, accent_col, clip)
				} else {
					dl_push_rect(dl, tr, color_with_alpha(theme.overlay_tint_color, 0.03 * eff_op), 3.0, clip)
					dl_push_border(dl, tr, div_col, 3.0, 1.0, clip)
				}
			}
		}

		// 3. Visible lines & runs (O(log L) virtualized even inside huge paragraphs / code blocks)
		sel_b0, sel_b1, has_blk_sel := shell_selection_block_range(fd.sh, fd.entry_key, fd.entry_idx, .Assistant_Body, bi, len(cb.plain_text))
		sel_bg := has_blk_sel ? selection_highlight_color(theme, eff_op) : Color{}
		first_l, last_l := md_visible_line_range(cb.lines[:], rel_y0, rel_y1)
		for li := first_l; li < last_l; li += 1 {
			ln := cb.lines[li]
			r_end := ln.run_start + ln.run_count
			// 3a. Inline code pill backgrounds first (D11: selection highlight draws ABOVE inline code pills)
			for ri := ln.run_start; ri < r_end; ri += 1 {
				run := cb.runs[ri]
				if !run.has_code_bg || run.text_end <= run.text_start || int(run.text_end) > len(cb.plain_text) do continue
				pill := Rect{
					bx + run.x0,
					by + run.text_y - MD_INLINE_CODE_PAD_Y,
					bx + run.x1,
					by + run.text_y + run.font_size + MD_INLINE_CODE_PAD_Y,
				}
				dl_push_rect(dl, pill, icode_bg, MD_INLINE_CODE_RADIUS, clip)
			}

			// 3b. D11 Selection highlight (below text, above code-block frame & inline code pills)
			if has_blk_sel {
				sel_draw_md_line_highlight(ctx, dl, cb.plain_text, ln, cb.runs[:], bx, by, sel_b0, sel_b1, sel_bg, clip)
			}

			// 3c. Text & strikethrough (text color unchanged)
			for ri := ln.run_start; ri < r_end; ri += 1 {
				run := cb.runs[ri]
				if run.text_end <= run.text_start || int(run.text_end) > len(cb.plain_text) do continue
				txt := cb.plain_text[run.text_start:run.text_end]

				col := fg_col
				if run.link_id != 0 {
					col = accent_col
				} else if run.is_heading {
					col = txt_col
				} else if run.is_muted {
					col = muted_col
				}

				dl_push_text(dl, bx + run.text_x, by + run.text_y, txt, run.font_size, col, run.is_mono, clip, run.bold, run.italic)

				if run.strike {
					sy := by + run.text_y + run.font_size * 0.54
					dl_push_rect(dl, Rect{bx + run.x0, sy, bx + run.x1, sy + 1.0}, color_with_alpha(col, col.a * 0.85), 0, clip)
				}
			}
		}

		// 4. Link hover underlines across ALL visible wrapped segments of the hovered link
		if fd.hovered_block_idx == bi && fd.hovered_link_id != 0 {
			for &seg in cb.link_segs {
				if seg.y1 < rel_y0 || seg.y0 > rel_y1 do continue
				if int(seg.link_idx) < len(cb.links) && cb.links[seg.link_idx].link_id == fd.hovered_link_id {
					uy := by + seg.underline_y
					dl_push_rect(dl, Rect{bx + seg.x0, uy, bx + seg.x1, uy + 1.0}, accent_col, 0, clip)
				}
			}
		}

		// 5. C10 Tables: cell-culled drawing, hairline row dividers, link underlines, and thin horizontal scrollbar
		for &tb in cb.tables {
			if tb.y1 < rel_y0 || tb.y0 > rel_y1 do continue
			view_w := max(1.0, tb.x1 - tb.x0)
			max_sx := tb.has_hscroll ? max(0.0, tb.content_w - view_w) : 0.0
			tkey := tb.has_hscroll ? fmt.tprintf("%s:%d", fd.entry_key, tb.table_ordinal) : ""
			sx := tb.has_hscroll ? shell_get_table_scroll_x(fd.sh, tkey, max_sx) : 0.0

			t_rect := Rect{bx + tb.x0, by + tb.y0, bx + tb.x1, by + tb.y0 + tb.table_h}
			t_clip := rect_intersect(clip, t_rect)
			if !rect_is_empty(t_clip) {
				// Bottom 1px hairline under every visible row (header + body)
				for r_idx := 1; r_idx < len(tb.row_y); r_idx += 1 {
					ry := tb.row_y[r_idx]
					if ry < rel_y0 - 2.0 || ry > rel_y1 + 2.0 do continue
					sy := by + ry - 1.0
					dl_push_rect(dl, Rect{t_rect.x0, sy, t_rect.x1, sy + 1.0}, hair_col, 0, t_clip)
				}

				// Draw ONLY cells overlapping both vertical and horizontal viewport!
				for &cell in tb.cells {
					if cell.y1 < rel_y0 || cell.y0 > rel_y1 do continue
					vis_cx0 := cell.x0 - sx
					vis_cx1 := cell.x1 - sx
					if vis_cx1 <= 0.0 || vis_cx0 >= view_w do continue

					cell_rect := Rect{
						t_rect.x0 + max(0.0, vis_cx0),
						by + cell.y0,
						t_rect.x0 + min(view_w, vis_cx1),
						by + cell.y1,
					}
					cell_clip := rect_intersect(t_clip, cell_rect)
					if rect_is_empty(cell_clip) do continue

					l_end := cell.line_start + cell.line_count
					for li := cell.line_start; li < l_end; li += 1 {
						ln := tb.lines[li]
						r_end := ln.run_start + ln.run_count
						for ri := ln.run_start; ri < r_end; ri += 1 {
							run := tb.runs[ri]
							if !run.has_code_bg || run.text_end <= run.text_start || int(run.text_end) > len(cb.plain_text) do continue
							pill := Rect{
								t_rect.x0 + run.x0 - sx,
								by + run.text_y - MD_INLINE_CODE_PAD_Y,
								t_rect.x0 + run.x1 - sx,
								by + run.text_y + run.font_size + MD_INLINE_CODE_PAD_Y,
							}
							dl_push_rect(dl, pill, icode_bg, MD_INLINE_CODE_RADIUS, cell_clip)
						}
						if has_blk_sel {
							sel_draw_md_line_highlight(ctx, dl, cb.plain_text, ln, tb.runs[:], t_rect.x0 - sx, by, sel_b0, sel_b1, sel_bg, cell_clip)
						}
						for ri := ln.run_start; ri < r_end; ri += 1 {
							run := tb.runs[ri]
							if run.text_end <= run.text_start || int(run.text_end) > len(cb.plain_text) do continue
							txt := cb.plain_text[run.text_start:run.text_end]

							col := fg_col
							if run.link_id != 0 {
								col = accent_col
							} else if run.is_muted {
								col = muted_col
							}

							dl_push_text(dl, t_rect.x0 + run.text_x - sx, by + run.text_y, txt, run.font_size, col, run.is_mono, cell_clip, run.bold, run.italic)

							if run.strike {
								sy := by + run.text_y + run.font_size * 0.54
								dl_push_rect(dl, Rect{t_rect.x0 + run.x0 - sx, sy, t_rect.x0 + run.x1 - sx, sy + 1.0}, color_with_alpha(col, col.a * 0.85), 0, cell_clip)
							}
						}
					}

					if fd.hovered_block_idx == bi && fd.hovered_link_id != 0 {
						s_end := cell.seg_start + cell.seg_count
						for si := cell.seg_start; si < s_end; si += 1 {
							seg := tb.link_segs[si]
							if int(seg.link_idx) < len(cb.links) && cb.links[seg.link_idx].link_id == fd.hovered_link_id {
								uy := by + seg.underline_y
								dl_push_rect(dl, Rect{t_rect.x0 + seg.x0 - sx, uy, t_rect.x0 + seg.x1 - sx, uy + 1.0}, accent_col, 0, cell_clip)
							}
						}
					}
				}
			}

			// Thin draggable horizontal scrollbar below overflowing table
			if tb.has_hscroll && tb.y1 >= rel_y0 && tb.y0 + tb.table_h <= rel_y1 {
				bar_y0 := by + tb.y0 + tb.table_h + (MD_TABLE_HSCROLL_H - MD_TABLE_HSCROLL_BAR_H) * 0.5
				track_r := Rect{t_rect.x0, bar_y0, t_rect.x1, bar_y0 + MD_TABLE_HSCROLL_BAR_H}
				dl_push_rect(dl, track_r, color_with_alpha(theme.overlay_tint_color, 0.06 * eff_op), 2.0, clip)

				thumb_w := clamp(view_w * (view_w / max(tb.content_w, 1.0)), 28.0, view_w)
				ratio := max_sx > 0.0 ? clamp(sx / max_sx, 0.0, 1.0) : 0.0
				thumb_x := t_rect.x0 + (view_w - thumb_w) * ratio
				thumb_r := Rect{thumb_x, bar_y0, thumb_x + thumb_w, bar_y0 + MD_TABLE_HSCROLL_BAR_H}
				hit_r := Rect{t_rect.x0, by + tb.y0 + tb.table_h - 2.0, t_rect.x1, by + tb.y1 + 2.0}
				is_hot := (rect_contains(hit_r, ctx.mouse) && !ui_point_occluded(ctx, ctx.mouse, box.effective_layer, include_local_controls = true)) || (fd.sh.md_table_drag.active && fd.sh.md_table_drag.key == tkey)
				sb_col := is_hot ? theme.scrollbar_active_color : theme.scrollbar_bar_color
				dl_push_rect(dl, thumb_r, color_with_alpha(sb_col, sb_col.a * eff_op), 2.0, clip)
			}
		}
	}
	_ = ctx
}

// D6/D8/E6: Width-independent AST-to-plain_text builder matching `md_lb_layout_block` byte-for-byte.
// Used for offscreen transcript entries that have no cached layout when copying across messages.
md_block_build_plain_text :: proc(
	blk: ^Md_Block,
	plain_b: ^strings.Builder,
	list_items: ^[dynamic]Md_List_Item_Meta,
	code_ranges: ^[dynamic]Md_Code_Range,
	allocator := context.temp_allocator,
	list_indent: int = 0,
) {
	switch blk.kind {
	case .Paragraph, .Heading:
		for sp in blk.inlines {
			if sp.is_break {
				strings.write_byte(plain_b, '\n')
			} else if len(sp.text) > 0 {
				strings.write_string(plain_b, sp.text)
			}
		}

	case .Code_Block:
		c0 := u32(strings.builder_len(plain_b^))
		strings.write_string(plain_b, blk.code)
		c1 := u32(strings.builder_len(plain_b^))
		if code_ranges != nil {
			append(code_ranges, Md_Code_Range{
				text_start = c0,
				text_end   = c1,
				language   = len(blk.language) > 0 ? strings.clone(blk.language, allocator) : "",
			})
		}

	case .Block_Quote:
		emitted_any := false
		for &ch in blk.children {
			before := strings.builder_len(plain_b^)
			if emitted_any {
				strings.write_string(plain_b, "\n\n")
			}
			after_sep := strings.builder_len(plain_b^)
			md_block_build_plain_text(&ch, plain_b, list_items, code_ranges, allocator, list_indent = list_indent)
			if strings.builder_len(plain_b^) == after_sep {
				resize(&plain_b.buf, before)
			} else {
				emitted_any = true
			}
		}

	case .List:
		emitted_any := false
		for &it, ii in blk.items {
			before_item := strings.builder_len(plain_b^)
			if emitted_any {
				strings.write_byte(plain_b, '\n')
			}
			item_t0 := u32(strings.builder_len(plain_b^))
			item_slot := -1
			item_marker_w := md_list_item_marker_width(blk, &it, ii)
			if list_items != nil {
				item_slot = len(list_items^)
				pref, mw := md_list_item_prefix(blk, &it, ii, allocator)
				item_marker_w = mw
				append(list_items, Md_List_Item_Meta{
					text_start   = item_t0,
					text_end     = item_t0,
					indent_cols  = u16(list_indent),
					marker_width = u16(mw),
					prefix       = pref,
				})
			}
			item_emitted := false
			for &ch in it.children {
				before_ch := strings.builder_len(plain_b^)
				if item_emitted {
					strings.write_string(plain_b, ch.kind == .List ? "\n" : "\n\n")
				}
				after_ch_sep := strings.builder_len(plain_b^)
				md_block_build_plain_text(&ch, plain_b, list_items, code_ranges, allocator, list_indent = list_indent + item_marker_w)
				if strings.builder_len(plain_b^) == after_ch_sep {
					resize(&plain_b.buf, before_ch)
				} else {
					item_emitted = true
				}
			}
			item_t1 := u32(strings.builder_len(plain_b^))
			if !item_emitted {
				resize(&plain_b.buf, before_item)
				if list_items != nil && item_slot >= 0 && item_slot < len(list_items^) {
					delete(list_items^[item_slot].prefix, allocator)
					ordered_remove(list_items, item_slot)
				}
			} else {
				emitted_any = true
				if list_items != nil && item_slot >= 0 && item_slot < len(list_items^) {
					list_items^[item_slot].text_end = item_t1
				}
			}
		}

	case .Thematic_Break:

	case .Table:
		num_cols := len(blk.table_aligns)
		if num_cols <= 0 do return
		total_rows := 1 + len(blk.table_rows)
		for ri in 0 ..< total_rows {
			if ri > 0 do strings.write_byte(plain_b, '\n')
			row_ptr := ri == 0 ? &blk.table_head : &blk.table_rows[ri - 1]
			for c in 0 ..< num_cols {
				if c > 0 do strings.write_byte(plain_b, '\t')
				if c < len(row_ptr.cells) {
					for sp in row_ptr.cells[c].inlines {
						if sp.is_break {
							strings.write_byte(plain_b, '\n')
						} else if len(sp.text) > 0 {
							strings.write_string(plain_b, sp.text)
						}
					}
				}
			}
		}
	}
}

@(private)
md_block_append_plain_text :: proc(blk: ^Md_Block, out: ^strings.Builder) {
	switch blk.kind {
	case .Paragraph, .Heading:
		for sp in blk.inlines {
			if sp.is_break {
				strings.write_byte(out, '\n')
			} else {
				strings.write_string(out, sp.text)
			}
		}
	case .Code_Block:
		strings.write_string(out, blk.code)
	case .Block_Quote:
		for &ch, ci in blk.children {
			if ci > 0 do strings.write_byte(out, '\n')
			md_block_append_plain_text(&ch, out)
		}
	case .List:
		for &it, ii in blk.items {
			if ii > 0 do strings.write_byte(out, '\n')
			for &ch, ci in it.children {
				if ci > 0 do strings.write_byte(out, '\n')
				md_block_append_plain_text(&ch, out)
			}
		}
	case .Thematic_Break:
	case .Table:
		append_row :: proc(row: ^Md_Table_Row, out: ^strings.Builder) {
			for &cell, ci in row.cells {
				if ci > 0 do strings.write_byte(out, ' ')
				for sp in cell.inlines {
					if sp.is_break {
						strings.write_byte(out, ' ')
					} else {
						strings.write_string(out, sp.text)
					}
				}
			}
		}
		append_row(&blk.table_head, out)
		for &row in blk.table_rows {
			strings.write_byte(out, '\n')
			append_row(&row, out)
		}
	}
}

// Extracts rendered plain text directly from Markdown source (no syntax markers or link URLs).
md_plain_text :: proc(source: string, allocator := context.temp_allocator) -> string {
	if len(source) == 0 do return ""
	doc := md_parse(source, context.temp_allocator)
	b: strings.Builder
	strings.builder_init(&b, 0, len(source), allocator)
	first := true
	for &blk in doc.blocks {
		before := strings.builder_len(b)
		if !first do strings.write_byte(&b, '\n')
		after_sep := strings.builder_len(b)
		md_block_append_plain_text(&blk, &b)
		if strings.builder_len(b) == after_sep {
			// Block emitted no text (e.g. HR); roll back separator
			resize(&b.buf, before)
		} else {
			first = false
		}
	}
	return strings.to_string(b)
}

// Extracts the rendered plain text of a cached Markdown entry (no Markdown syntax or link URLs,
// and independent of soft line-wrap positions) for accessibility names (C7).
md_entry_cache_plain_text :: proc(ec: ^Md_Entry_Cache, allocator := context.temp_allocator) -> string {
	if ec == nil || len(ec.blocks) == 0 do return ""
	b: strings.Builder
	strings.builder_init(&b, 0, 128, allocator)
	first := true
	for &cb in ec.blocks {
		before := strings.builder_len(b)
		if !first do strings.write_byte(&b, '\n')
		after_sep := strings.builder_len(b)
		md_block_append_plain_text(&cb.ast, &b)
		if strings.builder_len(b) == after_sep {
			resize(&b.buf, before)
		} else {
			first = false
		}
	}
	return strings.to_string(b)
}

// Post-layout pass: creates interactive child `UI_Box`es ONLY for visible code-block Copy buttons
// and visible Link segments (so off-screen content allocates zero buttons/a11y nodes, while every
// visible Copy button and Link has exact coordinates, smooth hover, click handling, and A11y).
// Also sets C7 plain-text accessibility labels on visible Markdown body boxes.
shell_finalize_markdown_interactive :: proc(sh: ^Shell, now_s: f64) {
	if sh.md_table_drag.active && !sh.ui.mouse_down[1] {
		md_table_hscroll_drag_clear(&sh.md_table_drag)
	}

	if len(sh.md_frame_bodies) == 0 {
		if !sh.ui.mouse_down[1] && sh.md_pressed_link.active {
			md_pressed_link_clear(&sh.md_pressed_link)
		}
		return
	}

	copy_lbl := shell_tr(sh, .Common_Copy)
	copy_font := UI_Font_Spec{size_dp = 10.5, weight = 400, is_mono = false}
	copy_text_w := ui_measure_text(&sh.ui, copy_lbl, copy_font)
	copy_btn_w := clamp(copy_text_w + 11.5 + 6.0 + 14.0, 48.0, 96.0)
	copy_btn_h: f32 = 22.0

	any_link_hovered := false
	hov_entry := ""
	hov_block_idx := -1
	hov_link_id: u32 = 0
	hov_url := ""

	// D3/C9/E1: Shared occlusion check (overlays + Scroll-to-Bottom button) prevents links and tables
	// underneath from hovering, scrolling, or activating. Check press state first to avoid idle scans.
	if sh.ui.mouse_pressed[1] && sh.md_pressed_link.active && ui_point_occluded(&sh.ui, sh.ui.mouse, LAYER_MAIN, include_local_controls = true) {
		md_pressed_link_clear(&sh.md_pressed_link)
	}

	for fd in sh.md_frame_bodies {
		body := fd.body_box
		if body == nil || fd.cache == nil || (.Hidden in body.flags) do continue
		vis_clip := rect_intersect(body.scissor_rect, body.rect)
		if rect_is_empty(vis_clip) do continue

		// C7: Accessible name is rendered plain text (no asterisks, backticks, or raw link URLs).
		plain := ui_frame_string(&sh.ui, md_entry_cache_plain_text(fd.cache, context.temp_allocator))
		body.aria.label = plain
		body.text = plain

		vis_y0 := max(0.0, vis_clip.y0 - body.rect.y0)
		vis_y1 := max(vis_y0, vis_clip.y1 - body.rect.y0)
		first_b, last_b := md_visible_block_range(fd.cache.blocks[:], vis_y0, vis_y1)
		if first_b >= last_b do continue

		ui_push_parent(&sh.ui, body)
		for bi := first_b; bi < last_b; bi += 1 {
			cb := &fd.cache.blocks[bi]
			bx := body.rect.x0
			by := body.rect.y0 + cb.y0
			rel_y0 := max(0.0, vis_y0 - cb.y0)
			rel_y1 := max(rel_y0, vis_y1 - cb.y0)

			// B5: Visible code-block Copy buttons
			for &cbox, ci in cb.code_blocks {
				if cbox.header_y1 < rel_y0 || cbox.y0 > rel_y1 do continue
				btn_x1 := bx + cbox.x1 - 6.0
				btn_x0 := max(bx + cbox.x0 + 6.0, btn_x1 - copy_btn_w)
				btn_y0 := by + cbox.y0 + (MD_CODE_HEADER_HEIGHT - copy_btn_h) * 0.5
				btn_rect := Rect{btn_x0, btn_y0, btn_x1, btn_y0 + copy_btn_h}
				if rect_is_empty(rect_intersect(btn_rect, vis_clip)) do continue

				btn := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##md_cp_%s_%d_%d", fd.entry_key, bi, ci)
				btn.role = .Button
				btn.text = ui_frame_string(&sh.ui, copy_lbl)
				btn.aria.label = btn.text
				btn.icon = .Copy
				btn.icon_size = 11.5
				btn.style.padding = {7.0, 0, 7.0, 0}
				btn.style.border_radius = {4.0, 4.0, 4.0, 4.0}
				btn.style.font = copy_font
				btn.style.cursor = .Pointer
				btn.rect = btn_rect
				btn.computed_size = {rect_w(btn_rect), rect_h(btn_rect)}
				btn.scissor_rect = vis_clip
				btn.effective_layer = body.effective_layer

				sig := ui_signal_from_box(&sh.ui, btn)
				btn.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10 * btn.hot_t + 0.06 * btn.active_t)
				btn.style.text_color = color_lerp(sh.theme.text_muted_color, sh.theme.text_color, btn.hot_t)
				btn.icon_color = btn.style.text_color
				if sig.clicked {
					if len(sh.effects.clipboard_set) > 0 do delete(sh.effects.clipboard_set)
					sh.effects.clipboard_set = strings.clone(cbox.code)
					shell_show_toast(sh, shell_tr(sh, .Common_Copied), now_s)
					sh.effects.dirty = true
				}
			}

			// B6: Visible link segments (grouped by `link_id` for unified hover & press/release)
			a11y_emitted := make([]bool, len(cb.links), context.temp_allocator)
			if len(cb.link_segs) > 0 && len(cb.links) > 0 {
				for &seg, si in cb.link_segs {
					if seg.y1 < rel_y0 || seg.y0 > rel_y1 do continue
					if int(seg.link_idx) >= len(cb.links) do continue
					lnk := &cb.links[seg.link_idx]
					seg_rect := Rect{bx + seg.x0, by + seg.y0, bx + seg.x1, by + seg.y1}
					if rect_is_empty(rect_intersect(seg_rect, vis_clip)) do continue

					sb := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##md_lnk_%s_%d_%d_%d", fd.entry_key, bi, lnk.link_id, si)
					sb.style.cursor = .Pointer
					sb.rect = seg_rect
					sb.computed_size = {rect_w(seg_rect), rect_h(seg_rect)}
					sb.scissor_rect = vis_clip
					sb.effective_layer = body.effective_layer
					if !a11y_emitted[seg.link_idx] {
						a11y_emitted[seg.link_idx] = true
						sb.role = .Button
						sb.aria.label = ui_frame_string(&sh.ui, lnk.label)
					}

					was_a11y_click := sb.key.u64 != 0 && ui_key_eq(sh.ui.pending_a11y_click_key, sb.key)
					sig := ui_signal_from_box(&sh.ui, sb)
					if was_a11y_click {
						shell_open_external(sh, lnk.url)
					}
					if sig.hovered && !sh.md_table_drag.active && !ui_point_occluded(&sh.ui, sh.ui.mouse, body.effective_layer, include_local_controls = true) {
						fd.hovered_block_idx = bi
						fd.hovered_link_id = lnk.link_id
						sh.ui.desired_cursor = .Pointer
						any_link_hovered = true
						hov_entry = fd.entry_key
						hov_block_idx = bi
						hov_link_id = lnk.link_id
						hov_url = lnk.url
						if sh.ui.mouse_pressed[1] {
							md_pressed_link_clear(&sh.md_pressed_link)
							sh.md_pressed_link = Md_Pressed_Link{
								active    = true,
								entry_key = strings.clone(fd.entry_key),
								block_idx = bi,
								link_id   = lnk.link_id,
								url       = strings.clone(lnk.url),
							}
						}
					}
				}
			}

			// C10: Visible table horizontal scroll (wheel + draggable thin scrollbar) and clipped table links
			for &tb, ti in cb.tables {
				if tb.y1 < rel_y0 || tb.y0 > rel_y1 do continue
				view_w := max(1.0, tb.x1 - tb.x0)
				max_sx := tb.has_hscroll ? max(0.0, tb.content_w - view_w) : 0.0
				tkey := tb.has_hscroll ? fmt.tprintf("%s:%d", fd.entry_key, tb.table_ordinal) : ""
				sx := tb.has_hscroll ? shell_get_table_scroll_x(sh, tkey, max_sx) : 0.0

				t_rect := Rect{bx + tb.x0, by + tb.y0, bx + tb.x1, by + tb.y0 + tb.table_h}
				full_t_rect := Rect{bx + tb.x0, by + tb.y0, bx + tb.x1, by + tb.y1}
				t_clip := rect_intersect(vis_clip, t_rect)

				if tb.has_hscroll {
					// Horizontal wheel over the table (vertical wheel passes straight through to transcript!)
					if abs(sh.ui.wheel_delta.x) > 0.001 && rect_contains(rect_intersect(full_t_rect, vis_clip), sh.ui.mouse) && !ui_point_occluded(&sh.ui, sh.ui.mouse, body.effective_layer) {
						new_sx := clamp(sx - sh.ui.wheel_delta.x * 28.0, 0.0, max_sx)
						if abs(new_sx - sx) > 0.01 {
							shell_set_table_scroll_x(sh, tkey, new_sx)
							sx = new_sx
							sh.effects.dirty = true
						}
					}

					// Draggable thin horizontal scrollbar below the table
					track_hit := rect_intersect(Rect{t_rect.x0, by + tb.y0 + tb.table_h - 2.0, t_rect.x1, by + tb.y1 + 2.0}, vis_clip)
					thumb_w := clamp(view_w * (view_w / max(tb.content_w, 1.0)), 28.0, view_w)
					travel := max(1.0, view_w - thumb_w)
					ratio := max_sx > 0.0 ? clamp(sx / max_sx, 0.0, 1.0) : 0.0
					thumb_x0 := t_rect.x0 + travel * ratio
					thumb_x1 := thumb_x0 + thumb_w

					if sh.ui.scrollbar_drag_key.u64 == 0 && !rect_is_empty(track_hit) && rect_contains(track_hit, sh.ui.mouse) && !ui_point_occluded(&sh.ui, sh.ui.mouse, body.effective_layer, include_local_controls = true) {
						sh.ui.desired_cursor = .Pointer
						if sh.ui.mouse_pressed[1] {
							md_table_hscroll_drag_clear(&sh.md_table_drag)
							grab_off: f32
							if sh.ui.mouse.x >= thumb_x0 && sh.ui.mouse.x <= thumb_x1 {
								grab_off = sh.ui.mouse.x - thumb_x0
							} else {
								grab_off = thumb_w * 0.5
								new_r := clamp((sh.ui.mouse.x - grab_off - t_rect.x0) / travel, 0.0, 1.0)
								sx = new_r * max_sx
								shell_set_table_scroll_x(sh, tkey, sx)
							}
							sh.md_table_drag = Md_Table_HScroll_Drag{
								active     = true,
								key        = strings.clone(tkey),
								grab_off_x = grab_off,
							}
							sh.effects.dirty = true
						}
					}

					if sh.md_table_drag.active && sh.md_table_drag.key == tkey && sh.ui.mouse_down[1] {
						if ui_point_occluded(&sh.ui, sh.ui.mouse, body.effective_layer) {
							md_table_hscroll_drag_clear(&sh.md_table_drag)
						} else {
							sh.ui.desired_cursor = .Pointer
							new_r := clamp((sh.ui.mouse.x - sh.md_table_drag.grab_off_x - t_rect.x0) / travel, 0.0, 1.0)
							new_sx := new_r * max_sx
							if abs(new_sx - sx) > 0.01 {
								sx = new_sx
								shell_set_table_scroll_x(sh, tkey, sx)
								sh.effects.dirty = true
							}
						}
					}
				}

				// Visible table cell links (strictly clipped to table horizontal & vertical viewport!)
				if !rect_is_empty(t_clip) && len(tb.link_segs) > 0 && len(cb.links) > 0 {
					for &cell in tb.cells {
						if cell.seg_count == 0 do continue
						if cell.y1 < rel_y0 || cell.y0 > rel_y1 do continue
						vis_cx0 := cell.x0 - sx
						vis_cx1 := cell.x1 - sx
						if vis_cx1 <= 0.0 || vis_cx0 >= view_w do continue

						s_end := cell.seg_start + cell.seg_count
						for si := cell.seg_start; si < s_end; si += 1 {
							seg := tb.link_segs[si]
							if int(seg.link_idx) >= len(cb.links) do continue
							lnk := &cb.links[seg.link_idx]
							raw_r := Rect{t_rect.x0 + seg.x0 - sx, by + seg.y0, t_rect.x0 + seg.x1 - sx, by + seg.y1}
							seg_rect := rect_intersect(raw_r, t_clip)
							if rect_is_empty(seg_rect) do continue

							sb := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##md_tlnk_%s_%d_%d_%d_%d", fd.entry_key, bi, ti, lnk.link_id, si)
							sb.style.cursor = .Pointer
							sb.rect = seg_rect
							sb.computed_size = {rect_w(seg_rect), rect_h(seg_rect)}
							sb.scissor_rect = t_clip
							sb.effective_layer = body.effective_layer
							if !a11y_emitted[seg.link_idx] {
								a11y_emitted[seg.link_idx] = true
								sb.role = .Button
								sb.aria.label = ui_frame_string(&sh.ui, lnk.label)
							}

							was_a11y_click := sb.key.u64 != 0 && ui_key_eq(sh.ui.pending_a11y_click_key, sb.key)
							sig := ui_signal_from_box(&sh.ui, sb)
							if was_a11y_click {
								shell_open_external(sh, lnk.url)
							}
							if sig.hovered && !sh.md_table_drag.active && !ui_point_occluded(&sh.ui, sh.ui.mouse, body.effective_layer, include_local_controls = true) {
								fd.hovered_block_idx = bi
								fd.hovered_link_id = lnk.link_id
								sh.ui.desired_cursor = .Pointer
								any_link_hovered = true
								hov_entry = fd.entry_key
								hov_block_idx = bi
								hov_link_id = lnk.link_id
								hov_url = lnk.url
								if sh.ui.mouse_pressed[1] {
									md_pressed_link_clear(&sh.md_pressed_link)
									sh.md_pressed_link = Md_Pressed_Link{
										active    = true,
										entry_key = strings.clone(fd.entry_key),
										block_idx = bi,
										link_id   = lnk.link_id,
										url       = strings.clone(lnk.url),
									}
								}
							}
						}
					}
				}
			}
		}
		ui_pop_parent(&sh.ui)
	}

	// Open link ONLY when pressed and released on the SAME link (possibly a different wrapped segment)
	// AND the pointer did not transition into a text selection drag (D7).
	if sh.ui.mouse_released[1] {
		if sh.md_pressed_link.active &&
		   !shell_selection_suppresses_link_click(sh) &&
		   any_link_hovered &&
		   md_pressed_link_matches(&sh.md_pressed_link, hov_entry, hov_block_idx, hov_link_id) {
			url := len(sh.md_pressed_link.url) > 0 ? sh.md_pressed_link.url : hov_url
			shell_open_external(sh, url)
		}
		md_pressed_link_clear(&sh.md_pressed_link)
	} else if !sh.ui.mouse_down[1] && sh.md_pressed_link.active {
		md_pressed_link_clear(&sh.md_pressed_link)
	}
}

@(private)
md_pressed_link_matches :: proc(pl: ^Md_Pressed_Link, entry_key: string, block_idx: int, link_id: u32) -> bool {
	return pl.active && pl.entry_key == entry_key && pl.block_idx == block_idx && pl.link_id == link_id
}

// ============================================================================
// Plain-Text Cached Wrapping & Virtualized Draw (User, Thinking, Tool Output)
// ============================================================================

plain_wrap_cache_sync :: proc(
	pc: ^Plain_Wrap_Cache,
	ctx: ^UI_Context,
	text: string,
	content_version: u64,
	avail_w: f32,
	font: UI_Font_Spec,
	stats: ^Md_Stats,
) {
	clamped_w := math.round(max(avail_w, 48.0))
	if pc.valid &&
	   pc.content_version == content_version &&
	   abs(pc.avail_w - clamped_w) < 0.5 &&
	   pc.font == font &&
	   abs(pc.dpi_scale - ctx.dpi_scale) < 0.01 {
		return
	}

	clear(&pc.lines)
	pc.valid = true
	pc.content_version = content_version
	pc.avail_w = clamped_w
	pc.font = font
	pc.dpi_scale = ctx.dpi_scale
	pc.line_h = max(font.size_dp * 1.52, 16.0)
	if stats != nil {
		stats.plain_wraps += 1
	}

	if len(text) == 0 {
		append(&pc.lines, UI_Wrap_Span{0, 0})
		pc.total_height = pc.line_h
		return
	}

	rc: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&rc, font, context.temp_allocator)
	spans := make([dynamic]UI_Wrap_Span, 0, 8, context.temp_allocator)

	pos := 0
	line_count := 0
	for pos <= len(text) {
		rel := strings.index_byte(text[pos:], '\n')
		end := rel >= 0 ? pos + rel : len(text)
		line_end := end
		if line_end > pos && text[line_end - 1] == '\r' {
			line_end -= 1
		}
		if rel < 0 && pos == len(text) && line_count > 0 {
			break
		}
		line_count += 1
		para := text[pos:line_end]
		if len(para) == 0 {
			append(&pc.lines, UI_Wrap_Span{u32(pos), u32(line_end)})
		} else {
			clear(&spans)
			ui_wrap_para_spans(ctx, para, clamped_w, font, &rc, &spans)
			for sp in spans {
				append(&pc.lines, UI_Wrap_Span{u32(pos) + sp.start, u32(pos) + sp.end})
			}
		}
		if rel < 0 do break
		pos = end + 1
	}
	if len(pc.lines) == 0 {
		append(&pc.lines, UI_Wrap_Span{0, 0})
	}
	pc.total_height = f32(len(pc.lines)) * pc.line_h
}

plain_wrap_measure_height :: proc(ctx: ^UI_Context, box: ^UI_Box, avail_w: f32) -> f32 {
	fd := (^Plain_Wrap_Frame_Data)(box.measure_user)
	if fd == nil || fd.cache == nil do return 0
	plain_wrap_cache_sync(fd.cache, ctx, fd.source_text, fd.content_version, avail_w, fd.font, &fd.sh.md_stats)
	return fd.cache.total_height
}

plain_wrap_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	fd := (^Plain_Wrap_Frame_Data)(box.custom_user)
	if fd == nil || fd.cache == nil || len(fd.source_text) == 0 do return
	eff_op := box.draw_opacity
	if eff_op <= 0.001 do return

	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	pc := fd.cache
	if len(pc.lines) == 0 || pc.line_h <= 0 do return

	content_y0 := r.y0 + box.style.padding[1]
	vis_y0 := max(0.0, clip.y0 - content_y0)
	vis_y1 := max(vis_y0, clip.y1 - content_y0)
	first := clamp(int(math.floor(vis_y0 / pc.line_h)), 0, len(pc.lines))
	last := clamp(int(math.ceil(vis_y1 / pc.line_h)), first, len(pc.lines))

	col := color_with_alpha(fd.color, fd.color.a * eff_op)
	half_leading := max(0.0, (pc.line_h - fd.font.size_dp) * 0.5)
	tx := r.x0 + box.style.padding[0]
	is_bold := fd.font.weight >= 600

	sel_b0, sel_b1, has_sel := shell_selection_block_range(fd.sh, fd.entry_key, fd.entry_idx, fd.part, 0, len(fd.source_text))
	sel_bg := has_sel ? selection_highlight_color(&fd.sh.theme, eff_op) : Color{}

	for li := first; li < last; li += 1 {
		sp := pc.lines[li]
		line_y0 := content_y0 + f32(li) * pc.line_h
		if has_sel {
			sel_draw_plain_line_highlight(ctx, dl, fd.source_text, sp.start, sp.end, fd.font, tx, line_y0, line_y0 + pc.line_h, sel_b0, sel_b1, sel_bg, clip)
		}
		if sp.end <= sp.start || int(sp.end) > len(fd.source_text) do continue
		ty := line_y0 + half_leading - 0.25
		dl_push_text(dl, tx, ty, fd.source_text[sp.start:sp.end], fd.font.size_dp, col, fd.font.is_mono, clip, is_bold, fd.font.is_italic)
	}
	_ = ctx
}
