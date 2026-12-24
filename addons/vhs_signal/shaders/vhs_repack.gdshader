shader_type canvas_item;
render_mode blend_disabled;
// Layer 2 repack pass: packs the Y plane (320x240, R) and the C plane (160x120, RG) into ONE
// 80x360 RGBA8 texture so a readback is exactly 115,200 bytes (the signal format v1 payload).
//   rows   0..239 : 4 luma samples per texel   (R,G,B,A) = Y[4i .. 4i+3]
//   rows 240..359 : 2 chroma pairs per texel   (R,G,B,A) = (Cb[2i], Cr[2i], Cb[2i+1], Cr[2i+1])
uniform sampler2D y_plane : filter_nearest, repeat_disable;
uniform sampler2D c_plane : filter_nearest, repeat_disable;

void fragment() {
    ivec2 p = ivec2(FRAGCOORD.xy);
    vec4 o = vec4(0.0);
    if (p.y < 240) {
        int x = p.x * 4;
        o = vec4(
            texelFetch(y_plane, ivec2(x, p.y), 0).r,
            texelFetch(y_plane, ivec2(x + 1, p.y), 0).r,
            texelFetch(y_plane, ivec2(x + 2, p.y), 0).r,
            texelFetch(y_plane, ivec2(x + 3, p.y), 0).r);
    } else {
        int row = p.y - 240;
        int x = p.x * 2;
        vec2 a = texelFetch(c_plane, ivec2(x, row), 0).rg;
        vec2 b = texelFetch(c_plane, ivec2(x + 1, row), 0).rg;
        o = vec4(a, b);
    }
    COLOR = o;
}
