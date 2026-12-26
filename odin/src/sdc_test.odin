package pi_odin

import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// SD-C Verification Suite (C1–C7, plus C8/C9/C11 added below as each item lands).

PANE_CASES_JSON :: #load("../../plugin/test/fixtures/panes.cases.json")

@(private = "file")
sdc_pane_from_name :: proc(name: string) -> (ui.Pane_Kind, bool) {
	switch name {
	case "chat":             return .Chat, true
	case "changes":          return .Changes, true
	case "files":            return .Files, true
	case "terminals":        return .Terminals, true
	case "session_settings": return .Session_Settings, true
	case "session_info":     return .Session_Info, true
	}
	return .Chat, false
}

@(private = "file")
sdc_edge_from_name :: proc(name: string) -> ui.Pane_Edge {
	switch name {
	case "left":   return .Left
	case "right":  return .Right
	case "top":    return .Top
	case "bottom": return .Bottom
	}
	return .Right
}

@(private = "file")
sdc_split_dir_from_name :: proc(name: string) -> ui.Pane_Split_Dir {
	return name == "column" ? .Column : .Row
}

@(private = "file")
sdc_compare_node :: proc(t: ^testing.T, pt: ^ui.Pane_Tree, node_idx: int, want_val: json.Value, ctx: string) -> bool {
	obj, ok := want_val.(json.Object)
	if !ok {
		testing.expectf(t, false, "%s: expected json object", ctx)
		return false
	}
	k_str, _ := obj["k"].(json.String)
	if node_idx < 0 || node_idx >= ui.PANE_MAX_NODES {
		testing.expectf(t, false, "%s: invalid node_idx %d", ctx, node_idx)
		return false
	}
	nd := &pt.nodes[node_idx]
	if k_str == "g" {
		if nd.kind != .Group {
			testing.expectf(t, false, "%s: expected Group node, got %v", ctx, nd.kind)
			return false
		}
		grp := &pt.groups[nd.group_slot]
		tabs_arr, _ := obj["t"].(json.Array)
		if grp.tab_count != len(tabs_arr) {
			testing.expectf(t, false, "%s: tab_count mismatch got %d want %d", ctx, grp.tab_count, len(tabs_arr))
			return false
		}
		for tv, ti in tabs_arr {
			ts, _ := tv.(json.String)
			wk, _ := sdc_pane_from_name(ts)
			if grp.tabs[ti] != wk {
				testing.expectf(t, false, "%s: tab[%d] mismatch got %v want %v", ctx, ti, grp.tabs[ti], wk)
				return false
			}
		}
		if a_str, a_ok := obj["a"].(json.String); a_ok {
			wa, _ := sdc_pane_from_name(a_str)
			if !grp.has_active || grp.active_tab != wa {
				testing.expectf(t, false, "%s: active mismatch got (%v,%v) want %v", ctx, grp.has_active, grp.active_tab, wa)
				return false
			}
		} else {
			if grp.has_active {
				testing.expectf(t, false, "%s: expected no active tab, got %v", ctx, grp.active_tab)
				return false
			}
		}
		return true
	}

	// Split node
	if nd.kind != .Split {
		testing.expectf(t, false, "%s: expected Split node, got %v", ctx, nd.kind)
		return false
	}
	d_str, _ := obj["d"].(json.String)
	want_dir := sdc_split_dir_from_name(d_str)
	if nd.dir != want_dir {
		testing.expectf(t, false, "%s: split dir mismatch got %v want %v", ctx, nd.dir, want_dir)
		return false
	}
	ch_arr, _ := obj["c"].(json.Array)
	sz_arr, _ := obj["z"].(json.Array)
	if nd.child_count != len(ch_arr) || len(sz_arr) != len(ch_arr) {
		testing.expectf(t, false, "%s: child_count mismatch got %d want %d", ctx, nd.child_count, len(ch_arr))
		return false
	}
	for i in 0 ..< nd.child_count {
		want_sz: f64
		#partial switch sv in sz_arr[i] {
		case json.Float:   want_sz = sv
		case json.Integer: want_sz = f64(sv)
		}
		if abs(nd.sizes[i] - want_sz) > 1e-6 {
			testing.expectf(t, false, "%s: sizes[%d] mismatch got %.9f want %.9f", ctx, i, nd.sizes[i], want_sz)
			return false
		}
		if !sdc_compare_node(t, pt, nd.children[i], ch_arr[i], ctx) {
			return false
		}
	}
	return true
}

@(private = "file")
sdc_assert_tree_invariants :: proc(t: ^testing.T, pt: ^ui.Pane_Tree, require_chat: bool, ctx: string) {
	order: [ui.PANE_MAX_GROUPS]int
	n := ui.panes_order_groups(pt, &order)
	testing.expectf(t, n >= 1 && n <= ui.PANE_MAX_GROUPS, "%s: invalid group count %d", ctx, n)

	seen_slots: [ui.PANE_MAX_GROUPS]bool
	seen_panes: bit_set[ui.Pane_Kind]
	chat_count := 0
	for i in 0 ..< n {
		s := order[i]
		testing.expectf(t, s >= 0 && s < ui.PANE_MAX_GROUPS, "%s: slot out of bounds %d", ctx, s)
		testing.expectf(t, !seen_slots[s], "%s: duplicate slot reference %d", ctx, s)
		seen_slots[s] = true
		grp := &pt.groups[s]
		testing.expectf(t, grp.used, "%s: reachable slot %d not marked used", ctx, s)
		if n > 1 {
			testing.expectf(t, grp.tab_count > 0, "%s: empty group in multi-group tree at slot %d", ctx, s)
		}
		for ti in 0 ..< grp.tab_count {
			tk := grp.tabs[ti]
			testing.expectf(t, !(tk in seen_panes), "%s: duplicate pane %v", ctx, tk)
			seen_panes += {tk}
			if tk == .Chat do chat_count += 1
		}
		if grp.tab_count > 0 {
			testing.expectf(t, grp.has_active && ui.pane_group_contains(grp, grp.active_tab) >= 0, "%s: invalid active tab in slot %d", ctx, s)
		}
	}
	for s in 0 ..< ui.PANE_MAX_GROUPS {
		if !seen_slots[s] {
			testing.expectf(t, !pt.groups[s].used, "%s: leaked unused slot %d marked used", ctx, s)
		}
	}
	testing.expectf(t, pt.active_group >= 0 && pt.active_group < ui.PANE_MAX_GROUPS && seen_slots[pt.active_group], "%s: active_group %d invalid", ctx, pt.active_group)
	if require_chat {
		testing.expectf(t, chat_count == 1, "%s: expected exactly 1 Chat tab, got %d", ctx, chat_count)
	}
}

// ============================================================================
// C5: Step-by-step parity with upstream `vendor/pi/apps/roam/plugins/layout/tree.ts`
// ============================================================================

