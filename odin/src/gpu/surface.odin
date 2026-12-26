package pi_odin_gpu

import "core:math"
import "vendor:wgpu"
import ui "../ui"

// Embedded `vendor:wgpu` Surface, Shared Device Context, Unified `R_Instance` Batcher,
// and `R_Backdrop_Part` 3-Step Shadow-Free Glass Blur Renderer.
//
// Platform Backend Pinning:
// - Windows (`PI_ODIN_SURFACE_SWAP_CHAIN_PANEL`): pins `{.DX12}` via `wgpu.InstanceExtras` (required for
//   WinUI 3 `ISwapChainPanelNative*` and avoids broken Vulkan/GL ICD probing crashes on Windows).
// - macOS (`PI_ODIN_SURFACE_METAL_LAYER`): pins `{.Metal}` via `wgpu.InstanceExtras` wrapping `CAMetalLayer*`.
// - Headless (`native_handle == nil`): zero swapchain allocation; font atlas & UI remain fully functional.

BLIT_WGSL :: #load("shaders/blit.wgsl", string)

SURFACE_KIND_METAL_LAYER      :: i32(1)
SURFACE_KIND_SWAP_CHAIN_PANEL :: i32(2)

OFFSCREEN_FORMAT :: wgpu.TextureFormat.RGBA8Unorm

Physical_Size :: struct {
	width_px:  u32,
	height_px: u32,
}

physical_pixels :: proc(css_w, css_h, scale: f32) -> Physical_Size {
	s := scale > 0 ? scale : 1.0
	w := u32(max(1.0, math.ceil(css_w * s)))
	h := u32(max(1.0, math.ceil(css_h * s)))
	return Physical_Size{width_px = w, height_px = h}
}

Blit_Pipeline :: struct {
	shader:      wgpu.ShaderModule,
	bgl:         wgpu.BindGroupLayout,
	pipe_layout: wgpu.PipelineLayout,
	pipeline:    wgpu.RenderPipeline,
	sampler:     wgpu.Sampler,
	format:      wgpu.TextureFormat,
	ready:       bool,
}

// Shared per-process GPU state owned by `Engine`.
Gpu_Context :: struct {
	instance:     wgpu.Instance,
	adapter:      wgpu.Adapter,
	device:       wgpu.Device,
	queue:        wgpu.Queue,
	gpu_ready:    bool,

	uber:         Uber_Pipeline,
	glass:        Glass_Pipeline,
	font:         Font_Atlas,
	blit:         Blit_Pipeline,

	// Reusable per-frame unified `R_Instance` staging buffer (quads + vector icons + glyphs)
	inst_scratch: [dynamic]R_Instance,

	// Reusable offscreen surface for headless GPU readback (`gpu_render_offscreen_rgba`)
	offscreen_gs: Gpu_Surface,
}

// Per-window GPU surface and offscreen textures owned by `View`.
Gpu_Surface :: struct {
	surface:          wgpu.Surface,
	headless:         bool,
	configured:       bool,
	swap_format:      wgpu.TextureFormat,
	alpha_mode:       wgpu.CompositeAlphaMode,
	phys_size:        Physical_Size,

	// Offscreen textures matching `docs/design-system.md` §3.2 (`scene_color_tex`, `blur_src_tex`, `blur_temp_tex`)
	scene_color_tex:  wgpu.Texture,
	scene_color_view: wgpu.TextureView,
	blur_src_tex:     wgpu.Texture,
	blur_src_view:    wgpu.TextureView,
	blur_temp_tex:    wgpu.Texture,
	blur_temp_view:   wgpu.TextureView,
	offscreen_size:   Physical_Size,

	glass_bg_pass1:   wgpu.BindGroup, // samples blur_src_view
	glass_bg_pass2:   wgpu.BindGroup, // samples blur_temp_view
	blit_bg:          wgpu.BindGroup, // samples scene_color_view
}

gpu_context_init :: proc(ctx: ^Gpu_Context) {
	font_atlas_init_cpu(&ctx.font)
}

Gpu_Log_Proc :: #type proc(user_data: rawptr, level: i32, msg: string)

@(private="file")
g_gpu_log_proc: Gpu_Log_Proc
@(private="file")
g_gpu_log_ud: rawptr

@(private="file")
wgpu_log_trampoline :: proc "c" (level: wgpu.LogLevel, message: wgpu.StringView, _ud: rawptr) {
	cb := g_gpu_log_proc
	if cb == nil do return
	context = {}
	lvl: i32 = 1
	#partial switch level {
	case .Error: lvl = 3
	case .Warn:  lvl = 2
	case .Info:  lvl = 1
	case:        lvl = 0
	}
	cb(g_gpu_log_ud, lvl, string(message))
}

gpu_set_log_callback :: proc(cb: Gpu_Log_Proc, user_data: rawptr) {
	g_gpu_log_proc = cb
	g_gpu_log_ud = user_data
	if cb != nil {
		wgpu.SetLogLevel(.Warn)
		wgpu.SetLogCallback(wgpu_log_trampoline, nil)
	} else {
		wgpu.SetLogLevel(.Off)
		wgpu.SetLogCallback(nil, nil)
	}
}

gpu_context_destroy :: proc(ctx: ^Gpu_Context) {
	release_offscreen_resources(&ctx.offscreen_gs)
	delete(ctx.inst_scratch)
	blit_pipeline_destroy(&ctx.blit)
	uber_pipeline_destroy(&ctx.uber)
	glass_pipeline_destroy(&ctx.glass)
	font_atlas_destroy(&ctx.font)
	if ctx.queue != nil do wgpu.QueueRelease(ctx.queue)
	if ctx.device != nil do wgpu.DeviceRelease(ctx.device)
	if ctx.adapter != nil do wgpu.AdapterRelease(ctx.adapter)
	if ctx.instance != nil do wgpu.InstanceRelease(ctx.instance)
	ctx^ = {}
}

@(private)
create_platform_instance :: proc() -> wgpu.Instance {
	extras := wgpu.InstanceExtras{
		chain = {sType = .InstanceExtras},
	}
	when ODIN_OS == .Windows {
		extras.backends = {.DX12}
	} else when ODIN_OS == .Darwin {
		extras.backends = {.Metal}
	} else {
		extras.backends = wgpu.InstanceBackendFlags_Primary
	}
	desc := wgpu.InstanceDescriptor{
		nextInChain = &extras.chain,
	}
	return wgpu.CreateInstance(&desc)
}

