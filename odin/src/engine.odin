package pi_odin

import "base:runtime"
import "core:c"
import "core:fmt"
import a11y "a11y"
import gpu "gpu"
import proto "proto"
import ui "ui"

// Pi Roam Remastered Core Engine & On-Demand Dirty-Frame View Scheduler.
// Strictly enforces 0% GPU work in Classic mode (`active == false`), zero-sized views, and idle frames.

Engine :: struct {
	ctx:     runtime.Context,
	host:    Host_Callbacks,
	gpu_ctx: gpu.Gpu_Context,
}

GPU_FRAME_RETRY_MAX :: 3
ATLAS_CATCHUP_MAX   :: 1

View :: struct {
	ctx:                 runtime.Context,
	engine:              ^Engine,
	surface:             Surface_Desc,
	gpu_surface:         gpu.Gpu_Surface,

	active:              bool,
	dirty:               bool,
	was_animating:       bool,
	focused:             bool,
	in_live_resize:      bool,
	last_close_code:     c.int32_t,
	gpu_retry_count:     int,
	atlas_catchup_count: int,

	store:               proto.Stream_Store,
	subs:                Subscription_Manager,
	shell:               ui.Shell,
	a11y_tree:           a11y.Tree,

	// Diagnostics / testing counters & hook
	frames_rendered:     u64,
	gpu_presents:        u64,
	test_gpu_render_fn:  proc(v: ^View) -> gpu.Gpu_Frame_Result,
}

engine_create :: proc(host: Host_Callbacks) -> ^Engine {
	e := new(Engine)
	e.ctx = context
	e.host = host
	gpu.gpu_context_init(&e.gpu_ctx)
	if e.host.log != nil {
		gpu.gpu_set_log_callback(engine_gpu_log_cb, e)
	}
	return e
}

engine_destroy :: proc(e: ^Engine) {
	gpu.gpu_set_log_callback(nil, nil)
	gpu.gpu_context_destroy(&e.gpu_ctx)
	free(e)
}

@(private)
engine_gpu_log_cb :: proc(user_data: rawptr, level: i32, msg: string) {
	e := (^Engine)(user_data)
	if e == nil || e.host.log == nil || len(msg) == 0 do return
	e.host.log(e.host.user_data, c.int32_t(level), string_to_str(msg))
}

view_create :: proc(e: ^Engine, desc: Surface_Desc) -> ^View {
	v := new(View)
	v.ctx = e.ctx
	v.engine = e
	v.surface = desc
	if v.surface.scale <= 0 {
		v.surface.scale = 1.0
	}

	proto.store_init(&v.store)
	sub_manager_init(&v.subs, ENABLED_TOPICS)
	ui.shell_init(&v.shell, v.surface.width, v.surface.height, v.surface.scale)
	v.shell.measure_fn = view_measure_text_cb
	v.shell.measure_ud = v

	v.gpu_surface = gpu.gpu_surface_create(
		&e.gpu_ctx,
		i32(desc.kind),
		desc.native_handle,
		v.surface.width,
		v.surface.height,
		v.surface.scale,
	)

	// Perform initial headless layout so hit-test, titlebar rects, and a11y tree are valid immediately.
	v.dirty = true
	if v.surface.width > 0 && v.surface.height > 0 {
		ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, 0, advance_clock = false)
		flush_shell_effects(v)
	}
	return v
}

view_destroy :: proc(v: ^View) {
	gpu.gpu_surface_destroy(&v.gpu_surface)
	a11y.tree_destroy(&v.a11y_tree)
	ui.shell_destroy(&v.shell)
	sub_manager_destroy(&v.subs)
	proto.store_destroy(&v.store)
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
	s := scale > 0 ? scale : (v.surface.scale > 0 ? v.surface.scale : 1.0)
	v.surface.width = width
	v.surface.height = height
	v.surface.scale = s
	v.shell.win_w = max(width, 0.0)
	v.shell.win_h = max(height, 0.0)
	v.shell.dpi_scale = s
	// Craft: propagate host live-resize state into the UI context so every continuous
	// animation (scroll easing, hover tweens, popup reveals) snaps 1:1 while dragging.
	v.shell.ui.in_live_resize = v.in_live_resize

	if width > 0 && height > 0 {
		gpu.gpu_surface_configure(&v.engine.gpu_ctx, &v.gpu_surface, width, height, s)
		ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
		flush_shell_effects(v)
	} else {
		sync_subscriptions(v)
	}
	view_mark_dirty(v)
}

