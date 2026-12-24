shader_type canvas_item;
render_mode blend_disabled;
// Playback: inverse of the luma half of vhs_repack. Output 320x240, Y in R.
uniform sampler2D packed : filter_nearest, repeat_disable;

void fragment() {
    ivec2 p = ivec2(FRAGCOORD.xy);
    vec4 t = texelFetch(packed, ivec2(p.x / 4, p.y), 0);
    int k = p.x - 4 * (p.x / 4);
    float v = t.r;
    if (k == 1) {
        v = t.g;
    } else if (k == 2) {
        v = t.b;
    } else if (k == 3) {
        v = t.a;
    }
    COLOR = vec4(v, 0.0, 0.0, 1.0);
}
