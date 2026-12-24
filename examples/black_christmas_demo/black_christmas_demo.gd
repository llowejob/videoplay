extends Node
## "Black Christmas" variant of the Christmas demo: same room, same two shots, same camera moves,
## but cold moonlight, a dying fire, a failing tree and a teddy bear that turns between the shots.
## Deterministic (function of the frame counter).
##   godot --path . --write-movie out.avi --fixed-fps 30 --quit-after 380 res://examples/black_christmas_demo/black_christmas_demo.tscn

const FPS := 30.0
const CUT_T := 6.2
const CUT_END := 6.55
const TREE_POS := Vector3(-0.9, 0.0, -1.2)

var _f := 0
var _pipe: VHSSignalPipeline
var _cam: Camera3D
var _profile: VHSProfile
var _rng := RandomNumberGenerator.new()
var _tree_lights: Array[Dictionary] = []   # {mat, group}
var _tree_omnis: Array[OmniLight3D] = []
var _flames: Array[MeshInstance3D] = []
var _fire_light: OmniLight3D
var _bear: Node3D
var _star_mat: StandardMaterial3D
var _rec_label: Label
var _date_label: Label
var _fade: ColorRect


func _ready() -> void:
    _rng.seed = 1225
    _build_room()
    _build_tree()
    _build_presents()
    _build_fireplace()
    _build_extras()

    var layer := CanvasLayer.new()
    add_child(layer)
    _pipe = VHSSignalPipeline.new()
    _profile = VHSProfile.preset(&"sp")
    _pipe.profile = _profile
    _pipe.signal_fps = 0.0
    _pipe.signal_seed = 1225
    layer.add_child(_pipe)

    _cam = Camera3D.new()
    _cam.fov = 68.0
    _cam.far = 40.0
    _pipe.capture_viewport.add_child(_cam)
    _cam.current = true

    var osd := Control.new()
    osd.size = Vector2(320, 240)
    _pipe.capture_viewport.add_child(osd)
    _rec_label = _osd_label(osd, Vector2(10, 8))
    _date_label = _osd_label(osd, Vector2(10, 218))
    _date_label.text = "DEC 24 1996   11:48 PM"

    _fade = ColorRect.new()
    _fade.color = Color.BLACK
    _fade.set_anchors_preset(Control.PRESET_FULL_RECT)
    _fade.modulate.a = 0.0
    var top := CanvasLayer.new()
    top.layer = 10
    add_child(top)
    top.add_child(_fade)


# ------------------------------------------------------------------ builders
func _osd_label(parent: Control, pos: Vector2) -> Label:
    var l := Label.new()
    l.position = pos
    l.add_theme_font_size_override("font_size", 11)
    l.add_theme_color_override("font_color", Color(1, 1, 1))
    l.add_theme_color_override("font_outline_color", Color(0, 0, 0))
    l.add_theme_constant_override("outline_size", 3)
    parent.add_child(l)
    return l


func _mat(c: Color, rough := 0.85, emit := 0.0) -> StandardMaterial3D:
    var m := StandardMaterial3D.new()
    m.albedo_color = c
    m.roughness = rough
    if emit > 0.0:
        m.emission_enabled = true
        m.emission = c
        m.emission_energy_multiplier = emit
    return m


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material, yaw_deg := 0.0) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = size
    mi.mesh = bm
    mi.material_override = mat
    mi.position = pos
    mi.rotation_degrees.y = yaw_deg
    parent.add_child(mi)
    return mi


func _sphere(parent: Node, radius: float, pos: Vector3, mat: Material, squash := 1.0) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var sm := SphereMesh.new()
    sm.radius = radius
    sm.height = radius * 2.0 * squash
    sm.radial_segments = 12
    sm.rings = 6
    mi.mesh = sm
    mi.material_override = mat
    mi.position = pos
    parent.add_child(mi)
    return mi


func _cyl(parent: Node, r_top: float, r_bot: float, h: float, pos: Vector3, mat: Material) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var cm := CylinderMesh.new()
    cm.top_radius = r_top
    cm.bottom_radius = r_bot
    cm.height = h
    cm.radial_segments = 16
    cm.rings = 1
    mi.mesh = cm
    mi.material_override = mat
    mi.position = pos
    parent.add_child(mi)
    return mi


