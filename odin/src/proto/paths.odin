package pi_odin_proto

import "core:strings"

// Machine-spelling full path utilities matching upstream `src/api/v1/shared/full-paths.ts`.
// Rules are inferred strictly from each path's own spelling (never `ODIN_OS`), so a macOS client
// viewing a Windows machine displays and manipulates `C:\…` and `\\server\share\…` accurately.
// Name comparisons are exact byte equality (no case folding).

Path_System :: enum u8 {
	Unknown = 0,
	Posix,
	Windows,
}

Path_Parts :: struct {
	system: Path_System,
	root:   string,          // "/", "C:\", or "\\server\share\"
	names:  [dynamic]string, // cloned segment names
}

Path_Crumb :: struct {
	name: string,
	path: string,
}

@(private)
path_is_ascii_alpha :: #force_inline proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

path_is_sep :: #force_inline proc(sys: Path_System, b: u8) -> bool {
	switch sys {
	case .Posix:   return b == '/'
	case .Windows: return b == '\\' || b == '/'
	case .Unknown: return false
	}
	return false
}

path_sep_string :: #force_inline proc(sys: Path_System) -> string {
	return sys == .Windows ? "\\" : "/"
}

// Returns the length of `path`'s root prefix and its inferred system, or (0, .Unknown) for relative paths.
// Matches `POSIX_PATHS` (`/`), Windows drive (`[A-Za-z]:[/\]`), and Windows UNC share
// (`\\[^/\]+[/\][^/\]+(?:[/\]|$)`).
path_root_length :: proc(path: string) -> (length: int, sys: Path_System) {
	if len(path) == 0 do return 0, .Unknown
	if path[0] == '/' do return 1, .Posix

	// Windows drive root: `C:\` or `C:/`
	if len(path) >= 3 && path_is_ascii_alpha(path[0]) && path[1] == ':' && (path[2] == '\\' || path[2] == '/') {
		return 3, .Windows
	}

	// Windows UNC share root: `\\server\share` (or `\\server/share`, optionally followed by separator)
	if len(path) >= 5 && path[0] == '\\' && path[1] == '\\' {
		i := 2
		for i < len(path) && path[i] != '\\' && path[i] != '/' {
			i += 1
		}
		if i == 2 || i >= len(path) do return 0, .Unknown // empty server or missing separator before share
		share_start := i + 1
		j := share_start
		for j < len(path) && path[j] != '\\' && path[j] != '/' {
			j += 1
		}
		if j == share_start do return 0, .Unknown // empty share name
		if j < len(path) {
			return j + 1, .Windows
		}
		return j, .Windows
	}

	return 0, .Unknown
}

path_is_full :: proc(path: string) -> bool {
	n, _ := path_root_length(path)
	return n > 0
}

@(private)
path_root_of :: proc(spelled: string, sys: Path_System, allocator := context.temp_allocator) -> string {
	if sys == .Posix do return strings.clone("/", allocator)
	bare := spelled
	if len(bare) > 0 && path_is_sep(.Windows, bare[len(bare) - 1]) {
		bare = bare[:len(bare) - 1]
	}
	b := strings.builder_make(0, len(bare) + 1, allocator)
	for i := 0; i < len(bare); i += 1 {
		ch := bare[i]
		strings.write_byte(&b, ch == '/' ? '\\' : ch)
	}
	strings.write_byte(&b, '\\')
	return strings.to_string(b)
}

@(private)
path_push_split :: proc(names: ^[dynamic]string, text: string, sys: Path_System, allocator := context.temp_allocator) {
	if len(text) == 0 do return
	start := 0
	for i := 0; i <= len(text); i += 1 {
		if i == len(text) || path_is_sep(sys, text[i]) {
			seg := text[start:i]
			start = i + 1
			if len(seg) == 0 || seg == "." do continue
			if seg == ".." {
				if len(names^) > 0 {
					last := pop(names)
					delete(last, allocator)
				}
			} else {
				append(names, strings.clone(seg, allocator))
			}
		}
	}
}

path_parts_destroy :: proc(p: ^Path_Parts, allocator := context.allocator) {
	if len(p.root) > 0 {
		delete(p.root, allocator)
		p.root = ""
	}
	for n in p.names {
		if len(n) > 0 do delete(n, allocator)
	}
	delete(p.names)
	p^ = {}
}