gpu_context_ensure_device :: proc(ctx: ^Gpu_Context, compatible_surface: wgpu.Surface) -> bool {
	if ctx.gpu_ready && ctx.device != nil && ctx.queue != nil {
		return true
	}

	if ctx.instance == nil {
		ctx.instance = create_platform_instance()
		if ctx.instance == nil do return false
	}

	if ctx.adapter == nil {
		Adapter_Result :: struct {
			adapter: wgpu.Adapter,
			status:  wgpu.RequestAdapterStatus,
		}
		res: Adapter_Result
		wgpu.InstanceRequestAdapter(
			ctx.instance,
			&wgpu.RequestAdapterOptions{
				powerPreference   = .HighPerformance,
				compatibleSurface = compatible_surface,
			},
			wgpu.RequestAdapterCallbackInfo{
				mode      = .AllowSpontaneos,
				userdata1 = &res,
				callback  = proc "c" (status: wgpu.RequestAdapterStatus, adapter: wgpu.Adapter, _msg: wgpu.StringView, ud1, _ud2: rawptr) {
					r := (^Adapter_Result)(ud1)
					r.status = status
					if status == .Success {
						r.adapter = adapter
					}
				},
			},
		)
		if res.adapter == nil do return false
		ctx.adapter = res.adapter
	}

	if ctx.device == nil {
		Device_Result :: struct {
			device: wgpu.Device,
			status: wgpu.RequestDeviceStatus,
		}
		dres: Device_Result
		wgpu.AdapterRequestDevice(
			ctx.adapter,
			&wgpu.DeviceDescriptor{label = "pi_odin_device"},
			wgpu.RequestDeviceCallbackInfo{
				mode      = .AllowSpontaneos,
				userdata1 = &dres,
				callback  = proc "c" (status: wgpu.RequestDeviceStatus, dev: wgpu.Device, _msg: wgpu.StringView, ud1, _ud2: rawptr) {
					r := (^Device_Result)(ud1)
					r.status = status
					if status == .Success {
						r.device = dev
					}
				},
			},
		)
		if dres.device == nil do return false
		ctx.device = dres.device
		ctx.queue = wgpu.DeviceGetQueue(ctx.device)
	}

	// Initialize font atlas GPU texture first so Uber_Pipeline binds it directly for unified batching!
	if !font_atlas_init_gpu(&ctx.font, ctx.device) do return false
	if !uber_pipeline_init(&ctx.uber, ctx.device, OFFSCREEN_FORMAT, ctx.font.tex_view, ctx.font.sampler) do return false
	if !glass_pipeline_init(&ctx.glass, ctx.device, OFFSCREEN_FORMAT) do return false

	ctx.gpu_ready = true
	return true
}

gpu_surface_create :: proc(ctx: ^Gpu_Context, kind: i32, native_handle: rawptr, css_w, css_h, scale: f32) -> Gpu_Surface {
	gs := Gpu_Surface{
		headless  = true,
		phys_size = physical_pixels(css_w, css_h, scale),
	}
	if native_handle == nil do return gs

	if ctx.instance == nil {
		ctx.instance = create_platform_instance()
		if ctx.instance == nil do return gs
	}

	surface := create_platform_surface(ctx.instance, kind, native_handle)
	if surface == nil do return gs
	gs.surface = surface
	gs.headless = false

	if !gpu_context_ensure_device(ctx, surface) {
		wgpu.SurfaceRelease(surface)
		gs.surface = nil
		gs.headless = true
		return gs
	}

	gpu_surface_configure(ctx, &gs, css_w, css_h, scale)
	return gs
}

gpu_surface_destroy :: proc(gs: ^Gpu_Surface) {
	release_offscreen_resources(gs)
	if gs.surface != nil {
		if gs.configured do wgpu.SurfaceUnconfigure(gs.surface)
		wgpu.SurfaceRelease(gs.surface)
	}
	gs^ = {}
}

gpu_surface_configure :: proc(ctx: ^Gpu_Context, gs: ^Gpu_Surface, css_w, css_h, scale: f32) {
	gs.phys_size = physical_pixels(css_w, css_h, scale)
	if gs.headless || gs.surface == nil || !ctx.gpu_ready || css_w <= 0 || css_h <= 0 {
		return
	}

	caps, status := wgpu.SurfaceGetCapabilities(gs.surface, ctx.adapter)
	if status != .Success || caps.formatCount == 0 do return
	defer wgpu.SurfaceCapabilitiesFreeMembers(caps)

	chosen_fmt := caps.formats[0]
	for i in 0 ..< caps.formatCount {
		f := caps.formats[i]
		if f == .BGRA8Unorm || f == .RGBA8Unorm {
			chosen_fmt = f
			break
		}
	}

	chosen_alpha := wgpu.CompositeAlphaMode.Auto
	if caps.alphaModeCount > 0 {
		chosen_alpha = caps.alphaModes[0]
		found_pre := false
		for i in 0 ..< caps.alphaModeCount {
			if caps.alphaModes[i] == .Premultiplied {
				chosen_alpha = .Premultiplied
				found_pre = true
				break
			}
		}
		// macOS Metal exposes `[.Opaque, .Unpremultiplied]`; selecting `.Unpremultiplied`
		// configures `CAMetalLayer.opaque = NO` so L1 NSVisualEffectView translucency shines through.
		if !found_pre {
			for i in 0 ..< caps.alphaModeCount {
				if caps.alphaModes[i] == .Unpremultiplied {
					chosen_alpha = .Unpremultiplied
					break
				}
			}
		}
	}

	chosen_present := wgpu.PresentMode.Fifo
	for i in 0 ..< caps.presentModeCount {
		if caps.presentModes[i] == .Fifo {
			chosen_present = .Fifo
			break
		}
	}

	gs.swap_format = chosen_fmt
	gs.alpha_mode = chosen_alpha

	wgpu.SurfaceConfigure(gs.surface, &wgpu.SurfaceConfiguration{
		device      = ctx.device,
		format      = chosen_fmt,
		usage       = {.RenderAttachment},
		width       = gs.phys_size.width_px,
		height      = gs.phys_size.height_px,
		alphaMode   = chosen_alpha,
		presentMode = chosen_present,
	})
	gs.configured = true

	if !ctx.blit.ready || ctx.blit.format != chosen_fmt {
		blit_pipeline_destroy(&ctx.blit)
		blit_pipeline_init(&ctx.blit, ctx.device, chosen_fmt)
	}

	ensure_offscreen_resources(ctx, gs)
}

