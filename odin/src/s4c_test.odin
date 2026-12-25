package pi_odin

import "core:fmt"
import "core:strings"
import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// S4-C Regression Tests (W1–W7, W9) and Queued Messages Tests (C1–C6)
// ============================================================================

@(test)
test_s4c_w1_ime_composing_blocks_submit_and_send :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_ime",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Name?",
			"question": "Name?",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 1.0)

	// 1. Focus answer box, type "保留", start IME composition "qitian"
	ui.shell_focus_inbox_answer(&v.shell, "req_ime")
	view_insert_text(v, "保留")
	view_set_ime_composition(v, "qitian", 0, 6)
	_ = view_render_frame(v, 1.1)

	sub_btn := s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil, "W1: Submit button must exist")
	if sub_btn != nil {
		testing.expect(t, (.Disabled in sub_btn.flags) && sub_btn.aria.disabled, "W1: Submit button must be disabled during answer IME composition")
		s4a_clear_mock(&mock)
		s4b_click_box(v, sub_btn, 1.15)
		_, _, sent_click := s4a_extract_last_call(&mock, "inbox.respond")
		testing.expect(t, !sent_click, "W1: clicking Submit during IME composition must not send")
	}

	// Enter during composition must not send
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_enter := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, !sent_enter, "W1: Enter during IME composition must not send")

	// A11y Press on Submit during composition must not send
	if sub_id, ok := s4b_find_a11y_node_by_name(v, "Submit"); ok {
		s4a_clear_mock(&mock)
		view_a11y_action(v, sub_id, i32(a11y.Action_Kind.Press))
		_ = view_render_frame(v, 1.2)
		_, _, sent_a11y := s4a_extract_last_call(&mock, "inbox.respond")
		testing.expect(t, !sent_a11y, "W1: a11y Press on Submit during IME composition must not send")
	}

	// Isolation: composing in answer box must NOT disable Composer's Send button
	comp_send := s4a_find_box(v, "##composer_send")
	testing.expect(t, comp_send != nil && !(.Disabled in comp_send.flags), "W1: answer composition must not disable Composer Send")

	// Commit composition -> Submit re-enables and sends full text "保留齐天"
	view_commit_ime_text(v, "齐天")
	_ = view_render_frame(v, 1.25)
	sub_btn = s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && !(.Disabled in sub_btn.flags), "W1: Submit must re-enable after IME commit")
	if sub_btn != nil {
		s4a_clear_mock(&mock)
		s4b_click_box(v, sub_btn, 1.3)
		_, payload, sent_ok := s4a_extract_last_call(&mock, "inbox.respond")
		testing.expect(t, sent_ok && strings.contains(payload, `"note":"保留齐天"`), "W1: committed text must be sent in full")
	}

	// 2. Composer composing blocks mouse click, Enter, and a11y Press on Send
	v.shell.composer_focused = true
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "保留")
	view_set_ime_composition(v, "qitian", 0, 6)
	_ = view_render_frame(v, 1.4)

	comp_send = s4a_find_box(v, "##composer_send")
	testing.expect(t, comp_send != nil && (.Disabled in comp_send.flags) && comp_send.aria.disabled, "W1: Composer Send must be disabled during Composer IME composition")
	if comp_send != nil {
		s4a_clear_mock(&mock)
		s4b_click_box(v, comp_send, 1.45)
		_, _, sent_click := s4a_extract_last_call(&mock, "transcript.send")
		testing.expect(t, !sent_click, "W1: clicking Send during Composer IME composition must not send")
	}

	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, _, sent_enter_c := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_enter_c, "W1: Enter during Composer IME composition must not send")

	s4a_clear_mock(&mock)
	view_a11y_action(v, a11y.NODE_BTN_SEND, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 1.5)
	_, _, sent_a11y_c := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_a11y_c, "W1: a11y Press on Send during Composer IME composition must not send")

	// Commit composition -> Composer Send re-enables and sends "保留齐天"
	view_commit_ime_text(v, "齐天")
	_ = view_render_frame(v, 1.55)
	comp_send = s4a_find_box(v, "##composer_send")
	testing.expect(t, comp_send != nil && !(.Disabled in comp_send.flags), "W1: Composer Send must re-enable after IME commit")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	_, payload_c, sent_ok_c := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, sent_ok_c && strings.contains(payload_c, `"text":"保留齐天"`), "W1: Composer must send full committed text")
}

@(test)
test_s4c_w2_disconnected_submit_shows_unconfirmed_not_not_sent :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_sub","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q sub","question":"Q sub","choices":["Yes","No"],"canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563500000},
			{"id":"req_dec","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.elevation","title":"Elev dec","canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)

	// Submit req_sub, then disconnect mid-flight
	dr := ui.shell_get_or_create_request_draft(&v.shell, "req_sub")
	ui.request_draft_set_choice(dr, "Yes")
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_sub"))
	view_handle_transport_closed(v, 1006)

	// Start delayed decline while offline and flush -> req_dec becomes .Not_Sent
	ui.shell_start_inbox_decline(&v.shell, &v.store, "req_dec")
	ui.shell_flush_pending_decline(&v.shell, &v.store)
	testing.expect_value(t, ui.shell_inbox_decline_state(&v.shell, "req_dec"), ui.Inbox_Decline_State.Not_Sent)

	// 1. Inbox view: req_sub detail + waiting row MUST show "Unconfirmed"; req_dec keeps "Not sent"
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_sub")
	_ = view_render_frame(v, 2.0)

	testing.expect_value(t, s4b_count_text(v, "Unconfirmed"), 2)
	row_badge := s4a_find_box(v, "##inb_wst_0")
	testing.expect(t, row_badge != nil && row_badge.text == "Unconfirmed", "W2: waiting row badge must say Unconfirmed")
	det_badge := s4a_find_box(v, "##inb_rc_req_sub_pstat")
	testing.expect(t, det_badge != nil && det_badge.text == "Unconfirmed", "W2: detail badge must say Unconfirmed")
	dec_row_badge := s4a_find_box(v, "##inb_wst_1")
	testing.expect(t, dec_row_badge != nil && dec_row_badge.text == "Not sent", "W2: delayed decline Not_Sent must remain Not sent")

	// 2. Chat inline card for req_sub MUST show "Unconfirmed", not "Not sent"
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 2.1)
	chat_stat := s4a_find_box(v, "##chat_rc_req_sub_pstat")
	testing.expect(t, chat_stat != nil && chat_stat.text == "Unconfirmed", "W2: chat inline card must show Unconfirmed")
	testing.expect(t, chat_stat != nil && !(.Draw_Background in chat_stat.flags), "W8: chat inline card status must be plain muted text, not a pill")
}

