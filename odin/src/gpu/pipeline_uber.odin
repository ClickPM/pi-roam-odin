package pi_odin_gpu

import "vendor:wgpu"
import ui "../ui"

// Unified Batched `R_Instance` Uber Pipeline (`shaders/ui_uber.wgsl`):
// Renders rounded rectangles, 4-corner color gradients, 1px inset borders, 4-strip Abramowitz-Stegun
// `erf()` analytic Gaussian shadows, rotated 1.5px Lucide vector icon strokes, and high-DPI
// R8Unorm glyph quads in one unified draw batch!

UI_UBER_WGSL :: #load("shaders/ui_uber.wgsl", string)

Ui_Globals :: struct #align(16) {
	window_size: [2]f32,
	_pad:        [2]f32,
}

R_Instance :: struct #packed {
	dst_rect:      [4]f32, // (x0, y0, x1, y1) physical px outer bounds
	uv_rect:       [4]f32, // (u0, v0, u1, v1) normalized atlas UVs when tex_mode == 1.0
	color_tl:      [4]f32,
	color_bl:      [4]f32,
	color_tr:      [4]f32,
	color_br:      [4]f32,
	box_center:    [2]f32,
	box_half_size: [2]f32,
	corner_radii:  [4]f32,
	params:        [4]f32, // x=border_t, y=softness, z=rotation_rad, w=tex_mode (0=SDF, 1=glyph)
}

#assert(size_of(R_Instance) == 144)

Uber_Pipeline :: struct {
	shader:      wgpu.ShaderModule,
	bgl:         wgpu.BindGroupLayout,
	bind_group:  wgpu.BindGroup,
	pipe_layout: wgpu.PipelineLayout,
	pipeline:    wgpu.RenderPipeline,
	uniform_buf: wgpu.Buffer,
	inst_buf:    wgpu.Buffer,
	inst_cap:    int,
	ready:       bool,
}

uber_pipeline_init :: proc(
	up: ^Uber_Pipeline,
	device: wgpu.Device,
	target_format: wgpu.TextureFormat,
	atlas_view: wgpu.TextureView,
	atlas_sampler: wgpu.Sampler,
) -> bool {
	if device == nil || atlas_view == nil || atlas_sampler == nil do return false
	if up.ready do return true

	up.uniform_buf = wgpu.DeviceCreateBuffer(device, &wgpu.BufferDescriptor{
		label = "pi_odin_uber_globals",
		usage = {.Uniform, .CopyDst},
		size  = size_of(Ui_Globals),
	})

	bgl_entries := [3]wgpu.BindGroupLayoutEntry{
		{
			binding    = 0,
			visibility = {.Vertex},
			buffer     = {type = .Uniform, minBindingSize = size_of(Ui_Globals)},
		},
		{
			binding    = 1,
			visibility = {.Fragment},
			texture    = {sampleType = .Float, viewDimension = ._2D},
		},
		{
			binding    = 2,
			visibility = {.Fragment},
			sampler    = {type = .Filtering},
		},
	}
	up.bgl = wgpu.DeviceCreateBindGroupLayout(device, &wgpu.BindGroupLayoutDescriptor{
		label      = "pi_odin_uber_bgl",
		entryCount = len(bgl_entries),
		entries    = raw_data(bgl_entries[:]),
	})

	bg_entries := [3]wgpu.BindGroupEntry{
		{binding = 0, buffer = up.uniform_buf, offset = 0, size = size_of(Ui_Globals)},
		{binding = 1, textureView = atlas_view},
		{binding = 2, sampler = atlas_sampler},
	}
	up.bind_group = wgpu.DeviceCreateBindGroup(device, &wgpu.BindGroupDescriptor{
		label      = "pi_odin_uber_bg",
		layout     = up.bgl,
		entryCount = len(bg_entries),
		entries    = raw_data(bg_entries[:]),
	})

	wgsl_src := wgpu.ShaderSourceWGSL{
		chain = {sType = .ShaderSourceWGSL},
		code  = UI_UBER_WGSL,
	}
	up.shader = wgpu.DeviceCreateShaderModule(device, &wgpu.ShaderModuleDescriptor{
		nextInChain = &wgsl_src.chain,
		label       = "pi_odin_uber_shader",
	})

	bgls := [1]wgpu.BindGroupLayout{up.bgl}
	up.pipe_layout = wgpu.DeviceCreatePipelineLayout(device, &wgpu.PipelineLayoutDescriptor{
		label                = "pi_odin_uber_pipe_layout",
		bindGroupLayoutCount = 1,
		bindGroupLayouts     = raw_data(bgls[:]),
	})

	attrs := [10]wgpu.VertexAttribute{
		{format = .Float32x4, offset = u64(offset_of(R_Instance, dst_rect)), shaderLocation = 0},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, uv_rect)), shaderLocation = 1},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, color_tl)), shaderLocation = 2},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, color_bl)), shaderLocation = 3},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, color_tr)), shaderLocation = 4},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, color_br)), shaderLocation = 5},
		{format = .Float32x2, offset = u64(offset_of(R_Instance, box_center)), shaderLocation = 6},
		{format = .Float32x2, offset = u64(offset_of(R_Instance, box_half_size)), shaderLocation = 7},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, corner_radii)), shaderLocation = 8},
		{format = .Float32x4, offset = u64(offset_of(R_Instance, params)), shaderLocation = 9},
	}
	vbuf := wgpu.VertexBufferLayout{
		stepMode       = .Instance,
		arrayStride    = size_of(R_Instance),
		attributeCount = len(attrs),
		attributes     = raw_data(attrs[:]),
	}

	blend := wgpu.BlendState{
		color = {operation = .Add, srcFactor = .One, dstFactor = .OneMinusSrcAlpha},
		alpha = {operation = .Add, srcFactor = .One, dstFactor = .OneMinusSrcAlpha},
	}
	target := wgpu.ColorTargetState{
		format    = target_format,
		blend     = &blend,
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}
	frag := wgpu.FragmentState{
		module      = up.shader,
		entryPoint  = "fs_main",
		targetCount = 1,
		targets     = &target,
	}

	up.pipeline = wgpu.DeviceCreateRenderPipeline(device, &wgpu.RenderPipelineDescriptor{
		label  = "pi_odin_uber_pipeline",
		layout = up.pipe_layout,
		vertex = {
			module      = up.shader,
			entryPoint  = "vs_main",
			bufferCount = 1,
			buffers     = &vbuf,
		},
		primitive = {
			topology  = .TriangleStrip,
			frontFace = .CCW,
			cullMode  = .None,
		},
		multisample = {count = 1, mask = 0xFFFFFFFF},
		fragment    = &frag,
	})

	up.ready = up.pipeline != nil
	return up.ready
}

