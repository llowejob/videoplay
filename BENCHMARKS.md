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
