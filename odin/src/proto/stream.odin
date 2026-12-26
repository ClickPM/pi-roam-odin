package pi_odin_proto

import "core:encoding/json"
import "core:fmt"
import "core:strings"

// Stream Data Plane v1 (`/x/clickpm.odin/stream`) & In-Window Control Plane (`pi-odin`)
// Wire structures correspond 1:1 with `docs/protocol.md` (v1 + Phase 3 §2.4 backward-compatible extensions).

PROTOCOL_VERSION   :: 1
REQUIRED_P4_PREFIX :: "1.11."
COMPAT_P4_PREFIX   :: "1.10."

PI_ODIN_DEFAULT_PLATFORM :: #config(PI_ODIN_DEFAULT_PLATFORM, "")

Platform_Kind :: enum {
	Unknown,
	Windows,
	MacOS,
}

// Compile-time default platform used before a host sends its `host` context message.
// Override with `-define:PI_ODIN_DEFAULT_PLATFORM=windows` or `macos` to test cross-platform behavior locally.
default_platform :: proc() -> Platform_Kind {
	when PI_ODIN_DEFAULT_PLATFORM == "windows" {
		return .Windows
	} else when PI_ODIN_DEFAULT_PLATFORM == "macos" {
		return .MacOS
	} else when ODIN_OS == .Darwin {
		return .MacOS
	} else when ODIN_OS == .Windows {
		return .Windows
	} else {
		return .Unknown
	}
}

platform_is_macos :: #force_inline proc(platform: Platform_Kind) -> bool {
	return platform == .MacOS || (platform == .Unknown && default_platform() == .MacOS)
}

Backdrop_Kind :: enum {
	Mica,
	Acrylic,
	Vibrancy,
	None,
}

Run_State :: enum {
	Idle,
	Busy,
	Failed,
	Stopped,
}

Send_Mode :: enum u8 {
	Steer = 0,
	Follow_Up,
	Chat,
}

send_mode_to_protocol :: proc(mode: Send_Mode) -> string {
	switch mode {
	case .Steer:     return "steer"
	case .Follow_Up: return "follow-up"
	case .Chat:      return "chat"
	}
	return "steer"
}

Route_Kind :: enum {
	Coding_Session,
	Inbox,
	Start_Project,
	Home_Launcher,
	Settings_Center,
	Account_Modal,
	Plugins_Page,
	Fallback_Classic,
}

Topic_Kind :: enum u8 {
	Sessions_List = 0,
	Inbox_List,
	Transcript_Entries,
	Files_Tree,
	Git_Status,
	Terminals_List,
	Session_Info,
	Home_Overview,
	Settings_Overview,
	Preferences,
	Models_List,
	Session_Dock,
}

Topic_Set :: bit_set[Topic_Kind]

Topic_Status :: enum u8 {
	Disconnected = 0,
	Loading,
	Ready,
	Failed,
}

Topic_State :: struct {
	sub_id:        string,
	status:        Topic_Status,
	has_snap:      bool, // a delivered `snap` is still held (cleared with the topic's data)
	error_code:    string,
	error_message: string,
}

topic_name :: proc(tk: Topic_Kind) -> string {
	switch tk {
	case .Sessions_List:      return "sessions.list"
	case .Inbox_List:         return "inbox.list"
	case .Transcript_Entries: return "transcript.entries"
	case .Files_Tree:         return "files.tree"
	case .Git_Status:         return "git.status"
	case .Terminals_List:     return "terminals.list"
	case .Session_Info:       return "session.info"
	case .Home_Overview:      return "home.overview"
	case .Settings_Overview:  return "settings.overview"
	case .Preferences:        return "preferences"
	case .Models_List:        return "models.list"
	case .Session_Dock:       return "session.dock"
	}
	return ""
}

topic_kind_from_name :: proc(name: string) -> (tk: Topic_Kind, ok: bool) {
	switch name {
	case "sessions.list":      return .Sessions_List, true
	case "inbox.list":         return .Inbox_List, true
	case "transcript.entries": return .Transcript_Entries, true
	case "files.tree":         return .Files_Tree, true
	case "git.status":         return .Git_Status, true
	case "terminals.list":     return .Terminals_List, true
	case "session.info":       return .Session_Info, true
	case "home.overview":      return .Home_Overview, true
	case "settings.overview":  return .Settings_Overview, true
	case "preferences":        return .Preferences, true
	case "models.list":        return .Models_List, true
	case "session.dock":       return .Session_Dock, true
	}
	return .Sessions_List, false
}

Host_Context :: struct {
	platform: Platform_Kind,
	dark:     bool,
	backdrop: Backdrop_Kind,
	received: bool,
}

Safe_Areas :: struct {
	inset_top:    f32,
	inset_right:  f32,
	inset_bottom: f32,
	inset_left:   f32,
	titlebar_x:   f32,
	titlebar_y:   f32,
	titlebar_w:   f32,
	titlebar_h:   f32,
	dpr:          f32,
	received:     bool,
}

Project_Info :: struct {
	id:       string,
	name:     string,
	archived: bool,
}

Session_Row :: struct {
	id:                string,
	title:             string,
	project_id:        string,
	project_name:      string,
	pinned:            bool,
	archived:          bool,
	run:               Run_State,
	unread:            bool,
	updated_at_ms:     i64,
	main_conversation: string,
}

Transcript_Entry :: struct {
	id:               string,
	role:             string, // "user" | "assistant" | "tool" | "system"
	text:             string,
	thinking:         string,
	tool_name:        string,
	tool_status:      string,
	author:           string,
	unread_mentions:  [dynamic]string,
	created_at_ms:    i64,
	content_version:  u64, // Odin-only monotonic revision incremented on text change or replace
	thinking_version: u64, // Odin-only monotonic revision incremented on thinking change or replace
}

File_Search_Item :: struct {
	label:   string,
	machine: string,
	path:    string,
	is_dir:  bool, // kind == "directory"
}

Send_Mention :: struct {
	at:      int, // UTF-16 offset of '@' in sent text
	label:   string,
	machine: string,
	path:    string,
}

Queued_Input :: struct {
	item:   i64,
	mode:   string, // "steer" | "follow-up"
	text:   string,
	author: string,
	mine:   bool,
}

Run_Error :: struct {
	reason: string,
	detail: string,
}

Transcript_Usage :: struct {
	has_context_tokens: bool,
	context_tokens:     int,
	has_cache_hit_rate: bool,
	cache_hit_rate:     f64,
	cost_usd:           f64,
}

Session_Dock_Subagents :: struct {
	total:   int,
	running: int,
	failed:  int,
	name:    string,
}

Session_Dock_State :: struct {
	session:        string,
	has_subagents:  bool,
	subagents:      Session_Dock_Subagents,
	has_elevations: bool,
	elevations:     int,
}

Inbox_Anchor :: struct {
	session:      string,
	conversation: string,
	entry_id:     string,
}

Inbox_Item :: struct {
	id:             string,
	session_id:     string,
	session_title:  string,
	kind:           string,
	title:          string,
	summary:        string,
	why:            string,
	asker:          string,
	question:       string,
	has_choices:    bool,
	choices:        [dynamic]string,
	has_expires_at: bool,
	expires_at_ms:  i64,
	has_can_answer: bool,
	can_answer:     bool,
	has_anchor:     bool,
	anchor:         Inbox_Anchor,
	created_at_ms:  i64,
}

Inbox_History_Item :: struct {
	id:             string,
	session_id:     string,
	session_title:  string,
	kind:           string,
	title:          string,
	decision:       string, // "approved" | "rejected" | "" (omitted for expired/closed)
	outcome:        string, // "resolved" | "declined" | "expired" | "closed" (preserved verbatim)
	closed_why:     string, // "withdrawn" | "asker-gone" | "place-gone" (preserved verbatim)
	why:            string,
	asker:          string,
	by:             string,
	answer:         string,
	has_anchor:     bool,
	anchor:         Inbox_Anchor,
	resolved_at_ms: i64,
}

File_Entry :: struct {
	name: string,
	path: string,
	kind: string, // "file" | "dir"
	size: int,
	link: bool,
}

Files_Read_State :: enum u8 {
	Normal = 0,
	Unavailable,
}

parse_files_read_state :: proc(s: string) -> Files_Read_State {
	if s == "unavailable" do return .Unavailable
	return .Normal
}

Files_Access_Kind :: enum u8 {
	Unknown = 0,
	Use,
	Read,
}

parse_files_access_kind :: proc(s: string) -> Files_Access_Kind {
	switch s {
	case "use":  return .Use
	case "read": return .Read
	}
	return .Unknown
}

Terminals_Read_State :: enum u8 {
	Normal = 0,
	Unavailable,
}

parse_terminals_read_state :: proc(s: string) -> Terminals_Read_State {
	if s == "unavailable" do return .Unavailable
	return .Normal
}

Git_Scope :: enum u8 {
	Auto = 0,
	Uncommitted,
	Branch,
}

git_scope_to_protocol :: proc(scope: Git_Scope) -> string {
	switch scope {
	case .Auto:        return "auto"
	case .Uncommitted: return "uncommitted"
	case .Branch:      return "branch"
	}
	return "auto"
}

parse_git_scope :: proc(s: string) -> Git_Scope {
	switch s {
	case "uncommitted": return .Uncommitted
	case "branch":      return .Branch
	}
	return .Auto
}

Git_Read_State :: enum u8 {
	Normal = 0,
	No_Repository,
	Unavailable,
}

parse_git_read_state :: proc(s: string) -> Git_Read_State {
	switch s {
	case "noRepository": return .No_Repository
	case "unavailable":  return .Unavailable
	}
	return .Normal
}

Git_Unavailable_Reason :: enum u8 {
	None = 0,
	No_Folder,
}

parse_git_unavailable_reason :: proc(s: string) -> Git_Unavailable_Reason {
	if s == "noFolder" do return .No_Folder
	return .None
}

Session_Info_Read_State :: enum u8 {
	Normal = 0,
	Unavailable,
}

parse_session_info_read_state :: proc(s: string) -> Session_Info_Read_State {
	if s == "unavailable" do return .Unavailable
	return .Normal
}

Home_Things_State :: enum u8 {
	Normal = 0,
	Unavailable,
}

parse_home_things_state :: proc(s: string) -> Home_Things_State {
	if s == "unavailable" do return .Unavailable
	return .Normal
}

Git_Changed_File :: struct {
	path:      string,
	previous:  string,
	status:    string,
	additions: int,
	deletions: int,
	binary:    bool,
}

Git_Changed_Folder :: struct {
	path:  string,
	files: int,
}

Git_Commit :: struct {
	id:     string,
	short:  string,
	title:  string,
	author: string,
	at_ms:  i64,
}

Terminal_Row :: struct {
	id:      string,
	title:   string,
	running: bool,
}

Session_Info_Overview :: struct {
	model:              string,
	thinking:           string,
	tokens_used:        int,
	tokens_limit:       int,
	has_context_tokens: bool,
	context_tokens:     int,
	billing:            string, // "subscription" | "api-key" (preserved verbatim)
	cost_usd:           f64,
	working_dir:        string,
	branch:             string,
}

Models_Read_State :: enum u8 {
	Normal = 0,
	Unavailable,
}

parse_models_read_state :: proc(s: string) -> Models_Read_State {
	if s == "unavailable" do return .Unavailable
	return .Normal
}

Selected_Model :: struct {
	provider: string,
	model:    string,
	thinking: string, // preserved verbatim even if unknown
	billing:  string, // "subscription" | "api-key" | "" (S6 §2.6)
}

Model_Row :: struct {
	model:          string,
	name:           string,
	reasoning:      bool,
	context_window: int,
}

Model_Provider_Row :: struct {
	provider:      string,
	name:          string,
	provider_name: string,
	models:        [dynamic]Model_Row,
}

Session_Trace_Step :: struct {
	id:     string,
	step:   string,
	ms:     int,
	status: string,
}

Session_Task_Item :: struct {
	id:     string,
	title:  string,
	status: string,
}

Session_Info_State :: struct {
	session:    string,
	state:      Session_Info_Read_State,
	overview:   Session_Info_Overview,
	trace:      [dynamic]Session_Trace_Step,
	prompt:     string,
	prompt_rev: u64,
	tasks:      [dynamic]Session_Task_Item,
}

Home_App_Card :: struct {
	id:          string,
	title:       string,
	description: string,
	route:       string,
}

Home_Thing_Tile :: struct {
	id:     string,
	kind:   string,
	title:  string,
	status: string,
}

Settings_Thing_Item :: struct {
	id:      string,
	kind:    string,
	title:   string,
	enabled: bool,
}

Settings_Plugin_Item :: struct {
	id:      string,
	title:   string,
	source:  string, // "yours" | "builtin"
	enabled: bool,
	pending: bool,
	state:   string, // upstream PluginEntryState kind
	locked:  bool,
	errors:  string,
}

Provider_Sign_In_Status :: enum u8 {
	Unknown = 0,
	Signed_In,
	Sign_In_Again,
}

parse_provider_status :: proc(s: string) -> Provider_Sign_In_Status {
	switch s {
	case "signedIn":    return .Signed_In
	case "signInAgain": return .Sign_In_Again
	}
	return .Unknown
}

Settings_Provider_Item :: struct {
	id:           string,
	name:         string,
	connected:    bool,
	status:       Provider_Sign_In_Status,
	models_count: int,
}

Pending_Call_Kind :: enum {
	Generic,
	Create_Session,
	Send_Message,
	Stop_Run,
	Pin_Session,
	Archive_Session,
	Inbox_Respond,
	Files_Read,
	Files_List,
	Files_Info,
	Files_Search,
	Git_Patch,
	Terminals_Create,
	Terminals_Close,
	Settings_Toggle_Plugin,
	Settings_Apply_Plugins,
	Preferences_Set_Language,
	Transcript_Withdraw,
	Session_Set_Model,
	Session_Compact,
	Sessions_Rename,
}

Pending_Call :: struct {
	call_id:       string,
	kind:          Pending_Call_Kind,
	decision:      string, // "approve" | "reject" for .Inbox_Respond
	text:          string, // submitted draft for .Send_Message / .Create_Session
	file_path:     string, // requested path for .Files_Read
	target_is_new: bool,   // true when targeting ~new/<workspace>; false for Coding session
	target_id:     string, // session_id or project_id ("" = root workspace for ~new)
	send_seq:      u64,    // per-target monotonic send counter for ordered put-back (D2)
	item_id:       i64,    // queued item id for .Transcript_Withdraw
	hidden:        bool,   // hidden flag for .Files_List
}

Hello_Frame :: struct {
	kind:           string,
	v:              int,
	p4:             string,
	pi_name:        string,
	root_workspace: string,
	user_name:      string,
}

Page_Event_Kind :: enum {
	None,
	Invalid_JSON,
	Host_Changed,
	Live,
	Route_Changed,
	Areas_Changed,
	Theme_Changed,
	Painted,
}

Page_Event :: struct {
	kind:           Page_Event_Kind,
	theme_resolved: string, // "light" | "dark"
	route_entry:    string,
}

Stream_Event_Kind :: enum {
	None,
	Invalid_JSON,
	Hello_OK,
	Hello_Incompatible,
	Sessions_Updated,
	Transcript_Updated,
	Inbox_Updated,
	Files_Updated,
	File_Content_Loaded,
	Git_Updated,
	Terminals_Updated,
	Session_Info_Updated,
	Home_Updated,
	Settings_Updated,
	Preferences_Updated,
	Models_Updated,
	Dock_Updated,
	Call_Result,
	Call_Error,
	Sub_Error,
	Session_Created,
}

Stream_Event :: struct {
	kind:                 Stream_Event_Kind,
	is_snapshot:          bool,
	topic:                Topic_Kind,
	reason:               string,
	sub_id:               string,
	call_id:              string,
	call_kind:            Pending_Call_Kind,
	call_decision:        string,
	call_text:            string,
	call_file_path:       string,
	call_target_is_new:   bool,
	call_target_id:       string,
	call_send_seq:        u64,
	call_item:            i64,
	call_withdraw_result: string,   // "withdrawn" | "gone" for .Transcript_Withdraw result
	call_returned:        []string, // returned queued texts for .Stop_Run result (temp-allocated)
	call_stop_error:      string,   // stopError for .Stop_Run result when abort failed after withdrawing
	call_restart_needed:  bool,
	call_search_files:    []File_Search_Item, // temp-allocated items for .Files_Search result
	call_search_partial:  bool,               // partial: true for .Files_Search result
	call_hidden:          bool,               // hidden flag for .Files_List
	call_list_path:       string,             // path for .Files_List result
	call_list_has_total:  bool,               // total present for .Files_List result
	call_list_total:      int,                // total for .Files_List result
	call_list_entries:    []File_Entry,       // temp-allocated entries for .Files_List result
	call_info_path:       string,             // resolved path for .Files_Info result
	call_info_kind:       string,             // "file" | "dir" for .Files_Info result
	call_info_size:       int,                // size for .Files_Info result
	call_patch_text:      string,             // unified diff text for .Git_Patch result
	call_patch_cut:       bool,               // cut: true for .Git_Patch result
	created_id:           string,
	created_route:        string,
	error_code:           string,
	error_message:        string,
}