uber_pipeline_destroy :: proc(up: ^Uber_Pipeline) {
	if up.pipeline != nil do wgpu.RenderPipelineRelease(up.pipeline)
	if up.pipe_layout != nil do wgpu.PipelineLayoutRelease(up.pipe_layout)
	if up.shader != nil do wgpu.ShaderModuleRelease(up.shader)
	if up.inst_buf != nil do wgpu.BufferRelease(up.inst_buf)
	if up.uniform_buf != nil do wgpu.BufferRelease(up.uniform_buf)
	if up.bind_group != nil do wgpu.BindGroupRelease(up.bind_group)
	if up.bgl != nil do wgpu.BindGroupLayoutRelease(up.bgl)
	up^ = {}
}

uber_pipeline_ensure_inst_buf :: proc(up: ^Uber_Pipeline, device: wgpu.Device, needed: int) {
	if needed <= up.inst_cap && up.inst_buf != nil do return
	new_cap := max(1024, up.inst_cap * 2)
	for new_cap < needed do new_cap *= 2
	if up.inst_buf != nil do wgpu.BufferRelease(up.inst_buf)
	up.inst_buf = wgpu.DeviceCreateBuffer(device, &wgpu.BufferDescriptor{
		label = "pi_odin_uber_instances",
		usage = {.Vertex, .CopyDst},
		size  = u64(new_cap * size_of(R_Instance)),
	})
	up.inst_cap = new_cap
}

// Converts a logical CSS-dp `Quad_Cmd` into a physical-px `R_Instance`, accounting for
// `ui_uber.wgsl`'s `pad = max(softness * 2.0 - 1.0, 0.0)` expansion on Gaussian drop shadows.
quad_cmd_to_instance :: proc(cmd: ui.Quad_Cmd, dpi_scale: f32) -> R_Instance {
	s := dpi_scale > 0 ? dpi_scale : 1.0
	x0 := cmd.rect.x0 * s
	y0 := cmd.rect.y0 * s
	x1 := cmd.rect.x1 * s
	y1 := cmd.rect.y1 * s

	cx := (x0 + x1) * 0.5
	cy := (y0 + y1) * 0.5
	hx := max((x1 - x0) * 0.5, 0.5)
	hy := max((y1 - y0) * 0.5, 0.5)

	soft_px := cmd.softness_dp * s
	pad := max(soft_px * 2.0 - 1.0, 0.0)
	padded_hx := hx + pad
	padded_hy := hy + pad

	border_px := cmd.border_in_dp ? (cmd.border_thickness * s) : cmd.border_thickness

	if cmd.is_arc {
		mid_r_px := max((x1 - x0) * 0.5 - (cmd.arc_thickness_dp * s * 0.5 + s), 1.0)
		half_t_px := max(cmd.arc_thickness_dp * s * 0.5, 0.5)
		return R_Instance{
			dst_rect      = {x0, y0, x1, y1},
			uv_rect       = {cmd.arc_start_rad, cmd.arc_sweep_rad, mid_r_px, half_t_px},
			color_tl      = cmd.colors[0],
			color_bl      = cmd.colors[1],
			color_tr      = cmd.colors[2],
			color_br      = cmd.colors[3],
			box_center    = {cx, cy},
			box_half_size = {hx, hy},
			corner_radii  = {0, 0, 0, 0},
			params        = {0, 0, 0, 2.0}, // tex_mode = 2.0 (analytical circular arc SDF)
		}
	}

	return R_Instance{
		dst_rect      = {cx - padded_hx, cy - padded_hy, cx + padded_hx, cy + padded_hy},
		uv_rect       = {0, 0, 0, 0},
		color_tl      = cmd.colors[0],
		color_bl      = cmd.colors[1],
		color_tr      = cmd.colors[2],
		color_br      = cmd.colors[3],
		box_center    = {cx, cy},
		box_half_size = {padded_hx, padded_hy},
		corner_radii  = {cmd.radii[0] * s, cmd.radii[1] * s, cmd.radii[2] * s, cmd.radii[3] * s},
		params        = {border_px, soft_px, cmd.rotation_rad, 0.0},
	}
}