@(test)
test_s4c_w3_submit_result_after_update_and_readonly_never_submitting :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_upd","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q1","question":"Q1","why":"v1","choices":["A","B"],"canAnswer":true,"createdAt":1766563500000},
			{"id":"req_ro","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q2","question":"Q2","choices":["X","Y"],"canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)

	// Case 1: Submit req_upd; item updates BEFORE result arrives -> result must restore .Idle immediately!
	d1 := ui.shell_get_or_create_request_draft(&v.shell, "req_upd")
	ui.request_draft_set_choice(d1, "A")
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_upd"))
	flush_shell_effects(v)
	cid1, _, ok1 := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, ok1)

	s4b_send_inbox_ops(v, `[{"op":"upsert_inbox","unreadCount":2,"item":{"id":"req_upd","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q1","question":"Q1","why":"v2 updated","choices":["A","B"],"canAnswer":true,"createdAt":1766563500000}}]`)
	res1 := tjson_id(`{"kind":"result","callId":"%s","data":{"ok":true}}`, cid1)
	view_handle_transport_frame(v, transmute([]u8)res1, true)
	testing.expect_value(t, d1.submit_state, ui.Request_Submit_State.Idle)

	// Case 2: Submit req_ro; canAnswer flips to false BEFORE result -> never show "Submitting…", and result restores .Idle!
	d2 := ui.shell_get_or_create_request_draft(&v.shell, "req_ro")
	ui.request_draft_set_choice(d2, "X")
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_ro"))
	flush_shell_effects(v)
	cid2, _, ok2 := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, ok2)

	s4b_send_inbox_ops(v, `[{"op":"upsert_inbox","unreadCount":2,"item":{"id":"req_ro","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q2","question":"Q2","choices":["X","Y"],"canAnswer":false,"createdAt":1766563600000}}]`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_ro")
	_ = view_render_frame(v, 3.0)
	testing.expect(t, !s4b_frame_has_text(v, "Submitting…"), "W3: canAnswer=false must never display Submitting…")

	res2 := tjson_id(`{"kind":"result","callId":"%s","data":{"ok":true}}`, cid2)
	view_handle_transport_frame(v, transmute([]u8)res2, true)
	testing.expect_value(t, d2.submit_state, ui.Request_Submit_State.Idle)
	_ = view_render_frame(v, 3.1)
	testing.expect(t, !s4b_frame_has_text(v, "Submitting…"), "W3: canAnswer=false must remain free of Submitting… after result")
}

@(test)
test_s4c_w4_overlay_close_restores_answer_focus_without_composer_steal :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_foc",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha",
			"kind": "pi.things.question",
			"title": "Reply",
			"question": "Reply",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 4.0)

	// Focus Chat inline answer box
	ui.shell_focus_inbox_answer(&v.shell, "req_foc")
	view_insert_text(v, "hi ")
	_ = view_render_frame(v, 4.05)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_foc")
	testing.expect(t, !v.shell.composer_focused)

	// 1. Open and close Command Palette (⌘K -> Esc) -> focus returns to req_foc, typing goes there
	_ = s4a_send_key(v, .K, 8) // Cmd+K
	_ = view_render_frame(v, 4.10)
	testing.expect(t, v.shell.palette.open)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.15)
	testing.expect(t, !v.shell.palette.open)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_foc")
	testing.expect(t, !v.shell.composer_focused)
	view_insert_text(v, "pal")
	d := ui.shell_get_request_draft(&v.shell, "req_foc")
	testing.expect_value(t, ime.text_buffer_string(&d.text), "hi pal")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// 2. Open and close Quick Menu -> focus returns to req_foc
	ui.menu_open_quick(&v.shell.menu, {200, 100}, 1440, 900, 4.20, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n, with_search = true)
	_ = view_render_frame(v, 4.25)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.30)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_foc")

	// 3. Open and close Dropdown -> focus returns to req_foc
	ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{400, 800, 460, 828}, 1440, 900, 4.35, "", &v.store, &v.shell.i18n, v.shell.send_mode)
	_ = view_render_frame(v, 4.40)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.45)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_foc")

	// 4. Open and close Settings dialog -> focus returns to req_foc
	_ = s4a_send_key(v, .Comma, 8)
	_ = view_render_frame(v, 4.50)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Settings_Center)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.55)
	testing.expect_value(t, v.store.route_kind, proto.Route_Kind.Coding_Session)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_foc")

	// 5. Open palette, request disappears while palette is open, close palette ->
	//    focus MUST NOT restore to req_foc AND MUST NOT go to Composer!
	_ = s4a_send_key(v, .K, 8)
	_ = view_render_frame(v, 4.60)
	s4b_send_inbox_ops(v, `[{"op":"remove_inbox","id":"req_foc","unreadCount":0}]`)
	_ = s4a_send_key(v, .Escape)
	_ = view_render_frame(v, 4.65)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.composer_focused, "W4: closing overlay after request vanished must not focus Composer")
	view_insert_text(v, "nope")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")
}

