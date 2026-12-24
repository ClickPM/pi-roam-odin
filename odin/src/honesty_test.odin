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

// Per-(board, text) fake-data exemptions for boards scheduled for S1-C cleanup.
// `shell.odin` and `widgets.odin` MUST NEVER appear in this table.
FAKE_DATA_EXEMPTIONS := [?]Fake_Exemption{
	// C1: board_inbox.odin
	{board = "Inbox/Empty_History", text = "Click", owner = "C1"},

	// C2: board_home.odin & board_settings.odin
	{board = "Start_Project", text = "feat/glass-menu", owner = "C2"},
	{board = "Home_Launcher", text = "2 个会话", owner = "C2"},
	{board = "Home_Launcher", text = "10 things", owner = "C2"},
	{board = "Home_Launcher", text = "Anthropic", owner = "C2"},
	{board = "Home_Launcher", text = "OpenAI", owner = "C2"},
	{board = "Settings/Providers", text = "Anthropic", owner = "C2"},
	{board = "Settings/Providers", text = "OpenAI", owner = "C2"},
	{board = "Settings/Providers", text = "Claude Opus", owner = "C2"},
	{board = "Settings/Providers", text = "Claude Sonnet", owner = "C2"},
	{board = "Settings/Providers", text = "GPT-5", owner = "C2"},
	{board = "Settings/Mcp_Servers", text = "figma-local", owner = "C2"},
	{board = "Settings/Mcp_Servers", text = "sentry", owner = "C2"},
	{board = "Account/Profile", text = "Click", owner = "C2"},
	{board = "Account/Preferences", text = "Click", owner = "C2"},
	{board = "Account/Shortcuts", text = "Click", owner = "C2"},
	{board = "Account/Signins", text = "Click", owner = "C2"},

	// C3: board_coding.odin
	{board = "Coding/Chat", text = "2 running", owner = "C3"},
	{board = "Coding/Chat", text = "menu.odin", owner = "C3"},
	{board = "Coding/Chat", text = "CH 91%", owner = "C3"},
	{board = "Coding/Chat", text = "$0.42", owner = "C3"},
	{board = "Coding/Changes", text = "feat/glass-menu", owner = "C3"},
	{board = "Coding/Changes", text = "menu.odin", owner = "C3"},
	{board = "Coding/Changes", text = "glass_blur", owner = "C3"},
	{board = "Coding/Changes", text = "Lin · ", owner = "C3"},
	{board = "Coding/Files", text = "menu.odin", owner = "C3"},
	{board = "Coding/Files", text = "glass_blur", owner = "C3"},
	{board = "Coding/Terminals", text = "menu.odin", owner = "C3"},
	{board = "Coding/Terminals", text = "odin test", owner = "C3"},
	{board = "Coding/Terminals", text = "visual_review", owner = "C3"},
	{board = "Coding/Summary", text = "Summary #3", owner = "C3"},

	// C4: board_collab.odin & panes.odin
	{board = "Coding/Markdown", text = "Click", owner = "C4"},
	{board = "Coding/Markdown", text = "Glass spec", owner = "C4"},
	{board = "Coding/Canvas", text = "Menu flow", owner = "C4"},
	{board = "Coding/Html_Widget", text = "Frame budget", owner = "C4"},
	{board = "Coding/Session_Info/0", text = "$0.42", owner = "C4"},
	{board = "Coding/Session_Info/1", text = "$0.42", owner = "C4"},
	{board = "Coding/Session_Info/1", text = "claude-opus", owner = "C4"},
	{board = "Coding/Session_Info/1", text = "menu.odin", owner = "C4"},
	{board = "Coding/Session_Info/1", text = "odin test", owner = "C4"},
	{board = "Coding/Session_Info/1", text = "Turn 7", owner = "C4"},
	{board = "Coding/Session_Info/3", text = "$0.42", owner = "C4"},
	{board = "Coding/Session_Info/4", text = "visual_review", owner = "C4"},
}

// Per-board untranslated-text exemptions for remaining files scheduled for S1-C.
// `shell.odin` and `widgets.odin` MUST NEVER appear in this table.
UNTRANSLATED_EXEMPTIONS := [?]Untranslated_Exemption{
	{board = "board_inbox", owner = "C1"},
	{board = "board_home", owner = "C2"},
	{board = "board_settings", owner = "C2"},
	{board = "board_coding", owner = "C3"},
	{board = "board_collab", owner = "C4"},
	{board = "titlebar", owner = "C4"},
	{board = "panes", owner = "C4"},
}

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
	case "F5", "Esc", "Enter", "Tab", "Bksp", "Backspace", "⌘K", "⌘N", "⌘B", "⌘,", "⌘\\", "⌘; Z",
	     "⇧⌘F", "⇧⌘I", "Ctrl+K", "Ctrl+N", "Ctrl+B", "Ctrl+,", "Ctrl+\\", "Ctrl+; Z",
	     "Shift+Ctrl+F", "Shift+Ctrl+I", "Ctrl+Shift+F", "Ctrl+Shift+I":
		return true
	}
	return false
}

