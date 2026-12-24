class_name VHSTapeStore
extends RefCounted
## Save / load a VHSTape to disk, in small steps so a big tape never hitches the game.
##
##   var job := VHSTapeStore.begin_save(tape, "user://tapes/attic.vhst")
##   while not job.step(8): await get_tree().process_frame     # 8 records (~0.9 MB) per call
##   if job.error != OK: push_error(job.error_message)
##
## File layout (file version 2, little endian; version 1 files, which have no audio, are still read):
##   "VHST" | u16 file_version | u16 signal_format_version | u32 capacity | u32 sector_bytes | i64 newest
##   u32 video_count | u32 json_len
##   [v2 only] u32 audio_rate | u32 audio_chunk_bytes | i32 audio_offset_samples | u32 audio_count
##   JSON {id,label,write_protected,user_data,markers}
##   video records: i64 frame_no | i64 signal_frame | i32 flags | sector bytes
##   [v2] audio records: i64 frame_no | i32 audio_flags | chunk bytes
##   32 bytes: SHA-256 of everything above (detects truncation and corruption)
## Nothing is compressed: a full 60 s tape is ~208 MB of video + ~10.6 MB of audio (44.1 kHz) on disk.
## A file with an unknown file_version or a different signal format version is refused; there are no migrations yet.

const FILE_VERSION := 2
const MIN_READ_VERSION := 1
const MAGIC := "VHST"


static func begin_save(tape: VHSTape, path: String) -> SaveJob:
    return SaveJob.new(tape, path)


static func begin_load(path: String, ceiling_mb: int = 256) -> LoadJob:
    return LoadJob.new(path, ceiling_mb)


class SaveJob extends RefCounted:
    var error: Error = OK
    var error_message := ""
    var done := false
    var _tape: VHSTape
    var _file: FileAccess
    var _frames: Array[int] = []
    var _audio_frames: Array[int] = []
    var _i := 0
    var _hash := HashingContext.new()

    func _init(tape: VHSTape, path: String) -> void:
        _tape = tape
        var b := tape.buffer
        var o := b.oldest_valid()
        if o >= 0:
            for f in range(o, b.newest_frame() + 1):
                if b.has_frame(f):
                    _frames.append(f)
        if b.audio_rate > 0 and b.newest_audio_frame() >= 0:
            for f in range(maxi(0, b.newest_audio_frame() - b.capacity + 1), b.newest_audio_frame() + 1):
                if b.has_audio(f):
                    _audio_frames.append(f)
        var dir := path.get_base_dir()
        if not DirAccess.dir_exists_absolute(dir):
            DirAccess.make_dir_recursive_absolute(dir)
        _file = FileAccess.open(path, FileAccess.WRITE)
        if _file == null:
            _fail(ERR_FILE_CANT_OPEN, "cannot open %s for writing" % path)
            return
        _hash.start(HashingContext.HASH_SHA256)
        var meta := {"id": tape.id, "label": tape.label, "write_protected": tape.write_protected,
                "user_data": tape.user_data, "markers": b.all_markers()}
        var json := JSON.stringify(meta).to_utf8_buffer()
        _write(MAGIC.to_ascii_buffer())
        _u16(VHSTapeStore.FILE_VERSION)
        _u16(VHSSignalFormat.VERSION)
        _u32(b.capacity)
        _u32(VHSTapeBuffer.SECTOR_BYTES)
        _i64(b.newest_frame())
        _u32(_frames.size())
        _u32(json.size())
        _u32(b.audio_rate)
        _u32(b.audio_chunk_bytes)
        _i32(b.audio_offset_samples)
        _u32(_audio_frames.size())
        _write(json)

    func progress() -> float:
        return 1.0 if done else (float(_i) / float(maxi(_frames.size() + _audio_frames.size(), 1)))

    ## Writes up to max_records records. Returns true when finished (successfully or not; check error).
    func step(max_records: int = 8) -> bool:
        if done:
            return true
        var b := _tape.buffer
        var n := 0
        var total := _frames.size() + _audio_frames.size()
        while _i < total and n < max_records:
            if _i < _frames.size():
                var f := _frames[_i]
                _i64(f)
                _i64(b.signal_frame_of(f))
                _i32(b.flags_of(f))
                _write(b.get_sector(f))
            else:
                var af := _audio_frames[_i - _frames.size()]
                _i64(af)
                _i32(b.audio_flags_of(af))
                _write(b.get_audio(af))
            _i += 1
            n += 1
        if _i >= total:
            _file.store_buffer(_hash.finish())
            _file.close()
            done = true
        return done

    func _fail(code: Error, msg: String) -> void:
        error = code
        error_message = msg
        done = true

    func _write(bytes: PackedByteArray) -> void:
        _hash.update(bytes)
        _file.store_buffer(bytes)

    func _u16(v: int) -> void:
        var b := PackedByteArray()
        b.resize(2)
        b.encode_u16(0, v)
        _write(b)

    func _u32(v: int) -> void:
        var b := PackedByteArray()
        b.resize(4)
        b.encode_u32(0, v)
        _write(b)

    func _i32(v: int) -> void:
        var b := PackedByteArray()
        b.resize(4)
        b.encode_s32(0, v)
        _write(b)

    func _i64(v: int) -> void:
        var b := PackedByteArray()
        b.resize(8)
        b.encode_s64(0, v)
        _write(b)


