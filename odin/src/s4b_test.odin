package pi_odin

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:testing"
import a11y "a11y"
import ime "ime"
import proto "proto"
import ui "ui"

// ============================================================================
// S4-B Regression Tests (V1–V8) and Inbox Answering Tests (B1–B8)
// ============================================================================

@(private)
s4b_find_a11y_node_by_name :: proc(v: ^View, name: string) -> (node_id: u64, found: bool) {
	for n in v.a11y_tree.nodes {
		if n.name == name {
			return n.id, true
		}
	}
	return 0, false
}

@(test)
test_s4b_v1_palette_session_subpage_closes_on_switch :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 1.1)

	// 1. Change_Model subpage closes when session switches from ses_1 to ses_2
	ui.palette_open(&v.shell.palette, 1.2, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Change_Model, "ses_1")
	testing.expect(t, v.shell.palette.open)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	testing.expect(t, !v.shell.palette.open, "V1: Change_Model subpage must close on session change")

	// 2. Thinking_Level, Compact_Context, and active-session Rename_Session also close on route/session change
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	for pg in ([?]ui.Palette_Page{.Thinking_Level, .Compact_Context, .Rename_Session}) {
		ui.palette_open(&v.shell.palette, 1.3, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, pg, "ses_1")
		testing.expect(t, v.shell.palette.open)
		view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
		testing.expectf(t, !v.shell.palette.open, "V1: palette subpage %v must close on route change", pg)
		view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	}

	// 3. Context-menu rename for ANOTHER session (ses_2 while on ses_1) stays open while ses_2 remains in list
	ui.menu_open_session_context(&v.shell.menu, {120, 200}, 1440, 900, 1.4, "ses_2", false, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n)
	r0 := v.shell.menu.levels[0].rect
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = r0.x0 + 30, y = r0.y0 + ui.MENU_PADDING_DP + 10, timestamp_sec = 1.45})
	testing.expect(t, v.shell.palette.open && v.shell.palette.target_session_id == "ses_2")
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	testing.expect(t, v.shell.palette.open, "V1: context-menu rename for another session stays open while target is in list")
	_ = ui.palette_close(&v.shell.palette)
}

@(test)
test_s4b_v2_stationary_mouse_does_not_override_keyboard :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"Model One","reasoning":true},{"model":"m2","name":"Model Two","reasoning":true},{"model":"m3","name":"Model Three","reasoning":true}]}]}`)
	_ = view_render_frame(v, 2.0)

	// Open model dropdown and move mouse onto option 0
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 2.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = view_render_frame(v, 2.15)
	row0 := s4a_find_box(v, "##dd_opt_0")
	testing.expect(t, row0 != nil)
	if row0 != nil {
		cx := (row0.rect.x0 + row0.rect.x1) * 0.5
		cy := (row0.rect.y0 + row0.rect.y1) * 0.5
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = cx, y = cy, timestamp_sec = 2.20})
		_ = view_render_frame(v, 2.25)
		testing.expect_value(t, v.shell.dropdown.highlighted_idx, 0)

		// Press Down without moving mouse -> highlight MUST stay on 1 across subsequent renders!
		_ = s4a_send_key(v, .Down)
		testing.expect_value(t, v.shell.dropdown.highlighted_idx, 1)
		_ = view_render_frame(v, 2.30)
		testing.expect_value(t, v.shell.dropdown.highlighted_idx, 1)
		_ = view_render_frame(v, 2.35)
		testing.expect_value(t, v.shell.dropdown.highlighted_idx, 1)
	}
	ui.dropdown_close(&v.shell.dropdown)

	// Same for Command Palette
	ui.palette_open(&v.shell.palette, 2.40, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	_ = view_render_frame(v, 2.55)
	prow0 := s4a_find_box(v, "##pal_row_0")
	testing.expect(t, prow0 != nil)
	if prow0 != nil {
		cx := (prow0.rect.x0 + prow0.rect.x1) * 0.5
		cy := (prow0.rect.y0 + prow0.rect.y1) * 0.5
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = cx, y = cy, timestamp_sec = 2.60})
		_ = view_render_frame(v, 2.65)
		testing.expect_value(t, v.shell.palette.selected_idx, 0)

		_ = s4a_send_key(v, .Down)
		testing.expect_value(t, v.shell.palette.selected_idx, 1)
		_ = view_render_frame(v, 2.70)
		testing.expect_value(t, v.shell.palette.selected_idx, 1)
	}
	_ = ui.palette_close(&v.shell.palette)
}

@(test)
test_s4b_v3_other_session_operation_error_toasts_with_session_name :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 3.0)

	// Start model switch & compaction on ses_1 ("Alpha Session")
	s4a_clear_mock(&mock)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 3.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = s4a_send_key(v, .Down)
	_ = s4a_send_key(v, .Enter)
	cid_mod, _, ok_mod := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, ok_mod)

	ui.palette_open(&v.shell.palette, 3.1, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Compact_Context, "ses_1")
	_ = s4a_send_key(v, .Enter)
	cid_cmp, _, ok_cmp := s4a_extract_last_call(&mock, "session.compact")
	testing.expect(t, ok_cmp)

	// Switch to ses_2 ("Beta Session")
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`)
	_ = view_render_frame(v, 3.2)

	// Model switch on ses_1 fails -> MUST toast with ses_1's title + raw backend reason
	v.shell.toast_active = false
	err_mod := tjson_id(`{"kind":"error","callId":"%s","code":"unavailable","message":"quota exceeded"}`, cid_mod)
	view_handle_transport_frame(v, transmute([]u8)err_mod, true)
	testing.expect(t, v.shell.toast_active, "V3: other-session model error must show toast")
	testing.expect_value(t, v.shell.toast_msg, "Alpha Session: quota exceeded")

	// Compaction on ses_1 fails -> MUST toast with ses_1's title + raw backend reason
	v.shell.toast_active = false
	err_cmp := tjson_id(`{"kind":"error","callId":"%s","code":"invalid","message":"nothing to compact"}`, cid_cmp)
	view_handle_transport_frame(v, transmute([]u8)err_cmp, true)
	testing.expect(t, v.shell.toast_active, "V3: other-session compact error must show toast")
	testing.expect_value(t, v.shell.toast_msg, "Alpha Session: nothing to compact")
}

