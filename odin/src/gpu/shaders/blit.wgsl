// Fullscreen Premultiplied Blit Shader (`scene_color_tex` -> SwapChain `SurfaceTexture`)
// Preserves exact premultiplied alpha so OS Mica/Acrylic/Vibrancy shows cleanly through L1 areas.

@group(0) @binding(0) var u_scene: texture_2d<f32>;
@group(0) @binding(1) var u_samp: sampler;

struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv:        vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> VsOut {
    let bx = select(0.0, 1.0, (vid & 2u) != 0u);
    let by = select(0.0, 1.0, (vid & 1u) != 0u);
    var out: VsOut;
    out.uv  = vec2<f32>(bx, by);
    out.pos = vec4<f32>(bx * 2.0 - 1.0, 1.0 - by * 2.0, 0.0, 1.0);
    return out;
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    return textureSample(u_scene, u_samp, in.uv);
}
