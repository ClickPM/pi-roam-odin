package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 7: Collaborative Content Views & 6-Tab Session Info Debugger
// - Markdown Document (Read/Edit mode toggle, collaborator avatars, gold anchored highlight spans,
//   clean table, and right-side inline comment sidebar with "Send to agent" primary CTA)
// - Canvas Board (toolbar + dotted grid + flowchart nodes, arrows, strokes & live collaborator cursors)
// - HTML Widget Sandbox View (version stepper, Sandbox pill, native frame-budget horizontal bars,
//   and one-click "在经典模式中交互" CTA)
// - 6-Tab Session Info Debugger (`Overview`, `Trace` Gantt bars, `Prompt`, `Context` stacked bar,
//   `Tasks`, `Data`)

// ============================================================================
// 7A. Collaborative Markdown Document + Anchored Inline Comments
// ============================================================================

build_markdown_pane :: proc(sh: ^Shell, now_s: f64) {
	// Header (`36dp`): Title, Saved pill, Collaborator Avatars, Read/Edit segmented toggle
	hdr := ui_make_box_s(&sh.ui, "##md_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 10.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	ic := ui_make_box_s(&sh.ui, "##md_ic", {.No_Touchy})
	ic.icon = .File_Text; ic.icon_size = 14.0; ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(15.0), ui_px(15.0)}

	tl := ui_make_box_s(&sh.ui, "##md_tl", {.Draw_Text, .No_Touchy})
	tl.text = "Glass spec.md"
	tl.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	tl.style.font = {size_dp = 11.5, weight = 600}
	tl.style.text_color = sh.theme.text_color

	sv := ui_make_box_s(&sh.ui, "##md_sv", {.Draw_Text, .No_Touchy})
	sv.text = "已保存"
	sv.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	sv.style.font = {size_dp = 10.0}
	sv.style.text_color = sh.theme.text_muted_color

	sp := ui_make_box_s(&sh.ui, "##md_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// Online collaborator avatars
	_ = ui_avatar(&sh.ui, "##md_av1", "C", PI_SKY, 20.0)
	_ = ui_avatar(&sh.ui, "##md_av2", "L", PI_CORAL, 20.0)
	_ = ui_avatar(&sh.ui, "##md_av3", "M", PI_GOLD, 20.0)

	// Read / Edit toggle
	seg := ui_make_box_s(&sh.ui, "##md_seg", {.Draw_Background})
	seg.style.size = {ui_children_sum(1.0), ui_px(24.0, 1.0)}
	seg.style.direction = .X
	seg.style.align = {.Start, .Center}
	seg.style.padding = {2.0, 2.0, 2.0, 2.0}
	seg.style.gap = 2.0
	seg.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	seg.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.06)
	ui_push_parent(&sh.ui, seg)
	for lbl, i in ([2]string{"Read", "Edit"}) {
		on := (i == 1) == sh.md_edit_mode
		b := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##md_m_%d", i)
		b.text = lbl
		b.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
		b.style.padding = {8.0, 0, 8.0, 0}
		b.style.border_radius = {4.0, 4.0, 4.0, 4.0}
		b.style.font = {size_dp = 10.0}
		b.style.text_align = .Center
		b.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, b)
		b.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.14) : Color{}
		b.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.md_edit_mode = i == 1
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##md_div", true, true)

	// Body: Left Formatted Document + Right Inline Comment Sidebar
	body := ui_make_box_s(&sh.ui, "##md_body", {})
	body.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	body.style.direction = .X
	ui_push_parent(&sh.ui, body)

	// Left Document Scroll Area
	_ = ui_scroll_begin(&sh.ui, "##md_doc_scroll", {26.0, 20.0, 20.0, 28.0}, 10.0)

	h1 := ui_make_box_s(&sh.ui, "##md_h1", {.Draw_Text, .No_Touchy})
	h1.text = "Glass spec · 毛玻璃与子菜单规范"
	h1.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
	h1.style.font = {size_dp = 19.0, weight = 600}
	h1.style.text_color = sh.theme.text_color

	p1 := ui_make_box_s(&sh.ui, "##md_p1", {.Draw_Text, .Text_Wrap, .No_Touchy})
	p1.text = "浮层统一使用 σ = 8 dp 全分辨率实时高斯模糊，叠加 60% 基底色和 1 px 内描边 + 顶部 1 px 镜面高光；亮色主题自动触发 Rec.709 backdrop_lift = 0.40 感知提亮。"
	p1.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	p1.style.font = {size_dp = 12.5}
	p1.style.text_color = sh.theme.foreground

	// Anchored Highlight Callout Snippet (`60% 基底色`)
	anch := ui_make_box_s(&sh.ui, "##md_anch", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .No_Touchy})
	anch.text = "“密集表单（设置中心）使用 max(bg_opacity, 0.80) 以保障长篇表单阅读零疲劳。”"
	anch.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	anch.style.padding = {10.0, 7.0, 10.0, 7.0}
	anch.style.border_radius = {5.0, 5.0, 5.0, 5.0}
	anch.style.background_color = color_with_alpha(PI_GOLD, sh.theme.is_dark ? 0.16 : 0.22)
	anch.style.border_color = color_with_alpha(PI_GOLD, 0.55)
	anch.style.font = {size_dp = 11.5}
	anch.style.text_color = sh.theme.text_color

	h2 := ui_make_box_s(&sh.ui, "##md_h2", {.Draw_Text, .No_Touchy})
	h2.text = "子菜单切换与安全三角"
	h2.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
	h2.style.font = {size_dp = 14.5, weight = 600}
	h2.style.text_color = sh.theme.text_color

	bullets := [?]string{
		"• 指针留在同一子菜单内时，浮层保持完全静止",
		"• 切换至兄弟项时，以 (level, items_id) 触发 100 ms 0.95 → 1.0 微缩放入场",
		"• 指针朝子菜单斜移时锁定父项（8 dp 容差），静止满 200 ms 后由 wakeup 定时切换",
	}
	for bl, bi in bullets {
		b := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##md_bl_%d", bi)
		b.text = bl
		b.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		b.style.padding = {6.0, 0, 0, 0}
		b.style.font = {size_dp = 12.0}
		b.style.text_color = sh.theme.foreground
	}

	h3 := ui_make_box_s(&sh.ui, "##md_h3", {.Draw_Text, .No_Touchy})
	h3.text = "浮层参数速查表"
	h3.style.size = {ui_pct(1.0, 0.0), ui_px(24.0)}
	h3.style.font = {size_dp = 14.5, weight = 600}
	h3.style.text_color = sh.theme.text_color

	trows := [?][3]string{
		{"浮层组件", "不透明度", "圆角 / 层级"},
		{"右键菜单 & 子菜单", "60%", "6 dp · layer 1008"},
		{"⌘K 命令面板", "60%", "10 dp · layer 1002"},
		{"设置中心对话框", "80%", "10 dp · layer 1003"},
	}
	for tr, ti in trows {
		r := ui_make_box_f(&sh.ui, {}, "##md_tr_%d", ti)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
		r.style.direction = .X
		r.style.align = {.Start, .Center}
		ui_push_parent(&sh.ui, r)
		for ci in 0 ..< 3 {
			cell := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##md_tc_%d_%d", ti, ci)
			cell.text = tr[ci]
			cell_w := ci == 0 ? ui_grow(1.15, 0.0) : (ci == 1 ? ui_px(62.0, 1.0) : ui_grow(1.35, 0.0))
			cell.style.size = {cell_w, ui_px(22.0)}
			cell.style.font = {size_dp = (ti == 0 || ci > 0) ? 10.5 : 11.5, is_mono = ci > 0 && ti > 0, weight = ti == 0 ? 600 : 400}
			cell.style.text_color = ti == 0 ? sh.theme.text_muted_color : sh.theme.foreground
		}
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##md_td_%d", ti), true, true)
	}

	ui_scroll_end(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##md_vdiv", false, true)

	// Right Inline Comment Sidebar (`248dp`)
	cside := ui_make_box_s(&sh.ui, "##md_cside", {.Clip, .Scroll_Y})
	cside.style.size = {ui_px(248.0, 1.0), ui_pct(1.0, 0.0)}
	cside.style.direction = .Y
	cside.style.padding = {12.0, 14.0, 12.0, 14.0}
	cside.style.gap = 10.0
	ui_push_parent(&sh.ui, cside)

	chdr := ui_make_box_s(&sh.ui, "##md_chdr", {})
	chdr.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
	chdr.style.direction = .X
	chdr.style.align = {.Start, .Center}
	ui_push_parent(&sh.ui, chdr)
	ct := ui_make_box_s(&sh.ui, "##md_ct", {.Draw_Text, .No_Touchy})
	ct.text = "2 comments"
	ct.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
	ct.style.font = {size_dp = 11.0, weight = 600}
	ct.style.text_color = sh.theme.text_color
	ssig := ui_button(&sh.ui, &sh.theme, "##md_send_agent", "发送给智能体", .Send, .Primary, .Small)
	if ssig.clicked {
		shell_show_toast(sh, "已将 2 条行内评论发送给智能体 / Sent to agent", now_s)
	}
	ui_pop_parent(&sh.ui)

	Comment_Sample :: struct { who, init, at, quote, body: string, av: Color, hot: bool }
	cmts := [?]Comment_Sample{
		{"Lin", "L", "14:05", "60% 基底色", "密集表单使用 80%，已在高亮段落中写明例外，建议同步到协议文档。", PI_CORAL, true},
		{"Click", "C", "14:11", "200 ms", "用户实测 250 ms 偏慢，200 ms 配合硬件 wakeup 手感最佳。", PI_SKY, false},
	}
	for cm, ci in cmts {
		card := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border}, "##md_cmt_%d", ci)
		card.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
		card.style.direction = .Y
		card.style.padding = {10.0, 9.0, 10.0, 9.0}
		card.style.gap = 5.0
		card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		card.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.03)
		card.style.border_color = cm.hot ? PI_GOLD : sh.theme.hairline_color
		card.style.border_width = 1.0
		ui_push_parent(&sh.ui, card)

		mr := ui_make_box_f(&sh.ui, {}, "##md_cmr_%d", ci)
		mr.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
		mr.style.direction = .X
		mr.style.align = {.Start, .Center}
		mr.style.gap = 6.0
		ui_push_parent(&sh.ui, mr)
		_ = ui_avatar(&sh.ui, fmt.tprintf("##md_cav_%d", ci), cm.init, cm.av, 18.0)
		nm := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##md_cnm_%d", ci)
		nm.text = cm.who
		nm.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
		nm.style.font = {size_dp = 10.5, weight = 600}
		nm.style.text_color = sh.theme.text_color
		at := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##md_cat_%d", ci)
		at.text = cm.at
		at.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
		at.style.font = {size_dp = 9.5}
		at.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)

		qt := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##md_cqt_%d", ci)
		qt.text = ui_frame_string(&sh.ui, fmt.tprintf("“%s”", cm.quote))
		qt.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
		qt.style.font = {size_dp = 9.5}
		qt.style.text_color = PI_GOLD

		bd := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Wrap, .No_Touchy}, "##md_cbd_%d", ci)
		bd.text = cm.body
		bd.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		bd.style.font = {size_dp = 10.5}
		bd.style.text_color = sh.theme.foreground
		ui_pop_parent(&sh.ui)
	}

	ui_pop_parent(&sh.ui) // cside
	ui_pop_parent(&sh.ui) // body
}

