package pi_odin_ui

import "core:math"
import "core:slice"
import a11y "../a11y"

// 5-Pass Immediate-Mode Flex Layout Solver, Z-Ordered Layer Bucket Emitter,
// Interactive Scrollbar (`14dp` gutter / `6dp` thumb / `2dp` radius), Hit-Tester,
// Titlebar Control Extractor, and Direct `UI_Box -> a11y.Tree` Exporter.

// ============================================================================
// 5-Pass Flex Layout Engine
// ============================================================================

ui_layout :: proc(ctx: ^UI_Context) {
	if ctx.root == nil do return

	// Pass 0: Propagate effective Z layer_index top-down so subtrees inherit overlay layer.
	propagate_layers(ctx.root, LAYER_MAIN)

	// Pass 1: Standalone sizes (`.Pixels`, `.Text_Content`).
	layout_standalone(ctx, ctx.root)

	// Pass 2: Parent-dependent sizes (`.Percent_Of_Parent`) top-down.
	layout_percent_top_down(ctx.root)

	// Pass 3: Bottom-up `.Children_Sum` (X first so wrapped text knows its width, then Y).
	layout_children_sum(ctx, ctx.root, .X)
	layout_resolve_axis(ctx, ctx.root, .X)
	layout_wrap_text_pass(ctx, ctx.root)
	layout_children_sum(ctx, ctx.root, .Y)
	layout_resolve_axis(ctx, ctx.root, .Y)

	// Pass 5: Compute final screen rects, alignment, floating positions, scroll clamping & scissor rects.
	root_clip := Rect{0, 0, ctx.win_w, ctx.win_h}
	ctx.root.rect = Rect{0, 0, ctx.root.computed_size[0], ctx.root.computed_size[1]}
	ctx.root.scissor_rect = root_clip
	layout_position_children(ctx, ctx.root, root_clip)
	ctx.layout_done_frame = ctx.frame_index
	ui_invalidate_occlusion_cache(ctx)

	// Update interactive scrollbar thumb dragging if active.
	handle_scrollbar_drag(ctx, ctx.root)
}

// Swaps `new_child` (just appended to `parent` via `ui_make_box`) into `old_child`'s exact
// sibling slot, detaches and hides `old_child`, and lets `ui_end_frame` prune `old_child`.
ui_replace_child_box :: proc(ctx: ^UI_Context, parent, old_child, new_child: ^UI_Box) {
	if parent == nil || old_child == nil || new_child == nil || old_child == new_child do return

	// Detach `new_child` from its current position in `parent`
	if new_child.parent == parent {
		if new_child.prev != nil {
			new_child.prev.next = new_child.next
		} else if parent.first_child == new_child {
			parent.first_child = new_child.next
		}
		if new_child.next != nil {
			new_child.next.prev = new_child.prev
		} else if parent.last_child == new_child {
			parent.last_child = new_child.prev
		}
		parent.child_count -= 1
	}

	// Splice `new_child` into `old_child`'s slot
	new_child.parent = parent
	new_child.prev = old_child.prev
	new_child.next = old_child.next
	if old_child.prev != nil {
		old_child.prev.next = new_child
	} else if parent.first_child == old_child {
		parent.first_child = new_child
	}
	if old_child.next != nil {
		old_child.next.prev = new_child
	} else if parent.last_child == old_child {
		parent.last_child = new_child
	}

	old_child.parent = nil
	old_child.prev = nil
	old_child.next = nil
	old_child.flags += {.Hidden}
	if ctx.frame_index > 0 {
		old_child.last_frame_touched = ctx.frame_index - 1
	}
	if old_child.effective_layer > LAYER_MAIN || new_child.effective_layer > LAYER_MAIN {
		ui_invalidate_occlusion_cache(ctx)
	}
}

// Lays out a newly materialized child subtree inside a precomputed `slot_rect` on the same
// frame without re-running global scroll easing or touching sibling boxes (used by C3).
ui_layout_box_in_slot :: proc(ctx: ^UI_Context, box: ^UI_Box, slot_rect: Rect, align_x: UI_Align, parent_clip: Rect) {
	if box == nil do return
	parent_layer := box.parent != nil ? box.parent.effective_layer : LAYER_MAIN
	propagate_layers(box, parent_layer)
	layout_standalone(ctx, box)

	slot_w := max(0.0, rect_w(slot_rect))
	slot_h := max(0.0, rect_h(slot_rect))
	if box.style.size.width.kind == .Percent_Of_Parent {
		box.computed_size[0] = slot_w * box.style.size.width.value
	} else if box.style.size.width.kind == .Grow {
		box.computed_size[0] = slot_w
	}
	if box.style.size.height.kind == .Percent_Of_Parent {
		box.computed_size[1] = slot_h * box.style.size.height.value
	} else if box.style.size.height.kind == .Grow {
		box.computed_size[1] = slot_h
	}
	clamp_box_min_max(box, .X)
	clamp_box_min_max(box, .Y)

	layout_percent_top_down(box)
	layout_children_sum(ctx, box, .X)
	layout_resolve_axis(ctx, box, .X)
	layout_wrap_text_pass(ctx, box)
	layout_children_sum(ctx, box, .Y)
	layout_resolve_axis(ctx, box, .Y)

	bx := slot_rect.x0
	if align_x == .End {
		bx = slot_rect.x1 - box.computed_size[0]
	} else if align_x == .Center {
		bx = slot_rect.x0 + max(0.0, (slot_w - box.computed_size[0]) * 0.5)
	}
	box.rect = Rect{bx, slot_rect.y0, bx + box.computed_size[0], slot_rect.y0 + box.computed_size[1]}
	box.scissor_rect = parent_clip
	layout_position_children(ctx, box, parent_clip)
}

// Shifts a scroll container's `scroll.y` to `new_scroll_y` (clamped) and translates all of its
// already-laid-out descendant rects on the SAME frame without re-running layout or double-stepping
// animations (used by C8 follow-bottom, reader anchor preservation, C9 glide, and B7 jump).
ui_shift_scroll_children_y :: proc(sb: ^UI_Box, new_scroll_y: f32) {
	if sb == nil do return
	max_sy := max(0.0, sb.view_bounds.y - rect_h(sb.rect))
	clamped := clamp(new_scroll_y, 0.0, max_sy)
	dy := sb.scroll.y - clamped
	sb.scroll.y = clamped
	if abs(dy) < 1e-4 do return

	shift_rec :: proc(box: ^UI_Box, dy: f32, parent_clip: Rect) {
		box.rect.y0 += dy
		box.rect.y1 += dy
		box.scissor_rect = parent_clip
		child_clip := parent_clip
		if (.Clip in box.flags) && !(.No_Clip in box.flags) {
			child_clip = rect_intersect(parent_clip, rect_expand_edges(box.rect, box.style.clip_overflow))
		}
		for c := box.first_child; c != nil; c = c.next {
			if .Hidden in c.flags do continue
			shift_rec(c, dy, child_clip)
		}
	}

	sb_clip := sb.scissor_rect
	if (.Clip in sb.flags) && !(.No_Clip in sb.flags) {
		sb_clip = rect_intersect(sb_clip, rect_expand_edges(sb.rect, sb.style.clip_overflow))
	}
	for c := sb.first_child; c != nil; c = c.next {
		if .Hidden in c.flags do continue
		shift_rec(c, dy, sb_clip)
	}
}