Gpu_Frame_Result :: enum u8 {
	Skipped = 0, // Headless, unconfigured, occluded, error, etc.
	Presented,   // Swapchain frame acquired, encoded, and presented
	Needs_Retry, // Transient Outdated / Lost (reconfigured) or Timeout
}

gpu_classify_surface_texture_status :: proc(status: wgpu.SurfaceGetCurrentTextureStatus, has_texture: bool) -> Gpu_Frame_Result {
	switch status {
	case .SuccessOptimal, .SuccessSuboptimal:
		return has_texture ? .Presented : .Skipped
	case .Outdated, .Lost, .Timeout:
		return .Needs_Retry
	case .Occluded, .Error:
		return .Skipped
	}
	return .Skipped
}

// Executes the unified `R_Instance` + `R_Backdrop_Part` draw list onto `scene_color_tex`,
// then blits premultiplied result to the platform swapchain.
gpu_surface_render_frame :: proc(ctx: ^Gpu_Context, gs: ^Gpu_Surface, dl: ^ui.Draw_List) -> Gpu_Frame_Result {
	if gs.headless || !gs.configured || gs.surface == nil || !ctx.gpu_ready {
		return .Skipped
	}

	if gs.offscreen_size != gs.phys_size || gs.scene_color_tex == nil {
		ensure_offscreen_resources(ctx, gs)
	}
	if gs.scene_color_tex == nil || gs.blur_src_tex == nil || gs.blur_temp_tex == nil {
		return .Skipped
	}

	st := wgpu.SurfaceGetCurrentTexture(gs.surface)
	if st.status == .Outdated || st.status == .Lost {
		if st.texture != nil do wgpu.TextureRelease(st.texture)
		gpu_surface_configure(ctx, gs, dl.width_dp, dl.height_dp, dl.dpi_scale)
		return .Needs_Retry
	}
	if st.status == .Timeout {
		if st.texture != nil do wgpu.TextureRelease(st.texture)
		return .Needs_Retry
	}
	if gpu_classify_surface_texture_status(st.status, st.texture != nil) != .Presented {
		if st.texture != nil do wgpu.TextureRelease(st.texture)
		return .Skipped
	}
	defer wgpu.TextureRelease(st.texture)

	swap_view := wgpu.TextureCreateView(st.texture)
	if swap_view == nil do return .Skipped
	defer wgpu.TextureViewRelease(swap_view)

	if !encode_draw_list_to_scene(ctx, gs, dl, swap_view, nil, 0) {
		return .Skipped
	}
	_ = wgpu.SurfacePresent(gs.surface)
	return .Presented
}

// Headless offscreen GPU smoke test: validates compiling all WGSL shaders, font atlas upload,
// unified `R_Instance` batching, and `.Capture -> Scrim/Shadow -> .Draw` render passes on real DX12/Metal!
gpu_smoke_test_offscreen :: proc(ctx: ^Gpu_Context, dl: ^ui.Draw_List) -> bool {
	if !gpu_context_ensure_device(ctx, nil) {
		return false
	}
	if !ctx.blit.ready {
		if !blit_pipeline_init(&ctx.blit, ctx.device, OFFSCREEN_FORMAT) {
			return false
		}
	}
	gs := Gpu_Surface{
		headless  = true,
		phys_size = physical_pixels(dl.width_dp, dl.height_dp, dl.dpi_scale),
	}
	ensure_offscreen_resources(ctx, &gs)
	defer release_offscreen_resources(&gs)
	if gs.scene_color_tex == nil || gs.blur_src_tex == nil || gs.blur_temp_tex == nil {
		return false
	}

	if !encode_draw_list_to_scene(ctx, &gs, dl, nil, nil, 0) {
		return false
	}
	_ = wgpu.DevicePoll(ctx.device, true)
	return true
}