// ============================================================================
// 7B. Canvas Board (Dotted Grid + Flowchart + Vector Strokes + Live Cursors)
// ============================================================================

Canvas_Draw_Data :: struct {
	theme: ^Theme,
}

@(private)
canvas_board_custom_draw :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List) {
	_ = ctx
	d := (^Canvas_Draw_Data)(box.custom_user)
	if d == nil || d.theme == nil do return
	r := box.draw_rect
	clip := rect_intersect(box.scissor_rect, r)
	if rect_is_empty(clip) do return

	// 1. Subtle 24dp dotted grid
	dot_col := color_with_alpha(d.theme.overlay_tint_color, 0.16)
	for y := r.y0 + 18.0; y < r.y1; y += 24.0 {
		for x := r.x0 + 18.0; x < r.x1; x += 24.0 {
			dl_push_rect(dl, Rect{x - 0.8, y - 0.8, x + 0.8, y + 0.8}, dot_col, 0.8, clip)
		}
	}

	// 2. Flowchart Diagram Nodes
	ox := r.x0 + 36.0
	oy := r.y0 + 36.0
	Node :: struct { x, y, w, h: f32, col: Color, t, s: string }
	nodes := [?]Node{
		{0,   20,  160, 62, PI_SKY,   "悬停父项", "aim = 指针位置"},
		{210, 20,  175, 62, PI_SKY,   "移到兄弟项", "命中测试"},
		{210, 140, 175, 62, PI_GOLD,  "在安全三角内？", "顶点后移 8 dp"},
		{430, 95,  170, 62, PI_AQUA,  "保持父项", "静止满 200 ms 切换"},
		{430, 195, 170, 62, PI_CORAL, "立即切换", "0 ms 无迟滞"},
		{210, 265, 175, 62, d.theme.accent_color, "新实例键", "(level, items_id)"},
	}

	// Connecting arrows
	ac := d.theme.text_muted_color
	dl_push_stroke_segment(dl, {ox + 160, oy + 51}, {ox + 210, oy + 51}, 1.5, ac, clip)
	dl_push_stroke_segment(dl, {ox + 297, oy + 82}, {ox + 297, oy + 140}, 1.5, ac, clip)
	dl_push_stroke_segment(dl, {ox + 385, oy + 162}, {ox + 430, oy + 126}, 1.5, ac, clip)
	dl_push_stroke_segment(dl, {ox + 385, oy + 182}, {ox + 430, oy + 224}, 1.5, ac, clip)
	dl_push_stroke_segment(dl, {ox + 430, oy + 240}, {ox + 385, oy + 288}, 1.5, ac, clip)

	for nd in nodes {
		nr := Rect{ox + nd.x, oy + nd.y, ox + nd.x + nd.w, oy + nd.y + nd.h}
		dl_push_rect(dl, nr, color_lerp(d.theme.background, nd.col, 0.14), 6.0, clip)
		dl_push_border(dl, nr, nd.col, 6.0, 1.5, clip)
		dl_push_text(dl, nr.x0 + 12.0, nr.y0 + 12.0, nd.t, 12.5, d.theme.text_color, false, clip, true)
		dl_push_text(dl, nr.x0 + 12.0, nr.y0 + 34.0, nd.s, 10.5, d.theme.text_muted_color, false, clip)
	}

	// 3. Hand-drawn vector highlight stroke + annotation
	dl_push_text(dl, ox + 12.0, oy + 282.0, "100 ms  0.95 → 1.0", 13.0, PI_GOLD, false, clip, true)
	pts := [5]Vec2{{ox + 10, oy + 306}, {ox + 50, oy + 302}, {ox + 95, oy + 309}, {ox + 138, oy + 303}, {ox + 170, oy + 307}}
	for i in 0 ..< 4 {
		dl_push_stroke_segment(dl, pts[i], pts[i + 1], 2.5, PI_GOLD, clip)
	}

	// 4. Live Collaborator Cursor Badges (`Lin`, `Mika`)
	Curs :: struct { x, y: f32, name: string, col: Color }
	cursors := [?]Curs{{ox + 172, oy + 150, "Lin", PI_CORAL}, {ox + 490, oy + 282, "Mika", PI_GOLD}}
	for cur in cursors {
		dl_push_rect(dl, Rect{cur.x - 3, cur.y - 3, cur.x + 5, cur.y + 5}, cur.col, 2.0, clip)
		badge := Rect{cur.x + 8, cur.y + 6, cur.x + 48, cur.y + 24}
		dl_push_rect(dl, badge, cur.col, 4.0, clip)
		dl_push_text(dl, badge.x0 + 7, badge.y0 + 3, cur.name, 10.0, Color{0.04, 0.06, 0.10, 1.0}, false, clip, true)
	}
}

