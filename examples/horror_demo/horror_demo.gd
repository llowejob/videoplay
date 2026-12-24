extends Node
## 13-second found-footage corridor scene rendered through VHSSignalPipeline.
## A Camera3D lives inside pipeline.capture_viewport and sees this scene's 3D world.
## Deterministic: everything is a function of the frame counter (30 fps).
##   godot --path . --write-movie out.avi --fixed-fps 30 --quit-after 392 res://examples/horror_demo/horror_demo.tscn

const FPS := 30.0
const BLACKOUTS := [Vector2(3.0, 3.6), Vector2(6.0, 6.7), Vector2(8.8, 9.6)]
const LAMP_Z := [-3.0, -9.0, -15.0, -21.0, -27.0]

var _f := 0
var _pipe: VHSSignalPipeline
var _cam: Camera3D
var _profile: VHSProfile
var _lamps: Array[OmniLight3D] = []
var _lamp_mats: Array[StandardMaterial3D] = []
var _figure: Node3D
var _arm_l: MeshInstance3D
var _arm_r: MeshInstance3D
var _head: MeshInstance3D
var _rec_label: Label
var _time_label: Label
var _date_label: Label
var _fade: ColorRect
var _flash_light: OmniLight3D


func _ready() -> void:
    _build_world()

    var layer := CanvasLayer.new()
    add_child(layer)
    _pipe = VHSSignalPipeline.new()
    _profile = VHSProfile.preset(&"camcorder")
    _pipe.profile = _profile
    _pipe.signal_fps = 0.0  # one signal frame per rendered frame (movie is fixed 30 fps)
    _pipe.signal_seed = 1994
    layer.add_child(_pipe)

    _cam = Camera3D.new()
    _cam.fov = 72.0
    _cam.far = 60.0
    _pipe.capture_viewport.add_child(_cam)
    _cam.current = true
    var spot := SpotLight3D.new()  # the camcorder's own light
    spot.light_energy = 4.0
    spot.spot_range = 16.0
    spot.spot_angle = 38.0
    spot.light_color = Color(1.0, 0.95, 0.85)
    _cam.add_child(spot)

    _build_osd()

    _fade = ColorRect.new()
    _fade.color = Color.BLACK
    _fade.set_anchors_preset(Control.PRESET_FULL_RECT)
    _fade.modulate.a = 0.0
    var top := CanvasLayer.new()
    top.layer = 10
    add_child(top)
    top.add_child(_fade)


func _mat(c: Color, rough := 0.9, emit := 0.0) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color = c
    m.roughness = rough
    if emit > 0.0:
        m.emission_enabled = true
        m.emission = c
        m.emission_energy_multiplier = emit
    return m


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = size
    mi.mesh = bm
    mi.material_override = mat
    mi.position = pos
    parent.add_child(mi)
    return mi


func _build_world() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.005, 0.006, 0.006)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.25, 0.3, 0.28)
    env.ambient_light_energy = 0.05
    env.fog_enabled = true
    env.fog_light_color = Color(0.05, 0.07, 0.065)
    env.fog_density = 0.045
    var we := WorldEnvironment.new()
    we.environment = env
    add_child(we)

    var world := Node3D.new()
    add_child(world)
    var wall := _mat(Color(0.42, 0.44, 0.40))
    var floor_m := _mat(Color(0.22, 0.2, 0.18), 0.6)
    var dark := _mat(Color(0.05, 0.04, 0.035))
    _box(world, Vector3(3.0, 0.1, 36.0), Vector3(0, -0.05, -16.0), floor_m)
    _box(world, Vector3(3.0, 0.1, 36.0), Vector3(0, 2.85, -16.0), wall)
    _box(world, Vector3(0.1, 2.9, 36.0), Vector3(-1.55, 1.4, -16.0), wall)
    _box(world, Vector3(0.1, 2.9, 36.0), Vector3(1.55, 1.4, -16.0), wall)
    _box(world, Vector3(3.2, 2.9, 0.1), Vector3(0, 1.4, -33.5), wall)
    for i in 6:
        var z := -2.0 - 6.0 * i
        _box(world, Vector3(0.3, 2.85, 0.3), Vector3(-1.4, 1.4, z), wall)
        _box(world, Vector3(0.3, 2.85, 0.3), Vector3(1.4, 1.4, z), wall)
    for z in [-6.0, -12.0, -20.0, -26.0]:
        _box(world, Vector3(0.06, 2.1, 0.95), Vector3(-1.5, 1.05, z - 1.5), dark)
        _box(world, Vector3(0.06, 2.1, 0.95), Vector3(1.5, 1.05, z + 1.5), dark)

    for z in LAMP_Z:
        var light := OmniLight3D.new()
        light.position = Vector3(0, 2.6, z)
        light.omni_range = 8.0
        light.light_color = Color(1.0, 0.93, 0.75)
        world.add_child(light)
        _lamps.append(light)
        var lm := _mat(Color(1.0, 0.93, 0.75), 0.5, 3.0)
        _box(world, Vector3(0.6, 0.06, 0.25), Vector3(0, 2.8, z), lm)
        _lamp_mats.append(lm)

    _flash_light = OmniLight3D.new()
    _flash_light.omni_range = 12.0
    _flash_light.light_energy = 0.0
    world.add_child(_flash_light)

    _figure = _build_figure()
    world.add_child(_figure)