view_set_active :: proc(v: ^View, active: bool) {
	was_active := v.active
	v.active = active
	if active {
		// Host timers may have been cancelled while inactive (e.g., Windows minimize);
		// clear the cached wakeup deadline so the next frame re-emits any active timer.
		v.shell.scheduled_wakeup_at_s = 0
		if !was_active && v.surface.width > 0 && v.surface.height > 0 {
			// Ensure titlebar control regions are synchronized immediately upon entering Remastered mode.
			v.shell.titlebar.last_reported = v.shell.titlebar.last_reported
			report_titlebar_controls(v)
		}
		v.dirty = true
		if v.engine.host.request_frame != nil {
			v.engine.host.request_frame(v.engine.host.user_data, v)
		}
	} else {
		v.was_animating = false
		v.gpu_retry_count = 0
		v.atlas_catchup_count = 0
		// Leaving Remastered for Classic clears pending navigate tracking so Classic jumps are always followed.
		proto.store_clear_pending_navigates(&v.store)
		// Switching to Classic mode or hiding the window immediately flushes any pending delayed decline.
		ui.shell_flush_pending_decline(&v.shell, &v.store)
		flush_shell_effects(v)
	}
}

view_set_live_resize :: proc(v: ^View, in_live_resize: bool) {
	v.in_live_resize = in_live_resize
	v.shell.ui.in_live_resize = in_live_resize
	if in_live_resize {
		view_mark_dirty(v)
	}
}

view_set_language_pref :: proc(v: ^View, pref: ui.Language_Pref) {
	if v == nil do return
	context = v.ctx
	ui.shell_set_language_pref(&v.shell, pref)
	if v.surface.width > 0 && v.surface.height > 0 {
		ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
		flush_shell_effects(v)
	}
	view_mark_dirty(v)
}

view_start_inbox_decline :: proc(v: ^View, item_id: string) {
	if v == nil do return
	context = v.ctx
	ui.shell_start_inbox_decline(&v.shell, &v.store, item_id)
	flush_shell_effects(v)
}

view_undo_inbox_decline :: proc(v: ^View) {
	if v == nil do return
	context = v.ctx
	ui.shell_undo_inbox_decline(&v.shell)
	flush_shell_effects(v)
}

view_retry_inbox_decline :: proc(v: ^View) {
	if v == nil do return
	context = v.ctx
	ui.shell_retry_inbox_decline(&v.shell, &v.store)
	flush_shell_effects(v)
}

// Reconciles the outcome of a rendered frame with retry and atlas-catchup budgets (SD-E E4):
// - Transient GPU acquire failures (`.Needs_Retry`: Outdated/Lost/Timeout) keep `v.dirty = true`
//   for up to `GPU_FRAME_RETRY_MAX` (3) consecutive retries; once exhausted, `v.dirty` is cleared
//   to `false` so future `view_mark_dirty` calls can still schedule frames.
// - Mid-frame font atlas exhaustion (`atlas_needs_reset`) schedules at most `ATLAS_CATCHUP_MAX` (1)
//   catchup frame; if a single frame still overflows after a fresh reset, it stops requesting frames.
view_apply_render_result :: proc(v: ^View, res: gpu.Gpu_Frame_Result, atlas_needs_reset: bool) {
	switch res {
	case .Presented:
		v.gpu_presents += 1
		v.gpu_retry_count = 0
	case .Needs_Retry:
		if v.gpu_retry_count < GPU_FRAME_RETRY_MAX {
			v.gpu_retry_count += 1
			v.dirty = true
		} else {
			v.gpu_retry_count = 0
			v.dirty = false
		}
		return
	case .Skipped:
		v.gpu_retry_count = 0
	}

	if atlas_needs_reset {
		if v.atlas_catchup_count < ATLAS_CATCHUP_MAX {
			v.atlas_catchup_count += 1
			v.dirty = true
		}
	} else {
		v.atlas_catchup_count = 0
	}
}

