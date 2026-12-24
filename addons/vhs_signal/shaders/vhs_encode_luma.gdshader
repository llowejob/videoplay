shader_type canvas_item;
render_mode blend_disabled;
// ENCODER, pass 1 of 2: luma plane (Y), 320x240, one channel (R) of an RGBA8 target.
// Record-time effects: horizontal bandwidth limit, edge ringing, luma noise,
// dropouts, limited-range mapping, quantisation. See docs/SIGNAL_FORMAT.md.
#include "vhs_common.gdshaderinc"

uniform sampler2D source_tex : filter_linear, repeat_disable;
uniform vec2 luma_size = vec2(320.0, 240.0);
uniform int signal_seed = 1;
uniform int frame = 0;

uniform float luma_sigma_px = 1.2;
uniform float ringing = 0.3;
uniform float ringing_width_px = 2.5;
uniform float luma_noise = 0.025;
uniform float luma_noise_x_px = 3.0;
uniform float luma_noise_t_frames = 3.0;
uniform float luma_levels = 128.0;
uniform float dither = 1.0;
uniform float dropout_rate = 0.35;
uniform int dropout_count = 4;
uniform float dropout_max_len_px = 70.0;
uniform float dropout_speed = 2.5;

float luma_at(vec2 uv) {
    vec3 c = texture(source_tex, uv).rgb;
    return dot(c, vec3(0.299, 0.587, 0.114)); // BT.601
}

// Horizontal gaussian low-pass (13 taps), the bandwidth limit of the luma channel.
float luma_lp(vec2 uv, float sigma) {
    if (sigma < 0.05) {
        return luma_at(uv);
    }
    float step_px = max(1.0, sigma * 0.5);
    float acc = 0.0;
    float wsum = 0.0;
    for (int k = -6; k <= 6; k++) {
        float d = float(k) * step_px;
        float w = exp(-0.5 * d * d / (sigma * sigma));
        acc += w * luma_at(uv + vec2(d / luma_size.x, 0.0));
        wsum += w;
    }
    return acc / wsum;
}

void fragment() {
    vec2 px = UV * luma_size;
    uint s = uint(signal_seed);
    int row = int(floor(px.y));

    float b0 = luma_lp(UV, luma_sigma_px);
    float y = b0;
    if (ringing > 0.0) {
        vec2 w = vec2(ringing_width_px / luma_size.x, 0.0);
        float bm = luma_lp(UV - w, luma_sigma_px);
        float bp = luma_lp(UV + w, luma_sigma_px);
        y = b0 + ringing * (b0 - 0.5 * (bm + bp)); // peaking => over/undershoot at edges
    }

    if (luma_noise > 0.0) {
        y += luma_noise * vhs_vnoise(vhs_pcg(s + 101u), px.x / max(luma_noise_x_px, 0.01), row, float(frame) / max(luma_noise_t_frames, 0.01));
    }

    float d = vhs_dropout(vhs_pcg(s + 202u), px, frame, luma_size, dropout_rate, dropout_max_len_px, dropout_speed, dropout_count);
    if (d > 0.0) {
        float white = 0.93 + 0.07 * vhs_vnoise(vhs_pcg(s + 303u), px.x * 0.5, row, float(frame));
        y = mix(y, white, d);
    }

    float ysig = VHS_Y_MIN + y * VHS_Y_RANGE;
    float dn = (vhs_rand(vhs_pcg(s + 404u), int(px.x), row, frame) - 0.5) * dither;
    ysig = vhs_quant(ysig, luma_levels, dn);
    COLOR = vec4(ysig, 0.0, 0.0, 1.0);
}