@(test)
test_s4b_v4_composer_footer_persists_disabled_on_disconnect :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"Reasoning Alpha","reasoning":true}]}]}`)
	_ = view_render_frame(v, 4.0)
	testing.expect(t, s4a_find_box(v, "##composer_model_lbl") != nil)

	// Disconnect -> footer MUST keep showing model & thinking level, disabled (non-clickable)!
	view_handle_transport_closed(v, 1006)
	_ = view_render_frame(v, 4.1)
	mlbl := s4a_find_box(v, "##composer_model_lbl")
	mbtn := s4a_find_box(v, "##composer_model_btn")
	testing.expect(t, mlbl != nil && mlbl.text == "Reasoning Alpha", "V4: model label must persist on disconnect")
	testing.expect(t, mbtn != nil && mbtn.aria.disabled && !(.Clickable in mbtn.flags), "V4: model button must be disabled on disconnect")

	// Reconnect + hello (before first snap arrives) -> still shown and disabled!
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","piName":"TestPi","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	_ = view_render_frame(v, 4.2)
	mlbl = s4a_find_box(v, "##composer_model_lbl")
	mbtn = s4a_find_box(v, "##composer_model_btn")
	testing.expect(t, mlbl != nil && mlbl.text == "Reasoning Alpha", "V4: model label must persist while reconnecting")
	testing.expect(t, mbtn != nil && mbtn.aria.disabled, "V4: model button must stay disabled until fresh snap")
}

@(test)
test_s4b_v5_close_dropdown_and_palette_when_models_change :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	_ = view_render_frame(v, 5.0)

	// 1. Model dropdown closes when canSet becomes false
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 5.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":false,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	testing.expect(t, !v.shell.dropdown.open, "V5: Model dropdown must close when canSet becomes false")

	// 2. Model dropdown closes when list becomes unavailable
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 5.1, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	testing.expect(t, v.shell.dropdown.open)
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","state":"unavailable","error":"gone"}`)
	testing.expect(t, !v.shell.dropdown.open, "V5: Model dropdown must close when unavailable")

	// 3. Thinking dropdown closes when current model stops supporting reasoning
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	ui.dropdown_open(&v.shell.dropdown, .Thinking_Level, ui.Rect{420, 840, 500, 864}, 1440, 900, 5.2, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":false}]}]}`)
	testing.expect(t, !v.shell.dropdown.open, "V5: Thinking dropdown must close when model no longer supports reasoning")

	// 4. Palette Change_Model closes when canSet becomes false; Thinking_Level closes when reasoning becomes false
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	ui.palette_open(&v.shell.palette, 5.3, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Change_Model, "ses_1")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":false,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	testing.expect(t, !v.shell.palette.open, "V5: Palette Change_Model must close when canSet becomes false")

	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true}]}]}`)
	ui.palette_open(&v.shell.palette, 5.4, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Thinking_Level, "ses_1")
	s4a_send_models_op(v, `{"op":"replace_models","session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":false}]}]}`)
	testing.expect(t, !v.shell.palette.open, "V5: Palette Thinking_Level must close when reasoning becomes false")
}

@(test)
test_s4b_v6_palette_model_items_disabled_while_switching :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true},{"model":"m2","name":"M2","reasoning":true}]}]}`)
	_ = view_render_frame(v, 6.0)

	// Start in-flight model switch on ses_1
	ui.dropdown_open(&v.shell.dropdown, .Model, ui.Rect{280, 840, 400, 864}, 1440, 900, 6.0, "", &v.store, &v.shell.i18n, v.shell.send_mode, "ses_1")
	_ = s4a_send_key(v, .Down)
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, ui.shell_is_model_switch_pending(&v.shell, "ses_1"))

	// Root palette shows Change model & Thinking level as disabled
	ui.palette_open(&v.shell.palette, 6.1, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n)
	found_cm, found_tl := false, false
	for ent in v.shell.palette.entries {
		if ent.identity_key == "cmd:change_model" {
			found_cm = true
			testing.expect(t, ent.disabled, "V6: cmd:change_model must be disabled while model switch pending")
		}
		if ent.identity_key == "cmd:thinking_level" {
			found_tl = true
			testing.expect(t, ent.disabled, "V6: cmd:thinking_level must be disabled while model switch pending")
		}
	}
	testing.expect(t, found_cm && found_tl)
	_ = ui.palette_close(&v.shell.palette)

	// Change_Model subpage rows are also disabled while switching, so Enter does not silently close
	ui.palette_open(&v.shell.palette, 6.2, v.shell.theme.id, &v.store, &v.shell.catalog, &v.shell.i18n, .Change_Model, "ses_1")
	for ent in v.shell.palette.entries {
		testing.expect(t, ent.disabled, "V6: model rows in palette subpage must be disabled while switching")
	}
	_ = s4a_send_key(v, .Enter)
	testing.expect(t, v.shell.palette.open, "V6: Enter on disabled model row must not close palette")
	_ = ui.palette_close(&v.shell.palette)
}

@(test)
test_s4b_v7_single_line_inputs_replace_newlines_with_space :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Palette Rename input replaces \r\n, \n, \r with single spaces (both insert_text & ime_commit)
	ui.palette_open_rename(&v.shell.palette, 7.0, v.shell.theme.id, "ses_1", &v.store, &v.shell.catalog, &v.shell.i18n)
	ime.text_buffer_clear(&v.shell.palette.query)
	view_insert_text(v, "A\r\nB\nC\rD")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "A B C D")
	view_commit_ime_text(v, "\nE\r\nF")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.palette.query), "A B C D E F")
	_ = ui.palette_close(&v.shell.palette)

	// 2. Menu Search replaces newlines with spaces
	ui.menu_open_quick(&v.shell.menu, {100, 100}, 1440, 900, 7.1, v.shell.theme.id, v.shell.backdrop, v.shell.rail_collapsed, &v.shell.catalog, &v.shell.i18n, with_search = true)
	view_insert_text(v, "foo\r\nbar\nbaz\rqux")
	testing.expect_value(t, v.shell.menu.search_query, "foo bar baz qux")
	_ = ui.menu_close(&v.shell.menu)

	// 3. Composer keeps newlines unchanged
	ime.text_buffer_clear(&v.shell.composer)
	view_insert_text(v, "line1\nline2")
	testing.expect_value(t, ime.text_buffer_string(&v.shell.composer), "line1\nline2")
}

