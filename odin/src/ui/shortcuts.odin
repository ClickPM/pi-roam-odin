package pi_odin_ui

import "core:fmt"
import "core:strings"
import proto "../proto"

// Single source of truth for all keyboard shortcuts (SD-B B6).
// `shell_handle_key` matches against `SHORTCUT_TABLE`; menus, Command Palette, sidebar,
// and the Account -> Keyboard shortcuts page all format labels from this same table.

KEY_MOD_NONE  :: u32(0)
KEY_MOD_SHIFT :: u32(1)
KEY_MOD_CTRL  :: u32(2)
KEY_MOD_ALT   :: u32(4)
KEY_MOD_META  :: u32(8)
KEY_MOD_MASK  :: u32(0xF)

Key_Id :: enum u8 {
	A, B, C, E, F, G, I, J, K, M, N, Q, V, W, X, Y, Z,
	Comma, Semicolon, Backslash,
	Enter, Numpad_Enter, Tab, Escape, Backspace, Delete, Space,
	Left, Right, Up, Down, Page_Up, Page_Down, Home, End, F5,
}

// Hosts report native codes: `VK_*` on Windows, `kVK_*` on macOS. The two sets overlap (13 is Return on
// Windows but `W` on macOS), so a code may only be read with the column of the platform that sent it.
key_code_for :: proc(platform: proto.Platform_Kind, id: Key_Id) -> u32 {
	Pair :: struct { win, mac: u32 }
	@(static, rodata)
	codes := [Key_Id]Pair{
		.A            = {0x41, 0},
		.B            = {0x42, 11},
		.C            = {0x43, 8},
		.E            = {0x45, 14},
		.F            = {0x46, 3},
		.G            = {0x47, 5},
		.I            = {0x49, 34},
		.J            = {0x4A, 38},
		.K            = {0x4B, 40},
		.M            = {0x4D, 46},
		.N            = {0x4E, 45},
		.Q            = {0x51, 12},
		.V            = {0x56, 9},
		.W            = {0x57, 13},
		.X            = {0x58, 7},
		.Y            = {0x59, 16},
		.Z            = {0x5A, 6},
		.Comma        = {0xBC, 43},
		.Semicolon    = {0xBA, 41},
		.Backslash    = {0xDC, 42},
		.Enter        = {0x0D, 36},
		.Numpad_Enter = {0x0D, 76},
		.Tab          = {0x09, 48},
		.Escape       = {0x1B, 53},
		.Backspace    = {0x08, 51},
		.Delete       = {0x2E, 117},
		.Space        = {0x20, 49},
		.Left         = {0x25, 123},
		.Right        = {0x27, 124},
		.Up           = {0x26, 126},
		.Down         = {0x28, 125},
		.Page_Up      = {0x21, 116},
		.Page_Down    = {0x22, 121},
		.Home         = {0x24, 115},
		.End          = {0x23, 119},
		.F5           = {0x74, 96},
	}
	// Before the host context arrives, the build target says which host is sending.
	is_mac := proto.platform_is_macos(platform)
	return is_mac ? codes[id].mac : codes[id].win
}

key_is :: #force_inline proc(platform: proto.Platform_Kind, code: u32, id: Key_Id) -> bool {
	return code == key_code_for(platform, id)
}

Shortcut_Group :: enum u8 {
	Coding = 0,
	Panes,
	Window,
}

Shortcut_Command :: enum u8 {
	Command_Menu = 0,
	New_Session,
	Switch_Session,
	Change_Model,
	Open_Inbox,
	Stop_Agent,
	Toggle_Sidebar,
	Quote_Reply,
	Send_Follow_Up,
	Inbox_Next,
	Inbox_Previous,

	Split_Right,
	Split_Down,
	Split_Left,
	Split_Up,
	Zoom_Pane,
	Close_Pane,
	Next_Tab,

	Toggle_Engine,
	Toggle_Engine_Alt,
	Open_Settings,

	Edit_Cut,
	Edit_Copy,
	Edit_Paste,
	Palette_Back,
}

Key_Binding_Step :: struct {
	mods: u32,
	key:  Key_Id,
}

Platform_Binding :: struct {
	first:      Key_Binding_Step,
	has_second: bool,
	second:     Key_Binding_Step,
}

Shortcut_Entry :: struct {
	cmd:               Shortcut_Command,
	label_key:         I18n_Key,
	group:             Shortcut_Group,
	mac:               Platform_Binding,
	win:               Platform_Binding,
	show_in_keys_page: bool,
	has_alt_cmd:       bool,
	alt_cmd:           Shortcut_Command,
}

