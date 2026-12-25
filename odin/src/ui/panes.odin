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

PANE_SPLIT_MIN_WIDTH_DP :: f32(860.0)
PANE_LEFT_MIN_WIDTH_DP  :: f32(280.0)
PANE_RIGHT_MIN_WIDTH_DP :: f32(300.0)
TAB_STRIP_MIN_WIDTH_DP  :: f32(124.0)

Visible_Panes :: struct {
	show_two:      bool,
	primary_group: int,
	mask:          bit_set[Pane_Kind],
}

// Single source of truth for which pane groups and pane kinds are currently visible.
// Callers with a live `Shell` and `Stream_Store` MUST use `shell_panes_visible(sh, store)` so
// `can_fit_two` includes the current rail width, safe insets, and group lower bounds.
panes_visible :: proc(pt: ^Pane_Tree, win_w: f32, can_fit_two: bool = true) -> Visible_Panes {
	vp: Visible_Panes
	has_two_groups := pt.split_count > 1 && len(pt.groups[1].tabs) > 0
	vp.show_two = has_two_groups && !pt.zoomed && win_w >= PANE_SPLIT_MIN_WIDTH_DP && can_fit_two
	if vp.show_two {
		vp.primary_group = 0
		if len(pt.groups[0].tabs) > 0 do vp.mask += {pt.groups[0].active_tab}
		if len(pt.groups[1].tabs) > 0 do vp.mask += {pt.groups[1].active_tab}
	} else {
		g := clamp(pt.active_group, 0, 1)
		if g == 1 && !has_two_groups {
			g = 0
		}
		vp.primary_group = g
		if len(pt.groups[g].tabs) > 0 do vp.mask += {pt.groups[g].active_tab}
	}
	return vp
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
			clear(&pt.groups[1].tabs)
			pt.split_count = 1
			pt.active_group = 0
			pt.zoomed = false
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

panes_active_group_and_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> (group_idx: int, kind: Pane_Kind, ok: bool) {
	g := vp.show_two ? clamp(pt.active_group, 0, 1) : vp.primary_group
	if g < 0 || g >= 2 || len(pt.groups[g].tabs) == 0 do return 0, .Chat, false
	return g, pt.groups[g].active_tab, true
}

panes_can_close_active_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	g, kind, ok := panes_active_group_and_tab(pt, vp)
	if !ok do return false
	return !(kind == .Chat && g == 0)
}

panes_close_active_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	if !panes_can_close_active_tab(pt, vp) do return false
	g, kind, _ := panes_active_group_and_tab(pt, vp)
	panes_close_tab(pt, g, kind)
	return true
}

// Cycles to the next tab in the current group, or across all displayed tabs in merged single-strip mode (B7).
panes_next_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	if vp.show_two {
		g := clamp(pt.active_group, 0, 1)
		tabs := pt.groups[g].tabs
		if len(tabs) <= 1 do return false
		for tk, i in tabs {
			if tk == pt.groups[g].active_tab {
				pt.groups[g].active_tab = tabs[(i + 1) % len(tabs)]
				return true
			}
		}
		pt.groups[g].active_tab = tabs[0]
		return true
	}

	merge_other := pt.split_count > 1 && len(pt.groups[1].tabs) > 0
	if !merge_other {
		tabs := pt.groups[0].tabs
		if len(tabs) <= 1 do return false
		for tk, i in tabs {
			if tk == pt.groups[0].active_tab {
				pt.groups[0].active_tab = tabs[(i + 1) % len(tabs)]
				pt.active_group = 0
				return true
			}
		}
		pt.groups[0].active_tab = tabs[0]
		pt.active_group = 0
		return true
	}

	// Merged strip displays group 0 tabs followed by group 1 tabs.
	Flat_Tab :: struct { g: int, k: Pane_Kind }
	flat := make([dynamic]Flat_Tab, 0, len(pt.groups[0].tabs) + len(pt.groups[1].tabs), context.temp_allocator)
	for tk in pt.groups[0].tabs do append(&flat, Flat_Tab{0, tk})
	for tk in pt.groups[1].tabs do append(&flat, Flat_Tab{1, tk})
	if len(flat) <= 1 do return false
	cur_g := vp.primary_group
	cur_k := pt.groups[cur_g].active_tab
	cur_idx := 0
	for ft, i in flat {
		if ft.g == cur_g && ft.k == cur_k {
			cur_idx = i
			break
		}
	}
	next_ft := flat[(cur_idx + 1) % len(flat)]
	pt.active_group = next_ft.g
	pt.groups[next_ft.g].active_tab = next_ft.k
	return true
}

ADD_VIEW_CANDIDATES :: [5]Pane_Kind{
	.Files,
	.Terminals,
	.Changes,
	.Session_Settings,
	.Session_Info,
}

panes_open_mask :: proc(pt: ^Pane_Tree) -> bit_set[Pane_Kind] {
	mask: bit_set[Pane_Kind]
	max_g := pt.split_count > 1 ? 2 : 1
	for g in 0 ..< max_g {
		for t in pt.groups[g].tabs {
			mask += {t}
		}
	}
	return mask
}

panes_mask_has_addable_views :: proc(open_mask: bit_set[Pane_Kind]) -> bool {
	for pk in ADD_VIEW_CANDIDATES {
		if !(pk in open_mask) do return true
	}
	return false
}

panes_has_addable_views :: proc(pt: ^Pane_Tree) -> bool {
	return panes_mask_has_addable_views(panes_open_mask(pt))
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