// Shifts a horizontal scroll container's `scroll.x` to `new_scroll_x` (clamped) and translates all of
// its already-laid-out descendant rects on the SAME frame (used by B2 horizontal tab-strip scrolling).
ui_shift_scroll_children_x :: proc(sb: ^UI_Box, new_scroll_x: f32) {
	if sb == nil do return
	max_sx := max(0.0, sb.view_bounds.x - rect_w(sb.rect))
	clamped := clamp(new_scroll_x, 0.0, max_sx)
	dx := sb.scroll.x - clamped
	sb.scroll.x = clamped
	if abs(dx) < 1e-4 do return

	shift_rec :: proc(box: ^UI_Box, dx: f32, parent_clip: Rect) {
		box.rect.x0 += dx
		box.rect.x1 += dx
		box.scissor_rect = parent_clip
		child_clip := parent_clip
		if (.Clip in box.flags) && !(.No_Clip in box.flags) {
			child_clip = rect_intersect(parent_clip, rect_expand_edges(box.rect, box.style.clip_overflow))
		}
		for c := box.first_child; c != nil; c = c.next {
			if .Hidden in c.flags do continue
			shift_rec(c, dx, child_clip)
		}
	}

	sb_clip := sb.scissor_rect
	if (.Clip in sb.flags) && !(.No_Clip in sb.flags) {
		sb_clip = rect_intersect(sb_clip, rect_expand_edges(sb.rect, sb.style.clip_overflow))
	}
	for c := sb.first_child; c != nil; c = c.next {
		if .Hidden in c.flags do continue
		shift_rec(c, dx, sb_clip)
	}
}

@(private)
propagate_layers :: proc(box: ^UI_Box, inherited: i32) {
	eff := max(inherited, box.style.layer_index)
	box.effective_layer = eff
	for c := box.first_child; c != nil; c = c.next {
		propagate_layers(c, eff)
	}
}

@(private)
layout_standalone :: proc(ctx: ^UI_Context, box: ^UI_Box) {
	if .Hidden in box.flags {
		box.computed_size = {0, 0}
		return
	}

	pad_x := box.style.padding[0] + box.style.padding[2]
	pad_y := box.style.padding[1] + box.style.padding[3]
	line_h := max(box.style.font.size_dp * 1.45, 14.0)

	// Width
	switch box.style.size.width.kind {
	case .Pixels:
		box.computed_size[0] = box.style.size.width.value
	case .Text_Content:
		tw := ui_measure_text(ctx, box.text, box.style.font)
		iw := box.icon != .None ? (box.icon_size > 0 ? box.icon_size + 6.0 : 18.0) : 0.0
		box.computed_size[0] = tw + iw + pad_x + box.style.size.width.value
	case .Null, .Percent_Of_Parent, .Children_Sum, .Grow:
		box.computed_size[0] = 0
	}

	// Height
	switch box.style.size.height.kind {
	case .Pixels:
		box.computed_size[1] = box.style.size.height.value
	case .Text_Content:
		th := len(box.text) > 0 ? line_h : (box.icon != .None ? max(box.icon_size, 16.0) : 0.0)
		box.computed_size[1] = th + pad_y + box.style.size.height.value
	case .Null, .Percent_Of_Parent, .Children_Sum, .Grow:
		box.computed_size[1] = 0
	}

	clamp_box_min_max(box, .X)
	clamp_box_min_max(box, .Y)

	for c := box.first_child; c != nil; c = c.next {
		layout_standalone(ctx, c)
	}
}

@(private)
layout_percent_top_down :: proc(box: ^UI_Box) {
	if .Hidden in box.flags do return
	inner_w := max(0.0, box.computed_size[0] - box.style.padding[0] - box.style.padding[2])
	inner_h := max(0.0, box.computed_size[1] - box.style.padding[1] - box.style.padding[3])

	for c := box.first_child; c != nil; c = c.next {
		if .Hidden in c.flags do continue
		if c.style.size.width.kind == .Percent_Of_Parent && inner_w > 0 {
			c.computed_size[0] = inner_w * c.style.size.width.value
			clamp_box_min_max(c, .X)
		}
		if c.style.size.height.kind == .Percent_Of_Parent && inner_h > 0 {
			c.computed_size[1] = inner_h * c.style.size.height.value
			clamp_box_min_max(c, .Y)
		}
		layout_percent_top_down(c)
	}
}

@(private)
layout_children_sum :: proc(ctx: ^UI_Context, box: ^UI_Box, axis: UI_Axis) {
	if .Hidden in box.flags do return
	ai := int(axis)

	// Recurse bottom-up first
	for c := box.first_child; c != nil; c = c.next {
		layout_children_sum(ctx, c, axis)
	}

	sz := axis == .X ? box.style.size.width : box.style.size.height
	if sz.kind != .Children_Sum do return

	pad := axis == .X ? (box.style.padding[0] + box.style.padding[2]) : (box.style.padding[1] + box.style.padding[3])
	total: f32 = 0
	count := 0
	for c := box.first_child; c != nil; c = c.next {
		if .Hidden in c.flags do continue
		if is_floating_on_axis(c, axis) do continue
		if box.style.direction == axis {
			total += c.computed_size[ai]
			count += 1
		} else {
			if c.computed_size[ai] > total {
				total = c.computed_size[ai]
			}
		}
	}
	if box.style.direction == axis && count > 1 {
		total += box.style.gap * f32(count - 1)
	}
	box.computed_size[ai] = total + pad
	clamp_box_min_max(box, axis)
}

