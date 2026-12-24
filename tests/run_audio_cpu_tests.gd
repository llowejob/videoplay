extends SceneTree
## Layer 3 (audio) tests that need no GPU: format, tape audio ring, disk format v2, the tape DSP measured numerically,
## the VHSTapeAudio record logic (fed synthetically) including the drain rule and A/V sync, and DSP CPU cost.
##   godot --headless --path . -s res://tests/run_audio_cpu_tests.gd

const RATE := 44100
const SPF := 1470

var _fails: Array[String] = []
var _passes := 0


func _init() -> void:
    _test_format()
    _test_buffer_audio()
    _test_store_v2()
    _test_record_chain()
    _test_player()
    _test_tape_audio_logic()
    _test_spatial()
    _test_cost()
    print("---- audio cpu tests: %d passed, %d failed" % [_passes, _fails.size()])
    for f in _fails:
        print("FAIL: ", f)
    quit(1 if not _fails.is_empty() else 0)


func _check(cond: bool, msg: String) -> void:
    if cond:
        _passes += 1
    else:
        _fails.append(msg)
        print("FAIL ", msg)


# ------------------------------------------------------------------ signal helpers
func _sine(freq: float, n: int, amp: float = 0.5, phase_samples: int = 0) -> PackedVector2Array:
    var out := PackedVector2Array()
    out.resize(n)
    for i in n:
        var v := amp * sin(TAU * freq * float(i + phase_samples) / float(RATE))
        out[i] = Vector2(v, v)
    return out


func _silence(n: int) -> PackedVector2Array:
    var out := PackedVector2Array()
    out.resize(n)
    return out


func _rms(f: PackedVector2Array, from: int = 0, to: int = -1) -> float:
    var end := f.size() if to < 0 else to
    var s := 0.0
    for i in range(from, end):
        s += f[i].x * f[i].x
    return sqrt(s / float(maxi(end - from, 1)))


func _amp_at(f: PackedVector2Array, freq: float, from: int, to: int) -> float:
    var re := 0.0
    var im := 0.0
    for i in range(from, to):
        re += f[i].x * cos(TAU * freq * float(i) / float(RATE))
        im += f[i].x * sin(TAU * freq * float(i) / float(RATE))
    return 2.0 * sqrt(re * re + im * im) / float(to - from)


func _freq_zc(f: PackedVector2Array, from: int = 0, to: int = -1) -> float:
    var end := f.size() if to < 0 else to
    var first := -1.0
    var last := -1.0
    var count := 0
    for i in range(maxi(from, 1), end):
        var a := f[i - 1].x
        var b := f[i].x
        if a < 0.0 and b >= 0.0:
            var t := float(i - 1) + (-a) / (b - a)
            if first < 0.0:
                first = t
            last = t
            count += 1
    return float(count - 1) * float(RATE) / (last - first) if count >= 2 else 0.0


func _chain(p: VHSAudioProfile, seed_value: int = 5) -> VHSAudioDSP.RecordChain:
    return VHSAudioDSP.RecordChain.new(RATE, seed_value, p)


## Run a signal through a record chain chunk by chunk (state carries over); returns the output.
func _through(chain: VHSAudioDSP.RecordChain, sig: PackedVector2Array, generation: int = 0, first_frame: int = 0) -> PackedVector2Array:
    var out := PackedVector2Array()
    var k := 0
    while k * SPF < sig.size():
        var chunk := sig.slice(k * SPF, mini((k + 1) * SPF, sig.size()))
        chain.process(chunk, first_frame + k, generation)
        out.append_array(chunk)
        k += 1
    return out


func _only(p: VHSAudioProfile) -> VHSAudioProfile:  # everything off; callers switch on one thing
    return VHSAudioProfile.preset(&"clean")


func _tape_with(sig: PackedVector2Array) -> VHSTapeBuffer:
    var frames := ceili(float(sig.size()) / float(SPF))
    var b := VHSTapeBuffer.new(float(frames + 2) / 30.0, 30, 256 * 1024 * 1024, 4, RATE)
    for k in frames:
        var chunk := sig.slice(k * SPF, mini((k + 1) * SPF, sig.size()))
        chunk.resize(SPF)
        b.write_audio(k, VHSAudioFormat.pack(chunk), 0)
    return b


