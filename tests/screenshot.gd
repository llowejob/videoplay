extends Control
## Test-only helper (readback is allowed in tests/, never in the addon):
##   godot --path . res://tests/screenshot.tscn -- --out=/tmp/shots
## Saves the decoded output for each preset and the raw / Y / C debug views.

var _pipe: VHSSignalPipeline


func _ready() -> void:
    var out := "user://shots"
    for a in OS.get_cmdline_user_args():
        if a.begins_with("--out="):
            out = a.get_slice("=", 1)
    DirAccess.make_dir_recursive_absolute(out)

    _pipe = VHSSignalPipeline.new()
    _pipe.manual_stepping = true
    add_child(_pipe)
    var content := VHSTestContent.new()
    content.frozen = true
    content.fade_cycle = false
    _pipe.capture_viewport.add_child(content)
    await _settle()

    for name in VHSProfile.PRESET_NAMES:
        _pipe.profile = VHSProfile.preset(name)
        _pipe.step(120)
        await _settle()
        _save("%s/preset_%s.png" % [out, name])

    _pipe.profile = VHSProfile.preset(&"sp")
    for v in [VHSSignalPipeline.DebugView.RAW_CAPTURE, VHSSignalPipeline.DebugView.LUMA_PLANE, VHSSignalPipeline.DebugView.CHROMA_PLANE]:
        _pipe.debug_view = v
        _pipe.step(120)
        await _settle()
        _save("%s/view_%s.png" % [out, VHSSignalPipeline.DebugView.keys()[v].to_lower()])
    get_tree().quit()


func _settle() -> void:
    for i in 4:
        await RenderingServer.frame_post_draw


func _save(path: String) -> void:
    var img := get_viewport().get_texture().get_image()
    img.save_png(path)
    print("saved ", path, " ", img.get_size())
