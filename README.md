# vhs_signal — a real VHS signal pipeline for Godot 4 (v0.3)

Not a post-process filter. Every frame is **encoded** into an analogue-style intermediate signal
(a luma plane + a half-resolution chroma plane), degraded *in the signal domain*, and then
**decoded** back to RGB from those planes alone. The decoder never sees the original image.

```
your scene ─► capture (320×240) ─► luma encoder ─► Y plane  (320×240) ─┐
                                └► chroma encoder ► C plane  (160×120) ─┴► decoder ─► display
```

| ![clean](docs/screenshots/preset_clean.png) | ![sp](docs/screenshots/preset_sp.png) | ![worn](docs/screenshots/preset_worn.png) |
|---|---|---|
| `clean` (subsampling + quantisation only) | `sp` | `worn` |

## Status

v0.3 ships **Layer 1** (the live GPU signal pipeline) and **Layer 2** (rewindable video tapes: async-readback recorder, RAM ring
buffer with a hard ceiling, generation loss, VCR transport, swappable `VHSTape` objects with event markers and disk saving, an in-world TV mode, `VHSDeck`, and a first-person `VHSCameraRig`). **Layer 3** adds tape audio: bus capture with a drain rule, record-time wear, wow/flutter/hiss/shuttle chirps on playback, positional TV sound, exact A/V sync inside the tape;
see `docs/LAYER2.md`, `docs/LAYER3.md` and `docs/ROADMAP.md`. **Layer 4** (running a game through the pipe,
rewindable sessions) is scoped but not started — spec in `docs/LAYER4.md`. Verification status is in `docs/GATE1.md`: read it before
trusting any number in this repo. **Gate 1 is now closed on real hardware**: every suite passes on an Intel Iris
Graphics 540 laptop (Godot 4.8, Vulkan/Forward+, real WASAPI audio). Benchmark numbers are in `BENCHMARKS.md`; the
strict enc+dec p99 < 2 ms performance target is not met on that iGPU (frame budget still has wide headroom), and
discrete-GPU coverage remains open.

Requires Godot 4.4+ (developed and tested on 4.5-stable), Forward+ renderer.

## Use it

```gdscript
var vhs := VHSSignalPipeline.new()          # a TextureRect; fills its parent by default
vhs.profile = VHSProfile.preset(&"sp")      # &"clean" &"sp" &"ep" &"worn" &"camcorder"
add_child(vhs)
vhs.capture_viewport.add_child(my_camera)   # Camera3D (or 2D nodes) rendered into the 320×240 capture
```

The capture viewport shares the main `World3D`, so a `Camera3D` placed in it sees your game world.
Tweak at runtime by editing `vhs.profile` properties (they are pushed every signal tick) or swapping the profile.

Useful API: `signal_seed`, `signal_fps` (30), `enabled`, `source_texture` (use your own texture instead of the
capture viewport), `debug_view` (decoded / raw / Y plane / C plane), `step(frame)` with `manual_stepping`
for deterministic capture, `get_luma_plane_texture()` / `get_chroma_plane_texture()`, `get_stage_gpu_ms()`.

Copy `addons/vhs_signal/` into your project. No autoloads, no project-settings edits, no plugin to enable.

## Try it

* `res://examples/signal_test/vhs_test_harness.tscn` (main scene): keys `1-5` presets, `F` flash, `V` view,
  `E` on/off, `S` new seed, `P` freeze, `T` GPU timing.
* Tests: `tests/run_all.sh` (all suites), or individually: `run_cpu_tests.gd` and `run_tape_cpu_tests.gd` and `run_audio_cpu_tests.gd` (headless), `gpu_tests.tscn`, `fidelity_tests.tscn`, `tape_tests.tscn`, `audio_tests.tscn`
* Demos: `examples/horror_demo`, `examples/christmas_demo`, `examples/black_christmas_demo` (13 s scenes through the pipeline) and `examples/vcr_demo` (record, rewind, play, pause, fast-forward on the virtual tape) `examples/tape_loop_demo` (tapes recording a TV that plays tapes, three generations deep) `examples/door_demo` (the same structure with a door that keeps opening in the real room) and `examples/door_audio_demo` (the same, with real in-engine audio recorded onto the tapes)
* Benchmark: `godot --path . res://examples/benchmark/benchmark.tscn -- --frames=5000`
* Readback spike: `godot --path . res://spikes/async_readback/spike.tscn`

## Docs

`docs/SIGNAL_FORMAT.md` (v1 contract) · `docs/ARCHITECTURE.md` · `docs/GATE1.md` (checklist + results) ·
`docs/LAYER2.md` · `docs/LAYER3.md` · `docs/INTEGRATION_HORROR.md` · `docs/ROADMAP.md`

MIT licensed.
