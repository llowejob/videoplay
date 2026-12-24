# Signal format v1

Any change to this table requires bumping `VHSSignalFormat.VERSION` and a migration note here.

| Item | Value |
|---|---|
| Version | 1 |
| Capture / luma plane | 320 × 240, 1 channel (stored in **R** of an RGBA8 render target, see below) |
| Chroma plane | 160 × 120, 2 channels (**R** = Cb, **G** = Cr) |
| Colour matrix | BT.601: `Y = .299R + .587G + .114B`, `Cb = -.168736R - .331264G + .5B`, `Cr = .5R - .418688G - .081312B` |
| Decode | `R = Y + 1.402Cr`, `G = Y - .344136Cb - .714136Cr`, `B = Y + 1.772Cb` |
| Range | **Limited**: `Y' = (16 + 219·Y)/255`, `Cb' = (128 + 224·Cb)/255` (Cb, Cr in [-0.5, 0.5]); values may use the 0–15 / 236–255 head/footroom (noise, ringing) |
| Quantisation | 8-bit storage; optional coarser level counts (`luma_levels`, `chroma_levels`) with dither |
| Chroma subsampling | 4:2:0, each chroma texel covers a 2×2 luma block |
| Chroma siting | **Centred** (texel centre lies midway between the two luma samples, both axes) |
| Sampling | Bilinear on decode; no mip-maps; clamp at edges |
| Plane order | Y, then C |
| Fault plane (F) | **Reserved, not implemented in v0.1.** Dropouts are baked directly into Y/C |
| Row pitch | Tight: Y 320 B, C 320 B (160 × 2) per row when packed (Layer 2) |

## Why RGBA8 render targets (decision A1)

`SubViewport` cannot render to `R8`/`RG8`. v0.1 therefore keeps the planes in RGBA8 viewport textures and uses only
the R (and G) channels. Visually and numerically this equals the R8/RG8 contract, and it works on every renderer.
Cost: a naive readback of the luma plane is **307,200 bytes** (4× the 76,800 B contract). Layer 2 must add a small
repack pass (e.g. four luma pixels per RGBA8 texel at 80 × 240, and Cb/Cr pairs two per texel) before readback so
sectors stay at 115,200 B of payload per frame.

## Per-frame arithmetic (Layer 2 sizing, verified in `tests/run_cpu_tests.gd`)

Luma 76,800 B + chroma 38,400 B = **115,200 B/frame**; 1,800 frames (60 s) = **207,360,000 B** (197.75 MiB).
With a 256 B header and 256 B alignment a sector is 115,456 B (`VHSSignalFormat.memory_table()`).
