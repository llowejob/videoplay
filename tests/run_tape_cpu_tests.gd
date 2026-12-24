extends SceneTree
## CPU-only tests for the Layer 2 logic (tape buffer, wear, transport).
##   godot --headless --path . -s res://tests/run_tape_cpu_tests.gd

var _fails: Array[String] = []
var _passes := 0


func _init() -> void:
    _test_memory_table()
    _test_wrap_and_order()
    _test_rejections()
    _test_ceiling()
    _test_wear()
    _test_transport_table()
    _test_transport_prereqs_and_power()
    _test_transport_motion()
    _test_determinism()
    _test_markers_and_store()
    print("---- tape cpu tests: %d passed, %d failed" % [_passes, _fails.size()])
    for f in _fails:
        print("FAIL: ", f)
    quit(1 if not _fails.is_empty() else 0)


func _check(cond: bool, msg: String) -> void:
    if cond:
        _passes += 1
    else:
        _fails.append(msg)


func _sector(tag: int) -> PackedByteArray:
    var b := PackedByteArray()
    b.resize(VHSTapeBuffer.SECTOR_BYTES)
    b.fill(tag & 255)
    return b


func _test_memory_table() -> void:
    _check(VHSTapeBuffer.SECTOR_BYTES == VHSSignalFormat.RAW_FRAME_BYTES, "sector = format payload")
    _check(VHSTapeBuffer.SECTOR_BYTES % 256 == 0, "sector is 256-aligned")
    var t := VHSTapeBuffer.new(60.0, 30, 512 * 1024 * 1024, 4).allocation_table()
    _check(t["capacity_frames"] == 1800, "60 s = 1800 frames")
    _check(t["video_payload"] == 207360000, "payload 207,360,000 B")
    _check(t["tape_sector_metadata"] == 1800 * 28, "metadata 28 B/slot")
    _check(t["gpu_to_cpu_staging_max_inflight"] == 4 * 115200, "staging pool = 4 sectors")
    _check(t["total"] <= t["ram_ceiling"], "table total within ceiling")
    _check(not t["clamped_by_ceiling"], "not clamped at 512 MiB")


func _test_wrap_and_order() -> void:
    var b := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)  # capacity 10
    _check(b.capacity == 10, "capacity 10")
    _check(b.oldest_valid() == -1 and b.newest_frame() == -1, "empty tape")
    for n in 25:
        _check(b.write(n, n, _sector(n), n * 2) == VHSTapeBuffer.WriteResult.OK, "write %d ok" % n)
    _check(b.newest_frame() == 24 and b.oldest_valid() == 15, "after 25 writes window is 15..24")
    for n in range(0, 15):
        _check(not b.has_frame(n), "frame %d overwritten" % n)
    for n in range(15, 25):
        _check(b.has_frame(n) and b.get_sector(n)[0] == (n & 255) and b.signal_frame_of(n) == n * 2, "frame %d intact" % n)
    _check(b.generation_for(24) == 2 and b.generation_for(9) == 0, "generation = lap number")
    _check(b.stats["overwritten"] == 15, "15 sectors overwritten, oldest first")
    _check(b.status()["utilisation"] == 1.0, "utilisation 1.0 when full")
    # out-of-order completion inside the window
    var c := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)
    for n in [5, 3, 4, 0, 1, 2]:
        c.write(n, n, _sector(n), n)
    _check(c.newest_frame() == 5 and c.oldest_valid() == 0, "out-of-order writes keep ordering")
    for n in 6:
        _check(c.get_sector(n)[0] == n, "out-of-order frame %d correct" % n)
    # holes from skipped frames
    var d := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)
    d.write(2, 0, _sector(2), 2)
    d.write(4, 1, _sector(4), 4)
    _check(d.oldest_valid() == 2 and not d.has_frame(3), "holes are reported as missing")