@(test)
test_s4c_w5_open_in_session_without_entry_id_scrolls_to_bottom :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build 30 transcript entries for ses_2 so the transcript overflows vertically
	eb: strings.Builder
	strings.builder_init(&eb, context.temp_allocator)
	strings.write_string(&eb, `{"session":"ses_2","conversation":"c2","run":"idle","entries":[`)
	for i in 0 ..< 30 {
		if i > 0 do strings.write_byte(&eb, ',')
		idx_s := fmt.tprintf("%d", i)
		strings.write_string(&eb, `{"id":"e`)
		strings.write_string(&eb, idx_s)
		strings.write_string(&eb, `","role":"assistant","text":"Long transcript line `)
		strings.write_string(&eb, idx_s)
		strings.write_string(&eb, ` for scroll overflow verification."}`)
	}
	strings.write_string(&eb, `]}`)
	snap_json := strings.to_string(eb)

	// Inbox request has anchor with session & conversation, but NO entryId
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_no_eid",
			"sessionId": "ses_2",
			"sessionTitle": "Beta",
			"kind": "pi.things.question",
			"title": "Tail question",
			"question": "Tail question",
			"canAnswer": true,
			"anchor": {"session":"ses_2","conversation":"c2"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 5.0)

	// Open in session before transcript snapshot arrives -> jump stays pending until snap
	ui.shell_open_inbox_item_in_session(&v.shell, &v.store, "ses_2", true, proto.Inbox_Anchor{session = "ses_2", conversation = "c2"})
	flush_shell_effects(v)
	testing.expect(t, v.shell.pending_jump.active, "W5: anchor without entryId must still arm pending_jump")
	_ = view_render_frame(v, 5.05)

	// Deliver transcript snapshot -> must scroll to the bottom!
	s4b_send_transcript_snap(v, snap_json)
	_ = view_render_frame(v, 5.10)
	sb := v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb != nil {
		max_sy := max(f32(0.0), sb.view_bounds.y - ui.rect_h(sb.rect))
		testing.expect(t, max_sy > 100.0, "W5: test transcript must overflow")
		testing.expect(t, sb.scroll.y >= max_sy - 5.0, "W5: anchor without entryId must scroll to bottom")
	}
	testing.expect(t, !v.shell.pending_jump.active, "W5: pending_jump must clear after scrolling")
}

@(test)
test_s4c_w6_session_error_toast_includes_session_name_on_inbox_and_home :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Start compact on ses_1 ("Alpha Session"), then navigate to Inbox (active_session_id is still ses_1!)
	s4a_clear_mock(&mock)
	ui.palette_open(&v.shell.palette, 6.0, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	cid1, _, ok1 := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, ok1)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 6.1)
	testing.expect_value(t, v.store.active_session_id, "ses_1")

	v.shell.toast_active = false
	err1 := tjson_id(`{"kind":"error","callId":"%s","code":"invalid","message":"nothing to compact"}`, cid1)
	view_handle_transport_frame(v, transmute([]u8)err1, true)
	testing.expect(t, v.shell.toast_active)
	testing.expect_value(t, v.shell.toast_msg, "Alpha Session: nothing to compact")

	// Repeat on Home page
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	s4a_clear_mock(&mock)
	ui.palette_open(&v.shell.palette, 6.2, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	cid2, _, ok2 := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, ok2)

	view_handle_page_message(v, `{"type":"route","entry":"/?app=pi.home.app"}`)
	_ = view_render_frame(v, 6.3)

	v.shell.toast_active = false
	err2 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"busy"}`, cid2)
	view_handle_transport_frame(v, transmute([]u8)err2, true)
	testing.expect(t, v.shell.toast_active)
	testing.expect_value(t, v.shell.toast_msg, "Alpha Session: busy")
}

@(test)
test_s4c_w7_a11y_focus_on_answer_input_and_button_safety :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_a11y",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha",
			"kind": "pi.things.question",
			"title": "Details?",
			"question": "Details?",
			"canAnswer": true,
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 7.0)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")

	// 1. Focus action on auto-ID textbox focuses the answer box
	ans_id, has_ans := s4b_find_a11y_node_by_name(v, "Your answer")
	testing.expect(t, has_ans && ans_id != 0)
	view_a11y_action(v, ans_id, i32(a11y.Action_Kind.Focus))
	_ = view_render_frame(v, 7.1)
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_a11y")
	view_insert_text(v, "focused ok")
	dr := ui.shell_get_request_draft(&v.shell, "req_a11y")
	testing.expect_value(t, ime.text_buffer_string(&dr.text), "focused ok")

	// 2. Focus action on a button must NOT trigger click!
	sub_id, has_sub := s4b_find_a11y_node_by_name(v, "Submit")
	testing.expect(t, has_sub && sub_id != 0)
	s4a_clear_mock(&mock)
	view_a11y_action(v, sub_id, i32(a11y.Action_Kind.Focus))
	_ = view_render_frame(v, 7.2)
	_, _, sent := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, !sent, "W7: a11y Focus on button must not trigger click")
}

@(test)
test_s4c_w9_reenter_inbox_selects_first_waiting_and_hides_settled_counter :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_a","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"First","question":"First","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563500000},
			{"id":"req_b","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Second","question":"Second","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 9.0)
	testing.expect_value(t, v.shell.inbox_selected_id, "req_a")
	testing.expect(t, s4a_find_box(v, "##inb_counter") != nil)

	// req_a settles while staying on Inbox -> stays on req_a in-place, counter hidden!
	s4b_send_inbox_ops(v, `[
		{"op":"remove_inbox","id":"req_a","unreadCount":1},
		{"op":"upsert_history","item":{"id":"req_a","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"First","outcome":"resolved","by":"Ann","answer":"Yes","resolvedAt":1766563700000}}
	]`)
	_ = view_render_frame(v, 9.1)
	testing.expect_value(t, v.shell.inbox_selected_id, "req_a")
	testing.expect(t, s4a_find_box(v, "##inb_counter") == nil, "W9: counter must not be shown while viewing in-place settled item")

	// Leave Inbox for Coding, then return to Inbox -> MUST select first waiting request (req_b)!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 9.2)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 9.3)
	testing.expect_value(t, v.shell.inbox_selected_id, "req_b")
	cnt := s4a_find_box(v, "##inb_counter")
	testing.expect(t, cnt != nil && cnt.text == "1 / 1", "W9: re-entering Inbox must select first waiting item with valid counter")

	// Settle req_b too (0 waiting left), leave Inbox and return -> must not stay on settled req_b!
	s4b_send_inbox_ops(v, `[
		{"op":"remove_inbox","id":"req_b","unreadCount":0},
		{"op":"upsert_history","item":{"id":"req_b","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Second","outcome":"resolved","by":"Ann","answer":"No","resolvedAt":1766563800000}}
	]`)
	_ = view_render_frame(v, 9.4)
	testing.expect_value(t, v.shell.inbox_selected_id, "req_b")
	testing.expect(t, s4a_find_box(v, "##inb_counter") == nil, "W9: counter hidden when viewing settled req_b")

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 9.5)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 9.6)
	testing.expect_value(t, v.shell.inbox_selected_id, "")
}

// ============================================================================
// S4-C Queued Messages & Stop Tests (C1–C6)
// ============================================================================

@(private)
s4c_send_transcript_ops :: proc(v: ^View, ops_json: string) {
	sub_id := v.store.topics[.Transcript_Entries].sub_id
	if len(sub_id) == 0 do sub_id = "s_tr"
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	strings.write_string(&b, `{"kind":"ops","subId":"`)
	strings.write_string(&b, sub_id)
	strings.write_string(&b, `","ops":`)
	strings.write_string(&b, ops_json)
	strings.write_byte(&b, '}')
	s := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)s, true)
}

