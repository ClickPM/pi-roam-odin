package pi_odin_ui

import "core:fmt"
import "core:hash"
import "core:math"
import "core:mem/virtual"
import "core:strings"

// Retained-Key Immediate-Mode `UI_Box` Engine (`Glass-Odin v1.0`).
// Provides `UI_Key`-cached persistent widget boxes across frames, `UI_Style` flex layout properties,
// `UI_Role`/`UI_Aria` direct accessibility attachment, `UI_Signal` interaction queries,
// `layer_index` Z-ordered buckets, `ui_set_backdrop_blur`, and `ui_popup_reveal`.

// Global Z-Order Layer Buckets (`docs/design-system.md` §5.1)
LAYER_MAIN            :: i32(0)
LAYER_FLOATING_BASE   :: i32(100)
LAYER_COMMAND_PALETTE :: i32(1002)
LAYER_MODAL           :: i32(1002)
LAYER_SETTINGS        :: i32(1003)
LAYER_DROPDOWN        :: i32(1005)
LAYER_TOOLTIP         :: i32(1007)
LAYER_CONTEXT_MENU    :: i32(1008)
LAYER_TOAST           :: i32(1009)

SCROLLBAR_GUTTER_DP   :: f32(14.0)
SCROLLBAR_THUMB_W_DP  :: f32(6.0)
SCROLLBAR_THUMB_RAD   :: f32(2.0)

UI_Key :: struct {
	u64: u64,
}

ui_key_null :: #force_inline proc() -> UI_Key {
	return UI_Key{u64 = 0}
}

ui_key_eq :: #force_inline proc(a, b: UI_Key) -> bool {
	return a.u64 == b.u64
}

ui_hash_str64 :: #force_inline proc(s: string) -> u64 {
	h := hash.fnv64a(transmute([]u8)s)
	return h == 0 ? 1 : h
}

ui_key_from_string :: proc(seed: UI_Key, s: string) -> UI_Key {
	if len(s) == 0 do return ui_key_null()
	// Support `###` (hash only suffix ignoring seed) and `##` (hash full string, display prefix)
	hash_str := s
	base := seed.u64 != 0 ? seed.u64 : u64(14695981039346656037)
	if idx := strings.index(s, "###"); idx >= 0 {
		hash_str = s[idx + 3:]
		base = u64(14695981039346656037)
	}
	h := hash.fnv64a(transmute([]u8)hash_str, base)
	if h == 0 do h = 1
	return UI_Key{u64 = h}
}

ui_display_part :: proc(s: string) -> string {
	if idx := strings.index(s, "##"); idx >= 0 {
		return s[:idx]
	}
	return s
}

UI_Size_Kind :: enum u8 {
	Null = 0,
	Pixels,
	Text_Content,
	Percent_Of_Parent,
	Children_Sum,
	Grow,
}

UI_Axis :: enum u8 {
	X = 0,
	Y = 1,
}

UI_Size :: struct {
	kind:       UI_Size_Kind,
	value:      f32,
	strictness: f32, // 0.0 = fully shrinkable, 1.0 = rigid
}

UI_Size2 :: struct {
	width:  UI_Size,
	height: UI_Size,
}

ui_px :: #force_inline proc(v: f32, strictness: f32 = 1.0) -> UI_Size {
	return UI_Size{kind = .Pixels, value = v, strictness = strictness}
}

ui_pct :: #force_inline proc(v: f32, strictness: f32 = 0.0) -> UI_Size {
	return UI_Size{kind = .Percent_Of_Parent, value = v, strictness = strictness}
}

ui_text_sz :: #force_inline proc(pad: f32 = 0.0, strictness: f32 = 1.0) -> UI_Size {
	return UI_Size{kind = .Text_Content, value = pad, strictness = strictness}
}

ui_children_sum :: #force_inline proc(strictness: f32 = 1.0) -> UI_Size {
	return UI_Size{kind = .Children_Sum, value = 0, strictness = strictness}
}

ui_grow :: #force_inline proc(weight: f32 = 1.0, strictness: f32 = 0.0) -> UI_Size {
	return UI_Size{kind = .Grow, value = max(weight, 0.01), strictness = strictness}
}

UI_Align :: enum u8 {
	None = 0,
	Start,
	End,
	Center,
	Stretch,
	Space_Between,
	Space_Around,
	Space_Evenly,
}

UI_Align2 :: struct {
	x: UI_Align,
	y: UI_Align,
}

UI_Text_Align :: enum u8 {
	None = 0,
	Center,
	Top_Center,
	Top_Left,
	Top_Right,
	Center_Left,
	Center_Right,
	Bottom_Right,
	Bottom_Left,
	Bottom_Center,
}

UI_Shadow :: struct {
	offset:        Vec2,
	blur_radius:   f32,
	spread_radius: f32,
	color:         Color,
	inset:         bool,
}

UI_Font_Spec :: struct {
	size_dp:   f32,
	weight:    i32,
	is_mono:   bool,
	is_italic: bool,
}

UI_Style :: struct {
	background_color: Color,
	border_color:     Color,
	border_radius:    [4]f32, // TL, TR, BR, BL in CSS dp
	border_width:     f32,
	outline_color:    Color,
	text_color:       Color,
	text_align:       UI_Text_Align,
	font:             UI_Font_Spec,
	shadow:           UI_Shadow,
	backdrop_blur:    f32,    // Sigma in CSS dp (8.0dp for frosted glass)
	backdrop_lift:    f32,    // 0.4 for Light theme, 0.0 for Dark theme
	scrim_color:      Color,  // Optional full-viewport scrim drawn AFTER `.Capture` and BEFORE `.Draw`!
	size:             UI_Size2,
	min_size:         [2]f32,
	max_size:         [2]f32,
	padding:          [4]f32, // left, top, right, bottom in CSS dp
	direction:        UI_Axis,
	align:            UI_Align2,
	align_self:       UI_Align2,
	gap:              f32,
	cursor:           Ui_Cursor_Kind,
	opacity:          f32,
	scale:            [2]f32,
	anchor:           [2]f32,
	layer_index:      i32,
	// Craft-layer ergonomics (invisible at rest — never alter the static design spec):
	clip_overflow:    [4]f32, // `{l, t, r, b}` dp: widen `.Clip` scissors so 1px borders / focus outlines are never shaved
	hit_overflow:     [4]f32, // `{l, t, r, b}` dp: forgiving hit-target expansion — the visual rect is unchanged
	edge_fade:        [4]f32, // `{l, t, r, b}` dp: soft gradient fade on scroll edges that have hidden overflow
}

