class_name VHSSignalPipeline
extends TextureRect
## Live GPU VHS signal pipeline:
##   capture -> luma encoder -> chroma encoder -> [Y plane + C plane] -> decoder -> this TextureRect
##
## Quick start:
##     var vhs := VHSSignalPipeline.new()
##     add_child(vhs)                              # fills its parent by default
##     vhs.capture_viewport.add_child(my_camera)   # Camera3D / 2D content rendered at 320x240
##
## The four stages are nested SubViewports (child renders before parent), so the whole chain
## resolves inside one frame. There is no CPU readback anywhere in this class.

signal signal_will_tick(frame_index: int)   ## just before encoders run (Layer 2 uses it to apply tape wear)
signal signal_ticked(frame_index: int)

enum DebugView { DECODED, RAW_CAPTURE, LUMA_PLANE, CHROMA_PLANE }

const _ENCODE_LUMA := preload("shaders/vhs_encode_luma.gdshader")
const _ENCODE_CHROMA := preload("shaders/vhs_encode_chroma.gdshader")
const _DECODE := preload("shaders/vhs_decode.gdshader")
const _DEBUG_VIEW := preload("shaders/vhs_debug_view.gdshader")
const _REPACK := preload("shaders/vhs_repack.gdshader")
const _UNPACK_LUMA := preload("shaders/vhs_unpack_luma.gdshader")
const _UNPACK_CHROMA := preload("shaders/vhs_unpack_chroma.gdshader")

@export var profile: VHSProfile:
    set(v):
        profile = v
        _profile_changed()
@export var signal_seed: int = 1
## Signal frame rate. 0 = run the signal every rendered frame.
@export_range(0.0, 120.0, 1.0) var signal_fps: float = 30.0
@export var enabled: bool = true:
    set(v):
        enabled = v
        _apply_enabled()
## If true the signal only advances when step() is called (tests / deterministic capture).
@export var manual_stepping: bool = false
## Optional external source. If null the internal capture_viewport is used.
@export var source_texture: Texture2D:
    set(v):
        source_texture = v
        _apply_source()
@export var debug_view: DebugView = DebugView.DECODED:
    set(v):
        debug_view = v
        _apply_debug_view()
## Enable GPU timing of each stage (RenderingServer viewport render-time measurement).
@export var measure_gpu_time: bool = false:
    set(v):
        measure_gpu_time = v
        _apply_measure()
@export var fill_parent: bool = true
## False for an in-world TV that only plays tapes: skips rendering and encoding the capture entirely.
@export var capture_enabled: bool = true

## Render the 3D/2D content you want "recorded" into this viewport (320x240).
var capture_viewport: SubViewport:
    get:
        _ensure_built()
        return _cap_vp

var _built := false
var _cap_vp: SubViewport
var _c_vp: SubViewport
var _y_vp: SubViewport
var _dec_vp: SubViewport
var _y_rect: ColorRect
var _c_rect: ColorRect
var _dec_rect: ColorRect
var _y_mat: ShaderMaterial
var _c_mat: ShaderMaterial
var _dec_mat: ShaderMaterial
var _debug_mat: ShaderMaterial
var _const_shader: Shader
var _frame := 0
var _accum := 0.0
## Layer 2 hooks. Extra encoder / decoder parameter overrides applied after the profile each tick
## (tape wear at record time; shuttle artefacts at playback time). Keys are shader uniform names.
var encoder_overrides: Dictionary = {}
var decoder_overrides: Dictionary = {}

var _repack_vp: SubViewport
var _unpack_y_vp: SubViewport
var _unpack_c_vp: SubViewport
var _repack_mat: ShaderMaterial
var _unpack_y_mat: ShaderMaterial
var _unpack_c_mat: ShaderMaterial
var _packed_tex: ImageTexture
var _recording := false
var _playback := false
var _play_frame := 0
var _enc_vps: Array[SubViewport] = []  # capture, chroma enc, luma enc (reused, no per-tick arrays)
var _all_vps: Array[SubViewport] = []


func _init() -> void:
    expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    stretch_mode = TextureRect.STRETCH_SCALE
    texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
    mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
    _ensure_built()
    if fill_parent:
        set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    resized.connect(_update_output_size)
    _update_output_size()
    _tick(_frame)  # make sure the first displayed frame is valid


