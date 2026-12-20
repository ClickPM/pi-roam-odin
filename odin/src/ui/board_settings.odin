package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 6: Settings Center (`80%` High-Readability Glass, `layer 1003`),
// Account Modal (`layer 1002` — Profile, Preferences, Keyboard Shortcuts, Sign-ins),
// and Plugins Management Page (`Yours` & `Earendil` toggles + Pending Apply / Restart banners).

Settings_Section :: enum u8 {
	Providers = 0,
	Appearance,
	Defaults,
	Agents_Skills,
	Mcp_Servers,
	Coding_Tools,
	Device,
	Vault,
}

Account_Section :: enum u8 {
	Profile = 0,
	Preferences,
	Shortcuts,
	Signins,
}

// ============================================================================
// Board 6A: Settings Center (`80%` Frosted Glass Modal, `layer = 1003`)
// ============================================================================

build_settings_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_SETTINGS)
	defer ui_pop_layer(&sh.ui)

	mw := min(1000.0, max(640.0, sh.win_w - 120.0))
	mh := min(676.0, max(440.0, sh.win_h - 110.0))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}

	// Full-viewport transparent `.Mouse_Sink` blocks background hover & click-through (`W-NEW-01`)
	scrim := ui_make_box_s(&sh.ui, "###UI__SettingsScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(sh.win_w, 1.0), ui_px(sh.win_h, 1.0)}
	_ = ui_signal_from_box(&sh.ui, scrim)

	if sh.ui.mouse_pressed[1] && !rect_contains(mrect, sh.ui.mouse) {
		sh.ui.active_key = {}
		store.route_kind = .Coding_Session
		sh.effects.dirty = true
		return
	}

	panel := ui_make_box_s(&sh.ui, "###UI__SettingsDialog", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = "Global Settings"
	panel.float_pos = {mx, my}
	panel.style.size = {ui_px(mw, 1.0), ui_px(mh, 1.0)}
	panel.style.direction = .X
	panel.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	panel.style.border_color = sh.theme.divider_color
	panel.style.border_width = 1.0
	// `0.45` scrim drawn strictly AFTER `.Capture` inside `emit_box_subtree`
	panel.style.scrim_color = Color{0, 0, 0, 0.45}
	panel.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, 0.35}}
	// High-readability dense-form frosted glass: `max(bg_opacity, 0.80)`
	glass_a := max(sh.theme.background_opacity, 0.80)
	ui_set_backdrop_blur(&sh.ui, panel, sh.theme.surface_color, MENU_BLUR_SIGMA_DP, glass_a)
	panel.first_time_touched = sh.modal_open_time_s
	_ = ui_popup_reveal(&sh.ui, panel, Vec2{0.5, 0.5}, is_modal = true, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, panel)

	// ---- Left Grouped Navigation (`216dp`) ----
	nav := ui_make_box_s(&sh.ui, "##set_nav", {.Clip, .Scroll_Y})
	nav.style.size = {ui_px(216.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .Y
	nav.style.padding = {8.0, 14.0, 8.0, 12.0}
	nav.style.gap = 2.0
	ui_push_parent(&sh.ui, nav)

	nh := ui_make_box_s(&sh.ui, "##set_nav_h", {.Draw_Text, .No_Touchy})
	nh.icon = .Settings; nh.icon_size = 15.0; nh.icon_color = sh.theme.text_color
	nh.text = "Global Settings"
	nh.style.size = {ui_pct(1.0, 0.0), ui_px(26.0)}
	nh.style.padding = {8.0, 0, 8.0, 4.0}
	nh.style.font = {size_dp = 12.5, weight = 600}
	nh.style.text_color = sh.theme.text_color

	Nav_Item :: struct { sec: Settings_Section, grp: string, ic: Icon_Kind, lbl: string }
	items := [?]Nav_Item{
		{.Providers, "模型与外观", .Cpu, "Model Providers"},
		{.Appearance, "", .Palette, "Appearance · 43 Palettes"},
		{.Defaults, "", .Sliders, "Session defaults"},
		{.Agents_Skills, "提示词与扩展", .File_Text, "AGENTS.md & Skills"},
		{.Mcp_Servers, "", .Plug, "MCP Servers"},
		{.Coding_Tools, "工具权限", .Wrench, "Coding Tools"},
		{.Device, "环境与安全", .Laptop, "This device"},
		{.Vault, "", .Key_Round, "Vault & Backup"},
	}
	for it, i in items {
		if len(it.grp) > 0 {
			// Match Settings nav item `8dp` left padding so section headers align optically (`M-39`)
			_ = ui_section_heading(&sh.ui, &sh.theme, fmt.tprintf("##sng_%d", i), it.grp, 8.0)
		}
		on := sh.settings_section == it.sec
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##sn_%d", i)
		r.role = .Option
		r.aria.label = it.lbl
		r.aria.selected = on
		r.icon = it.ic
		r.icon_size = 14.0
		r.icon_color = on ? sh.theme.accent_color : sh.theme.text_muted_color
		r.text = it.lbl
		r.style.size = {ui_pct(1.0, 0.0), ui_px(28.0, 1.0)}
		r.style.padding = {8.0, 0, 8.0, 0}
		r.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		r.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
		r.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.12) : (s.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{})
		r.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.settings_section = it.sec
			sh.effects.dirty = true
		}
	}

	nsp := ui_make_box_s(&sh.ui, "##set_nsp", {.No_Touchy})
	nsp.style.size = {ui_px(1.0), ui_grow(1.0, 0.0)}

	acc_b := ui_button(&sh.ui, &sh.theme, "##set_go_acc", "账户与快捷键", .User, .Ghost, .Default)
	if acc_b.clicked {
		store.route_kind = .Account_Modal
		sh.modal_open_time_s = now_s
		sh.effects.dirty = true
	}
	plg_b := ui_button(&sh.ui, &sh.theme, "##set_go_plg", "Plugins 管理", .Puzzle, .Ghost, .Default)
	if plg_b.clicked {
		store.route_kind = .Plugins_Page
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // nav

	_ = ui_divider(&sh.ui, &sh.theme, "##set_vdiv", false, true)

	// ---- Right Form Panel ----
	body := ui_make_box_s(&sh.ui, "##set_body", {})
	body.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	body.style.direction = .Y
	body.style.padding = {0, 0, 0, 8.0} // Breathing inset so bottom scroll edge never hard-cuts against modal border (`W-18`)
	ui_push_parent(&sh.ui, body)

	bh := ui_make_box_s(&sh.ui, "##set_bhdr", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(48.0, 1.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = {24.0, 0, 16.0, 0}
	ui_push_parent(&sh.ui, bh)
	sec_titles := [Settings_Section]string{
		.Providers     = "Model Providers & Harness",
		.Appearance    = "Appearance · 43 Built-in Palettes & Backdrop",
		.Defaults      = "Session Defaults",
		.Agents_Skills = "AGENTS.md & Skills",
		.Mcp_Servers   = "MCP Servers",
		.Coding_Tools  = "Coding Tools",
		.Device        = "This Device & SSH Hosts",
		.Vault         = "Vault & Backup",
	}
	bt := ui_make_box_s(&sh.ui, "##set_btitle", {.Draw_Text, .No_Touchy})
	bt.text = sec_titles[sh.settings_section]
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(26.0)}
	bt.style.font = {size_dp = 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##set_close", .X, "Close Settings", 28.0)
	if xsig.clicked {
		store.route_kind = .Coding_Session
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui) // bh

	_ = ui_scroll_begin(&sh.ui, "##set_scroll", {24.0, 4.0, 24.0, 24.0}, 8.0)
	switch sh.settings_section {
	case .Appearance:
		build_settings_appearance_form(sh, store, now_s)
	case .Providers:
		build_settings_providers_form(sh, now_s)
	case .Defaults:
		build_settings_defaults_form(sh)
	case .Coding_Tools:
		build_settings_tools_form(sh)
	case .Mcp_Servers:
		build_settings_mcp_form(sh)
	case .Agents_Skills:
		build_settings_agents_form(sh)
	case .Device:
		build_settings_device_form(sh, store)
	case .Vault:
		build_settings_vault_form(sh, now_s)
	}
	ui_scroll_end(&sh.ui)

	ui_pop_parent(&sh.ui) // body
	ui_pop_parent(&sh.ui) // panel
}

@(private)
build_settings_appearance_form :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	// 1. OS Translucent Backdrop Material Selector (platform-filtered so Windows hides Vibrancy & macOS hides Mica! `M-27`, `W-18`)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##app_bd_h", "L1 SYSTEM BACKDROP MATERIAL · 系统透光背板")
	bd_row := ui_make_box_s(&sh.ui, "##app_bd_row", {})
	bd_row.style.size = {ui_pct(1.0, 0.0), ui_px(32.0)}
	bd_row.style.direction = .X
	bd_row.style.align = {.Start, .Center}
	bd_row.style.gap = 8.0
	ui_push_parent(&sh.ui, bd_row)
	bds := [?]struct{ k: proto.Backdrop_Kind, lbl: string }{
		{.Mica, "Mica (Win11)"},
		{.Acrylic, "Acrylic"},
		{.Vibrancy, "Vibrancy (macOS)"},
		{.None, "Opaque"},
	}
	for b, bi in bds {
		if store.host_ctx.platform == .MacOS && b.k == .Mica do continue
		if store.host_ctx.platform == .Windows && b.k == .Vibrancy do continue
		on := sh.backdrop == b.k
		sig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##app_bd_%d", bi), b.lbl, on ? .Check : .Layers, on ? .Primary : .Secondary, .Default, on)
		if sig.clicked {
			sh.backdrop = b.k
			emit_page_msg(sh, proto.build_page_backdrop(b.k))
			shell_show_toast(sh, fmt.tprintf("背板材质: %s", b.lbl), now_s)
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui)

	// 2. Standardized Glass & Typography Checkboxes
	_ = ui_section_heading(&sh.ui, &sh.theme, "##app_opt_h", "GLASS-ODIN RENDERING OPTIONS")
	c1 := ui_checkbox_row(&sh.ui, &sh.theme, "##app_ck1", "L3 实时全分辨率毛玻璃 (σ = 8dp)", "亮色主题自动触发 Rec.709 backdrop_lift = 0.40 感知提亮，杜绝发灰", sh.settings_checks[0])
	if c1.clicked { sh.settings_checks[0] = !sh.settings_checks[0]; sh.effects.dirty = true }
	c2 := ui_checkbox_row(&sh.ui, &sh.theme, "##app_ck2", "2x2 超采样高精度中英文字形图集", "在 1x 与 2x HiDPI 下保持 9–12dp 代码与正文打印级锐度", sh.settings_checks[1])
	if c2.clicked { sh.settings_checks[1] = !sh.settings_checks[1]; sh.effects.dirty = true }
	c3 := ui_checkbox_row(&sh.ui, &sh.theme, "##app_ck3", "严格按需脏帧调度 (Classic 模式 0% GPU)", "静态闲置帧返回 false，仅在 100ms 浮层动画与安全三角唤醒时绘制", sh.settings_checks[2])
	if c3.clicked { sh.settings_checks[2] = !sh.settings_checks[2]; sh.effects.dirty = true }

	// 3. All 43 Built-In Palettes Swatch Grid!
	_ = ui_section_heading(&sh.ui, &sh.theme, "##app_pal_h", fmt.tprintf("43 BUILT-IN PALETTES · 内置调色板 (%d LOADED)", len(sh.catalog.palettes)))
	cols := 4
	total := len(sh.catalog.palettes)
	rows := (total + cols - 1) / cols
	// Show up to 24 palettes cleanly in 6 rows (scrollable for all 43)
	for ri in 0 ..< rows {
		prow := ui_make_box_f(&sh.ui, {}, "##pal_gr_%d", ri)
		prow.style.size = {ui_pct(1.0, 0.0), ui_px(54.0, 1.0)}
		prow.style.direction = .X
		prow.style.gap = 8.0
		ui_push_parent(&sh.ui, prow)
		for ci in 0 ..< cols {
			idx := ri * cols + ci
			if idx >= total {
				sp := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pal_sp_%d_%d", ri, ci)
				sp.style.size = {ui_grow(1.0, 0.0), ui_px(54.0)}
				continue
			}
			pal := sh.catalog.palettes[idx]
			on := pal.id == sh.theme.id
			card := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Border}, "##pal_sw_%d", idx)
			card.role = .Button
			card.aria.label = ui_frame_string(&sh.ui, pal.name)
			card.aria.selected = on
			card.style.size = {ui_grow(1.0, 0.0), ui_px(54.0, 1.0)}
			card.style.direction = .Y
			card.style.padding = {8.0, 7.0, 8.0, 6.0}
			card.style.gap = 5.0
			card.style.border_radius = {6.0, 6.0, 6.0, 6.0}
			card.style.background_color = pal.background
			card.style.border_color = on ? sh.theme.accent_color : sh.theme.divider_color
			card.style.border_width = on ? 1.8 : 1.0
			card.style.cursor = .Pointer
			sig := ui_signal_from_box(&sh.ui, card)
			if sig.clicked {
				shell_apply_theme(sh, pal)
				shell_show_toast(sh, fmt.tprintf("主题: %s", pal.name), now_s)
			}
			ui_push_parent(&sh.ui, card)
			// Mini swatch color bar with crisp `1px` border so surface swatch stays distinct from matching card bg (`M-16`)
			sbar := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pal_sb_%d", idx)
			sbar.style.size = {ui_pct(1.0, 0.0), ui_px(12.0)}
			sbar.style.direction = .X
			sbar.style.align = {.Start, .Center}
			sbar.style.gap = 4.0
			ui_push_parent(&sh.ui, sbar)
			for sc, sci in ([3]Color{pal.surface_color, pal.accent_color, pal.foreground}) {
				dot := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Border, .No_Touchy}, "##pal_d_%d_%d", idx, sci)
				dot.style.size = {ui_px(sci == 0 ? 22.0 : 12.0), ui_px(9.0)}
				dot.style.border_radius = {2.5, 2.5, 2.5, 2.5}
				dot.style.background_color = sc
				dot.style.border_color = pal.divider_color
				dot.style.border_width = 1.0
			}
			ui_pop_parent(&sh.ui)
			nm := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pal_nm_%d", idx)
			nm.text = ui_frame_string(&sh.ui, pal.name)
			nm.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
			nm.style.font = {size_dp = 10.0, weight = on ? 600 : 400}
			nm.style.text_color = pal.text_color
			ui_pop_parent(&sh.ui)
		}
		ui_pop_parent(&sh.ui)
	}
}

