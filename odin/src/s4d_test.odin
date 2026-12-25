package pi_odin

import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// S4 Closure Regression Tests (X1–X5)
// ============================================================================

@(test)
test_s4d_x1_voluntary_leave_vs_passive_loss_answer_focus :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 4,
		"waiting": [
			{"id":"req_sub","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q sub","question":"Q sub","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563500000},
			{"id":"req_esc","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q esc","question":"Q esc","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563510000},
			{"id":"req_opt","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q opt","question":"Q opt","choices":["Yes","No"],"canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563520000},
			{"id":"req_pas","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q pas","question":"Q pas","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563530000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 1.0)

	// 1. Voluntary leave via Submit in Chat (Cmd/Ctrl+Enter AND clicking Submit button) -> Composer immediately gets focus
	submit_mod: u32 = (v.store.host_ctx.platform == .MacOS || (v.store.host_ctx.platform == .Unknown && ODIN_OS == .Darwin)) ? 8 : 2
	ui.shell_focus_inbox_answer(&v.shell, "req_sub")
	view_insert_text(v, "my answer")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter, submit_mod)
	_, _, sent_ans := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, sent_ans, "X1/S6-A: Cmd/Ctrl+Enter must submit answer")
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X1: submitting answer in Chat must return focus to Composer")
	view_insert_text(v, "after submit")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "after submit")

	// Also verify clicking Submit button with mouse returns focus to Composer
	ime.text_buffer_clear(&v.shell.composer)
	ui.shell_focus_inbox_answer(&v.shell, "req_esc")
	view_insert_text(v, "btn answer")
	_ = view_render_frame(v, 1.05)
	sub_btn := s4a_find_box(v, "##chat_rc_req_esc_submit")
	testing.expect(t, sub_btn != nil, "X1: Submit button for req_esc must exist")
	if sub_btn != nil {
		s4a_clear_mock(&mock)
		s4b_click_box(v, sub_btn, 1.06)
		_, _, sent_btn := s4a_extract_last_call(&mock, "inbox.respond")
		testing.expect(t, sent_btn, "X1: clicking Submit button must submit answer")
	}
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X1: clicking Submit button in Chat must return focus to Composer")
	// Reset req_esc draft back to Idle so later steps can reuse req_esc
	if d_esc := ui.shell_get_request_draft(&v.shell, "req_esc"); d_esc != nil {
		d_esc.submit_state = .Idle
	}
	for k, val in v.shell.inbox_answer_calls {
		delete(k)
		delete(val)
	}
	clear(&v.shell.inbox_answer_calls)

	// 2. Voluntary leave via Esc in Chat -> Composer immediately gets focus and receives typing
	ime.text_buffer_clear(&v.shell.composer)
	ui.shell_focus_inbox_answer(&v.shell, "req_esc")
	testing.expect(t, !v.shell.composer_focused)
	_ = s4a_send_key(v, .Escape)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X1: Esc from answer box in Chat must return focus to Composer")
	view_insert_text(v, "after esc")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "after esc")

	// 3. Voluntary leave via clicking a choice option when an answer box WAS focused -> Composer gets focus
	ime.text_buffer_clear(&v.shell.composer)
	ui.shell_focus_inbox_answer(&v.shell, "req_esc")
	_ = view_render_frame(v, 1.1)
	opt_yes := s4a_find_box(v, "##chat_rc_req_opt_ch_0")
	testing.expect(t, opt_yes != nil, "X1: choice option Yes must exist")
	if opt_yes != nil {
		s4b_click_box(v, opt_yes, 1.15)
	}
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X1: clicking option while answer box was focused must return focus to Composer")
	view_insert_text(v, "after option")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "after option")

	// 4. Voluntary leave in Inbox (Submit and Esc), then opening a session -> Composer gets focus!
	ime.text_buffer_clear(&v.shell.composer)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_esc")
	_ = view_render_frame(v, 1.2)
	ui.shell_focus_inbox_answer(&v.shell, "req_esc")
	view_insert_text(v, "inbox reply")
	_ = s4a_send_key(v, .Enter, submit_mod)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.25)
	testing.expect(t, v.shell.composer_focused, "X1: submitting answer in Inbox then opening session must focus Composer")
	view_insert_text(v, "from inbox submit")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "from inbox submit")

	// Repeat Inbox voluntary leave via Esc -> open session -> Composer gets focus
	ime.text_buffer_clear(&v.shell.composer)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_pas")
	_ = view_render_frame(v, 1.3)
	ui.shell_focus_inbox_answer(&v.shell, "req_pas")
	_ = s4a_send_key(v, .Escape)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.35)
	testing.expect(t, v.shell.composer_focused, "X1: Esc from answer box in Inbox then opening session must focus Composer")

	// 5. Passive loss (request removed by someone else): MUST NOT focus Composer; typing & Enter must NOT hit Composer or send!
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "draft kept")
	ui.shell_focus_inbox_answer(&v.shell, "req_pas")
	_ = view_render_frame(v, 1.4)
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_pas","unreadCount":3}]`)
	_ = view_render_frame(v, 1.45)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.composer_focused, "X1: passive loss on remove must NOT focus Composer")
	view_insert_text(v, "should drop")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft kept")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_accidental := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_accidental, "X1: Enter after passive loss must NOT send Composer draft")

	// Clicking a choice option when NO answer box had focus (after passive loss) MUST NOT change current focus!
	opt_no := s4a_find_box(v, "##chat_rc_req_opt_ch_1")
	testing.expect(t, opt_no != nil)
	if opt_no != nil {
		s4b_click_box(v, opt_no, 1.5)
	}
	testing.expect(t, !v.shell.composer_focused, "X1: clicking option when no answer box was focused must NOT focus Composer")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_after_opt := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_after_opt, "X1: Enter after clicking option from passively unfocused state must NOT send")

	// Window blur + refocus after passive loss must NOT focus Composer either
	view_set_focus(v, false)
	view_set_focus(v, true)
	testing.expect(t, !v.shell.composer_focused, "X1: window refocus after passive loss must NOT focus Composer")

	// 6. Passive loss via canAnswer flipping to false: MUST NOT focus Composer, typing & Enter dropped
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [
			{"id":"req_ro2","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q ro","question":"Q ro","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563550000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 1.6)
	ui.shell_focus_inbox_answer(&v.shell, "req_ro2")
	s4b_send_inbox_ops(v, `[{"op":"upsert_inbox","unreadCount":1,"item":{"id":"req_ro2","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q ro","question":"Q ro","canAnswer":false,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563550000}}]`)
	_ = view_render_frame(v, 1.65)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.composer_focused, "X1: canAnswer=false passive loss must NOT focus Composer")
	view_insert_text(v, "dropped")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "draft kept")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_ro := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_ro, "X1: Enter after canAnswer=false passive loss must NOT send")
}