func _build_room() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.01, 0.015, 0.03)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.35, 0.45, 0.75)
    env.ambient_light_energy = 0.04
    env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    env.glow_enabled = true
    env.glow_intensity = 1.0
    env.glow_bloom = 0.12
    env.volumetric_fog_enabled = true
    env.volumetric_fog_density = 0.05
    env.volumetric_fog_albedo = Color(0.55, 0.65, 0.9)
    env.volumetric_fog_length = 12.0
    var we := WorldEnvironment.new()
    we.environment = env
    add_child(we)

    var room := Node3D.new()
    add_child(room)
    var cream := _mat(Color(0.86, 0.78, 0.62))
    var white := _mat(Color(0.92, 0.9, 0.86))
    # floor planks (varied browns)
    for i in 18:
        var shade := 0.34 + 0.05 * _rng.randf()
        _box(room, Vector3(0.279, 0.05, 4.5), Vector3(-2.5 + 0.14 + 0.28 * i, -0.025, 0.0), _mat(Color(shade, shade * 0.66, shade * 0.4), 0.5))
    _box(room, Vector3(5.2, 0.1, 4.5), Vector3(0, 2.65, 0), white)               # ceiling
    _box(room, Vector3(5.2, 2.7, 0.1), Vector3(0, 1.3, -2.2), cream)             # back wall
    _box(room, Vector3(5.2, 2.7, 0.1), Vector3(0, 1.3, 2.3), cream)              # front wall (behind camera)
    _box(room, Vector3(0.1, 2.7, 4.5), Vector3(-2.55, 1.3, 0), cream)            # left wall
    # right wall with a window opening (z -1.1 .. 0.1, y 0.9 .. 2.0) so the sun can enter
    _box(room, Vector3(0.1, 0.9, 4.5), Vector3(2.55, 0.45, 0), cream)
    _box(room, Vector3(0.1, 0.7, 4.5), Vector3(2.55, 2.35, 0), cream)
    _box(room, Vector3(0.1, 1.1, 1.1), Vector3(2.55, 1.45, -1.65), cream)
    _box(room, Vector3(0.1, 1.1, 2.2), Vector3(2.55, 1.45, 1.1), cream)
    # window frame + bright sky/snow outside
    var frame := _mat(Color(0.95, 0.93, 0.9))
    _box(room, Vector3(0.12, 0.05, 1.2), Vector3(2.5, 0.92, -0.5), frame)
    _box(room, Vector3(0.12, 0.05, 1.2), Vector3(2.5, 1.98, -0.5), frame)
    _box(room, Vector3(0.12, 1.1, 0.05), Vector3(2.5, 1.45, -0.5), frame)
    _box(room, Vector3(3.0, 3.0, 5.0), Vector3(4.6, 1.3, -0.5), _mat(Color(0.12, 0.2, 0.45), 1.0, 1.1))
    # curtains
    var curtain := _mat(Color(0.62, 0.1, 0.12))
    _box(room, Vector3(0.12, 1.9, 0.4), Vector3(2.45, 1.5, -1.3), curtain)
    _box(room, Vector3(0.12, 1.9, 0.4), Vector3(2.45, 1.5, 0.3), curtain)
    # baseboards, rug
    for z in [-2.13, 2.23]:
        _box(room, Vector3(5.0, 0.12, 0.04), Vector3(0, 0.06, z), white)
    _box(room, Vector3(2.8, 0.02, 2.1), Vector3(-0.7, 0.01, -0.6), _mat(Color(0.4, 0.05, 0.07), 1.0))
    _box(room, Vector3(2.5, 0.025, 1.8), Vector3(-0.7, 0.012, -0.6), _mat(Color(0.5, 0.08, 0.1), 1.0))

    # sunlight through the window (volumetric fog turns it into a visible beam)
    var sun := DirectionalLight3D.new()
    sun.light_color = Color(0.5, 0.62, 1.0)
    sun.light_energy = 0.85
    sun.shadow_enabled = true
    sun.directional_shadow_max_distance = 12.0
    sun.light_volumetric_fog_energy = 1.8
    add_child(sun)
    sun.look_at_from_position(Vector3(6.0, 3.2, -0.5), Vector3(0.0, 0.0, -0.5), Vector3.UP)


