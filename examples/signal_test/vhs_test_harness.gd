extends Control
## Interactive Gate 1 harness (vhs_test_harness.tscn).
## 1-5 presets (clean, sp, ep, worn, camcorder) | F flash | V cycle view (decoded / raw / Y / C)
## E pipeline on/off | S new seed | P freeze test content | T GPU timing on/off | Esc quit

var _pipeline: VHSSignalPipeline
var _content: VHSTestContent
var _hud: Label
var _preset: StringName = &"sp"
var _hud_t := 0.0


func _ready() -> void:
    var bg := ColorRect.new()
    bg.color = Color.BLACK
    bg.set_anchors_preset(Control.PRESET_FULL_RECT)
    add_child(bg)

    _pipeline = VHSSignalPipeline.new()
    _pipeline.profile = VHSProfile.preset(_preset)
    _pipeline.measure_gpu_time = true
    add_child(_pipeline)  # fills the parent
    _content = VHSTestContent.new()
    _pipeline.capture_viewport.add_child(_content)

    var layer := CanvasLayer.new()
    add_child(layer)
    _hud = Label.new()
    _hud.position = Vector2(12, 8)
    _hud.add_theme_font_size_override("font_size", 14)
    _hud.add_theme_color_override("font_outline_color", Color.BLACK)
    _hud.add_theme_constant_override("outline_size", 4)
    layer.add_child(_hud)
    _update_hud()


func _unhandled_key_input(event: InputEvent) -> void:
    if not (event is InputEventKey and event.pressed and not event.echo):
        return
    match event.keycode:
        KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
            _preset = VHSProfile.PRESET_NAMES[event.keycode - KEY_1]
            _pipeline.profile = VHSProfile.preset(_preset)
        KEY_F:
            _content.trigger_flash()
        KEY_V:
            _pipeline.debug_view = ((_pipeline.debug_view + 1) % 4) as VHSSignalPipeline.DebugView
        KEY_E:
            _pipeline.enabled = not _pipeline.enabled
        KEY_S:
            _pipeline.signal_seed += 1
        KEY_P:
            _content.frozen = not _content.frozen
        KEY_T:
            _pipeline.measure_gpu_time = not _pipeline.measure_gpu_time
        KEY_ESCAPE:
            get_tree().quit()
    _update_hud()


func _process(delta: float) -> void:
    _hud_t += delta
    if _hud_t > 0.25:
        _hud_t = 0.0
        _update_hud()


func _update_hud() -> void:
    var view: String = VHSSignalPipeline.DebugView.keys()[_pipeline.debug_view]
    var txt := "VHS signal v%d | preset %s | seed %d | view %s | pipeline %s | %d fps\n" % [
        VHSSignalFormat.VERSION, _preset, _pipeline.signal_seed, view, "ON" if _pipeline.enabled else "OFF", Engine.get_frames_per_second()]
    if _pipeline.measure_gpu_time:
        var t := _pipeline.get_stage_gpu_ms()
        txt += "GPU ms: enc Y %.3f  enc C %.3f  dec %.3f  | enc+dec %.3f\n" % [t["encode_luma"], t["encode_chroma"], t["decode"], t["encode_total"] + t["decode"]]
    txt += "[1-5] preset  [F] flash  [V] view  [E] on/off  [S] seed  [P] freeze  [T] timing  [Esc] quit"
    _hud.text = txt