# ------------------------------------------------------------------ format
func _test_format() -> void:
    _check(VHSAudioFormat.samples_per_frame(44100) == 1470 and VHSAudioFormat.samples_per_frame(48000) == 1600, "samples per video frame: 1470 at 44.1 kHz, 1600 at 48 kHz")
    _check(VHSAudioFormat.chunk_bytes(44100) == 5880, "chunk is 5,880 bytes at 44.1 kHz")
    _check(VHSAudioFormat.supported_rate(44100) and VHSAudioFormat.supported_rate(48000) and not VHSAudioFormat.supported_rate(44101) and not VHSAudioFormat.supported_rate(0), "only rates divisible by 30 are supported")
    var sig := _sine(997.0, 3000, 0.9)
    var back := VHSAudioFormat.unpack(VHSAudioFormat.pack(sig))
    var maxerr := 0.0
    for i in sig.size():
        maxerr = maxf(maxerr, absf(sig[i].x - back[i].x))
    _check(maxerr < 3e-5, "int16 pack/unpack round trip error %s" % String.num_scientific(maxerr))
    var clamped := VHSAudioFormat.unpack(VHSAudioFormat.pack(PackedVector2Array([Vector2(2.0, -2.0)])))
    _check(absf(clamped[0].x - 1.0) < 1e-4 and absf(clamped[0].y + 1.0) < 1e-4, "out-of-range samples are clamped, not wrapped")


# ------------------------------------------------------------------ tape audio ring
func _test_buffer_audio() -> void:
    var plain := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)
    _check(plain.write_audio(0, PackedByteArray(), 0) == VHSTapeBuffer.WriteResult.BAD_FRAME and not plain.has_audio(0), "a tape without an audio track refuses audio")
    var b := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4, RATE)
    _check(b.audio_chunk_bytes == 5880 and b.capacity == 10, "audio tape: chunk 5,880 B, 10 slots")
    var chunk := PackedByteArray()
    chunk.resize(5880)
    for n in 25:
        chunk.fill(n)
        _check(b.write_audio(n, chunk.duplicate(), n % 4) == VHSTapeBuffer.WriteResult.OK, "audio write %d" % n)
    _check(b.has_audio(24) and b.has_audio(15) and not b.has_audio(14), "audio wraps like the video: window 15..24")
    _check(b.get_audio(20)[0] == 20 and b.audio_flags_of(21) == 1, "audio and its fault flags read back")
    _check(b.write_audio(3, chunk, 0) == VHSTapeBuffer.WriteResult.STALE, "a lapped audio chunk is rejected")
    _check(b.write_audio(30, PackedByteArray([1, 2]), 0) == VHSTapeBuffer.WriteResult.BAD_SIZE, "wrong audio chunk size rejected")
    # independent faults: audio present while the video frame is missing, and vice versa
    var sector := PackedByteArray()
    sector.resize(VHSTapeBuffer.SECTOR_BYTES)
    b.write(30, 0, sector.duplicate(), 30)
    _check(b.has_frame(30) and not b.has_audio(30), "video without audio is representable")
    b.write_audio(31, chunk.duplicate(), 0)
    _check(b.has_audio(31) and not b.has_frame(31), "audio without video (skipped video frame) is representable")

    var t := VHSTapeBuffer.new(60.0, 30, 512 * 1024 * 1024, 4, RATE).allocation_table()
    _check(t["audio_ring"] == 1800 * 5880 and t["audio_ring"] == 10584000, "60 s audio ring = 10,584,000 B")
    _check(t["audio_metadata"] == 1800 * 12, "audio metadata 12 B per slot")
    _check(t["total"] == 207360000 + 1800 * 28 + 1800 * 64 + 4 * 115200 + 10584000 + 21600, "total includes audio (%d B)" % t["total"])
    var small := VHSTapeBuffer.new(60.0, 30, 50 * 1000 * 1000, 4, RATE)
    var nosound := VHSTapeBuffer.new(60.0, 30, 50 * 1000 * 1000, 4)
    _check(small.capacity < nosound.capacity and small.allocation_table()["total"] <= 50 * 1000 * 1000, "the RAM ceiling accounts for audio (%d < %d frames)" % [small.capacity, nosound.capacity])


