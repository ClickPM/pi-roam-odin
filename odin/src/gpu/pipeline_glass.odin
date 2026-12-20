package pi_odin_gpu

import "core:math"
import "vendor:wgpu"

// Glass-Odin Frosted Glass Blur Pipeline (`shaders/glass_blur.wgsl`, `docs/design-system.md` §3.2–3.3):
// Full-resolution 2-pass separable Gaussian blur + rounded-rect SDF clip + Rec.709 `backdrop_lift`
// (`0.4` Light / `0.0` Dark) using dynamic uniform slots so multiple layered glass surfaces
// execute cleanly in a single command encoder with `.Capture -> Scrim/Shadow -> .Draw` ordering.

GLASS_BLUR_WGSL :: #load("shaders/glass_blur.wgsl", string)

GLASS_UNIFORM_STRIDE :: 256 // Guaranteed >= WebGPU minUniformBufferOffsetAlignment (256)
GLASS_MAX_PASSES     :: 64  // Up to 32 frosted glass panels per frame (2 passes each)

Blur_Uniforms :: struct #align(16) {
	u_step:   [4]f32, // .xy = (1/tex_w, 0) or (0, 1/tex_h)
	u_params: [4]f32, // .x = sigma_px, .y = box_opacity, .z = is_final (0|1), .w = backdrop_lift
	u_rect:   [4]f32, // (x0, y0, x1, y1) physical px
	u_radius: [4]f32, // (r_tl, r_tr, r_br, r_bl) physical px
	u_size:   [4]f32, // .xy = (tex_w, tex_h) physical px
}

#assert(size_of(Blur_Uniforms) == 80)

Glass_Pipeline :: struct {
	shader:         wgpu.ShaderModule,
	bgl:            wgpu.BindGroupLayout,
	pipe_layout:    wgpu.PipelineLayout,
	pipeline_pass1: wgpu.RenderPipeline, // Horizontal blur -> blur_temp_tex (overwrite)
	pipeline_pass2: wgpu.RenderPipeline, // Vertical blur + SDF + lift -> scene_color_tex (premul blend)
	sampler:        wgpu.Sampler,
	uniform_buf:    wgpu.Buffer,
	ready:          bool,
}