@(private)
build_settings_providers_form :: proc(sh: ^Shell, now_s: f64) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sp_h1", "CONNECTED PROVIDERS")
	provs := [?]struct{ badge, name, sub, status: string, conn: bool }{
		{"A", "Anthropic", "Signed in · API key · 3 models", "Connected", true},
		{"O", "OpenAI", "Signed in · API key · 1 model", "Connected", true},
		{"G", "Google", "Not signed in", "Sign in", false},
	}
	for p, i in provs {
		row := ui_make_box_f(&sh.ui, {.Draw_Background}, "##sp_r_%d", i)
		row.style.size = {ui_pct(1.0, 0.0), ui_px(46.0, 1.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.gap = 12.0
		ui_push_parent(&sh.ui, row)
		lm := ui_make_box_f(&sh.ui, {.Draw_Background, .Draw_Text, .No_Touchy}, "##sp_lm_%d", i)
		lm.text = p.badge
		lm.style.size = {ui_px(26.0), ui_px(26.0)}
		lm.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		lm.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.10)
		lm.style.font = {size_dp = 12.0, weight = 600}
		lm.style.text_color = sh.theme.text_color
		lm.style.text_align = .Center

		col := ui_make_box_f(&sh.ui, {.No_Touchy}, "##sp_c_%d", i)
		col.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
		col.style.direction = .Y
		ui_push_parent(&sh.ui, col)
		t1 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##sp_t1_%d", i)
		t1.text = p.name
		t1.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
		t1.style.font = {size_dp = 12.0, weight = 600}
		t1.style.text_color = sh.theme.text_color
		t2 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##sp_t2_%d", i)
		t2.text = p.sub
		t2.style.size = {ui_pct(1.0, 0.0), ui_px(15.0)}
		t2.style.font = {size_dp = 10.0}
		t2.style.text_color = sh.theme.text_muted_color
		ui_pop_parent(&sh.ui)

		if p.conn {
			_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##sp_st_%d", i), p.status, .Green)
		} else {
			bsig := ui_button(&sh.ui, &sh.theme, fmt.tprintf("##sp_si_%d", i), p.status, .None, .Secondary, .Small)
			if bsig.clicked do shell_show_toast(sh, "Waiting for sign in…", now_s)
		}
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##sp_d_%d", i), true, true)
	}

	_ = ui_section_heading(&sh.ui, &sh.theme, "##sp_h2", "MODELS IN THE PICKER & HARNESS")
	m1 := ui_checkbox_row(&sh.ui, &sh.theme, "##sp_m1", "Claude Opus 5.5", "200K context · Thinking: Low 到 Max", sh.settings_checks[0])
	if m1.clicked { sh.settings_checks[0] = !sh.settings_checks[0]; sh.effects.dirty = true }
	m2 := ui_checkbox_row(&sh.ui, &sh.theme, "##sp_m2", "Claude Sonnet 5.5", "200K context · 高速默认编程模型", sh.settings_checks[1])
	if m2.clicked { sh.settings_checks[1] = !sh.settings_checks[1]; sh.effects.dirty = true }
	m3 := ui_checkbox_row(&sh.ui, &sh.theme, "##sp_m3", "Keep prompt cache warm", "空闲 4 分钟内自动续期，降低重复输入计费", sh.settings_checks[2])
	if m3.clicked { sh.settings_checks[2] = !sh.settings_checks[2]; sh.effects.dirty = true }
	m4 := ui_checkbox_row(&sh.ui, &sh.theme, "##sp_m4", "GPT-5 (400K context)", "启用 OpenAI 推理模型作为备选", sh.settings_checks[3])
	if m4.clicked { sh.settings_checks[3] = !sh.settings_checks[3]; sh.effects.dirty = true }
}