// Strict on-demand dirty-frame rendering:
// - NEVER acquires or presents swapchain textures when `active == false`, zero-sized, or clean & idle.
// - Returns `true` ONLY when an active animation, GPU retry, or atlas catchup needs the next vsync;
//   otherwise returns `false`.
view_render_frame :: proc(v: ^View, now_seconds: f64) -> bool {
	if !v.active || v.surface.width <= 0 || v.surface.height <= 0 {
		return false
	}

	wakeup_due := ui.shell_is_wakeup_due(&v.shell, now_seconds)
	animating := ui.shell_needs_next_frame(&v.shell, now_seconds)
	if !v.dirty && !animating && !wakeup_due {
		if !v.was_animating && ui.shell_reschedule_early_wakeup(&v.shell, now_seconds) {
			flush_shell_effects(v)
		}
		v.was_animating = false
		return false
	}

	// S7-B B10: When only the 150ms Changes dwell wakeup is due and nothing else needs a visual frame,
	// dispatch any eligible `git.patch` requests (or re-arm the next dwell deadline) with ZERO visual frames!
	if !v.dirty && !animating && wakeup_due && !ui.shell_has_non_changes_wakeup_due(&v.shell, now_seconds) {
		_ = ui.shell_tick_changes_dwell(&v.shell, &v.store, now_seconds)
		flush_shell_effects(v)
		if !v.dirty {
			v.was_animating = false
			return false
		}
	}

	v.dirty = false
	gpu.font_atlas_begin_frame(&v.engine.gpu_ctx.font)
	ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, now_seconds, advance_clock = true)
	flush_shell_effects(v)

	v.frames_rendered += 1
	gpu_res: gpu.Gpu_Frame_Result = .Skipped
	if v.test_gpu_render_fn != nil {
		gpu_res = v.test_gpu_render_fn(v)
	} else if !v.gpu_surface.headless {
		gpu_res = gpu.gpu_surface_render_frame(&v.engine.gpu_ctx, &v.gpu_surface, &v.shell.draw_list)
	}
	view_apply_render_result(v, gpu_res, v.engine.gpu_ctx.font.needs_reset)

	// Re-check whether an active animation (e.g., 100ms popup reveal, newly opened submenu, toast reveal)
	// or a scheduled retry/catchup requires another immediate vsync frame. Idle/static views strictly return `false`.
	more := ui.shell_needs_next_frame(&v.shell, now_seconds) || v.dirty
	v.was_animating = more
	return more
}

// Headless offscreen GPU render-and-readback helper for visual review tooling and tests.
// Renders `v.shell.draw_list` through the exact production `vendor:wgpu` pipeline into `out_rgba`.
view_render_offscreen_rgba :: proc(v: ^View, backdrop_rgba: [4]f32, out_rgba: []u8) -> (width_px: u32, height_px: u32, ok: bool) {
	if v == nil || v.engine == nil || v.surface.width <= 0 || v.surface.height <= 0 {
		return 0, 0, false
	}
	phys := gpu.physical_pixels(v.surface.width, v.surface.height, v.surface.scale)
	ok = gpu.gpu_render_offscreen_rgba(&v.engine.gpu_ctx, &v.shell.draw_list, phys.width_px, phys.height_px, backdrop_rgba, out_rgba)
	return phys.width_px, phys.height_px, ok
}

// ============================================================================
// Control Plane (`pi_odin_view_page_message`)
// ============================================================================

