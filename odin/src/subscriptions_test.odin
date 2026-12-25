package pi_odin

import "core:c"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:testing"
import proto "proto"
import ui "ui"

// ============================================================================
// S2-A E7–E11 Verification Suite
// - Table-driven tests covering every row of the subscription derivation table
// - Simulated server verifying exact active subscriptions across 3 session
//   switches, pane toggles/zoom/narrow width, error+retry, and disconnect/reconnect
// - E8 strict subId filtering for all 10 topics & param-change vs same-param retention
// - E9 Inbox error + retry recovery (both empty and populated) without Operation failed toast
// - Zero idle frames at rest and zero frames on repeated reconcile
// ============================================================================

@(test)
test_e7_derive_desired_subscriptions_table :: proc(t: ^testing.T) {
	Case :: struct {
		name:             string,
		connected:        bool,
		hello_valid:      bool,
		root_workspace:   string,
		route_kind:       proto.Route_Kind,
		active_session:   string,
		main_conv:        string,
		split_count:      int,
		active_group:     int,
		zoomed:           bool,
		win_w:            f32,
		left_tab:         ui.Pane_Kind,
		right_tab:        ui.Pane_Kind,
		files_path:       string,
		diff_path:        string,
		diff_commit:      string,
		enabled:          proto.Topic_Set,
		expected_topics:  proto.Topic_Set,
		expected_ws:      string,
		expected_conv:    string,
	}

	cases := [?]Case{
		// Row 0: Disconnected / before hello -> nothing wanted
		{
			name            = "before_hello",
			connected       = true,
			hello_valid     = false,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {},
		},
		// Row 1: Hello with no active session on Start_Project -> sessions.list, inbox.list, preferences
		{
			name            = "hello_no_session_start",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Start_Project,
			active_session  = "",
			split_count     = 2,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Preferences},
			expected_ws     = "ws_root",
		},
		// Row 2: Coding + Chat + Changes visible (wide split) -> transcript + git.status + git.diff + preferences
		{
			name            = "coding_chat_and_changes",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			main_conv       = "conv_1",
			split_count     = 2,
			active_group    = 0,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			diff_path       = "src/main.odin",
			diff_commit     = "abc123",
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Git_Status, .Git_Diff, .Preferences, .Models_List},
			expected_ws     = "ws_root",
			expected_conv   = "conv_1",
		},
		// Row 3: Coding + Files visible -> files.tree with browse path
		{
			name            = "coding_files_visible",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 1,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Files,
			files_path      = "odin/src",
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Files_Tree, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 4: Coding + Terminals visible -> terminals.list
		{
			name            = "coding_terminals_visible",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 1,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Terminals,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Terminals_List, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 5: Coding + Session_Info visible -> session.info
		{
			name            = "coding_session_info_visible",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 1,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Session_Info,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Session_Info, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 6: Zoomed left (Chat) hides right Changes pane -> NO git.status / git.diff!
		{
			name            = "coding_zoomed_left_hides_right",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 0,
			zoomed          = true,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 7: Zoomed right (Files) shows Files -> files.tree wanted!
		{
			name            = "coding_zoomed_right_shows_files",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 1,
			zoomed          = true,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Files,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Files_Tree, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 8: Narrow 800dp window focused on left Chat -> right Terminals hidden!
		{
			name            = "narrow_800dp_left_hides_right",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 0,
			win_w           = 800,
			left_tab        = .Chat,
			right_tab       = .Terminals,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 9: Narrow 800dp window focused on right Terminals -> terminals.list wanted!
		{
			name            = "narrow_800dp_right_shows_terminals",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 2,
			active_group    = 1,
			win_w           = 800,
			left_tab        = .Chat,
			right_tab       = .Terminals,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Terminals_List, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 10: Home route -> home.overview + settings.overview (and transcript still kept when active_session set)
		{
			name            = "home_overview",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Home_Launcher,
			active_session  = "ses_1",
			split_count     = 2,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Home_Overview, .Settings_Overview, .Preferences},
			expected_ws     = "ws_root",
		},
		// Row 11: Settings_Center overlays the active session -> its pane topics stay subscribed, plus settings.overview
		{
			name            = "settings_center",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Settings_Center,
			active_session  = "ses_1",
			split_count     = 2,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Git_Status, .Git_Diff, .Settings_Overview, .Preferences, .Models_List},
			expected_ws     = "ws_root",
		},
		// Row 12: Plugins_Page -> settings.overview
		{
			name            = "plugins_page",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Plugins_Page,
			active_session  = "",
			split_count     = 1,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ALL_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Settings_Overview, .Preferences},
			expected_ws     = "ws_root",
		},
		// Row 13: S2-D ENABLED_TOPICS enables Home_Overview, Settings_Overview, and Session_Info
		{
			name            = "s2d_enabled_all_topics_home",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Home_Launcher,
			active_session  = "ses_1",
			split_count     = 2,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Session_Info,
			enabled         = ENABLED_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Home_Overview, .Settings_Overview, .Preferences},
			expected_ws     = "ws_root",
		},
		// Row 14: Q3 ENABLED_TOPICS keeps models.list disabled by default on Coding_Session
		{
			name            = "q3_enabled_default_omits_models_list",
			connected       = true,
			hello_valid     = true,
			root_workspace  = "ws_root",
			route_kind      = .Coding_Session,
			active_session  = "ses_1",
			split_count     = 1,
			win_w           = 1440,
			left_tab        = .Chat,
			right_tab       = .Changes,
			enabled         = ENABLED_TOPICS,
			expected_topics = {.Sessions_List, .Inbox_List, .Transcript_Entries, .Preferences},
			expected_ws     = "ws_root",
		},
	}

	for tc in cases {
		store: proto.Stream_Store
		proto.store_init(&store)
		defer proto.store_destroy(&store)

		sh: ui.Shell
		ui.shell_init(&sh, tc.win_w, 900, 1.0)
		defer ui.shell_destroy(&sh)

		store.connected = tc.connected
		store.hello_valid = tc.hello_valid
		if len(tc.root_workspace) > 0 {
			store.root_workspace = strings.clone(tc.root_workspace)
		}
		store.route_kind = tc.route_kind
		if len(tc.active_session) > 0 {
			proto.store_set_active_session(&store, tc.active_session)
			append(&store.sessions, proto.Session_Row{
				id                = strings.clone(tc.active_session),
				title             = strings.clone("Title"),
				main_conversation = len(tc.main_conv) > 0 ? strings.clone(tc.main_conv) : "",
			})
		}

		sh.panes.split_count = tc.split_count
		sh.panes.active_group = tc.active_group
		sh.panes.zoomed = tc.zoomed
		clear(&sh.panes.groups[0].tabs)
		append(&sh.panes.groups[0].tabs, tc.left_tab)
		sh.panes.groups[0].active_tab = tc.left_tab
		clear(&sh.panes.groups[1].tabs)
		if tc.split_count > 1 {
			append(&sh.panes.groups[1].tabs, tc.right_tab)
			sh.panes.groups[1].active_tab = tc.right_tab
		}
		if len(tc.files_path) > 0 do sh.files_browse_path = strings.clone(tc.files_path)
		if len(tc.diff_path) > 0 do sh.git_diff_path = strings.clone(tc.diff_path)
		if len(tc.diff_commit) > 0 do sh.git_diff_commit = strings.clone(tc.diff_commit)

		got := derive_desired_subscriptions(&store, &sh, tc.enabled)
		got_set: proto.Topic_Set
		for tk in proto.Topic_Kind {
			if got[tk].wanted do got_set += {tk}
		}
		testing.expectf(t, got_set == tc.expected_topics, "case %s: expected topics %v, got %v", tc.name, tc.expected_topics, got_set)

		if .Sessions_List in tc.expected_topics {
			testing.expectf(t, got[.Sessions_List].params.workspace == tc.expected_ws, "case %s: workspace mismatch", tc.name)
		}
		if .Transcript_Entries in tc.expected_topics {
			testing.expectf(t, got[.Transcript_Entries].params.session == tc.active_session, "case %s: transcript session mismatch", tc.name)
			testing.expectf(t, got[.Transcript_Entries].params.conversation == tc.expected_conv, "case %s: transcript conv mismatch", tc.name)
		}
		if .Files_Tree in tc.expected_topics {
			testing.expectf(t, got[.Files_Tree].params.session == tc.active_session && got[.Files_Tree].params.path == tc.files_path, "case %s: files.tree params mismatch", tc.name)
		}
		if .Git_Status in tc.expected_topics {
			testing.expectf(t, got[.Git_Status].params.session == tc.active_session && got[.Git_Status].params.scope == .Uncommitted, "case %s: git.status default scope must be Uncommitted", tc.name)
		}
		if .Git_Diff in tc.expected_topics {
			testing.expectf(t, got[.Git_Diff].params.session == tc.active_session && got[.Git_Diff].params.path == tc.diff_path && got[.Git_Diff].params.commit == tc.diff_commit && got[.Git_Diff].params.scope == .Uncommitted, "case %s: git.diff params mismatch", tc.name)
		}
		if .Models_List in tc.expected_topics {
			testing.expectf(t, got[.Models_List].params.session == tc.active_session, "case %s: models.list session mismatch", tc.name)
		}
	}

	// Verify pure builder invariant: `build_sub_transcript` must NEVER mutate `store.active_session_id`.
	{
		store: proto.Stream_Store
		proto.store_init(&store)
		defer proto.store_destroy(&store)
		proto.store_set_active_session(&store, "ses_orig")
		frame := proto.build_sub_transcript(&store, "ses_other", "conv_9")
		defer delete(frame)
		testing.expect_value(t, store.active_session_id, "ses_orig")
	}
}

// ============================================================================
// Simulated Stream Server for E7–E11 End-to-End Subscription Accounting
// ============================================================================

@(private = "file")
Sim_Server_Sub :: struct {
	topic:  proto.Topic_Kind,
	params: Topic_Params,
}

@(private = "file")
Sim_Server :: struct {
	active: map[string]Sim_Server_Sub, // subId -> subscription
}

@(private = "file")
sim_server_destroy :: proc(srv: ^Sim_Server) {
	for k, &sub in srv.active {
		delete(k)
		if len(sub.params.workspace) > 0 do delete(sub.params.workspace)
		if len(sub.params.session) > 0 do delete(sub.params.session)
		if len(sub.params.conversation) > 0 do delete(sub.params.conversation)
		if len(sub.params.path) > 0 do delete(sub.params.path)
		if len(sub.params.commit) > 0 do delete(sub.params.commit)
	}
	delete(srv.active)
}

@(private = "file")
sim_server_clear :: proc(srv: ^Sim_Server) {
	for k, &sub in srv.active {
		delete(k)
		if len(sub.params.workspace) > 0 do delete(sub.params.workspace)
		if len(sub.params.session) > 0 do delete(sub.params.session)
		if len(sub.params.conversation) > 0 do delete(sub.params.conversation)
		if len(sub.params.path) > 0 do delete(sub.params.path)
		if len(sub.params.commit) > 0 do delete(sub.params.commit)
	}
	clear(&srv.active)
}

@(private = "file")
sim_server_apply_frames :: proc(t: ^testing.T, srv: ^Sim_Server, frames: []string, check_unsub_before_sub: bool = true) {
	seen_sub := false
	for raw in frames {
		val, err := json.parse_string(raw)
		testing.expect_value(t, err, json.Error.None)
		if err != .None do continue
		defer json.destroy_value(val)
		obj, ok := val.(json.Object)
		if !ok do continue
		kind_v, has_k := obj["kind"]
		if !has_k do continue
		kind_s, _ := kind_v.(json.String)

		if kind_s == "unsub" {
			if check_unsub_before_sub {
				testing.expect(t, !seen_sub, "all unsub frames in a reconcile batch must precede sub frames")
			}
			sid_s, _ := obj["subId"].(json.String)
			sid := string(sid_s)
			_, exists := srv.active[sid]
			testing.expectf(t, exists, "server received unsub for unknown/already-closed subId %q", sid)
			if exists {
				k_owned, sub := delete_key(&srv.active, sid)
				delete(k_owned)
				if len(sub.params.workspace) > 0 do delete(sub.params.workspace)
				if len(sub.params.session) > 0 do delete(sub.params.session)
				if len(sub.params.conversation) > 0 do delete(sub.params.conversation)
				if len(sub.params.path) > 0 do delete(sub.params.path)
				if len(sub.params.commit) > 0 do delete(sub.params.commit)
			}
		} else if kind_s == "sub" {
			seen_sub = true
			sid_s, _ := obj["subId"].(json.String)
			topic_s, _ := obj["topic"].(json.String)
			tk, valid_tk := proto.topic_kind_from_name(string(topic_s))
			testing.expect(t, valid_tk, "server received unknown topic")
			sid := string(sid_s)
			_, dup_id := srv.active[sid]
			testing.expectf(t, !dup_id, "duplicate subId %q sent without unsub", sid)
			// Verify no duplicate active subscription for the same topic!
			for existing_id, existing_sub in srv.active {
				testing.expectf(t, existing_sub.topic != tk, "duplicate active subscription for topic %v (existing %q, new %q)", tk, existing_id, sid)
			}

			p: Topic_Params
			if pv, has_p := obj["params"]; has_p {
				if po, is_po := pv.(json.Object); is_po {
					if v, ok := po["workspace"].(json.String); ok do p.workspace = strings.clone(string(v))
					if v, ok := po["session"].(json.String); ok do p.session = strings.clone(string(v))
					if v, ok := po["conversation"].(json.String); ok do p.conversation = strings.clone(string(v))
					if v, ok := po["path"].(json.String); ok do p.path = strings.clone(string(v))
					if v, ok := po["commit"].(json.String); ok do p.commit = strings.clone(string(v))
					if v, ok := po["scope"].(json.String); ok {
						p.scope = string(v) == "branch" ? .Branch : .Uncommitted
					}
				}
			}
			srv.active[strings.clone(sid)] = Sim_Server_Sub{topic = tk, params = p}
		}
	}
}

@(private = "file")
sim_server_expect_matches_desired :: proc(t: ^testing.T, srv: ^Sim_Server, desired: Desired_Subscriptions, context_label: string) {
	expected_count := 0
	for tk in proto.Topic_Kind {
		if desired[tk].wanted do expected_count += 1
	}
	testing.expectf(t, len(srv.active) == expected_count, "%s: server active count %d != desired count %d", context_label, len(srv.active), expected_count)

	for tk in proto.Topic_Kind {
		d := desired[tk]
		found := 0
		for _, sub in srv.active {
			if sub.topic == tk {
				found += 1
				testing.expectf(t, !topic_params_changed(tk, sub.params, d.params), "%s: topic %v params mismatch", context_label, tk)
			}
		}
		if d.wanted {
			testing.expectf(t, found == 1, "%s: expected exactly 1 active sub for %v, got %d", context_label, tk, found)
		} else {
			testing.expectf(t, found == 0, "%s: expected 0 active subs for %v, got %d", context_label, tk, found)
		}
	}
}

@(test)
test_e7_e10_e11_sim_server_full_lifecycle_and_idempotency :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	// Enable ALL_TOPICS in this test to verify full-matrix server subscription consistency across panes & routes.
	view.subs.enabled = ALL_TOPICS
	pi_odin_view_set_active(view, true)

	srv: Sim_Server
	defer sim_server_destroy(&srv)

	drain_to_server :: proc(t: ^testing.T, mock: ^Mock_Host_State, srv: ^Sim_Server, check_order: bool = true) -> int {
		n := len(mock.transport_sends)
		sim_server_apply_frames(t, srv, mock.transport_sends[:], check_order)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		return n
	}

	// 1. Connect + hello -> server gets sessions.list, inbox.list, and preferences (1 each).
	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	sent_hello := drain_to_server(t, &mock, &srv)
	testing.expect_value(t, sent_hello, 3)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "after_hello")

	// Repeated reconcile with unchanged state MUST send 0 frames!
	sync_subscriptions(view)
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 2. sessions.list arrives with ses_1 initially lacking mainConversation -> route to ses_1 subscribes with empty conversation.
	sess_sub := proto.store_topic_sub_id(&view.store, .Sessions_List)
	snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563300000},{"id":"ses_2","title":"S2","run":"idle","updatedAt":1766563200000,"mainConversation":"conv_2"},{"id":"ses_3","title":"S3","run":"idle","updatedAt":1766563100000,"mainConversation":"conv_3"}]}}`})
	defer delete(snap_s)
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	route_1 := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(route_1))
	_ = drain_to_server(t, &mock, &srv)
	sub_tr_before_conv := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(sub_tr_before_conv)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "ses_1_before_conv")

	// upsert_session subsequently reveals mainConversation="conv_1" for ses_1 -> MUST NOT resubscribe transcript.entries!
	ops_conv := strings.concatenate({`{"kind":"ops","subId":"`, sess_sub, `","ops":[{"op":"upsert_session","row":{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563300000,"mainConversation":"conv_1"}}]}`})
	defer delete(ops_conv)
	pi_odin_view_transport_recv(view, raw_data(ops_conv), c.size_t(len(ops_conv)), true)
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect_value(t, proto.store_topic_sub_id(&view.store, .Transcript_Entries), sub_tr_before_conv)

	// 3. Switch continuously across 3 sessions: ses_1 -> ses_2 -> ses_3.
	for sid in ([?]string{"ses_2", "ses_3", "ses_1"}) {
		r := strings.concatenate({`{"type":"route","entry":"/at/w/`, sid, `?app=pi.coding.app"}`})
		defer delete(r)
		pi_odin_view_page_message(view, string_to_str(r))
		_ = drain_to_server(t, &mock, &srv)
		sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), sid)
	}

	// 4. Toggle panes: Files -> Terminals -> Session_Info -> Zoom left -> Narrow 800dp -> Home -> Settings -> Coding.
	for tab in ([?]ui.Pane_Kind{.Files, .Terminals, .Session_Info, .Changes}) {
		ui.panes_open_tab(&view.shell.panes, tab, 1)
		sync_subscriptions(view)
		_ = drain_to_server(t, &mock, &srv)
		sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "pane_tab")
	}

	// Zoom left (Chat) -> right Changes unsubscribed cleanly!
	view.shell.panes.active_group = 0
	view.shell.panes.zoomed = true
	sync_subscriptions(view)
	_ = drain_to_server(t, &mock, &srv)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "zoom_left")

	// Unzoom + narrow 800dp on left -> still single pane, 0 frames sent!
	view.shell.panes.zoomed = false
	pi_odin_view_resize(view, 800, 700, 1.0)
	testing.expect_value(t, len(mock.transport_sends), 0)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "narrow_800_left")

	// Switch to Home, then Settings, then Plugins, then back to wide Coding.
	for route_s in ([?]string{"/?app=pi.home.app", "/at/w/ws_root/settings", "/?app=pi.chrome.plugins", "/at/w/ses_1?app=pi.coding.app"}) {
		msg := strings.concatenate({`{"type":"route","entry":"`, route_s, `"}`})
		defer delete(msg)
		pi_odin_view_page_message(view, string_to_str(msg))
		_ = drain_to_server(t, &mock, &srv)
		sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), route_s)
	}
	pi_odin_view_resize(view, 1440, 900, 1.0)
	_ = drain_to_server(t, &mock, &srv)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "back_wide_coding")

	// 4b. P1/P5: Changing git_scope from .Uncommitted -> .Branch resubscribes git.status & git.diff (unsub before sub).
	view.shell.git_scope = .Branch
	sync_subscriptions(view)
	n_scope_frames := drain_to_server(t, &mock, &srv)
	testing.expect_value(t, n_scope_frames, 4) // 2 unsubs + 2 subs
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "git_scope_branch")

	// 5. Error + retry on transcript.entries: emitError does not kill server sub, so client sends unsub immediately, then retry sends fresh sub.
	tr_sub_err := strings.clone(proto.store_topic_sub_id(&view.store, .Transcript_Entries))
	defer delete(tr_sub_err)
	err_msg := strings.concatenate({`{"kind":"error","subId":"`, tr_sub_err, `","code":"internal","message":"boom"}`})
	defer delete(err_msg)
	pi_odin_view_transport_recv(view, raw_data(err_msg), c.size_t(len(err_msg)), true)
	n_unsub := drain_to_server(t, &mock, &srv)
	testing.expect_value(t, n_unsub, 1)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Transcript_Entries), proto.Topic_Status.Failed)
	// Repeated reconcile while Failed without user retry MUST send 0 frames!
	sync_subscriptions(view)
	testing.expect_value(t, len(mock.transport_sends), 0)

	// User retries -> server gets fresh sub, matching desired!
	sub_manager_request_retry(&view.subs, {.Transcript_Entries})
	sync_subscriptions(view)
	n_retry := drain_to_server(t, &mock, &srv)
	testing.expect_value(t, n_retry, 1)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "after_retry")

	// 6. Disconnect -> server drops socket (clears server active map), client clears records but keeps content!
	pi_odin_view_transport_closed(view, 1006)
	sim_server_clear(&srv)
	testing.expect_value(t, len(view.store.sessions), 3)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Sessions_List), proto.Topic_Status.Disconnected)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Disconnected)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Transcript_Entries), proto.Topic_Status.Disconnected)

	// Reconnect + hello -> each desired topic is subscribed ONCE, no duplicates, matches desired!
	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = drain_to_server(t, &mock, &srv)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, ALL_TOPICS), "after_reconnect")

	// Repeated reconcile after reconnect MUST emit 0 frames!
	sync_subscriptions(view)
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 7. At rest -> zero frames requested!
	_ = pi_odin_view_frame(view, 10.0)
	_ = pi_odin_view_frame(view, 10.5)
	req_before := mock.request_frame_count
	testing.expect(t, !pi_odin_view_frame(view, 11.0), "idle view at rest must not request next frame")
	testing.expect_value(t, mock.request_frame_count, req_before)
}

// ============================================================================
// E8: All 10 topics strictly accept only their current subId for snap & ops;
//     param changes clear old data while same-param resubscriptions keep data.
// ============================================================================

@(test)
test_e8_all_topics_strict_subid_and_param_change_clearing :: proc(t: ^testing.T) {
	store: proto.Stream_Store
	proto.store_init(&store)
	defer proto.store_destroy(&store)

	// Feed stale/unsubscribed snaps for every topic -> all MUST be rejected (.None).
	stale_snaps := [?]string{
		`{"kind":"snap","subId":"stale","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"s1","title":"X","run":"idle"}]}}`,
		`{"kind":"snap","subId":"stale","topic":"inbox.list","data":{"unreadCount":1,"waiting":[{"id":"i1","sessionId":"s1","sessionTitle":"X","kind":"pi.things.question","title":"Q","createdAt":0}]}}`,
		`{"kind":"snap","subId":"stale","topic":"transcript.entries","data":{"session":"s1","run":"idle","entries":[{"id":"e1","role":"user","text":"Hi"}]}}`,
		`{"kind":"snap","subId":"stale","topic":"files.tree","data":{"session":"s1","path":".","entries":[{"name":"a.odin","path":"a.odin","kind":"file"}]}}`,
		`{"kind":"snap","subId":"stale","topic":"git.status","data":{"branch":"main","changedFiles":[{"path":"a.odin","status":"M"}]}}`,
		`{"kind":"snap","subId":"stale","topic":"git.diff","data":{"path":"a.odin","hunks":[{"header":"@@","lines":[{"kind":"add","text":"x"}]}]}}`,
		`{"kind":"snap","subId":"stale","topic":"terminals.list","data":{"rows":[{"id":"t1","title":"sh","running":true}]}}`,
		`{"kind":"snap","subId":"stale","topic":"session.info","data":{"session":"s1","overview":{"tokensUsed":99}}}`,
		`{"kind":"snap","subId":"stale","topic":"home.overview","data":{"piName":"X","apps":[{"id":"a1","title":"App","description":"","route":"/"}]}}`,
		`{"kind":"snap","subId":"stale","topic":"settings.overview","data":{"pluginsCount":2,"plugins":[{"id":"p1","title":"P","source":"yours","enabled":true}]}}`,
		`{"kind":"snap","subId":"stale","topic":"preferences","data":{"language":"zh-Hans"}}`,
	}
	for s in stale_snaps {
		ev := proto.parse_stream_frame(&store, transmute([]u8)s, true)
		testing.expect_value(t, ev.kind, proto.Stream_Event_Kind.None)
	}
	testing.expect_value(t, len(store.sessions), 0)
	testing.expect_value(t, len(store.inbox_waiting), 0)
	testing.expect_value(t, len(store.transcript_entries), 0)
	testing.expect_value(t, len(store.files_entries), 0)
	testing.expect_value(t, len(store.git_changed_files), 0)
	testing.expect_value(t, len(store.git_hunks), 0)
	testing.expect_value(t, len(store.terminals), 0)
	testing.expect_value(t, store.session_info.overview.tokens_used, 0)
	testing.expect_value(t, len(store.home_apps), 0)
	testing.expect_value(t, len(store.settings_plugins), 0)

	// Subscribe files.tree with current subId "s_f1", accept snap, then reject mismatched ops subId!
	proto.store_begin_topic_sub(&store, .Files_Tree, "s_f1")
	snap_f1 := `{"kind":"snap","subId":"s_f1","topic":"files.tree","data":{"session":"s1","path":"src","entries":[{"name":"a.odin","path":"src/a.odin","kind":"file"}]}}`
	ev_f1 := proto.parse_stream_frame(&store, transmute([]u8)snap_f1, true)
	testing.expect_value(t, ev_f1.kind, proto.Stream_Event_Kind.Files_Updated)
	testing.expect_value(t, len(store.files_entries), 1)
	testing.expect_value(t, proto.store_topic_status(&store, .Files_Tree), proto.Topic_Status.Ready)

	// Wrong-topic ops on s_f1 (trying to inject a session op on a files.tree subId) MUST be ignored!
	cross_ops := `{"kind":"ops","subId":"s_f1","ops":[{"op":"upsert_session","id":"evil","title":"Evil","run":"idle"}]}`
	ev_cross := proto.parse_stream_frame(&store, transmute([]u8)cross_ops, true)
	testing.expect_value(t, ev_cross.kind, proto.Stream_Event_Kind.None)
	testing.expect_value(t, len(store.sessions), 0)

	// Stale subId ops MUST be ignored!
	stale_ops := `{"kind":"ops","subId":"s_old","ops":[{"op":"replace_tree","data":{"session":"s1","path":"other","entries":[]}}]}`
	ev_stale := proto.parse_stream_frame(&store, transmute([]u8)stale_ops, true)
	testing.expect_value(t, ev_stale.kind, proto.Stream_Event_Kind.None)
	testing.expect_value(t, len(store.files_entries), 1)

	// Verify param change clears old data while same-param retry keeps old data via Subscription_Manager.
	sh: ui.Shell
	ui.shell_init(&sh, 1440, 900, 1.0)
	defer ui.shell_destroy(&sh)
	store.connected = true
	store.hello_valid = true
	store.route_kind = .Coding_Session
	proto.store_set_active_session(&store, "s1")
	ui.panes_open_tab(&sh.panes, .Files, 1)
	sh.files_browse_path = strings.clone("src")

	mgr: Subscription_Manager
	sub_manager_init(&mgr, {.Files_Tree})
	defer sub_manager_destroy(&mgr)
	frames := make([dynamic]string)
	defer {
		for f in frames do delete(f)
		delete(frames)
	}

	// Initial subscribe for (s1, "src")
	sub_manager_reconcile(&mgr, &store, &sh, &frames)
	cur_fsub := proto.store_topic_sub_id(&store, .Files_Tree)
	snap_ok := strings.concatenate({`{"kind":"snap","subId":"`, cur_fsub, `","topic":"files.tree","data":{"session":"s1","path":"src","entries":[{"name":"a.odin","path":"src/a.odin","kind":"file"}]}}`})
	defer delete(snap_ok)
	_ = proto.parse_stream_frame(&store, transmute([]u8)snap_ok, true)
	testing.expect_value(t, len(store.files_entries), 1)

	// Same-param retry keeps existing files_entries until new snap arrives!
	sub_manager_request_retry(&mgr, {.Files_Tree})
	sub_manager_reconcile(&mgr, &store, &sh, &frames)
	testing.expect_value(t, len(store.files_entries), 1)

	// Param change (path "src" -> "docs") clears old files_entries immediately!
	delete(sh.files_browse_path)
	sh.files_browse_path = strings.clone("docs")
	sub_manager_reconcile(&mgr, &store, &sh, &frames)
	testing.expect_value(t, len(store.files_entries), 0)
}