@(private)
build_settings_tools_form :: proc(sh: ^Shell) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##st_h1", "CODING TOOLS")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##st_1", "Read files", "允许智能体读取工作区文件", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##st_2", "Write & Edit files", "创建或增量修改工作区源码", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##st_3", "Run shell commands", "在终端内执行测试、构建与 Git 命令", true)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##st_h2", "ASK FIRST (INBOX APPROVALS)")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##st_4", "写入项目文件夹之外的路径", "请求将进入 Inbox 审批中心", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##st_5", "访问外部网络的命令", "请求将进入 Inbox 审批中心", true)
}

@(private)
build_settings_mcp_form :: proc(sh: ^Shell) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sm_h1", "MCP SERVERS")
	mcps := [?]struct{ name, url, tools: string, on: bool }{
		{"linear", "https://mcp.linear.app", "12 tools", true},
		{"figma-local", "stdio · figma-mcp", "8 tools", true},
		{"sentry", "https://mcp.sentry.dev", "需要登录", false},
	}
	for m, i in mcps {
		row := ui_make_box_f(&sh.ui, {}, "##sm_r_%d", i)
		row.style.size = {ui_pct(1.0, 0.0), ui_px(44.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.gap = 10.0
		ui_push_parent(&sh.ui, row)
		ic := ui_make_box_f(&sh.ui, {.No_Touchy}, "##sm_ic_%d", i)
		ic.icon = .Plug; ic.icon_size = 15.0; ic.icon_color = sh.theme.text_muted_color
		ic.style.size = {ui_px(18.0), ui_px(18.0)}
		lb := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##sm_l_%d", i)
		lb.text = ui_frame_string(&sh.ui, fmt.tprintf("%s  (%s)", m.name, m.url))
		lb.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		lb.style.font = {size_dp = 11.5}
		lb.style.text_color = sh.theme.text_color
		_ = ui_pill_badge(&sh.ui, &sh.theme, fmt.tprintf("##sm_p_%d", i), m.tools, m.on ? .Green : .Yellow)
		_ = ui_toggle_switch(&sh.ui, &sh.theme, fmt.tprintf("##sm_tg_%d", i), m.on, m.name)
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##sm_d_%d", i), true, true)
	}
}

@(private)
build_settings_agents_form :: proc(sh: ^Shell) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sa_h1", "AGENTS.MD & SKILLS")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sa_1", "~/.config/pi/AGENTS.md", "全局工作习惯，对所有会话生效", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sa_2", "项目根目录 AGENTS.md", "~/Projects/pi-roam-odin/AGENTS.md", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sa_3", "Skill: glass-style", "调整浮层模糊、Rec.709 提亮与 1px 描边", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sa_4", "Skill: odin-test", "运行并解读 Odin 单元测试与内存泄漏追踪", true)
}