view_handle_page_message :: proc(v: ^View, msg_json: string) {
	ev := proto.parse_page_message(&v.store, msg_json)
	switch ev.kind {
	case .None:
		return

	case .Invalid_JSON:
		host_log(v, 2, fmt.tprintf("Invalid JSON in page message (%d bytes)", len(msg_json)))
		return

	case .Host_Changed:
		v.shell.backdrop = v.store.host_ctx.backdrop
		if len(v.store.theme_resolved) == 0 {
			ui.shell_sync_appearance(&v.shell, v.store.host_ctx.dark)
		}
		if v.surface.width > 0 && v.surface.height > 0 {
			ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
			flush_shell_effects(v)
		}
		view_mark_dirty(v)

	case .Live:
		host_log(v, 1, "Classic probe reported live")
		view_mark_dirty(v)

	case .Route_Changed:
		if v.store.route_kind == .Coding_Session {
			rt := proto.resolve_coding_route_target(&v.store)
			if rt.kind == .Session {
				proto.store_set_active_session(&v.store, rt.id)
			} else {
				// Route explicitly points elsewhere (unresolved ID, project, or root): never retain stale active session.
				proto.store_set_active_session(&v.store, "")
			}
		}
		ui.shell_on_route_or_session_changed(&v.shell, &v.store)
		flush_ime_cancel(v)
		sync_subscriptions(v)
		view_mark_dirty(v)

	case .Areas_Changed:
		if v.surface.width > 0 && v.surface.height > 0 {
			ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
			flush_shell_effects(v)
		}
		view_mark_dirty(v)

	case .Theme_Changed:
		ui.shell_sync_appearance(&v.shell, ev.theme_resolved != "light")
		view_mark_dirty(v)

	case .Painted:
		host_log(v, 0, "Classic probe reported painted")
	}
}

// ============================================================================
// Data Plane (`/x/clickpm.odin/stream`)
// ============================================================================

@(private)
view_teardown_transport :: proc(v: ^View) {
	ui.shell_handle_transport_closed(&v.shell, &v.store)
	sub_manager_on_disconnect(&v.subs)
	proto.store_reset_transport(&v.store, connected = false)
}

view_handle_transport_open :: proc(v: ^View) {
	// Hosts replace WebSocket connections on reload without reporting the old socket closed
	// (macOS `HostTransport.start(..., notify: false)`, Windows `OdinTransport.Connect`).
	if v.store.connected || v.store.hello_received || v.store.hello_valid || len(v.store.pending_calls) > 0 || sub_manager_has_active(&v.subs) {
		view_teardown_transport(v)
	}
	proto.store_reset_transport(&v.store, connected = true)
	host_log(v, 1, "Stream transport opened; awaiting hello handshake")
	view_mark_dirty(v)
}

view_handle_transport_closed :: proc(v: ^View, close_code: c.int32_t) {
	v.last_close_code = close_code
	view_teardown_transport(v)
	host_log(v, 2, fmt.tprintf("Stream transport closed (code=%d)", close_code))
	view_mark_dirty(v)
}