@(private)
s4c_count_calls :: proc(mock: ^Mock_Host_State, method: string) -> int {
	needle := fmt.tprintf(`"method":"%s"`, method)
	count := 0
	for s in mock.transport_sends {
		if strings.contains(s, needle) do count += 1
	}
	return count
}

@(private)
s4c_send_call_result :: proc(v: ^View, call_id, data_json: string) {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	strings.write_string(&b, `{"kind":"result","callId":"`)
	strings.write_string(&b, call_id)
	strings.write_string(&b, `","data":`)
	strings.write_string(&b, data_json)
	strings.write_byte(&b, '}')
	s := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)s, true)
}

@(private)
s4c_send_call_error :: proc(v: ^View, call_id, code, message: string) {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	strings.write_string(&b, `{"kind":"error","callId":"`)
	strings.write_string(&b, call_id)
	strings.write_string(&b, `","code":"`)
	strings.write_string(&b, code)
	strings.write_string(&b, `","message":"`)
	strings.write_string(&b, message)
	strings.write_string(&b, `"}`)
	s := strings.to_string(b)
	view_handle_transport_frame(v, transmute([]u8)s, true)
}

@(test)
test_s4c_c1_proto_stop_result_parsing :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// 1. Returned array + stopError present (with quotes, newline, spaces, emoji)
	f1 := proto.build_call_transcript_stop(&store, "ses_1")
	defer delete(f1)
	cid1 := strings.clone(proto.last_pending_call_id(&store), context.temp_allocator)
	b1: strings.Builder
	strings.builder_init(&b1, context.temp_allocator)
	strings.write_string(&b1, `{"kind":"result","callId":"`)
	strings.write_string(&b1, cid1)
	strings.write_string(&b1, `","data":{"ok":true,"returned":["  first \"quote\" \\ line1\nline2 🚀  ","second"],"stopError":"abort failed"}}`)
	r1 := strings.to_string(b1)
	ev1 := proto.parse_stream_frame(&store, transmute([]u8)r1, true)
	testing.expect_value(t, ev1.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev1.call_kind, proto.Pending_Call_Kind.Stop_Run)
	testing.expect_value(t, ev1.call_target_id, "ses_1")
	testing.expect_value(t, len(ev1.call_returned), 2)
	if len(ev1.call_returned) == 2 {
		testing.expect_value(t, ev1.call_returned[0], "  first \"quote\" \\ line1\nline2 🚀  ")
		testing.expect_value(t, ev1.call_returned[1], "second")
	}
	testing.expect_value(t, ev1.call_stop_error, "abort failed")

	// 2. Plain {ok: true} without returned or stopError
	f2 := proto.build_call_transcript_stop(&store, "ses_2")
	defer delete(f2)
	cid2 := strings.clone(proto.last_pending_call_id(&store), context.temp_allocator)
	b2: strings.Builder
	strings.builder_init(&b2, context.temp_allocator)
	strings.write_string(&b2, `{"kind":"result","callId":"`)
	strings.write_string(&b2, cid2)
	strings.write_string(&b2, `","data":{"ok":true}}`)
	r2 := strings.to_string(b2)
	ev2 := proto.parse_stream_frame(&store, transmute([]u8)r2, true)
	testing.expect_value(t, ev2.kind, proto.Stream_Event_Kind.Call_Result)
	testing.expect_value(t, ev2.call_target_id, "ses_2")
	testing.expect_value(t, len(ev2.call_returned), 0)
	testing.expect_value(t, ev2.call_stop_error, "")
}

