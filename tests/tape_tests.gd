extends Control
## Layer 2 GPU tests: repack/readback exactness, record -> playback bit-identity, skipping, cancellation,
## generation loss, the deck/transport integration, allocation stability and the camera rig.
##   godot --path . res://tests/tape_tests.tscn -- --only=T1,T2     (omit --only to run all)
## Readback via get_image() is used here only to inspect results (never on the live path).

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
    _pipe.size = Vector2(W, H)
    _pipe.manual_stepping = true
    add_child(_pipe)
    var content := VHSTestContent.new()
    content.frozen = true
    content.fade_cycle = false
    _pipe.capture_viewport.add_child(content)
    await _settle(4)
    for id in ["T1", "T2", "T3", "T4", "T5", "T6", "T7", "T8", "T9", "T10", "T11", "T12"]:
        if _only.is_empty() or id in _only:
            await call("_test_" + id.to_lower())
    print("---- tape gpu tests: %d passed, %d failed" % [_passes, _fails.size()])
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


func _settle(n: int = 4) -> void:
    for i in n:
        await RenderingServer.frame_post_draw


func _bytes(tex: Texture2D) -> PackedByteArray:
    var img := tex.get_image()
    img.convert(Image.FORMAT_RGBA8)
    return img.get_data()


func _hash_bytes(b: PackedByteArray) -> String:
    var ctx := HashingContext.new()
    ctx.start(HashingContext.HASH_SHA256)
    ctx.update(b)
    return ctx.finish().hex_encode()


func _decoded_hash() -> String:
    return _hash_bytes(_bytes(_pipe.get_output_texture()))


func _pack_expected() -> PackedByteArray:
    var yb := _bytes(_pipe.get_luma_plane_texture())
    var cb := _bytes(_pipe.get_chroma_plane_texture())
    var out := PackedByteArray()
    out.resize(115200)
    for row in 240:
        for ox in 80:
            for k in 4:
                out[(row * 80 + ox) * 4 + k] = yb[(row * 320 + ox * 4 + k) * 4]
    for row in 120:
        for ox in 80:
            for k in 2:
                var src := (row * 160 + ox * 2 + k) * 4
                var dst := ((240 + row) * 80 + ox) * 4 + k * 2
                out[dst] = cb[src]
                out[dst + 1] = cb[src + 1]
    return out


func _new_recorder(buffer: VHSTapeBuffer) -> VHSTapeRecorder:
    var rec := VHSTapeRecorder.new()
    add_child(rec)
    rec.attach(_pipe, buffer)
    return rec


func _flat_source(v: float) -> ImageTexture:
    var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
    img.fill(Color(v, v, v))
    return ImageTexture.create_from_image(img)


func _std_of_luma(sector: PackedByteArray) -> float:
    var n := 76800
    var m := 0.0
    for i in n:
        m += sector[i]
    m /= n
    var v := 0.0
    for i in n:
        v += (sector[i] - m) * (sector[i] - m)
    return sqrt(v / n)


# ------------------------------------------------------------------ T1 repack + async readback exactness
func _test_t1() -> void:
    _pipe.profile = VHSProfile.preset(&"sp")
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4)
    var rec := _new_recorder(buffer)
    rec.recording = true
    var expected: Array = []
    for n in 20:
        _pipe.step(100 + n)
        await _settle(4)
        expected.append(_pack_expected())
    await _settle(4)
    var exact := 0
    var first_bad := -1
    for n in 20:
        if buffer.has_frame(n) and buffer.get_sector(n) == expected[n]:
            exact += 1
        elif first_bad < 0:
            first_bad = n
    print("   sector stats: %s, requests %s" % [buffer.stats, rec.stats])
    _check(exact == 20, "T1 all 20 archived sectors are bit-identical to the Y/C planes packed on the CPU (exact %d/20, first bad %d)" % [exact, first_bad])
    _check(buffer.get_sector(0).size() == 115200, "T1 sector is exactly 115,200 bytes (not 307,200)")
    _check(rec.stats["skipped_inflight"] == 0 and rec.stats["completed"] == 20, "T1 no frames skipped at 1 request per 4 frames")
    _check(buffer.signal_frame_of(7) == 107, "T1 signal frame number stored with each sector")
    rec.recording = false
    rec.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T2 record -> playback bit identity
