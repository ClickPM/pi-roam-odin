#include "CPiOdin.h"

#ifndef PI_ODIN_STATIC

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void pi_odin_shim_clear(void *metal_layer, float w, float h, float scale, bool dark, bool translucent,
	bool live_resize, uint64_t *drawables);

typedef struct shim_engine {
	pi_odin_host host;
} shim_engine;

typedef struct shim_view {
	shim_engine *engine;
	void *native_handle;
	float w;
	float h;
	float scale;
	bool active;
	bool dirty;
	bool focused;
	bool live_resize;
	bool transport_connected;
	bool dark;
	bool translucent;
	bool live;
	int32_t close_code;
	float titlebar_height;
	bool has_control;
	bool controls_reported;
	pi_odin_rect control;
	bool control_pressed;
	int32_t last_cursor;
	uint64_t frames;
	uint64_t drawables;
	char *marked;
} shim_view;

static void shim_log(shim_engine *engine, int32_t level, const char *message) {
	if (engine->host.log) {
		pi_odin_str s = {message, strlen(message)};
		engine->host.log(engine->host.user_data, level, s);
	}
}

static void shim_page_send(shim_view *view, const char *json) {
	pi_odin_host *host = &view->engine->host;
	if (host->page_send) {
		pi_odin_str s = {json, strlen(json)};
		host->page_send(host->user_data, (pi_odin_view *)view, s);
	}
}


static void shim_mark_dirty(shim_view *view) {
	if (!view->dirty) {
		view->dirty = true;
		pi_odin_host *host = &view->engine->host;
		if (view->active && host->request_frame) host->request_frame(host->user_data, (pi_odin_view *)view);
	}
}

static void shim_update_control(shim_view *view) {
	pi_odin_rect old = view->control;
	bool had = view->has_control;
	view->has_control = view->w >= 240.0f;
	if (view->has_control) {
		view->control = (pi_odin_rect){view->w - 16.0f - 112.0f, 12.0f, 112.0f, 28.0f};
	} else {
		view->control = (pi_odin_rect){0, 0, 0, 0};
	}
	bool changed = had != view->has_control || memcmp(&old, &view->control, sizeof(old)) != 0;
	bool report = changed || !view->controls_reported;
	pi_odin_host *host = &view->engine->host;
	if (report && host->titlebar_controls) {
		host->titlebar_controls(host->user_data, (pi_odin_view *)view, view->has_control ? &view->control : NULL,
			view->has_control ? 1 : 0);
		view->controls_reported = true;
	}
	if (report && host->a11y_changed) host->a11y_changed(host->user_data, (pi_odin_view *)view);
}

static bool shim_in_control(shim_view *view, float x, float y) {
	return view->has_control && x >= view->control.x && x <= view->control.x + view->control.w &&
		y >= view->control.y && y <= view->control.y + view->control.h;
}

uint32_t pi_odin_abi_version(void) { return PI_ODIN_ABI_VERSION; }

pi_odin_engine *pi_odin_engine_create(const pi_odin_host *host) {
	const size_t min_size = offsetof(pi_odin_host, ime_cancel);
	if (host == NULL || host->struct_size < min_size) return NULL;
	shim_engine *engine = calloc(1, sizeof(shim_engine));
	if (!engine) return NULL;
	size_t copy_len = host->struct_size < sizeof(pi_odin_host) ? host->struct_size : sizeof(pi_odin_host);
	memcpy(&engine->host, host, copy_len);
	engine->host.struct_size = (uint32_t)sizeof(pi_odin_host);
	shim_log(engine, 1, "pi_odin shim engine (ABI v1)");
	return (pi_odin_engine *)engine;
}

void pi_odin_engine_destroy(pi_odin_engine *engine) { free(engine); }

pi_odin_view *pi_odin_view_create(pi_odin_engine *engine, const pi_odin_surface_desc *desc) {
	if (engine == NULL || desc == NULL || desc->struct_size < sizeof(pi_odin_surface_desc)) return NULL;
	if (desc->kind != PI_ODIN_SURFACE_METAL_LAYER && desc->kind != PI_ODIN_SURFACE_SWAP_CHAIN_PANEL) return NULL;
	if (desc->native_handle == NULL) return NULL;
	shim_view *view = calloc(1, sizeof(shim_view));
	if (!view) return NULL;
	view->engine = (shim_engine *)engine;
	view->native_handle = desc->native_handle;
	view->w = desc->width;
	view->h = desc->height;
	view->scale = desc->scale;
	view->dirty = true;
	view->titlebar_height = 52.0f;
	view->dark = true;
	view->translucent = true;
	view->last_cursor = PI_ODIN_CURSOR_DEFAULT;
	view->has_control = view->w >= 240.0f;
	if (view->has_control) view->control = (pi_odin_rect){view->w - 16.0f - 112.0f, 12.0f, 112.0f, 28.0f};
	view->controls_reported = false;
	return (pi_odin_view *)view;
}