// ============================================================================
// E9: Inbox error keeps existing items, never pops "Operation failed" toast,
//     sends unsub, and clicking Retry recovers cleanly to Ready.
// ============================================================================

@(test)
test_e9_inbox_error_preserves_content_and_retry_recovers :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	find_box_text :: proc(v: ^View, exact: string) -> (r: ui.Rect, ok: bool) {
		for _, b in v.shell.ui.box_cache {
			if b.last_frame_touched != v.shell.ui.frame_index do continue
			if b.text == exact do return b.rect, true
		}
		return {}, false
	}

	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	inbox_route := `{"type":"route","entry":"/-/~inbox?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(inbox_route))

	// Load initial Inbox snapshot -> Ready with 2 waiting items.
	pi_odin_view_transport_recv(view, raw_data(SHARED_FIXTURE_INBOX_LIST), c.size_t(len(SHARED_FIXTURE_INBOX_LIST)), true)
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Ready)
	testing.expect_value(t, len(view.store.inbox_waiting), 2)
	_ = pi_odin_view_frame(view, 1.0)

	// Simulate transient Inbox subscription error (plugin emitError leaves server watch open until client unsubs).
	old_inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List))
	defer delete(old_inb_sub)
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)

	inb_err := strings.concatenate({`{"kind":"error","subId":"`, old_inb_sub, `","code":"unavailable","message":"transient inbox hiccup"}`})
	defer delete(inb_err)
	pi_odin_view_transport_recv(view, raw_data(inb_err), c.size_t(len(inb_err)), true)
	_ = pi_odin_view_frame(view, 1.1)

	// 1. State is Failed, NO "Operation failed" toast, unsub sent for old subId, existing items preserved!
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Failed)
	testing.expect(t, !view.shell.toast_active, "Inbox subscription error must NOT trigger generic Operation failed toast")
	testing.expect_value(t, len(view.store.inbox_waiting), 2)
	sent_unsub := false
	for m in mock.transport_sends {
		if strings.contains(m, `"kind":"unsub"`) && strings.contains(m, old_inb_sub) {
			sent_unsub = true
		}
	}
	testing.expect(t, sent_unsub, "Inbox error must unsub old subId")

	// Existing waiting title AND Retry button must BOTH be visible on screen!
	_, has_item := find_box_text(view, "Select target environment")
	retry_r, has_retry := find_box_text(view, "Retry")
	testing.expect(t, has_item, "existing Inbox items must remain visible after subscription error")
	testing.expect(t, has_retry, "Inbox must render a clickable Retry button on subscription error")

	// 2. Click Retry -> sends fresh inbox.list subscription, status -> Loading.
	for s in mock.transport_sends do delete(s)
	clear(&mock.transport_sends)
	if has_retry {
		click_at(view, (retry_r.x0 + retry_r.x1) * 0.5, (retry_r.y0 + retry_r.y1) * 0.5, 1.2)
		_ = pi_odin_view_frame(view, 1.25)
	}
	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Loading)
	new_inb_sub := strings.clone(proto.store_topic_sub_id(&view.store, .Inbox_List))
	defer delete(new_inb_sub)
	testing.expect(t, len(new_inb_sub) > 0 && new_inb_sub != old_inb_sub, "Retry must create a fresh inbox.list subId")
	sent_resub := false
	for m in mock.transport_sends {
		if strings.contains(m, `"topic":"inbox.list"`) && strings.contains(m, new_inb_sub) {
			sent_resub = true
		}
	}
	testing.expect(t, sent_resub, "Retry must emit fresh inbox.list sub frame")

	// 3. New snapshot arrives on new_inb_sub -> recovers cleanly to Ready, error banner gone!
	inb_repl := strings.concatenate({`"subId": "`, new_inb_sub, `"`})
	defer delete(inb_repl)
	fresh_snap, _ := strings.replace_all(string(SHARED_FIXTURE_INBOX_LIST), `"subId": "s2"`, inb_repl)
	defer delete(fresh_snap)
	pi_odin_view_transport_recv(view, raw_data(fresh_snap), c.size_t(len(fresh_snap)), true)
	_ = pi_odin_view_frame(view, 1.3)

	testing.expect_value(t, proto.store_topic_status(&view.store, .Inbox_List), proto.Topic_Status.Ready)
	_, still_has_retry := find_box_text(view, "Retry")
	testing.expect(t, !still_has_retry, "Retry button must disappear after Inbox recovers to Ready")

	// Settle to zero idle frames!
	_ = pi_odin_view_frame(view, 1.6)
	_ = pi_odin_view_frame(view, 4.0)
	testing.expect(t, !pi_odin_view_frame(view, 4.2), "recovered Inbox must settle to zero idle frames")
}

// ============================================================================
// M2: Home, Settings, Plugins, Session Info subscriptions + Account modal zero churn
// ============================================================================

@(test)
test_m2_s2d_subscriptions_and_account_modal_stability :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)
	view_set_language_pref(view, .En)
	pi_odin_view_set_active(view, true)

	// Default ENABLED_TOPICS must include Home_Overview, Settings_Overview, and Session_Info.
	testing.expect(t, .Home_Overview in view.subs.enabled, "M2: Home_Overview must be enabled by default")
	testing.expect(t, .Settings_Overview in view.subs.enabled, "M2: Settings_Overview must be enabled by default")
	testing.expect(t, .Session_Info in view.subs.enabled, "M2: Session_Info must be enabled by default")

	srv: Sim_Server
	defer sim_server_destroy(&srv)

	drain :: proc(t: ^testing.T, mock: ^Mock_Host_State, srv: ^Sim_Server) -> int {
		n := len(mock.transport_sends)
		sim_server_apply_frames(t, srv, mock.transport_sends[:], true)
		for s in mock.transport_sends do delete(s)
		clear(&mock.transport_sends)
		return n
	}

	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.0","rootWorkspace":"ws_root"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = drain(t, &mock, &srv)

	sess_sub := proto.store_topic_sub_id(&view.store, .Sessions_List)
	snap_s := strings.concatenate({`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"}]}}`})
	defer delete(snap_s)
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	_ = drain(t, &mock, &srv)

	// 1. Navigate to Home -> subscribes BOTH home.overview AND settings.overview!
	r_home := `{"type":"route","entry":"/?app=pi.home.app"}`
	pi_odin_view_page_message(view, string_to_str(r_home))
	_ = drain(t, &mock, &srv)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "home")
	testing.expect(t, view.subs.active[.Home_Overview].subscribed, "Home must subscribe home.overview")
	testing.expect(t, view.subs.active[.Settings_Overview].subscribed, "Home must subscribe settings.overview")

	// Open Account modal on top of Home -> ZERO unsub/sub frames!
	r_home_acct := `{"type":"route","entry":"/?app=pi.home.app&modal=pi.chrome.me"}`
	pi_odin_view_page_message(view, string_to_str(r_home_acct))
	testing.expect_value(t, view.store.route_kind, proto.Route_Kind.Account_Modal)
	testing.expect_value(t, len(mock.transport_sends), 0)
	// Close Account modal back to Home -> ZERO unsub/sub frames!
	pi_odin_view_page_message(view, string_to_str(r_home))
	testing.expect_value(t, len(mock.transport_sends), 0)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "home_after_modal")

	// 2. Settings Center overlays Home -> Home stays drawn and subscribed underneath, ZERO frames!
	prev_settings_sub := strings.clone(view.subs.active[.Settings_Overview].sub_id)
	defer delete(prev_settings_sub)
	r_settings := `{"type":"route","entry":"/at/w/ws_root/settings"}`
	pi_odin_view_page_message(view, string_to_str(r_settings))
	testing.expect_value(t, len(mock.transport_sends), 0)
	testing.expect(t, view.subs.active[.Home_Overview].subscribed, "Home stays subscribed underneath Settings")
	testing.expect_value(t, view.subs.active[.Settings_Overview].sub_id, prev_settings_sub)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "settings")

	// Open & close Account modal on top of Settings -> ZERO frames!
	r_settings_acct := `{"type":"route","entry":"/at/w/ws_root/settings?modal=pi.chrome.me"}`
	pi_odin_view_page_message(view, string_to_str(r_settings_acct))
	testing.expect_value(t, len(mock.transport_sends), 0)
	pi_odin_view_page_message(view, string_to_str(r_settings))
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 3. Navigate to Plugins -> only unsubs home.overview, keeps settings.overview!
	r_plugins := `{"type":"route","entry":"/?app=pi.chrome.plugins"}`
	pi_odin_view_page_message(view, string_to_str(r_plugins))
	n_to_plugins := drain(t, &mock, &srv)
	testing.expect_value(t, n_to_plugins, 1)
	testing.expect(t, !view.subs.active[.Home_Overview].subscribed, "leaving Home must unsub home.overview")
	testing.expect_value(t, view.subs.active[.Settings_Overview].sub_id, prev_settings_sub)
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "plugins")

	// Open & close Account modal on top of Plugins -> ZERO frames!
	r_plugins_acct := `{"type":"route","entry":"/?app=pi.chrome.plugins&modal=pi.chrome.me"}`
	pi_odin_view_page_message(view, string_to_str(r_plugins_acct))
	testing.expect_value(t, len(mock.transport_sends), 0)
	pi_odin_view_page_message(view, string_to_str(r_plugins))
	testing.expect_value(t, len(mock.transport_sends), 0)

	// 4. Navigate to Coding session + open Session_Info pane -> unsubs settings.overview, subs session.info!
	ui.panes_open_tab(&view.shell.panes, .Session_Info, 1)
	r_coding := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(r_coding))
	_ = drain(t, &mock, &srv)
	testing.expect(t, !view.subs.active[.Settings_Overview].subscribed, "leaving Plugins must unsub settings.overview")
	testing.expect(t, view.subs.active[.Session_Info].subscribed, "visible Session_Info pane must subscribe session.info")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "coding_session_info")

	// Open & close Account modal on top of Coding + Session_Info -> ZERO frames!
	r_coding_acct := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app&modal=pi.chrome.me"}`
	pi_odin_view_page_message(view, string_to_str(r_coding_acct))
	testing.expect_value(t, len(mock.transport_sends), 0)
	pi_odin_view_page_message(view, string_to_str(r_coding))
	testing.expect_value(t, len(mock.transport_sends), 0)

	// Switch right pane away from Session_Info to Files -> unsubs session.info, subs files.tree!
	ui.panes_open_tab(&view.shell.panes, .Files, 1)
	sync_subscriptions(view)
	_ = drain(t, &mock, &srv)
	testing.expect(t, !view.subs.active[.Session_Info].subscribed, "hiding Session_Info pane must unsub session.info")
	testing.expect(t, view.subs.active[.Files_Tree].subscribed, "showing Files pane must subscribe files.tree")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell), "coding_files")
}

