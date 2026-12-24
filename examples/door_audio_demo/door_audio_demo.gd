extends Node
## "The door" with REAL in-engine audio (Layer 3). The world makes sound; the camcorder records the audio bus onto its tape;
## the in-world TV plays a tape's audio from a speaker placed at the TV, and the camcorder hears (and records) that too.
## So the "door ajar" bell is heard live, then from the TV playing tape 1, then from the TV playing tape 2: three
## generations, each older and worse. The soundtrack of the rendered video is Godot's own audio output.
## (The TV speaker is a plain AudioStreamPlayer with the deck's own distance/pan; generators are silent on AudioStreamPlayer3D.)
##   godot --path . --write-movie out.avi --fixed-fps 30 --quit-after 402 res://examples/door_audio_demo/door_audio_demo.tscn

const RATE := 44100
const CLICKS := [0.1, 0.2, 4.0, 4.1, 8.0, 8.1]
const TV_SPEAKER_POS := Vector3(0, 0.95, -1.3)

const FPS := 30.0

var _f := 0
var _cam_pipe: VHSSignalPipeline
var _cam: Camera3D
var _cam_deck: VHSDeck
var _tv_pipe: VHSSignalPipeline
var _tv_deck: VHSDeck
var _tv_light: OmniLight3D
var _prop_tape: MeshInstance3D
var _flare := 0
var _tape1: VHSTape
var _tape2: VHSTape
var _rec_label: Label
var _date_label: Label
var _vcr_label: Label
var _door_pivot: Node3D
var _hall_light: OmniLight3D
var _black: ColorRect
var _tv_speaker: AudioStreamPlayer
var _world_pb: AudioStreamGeneratorPlayback
var _wn := 0
var _creak_lp := 0.0


func _ready() -> void:
    _build_room()

    # in-world TV: a pipeline that only plays tapes, its output texture is the screen
    _tv_pipe = VHSSignalPipeline.new()
    _tv_pipe.fill_parent = false
    _tv_pipe.size = Vector2(320, 240)
    _tv_pipe.profile = VHSProfile.preset(&"sp")
    _tv_pipe.signal_seed = 7
    add_child(_tv_pipe)
    _tv_pipe.visible = false
    _tv_deck = VHSDeck.new()
    _tv_deck.tv_mode = true
    add_child(_tv_deck)
    _tv_deck.setup(_tv_pipe)
    _tv_deck.marker_reached.connect(_on_tv_marker)
    _build_tv_mesh()
    _tv_speaker = AudioStreamPlayer.new()
    add_child(_tv_speaker)
    _tv_deck.enable_audio(&"Master", _tv_speaker, false, false)  # plays its tapes through this speaker

    # the camcorder: its pipeline fills the window, its camera sits in the capture
    var layer := CanvasLayer.new()
    add_child(layer)
    _cam_pipe = VHSSignalPipeline.new()
    _cam_pipe.profile = VHSProfile.preset(&"camcorder")
    _cam_pipe.signal_fps = 0.0
    _cam_pipe.signal_seed = 1997
    layer.add_child(_cam_pipe)
    _cam = Camera3D.new()
    _cam.fov = 70.0
    _cam_pipe.capture_viewport.add_child(_cam)
    _cam.current = true
    _cam_deck = VHSDeck.new()
    _cam_deck.tape_seconds = 6.0
    _cam_deck.ram_ceiling_mb = 128
    add_child(_cam_deck)
    _cam_deck.setup(_cam_pipe)
    _cam_deck.enable_audio(&"Master", null, true, false)  # hears the Master bus, no speaker of its own

    var osd := Control.new()
    osd.size = Vector2(320, 240)
    _cam_pipe.capture_viewport.add_child(osd)
    _rec_label = _osd_label(osd, Vector2(10, 8))
    _date_label = _osd_label(osd, Vector2(10, 218))
    _date_label.text = "OCT 31 1997   2:07 AM"
    _black = ColorRect.new()
    _black.color = Color.BLACK
    _black.set_anchors_preset(Control.PRESET_FULL_RECT)
    _black.modulate.a = 0.0
    var cut_layer := CanvasLayer.new()
    cut_layer.layer = 9
    add_child(cut_layer)
    cut_layer.add_child(_black)

    var top := CanvasLayer.new()
    top.layer = 5
    add_child(top)
    _vcr_label = Label.new()
    _vcr_label.position = Vector2(470, 440)
    _vcr_label.add_theme_font_size_override("font_size", 20)
    _vcr_label.add_theme_color_override("font_outline_color", Color.BLACK)
    _vcr_label.add_theme_constant_override("outline_size", 5)
    top.add_child(_vcr_label)

    # the world's own sound
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = RATE
    gen.buffer_length = 0.25
    var wp := AudioStreamPlayer.new()
    wp.stream = gen
    add_child(wp)
    wp.play()
    _world_pb = wp.get_stream_playback()


