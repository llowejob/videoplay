class_name VHSTapeAudio
extends Node
## The audio half of a VHSDeck: captures game audio while recording, plays tape audio back.
##
## Recording: an AudioEffectCapture is added to `capture_bus`. Route what the camcorder "hears" through that bus
## (usually Master, or a dedicated world bus). One chunk (rate/30 sample frames) is taken per recorded video frame.
## DRAIN RULE: whenever the deck is not recording the capture FIFO is discarded every tick, so a backlog can never
## build up, spike latency or burst into the next recording.
## Playback: a variable-speed read head follows the tape head (1x play, shuttle chirps, muted pause) and is pushed to
## an AudioStreamGenerator on the player you provide or one created here. Use an AudioStreamPlayer (works) or an
## AudioStreamPlayer2D (works, attenuates by 2D distance). DO NOT use AudioStreamPlayer3D: in Godot 4.5 a generator on a
## 3D player is silent (verified in spikes/audio_3d). For a TV in a 3D room call set_spatial_from_positions() every frame:
## this node applies distance falloff and left/right panning to the samples itself.
## A bus that is captured will re-record the playback (a camcorder hearing a TV): that is the point of tape-in-tape.
##
## A/V sync: the chunk for video frame n is exactly the audio taken at the tick that recorded frame n, delayed by
## `cushion_frames` (stored with the tape and compensated on playback). Output-device latency is not compensated.

signal rendered(frames: PackedVector2Array)   ## every block sent to the speaker (also useful for tests / visualisers)

@export var capture_bus: StringName = &"Master"
@export var profile: VHSAudioProfile = VHSAudioProfile.new():
    set(v):
        profile = v
        if _record_chain:
            _record_chain.profile = v
            _player.profile = v
@export var audio_seed: int = 1
## Pre-roll that absorbs the irregular arrival of mixed audio (stored as the tape's audio offset).
@export var cushion_frames: int = 2048
## If more than this many chunks of audio pile up (the game stalled), the oldest audio is discarded.
@export var max_backlog_chunks: int = 3

var rate := 0
var enabled := false
## Gain applied to what is sent to the speaker (see set_spatial_from_positions).
var spatial_gain := Vector2.ONE
var capture: AudioEffectCapture
var stats := {"chunks_recorded": 0, "underruns": 0, "overruns": 0, "drained_frames": 0, "syncs": 0,
        "backpressure": 0, "skipped_recordings": 0}

var _fifo := PackedVector2Array()
var _feed := PackedVector2Array()
var _test_feed := false
var _rec_active := false
var _first_chunk := true
var _record_chain: VHSAudioDSP.RecordChain
var _player: VHSAudioPlayer
var _gen_pb: AudioStreamGeneratorPlayback
var _carry := 0.0
var _last_state := -1
var _effect_bus := -1


## use_capture = false: audio is supplied with feed() instead of an AudioEffectCapture (tests, offline rendering).
func setup(playback_node: Node = null, use_capture: bool = true, create_playback_player: bool = true) -> bool:
    rate = int(AudioServer.get_mix_rate())
    if not VHSAudioFormat.supported_rate(rate):
        push_warning("VHSTapeAudio: mix rate %d is not divisible by 30; tape audio disabled" % rate)
        return false
    enabled = true
    _record_chain = VHSAudioDSP.RecordChain.new(rate, audio_seed, profile)
    _player = VHSAudioPlayer.new(rate, audio_seed, profile)
    _test_feed = not use_capture
    if use_capture:
        _effect_bus = AudioServer.get_bus_index(capture_bus)
        if _effect_bus < 0:
            push_warning("VHSTapeAudio: no audio bus named '%s'" % capture_bus)
        else:
            capture = AudioEffectCapture.new()
            capture.buffer_length = 0.5
            AudioServer.add_bus_effect(_effect_bus, capture)
    var node := playback_node
    if node is AudioStreamPlayer3D:
        push_warning("VHSTapeAudio: an AudioStreamGenerator is silent on AudioStreamPlayer3D in Godot 4.5. Use an AudioStreamPlayer and set_spatial_from_positions().")
    if node == null and create_playback_player:
        node = AudioStreamPlayer.new()
        add_child(node)
    if node != null:
        if not (node.stream is AudioStreamGenerator):
            var gen := AudioStreamGenerator.new()
            gen.mix_rate = rate
            gen.buffer_length = 0.25
            node.stream = gen
        node.play()
        _gen_pb = node.get_stream_playback()
    return true


func _exit_tree() -> void:
    if capture != null and _effect_bus >= 0 and _effect_bus < AudioServer.bus_count:
        for i in AudioServer.get_bus_effect_count(_effect_bus):
            if AudioServer.get_bus_effect(_effect_bus, i) == capture:
                AudioServer.remove_bus_effect(_effect_bus, i)
                break


## Test / offline hook: supply audio as if it had been captured.
func feed(frames: PackedVector2Array) -> void:
    _feed.append_array(frames)


