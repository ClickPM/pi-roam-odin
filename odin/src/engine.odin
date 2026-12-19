package pi_odin

import "base:runtime"
import "core:c"
import "core:strings"

Engine :: struct {
	ctx:  runtime.Context,
	host: Host_Callbacks,
}

View :: struct {
	ctx:                 runtime.Context,
	engine:              ^Engine,
	surface:             Surface_Desc,
	active:              bool,
	dirty:               bool,
	focused:             bool,
	in_live_resize:      bool,
	transport_connected: bool,
	last_close_code:     c.int32_t,
	titlebar_height:     f32,
	titlebar_controls:   [dynamic]Rect,
	current_route:       string,
	ime_marked:          string,
	ime_sel_start:       c.int32_t,
	ime_sel_len:         c.int32_t,
}

engine_create :: proc(host: Host_Callbacks) -> ^Engine {
	e := new(Engine)
	e.ctx = context
	e.host = host
	return e
}

engine_destroy :: proc(e: ^Engine) {
	free(e)
}

view_create :: proc(e: ^Engine, desc: Surface_Desc) -> ^View {
	v := new(View)
	v.ctx = e.ctx
	v.engine = e
	v.surface = desc
	v.titlebar_height = 52.0
	v.dirty = true
	return v
}

view_destroy :: proc(v: ^View) {
	delete(v.titlebar_controls)
	if len(v.current_route) > 0 do delete(v.current_route)
	if len(v.ime_marked) > 0 do delete(v.ime_marked)
	free(v)
}

view_mark_dirty :: proc(v: ^View) {
	if !v.dirty {
		v.dirty = true
		if v.active && v.engine.host.request_frame != nil {
			v.engine.host.request_frame(v.engine.host.user_data, v)
		}
	}
}

view_resize :: proc(v: ^View, width, height, scale: f32) {
	v.surface.width = width
	v.surface.height = height
	v.surface.scale = scale
	view_mark_dirty(v)
}

view_set_active :: proc(v: ^View, active: bool) {
	v.active = active
	if active {
		v.dirty = true
		if v.engine.host.request_frame != nil {
			v.engine.host.request_frame(v.engine.host.user_data, v)
		}
	}
}

view_render_frame :: proc(v: ^View, _now_seconds: f64) -> bool {
	// Never acquire or present swapchain textures while inactive or collapsed.
	if !v.active || v.surface.width <= 0 || v.surface.height <= 0 {
		return false
	}
	if !v.dirty {
		return false
	}
	v.dirty = false
	// Phase 1 GPU spike target: wgpu surface render pass draws here.
	return false
}

view_handle_page_message :: proc(v: ^View, msg_json: string) {
	_ = msg_json
	view_mark_dirty(v)
}

view_handle_transport_frame :: proc(v: ^View, payload: []u8, is_text: bool) {
	_ = payload
	_ = is_text
	view_mark_dirty(v)
}

view_handle_pointer :: proc(v: ^View, ev: Pointer_Event) -> bool {
	return view_hit_test(v, ev.x, ev.y) != .Drag
}

view_handle_key :: proc(_v: ^View, _ev: Key_Event) -> bool {
	return false
}

view_insert_text :: proc(v: ^View, text: string) {
	_ = text
	view_mark_dirty(v)
}

view_set_ime_composition :: proc(v: ^View, marked: string, sel_start, sel_len: c.int32_t) {
	if len(v.ime_marked) > 0 do delete(v.ime_marked)
	v.ime_marked = strings.clone(marked)
	v.ime_sel_start = sel_start
	v.ime_sel_len = sel_len
	view_mark_dirty(v)
}

view_commit_ime_text :: proc(v: ^View, text: string) {
	if len(v.ime_marked) > 0 {
		delete(v.ime_marked)
		v.ime_marked = ""
	}
	view_insert_text(v, text)
}

view_hit_test :: proc(v: ^View, x, y: f32) -> Hit_Kind {
	if y < 0 || x < 0 || x > v.surface.width || y > v.surface.height {
		return .None
	}
	if y <= v.titlebar_height {
		for rect in v.titlebar_controls {
			if x >= rect.x && x <= rect.x + rect.w && y >= rect.y && y <= rect.y + rect.h {
				return .Control
			}
		}
		return .Drag
	}
	return .Control
}