@(private)
layout_resolve_axis :: proc(ctx: ^UI_Context, box: ^UI_Box, axis: UI_Axis) {
	if .Hidden in box.flags do return
	ai := int(axis)
	pad := axis == .X ? (box.style.padding[0] + box.style.padding[2]) : (box.style.padding[1] + box.style.padding[3])
	inner := max(0.0, box.computed_size[ai] - pad)

	if box.style.direction == axis {
		// Main axis: first resolve any `.Percent_Of_Parent` children (needed when parent itself came from `.Grow`),
		// then compute fixed sum + grow/shrink weights.
		for c := box.first_child; c != nil; c = c.next {
			if .Hidden in c.flags || is_floating_on_axis(c, axis) do continue
			csz := axis == .X ? c.style.size.width : c.style.size.height
			if csz.kind == .Percent_Of_Parent && inner > 0 {
				c.computed_size[ai] = inner * csz.value
				clamp_box_min_max(c, axis)
			}
		}

		fixed_sum: f32 = 0
		grow_weight: f32 = 0
		shrink_weight: f32 = 0
		flow_count := 0
		for c := box.first_child; c != nil; c = c.next {
			if .Hidden in c.flags || is_floating_on_axis(c, axis) do continue
			flow_count += 1
			csz := axis == .X ? c.style.size.width : c.style.size.height
			if csz.kind == .Grow {
				grow_weight += max(csz.value, 0.01)
			} else {
				fixed_sum += c.computed_size[ai]
				if csz.strictness < 1.0 {
					shrink_weight += c.computed_size[ai] * (1.0 - csz.strictness)
				}
			}
		}
		gaps := flow_count > 1 ? box.style.gap * f32(flow_count - 1) : 0.0
		remaining := inner - fixed_sum - gaps

		if grow_weight > 0 && remaining > 0 {
			for c := box.first_child; c != nil; c = c.next {
				if .Hidden in c.flags || is_floating_on_axis(c, axis) do continue
				csz := axis == .X ? c.style.size.width : c.style.size.height
				if csz.kind == .Grow {
					c.computed_size[ai] = remaining * (max(csz.value, 0.01) / grow_weight)
					clamp_box_min_max(c, axis)
				}
			}
		} else if remaining < 0 && !is_scroll_on_axis(box, axis) && shrink_weight > 0 {
			// Iterative shrink (up to 3 passes) so when one child hits `min_size`, residual overflow redistributes cleanly.
			for _ in 0 ..< 3 {
				cur_sum: f32 = 0
				avail_weight: f32 = 0
				for c := box.first_child; c != nil; c = c.next {
					if .Hidden in c.flags || is_floating_on_axis(c, axis) do continue
					csz := axis == .X ? c.style.size.width : c.style.size.height
					if csz.kind != .Grow {
						cur_sum += c.computed_size[ai]
						min_lim := c.style.min_size[ai]
						if csz.strictness < 1.0 && c.computed_size[ai] > min_lim + 0.01 {
							avail_weight += (c.computed_size[ai] - min_lim) * (1.0 - csz.strictness)
						}
					}
				}
				overflow := cur_sum + gaps - inner
				if overflow <= 0.1 || avail_weight <= 0.01 do break
				for c := box.first_child; c != nil; c = c.next {
					if .Hidden in c.flags || is_floating_on_axis(c, axis) do continue
					csz := axis == .X ? c.style.size.width : c.style.size.height
					min_lim := c.style.min_size[ai]
					if csz.kind != .Grow && csz.strictness < 1.0 && c.computed_size[ai] > min_lim + 0.01 {
						slack := (c.computed_size[ai] - min_lim) * (1.0 - csz.strictness)
						delta := min(c.computed_size[ai] - min_lim, overflow * (slack / avail_weight))
						c.computed_size[ai] = max(min_lim, c.computed_size[ai] - delta)
						clamp_box_min_max(c, axis)
					}
				}
			}
		}
	} else {
		// Cross axis: resolve `.Grow`, `.Percent_Of_Parent`, `.Stretch`, and strictness overflow
		cross_align := axis == .X ? box.style.align.x : box.style.align.y
		for c := box.first_child; c != nil; c = c.next {
			if .Hidden in c.flags do continue
			csz := axis == .X ? c.style.size.width : c.style.size.height
			self_align := axis == .X ? c.style.align_self.x : c.style.align_self.y
			eff_align := self_align != .None ? self_align : cross_align
			if csz.kind == .Grow || (csz.kind == .Null && eff_align == .Stretch) {
				c.computed_size[ai] = inner
				clamp_box_min_max(c, axis)
			} else if csz.kind == .Percent_Of_Parent {
				c.computed_size[ai] = inner * csz.value
				clamp_box_min_max(c, axis)
			} else if c.computed_size[ai] > inner && !is_scroll_on_axis(box, axis) && csz.strictness < 1.0 {
				c.computed_size[ai] = inner
				clamp_box_min_max(c, axis)
			}
		}
	}

	// Recurse top-down now that children have resolved sizes on `axis`
	for c := box.first_child; c != nil; c = c.next {
		layout_resolve_axis(ctx, c, axis)
	}
}

// Wraps `.Text_Wrap` boxes (and invokes `measure_height` hooks) once their X width is resolved so Y height is exact before Y Children_Sum!
@(private)
layout_wrap_text_pass :: proc(ctx: ^UI_Context, box: ^UI_Box) {
	if .Hidden in box.flags do return
	if box.measure_height != nil {
		pad_x := box.style.padding[0] + box.style.padding[2]
		pad_y := box.style.padding[1] + box.style.padding[3]
		avail_w := max(48.0, box.computed_size[0] - pad_x)
		measured_h := box.measure_height(ctx, box, avail_w)
		if box.style.size.height.kind == .Text_Content || box.style.size.height.kind == .Children_Sum {
			box.computed_size[1] = measured_h + pad_y + box.style.size.height.value
			clamp_box_min_max(box, .Y)
		}
	} else if (.Text_Wrap in box.flags) && len(box.text) > 0 {
		pad_x := box.style.padding[0] + box.style.padding[2]
		pad_y := box.style.padding[1] + box.style.padding[3]
		avail_w := max(48.0, box.computed_size[0] - pad_x)
		box.wrapped_lines = ui_wrap_text_lines(ctx, box.text, avail_w, box.style.font)
		if (.Text_Balance in box.flags) && len(box.wrapped_lines) >= 2 && len(box.wrapped_lines) <= 4 {
			box.wrapped_lines = ui_balance_text_lines(ctx, box.text, avail_w, box.style.font, box.wrapped_lines)
		}
		line_h := max(box.style.font.size_dp * 1.52, 16.0)
		if box.style.size.height.kind == .Text_Content || box.style.size.height.kind == .Children_Sum {
			box.computed_size[1] = f32(max(len(box.wrapped_lines), 1)) * line_h + pad_y + box.style.size.height.value
			clamp_box_min_max(box, .Y)
		}
	}
	for c := box.first_child; c != nil; c = c.next {
		layout_wrap_text_pass(ctx, c)
	}
}

// Typographic `text-wrap: balance` for short 2–4 line headings, descriptions, and empty
// states: binary-searches the narrowest wrap width that preserves the original line count,
// eliminating orphan words and ragged trailing lines. Never adds lines; falls back to the
// plain greedy wrap whenever a narrower width cannot hold the line count.
ui_balance_text_lines :: proc(ctx: ^UI_Context, text: string, max_w: f32, font: UI_Font_Spec, plain_lines: []string) -> []string {
	n := len(plain_lines)
	if n < 2 || n > 4 || len(text) == 0 {
		return plain_lines
	}
	// Shortest single-line width is the theoretical lower bound; skip when already tight.
	total_w := ui_measure_text(ctx, text, font)
	lo := max(total_w / f32(n) * 0.82, 48.0)
	hi := max_w
	if hi - lo < 2.0 {
		return plain_lines
	}
	best := plain_lines
	for _ in 0 ..< 18 {
		mid := (lo + hi) * 0.5
		lines := ui_wrap_text_lines(ctx, text, mid, font)
		if len(lines) <= n {
			if len(lines) == n {
				best = lines
			}
			hi = mid
		} else {
			lo = mid
		}
		if hi - lo < 1.0 do break
	}
	return best
}