view_handle_transport_frame :: proc(v: ^View, payload: []u8, is_text: bool) {
	ev := proto.parse_stream_frame(&v.store, payload, is_text)
	switch ev.kind {
	case .None:
		return

	case .Invalid_JSON:
		host_log(v, 2, fmt.tprintf("Invalid JSON in stream frame (%d bytes)", len(payload)))
		return

	case .Hello_Incompatible:
		host_log(v, 3, fmt.tprintf("Stream handshake rejected: %s", ev.reason))
		fb := proto.build_page_fallback(ev.reason)
		defer delete(fb)
		host_page_send(v, fb)
		view_mark_dirty(v)

	case .Hello_OK:
		host_log(v, 1, fmt.tprintf("Stream hello verified (v=%d, p4=%s)", v.store.protocol_v, v.store.p4_version))
		ui.shell_on_hello_received(&v.shell, &v.store)
		sync_subscriptions(v)
		view_mark_dirty(v)

	case .Sessions_Updated:
		// J4: Migrate any early drafts stored under `session:<project>` into `new:<project>`
		// even if the user left that project route before `sessions.list` became ready.
		ui.shell_migrate_project_drafts(&v.shell, &v.store)
		if v.store.route_kind == .Coding_Session {
			rt := proto.resolve_coding_route_target(&v.store)
			switch rt.kind {
			case .Session:
				if rt.id != v.store.active_session_id {
					proto.store_set_active_session(&v.store, rt.id)
					ui.shell_on_route_or_session_changed(&v.shell, &v.store)
				}
			case .Project_Workspace:
				if len(v.store.active_session_id) > 0 {
					proto.store_set_active_session(&v.store, "")
				}
				ui.shell_on_route_or_session_changed(&v.shell, &v.store)
			case .Root_New_Session:
				if len(v.store.sessions) > 0 && ui.shell_composer_is_empty(&v.shell) {
					for row in v.store.sessions {
						if !row.archived && len(row.id) > 0 {
							proto.store_set_active_session(&v.store, row.id)
							ui.shell_on_route_or_session_changed(&v.shell, &v.store)
							break
						}
					}
				}
			case .Unresolved_Id, .None:
				if len(v.store.active_session_id) > 0 {
					proto.store_set_active_session(&v.store, "")
					ui.shell_on_route_or_session_changed(&v.shell, &v.store)
				}
			}
		} else if len(v.store.active_session_id) == 0 && len(v.store.sessions) > 0 && ui.shell_composer_is_empty(&v.shell) {
			for row in v.store.sessions {
				if !row.archived && len(row.id) > 0 {
					proto.store_set_active_session(&v.store, row.id)
					break
				}
			}
		}
		sync_subscriptions(v)
		ui.shell_on_sessions_updated(&v.shell, &v.store)
		flush_ime_cancel(v)
		if v.shell.palette.open {
			ui.palette_rebuild_entries(&v.shell.palette, &v.store, &v.shell.catalog, &v.shell.i18n)
		}
		view_mark_dirty(v)

	case .Inbox_Updated:
		ui.shell_on_inbox_updated(&v.shell, &v.store, ev.is_snapshot)
		flush_ime_cancel(v)
		view_mark_dirty(v)

	case .Git_Updated:
		ui.shell_on_git_status_updated(&v.shell, &v.store)
		flush_shell_effects(v)
		sync_subscriptions(v)
		view_mark_dirty(v)

	case .Models_Updated:
		ui.shell_on_models_updated(&v.shell, &v.store)
		view_mark_dirty(v)

	case .Transcript_Updated:
		ui.shell_on_transcript_updated(&v.shell, &v.store, ev.is_snapshot)
		view_mark_dirty(v)

	case .Files_Updated:
		ui.shell_on_files_tree_updated(&v.shell, &v.store, ev.is_snapshot)
		flush_shell_effects(v)
		view_mark_dirty(v)

	case .File_Content_Loaded,
		.Terminals_Updated, .Session_Info_Updated, .Home_Updated, .Settings_Updated, .Dock_Updated:
		view_mark_dirty(v)

	case .Preferences_Updated:
		pref: ui.Language_Pref = .En
		if len(v.store.pref_language) == 0 {
			pref = .System
		} else if v.store.pref_language == "zh-Hans" {
			pref = .Zh_Hans
		} else {
			// English or any unsupported upstream language tag displays English without writing back.
			pref = .En
		}
		ui.shell_set_language_pref(&v.shell, pref)
		ui.shell_clear_pref_lang_error(&v.shell)
		if v.surface.width > 0 && v.surface.height > 0 {
			ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
			flush_shell_effects(v)
		}
		view_mark_dirty(v)

	case .Session_Created:
		proto.store_ensure_created_session(&v.store, ev.created_id, ev.call_target_id)
		// Account modal sits on top of the underlying page without changing origin.
		base_route, base_kind := proto.effective_base_route(&v.store, context.temp_allocator)
		still_on_origin := (base_kind == .Start_Project &&
			proto.extract_new_session_project_id(base_route, v.store.root_workspace) == ev.call_target_id) ||
			(base_kind == .Coding_Session && len(v.store.active_session_id) == 0 &&
				((len(ev.call_target_id) == 0 && len(proto.extract_coding_route_session_id(base_route, v.store.root_workspace)) == 0) ||
					(len(ev.call_target_id) > 0 && proto.extract_coding_route_session_id(base_route, v.store.root_workspace) == ev.call_target_id)))
		if still_on_origin {
			if len(ev.created_route) > 0 {
				proto.store_set_route(&v.store, ev.created_route)
				proto.store_record_pending_navigate(&v.store, ev.created_route)
				nav := proto.build_page_navigate(ev.created_route)
				defer delete(nav)
				host_page_send(v, nav)
			}
			if len(ev.created_id) > 0 {
				ui.panes_open_tab(&v.shell.panes, .Chat, 0)
				proto.store_set_active_session(&v.store, ev.created_id)
				ui.shell_on_route_or_session_changed(&v.shell, &v.store)
				flush_ime_cancel(v)
				sync_subscriptions(v)
			}
		}
		if v.shell.palette.open {
			ui.palette_rebuild_entries(&v.shell.palette, &v.store, &v.shell.catalog, &v.shell.i18n)
		}
		view_mark_dirty(v)

	case .Call_Result:
		ui.shell_handle_call_result(
			&v.shell,
			&v.store,
			ev.call_id,
			ev.call_kind,
			ev.call_decision,
			ev.call_target_id,
			ev.call_restart_needed,
			ev.call_withdraw_result,
			ev.call_text,
			ev.call_returned,
			ev.call_stop_error,
			ev.call_search_files,
			ev.call_search_partial,
			ev.call_file_path,
			ev.call_hidden,
			ev.call_list_path,
			ev.call_list_has_total,
			ev.call_list_total,
			ev.call_list_entries,
			ev.call_info_path,
			ev.call_info_kind,
			ev.call_info_size,
			ev.call_patch_text,
			ev.call_patch_cut,
		)
		flush_shell_effects(v)
		view_mark_dirty(v)

	case .Sub_Error:
		host_log(v, 2, fmt.tprintf("Stream subscription error (%s/%s): %s", proto.topic_name(ev.topic), ev.error_code, ev.error_message))
		frames := make([dynamic]string, context.temp_allocator)
		sub_manager_on_sub_error(&v.subs, ev.topic, ev.sub_id, &frames)
		for f in frames {
			host_transport_send_text(v, f)
			delete(f)
		}
		if ev.topic == .Models_List {
			ui.shell_on_models_updated(&v.shell, &v.store)
		}
		view_mark_dirty(v)

	case .Call_Error:
		if !(ev.call_kind == .Files_Search && ev.error_code == "cancelled") {
			host_log(v, 2, fmt.tprintf("Stream call error (%s): %s", ev.error_code, ev.error_message))
		}
		if (ev.call_kind == .Send_Message || ev.call_kind == .Create_Session) && len(ev.call_text) > 0 {
			ui.shell_record_failed_draft(&v.shell, &v.store, ev.call_target_is_new, ev.call_target_id, ev.call_text, ev.call_send_seq)
		}
		if ev.call_kind == .Files_Read {
			// K4: File read errors are shown inline with a Retry button in FilesPane.
			view_mark_dirty(v)
			return
		}
		if !ui.shell_handle_call_error(&v.shell, &v.store, ev.call_id, ev.call_kind, ev.call_decision, ev.error_message, ev.call_target_id, ev.error_code, ev.call_file_path, ev.call_hidden) {
			msg := ui.shell_tr_fmt(&v.shell, .Status_Operation_Failed, {{key = "message", value = ev.error_message}})
			ui.shell_show_toast(&v.shell, msg)
		}
		view_mark_dirty(v)
	}
}

