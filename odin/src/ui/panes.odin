package pi_odin_ui

import "core:math"

// Multi-Way Pane Split Engine (`Pane_Kind`, `Pane_Group`, `Pane_Node`, `Pane_Tree`, `Pane_Layout`)
// Mirrors upstream `vendor/pi/apps/roam/plugins/layout/tree.ts` (multi-child row/column splits,
// same-direction merge, share inheritance on close, `MIN_SHARE = 0.1` resize clamping, and
// unit-square `neighbourOf`) using fixed-size arrays with zero heap allocations.
//
// Slot-preservation invariants (SD-C C5):
// - Splitting keeps the moved/split pane in its original group slot so its retained `UI_Box`
//   scroll state and virtual caches survive; the remaining tabs move to a free slot.
// - Moving across groups swaps the two leaves' slot indices so the moved pane stays in its
//   original slot, target tabs merge into it, and remaining source tabs take the target's old
//   slot (or free it when the source group empties).

PANE_MAX_GROUPS             :: 6
PANE_MAX_NODES              :: 24
PANE_MAX_TABS               :: 16
PANE_MAX_DIVIDERS           :: PANE_MAX_GROUPS
PANE_MIN_SHARE              :: f64(0.1)
PANE_EPSILON                :: f64(1e-9)

PANE_SPLIT_MIN_WIDTH_DP     :: f32(860.0)
PANE_GROUP_MIN_W_DP         :: f32(280.0)
PANE_LEFT_MIN_WIDTH_DP      :: PANE_GROUP_MIN_W_DP
PANE_RIGHT_MIN_WIDTH_DP     :: f32(300.0)
PANE_TAB_BAR_H_DP           :: f32(32.0)
PANE_GROUP_MIN_CONTENT_H_DP :: f32(120.0)
TAB_STRIP_MIN_WIDTH_DP      :: f32(124.0)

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

Pane_Split_Dir :: enum u8 {
	Row = 0,
	Column,
}

Pane_Edge :: enum u8 {
	Left = 0,
	Right,
	Top,
	Bottom,
}

Pane_Direction :: enum u8 {
	Left = 0,
	Right,
	Up,
	Down,
}

Pane_Node_Kind :: enum u8 {
	Empty = 0,
	Group,
	Split,
}

Pane_Group :: struct {
	used:       bool,
	tabs:       [PANE_MAX_TABS]Pane_Kind,
	tab_count:  int,
	active_tab: Pane_Kind,
	has_active: bool,
	rect:       Rect,
	add_rect:   Rect,
}

Pane_Node :: struct {
	kind:        Pane_Node_Kind,
	group_slot:  int,
	dir:         Pane_Split_Dir,
	child_count: int,
	children:    [PANE_MAX_GROUPS]int,
	sizes:       [PANE_MAX_GROUPS]f64,
}

Pane_Tree :: struct {
	nodes:        [PANE_MAX_NODES]Pane_Node,
	root:         int,
	groups:       [PANE_MAX_GROUPS]Pane_Group,
	active_group: int,
	zoomed:       bool,
}

Visible_Panes :: struct {
	show_two:       bool, // true when multiple groups are displayed (kept name for compatibility)
	multi_visible:  bool,
	visible_count:  int,
	primary_group:  int,
	visible_groups: [PANE_MAX_GROUPS]bool,
	mask:           bit_set[Pane_Kind],
}

Pane_Layout_Metrics :: struct {
	area:            Rect,
	win_w:           f32,
	top_tb_h:        f32,
	top_left_min_w:  f32,
	top_right_min_w: f32,
	top_both_min_w:  f32,
	gap_dp:          f32,
}

Pane_Layout_Group :: struct {
	visible:            bool,
	slot:               int,
	col_rect:           Rect,
	header_rect:        Rect,
	pod_rect:           Rect,
	header_h:           f32,
	touches_top:        bool,
	touches_left:       bool,
	touches_right:      bool,
	has_left_inset:     bool,
	has_right_controls: bool,
	merge_all_tabs:     bool,
}

Pane_Layout_Divider :: struct {
	split_node:  int,
	index:       int,
	dir:         Pane_Split_Dir,
	rect:        Rect,
	split_avail: f32,
	child0_min:  f32,
	child1_min:  f32,
	child0_size: f32,
	child1_size: f32,
}

Pane_Layout :: struct {
	area:          Rect,
	multi_visible: bool,
	can_fit_tree:  bool,
	req_min_w:     f32,
	req_min_h:     f32,
	visible:       Visible_Panes,
	groups:        [PANE_MAX_GROUPS]Pane_Layout_Group,
	order:         [PANE_MAX_GROUPS]int,
	order_count:   int,
	dividers:      [PANE_MAX_DIVIDERS]Pane_Layout_Divider,
	divider_count: int,
}

// ============================================================================
// Low-level Group & Node Helpers
// ============================================================================

pane_group_tabs :: #force_inline proc(grp: ^Pane_Group) -> []Pane_Kind {
	if grp == nil || grp.tab_count <= 0 do return nil
	return grp.tabs[:grp.tab_count]
}

pane_group_contains :: proc(grp: ^Pane_Group, kind: Pane_Kind) -> int {
	if grp == nil || !grp.used do return -1
	for i in 0 ..< grp.tab_count {
		if grp.tabs[i] == kind do return i
	}
	return -1
}

@(private)
pane_group_set_tabs :: proc(grp: ^Pane_Group, tabs: []Pane_Kind, active: Pane_Kind, has_active: bool) {
	grp.used = true
	n := min(len(tabs), PANE_MAX_TABS)
	grp.tab_count = n
	for i in 0 ..< n {
		grp.tabs[i] = tabs[i]
	}
	if n == 0 {
		grp.active_tab = .Chat
		grp.has_active = false
	} else if has_active && pane_group_contains(grp, active) >= 0 {
		grp.active_tab = active
		grp.has_active = true
	} else {
		grp.active_tab = grp.tabs[0]
		grp.has_active = true
	}
}

@(private)
pane_alloc_node :: proc(pt: ^Pane_Tree) -> int {
	for i in 0 ..< PANE_MAX_NODES {
		if pt.nodes[i].kind == .Empty {
			pt.nodes[i] = {}
			return i
		}
	}
	return -1
}

@(private)
pane_alloc_group_slot :: proc(pt: ^Pane_Tree) -> int {
	for i in 0 ..< PANE_MAX_GROUPS {
		if !pt.groups[i].used {
			pt.groups[i] = Pane_Group{used = true}
			return i
		}
	}
	return -1
}

@(private)
pane_find_leaf_node :: proc(pt: ^Pane_Tree, node_idx: int, group_slot: int) -> int {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return -1
	nd := &pt.nodes[node_idx]
	switch nd.kind {
	case .Empty:
		return -1
	case .Group:
		return nd.group_slot == group_slot ? node_idx : -1
	case .Split:
		for i in 0 ..< nd.child_count {
			found := pane_find_leaf_node(pt, nd.children[i], group_slot)
			if found >= 0 do return found
		}
	}
	return -1
}

@(private)
pane_replace_node_child :: proc(pt: ^Pane_Tree, node_idx: int, old_child: int, new_child: int) -> bool {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return false
	nd := &pt.nodes[node_idx]
	if nd.kind != .Split do return false
	for i in 0 ..< nd.child_count {
		if nd.children[i] == old_child {
			nd.children[i] = new_child
			return true
		}
		if pane_replace_node_child(pt, nd.children[i], old_child, new_child) {
			return true
		}
	}
	return false
}