ui_style_default :: proc() -> UI_Style {
	return UI_Style{
		font        = UI_Font_Spec{size_dp = 11.5, weight = 400, is_mono = false},
		text_align  = .Center_Left,
		opacity     = 1.0,
		scale       = {1.0, 1.0},
		anchor      = {0.5, 0.5},
		border_width = 1.0,
	}
}

UI_Box_Flag :: enum u32 {
	Clickable,
	Hoverable,
	Focusable,
	Draggable,
	Scroll_X,
	Scroll_Y,
	Wheel_Y_To_X, // Horizontal-only scroll container maps vertical wheel delta to horizontal scroll (e.g. tab strip)
	Clip,
	No_Clip,
	Float_X,
	Float_Y,
	Draw_Background,
	Draw_Border,
	Draw_Text,
	Draw_Drop_Shadow,
	Draw_Backdrop_Blur,
	Draw_Outline,
	Text_Wrap,
	Text_Balance, // typographic balance: minimize ragged width while preserving line count (CSS `text-wrap: balance`)
	Text_Truncate,
	Layer,
	Disabled,
	Hidden,
	No_Touchy,
	Mouse_Sink,
	Titlebar_Control,
	Titlebar_Drag,
	Text_Input,
}

UI_Box_Flags :: bit_set[UI_Box_Flag; u32]

UI_Role :: enum u8 {
	None = 0,
	Window,
	Group,
	Button,
	Checkbox,
	Switch,
	Textbox,
	Listbox,
	Option,
	Tab,
	Tablist,
	Dialog,
	Menu,
	Menuitem,
	Tooltip,
	Status,
	Heading,
	Toolbar,
	Text,
	Paragraph,
}

UI_Aria :: struct {
	label:       string,
	description: string,
	placeholder: string,
	value_text:  string,
	checked:     bool,
	has_checked: bool,
	expanded:    bool,
	selected:    bool,
	disabled:    bool,
	live:        bool,
}

UI_Custom_Draw_Proc :: #type proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List)
UI_Measure_Height_Proc :: #type proc(ctx: ^UI_Context, box: ^UI_Box, avail_w: f32) -> f32

UI_Box :: struct {
	// Tree links (rebuilt every frame)
	first_child: ^UI_Box,
	last_child:  ^UI_Box,
	next:        ^UI_Box,
	prev:        ^UI_Box,
	parent:      ^UI_Box,
	child_count: int,

	// Persistent identity & frame retention
	key:                 UI_Key,
	a11y_id:             u64,
	first_frame_touched: u64,
	last_frame_touched:  u64,
	first_time_touched:  f64,
	hot_t:               f32, // Smooth hover animation progress [0..1]
	active_t:            f32, // Smooth press animation progress [0..1]
	// Generic resumable 0..1 interaction tween (toggle knob slide, rotating chevrons)
	anim_t:              f32,
	anim_target:         f32,
	anim_prev:           f32,
	anim_direction:      i8, // 0 idle · +1 opening · -1 closing — mid-flight retargets resume without pops
	anim_start_s:        f64,

	// Per-frame configuration
	flags:         UI_Box_Flags,
	style:         UI_Style,
	text:          string,
	icon:          Icon_Kind,
	icon_size:     f32,
	icon_rotation: f32,
	icon_color:    Color,
	role:          UI_Role,
	aria:          UI_Aria,
	a11y_focus_req_id: string, // frame-arena request ID when `.Text_Input` belongs to an Inbox answer box (W7)
	float_pos:     [2]f32,

	// Custom draw hook (e.g., composer caret / IME preedit underline / virtualized markdown)
	custom_draw:    UI_Custom_Draw_Proc,
	custom_user:    rawptr,
	// Post-X-pass exact height measurement hook (runs in `layout_wrap_text_pass` with live width)
	measure_height: UI_Measure_Height_Proc,
	measure_user:   rawptr,

	// Computed layout & rendering state (retained for next-frame hit-test & scrolling!)
	computed_size:    [2]f32,
	computed_rel_pos: [2]f32,
	rect:             Rect,     // Logical layout rect in CSS dp (prev-frame rect available during build!)
	draw_rect:        Rect,     // Scaled rect if `.Layer` reveal transform active
	scissor_rect:     Rect,
	view_bounds:      [2]f32,   // Total content extent inside scroll container
	scroll:           [2]f32,   // Retained scroll offset in CSS dp
	scroll_target:    [2]f32,   // Wheel destination — `scroll` eases toward it exponentially and snaps inside epsilon
	effective_layer:  i32,
	build_order:      u32,      // Monotonic pre-order index within the frame (deterministic hit-test)
	draw_opacity:     f32,
	draw_scale:       f32,
	wrapped_lines:    []string, // Temp-allocated per-frame wrapped lines when `.Text_Wrap` is set
}

UI_Signal :: struct {
	box:            ^UI_Box,
	hovered:        bool,
	pressed:        bool,
	released:       bool,
	clicked:        bool,
	right_clicked:  bool,
	double_clicked: bool,
	dragging:       bool,
	focused:        bool,
	drag_delta:     Vec2,
	scroll_delta:   Vec2,
}

