class_name VHSProfile
extends Resource
## All tunable signal parameters. Property names are IDENTICAL to the shader uniform
## names, so the pipeline pushes them with a plain loop (no per-frame allocation).
## Every effect is independently controllable: setting its amount to 0 disables it.

# --- encoder / luma (record-time) -------------------------------------------------
@export_group("Luma encoder")
@export_range(0.0, 6.0, 0.05) var luma_sigma_px: float = 1.2  ## horizontal luma bandwidth limit (gaussian sigma, px)
@export_range(0.0, 1.0, 0.01) var ringing: float = 0.3  ## edge over/undershoot (about 3% at the defaults)
@export_range(0.5, 6.0, 0.1) var ringing_width_px: float = 2.5  ## peaking distance; ~2x the luma sigma gives visible halos
@export_range(0.0, 0.3, 0.001) var luma_noise: float = 0.025
@export_range(0.5, 32.0, 0.5) var luma_noise_x_px: float = 3.0  ## horizontal correlation length of the noise
@export_range(1.0, 60.0, 0.5) var luma_noise_t_frames: float = 3.0  ## temporal correlation of the noise
@export_range(2.0, 256.0, 1.0) var luma_levels: float = 128.0
@export_range(0.0, 1.0, 0.05) var dither: float = 1.0

@export_group("Chroma encoder")
@export_range(0.0, 12.0, 0.05) var chroma_sigma_px: float = 4.0  ## chroma smear (luma px); 0 = plain 2x2 box subsample
@export_range(0.0, 0.3, 0.001) var chroma_noise: float = 0.03
@export_range(0.5, 64.0, 0.5) var chroma_noise_x_px: float = 10.0
@export_range(1.0, 120.0, 0.5) var chroma_noise_t_frames: float = 8.0
@export_range(2.0, 256.0, 1.0) var chroma_levels: float = 48.0

@export_group("Dropouts (record-time)")
@export_range(0.0, 1.0, 0.01) var dropout_rate: float = 0.35  ## 0 = off
@export_range(0, 8) var dropout_count: int = 4
@export_range(11.0, 320.0, 1.0) var dropout_max_len_px: float = 70.0
@export_range(0.0, 12.0, 0.1) var dropout_speed: float = 2.5  ## lines per frame

# --- decoder (playback-time) -----------------------------------------------------
@export_group("Time base")
@export_range(0.0, 8.0, 0.05) var timebase_jitter_px: float = 1.2
@export_range(0.0, 4.0, 0.05) var timebase_line_noise_px: float = 0.35
@export_range(1.0, 64.0, 0.5) var timebase_y_corr_lines: float = 6.0
@export_range(1.0, 60.0, 0.5) var timebase_t_corr_frames: float = 5.0

@export_group("Tracking")
@export_range(0.0, 60.0, 0.5) var tracking_amount_px: float = 14.0
@export_range(1.0, 80.0, 0.5) var tracking_height_lines: float = 18.0
@export_range(0.0, 6.0, 0.05) var tracking_speed: float = 0.8
@export_range(0.0, 1.0, 0.01) var tracking_rate: float = 0.5  ## fraction of time the error is present; 0 = off
@export_range(0.0, 1.0, 0.01) var tracking_snow: float = 0.35

@export_group("Head switching")
@export_range(0.0, 20.0, 0.5) var headswitch_lines: float = 6.0  ## 0 = off
@export_range(0.0, 40.0, 0.5) var headswitch_shift_px: float = 10.0
@export_range(0.0, 1.0, 0.01) var headswitch_noise: float = 0.25

@export_group("Colour")
@export_range(-4.0, 6.0, 0.1) var chroma_delay_px: float = 1.5  ## luma/chroma misregistration
@export_range(0.0, 4.0, 0.05) var chroma_jitter_px: float = 0.6
@export_range(0.0, 45.0, 0.5) var hue_drift_deg: float = 6.0
@export_range(0.0, 1.0, 0.01) var sat_drift: float = 0.12
@export_range(10.0, 600.0, 1.0) var color_drift_t_frames: float = 90.0  ## slow vs. the noise
@export_range(0.0, 2.0, 0.01) var saturation: float = 0.9

@export_group("Signal level")
@export_range(0.5, 2.0, 0.01) var luma_gain: float = 1.0
@export_range(0.0, 1.0, 0.01) var clip_amount: float = 0.5
@export_range(0.05, 0.99, 0.01) var clip_knee: float = 0.85
@export_range(0.0, 0.3, 0.005) var black_crush: float = 0.02
@export_range(0.0, 1.0, 0.01) var distortion: float = 0.1

@export_group("Interference")
@export_range(0.0, 0.3, 0.001) var interference_amount: float = 0.04
@export_range(0.0, 0.5, 0.005) var interference_freq: float = 0.11

