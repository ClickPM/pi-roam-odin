package pi_odin

import "base:runtime"
import "core:c"
import "core:mem"

// C ABI v1 bindings matching `odin/abi/pi_odin.h` (Frozen Contract Baseline 529b6c6).
// Every struct layout, enum size, and exported symbol is 1:1 binary compatible with C11 / C++20.

ABI_VERSION :: u32(1)

Str :: struct {
	ptr: [^]u8,
	len: c.size_t,
}

Rect :: struct {
	x: f32,
	y: f32,
	w: f32,
	h: f32,
}

Surface_Kind :: enum c.int32_t {
	Metal_Layer      = 1,
	Swap_Chain_Panel = 2,
}

Hit_Kind :: enum c.int32_t {
	None    = 0,
	Drag    = 1,
	Control = 2,
	Text    = 3,
}

Cursor_Kind :: enum c.int32_t {
	Default   = 0,
	Pointer   = 1,
	IBeam     = 2,
	Resize_EW = 3,
	Resize_NS = 4,
}

Surface_Desc :: struct {
	struct_size:   u32,
	kind:          Surface_Kind,
	native_handle: rawptr,
	width:         f32,
	height:        f32,
	scale:         f32,
}

Host_Callbacks :: struct {
	struct_size:       u32,
	user_data:         rawptr,
	request_frame:     proc "c" (user_data: rawptr, view: ^View),
	transport_send:    proc "c" (user_data: rawptr, view: ^View, bytes: [^]u8, len: c.size_t, is_text: bool),
	page_send:         proc "c" (user_data: rawptr, view: ^View, json: Str),
	titlebar_controls: proc "c" (user_data: rawptr, view: ^View, rects: [^]Rect, count: c.size_t),
	set_cursor:        proc "c" (user_data: rawptr, view: ^View, cursor: c.int32_t),
	ime_caret:         proc "c" (user_data: rawptr, view: ^View, caret: Rect),
	clipboard_set:     proc "c" (user_data: rawptr, text: Str),
	clipboard_get:     proc "c" (user_data: rawptr, buf: [^]u8, cap: c.size_t) -> c.size_t,
	open_external:     proc "c" (user_data: rawptr, url: Str),
	a11y_changed:      proc "c" (user_data: rawptr, view: ^View),
	log:               proc "c" (user_data: rawptr, level: c.int32_t, msg: Str),
	ime_cancel:        proc "c" (user_data: rawptr, view: ^View),
}

Pointer_Event :: struct {
	struct_size:   u32,
	phase:         c.int32_t,
	button:        c.int32_t,
	pointer_type:  c.int32_t,
	x:             f32,
	y:             f32,
	dx:            f32,
	dy:            f32,
	pressure:      f32,
	modifiers:     u32,
	click_count:   u32,
	timestamp_sec: f64,
}

Key_Event :: struct {
	struct_size: u32,
	phase:       c.int32_t,
	key_code:    u32,
	scan_code:   u32,
	modifiers:   u32,
	is_repeat:   bool,
}

// Compile-time C ABI layout verification (64-bit Windows/macOS).
when size_of(rawptr) == 8 {
	#assert(size_of(Str) == 16)
	#assert(size_of(Rect) == 16)
	#assert(size_of(Surface_Kind) == 4)
	#assert(size_of(Hit_Kind) == 4)
	#assert(size_of(Cursor_Kind) == 4)
	#assert(size_of(Surface_Desc) == 32)
	#assert(offset_of(Surface_Desc, native_handle) == 8)
	#assert(offset_of(Surface_Desc, width) == 16)
	#assert(size_of(Host_Callbacks) == 112)
	#assert(offset_of(Host_Callbacks, user_data) == 8)
	#assert(offset_of(Host_Callbacks, request_frame) == 16)
	#assert(offset_of(Host_Callbacks, log) == 96)
	#assert(offset_of(Host_Callbacks, ime_cancel) == 104)
	#assert(size_of(Pointer_Event) == 56)
	#assert(offset_of(Pointer_Event, timestamp_sec) == 48)
	#assert(size_of(Key_Event) == 24)
	#assert(offset_of(Key_Event, is_repeat) == 20)
}

@(export, link_name = "pi_odin_abi_version")
pi_odin_abi_version :: proc "c" () -> u32 {
	return ABI_VERSION
}

// Minimum v1 host struct size (original ABI v1 layout prior to trailing optional callbacks).
HOST_CALLBACKS_MIN_SIZE :: u32(offset_of(Host_Callbacks, ime_cancel))

@(export, link_name = "pi_odin_engine_create")
pi_odin_engine_create :: proc "c" (host: ^Host_Callbacks) -> ^Engine {
	context = runtime.default_context()
	if host == nil || host.struct_size < HOST_CALLBACKS_MIN_SIZE {
		return nil
	}
	copied: Host_Callbacks
	copy_len := min(int(host.struct_size), size_of(Host_Callbacks))
	mem.copy(&copied, host, copy_len)
	copied.struct_size = u32(size_of(Host_Callbacks))
	return engine_create(copied)
}

@(export, link_name = "pi_odin_engine_destroy")
pi_odin_engine_destroy :: proc "c" (engine: ^Engine) {
	if engine == nil do return
	context = engine.ctx
	engine_destroy(engine)
}