void pi_odin_view_destroy(pi_odin_view *opaque) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	free(view->marked);
	free(view);
}

void pi_odin_view_resize(pi_odin_view *opaque, float width, float height, float scale) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	view->w = width;
	view->h = height;
	view->scale = scale;
	shim_update_control(view);
	shim_mark_dirty(view);
}

void pi_odin_view_set_active(pi_odin_view *opaque, bool active) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	view->active = active;
	if (active) {
		view->dirty = true;
		pi_odin_host *host = &view->engine->host;
		if (host->request_frame) host->request_frame(host->user_data, (pi_odin_view *)view);
	}
}

void pi_odin_view_set_live_resize(pi_odin_view *opaque, bool in_live_resize) {
	shim_view *view = (shim_view *)opaque;
	if (view) view->live_resize = in_live_resize;
}

bool pi_odin_view_frame(pi_odin_view *opaque, double now_seconds) {
	(void)now_seconds;
	shim_view *view = (shim_view *)opaque;
	if (!view || !view->active || view->w <= 0 || view->h <= 0 || !view->dirty) return false;
	view->dirty = false;
	view->frames++;
	pi_odin_shim_clear(view->native_handle, view->w, view->h, view->scale, view->dark, view->translucent,
		view->live_resize, &view->drawables);
	return false;
}

void pi_odin_view_page_message(pi_odin_view *opaque, pi_odin_str json) {
	shim_view *view = (shim_view *)opaque;
	if (!view || !json.ptr) return;
	char *text = strndup(json.ptr, json.len);
	if (!text) return;
	if (strstr(text, "\"type\":\"host\"") || strstr(text, "\"type\": \"host\"")) {
		if (strstr(text, "\"dark\":false") || strstr(text, "\"dark\": false")) view->dark = false;
		if (strstr(text, "\"dark\":true") || strstr(text, "\"dark\": true")) view->dark = true;
		if (strstr(text, "\"backdrop\":\"none\"") || strstr(text, "\"backdrop\": \"none\"")) view->translucent = false;
		if (strstr(text, "\"backdrop\":\"vibrancy\"") || strstr(text, "\"backdrop\": \"vibrancy\"") ||
			strstr(text, "\"backdrop\":\"mica\"") || strstr(text, "\"backdrop\": \"mica\"") ||
			strstr(text, "\"backdrop\":\"acrylic\"") || strstr(text, "\"backdrop\": \"acrylic\"")) view->translucent = true;
	}
	if (strstr(text, "\"type\":\"theme\"") || strstr(text, "\"type\": \"theme\"")) {
		if (strstr(text, "\"resolved\":\"light\"") || strstr(text, "\"resolved\": \"light\"")) view->dark = false;
		if (strstr(text, "\"resolved\":\"dark\"") || strstr(text, "\"resolved\": \"dark\"")) view->dark = true;
	}
	if (strstr(text, "\"type\":\"live\"") || strstr(text, "\"type\": \"live\"")) view->live = true;
	free(text);
	shim_mark_dirty(view);
}

void pi_odin_view_transport_open(pi_odin_view *opaque) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	view->transport_connected = true;
	pi_odin_host *host = &view->engine->host;
	static const char sub[] = "{\"kind\":\"sub\",\"subId\":\"s1\",\"topic\":\"sessions.list\",\"params\":{}}";
	if (host->transport_send) host->transport_send(host->user_data, (pi_odin_view *)view, (const uint8_t *)sub, sizeof(sub) - 1, true);
	shim_mark_dirty(view);
}

void pi_odin_view_transport_recv(pi_odin_view *opaque, const uint8_t *bytes, size_t len, bool is_text) {
	shim_view *view = (shim_view *)opaque;
	if (!view || !bytes) return;
	if (is_text) {
		char *text = strndup((const char *)bytes, len);
		if (text) {
			if (strstr(text, "\"kind\":\"hello\"") && !strstr(text, "\"v\":1") && !strstr(text, "\"v\": 1")) {
				shim_page_send(view, "{\"type\":\"fallback\",\"reason\":\"protocol version mismatch\"}");
			}
			free(text);
		}
	}
	shim_mark_dirty(view);
}

void pi_odin_view_transport_closed(pi_odin_view *opaque, int32_t close_code) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	view->transport_connected = false;
	view->close_code = close_code;
	shim_mark_dirty(view);
}

