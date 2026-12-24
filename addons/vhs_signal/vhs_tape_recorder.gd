class_name VHSTapeRecorder
extends Node
## Archives the live signal into a VHSTapeBuffer using ASYNCHRONOUS GPU readback.
##  - never blocks: if the in-flight pool is full the frame is skipped and counted (live display unaffected)
##  - every request carries a sequence number; completions may arrive late or out of order
##  - cancel_inflight() invalidates pending requests (their data is dropped, not written)
##  - tape wear (generation loss) is applied to the encoder at record time

signal frame_archived(tape_frame: int)
signal frame_skipped(tape_frame: int)
## A new tape frame began recording (emitted even if its video later gets skipped). Audio is captured here.
signal tape_frame_started(tape_frame: int, signal_frame: int)

@export var max_inflight: int = 4
@export var wear: VHSTapeWear = VHSTapeWear.new()

var pipeline: VHSSignalPipeline
var buffer: VHSTapeBuffer
var recording := false:
    set(v):
        if recording and not v:
            _pending_tick = -1
        recording = v
        if pipeline:
            pipeline.set_recording_enabled(v)
            if not v:
                pipeline.encoder_overrides = {}
var stats := {"requested": 0, "completed": 0, "skipped_inflight": 0, "request_errors": 0,
        "out_of_order": 0, "cancelled": 0, "size_mismatch": 0, "stale": 0}

var _inflight := {}            # seq -> tape frame
var _seq := 0
var _epoch := 0
var _last_done_seq := -1
var _next_tape_frame := 0
var _pending_tick := -1        # signal frame rendered this frame, to be read back at frame_post_draw
var _pending_tape_frame := -1


func attach(p: VHSSignalPipeline, b: VHSTapeBuffer = null) -> void:
    pipeline = p
    set_buffer(b)
    pipeline.signal_will_tick.connect(_on_will_tick)
    pipeline.signal_ticked.connect(_on_ticked)
    RenderingServer.frame_post_draw.connect(_on_post_draw)


## Switch tapes. Requests already in flight keep writing to the tape they were issued for.
func set_buffer(b: VHSTapeBuffer) -> void:
    buffer = b
    _pending_tick = -1
    if b != null:
        max_inflight = b.max_inflight
        _next_tape_frame = b.next_frame_no()


## The tape frame most recently (or next to be) recorded: where a marker stamped now belongs.
func last_tape_frame() -> int:
    return maxi(_next_tape_frame - 1, 0)


func inflight_count() -> int:
    return _inflight.size()


func cancel_inflight() -> void:
    _epoch += 1


func _on_will_tick(signal_frame: int) -> void:
    if not recording or buffer == null:
        return
    if wear != null:
        pipeline.encoder_overrides = wear.overrides(pipeline.profile, buffer.generation_for(_next_tape_frame))


func _on_ticked(signal_frame: int) -> void:
    if not recording or buffer == null or pipeline.is_playback():
        return
    _pending_tick = signal_frame
    _pending_tape_frame = _next_tape_frame
    _next_tape_frame += 1  # tape time advances per signal frame even if this frame ends up skipped
    tape_frame_started.emit(_pending_tape_frame, signal_frame)


func _on_post_draw() -> void:
    # The packed viewport has been rendered this frame; the copy is queued behind it.
    if _pending_tick < 0:
        return
    var signal_frame := _pending_tick
    var tape_frame := _pending_tape_frame
    _pending_tick = -1
    _request(tape_frame, signal_frame)


func _request(tape_frame: int, signal_frame: int) -> void:
    if buffer == null:
        return
    if _inflight.size() >= max_inflight:
        stats["skipped_inflight"] += 1
        buffer.note_skipped()
        frame_skipped.emit(tape_frame)
        return
    var rd := RenderingServer.get_rendering_device()
    if rd == null:
        stats["request_errors"] += 1
        return
    var rs_tex := RenderingServer.viewport_get_texture(pipeline.get_packed_viewport_rid())
    var rd_tex := RenderingServer.texture_get_rd_texture(rs_tex)  # re-resolved every request (RIDs can change)
    var seq := _seq
    _seq += 1
    var err := rd.texture_get_data_async(rd_tex, 0, _on_data.bind(seq, tape_frame, signal_frame, _epoch, buffer))
    if err != OK:
        stats["request_errors"] += 1
        return
    _inflight[seq] = tape_frame
    stats["requested"] += 1


func _on_data(data: PackedByteArray, seq: int, tape_frame: int, signal_frame: int, epoch: int, target: VHSTapeBuffer) -> void:
    _inflight.erase(seq)
    if epoch != _epoch:
        stats["cancelled"] += 1
        return
    if seq < _last_done_seq:
        stats["out_of_order"] += 1
    _last_done_seq = maxi(_last_done_seq, seq)
    var r := target.write(tape_frame, seq, data, signal_frame)
    match r:
        VHSTapeBuffer.WriteResult.OK:
            stats["completed"] += 1
            frame_archived.emit(tape_frame)
        VHSTapeBuffer.WriteResult.BAD_SIZE:
            stats["size_mismatch"] += 1
        VHSTapeBuffer.WriteResult.STALE:
            stats["stale"] += 1