Stream_Store :: struct {
	// Control-plane state
	host_ctx:          Host_Context,
	areas:             Safe_Areas,
	page_live:         bool,
	route:              string,
	route_kind:         Route_Kind,
	pending_navigates:  [dynamic]string,
	pending_nav_cursor: int,
	theme_resolved:     string,
	painted_count:     int,
	bad_page_json_count:   u64,
	bad_stream_json_count: u64,

	// Transport & handshake state
	connected:       bool,
	hello_received:  bool,
	hello_valid:     bool,
	protocol_v:      int,
	p4_version:      string,
	pi_name:         string,
	root_workspace:  string,
	user_name:       string,
	fallback_reason: string,
	last_error:      string,

	// Subscription & call bookkeeping
	next_sub_num:       int,
	next_call_num:      int,
	topics:             [Topic_Kind]Topic_State,
	active_session_id:  string,
	settings_return_route: string, // page the Settings overlay was opened from
	pending_calls:      [dynamic]Pending_Call,

	// Phase 1-2 live data plane collections
	projects:             [dynamic]Project_Info,
	sessions:             [dynamic]Session_Row,
	transcript_session:       string,
	transcript_conv:          string,
	transcript_run:           Run_State,
	transcript_has_run_error: bool,
	transcript_run_error:     Run_Error,
	transcript_has_usage:     bool,
	transcript_usage:         Transcript_Usage,
	transcript_entries:       [dynamic]Transcript_Entry,
	transcript_queue:         [dynamic]Queued_Input,
	next_entry_version:       u64,
	inbox_waiting:        [dynamic]Inbox_Item,
	inbox_history:        [dynamic]Inbox_History_Item,
	inbox_unread_count:   int,

	// Phase 3 §2.4 collections: Files, Git, Terminals, Session Info, Home, Settings
	files_state:          Files_Read_State,
	files_error:          string,
	files_total:          int,
	files_has_total:      bool,
	files_session:        string,
	files_path:           string,
	files_root_path:      string, // working folder path returned when browsing root
	files_root_session:   string, // session owning `files_root_path` (L5)
	files_sub_has_path:   bool,   // true when current `files.tree` subscription requested an explicit `path` (L5)
	files_home:           string, // machine home directory from `files.tree` (`HomeRead.kind === "found"`)
	files_access:         Files_Access_Kind, // machine access (`use` | `read`) from `Files.access` (S7-B B2)
	files_meta_session:   string, // session owning `files_home` / `files_access` / `files_reach` (S7-B B2)
	files_reach:          [dynamic]string, // readable folders when caller has Read (not Use) on machine
	files_snap_rev:       u64,    // monotonic counter bumped on every `files.tree` snap / replace_tree
	files_entries:        [dynamic]File_Entry,
	open_file_session:    string,
	open_file_path:       string,
	open_file_content:    string,
	open_file_language:   string,
	open_file_binary:     bool,
	open_file_too_large:  bool,
	open_file_truncated:  bool,
	open_file_size:       int,
	open_file_status:     Topic_Status,
	open_file_error:      string,
	open_file_req_session: string,
	open_file_req_path:    string,
	open_file_rev:        u64,

	git_status_session:   string,
	git_status_state:     Git_Read_State,
	git_status_reason:    Git_Unavailable_Reason,
	git_status_error:     string,
	git_read_seq:         u64,       // Odin-owned monotonic read counter (+1 on every snap & replace_git)
	git_server_rev:       int,       // wire `rev` (restarts at 1 on resubscribe)
	git_actual_scope:     Git_Scope, // server's actual resolved scope (.Uncommitted or .Branch)
	git_has_actual_scope: bool,
	git_actual_commit:    string,    // server's actual active commit id (empty if none / stale)
	git_machine:          string,
	git_root:             string,
	git_has_range:        bool,
	git_range_from:       string,
	git_range_to:         string,
	git_branch:           string,
	git_base_branch:      string,
	git_commits:          [dynamic]Git_Commit,
	git_commits_cut:      bool,
	git_changed_files:    [dynamic]Git_Changed_File,
	git_changed_folders:  [dynamic]Git_Changed_Folder,
	git_status_cut:       bool,

	terminals_session:    string,
	terminals_state:      Terminals_Read_State,
	terminals:            [dynamic]Terminal_Row,
	session_info:         Session_Info_State,

	home_pi_name:         string,
	home_things_state:    Home_Things_State,
	home_apps:            [dynamic]Home_App_Card,
	home_things:          [dynamic]Home_Thing_Tile,

	settings_plugins_count: int,
	settings_pending_apply: int,
	settings_has_plugins:   bool,
	settings_has_providers: bool,
	settings_things:        [dynamic]Settings_Thing_Item,
	settings_plugins:       [dynamic]Settings_Plugin_Item,
	settings_providers:     [dynamic]Settings_Provider_Item,

	pref_language_known:    bool,
	pref_language:          string, // "" == null (system language)

	// S3 §2.5 models.list state
	models_session:       string,
	models_state:         Models_Read_State,
	models_error:         string,
	models_partial:       bool,
	models_current_known: bool, // true when `current` field was present (null or model object)
	models_has_current:   bool, // true when `current` is a selected model object
	models_current:       Selected_Model,
	models_can_set:       bool,
	models_providers:     [dynamic]Model_Provider_Row,

	// S6 §2.6 session.dock state
	session_dock:         Session_Dock_State,
}

store_init :: proc(s: ^Stream_Store) {
	s.host_ctx.platform = default_platform()
	s.host_ctx.backdrop = s.host_ctx.platform == .MacOS ? .Vibrancy : .Mica
	s.host_ctx.dark = true
	s.areas.titlebar_h = 38.0
	s.areas.dpr = 1.0
	s.route_kind = .Coding_Session
	s.next_sub_num = 1
	s.next_call_num = 1
}

store_destroy :: proc(s: ^Stream_Store) {
	free_str(&s.route)
	free_str(&s.theme_resolved)
	free_str(&s.p4_version)
	free_str(&s.pi_name)
	free_str(&s.root_workspace)
	free_str(&s.user_name)
	free_str(&s.fallback_reason)
	free_str(&s.last_error)
	for tk in Topic_Kind {
		free_str(&s.topics[tk].sub_id)
		free_str(&s.topics[tk].error_code)
		free_str(&s.topics[tk].error_message)
	}
	free_str(&s.active_session_id)
	free_str(&s.transcript_session)
	free_str(&s.transcript_conv)
	free_str(&s.files_error)
	free_str(&s.settings_return_route)
	free_str(&s.files_session)
	free_str(&s.files_path)
	free_str(&s.files_root_path)
	free_str(&s.files_root_session)
	free_str(&s.files_home)
	free_str(&s.files_meta_session)
	free_str(&s.open_file_session)
	free_str(&s.open_file_path)
	free_str(&s.open_file_content)
	free_str(&s.open_file_language)
	free_str(&s.open_file_error)
	free_str(&s.open_file_req_session)
	free_str(&s.open_file_req_path)
	free_str(&s.git_status_session)
	free_str(&s.git_status_error)
	free_str(&s.git_actual_commit)
	free_str(&s.git_machine)
	free_str(&s.git_root)
	free_str(&s.git_range_from)
	free_str(&s.git_range_to)
	free_str(&s.git_branch)
	free_str(&s.git_base_branch)
	free_str(&s.terminals_session)
	free_str(&s.home_pi_name)
	free_str(&s.pref_language)
	free_str(&s.models_session)

	clear_projects(s)
	delete(s.projects)
	clear_sessions(s)
	delete(s.sessions)
	clear_transcript(s)
	delete(s.transcript_entries)
	clear_transcript_queue(s)
	delete(s.transcript_queue)
	clear_transcript_run_error(s)
	clear_inbox(s)
	delete(s.inbox_waiting)
	clear_inbox_history(s)
	delete(s.inbox_history)
	clear_files(s)
	delete(s.files_entries)
	delete(s.files_reach)
	clear_git_changed(s)
	delete(s.git_changed_files)
	delete(s.git_changed_folders)
	delete(s.git_commits)
	clear_terminals(s)
	delete(s.terminals)
	clear_session_info(s)
	delete(s.session_info.trace)
	delete(s.session_info.tasks)
	clear_home(s)
	delete(s.home_apps)
	delete(s.home_things)
	clear_settings(s)
	delete(s.settings_things)
	delete(s.settings_plugins)
	delete(s.settings_providers)
	clear_models_data(s)
	delete(s.models_providers)
	clear_session_dock(s)

	clear_pending_calls(s)
	delete(s.pending_calls)
	store_clear_pending_navigates(s)
	delete(s.pending_navigates)
}

store_topic_status :: proc(s: ^Stream_Store, tk: Topic_Kind) -> Topic_Status {
	return s.topics[tk].status
}

store_topic_error :: proc(s: ^Stream_Store, tk: Topic_Kind) -> string {
	return s.topics[tk].error_message
}

store_topic_sub_id :: proc(s: ^Stream_Store, tk: Topic_Kind) -> string {
	return s.topics[tk].sub_id
}

store_find_topic_by_sub_id :: proc(s: ^Stream_Store, sub_id: string) -> (tk: Topic_Kind, ok: bool) {
	if len(sub_id) == 0 do return .Sessions_List, false
	for kind in Topic_Kind {
		if len(s.topics[kind].sub_id) > 0 && s.topics[kind].sub_id == sub_id {
			return kind, true
		}
	}
	return .Sessions_List, false
}

store_begin_topic_sub :: proc(s: ^Stream_Store, tk: Topic_Kind, sub_id: string) {
	replace_str(&s.topics[tk].sub_id, sub_id)
	s.topics[tk].status = .Loading
	free_str(&s.topics[tk].error_code)
	free_str(&s.topics[tk].error_message)
}

store_clear_topic_sub :: proc(s: ^Stream_Store, tk: Topic_Kind, next_status: Topic_Status = .Disconnected) {
	free_str(&s.topics[tk].sub_id)
	s.topics[tk].status = next_status
	if next_status != .Failed {
		free_str(&s.topics[tk].error_code)
		free_str(&s.topics[tk].error_message)
	}
}

// True while a topic is waiting for its first `snap`. A resubscription with unchanged parameters
// (refresh, reconnect, returning to a page) keeps the previous snapshot on screen instead.
store_topic_waiting :: proc(s: ^Stream_Store, tk: Topic_Kind) -> bool {
	st := s.topics[tk].status
	return (st == .Loading || st == .Disconnected) && !s.topics[tk].has_snap
}

// True when the held snapshot may be rendered: delivered by the live subscription, or kept while resubscribing.
store_topic_showable :: proc(s: ^Stream_Store, tk: Topic_Kind) -> bool {
	st := s.topics[tk].status
	return st == .Ready || (st != .Failed && s.topics[tk].has_snap)
}

store_clear_topic_data :: proc(s: ^Stream_Store, tk: Topic_Kind) {
	s.topics[tk].has_snap = false
	switch tk {
	case .Sessions_List:
		clear_projects(s)
		clear_sessions(s)
	case .Inbox_List:
		clear_inbox(s)
		clear_inbox_history(s)
		s.inbox_unread_count = 0
	case .Transcript_Entries:
		clear_transcript(s)
		clear_transcript_queue(s)
		clear_transcript_run_error(s)
		s.transcript_has_usage = false
		s.transcript_usage = {}
		s.transcript_run = .Idle
		free_str(&s.transcript_session)
		free_str(&s.transcript_conv)
	case .Files_Tree:
		clear_files_entries(s)
		s.files_state = .Normal
		s.files_total = 0
		s.files_has_total = false
		free_str(&s.files_error)
		free_str(&s.files_session)
		free_str(&s.files_path)
		if len(s.files_meta_session) > 0 && s.files_meta_session != s.active_session_id {
			clear_files_meta(s)
		}
		s.files_snap_rev += 1
		if len(s.open_file_session) > 0 && s.open_file_session != s.active_session_id {
			store_clear_open_file(s)
		}
	case .Git_Status:
		clear_git_changed(s)
		free_str(&s.git_status_session)
		s.git_status_state = .Normal
		s.git_status_reason = .None
		free_str(&s.git_status_error)
		s.git_server_rev = 0
		s.git_actual_scope = .Auto
		s.git_has_actual_scope = false
		free_str(&s.git_actual_commit)
		free_str(&s.git_machine)
		free_str(&s.git_root)
		s.git_has_range = false
		free_str(&s.git_range_from)
		free_str(&s.git_range_to)
		s.git_commits_cut = false
		s.git_status_cut = false
		free_str(&s.git_branch)
		free_str(&s.git_base_branch)
	case .Terminals_List:
		clear_terminals(s)
		free_str(&s.terminals_session)
		s.terminals_state = .Normal
	case .Session_Info:
		clear_session_info(s)
	case .Home_Overview:
		clear_home(s)
		free_str(&s.home_pi_name)
		s.home_things_state = .Normal
	case .Settings_Overview:
		clear_settings(s)
		s.settings_plugins_count = 0
		s.settings_pending_apply = 0
		s.settings_has_plugins = false
		s.settings_has_providers = false
	case .Preferences:
		s.pref_language_known = false
		free_str(&s.pref_language)
	case .Models_List:
		clear_models_data(s)
		free_str(&s.models_session)
	case .Session_Dock:
		clear_session_dock(s)
	}
}

store_clear_transcript_state :: proc(s: ^Stream_Store) {
	store_clear_topic_data(s, .Transcript_Entries)
	free_str(&s.topics[.Transcript_Entries].error_code)
	free_str(&s.topics[.Transcript_Entries].error_message)
	if s.topics[.Transcript_Entries].status == .Failed || s.topics[.Transcript_Entries].status == .Ready {
		s.topics[.Transcript_Entries].status = s.connected && s.hello_valid ? .Loading : .Disconnected
	}
}

store_clear_models_state :: proc(s: ^Stream_Store) {
	store_clear_topic_data(s, .Models_List)
	free_str(&s.topics[.Models_List].error_code)
	free_str(&s.topics[.Models_List].error_message)
	if s.topics[.Models_List].status == .Failed || s.topics[.Models_List].status == .Ready {
		s.topics[.Models_List].status = s.connected && s.hello_valid ? .Loading : .Disconnected
	}
}

store_clear_dock_state :: proc(s: ^Stream_Store) {
	store_clear_topic_data(s, .Session_Dock)
	free_str(&s.topics[.Session_Dock].error_code)
	free_str(&s.topics[.Session_Dock].error_message)
	if s.topics[.Session_Dock].status == .Failed || s.topics[.Session_Dock].status == .Ready {
		s.topics[.Session_Dock].status = s.connected && s.hello_valid ? .Loading : .Disconnected
	}
}

store_clear_open_file :: proc(s: ^Stream_Store) {
	free_str(&s.open_file_session)
	free_str(&s.open_file_path)
	free_str(&s.open_file_content)
	free_str(&s.open_file_language)
	free_str(&s.open_file_error)
	free_str(&s.open_file_req_session)
	free_str(&s.open_file_req_path)
	s.open_file_binary = false
	s.open_file_too_large = false
	s.open_file_truncated = false
	s.open_file_size = 0
	s.open_file_status = .Disconnected
	s.open_file_rev += 1
}

store_set_active_session :: proc(s: ^Stream_Store, session_id: string) {
	if s.active_session_id == session_id do return
	if len(s.active_session_id) > 0 || len(s.transcript_session) > 0 || len(s.transcript_entries) > 0 ||
	   len(s.transcript_queue) > 0 || s.transcript_has_run_error {
		store_clear_transcript_state(s)
	}
	if len(s.active_session_id) > 0 || len(s.models_session) > 0 || len(s.models_providers) > 0 ||
	   s.models_current_known || s.models_state != .Normal {
		store_clear_models_state(s)
	}
	if len(s.active_session_id) > 0 || len(s.session_dock.session) > 0 ||
	   s.session_dock.has_subagents || s.session_dock.has_elevations {
		store_clear_dock_state(s)
	}
	store_clear_open_file(s)
	// L5: Keep `files_root_path` intact when temporarily visiting a project/non-session route
	// so returning to the same session preserves both `files_browse_path` and `files_root_path`.
	// Reset `files_root_path` only when switching to a different active session.
	if len(session_id) > 0 && session_id != s.files_root_session {
		free_str(&s.files_root_path)
		free_str(&s.files_root_session)
	}
	replace_str(&s.active_session_id, session_id)
}

store_ensure_created_session :: proc(s: ^Stream_Store, session_id, project_id: string) {
	if len(session_id) == 0 do return
	for row in s.sessions {
		if row.id == session_id do return
	}
	proj_name := ""
	if len(project_id) > 0 {
		for p in s.projects {
			if p.id == project_id {
				proj_name = p.name
				break
			}
		}
	}
	append(&s.sessions, Session_Row{
		id           = strings.clone(session_id),
		project_id   = len(project_id) > 0 ? strings.clone(project_id) : "",
		project_name = len(proj_name) > 0 ? strings.clone(proj_name) : "",
		run          = .Idle,
	})
}

store_reset_transport :: proc(s: ^Stream_Store, connected: bool) {
	s.connected = connected
	if !connected {
		s.hello_received = false
		s.hello_valid = false
		for tk in Topic_Kind {
			store_clear_topic_sub(s, tk, .Disconnected)
		}
		// K4: Disconnect must not leave `files.read` stuck spinning in Loading; transition to retryable Failed.
		if s.open_file_status == .Loading {
			s.open_file_status = .Failed
			free_str(&s.open_file_error)
		}
		clear_pending_calls(s)
	}
}