// Renders `dl` through the exact production `vendor:wgpu` pipeline (`scene_color_tex` -> unified
// `R_Instance` uber + `stb_truetype` font atlas + `.Capture -> Scrim/Shadow -> .Draw` `glass_blur.wgsl`),
// copies the rendered `RGBA8Unorm` texture to a 256-byte-aligned `MapRead` staging buffer, maps it
// synchronously, unpads rows, and composites premultiplied L1 translucency over a simulated OS
// Mica/Vibrancy desktop wallpaper backdrop anchored on `backdrop_rgba` (pass `backdrop_rgba.a == 0`
// to skip wallpaper compositing and receive raw premultiplied RGBA8).
gpu_render_offscreen_rgba :: proc(
	ctx: ^Gpu_Context,
	dl: ^ui.Draw_List,
	width_px, height_px: u32,
	backdrop_rgba: [4]f32,
	out_rgba: []u8,
) -> bool {
	if ctx == nil || dl == nil || width_px == 0 || height_px == 0 {
		return false
	}
	needed := int(width_px) * int(height_px) * 4
	if len(out_rgba) < needed {
		return false
	}
	if !gpu_context_ensure_device(ctx, nil) {
		return false
	}
	if !ctx.blit.ready {
		if !blit_pipeline_init(&ctx.blit, ctx.device, OFFSCREEN_FORMAT) {
			return false
		}
	}

	ctx.offscreen_gs.headless = true
	ctx.offscreen_gs.phys_size = Physical_Size{width_px = width_px, height_px = height_px}
	ensure_offscreen_resources(ctx, &ctx.offscreen_gs)
	if ctx.offscreen_gs.scene_color_tex == nil || ctx.offscreen_gs.blur_src_tex == nil || ctx.offscreen_gs.blur_temp_tex == nil {
		return false
	}

	unpadded_bpr := width_px * 4
	padded_bpr := ((unpadded_bpr + 255) / 256) * 256
	buf_size := u64(padded_bpr) * u64(height_px)

	staging_buf := wgpu.DeviceCreateBuffer(ctx.device, &wgpu.BufferDescriptor{
		label            = "pi_odin_offscreen_readback",
		usage            = {.CopyDst, .MapRead},
		size             = buf_size,
		mappedAtCreation = false,
	})
	if staging_buf == nil {
		return false
	}
	defer wgpu.BufferRelease(staging_buf)

	if !encode_draw_list_to_scene(ctx, &ctx.offscreen_gs, dl, nil, staging_buf, padded_bpr) {
		return false
	}

	Map_State :: struct {
		done:   bool,
		status: wgpu.MapAsyncStatus,
	}
	ms: Map_State
	_ = wgpu.BufferMapAsync(
		staging_buf,
		{.Read},
		0,
		uint(buf_size),
		wgpu.BufferMapCallbackInfo{
			mode      = .AllowSpontaneos,
			userdata1 = &ms,
			callback  = proc "c" (status: wgpu.MapAsyncStatus, _msg: wgpu.StringView, ud1, _ud2: rawptr) {
				s := (^Map_State)(ud1)
				s.status = status
				s.done = true
			},
		},
	)
	for !ms.done {
		_ = wgpu.DevicePoll(ctx.device, true)
	}
	if ms.status != .Success {
		return false
	}
	defer wgpu.BufferUnmap(staging_buf)

	mapped := wgpu.BufferGetConstMappedRange(staging_buf, 0, uint(buf_size))
	if len(mapped) < int(buf_size) {
		return false
	}

	composite_backdrop := backdrop_rgba.a > 0.001
	inv_w := width_px > 1 ? 1.0 / f32(width_px - 1) : 0.0
	inv_h := height_px > 1 ? 1.0 / f32(height_px - 1) : 0.0
	is_light_bg := (backdrop_rgba.r * 0.2126 + backdrop_rgba.g * 0.7152 + backdrop_rgba.b * 0.0722) > 0.5

	for y in u32(0) ..< height_px {
		src_row := mapped[int(y * padded_bpr) : int(y * padded_bpr + unpadded_bpr)]
		dst_row := out_rgba[int(y * unpadded_bpr) : int((y + 1) * unpadded_bpr)]
		if !composite_backdrop {
			copy(dst_row, src_row)
			continue
		}

		ny := f32(y) * inv_h
		for x in u32(0) ..< width_px {
			nx := f32(x) * inv_w
			off := int(x * 4)

			src_r := f32(src_row[off + 0]) * (1.0 / 255.0)
			src_g := f32(src_row[off + 1]) * (1.0 / 255.0)
			src_b := f32(src_row[off + 2]) * (1.0 / 255.0)
			src_a := f32(src_row[off + 3]) * (1.0 / 255.0)

			// Fast path for fully opaque L2/L3 pixels
			if src_row[off + 3] == 255 {
				dst_row[off + 0] = src_row[off + 0]
				dst_row[off + 1] = src_row[off + 1]
				dst_row[off + 2] = src_row[off + 2]
				dst_row[off + 3] = 255
				continue
			}

			// Simulated OS Mica / Vibrancy desktop wallpaper ambiance behind L1 translucent areas
			bg_r, bg_g, bg_b := sample_simulated_wallpaper(backdrop_rgba, nx, ny, is_light_bg)
			inv_a := 1.0 - src_a
			out_r := clamp(src_r + bg_r * inv_a, 0.0, 1.0)
			out_g := clamp(src_g + bg_g * inv_a, 0.0, 1.0)
			out_b := clamp(src_b + bg_b * inv_a, 0.0, 1.0)

			dst_row[off + 0] = u8(math.round(out_r * 255.0))
			dst_row[off + 1] = u8(math.round(out_g * 255.0))
			dst_row[off + 2] = u8(math.round(out_b * 255.0))
			dst_row[off + 3] = 255
		}
	}

	return true
}

@(private)
sample_simulated_wallpaper :: proc(base: [4]f32, nx, ny: f32, is_light: bool) -> (r, g, b: f32) {
	// Soft multi-lobe desktop ambiance mimicking blurred OS wallpaper through Mica/Vibrancy.
	dx1 := nx - 0.18
	dy1 := ny - 0.22
	glow1 := math.exp(-(dx1 * dx1 * 4.5 + dy1 * dy1 * 3.8))

	dx2 := nx - 0.82
	dy2 := ny - 0.78
	glow2 := math.exp(-(dx2 * dx2 * 3.8 + dy2 * dy2 * 4.2))

	grad := (nx * 0.55 + ny * 0.45) - 0.5
	if is_light {
		// Airy pearl-sky & warm-ivory daylight ambiance
		r = clamp(base.r - grad * 0.05 + glow1 * 0.04 + glow2 * 0.05, 0.0, 1.0)
		g = clamp(base.g - grad * 0.04 + glow1 * 0.05 + glow2 * 0.03, 0.0, 1.0)
		b = clamp(base.b - grad * 0.02 + glow1 * 0.08 + glow2 * 0.01, 0.0, 1.0)
	} else {
		// Subtle cool-indigo & slate dark Mica ambiance
		r = clamp(base.r - grad * 0.04 + glow1 * 0.03 + glow2 * 0.05, 0.0, 1.0)
		g = clamp(base.g - grad * 0.03 + glow1 * 0.05 + glow2 * 0.03, 0.0, 1.0)
		b = clamp(base.b - grad * 0.02 + glow1 * 0.09 + glow2 * 0.06, 0.0, 1.0)
	}
	return
}