@(private)
build_settings_defaults_form :: proc(sh: ^Shell) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sd_h1", "DEFAULT MODEL & THINKING")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sd_1", fmt.tprintf("默认模型 · %s", sh.selected_model), "新建会话时自动继承的模型配置", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sd_2", fmt.tprintf("默认思考深度 · %s", sh.selected_thinking), "复杂推理任务默认开启深度思考预算", true)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sd_h2", "COMPOSER & WORKSPACE DEFAULTS")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sd_3", "Enter 发送 · Shift+Enter 换行", "关闭后改为 Ctrl/Cmd+Enter 发送", true)
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sd_4", "新建会话自动恢复上次分屏布局", "保留双窗格黄金分割比例与右侧变更视图", true)
}

@(private)
build_settings_device_form :: proc(sh: ^Shell, store: ^proto.Stream_Store) {
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sdev_h1", "THIS DEVICE")
	plat_lbl := store.host_ctx.platform == .MacOS ? "macOS · Apple Silicon Metal" : "Windows · WinUI 3 DX12"
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sdev_1", plat_lbl, "原生 Odin 硬件合成引擎已连接，支持按需脏帧 0% 空载 GPU", true)
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sdev_h2", "REMOTE SSH HOSTS")
	_ = ui_checkbox_row(&sh.ui, &sh.theme, "##sdev_2", "本地设备工作区", "直接访问当前主机文件系统与终端，无额外 SSH 隧道配置", true)
}