@(test)
test_sdc_c5_upstream_tree_parity_fixture :: proc(t: ^testing.T) {
	val, err := json.parse(PANE_CASES_JSON, .JSON, true)
	testing.expect_value(t, err, json.Error.None)
	defer json.destroy_value(val)

	root_obj := val.(json.Object)
	seqs := root_obj["sequences"].(json.Array)
	testing.expect(t, len(seqs) >= 25, "fixture must contain at least 25 sequences")

	total_steps := 0
	for sv in seqs {
		sobj := sv.(json.Object)
		seq_name := sobj["name"].(json.String)
		init_arr := sobj["initial"].(json.Array)
		init_panes: [ui.PANE_MAX_TABS]ui.Pane_Kind
		init_n := 0
		for iv in init_arr {
			pk, ok := sdc_pane_from_name(iv.(json.String))
			testing.expect(t, ok)
			init_panes[init_n] = pk
			init_n += 1
		}

		pt: ui.Pane_Tree
		ui.panes_set_single_group(&pt, init_panes[:init_n], init_n > 0 ? init_panes[0] : .Chat)

		steps := sobj["steps"].(json.Array)
		for stv, si in steps {
			st := stv.(json.Object)
			op := st["op"].(json.String)
			ctx := fmt.tprintf("%s[%d] %s", seq_name, si, op)
			total_steps += 1

			pre_order: [ui.PANE_MAX_GROUPS]int
			pre_n := ui.panes_order_groups(&pt, &pre_order)

			switch op {
			case "open":
				pk, _ := sdc_pane_from_name(st["pane"].(json.String))
				if anc_s, has_anc := st["anchor"].(json.String); has_anc {
					ak, _ := sdc_pane_from_name(anc_s)
					_ = ui.panes_open_pane(&pt, pk, ak, true)
				} else {
					_ = ui.panes_open_pane(&pt, pk, .Chat, false)
				}
			case "activate":
				pk, _ := sdc_pane_from_name(st["pane"].(json.String))
				_ = ui.panes_activate_pane(&pt, pk)
			case "split":
				pk, _ := sdc_pane_from_name(st["pane"].(json.String))
				gi := int(st["gi"].(json.Integer))
				edge := sdc_edge_from_name(st["edge"].(json.String))
				if gi >= 0 && gi < pre_n {
					src_before, _, found_before := ui.panes_find_pane(&pt, pk)
					did := ui.panes_split_pane(&pt, pk, pre_order[gi], edge)
					if did && found_before {
						src_after, _, _ := ui.panes_find_pane(&pt, pk)
						testing.expectf(t, src_after == src_before, "%s: split must keep pane in its original slot (%d -> %d)", ctx, src_before, src_after)
					}
				}
			case "move":
				pk, _ := sdc_pane_from_name(st["pane"].(json.String))
				gi := int(st["gi"].(json.Integer))
				if gi >= 0 && gi < pre_n {
					src_before, _, found_before := ui.panes_find_pane(&pt, pk)
					has_b := false
					before_k := ui.Pane_Kind.Chat
					if bs, ok := st["before"].(json.String); ok {
						before_k, has_b = sdc_pane_from_name(bs)
					}
					did := ui.panes_move_pane(&pt, pk, pre_order[gi], before_k, has_b)
					if did && found_before {
						src_after, _, _ := ui.panes_find_pane(&pt, pk)
						testing.expectf(t, src_after == src_before, "%s: move must keep pane in its original slot (%d -> %d)", ctx, src_before, src_after)
					}
				}
			case "close":
				cl_arr := st["closed"].(json.Array)
				closed: [ui.PANE_MAX_TABS]ui.Pane_Kind
				cn := 0
				for cv in cl_arr {
					ck, _ := sdc_pane_from_name(cv.(json.String))
					closed[cn] = ck
					cn += 1
				}
				has_f := false
				foc := ui.Pane_Kind.Chat
				if fs, ok := st["focused"].(json.String); ok {
					foc, has_f = sdc_pane_from_name(fs)
				}
				got_f, got_has_f := ui.panes_close_panes(&pt, closed[:cn], foc, has_f)
				if wf_s, wf_ok := st["focus"].(json.String); wf_ok {
					wf, _ := sdc_pane_from_name(wf_s)
					testing.expectf(t, got_has_f && got_f == wf, "%s: close focus mismatch got (%v,%v) want %v", ctx, got_has_f, got_f, wf)
				} else {
					testing.expectf(t, !got_has_f, "%s: expected null close focus, got %v", ctx, got_f)
				}
			case "resize":
				dir := sdc_split_dir_from_name(st["dir"].(json.String))
				fi := int(st["fi"].(json.Integer))
				si_idx := int(st["si"].(json.Integer))
				share: f64
				#partial switch shv in st["share"] {
				case json.Float:   share = shv
				case json.Integer: share = f64(shv)
				}
				if fi >= 0 && fi < pre_n && si_idx >= 0 && si_idx < pre_n {
					_ = ui.panes_resize_between(&pt, dir, pre_order[fi], pre_order[si_idx], share)
				}
			}

			if !sdc_compare_node(t, &pt, pt.root, st["tree"], ctx) {
				return
			}
			sdc_assert_tree_invariants(t, &pt, false, ctx)

			// Verify 4-direction `neighbourOf` matches upstream for every group!
			nb_arr := st["nb"].(json.Array)
			post_order: [ui.PANE_MAX_GROUPS]int
			post_n := ui.panes_order_groups(&pt, &post_order)
			slot_to_idx: [ui.PANE_MAX_GROUPS]int
			for s in 0 ..< ui.PANE_MAX_GROUPS do slot_to_idx[s] = -1
			for i in 0 ..< post_n do slot_to_idx[post_order[i]] = i

			dirs := [4]ui.Pane_Direction{.Left, .Right, .Up, .Down}
			for row_v, gi in nb_arr {
				row := row_v.(json.Array)
				gslot := post_order[gi]
				for dv, di in row {
					want_nb := int(dv.(json.Integer))
					got_slot, found := ui.panes_neighbour_of_group(&pt, gslot, dirs[di])
					got_nb := found ? slot_to_idx[got_slot] : -1
					if got_nb != want_nb {
						testing.expectf(t, false, "%s: neighbourOf(g%d, %v) mismatch got %d want %d", ctx, gi, dirs[di], got_nb, want_nb)
						return
					}
				}
			}
		}
	}
	testing.expect(t, total_steps >= 300, "fixture must verify at least 300 steps")
}

// ============================================================================
// C5: Random UI invariant fuzzing (Chat unclosable in any group, slot stability)
// ============================================================================

@(test)
test_sdc_c5_random_invariants_and_chat_protection :: proc(t: ^testing.T) {
	rng_state: u32 = 0x12345678
	next_u32 :: proc(s: ^u32) -> u32 {
		x := s^
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		s^ = x
		return x
	}

	all := [6]ui.Pane_Kind{.Chat, .Changes, .Files, .Terminals, .Session_Settings, .Session_Info}
	edges := [4]ui.Pane_Edge{.Left, .Right, .Top, .Bottom}
	dirs := [4]ui.Pane_Direction{.Left, .Right, .Up, .Down}

	pt: ui.Pane_Tree
	ui.panes_init(&pt)
	defer ui.panes_destroy(&pt)

	m := ui.Pane_Layout_Metrics{
		area            = {252, 0, 1434, 894},
		win_w           = 1440,
		top_tb_h        = 38,
		top_left_min_w  = 280,
		top_right_min_w = 300,
		top_both_min_w  = 300,
		gap_dp          = 6,
	}

	for step in 0 ..< 400 {
		roll := next_u32(&rng_state) % 100
		ctx := fmt.tprintf("fuzz[%d]", step)
		if roll < 22 {
			pk := all[next_u32(&rng_state) % len(all)]
			ui.panes_open_tab(&pt, pk)
		} else if roll < 46 {
			edge := edges[next_u32(&rng_state) % len(edges)]
			cur := ui.panes_compute_layout(&pt, m)
			g, pk, ok := ui.panes_active_group_and_tab(&pt, cur.visible)
			if ok && ui.panes_split_active(&pt, edge, m) {
				new_slot, _, _ := ui.panes_find_pane(&pt, pk)
				testing.expectf(t, new_slot == g, "%s: split must keep active pane in slot %d, got %d", ctx, g, new_slot)
			}
		} else if roll < 68 {
			dir := dirs[next_u32(&rng_state) % len(dirs)]
			cur := ui.panes_compute_layout(&pt, m)
			g, pk, ok := ui.panes_active_group_and_tab(&pt, cur.visible)
			if ok && ui.panes_move_active_to_direction(&pt, dir, cur) {
				new_slot, _, _ := ui.panes_find_pane(&pt, pk)
				testing.expectf(t, new_slot == g, "%s: move must keep active pane in slot %d, got %d", ctx, g, new_slot)
			}
		} else if roll < 82 {
			// Attempt to close a random pane (including Chat in ANY group: Chat must survive!)
			pk := all[next_u32(&rng_state) % len(all)]
			if slot, _, found := ui.panes_find_pane(&pt, pk); found {
				ui.panes_close_tab(&pt, slot, pk)
			}
		} else if roll < 92 {
			cur := ui.panes_compute_layout(&pt, m)
			if cur.divider_count > 0 {
				di := int(next_u32(&rng_state) % u32(cur.divider_count))
				delta := f32(int(next_u32(&rng_state) % 160) - 80)
				_ = ui.panes_drag_divider(&pt, cur.dividers[di], delta)
			}
		} else {
			ui.panes_toggle_zoom(&pt)
		}
		sdc_assert_tree_invariants(t, &pt, true, ctx)
	}
}