func _build_tree() -> void:
    var tree := Node3D.new()
    tree.position = TREE_POS
    add_child(tree)
    var green := _mat(Color(0.05, 0.28, 0.1), 0.95)
    _cyl(tree, 0.07, 0.09, 0.4, Vector3(0, 0.2, 0), _mat(Color(0.25, 0.14, 0.07)))
    var tiers := [[0.85, 0.8, 0.3], [0.65, 0.7, 0.85], [0.48, 0.6, 1.35], [0.3, 0.55, 1.75]]
    for t in tiers:
        _cyl(tree, 0.0, t[0], t[1], Vector3(0, t[2] + t[1] * 0.5, 0), green)
    _cyl(tree, 0.95, 0.95, 0.04, Vector3(0, 0.02, 0), _mat(Color(0.95, 0.95, 0.95), 0.9))  # tree skirt

    var star := _mat(Color(1.0, 0.85, 0.3), 0.4, 3.0)
    _star_mat = star
    _sphere(tree, 0.09, Vector3(0, 2.36, 0), star)

    var orn_cols := [Color(0.85, 0.05, 0.08), Color(0.95, 0.75, 0.2), Color(0.15, 0.25, 0.8), Color(0.85, 0.85, 0.9)]
    var light_cols := [Color(1.0, 0.1, 0.1), Color(0.2, 1.0, 0.2), Color(0.25, 0.4, 1.0), Color(1.0, 0.8, 0.2)]
    var group_mats: Array[StandardMaterial3D] = []
    for c in light_cols:
        group_mats.append(_mat(c, 0.3, 2.0))
    for i in 70:
        var t = tiers[_rng.randi() % tiers.size()]
        var u := _rng.randf_range(0.12, 0.85)
        var ang := _rng.randf() * TAU
        var rad: float = t[0] * (1.0 - u) + 0.03
        var pos := Vector3(cos(ang) * rad, t[2] + u * t[1], sin(ang) * rad)
        if i < 28:
            _sphere(tree, 0.05, pos, _mat(orn_cols[i % 4], 0.25, 0.0))
        else:
            var g := i % 4
            _sphere(tree, 0.022, pos, group_mats[g])
            _tree_lights.append({"mat": group_mats[g], "group": g})
    for i in 3:
        var o := OmniLight3D.new()
        o.position = Vector3(0.0, 0.9 + 0.5 * i, 0.5)
        o.omni_range = 2.2
        o.light_color = light_cols[i]
        o.light_energy = 0.6
        tree.add_child(o)
        _tree_omnis.append(o)


func _build_presents() -> void:
    var root := Node3D.new()
    root.position = TREE_POS
    add_child(root)
    var specs := [
        [Vector3(0.5, 0.4, 0.45), Vector2(0.55, -0.05), 20.0, Color(0.8, 0.05, 0.08), Color(0.95, 0.8, 0.25)],
        [Vector3(0.35, 0.28, 0.35), Vector2(0.85, 0.3), -15.0, Color(0.05, 0.45, 0.15), Color(0.85, 0.1, 0.1)],
        [Vector3(0.4, 0.25, 0.3), Vector2(0.35, 0.65), 35.0, Color(0.15, 0.25, 0.8), Color(0.85, 0.85, 0.9)],
        [Vector3(0.3, 0.3, 0.3), Vector2(-0.1, 0.7), 0.0, Color(0.9, 0.72, 0.2), Color(0.8, 0.05, 0.08)],
        [Vector3(0.55, 0.22, 0.4), Vector2(-0.65, 0.5), -25.0, Color(0.92, 0.9, 0.86), Color(0.05, 0.45, 0.15)],
        [Vector3(0.22, 0.22, 0.22), Vector2(-0.85, 0.05), 40.0, Color(0.8, 0.05, 0.08), Color(0.92, 0.92, 0.92)],
        [Vector3(0.4, 0.35, 0.4), Vector2(0.7, -0.55), -30.0, Color(0.45, 0.15, 0.6), Color(0.95, 0.8, 0.25)],
        [Vector3(0.3, 0.5, 0.3), Vector2(-0.6, -0.5), 10.0, Color(0.05, 0.45, 0.15), Color(0.8, 0.05, 0.08)],
    ]
    for s in specs:
        var size: Vector3 = s[0]
        var off: Vector2 = s[1]
        var g := Node3D.new()
        g.position = Vector3(off.x, size.y * 0.5 + 0.04, off.y)
        g.rotation_degrees.y = s[2]
        root.add_child(g)
        var paper := _mat(s[3], 0.35)
        var ribbon := _mat(s[4], 0.3)
        _box(g, size, Vector3.ZERO, paper)
        _box(g, Vector3(size.x + 0.01, size.y + 0.01, 0.05), Vector3.ZERO, ribbon)
        _box(g, Vector3(0.05, size.y + 0.012, size.z + 0.01), Vector3.ZERO, ribbon)
        _sphere(g, 0.065, Vector3(0, size.y * 0.5 + 0.03, 0), ribbon, 0.7)


