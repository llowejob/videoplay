class_name VHSTestContent
extends Node2D
## Procedural 320x240 signal test scene (spec section 2.4). No assets: everything is drawn in code
## so the scene is deterministic. Layout (y, px):
##    0- 40  hard black/white bars | saturated red, green, blue, cyan
##   40- 60  fine stripes: V 1px, H 1px, V 2px, 1px checker
##   60- 72  multiburst chirp (horizontal frequency sweep)
##   72- 82  high-frequency barcode
##   82-100  grey ramp / hue ramp (gradual transitions)
##  100-136  small readable text
##  136-196  moving objects
##  196-240  fast horizontally panning "wall" (burst camera moves)
## Whole-frame: controllable bright flash and a slow bright<->dark exposure cycle.

const W := 320.0
const H := 240.0

## 0..1 full-screen white flash (decays automatically if auto_decay_flash).
var flash: float = 0.0
var auto_decay_flash := true
## Slow bright/dark cycling (gradual scene transitions).
var fade_cycle := true
## Freeze all animation (static frame, used by deterministic tests).
var frozen := false
## Smooth low-frequency content only (used for the round-trip PSNR baseline).
var simple_mode := false

var _frame := 0
var _cam_x := 0.0
var _pattern_mat: ShaderMaterial
var _pattern_rects: Array[ColorRect] = []

const _PATTERN_CODE := """
shader_type canvas_item;
uniform int mode = 0;
void fragment() {
    float x = UV.x * 320.0;
    vec3 c = vec3(0.0);
    if (mode == 0) {
        float ph = 6.2831853 * (0.02 * x + 0.24 * x * x / 320.0);
        c = vec3(0.5 + 0.5 * sin(ph));
    } else if (mode == 1) {
        float v = step(0.5, fract(sin(floor(x) * 12.9898) * 43758.5453));
        c = vec3(v);
    } else if (mode == 2) {
        c = vec3(UV.x);
    } else {
        vec3 k = vec3(1.0, 2.0 / 3.0, 1.0 / 3.0);
        vec3 p = abs(fract(vec3(UV.x) + k) * 6.0 - 3.0);
        c = clamp(p - 1.0, 0.0, 1.0);
    }
    COLOR = vec4(c, 1.0);
}
"""


func _ready() -> void:
    var shader := Shader.new()
    shader.code = _PATTERN_CODE
    var specs := [[60.0, 12.0, 0], [72.0, 10.0, 1], [82.0, 9.0, 2], [91.0, 9.0, 3]]
    for sp in specs:
        var r := ColorRect.new()
        r.position = Vector2(0.0, sp[0])
        r.size = Vector2(W, sp[1])
        var m := ShaderMaterial.new()
        m.shader = shader
        m.set_shader_parameter("mode", sp[2])
        r.material = m
        add_child(r)
        _pattern_rects.append(r)
    for r in _pattern_rects:
        r.visible = not simple_mode


func trigger_flash() -> void:
    flash = 1.0


func _process(_delta: float) -> void:
    if not frozen:
        _frame += 1
        if auto_decay_flash:
            flash = maxf(flash - 0.07, 0.0)
        # camera: mostly still, with a rapid pan burst every ~3 s
        var t := float(_frame) / 60.0
        var cyc := fmod(t, 3.0)
        var speed := 0.0
        if cyc > 2.4:
            speed = 900.0 * sin((cyc - 2.4) / 0.6 * PI)
        _cam_x += speed / 60.0
    for r in _pattern_rects:
        r.visible = not simple_mode
    queue_redraw()