// ============================================================================
// Helper for SD-C UI integration tests
// ============================================================================

@(private = "file")
sdc_setup_view :: proc(mock: ^Mock_Host_State, plat: proto.Platform_Kind, w, h: f32) -> (^Engine, ^View) {
	eng := engine_create(make_mock_callbacks(mock))
	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = w, height = h, scale = 1.0}
	v := view_create(eng, desc)
	view_set_language_pref(v, .En)
	pi_odin_view_set_active(v, true)
	pi_odin_view_focus(v, true)
	if plat == .Windows {
		pi_odin_view_page_message(v, string_to_str(`{"type":"host","platform":"windows","dark":true,"backdrop":"mica"}`))
		areas := strings.concatenate({`{"type":"areas","titlebar":{"x":0,"y":0,"w":`, fmt.tprintf("%.0f", max(f32(0), w - 146)), `,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`}, context.temp_allocator)
		pi_odin_view_page_message(v, string_to_str(areas))
	} else {
		pi_odin_view_page_message(v, string_to_str(`{"type":"host","platform":"macos","dark":true,"backdrop":"vibrancy"}`))
		areas := strings.concatenate({`{"type":"areas","titlebar":{"x":76,"y":0,"w":`, fmt.tprintf("%.0f", max(f32(0), w - 76)), `,"h":38},"insets":{"top":38,"right":0,"bottom":0,"left":76},"dpr":1.0}`}, context.temp_allocator)
		pi_odin_view_page_message(v, string_to_str(areas))
	}
	pi_odin_view_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"Test Pi","rootWorkspace":"ws_root","userName":"Ann"}`
	pi_odin_view_transport_recv(v, raw_data(hello), c.size_t(len(hello)), true)
	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess := strings.concatenate({`{"kind":"snap","subId":"`, s_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"Alpha","run":"idle","updatedAt":1766563200000,"mainConversation":"c1"}]}}`}, context.temp_allocator)
	pi_odin_view_transport_recv(v, raw_data(sess), c.size_t(len(sess)), true)
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.0)
	return eng, v
}

@(private = "file")
sdc_find_box :: proc(v: ^View, key_str: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
		if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, key_str)) {
			return b
		}
	}
	return nil
}

@(private = "file")
sdc_send_shortcut :: proc(v: ^View, cmd: ui.Shortcut_Command) -> bool {
	plat := v.store.host_ctx.platform
	b := ui.shortcut_binding_for(plat, cmd)
	ev := Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(plat, b.first.key),
		modifiers   = b.first.mods,
	}
	return pi_odin_view_key(v, &ev)
}

// ============================================================================
// C2: Tab strip scrolls on horizontal & vertical wheel, stays scrolled, settles
//     to 0 idle frames, auto-scrolls on tab/width change, doesn't hurt tables!
// ============================================================================

