# Gate 1 checklist: status

Environment used for everything marked "verified": Godot 4.5-stable, Forward+ on **llvmpipe (software Vulkan, CPU)**
under Xvfb. That proves correctness, not performance.

**Update 2026-12-26:** all suites now also PASS on real hardware — Intel Iris Graphics 540 laptop, Godot 4.8-stable,
Forward+/Vulkan, real WASAPI audio output (`run_laptop_tests.ps1 -RealAudio`). The functional gate is closed on an iGPU;
discrete-GPU coverage (D4) still outstanding. Performance numbers in `BENCHMARKS.md`.

Legend: ✅ verified here · 🟡 partly / needs real hardware · ⬜ not implemented

## A. Architecture decisions
| # | Item | Status |
|---|---|---|
| A1 | Production path | ✅ decided: RGBA8 viewport planes using R / RG only; repack needed for Layer 2 (`SIGNAL_FORMAT.md`) |
| A2 | Async readback spike | 🟡 **GO on llvmpipe**: 240/240 completions, latency 1 frame, 0 out of order, 307,200 B each. Finding: a cached RenderingDevice texture RID went invalid in an earlier run; resolving it fresh per request works. Cause not isolated. **Re-run `spikes/async_readback` on target GPUs** (latency and threading will differ) |
| A3 | Determinism model | ✅ documented (`ARCHITECTURE.md`), tested (B4) |
| A4 | Record/playback split | ✅ documented table |
| A5 | Format v1 doc | ✅ `SIGNAL_FORMAT.md` |

## B. Functional
| # | Test | Status |
|---|---|---|
| B1 | Separate stages + debug views of Y and C | ✅ (`V` key / `debug_view`; screenshots in `docs/screenshots`) |
| B2 | Decoder independent of source | ✅ max deviation 0.0007 with constant encoder output |
| B3 | Round trip, all effects off | ✅ 42.4 dB PSNR on smooth content (threshold 30 dB, my choice, not a standard). Saturated hard edges will score lower because of chroma subsampling |
| B4 | Determinism | ✅ bit-identical over 3 runs; seed and frame index change output |
| B5 | Effect independence | ✅ each of 14 effects alone changes the image from the all-off baseline; baseline stable. Section C adds per-effect geometry checks (e.g. head switching leaves rows above the zone bit-identical) |
| B6 | No live readback | ✅ source scan of `addons/` and `examples/` |
| B7 | No per-frame allocation | ✅ texture and buffer memory constant over 300 frames (engine counters, not RID counts) |

## C. Signal-fidelity measurements
All ✅ in `tests/fidelity_tests.gd`, measured on the encoded planes (or the decoded output) of synthetic sources fed through
`source_texture`. Run: `godot --path . res://tests/fidelity_tests.tscn` (`-- --only=C1,C2` for a subset).

| # | Measurement | Result (llvmpipe; the maths is GPU independent apart from float rounding) |
|---|---|---|
| C1 | Luma horizontal response, 12-frequency sweep, sigma 1.2 | matches the shader's own 13-tap kernel at every frequency (±0.06); **-3 dB at 0.11 cycles/px (22% of Nyquist)**; gain 0.32 at 0.20 c/px, 0.06 at 0.32 c/px; clean profile keeps detail (control) |
| C2 | 10-90% edge rise | luma **3.01 px** (gaussian predicts 3.1); chroma **10.2 luma-px** (predicts 10.3); chroma is **3.4x slower** than luma |
| C3 | Luma/chroma misregistration | `chroma_delay_px = 3` moves the chroma edge **2.96 px** |
| C4 | Ringing | 0 -> 0 %; 0.3 at width 2.5 -> **5.5% overshoot and 5.5% undershoot** |
| C5 | Quantisation and range | 16-level luma gives 14 distinct codes, 8-level chroma gives 8; clean full-range source maps to exactly 16..235 (no silent clipping) |
| C6 | Temporal behaviour | luma noise lag-1 correlation **0.98**, lag-40 **-0.004** (persistent, not frozen, not static); `t_frames=1` decorrelates immediately; colour drift range 0.035 with max step 0.0028 per 2 frames (smooth, far slower than the noise) |
| C7 | Dropouts | thin lines (<= 4 tall), 8-80 px long, persist across frames, drift **2.54 lines/frame** (configured 2.5) |
| C7b | Tracking | band displaces lines up to **29 px** (configured 30); displacement is line-correlated (in-band step 3.0 px, equal to the band slope); picture outside the band moves 0 px; band centre moves 4 lines in 6 frames (0.8 lines/frame configured) |
| C8 | Head switching | disturbance starts at the configured row (233 vs 232, 225 vs 224); everything above it is bit-identical to the undisturbed decode |