func _osd_label(parent: Control, pos: Vector2) -> Label:
    var l := Label.new()
    l.position = pos
    l.add_theme_font_size_override("font_size", 11)
    l.add_theme_color_override("font_color", Color.WHITE)
    l.add_theme_color_override("font_outline_color", Color.BLACK)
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


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
    var mi := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = size
    mi.mesh = bm
    mi.material_override = mat
    mi.position = pos
    parent.add_child(mi)
    return mi


func _build_room() -> void:
    var env := Environment.new()
    env.background_color = Color(0.01, 0.01, 0.015)
    env.background_mode = Environment.BG_COLOR
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.7, 0.6, 0.5)
    env.ambient_light_energy = 0.15
    env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    env.glow_enabled = true
    env.fog_enabled = true
    env.fog_light_color = Color(0.06, 0.05, 0.05)
    env.fog_density = 0.03
    var we := WorldEnvironment.new()
    we.environment = env
    add_child(we)
    var room := Node3D.new()
    add_child(room)
    var wall := _mat(Color(0.45, 0.4, 0.33))
    _box(room, Vector3(4.2, 0.1, 4.4), Vector3(0, -0.05, 0.1), _mat(Color(0.22, 0.16, 0.11), 0.6))
    _box(room, Vector3(4.2, 0.1, 4.4), Vector3(0, 2.65, 0.1), wall)
    _box(room, Vector3(3.1, 2.7, 0.1), Vector3(-0.55, 1.3, -2.1), wall)    # back wall, left of the doorway
    _box(room, Vector3(0.3, 2.7, 0.1), Vector3(1.95, 1.3, -2.1), wall)     # right of the doorway
    _box(room, Vector3(0.8, 0.6, 0.1), Vector3(1.4, 2.4, -2.1), wall)      # above the doorway
    var hall := _mat(Color(0.3, 0.33, 0.3))
    _box(room, Vector3(1.6, 0.1, 3.2), Vector3(1.4, -0.05, -3.7), _mat(Color(0.15, 0.13, 0.11), 0.5))
    _box(room, Vector3(1.6, 0.1, 3.2), Vector3(1.4, 2.65, -3.7), hall)
    _box(room, Vector3(0.1, 2.7, 3.2), Vector3(0.55, 1.3, -3.7), hall)
    _box(room, Vector3(0.1, 2.7, 3.2), Vector3(2.25, 1.3, -3.7), hall)
    _box(room, Vector3(1.8, 2.7, 0.1), Vector3(1.4, 1.3, -5.3), hall)
    _hall_light = OmniLight3D.new()
    _hall_light.position = Vector3(1.4, 2.3, -3.6)
    _hall_light.omni_range = 5.0
    _hall_light.light_color = Color(0.65, 0.95, 0.8)
    _hall_light.light_energy = 0.0
    room.add_child(_hall_light)
    _door_pivot = Node3D.new()                                              # hinge on the left edge of the doorway
    _door_pivot.position = Vector3(1.8, 0.0, -2.07)
    room.add_child(_door_pivot)
    _box(_door_pivot, Vector3(0.8, 2.05, 0.05), Vector3(-0.4, 1.03, 0.0), _mat(Color(0.2, 0.13, 0.08), 0.55))
    _box(_door_pivot, Vector3(0.05, 0.05, 0.08), Vector3(-0.72, 1.0, 0.04), _mat(Color(0.7, 0.6, 0.3), 0.3))  # handle
    _box(room, Vector3(4.2, 2.7, 0.1), Vector3(0, 1.3, 2.3), wall)
    _box(room, Vector3(0.1, 2.7, 4.4), Vector3(-2.1, 1.3, 0.1), wall)
    _box(room, Vector3(0.1, 2.7, 4.4), Vector3(2.1, 1.3, 0.1), wall)
    var lamp := OmniLight3D.new()
    lamp.position = Vector3(0.6, 2.3, 0.6)
    lamp.omni_range = 7.0
    lamp.light_color = Color(1.0, 0.8, 0.55)
    lamp.light_energy = 1.1
    add_child(lamp)
    # shelf on the left wall with cassettes
    var wood := _mat(Color(0.32, 0.2, 0.1), 0.6)
    for y in [0.9, 1.2, 1.5]:
        _box(room, Vector3(0.28, 0.04, 1.5), Vector3(-1.95, y, 0.0), wood)
    var cases := [Color(0.05, 0.05, 0.06), Color(0.1, 0.1, 0.12), Color(0.06, 0.06, 0.09)]
    for row in 3:
        var y: float = [0.9, 1.2, 1.5][row]
        for i in 12:
            if row == 1 and i == 6:
                continue  # the slot the special tape comes from
            var c: Color = cases[(i + row) % 3]
            _box(room, Vector3(0.1, 0.19, 0.027), Vector3(-1.93, y + 0.115, -0.62 + 0.11 * i), _mat(c, 0.5))
            _box(room, Vector3(0.02, 0.12, 0.02), Vector3(-1.875, y + 0.115, -0.62 + 0.11 * i), _mat(Color(0.85, 0.85, 0.8), 0.7))
    _prop_tape = _box(room, Vector3(0.1, 0.19, 0.027), Vector3(-1.93, 1.315, -0.62 + 0.66), _mat(Color(0.6, 0.05, 0.06), 0.4))
    _box(_prop_tape, Vector3(0.02, 0.12, 0.02), Vector3(0.06, 0, 0), _mat(Color(0.95, 0.95, 0.9), 0.7))