@(private)
layout_position_children :: proc(ctx: ^UI_Context, box: ^UI_Box, parent_clip: Rect) {
	if .Hidden in box.flags do return

	inner_x0 := box.rect.x0 + box.style.padding[0]
	inner_y0 := box.rect.y0 + box.style.padding[1]
	inner_w := max(0.0, rect_w(box.rect) - box.style.padding[0] - box.style.padding[2])
	inner_h := max(0.0, rect_h(box.rect) - box.style.padding[1] - box.style.padding[3])

	// Measure total flow content size for main-axis alignment & scroll bounds
	main_axis := box.style.direction
	mi := int(main_axis)
	flow_sum: f32 = 0
	max_cross: f32 = 0
	flow_count := 0
	for c := box.first_child; c != nil; c = c.next {
		if .Hidden in c.flags || is_floating_on_axis(c, main_axis) do continue
		flow_sum += c.computed_size[mi]
		ci := 1 - mi
		if c.computed_size[ci] > max_cross do max_cross = c.computed_size[ci]
		flow_count += 1
	}
	if flow_count > 1 {
		flow_sum += box.style.gap * f32(flow_count - 1)
	}

	if main_axis == .X {
		box.view_bounds = {flow_sum + box.style.padding[0] + box.style.padding[2], max_cross + box.style.padding[1] + box.style.padding[3]}
	} else {
		box.view_bounds = {max_cross + box.style.padding[0] + box.style.padding[2], flow_sum + box.style.padding[1] + box.style.padding[3]}
	}

	// Clamp retained scroll offsets to live content bounds and ease the visible offset
	// toward `scroll_target` with frame-rate independent exponential damping (~16/s).
	// Scrollbar thumb drags write both fields directly (1:1); inside the `1e-3` epsilon
	// the offset snaps exactly onto the target so static content never spins VSync.
	if .Scroll_X in box.flags {
		max_sx := max(0.0, box.view_bounds.x - rect_w(box.rect))
		box.scroll_target.x = clamp(box.scroll_target.x, 0.0, max_sx)
		box.scroll.x = clamp(box.scroll.x, 0.0, max_sx)
		if ctx.disable_animations_this_frame {
			box.scroll.x = box.scroll_target.x
		} else if abs(box.scroll_target.x - box.scroll.x) > 1e-3 {
			next, active := step_continuous(box.scroll.x, box.scroll_target.x, 16.0, ctx.dt_s)
			box.scroll.x = next
			if active do ctx.animating = true
		}
	} else {
		box.scroll.x = 0
		box.scroll_target.x = 0
	}
	if .Scroll_Y in box.flags {
		max_sy := max(0.0, box.view_bounds.y - rect_h(box.rect))
		box.scroll_target.y = clamp(box.scroll_target.y, 0.0, max_sy)
		box.scroll.y = clamp(box.scroll.y, 0.0, max_sy)
		if ctx.disable_animations_this_frame {
			box.scroll.y = box.scroll_target.y
		} else if abs(box.scroll_target.y - box.scroll.y) > 1e-3 {
			next, active := step_continuous(box.scroll.y, box.scroll_target.y, 16.0, ctx.dt_s)
			box.scroll.y = next
			if active do ctx.animating = true
		}
	} else {
		box.scroll.y = 0
		box.scroll_target.y = 0
	}

	main_inner := main_axis == .X ? inner_w : inner_h
	main_align := main_axis == .X ? box.style.align.x : box.style.align.y
	cursor: f32 = 0
	extra_gap: f32 = 0
	free_space := max(0.0, main_inner - flow_sum)
	switch main_align {
	case .None, .Start, .Stretch:
	case .End:
		cursor = free_space
	case .Center:
		cursor = free_space * 0.5
	case .Space_Between:
		if flow_count > 1 do extra_gap = free_space / f32(flow_count - 1)
	case .Space_Around:
		if flow_count > 0 {
			step := free_space / f32(flow_count)
			cursor = step * 0.5
			extra_gap = step
		}
	case .Space_Evenly:
		if flow_count > 0 {
			step := free_space / f32(flow_count + 1)
			cursor = step
			extra_gap = step
		}
	}

	child_clip := parent_clip
	if (.Clip in box.flags) && !(.No_Clip in box.flags) {
		// `clip_overflow` widens the scissor by a few dp so 1px borders, focus outlines,
		// and hairline accents on children hugging the edge are never shaved off.
		expanded := rect_expand_edges(box.rect, box.style.clip_overflow)
		child_clip = rect_intersect(parent_clip, expanded)
	}

	for c := box.first_child; c != nil; c = c.next {
		if .Hidden in c.flags do continue

		cx := inner_x0 - box.scroll.x
		cy := inner_y0 - box.scroll.y

		if (.Float_X in c.flags) || (.Float_Y in c.flags) {
			if .Float_X in c.flags {
				cx = box.rect.x0 + c.float_pos.x
			}
			if .Float_Y in c.flags {
				cy = box.rect.y0 + c.float_pos.y
			}
		} else if main_axis == .X {
			cx += cursor
			align_y := c.style.align_self.y != .None ? c.style.align_self.y : box.style.align.y
			switch align_y {
			case .Center: cy += max(0.0, (inner_h - c.computed_size[1]) * 0.5)
			case .End:    cy += max(0.0, inner_h - c.computed_size[1])
			case .None, .Start, .Stretch, .Space_Between, .Space_Around, .Space_Evenly:
			}
			cursor += c.computed_size[0] + box.style.gap + extra_gap
		} else {
			cy += cursor
			align_x := c.style.align_self.x != .None ? c.style.align_self.x : box.style.align.x
			switch align_x {
			case .Center: cx += max(0.0, (inner_w - c.computed_size[0]) * 0.5)
			case .End:    cx += max(0.0, inner_w - c.computed_size[0])
			case .None, .Start, .Stretch, .Space_Between, .Space_Around, .Space_Evenly:
			}
			cursor += c.computed_size[1] + box.style.gap + extra_gap
		}

		c.rect = Rect{cx, cy, cx + c.computed_size[0], cy + c.computed_size[1]}
		c_clip := child_clip
		if (.Float_X in c.flags) && (.Float_Y in c.flags) && c.effective_layer > box.effective_layer {
			c_clip = Rect{0, 0, ctx.win_w, ctx.win_h}
		}
		c.scissor_rect = c_clip
		layout_position_children(ctx, c, c_clip)
	}
}