UI_Context :: struct {
	// Retained persistent boxes keyed by `UI_Key`
	box_cache:          map[UI_Key]^UI_Box,
	transient_boxes:    [dynamic]^UI_Box,
	root:               ^UI_Box,
	parent_stack:       [dynamic]^UI_Box,
	layer_stack:        [dynamic]i32,

	// Frame timing & animation
	frame_index:        u64,
	next_build_order:   u32,
	now_s:              f64,
	dt_s:               f32,
	win_w:              f32,
	win_h:              f32,
	dpi_scale:          f32,
	animating:          bool,
	animations_disabled: bool,

	// Live pointer / interaction state (retained across frames)
	mouse:                  Vec2,
	mouse_prev:             Vec2,
	mouse_moved_this_frame: bool,
	mouse_down:             [6]bool,
	mouse_pressed:          [6]bool,
	mouse_released:         [6]bool,
	mouse_click_count:      u32,
	mouse_modifiers:        u32,
	wheel_delta:            Vec2,

	hover_key:              UI_Key,
	active_key:             UI_Key,
	right_active_key:       UI_Key,
	focus_key:              UI_Key,
	pending_a11y_click_key: UI_Key,
	scrollbar_drag_key:     UI_Key,
	scrollbar_drag_off:     f32,
	scrollbar_drag_last_y:  f32,
	drag_start_mouse:   Vec2,
	desired_cursor:     Ui_Cursor_Kind,

	// Font measurement callback
	measure_fn:         Text_Measure_Proc,
	measure_ud:         rawptr,

	// Per-frame scratch strings live in a growing virtual-memory arena —
	// reclaimed in O(1) at each `ui_begin_frame` (zero per-string malloc/free churn).
	frame_arena:        virtual.Arena,

	// Craft frame-wide animation kill-switch: auto-enabled on the first frames,
	// during live window resizes, and on major route/mode transitions — continuous
	// state (hover/press tweens, scroll easing, popup reveals) snaps 1:1 that frame.
	disable_animations_this_frame: bool,
	in_live_resize:                bool,
	prev_win_w:                    f32,
	prev_win_h:                    f32,

	// Focus etiquette: pointer presses clear this, Tab / arrow-key navigation sets it.
	// `.Draw_Outline` focus rings on non-text-input controls are gated on this flag.
	using_keyboard_navigation:     bool,
	// Retained-key integrity diagnostic: count of non-null keys built twice in one frame.
	key_conflicts_this_frame:      u32,

	// D3/E1: Shared overlay occlusion state (populated by Shell before pointer/build/layout,
	// paired with `layout_done_frame` so wheel, scrollbars, follow-bottom, tables, links,
	// and selection all share one occlusion predicate) + per-frame result cache invalidated
	// whenever blockers, layout, elevated boxes, or pointer coordinates change.
	overlay_blockers:              [16]UI_Overlay_Blocker,
	overlay_blocker_count:         int,
	layout_done_frame:             u64,
	occlusion_epoch:               u64,
	occlusion_cache:               [8]UI_Occlusion_Cache_Entry,
	occlusion_cache_count:         int,
	occlusion_cache_frame:         u64,
	occlusion_cache_layout_frame:  u64,
	occlusion_cache_epoch:         u64,
	occlusion_box_scans:           u64,
}

UI_Overlay_Blocker :: struct {
	layer: i32,
	rect:  Rect,
}

UI_Occlusion_Cache_Entry :: struct {
	pos:                    Vec2,
	layer:                  i32,
	include_local_controls: bool,
	occluded:               bool,
}

ui_invalidate_occlusion_cache :: proc(ctx: ^UI_Context) {
	if ctx == nil do return
	ctx.occlusion_epoch += 1
	ctx.occlusion_cache_count = 0
}

ui_clear_overlay_blockers :: proc(ctx: ^UI_Context) {
	ctx.overlay_blocker_count = 0
	ui_invalidate_occlusion_cache(ctx)
}

ui_push_overlay_blocker :: proc(ctx: ^UI_Context, layer: i32, rect: Rect) {
	if ctx.overlay_blocker_count >= len(ctx.overlay_blockers) do return
	ctx.overlay_blockers[ctx.overlay_blocker_count] = UI_Overlay_Blocker{layer = layer, rect = rect}
	ctx.overlay_blocker_count += 1
	ui_invalidate_occlusion_cache(ctx)
}

// D3/E1: Shared occlusion predicate. Returns true when `pos` is covered by an active overlay
// (command palette, context menu, dropdown, settings, account, confirm modal, toast) above `layer`.
// When `include_local_controls` is true, also considers higher-layer floating controls such as the
// Scroll-to-Bottom button (`LAYER_MAIN + 1`). Overlay-owned lists at `box_layer == overlay.layer`
// are never occluded (`blk.layer > layer` is false) and scroll normally.
// Caches results per `(frame_index, layout_done_frame, occlusion_epoch, pos, layer, include_local_controls)`
// so repeated queries within the same frame/state never re-scan `box_cache`.
ui_point_occluded :: proc(ctx: ^UI_Context, pos: Vec2, layer: i32, include_local_controls: bool = false) -> bool {
	if ctx == nil do return false

	if ctx.occlusion_cache_frame == ctx.frame_index &&
	   ctx.occlusion_cache_layout_frame == ctx.layout_done_frame &&
	   ctx.occlusion_cache_epoch == ctx.occlusion_epoch {
		for i in 0 ..< ctx.occlusion_cache_count {
			e := ctx.occlusion_cache[i]
			if e.layer == layer && e.include_local_controls == include_local_controls &&
			   e.pos.x == pos.x && e.pos.y == pos.y {
				return e.occluded
			}
		}
	} else {
		ctx.occlusion_cache_count = 0
		ctx.occlusion_cache_frame = ctx.frame_index
		ctx.occlusion_cache_layout_frame = ctx.layout_done_frame
		ctx.occlusion_cache_epoch = ctx.occlusion_epoch
	}

	occluded := false
	for i in 0 ..< ctx.overlay_blocker_count {
		blk := ctx.overlay_blockers[i]
		if blk.layer > layer && rect_contains(blk.rect, pos) {
			occluded = true
			break
		}
	}
	if !occluded && ctx.layout_done_frame != 0 {
		for _, b in ctx.box_cache {
			ctx.occlusion_box_scans += 1
			if b.last_frame_touched < ctx.layout_done_frame do continue
			if (.Hidden in b.flags) || (.No_Touchy in b.flags) || (.Disabled in b.flags) do continue
			if b.effective_layer <= layer do continue
			if !include_local_controls && b.effective_layer < LAYER_FLOATING_BASE do continue
			is_blocker := (.Mouse_Sink in b.flags) || (include_local_controls && ((.Clickable in b.flags) || (.Draggable in b.flags)))
			if !is_blocker do continue
			if rect_is_empty(b.rect) || rect_is_empty(b.scissor_rect) do continue
			vis := rect_intersect(b.rect, b.scissor_rect)
			if rect_contains(vis, pos) {
				occluded = true
				break
			}
		}
	}

	slot := ctx.occlusion_cache_count
	if slot < len(ctx.occlusion_cache) {
		ctx.occlusion_cache_count += 1
	} else {
		// Evict oldest entry when cache is full (rare: >8 distinct (pos, layer, local) queries in one epoch)
		for i in 1 ..< len(ctx.occlusion_cache) {
			ctx.occlusion_cache[i - 1] = ctx.occlusion_cache[i]
		}
		slot = len(ctx.occlusion_cache) - 1
	}
	ctx.occlusion_cache[slot] = UI_Occlusion_Cache_Entry{
		pos                    = pos,
		layer                  = layer,
		include_local_controls = include_local_controls,
		occluded               = occluded,
	}
	return occluded
}

