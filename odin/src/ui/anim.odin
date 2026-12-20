package pi_odin_ui

import "core:math"

// Glass-Odin Design System v1.0 Animation Engine (`docs/design-system.md` §6.1 & §7.1):
// 11 easing curves + unified 100ms anchor popup reveal (`0.95 -> 1.0`, `Ease_Out_Cubic`).

POPUP_REVEAL_DURATION_S     :: f64(0.100)
DROPDOWN_CHEVRON_DURATION_S :: f64(0.120)
TOAST_REVEAL_DURATION_S     :: f64(0.150)
DEFAULT_ANIM_DURATION_S     :: f64(0.150)

Easing_Kind :: enum u8 {
	Linear           = 0,
	Ease_In_Quad     = 1,
	Ease_Out_Quad    = 2,
	Ease_In_Out_Quad = 3,
	Ease_In_Cubic    = 4,
	Ease_In_Out_Cubic = 5,
	Ease_Out_Cubic   = 6,
	Ease_Out_Quart   = 7,
	Smooth           = 8, // Critically damped spring (omega_0 = 2*pi, normalized at t=1)
	Ease_Out_Expo    = 9,
	Continuous       = 10,
}

Popup_Reveal_State :: struct {
	scale:   f32,
	opacity: f32,
	layered: bool,
}

ease_out_cubic :: #force_inline proc(t: f32) -> f32 {
	u := 1.0 - clamp(t, 0.0, 1.0)
	return 1.0 - u * u * u
}

eval_easing :: proc(kind: Easing_Kind, raw_t: f32) -> f32 {
	t := clamp(raw_t, 0.0, 1.0)
	switch kind {
	case .Linear:
		return t
	case .Ease_In_Quad:
		return t * t
	case .Ease_Out_Quad:
		u := 1.0 - t
		return 1.0 - u * u
	case .Ease_In_Out_Quad:
		if t < 0.5 {
			return 2.0 * t * t
		}
		u := -2.0 * t + 2.0
		return 1.0 - (u * u) * 0.5
	case .Ease_In_Cubic:
		return t * t * t
	case .Ease_In_Out_Cubic:
		if t < 0.5 {
			return 4.0 * t * t * t
		}
		u := -2.0 * t + 2.0
		return 1.0 - (u * u * u) * 0.5
	case .Ease_Out_Cubic:
		return ease_out_cubic(t)
	case .Ease_Out_Quart:
		u := 1.0 - t
		u2 := u * u
		return 1.0 - u2 * u2
	case .Smooth:
		// Critically damped spring: (1 - (1 + 2*pi*t) * exp(-2*pi*t)) / 0.98639905
		if t <= 0.0 do return 0.0
		if t >= 1.0 do return 1.0
		w := f32(2.0 * math.PI) * t
		return clamp((1.0 - (1.0 + w) * math.exp_f32(-w)) / 0.98639905, 0.0, 1.0)
	case .Ease_Out_Expo:
		if t >= 1.0 do return 1.0
		if t <= 0.0 do return 0.0
		return 1.0 - math.pow_f32(2.0, -10.0 * t)
	case .Continuous:
		return t
	}
	return t
}

// Frame-rate independent exponential smoothing (`Continuous` curve, ID 10).
step_continuous :: proc(current, target, rate, dt_s: f32) -> (next: f32, active: bool) {
	if abs(target - current) <= 0.001 {
		return target, false
	}
	dt := clamp(dt_s, 0.0, 0.1)
	alpha := 1.0 - math.exp_f32(-rate * dt)
	next = current + (target - current) * alpha
	if abs(target - next) <= 0.001 {
		return target, false
	}
	return next, true
}

// Evaluates unified `100ms` anchor micro-scale reveal (`0.95 -> 1.0`, modal `0.96 -> 1.0`).
eval_popup_reveal :: proc(
	elapsed_s:           f64,
	is_modal:            bool = false,
	duration_s:          f64  = POPUP_REVEAL_DURATION_S,
	animations_disabled: bool = false,
) -> Popup_Reveal_State {
	if animations_disabled || elapsed_s >= duration_s {
		return Popup_Reveal_State{scale = 1.0, opacity = 1.0, layered = false}
	}
	clamped_elapsed := max(elapsed_s, 0.0)
	t := ease_out_cubic(f32(clamped_elapsed / max(duration_s, 1e-4)))
	s0: f32 = is_modal ? 0.96 : 0.95
	return Popup_Reveal_State{
		scale   = s0 + (1.0 - s0) * t,
		opacity = t,
		layered = true,
	}
}

// Scales `rect` around normalized anchor `(ax, ay)` in `[0, 1]^2`.
scale_rect_around_anchor :: proc(r: Rect, anchor: Vec2, scale: f32) -> Rect {
	if abs(scale - 1.0) <= 1e-4 {
		return r
	}
	w := r.x1 - r.x0
	h := r.y1 - r.y0
	px := r.x0 + w * anchor.x
	py := r.y0 + h * anchor.y
	nw := w * scale
	nh := h * scale
	return Rect{
		x0 = px - nw * anchor.x,
		y0 = py - nh * anchor.y,
		x1 = px + nw * (1.0 - anchor.x),
		y1 = py + nh * (1.0 - anchor.y),
	}
}