# ------------------------------------------------------------------ disk format v2 and v1 compatibility
func _build_v1_file(path: String) -> void:
    var json := JSON.stringify({"id": "old", "label": "v1 tape", "write_protected": false, "user_data": {}, "markers": []}).to_utf8_buffer()
    var h := HashingContext.new()
    h.start(HashingContext.HASH_SHA256)
    var out := PackedByteArray()
    out.append_array("VHST".to_ascii_buffer())
    var head := PackedByteArray()
    head.resize(28)
    head.encode_u16(0, 1)
    head.encode_u16(2, VHSSignalFormat.VERSION)
    head.encode_u32(4, 10)
    head.encode_u32(8, VHSTapeBuffer.SECTOR_BYTES)
    head.encode_s64(12, 2)
    head.encode_u32(20, 3)
    head.encode_u32(24, json.size())
    out.append_array(head)
    out.append_array(json)
    for n in 3:
        var rec := PackedByteArray()
        rec.resize(20)
        rec.encode_s64(0, n)
        rec.encode_s64(8, 100 + n)
        rec.encode_s32(16, 0)
        out.append_array(rec)
        var sec := PackedByteArray()
        sec.resize(VHSTapeBuffer.SECTOR_BYTES)
        sec.fill(10 + n)
        out.append_array(sec)
    h.update(out)
    out.append_array(h.finish())
    var f := FileAccess.open(path, FileAccess.WRITE)
    f.store_buffer(out)
    f.close()


func _test_store_v2() -> void:
    var t := VHSTape.new(10.0 / 30.0, 64, "av", "with sound", RATE)
    var sector := PackedByteArray()
    sector.resize(VHSTapeBuffer.SECTOR_BYTES)
    var chunk := PackedByteArray()
    chunk.resize(5880)
    for n in 6:
        sector.fill(n)
        chunk.fill(100 + n)
        t.buffer.write(n, n, sector.duplicate(), n)
        t.buffer.write_audio(n, chunk.duplicate(), n + 1)
    t.buffer.write_audio(6, chunk.duplicate(), 9)  # audio with no video frame
    t.buffer.audio_offset_samples = 2048
    var path := "user://vhs_audio_test.vhst"
    var job := VHSTapeStore.begin_save(t, path)
    while not job.step(3):
        pass
    _check(job.error == OK, "v2 save with audio")
    var load := VHSTapeStore.begin_load(path, 64)
    while not load.step(3):
        pass
    _check(load.error == OK and load.tape != null and load.file_version == 2, "v2 load (%s)" % load.error_message)
    if load.tape != null:
        var u := load.tape.buffer
        var ok := u.audio_rate == RATE and u.audio_offset_samples == 2048
        for n in 6:
            ok = ok and u.get_audio(n) == t.buffer.get_audio(n) and u.get_audio(n)[0] == 100 + n and u.get_sector(n)[0] == n and u.audio_flags_of(n) == n + 1 and u.get_sector(n) == t.buffer.get_sector(n)
        _check(ok, "audio chunks, flags, offset and rate round-trip with the video")
        _check(u.has_audio(6) and not u.has_frame(6), "audio-only frame survives the disk")
    var bytes := FileAccess.get_file_as_bytes(path)
    var tampered := bytes.duplicate()
    tampered[bytes.size() - 100] = tampered[bytes.size() - 100] ^ 0xFF
    var f := FileAccess.open("user://vhs_audio_bad.vhst", FileAccess.WRITE)
    f.store_buffer(tampered)
    f.close()
    var bad := VHSTapeStore.begin_load("user://vhs_audio_bad.vhst", 64)
    while not bad.step(4):
        pass
    _check(bad.error == ERR_FILE_CORRUPT, "a damaged audio record is detected (%s)" % bad.error_message)
    _build_v1_file("user://vhs_audio_v1.vhst")
    var v1 := VHSTapeStore.begin_load("user://vhs_audio_v1.vhst", 64)
    while not v1.step(4):
        pass
    _check(v1.error == OK and v1.file_version == 1 and v1.tape != null, "a version 1 tape (no audio) still loads (%s)" % v1.error_message)
    if v1.tape != null:
        _check(v1.tape.buffer.audio_rate == 0 and v1.tape.buffer.get_sector(1)[0] == 11 and v1.tape.buffer.signal_frame_of(2) == 102 and v1.tape.label == "v1 tape", "v1 content intact, no audio track")
    for p in ["vhs_audio_test", "vhs_audio_bad", "vhs_audio_v1"]:
        DirAccess.remove_absolute("user://%s.vhst" % p)


