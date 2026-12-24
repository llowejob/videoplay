#!/usr/bin/env bash
# Runs every automated test. Needs a Godot 4.4+ binary in $GODOT (default: godot) and a renderer
# (on a headless box: xvfb-run plus a software Vulkan driver such as lavapipe).
set -u
GODOT="${GODOT:-godot}"
RUN="${RUN_PREFIX:-}"   # e.g. RUN_PREFIX="xvfb-run -a -s '-screen 0 1280x960x24'"
fail=0
echo "== CPU tests";      $GODOT --headless --path . -s res://tests/run_cpu_tests.gd || fail=1
echo "== Tape CPU tests"; $GODOT --headless --path . -s res://tests/run_tape_cpu_tests.gd || fail=1
echo "== Audio CPU tests"; $GODOT --headless --path . -s res://tests/run_audio_cpu_tests.gd || fail=1
echo "== GPU tests";      eval $RUN $GODOT --path . --resolution 640x480 res://tests/gpu_tests.tscn || fail=1
echo "== Fidelity tests"; eval $RUN $GODOT --path . --resolution 640x480 res://tests/fidelity_tests.tscn || fail=1
echo "== Tape GPU tests"; eval $RUN $GODOT --path . --resolution 640x480 res://tests/tape_tests.tscn || fail=1
echo "== Audio engine tests"; eval $RUN $GODOT --path . --audio-driver Dummy --resolution 640x480 res://tests/audio_tests.tscn || fail=1
exit $fail
