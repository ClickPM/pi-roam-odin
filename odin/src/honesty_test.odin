package pi_odin

import "core:fmt"
import "core:strings"
import "core:testing"
import a11y "a11y"
import proto "proto"
import ui "ui"

// ============================================================================
// A8 Honesty & i18n Completeness Verification Suite
// ============================================================================
// Verifies with an empty `Stream_Store` across every Route_Kind, Settings_Section,
// Account_Section, Pane_Kind, Session_Info tab, and real Inbox request types
// (`pi.things.question`, `pi.things.elevation`) that:
//   1. No Appendix-C fake data leaks outside the explicit per-(board, text) exemption table;
//   2. Under pseudo-locale (`⟦…⟧`), no UI text, placeholder, or a11y label bypasses
//      `i18n-tokens.json` outside the explicit per-board exemption table;
//   3. `shell.odin` and `widgets.odin` have ZERO exemptions in either table;
//   4. Every exemption entry MUST still be hit — unused exemptions fail the test so
//      tables strictly shrink as C1-C4 clean up their boards.

FORBIDDEN_FAKE_TEXTS := [?]string{
	"Click",
	"Anthropic",
	"OpenAI",
	"Claude Opus",
	"Claude Sonnet",
	"Claude Haiku",
	"claude-opus",
	"GPT-5",
	"feat/glass-menu",
	"menu.odin",
	"glass_blur",
	"popup_reveal",
	"Lin · ",
	"CH 91%",
	"$0.42",
	"$0.06",
	"18.4K",
	"2 running",
	"2 个会话",
	"10 things",
	"思考了 12",
	"Summary #3",
	"Turn 7",
	"Glass spec",
	"Menu flow",
	"Frame budget",
	"odin test",
	"visual_review",
	"figma-local",
	"sentry",
}

Fake_Exemption :: struct {
	board: string,
	text:  string,
	owner: string, // "C1" | "C2" | "C3" | "C4"
}

Untranslated_Exemption :: struct {
	board: string,
	owner: string, // "C1" | "C2" | "C3" | "C4"
}

// Both exemption tables MUST remain empty now that C1-C4 cleanup is complete.
FAKE_DATA_EXEMPTIONS := [0]Fake_Exemption{}

UNTRANSLATED_EXEMPTIONS := [0]Untranslated_Exemption{}

// Fixed allowlist for strings that intentionally do not use `i18n-tokens.json`:
// product names, keyboard shortcut names, theme names, pure numbers/symbols, and backend test data.
@(private)
is_allowed_untranslated :: proc(s: string, catalog: ^ui.Theme_Catalog) -> bool {
	trimmed := strings.trim_space(s)
	if len(trimmed) == 0 do return true

	// Test fixture backend content markers
	if strings.has_prefix(trimmed, "__test_") do return true

	// Product names
	switch trimmed {
	case "Pi Roam", "Pi Roam Remastered", "Pi", "ROAM", "R O A M":
		return true
	}

	// Theme names from embedded catalog
	if catalog != nil {
		for pal in catalog.palettes {
			if pal.name == trimmed do return true
		}
	}

	// Keyboard shortcut chips / keycap strings
	if is_shortcut_key_string(trimmed) do return true

	// Technical Classic route URLs displayed in fallback cards (Appendix B paths, never translated)
	if !strings.contains_any(trimmed, " \t\n\r") &&
	   (strings.has_prefix(trimmed, "/?app=") ||
	    strings.has_prefix(trimmed, "/at/w/") ||
	    strings.has_prefix(trimmed, "/-/") ||
	    strings.has_prefix(trimmed, "/w/")) {
		return true
	}

	// Pure numbers / counters / punctuation / symbols (no ASCII letters and no CJK Han runes)
	has_alpha_or_han := false
	for r in trimmed {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || ui.is_han_rune(r) {
			has_alpha_or_han = true
			break
		}
	}
	if !has_alpha_or_han do return true

	return false
}

@(private)
is_shortcut_key_string :: proc(s: string) -> bool {
	switch s {
	case "Enter", "Tab", "↑↓":
		return true
	}
	return ui.shortcut_is_known_label(s)
}

@(private)
is_pseudo_wrapped :: proc(s: string) -> bool {
	trimmed := strings.trim_space(s)
	if len(trimmed) == 0 do return true
	return strings.has_prefix(trimmed, "⟦") && strings.has_suffix(trimmed, "⟧")
}

// Walks the parent chain of `b` to identify overlay/chrome ownership without relying on a fixed text allowlist.
@(private)
box_chrome_owner :: proc(b: ^ui.UI_Box) -> (owner_board: string, matched: bool) {
	if b.role == .Tab {
		return "panes", true
	}
	if b.role == .Menu || b.role == .Menuitem {
		return "menu", true
	}
	cur := b
	for cur != nil {
		if cur.role == .Tab {
			return "panes", true
		}
		if cur.role == .Menu || cur.a11y_id == a11y.NODE_MENU_ROOT || cur.a11y_id == a11y.NODE_PALETTE_DIALOG {
			return "menu", true
		}
		if cur.a11y_id == a11y.NODE_TITLEBAR || cur.role == .Toolbar {
			return "titlebar", true
		}
		if cur.style.layer_index == ui.LAYER_DROPDOWN || cur.style.layer_index == ui.LAYER_CONTEXT_MENU {
			return "menu", true
		}
		cur = cur.parent
	}
	return "", false
}

