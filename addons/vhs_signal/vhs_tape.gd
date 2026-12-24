class_name VHSTape
extends RefCounted
## One physical tape: its signal data plus the metadata a game cares about. Pass it between decks
## (camcorder -> shelf -> TV) with VHSDeck.eject_tape() / insert_tape(). Save/load with VHSTapeStore.

var id: String = ""
var label: String = ""
## Record tab removed: the deck refuses to record on it.
var write_protected: bool = false
## Anything JSON-serialisable (strings, numbers, bools, arrays, dictionaries). Saved with the tape.
## Note: JSON turns every number into a float on load.
var user_data: Dictionary = {}
var buffer: VHSTapeBuffer


func _init(seconds: float = 60.0, ceiling_mb: int = 256, tape_id: String = "", tape_label: String = "", audio_rate: int = 0) -> void:
    id = tape_id
    label = tape_label
    buffer = VHSTapeBuffer.new(seconds, VHSSignalFormat.SIGNAL_FPS, ceiling_mb * 1024 * 1024, 4, audio_rate)


static func from_buffer(b: VHSTapeBuffer, tape_id: String = "", tape_label: String = "") -> VHSTape:
    var t := VHSTape.new(1.0 / 30.0, 1)  # tiny placeholder buffer, replaced just below
    t.buffer = b
    t.id = tape_id
    t.label = tape_label
    return t


func is_blank() -> bool:
    return buffer.newest_frame() < 0


## Seconds of footage currently on the tape.
func duration_seconds() -> float:
    var o := buffer.oldest_valid()
    return 0.0 if o < 0 else float(buffer.newest_frame() - o + 1) / float(VHSSignalFormat.SIGNAL_FPS)
