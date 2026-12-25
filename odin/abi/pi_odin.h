#ifndef PI_ODIN_H
#define PI_ODIN_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Pi Roam Remastered — Embedded Odin UI Engine C ABI (v1)
 *
 * Design Contracts:
 * 1. Coordinate Space: All logical coordinates (`x`, `y`, `w`, `h`) are in the page's layout
 *    viewport CSS pixels (`CSS px`). `scale` is physical pixels per CSS pixel
 *    (macOS: `backingScaleFactor`, Windows: `RasterizationScale * TextScaleFactor`).
 * 2. Thread Affinity: Every entry point MUST be invoked on the host window's UI/main thread
 *    (`ISwapChainPanelNative` on WinUI 3 and `CAMetalLayer` live-resize transactions on macOS
 *    both require UI-thread affinity). Odin never blocks the UI thread and never acquires a
 *    drawable when `active == false`, occluded, minimized, or zero-sized.
 * 3. Memory Ownership: `pi_odin_str` and slice pointers are borrowed UTF-8 / byte views valid
 *    only for the duration of the synchronous C call; neither side retains the other's pointers
 *    after a call returns.
 * 4. Forward Compatibility: Every public struct begins with `uint32_t struct_size` set to
 *    `sizeof(...)` by the caller so fields may be appended without breaking binary layout.
 */
#define PI_ODIN_ABI_VERSION 1u

typedef struct pi_odin_engine pi_odin_engine;
typedef struct pi_odin_view pi_odin_view;

typedef struct pi_odin_str {
	const char *ptr;
	size_t len;
} pi_odin_str;

typedef struct pi_odin_rect {
	float x;
	float y;
	float w;
	float h;
} pi_odin_rect;

typedef enum pi_odin_surface_kind {
	PI_ODIN_SURFACE_METAL_LAYER = 1,
	PI_ODIN_SURFACE_SWAP_CHAIN_PANEL = 2,
} pi_odin_surface_kind;

typedef enum pi_odin_hit {
	PI_ODIN_HIT_NONE = 0,
	PI_ODIN_HIT_DRAG = 1,
	PI_ODIN_HIT_CONTROL = 2,
	PI_ODIN_HIT_TEXT = 3,
} pi_odin_hit;

typedef enum pi_odin_cursor {
	PI_ODIN_CURSOR_DEFAULT = 0,
	PI_ODIN_CURSOR_POINTER = 1,
	PI_ODIN_CURSOR_IBEAM = 2,
	PI_ODIN_CURSOR_RESIZE_EW = 3,
	PI_ODIN_CURSOR_RESIZE_NS = 4,
} pi_odin_cursor;

typedef struct pi_odin_surface_desc {
	uint32_t struct_size;
	pi_odin_surface_kind kind;
	/* macOS: CAMetalLayer*; Windows: WinUI 3 Microsoft.UI.Xaml.Media.DxInterop.ISwapChainPanelNative* */
	void *native_handle;
	float width;
	float height;
	float scale;
} pi_odin_surface_desc;

typedef struct pi_odin_host {
	uint32_t struct_size;
	void *user_data;

	/* Marks the host's display link / rendering hook dirty so `pi_odin_view_frame` runs next vsync. */
	void (*request_frame)(void *user_data, pi_odin_view *view);

	/* Sends a frame over the host-owned WebSocket (`/x/clickpm.odin/stream`). */
	void (*transport_send)(void *user_data, pi_odin_view *view, const uint8_t *bytes, size_t len, bool is_text);

	/*
	 * Sends a control-plane JSON message from Odin (`docs/protocol.md` §1.4):
	 * - `{"type":"navigate",...}` is forwarded to the hidden Classic WebView probe (`pi-odin`);
	 * - `{"type":"toggle"}`, `{"type":"fallback",...}`, `{"type":"backdrop",...}`, and
	 *   `{"type":"wakeup","delayMs":...}` are intercepted locally by the native host shell.
	 */
	void (*page_send)(void *user_data, pi_odin_view *view, pi_odin_str json);

	/* Reports interactive control rectangles inside the titlebar row (in CSS px) for DOM mirror & Passthrough. */
	void (*titlebar_controls)(void *user_data, pi_odin_view *view, const pi_odin_rect *rects, size_t count);

	/* Updates platform cursor shape (`NSCursor` / `InputSystemCursor`). */
	void (*set_cursor)(void *user_data, pi_odin_view *view, int32_t cursor);

	/* Reports active text caret rectangle (in CSS px) so native IME candidate popup tracks the cursor. */
	void (*ime_caret)(void *user_data, pi_odin_view *view, pi_odin_rect caret);

	/* System clipboard integration. `clipboard_get` returns total UTF-8 byte length needed. */
	void (*clipboard_set)(void *user_data, pi_odin_str text);
	size_t (*clipboard_get)(void *user_data, char *buf, size_t cap);

	/* Opens an external URL in the user's default browser. */
	void (*open_external)(void *user_data, pi_odin_str url);

	/* Notifies host accessibility bridge (`NSAccessibility` / `AutomationPeer`) that the semantic tree changed. */
	void (*a11y_changed)(void *user_data, pi_odin_view *view);

	/* Structured diagnostic logging (`0=debug, 1=info, 2=warn, 3=error`). */
	void (*log)(void *user_data, int32_t level, pi_odin_str msg);

	/* Notifies the host that Odin discarded active IME composition so OS IME cancels without committing. */
	void (*ime_cancel)(void *user_data, pi_odin_view *view);
} pi_odin_host;

