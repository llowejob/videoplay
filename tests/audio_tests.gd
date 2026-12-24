extends Control
## Layer 3 engine tests: the real AudioEffectCapture (E1) and the deck with audio (E2, fed deterministically).
## Needs a renderer and an audio driver (the dummy driver is fine):
##   godot --path . --audio-driver Dummy res://tests/audio_tests.tscn -- --only=E1
## Exit code 0 = all pass.

const RATE := 44100
const SPF := 1470
const W := 320
const H := 240

var _fails: Array[String] = []
var _passes := 0
var _only: PackedStringArray = []
var _gen_pb: AudioStreamGeneratorPlayback
var _freq := 440.0
var _phase := 0.0
var _feeding := false


func _ready() -> void:
    for a in OS.get_cmdline_user_args():
        if a.begins_with("--only="):
            _only = a.get_slice("=", 1).split(",")
    for id in ["E1", "E2", "E3"]:
        if _only.is_empty() or id in _only:
            await call("_test_" + id.to_lower())
    print("---- audio engine tests: %d passed, %d failed" % [_passes, _fails.size()])
    for f in _fails:
        print("FAIL: ", f)
    get_tree().quit(1 if not _fails.is_empty() else 0)


func _check(cond: bool, msg: String) -> void:
    if cond:
        _passes += 1
        print("ok   ", msg)
    else:
        _fails.append(msg)
        print("FAIL ", msg)


func _process(_d: float) -> void:
    if not _feeding or _gen_pb == null:
        return
    var n := _gen_pb.get_frames_available()
    var buf := PackedVector2Array()
    buf.resize(n)
    for i in n:
        var s := sin(_phase) * 0.5
        buf[i] = Vector2(s, s)
        _phase += TAU * _freq / float(RATE)
    _gen_pb.push_buffer(buf)


func _wait(sec: float) -> void:
    await get_tree().create_timer(sec).timeout


func _settle(n: int = 4) -> void:
    for i in n:
        await RenderingServer.frame_post_draw


func _freq_zc(f: PackedVector2Array) -> float:
    var first := -1.0
    var last := -1.0
    var count := 0
    for i in range(1, f.size()):
        var a := f[i - 1].x
        var b := f[i].x
        if a < 0.0 and b >= 0.0:
            var t := float(i - 1) + (-a) / (b - a)
            if first < 0.0:
                first = t
            last = t
            count += 1
    return float(count - 1) * float(RATE) / (last - first) if count >= 2 else 0.0


# ------------------------------------------------------------------ E1 the real capture effect and the drain rule
func _test_e1() -> void:
    var audio := VHSTapeAudio.new()
    audio.profile = VHSAudioProfile.preset(&"clean")
    add_child(audio)
    _check(audio.setup(null, true, false) and audio.capture != null, "E1 AudioEffectCapture added to the Master bus")
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = RATE
    gen.buffer_length = 0.5
    var p := AudioStreamPlayer.new()
    p.stream = gen
    add_child(p)
    p.play()
    _gen_pb = p.get_stream_playback()
    _feeding = true
    _freq = 440.0
    await _wait(0.6)
    var avail0 := audio.capture.get_frames_available()
    _check(avail0 > 4000, "E1 game audio reaches the capture (%d frames after 0.6 s)" % avail0)

    # control: without draining, a backlog really does build up
    audio.capture.clear_buffer()
    await _wait(0.4)
    var undrained := audio.capture.get_frames_available()
    _check(undrained > 12000, "E1 control: undrained, the FIFO fills up (%d frames in 0.4 s)" % undrained)

    # with the drain rule applied every tick it cannot
    audio.drain()
    var last_drain := Time.get_ticks_msec()
    var worst_excess := -1000000
    var worst := 0
    for i in 30:
        await _wait(1.0 / 30.0)
        var avail := audio.capture.get_frames_available()
        var since := float(Time.get_ticks_msec() - last_drain) / 1000.0
        worst = maxi(worst, avail)
        # nothing may be left over from before the previous drain: at most what arrived since, plus one mix burst of 4096
        worst_excess = maxi(worst_excess, avail - int(since * RATE) - 4096)
        audio.drain()
        last_drain = Time.get_ticks_msec()
    _check(worst_excess <= 0, "E1 with the drain rule the backlog never exceeds what arrived since the last drain (+1 burst); largest %d frames" % worst)
    _check(audio.stats["drained_frames"] > 20000, "E1 the drained frames are counted (%d)" % audio.stats["drained_frames"])
    _check(audio.capture.get_frames_available() < 8192, "E1 nothing piled up while idle")

    # returning to REC must not replay old audio: switch the source tone while draining, then record
    _freq = 880.0
    var t_switch := Time.get_ticks_msec()
    while Time.get_ticks_msec() - t_switch < 900:  # the generator itself queues 0.5 s of the old tone ahead of the speaker
        await _wait(1.0 / 30.0)
        audio.drain()
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4, RATE)
    audio.begin_recording(buffer)
    for k in 6:
        await _wait(1.0 / 30.0)
        audio.record_chunk(buffer, k, 0)
    var chunk := VHSAudioFormat.unpack(buffer.get_audio(5))
    var f := _freq_zc(chunk)
    var pre := VHSAudioFormat.unpack(buffer.get_audio(0))
    var energy := 0.0
    for s in pre:
        energy += absf(s.x)
    _check(absf(f - 880.0) < 40.0, "E1 the first recording after idling holds only fresh audio: %.0f Hz, not the old 440 Hz" % f)
    _check(energy == 0.0, "E1 the pre-roll is silence, not stale audio")
    print("   capture stats: %s" % audio.stats)
    _feeding = false
    p.stop()
    audio.queue_free()
    p.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ E2 deck with audio: sync, transport, faults
