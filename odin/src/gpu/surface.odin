package pi_odin_gpu

// Embedded `vendor:wgpu` surface creation contract:
// - macOS (`PI_ODIN_SURFACE_METAL_LAYER`):
//   Uses `wgpu.SurfaceSourceMetalLayer` wrapping the host's `CAMetalLayer*`.
//   Note: wgpu-hal disables drawable timeout (`allowsNextDrawableTimeout = false`);
//   only acquire when active, unoccluded, and non-zero sized. Toggle `presentsWithTransaction`
//   on the layer during `viewWillStartLiveResize` / `viewDidEndLiveResize`.
// - Windows (`PI_ODIN_SURFACE_SWAP_CHAIN_PANEL`):
//   Uses `wgpu.SurfaceSourceSwapChainPanel` (`SType = 0x00030009`) wrapping WinUI 3's
//   `Microsoft.UI.Xaml.Media.DxInterop.ISwapChainPanelNative*` on the UI thread.
//   Configure surface in physical pixels (`width * scale`, `height * scale`); host applies
//   inverse `ScaleTransform(1 / CompositionScaleX, 1 / CompositionScaleY)` on the panel.

Physical_Size :: struct {
	width_px:  u32,
	height_px: u32,
}

physical_pixels :: proc(css_w, css_h, scale: f32) -> Physical_Size {
	s := scale > 0 ? scale : 1.0
	w := u32(max(1.0, css_w * s + 0.5))
	h := u32(max(1.0, css_h * s + 0.5))
	return Physical_Size{width_px = w, height_px = h}
}