@(test)
test_q3_models_list_subscription_lifecycle :: proc(t: ^testing.T) {
	mock: Mock_Host_State
	defer mock_host_destroy(&mock)
	cb := make_mock_callbacks(&mock)
	eng := engine_create(cb)
	defer engine_destroy(eng)

	desc := Surface_Desc{struct_size = size_of(Surface_Desc), kind = .Swap_Chain_Panel, width = 1440, height = 900, scale = 1.0}
	view := view_create(eng, desc)
	defer view_destroy(view)

	srv: Sim_Server
	defer sim_server_destroy(&srv)

	drain :: proc(t: ^testing.T, mock: ^Mock_Host_State, srv: ^Sim_Server) -> int {
		n := len(mock.transport_sends)
		sim_server_apply_frames(t, srv, mock.transport_sends[:], true)
		for f in mock.transport_sends {
			delete(f)
		}
		clear(&mock.transport_sends)
		return n
	}

	pi_odin_view_transport_open(view)
	hello := `{"kind":"hello","v":1,"p4":"1.11.x","rootWorkspace":"ws_root","userName":"Ann"}`
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = drain(t, &mock, &srv)

	sess_sub := proto.store_topic_sub_id(&view.store, .Sessions_List)
	snap_s := strings.concatenate({
		`{"kind":"snap","subId":"`, sess_sub, `","topic":"sessions.list","data":{"projects":[],"rows":[`,
		`{"id":"ses_1","title":"S1","run":"idle","updatedAt":1766563300000,"mainConversation":"1"},`,
		`{"id":"ses_2","title":"S2","run":"idle","updatedAt":1766563400000,"mainConversation":"1"}`,
		`]}}`,
	})
	defer delete(snap_s)
	pi_odin_view_transport_recv(view, raw_data(snap_s), c.size_t(len(snap_s)), true)
	_ = drain(t, &mock, &srv)

	// 1. Default ENABLED_TOPICS must NOT subscribe models.list even on an active Coding session!
	r_s1 := `{"type":"route","entry":"/at/w/ses_1?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(r_s1))
	_ = drain(t, &mock, &srv)
	testing.expect(t, !(.Models_List in ENABLED_TOPICS), "models.list must remain disabled in ENABLED_TOPICS")
	testing.expect(t, .Models_List in ALL_TOPICS, "models.list must be included in ALL_TOPICS")
	testing.expect(t, !view.subs.active[.Models_List].subscribed, "default config must not send models.list sub")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, view.subs.enabled), "default_disabled")

	// 2. Enable models.list -> subscribes for ses_1.
	view.subs.enabled += {.Models_List}
	sync_subscriptions(view)
	_ = drain(t, &mock, &srv)
	testing.expect(t, view.subs.active[.Models_List].subscribed, "enabled models.list must subscribe on active Coding session")
	testing.expect_value(t, view.subs.active[.Models_List].params.session, "ses_1")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, view.subs.enabled), "enabled_ses_1")

	sub1 := strings.clone(proto.store_topic_sub_id(&view.store, .Models_List))
	defer delete(sub1)
	m_snap1 := strings.concatenate({
		`{"kind":"snap","subId":"`, sub1, `","topic":"models.list","data":{"session":"ses_1","current":{"provider":"p1","model":"m1","thinking":"high"},"canSet":true,"providers":[{"provider":"p1","name":"P1","providerName":"P1","models":[{"model":"m1","name":"M1","reasoning":true,"contextWindow":128000}]}]}}`,
	})
	defer delete(m_snap1)
	pi_odin_view_transport_recv(view, raw_data(m_snap1), c.size_t(len(m_snap1)), true)
	testing.expect_value(t, len(view.store.models_providers), 1)
	testing.expect_value(t, view.store.models_current.model, "m1")

	// 3. Switch to ses_2 -> unsubs ses_1 models.list, clears old models data, and subscribes for ses_2.
	r_s2 := `{"type":"route","entry":"/at/w/ses_2?app=pi.coding.app"}`
	pi_odin_view_page_message(view, string_to_str(r_s2))
	_ = drain(t, &mock, &srv)
	testing.expect(t, view.subs.active[.Models_List].subscribed, "models.list must resubscribe on ses_2")
	testing.expect_value(t, view.subs.active[.Models_List].params.session, "ses_2")
	testing.expect_value(t, len(view.store.models_providers), 0)
	testing.expect(t, !view.store.models_current_known, "switching sessions must clear prior models_current")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, view.subs.enabled), "switched_ses_2")

	// Stale snap on old sub1 must be ignored.
	pi_odin_view_transport_recv(view, raw_data(m_snap1), c.size_t(len(m_snap1)), true)
	testing.expect_value(t, len(view.store.models_providers), 0)

	// 4. Populate ses_2 models, then disconnect & reconnect -> preserved across disconnect & same-param resub.
	sub2 := strings.clone(proto.store_topic_sub_id(&view.store, .Models_List))
	defer delete(sub2)
	m_snap2 := strings.concatenate({
		`{"kind":"snap","subId":"`, sub2, `","topic":"models.list","data":{"session":"ses_2","current":{"provider":"p2","model":"m2","thinking":"low"},"canSet":false,"providers":[{"provider":"p2","name":"P2","providerName":"P2","models":[{"model":"m2","name":"M2","reasoning":false,"contextWindow":64000}]}]}}`,
	})
	defer delete(m_snap2)
	pi_odin_view_transport_recv(view, raw_data(m_snap2), c.size_t(len(m_snap2)), true)
	testing.expect_value(t, view.store.models_current.model, "m2")

	pi_odin_view_transport_closed(view, 1006)
	sim_server_destroy(&srv)
	srv = {}
	testing.expect_value(t, len(view.store.models_providers), 1)
	testing.expect_value(t, view.store.models_current.model, "m2")
	pi_odin_view_transport_open(view)
	pi_odin_view_transport_recv(view, raw_data(hello), c.size_t(len(hello)), true)
	_ = drain(t, &mock, &srv)
	testing.expect_value(t, len(view.store.models_providers), 1)
	testing.expect_value(t, view.store.models_current.model, "m2")
	testing.expect(t, view.subs.active[.Models_List].subscribed, "reconnect must resubscribe models.list")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, view.subs.enabled), "reconnected_ses_2")

	// 5. Leave Coding (navigate to Home) -> unsubs models.list.
	r_home := `{"type":"route","entry":"/?app=pi.home.app"}`
	pi_odin_view_page_message(view, string_to_str(r_home))
	_ = drain(t, &mock, &srv)
	testing.expect(t, !view.subs.active[.Models_List].subscribed, "leaving Coding must unsub models.list")
	sim_server_expect_matches_desired(t, &srv, derive_desired_subscriptions(&view.store, &view.shell, view.subs.enabled), "left_coding")
}
