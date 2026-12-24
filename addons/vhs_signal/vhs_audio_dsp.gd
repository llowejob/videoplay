class_name VHSAudioDSP
extends RefCounted
## Deterministic tape DSP. Everything is a pure function of (seed, tape frame, sample index), so a replay
## is reproducible. Pure CPU code on PackedVector2Array (stereo float frames), unit-tested numerically.

const M := 0xFFFFFFFF

static var _noise := PackedFloat32Array()


static func pcg(v: int) -> int:
    var state := (v * 747796405 + 2891336453) & M
    var word := (((state >> ((state >> 28) + 4)) ^ state) * 277803737) & M
    return ((word >> 22) ^ word) & M


static func rand01(seed_value: int, a: int, b: int) -> float:
    return float(pcg((seed_value & M) ^ pcg((a + pcg(b & M)) & M))) / 4294967295.0


## 65,536 triangular-distributed noise samples in [-1, 1], identical on every run.
static func noise_table() -> PackedFloat32Array:
    if _noise.is_empty():
        _noise.resize(65536)
        for i in 65536:
            _noise[i] = rand01(12345, i, 1) + rand01(54321, i, 2) - 1.0
    return _noise


static func lowpass_coefficient(cutoff_hz: float, rate: int) -> float:
    if cutoff_hz <= 0.0 or cutoff_hz >= rate * 0.49:
        return 0.0  # bypass
    return 1.0 - exp(-TAU * cutoff_hz / float(rate))


## Record-side chain: high-frequency loss, saturation, tape noise, dropouts. Keeps filter state between chunks.
class RecordChain extends RefCounted:
    var rate: int
    var seed_value: int
    var profile: VHSAudioProfile
    var _lp1 := Vector2.ZERO
    var _lp2 := Vector2.ZERO

    func _init(sample_rate: int, seed_v: int, p: VHSAudioProfile) -> void:
        rate = sample_rate
        seed_value = seed_v
        profile = p

    func reset() -> void:
        _lp1 = Vector2.ZERO
        _lp2 = Vector2.ZERO

    ## Processes one chunk in place and returns the audio fault flags it produced.
    func process(frames: PackedVector2Array, tape_frame: int, generation: int) -> int:
        var flags := 0
        var p := profile
        var g := float(mini(generation, p.max_generation))
        var n := frames.size()
        var cutoff := 0.0
        if p.record_lowpass_hz > 0.0:
            cutoff = maxf(p.min_lowpass_hz, p.record_lowpass_hz - g * p.lowpass_per_generation)
        var a := VHSAudioDSP.lowpass_coefficient(cutoff, rate)
        var noise_amp := p.record_noise + g * p.noise_per_generation
        var tbl := VHSAudioDSP.noise_table()
        var off_l := VHSAudioDSP.pcg(seed_value ^ ((tape_frame * 2654435761) & VHSAudioDSP.M)) & 0xFFFF
        var off_r := (off_l + 31337) & 0xFFFF
        var drop_start := -1
        var drop_len := 0
        var per_chunk := (p.dropouts_per_second + g * p.dropouts_per_second_per_generation) / float(VHSAudioFormat.FPS)
        if per_chunk > 0.0 and VHSAudioDSP.rand01(seed_value + 1, tape_frame, 7) < per_chunk:
            var ms := lerpf(p.dropout_ms_min, p.dropout_ms_max, VHSAudioDSP.rand01(seed_value + 2, tape_frame, 8))
            drop_len = mini(int(ms * 0.001 * rate), n)
            drop_start = int(VHSAudioDSP.rand01(seed_value + 3, tape_frame, 9) * float(maxi(n - drop_len, 1)))
            flags |= VHSAudioFormat.FLAG_DROPOUT
        var edge := maxi(int(0.001 * rate), 1)
        var sat := p.saturation
        for i in n:
            var x := frames[i]
            if sat > 0.0:
                var peak := maxf(absf(x.x), absf(x.y)) * sat
                if peak > 1.2:
                    flags |= VHSAudioFormat.FLAG_CLIPPED
                x = Vector2(tanh(x.x * sat), tanh(x.y * sat)) / sat  # unity small-signal gain, soft ceiling 1/sat
            if a > 0.0:
                _lp1 += (x - _lp1) * a
                _lp2 += (_lp1 - _lp2) * a
                x = _lp2
            if noise_amp > 0.0:
                x += Vector2(tbl[(off_l + i) & 0xFFFF], tbl[(off_r + i) & 0xFFFF]) * noise_amp
            if drop_len > 0 and i >= drop_start - edge and i < drop_start + drop_len + edge:
                var env := 0.0
                if i < drop_start:
                    env = 1.0 - float(i - (drop_start - edge)) / float(edge)
                elif i >= drop_start + drop_len:
                    env = float(i - (drop_start + drop_len)) / float(edge)
                x *= env
            frames[i] = x
        return flags