func _test_e2() -> void:
    var pipe := VHSSignalPipeline.new()
    pipe.fill_parent = false
    pipe.size = Vector2(W, H)
    pipe.manual_stepping = true
    pipe.profile = VHSProfile.preset(&"clean")
    add_child(pipe)
    var src := Image.create(W, H, false, Image.FORMAT_RGBA8)
    src.fill(Color(0.4, 0.4, 0.4))
    pipe.source_texture = ImageTexture.create_from_image(src)
    var deck := VHSDeck.new()
    deck.drive_automatically = false
    deck.tape_seconds = 3.0
    deck.ram_ceiling_mb = 64
    add_child(deck)
    deck.setup(pipe)
    _check(deck.enable_audio(&"Master", null, false, false), "E2 audio enabled on the deck (rate %d)" % deck.audio_rate)
    deck.audio.profile = VHSAudioProfile.preset(&"clean")
    var tape := deck.blank_tape("av")
    _check(tape.buffer.audio_rate == RATE, "E2 new tapes carry an audio track")
    deck.insert_tape(tape)
    deck.transport.command(VHSTransport.Cmd.REC)

    var click_at := 20 * SPF + 700
    var stream := PackedVector2Array()
    stream.resize(SPF * 40)
    for i in stream.size():
        var v := 0.4 * sin(TAU * 1000.0 * float(i) / float(RATE))
        stream[i] = Vector2(v, v)
    stream[click_at] = Vector2(0.95, 0.95)
    for n in 40:
        deck.advance(1.0 / 30.0)
        deck.audio.feed(stream.slice(n * SPF, (n + 1) * SPF))
        pipe.step(2000 + n)
        if n == 20:
            deck.mark("click", {})
        await _settle(3)
    await _settle(4)
    deck.transport.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    var b := deck.buffer
    var all_audio := true
    var all_video := true
    for n in 40:
        all_audio = all_audio and b.has_audio(n)
        all_video = all_video and b.has_frame(n)
    _check(all_audio and all_video, "E2 every recorded frame has both picture and sound")
    _check(deck.audio.stats["chunks_recorded"] == 40 and deck.audio.stats["underruns"] == 0, "E2 40 chunks recorded, no underruns")

    # transport playback: collect what is sent to the speaker
    var out := PackedVector2Array()
    var box := {"total": 0, "marker": -1}  # lambdas copy plain numbers, so share state through a dictionary
    deck.audio.rendered.connect(func(f): out.append_array(f); box["total"] += f.size())
    deck.marker_reached.connect(func(m, _d): if m["id"] == "click": box["marker"] = box["total"])
    deck.transport.command(VHSTransport.Cmd.REWIND)
    for i in 10:
        deck.advance(1.0 / 30.0)
    out.clear()
    box["total"] = 0
    box["marker"] = -1
    _check(deck.transport.state == VHSTransport.State.STOPPED and deck.transport.shown_frame() == 0, "E2 rewound to the start")
    deck.transport.command(VHSTransport.Cmd.PLAY)
    deck.audio.stop_playback()
    for i in 39:
        deck.advance(1.0 / 30.0)
    var heard := -1
    for i in out.size():
        if out[i].x > 0.7:
            heard = i
    var marker_at_total: int = box["marker"]
    print("   click heard at output sample %d (expected %d); marker passed after %d samples" % [heard, click_at, marker_at_total])
    _check(absi(heard - click_at) <= 1, "E2 PLAY: the click comes back at its original time (%d samples off)" % (heard - click_at))
    var f_play := _freq_zc(out.slice(SPF * 5, SPF * 15))
    _check(absf(f_play - 1000.0) < 10.0, "E2 PLAY: the 1 kHz tone plays at %.0f Hz" % f_play)
    _check(marker_at_total > 0 and absf(float(marker_at_total) / SPF - float(click_at) / SPF) <= 1.0, "E2 A/V sync: when the video head passes the marker the audio is within %.2f video frames of the click" % (float(marker_at_total) / SPF - float(click_at) / SPF))

    # pause is silent, shuttle chirps at 8x and still produces real-time output
    deck.transport.command(VHSTransport.Cmd.REWIND)
    for i in 10:
        deck.advance(1.0 / 30.0)
    deck.transport.command(VHSTransport.Cmd.PLAY)
    deck.advance(1.0 / 30.0)
    out.clear()
    deck.transport.command(VHSTransport.Cmd.PAUSE)
    for i in 4:
        deck.advance(1.0 / 30.0)
    var paused_energy := 0.0
    for s in out:
        paused_energy += absf(s.x)
    _check(out.size() == 4 * SPF and paused_energy == 0.0, "E2 PAUSE: %d samples of silence" % out.size())
    out.clear()
    deck.transport.command(VHSTransport.Cmd.FAST_FORWARD)
    deck.advance(1.0 / 30.0)
    deck.advance(1.0 / 30.0)
    var ff := out.slice(SPF, SPF * 2)
    var f_ff := _freq_zc(ff)
    _check(out.size() == 2 * SPF, "E2 FAST_FORWARD: output stays real time (%d samples for 2 ticks)" % out.size())
    _check(f_ff > 6500.0 and f_ff < 9500.0, "E2 FAST_FORWARD: the tone chirps up to %.0f Hz (8x)" % f_ff)

    # the drain rule at deck level, and no output after eject
    deck.transport.command(VHSTransport.Cmd.STOP)
    var drained0: int = deck.audio.stats["drained_frames"]
    deck.audio.feed(stream.slice(0, SPF * 3))
    deck.advance(1.0 / 30.0)
    _check(deck.audio.stats["drained_frames"] - drained0 >= SPF * 3, "E2 audio fed while not recording is drained, not kept (%d frames)" % (deck.audio.stats["drained_frames"] - drained0))
    deck.eject_tape()
    out.clear()
    deck.advance(1.0 / 30.0)
    _check(out.is_empty(), "E2 nothing plays after the tape is ejected")
    deck.queue_free()

    # independent faults: no video frames archived at all, audio still complete
    var deck2 := VHSDeck.new()
    deck2.drive_automatically = false
    add_child(deck2)
    deck2.setup(pipe)
    deck2.enable_audio(&"Master", null, false, false)
    deck2.audio.profile = VHSAudioProfile.preset(&"clean")
    var t2 := VHSTape.from_buffer(VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 0, RATE), "nov", "")
    deck2.insert_tape(t2)
    deck2.transport.command(VHSTransport.Cmd.REC)
    for n in 10:
        deck2.advance(1.0 / 30.0)
        deck2.audio.feed(stream.slice(n * SPF, (n + 1) * SPF))
        pipe.step(2100 + n)
        await _settle(3)
    var audio_ok := 0
    var video_ok := 0
    for n in 10:
        audio_ok += 1 if t2.buffer.has_audio(n) else 0
        video_ok += 1 if t2.buffer.has_frame(n) else 0
    _check(audio_ok == 10 and video_ok == 0, "E2 skipped video does not cost any audio (audio %d/10, video %d/10)" % [audio_ok, video_ok])
    deck2.eject_tape()
    deck2.queue_free()
    pipe.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ E3 playback into a real generator, paced in real time