@(private)
collect_store_backend_texts :: proc(store: ^proto.Stream_Store, out: ^map[string]bool) {
	add :: proc(m: ^map[string]bool, s: string) {
		if len(s) > 0 do m[s] = true
	}
	add(out, store.pi_name)
	add(out, store.user_name)
	if len(strings.trim_space(store.user_name)) > 0 {
		add(out, ui.user_avatar_initial(store.user_name))
	}
	add(out, proto.store_topic_error(store, .Sessions_List))
	add(out, proto.store_topic_error(store, .Transcript_Entries))
	add(out, proto.store_topic_error(store, .Inbox_List))
	add(out, proto.store_topic_error(store, .Files_Tree))
	add(out, proto.store_topic_error(store, .Git_Status))
	add(out, proto.store_topic_error(store, .Terminals_List))
	add(out, proto.store_topic_error(store, .Session_Info))
	add(out, proto.store_topic_error(store, .Home_Overview))
	add(out, proto.store_topic_error(store, .Settings_Overview))
	add(out, proto.store_topic_error(store, .Preferences))
	add(out, proto.store_topic_error(store, .Models_List))
	add(out, proto.store_topic_error(store, .Session_Dock))
	add(out, store.models_error)
	if store.session_dock.has_subagents {
		add(out, store.session_dock.subagents.name)
	}
	if store.transcript_has_usage {
		ctx_limit := 0
		if store.models_session == store.active_session_id && store.models_has_current {
			cur_row, _, found := ui.models_find_current(store)
			if found && cur_row.context_window > 0 {
				ctx_limit = cur_row.context_window
			}
		}
		used_str := store.transcript_usage.has_context_tokens ? ui.format_token_count(store.transcript_usage.context_tokens) : "–"
		limit_str := ctx_limit > 0 ? ui.format_token_count(ctx_limit) : "–"
		add(out, fmt.tprintf("%s/%s", used_str, limit_str))
		add(out, ui.format_cost_short(store.transcript_usage.cost_usd))
	}
	if store.models_has_current {
		add(out, store.models_current.provider)
		add(out, store.models_current.model)
		if len(store.models_current.thinking) > 0 && !ui.thinking_level_is_known(store.models_current.thinking) {
			add(out, store.models_current.thinking)
		}
	}
	for pr in store.models_providers {
		add(out, pr.provider)
		add(out, pr.name)
		add(out, pr.provider_name)
		for m in pr.models {
			add(out, m.model)
			add(out, m.name)
			if m.context_window > 0 {
				add(out, ui.format_context_window(m.context_window))
			}
		}
	}
	if store.transcript_has_run_error {
		add(out, store.transcript_run_error.reason)
		add(out, store.transcript_run_error.detail)
	}
	add(out, store.files_path)
	add(out, store.files_root_path)
	add(out, store.files_error)
	add(out, store.git_status_error)
	add(out, store.pref_language)
	for gt in store.home_things {
		add(out, gt.id)
		add(out, gt.kind)
		add(out, gt.title)
	}
	for pv in store.settings_providers {
		add(out, pv.id)
		add(out, pv.name)
		disp := len(pv.name) > 0 ? pv.name : pv.id
		if len(strings.trim_space(disp)) > 0 {
			add(out, ui.user_avatar_initial(disp))
		}
	}
	for pl in store.settings_plugins {
		add(out, pl.id)
		add(out, pl.title)
		add(out, pl.errors)
	}
	add(out, store.session_info.session)
	add(out, store.session_info.overview.model)
	add(out, store.session_info.overview.thinking)
	add(out, store.session_info.overview.working_dir)
	add(out, store.session_info.overview.branch)
	if store.session_info.overview.tokens_used > 0 {
		add(out, fmt.tprintf("%d", store.session_info.overview.tokens_used))
	}
	if store.session_info.overview.cost_usd > 0 {
		if store.session_info.overview.cost_usd < 0.01 {
			add(out, fmt.tprintf("$%.4f", store.session_info.overview.cost_usd))
		} else {
			add(out, fmt.tprintf("$%.2f", store.session_info.overview.cost_usd))
		}
	}
	if len(store.session_info.prompt) > 0 {
		piter := store.session_info.prompt
		for ln in strings.split_lines_iterator(&piter) {
			add(out, ln)
		}
	}
	for tr in store.session_info.trace {
		add(out, tr.step)
	}
	for tk in store.session_info.tasks {
		add(out, tk.id)
		add(out, tk.title)
	}
	add(out, store.open_file_path)
	add(out, store.open_file_language)
	add(out, store.open_file_error)
	add(out, store.git_branch)
	if len(store.git_base_branch) > 0 {
		add(out, store.git_base_branch)
		add(out, fmt.tprintf("→ %s", store.git_base_branch))
	}
	for f in store.files_entries {
		add(out, f.name)
		add(out, f.path)
	}
	for cf in store.git_changed_files {
		add(out, cf.path)
		if len(cf.previous) > 0 {
			add(out, cf.previous)
		}
	}
	for fl in store.git_changed_folders {
		add(out, fl.path)
	}
	for cm in store.git_commits {
		add(out, cm.id)
		add(out, cm.short)
		add(out, cm.title)
		add(out, cm.author)
	}
	for tm in store.terminals {
		add(out, tm.id)
		add(out, tm.title)
	}
	if len(store.open_file_content) > 0 {
		iter := store.open_file_content
		for ln in strings.split_lines_iterator(&iter) {
			add(out, ln)
		}
	}
	for p in store.projects {
		add(out, p.id)
		add(out, p.name)
	}
	for s in store.sessions {
		add(out, s.id)
		add(out, s.title)
		add(out, s.project_name)
	}
	for e in store.transcript_entries {
		add(out, e.text)
		if e.role != "user" && e.role != "tool" && len(e.text) > 0 {
			add(out, ui.md_plain_text(e.text))
		}
		add(out, e.thinking)
		add(out, e.tool_name)
	}
	for q in store.transcript_queue {
		add(out, q.text)
		add(out, q.author)
	}
	for w in store.inbox_waiting {
		add(out, w.id)
		add(out, w.title)
		add(out, w.summary)
		add(out, w.why)
		add(out, w.asker)
		add(out, w.question)
		for ch in w.choices {
			add(out, ch)
		}
		add(out, w.session_title)
	}
	for h in store.inbox_history {
		add(out, h.id)
		add(out, h.title)
		add(out, h.why)
		add(out, h.asker)
		add(out, h.by)
		add(out, h.answer)
		add(out, h.session_title)
	}
}

@(private)
collect_frame_texts :: proc(sh: ^ui.Shell, include_draw_list: bool, out: ^[dynamic]string) {
	clear(out)
	if include_draw_list {
		for cmd in sh.draw_list.cmds {
			if cmd.kind != .Text do continue
			s := ui.draw_list_text_slice(&sh.draw_list, cmd.text)
			if len(s) > 0 {
				append(out, s)
			}
		}
	}
	for _, b in sh.ui.box_cache {
		if b.last_frame_touched != sh.ui.frame_index do continue
		if len(b.text) > 0 {
			append(out, b.text)
		}
		if len(b.aria.label) > 0 {
			append(out, b.aria.label)
		}
		if b.custom_draw == ui.ui_text_input_custom_draw && b.custom_user != nil {
			td := (^ui.Text_Input_Draw_Data)(b.custom_user)
			if len(td.placeholder) > 0 {
				append(out, td.placeholder)
			}
		}
	}
}