// ============================================================================
// Input, IME, Focus, Hit-Testing, and Accessibility
// ============================================================================

view_handle_pointer :: proc(v: ^View, ev: Pointer_Event) -> bool {
	consumed := ui.shell_handle_pointer(&v.shell, &v.store, &v.a11y_tree, ui.Pointer_Input{
		phase        = i32(ev.phase),
		button       = i32(ev.button),
		pointer_type = i32(ev.pointer_type),
		x            = ev.x,
		y            = ev.y,
		dx           = ev.dx,
		dy           = ev.dy,
		modifiers    = ev.modifiers,
		click_count  = ev.click_count,
		timestamp_s  = ev.timestamp_sec,
	})
	flush_shell_effects(v)
	return consumed
}

view_handle_key :: proc(v: ^View, ev: Key_Event) -> bool {
	consumed := ui.shell_handle_key(&v.shell, &v.store, ui.Key_Input{
		phase     = i32(ev.phase),
		key_code  = ev.key_code,
		scan_code = ev.scan_code,
		modifiers = ev.modifiers,
		is_repeat = ev.is_repeat,
	})
	flush_shell_effects(v)
	return consumed
}

view_insert_text :: proc(v: ^View, text: string) {
	ui.shell_insert_text(&v.shell, &v.store, text)
	flush_shell_effects(v)
}