SHORTCUT_TABLE :: [Shortcut_Command]Shortcut_Entry{
	.Command_Menu = {
		cmd               = .Command_Menu,
		label_key         = .Palette_Title,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .K}},
		win               = {first = {KEY_MOD_CTRL, .K}},
		show_in_keys_page = true,
	},
	.New_Session = {
		cmd               = .New_Session,
		label_key         = .Rail_New_Session,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .N}},
		win               = {first = {KEY_MOD_CTRL, .N}},
		show_in_keys_page = true,
	},
	.Switch_Session = {
		cmd               = .Switch_Session,
		label_key         = .Palette_Cmd_Switch_Session,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .J}},
		win               = {first = {KEY_MOD_CTRL, .J}},
		show_in_keys_page = true,
	},
	.Change_Model = {
		cmd               = .Change_Model,
		label_key         = .Palette_Cmd_Change_Model,
		group             = .Coding,
		mac               = {first = {KEY_MOD_SHIFT | KEY_MOD_META, .M}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_SHIFT, .M}},
		show_in_keys_page = true,
	},
	.Open_Inbox = {
		cmd               = .Open_Inbox,
		label_key         = .Rail_Open_Inbox,
		group             = .Coding,
		mac               = {first = {KEY_MOD_SHIFT | KEY_MOD_META, .I}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_SHIFT, .I}},
		show_in_keys_page = true,
	},
	.Stop_Agent = {
		cmd               = .Stop_Agent,
		label_key         = .Composer_Stop_Agent,
		group             = .Coding,
		mac               = {first = {KEY_MOD_NONE, .Escape}},
		win               = {first = {KEY_MOD_NONE, .Escape}},
		show_in_keys_page = true,
	},
	.Toggle_Sidebar = {
		cmd               = .Toggle_Sidebar,
		label_key         = .Rail_Hide,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .B}},
		win               = {first = {KEY_MOD_CTRL, .B}},
		show_in_keys_page = true,
	},
	.Quote_Reply = {
		cmd               = .Quote_Reply,
		label_key         = .Menu_Quote_In_Reply,
		group             = .Coding,
		mac               = {first = {KEY_MOD_ALT | KEY_MOD_META, .Q}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_ALT, .Q}},
		show_in_keys_page = true,
	},
	.Send_Follow_Up = {
		cmd               = .Send_Follow_Up,
		label_key         = .Composer_Send_Follow_Up,
		group             = .Coding,
		mac               = {first = {KEY_MOD_ALT, .Enter}},
		win               = {first = {KEY_MOD_ALT, .Enter}},
		show_in_keys_page = true,
	},
	.Inbox_Next = {
		cmd               = .Inbox_Next,
		label_key         = .Inbox_Next_Request,
		group             = .Coding,
		mac               = {first = {KEY_MOD_NONE, .J}},
		win               = {first = {KEY_MOD_NONE, .J}},
		show_in_keys_page = true,
	},
	.Inbox_Previous = {
		cmd               = .Inbox_Previous,
		label_key         = .Inbox_Previous_Request,
		group             = .Coding,
		mac               = {first = {KEY_MOD_NONE, .K}},
		win               = {first = {KEY_MOD_NONE, .K}},
		show_in_keys_page = true,
	},
	.Split_Right = {
		cmd               = .Split_Right,
		label_key         = .Menu_Split_Right_Full,
		group             = .Panes,
		mac               = {first = {KEY_MOD_META, .Backslash}},
		win               = {first = {KEY_MOD_CTRL, .Backslash}},
		show_in_keys_page = true,
	},
	.Split_Down = {
		cmd               = .Split_Down,
		label_key         = .Menu_Split_Down_Full,
		group             = .Panes,
		mac               = {first = {KEY_MOD_SHIFT | KEY_MOD_META, .Backslash}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_SHIFT, .Backslash}},
		show_in_keys_page = true,
	},
	.Split_Left = {
		cmd               = .Split_Left,
		label_key         = .Menu_Split_Left_Full,
		group             = .Panes,
		mac               = {first = {KEY_MOD_ALT | KEY_MOD_META, .Left}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_ALT, .Left}},
		show_in_keys_page = true,
	},
	.Split_Up = {
		cmd               = .Split_Up,
		label_key         = .Menu_Split_Up_Full,
		group             = .Panes,
		mac               = {first = {KEY_MOD_ALT | KEY_MOD_META, .Up}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_ALT, .Up}},
		show_in_keys_page = true,
	},
	.Zoom_Pane = {
		cmd               = .Zoom_Pane,
		label_key         = .Menu_Zoom_Pane,
		group             = .Panes,
		mac               = {first = {KEY_MOD_META, .Semicolon}, has_second = true, second = {KEY_MOD_NONE, .Z}},
		win               = {first = {KEY_MOD_CTRL, .Semicolon}, has_second = true, second = {KEY_MOD_NONE, .Z}},
		show_in_keys_page = true,
	},
	.Close_Pane = {
		cmd               = .Close_Pane,
		label_key         = .Menu_Close_Pane,
		group             = .Panes,
		mac               = {first = {KEY_MOD_META, .W}},
		win               = {first = {KEY_MOD_CTRL, .W}},
		show_in_keys_page = true,
	},
	.Next_Tab = {
		cmd               = .Next_Tab,
		label_key         = .Menu_Next_Tab,
		group             = .Panes,
		mac               = {first = {KEY_MOD_CTRL, .Tab}},
		win               = {first = {KEY_MOD_CTRL, .Tab}},
		show_in_keys_page = true,
	},
	.Toggle_Engine = {
		cmd               = .Toggle_Engine,
		label_key         = .Window_Engine_Toggle,
		group             = .Window,
		mac               = {first = {KEY_MOD_NONE, .F5}},
		win               = {first = {KEY_MOD_NONE, .F5}},
		show_in_keys_page = true,
		has_alt_cmd       = true,
		alt_cmd           = .Toggle_Engine_Alt,
	},
	.Toggle_Engine_Alt = {
		cmd               = .Toggle_Engine_Alt,
		label_key         = .Window_Engine_Toggle,
		group             = .Window,
		mac               = {first = {KEY_MOD_ALT | KEY_MOD_META, .G}},
		win               = {first = {KEY_MOD_CTRL | KEY_MOD_ALT, .G}},
		show_in_keys_page = false,
	},
	.Open_Settings = {
		cmd               = .Open_Settings,
		label_key         = .Settings_Title,
		group             = .Window,
		mac               = {first = {KEY_MOD_META, .Comma}},
		win               = {first = {KEY_MOD_CTRL, .Comma}},
		show_in_keys_page = true,
	},
	.Edit_Cut = {
		cmd               = .Edit_Cut,
		label_key         = .Common_Cut,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .X}},
		win               = {first = {KEY_MOD_CTRL, .X}},
		show_in_keys_page = false,
	},
	.Edit_Copy = {
		cmd               = .Edit_Copy,
		label_key         = .Common_Copy,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .C}},
		win               = {first = {KEY_MOD_CTRL, .C}},
		show_in_keys_page = false,
	},
	.Edit_Paste = {
		cmd               = .Edit_Paste,
		label_key         = .Common_Paste,
		group             = .Coding,
		mac               = {first = {KEY_MOD_META, .V}},
		win               = {first = {KEY_MOD_CTRL, .V}},
		show_in_keys_page = false,
	},
	.Palette_Back = {
		cmd               = .Palette_Back,
		label_key         = .Palette_Hint_Back,
		group             = .Window,
		mac               = {first = {KEY_MOD_NONE, .Backspace}},
		win               = {first = {KEY_MOD_NONE, .Backspace}},
		show_in_keys_page = false,
	},
}