# ------------------------------------------------------------------ record chain, measured
func _test_record_chain() -> void:
    # 1. high-frequency loss follows the filter it claims to be
    var p := _only(null)
    p.record_lowpass_hz = 5000.0
    var a := VHSAudioDSP.lowpass_coefficient(5000.0, RATE)
    for f in [1000.0, 10000.0]:
        var out := _through(_chain(p), _sine(f, 8820), 0)
        var gain := _amp_at(out, f, 4410, 8820) / 0.5
        var w: float = TAU * f / float(RATE)
        var h1 := a / sqrt(pow(1.0 - (1.0 - a) * cos(w), 2) + pow((1.0 - a) * sin(w), 2))
        var expected := h1 * h1
        _check(absf(gain - expected) < 0.03 * maxf(expected, 0.1) + 0.003, "lowpass 5 kHz: %.0f Hz gain %.3f, filter predicts %.3f" % [f, gain, expected])
    var g1k := _amp_at(_through(_chain(p), _sine(1000.0, 8820), 0), 1000.0, 4410, 8820) / 0.5
    var g10k := _amp_at(_through(_chain(p), _sine(10000.0, 8820), 0), 10000.0, 4410, 8820) / 0.5
    _check(g1k > 0.95 and g10k < 0.25, "1 kHz passes (%.2f), 10 kHz is cut by more than 12 dB (%.2f)" % [g1k, g10k])
    # 2. older tape (higher generation) loses more treble
    var pg := _only(null)
    pg.record_lowpass_hz = 12000.0
    var g0 := _amp_at(_through(_chain(pg), _sine(8000.0, 8820), 0), 8000.0, 4410, 8820)
    var g4 := _amp_at(_through(_chain(pg), _sine(8000.0, 8820), 4), 8000.0, 4410, 8820)
    _check(g4 < 0.8 * g0, "generation 4 loses more 8 kHz than generation 0 (%.3f vs %.3f)" % [g4, g0])
    # 3. tape noise level, and it grows with generation
    var pn := _only(null)
    pn.record_noise = 0.01
    pn.noise_per_generation = 0.01
    var n0 := _rms(_through(_chain(pn), _silence(SPF * 4), 0))
    var n3 := _rms(_through(_chain(pn), _silence(SPF * 4), 3))
    _check(absf(n0 - 0.01 * 0.408) < 0.15 * 0.01 * 0.408 and absf(n3 - 0.04 * 0.408) < 0.15 * 0.04 * 0.408, "noise rms %.5f (gen 0) and %.5f (gen 3) match amplitude x 0.408" % [n0, n3])
    # 4. dropouts: length, flag, determinism, rate
    var pd := _only(null)
    pd.dropouts_per_second = 30.0  # one per chunk
    pd.dropout_ms_min = 8.0
    pd.dropout_ms_max = 60.0
    var lens: Array = []
    var all_flagged := true
    for k in 40:
        var chunk := _sine(1000.0, SPF, 0.5, k * SPF)
        var fl := _chain(pd).process(chunk, k, 0)
        all_flagged = all_flagged and (fl & VHSAudioFormat.FLAG_DROPOUT) != 0
        var run := 0
        var longest := 0
        for s in chunk:
            if absf(s.x) < 1e-4:
                run += 1
                longest = maxi(longest, run)
            else:
                run = 0
        lens.append(float(longest) / RATE * 1000.0)
    var lmin: float = lens.min()
    var lmax: float = lens.max()
    _check(all_flagged and lmin >= 7.0 and lmax <= 62.0 and lmax - lmin > 15.0, "dropouts last %.1f-%.1f ms (configured 8-60), every one flagged" % [lmin, lmax])
    var c1 := _sine(1000.0, SPF, 0.5)
    var c2 := _sine(1000.0, SPF, 0.5)
    _chain(pd, 9).process(c1, 12, 0)
    _chain(pd, 9).process(c2, 12, 0)
    var c3 := _sine(1000.0, SPF, 0.5)
    _chain(pd, 9).process(c3, 13, 0)
    _check(c1 == c2 and c1 != c3, "dropouts are deterministic per (seed, tape frame) and differ between frames")
    var prate := _only(null)
    prate.dropouts_per_second = 3.0
    var flagged := 0
    for k in 600:
        var ch := _sine(1000.0, SPF, 0.5)
        if _chain(prate, 3).process(ch, k, 0) & VHSAudioFormat.FLAG_DROPOUT:
            flagged += 1
    _check(flagged >= 40 and flagged <= 82, "3 dropouts per second over 20 s: %d seen (expect about 60)" % flagged)
    var none := 0
    for k in 100:
        if _chain(_only(null), 3).process(_sine(1000.0, SPF), k, 0) & VHSAudioFormat.FLAG_DROPOUT:
            none += 1
    _check(none == 0, "dropouts off means none")
    # 5. saturation: soft ceiling, flagged, unity gain for quiet signals
    var ps := _only(null)
    ps.saturation = 1.0
    var loud := _sine(1000.0, SPF, 2.0)
    var fl2 := _chain(ps).process(loud, 0, 0)
    var peak := 0.0
    for s in loud:
        peak = maxf(peak, absf(s.x))
    _check(peak <= 1.0 and (fl2 & VHSAudioFormat.FLAG_CLIPPED) != 0, "a 2.0 signal is soft-limited to %.3f and flagged CLIPPED" % peak)
    var quiet := _sine(1000.0, SPF, 0.05)
    _chain(ps).process(quiet, 0, 0)
    _check(absf(_amp_at(quiet, 1000.0, 0, SPF) - 0.05) < 0.002, "quiet signals pass at unity gain")