ui_ctx_init :: proc(ctx: ^UI_Context) {
	ctx.frame_index = 0
	ctx.dpi_scale = 1.0
	_ = virtual.arena_init_growing(&ctx.frame_arena)
}

ui_ctx_destroy :: proc(ctx: ^UI_Context) {
	for _, b in ctx.box_cache {
		free(b)
	}
	delete(ctx.box_cache)
	for b in ctx.transient_boxes {
		free(b)
	}
	delete(ctx.transient_boxes)
	delete(ctx.parent_stack)
	delete(ctx.layer_stack)
	virtual.arena_destroy(&ctx.frame_arena)
}

ui_frame_string :: proc(ctx: ^UI_Context, s: string) -> string {
	if len(s) == 0 do return ""
	return strings.clone(s, virtual.arena_allocator(&ctx.frame_arena))
}

ui_frame_new :: proc(ctx: ^UI_Context, $T: typeid) -> ^T {
	return new(T, virtual.arena_allocator(&ctx.frame_arena))
}

ui_begin_frame :: proc(ctx: ^UI_Context, win_w, win_h, dpi_scale: f32, now_s: f64) {
	ctx.frame_index += 1
	ui_invalidate_occlusion_cache(ctx)
	if ctx.now_s > 0 && now_s > ctx.now_s {
		ctx.dt_s = clamp(f32(now_s - ctx.now_s), 0.0, 0.1)
	} else {
		ctx.dt_s = 1.0 / 60.0
	}
	ctx.now_s = now_s
	ctx.win_w = max(win_w, 1.0)
	ctx.win_h = max(win_h, 1.0)
	ctx.dpi_scale = dpi_scale > 0 ? dpi_scale : 1.0
	ctx.animating = false
	ctx.desired_cursor = .Default

	// Craft animation kill-switch: first frames, live window resizes, and any
	// window dimension change snap all continuous state 1:1 (no lagging layout).
	win_resized := ctx.prev_win_w != win_w || ctx.prev_win_h != win_h
	if ctx.frame_index <= 1 || ctx.in_live_resize || win_resized {
		ctx.disable_animations_this_frame = true
	}
	ctx.prev_win_w = win_w
	ctx.prev_win_h = win_h

	// Reclaim previous frame's transient boxes & arena scratch strings in O(1)
	for b in ctx.transient_boxes {
		free(b)
	}
	clear(&ctx.transient_boxes)
	virtual.arena_free_all(&ctx.frame_arena)
	ctx.key_conflicts_this_frame = 0
	clear(&ctx.parent_stack)
	clear(&ctx.layer_stack)
	append(&ctx.layer_stack, LAYER_MAIN)

	// Determine topmost hovered key from previous frame's finalized box rects (deterministic Z + tree order)
	ctx.hover_key = ui_find_hover_key_prev_frame(ctx, ctx.mouse)
	ctx.next_build_order = 0

	// Create root viewport box
	root := ui_make_box(ctx, ui_key_from_string(ui_key_null(), "##pi_odin_root"), {.Clip})
	root.style.size = {ui_px(ctx.win_w), ui_px(ctx.win_h)}
	root.style.direction = .X
	root.role = .Window
	root.a11y_id = 1
	ctx.root = root
	ui_push_parent(ctx, root)
}

ui_end_frame :: proc(ctx: ^UI_Context) {
	clear(&ctx.parent_stack)

	// Prune retained boxes that were not touched during this frame
	stale := make([dynamic]UI_Key, context.temp_allocator)
	for k, b in ctx.box_cache {
		if b.last_frame_touched < ctx.frame_index {
			append(&stale, k)
		}
	}
	for k in stale {
		if b, ok := ctx.box_cache[k]; ok {
			free(b)
			delete_key(&ctx.box_cache, k)
		}
	}
	if len(stale) > 0 {
		ui_invalidate_occlusion_cache(ctx)
	}

	// Clear one-shot edge triggers (mouse_pressed / mouse_released / wheel_delta / a11y click)
	for i in 0 ..< len(ctx.mouse_pressed) {
		ctx.mouse_pressed[i] = false
		ctx.mouse_released[i] = false
	}
	ctx.wheel_delta = {0, 0}
	ctx.mouse_prev = ctx.mouse
	ctx.mouse_moved_this_frame = false
	ctx.pending_a11y_click_key = ui_key_null()
	ctx.disable_animations_this_frame = false
}

ui_push_parent :: proc(ctx: ^UI_Context, box: ^UI_Box) {
	append(&ctx.parent_stack, box)
}

ui_pop_parent :: proc(ctx: ^UI_Context) {
	if len(ctx.parent_stack) > 1 {
		pop(&ctx.parent_stack)
	}
}

ui_top_parent :: proc(ctx: ^UI_Context) -> ^UI_Box {
	if len(ctx.parent_stack) == 0 do return nil
	return ctx.parent_stack[len(ctx.parent_stack) - 1]
}

ui_push_layer :: proc(ctx: ^UI_Context, layer_index: i32) {
	append(&ctx.layer_stack, layer_index)
}

ui_pop_layer :: proc(ctx: ^UI_Context) {
	if len(ctx.layer_stack) > 1 {
		pop(&ctx.layer_stack)
	}
}

ui_top_layer :: proc(ctx: ^UI_Context) -> i32 {
	if len(ctx.layer_stack) == 0 do return LAYER_MAIN
	return ctx.layer_stack[len(ctx.layer_stack) - 1]
}