next_sub_id :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	id := fmt.aprintf("s%d", s.next_sub_num, allocator = allocator)
	s.next_sub_num += 1
	return id
}

next_call_id :: proc(
	s: ^Stream_Store,
	kind: Pending_Call_Kind,
	decision: string = "",
	text: string = "",
	target_is_new: bool = false,
	target_id: string = "",
	send_seq: u64 = 0,
	file_path: string = "",
	item_id: i64 = 0,
	hidden: bool = false,
) -> string {
	id := fmt.aprintf("c%d", s.next_call_num)
	s.next_call_num += 1
	append(&s.pending_calls, Pending_Call{
		call_id       = strings.clone(id),
		kind          = kind,
		decision      = len(decision) > 0 ? strings.clone(decision) : "",
		text          = len(text) > 0 ? strings.clone(text) : "",
		file_path     = len(file_path) > 0 ? strings.clone(file_path) : "",
		target_is_new = target_is_new,
		target_id     = len(target_id) > 0 ? strings.clone(target_id) : "",
		send_seq      = send_seq,
		item_id       = item_id,
		hidden        = hidden,
	})
	return id
}

last_pending_call_id :: proc(s: ^Stream_Store) -> string {
	if len(s.pending_calls) == 0 do return ""
	return s.pending_calls[len(s.pending_calls) - 1].call_id
}

// The only way to change the route. Settings overlays the page it was reached from, whether Odin or the hidden
// page navigated, so that page is recorded here and dropped once Settings is left.
store_set_route :: proc(s: ^Stream_Store, entry: string) {
	next_base := route_without_account_modal(entry, context.temp_allocator)
	if classify_route(next_base) != .Settings_Center {
		free_str(&s.settings_return_route)
	} else if prev_base, prev_kind := effective_base_route(s); prev_kind != .Settings_Center {
		replace_str(&s.settings_return_route, prev_base)
	}
	replace_str(&s.route, entry)
	s.route_kind = classify_route(s.route)
}

store_clear_pending_navigates :: proc(s: ^Stream_Store) {
	for &p in s.pending_navigates {
		free_str(&p)
	}
	clear(&s.pending_navigates)
	s.pending_nav_cursor = 0
}

store_record_pending_navigate :: proc(s: ^Stream_Store, entry: string) {
	if len(entry) == 0 do return
	// Trim entries strictly before the monotonic cursor (they can never be matched again),
	// keeping the confirmed entry at `pending_nav_cursor` so its second expanded-URL echo is still recognized.
	if s.pending_nav_cursor > 0 && s.pending_nav_cursor < len(s.pending_navigates) {
		for i := 0; i < s.pending_nav_cursor; i += 1 {
			free_str(&s.pending_navigates[i])
		}
		remove_range(&s.pending_navigates, 0, s.pending_nav_cursor)
		s.pending_nav_cursor = 0
	}
	if len(s.pending_navigates) >= 32 {
		free_str(&s.pending_navigates[0])
		ordered_remove(&s.pending_navigates, 0)
		if s.pending_nav_cursor > 0 {
			s.pending_nav_cursor -= 1
		}
	}
	append(&s.pending_navigates, strings.clone(entry))
}

// ============================================================================
// Canonical Classic-Mode Route Builders (`docs/iterations.md` Appendix B)
// ============================================================================

route_session :: proc(session_id: string, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("/at/w/%s?app=pi.coding.app", session_id, allocator = allocator)
}

route_session_entry :: proc(session_id, conversation: string, entry_index: int, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("/at/w/%s/-/~c/%s/~entry/%d?app=pi.coding.app", session_id, conversation, entry_index, allocator = allocator)
}

route_inbox :: proc(allocator := context.temp_allocator) -> string {
	return strings.clone("/-/~inbox?app=pi.coding.app", allocator)
}

route_inbox_request :: proc(request_id: string, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("/-/~inbox/%s?app=pi.coding.app", request_id, allocator = allocator)
}

extract_inbox_request_id :: proc(route: string) -> string {
	if len(route) == 0 do return ""
	path := route
	if hi := strings.index_byte(path, '#'); hi >= 0 do path = path[:hi]
	if qi := strings.index_byte(path, '?'); qi >= 0 do path = path[:qi]

	marker :: "~inbox/"
	idx := strings.index(path, marker)
	if idx < 0 do return ""
	req := path[idx + len(marker):]
	if slash := strings.index_byte(req, '/'); slash >= 0 {
		req = req[:slash]
	}
	return req
}

route_new_session :: proc(root_workspace, workspace: string, allocator := context.temp_allocator) -> string {
	if len(root_workspace) == 0 do return ""
	ws := len(workspace) > 0 ? workspace : root_workspace
	return fmt.aprintf("/at/w/%s/-/~new/%s?app=pi.coding.app", root_workspace, ws, allocator = allocator)
}

route_settings :: proc(workspace: string, allocator := context.temp_allocator) -> string {
	if len(workspace) == 0 do return ""
	return fmt.aprintf("/at/w/%s/settings", workspace, allocator = allocator)
}

route_home :: proc(allocator := context.temp_allocator) -> string {
	return strings.clone("/?app=pi.home.app", allocator)
}

route_onboarding :: proc(allocator := context.temp_allocator) -> string {
	return strings.clone("/?app=pi.onboarding.app", allocator)
}

route_plugins :: proc(allocator := context.temp_allocator) -> string {
	return strings.clone("/?app=pi.chrome.plugins", allocator)
}

route_session_side :: proc(session_id, side_id: string, allocator := context.temp_allocator) -> string {
	if len(session_id) == 0 || len(side_id) == 0 do return ""
	return fmt.aprintf("/at/w/%s/-/~side/%s?app=pi.coding.app", session_id, side_id, allocator = allocator)
}

route_session_settings :: proc(session_id: string, allocator := context.temp_allocator) -> string {
	return route_session_side(session_id, "pi.coding.session-settings", allocator)
}

// Appends `modal=pi.chrome.me` as the LAST query parameter on `current_route` (before any `#hash`).
route_with_account_modal :: proc(current_route: string, allocator := context.temp_allocator) -> string {
	base := len(current_route) > 0 ? current_route : "/"
	cleaned := route_without_account_modal(base, context.temp_allocator)

	hash_part := ""
	before_hash := cleaned
	if hi := strings.index_byte(cleaned, '#'); hi >= 0 {
		before_hash = cleaned[:hi]
		hash_part = cleaned[hi:]
	}

	if strings.index_byte(before_hash, '?') >= 0 {
		if strings.has_suffix(before_hash, "?") || strings.has_suffix(before_hash, "&") {
			return fmt.aprintf("%smodal=pi.chrome.me%s", before_hash, hash_part, allocator = allocator)
		}
		return fmt.aprintf("%s&modal=pi.chrome.me%s", before_hash, hash_part, allocator = allocator)
	}
	return fmt.aprintf("%s?modal=pi.chrome.me%s", before_hash, hash_part, allocator = allocator)
}

// Removes any `modal=pi.chrome.me` (or `modal=pi.chrome.me/...`) query parameter from `current_route`.
route_without_account_modal :: proc(current_route: string, allocator := context.temp_allocator) -> string {
	if len(current_route) == 0 {
		return ""
	}
	hash_part := ""
	before_hash := current_route
	if hi := strings.index_byte(current_route, '#'); hi >= 0 {
		before_hash = current_route[:hi]
		hash_part = current_route[hi:]
	}

	qi := strings.index_byte(before_hash, '?')
	if qi < 0 {
		return strings.clone(current_route, allocator)
	}
	path := before_hash[:qi]
	query := before_hash[qi + 1:]

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, path)

	wrote_q := false
	rest := query
	for len(rest) > 0 {
		part: string
		if amp := strings.index_byte(rest, '&'); amp >= 0 {
			part = rest[:amp]
			rest = rest[amp + 1:]
		} else {
			part = rest
			rest = ""
		}
		if len(part) == 0 do continue
		if part == "modal=pi.chrome.me" || strings.has_prefix(part, "modal=pi.chrome.me/") {
			continue
		}
		strings.write_byte(&b, wrote_q ? '&' : '?')
		strings.write_string(&b, part)
		wrote_q = true
	}

	if len(hash_part) > 0 {
		strings.write_string(&b, hash_part)
	}
	return strings.to_string(b)
}

// Extracts `<workspace>` from `~new/<workspace>` in `route`.
// Returns "" when the workspace is empty, equals `root_workspace`, or matches the sole
// root workspace segment in `/at/w/<ws>/-/~new/<ws>` or `/w/<ws>/-/~new/<ws>` (pre-hello).
extract_new_session_project_id :: proc(route, root_workspace: string) -> string {
	if len(route) == 0 do return ""
	path := route
	if hi := strings.index_byte(path, '#'); hi >= 0 do path = path[:hi]
	if qi := strings.index_byte(path, '?'); qi >= 0 do path = path[:qi]

	marker :: "~new/"
	idx := strings.index(path, marker)
	if idx < 0 do return ""
	ws := path[idx + len(marker):]
	if slash := strings.index_byte(ws, '/'); slash >= 0 {
		ws = ws[:slash]
	}
	if len(ws) == 0 do return ""
	if len(root_workspace) > 0 {
		return ws == root_workspace ? "" : ws
	}

	// Before `hello` supplies `root_workspace`, `/at/w/<root>/-/~new/<root>` and
	// single-segment `/w/<root>/-/~new/<root>` already identify the root workspace.
	rest := path
	if seg0, ok0 := next_path_segment(&rest); ok0 {
		if seg0 == "at" {
			if seg1, ok1 := next_path_segment(&rest); ok1 && seg1 == "w" {
				if seg2, ok2 := next_path_segment(&rest); ok2 && seg2 == ws {
					if seg3, ok3 := next_path_segment(&rest); ok3 && seg3 == "-" {
						return ""
					}
				}
			}
		} else if seg0 == "w" {
			if seg1, ok1 := next_path_segment(&rest); ok1 && seg1 == ws {
				if seg2, ok2 := next_path_segment(&rest); ok2 && seg2 == "-" {
					return ""
				}
			}
		}
	}
	return ws
}

// Extracts a session workspace ID directly from a Coding route URL (even before `sessions.list` arrives).
// Returns "" for root/blank routes or when the workspace equals `root_workspace`.
extract_coding_route_session_id :: proc(route, root_workspace: string) -> string {
	if len(route) == 0 do return ""
	target := parse_route_target(route)
	if target.route_kind != .Coding_Session || target.is_settings || len(target.workspace) == 0 || len(target.sub_kind) > 0 {
		return ""
	}
	if len(root_workspace) > 0 && target.workspace == root_workspace {
		return ""
	}
	return target.workspace
}

// ============================================================================
// Control Plane Parsing (`pi_odin_view_page_message`)
// ============================================================================

parse_page_message :: proc(s: ^Stream_Store, msg_json: string) -> Page_Event {
	ev := Page_Event{kind = .None}
	if len(msg_json) == 0 {
		return ev
	}

	val, err := json.parse_string(msg_json)
	if err != .None {
		s.bad_page_json_count += 1
		ev.kind = .Invalid_JSON
		return ev
	}
	defer json.destroy_value(val)

	obj, ok := val.(json.Object)
	if !ok {
		return ev
	}

	msg_type := get_str(obj, "type")
	switch msg_type {
	case "host":
		s.host_ctx.received = true
		plat := get_str(obj, "platform")
		if plat == "macos" {
			s.host_ctx.platform = .MacOS
		} else if plat == "windows" {
			s.host_ctx.platform = .Windows
		}
		if dark_v, has_dark := obj["dark"]; has_dark {
			if b, is_b := dark_v.(json.Boolean); is_b {
				s.host_ctx.dark = bool(b)
			}
		}
		bd := get_str(obj, "backdrop")
		if len(bd) > 0 {
			s.host_ctx.backdrop = parse_backdrop(bd)
		}
		ev.kind = .Host_Changed

	case "live":
		s.page_live = true
		store_clear_pending_navigates(s)
		ev.kind = .Live

	case "route":
		entry := get_str(obj, "entry")
		if len(s.pending_navigates) > 0 {
			last_idx := len(s.pending_navigates) - 1
			start := clamp(s.pending_nav_cursor, 0, last_idx)
			matched_idx := -1
			for i := start; i <= last_idx; i += 1 {
				if routes_same_target(s.pending_navigates[i], entry) {
					matched_idx = i
					break
				}
			}
			if matched_idx >= 0 {
				s.pending_nav_cursor = matched_idx
				if matched_idx < last_idx {
					// Stale route report (arrival or expanded URL) for an earlier navigate: ignore.
					return ev
				}
				// Matched the latest navigate: accept route, keep entry at `pending_nav_cursor == last_idx`
				// so its expanded-URL echo is still matched if the user navigates again.
			} else {
				// Unmatched: user navigated in Classic -> accept & clear pending history.
				store_clear_pending_navigates(s)
			}
		}
		store_set_route(s, entry)
		ev.kind = .Route_Changed
		ev.route_entry = s.route

	case "areas":
		s.areas.received = true
		if insets_v, has_in := obj["insets"]; has_in {
			if arr, is_arr := insets_v.(json.Array); is_arr && len(arr) >= 4 {
				s.areas.inset_top = json_to_f32(arr[0])
				s.areas.inset_right = json_to_f32(arr[1])
				s.areas.inset_bottom = json_to_f32(arr[2])
				s.areas.inset_left = json_to_f32(arr[3])
			} else if io, is_obj := insets_v.(json.Object); is_obj {
				if v, ok := io["top"]; ok do s.areas.inset_top = json_to_f32(v)
				if v, ok := io["right"]; ok do s.areas.inset_right = json_to_f32(v)
				if v, ok := io["bottom"]; ok do s.areas.inset_bottom = json_to_f32(v)
				if v, ok := io["left"]; ok do s.areas.inset_left = json_to_f32(v)
			}
		}
		if tb_v, has_tb := obj["titlebar"]; has_tb {
			if arr, is_arr := tb_v.(json.Array); is_arr && len(arr) >= 4 {
				s.areas.titlebar_x = json_to_f32(arr[0])
				s.areas.titlebar_y = json_to_f32(arr[1])
				s.areas.titlebar_w = json_to_f32(arr[2])
				s.areas.titlebar_h = json_to_f32(arr[3])
			} else if to, is_obj := tb_v.(json.Object); is_obj {
				if v, ok := to["x"]; ok do s.areas.titlebar_x = json_to_f32(v)
				if v, ok := to["y"]; ok do s.areas.titlebar_y = json_to_f32(v)
				if v, ok := to["w"]; ok do s.areas.titlebar_w = json_to_f32(v)
				if v, ok := to["h"]; ok do s.areas.titlebar_h = json_to_f32(v)
			}
		}
		if dpr_v, has_dpr := obj["dpr"]; has_dpr {
			d := json_to_f32(dpr_v)
			if d > 0 {
				s.areas.dpr = d
			}
		}
		ev.kind = .Areas_Changed

	case "theme":
		resolved := get_str(obj, "resolved")
		if resolved == "light" || resolved == "dark" {
			replace_str(&s.theme_resolved, resolved)
			ev.kind = .Theme_Changed
			ev.theme_resolved = s.theme_resolved
		}

	case "painted":
		s.painted_count += 1
		ev.kind = .Painted
	}

	return ev
}

classify_route :: proc(entry: string) -> Route_Kind {
	if len(entry) == 0 || entry == "/" {
		return .Coding_Session
	}
	// Check `modal=` before stripping query params so modal overlays work on any underlying route.
	if strings.contains(entry, "modal=pi.chrome.me") || strings.contains(entry, "~account") {
		return .Account_Modal
	}

	before_hash := entry
	if hi := strings.index_byte(before_hash, '#'); hi >= 0 {
		before_hash = before_hash[:hi]
	}
	path := before_hash
	query := ""
	if qi := strings.index_byte(before_hash, '?'); qi >= 0 {
		path = before_hash[:qi]
		query = before_hash[qi + 1:]
	}

	if strings.contains(query, "pi.chrome.plugins") || strings.contains(path, "~plugins") {
		return .Plugins_Page
	}
	if strings.contains(query, "pi.home.app") || strings.contains(path, "~home") || path == "/home" {
		return .Home_Launcher
	}
	if strings.contains(query, "pi.onboarding.app") || strings.contains(path, "~fallback") || strings.contains(path, "~unknown") {
		return .Fallback_Classic
	}
	if strings.has_suffix(path, "/settings") || strings.contains(path, "~settings") {
		return .Settings_Center
	}
	if strings.contains(path, "~new/") || strings.has_suffix(path, "/~new") ||
	   strings.contains(path, "~start") || strings.has_suffix(path, "/start") || strings.has_suffix(path, "/new") {
		return .Start_Project
	}
	if strings.contains(path, "~inbox") || strings.has_suffix(path, "/inbox") {
		return .Inbox
	}
	return .Coding_Session
}

