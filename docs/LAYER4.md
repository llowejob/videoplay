# Layer 4 — Game-in-the-Pipe + Rewindable Sessions (SCOPE ONLY — nothing here is implemented yet)

Status: **scoped, not started**. This document is the contract for Layer 4. Do not code against it
until it is accepted. Update `docs/ROADMAP.md` and `README.md` only when a stage below actually ships.

## The idea in one sentence

Drop any game scene into the VHS pipeline as the live source, record the session to a tape while
playing, and let the player rewind their own gameplay on the tape — with authentic transport
behaviour — then choose whether the world rewinds with it.

Two distinct capabilities are being conflated by "play Mario through VHS with a rewind button", so
we split them:

* **4A — Game-in-the-pipe** (easy, mostly wiring): a game scene renders *through* the encode→degrade→
  decode signal path instead of straight to the screen. No new core work; the pipeline already
  accepts any camera / `SubViewport` / external texture as its source.
* **4B — Rewind** (the real work): three levels, shipped in order. Each level is independently useful
  and demoable; we stop or continue based on what the game needs.

---

## Existing assets we build on (verified against the code, not from memory)

| Asset | What it already does | What Layer 4 needs from it |
|---|---|---|
| `VHSSignalPipeline` | Live capture viewport sharing main `World3D`; `source_texture` escape hatch; playback mode (`playback_load_packed`, `playback_set_decode_frame`) | Nothing structural for 4A. For 4B-L2/L3 we need cheap random frame access. |
| `VHSTapeRecorder` | Async-readback recording at signal rate, RAM ring buffer with hard ceiling, generation loss applied at record time | Already sufficient to record a game session live. Needs no changes for L1. |
| `VHSTransport` | States `EJECT/STOPPED/REC/PLAY/PAUSE/REWIND/FAST_FORWARD`; REWIND already moves the playhead backwards at `rew_speed`, clamps at oldest, transitions to STOPPED | The *tape-side* rewind motion already exists. What's missing is what gets *shown* while rewinding (L1) and how the game reacts (L2/L3). |
| `VHSDeck` | Tape insert/eject, markers with direction-aware `marker_reached`, shuttle artefacts during REWIND/FF, drives the pipeline's playback mode | Needs a "rewind-to-marker" convenience and an event journal API (L2). |
| `VHSAudioPlayer.seek_frame()` | Audio side already supports arbitrary seeks | Reuse directly for scrubbing audio; verify chirp behaviour under rapid seek spam. |
| Tape disk store (v2 format, SHA-256) | Whole-tape save/load, uncompressed | Sessions must survive save/load unchanged; no format bump needed unless we add a journal section (see risks). |

Gap summary: the deck can wind the tape backwards, but there is no **reverse-playback display mode**
(frames decoded at negative speed with head-switch/tracking noise), no **event journal**, and no
**world-rewind mechanism**. That is the entire Layer 4 delta.

---

## Stage 4A — Game-in-the-pipe (est. ~1 day)

Deliverable: `examples/game_pipe/` — a minimal playable scene whose rendering goes through the tape.

### Source selection policy (pick per project, in this order of preference)

1. **In-repo demo game (default).** A tiny deterministic platformer built for this purpose
   (~300 lines: run/jump, coins, timer HUD). Reasons: zero licensing risk, guaranteed determinism
   for L2/L3, and it doubles as the Layer 4 test fixture.
2. **Open-source game via git submodule / vendored folder.** Only projects whose license permits
   redistribution (MIT / CC-BY / GPL-with-notice). Concrete candidates:
   * **Librespace CubicVoxelsEngine** (voxel Mario-style fan game, GPLv3) — closest to "Mario",
     but heavy and GPL: acceptable as an *example linked from docs*, not vendored into the addon.
   * **`super-mario-libre` variants / Kiwi's Tree Castle** (CC-BY-SA assets) — lighter, but none
     are Godot-native; porting cost lands on us.
   * Recommendation: do **not** wire an external Mario clone into the repo. Ship 4A against our own
     demo game, and put a short "bring your own game" recipe in `docs/INTEGRATION_HORROR.md` style
     showing how any Godot project hooks in (it is 5 lines either way).
3. **External window capture (OS-level)** — explicitly **out of scope**: platform-specific, breaks
   determinism, and outcasts the whole point of a renderer-side pipeline.

### Integration mechanics (already supported, just needs documenting + example)

```
game Camera3D ──► vhs.capture_viewport        # shares World3D; game logic untouched
recorder ──► tape ──► deck ──► TV prop / UI   # recorded session replayable while game keeps running
```