@(test)
test_sdc_c2_tab_strip_scroll_and_vertical_wheel :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := sdc_setup_view(&mock, .Windows, 480.0, 720.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Open all 5 views so the merged tab strip overflows at 480dp on Windows.
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals, .Session_Settings, .Session_Info}, .Changes, 0.462, 0)
	t_now := 1.1
	for _ in 0 ..< 6 {
		_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	}

	sc := sdc_find_box(v, "##pane_tscroll_0")
	testing.expect(t, sc != nil && (.Scroll_X in sc.flags) && (.Wheel_Y_To_X in sc.flags), "C2: overflowing tab strip must enable Scroll_X + Wheel_Y_To_X")
	if sc == nil do return
	max_sx := max(f32(0.0), sc.view_bounds.x - ui.rect_w(sc.rect))
	testing.expect(t, max_sx > 20.0, "C2: tab strip must overflow horizontally at Windows 480dp")

	// Vertical wheel down (dy < 0) over the tab strip must scroll horizontally and STAY scrolled!
	cx := (sc.rect.x0 + sc.rect.x1) * 0.5
	cy := (sc.rect.y0 + sc.rect.y1) * 0.5
	for _ in 0 ..< 4 {
		wh := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = cx, y = cy, dy = -2.0, timestamp_sec = t_now}
		_ = pi_odin_view_pointer(v, &wh)
		_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	}
	// Let smooth scroll settle and verify it stays scrolled (NOT snapped back to 0) with 0 idle frames!
	for _ in 0 ..< 30 {
		if !pi_odin_view_frame(v, t_now) do break
		t_now += 0.05
	}
	sc = sdc_find_box(v, "##pane_tscroll_0")
	testing.expectf(t, sc != nil && sc.scroll.x > 15.0, "C2: tab strip must stay scrolled after vertical wheel, got scroll.x=%.2f", sc != nil ? sc.scroll.x : -1.0)
	rf_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(v, t_now + 0.05), "C2: settled tab strip must request 0 idle frames")
	testing.expect_value(t, mock.request_frame_count, rf_before)

	// Switching active tab brings the newly selected tab completely into view.
	v.shell.panes.active_group = 1
	v.shell.panes.groups[1].active_tab = .Session_Info
	view_mark_dirty(v)
	_ = pi_odin_view_frame(v, t_now + 0.1)
	sc = sdc_find_box(v, "##pane_tscroll_1")
	testing.expect(t, sc != nil, "C2: active group 1 tab scroll container must exist")
	if sc == nil do return
	// Find Session Info active tab box and ensure it is within sc.rect!
	at := sdc_find_box(v, "##ptab_1_4")
	testing.expect(t, at != nil && at.rect.x0 >= sc.rect.x0 - 0.5 && at.rect.x1 <= sc.rect.x1 + 0.5, "C2: switching active tab must scroll it fully into view")

	// D1: Verify vertical wheel over a wide Markdown table in Chat scrolls the transcript
	// vertically and does NOT change the table's horizontal scroll!
	pi_odin_view_resize(v, 900.0, 720.0, 1.0)
	pi_odin_view_page_message(v, string_to_str(`{"type":"areas","titlebar":{"x":0,"y":0,"w":754,"h":48},"insets":{"top":48,"right":146,"bottom":0,"left":0},"dpr":1.0}`))
	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes}, .Changes, 0.45, 0)
	t_now += 0.2
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05

	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	testing.expect(t, len(tr_sub) > 0, "D1: transcript subscription id must be active")
	if len(tr_sub) == 0 do return

	wide_md := `| Col01AlphaWide | Col02BetaWide | Col03GammaWide | Col04DeltaWide | Col05EpsilonWide | Col06ZetaWide | Col07EtaWide | Col08ThetaWide | Col09IotaWide | Col10KappaWide | Col11LambdaWide | Col12MuWide |\n| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n| val01_11111111 | val02_22222222 | val03_33333333 | val04_44444444 | val05_55555555 | val06_66666666 | val07_77777777 | val08_88888888 | val09_99999999 | val10_aaaaaaaa | val11_bbbbbbbb | val12_cccccccc |`
	sb_json := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb_json, `{"kind":"snap","subId":"`)
	strings.write_string(&sb_json, tr_sub)
	strings.write_string(&sb_json, `","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"idle","entries":[`)
	for ei in 0 ..< 16 {
		strings.write_string(&sb_json, `{"id":"e_pad_`)
		strings.write_int(&sb_json, ei)
		strings.write_string(&sb_json, `","role":"assistant","text":"Padding transcript message #`)
		strings.write_int(&sb_json, ei)
		strings.write_string(&sb_json, ` with enough text to ensure the transcript scrolls vertically."},`)
	}
	strings.write_string(&sb_json, `{"id":"e_tbl","role":"assistant","text":"`)
	strings.write_string(&sb_json, wide_md)
	strings.write_string(&sb_json, `"}]}}`)
	tr_snap := strings.to_string(sb_json)
	pi_odin_view_transport_recv(v, raw_data(tr_snap), c.size_t(len(tr_snap)), true)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05

	// 1) Wide table must be parsed, rendered, and horizontally scrollable (> 1.5x pane width across any font).
	ec := v.shell.md_caches["e_tbl"]
	testing.expect(t, ec != nil && len(ec.blocks) == 1 && len(ec.blocks[0].tables) == 1, "D1: wide Markdown table must exist in md_caches")
	if ec == nil || len(ec.blocks) == 0 || len(ec.blocks[0].tables) == 0 do return
	tb := &ec.blocks[0].tables[0]
	pane_vis_w := tb.x1 - tb.x0
	testing.expectf(t, tb.has_hscroll && pane_vis_w > 0 && tb.content_w > pane_vis_w * 1.5, "D1: Markdown table must exceed 1.5x Chat pane width (content_w=%.1f, pane_w=%.1f)", tb.content_w, pane_vis_w)

	saw_tbl_text := false
	for cmd in v.shell.draw_list.cmds {
		if cmd.kind != .Text do continue
		if strings.contains(ui.draw_list_text_slice(&v.shell.draw_list, cmd.text), "Col01AlphaWide") {
			saw_tbl_text = true
			break
		}
	}
	testing.expect(t, saw_tbl_text, "D1: wide Markdown table header must be drawn")

	// Find the rendered Markdown body box for `e_tbl` (the bottommost md_body box).
	tbl_body: ^ui.UI_Box
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.custom_draw == ui.md_body_custom_draw && b.rect.y1 > b.rect.y0 {
			if tbl_body == nil || b.rect.y0 > tbl_body.rect.y0 {
				tbl_body = b
			}
		}
	}
	testing.expect(t, tbl_body != nil, "D1: rendered Markdown body box for wide table must be found")
	if tbl_body == nil do return

	tr_scroll := v.shell.transcript_scroll_box
	testing.expect(t, tr_scroll != nil && tr_scroll.scroll.y > 40.0, "D1: transcript must be vertically scrolled near bottom before wheel test")
	if tr_scroll == nil do return

	tbl_cx := tbl_body.rect.x0 + (tb.x0 + tb.x1) * 0.5
	tbl_cy := clamp(tbl_body.rect.y0 + tb.y0 + tb.table_h * 0.5, tr_scroll.rect.y0 + 4.0, tr_scroll.rect.y1 - 4.0)

	// Give the table a horizontal scroll first so we verify vertical wheel neither moves it right nor resets it left.
	wh_x := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = tbl_cx, y = tbl_cy, dx = -12.0, dy = 0.0, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(v, &wh_x)
	_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	tb = &v.shell.md_caches["e_tbl"].blocks[0].tables[0]
	sx_before := ui.shell_get_table_scroll_x(&v.shell, "e_tbl:0", tb.content_w)
	testing.expect(t, sx_before > 10.0, "D1: horizontal wheel must scroll the wide table")

	// 2) Vertical wheel over the table must scroll the transcript vertically, and 3) leave table horizontal scroll unchanged!
	y_before := tr_scroll.scroll.y
	wh_y := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = tbl_cx, y = tbl_cy, dx = 0.0, dy = 6.0, timestamp_sec = t_now}
	_ = pi_odin_view_pointer(v, &wh_y)
	for _ in 0 ..< 10 {
		_ = pi_odin_view_frame(v, t_now); t_now += 0.05
	}
	tb = &v.shell.md_caches["e_tbl"].blocks[0].tables[0]
	sx_after := ui.shell_get_table_scroll_x(&v.shell, "e_tbl:0", tb.content_w)
	testing.expectf(t, tr_scroll.scroll.y < y_before - 10.0, "D1: vertical wheel over table must scroll transcript vertically (before=%.1f after=%.1f)", y_before, tr_scroll.scroll.y)
	testing.expectf(t, abs(sx_after - sx_before) < 0.01, "D1: vertical wheel must NOT change Markdown table horizontal scroll (before=%.2f after=%.2f)", sx_before, sx_after)
}

// ============================================================================
// C3: Right-click selects pane group & tab first without altering text focus
// ============================================================================

@(test)
test_sdc_c3_right_click_selects_pane_and_tab :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := sdc_setup_view(&mock, .MacOS, 1440.0, 900.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Changes, 0.462, 0)
	v.shell.composer_focused = true
	_ = pi_odin_view_frame(v, 1.1)

	// 1. Right-click inside right pane pod while active_group == 0 (Chat, Composer focused):
	//    must switch active_group to 1, expose Close the pane in Sub_Split, and preserve Composer focus after closing menu!
	rpod := sdc_find_box(v, "##pane_pod_1")
	testing.expect(t, rpod != nil)
	rc1 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = (rpod.rect.x0 + rpod.rect.x1) * 0.5, y = (rpod.rect.y0 + rpod.rect.y1) * 0.5, timestamp_sec = 1.2}
	_ = pi_odin_view_pointer(v, &rc1)
	testing.expect_value(t, v.shell.panes.active_group, 1)
	testing.expect(t, v.shell.menu.can_close_pane, "C3: right-click in right pane must see right pane as closable")
	esc := Key_Event{struct_size = size_of(Key_Event), phase = 1, key_code = ui.key_code_for(.MacOS, .Escape)}
	_ = pi_odin_view_key(v, &esc)
	_ = pi_odin_view_frame(v, 1.25)
	testing.expect(t, v.shell.composer_focused, "C3: right-click in right pane must preserve Composer focus")

	// 2. Right-click directly on inactive Files tab (##ptab_1_1) while Changes is active and active_group == 0:
	v.shell.panes.active_group = 0
	v.shell.panes.groups[1].active_tab = .Changes
	v.shell.composer_focused = true
	_ = pi_odin_view_frame(v, 1.3)
	ftab := sdc_find_box(v, "##ptab_1_1")
	testing.expect(t, ftab != nil)
	rc2 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = (ftab.rect.x0 + ftab.rect.x1) * 0.5, y = (ftab.rect.y0 + ftab.rect.y1) * 0.5, timestamp_sec = 1.4}
	_ = pi_odin_view_pointer(v, &rc2)
	testing.expect_value(t, v.shell.panes.active_group, 1)
	testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Files)
	_ = pi_odin_view_key(v, &esc)
	_ = pi_odin_view_frame(v, 1.45)
	testing.expect(t, v.shell.composer_focused, "C3: right-click on tab must preserve Composer focus")

	// 3. Narrow merged single-strip mode: right-click on Terminals tab activates it before opening menu!
	pi_odin_view_resize(v, 700.0, 800.0, 1.0)
	v.shell.panes.active_group = 0
	_ = pi_odin_view_frame(v, 1.5)
	ttab := sdc_find_box(v, "##ptab_1_2")
	testing.expect(t, ttab != nil)
	if ttab != nil {
		rc3 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = (ttab.rect.x0 + ttab.rect.x1) * 0.5, y = (ttab.rect.y0 + ttab.rect.y1) * 0.5, timestamp_sec = 1.6}
		_ = pi_odin_view_pointer(v, &rc3)
		testing.expect_value(t, v.shell.panes.active_group, 1)
		testing.expect_value(t, v.shell.panes.groups[1].active_tab, ui.Pane_Kind.Terminals)
		testing.expect(t, v.shell.menu.can_close_pane)
		_ = ui.menu_close(&v.shell.menu)
	}
}