// Semantic target parsed from an upstream Pi Roam route (`/at/w/<id>`, `/w/<root>/.../<id>`, `/-/<piece>`).
// Every string field slices directly into `entry` (zero heap allocations).
Route_Target :: struct {
	route_kind:  Route_Kind,
	workspace:   string,
	sub_kind:    string, // "t" | "p" | "g"
	sub_id:      string,
	is_settings: bool,
	piece:       string, // everything after `/-/` (trimmed of trailing `/`)
	app:         string,
	view:        string,
	modal:       string,
}

@(private)
next_path_segment :: proc(rest: ^string) -> (seg: string, ok: bool) {
	s := rest^
	for len(s) > 0 && s[0] == '/' {
		s = s[1:]
	}
	if len(s) == 0 {
		rest^ = ""
		return "", false
	}
	if slash := strings.index_byte(s, '/'); slash >= 0 {
		seg = s[:slash]
		rest^ = s[slash + 1:]
	} else {
		seg = s
		rest^ = ""
	}
	return seg, true
}

@(private)
is_reserved_route_segment :: proc(seg: string) -> bool {
	return seg == "t" || seg == "p" || seg == "g" || seg == "settings" || seg == "-"
}

@(private)
parse_target_suffix :: proc(t: ^Route_Target, first_seg: string, rest_after: string) {
	seg := first_seg
	rest := rest_after
	has_seg := len(seg) > 0
	for has_seg {
		if seg == "t" || seg == "p" || seg == "g" {
			t.sub_kind = seg
			if id, ok := next_path_segment(&rest); ok {
				t.sub_id = id
			}
			seg, has_seg = next_path_segment(&rest)
			continue
		}
		if seg == "settings" {
			t.is_settings = true
			seg, has_seg = next_path_segment(&rest)
			continue
		}
		if seg == "-" {
			t.piece = strings.trim(rest, "/")
			return
		}
		return
	}
}

parse_route_target :: proc(entry: string) -> Route_Target {
	t := Route_Target{route_kind = classify_route(entry)}
	if len(entry) == 0 do return t

	before_hash := entry
	if hi := strings.index_byte(before_hash, '#'); hi >= 0 {
		before_hash = before_hash[:hi]
	}
	path := before_hash
	query := ""
	if qi := strings.index_byte(before_hash, '?'); qi >= 0 {
		path = before_hash[:qi]
		query = before_hash[qi + 1:]
	}

	// Parse query keys (`app`, `view`, `modal`).
	qrest := query
	for len(qrest) > 0 {
		part: string
		if amp := strings.index_byte(qrest, '&'); amp >= 0 {
			part = qrest[:amp]
			qrest = qrest[amp + 1:]
		} else {
			part = qrest
			qrest = ""
		}
		if eq := strings.index_byte(part, '='); eq > 0 {
			k := part[:eq]
			v := part[eq + 1:]
			switch k {
			case "app":   t.app = v
			case "view":  t.view = v
			case "modal": t.modal = v
			}
		}
	}

	rest := path
	seg0, ok0 := next_path_segment(&rest)
	if !ok0 do return t

	if seg0 == "-" {
		t.piece = strings.trim(rest, "/")
		return t
	}
	if seg0 == "at" {
		seg1, ok1 := next_path_segment(&rest)
		if !ok1 || seg1 != "w" do return t
		ws, ok_ws := next_path_segment(&rest)
		if !ok_ws || is_reserved_route_segment(ws) do return t
		t.workspace = ws
		if nxt, ok_n := next_path_segment(&rest); ok_n {
			parse_target_suffix(&t, nxt, rest)
		}
		return t
	}
	if seg0 == "w" {
		last_ws := ""
		for {
			seg, ok := next_path_segment(&rest)
			if !ok do break
			if is_reserved_route_segment(seg) {
				t.workspace = last_ws
				if len(last_ws) > 0 {
					parse_target_suffix(&t, seg, rest)
				}
				return t
			}
			last_ws = seg
		}
		t.workspace = last_ws
	}
	return t
}

@(private)
coding_app_compatible :: proc(a, b: string) -> bool {
	if a == b do return true
	a_default := len(a) == 0 || a == "pi.coding.app"
	b_default := len(b) == 0 || b == "pi.coding.app"
	return a_default && b_default
}

// Semantic target comparison: treats `/at/w/<id>` and its Classic-expanded `/w/<root>/…/<id>`
// as the same target while keeping distinct pieces (such as `~entry/<n>` vs session home) separate.
routes_same_target :: proc(a, b: string) -> bool {
	if a == b do return true
	if len(a) == 0 || len(b) == 0 do return false

	ta := parse_route_target(a)
	tb := parse_route_target(b)
	if ta.route_kind != tb.route_kind do return false
	if ta.modal != tb.modal do return false
	if ta.is_settings != tb.is_settings do return false
	if ta.sub_kind != tb.sub_kind || ta.sub_id != tb.sub_id do return false
	if ta.view != tb.view do return false

	switch ta.route_kind {
	case .Coding_Session:
		if len(ta.workspace) == 0 || len(tb.workspace) == 0 do return false
		return ta.workspace == tb.workspace && ta.piece == tb.piece && coding_app_compatible(ta.app, tb.app)
	case .Start_Project:
		if len(ta.workspace) == 0 || len(tb.workspace) == 0 || len(ta.piece) == 0 do return false
		return ta.workspace == tb.workspace && ta.piece == tb.piece && coding_app_compatible(ta.app, tb.app)
	case .Settings_Center:
		if !ta.is_settings || !tb.is_settings || len(ta.workspace) == 0 || len(tb.workspace) == 0 do return false
		return ta.workspace == tb.workspace && ta.piece == tb.piece
	case .Inbox:
		return ta.piece == tb.piece && coding_app_compatible(ta.app, tb.app)
	case .Home_Launcher, .Plugins_Page:
		return ta.app == tb.app && ta.piece == tb.piece
	case .Account_Modal:
		base_a := route_without_account_modal(a, context.temp_allocator)
		base_b := route_without_account_modal(b, context.temp_allocator)
		return routes_same_target(base_a, base_b)
	case .Fallback_Classic:
		return false
	}
	return false
}

Coding_Route_Target_Kind :: enum u8 {
	None,
	Root_New_Session,
	Project_Workspace,
	Session,
	Unresolved_Id,
}

Coding_Route_Target :: struct {
	kind: Coding_Route_Target_Kind,
	id:   string,
}

store_is_known_project :: proc(s: ^Stream_Store, id: string) -> bool {
	if len(id) == 0 do return false
	for p in s.projects {
		if len(p.id) > 0 && p.id == id do return true
	}
	return false
}

store_is_known_session :: proc(s: ^Stream_Store, id: string) -> bool {
	if len(id) == 0 do return false
	for row in s.sessions {
		if len(row.id) > 0 && row.id == id do return true
	}
	return false
}

// Returns the underlying page route and classification when the Account modal overlays a page,
// or the current route directly otherwise.
effective_base_route :: proc(s: ^Stream_Store, allocator := context.temp_allocator) -> (route: string, kind: Route_Kind) {
	if s == nil do return "", .Coding_Session
	if s.route_kind == .Account_Modal {
		base := route_without_account_modal(s.route, allocator)
		return base, classify_route(base)
	}
	return s.route, s.route_kind
}

// Page drawn (and subscribed) underneath the Settings and Account overlays, or the current page when no
// overlay is open. Closing Settings lands here too; without a recorded origin that is the open session or Home.
overlay_page_route :: proc(s: ^Stream_Store, allocator := context.temp_allocator) -> (route: string, kind: Route_Kind) {
	route, kind = effective_base_route(s, allocator)
	if s == nil || kind != .Settings_Center do return
	if len(s.settings_return_route) > 0 {
		route = s.settings_return_route
	} else if len(s.active_session_id) > 0 {
		route = route_session(s.active_session_id, allocator)
	} else {
		route = route_home(allocator)
	}
	return route, classify_route(route)
}

// Single source of truth for Coding route targets (H5).
// Draft key, send target, and `transcript.entries` subscription all derive from this.
resolve_coding_route_target_for :: proc(s: ^Stream_Store, route: string, kind: Route_Kind) -> Coding_Route_Target {
	if s == nil || kind != .Coding_Session {
		return {kind = .None}
	}
	route_ws := extract_coding_route_session_id(route, s.root_workspace)
	if len(route_ws) > 0 {
		if store_is_known_session(s, route_ws) {
			return {kind = .Session, id = route_ws}
		}
		if store_is_known_project(s, route_ws) {
			return {kind = .Project_Workspace, id = route_ws}
		}
		if s.topics[.Sessions_List].status == .Ready {
			// List is ready and route_ws is not a known project: treat as session and let subscription decide access.
			return {kind = .Session, id = route_ws}
		}
		if len(s.active_session_id) > 0 && s.active_session_id == route_ws {
			// J1: Already opened as a session (e.g. shared session absent from sessions.list):
			// keep treating it as a session across list errors and silent reconnects unless list confirms it is a project.
			return {kind = .Session, id = route_ws}
		}
		return {kind = .Unresolved_Id, id = route_ws}
	}
	if len(s.active_session_id) > 0 {
		return {kind = .Session, id = s.active_session_id}
	}
	return {kind = .Root_New_Session}
}

resolve_coding_route_target :: proc(s: ^Stream_Store) -> Coding_Route_Target {
	if s == nil do return {kind = .None}
	return resolve_coding_route_target_for(s, s.route, s.route_kind)
}

match_session_from_route :: proc(s: ^Stream_Store) -> string {
	if len(s.route) == 0 {
		return ""
	}
	target := parse_route_target(s.route)
	if target.route_kind != .Coding_Session || target.is_settings || len(target.workspace) == 0 || len(target.sub_kind) > 0 {
		return ""
	}
	for row in s.sessions {
		if len(row.id) > 0 && row.id == target.workspace {
			return row.id
		}
	}
	return ""
}

// ============================================================================
// Data Plane Parsing (`pi_odin_view_transport_recv`)
// ============================================================================

is_compatible_hello :: proc(v: int, p4: string) -> bool {
	return v == PROTOCOL_VERSION && (strings.has_prefix(p4, REQUIRED_P4_PREFIX) || strings.has_prefix(p4, COMPAT_P4_PREFIX))
}

parse_stream_frame :: proc(s: ^Stream_Store, payload: []u8, is_text: bool) -> Stream_Event {
	ev := Stream_Event{kind = .None}
	if !is_text || len(payload) == 0 {
		return ev
	}

	val, err := json.parse(payload)
	if err != .None {
		s.bad_stream_json_count += 1
		ev.kind = .Invalid_JSON
		return ev
	}
	defer json.destroy_value(val)

	obj, ok := val.(json.Object)
	if !ok {
		return ev
	}

	kind := get_str(obj, "kind")
	switch kind {
	case "hello":
		s.hello_received = true
		s.protocol_v = get_int(obj, "v")
		replace_str(&s.p4_version, get_str(obj, "p4"))
		replace_str(&s.pi_name, get_str(obj, "piName"))
		replace_str(&s.root_workspace, get_str(obj, "rootWorkspace"))
		replace_str(&s.user_name, get_str(obj, "userName"))

		if is_compatible_hello(s.protocol_v, s.p4_version) {
			s.hello_valid = true
			free_str(&s.fallback_reason)
			ev.kind = .Hello_OK
		} else {
			s.hello_valid = false
			reason := fmt.tprintf("incompatible stream protocol (v=%d, p4=%s)", s.protocol_v, s.p4_version)
			replace_str(&s.fallback_reason, reason)
			ev.kind = .Hello_Incompatible
			ev.reason = s.fallback_reason
		}

	case "snap":
		ev.is_snapshot = true
		topic := get_str(obj, "topic")
		tk, valid_topic := topic_kind_from_name(topic)
		if !valid_topic {
			return ev
		}
		sub_id := get_str(obj, "subId")
		if len(sub_id) == 0 || len(s.topics[tk].sub_id) == 0 || sub_id != s.topics[tk].sub_id {
			return ev
		}
		data_v, has_data := obj["data"]
		if !has_data {
			return ev
		}
		data_obj, is_obj := data_v.(json.Object)
		if !is_obj {
			return ev
		}
		ev.topic = tk
		ev.sub_id = strings.clone(sub_id, context.temp_allocator)
		switch tk {
		case .Sessions_List:
			apply_sessions_snap(s, data_obj)
			ev.kind = .Sessions_Updated
		case .Transcript_Entries:
			apply_transcript_snap(s, data_obj)
			ev.kind = .Transcript_Updated
		case .Inbox_List:
			apply_inbox_snap(s, data_obj)
			ev.kind = .Inbox_Updated
		case .Files_Tree:
			apply_files_snap(s, data_obj)
			ev.kind = .Files_Updated
		case .Git_Status:
			apply_git_status_snap(s, data_obj)
			ev.kind = .Git_Updated
		case .Terminals_List:
			apply_terminals_snap(s, data_obj)
			ev.kind = .Terminals_Updated
		case .Session_Info:
			apply_session_info_snap(s, data_obj)
			ev.kind = .Session_Info_Updated
		case .Home_Overview:
			apply_home_snap(s, data_obj)
			ev.kind = .Home_Updated
		case .Settings_Overview:
			apply_settings_snap(s, data_obj)
			ev.kind = .Settings_Updated
		case .Preferences:
			apply_preferences_snap(s, data_obj)
			ev.kind = .Preferences_Updated
		case .Models_List:
			apply_models_snap(s, data_obj)
			ev.kind = .Models_Updated
		case .Session_Dock:
			apply_session_dock_snap(s, data_obj)
			ev.kind = .Dock_Updated
		}
		s.topics[tk].status = .Ready
		s.topics[tk].has_snap = true
		free_str(&s.topics[tk].error_code)
		free_str(&s.topics[tk].error_message)

	case "ops":
		sub_id := get_str(obj, "subId")
		tk, matched := store_find_topic_by_sub_id(s, sub_id)
		if !matched {
			return ev
		}
		ops_v, has_ops := obj["ops"]
		if !has_ops {
			return ev
		}
		ops_arr, is_arr := ops_v.(json.Array)
		if !is_arr {
			return ev
		}
		ev.topic = tk
		ev.sub_id = strings.clone(sub_id, context.temp_allocator)
		ev.kind = apply_ops(s, tk, ops_arr)

	case "result":
		call_id := get_str(obj, "callId")
		call_kind, call_decision, _, call_is_new, call_target_id, call_send_seq, call_file_path, call_item, call_hidden := pop_pending_call(s, call_id)
		ev.kind = .Call_Result
		ev.call_id = strings.clone(call_id, context.temp_allocator)
		ev.call_kind = call_kind
		ev.call_decision = call_decision
		ev.call_file_path = call_file_path
		ev.call_target_is_new = call_is_new
		ev.call_target_id = call_target_id
		ev.call_send_seq = call_send_seq
		ev.call_item = call_item
		ev.call_hidden = call_hidden
		if data_v, has_data := obj["data"]; has_data {
			if data_obj, is_obj := data_v.(json.Object); is_obj {
				#partial switch call_kind {
				case .Create_Session:
					cid := get_str(data_obj, "id")
					croute := get_str(data_obj, "route")
					if len(cid) > 0 {
						ev.kind = .Session_Created
						ev.created_id = strings.clone(cid, context.temp_allocator)
						ev.created_route = strings.clone(croute, context.temp_allocator)
					}
				case .Files_Read:
					// K4: Only accept a `files.read` reply if it matches the currently requested `(session, path)`.
					if len(call_target_id) > 0 && len(call_file_path) > 0 &&
					   (call_target_id != s.open_file_req_session || call_file_path != s.open_file_req_path) {
						return Stream_Event{kind = .None}
					}
					new_path := get_str(data_obj, "path")
					new_content := get_str(data_obj, "content")
					new_lang := get_str(data_obj, "language")
					new_binary := get_bool(data_obj, "binary")
					new_too_large := get_bool(data_obj, "tooLarge")
					new_truncated := get_bool(data_obj, "truncated")
					new_size := get_int(data_obj, "size")
					changed := s.open_file_status != .Ready ||
						s.open_file_session != call_target_id ||
						s.open_file_path != new_path ||
						s.open_file_content != new_content ||
						s.open_file_binary != new_binary ||
						s.open_file_too_large != new_too_large ||
						s.open_file_truncated != new_truncated ||
						s.open_file_size != new_size
					replace_str(&s.open_file_session, call_target_id)
					replace_str(&s.open_file_path, new_path)
					replace_str(&s.open_file_content, new_content)
					replace_str(&s.open_file_language, new_lang)
					s.open_file_binary = new_binary
					s.open_file_too_large = new_too_large
					s.open_file_truncated = new_truncated
					s.open_file_size = new_size
					s.open_file_status = .Ready
					free_str(&s.open_file_error)
					if changed {
						s.open_file_rev += 1
					}
					ev.kind = .File_Content_Loaded
				case .Files_List:
					ev.call_list_path = strings.clone(get_str(data_obj, "path"), context.temp_allocator)
					if _, has_total := data_obj["total"]; has_total {
						ev.call_list_has_total = true
						ev.call_list_total = get_int(data_obj, "total")
					}
					if env_v, has_e := data_obj["entries"]; has_e {
						if arr, is_arr := env_v.(json.Array); is_arr && len(arr) > 0 {
							items := make([dynamic]File_Entry, 0, len(arr), context.temp_allocator)
							for item in arr {
								if eo, is_o := item.(json.Object); is_o {
									append(&items, File_Entry{
										name = strings.clone(get_str(eo, "name"), context.temp_allocator),
										path = strings.clone(get_str(eo, "path"), context.temp_allocator),
										kind = strings.clone(get_str(eo, "kind"), context.temp_allocator),
										size = get_int(eo, "size"),
										link = get_bool(eo, "link"),
									})
								}
							}
							ev.call_list_entries = items[:]
						}
					}
				case .Files_Info:
					ev.call_info_path = strings.clone(get_str(data_obj, "path"), context.temp_allocator)
					ev.call_info_kind = strings.clone(get_str(data_obj, "kind"), context.temp_allocator)
					ev.call_info_size = get_int(data_obj, "size")
				case .Git_Patch:
					ev.call_patch_text = strings.clone(get_str(data_obj, "text"), context.temp_allocator)
					ev.call_patch_cut = get_bool(data_obj, "cut")
				case .Settings_Toggle_Plugin:
					if _, has_pa := data_obj["pendingApply"]; has_pa {
						s.settings_pending_apply = get_int(data_obj, "pendingApply")
					}
				case .Settings_Apply_Plugins:
					ev.call_restart_needed = get_bool(data_obj, "restartNeeded")
					s.settings_pending_apply = 0
					for &p in s.settings_plugins do p.pending = false
				case .Transcript_Withdraw:
					if wr := get_str(data_obj, "result"); len(wr) > 0 {
						ev.call_withdraw_result = strings.clone(wr, context.temp_allocator)
					}
					if wt := get_str(data_obj, "text"); len(wt) > 0 {
						ev.call_text = strings.clone(wt, context.temp_allocator)
					}
				case .Stop_Run:
					if rv, has_r := data_obj["returned"]; has_r {
						if arr, is_arr := rv.(json.Array); is_arr && len(arr) > 0 {
							ret := make([dynamic]string, 0, len(arr), context.temp_allocator)
							for item in arr {
								if sv, is_s := item.(json.String); is_s && len(sv) > 0 {
									append(&ret, strings.clone(string(sv), context.temp_allocator))
								}
							}
							ev.call_returned = ret[:]
						}
					}
					if se := get_str(data_obj, "stopError"); len(se) > 0 {
						ev.call_stop_error = strings.clone(se, context.temp_allocator)
					}
				case .Files_Search:
					if fv, has_f := data_obj["files"]; has_f {
						if arr, is_arr := fv.(json.Array); is_arr && len(arr) > 0 {
							items := make([dynamic]File_Search_Item, 0, len(arr), context.temp_allocator)
							for item in arr {
								if io, is_io := item.(json.Object); is_io {
									lbl := get_str(io, "label")
									mach := get_str(io, "machine")
									pth := get_str(io, "path")
									if len(lbl) == 0 || len(mach) == 0 || len(pth) == 0 do continue
									append(&items, File_Search_Item{
										label   = strings.clone(lbl, context.temp_allocator),
										machine = strings.clone(mach, context.temp_allocator),
										path    = strings.clone(pth, context.temp_allocator),
										is_dir  = get_str(io, "kind") == "directory",
									})
								}
							}
							ev.call_search_files = items[:]
						}
					}
					ev.call_search_partial = get_bool(data_obj, "partial")
				case .Session_Set_Model, .Session_Compact, .Sessions_Rename:
					// Q2: Result only confirms server acceptance; store updates wait for topic pushes.
				}
			}
		}

	case "error":
		call_id := get_str(obj, "callId")
		sub_id := get_str(obj, "subId")
		code := get_str(obj, "code")
		message := get_str(obj, "message")
		if len(sub_id) > 0 {
			tk, matched := store_find_topic_by_sub_id(s, sub_id)
			if !matched {
				// Ignore errors belonging to stale/already-unsubscribed subIds.
				return ev
			}
			// Keep existing topic data intact on subscription error; mark topic Failed and clear current sub_id.
			free_str(&s.topics[tk].sub_id)
			s.topics[tk].status = .Failed
			replace_str(&s.topics[tk].error_code, code)
			replace_str(&s.topics[tk].error_message, len(message) > 0 ? message : code)
			err_str := fmt.tprintf("%s: %s", code, message)
			replace_str(&s.last_error, err_str)
			ev.kind = .Sub_Error
			ev.topic = tk
			ev.sub_id = strings.clone(sub_id, context.temp_allocator)
			ev.error_code = strings.clone(code, context.temp_allocator)
			ev.error_message = strings.clone(message, context.temp_allocator)
			return ev
		}
		call_kind, call_decision, call_text, call_is_new, call_target_id, call_send_seq, call_file_path, call_item, call_hidden := pop_pending_call(s, call_id)
		if call_kind == .Files_Read {
			if len(call_target_id) > 0 && len(call_file_path) > 0 &&
			   (call_target_id != s.open_file_req_session || call_file_path != s.open_file_req_path) {
				// Stale `files.read` error for an old session/path: ignore.
				return Stream_Event{kind = .None}
			}
			s.open_file_status = .Failed
			replace_str(&s.open_file_error, len(message) > 0 ? message : code)
		}
		if !(call_kind == .Files_Search && code == "cancelled") {
			err_str := fmt.tprintf("%s: %s", code, message)
			replace_str(&s.last_error, err_str)
		}
		ev.kind = .Call_Error
		ev.sub_id = strings.clone(sub_id, context.temp_allocator)
		ev.call_id = strings.clone(call_id, context.temp_allocator)
		ev.call_kind = call_kind
		ev.call_decision = call_decision
		ev.call_text = call_text
		ev.call_file_path = call_file_path
		ev.call_target_is_new = call_is_new
		ev.call_target_id = call_target_id
		ev.call_send_seq = call_send_seq
		ev.call_item = call_item
		ev.call_hidden = call_hidden
		ev.error_code = strings.clone(code, context.temp_allocator)
		ev.error_message = strings.clone(message, context.temp_allocator)
	}

	return ev
}