@(test)
test_honesty_empty_store_and_pseudo_locale :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	fake_hits := make([]bool, len(FAKE_DATA_EXEMPTIONS))
	defer delete(fake_hits)
	untr_hits := make([]bool, len(UNTRANSLATED_EXEMPTIONS))
	defer delete(untr_hits)

	texts := make([dynamic]string)
	defer delete(texts)

	check_fake_board :: proc(
		t: ^testing.T,
		sh: ^ui.Shell,
		board: string,
		locale_name: string,
		texts: ^[dynamic]string,
		backend_texts: ^map[string]bool,
		fake_hits: []bool,
	) {
		collect_frame_texts(sh, include_draw_list = true, out = texts)
		for txt in texts^ {
			if strings.has_prefix(txt, "__test_") do continue
			if backend_texts != nil && backend_texts[txt] do continue
			for f in FORBIDDEN_FAKE_TEXTS {
				if !strings.contains(txt, f) do continue
				exempted := false
				for ex, ei in FAKE_DATA_EXEMPTIONS {
					if ex.board == board && ex.text == f {
						fake_hits[ei] = true
						exempted = true
						break
					}
				}
				if !exempted {
					testing.expectf(t, false, "[FAKE %s] board=%s forbidden=%q in=%q", locale_name, board, f, txt)
				}
			}
		}
	}

	check_pseudo_board :: proc(
		t: ^testing.T,
		sh: ^ui.Shell,
		owner_board: string,
		screen_label: string,
		backend_texts: ^map[string]bool,
		untr_hits: []bool,
	) {
		for _, b in sh.ui.box_cache {
			if b.last_frame_touched != sh.ui.frame_index do continue

			candidates: [3]string
			n := 0
			if len(b.text) > 0 {
				candidates[n] = b.text; n += 1
			}
			if len(b.aria.label) > 0 {
				candidates[n] = b.aria.label; n += 1
			}
			if b.custom_draw == ui.ui_text_input_custom_draw && b.custom_user != nil {
				td := (^ui.Text_Input_Draw_Data)(b.custom_user)
				if len(td.placeholder) > 0 {
					candidates[n] = td.placeholder; n += 1
				}
			}

			for ci in 0 ..< n {
				s := candidates[ci]
				if is_pseudo_wrapped(s) || is_allowed_untranslated(s, &sh.catalog) {
					continue
				}
				if backend_texts != nil && backend_texts[s] {
					continue
				}
				// Boxes owned directly by `shell.odin` / `widgets.odin` are NEVER exempted.
				// Note: when rail is collapsed on non-coding routes, `titlebar.odin` (C4) renders
				// its own toggle button inside the top titlebar band (`y1 <= 60dp`).
				in_titlebar_toggle := b.a11y_id == a11y.NODE_BTN_TOGGLE_RAIL && b.rect.y1 <= 60.0
				if !in_titlebar_toggle && (b.a11y_id == a11y.NODE_ROOT ||
				   b.a11y_id == a11y.NODE_SIDEBAR ||
				   b.a11y_id == a11y.NODE_BTN_SIDEBAR_SEARCH ||
				   b.a11y_id == a11y.NODE_BTN_SIDEBAR_INBOX ||
				   b.a11y_id == a11y.NODE_BTN_NEW_SESSION ||
				   b.a11y_id == a11y.NODE_BTN_TOGGLE_RAIL ||
				   b.a11y_id == a11y.NODE_SESSION_LIST ||
				   b.a11y_id == a11y.NODE_CONTENT_POD ||
				   b.a11y_id == a11y.NODE_BTN_FALLBACK_CLASSIC ||
				   b.role == .Status) {
					testing.expectf(t, false, "[UNTRANSLATED SHELL/WIDGET] screen=%s text=%q a11y=%d", screen_label, s, b.a11y_id)
					continue
				}

				eff_board := owner_board
				if tb_board, is_tb := box_chrome_owner(b); is_tb {
					eff_board = tb_board
				}

				exempted := false
				if len(eff_board) > 0 {
					for ex, ei in UNTRANSLATED_EXEMPTIONS {
						if ex.board == eff_board {
							untr_hits[ei] = true
							exempted = true
							break
						}
					}
				}
				if !exempted {
					testing.expectf(t, false, "[UNTRANSLATED] screen=%s owner=%q text=%q", screen_label, eff_board, s)
				}
			}
		}
	}

	run_screen :: proc(
		t: ^testing.T,
		sh: ^ui.Shell,
		store: ^proto.Stream_Store,
		tree: ^a11y.Tree,
		board_name: string,
		owner_board: string,
		t_now: ^f64,
		texts: ^[dynamic]string,
		backend_texts: ^map[string]bool,
		fake_hits: []bool,
		untr_hits: []bool,
	) {
		ui.shell_set_pseudo_locale(sh, false)
		ui.shell_set_language_pref(sh, .En)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_fake_board(t, sh, board_name, "en", texts, backend_texts, fake_hits)

		ui.shell_set_language_pref(sh, .Zh_Hans)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_fake_board(t, sh, board_name, "zh-Hans", texts, backend_texts, fake_hits)

		ui.shell_set_language_pref(sh, .En)
		ui.shell_set_pseudo_locale(sh, true)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_pseudo_board(t, sh, owner_board, board_name, backend_texts, untr_hits)
		ui.shell_set_pseudo_locale(sh, false)
	}

	backend_texts := make(map[string]bool)
	defer delete(backend_texts)

	t_now: f64 = 1.0

	// 1. Fallback_Classic (shell.odin + widgets.odin + titlebar.odin only; ZERO shell exemptions!)
	store.route_kind = .Fallback_Classic
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// Also check collapsed rail & connected empty rail state on Fallback_Classic (zero shell exemptions).
	sh.rail_collapsed = true
	store.connected = true
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	sh.rail_collapsed = false
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	store.connected = false

	// 2. Coding_Session: every Pane_Kind isolated in a single pane
	store.route_kind = .Coding_Session
	for pk in ui.Pane_Kind {
		ui.panes_set_single_group(&sh.panes, {pk}, pk)

		owner := "board_coding"
		#partial switch pk {
		case .Markdown, .Canvas, .Html_Widget, .Session_Info:
			owner = "board_collab"
		}

		bname := fmt.tprintf("Coding/%v", pk)
		run_screen(t, &sh, &store, &tree, bname, owner, &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	}

	// 3. Start_Project & Home_Launcher
	store.route_kind = .Start_Project
	run_screen(t, &sh, &store, &tree, "Start_Project", "board_home", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	store.route_kind = .Home_Launcher
	run_screen(t, &sh, &store, &tree, "Home_Launcher", "board_home", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// 4. Plugins_Page
	store.route_kind = .Plugins_Page
	run_screen(t, &sh, &store, &tree, "Plugins_Page", "board_settings", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// Reset background coding pane to clean `.Session_Settings` so Settings/Account overlays
	// only attribute their own board's fake data (not an unrelated background pane).
	ui.panes_set_single_group(&sh.panes, {.Session_Settings}, .Session_Settings)

	// 5. Settings_Center: every Settings_Section
	store.route_kind = .Settings_Center
	for sec in ui.Settings_Section {
		sh.settings_section = sec
		sh.modal_open_time_s = t_now
		bname := fmt.tprintf("Settings/%v", sec)
		run_screen(t, &sh, &store, &tree, bname, "board_settings", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	}

	// 6. Account_Modal: every Account_Section
	store.route_kind = .Account_Modal
	for asec in ui.Account_Section {
		sh.account_section = asec
		sh.modal_open_time_s = t_now
		bname := fmt.tprintf("Account/%v", asec)
		run_screen(t, &sh, &store, &tree, bname, "board_settings", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	}

	// 7. Inbox: empty Waiting + empty History
	store.route_kind = .Inbox
	sh.inbox_history_tab = false
	run_screen(t, &sh, &store, &tree, "Inbox/Empty_Waiting", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	sh.inbox_history_tab = true
	run_screen(t, &sh, &store, &tree, "Inbox/Empty_History", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// 8. Inbox with real request kinds: `pi.things.question` (free-text, choices, read-only), `pi.things.elevation`, history, and Chat inline cards
	sh.inbox_history_tab = false
	proto.store_begin_topic_sub(&store, .Inbox_List, "s2")
	q_snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":3,"waiting":[{"id":"__test_id_q__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.question","title":"__test_req_q__","question":"__test_req_q__","why":"__test_why_q__","asker":"__test_asker_q__","canAnswer":true,"anchor":{"session":"__test_sid_q__","conversation":"__test_c__","entryId":"__test_e__"},"createdAt":0},{"id":"__test_id_qch__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.question","title":"__test_req_qch__","question":"__test_req_qch__","choices":["__test_opt1__","__test_opt2__"],"canAnswer":true,"createdAt":0},{"id":"__test_id_qro__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.question","title":"__test_req_qro__","question":"__test_req_qro__","canAnswer":false,"createdAt":0}],"history":[{"id":"__test_id_hq__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.question","title":"__test_hist_q__","outcome":"resolved","by":"__test_by__","answer":"__test_ans__","asker":"__test_asker_q__","why":"__test_hwhy__","anchor":{"session":"__test_sid_q__","conversation":"__test_c__","entryId":"__test_e__"},"resolvedAt":0},{"id":"__test_id_he__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.elevation","title":"__test_hist_e__","outcome":"resolved","by":"__test_by__","resolvedAt":0}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)q_snap, true)
	ui.shell_set_inbox_selected_id(&sh, "__test_id_q__")
	run_screen(t, &sh, &store, &tree, "Inbox/Question", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	ui.shell_set_inbox_selected_id(&sh, "__test_id_qch__")
	run_screen(t, &sh, &store, &tree, "Inbox/QuestionChoices", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	ui.shell_set_inbox_selected_id(&sh, "__test_id_qro__")
	run_screen(t, &sh, &store, &tree, "Inbox/QuestionReadOnly", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	sh.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&sh, "__test_id_hq__")
	run_screen(t, &sh, &store, &tree, "Inbox/HistoryQuestion", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	ui.shell_set_inbox_selected_id(&sh, "__test_id_he__")
	run_screen(t, &sh, &store, &tree, "Inbox/HistoryElevation", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// Chat inline waiting + settled request cards under pseudo-locale
	sh.inbox_history_tab = false
	store.route_kind = .Coding_Session
	proto.store_set_active_session(&store, "__test_sid_q__")
	proto.store_begin_topic_sub(&store, .Transcript_Entries, "s3")
	tr_snap := `{"kind":"snap","subId":"s3","topic":"transcript.entries","data":{"session":"__test_sid_q__","conversation":"__test_c__","run":"idle","entries":[{"id":"__test_e__","role":"assistant","text":"__test_msg__"}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)tr_snap, true)
	collect_store_backend_texts(&store, &backend_texts)
	ui.panes_set_single_group(&sh.panes, {.Chat}, .Chat)
	run_screen(t, &sh, &store, &tree, "Coding/ChatInlineRequests", "board_coding", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	store.route_kind = .Inbox

	e_snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"__test_id_e__","sessionId":"__test_sid_e__","sessionTitle":"__test_sess_e__","kind":"pi.things.elevation","title":"__test_req_e__","summary":"__test_sum_e__","createdAt":0}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)e_snap, true)
	ui.shell_set_inbox_selected_id(&sh, "__test_id_e__")
	run_screen(t, &sh, &store, &tree, "Inbox/Elevation", "board_inbox", &t_now, &texts, &backend_texts, fake_hits, untr_hits)

	// 9. Verify shell toast states (Pending, Sending, Not_Sent) have ZERO untranslated strings under pseudo-locale.
	store.route_kind = .Fallback_Classic
	ui.shell_set_pseudo_locale(&sh, true)
	ui.shell_start_inbox_decline(&sh, &store, "__test_id_e__")
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Pending", &backend_texts, untr_hits)

	// Flush while disconnected -> `.Not_Sent` with Retry button
	ui.shell_flush_pending_decline(&sh, &store)
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Not_Sent", &backend_texts, untr_hits)

	// Connect + retry -> `.Sending`
	store.connected = true
	store.hello_valid = true
	ui.shell_retry_inbox_decline(&sh, &store)
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Sending", &backend_texts, untr_hits)
	ui.shell_set_pseudo_locale(&sh, false)
	ui.shell_undo_inbox_decline(&sh)
	store.connected = false
	store.hello_valid = false

	// 10. C0.8: Context menus (Quick, Board2, Session, Add View) + ALL submenus on a clean Fallback_Classic background
	expand_submenu_by_id :: proc(sh: ^ui.Shell, level: int, target: ui.Menu_Submenu_Id, t_now: ^f64) -> bool {
		if ui.menu_expand_submenu(&sh.menu, level, target, 1440, 900, t_now^, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n) {
			t_now^ += 0.05
			return true
		}
		return false
	}

	store.route_kind = .Fallback_Classic
	// Quick menu + all submenus (Theme -> Dark / Light, Backdrop, Split, Add View, Workspace)
	sh.menu.in_coding = true
	sh.menu.can_zoom_pane = true
	sh.menu.can_close_pane = true
	ui.menu_open_quick(&sh.menu, {200, 120}, 1440, 900, t_now, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n, false)
	run_screen(t, &sh, &store, &tree, "Menu/Quick", "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	for sub in ([?]ui.Menu_Submenu_Id{.Sub_Theme, .Sub_Backdrop, .Sub_Split, .Sub_Add_View, .Sub_Workspace}) {
		if expand_submenu_by_id(&sh, 0, sub, &t_now) {
			run_screen(t, &sh, &store, &tree, fmt.tprintf("Menu/Quick/%v", sub), "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
			if sub == .Sub_Theme {
				for th_sub in ([?]ui.Menu_Submenu_Id{.Sub_Theme_Dark, .Sub_Theme_Light}) {
					if expand_submenu_by_id(&sh, 1, th_sub, &t_now) {
						run_screen(t, &sh, &store, &tree, fmt.tprintf("Menu/Quick/%v", th_sub), "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
					}
				}
			}
		}
	}
	_ = ui.menu_close(&sh.menu)

	// Board2 quick menu (with search)
	ui.menu_open_quick(&sh.menu, {200, 120}, 1440, 900, t_now, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n, true)
	run_screen(t, &sh, &store, &tree, "Menu/Board2", "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	_ = ui.menu_close(&sh.menu)

	// Session context menu
	ui.menu_open_session_context(&sh.menu, {200, 120}, 1440, 900, t_now, "ses_1", false, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
	run_screen(t, &sh, &store, &tree, "Menu/Session", "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	_ = ui.menu_close(&sh.menu)

	// Add View menu
	ui.menu_open_add_view(&sh.menu, {200, 120}, 1440, 900, t_now, sh.theme.id, sh.backdrop, sh.rail_collapsed, &sh.catalog, &sh.i18n)
	run_screen(t, &sh, &store, &tree, "Menu/Add_View", "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
	_ = ui.menu_close(&sh.menu)

	// 11. C0.8: Command Palette — every Palette_Page (plus Root with search query)
	for pg in ui.Palette_Page {
		ui.palette_open(&sh.palette, t_now, sh.theme.id, &store, &sh.catalog, &sh.i18n, pg)
		run_screen(t, &sh, &store, &tree, fmt.tprintf("Palette/%v", pg), "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
		if pg == .Root {
			ui.shell_insert_text(&sh, &store, "glass")
			run_screen(t, &sh, &store, &tree, "Palette/Root_Query", "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
		}
		_ = ui.palette_close(&sh.palette)
	}

	// 12. C0.8: Every Dropdown_Kind
	for dk in ui.Dropdown_Kind {
		if dk == .None do continue
		ui.dropdown_open(&sh.dropdown, dk, ui.Rect{300, 400, 460, 428}, 1440, 900, t_now, "", &store, &sh.i18n, sh.send_mode)
		run_screen(t, &sh, &store, &tree, fmt.tprintf("Dropdown/%v", dk), "menu", &t_now, &texts, &backend_texts, fake_hits, untr_hits)
		ui.dropdown_close(&sh.dropdown)
	}

	// 13. C0.8: Populated screens using shared `plugin/test/fixtures/*.json`
	pop_store: proto.Stream_Store
	proto.store_init(&pop_store)
	defer proto.store_destroy(&pop_store)
	pop_store.connected = true
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"hello","v":1,"p4":"1.11.0","piName":"__test_pi__","rootWorkspace":"ws_root"}`), true)
	sub_s := proto.build_sub_sessions(&pop_store)
	delete(sub_s)
	sub_i := proto.build_sub_inbox(&pop_store)
	delete(sub_i)
	sub_t := proto.build_sub_transcript(&pop_store, "ses_alpha_1", "1")
	delete(sub_t)
	proto.store_set_active_session(&pop_store, "ses_alpha_1")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_SESSIONS_LIST, true)
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_INBOX_LIST, true)
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_TRANSCRIPT_ENTRIES, true)

	pop_backend := make(map[string]bool)
	defer delete(pop_backend)
	collect_store_backend_texts(&pop_store, &pop_backend)

	// Populated Coding/Chat with real user + assistant(thinking) + tool entries
	pop_store.route_kind = .Coding_Session
	ui.panes_set_single_group(&sh.panes, {.Chat}, .Chat)
	ui.shell_set_thinking_expanded(&sh, "2", true)
	ui.shell_set_tool_expanded(&sh, "3", true)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Chat_Fixture", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// K8: Honesty & pseudo-locale check across Changes, Files, Terminals (populated, empty, loading, failed, unavailable, noRepository, binary, truncated)
	sub_gs := proto.build_sub_git_status(&pop_store, "ses_alpha_1", .Uncommitted)
	delete(sub_gs)
	sub_ft := proto.build_sub_files_tree(&pop_store, "ses_alpha_1", "")
	delete(sub_ft)
	sub_tm := proto.build_sub_terminals_list(&pop_store, "ses_alpha_1")
	delete(sub_tm)

	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_GIT_STATUS, true)
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_FILES_TREE, true)
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_TERMINALS_LIST, true)
	fr_call := proto.build_call_files_read(&pop_store, "ses_alpha_1", "/repo/README.md")
	delete(fr_call)
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_FILES_READ, true)
	collect_store_backend_texts(&pop_store, &pop_backend)

	ui.panes_set_single_group(&sh.panes, {.Changes}, .Changes)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_Fixture", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// Changes: noRepository, unavailable, empty, loading, failed
	pop_store.git_status_state = .No_Repository
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_NoRepo", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.git_status_state = .Unavailable
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_Unavailable", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.git_status_state = .Normal
	proto.store_clear_topic_data(&pop_store, .Git_Status)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_Empty", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Git_Status].status = .Loading
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_Loading", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Git_Status].status = .Failed
	run_screen(t, &sh, &pop_store, &tree, "Coding/Changes_Failed", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Git_Status].status = .Ready

	// Files: populated, binary, truncated, failed read, unavailable folder, empty folder, loading
	ui.panes_set_single_group(&sh.panes, {.Files}, .Files)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Fixture", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.open_file_truncated = true
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Truncated", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.open_file_truncated = false
	pop_store.open_file_binary = true
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Binary", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.open_file_binary = false
	pop_store.open_file_status = .Failed
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_ReadFailed", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.open_file_status = .Ready
	pop_store.files_state = .Unavailable
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Unavailable", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.files_state = .Normal
	proto.store_clear_topic_data(&pop_store, .Files_Tree)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Empty", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Files_Tree].status = .Loading
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Loading", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Files_Tree].status = .Failed
	run_screen(t, &sh, &pop_store, &tree, "Coding/Files_Failed", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// Terminals: populated, empty, unavailable, loading, failed
	ui.panes_set_single_group(&sh.panes, {.Terminals}, .Terminals)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Terminals_Fixture", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.terminals_state = .Unavailable
	run_screen(t, &sh, &pop_store, &tree, "Coding/Terminals_Unavailable", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.terminals_state = .Normal
	proto.store_clear_topic_data(&pop_store, .Terminals_List)
	run_screen(t, &sh, &pop_store, &tree, "Coding/Terminals_Empty", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Terminals_List].status = .Loading
	run_screen(t, &sh, &pop_store, &tree, "Coding/Terminals_Loading", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Terminals_List].status = .Failed
	run_screen(t, &sh, &pop_store, &tree, "Coding/Terminals_Failed", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	ui.panes_set_single_group(&sh.panes, {.Chat}, .Chat)

	// Populated Inbox Waiting & History from fixture
	pop_store.route_kind = .Inbox
	sh.inbox_history_tab = false
	ui.shell_set_inbox_selected_id(&sh, "req_question_1")
	run_screen(t, &sh, &pop_store, &tree, "Inbox/Waiting_Fixture_Q", "board_inbox", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	ui.shell_set_inbox_selected_id(&sh, "req_elevation_1")
	run_screen(t, &sh, &pop_store, &tree, "Inbox/Waiting_Fixture_E", "board_inbox", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	sh.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&sh, "req_hist_approved")
	run_screen(t, &sh, &pop_store, &tree, "Inbox/History_Fixture", "board_inbox", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	sh.inbox_history_tab = false

	// E9 + H4: Verify populated Inbox, Chat, and Sidebar Sessions subscription-error banners + Retry buttons use i18n keys cleanly.
	err_sess := `{"kind":"error","subId":"s1","code":"unavailable","message":"__test_err_sess__"}`
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)err_sess, true)
	err_inb := `{"kind":"error","subId":"s2","code":"unavailable","message":"__test_err_inb__"}`
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)err_inb, true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	pop_store.route_kind = .Inbox
	run_screen(t, &sh, &pop_store, &tree, "Inbox/Error_Banner", "board_inbox", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	err_tr := `{"kind":"error","subId":"s3","code":"internal","message":"__test_err_tr__"}`
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)err_tr, true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	pop_store.route_kind = .Coding_Session
	run_screen(t, &sh, &pop_store, &tree, "Coding/Chat_Error_Banner", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// M7: Honesty & pseudo-locale audit across ALL new S2-D screens (Home, Providers, Plugins, Preferences, Session Info)
	proto.store_begin_topic_sub(&pop_store, .Home_Overview, "s7")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_HOME_OVERVIEW, true)
	proto.store_begin_topic_sub(&pop_store, .Settings_Overview, "s9")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_SETTINGS_OVERVIEW_PLUGINS, true)
	proto.store_begin_topic_sub(&pop_store, .Session_Info, "s10")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_SESSION_INFO, true)
	proto.store_begin_topic_sub(&pop_store, .Preferences, "s11")
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"snap","subId":"s11","topic":"preferences","data":{"language":null}}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)

	// Home (populated, unavailable, empty, loading, failed)
	pop_store.route_kind = .Home_Launcher
	run_screen(t, &sh, &pop_store, &tree, "Home/Live_Populated", "board_home", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.home_things_state = .Unavailable
	run_screen(t, &sh, &pop_store, &tree, "Home/Global_Unavailable", "board_home", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.home_things_state = .Normal
	pop_store.settings_has_providers = false
	run_screen(t, &sh, &pop_store, &tree, "Home/Providers_NoAccess", "board_home", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.settings_has_providers = true

	// Settings -> Model Providers (populated, empty, no-access)
	pop_store.route_kind = .Settings_Center
	sh.settings_section = .Providers
	run_screen(t, &sh, &pop_store, &tree, "Settings/Providers_Live", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.settings_has_providers = false
	run_screen(t, &sh, &pop_store, &tree, "Settings/Providers_NoAccess", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.settings_has_providers = true

	// Plugins (owner populated, confirm-disable-self modal, restart notice, disconnected mid-apply, non-owner)
	pop_store.route_kind = .Plugins_Page
	run_screen(t, &sh, &pop_store, &tree, "Plugins/Owner_Populated", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	sh.plugin_confirm_disable_self = true
	run_screen(t, &sh, &pop_store, &tree, "Plugins/Confirm_Disable_Self", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	sh.plugin_confirm_disable_self = false
	sh.plugin_restart_needed = true
	sh.plugin_apply_disconnected = true
	run_screen(t, &sh, &pop_store, &tree, "Plugins/Restart_And_Disc", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	sh.plugin_restart_needed = false
	sh.plugin_apply_disconnected = false
	pop_store.settings_has_plugins = false
	run_screen(t, &sh, &pop_store, &tree, "Plugins/NonOwner", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.settings_has_plugins = true

	// Account -> Preferences (system, other language, unavailable)
	pop_store.route_kind = .Account_Modal
	sh.account_section = .Preferences
	run_screen(t, &sh, &pop_store, &tree, "Account/Preferences_System", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"ops","subId":"s11","ops":[{"op":"replace_preferences","language":"ja"}]}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	run_screen(t, &sh, &pop_store, &tree, "Account/Preferences_OtherLang", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Preferences].status = .Failed
	run_screen(t, &sh, &pop_store, &tree, "Account/Preferences_Unavailable", "board_settings", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.topics[.Preferences].status = .Ready

	// Session Info (all 4 tabs + unavailable + loading + failed)
	pop_store.route_kind = .Coding_Session
	ui.panes_set_single_group(&sh.panes, {.Session_Info}, .Session_Info)
	for tab in ui.Session_Info_Tab {
		sh.session_info_tab = tab
		run_screen(t, &sh, &pop_store, &tree, fmt.tprintf("Coding/SessionInfo_%v", tab), "board_collab", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	}
	pop_store.session_info.state = .Unavailable
	run_screen(t, &sh, &pop_store, &tree, "Coding/SessionInfo_Unavailable", "board_collab", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.session_info.state = .Normal

	// S4-A: Honesty & pseudo-locale audit for Composer model/thinking bar, Model/Thinking dropdowns,
	// 4 new Palette subpages, Compacting bar, and Run Error card.
	pop_store.route_kind = .Coding_Session
	ui.panes_set_single_group(&sh.panes, {.Chat}, .Chat)
	proto.store_set_active_session(&pop_store, "ses_live")
	proto.store_begin_topic_sub(&pop_store, .Models_List, "s1")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_MODELS_LIST, true)
	proto.store_begin_topic_sub(&pop_store, .Transcript_Entries, "s2")
	_ = proto.parse_stream_frame(&pop_store, SHARED_FIXTURE_TRANSCRIPT_FAILED, true)
	collect_store_backend_texts(&pop_store, &pop_backend)

	run_screen(t, &sh, &pop_store, &tree, "Coding/S4A_Models_And_RunFailed", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// Compacting bar
	sh.compact_calls[strings.clone("c_honesty_cmp")] = strings.clone("ses_live")
	run_screen(t, &sh, &pop_store, &tree, "Coding/S4A_Compacting", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	if ck, cv := delete_key(&sh.compact_calls, "c_honesty_cmp"); len(ck) > 0 {
		delete(ck)
		delete(cv)
	}

	// Model & Thinking dropdowns populated (including unknown level & partial loading)
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"ops","subId":"s1","ops":[{"op":"replace_models","session":"ses_live","current":{"provider":"prov_faux","model":"faux-thinking","thinking":"turbo"},"canSet":true,"partial":true,"providers":[{"provider":"prov_faux","name":"Faux","providerName":"Faux","models":[{"model":"faux-thinking","name":"faux-thinking","reasoning":true,"contextWindow":128000}]}]}]}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	ui.dropdown_open(&sh.dropdown, .Model, ui.Rect{300, 820, 460, 844}, 1440, 900, t_now, "", &pop_store, &sh.i18n, sh.send_mode, "ses_live")
	run_screen(t, &sh, &pop_store, &tree, "Dropdown/S4A_Model_Populated", "menu", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	ui.dropdown_close(&sh.dropdown)

	ui.dropdown_open(&sh.dropdown, .Thinking_Level, ui.Rect{470, 820, 580, 844}, 1440, 900, t_now, "", &pop_store, &sh.i18n, sh.send_mode, "ses_live")
	run_screen(t, &sh, &pop_store, &tree, "Dropdown/S4A_Thinking_Unknown", "menu", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	ui.dropdown_close(&sh.dropdown)

	// New Palette subpages populated
	for pg in ([?]ui.Palette_Page{.Change_Model, .Thinking_Level, .Compact_Context, .Rename_Session}) {
		ui.palette_open(&sh.palette, t_now, sh.theme.id, &pop_store, &sh.catalog, &sh.i18n, pg, "ses_live")
		run_screen(t, &sh, &pop_store, &tree, fmt.tprintf("Palette/S4A_%v", pg), "menu", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
		_ = ui.palette_close(&sh.palette)
	}

	// S4-C: Honesty & pseudo-locale audit for Queued Message bubbles (own steer, own follow-up, own empty,
	// others' with author, others' without author, offline disabled).
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"snap","subId":"s2","topic":"transcript.entries","data":{"session":"ses_live","conversation":"c1","run":"busy","entries":[{"id":"e1","role":"user","text":"__test_user_msg__"}],"queue":[{"item":10,"mode":"steer","text":"__test_own_steer__","author":"__test_me__","mine":true},{"item":11,"mode":"follow-up","text":"__test_own_fu__","mine":true},{"item":12,"mode":"follow-up","text":"","mine":true},{"item":13,"mode":"steer","text":"__test_other_author__","author":"__test_pat__","mine":false},{"item":14,"mode":"follow-up","text":"__test_other_anon__","mine":false}]}}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	run_screen(t, &sh, &pop_store, &tree, "Coding/S4C_Queued_Messages", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.connected = false
	run_screen(t, &sh, &pop_store, &tree, "Coding/S4C_Queued_Offline", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)
	pop_store.connected = true

	// S6-B: Honesty & pseudo-locale audit for Floating Dock capsules (Subagents running/resting/single/failed,
	// Elevations, Share), Composer Footer usage figures + (sub), and Editor right-click menu.
	proto.store_begin_topic_sub(&pop_store, .Session_Dock, "s12")
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"ops","subId":"s1","ops":[{"op":"replace_models","session":"ses_live","current":{"provider":"prov_faux","model":"faux-thinking","thinking":"high","billing":"subscription"},"canSet":true,"providers":[{"provider":"prov_faux","name":"Faux","providerName":"Faux","models":[{"model":"faux-thinking","name":"faux-thinking","reasoning":true,"contextWindow":1000000}]}]}]}`), true)
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"snap","subId":"s2","topic":"transcript.entries","data":{"session":"ses_live","conversation":"c1","run":"busy","entries":[{"id":"e1","role":"user","text":"__test_user_msg__"}],"usage":{"contextTokens":124000,"cacheHitRate":0.97,"costUsd":1.37}}}`), true)
	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"snap","subId":"s12","topic":"session.dock","data":{"session":"ses_live","subagents":{"total":5,"running":4,"failed":1},"elevations":2}}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	run_screen(t, &sh, &pop_store, &tree, "Coding/S6B_Dock_And_Usage_Busy", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"ops","subId":"s12","ops":[{"op":"replace_dock","session":"ses_live","subagents":{"total":8,"running":0,"failed":0},"elevations":0}]}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	run_screen(t, &sh, &pop_store, &tree, "Coding/S6B_Dock_Resting_Count", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	_ = proto.parse_stream_frame(&pop_store, transmute([]u8)string(`{"kind":"ops","subId":"s12","ops":[{"op":"replace_dock","session":"ses_live","subagents":{"total":1,"running":0,"failed":0,"name":"__test_sub_solo__"},"elevations":1}]}`), true)
	collect_store_backend_texts(&pop_store, &pop_backend)
	run_screen(t, &sh, &pop_store, &tree, "Coding/S6B_Dock_Single_Named", "board_coding", &t_now, &texts, &pop_backend, fake_hits, untr_hits)

	// Verify NO exemption entry is stale (tables may only shrink, never retain obsolete entries).
	for ex, ei in FAKE_DATA_EXEMPTIONS {
		testing.expectf(t, fake_hits[ei], "stale FAKE_DATA_EXEMPTION (remove it!): board=%s text=%q owner=%s", ex.board, ex.text, ex.owner)
	}
	for ex, ei in UNTRANSLATED_EXEMPTIONS {
		testing.expectf(t, untr_hits[ei], "stale UNTRANSLATED_EXEMPTION (remove it!): board=%s owner=%s", ex.board, ex.owner)
	}
}

// ============================================================================
// SD-A A11: Shell Chrome Interactive Click Traversal (every new rail row, footer
// button, and titlebar right control must produce a real observable effect).
// ============================================================================
@(test)
test_honesty_sda_shell_chrome_click_traversal :: proc(t: ^testing.T) {
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)
	ui.shell_set_language_pref(&sh, .En)

	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)
	store.connected = true
	_ = proto.parse_stream_frame(&store, transmute([]u8)string(`{"kind":"hello","v":1,"p4":"1.11.0","userName":"Ann","rootWorkspace":"ws_root"}`), true)
	sub_s := proto.build_sub_sessions(&store)
	delete(sub_s)
	_ = proto.parse_stream_frame(&store, transmute([]u8)string(`{"kind":"snap","subId":"s1","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"pi-roam-odin"}],"rows":[{"id":"ses_1","title":"First","projectId":"p1","run":"idle","updatedAt":1766563200000},{"id":"ses_2","title":"Second","projectId":"p1","run":"busy","updatedAt":1766563300000}]}}`), true)
	store.route_kind = .Coding_Session
	proto.store_set_active_session(&store, "ses_1")

	tree: a11y.Tree
	defer a11y.tree_destroy(&tree)

	find_box :: proc(sh: ^ui.Shell, id: string) -> ^ui.UI_Box {
		for _, b in sh.ui.box_cache {
			if b.last_frame_touched != sh.ui.frame_index do continue
			seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
			if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, id)) do return b
		}
		return nil
	}

	click_box :: proc(sh: ^ui.Shell, store: ^proto.Stream_Store, tree: ^a11y.Tree, id: string, now: ^f64) -> bool {
		ui.shell_layout_and_build(sh, store, tree, now^)
		now^ += 0.02
		b := find_box(sh, id)
		if b == nil do return false
		cx := (b.rect.x0 + b.rect.x1) * 0.5
		cy := (b.rect.y0 + b.rect.y1) * 0.5
		_ = ui.shell_handle_pointer(sh, store, tree, ui.Pointer_Input{phase = 0, x = cx, y = cy, timestamp_s = now^})
		now^ += 0.02
		_ = ui.shell_handle_pointer(sh, store, tree, ui.Pointer_Input{phase = 1, button = 1, x = cx, y = cy, timestamp_s = now^})
		now^ += 0.02
		_ = ui.shell_handle_pointer(sh, store, tree, ui.Pointer_Input{phase = 2, button = 1, x = cx, y = cy, timestamp_s = now^})
		now^ += 0.02
		ui.shell_layout_and_build(sh, store, tree, now^)
		now^ += 0.02
		return true
	}

	drain_msgs :: proc(sh: ^ui.Shell) -> int {
		n := len(sh.effects.page_messages)
		for m in sh.effects.page_messages do delete(m)
		clear(&sh.effects.page_messages)
		return n
	}

	now: f64 = 1.0
	ui.shell_layout_and_build(&sh, &store, &tree, now)
	_ = drain_msgs(&sh)

	// 1. Expanded rail rows: New, Search, Project fold, Session row, Archive
	testing.expect(t, click_box(&sh, &store, &tree, "##rail_new_btn", &now), "click ##rail_new_btn")
	testing.expect(t, drain_msgs(&sh) > 0, "New row must emit navigation to ~new")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_search_btn", &now), "click ##rail_search_btn")
	testing.expect(t, sh.palette.open, "Search row must open Command Palette")
	_ = ui.palette_close(&sh.palette)

	testing.expect(t, click_box(&sh, &store, &tree, "##proj_row_0", &now), "click ##proj_row_0")
	testing.expect(t, sh.collapsed_projects["p1"], "Project row must collapse project")
	testing.expect(t, click_box(&sh, &store, &tree, "##proj_row_0", &now), "click ##proj_row_0 again")
	testing.expect(t, !sh.collapsed_projects["p1"], "Project row must expand project")

	testing.expect(t, click_box(&sh, &store, &tree, "##sess_row_ses_2_1", &now), "click session row")
	testing.expect(t, drain_msgs(&sh) > 0, "Session row must emit navigation")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_archive", &now), "click ##rail_archive")
	testing.expect(t, sh.archive_expanded, "Archive row must toggle archive_expanded")
	// B1: Expanding Archive must render visible archive state (empty notice + "View all in Classic" button).
	ui.shell_layout_and_build(&sh, &store, &tree, now)
	arch_empty_b := find_box(&sh, "##rail_arch_empty")
	arch_classic_b := find_box(&sh, "##rail_arch_classic")
	testing.expect(t, arch_empty_b != nil && len(arch_empty_b.text) > 0, "Expanded empty Archive must render visible empty notice")
	testing.expect(t, arch_classic_b != nil && len(arch_classic_b.text) > 0, "Expanded Archive must render View all in Classic row")
	testing.expect(t, click_box(&sh, &store, &tree, "##rail_arch_classic", &now), "click ##rail_arch_classic")
	testing.expect(t, drain_msgs(&sh) > 0, "View all in Classic must emit Classic toggle/navigation")

	// 2. Expanded rail footer: Home, Inbox, Settings, Collapse
	testing.expect(t, click_box(&sh, &store, &tree, "##rail_home_btn", &now), "click ##rail_home_btn")
	testing.expect(t, drain_msgs(&sh) > 0, "Rail Home button must emit navigation")
	// Home hides the sidebar rail; return to Coding_Session before testing the remaining rail buttons.
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_foot_inbox", &now), "click ##rail_foot_inbox")
	testing.expect(t, drain_msgs(&sh) > 0, "Rail Inbox button must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_settings_btn", &now), "click ##rail_settings_btn")
	testing.expect(t, drain_msgs(&sh) > 0, "Rail Settings button must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_collapse_btn", &now), "click ##rail_collapse_btn")
	testing.expect(t, sh.rail_collapsed, "Rail Collapse button must collapse sidebar")

	// 3. Collapsed rail buttons: New, Search, Inbox, Settings, Home, Expand
	testing.expect(t, click_box(&sh, &store, &tree, "##mini_new", &now), "click ##mini_new")
	testing.expect(t, drain_msgs(&sh) > 0, "Collapsed New must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##mini_search", &now), "click ##mini_search")
	testing.expect(t, sh.palette.open, "Collapsed Search must open Command Palette")
	_ = ui.palette_close(&sh.palette)

	testing.expect(t, click_box(&sh, &store, &tree, "##mini_inbox", &now), "click ##mini_inbox")
	testing.expect(t, drain_msgs(&sh) > 0, "Collapsed Inbox must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##mini_settings", &now), "click ##mini_settings")
	testing.expect(t, drain_msgs(&sh) > 0, "Collapsed Settings must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##mini_home", &now), "click ##mini_home")
	testing.expect(t, drain_msgs(&sh) > 0, "Collapsed Home must emit navigation")
	proto.store_set_route(&store, "/at/w/ses_1?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##rail_collapse_btn", &now), "click collapsed ##rail_collapse_btn")
	testing.expect(t, !sh.rail_collapsed, "Collapsed Expand button must expand sidebar")

	// 4. Titlebar right controls: Account button & Classic toggle
	testing.expect(t, click_box(&sh, &store, &tree, "##tb_acct_btn", &now), "click ##tb_acct_btn")
	testing.expect_value(t, store.route_kind, proto.Route_Kind.Account_Modal)
	store.route_kind = .Coding_Session

	testing.expect(t, click_box(&sh, &store, &tree, "##tb_engine_classic", &now), "click ##tb_engine_classic")
	saw_toggle := false
	for m in sh.effects.page_messages {
		if m == `{"type":"toggle"}` do saw_toggle = true
	}
	_ = drain_msgs(&sh)
	testing.expect(t, saw_toggle, "Classic toggle button must emit toggle control message")

	// 5. SD-D D7/D8: Session Info underline tabs & Inbox detail header "Open in session" link + underline tabs
	proto.store_begin_topic_sub(&store, .Session_Info, "s10")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_SESSION_INFO, true)
	ui.panes_set_single_group(&sh.panes, {.Session_Info}, .Session_Info)
	sh.session_info_tab = .Overview
	testing.expect(t, click_box(&sh, &store, &tree, "##si_tab_0_1", &now), "click Session Info Trace underline tab")
	testing.expect_value(t, sh.session_info_tab, ui.Session_Info_Tab.Trace)
	testing.expect(t, click_box(&sh, &store, &tree, "##si_tab_0_2", &now), "click Session Info Prompt underline tab")
	testing.expect_value(t, sh.session_info_tab, ui.Session_Info_Tab.Prompt)
	testing.expect(t, click_box(&sh, &store, &tree, "##si_tab_0_3", &now), "click Session Info Tasks underline tab")
	testing.expect_value(t, sh.session_info_tab, ui.Session_Info_Tab.Tasks)
	testing.expect(t, click_box(&sh, &store, &tree, "##si_tab_0_0", &now), "click Session Info Overview underline tab")
	testing.expect_value(t, sh.session_info_tab, ui.Session_Info_Tab.Overview)

	proto.store_begin_topic_sub(&store, .Inbox_List, "s2")
	_ = proto.parse_stream_frame(&store, SHARED_FIXTURE_INBOX_LIST, true)
	store.route_kind = .Inbox
	sh.inbox_history_tab = false
	ui.shell_set_inbox_selected_id(&sh, "req_question_1")
	_ = drain_msgs(&sh)
	testing.expect(t, click_box(&sh, &store, &tree, "##inb_rc_req_question_1_open_sess", &now), "click Inbox waiting header Open in session link")
	testing.expect(t, drain_msgs(&sh) > 0, "Inbox waiting header link must emit session navigation")
	proto.store_set_route(&store, "/-/~inbox?app=pi.coding.app")

	testing.expect(t, click_box(&sh, &store, &tree, "##inb_tab_hist", &now), "click Inbox History underline tab")
	testing.expect(t, sh.inbox_history_tab, "Inbox History tab must activate history list")
	ui.shell_set_inbox_selected_id(&sh, "req_hist_approved")
	_ = drain_msgs(&sh)
	testing.expect(t, click_box(&sh, &store, &tree, "##inb_h_req_hist_approved_open_sess", &now), "click Inbox history header Open in session link")
	testing.expect(t, drain_msgs(&sh) > 0, "Inbox history header link must emit session navigation")
	proto.store_set_route(&store, "/-/~inbox?app=pi.coding.app")
	testing.expect(t, click_box(&sh, &store, &tree, "##inb_tab_wait", &now), "click Inbox Waiting underline tab")
	testing.expect(t, !sh.inbox_history_tab, "Inbox Waiting tab must activate waiting list")
}