@(private)
pane_replace_node_in_tree :: proc(pt: ^Pane_Tree, old_node: int, new_node: int) {
	if pt.root == old_node {
		pt.root = new_node
		return
	}
	_ = pane_replace_node_child(pt, pt.root, old_node, new_node)
}

@(private)
pane_collect_groups_rec :: proc(pt: ^Pane_Tree, node_idx: int, out: ^[PANE_MAX_GROUPS]int, count: ^int) {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES || count^ >= PANE_MAX_GROUPS do return
	nd := &pt.nodes[node_idx]
	switch nd.kind {
	case .Empty:
		return
	case .Group:
		if nd.group_slot >= 0 && nd.group_slot < PANE_MAX_GROUPS && pt.groups[nd.group_slot].used {
			out[count^] = nd.group_slot
			count^ += 1
		}
	case .Split:
		for i in 0 ..< nd.child_count {
			pane_collect_groups_rec(pt, nd.children[i], out, count)
		}
	}
}

// Returns all group slots in depth-first tree order (matches upstream `groupsOf`).
panes_order_groups :: proc(pt: ^Pane_Tree, out: ^[PANE_MAX_GROUPS]int) -> int {
	if pt == nil do return 0
	count := 0
	pane_collect_groups_rec(pt, pt.root, out, &count)
	return count
}

panes_group_count :: proc(pt: ^Pane_Tree) -> int {
	order: [PANE_MAX_GROUPS]int
	return panes_order_groups(pt, &order)
}

panes_find_pane :: proc(pt: ^Pane_Tree, kind: Pane_Kind) -> (group_slot: int, tab_idx: int, found: bool) {
	order: [PANE_MAX_GROUPS]int
	n := panes_order_groups(pt, &order)
	for i in 0 ..< n {
		slot := order[i]
		if ti := pane_group_contains(&pt.groups[slot], kind); ti >= 0 {
			return slot, ti, true
		}
	}
	return -1, -1, false
}

@(private)
panes_has_dir_split_rec :: proc(pt: ^Pane_Tree, node_idx: int, dir: Pane_Split_Dir) -> bool {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return false
	nd := &pt.nodes[node_idx]
	if nd.kind != .Split do return false
	if nd.dir == dir && nd.child_count > 1 do return true
	for i in 0 ..< nd.child_count {
		if panes_has_dir_split_rec(pt, nd.children[i], dir) do return true
	}
	return false
}

panes_has_horizontal_split :: proc(pt: ^Pane_Tree) -> bool {
	if pt == nil do return false
	return panes_has_dir_split_rec(pt, pt.root, .Row)
}

@(private)
panes_ensure_valid_active_group :: proc(pt: ^Pane_Tree) {
	if pt.active_group >= 0 && pt.active_group < PANE_MAX_GROUPS &&
	   pt.groups[pt.active_group].used && pt.groups[pt.active_group].tab_count > 0 {
		return
	}
	order: [PANE_MAX_GROUPS]int
	n := panes_order_groups(pt, &order)
	if n > 0 {
		pt.active_group = order[0]
	} else {
		pt.active_group = 0
	}
}

// ============================================================================
// Initialization & Layout Setup Helpers
// ============================================================================

