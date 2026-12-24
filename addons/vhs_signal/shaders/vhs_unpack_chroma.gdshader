shader_type canvas_item;
render_mode blend_disabled;
// Playback: inverse of the chroma half of vhs_repack. Output 160x120, (Cb,Cr) in RG.
uniform sampler2D packed : filter_nearest, repeat_disable;

void fragment() {
    ivec2 p = ivec2(FRAGCOORD.xy);
    vec4 t = texelFetch(packed, ivec2(p.x / 2, 240 + p.y), 0);
    int k = p.x - 2 * (p.x / 2);
    vec2 c = t.rg;
    if (k == 1) {
        c = t.ba;
    }
    COLOR = vec4(c, 0.0, 1.0);
}