func _build_figure() -> Node3D:
    var fig := Node3D.new()
    var black := _mat(Color(0.015, 0.015, 0.018), 0.8)
    var pale := _mat(Color(0.82, 0.80, 0.74), 0.7, 0.12)
    _box(fig, Vector3(0.20, 0.85, 0.20), Vector3(-0.13, 0.43, 0), black)
    _box(fig, Vector3(0.20, 0.85, 0.20), Vector3(0.13, 0.43, 0), black)
    _box(fig, Vector3(0.52, 0.85, 0.26), Vector3(0, 1.25, 0), black)
    _arm_l = _box(fig, Vector3(0.10, 1.05, 0.10), Vector3(-0.34, 1.1, 0), black)
    _arm_r = _box(fig, Vector3(0.10, 1.05, 0.10), Vector3(0.34, 1.1, 0), black)
    _head = MeshInstance3D.new()
    var sm := SphereMesh.new()
    sm.radius = 0.14
    sm.height = 0.40
    _head.mesh = sm
    _head.material_override = pale
    _head.position = Vector3(0, 1.88, 0)
    fig.add_child(_head)
    for sx in [-1.0, 1.0]:
        var eye := MeshInstance3D.new()
        var es := SphereMesh.new()
        es.radius = 0.03
        es.height = 0.07
        eye.mesh = es
        eye.material_override = black
        eye.position = Vector3(0.055 * sx, 0.04, 0.12)
        _head.add_child(eye)
    return fig


func _build_osd() -> void:
    var osd := Control.new()
    osd.size = Vector2(320, 240)
    _pipe.capture_viewport.add_child(osd)  # drawn into the 320x240 capture, so it is encoded like the picture
    _rec_label = _osd_label(osd, Vector2(10, 8))
    _time_label = _osd_label(osd, Vector2(10, 22))
    _date_label = _osd_label(osd, Vector2(10, 218))
    _date_label.text = "JAN 14 1997   11:42 PM"


func _osd_label(parent: Control, pos: Vector2) -> Label:
    var l := Label.new()
    l.position = pos
    l.add_theme_font_size_override("font_size", 11)
    l.add_theme_color_override("font_color", Color(1, 1, 1))
    l.add_theme_color_override("font_outline_color", Color(0, 0, 0))
    l.add_theme_constant_override("outline_size", 3)
    parent.add_child(l)
    return l


func _in_blackout(t: float) -> bool:
    for w in BLACKOUTS:
        if t >= w.x and t < w.y:
            return true
    return false


func _lamp_energy(i: int, t: float) -> float:
    if _in_blackout(t):
        return 0.0
    for w in BLACKOUTS:  # stutter just before each blackout
        if t >= w.x - 0.8 and t < w.x:
            return 1.8 if sin(t * 47.0 + float(i) * 2.3) > -0.1 else 0.0
    return 1.8 * (0.92 + 0.08 * sin(t * 53.0 + float(i) * 1.7) * sin(t * 7.0 + float(i)))


