package pi_odin

import "core:strings"
import proto "proto"
import ui "ui"

// Unified declarative subscription manager (S2-A E7–E10).
// - `derive_desired_subscriptions` is a pure function from `(store, shell)` to desired topics & params.
// - `sub_manager_reconcile` diffs desired vs active subscriptions, emitting all `unsub` frames before `sub`.
// - Only `ENABLED_TOPICS` are sent in S2-A; remaining topics are derived and tested, gated until S2-C / S2-D.

ENABLED_TOPICS :: proto.Topic_Set{
	.Sessions_List,
	.Inbox_List,
	.Transcript_Entries,
	.Files_Tree,
	.Git_Status,
	.Terminals_List,
	.Session_Info,
	.Home_Overview,
	.Settings_Overview,
	.Preferences,
	.Models_List,
	.Session_Dock,
}

ALL_TOPICS :: proto.Topic_Set{
	.Sessions_List,
	.Inbox_List,
	.Transcript_Entries,
	.Files_Tree,
	.Git_Status,
	.Terminals_List,
	.Session_Info,
	.Home_Overview,
	.Settings_Overview,
	.Preferences,
	.Models_List,
	.Session_Dock,
}

Topic_Params :: struct {
	workspace:    string,          // sessions.list
	session:      string,          // transcript.entries, files.tree, git.status, terminals.list, session.info
	conversation: string,          // transcript.entries (optional; newly learned main_conversation does not resubscribe)
	path:         string,          // files.tree
	commit:       string,          // git.status (S7-B §2.8)
	scope:        proto.Git_Scope, // git.status (defaults to .Auto)
	hidden:       bool,            // files.tree (S7-A)
}

Desired_Topic :: struct {
	wanted: bool,
	params: Topic_Params,
}

Desired_Subscriptions :: [proto.Topic_Kind]Desired_Topic

Active_Sub :: struct {
	subscribed: bool,
	sub_id:     string,
	params:     Topic_Params,
}

Subscription_Manager :: struct {
	enabled:      proto.Topic_Set,
	active:       [proto.Topic_Kind]Active_Sub,
	last_params:  [proto.Topic_Kind]Topic_Params,
	has_last:     [proto.Topic_Kind]bool,
	retry_needed: proto.Topic_Set,
}

sub_manager_init :: proc(m: ^Subscription_Manager, enabled: proto.Topic_Set = ENABLED_TOPICS) {
	m.enabled = enabled
}

sub_manager_destroy :: proc(m: ^Subscription_Manager) {
	for tk in proto.Topic_Kind {
		clear_active_sub(&m.active[tk])
		free_topic_params(&m.last_params[tk])
		m.has_last[tk] = false
	}
	m.retry_needed = {}
}

// Clears active server subscription records on disconnect without erasing `last_params` or store content.
sub_manager_on_disconnect :: proc(m: ^Subscription_Manager) {
	for tk in proto.Topic_Kind {
		clear_active_sub(&m.active[tk])
	}
	m.retry_needed = {}
}

sub_manager_has_active :: proc(m: ^Subscription_Manager) -> bool {
	for tk in proto.Topic_Kind {
		if m.active[tk].subscribed do return true
	}
	return false
}

// Immediately emits `unsub` for an errored subscription because `plugin/stream.ts`'s `emitError`
// does not tear down the upstream watch by itself.
sub_manager_on_sub_error :: proc(
	m: ^Subscription_Manager,
	tk: proto.Topic_Kind,
	sub_id: string,
	out_frames: ^[dynamic]string,
) {
	a := &m.active[tk]
	if a.subscribed && len(a.sub_id) > 0 && (len(sub_id) == 0 || a.sub_id == sub_id) {
		append(out_frames, proto.build_unsub(a.sub_id))
		clear_active_sub(a)
	}
	m.retry_needed -= {tk}
}

sub_manager_request_retry :: proc(m: ^Subscription_Manager, topics: proto.Topic_Set) {
	m.retry_needed += topics
}