// Allocates or retrieves a persistent `UI_Box` from the retained hash cache and links it into the active parent.
ui_make_box :: proc(ctx: ^UI_Context, key: UI_Key, flags: UI_Box_Flags = {}) -> ^UI_Box {
	box: ^UI_Box
	if key.u64 != 0 {
		if existing, ok := ctx.box_cache[key]; ok {
			if existing.last_frame_touched == ctx.frame_index {
				// The same retained key was built twice inside one frame — the second
				// build aliases the first box's interaction state (hover tweens, scroll).
				ctx.key_conflicts_this_frame += 1
			}
			box = existing
		} else {
			box = new(UI_Box)
			box.key = key
			box.first_frame_touched = ctx.frame_index
			box.first_time_touched = ctx.now_s
			ctx.box_cache[key] = box
		}
	} else {
		box = new(UI_Box)
		box.first_frame_touched = ctx.frame_index
		box.first_time_touched = ctx.now_s
		append(&ctx.transient_boxes, box)
	}

	top_layer := ui_top_layer(ctx)
	if box.effective_layer > LAYER_MAIN || box.style.layer_index > LAYER_MAIN || top_layer > LAYER_MAIN ||
	   (.Mouse_Sink in box.flags) || (.Mouse_Sink in flags) {
		ui_invalidate_occlusion_cache(ctx)
	}

	// Reset per-frame fields while preserving retained `rect`, `scroll`, `hot_t`, `active_t`, `first_*_touched`!
	box.first_child = nil
	box.last_child = nil
	box.next = nil
	box.prev = nil
	box.parent = nil
	box.child_count = 0
	box.last_frame_touched = ctx.frame_index
	ctx.next_build_order += 1
	box.build_order = ctx.next_build_order
	box.flags = flags
	box.style = ui_style_default()
	box.style.layer_index = top_layer
	box.text = ""
	box.icon = .None
	box.icon_size = 0
	box.icon_rotation = 0
	box.icon_color = {}
	box.role = .None
	box.aria = {}
	box.a11y_focus_req_id = ""
	box.a11y_id = 0
	box.float_pos = {0, 0}
	box.custom_draw = nil
	box.custom_user = nil
	box.measure_height = nil
	box.measure_user = nil
	box.wrapped_lines = nil
	box.draw_opacity = 1.0
	box.draw_scale = 1.0

	if parent := ui_top_parent(ctx); parent != nil && parent != box {
		box.parent = parent
		if parent.last_child != nil {
			parent.last_child.next = box
			box.prev = parent.last_child
			parent.last_child = box
		} else {
			parent.first_child = box
			parent.last_child = box
		}
		parent.child_count += 1
	}

	return box
}

ui_make_box_s :: proc(ctx: ^UI_Context, label: string, flags: UI_Box_Flags = {}) -> ^UI_Box {
	seed := ui_key_null()
	if p := ui_top_parent(ctx); p != nil {
		seed = p.key
	}
	k := ui_key_from_string(seed, label)
	b := ui_make_box(ctx, k, flags)
	disp := ui_display_part(label)
	if len(disp) > 0 && (.Draw_Text in flags) {
		b.text = ui_frame_string(ctx, disp)
	}
	return b
}

ui_make_box_f :: proc(ctx: ^UI_Context, flags: UI_Box_Flags, format: string, args: ..any) -> ^UI_Box {
	id := fmt.tprintf(format, ..args)
	return ui_make_box_s(ctx, id, flags)
}

// Applies Glass-Odin v1.0 frosted glass styling (`docs/design-system.md` §3.2):
// - Translucent surface fill `bg_color.a * bg_alpha_scale` (0.60 standard, max(bg_opacity, 0.80) Settings)
// - Blur standard deviation `sigma = blur_radius_dp`
// - Automatic Rec.709 `backdrop_lift = 0.4` when surface luminance >= 0.21 (Light theme), else `0.0`
ui_set_backdrop_blur :: proc(ctx: ^UI_Context, box: ^UI_Box, bg_color: Color, blur_radius_dp: f32 = 8.0, bg_alpha_scale: f32 = 0.60, enabled: bool = true) {
	_ = ctx
	if !enabled || blur_radius_dp <= 0 {
		box.style.background_color = bg_color
		box.style.backdrop_blur = 0
		box.style.backdrop_lift = 0
		box.flags += {.Draw_Background}
		box.flags -= {.Draw_Backdrop_Blur}
		return
	}
	box.style.background_color = color_with_alpha(bg_color, bg_color.a * bg_alpha_scale)
	box.style.backdrop_blur = blur_radius_dp
	box.style.backdrop_lift = design_luminance(bg_color) >= DARK_LIGHT_LUMINANCE_SPLIT ? BACKDROP_LIFT_LIGHT : BACKDROP_LIFT_DARK
	box.flags += {.Draw_Background, .Draw_Backdrop_Blur}
}

// Unified `100ms` anchor micro-scale popup reveal (`0.95 -> 1.0`, modal `0.96 -> 1.0`, `Ease_Out_Cubic`).
// Automatically detects first mount via `box.first_time_touched` and marks `ctx.animating = true` ONLY while in-flight!
ui_popup_reveal :: proc(
	ctx: ^UI_Context,
	box: ^UI_Box,
	anchor: Vec2,
	is_modal: bool = false,
	duration_s: f64 = POPUP_REVEAL_DURATION_S,
) -> Popup_Reveal_State {
	elapsed := max(ctx.now_s - box.first_time_touched, 0.0)
	rev := eval_popup_reveal(elapsed, is_modal, duration_s, ctx.animations_disabled || ctx.disable_animations_this_frame)
	box.style.anchor = anchor
	box.style.scale = {rev.scale, rev.scale}
	box.style.opacity = rev.opacity
	if rev.layered {
		box.flags += {.Layer}
		ctx.animating = true
	}
	return rev
}

