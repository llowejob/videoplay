class_name VHSAudioProfile
extends Resource
## Tunable tape audio. Record-time effects are baked into the stored audio (and grow with tape generation);
## playback-time effects are applied while the tape plays. A value of 0 turns an effect off.

@export_group("Record (baked into the tape)")
@export_range(0.0, 20000.0, 50.0) var record_lowpass_hz: float = 12000.0  ## 0 = off. High-frequency loss.
@export_range(0.0, 3000.0, 10.0) var lowpass_per_generation: float = 900.0
@export_range(500.0, 20000.0, 50.0) var min_lowpass_hz: float = 4000.0
@export_range(0.0, 0.05, 0.0001) var record_noise: float = 0.0008
@export_range(0.0, 0.05, 0.0001) var noise_per_generation: float = 0.0012
@export_range(0.0, 5.0, 0.01) var dropouts_per_second: float = 0.4
@export_range(0.0, 5.0, 0.01) var dropouts_per_second_per_generation: float = 0.35
@export_range(1.0, 200.0, 1.0) var dropout_ms_min: float = 8.0
@export_range(1.0, 400.0, 1.0) var dropout_ms_max: float = 60.0
@export_range(0.0, 8.0, 0.05) var saturation: float = 1.0  ## tape saturation (tanh drive); 0 = off
@export_range(1, 16) var max_generation: int = 8

@export_group("Playback (applied live)")
@export_range(0.0, 0.05, 0.0001) var hiss: float = 0.003
@export_range(0.0, 0.05, 0.0001) var hiss_per_generation: float = 0.0015
@export_range(0.0, 0.05, 0.0001) var wow_depth: float = 0.003   ## slow speed wander (fraction of speed)
@export_range(0.05, 4.0, 0.05) var wow_hz: float = 1.3
@export_range(0.0, 0.02, 0.0001) var flutter_depth: float = 0.0012  ## fast speed wander
@export_range(2.0, 30.0, 0.5) var flutter_hz: float = 9.5
@export_range(0.0, 20000.0, 50.0) var playback_lowpass_hz: float = 10500.0  ## 0 = off
@export_range(0.0, 1.0, 0.01) var shuttle_gain: float = 0.5
@export_range(0.0, 0.5, 0.001) var shuttle_noise: float = 0.04
@export_range(0.0, 20000.0, 50.0) var shuttle_lowpass_hz: float = 7000.0
@export var mute_on_pause: bool = true


static func preset(name: StringName) -> VHSAudioProfile:
    var p := VHSAudioProfile.new()
    match name:
        &"clean":
            p.record_lowpass_hz = 0.0
            p.record_noise = 0.0
            p.noise_per_generation = 0.0
            p.dropouts_per_second = 0.0
            p.dropouts_per_second_per_generation = 0.0
            p.saturation = 0.0
            p.hiss = 0.0
            p.hiss_per_generation = 0.0
            p.wow_depth = 0.0
            p.flutter_depth = 0.0
            p.playback_lowpass_hz = 0.0
            p.shuttle_noise = 0.0
            p.shuttle_lowpass_hz = 0.0
            p.shuttle_gain = 1.0
        &"worn":
            p.record_lowpass_hz = 9000.0
            p.record_noise = 0.003
            p.dropouts_per_second = 1.5
            p.hiss = 0.01
            p.wow_depth = 0.008
            p.flutter_depth = 0.003
            p.playback_lowpass_hz = 8000.0
        _:
            pass
    return p
