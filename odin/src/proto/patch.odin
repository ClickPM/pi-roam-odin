package pi_odin_proto

import "core:strings"

// Unified diff parser (`parse_patch`), mirroring upstream `vendor/pi/apps/roam/plugins/vcs/patch.ts`.
// Keeps a single copy of the raw patch text (`raw`); every note and diff row stores byte offsets
// into `raw` with zero per-line string allocations.

Patch_Note_Kind :: enum u8 {
	Binary = 0,
	Renamed,
	Copied,
	Mode,
	New_File,
	Deleted_File,
}

Patch_Note :: struct {
	kind:       Patch_Note_Kind,
	from_start: u32,
	from_end:   u32,
	to_start:   u32,
	to_end:     u32,
	mode_start: u32,
	mode_end:   u32,
}

Diff_Change :: enum u8 {
	Same = 0,
	Add,
	Remove,
}

Diff_Row_Kind :: enum u8 {
	Hunk = 0,
	Line,
}

Diff_Row :: struct {
	kind:          Diff_Row_Kind,
	change:        Diff_Change,
	has_old:       bool,
	has_new:       bool,
	old_line:      int,
	new_line:      int,
	// For `.Hunk`: `old_line` = oldStart, `new_line` = newStart, `[text_start:text_end]` = section.
	// For `.Line`: `[text_start:text_end]` = code line without the leading sign.
	text_start:    u32,
	text_end:      u32,
	no_newline:    bool,
}

Parsed_Patch :: struct {
	raw:        string, // owned single copy when `owns_raw` is true
	owns_raw:   bool,
	max_line:   int,    // highest old/new line number across all `.Line` rows (O(1) gutter width)
	notes:      [dynamic]Patch_Note,
	rows:       [dynamic]Diff_Row,
}

parsed_patch_destroy :: proc(p: ^Parsed_Patch, allocator := context.allocator) {
	if p.owns_raw && len(p.raw) > 0 {
		delete(p.raw, allocator)
	}
	delete(p.notes)
	delete(p.rows)
	p^ = {}
}

patch_note_from :: #force_inline proc(p: ^Parsed_Patch, n: Patch_Note) -> string {
	return p.raw[n.from_start:n.from_end]
}

patch_note_to :: #force_inline proc(p: ^Parsed_Patch, n: Patch_Note) -> string {
	return p.raw[n.to_start:n.to_end]
}

patch_note_mode :: #force_inline proc(p: ^Parsed_Patch, n: Patch_Note) -> string {
	return p.raw[n.mode_start:n.mode_end]
}

patch_row_text :: #force_inline proc(p: ^Parsed_Patch, r: Diff_Row) -> string {
	return p.raw[r.text_start:r.text_end]
}

patch_is_binary :: proc(p: ^Parsed_Patch) -> bool {
	for n in p.notes {
		if n.kind == .Binary do return true
	}
	return false
}

@(private)
patch_parse_uint :: proc(s: string, pos: ^int) -> (val: int, ok: bool) {
	p := pos^
	start := p
	acc := 0
	for p < len(s) && s[p] >= '0' && s[p] <= '9' {
		acc = acc * 10 + int(s[p] - '0')
		p += 1
	}
	if p == start do return 0, false
	pos^ = p
	return acc, true
}

// Matches `/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@ ?(.*)$/` (JS `.` excludes `\r`, `\n`, U+2028, U+2029).
@(private)
patch_parse_hunk_header :: proc(line: string, line_off: u32) -> (old_start, new_start: int, sec_start, sec_end: u32, ok: bool) {
	if !strings.has_prefix(line, "@@ -") do return 0, 0, 0, 0, false
	p := 4
	old_n, ok_old := patch_parse_uint(line, &p)
	if !ok_old do return 0, 0, 0, 0, false
	if p < len(line) && line[p] == ',' {
		p += 1
		if _, ok_c := patch_parse_uint(line, &p); !ok_c do return 0, 0, 0, 0, false
	}
	if p + 2 > len(line) || line[p] != ' ' || line[p + 1] != '+' do return 0, 0, 0, 0, false
	p += 2
	new_n, ok_new := patch_parse_uint(line, &p)
	if !ok_new do return 0, 0, 0, 0, false
	if p < len(line) && line[p] == ',' {
		p += 1
		if _, ok_c2 := patch_parse_uint(line, &p); !ok_c2 do return 0, 0, 0, 0, false
	}
	if p + 3 > len(line) || line[p] != ' ' || line[p + 1] != '@' || line[p + 2] != '@' do return 0, 0, 0, 0, false
	p += 3
	if p < len(line) && line[p] == ' ' {
		p += 1
	}
	// JS regex `.` does not match CR/LF (nor U+2028/U+2029).
	for i := p; i < len(line); i += 1 {
		if line[i] == '\r' || line[i] == '\n' do return 0, 0, 0, 0, false
	}
	return old_n, new_n, line_off + u32(p), line_off + u32(len(line)), true
}