@(export, link_name = "pi_odin_view_create")
pi_odin_view_create :: proc "c" (engine: ^Engine, desc: ^Surface_Desc) -> ^View {
	if engine == nil || desc == nil || desc.struct_size < size_of(Surface_Desc) {
		return nil
	}
	context = engine.ctx
	defer free_all(context.temp_allocator)
	return view_create(engine, desc^)
}

@(export, link_name = "pi_odin_view_destroy")
pi_odin_view_destroy :: proc "c" (view: ^View) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_destroy(view)
}

@(export, link_name = "pi_odin_view_resize")
pi_odin_view_resize :: proc "c" (view: ^View, width, height, scale: f32) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_resize(view, width, height, scale)
}

@(export, link_name = "pi_odin_view_set_active")
pi_odin_view_set_active :: proc "c" (view: ^View, active: bool) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_set_active(view, active)
}

@(export, link_name = "pi_odin_view_set_live_resize")
pi_odin_view_set_live_resize :: proc "c" (view: ^View, in_live_resize: bool) {
	if view == nil do return
	context = view.ctx
	view_set_live_resize(view, in_live_resize)
}

@(export, link_name = "pi_odin_view_frame")
pi_odin_view_frame :: proc "c" (view: ^View, now_seconds: f64) -> bool {
	if view == nil do return false
	context = view.ctx
	defer free_all(context.temp_allocator)
	return view_render_frame(view, now_seconds)
}

@(export, link_name = "pi_odin_view_page_message")
pi_odin_view_page_message :: proc "c" (view: ^View, json: Str) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_handle_page_message(view, str_to_string(json))
}

@(export, link_name = "pi_odin_view_transport_open")
pi_odin_view_transport_open :: proc "c" (view: ^View) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_handle_transport_open(view)
}

@(export, link_name = "pi_odin_view_transport_recv")
pi_odin_view_transport_recv :: proc "c" (view: ^View, bytes: [^]u8, len: c.size_t, is_text: bool) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	if bytes == nil || len == 0 {
		view_handle_transport_frame(view, nil, is_text)
		return
	}
	view_handle_transport_frame(view, bytes[:len], is_text)
}

@(export, link_name = "pi_odin_view_transport_closed")
pi_odin_view_transport_closed :: proc "c" (view: ^View, close_code: c.int32_t) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_handle_transport_closed(view, close_code)
}

@(export, link_name = "pi_odin_view_pointer")
pi_odin_view_pointer :: proc "c" (view: ^View, event: ^Pointer_Event) -> bool {
	if view == nil || event == nil || event.struct_size < size_of(Pointer_Event) {
		return false
	}
	context = view.ctx
	defer free_all(context.temp_allocator)
	return view_handle_pointer(view, event^)
}

@(export, link_name = "pi_odin_view_key")
pi_odin_view_key :: proc "c" (view: ^View, event: ^Key_Event) -> bool {
	if view == nil || event == nil || event.struct_size < size_of(Key_Event) {
		return false
	}
	context = view.ctx
	defer free_all(context.temp_allocator)
	return view_handle_key(view, event^)
}

@(export, link_name = "pi_odin_view_text")
pi_odin_view_text :: proc "c" (view: ^View, utf8: Str) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_insert_text(view, str_to_string(utf8))
}

@(export, link_name = "pi_odin_view_ime_compose")
pi_odin_view_ime_compose :: proc "c" (view: ^View, marked_utf8: Str, sel_start, sel_len: c.int32_t) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_set_ime_composition(view, str_to_string(marked_utf8), sel_start, sel_len)
}

@(export, link_name = "pi_odin_view_ime_commit")
pi_odin_view_ime_commit :: proc "c" (view: ^View, committed_utf8: Str) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_commit_ime_text(view, str_to_string(committed_utf8))
}

@(export, link_name = "pi_odin_view_focus")
pi_odin_view_focus :: proc "c" (view: ^View, focused: bool) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_set_focus(view, focused)
}

@(export, link_name = "pi_odin_view_hit_test")
pi_odin_view_hit_test :: proc "c" (view: ^View, x, y: f32) -> Hit_Kind {
	if view == nil do return .None
	context = view.ctx
	return view_hit_test(view, x, y)
}

@(export, link_name = "pi_odin_view_a11y_snapshot")
pi_odin_view_a11y_snapshot :: proc "c" (view: ^View, buf: [^]u8, cap: c.size_t) -> c.size_t {
	if view == nil do return 0
	context = view.ctx
	defer free_all(context.temp_allocator)
	return view_a11y_snapshot(view, buf, cap)
}

@(export, link_name = "pi_odin_view_a11y_action")
pi_odin_view_a11y_action :: proc "c" (view: ^View, node_id: u64, action: c.int32_t) {
	if view == nil do return
	context = view.ctx
	defer free_all(context.temp_allocator)
	view_a11y_action(view, node_id, action)
}

str_to_string :: proc(s: Str) -> string {
	if s.ptr == nil || s.len == 0 {
		return ""
	}
	return string(s.ptr[:s.len])
}

string_to_str :: proc(s: string) -> Str {
	if len(s) == 0 {
		return Str{ptr = nil, len = 0}
	}
	return Str{ptr = raw_data(s), len = c.size_t(len(s))}
}
