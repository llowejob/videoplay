class_name VHSBenchmark
extends Node
## Gate 1 performance instrumentation: p50/p95/p99 of per-stage GPU time and frame time,
## with the pipeline on vs. off. No readback; uses RenderingServer render-time measurement.
##
## GPU times are sampled two frames after each signal tick (measurement latency) and
## zero readings are discarded; the report states the number of valid samples.

signal finished(report: Dictionary)

@export var pipeline: VHSSignalPipeline
@export var warmup_frames: int = 300
@export var sample_frames: int = 5000
@export var output_path: String = "user://vhs_benchmark.json"

var _phase := 0  # 0 idle, 1 warmup(on), 2 sample(on), 3 warmup(off), 4 sample(off), 5 done
var _count := 0
var _pending := -1
var _stage := {"capture": [], "encode_luma": [], "encode_chroma": [], "decode": [], "encode_total": [], "enc_dec_total": []}
var _ft_on: Array[float] = []
var _ft_off: Array[float] = []
var _skipped := 0


func start() -> void:
    pipeline.measure_gpu_time = true
    pipeline.enabled = true
    pipeline.signal_ticked.connect(func(_i): _pending = 2)
    _phase = 1
    _count = 0
    set_process(true)


func _ready() -> void:
    set_process(false)


func _process(delta: float) -> void:
    _count += 1
    match _phase:
        1:
            if _count >= warmup_frames:
                _phase = 2
                _count = 0
        2:
            _ft_on.append(delta * 1000.0)
            if _pending >= 0:
                _pending -= 1
                if _pending == 0:
                    _read_stages()
            if _count >= sample_frames:
                _phase = 3
                _count = 0
                pipeline.enabled = false
        3:
            if _count >= warmup_frames:
                _phase = 4
                _count = 0
        4:
            _ft_off.append(delta * 1000.0)
            if _count >= sample_frames:
                _phase = 5
                set_process(false)
                pipeline.enabled = true
                var rep := build_report()
                var f := FileAccess.open(output_path, FileAccess.WRITE)
                if f:
                    f.store_string(JSON.stringify(rep, "  "))
                finished.emit(rep)


func _read_stages() -> void:
    var t := pipeline.get_stage_gpu_ms()
    if t["decode"] <= 0.0 or t["encode_luma"] <= 0.0 or t["encode_chroma"] <= 0.0:
        _skipped += 1
        return
    for k in ["capture", "encode_luma", "encode_chroma", "decode", "encode_total"]:
        _stage[k].append(t[k])
    _stage["enc_dec_total"].append(t["encode_total"] + t["decode"])


static func percentile(values: Array, p: float) -> float:
    if values.is_empty():
        return 0.0
    var a := values.duplicate()
    a.sort()
    var idx := clampi(int(ceil(p * a.size())) - 1, 0, a.size() - 1)  # nearest rank
    return float(a[idx])


static func summarize(values: Array) -> Dictionary:
    return {
        "n": values.size(),
        "p50": percentile(values, 0.50),
        "p95": percentile(values, 0.95),
        "p99": percentile(values, 0.99),
    }


func build_report() -> Dictionary:
    var stages := {}
    for k in _stage:
        stages[k] = summarize(_stage[k])
    var on := summarize(_ft_on)
    var off := summarize(_ft_off)
    return {
        "godot": Engine.get_version_info().get("string", ""),
        "adapter": RenderingServer.get_video_adapter_name(),
        "renderer": str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
        "signal_fps": pipeline.signal_fps,
        "valid_gpu_samples": _stage["decode"].size(),
        "discarded_gpu_samples": _skipped,
        "gpu_ms": stages,
        "frame_ms_pipeline_on": on,
        "frame_ms_pipeline_off": off,
        "frame_ms_delta": {"p50": on["p50"] - off["p50"], "p95": on["p95"] - off["p95"], "p99": on["p99"] - off["p99"]},
        "gate_enc_dec_p99_under_2ms": stages["enc_dec_total"]["p99"] > 0.0 and stages["enc_dec_total"]["p99"] < 2.0,
    }