@(private)
encode_draw_list_to_scene :: proc(
	ctx: ^Gpu_Context,
	gs: ^Gpu_Surface,
	dl: ^ui.Draw_List,
	swap_view: wgpu.TextureView,
	copy_dst_buf: wgpu.Buffer,
	copy_bpr: u32,
) -> bool {
	tex_w := gs.phys_size.width_px
	tex_h := gs.phys_size.height_px
	dpi := dl.dpi_scale > 0 ? dl.dpi_scale : 1.0

	font_atlas_begin_frame(&ctx.font)
	clear(&ctx.inst_scratch)

	Draw_Segment_Kind :: enum u8 {
		Uber_Batch,
		Backdrop_Capture,
		Backdrop_Draw,
	}
	Draw_Segment :: struct {
		kind:       Draw_Segment_Kind,
		first_inst: u32,
		inst_count: u32,
		scissor_px: [4]u32,
		glass_slot: u32,
		cap_origin: [2]u32,
		cap_extent: [2]u32,
	}

	segments := make([dynamic]Draw_Segment, context.temp_allocator)
	glass_uniforms := make([dynamic][GLASS_UNIFORM_STRIDE]u8, context.temp_allocator)

	for cmd in dl.cmds {
		switch cmd.kind {
		case .Quad:
			sc := clip_rect_to_scissor_px(cmd.quad.clip_rect, dpi, tex_w, tex_h)
			if sc[2] == 0 || sc[3] == 0 do continue
			idx := u32(len(ctx.inst_scratch))
			append(&ctx.inst_scratch, quad_cmd_to_instance(cmd.quad, dpi))
			if len(segments) > 0 && segments[len(segments) - 1].kind == .Uber_Batch && segments[len(segments) - 1].scissor_px == sc {
				segments[len(segments) - 1].inst_count += 1
			} else {
				append(&segments, Draw_Segment{kind = .Uber_Batch, first_inst = idx, inst_count = 1, scissor_px = sc})
			}

		case .Text:
			sc := clip_rect_to_scissor_px(cmd.text.clip_rect, dpi, tex_w, tex_h)
			if sc[2] == 0 || sc[3] == 0 do continue
			txt := ui.draw_list_text_slice(dl, cmd.text)
			first := u32(len(ctx.inst_scratch))
			font_atlas_emit_text_instances(&ctx.font, &ctx.inst_scratch, cmd.text.x, cmd.text.y, txt, cmd.text.font_size_dp, cmd.text.color, cmd.text.is_mono, dpi, cmd.text.is_bold, cmd.text.is_italic)
			count := u32(len(ctx.inst_scratch)) - first
			if count > 0 {
				if len(segments) > 0 && segments[len(segments) - 1].kind == .Uber_Batch && segments[len(segments) - 1].scissor_px == sc {
					segments[len(segments) - 1].inst_count += count
				} else {
					append(&segments, Draw_Segment{kind = .Uber_Batch, first_inst = first, inst_count = count, scissor_px = sc})
				}
			}

		case .Wordmark:
			sc := clip_rect_to_scissor_px(cmd.wordmark.clip_rect, dpi, tex_w, tex_h)
			if sc[2] == 0 || sc[3] == 0 do continue
			first := u32(len(ctx.inst_scratch))
			font_atlas_emit_wordmark_instance(&ctx.font, &ctx.inst_scratch, cmd.wordmark.rect, cmd.wordmark.color, dpi)
			count := u32(len(ctx.inst_scratch)) - first
			if count > 0 {
				if len(segments) > 0 && segments[len(segments) - 1].kind == .Uber_Batch && segments[len(segments) - 1].scissor_px == sc {
					segments[len(segments) - 1].inst_count += count
				} else {
					append(&segments, Draw_Segment{kind = .Uber_Batch, first_inst = first, inst_count = count, scissor_px = sc})
				}
			}

		case .Backdrop_Blur:
			if cmd.backdrop.part == .Capture || cmd.backdrop.part == .Both {
				if len(glass_uniforms) < GLASS_MAX_PASSES {
					sigma_px := clamp(math.round(cmd.backdrop.sigma_dp * dpi), 1.0, 48.0)
					r_px := glass_support_radius_px(sigma_px)
					rx0 := u32(clamp(int(math.floor(cmd.backdrop.rect.x0 * dpi)), 0, int(tex_w)))
					ry0 := u32(clamp(int(math.floor(cmd.backdrop.rect.y0 * dpi)), 0, int(tex_h)))
					rx1 := u32(clamp(int(math.ceil(cmd.backdrop.rect.x1 * dpi)), 0, int(tex_w)))
					ry1 := u32(clamp(int(math.ceil(cmd.backdrop.rect.y1 * dpi)), 0, int(tex_h)))
					if rx1 > rx0 && ry1 > ry0 {
						cx0 := rx0 > r_px ? rx0 - r_px : 0
						cy0 := ry0 > r_px ? ry0 - r_px : 0
						cx1 := min(rx1 + r_px, tex_w)
						cy1 := min(ry1 + r_px, tex_h)
						sc1 := [4]u32{rx0, cy0, rx1 - rx0, cy1 - cy0}
						u1 := Blur_Uniforms{
							u_step   = {1.0 / f32(tex_w), 0.0, 0.0, 0.0},
							u_params = {sigma_px, 1.0, 0.0, 0.0},
							u_rect   = {f32(rx0), f32(ry0), f32(rx1), f32(ry1)},
							u_radius = {0, 0, 0, 0},
							u_size   = {f32(tex_w), f32(tex_h), 0, 0},
						}
						slot := u32(len(glass_uniforms))
						raw_slot: [GLASS_UNIFORM_STRIDE]u8
						(^Blur_Uniforms)(&raw_slot[0])^ = u1
						append(&glass_uniforms, raw_slot)
						append(&segments, Draw_Segment{
							kind       = .Backdrop_Capture,
							scissor_px = sc1,
							glass_slot = slot,
							cap_origin = {cx0, cy0},
							cap_extent = {cx1 - cx0, cy1 - cy0},
						})
					}
				}
			}

			if cmd.backdrop.part == .Draw || cmd.backdrop.part == .Both {
				if len(glass_uniforms) < GLASS_MAX_PASSES {
					sigma_px := clamp(math.round(cmd.backdrop.sigma_dp * dpi), 1.0, 48.0)
					rx0 := u32(clamp(int(math.floor(cmd.backdrop.rect.x0 * dpi)), 0, int(tex_w)))
					ry0 := u32(clamp(int(math.floor(cmd.backdrop.rect.y0 * dpi)), 0, int(tex_h)))
					rx1 := u32(clamp(int(math.ceil(cmd.backdrop.rect.x1 * dpi)), 0, int(tex_w)))
					ry1 := u32(clamp(int(math.ceil(cmd.backdrop.rect.y1 * dpi)), 0, int(tex_h)))
					if rx1 > rx0 && ry1 > ry0 {
						u2 := Blur_Uniforms{
							u_step   = {0.0, 1.0 / f32(tex_h), 0.0, 0.0},
							u_params = {sigma_px, cmd.backdrop.opacity, 1.0, cmd.backdrop.backdrop_lift},
							u_rect   = {cmd.backdrop.rect.x0 * dpi, cmd.backdrop.rect.y0 * dpi, cmd.backdrop.rect.x1 * dpi, cmd.backdrop.rect.y1 * dpi},
							u_radius = {cmd.backdrop.radii[0] * dpi, cmd.backdrop.radii[1] * dpi, cmd.backdrop.radii[2] * dpi, cmd.backdrop.radii[3] * dpi},
							u_size   = {f32(tex_w), f32(tex_h), 0, 0},
						}
						slot := u32(len(glass_uniforms))
						raw_slot: [GLASS_UNIFORM_STRIDE]u8
						(^Blur_Uniforms)(&raw_slot[0])^ = u2
						append(&glass_uniforms, raw_slot)
						append(&segments, Draw_Segment{
							kind       = .Backdrop_Draw,
							scissor_px = {rx0, ry0, rx1 - rx0, ry1 - ry0},
							glass_slot = slot,
						})
					}
				}
			}
		}
	}

	// Upload globals, unified `R_Instance` buffer, glass uniform slots, and dirty font atlas
	ug := Ui_Globals{window_size = {f32(tex_w), f32(tex_h)}}
	wgpu.QueueWriteBuffer(ctx.queue, ctx.uber.uniform_buf, 0, &ug, size_of(Ui_Globals))

	if len(ctx.inst_scratch) > 0 {
		uber_pipeline_ensure_inst_buf(&ctx.uber, ctx.device, len(ctx.inst_scratch))
		wgpu.QueueWriteBuffer(ctx.queue, ctx.uber.inst_buf, 0, raw_data(ctx.inst_scratch), uint(len(ctx.inst_scratch) * size_of(R_Instance)))
	}
	if len(glass_uniforms) > 0 {
		wgpu.QueueWriteBuffer(ctx.queue, ctx.glass.uniform_buf, 0, raw_data(glass_uniforms), uint(len(glass_uniforms) * GLASS_UNIFORM_STRIDE))
	}
	font_atlas_upload_if_dirty(&ctx.font, ctx.queue)

	enc := wgpu.DeviceCreateCommandEncoder(ctx.device, &wgpu.CommandEncoderDescriptor{label = "pi_odin_frame_enc"})
	if enc == nil do return false
	defer wgpu.CommandEncoderRelease(enc)

	cc := dl.clear_color
	clear_val := wgpu.Color{f64(cc.r * cc.a), f64(cc.g * cc.a), f64(cc.b * cc.a), f64(cc.a)}
	scene_cleared := false
	pass: wgpu.RenderPassEncoder = nil

	begin_scene_pass :: proc(enc: wgpu.CommandEncoder, gs: ^Gpu_Surface, clear_val: wgpu.Color, cleared: ^bool) -> wgpu.RenderPassEncoder {
		att := wgpu.RenderPassColorAttachment{
			view       = gs.scene_color_view,
			depthSlice = wgpu.DEPTH_SLICE_UNDEFINED,
			loadOp     = cleared^ ? .Load : .Clear,
			storeOp    = .Store,
			clearValue = clear_val,
		}
		cleared^ = true
		return wgpu.CommandEncoderBeginRenderPass(enc, &wgpu.RenderPassDescriptor{
			label                = "pi_odin_scene_pass",
			colorAttachmentCount = 1,
			colorAttachments     = &att,
		})
	}

	pass = begin_scene_pass(enc, gs, clear_val, &scene_cleared)

	for seg in segments {
		switch seg.kind {
		case .Uber_Batch:
			if pass == nil do pass = begin_scene_pass(enc, gs, clear_val, &scene_cleared)
			wgpu.RenderPassEncoderSetPipeline(pass, ctx.uber.pipeline)
			wgpu.RenderPassEncoderSetBindGroup(pass, 0, ctx.uber.bind_group)
			wgpu.RenderPassEncoderSetVertexBuffer(pass, 0, ctx.uber.inst_buf, 0, u64(len(ctx.inst_scratch) * size_of(R_Instance)))
			wgpu.RenderPassEncoderSetScissorRect(pass, seg.scissor_px[0], seg.scissor_px[1], seg.scissor_px[2], seg.scissor_px[3])
			wgpu.RenderPassEncoderDraw(pass, 4, seg.inst_count, 0, seg.first_inst)

		case .Backdrop_Capture:
			if gs.glass_bg_pass1 == nil do continue
			if pass != nil {
				wgpu.RenderPassEncoderEnd(pass)
				wgpu.RenderPassEncoderRelease(pass)
				pass = nil
			}
			wgpu.CommandEncoderCopyTextureToTexture(
				enc,
				&wgpu.TexelCopyTextureInfo{texture = gs.scene_color_tex, origin = {seg.cap_origin[0], seg.cap_origin[1], 0}, aspect = .All},
				&wgpu.TexelCopyTextureInfo{texture = gs.blur_src_tex, origin = {seg.cap_origin[0], seg.cap_origin[1], 0}, aspect = .All},
				&wgpu.Extent3D{seg.cap_extent[0], seg.cap_extent[1], 1},
			)
			att1 := wgpu.RenderPassColorAttachment{
				view       = gs.blur_temp_view,
				depthSlice = wgpu.DEPTH_SLICE_UNDEFINED,
				loadOp     = .Load,
				storeOp    = .Store,
			}
			p1 := wgpu.CommandEncoderBeginRenderPass(enc, &wgpu.RenderPassDescriptor{
				label                = "pi_odin_glass_pass1",
				colorAttachmentCount = 1,
				colorAttachments     = &att1,
			})
			dyn_off := [1]u32{seg.glass_slot * GLASS_UNIFORM_STRIDE}
			wgpu.RenderPassEncoderSetPipeline(p1, ctx.glass.pipeline_pass1)
			wgpu.RenderPassEncoderSetBindGroup(p1, 0, gs.glass_bg_pass1, dyn_off[:])
			wgpu.RenderPassEncoderSetScissorRect(p1, seg.scissor_px[0], seg.scissor_px[1], seg.scissor_px[2], seg.scissor_px[3])
			wgpu.RenderPassEncoderDraw(p1, 4, 1, 0, 0)
			wgpu.RenderPassEncoderEnd(p1)
			wgpu.RenderPassEncoderRelease(p1)

		case .Backdrop_Draw:
			if gs.glass_bg_pass2 == nil do continue
			if pass == nil do pass = begin_scene_pass(enc, gs, clear_val, &scene_cleared)
			dyn_off := [1]u32{seg.glass_slot * GLASS_UNIFORM_STRIDE}
			wgpu.RenderPassEncoderSetPipeline(pass, ctx.glass.pipeline_pass2)
			wgpu.RenderPassEncoderSetBindGroup(pass, 0, gs.glass_bg_pass2, dyn_off[:])
			wgpu.RenderPassEncoderSetScissorRect(pass, seg.scissor_px[0], seg.scissor_px[1], seg.scissor_px[2], seg.scissor_px[3])
			wgpu.RenderPassEncoderDraw(pass, 4, 1, 0, 0)
		}
	}

	if pass != nil {
		wgpu.RenderPassEncoderEnd(pass)
		wgpu.RenderPassEncoderRelease(pass)
		pass = nil
	}

	if copy_dst_buf != nil && copy_bpr > 0 {
		wgpu.CommandEncoderCopyTextureToBuffer(
			enc,
			&wgpu.TexelCopyTextureInfo{
				texture  = gs.scene_color_tex,
				mipLevel = 0,
				origin   = {0, 0, 0},
				aspect   = .All,
			},
			&wgpu.TexelCopyBufferInfo{
				layout = wgpu.TexelCopyBufferLayout{
					offset       = 0,
					bytesPerRow  = copy_bpr,
					rowsPerImage = tex_h,
				},
				buffer = copy_dst_buf,
			},
			&wgpu.Extent3D{tex_w, tex_h, 1},
		)
	}

	// Premultiplied blit (`scene_color_tex` -> SwapChain `SurfaceTexture`)
	if swap_view != nil && ctx.blit.ready && gs.blit_bg != nil {
		blit_att := wgpu.RenderPassColorAttachment{
			view       = swap_view,
			depthSlice = wgpu.DEPTH_SLICE_UNDEFINED,
			loadOp     = .Clear,
			storeOp    = .Store,
			clearValue = {0, 0, 0, 0},
		}
		bpass := wgpu.CommandEncoderBeginRenderPass(enc, &wgpu.RenderPassDescriptor{
			label                = "pi_odin_blit_pass",
			colorAttachmentCount = 1,
			colorAttachments     = &blit_att,
		})
		wgpu.RenderPassEncoderSetPipeline(bpass, ctx.blit.pipeline)
		wgpu.RenderPassEncoderSetBindGroup(bpass, 0, gs.blit_bg)
		wgpu.RenderPassEncoderDraw(bpass, 4, 1, 0, 0)
		wgpu.RenderPassEncoderEnd(bpass)
		wgpu.RenderPassEncoderRelease(bpass)
	}

	cmd_buf := wgpu.CommandEncoderFinish(enc)
	if cmd_buf == nil do return false
	defer wgpu.CommandBufferRelease(cmd_buf)

	cmds := [1]wgpu.CommandBuffer{cmd_buf}
	wgpu.QueueSubmit(ctx.queue, cmds[:])
	return true
}

