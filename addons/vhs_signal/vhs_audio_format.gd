class_name VHSAudioFormat
extends RefCounted
## Tape audio format v1. Stored beside the video, one chunk per video frame, so A/V sync is exact by construction.
##   sample format : signed 16-bit little-endian PCM, 2 channels interleaved
##   sample rate   : the engine mix rate at record time (stored per tape); must be divisible by 30
##   chunk         : exactly rate / 30 sample frames per video frame (1470 at 44.1 kHz, 1600 at 48 kHz) = 5,880 / 6,400 bytes
## Audio faults are tracked per chunk and are INDEPENDENT of video faults: a skipped video frame still has its audio,
## and an audio dropout does not imply a video dropout.

const FPS := 30
const BYTES_PER_SAMPLE_FRAME := 4

const FLAG_UNDERRUN := 1          ## the capture had too little audio; the chunk was padded with silence
const FLAG_OVERRUN_TRIMMED := 2   ## the capture had too much audio (game stalled); the oldest audio was discarded
const FLAG_DROPOUT := 4           ## a tape dropout was baked into this chunk
const FLAG_CLIPPED := 8           ## tape saturation clipped the signal
const FLAG_START := 16            ## first chunk of a recording session (a discontinuity)


static func supported_rate(rate: int) -> bool:
    return rate > 0 and rate % FPS == 0


static func samples_per_frame(rate: int) -> int:
    return rate / FPS


static func chunk_bytes(rate: int) -> int:
    return samples_per_frame(rate) * BYTES_PER_SAMPLE_FRAME


static func pack(frames: PackedVector2Array) -> PackedByteArray:
    var out := PackedByteArray()
    out.resize(frames.size() * 4)
    for i in frames.size():
        var f := frames[i]
        out.encode_s16(i * 4, roundi(clampf(f.x, -1.0, 1.0) * 32767.0))
        out.encode_s16(i * 4 + 2, roundi(clampf(f.y, -1.0, 1.0) * 32767.0))
    return out


static func unpack(bytes: PackedByteArray) -> PackedVector2Array:
    var n := bytes.size() / 4
    var out := PackedVector2Array()
    out.resize(n)
    for i in n:
        out[i] = Vector2(bytes.decode_s16(i * 4), bytes.decode_s16(i * 4 + 2)) / 32767.0
    return out
