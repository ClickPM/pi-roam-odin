package pi_odin_ui

import "core:fmt"
import proto "../proto"

// Board 7: Collaborative Content Views & Session Info Debugger
// All four views (Markdown, Canvas, HTML Widget, Session Info) open in Classic mode via
// `build_classic_fallback_card` until S2 connects real `session.info` and S8+ adds native editors.
// Each pane keys its card by `pane_idx` so split panes never collide on box IDs.

build_markdown_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_md_%d", pane_idx),
		shell_tr(sh, .Tab_Markdown),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_canvas_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_canvas_%d", pane_idx),
		shell_tr(sh, .Tab_Canvas),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_widget_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session(store.active_session_id) : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_widget_%d", pane_idx),
		shell_tr(sh, .Tab_Widget),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}

build_session_info_pane :: proc(sh: ^Shell, store: ^proto.Stream_Store, pane_idx: int) {
	target := len(store.active_session_id) > 0 ? proto.route_session_side(store.active_session_id, "pi.debug.session-info") : proto.route_home()
	build_classic_fallback_card(
		sh,
		store,
		fmt.tprintf("##fb_sinfo_%d", pane_idx),
		shell_tr(sh, .Session_Info_Title),
		shell_tr(sh, .Classic_Fallback_Body),
		target,
	)
}