func _build_tv_mesh() -> void:
    var tv := Node3D.new()
    tv.position = Vector3(0, 0, -1.7)
    add_child(tv)
    _box(tv, Vector3(1.3, 0.5, 0.7), Vector3(0, 0.25, 0), _mat(Color(0.25, 0.17, 0.1), 0.6))   # stand
    _box(tv, Vector3(1.1, 0.85, 0.5), Vector3(0, 0.93, 0), _mat(Color(0.05, 0.05, 0.06), 0.5))  # set
    var screen := MeshInstance3D.new()
    var qm := QuadMesh.new()
    qm.size = Vector2(0.9, 0.68)
    screen.mesh = qm
    var m := StandardMaterial3D.new()
    m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    m.albedo_texture = _tv_pipe.get_output_texture()
    screen.material_override = m
    screen.position = Vector3(0, 0.95, 0.26)
    tv.add_child(screen)
    _tv_light = OmniLight3D.new()
    _tv_light.position = Vector3(0, 0.95, 0.6)
    _tv_light.omni_range = 3.5
    _tv_light.light_color = Color(0.6, 0.75, 1.0)
    _tv_light.light_energy = 0.7
    tv.add_child(_tv_light)


func _on_tv_marker(m: Dictionary, _dir: int) -> void:
    _flare = 10
    print("frame %d: TV head passed marker '%s' (tape frame %d)" % [_f, m["id"], m["frame"]])
    if _cam_deck.tape != null and _cam_deck.recorder.recording:
        _cam_deck.mark("seen_on_tv:" + m["id"], {})