// ============================================================================
// C4: Small items (Send as a follow-up label, close activates next tab, Cmd+B consumed when forced mini)
// ============================================================================

@(test)
test_sdc_c4_small_fixes :: proc(t: ^testing.T) {
	// 1. Follow-up shortcut label in EN and zh-Hans
	i18n: ui.I18n_State
	ui.i18n_init(&i18n)
	defer ui.i18n_destroy(&i18n)
	i18n.locale = .En
	testing.expect_value(t, ui.i18n_tr(&i18n, ui.shortcut_entry(.Send_Follow_Up).label_key), "Send as a follow-up")
	i18n.locale = .Zh_Hans
	testing.expect_value(t, ui.i18n_tr(&i18n, ui.shortcut_entry(.Send_Follow_Up).label_key), "排队发送")

	// 2. Closing active tab activates NEXT tab (else previous when closing last tab)
	pt: ui.Pane_Tree
	ui.panes_set_two_columns(&pt, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 1)
	ui.panes_close_tab(&pt, 1, .Files)
	testing.expect_value(t, pt.groups[1].active_tab, ui.Pane_Kind.Terminals)
	ui.panes_close_tab(&pt, 1, .Terminals)
	testing.expect_value(t, pt.groups[1].active_tab, ui.Pane_Kind.Changes)

	// 3. Cmd/Ctrl+B consumed when rail is forced mini, without mutating rail_collapsed
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, v := sdc_setup_view(&mock, plat, 500.0, 720.0)
		defer view_destroy(v)
		defer engine_destroy(eng)
		v.shell.rail_collapsed = false
		_ = pi_odin_view_frame(v, 1.2)
		testing.expect(t, ui.shell_rail_is_forced_mini(&v.shell, &v.store))
		consumed := sdc_send_shortcut(v, .Toggle_Sidebar)
		testing.expect(t, consumed, "C4: Cmd/Ctrl+B must be consumed even when sidebar is forced collapsed")
		testing.expect_value(t, v.shell.rail_collapsed, false)
	}
}

// ============================================================================
// C6: Single-source layout rect parity (<= 0.5 dp), lower group chrome,
//     unique a11y landmarks, 4-way divider drag, narrow collapse & restore!
// ============================================================================

@(test)
test_sdc_c6_layout_parity_lower_chrome_and_dividers :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, v := sdc_setup_view(&mock, plat, 1440.0, 900.0)
		defer view_destroy(v)
		defer engine_destroy(eng)

		// Build 3-group L-shape: Left = Chat, Right = Column([Changes, Files]).
		ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files, .Terminals}, .Files, 0.462, 1)
		m := ui.shell_pane_layout_metrics(&v.shell, &v.store)
		testing.expect(t, ui.panes_split_active(&v.shell.panes, .Bottom, m), "must split Files down in right column")
		_ = pi_odin_view_frame(v, 1.2)

		layout := ui.shell_pane_layout(&v.shell, &v.store)
		testing.expect_value(t, layout.order_count, 3)
		testing.expect_value(t, layout.divider_count, 2)

		// Every rendered pane col, pod, and divider must match `shell_pane_layout` within <= 0.5 dp!
		tb_landmark_cnt := 0
		pod_landmark_cnt := 0
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.a11y_id == a11y.NODE_TITLEBAR do tb_landmark_cnt += 1
			if b.a11y_id == a11y.NODE_CONTENT_POD do pod_landmark_cnt += 1
		}
		testing.expect_value(t, tb_landmark_cnt, 1)
		testing.expect_value(t, pod_landmark_cnt, 1)

		for oi in 0 ..< layout.order_count {
			slot := layout.order[oi]
			lg := layout.groups[slot]
			col := sdc_find_box(v, fmt.tprintf("##pane_col_%d", slot))
			pod := sdc_find_box(v, fmt.tprintf("##pane_pod_%d", slot))
			tbar := sdc_find_box(v, fmt.tprintf("##pane_tbar_%d", slot))
			testing.expect(t, col != nil && pod != nil && tbar != nil)
			if col != nil {
				testing.expectf(t, abs(col.rect.x0 - lg.col_rect.x0) <= 0.5 && abs(col.rect.y0 - lg.col_rect.y0) <= 0.5 && abs(col.rect.x1 - lg.col_rect.x1) <= 0.5 && abs(col.rect.y1 - lg.col_rect.y1) <= 0.5,
					"C6: pane_col_%d rect mismatch rendered=%v layout=%v", slot, col.rect, lg.col_rect)
			}
			if pod != nil {
				testing.expectf(t, abs(pod.rect.x0 - lg.pod_rect.x0) <= 0.5 && abs(pod.rect.y0 - lg.pod_rect.y0) <= 0.5 && abs(pod.rect.x1 - lg.pod_rect.x1) <= 0.5 && abs(pod.rect.y1 - lg.pod_rect.y1) <= 0.5,
					"C6: pane_pod_%d rect mismatch rendered=%v layout=%v", slot, pod.rect, lg.pod_rect)
			}
			if tbar != nil {
				if !lg.touches_top {
					testing.expect(t, !(.Titlebar_Drag in tbar.flags), "C6: lower group tab bar must NOT have Titlebar_Drag")
					testing.expectf(t, abs(ui.rect_h(tbar.rect) - ui.PANE_TAB_BAR_H_DP) <= 0.5, "C6: lower group tab bar must be 32dp high, got %.1f", ui.rect_h(tbar.rect))
					// Also check its tab has NO Titlebar_Control!
					tab0 := sdc_find_box(v, fmt.tprintf("##ptab_%d_0", slot))
					testing.expect(t, tab0 != nil && !(.Titlebar_Control in tab0.flags), "C6: lower group tab must NOT have Titlebar_Control")
				} else {
					testing.expect(t, .Titlebar_Drag in tbar.flags, "C6: top group tab bar must have Titlebar_Drag")
				}
			}
		}

		for di in 0 ..< layout.divider_count {
			d := layout.dividers[di]
			db := sdc_find_box(v, fmt.tprintf("##pane_div_%d_%d", d.split_node, d.index))
			testing.expect(t, db != nil)
			if db != nil {
				testing.expectf(t, abs(db.rect.x0 - d.rect.x0) <= 0.5 && abs(db.rect.y0 - d.rect.y0) <= 0.5 && abs(db.rect.x1 - d.rect.x1) <= 0.5 && abs(db.rect.y1 - d.rect.y1) <= 0.5,
					"C6: divider rect mismatch rendered=%v layout=%v", db.rect, d.rect)
				want_cur: ui.Ui_Cursor_Kind = d.dir == .Row ? .Resize_EW : .Resize_NS
				testing.expect_value(t, db.style.cursor, want_cur)
			}
		}

		// Verify vertical divider drag modifies ONLY the column split shares, then narrow collapse preserves shares!
		saved_root_share0 := v.shell.panes.nodes[v.shell.panes.root].sizes[0]
		col_div_idx := -1
		for di in 0 ..< layout.divider_count {
			if layout.dividers[di].dir == .Column {
				col_div_idx = di
				break
			}
		}
		testing.expect(t, col_div_idx >= 0, "C6: L-shape must have a vertical column divider")
		if col_div_idx >= 0 {
			cd := layout.dividers[col_div_idx]
			before_col0 := v.shell.panes.nodes[cd.split_node].sizes[0]
			testing.expect(t, ui.panes_drag_divider(&v.shell.panes, cd, 60.0), "C6: dragging vertical divider must move share")
			after_col0 := v.shell.panes.nodes[cd.split_node].sizes[0]
			testing.expect(t, after_col0 > before_col0 + 0.02, "C6: dragging column divider down must increase top share")
			testing.expectf(t, abs(v.shell.panes.nodes[v.shell.panes.root].sizes[0] - saved_root_share0) < 1e-6, "C6: dragging inner divider must not touch outer row shares")

			// Shrink window too narrow -> collapses to single merged group WITHOUT mutating saved shares!
			pi_odin_view_resize(v, 700.0, 400.0, 1.0)
			_ = pi_odin_view_frame(v, 1.4)
			narrow_l := ui.shell_pane_layout(&v.shell, &v.store)
			testing.expect(t, !narrow_l.multi_visible && narrow_l.order_count == 1, "C6: narrow window must collapse to single group")
			testing.expectf(t, abs(v.shell.panes.nodes[cd.split_node].sizes[0] - after_col0) < 1e-6, "C6: narrow collapse must NOT overwrite saved shares")

			// Widen back -> exact 3-group layout and shares restored!
			pi_odin_view_resize(v, 1440.0, 900.0, 1.0)
			_ = pi_odin_view_frame(v, 1.5)
			restored_l := ui.shell_pane_layout(&v.shell, &v.store)
			testing.expect(t, restored_l.multi_visible && restored_l.order_count == 3, "C6: widening must restore full 3-group layout")
			testing.expect(t, abs(v.shell.panes.nodes[cd.split_node].sizes[0] - after_col0) < 1e-6, "C6: widening must restore exact column share")
		}
	}
}