bool pi_odin_view_pointer(pi_odin_view *opaque, const pi_odin_pointer *event) {
	shim_view *view = (shim_view *)opaque;
	if (!view || !event || event->struct_size < sizeof(pi_odin_pointer)) return false;
	pi_odin_hit hit = pi_odin_view_hit_test(opaque, event->x, event->y);
	bool on_control = hit == PI_ODIN_HIT_CONTROL && shim_in_control(view, event->x, event->y);
	pi_odin_host *host = &view->engine->host;
	if (event->phase == 0 && host->set_cursor) {
		int32_t cursor = on_control ? PI_ODIN_CURSOR_POINTER : PI_ODIN_CURSOR_DEFAULT;
		if (cursor != view->last_cursor) {
			view->last_cursor = cursor;
			host->set_cursor(host->user_data, (pi_odin_view *)view, cursor);
		}
	}
	if (event->phase == 1 && event->button == 1 && on_control) view->control_pressed = true;
	if (event->phase == 2 && event->button == 1) {
		if (view->control_pressed && on_control) shim_page_send(view, "{\"type\":\"toggle\"}");
		view->control_pressed = false;
	}
	if (event->phase == 3) view->control_pressed = false;
	return hit == PI_ODIN_HIT_CONTROL || hit == PI_ODIN_HIT_TEXT;
}

bool pi_odin_view_key(pi_odin_view *opaque, const pi_odin_key *event) {
	(void)opaque;
	(void)event;
	return false;
}

void pi_odin_view_text(pi_odin_view *opaque, pi_odin_str utf8) {
	(void)utf8;
	shim_view *view = (shim_view *)opaque;
	if (view) shim_mark_dirty(view);
}

void pi_odin_view_ime_compose(pi_odin_view *opaque, pi_odin_str marked_utf8, int32_t sel_start, int32_t sel_len) {
	(void)sel_start;
	(void)sel_len;
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	free(view->marked);
	view->marked = marked_utf8.ptr ? strndup(marked_utf8.ptr, marked_utf8.len) : NULL;
	pi_odin_host *host = &view->engine->host;
	if (host->ime_caret) {
		pi_odin_rect caret = {24.0f, view->h - 48.0f, 1.0f, 20.0f};
		host->ime_caret(host->user_data, (pi_odin_view *)view, caret);
	}
	shim_mark_dirty(view);
}

void pi_odin_view_ime_commit(pi_odin_view *opaque, pi_odin_str committed_utf8) {
	(void)committed_utf8;
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	free(view->marked);
	view->marked = NULL;
	shim_mark_dirty(view);
}

void pi_odin_view_focus(pi_odin_view *opaque, bool focused) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return;
	view->focused = focused;
	shim_mark_dirty(view);
}

pi_odin_hit pi_odin_view_hit_test(pi_odin_view *opaque, float x, float y) {
	shim_view *view = (shim_view *)opaque;
	if (!view || y < 0 || x < 0 || x > view->w || y > view->h) return PI_ODIN_HIT_NONE;
	if (y <= view->titlebar_height) {
		if (shim_in_control(view, x, y)) return PI_ODIN_HIT_CONTROL;
		return PI_ODIN_HIT_DRAG;
	}
	return PI_ODIN_HIT_CONTROL;
}

size_t pi_odin_view_a11y_snapshot(pi_odin_view *opaque, uint8_t *buf, size_t cap) {
	shim_view *view = (shim_view *)opaque;
	if (!view) return 0;
	char json[1024];
	int needed;
	if (view->has_control) {
		needed = snprintf(json, sizeof(json),
			"{\"v\":1,\"nodes\":[{\"id\":1,\"parent\":0,\"role\":\"group\",\"label\":\"Pi Roam Remastered\",\"x\":0,\"y\":0,\"w\":%.2f,\"h\":%.2f},{\"id\":2,\"parent\":1,\"role\":\"button\",\"label\":\"Switch to Classic\",\"x\":%.2f,\"y\":%.2f,\"w\":%.2f,\"h\":%.2f}]}",
			(double)view->w, (double)view->h, (double)view->control.x, (double)view->control.y,
			(double)view->control.w, (double)view->control.h);
	} else {
		needed = snprintf(json, sizeof(json),
			"{\"v\":1,\"nodes\":[{\"id\":1,\"parent\":0,\"role\":\"group\",\"label\":\"Pi Roam Remastered\",\"x\":0,\"y\":0,\"w\":%.2f,\"h\":%.2f}]}",
			(double)view->w, (double)view->h);
	}
	if (needed < 0) return 0;
	if ((size_t)needed >= sizeof(json)) return 0;
	if (buf && cap >= (size_t)needed) memcpy(buf, json, (size_t)needed);
	return (size_t)needed;
}

void pi_odin_view_a11y_action(pi_odin_view *opaque, uint64_t node_id, int32_t action) {
	shim_view *view = (shim_view *)opaque;
	if (view && node_id == 2 && action == 1) shim_page_send(view, "{\"type\":\"toggle\"}");
}

uint64_t pi_odin_shim_view_frames(pi_odin_view *opaque) {
	shim_view *view = (shim_view *)opaque;
	return view ? view->frames : 0;
}

uint64_t pi_odin_shim_view_drawables(pi_odin_view *opaque) {
	shim_view *view = (shim_view *)opaque;
	return view ? view->drawables : 0;
}

#else
typedef int pi_odin_static_mode_empty_translation_unit;
#endif