build_canvas_pane :: proc(sh: ^Shell, now_s: f64) {
	// Top Toolbar (`42dp`)
	bar := ui_make_box_s(&sh.ui, "##cv_bar", {})
	bar.style.size = {ui_pct(1.0, 0.0), ui_px(42.0, 1.0)}
	bar.style.direction = .X
	bar.style.align = {.Start, .Center}
	bar.style.padding = {10.0, 0, 10.0, 0}
	bar.style.gap = 5.0
	ui_push_parent(&sh.ui, bar)

	_ = ui_icon_button(&sh.ui, &sh.theme, "##cv_pen", .Pencil, "Pen (P)", 28.0, true)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##cv_txt", .Type, "Text (T)", 28.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##cv_ers", .Eraser, "Eraser (E)", 28.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##cv_undo", .Undo, "Undo", 28.0)
	_ = ui_icon_button(&sh.ui, &sh.theme, "##cv_redo", .Redo, "Redo", 28.0)

	// Ink Color Swatches
	inks := [?]Color{sh.theme.text_color, PI_CORAL, PI_GOLD, sh.theme.status_green, PI_SKY, sh.theme.accent_color}
	for c, i in inks {
		sw := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##cv_ink_%d", i)
		sw.style.size = {ui_px(18.0), ui_px(18.0)}
		sw.style.border_radius = {9.0, 9.0, 9.0, 9.0}
		sw.style.background_color = c
		sw.style.border_color = i == 4 ? sh.theme.accent_color : sh.theme.divider_color
		sw.style.border_width = i == 4 ? 2.0 : 1.0
	}

	sp := ui_make_box_s(&sh.ui, "##cv_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	_ = ui_avatar(&sh.ui, "##cv_av1", "C", PI_SKY, 20.0)
	_ = ui_avatar(&sh.ui, "##cv_av2", "L", PI_CORAL, 20.0)
	_ = ui_avatar(&sh.ui, "##cv_av3", "M", PI_GOLD, 20.0)
	ssig := ui_button(&sh.ui, &sh.theme, "##cv_send", "Send to agent", .Send, .Secondary, .Small)
	if ssig.clicked do shell_show_toast(sh, "已发送 6 个白板节点给智能体", now_s)
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##cv_div", true, true)

	// Dotted Grid Vector Canvas Area
	sh.canvas_draw = Canvas_Draw_Data{theme = &sh.theme}
	cv := ui_make_box_s(&sh.ui, "##cv_surf", {.Clip})
	cv.style.size = {ui_pct(1.0, 0.0), ui_grow(1.0, 0.0)}
	cv.custom_draw = canvas_board_custom_draw
	cv.custom_user = &sh.canvas_draw
}

// ============================================================================
// 7C. HTML Widget Sandbox View (Version Stepper + Native Frame-Budget Chart)
// ============================================================================

build_widget_pane :: proc(sh: ^Shell, now_s: f64) {
	hdr := ui_make_box_s(&sh.ui, "##wg_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(36.0, 1.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.padding = {12.0, 0, 10.0, 0}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)

	ic := ui_make_box_s(&sh.ui, "##wg_ic", {.No_Touchy})
	ic.icon = .App_Window; ic.icon_size = 14.0; ic.icon_color = sh.theme.accent_color
	ic.style.size = {ui_px(15.0), ui_px(15.0)}
	t := ui_make_box_s(&sh.ui, "##wg_t", {.Draw_Text, .No_Touchy})
	t.text = "Frame budget"
	t.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	t.style.font = {size_dp = 11.5, weight = 600}
	t.style.text_color = sh.theme.text_color

	sp := ui_make_box_s(&sh.ui, "##wg_sp", {.No_Touchy})
	sp.style.size = {ui_grow(1.0, 0.0), ui_px(1.0)}

	// Version Stepper (`‹ Version 4 ›`)
	vp := ui_icon_button(&sh.ui, &sh.theme, "##wg_vp", .Chevron_Left, "Previous version", 22.0)
	if vp.clicked && sh.widget_version > 1 { sh.widget_version -= 1; sh.effects.dirty = true }
	vl := ui_make_box_s(&sh.ui, "##wg_vl", {.Draw_Text, .No_Touchy})
	vl.text = ui_frame_string(&sh.ui, fmt.tprintf("Version %d", sh.widget_version))
	vl.style.size = {ui_text_sz(4.0, 1.0), ui_px(20.0)}
	vl.style.font = {size_dp = 10.5}
	vl.style.text_color = sh.theme.text_color
	vn := ui_icon_button(&sh.ui, &sh.theme, "##wg_vn", .Chevron_Right, "Next version", 22.0)
	if vn.clicked && sh.widget_version < 4 { sh.widget_version += 1; sh.effects.dirty = true }

	_ = ui_pill_badge(&sh.ui, &sh.theme, "##wg_sb", "Sandbox", .Neutral)
	cl_sig := ui_button(&sh.ui, &sh.theme, "##wg_classic", "在经典模式中交互", .Globe, .Primary, .Small)
	if cl_sig.clicked {
		emit_page_msg(sh, proto.build_page_toggle())
	}
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##wg_div", true, true)

	_ = ui_scroll_begin(&sh.ui, "##wg_scroll", {28.0, 28.0, 28.0, 28.0}, 12.0)
	h := ui_make_box_s(&sh.ui, "##wg_h2", {.Draw_Text, .No_Touchy})
	h.text = "3 层毛玻璃浮层占用 9.6% 帧预算"
	h.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
	h.style.font = {size_dp = 19.0, weight = 600}
	h.style.text_color = sh.theme.text_color

	sub := ui_make_box_s(&sh.ui, "##wg_sub", {.Draw_Text, .No_Touchy})
	sub.text = "4K @2x，每帧 8.33 ms (120 Hz) · 全分辨率局部 Scissor 裁剪"
	sub.style.size = {ui_pct(1.0, 0.0), ui_px(20.0)}
	sub.style.font = {size_dp = 11.5}
	sub.style.text_color = sh.theme.text_muted_color

	Pass_Bar :: struct { name: string, ms: f32, col: Color }
	bars := [?]Pass_Bar{
		{"Capture + h-blur", 0.18, PI_SKY},
		{"v-blur + SDF clip", 0.21, PI_AQUA},
		{"Tint + border sheen", 0.03, PI_GOLD},
		{"2x Text + icons", 0.38, PI_CORAL},
	}
	for b, bi in bars {
		r := ui_make_box_f(&sh.ui, {}, "##wg_br_%d", bi)
		r.style.size = {ui_pct(1.0, 0.0), ui_px(32.0)}
		r.style.direction = .X
		r.style.align = {.Start, .Center}
		r.style.gap = 12.0
		ui_push_parent(&sh.ui, r)

		n := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##wg_bn_%d", bi)
		n.text = b.name
		n.style.size = {ui_px(140.0), ui_px(20.0)}
		n.style.font = {size_dp = 11.5}
		n.style.text_color = sh.theme.foreground

		trk := ui_make_box_f(&sh.ui, {.Draw_Background, .Clip}, "##wg_bt_%d", bi)
		trk.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
		trk.style.border_radius = {3.0, 3.0, 3.0, 3.0}
		trk.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.07)
		ui_push_parent(&sh.ui, trk)
		fill := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##wg_bf_%d", bi)
		fill.style.size = {ui_pct(clamp(b.ms / 0.50, 0.04, 1.0), 0.0), ui_pct(1.0, 0.0)}
		fill.style.border_radius = {3.0, 3.0, 3.0, 3.0}
		fill.style.background_color = b.col
		ui_pop_parent(&sh.ui)

		v := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##wg_bv_%d", bi)
		v.text = ui_frame_string(&sh.ui, fmt.tprintf("%.2f ms", b.ms))
		v.style.size = {ui_px(64.0), ui_px(20.0)}
		v.style.font = {size_dp = 11.0, is_mono = true}
		v.style.text_color = sh.theme.text_color
		v.style.text_align = .Center_Right
		ui_pop_parent(&sh.ui)
	}

	_ = ui_divider(&sh.ui, &sh.theme, "##wg_tdiv", true, false)
	tot := ui_make_box_s(&sh.ui, "##wg_tot", {})
	tot.style.size = {ui_pct(1.0, 0.0), ui_px(30.0)}
	tot.style.direction = .X
	tot.style.align = {.Start, .Center}
	ui_push_parent(&sh.ui, tot)
	tl := ui_make_box_s(&sh.ui, "##wg_tot_l", {.Draw_Text, .No_Touchy})
	tl.text = "合计 Total"
	tl.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	tl.style.font = {size_dp = 12.0, weight = 600}
	tl.style.text_color = sh.theme.text_color
	tv := ui_make_box_s(&sh.ui, "##wg_tot_v", {.Draw_Text, .No_Touchy})
	tv.text = "0.80 ms / 8.33 ms"
	tv.style.size = {ui_text_sz(0, 1.0), ui_px(22.0)}
	tv.style.font = {size_dp = 12.0, is_mono = true, weight = 600}
	tv.style.text_color = sh.theme.status_green
	ui_pop_parent(&sh.ui)

	send_b := ui_button(&sh.ui, &sh.theme, "##wg_send", "把结果发给 Pi", .Send, .Primary, .Default)
	if send_b.clicked do shell_show_toast(sh, "已发送到当前会话", now_s)
	ui_scroll_end(&sh.ui)
}

// ============================================================================
// 7D. 6-Tab Session Info Debugger (`Overview | Trace | Prompt | Context | Tasks | Data`)
// ============================================================================

build_session_info_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// 6-Tab Underline Header (`38dp`)
	tabs := ui_make_box_s(&sh.ui, "##info_tabs", {})
	tabs.style.size = {ui_pct(1.0, 0.0), ui_px(38.0, 1.0)}
	tabs.style.direction = .X
	tabs.style.align = {.Start, .Center}
	tabs.style.padding = {12.0, 0, 10.0, 0}
	tabs.style.gap = 14.0
	ui_push_parent(&sh.ui, tabs)

	names := [6]string{"Overview", "Trace", "Prompt", "Context", "Tasks", "Data"}
	for nm, i in names {
		on := sh.session_info_tab == i
		tb := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable}, "##sit_%d", i)
		tb.style.size = {ui_children_sum(1.0), ui_px(38.0, 1.0)}
		tb.style.direction = .Y
		tb.style.align = {.Center, .End}
		tb.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, tb)
		if s.clicked {
			sh.session_info_tab = i
			sh.effects.dirty = true
		}
		ui_push_parent(&sh.ui, tb)
		l := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##sitl_%d", i)
		l.text = nm
		l.style.size = {ui_text_sz(2.0, 1.0), ui_px(34.0)}
		l.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
		l.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##sitb_%d", i)
		bar.style.size = {ui_pct(1.0, 0.0), ui_px(2.0)}
		bar.style.background_color = on ? sh.theme.accent_color : Color{}
		ui_pop_parent(&sh.ui)
	}
	ui_pop_parent(&sh.ui)

	_ = ui_divider(&sh.ui, &sh.theme, "##info_div", true, true)

	_ = ui_scroll_begin(&sh.ui, "##info_scroll", {18.0, 14.0, 18.0, 24.0}, 10.0)

	switch sh.session_info_tab {
	case 0: // Overview
		build_info_kv_group(sh, "SESSION", {
			{"Session id", len(store.active_session_id) > 0 ? store.active_session_id : "ses_01k9f2r7"},
			{"Model", sh.selected_model},
			{"Thinking", sh.selected_thinking},
			{"Working dir", "~/Projects/pi-roam-odin"},
			{"Branch", "feat/p3-odin-7boards"},
		})
		build_info_kv_group(sh, "USAGE & COST", {
			{"Tokens used", "124K / 200K (62%)"},
			{"Cache hit rate", "91%"},
			{"Estimated cost", "$0.42"},
		})

	case 1: // Trace (Latency Gantt Bars + Inspector Card!)
		// Time axis header (proportionally aligned 4-tick row matching Gantt track, `M-23`)
		ax := ui_make_box_s(&sh.ui, "##tr_ax", {})
		ax.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
		ax.style.direction = .X
		ax.style.padding = {6.0, 0, 6.0, 0}
		ax.style.gap = 10.0
		ui_push_parent(&sh.ui, ax)
		a0 := ui_make_box_s(&sh.ui, "##tr_a0", {.Draw_Text, .No_Touchy})
		a0.text = "14:31:48 起"
		a0.style.size = {ui_px(150.0, 1.0), ui_px(16.0)}
		a0.style.font = {size_dp = 9.5}
		a0.style.text_color = sh.theme.text_muted_color

		ticks := ui_make_box_s(&sh.ui, "##tr_ticks", {.No_Touchy})
		ticks.style.size = {ui_grow(1.0, 0.0), ui_px(16.0)}
		ticks.style.direction = .X
		ticks.style.align = {.Space_Between, .Center}
		ui_push_parent(&sh.ui, ticks)
		for tl_str, ti in ([4]string{"0 s", "4 s", "8 s", "12 s"}) {
			tk := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##tr_tk_lbl_%d", ti)
			tk.text = tl_str
			tk.style.size = {ui_text_sz(0, 1.0), ui_px(16.0)}
			tk.style.font = {size_dp = 9.5, is_mono = true}
			tk.style.text_color = sh.theme.text_muted_color
			tk.style.text_align = ti == 3 ? .Center_Right : .Center_Left
		}
		ui_pop_parent(&sh.ui)

		// Align right margin with duration column (`48dp`)
		asp := ui_make_box_s(&sh.ui, "##tr_asp", {.No_Touchy})
		asp.style.size = {ui_px(48.0, 1.0), ui_px(16.0)}
		ui_pop_parent(&sh.ui)

		Span :: struct { name: string, ic: Icon_Kind, start, dur: f32, col: Color, detail: string }
		spans := [?]Span{
			{"Turn 7", .Activity, 0.0, 12.4, sh.theme.text_muted_color, "3 次模型调用 · 3 次工具调用 · 1 个子智能体"},
			{"claude-opus-5-5", .Cpu, 0.0, 4.1, sh.theme.accent_color, "Input 112.4K (cache 104.1K), Output 1.9K"},
			{"Read menu.odin", .File_Text, 4.1, 0.3, PI_AQUA, "Lines 212–318, 3.1 KB"},
			{"Edit menu.odin", .Pencil, 4.4, 0.25, PI_AQUA, "2 replacements, +14 −5"},
			{"claude-opus-5-5", .Cpu, 4.65, 3.0, sh.theme.accent_color, "Input 119.7K (cache 112.4K), Output 0.8K"},
			{"Bash odin test", .Terminal, 7.65, 1.8, PI_GOLD, "Exit 0 · Finished 12 tests in 1.8s"},
			{"blur-bench", .Bot, 7.65, 4.75, PI_CORAL, "Subagent · 2880×1800 @2x p50 0.14ms"},
		}
		for sp, si in spans {
			on := si == 5
			row := ui_make_box_f(&sh.ui, {.Draw_Background}, "##tr_sp_%d", si)
			row.style.size = {ui_pct(1.0, 0.0), ui_px(26.0, 1.0)}
			row.style.direction = .X
			row.style.align = {.Start, .Center}
			row.style.padding = {6.0, 0, 6.0, 0}
			row.style.gap = 10.0
			row.style.border_radius = {4.0, 4.0, 4.0, 4.0}
			row.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.08) : Color{}
			ui_push_parent(&sh.ui, row)

			nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##tr_nm_%d", si)
			nm.icon = sp.ic; nm.icon_size = 12.5; nm.icon_color = sp.col
			nm.text = sp.name
			nm.style.size = {ui_px(150.0, 1.0), ui_px(20.0)}
			nm.style.padding = {si > 0 ? 10.0 : 0.0, 0, 0, 0}
			nm.style.font = {size_dp = 10.5, weight = si == 0 ? 600 : 400}
			nm.style.text_color = sh.theme.text_color

			// Proportional Gantt track (`start` spacer + `dur` bar)
			trk := ui_make_box_f(&sh.ui, {.Clip}, "##tr_tk_%d", si)
			trk.style.size = {ui_grow(1.0, 0.0), ui_px(10.0)}
			trk.style.direction = .X
			ui_push_parent(&sh.ui, trk)
			if sp.start > 0.01 {
				pre := ui_make_box_f(&sh.ui, {.No_Touchy}, "##tr_pre_%d", si)
				pre.style.size = {ui_pct(clamp(sp.start / 12.4, 0.0, 0.95), 0.0), ui_px(10.0)}
			}
			bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##tr_bar_%d", si)
			bar.style.size = {ui_pct(clamp(sp.dur / 12.4, 0.03, 1.0), 0.0), ui_px(10.0)}
			bar.style.border_radius = {2.5, 2.5, 2.5, 2.5}
			bar.style.background_color = sp.col
			ui_pop_parent(&sh.ui)

			du := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##tr_du_%d", si)
			du.text = ui_frame_string(&sh.ui, sp.dur < 1.0 ? fmt.tprintf("%.0f ms", sp.dur * 1000.0) : fmt.tprintf("%.1f s", sp.dur))
			du.style.size = {ui_px(48.0), ui_px(18.0)}
			du.style.font = {size_dp = 10.0, is_mono = true}
			du.style.text_color = sh.theme.text_muted_color
			du.style.text_align = .Center_Right
			ui_pop_parent(&sh.ui)
		}

		// Selected Span Inspector Card + Token Usage Stacked Summary Bar
		insp := ui_make_box_s(&sh.ui, "##tr_insp", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .No_Touchy})
		insp.text = "Bash odin test · +7.65 s · 1.8 s\nExit 0 — Finished 12 tests in 1.8s (0 memory leaks). All DX12 glass shaders validated."
		insp.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		insp.style.padding = {12.0, 9.0, 12.0, 9.0}
		insp.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		insp.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.045)
		insp.style.border_color = sh.theme.hairline_color
		insp.style.font = {size_dp = 11.0, is_mono = true}
		insp.style.text_color = sh.theme.foreground

		// Compact Context Stacked Bar below trace
		build_context_stacked_bar(sh)

	case 2: // Prompt
		pbox := ui_make_box_s(&sh.ui, "##inf_pr", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .No_Touchy})
		pbox.text = "Base (5.2K tokens)\nYou are Pi, a coding agent working in a shared session.\n\nAGENTS.md (1.1K tokens)\n- Zero-Fork vendor/pi\n- Glass-Odin v1.0 .Capture -> Scrim/Shadow -> .Draw"
		pbox.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
		pbox.style.padding = {12.0, 10.0, 12.0, 10.0}
		pbox.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		pbox.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.04)
		pbox.style.border_color = sh.theme.hairline_color
		pbox.style.font = {size_dp = 11.0, is_mono = true}
		pbox.style.text_color = sh.theme.foreground

	case 3: // Context
		build_context_stacked_bar(sh)
		csig := ui_button(&sh.ui, &sh.theme, "##inf_compact", "Compact now", .Layers, .Secondary, .Default)
		if csig.clicked do shell_show_toast(sh, "Compacting context…", now_s)

	case 4: // Tasks
		build_info_kv_group(sh, "LIVE TASKS · 4", {
			{"run.turn (main)", "Running · 第 7 回合流式输出"},
			{"agent.run (blur-bench)", "Running · visual_review --frames 12"},
			{"agent.run (diff-reviewer)", "Running · 核对安全三角边界条件"},
			{"ask.wait (main)", "Waiting · Inbox 审批迁移步骤 3/5"},
		})

	case 5: // Data
		build_info_kv_group(sh, "WORKSPACE DATA STORES", {
			{"Conversation · main", "75 entries · 412 KB"},
			{"Conversation · blur-bench", "18 entries · 61 KB"},
			{"Documents · glass-spec", "1 doc · 6 KB"},
			{"Documents · menu-flow", "13 nodes · 9 KB"},
		})
	}

	ui_scroll_end(&sh.ui)
}