panes_init :: proc(pt: ^Pane_Tree) {
	panes_set_two_columns(pt, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
}

panes_destroy :: proc(pt: ^Pane_Tree) {
	// Zero heap allocations; clear state cleanly.
	pt^ = {}
}

panes_set_single_group :: proc(pt: ^Pane_Tree, tabs: []Pane_Kind, active: Pane_Kind = .Chat) {
	pt^ = {}
	pt.root = 0
	pt.nodes[0] = Pane_Node{kind = .Group, group_slot = 0}
	pane_group_set_tabs(&pt.groups[0], tabs, active, len(tabs) > 0)
	pt.active_group = 0
	pt.zoomed = false
}

panes_set_two_columns :: proc(
	pt: ^Pane_Tree,
	left_tabs: []Pane_Kind,
	left_active: Pane_Kind,
	right_tabs: []Pane_Kind,
	right_active: Pane_Kind,
	left_ratio: f64 = 0.462,
	active_group: int = 0,
) {
	pt^ = {}
	if len(right_tabs) == 0 {
		panes_set_single_group(pt, left_tabs, left_active)
		return
	}
	if len(left_tabs) == 0 {
		panes_set_single_group(pt, right_tabs, right_active)
		return
	}
	r := clamp(left_ratio, 0.05, 0.95)
	pt.root = 0
	pt.nodes[0] = Pane_Node{
		kind        = .Split,
		dir         = .Row,
		child_count = 2,
		children    = {1, 2, 0, 0, 0, 0},
		sizes       = {r, 1.0 - r, 0, 0, 0, 0},
	}
	pt.nodes[1] = Pane_Node{kind = .Group, group_slot = 0}
	pt.nodes[2] = Pane_Node{kind = .Group, group_slot = 1}
	pane_group_set_tabs(&pt.groups[0], left_tabs, left_active, true)
	pane_group_set_tabs(&pt.groups[1], right_tabs, right_active, true)
	pt.active_group = (active_group == 1) ? 1 : 0
	pt.zoomed = false
}

panes_set_root_ratio :: proc(pt: ^Pane_Tree, ratio: f64) {
	if pt == nil || pt.root < 0 || pt.root >= PANE_MAX_NODES do return
	nd := &pt.nodes[pt.root]
	if nd.kind != .Split || nd.child_count != 2 do return
	r := clamp(ratio, 0.05, 0.95)
	nd.sizes[0] = r
	nd.sizes[1] = 1.0 - r
}

panes_root_ratio :: proc(pt: ^Pane_Tree) -> f64 {
	if pt == nil || pt.root < 0 || pt.root >= PANE_MAX_NODES do return 0.5
	nd := &pt.nodes[pt.root]
	if nd.kind != .Split || nd.child_count < 2 do return 1.0
	return nd.sizes[0]
}

// ============================================================================
// Tree Tidying (Exact Parity with upstream `tree.ts:tidy`)
// ============================================================================

@(private)
pane_normalize_sizes :: proc(sizes: []f64) {
	total: f64 = 0
	for s in sizes do total += s
	if total <= 0 {
		n := len(sizes)
		if n > 0 {
			for i in 0 ..< n do sizes[i] = 1.0 / f64(n)
		}
		return
	}
	for i in 0 ..< len(sizes) do sizes[i] /= total
}

@(private)
pane_tidy_rec :: proc(pt: ^Pane_Tree, node_idx: int) -> int {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return -1
	nd := &pt.nodes[node_idx]
	switch nd.kind {
	case .Empty:
		return -1
	case .Group:
		slot := nd.group_slot
		if slot < 0 || slot >= PANE_MAX_GROUPS || !pt.groups[slot].used || pt.groups[slot].tab_count == 0 {
			if slot >= 0 && slot < PANE_MAX_GROUPS {
				pt.groups[slot] = {}
			}
			nd^ = {}
			return -1
		}
		return node_idx
	case .Split:
		Kept :: struct {
			node:  int,
			share: f64,
		}
		kept: [PANE_MAX_GROUPS]Kept
		kept_n := 0
		orphaned: f64 = 0
		old_n := nd.child_count
		for i in 0 ..< old_n {
			share := nd.sizes[i]
			if share <= 0 && old_n > 0 {
				share = 1.0 / f64(old_n)
			}
			tidied := pane_tidy_rec(pt, nd.children[i])
			if tidied >= 0 {
				kept[kept_n] = Kept{node = tidied, share = share + orphaned}
				kept_n += 1
				orphaned = 0
			} else if kept_n > 0 {
				kept[kept_n - 1].share += share
			} else {
				orphaned += share
			}
		}

		new_children: [PANE_MAX_GROUPS]int
		new_sizes: [PANE_MAX_GROUPS]f64
		new_n := 0
		for i in 0 ..< kept_n {
			k := kept[i]
			each := &pt.nodes[k.node]
			if each.kind == .Split && each.dir == nd.dir {
				for at in 0 ..< each.child_count {
					if new_n < PANE_MAX_GROUPS {
						new_children[new_n] = each.children[at]
						new_sizes[new_n] = k.share * each.sizes[at]
						new_n += 1
					}
				}
				each^ = {}
			} else {
				if new_n < PANE_MAX_GROUPS {
					new_children[new_n] = k.node
					new_sizes[new_n] = k.share
					new_n += 1
				}
			}
		}

		if new_n == 0 {
			nd^ = {}
			return -1
		}
		if new_n == 1 {
			only := new_children[0]
			nd^ = {}
			return only
		}
		pane_normalize_sizes(new_sizes[:new_n])
		nd.child_count = new_n
		nd.children = new_children
		nd.sizes = new_sizes
		return node_idx
	}
	return -1
}

@(private)
pane_mark_reachable :: proc(pt: ^Pane_Tree, node_idx: int, used_nodes: ^[PANE_MAX_NODES]bool, used_slots: ^[PANE_MAX_GROUPS]bool) {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return
	used_nodes[node_idx] = true
	nd := &pt.nodes[node_idx]
	if nd.kind == .Group {
		if nd.group_slot >= 0 && nd.group_slot < PANE_MAX_GROUPS {
			used_slots[nd.group_slot] = true
		}
	} else if nd.kind == .Split {
		for i in 0 ..< nd.child_count {
			pane_mark_reachable(pt, nd.children[i], used_nodes, used_slots)
		}
	}
}

@(private)
pane_tidy :: proc(pt: ^Pane_Tree) {
	res := pane_tidy_rec(pt, pt.root)
	if res < 0 {
		// All panes closed: leave a single empty group in slot 0 (matches upstream `freshGroup([])`).
		pt.nodes = {}
		pt.groups = {}
		pt.root = 0
		pt.nodes[0] = Pane_Node{kind = .Group, group_slot = 0}
		pt.groups[0] = Pane_Group{used = true, tab_count = 0, active_tab = .Chat, has_active = false}
		pt.active_group = 0
		pt.zoomed = false
		return
	}
	pt.root = res

	// Garbage-collect unreachable nodes and slots so invariants always hold.
	used_nodes: [PANE_MAX_NODES]bool
	used_slots: [PANE_MAX_GROUPS]bool
	pane_mark_reachable(pt, pt.root, &used_nodes, &used_slots)
	for i in 0 ..< PANE_MAX_NODES {
		if !used_nodes[i] do pt.nodes[i] = {}
	}
	for s in 0 ..< PANE_MAX_GROUPS {
		if !used_slots[s] do pt.groups[s] = {}
	}
	if panes_group_count(pt) <= 1 {
		pt.zoomed = false
	}
	panes_ensure_valid_active_group(pt)
}

// ============================================================================
// Core Tree Operations (Parity with upstream `tree.ts`)
// ============================================================================

@(private)
pane_insert_tab_into_group :: proc(grp: ^Pane_Group, kind: Pane_Kind, index: int) {
	if grp == nil || grp.tab_count >= PANE_MAX_TABS do return
	idx := clamp(index, 0, grp.tab_count)
	for i := grp.tab_count; i > idx; i -= 1 {
		grp.tabs[i] = grp.tabs[i - 1]
	}
	grp.tabs[idx] = kind
	grp.tab_count += 1
	grp.active_tab = kind
	grp.has_active = true
}

@(private)
pane_remove_tab_from_group :: proc(grp: ^Pane_Group, kind: Pane_Kind) -> bool {
	at := pane_group_contains(grp, kind)
	if at < 0 do return false
	for i := at; i + 1 < grp.tab_count; i += 1 {
		grp.tabs[i] = grp.tabs[i + 1]
	}
	grp.tab_count -= 1
	if grp.tab_count == 0 {
		grp.active_tab = .Chat
		grp.has_active = false
	} else if grp.has_active && grp.active_tab == kind {
		// Upstream rule: activate tab after closed one, else before it.
		grp.active_tab = grp.tabs[min(at, grp.tab_count - 1)]
		grp.has_active = true
	}
	return true
}

// Splits `target_slot`'s leaf node into `[added_slot, target_slot]` or `[target_slot, added_slot]`.
@(private)
pane_split_leaf_with_slot :: proc(pt: ^Pane_Tree, target_slot: int, added_slot: int, edge: Pane_Edge) -> bool {
	target_node := pane_find_leaf_node(pt, pt.root, target_slot)
	if target_node < 0 do return false
	added_node := pane_alloc_node(pt)
	if added_node < 0 do return false
	pt.nodes[added_node] = Pane_Node{kind = .Group, group_slot = added_slot}
	split_node := pane_alloc_node(pt)
	if split_node < 0 {
		pt.nodes[added_node] = {}
		return false
	}
	dir: Pane_Split_Dir = (edge == .Left || edge == .Right) ? .Row : .Column
	before := edge == .Left || edge == .Top
	pt.nodes[split_node] = Pane_Node{
		kind        = .Split,
		dir         = dir,
		child_count = 2,
		children    = {before ? added_node : target_node, before ? target_node : added_node, 0, 0, 0, 0},
		sizes       = {0.5, 0.5, 0, 0, 0, 0},
	}
	pane_replace_node_in_tree(pt, target_node, split_node)
	pane_tidy(pt)
	return true
}

panes_activate_pane :: proc(pt: ^Pane_Tree, kind: Pane_Kind) -> bool {
	slot, _, found := panes_find_pane(pt, kind)
	if !found do return false
	pt.groups[slot].active_tab = kind
	pt.groups[slot].has_active = true
	pt.active_group = slot
	return true
}

// Matches upstream `openPane(tree, pane, anchor?)`:
// - If `kind` is already open, activate it.
// - Else add to the first group in tree order not containing `anchor` (or first group if `!has_anchor`).
// - Else split a new group to the right of `anchor`'s group (or first group).
panes_open_pane :: proc(pt: ^Pane_Tree, kind: Pane_Kind, anchor: Pane_Kind = .Chat, has_anchor: bool = true) -> bool {
	if slot, _, found := panes_find_pane(pt, kind); found {
		pt.groups[slot].active_tab = kind
		pt.groups[slot].has_active = true
		pt.active_group = slot
		return true
	}

	order: [PANE_MAX_GROUPS]int
	n := panes_order_groups(pt, &order)
	for i in 0 ..< n {
		slot := order[i]
		if !has_anchor || pane_group_contains(&pt.groups[slot], anchor) < 0 {
			pane_insert_tab_into_group(&pt.groups[slot], kind, pt.groups[slot].tab_count)
			pt.active_group = slot
			return true
		}
	}

	target_slot := -1
	if has_anchor {
		if aslot, _, afound := panes_find_pane(pt, anchor); afound {
			target_slot = aslot
		}
	}
	if target_slot < 0 && n > 0 {
		target_slot = order[0]
	}
	if target_slot < 0 {
		panes_set_single_group(pt, {kind}, kind)
		return true
	}
	// If the only group is completely empty (possible after closing all panes in fixture tests),
	// fill it directly just like upstream `openPane` -> `insertTab`.
	if pt.groups[target_slot].tab_count == 0 {
		pane_insert_tab_into_group(&pt.groups[target_slot], kind, 0)
		pt.active_group = target_slot
		return true
	}
	new_slot := pane_alloc_group_slot(pt)
	if new_slot < 0 {
		// Group limit reached: add into target group instead of dropping the view.
		pane_insert_tab_into_group(&pt.groups[target_slot], kind, pt.groups[target_slot].tab_count)
		pt.active_group = target_slot
		return true
	}
	pane_group_set_tabs(&pt.groups[new_slot], {kind}, kind, true)
	if !pane_split_leaf_with_slot(pt, target_slot, new_slot, .Right) {
		pt.groups[new_slot] = {}
		return false
	}
	pt.active_group = new_slot
	pt.zoomed = false
	return true
}

// UI-facing open helper:
// - If already open anywhere, focuses it.
// - If `target_group >= 0` and valid (e.g. from a group's `+` button), appends into that group.
// - Otherwise uses upstream `openPane(tree, kind, .Chat)`.
panes_open_tab :: proc(pt: ^Pane_Tree, kind: Pane_Kind, target_group: int = -1) {
	if slot, _, found := panes_find_pane(pt, kind); found {
		pt.groups[slot].active_tab = kind
		pt.groups[slot].has_active = true
		pt.active_group = slot
		return
	}
	if target_group >= 0 && target_group < PANE_MAX_GROUPS && pt.groups[target_group].used {
		pane_insert_tab_into_group(&pt.groups[target_group], kind, pt.groups[target_group].tab_count)
		pt.active_group = target_group
		return
	}
	_ = panes_open_pane(pt, kind, .Chat, has_anchor = true)
}

// Matches upstream `splitPane(tree, pane, group, edge)` while preserving `pane`'s original slot.
panes_split_pane :: proc(pt: ^Pane_Tree, pane: Pane_Kind, target_slot: int, edge: Pane_Edge) -> bool {
	src_slot, _, found := panes_find_pane(pt, pane)
	if !found do return false
	if target_slot < 0 || target_slot >= PANE_MAX_GROUPS || !pt.groups[target_slot].used do return false
	if pane_find_leaf_node(pt, pt.root, target_slot) < 0 do return false

	src := &pt.groups[src_slot]
	if src_slot == target_slot && src.tab_count <= 1 {
		return false
	}

	if src_slot == target_slot {
		new_slot := pane_alloc_group_slot(pt)
		if new_slot < 0 do return false
		// Compute remaining tabs for the old group and place them in `new_slot`,
		// keeping `pane` alone in `src_slot` so its scroll state/cache stays intact.
		rem := src^
		_ = pane_remove_tab_from_group(&rem, pane)
		pt.groups[new_slot] = rem
		pt.groups[new_slot].used = true
		pane_group_set_tabs(&pt.groups[src_slot], {pane}, pane, true)

		src_node := pane_find_leaf_node(pt, pt.root, src_slot)
		if src_node < 0 {
			pt.groups[new_slot] = {}
			return false
		}
		pt.nodes[src_node].group_slot = new_slot
		if !pane_split_leaf_with_slot(pt, new_slot, src_slot, edge) {
			return false
		}
		pt.active_group = src_slot
		pt.zoomed = false
		return true
	}

	// `src_slot != target_slot`
	if src.tab_count <= 1 {
		// Removing `pane` empties `src_slot`: tidy first so its old share transfers to its neighbour
		// (matching upstream `tidy(removeTab(tree, pane))`), then reuse `src_slot` for `[pane]`.
		src.tab_count = 0
		src.has_active = false
		pane_tidy(pt)
		pane_group_set_tabs(&pt.groups[src_slot], {pane}, pane, true)
		if !pane_split_leaf_with_slot(pt, target_slot, src_slot, edge) {
			return false
		}
		pt.active_group = src_slot
		pt.zoomed = false
		return true
	}

	new_slot := pane_alloc_group_slot(pt)
	if new_slot < 0 do return false
	rem := src^
	_ = pane_remove_tab_from_group(&rem, pane)
	pt.groups[new_slot] = rem
	pt.groups[new_slot].used = true
	pane_group_set_tabs(&pt.groups[src_slot], {pane}, pane, true)

	src_node := pane_find_leaf_node(pt, pt.root, src_slot)
	if src_node >= 0 {
		pt.nodes[src_node].group_slot = new_slot
	}
	if !pane_split_leaf_with_slot(pt, target_slot, src_slot, edge) {
		return false
	}
	pt.active_group = src_slot
	pt.zoomed = false
	return true
}

// Matches upstream `movePane(tree, pane, group, before)` while preserving `pane`'s original slot.
panes_move_pane :: proc(
	pt: ^Pane_Tree,
	pane: Pane_Kind,
	target_slot: int,
	before: Pane_Kind = .Chat,
	has_before: bool = false,
) -> bool {
	src_slot, src_at, found := panes_find_pane(pt, pane)
	if !found do return false
	if target_slot < 0 || target_slot >= PANE_MAX_GROUPS || !pt.groups[target_slot].used do return false
	target_node := pane_find_leaf_node(pt, pt.root, target_slot)
	if target_node < 0 do return false

	tgt := &pt.groups[target_slot]
	anchor := has_before ? pane_group_contains(tgt, before) : -1
	index := anchor < 0 ? tgt.tab_count : anchor

	if src_slot == target_slot {
		// Reorder within the same group.
		reordered: [PANE_MAX_TABS]Pane_Kind
		rn := 0
		for i in 0 ..< tgt.tab_count {
			if tgt.tabs[i] != pane {
				reordered[rn] = tgt.tabs[i]
				rn += 1
			}
		}
		ins := index > src_at ? index - 1 : index
		ins = clamp(ins, 0, rn)
		for i := rn; i > ins; i -= 1 {
			reordered[i] = reordered[i - 1]
		}
		reordered[ins] = pane
		rn += 1
		pane_group_set_tabs(tgt, reordered[:rn], pane, true)
		pt.active_group = src_slot
		return true
	}

	// Cross-group move: prepare target's merged tabs and source's remaining tabs.
	merged := tgt^
	pane_insert_tab_into_group(&merged, pane, index)

	src := &pt.groups[src_slot]
	src_had_other := src.tab_count > 1

	if !src_had_other {
		// Source group empties: collapse source leaf via `tidy` first (exact share transfer),
		// then assign `src_slot` to the target leaf and free `target_slot`.
		src.tab_count = 0
		src.has_active = false
		pane_tidy(pt)
		new_target_node := pane_find_leaf_node(pt, pt.root, target_slot)
		if new_target_node < 0 {
			panes_set_single_group(pt, merged.tabs[:merged.tab_count], pane)
			return true
		}
		pt.groups[src_slot] = merged
		pt.groups[src_slot].used = true
		pt.nodes[new_target_node].group_slot = src_slot
		pt.groups[target_slot] = {}
		pt.active_group = src_slot
		return true
	}

	// Both groups survive: swap leaf slot numbers so `pane` stays in `src_slot`
	// and the remaining source tabs move to `target_slot`.
	src_node := pane_find_leaf_node(pt, pt.root, src_slot)
	rem := src^
	_ = pane_remove_tab_from_group(&rem, pane)
	pt.groups[src_slot] = merged
	pt.groups[src_slot].used = true
	pt.groups[target_slot] = rem
	pt.groups[target_slot].used = true
	pt.nodes[target_node].group_slot = src_slot
	if src_node >= 0 {
		pt.nodes[src_node].group_slot = target_slot
	}
	pt.active_group = src_slot
	return true
}

// Matches upstream `closePanes(tree, closed, focused)` (unrestricted, for upstream parity & UI close).
panes_close_panes :: proc(
	pt: ^Pane_Tree,
	closed: []Pane_Kind,
	focused: Pane_Kind = .Chat,
	has_focused: bool = false,
) -> (next_focus: Pane_Kind, has_next_focus: bool) {
	gone: bit_set[Pane_Kind]
	for k in closed do gone += {k}

	// Capture pre-close flat order and focused group slot (upstream `closePanes`).
	pre_order: [PANE_MAX_GROUPS]int
	pre_gcount := panes_order_groups(pt, &pre_order)
	flat: [PANE_MAX_TABS * PANE_MAX_GROUPS]Pane_Kind
	flat_n := 0
	focused_slot := -1
	for i in 0 ..< pre_gcount {
		slot := pre_order[i]
		grp := &pt.groups[slot]
		for ti in 0 ..< grp.tab_count {
			tk := grp.tabs[ti]
			if has_focused && tk == focused {
				focused_slot = slot
			}
			if flat_n < len(flat) {
				flat[flat_n] = tk
				flat_n += 1
			}
		}
	}

	// Prune each group in one pass, picking nearest right surviving tab, else nearest left.
	for i in 0 ..< pre_gcount {
		slot := pre_order[i]
		grp := &pt.groups[slot]
		any_gone := false
		for ti in 0 ..< grp.tab_count {
			if grp.tabs[ti] in gone {
				any_gone = true
				break
			}
		}
		if !any_gone do continue

		next_active := grp.active_tab
		next_has_active := grp.has_active
		if grp.has_active && (grp.active_tab in gone) {
			at := pane_group_contains(grp, grp.active_tab)
			picked := false
			for j := at + 1; j < grp.tab_count; j += 1 {
				if !(grp.tabs[j] in gone) {
					next_active = grp.tabs[j]
					next_has_active = true
					picked = true
					break
				}
			}
			if !picked {
				for j := at - 1; j >= 0; j -= 1 {
					if !(grp.tabs[j] in gone) {
						next_active = grp.tabs[j]
						next_has_active = true
						picked = true
						break
					}
				}
			}
			if !picked {
				next_has_active = false
			}
		}

		kept: [PANE_MAX_TABS]Pane_Kind
		kn := 0
		for ti in 0 ..< grp.tab_count {
			if !(grp.tabs[ti] in gone) {
				kept[kn] = grp.tabs[ti]
				kn += 1
			}
		}
		pane_group_set_tabs(grp, kept[:kn], next_active, next_has_active)
	}

	pane_tidy(pt)

	if !has_focused || !(focused in gone) {
		if has_focused {
			if s, _, ok := panes_find_pane(pt, focused); ok {
				pt.active_group = s
			}
		}
		return focused, has_focused
	}

	if focused_slot >= 0 && focused_slot < PANE_MAX_GROUPS &&
	   pt.groups[focused_slot].used && pt.groups[focused_slot].has_active {
		pt.active_group = focused_slot
		return pt.groups[focused_slot].active_tab, true
	}

	at_flat := -1
	for i in 0 ..< flat_n {
		if flat[i] == focused {
			at_flat = i
			break
		}
	}
	if at_flat >= 0 {
		for i := at_flat + 1; i < flat_n; i += 1 {
			if !(flat[i] in gone) {
				if s, _, ok := panes_find_pane(pt, flat[i]); ok {
					pt.active_group = s
				}
				return flat[i], true
			}
		}
		for i := at_flat - 1; i >= 0; i -= 1 {
			if !(flat[i] in gone) {
				if s, _, ok := panes_find_pane(pt, flat[i]); ok {
					pt.active_group = s
				}
				return flat[i], true
			}
		}
	}
	return .Chat, false
}

// UI-facing close: `.Chat` can NEVER be closed in ANY group (SD-C C5).
panes_close_tab :: proc(pt: ^Pane_Tree, group_slot: int, kind: Pane_Kind) {
	if kind == .Chat do return
	if group_slot < 0 || group_slot >= PANE_MAX_GROUPS || !pt.groups[group_slot].used do return
	if pane_group_contains(&pt.groups[group_slot], kind) < 0 do return
	cur_active_slot := pt.active_group
	has_focus := cur_active_slot >= 0 && cur_active_slot < PANE_MAX_GROUPS &&
	             pt.groups[cur_active_slot].used && pt.groups[cur_active_slot].has_active
	focused := has_focus ? pt.groups[cur_active_slot].active_tab : kind
	_, _ = panes_close_panes(pt, {kind}, focused, has_focus)
}

// ============================================================================
// Resizing (Exact Parity with upstream `tree.ts:splitRange / pairShare / resizeBetween`)
// ============================================================================

pane_split_range :: proc(before, after: f64) -> (least, min_v, max_v: f64, fixed: bool) {
	least = min(PANE_MIN_SHARE, before, after)
	max_v = before + after - least
	return least, least, max_v, max_v <= least
}

@(private)
pane_shifted :: proc(grow, shrink, by, least: f64) -> (g_out, s_out: f64, ok: bool) {
	room := shrink - least
	if by == 0 || room <= 0 do return 0, 0, false
	if by >= room {
		return grow + room, least, true
	}
	return grow + by, shrink - by, true
}

@(private)
pane_moved_pair :: proc(before, after, delta: f64) -> (b_out, a_out: f64, ok: bool) {
	least, _, _, _ := pane_split_range(before, after)
	if delta >= 0 {
		return pane_shifted(before, after, delta, least)
	}
	mb, ma, mok := pane_shifted(after, before, -delta, least)
	if !mok do return 0, 0, false
	return ma, mb, true
}

pane_pair_share :: proc(before, after, delta: f64) -> f64 {
	b, a, ok := pane_moved_pair(before, after, delta)
	if !ok do return before / (before + after)
	return b / (b + a)
}

@(private)
pane_node_holds_group :: proc(pt: ^Pane_Tree, node_idx: int, group_slot: int) -> bool {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return false
	nd := &pt.nodes[node_idx]
	switch nd.kind {
	case .Empty:
		return false
	case .Group:
		return nd.group_slot == group_slot
	case .Split:
		for i in 0 ..< nd.child_count {
			if pane_node_holds_group(pt, nd.children[i], group_slot) do return true
		}
	}
	return false
}

@(private)
pane_resize_between_rec :: proc(pt: ^Pane_Tree, node_idx: int, dir: Pane_Split_Dir, first_slot, second_slot: int, share: f64) -> bool {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return false
	nd := &pt.nodes[node_idx]
	if nd.kind != .Split do return false
	first := -1
	second := -1
	for i in 0 ..< nd.child_count {
		if first < 0 && pane_node_holds_group(pt, nd.children[i], first_slot) do first = i
		if second < 0 && pane_node_holds_group(pt, nd.children[i], second_slot) do second = i
	}
	if first < 0 || second < 0 do return false
	if first == second {
		return pane_resize_between_rec(pt, nd.children[first], dir, first_slot, second_slot, share)
	}
	if nd.dir != dir || first > second do return false
	before := nd.sizes[first]
	after := nd.sizes[second]
	mb, ma, ok := pane_moved_pair(before, after, (before + after) * share - before)
	if !ok do return false
	nd.sizes[first] = mb
	nd.sizes[second] = ma
	return true
}

panes_resize_between :: proc(pt: ^Pane_Tree, dir: Pane_Split_Dir, first_slot, second_slot: int, share: f64) -> bool {
	if pt == nil do return false
	return pane_resize_between_rec(pt, pt.root, dir, first_slot, second_slot, share)
}

// Interactive divider drag: updates ONLY `sizes[index]` and `sizes[index + 1]` on `split_node`,
// clamped to the live pixel minimum sizes of the two adjacent subtrees and `PANE_MIN_SHARE`.
panes_drag_divider :: proc(pt: ^Pane_Tree, div: Pane_Layout_Divider, delta_px: f32) -> bool {
	if pt == nil || div.split_node < 0 || div.split_node >= PANE_MAX_NODES do return false
	nd := &pt.nodes[div.split_node]
	if nd.kind != .Split || div.index < 0 || div.index + 1 >= nd.child_count do return false
	pair_px := div.child0_size + div.child1_size
	if pair_px <= 1.0 do return false

	max_c0_px := max(div.child0_min, pair_px - div.child1_min)
	new_c0_px := clamp(div.child0_size + delta_px, div.child0_min, max_c0_px)
	target_share := f64(new_c0_px / pair_px)

	before := nd.sizes[div.index]
	after := nd.sizes[div.index + 1]
	mb, ma, ok := pane_moved_pair(before, after, (before + after) * target_share - before)
	if !ok do return false
	if abs(mb - before) < 1e-6 && abs(ma - after) < 1e-6 do return false
	nd.sizes[div.index] = mb
	nd.sizes[div.index + 1] = ma
	return true
}

// ============================================================================
// Neighbour Geometry (Exact Parity with upstream `tree.ts:neighbourOf`)
// ============================================================================

@(private)
Unit_Box :: struct {
	x, y, w, h: f64,
}

@(private)
Unit_Group_Box :: struct {
	slot: int,
	box:  Unit_Box,
}

@(private)
pane_unit_boxes_rec :: proc(pt: ^Pane_Tree, node_idx: int, box: Unit_Box, out: ^[PANE_MAX_GROUPS]Unit_Group_Box, count: ^int) {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES || count^ >= PANE_MAX_GROUPS do return
	nd := &pt.nodes[node_idx]
	switch nd.kind {
	case .Empty:
		return
	case .Group:
		if nd.group_slot >= 0 && nd.group_slot < PANE_MAX_GROUPS && pt.groups[nd.group_slot].used {
			out[count^] = Unit_Group_Box{slot = nd.group_slot, box = box}
			count^ += 1
		}
	case .Split:
		row := nd.dir == .Row
		at := row ? box.x : box.y
		for i in 0 ..< nd.child_count {
			sz := (row ? box.w : box.h) * nd.sizes[i]
			part := row ? Unit_Box{at, box.y, sz, box.h} : Unit_Box{box.x, at, box.w, sz}
			at += sz
			pane_unit_boxes_rec(pt, nd.children[i], part, out, count)
		}
	}
}

@(private)
pane_facing_shared :: proc(from, to: Unit_Box, dir: Pane_Direction) -> f64 {
	meets: f64
	switch dir {
	case .Left:  meets = abs((to.x + to.w) - from.x)
	case .Right: meets = abs((from.x + from.w) - to.x)
	case .Up:    meets = abs((to.y + to.h) - from.y)
	case .Down:  meets = abs((from.y + from.h) - to.y)
	}
	if meets > PANE_EPSILON do return 0
	if dir == .Left || dir == .Right {
		return min(from.y + from.h, to.y + to.h) - max(from.y, to.y)
	}
	return min(from.x + from.w, to.x + to.w) - max(from.x, to.x)
}

// Finds the group slot beside `from_slot` in `dir` by unit-square shared edge length (first in tree order on ties).
panes_neighbour_of_group :: proc(pt: ^Pane_Tree, from_slot: int, dir: Pane_Direction) -> (slot: int, found: bool) {
	if pt == nil || from_slot < 0 || from_slot >= PANE_MAX_GROUPS do return -1, false
	boxes: [PANE_MAX_GROUPS]Unit_Group_Box
	n := 0
	pane_unit_boxes_rec(pt, pt.root, Unit_Box{0, 0, 1, 1}, &boxes, &n)
	from_idx := -1
	for i in 0 ..< n {
		if boxes[i].slot == from_slot {
			from_idx = i
			break
		}
	}
	if from_idx < 0 do return -1, false

	best_slot := -1
	best_shared: f64 = 0
	for i in 0 ..< n {
		if i == from_idx do continue
		shared := pane_facing_shared(boxes[from_idx].box, boxes[i].box, dir)
		if shared > PANE_EPSILON && (best_slot < 0 || shared > best_shared + PANE_EPSILON) {
			best_slot = boxes[i].slot
			best_shared = shared
		}
	}
	return best_slot, best_slot >= 0
}

panes_neighbour_of :: proc(pt: ^Pane_Tree, pane: Pane_Kind, dir: Pane_Direction) -> (slot: int, found: bool) {
	from_slot, _, ok := panes_find_pane(pt, pane)
	if !ok do return -1, false
	return panes_neighbour_of_group(pt, from_slot, dir)
}

// ============================================================================
// Single-Source Layout Solver (SD-C C6)
// ============================================================================

@(private)
pane_node_min_size :: proc(
	pt: ^Pane_Tree,
	node_idx: int,
	touches_top, touches_left, touches_right: bool,
	m: Pane_Layout_Metrics,
) -> (min_w, min_h: f32) {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return 0, 0
	nd := &pt.nodes[node_idx]
	gap := m.gap_dp > 0 ? m.gap_dp : f32(6.0)
	switch nd.kind {
	case .Empty:
		return 0, 0
	case .Group:
		mw := PANE_GROUP_MIN_W_DP
		if touches_top {
			if touches_left && touches_right {
				mw = max(mw, m.top_both_min_w)
			} else if touches_left {
				mw = max(mw, m.top_left_min_w)
			} else if touches_right {
				mw = max(mw, m.top_right_min_w)
			}
		}
		hh := touches_top ? m.top_tb_h : PANE_TAB_BAR_H_DP
		mh := hh + PANE_GROUP_MIN_CONTENT_H_DP
		return mw, mh
	case .Split:
		if nd.child_count <= 0 do return 0, 0
		if nd.dir == .Row {
			sum_w: f32 = f32(max(0, nd.child_count - 1)) * gap
			max_h: f32 = 0
			for i in 0 ..< nd.child_count {
				cw, ch := pane_node_min_size(
					pt, nd.children[i],
					touches_top,
					touches_left && (i == 0),
					touches_right && (i == nd.child_count - 1),
					m,
				)
				sum_w += cw
				if ch > max_h do max_h = ch
			}
			return sum_w, max_h
		} else {
			max_w: f32 = 0
			sum_h: f32 = f32(max(0, nd.child_count - 1)) * gap
			for i in 0 ..< nd.child_count {
				cw, ch := pane_node_min_size(
					pt, nd.children[i],
					touches_top && (i == 0),
					touches_left,
					touches_right,
					m,
				)
				if cw > max_w do max_w = cw
				sum_h += ch
			}
			return max_w, sum_h
		}
	}
	return 0, 0
}

// Distributes `avail` across `n` children proportional to `weights`, enforcing `mins[i]` without
// mutating `weights`. Assumes `sum(mins) <= avail` (clamps gracefully otherwise).
@(private)
pane_distribute_spans :: proc(avail: f32, n: int, weights: []f64, mins: []f32, out: []f32) {
	if n <= 0 do return
	if n == 1 {
		out[0] = avail
		return
	}
	fixed: [PANE_MAX_GROUPS]bool
	for i in 0 ..< n do out[i] = 0

	for _ in 0 ..< n {
		used: f32 = 0
		rem_w: f64 = 0
		unfixed := 0
		for i in 0 ..< n {
			if fixed[i] {
				used += out[i]
			} else {
				rem_w += max(weights[i], 0.0)
				unfixed += 1
			}
		}
		rem_avail := max(f32(0.0), avail - used)
		if unfixed == 0 do break

		clamped_any := false
		for i in 0 ..< n {
			if fixed[i] do continue
			frac := rem_w > 0 ? (max(weights[i], 0.0) / rem_w) : (1.0 / f64(unfixed))
			cand := rem_avail * f32(frac)
			if cand < mins[i] {
				out[i] = mins[i]
				fixed[i] = true
				clamped_any = true
			}
		}
		if !clamped_any {
			for i in 0 ..< n {
				if fixed[i] do continue
				frac := rem_w > 0 ? (max(weights[i], 0.0) / rem_w) : (1.0 / f64(unfixed))
				out[i] = rem_avail * f32(frac)
			}
			break
		}
	}

	// Eliminate tiny floating-point drift on the last child so sum(out) == avail.
	sum: f32 = 0
	for i in 0 ..< n - 1 do sum += out[i]
	out[n - 1] = max(f32(0.0), avail - sum)
}

@(private)
pane_layout_rec :: proc(
	pt: ^Pane_Tree,
	node_idx: int,
	r: Rect,
	touches_top, touches_left, touches_right: bool,
	m: Pane_Layout_Metrics,
	out: ^Pane_Layout,
) {
	if node_idx < 0 || node_idx >= PANE_MAX_NODES do return
	nd := &pt.nodes[node_idx]
	gap := m.gap_dp > 0 ? m.gap_dp : f32(6.0)
	switch nd.kind {
	case .Empty:
		return
	case .Group:
		slot := nd.group_slot
		if slot < 0 || slot >= PANE_MAX_GROUPS || !pt.groups[slot].used do return
		hh := touches_top ? m.top_tb_h : PANE_TAB_BAR_H_DP
		pod_y0 := min(r.y1, r.y0 + hh)
		out.groups[slot] = Pane_Layout_Group{
			visible            = true,
			slot               = slot,
			col_rect           = r,
			header_rect        = Rect{r.x0, r.y0, r.x1, pod_y0},
			pod_rect           = Rect{r.x0, pod_y0, r.x1, r.y1},
			header_h           = hh,
			touches_top        = touches_top,
			touches_left       = touches_left,
			touches_right      = touches_right,
			has_left_inset     = touches_top && touches_left,
			has_right_controls = touches_top && touches_right,
			merge_all_tabs     = false,
		}
		if out.order_count < PANE_MAX_GROUPS {
			out.order[out.order_count] = slot
			out.order_count += 1
		}
		out.visible.visible_groups[slot] = true
		out.visible.visible_count += 1
		if pt.groups[slot].tab_count > 0 {
			out.visible.mask += {pt.groups[slot].active_tab}
		}
	case .Split:
		n := nd.child_count
		if n <= 0 do return
		row := nd.dir == .Row
		mins: [PANE_MAX_GROUPS]f32
		spans: [PANE_MAX_GROUPS]f32
		for i in 0 ..< n {
			c_top := row ? touches_top : (touches_top && (i == 0))
			c_left := row ? (touches_left && (i == 0)) : touches_left
			c_right := row ? (touches_right && (i == n - 1)) : touches_right
			cw, ch := pane_node_min_size(pt, nd.children[i], c_top, c_left, c_right, m)
			mins[i] = row ? cw : ch
		}
		total_span := row ? rect_w(r) : rect_h(r)
		avail := max(f32(0.0), total_span - f32(max(0, n - 1)) * gap)
		pane_distribute_spans(avail, n, nd.sizes[:n], mins[:n], spans[:n])

		cursor := row ? r.x0 : r.y0
		for i in 0 ..< n {
			c_top := row ? touches_top : (touches_top && (i == 0))
			c_left := row ? (touches_left && (i == 0)) : touches_left
			c_right := row ? (touches_right && (i == n - 1)) : touches_right
			cr := row ? Rect{cursor, r.y0, cursor + spans[i], r.y1} : Rect{r.x0, cursor, r.x1, cursor + spans[i]}
			pane_layout_rec(pt, nd.children[i], cr, c_top, c_left, c_right, m, out)
			cursor += spans[i]
			if i + 1 < n {
				dr := row ? Rect{cursor, r.y0, cursor + gap, r.y1} : Rect{r.x0, cursor, r.x1, cursor + gap}
				if out.divider_count < PANE_MAX_DIVIDERS {
					out.dividers[out.divider_count] = Pane_Layout_Divider{
						split_node  = node_idx,
						index       = i,
						dir         = nd.dir,
						rect        = dr,
						split_avail = avail,
						child0_min  = mins[i],
						child1_min  = mins[i + 1],
						child0_size = spans[i],
						child1_size = spans[i + 1],
					}
					out.divider_count += 1
				}
				cursor += gap
			}
		}
	}
}

// Single source of truth for all group rectangles, divider rectangles, fit checks, and visibility (SD-C C6).
panes_compute_layout :: proc(pt: ^Pane_Tree, m: Pane_Layout_Metrics) -> Pane_Layout {
	out: Pane_Layout
	out.area = m.area
	if pt == nil do return out

	panes_ensure_valid_active_group(pt)
	gcount := panes_group_count(pt)
	has_multi := gcount > 1
	has_h_split := panes_has_horizontal_split(pt)

	req_w, req_h := pane_node_min_size(pt, pt.root, true, true, true, m)
	out.req_min_w = req_w
	out.req_min_h = req_h

	avail_w := rect_w(m.area)
	avail_h := rect_h(m.area)
	out.can_fit_tree = (!has_h_split || m.win_w >= PANE_SPLIT_MIN_WIDTH_DP) &&
	                   (avail_w + 0.01 >= req_w) &&
	                   (avail_h + 0.01 >= req_h)
	out.multi_visible = has_multi && !pt.zoomed && out.can_fit_tree
	out.visible.multi_visible = out.multi_visible
	out.visible.show_two = out.multi_visible

	if out.multi_visible {
		pane_layout_rec(pt, pt.root, m.area, true, true, true, m, &out)
		out.visible.primary_group = out.order_count > 0 ? out.order[0] : pt.active_group
		return out
	}

	// Single-group fallback (unsplit, zoomed, or window too small to fit the tree):
	// show only the active group across the full area with a merged tab strip.
	g := pt.active_group
	if g < 0 || g >= PANE_MAX_GROUPS || !pt.groups[g].used {
		order: [PANE_MAX_GROUPS]int
		if panes_order_groups(pt, &order) > 0 {
			g = order[0]
		} else {
			g = 0
		}
	}
	hh := m.top_tb_h
	pod_y0 := min(m.area.y1, m.area.y0 + hh)
	out.groups[g] = Pane_Layout_Group{
		visible            = true,
		slot               = g,
		col_rect           = m.area,
		header_rect        = Rect{m.area.x0, m.area.y0, m.area.x1, pod_y0},
		pod_rect           = Rect{m.area.x0, pod_y0, m.area.x1, m.area.y1},
		header_h           = hh,
		touches_top        = true,
		touches_left       = true,
		touches_right      = true,
		has_left_inset     = true,
		has_right_controls = true,
		merge_all_tabs     = has_multi,
	}
	out.order[0] = g
	out.order_count = 1
	out.visible.primary_group = g
	out.visible.visible_groups[g] = true
	out.visible.visible_count = 1
	if pt.groups[g].tab_count > 0 {
		out.visible.mask += {pt.groups[g].active_tab}
	}
	return out
}

// Compatibility visibility helper for unit tests that construct a standalone `Pane_Tree` without a `Shell`.
panes_visible :: proc(pt: ^Pane_Tree, win_w: f32, can_fit_two: bool = true) -> Visible_Panes {
	vp: Visible_Panes
	if pt == nil do return vp
	panes_ensure_valid_active_group(pt)
	order: [PANE_MAX_GROUPS]int
	n := panes_order_groups(pt, &order)
	has_multi := n > 1
	has_h := panes_has_horizontal_split(pt)
	vp.multi_visible = has_multi && !pt.zoomed && (!has_h || win_w >= PANE_SPLIT_MIN_WIDTH_DP) && can_fit_two
	vp.show_two = vp.multi_visible
	if vp.multi_visible {
		vp.primary_group = order[0]
		for i in 0 ..< n {
			slot := order[i]
			vp.visible_groups[slot] = true
			vp.visible_count += 1
			if pt.groups[slot].tab_count > 0 {
				vp.mask += {pt.groups[slot].active_tab}
			}
		}
	} else {
		g := pt.active_group
		if (g < 0 || g >= PANE_MAX_GROUPS || !pt.groups[g].used) && n > 0 {
			g = order[0]
		}
		vp.primary_group = g
		if g >= 0 && g < PANE_MAX_GROUPS && pt.groups[g].used {
			vp.visible_groups[g] = true
			vp.visible_count = 1
			if pt.groups[g].tab_count > 0 {
				vp.mask += {pt.groups[g].active_tab}
			}
		}
	}
	return vp
}

// ============================================================================
// High-Level UI Actions & Query Helpers
// ============================================================================

panes_active_group_and_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> (group_slot: int, kind: Pane_Kind, ok: bool) {
	if pt == nil do return 0, .Chat, false
	g := vp.multi_visible ? pt.active_group : vp.primary_group
	if g < 0 || g >= PANE_MAX_GROUPS || !pt.groups[g].used || pt.groups[g].tab_count == 0 {
		return 0, .Chat, false
	}
	return g, pt.groups[g].active_tab, true
}

panes_can_close_active_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	_, kind, ok := panes_active_group_and_tab(pt, vp)
	if !ok do return false
	return kind != .Chat
}

