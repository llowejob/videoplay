class_name VHSTapeWear
extends Resource
## Generation loss. Every lap of the rolling tape (frame_no / capacity) is one more pass over the
## same magnetic surface. Wear is applied at RECORD time as extra encoder degradation, so it is
## baked into the stored signal and identical on every replay. The lap number is stored per sector.

@export var enabled: bool = true
@export var max_generation: int = 8
@export_range(0.0, 0.05, 0.001) var luma_noise_per_gen: float = 0.012
@export_range(0.0, 0.05, 0.001) var chroma_noise_per_gen: float = 0.015
@export_range(0.0, 1.0, 0.01) var luma_blur_per_gen: float = 0.25
@export_range(0.0, 2.0, 0.01) var chroma_blur_per_gen: float = 0.8
@export_range(0.0, 0.3, 0.01) var dropout_per_gen: float = 0.08


## Encoder parameter overrides for a sector on the given lap. Lap 0 is pristine (empty dictionary).
func overrides(p: VHSProfile, generation: int) -> Dictionary:
    if not enabled or generation <= 0:
        return {}
    var g := float(mini(generation, max_generation))
    return {
        &"luma_noise": p.luma_noise + g * luma_noise_per_gen,
        &"chroma_noise": p.chroma_noise + g * chroma_noise_per_gen,
        &"luma_sigma_px": p.luma_sigma_px + g * luma_blur_per_gen,
        &"chroma_sigma_px": p.chroma_sigma_px + g * chroma_blur_per_gen,
        &"dropout_rate": minf(1.0, p.dropout_rate + g * dropout_per_gen),
    }