@(test)
test_s4d_x5_page_or_session_change_blurs_answer_but_overlays_keep_it :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_shared",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Shared Q",
			"question": "Shared Q",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 2.0)

	// 1. Focus req_shared in Inbox -> navigate to ses_1 (where the same card appears inline) ->
	//    MUST blur answer box and hand focus to Composer!
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_shared")
	_ = view_render_frame(v, 2.05)
	ui.shell_focus_inbox_answer(&v.shell, "req_shared")
	view_insert_text(v, "inb:")
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.10)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X5: leaving Inbox for Coding must hand focus to Composer")
	view_insert_text(v, "chat text")
	dr := ui.shell_get_request_draft(&v.shell, "req_shared")
	testing.expect_value(t, ime.text_buffer_string(&dr.text), "inb:")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "chat text")

	// 2. Focus req_shared in Chat -> navigate to Inbox (where req_shared is selected) ->
	//    MUST blur answer box, and returning to Coding later restores Composer focus!
	ui.shell_focus_inbox_answer(&v.shell, "req_shared")
	_ = view_render_frame(v, 2.15)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.20)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	view_insert_text(v, "nope")
	testing.expect_value(t, ime.text_buffer_string(&dr.text), "inb:")

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.25)
	testing.expect(t, v.shell.composer_focused, "X5: returning to Coding after voluntary leave on route change must focus Composer")

	// 3. Switching from ses_1 to ses_2 while focused on req_shared -> blurs and focuses ses_2 Composer!
	ui.shell_focus_inbox_answer(&v.shell, "req_shared")
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.30)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, v.shell.composer_focused, "X5: switching sessions must blur answer box and focus Composer")

	// 4. Settings and Account overlays on top of Coding or Inbox MUST NOT count as page changes!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.35)
	ui.shell_focus_inbox_answer(&v.shell, "req_shared")

	// Settings on Coding
	_ = s4a_send_key(v, .Comma, 8)
	_ = view_render_frame(v, 2.40)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 2.45)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")

	// Account modal on Coding
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"}`)
	_ = view_render_frame(v, 2.50)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Account_Modal)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 2.55)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")

	// Settings & Account on Inbox
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_shared")
	_ = view_render_frame(v, 2.60)
	ui.shell_focus_inbox_answer(&v.shell, "req_shared")

	_ = s4a_send_key(v, .Comma, 8)
	_ = view_render_frame(v, 2.65)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 2.70)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Inbox)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app&modal=pi.chrome.me"}`)
	_ = view_render_frame(v, 2.75)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Account_Modal)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 2.80)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Inbox)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_shared")
}