func _test_rejections() -> void:
    var b := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)
    _check(b.write(0, 0, PackedByteArray([1, 2, 3]), 0) == VHSTapeBuffer.WriteResult.BAD_SIZE, "wrong size rejected")
    _check(b.write(-1, 0, _sector(0), 0) == VHSTapeBuffer.WriteResult.BAD_FRAME, "negative frame rejected")
    for n in 30:
        b.write(n, n, _sector(n), n)
    _check(b.write(5, 99, _sector(5), 5) == VHSTapeBuffer.WriteResult.STALE, "stale (lapped) frame rejected")
    _check(b.get_sector(25)[0] == 25, "stale write did not clobber a newer sector")
    _check(b.write(29, 100, _sector(77), 29) == VHSTapeBuffer.WriteResult.OK and b.stats["duplicates"] == 1, "duplicate counted")
    _check(b.stats["rejected_size"] == 1 and b.stats["rejected_stale"] == 1, "reject counters")


func _test_ceiling() -> void:
    var ceiling := 50 * 1000 * 1000
    var b := VHSTapeBuffer.new(60.0, 30, ceiling, 4)
    var t := b.allocation_table()
    _check(t["clamped_by_ceiling"] and b.capacity < 1800, "capacity clamped by a 50 MB ceiling (%d frames)" % b.capacity)
    _check(t["total"] <= ceiling, "clamped total %d <= ceiling" % t["total"])
    var one_more := b.capacity + 1
    var over := one_more * (VHSTapeBuffer.SECTOR_BYTES + VHSTapeBuffer.META_BYTES_PER_SLOT + VHSTapeBuffer.SLOT_OVERHEAD_EST) + 4 * 115200
    _check(over > ceiling, "one more frame would exceed the ceiling (clamp is tight)")
    for n in b.capacity + 20:  # fill beyond capacity: payload accounting must not grow
        b.write(n, n, _sector(n), n)
    _check(b.allocation_table()["total"] <= ceiling, "total stays within ceiling after wrapping")


func _test_wear() -> void:
    var w := VHSTapeWear.new()
    var p := VHSProfile.preset(&"clean")
    _check(w.overrides(p, 0).is_empty(), "lap 0 is pristine")
    var g1 := w.overrides(p, 1)
    var g3 := w.overrides(p, 3)
    _check(g3[&"luma_noise"] > g1[&"luma_noise"] and g1[&"luma_noise"] > p.luma_noise, "noise grows per generation")
    _check(g3[&"chroma_sigma_px"] > g1[&"chroma_sigma_px"], "chroma blur grows per generation")
    _check(w.overrides(p, 100)[&"luma_noise"] == w.overrides(p, w.max_generation)[&"luma_noise"], "wear saturates at max_generation")
    w.enabled = false
    _check(w.overrides(p, 5).is_empty(), "disabled wear has no effect")


# ------------------------------------------------------------------ transport
const S := VHSTransport.State
const C := VHSTransport.Cmd


func _ready_transport(state: VHSTransport.State) -> VHSTransport:
    var t := VHSTransport.new()
    t.set_tape_range(0, 100)
    t.command(C.INSERT)
    t.playhead = 50.0
    match state:
        S.EJECT:
            t.command(C.EJECT)
        S.STOPPED:
            pass
        S.REC:
            t.command(C.REC)
        S.PLAY:
            t.command(C.PLAY)
        S.PAUSE:
            t.command(C.PLAY)
            t.command(C.PAUSE)
        S.REWIND:
            t.command(C.REWIND)
        S.FAST_FORWARD:
            t.command(C.FAST_FORWARD)
    return t