view_set_ime_composition :: proc(v: ^View, marked: string, sel_start, sel_len: c.int32_t) {
	ui.shell_ime_compose(&v.shell, &v.store, marked, i32(sel_start), i32(sel_len))
	flush_shell_effects(v)
}

view_commit_ime_text :: proc(v: ^View, text: string) {
	ui.shell_ime_commit(&v.shell, &v.store, text)
	flush_shell_effects(v)
}

view_set_focus :: proc(v: ^View, focused: bool) {
	v.focused = focused
	v.shell.window_focused = focused
	ui.shell_sync_answer_focus(&v.shell, &v.store)
	if focused {
		if len(v.shell.focused_answer_request_id) > 0 {
			v.shell.composer_focused = false
			v.shell.composer_restore_focus = false
		} else if v.shell.composer_focused || v.shell.composer_restore_focus {
			if ui.shell_composer_visible(&v.shell, &v.store) {
				v.shell.composer_focused = true
				v.shell.composer_restore_focus = false
			} else {
				// J3: Window regained focus while Composer is hidden (palette, Files pane, Settings):
				// arm restore flag so Composer automatically regains focus once visible again.
				v.shell.composer_focused = false
				v.shell.composer_restore_focus = true
			}
		}
	} else {
		v.shell.chord_prefix_active = false
		if v.shell.composer_focused {
			v.shell.composer_focused = false
			v.shell.composer_restore_focus = true
		}
	}
	ui.shell_sync_ime_target(&v.shell, &v.store)
	flush_shell_effects(v)
	view_mark_dirty(v)
}

view_hit_test :: proc(v: ^View, x, y: f32) -> Hit_Kind {
	return Hit_Kind(ui.shell_hit_test(&v.shell, x, y))
}

view_a11y_snapshot :: proc(v: ^View, buf: [^]u8, cap: c.size_t) -> c.size_t {
	if len(v.a11y_tree.nodes) == 0 && v.surface.width > 0 && v.surface.height > 0 {
		ui.shell_layout_and_build(&v.shell, &v.store, &v.a11y_tree, v.shell.last_now_s, advance_clock = false)
		flush_shell_effects(v)
	}
	return a11y.tree_write_snapshot(&v.a11y_tree, buf, cap)
}

view_a11y_action :: proc(v: ^View, node_id: u64, action: c.int32_t) {
	ui.shell_handle_a11y_action(&v.shell, &v.store, node_id, a11y.Action_Kind(action))
	flush_shell_effects(v)
}

// ============================================================================
// Internal Host Callback Dispatchers
// ============================================================================

@(private)
flush_ime_cancel :: proc(v: ^View) {
	if v.shell.effects.ime_cancel {
		v.shell.effects.ime_cancel = false
		if v.engine.host.ime_cancel != nil {
			v.engine.host.ime_cancel(v.engine.host.user_data, v)
		}
	}
}