@(private)
is_pseudo_wrapped :: proc(s: string) -> bool {
	trimmed := strings.trim_space(s)
	if len(trimmed) == 0 do return true
	return strings.has_prefix(trimmed, "⟦") && strings.has_suffix(trimmed, "⟧")
}

// Identifies whether a UI_Box originates from `titlebar.odin` or `panes.odin` (both owned by C4)
// so that `shell.odin` boxes on the same frame are NEVER masked by C4 exemptions.
@(private)
is_titlebar_or_pane_tab_text :: proc(b: ^ui.UI_Box, s: string) -> (owner_board: string, matched: bool) {
	if b.role == .Tab {
		return "panes", true
	}
	for pk in ui.Pane_Kind {
		if s == ui.pane_kind_label(pk) {
			return "panes", true
		}
	}
	// `titlebar.odin` account avatar initial `"C"` lives strictly in the titlebar band.
	if s == "C" && b.rect.y1 <= 60.0 {
		return "titlebar", true
	}
	switch s {
	case "Titlebar", "Quick Menu", "Plugins", "Switch Theme", "Dark", "Light", "Merino",
	     "Account & Preferences", "Click", "重制", "Classic", "Classic / 经典", "Home", "Expand Sidebar":
		return "titlebar", true
	}
	if strings.has_prefix(s, "Plugins (") && strings.has_suffix(s, ")") {
		return "titlebar", true
	}
	return "", false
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
		fake_hits: []bool,
	) {
		collect_frame_texts(sh, include_draw_list = true, out = texts)
		for txt in texts^ {
			if strings.has_prefix(txt, "__test_") do continue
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
				// Boxes owned directly by `shell.odin` / `widgets.odin` are NEVER exempted.
				// Note: when rail is collapsed on non-coding routes, `titlebar.odin` (C4) renders
				// its own `Expand Sidebar` button inside the top titlebar band (`y1 <= 60dp`).
				in_titlebar_toggle := b.a11y_id == a11y.NODE_BTN_TOGGLE_RAIL && b.rect.y1 <= 60.0 && s == "Expand Sidebar"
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
				if tb_board, is_tb := is_titlebar_or_pane_tab_text(b, s); is_tb {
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
		fake_hits: []bool,
		untr_hits: []bool,
	) {
		ui.shell_set_pseudo_locale(sh, false)
		ui.shell_set_language_pref(sh, .En)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_fake_board(t, sh, board_name, "en", texts, fake_hits)

		ui.shell_set_language_pref(sh, .Zh_Hans)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_fake_board(t, sh, board_name, "zh-Hans", texts, fake_hits)

		ui.shell_set_language_pref(sh, .En)
		ui.shell_set_pseudo_locale(sh, true)
		ui.shell_layout_and_build(sh, store, tree, t_now^)
		t_now^ += 0.05
		check_pseudo_board(t, sh, owner_board, board_name, untr_hits)
		ui.shell_set_pseudo_locale(sh, false)
	}

	t_now: f64 = 1.0

	// 1. Fallback_Classic (shell.odin + widgets.odin + titlebar.odin only; ZERO shell exemptions!)
	store.route_kind = .Fallback_Classic
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, fake_hits, untr_hits)

	// Also check collapsed rail & connected empty rail state on Fallback_Classic (zero shell exemptions).
	sh.rail_collapsed = true
	store.connected = true
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, fake_hits, untr_hits)
	sh.rail_collapsed = false
	run_screen(t, &sh, &store, &tree, "Fallback_Classic", "", &t_now, &texts, fake_hits, untr_hits)
	store.connected = false

	// 2. Coding_Session: every Pane_Kind isolated in a single pane
	store.route_kind = .Coding_Session
	sh.panes.split_count = 1
	sh.panes.active_group = 0
	for pk in ui.Pane_Kind {
		clear(&sh.panes.groups[0].tabs)
		append(&sh.panes.groups[0].tabs, pk)
		sh.panes.groups[0].active_tab = pk

		owner := "board_coding"
		#partial switch pk {
		case .Markdown, .Canvas, .Html_Widget, .Session_Info:
			owner = "board_collab"
		}

		if pk == .Session_Info {
			for tab_i in 0 ..< 6 {
				sh.session_info_tab = tab_i
				bname := fmt.tprintf("Coding/Session_Info/%d", tab_i)
				run_screen(t, &sh, &store, &tree, bname, owner, &t_now, &texts, fake_hits, untr_hits)
			}
		} else {
			bname := fmt.tprintf("Coding/%v", pk)
			run_screen(t, &sh, &store, &tree, bname, owner, &t_now, &texts, fake_hits, untr_hits)
		}
	}

	// 3. Start_Project & Home_Launcher
	store.route_kind = .Start_Project
	run_screen(t, &sh, &store, &tree, "Start_Project", "board_home", &t_now, &texts, fake_hits, untr_hits)

	store.route_kind = .Home_Launcher
	run_screen(t, &sh, &store, &tree, "Home_Launcher", "board_home", &t_now, &texts, fake_hits, untr_hits)

	// 4. Plugins_Page
	store.route_kind = .Plugins_Page
	run_screen(t, &sh, &store, &tree, "Plugins_Page", "board_settings", &t_now, &texts, fake_hits, untr_hits)

	// Reset background coding pane to clean `.Session_Settings` so Settings/Account overlays
	// only attribute their own board's fake data (not an unrelated background pane).
	clear(&sh.panes.groups[0].tabs)
	append(&sh.panes.groups[0].tabs, ui.Pane_Kind.Session_Settings)
	sh.panes.groups[0].active_tab = .Session_Settings

	// 5. Settings_Center: every Settings_Section
	store.route_kind = .Settings_Center
	for sec in ui.Settings_Section {
		sh.settings_section = sec
		sh.modal_open_time_s = t_now
		bname := fmt.tprintf("Settings/%v", sec)
		run_screen(t, &sh, &store, &tree, bname, "board_settings", &t_now, &texts, fake_hits, untr_hits)
	}

	// 6. Account_Modal: every Account_Section
	store.route_kind = .Account_Modal
	for asec in ui.Account_Section {
		sh.account_section = asec
		sh.modal_open_time_s = t_now
		bname := fmt.tprintf("Account/%v", asec)
		run_screen(t, &sh, &store, &tree, bname, "board_settings", &t_now, &texts, fake_hits, untr_hits)
	}

	// 7. Inbox: empty Waiting + empty History
	store.route_kind = .Inbox
	sh.inbox_history_tab = false
	run_screen(t, &sh, &store, &tree, "Inbox/Empty_Waiting", "board_inbox", &t_now, &texts, fake_hits, untr_hits)
	sh.inbox_history_tab = true
	run_screen(t, &sh, &store, &tree, "Inbox/Empty_History", "board_inbox", &t_now, &texts, fake_hits, untr_hits)

	// 8. Inbox with real request kinds: `pi.things.question` and `pi.things.elevation`
	sh.inbox_history_tab = false
	sh.inbox_selected_idx = 0
	q_snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"__test_id_q__","sessionId":"__test_sid_q__","sessionTitle":"__test_sess_q__","kind":"pi.things.question","title":"__test_req_q__","summary":"__test_sum_q__","createdAt":0}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)q_snap, true)
	run_screen(t, &sh, &store, &tree, "Inbox/Question", "board_inbox", &t_now, &texts, fake_hits, untr_hits)

	e_snap := `{"kind":"snap","subId":"s2","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"__test_id_e__","sessionId":"__test_sid_e__","sessionTitle":"__test_sess_e__","kind":"pi.things.elevation","title":"__test_req_e__","summary":"__test_sum_e__","createdAt":0}]}}`
	_ = proto.parse_stream_frame(&store, transmute([]u8)e_snap, true)
	run_screen(t, &sh, &store, &tree, "Inbox/Elevation", "board_inbox", &t_now, &texts, fake_hits, untr_hits)

	// 9. Verify shell toast states (Pending, Sending, Not_Sent) have ZERO untranslated strings under pseudo-locale.
	store.route_kind = .Fallback_Classic
	ui.shell_set_pseudo_locale(&sh, true)
	ui.shell_start_inbox_decline(&sh, &store, "__test_id_e__")
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Pending", untr_hits)

	// Flush while disconnected -> `.Not_Sent` with Retry button
	ui.shell_flush_pending_decline(&sh, &store)
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Not_Sent", untr_hits)

	// Connect + retry -> `.Sending`
	store.connected = true
	store.hello_valid = true
	ui.shell_retry_inbox_decline(&sh, &store)
	ui.shell_layout_and_build(&sh, &store, &tree, t_now)
	t_now += 0.05
	check_pseudo_board(t, &sh, "", "Toast/Sending", untr_hits)
	ui.shell_set_pseudo_locale(&sh, false)

	// Verify NO exemption entry is stale (tables may only shrink, never retain obsolete entries).
	for ex, ei in FAKE_DATA_EXEMPTIONS {
		testing.expectf(t, fake_hits[ei], "stale FAKE_DATA_EXEMPTION (remove it!): board=%s text=%q owner=%s", ex.board, ex.text, ex.owner)
	}
	for ex, ei in UNTRANSLATED_EXEMPTIONS {
		testing.expectf(t, untr_hits[ei], "stale UNTRANSLATED_EXEMPTION (remove it!): board=%s owner=%s", ex.board, ex.owner)
	}
}