func _ensure_built() -> void:
    if _built:
        return
    if profile == null:
        profile = VHSProfile.preset(&"sp")  # setter is a no-op until _built
    _built = true

    # Nesting order is the render order: capture -> chroma enc -> luma enc -> decoder.
    _dec_vp = _make_vp("DecodeViewport", Vector2i(640, 480), true)
    add_child(_dec_vp)
    _dec_mat = ShaderMaterial.new()
    _dec_mat.shader = _DECODE
    _dec_rect = _make_rect(_dec_mat, Vector2(640, 480))
    _dec_vp.add_child(_dec_rect)

    # Layer 2 repack stage: renders AFTER both encoders (it is their parent), only while recording.
    _repack_vp = _make_vp("RepackViewport", Vector2i(80, 360), true)
    _repack_vp.transparent_bg = true  # all four channels carry data
    _dec_vp.add_child(_repack_vp)
    _repack_mat = ShaderMaterial.new()
    _repack_mat.shader = _REPACK
    _repack_vp.add_child(_make_rect(_repack_mat, Vector2(80, 360)))

    # Layer 2 playback unpack stages: render BEFORE the decoder, only when a tape frame is loaded.
    _unpack_y_vp = _make_vp("UnpackLumaViewport", VHSSignalFormat.LUMA_SIZE, true)
    _dec_vp.add_child(_unpack_y_vp)
    _unpack_y_mat = ShaderMaterial.new()
    _unpack_y_mat.shader = _UNPACK_LUMA
    _unpack_y_vp.add_child(_make_rect(_unpack_y_mat, Vector2(VHSSignalFormat.LUMA_SIZE)))
    _unpack_c_vp = _make_vp("UnpackChromaViewport", VHSSignalFormat.CHROMA_SIZE, true)
    _dec_vp.add_child(_unpack_c_vp)
    _unpack_c_mat = ShaderMaterial.new()
    _unpack_c_mat.shader = _UNPACK_CHROMA
    _unpack_c_vp.add_child(_make_rect(_unpack_c_mat, Vector2(VHSSignalFormat.CHROMA_SIZE)))
    for vp in [_repack_vp, _unpack_y_vp, _unpack_c_vp]:
        vp.render_target_update_mode = SubViewport.UPDATE_DISABLED

    _y_vp = _make_vp("EncodeLumaViewport", VHSSignalFormat.LUMA_SIZE, true)
    _repack_vp.add_child(_y_vp)
    _y_mat = ShaderMaterial.new()
    _y_mat.shader = _ENCODE_LUMA
    _y_rect = _make_rect(_y_mat, Vector2(VHSSignalFormat.LUMA_SIZE))
    _y_vp.add_child(_y_rect)

    _c_vp = _make_vp("EncodeChromaViewport", VHSSignalFormat.CHROMA_SIZE, true)
    _y_vp.add_child(_c_vp)
    _c_mat = ShaderMaterial.new()
    _c_mat.shader = _ENCODE_CHROMA
    _c_rect = _make_rect(_c_mat, Vector2(VHSSignalFormat.CHROMA_SIZE))
    _c_vp.add_child(_c_rect)

    _cap_vp = _make_vp("CaptureViewport", VHSSignalFormat.LUMA_SIZE, false)
    _c_vp.add_child(_cap_vp)

    # Intermediate viewports only update when the signal ticks; the decoder updates every frame.
    _enc_vps = [_cap_vp, _c_vp, _y_vp]
    _all_vps = [_cap_vp, _c_vp, _y_vp, _dec_vp]
    for vp in _enc_vps:
        vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
    _dec_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS

    _debug_mat = ShaderMaterial.new()
    _debug_mat.shader = _DEBUG_VIEW

    _y_mat.set_shader_parameter("luma_size", Vector2(VHSSignalFormat.LUMA_SIZE))
    _c_mat.set_shader_parameter("luma_size", Vector2(VHSSignalFormat.LUMA_SIZE))
    _c_mat.set_shader_parameter("chroma_size", Vector2(VHSSignalFormat.CHROMA_SIZE))
    _dec_mat.set_shader_parameter("luma_size", Vector2(VHSSignalFormat.LUMA_SIZE))
    _dec_mat.set_shader_parameter("y_plane", _y_vp.get_texture())
    _dec_mat.set_shader_parameter("c_plane", _c_vp.get_texture())
    _repack_mat.set_shader_parameter("y_plane", _y_vp.get_texture())
    _repack_mat.set_shader_parameter("c_plane", _c_vp.get_texture())
    _apply_source()
    _apply_debug_view()
    _apply_measure()


func _make_vp(vp_name: String, size_px: Vector2i, no_3d: bool) -> SubViewport:
    var vp := SubViewport.new()
    vp.name = vp_name
    vp.size = size_px
    vp.disable_3d = no_3d
    vp.transparent_bg = false
    vp.msaa_2d = Viewport.MSAA_DISABLED
    vp.msaa_3d = Viewport.MSAA_DISABLED
    vp.use_hdr_2d = false
    vp.gui_disable_input = true
    vp.handle_input_locally = false
    vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
    return vp