// ============================================================================
// Platform Surface Creation & Offscreen Resource Management
// ============================================================================

@(private)
create_platform_surface :: proc(instance: wgpu.Instance, kind: i32, native_handle: rawptr) -> wgpu.Surface {
	when ODIN_OS == .Windows {
		if kind == SURFACE_KIND_SWAP_CHAIN_PANEL {
			src := wgpu.SurfaceSourceSwapChainPanel{
				chain       = {sType = .SurfaceSourceSwapChainPanel},
				panelNative = native_handle,
			}
			return wgpu.InstanceCreateSurface(instance, &wgpu.SurfaceDescriptor{
				nextInChain = &src.chain,
				label       = "pi_odin_winui_swapchain_panel",
			})
		}
		return nil
	} else when ODIN_OS == .Darwin {
		if kind == SURFACE_KIND_METAL_LAYER {
			src := wgpu.SurfaceSourceMetalLayer{
				chain = {sType = .SurfaceSourceMetalLayer},
				layer = native_handle,
			}
			return wgpu.InstanceCreateSurface(instance, &wgpu.SurfaceDescriptor{
				nextInChain = &src.chain,
				label       = "pi_odin_macos_metal_layer",
			})
		}
		return nil
	} else {
		_ = instance
		_ = kind
		_ = native_handle
		return nil
	}
}