# ------------------------------------------------------------------ playback, measured
func _player(p: VHSAudioProfile, seed_value: int = 4) -> VHSAudioPlayer:
    return VHSAudioPlayer.new(RATE, seed_value, p)


func _test_player() -> void:
    var clean := VHSAudioProfile.preset(&"clean")
    var tone := _sine(1000.0, SPF * 40, 0.5)
    var tape := _tape_with(tone)
    var pl := _player(clean)
    pl.seek_frame(0.0)
    var out := pl.render(tape, SPF * 3, 1.0, 0, 0)
    var err := 0.0
    for i in out.size():
        err = maxf(err, absf(out[i].x - tone[i].x))
    _check(err < 6e-5, "1x playback reproduces the stored audio exactly (max error %s)" % String.num_scientific(err))
    pl.seek_frame(0.0)
    out = pl.render(tape, 2000, 1.0, 0, 100)
    err = 0.0
    for i in out.size():
        err = maxf(err, absf(out[i].x - tone[i + 100].x))
    _check(err < 6e-5, "the stored recording offset is honoured")
    # pitch follows speed
    pl.seek_frame(2.0)
    var fast := pl.render(tape, SPF * 6, 2.0, 0, 0)
    var f2 := _freq_zc(fast)
    _check(absf(f2 - 2000.0) < 20.0, "speed 2.0 plays a 1 kHz tone at %.0f Hz" % f2)
    pl.seek_frame(2.0)
    var p8 := VHSAudioProfile.preset(&"clean")
    pl = _player(p8)
    pl.seek_frame(1.0)
    var chirp := pl.render(tape, SPF * 2, 8.0, 0, 0)
    _check(absf(_freq_zc(chirp) - 8000.0) < 240.0 and absf(pl.pos - (SPF + 8.0 * SPF * 2.0)) < 1.0, "8x shuttle: tone at %.0f Hz and the read head moved 8x as far" % _freq_zc(chirp))
    # reverse
    pl = _player(clean)
    pl.seek_frame(3.0)
    var rev := pl.render(tape, 1000, -1.0, 0, 0)
    err = 0.0
    var base := 3 * SPF
    for i in rev.size():
        err = maxf(err, absf(rev[i].x - tone[base - i].x))
    _check(err < 1e-4, "negative speed plays the tape backwards sample for sample (error %s)" % String.num_scientific(err))
    # wow and flutter modulate the pitch by about their depth
    var pw := VHSAudioProfile.preset(&"clean")
    pw.wow_depth = 0.02
    pw.wow_hz = 1.0
    var wowed := _player(pw).render(_tape_with(_sine(1000.0, SPF * 80, 0.5)), 80000, 1.0, 0, 0)
    var lo := 1e9
    var hi := 0.0
    for w in range(0, 80000 - 4410, 2205):
        var fz := _freq_zc(wowed, w, w + 4410)
        lo = mini(lo, fz) if fz > 0.0 else lo
        hi = maxf(hi, fz)
    _check((hi - lo) / 1000.0 > 0.025 and (hi - lo) / 1000.0 < 0.055, "2%% wow moves the pitch by %.1f%% peak-to-peak (expect ~4%%)" % ((hi - lo) / 10.0))
    var steady := _player(clean).render(_tape_with(_sine(1000.0, SPF * 80, 0.5)), 80000, 1.0, 0, 0)
    lo = 1e9
    hi = 0.0
    for w in range(0, 80000 - 4410, 2205):
        var fz2 := _freq_zc(steady, w, w + 4410)
        lo = mini(lo, fz2)
        hi = maxf(hi, fz2)
    _check((hi - lo) / 1000.0 < 0.006, "with wow and flutter off the pitch is steady (%.2f%% spread)" % ((hi - lo) / 10.0))
    # hiss
    var ph := VHSAudioProfile.preset(&"clean")
    ph.hiss = 0.01
    ph.hiss_per_generation = 0.01
    var silent := _tape_with(_silence(SPF * 30))
    var h0 := _rms(_player(ph).render(silent, SPF * 10, 1.0, 0, 0))
    var h2 := _rms(_player(ph).render(silent, SPF * 10, 1.0, 2, 0))
    _check(absf(h0 - 0.00289) < 0.2 * 0.00289 and h2 > 2.5 * h0, "hiss rms %.5f (expect 0.0029), triple at generation 2: %.5f" % [h0, h2])
    var h_a := _player(ph, 4).render(silent, 2000, 1.0, 0, 0)
    var h_b := _player(ph, 4).render(silent, 2000, 1.0, 0, 0)
    var h_c := _player(ph, 8).render(silent, 2000, 1.0, 0, 0)
    _check(h_a == h_b and h_a != h_c, "hiss is deterministic per seed")
    # pause
    var pp := VHSAudioProfile.preset(&"clean")
    var paused := _player(pp).render(tape, 3000, 0.0, 0, 0)
    _check(_rms(paused) == 0.0, "pause is silent when hiss is off")
    pp.hiss = 0.02
    _check(_rms(_player(pp).render(tape, 3000, 0.0, 0, 0)) < 0.02, "pause leaves only a little hiss")
    # missing audio reads as silence and is counted
    var gap := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4, RATE)
    var pg := _player(clean)
    var silentout := pg.render(gap, SPF * 2, 1.0, 0, 0)
    _check(_rms(silentout) == 0.0 and pg.stats["missing_chunks"] >= 1, "missing audio chunks play as silence (%d counted)" % pg.stats["missing_chunks"])
    # determinism of a whole render with every effect on
    var worn := VHSAudioProfile.preset(&"worn")
    var r1 := _player(worn).render(tape, SPF * 5, 1.0, 3, 0)
    var r2 := _player(worn).render(tape, SPF * 5, 1.0, 3, 0)
    _check(r1 == r2, "a full playback render is deterministic")