@(test)
test_s4c_c2_queued_bubbles_layout_roles_empty_offline_and_keys :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Zero transcript entries + queued message -> must still render queued bubble without empty hero
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[],"queue":[{"item":101,"mode":"steer","text":"Early steer","mine":true}]}`)
	_ = view_render_frame(v, 10.0)
	testing.expect(t, s4a_find_box(v, "##start_hero") == nil, "C2: empty hero must hide when session has queued messages")
	testing.expect(t, s4a_find_box(v, "##qm_wrap_101") != nil, "C2: queued bubble must render even with 0 transcript entries")

	// 2. Ordering: transcript entry -> waiting card -> run error -> queued bubbles (in queue order)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_tail",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Confirm?",
			"question": "Confirm?",
			"choices": ["Yes","No"],
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"failed",
		"runError":{"reason":"provider_error","detail":"Rate limit"},
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[
			{"item":10,"mode":"steer","text":"Line 1\nLine 2","mine":true},
			{"item":11,"mode":"follow-up","text":"","mine":true},
			{"item":12,"mode":"steer","text":"Pat input","author":"Pat","mine":false},
			{"item":13,"mode":"follow-up","text":"Anon input","mine":false}
		]
	}`)
	_ = view_render_frame(v, 10.1)

	rc := s4a_find_box(v, "##chat_rc_req_tail_card")
	re := s4a_find_box(v, "##chat_run_error")
	q10 := s4a_find_box(v, "##qm_wrap_10")
	q11 := s4a_find_box(v, "##qm_wrap_11")
	q12 := s4a_find_box(v, "##qm_wrap_12")
	q13 := s4a_find_box(v, "##qm_wrap_13")
	testing.expect(t, rc != nil && re != nil && q10 != nil && q11 != nil && q12 != nil && q13 != nil)
	if rc != nil && re != nil && q10 != nil && q11 != nil && q12 != nil && q13 != nil {
		testing.expect(t, rc.rect.y1 <= re.rect.y0 + 1.0, "C2: run error follows waiting request card")
		testing.expect(t, re.rect.y1 <= q10.rect.y0 + 1.0, "C2: queued bubbles appear after run error")
		testing.expect(t, q10.rect.y1 <= q11.rect.y0 + 1.0 && q11.rect.y1 <= q12.rect.y0 + 1.0 && q12.rect.y1 <= q13.rect.y0 + 1.0, "C2: queued bubbles stay in queue order")
	}

	// Multiline text preserved
	q10_txt := s4a_find_box(v, "##qm_txt_10")
	testing.expect(t, q10_txt != nil && len(q10_txt.wrapped_lines) >= 2, "C2: multiline queued text must preserve line breaks")

	// Own non-empty has Edit + Cancel; own empty has ONLY Cancel; others have NO buttons
	testing.expect(t, s4a_find_box(v, "##qm_edit_10") != nil && s4a_find_box(v, "##qm_cancel_10") != nil)
	testing.expect(t, s4a_find_box(v, "##qm_edit_11") == nil && s4a_find_box(v, "##qm_cancel_11") != nil, "C2: empty text queued item must show only Cancel")
	testing.expect(t, s4a_find_box(v, "##qm_edit_12") == nil && s4a_find_box(v, "##qm_cancel_12") == nil, "C2: others' queued item must not show buttons")
	testing.expect(t, s4a_find_box(v, "##qm_edit_13") == nil && s4a_find_box(v, "##qm_cancel_13") == nil)

	// Author prefix shown for others with author, omitted when no author
	st12 := s4a_find_box(v, "##qm_st_12")
	st13 := s4a_find_box(v, "##qm_st_13")
	testing.expect(t, st12 != nil && st12.text == "Pat · Queued (steer)", "C2: others' message with author must show 'Author · Status'")
	testing.expect(t, st13 != nil && st13.text == "Queued (follow-up)", "C2: others' message without author must show status only")

	// 3. Offline disables own Edit & Cancel buttons
	view_handle_transport_closed(v, 1006)
	_ = view_render_frame(v, 10.2)
	e10 := s4a_find_box(v, "##qm_edit_10")
	c10 := s4a_find_box(v, "##qm_cancel_10")
	testing.expect(t, e10 != nil && (.Disabled in e10.flags) && c10 != nil && (.Disabled in c10.flags), "C2: offline must disable queued Edit and Cancel buttons")
}