@(private)
patch_note_of :: proc(line: string, line_off: u32) -> (note: Patch_Note, ok: bool) {
	if strings.has_prefix(line, "Binary files ") || line == "GIT binary patch" {
		return Patch_Note{kind = .Binary}, true
	}
	if strings.has_prefix(line, "rename from ") {
		pfx :: len("rename from ")
		return Patch_Note{kind = .Renamed, from_start = line_off + u32(pfx), from_end = line_off + u32(len(line))}, true
	}
	if strings.has_prefix(line, "copy from ") {
		pfx :: len("copy from ")
		return Patch_Note{kind = .Copied, from_start = line_off + u32(pfx), from_end = line_off + u32(len(line))}, true
	}
	if strings.has_prefix(line, "new file mode ") {
		pfx :: len("new file mode ")
		return Patch_Note{kind = .New_File, mode_start = line_off + u32(pfx), mode_end = line_off + u32(len(line))}, true
	}
	if strings.has_prefix(line, "deleted file mode ") {
		pfx :: len("deleted file mode ")
		return Patch_Note{kind = .Deleted_File, mode_start = line_off + u32(pfx), mode_end = line_off + u32(len(line))}, true
	}
	if strings.has_prefix(line, "old mode ") {
		pfx :: len("old mode ")
		return Patch_Note{kind = .Mode, from_start = line_off + u32(pfx), from_end = line_off + u32(len(line))}, true
	}
	if strings.has_prefix(line, "new mode ") {
		pfx :: len("new mode ")
		return Patch_Note{kind = .Mode, to_start = line_off + u32(pfx), to_end = line_off + u32(len(line))}, true
	}
	return {}, false
}

// Parses unified diff `text` (first file only if multiple).
// When `clone_raw` is true, clones `text` once into `p.raw` using `allocator`.
parse_patch :: proc(text: string, clone_raw: bool = true, allocator := context.allocator) -> Parsed_Patch {
	p: Parsed_Patch
	if clone_raw && len(text) > 0 {
		p.raw = strings.clone(text, allocator)
		p.owns_raw = true
	} else {
		p.raw = text
		p.owns_raw = false
	}
	p.notes = make([dynamic]Patch_Note, 0, 4, allocator)
	p.rows = make([dynamic]Diff_Row, 0, 32, allocator)

	raw := p.raw
	if len(raw) == 0 do return p

	// Mirror `const lines = text.split("\n"); if (lines.at(-1) === "") lines.pop();`
	effective_len := len(raw)
	if effective_len > 0 && raw[effective_len - 1] == '\n' {
		effective_len -= 1
	}

	// Head loop: scan until first `@@` line.
	pos := 0
	for pos <= effective_len {
		rel := strings.index_byte(raw[pos:effective_len], '\n')
		end := rel >= 0 ? pos + rel : effective_len
		line := raw[pos:end]
		if strings.has_prefix(line, "@@") {
			break
		}
		if note, has_note := patch_note_of(line, u32(pos)); has_note {
			if note.kind == .Mode && len(p.notes) > 0 && p.notes[len(p.notes) - 1].kind == .Mode {
				p.notes[len(p.notes) - 1].to_start = note.to_start
				p.notes[len(p.notes) - 1].to_end = note.to_end
			} else {
				append(&p.notes, note)
			}
		}
		if rel < 0 {
			pos = effective_len + 1
			break
		}
		pos = end + 1
	}

	// Body loop: hunks, code lines, and `\ No newline at end of file`.
	old_num := 0
	new_num := 0
	for pos <= effective_len {
		rel := strings.index_byte(raw[pos:effective_len], '\n')
		end := rel >= 0 ? pos + rel : effective_len
		line := raw[pos:end]
		line_off := u32(pos)

		if strings.has_prefix(line, "diff --git ") {
			break
		}

		if old_s, new_s, sec_s, sec_e, is_hunk := patch_parse_hunk_header(line, line_off); is_hunk {
			old_num = old_s
			new_num = new_s
			append(&p.rows, Diff_Row{
				kind       = .Hunk,
				old_line   = old_num,
				new_line   = new_num,
				text_start = sec_s,
				text_end   = sec_e,
			})
		} else if len(line) > 0 && line[0] == '\\' {
			if len(p.rows) > 0 && p.rows[len(p.rows) - 1].kind == .Line {
				p.rows[len(p.rows) - 1].no_newline = true
			}
		} else if len(line) == 0 {
			append(&p.rows, Diff_Row{
				kind       = .Line,
				change     = .Same,
				has_old    = true,
				has_new    = true,
				old_line   = old_num,
				new_line   = new_num,
				text_start = line_off,
				text_end   = line_off,
			})
			if old_num > p.max_line do p.max_line = old_num
			if new_num > p.max_line do p.max_line = new_num
			old_num += 1
			new_num += 1
		} else {
			sign := line[0]
			switch sign {
			case '+':
				append(&p.rows, Diff_Row{
					kind       = .Line,
					change     = .Add,
					has_new    = true,
					new_line   = new_num,
					text_start = line_off + 1,
					text_end   = line_off + u32(len(line)),
				})
				if new_num > p.max_line do p.max_line = new_num
				new_num += 1
			case '-':
				append(&p.rows, Diff_Row{
					kind       = .Line,
					change     = .Remove,
					has_old    = true,
					old_line   = old_num,
					text_start = line_off + 1,
					text_end   = line_off + u32(len(line)),
				})
				if old_num > p.max_line do p.max_line = old_num
				old_num += 1
			case ' ':
				append(&p.rows, Diff_Row{
					kind       = .Line,
					change     = .Same,
					has_old    = true,
					has_new    = true,
					old_line   = old_num,
					new_line   = new_num,
					text_start = line_off + 1,
					text_end   = line_off + u32(len(line)),
				})
				if old_num > p.max_line do p.max_line = old_num
				if new_num > p.max_line do p.max_line = new_num
				old_num += 1
				new_num += 1
			}
		}

		if rel < 0 {
			break
		}
		pos = end + 1
	}

	return p
}

