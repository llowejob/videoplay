extends Control
## Numeric signal-fidelity tests (Gate 1 section C). Needs a renderer (software Vulkan is fine).
##   godot --path . res://tests/fidelity_tests.tscn -- --only=C1,C2     (omit --only to run all)
## Sources are synthetic images fed through pipeline.source_texture; the encoded planes are read back
## (test-only readback) and measured directly. Exit code 0 = all pass.

const W := 320
const H := 240

var _pipe: VHSSignalPipeline
var _fails: Array[String] = []
var _passes := 0
var _only: PackedStringArray = []


func _ready() -> void:
    for a in OS.get_cmdline_user_args():
        if a.begins_with("--only="):
            _only = a.get_slice("=", 1).split(",")
    _pipe = VHSSignalPipeline.new()
    _pipe.fill_parent = false
    _pipe.size = Vector2(W, H)  # decode 1:1
    _pipe.manual_stepping = true
    add_child(_pipe)
    await _settle(4)

    for id in ["C1", "C2", "C3", "C4", "C5", "C6", "C7", "C7B", "C8"]:
        if _only.is_empty() or id in _only:
            await call("_test_" + id.to_lower())

    print("---- fidelity tests: %d passed, %d failed" % [_passes, _fails.size()])
    for f in _fails:
        print("FAIL: ", f)
    get_tree().quit(1 if not _fails.is_empty() else 0)


# ------------------------------------------------------------------ helpers
func _check(cond: bool, msg: String) -> void:
    if cond:
        _passes += 1
        print("ok   ", msg)
    else:
        _fails.append(msg)
        print("FAIL ", msg)


func _settle(n: int = 3) -> void:
    for i in n:
        await RenderingServer.frame_post_draw


func _image(fn: Callable) -> Image:
    var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
    for y in H:
        for x in W:
            img.set_pixel(x, y, fn.call(x, y))
    return img


func _use(profile: VHSProfile, src: Image, seed_value: int = 1) -> void:
    _pipe.profile = profile
    _pipe.signal_seed = seed_value
    _pipe.source_texture = ImageTexture.create_from_image(src)


func _render(frame: int, settle_frames: int = 3) -> void:
    _pipe.step(frame)
    await _settle(settle_frames)


func _bytes(tex: Texture2D) -> PackedByteArray:
    var img := tex.get_image()
    img.convert(Image.FORMAT_RGBA8)
    return img.get_data()


func _luma_row(y: int) -> PackedFloat32Array:  # Y plane row, 0..1 stored value
    var d := _bytes(_pipe.get_luma_plane_texture())
    var out := PackedFloat32Array()
    for x in W:
        out.append(d[(y * W + x) * 4] / 255.0)
    return out


func _chroma_row(y: int, ch: int) -> PackedFloat32Array:  # C plane row, channel 0=Cb 1=Cr
    var d := _bytes(_pipe.get_chroma_plane_texture())
    var out := PackedFloat32Array()
    for x in W / 2:
        out.append(d[(y * (W / 2) + x) * 4 + ch] / 255.0)
    return out


func _decoded() -> PackedByteArray:
    return _bytes(_pipe.get_output_texture())


func _clean() -> VHSProfile:
    return VHSProfile.preset(&"clean")


func _median(a: Array) -> float:
    var b := a.duplicate()
    b.sort()
    return float(b[b.size() / 2])


## 10-90 % rise distance of a monotone-ish edge, in samples, by linear interpolation.
func _rise_10_90(row: PackedFloat32Array, lo_range: Vector2i, hi_range: Vector2i) -> float:
    var lo_vals: Array = []
    var hi_vals: Array = []
    for x in range(lo_range.x, lo_range.y):
        lo_vals.append(row[x])
    for x in range(hi_range.x, hi_range.y):
        hi_vals.append(row[x])
    var lo := _median(lo_vals)
    var hi := _median(hi_vals)
    var rising := hi > lo
    var t10 := lo + 0.1 * (hi - lo)
    var t90 := lo + 0.9 * (hi - lo)
    return _crossing(row, t90, rising) - _crossing(row, t10, rising)


func _crossing(row: PackedFloat32Array, level: float, rising: bool) -> float:
    var start := int(row.size() * 0.3)
    var stop := int(row.size() * 0.7)
    for x in range(start, stop):
        var a := row[x]
        var b := row[x + 1]
        if (rising and a < level and b >= level) or (not rising and a > level and b <= level):
            return float(x) + (level - a) / (b - a)
    return -1.0