@(private)
clamp_box_min_max :: proc(box: ^UI_Box, axis: UI_Axis) {
	ai := int(axis)
	if box.style.min_size[ai] > 0 && box.computed_size[ai] < box.style.min_size[ai] {
		box.computed_size[ai] = box.style.min_size[ai]
	}
	if box.style.max_size[ai] > 0 && box.computed_size[ai] > box.style.max_size[ai] {
		box.computed_size[ai] = box.style.max_size[ai]
	}
}

@(private)
is_floating_on_axis :: proc(box: ^UI_Box, axis: UI_Axis) -> bool {
	return axis == .X ? (.Float_X in box.flags) : (.Float_Y in box.flags)
}

@(private)
is_scroll_on_axis :: proc(box: ^UI_Box, axis: UI_Axis) -> bool {
	return axis == .X ? (.Scroll_X in box.flags) : (.Scroll_Y in box.flags)
}

// ============================================================================
// Z-Ordered Layer Bucket Emitter (`UI_Box` Tree -> `Draw_List`)
// ============================================================================

@(private)
Layer_Root :: struct {
	layer: i32,
	order: int,
	box:   ^UI_Box,
}

ui_emit_draw_list :: proc(ctx: ^UI_Context, dl: ^Draw_List, theme: ^Theme) {
	if ctx.root == nil do return

	// Collect all layer roots (root itself + any box whose `effective_layer` > parent's `effective_layer`)
	roots := make([dynamic]Layer_Root, context.temp_allocator)
	collect_layer_roots(ctx.root, -1000000, &roots)

	slice.sort_by(roots[:], proc(a, b: Layer_Root) -> bool {
		if a.layer != b.layer do return a.layer < b.layer
		return a.order < b.order
	})

	for lr in roots {
		emit_box_subtree(ctx, lr.box, dl, theme, lr.layer, 1.0, {1.0, 1.0}, {0, 0}, false, Rect{0, 0, ctx.win_w, ctx.win_h})
	}
}

@(private)
collect_layer_roots :: proc(box: ^UI_Box, parent_layer: i32, out: ^[dynamic]Layer_Root) {
	if .Hidden in box.flags do return
	if box.effective_layer != parent_layer {
		append(out, Layer_Root{layer = box.effective_layer, order = len(out), box = box})
	}
	for c := box.first_child; c != nil; c = c.next {
		collect_layer_roots(c, box.effective_layer, out)
	}
}

