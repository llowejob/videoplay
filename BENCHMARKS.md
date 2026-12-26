# Benchmarks

Results are recorded per machine. **Never trust a benchmark that names no adapter/renderer.**

---

## 2026-12-26 — sandbox container (NO real GPU, NO real audio device)

Hardware: CPU-only container. Vulkan via **llvmpipe (LLVM 15.0.6, 256 bits)** software
rasterizer under Xvfb; ALSA present but no PCM device -> Godot falls back to the
**Dummy audio driver**. These numbers measure *CPU cost and logic correctness*, not
GPU/audio-hardware performance. A real-GPU run is still outstanding (see ROADMAP).

Software: Godot 4.4-stable (official), `forward_plus` renderer at 640x480.

### Test suite (`tests/run_all.sh`) — all green

| Suite | Result |
|---|---|
| CPU signal tests | 27742 passed, 0 failed |
| Tape CPU tests | 260 passed, 0 failed |
| Audio CPU tests | 93 passed, 0 failed |
| GPU tests (llvmpipe) | 22 passed, 0 failed |
| Fidelity tests (llvmpipe) | 33 passed, 0 failed |
| Tape GPU tests (llvmpipe) | 66 passed, 0 failed |
| Audio engine tests (dummy driver) | 25 passed, 0 failed (click marker landed on the exact expected output sample) |

### Tape I/O (CPU-side, headless)

60 s of tape = 1800 frames x 110 KB sector, plus 44.1 kHz audio chunks:

| Operation | Result |
|---|---|
| Record into ring buffer | 1800 frames in 1.6 ms (~1.14 M frames/s) — non-binding; real cost is the GPU encode |
| Save (`VHSTapeStore`, stepped) | ~806 ms for 197.8 MB -> ~246 MB/s incl. SHA-256 hashing |
| File size | ~198 MB per 60 s of tape (uncompressed v2 format; matches SIGNAL_FORMAT.md estimate of ~208 MB video + ~10.6 MB audio minus overhead) |
| Load | **not completed in this run** — load hit a ceiling/parse issue in the ad-hoc harness; covered by 260 passing tape CPU tests instead. Needs re-measure on target hardware. |

### GPU pipeline benchmark (`examples/benchmark/benchmark.tscn`)

Run: `xvfb-run godot --path . res://examples/benchmark/benchmark.tscn -- --frames=900 --warmup=150`

| Metric | Value | Note |
|---|---|---|
| Frame time, pipeline off | p50 4.2 ms | llvmpipe-bound |
| Frame time, pipeline on | p50 66.7 / p99 94.6 ms | software rasterizer; NOT indicative of real GPUs |
| Per-stage GPU timings | 0 valid samples | `RenderingServer` per-pass timing returns nothing under llvmpipe |
| Gate: enc+dec p99 < 2 ms | **could not be evaluated here** | requires a real GPU |

### Conclusions / caveats

- All functional tests pass end-to-end including save/load integrity (SHA-256 verified)
  and deterministic audio placement.
- The 2 ms GPU gate (Gate 1) remains **unverified**: it needs a discrete/integrated GPU
  run. On llvmpipe the whole scene costs ~60 ms/frame regardless of the VHS pipeline.
- Disk format costs ~200 MB/min/tape; compression is on the roadmap and would change
  these numbers.

---

## 2026-12-26 — real hardware: Intel Iris Graphics 540 laptop (Windows)

Hardware: Intel Iris Graphics 540 (Skylake GT3e, integrated). Software: **Godot
4.8-stable (official)**, `forward_plus` renderer, Vulkan 1.2.131, 640x480, `-RealAudio`
(WASAPI). Harness: `run_laptop_tests.ps1`; logs in `.godot/../testlogs/`.

### Test suite — all green on real hardware

| Stage | Result |
|---|---|
| CPU signal / tape / audio tests | PASS |
| GPU pipeline tests (Iris) | PASS |
| Fidelity tests (Iris) | PASS |
| Tape GPU tests (Iris) | PASS |
| Audio engine tests (real WASAPI output) | PASS |
| Benchmark (900 frames, warmup 150) | PASS |

### Benchmark JSON (`vhs_benchmark.json`)

Frame time (`delta`, wall-clock):

| Condition | p50 | p95 | p99 |
|---|---|---|---|
| Pipeline OFF | 2.78 ms (~360 fps) | 3.33 ms | 4.55 ms |
| Pipeline ON | **4.04 ms (~247 fps)** | 4.55 ms | 11.49 ms |

Pipeline cost ≈ **+1.26 ms median** per frame at 640x480 output — comfortable for a
30 fps game budget (33.3 ms) even on this iGPU. Signal runs at its own 30 Hz tick.

Per-stage GPU timings (RenderingServer measured render time, 110 valid samples,
0 discarded):

| Stage | p50 | p95 | p99 |
|---|---|---|---|
| capture | 0.162 ms | 0.179 ms | 0.179 ms |
| encode_luma | 0.372 ms | 0.455 ms | 0.455 ms |
| encode_chroma | 0.149 ms | 0.174 ms | 0.174 ms |
| encode_total | 0.521 ms | 0.629 ms | 0.629 ms |
| decode | 1.983 ms | 4.275 ms | **6.861 ms** |
| enc+dec total | 2.535 ms | 4.796 ms | **7.382 ms** |

### Gate criterion

* `gate_enc_dec_p99_under_2ms`: **false**. Median enc+dec is 2.54 ms (already slightly
  over 2 ms); the p99 spike to 7.4 ms is what fails the gate outright.
* Interpretation: encode is cheap and stable (p50 0.52 ms, tight distribution). Decode
  dominates and spikes — consistent with driver/iGPU scheduling variance (or short
  thermal excursions) rather than raw shader cost, since decode p50 is only ~2 ms at
  640x480. Decode cost scales with output resolution; a 1080p target would need
  re-measuring.
* Caveats: single run, 110 GPU samples, laptop power state not pinned. A tighter gate
  verdict needs repeated runs (planned: rerun with `--frames=2000 --warmup=300` and on
  battery vs plugged-in).

### Conclusions

* Gate 1 functional verification is now **done on real GPU + real audio output**
  (all suites PASS on Iris 540 under Godot 4.8).
* The 2 ms performance gate is **not met on this iGPU at p99**; it is borderline at
  p50. Discrete-GPU numbers are still outstanding.
* Note the earlier sandbox load-timing gap still stands; disk-format numbers above are
  from the container run and were not re-measured on the laptop.