func _build_fireplace() -> void:
    var fp := Node3D.new()
    fp.position = Vector3(1.3, 0.0, -2.0)
    add_child(fp)
    var brick := _mat(Color(0.45, 0.2, 0.15), 0.95)
    _box(fp, Vector3(0.3, 1.2, 0.35), Vector3(-0.5, 0.6, 0.0), brick)
    _box(fp, Vector3(0.3, 1.2, 0.35), Vector3(0.5, 0.6, 0.0), brick)
    _box(fp, Vector3(1.3, 0.2, 0.35), Vector3(0, 1.1, 0.0), brick)
    _box(fp, Vector3(0.7, 1.0, 0.1), Vector3(0, 0.5, -0.12), _mat(Color(0.03, 0.02, 0.02)))
    _box(fp, Vector3(1.2, 1.5, 0.25), Vector3(0, 1.95, -0.05), brick)
    _box(fp, Vector3(1.5, 0.08, 0.45), Vector3(0, 1.24, 0.05), _mat(Color(0.35, 0.2, 0.1), 0.6))   # mantle
    var flame_mat := _mat(Color(1.0, 0.28, 0.04), 0.5, 2.2)
    for i in 3:
        var f := _cyl(fp, 0.0, 0.12 - 0.02 * i, 0.4, Vector3(-0.18 + 0.18 * i, 0.3, 0.02), flame_mat)
        _flames.append(f)
    _box(fp, Vector3(0.5, 0.06, 0.1), Vector3(0, 0.05, 0.02), _mat(Color(0.2, 0.1, 0.05)))  # log
    _fire_light = OmniLight3D.new()
    _fire_light.position = Vector3(0, 0.5, 0.5)
    _fire_light.omni_range = 4.5
    _fire_light.light_color = Color(1.0, 0.4, 0.12)
    fp.add_child(_fire_light)
    # stockings and garland on the mantle
    var cols := [Color(0.8, 0.05, 0.08), Color(0.05, 0.45, 0.15), Color(0.8, 0.05, 0.08), Color(0.05, 0.45, 0.15)]
    for i in 4:
        var sx := -0.5 + 0.33 * i
        _box(fp, Vector3(0.12, 0.3, 0.06), Vector3(sx, 1.05, 0.3), _mat(cols[i], 0.7))
        _box(fp, Vector3(0.16, 0.08, 0.06), Vector3(sx + 0.03, 0.9, 0.3), _mat(cols[i], 0.7))
        _box(fp, Vector3(0.15, 0.06, 0.08), Vector3(sx, 1.2, 0.3), _mat(Color(0.95, 0.95, 0.95), 0.9))
    _box(fp, Vector3(1.4, 0.06, 0.1), Vector3(0, 1.31, 0.05), _mat(Color(0.05, 0.3, 0.1), 0.9))
    for i in 7:
        _sphere(fp, 0.03, Vector3(-0.6 + 0.2 * i, 1.33, 0.1), _mat(Color(0.85, 0.05, 0.08), 0.3))


