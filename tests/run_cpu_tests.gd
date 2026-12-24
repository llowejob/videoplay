extends SceneTree
## CPU-only checks (no GPU needed):
##   godot --headless --path . -s res://tests/run_cpu_tests.gd
## Covers: format arithmetic, shader<->profile<->format sync, no live-path readback (B6).

var _fails: Array[String] = []
var _passes := 0


func _init() -> void:
    _test_format_arithmetic()
    _test_presets()
    _test_uniform_sync()
    _test_format_constants_in_shader()
    _test_no_live_readback()
    print("---- cpu tests: %d passed, %d failed" % [_passes, _fails.size()])
    for f in _fails:
        print("FAIL: ", f)
    quit(1 if not _fails.is_empty() else 0)


func _check(cond: bool, msg: String) -> void:
    if cond:
        _passes += 1
    else:
        _fails.append(msg)


func _test_format_arithmetic() -> void:
    _check(VHSSignalFormat.LUMA_BYTES == 76800, "luma bytes 76,800")
    _check(VHSSignalFormat.CHROMA_BYTES == 38400, "chroma bytes 38,400")
    _check(VHSSignalFormat.RAW_FRAME_BYTES == 115200, "raw frame 115,200")
    var t := VHSSignalFormat.memory_table(60.0)
    _check(t["frames"] == 1800, "1,800 frames per 60 s")
    _check(t["video_payload_total"] == 207360000, "60 s payload 207,360,000 bytes")
    _check(t["sector_bytes"] % 256 == 0 and t["sector_bytes"] >= 115200 + 256, "sector aligned to 256")
    _check(t["sector_bytes"] == 115456, "sector = 115,456 bytes with 256 B header / 256 B alignment")


func _test_presets() -> void:
    for n in VHSProfile.PRESET_NAMES:
        var p := VHSProfile.preset(n)
        _check(p != null, "preset %s builds" % n)
    var off := VHSProfile.preset(&"sp").all_effects_off()
    _check(off.dropout_rate == 0.0 and off.tracking_rate == 0.0 and off.luma_noise == 0.0, "all_effects_off zeroes effects")
    _check(off.chroma_levels == 256.0 and off.luma_levels == 256.0, "all_effects_off keeps full 8-bit levels")


func _uniform_names(shader_path: String) -> Dictionary:
    var names := {}
    var txt := FileAccess.get_file_as_string(shader_path)
    var re := RegEx.new()
    re.compile("(?m)^\\s*uniform\\s+\\w+\\s+(\\w+)")
    for m in re.search_all(txt):
        names[m.get_string(1)] = true
    return names


func _test_uniform_sync() -> void:
    var base := "res://addons/vhs_signal/shaders/"
    var props := {}
    for pr in VHSProfile.new().get_property_list():
        props[pr["name"]] = true
    var groups := {
        "vhs_encode_luma.gdshader": VHSProfile.LUMA_PARAMS,
        "vhs_encode_chroma.gdshader": VHSProfile.CHROMA_PARAMS,
        "vhs_decode.gdshader": VHSProfile.DECODER_PARAMS,
    }
    for file in groups:
        var uni := _uniform_names(base + file)
        for n in groups[file]:
            _check(uni.has(String(n)), "%s declares uniform %s" % [file, n])
            _check(props.has(String(n)), "VHSProfile has property %s" % n)
        # every profile-driven uniform in the shader must be listed (no silently unused tuning knob)
        var listed := {}
        for n in groups[file]:
            listed[String(n)] = true
        var infra := ["source_tex", "y_plane", "c_plane", "luma_size", "chroma_size", "signal_seed", "frame", "blank"]
        for u in uni:
            if u in infra:
                continue
            _check(listed.has(u), "%s uniform %s is pushed by the pipeline" % [file, u])


func _test_format_constants_in_shader() -> void:
    var inc := FileAccess.get_file_as_string("res://addons/vhs_signal/shaders/vhs_common.gdshaderinc")
    _check(inc.contains("VHS_Y_MIN = 16.0 / 255.0"), "shader Y_MIN matches format")
    _check(inc.contains("VHS_Y_RANGE = 219.0 / 255.0"), "shader Y_RANGE matches format")
    _check(inc.contains("VHS_C_MID = 128.0 / 255.0"), "shader C_MID matches format")
    _check(inc.contains("VHS_C_RANGE = 224.0 / 255.0"), "shader C_RANGE matches format")
    _check(is_equal_approx(VHSSignalFormat.Y_MIN, 16.0 / 255.0) and is_equal_approx(VHSSignalFormat.C_RANGE, 224.0 / 255.0), "GDScript constants match")


func _scan_dir(path: String, out: Array[String]) -> void:
    for f in DirAccess.get_files_at(path):
        if f.ends_with(".gd"):
            out.append(path.path_join(f))
    for d in DirAccess.get_directories_at(path):
        _scan_dir(path.path_join(d), out)


func _test_no_live_readback() -> void:
    var files: Array[String] = []
    _scan_dir("res://addons/vhs_signal", files)
    _scan_dir("res://examples", files)
    _check(files.size() >= 4, "found addon/example scripts to scan")
    var sync_re := RegEx.new()
    sync_re.compile("(^|[^A-Za-z0-9_])sync\\(")
    for f in files:
        for line in FileAccess.get_file_as_string(f).split("\n"):
            var code := line.get_slice("#", 0)
            # synchronous readback / GPU sync is forbidden everywhere
            for bad in ["get_image(", "texture_get_data(", "buffer_get_data(", "force_sync("]:
                _check(not code.contains(bad), "%s must not use %s on the live path" % [f, bad])
            _check(sync_re.search(code) == null, "%s must not call sync()" % f)
            # the ASYNC readback API may only be used by the tape recorder
            if code.contains("texture_get_data_async"):
                _check(f.ends_with("vhs_tape_recorder.gd"), "%s: async readback is only allowed in vhs_tape_recorder.gd" % f)