@(test)
test_s4c_c3_withdraw_concurrent_order_draft_ime_switch_gone_and_error :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[
			{"item":10,"mode":"steer","text":"  First \"q\" \\ \nLine2 🚀  ","mine":true},
			{"item":20,"mode":"follow-up","text":"Second item","mine":true},
			{"item":30,"mode":"follow-up","text":"Will be gone","mine":true},
			{"item":40,"mode":"follow-up","text":"Will fail","mine":true}
		]
	}`)
	// Existing draft + a previously failed send (`send_seq = 1`)
	v.shell.composer_focused = true
	view_insert_text(v, "user draft")
	ui.shell_record_failed_draft(&v.shell, &v.store, false, "ses_1", "failed send #1", 1)
	_ = view_render_frame(v, 11.0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "failed send #1\nuser draft")

	// Start concurrent withdrawals: Edit on item 10, Cancel on item 20
	e10 := s4a_find_box(v, "##qm_edit_10")
	c20 := s4a_find_box(v, "##qm_cancel_20")
	testing.expect(t, e10 != nil && c20 != nil)

	s4a_clear_mock(&mock)
	s4b_click_box(v, e10, 11.1)
	cid10, pay10, ok10 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok10 && strings.contains(pay10, `"item":10`), "C3: Edit must call transcript.withdraw for item 10")
	// Queue MUST NOT shrink optimistically; only item 10 buttons disabled; item 20 still clickable!
	testing.expect_value(t, len(v.store.transcript_queue), 4)
	_ = view_render_frame(v, 11.12)
	e10_dis := s4a_find_box(v, "##qm_edit_10")
	c10_dis := s4a_find_box(v, "##qm_cancel_10")
	c20_en := s4a_find_box(v, "##qm_cancel_20")
	testing.expect(t, e10_dis != nil && (.Disabled in e10_dis.flags) && c10_dis != nil && (.Disabled in c10_dis.flags), "C3: item 10 buttons disabled while withdrawing")
	testing.expect(t, c20_en != nil && !(.Disabled in c20_en.flags), "C3: other items stay enabled for concurrent withdrawal")

	s4a_clear_mock(&mock)
	s4b_click_box(v, c20_en, 11.15)
	cid20, pay20, ok20 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok20 && strings.contains(pay20, `"item":20`), "C3: Cancel must call transcript.withdraw for item 20")

	// Blur Composer (e.g. simulate non-focused state) and deliver results OUT OF ORDER: 20 first (omitting `text` -> fallback to saved), then 10!
	v.shell.composer_focused = false
	s4c_send_call_result(v, cid20, `{"result":"withdrawn"}`)
	// Fallback to saved text "Second item" MUST place BEFORE failed send #1 AND focus Composer!
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "Second item\nfailed send #1\nuser draft")
	testing.expect(t, v.shell.composer_focused, "C3: withdrawn on current session must focus Composer")

	// Item 20 still in queue -> its buttons MUST stay disabled until `set_queue` removes it!
	_ = view_render_frame(v, 11.2)
	c20_wait := s4a_find_box(v, "##qm_cancel_20")
	testing.expect(t, c20_wait != nil && (.Disabled in c20_wait.flags), "C3: buttons stay disabled after result until item leaves queue")

	// Now item 10 arrives -> placed AFTER item 20 (withdrawal order) and STILL BEFORE failed send #1!
	s4c_send_call_result(v, cid10, `{"result":"withdrawn","text":"  First \"q\" \\ \nLine2 🚀  "}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "Second item\n  First \"q\" \\ \nLine2 🚀  \nfailed send #1\nuser draft")

	// Remove 10 & 20 via set_queue -> queue updates cleanly
	s4c_send_transcript_ops(v, `[{"op":"set_queue","queue":[{"item":30,"mode":"follow-up","text":"Will be gone","mine":true},{"item":40,"mode":"follow-up","text":"Will fail","mine":true}]}]`)
	_ = view_render_frame(v, 11.25)
	testing.expect_value(t, len(v.store.transcript_queue), 2)

	// Queue mutation key safety: clicking item 40's Cancel when item 30 is first must still send item 40 (not index 1)
	c40 := s4a_find_box(v, "##qm_cancel_40")
	c30 := s4a_find_box(v, "##qm_cancel_30")
	testing.expect(t, c30 != nil && c40 != nil)

	s4a_clear_mock(&mock)
	s4b_click_box(v, c30, 11.3)
	cid30, _, ok30 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok30)

	s4a_clear_mock(&mock)
	s4b_click_box(v, c40, 11.32)
	cid40, pay40, ok40 := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok40 && strings.contains(pay40, `"item":40`))

	// `gone` for item 30 -> toast `composer.queued.gone`, draft unchanged
	before_draft := strings.clone(ime.text_buffer_string(&v.shell.composer), context.temp_allocator)
	s4c_send_call_result(v, cid30, `{"result":"gone"}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), before_draft)
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "That message was no longer queued.", "C3: gone must show composer.queued.gone toast")

	// Error for item 40 -> buttons recover immediately + raw error toast
	s4c_send_call_error(v, cid40, "forbidden", "cannot withdraw now")
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "cannot withdraw now", "C3: error must toast backend reason")
	_ = view_render_frame(v, 11.4)
	c40_rec := s4a_find_box(v, "##qm_cancel_40")
	testing.expect(t, c40_rec != nil && !(.Disabled in c40_rec.flags), "C3: error must re-enable buttons immediately")

	// Switch session mid-withdraw: withdraw item 40 again, switch to ses_2 (with its own draft), result arrives -> writes to ses_1 ONLY!
	s4a_clear_mock(&mock)
	s4b_click_box(v, c40_rec, 11.45)
	cid40b, _, ok40b := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, ok40b)

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 11.5)
	v.shell.composer_focused = false
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "ses2 draft")

	s4c_send_call_result(v, cid40b, `{"result":"withdrawn","text":"Will fail"}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "ses2 draft")
	testing.expect(t, !v.shell.composer_focused, "C3: withdrawn on background session must not steal focus")

	// Switch back to ses_1 -> restored text is in ses_1's draft!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 11.6)
	testing.expect(t, strings.contains(ime.text_buffer_string(&v.shell.composer), "Will fail\nfailed send #1\nuser draft"), "C3: background withdrawal must persist in original session draft")

	// IME composition active in Composer when withdrawn message arrives -> composition MUST survive!
	ime.text_buffer_clear(&v.shell.composer)
	v.shell.composer_focused = true
	view_set_ime_composition(v, "zhongwen", 0, 8)
	ui.shell_record_taken_back_draft(&v.shell, &v.store, "ses_1", "taken during ime", focus_composer = true)
	testing.expect(t, v.shell.ime_comp.active && v.shell.ime_comp.marked == "zhongwen", "C3: put-back must not cancel active IME composition")
	view_commit_ime_text(v, "中文")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "taken during ime\n中文")
}