# ------------------------------------------------------------------ VHSTapeAudio record logic (fed, no audio device)
func _test_tape_audio_logic() -> void:
    var audio := VHSTapeAudio.new()
    audio.profile = VHSAudioProfile.preset(&"clean")
    _check(audio.setup(null, false, false) and audio.rate == RATE, "audio node sets up without capture or player")
    var buffer := VHSTapeBuffer.new(2.0, 30, 64 * 1024 * 1024, 4, RATE)
    # sync: a click at a known sample of the real-time stream must come back at the same time
    var click_at := 20 * SPF + 700
    var stream := _silence(SPF * 40)
    stream[click_at] = Vector2(0.9, 0.9)
    audio.begin_recording(buffer)
    for k in 40:
        audio.feed(stream.slice(k * SPF, (k + 1) * SPF))
        audio.record_chunk(buffer, k, 0)
    _check(buffer.audio_offset_samples == audio.cushion_frames, "recording latency is stored with the tape (%d samples)" % buffer.audio_offset_samples)
    var stored_idx := -1
    for k in 40:
        var chunk := VHSAudioFormat.unpack(buffer.get_audio(k))
        for i in chunk.size():
            if chunk[i].x > 0.5:
                stored_idx = k * SPF + i
    _check(stored_idx == click_at + audio.cushion_frames, "the click is stored exactly one cushion later (%d)" % (stored_idx - click_at))
    var pl := _player(VHSAudioProfile.preset(&"clean"))
    pl.seek_frame(0.0)
    var played := pl.render(buffer, SPF * 40, 1.0, 0, buffer.audio_offset_samples)
    var heard := -1
    for i in played.size():
        if played[i].x > 0.5:
            heard = i
    _check(heard == click_at, "A/V sync: the click plays back at its original time, error %d samples (the same tape time as video frame %d)" % [heard - click_at, click_at / SPF])
    _check((buffer.audio_flags_of(0) & VHSAudioFormat.FLAG_START) != 0 and (buffer.audio_flags_of(1) & VHSAudioFormat.FLAG_START) == 0, "only the first chunk of a session is flagged START")
    _check(audio.stats["underruns"] == 0, "no underruns when audio arrives in step with video")

    # underrun: no audio this tick -> a silent chunk, flagged, counted
    var b2 := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4, RATE)
    audio.begin_recording(b2)
    audio.record_chunk(b2, 0, 0)
    audio.record_chunk(b2, 1, 0)
    _check((b2.audio_flags_of(1) & VHSAudioFormat.FLAG_UNDERRUN) != 0 and audio.stats["underruns"] >= 1, "starved capture gives a flagged, silent chunk")
    # overrun: a stalled game must not build up latency
    var b3 := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4, RATE)
    audio.begin_recording(b3)
    audio.feed(_sine(440.0, SPF * 12, 0.5))
    audio.record_chunk(b3, 0, 0)
    _check((b3.audio_flags_of(0) & VHSAudioFormat.FLAG_OVERRUN_TRIMMED) != 0 and audio.stats["overruns"] == 1, "a 12-chunk backlog is trimmed and flagged")
    # drain rule: nothing from before can leak into the next recording
    var b4 := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4, RATE)
    var drained_before: int = audio.stats["drained_frames"]
    audio.feed(_sine(300.0, SPF * 5, 0.9))
    audio.drain()
    _check(audio.stats["drained_frames"] - drained_before >= SPF * 5, "drain discarded the %d backlog frames" % (audio.stats["drained_frames"] - drained_before))
    audio.begin_recording(b4)
    audio.feed(_sine(1000.0, SPF, 0.3))
    audio.record_chunk(b4, 0, 0)
    var fresh := VHSAudioFormat.unpack(b4.get_audio(0))
    var stale := false
    for s in fresh:
        stale = stale or absf(s.x) > 0.5
    _check(not stale, "no stale audio (0.9 amplitude) appears after a drain")
    # a tape with no audio track is skipped, not broken
    var plain := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4)
    audio.begin_recording(plain)
    audio.feed(_sine(440.0, SPF, 0.5))
    audio.record_chunk(plain, 0, 0)
    _check(not plain.has_audio(0) and audio.stats["skipped_recordings"] >= 1, "a tape without an audio track is not written to")
    audio.free()