func _test_t2() -> void:
    _pipe.profile = VHSProfile.preset(&"worn")
    _pipe.signal_seed = 77
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4)
    var rec := _new_recorder(buffer)
    rec.recording = true
    var live: Array = []
    for n in 16:
        _pipe.step(200 + n)
        await _settle(4)
        live.append(_decoded_hash())
    rec.recording = false
    await _settle(4)
    var same := 0
    for n in 16:
        _pipe.playback_load_packed(buffer.get_sector(n), buffer.signal_frame_of(n))
        await _settle(3)
        if _decoded_hash() == live[n]:
            same += 1
    _check(_pipe.is_playback(), "T2 pipeline reports playback mode")
    _check(same == 16, "T2 replayed picture is bit-identical to the live monitor for all 16 frames (%d/16)" % same)
    # live and playback must differ from each other across frames (not a frozen image)
    _check(live[0] != live[5] and live[5] != live[10], "T2 live frames differ from each other")
    _pipe.playback_end()
    _pipe.step(203)
    await _settle(4)
    _check(not _pipe.is_playback() and _decoded_hash() == live[3], "T2 after playback_end the live signal is back and matches frame 203")
    rec.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T3 never blocks: skip when staging is exhausted
func _test_t3() -> void:
    _pipe.profile = VHSProfile.preset(&"sp")
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 0)  # zero in-flight slots
    var rec := _new_recorder(buffer)
    rec.recording = true
    var hashes := {}
    for n in 8:
        _pipe.step(300 + n)
        await _settle(3)
        hashes[_decoded_hash()] = true
    _check(rec.stats["skipped_inflight"] == 8 and rec.stats["requested"] == 0, "T3 all 8 frames skipped when the in-flight pool is empty (skipped %d)" % rec.stats["skipped_inflight"])
    _check(buffer.newest_frame() == -1, "T3 nothing written while skipping")
    _check(hashes.size() >= 7, "T3 live display kept updating while archiving was skipping (%d distinct frames of 8)" % hashes.size())
    rec.recording = false
    rec.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T4 cancellation
func _test_t4() -> void:
    _pipe.profile = VHSProfile.preset(&"sp")
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4)
    var rec := _new_recorder(buffer)
    rec.recording = true
    _pipe.step(400)
    await RenderingServer.frame_post_draw  # the request is issued in this frame's post-draw
    var inflight_before := rec.inflight_count()
    rec.cancel_inflight()
    await _settle(4)
    print("   in flight at cancel: %d, stats %s" % [inflight_before, rec.stats])
    _check(inflight_before == 1, "T4 a request was in flight when cancelled")
    _check(rec.stats["cancelled"] == 1 and buffer.newest_frame() == -1, "T4 cancelled request counted and its data not written")
    _pipe.step(401)
    await _settle(4)
    _check(buffer.has_frame(1), "T4 recording resumes normally after a cancel (tape frame numbering continues)")
    rec.recording = false
    rec.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T5 generation loss
func _test_t5() -> void:
    _pipe.profile = VHSProfile.preset(&"clean")
    _pipe.source_texture = _flat_source(0.5)
    var buffer := VHSTapeBuffer.new(6.0 / 30.0, 30, 64 * 1024 * 1024, 4)  # 6-frame tape
    _check(buffer.capacity == 6, "T5 tiny tape has 6 frames")
    var rec := _new_recorder(buffer)
    rec.recording = true
    var std_by_lap := {}
    for n in 18:
        _pipe.step(500 + n)
        await _settle(4)
        if n % 6 == 0:
            std_by_lap[n / 6] = _std_of_luma(buffer.get_sector(n))
    print("   luma noise (std, 8-bit codes) by lap: %s" % std_by_lap)
    _check(std_by_lap[0] < 0.3, "T5 lap 0 is pristine (std %.2f)" % std_by_lap[0])
    _check(std_by_lap[1] > 0.8 and std_by_lap[2] > 1.3 * std_by_lap[1], "T5 each overwrite lap adds noise (%.2f -> %.2f)" % [std_by_lap[1], std_by_lap[2]])
    _check(buffer.generation_for(12) == 2 and buffer.oldest_valid() == 12, "T5 generation metadata = lap number; window is the last lap")
    rec.recording = false
    rec.queue_free()
    _pipe.source_texture = null
    await _settle(2)