glass_pipeline_init :: proc(gp: ^Glass_Pipeline, device: wgpu.Device, target_format: wgpu.TextureFormat) -> bool {
	if device == nil do return false
	if gp.ready do return true

	gp.uniform_buf = wgpu.DeviceCreateBuffer(device, &wgpu.BufferDescriptor{
		label = "pi_odin_glass_uniforms",
		usage = {.Uniform, .CopyDst},
		size  = GLASS_UNIFORM_STRIDE * GLASS_MAX_PASSES,
	})

	gp.sampler = wgpu.DeviceCreateSampler(device, &wgpu.SamplerDescriptor{
		label         = "pi_odin_glass_sampler",
		addressModeU  = .ClampToEdge,
		addressModeV  = .ClampToEdge,
		addressModeW  = .ClampToEdge,
		magFilter     = .Linear,
		minFilter     = .Linear,
		mipmapFilter  = .Nearest,
		lodMaxClamp   = 1.0,
		maxAnisotropy = 1,
	})

	entries := [3]wgpu.BindGroupLayoutEntry{
		{
			binding    = 0,
			visibility = {.Fragment},
			buffer     = {
				type             = .Uniform,
				hasDynamicOffset = true,
				minBindingSize   = size_of(Blur_Uniforms),
			},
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
	gp.bgl = wgpu.DeviceCreateBindGroupLayout(device, &wgpu.BindGroupLayoutDescriptor{
		label      = "pi_odin_glass_bgl",
		entryCount = len(entries),
		entries    = raw_data(entries[:]),
	})

	wgsl_src := wgpu.ShaderSourceWGSL{
		chain = {sType = .ShaderSourceWGSL},
		code  = GLASS_BLUR_WGSL,
	}
	gp.shader = wgpu.DeviceCreateShaderModule(device, &wgpu.ShaderModuleDescriptor{
		nextInChain = &wgsl_src.chain,
		label       = "pi_odin_glass_shader",
	})

	bgls := [1]wgpu.BindGroupLayout{gp.bgl}
	gp.pipe_layout = wgpu.DeviceCreatePipelineLayout(device, &wgpu.PipelineLayoutDescriptor{
		label                = "pi_odin_glass_pipe_layout",
		bindGroupLayoutCount = 1,
		bindGroupLayouts     = raw_data(bgls[:]),
	})

	// Pass 1: Horizontal blur into `blur_temp_tex` (direct write, no blend)
	target1 := wgpu.ColorTargetState{
		format    = target_format,
		blend     = nil,
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}
	frag1 := wgpu.FragmentState{
		module      = gp.shader,
		entryPoint  = "fs_main",
		targetCount = 1,
		targets     = &target1,
	}
	gp.pipeline_pass1 = wgpu.DeviceCreateRenderPipeline(device, &wgpu.RenderPipelineDescriptor{
		label  = "pi_odin_glass_pass1",
		layout = gp.pipe_layout,
		vertex = {module = gp.shader, entryPoint = "vs_main"},
		primitive = {topology = .TriangleStrip, frontFace = .CCW, cullMode = .None},
		multisample = {count = 1, mask = 0xFFFFFFFF},
		fragment    = &frag1,
	})

	// Pass 2: Vertical blur + SDF clip + Rec.709 lift composited onto `scene_color_tex` (premultiplied alpha)
	blend2 := wgpu.BlendState{
		color = {operation = .Add, srcFactor = .One, dstFactor = .OneMinusSrcAlpha},
		alpha = {operation = .Add, srcFactor = .One, dstFactor = .OneMinusSrcAlpha},
	}
	target2 := wgpu.ColorTargetState{
		format    = target_format,
		blend     = &blend2,
		writeMask = wgpu.ColorWriteMaskFlags_All,
	}
	frag2 := wgpu.FragmentState{
		module      = gp.shader,
		entryPoint  = "fs_main",
		targetCount = 1,
		targets     = &target2,
	}
	gp.pipeline_pass2 = wgpu.DeviceCreateRenderPipeline(device, &wgpu.RenderPipelineDescriptor{
		label  = "pi_odin_glass_pass2",
		layout = gp.pipe_layout,
		vertex = {module = gp.shader, entryPoint = "vs_main"},
		primitive = {topology = .TriangleStrip, frontFace = .CCW, cullMode = .None},
		multisample = {count = 1, mask = 0xFFFFFFFF},
		fragment    = &frag2,
	})

	gp.ready = gp.pipeline_pass1 != nil && gp.pipeline_pass2 != nil
	return gp.ready
}

glass_pipeline_destroy :: proc(gp: ^Glass_Pipeline) {
	if gp.pipeline_pass2 != nil do wgpu.RenderPipelineRelease(gp.pipeline_pass2)
	if gp.pipeline_pass1 != nil do wgpu.RenderPipelineRelease(gp.pipeline_pass1)
	if gp.pipe_layout != nil do wgpu.PipelineLayoutRelease(gp.pipe_layout)
	if gp.shader != nil do wgpu.ShaderModuleRelease(gp.shader)
	if gp.bgl != nil do wgpu.BindGroupLayoutRelease(gp.bgl)
	if gp.sampler != nil do wgpu.SamplerRelease(gp.sampler)
	if gp.uniform_buf != nil do wgpu.BufferRelease(gp.uniform_buf)
	gp^ = {}
}

glass_create_bind_group :: proc(gp: ^Glass_Pipeline, device: wgpu.Device, tex_view: wgpu.TextureView, label: string) -> wgpu.BindGroup {
	if !gp.ready || device == nil || tex_view == nil do return nil
	entries := [3]wgpu.BindGroupEntry{
		{binding = 0, buffer = gp.uniform_buf, offset = 0, size = size_of(Blur_Uniforms)},
		{binding = 1, textureView = tex_view},
		{binding = 2, sampler = gp.sampler},
	}
	return wgpu.DeviceCreateBindGroup(device, &wgpu.BindGroupDescriptor{
		label      = label,
		layout     = gp.bgl,
		entryCount = len(entries),
		entries    = raw_data(entries[:]),
	})
}

glass_support_radius_px :: proc(sigma_px: f32) -> u32 {
	s := clamp(sigma_px, 0.5, 48.0)
	return u32(min(int(math.ceil(3.0 * s)), 96))
}
