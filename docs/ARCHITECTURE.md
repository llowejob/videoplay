# Architecture

## Pass structure

Four nested `SubViewport`s. Godot renders child viewports before their parent, so one frame resolves the whole chain:

| Order | Viewport | Size | Shader | Output |
|---|---|---|---|---|
| 1 | CaptureViewport | 320×240 | your content | RGB |
| 2 | EncodeChromaViewport | 160×120 | `vhs_encode_chroma` | (Cb, Cr) |
| 3 | EncodeLumaViewport | 320×240 | `vhs_encode_luma` | Y |
| 4 | DecodeViewport | control size | `vhs_decode` | RGB, shown by the `VHSSignalPipeline` TextureRect |

The three intermediate viewports are `UPDATE_ONCE`-triggered at `signal_fps` (30 Hz); the decoder updates every
rendered frame. All render targets are created once. There is no CPU readback anywhere in the addon
(enforced by a source scan in `tests/run_cpu_tests.gd`).

## Record-time vs playback-time (decision A4)

| Effect | Stage | Stored in signal? |
|---|---|---|
| Luma bandwidth limit, edge ringing | encoder | yes |
| Chroma bandwidth limit (smear), 4:2:0 subsampling | encoder | yes |
| Luma noise, chroma noise | encoder | yes |
| Dropouts (white streak, colour lost) | encoder | yes |
| Quantisation, dither | encoder | yes |
| Time-base jitter, tracking band, head switching | decoder | no (recomputed each playback) |
| Luma/chroma misregistration, colour drift, interference | decoder | no |
| Clipping, black crush, distortion | decoder | no |

Consequence for Layer 2: replaying a stored sector twice yields identical *recorded* damage; playback artefacts
vary only with the frame index and seed you pass in, so they are reproducible too.

## Determinism (decision A3)

Every procedural effect is a pure function of `(signal_seed, frame_index, pixel/line)` using a PCG integer hash.
There is no hidden ping-pong state. Temporal coherence comes from smooth value noise interpolated across frames
(`*_t_frames` parameters); slow colour drift uses a much longer time constant than the noise. The same seed and
frame give bit-identical output on the same GPU/driver (`tests/gpu_tests.gd`, B4). Bit-identity across different
GPUs is not guaranteed (float rounding).

## Parameters

`VHSProfile` property names equal the shader uniform names; the pipeline pushes them with a loop, and
`tests/run_cpu_tests.gd` fails if a shader uniform is not driven by the profile or vice versa.
Each effect is independently controllable; amount 0 (or `*_rate`/`*_lines` 0) disables it.