// ============================================================================
// Split Diff Pairing (`patch_split_rows`), mirroring upstream `diff-lines.tsx:splitRows`.
// ============================================================================

Split_Row_Kind :: enum u8 {
	Hunk = 0,
	Pair,
}

Split_Row :: struct {
	kind:      Split_Row_Kind,
	row:       int,  // for `.Hunk`: index into `Parsed_Patch.rows`
	has_left:  bool, // for `.Pair`: whether `left` is present
	left:      int,  // index into `Parsed_Patch.rows` (old side)
	has_right: bool, // for `.Pair`: whether `right` is present
	right:     int,  // index into `Parsed_Patch.rows` (new side)
}

// Pairs unified diff rows for split layout:
// - `.Hunk` spans full width as a single `.Hunk` entry.
// - `.Same` lines appear on both left and right.
// - A run of consecutive `.Remove` lines followed by `.Add` lines pairs 1:1, leaving extra slots empty.
// - A `.Remove` after `.Add` starts a new run.
patch_split_rows :: proc(rows: []Diff_Row, allocator := context.allocator) -> [dynamic]Split_Row {
	found := make([dynamic]Split_Row, 0, len(rows), allocator)
	removed := make([dynamic]int, 0, 16, context.temp_allocator)
	added := make([dynamic]int, 0, 16, context.temp_allocator)

	at := 0
	for at < len(rows) {
		r := rows[at]
		if r.kind == .Hunk {
			append(&found, Split_Row{kind = .Hunk, row = at})
			at += 1
			continue
		}
		if r.change == .Same {
			append(&found, Split_Row{
				kind      = .Pair,
				has_left  = true,
				left      = at,
				has_right = true,
				right     = at,
			})
			at += 1
			continue
		}
		clear(&removed)
		clear(&added)
		for at < len(rows) {
			next := rows[at]
			if next.kind != .Line || next.change == .Same do break
			// A removal after additions starts a new run.
			if next.change == .Remove && len(added) > 0 do break
			if next.change == .Remove {
				append(&removed, at)
			} else {
				append(&added, at)
			}
			at += 1
		}
		n := max(len(removed), len(added))
		for pair := 0; pair < n; pair += 1 {
			sr := Split_Row{kind = .Pair}
			if pair < len(removed) {
				sr.has_left = true
				sr.left = removed[pair]
			}
			if pair < len(added) {
				sr.has_right = true
				sr.right = added[pair]
			}
			append(&found, sr)
		}
	}
	return found
}