// Evaluates immediate-mode interaction signal from a box's retained previous-frame geometry.
ui_signal_from_box :: proc(ctx: ^UI_Context, box: ^UI_Box) -> UI_Signal {
	sig := UI_Signal{box = box}
	if box == nil || (.Disabled in box.flags) || (.Hidden in box.flags) || (.No_Touchy in box.flags) {
		return sig
	}

	box_layer := max(box.style.layer_index, box.effective_layer)
	is_hovered := box.key.u64 != 0 && ui_key_eq(ctx.hover_key, box.key)
	// Fallback geometric check for boxes mounted on this very first frame (e.g., programmatic tests).
	// Uses the same `hit_overflow` forgiving target as the retained hit-test so clicks
	// started inside the expanded region never drop when frames reorder.
	if !is_hovered && !rect_is_empty(box.rect) {
		hit_r := rect_expand_edges(box.rect, box.style.hit_overflow)
		if rect_contains(hit_r, ctx.mouse) && ctx.hover_key.u64 == 0 && !ui_point_occluded(ctx, ctx.mouse, box_layer, include_local_controls = true) {
			is_hovered = true
		}
	}

	sig.hovered = is_hovered
	sig.focused = box.key.u64 != 0 && ui_key_eq(ctx.focus_key, box.key)

	// Primary button interaction
	if (.Clickable in box.flags) || (.Draggable in box.flags) {
		if box.key.u64 != 0 && ui_key_eq(ctx.pending_a11y_click_key, box.key) {
			ctx.pending_a11y_click_key = ui_key_null()
			sig.clicked = true
			if .Text_Input in box.flags {
				sig.pressed = true
			}
			if .Focusable in box.flags {
				ctx.focus_key = box.key
				sig.focused = true
			}
		}

		if is_hovered && ctx.mouse_pressed[1] {
			ctx.active_key = box.key
			ctx.drag_start_mouse = ctx.mouse
			sig.pressed = true
			if .Focusable in box.flags {
				ctx.focus_key = box.key
				sig.focused = true
			}
		}

		is_active := box.key.u64 != 0 && ui_key_eq(ctx.active_key, box.key)
		if is_active {
			if ctx.mouse_down[1] {
				sig.pressed = true
				if .Draggable in box.flags {
					sig.dragging = true
					sig.drag_delta = {ctx.mouse.x - ctx.mouse_prev.x, ctx.mouse.y - ctx.mouse_prev.y}
				}
			}
			if ctx.mouse_released[1] {
				sig.released = true
				if is_hovered {
					sig.clicked = true
					if ctx.mouse_click_count >= 2 {
						sig.double_clicked = true
					}
				}
				ctx.active_key = ui_key_null()
			}
		}

		// Secondary button (right click)
		if is_hovered && ctx.mouse_pressed[2] {
			ctx.right_active_key = box.key
		}
		if box.key.u64 != 0 && ui_key_eq(ctx.right_active_key, box.key) {
			if ctx.mouse_released[2] {
				if is_hovered {
					sig.right_clicked = true
				}
				ctx.right_active_key = ui_key_null()
			}
		}
	}

	// Scroll wheel routing for scroll containers (when wheel delta is present, mouse is inside container rect,
	// not occluded by an overlay, and not claimed by an inner overflowing scrollable text input).
	if (abs(ctx.wheel_delta.y) > 0.001 || abs(ctx.wheel_delta.x) > 0.001) &&
	   ((.Scroll_Y in box.flags) || (.Scroll_X in box.flags)) &&
	   !rect_is_empty(box.rect) && rect_contains(box.rect, ctx.mouse) &&
	   !ui_point_occluded(ctx, ctx.mouse, box_layer) &&
	   !ui_has_scrollable_input_at(ctx, box, ctx.mouse) {
		sig.scroll_delta = ctx.wheel_delta
		// Wheel input accumulates into `scroll_target`; the layout pass eases the
		// visible `scroll` offset toward it with exponential damping (instant when
		// animations are disabled for this frame).
		if .Scroll_Y in box.flags {
			max_sy := max(0.0, box.view_bounds.y - rect_h(box.rect))
			box.scroll_target.y = clamp(box.scroll_target.y - ctx.wheel_delta.y * 28.0, 0.0, max_sy)
			if box.first_frame_touched == ctx.frame_index || ctx.disable_animations_this_frame {
				box.scroll.y = box.scroll_target.y
			}
		}
		if .Scroll_X in box.flags {
			max_sx := max(0.0, box.view_bounds.x - rect_w(box.rect))
			dx := ctx.wheel_delta.x
			if (.Wheel_Y_To_X in box.flags) && !(.Scroll_Y in box.flags) && abs(dx) <= 0.001 {
				dx = ctx.wheel_delta.y
			}
			box.scroll_target.x = clamp(box.scroll_target.x - dx * 28.0, 0.0, max_sx)
			if box.first_frame_touched == ctx.frame_index || ctx.disable_animations_this_frame {
				box.scroll.x = box.scroll_target.x
			}
		}
	}

	// Smooth micro-motion: frame-rate independent critically-damped approach
	// (~26/s ≈ 90% in 88ms). `step_continuous` snaps exactly onto 0.0 / 1.0 inside
	// epsilon, so resting states bit-match the static design spec and the engine
	// returns to strict 0% idle GPU the frame the tween settles.
	hot_target: f32 = sig.hovered ? 1.0 : 0.0
	active_target: f32 = sig.pressed ? 1.0 : 0.0
	// `hot_t` exists only to drive hover *visuals*, which `.Hoverable`-flagged boxes consume.
	// Pure input blockers (full-viewport `.Mouse_Sink` scrims, pod click-catchers) snap instantly
	// so opening an overlay near the pointer never spins the GPU on an invisible tween.
	wants_hover_tween := .Hoverable in box.flags
	if box.first_frame_touched == ctx.frame_index || ctx.disable_animations_this_frame || !wants_hover_tween {
		box.hot_t = hot_target
		box.active_t = active_target
	} else {
		hot_next, hot_active := step_continuous(box.hot_t, hot_target, 26.0, ctx.dt_s)
		box.hot_t = hot_next
		active_next, act_active := step_continuous(box.active_t, active_target, 26.0, ctx.dt_s)
		box.active_t = active_next
		if hot_active || act_active {
			ctx.animating = true
		}
	}

	if (sig.hovered || sig.dragging) && box.style.cursor != .Default {
		ctx.desired_cursor = box.style.cursor
	}
	return sig
}

// Resumable 0..1 interaction tween for retained widgets (toggle knobs, rotating
// chevrons). Retargeting mid-flight starts from the current value — never pops —
// and an Ease_Out_Cubic positional bias on linear progress gives a fast attack
// with a gentle landing. Snaps exactly onto 0.0 / 1.0 so idle GPU is preserved.
ui_anim_toward :: proc(ctx: ^UI_Context, box: ^UI_Box, target_in: f32, duration_s: f64) -> f32 {
	target := clamp(target_in, 0.0, 1.0)
	if box.first_frame_touched == ctx.frame_index || ctx.disable_animations_this_frame {
		box.anim_t = target
		box.anim_prev = target
		box.anim_target = target
		box.anim_direction = 0
		return target
	}
	if target != box.anim_target {
		box.anim_prev = box.anim_t
		box.anim_target = target
		box.anim_direction = target > box.anim_t ? +1 : (target < box.anim_t ? -1 : 0)
		box.anim_start_s = ctx.now_s
	}
	if box.anim_direction == 0 {
		return box.anim_t
	}
	dur := max(duration_s, 1e-4)
	raw := clamp(f32((ctx.now_s - box.anim_start_s) / dur), 0.0, 1.0)
	// True Ease_Out_Cubic (`1 - (1 - t)^3`): fast attack, gentle deceleration.
	ease_t := ease_out_cubic(raw)
	t := box.anim_prev + (box.anim_target - box.anim_prev) * clamp(ease_t, 0.0, 1.0)
	if raw >= 1.0 || abs(box.anim_target - t) <= 1e-3 {
		t = box.anim_target
		box.anim_direction = 0
	} else {
		ctx.animating = true
	}
	box.anim_t = clamp(t, 0.0, 1.0)
	return box.anim_t
}