// Pure derivation from `(store, shell)` with zero side effects and zero heap allocations.
derive_desired_subscriptions :: proc(
	store: ^proto.Stream_Store,
	sh: ^ui.Shell,
	enabled: proto.Topic_Set = ENABLED_TOPICS,
) -> Desired_Subscriptions {
	desired: Desired_Subscriptions
	if store == nil || sh == nil || !store.connected || !store.hello_valid {
		return desired
	}

	if .Sessions_List in enabled {
		ws := len(store.root_workspace) > 0 ? store.root_workspace : "root"
		desired[.Sessions_List] = Desired_Topic{
			wanted = true,
			params = Topic_Params{workspace = ws},
		}
	}

	if .Inbox_List in enabled {
		desired[.Inbox_List] = Desired_Topic{
			wanted = true,
		}
	}

	if .Preferences in enabled {
		desired[.Preferences] = Desired_Topic{
			wanted = true,
		}
	}

	// M2/N2: Settings and Account overlay the page they were opened from; derive subscriptions from that page
	// so opening or closing either never triggers unsub/resub churn.
	base_route, base_kind := proto.overlay_page_route(store, context.temp_allocator)
	_, overlay_kind := proto.effective_base_route(store, context.temp_allocator)

	active_session := store.active_session_id
	if base_kind == .Coding_Session {
		rt := proto.resolve_coding_route_target_for(store, base_route, base_kind)
		active_session = rt.kind == .Session ? rt.id : ""
	}
	has_session := len(active_session) > 0
	if has_session && (.Transcript_Entries in enabled) {
		conv := ""
		for row in store.sessions {
			if row.id == active_session {
				conv = row.main_conversation
				break
			}
		}
		desired[.Transcript_Entries] = Desired_Topic{
			wanted = true,
			params = Topic_Params{
				session      = active_session,
				conversation = conv,
			},
		}
	}

	if base_kind == .Coding_Session && has_session {
		vp := ui.panes_visible(&sh.panes, sh.win_w)
		if (.Files in vp.mask) && (.Files_Tree in enabled) {
			desired[.Files_Tree] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
					path    = sh.files_browse_path,
					hidden  = sh.files_show_hidden,
				},
			}
		}
		if (.Changes in vp.mask) && (.Git_Status in enabled) {
			desired[.Git_Status] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
					scope   = sh.git_scope,
					commit  = sh.git_commit,
				},
			}
		}
		if (.Terminals in vp.mask) && (.Terminals_List in enabled) {
			desired[.Terminals_List] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
				},
			}
		}
		if (.Session_Info in vp.mask) && (.Session_Info in enabled) {
			desired[.Session_Info] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
				},
			}
		}
		if .Models_List in enabled {
			desired[.Models_List] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
				},
			}
		}
		if .Session_Dock in enabled {
			desired[.Session_Dock] = Desired_Topic{
				wanted = true,
				params = Topic_Params{
					session = active_session,
				},
			}
		}
	}

	if base_kind == .Home_Launcher && (.Home_Overview in enabled) {
		desired[.Home_Overview] = Desired_Topic{
			wanted = true,
		}
	}

	if (base_kind == .Home_Launcher || base_kind == .Plugins_Page || overlay_kind == .Settings_Center) && (.Settings_Overview in enabled) {
		desired[.Settings_Overview] = Desired_Topic{
			wanted = true,
		}
	}

	return desired
}

topic_params_changed :: proc(tk: proto.Topic_Kind, prev, next: Topic_Params) -> bool {
	switch tk {
	case .Sessions_List:
		return prev.workspace != next.workspace
	case .Inbox_List, .Home_Overview, .Settings_Overview, .Preferences:
		return false
	case .Transcript_Entries:
		if prev.session != next.session do return true
		// Learning `main_conversation` after already subscribing with empty conversation does NOT resubscribe.
		if len(prev.conversation) > 0 && len(next.conversation) > 0 && prev.conversation != next.conversation {
			return true
		}
		return false
	case .Files_Tree:
		return prev.session != next.session || prev.path != next.path || prev.hidden != next.hidden
	case .Git_Status:
		return prev.session != next.session || prev.scope != next.scope || prev.commit != next.commit
	case .Terminals_List, .Session_Info, .Models_List, .Session_Dock:
		return prev.session != next.session
	}
	return false
}