// ============================================================================
// C7: 4-way split shortcuts (before text editing, IME-safe, consumed when no-op),
//     Sub_Split disabled items, zoomed split, Sub_Move, Command Palette split!
// ============================================================================

@(test)
test_sdc_c7_split_move_menus_and_shortcuts :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, v := sdc_setup_view(&mock, plat, 1440.0, 900.0)
		defer view_destroy(v)
		defer engine_destroy(eng)

		// Put Chat + Files + Changes in group 0 (Composer focused with text "alpha beta")
		ui.panes_set_single_group(&v.shell.panes, {.Chat, .Files, .Changes}, .Chat)
		v.shell.composer_focused = true
		view_insert_text(v, "alpha beta")
		cursor_before := v.shell.composer.cursor
		_ = pi_odin_view_frame(v, 1.1)

		// 1. Split_Left (⌥⌘← / Ctrl+Alt+←) while Composer is focused must split (NOT move Composer caret!)
		testing.expect(t, sdc_send_shortcut(v, .Split_Left), "C7: Split_Left must be consumed")
		testing.expect_value(t, ui.panes_group_count(&v.shell.panes), 2)
		testing.expect_value(t, v.shell.composer.cursor, cursor_before)

		// 2. Chat is now alone in its group -> Split_Up / Split_Right cannot split, MUST still be consumed (no OS beep) and not move caret!
		testing.expect(t, sdc_send_shortcut(v, .Split_Up), "C7: Split_Up on 1-tab group must still be consumed")
		testing.expect_value(t, ui.panes_group_count(&v.shell.panes), 2)
		testing.expect_value(t, v.shell.composer.cursor, cursor_before)

		// 3. IME composition blocks split shortcuts!
		ui.panes_set_single_group(&v.shell.panes, {.Chat, .Files, .Changes}, .Chat)
		pi_odin_view_ime_compose(v, string_to_str("ni"), 2, 0)
		testing.expect(t, !sdc_send_shortcut(v, .Split_Right), "C7: IME composition must block Split_Right")
		testing.expect_value(t, ui.panes_group_count(&v.shell.panes), 1)
		ime.composition_destroy(&v.shell.ime_comp)

		// 4. Sub_Split on 1-tab group: all 4 directions disabled, clicking disabled item does nothing!
		ui.panes_set_two_columns(&v.shell.panes, {.Chat}, .Chat, {.Changes, .Files}, .Changes, 0.462, 0)
		_ = pi_odin_view_frame(v, 1.3)
		pod0 := sdc_find_box(v, "##pane_pod_0")
		rc0 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = (pod0.rect.x0 + pod0.rect.x1) * 0.5, y = (pod0.rect.y0 + pod0.rect.y1) * 0.5, timestamp_sec = 1.35}
		_ = pi_odin_view_pointer(v, &rc0)
		testing.expect(t, ui.menu_expand_submenu(&v.shell.menu, 0, .Sub_Split, 1440, 900, 1.36, v.shell.theme.id, v.shell.backdrop, false, &v.shell.catalog, &v.shell.i18n))
		testing.expect(t, len(v.shell.menu.levels[1].items) >= 4)
		for i in 0 ..< 4 {
			testing.expect(t, v.shell.menu.levels[1].items[i].disabled, "C7: all 4 split items must be disabled for 1-tab group")
		}
		// Clicking disabled Split Right keeps menu open and does NOT split!
		lvl1 := v.shell.menu.levels[1].rect
		cy0 := ui.menu_item_center_y(&v.shell.menu, 1, 0)
		clk := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = (lvl1.x0 + lvl1.x1) * 0.5, y = cy0, timestamp_sec = 1.38}
		_ = pi_odin_view_pointer(v, &clk)
		testing.expect(t, v.shell.menu.open, "C7: clicking disabled split item must not close/trigger")
		testing.expect_value(t, ui.panes_group_count(&v.shell.panes), 2)
		_ = ui.menu_close(&v.shell.menu)

		// 5. Zoomed state CAN split when active group has >1 tab, and splitting exits zoom!
		v.shell.panes.active_group = 1
		v.shell.panes.zoomed = true
		_ = pi_odin_view_frame(v, 1.45)
		testing.expect(t, sdc_send_shortcut(v, .Split_Down), "C7: zoomed multi-tab group must allow Split_Down")
		testing.expect_value(t, ui.panes_group_count(&v.shell.panes), 3)
		testing.expect(t, !v.shell.panes.zoomed, "C7: splitting while zoomed must exit zoom")

		// 6. Sub_Move lists ONLY existing neighbours (e.g. from bottom-right group -> Left & Up only!), and moving works!
		_ = pi_odin_view_frame(v, 1.55)
		active_g := v.shell.panes.active_group
		pod_a := sdc_find_box(v, fmt.tprintf("##pane_pod_%d", active_g))
		testing.expect(t, pod_a != nil)
		rca := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 2, x = (pod_a.rect.x0 + pod_a.rect.x1) * 0.5, y = (pod_a.rect.y0 + pod_a.rect.y1) * 0.5, timestamp_sec = 1.6}
		_ = pi_odin_view_pointer(v, &rca)
		testing.expect(t, ui.menu_expand_submenu(&v.shell.menu, 0, .Sub_Move, 1440, 900, 1.62, v.shell.theme.id, v.shell.backdrop, false, &v.shell.catalog, &v.shell.i18n))
		has_left, has_up, has_right, has_down := false, false, false, false
		for it in v.shell.menu.levels[1].items {
			if it.action.kind == .Move_Pane {
				switch it.action.move_dir {
				case .Left:  has_left = true
				case .Up:    has_up = true
				case .Right: has_right = true
				case .Down:  has_down = true
				}
			}
		}
		testing.expect(t, has_left && has_up && !has_right && !has_down, "C7: Sub_Move on bottom-right group must list only Left and Up neighbours")
		_ = ui.menu_close(&v.shell.menu)

		// 7. Command Palette shows Split Right & Split Down ONLY when able to split!
		ui.panes_set_single_group(&v.shell.panes, {.Chat}, .Chat)
		_ = pi_odin_view_frame(v, 1.7)
		_ = sdc_send_shortcut(v, .Command_Menu)
		has_sr, has_sd := false, false
		for pe in v.shell.palette.entries {
			if pe.identity_key == "cmd:split_right" do has_sr = true
			if pe.identity_key == "cmd:split_down" do has_sd = true
		}
		testing.expect(t, !has_sr && !has_sd, "C7: palette must hide split commands when 1-tab group cannot split")
		_ = ui.palette_close(&v.shell.palette)

		ui.panes_set_single_group(&v.shell.panes, {.Chat, .Changes}, .Changes)
		_ = pi_odin_view_frame(v, 1.8)
		_ = sdc_send_shortcut(v, .Command_Menu)
		has_sr, has_sd = false, false
		for pe in v.shell.palette.entries {
			if pe.identity_key == "cmd:split_right" do has_sr = true
			if pe.identity_key == "cmd:split_down" do has_sd = true
		}
		testing.expect(t, has_sr && has_sd, "C7: palette must show Split Right and Split Down when active group can split")
		_ = ui.palette_close(&v.shell.palette)
	}
}