# ------------------------------------------------------------------ T6 deck + transport end to end
func _test_t6() -> void:
    _pipe.profile = VHSProfile.preset(&"worn")
    _pipe.signal_seed = 5
    var deck := VHSDeck.new()
    deck.drive_automatically = false
    deck.tape_seconds = 2.0
    deck.ram_ceiling_mb = 64
    add_child(deck)
    deck.setup(_pipe)
    var tr := deck.transport
    _check(deck.insert_tape(deck.blank_tape()) and tr.command(VHSTransport.Cmd.REC), "T6 insert + record accepted")
    var hashes := {}
    for n in 40:
        deck.advance(1.0 / 30.0)
        _pipe.step(600 + n)
        await _settle(4)
        hashes[_decoded_hash()] = true
    _check(hashes.size() >= 38, "T6 live monitor stays responsive while recording (%d distinct frames of 40)" % hashes.size())
    tr.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    await _settle(6)
    var newest := deck.buffer.newest_frame()
    print("   tape: newest %d oldest %d, recorder %s" % [newest, deck.buffer.oldest_valid(), deck.recorder.stats])
    _check(newest >= 38 and deck.buffer.oldest_valid() == 0, "T6 recorded ~40 frames (newest %d)" % newest)
    _check(not deck.recorder.recording and tr.display() == VHSTransport.Display.LIVE, "T6 STOP ends archiving and returns to the live monitor")

    # rewind
    tr.command(VHSTransport.Cmd.REWIND)
    var saw_overrides := false
    var saw_playback := false
    var steps := 0
    while tr.state == VHSTransport.State.REWIND and steps < 30:
        deck.advance(1.0 / 30.0)
        await _settle(2)
        if tr.state == VHSTransport.State.REWIND:  # (the last step may already have stopped at the start)
            saw_overrides = saw_overrides or not _pipe.decoder_overrides.is_empty()
            saw_playback = saw_playback or _pipe.is_playback()
        steps += 1
    _check(tr.state == VHSTransport.State.STOPPED and tr.shown_frame() == 0, "T6 REWIND ran back to the start of the tape in %d steps" % steps)
    _check(saw_overrides and saw_playback, "T6 shuttle artefacts were applied while rewinding and the picture came from tape")

    # play 1x: frames advance by one per signal frame
    var shown: Array = []
    deck.playback_frame_shown.connect(func(f): shown.append(f))
    tr.command(VHSTransport.Cmd.PLAY)
    for i in 10:
        deck.advance(1.0 / 30.0)
        await _settle(2)
    print("   frames shown while PLAY: %s" % [shown])
    var consecutive := shown.size() >= 9
    for i in range(1, shown.size()):
        consecutive = consecutive and shown[i] == shown[i - 1] + 1
    _check(consecutive, "T6 PLAY shows consecutive tape frames at 1x")

    # pause holds the frame but the artefacts move
    tr.command(VHSTransport.Cmd.PAUSE)
    var held := tr.shown_frame()
    deck.advance(0.0)
    await _settle(3)
    var p1 := _decoded_hash()
    deck.advance(1.0)
    await _settle(3)
    var p2 := _decoded_hash()
    _check(tr.shown_frame() == held and p1 != p2, "T6 PAUSE holds frame %d while the picture noise keeps moving" % held)

    # fast forward jumps ~8 frames per tick
    shown.clear()
    tr.command(VHSTransport.Cmd.FAST_FORWARD)
    for i in 3:
        deck.advance(1.0 / 30.0)
        await _settle(2)
    var ff_ok := shown.size() >= 2
    for i in range(1, shown.size()):
        ff_ok = ff_ok and absi(shown[i] - shown[i - 1] - 8) <= 1
    _check(ff_ok, "T6 FAST_FORWARD steps ~8 frames per signal frame (%s)" % [shown])
    for i in 20:
        deck.advance(1.0 / 30.0)
    await _settle(3)
    _check(tr.state == VHSTransport.State.STOPPED and not _pipe.is_playback(), "T6 end of tape stops and returns to the live picture")

    # power and media are independent of the transport
    tr.set_monitor_power(false)
    deck.advance(0.0)
    _check(not _pipe.visible, "T6 monitor power off hides the display")
    tr.set_monitor_power(true)
    var ejected := deck.eject_tape()
    deck.advance(0.0)
    _check(ejected != null and deck.tape == null and _pipe.visible and not deck.recorder.recording and not tr.tape_inserted, "T6 EJECT: tape handed back, live monitor still on, recording off")
    deck.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T7 no per-frame allocation while recording