@(private)
ensure_offscreen_resources :: proc(ctx: ^Gpu_Context, gs: ^Gpu_Surface) {
	if !ctx.gpu_ready || ctx.device == nil do return
	w := max(gs.phys_size.width_px, 1)
	h := max(gs.phys_size.height_px, 1)
	if gs.scene_color_tex != nil && gs.offscreen_size.width_px == w && gs.offscreen_size.height_px == h {
		return
	}

	release_offscreen_resources(gs)

	gs.scene_color_tex = wgpu.DeviceCreateTexture(ctx.device, &wgpu.TextureDescriptor{
		label         = "pi_odin_scene_color_tex",
		usage         = {.RenderAttachment, .CopySrc, .TextureBinding},
		dimension     = ._2D,
		size          = {w, h, 1},
		format        = OFFSCREEN_FORMAT,
		mipLevelCount = 1,
		sampleCount   = 1,
	})
	gs.blur_src_tex = wgpu.DeviceCreateTexture(ctx.device, &wgpu.TextureDescriptor{
		label         = "pi_odin_blur_src_tex",
		usage         = {.CopyDst, .TextureBinding},
		dimension     = ._2D,
		size          = {w, h, 1},
		format        = OFFSCREEN_FORMAT,
		mipLevelCount = 1,
		sampleCount   = 1,
	})
	gs.blur_temp_tex = wgpu.DeviceCreateTexture(ctx.device, &wgpu.TextureDescriptor{
		label         = "pi_odin_blur_temp_tex",
		usage         = {.RenderAttachment, .TextureBinding},
		dimension     = ._2D,
		size          = {w, h, 1},
		format        = OFFSCREEN_FORMAT,
		mipLevelCount = 1,
		sampleCount   = 1,
	})

	if gs.scene_color_tex == nil || gs.blur_src_tex == nil || gs.blur_temp_tex == nil {
		release_offscreen_resources(gs)
		return
	}

	gs.scene_color_view = wgpu.TextureCreateView(gs.scene_color_tex)
	gs.blur_src_view = wgpu.TextureCreateView(gs.blur_src_tex)
	gs.blur_temp_view = wgpu.TextureCreateView(gs.blur_temp_tex)
	gs.offscreen_size = {w, h}

	gs.glass_bg_pass1 = glass_create_bind_group(&ctx.glass, ctx.device, gs.blur_src_view, "pi_odin_glass_bg_pass1")
	gs.glass_bg_pass2 = glass_create_bind_group(&ctx.glass, ctx.device, gs.blur_temp_view, "pi_odin_glass_bg_pass2")
	gs.blit_bg = blit_create_bind_group(&ctx.blit, ctx.device, gs.scene_color_view)
}

