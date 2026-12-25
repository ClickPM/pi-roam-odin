package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:testing"
import proto "proto"
import ui "ui"

// ============================================================================
// S4-A Unit Test Suite (A2–A8)
// ============================================================================

@(private)
s4a_find_box :: proc(v: ^View, key_str: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		seed := b.parent != nil ? b.parent.key : ui.ui_key_null()
		if ui.ui_key_eq(b.key, ui.ui_key_from_string(seed, key_str)) {
			return b
		}
	}
	return nil
}

@(private)
s4a_clear_mock :: proc(mock: ^Mock_Host_State) {
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	for s in mock.page_sends do delete(s)
	clear(&mock.page_sends)
}

@(private)
s4a_send_key :: proc(v: ^View, id: ui.Key_Id, modifiers: u32 = 0) -> bool {
	ev := Key_Event{
		struct_size = size_of(Key_Event),
		phase       = 1,
		key_code    = ui.key_code_for(v.store.host_ctx.platform, id),
		modifiers   = modifiers,
	}
	return view_handle_key(v, ev)
}

@(private)
s4a_setup_two_sessions :: proc(mock: ^Mock_Host_State) -> (^Engine, ^View) {
	eng := engine_create(make_mock_callbacks(mock))
	desc := Surface_Desc{
		struct_size = size_of(Surface_Desc),
		kind        = .Swap_Chain_Panel,
		width       = 1440,
		height      = 900,
		scale       = 1.0,
	}
	v := view_create(eng, desc)
	ui.shell_set_language_pref(&v.shell, .En)
	view_set_active(v, true)
	view_set_focus(v, true)
	view_handle_page_message(v, `{"type":"host","platform":"macos","backdrop":"vibrancy","dark":true}`)
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"TestPi","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)

	s_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Sessions_List), context.temp_allocator)
	sess_snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"sessions.list","data":{"projects":[{"id":"p1","name":"ProjOne"}],"rows":[{"id":"ses_1","title":"Alpha Session","projectId":"p1","run":"idle","updatedAt":1766563200000,"mainConversation":"c1"},{"id":"ses_2","title":"Beta Session","projectId":"p1","run":"idle","updatedAt":1766563100000,"mainConversation":"c2"}]}}`, s_sub)
	view_handle_transport_frame(v, transmute([]u8)sess_snap, true)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.0)
	return eng, v
}

@(private)
s4a_send_models_snap :: proc(v: ^View, data_json: string) {
	sub := strings.clone(proto.store_topic_sub_id(&v.store, .Models_List), context.temp_allocator)
	frame := strings.concatenate({`{"kind":"snap","subId":"`, sub, `","topic":"models.list","data":`, data_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s4a_send_models_op :: proc(v: ^View, op_json: string) {
	sub := strings.clone(proto.store_topic_sub_id(&v.store, .Models_List), context.temp_allocator)
	frame := strings.concatenate({`{"kind":"ops","subId":"`, sub, `","ops":[`, op_json, `]}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s4a_extract_last_call :: proc(mock: ^Mock_Host_State, method: string) -> (call_id: string, params_json: string, found: bool) {
	for i := len(mock.transport_sends) - 1; i >= 0; i -= 1 {
		msg := mock.transport_sends[i]
		if !strings.contains(msg, fmt.tprintf(`"method":"%s"`, method)) do continue
		val, err := json.parse_string(msg)
		if err != .None do continue
		defer json.destroy_value(val)
		if obj, ok := val.(json.Object); ok {
			cid := ""
			if cv, has_c := obj["callId"].(json.String); has_c {
				cid = strings.clone(cv, context.temp_allocator)
			}
			return cid, msg, true
		}
	}
	return "", "", false
}

// ============================================================================
// A2: Composer bottom bar states
// ============================================================================

@(test)
test_s4a_a2_composer_footer_states :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Before first models.list snap: footer exists and reserves 24dp height without showing fake model text.
	_ = view_render_frame(v, 1.1)
	foot_before := s4a_find_box(v, "##composer_footer")
	testing.expect(t, foot_before != nil)
	if foot_before != nil {
		testing.expect_value(t, ui.rect_h(foot_before.rect), f32(24.0))
	}
	testing.expect(t, s4a_find_box(v, "##composer_model_btn") == nil)
	testing.expect(t, s4a_find_box(v, "##composer_models_unavail") == nil)

	// 2. Ready & normal with reasoning model: shows model name + thinking button; footer stays 24dp.
	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p_a","model":"m-reason","thinking":"high"},"canSet":true,"providers":[{"provider":"p_a","name":"Provider A","providerName":"Provider A","models":[{"model":"m-reason","name":"Reasoning Alpha","reasoning":true,"contextWindow":1000000},{"model":"m-plain","name":"Plain Beta","reasoning":false,"contextWindow":128000}]}]}`)
	_ = view_render_frame(v, 1.2)
	foot_after := s4a_find_box(v, "##composer_footer")
	testing.expect(t, foot_after != nil)
	if foot_after != nil {
		testing.expect_value(t, ui.rect_h(foot_after.rect), f32(24.0))
	}
	mlbl := s4a_find_box(v, "##composer_model_lbl")
	tlbl := s4a_find_box(v, "##composer_thinking_lbl")
	testing.expect(t, mlbl != nil && mlbl.text == "Reasoning Alpha")
	testing.expect(t, tlbl != nil && tlbl.text == "High")
	testing.expect(t, s4a_find_box(v, "##composer_model_ch") != nil)

	// 3. Non-reasoning model hides thinking level trigger.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p_a","model":"m-plain","thinking":"medium"},"canSet":true,"providers":[{"provider":"p_a","name":"Provider A","providerName":"Provider A","models":[{"model":"m-plain","name":"Plain Beta","reasoning":false,"contextWindow":128000}]}]}`)
	_ = view_render_frame(v, 1.3)
	mlbl = s4a_find_box(v, "##composer_model_lbl")
	testing.expect(t, mlbl != nil && mlbl.text == "Plain Beta")
	testing.expect(t, s4a_find_box(v, "##composer_thinking_btn") == nil)

	// 4. Current model missing from providers: displays model id verbatim and still shows thinking level.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p_old","model":"legacy-model-42","thinking":"low"},"canSet":true,"providers":[]}`)
	_ = view_render_frame(v, 1.4)
	mlbl = s4a_find_box(v, "##composer_model_lbl")
	tlbl = s4a_find_box(v, "##composer_thinking_lbl")
	testing.expect(t, mlbl != nil && mlbl.text == "legacy-model-42")
	testing.expect(t, tlbl != nil && tlbl.text == "Low")

	// 5. Current == null: shows "No model" and hides thinking level.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":null,"canSet":true,"providers":[]}`)
	_ = view_render_frame(v, 1.5)
	mlbl = s4a_find_box(v, "##composer_model_lbl")
	testing.expect(t, mlbl != nil && mlbl.text == "No model selected")
	testing.expect(t, s4a_find_box(v, "##composer_thinking_btn") == nil)

	// 6. canSet == false: read-only static text without chevron or clickable button.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p_a","model":"m-reason","thinking":"medium"},"canSet":false,"providers":[{"provider":"p_a","name":"Provider A","providerName":"Provider A","models":[{"model":"m-reason","name":"Reasoning Alpha","reasoning":true}]}]}`)
	_ = view_render_frame(v, 1.6)
	mstat := s4a_find_box(v, "##composer_model_static")
	tstat := s4a_find_box(v, "##composer_thinking_slbl")
	testing.expect(t, mstat != nil && mstat.text == "Reasoning Alpha")
	testing.expect(t, tstat != nil && tstat.text == "Medium")
	testing.expect(t, s4a_find_box(v, "##composer_model_btn") == nil)
	testing.expect(t, s4a_find_box(v, "##composer_model_ch") == nil)

	// 7. Unavailable state: disabled text with reason in aria.description.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","state":"unavailable","error":"providers plugin disabled"}`)
	_ = view_render_frame(v, 1.7)
	unav := s4a_find_box(v, "##composer_models_unavail")
	testing.expect(t, unav != nil)
	if unav != nil {
		testing.expect(t, unav.aria.disabled)
		testing.expect_value(t, unav.aria.description, "providers plugin disabled")
		testing.expect(t, !(.Clickable in unav.flags))
	}

	// 8. Topic subscription failed: disabled text with topic error in aria.description.
	sub := strings.clone(proto.store_topic_sub_id(&v.store, .Models_List), context.temp_allocator)
	err_f := tjson_id(`{"kind":"error","subId":"%s","code":"internal","message":"models sub timed out"}`, sub)
	view_handle_transport_frame(v, transmute([]u8)err_f, true)
	_ = view_render_frame(v, 1.8)
	unav = s4a_find_box(v, "##composer_models_unavail")
	testing.expect(t, unav != nil && unav.aria.disabled && unav.aria.description == "models sub timed out")

	// 9. Start page must NOT render Composer model footer.
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ws_root/-/~new/p1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 1.9)
	testing.expect(t, s4a_find_box(v, "##composer_footer") == nil)
}

