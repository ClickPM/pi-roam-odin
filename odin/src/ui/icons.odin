package pi_odin_ui

import "core:math"

// Lucide-style `1.5px` Rounded-Cap Vector Icon Renderer (`docs/design-system.md` §4.2)
// plus crisp geometric Pi Emblem & Home Launcher pixel glyphs.
// Every icon is emitted as analytical SDF strokes/rings on a 24x24 normalized viewBox.

PI_CORAL :: Color{0.9333, 0.5608, 0.5294, 1.0} // #ee8f87
PI_GOLD  :: Color{0.9569, 0.7490, 0.3098, 1.0} // #f4bf4f
PI_SKY   :: Color{0.3020, 0.5922, 0.7490, 1.0} // #4d97bf
PI_AQUA  :: Color{0.4980, 0.8157, 0.8118, 1.0} // #7fd0cf

Icon_Kind :: enum u8 {
	None = 0,
	Search,
	Inbox,
	Plus,
	Folder,
	Folder_Open,
	Message_Square,
	Panel_Left,
	Panel_Left_Open,
	Settings,
	Layers,
	Sun,
	Moon,
	Chevron_Right,
	Chevron_Down,
	Chevron_Left,
	Chevron_Up,
	Check,
	Check_Circle,
	Radio_Dot,
	X,
	Arrow_Up,
	Arrow_Down,
	Square_Stop,
	Terminal,
	Square_Terminal,
	Pin,
	Archive,
	Ellipsis,
	Sparkles,
	Command,
	Alert_Circle,
	Git_Branch,
	Git_Compare,
	Git_Commit,
	File_Code,
	File_Plus,
	File_Text,
	Columns_2,
	Rows_2,
	Split_Up,
	Palette,
	Cpu,
	Brain,
	Laptop,
	Plug,
	Puzzle,
	Shield,
	Users,
	User,
	User_Plus,
	Zap,
	Scissors,
	Clipboard,
	Pencil,
	Eraser,
	Type,
	Undo,
	Redo,
	Trash,
	Maximize,
	At_Sign,
	Paperclip,
	Copy,
	Quote,
	Send,
	Clock,
	Bot,
	Activity,
	Key_Round,
	Globe,
	Languages,
	Cloud,
	Wrench,
	Keyboard,
	App_Window,
	Sliders,
	Rotate_CCW,
	Refresh_CW,
	Eye,
	Play,
	Link,
	Corner_Down_Left,
	Pi_Logo,
}

// Draws the iconic 4x4 geometric Pi Roam emblem (multicolor or monochrome).
draw_pi_logo :: proc(dl: ^Draw_List, x, y, size_dp: f32, multicolor: bool, mono_color: Color, clip: Rect) {
	if size_dp <= 2.0 do return
	u := size_dp * 0.25
	c_coral := multicolor ? PI_CORAL : mono_color
	c_sky := multicolor ? PI_SKY : mono_color
	c_gold := multicolor ? PI_GOLD : mono_color

	// Coral: top bar (0,0)-(3,1) + (2,1)-(3,2)
	dl_push_rect(dl, Rect{x, y, x + u * 3.0, y + u}, c_coral, 0, clip)
	dl_push_rect(dl, Rect{x + u * 2.0, y + u, x + u * 3.0, y + u * 2.0}, c_coral, 0, clip)
	// Sky: left stem (0,1)-(1,4) + center step (1,2)-(2,3)
	dl_push_rect(dl, Rect{x, y + u, x + u, y + u * 4.0}, c_sky, 0, clip)
	dl_push_rect(dl, Rect{x + u, y + u * 2.0, x + u * 2.0, y + u * 3.0}, c_sky, 0, clip)
	// Gold: bottom-right leg (3,2)-(4,4)
	dl_push_rect(dl, Rect{x + u * 3.0, y + u * 2.0, x + u * 4.0, y + u * 4.0}, c_gold, 0, clip)
}

