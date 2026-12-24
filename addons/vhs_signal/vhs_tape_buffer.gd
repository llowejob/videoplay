class_name VHSTapeBuffer
extends RefCounted
## Rolling RAM tape: one sector per signal frame, indexed by tape frame number (slot = n % capacity).
## Pure CPU logic (no rendering), fully unit-tested. Stores the ENCODED signal (115,200 B per frame
## in the packed layout of vhs_repack.gdshader), never RGBA8 pictures.
##
## Memory budget (see allocation_table()): payload + metadata arrays + staging pool + a conservative
## estimate for container overhead. The capacity is clamped so the total never exceeds ram_ceiling_bytes.

const SECTOR_BYTES := 115200         # = VHSSignalFormat.RAW_FRAME_BYTES; 450 x 256 B so already 256-aligned
const META_BYTES_PER_SLOT := 28      # frame_no i64 + seq i64 + signal_frame i64 + flags i32
const SLOT_OVERHEAD_EST := 64        # Variant/array bookkeeping per slot (estimate, not measured)
const AUDIO_META_BYTES_PER_SLOT := 12  # audio frame_no i64 + audio flags i32

enum WriteResult { OK, BAD_SIZE, STALE, BAD_FRAME }

var capacity: int
var requested_frames: int
var ram_ceiling_bytes: int
var max_inflight: int
## Tape audio (0 = this tape has no audio). Same slots as the video: chunk n belongs to video frame n.
var audio_rate: int = 0
var audio_chunk_bytes: int = 0
## Recording latency in sample frames; playback reads this far ahead so audio lines up with the picture.
var audio_offset_samples: int = 0
var stats := {"written": 0, "overwritten": 0, "duplicates": 0, "rejected_size": 0, "rejected_stale": 0, "skipped": 0}

var _sectors: Array = []
var _frame_no := PackedInt64Array()
var _seq := PackedInt64Array()
var _signal_frame := PackedInt64Array()
var _flags := PackedInt32Array()
var _newest := -1
## Event markers stamped by game code while recording: frame_no -> Array of {"id": String, "data": Dictionary}.
var _markers: Dictionary = {}
var _audio: Array = []
var _audio_frame_no := PackedInt64Array()
var _audio_flags := PackedInt32Array()
var _audio_newest := -1


func _init(seconds: float = 60.0, fps: int = 30, ceiling_bytes: int = 256 * 1024 * 1024, inflight: int = 4, audio_rate_hz: int = 0) -> void:
    ram_ceiling_bytes = ceiling_bytes
    max_inflight = inflight
    audio_rate = audio_rate_hz
    audio_chunk_bytes = VHSAudioFormat.chunk_bytes(audio_rate_hz) if audio_rate_hz > 0 else 0
    requested_frames = int(round(seconds * fps))
    var staging := inflight * SECTOR_BYTES
    var per_slot := SECTOR_BYTES + META_BYTES_PER_SLOT + SLOT_OVERHEAD_EST
    if audio_rate > 0:
        per_slot += audio_chunk_bytes + AUDIO_META_BYTES_PER_SLOT
    var fit := maxi(0, (ceiling_bytes - staging) / per_slot)
    capacity = mini(requested_frames, fit)
    assert(capacity > 0, "RAM ceiling too small for even one sector")
    _sectors.resize(capacity)
    for i in capacity:
        _sectors[i] = PackedByteArray()
    _frame_no.resize(capacity)
    _frame_no.fill(-1)
    _seq.resize(capacity)
    _seq.fill(-1)
    _signal_frame.resize(capacity)
    _signal_frame.fill(-1)
    _flags.resize(capacity)
    if audio_rate > 0:
        _audio.resize(capacity)
        for i in capacity:
            _audio[i] = PackedByteArray()
        _audio_frame_no.resize(capacity)
        _audio_frame_no.fill(-1)
        _audio_flags.resize(capacity)


## Exact byte accounting. "container_overhead_est" is an estimate; everything else is exact.
func allocation_table() -> Dictionary:
    var payload := capacity * SECTOR_BYTES
    var meta := capacity * META_BYTES_PER_SLOT
    var overhead := capacity * SLOT_OVERHEAD_EST
    var staging := max_inflight * SECTOR_BYTES
    var audio_payload := capacity * audio_chunk_bytes
    var audio_meta := capacity * AUDIO_META_BYTES_PER_SLOT if audio_rate > 0 else 0
    return {
        "capacity_frames": capacity,
        "requested_frames": requested_frames,
        "clamped_by_ceiling": capacity < requested_frames,
        "sector_bytes": SECTOR_BYTES,
        "sector_header_bytes": 0,
        "sector_alignment": 256,
        "video_payload": payload,
        "tape_sector_metadata": meta,
        "container_overhead_est": overhead,
        "gpu_to_cpu_staging_max_inflight": staging,
        "audio_rate": audio_rate,
        "audio_chunk_bytes": audio_chunk_bytes,
        "audio_ring": audio_payload,
        "audio_metadata": audio_meta,
        "fault_metadata": capacity * 4,  # the flags column (already inside tape_sector_metadata)
        "total": payload + meta + overhead + staging + audio_payload + audio_meta,
        "ram_ceiling": ram_ceiling_bytes,
    }


func newest_frame() -> int:
    return _newest


func generation_for(frame_no: int) -> int:
    return frame_no / capacity  # how many laps of the tape this frame is on


