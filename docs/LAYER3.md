# Layer 3: tape audio

Audio travels on the tape beside the video: captured from an audio bus while recording, degraded by tape wear, and played back with a
variable-speed read head (play, shuttle chirps, pause, wow and flutter, hiss). Covered by `tests/run_audio_cpu_tests.gd` (93 checks, no audio device needed)
and `tests/audio_tests.tscn` (17 checks, real `AudioEffectCapture` + generator, dummy audio driver).

## Format (v1)

| | |
|---|---|
| Samples | signed 16-bit little-endian PCM, 2 channels interleaved |
| Rate | the engine mix rate at record time, stored per tape; **must be divisible by 30** (44.1 kHz and 48 kHz are fine) |
| Chunk | exactly `rate / 30` sample frames per video frame: 1,470 (5,880 B) at 44.1 kHz, 1,600 (6,400 B) at 48 kHz |
| Sync | chunk *n* belongs to video frame *n* by construction; they share a ring slot, so wrap-around and overwrite stay in step |
| Latency | a pre-roll of `cushion_frames` (default 2,048) absorbs the irregular arrival of mixed audio; it is stored as the tape's `audio_offset_samples` and removed on playback |
| Disk | file format v2 (adds the audio track); v1 files without audio still load |

Memory for 60 s: **10,584,000 B** of audio at 44.1 kHz (11,520,000 B at 48 kHz) plus 12 B of metadata per slot (21,600 B); it is part of
`VHSTapeBuffer.allocation_table()` and counts against the RAM ceiling.

## Recording

* `deck.enable_audio(capture_bus, ...)` adds an `AudioEffectCapture` to the bus the camcorder "hears" (usually Master or a dedicated world bus).
* One chunk is taken per recorded video frame. Too little audio: the chunk is padded with silence and flagged `UNDERRUN`. A stalled game (more than
  `max_backlog_chunks` of audio piled up): the oldest audio is dropped and the chunk is flagged `OVERRUN_TRIMMED`.
* **Drain rule**: whenever the deck is not recording (PAUSE, REWIND, FAST_FORWARD, STOP, EJECT, or playing) the capture FIFO is discarded every tick, so a backlog
  cannot build up or burst into the next recording. Measured against the real capture effect: undrained, 16,384 frames piled up in 0.4 s; drained every tick, the
  largest backlog ever seen before a drain was 4,096 frames (one mix burst); and the first recording after idling contained only fresh audio.
* **Independent faults**: every chunk has its own `FLAG_*` byte (`UNDERRUN`, `OVERRUN_TRIMMED`, `DROPOUT`, `CLIPPED`, `START`). Audio and video are stored and validated
  separately: a skipped video frame still has its audio (tested with every video frame skipped), and an audio dropout says nothing about the picture.

## Tape wear (record time, baked into the stored audio, grows with the tape generation = laps of the rolling tape)

| Effect | Behaviour (defaults of `VHSAudioProfile`) | Measured |
|---|---|---|
| High-frequency loss | two-pole low-pass, 12 kHz minus 900 Hz per generation (floor 4 kHz) | matches the filter's analytic response within 3%; 10 kHz is cut by >12 dB at a 5 kHz setting |
| Tape noise | 0.0008 + 0.0012 per generation | rms matches amplitude x 0.408 within 15% |
| Dropouts | 0.4 per second + 0.35 per generation, 8-60 ms, 1 ms fades | lengths 8-60 ms, every one flagged, deterministic per (seed, tape frame), rate within the expected range |
| Saturation | soft `tanh` ceiling, unity gain for quiet signals | a 2.0 input is limited to 0.96 and flagged `CLIPPED` |

## Playback (applied live, `VHSAudioPlayer`)

Linear-interpolating variable-speed read head. 1x play, 8x shuttle in either direction (pitch chirps, reduced gain, shuttle noise), PAUSE muted, wow (slow speed drift) and
flutter (fast), playback head loss, hiss that grows with generation. Measured: 1x playback reproduces the stored audio exactly; speed 2 plays a 1 kHz tone at 2 kHz and 8x at
8 kHz; negative speed plays backwards sample for sample; 2% wow moves the pitch by about 4% peak to peak; hiss rms matches its setting; everything is deterministic.

## A/V sync

The recording latency is stored and compensated, so inside the tape logic **a click comes back at exactly its original sample (0 samples off)**, and through a full
`VHSDeck` (record, rewind, play) the audio is within half a video frame of the video marker at the same moment. **Output-device latency is not compensated.**

## Positional playback (a TV in a 3D room)

A generator on an `AudioStreamPlayer3D` is **silent in Godot 4.5** (verified: `spikes/audio_3d`, full level on `AudioStreamPlayer`, zero on every 3D variant, `AudioStreamPlayer2D` works).
So the deck does it: `audio.set_spatial_from_positions(speaker_position, listener_transform, ref_distance, max_distance)` applies inverse-distance falloff and equal-power panning to the samples
and you play them through a plain `AudioStreamPlayer`. Straight ahead is -3 dB per ear; beyond `max_distance` it is silent.

## Tape in tape, with sound (`examples/door_audio_demo`)

The world makes sound; the camcorder records the Master bus; the in-world TV plays the tape's audio through a speaker the camcorder can hear; tape 2 records that. In the soundtrack Godot itself recorded,
the "door ajar" bell (330 Hz) appears at 28x the noise floor live (2.6 s), 20x from the TV playing tape 1 (6.5 s) and 14x from the TV playing tape 2 (10.4 s).

## CPU cost (GDScript, measured on the build sandbox, a CPU-only virtual machine, so indicative only)

Per 33 ms chunk: record chain 0.37 ms + int16 pack 0.14 ms (about 1.5% of one core); playback render 2.1 ms (about 6%). A real game machine is probably faster; a slow one would be slower.

## Known limits

* Real speakers and audio hardware were never used: everything ran on the dummy audio driver (and Godot's movie-writer mixer).
* Sample rates not divisible by 30 are refused (tape audio is disabled with a warning).
* One capture per bus per deck; a bus that carries the deck's own playback re-records it (intended for tape-in-tape, a feedback loop otherwise).
* Shuttle audio is a simple chirp (pitched resampling), not a model of a real VCR's head behaviour.
* The DSP is GDScript. If playback of several TVs at once matters, it should move to a GDExtension.
* No stereo image effects on the tape itself, no audio-side generation copy (only the lap-based wear above).