shortcut_is_macos :: #force_inline proc(platform: proto.Platform_Kind) -> bool {
	return proto.platform_is_macos(platform)
}

shortcut_entry :: #force_inline proc(cmd: Shortcut_Command) -> Shortcut_Entry {
	tbl := SHORTCUT_TABLE
	return tbl[cmd]
}

shortcut_binding_for :: proc(platform: proto.Platform_Kind, cmd: Shortcut_Command) -> Platform_Binding {
	ent := shortcut_entry(cmd)
	return shortcut_is_macos(platform) ? ent.mac : ent.win
}

shortcut_matches_step :: proc(platform: proto.Platform_Kind, ev: Key_Input, step: Key_Binding_Step) -> bool {
	if (ev.modifiers & KEY_MOD_MASK) != step.mods {
		return false
	}
	if step.key == .Enter {
		return key_is(platform, ev.key_code, .Enter) || key_is(platform, ev.key_code, .Numpad_Enter)
	}
	return key_is(platform, ev.key_code, step.key)
}

shortcut_matches_first :: proc(platform: proto.Platform_Kind, ev: Key_Input, cmd: Shortcut_Command) -> bool {
	b := shortcut_binding_for(platform, cmd)
	return shortcut_matches_step(platform, ev, b.first)
}

shortcut_matches_second :: proc(platform: proto.Platform_Kind, ev: Key_Input, cmd: Shortcut_Command) -> bool {
	b := shortcut_binding_for(platform, cmd)
	if !b.has_second do return false
	return shortcut_matches_step(platform, ev, b.second)
}