func _draw() -> void:
    var t := float(_frame) / 60.0
    draw_rect(Rect2(0, 0, W, H), Color(0.22, 0.22, 0.24))
    if simple_mode:
        _draw_simple()
        return

    # 0-40: black/white bars and saturated colour bars
    for i in 8:
        draw_rect(Rect2(i * 20.0, 0, 20, 40), Color.WHITE if i % 2 == 0 else Color.BLACK)
    var cols := [Color(1, 0, 0), Color(0, 1, 0), Color(0, 0, 1), Color(0, 1, 1)]
    for i in 4:
        draw_rect(Rect2(160.0 + i * 40.0, 0, 40, 40), cols[i])

    # 40-60: fine stripes
    draw_rect(Rect2(0, 40, 320, 20), Color.BLACK)
    for x in range(0, 80, 2):
        draw_rect(Rect2(x, 40, 1, 20), Color.WHITE)
    for y in range(40, 60, 2):
        draw_rect(Rect2(80, y, 80, 1), Color.WHITE)
    for x in range(160, 240, 4):
        draw_rect(Rect2(x, 40, 2, 20), Color.WHITE)
    for y in range(40, 60):
        for x in range(240, 320, 2):
            var off := (y + (x - 240) / 2) % 2
            draw_rect(Rect2(x + off, y, 1, 1), Color.WHITE)

    # 100-136: text
    draw_rect(Rect2(0, 100, W, 36), Color.BLACK)
    var font := ThemeDB.fallback_font
    draw_string(font, Vector2(4, 110), "THE QUICK BROWN FOX 0123456789", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color.WHITE)
    draw_string(font, Vector2(4, 121), "small readable text: jumps over", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 0.9, 0.2))
    draw_string(font, Vector2(4, 132), "VHS signal test  frame %d" % _frame, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.4, 1, 1))

    # 136-196: moving objects
    draw_rect(Rect2(0, 136, W, 60), Color(0.08, 0.08, 0.1))
    draw_rect(Rect2(fmod(t * 90.0, W + 40.0) - 20.0, 142, 18, 18), Color.WHITE)
    var bx := 160.0 + 120.0 * sin(t * 2.0)
    var by := 166.0 + 20.0 * absf(sin(t * 3.0))
    draw_circle(Vector2(bx, by), 9.0, Color(1, 0.1, 0.1))
    draw_rect(Rect2(40, 140.0 + 40.0 * (0.5 + 0.5 * sin(t * 1.7)), 12, 12), Color(0.1, 1, 0.2))
    draw_rect(Rect2(W - fmod(t * 140.0, W + 30.0), 176, 24, 6), Color(0.1, 0.4, 1))

    # 196-240: panning wall (camera movement)
    draw_rect(Rect2(0, 196, W, 44), Color(0.35, 0.3, 0.25))
    var step_px := 16.0
    var first := int(floor(_cam_x / step_px)) - 1
    for i in range(first, first + int(W / step_px) + 3):
        var sx := i * step_px - _cam_x
        var dark := (i % 2 == 0)
        draw_rect(Rect2(sx, 196, step_px * 0.5, 44), Color(0.1, 0.1, 0.12) if dark else Color(0.8, 0.8, 0.75))
        if i % 7 == 0:
            draw_rect(Rect2(sx + 3.0, 200, 4, 40), Color(1, 0.2, 0.2))
        if i % 11 == 0:
            draw_rect(Rect2(sx, 206, step_px, 6), Color(0.2, 0.9, 0.3))

    # exposure cycle (gradual dark <-> bright) and flash
    if fade_cycle:
        var exposure := 0.5 + 0.5 * cos(t * TAU / 10.0)  # 10 s period
        exposure = lerpf(0.06, 1.0, exposure)
        draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 1.0 - exposure))
    if flash > 0.0:
        draw_rect(Rect2(0, 0, W, H), Color(1, 1, 1, flash))


func _draw_simple() -> void:
    # Smooth content: hue ramp over a luma ramp plus soft discs. Used as the round-trip baseline.
    for x in range(0, 320, 2):
        var u := float(x) / 320.0
        draw_rect(Rect2(x, 0, 2, 80), Color.from_hsv(u, 0.55, 0.8))
        draw_rect(Rect2(x, 80, 2, 80), Color(u, u, u))
        draw_rect(Rect2(x, 160, 2, 80), Color(0.3 + 0.5 * u, 0.4, 0.8 - 0.5 * u))
    draw_circle(Vector2(100, 120), 30.0, Color(0.9, 0.7, 0.3, 0.5))
    draw_circle(Vector2(220, 60), 24.0, Color(0.3, 0.8, 0.5, 0.5))
