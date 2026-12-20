package pi_odin_ui

import "core:math"

// Lucide-style `1.5px` Rounded-Cap Vector Icon Renderer (`docs/design-system.md` §4.2).
// Every icon is emitted as analytical SDF strokes/rings on a 24x24 normalized viewBox,
// scaling with razor-sharp mathematical anti-aliasing at any DPI (1x..3x) and any rotation.

Icon_Kind :: enum u8 {
	None = 0,
	Search,
	Inbox,
	Plus,
	Folder,
	Message_Square,
	Panel_Left,
	Settings,
	Layers,
	Sun,
	Moon,
	Chevron_Right,
	Chevron_Down,
	Chevron_Left,
	Check,
	Radio_Dot,
	X,
	Arrow_Up,
	Square_Stop,
	Terminal,
	Pin,
	Archive,
	Ellipsis,
	Sparkles,
	Command,
	Alert_Circle,
}

draw_vector_icon :: proc(
	dl: ^Draw_List,
	kind: Icon_Kind,
	center: Vec2,
	size_dp: f32,
	color: Color,
	clip: Rect,
	rotation_rad: f32 = 0.0,
) {
	if kind == .None || size_dp <= 1.0 || color.a <= 0.001 do return
	s := size_dp / 24.0
	sw := max(1.25, 1.65 * s)

	// Map 24x24 viewBox coordinate (vx, vy) to screen CSS dp with optional center rotation.
	pt :: proc(vx, vy: f32, center: Vec2, s, rot: f32) -> Vec2 {
		lx := (vx - 12.0) * s
		ly := (vy - 12.0) * s
		if abs(rot) > 1e-4 {
			cs := math.cos_f32(rot)
			sn := math.sin_f32(rot)
			return Vec2{center.x + lx * cs - ly * sn, center.y + lx * sn + ly * cs}
		}
		return Vec2{center.x + lx, center.y + ly}
	}

	line :: proc(dl: ^Draw_List, x0, y0, x1, y1: f32, center: Vec2, s, rot, sw: f32, col: Color, clip: Rect) {
		dl_push_stroke_segment(dl, pt(x0, y0, center, s, rot), pt(x1, y1, center, s, rot), sw, col, clip)
	}

	switch kind {
	case .None:

	case .Search:
		dl_push_circle_stroke(dl, pt(10.5, 10.5, center, s, rotation_rad), 6.5 * s, sw, color, clip)
		line(dl, 15.6, 15.6, 20.5, 20.5, center, s, rotation_rad, sw, color, clip)

	case .Inbox:
		// Outer rounded tray + inner fold
		box_r := Rect{center.x - 9.0 * s, center.y - 7.5 * s, center.x + 9.0 * s, center.y + 8.0 * s}
		dl_push_border_radii(dl, box_r, color, {3.0 * s, 3.0 * s, 3.0 * s, 3.0 * s}, sw, true, clip)
		line(dl, 3.5, 12.5, 8.5, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 12.5, 10.2, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.2, 15.0, 13.8, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 13.8, 15.0, 15.5, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.5, 12.5, 20.5, 12.5, center, s, rotation_rad, sw, color, clip)

	case .Plus:
		line(dl, 5.0, 12.0, 19.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 5.0, 12.0, 19.0, center, s, rotation_rad, sw, color, clip)

	case .Folder:
		line(dl, 3.0, 6.0, 9.0, 6.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 6.0, 11.0, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 11.0, 8.5, 20.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 8.5, 20.5, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 18.5, 3.0, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.0, 18.5, 3.0, 6.0, center, s, rotation_rad, sw, color, clip)

	case .Message_Square:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.0 * s, center.x + 8.5 * s, center.y + 5.5 * s}
		dl_push_border_radii(dl, box_r, color, {3.0 * s, 3.0 * s, 3.0 * s, 1.0 * s}, sw, true, clip)
		line(dl, 4.0, 17.0, 4.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 20.5, 8.0, 17.5, center, s, rotation_rad, sw, color, clip)

	case .Panel_Left:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 9.0, 4.0, 9.0, 20.0, center, s, rotation_rad, sw, color, clip)

	case .Settings:
		dl_push_circle_stroke(dl, center, 4.0 * s, sw, color, clip)
		for i in 0 ..< 8 {
			a := f32(i) * (math.PI * 0.25) + rotation_rad
			cs := math.cos_f32(a)
			sn := math.sin_f32(a)
			p0 := Vec2{center.x + cs * 6.2 * s, center.y + sn * 6.2 * s}
			p1 := Vec2{center.x + cs * 9.0 * s, center.y + sn * 9.0 * s}
			dl_push_stroke_segment(dl, p0, p1, sw, color, clip)
		}

	case .Layers:
		// Top diamond
		line(dl, 12.0, 3.5, 20.5, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 8.0, 12.0, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 12.5, 3.5, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 8.0, 12.0, 3.5, center, s, rotation_rad, sw, color, clip)
		// Middle & bottom chevrons
		line(dl, 3.5, 12.5, 12.0, 16.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 16.5, 20.5, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 16.8, 12.0, 20.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 20.8, 20.5, 16.8, center, s, rotation_rad, sw, color, clip)

	case .Sun:
		dl_push_circle_stroke(dl, center, 4.2 * s, sw, color, clip)
		for i in 0 ..< 8 {
			a := f32(i) * (math.PI * 0.25) + rotation_rad
			cs := math.cos_f32(a)
			sn := math.sin_f32(a)
			p0 := Vec2{center.x + cs * 7.2 * s, center.y + sn * 7.2 * s}
			p1 := Vec2{center.x + cs * 9.5 * s, center.y + sn * 9.5 * s}
			dl_push_stroke_segment(dl, p0, p1, sw, color, clip)
		}

	case .Moon:
		// Crisp crescent constructed from 4 smooth stroke arcs
		line(dl, 14.5, 4.0, 9.0, 6.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 6.2, 6.2, 11.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.2, 11.5, 8.0, 17.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.0, 17.2, 13.5, 19.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 13.5, 19.8, 19.2, 17.4, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.2, 17.4, 14.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 15.0, 12.4, 9.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.4, 9.8, 14.5, 4.0, center, s, rotation_rad, sw, color, clip)

	case .Chevron_Right:
		line(dl, 9.0, 6.0, 15.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.0, 12.0, 9.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Chevron_Down:
		line(dl, 6.0, 9.0, 12.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 15.0, 18.0, 9.0, center, s, rotation_rad, sw, color, clip)

	case .Chevron_Left:
		line(dl, 15.0, 6.0, 9.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 12.0, 15.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Check:
		// Glass-Odin §4.2: procedural 1.5dp checkmark polyline
		line(dl, 5.0, 12.5, 9.8, 17.3, center, s, rotation_rad, max(1.5, sw), color, clip)
		line(dl, 9.8, 17.3, 19.2, 7.5, center, s, rotation_rad, max(1.5, sw), color, clip)

	case .Radio_Dot:
		// Glass-Odin §4.2: 2.5dp solid SDF circle
		r := max(2.5, 3.6 * s)
		dl_push_rect(dl, Rect{center.x - r, center.y - r, center.x + r, center.y + r}, color, r, clip)

	case .X:
		line(dl, 6.0, 6.0, 18.0, 18.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 6.0, 6.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Arrow_Up:
		line(dl, 12.0, 19.0, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 11.5, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 11.5, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)

	case .Square_Stop:
		hs := 5.0 * s
		dl_push_rect(dl, Rect{center.x - hs, center.y - hs, center.x + hs, center.y + hs}, color, 2.0 * s, clip)

	case .Terminal:
		line(dl, 4.5, 7.0, 10.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 12.0, 4.5, 17.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 18.0, 19.5, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Pin:
		line(dl, 8.0, 5.0, 16.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.5, 5.0, 9.5, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 5.0, 14.5, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.5, 14.5, 17.5, 14.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 14.5, 12.0, 20.5, center, s, rotation_rad, sw, color, clip)

	case .Archive:
		top_r := Rect{center.x - 9.5 * s, center.y - 8.5 * s, center.x + 9.5 * s, center.y - 3.5 * s}
		dl_push_border_radii(dl, top_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		body_r := Rect{center.x - 8.0 * s, center.y - 3.5 * s, center.x + 8.0 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, body_r, color, {0, 0, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 9.5, 13.0, 14.5, 13.0, center, s, rotation_rad, sw, color, clip)

	case .Ellipsis:
		dr := max(1.2, 1.5 * s)
		for ox in ([3]f32{-6.0, 0.0, 6.0}) {
			c := Vec2{center.x + ox * s, center.y}
			dl_push_rect(dl, Rect{c.x - dr, c.y - dr, c.x + dr, c.y + dr}, color, dr, clip)
		}

	case .Sparkles:
		line(dl, 12.0, 3.5, 12.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 12.0, 20.5, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.5, 7.5, 16.5, 16.5, center, s, rotation_rad, sw * 0.8, color, clip)
		line(dl, 16.5, 7.5, 7.5, 16.5, center, s, rotation_rad, sw * 0.8, color, clip)

	case .Command:
		r := 3.0 * s
		dl_push_circle_stroke(dl, pt(6.5, 6.5, center, s, rotation_rad), r, sw, color, clip)
		dl_push_circle_stroke(dl, pt(17.5, 6.5, center, s, rotation_rad), r, sw, color, clip)
		dl_push_circle_stroke(dl, pt(6.5, 17.5, center, s, rotation_rad), r, sw, color, clip)
		dl_push_circle_stroke(dl, pt(17.5, 17.5, center, s, rotation_rad), r, sw, color, clip)
		box_r := Rect{center.x - 3.0 * s, center.y - 3.0 * s, center.x + 3.0 * s, center.y + 3.0 * s}
		dl_push_border_radii(dl, box_r, color, {0, 0, 0, 0}, sw, true, clip)

	case .Alert_Circle:
		dl_push_circle_stroke(dl, center, 8.5 * s, sw, color, clip)
		line(dl, 12.0, 7.5, 12.0, 12.5, center, s, rotation_rad, sw, color, clip)
		dr := max(1.1, 1.3 * s)
		dp := pt(12.0, 16.2, center, s, rotation_rad)
		dl_push_rect(dl, Rect{dp.x - dr, dp.y - dr, dp.x + dr, dp.y + dr}, color, dr, clip)
	}
}