@(test)
test_s4b_v8_a11y_press_auto_id_and_trigger_names :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	s4a_send_models_snap(v, `{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"Reasoning Alpha","reasoning":true},{"model":"m2","name":"Plain Beta","reasoning":false}]}]}`)
	_ = view_render_frame(v, 8.0)

	// 1. Trigger a11y names use status.model_changed & status.thinking_changed
	mod_id, has_mod := s4b_find_a11y_node_by_name(v, "Model: Reasoning Alpha")
	thk_id, has_thk := s4b_find_a11y_node_by_name(v, "Thinking level: High")
	testing.expect(t, has_mod && mod_id != 0, "V8: model trigger a11y name must be 'Model: Reasoning Alpha'")
	testing.expect(t, has_thk && thk_id != 0, "V8: thinking trigger a11y name must be 'Thinking level: High'")

	// 2. Pressing auto-ID of model trigger opens Model dropdown on next frame
	view_a11y_action(v, mod_id, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 8.1)
	testing.expect(t, v.shell.dropdown.open && v.shell.dropdown.kind == .Model, "V8: a11y Press on auto-ID must open Model dropdown")

	// 3. Background thinking trigger is occluded by open dropdown -> a11y Press MUST be ignored!
	view_a11y_action(v, thk_id, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 8.2)
	testing.expect(t, v.shell.dropdown.open && v.shell.dropdown.kind == .Model, "V8: occluded background button must ignore a11y Press")

	// 4. Pressing auto-ID of dropdown option "Plain Beta" sends session.set_model!
	opt_id, has_opt := s4b_find_a11y_node_by_name(v, "Plain Beta")
	testing.expect(t, has_opt && opt_id != 0)
	s4a_clear_mock(&mock)
	view_a11y_action(v, opt_id, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 8.3)
	_, payload, sent := s4a_extract_last_call(&mock, "session.set_model")
	testing.expect(t, sent && strings.contains(payload, `"model":"m2"`), "V8: a11y Press on dropdown row must select model")
	testing.expect(t, !v.shell.dropdown.open)

	// 5. While disabled (model switch pending), pressing model trigger auto-ID is ignored
	_ = view_render_frame(v, 8.4)
	view_a11y_action(v, mod_id, i32(a11y.Action_Kind.Press))
	_ = view_render_frame(v, 8.5)
	testing.expect(t, !v.shell.dropdown.open, "V8: disabled button must ignore a11y Press")
}

// ============================================================================
// B2–B7 Tests: Request Card, Submission, Focus, 5 States, Chat Inline, Jump
// ============================================================================

@(private)
s4b_send_inbox_snap :: proc(v: ^View, data_json: string) {
	sub_id := strings.clone(proto.store_topic_sub_id(&v.store, .Inbox_List), context.temp_allocator)
	frame := strings.concatenate({`{"kind":"snap","subId":"`, sub_id, `","topic":"inbox.list","data":`, data_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s4b_send_inbox_ops :: proc(v: ^View, ops_json: string) {
	sub_id := strings.clone(proto.store_topic_sub_id(&v.store, .Inbox_List), context.temp_allocator)
	frame := strings.concatenate({`{"kind":"ops","subId":"`, sub_id, `","topic":"inbox.list","ops":`, ops_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s4b_send_transcript_snap :: proc(v: ^View, data_json: string) {
	sub_id := strings.clone(proto.store_topic_sub_id(&v.store, .Transcript_Entries), context.temp_allocator)
	frame := strings.concatenate({`{"kind":"snap","subId":"`, sub_id, `","topic":"transcript.entries","data":`, data_json, `}`}, context.temp_allocator)
	view_handle_transport_frame(v, transmute([]u8)frame, true)
}

@(private)
s4b_frame_has_text :: proc(v: ^View, needle: string) -> bool {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == needle || b.aria.label == needle do return true
	}
	return false
}

@(private)
s4b_count_text :: proc(v: ^View, needle: string) -> int {
	cnt := 0
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == needle do cnt += 1
	}
	return cnt
}

@(private)
s4b_find_box_by_text :: proc(v: ^View, needle: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.text == needle do return b
	}
	return nil
}

@(private)
s4b_find_box_by_aria :: proc(v: ^View, needle: string) -> ^ui.UI_Box {
	for _, b in v.shell.ui.box_cache {
		if b.last_frame_touched != v.shell.ui.frame_index do continue
		if b.aria.label == needle do return b
	}
	return nil
}

@(private)
s4b_click_box :: proc(v: ^View, b: ^ui.UI_Box, now_s: f64) {
	cx := (b.rect.x0 + b.rect.x1) * 0.5
	cy := (b.rect.y0 + b.rect.y1) * 0.5
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 0, x = cx, y = cy, timestamp_sec = now_s})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 1, button = 1, x = cx, y = cy, timestamp_sec = now_s + 0.01})
	_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 2, button = 1, x = cx, y = cy, timestamp_sec = now_s + 0.02})
}

