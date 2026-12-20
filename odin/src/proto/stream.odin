package pi_odin_proto

import "core:encoding/json"
import "core:fmt"
import "core:strings"

// Stream Data Plane v1 (`/x/clickpm.odin/stream`) & In-Window Control Plane (`pi-odin`)
// Wire structures correspond 1:1 with `docs/protocol.md` (Frozen Contract Baseline 529b6c6).

PROTOCOL_VERSION :: 1
REQUIRED_P4_PREFIX :: "1.10."

Platform_Kind :: enum {
	Unknown,
	Windows,
	MacOS,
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

Route_Kind :: enum {
	Coding_Session,
	Inbox,
	Fallback_Classic,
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
	updated_at:        string,
	main_conversation: string,
}

Transcript_Entry :: struct {
	id:          string,
	role:        string, // "user" | "assistant" | "tool" | "system"
	text:        string,
	thinking:    string,
	tool_name:   string,
	tool_status: string,
	created_at:  string,
}

Inbox_Item :: struct {
	id:            string,
	session_id:    string,
	session_title: string,
	kind:          string,
	title:         string,
	summary:       string,
	created_at:    string,
}

Pending_Call_Kind :: enum {
	Generic,
	Create_Session,
	Send_Message,
	Stop_Run,
	Pin_Session,
	Archive_Session,
	Inbox_Respond,
}

Pending_Call :: struct {
	call_id: string,
	kind:    Pending_Call_Kind,
}

Hello_Frame :: struct {
	kind:           string,
	v:              int,
	p4:             string,
	pi_name:        string,
	root_workspace: string,
}

Page_Event_Kind :: enum {
	None,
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
	Hello_OK,
	Hello_Incompatible,
	Sessions_Updated,
	Transcript_Updated,
	Inbox_Updated,
	Call_Result,
	Call_Error,
	Session_Created,
}

Stream_Event :: struct {
	kind:            Stream_Event_Kind,
	reason:          string,
	call_id:         string,
	created_id:      string,
	created_route:   string,
	error_code:      string,
	error_message:   string,
}

Stream_Store :: struct {
	// Control-plane state
	host_ctx:       Host_Context,
	areas:          Safe_Areas,
	page_live:      bool,
	route:          string,
	route_kind:     Route_Kind,
	theme_resolved: string,
	painted_count:  int,

	// Transport & handshake state
	connected:       bool,
	hello_received:  bool,
	hello_valid:     bool,
	protocol_v:      int,
	p4_version:      string,
	pi_name:         string,
	root_workspace:  string,
	fallback_reason: string,
	last_error:      string,

	// Subscription & call bookkeeping
	next_sub_num:      int,
	next_call_num:     int,
	sub_sessions_id:   string,
	sub_inbox_id:      string,
	sub_transcript_id: string,
	active_session_id: string,
	pending_calls:     [dynamic]Pending_Call,

	// Live data plane collections
	projects:             [dynamic]Project_Info,
	sessions:             [dynamic]Session_Row,
	transcript_session:   string,
	transcript_conv:      string,
	transcript_run:       Run_State,
	transcript_entries:   [dynamic]Transcript_Entry,
	inbox_waiting:        [dynamic]Inbox_Item,
	inbox_unread_count:   int,
}

store_init :: proc(s: ^Stream_Store) {
	s.host_ctx.backdrop = .Mica
	when ODIN_OS == .Darwin {
		s.host_ctx.platform = .MacOS
		s.host_ctx.backdrop = .Vibrancy
	} else when ODIN_OS == .Windows {
		s.host_ctx.platform = .Windows
		s.host_ctx.backdrop = .Mica
	}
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
	free_str(&s.fallback_reason)
	free_str(&s.last_error)
	free_str(&s.sub_sessions_id)
	free_str(&s.sub_inbox_id)
	free_str(&s.sub_transcript_id)
	free_str(&s.active_session_id)
	free_str(&s.transcript_session)
	free_str(&s.transcript_conv)

	clear_projects(s)
	delete(s.projects)
	clear_sessions(s)
	delete(s.sessions)
	clear_transcript(s)
	delete(s.transcript_entries)
	clear_inbox(s)
	delete(s.inbox_waiting)
	for &pc in s.pending_calls {
		free_str(&pc.call_id)
	}
	delete(s.pending_calls)
}

store_reset_transport :: proc(s: ^Stream_Store, connected: bool) {
	s.connected = connected
	if !connected {
		s.hello_received = false
		s.hello_valid = false
		free_str(&s.sub_sessions_id)
		free_str(&s.sub_inbox_id)
		free_str(&s.sub_transcript_id)
	}
}

next_sub_id :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	id := fmt.aprintf("s%d", s.next_sub_num, allocator = allocator)
	s.next_sub_num += 1
	return id
}