panes_close_active_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	if !panes_can_close_active_tab(pt, vp) do return false
	g, kind, _ := panes_active_group_and_tab(pt, vp)
	panes_close_tab(pt, g, kind)
	return true
}

// Checks whether the active tab can be split toward `edge` under live layout metrics `m` (SD-C C7):
// - Active group must have > 1 tab and group count < PANE_MAX_GROUPS.
// - If multiple groups exist, the current tree must fit (not collapsed due to narrow window).
// - Zoomed mode IS allowed to split (and exits zoom on split).
// - Resulting tree after split must fit in `m` without collapsing back to single group.
panes_can_split_active :: proc(pt: ^Pane_Tree, edge: Pane_Edge, m: Pane_Layout_Metrics) -> bool {
	if pt == nil do return false
	cur := panes_compute_layout(pt, m)
	gcount := panes_group_count(pt)
	if gcount >= PANE_MAX_GROUPS do return false
	if gcount > 1 && !cur.can_fit_tree do return false

	g, kind, ok := panes_active_group_and_tab(pt, cur.visible)
	if !ok || pt.groups[g].tab_count <= 1 do return false

	// Simulate on a stack copy (zero heap allocations).
	sim := pt^
	sim.zoomed = false
	if !panes_split_pane(&sim, kind, g, edge) do return false
	next := panes_compute_layout(&sim, m)
	return next.can_fit_tree
}

