# Layer 2: tapes, recorder, deck (video only)

Rolling virtual tape for the signal pipeline. **Video only**: audio capture, the audio deck and A/V sync are Layer 3 and are
not implemented. Everything below is covered by `tests/run_tape_cpu_tests.gd` and `tests/tape_tests.gd`.

## Data path

```
live signal -> encoders -> [Y plane][C plane] -> repack (80x360 RGBA8, 115,200 B) -> async readback -> VHSTapeBuffer (RAM)
                                                                                                           |
display <- decoder <- [Y plane][C plane] <- unpack (2 passes) <- upload of one 115,200 B sector <---------+
```

* **Repack** (`vhs_repack.gdshader`): rows 0-239 hold 4 luma samples per texel; rows 240-359 hold two (Cb,Cr) pairs per texel. Tests
  show every archived sector is bit-identical to the encoder planes.
* **Readback** (`VHSTapeRecorder`): `RenderingDevice.texture_get_data_async`, issued at `frame_post_draw` so it reads the frame that was just
  rendered. The RD texture handle is re-resolved for every request. Each request has a sequence number; late or out-of-order
  completions are accepted if they are still inside the tape window.
* **Never blocks**: if `max_inflight` requests are pending the frame is skipped, counted, and the tape time still advances. The live monitor is unaffected (tested).
* **Playback**: one sector is uploaded to a texture, unpacked on the GPU and decoded. The decoder is fed the *recorded signal frame number*, so playback-time artefacts
  match what the live monitor showed. Tested: all replayed frames are bit-identical to the live picture.
* **Generation loss** (`VHSTapeWear`): each lap of the rolling tape (`frame / capacity`) adds record-time noise, blur and dropouts, stored with the signal.
  Lap number is kept in the sector metadata. Playback is deterministic.

## Memory budget (default: 60 s, 256 MiB ceiling, 4 in-flight)

`VHSTapeBuffer.allocation_table()` returns these exactly:

| Item | Bytes |
|---|---|
| Video payload, 1,800 sectors x 115,200 B (sector = 450 x 256 B, no header, already 256-aligned) | 207,360,000 |
| Per-sector metadata (frame no i64, seq i64, signal frame i64, flags i32 = 28 B) x 1,800 | 50,400 |
| Container overhead, **estimate** 64 B x 1,800 (not measured) | 115,200 |
| GPU-to-CPU staging pool, 4 x 115,200 | 460,800 |
| Audio ring | 0 (Layer 3) |
| Fault metadata | the 4 B flags column above (reserved, unused) |
| **Total** | **207,986,400** |

The ceiling is enforced by clamping the capacity (tested with a 50 MB ceiling). When full, the oldest completed sector is overwritten.
The sandbox GPU never produced real timings, so the cost of 30 readbacks per second on real hardware is unmeasured.

## Transport (`VHSTransport`)

Table-tested for every state x command pair. States: EJECT, STOPPED, REC, PLAY, PAUSE, REWIND, FAST_FORWARD.
Camera power, monitor power, tape presence and the record tab are modelled separately and gate specific transitions
(for example: losing camera power or the tab during REC stops it; the monitor can be off while still recording).
Display: REC/STOPPED/EJECT show the live monitor (if the camera is powered); PLAY/PAUSE/REWIND/FAST_FORWARD show the tape;
a tape that reaches its end stops and returns to live. PLAY is 1x, shuttle is 8x (configurable). PAUSE holds the picture and keeps the noise moving.

## Use

```gdscript
var vhs := VHSSignalPipeline.new(); add_child(vhs)
var deck := VHSDeck.new(); add_child(deck); deck.setup(vhs)
deck.transport.command(VHSTransport.Cmd.INSERT)
deck.transport.command(VHSTransport.Cmd.REC)
# later
deck.transport.command(VHSTransport.Cmd.REWIND)
deck.transport.command(VHSTransport.Cmd.PLAY)
```

`examples/vcr_demo` is a scripted example. `VHSCameraRig` (first person / full screen) is documented in `INTEGRATION_HORROR.md`.

## Tapes, markers, disk, TV (added after the first Layer 2 cut)

* **`VHSTape`** is a physical tape: its signal buffer plus `id`, `label`, `write_protected` (record tab) and a free-form JSON-able `user_data`.
  `deck.insert_tape(t)` / `deck.eject_tape()` pass tapes between decks (camcorder -> shelf -> TV). A tape can only be inserted into an empty mechanism.
  A readback still in flight at eject time is written to the tape it was recorded for, never to the next tape (tested).
* **Markers**: `deck.mark("id", {data})` stamps a game event onto the frame being recorded. `deck.marker_reached(marker, direction)` fires when the
  tape head passes one (play, rewind and fast-forward, with direction +1 / -1). Markers are erased together with the footage when the tape wraps.
  Marker data must be JSON types.
* **Saving**: `VHSTapeStore.begin_save(tape, path)` / `begin_load(path, ceiling_mb)` run in small steps (`job.step(n)` per frame) so a big tape never hitches.
  Metadata, markers, per-sector signal frame numbers and flags are stored; a SHA-256 detects corruption and truncation; unknown file or signal-format
  versions are refused (no migration yet). **Sectors are not compressed**: a full 60 s tape is about 208 MB on disk. Save only tapes that are not in a deck that is recording.
* **TV mode** (`deck.tv_mode = true`): a deck whose pipeline only feeds a texture. No capture or encoder is rendered, an idle screen shows a blue
  "no signal" picture, and `pipeline.get_output_texture()` goes on any mesh material (tested). A camcorder pointed at that mesh records the tape playing on it.
  `examples/tape_loop_demo` stacks three generations this way and echoes a marker down through them.

## Known limits

* No audio. The tape holds video only.
* Tapes you do not save are RAM-only and are lost when the game quits. Saved tapes are uncompressed (see above).
* `VHSDeck` is still minimal: no record-pause, no assemble/insert edit points, no tape-counter reset, and a tape that ends simply stops.
* Each nested viewing generation costs another render of the world plus encode/decode passes; the nesting depth in a real game should be capped.
* Async readback behaviour on real GPUs and under the multi-threaded rendering model is untested; run `spikes/async_readback` and `tests/tape_tests.tscn` on target hardware.
* The recorder assumes one pipeline per deck.