// Decomposes full path `path` (and optional `relative`) by its system's rules, resolving `.` and `..`.
// If `relative` is itself a full path, `relative` replaces `path` and its own rules apply.
path_parts :: proc(path: string, relative: string = "", allocator := context.temp_allocator) -> (parts: Path_Parts, ok: bool) {
	rel_full := len(relative) > 0 && path_is_full(relative)
	base := rel_full ? relative : path
	root_len, sys := path_root_length(base)
	if root_len == 0 || sys == .Unknown do return {}, false

	names := make([dynamic]string, 0, 8, allocator)
	path_push_split(&names, base[root_len:], sys, allocator)
	if !rel_full && len(relative) > 0 {
		path_push_split(&names, relative, sys, allocator)
	}
	return Path_Parts{
		system = sys,
		root   = path_root_of(base[:root_len], sys, allocator),
		names  = names,
	}, true
}

// Reconstructs a full path from `(system, root, names)` using its system's separator.
path_of_parts :: proc(sys: Path_System, root: string, names: []string, allocator := context.temp_allocator) -> string {
	if sys == .Unknown || len(root) == 0 do return ""
	sep := path_sep_string(sys)
	b := strings.builder_make(0, len(root) + len(names) * 12, allocator)
	strings.write_string(&b, root)
	for name, i in names {
		if i > 0 do strings.write_string(&b, sep)
		strings.write_string(&b, name)
	}
	return strings.to_string(b)
}

// Reconstructs a full path from `parts` using its system's separator.
path_of :: proc(parts: Path_Parts, allocator := context.temp_allocator) -> string {
	return path_of_parts(parts.system, parts.root, parts.names[:], allocator)
}

// Normalizes a full path (resolving `.`, `..`, duplicate/trailing separators, Windows `/` -> `\`).
path_normal :: proc(path: string, allocator := context.temp_allocator) -> (string, bool) {
	parts, ok := path_parts(path, "", context.temp_allocator)
	if !ok do return "", false
	return path_of(parts, allocator), true
}

// Appends `relative` strictly under `folder`'s own system rules (a POSIX folder's `C:\x` stays one name).
path_appended :: proc(folder, relative: string, allocator := context.temp_allocator) -> (string, bool) {
	parts, ok := path_parts(folder, "", context.temp_allocator)
	if !ok do return "", false
	if len(relative) > 0 {
		path_push_split(&parts.names, relative, parts.system, context.temp_allocator)
	}
	return path_of(parts, allocator), true
}

// Returns the parent folder holding full path `path` (a root is its own parent).
path_parent :: proc(path: string, allocator := context.temp_allocator) -> (string, bool) {
	parts, ok := path_parts(path, "", context.temp_allocator)
	if !ok do return "", false
	names := parts.names[:]
	if len(names) > 0 {
		names = names[:len(names) - 1]
	}
	return path_of_parts(parts.system, parts.root, names, allocator), true
}

// Returns the last non-empty name component of a full or relative path, or "" for a root.
path_last_name :: proc(path: string) -> string {
	root_len, sys := path_root_length(path)
	if sys == .Unknown {
		sys = .Windows // relative path: split on either `/` or `\` matching upstream `lastName`
	}
	rest := path[root_len:]
	end := len(rest)
	for end > 0 && path_is_sep(sys, rest[end - 1]) {
		end -= 1
	}
	if end == 0 do return ""
	start := end
	for start > 0 && !path_is_sep(sys, rest[start - 1]) {
		start -= 1
	}
	return rest[start:end]
}

// Returns true and the depth (`0` when equal, `> 0` when strictly inside) if full path `path` is
// at or below full folder `folder`. Names compare by exact byte equality (never case-folded).
path_is_below :: proc(folder, path: string) -> (depth: int, ok: bool) {
	outer, ok_o := path_parts(folder, "", context.temp_allocator)
	inner, ok_i := path_parts(path, "", context.temp_allocator)
	if !ok_o || !ok_i do return 0, false
	if outer.system != inner.system do return 0, false
	if outer.root != inner.root do return 0, false
	if len(inner.names) < len(outer.names) do return 0, false
	for i := 0; i < len(outer.names); i += 1 {
		if outer.names[i] != inner.names[i] do return 0, false
	}
	return len(inner.names) - len(outer.names), true
}

// Returns the segment names of full path `path` below full folder `folder` (empty slice if equal).
path_below :: proc(folder, path: string, allocator := context.temp_allocator) -> (names: [dynamic]string, ok: bool) {
	outer, ok_o := path_parts(folder, "", context.temp_allocator)
	inner, ok_i := path_parts(path, "", context.temp_allocator)
	if !ok_o || !ok_i do return nil, false
	if outer.system != inner.system || outer.root != inner.root || len(inner.names) < len(outer.names) {
		return nil, false
	}
	for i := 0; i < len(outer.names); i += 1 {
		if outer.names[i] != inner.names[i] do return nil, false
	}
	out := make([dynamic]string, 0, len(inner.names) - len(outer.names), allocator)
	for i := len(outer.names); i < len(inner.names); i += 1 {
		append(&out, strings.clone(inner.names[i], allocator))
	}
	return out, true
}