# ------------------------------------------------------------------ positional sound for a TV in a 3D room
func _test_spatial() -> void:
    var audio := VHSTapeAudio.new()
    audio.profile = VHSAudioProfile.preset(&"clean")
    audio.setup(null, false, false)
    var me := Transform3D(Basis.IDENTITY, Vector3.ZERO)  # looks down -Z, right is +X
    var ahead := audio.set_spatial_from_positions(Vector3(0, 0, -2), me, 2.0, 15.0)
    _check(absf(ahead.x - 0.7071) < 0.001 and absf(ahead.y - 0.7071) < 0.001, "a speaker straight ahead at the reference distance is -3 dB in both ears %s" % ahead)
    var right := audio.set_spatial_from_positions(Vector3(2, 0, 0), me, 2.0, 15.0)
    _check(right.x < 0.001 and absf(right.y - 1.0) < 0.001, "a speaker hard right is heard in the right ear only %s" % right)
    var left := audio.set_spatial_from_positions(Vector3(-2, 0, 0), me, 2.0, 15.0)
    _check(left.y < 0.001 and absf(left.x - 1.0) < 0.001, "a speaker hard left is heard in the left ear only %s" % left)
    var far := audio.set_spatial_from_positions(Vector3(0, 0, -4), me, 2.0, 15.0)
    _check(absf(far.x - 0.5 * ahead.x) < 0.001, "twice the distance is half the level (%s)" % far)
    _check(audio.set_spatial_from_positions(Vector3(0, 0, -16), me, 2.0, 15.0) == Vector2.ZERO, "beyond the maximum distance it is silent")
    var turned := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)  # listener turned around: the speaker is now behind-right/left mirrored
    var rot := audio.set_spatial_from_positions(Vector3(2, 0, 0), turned, 2.0, 15.0)
    _check(rot.x > 0.99 and rot.y < 0.01, "turning the listener around moves the sound to the other ear")
    var close := audio.set_spatial_from_positions(Vector3(0, 0, -0.5), me, 2.0, 15.0)
    _check(absf(close.x - 0.7071) < 0.001, "closer than the reference distance does not get louder")
    # it is applied to what goes to the speaker
    var tape := _tape_with(_sine(1000.0, SPF * 6, 0.5))
    var box := {"frames": PackedVector2Array()}
    audio.rendered.connect(func(f): box["frames"] = f)
    audio.set_spatial(0.5, 0.0)
    audio.update_playback(1.0 / 30.0, VHSTransport.State.PLAY, 0.0, tape)
    var got: PackedVector2Array = box["frames"]
    var ok := got.size() == SPF
    var maxr := 0.0
    var maxl := 0.0
    for v in got:
        maxl = maxf(maxl, absf(v.x))
        maxr = maxf(maxr, absf(v.y))
    _check(ok and maxr == 0.0 and absf(maxl - 0.25) < 0.01, "set_spatial scales the samples sent to the speaker (left peak %.3f, right %.3f)" % [maxl, maxr])
    audio.free()


