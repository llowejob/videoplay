shader_type canvas_item;
// Debug visualisation of the intermediate signal planes (B1 in the Gate 1 checklist).
// mode 0 = luma plane as grey, mode 1 = chroma plane shown as colour at constant luma.
uniform sampler2D plane_tex : filter_nearest;
uniform int mode = 0;

void fragment() {
    vec4 p = texture(plane_tex, UV);
    if (mode == 0) {
        COLOR = vec4(vec3(p.r), 1.0);
    } else {
        vec2 cc = (p.rg - vec2(128.0 / 255.0)) / (224.0 / 255.0);
        float y = 0.5;
        COLOR = vec4(clamp(vec3(y + 1.402 * cc.y, y - 0.344136 * cc.x - 0.714136 * cc.y, y + 1.772 * cc.x), 0.0, 1.0), 1.0);
    }
}