@(test)
test_s4b_b2_choices_dedup_no_preselect_readonly_and_shared_draft :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 3,
		"waiting": [
			{
				"id": "req_ch",
				"sessionId": "ses_1",
				"sessionTitle": "Alpha Session",
				"kind": "pi.things.question",
				"title": "Pick deploy target",
				"question": "Pick deploy target",
				"why": "Pick deploy target",
				"asker": "Alpha agent",
				"choices": ["Canary", "Staging", "Canary", "Prod"],
				"canAnswer": true,
				"anchor": {"session": "ses_1", "conversation": "c1", "entryId": "e1"},
				"createdAt": 1766563500000
			},
			{
				"id": "req_elev",
				"sessionId": "ses_1",
				"sessionTitle": "Alpha Session",
				"kind": "pi.things.elevation",
				"title": "Admin for build",
				"why": "Needs runner update",
				"canAnswer": true,
				"createdAt": 1766563600000
			},
			{
				"id": "req_ro",
				"sessionId": "ses_1",
				"sessionTitle": "Alpha Session",
				"kind": "pi.things.question",
				"title": "Read-only question",
				"question": "Read-only question",
				"choices": ["A", "B"],
				"canAnswer": false,
				"createdAt": 1766563700000
			}
		],
		"history": []
	}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_ch")
	_ = view_render_frame(v, 10.0)
	testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))

	// 1. Deduplicated choices (Canary appears once), why == title NOT repeated, nothing preselected -> Submit disabled
	testing.expect_value(t, s4b_count_text(v, "Canary"), 1)
	testing.expect_value(t, s4b_count_text(v, "Pick deploy target"), 2) // once in list row, once in detail title (not repeated as why)
	sub_btn := s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && (.Disabled in sub_btn.flags), "B2: Submit must be disabled when nothing is selected")

	// 2. Click "Staging" -> selects by text, Submit becomes enabled
	stg := s4b_find_box_by_aria(v, "Staging")
	testing.expect(t, stg != nil)
	if stg != nil {
		s4b_click_box(v, stg, 10.1)
	}
	_ = view_render_frame(v, 10.2)
	draft := ui.shell_get_request_draft(&v.shell, "req_ch")
	testing.expect(t, draft != nil && draft.selected_choice == "Staging")
	sub_btn = s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && !(.Disabled in sub_btn.flags), "B2: Submit must enable once choice selected")

	// 3. Shared draft across Inbox and Chat: navigate to ses_1, "Staging" is still selected with zero key conflicts
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"tool","toolName":"ask","toolStatus":"done","text":"asked"}]}`)
	_ = view_render_frame(v, 10.3)
	testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))
	chat_stg := s4b_find_box_by_aria(v, "Staging")
	testing.expect(t, chat_stg != nil && chat_stg.aria.checked, "B2: Chat inline card must share selected choice with Inbox")

	// 4. Reordering choices keeps "Staging" selected; removing "Staging" clears selection
	s4b_send_inbox_snap(v, `{
		"unreadCount": 3,
		"waiting": [
			{
				"id": "req_ch",
				"sessionId": "ses_1",
				"sessionTitle": "Alpha Session",
				"kind": "pi.things.question",
				"title": "Pick deploy target",
				"question": "Pick deploy target",
				"choices": ["Prod", "Staging", "Canary"],
				"canAnswer": true,
				"anchor": {"session": "ses_1", "conversation": "c1", "entryId": "e1"},
				"createdAt": 1766563500000
			},
			{"id":"req_elev","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.elevation","title":"Admin for build","why":"Needs runner update","canAnswer":true,"createdAt":1766563600000},
			{"id":"req_ro","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Read-only question","question":"Read-only question","choices":["A","B"],"canAnswer":false,"createdAt":1766563700000}
		],
		"history": []
	}`)
	testing.expect(t, draft.selected_choice == "Staging", "B2: reordering choices must keep selected text")

	s4b_send_inbox_snap(v, `{
		"unreadCount": 3,
		"waiting": [
			{
				"id": "req_ch",
				"sessionId": "ses_1",
				"sessionTitle": "Alpha Session",
				"kind": "pi.things.question",
				"title": "Pick deploy target",
				"question": "Pick deploy target",
				"choices": ["Prod", "Canary"],
				"canAnswer": true,
				"anchor": {"session": "ses_1", "conversation": "c1", "entryId": "e1"},
				"createdAt": 1766563500000
			},
			{"id":"req_elev","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.elevation","title":"Admin for build","why":"Needs runner update","canAnswer":true,"createdAt":1766563600000},
			{"id":"req_ro","sessionId":"ses_1","sessionTitle":"Alpha Session","kind":"pi.things.question","title":"Read-only question","question":"Read-only question","choices":["A","B"],"canAnswer":false,"createdAt":1766563700000}
		],
		"history": []
	}`)
	testing.expect(t, len(draft.selected_choice) == 0, "B2: removing chosen option must clear selection")

	// 5. Non-question elevation has Decline + Handle in Classic, no Submit; canAnswer: false hides all controls
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_elev")
	_ = view_render_frame(v, 10.4)
	testing.expect(t, s4b_frame_has_text(v, "Decline") && s4b_frame_has_text(v, "Handle in Classic") && !s4b_frame_has_text(v, "Submit"))

	ui.shell_set_inbox_selected_id(&v.shell, "req_ro")
	_ = view_render_frame(v, 10.5)
	testing.expect(t, s4b_frame_has_text(v, "Read-only question"))
	testing.expect(t, !s4b_frame_has_text(v, "Submit") && !s4b_frame_has_text(v, "Decline") && !s4b_frame_has_text(v, "Handle in Classic"))
	testing.expect(t, s4b_find_box_by_aria(v, "A") == nil, "B2: canAnswer=false must not render choices")

	// 6. canAnswer toggling true -> false blurs active input & cancels pending decline; leaving waiting frees draft
	s4b_send_inbox_snap(v, `{"unreadCount":1,"waiting":[{"id":"req_ft","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Note?","question":"Note?","canAnswer":true,"createdAt":1766563800000}],"history":[]}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_ft")
	_ = view_render_frame(v, 10.6)
	ui.shell_focus_inbox_answer(&v.shell, "req_ft")
	view_insert_text(v, "draft text")
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_ft")
	// Toggle canAnswer -> false
	s4b_send_inbox_snap(v, `{"unreadCount":1,"waiting":[{"id":"req_ft","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Note?","question":"Note?","canAnswer":false,"createdAt":1766563800000}],"history":[]}`)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	// Request leaves waiting -> draft is freed
	s4b_send_inbox_snap(v, `{"unreadCount":0,"waiting":[],"history":[]}`)
	testing.expect(t, ui.shell_get_request_draft(&v.shell, "req_ft") == nil, "B2: draft must be freed when request leaves waiting")
}

@(test)
test_s4b_b2_free_text_limits_and_verbatim_json :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{"unreadCount":1,"waiting":[{"id":"req_txt","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Explain?","question":"Explain?","canAnswer":true,"createdAt":1766563500000}],"history":[]}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_txt")
	_ = view_render_frame(v, 11.0)
	ui.shell_focus_inbox_answer(&v.shell, "req_txt")

	// 1. Whitespace-only disables Submit
	view_insert_text(v, "   \t  ")
	_ = view_render_frame(v, 11.1)
	sub_btn := s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && (.Disabled in sub_btn.flags), "B2: whitespace-only answer must disable Submit")

	// 2. 4000 UTF-16 code units (2000 surrogate-pair emojis) allowed; 4001 rejected with inline error
	draft := ui.shell_get_request_draft(&v.shell, "req_txt")
	testing.expect(t, draft != nil)
	ime.text_buffer_clear(&draft.text)
	b4000: strings.Builder
	strings.builder_init(&b4000, context.temp_allocator)
	for _ in 0 ..< 2000 {
		strings.write_string(&b4000, "🚀") // 2 UTF-16 units each -> 4000 total
	}
	ime.text_buffer_insert(&draft.text, strings.to_string(b4000))
	v.dirty = true
	_ = view_render_frame(v, 11.2)
	sub_btn = s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && !(.Disabled in sub_btn.flags), "B2: exactly 4000 UTF-16 code units must be allowed")
	testing.expect(t, !s4b_frame_has_text(v, "Answer must be 4,000 characters or fewer."))

	ime.text_buffer_insert(&draft.text, "a") // 4001 UTF-16 code units
	v.dirty = true
	_ = view_render_frame(v, 11.3)
	sub_btn = s4b_find_box_by_text(v, "Submit")
	testing.expect(t, sub_btn != nil && (.Disabled in sub_btn.flags), "B2: 4001 UTF-16 code units must disable Submit")
	testing.expect(t, s4b_frame_has_text(v, "Answer must be 4,000 characters or fewer."), "B2: must show inline too_long message")

	// 3. Verbatim answer with quotes, backslashes, Chinese, emoji, and leading/trailing spaces
	verbatim := `  "hello\world" 🚀 中文  `
	ime.text_buffer_clear(&draft.text)
	ime.text_buffer_insert(&draft.text, verbatim)
	v.dirty = true
	_ = view_render_frame(v, 11.4)
	s4a_clear_mock(&mock)
	ok := ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_txt")
	flush_shell_effects(v)
	testing.expect(t, ok)

	_, payload, sent := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, sent, "B2: must send inbox.respond call")
	parsed, err := json.parse(transmute([]u8)payload, allocator = context.temp_allocator)
	testing.expect(t, err == .None, "B2: emitted JSON must parse cleanly")
	if root, r_ok := parsed.(json.Object); r_ok {
		if params, p_ok := root["params"].(json.Object); p_ok {
			note_val, _ := params["note"].(json.String)
			dec_val, _ := params["decision"].(json.String)
			testing.expect_value(t, dec_val, "approve")
			testing.expect_value(t, note_val, verbatim)
		}
	}
}