// Draws the crisp pixel-art glyphs used on Board 5 Home Launcher tiles (`coding` and `around`).
draw_home_pixel_glyph :: proc(dl: ^Draw_List, x, y, unit: f32, is_coding: bool, clip: Rect) {
	Cell :: struct { gx, gy: f32, col: Color }
	if is_coding {
		cells := [?]Cell{
			{2, 0, PI_CORAL}, {1, 1, PI_CORAL}, {0, 2, PI_CORAL}, {1, 3, PI_CORAL}, {2, 4, PI_CORAL},
			{5, 0, PI_GOLD}, {5, 1, PI_GOLD}, {4, 2, PI_GOLD}, {3, 3, PI_GOLD}, {3, 4, PI_GOLD},
			{6, 0, PI_SKY}, {7, 1, PI_SKY}, {8, 2, PI_SKY}, {7, 3, PI_SKY}, {6, 4, PI_SKY},
		}
		for c in cells {
			dl_push_rect(dl, Rect{x + c.gx * unit, y + c.gy * unit, x + (c.gx + 1) * unit, y + (c.gy + 1) * unit}, c.col, 0, clip)
		}
	} else {
		cells := [?]Cell{
			{2, 0, PI_CORAL}, {1, 1, PI_GOLD}, {3, 1, PI_CORAL}, {0, 2, PI_SKY}, {2, 2, PI_AQUA},
			{4, 2, PI_GOLD}, {1, 3, PI_SKY}, {3, 3, PI_GOLD}, {2, 4, PI_AQUA},
		}
		for c in cells {
			dl_push_rect(dl, Rect{x + c.gx * unit, y + c.gy * unit, x + (c.gx + 1) * unit, y + (c.gy + 1) * unit}, c.col, 0, clip)
		}
	}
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
	if kind == .Pi_Logo {
		hs := size_dp * 0.5
		draw_pi_logo(dl, center.x - hs, center.y - hs, size_dp, false, color, clip)
		return
	}

	s := size_dp / 24.0
	sw := max(1.25, 1.65 * s)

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
	case .None, .Pi_Logo:

	case .Search:
		dl_push_circle_stroke(dl, pt(10.5, 10.5, center, s, rotation_rad), 6.5 * s, sw, color, clip)
		line(dl, 15.6, 15.6, 20.5, 20.5, center, s, rotation_rad, sw, color, clip)

	case .Inbox:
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

	case .Folder_Open:
		line(dl, 3.0, 6.0, 8.8, 6.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.8, 6.0, 10.8, 8.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.8, 8.2, 18.8, 8.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.8, 8.2, 18.8, 11.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.0, 6.0, 3.0, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.0, 18.5, 6.5, 11.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.5, 11.2, 21.0, 11.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 21.0, 11.2, 18.5, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.5, 18.5, 3.0, 18.5, center, s, rotation_rad, sw, color, clip)

	case .Message_Square:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.0 * s, center.x + 8.5 * s, center.y + 5.5 * s}
		dl_push_border_radii(dl, box_r, color, {3.0 * s, 3.0 * s, 3.0 * s, 1.0 * s}, sw, true, clip)
		line(dl, 4.0, 17.0, 4.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 20.5, 8.0, 17.5, center, s, rotation_rad, sw, color, clip)

	case .Panel_Left:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 9.0, 4.0, 9.0, 20.0, center, s, rotation_rad, sw, color, clip)

	case .Panel_Left_Open:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 9.0, 4.0, 9.0, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 9.0, 17.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.0, 12.0, 14.0, 15.0, center, s, rotation_rad, sw, color, clip)

	case .Settings:
		// Lucide 6-tooth gear silhouette (`Rail.dc.html`: `M12.22 2h-...` + `<circle cx="12" cy="12" r="3"/>`).
		dl_push_circle_stroke(dl, center, 3.0 * s, sw, color, clip)
		gear_pts: [24]Vec2
		r_tip := f32(9.7) * s
		r_root := f32(6.9) * s
		a_tip := f32(10.5 * math.PI / 180.0)
		a_root := f32(19.5 * math.PI / 180.0)
		for k in 0 ..< 6 {
			base := f32(k) * f32(math.PI / 3.0) - f32(math.PI * 0.5) + rotation_rad
			angles := [4]f32{base - a_root, base - a_tip, base + a_tip, base + a_root}
			radii := [4]f32{r_root, r_tip, r_tip, r_root}
			for j in 0 ..< 4 {
				a := angles[j]
				r := radii[j]
				gear_pts[k * 4 + j] = Vec2{center.x + math.cos_f32(a) * r, center.y + math.sin_f32(a) * r}
			}
		}
		for i in 0 ..< 24 {
			p0 := gear_pts[i]
			p1 := gear_pts[(i + 1) % 24]
			dl_push_stroke_segment(dl, p0, p1, sw, color, clip)
		}

	case .Layers:
		line(dl, 12.0, 3.5, 20.5, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 8.0, 12.0, 12.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 12.5, 3.5, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 8.0, 12.0, 3.5, center, s, rotation_rad, sw, color, clip)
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

	case .Chevron_Up:
		line(dl, 6.0, 15.0, 12.0, 9.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 9.0, 18.0, 15.0, center, s, rotation_rad, sw, color, clip)

	case .Check:
		line(dl, 5.0, 12.5, 9.8, 17.3, center, s, rotation_rad, max(1.5, sw), color, clip)
		line(dl, 9.8, 17.3, 19.2, 7.5, center, s, rotation_rad, max(1.5, sw), color, clip)

	case .Check_Circle:
		dl_push_circle_stroke(dl, center, 8.5 * s, sw, color, clip)
		line(dl, 8.5, 12.3, 11.0, 14.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 11.0, 14.8, 16.0, 9.6, center, s, rotation_rad, sw, color, clip)

	case .Radio_Dot:
		r := max(3.5, 4.0 * s)
		cx := math.round(center.x)
		cy := math.round(center.y)
		dl_push_rect(dl, Rect{cx - r, cy - r, cx + r, cy + r}, color, r, clip)

	case .X:
		line(dl, 6.0, 6.0, 18.0, 18.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 6.0, 6.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Arrow_Up:
		line(dl, 12.0, 19.0, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 11.5, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 11.5, 12.0, 5.5, center, s, rotation_rad, sw, color, clip)

	case .Arrow_Down:
		line(dl, 12.0, 5.0, 12.0, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 12.5, 12.0, 18.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 12.5, 12.0, 18.5, center, s, rotation_rad, sw, color, clip)

	case .Square_Stop:
		hs := 5.0 * s
		dl_push_rect(dl, Rect{center.x - hs, center.y - hs, center.x + hs, center.y + hs}, color, 2.0 * s, clip)

	case .Terminal:
		line(dl, 4.5, 7.0, 10.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 12.0, 4.5, 17.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 18.0, 19.5, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Square_Terminal:
		// Lucide `square-terminal` (`Icons.dc.html`): rect(3,3,18,18,rx=2) + `m7 11 2-2-2-2` + `M11 13h4`
		box_r := Rect{center.x - 9.0 * s, center.y - 9.0 * s, center.x + 9.0 * s, center.y + 9.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 7.0, 11.0, 9.5, 9.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.5, 9.0, 7.0, 7.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 11.5, 13.0, 15.5, 13.0, center, s, rotation_rad, sw, color, clip)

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

	case .Git_Branch:
		dl_push_circle_stroke(dl, pt(6.5, 17.5, center, s, rotation_rad), 2.5 * s, sw, color, clip)
		dl_push_circle_stroke(dl, pt(17.5, 6.5, center, s, rotation_rad), 2.5 * s, sw, color, clip)
		line(dl, 6.5, 4.0, 6.5, 14.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.5, 9.2, 14.5, 14.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 14.0, 9.0, 17.0, center, s, rotation_rad, sw, color, clip)

	case .Git_Compare:
		dl_push_circle_stroke(dl, pt(6.5, 6.5, center, s, rotation_rad), 2.5 * s, sw, color, clip)
		dl_push_circle_stroke(dl, pt(17.5, 17.5, center, s, rotation_rad), 2.5 * s, sw, color, clip)
		line(dl, 13.0, 6.5, 17.5, 6.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.5, 6.5, 17.5, 14.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 11.0, 17.5, 6.5, 17.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.5, 17.5, 6.5, 9.2, center, s, rotation_rad, sw, color, clip)

	case .Git_Commit:
		dl_push_circle_stroke(dl, center, 3.0 * s, sw, color, clip)
		line(dl, 3.0, 12.0, 8.8, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.2, 12.0, 21.0, 12.0, center, s, rotation_rad, sw, color, clip)

	case .File_Code:
		box_r := Rect{center.x - 7.5 * s, center.y - 9.0 * s, center.x + 7.5 * s, center.y + 9.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 10.0, 11.0, 8.0, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.0, 13.5, 10.0, 16.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 11.0, 16.0, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.0, 13.5, 14.0, 16.0, center, s, rotation_rad, sw, color, clip)

	case .File_Plus:
		// Lucide `file-plus` (`Icons.dc.html`): folded-corner document + centered plus
		line(dl, 14.5, 2.5, 6.0, 2.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 2.5, 4.5, 4.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 4.0, 4.5, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 20.0, 6.0, 21.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 21.5, 18.0, 21.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.0, 21.5, 19.5, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 20.0, 19.5, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 7.5, 14.5, 2.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 2.5, 14.5, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 7.5, 19.5, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 15.0, 15.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 12.0, 12.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .File_Text:
		box_r := Rect{center.x - 7.5 * s, center.y - 9.0 * s, center.x + 7.5 * s, center.y + 9.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 8.5, 10.0, 15.5, 10.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 13.5, 15.5, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 17.0, 12.5, 17.0, center, s, rotation_rad, sw, color, clip)

	case .Columns_2:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 12.0, 4.0, 12.0, 20.0, center, s, rotation_rad, sw, color, clip)

	case .Rows_2:
		box_r := Rect{center.x - 8.5 * s, center.y - 8.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 4.0, 12.0, 20.0, 12.0, center, s, rotation_rad, sw, color, clip)

	case .Split_Up:
		// ContextMenu.dc.html Up icon: top bracket, bottom bracket, center divider line
		line(dl, 5.0, 8.0, 5.0, 4.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 4.5, 19.0, 4.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 4.5, 19.0, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 12.0, 20.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 16.0, 5.0, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 19.5, 19.0, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 19.5, 19.0, 16.0, center, s, rotation_rad, sw, color, clip)

	case .Palette:
		dl_push_circle_stroke(dl, center, 8.5 * s, sw, color, clip)
		dr := max(1.1, 1.3 * s)
		for dot in ([4]Vec2{{8.5, 9.5}, {12.0, 7.5}, {15.5, 10.0}, {9.5, 14.5}}) {
			p := pt(dot.x, dot.y, center, s, rotation_rad)
			dl_push_rect(dl, Rect{p.x - dr, p.y - dr, p.x + dr, p.y + dr}, color, dr, clip)
		}

	case .Cpu:
		box_r := Rect{center.x - 7.0 * s, center.y - 7.0 * s, center.x + 7.0 * s, center.y + 7.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		in_r := Rect{center.x - 3.0 * s, center.y - 3.0 * s, center.x + 3.0 * s, center.y + 3.0 * s}
		dl_push_border_radii(dl, in_r, color, {1.0 * s, 1.0 * s, 1.0 * s, 1.0 * s}, sw, true, clip)
		line(dl, 9.0, 2.5, 9.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.0, 2.5, 15.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 19.0, 9.0, 21.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.0, 19.0, 15.0, 21.5, center, s, rotation_rad, sw, color, clip)

	case .Brain:
		dl_push_circle_stroke(dl, pt(8.8, 12.0, center, s, rotation_rad), 4.8 * s, sw, color, clip)
		dl_push_circle_stroke(dl, pt(15.2, 12.0, center, s, rotation_rad), 4.8 * s, sw, color, clip)
		line(dl, 12.0, 6.0, 12.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Laptop:
		scr := Rect{center.x - 7.5 * s, center.y - 6.5 * s, center.x + 7.5 * s, center.y + 3.5 * s}
		dl_push_border_radii(dl, scr, color, {1.5 * s, 1.5 * s, 0, 0}, sw, true, clip)
		line(dl, 2.5, 17.5, 21.5, 17.5, center, s, rotation_rad, sw, color, clip)

	case .Plug:
		line(dl, 9.0, 3.0, 9.0, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.0, 3.0, 15.0, 8.0, center, s, rotation_rad, sw, color, clip)
		body := Rect{center.x - 5.5 * s, center.y - 4.0 * s, center.x + 5.5 * s, center.y + 4.5 * s}
		dl_push_border_radii(dl, body, color, {1.0 * s, 1.0 * s, 4.5 * s, 4.5 * s}, sw, true, clip)
		line(dl, 12.0, 16.5, 12.0, 21.5, center, s, rotation_rad, sw, color, clip)

	case .Puzzle:
		box_r := Rect{center.x - 7.0 * s, center.y - 7.0 * s, center.x + 7.0 * s, center.y + 7.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		dl_push_circle_stroke(dl, pt(12.0, 4.5, center, s, rotation_rad), 2.0 * s, sw, color, clip)
		dl_push_circle_stroke(dl, pt(19.5, 12.0, center, s, rotation_rad), 2.0 * s, sw, color, clip)

	case .Shield:
		line(dl, 12.0, 3.0, 19.5, 6.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 6.0, 18.8, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.8, 13.5, 12.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 20.5, 5.2, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.2, 13.5, 4.5, 6.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 6.0, 12.0, 3.0, center, s, rotation_rad, sw, color, clip)

	case .Users:
		dl_push_circle_stroke(dl, pt(9.0, 7.5, center, s, rotation_rad), 3.2 * s, sw, color, clip)
		line(dl, 3.5, 19.5, 5.5, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.5, 15.0, 12.5, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.5, 15.0, 14.5, 19.5, center, s, rotation_rad, sw, color, clip)
		dl_push_circle_stroke(dl, pt(16.5, 8.5, center, s, rotation_rad), 2.4 * s, sw, color, clip)
		line(dl, 16.5, 14.5, 20.5, 19.0, center, s, rotation_rad, sw, color, clip)

	case .User:
		dl_push_circle_stroke(dl, pt(12.0, 8.0, center, s, rotation_rad), 3.6 * s, sw, color, clip)
		line(dl, 5.0, 20.0, 7.5, 15.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.5, 15.2, 16.5, 15.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.5, 15.2, 19.0, 20.0, center, s, rotation_rad, sw, color, clip)

	case .User_Plus:
		dl_push_circle_stroke(dl, pt(9.0, 7.5, center, s, rotation_rad), 3.4 * s, sw, color, clip)
		line(dl, 3.5, 20.0, 5.5, 15.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.5, 15.2, 12.5, 15.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.5, 15.2, 14.5, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 8.0, 19.0, 14.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.0, 11.0, 22.0, 11.0, center, s, rotation_rad, sw, color, clip)

	case .Zap:
		line(dl, 13.5, 3.0, 4.5, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 13.5, 12.0, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 13.5, 10.5, 21.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.5, 21.0, 19.5, 10.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 10.5, 12.0, 10.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 10.5, 13.5, 3.0, center, s, rotation_rad, sw, color, clip)

	case .Scissors:
		dl_push_circle_stroke(dl, pt(6.5, 6.5, center, s, rotation_rad), 2.8 * s, sw, color, clip)
		dl_push_circle_stroke(dl, pt(6.5, 17.5, center, s, rotation_rad), 2.8 * s, sw, color, clip)
		line(dl, 8.8, 8.8, 19.5, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.8, 15.2, 19.5, 4.5, center, s, rotation_rad, sw, color, clip)

	case .Clipboard:
		box_r := Rect{center.x - 7.5 * s, center.y - 7.5 * s, center.x + 7.5 * s, center.y + 9.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		top_r := Rect{center.x - 3.5 * s, center.y - 9.5 * s, center.x + 3.5 * s, center.y - 5.5 * s}
		dl_push_border_radii(dl, top_r, color, {1.2 * s, 1.2 * s, 1.2 * s, 1.2 * s}, sw, true, clip)

	case .Pencil:
		line(dl, 16.5, 4.0, 20.0, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 7.5, 8.5, 19.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 19.0, 4.0, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 20.0, 5.0, 15.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 15.5, 16.5, 4.0, center, s, rotation_rad, sw, color, clip)

	case .Eraser:
		line(dl, 14.0, 5.0, 20.0, 11.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 11.0, 12.0, 19.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 19.0, 6.0, 19.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.0, 19.0, 4.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 15.0, 14.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.0, 19.0, 20.0, 19.0, center, s, rotation_rad, sw, color, clip)

	case .Type:
		line(dl, 5.0, 5.0, 19.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 5.0, 12.0, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 19.5, 15.0, 19.5, center, s, rotation_rad, sw, color, clip)

	case .Undo:
		line(dl, 9.0, 13.0, 4.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 8.5, 9.0, 4.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 8.5, 15.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.5, 8.5, 19.0, 13.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 13.0, 15.5, 18.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.5, 18.0, 10.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Redo:
		line(dl, 15.0, 13.0, 19.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 8.5, 15.0, 4.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 8.5, 8.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 8.5, 5.0, 13.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 13.0, 8.5, 18.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.5, 18.0, 14.0, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Trash:
		line(dl, 4.0, 6.5, 20.0, 6.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 4.0, 15.0, 4.0, center, s, rotation_rad, sw, color, clip)
		body := Rect{center.x - 6.0 * s, center.y - 5.5 * s, center.x + 6.0 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, body, color, {0, 0, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 10.0, 10.5, 10.0, 16.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 10.5, 14.0, 16.5, center, s, rotation_rad, sw, color, clip)

	case .Maximize:
		line(dl, 15.0, 4.0, 20.0, 4.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 4.0, 20.0, 9.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 4.0, 14.0, 10.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 20.0, 4.0, 20.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 20.0, 4.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 20.0, 10.0, 14.0, center, s, rotation_rad, sw, color, clip)

	case .At_Sign:
		// Lucide `at-sign` (`docs/design/canvas/Icons.dc.html`):
		// <circle cx="12" cy="12" r="4"/>
		// <path d="M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-4 8"/>
		dl_push_circle_stroke(dl, center, 4.0 * s, sw, color, clip)
		line(dl, 16.0, 8.0, 16.0, 13.0, center, s, rotation_rad, sw, color, clip)
		dl_push_arc_ring(dl, pt(19.0, 13.0, center, s, rotation_rad), 3.0 * s, sw, f32(math.PI * 0.5) + rotation_rad, f32(math.PI), color, clip)
		line(dl, 22.0, 13.0, 22.0, 12.0, center, s, rotation_rad, sw, color, clip)
		at_start := math.atan2(f32(6.0), f32(-8.0)) // (18, 20) bottom-right endpoint
		at_sweep := f32(2.5 * math.PI) - at_start   // clockwise from (18, 20) to (22, 12); gap in bottom-right
		dl_push_arc_ring(dl, center, 10.0 * s, sw, at_start + rotation_rad, at_sweep, color, clip)

	case .Paperclip:
		line(dl, 17.5, 9.0, 10.0, 16.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 16.5, 6.5, 13.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.5, 13.0, 14.5, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 5.0, 19.0, 9.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 9.5, 10.5, 18.5, center, s, rotation_rad, sw, color, clip)

	case .Copy:
		b1 := Rect{center.x - 3.5 * s, center.y - 3.5 * s, center.x + 8.5 * s, center.y + 8.5 * s}
		dl_push_border_radii(dl, b1, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 5.0, 15.0, 5.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 5.0, 5.0, 15.0, 5.0, center, s, rotation_rad, sw, color, clip)

	case .Quote:
		line(dl, 5.0, 7.0, 10.0, 7.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 7.0, 10.0, 14.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 14.0, 6.5, 17.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 7.0, 19.0, 7.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 7.0, 19.0, 14.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.0, 14.0, 15.5, 17.5, center, s, rotation_rad, sw, color, clip)

	case .Send:
		line(dl, 20.5, 3.5, 10.5, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 3.5, 14.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 20.5, 10.5, 13.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.5, 13.5, 3.5, 10.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 10.0, 20.5, 3.5, center, s, rotation_rad, sw, color, clip)

	case .Clock:
		dl_push_circle_stroke(dl, center, 8.5 * s, sw, color, clip)
		line(dl, 12.0, 6.5, 12.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 12.0, 16.0, 14.5, center, s, rotation_rad, sw, color, clip)

	case .Bot:
		box_r := Rect{center.x - 8.0 * s, center.y - 4.0 * s, center.x + 8.0 * s, center.y + 8.0 * s}
		dl_push_border_radii(dl, box_r, color, {2.5 * s, 2.5 * s, 2.5 * s, 2.5 * s}, sw, true, clip)
		line(dl, 12.0, 4.0, 12.0, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 13.0, 9.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 15.0, 13.0, 15.0, 15.0, center, s, rotation_rad, sw, color, clip)

	case .Activity:
		line(dl, 2.5, 12.0, 6.5, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.5, 12.0, 9.5, 4.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.5, 4.5, 14.5, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.5, 19.5, 17.5, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.5, 12.0, 21.5, 12.0, center, s, rotation_rad, sw, color, clip)

	case .Key_Round:
		dl_push_circle_stroke(dl, pt(15.5, 8.5, center, s, rotation_rad), 4.5 * s, sw, color, clip)
		line(dl, 12.0, 12.0, 4.5, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.5, 16.5, 10.0, 19.0, center, s, rotation_rad, sw, color, clip)

	case .Globe:
		dl_push_circle_stroke(dl, center, 8.5 * s, sw, color, clip)
		line(dl, 3.5, 12.0, 20.5, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 12.0, 3.5, 12.0, 20.5, center, s, rotation_rad, sw, color, clip)

	case .Languages:
		// Lucide `languages` (`Icons.dc.html`): 文 + A
		line(dl, 5.0, 8.0, 11.0, 14.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 14.0, 10.0, 8.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.0, 8.0, 12.0, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 2.5, 5.0, 13.5, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.5, 2.5, 7.5, 5.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 21.5, 21.5, 17.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.0, 12.0, 12.5, 21.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.2, 18.0, 19.8, 18.0, center, s, rotation_rad, sw, color, clip)

	case .Cloud:
		box_r := Rect{center.x - 8.5 * s, center.y - 2.5 * s, center.x + 8.5 * s, center.y + 6.5 * s}
		dl_push_border_radii(dl, box_r, color, {4.5 * s, 4.5 * s, 4.5 * s, 4.5 * s}, sw, true, clip)
		dl_push_circle_stroke(dl, pt(10.5, 9.5, center, s, rotation_rad), 4.5 * s, sw, color, clip)

	case .Wrench:
		line(dl, 5.5, 18.5, 15.0, 9.0, center, s, rotation_rad, sw, color, clip)
		dl_push_circle_stroke(dl, pt(16.5, 7.5, center, s, rotation_rad), 3.6 * s, sw, color, clip)

	case .Keyboard:
		box_r := Rect{center.x - 9.5 * s, center.y - 6.5 * s, center.x + 9.5 * s, center.y + 6.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 7.0, 15.0, 17.0, 15.0, center, s, rotation_rad, sw, color, clip)
		for ox in ([4]f32{7.0, 10.3, 13.7, 17.0}) {
			line(dl, ox, 9.5, ox + 0.5, 9.5, center, s, rotation_rad, sw, color, clip)
		}

	case .App_Window:
		box_r := Rect{center.x - 9.5 * s, center.y - 7.5 * s, center.x + 9.5 * s, center.y + 7.5 * s}
		dl_push_border_radii(dl, box_r, color, {2.0 * s, 2.0 * s, 2.0 * s, 2.0 * s}, sw, true, clip)
		line(dl, 2.8, 9.0, 21.2, 9.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.0, 4.8, 7.0, 9.0, center, s, rotation_rad, sw, color, clip)

	case .Sliders:
		line(dl, 4.0, 6.0, 20.0, 6.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 12.0, 20.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 18.0, 20.0, 18.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 14.0, 3.8, 14.0, 8.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 9.8, 9.0, 14.2, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.0, 15.8, 16.0, 20.2, center, s, rotation_rad, sw, color, clip)

	case .Rotate_CCW:
		dl_push_arc_ring(dl, center, 7.8 * s, sw, 0.3, 5.2, color, clip)
		line(dl, 4.5, 4.5, 4.5, 9.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.5, 9.5, 9.5, 9.5, center, s, rotation_rad, sw, color, clip)

	case .Refresh_CW:
		// Lucide `refresh-cw` (`Icons.dc.html`): dual clockwise arcs + two arrowheads
		dl_push_arc_ring(dl, center, 8.2 * s, sw, f32(1.5 * math.PI) + rotation_rad, f32(0.83 * math.PI), color, clip)
		line(dl, 20.5, 3.5, 20.5, 8.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 8.5, 15.5, 8.5, center, s, rotation_rad, sw, color, clip)
		dl_push_arc_ring(dl, center, 8.2 * s, sw, f32(0.5 * math.PI) + rotation_rad, f32(0.83 * math.PI), color, clip)
		line(dl, 3.5, 20.5, 3.5, 15.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 15.5, 8.5, 15.5, center, s, rotation_rad, sw, color, clip)

	case .Eye:
		dl_push_circle_stroke(dl, center, 3.0 * s, sw, color, clip)
		line(dl, 3.0, 12.0, 8.0, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.0, 7.5, 16.0, 7.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.0, 7.5, 21.0, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 21.0, 12.0, 16.0, 16.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.0, 16.5, 8.0, 16.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 8.0, 16.5, 3.0, 12.0, center, s, rotation_rad, sw, color, clip)

	case .Play:
		line(dl, 7.0, 4.5, 19.5, 12.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 19.5, 12.0, 7.0, 19.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.0, 19.5, 7.0, 4.5, center, s, rotation_rad, sw, color, clip)

	case .Link:
		// Lucide `link` icon: two interlocking diagonal chain loops
		// Upper-right link: M10 13 a5 5 0 0 0 7.54.54 l3-3 a5 5 0 0 0-7.07-7.07 l-1.72 1.71
		line(dl, 11.75, 5.18, 13.47, 3.47, center, s, rotation_rad, sw, color, clip)
		line(dl, 13.47, 3.47, 17.0, 3.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.0, 3.0, 20.5, 6.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.5, 6.5, 20.0, 10.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 10.5, 17.54, 13.54, center, s, rotation_rad, sw, color, clip)
		line(dl, 17.54, 13.54, 13.5, 14.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 13.5, 14.5, 10.0, 13.0, center, s, rotation_rad, sw, color, clip)
		// Lower-left link: M14 11 a5 5 0 0 0-7.54-.54 l-3 3 a5 5 0 0 0 7.07 7.07 l1.71-1.71
		line(dl, 14.0, 11.0, 10.5, 9.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.5, 9.5, 6.46, 10.46, center, s, rotation_rad, sw, color, clip)
		line(dl, 6.46, 10.46, 3.46, 13.46, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.46, 13.46, 3.5, 17.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 3.5, 17.5, 7.0, 20.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 7.0, 20.5, 10.53, 20.53, center, s, rotation_rad, sw, color, clip)
		line(dl, 10.53, 20.53, 12.24, 18.82, center, s, rotation_rad, sw, color, clip)

	case .Corner_Down_Left:
		// Lucide `corner-down-left`: M20 4 v7 a4 4 0 0 1-4 4 H4 + polyline 9 10 4 15 9 20
		line(dl, 20.0, 4.0, 20.0, 11.5, center, s, rotation_rad, sw, color, clip)
		line(dl, 20.0, 11.5, 18.8, 13.8, center, s, rotation_rad, sw, color, clip)
		line(dl, 18.8, 13.8, 16.5, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 16.5, 15.0, 4.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 9.0, 10.0, 4.0, 15.0, center, s, rotation_rad, sw, color, clip)
		line(dl, 4.0, 15.0, 9.0, 20.0, center, s, rotation_rad, sw, color, clip)
	}
}