func _figure_z(t: float) -> float:
    if t >= 11.9:
        return -13.5
    if t >= 11.4:
        return -14.1
    if t >= 9.2:
        return -15.2
    if t >= 6.35:
        return -16.5
    if t >= 3.3:
        return -22.0
    return -27.0


func _process(_delta: float) -> void:
    _f += 1
    var t := float(_f) / FPS

    # ---- camera: walk, bob, handheld shake that grows with dread
    var danger := clampf(t / 12.0, 0.0, 1.0)
    var walk := minf(t, 8.67)
    var shake := 0.004 + 0.012 * danger + (0.03 if t >= 11.4 else 0.0)
    _cam.position = Vector3(
        0.05 * sin(t * 1.1) + shake * sin(t * 23.0),
        1.55 + 0.035 * sin(t * TAU * 1.8) * (1.0 if t < 8.67 else 0.2) + shake * sin(t * 31.0),
        -1.5 * walk)
    _cam.rotation = Vector3(
        -0.02 + 0.015 * sin(t * 0.9) + shake * 0.8 * sin(t * 19.0),
        0.04 * sin(t * 0.6) + shake * 0.8 * sin(t * 17.0),
        0.02 * sin(t * 1.3) + shake * sin(t * 13.0))

    # ---- lights
    var blackout := _in_blackout(t)
    for i in _lamps.size():
        var e := _lamp_energy(i, t)
        _lamps[i].light_energy = e
        _lamp_mats[i].emission_energy_multiplier = e * 1.6
    _flash_light.position = _cam.position + Vector3(0, 0.3, -0.5)
    _flash_light.light_energy = 6.0 if (t >= 11.4 and t < 11.5) else 0.0

    # ---- figure
    _figure.position = Vector3(0.05 * sin(t * 0.4), 0.0, _figure_z(t))
    _arm_l.rotation.z = 0.06 + 0.05 * sin(t * 1.3)
    _arm_r.rotation.z = -0.06 - 0.05 * sin(t * 1.1 + 1.0)
    _head.rotation.z = 0.18 * sin(t * 0.7)
    _head.rotation.x = 0.12 * sin(t * 0.5 + 1.0)

    # ---- OSD
    _rec_label.text = "● REC" if int(t) % 2 == 0 else "   REC"
    _rec_label.add_theme_color_override("font_color", Color(1, 0.2, 0.2))
    _time_label.text = "SP  0:00:%02d" % int(t)

    # ---- signal degradation follows the scene (profile is pushed every signal tick)
    var p := _profile
    p.tracking_rate = lerpf(0.12, 0.65, danger)
    p.luma_noise = lerpf(0.02, 0.045, danger)
    p.dropout_rate = lerpf(0.12, 0.7, danger)
    p.hue_drift_deg = lerpf(3.0, 12.0, danger)
    p.timebase_jitter_px = lerpf(0.8, 1.8, danger)
    p.headswitch_lines = 4.0
    p.headswitch_shift_px = 6.0
    p.headswitch_noise = 0.25
    p.tracking_amount_px = 14.0
    p.tracking_snow = 0.35
    p.dropout_count = 4
    p.chroma_noise = 0.03
    if blackout:
        p.luma_noise = 0.075
        p.timebase_jitter_px = 2.6
        p.chroma_noise = 0.06
    if t >= 11.4 and t < 11.5:  # camera flash: blown-out highlights
        p.luma_gain = 1.3
        p.clip_amount = 1.0
    else:
        p.luma_gain = 1.0
        p.clip_amount = 0.5
    if t >= 12.2:  # tape dies
        p.tracking_rate = 1.0
        p.tracking_amount_px = 42.0
        p.tracking_snow = 0.8
        p.headswitch_lines = 14.0
        p.headswitch_shift_px = 32.0
        p.headswitch_noise = 0.6
        p.dropout_rate = 1.0
        p.dropout_count = 8
        p.luma_noise = 0.1
        p.chroma_noise = 0.1
        p.timebase_jitter_px = 4.0
    _fade.modulate.a = clampf((t - 12.7) / 0.25, 0.0, 1.0)
