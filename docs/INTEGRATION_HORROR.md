# Integrating into a first-person game

1. Add a `VHSSignalPipeline` to a `CanvasLayer` (or a `SubViewportContainer`-free UI layer) so it draws over the 3D view,
   or put it on a diegetic screen: use `get_output_texture()` as an albedo/emission texture on a CRT mesh.
2. Move or add a `Camera3D` as a child of `pipeline.capture_viewport`. It renders your world at 320×240. Your normal
   player camera can keep rendering the world for the non-camera view; toggle `pipeline.enabled` and its visibility
   when the player raises the camcorder.
3. Gameplay hooks: set `profile` properties live. Examples: raise `tracking_rate` and `luma_noise` when an entity is
   near; `headswitch_lines` for a glitch burst; swap to `&"worn"` for found footage.
4. Cost control: lower `signal_fps` (e.g. 15) for a harsher look at lower cost; set `enabled = false` when the camera is down.
5. Seeds: set `signal_seed` per tape so a given tape always has the same character.
6. Mobile/Compatibility: not supported in v0.1 (the pipeline uses nested SubViewports with canvas shaders, which may
   work on Mobile; Compatibility is untested).

## First person / full screen: `VHSCameraRig`

```gdscript
var vhs := VHSSignalPipeline.new()
$CanvasLayer.add_child(vhs)
var rig := VHSCameraRig.new()
add_child(rig)
rig.setup($Player/Camera3D, vhs)   # mirrors the player camera into the 320x240 capture, pillarboxes to 4:3
```

The main window then renders no 3D of its own (the player camera is not current); only the 320x240 capture is rendered.
`rig.enabled = false` hands rendering back to the player camera. Interaction rays must be cast from the camera
transform (`project_ray_*` needs a current camera). An `AudioListener3D` is created so 3D audio keeps working (checked
only as "is current", not by listening). The output is always 4:3; on a wide window it is pillarboxed.
Tested in `tests/tape_tests.gd` (T8) with a world box seen through the rig.