@(test)
test_s4c_c4_stop_unified_dedup_returned_and_stop_error :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"busy","entries":[{"id":"e1","role":"user","text":"Go"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_focus",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Keep focus?",
			"question": "Keep focus?",
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	ime.text_buffer_clear(&v.shell.composer)
	ime.text_buffer_insert(&v.shell.composer, "existing")
	_ = view_render_frame(v, 12.0)

	// 1. Click Stop button -> sends once; pressing Esc and a11y Stop while in-flight MUST NOT duplicate!
	stop_btn := s4a_find_box(v, "##composer_stop")
	testing.expect(t, stop_btn != nil && !(.Disabled in stop_btn.flags))
	s4a_clear_mock(&mock)
	s4b_click_box(v, stop_btn, 12.1)
	cid1, _, ok1 := s4a_extract_last_call(&mock, "transcript.stop")
	testing.expect(t, ok1)
	testing.expect_value(t, s4c_count_calls(&mock, "transcript.stop"), 1)

	_ = view_render_frame(v, 12.12)
	stop_dis := s4a_find_box(v, "##composer_stop")
	testing.expect(t, stop_dis != nil && (.Disabled in stop_dis.flags), "C4: Stop button must disable while in flight")

	_ = s4a_send_key(v, .Escape)
	view_a11y_action(v, a11y.NODE_BTN_STOP, i32(a11y.Action_Kind.Press))
	testing.expect_value(t, s4c_count_calls(&mock, "transcript.stop"), 1)

	// Focus inline answer box -> Stop result returns two messages in order WITHOUT moving focus!
	ui.shell_focus_inbox_answer(&v.shell, "req_focus")
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_focus")
	testing.expect(t, !v.shell.composer_focused)

	s4c_send_call_result(v, cid1, `{"ok":true,"returned":["Queued A","Queued B"]}`)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "Queued A\nQueued B\nexisting")
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_focus")
	testing.expect(t, !v.shell.composer_focused, "C4: Stop returned must not steal focus")

	// 2. Second Stop via Esc (S6-B B6: Esc stops only when Composer is empty) -> switch to Inbox before result -> stopError restores returned to ses_1 AND shows toast with session name!
	ui.shell_blur_inbox_answer(&v.shell)
	ime.text_buffer_clear(&v.shell.composer)
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Escape)
	cid2, _, ok2 := s4a_extract_last_call(&mock, "transcript.stop")
	testing.expect(t, ok2, "C4: Esc must trigger unified Stop")

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 12.3)

	s4c_send_call_result(v, cid2, `{"ok":true,"returned":["Saved before abort fail"],"stopError":"worker busy"}`)
	testing.expect(t, v.shell.toast_active && strings.contains(v.shell.toast_msg, "Alpha Session") && strings.contains(v.shell.toast_msg, "worker busy"), "C4: stopError away from session must include session name")

	// Return to ses_1 -> "Saved before abort fail" was preserved in ses_1's draft!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 12.4)
	testing.expect(t, strings.contains(ime.text_buffer_string(&v.shell.composer), "Saved before abort fail"), "C4: stopError must still restore returned messages")

	// 3. Pure Stop error via a11y NODE_BTN_STOP -> re-enables Stop and toasts error
	s4a_clear_mock(&mock)
	view_a11y_action(v, a11y.NODE_BTN_STOP, i32(a11y.Action_Kind.Press))
	cid3, _, ok3 := s4a_extract_last_call(&mock, "transcript.stop")
	testing.expect(t, ok3, "C4: a11y Stop must trigger unified Stop")
	s4c_send_call_error(v, cid3, "forbidden", "no stop permission")
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "no stop permission")
	testing.expect(t, !ui.shell_is_stopping(&v.shell, "ses_1"))
}