func has_frame(frame_no: int) -> bool:
    if frame_no < 0 or frame_no > _newest or frame_no <= _newest - capacity:
        return false
    return _frame_no[frame_no % capacity] == frame_no


func get_sector(frame_no: int) -> PackedByteArray:
    if not has_frame(frame_no):
        return PackedByteArray()
    return _sectors[frame_no % capacity]


func signal_frame_of(frame_no: int) -> int:
    return _signal_frame[frame_no % capacity] if has_frame(frame_no) else -1


func flags_of(frame_no: int) -> int:
    return _flags[frame_no % capacity] if has_frame(frame_no) else 0


## First frame that is still on the tape (skipped frames can leave holes), or -1 if empty.
func oldest_valid() -> int:
    if _newest < 0:
        return -1
    var f := maxi(0, _newest - capacity + 1)
    while f <= _newest and not has_frame(f):
        f += 1
    return f if f <= _newest else -1


func next_frame_no() -> int:
    return _newest + 1


## Audio chunk for one video frame. Independent of the video sector: either can exist without the other.
func write_audio(frame_no: int, bytes: PackedByteArray, flags: int = 0) -> WriteResult:
    if audio_rate <= 0 or frame_no < 0:
        return WriteResult.BAD_FRAME
    if bytes.size() != audio_chunk_bytes:
        return WriteResult.BAD_SIZE
    if _audio_newest >= 0 and frame_no <= _audio_newest - capacity:
        return WriteResult.STALE
    var slot := frame_no % capacity
    _audio[slot] = bytes
    _audio_frame_no[slot] = frame_no
    _audio_flags[slot] = flags
    _audio_newest = maxi(_audio_newest, frame_no)
    return WriteResult.OK


func has_audio(frame_no: int) -> bool:
    if audio_rate <= 0 or frame_no < 0 or frame_no > _audio_newest or frame_no <= _audio_newest - capacity:
        return false
    return _audio_frame_no[frame_no % capacity] == frame_no


func get_audio(frame_no: int) -> PackedByteArray:
    return _audio[frame_no % capacity] if has_audio(frame_no) else PackedByteArray()


func audio_flags_of(frame_no: int) -> int:
    return _audio_flags[frame_no % capacity] if has_audio(frame_no) else 0


func newest_audio_frame() -> int:
    return _audio_newest


func note_skipped() -> void:
    stats["skipped"] += 1


## Writes one completed sector. Out-of-order completion is fine; anything older than the window is rejected.
func write(frame_no: int, seq: int, bytes: PackedByteArray, signal_frame: int, flags: int = 0) -> WriteResult:
    if frame_no < 0:
        return WriteResult.BAD_FRAME
    if bytes.size() != SECTOR_BYTES:
        stats["rejected_size"] += 1
        return WriteResult.BAD_SIZE
    if _newest >= 0 and frame_no <= _newest - capacity:
        stats["rejected_stale"] += 1
        return WriteResult.STALE
    var slot := frame_no % capacity
    var old := _frame_no[slot]
    if old == frame_no:
        stats["duplicates"] += 1
    elif old >= 0:
        stats["overwritten"] += 1   # a completed older sector is replaced (oldest first, by construction)
        _markers.erase(old)
    _sectors[slot] = bytes
    _frame_no[slot] = frame_no
    _seq[slot] = seq
    _signal_frame[slot] = signal_frame
    _flags[slot] = flags
    _newest = maxi(_newest, frame_no)
    stats["written"] += 1
    _prune_markers()
    return WriteResult.OK


## Stamp a game event onto the tape at a frame. Markers older than the tape window are dropped with the footage.
func add_marker(frame_no: int, marker_id: String, data: Dictionary = {}) -> bool:
    if frame_no < 0 or (_newest >= 0 and frame_no <= _newest - capacity):
        return false
    if not _markers.has(frame_no):
        _markers[frame_no] = []
    _markers[frame_no].append({"id": marker_id, "data": data.duplicate(true)})
    return true


func markers_at(frame_no: int) -> Array:
    var out: Array = []
    for m in _markers.get(frame_no, []):
        out.append({"frame": frame_no, "id": m["id"], "data": m["data"].duplicate(true)})
    return out


## Markers with lo <= frame <= hi, sorted by frame (then insertion order).
func markers_in(lo: int, hi: int) -> Array:
    var frames: Array = []
    for f in _markers:
        if f >= lo and f <= hi:
            frames.append(f)
    frames.sort()
    var out: Array = []
    for f in frames:
        out.append_array(markers_at(f))
    return out


func all_markers() -> Array:
    if _markers.is_empty():
        return []
    var lo := 2147483647
    var hi := -1
    for f in _markers:
        lo = mini(lo, f)
        hi = maxi(hi, f)
    return markers_in(lo, hi)


func _prune_markers() -> void:
    var dead: Array = []
    for f in _markers:
        if f <= _newest - capacity:
            dead.append(f)
    for f in dead:
        _markers.erase(f)


func status() -> Dictionary:
    var used := 0
    for i in capacity:
        if _frame_no[i] >= 0 and _frame_no[i] > _newest - capacity:
            used += 1
    return {
        "capacity": capacity,
        "used": used,
        "utilisation": float(used) / float(capacity),
        "newest": _newest,
        "oldest": oldest_valid(),
        "stats": stats.duplicate(),
    }