panes_split_active :: proc(pt: ^Pane_Tree, edge: Pane_Edge, m: Pane_Layout_Metrics) -> bool {
	if !panes_can_split_active(pt, edge, m) do return false
	cur := panes_compute_layout(pt, m)
	g, kind, ok := panes_active_group_and_tab(pt, cur.visible)
	if !ok do return false
	return panes_split_pane(pt, kind, g, edge)
}

// Finds available neighbour groups for the active tab's group (returns -1 when none in a direction).
// Only available when multiple groups are currently displayed (`layout.multi_visible`).
panes_move_targets :: proc(pt: ^Pane_Tree, layout: Pane_Layout) -> (targets: [Pane_Direction]int, any_target: bool) {
	for d in Pane_Direction do targets[d] = -1
	if pt == nil || !layout.multi_visible do return targets, false
	g, _, ok := panes_active_group_and_tab(pt, layout.visible)
	if !ok do return targets, false
	for d in Pane_Direction {
		if nb, found := panes_neighbour_of_group(pt, g, d); found && nb != g {
			targets[d] = nb
			any_target = true
		}
	}
	return targets, any_target
}

panes_move_active_to_direction :: proc(pt: ^Pane_Tree, dir: Pane_Direction, layout: Pane_Layout) -> bool {
	targets, ok := panes_move_targets(pt, layout)
	if !ok || targets[dir] < 0 do return false
	g, kind, gok := panes_active_group_and_tab(pt, layout.visible)
	if !gok do return false
	_ = g
	return panes_move_pane(pt, kind, targets[dir], has_before = false)
}