func _test_transport_table() -> void:
    # expected[state][cmd] = resulting state, or -1 when the command is rejected (tape, data, power all OK)
    var expected := {
        S.EJECT: {C.INSERT: S.STOPPED, C.EJECT: -1, C.STOP: -1, C.REC: -1, C.PLAY: -1, C.PAUSE: -1, C.REWIND: -1, C.FAST_FORWARD: -1},
        S.STOPPED: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: S.REC, C.PLAY: S.PLAY, C.PAUSE: -1, C.REWIND: S.REWIND, C.FAST_FORWARD: S.FAST_FORWARD},
        S.REC: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: S.REC, C.PLAY: S.PLAY, C.PAUSE: -1, C.REWIND: -1, C.FAST_FORWARD: -1},
        S.PLAY: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: S.REC, C.PLAY: S.PLAY, C.PAUSE: S.PAUSE, C.REWIND: S.REWIND, C.FAST_FORWARD: S.FAST_FORWARD},
        S.PAUSE: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: S.REC, C.PLAY: S.PLAY, C.PAUSE: S.PLAY, C.REWIND: S.REWIND, C.FAST_FORWARD: S.FAST_FORWARD},
        S.REWIND: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: -1, C.PLAY: S.PLAY, C.PAUSE: S.PAUSE, C.REWIND: S.REWIND, C.FAST_FORWARD: S.FAST_FORWARD},
        S.FAST_FORWARD: {C.INSERT: -1, C.EJECT: S.EJECT, C.STOP: S.STOPPED, C.REC: -1, C.PLAY: S.PLAY, C.PAUSE: S.PAUSE, C.REWIND: S.REWIND, C.FAST_FORWARD: S.FAST_FORWARD},
    }
    for st in expected:
        for cmd in expected[st]:
            var t := _ready_transport(st)
            _check(t.state == st, "setup reaches state %d" % st)
            var ok := t.command(cmd)
            var want: int = expected[st][cmd]
            if want == -1:
                _check(not ok and t.state == st, "state %d + cmd %d is rejected and changes nothing" % [st, cmd])
            else:
                _check(ok and t.state == want, "state %d + cmd %d -> %d (got %d)" % [st, cmd, want, t.state])


func _test_transport_prereqs_and_power() -> void:
    var t := VHSTransport.new()  # no tape
    for cmd in [C.EJECT, C.STOP, C.REC, C.PLAY, C.PAUSE, C.REWIND, C.FAST_FORWARD]:
        _check(not t.command(cmd), "no tape: cmd %d rejected" % cmd)
    t.command(C.INSERT)
    _check(t.state == S.STOPPED, "insert -> STOPPED")
    for cmd in [C.PLAY, C.REWIND, C.FAST_FORWARD]:
        _check(not t.command(cmd), "empty tape: cmd %d rejected" % cmd)
    _check(t.command(C.REC), "empty tape can record")
    # camera power
    t.set_camera_power(false)
    _check(t.state == S.STOPPED, "camera power loss stops recording")
    _check(not t.command(C.REC), "cannot record without camera power")
    _check(t.display() == VHSTransport.Display.OFF, "no camera, not playing -> display off")
    t.set_camera_power(true)
    _check(t.display() == VHSTransport.Display.LIVE, "camera on, STOPPED -> live monitor")
    # record tab
    t.set_write_enabled(false)
    _check(not t.command(C.REC), "write-protected tape cannot record")
    t.set_write_enabled(true)
    t.command(C.REC)
    _check(t.archiving(), "REC archives when tape, camera and tab are OK")
    t.set_write_enabled(false)
    _check(t.state == S.STOPPED and not t.archiving(), "removing the tab mid-record stops it")
    t.set_write_enabled(true)
    # monitor power is independent of transport
    t.command(C.REC)
    t.set_monitor_power(false)
    _check(t.state == S.REC and t.archiving() and t.display() == VHSTransport.Display.OFF, "monitor off: still recording, display off")
    t.set_monitor_power(true)
    # display mapping
    t.set_tape_range(0, 10)
    for pair in [[S.REC, VHSTransport.Display.LIVE], [S.PLAY, VHSTransport.Display.PLAYBACK], [S.PAUSE, VHSTransport.Display.PLAYBACK], [S.REWIND, VHSTransport.Display.PLAYBACK], [S.FAST_FORWARD, VHSTransport.Display.PLAYBACK], [S.STOPPED, VHSTransport.Display.LIVE], [S.EJECT, VHSTransport.Display.LIVE]]:
        t.state = pair[0]
        _check(t.display() == pair[1], "display mapping for state %d" % pair[0])
    # playback with the monitor on while the camera is off still works
    t.state = S.PLAY
    t.set_camera_power(false)
    _check(t.display() == VHSTransport.Display.PLAYBACK, "playback does not need camera power")
    # eject keeps nothing playing
    t.set_camera_power(true)
    t.command(C.EJECT)
    _check(not t.tape_inserted and t.state == S.EJECT and not t.archiving(), "eject: no tape, no recording")