func _test_t7() -> void:
    _pipe.profile = VHSProfile.preset(&"sp")
    var buffer := VHSTapeBuffer.new(1.0, 30, 64 * 1024 * 1024, 4)
    var rec := _new_recorder(buffer)
    rec.recording = true
    for n in 30:  # warm up (first readbacks may create staging resources)
        _pipe.step(700 + n)
        await _settle(3)
    var tex0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
    var buf0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
    for n in 90:
        _pipe.step(730 + n)
        await _settle(2)
    var tex1 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
    var buf1 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
    print("   texture mem %d -> %d, buffer mem %d -> %d, buffer RAM table total %d B" % [tex0, tex1, buf0, buf1, buffer.allocation_table()["total"]])
    _check(tex1 <= tex0, "T7 texture memory constant over 90 recorded frames")
    _check(buffer.allocation_table()["total"] <= buffer.ram_ceiling_bytes, "T7 tape RAM stays under the configured ceiling")
    rec.recording = false
    rec.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T8 camera rig
func _test_t8() -> void:
    _check(VHSCameraRig.pillarbox_rect(Vector2(1920, 1080)) == Rect2(240, 0, 1440, 1080), "T8 1920x1080 pillarboxes to a centred 1440x1080")
    _check(VHSCameraRig.pillarbox_rect(Vector2(800, 1000)) == Rect2(0, 200, 800, 600), "T8 a tall window letterboxes to 800x600")
    _check(VHSCameraRig.pillarbox_rect(Vector2(640, 480)) == Rect2(0, 0, 640, 480), "T8 a 4:3 window is used fully")

    var world := Node3D.new()
    add_child(world)
    var cam := Camera3D.new()
    world.add_child(cam)
    cam.fov = 61.0
    cam.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1, 0))
    var box := MeshInstance3D.new()
    var bm := BoxMesh.new()
    bm.size = Vector3(1.5, 1.5, 1.5)
    box.mesh = bm
    var m := StandardMaterial3D.new()
    m.albedo_color = Color(1, 0, 0)
    m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    box.material_override = m
    box.position = Vector3(0, 1, -3)
    world.add_child(box)

    var pipe2 := VHSSignalPipeline.new()
    pipe2.profile = VHSProfile.preset(&"clean")
    pipe2.manual_stepping = true
    add_child(pipe2)
    var rig := VHSCameraRig.new()
    add_child(rig)
    rig.setup(cam, pipe2)
    rig._process(0.0)
    await _settle(3)
    _check(rig.mirror.global_transform == cam.global_transform and is_equal_approx(rig.mirror.fov, 61.0), "T8 mirror camera copies transform and fov")
    _check(rig.mirror.current and not cam.current, "T8 only the mirror camera is current; the main window renders no 3D")
    _check(rig.listener != null and rig.listener.is_current(), "T8 an AudioListener3D takes over 3D audio")
    var vs := get_viewport().get_visible_rect().size
    var want := VHSCameraRig.pillarbox_rect(vs)
    _check(pipe2.position.is_equal_approx(want.position) and pipe2.size.is_equal_approx(want.size), "T8 pipeline is laid out in the pillarbox rect (%s)" % [want])
    pipe2.step(1)
    await _settle(5)
    var img := pipe2.get_output_texture().get_image()
    img.convert(Image.FORMAT_RGBA8)
    var c := img.get_pixel(img.get_width() / 2, img.get_height() / 2)
    print("   centre pixel through the rig: %s" % [c])
    _check(c.r > 0.5 and c.g < 0.3 and c.b < 0.3, "T8 the red box in front of the player camera appears red through the VHS pipeline")
    rig.enabled = false
    _check(cam.current and not rig.mirror.current and not pipe2.enabled, "T8 disabling the rig hands rendering back to the player camera")
    rig.queue_free()
    pipe2.queue_free()
    world.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ helpers for the multi-tape tests
