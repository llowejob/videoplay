class_name VHSDeck
extends Node
## A virtual VCR wired to one VHSSignalPipeline: transport + removable tapes + recorder + playback + markers.
##
##   var deck := VHSDeck.new(); add_child(deck); deck.setup(vhs_pipeline)
##   deck.insert_tape(deck.blank_tape())          # or a tape you ejected from another deck, or loaded from disk
##   deck.transport.command(VHSTransport.Cmd.REC)
##   deck.mark("door_opened", {"room": "attic"})  # stamp a game event onto the tape being recorded
##   var tape := deck.eject_tape()                # hand the tape to the game (shelf, inventory, another deck...)
##
## TV mode (a deck whose pipeline only feeds a texture, e.g. the screen of a TV mesh):
##   deck.tv_mode = true  -> no capture is rendered, the screen shows "no signal" unless a tape is playing,
##                           and the deck does not touch the pipeline's visibility.
## Video only (audio is a later layer). The live display is never blocked by recording.

signal playback_frame_shown(tape_frame: int)
## A marker was passed by the tape head. direction = +1 (play / fast forward) or -1 (rewind).
signal marker_reached(marker: Dictionary, direction: int)
signal tape_inserted(tape: VHSTape)
signal tape_ejected(tape: VHSTape)

@export var tape_seconds: float = 60.0   ## length of tapes made by blank_tape()
@export var ram_ceiling_mb: int = 256
@export var shuttle_artefacts: bool = true
@export var tv_mode: bool = false:
    set(v):
        tv_mode = v
        if pipeline:
            pipeline.capture_enabled = not v

var pipeline: VHSSignalPipeline
var recorder: VHSTapeRecorder
var audio: VHSTapeAudio     ## null until enable_audio()
var audio_rate := 0         ## sample rate of tapes made by blank_tape() (0 = no audio track)
var transport := VHSTransport.new()
var tape: VHSTape            ## the tape in the mechanism, or null
var buffer: VHSTapeBuffer    ## tape.buffer, or null
var drive_automatically := true  # tests set this false and call advance() themselves

var _last_shown := -1
var _pause_ticks := 0

const _SHUTTLE := {
    &"tracking_rate": 1.0, &"tracking_amount_px": 22.0, &"tracking_height_lines": 70.0,
    &"tracking_snow": 0.55, &"timebase_jitter_px": 3.2, &"headswitch_lines": 12.0,
    &"headswitch_noise": 0.5, &"hue_drift_deg": 10.0,
}
const _PAUSE := {&"tracking_rate": 1.0, &"tracking_amount_px": 6.0, &"tracking_height_lines": 30.0, &"tracking_snow": 0.45, &"timebase_jitter_px": 1.5}


func setup(p: VHSSignalPipeline) -> void:
    pipeline = p
    recorder = VHSTapeRecorder.new()
    add_child(recorder)
    recorder.attach(pipeline, null)
    pipeline.capture_enabled = not tv_mode


func blank_tape(tape_id: String = "", label: String = "") -> VHSTape:
    return VHSTape.new(tape_seconds, ram_ceiling_mb, tape_id, label, audio_rate)


## Add tape audio. capture_bus: the bus the camcorder "hears". playback_node: an AudioStreamPlayer/2D/3D that will play
## the tape (e.g. on a TV mesh); if null one is created on Master. Call before blank_tape() so new tapes get an audio track.
## use_capture = false takes audio from audio.feed() instead (tests). Returns false if the mix rate is unsupported.
func enable_audio(capture_bus: StringName = &"Master", playback_node: Node = null, use_capture: bool = true, create_playback_player: bool = true) -> bool:
    audio = VHSTapeAudio.new()
    audio.capture_bus = capture_bus
    add_child(audio)
    if not audio.setup(playback_node, use_capture, create_playback_player):
        audio.queue_free()
        audio = null
        return false
    audio_rate = audio.rate
    recorder.tape_frame_started.connect(_on_tape_frame_started)
    return true


func _on_tape_frame_started(tape_frame: int, _signal_frame: int) -> void:
    if audio != null and buffer != null:
        audio.record_chunk(buffer, tape_frame, buffer.generation_for(tape_frame))


