class_name VHSAudioPlayer
extends RefCounted
## Plays tape audio from a VHSTapeBuffer with a variable-speed read head: 1x play, +-8x shuttle (pitched chirps),
## pause (muted), wow and flutter (speed wander), hiss and head loss. Linear-interpolating resampler.
## `pos` is the read position in absolute sample frames of the tape timeline. Deterministic.

var rate: int
var spf: int
var seed_value: int
var profile: VHSAudioProfile
var pos := 0.0
var stats := {"missing_chunks": 0, "rendered_frames": 0}

var _n := 0
var _lp1 := Vector2.ZERO
var _lp2 := Vector2.ZERO
var _chunks: Dictionary = {}
var _buffer_ref: VHSTapeBuffer


func _init(sample_rate: int, seed_v: int, p: VHSAudioProfile) -> void:
    rate = sample_rate
    spf = VHSAudioFormat.samples_per_frame(sample_rate)
    seed_value = seed_v
    profile = p


func seek_frame(frame_pos: float) -> void:
    pos = frame_pos * float(spf)


func frame_position() -> float:
    return pos / float(spf)


func reset_filters() -> void:
    _lp1 = Vector2.ZERO
    _lp2 = Vector2.ZERO
    _chunks.clear()


func _chunk(buffer: VHSTapeBuffer, idx: int) -> PackedVector2Array:
    if buffer != _buffer_ref:
        _buffer_ref = buffer
        _chunks.clear()
    if _chunks.has(idx):
        return _chunks[idx]
    var bytes := buffer.get_audio(idx) if idx >= 0 else PackedByteArray()
    var out: PackedVector2Array
    if bytes.is_empty():
        out = PackedVector2Array()
        out.resize(spf)
        if idx >= 0:
            stats["missing_chunks"] += 1
    else:
        out = VHSAudioFormat.unpack(bytes)
    if _chunks.size() > 6:
        _chunks.clear()
    _chunks[idx] = out
    return out


func _sample(buffer: VHSTapeBuffer, i: int) -> Vector2:
    var c := floori(float(i) / float(spf))
    return _chunk(buffer, c)[i - c * spf]


## speed: +1 play, +-N shuttle, 0 pause. offset_samples: the recording latency stored with the tape.
func render(buffer: VHSTapeBuffer, n_out: int, speed: float, generation: int, offset_samples: int = 0) -> PackedVector2Array:
    var out := PackedVector2Array()
    out.resize(n_out)
    var p := profile
    var g := float(mini(generation, p.max_generation))
    var shuttle := absf(speed) > 1.5
    var tbl := VHSAudioDSP.noise_table()
    var hiss_amp := p.hiss + g * p.hiss_per_generation
    var cutoff := p.shuttle_lowpass_hz if shuttle else p.playback_lowpass_hz
    var a := VHSAudioDSP.lowpass_coefficient(cutoff, rate)
    var gain := p.shuttle_gain if shuttle else 1.0
    var nz := VHSAudioDSP.pcg(seed_value) & 0xFFFF
    var paused := speed == 0.0
    for i in n_out:
        var k := _n + i
        var y := Vector2.ZERO
        if not paused:
            var wf := 1.0
            if not shuttle:
                wf += p.wow_depth * sin(TAU * p.wow_hz * float(k) / float(rate)) + p.flutter_depth * sin(TAU * p.flutter_hz * float(k) / float(rate) + 1.7)
            var idx := pos + float(offset_samples)
            var i0 := floori(idx)
            var frac := idx - float(i0)
            y = _sample(buffer, i0).lerp(_sample(buffer, i0 + 1), frac) * gain
            pos += speed * wf
        elif p.mute_on_pause:
            y = Vector2.ZERO
        if a > 0.0:
            _lp1 += (y - _lp1) * a
            _lp2 += (_lp1 - _lp2) * a
            y = _lp2
        var h := hiss_amp
        if shuttle:
            h += p.shuttle_noise
        if paused:
            h *= 0.5
        if h > 0.0:
            var t0 := tbl[(nz + k) & 0xFFFF]
            var t1 := tbl[(nz + k + 1) & 0xFFFF]
            var t2 := tbl[(nz + k + 40000) & 0xFFFF]
            var t3 := tbl[(nz + k + 40001) & 0xFFFF]
            y += Vector2(t1 - t0, t3 - t2) * (0.5 * h)  # differenced noise: hiss, not rumble
        out[i] = y
    _n += n_out
    stats["rendered_frames"] += n_out
    return out