func _flat_color(c: Color) -> ImageTexture:
    var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
    img.fill(c)
    return ImageTexture.create_from_image(img)


func _center_color(pipe: VHSSignalPipeline) -> Color:
    var img := pipe.get_output_texture().get_image()
    img.convert(Image.FORMAT_RGBA8)
    return img.get_pixel(img.get_width() / 2, img.get_height() / 2)


func _make_deck(pipe: VHSSignalPipeline, seconds: float = 1.0) -> VHSDeck:
    var deck := VHSDeck.new()
    deck.drive_automatically = false
    deck.tape_seconds = seconds
    deck.ram_ceiling_mb = 64
    add_child(deck)
    deck.setup(pipe)
    return deck


## Records `frames` frames of a flat colour on a fresh tape using _pipe, and returns the ejected tape.
func _record_flat_tape(c: Color, frames: int, tape_id: String, first_signal_frame: int = 900) -> VHSTape:
    _pipe.profile = VHSProfile.preset(&"clean")
    _pipe.source_texture = _flat_color(c)
    var deck := _make_deck(_pipe)
    deck.insert_tape(deck.blank_tape(tape_id))
    deck.transport.command(VHSTransport.Cmd.REC)
    for n in frames:
        deck.advance(1.0 / 30.0)
        _pipe.step(first_signal_frame + n)
        await _settle(4)
    await _settle(4)
    deck.transport.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    var t := deck.eject_tape()
    deck.queue_free()
    _pipe.source_texture = null
    await _settle(2)
    return t


# ------------------------------------------------------------------ T9 several tapes, swapped between decks
func _test_t9() -> void:
    _pipe.profile = VHSProfile.preset(&"clean")
    var deck := _make_deck(_pipe)
    var tape_a := deck.blank_tape("A", "red tape")
    var tape_b := deck.blank_tape("B", "blue tape")
    _pipe.source_texture = _flat_color(Color(1, 0, 0))
    _check(deck.insert_tape(tape_a) and deck.transport.command(VHSTransport.Cmd.REC), "T9 tape A inserted and recording")
    _check(not deck.insert_tape(tape_b), "T9 a second tape cannot be inserted while one is in the mechanism")
    for n in 12:
        deck.advance(1.0 / 30.0)
        _pipe.step(800 + n)
        await _settle(4)
    # one more frame; eject while its readback is still in flight
    deck.advance(1.0 / 30.0)
    _pipe.step(812)
    await RenderingServer.frame_post_draw
    var inflight := deck.recorder.inflight_count()
    var got_a := deck.eject_tape()
    _check(got_a == tape_a and deck.tape == null, "T9 eject hands back the tape object")
    _check(inflight >= 1, "T9 a readback was still in flight at eject time")
    _pipe.source_texture = _flat_color(Color(0, 0, 1))
    _check(deck.insert_tape(tape_b) and deck.transport.command(VHSTransport.Cmd.REC), "T9 tape B inserted and recording")
    for n in 12:
        deck.advance(1.0 / 30.0)
        _pipe.step(820 + n)
        await _settle(4)
    await _settle(4)
    print("   tape A frames 0..%d, tape B frames 0..%d" % [tape_a.buffer.newest_frame(), tape_b.buffer.newest_frame()])
    _check(tape_a.buffer.newest_frame() == 12 and tape_a.buffer.has_frame(12), "T9 the in-flight frame landed on tape A")
    _check(tape_b.buffer.newest_frame() == 11 and not tape_b.buffer.has_frame(12), "T9 and not on tape B (B holds only its own 12 frames)")
    deck.transport.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    deck.eject_tape()
    # play each tape back; the tape that was recorded determines the picture
    _pipe.source_texture = null
    for pair in [[tape_a, "red"], [tape_b, "blue"]]:
        deck.insert_tape(pair[0])
        deck.transport.command(VHSTransport.Cmd.PLAY)
        for i in 3:
            deck.advance(1.0 / 30.0)
            await _settle(3)
        var c := _center_color(_pipe)
        var ok: bool = (c.r > 0.6 and c.b < 0.3) if pair[1] == "red" else (c.b > 0.6 and c.r < 0.3)
        _check(ok, "T9 playing the %s tape shows %s (%s)" % [pair[1], pair[1], c])
        deck.eject_tape()
        deck.advance(0.0)
    deck.queue_free()
    await _settle(2)