next_call_id :: proc(s: ^Stream_Store, kind: Pending_Call_Kind) -> string {
	id := fmt.aprintf("c%d", s.next_call_num)
	s.next_call_num += 1
	append(&s.pending_calls, Pending_Call{call_id = strings.clone(id), kind = kind})
	return id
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
		ev.kind = .Live

	case "route":
		entry := get_str(obj, "entry")
		replace_str(&s.route, entry)
		s.route_kind = classify_route(s.route)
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
	if strings.contains(entry, "~inbox") || strings.has_suffix(entry, "/inbox") || strings.contains(entry, "/inbox?") {
		return .Inbox
	}
	// Uncovered Phase 1 routes -> Progressive fallback native card ("在经典模式中打开")
	if strings.contains(entry, "~settings") ||
	   strings.contains(entry, "~thing/") ||
	   strings.contains(entry, "modal=") ||
	   strings.contains(entry, "pi.chrome.plugins") ||
	   strings.contains(entry, "pi.onboarding.app") ||
	   strings.contains(entry, "pi.home.app") ||
	   strings.contains(entry, "~side/") ||
	   strings.contains(entry, "html-widgets") ||
	   strings.contains(entry, "canvas") {
		return .Fallback_Classic
	}
	return .Coding_Session
}

match_session_from_route :: proc(s: ^Stream_Store) -> string {
	if len(s.route) == 0 {
		return ""
	}
	for row in s.sessions {
		if len(row.id) > 0 && strings.contains(s.route, row.id) {
			return row.id
		}
	}
	return ""
}

// ============================================================================
// Data Plane Parsing (`pi_odin_view_transport_recv`)
// ============================================================================

is_compatible_hello :: proc(v: int, p4: string) -> bool {
	return v == PROTOCOL_VERSION && strings.has_prefix(p4, REQUIRED_P4_PREFIX)
}