func _pearson(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
    var n := a.size()
    var ma := 0.0
    var mb := 0.0
    for i in n:
        ma += a[i]
        mb += b[i]
    ma /= n
    mb /= n
    var sab := 0.0
    var saa := 0.0
    var sbb := 0.0
    for i in n:
        var da := a[i] - ma
        var db := b[i] - mb
        sab += da * db
        saa += da * da
        sbb += db * db
    return sab / sqrt(saa * sbb + 1e-12)


func _luma_field() -> PackedFloat32Array:  # interior of the Y plane
    var d := _bytes(_pipe.get_luma_plane_texture())
    var out := PackedFloat32Array()
    for y in range(10, 230, 2):
        for x in range(10, 310):
            out.append(d[(y * W + x) * 4] / 255.0)
    return out


# ------------------------------------------------------------------ C1 luma bandwidth
func _test_c1() -> void:
    var sigma := 1.2
    var freqs := [0.04, 0.08, 0.12, 0.16, 0.20, 0.24, 0.28, 0.32, 0.36, 0.40, 0.44, 0.48]
    var src := _image(func(x, y):
        var f: float = freqs[y / 20]
        var v := 0.5 + 0.4 * sin(TAU * f * x)
        return Color(v, v, v))
    var p := _clean()
    p.luma_sigma_px = sigma
    _use(p, src)
    await _render(1)
    # reference: kernel gain computed from the same 13-tap kernel the shader uses
    var step := maxf(1.0, sigma * 0.5)
    var gains: Array = []
    var ok := true
    for band in freqs.size():
        var f: float = freqs[band]
        var row := _luma_row(band * 20 + 10)
        var ar := 0.0
        var ai := 0.0
        var wsum := 0.0
        for x in range(40, 280):
            var w := 0.5 - 0.5 * cos(TAU * float(x - 40) / 239.0)  # Hann window
            var v := row[x] - 0.5
            ar += w * v * cos(TAU * f * x)
            ai += w * v * sin(TAU * f * x)
            wsum += w
        var amp := 2.0 * sqrt(ar * ar + ai * ai) / wsum
        var gain := amp / (0.4 * VHSSignalFormat.Y_RANGE)
        gains.append(gain)
        var kr := 0.0
        var kw := 0.0
        for k in range(-6, 7):
            var d := float(k) * step
            var w := exp(-0.5 * d * d / (sigma * sigma))
            kr += w * cos(TAU * f * d)
            kw += w
        var expected := kr / kw
        if absf(gain - expected) > 0.06:
            ok = false
            print("   f=%.2f gain %.3f expected %.3f" % [f, gain, expected])
    _check(ok, "C1 luma gain matches the 13-tap kernel at all 12 frequencies (±0.06)")
    var f3 := -1.0
    for i in range(1, gains.size()):
        if gains[i - 1] >= 0.7071 and gains[i] < 0.7071:
            f3 = lerpf(freqs[i - 1], freqs[i], (gains[i - 1] - 0.7071) / (gains[i - 1] - gains[i]))
    print("   luma -3 dB point: %.3f cycles/px (%.0f%% of Nyquist); gains: %s" % [f3, f3 / 0.5 * 100.0, gains.map(func(g): return snappedf(g, 0.01))])
    _check(f3 > 0.1 and f3 < 0.3, "C1 luma -3 dB point between 0.10 and 0.30 cycles/px")
    var p0 := _clean()
    _use(p0, src)
    await _render(1)
    var row0 := _luma_row(8 * 20 + 10)  # f=0.32 untouched by the clean profile
    var lo := 1.0
    var hi := 0.0
    for x in range(40, 280):
        lo = minf(lo, row0[x])
        hi = maxf(hi, row0[x])
    _check((hi - lo) / 2.0 > 0.8 * 0.4 * VHSSignalFormat.Y_RANGE, "C1 clean profile keeps high-frequency detail (control)")


# ------------------------------------------------------------------ C2 luma vs chroma edge rise
func _test_c2() -> void:
    var p := _clean()
    p.luma_sigma_px = 1.2
    p.chroma_sigma_px = 4.0
    var bw := _image(func(x, y): return Color.BLACK if x < 160 else Color.WHITE)
    _use(p, bw)
    await _render(1)
    var luma_rise := _rise_10_90(_luma_row(120), Vector2i(20, 100), Vector2i(220, 300))
    var rb := _image(func(x, y): return Color(1, 0, 0) if x < 160 else Color(0, 0, 1))
    _use(p, rb)
    await _render(1)
    var cb := _chroma_row(60, 0)
    var chroma_rise := _rise_10_90(cb, Vector2i(10, 50), Vector2i(110, 150)) * 2.0  # chroma texel = 2 luma px
    print("   10-90%% rise: luma %.2f px, chroma %.2f luma-px, ratio %.2f" % [luma_rise, chroma_rise, chroma_rise / luma_rise])
    _check(luma_rise > 2.0 and luma_rise < 4.5, "C2 luma edge rise %.2f px within 2.0-4.5 (gaussian sigma 1.2 predicts 3.1)" % luma_rise)
    _check(chroma_rise > 8.0 and chroma_rise < 14.0, "C2 chroma edge rise %.2f luma-px within 8-14 (sigma 4 predicts 10.3)" % chroma_rise)
    _check(chroma_rise / luma_rise > 2.5, "C2 chroma is >2.5x slower than luma (%.2fx)" % (chroma_rise / luma_rise))


# ------------------------------------------------------------------ C3 luma/chroma misregistration
func _decoded_cr_crossing(row_y: int) -> float:
    var d := _decoded()
    var row := PackedFloat32Array()
    for x in W:
        var i := (row_y * W + x) * 4
        var r := d[i] / 255.0
        var g := d[i + 1] / 255.0
        var b := d[i + 2] / 255.0
        row.append(0.5 * r - 0.418688 * g - 0.081312 * b)
    var hi := row[40]
    var lo := row[280]
    return _crossing(row, 0.5 * (hi + lo), false)


func _test_c3() -> void:
    var rb := _image(func(x, y): return Color(1, 0, 0) if x < 160 else Color(0, 0, 1))
    var p0 := _clean()
    _use(p0, rb)
    await _render(1)
    var x0 := _decoded_cr_crossing(120)
    var p3 := _clean()
    p3.chroma_delay_px = 3.0
    _use(p3, rb)
    await _render(1)
    var x3 := _decoded_cr_crossing(120)
    print("   chroma edge: %.2f px (delay 0) vs %.2f px (delay 3), shift %.2f" % [x0, x3, x0 - x3])
    _check(absf((x0 - x3) - 3.0) < 0.6, "C3 chroma_delay_px=3 moves the chroma edge by 3 px (±0.6)")


# ------------------------------------------------------------------ C4 ringing
func _test_c4() -> void:
    var bw := _image(func(x, y): return Color.BLACK if x < 160 else Color.WHITE)
    var results := {}
    for r in [0.0, 0.3]:
        var p := _clean()
        p.luma_sigma_px = 1.2
        p.ringing = r
        p.ringing_width_px = 2.5
        _use(p, bw)
        await _render(1)
        var row := _luma_row(120)
        var wl: Array = []
        var bl: Array = []
        for x in range(220, 300):
            wl.append(row[x])
        for x in range(20, 100):
            bl.append(row[x])
        var white := _median(wl)
        var black := _median(bl)
        var peak := 0.0
        var trough := 1.0
        for x in range(150, 175):
            peak = maxf(peak, row[x])
            trough = minf(trough, row[x])
        results[r] = [(peak - white) / (white - black), (black - trough) / (white - black)]
    print("   overshoot/undershoot: ringing 0 -> %s ; ringing 0.3 -> %s" % [results[0.0], results[0.3]])
    _check(results[0.0][0] < 0.005, "C4 no overshoot with ringing 0 (%.4f)" % results[0.0][0])
    _check(results[0.3][0] > 0.015 and results[0.3][0] < 0.12, "C4 ringing 0.3 (width 2.5) gives visible overshoot 1.5%%-12%% (%.4f)" % results[0.3][0])
    _check(results[0.3][1] > 0.01, "C4 ringing 0.3 also undershoots on the dark side (%.4f)" % results[0.3][1])


# ------------------------------------------------------------------ C5 quantisation / range
func _test_c5() -> void:
    var ramp := _image(func(x, y):
        var v := float(x) / float(W - 1)
        return Color(v, v, v))
    var p := _clean()
    p.luma_levels = 16.0
    p.dither = 0.0
    _use(p, ramp)
    await _render(1)
    var distinct := {}
    for v in _luma_row(120):
        distinct[int(round(v * 255.0))] = true
    print("   distinct luma codes at 16 levels: %d" % distinct.size())
    _check(distinct.size() <= 16 and distinct.size() >= 10, "C5 16-level luma quantiser yields 10-16 distinct codes (%d)" % distinct.size())

    var hue := _image(func(x, y): return Color.from_hsv(float(x) / float(W), 1.0, 1.0))
    var pc := _clean()
    pc.chroma_levels = 8.0
    pc.dither = 0.0
    _use(pc, hue)
    await _render(1)
    var d := _bytes(_pipe.get_chroma_plane_texture())
    var cb_codes := {}
    for x in W / 2:
        cb_codes[d[(60 * (W / 2) + x) * 4]] = true
    print("   distinct Cb codes at 8 levels: %d" % cb_codes.size())
    _check(cb_codes.size() <= 8, "C5 8-level chroma quantiser yields <= 8 codes (%d)" % cb_codes.size())

    _use(_clean(), ramp)
    await _render(1)
    var row := _luma_row(120)
    var mn := 255.0
    var mx := 0.0
    for v in row:
        mn = minf(mn, v * 255.0)
        mx = maxf(mx, v * 255.0)
    _check(absf(mn - 16.0) <= 1.0 and absf(mx - 235.0) <= 1.0, "C5 clean full-range source maps to limited range 16..235 (got %.0f..%.0f), no silent clipping" % [mn, mx])


# ------------------------------------------------------------------ C6 temporal behaviour
func _test_c6() -> void:
    var grey := _image(func(x, y): return Color(0.5, 0.5, 0.5))
    var p := _clean()
    p.luma_noise = 0.05
    p.luma_noise_x_px = 3.0
    p.luma_noise_t_frames = 4.0
    _use(p, grey)
    await _render(100)
    var f0 := _luma_field()
    await _render(101)
    var f1 := _luma_field()
    await _render(140)
    var f40 := _luma_field()
    var c1 := _pearson(f0, f1)
    var c40 := _pearson(f0, f40)
    print("   luma noise correlation: lag 1 = %.3f, lag 40 = %.3f" % [c1, c40])
    _check(c1 > 0.5 and c1 < 0.995, "C6 noise is persistent but not frozen: lag-1 corr %.3f in (0.5, 0.995)" % c1)
    _check(absf(c40) < 0.25, "C6 noise decorrelates over time: lag-40 corr %.3f" % c40)

    var p1 := _clean()
    p1.luma_noise = 0.05
    p1.luma_noise_t_frames = 1.0
    _use(p1, grey)
    await _render(100)
    var g0 := _luma_field()
    await _render(101)
    var g1 := _luma_field()
    var cfast := _pearson(g0, g1)
    print("   t_frames=1 lag-1 corr = %.3f" % cfast)
    _check(cfast < c1, "C6 shorter temporal correlation setting gives lower lag-1 corr (%.3f < %.3f)" % [cfast, c1])

    # slow colour drift: a smooth series, far slower than the noise
    var red := _image(func(x, y): return Color(1, 0, 0))
    var pd := _clean()
    pd.hue_drift_deg = 25.0
    pd.color_drift_t_frames = 90.0
    _use(pd, red)
    var series: Array = []
    for f in range(0, 120, 2):
        await _render(f, 2)
        var d := _decoded()
        var s := 0.0
        for i in range(0, d.size(), 4 * 7):
            s += d[i + 2] / 255.0
        series.append(s / float(d.size() / (4 * 7)))
    var mn := 1.0
    var mx := 0.0
    var maxd := 0.0
    for i in series.size():
        mn = minf(mn, series[i])
        mx = maxf(mx, series[i])
        if i > 0:
            maxd = maxf(maxd, absf(series[i] - series[i - 1]))
    print("   colour drift: range %.4f, max step per 2 frames %.4f" % [mx - mn, maxd])
    _check(mx - mn > 0.01, "C6 colour drift is present (range %.4f)" % (mx - mn))
    _check(maxd < 0.25 * (mx - mn), "C6 colour drift is smooth/slow (max step %.4f < 25%% of range)" % maxd)


# ------------------------------------------------------------------ C7 dropouts and tracking
func _events(thr: float) -> Array:
    var d := _bytes(_pipe.get_luma_plane_texture())
    var events: Array = []
    var cur: Dictionary = {}
    for y in H:
        var cnt := 0
        var x0 := -1
        var x1 := -1
        for x in W:
            if d[(y * W + x) * 4] / 255.0 > thr:
                cnt += 1
                if x0 < 0:
                    x0 = x
                x1 = x
        if cnt >= 6:
            if cur.is_empty():
                cur = {"y0": y, "y1": y, "x0": x0, "x1": x1, "len": cnt}
            else:
                cur["y1"] = y
                cur["x0"] = mini(cur["x0"], x0)
                cur["x1"] = maxi(cur["x1"], x1)
                cur["len"] = maxi(cur["len"], cnt)
        elif not cur.is_empty():
            events.append(cur)
            cur = {}
    if not cur.is_empty():
        events.append(cur)
    return events


func _test_c7() -> void:
    var dark := _image(func(x, y): return Color(0.25, 0.25, 0.25))
    var p := _clean()
    p.dropout_rate = 1.0
    p.dropout_count = 8
    p.dropout_max_len_px = 70.0
    p.dropout_speed = 2.5
    _use(p, dark, 5)
    var per_frame: Array = []
    var frames_with := 0
    var thick_ok := true
    var len_ok := true
    for f in range(0, 160):
        await _render(f, 2)
        var ev := _events(0.6)
        per_frame.append(ev)
        if not ev.is_empty():
            frames_with += 1
        for e in ev:
            if e["y1"] - e["y0"] + 1 > 4:
                thick_ok = false
            if e["len"] < 8 or e["len"] > 80:
                len_ok = false
    var dys: Array = []
    for i in range(per_frame.size() - 1):
        for a in per_frame[i]:
            for b in per_frame[i + 1]:
                if absi(a["x0"] - b["x0"]) <= 6 and absi(a["len"] - b["len"]) <= 6:
                    var dy := float((b["y0"] + b["y1"]) - (a["y0"] + a["y1"])) * 0.5
                    if absf(dy) < 100.0:
                        dys.append(dy)
    var mean_dy := 0.0
    for v in dys:
        mean_dy += v
    mean_dy = mean_dy / maxf(dys.size(), 1.0)
    print("   dropouts: %d/160 frames with events, %d tracked pairs, mean vertical step %.2f lines/frame" % [frames_with, dys.size(), mean_dy])
    _check(frames_with >= 10, "C7 dropouts occur (%d of 160 frames)" % frames_with)
    _check(thick_ok, "C7 dropout events are thin horizontal lines (<= 4 lines tall)")
    _check(len_ok, "C7 dropout lengths within 8-80 px")
    _check(dys.size() >= 5, "C7 dropouts persist across frames (%d tracked pairs)" % dys.size())
    _check(mean_dy > 1.5 and mean_dy < 3.5, "C7 dropouts drift vertically ~2.5 lines/frame (measured %.2f)" % mean_dy)



# ------------------------------------------------------------------ C7b tracking
func _test_c7b() -> void:
    # per-line horizontal displacement is spatially correlated, the band moves, the rest of the picture is still
    var pat := _image(func(x, y):
        var v := 0.5 + 0.22 * sin(TAU * 0.031 * x) + 0.15 * sin(TAU * 0.0113 * x + 1.0) + 0.1 * sin(TAU * 0.067 * x + 2.0)
        return Color(v, v, v))
    var pt := _clean()
    pt.tracking_rate = 1.0
    pt.tracking_amount_px = 30.0
    pt.tracking_height_lines = 40.0
    pt.tracking_snow = 0.0
    pt.tracking_speed = 0.8
    _use(_clean(), pat)
    var best_frame := -1
    var best_peak := 0.0
    var best_shifts: Array = []
    for f in range(0, 240, 12):
        _pipe.profile = _clean()
        await _render(f, 2)
        var ref := _decoded()
        _pipe.profile = pt
        await _render(f, 2)
        var s := _row_shifts(_decoded(), ref)
        var peak := 0.0
        for v in s:
            peak = maxf(peak, absf(v))
        if peak > best_peak:
            best_peak = peak
            best_frame = f
            best_shifts = s
    print("   tracking: strongest band at frame %d, peak displacement %.0f px" % [best_frame, best_peak])
    _check(best_peak >= 10.0, "C7 tracking band displaces lines by >= 10 px (peak %.0f)" % best_peak)
    var band_c := 0
    for i in best_shifts.size():
        if absf(best_shifts[i]) > absf(best_shifts[band_c]):
            band_c = i
    var diffs: Array = []  # only inside the band (+-10 sampled rows = +-20 lines): outside it everything is 0
    for i in range(maxi(band_c - 10, 1), mini(band_c + 10, best_shifts.size() - 1)):
        diffs.append(absf(best_shifts[i] - best_shifts[i - 1]))
    var med_step := _median(diffs)
    var far: Array = []
    for i in best_shifts.size():
        if absi(i - band_c) > 40 and absi(i - band_c) < best_shifts.size() - 40:
            far.append(absf(best_shifts[i]))
    print("   tracking: in-band median step between sampled rows %.2f px (peak %.0f px; rows sampled every 2), far-from-band median |shift| %.2f px" % [med_step, best_peak, _median(far)])
    var expected_step := best_peak / (pt.tracking_height_lines * 0.5) * 2.0  # band slope per 2 lines
    _check(med_step <= 1.5 * expected_step and med_step < 0.25 * best_peak, "C7 displacement is line-correlated inside the band (median step %.2f px vs %.2f expected from the band slope; per-pixel random would be ~peak %.0f)" % [med_step, expected_step, best_peak])
    _check(_median(far) <= 1.0, "C7 picture outside the band is undisturbed (median %.2f px)" % _median(far))
    _pipe.profile = _clean()
    await _render(best_frame + 6, 2)
    var ref2 := _decoded()
    _pipe.profile = pt
    await _render(best_frame + 6, 2)
    var s2 := _row_shifts(_decoded(), ref2)
    var c2 := 0
    for i in s2.size():
        if absf(s2[i]) > absf(s2[c2]):
            c2 = i
    var moved := absi(c2 - band_c) * 2
    print("   tracking: band centre row %d -> %d over 6 frames (%d lines)" % [band_c * 2, c2 * 2, moved])
    _check(moved >= 2 and moved <= 24, "C7 tracking band moves vertically over time (%d lines in 6 frames)" % moved)


## Integer horizontal shift per sampled row (every 2nd row) that best aligns `img` to `ref`.
func _row_shifts(img: PackedByteArray, ref: PackedByteArray) -> Array:
    var out: Array = []
    for y in range(0, H, 2):
        var best := 0
        var best_ssd := 1e30
        for s in range(-45, 46):
            var ssd := 0.0
            for x in range(60, 260, 2):
                var a := float(img[(y * W + x) * 4])
                var b := float(ref[(y * W + x + s) * 4])
                ssd += (a - b) * (a - b)
            if ssd < best_ssd:
                best_ssd = ssd
                best = s
        out.append(float(best))
    return out


# ------------------------------------------------------------------ C8 head switching
func _test_c8() -> void:
    var pat := _image(func(x, y):
        var v := 0.5 + 0.22 * sin(TAU * 0.031 * x) + 0.15 * sin(TAU * 0.0113 * x + 1.0) + 0.1 * sin(TAU * 0.067 * x + 2.0)
        return Color(v, v, v))
    for lines in [8.0, 16.0]:
        _use(_clean(), pat)
        await _render(50)
        var ref := _decoded()
        var p := _clean()
        p.headswitch_lines = lines
        p.headswitch_shift_px = 20.0
        p.headswitch_noise = 0.5
        _use(p, pat)
        await _render(50)
        var d := _decoded()
        var first_bad := H
        var top_max := 0.0
        var bottom_mean := 0.0
        var nb := 0
        for y in H:
            var md := 0.0
            for x in range(0, W, 2):
                md = maxf(md, absf(float(d[(y * W + x) * 4]) - float(ref[(y * W + x) * 4])) / 255.0)
            if md > 0.02 and first_bad == H:
                first_bad = y
            if y < H - int(lines) - 2:
                top_max = maxf(top_max, md)
            elif y >= H - 3:
                bottom_mean += md
                nb += 1
        bottom_mean /= nb
        print("   head switching %d lines: first disturbed row %d (expected ~%d), undisturbed-area max diff %.3f, bottom diff %.3f" % [lines, first_bad, H - int(lines), top_max, bottom_mean])
        _check(top_max < 0.02, "C8 (%d lines) picture above the switching zone is untouched" % lines)
        _check(absi(first_bad - (H - int(lines))) <= 3, "C8 disturbance starts at row %d, expected ~%d" % [first_bad, H - int(lines)])
        _check(bottom_mean > 0.05, "C8 (%d lines) bottom rows are visibly disturbed (%.3f)" % [lines, bottom_mean])
