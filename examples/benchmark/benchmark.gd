extends Control
## Headless-safe benchmark runner.
##   godot --path . res://examples/benchmark/benchmark.tscn -- --frames=5000 --warmup=300
## Prints the report, writes user://vhs_benchmark.json, exits 0 if the combined encoder+decoder
## p99 GPU time is < 2 ms, else exits 1.


func _ready() -> void:
    DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
    Engine.max_fps = 0
    var frames := 5000
    var warmup := 300
    for a in OS.get_cmdline_user_args():
        if a.begins_with("--frames="):
            frames = int(a.get_slice("=", 1))
        elif a.begins_with("--warmup="):
            warmup = int(a.get_slice("=", 1))

    var pipe := VHSSignalPipeline.new()
    pipe.profile = VHSProfile.preset(&"sp")
    add_child(pipe)
    pipe.capture_viewport.add_child(VHSTestContent.new())

    var bench := VHSBenchmark.new()
    bench.pipeline = pipe
    bench.sample_frames = frames
    bench.warmup_frames = warmup
    add_child(bench)
    bench.finished.connect(_on_done)
    bench.start()


func _on_done(report: Dictionary) -> void:
    print(JSON.stringify(report, "  "))
    get_tree().quit(0 if report["gate_enc_dec_p99_under_2ms"] else 1)