func _build_extras() -> void:
    var ex := Node3D.new()
    add_child(ex)
    # side table with a plate of cookies and an empty milk glass
    var wood := _mat(Color(0.4, 0.24, 0.12), 0.6)
    _box(ex, Vector3(0.5, 0.04, 0.5), Vector3(0.2, 0.42, 0.35), wood)
    for dx in [-0.2, 0.2]:
        for dz in [-0.2, 0.2]:
            _box(ex, Vector3(0.04, 0.4, 0.04), Vector3(0.2 + dx, 0.2, 0.35 + dz), wood)
    _cyl(ex, 0.12, 0.1, 0.02, Vector3(0.12, 0.45, 0.35), _mat(Color(0.95, 0.95, 0.98), 0.3))
    for i in 3:
        _cyl(ex, 0.035, 0.035, 0.012, Vector3(0.09 + 0.04 * i, 0.466, 0.34 + 0.02 * (i % 2)), _mat(Color(0.55, 0.35, 0.15), 0.9))
    _cyl(ex, 0.04, 0.03, 0.11, Vector3(0.32, 0.5, 0.37), _mat(Color(0.9, 0.93, 0.98), 0.1))
    # teddy bear (spheres only)
    var fur := _mat(Color(0.5, 0.3, 0.15), 1.0)
    var bear := Node3D.new()
    bear.position = Vector3(-0.35, 0.0, -0.45)
    bear.rotation_degrees.y = 30.0
    ex.add_child(bear)
    _bear = bear
    _sphere(bear, 0.14, Vector3(0, 0.16, 0), fur, 1.1)
    _sphere(bear, 0.1, Vector3(0, 0.38, 0.02), fur)
    _sphere(bear, 0.04, Vector3(-0.08, 0.46, 0.0), fur)
    _sphere(bear, 0.04, Vector3(0.08, 0.46, 0.0), fur)
    var bead := _mat(Color(0.02, 0.02, 0.02), 0.2)
    _sphere(bear, 0.016, Vector3(-0.035, 0.405, 0.088), bead)
    _sphere(bear, 0.016, Vector3(0.035, 0.405, 0.088), bead)
    _sphere(bear, 0.045, Vector3(0, 0.36, 0.09), _mat(Color(0.8, 0.6, 0.4), 1.0))
    _sphere(bear, 0.018, Vector3(0, 0.37, 0.13), _mat(Color(0.05, 0.03, 0.03), 0.4))
    _sphere(bear, 0.055, Vector3(-0.14, 0.2, 0.06), fur)
    _sphere(bear, 0.055, Vector3(0.14, 0.2, 0.06), fur)
    _sphere(bear, 0.065, Vector3(-0.08, 0.04, 0.1), fur)
    _sphere(bear, 0.065, Vector3(0.08, 0.04, 0.1), fur)
    _box(bear, Vector3(0.22, 0.04, 0.02), Vector3(0, 0.29, 0.09), _mat(Color(0.8, 0.05, 0.08), 0.5))  # red ribbon
    # torn wrapping paper and a loose bow on the rug
    var paper_cols := [Color(0.85, 0.1, 0.12), Color(0.95, 0.95, 0.95), Color(0.1, 0.5, 0.2), Color(0.95, 0.8, 0.25)]
    for i in 14:
        var p := Vector3(_rng.randf_range(-1.6, 0.3), 0.05 + 0.04 * _rng.randf(), _rng.randf_range(-0.3, 0.7))
        var s := _sphere(ex, _rng.randf_range(0.05, 0.11), p, _mat(paper_cols[i % 4], 0.5), 0.6)
        s.rotation_degrees = Vector3(_rng.randf() * 90.0, _rng.randf() * 360.0, _rng.randf() * 90.0)
        s.scale = Vector3(1.0, 0.7, 1.4)
    _sphere(ex, 0.07, Vector3(-0.75, 0.05, 0.25), _mat(Color(0.95, 0.8, 0.25), 0.3), 0.7)


# ------------------------------------------------------------------ per frame
func _shot_camera(t: float) -> void:
    var pos: Vector3
    var target: Vector3
    if t < CUT_T:
        var u := smoothstep(0.0, 1.0, t / CUT_T)
        pos = Vector3(0.7, 1.4, 1.9).lerp(Vector3(0.15, 1.2, 0.6), u)
        target = Vector3(0.1, 1.0, -1.6).lerp(Vector3(-0.9, 0.8, -1.2), u)
    else:
        var u := smoothstep(0.0, 1.0, clampf((t - CUT_END) / 6.0, 0.0, 1.0))
        pos = Vector3(0.6, 0.55, -0.05).lerp(Vector3(0.2, 0.62, -0.1), u)
        target = Vector3(-0.9, 0.35, -1.2).lerp(Vector3(-0.9, 1.3, -1.2), u)
    var sway := 0.004
    pos += Vector3(sway * sin(t * 2.3), sway * sin(t * 3.1 + 1.0), sway * sin(t * 1.7 + 2.0))
    _cam.look_at_from_position(pos, target, Vector3.UP)
    _cam.rotate_object_local(Vector3.FORWARD, 0.012 * sin(t * 1.3) + 0.006 * sin(t * 4.1))
    _cam.rotate_object_local(Vector3.RIGHT, 0.006 * sin(t * 2.7))