# ------------------------------------------------------------------ T10 markers
func _test_t10() -> void:
    _pipe.profile = VHSProfile.preset(&"clean")
    _pipe.source_texture = _flat_color(Color(0.3, 0.6, 0.3))
    var deck := _make_deck(_pipe, 2.0)
    var tr := deck.transport
    _check(not deck.mark("nope"), "T10 cannot mark with no tape and no recording")
    deck.insert_tape(deck.blank_tape())
    tr.command(VHSTransport.Cmd.REC)
    for n in 30:
        deck.advance(1.0 / 30.0)
        _pipe.step(1000 + n)
        if n == 9:
            _check(deck.mark("a", {"k": "first"}), "T10 marker stamped while recording")
        if n == 19:
            deck.mark("b", {})
        await _settle(4)
    tr.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    await _settle(4)
    _check(not deck.mark("late"), "T10 marking after STOP is refused")
    _check(deck.buffer.markers_at(9).size() == 1 and deck.buffer.markers_at(19).size() == 1, "T10 markers sit on the frames being recorded")

    var events: Array = []
    deck.marker_reached.connect(func(m, d): events.append([m["id"], d]))
    tr.command(VHSTransport.Cmd.REWIND)
    for i in 12:
        deck.advance(1.0 / 30.0)
    _check(events == [["b", -1], ["a", -1]], "T10 rewinding passes b then a, direction -1 (got %s)" % [events])
    events.clear()
    tr.command(VHSTransport.Cmd.PLAY)
    for i in 40:
        deck.advance(1.0 / 30.0)
    _check(events == [["a", 1], ["b", 1]], "T10 playing passes a then b, direction +1 (got %s)" % [events])
    events.clear()
    tr.command(VHSTransport.Cmd.REWIND)
    for i in 12:
        deck.advance(1.0 / 30.0)
    events.clear()
    tr.command(VHSTransport.Cmd.FAST_FORWARD)
    for i in 12:
        deck.advance(1.0 / 30.0)
    _check(events == [["a", 1], ["b", 1]], "T10 fast-forward does not skip markers (got %s)" % [events])
    deck.eject_tape()
    deck.queue_free()
    _pipe.source_texture = null
    await _settle(2)


# ------------------------------------------------------------------ T11 a saved tape plays back exactly
func _test_t11() -> void:
    _pipe.profile = VHSProfile.preset(&"worn")
    _pipe.signal_seed = 31
    var deck := _make_deck(_pipe)
    deck.insert_tape(deck.blank_tape("saved", "Saved tape"))
    deck.transport.command(VHSTransport.Cmd.REC)
    var live: Array = []
    for n in 10:
        deck.advance(1.0 / 30.0)
        _pipe.step(1100 + n)
        if n == 4:
            deck.mark("event", {"where": "kitchen"})
        await _settle(4)
        live.append(_decoded_hash())
    await _settle(4)
    deck.transport.command(VHSTransport.Cmd.STOP)
    deck.advance(0.0)
    var tape := deck.eject_tape()
    tape.user_data = {"found_in": "cellar"}
    deck.queue_free()
    var path := "user://t11.vhst"
    var save := VHSTapeStore.begin_save(tape, path)
    var chunks := 0
    while not save.step(3):
        chunks += 1
        await get_tree().process_frame
    _check(save.error == OK and chunks >= 2, "T11 saved over %d frames without blocking" % chunks)
    var load := VHSTapeStore.begin_load(path, 64)
    while not load.step(3):
        await get_tree().process_frame
    _check(load.error == OK and load.tape != null, "T11 loaded (%s)" % load.error_message)
    var loaded := load.tape
    _check(loaded.user_data.get("found_in") == "cellar" and loaded.buffer.markers_at(4).size() == 1, "T11 game data and markers survived the disk")
    var same := 0
    for n in 10:
        _pipe.playback_load_packed(loaded.buffer.get_sector(n), loaded.buffer.signal_frame_of(n))
        await _settle(3)
        if _decoded_hash() == live[n]:
            same += 1
    _check(same == 10, "T11 the tape loaded from disk replays bit-identically to what was live (%d/10)" % same)
    _pipe.playback_end()
    DirAccess.remove_absolute(path)
    await _settle(2)