// ============================================================================
// C8 & C9: Settings / Account modals & Inbox metrics
// ============================================================================

@(test)
test_sdc_c8_c9_settings_account_and_inbox :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := sdc_setup_view(&mock, .MacOS, 1440.0, 900.0)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Open Account modal -> Preferences (userName = "Ann" from sdc_setup_view)
	v.shell.account_section = .Preferences
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"}`))
	_ = pi_odin_view_frame(v, 1.1)

	av := sdc_find_box(v, "##acc_av")
	un := sdc_find_box(v, "##acc_un")
	testing.expect(t, av != nil && un != nil)
	if av != nil {
		testing.expect_value(t, av.text, "A")
		testing.expectf(t, abs(ui.rect_w(av.rect) - 32.0) <= 0.5 && abs(ui.rect_h(av.rect) - 32.0) <= 0.5, "C8: Account avatar must be 32x32, got %.1fx%.1f", ui.rect_w(av.rect), ui.rect_h(av.rect))
	}
	if un != nil {
		testing.expect_value(t, un.text, "Ann")
	}

	// Verify 3 nav groups exist (You, Your preferences, Sign-ins and security)
	testing.expect(t, sdc_find_box(v, "##ang_0") != nil, "C8: Account nav must show 'You' group")
	testing.expect(t, sdc_find_box(v, "##ang_1") != nil, "C8: Account nav must show 'Your preferences' group")
	testing.expect(t, sdc_find_box(v, "##ang_3") != nil, "C8: Account nav must show 'Sign-ins and security' group")

	// Verify Preferences 64dp theme preview block, 172dp language dropdown, and backdrop card
	prev0 := sdc_find_box(v, "##acc_fprev_0")
	lang_dd := sdc_find_box(v, "##acc_lang_dd")
	bd_card := sdc_find_box(v, "##app_bd_card")
	testing.expect(t, prev0 != nil && lang_dd != nil && bd_card != nil)
	if prev0 != nil {
		testing.expectf(t, abs(ui.rect_h(prev0.rect) - 64.0) <= 0.5, "C8: theme preview height must be 64dp, got %.1f", ui.rect_h(prev0.rect))
	}
	if lang_dd != nil {
		testing.expectf(t, abs(ui.rect_w(lang_dd.rect) - 172.0) <= 0.5, "C8: language dropdown width must be 172dp, got %.1f", ui.rect_w(lang_dd.rect))
	}

	// Switch to Shortcuts page via nav item click: verify 40dp row height, 20dp keycap height, and all 4 split commands present
	nav_keys := sdc_find_box(v, "##an_2")
	testing.expect(t, nav_keys != nil)
	if nav_keys != nil {
		cx := (nav_keys.rect.x0 + nav_keys.rect.x1) * 0.5
		cy := (nav_keys.rect.y0 + nav_keys.rect.y1) * 0.5
		p1 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = cx, y = cy, timestamp_sec = 1.15}
		p2 := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = cx, y = cy, timestamp_sec = 1.16}
		_ = pi_odin_view_pointer(v, &p1)
		_ = pi_odin_view_pointer(v, &p2)
	}
	_ = pi_odin_view_frame(v, 1.2)
	row_sr := sdc_find_box(v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.Split_Right)))
	row_sl := sdc_find_box(v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.Split_Left)))
	row_su := sdc_find_box(v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.Split_Up)))
	row_sd := sdc_find_box(v, fmt.tprintf("##ak_%d", int(ui.Shortcut_Command.Split_Down)))
	cap_sr := sdc_find_box(v, fmt.tprintf("##akk_%d_1", int(ui.Shortcut_Command.Split_Right)))
	testing.expect(t, row_sr != nil && row_sl != nil && row_su != nil && row_sd != nil && cap_sr != nil)
	if row_sr != nil {
		testing.expectf(t, ui.rect_h(row_sr.rect) >= 39.5 && ui.rect_h(row_sr.rect) <= 41.0, "C8: shortcut row height must be 40dp, got %.1f", ui.rect_h(row_sr.rect))
	}
	if cap_sr != nil {
		testing.expectf(t, abs(ui.rect_h(cap_sr.rect) - 20.0) <= 0.5, "C8: keycap height must be 20dp, got %.1f", ui.rect_h(cap_sr.rect))
	}

	// C9: Inbox metrics at 1440x900
	pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
	_ = pi_odin_view_frame(v, 1.3)
	tabs := sdc_find_box(v, "##inbox_utabs")
	dhdr := sdc_find_box(v, "##inbox_dhdr")
	prev_b := sdc_find_box(v, "##inb_prev")
	next_b := sdc_find_box(v, "##inb_next")
	testing.expect(t, tabs != nil && dhdr != nil && prev_b != nil && next_b != nil)
	if tabs != nil {
		testing.expectf(t, abs(ui.rect_h(tabs.rect) - 36.0) <= 0.5, "C9: Inbox tabs height must be 36dp, got %.1f", ui.rect_h(tabs.rect))
	}
	if dhdr != nil {
		testing.expectf(t, abs(ui.rect_h(dhdr.rect) - 44.0) <= 0.5, "C9: Inbox detail header height must be 44dp, got %.1f", ui.rect_h(dhdr.rect))
	}
	if prev_b != nil && next_b != nil {
		testing.expectf(t, abs(ui.rect_w(prev_b.rect) - 22.0) <= 0.5 && abs(ui.rect_h(prev_b.rect) - 22.0) <= 0.5, "C9: Inbox prev button must be 22x22")
		testing.expectf(t, abs((next_b.rect.x0 - prev_b.rect.x1) - 8.0) <= 0.5, "C9: Inbox prev/next gap must be 8dp, got %.1f", next_b.rect.x0 - prev_b.rect.x1)
	}
}

// ============================================================================
// C11: Shell coordinate table at 1440x900 (macOS & Windows) vs canvas HTML
// ============================================================================

@(private)
sdc_expect_near :: proc(t: ^testing.T, label: string, got, want: f32, tol: f32 = 1.0) {
	testing.expectf(t, abs(got - want) <= tol, "C11 %s: got=%.2f want=%.2f (tol=%.1f)", label, got, want, tol)
}

