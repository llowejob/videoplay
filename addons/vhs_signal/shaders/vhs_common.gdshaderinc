// vhs_common.gdshaderinc -- signal format v1 constants + deterministic noise.
// Shared by the encoder and decoder so both use IDENTICAL conventions.
//
// Signal format v1 (see docs/SIGNAL_FORMAT.md):
//   Y  plane 320x240, limited range  : Y'  = (16 + 219*Y) / 255
//   C  plane 160x120, limited range  : Cb' = (128 + 224*Cb) / 255, Cr' likewise, Cb/Cr in [-0.5, 0.5]
//   Colour matrix BT.601, chroma siting: centred (texel centre lies between two luma samples).

const float VHS_Y_MIN = 16.0 / 255.0;
const float VHS_Y_RANGE = 219.0 / 255.0;
const float VHS_C_MID = 128.0 / 255.0;
const float VHS_C_RANGE = 224.0 / 255.0;

// ---------------------------------------------------------------- hashing
// PCG hash on uint: portable and deterministic (no sin()-based hashes).
uint vhs_pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float vhs_rand(uint s, int a, int b, int c) {
    uint h = vhs_pcg(s ^ vhs_pcg(uint(a) + vhs_pcg(uint(b) + vhs_pcg(uint(c)))));
    return float(h >> 8u) / 16777215.0; // 24 bit -> exactly representable, [0,1]
}

// Smooth value noise, range [-1, 1].
//   x   : continuous coordinate in cells (horizontal position, or line index / correlation length)
//   row : integer stream selector (a scanline index or a stream id)
//   t   : continuous time in cells (frame / correlation length)
float vhs_vnoise(uint s, float x, int row, float t) {
    float fx = floor(x);
    float ft = floor(t);
    float ax = x - fx;
    float at = t - ft;
    ax = ax * ax * (3.0 - 2.0 * ax);
    at = at * at * (3.0 - 2.0 * at);
    int ix = int(fx);
    int it = int(ft);
    float a = vhs_rand(s, ix, row, it);
    float b = vhs_rand(s, ix + 1, row, it);
    float c = vhs_rand(s, ix, row, it + 1);
    float d = vhs_rand(s, ix + 1, row, it + 1);
    return mix(mix(a, b, ax), mix(c, d, ax), at) * 2.0 - 1.0;
}

// ---------------------------------------------------------------- dropouts
// Record-time tape damage. Pure function of (seed, pixel, frame) so it is
// reproducible and identical for the luma and chroma encoders.
// px is in LUMA pixel coordinates (centre of the pixel / chroma texel).
float vhs_dropout(uint s, vec2 px, int frame, vec2 lsize, float rate, float max_len, float speed, int count) {
    float m = 0.0;
    if (rate <= 0.0) {
        return 0.0;
    }
    for (int i = 0; i < 8; i++) {
        if (i >= count) {
            break;
        }
        float period = mix(36.0, 150.0, vhs_rand(s, i, 11, 0));
        float off = floor(vhs_rand(s, i, 12, 0) * period);
        float f = float(frame) + off;
        float cycle = floor(f / period);
        float ph = f - cycle * period;
        float dur = mix(2.0, 9.0, vhs_rand(s, i, 13, 0));
        if (ph >= dur) {
            continue;
        }
        int cy = int(cycle);
        if (vhs_rand(s, i, 14, cy) > rate) {
            continue;
        }
        float y0 = vhs_rand(s, i, 15, cy) * lsize.y;
        float y = mod(y0 + ph * speed, lsize.y);
        float ysnap = 2.0 * floor(y * 0.5) + 1.0; // centre of a 2-line pair (covers a chroma line)
        float x0 = vhs_rand(s, i, 16, cy) * lsize.x + ph * speed * 0.5;
        float len = mix(10.0, max(max_len, 11.0), vhs_rand(s, i, 17, cy));
        float dy = abs(px.y - ysnap);
        if (dy < 1.0) {
            float xm = mod(px.x - x0 + lsize.x, lsize.x);
            float edge = smoothstep(0.0, 2.0, xm) * (1.0 - smoothstep(len - 2.0, len, xm));
            m = max(m, edge);
        }
    }
    return m;
}

// ---------------------------------------------------------------- quantiser
float vhs_quant(float v, float levels, float dither_amt) {
    v = clamp(v, 0.0, 1.0);
    if (levels >= 255.5) {
        return v;
    }
    float n = levels - 1.0;
    return clamp(floor(v * n + 0.5 + dither_amt) / n, 0.0, 1.0);
}