parse_stream_frame :: proc(s: ^Stream_Store, payload: []u8, is_text: bool) -> Stream_Event {
	ev := Stream_Event{kind = .None}
	if !is_text || len(payload) == 0 {
		return ev
	}

	val, err := json.parse(payload)
	if err != .None {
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
		topic := get_str(obj, "topic")
		data_v, has_data := obj["data"]
		if !has_data {
			return ev
		}
		data_obj, is_obj := data_v.(json.Object)
		if !is_obj {
			return ev
		}
		switch topic {
		case "sessions.list":
			apply_sessions_snap(s, data_obj)
			ev.kind = .Sessions_Updated
		case "transcript.entries":
			apply_transcript_snap(s, data_obj)
			ev.kind = .Transcript_Updated
		case "inbox.list":
			apply_inbox_snap(s, data_obj)
			ev.kind = .Inbox_Updated
		}

	case "ops":
		sub_id := get_str(obj, "subId")
		ops_v, has_ops := obj["ops"]
		if !has_ops {
			return ev
		}
		ops_arr, is_arr := ops_v.(json.Array)
		if !is_arr {
			return ev
		}
		ev.kind = apply_ops(s, sub_id, ops_arr)

	case "result":
		call_id := get_str(obj, "callId")
		call_kind := pop_pending_call(s, call_id)
		ev.kind = .Call_Result
		ev.call_id = call_id
		if call_kind == .Create_Session {
			if data_v, has_data := obj["data"]; has_data {
				if data_obj, is_obj := data_v.(json.Object); is_obj {
					cid := get_str(data_obj, "id")
					croute := get_str(data_obj, "route")
					if len(cid) > 0 {
						ev.kind = .Session_Created
						ev.created_id = strings.clone(cid, context.temp_allocator)
						ev.created_route = strings.clone(croute, context.temp_allocator)
					}
				}
			}
		}

	case "error":
		call_id := get_str(obj, "callId")
		_ = pop_pending_call(s, call_id)
		code := get_str(obj, "code")
		message := get_str(obj, "message")
		err_str := fmt.tprintf("%s: %s", code, message)
		replace_str(&s.last_error, err_str)
		ev.kind = .Call_Error
		ev.call_id = strings.clone(call_id, context.temp_allocator)
		ev.error_code = strings.clone(code, context.temp_allocator)
		ev.error_message = strings.clone(message, context.temp_allocator)
	}

	return ev
}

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
apply_transcript_snap :: proc(s: ^Stream_Store, data: json.Object) {
	clear_transcript(s)
	replace_str(&s.transcript_session, get_str(data, "session"))
	replace_str(&s.transcript_conv, get_str(data, "conversation"))
	s.transcript_run = parse_run_state(get_str(data, "run"))

	if ev, has_e := data["entries"]; has_e {
		if arr, is_arr := ev.(json.Array); is_arr {
			for item in arr {
				if eo, is_o := item.(json.Object); is_o {
					append(&s.transcript_entries, parse_entry_obj(eo))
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
	if _, has_u := data["unreadCount"]; has_u {
		s.inbox_unread_count = get_int(data, "unreadCount")
	} else {
		s.inbox_unread_count = len(s.inbox_waiting)
	}
}

@(private)
apply_ops :: proc(s: ^Stream_Store, sub_id: string, ops_arr: json.Array) -> Stream_Event_Kind {
	result := Stream_Event_Kind.None
	for item in ops_arr {
		op_obj, is_o := item.(json.Object)
		if !is_o do continue
		op := get_str(op_obj, "op")
		switch op {
		case "upsert_session":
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
			id := get_str(op_obj, "id")
			if len(id) == 0 do id = get_str(op_obj, "sessionId")
			if len(id) == 0 do id = get_str(op_obj, "session")
			remove_session_row(s, id)
			result = .Sessions_Updated

		case "upsert_project":
			src := op_obj
			if nested, has_n := op_obj["project"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			proj := parse_project_obj(src)
			upsert_project_info(s, proj)
			result = .Sessions_Updated

		case "remove_project":
			id := get_str(op_obj, "id")
			if len(id) == 0 do id = get_str(op_obj, "projectId")
			remove_project_info(s, id)
			result = .Sessions_Updated

		case "append_text":
			entry_id := get_str(op_obj, "entryId")
			if len(entry_id) == 0 do entry_id = get_str(op_obj, "id")
			delta := get_str(op_obj, "delta")
			append_entry_field(s, entry_id, delta, is_thinking = false)
			result = .Transcript_Updated

		case "append_thinking":
			entry_id := get_str(op_obj, "entryId")
			if len(entry_id) == 0 do entry_id = get_str(op_obj, "id")
			delta := get_str(op_obj, "delta")
			append_entry_field(s, entry_id, delta, is_thinking = true)
			result = .Transcript_Updated

		case "upsert_entry":
			src := op_obj
			if nested, has_n := op_obj["entry"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			entry := parse_entry_obj(src)
			upsert_transcript_entry(s, entry)
			result = .Transcript_Updated

		case "set_run":
			run_str := get_str(op_obj, "run")
			rs := parse_run_state(run_str)
			if len(sub_id) == 0 || sub_id == s.sub_transcript_id || len(s.sub_transcript_id) == 0 {
				s.transcript_run = rs
			}
			sess_id := get_str(op_obj, "session")
			if len(sess_id) == 0 do sess_id = s.transcript_session
			for &row in s.sessions {
				if row.id == sess_id {
					row.run = rs
				}
			}
			result = .Transcript_Updated

		case "upsert_inbox":
			src := op_obj
			if nested, has_n := op_obj["item"]; has_n {
				if no, ok := nested.(json.Object); ok do src = no
			}
			it := parse_inbox_obj(src)
			upsert_inbox_item(s, it)
			s.inbox_unread_count = len(s.inbox_waiting)
			result = .Inbox_Updated

		case "remove_inbox":
			id := get_str(op_obj, "id")
			remove_inbox_item(s, id)
			s.inbox_unread_count = len(s.inbox_waiting)
			result = .Inbox_Updated
		}
	}
	return result
}

// ============================================================================
// Outgoing JSON Builders (Data Plane & Control Plane)
// ============================================================================

build_sub_sessions :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	free_str(&s.sub_sessions_id)
	s.sub_sessions_id = next_sub_id(s)
	ws := len(s.root_workspace) > 0 ? s.root_workspace : "root"

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, s.sub_sessions_id)
	strings.write_string(&b, `,"topic":"sessions.list","params":{"workspace":`)
	write_json_string(&b, ws)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_sub_inbox :: proc(s: ^Stream_Store, allocator := context.allocator) -> string {
	free_str(&s.sub_inbox_id)
	s.sub_inbox_id = next_sub_id(s)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, s.sub_inbox_id)
	strings.write_string(&b, `,"topic":"inbox.list","params":{}}`)
	return strings.to_string(b)
}

build_sub_transcript :: proc(s: ^Stream_Store, session_id: string, conversation: string = "", allocator := context.allocator) -> string {
	free_str(&s.sub_transcript_id)
	s.sub_transcript_id = next_sub_id(s)
	replace_str(&s.active_session_id, session_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"sub","subId":`)
	write_json_string(&b, s.sub_transcript_id)
	strings.write_string(&b, `,"topic":"transcript.entries","params":{"session":`)
	write_json_string(&b, session_id)
	if len(conversation) > 0 {
		strings.write_string(&b, `,"conversation":`)
		write_json_string(&b, conversation)
	}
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

build_call_transcript_send :: proc(s: ^Stream_Store, session_id, text: string, mode: string = "chat", allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Send_Message)
	defer delete(call_id)

	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"kind":"call","callId":`)
	write_json_string(&b, call_id)
	strings.write_string(&b, `,"method":"transcript.send","params":{"session":`)
	write_json_string(&b, session_id)
	strings.write_string(&b, `,"text":`)
	write_json_string(&b, text)
	if len(mode) > 0 {
		strings.write_string(&b, `,"mode":`)
		write_json_string(&b, mode)
	}
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

build_call_transcript_stop :: proc(s: ^Stream_Store, session_id: string, allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Stop_Run)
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

build_call_sessions_create :: proc(s: ^Stream_Store, project_id: string = "", title: string = "", text: string = "", allocator := context.allocator) -> string {
	call_id := next_call_id(s, .Create_Session)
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
	call_id := next_call_id(s, .Inbox_Respond)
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
// Internal Helpers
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
		updated_at        = strings.clone(get_str(o, "updatedAt")),
		main_conversation = strings.clone(get_str(o, "mainConversation")),
	}
}

@(private)
parse_entry_obj :: proc(o: json.Object) -> Transcript_Entry {
	return Transcript_Entry{
		id          = strings.clone(get_str(o, "id")),
		role        = strings.clone(get_str(o, "role")),
		text        = strings.clone(get_str(o, "text")),
		thinking    = strings.clone(get_str(o, "thinking")),
		tool_name   = strings.clone(get_str(o, "toolName")),
		tool_status = strings.clone(get_str(o, "toolStatus")),
		created_at  = strings.clone(get_str(o, "createdAt")),
	}
}

@(private)
parse_inbox_obj :: proc(o: json.Object) -> Inbox_Item {
	return Inbox_Item{
		id            = strings.clone(get_str(o, "id")),
		session_id    = strings.clone(get_str(o, "sessionId")),
		session_title = strings.clone(get_str(o, "sessionTitle")),
		kind          = strings.clone(get_str(o, "kind")),
		title         = strings.clone(get_str(o, "title")),
		summary       = strings.clone(get_str(o, "summary")),
		created_at    = strings.clone(get_str(o, "createdAt")),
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
			if is_thinking {
				joined := strings.concatenate({e.thinking, delta})
				free_str(&e.thinking)
				e.thinking = joined
			} else {
				joined := strings.concatenate({e.text, delta})
				free_str(&e.text)
				e.text = joined
			}
			return
		}
	}
	entry := Transcript_Entry{
		id   = strings.clone(entry_id),
		role = strings.clone("assistant"),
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
	for &existing in s.transcript_entries {
		if existing.id == entry.id {
			free_transcript_entry(&existing)
			existing = entry
			return
		}
	}
	append(&s.transcript_entries, entry)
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
pop_pending_call :: proc(s: ^Stream_Store, call_id: string) -> Pending_Call_Kind {
	for i := 0; i < len(s.pending_calls); i += 1 {
		if s.pending_calls[i].call_id == call_id {
			k := s.pending_calls[i].kind
			free_str(&s.pending_calls[i].call_id)
			ordered_remove(&s.pending_calls, i)
			return k
		}
	}
	return .Generic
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
clear_inbox :: proc(s: ^Stream_Store) {
	for &it in s.inbox_waiting do free_inbox_item(&it)
	clear(&s.inbox_waiting)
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
	free_str(&r.updated_at)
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
	free_str(&e.created_at)
}

@(private)
free_inbox_item :: proc(it: ^Inbox_Item) {
	free_str(&it.id)
	free_str(&it.session_id)
	free_str(&it.session_title)
	free_str(&it.kind)
	free_str(&it.title)
	free_str(&it.summary)
	free_str(&it.created_at)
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
json_to_f32 :: proc(v: json.Value) -> f32 {
	#partial switch n in v {
	case json.Float:   return f32(n)
	case json.Integer: return f32(n)
	}
	return 0
}
