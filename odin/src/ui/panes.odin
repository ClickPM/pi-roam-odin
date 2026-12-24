package pi_odin_ui

// Real Multi-Pane Split Engine (`Pane_Kind`, `Pane_Group`, `Pane_Divider`, `Pane_Tree`)
// Inspired by mature Odin tiling architecture: `6dp` translucent L1 breathing gaps,
// `6dp` rounded L2 solid reading pods, draggable divider resize, active pane subtle accent border,
// non-active pane subtle dim, fused tab bars, and Zoom toggle.

Pane_Kind :: enum u8 {
	Chat = 0,
	Changes,
	Files,
	Terminals,
	Markdown,
	Canvas,
	Html_Widget,
	Session_Info,
	Session_Settings,
	Summary,
}

Pane_Group :: struct {
	tabs:       [dynamic]Pane_Kind,
	active_tab: Pane_Kind,
	rect:       Rect,
	add_rect:   Rect,
}

Pane_Divider :: struct {
	rect:     Rect,
	ratio:    f32,
	dragging: bool,
}

Pane_Tree :: struct {
	groups:       [2]Pane_Group,
	split_count:  int, // 1 or 2
	divider:      Pane_Divider,
	active_group: int, // 0 or 1
	zoomed:       bool,
}

panes_init :: proc(pt: ^Pane_Tree) {
	pt.split_count = 2
	pt.divider.ratio = 0.462
	pt.active_group = 0
	pt.zoomed = false

	// Group 0 (Left): Chat
	append(&pt.groups[0].tabs, Pane_Kind.Chat)
	pt.groups[0].active_tab = .Chat

	// Group 1 (Right): Changes, Files, Terminals
	append(&pt.groups[1].tabs, Pane_Kind.Changes, Pane_Kind.Files, Pane_Kind.Terminals)
	pt.groups[1].active_tab = .Changes
}

panes_destroy :: proc(pt: ^Pane_Tree) {
	delete(pt.groups[0].tabs)
	delete(pt.groups[1].tabs)
}

panes_open_tab :: proc(pt: ^Pane_Tree, kind: Pane_Kind, target_group: int = -1) {
	// If already open in any visible group, focus it
	max_g := pt.split_count > 1 ? 2 : 1
	for g in 0 ..< max_g {
		for t in pt.groups[g].tabs {
			if t == kind {
				pt.groups[g].active_tab = kind
				pt.active_group = g
				return
			}
		}
	}
	g := target_group
	if g < 0 || g >= max_g {
		g = max_g - 1
	}
	append(&pt.groups[g].tabs, kind)
	pt.groups[g].active_tab = kind
	pt.active_group = g
}

panes_close_tab :: proc(pt: ^Pane_Tree, group_idx: int, kind: Pane_Kind) {
	if group_idx < 0 || group_idx >= 2 do return
	if kind == .Chat && group_idx == 0 do return // Keep primary Chat tab
	grp := &pt.groups[group_idx]
	if len(grp.tabs) <= 1 {
		if group_idx == 1 && pt.split_count > 1 {
			pt.split_count = 1
			pt.active_group = 0
		}
		return
	}
	for t, i in grp.tabs {
		if t == kind {
			ordered_remove(&grp.tabs, i)
			if grp.active_tab == kind {
				grp.active_tab = grp.tabs[max(0, i - 1)]
			}
			return
		}
	}
}

panes_split_right :: proc(pt: ^Pane_Tree, kind: Pane_Kind = .Session_Info) {
	pt.split_count = 2
	pt.zoomed = false
	if len(pt.groups[1].tabs) == 0 {
		append(&pt.groups[1].tabs, kind)
	}
	panes_open_tab(pt, kind, 1)
}

panes_can_close_right :: proc(pt: ^Pane_Tree) -> bool {
	return pt.split_count > 1
}

panes_close_right_pane :: proc(pt: ^Pane_Tree) -> bool {
	if pt.split_count <= 1 do return false
	clear(&pt.groups[1].tabs)
	pt.split_count = 1
	pt.active_group = 0
	pt.zoomed = false
	return true
}

panes_toggle_zoom :: proc(pt: ^Pane_Tree) {
	pt.zoomed = !pt.zoomed
}

pane_kind_label :: proc(k: Pane_Kind, i18n: ^I18n_State) -> string {
	switch k {
	case .Chat:             return i18n_tr(i18n, .Tab_Chat)
	case .Changes:          return i18n_tr(i18n, .Changes_Title)
	case .Files:            return i18n_tr(i18n, .Files_Title)
	case .Terminals:        return i18n_tr(i18n, .Terminals_Title)
	case .Markdown:         return i18n_tr(i18n, .Tab_Markdown)
	case .Canvas:           return i18n_tr(i18n, .Tab_Canvas)
	case .Html_Widget:      return i18n_tr(i18n, .Tab_Widget)
	case .Session_Info:     return i18n_tr(i18n, .Session_Info_Title)
	case .Session_Settings: return i18n_tr(i18n, .Session_Settings_Title)
	case .Summary:          return i18n_tr(i18n, .Transcript_Compaction_Summary)
	}
	return i18n_tr(i18n, .Common_View)
}

pane_kind_icon :: proc(k: Pane_Kind) -> Icon_Kind {
	switch k {
	case .Chat:             return .Message_Square
	case .Changes:          return .Git_Compare
	case .Files:            return .Folder
	case .Terminals:        return .Terminal
	case .Markdown:         return .File_Text
	case .Canvas:           return .Pencil
	case .Html_Widget:      return .App_Window
	case .Session_Info:     return .Activity
	case .Session_Settings: return .Settings
	case .Summary:          return .Quote
	}
	return .File_Text
}