# ------------------------------------------------------------------ recording
func begin_recording(buffer: VHSTapeBuffer) -> void:
    if not enabled or buffer == null or buffer.audio_rate != rate:
        _rec_active = false
        stats["skipped_recordings"] += 1  # this tape has no audio track (or a different sample rate)
        return
    _discard_pending()
    _fifo = PackedVector2Array()
    _fifo.resize(cushion_frames)  # pre-roll of silence = the constant latency stored with the tape
    buffer.audio_offset_samples = cushion_frames
    _first_chunk = true
    _record_chain.reset()
    _rec_active = true


## Called once per recorded video frame.
func record_chunk(buffer: VHSTapeBuffer, tape_frame: int, generation: int) -> void:
    if not _rec_active:
        return
    var spf := VHSAudioFormat.samples_per_frame(rate)
    _pull()
    var flags := VHSAudioFormat.FLAG_START if _first_chunk else 0
    _first_chunk = false
    if _fifo.size() > spf * max_backlog_chunks + cushion_frames:
        _fifo = _fifo.slice(_fifo.size() - (spf + cushion_frames))  # the game stalled: keep the newest audio
        flags |= VHSAudioFormat.FLAG_OVERRUN_TRIMMED
        stats["overruns"] += 1
    var chunk: PackedVector2Array
    if _fifo.size() >= spf:
        chunk = _fifo.slice(0, spf)
        _fifo = _fifo.slice(spf)
    else:
        chunk = _fifo.duplicate()
        chunk.resize(spf)
        _fifo = PackedVector2Array()
        flags |= VHSAudioFormat.FLAG_UNDERRUN
        stats["underruns"] += 1
    flags |= _record_chain.process(chunk, tape_frame, generation)
    buffer.write_audio(tape_frame, VHSAudioFormat.pack(chunk), flags)
    stats["chunks_recorded"] += 1


## The drain rule. Safe (and cheap) to call every tick while not recording.
func drain() -> void:
    _discard_pending()
    _fifo = PackedVector2Array()
    _rec_active = false


func _discard_pending() -> void:
    var d := _fifo.size() + _feed.size()
    if capture != null:
        d += capture.get_frames_available()
        capture.clear_buffer()
    _feed = PackedVector2Array()
    stats["drained_frames"] += d


func _pull() -> void:
    if _test_feed:
        _fifo.append_array(_feed)
        _feed = PackedVector2Array()
    elif capture != null:
        var n := capture.get_frames_available()
        if n > 0:
            _fifo.append_array(capture.get_buffer(n))


# ------------------------------------------------------------------ playback
func set_spatial(left: float, right: float) -> void:
    spatial_gain = Vector2(left, right)


## Positional sound for a speaker in a 3D room: inverse-distance falloff (unity at ref_distance, silent beyond
## max_distance) and equal-power left/right panning from where the speaker is relative to the listener.
## Straight ahead is -3 dB per ear, hard right is full level in the right ear only. Returns the gains used.
func set_spatial_from_positions(speaker_pos: Vector3, listener: Transform3D, ref_distance: float = 2.0, max_distance: float = 15.0) -> Vector2:
    var local := listener.affine_inverse() * speaker_pos  # Godot cameras look down -Z; +X is the listener's right
    var dist := local.length()
    var gain := 0.0 if dist > max_distance else clampf(ref_distance / maxf(dist, ref_distance), 0.0, 1.0)
    var flat := Vector2(local.x, local.z).length()
    var pan := clampf(local.x / flat, -1.0, 1.0) if flat > 0.001 else 0.0
    var angle := (pan + 1.0) * PI / 4.0
    spatial_gain = Vector2(gain * cos(angle), gain * sin(angle))
    return spatial_gain


func stop_playback() -> void:
    _last_state = -1
    _carry = 0.0


## head_before: tape head (video frames, fractional) at the start of this dt interval.
func update_playback(dt: float, state: int, head_before: float, buffer: VHSTapeBuffer, ff_speed: float = 8.0, rew_speed: float = 8.0) -> void:
    if not enabled or buffer == null or buffer.audio_rate != rate:
        stop_playback()
        return
    var speed := 0.0
    match state:
        VHSTransport.State.PLAY:
            speed = 1.0
        VHSTransport.State.FAST_FORWARD:
            speed = ff_speed
        VHSTransport.State.REWIND:
            speed = -rew_speed
        VHSTransport.State.PAUSE:
            speed = 0.0
        _:
            stop_playback()
            return
    if state != _last_state or absf(_player.frame_position() - head_before) > 2.0:
        if state != _last_state:
            _player.reset_filters()
        _player.seek_frame(head_before)
        stats["syncs"] += 1
    _last_state = state
    _carry += dt * float(rate)
    var n := int(_carry)
    _carry -= float(n)
    if n <= 0:
        return
    if _gen_pb != null:
        n = mini(n, _gen_pb.get_frames_available())
        if n <= 0:
            stats["backpressure"] += 1
            return
    var generation := buffer.generation_for(maxi(int(head_before), 0))
    var frames := _player.render(buffer, n, speed, generation, buffer.audio_offset_samples)
    if spatial_gain != Vector2.ONE:
        for i in frames.size():
            frames[i] *= spatial_gain
    rendered.emit(frames)
    if _gen_pb != null:
        _gen_pb.push_buffer(frames)