func _make_rect(mat: ShaderMaterial, size_px: Vector2) -> ColorRect:
    var r := ColorRect.new()
    r.color = Color.WHITE
    r.material = mat
    r.position = Vector2.ZERO
    r.size = size_px
    r.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return r


# ------------------------------------------------------------------ public API
func get_signal_frame_index() -> int:
    return _frame


func get_output_texture() -> Texture2D:
    _ensure_built()
    return _dec_vp.get_texture()


func get_capture_texture() -> Texture2D:
    _ensure_built()
    return source_texture if source_texture != null else _cap_vp.get_texture()


## Intermediate signal, luma plane: RGBA8 target, Y in the R channel (v1 contract).
func get_luma_plane_texture() -> Texture2D:
    _ensure_built()
    return _y_vp.get_texture()


## Intermediate signal, chroma plane: RGBA8 target, (Cb, Cr) in (R, G) at 160x120.
func get_chroma_plane_texture() -> Texture2D:
    _ensure_built()
    return _c_vp.get_texture()


func apply_profile() -> void:
    _profile_changed()


## Advance the signal to an explicit frame index (use with manual_stepping = true).
func step(frame_index: int) -> void:
    _ensure_built()
    _tick(frame_index)


## GPU time per stage in ms for the most recent measured render. Requires measure_gpu_time.
## Values lag the render by a frame or two and are 0 until the first measurement arrives.
func get_stage_gpu_ms() -> Dictionary:
    _ensure_built()
    var cap := _gpu_ms(_cap_vp)
    var ey := _gpu_ms(_y_vp)
    var ec := _gpu_ms(_c_vp)
    var dec := _gpu_ms(_dec_vp)
    return {"capture": cap, "encode_luma": ey, "encode_chroma": ec, "decode": dec, "encode_total": ey + ec}


# ---------------------------------------------------------------- Layer 2 API
## While true, each signal tick also renders the 80x360 packed texture (115,200 B) for archiving.
func set_recording_enabled(on: bool) -> void:
    _ensure_built()
    _recording = on


func is_playback() -> bool:
    return _playback


## The packed signal frame (signal format v1 payload) of the most recent tick.
func get_packed_texture() -> Texture2D:
    _ensure_built()
    return _repack_vp.get_texture()


func get_packed_viewport_rid() -> RID:
    _ensure_built()
    return _repack_vp.get_viewport_rid()


## Show a frame from tape: upload one packed sector, unpack it to Y/C planes and decode it.
## signal_frame selects the playback-time artefacts (so a replay matches the live view of that frame).
func playback_load_packed(sector: PackedByteArray, signal_frame: int) -> void:
    _ensure_built()
    var img := Image.create_from_data(80, 360, false, Image.FORMAT_RGBA8, sector)
    if _packed_tex == null:
        _packed_tex = ImageTexture.create_from_image(img)
        _unpack_y_mat.set_shader_parameter("packed", _packed_tex)
        _unpack_c_mat.set_shader_parameter("packed", _packed_tex)
    else:
        _packed_tex.update(img)
    if not _playback:
        _playback = true
        _dec_mat.set_shader_parameter("y_plane", _unpack_y_vp.get_texture())
        _dec_mat.set_shader_parameter("c_plane", _unpack_c_vp.get_texture())
    _play_frame = signal_frame
    _unpack_y_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
    _unpack_c_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
    _push_params()


## Change only which frame number drives the playback-time artefacts (e.g. to animate a paused picture).
func playback_set_decode_frame(signal_frame: int) -> void:
    _play_frame = signal_frame
    if _built:
        _dec_mat.set_shader_parameter("frame", _play_frame)


## Return to the live signal.
func playback_end() -> void:
    _ensure_built()
    if not _playback:
        return
    _playback = false
    _dec_mat.set_shader_parameter("y_plane", _y_vp.get_texture())
    _dec_mat.set_shader_parameter("c_plane", _c_vp.get_texture())
    _tick(_frame)


## 0 = normal picture, 1 = blue no-signal screen with snow (an idle TV).
func set_blank(amount: float) -> void:
    _ensure_built()
    _dec_mat.set_shader_parameter("blank", clampf(amount, 0.0, 1.0))