// Feed raw pointer event into `UI_Context`.
ui_feed_pointer :: proc(ctx: ^UI_Context, ev: Pointer_Input) {
	if abs(ev.x - ctx.mouse.x) > 0.01 || abs(ev.y - ctx.mouse.y) > 0.01 {
		ctx.mouse_moved_this_frame = true
	}
	ctx.mouse = {ev.x, ev.y}
	switch ev.phase {
	case 0: // move
	case 1: // down
		if ev.button >= 1 && ev.button < len(ctx.mouse_down) {
			ctx.mouse_down[ev.button] = true
			ctx.mouse_pressed[ev.button] = true
			ctx.mouse_click_count = ev.click_count
			ctx.mouse_modifiers = ev.modifiers
			// Focus etiquette: any pointer press suppresses keyboard focus rings
			// until the user navigates with Tab / arrow keys again.
			ctx.using_keyboard_navigation = false
		}
	case 2: // up
		if ev.button >= 1 && ev.button < len(ctx.mouse_down) {
			ctx.mouse_down[ev.button] = false
			ctx.mouse_released[ev.button] = true
		}
		ctx.scrollbar_drag_key = ui_key_null()
	case 3: // cancel
		for i in 0 ..< len(ctx.mouse_down) {
			ctx.mouse_down[i] = false
		}
		ctx.active_key = ui_key_null()
		ctx.right_active_key = ui_key_null()
		ctx.scrollbar_drag_key = ui_key_null()
	case 4: // wheel
		ctx.wheel_delta = {ctx.wheel_delta.x + ev.dx, ctx.wheel_delta.y + ev.dy}
	}
}

@(private)
ui_find_hover_key_prev_frame :: proc(ctx: ^UI_Context, pos: Vec2) -> UI_Key {
	best_key := ui_key_null()
	best_layer := min(i32)
	best_order: u32 = 0
	found := false
	prev_frame := ctx.frame_index > 0 ? ctx.frame_index - 1 : 0
	for _, b in ctx.box_cache {
		if b.last_frame_touched != prev_frame do continue
		if (.Hidden in b.flags) || (.No_Touchy in b.flags) || (.Disabled in b.flags) do continue
		if !((.Clickable in b.flags) || (.Hoverable in b.flags) || (.Draggable in b.flags) || (.Mouse_Sink in b.flags)) {
			continue
		}
		if rect_is_empty(b.rect) do continue
		if rect_is_empty(b.scissor_rect) || !rect_contains(b.scissor_rect, pos) do continue
		// Hit forgiveness: `hit_overflow` widens the interactive target in CSS dp
		// without touching the visual `rect` — Z-layer precedence is unchanged.
		hit_r := rect_expand_edges(b.rect, b.style.hit_overflow)
		if !rect_contains(hit_r, pos) do continue
		if !found || b.effective_layer > best_layer || (b.effective_layer == best_layer && b.build_order > best_order) {
			best_layer = b.effective_layer
			best_order = b.build_order
			best_key = b.key
			found = true
		}
	}
	return best_key
}

ui_has_scrollable_input_at :: proc(ctx: ^UI_Context, outer: ^UI_Box, pos: Vec2) -> bool {
	if ctx == nil || outer == nil do return false
	if .Text_Input in outer.flags do return false
	ref_frame := ctx.layout_done_frame
	if ref_frame == 0 {
		ref_frame = ctx.frame_index > 0 ? ctx.frame_index - 1 : 0
	}
	outer_layer := max(outer.style.layer_index, outer.effective_layer)
	for _, b in ctx.box_cache {
		if b == outer || b.last_frame_touched != ref_frame do continue
		if (.Hidden in b.flags) || (.Disabled in b.flags) do continue
		if !((.Text_Input in b.flags) && (.Scroll_Y in b.flags)) do continue
		if b.effective_layer != outer_layer do continue
		if rect_is_empty(b.rect) || !rect_contains(b.rect, pos) do continue
		if b.view_bounds.y > rect_h(b.rect) + 1.0 {
			return true
		}
	}
	return false
}

ui_measure_text :: proc(ctx: ^UI_Context, text: string, font: UI_Font_Spec) -> f32 {
	if len(text) == 0 do return 0
	is_bold := font.weight >= 600
	if ctx.measure_fn != nil {
		return ctx.measure_fn(ctx.measure_ud, text, font.size_dp, font.is_mono, is_bold)
	}
	return fallback_measure_text(text, font.size_dp, font.is_mono, is_bold)
}

@(private)
is_cjk_or_wide_rune :: #force_inline proc(r: rune) -> bool {
	return (r >= 0x2E80 && r <= 0x9FFF) || (r >= 0xF900 && r <= 0xFAFF) || (r >= 0xFF00 && r <= 0xFFEF) || (r >= 0x3000 && r <= 0x303F)
}

@(private)
is_wrap_no_start_rune :: #force_inline proc(r: rune) -> bool {
	switch r {
	case '，', '。', '、', '；', '：', '！', '？', '）', '》', '】', '」', '』', '”', '’',
	     '.', ',', ';', ':', '!', '?', ')', ']', '}':
		return true
	}
	return false
}

@(private)
is_wrap_no_end_rune :: #force_inline proc(r: rune) -> bool {
	switch r {
	case '（', '《', '【', '「', '『', '“', '‘', '(', '[', '{':
		return true
	}
	return false
}

@(private)
can_break_between :: proc(prev_prev_r, prev_r, cur_r: rune) -> bool {
	if is_wrap_no_start_rune(cur_r) || is_wrap_no_end_rune(prev_r) {
		return false
	}
	if prev_r == ' ' || prev_r == '\t' {
		return true
	}
	if prev_r == '/' || prev_r == '·' || prev_r == '，' || prev_r == '。' || prev_r == '、' ||
	   prev_r == '；' || prev_r == '：' || prev_r == '！' || prev_r == '？' ||
	   prev_r == '）' || prev_r == '》' || prev_r == '】' || prev_r == '」' || prev_r == '』' {
		return true
	}
	if prev_r == '-' && cur_r != '-' && prev_prev_r != '-' && prev_prev_r != ' ' && prev_prev_r != 0 {
		return true
	}
	if is_cjk_or_wide_rune(prev_r) || is_cjk_or_wide_rune(cur_r) {
		return true
	}
	return false
}