@(private)
emit_box_subtree :: proc(
	ctx: ^UI_Context,
	box: ^UI_Box,
	dl: ^Draw_List,
	theme: ^Theme,
	bucket_layer: i32,
	parent_opacity: f32,
	parent_scale: Vec2,
	parent_pivot: Vec2,
	has_parent_scale: bool,
	parent_clip: Rect,
) {
	if .Hidden in box.flags do return

	eff_opacity := parent_opacity * clamp(box.style.opacity, 0.0, 1.0)
	if eff_opacity <= 0.001 do return

	// Apply anchor scaling transform when `.Layer` animation is active (`100ms` popup reveal)
	cur_scale := parent_scale
	cur_pivot := parent_pivot
	cur_scaled := has_parent_scale

	r := box.rect
	if cur_scaled {
		r = transform_rect_around_pivot(r, cur_pivot, cur_scale)
	}
	if (.Layer in box.flags) && (abs(box.style.scale.x - 1.0) > 1e-4 || abs(box.style.scale.y - 1.0) > 1e-4) {
		piv := Vec2{
			r.x0 + rect_w(r) * box.style.anchor.x,
			r.y0 + rect_h(r) * box.style.anchor.y,
		}
		r = transform_rect_around_pivot(r, piv, box.style.scale)
		cur_scale = {cur_scale.x * box.style.scale.x, cur_scale.y * box.style.scale.y}
		cur_pivot = piv
		cur_scaled = true
	}

	box.draw_rect = r
	box.draw_opacity = eff_opacity
	box.draw_scale = cur_scale.x

	clip := parent_clip
	if (.No_Clip in box.flags) {
		clip = Rect{0, 0, ctx.win_w, ctx.win_h}
	} else if rect_is_empty(clip) {
		return
	}

	// ---- Glass-Odin R_Backdrop_Part 3-Step Ordering: `.Capture -> Scrim & Shadow -> .Draw` ----
	has_glass := (.Draw_Backdrop_Blur in box.flags) && box.style.backdrop_blur > 0
	if has_glass {
		// Step 1: Capture clean scene BEFORE scrim and outer Gaussian drop shadow!
		dl_push_backdrop_capture(dl, r, box.style.backdrop_blur)
	}

	// Step 2a: Full-viewport scrim (for Command Palette `0.35` / Modal `0.45`) drawn AFTER `.Capture`!
	if box.style.scrim_color.a > 0.001 {
		dl_push_rect(dl, Rect{0, 0, ctx.win_w, ctx.win_h}, color_with_alpha(box.style.scrim_color, box.style.scrim_color.a * eff_opacity))
	}

	// Step 2b: 4-strip Abramowitz-Stegun `erf()` analytic Gaussian outer drop shadow
	if (.Draw_Drop_Shadow in box.flags) && box.style.shadow.blur_radius > 0 && box.style.shadow.color.a > 0.001 {
		sh_col := color_with_alpha(box.style.shadow.color, box.style.shadow.color.a * eff_opacity)
		dl_push_shadow(dl, r, box.style.shadow.offset.x, box.style.shadow.offset.y, box.style.shadow.blur_radius, sh_col, box.style.border_radius, clip)
	}

	// Step 3: Pass 2 vertical blur + rounded-rect SDF clip + Rec.709 `backdrop_lift` + `eff_opacity`
	if has_glass {
		dl_push_backdrop_draw(dl, r, box.style.border_radius, box.style.backdrop_blur, eff_opacity, box.style.backdrop_lift)
	}

	// Step 4a: Surface / Background fill
	if (.Draw_Background in box.flags) && box.style.background_color.a > 0.001 {
		bg := color_with_alpha(box.style.background_color, box.style.background_color.a * eff_opacity)
		dl_push_rect_radii(dl, r, bg, box.style.border_radius, clip)
	}

	// Step 4b: `1px` inset SDF border
	if (.Draw_Border in box.flags) && box.style.border_color.a > 0.001 {
		bc := color_with_alpha(box.style.border_color, box.style.border_color.a * eff_opacity)
		dl_push_border_radii(dl, r, bc, box.style.border_radius, max(box.style.border_width, 1.0), false, clip)
	}

	// Step 4c: Flagship L3 Frosted Glass soft-fading `1px` top inner specular edge sheen
	// (`rgba(255,255,255,0.11)` dark / `rgba(255,255,255,0.72)` light) inside the inset border!
	if has_glass && rect_w(r) > 12.0 && rect_h(r) > 6.0 {
		sheen_a: f32 = (theme.is_dark ? 0.11 : 0.72) * eff_opacity
		sheen_mid := Color{1.0, 1.0, 1.0, sheen_a}
		sheen_end := Color{1.0, 1.0, 1.0, 0.0}
		inset_x := max(box.style.border_radius[0] * 0.55, 2.0)
		sheen_h := 1.0 / max(dl.dpi_scale, 1.0)
		sx0 := r.x0 + inset_x
		sx1 := r.x1 - inset_x
		sw := sx1 - sx0
		if sw > 4.0 {
			sy0 := r.y0 + sheen_h
			sy1 := r.y0 + sheen_h * 2.0
			fade_w := min(sw * 0.22, 28.0)
			dl_push_rect_gradient_h(dl, Rect{sx0, sy0, sx0 + fade_w, sy1}, sheen_end, sheen_mid, {}, clip)
			if sw > fade_w * 2.0 {
				dl_push_rect(dl, Rect{sx0 + fade_w, sy0, sx1 - fade_w, sy1}, sheen_mid, 0, clip)
			}
			dl_push_rect_gradient_h(dl, Rect{sx1 - fade_w, sy0, sx1, sy1}, sheen_mid, sheen_end, {}, clip)
		}
	}

	// Optional focus ring (`outline_color` `#2f6feb`) — focus etiquette: suppressed on
	// non-text-input controls while the user is pointer-driving, always honored for
	// text inputs (their caret/border state is part of the control itself).
	if (.Draw_Outline in box.flags) && box.style.outline_color.a > 0.001 {
		is_text_input := .Text_Input in box.flags
		if is_text_input || ctx.using_keyboard_navigation {
			oc := color_with_alpha(box.style.outline_color, box.style.outline_color.a * eff_opacity)
			dl_push_border_radii(dl, r, oc, box.style.border_radius, 1.5, false, clip)
		}
	}

	// Vector icon (1.5px stroke Lucide style)
	if box.icon != .None {
		ic_sz := box.icon_size > 0 ? box.icon_size : 14.0
		ic_col := box.icon_color.a > 0.001 ? box.icon_color : box.style.text_color
		ic_col = color_with_alpha(ic_col, ic_col.a * eff_opacity)
		ic_center := Vec2{r.x0 + rect_w(r) * 0.5, r.y0 + rect_h(r) * 0.5}
		if (.Draw_Text in box.flags) && len(box.text) > 0 {
			ic_center = Vec2{r.x0 + box.style.padding[0] + ic_sz * 0.5, r.y0 + rect_h(r) * 0.5}
		}
		draw_vector_icon(dl, box.icon, ic_center, ic_sz * cur_scale.x, ic_col, clip, box.icon_rotation)
	}

	// Text content (aligned, truncated, or multi-line wrapped)
	if (.Draw_Text in box.flags) && len(box.text) > 0 {
		tc := color_with_alpha(box.style.text_color, box.style.text_color.a * eff_opacity)
		text_clip := rect_intersect(clip, r)
		left_pad := box.style.padding[0]
		if box.icon != .None {
			left_pad += (box.icon_size > 0 ? box.icon_size : 14.0) + 6.0
		}
		right_pad := box.style.padding[2]
		avail_w := max(0.0, rect_w(r) - left_pad - right_pad)
		font_sz := box.style.font.size_dp * cur_scale.x

		is_bold := box.style.font.weight >= 600
		is_italic := box.style.font.is_italic
		if (.Text_Wrap in box.flags) && len(box.wrapped_lines) > 0 {
			line_h := max(font_sz * 1.52, 16.0)
			half_leading := max(0.0, (line_h - font_sz) * 0.5)
			ty := r.y0 + box.style.padding[1] + half_leading - 0.25
			line_spec := UI_Font_Spec{size_dp = font_sz, weight = box.style.font.weight, is_mono = box.style.font.is_mono, is_italic = is_italic}
			for line in box.wrapped_lines {
				if ty + line_h - half_leading >= text_clip.y0 && ty - half_leading <= text_clip.y1 {
					tx := r.x0 + left_pad
					switch box.style.text_align {
					case .Center, .Top_Center, .Bottom_Center:
						lw := ui_measure_text(ctx, line, line_spec)
						tx = r.x0 + left_pad + max(0.0, (avail_w - lw) * 0.5)
					case .Center_Right, .Top_Right, .Bottom_Right:
						lw := ui_measure_text(ctx, line, line_spec)
						tx = r.x1 - right_pad - lw
					case .None, .Center_Left, .Top_Left, .Bottom_Left:
					}
					dl_push_text(dl, tx, ty, line, font_sz, tc, box.style.font.is_mono, text_clip, is_bold, is_italic)
				}
				ty += line_h
			}
		} else {
			draw_str := box.text
			if .Text_Truncate in box.flags {
				draw_str = ellipsize_text(box.text, avail_w, font_sz, box.style.font.is_mono, ctx.measure_fn, ctx.measure_ud, is_bold)
			}
			tx := r.x0 + left_pad
			ty := r.y0 + (rect_h(r) - font_sz) * 0.5 - 0.25
			switch box.style.text_align {
			case .Center, .Top_Center, .Bottom_Center:
				tw := ui_measure_text(ctx, draw_str, UI_Font_Spec{size_dp = font_sz, weight = box.style.font.weight, is_mono = box.style.font.is_mono})
				tx = r.x0 + left_pad + max(0.0, (avail_w - tw) * 0.5)
			case .Center_Right, .Top_Right, .Bottom_Right:
				tw := ui_measure_text(ctx, draw_str, UI_Font_Spec{size_dp = font_sz, weight = box.style.font.weight, is_mono = box.style.font.is_mono})
				tx = r.x1 - right_pad - tw
			case .None, .Center_Left, .Top_Left, .Bottom_Left:
			}
			switch box.style.text_align {
			case .Top_Left, .Top_Center, .Top_Right:
				ty = r.y0 + box.style.padding[1]
			case .Bottom_Left, .Bottom_Center, .Bottom_Right:
				ty = r.y1 - box.style.padding[3] - font_sz
			case .None, .Center, .Center_Left, .Center_Right:
			}
			dl_push_text(dl, tx, ty, draw_str, font_sz, tc, box.style.font.is_mono, text_clip, is_bold, is_italic)
		}
	}

	// Custom draw hook (composer IME underline / caret / custom graphics)
	if box.custom_draw != nil {
		box.custom_draw(ctx, box, dl)
	}

	// Recurse into children that belong to this same layer bucket
	child_clip := clip
	if (.Clip in box.flags) && !(.No_Clip in box.flags) {
		child_clip = rect_intersect(clip, rect_expand_edges(r, box.style.clip_overflow))
	}
	for c := box.first_child; c != nil; c = c.next {
		if c.effective_layer != bucket_layer do continue
		emit_box_subtree(ctx, c, dl, theme, bucket_layer, eff_opacity, cur_scale, cur_pivot, cur_scaled, child_clip)
	}

	// Craft optical edge fade: soft gradient (transparent -> surface) over scroll edges
	// that actually hide overflow, replacing hard scissor cliffs. The fade blends toward
	// the container's own surface color, or toward the L1 clear color for translucent
	// chrome, so it never seams on solid pods nor on frosted glass.
	if (.Scroll_Y in box.flags) && (box.style.edge_fade[1] > 0.5 || box.style.edge_fade[3] > 0.5) {
		emit_scroll_edge_fade(ctx, box, dl, theme, r, clip)
	}

	// Glass-Odin `14dp` gutter / `6dp` wide / `2dp` radius floating scrollbar thumb when `.Scroll_Y` overflows
	if (.Scroll_Y in box.flags) && box.view_bounds.y > rect_h(box.rect) + 2.0 {
		thumb_r, ok := compute_vscrollbar_thumb(box)
		if ok {
			is_hot := (rect_contains(thumb_r, ctx.mouse) && !ui_point_occluded(ctx, ctx.mouse, box.effective_layer, include_local_controls = true)) || ui_key_eq(ctx.scrollbar_drag_key, box.key)
			sb_col := is_hot ? theme.scrollbar_active_color : theme.scrollbar_bar_color
			dl_push_rect(dl, thumb_r, color_with_alpha(sb_col, sb_col.a * eff_opacity), SCROLLBAR_THUMB_RAD, clip)
		}
	}
}