// ============================================================================
// Snapshot Appliers (Phase 1-3)
// ============================================================================

@(private)
apply_sessions_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_projects(s)
	clear_sessions(s)

	if pv, has_p := data["projects"]; has_p {
		if arr, is_arr := pv.(json.Array); is_arr {
			for item in arr {
				if po, is_o := item.(json.Object); is_o {
					append(&s.projects, parse_project_obj(po))
				}
			}
		}
	}

	if rv, has_r := data["rows"]; has_r {
		if arr, is_arr := rv.(json.Array); is_arr {
			for item in arr {
				if ro, is_o := item.(json.Object); is_o {
					append(&s.sessions, parse_session_obj(ro))
				}
			}
		}
	}
}

@(private)
parse_transcript_usage_obj :: proc(uo: json.Object) -> Transcript_Usage {
	u: Transcript_Usage
	if ctv, has_ct := uo["contextTokens"]; has_ct {
		#partial switch n in ctv {
		case json.Integer:
			u.has_context_tokens = true
			u.context_tokens = max(0, int(n))
		case json.Float:
			u.has_context_tokens = true
			u.context_tokens = max(0, int(n))
		}
	}
	if chv, has_ch := uo["cacheHitRate"]; has_ch {
		#partial switch n in chv {
		case json.Float:
			u.has_cache_hit_rate = true
			u.cache_hit_rate = clamp(f64(n), 0.0, 1.0)
		case json.Integer:
			u.has_cache_hit_rate = true
			u.cache_hit_rate = clamp(f64(n), 0.0, 1.0)
		}
	}
	if cv, has_c := uo["costUsd"]; has_c {
		#partial switch n in cv {
		case json.Float:
			u.cost_usd = max(0.0, f64(n))
		case json.Integer:
			u.cost_usd = max(0.0, f64(n))
		}
	}
	return u
}

@(private)
apply_transcript_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_transcript(s)
	clear_transcript_queue(s)
	clear_transcript_run_error(s)
	s.transcript_has_usage = false
	s.transcript_usage = {}
	replace_str(&s.transcript_session, get_str(data, "session"))
	replace_str(&s.transcript_conv, get_str(data, "conversation"))
	s.transcript_run = parse_run_state(get_str(data, "run"))
	apply_run_error_field(s, data)
	if uv, has_u := data["usage"]; has_u {
		if uo, is_o := uv.(json.Object); is_o {
			s.transcript_has_usage = true
			s.transcript_usage = parse_transcript_usage_obj(uo)
		}
	}

	if ev, has_e := data["entries"]; has_e {
		if arr, is_arr := ev.(json.Array); is_arr {
			for item in arr {
				if eo, is_o := item.(json.Object); is_o {
					entry := parse_entry_obj(eo)
					s.next_entry_version += 1
					entry.content_version = s.next_entry_version
					entry.thinking_version = s.next_entry_version
					append(&s.transcript_entries, entry)
				}
			}
		}
	}
	if qv, has_q := data["queue"]; has_q {
		if arr, is_arr := qv.(json.Array); is_arr {
			for item in arr {
				if qo, is_o := item.(json.Object); is_o {
					append(&s.transcript_queue, parse_queued_input_obj(qo))
				}
			}
		}
	}
}

@(private)
apply_inbox_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_inbox(s)
	if wv, has_w := data["waiting"]; has_w {
		if arr, is_arr := wv.(json.Array); is_arr {
			for item in arr {
				if io, is_o := item.(json.Object); is_o {
					append(&s.inbox_waiting, parse_inbox_obj(io))
				}
			}
		}
	}
	if hv, has_h := data["history"]; has_h {
		clear_inbox_history(s)
		if arr, is_arr := hv.(json.Array); is_arr {
			for item in arr {
				if ho, is_o := item.(json.Object); is_o {
					append(&s.inbox_history, parse_inbox_history_obj(ho))
				}
			}
		}
	}
	if _, has_u := data["unreadCount"]; has_u {
		s.inbox_unread_count = get_int(data, "unreadCount")
	} else {
		s.inbox_unread_count = len(s.inbox_waiting)
	}
}

@(private)
apply_files_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_files_entries(s)
	sess := get_str(data, "session")
	if len(sess) > 0 {
		replace_str(&s.files_session, sess)
	}
	meta_sess := len(sess) > 0 ? sess : (len(s.files_session) > 0 ? s.files_session : s.active_session_id)
	if len(meta_sess) > 0 && len(s.files_meta_session) > 0 && s.files_meta_session != meta_sess {
		clear_files_meta(s)
	}
	if len(meta_sess) > 0 {
		replace_str(&s.files_meta_session, meta_sess)
	}
	path := get_str(data, "path")
	replace_str(&s.files_path, path)
	// L5: Working directory can ONLY be captured from a root subscription (no explicit `path` param).
	if !s.files_sub_has_path && len(path) > 0 {
		replace_str(&s.files_root_path, path)
		root_sess := len(s.files_session) > 0 ? s.files_session : s.active_session_id
		replace_str(&s.files_root_session, root_sess)
	}
	s.files_state = parse_files_read_state(get_str(data, "state"))
	replace_str(&s.files_error, get_str(data, "error"))
	if _, has_total := data["total"]; has_total {
		s.files_has_total = true
		s.files_total = get_int(data, "total")
	} else {
		s.files_has_total = false
		s.files_total = 0
	}
	// S7-B B2: Missing `home` or `access` means not yet read; retain previous values for the same session.
	if hv := get_str(data, "home"); len(hv) > 0 {
		replace_str(&s.files_home, hv)
	}
	if acc_str := get_str(data, "access"); len(acc_str) > 0 {
		acc := parse_files_access_kind(acc_str)
		if acc != .Unknown {
			s.files_access = acc
			clear_files_reach(s)
			if acc == .Read {
				if rv, has_r := data["reach"]; has_r {
					if arr, is_arr := rv.(json.Array); is_arr {
						for item in arr {
							if sv, is_s := item.(json.String); is_s && len(sv) > 0 {
								append(&s.files_reach, strings.clone(string(sv)))
							}
						}
					}
				}
			}
		}
	} else if rv, has_r := data["reach"]; has_r {
		// Backward compatibility: older server sending `reach` without `access`.
		s.files_access = .Read
		clear_files_reach(s)
		if arr, is_arr := rv.(json.Array); is_arr {
			for item in arr {
				if sv, is_s := item.(json.String); is_s && len(sv) > 0 {
					append(&s.files_reach, strings.clone(string(sv)))
				}
			}
		}
	}
	if ev, has_e := data["entries"]; has_e {
		if arr, is_arr := ev.(json.Array); is_arr {
			for item in arr {
				if eo, is_o := item.(json.Object); is_o {
					append(&s.files_entries, File_Entry{
						name = strings.clone(get_str(eo, "name")),
						path = strings.clone(get_str(eo, "path")),
						kind = strings.clone(get_str(eo, "kind")),
						size = get_int(eo, "size"),
						link = get_bool(eo, "link"),
					})
				}
			}
		}
	}
	s.files_snap_rev += 1
}

@(private)
apply_git_status_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_git_changed(s)
	// S7-B B8: Strictly monotonic Odin read counter (server `rev` resets on resubscribe).
	s.git_read_seq += 1
	s.git_server_rev = get_int(data, "rev")
	if sess := get_str(data, "session"); len(sess) > 0 {
		replace_str(&s.git_status_session, sess)
	}
	s.git_status_state = parse_git_read_state(get_str(data, "state"))
	s.git_status_reason = parse_git_unavailable_reason(get_str(data, "reason"))
	replace_str(&s.git_status_error, get_str(data, "error"))
	if sc := get_str(data, "scope"); len(sc) > 0 {
		s.git_actual_scope = parse_git_scope(sc)
		s.git_has_actual_scope = s.git_actual_scope != .Auto
	} else {
		s.git_actual_scope = .Auto
		s.git_has_actual_scope = false
	}
	replace_str(&s.git_actual_commit, get_str(data, "commit"))
	replace_str(&s.git_machine, get_str(data, "machine"))
	replace_str(&s.git_root, get_str(data, "root"))
	s.git_has_range = false
	free_str(&s.git_range_from)
	free_str(&s.git_range_to)
	if rv, has_r := data["range"]; has_r {
		if ro, is_o := rv.(json.Object); is_o {
			rf := get_str(ro, "from")
			rt := get_str(ro, "to")
			if len(rf) > 0 && len(rt) > 0 {
				s.git_has_range = true
				replace_str(&s.git_range_from, rf)
				replace_str(&s.git_range_to, rt)
			}
		}
	}
	s.git_commits_cut = get_bool(data, "commitsCut")
	s.git_status_cut = get_bool(data, "cut")
	replace_str(&s.git_branch, get_str(data, "branch"))
	replace_str(&s.git_base_branch, get_str(data, "baseBranch"))
	if cv, has_c := data["commits"]; has_c {
		if arr, is_arr := cv.(json.Array); is_arr {
			for item in arr {
				if co, is_o := item.(json.Object); is_o {
					append(&s.git_commits, Git_Commit{
						id     = strings.clone(get_str(co, "id")),
						short  = strings.clone(get_str(co, "short")),
						title  = strings.clone(get_str(co, "title")),
						author = strings.clone(get_str(co, "author")),
						at_ms  = get_i64(co, "at"),
					})
				}
			}
		}
	}
	if fv, has_f := data["changedFiles"]; has_f {
		if arr, is_arr := fv.(json.Array); is_arr {
			for item in arr {
				if fo, is_o := item.(json.Object); is_o {
					append(&s.git_changed_files, Git_Changed_File{
						path      = strings.clone(get_str(fo, "path")),
						previous  = strings.clone(get_str(fo, "previous")),
						status    = strings.clone(get_str(fo, "status")),
						additions = get_int(fo, "additions"),
						deletions = get_int(fo, "deletions"),
						binary    = get_bool(fo, "binary"),
					})
				}
			}
		}
	}
	if flv, has_fl := data["folders"]; has_fl {
		if arr, is_arr := flv.(json.Array); is_arr {
			for item in arr {
				if flo, is_o := item.(json.Object); is_o {
					append(&s.git_changed_folders, Git_Changed_Folder{
						path  = strings.clone(get_str(flo, "path")),
						files = get_int(flo, "files"),
					})
				}
			}
		}
	}
}

@(private)
apply_terminals_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_terminals(s)
	if sess := get_str(data, "session"); len(sess) > 0 {
		replace_str(&s.terminals_session, sess)
	}
	s.terminals_state = parse_terminals_read_state(get_str(data, "state"))
	if rv, has_r := data["rows"]; has_r {
		if arr, is_arr := rv.(json.Array); is_arr {
			for item in arr {
				if ro, is_o := item.(json.Object); is_o {
					append(&s.terminals, Terminal_Row{
						id      = strings.clone(get_str(ro, "id")),
						title   = strings.clone(get_str(ro, "title")),
						running = get_bool(ro, "running"),
					})
				}
			}
		}
	}
}