@(test)
test_s4b_b3_concurrent_submit_disconnect_error_and_decline_mutex :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_a","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q A","question":"Q A","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563500000},
			{"id":"req_b","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q B","question":"Q B","canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 12.0)

	// Prepare drafts for both req_a and req_b
	da := ui.shell_get_or_create_request_draft(&v.shell, "req_a")
	ui.request_draft_set_choice(da, "Yes")
	db := ui.shell_get_or_create_request_draft(&v.shell, "req_b")
	ime.text_buffer_insert(&db.text, "Keep note")

	// 1. Submit both concurrently; duplicate submit on req_a rejected while in flight
	s4a_clear_mock(&mock)
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_a"))
	call_a := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	testing.expect(t, !ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_a"), "B3: single in-flight per request id")
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_b"), "B3: different requests can submit concurrently")
	call_b := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	flush_shell_effects(v)

	// While submitting, Decline is blocked on req_a
	ui.shell_start_inbox_decline(&v.shell, &v.store, "req_a")
	testing.expect_value(t, ui.shell_inbox_decline_state(&v.shell, "req_a"), ui.Inbox_Decline_State.None)

	// 2. Results arrive OUT OF ORDER (req_b first, then req_a) -> both transition to .Accepted, neither removed locally, no "Declined" toast!
	res_b := tjson_id(`{"kind":"result","callId":"%s","data":{"ok":true}}`, call_b)
	view_handle_transport_frame(v, transmute([]u8)res_b, true)
	testing.expect_value(t, db.submit_state, ui.Request_Submit_State.Accepted)
	testing.expect_value(t, da.submit_state, ui.Request_Submit_State.Sending)
	testing.expect_value(t, len(v.store.inbox_waiting), 2)
	testing.expect(t, v.shell.toast_msg != "Declined", "B3: approve result must never toast Declined")

	res_a := tjson_id(`{"kind":"result","callId":"%s","data":{"ok":true}}`, call_a)
	view_handle_transport_frame(v, transmute([]u8)res_a, true)
	testing.expect_value(t, da.submit_state, ui.Request_Submit_State.Accepted)
	testing.expect_value(t, len(v.store.inbox_waiting), 2)

	// 3. Reconnect snap resets still-waiting .Accepted back to .Idle; test call error keeps draft & shows inline reason
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_a","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q A","question":"Q A","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563500000},
			{"id":"req_b","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q B","question":"Q B","canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)
	testing.expect_value(t, da.submit_state, ui.Request_Submit_State.Idle)
	testing.expect_value(t, db.submit_state, ui.Request_Submit_State.Idle)

	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_b"))
	err_call := strings.clone(proto.last_pending_call_id(&v.store), context.temp_allocator)
	flush_shell_effects(v)
	err_frame := tjson_id(`{"kind":"error","callId":"%s","code":"invalid","message":"Request already closed"}`, err_call)
	view_handle_transport_frame(v, transmute([]u8)err_frame, true)
	testing.expect_value(t, db.submit_state, ui.Request_Submit_State.Idle)
	testing.expect_value(t, ime.text_buffer_string(&db.text), "Keep note")
	testing.expect_value(t, db.error_msg, "Request already closed")
	ui.shell_set_inbox_selected_id(&v.shell, "req_b")
	_ = view_render_frame(v, 12.1)
	testing.expect(t, s4b_frame_has_text(v, "Request already closed"), "B3: backend error must display inline in card")

	// 4. Disconnect during submit -> .Disconnected shows unconfirmed; reconnect snap with req_a present restores editable, req_b gone frees draft
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_a"))
	testing.expect(t, ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_b"))
	flush_shell_effects(v)
	view_handle_transport_closed(v, 1006)
	testing.expect_value(t, da.submit_state, ui.Request_Submit_State.Disconnected)
	testing.expect_value(t, db.submit_state, ui.Request_Submit_State.Disconnected)
	_ = view_render_frame(v, 12.2)
	testing.expect(t, s4b_frame_has_text(v, "Connection lost. Not sure whether your answer was delivered."))

	// Reconnect: req_a still waiting, req_b moved to history
	view_handle_transport_open(v)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	view_handle_transport_frame(v, transmute([]u8)hello, true)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [
			{"id":"req_a","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q A","question":"Q A","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563500000}
		],
		"history": [
			{"id":"req_b","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q B","decision":"approved","outcome":"resolved","by":"Ann","answer":"Keep note","resolvedAt":1766563700000}
		]
	}`)
	testing.expect_value(t, da.submit_state, ui.Request_Submit_State.Idle)
	testing.expect_value(t, da.selected_choice, "Yes")
	testing.expect(t, ui.shell_get_request_draft(&v.shell, "req_b") == nil, "B3: settled request draft must be freed after reconnect snap")

	// 5. Mutual exclusion with 5s delayed decline: pending decline hides Submit, shows only Undo, blocks submit
	ui.shell_set_inbox_selected_id(&v.shell, "req_a")
	ui.shell_start_inbox_decline(&v.shell, &v.store, "req_a")
	_ = view_render_frame(v, 12.3)
	testing.expect(t, s4b_frame_has_text(v, "Undo"))
	testing.expect(t, !s4b_frame_has_text(v, "Submit"), "B3: 5s pending decline must hide Submit and show only Undo")
	testing.expect(t, !ui.shell_submit_inbox_answer(&v.shell, &v.store, "req_a"), "B3: cannot submit while decline is pending")
	ui.shell_undo_inbox_decline(&v.shell)

	// 6. Approve result with empty decline.call_id while another decline is Sending must NOT clear decline or toast "Declined"
	v.shell.decline.state = .Sending
	if len(v.shell.decline.call_id) > 0 {
		delete(v.shell.decline.call_id)
		v.shell.decline.call_id = ""
	}
	v.shell.toast_active = false
	if len(v.shell.toast_msg) > 0 {
		delete(v.shell.toast_msg)
		v.shell.toast_msg = ""
	}
	ui.shell_handle_call_result(&v.shell, &v.store, "c_unrelated_approve", .Inbox_Respond, "approve")
	testing.expect_value(t, v.shell.decline.state, ui.Inbox_Decline_State.Sending)
	testing.expect(t, v.shell.toast_msg != "Declined", "B3: approve result must not be mistaken for reject success")
	v.shell.decline.state = .None
}

@(test)
test_s4b_b4_answer_focus_ime_jk_esc_and_composer_isolation :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. New request arriving while Composer is focused must NOT steal Composer focus
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"c1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}`)
	_ = view_render_frame(v, 13.0)
	testing.expect(t, v.shell.composer_focused)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_1","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q1","question":"Q1","canAnswer":true,"anchor":{"session":"ses_1","conversation":"c1","entryId":"e1"},"createdAt":1766563500000},
			{"id":"req_2","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q2","question":"Q2","canAnswer":true,"createdAt":1766563600000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 13.1)
	testing.expect(t, v.shell.composer_focused && len(v.shell.focused_answer_request_id) == 0, "B4: arriving request must not steal Composer focus")

	// 2. Click inline answer input in Chat -> focuses answer, unfocuses Composer; IME compose + Enter does NOT submit!
	ans_box := s4b_find_box_by_aria(v, "Your answer")
	testing.expect(t, ans_box != nil)
	if ans_box != nil {
		s4b_click_box(v, ans_box, 13.2)
	}
	testing.expect_value(t, v.shell.focused_answer_request_id, "req_1")
	testing.expect(t, !v.shell.composer_focused)

	// S6-A A8: Multi-line answer input preserves newlines (normalizing \r\n -> \n).
	view_insert_text(v, "line1\r\nline2\n")
	draft1 := ui.shell_get_request_draft(&v.shell, "req_1")
	testing.expect_value(t, ime.text_buffer_string(&draft1.text), "line1\nline2\n")

	// IME composition active -> Cmd/Ctrl+Enter must NOT submit
	submit_mod: u32 = (v.store.host_ctx.platform == .MacOS || (v.store.host_ctx.platform == .Unknown && ODIN_OS == .Darwin)) ? 8 : 2
	view_set_ime_composition(v, "zhong", 0, 5)
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter, submit_mod)
	_, _, sent_ime := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, !sent_ime, "B4: Cmd/Ctrl+Enter during active IME composition must NOT submit")

	// Esc blurs answer input and cancels active IME composition
	_ = s4a_send_key(v, .Escape)
	testing.expect_value(t, v.shell.focused_answer_request_id, "")
	testing.expect(t, !v.shell.ime_comp.active, "B4: Esc must cancel IME composition when blurring answer box")

	// 3. In Inbox: focused answer box lets J/K type text instead of navigating; unfocused J/K navigates
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_1")
	_ = view_render_frame(v, 13.3)
	ui.shell_focus_inbox_answer(&v.shell, "req_1")
	testing.expect(t, !s4a_send_key(v, .J), "B4: J must not navigate Inbox while answer box is focused")
	testing.expect_value(t, v.shell.inbox_selected_id, "req_1")
	view_insert_text(v, "j")
	testing.expect_value(t, ime.text_buffer_string(&draft1.text), "line1\nline2\nj")

	// IME commit + Cmd/Ctrl+Enter submits cleanly!
	view_set_ime_composition(v, "wen", 0, 3)
	view_commit_ime_text(v, "文\n字")
	testing.expect_value(t, ime.text_buffer_string(&draft1.text), "line1\nline2\nj文\n字")
	s4a_clear_mock(&mock)
	_ = s4a_send_key(v, .Enter, submit_mod)
	_, payload, sent_enter := s4a_extract_last_call(&mock, "inbox.respond")
	testing.expect(t, sent_enter && strings.contains(payload, `"note":"line1\nline2\nj文\n字"`), "B4/S6-A: Cmd/Ctrl+Enter must submit valid answer")
	testing.expect_value(t, v.shell.focused_answer_request_id, "")

	// Unfocused J now navigates to req_2, and static UI settles to zero idle frames
	testing.expect(t, s4a_send_key(v, .J))
	testing.expect_value(t, v.shell.inbox_selected_id, "req_2")
	for step in 0 ..< 12 {
		_ = view_render_frame(v, 14.0 + f64(step) * 0.05)
	}
	testing.expect(t, !ui.shell_needs_next_frame(&v.shell, 14.6), "B4: static Inbox must settle to zero idle frames")
}

