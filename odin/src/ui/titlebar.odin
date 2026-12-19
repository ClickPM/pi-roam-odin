package pi_odin_ui

// Layout primitives in the page's CSS-px viewport coordinate space.
// Interactive controls placed inside the titlebar band (`0 <= y <= titlebar_h`) are reported
// to the host via `host.titlebar_controls` so the Classic page's DOM `--app-region` mirror
// and Windows `NonClientRegionKind.Passthrough` regions stay synchronized.

Titlebar_Band :: struct {
	x: f32,
	y: f32,
	w: f32,
	h: f32,
}
