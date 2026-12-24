extends Control
## GPU tests (need a renderer; software Vulkan / lavapipe is enough):
##   godot --path . res://tests/gpu_tests.tscn
## Readback (get_image) is used here ONLY to inspect results; it is not part of the live path.
## Exit code 0 = all pass.

const PSNR_MIN_DB := 30.0  # smooth-content round trip with every effect off (calibrated; see docs/GATE1.md)

var _pipe: VHSSignalPipeline
var _content: VHSTestContent
var _fails: Array[String] = []
var _passes := 0


func _ready() -> void:
    _pipe = VHSSignalPipeline.new()
    _pipe.fill_parent = false
    _pipe.position = Vector2.ZERO
    _pipe.size = Vector2(320, 240)  # decode at 1:1 so the comparison is pixel exact in layout
    _pipe.manual_stepping = true
    add_child(_pipe)
    _content = VHSTestContent.new()
    _content.frozen = true
    _content.fade_cycle = false
    _pipe.capture_viewport.add_child(_content)
    await _settle()

    await _test_round_trip()
    await _test_decoder_independence()
    await _test_determinism()
    await _test_effect_independence()
    await _test_no_per_frame_allocation()

    print("---- gpu tests: %d passed, %d failed" % [_passes, _fails.size()])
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


func _settle() -> void:
    for i in 4:
        await RenderingServer.frame_post_draw


func _render(frame_index: int) -> Image:
    _pipe.step(frame_index)
    await _settle()
    var img := _pipe.get_output_texture().get_image()
    img.convert(Image.FORMAT_RGBA8)
    return img


func _capture() -> Image:
    var img := _pipe.get_capture_texture().get_image()
    img.convert(Image.FORMAT_RGBA8)
    return img


func _hash(img: Image) -> String:
    var ctx := HashingContext.new()
    ctx.start(HashingContext.HASH_SHA256)
    ctx.update(img.get_data())
    return ctx.finish().hex_encode()


func _psnr(a: Image, b: Image) -> float:
    var da := a.get_data()
    var db := b.get_data()
    var se := 0.0
    var n := 0
    for i in range(0, da.size(), 4):
        for c in 3:
            var d := float(da[i + c]) - float(db[i + c])
            se += d * d
            n += 1
    if se == 0.0:
        return 99.0
    return 10.0 * log((255.0 * 255.0) / (se / n)) / log(10.0)


# B3: every effect off -> remaining error is chroma subsampling + 8-bit quantisation only.
func _test_round_trip() -> void:
    _content.simple_mode = true
    _pipe.profile = VHSProfile.preset(&"clean")
    await _settle()
    var out := await _render(10)
    var cap := _capture()
    var db := _psnr(out, cap)
    print("round-trip PSNR (clean, smooth content): %.2f dB" % db)
    _check(db >= PSNR_MIN_DB, "B3 round trip PSNR %.2f dB >= %.1f dB" % [db, PSNR_MIN_DB])
    _content.simple_mode = false
    await _settle()


# B2: replace the encoders with constants; the decoder output must not depend on the scene.
func _test_decoder_independence() -> void:
    _pipe.profile = VHSProfile.preset(&"clean")
    _pipe.debug_override_encoders(0.5, VHSSignalFormat.C_MID, VHSSignalFormat.C_MID)
    var out := await _render(11)
    var expected := (0.5 - VHSSignalFormat.Y_MIN) / VHSSignalFormat.Y_RANGE
    var maxdev := 0.0
    var da := out.get_data()
    for i in range(0, da.size(), 4):
        for c in 3:
            maxdev = maxf(maxdev, absf(float(da[i + c]) / 255.0 - expected))
    print("flat-signal max deviation: %.4f (expected grey %.4f)" % [maxdev, expected])
    _check(maxdev < 0.02, "B2 decoder output is flat grey for a flat signal (max dev %.4f)" % maxdev)
    _pipe.debug_restore_encoders()
    await _settle()


# B4: identical (seed, frame) -> bit-identical output; different seed -> different output.
func _test_determinism() -> void:
    _pipe.profile = VHSProfile.preset(&"worn")
    var hashes: Array[String] = []
    for run in 3:
        _pipe.signal_seed = 1234
        var img := await _render(500)
        hashes.append(_hash(img))
    _check(hashes[0] == hashes[1] and hashes[1] == hashes[2], "B4 same seed+frame is bit-identical across 3 runs")
    _pipe.signal_seed = 4321
    var other := await _render(500)
    _check(_hash(other) != hashes[0], "B4 different seed gives different output")
    _pipe.signal_seed = 1234
    var next_frame := await _render(501)
    _check(_hash(next_frame) != hashes[0], "B4 different frame index gives different output")


# B5: each effect, enabled alone on top of the all-off profile, changes the image; all off == baseline.
func _test_effect_independence() -> void:
    var base := VHSProfile.preset(&"clean")
    _pipe.profile = base
    _pipe.signal_seed = 7
    var base_hash := _hash(await _render(200))
    var again := _hash(await _render(200))
    _check(base_hash == again, "B5 all-off baseline is stable")

    var knobs := {
        "luma_sigma_px": 2.0, "ringing": 0.4, "luma_noise": 0.08, "chroma_sigma_px": 6.0,
        "chroma_noise": 0.1, "dropout_rate": 1.0, "timebase_jitter_px": 3.0,
        "tracking_rate": 1.0, "headswitch_lines": 8.0, "chroma_delay_px": 3.0,
        "hue_drift_deg": 25.0, "interference_amount": 0.2, "clip_amount": 1.0, "distortion": 1.0,
    }
    for k in knobs:
        var p := VHSProfile.preset(&"clean")
        p.set(k, knobs[k])
        # a few knobs need their companion amplitude on so the effect is visible
        if k == "tracking_rate":
            p.tracking_amount_px = 30.0
        if k == "headswitch_lines":
            p.headswitch_shift_px = 20.0
            p.headswitch_noise = 0.5
        if k == "hue_drift_deg":
            p.sat_drift = 0.0
        if k == "clip_amount":
            p.clip_knee = 0.3
        if k == "dropout_rate":
            # dropouts are sparse, periodic events: scan a window of frames for one
            p.dropout_count = 8
            var found := false
            for f in range(200, 320, 3):
                _pipe.profile = base
                var hb := _hash(await _render(f))
                _pipe.profile = p
                var hd := _hash(await _render(f))
                if hb != hd:
                    found = true
                    break
            _check(found, "B5 effect 'dropout_rate' alone changes the image (within 120 frames)")
            continue
        _pipe.profile = p
        var h := _hash(await _render(200))
        _check(h != base_hash, "B5 effect '%s' alone changes the image" % k)


# B7: render-target/texture memory must not grow while stepping (no per-frame allocations).
func _test_no_per_frame_allocation() -> void:
    _pipe.profile = VHSProfile.preset(&"sp")
    _pipe.manual_stepping = false
    await _settle()
    var tex0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
    var buf0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
    for i in 300:
        await get_tree().process_frame
    var tex1 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
    var buf1 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
    print("texture mem %d -> %d, buffer mem %d -> %d" % [tex0, tex1, buf0, buf1])
    _check(tex1 <= tex0, "B7 texture memory constant over 300 frames")
    _check(buf1 <= buf0 + 4096, "B7 buffer memory constant over 300 frames")