UI_Wrap_Span :: struct {
	start: u32,
	end:   u32,
}

// Per-wrap or per-cache rune width table so `ui_measure_text` is called at most once
// per distinct rune across an entire paragraph, file, or diff.
UI_Rune_Width_Cache :: struct {
	ascii_w:   [128]f32,
	ascii_has: [128]bool,
	extra:     map[rune]f32,
	font:      UI_Font_Spec,
}

ui_rune_width_cache_init :: proc(c: ^UI_Rune_Width_Cache, font: UI_Font_Spec, allocator := context.temp_allocator) {
	c^ = {}
	c.font = font
	c.extra = make(map[rune]f32, 32, allocator)
}

@(private)
ui_rune_width_cached :: #force_inline proc(ctx: ^UI_Context, c: ^UI_Rune_Width_Cache, r: rune, r_str: string) -> f32 {
	if r >= 0 && r < 128 {
		idx := u8(r)
		if !c.ascii_has[idx] {
			c.ascii_w[idx] = ui_measure_text(ctx, r_str, c.font)
			c.ascii_has[idx] = true
		}
		return c.ascii_w[idx]
	}
	if w, ok := c.extra[r]; ok {
		return w
	}
	w := ui_measure_text(ctx, r_str, c.font)
	c.extra[r] = w
	return w
}

// Single-pass O(N) paragraph wrapper appending byte spans `[start, end)` relative to `para` (no '\n').
// Matches the exact break rules of `can_break_between`, trailing space trimming, and forward-progress guarantees.
ui_wrap_para_spans :: proc(
	ctx: ^UI_Context,
	para: string,
	max_w: f32,
	font: UI_Font_Spec,
	cache: ^UI_Rune_Width_Cache,
	out_spans: ^[dynamic]UI_Wrap_Span,
) {
	if len(para) == 0 {
		append(out_spans, UI_Wrap_Span{0, 0})
		return
	}
	limit := max(max_w, 48.0)

	start := 0
	for start < len(para) {
		last_ok := start
		last_break := start
		prev_r: rune = 0
		prev_prev_r: rune = 0
		accum_w: f32 = 0
		cut := len(para)
		broke := false

		// Iterate runes from `start`; before adding rune `r` at byte index `bi`, `accum_w` is the
		// accumulated width of `para[start:bi]`.
		i := start
		for i < len(para) {
			bi := i
			r: rune
			r_len: int
			b0 := para[i]
			if b0 < 0x80 {
				r = rune(b0)
				r_len = 1
			} else {
				// Decode UTF-8 rune using Odin's range loop over the slice starting at `i`
				for dec_r in para[i:] {
					r = dec_r
					break
				}
				// Compute exact UTF-8 byte length of `para[i:]`'s first rune
				r_len = 1
				if b0 >= 0xF0 {
					r_len = min(4, len(para) - i)
				} else if b0 >= 0xE0 {
					r_len = min(3, len(para) - i)
				} else if b0 >= 0xC0 {
					r_len = min(2, len(para) - i)
				}
			}
			next_i := i + r_len

			if bi > start {
				w := accum_w
				if w > limit && !font.is_mono {
					// Account for pairwise kerning on proportional fonts when near the wrap limit.
					exact := ui_measure_text(ctx, para[start:bi], font)
					if exact <= limit {
						accum_w = exact
						w = exact
					}
				}
				if w <= limit {
					last_ok = bi
					if can_break_between(prev_prev_r, prev_r, r) {
						last_break = bi
					}
				} else {
					if last_break > start {
						cut = last_break
					} else if last_ok > start {
						cut = last_ok
					} else {
						cut = bi
					}
					broke = true
					break
				}
			}

			accum_w += ui_rune_width_cached(ctx, cache, r, para[bi:next_i])
			prev_prev_r = prev_r
			prev_r = r
			i = next_i
		}

		if !broke {
			// Reached end of paragraph without any prefix exceeding `limit`.
			// Check whether the full tail `para[start:]` (including its final rune) fits.
			tail_w := accum_w
			if tail_w > limit && !font.is_mono {
				tail_w = ui_measure_text(ctx, para[start:], font)
			}
			if tail_w <= limit {
				append(out_spans, UI_Wrap_Span{start = u32(start), end = u32(len(para))})
				break
			}
			// Final rune crossed `limit`: apply the same cut precedence as the break path.
			if last_break > start {
				cut = last_break
			} else if last_ok > start {
				cut = last_ok
			} else {
				cut = len(para)
			}
		}

		if cut <= start {
			// Guaranteed forward progress by at least one rune
			for _, rel_bi in para[start:] {
				if rel_bi > 0 {
					cut = start + rel_bi
					break
				}
			}
			if cut <= start do cut = len(para)
		}

		seg_end := cut
		for seg_end > start && (para[seg_end - 1] == ' ' || para[seg_end - 1] == '\t') {
			seg_end -= 1
		}
		append(out_spans, UI_Wrap_Span{start = u32(start), end = u32(seg_end)})

		next_start := cut
		for next_start < len(para) && (para[next_start] == ' ' || para[next_start] == '\t') {
			next_start += 1
		}
		start = next_start
	}
}

ui_wrap_text_lines :: proc(ctx: ^UI_Context, text: string, max_w: f32, font: UI_Font_Spec) -> []string {
	lines := make([dynamic]string, context.temp_allocator)
	if len(text) == 0 {
		append(&lines, "")
		return lines[:]
	}

	cache: UI_Rune_Width_Cache
	ui_rune_width_cache_init(&cache, font, context.temp_allocator)
	spans := make([dynamic]UI_Wrap_Span, context.temp_allocator)

	para_iter := text
	for para in strings.split_lines_iterator(&para_iter) {
		if len(para) == 0 {
			append(&lines, "")
			continue
		}
		clear(&spans)
		ui_wrap_para_spans(ctx, para, max_w, font, &cache, &spans)
		for sp in spans {
			append(&lines, para[sp.start:sp.end])
		}
	}
	if len(lines) == 0 {
		append(&lines, "")
	}
	return lines[:]
}