## The world's sound is a pure function of time, so it is deterministic and independent of buffering.
func _world_sample(t: float) -> float:
    var tbl := VHSAudioDSP.noise_table()
    var v := 0.03 * sin(TAU * 55.0 * t) + 0.015 * sin(TAU * 110.0 * t) + 0.01 * tbl[_wn & 0xFFFF]
    var speed := absf((_door_angle(t + 0.01) - _door_angle(t)) / 0.01)  # degrees per second
    var creak_amp := clampf(speed / 6.0, 0.0, 1.0) * 0.14
    if creak_amp > 0.0:
        _creak_lp += 0.22 * (tbl[(_wn * 7) & 0xFFFF] - _creak_lp)
        v += creak_amp * _creak_lp * 3.0 * (0.4 + 0.6 * maxf(sin(TAU * (6.0 + 2.0 * sin(TAU * 0.4 * t)) * t), 0.0))
    if t >= 2.6 and t < 4.6:  # the bell: the moment the door comes ajar
        var d := t - 2.6
        v += 0.22 * (sin(TAU * 330.0 * t) + 0.3 * sin(TAU * 660.0 * t)) * exp(-2.4 * d)
    if t >= 3.1 and t < 3.3:  # a tape comes off the shelf
        v += 0.3 * sin(TAU * 140.0 * (t - 3.1)) * exp(-45.0 * (t - 3.1))
    for c in CLICKS:
        if t >= c and t < c + 0.08:
            v += 0.25 * sin(TAU * 230.0 * t) * exp(-80.0 * (t - c))
    if t >= 12.8 and t < 13.25:
        v += 0.25 * tbl[(_wn * 13) & 0xFFFF]
    return v if t < 13.25 else 0.0


func _fill_world_audio() -> void:
    var n := _world_pb.get_frames_available()
    var buf := PackedVector2Array()
    buf.resize(n)
    for i in n:
        var v := _world_sample(float(_wn) / float(RATE))
        buf[i] = Vector2(v, v)
        _wn += 1
    _world_pb.push_buffer(buf)


func _door_angle(t: float) -> float:
    if t < 1.5:
        return 0.0
    if t < 4.0:
        return 7.0 * smoothstep(0.0, 1.0, (t - 1.5) / 2.5)
    if t < 8.1:
        return 7.0 + 27.0 * smoothstep(0.0, 1.0, (t - 4.0) / 4.1)
    return 34.0 + 66.0 * smoothstep(0.0, 1.0, clampf((t - 8.1) / 5.3, 0.0, 1.0))


func _cam_pose(t: float) -> Array:
    var pos: Vector3
    var tgt: Vector3
    if t < 2.0:
        var u := smoothstep(0.0, 1.0, t / 2.0)
        pos = Vector3(1.2, 1.5, 1.6).lerp(Vector3(-1.3, 1.3, 0.2), u)
        tgt = Vector3(0.0, 1.0, -1.0).lerp(Vector3(-1.9, 1.25, 0.0), u)
    elif t < 3.0:
        pos = Vector3(-1.3, 1.3, 0.2)
        tgt = Vector3(-1.9, 1.25, 0.0)
    elif t < 4.0:
        var u := smoothstep(0.0, 1.0, t - 3.0)
        pos = Vector3(-1.3, 1.3, 0.2).lerp(Vector3(0.3, 1.25, 0.6), u)
        tgt = Vector3(-1.9, 1.25, 0.0).lerp(Vector3(0.0, 0.95, -1.4), u)
    elif t < 8.1:
        var u := smoothstep(0.0, 1.0, (t - 4.0) / 4.1)
        pos = Vector3(0.3, 1.25, 0.6).lerp(Vector3(0.1, 1.0, -0.3), u)
        tgt = Vector3(0.0, 0.95, -1.4)
    else:
        var u := smoothstep(0.0, 1.0, clampf((t - 8.1) / 4.3, 0.0, 1.0))
        pos = Vector3(0.1, 1.0, -0.3).lerp(Vector3(0.25, 1.0, -0.15), u)
        tgt = Vector3(0.0, 0.95, -1.4).lerp(Vector3(0.55, 0.95, -1.6), u)
    var sway := 0.004
    pos += Vector3(sway * sin(t * 2.3), sway * sin(t * 3.1 + 1.0), sway * sin(t * 1.7 + 2.0))
    return [pos, tgt]