// ============================================================================
// A3: Dropdowns (grouping, context window, 320dp scroll, keyboard, partial, live update, unknown level)
// ============================================================================

@(test)
test_s4a_a3_dropdowns_grouping_scroll_keyboard_partial_live :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Format context window check
	testing.expect_value(t, ui.format_context_window(1_000_000), "1M")
	testing.expect_value(t, ui.format_context_window(272_000), "272K")
	testing.expect_value(t, ui.format_context_window(128_000), "128K")

	// 2. Single provider -> no header; context window note shown
	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"turbo"},"canSet":true,"providers":[{"provider":"p1","name":"Solo","providerName":"Solo Cloud","models":[{"model":"m1","name":"Model One","reasoning":true,"contextWindow":1000000},{"model":"m2","name":"Model Two","reasoning":false,"contextWindow":272000}]}]}`)
	_ = view_render_frame(v, 2.0)

	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 2.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect_value(t, len(v.shell.dropdown.options), 2)
	testing.expect(t, !v.shell.dropdown.options[0].is_header)
	testing.expect_value(t, v.shell.dropdown.options[0].note, "1M")
	testing.expect(t, v.shell.dropdown.options[0].selected)
	testing.expect_value(t, v.shell.dropdown.options[1].note, "272K")

	// 3. Live replace_models while dropdown open (switches to 2 providers + preserves highlighted item m2!)
	_ = s4a_send_key(v, .Down) // highlights m2
	testing.expect_value(t, v.shell.dropdown.options[v.shell.dropdown.highlighted_idx].identity_key, "m:p1\x1fm2")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"turbo"},"canSet":true,"providers":[{"provider":"p1","name":"Solo","providerName":"Solo Cloud","models":[{"model":"m1","name":"Model One","reasoning":true,"contextWindow":1000000},{"model":"m2","name":"Model Two","reasoning":false,"contextWindow":272000}]},{"provider":"p2","name":"Second","providerName":"Second AI","models":[{"model":"m3","name":"Model Three","reasoning":true,"contextWindow":200000}]}]}`)
	testing.expect(t, v.shell.dropdown.open)
	// Now has 2 headers + 3 models = 5 options, and highlight stayed on m2!
	testing.expect_value(t, len(v.shell.dropdown.options), 5)
	if len(v.shell.dropdown.options) == 5 {
		testing.expect(t, v.shell.dropdown.options[0].is_header && v.shell.dropdown.options[0].label == "Solo Cloud")
		testing.expect(t, v.shell.dropdown.options[3].is_header && v.shell.dropdown.options[3].label == "Second AI")
		testing.expect_value(t, v.shell.dropdown.options[v.shell.dropdown.highlighted_idx].identity_key, "m:p1\x1fm2")

		// Arrow Down from m2 skips header "Second AI" and lands directly on m3!
		_ = s4a_send_key(v, .Down)
		testing.expect_value(t, v.shell.dropdown.options[v.shell.dropdown.highlighted_idx].identity_key, "m:p2\x1fm3")
	}

	// Composer cursor & message must NOT be affected by dropdown arrow keys or Enter!
	view_insert_text(v, "hello")
	v.shell.composer.cursor = 2
	v.shell.composer.anchor = 2
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Left)
	_ = s4a_send_key(v, .Right)
	testing.expect_value(t, v.shell.composer.cursor, 2)
	_ = s4a_send_key(v, .Escape)
	testing.expect(t, !v.shell.dropdown.open)
	_, _, sent_tr := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_tr)

	// 4. Send_Mode dropdown also supports keyboard navigation without leaking Enter to Composer!
	ui.dropdown_open(&v.shell.dropdown, .Send_Mode, ui.Rect{600, 810, 624, 838}, 1440, 900, 2.1, "", &v.store, &v.shell.i18n, .Steer)
	_ = s4a_send_key(v, .Down) // Follow_Up
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, !v.shell.dropdown.open)
	testing.expect_value(t, v.shell.send_mode, proto.Send_Mode.Follow_Up)
	_, _, sent_tr2 := s4a_extract_last_call(&mock, "transcript.send")
	testing.expect(t, !sent_tr2)
	testing.expect_value(t, v.shell.composer.cursor, 2)

	// 5. Partial loading shows "Still loading…" (NOT "No model providers")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":null,"canSet":true,"partial":true,"providers":[]}`)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 2.2, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect_value(t, len(v.shell.dropdown.options), 1)
	if len(v.shell.dropdown.options) == 1 {
		testing.expect(t, v.shell.dropdown.options[0].is_disabled)
		testing.expect_value(t, v.shell.dropdown.options[0].label, "Still loading models…")
	}
	ui.dropdown_close(&v.shell.dropdown)

	// 6. Complete & empty shows "No model providers" + "Open Settings"
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":null,"canSet":true,"partial":false,"providers":[]}`)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 2.3, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect_value(t, len(v.shell.dropdown.options), 2)
	if len(v.shell.dropdown.options) == 2 {
		testing.expect(t, v.shell.dropdown.options[0].is_disabled)
		testing.expect_value(t, v.shell.dropdown.options[0].label, "No model providers configured yet.")
		testing.expect_value(t, v.shell.dropdown.options[1].action.kind, ui.Menu_Action_Kind.Open_Settings)
	}
	ui.dropdown_close(&v.shell.dropdown)

	// 7. Thinking level dropdown preserves unrecognized value ("turbo") verbatim + 7 standard levels
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"turbo"},"canSet":true,"providers":[{"provider":"p1","name":"Solo","providerName":"Solo","models":[{"model":"m1","name":"Model One","reasoning":true}]}]}`)
	ui.dropdown_open(&v.shell.dropdown, .Thinking_Level, ui.Rect{420, 840, 500, 864}, 1440, 900, 2.4, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect_value(t, len(v.shell.dropdown.options), 8)
	if len(v.shell.dropdown.options) == 8 {
		testing.expect(t, v.shell.dropdown.options[0].label == "turbo" && v.shell.dropdown.options[0].selected)
		testing.expect_value(t, v.shell.dropdown.options[1].label, "Off")
		testing.expect_value(t, v.shell.dropdown.options[7].label, "Max")
	}
	ui.dropdown_close(&v.shell.dropdown)

	// 8. 20 models: height <= 320dp, opens scrolled to current model #18
	mb: strings.Builder
	strings.builder_init(&mb, context.temp_allocator)
	strings.write_string(&mb, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m18","thinking":"medium"},"canSet":true,"providers":[{"provider":"p1","name":"Big","providerName":"Big","models":[`)
	for i in 1 ..= 20 {
		if i > 1 do strings.write_byte(&mb, ',')
		strings.write_string(&mb, `{"model":"m`)
		fmt.sbprintf(&mb, "%d", i)
		strings.write_string(&mb, `","name":"Model `)
		fmt.sbprintf(&mb, "%d", i)
		strings.write_string(&mb, `","reasoning":true,"contextWindow":128000}`)
	}
	strings.write_string(&mb, `]}]}`)
	s4a_send_models_op(v, strings.to_string(mb))
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 2.5, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect(t, ui.rect_h(v.shell.dropdown.rect) <= ui.DROPDOWN_MAX_H_DP + 0.5)
	testing.expect_value(t, v.shell.dropdown.highlighted_idx, 17)
	_ = view_render_frame(v, 2.6)
	testing.expect(t, v.shell.dropdown.last_scroll_y > 100.0)
	ui.dropdown_close(&v.shell.dropdown)
}