@(private)
apply_session_info_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_session_info(s)
	replace_str(&s.session_info.session, get_str(data, "session"))
	s.session_info.state = parse_session_info_read_state(get_str(data, "state"))
	replace_str(&s.session_info.prompt, get_str(data, "prompt"))
	s.session_info.prompt_rev += 1
	if ov, has_o := data["overview"]; has_o {
		if oo, is_o := ov.(json.Object); is_o {
			replace_str(&s.session_info.overview.model, get_str(oo, "model"))
			replace_str(&s.session_info.overview.thinking, get_str(oo, "thinking"))
			s.session_info.overview.tokens_used = get_int(oo, "tokensUsed")
			s.session_info.overview.tokens_limit = get_int(oo, "tokensLimit")
			if ctv, has_ct := oo["contextTokens"]; has_ct {
				#partial switch n in ctv {
				case json.Integer:
					s.session_info.overview.has_context_tokens = true
					s.session_info.overview.context_tokens = int(n)
				case json.Float:
					s.session_info.overview.has_context_tokens = true
					s.session_info.overview.context_tokens = int(n)
				}
			}
			replace_str(&s.session_info.overview.billing, get_str(oo, "billing"))
			s.session_info.overview.cost_usd = get_f64(oo, "costUsd")
			replace_str(&s.session_info.overview.working_dir, get_str(oo, "workingDir"))
			replace_str(&s.session_info.overview.branch, get_str(oo, "branch"))
		}
	}
	if tv, has_t := data["trace"]; has_t {
		if arr, is_arr := tv.(json.Array); is_arr {
			for item in arr {
				if to, is_o := item.(json.Object); is_o {
					append(&s.session_info.trace, Session_Trace_Step{
						id     = strings.clone(get_str(to, "id")),
						step   = strings.clone(get_str(to, "step")),
						ms     = get_int(to, "ms"),
						status = strings.clone(get_str(to, "status")),
					})
				}
			}
		}
	}
	if tkv, has_tk := data["tasks"]; has_tk {
		if arr, is_arr := tkv.(json.Array); is_arr {
			for item in arr {
				if tko, is_o := item.(json.Object); is_o {
					append(&s.session_info.tasks, Session_Task_Item{
						id     = strings.clone(get_str(tko, "id")),
						title  = strings.clone(get_str(tko, "title")),
						status = strings.clone(get_str(tko, "status")),
					})
				}
			}
		}
	}
}

@(private)
apply_home_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_home(s)
	replace_str(&s.home_pi_name, get_str(data, "piName"))
	s.home_things_state = parse_home_things_state(get_str(data, "globalThingsState"))
	if av, has_a := data["apps"]; has_a {
		if arr, is_arr := av.(json.Array); is_arr {
			for item in arr {
				if ao, is_o := item.(json.Object); is_o {
					append(&s.home_apps, Home_App_Card{
						id          = strings.clone(get_str(ao, "id")),
						title       = strings.clone(get_str(ao, "title")),
						description = strings.clone(get_str(ao, "description")),
						route       = strings.clone(get_str(ao, "route")),
					})
				}
			}
		}
	}
	if gv, has_g := data["globalThings"]; has_g {
		if arr, is_arr := gv.(json.Array); is_arr {
			for item in arr {
				if go_obj, is_o := item.(json.Object); is_o {
					append(&s.home_things, Home_Thing_Tile{
						id     = strings.clone(get_str(go_obj, "id")),
						kind   = strings.clone(get_str(go_obj, "kind")),
						title  = strings.clone(get_str(go_obj, "title")),
						status = strings.clone(get_str(go_obj, "status")),
					})
				}
			}
		}
	}
}

@(private)
apply_settings_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_settings(s)
	s.settings_plugins_count = get_int(data, "pluginsCount")
	s.settings_pending_apply = get_int(data, "pendingApply")

	if tv, has_t := data["things"]; has_t {
		if arr, is_arr := tv.(json.Array); is_arr {
			for item in arr {
				if to, is_o := item.(json.Object); is_o {
					append(&s.settings_things, Settings_Thing_Item{
						id      = strings.clone(get_str(to, "id")),
						kind    = strings.clone(get_str(to, "kind")),
						title   = strings.clone(get_str(to, "title")),
						enabled = get_bool(to, "enabled"),
					})
				}
			}
		}
	}
	s.settings_has_plugins = false
	s.settings_has_providers = false
	if pv, has_p := data["plugins"]; has_p {
		if arr, is_arr := pv.(json.Array); is_arr {
			s.settings_has_plugins = true
			for item in arr {
				if po, is_o := item.(json.Object); is_o {
					err_text := ""
					if ev, has_e := po["errors"]; has_e {
						switch val in ev {
						case json.String:
							err_text = strings.clone(string(val))
						case json.Array:
							eb: strings.Builder
							strings.builder_init(&eb, context.temp_allocator)
							first := true
							for eitem in val {
								if es, is_es := eitem.(json.String); is_es && len(es) > 0 {
									if !first do strings.write_byte(&eb, '\n')
									strings.write_string(&eb, string(es))
									first = false
								}
							}
							if len(strings.to_string(eb)) > 0 {
								err_text = strings.clone(strings.to_string(eb))
							}
						case json.Null, json.Integer, json.Float, json.Boolean, json.Object:
						}
					}
					append(&s.settings_plugins, Settings_Plugin_Item{
						id      = strings.clone(get_str(po, "id")),
						title   = strings.clone(get_str(po, "title")),
						source  = strings.clone(get_str(po, "source")),
						enabled = get_bool(po, "enabled"),
						pending = get_bool(po, "pending"),
						state   = strings.clone(get_str(po, "state")),
						locked  = get_bool(po, "locked"),
						errors  = err_text,
					})
				}
			}
		}
	}
	if prv, has_pr := data["providers"]; has_pr {
		if arr, is_arr := prv.(json.Array); is_arr {
			s.settings_has_providers = true
			for item in arr {
				if pro, is_o := item.(json.Object); is_o {
					append(&s.settings_providers, Settings_Provider_Item{
						id           = strings.clone(get_str(pro, "id")),
						name         = strings.clone(get_str(pro, "name")),
						connected    = get_bool(pro, "connected"),
						status       = parse_provider_status(get_str(pro, "status")),
						models_count = get_int(pro, "modelsCount"),
					})
				}
			}
		}
	}
}

@(private)
apply_preferences_snap :: proc(s: ^Stream_Store, data: json.Object) {
	s.pref_language_known = true
	if lv, has_l := data["language"]; has_l {
		if ls, is_s := lv.(json.String); is_s && len(ls) > 0 {
			replace_str(&s.pref_language, string(ls))
			return
		}
	}
	free_str(&s.pref_language)
}

@(private)
apply_models_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_models_data(s)
	if sess := get_str(data, "session"); len(sess) > 0 {
		replace_str(&s.models_session, sess)
	}
	s.models_state = parse_models_read_state(get_str(data, "state"))
	replace_str(&s.models_error, get_str(data, "error"))
	s.models_partial = get_bool(data, "partial")
	s.models_can_set = get_bool(data, "canSet")

	if cv, has_c := data["current"]; has_c {
		#partial switch v in cv {
		case json.Null:
			s.models_current_known = true
			s.models_has_current = false
		case json.Object:
			s.models_current_known = true
			s.models_has_current = true
			s.models_current = Selected_Model{
				provider = strings.clone(get_str(v, "provider")),
				model    = strings.clone(get_str(v, "model")),
				thinking = strings.clone(get_str(v, "thinking")),
				billing  = strings.clone(get_str(v, "billing")),
			}
		}
	}

	if pv, has_p := data["providers"]; has_p {
		if arr, is_arr := pv.(json.Array); is_arr {
			for item in arr {
				po, is_o := item.(json.Object)
				if !is_o do continue
				prow := Model_Provider_Row{
					provider      = strings.clone(get_str(po, "provider")),
					name          = strings.clone(get_str(po, "name")),
					provider_name = strings.clone(get_str(po, "providerName")),
				}
				if mv, has_m := po["models"]; has_m {
					if marr, is_marr := mv.(json.Array); is_marr {
						for mitem in marr {
							mo, is_mo := mitem.(json.Object)
							if !is_mo do continue
							append(&prow.models, Model_Row{
								model          = strings.clone(get_str(mo, "model")),
								name           = strings.clone(get_str(mo, "name")),
								reasoning      = get_bool(mo, "reasoning"),
								context_window = get_int(mo, "contextWindow"),
							})
						}
					}
				}
				append(&s.models_providers, prow)
			}
		}
	}
}

@(private)
apply_session_dock_snap :: proc(s: ^Stream_Store, data: json.Object) {
	prev_sess := strings.clone(s.session_dock.session, context.temp_allocator)
	clear_session_dock(s)
	sess := get_str(data, "session")
	if len(sess) > 0 {
		replace_str(&s.session_dock.session, sess)
	} else if len(prev_sess) > 0 {
		replace_str(&s.session_dock.session, prev_sess)
	}
	if sv, has_s := data["subagents"]; has_s {
		if so, is_o := sv.(json.Object); is_o {
			s.session_dock.has_subagents = true
			s.session_dock.subagents = Session_Dock_Subagents{
				total   = max(0, get_int(so, "total")),
				running = max(0, get_int(so, "running")),
				failed  = max(0, get_int(so, "failed")),
				name    = strings.clone(get_str(so, "name")),
			}
		}
	}
	if ev, has_e := data["elevations"]; has_e {
		#partial switch n in ev {
		case json.Integer:
			s.session_dock.has_elevations = true
			s.session_dock.elevations = max(0, int(n))
		case json.Float:
			s.session_dock.has_elevations = true
			s.session_dock.elevations = max(0, int(n))
		}
	}
}