@(private)
build_settings_vault_form :: proc(sh: ^Shell, now_s: f64) {
	_ = now_s
	_ = ui_section_heading(&sh.ui, &sh.theme, "##sv_h1", "SECRETS VAULT & BACKUP")
	note := ui_make_box_s(&sh.ui, "##sv_note", {.Draw_Background, .Draw_Border, .Draw_Text, .Text_Wrap, .No_Touchy})
	note.text = "Vault & Backup 尚未接入本地数据面。密钥管理与配置导出功能暂未在重制引擎中实现，可切换至经典模式（F5）进行操作。"
	note.style.size = {ui_pct(1.0, 0.0), ui_text_sz(0, 1.0)}
	note.style.padding = {12.0, 10.0, 12.0, 10.0}
	note.style.border_radius = {6.0, 6.0, 6.0, 6.0}
	note.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.04)
	note.style.border_color = sh.theme.hairline_color
	note.style.border_width = 1.0
	note.style.font = {size_dp = 11.0}
	note.style.text_color = sh.theme.text_muted_color

	open_cls := ui_button(&sh.ui, &sh.theme, "##sv_open_cls", "在经典模式中打开", .Globe, .Secondary, .Default)
	if open_cls.clicked {
		emit_page_msg(sh, proto.build_page_toggle())
	}
}

// ============================================================================
// Board 6B: Account Modal (`Profile`, `Preferences`, `Keyboard shortcuts`, `Sign-ins`)
// ============================================================================