* HUD note: render the game HUD *inside* the capture viewport so it degrades with the picture
  (that's the aesthetic), or outside via a second layer if legibility matters. Decide in the example,
  document both.
* Input latency: pipeline adds ≤1 signal frame (~33 ms) of display lag. Acceptable for a demo;
  must be stated honestly in docs (same honesty rule as GATE1).

### 4A acceptance criteria

* [ ] Demo game playable through the pipe on the Iris laptop (rerun `run_laptop_tests.ps1`).
* [ ] Session records to tape while playing; eject → insert → PLAY shows the session, A/V in sync.
* [ ] Measured added frame cost vs. the existing benchmark (expect ≈ current pipeline-on numbers).
* [ ] Zero changes required inside `addons/vhs_signal/` (if 4A needs core changes, that's a finding — log it).

---

## Stage 4B-L1 — Tape-scrub rewind (est. ~2–3 days)

Rewind affects **only what you watch**, never the running game. This is "watch my replay backwards".

### New work

1. **Reverse-playback display mode** in pipeline/deck:
   * During `REWIND` state, decode frames at negative speed (e.g. 1×, 2×, 4× backward) instead of
     showing blank/shuttle static only.
   * Visual treatment: tracking-error bands, horizontal jitter, muted/chirped audio (audio side
     already has shuttle chirps — extend to sustained reverse).
   * Fast-forward *with picture* comes free from the same mechanism; ship both.
2. **Random-access decode optimisation.** Current tape playback is sequential-friendly; 4× scrub
   needs N-frame stepping. Measure first (decode p99 was already 6.86 ms on the Iris — spiking, not
   steady-state). If stepping cost is unacceptable, the fix is decode-ahead caching of ±k frames in
   the deck, **not** a format change.
3. **Deck API:** `rewind_to_marker(id)`, `set_scrub_speed(multiplier)`, signal
   `scrub_position_changed(tape_frame)` for UI scrub bars.

### L1 acceptance criteria

* [ ] Play → REWIND at 1×/2×/4× shows coherent reverse video with period-appropriate noise.
* [ ] Reverse scrub across ≥30 s of tape sustains 30 fps display on the Iris laptop (log numbers in BENCHMARKS.md).
* [ ] Audio during reverse = continuous chirp bed, no buffer starvation glitches (real WASAPI run).
* [ ] New tests: transport reverse-mode unit tests (CPU), scrub stress test (GPU suite).
* [ ] Save/load round-trip of a mid-rewind session reproduces identical frames (determinism guard).

---

## Stage 4B-L2 — Event-journal rewind (est. ~3–5 days)

The game *appears* to rewind by replaying recorded input/state events forward from a checkpoint.
This is the cheap version of "Mario rewinds with the tape" and works with **any** game, unmodified,
as long as input is pollable.

### Design sketch

* New node `VHSEventJournal` (sits beside the recorder, not inside the pipeline):
  * Records per signal tick: input actions pressed, plus optional game-supplied snapshot
    (position/velocity/etc.) every k seconds.
  * On "world rewind": game freezes, engine replays inputs from nearest checkpoint forward to the
    target tape frame at max speed (catch-up), then resumes live. Visually the tape scrubs back
    while the world fast-forwards through re-simulation underneath.
* Determinism requirement: fixed-step physics at signal rate (Godot 4 has `Engine.physics_ticks_per_second`;
  catch-up replays at higher tick rate — fine for pure kinematic games, risky for physics-heavy ones).
* Deck ↔ journal link: tape frame ⇄ journal index mapping maintained by the recorder clock.

### L2 acceptance criteria

* [ ] Demo game: die → press REWIND → 5 s later the game is back at the pre-death state, position-identical to journal.
* [ ] Catch-up re-simulation of 30 s completes < 1 s wall-clock on the Iris laptop.
* [ ] Journal persists with the tape file (this likely means a tape-format minor version bump + migration note — flag early).
* [ ] Documented failure modes: non-deterministic games, RNG without seeds, physics divergence. Give each a mitigation (seed injection, snapshot density).

---

## Stage 4B-L3 — True world rewind (stretch, est. ~1 week+, demo-only quality)

State-time-travel: periodic full game-state snapshots + rollback. Only for our own demo game
(it exposes a clean `get_state()/set_state()`); generalising to arbitrary games is explicitly a
non-goal. Consider dropping entirely if L2 demos well.

---

## Risks & open questions (answer before coding each stage)

1. **Decode spikes on iGPU.** Iris decode p99 = 6.86 ms vs 2 ms gate miss (see BENCHMARKS.md).
   Scrub amplifies this. Mitigation ladder: decode-ahead cache → lower-res shuttle decode →
   GDExtension DSP (already on the roadmap). Decision point after L1 measurement.
2. **Tape format version.** L2's journal probably bumps the file format. We have no migration story
   between versions yet (roadmap admits this). Decide: journal sidecar file (`.vhsj`) vs embedded
   section. Sidecar is safer for v2 compatibility.
3. **Ring-buffer ceiling vs session length.** A long game session exceeds the RAM ceiling; sessions
   must spill to disk or truncate with a warning. Not solved today; L1 must at least surface the
   condition cleanly.
4. **Audio reverse fidelity.** Sustained reverse playback through `seek_frame` spam is untested;
   budget a soak test.
5. **License hygiene.** If any third-party game content ever lands in the repo, audit licenses
   before commit (asset licenses ≠ code licenses). Default answer: keep examples self-contained.
6. **Scope creep guard:** no DVD menus, no chapter points, no timecode burn-in until someone asks.

## Suggested sequencing

4A → L1 → *(demo to stake decision)* → L2 → maybe L3. Each arrow is a go/no-go point.
Total honest estimate for a convincing "play, record, rewind the game itself" demo: **~2 weeks**
of focused work, assuming L1 measurements don't blow up risk #1.
