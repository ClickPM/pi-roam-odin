// Glass-Odin Design System v1.0 — Full-Res 2-Pass Separable Gaussian Blur + Rec.709 Lift
// (`docs/design-system.md` §3.3). Paired with `.Capture -> Scrim/Shadow -> .Draw` ordering.

struct BlurUniforms {
    u_step:   vec4<f32>, // .xy = (1.0 / tex_w, 0.0) or (0.0, 1.0 / tex_h)
    u_params: vec4<f32>, // .x = sigma_px, .y = box_opacity, .z = is_final (0 or 1), .w = backdrop_lift
    u_rect:   vec4<f32>, // (x0, y0, x1, y1) physical px coordinates
    u_radius: vec4<f32>, // (r_tl, r_tr, r_br, r_bl) physical px corner radii
    u_size:   vec4<f32>, // .xy = (tex_w, tex_h) physical px dimensions
};

@group(0) @binding(0) var<uniform> u: BlurUniforms;
@group(0) @binding(1) var u_tex: texture_2d<f32>;
@group(0) @binding(2) var u_samp: sampler;

struct VsOut {
    @builtin(position) pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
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

fn select_corner_radius(d: vec2<f32>, r: vec4<f32>) -> f32 {
    let pair = select(r.yz, r.xw, d.x < 0.0);
    return select(pair.y, pair.x, d.y < 0.0);
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    let sigma = clamp(u.u_params.x, 0.5, 48.0);
    let support = min(i32(ceil(3.0 * sigma)), 96);
    let two_sigma_sq = 2.0 * sigma * sigma;

    var acc = vec4<f32>(0.0);
    var w_sum = 0.0;
    for (var i: i32 = -support; i <= support; i = i + 1) {
        let fi = f32(i);
        let w = exp(-(fi * fi) / two_sigma_sq);
        let sample_uv = clamp(in.uv + u.u_step.xy * fi, vec2<f32>(0.0), vec2<f32>(1.0));
        acc += textureSampleLevel(u_tex, u_samp, sample_uv, 0.0) * w;
        w_sum += w;
    }
    let blurred = acc / max(w_sum, 1e-6);

    if (u.u_params.z <= 0.5) {
        return blurred;
    }

    let center = (u.u_rect.xy + u.u_rect.zw) * 0.5;
    let half_size = max((u.u_rect.zw - u.u_rect.xy) * 0.5, vec2<f32>(0.5));
    let p_rel = in.uv * u.u_size.xy - center;
    let r = min(select_corner_radius(p_rel, u.u_radius), min(half_size.x, half_size.y));

    let q = abs(p_rel) - half_size + vec2<f32>(r);
    let sdf = min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
    let edge_alpha = clamp(0.5 - sdf, 0.0, 1.0);

    // Unpremultiply safely if L1 translucent backdrop was sampled so Rec.709 lift stays accurate.
    let straight_rgb = select(blurred.rgb, clamp(blurred.rgb / max(blurred.a, 0.001), vec3<f32>(0.0), vec3<f32>(1.0)), blurred.a > 0.001);

    let lift = max(0.0, u.u_params.w);
    let k = exp2(-2.0 * lift);
    let y_luma = dot(straight_rgb, vec3<f32>(0.2126, 0.7152, 0.0722));
    let y_lifted = 1.0 - (1.0 - y_luma) * k;
    let rgb_out = clamp(vec3<f32>(y_lifted) + (straight_rgb - vec3<f32>(y_luma)) * sqrt(k), vec3<f32>(0.0), vec3<f32>(1.0));
    let final_alpha = edge_alpha * u.u_params.y;

    return vec4<f32>(rgb_out * final_alpha, final_alpha);
}