build_account_modal_overlay :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	ui_push_layer(&sh.ui, LAYER_MODAL)
	defer ui_pop_layer(&sh.ui)

	mw := min(980.0, max(620.0, sh.win_w - 140.0))
	mh := min(650.0, max(420.0, sh.win_h - 120.0))
	mx := (sh.win_w - mw) * 0.5
	my := (sh.win_h - mh) * 0.5
	mrect := Rect{mx, my, mx + mw, my + mh}

	// Full-viewport transparent `.Mouse_Sink` blocks background hover & click-through (`W-NEW-01`)
	scrim := ui_make_box_s(&sh.ui, "###UI__AccountScrim", {.Float_X, .Float_Y, .Mouse_Sink, .Clickable})
	scrim.float_pos = {0, 0}
	scrim.style.size = {ui_px(sh.win_w, 1.0), ui_px(sh.win_h, 1.0)}
	_ = ui_signal_from_box(&sh.ui, scrim)

	if sh.ui.mouse_pressed[1] && !rect_contains(mrect, sh.ui.mouse) {
		sh.ui.active_key = {}
		store.route_kind = .Coding_Session
		sh.effects.dirty = true
		return
	}

	panel := ui_make_box_s(&sh.ui, "###UI__AccountModal", {
		.Float_X, .Float_Y, .Clip, .Mouse_Sink,
		.Draw_Background, .Draw_Border, .Draw_Drop_Shadow, .Draw_Backdrop_Blur,
	})
	panel.role = .Dialog
	panel.aria.label = "Account & Shortcuts"
	panel.float_pos = {mx, my}
	panel.style.size = {ui_px(mw, 1.0), ui_px(mh, 1.0)}
	panel.style.direction = .X
	panel.style.border_radius = {10.0, 10.0, 10.0, 10.0}
	panel.style.border_color = sh.theme.divider_color
	panel.style.border_width = 1.0
	panel.style.scrim_color = Color{0, 0, 0, 0.45}
	panel.style.shadow = UI_Shadow{offset = {0, 8.0}, blur_radius = 24.0, color = Color{0, 0, 0, 0.35}}
	ui_set_backdrop_blur(&sh.ui, panel, sh.theme.surface_color, MENU_BLUR_SIGMA_DP, max(sh.theme.background_opacity, 0.78))
	panel.first_time_touched = sh.modal_open_time_s
	_ = ui_popup_reveal(&sh.ui, panel, Vec2{0.5, 0.5}, is_modal = true, duration_s = POPUP_REVEAL_DURATION_S)

	ui_push_parent(&sh.ui, panel)

	// Left Nav (`210dp`)
	nav := ui_make_box_s(&sh.ui, "##acc_nav", {})
	nav.style.size = {ui_px(210.0, 1.0), ui_pct(1.0, 0.0)}
	nav.style.direction = .Y
	nav.style.padding = {10.0, 14.0, 10.0, 12.0}
	nav.style.gap = 3.0
	ui_push_parent(&sh.ui, nav)

	pro := ui_make_box_s(&sh.ui, "##acc_head", {})
	pro.style.size = {ui_pct(1.0, 0.0), ui_px(38.0)}
	pro.style.direction = .X
	pro.style.align = {.Start, .Center}
	pro.style.gap = 10.0
	ui_push_parent(&sh.ui, pro)
	_ = ui_avatar(&sh.ui, "##acc_av", "C", PI_SKY, 30.0)
	un := ui_make_box_s(&sh.ui, "##acc_un", {.Draw_Text, .No_Touchy})
	un.text = "Click"
	un.style.size = {ui_grow(1.0, 0.0), ui_px(22.0)}
	un.style.font = {size_dp = 14.0, weight = 600}
	un.style.text_color = sh.theme.text_color
	ui_pop_parent(&sh.ui)

	acc_items := [?]struct{ s: Account_Section, ic: Icon_Kind, l: string }{
		{.Profile, .User, "Profile"},
		{.Preferences, .Settings, "Preferences"},
		{.Shortcuts, .Keyboard, "Keyboard shortcuts"},
		{.Signins, .Key_Round, "Sign-ins"},
	}
	for it, i in acc_items {
		on := sh.account_section == it.s
		r := ui_make_box_f(&sh.ui, {.Clickable, .Hoverable, .Draw_Background, .Draw_Text}, "##an_%d", i)
		r.role = .Option
		r.aria.label = it.l
		r.aria.selected = on
		r.icon = it.ic; r.icon_size = 14.0; r.icon_color = on ? sh.theme.accent_color : sh.theme.text_muted_color
		r.text = it.l
		r.style.size = {ui_pct(1.0, 0.0), ui_px(28.0)}
		r.style.padding = {8.0, 0, 8.0, 0}
		r.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		r.style.font = {size_dp = 11.0, weight = on ? 600 : 400}
		r.style.cursor = .Pointer
		s := ui_signal_from_box(&sh.ui, r)
		r.style.background_color = on ? color_with_alpha(sh.theme.overlay_tint_color, 0.12) : (s.hovered ? color_with_alpha(sh.theme.overlay_tint_color, 0.06) : Color{})
		r.style.text_color = (on || s.hovered) ? sh.theme.text_color : sh.theme.text_muted_color
		if s.clicked {
			sh.account_section = it.s
			sh.effects.dirty = true
		}
	}
	ui_pop_parent(&sh.ui) // nav

	_ = ui_divider(&sh.ui, &sh.theme, "##acc_vdiv", false, true)

	// Right Panel (Keyboard Shortcuts default)
	body := ui_make_box_s(&sh.ui, "##acc_body", {})
	body.style.size = {ui_grow(1.0, 0.0), ui_pct(1.0, 0.0)}
	body.style.direction = .Y
	ui_push_parent(&sh.ui, body)

	bh := ui_make_box_s(&sh.ui, "##acc_bh", {})
	bh.style.size = {ui_pct(1.0, 0.0), ui_px(48.0)}
	bh.style.direction = .X
	bh.style.align = {.Start, .Center}
	bh.style.padding = {24.0, 0, 16.0, 0}
	ui_push_parent(&sh.ui, bh)
	bt := ui_make_box_s(&sh.ui, "##acc_bt", {.Draw_Text, .No_Touchy})
	bt.text = "Keyboard shortcuts"
	bt.style.size = {ui_grow(1.0, 0.0), ui_px(24.0)}
	bt.style.font = {size_dp = 16.0, weight = 600}
	bt.style.text_color = sh.theme.text_color
	xsig := ui_icon_button(&sh.ui, &sh.theme, "##acc_x", .X, "Close", 28.0)
	if xsig.clicked {
		store.route_kind = .Coding_Session
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)

	_ = ui_scroll_begin(&sh.ui, "##acc_scroll", {24.0, 4.0, 24.0, 24.0}, 4.0)
	keys := [?][2]string{
		{"Command menu", "⌘K"},
		{"New session", "⌘N"},
		{"Search messages…", "⇧⌘F"},
		{"Open inbox", "⇧⌘I"},
		{"Split pane right", "⌘\\"},
		{"Zoom the pane", "⌘; Z"},
		{"Toggle Remastered / Classic", "F5"},
		{"Open settings", "⌘,"},
		{"Hide sidebar", "⌘B"},
	}
	for k, ki in keys {
		row := ui_make_box_f(&sh.ui, {}, "##ak_%d", ki)
		row.style.size = {ui_pct(1.0, 0.0), ui_px(38.0)}
		row.style.direction = .X
		row.style.align = {.Start, .Center}
		row.style.gap = 8.0
		ui_push_parent(&sh.ui, row)
		l := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##akl_%d", ki)
		l.text = k[0]
		l.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		l.style.font = {size_dp = 11.5}
		l.style.text_color = sh.theme.text_color
		_ = ui_kbd_chip(&sh.ui, &sh.theme, fmt.tprintf("##akk_%d", ki), format_shortcut(store.host_ctx.platform, k[1]))
		_ = ui_icon_button(&sh.ui, &sh.theme, fmt.tprintf("##akr_%d", ki), .Rotate_CCW, "Reset shortcut", 22.0)
		ui_pop_parent(&sh.ui)
		_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##akd_%d", ki), true, true)
	}
	ui_scroll_end(&sh.ui)
	ui_pop_parent(&sh.ui)
	ui_pop_parent(&sh.ui)
}