func _test_transport_motion() -> void:
    var t := VHSTransport.new()
    t.set_tape_range(0, 299)
    t.command(C.INSERT)
    t.command(C.PLAY)
    t.tick(1.0)
    _check(is_equal_approx(t.playhead, 30.0), "PLAY advances 30 frames per second (got %f)" % t.playhead)
    t.command(C.FAST_FORWARD)
    t.tick(1.0)
    _check(is_equal_approx(t.playhead, 270.0), "FF advances 8x")
    t.tick(1.0)
    _check(t.state == S.STOPPED and t.playhead == 299.0, "FF stops at the end of tape")
    t.command(C.REWIND)
    t.tick(10.0)
    _check(t.state == S.STOPPED and t.playhead == 0.0, "REWIND stops at the start of tape")
    t.command(C.PLAY)
    t.tick(1.0)
    t.command(C.PAUSE)
    var held := t.playhead
    t.tick(5.0)
    _check(t.playhead == held, "PAUSE holds the head")
    t.command(C.REC)
    t.set_tape_range(0, 400)
    t.tick(0.1)
    _check(t.playhead == 400.0, "REC follows the live edge")


func _test_determinism() -> void:
    var trace_a := _run_script()
    var trace_b := _run_script()
    _check(trace_a == trace_b, "identical command scripts give identical traces")
    _check(trace_a.size() >= 10, "trace is non-trivial")


func _run_script() -> Array:
    var t := VHSTransport.new()
    t.set_tape_range(0, 200)
    var out: Array = []
    var script := [[C.INSERT, 0.0], [C.PLAY, 0.5], [C.PAUSE, 0.3], [C.PAUSE, 0.3], [C.FAST_FORWARD, 0.4], [C.REWIND, 1.0], [C.STOP, 0.0], [C.REC, 0.2], [C.PLAY, 1.1], [C.EJECT, 0.0]]
    for step in script:
        var ok := t.command(step[0])
        t.tick(step[1])
        out.append([ok, t.state, snappedf(t.playhead, 0.001), t.display()])
    return out