@(test)
test_s4b_b5_five_states_outcome_lines_and_inplace_settled :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_watch","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Ship tonight?","question":"Ship tonight?","choices":["Yes","No"],"canAnswer":true,"createdAt":1766563500000},
			{"id":"req_next","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Other waiting","question":"Other waiting","canAnswer":true,"createdAt":1766563600000}
		],
		"history": [
			{"id":"h_q_both","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q both","outcome":"resolved","by":"Ann","answer":"Blue-Green","resolvedAt":1766559000000},
			{"id":"h_q_by","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q by","outcome":"resolved","by":"Ann","resolvedAt":1766558900000},
			{"id":"h_q_ans","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q ans","outcome":"resolved","answer":"Raw only answer","resolvedAt":1766558800000},
			{"id":"h_elev_by","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.elevation","title":"Elev approved","outcome":"resolved","by":"Ann","resolvedAt":1766558700000},
			{"id":"h_decl","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.elevation","title":"Elev declined","outcome":"declined","by":"Vic","resolvedAt":1766558600000},
			{"id":"h_exp","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q expired","outcome":"expired","resolvedAt":1766558500000},
			{"id":"h_cls","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Q closed","outcome":"closed","closedWhy":"asker-gone","resolvedAt":1766558400000}
		]
	}`)

	// 1. Verify all outcome line variants in EN and zh-Hans
	v.shell.inbox_history_tab = true
	Case :: struct {
		id:      string,
		en_line: string,
		zh_line: string,
		badge_en: string,
	}
	cases := [?]Case{
		{"h_q_both", "Ann answered: Blue-Green", "Ann 答复：Blue-Green", "Answered"},
		{"h_q_by", "Answered by Ann", "Ann 已答复", "Answered"},
		{"h_q_ans", "Raw only answer", "Raw only answer", "Answered"},
		{"h_elev_by", "Approved by Ann", "Ann 已批准", "Approved"},
		{"h_decl", "Declined by Vic", "Vic 已拒绝", "Declined"},
		{"h_exp", "", "", "Expired"},
		{"h_cls", "Requester is gone", "发起方已不存在", "Closed"},
	}
	t_now: f64 = 15.0
	for c in cases {
		ui.shell_set_inbox_selected_id(&v.shell, c.id)
		view_set_language_pref(v, .En)
		_ = view_render_frame(v, t_now); t_now += 0.05
		testing.expectf(t, s4b_frame_has_text(v, c.badge_en), "B5: %s must show badge %q", c.id, c.badge_en)
		if len(c.en_line) > 0 {
			testing.expectf(t, s4b_frame_has_text(v, c.en_line), "B5: %s must show EN outcome %q", c.id, c.en_line)
		}
		if c.id == "h_elev_by" {
			detail_has_answered := false
			for _, b in v.shell.ui.box_cache {
				if b.last_frame_touched == v.shell.ui.frame_index && b.rect.x0 > 600.0 && b.text == "Answered by Ann" {
					detail_has_answered = true
				}
			}
			testing.expect(t, !detail_has_answered, "B5: non-question detail must never say Answered")
		}
		view_set_language_pref(v, .Zh_Hans)
		_ = view_render_frame(v, t_now); t_now += 0.05
		if len(c.zh_line) > 0 {
			testing.expectf(t, s4b_frame_has_text(v, c.zh_line), "B5: %s must show ZH outcome %q", c.id, c.zh_line)
		}
	}

	// 2. In-place settled transition: viewing waiting `req_watch` -> answered elsewhere -> detail transitions in-place!
	view_set_language_pref(v, .En)
	v.shell.inbox_history_tab = false
	ui.shell_set_inbox_selected_id(&v.shell, "req_watch")
	_ = view_render_frame(v, t_now); t_now += 0.05
	testing.expect(t, s4b_frame_has_text(v, "Waiting for an answer"))

	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [
			{"id":"req_next","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Other waiting","question":"Other waiting","canAnswer":true,"createdAt":1766563600000}
		],
		"history": [
			{"id":"req_watch","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Ship tonight?","outcome":"resolved","by":"Vic","answer":"Yes","resolvedAt":1766563700000}
		]
	}`)
	_ = view_render_frame(v, t_now); t_now += 0.05
	testing.expect_value(t, v.shell.inbox_selected_id, "req_watch")
	testing.expect(t, s4b_frame_has_text(v, "Answered"), "B5: detail must transition in-place to settled status")
	testing.expect(t, s4b_frame_has_text(v, "Vic answered: Yes"), "B5: detail must show settled actor and answer")
	testing.expect(t, !s4b_frame_has_text(v, "Select a request on the left"))
}