// ============================================================================
// Board 6C: Plugins Page (`Yours` & `Earendil` + Pending Apply / Restart Banners)
// ============================================================================

build_plugins_page_board :: proc(sh: ^Shell, store: ^proto.Stream_Store, now_s: f64) {
	_ = ui_scroll_begin(&sh.ui, "##plug_scroll", {28.0, 24.0, 28.0, 36.0}, 12.0)

	col := ui_make_box_s(&sh.ui, "##plug_col", {})
	col.style.size = {ui_pct(1.0, 0.0), ui_children_sum(1.0)}
	col.style.max_size = {680.0, 0}
	col.style.align_self = {.Center, .None}
	col.style.direction = .Y
	col.style.gap = 12.0
	ui_push_parent(&sh.ui, col)

	// Header Row
	hdr := ui_make_box_s(&sh.ui, "##plug_hdr", {})
	hdr.style.size = {ui_pct(1.0, 0.0), ui_px(44.0)}
	hdr.style.direction = .X
	hdr.style.align = {.Start, .Center}
	hdr.style.gap = 12.0
	ui_push_parent(&sh.ui, hdr)

	pic := ui_make_box_s(&sh.ui, "##plug_ic", {.Draw_Background, .No_Touchy})
	pic.icon = .Puzzle; pic.icon_size = 20.0; pic.icon_color = sh.theme.accent_color
	pic.style.size = {ui_px(40.0), ui_px(40.0)}
	pic.style.border_radius = {8.0, 8.0, 8.0, 8.0}
	pic.style.background_color = color_with_alpha(sh.theme.overlay_tint_color, 0.07)

	pt := ui_make_box_s(&sh.ui, "##plug_pt", {.No_Touchy})
	pt.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	pt.style.direction = .Y
	ui_push_parent(&sh.ui, pt)
	h2 := ui_make_box_s(&sh.ui, "##plug_h2", {.Draw_Text, .No_Touchy})
	h2.text = "Plugins"
	h2.style.size = {ui_pct(1.0, 0.0), ui_px(22.0)}
	h2.style.font = {size_dp = 17.0, weight = 600}
	h2.style.text_color = sh.theme.text_color
	sub := ui_make_box_s(&sh.ui, "##plug_sub", {.Draw_Text, .No_Touchy})
	pend := max(store.settings_pending_apply, sh.plugins_pending_count)
	sub.text = ui_frame_string(&sh.ui, pend > 0 ? fmt.tprintf("%d changes to apply", pend) : "All plugins up to date")
	sub.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
	sub.style.font = {size_dp = 10.5}
	sub.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	_ = ui_button(&sh.ui, &sh.theme, "##plug_chk", "Check for updates", .Rotate_CCW, .Secondary, .Default)
	_ = ui_button(&sh.ui, &sh.theme, "##plug_add", "Add plugin", .Plus, .Secondary, .Default)
	ui_pop_parent(&sh.ui)

	// Accent Pending Apply Banner
	if pend > 0 {
		ban := ui_make_box_s(&sh.ui, "##plug_ban", {.Draw_Background, .Draw_Border})
		ban.style.size = {ui_pct(1.0, 0.0), ui_px(48.0)}
		ban.style.direction = .X
		ban.style.align = {.Start, .Center}
		ban.style.padding = {12.0, 0, 10.0, 0}
		ban.style.gap = 10.0
		ban.style.border_radius = {6.0, 6.0, 6.0, 6.0}
		ban.style.background_color = color_with_alpha(sh.theme.accent_color, 0.14)
		ban.style.border_color = color_with_alpha(sh.theme.accent_color, 0.30)
		ui_push_parent(&sh.ui, ban)
		bt := ui_make_box_s(&sh.ui, "##plug_bant", {.Draw_Text, .No_Touchy})
		bt.text = ui_frame_string(&sh.ui, fmt.tprintf("%d change to apply · clickpm.odin", pend))
		bt.style.size = {ui_grow(1.0, 0.0), ui_px(20.0)}
		bt.style.font = {size_dp = 11.5, weight = 600}
		bt.style.text_color = sh.theme.text_color
		asig := ui_button(&sh.ui, &sh.theme, "##plug_apply", "Apply changes", .Check, .Primary, .Default)
		if asig.clicked {
			emit_transport_msg(sh, proto.build_call_settings_apply_plugins(store))
			sh.plugins_pending_count = 0
			shell_show_toast(sh, "已应用插件变更 / Changes applied", now_s)
			sh.effects.dirty = true
		}
		ui_pop_parent(&sh.ui)
	}

	// Yours & Earendil Plugin List
	_ = ui_section_heading(&sh.ui, &sh.theme, "##plug_g1", "YOURS")
	Plugin_Sample :: struct { id, name, desc: string, ic: Icon_Kind }
	yours := [?]Plugin_Sample{
		{"clickpm.odin", "clickpm.odin (Glass-Odin Bridge)", "双平面协议探针、标题栏命中镜像与 WebSocket 数据流", .Layers},
		{"release-notes", "release-notes", "从合并的提交自动起草发布说明 · 0.4.2 → 0.5.0", .File_Text},
	}
	for p, i in yours {
		build_plugin_row(sh, store, i, p.id, p.name, p.desc, p.ic, false)
	}

	_ = ui_section_heading(&sh.ui, &sh.theme, "##plug_g2", "EARENDIL · BUILT-IN")
	builtins := [?]Plugin_Sample{
		{"harness", "Agent harness", "The agent runtime on a session's worker and tools.", .Bot},
		{"canvas", "Canvas", "Shared boards people and agents sketch on together, live.", .Pencil},
		{"coding", "Coding", "The coding app and its workspace kinds: projects & sessions.", .File_Code},
		{"public_addr", "Public address", "Reach this Pi from outside your network.", .Globe},
	}
	for p, i in builtins {
		build_plugin_row(sh, store, 2 + i, p.id, p.name, p.desc, p.ic, i == 0)
	}

	ui_pop_parent(&sh.ui)
	ui_scroll_end(&sh.ui)
}