@(test)
test_sdc_c11_shell_coordinate_table :: proc(t: ^testing.T) {
	for plat in ([?]proto.Platform_Kind{.MacOS, .Windows}) {
		is_win := plat == .Windows
		tb_h: f32 = is_win ? 48.0 : 38.0 // Main.dc.html / WinMain.dc.html: plat.d1 = 38px (macOS) / 48px (Windows)

		mock: Mock_Host_State
		defer mock_host_destroy(&mock)
		eng, v := sdc_setup_view(&mock, plat, 1440.0, 900.0)
		defer view_destroy(v)
		defer engine_destroy(eng)

		// 1. Sidebar Rail (`Rail.dc.html`: width 252px, height 900px)
		rail := sdc_find_box(v, "##sidebar_rail")
		testing.expect(t, rail != nil)
		if rail != nil {
			sdc_expect_near(t, "rail.x0", rail.rect.x0, 0.0)
			sdc_expect_near(t, "rail.y0", rail.rect.y0, 0.0)
			sdc_expect_near(t, "rail.x1", rail.rect.x1, 252.0)
			sdc_expect_near(t, "rail.y1", rail.rect.y1, 900.0)
		}

		// 2. New & Search rows (`Rail.dc.html`: top header = tb_h, scroll padding 4px 8px, row height 32px)
		new_row := sdc_find_box(v, "##rail_new_btn")
		search_row := sdc_find_box(v, "##rail_search_btn")
		testing.expect(t, new_row != nil && search_row != nil)
		if new_row != nil {
			sdc_expect_near(t, "new.x0", new_row.rect.x0, 8.0)
			sdc_expect_near(t, "new.y0", new_row.rect.y0, tb_h + 4.0)
			sdc_expect_near(t, "new.x1", new_row.rect.x1, 244.0)
			sdc_expect_near(t, "new.y1", new_row.rect.y1, tb_h + 36.0)
		}
		if search_row != nil {
			sdc_expect_near(t, "search.x0", search_row.rect.x0, 8.0)
			sdc_expect_near(t, "search.y0", search_row.rect.y0, tb_h + 36.0)
			sdc_expect_near(t, "search.x1", search_row.rect.x1, 244.0)
			sdc_expect_near(t, "search.y1", search_row.rect.y1, tb_h + 68.0)
		}

		// 3. First tab (`Main.dc.html`: height 32px, flush bottom of titlebar, left edge at 252px)
		tab0 := sdc_find_box(v, "##ptab_0_0")
		testing.expect(t, tab0 != nil)
		if tab0 != nil {
			sdc_expect_near(t, "tab0.x0", tab0.rect.x0, 252.0)
			sdc_expect_near(t, "tab0.y0", tab0.rect.y0, tb_h - 32.0)
			sdc_expect_near(t, "tab0.y1", tab0.rect.y1, tb_h)
		}

		// 4. Two pane pods (`Main.dc.html`: left flex 0.86 -> 543.73px, divider 6px, right flex 1 -> 632.27px; bottom 894px, right 1434px)
		pod0 := sdc_find_box(v, "##pane_pod_0")
		pod1 := sdc_find_box(v, "##pane_pod_1")
		testing.expect(t, pod0 != nil && pod1 != nil)
		if pod0 != nil {
			sdc_expect_near(t, "pod0.x0", pod0.rect.x0, 252.0)
			sdc_expect_near(t, "pod0.y0", pod0.rect.y0, tb_h)
			sdc_expect_near(t, "pod0.x1", pod0.rect.x1, 252.0 + 543.73)
			sdc_expect_near(t, "pod0.y1", pod0.rect.y1, 894.0)
		}
		if pod1 != nil {
			sdc_expect_near(t, "pod1.x0", pod1.rect.x0, 252.0 + 543.73 + 6.0)
			sdc_expect_near(t, "pod1.y0", pod1.rect.y0, tb_h)
			sdc_expect_near(t, "pod1.x1", pod1.rect.x1, 1434.0)
			sdc_expect_near(t, "pod1.y1", pod1.rect.y1, 894.0)
		}

		// 5. Right controls right edge (`Main.dc.html` & `WindowActions.dc.html`: 1434px macOS, 1294px Windows)
		rcluster := sdc_find_box(v, "##tb_right_cluster")
		testing.expect(t, rcluster != nil)
		if rcluster != nil {
			want_rx1: f32 = is_win ? 1294.0 : 1434.0
			sdc_expect_near(t, "right_controls.x1", rcluster.rect.x1, want_rx1)
		}

		// 6. Inbox left & right pods (`Inbox.dc.html`: left 452px, gap 6px, right fills to 1434px, bottom 894px)
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`))
		_ = pi_odin_view_frame(v, 1.1)
		inb_l := sdc_find_box(v, "##inbox_left_pod")
		inb_r := sdc_find_box(v, "##inbox_right_pod")
		testing.expect(t, inb_l != nil && inb_r != nil)
		if inb_l != nil {
			sdc_expect_near(t, "inbox_left.x0", inb_l.rect.x0, 252.0)
			sdc_expect_near(t, "inbox_left.y0", inb_l.rect.y0, tb_h)
			sdc_expect_near(t, "inbox_left.x1", inb_l.rect.x1, 704.0)
			sdc_expect_near(t, "inbox_left.y1", inb_l.rect.y1, 894.0)
		}
		if inb_r != nil {
			sdc_expect_near(t, "inbox_right.x0", inb_r.rect.x0, 710.0)
			sdc_expect_near(t, "inbox_right.y0", inb_r.rect.y0, tb_h)
			sdc_expect_near(t, "inbox_right.x1", inb_r.rect.x1, 1434.0)
			sdc_expect_near(t, "inbox_right.y1", inb_r.rect.y1, 894.0)
		}

		// 7. Settings modal & nav (`Settings.dc.html` & `SettingsNav.dc.html`: 1000x676 at 220,112; nav width 212)
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ws_root/settings"}`))
		_ = pi_odin_view_frame(v, 1.25)
		set_dlg := sdc_find_box(v, "###UI__SettingsDialog")
		set_nav := sdc_find_box(v, "##set_nav")
		testing.expect(t, set_dlg != nil && set_nav != nil)
		if set_dlg != nil {
			sdc_expect_near(t, "settings.x0", set_dlg.rect.x0, 220.0)
			sdc_expect_near(t, "settings.y0", set_dlg.rect.y0, 112.0)
			sdc_expect_near(t, "settings.x1", set_dlg.rect.x1, 1220.0)
			sdc_expect_near(t, "settings.y1", set_dlg.rect.y1, 788.0)
		}
		if set_nav != nil {
			sdc_expect_near(t, "settings_nav.x0", set_nav.rect.x0, 220.0)
			sdc_expect_near(t, "settings_nav.x1", set_nav.rect.x1, 432.0)
			sdc_expect_near(t, "settings_nav.y0", set_nav.rect.y0, 112.0)
			sdc_expect_near(t, "settings_nav.y1", set_nav.rect.y1, 788.0)
		}

		// 8. Account modal & nav (`AccountPreferences.dc.html` & `AccountNav.dc.html`: 1000x676 at 220,112; nav width 212)
		pi_odin_view_page_message(v, string_to_str(`{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"}`))
		_ = pi_odin_view_frame(v, 1.35)
		acc_dlg := sdc_find_box(v, "###UI__AccountModal")
		acc_nav := sdc_find_box(v, "##acc_nav")
		testing.expect(t, acc_dlg != nil && acc_nav != nil)
		if acc_dlg != nil {
			sdc_expect_near(t, "account.x0", acc_dlg.rect.x0, 220.0)
			sdc_expect_near(t, "account.y0", acc_dlg.rect.y0, 112.0)
			sdc_expect_near(t, "account.x1", acc_dlg.rect.x1, 1220.0)
			sdc_expect_near(t, "account.y1", acc_dlg.rect.y1, 788.0)
		}
		if acc_nav != nil {
			sdc_expect_near(t, "account_nav.x0", acc_nav.rect.x0, 220.0)
			sdc_expect_near(t, "account_nav.x1", acc_nav.rect.x1, 432.0)
			sdc_expect_near(t, "account_nav.y0", acc_nav.rect.y0, 112.0)
			sdc_expect_near(t, "account_nav.y1", acc_nav.rect.y1, 788.0)
		}
	}
}