@(test)
test_s4b_b6_chat_inline_cards_subagent_and_zero_entries :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// 1. Session with 0 transcript entries still renders waiting card for that session
	s4b_send_transcript_snap(v, `{"session":"ses_1","conversation":"conv_main","run":"idle","entries":[]}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [
			{"id":"req_zero","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"First question before entries","question":"First question before entries","canAnswer":true,"anchor":{"session":"ses_1","conversation":"conv_main","entryId":"e_missing"},"createdAt":1766563500000}
		],
		"history": []
	}`)
	_ = view_render_frame(v, 16.0)
	testing.expect(t, s4b_frame_has_text(v, "First question before entries"), "B6: waiting card must render even when transcript has 0 entries")

	// 2. Main conversation entries + anchored waiting + subagent waiting (same entryId, different conv!) + anchored settled + unmatched settled
	s4b_send_transcript_snap(v, `{
		"session": "ses_1",
		"conversation": "conv_main",
		"run": "idle",
		"entries": [
			{"id":"e1","role":"user","text":"Entry One"},
			{"id":"e2","role":"assistant","text":"Entry Two"}
		]
	}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 2,
		"waiting": [
			{"id":"req_main","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Main anchored question","question":"Main anchored question","canAnswer":true,"anchor":{"session":"ses_1","conversation":"conv_main","entryId":"e1"},"createdAt":1766563500000},
			{"id":"req_sub","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Subagent question","question":"Subagent question","canAnswer":true,"anchor":{"session":"ses_1","conversation":"conv_subagent","entryId":"e1"},"createdAt":1766563600000}
		],
		"history": [
			{"id":"h_match","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Settled on e1","outcome":"resolved","by":"Ann","answer":"Done","anchor":{"session":"ses_1","conversation":"conv_main","entryId":"e1"},"resolvedAt":1766563400000},
			{"id":"h_orphan","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Settled missing entry","outcome":"resolved","by":"Ann","answer":"Hidden","anchor":{"session":"ses_1","conversation":"conv_main","entryId":"e999"},"resolvedAt":1766563300000},
			{"id":"h_sub","sessionId":"ses_1","sessionTitle":"Alpha","kind":"pi.things.question","title":"Settled wrong conv","outcome":"resolved","by":"Ann","answer":"HiddenSub","anchor":{"session":"ses_1","conversation":"conv_subagent","entryId":"e1"},"resolvedAt":1766563200000}
		]
	}`)
	_ = view_render_frame(v, 16.1)
	testing.expect_value(t, v.shell.ui.key_conflicts_this_frame, u32(0))

	e1_box := s4b_find_box_by_text(v, "Entry One")
	e2_box := s4b_find_box_by_text(v, "Entry Two")
	main_q := s4b_find_box_by_text(v, "Main anchored question")
	sub_q := s4b_find_box_by_text(v, "Subagent question")
	settled_q := s4b_find_box_by_text(v, "Settled on e1")

	testing.expect(t, e1_box != nil && e2_box != nil && main_q != nil && sub_q != nil && settled_q != nil)
	if e1_box != nil && e2_box != nil && main_q != nil && sub_q != nil && settled_q != nil {
		// Main anchored waiting & settled cards appear BETWEEN Entry One and Entry Two
		testing.expect(t, main_q.rect.y0 > e1_box.rect.y0 && main_q.rect.y0 < e2_box.rect.y0, "B6: anchored waiting card must appear after matching entry")
		testing.expect(t, settled_q.rect.y0 > e1_box.rect.y0 && settled_q.rect.y0 < e2_box.rect.y0, "B6: anchored settled card must appear after matching entry")
		// Subagent waiting card (same entryId e1, different conversation) appears at the BOTTOM (below Entry Two)!
		testing.expect(t, sub_q.rect.y0 > e2_box.rect.y0, "B6: subagent question with different conversation must appear at transcript bottom")
	}
	// Unmatched & wrong-conversation settled cards MUST NOT appear in Chat
	testing.expect(t, !s4b_frame_has_text(v, "Settled missing entry"), "B6: unmatched settled card must not render")
	testing.expect(t, !s4b_frame_has_text(v, "Settled wrong conv"), "B6: wrong-conversation settled card must not render")
}