// ============================================================================
// A4: Model & thinking switch, cross-session isolation, disconnect recovery
// ============================================================================

@(test)
test_s4a_a4_model_and_thinking_switch_isolation_and_disconnect :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 3.0)

	// 1. Selecting already-current model is a no-op (closes dropdown without sending).
	s4a_clear_mock(&mock)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 3.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, !v.shell.dropdown.open)
	_, _, sent := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, !sent)

	// 2. Switching to m2 keeps current thinking ("high"), disables triggers, and does NOT mutate store on result.
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 3.1, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = s4a_send_key(v, .Down)
	_ = s4a_send_key(v, .Enter)
	cid, payload, ok := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok)
	testing.expect(t, strings.contains(payload, `"model":"m2"`))
	testing.expect(t, strings.contains(payload, `"thinking":"high"`))
	testing.expect(t, ui.shell_is_model_switch_pending(&v.shell, "ses_1"))
	_ = view_render_frame(v, 3.2)
	mbtn := s4a_find_box(v, "##composer_model_btn")
	tbtn := s4a_find_box(v, "##composer_thinking_btn")
	testing.expect(t, mbtn != nil && mbtn.aria.disabled)
	testing.expect(t, tbtn != nil && tbtn.aria.disabled)

	// 3. Cross-session isolation: switch to ses_2 while ses_1's call is in-flight.
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	s4a_send_models_snap(v, `{"session":"ses_2","current":{"provider":"p1","model":"m1","thinking":"low"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 3.3)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_2"))

	s4a_clear_mock(&mock)
	ui.dropdown_open(&v.shell.dropdown, .Thinking_Level, ui.Rect{420, 840, 500, 864}, 1440, 900, 3.3, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_2")
	_ = s4a_send_key(v, .Down) // medium
	_ = s4a_send_key(v, .Enter)
	cid2, payload2, ok2 := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok2)
	testing.expect(t, strings.contains(payload2, `"session":"ses_2"`))
	testing.expect(t, strings.contains(payload2, `"model":"m1"`))
	testing.expect(t, strings.contains(payload2, `"thinking":"medium"`))
	testing.expect(t, ui.shell_is_model_switch_pending(&v.shell, "ses_2"))

	// ses_1's call fails while user is on ses_2 -> MUST NOT unlock ses_2, and toasts with ses_1's title (V3)!
	v.shell.toast_active = false
	err_ses1 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"ses_1 switch failed"}`, cid)
	view_handle_transport_frame(v, transmute([]u8)err_ses1, true)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_1"))
	testing.expect(t, ui.shell_is_model_switch_pending(&v.shell, "ses_2"))
	testing.expect(t, v.shell.toast_active)
	testing.expect_value(t, v.shell.toast_msg, "Alpha Session: ses_1 switch failed")

	// ses_2's call returns result -> unlocks ses_2, does NOT directly mutate store.models_current!
	res_ses2 := tjson_id(`{"kind":"result","callId":"%s","data":{}}`, cid2)
	view_handle_transport_frame(v, transmute([]u8)res_ses2, true)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_2"))
	testing.expect_value(t, v.store.models_current.thinking, "low")

	// 4. Error on active session shows raw backend error toast.
	s4a_clear_mock(&mock)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 3.4, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_2")
	_ = s4a_send_key(v, .Down)
	_ = s4a_send_key(v, .Enter)
	cid3, _, ok3 := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok3)
	err_ses2 := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"Model quota exceeded"}`, cid3)
	view_handle_transport_frame(v, transmute([]u8)err_ses2, true)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_2"))
	testing.expect(t, v.shell.toast_active)
	testing.expect_value(t, v.shell.toast_msg, "Model quota exceeded")

	// 5. Switching from null model defaults thinking to "medium", and disconnect clears pending state.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_2","current":null,"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	s4a_clear_mock(&mock)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 3.5, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_2")
	_ = s4a_send_key(v, .Enter)
	_, payload4, ok4 := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok4 && strings.contains(payload4, `"thinking":"medium"`))
	testing.expect(t, ui.shell_is_model_switch_pending(&v.shell, "ses_2"))
	view_handle_transport_closed(v, 1006)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_2"))
}

// ============================================================================
// A5: Command Palette subpages, UTF-16 rename limit, IME Enter guard, Session menu Rename
// ============================================================================

@(test)
test_s4a_a5_palette_subpages_utf16_ime_and_session_menu :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	has_cmd :: proc(v: ^View, key: string) -> bool {
		for ent in v.shell.palette.entries {
			if ent.identity_key == key do return true
		}
		return false
	}

	// 1. Visibility: canSet == false hides Change model & Thinking; Compact & Rename stay visible.
	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"medium"},"canSet":false,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	ui.palette_open(&v.shell.palette, 4.0, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	testing.expect(t, !has_cmd(v, "cmd:change_model"))
	testing.expect(t, !has_cmd(v, "cmd:thinking_level"))
	testing.expect(t, has_cmd(v, "cmd:compact"))
	testing.expect(t, has_cmd(v, "cmd:rename"))
	_ = ui.palette_close(&v.shell.palette)

	// Non-reasoning + canSet == true: Change model shown, Thinking hidden.
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"medium"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":false}]}]}`)
	ui.palette_open(&v.shell.palette, 4.1, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	testing.expect(t, has_cmd(v, "cmd:change_model"))
	testing.expect(t, !has_cmd(v, "cmd:thinking_level"))
	_ = ui.palette_close(&v.shell.palette)

	// Non-Coding route (Inbox): none of the 4 commands appear.
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.palette_open(&v.shell.palette, 4.2, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	testing.expect(t, !has_cmd(v, "cmd:change_model") && !has_cmd(v, "cmd:compact") && !has_cmd(v, "cmd:rename"))
	_ = ui.palette_close(&v.shell.palette)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)

	// 2. Compact context subpage: query is parameter, NOT search filter; IME Enter does not execute.
	ui.palette_open(&v.shell.palette, 4.3, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	view_insert_text(v, "keep API decisions")
	testing.expect_value(t, len(v.shell.palette.entries), 1)
	testing.expect(t, !v.shell.palette.entries[0].disabled)
	// IME composition active -> Enter MUST NOT submit!
	s4a_clear_mock(&mock)
	view_set_ime_composition(v, "zhongwen", 0, 8)
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, v.shell.palette.open)
	_, _, sent_cmp := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, !sent_cmp)
	// Commit IME and press Enter -> submits with instructions!
	view_commit_ime_text(v, " now")
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, !v.shell.palette.open)
	_, cmp_payload, sent_cmp2 := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, sent_cmp2)
	testing.expect(t, strings.contains(cmp_payload, `"instructions":"keep API decisions now"`))

	// 3. Rename session: pre-filled with cursor at end + UTF-16 200-unit boundary (BMP + emoji)
	testing.expect_value(t, ui.utf16_code_unit_len("😀"), 2)
	ui.palette_open_rename(&v.shell.palette, 4.4, v.shell.theme.id, "ses_1", &v.store, &v.shell.catalog, &v.shell.i18n)
	testing.expect_value(t, v.shell.palette.query.cursor, len("Alpha Session"))
	// Unchanged title -> disabled
	testing.expect(t, len(v.shell.palette.entries) == 1 && v.shell.palette.entries[0].disabled)
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, v.shell.palette.open)

	// Empty / whitespace -> disabled
	_ = s4a_send_key(v, .A, 8)
	_ = s4a_send_key(v, .Backspace)
	view_insert_text(v, "   ")
	testing.expect(t, len(v.shell.palette.entries) == 1 && v.shell.palette.entries[0].disabled)

	// 200 ASCII chars -> enabled; 201 -> disabled
	_ = s4a_send_key(v, .A, 8)
	_ = s4a_send_key(v, .Backspace)
	s200 := strings.repeat("a", 200, context.temp_allocator)
	view_insert_text(v, s200)
	testing.expect(t, len(v.shell.palette.entries) == 1 && !v.shell.palette.entries[0].disabled)
	view_insert_text(v, "b")
	testing.expect(t, len(v.shell.palette.entries) == 1 && v.shell.palette.entries[0].disabled)

	// 100 emoji = 200 UTF-16 code units -> enabled; 100 emoji + "a" = 201 -> disabled!
	_ = s4a_send_key(v, .A, 8)
	_ = s4a_send_key(v, .Backspace)
	e100 := strings.repeat("😀", 100, context.temp_allocator)
	view_insert_text(v, e100)
	testing.expect_value(t, ui.utf16_code_unit_len(e100), 200)
	testing.expect(t, len(v.shell.palette.entries) == 1 && !v.shell.palette.entries[0].disabled)
	view_insert_text(v, "a")
	testing.expect(t, len(v.shell.palette.entries) == 1 && v.shell.palette.entries[0].disabled)
	_ = ui.palette_close(&v.shell.palette)

	// 4. Session context menu "Rename…" targets clicked non-active session `ses_2` (while active is `ses_1`)
	ui.menu_open_session_context(&v.shell.menu, {120, 200}, 1440, 900, 4.5, "ses_2", false, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n)
	testing.expect(t, len(v.shell.menu.levels[0].items) > 0)
	testing.expect_value(t, v.shell.menu.levels[0].items[0].action.kind, ui.Menu_Action_Kind.Open_Rename_Palette)
	testing.expect_value(t, v.shell.menu.levels[0].items[0].action.arg_str, "ses_2")
	r0 := v.shell.menu.levels[0].rect
	ev_down := Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = r0.x0 + 30, y = r0.y0 + ui.MENU_PADDING_DP + 10, timestamp_sec = 4.55}
	_ = view_handle_pointer(v, ev_down)
	testing.expect(t, v.shell.palette.open)
	testing.expect_value(t, v.shell.palette.target_session_id, "ses_2")
	testing.expect_value(t, v.shell.palette.rename_orig_title, "Beta Session")
	s4a_clear_mock(&mock)
	view_insert_text(v, " Updated")
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, !v.shell.palette.open)
	_, ren_payload, sent_ren := s4a_extract_last_call(&mock, "sessions.rename")
	testing.expect(t, sent_ren)
	testing.expect(t, strings.contains(ren_payload, `"session":"ses_2"`))
	testing.expect(t, strings.contains(ren_payload, `"title":"Beta Session Updated"`))

	// 5. Palette scroll-into-view when navigating down a long list (Switch_Theme has 43 palettes)
	ui.palette_open(&v.shell.palette, 4.6, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Switch_Theme)
	_ = view_render_frame(v, 4.75)
	for _ in 0 ..< 15 {
		_ = s4a_send_key(v, .Down)
	}
	_ = view_render_frame(v, 4.80)
	testing.expect(t, v.shell.palette.last_scroll_y > 100.0)
	_ = ui.palette_close(&v.shell.palette)
}

