shader_type canvas_item;
render_mode blend_disabled;
// DECODER: reconstructs RGB ONLY from the Y and C planes (never touches the source).
// Playback-time effects: time-base jitter, tracking band, head-switching, chroma
// delay, colour drift, interference, clipping/distortion. See docs/ARCHITECTURE.md.
#include "vhs_common.gdshaderinc"

uniform sampler2D y_plane : filter_linear, repeat_disable;
uniform sampler2D c_plane : filter_linear, repeat_disable;
uniform vec2 luma_size = vec2(320.0, 240.0);
uniform int signal_seed = 1;
uniform int frame = 0;

uniform float timebase_jitter_px = 1.2;
uniform float timebase_line_noise_px = 0.35;
uniform float timebase_y_corr_lines = 6.0;
uniform float timebase_t_corr_frames = 5.0;
uniform float tracking_amount_px = 14.0;
uniform float tracking_height_lines = 18.0;
uniform float tracking_speed = 0.8;
uniform float tracking_rate = 0.5;
uniform float tracking_snow = 0.35;
uniform float headswitch_lines = 6.0;
uniform float headswitch_shift_px = 10.0;
uniform float headswitch_noise = 0.25;
uniform float chroma_delay_px = 1.5;
uniform float chroma_jitter_px = 0.6;
uniform float hue_drift_deg = 6.0;
uniform float sat_drift = 0.12;
uniform float color_drift_t_frames = 90.0;
uniform float saturation = 0.9;
uniform float luma_gain = 1.0;
uniform float clip_amount = 0.5;
uniform float clip_knee = 0.85;
uniform float black_crush = 0.02;
uniform float distortion = 0.1;
uniform float interference_amount = 0.04;
uniform float interference_freq = 0.11;
// Set by the pipeline (not part of VHSProfile): 0 = picture, 1 = blue no-signal screen with snow.
uniform float blank = 0.0;

void fragment() {
    vec2 uv = UV;
    float lines = luma_size.y;
    float line = floor(uv.y * lines);
    int iline = int(line);
    uint s = vhs_pcg(uint(signal_seed) + 7u);
    float t = float(frame);

    // ---- time base: line-correlated, temporally coherent horizontal displacement (px)
    float sh = timebase_jitter_px * vhs_vnoise(s, line / max(timebase_y_corr_lines, 0.01), 0, t / max(timebase_t_corr_frames, 0.01));
    sh += timebase_line_noise_px * vhs_vnoise(vhs_pcg(s + 1u), 0.0, iline, t / 2.0);

    // ---- tracking error: a band that wanders vertically, comes and goes slowly
    float env = smoothstep(1.0 - tracking_rate, 1.0 - tracking_rate + 0.25, 0.5 + 0.5 * vhs_vnoise(vhs_pcg(s + 2u), 0.0, 3, t / 60.0));
    float band_c = mod(t * tracking_speed + 240.0 * vhs_rand(s, 1, 2, 3), lines);
    float bd = abs(line - band_c);
    bd = min(bd, lines - bd);
    float bm = 1.0 - smoothstep(0.0, max(tracking_height_lines * 0.5, 0.5), bd);
    float bdir = vhs_rand(s, 4, 5, int(floor((t * tracking_speed + 240.0 * vhs_rand(s, 1, 2, 3)) / lines))) > 0.5 ? 1.0 : -1.0;
    float wob = 0.5 + 0.5 * vhs_vnoise(vhs_pcg(s + 3u), line / 3.0, 1, t / 3.0);
    sh += env * bm * tracking_amount_px * bdir * wob;
    float track = env * bm;

    // ---- head switching noise at the bottom of the frame
    float hs = clamp((line - (lines - headswitch_lines)) / max(headswitch_lines, 0.01), 0.0, 1.0);
    if (headswitch_lines < 0.5) {
        hs = 0.0;
    }
    sh += headswitch_shift_px * hs * hs * (0.6 + 0.4 * vhs_vnoise(vhs_pcg(s + 4u), 0.0, iline, t));

    // ---- reconstruct Y and C from the planes
    float ys = texture(y_plane, vec2(uv.x + sh / luma_size.x, uv.y)).r;
    float cj = chroma_jitter_px * vhs_vnoise(vhs_pcg(s + 5u), line / 4.0, 2, t / 4.0);
    vec2 cs = texture(c_plane, vec2(uv.x + (sh + chroma_delay_px + cj) / luma_size.x, uv.y)).rg;

    float y = (ys - VHS_Y_MIN) / VHS_Y_RANGE;
    vec2 cc = (cs - vec2(VHS_C_MID)) / VHS_C_RANGE; // Cb, Cr centred

    // ---- noise inside the tracking band / head-switch zone (replaces picture)
    float xpx = uv.x * luma_size.x;
    float snow = vhs_vnoise(vhs_pcg(s + 6u), xpx / 1.5, iline, t / 1.5) * 0.5 + 0.5;
    y = mix(y, snow, clamp(track * tracking_snow + hs * headswitch_noise, 0.0, 1.0));

    // ---- colour instability: slow hue/saturation wander, lower frequency than the noise
    float dt = t / max(color_drift_t_frames, 0.01);
    float hue = radians(hue_drift_deg) * vhs_vnoise(vhs_pcg(s + 7u), line / 40.0, 4, dt);
    float satg = saturation * (1.0 + sat_drift * vhs_vnoise(vhs_pcg(s + 8u), line / 60.0, 5, dt * 0.8));
    satg *= 1.0 - 0.7 * track;
    satg *= 1.0 - 0.85 * hs;
    float ch = cos(hue);
    float sn = sin(hue);
    cc = satg * vec2(ch * cc.x - sn * cc.y, sn * cc.x + ch * cc.y);

    // ---- interference (slow diagonal beat pattern)
    if (interference_amount > 0.0) {
        float amp = interference_amount * (0.5 + 0.5 * vhs_vnoise(vhs_pcg(s + 9u), 0.0, 6, t / 45.0));
        y += amp * 0.5 * sin(6.2831853 * (xpx * interference_freq + line * 0.37 + t * 0.11));
    }

    // ---- clipping and distortion on the luma signal
    y *= luma_gain;
    if (black_crush > 0.0) {
        y = max(y - black_crush, 0.0) / (1.0 - black_crush);
    }
    if (clip_amount > 0.0) {
        float k = clamp(clip_knee, 0.05, 0.99);
        float soft = y > k ? k + (1.0 - k) * tanh((y - k) / (1.0 - k)) : y;
        y = mix(y, soft, clip_amount);
    }
    if (distortion > 0.0) {
        float yc = clamp(y, 0.0, 1.0);
        y = mix(y, yc * yc * (3.0 - 2.0 * yc), distortion);
    }

    // ---- YCbCr -> RGB (BT.601, same coefficients as the encoder)
    vec3 rgb = vec3(
        y + 1.402 * cc.y,
        y - 0.344136 * cc.x - 0.714136 * cc.y,
        y + 1.772 * cc.x);
    if (blank > 0.0) {
        float sn = vhs_vnoise(vhs_pcg(s + 11u), xpx / 1.5, iline, t) * 0.5 + 0.5;
        vec3 blue = vec3(0.02, 0.05, 0.35) + vec3(0.12 * sn);
        rgb = mix(rgb, blue, blank);
    }
    COLOR = vec4(clamp(rgb, 0.0, 1.0), 1.0);
}