@(private)
release_offscreen_resources :: proc(gs: ^Gpu_Surface) {
	if gs.blit_bg != nil do wgpu.BindGroupRelease(gs.blit_bg)
	if gs.glass_bg_pass2 != nil do wgpu.BindGroupRelease(gs.glass_bg_pass2)
	if gs.glass_bg_pass1 != nil do wgpu.BindGroupRelease(gs.glass_bg_pass1)
	if gs.blur_temp_view != nil do wgpu.TextureViewRelease(gs.blur_temp_view)
	if gs.blur_src_view != nil do wgpu.TextureViewRelease(gs.blur_src_view)
	if gs.scene_color_view != nil do wgpu.TextureViewRelease(gs.scene_color_view)
	if gs.blur_temp_tex != nil do wgpu.TextureRelease(gs.blur_temp_tex)
	if gs.blur_src_tex != nil do wgpu.TextureRelease(gs.blur_src_tex)
	if gs.scene_color_tex != nil do wgpu.TextureRelease(gs.scene_color_tex)

	gs.blit_bg = nil
	gs.glass_bg_pass2 = nil
	gs.glass_bg_pass1 = nil
	gs.blur_temp_view = nil
	gs.blur_src_view = nil
	gs.scene_color_view = nil
	gs.blur_temp_tex = nil
	gs.blur_src_tex = nil
	gs.scene_color_tex = nil
	gs.offscreen_size = {}
}

@(private)
blit_pipeline_init :: proc(bp: ^Blit_Pipeline, device: wgpu.Device, swap_format: wgpu.TextureFormat) -> bool {
	if device == nil do return false
	bp.sampler = wgpu.DeviceCreateSampler(device, &wgpu.SamplerDescriptor{
		label         = "pi_odin_blit_sampler",
		addressModeU  = .ClampToEdge,
		addressModeV  = .ClampToEdge,
		addressModeW  = .ClampToEdge,
		magFilter     = .Nearest,
		minFilter     = .Nearest,
		mipmapFilter  = .Nearest,
		lodMaxClamp   = 1.0,
		maxAnisotropy = 1,
	})

	entries := [2]wgpu.BindGroupLayoutEntry{
		{binding = 0, visibility = {.Fragment}, texture = {sampleType = .Float, viewDimension = ._2D}},
		{binding = 1, visibility = {.Fragment}, sampler = {type = .Filtering}},
	}
	bp.bgl = wgpu.DeviceCreateBindGroupLayout(device, &wgpu.BindGroupLayoutDescriptor{
		label      = "pi_odin_blit_bgl",
		entryCount = len(entries),
		entries    = raw_data(entries[:]),
	})

	wgsl_src := wgpu.ShaderSourceWGSL{
		chain = {sType = .ShaderSourceWGSL},
		code  = BLIT_WGSL,
	}
	bp.shader = wgpu.DeviceCreateShaderModule(device, &wgpu.ShaderModuleDescriptor{
		nextInChain = &wgsl_src.chain,
		label       = "pi_odin_blit_shader",
	})

	bgls := [1]wgpu.BindGroupLayout{bp.bgl}
	bp.pipe_layout = wgpu.DeviceCreatePipelineLayout(device, &wgpu.PipelineLayoutDescriptor{
		label                = "pi_odin_blit_pipe_layout",
		bindGroupLayoutCount = 1,
		bindGroupLayouts     = raw_data(bgls[:]),
	})

	target := wgpu.ColorTargetState{
		format    = swap_format,
		blend     = nil,
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}
	frag := wgpu.FragmentState{
		module      = bp.shader,
		entryPoint  = "fs_main",
		targetCount = 1,
		targets     = &target,
	}
	bp.pipeline = wgpu.DeviceCreateRenderPipeline(device, &wgpu.RenderPipelineDescriptor{
		label       = "pi_odin_blit_pipeline",
		layout      = bp.pipe_layout,
		vertex      = {module = bp.shader, entryPoint = "vs_main"},
		primitive   = {topology = .TriangleStrip, frontFace = .CCW, cullMode = .None},
		multisample = {count = 1, mask = 0xFFFFFFFF},
		fragment    = &frag,
	})
	bp.format = swap_format
	bp.ready = bp.pipeline != nil
	return bp.ready
}

@(private)
blit_pipeline_destroy :: proc(bp: ^Blit_Pipeline) {
	if bp.pipeline != nil do wgpu.RenderPipelineRelease(bp.pipeline)
	if bp.pipe_layout != nil do wgpu.PipelineLayoutRelease(bp.pipe_layout)
	if bp.shader != nil do wgpu.ShaderModuleRelease(bp.shader)
	if bp.bgl != nil do wgpu.BindGroupLayoutRelease(bp.bgl)
	if bp.sampler != nil do wgpu.SamplerRelease(bp.sampler)
	bp^ = {}
}

@(private)
blit_create_bind_group :: proc(bp: ^Blit_Pipeline, device: wgpu.Device, scene_view: wgpu.TextureView) -> wgpu.BindGroup {
	if !bp.ready || device == nil || scene_view == nil do return nil
	entries := [2]wgpu.BindGroupEntry{
		{binding = 0, textureView = scene_view},
		{binding = 1, sampler = bp.sampler},
	}
	return wgpu.DeviceCreateBindGroup(device, &wgpu.BindGroupDescriptor{
		label      = "pi_odin_blit_bg",
		layout     = bp.bgl,
		entryCount = len(entries),
		entries    = raw_data(entries[:]),
	})
}

@(private)
clip_rect_to_scissor_px :: proc(clip: ui.Rect, dpi: f32, tex_w, tex_h: u32) -> [4]u32 {
	if ui.rect_is_empty(clip) do return {0, 0, 0, 0}
	x0 := u32(clamp(int(math.floor(clip.x0 * dpi)), 0, int(tex_w)))
	y0 := u32(clamp(int(math.floor(clip.y0 * dpi)), 0, int(tex_h)))
	x1 := u32(clamp(int(math.ceil(clip.x1 * dpi)), 0, int(tex_w)))
	y1 := u32(clamp(int(math.ceil(clip.y1 * dpi)), 0, int(tex_h)))
	if x1 <= x0 || y1 <= y0 {
		return {0, 0, 0, 0}
	}
	return {x0, y0, x1 - x0, y1 - y0}
}