func _test_e3() -> void:
    var pipe := VHSSignalPipeline.new()
    pipe.fill_parent = false
    pipe.size = Vector2(W, H)
    pipe.manual_stepping = true
    add_child(pipe)
    var deck := VHSDeck.new()
    deck.drive_automatically = false
    add_child(deck)
    deck.setup(pipe)
    deck.tv_mode = true
    _check(deck.enable_audio(&"Master", null, false, true), "E3 audio enabled with its own playback player")
    deck.audio.profile = VHSAudioProfile.preset(&"worn")
    var tape := deck.blank_tape("tv")
    for n in 60:
        var chunk := PackedVector2Array()
        chunk.resize(SPF)
        for i in SPF:
            var v := 0.3 * sin(TAU * 600.0 * float(n * SPF + i) / float(RATE))
            chunk[i] = Vector2(v, v)
        tape.buffer.write_audio(n, VHSAudioFormat.pack(chunk), 0)
        var sec := PackedByteArray()
        sec.resize(VHSTapeBuffer.SECTOR_BYTES)
        tape.buffer.write(n, n, sec, n)
    tape.buffer.audio_offset_samples = 0
    deck.insert_tape(tape)
    deck.transport.command(VHSTransport.Cmd.PLAY)
    var tot := {"n": 0}
    deck.audio.rendered.connect(func(f): tot["n"] += f.size())
    var t0 := Time.get_ticks_msec()
    var last := t0
    while Time.get_ticks_msec() - t0 < 1200:
        await get_tree().process_frame
        var now := Time.get_ticks_msec()
        deck.advance(float(now - last) / 1000.0)
        last = now
    var total: int = tot["n"]
    var elapsed := float(last - t0) / 1000.0
    print("   played for %.2f s: %d frames sent, %d backpressure events, stats %s" % [elapsed, total, deck.audio.stats["backpressure"], deck.audio.stats])
    _check(absf(float(total) / RATE - elapsed) < 0.12, "E3 the generator accepted a real-time stream (%.2f s of audio for %.2f s)" % [float(total) / RATE, elapsed])
    _check(deck.audio.stats["backpressure"] == 0, "E3 the speaker buffer never overflowed")
    deck.queue_free()
    pipe.queue_free()
    await _settle(2)