@(test)
test_s4c_c5_disconnect_during_withdraw_all_three_cases_and_session_switch :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Setup: existing "dup" already appears once in user entries; queue has 4 items:
	// 10: still queued on reconnect (Case 1)
	// 11: delivered ("dup" count increases from 1 -> 2, Case 2)
	// 12: second "dup" NOT delivered (count is 2, not 3 -> Case 3, put back!)
	// 13: unique text gone & not delivered (Case 3, put back!)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"dup"}],
		"queue":[
			{"item":10,"mode":"steer","text":"stay queued","mine":true},
			{"item":11,"mode":"follow-up","text":"dup","mine":true},
			{"item":12,"mode":"follow-up","text":"dup","mine":true},
			{"item":13,"mode":"follow-up","text":"lost if not restored","mine":true}
		]
	}`)
	ime.text_buffer_clear(&v.shell.composer)
	_ = view_render_frame(v, 13.0)

	// Initiate withdrawals on all 4 items
	for item_id in ([?]i64{10, 11, 12, 13}) {
		txt := ""
		for q in v.store.transcript_queue {
			if q.item == item_id { txt = q.text; break }
		}
		testing.expect(t, ui.shell_withdraw_queued_message(&v.shell, &v.store, "ses_1", item_id, txt))
	}
	flush_shell_effects(v)

	// Disconnect before ANY result returns -> must NOT toast success or failure!
	v.shell.toast_active = false
	view_handle_transport_closed(v, 1006)
	testing.expect(t, !v.shell.toast_active, "C5: disconnect during withdraw must not claim success or failure")
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 4)

	// Switch to ses_2 BEFORE reconnect; reconnect and receive ses_2's snap -> ses_1's records MUST stay intact!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root","userName":"Alice"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_transcript_snap(v, `{"session":"ses_2","conversation":"c2","run":"idle","entries":[]}`)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 4)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "")

	// Switch back to ses_1 and receive ses_1's first snap after reconnect:
	// - item 10 still in queue -> Case 1 (restore button, no put-back)
	// - "dup" appears TWICE in user entries -> item 11 is Case 2 (delivered, no put-back), item 12 is Case 3 (put back once)
	// - item 13 gone & not in entries -> Case 3 (put back)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"dup"},{"id":"e2","role":"user","text":"dup"}],
		"queue":[{"item":10,"mode":"steer","text":"stay queued","mine":true}]
	}`)
	testing.expect_value(t, len(v.shell.unconfirmed_withdrawals), 0)
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "dup\nlost if not restored")
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "Connection lost. Not sure whether the message was withdrawn.", "C5: Case 3 must toast composer.queued.unconfirmed")

	_ = view_render_frame(v, 13.5)
	e10 := s4a_find_box(v, "##qm_edit_10")
	testing.expect(t, e10 != nil && !(.Disabled in e10.flags), "C5 Case 1: item still in queue must recover buttons")

	// Zero idle frames once toast clears and UI settles
	v.shell.toast_active = false
	_ = view_render_frame(v, 20.0)
	needs_next := view_render_frame(v, 20.5)
	testing.expect(t, !needs_next, "C5: static UI with queued bubble must request zero idle frames")
}

@(test)
test_s4c_c6_queued_message_a11y_labels_and_v8_press :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{
		"session":"ses_1","conversation":"c1","run":"busy",
		"entries":[{"id":"e1","role":"user","text":"Start"}],
		"queue":[
			{"item":77,"mode":"steer","text":"Fix layout spacing","author":"Alice","mine":true},
			{"item":88,"mode":"follow-up","text":"Check tests","author":"Pat","mine":false}
		]
	}`)
	_ = view_render_frame(v, 14.0)

	// 1. Each queued message node has an a11y label containing status, sender, and body
	found_77 := false
	found_88 := false
	edit_77_id: u64 = 0
	cancel_77_id: u64 = 0
	for n in v.a11y_tree.nodes {
		if strings.contains(n.name, "Alice") && strings.contains(n.name, "Queued (steer)") && strings.contains(n.name, "Fix layout spacing") {
			found_77 = true
		}
		if strings.contains(n.name, "Pat") && strings.contains(n.name, "Queued (follow-up)") && strings.contains(n.name, "Check tests") {
			found_88 = true
		}
		if n.role == .Button && strings.contains(n.name, "Edit") && strings.contains(n.name, "Fix layout spacing") {
			edit_77_id = n.id
		}
		if n.role == .Button && strings.contains(n.name, "Cancel") && strings.contains(n.name, "Fix layout spacing") {
			cancel_77_id = n.id
		}
	}
	testing.expect(t, found_77, "C6: own queued message node must include author, status, and body")
	testing.expect(t, found_88, "C6: others' queued message node must include author, status, and body")
	testing.expect(t, edit_77_id != 0 && cancel_77_id != 0, "C6: Edit and Cancel button labels must include message snippet")

	// 2. V8 auto-a11y Press on Edit button withdraws item 77
	s4a_clear_mock(&mock)
	view_a11y_action(v, edit_77_id, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 14.1)
	_, pay, sent := s4a_extract_last_call(&mock, "transcript.withdraw")
	testing.expect(t, sent && strings.contains(pay, `"item":77`), "C6: V8 a11y Press on queued Edit button must call transcript.withdraw")
}

@(test)
test_s4c_w8_request_card_design_tokens :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [{
			"id": "req_w8",
			"sessionId": "ses_1",
			"sessionTitle": "Alpha Session",
			"kind": "pi.things.question",
			"title": "Proceed?",
			"question": "Proceed?",
			"choices": ["Yes","No"],
			"canAnswer": true,
			"anchor": {"session":"ses_1","conversation":"c1","entryId":"e1"},
			"createdAt": 1766563500000
		}],
		"history": []
	}`)
	_ = view_render_frame(v, 15.0)

	// 1. Chat inline: status is plain muted text (NO background pill), Decline is ghost h=34 r=7 no icon normal text_color
	chat_st := s4a_find_box(v, "##chat_rc_req_w8_pstat")
	testing.expect(t, chat_st != nil && !(.Draw_Background in chat_st.flags) && chat_st.style.text_align == .Center_Right, "W8: chat inline status must be plain right-aligned text, not a pill")
	chat_dec := s4a_find_box(v, "##chat_rc_req_w8_decline")
	testing.expect(t, chat_dec != nil && chat_dec.icon == .None && chat_dec.style.border_radius[0] == 7.0 && ui.rect_h(chat_dec.rect) == 34.0, "W8: Decline must be ghost h=34 r=7 with no icon")

	// 2. Inbox detail: status MUST remain a pill badge (Draw_Background)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	_ = view_render_frame(v, 15.1)
	inb_st := s4a_find_box(v, "##inb_rc_req_w8_pstat")
	testing.expect(t, inb_st != nil && (.Draw_Background in inb_st.flags), "W8: Inbox detail status must remain a pill badge")
}