@(private)
apply_ops :: proc(s: ^Stream_Store, tk: Topic_Kind, ops_arr: json.Array) -> Stream_Event_Kind {
	result := Stream_Event_Kind.None
	for item in ops_arr {
		op_obj, is_o := item.(json.Object)
		if !is_o do continue
		op := get_str(op_obj, "op")
		switch op {
		case "upsert_session":
			if tk != .Sessions_List do continue
			src := op_obj
			if nested, has_n := op_obj["row"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			} else if nested2, has_n2 := op_obj["session"]; has_n2 {
				if no2, ok := nested2.(json.Object); ok do src = no2
			}
			row := parse_session_obj(src)
			upsert_session_row(s, row)
			result = .Sessions_Updated

		case "remove_session":
			if tk != .Sessions_List do continue
			id := get_str(op_obj, "id")
			if len(id) == 0 do id = get_str(op_obj, "sessionId")
			if len(id) == 0 do id = get_str(op_obj, "session")
			remove_session_row(s, id)
			result = .Sessions_Updated

		case "upsert_project":
			if tk != .Sessions_List do continue
			src := op_obj
			if nested, has_n := op_obj["project"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			proj := parse_project_obj(src)
			upsert_project_info(s, proj)
			result = .Sessions_Updated

		case "remove_project":
			if tk != .Sessions_List do continue
			id := get_str(op_obj, "id")
			if len(id) == 0 do id = get_str(op_obj, "projectId")
			remove_project_info(s, id)
			result = .Sessions_Updated

		case "append_text":
			if tk != .Transcript_Entries do continue
			entry_id := get_str(op_obj, "entryId")
			if len(entry_id) == 0 do entry_id = get_str(op_obj, "id")
			delta := get_str(op_obj, "delta")
			append_entry_field(s, entry_id, delta, is_thinking = false)
			result = .Transcript_Updated

		case "append_thinking":
			if tk != .Transcript_Entries do continue
			entry_id := get_str(op_obj, "entryId")
			if len(entry_id) == 0 do entry_id = get_str(op_obj, "id")
			delta := get_str(op_obj, "delta")
			append_entry_field(s, entry_id, delta, is_thinking = true)
			result = .Transcript_Updated

		case "upsert_entry":
			if tk != .Transcript_Entries do continue
			src := op_obj
			if nested, has_n := op_obj["entry"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			entry := parse_entry_obj(src)
			upsert_transcript_entry(s, entry)
			result = .Transcript_Updated

		case "set_run":
			if tk != .Transcript_Entries do continue
			run_str := get_str(op_obj, "run")
			rs := parse_run_state(run_str)
			s.transcript_run = rs
			apply_run_error_field(s, op_obj)
			sess_id := get_str(op_obj, "session")
			if len(sess_id) == 0 do sess_id = s.transcript_session
			for &row in s.sessions {
				if row.id == sess_id {
					row.run = rs
				}
			}
			result = .Transcript_Updated

		case "set_queue":
			if tk != .Transcript_Entries do continue
			clear_transcript_queue(s)
			if qv, has_q := op_obj["queue"]; has_q {
				if arr, is_arr := qv.(json.Array); is_arr {
					for qitem in arr {
						if qo, is_qo := qitem.(json.Object); is_qo {
							append(&s.transcript_queue, parse_queued_input_obj(qo))
						}
					}
				}
			}
			result = .Transcript_Updated

		case "set_usage":
			if tk != .Transcript_Entries do continue
			if uv, has_u := op_obj["usage"]; has_u {
				if uo, is_uo := uv.(json.Object); is_uo {
					s.transcript_has_usage = true
					s.transcript_usage = parse_transcript_usage_obj(uo)
					result = .Transcript_Updated
				}
			}

		case "upsert_inbox":
			if tk != .Inbox_List do continue
			src := op_obj
			if nested, has_n := op_obj["item"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			it := parse_inbox_obj(src)
			upsert_inbox_item(s, it)
			s.inbox_unread_count = len(s.inbox_waiting)
			result = .Inbox_Updated

		case "remove_inbox":
			if tk != .Inbox_List do continue
			id := get_str(op_obj, "id")
			remove_inbox_item(s, id)
			s.inbox_unread_count = len(s.inbox_waiting)
			result = .Inbox_Updated

		case "upsert_history":
			if tk != .Inbox_List do continue
			src := op_obj
			if nested, has_n := op_obj["item"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			hi := parse_inbox_history_obj(src)
			upsert_inbox_history_item(s, hi)
			result = .Inbox_Updated

		case "replace_tree":
			if tk != .Files_Tree do continue
			apply_files_snap(s, unwrap_data_obj(op_obj))
			result = .Files_Updated

		case "replace_git":
			if tk != .Git_Status do continue
			apply_git_status_snap(s, unwrap_data_obj(op_obj))
			result = .Git_Updated

		case "replace_terminals":
			if tk != .Terminals_List do continue
			apply_terminals_snap(s, unwrap_data_obj(op_obj))
			result = .Terminals_Updated

		case "upsert_terminal":
			if tk != .Terminals_List do continue
			src := unwrap_data_obj(op_obj)
			if nested, has_n := op_obj["row"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			tr := Terminal_Row{
				id      = strings.clone(get_str(src, "id")),
				title   = strings.clone(get_str(src, "title")),
				running = get_bool(src, "running"),
			}
			upsert_terminal_row(s, tr)
			result = .Terminals_Updated

		case "remove_terminal":
			if tk != .Terminals_List do continue
			id := get_str(op_obj, "id")
			if len(id) == 0 do id = get_str(op_obj, "terminal")
			remove_terminal_row(s, id)
			result = .Terminals_Updated

		case "replace_session_info":
			if tk != .Session_Info do continue
			apply_session_info_snap(s, unwrap_data_obj(op_obj))
			result = .Session_Info_Updated

		case "replace_home":
			if tk != .Home_Overview do continue
			apply_home_snap(s, unwrap_data_obj(op_obj))
			result = .Home_Updated

		case "replace_settings":
			if tk != .Settings_Overview do continue
			apply_settings_snap(s, unwrap_data_obj(op_obj))
			result = .Settings_Updated

		case "replace_preferences":
			if tk != .Preferences do continue
			apply_preferences_snap(s, unwrap_data_obj(op_obj))
			result = .Preferences_Updated

		case "replace_models":
			if tk != .Models_List do continue
			apply_models_snap(s, unwrap_data_obj(op_obj))
			result = .Models_Updated

		case "replace_dock":
			if tk != .Session_Dock do continue
			apply_session_dock_snap(s, unwrap_data_obj(op_obj))
			result = .Dock_Updated
		}
	}
	return result
}

@(private)
unwrap_data_obj :: proc(op_obj: json.Object) -> json.Object {
	if dv, has_d := op_obj["data"]; has_d {
		if dobj, is_o := dv.(json.Object); is_o {
			return dobj
		}
	}
	return op_obj
}

// ============================================================================
// Outgoing JSON Builders (Data Plane §2.3 & §2.4 + Control Plane)
// ============================================================================

build_sub_sessions :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Sessions_List, sub_id)
	ws := len(s.root_workspace) > 0 ? s.root_workspace : "root"

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"sessions.list","params":{"workspace":`)
	write_json_string(&b, ws)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_inbox :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Inbox_List, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"inbox.list","params":{}}`)
	return strings.to_string(b)
}

// Pure request builder: never mutates `s.active_session_id` or clears existing transcript entries.
build_sub_transcript :: proc(s: ^Stream_Store, session_id: string, conversation: string = "", allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Transcript_Entries, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"transcript.entries","params":{"session":`)
	write_json_string(&b, session_id)
	if len(conversation) > 0 {
		strings.write_string(&b, `,"conversation":`)
		write_json_string(&b, conversation)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_files_tree :: proc(s: ^Stream_Store, session_id: string, path: string = "", hidden: bool = false, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Files_Tree, sub_id)
	replace_str(&s.files_session, session_id)
	s.files_sub_has_path = len(path) > 0

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"files.tree","params":{"session":`)
	write_json_string(&b, session_id)
	if len(path) > 0 {
		strings.write_string(&b, `,"path":`)
		write_json_string(&b, path)
	}
	if hidden {
		strings.write_string(&b, `,"hidden":true`)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_git_status :: proc(s: ^Stream_Store, session_id: string, scope: Git_Scope = .Auto, commit: string = "", allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Git_Status, sub_id)
	replace_str(&s.git_status_session, session_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"git.status","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"scope":`)
	write_json_string(&b, git_scope_to_protocol(scope))
	if len(commit) > 0 {
		strings.write_string(&b, `,"commit":`)
		write_json_string(&b, commit)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_git_patch :: proc(
	s: ^Stream_Store,
	session_id, machine, root, from, to, path: string,
	previous: string = "",
	allocator := context.allocator,
) -> string {
	call_id := next_call_id(s, .Git_Patch, target_id = session_id, file_path = path)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"git.patch","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"machine":`)
	write_json_string(&b, machine)
	strings.write_string(&b, `,"root":`)
	write_json_string(&b, root)
	strings.write_string(&b, `,"from":`)
	write_json_string(&b, from)
	strings.write_string(&b, `,"to":`)
	write_json_string(&b, to)
	strings.write_string(&b, `,"path":`)
	write_json_string(&b, path)
	if len(previous) > 0 {
		strings.write_string(&b, `,"previous":`)
		write_json_string(&b, previous)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_terminals_list :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Terminals_List, sub_id)
	replace_str(&s.terminals_session, session_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"terminals.list","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_session_info :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Session_Info, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"session.info","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_home_overview :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Home_Overview, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"home.overview","params":{}}`)
	return strings.to_string(b)
}

build_sub_settings_overview :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Settings_Overview, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"settings.overview","params":{}}`)
	return strings.to_string(b)
}

build_sub_preferences :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Preferences, sub_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"preferences","params":{}}`)
	return strings.to_string(b)
}

build_sub_models_list :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Models_List, sub_id)
	replace_str(&s.models_session, session_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"models.list","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_session_dock :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	sub_id := next_sub_id(s, context.temp_allocator)
	store_begin_topic_sub(s, .Session_Dock, sub_id)
	replace_str(&s.session_dock.session, session_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `,"topic":"session.dock","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_unsub :: proc(sub_id: string, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"unsub","subId":`)
	write_json_string(&b, sub_id)
	strings.write_string(&b, `}`)
	return strings.to_string(b)
}

build_call_transcript_send :: proc(s: ^Stream_Store, session_id, text: string, mode: Send_Mode, send_seq: u64 = 0, mentions: []Send_Mention = nil, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Send_Message, text = text, target_is_new = false, target_id = session_id, send_seq = send_seq)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"transcript.send","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"text":`)
	write_json_string(&b, text)
	strings.write_string(&b, `,"mode":`)
	write_json_string(&b, send_mode_to_protocol(mode))
	if len(mentions) > 0 {
		strings.write_string(&b, `,"mentions":[`)
		for m, i in mentions {
			if i > 0 do strings.write_byte(&b, ',')
			strings.write_string(&b, `{"at":`)
			fmt.sbprintf(&b, "%d", m.at)
			strings.write_string(&b, `,"label":`)
			write_json_string(&b, m.label)
			strings.write_string(&b, `,"machine":`)
			write_json_string(&b, m.machine)
			strings.write_string(&b, `,"path":`)
			write_json_string(&b, m.path)
			strings.write_byte(&b, '}')
		}
		strings.write_byte(&b, ']')
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_files_search :: proc(s: ^Stream_Store, session_id, query: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Files_Search, target_id = session_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"files.search","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"query":`)
	write_json_string(&b, query)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_transcript_stop :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Stop_Run, target_id = session_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"transcript.stop","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_sessions_create :: proc(s: ^Stream_Store, project_id: string = "", title: string = "", text: string = "", send_seq: u64 = 0, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Create_Session, text = text, target_is_new = true, target_id = project_id, send_seq = send_seq)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"sessions.create","params":{`)
	first := true
	if len(project_id) > 0 {
		strings.write_string(&b, `"projectId":`)
		write_json_string(&b, project_id)
		first = false
	}
	if len(title) > 0 {
		if !first do strings.write_byte(&b, ',')
		strings.write_string(&b, `"title":`)
		write_json_string(&b, title)
		first = false
	}
	if len(text) > 0 {
		if !first do strings.write_byte(&b, ',')
		strings.write_string(&b, `"text":`)
		write_json_string(&b, text)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_sessions_pin :: proc(s: ^Stream_Store, session_id: string, pinned: bool, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Pin_Session)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"sessions.pin","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, pinned ? `,"pinned":true}}` : `,"pinned":false}}`)
	return strings.to_string(b)
}

build_call_sessions_archive :: proc(s: ^Stream_Store, session_id: string, archived: bool, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Archive_Session)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"sessions.archive","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, archived ? `,"archived":true}}` : `,"archived":false}}`)
	return strings.to_string(b)
}

build_call_inbox_respond :: proc(s: ^Stream_Store, item_id, decision: string, note: string = "", allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Inbox_Respond, decision)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"inbox.respond","params":{"id":`)
	write_json_string(&b, item_id)
	strings.write_string(&b, `,"decision":`)
	write_json_string(&b, decision)
	if len(note) > 0 {
		strings.write_string(&b, `,"note":`)
		write_json_string(&b, note)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_files_read :: proc(s: ^Stream_Store, session_id, path: string, preserve_existing: bool = false, allocator := context.allocator) -> string {
	replace_str(&s.open_file_req_session, session_id)
	replace_str(&s.open_file_req_path, path)
	keep := preserve_existing && s.open_file_status == .Ready && s.open_file_session == session_id && s.open_file_path == path
	if !keep {
		replace_str(&s.open_file_session, session_id)
		replace_str(&s.open_file_path, path)
		free_str(&s.open_file_content)
		free_str(&s.open_file_language)
		free_str(&s.open_file_error)
		s.open_file_binary = false
		s.open_file_too_large = false
		s.open_file_truncated = false
		s.open_file_size = 0
		s.open_file_status = .Loading
		s.open_file_rev += 1
	}

	call_id := next_call_id(s, .Files_Read, target_id = session_id, file_path = path)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"files.read","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"path":`)
	write_json_string(&b, path)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_files_list :: proc(s: ^Stream_Store, session_id, path: string, hidden: bool = false, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Files_List, target_id = session_id, file_path = path, hidden = hidden)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"files.list","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"path":`)
	write_json_string(&b, path)
	if hidden {
		strings.write_string(&b, `,"hidden":true`)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_files_info :: proc(s: ^Stream_Store, session_id, path: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Files_Info, target_id = session_id, file_path = path)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"files.info","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"path":`)
	write_json_string(&b, path)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_terminals_create :: proc(s: ^Stream_Store, session_id: string, title: string = "", allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Terminals_Create)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"terminals.create","params":{"session":`)
	write_json_string(&b, session_id)
	if len(title) > 0 {
		strings.write_string(&b, `,"title":`)
		write_json_string(&b, title)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_terminals_close :: proc(s: ^Stream_Store, session_id, terminal_id: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Terminals_Close)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"terminals.close","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"terminal":`)
	write_json_string(&b, terminal_id)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_settings_toggle_plugin :: proc(s: ^Stream_Store, plugin_id: string, enabled: bool, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Settings_Toggle_Plugin, target_id = plugin_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"settings.toggle_plugin","params":{"id":`)
	write_json_string(&b, plugin_id)
	strings.write_string(&b, enabled ? `,"enabled":true}}` : `,"enabled":false}}`)
	return strings.to_string(b)
}

build_call_settings_apply_plugins :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Settings_Apply_Plugins)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"settings.apply_plugins","params":{}}`)
	return strings.to_string(b)
}

build_call_preferences_set_language :: proc(s: ^Stream_Store, language: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Preferences_Set_Language)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"preferences.set_language","params":{"language":`)
	if len(language) == 0 {
		strings.write_string(&b, "null")
	} else {
		write_json_string(&b, language)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_transcript_withdraw :: proc(s: ^Stream_Store, session_id: string, item: i64, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Transcript_Withdraw, target_id = session_id, item_id = item)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"transcript.withdraw","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"item":`)
	fmt.sbprintf(&b, "%d", item)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_session_set_model :: proc(s: ^Stream_Store, session_id, provider, model, thinking: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Session_Set_Model, target_id = session_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"session.set_model","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"provider":`)
	write_json_string(&b, provider)
	strings.write_string(&b, `,"model":`)
	write_json_string(&b, model)
	strings.write_string(&b, `,"thinking":`)
	write_json_string(&b, thinking)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_session_compact :: proc(s: ^Stream_Store, session_id: string, instructions: string = "", allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Session_Compact, target_id = session_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"session.compact","params":{"session":`)
	write_json_string(&b, session_id)
	if len(strings.trim_space(instructions)) > 0 {
		strings.write_string(&b, `,"instructions":`)
		write_json_string(&b, instructions)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_sessions_rename :: proc(s: ^Stream_Store, session_id, title: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Sessions_Rename, target_id = session_id)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"sessions.rename","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"title":`)
	write_json_string(&b, title)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_page_navigate :: proc(entry: string, replace: bool = false, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"type":"navigate","entry":`)
	write_json_string(&b, entry)
	if replace {
		strings.write_string(&b, `,"replace":true`)
	}
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

build_page_toggle :: proc(allocator := context.allocator) -> string {
	return strings.clone(`{"type":"toggle"}`, allocator)
}

build_page_fallback :: proc(reason: string, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"type":"fallback","reason":`)
	write_json_string(&b, reason)
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

build_page_backdrop :: proc(material: Backdrop_Kind, allocator := context.allocator) -> string {
	mat_str := backdrop_to_string(material)
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"type":"backdrop","material":`)
	write_json_string(&b, mat_str)
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

build_page_theme :: proc(dark: bool, allocator := context.allocator) -> string {
	return strings.clone(dark ? `{"type":"theme","dark":true}` : `{"type":"theme","dark":false}`, allocator)
}

build_page_modal :: proc(open: bool, allocator := context.allocator) -> string {
	return strings.clone(open ? `{"type":"modal","open":true}` : `{"type":"modal","open":false}`, allocator)
}

build_page_wakeup :: proc(delay_ms: int, allocator := context.allocator) -> string {
	clamped := max(1, delay_ms)
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"type":"wakeup","delayMs":`)
	fmt.sbprintf(&b, "%d", clamped)
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

// ============================================================================
// Internal Helpers & Clean Memory Management
// ============================================================================

write_json_string :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		switch ch {
		case '"':  strings.write_string(b, `\"`)
		case '\\': strings.write_string(b, `\\`)
		case '\b': strings.write_string(b, `\b`)
		case '\f': strings.write_string(b, `\f`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case:
			if ch < 0x20 {
				fmt.sbprintf(b, `\u%04x`, ch)
			} else {
				strings.write_byte(b, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}

backdrop_to_string :: proc(k: Backdrop_Kind) -> string {
	switch k {
	case .Mica:     return "mica"
	case .Acrylic:  return "acrylic"
	case .Vibrancy: return "vibrancy"
	case .None:     return "none"
	}
	return "mica"
}

parse_backdrop :: proc(s: string) -> Backdrop_Kind {
	switch s {
	case "mica":     return .Mica
	case "acrylic":  return .Acrylic
	case "vibrancy": return .Vibrancy
	case "none":     return .None
	}
	return .Mica
}

parse_run_state :: proc(s: string) -> Run_State {
	switch s {
	case "busy":    return .Busy
	case "failed":  return .Failed
	case "stopped": return .Stopped
	}
	return .Idle
}

run_state_to_string :: proc(r: Run_State) -> string {
	switch r {
	case .Idle:    return "idle"
	case .Busy:    return "busy"
	case .Failed:  return "failed"
	case .Stopped: return "stopped"
	}
	return "idle"
}

@(private)
parse_project_obj :: proc(o: json.Object) -> Project_Info {
	return Project_Info{
		id       = strings.clone(get_str(o, "id")),
		name     = strings.clone(get_str(o, "name")),
		archived = get_bool(o, "archived"),
	}
}

@(private)
parse_session_obj :: proc(o: json.Object) -> Session_Row {
	return Session_Row{
		id                = strings.clone(get_str(o, "id")),
		title             = strings.clone(get_str(o, "title")),
		project_id        = strings.clone(get_str(o, "projectId")),
		project_name      = strings.clone(get_str(o, "projectName")),
		pinned            = get_bool(o, "pinned"),
		archived          = get_bool(o, "archived"),
		run               = parse_run_state(get_str(o, "run")),
		unread            = get_bool(o, "unread"),
		updated_at_ms     = get_i64(o, "updatedAt"),
		main_conversation = strings.clone(get_str(o, "mainConversation")),
	}
}

@(private)
parse_entry_obj :: proc(o: json.Object) -> Transcript_Entry {
	unread: [dynamic]string
	if uv, has_u := o["unreadMentions"]; has_u {
		if arr, is_arr := uv.(json.Array); is_arr && len(arr) > 0 {
			for item in arr {
				if sv, is_s := item.(json.String); is_s && len(sv) > 0 {
					append(&unread, strings.clone(string(sv)))
				}
			}
		}
	}
	return Transcript_Entry{
		id              = strings.clone(get_str(o, "id")),
		role            = strings.clone(get_str(o, "role")),
		text            = strings.clone(get_str(o, "text")),
		thinking        = strings.clone(get_str(o, "thinking")),
		tool_name       = strings.clone(get_str(o, "toolName")),
		tool_status     = strings.clone(get_str(o, "toolStatus")),
		author          = strings.clone(get_str(o, "author")),
		unread_mentions = unread,
		created_at_ms   = get_i64(o, "createdAt"),
	}
}

@(private)
parse_queued_input_obj :: proc(o: json.Object) -> Queued_Input {
	return Queued_Input{
		item   = get_i64(o, "item"),
		mode   = strings.clone(get_str(o, "mode")),
		text   = strings.clone(get_str(o, "text")),
		author = strings.clone(get_str(o, "author")),
		mine   = get_bool(o, "mine"),
	}
}

@(private)
apply_run_error_field :: proc(s: ^Stream_Store, o: json.Object) {
	clear_transcript_run_error(s)
	if rev, has_re := o["runError"]; has_re {
		if reo, is_o := rev.(json.Object); is_o {
			s.transcript_has_run_error = true
			replace_str(&s.transcript_run_error.reason, get_str(reo, "reason"))
			replace_str(&s.transcript_run_error.detail, get_str(reo, "detail"))
		}
	}
}

@(private)
parse_inbox_anchor :: proc(o: json.Object) -> (anchor: Inbox_Anchor, has_anchor: bool) {
	if av, has_a := o["anchor"]; has_a {
		if ao, is_ao := av.(json.Object); is_ao {
			return Inbox_Anchor{
				session      = strings.clone(get_str(ao, "session")),
				conversation = strings.clone(get_str(ao, "conversation")),
				entry_id     = strings.clone(get_str(ao, "entryId")),
			}, true
		}
	}
	return {}, false
}

@(private)
parse_inbox_obj :: proc(o: json.Object) -> Inbox_Item {
	has_choices := false
	choices: [dynamic]string
	if chv, has_ch := o["choices"]; has_ch {
		if arr, is_arr := chv.(json.Array); is_arr {
			has_choices = true
			for item in arr {
				if sv, is_s := item.(json.String); is_s {
					append(&choices, strings.clone(string(sv)))
				}
			}
		}
	}

	has_expires_at := false
	expires_at_ms: i64 = 0
	if ev, has_e := o["expiresAt"]; has_e {
		#partial switch n in ev {
		case json.Integer:
			has_expires_at = true
			expires_at_ms = i64(n)
		case json.Float:
			has_expires_at = true
			expires_at_ms = i64(n)
		}
	}

	has_can_answer := false
	can_answer := false
	if cv, has_c := o["canAnswer"]; has_c {
		if cb, is_b := cv.(json.Boolean); is_b {
			has_can_answer = true
			can_answer = bool(cb)
		}
	}

	anchor, has_anchor := parse_inbox_anchor(o)

	return Inbox_Item{
		id             = strings.clone(get_str(o, "id")),
		session_id     = strings.clone(get_str(o, "sessionId")),
		session_title  = strings.clone(get_str(o, "sessionTitle")),
		kind           = strings.clone(get_str(o, "kind")),
		title          = strings.clone(get_str(o, "title")),
		summary        = strings.clone(get_str(o, "summary")),
		why            = strings.clone(get_str(o, "why")),
		asker          = strings.clone(get_str(o, "asker")),
		question       = strings.clone(get_str(o, "question")),
		has_choices    = has_choices,
		choices        = choices,
		has_expires_at = has_expires_at,
		expires_at_ms  = expires_at_ms,
		has_can_answer = has_can_answer,
		can_answer     = can_answer,
		has_anchor     = has_anchor,
		anchor         = anchor,
		created_at_ms  = get_i64(o, "createdAt"),
	}
}

@(private)
parse_inbox_history_obj :: proc(o: json.Object) -> Inbox_History_Item {
	anchor, has_anchor := parse_inbox_anchor(o)
	return Inbox_History_Item{
		id             = strings.clone(get_str(o, "id")),
		session_id     = strings.clone(get_str(o, "sessionId")),
		session_title  = strings.clone(get_str(o, "sessionTitle")),
		kind           = strings.clone(get_str(o, "kind")),
		title          = strings.clone(get_str(o, "title")),
		decision       = strings.clone(get_str(o, "decision")),
		outcome        = strings.clone(get_str(o, "outcome")),
		closed_why     = strings.clone(get_str(o, "closedWhy")),
		why            = strings.clone(get_str(o, "why")),
		asker          = strings.clone(get_str(o, "asker")),
		by             = strings.clone(get_str(o, "by")),
		answer         = strings.clone(get_str(o, "answer")),
		has_anchor     = has_anchor,
		anchor         = anchor,
		resolved_at_ms = get_i64(o, "resolvedAt"),
	}
}

@(private)
upsert_session_row :: proc(s: ^Stream_Store, row: Session_Row) {
	for &existing in s.sessions {
		if existing.id == row.id {
			free_session_row(&existing)
			existing = row
			return
		}
	}
	append(&s.sessions, row)
}

@(private)
remove_session_row :: proc(s: ^Stream_Store, id: string) {
	for i := 0; i < len(s.sessions); i += 1 {
		if s.sessions[i].id == id {
			free_session_row(&s.sessions[i])
			ordered_remove(&s.sessions, i)
			return
		}
	}
}

@(private)
upsert_project_info :: proc(s: ^Stream_Store, proj: Project_Info) {
	for &existing in s.projects {
		if existing.id == proj.id {
			free_project_info(&existing)
			existing = proj
			return
		}
	}
	append(&s.projects, proj)
}

@(private)
remove_project_info :: proc(s: ^Stream_Store, id: string) {
	for i := 0; i < len(s.projects); i += 1 {
		if s.projects[i].id == id {
			free_project_info(&s.projects[i])
			ordered_remove(&s.projects, i)
			return
		}
	}
}

@(private)
append_entry_field :: proc(s: ^Stream_Store, entry_id, delta: string, is_thinking: bool) {
	if len(entry_id) == 0 || len(delta) == 0 {
		return
	}
	for &e in s.transcript_entries {
		if e.id == entry_id {
			s.next_entry_version += 1
			if is_thinking {
				joined := strings.concatenate({e.thinking, delta})
				free_str(&e.thinking)
				e.thinking = joined
				e.thinking_version = s.next_entry_version
			} else {
				joined := strings.concatenate({e.text, delta})
				free_str(&e.text)
				e.text = joined
				e.content_version = s.next_entry_version
			}
			return
		}
	}
	s.next_entry_version += 1
	entry := Transcript_Entry{
		id               = strings.clone(entry_id),
		role             = strings.clone("assistant"),
		content_version  = s.next_entry_version,
		thinking_version = s.next_entry_version,
	}
	if is_thinking {
		entry.thinking = strings.clone(delta)
	} else {
		entry.text = strings.clone(delta)
	}
	append(&s.transcript_entries, entry)
}

@(private)
upsert_transcript_entry :: proc(s: ^Stream_Store, entry: Transcript_Entry) {
	updated := entry
	s.next_entry_version += 1
	updated.content_version = s.next_entry_version
	updated.thinking_version = s.next_entry_version
	for &existing in s.transcript_entries {
		if existing.id == updated.id {
			free_transcript_entry(&existing)
			existing = updated
			return
		}
	}
	append(&s.transcript_entries, updated)
}

@(private)
upsert_inbox_item :: proc(s: ^Stream_Store, item: Inbox_Item) {
	for &existing in s.inbox_waiting {
		if existing.id == item.id {
			free_inbox_item(&existing)
			existing = item
			return
		}
	}
	append(&s.inbox_waiting, item)
}

@(private)
remove_inbox_item :: proc(s: ^Stream_Store, id: string) {
	for i := 0; i < len(s.inbox_waiting); i += 1 {
		if s.inbox_waiting[i].id == id {
			free_inbox_item(&s.inbox_waiting[i])
			ordered_remove(&s.inbox_waiting, i)
			return
		}
	}
}

@(private)
upsert_inbox_history_item :: proc(s: ^Stream_Store, item: Inbox_History_Item) {
	for &existing in s.inbox_history {
		if existing.id == item.id {
			free_inbox_history_item(&existing)
			existing = item
			return
		}
	}
	inject_at(&s.inbox_history, 0, item)
}

@(private)
upsert_terminal_row :: proc(s: ^Stream_Store, row: Terminal_Row) {
	for &existing in s.terminals {
		if existing.id == row.id {
			free_str(&existing.id)
			free_str(&existing.title)
			existing = row
			return
		}
	}
	append(&s.terminals, row)
}

@(private)
remove_terminal_row :: proc(s: ^Stream_Store, id: string) {
	for i := 0; i < len(s.terminals); i += 1 {
		if s.terminals[i].id == id {
			free_str(&s.terminals[i].id)
			free_str(&s.terminals[i].title)
			ordered_remove(&s.terminals, i)
			return
		}
	}
}

@(private)
clear_pending_calls :: proc(s: ^Stream_Store) {
	for &pc in s.pending_calls {
		free_str(&pc.call_id)
		free_str(&pc.decision)
		free_str(&pc.text)
		free_str(&pc.file_path)
		free_str(&pc.target_id)
	}
	clear(&s.pending_calls)
}

@(private)
pop_pending_call :: proc(s: ^Stream_Store, call_id: string) -> (
	kind: Pending_Call_Kind,
	decision: string,
	text: string,
	target_is_new: bool,
	target_id: string,
	send_seq: u64,
	file_path: string,
	item_id: i64,
	hidden: bool,
) {
	for i := 0; i < len(s.pending_calls); i += 1 {
		if s.pending_calls[i].call_id == call_id {
			kind = s.pending_calls[i].kind
			target_is_new = s.pending_calls[i].target_is_new
			send_seq = s.pending_calls[i].send_seq
			item_id = s.pending_calls[i].item_id
			hidden = s.pending_calls[i].hidden
			if len(s.pending_calls[i].decision) > 0 {
				decision = strings.clone(s.pending_calls[i].decision, context.temp_allocator)
			}
			if len(s.pending_calls[i].text) > 0 {
				text = strings.clone(s.pending_calls[i].text, context.temp_allocator)
			}
			if len(s.pending_calls[i].target_id) > 0 {
				target_id = strings.clone(s.pending_calls[i].target_id, context.temp_allocator)
			}
			if len(s.pending_calls[i].file_path) > 0 {
				file_path = strings.clone(s.pending_calls[i].file_path, context.temp_allocator)
			}
			free_str(&s.pending_calls[i].call_id)
			free_str(&s.pending_calls[i].decision)
			free_str(&s.pending_calls[i].text)
			free_str(&s.pending_calls[i].file_path)
			free_str(&s.pending_calls[i].target_id)
			ordered_remove(&s.pending_calls, i)
			return kind, decision, text, target_is_new, target_id, send_seq, file_path, item_id, hidden
		}
	}
	return .Generic, "", "", false, "", 0, "", 0, false
}

@(private)
clear_projects :: proc(s: ^Stream_Store) {
	for &p in s.projects do free_project_info(&p)
	clear(&s.projects)
}

@(private)
clear_sessions :: proc(s: ^Stream_Store) {
	for &r in s.sessions do free_session_row(&r)
	clear(&s.sessions)
}

@(private)
clear_transcript :: proc(s: ^Stream_Store) {
	for &e in s.transcript_entries do free_transcript_entry(&e)
	clear(&s.transcript_entries)
}

@(private)
clear_transcript_queue :: proc(s: ^Stream_Store) {
	for &q in s.transcript_queue {
		free_str(&q.mode)
		free_str(&q.text)
		free_str(&q.author)
	}
	clear(&s.transcript_queue)
}

@(private)
clear_transcript_run_error :: proc(s: ^Stream_Store) {
	s.transcript_has_run_error = false
	free_str(&s.transcript_run_error.reason)
	free_str(&s.transcript_run_error.detail)
}

@(private)
clear_models_data :: proc(s: ^Stream_Store) {
	s.models_state = .Normal
	free_str(&s.models_error)
	s.models_partial = false
	s.models_current_known = false
	s.models_has_current = false
	free_str(&s.models_current.provider)
	free_str(&s.models_current.model)
	free_str(&s.models_current.thinking)
	free_str(&s.models_current.billing)
	s.models_can_set = false
	for &pr in s.models_providers {
		free_str(&pr.provider)
		free_str(&pr.name)
		free_str(&pr.provider_name)
		for &m in pr.models {
			free_str(&m.model)
			free_str(&m.name)
		}
		delete(pr.models)
	}
	clear(&s.models_providers)
}

@(private)
clear_session_dock :: proc(s: ^Stream_Store) {
	free_str(&s.session_dock.session)
	free_str(&s.session_dock.subagents.name)
	s.session_dock.has_subagents = false
	s.session_dock.subagents = {}
	s.session_dock.has_elevations = false
	s.session_dock.elevations = 0
}

@(private)
clear_inbox :: proc(s: ^Stream_Store) {
	for &it in s.inbox_waiting do free_inbox_item(&it)
	clear(&s.inbox_waiting)
}

@(private)
clear_inbox_history :: proc(s: ^Stream_Store) {
	for &it in s.inbox_history do free_inbox_history_item(&it)
	clear(&s.inbox_history)
}

@(private)
clear_files_entries :: proc(s: ^Stream_Store) {
	for &f in s.files_entries {
		free_str(&f.name)
		free_str(&f.path)
		free_str(&f.kind)
	}
	clear(&s.files_entries)
}

@(private)
clear_files_reach :: proc(s: ^Stream_Store) {
	for &r in s.files_reach {
		free_str(&r)
	}
	clear(&s.files_reach)
}

@(private)
clear_files_meta :: proc(s: ^Stream_Store) {
	free_str(&s.files_home)
	free_str(&s.files_meta_session)
	s.files_access = .Unknown
	clear_files_reach(s)
}

@(private)
clear_files :: proc(s: ^Stream_Store) {
	clear_files_entries(s)
	clear_files_meta(s)
}

store_files_home_for_session :: proc(s: ^Stream_Store) -> string {
	if s == nil do return ""
	if len(s.files_meta_session) > 0 && len(s.active_session_id) > 0 && s.files_meta_session != s.active_session_id {
		return ""
	}
	return s.files_home
}

store_files_top_boundary :: proc(s: ^Stream_Store, cur_path: string) -> string {
	if s == nil || len(cur_path) == 0 do return ""
	if len(s.files_meta_session) > 0 && len(s.active_session_id) > 0 && s.files_meta_session != s.active_session_id {
		return ""
	}
	if s.files_access == .Read {
		if len(s.files_reach) == 0 {
			return cur_path
		}
		top, _ := path_outermost_reach(s.files_reach[:], cur_path)
		return top
	}
	return ""
}

@(private)
clear_git_changed :: proc(s: ^Stream_Store) {
	for &f in s.git_changed_files {
		free_str(&f.path)
		free_str(&f.previous)
		free_str(&f.status)
	}
	clear(&s.git_changed_files)
	for &fl in s.git_changed_folders {
		free_str(&fl.path)
	}
	clear(&s.git_changed_folders)
	for &c in s.git_commits {
		free_str(&c.id)
		free_str(&c.short)
		free_str(&c.title)
		free_str(&c.author)
	}
	clear(&s.git_commits)
}

@(private)
clear_terminals :: proc(s: ^Stream_Store) {
	for &t in s.terminals {
		free_str(&t.id)
		free_str(&t.title)
	}
	clear(&s.terminals)
}

@(private)
clear_session_info :: proc(s: ^Stream_Store) {
	free_str(&s.session_info.session)
	s.session_info.state = .Normal
	free_str(&s.session_info.prompt)
	s.session_info.prompt_rev += 1
	free_str(&s.session_info.overview.model)
	free_str(&s.session_info.overview.thinking)
	free_str(&s.session_info.overview.billing)
	free_str(&s.session_info.overview.working_dir)
	free_str(&s.session_info.overview.branch)
	s.session_info.overview.tokens_used = 0
	s.session_info.overview.tokens_limit = 0
	s.session_info.overview.has_context_tokens = false
	s.session_info.overview.context_tokens = 0
	s.session_info.overview.cost_usd = 0
	for &st in s.session_info.trace {
		free_str(&st.id)
		free_str(&st.step)
		free_str(&st.status)
	}
	clear(&s.session_info.trace)
	for &tk in s.session_info.tasks {
		free_str(&tk.id)
		free_str(&tk.title)
		free_str(&tk.status)
	}
	clear(&s.session_info.tasks)
}

@(private)
clear_home :: proc(s: ^Stream_Store) {
	for &a in s.home_apps {
		free_str(&a.id)
		free_str(&a.title)
		free_str(&a.description)
		free_str(&a.route)
	}
	clear(&s.home_apps)
	for &t in s.home_things {
		free_str(&t.id)
		free_str(&t.kind)
		free_str(&t.title)
		free_str(&t.status)
	}
	clear(&s.home_things)
}

@(private)
clear_settings :: proc(s: ^Stream_Store) {
	for &t in s.settings_things {
		free_str(&t.id)
		free_str(&t.kind)
		free_str(&t.title)
	}
	clear(&s.settings_things)
	for &p in s.settings_plugins {
		free_str(&p.id)
		free_str(&p.title)
		free_str(&p.source)
		free_str(&p.state)
		free_str(&p.errors)
	}
	clear(&s.settings_plugins)
	for &pr in s.settings_providers {
		free_str(&pr.id)
		free_str(&pr.name)
	}
	clear(&s.settings_providers)
}

@(private)
free_project_info :: proc(p: ^Project_Info) {
	free_str(&p.id)
	free_str(&p.name)
}

@(private)
free_session_row :: proc(r: ^Session_Row) {
	free_str(&r.id)
	free_str(&r.title)
	free_str(&r.project_id)
	free_str(&r.project_name)
	free_str(&r.main_conversation)
}

@(private)
free_transcript_entry :: proc(e: ^Transcript_Entry) {
	free_str(&e.id)
	free_str(&e.role)
	free_str(&e.text)
	free_str(&e.thinking)
	free_str(&e.tool_name)
	free_str(&e.tool_status)
	free_str(&e.author)
	for &um in e.unread_mentions do free_str(&um)
	delete(e.unread_mentions)
	e.unread_mentions = nil
}

@(private)
free_inbox_item :: proc(it: ^Inbox_Item) {
	free_str(&it.id)
	free_str(&it.session_id)
	free_str(&it.session_title)
	free_str(&it.kind)
	free_str(&it.title)
	free_str(&it.summary)
	free_str(&it.why)
	free_str(&it.asker)
	free_str(&it.question)
	for &ch in it.choices do free_str(&ch)
	delete(it.choices)
	free_str(&it.anchor.session)
	free_str(&it.anchor.conversation)
	free_str(&it.anchor.entry_id)
}

@(private)
free_inbox_history_item :: proc(it: ^Inbox_History_Item) {
	free_str(&it.id)
	free_str(&it.session_id)
	free_str(&it.session_title)
	free_str(&it.kind)
	free_str(&it.title)
	free_str(&it.decision)
	free_str(&it.outcome)
	free_str(&it.closed_why)
	free_str(&it.why)
	free_str(&it.asker)
	free_str(&it.by)
	free_str(&it.answer)
	free_str(&it.anchor.session)
	free_str(&it.anchor.conversation)
	free_str(&it.anchor.entry_id)
}

@(private)
free_str :: proc(s: ^string) {
	if len(s^) > 0 {
		delete(s^)
		s^ = ""
	}
}

@(private)
replace_str :: proc(dst: ^string, src: string) {
	free_str(dst)
	if len(src) > 0 {
		dst^ = strings.clone(src)
	}
}

@(private)
get_str :: proc(o: json.Object, key: string) -> string {
	v, ok := o[key]
	if !ok do return ""
	s, is_s := v.(json.String)
	if !is_s do return ""
	return string(s)
}

@(private)
get_bool :: proc(o: json.Object, key: string) -> bool {
	v, ok := o[key]
	if !ok do return false
	b, is_b := v.(json.Boolean)
	if !is_b do return false
	return bool(b)
}

@(private)
get_int :: proc(o: json.Object, key: string) -> int {
	v, ok := o[key]
	if !ok do return 0
	#partial switch n in v {
	case json.Integer: return int(n)
	case json.Float:   return int(n)
	}
	return 0
}

@(private)
get_i64 :: proc(o: json.Object, key: string) -> i64 {
	v, ok := o[key]
	if !ok do return 0
	#partial switch n in v {
	case json.Integer:
		return n > 0 ? i64(n) : 0
	case json.Float:
		return n > 0 ? i64(n) : 0
	}
	return 0
}

@(private)
get_f64 :: proc(o: json.Object, key: string) -> f64 {
	v, ok := o[key]
	if !ok do return 0
	#partial switch n in v {
	case json.Float:   return f64(n)
	case json.Integer: return f64(n)
	}
	return 0
}

@(private)
json_to_f32 :: proc(v: json.Value) -> f32 {
	#partial switch n in v {
	case json.Float:   return f32(n)
	case json.Integer: return f32(n)
	}
	return 0
}