## Test hook: replace both encoders with constant signals (used by the "decoder is independent
## of the source" test). y_sig / cb_sig / cr_sig are raw stored values in 0..1.
func debug_override_encoders(y_sig: float, cb_sig: float, cr_sig: float) -> void:
    _ensure_built()
    if _const_shader == null:
        _const_shader = Shader.new()
        _const_shader.code = "shader_type canvas_item;\nrender_mode blend_disabled;\nuniform vec4 v;\nvoid fragment() { COLOR = v; }\n"
    var my := ShaderMaterial.new()
    my.shader = _const_shader
    my.set_shader_parameter("v", Vector4(y_sig, 0.0, 0.0, 1.0))
    var mc := ShaderMaterial.new()
    mc.shader = _const_shader
    mc.set_shader_parameter("v", Vector4(cb_sig, cr_sig, 0.0, 1.0))
    _y_rect.material = my
    _c_rect.material = mc


func debug_restore_encoders() -> void:
    _ensure_built()
    _y_rect.material = _y_mat
    _c_rect.material = _c_mat


# ------------------------------------------------------------------ internals
func _process(delta: float) -> void:
    if not _built or not enabled or manual_stepping:
        return
    if signal_fps <= 0.0:
        _tick(_frame + 1)
        return
    _accum += delta
    var period := 1.0 / signal_fps
    if _accum >= period:
        _accum = minf(_accum - period, period)
        _tick(_frame + 1)


func _tick(frame_index: int) -> void:
    _frame = frame_index
    signal_will_tick.emit(_frame)
    _push_params()
    if enabled and not _playback and capture_enabled:
        for vp in _enc_vps:
            vp.render_target_update_mode = SubViewport.UPDATE_ONCE
        if _recording:
            _repack_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
    signal_ticked.emit(_frame)


func _push_params() -> void:
    var p := profile
    if p == null:
        return
    for n in VHSProfile.LUMA_PARAMS:
        _y_mat.set_shader_parameter(n, p.get(n))
    for n in VHSProfile.CHROMA_PARAMS:
        _c_mat.set_shader_parameter(n, p.get(n))
    for n in VHSProfile.DECODER_PARAMS:
        _dec_mat.set_shader_parameter(n, p.get(n))
    for k in encoder_overrides:
        if k in VHSProfile.LUMA_PARAMS:
            _y_mat.set_shader_parameter(k, encoder_overrides[k])
        if k in VHSProfile.CHROMA_PARAMS:
            _c_mat.set_shader_parameter(k, encoder_overrides[k])
    for k in decoder_overrides:
        _dec_mat.set_shader_parameter(k, decoder_overrides[k])
    _y_mat.set_shader_parameter("signal_seed", signal_seed)
    _c_mat.set_shader_parameter("signal_seed", signal_seed)
    _dec_mat.set_shader_parameter("signal_seed", signal_seed)
    _y_mat.set_shader_parameter("frame", _frame)
    _c_mat.set_shader_parameter("frame", _frame)
    _dec_mat.set_shader_parameter("frame", _play_frame if _playback else _frame)


func _profile_changed() -> void:
    if _built and profile != null:
        _push_params()


func _apply_enabled() -> void:
    if not _built:
        return
    visible = enabled
    _dec_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if enabled else SubViewport.UPDATE_DISABLED
    if not enabled:
        for vp in _enc_vps:
            vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
        _repack_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _apply_source() -> void:
    if not _built:
        return
    var tex: Texture2D = source_texture if source_texture != null else _cap_vp.get_texture()
    _y_mat.set_shader_parameter("source_tex", tex)
    _c_mat.set_shader_parameter("source_tex", tex)


func _apply_debug_view() -> void:
    if not _built:
        return
    match debug_view:
        DebugView.DECODED:
            material = null
            texture = _dec_vp.get_texture()
        DebugView.RAW_CAPTURE:
            material = null
            texture = get_capture_texture()
        DebugView.LUMA_PLANE:
            _debug_mat.set_shader_parameter("plane_tex", _y_vp.get_texture())
            _debug_mat.set_shader_parameter("mode", 0)
            material = _debug_mat
            texture = _y_vp.get_texture()
        DebugView.CHROMA_PLANE:
            _debug_mat.set_shader_parameter("plane_tex", _c_vp.get_texture())
            _debug_mat.set_shader_parameter("mode", 1)
            material = _debug_mat
            texture = _c_vp.get_texture()


func _apply_measure() -> void:
    if not _built:
        return
    for vp in _all_vps:
        RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), measure_gpu_time)


func _gpu_ms(vp: SubViewport) -> float:
    if not measure_gpu_time:
        return 0.0
    return RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid())


func _update_output_size() -> void:
    if not _built:
        return
    var sz := Vector2i(maxi(int(size.x), 16), maxi(int(size.y), 16))
    if size.x < 1.0 or size.y < 1.0:
        sz = Vector2i(640, 480)
    if _dec_vp.size != sz:
        _dec_vp.size = sz
        _dec_rect.size = Vector2(sz)
