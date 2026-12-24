class_name VHSSignalFormat
extends RefCounted
## Signal format v1 constants. The shaders carry the same numbers (vhs_common.gdshaderinc);
## tests/run_cpu_tests.gd checks the two stay in sync. Any change requires a VERSION bump.

const VERSION := 1
const LUMA_SIZE := Vector2i(320, 240)
const CHROMA_SIZE := Vector2i(160, 120)
const SIGNAL_FPS := 30

const Y_MIN := 16.0 / 255.0
const Y_RANGE := 219.0 / 255.0
const C_MID := 128.0 / 255.0
const C_RANGE := 224.0 / 255.0

const LUMA_BYTES := 320 * 240            # 76,800  (R8 plane)
const CHROMA_BYTES := 2 * 160 * 120      # 38,400  (RG8 plane)
const RAW_FRAME_BYTES := LUMA_BYTES + CHROMA_BYTES  # 115,200


## Stage-2 sizing helper. Pure arithmetic: nothing is allocated. Kept here so the
## packing contract and the future tape sector sizing cannot drift apart.
static func memory_table(seconds: float = 60.0, sector_header_bytes: int = 256, sector_align: int = 256,
        inflight_slots: int = 4, audio_rate: int = 48000, audio_channels: int = 2, audio_bytes_per_sample: int = 2) -> Dictionary:
    var frames := int(round(seconds * SIGNAL_FPS))
    var payload := RAW_FRAME_BYTES
    var sector := int(ceil(float(payload + sector_header_bytes) / sector_align)) * sector_align
    var audio := int(round(seconds * audio_rate)) * audio_channels * audio_bytes_per_sample
    return {
        "frames": frames,
        "payload_per_frame": payload,
        "video_payload_total": payload * frames,
        "sector_bytes": sector,
        "sector_overhead_per_frame": sector - payload,
        "video_sectors_total": sector * frames,
        "staging_inflight_total": sector * inflight_slots,
        "audio_ring": audio,
        "grand_total": sector * frames + sector * inflight_slots + audio,
    }