@(test)
test_s4b_b7_open_in_session_scroll_deferred_missing_and_cancel :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	eng, v := s4a_setup_two_sessions(&mock)
	defer view_destroy(v)
	defer engine_destroy(eng)

	// Build a long transcript (30 entries) for ses_2
	tb: strings.Builder
	strings.builder_init(&tb, context.temp_allocator)
	strings.write_string(&tb, `{"session":"ses_2","conversation":"conv_2","run":"idle","entries":[`)
	for i in 0 ..< 30 {
		if i > 0 do strings.write_byte(&tb, ',')
		idx_s := fmt.tprintf("%d", i)
		strings.write_string(&tb, `{"id":"e_`)
		strings.write_string(&tb, idx_s)
		strings.write_string(&tb, `","role":"assistant","text":"Message number `)
		strings.write_string(&tb, idx_s)
		strings.write_string(&tb, ` — detailed body text to ensure sufficient vertical height for scrolling tests."}`)
	}
	strings.write_string(&tb, `]}`)
	long_transcript := strings.to_string(tb)

	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	s4b_send_inbox_snap(v, `{
		"unreadCount": 1,
		"waiting": [
			{"id":"req_jump","sessionId":"ses_2","sessionTitle":"Beta Session","kind":"pi.things.question","title":"Jump target","question":"Jump target","canAnswer":true,"anchor":{"session":"ses_2","conversation":"conv_2","entryId":"e_18"},"createdAt":1766563500000}
		],
		"history": [
			{"id":"h_missing","sessionId":"ses_2","sessionTitle":"Beta Session","kind":"pi.things.question","title":"Missing entry","outcome":"resolved","by":"Ann","answer":"Ok","anchor":{"session":"ses_2","conversation":"conv_2","entryId":"e_999"},"resolvedAt":1766563400000},
			{"id":"h_no_anchor","sessionId":"ses_2","sessionTitle":"Beta Session","kind":"pi.things.elevation","title":"No anchor","outcome":"declined","by":"Ann","resolvedAt":1766563300000}
		]
	}`)
	ui.shell_set_inbox_selected_id(&v.shell, "req_jump")
	_ = view_render_frame(v, 17.0)

	// 1. Deferred jump: click "Open in session" BEFORE ses_2 transcript arrives
	open_btn := s4b_find_box_by_text(v, "Open in session")
	testing.expect(t, open_btn != nil, "B7: Open in session button must exist")
	if open_btn != nil {
		s4b_click_box(v, open_btn, 17.1)
	}
	testing.expect_value(t, v.store.active_session_id, "ses_2")
	testing.expect(t, v.shell.pending_jump.active && v.shell.pending_jump.entry_id == "e_18", "B7: jump must stay pending until transcript is ready")

	// Transcript arrives -> next frame scrolls e_18 into upper viewport and clears pending_jump with zero idle frames
	s4b_send_transcript_snap(v, long_transcript)
	_ = view_render_frame(v, 17.2)
	testing.expect(t, !v.shell.pending_jump.active, "B7: pending jump must clear once executed")
	sb := v.shell.transcript_scroll_box
	e18 := s4b_find_box_by_text(v, "Message number 18 — detailed body text to ensure sufficient vertical height for scrolling tests.")
	testing.expect(t, sb != nil && e18 != nil)
	if sb != nil && e18 != nil {
		testing.expect(t, sb.scroll.y > 50.0, "B7: transcript must have scrolled down to e_18")
		testing.expect(t, e18.rect.y0 >= sb.rect.y0 && e18.rect.y0 <= sb.rect.y0 + ui.rect_h(sb.rect) * 0.45, "B7: target entry must land in upper viewport")
	}
	testing.expect(t, !ui.shell_needs_next_frame(&v.shell, 17.2), "B7: jump must not cause idle frame spin")

	// 2. Missing entry scrolls to bottom (`max_sy`)
	view_handle_page_message(v, `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`)
	v.shell.inbox_history_tab = true
	ui.shell_set_inbox_selected_id(&v.shell, "h_missing")
	_ = view_render_frame(v, 17.3)
	open_btn = s4b_find_box_by_text(v, "Open in session")
	testing.expect(t, open_btn != nil)
	if open_btn != nil {
		s4b_click_box(v, open_btn, 17.4)
	}
	_ = view_render_frame(v, 17.5)
	sb = v.shell.transcript_scroll_box
	testing.expect(t, sb != nil)
	if sb != nil {
		max_sy := max(f32(0.0), sb.view_bounds.y - ui.rect_h(sb.rect))
		testing.expect(t, max_sy > 50.0 && abs(sb.scroll.y - max_sy) < 1.0, "B7: missing entry must scroll to bottom")
	}

	// 3. Cancel on user wheel scroll before transcript arrives
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	_ = view_render_frame(v, 17.6)
	ui.shell_open_inbox_item_in_session(&v.shell, &v.store, "ses_2", true, proto.Inbox_Anchor{session = "ses_2", conversation = "conv_2", entry_id = "e_18"})
	flush_shell_effects(v)
	_ = view_render_frame(v, 17.7)
	testing.expect(t, v.shell.pending_jump.active)
	if v.shell.transcript_scroll_box != nil {
		sr := v.shell.transcript_scroll_box.rect
		_ = view_handle_pointer(v, Pointer_Event{struct_size = size_of(Pointer_Event), phase = 4, x = (sr.x0 + sr.x1) * 0.5, y = (sr.y0 + sr.y1) * 0.5, dy = -2.0, timestamp_sec = 17.8})
	}
	testing.expect(t, !v.shell.pending_jump.active, "B7: user scroll must cancel pending jump")

	// 4. Cancel when switching to another session
	ui.shell_open_inbox_item_in_session(&v.shell, &v.store, "ses_2", true, proto.Inbox_Anchor{session = "ses_2", conversation = "conv_2", entry_id = "e_18"})
	flush_shell_effects(v)
	testing.expect(t, v.shell.pending_jump.active)
	view_handle_page_message(v, `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`)
	testing.expect(t, !v.shell.pending_jump.active, "B7: switching session must cancel pending jump")

	// 5. History item without anchor opens session without scheduling a jump
	ui.shell_open_inbox_item_in_session(&v.shell, &v.store, "ses_2", false, {})
	flush_shell_effects(v)
	testing.expect_value(t, v.store.active_session_id, "ses_2")
	testing.expect(t, !v.shell.pending_jump.active, "B7: item without anchor must not schedule jump")
}