@(private)
emit_scroll_edge_fade :: proc(ctx: ^UI_Context, box: ^UI_Box, dl: ^Draw_List, theme: ^Theme, r, clip: Rect) {
	// Resolve fade color: frosted-glass surface tint on floating overlay layers (L3),
	// otherwise walk up the same-layer ancestor chain for the nearest drawn surface
	// (e.g., L2 solid reading pod `theme.background`), falling back to L1 `clear_color`.
	fade_base := dl.clear_color
	if box.effective_layer >= LAYER_FLOATING_BASE && theme.surface_color.a > 0.03 {
		fade_base = color_with_alpha(theme.surface_color, max(theme.surface_color.a, 0.60))
	} else {
		for p := box; p != nil && p.effective_layer == box.effective_layer; p = p.parent {
			if (.Draw_Background in p.flags) && p.style.background_color.a > 0.03 {
				fade_base = p.style.background_color
				break
			}
		}
	}
	if fade_base.a <= 0.02 do return
	gut: f32 = SCROLLBAR_GUTTER_DP * 0.5
	vh := rect_h(box.rect)
	ch := box.view_bounds.y
	// Top edge: hidden content above the current scroll offset
	fh := min(box.style.edge_fade[1], max(0.0, vh * 0.25))
	if box.scroll.y > 0.5 && fh > 0.5 {
		c0 := color_with_alpha(fade_base, fade_base.a * box.draw_opacity)
		c1 := color_with_alpha(fade_base, 0.0)
		dl_push_rect_gradient_v(dl, Rect{r.x0 + 1.0, r.y0 + 1.0, r.x1 - gut, min(r.y0 + 1.0 + fh, r.y1)}, c0, c1, {}, clip)
	}
	// Bottom edge: hidden content below the current viewport
	fb := min(box.style.edge_fade[3], max(0.0, vh * 0.25))
	if box.scroll.y < ch - vh - 0.5 && fb > 0.5 {
		c0 := color_with_alpha(fade_base, fade_base.a * box.draw_opacity)
		c1 := color_with_alpha(fade_base, 0.0)
		y0 := max(r.y1 - 1.0 - fb, r.y0)
		dl_push_rect_gradient_v(dl, Rect{r.x0 + 1.0, y0, r.x1 - gut, r.y1 - 1.0}, c1, c0, {}, clip)
	}
	_ = theme
	_ = ctx
}

@(private)
compute_vscrollbar_thumb :: proc(box: ^UI_Box) -> (Rect, bool) {
	vh := rect_h(box.rect)
	ch := box.view_bounds.y
	if ch <= vh + 1.0 || vh < 24.0 do return {}, false

	track_pad: f32 = 4.0
	track_h := max(12.0, vh - track_pad * 2.0)
	thumb_h := clamp(track_h * (vh / ch), 24.0, track_h)
	max_scroll := max(1.0, ch - vh)
	ratio := clamp(box.scroll.y / max_scroll, 0.0, 1.0)
	ty := box.rect.y0 + track_pad + (track_h - thumb_h) * ratio
	tx := box.rect.x1 - (SCROLLBAR_GUTTER_DP + SCROLLBAR_THUMB_W_DP) * 0.5
	return Rect{tx, ty, tx + SCROLLBAR_THUMB_W_DP, ty + thumb_h}, true
}

@(private)
handle_scrollbar_drag :: proc(ctx: ^UI_Context, box: ^UI_Box) {
	if .Hidden in box.flags do return
	if (.Scroll_Y in box.flags) && box.view_bounds.y > rect_h(box.rect) + 2.0 {
		thumb_r, ok := compute_vscrollbar_thumb(box)
		if ok {
			hit_r := Rect{thumb_r.x0 - 4.0, thumb_r.y0, thumb_r.x1 + 4.0, thumb_r.y1}
			if ctx.mouse_pressed[1] && rect_contains(hit_r, ctx.mouse) && !ui_point_occluded(ctx, ctx.mouse, box.effective_layer, include_local_controls = true) {
				ctx.scrollbar_drag_key = box.key
				ctx.scrollbar_drag_off = ctx.mouse.y - thumb_r.y0
				ctx.scrollbar_drag_last_y = ctx.mouse.y
			}
			if ui_key_eq(ctx.scrollbar_drag_key, box.key) && ctx.mouse_down[1] {
				if ui_point_occluded(ctx, ctx.mouse, box.effective_layer) {
					ctx.scrollbar_drag_key = ui_key_null()
				} else {
					vh := rect_h(box.rect)
					ch := box.view_bounds.y
					max_sy := max(0.0, ch - vh)
					// C8: Holding the scrollbar steady must NEVER overwrite scroll position when content grows.
					// Only recompute scroll position when the pointer actually moves.
					if abs(ctx.mouse.y - ctx.scrollbar_drag_last_y) > 0.01 {
						ctx.scrollbar_drag_last_y = ctx.mouse.y
						track_h := max(12.0, vh - 8.0)
						thumb_h := clamp(track_h * (vh / ch), 24.0, track_h)
						travel := max(1.0, track_h - thumb_h)
						ratio := clamp((ctx.mouse.y - ctx.scrollbar_drag_off - (box.rect.y0 + 4.0)) / travel, 0.0, 1.0)
						// Direct thumb manipulation is always instantaneous (1:1), never eased.
						new_sy := ratio * max_sy
						if abs(new_sy - box.scroll.y) > 0.01 {
							box.scroll.y = new_sy
							box.scroll_target.y = new_sy
							ctx.animating = true
						} else {
							box.scroll.y = new_sy
							box.scroll_target.y = new_sy
						}
					} else {
						box.scroll.y = clamp(box.scroll.y, 0.0, max_sy)
						box.scroll_target.y = box.scroll.y
					}
				}
			}
		}
	}
	for c := box.first_child; c != nil; c = c.next {
		handle_scrollbar_drag(ctx, c)
	}
}

