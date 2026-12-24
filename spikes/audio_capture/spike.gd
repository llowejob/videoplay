extends Node
## Audio spike: does AudioEffectCapture work here, how fast do samples arrive, can the drain rule keep the FIFO empty?
var gen_pb: AudioStreamGeneratorPlayback
var cap: AudioEffectCapture
var phase := 0.0
var t0 := 0
var got := 0
var report := {}


func _ready() -> void:
    var bus := AudioServer.get_bus_index("Master")
    cap = AudioEffectCapture.new()
    cap.buffer_length = 0.5
    AudioServer.add_bus_effect(bus, cap)
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = AudioServer.get_mix_rate()
    gen.buffer_length = 0.5
    var p := AudioStreamPlayer.new()
    p.stream = gen
    add_child(p)
    p.play()
    gen_pb = p.get_stream_playback()
    report["mix_rate"] = AudioServer.get_mix_rate()
    report["driver"] = AudioServer.get_driver_name() if AudioServer.has_method("get_driver_name") else "?"
    t0 = Time.get_ticks_msec()


func _process(_d: float) -> void:
    # keep the generator fed with a 440 Hz sine
    var rate := AudioServer.get_mix_rate()
    var n := gen_pb.get_frames_available()
    var buf := PackedVector2Array()
    buf.resize(n)
    for i in n:
        var s := sin(phase) * 0.5
        buf[i] = Vector2(s, s)
        phase += TAU * 440.0 / rate
    gen_pb.push_buffer(buf)
    var avail := cap.get_frames_available()
    if avail > 0:
        var frames := cap.get_buffer(avail)
        got += frames.size()
    var elapsed := (Time.get_ticks_msec() - t0) / 1000.0
    if elapsed > 2.0 and not report.has("done"):
        report["done"] = true
        report["seconds"] = elapsed
        report["captured_frames"] = got
        report["captured_per_second"] = got / elapsed
        report["discarded_on_drain"] = cap.get_discarded_frames()
        report["overflow"] = cap.get_discarded_frames()
        print(JSON.stringify(report, "  "))
        get_tree().quit()