func _process(_delta: float) -> void:
    _f += 1
    var t := float(_f) / FPS
    _fill_world_audio()
    if _tv_deck.audio != null:
        _tv_deck.audio.set_spatial_from_positions(TV_SPEAKER_POS, _cam.global_transform, 2.0, 15.0)
    var pose := _cam_pose(t)
    _cam.look_at_from_position(pose[0], pose[1], Vector3.UP)
    _cam.rotate_object_local(Vector3.FORWARD, 0.01 * sin(t * 1.3))

    # a tape is lifted off the shelf toward the camera, then taken away
    if t >= 2.0 and t < 3.2:
        var u := smoothstep(0.0, 1.0, (t - 2.0) / 1.0)
        _prop_tape.position = Vector3(-1.93, 1.315, 0.04).lerp(Vector3(-1.5, 1.34, 0.17), u)
        _prop_tape.rotation_degrees.y = 70.0 * u
    _prop_tape.visible = t < 3.2

    # the "remote": who does what, when (30 fps frames)
    match _f:
        3:
            _tape1 = _cam_deck.blank_tape("tape1", "found on the shelf")
            _cam_deck.insert_tape(_tape1)
        6:
            _cam_deck.transport.command(VHSTransport.Cmd.REC)
        78:
            _cam_deck.mark("door_ajar", {"angle": 4})
        120:  # tape 1 leaves the camcorder and goes into the TV; a fresh tape goes into the camcorder
            _cam_deck.transport.command(VHSTransport.Cmd.STOP)
            _tape1 = _cam_deck.eject_tape()
            _tv_deck.insert_tape(_tape1)
            _tape2 = _cam_deck.blank_tape("tape2", "the TV playing tape 1")
            _cam_deck.insert_tape(_tape2)
        123:
            _cam_deck.transport.command(VHSTransport.Cmd.REC)
            _tv_deck.transport.command(VHSTransport.Cmd.PLAY)
        240:  # tape 2 goes into the TV
            _cam_deck.transport.command(VHSTransport.Cmd.STOP)
            _tape2 = _cam_deck.eject_tape()
            _tv_deck.eject_tape()
            _tv_deck.insert_tape(_tape2)
            _tv_deck.transport.command(VHSTransport.Cmd.PLAY)
            print("tape1: %.1f s, markers %s" % [_tape1.duration_seconds(), _tape1.buffer.all_markers().map(func(m): return m["id"])])
            print("tape2: %.1f s, markers %s" % [_tape2.duration_seconds(), _tape2.buffer.all_markers().map(func(m): return m["id"])])

    # the door: opens whether or not anyone is looking, and the hallway light follows it
    var ang := _door_angle(t)
    _door_pivot.rotation_degrees.y = ang  # hinged on the far side: the door swings into the room and the opening stays visible
    var spill := 0.12 + 1.0 * clampf(ang / 90.0, 0.0, 1.0)
    var flick := 1.0
    if _flare > 0:
        flick = 0.25 if sin(float(_f) * 2.7) > 0.0 else 1.2
    elif t > 11.0:
        flick = 0.8 + 0.25 * sin(t * 37.0) * sin(t * 11.0)
    _hall_light.light_energy = spill * flick
    # the ending: the camcorder's own tape starts to die, then cuts to black
    var p := _cam_pipe.profile
    p.tracking_rate = lerpf(0.1, 0.45, clampf(t / 12.0, 0.0, 1.0))
    p.luma_noise = lerpf(0.02, 0.04, clampf(t / 12.0, 0.0, 1.0))
    p.dropout_rate = lerpf(0.1, 0.5, clampf(t / 12.0, 0.0, 1.0))
    if t >= 12.8:
        p.tracking_rate = 1.0
        p.tracking_amount_px = 40.0
        p.tracking_snow = 0.85
        p.headswitch_lines = 14.0
        p.headswitch_shift_px = 30.0
        p.headswitch_noise = 0.6
        p.dropout_rate = 1.0
        p.dropout_count = 8
        p.luma_noise = 0.1
        p.timebase_jitter_px = 4.0
    _black.modulate.a = 1.0 if t >= 13.25 else 0.0

    # TV flare when its tape head passes a marker
    _tv_light.light_energy = 0.7 + 0.5 * float(_flare)
    _flare = maxi(_flare - 1, 0)

    # OSD
    var cs := _cam_deck.transport.state
    _rec_label.text = "● REC" if (cs == VHSTransport.State.REC and int(t * 2.0) % 2 == 0) else ("   REC" if cs == VHSTransport.State.REC else "")
    _rec_label.add_theme_color_override("font_color", Color(1, 0.2, 0.2))
    _vcr_label.text = "TV: " + ["EJECT", "STOP", "REC", "PLAY >", "PAUSE", "REW", "FF"][_tv_deck.transport.state]