@(test)
test_s4d_x3_withdraw_result_does_not_steal_answer_focus_or_ime :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[
			{"item":50,"mode":"steer","text":"queued edit me","mine":true},
			{"item":51,"mode":"follow-up","text":"queued second","mine":true}
		]
	}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_x3",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Answer me",
			"question": "Answer me",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "existing")
	_ = view_render_frame(v, 3.0)

	// 1. Click Edit on item 50, then immediately focus answer box req_x3 and start IME composition
	e50 := s4a_find_box(v, "##qm_edit_50")
	testing.expect(t, e50 != nil)
	s4a_clear_mock(&mock)
	if e50 != nil {
		s4b_click_box(v, e50, 3.05)
	}
	cid50, _, ok50 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok50)

	ui.shell_focus_inbox_answer(&v.shell, "req_x3")
	view_insert_text(v, "答")
	view_set_ime_composition(v, "fu", 0, 2)
	_ = view_render_frame(v, 3.10)

	// Withdraw result arrives while user is composing in req_x3 ->
	// puts text back into Composer draft, MUST NOT steal focus or cancel answer IME composition!
	s4c_send_call_result(v, cid50, `{"result":"withdrawn","text":"queued edit me"}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued edit me\nexisting")
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_x3")
	testing.expect(t, !v.shell.composer_focused, "X3: withdraw result must not steal focus from focused answer box")
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "fu", "X3: withdraw result must preserve answer box IME composition")

	view_commit_ime_text(v, "复")
	dr := ui.shell_get_request_draft(&v.shell, "req_x3")
	testing.expect_value(t, ime.text_buffer_string(&dr.text), "答复")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "queued edit me\nexisting")

	// 2. When NO answer box has focus, C3 still focuses Composer on withdraw result
	ui.shell_blur_inbox_answer(&v.shell)
	v.shell.composer_focused = false
	_ = view_render_frame(v, 3.20)
	e51 := s4a_find_box(v, "##qm_edit_51")
	testing.expect(t, e51 != nil)
	s4a_clear_mock(&mock)
	if e51 != nil {
		s4b_click_box(v, e51, 3.25)
	}
	cid51, _, ok51 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok51)
	s4c_send_call_result(v, cid51, `{"result":"withdrawn","text":"queued second"}`)
	testing.expect(t, v.shell.composer_focused, "X3: C3 must still focus Composer when no answer box is focused")
}

@(test)
test_s4d_x4_text_target_switch_cancels_ime_composition :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Start"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_x4",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Q X4",
			"question": "Q X4",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 4.0)

	// 1. Composing in Composer -> open Add View menu via button click -> IME cancels cleanly (A4: no search box)
	v.shell.composer_focused = true
	view_set_ime_composition(v, "qitian", 0, 6)
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "qitian")
	add_btn := s4a_find_box(v, "##pane_add_0")
	testing.expect(t, add_btn != nil)
	if add_btn != nil {
		s4b_click_box(v, add_btn, 4.05)
	}
	testing.expect(t, v.shell.menu.open && !v.shell.menu.show_search)
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "X4: opening Add View menu while composing in Composer must end composition")
	testing.expect_value(t, v.shell.menu.search_query, "")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.10)

	// 2. Composing in Composer -> open quick menu with search directly -> immediate ime_commit must not leak into search box
	view_set_ime_composition(v, "qitian", 0, 6)
	ui.menu_open_quick(&v.shell.menu, {200, 120}, 1440, 900, 4.15, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n, with_search = true)
	view_commit_ime_text(v, "齐天")
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "X4: opening searchable quick menu must cancel prior composition")
	testing.expect_value(t, v.shell.menu.search_query, "")
	// Fresh composition in menu search still works normally
	view_set_ime_composition(v, "cha", 0, 3)
	view_commit_ime_text(v, "查")
	testing.expect_value(t, v.shell.menu.search_query, "查")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.20)

	// 3. Composing in Composer -> open Palette via a11y (not Cmd+K) -> IME cancels cleanly before render
	view_set_ime_composition(v, "mingling", 0, 8)
	view_a11y_action(v, a11y.NODE_BTN_SIDEBAR_SEARCH, i32(a11y.Action_Kind.Press))
	testing.expect(t, v.shell.palette.open)
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "X4: opening Palette via a11y while composing in Composer must end composition")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.25)

	// 4. Composing in Composer -> direct palette_open -> immediate ime_commit must not enter palette query
	view_set_ime_composition(v, "jiu", 0, 3)
	ui.palette_open(&v.shell.palette, 4.30, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	view_commit_ime_text(v, "旧")
	testing.expect(t, !v.shell.ime_comp.active)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.35)

	// 5. Composing in answer box -> open searchable menu & palette -> IME cancels cleanly and does not leak
	ui.shell_focus_inbox_answer(&v.shell, "req_x4")
	view_set_ime_composition(v, "dafu", 0, 4)
	ui.menu_open_quick(&v.shell.menu, {200, 120}, 1440, 900, 4.40, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n, with_search = true)
	view_commit_ime_text(v, "答复")
	testing.expect(t, !v.shell.ime_comp.active)
	testing.expect_value(t, v.shell.menu.search_query, "")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.45)

	testing.expect_value(t, v.shell.focused_answer_request_id, "req_x4")
	view_set_ime_composition(v, "dafu2", 0, 5)
	view_a11y_action(v, a11y.NODE_BTN_SEARCH_TOP, i32(a11y.Action_Kind.Press))
	testing.expect(t, v.shell.palette.open)
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0, "X4: opening Palette while composing in answer box must end composition")
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.50)

	// 6. C3 put-back while composing in Composer does NOT switch text target -> composition preserved!
	_ = s4a_send_key(v, .Escape) // leave answer box -> Composer gets focus
	ime.text_buffer_clear(&v.shell.composer)
	view_set_ime_composition(v, "baoliu", 0, 6)
	ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "restored msg", focus_composer = true)
	_ = view_render_frame(v, 4.55)
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "baoliu", "X4/C3: put-back into Composer must preserve active Composer IME composition")
	view_commit_ime_text(v, "保留")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "restored msg\n保留")
}

@(test)
test_s4d_x2_stop_disconnect_unconfirmed_dedup_order_and_cleanup :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. C5 three cases + overlap with single withdraw + empty/others filtering + session switch + queue order
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"dup"}],
		"queue":[
			{"item":10,"mode":"steer","text":"first still queued","mine":true},
			{"item":11,"mode":"follow-up","text":"dup","mine":true},
			{"item":12,"mode":"follow-up","text":"dup","mine":true},
			{"item":13,"mode":"follow-up","text":"","mine":true},
			{"item":14,"mode":"steer","text":"Pat msg","author":"Pat","mine":false},
			{"item":15,"mode":"follow-up","text":"second lost","mine":true},
			{"item":16,"mode":"follow-up","text":"overlap single","mine":true}
		]
	}`)
	ime.text_buffer_clear(&v.shell.composer)
	_ = view_render_frame(v, 5.0)

	// Start a single-item withdraw on item 16, then Stop the session (overlapping item 16)
	testing.expect(t, ui.shell_withdraw_queued_message(&v.shell, &v.store, "ses_1", 16, "overlap single"))
	testing.expect(t, ui.shell_stop_session(&v.shell, &v.store, "ses_1"))
	flush_shell_effects(v)

	// Simulate plugin withdrawing items and sending set_queue before disconnect, while Stop result never arrives
	s4c_send_transcript_ops(v, `[{"op":"set_queue","queue":[{"item":10,"mode":"steer","text":"first still queued","mine":true}]}]`)

	// Disconnect before Stop or single withdraw returns
	v.shell.toast_active = false
	view_handle_transport_closed(v, 1006)
	testing.expect(t, !v.shell.toast_active, "X2: disconnect during stop must not claim success or failure")
	// 5 unique own non-empty items: 10, 11, 12, 15, 16 (13 empty & 14 others skipped, 16 deduplicated)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 5)

	// Switch to ses_2 before reconnect -> ses_2's snap MUST NOT consume ses_1's unconfirmed records
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root","userName":"Alice"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_transcript_snap(v, `{"session":"ses_2","conversation":"c2","run":"idle","entries":[]}`)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 5)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// Return to ses_1 and receive first reconnect snap:
	// - item 10 still queued (Case 1)
	// - "dup" count grew 1 -> 2, so item 11 delivered (Case 2), item 12 unconfirmed (Case 3)
	// - items 15 and 16 gone & not delivered (Case 3)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"dup"},{"id":"e2","role":"user","text":"dup"}],
		"queue":[{"item":10,"mode":"steer","text":"first still queued","mine":true}]
	}`)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "dup\nsecond lost\noverlap single")
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "Connection lost. Not sure whether the message was withdrawn.", "X2: Case 3 must show composer.queued.unconfirmed toast")

	_ = view_render_frame(v, 5.1)
	e10 := s4a_find_box(v, "##qm_edit_10")
	testing.expect(t, e10 != nil && !(.Disabled in e10.flags), "X2 Case 1: still-queued item must recover buttons")

	// 2. Stop result discards snapshot record -> later disconnect does NOT duplicate draft
	ime.text_buffer_clear(&v.shell.composer)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[{"item":20,"mode":"follow-up","text":"already returned","mine":true}]
	}`)
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_stop_session(&v.shell, &v.store, "ses_1"))
	flush_shell_effects(v)
	cid_ok, _, got_ok := s4a_extract_last_call(&mock, "transcript.stop")
	testing.expect(t, got_ok)
	s4c_send_call_result(v, cid_ok, `{"ok":true,"returned":["already returned"]}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "already returned")

	view_handle_transport_closed(v, 1006)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 0)
	view_handle_transport_open(v)
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"stopped","entries":[{"id":"e1","role":"user","text":"Start"}],"queue":[]}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "already returned")

	// 3. Stop error discards snapshot record -> later disconnect does NOT restore
	ime.text_buffer_clear(&v.shell.composer)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[{"item":30,"mode":"follow-up","text":"stop errored item","mine":true}]
	}`)
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_stop_session(&v.shell, &v.store, "ses_1"))
	flush_shell_effects(v)
	cid_err, _, got_err := s4a_extract_last_call(&mock, "transcript.stop")
	testing.expect(t, got_err)
	s4c_send_call_error(v, cid_err, "forbidden", "cannot stop")

	view_handle_transport_closed(v, 1006)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 0)
	view_handle_transport_open(v)
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Start"}],"queue":[]}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// 4. Overlap where single withdraw succeeds & leaves queue BEFORE disconnect while Stop is still in-flight -> never restored twice!
	ime.text_buffer_clear(&v.shell.composer)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[
			{"item":40,"mode":"steer","text":"already withdrawn","mine":true},
			{"item":41,"mode":"follow-up","text":"unconfirmed by stop","mine":true}
		]
	}`)
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_withdraw_queued_message(&v.shell, &v.store, "ses_1", 40, "already withdrawn"))
	flush_shell_effects(v)
	cid40, _, got40 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, got40)
	testing.expect(t, ui.shell_stop_session(&v.shell, &v.store, "ses_1"))
	flush_shell_effects(v)

	s4c_send_call_result(v, cid40, `{"result":"withdrawn","text":"already withdrawn"}`)
	s4c_send_transcript_ops(v, `[{"op":"set_queue","queue":[{"item":41,"mode":"follow-up","text":"unconfirmed by stop","mine":true}]}]`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "already withdrawn")

	view_handle_transport_closed(v, 1006)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 1)
	view_handle_transport_open(v)
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"stopped","entries":[{"id":"e1","role":"user","text":"Start"}],"queue":[]}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "already withdrawn\nunconfirmed by stop")
}

// ============================================================================
// S4 Closure Round 2 Regression Tests (Y1–Y3)
// ============================================================================

@(test)
test_s4d_y1_window_blur_preserves_composer_ime_and_unfocused_style :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_y1",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Q Y1",
			"question": "Q Y1",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 6.0)

	// 1. macOS sequence: Composer has focus & active IME preedit -> window blurs (didResignKey + resignFirstResponder)
	//    -> IME preedit survives, committed text enters Composer, unfocused border/caret remain unfocused -> refocus continues typing.
	testing.expect(t, v.shell.composer_focused)
	view_insert_text(v, "ab")
	view_set_ime_composition(v, "pin", 0, 3)
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "pin")

	view_set_focus(v, false)
	view_set_focus(v, false)
	testing.expect(t, !v.shell.composer_focused, "Y1: Composer must report unfocused while window is blurred")
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "pin", "Y1: window blur must not cancel Composer IME preedit")

	more_blur := view_render_frame(v, 6.05)
	comp_card := s4a_find_box(v, "##composer_card")
	testing.expect(t, comp_card != nil)
	if comp_card != nil {
		testing.expect_value(t, comp_card.style.border_color, v.shell.theme.divider_color)
	}
	testing.expect(t, !v.shell.composer_editor.draw_data.focused, "Y1: caret and focus ring must render unfocused while window is blurred")
	testing.expect(t, !more_blur, "Y1: blurred frame must stay idle")
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "pin", "Y1: rendering while blurred must preserve IME preedit")

	view_commit_ime_text(v, "拼")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "ab拼")
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0)
	testing.expect(t, !v.shell.composer_focused, "Y1: IME commit while window is blurred must keep Composer visually unfocused")

	more_after_commit := view_render_frame(v, 6.10)
	comp_card = s4a_find_box(v, "##composer_card")
	if comp_card != nil {
		testing.expect_value(t, comp_card.style.border_color, v.shell.theme.divider_color)
	}
	testing.expect(t, !v.shell.composer_editor.draw_data.focused, "Y1: caret must stay hidden after commit while window is still blurred")
	testing.expect(t, !more_after_commit, "Y1: blurred commit frame must stay idle")

	view_set_focus(v, true)
	testing.expect(t, v.shell.composer_focused, "Y1: refocusing window must restore Composer focus")
	view_insert_text(v, "c")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "ab拼c")

	more_refocus := view_render_frame(v, 6.15)
	comp_card = s4a_find_box(v, "##composer_card")
	if comp_card != nil {
		testing.expect_value(t, comp_card.style.border_color, v.shell.theme.outline_color)
	}
	testing.expect(t, v.shell.composer_editor.draw_data.focused, "Y1: refocusing window must restore focused border and caret")
	testing.expect(t, !more_refocus, "Y1: refocused frame must stay idle")

	// 2. Windows LostFocus sequence: host cancels composition first, then blurs -> composition cleared, refocus resumes typing.
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "ab")
	view_set_ime_composition(v, "pin", 0, 3)
	view_set_ime_composition(v, "", 0, 0)
	view_set_focus(v, false)
	testing.expect(t, !v.shell.ime_comp.active && len(v.shell.ime_comp.marked) == 0)
	view_set_focus(v, true)
	view_insert_text(v, "c")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "abc")

	// 3. Answer box behavior remains unchanged across blur + commit + refocus.
	ui.shell_focus_inbox_answer(&v.shell, "req_y1")
	view_insert_text(v, "ab")
	view_set_ime_composition(v, "pin", 0, 3)
	view_set_focus(v, false)
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "pin")
	view_commit_ime_text(v, "拼")
	view_set_focus(v, true)
	view_insert_text(v, "c")
	dr := ui.shell_get_request_draft(&v.shell, "req_y1")
	testing.expect(t, dr != nil)
	if dr != nil {
		testing.expect_value(t, ime.text_buffer_string(&dr.text), "ab拼c")
	}
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_y1")

	// 4. Passive loss MUST NOT become editable across blur/commit/refocus.
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "kept")
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_y1","unreadCount":0}]`)
	_ = view_render_frame(v, 6.20)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.composer_focused)

	view_set_focus(v, false)
	view_commit_ime_text(v, "dropped_blur")
	view_insert_text(v, "dropped_blur_text")
	view_set_focus(v, true)
	testing.expect(t, !v.shell.composer_focused, "Y1: passive loss must stay unfocused after window blur+refocus")
	view_insert_text(v, "dropped_refocus")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "kept")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_after_passive := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_after_passive, "Y1: Enter after passive loss + window switch must NOT send")
}