class LoadJob extends RefCounted:
    var error: Error = OK
    var error_message := ""
    var done := false
    var tape: VHSTape
    var file_version := 0
    var _file: FileAccess
    var _hash := HashingContext.new()
    var _count := 0
    var _audio_count := 0
    var _audio_chunk := 0
    var _i := 0
    var _markers: Array = []

    func _init(path: String, ceiling_mb: int) -> void:
        _file = FileAccess.open(path, FileAccess.READ)
        if _file == null:
            _fail(ERR_FILE_CANT_OPEN, "cannot open %s" % path)
            return
        _hash.start(HashingContext.HASH_SHA256)
        var magic := _read(4)
        if magic.size() != 4 or magic.get_string_from_ascii() != VHSTapeStore.MAGIC:
            _fail(ERR_FILE_UNRECOGNIZED, "not a VHS tape file")
            return
        var head := _read(28)
        if head.size() != 28:
            _fail(ERR_FILE_CORRUPT, "truncated header")
            return
        file_version = head.decode_u16(0)
        var signal_version := head.decode_u16(2)
        var capacity := head.decode_u32(4)
        var sector_bytes := head.decode_u32(8)
        _count = head.decode_u32(20)
        var json_len := head.decode_u32(24)
        if file_version < VHSTapeStore.MIN_READ_VERSION or file_version > VHSTapeStore.FILE_VERSION:
            _fail(ERR_INVALID_DATA, "unsupported tape file version %d (this build reads %d to %d)" % [file_version, VHSTapeStore.MIN_READ_VERSION, VHSTapeStore.FILE_VERSION])
            return
        if signal_version != VHSSignalFormat.VERSION or sector_bytes != VHSTapeBuffer.SECTOR_BYTES:
            _fail(ERR_INVALID_DATA, "tape was recorded with signal format v%d, this build uses v%d" % [signal_version, VHSSignalFormat.VERSION])
            return
        var audio_rate := 0
        var audio_offset := 0
        if file_version >= 2:
            var ah := _read(16)
            if ah.size() != 16:
                _fail(ERR_FILE_CORRUPT, "truncated header")
                return
            audio_rate = ah.decode_u32(0)
            _audio_chunk = ah.decode_u32(4)
            audio_offset = ah.decode_s32(8)
            _audio_count = ah.decode_u32(12)
            if audio_rate > 0 and (not VHSAudioFormat.supported_rate(audio_rate) or _audio_chunk != VHSAudioFormat.chunk_bytes(audio_rate)):
                _fail(ERR_INVALID_DATA, "tape audio format is not supported (rate %d, chunk %d)" % [audio_rate, _audio_chunk])
                return
        if json_len > 16 * 1024 * 1024:
            _fail(ERR_FILE_CORRUPT, "implausible metadata size")
            return
        var json_bytes := _read(json_len)
        if json_bytes.size() != json_len:
            _fail(ERR_FILE_CORRUPT, "truncated metadata")
            return
        var parsed: Variant = JSON.parse_string(json_bytes.get_string_from_utf8())
        if typeof(parsed) != TYPE_DICTIONARY:
            _fail(ERR_FILE_CORRUPT, "unreadable metadata")
            return
        var buf := VHSTapeBuffer.new(float(capacity) / VHSSignalFormat.SIGNAL_FPS, VHSSignalFormat.SIGNAL_FPS, ceiling_mb * 1024 * 1024, 4, audio_rate)
        if buf.capacity != capacity:
            _fail(ERR_OUT_OF_MEMORY, "RAM ceiling of %d MB is too small for this tape (%d frames, fits %d)" % [ceiling_mb, capacity, buf.capacity])
            return
        buf.audio_offset_samples = audio_offset
        tape = VHSTape.from_buffer(buf, str(parsed.get("id", "")), str(parsed.get("label", "")))
        tape.write_protected = bool(parsed.get("write_protected", false))
        tape.user_data = parsed.get("user_data", {})
        _markers = parsed.get("markers", [])

    func progress() -> float:
        return 1.0 if done else (float(_i) / float(maxi(_count + _audio_count, 1)))

    func step(max_records: int = 8) -> bool:
        if done:
            return true
        var n := 0
        var total := _count + _audio_count
        while _i < total and n < max_records:
            if _i < _count:
                var head := _read(20)
                var sector := _read(VHSTapeBuffer.SECTOR_BYTES)
                if head.size() != 20 or sector.size() != VHSTapeBuffer.SECTOR_BYTES:
                    _fail(ERR_FILE_CORRUPT, "truncated sector %d" % _i)
                    return true
                var r := tape.buffer.write(head.decode_s64(0), _i, sector, head.decode_s64(8), head.decode_s32(16))
                if r != VHSTapeBuffer.WriteResult.OK:
                    _fail(ERR_FILE_CORRUPT, "sector %d rejected by the tape buffer" % _i)
                    return true
            else:
                var ah := _read(12)
                var chunk := _read(_audio_chunk)
                if ah.size() != 12 or chunk.size() != _audio_chunk:
                    _fail(ERR_FILE_CORRUPT, "truncated audio record %d" % (_i - _count))
                    return true
                if tape.buffer.write_audio(ah.decode_s64(0), chunk, ah.decode_s32(8)) != VHSTapeBuffer.WriteResult.OK:
                    _fail(ERR_FILE_CORRUPT, "audio record %d rejected by the tape buffer" % (_i - _count))
                    return true
            _i += 1
            n += 1
        if _i >= total:
            var digest := _hash.finish()
            var stored := _file.get_buffer(32)
            if stored != digest:
                _fail(ERR_FILE_CORRUPT, "checksum mismatch: the file is damaged or was truncated")
                return true
            for m in _markers:
                tape.buffer.add_marker(int(m["frame"]), str(m["id"]), m.get("data", {}))
            _file.close()
            done = true
        return done

    func _fail(code: Error, msg: String) -> void:
        error = code
        error_message = msg
        done = true
        tape = null

    func _read(n: int) -> PackedByteArray:
        var b := _file.get_buffer(n)
        _hash.update(b)
        return b