// Cycles to the next tab in the current group, or across all displayed tabs in merged single-strip order.
panes_next_tab :: proc(pt: ^Pane_Tree, vp: Visible_Panes) -> bool {
	if pt == nil do return false
	if vp.multi_visible {
		g := pt.active_group
		if g < 0 || g >= PANE_MAX_GROUPS || !pt.groups[g].used do return false
		grp := &pt.groups[g]
		if grp.tab_count <= 1 do return false
		for i in 0 ..< grp.tab_count {
			if grp.tabs[i] == grp.active_tab {
				grp.active_tab = grp.tabs[(i + 1) % grp.tab_count]
				return true
			}
		}
		grp.active_tab = grp.tabs[0]
		return true
	}

	// Merged strip displays all groups' tabs in tree order.
	Flat_Tab :: struct {
		g: int,
		k: Pane_Kind,
	}
	flat: [PANE_MAX_GROUPS * PANE_MAX_TABS]Flat_Tab
	fn := 0
	order: [PANE_MAX_GROUPS]int
	gn := panes_order_groups(pt, &order)
	for oi in 0 ..< gn {
		slot := order[oi]
		grp := &pt.groups[slot]
		for ti in 0 ..< grp.tab_count {
			if fn < len(flat) {
				flat[fn] = Flat_Tab{slot, grp.tabs[ti]}
				fn += 1
			}
		}
	}
	if fn <= 1 do return false
	cur_g := vp.primary_group
	cur_k := pt.groups[cur_g].active_tab
	cur_idx := 0
	for i in 0 ..< fn {
		if flat[i].g == cur_g && flat[i].k == cur_k {
			cur_idx = i
			break
		}
	}
	next_ft := flat[(cur_idx + 1) % fn]
	pt.active_group = next_ft.g
	pt.groups[next_ft.g].active_tab = next_ft.k
	pt.groups[next_ft.g].has_active = true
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
	if pt == nil do return mask
	order: [PANE_MAX_GROUPS]int
	n := panes_order_groups(pt, &order)
	for i in 0 ..< n {
		grp := &pt.groups[order[i]]
		for ti in 0 ..< grp.tab_count {
			mask += {grp.tabs[ti]}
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
	if pt == nil do return
	if !pt.zoomed && panes_group_count(pt) <= 1 do return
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
	case .Terminals:        return .Square_Terminal
	case .Markdown:         return .File_Text
	case .Canvas:           return .Pencil
	case .Html_Widget:      return .App_Window
	case .Session_Info:     return .Activity
	case .Session_Settings: return .Settings
	case .Summary:          return .Quote
	}
	return .File_Text
}