# ------------------------------------------------------------------ cost (this machine, CPU)
func _test_cost() -> void:
    var worn := VHSAudioProfile.preset(&"worn")
    var chain := _chain(worn)
    var chunk := _sine(440.0, SPF, 0.5)
    var t0 := Time.get_ticks_usec()
    for k in 100:
        var c := chunk.duplicate()
        chain.process(c, k, 2)
    var rec_us := float(Time.get_ticks_usec() - t0) / 100.0
    var tape := _tape_with(_sine(440.0, SPF * 40, 0.5))
    var pl := _player(worn)
    pl.seek_frame(0.0)
    t0 = Time.get_ticks_usec()
    for k in 30:
        pl.render(tape, SPF, 1.0, 2, 0)
    var play_us := float(Time.get_ticks_usec() - t0) / 30.0
    var pack_t0 := Time.get_ticks_usec()
    for k in 100:
        VHSAudioFormat.pack(chunk)
    var pack_us := float(Time.get_ticks_usec() - pack_t0) / 100.0
    print("   audio CPU cost on this machine (GDScript, one 33 ms chunk = 1470 stereo frames): record chain %.2f ms, int16 pack %.2f ms, playback render %.2f ms" % [rec_us / 1000.0, pack_us / 1000.0, play_us / 1000.0])
    print("   => recording costs about %.1f%% of one core, playback about %.1f%%" % [(rec_us + pack_us) / 33333.0 * 100.0, play_us / 33333.0 * 100.0])
    _check(rec_us < 15000.0 and play_us < 15000.0, "audio DSP stays far below the 33 ms chunk budget on this machine")