// Formats full path `path` relative to `home` (`~` or `~/...` / `~\...`).
// Returns ("", false) if `path` is outside `home` or if `home` itself is a root (`/` or `C:\`).
path_from_home :: proc(path, home: string, allocator := context.temp_allocator) -> (string, bool) {
	home_parts, ok_h := path_parts(home, "", context.temp_allocator)
	if !ok_h || len(home_parts.names) == 0 do return "", false
	below, ok_b := path_below(home, path, context.temp_allocator)
	if !ok_b do return "", false
	if len(below) == 0 do return strings.clone("~", allocator), true

	sep := path_sep_string(home_parts.system)
	b := strings.builder_make(0, 1 + len(below) * 12, allocator)
	strings.write_byte(&b, '~')
	for name in below {
		strings.write_string(&b, sep)
		strings.write_string(&b, name)
	}
	return strings.to_string(b), true
}

// Returns the outermost folder in `reach` that holds `path` (maximum depth below it).
// When `len(reach) == 0`, returns ("", false) meaning no reach restriction (up to filesystem root).
// When `len(reach) > 0` and none holds `path`, returns (`path`, true) as the floor (matching upstream `topOf`).
path_outermost_reach :: proc(reach: []string, path: string) -> (top: string, restricted: bool) {
	if len(reach) == 0 do return "", false
	best := ""
	best_depth := -1
	for folder in reach {
		if depth, ok := path_is_below(folder, path); ok {
			if depth > best_depth {
				best_depth = depth
				best = folder
			}
		}
	}
	if best_depth >= 0 {
		return best, true
	}
	return path, true
}

// Computes breadcrumb steps for `folder` (starting from `~` when inside a non-root `home`, else from root),
// clamped at `top` when non-empty. Always includes `folder` itself as the last step.
path_breadcrumbs :: proc(folder, home: string, top: string = "", allocator := context.temp_allocator) -> [dynamic]Path_Crumb {
	out := make([dynamic]Path_Crumb, 0, 8, allocator)
	parts, ok := path_parts(folder, "", context.temp_allocator)
	if !ok {
		if len(folder) > 0 {
			append(&out, Path_Crumb{
				name = strings.clone(folder, allocator),
				path = strings.clone(folder, allocator),
			})
		}
		return out
	}

	from := 0
	use_home := false
	if len(home) > 0 {
		if hp, ok_h := path_parts(home, "", context.temp_allocator); ok_h && len(hp.names) > 0 {
			if depth, ok_b := path_is_below(home, folder); ok_b {
				from = len(parts.names) - depth
				use_home = true
			}
		}
	}

	// Build steps from `from` through `len(parts.names)`, then clamp by `top` if set.
	for count := from; count <= len(parts.names); count += 1 {
		step_path := path_of_parts(parts.system, parts.root, parts.names[:count], context.temp_allocator)
		is_last := count == len(parts.names)
		if !is_last && len(top) > 0 {
			if _, ok_top := path_is_below(top, step_path); !ok_top {
				continue
			}
		}
		step_name: string
		if count == 0 {
			step_name = parts.root
		} else if count == from && use_home {
			step_name = "~"
		} else {
			step_name = parts.names[count - 1]
		}
		append(&out, Path_Crumb{
			name = strings.clone(step_name, allocator),
			path = strings.clone(step_path, allocator),
		})
	}
	return out
}

// Computes full-path ancestor list for the PathMenu, starting at `folder` (index 0) and walking up
// to `top` (when non-empty) or filesystem root (when `top` is empty).
path_ancestors :: proc(folder: string, top: string = "", allocator := context.temp_allocator) -> [dynamic]Path_Crumb {
	out := make([dynamic]Path_Crumb, 0, 8, allocator)
	parts, ok := path_parts(folder, "", context.temp_allocator)
	if !ok {
		if len(folder) > 0 {
			append(&out, Path_Crumb{
				name = strings.clone(folder, allocator),
				path = strings.clone(folder, allocator),
			})
		}
		return out
	}

	for count := len(parts.names); count >= 0; count -= 1 {
		step_path := path_of_parts(parts.system, parts.root, parts.names[:count], context.temp_allocator)
		is_current := count == len(parts.names)
		if !is_current && len(top) > 0 {
			if _, ok_top := path_is_below(top, step_path); !ok_top {
				break
			}
		}
		step_name := count == 0 ? parts.root : parts.names[count - 1]
		append(&out, Path_Crumb{
			name = strings.clone(step_name, allocator),
			path = strings.clone(step_path, allocator),
		})
	}
	return out
}
