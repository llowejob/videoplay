extends Control
## Gate 1 item A2: asynchronous readback feasibility spike. NOT part of the live pipeline.
## Question: can the luma plane (a SubViewport texture) be read back without a blocking sync,
## on the main RenderingDevice, and how many frames later does the data arrive?
##
##   godot --path . res://spikes/async_readback/spike.tscn -- --requests=240
##
## Prints a report and writes user://async_readback_spike.json. Exit 0 = GO, 1 = NO-GO.

var _pipe: VHSSignalPipeline
var _requests_target := 240
var _requested := 0
var _completed := 0
var _in_flight := {}  # seq -> request frame (Engine process frame)
var _latencies: Array[int] = []
var _bad_size := 0
var _out_of_order := 0
var _last_seq_done := -1
var _expected_bytes := VHSSignalFormat.LUMA_SIZE.x * VHSSignalFormat.LUMA_SIZE.y * 4  # RGBA8 target
var _rd: RenderingDevice
var _rd_tex: RID
var _error := ""


func _ready() -> void:
    for a in OS.get_cmdline_user_args():
        if a.begins_with("--requests="):
            _requests_target = int(a.get_slice("=", 1))
    _pipe = VHSSignalPipeline.new()
    _pipe.fill_parent = false
    _pipe.size = Vector2(320, 240)
    add_child(_pipe)
    _pipe.capture_viewport.add_child(VHSTestContent.new())

    _rd = RenderingServer.get_rendering_device()
    if _rd == null:
        _finish("no RenderingDevice on this renderer (Compatibility?)")
        return
    if not ClassDB.class_has_method("RenderingDevice", "texture_get_data_async"):
        _finish("RenderingDevice.texture_get_data_async is not available in this Godot build")
        return
    for i in 5:
        await RenderingServer.frame_post_draw
    _rd_tex = _resolve_rd_texture()
    if not _rd_tex.is_valid() or not _rd.texture_is_valid(_rd_tex):
        _finish("could not resolve the luma plane to a RenderingDevice texture")
        return
    set_process(true)


func _resolve_rd_texture() -> RID:
    var luma_vp := _pipe.get_node("DecodeViewport/EncodeLumaViewport") as SubViewport
    var rs_tex := RenderingServer.viewport_get_texture(luma_vp.get_viewport_rid())
    return RenderingServer.texture_get_rd_texture(rs_tex)


func _process(_delta: float) -> void:
    if _requested < _requests_target:
        var seq := _requested
        _rd_tex = _resolve_rd_texture()
        if _requested < 3:
            print("request ", seq, ": rd tex valid=", _rd.texture_is_valid(_rd_tex), " rid=", _rd_tex.get_id())
        var err := _rd.texture_get_data_async(_rd_tex, 0, _on_data.bind(seq))
        if err != OK:
            _finish("texture_get_data_async returned error %d" % err)
            return
        _in_flight[seq] = Engine.get_process_frames()
        _requested += 1
    elif _in_flight.is_empty():
        _finish("")


func _on_data(data: PackedByteArray, seq: int) -> void:
    var req_frame: int = _in_flight.get(seq, -1)
    _in_flight.erase(seq)
    _latencies.append(Engine.get_process_frames() - req_frame)
    _completed += 1
    if data.size() != _expected_bytes:
        _bad_size += 1
    if seq < _last_seq_done:
        _out_of_order += 1
    _last_seq_done = maxi(_last_seq_done, seq)


func _finish(error: String) -> void:
    set_process(false)
    _error = error
    var lat := _latencies.duplicate()
    lat.sort()
    var go := error == "" and _completed == _requests_target and _bad_size == 0
    var rep := {
        "godot": Engine.get_version_info().get("string", ""),
        "adapter": RenderingServer.get_video_adapter_name(),
        "rendering_device": "main" if _rd != null else "none",
        "requested": _requested,
        "completed": _completed,
        "unexpected_size": _bad_size,
        "out_of_order": _out_of_order,
        "expected_bytes_per_readback": _expected_bytes,
        "latency_frames_min": lat[0] if not lat.is_empty() else -1,
        "latency_frames_median": lat[lat.size() / 2] if not lat.is_empty() else -1,
        "latency_frames_max": lat[-1] if not lat.is_empty() else -1,
        "error": error,
        "verdict": "GO" if go else "NO-GO",
    }
    var f := FileAccess.open("user://async_readback_spike.json", FileAccess.WRITE)
    if f:
        f.store_string(JSON.stringify(rep, "  "))
    print(JSON.stringify(rep, "  "))
    get_tree().quit(0 if go else 1)