# ------------------------------------------------------------------ markers, tapes, persistence
func _test_markers_and_store() -> void:
    var b := VHSTapeBuffer.new(10.0 / 30.0, 30, 64 * 1024 * 1024, 4)
    for n in 8:
        b.write(n, n, _sector(n), n * 3)
    _check(b.add_marker(2, "door", {"room": "attic"}) and b.add_marker(2, "second", {}) and b.add_marker(5, "tape_found", {"n": 3}), "markers can be added")
    _check(b.markers_at(2).size() == 2 and b.markers_at(3).is_empty(), "markers_at returns the stamps of one frame")
    _check(b.markers_in(0, 5).size() == 3 and b.markers_in(3, 5).size() == 1 and b.markers_in(6, 9).is_empty(), "markers_in ranges")
    _check(b.markers_in(0, 9)[0]["id"] == "door" and b.markers_in(0, 9)[2]["id"] == "tape_found", "markers come back in frame order")
    for n in range(8, 14):  # lap the tape: frames 0-3 are overwritten
        b.write(n, n, _sector(n), n * 3)
    _check(b.markers_at(2).is_empty(), "markers die with the footage they were stamped on")
    _check(b.markers_at(5).size() == 1, "markers on frames still on tape survive")
    _check(not b.add_marker(1, "too old", {}), "cannot stamp a frame that is no longer on the tape")

    # tape object
    var t := VHSTape.new(10.0 / 30.0, 64, "t1", "Attic tape")
    _check(t.is_blank() and t.duration_seconds() == 0.0, "new tape is blank")
    for n in 6:
        t.buffer.write(n, n, _sector(n), 100 + n, 7)
    t.buffer.add_marker(3, "found", {"who": "player", "count": 2})
    t.write_protected = true
    t.user_data = {"found_in": "attic", "depth": 2}
    _check(not t.is_blank() and is_equal_approx(t.duration_seconds(), 6.0 / 30.0), "tape reports its duration")

    # save -> load round trip, in chunks
    var path := "user://vhs_test_tape.vhst"
    var job := VHSTapeStore.begin_save(t, path)
    _check(job.error == OK, "save job opens the file")
    var calls := 0
    while not job.step(2):
        calls += 1
    _check(job.done and job.error == OK and calls >= 2, "save runs in chunks (%d extra calls)" % calls)
    var load := VHSTapeStore.begin_load(path, 64)
    _check(load.error == OK, "load reads the header")
    var lcalls := 0
    while not load.step(2):
        lcalls += 1
    _check(load.done and load.error == OK and load.tape != null, "load finishes (%s)" % load.error_message)
    if load.tape != null:
        var u := load.tape
        _check(u.id == "t1" and u.label == "Attic tape" and u.write_protected, "tape identity and record tab restored")
        _check(u.user_data.get("found_in") == "attic" and int(u.user_data.get("depth")) == 2, "game user_data restored")
        var same := u.buffer.capacity == t.buffer.capacity and u.buffer.newest_frame() == t.buffer.newest_frame() and u.buffer.oldest_valid() == t.buffer.oldest_valid()
        for n in 6:
            same = same and u.buffer.get_sector(n) == t.buffer.get_sector(n) and u.buffer.signal_frame_of(n) == 100 + n and u.buffer.flags_of(n) == 7
        _check(same, "every sector, signal frame number and flag round-trips byte for byte")
        var m := u.buffer.markers_at(3)
        _check(m.size() == 1 and m[0]["id"] == "found" and m[0]["data"]["who"] == "player", "markers round-trip")

    # damage detection
    var bytes := FileAccess.get_file_as_bytes(path)
    var tampered := bytes.duplicate()
    tampered[200000] = tampered[200000] ^ 0xFF
    var f := FileAccess.open("user://vhs_test_bad.vhst", FileAccess.WRITE)
    f.store_buffer(tampered)
    f.close()
    var bad := VHSTapeStore.begin_load("user://vhs_test_bad.vhst", 64)
    while not bad.step(4):
        pass
    _check(bad.error == ERR_FILE_CORRUPT and bad.tape == null, "a flipped byte is detected (%s)" % bad.error_message)
    f = FileAccess.open("user://vhs_test_trunc.vhst", FileAccess.WRITE)
    f.store_buffer(bytes.slice(0, bytes.size() - 300000))
    f.close()
    var tr := VHSTapeStore.begin_load("user://vhs_test_trunc.vhst", 64)
    while not tr.step(4):
        pass
    _check(tr.error == ERR_FILE_CORRUPT, "a truncated file is detected (%s)" % tr.error_message)
    f = FileAccess.open("user://vhs_test_junk.vhst", FileAccess.WRITE)
    f.store_string("this is not a tape")
    f.close()
    _check(VHSTapeStore.begin_load("user://vhs_test_junk.vhst", 64).error == ERR_FILE_UNRECOGNIZED, "a non-tape file is refused")
    var future := bytes.duplicate()
    future.encode_u16(4, 99)
    f = FileAccess.open("user://vhs_test_future.vhst", FileAccess.WRITE)
    f.store_buffer(future)
    f.close()
    var fj := VHSTapeStore.begin_load("user://vhs_test_future.vhst", 64)
    _check(fj.error == ERR_INVALID_DATA and fj.error_message.contains("version"), "an unknown file version is refused (%s)" % fj.error_message)
    var sig := bytes.duplicate()
    sig.encode_u16(6, 2)
    f = FileAccess.open("user://vhs_test_sig.vhst", FileAccess.WRITE)
    f.store_buffer(sig)
    f.close()
    _check(VHSTapeStore.begin_load("user://vhs_test_sig.vhst", 64).error == ERR_INVALID_DATA, "a different signal format version is refused")
    var big := VHSTape.new(60.0, 256, "big", "")
    var bigjob := VHSTapeStore.begin_save(big, "user://vhs_test_big.vhst")
    while not bigjob.step(100):
        pass
    var tiny_ceiling := VHSTapeStore.begin_load("user://vhs_test_big.vhst", 1)
    _check(tiny_ceiling.error == ERR_OUT_OF_MEMORY, "loading respects the RAM ceiling (%s)" % tiny_ceiling.error_message)
    _check(VHSTapeStore.begin_load("user://does_not_exist.vhst", 64).error == ERR_FILE_CANT_OPEN, "a missing file reports an error")
    for p in ["vhs_test_tape", "vhs_test_bad", "vhs_test_trunc", "vhs_test_junk", "vhs_test_future", "vhs_test_sig", "vhs_test_big"]:
        DirAccess.remove_absolute("user://%s.vhst" % p)