@(private)
build_context_stacked_bar :: proc(sh: ^Shell) {
	hdr := ui_make_box_s(&sh.ui, "##ctx_bh", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.gap = 8.0
	ui_push_parent(&sh.ui, hdr)
	b1 := ui_make_box_s(&sh.ui, "##ctx_b1", {.Draw_Text, .No_Touchy})
	b1.text = "Context · 124K / 200K (62%)"
	b1.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
	b1.style.font = {size_dp = 11.5, weight = 600}
	b1.style.text_color = sh.theme.text_color
	b2 := ui_make_box_s(&sh.ui, "##ctx_b2", {.Draw_Text, .No_Touchy})
	b2.text = "Cache 91% · $0.42"
	b2.style.size = {ui_text_sz(0, 1.0), ui_px(20.0)}
	b2.style.font = {size_dp = 10.5}
	b2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	stk := ui_make_box_s(&sh.ui, "##ctx_stk", {.Draw_Background, .Clip})
	stk.style.size = {ui_pct(1.0, 0.0), ui_px(10.0)}
	stk.style.direction = .X
	stk.style.gap = 1.0
	stk.style.border_radius = {3.0, 3.0, 3.0, 3.0}
	stk.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10)
	ui_push_parent(&sh.ui, stk)
	parts := [?]struct{ pct: f32, col: Color }{
		{0.305, sh.theme.accent_color},
		{0.115, PI_AQUA},
		{0.110, PI_GOLD},
		{0.090, PI_CORAL},
	}
	for pt, i in parts {
		bar := ui_make_box_f(&sh.ui, {.Draw_Background, .No_Touchy}, "##ctx_sp_%d", i)
		bar.style.size = {ui_pct(pt.pct, 0.0), ui_pct(1.0, 0.0)}
		bar.style.background_color = pt.col
	}
	ui_pop_parent(&sh.ui)
}

@(private)
build_info_kv_group :: proc(sh: ^Shell, heading: string, pairs: [][2]string) {
	_ = ui_section_heading(&sh.ui, &sh.theme, fmt.tprintf("##ikvg_%s", heading), heading)
	for p, i in pairs {
		row := ui_make_box_f(&sh.ui, {}, "##ikv_%s_%d", heading, i)
		row.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		ui_push_parent(&sh.ui, row)
		k := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##ikvk_%s_%d", heading, i)
		k.text = ui_frame_string(&sh.ui, p[0])
		k.style.size = {ui_px(160.0), ui_px(20.0)}
		k.style.font = {size_dp = 11.0}
		k.style.text_color = sh.theme.text_muted_color
		v := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##ikvv_%s_%d", heading, i)
		v.text = ui_frame_string(&sh.ui, p[1])
		v.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		v.style.font = {size_dp = 11.0, is_mono = true}
		v.style.text_color = sh.theme.text_color
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##ikvd_%s_%d", heading, i), true, true)
	}
}