// ============================================================================
// A6: Compacting status isolation, concurrency with model switch, zero idle frames
// ============================================================================

@(test)
test_s4a_a6_compacting_status_isolation_concurrency_and_zero_idle :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"medium"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 5.0)

	// Start compaction + model switch concurrently on ses_1!
	s4a_clear_mock(&mock)
	ui.palette_open(&v.shell.palette, 5.05, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	cmp_cid, _, ok_cmp := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, ok_cmp)

	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 5.08, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = s4a_send_key(v, .Down)
	_ = s4a_send_key(v, .Enter)
	mod_cid, _, ok_mod := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok_mod)

	// Settle animations and verify compacting bar is rendered AND idle_frame_returned == false (zero idle frames!)
	t_now: f64 = 5.20
	for _ in 0 ..< 8 {
		_ = view_render_frame(v, t_now)
		t_now += 0.1
	}
	idle_ret := view_render_frame(v, t_now + 0.05)
	testing.expect(t, !idle_ret)
	testing.expect(t, s4a_find_box(v, "##composer_compacting") != nil)

	// Switch to ses_2 -> compacting bar hidden; switch back to ses_1 -> visible again!
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 6.2)
	testing.expect(t, s4a_find_box(v, "##composer_compacting") == nil)

	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 6.3)
	testing.expect(t, s4a_find_box(v, "##composer_compacting") != nil)

	// Model switch finishes -> compacting bar MUST remain active!
	res_mod := tjson_id(`{"kind":"result","callId":"%s","data":{}}`, mod_cid)
	view_handle_transport_frame(v, transmute([]u8)res_mod, true)
	testing.expect(t, !ui.shell_is_model_switch_pending(&v.shell, "ses_1"))
	testing.expect(t, ui.shell_is_compacting(&v.shell, "ses_1"))

	// Compaction finishes -> bar clears with NO extra toast!
	v.shell.toast_active = false
	res_cmp := tjson_id(`{"kind":"result","callId":"%s","data":{}}`, cmp_cid)
	view_handle_transport_frame(v, transmute([]u8)res_cmp, true)
	_ = view_render_frame(v, 6.4)
	testing.expect(t, !ui.shell_is_compacting(&v.shell, "ses_1"))
	testing.expect(t, s4a_find_box(v, "##composer_compacting") == nil)
	testing.expect(t, !v.shell.toast_active)

	// Start another compaction -> error on active session shows raw backend error
	s4a_clear_mock(&mock)
	ui.palette_open(&v.shell.palette, 6.5, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	cmp_cid2, _, _ := s4a_extract_last_call(&mock, "session.compact")
	err_cmp := tjson_id(`{"kind":"error","callId":"%s","code":"invalid","message":"Nothing to compact yet"}`, cmp_cid2)
	view_handle_transport_frame(v, transmute([]u8)err_cmp, true)
	testing.expect(t, !ui.shell_is_compacting(&v.shell, "ses_1"))
	testing.expect(t, v.shell.toast_active && v.shell.toast_msg == "Nothing to compact yet")

	// Disconnect while compacting clears silently without showing a failure toast for compaction
	v.shell.toast_active = false
	ui.palette_open(&v.shell.palette, 6.6, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, ui.shell_is_compacting(&v.shell, "ses_1"))
	view_handle_transport_closed(v, 1006)
	testing.expect(t, !ui.shell_is_compacting(&v.shell, "ses_1"))
	testing.expect(t, !v.shell.toast_active)
}

