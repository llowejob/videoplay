class_name VHSTransport
extends RefCounted
## VCR transport state machine. Pure logic (no rendering, no audio): deterministic and table-tested.
## Power and media are modelled explicitly and are independent of the transport state:
## camera power, monitor power, tape presence and the record tab each gate specific transitions.

enum State { EJECT, STOPPED, REC, PLAY, PAUSE, REWIND, FAST_FORWARD }
enum Cmd { INSERT, EJECT, STOP, REC, PLAY, PAUSE, REWIND, FAST_FORWARD }
enum Display { OFF, LIVE, PLAYBACK }

var state: State = State.EJECT
var camera_powered := true
var monitor_powered := true
var tape_inserted := false
var write_enabled := true
var fps := 30.0
var ff_speed := 8.0
var rew_speed := 8.0
## Tape frame under the head (fractional while shuttling).
var playhead := 0.0

var _oldest := -1
var _newest := -1


## The deck tells the transport which frames exist on the tape.
func set_tape_range(oldest: int, newest: int) -> void:
    _oldest = oldest
    _newest = newest


func has_tape_data() -> bool:
    return tape_inserted and _oldest >= 0 and _newest >= _oldest


func archiving() -> bool:
    return state == State.REC and tape_inserted and write_enabled and camera_powered


func shown_frame() -> int:
    return int(floor(playhead))


func display() -> Display:
    if not monitor_powered:
        return Display.OFF
    match state:
        State.PLAY, State.PAUSE, State.REWIND, State.FAST_FORWARD:
            return Display.PLAYBACK
        _:
            return Display.LIVE if camera_powered else Display.OFF


## Returns true if the command was accepted (a repeated command that changes nothing counts as accepted).
func command(cmd: Cmd) -> bool:
    match cmd:
        Cmd.INSERT:
            if state != State.EJECT:
                return false
            tape_inserted = true
            state = State.STOPPED
            playhead = float(maxi(_oldest, 0))
            return true
        Cmd.EJECT:
            if state == State.EJECT:
                return false
            tape_inserted = false
            state = State.EJECT
            return true
        Cmd.STOP:
            if state == State.EJECT:
                return false
            state = State.STOPPED
            return true
        Cmd.REC:
            if state == State.REC:
                return true
            if not (tape_inserted and camera_powered and write_enabled):
                return false
            if state in [State.STOPPED, State.PLAY, State.PAUSE]:
                state = State.REC
                return true
            return false
        Cmd.PLAY:
            if state == State.PLAY:
                return true
            if not has_tape_data() or state == State.EJECT:
                return false
            state = State.PLAY
            return true
        Cmd.PAUSE:
            if state == State.PAUSE:
                state = State.PLAY  # pressing pause again resumes
                return true
            if state in [State.PLAY, State.REWIND, State.FAST_FORWARD]:
                state = State.PAUSE
                return true
            return false
        Cmd.REWIND:
            if state == State.REWIND:
                return true
            if not has_tape_data() or state in [State.EJECT, State.REC]:
                return false
            state = State.REWIND
            return true
        Cmd.FAST_FORWARD:
            if state == State.FAST_FORWARD:
                return true
            if not has_tape_data() or state in [State.EJECT, State.REC]:
                return false
            state = State.FAST_FORWARD
            return true
    return false


func set_camera_power(on: bool) -> void:
    camera_powered = on
    if not on and state == State.REC:
        state = State.STOPPED  # nothing to record


func set_write_enabled(on: bool) -> void:
    write_enabled = on
    if not on and state == State.REC:
        state = State.STOPPED


func set_monitor_power(on: bool) -> void:
    monitor_powered = on  # purely a display matter; transport state is untouched


## Advance the head by dt seconds.
func tick(dt: float) -> void:
    match state:
        State.REC:
            if _newest >= 0:
                playhead = float(_newest)
        State.PLAY:
            playhead += dt * fps
            if playhead >= float(_newest):
                playhead = float(_newest)
                state = State.STOPPED  # end of recorded tape
        State.REWIND:
            playhead -= dt * fps * rew_speed
            if playhead <= float(_oldest):
                playhead = float(_oldest)
                state = State.STOPPED
        State.FAST_FORWARD:
            playhead += dt * fps * ff_speed
            if playhead >= float(_newest):
                playhead = float(_newest)
                state = State.STOPPED
        _:
            pass