# ------------------------------------------------------------------ T12 an in-world TV plays a tape, and a camcorder films the TV
func _test_t12() -> void:
    var red_tape := await _record_flat_tape(Color(1, 0, 0), 10, "red")
    var world := Node3D.new()
    add_child(world)

    var tv_pipe := VHSSignalPipeline.new()
    tv_pipe.fill_parent = false
    tv_pipe.size = Vector2(W, H)
    tv_pipe.profile = VHSProfile.preset(&"clean")
    tv_pipe.manual_stepping = true
    add_child(tv_pipe)
    tv_pipe.visible = false  # never drawn on screen: it only feeds the TV mesh
    var tv_deck := _make_deck(tv_pipe)
    tv_deck.tv_mode = true

    var quad := MeshInstance3D.new()
    var qm := QuadMesh.new()
    qm.size = Vector2(1.6, 1.2)
    quad.mesh = qm
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_texture = tv_pipe.get_output_texture()
    quad.material_override = mat
    quad.position = Vector3(0, 1, -2)
    world.add_child(quad)

    # the game's normal camera looks at the TV through the main window
    var main_cam := Camera3D.new()
    world.add_child(main_cam)
    main_cam.position = Vector3(0, 1, 0)
    main_cam.current = true

    # a camcorder (its own pipeline + camera in the capture) also looks at the TV
    var cam_pipe := VHSSignalPipeline.new()
    cam_pipe.fill_parent = false
    cam_pipe.size = Vector2(W, H)
    cam_pipe.profile = VHSProfile.preset(&"clean")
    cam_pipe.manual_stepping = true
    add_child(cam_pipe)
    cam_pipe.visible = false
    var cam_cam := Camera3D.new()
    cam_pipe.capture_viewport.add_child(cam_cam)
    cam_cam.current = true
    cam_cam.global_position = Vector3(0, 1, 0)

    # no tape: the TV shows the blue "no signal" screen
    tv_deck.advance(0.0)
    await _settle(4)
    var img := get_viewport().get_texture().get_image()
    var idle := img.get_pixel(400, 300)
    _check(idle.b > 0.2 and idle.r < 0.25 and idle.g < 0.3, "T12 an idle TV shows the blue no-signal screen on its mesh (%s)" % idle)

    # tape in, PLAY: the red footage appears on the mesh
    _check(tv_deck.insert_tape(red_tape), "T12 the tape recorded by the camcorder deck fits the TV deck")
    tv_deck.transport.command(VHSTransport.Cmd.PLAY)
    for i in 3:
        tv_deck.advance(1.0 / 30.0)
        await _settle(3)
    img = get_viewport().get_texture().get_image()
    var playing := img.get_pixel(400, 300)
    _check(playing.r > 0.6 and playing.g < 0.3 and playing.b < 0.3, "T12 the playing tape shows red on the TV mesh (%s)" % playing)

    # the camcorder films the TV: footage of a tape playing on a TV
    cam_pipe.step(1)
    await _settle(5)
    var filmed := _center_color(cam_pipe)
    _check(filmed.r > 0.5 and filmed.g < 0.35 and filmed.b < 0.35, "T12 a camcorder pointed at the TV sees the tape on it (%s)" % filmed)

    # TV decks do not render a capture (cost control)
    _check(not tv_pipe.capture_enabled, "T12 TV mode turns off the capture and encoders")
    cam_pipe.queue_free()
    tv_pipe.queue_free()
    tv_deck.queue_free()
    world.queue_free()
    await _settle(3)