What this found and fixed: with the original defaults (`ringing 0.18`, width 1.5) overshoot measured 0.46%, effectively invisible.
Defaults and presets now give about 5%.

What these do not show: whether it *looks* like VHS to a viewer. They check that each effect behaves as parameterised.

## D. Performance
| # | Item | Status |
|---|---|---|
| D1–D3 | p50/p95/p99 GPU and frame time | ✅ **measured on real hardware 2026-12-26** (Iris 540, Godot 4.8): pipeline-on frame p50 4.04 ms; enc+dec GPU p50 2.54 ms / p99 7.38 ms — see `BENCHMARKS.md`. Gate "enc+dec p99 < 2 ms" is **not met** on this iGPU (borderline at p50); llvmpipe run remains as the CPU-only baseline |
| D4 | Hardware coverage | 🟡 one integrated GPU verified (Iris 540); discrete GPUs and other vendors still to run |
| D5 | Method | ✅ `RenderingServer.viewport_*_measured_render_time_gpu`, sampled 2 frames after each tick; zero readings discarded; limitations stated in `vhs_benchmark.gd` |

The 2 ms budget: measured on Iris 540 at 640x480 output, enc+dec GPU time is p50 2.54 ms / p99 7.38 ms — the gate is
not met on that iGPU, though total frame cost (pipeline-on p50 4.04 ms) leaves ample room in a 30 fps game budget.
The shader cost is small on paper (≈27 luma taps/px at 320×240, ≈26 chroma taps/texel at 160×120,
plus decode at output resolution), but decode cost scales with output resolution, which the 2 ms target does not constrain.

## E. Visual review
🟡 Screenshots of every preset and debug view are in `docs/screenshots`, and the 13 s demo (`examples/horror_demo`) exercises the whole pipeline.
Tracking, jitter and dropouts are time-varying; judging them needs the live harness. No independent sign-off.

## Known limitations
* Fault plane F and interlacing: not implemented. Dropouts are sparse by design (a given frame may contain none).
* Not yet done: per-line decoder optimisation (the decoder recomputes scanline-constant noise values per output pixel; cost grows with output resolution). Unmeasured on real hardware, so unproven either way.
* The viewport nesting trick that orders the four stages within one frame worked under llvmpipe; if a driver or future
  engine version ordered them differently the cost would be extra frames of latency, not corruption (static-content tests would not catch this).
* `worn` is intentionally brutal; colour speckle in dark areas is chroma noise at 32 levels.
* Compatibility renderer untested.

## Layer 2 status (added after the gate checks above)

Layer 2 (video tape) is implemented and tested on software Vulkan: see `docs/LAYER2.md`.
Verified: sectors are exactly 115,200 B and bit-identical to the encoder planes; record -> replay is bit-identical to the live monitor;
skip-instead-of-block with an empty staging pool; cancellation; generation loss by lap; memory ceiling and allocation stability;
a full transport sequence through `VHSDeck`; table-tested state machine. The async-readback result is the same caveat as A2: it has only
been run on a software renderer, where completions arrive one frame after the request and never out of order. Real GPUs may behave differently.
Layer 3 (audio) is not started, so the original acceptance test is met for video only.

Later additions (same caveat: software Vulkan only): swappable tapes (an in-flight frame lands on the right tape), markers crossing in both directions,
disk save/load that replays bit-identically, corruption / truncation / version / ceiling handling on load, TV mesh playback and a camcorder filming it.

Layer 3 (audio): see `docs/LAYER3.md`. Verified with the dummy audio driver and Godot's movie-writer mixer only; no real audio hardware was available.