@(private)
transform_rect_around_pivot :: proc(r: Rect, pivot, scale: Vec2) -> Rect {
	return Rect{
		x0 = pivot.x + (r.x0 - pivot.x) * scale.x,
		y0 = pivot.y + (r.y0 - pivot.y) * scale.y,
		x1 = pivot.x + (r.x1 - pivot.x) * scale.x,
		y1 = pivot.y + (r.y1 - pivot.y) * scale.y,
	}
}

// ============================================================================
// Automatic Hit-Testing, Titlebar Control Extraction & A11y Tree Export
// ============================================================================

ui_hit_test :: proc(ctx: ^UI_Context, x, y: f32) -> Ui_Hit_Kind {
	if x < 0 || y < 0 || x > ctx.win_w || y > ctx.win_h || ctx.root == nil {
		return .None
	}
	p := Vec2{x, y}
	best_layer := min(i32)
	best_kind := Ui_Hit_Kind.Control
	found := false

	walk_hit :: proc(box: ^UI_Box, p: Vec2, best_layer: ^i32, best_kind: ^Ui_Hit_Kind, found: ^bool) {
		if .Hidden in box.flags || .No_Touchy in box.flags do return
		if rect_is_empty(box.scissor_rect) do return
		if !rect_contains(box.scissor_rect, p) && box.effective_layer == LAYER_MAIN {
			return
		}
		hit_r := rect_expand_edges(box.rect, box.style.hit_overflow)
		if rect_contains(hit_r, p) {
			if .Text_Input in box.flags {
				if !found^ || box.effective_layer >= best_layer^ {
					best_layer^ = box.effective_layer
					best_kind^ = .Text
					found^ = true
				}
			} else if (.Titlebar_Control in box.flags) || (.Clickable in box.flags) || (.Mouse_Sink in box.flags) || box.effective_layer > LAYER_MAIN {
				if !found^ || box.effective_layer >= best_layer^ {
					best_layer^ = box.effective_layer
					best_kind^ = .Control
					found^ = true
				}
			} else if .Titlebar_Drag in box.flags {
				if !found^ || box.effective_layer >= best_layer^ {
					best_layer^ = box.effective_layer
					best_kind^ = .Drag
					found^ = true
				}
			}
		}
		for c := box.first_child; c != nil; c = c.next {
			walk_hit(c, p, best_layer, best_kind, found)
		}
	}

	walk_hit(ctx.root, p, &best_layer, &best_kind, &found)
	return best_kind
}

// Automatically extracts all visible `.Titlebar_Control` boxes in CSS px for `host.titlebar_controls`.
// When `suppress_main_layer` is true (a modal overlay covers the window), background `LAYER_MAIN`
// controls are excluded so OS titlebar passthrough cannot punch through the modal scrim (`W-NEW-01`).
ui_collect_titlebar_rects :: proc(ctx: ^UI_Context, out: ^[dynamic]Rect, suppress_main_layer: bool = false) {
	clear(out)
	if ctx.root == nil do return
	walk :: proc(box: ^UI_Box, out: ^[dynamic]Rect, suppress_main: bool) {
		if .Hidden in box.flags do return
		if (.Titlebar_Control in box.flags) && !rect_is_empty(box.rect) {
			if !(suppress_main && box.effective_layer == LAYER_MAIN) {
				vis := rect_intersect(box.rect, box.scissor_rect)
				if rect_w(vis) >= 2.0 && rect_h(vis) >= 2.0 {
					append(out, vis)
				}
			}
		}
		for c := box.first_child; c != nil; c = c.next {
			walk(c, out, suppress_main)
		}
	}
	walk(ctx.root, out, suppress_main_layer)
}

// Deterministic 53-bit safe auto-assigned accessibility ID derived from a box's retained `UI_Key`.
ui_auto_a11y_id :: #force_inline proc(key: UI_Key) -> u64 {
	if key.u64 == 0 do return 0
	return (key.u64 & 0x000FFFFFFFFFFFFF) | 0x0010000000000000
}

// Automatically builds the semantic `a11y.Tree` directly from the live `UI_Box` hierarchy!
ui_export_a11y_tree :: proc(ctx: ^UI_Context, tree: ^a11y.Tree) -> (changed: bool) {
	if ctx.root == nil || tree == nil do return false
	a11y.tree_begin(tree)
	next_auto_id := u64(100000)

	export_walk :: proc(ctx: ^UI_Context, box: ^UI_Box, parent_a11y_id: u64, tree: ^a11y.Tree, next_auto_id: ^u64) {
		if .Hidden in box.flags do return
		cur_parent := parent_a11y_id
		if box.role != .None {
			vis := rect_intersect(box.rect, box.scissor_rect)
			if box.role != .Window && (rect_w(vis) < 1.0 || rect_h(vis) < 1.0) {
				// Clipped completely out of viewport/container — omit from A11y tree!
				for c := box.first_child; c != nil; c = c.next {
					export_walk(ctx, c, cur_parent, tree, next_auto_id)
				}
				return
			}
			nid := box.a11y_id
			if nid == 0 {
				if box.key.u64 != 0 {
					// Keep auto-assigned IDs within IEEE-754 53-bit safe integer range for JSON bridges.
					nid = ui_auto_a11y_id(box.key)
				} else {
					nid = next_auto_id^
					next_auto_id^ += 1
				}
			}
			lbl := len(box.aria.label) > 0 ? box.aria.label : box.text
			r := box.role == .Window ? box.rect : vis
			a11y.tree_push(tree, a11y.Node{
				id       = nid,
				parent   = parent_a11y_id,
				role     = map_ui_role_to_a11y(box.role),
				name     = lbl,
				value    = box.aria.value_text,
				x        = r.x0,
				y        = r.y0,
				w        = rect_w(r),
				h        = rect_h(r),
				enabled  = !box.aria.disabled && !(.Disabled in box.flags),
				focused  = box.key.u64 != 0 && ui_key_eq(ctx.focus_key, box.key),
				selected = box.aria.selected,
				expanded = box.aria.expanded,
			})
			cur_parent = nid
		}
		for c := box.first_child; c != nil; c = c.next {
			export_walk(ctx, c, cur_parent, tree, next_auto_id)
		}
	}

	export_walk(ctx, ctx.root, 0, tree, &next_auto_id)
	return a11y.tree_end(tree)
}

@(private)
map_ui_role_to_a11y :: proc(r: UI_Role) -> a11y.Role {
	switch r {
	case .Window:                     return .Window
	case .Button, .Tab, .Checkbox, .Switch: return .Button
	case .Textbox:                    return .Text_Input
	case .Listbox, .Tablist:          return .List
	case .Option:                     return .List_Item
	case .Menu:                       return .Menu
	case .Menuitem:                   return .Menu_Item
	case .Dialog:                     return .Dialog
	case .Text, .Paragraph, .Heading, .Status, .Tooltip: return .Static
	case .None, .Group, .Toolbar:     return .Group
	}
	return .Group
}
