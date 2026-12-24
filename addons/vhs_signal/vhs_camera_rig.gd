class_name VHSCameraRig
extends Node
## First-person / full-screen helper. Mirrors your player camera into the pipeline's 320x240 capture
## and (optionally) pillarboxes the output to 4:3. The main window then renders no 3D of its own.
##
##   var rig := VHSCameraRig.new()
##   add_child(rig)
##   rig.setup(player_camera, vhs_pipeline)     # pipeline must already be in the tree
##   rig.enabled = false                        # back to the normal player camera
##
## Caveats: Camera3D.project_ray_* / unproject_position need a current camera in the viewport, so cast
## interaction rays from the camera transform instead. 3D audio follows an AudioListener3D (created here).

@export var pillarbox_4_3: bool = true
@export var create_audio_listener: bool = true
@export var enabled: bool = true:
    set(v):
        enabled = v
        _apply_enabled()

var player_camera: Camera3D
var pipeline: VHSSignalPipeline
var mirror: Camera3D
var listener: AudioListener3D


func setup(cam: Camera3D, vhs: VHSSignalPipeline) -> void:
    player_camera = cam
    pipeline = vhs
    mirror = Camera3D.new()
    mirror.name = "VHSMirrorCamera"
    pipeline.capture_viewport.add_child(mirror)
    if create_audio_listener:
        listener = AudioListener3D.new()
        player_camera.add_child(listener)
    pipeline.fill_parent = false
    get_viewport().size_changed.connect(_update_layout)
    _apply_enabled()
    _sync()
    _update_layout()


func _process(_d: float) -> void:
    if player_camera and enabled:
        _sync()


func _sync() -> void:
    mirror.global_transform = player_camera.global_transform
    mirror.projection = player_camera.projection
    mirror.fov = player_camera.fov
    mirror.size = player_camera.size
    mirror.near = player_camera.near
    mirror.far = player_camera.far
    mirror.h_offset = player_camera.h_offset
    mirror.v_offset = player_camera.v_offset
    mirror.cull_mask = player_camera.cull_mask
    mirror.environment = player_camera.environment
    mirror.attributes = player_camera.attributes
    mirror.keep_aspect = Camera3D.KEEP_HEIGHT


func _apply_enabled() -> void:
    if player_camera == null or pipeline == null:
        return
    pipeline.enabled = enabled
    mirror.current = enabled
    player_camera.current = not enabled
    if listener:
        if enabled:
            listener.make_current()
        else:
            listener.clear_current()


## Largest 4:3 rectangle centred in a viewport of the given size.
static func pillarbox_rect(viewport_size: Vector2) -> Rect2:
    var h := viewport_size.y
    var w := h * 4.0 / 3.0
    if w > viewport_size.x:
        w = viewport_size.x
        h = w * 3.0 / 4.0
    return Rect2((viewport_size.x - w) * 0.5, (viewport_size.y - h) * 0.5, w, h)


func _update_layout() -> void:
    if pipeline == null:
        return
    var vs := get_viewport().get_visible_rect().size
    var r := pillarbox_rect(vs) if pillarbox_4_3 else Rect2(Vector2.ZERO, vs)
    pipeline.set_anchors_preset(Control.PRESET_TOP_LEFT)
    pipeline.position = r.position
    pipeline.size = r.size