@(private)
flush_shell_effects :: proc(v: ^View) {
	fx := &v.shell.effects

	for msg in fx.page_messages {
		host_page_send(v, msg)
	}
	for msg in fx.transport_messages {
		host_transport_send_text(v, msg)
	}
	if fx.titlebar_changed {
		report_titlebar_controls(v)
	}
	flush_ime_cancel(v)
	if fx.caret_changed && v.engine.host.ime_caret != nil {
		v.engine.host.ime_caret(v.engine.host.user_data, v, Rect{
			x = fx.caret_rect.x,
			y = fx.caret_rect.y,
			w = fx.caret_rect.w,
			h = fx.caret_rect.h,
		})
	}
	if fx.cursor_changed && v.engine.host.set_cursor != nil {
		v.engine.host.set_cursor(v.engine.host.user_data, v, c.int32_t(fx.cursor))
	}
	if fx.a11y_changed && v.engine.host.a11y_changed != nil {
		v.engine.host.a11y_changed(v.engine.host.user_data, v)
	}
	if len(fx.clipboard_set) > 0 && v.engine.host.clipboard_set != nil {
		v.engine.host.clipboard_set(v.engine.host.user_data, string_to_str(fx.clipboard_set))
	}
	if len(fx.open_external_url) > 0 && v.engine.host.open_external != nil {
		v.engine.host.open_external(v.engine.host.user_data, string_to_str(fx.open_external_url))
	}

	want_paste := fx.request_paste
	want_dirty := fx.dirty
	retry_topics := fx.retry_topics
	ui.shell_effects_clear(fx)

	if retry_topics != {} {
		sub_manager_request_retry(&v.subs, retry_topics)
	}
	sync_subscriptions(v)

	if want_paste && v.engine.host.clipboard_get != nil {
		needed := v.engine.host.clipboard_get(v.engine.host.user_data, nil, 0)
		if needed > 1024 * 1024 {
			ui.shell_show_toast(&v.shell, ui.shell_tr(&v.shell, .Composer_Paste_Too_Large))
			want_dirty = true
		} else if needed > 0 {
			buf := make([]u8, int(needed), context.temp_allocator)
			got := v.engine.host.clipboard_get(v.engine.host.user_data, raw_data(buf), needed)
			if got > 0 {
				clamped := min(int(got), len(buf))
				ui.shell_insert_text(&v.shell, &v.store, string(buf[:clamped]), .Paste)
				want_dirty = true
			}
		}
	}

	if want_dirty {
		view_mark_dirty(v)
	}
}

@(private)
report_titlebar_controls :: proc(v: ^View) {
	if v.engine.host.titlebar_controls == nil do return
	n := len(v.shell.titlebar_rects)
	if n == 0 {
		v.engine.host.titlebar_controls(v.engine.host.user_data, v, nil, 0)
		return
	}
	rects := make([]Rect, n, context.temp_allocator)
	for r, i in v.shell.titlebar_rects {
		rects[i] = Rect{
			x = r.x0,
			y = r.y0,
			w = ui.rect_w(r),
			h = ui.rect_h(r),
		}
	}
	v.engine.host.titlebar_controls(v.engine.host.user_data, v, raw_data(rects), c.size_t(n))
}

@(private)
sync_subscriptions :: proc(v: ^View) {
	frames := make([dynamic]string, context.temp_allocator)
	sub_manager_reconcile(&v.subs, &v.store, &v.shell, &frames)
	for f in frames {
		host_transport_send_text(v, f)
		delete(f)
	}
	if len(frames) > 0 {
		view_mark_dirty(v)
	}
}

@(private)
host_page_send :: proc(v: ^View, msg: string) {
	if v.engine.host.page_send == nil || len(msg) == 0 do return
	v.engine.host.page_send(v.engine.host.user_data, v, string_to_str(msg))
}

@(private)
host_transport_send_text :: proc(v: ^View, msg: string) {
	if v.engine.host.transport_send == nil || len(msg) == 0 do return
	v.engine.host.transport_send(v.engine.host.user_data, v, raw_data(msg), c.size_t(len(msg)), true)
}

@(private)
host_log :: proc(v: ^View, level: c.int32_t, msg: string) {
	if v.engine.host.log == nil || len(msg) == 0 do return
	v.engine.host.log(v.engine.host.user_data, level, string_to_str(msg))
}

@(private)
view_measure_text_cb :: proc(user_data: rawptr, text: string, font_size_dp: f32, is_mono: bool, is_bold: bool) -> f32 {
	v := (^View)(user_data)
	if v == nil || v.engine == nil {
		return ui.fallback_measure_text(text, font_size_dp, is_mono, is_bold)
	}
	return gpu.font_atlas_measure_text(&v.engine.gpu_ctx.font, text, font_size_dp, is_mono, v.surface.scale, is_bold)
}