## Uniform name lists per shader stage (kept in sync with the shaders by tests/run_cpu_tests.gd).
const LUMA_PARAMS: Array[StringName] = [
    &"luma_sigma_px", &"ringing", &"ringing_width_px", &"luma_noise", &"luma_noise_x_px",
    &"luma_noise_t_frames", &"luma_levels", &"dither", &"dropout_rate", &"dropout_count",
    &"dropout_max_len_px", &"dropout_speed",
]
const CHROMA_PARAMS: Array[StringName] = [
    &"chroma_sigma_px", &"chroma_noise", &"chroma_noise_x_px", &"chroma_noise_t_frames",
    &"chroma_levels", &"dither", &"dropout_rate", &"dropout_count", &"dropout_max_len_px",
    &"dropout_speed",
]
const DECODER_PARAMS: Array[StringName] = [
    &"timebase_jitter_px", &"timebase_line_noise_px", &"timebase_y_corr_lines",
    &"timebase_t_corr_frames", &"tracking_amount_px", &"tracking_height_lines", &"tracking_speed",
    &"tracking_rate", &"tracking_snow", &"headswitch_lines", &"headswitch_shift_px",
    &"headswitch_noise", &"chroma_delay_px", &"chroma_jitter_px", &"hue_drift_deg", &"sat_drift",
    &"color_drift_t_frames", &"saturation", &"luma_gain", &"clip_amount", &"clip_knee",
    &"black_crush", &"distortion", &"interference_amount", &"interference_freq",
]

const PRESET_NAMES: Array[StringName] = [&"clean", &"sp", &"ep", &"worn", &"camcorder"]


## Returns a copy with every degradation off. What remains is chroma subsampling,
## limited-range mapping and 8-bit quantisation (the Gate 1 round-trip baseline).
func all_effects_off() -> VHSProfile:
    var p: VHSProfile = duplicate()
    p.luma_sigma_px = 0.0
    p.ringing = 0.0
    p.luma_noise = 0.0
    p.luma_levels = 256.0
    p.dither = 0.0
    p.chroma_sigma_px = 0.0
    p.chroma_noise = 0.0
    p.chroma_levels = 256.0
    p.dropout_rate = 0.0
    p.timebase_jitter_px = 0.0
    p.timebase_line_noise_px = 0.0
    p.tracking_rate = 0.0
    p.tracking_amount_px = 0.0
    p.headswitch_lines = 0.0
    p.headswitch_shift_px = 0.0
    p.chroma_delay_px = 0.0
    p.chroma_jitter_px = 0.0
    p.hue_drift_deg = 0.0
    p.sat_drift = 0.0
    p.saturation = 1.0
    p.luma_gain = 1.0
    p.clip_amount = 0.0
    p.black_crush = 0.0
    p.distortion = 0.0
    p.interference_amount = 0.0
    return p


static func preset(name: StringName) -> VHSProfile:
    var p := VHSProfile.new()  # defaults == "sp"
    match name:
        &"clean":
            return p.all_effects_off()
        &"sp":
            pass
        &"ep":
            p.luma_sigma_px = 1.7
            p.ringing = 0.25
            p.ringing_width_px = 3.2
            p.luma_noise = 0.04
            p.luma_levels = 96.0
            p.chroma_sigma_px = 5.5
            p.chroma_noise = 0.045
            p.chroma_levels = 40.0
            p.dropout_rate = 0.5
            p.timebase_jitter_px = 1.8
            p.tracking_rate = 0.6
            p.hue_drift_deg = 9.0
            p.saturation = 0.8
        &"worn":
            p.luma_sigma_px = 1.9
            p.ringing = 0.4
            p.ringing_width_px = 3.5
            p.luma_noise = 0.06
            p.luma_levels = 64.0
            p.chroma_sigma_px = 6.5
            p.chroma_noise = 0.07
            p.chroma_levels = 32.0
            p.dropout_rate = 0.9
            p.dropout_count = 8
            p.dropout_max_len_px = 140.0
            p.timebase_jitter_px = 2.6
            p.timebase_line_noise_px = 0.8
            p.tracking_amount_px = 26.0
            p.tracking_rate = 0.85
            p.tracking_snow = 0.6
            p.headswitch_lines = 9.0
            p.headswitch_shift_px = 18.0
            p.hue_drift_deg = 14.0
            p.sat_drift = 0.25
            p.saturation = 0.75
            p.interference_amount = 0.08
            p.black_crush = 0.04
            p.distortion = 0.2
        &"camcorder":
            p.luma_sigma_px = 0.9
            p.ringing = 0.3
            p.ringing_width_px = 2.0
            p.luma_noise = 0.02
            p.chroma_sigma_px = 3.2
            p.dropout_rate = 0.1
            p.timebase_jitter_px = 0.8
            p.tracking_rate = 0.15
            p.headswitch_lines = 4.0
            p.headswitch_shift_px = 6.0
            p.hue_drift_deg = 3.0
            p.saturation = 1.0
            p.interference_amount = 0.015
        _:
            push_warning("VHSProfile.preset: unknown preset '%s', using sp" % name)
    return p
