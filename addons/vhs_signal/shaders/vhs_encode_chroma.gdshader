shader_type canvas_item;
render_mode blend_disabled;
// ENCODER, pass 2 of 2: chroma plane (Cb,Cr) 160x120 -> RG of an RGBA8 target.
// Record-time effects: strong horizontal chroma bandwidth limit (smear), 2x2
// subsampling, chroma noise, dropouts (colour lost), limited-range mapping, quantisation.
#include "vhs_common.gdshaderinc"

uniform sampler2D source_tex : filter_linear, repeat_disable;
uniform vec2 luma_size = vec2(320.0, 240.0);
uniform vec2 chroma_size = vec2(160.0, 120.0);
uniform int signal_seed = 1;
uniform int frame = 0;

uniform float chroma_sigma_px = 4.0;
uniform float chroma_noise = 0.03;
uniform float chroma_noise_x_px = 10.0;
uniform float chroma_noise_t_frames = 8.0;
uniform float chroma_levels = 48.0;
uniform float dither = 1.0;
uniform float dropout_rate = 0.35;
uniform int dropout_count = 4;
uniform float dropout_max_len_px = 70.0;
uniform float dropout_speed = 2.5;

// Cb, Cr centred on 0, range [-0.5, 0.5], BT.601 full-range coefficients.
vec2 cbcr_at(vec2 uv) {
    vec3 c = texture(source_tex, uv).rgb;
    return vec2(dot(c, vec3(-0.168736, -0.331264, 0.5)), dot(c, vec3(0.5, -0.418688, -0.081312)));
}

vec2 chroma_filtered(vec2 uv) {
    float vy = 0.5 / luma_size.y; // +-0.5 luma row => exact 2-row box at a chroma texel centre
    if (chroma_sigma_px < 0.05) {
        float hx = 0.5 / luma_size.x;
        return 0.25 * (cbcr_at(uv + vec2(-hx, -vy)) + cbcr_at(uv + vec2(hx, -vy)) + cbcr_at(uv + vec2(-hx, vy)) + cbcr_at(uv + vec2(hx, vy)));
    }
    float step_px = max(1.0, chroma_sigma_px * 0.5);
    vec2 acc = vec2(0.0);
    float wsum = 0.0;
    for (int k = -6; k <= 6; k++) {
        float d = float(k) * step_px;
        float w = exp(-0.5 * d * d / (chroma_sigma_px * chroma_sigma_px));
        vec2 o = vec2(d / luma_size.x, 0.0);
        acc += w * (cbcr_at(uv + o + vec2(0.0, -vy)) + cbcr_at(uv + o + vec2(0.0, vy)));
        wsum += 2.0 * w;
    }
    return acc / wsum;
}

void fragment() {
    vec2 cpx = UV * chroma_size;
    vec2 lpx = UV * luma_size; // same location in luma pixel coordinates
    uint s = uint(signal_seed);
    int row = int(floor(cpx.y));

    vec2 c = chroma_filtered(UV);

    if (chroma_noise > 0.0) {
        float tn = float(frame) / max(chroma_noise_t_frames, 0.01);
        float xn = lpx.x / max(chroma_noise_x_px, 0.01);
        c += chroma_noise * vec2(
            vhs_vnoise(vhs_pcg(s + 505u), xn, row, tn),
            vhs_vnoise(vhs_pcg(s + 606u), xn, row, tn));
    }

    float d = vhs_dropout(vhs_pcg(s + 202u), lpx, frame, luma_size, dropout_rate, dropout_max_len_px, dropout_speed, dropout_count);
    c = mix(c, vec2(0.0), d); // colour is lost inside a dropout

    vec2 csig = vec2(VHS_C_MID) + VHS_C_RANGE * c;
    vec2 dn = vec2(
        vhs_rand(vhs_pcg(s + 707u), int(cpx.x), row, frame),
        vhs_rand(vhs_pcg(s + 808u), int(cpx.x), row, frame)) - vec2(0.5);
    dn *= dither;
    csig = vec2(vhs_quant(csig.x, chroma_levels, dn.x), vhs_quant(csig.y, chroma_levels, dn.y));
    COLOR = vec4(csig, 0.0, 1.0);
}