## Put a tape in. Returns false if a tape is already in the mechanism (eject it first).
func insert_tape(t: VHSTape) -> bool:
    if tape != null or transport.state != VHSTransport.State.EJECT:
        return false
    tape = t
    buffer = t.buffer
    recorder.set_buffer(buffer)
    transport.set_write_enabled(not t.write_protected)
    transport.set_tape_range(buffer.oldest_valid(), buffer.newest_frame())
    if not transport.command(VHSTransport.Cmd.INSERT):
        tape = null
        buffer = null
        recorder.set_buffer(null)
        return false
    _last_shown = -1
    tape_inserted.emit(t)
    return true


## Take the tape out (from any transport state) and return it. Frames still being read back keep writing
## to this tape, not to the next one.
func eject_tape() -> VHSTape:
    if tape == null:
        return null
    transport.command(VHSTransport.Cmd.EJECT)
    recorder.recording = false
    recorder.set_buffer(null)
    if audio != null:
        audio.drain()
        audio.stop_playback()
    if pipeline.is_playback():
        pipeline.playback_end()
    pipeline.decoder_overrides = {}
    var t := tape
    tape = null
    buffer = null
    _last_shown = -1
    tape_ejected.emit(t)
    return t


## Stamp a game event at the frame being recorded. Only works while recording.
func mark(marker_id: String, data: Dictionary = {}) -> bool:
    if buffer == null or not recorder.recording:
        return false
    return buffer.add_marker(recorder.last_tape_frame(), marker_id, data)


func _process(delta: float) -> void:
    if drive_automatically:
        advance(delta)


func advance(dt: float) -> void:
    transport.set_tape_range(buffer.oldest_valid() if buffer else -1, buffer.newest_frame() if buffer else -1)
    var prev := transport.shown_frame()
    var prev_state := transport.state
    var prev_head := transport.playhead
    transport.tick(dt)
    var was_recording := recorder.recording
    recorder.recording = transport.archiving()
    if audio != null:
        if recorder.recording and not was_recording:
            audio.begin_recording(buffer)
        elif not recorder.recording:
            audio.drain()  # the drain rule: nothing accumulates unless we are recording
        audio.update_playback(dt, transport.state, prev_head, buffer, transport.ff_speed, transport.rew_speed)
    _emit_markers(prev, transport.shown_frame(), prev_state)
    var d := transport.display()
    if not tv_mode:
        pipeline.visible = d != VHSTransport.Display.OFF
    if tv_mode:
        pipeline.set_blank(0.0 if d == VHSTransport.Display.PLAYBACK else 1.0)
    if d == VHSTransport.Display.PLAYBACK:
        _show_tape()
    else:
        if pipeline.is_playback():
            pipeline.playback_end()
        pipeline.decoder_overrides = {}
        _last_shown = -1


func _emit_markers(prev: int, cur: int, prev_state: VHSTransport.State) -> void:
    if buffer == null or cur == prev:
        return
    if not (prev_state in [VHSTransport.State.PLAY, VHSTransport.State.REWIND, VHSTransport.State.FAST_FORWARD]):
        return
    var dir := 1 if cur > prev else -1
    for m in buffer.markers_in(mini(prev, cur), maxi(prev, cur)):
        if (dir > 0 and m["frame"] > prev) or (dir < 0 and m["frame"] < prev):
            marker_reached.emit(m, dir)


func _show_tape() -> void:
    var st := transport.state
    var f := transport.shown_frame()
    if buffer == null or not buffer.has_frame(f):
        return  # a hole (skipped frame): hold what is on screen
    pipeline.decoder_overrides = {}
    if shuttle_artefacts and (st == VHSTransport.State.REWIND or st == VHSTransport.State.FAST_FORWARD):
        pipeline.decoder_overrides = _SHUTTLE
    elif shuttle_artefacts and st == VHSTransport.State.PAUSE:
        pipeline.decoder_overrides = _PAUSE
    if f != _last_shown:
        pipeline.playback_load_packed(buffer.get_sector(f), buffer.signal_frame_of(f))
        _last_shown = f
        _pause_ticks = 0
        playback_frame_shown.emit(f)
    elif st == VHSTransport.State.PAUSE:
        _pause_ticks += 1  # the picture is frozen but the artefacts keep moving
        pipeline.playback_set_decode_frame(buffer.signal_frame_of(f) + _pause_ticks)