// Reconciles active subscriptions against desired state, emitting all `unsub` frames strictly before `sub`.
// Idempotent: repeated calls with unchanged state emit zero frames.
sub_manager_reconcile :: proc(
	m: ^Subscription_Manager,
	store: ^proto.Stream_Store,
	sh: ^ui.Shell,
	out_frames: ^[dynamic]string,
) {
	if store == nil || sh == nil || !store.connected || !store.hello_valid {
		m.retry_needed = {}
		return
	}

	desired := derive_desired_subscriptions(store, sh, m.enabled)

	// Pass 1: emit all required `unsub` frames first.
	for tk in proto.Topic_Kind {
		a := &m.active[tk]
		d := desired[tk]
		st := proto.store_topic_status(store, tk)
		if !a.subscribed {
			if !d.wanted && st == .Failed {
				proto.store_clear_topic_sub(store, tk, .Disconnected)
			}
			continue
		}

		need_unsub := !d.wanted ||
			topic_params_changed(tk, a.params, d.params) ||
			st == .Failed ||
			(tk in m.retry_needed)
		if !need_unsub do continue

		if len(a.sub_id) > 0 {
			append(out_frames, proto.build_unsub(a.sub_id))
		}
		clear_active_sub(a)
		next_status: proto.Topic_Status = d.wanted ? (st == .Failed ? .Failed : .Loading) : .Disconnected
		proto.store_clear_topic_sub(store, tk, next_status)
	}

	// Pass 2: emit all required `sub` frames.
	for tk in proto.Topic_Kind {
		a := &m.active[tk]
		d := desired[tk]
		if !d.wanted {
			m.retry_needed -= {tk}
			continue
		}
		if a.subscribed {
			m.retry_needed -= {tk}
			continue
		}

		st := proto.store_topic_status(store, tk)
		params_changed_from_last := m.has_last[tk] && topic_params_changed(tk, m.last_params[tk], d.params)

		// Do not auto-retry a failed topic with identical params until the user requests retry or reconnects.
		if st == .Failed && !params_changed_from_last && !(tk in m.retry_needed) {
			continue
		}
		m.retry_needed -= {tk}

		// E8 + S7-A A5 + S7-B B8 + S7-C C9: clear stale topic data only when parameters actually changed.
		// - For `files.tree`, toggling `hidden` on the same `(session, path)` keeps old content on screen.
		// - For `git.status`, dropping a stale commit that the server already ignored, OR locking an
		//   already-displayed effective scope/commit (e.g. Auto -> Uncommitted), keeps data on screen.
		if params_changed_from_last {
			keep_files_on_hidden_toggle := tk == .Files_Tree &&
				m.last_params[tk].session == d.params.session &&
				m.last_params[tk].path == d.params.path
			keep_git_on_stale_commit_drop := tk == .Git_Status &&
				m.last_params[tk].session == d.params.session &&
				len(m.last_params[tk].commit) > 0 &&
				len(d.params.commit) == 0 &&
				len(store.git_actual_commit) == 0 &&
				store.git_actual_scope == .Branch
			keep_git_on_same_effective_scope := tk == .Git_Status &&
				m.last_params[tk].session == d.params.session &&
				store.git_status_state == .Normal &&
				store.git_has_actual_scope &&
				store.git_actual_scope == d.params.scope &&
				store.git_actual_commit == d.params.commit
			if !keep_files_on_hidden_toggle && !keep_git_on_stale_commit_drop && !keep_git_on_same_effective_scope {
				proto.store_clear_topic_data(store, tk)
			}
		}

		frame := build_sub_for_topic(store, tk, d.params)
		append(out_frames, frame)

		a.subscribed = true
		replace_owned_str(&a.sub_id, proto.store_topic_sub_id(store, tk))
		clone_topic_params(&a.params, d.params)

		m.has_last[tk] = true
		clone_topic_params(&m.last_params[tk], d.params)
	}
}

@(private = "file")
build_sub_for_topic :: proc(store: ^proto.Stream_Store, tk: proto.Topic_Kind, p: Topic_Params) -> string {
	switch tk {
	case .Sessions_List:
		return proto.build_sub_sessions(store)
	case .Inbox_List:
		return proto.build_sub_inbox(store)
	case .Transcript_Entries:
		return proto.build_sub_transcript(store, p.session, p.conversation)
	case .Files_Tree:
		return proto.build_sub_files_tree(store, p.session, p.path, p.hidden)
	case .Git_Status:
		return proto.build_sub_git_status(store, p.session, p.scope, p.commit)
	case .Terminals_List:
		return proto.build_sub_terminals_list(store, p.session)
	case .Session_Info:
		return proto.build_sub_session_info(store, p.session)
	case .Home_Overview:
		return proto.build_sub_home_overview(store)
	case .Settings_Overview:
		return proto.build_sub_settings_overview(store)
	case .Preferences:
		return proto.build_sub_preferences(store)
	case .Models_List:
		return proto.build_sub_models_list(store, p.session)
	case .Session_Dock:
		return proto.build_sub_session_dock(store, p.session)
	}
	return ""
}

@(private = "file")
replace_owned_str :: proc(dst: ^string, src: string) {
	if len(dst^) > 0 {
		delete(dst^)
		dst^ = ""
	}
	if len(src) > 0 {
		dst^ = strings.clone(src)
	}
}

@(private = "file")
free_topic_params :: proc(p: ^Topic_Params) {
	replace_owned_str(&p.workspace, "")
	replace_owned_str(&p.session, "")
	replace_owned_str(&p.conversation, "")
	replace_owned_str(&p.path, "")
	replace_owned_str(&p.commit, "")
	p.scope = .Auto
	p.hidden = false
}

@(private = "file")
clone_topic_params :: proc(dst: ^Topic_Params, src: Topic_Params) {
	replace_owned_str(&dst.workspace, src.workspace)
	replace_owned_str(&dst.session, src.session)
	replace_owned_str(&dst.conversation, src.conversation)
	replace_owned_str(&dst.path, src.path)
	replace_owned_str(&dst.commit, src.commit)
	dst.scope = src.scope
	dst.hidden = src.hidden
}

@(private = "file")
clear_active_sub :: proc(a: ^Active_Sub) {
	a.subscribed = false
	replace_owned_str(&a.sub_id, "")
	free_topic_params(&a.params)
}