shortcut_key_name :: proc(platform: proto.Platform_Kind, key: Key_Id) -> string {
	is_mac := shortcut_is_macos(platform)
	switch key {
	case .A:            return "A"
	case .B:            return "B"
	case .C:            return "C"
	case .E:            return "E"
	case .F:            return "F"
	case .G:            return "G"
	case .I:            return "I"
	case .J:            return "J"
	case .K:            return "K"
	case .M:            return "M"
	case .N:            return "N"
	case .Q:            return "Q"
	case .V:            return "V"
	case .W:            return "W"
	case .X:            return "X"
	case .Y:            return "Y"
	case .Z:            return "Z"
	case .Comma:        return ","
	case .Semicolon:    return ";"
	case .Backslash:    return "\\"
	case .Enter, .Numpad_Enter: return "Enter"
	case .Tab:          return "Tab"
	case .Escape:       return "Esc"
	case .Backspace:    return is_mac ? "⌫" : "Backspace"
	case .Delete:       return is_mac ? "⌦" : "Delete"
	case .Space:        return "Space"
	case .Left:         return "←"
	case .Right:        return "→"
	case .Up:           return "↑"
	case .Down:         return "↓"
	case .Page_Up:      return "PageUp"
	case .Page_Down:    return "PageDown"
	case .Home:         return "Home"
	case .End:          return "End"
	case .F5:           return "F5"
	}
	return ""
}

// Single shortcut step formatter:
// - macOS: `⌃⌥⇧⌘` concatenated with no separator + key name (e.g. `⇧⌘I`, `⌥Enter`, `⌃Tab`, `⌘;`, `⌫`)
// - Windows: `Ctrl+Alt+Shift+` + key name (e.g. `Ctrl+Shift+I`, `Alt+Enter`, `Ctrl+Tab`, `Ctrl+;`, `Backspace`)
shortcut_format_step :: proc(platform: proto.Platform_Kind, step: Key_Binding_Step, allocator := context.temp_allocator) -> string {
	is_mac := shortcut_is_macos(platform)
	kname := shortcut_key_name(platform, step.key)
	b: strings.Builder
	strings.builder_init(&b, 0, len(kname) + 20, allocator)
	if is_mac {
		if (step.mods & KEY_MOD_CTRL) != 0 do strings.write_string(&b, "⌃")
		if (step.mods & KEY_MOD_ALT) != 0 do strings.write_string(&b, "⌥")
		if (step.mods & KEY_MOD_SHIFT) != 0 do strings.write_string(&b, "⇧")
		if (step.mods & KEY_MOD_META) != 0 do strings.write_string(&b, "⌘")
	} else {
		if (step.mods & KEY_MOD_CTRL) != 0 do strings.write_string(&b, "Ctrl+")
		if (step.mods & KEY_MOD_ALT) != 0 do strings.write_string(&b, "Alt+")
		if (step.mods & KEY_MOD_SHIFT) != 0 do strings.write_string(&b, "Shift+")
		if (step.mods & KEY_MOD_META) != 0 do strings.write_string(&b, "Meta+")
	}
	strings.write_string(&b, kname)
	return strings.to_string(b)
}

// Formats a command's full shortcut string (two-step chords joined by space: `⌘; Z` / `Ctrl+; Z`).
shortcut_format :: proc(platform: proto.Platform_Kind, cmd: Shortcut_Command, allocator := context.temp_allocator) -> string {
	b := shortcut_binding_for(platform, cmd)
	first := shortcut_format_step(platform, b.first, context.temp_allocator)
	if !b.has_second {
		return strings.clone(first, allocator)
	}
	second := shortcut_format_step(platform, b.second, context.temp_allocator)
	return fmt.aprintf("%s %s", first, second, allocator = allocator)
}

// Formats a command into 1 or 2 keycap strings for the Keyboard shortcuts page (two-step chords and alternate bindings).
shortcut_format_keycaps :: proc(
	platform: proto.Platform_Kind,
	cmd: Shortcut_Command,
	allocator := context.temp_allocator,
) -> (cap1: string, cap2: string, has_two: bool) {
	ent := shortcut_entry(cmd)
	b := shortcut_is_macos(platform) ? ent.mac : ent.win
	if b.has_second {
		return shortcut_format_step(platform, b.first, allocator), shortcut_format_step(platform, b.second, allocator), true
	}
	if ent.has_alt_cmd {
		return shortcut_format(platform, cmd, allocator), shortcut_format(platform, ent.alt_cmd, allocator), true
	}
	return shortcut_format(platform, cmd, allocator), "", false
}

// Returns true when `s` matches any formatted shortcut or keycap produced by `SHORTCUT_TABLE` on either platform.
shortcut_is_known_label :: proc(s: string) -> bool {
	if len(s) == 0 do return false
	platforms := [2]proto.Platform_Kind{.MacOS, .Windows}
	for cmd in Shortcut_Command {
		for plat in platforms {
			if shortcut_format(plat, cmd, context.temp_allocator) == s do return true
			c1, c2, two := shortcut_format_keycaps(plat, cmd, context.temp_allocator)
			if c1 == s || (two && c2 == s) do return true
		}
	}
	return false
}
