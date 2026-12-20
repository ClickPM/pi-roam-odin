// Glass-Odin Design System v1.0 — Unified Batched R_Instance Uber Shader (`docs/design-system.md` §5.2)
// Handles rounded-rect SDF fills, 4-corner gradients, 1px inset borders, 4-strip Abramowitz-Stegun
// erf() analytic Gaussian drop shadows, rotated 1.5px Lucide vector strokes, AND R8Unorm font glyphs
// in one unified batched instanced pipeline (premultiplied RGBA output).

struct UiGlobals {
    window_size: vec2<f32>,
    _pad:        vec2<f32>,
};

@group(0) @binding(0) var<uniform> g: UiGlobals;
@group(0) @binding(1) var u_atlas: texture_2d<f32>;
@group(0) @binding(2) var u_samp: sampler;

struct RInstance {
    @location(0) dst_rect:      vec4<f32>, // (x0, y0, x1, y1) physical px outer bounds
    @location(1) uv_rect:       vec4<f32>, // (u0, v0, u1, v1) glyph atlas UVs when tex_mode > 0.5
    @location(2) color_tl:      vec4<f32>,
    @location(3) color_bl:      vec4<f32>,
    @location(4) color_tr:      vec4<f32>,
    @location(5) color_br:      vec4<f32>,
    @location(6) box_center:    vec2<f32>,
    @location(7) box_half_size: vec2<f32>,
    @location(8) corner_radii:  vec4<f32>, // (TL, TR, BR, BL) physical px
    @location(9) params:        vec4<f32>, // .x=border_t, .y=softness, .z=rotation_rad, .w=tex_mode
};

struct VsOut {
    @builtin(position) pos:      vec4<f32>,
    @location(0) p_rel:          vec2<f32>, // Unrotated local offset relative to box_center
    @location(1) uv:             vec2<f32>,
    @location(2) color:          vec4<f32>,
    @location(3) box_half_size:  vec2<f32>,
    @location(4) corner_radii:   vec4<f32>,
    @location(5) params:         vec4<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32, inst: RInstance) -> VsOut {
    let bx = select(0.0, 1.0, (vid & 2u) != 0u);
    let by = select(0.0, 1.0, (vid & 1u) != 0u);
    let raw_p = vec2<f32>(
        mix(inst.dst_rect.x, inst.dst_rect.z, bx),
        mix(inst.dst_rect.y, inst.dst_rect.w, by),
    );
    let local_p = raw_p - inst.box_center;
    let rot = inst.params.z;

    var world_p = raw_p;
    if (abs(rot) > 1e-4) {
        let cs = cos(rot);
        let sn = sin(rot);
        world_p = inst.box_center + vec2<f32>(
            local_p.x * cs - local_p.y * sn,
            local_p.x * sn + local_p.y * cs,
        );
    }

    let c_top = mix(inst.color_tl, inst.color_tr, bx);
    let c_bot = mix(inst.color_bl, inst.color_br, bx);

    var out: VsOut;
    out.p_rel         = local_p;
    out.uv            = vec2<f32>(mix(inst.uv_rect.x, inst.uv_rect.z, bx), mix(inst.uv_rect.y, inst.uv_rect.w, by));
    out.color         = mix(c_top, c_bot, by);
    out.box_half_size = inst.box_half_size;
    out.corner_radii  = inst.corner_radii;
    out.params        = inst.params;

    out.pos = vec4<f32>(
        (world_p.x / max(g.window_size.x, 1.0)) * 2.0 - 1.0,
        1.0 - (world_p.y / max(g.window_size.y, 1.0)) * 2.0,
        0.0,
        1.0,
    );
    return out;
}

fn erf_cdf(z: vec2<f32>) -> vec2<f32> {
    let s = sign(z);
    let a = abs(z);
    let poly = 1.0 + a * (0.278393 + a * (0.230389 + a * 0.078108));
    let poly2 = poly * poly;
    let poly4 = poly2 * poly2;
    return (s - s / poly4) * 0.5 + 0.5;
}

fn pick_radius(d: vec2<f32>, radii: vec4<f32>) -> f32 {
    let pair = select(radii.yz, radii.xw, d.x < 0.0);
    return select(pair.y, pair.x, d.y < 0.0);
}

fn rounded_box_sdf(d: vec2<f32>, half_ext: vec2<f32>, r: f32) -> f32 {
    let q = abs(d) - half_ext + vec2<f32>(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2<f32>(0.0))) - r;
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    // Textured R8Unorm glyph coverage mode (safe in any control flow via textureSampleLevel)
    if (in.params.w > 0.5) {
        let cov = textureSampleLevel(u_atlas, u_samp, in.uv, 0.0).r;
        let final_a = in.color.a * cov;
        return vec4<f32>(in.color.rgb * final_a, final_a);
    }

    let border_t = in.params.x;
    let softness = in.params.y;
    let pad = max(softness * 2.0 - 1.0, 0.0);
    let d = in.p_rel;
    let half_ext = max(in.box_half_size - vec2<f32>(pad), vec2<f32>(0.5));
    let r = min(pick_radius(d, in.corner_radii), min(half_ext.x, half_ext.y));
    let outer_sdf = rounded_box_sdf(d, half_ext, r);

    var shape_alpha = 0.0;
    if (softness > 0.0) {
        let sigma = max(0.5 * softness, 0.25);
        let inv_sqrt2_sigma = 0.70710678 / sigma;
        let two_sigma_sq = 2.0 * sigma * sigma;
        let norm_y = 1.25331414 * softness;

        let y_lo = max(d.y - half_ext.y, -1.5 * softness);
        let y_hi = min(d.y + half_ext.y,  1.5 * softness);
        let span = max(0.0, y_hi - y_lo);
        let dy = span * 0.25;
        var y_s = y_lo + span * 0.125;
        let inner_half = max(half_ext - vec2<f32>(r), vec2<f32>(0.0));

        var integral = 0.0;
        for (var i: i32 = 0; i < 4; i = i + 1) {
            let dy_box = min(0.0, inner_half.y - abs(d.y - y_s));
            let x_chord = inner_half.x + sqrt(max(0.0, r * r - dy_box * dy_box));
            let z = (vec2<f32>(d.x) + vec2<f32>(-x_chord, x_chord)) * inv_sqrt2_sigma;
            let cdf = erf_cdf(z);
            integral += (cdf.y - cdf.x) * (exp(-(y_s * y_s) / two_sigma_sq) / norm_y) * dy;
            y_s += dy;
        }
        shape_alpha = mix(clamp(0.5 - outer_sdf, 0.0, 1.0), integral, clamp(softness - 1.0, 0.0, 1.0));
    } else {
        shape_alpha = clamp(0.5 - outer_sdf, 0.0, 1.0);
    }

    var border_mask = 1.0;
    if (border_t > 0.0) {
        let inner_half = max(half_ext - vec2<f32>(border_t), vec2<f32>(0.0));
        let max_r = min(inner_half.x, inner_half.y);
        let inner_radii = min(vec4<f32>(max_r), max(in.corner_radii - vec4<f32>(border_t), vec4<f32>(0.0)));
        border_mask = clamp(rounded_box_sdf(d, inner_half, pick_radius(d, inner_radii)) + 0.5, 0.0, 1.0);
    }

    let final_a = in.color.a * shape_alpha * border_mask;
    return vec4<f32>(in.color.rgb * final_a, final_a);
}
