package pi_odin_a11y

import "core:c"
import "core:fmt"
import "core:hash"
import "core:mem"
import "core:strings"

// Semantic accessibility tree exported across `pi_odin_view_a11y_snapshot` so the host shell can
// materialize `NSAccessibilityElement` (macOS) and `AutomationPeer` (WinUI 3) trees.

Role :: enum u32 {
	Group      = 1,
	Button     = 2,
	Text_Input = 3,
	List       = 4,
	List_Item  = 5,
	Static     = 6,
	Window     = 7,
	Menu       = 8,
	Menu_Item  = 9,
	Dialog     = 10,
}

Action_Kind :: enum c.int32_t {
	Press    = 1,
	Focus    = 2,
	Select   = 3,
	Toggle   = 4,
	Expand   = 5,
	Collapse = 6,
}

// Well-known deterministic node IDs so host bridges keep stable AutomationPeer / NSAccessibility identity.
NODE_ROOT                 :: u64(1)
NODE_TITLEBAR             :: u64(10)
NODE_BTN_CLASSIC          :: u64(11)
NODE_BTN_THEME            :: u64(12)
NODE_BTN_QUICK_MENU       :: u64(13)
NODE_BTN_SEARCH_TOP       :: u64(14)
NODE_SIDEBAR              :: u64(20)
NODE_BTN_SIDEBAR_SEARCH   :: u64(21)
NODE_BTN_SIDEBAR_INBOX    :: u64(22)
NODE_BTN_NEW_SESSION      :: u64(23)
NODE_BTN_TOGGLE_RAIL      :: u64(24)
NODE_BTN_BACKDROP         :: u64(25)
NODE_SESSION_LIST         :: u64(30)
NODE_CONTENT_POD          :: u64(40)
NODE_COMPOSER_INPUT       :: u64(41)
NODE_BTN_SEND             :: u64(42)
NODE_BTN_STOP             :: u64(43)
NODE_BTN_FALLBACK_CLASSIC :: u64(44)
NODE_PALETTE_DIALOG       :: u64(50)
NODE_PALETTE_INPUT        :: u64(51)
NODE_MENU_ROOT            :: u64(60)

NODE_SESSION_BASE         :: u64(1000)
NODE_INBOX_APPROVE_BASE   :: u64(2000)
NODE_INBOX_REJECT_BASE    :: u64(3000)
NODE_MENU_ITEM_BASE       :: u64(4000)
NODE_PALETTE_ITEM_BASE    :: u64(5000)

Node :: struct {
	id:       u64,
	parent:   u64,
	role:     Role,
	name:     string,
	value:    string,
	x, y:     f32,
	w, h:     f32,
	enabled:  bool,
	focused:  bool,
	selected: bool,
	expanded: bool,
}

Tree :: struct {
	nodes:       [dynamic]Node,
	struct_hash: u64,
	prev_hash:   u64,
	json_cache:  [dynamic]u8,
	json_dirty:  bool,
}

tree_destroy :: proc(t: ^Tree) {
	tree_clear_nodes(t)
	delete(t.nodes)
	delete(t.json_cache)
}

tree_clear_nodes :: proc(t: ^Tree) {
	for &n in t.nodes {
		if len(n.name) > 0 do delete(n.name)
		if len(n.value) > 0 do delete(n.value)
	}
	clear(&t.nodes)
}

tree_begin :: proc(t: ^Tree) {
	tree_clear_nodes(t)
}

tree_push :: proc(t: ^Tree, node: Node) {
	cloned := node
	if len(node.name) > 0 {
		cloned.name = strings.clone(node.name)
	}
	if len(node.value) > 0 {
		cloned.value = strings.clone(node.value)
	}
	append(&t.nodes, cloned)
}

tree_end :: proc(t: ^Tree) -> (changed: bool) {
	h := u64(14695981039346656037)
	for n in t.nodes {
		ids := [3]u64{n.id, n.parent, u64(n.role)}
		h = hash.fnv64a(mem.ptr_to_bytes(&ids), h)
		if len(n.name) > 0 {
			h = hash.fnv64a(transmute([]u8)n.name, h)
		}
		if len(n.value) > 0 {
			h = hash.fnv64a(transmute([]u8)n.value, h)
		}
		flags := u8(0)
		if n.enabled do flags |= 1
		if n.focused do flags |= 2
		if n.selected do flags |= 4
		if n.expanded do flags |= 8
		h = hash.fnv64a([]u8{flags}, h)
		// Quantize geometry to 1px so subpixel animations do not spam a11y_changed.
		rect_q := [4]i32{i32(n.x + 0.5), i32(n.y + 0.5), i32(n.w + 0.5), i32(n.h + 0.5)}
		h = hash.fnv64a(mem.ptr_to_bytes(&rect_q), h)
	}

	t.struct_hash = h
	if t.struct_hash != t.prev_hash {
		t.prev_hash = t.struct_hash
		t.json_dirty = true
		return true
	}
	return false
}

role_to_string :: proc(r: Role) -> string {
	switch r {
	case .Group:      return "group"
	case .Button:     return "button"
	case .Text_Input: return "textInput"
	case .List:       return "list"
	case .List_Item:  return "listItem"
	case .Static:     return "staticText"
	case .Window:     return "window"
	case .Menu:       return "menu"
	case .Menu_Item:  return "menuItem"
	case .Dialog:     return "dialog"
	}
	return "group"
}

tree_serialize_json :: proc(t: ^Tree) -> []u8 {
	if !t.json_dirty && len(t.json_cache) > 0 {
		return t.json_cache[:]
	}

	clear(&t.json_cache)
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)

	strings.write_string(&b, `{"version":1,"nodes":[`)
	for n, idx in t.nodes {
		if idx > 0 {
			strings.write_byte(&b, ',')
		}
		strings.write_byte(&b, '{')
		fmt.sbprintf(&b, `"id":%d,"parent":%d,"role":"%s","name":`, n.id, n.parent, role_to_string(n.role))
		write_escaped_json(&b, n.name)
		if len(n.value) > 0 {
			strings.write_string(&b, `,"value":`)
			write_escaped_json(&b, n.value)
		}
		fmt.sbprintf(&b, `,"rect":[%.1f,%.1f,%.1f,%.1f]`, n.x, n.y, n.w, n.h)
		fmt.sbprintf(
			&b,
			`,"enabled":%s,"focused":%s,"selected":%s,"expanded":%s`,
			n.enabled ? "true" : "false",
			n.focused ? "true" : "false",
			n.selected ? "true" : "false",
			n.expanded ? "true" : "false",
		)
		strings.write_byte(&b, '}')
	}
	strings.write_string(&b, `]}`)

	out := strings.to_string(b)
	append(&t.json_cache, ..(transmute([]u8)out))
	t.json_dirty = false
	return t.json_cache[:]
}

// Writes the UTF-8 JSON snapshot into `buf` if non-nil and `cap >= needed`.
// Always returns the exact required byte length (matching `pi_odin_view_a11y_snapshot`).
tree_write_snapshot :: proc(t: ^Tree, buf: [^]u8, cap: c.size_t) -> c.size_t {
	data := tree_serialize_json(t)
	needed := c.size_t(len(data))
	if buf != nil && cap >= needed && needed > 0 {
		copy(buf[:needed], data)
	}
	return needed
}

@(private)
write_escaped_json :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		switch ch {
		case '"':  strings.write_string(b, `\"`)
		case '\\': strings.write_string(b, `\\`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case:
			if ch < 0x20 {
				fmt.sbprintf(b, `\u%04x`, ch)
			} else {
				strings.write_byte(b, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}