func _process(_delta: float) -> void:
    _f += 1
    var t := float(_f) / FPS
    _shot_camera(t)

    # twinkling tree lights (4 groups), fire flicker
    var power := _tree_power(t)
    var life := _fire_life(t)
    for e in _tree_lights:
        var g: int = e["group"]
        var m: StandardMaterial3D = e["mat"]
        m.emission_energy_multiplier = power * (0.15 + 1.8 * (0.5 + 0.5 * sin(t * (2.0 + g * 0.8) + g * 1.9)))
    for i in _tree_omnis.size():
        _tree_omnis[i].light_energy = power * (0.15 + 0.3 * (0.5 + 0.5 * sin(t * (1.6 + i * 0.7) + i * 2.1)))
    var flick := 0.8 + 0.2 * sin(t * 11.0) * sin(t * 7.3 + 1.0) + 0.1 * sin(t * 23.0)
    _fire_light.light_energy = 0.8 * flick * life
    for i in _flames.size():
        var k := (0.8 + 0.35 * sin(t * (9.0 + i * 2.3) + i * 1.7)) * life
        _flames[i].scale = Vector3(1.0, maxf(k, 0.001), 1.0)
        _flames[i].position.y = 0.1 + 0.2 * k
    _star_mat.emission_energy_multiplier = 3.0 * power
    # the bear faces away from the camera in shot one and has turned around by shot two
    _bear.rotation_degrees.y = 200.0 if t < CUT_END else 67.0

    _rec_label.text = "● REC" if int(t * 1.0) % 2 == 0 else "   REC"
    _rec_label.add_theme_color_override("font_color", Color(1, 0.2, 0.2))

    # ---- signal: grim, desaturated, crushed blacks; failures spike the noise; tape dies at the end
    var p := _profile
    p.luma_noise = 0.04
    p.chroma_noise = 0.05
    p.tracking_rate = 0.3
    p.tracking_amount_px = 16.0
    p.tracking_snow = 0.4
    p.dropout_rate = 0.25
    p.dropout_count = 4
    p.timebase_jitter_px = 1.4
    p.headswitch_lines = 6.0
    p.headswitch_shift_px = 9.0
    p.headswitch_noise = 0.35
    p.hue_drift_deg = 7.0
    p.saturation = 0.6
    p.interference_amount = 0.04
    p.clip_amount = 0.4
    p.black_crush = 0.05
    p.distortion = 0.2
    p.luma_gain = 1.05
    var failing := power < 0.5 and t < 11.2
    if failing or (t >= 11.2 and t < 11.6):  # lights dying: the signal reacts
        p.tracking_rate = 0.85
        p.luma_noise = 0.07
        p.timebase_jitter_px = 2.6
        p.chroma_noise = 0.08
    var glitch := t >= CUT_T and t < CUT_END
    if glitch:
        var k := 1.0 - absf((t - CUT_T) / (CUT_END - CUT_T) * 2.0 - 1.0)
        p.tracking_rate = 1.0
        p.tracking_amount_px = 38.0
        p.tracking_snow = 0.7
        p.headswitch_lines = 14.0
        p.headswitch_shift_px = 28.0
        p.headswitch_noise = 0.6
        p.timebase_jitter_px = 3.0
        p.luma_noise = 0.1
        p.saturation = 0.3
        p.dropout_rate = 0.9
        p.dropout_count = 6
        p.hue_drift_deg = 25.0 * k
    if t >= 12.0:  # tape dies
        p.tracking_rate = 1.0
        p.tracking_amount_px = 40.0
        p.tracking_snow = 0.8
        p.headswitch_lines = 14.0
        p.headswitch_shift_px = 30.0
        p.headswitch_noise = 0.6
        p.dropout_rate = 1.0
        p.dropout_count = 8
        p.luma_noise = 0.1
        p.timebase_jitter_px = 4.0
    _fade.modulate.a = clampf((t - 12.2) / 0.3, 0.0, 1.0)


## 1 = tree lights on. Stutters once in shot one, fails in shot two, and goes out for good at 11.2 s.
func _tree_power(t: float) -> float:
    if t >= 11.2:
        return 0.0
    if (t >= 9.0 and t < 9.35) or (t >= 10.2 and t < 10.45):
        return 0.0
    if t >= 8.3 and t < 9.0:
        return 1.0 if sin(t * 41.0) > -0.2 else 0.15
    if t >= 4.0 and t < 4.25:
        return 0.2 if sin(t * 53.0) > 0.0 else 1.0
    return 1.0


func _fire_life(t: float) -> float:
    if t < 8.0:
        return 1.0
    if t < 11.0:
        return lerpf(1.0, 0.12, (t - 8.0) / 3.0)
    if t < 11.2:
        return 0.12
    return 0.0