@(private)
build_plugin_row :: proc(sh: ^Shell, store: ^proto.Stream_Store, idx: int, id, title, desc: string, ic: Icon_Kind, locked: bool) {
	row := ui_make_box_f(&sh.ui, {}, "##pl_r_%d", idx)
	row.style.size = {ui_pct(1.0, 0.0), ui_px(50.0)}
	row.style.direction = .X
	row.style.align = {.Start, .Center}
	row.style.gap = 12.0
	ui_push_parent(&sh.ui, row)

	icon := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pl_ic_%d", idx)
	icon.icon = ic; icon.icon_size = 16.0; icon.icon_color = sh.theme.text_muted_color
	icon.style.size = {ui_px(18.0), ui_px(18.0)}

	col := ui_make_box_f(&sh.ui, {.No_Touchy}, "##pl_c_%d", idx)
	col.style.size = {ui_grow(1.0, 0.0), ui_children_sum(1.0)}
	col.style.direction = .Y
	ui_push_parent(&sh.ui, col)
	t1 := ui_make_box_f(&sh.ui, {.Draw_Text, .No_Touchy}, "##pl_t1_%d", idx)
	t1.text = title
	t1.style.size = {ui_pct(1.0, 0.0), ui_px(18.0)}
	t1.style.font = {size_dp = 12.0, weight = 600}
	t1.style.text_color = sh.theme.text_color
	t2 := ui_make_box_f(&sh.ui, {.Draw_Text, .Text_Truncate, .No_Touchy}, "##pl_t2_%d", idx)
	t2.text = desc
	t2.style.size = {ui_pct(1.0, 0.0), ui_px(16.0)}
	t2.style.font = {size_dp = 10.0}
	t2.style.text_color = sh.theme.text_muted_color
	ui_pop_parent(&sh.ui)

	on := idx < len(sh.plugin_toggles) ? sh.plugin_toggles[idx] : true
	tsig := ui_toggle_switch(&sh.ui, &sh.theme, fmt.tprintf("##pl_tg_%d", idx), on, title, locked)
	if tsig.clicked && !locked && idx < len(sh.plugin_toggles) {
		sh.plugin_toggles[idx] = !sh.plugin_toggles[idx]
		sh.plugins_pending_count += 1
		emit_transport_msg(sh, proto.build_call_settings_toggle_plugin(store, id, sh.plugin_toggles[idx]))
		sh.effects.dirty = true
	}
	ui_pop_parent(&sh.ui)
	_ = ui_divider(&sh.ui, &sh.theme, fmt.tprintf("##pl_d_%d", idx), true, true)
}
