extends Node
## Spike: which AudioStreamPlayer3D configurations let an AudioStreamGenerator reach the Master bus?
var cap: AudioEffectCapture
var variants: Array = []
var idx := -1
var pb: AudioStreamGeneratorPlayback
var player: Node
var phase := 0.0
var t_start := 0
var got := PackedVector2Array()
var rate := 44100.0


func _ready() -> void:
    rate = AudioServer.get_mix_rate()
    var bus := AudioServer.get_bus_index("Master")
    cap = AudioEffectCapture.new()
    cap.buffer_length = 0.5
    AudioServer.add_bus_effect(bus, cap)
    var l := AudioListener3D.new()
    add_child(l)
    l.make_current()
    variants = ["plain AudioStreamPlayer", "AudioStreamPlayer2D", "3D default", "3D attenuation disabled"]
    _next()


func _next() -> void:
    if player:
        player.queue_free()
    idx += 1
    if idx >= variants.size():
        get_tree().quit()
        return
    got = PackedVector2Array()
    cap.clear_buffer()
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = rate
    gen.buffer_length = 0.25
    match idx:
        0:
            player = AudioStreamPlayer.new()
        1:
            player = AudioStreamPlayer2D.new()
        _:
            player = AudioStreamPlayer3D.new()
            player.position = Vector3(0, 0, -2)
            player.unit_size = 4.0
            if idx == 3:
                player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
    player.stream = gen
    add_child(player)
    player.play()
    pb = player.get_stream_playback()
    t_start = Time.get_ticks_msec()


func _push(n: int) -> void:
    var buf := PackedVector2Array()
    buf.resize(n)
    for i in n:
        var s := sin(phase) * 0.3
        buf[i] = Vector2(s, s)
        phase += TAU * 330.0 / rate
    pb.push_buffer(buf)


func _process(_d: float) -> void:
    if idx >= variants.size() or idx < 0:
        return
    _push(pb.get_frames_available())
    var a := cap.get_frames_available()
    if a > 0:
        got.append_array(cap.get_buffer(a))
    if Time.get_ticks_msec() - t_start > 1200:
        var e := 0.0
        var half := got.size() / 2
        for i in range(half, got.size()):
            e += got[i].x * got[i].x
        print("VARIANT %-45s rms %.4f  (0.212 = full level)" % [variants[idx], sqrt(e / maxf(float(got.size() - half), 1.0))])
        _next()