// ============================================================================
// A7: Run failure reason display and clearing on next run
// ============================================================================

@(test)
test_s4a_a7_run_error_display_and_clear :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	tr_sub := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	// 1. Run failed with detail -> renders Failed + detail
	snap := tjson_id(`{"kind":"snap","subId":"%s","topic":"transcript.entries","data":{"session":"ses_1","conversation":"c1","run":"failed","runError":{"reason":"no_model","detail":"No model is configured"},"entries":[{"id":"e1","role":"user","text":"Hi","createdAt":1766563100000}]}}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)snap, true)
	_ = view_render_frame(v, 7.0)
	err_card := s4a_find_box(v, "##chat_run_error")
	err_title := s4a_find_box(v, "##chat_run_err_title")
	err_det := s4a_find_box(v, "##chat_run_err_detail")
	testing.expect(t, err_card != nil)
	testing.expect(t, err_title != nil && err_title.text == "Failed")
	testing.expect(t, err_det != nil && err_det.text == "No model is configured")

	// 2. Empty detail falls back to reason
	op_reason := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_run","run":"failed","runError":{"reason":"rate_limited","detail":""}}]}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)op_reason, true)
	_ = view_render_frame(v, 7.1)
	err_det = s4a_find_box(v, "##chat_run_err_detail")
	testing.expect(t, err_det != nil && err_det.text == "rate_limited")

	// 3. Next run starts -> run error disappears!
	op_busy := tjson_id(`{"kind":"ops","subId":"%s","ops":[{"op":"set_run","run":"busy"}]}`, tr_sub)
	view_handle_transport_frame(v, transmute([]u8)op_busy, true)
	_ = view_render_frame(v, 7.2)
	testing.expect(t, s4a_find_box(v, "##chat_run_error") == nil)
}
