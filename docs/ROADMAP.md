# Roadmap

Done: Layer 1 (signal pipeline), Layer 2 (video tape, recorder, deck, transport, camera rig, tapes, markers, disk, TV mode), Layer 3 (tape audio).

Next up (scoped, not started): **Layer 4 — game-in-the-pipe + rewindable sessions.** See `docs/LAYER4.md`
for the staged plan (4A example wiring → L1 tape-scrub rewind → L2 event-journal world rewind → optional
L3 true state rollback), acceptance criteria, and risk list. Nothing in that doc is implemented yet.

Not implemented:
* Audio on real hardware (output-latency compensation, speaker tests), GDExtension DSP if playback cost matters.
* Compressed tape files, record-pause, assemble/insert edit points, tape-file migrations between signal format versions.
* Fault plane F, interlaced field simulation (will bump the format version), a `CompositorEffect` spike, Compatibility renderer support.
* Decoder per-line optimisation (unproven until measured on a real GPU).
* Real-GPU benchmark and readback results (`examples/benchmark`, `spikes/async_readback`, `tests/tape_tests.tscn`).