@(test)
test_s4d_y2_page_or_session_change_clears_passive_loss_overlays_do_not :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 3,
		"waiting": [
			{"id":"req_y2_a","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q A","question":"Q A","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563500000},
			{"id":"req_y2_b","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q B","question":"Q B","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563510000},
			{"id":"req_y2_c","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q C","question":"Q C","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563520000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 7.0)

	// 1. Passive loss on ses_1: overlays (Palette, Settings, Account) and window switch MUST NOT clear passive loss.
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "kept")
	ui.shell_focus_inbox_answer(&v.shell, "req_y2_a")
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_y2_a","unreadCount":2}]`)
	_ = view_render_frame(v, 7.05)
	testing.expect(t, !v.shell.composer_focused)

	// Palette open + close
	_ = s4a_send_key(v, .K, 8)
	_ = view_render_frame(v, 7.08)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 7.10)
	testing.expect(t, !v.shell.composer_focused, "Y2: Palette open/close must not clear passive loss")

	// Settings open + close
	_ = s4a_send_key(v, .Comma, 8)
	_ = view_render_frame(v, 7.12)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 7.14)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	testing.expect(t, !v.shell.composer_focused, "Y2: Settings open/close must not clear passive loss")

	// Account modal open + close
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"}`)
	_ = view_render_frame(v, 7.16)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Account_Modal)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 7.18)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	testing.expect(t, !v.shell.composer_focused, "Y2: Account modal open/close must not clear passive loss")

	// Window blur + refocus
	view_set_focus(v, false)
	view_set_focus(v, true)
	testing.expect(t, !v.shell.composer_focused, "Y2: window switch must not clear passive loss")
	view_insert_text(v, "nope")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "kept")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_same := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_same, "Y2: Enter on same session after overlays/blur must still NOT send")

	// 2. Switching to ses_2 clears passive loss and focuses ses_2 Composer immediately.
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.20)
	testing.expect(t, v.shell.composer_focused, "Y2: switching to another session must clear passive loss and focus Composer")
	view_insert_text(v, "hello ses2")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "hello ses2")

	// 3. Passive loss via canAnswer=false on ses_1 -> switch to Inbox (Composer hidden) -> return to ses_1 -> Composer gets focus.
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.25)
	ui.shell_focus_inbox_answer(&v.shell, "req_y2_b")
	s4b_send_inbox_ops(v, `[{"op":"upsert_inbox","unreadCount":2,"item":{"id":"req_y2_b","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Q B","question":"Q B","canAnswer":false,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563510000}}]`)
	_ = view_render_frame(v, 7.30)
	testing.expect(t, !v.shell.composer_focused)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.35)
	testing.expect(t, !v.shell.composer_focused)

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.40)
	testing.expect(t, v.shell.composer_focused, "Y2: leaving page for Inbox and returning must restore Composer focus")

	// 4. Passive loss on Inbox -> navigate to ses_2 -> Composer gets focus.
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_y2_c")
	_ = view_render_frame(v, 7.45)
	ui.shell_focus_inbox_answer(&v.shell, "req_y2_c")
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_y2_c","unreadCount":1}]`)
	_ = view_render_frame(v, 7.50)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.composer_focused)

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.55)
	testing.expect(t, v.shell.composer_focused, "Y2: leaving Inbox after passive loss for Coding must focus Composer")

	// 5. Passive loss on ses_1 -> switch to ses_2 while Composer is hidden (narrow Files pane) ->
	//    arms restore so Composer gets focus once Chat becomes visible; switching panes on the SAME session does not.
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_y2_d",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Q D",
			"question": "Q D",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563530000
		}],
		"history": []
	}`)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.60)
	ui.shell_focus_inbox_answer(&v.shell, "req_y2_d")
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_y2_d","unreadCount":0}]`)
	_ = view_render_frame(v, 7.65)
	testing.expect(t, !v.shell.composer_focused)

	view_resize(v, 760, 800, 1.0)
	ui.panes_open_tab(&v.shell.panes, .Files)
	_ = view_render_frame(v, 7.70)
	ui.panes_open_tab(&v.shell.panes, .Chat, 0)
	_ = view_render_frame(v, 7.75)
	testing.expect(t, !v.shell.composer_focused, "Y2: toggling panes on the same session must not clear passive loss")

	ui.panes_open_tab(&v.shell.panes, .Files)
	_ = view_render_frame(v, 7.80)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 7.85)
	testing.expect(t, !v.shell.composer_focused, "Y2: Composer hidden in narrow Files pane must not focus immediately")
	ui.panes_open_tab(&v.shell.panes, .Chat, 0)
	_ = view_render_frame(v, 7.90)
	testing.expect(t, v.shell.composer_focused, "Y2: Composer must get focus once Chat becomes visible on the new session")
}