typedef struct pi_odin_pointer {
	uint32_t struct_size;
	int32_t phase;        /* 0=move, 1=down, 2=up, 3=cancel, 4=wheel */
	int32_t button;       /* 0=none, 1=primary, 2=secondary, 3=middle, 4=back, 5=forward */
	int32_t pointer_type; /* 0=mouse, 1=touch, 2=pen, 3=trackpad_wheel */
	float x;
	float y;
	float dx;
	float dy;
	float pressure;
	uint32_t modifiers;   /* bit0=shift, bit1=ctrl, bit2=alt/option, bit3=meta/cmd */
	uint32_t click_count;
	double timestamp_sec;
} pi_odin_pointer;

typedef struct pi_odin_key {
	uint32_t struct_size;
	int32_t phase;        /* 1=down, 2=up */
	uint32_t key_code;
	uint32_t scan_code;
	uint32_t modifiers;
	bool is_repeat;
} pi_odin_key;

/* ABI version query (`PI_ODIN_ABI_VERSION`). */
uint32_t pi_odin_abi_version(void);

/* Shared GPU/font engine lifecycle (one per process). */
pi_odin_engine *pi_odin_engine_create(const pi_odin_host *host);
void pi_odin_engine_destroy(pi_odin_engine *engine);

/* Per-window embedded view lifecycle. */
pi_odin_view *pi_odin_view_create(pi_odin_engine *engine, const pi_odin_surface_desc *desc);
void pi_odin_view_destroy(pi_odin_view *view);

/* Geometry, visibility, and live-resize transaction coordination. */
void pi_odin_view_resize(pi_odin_view *view, float width, float height, float scale);
void pi_odin_view_set_active(pi_odin_view *view, bool active);
void pi_odin_view_set_live_resize(pi_odin_view *view, bool in_live_resize);

/* Renders if dirty or animating. Returns `true` when another vsync frame is needed immediately. */
bool pi_odin_view_frame(pi_odin_view *view, double now_seconds);

/* Control-plane message from host/Classic probe (`host`, `live`, `route`, `areas`, `theme`, `painted`). */
void pi_odin_view_page_message(pi_odin_view *view, pi_odin_str json);

/* Data-plane WebSocket lifecycle events driven by the host shell. */
void pi_odin_view_transport_open(pi_odin_view *view);
void pi_odin_view_transport_recv(pi_odin_view *view, const uint8_t *bytes, size_t len, bool is_text);
void pi_odin_view_transport_closed(pi_odin_view *view, int32_t close_code);

/* Input, IME composition (`NSTextInputClient` / `CoreTextEditContext`), focus, and titlebar hit-testing. */
bool pi_odin_view_pointer(pi_odin_view *view, const pi_odin_pointer *event);
bool pi_odin_view_key(pi_odin_view *view, const pi_odin_key *event);
void pi_odin_view_text(pi_odin_view *view, pi_odin_str utf8);
void pi_odin_view_ime_compose(pi_odin_view *view, pi_odin_str marked_utf8, int32_t sel_start, int32_t sel_len);
void pi_odin_view_ime_commit(pi_odin_view *view, pi_odin_str committed_utf8);
void pi_odin_view_focus(pi_odin_view *view, bool focused);
pi_odin_hit pi_odin_view_hit_test(pi_odin_view *view, float x, float y);

/* Accessibility snapshot serialization (`buf == NULL` or `cap < needed` returns required byte size). */
size_t pi_odin_view_a11y_snapshot(pi_odin_view *view, uint8_t *buf, size_t cap);
void pi_odin_view_a11y_action(pi_odin_view *view, uint64_t node_id, int32_t action);

#ifdef __cplusplus
}
#endif

#endif /* PI_ODIN_H */
