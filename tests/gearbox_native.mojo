"""Mechanical, grouped-input, branching and session contracts for Mojo gearbox."""

from std.math import abs
from moxi.event import Event, PointerEvent, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, POINTER_CANCEL_KIND, CLICK_KIND
from moxi.event import DRAG_BEGIN_KIND, DRAG_UPDATE_KIND, DROP_KIND, KeyEvent, KEY_LEFT, ScrollEvent, TextInputEvent
from moxi.geometry import Point, Size
from moxi.session_file import session_encode, session_decode
from gearbox_demo.model import GearboxState, Transmission, Shaft, PI, TAU, NO_SHAFT
from gearbox_demo.controller import Gearbox, CRANK_ID, SHIFT_ID, ZERO_ID, UNDO_ID, REDO_ID, REDO_BRANCH_ID, SHAFT_ID_BASE, NO_BRANCH
from gearbox_demo.drawing import GearLayout, polar


def check(condition: Bool, message: String) raises:
    if not condition: raise Error(message)


def near(actual: Float64, expected: Float64, message: String) raises:
    check(abs(actual - expected) < 0.000001, message)


def pointer(mut box: Gearbox, kind: Int, point: Point) raises:
    _ = box.dispatch(Event(PointerEvent(kind, point)))


def mechanics() raises:
    var state = GearboxState()
    near(state.gain(Shaft.OUTPUT), 0.5, "Reduction drives output at half speed")
    state.turn(Shaft.INPUT, PI / 2)
    near(state.angle(Shaft.INPUT), PI / 2, "Input follows crank")
    near(state.angle(Shaft.IDLER), -PI / 3, "Idler counterrotates")
    near(state.angle(Shaft.OUTPUT), PI / 4, "Output reduction ratio")
    near(state.angle(Shaft.AUX), PI / 2, "Auxiliary ratio")
    _ = state.toggle(Shaft.OUTPUT)
    var output = state.angle(Shaft.OUTPUT)
    state.turn(Shaft.INPUT, PI / 2)
    near(state.angle(Shaft.OUTPUT), output, "Disengaged output stays put")
    var input = state.angle(Shaft.INPUT)
    state.turn(Shaft.OUTPUT, 3 * TAU + 0.11)
    near(state.angle(Shaft.INPUT), input, "Free output turns independently")
    var free_angle = state.angle(Shaft.OUTPUT)
    _ = state.toggle(Shaft.OUTPUT)
    check(state.is_engaged(Shaft.OUTPUT), "Output clutch reengages")
    check(abs(state.angle(Shaft.OUTPUT) - free_angle) <= PI / 32, "Reengaging seats nearest tooth")
    check(state.angle(Shaft.OUTPUT) > 2 * TAU, "Clutch seating preserves whole turns")
    _ = state.toggle(Shaft.AUX)
    state.shift()
    check(state.transmission == Transmission.DIRECT and not state.is_engaged(Shaft.AUX), "Shift preserves clutch settings")
    for i in range(4): near(state.angle(Shaft(i)), 0, "Shift zeros mechanical positions")
    state.shift()
    near(state.gain(Shaft.OUTPUT), 2, "Overdrive output ratio")
    state.shift()
    check(state.transmission == Transmission.REDUCTION, "Shift cycles three ratios")
    var detached = state
    state.turn(Shaft.INPUT, 1)
    _ = state.toggle(Shaft.OUTPUT)
    near(detached.angle(Shaft.INPUT), 0, "State copy detaches angle list")
    check(detached.is_engaged(Shaft.OUTPUT), "State copy detaches engaged set")
    var before_toggle = detached
    _ = detached.toggle(Shaft.OUTPUT)
    _ = detached.toggle(Shaft.OUTPUT)
    check(detached == before_toggle, "Clutch set membership is independent of toggle order")


def grouped_drag() raises:
    var box = Gearbox()
    var before = box.state
    var layout = GearLayout(box.train_bounds(), box.state.transmission)
    var wheel = layout.wheels[Shaft.INPUT.value]
    var start = polar(wheel.center, wheel.radius * 0.6, 0)
    var middle = polar(wheel.center, wheel.radius * 0.6, PI / 4)
    var end = polar(wheel.center, wheel.radius * 0.6, PI / 2)
    pointer(box, POINTER_DOWN_KIND, start)
    pointer(box, POINTER_MOVE_KIND, middle)
    pointer(box, POINTER_MOVE_KIND, end)
    check(box.history.is_gesture_active() and box.captured == Shaft.INPUT.value, "Pointer capture spans drag updates")
    near(box.state.angle(Shaft.INPUT), PI / 2, "Continuous drag turns input")
    var during = session_encode(box.state)
    check("captured" not in during and "history" not in during and "redo_branch" not in during, "Transient interaction is absent from persistence")
    pointer(box, POINTER_UP_KIND, end)
    check(not box.history.is_gesture_active() and box.captured == NO_SHAFT, "Release clears capture")
    var after = box.state
    pointer(box, CLICK_KIND, end)
    check(box.state == after, "Trailing host click does not apply a second turn")
    _ = box.activate(UNDO_ID)
    check(box.state == before and not box.history.can_undo(box.state), "Entire drag is exactly one undo step")
    _ = box.activate(REDO_ID)
    check(box.state == after, "Redo restores whole drag")
    pointer(box, POINTER_DOWN_KIND, start)
    pointer(box, POINTER_MOVE_KIND, middle)
    pointer(box, POINTER_CANCEL_KIND, middle)
    check(not box.history.is_gesture_active() and box.captured == NO_SHAFT, "Cancellation commits and retires captured drag")
    _ = box.activate(UNDO_ID)
    check(box.state == after, "Cancelled gesture remains one undo step")


def interrupted_turn(ignored: Event) raises:
    var box = Gearbox()
    _ = box.activate(CRANK_ID)
    var cranked = box.state
    var wheel = GearLayout(box.train_bounds(), box.state.transmission).wheels[Shaft.INPUT.value]
    var radius = wheel.radius * 0.6
    var middle = polar(wheel.center, radius, PI / 4)
    var end = polar(wheel.center, radius, PI / 2)
    pointer(box, POINTER_DOWN_KIND, polar(wheel.center, radius, 0))
    pointer(box, DRAG_BEGIN_KIND, middle)
    pointer(box, DRAG_UPDATE_KIND, middle)
    _ = box.dispatch(ignored)
    pointer(box, DRAG_UPDATE_KIND, end)
    pointer(box, DROP_KIND, end)
    var turned = box.state
    near(turned.angle(Shaft.INPUT), PI, "Drag continues across ignored input")
    _ = box.activate(SHIFT_ID)
    _ = box.activate(UNDO_ID)
    check(box.state == turned, "Undo shift restores the completed turn")
    _ = box.activate(UNDO_ID)
    check(box.state == cranked, "Undo drag preserves the preceding crank")
    _ = box.activate(REDO_ID)
    check(box.state == turned, "Redo restores both parts of the drag")


def clutches_and_branches() raises:
    var box = Gearbox()
    var layout = GearLayout(box.train_bounds(), box.state.transmission)
    var center = layout.wheels[Shaft.OUTPUT.value].center
    pointer(box, POINTER_DOWN_KIND, center)
    pointer(box, POINTER_UP_KIND, center)
    check(not box.state.is_engaged(Shaft.OUTPUT), "Click toggles output clutch")
    _ = box.activate(UNDO_ID)
    check(box.state.is_engaged(Shaft.OUTPUT), "Clutch toggle is undoable")
    _ = box.activate(CRANK_ID)
    var cranked = box.state
    _ = box.activate(UNDO_ID)
    _ = box.activate(SHIFT_ID)
    var shifted = box.state
    _ = box.activate(UNDO_ID)
    var branches = box.history.redo_branches(box.state)
    # The prior clutch edit is retained too, so use labels rather than branch order.
    var crank_branch = -1
    var shift_branch = -1
    for i in range(len(branches)):
        if branches[i] == "Crank quarter turn": crank_branch = i
        if branches[i] == "Shift ratio": shift_branch = i
    check(crank_branch >= 0 and shift_branch >= 0 and crank_branch != shift_branch, "Tree history retains alternate edits")
    for _ in range(crank_branch + 1): _ = box.activate(REDO_BRANCH_ID)
    check(box.redo_branch == crank_branch, "Branch control selects a retained future")
    _ = box.activate(REDO_ID)
    check(box.state == cranked, "Redo uses explicitly selected branch")
    _ = box.activate(UNDO_ID)
    for _ in range(shift_branch + 1): _ = box.activate(REDO_BRANCH_ID)
    _ = box.activate(REDO_ID)
    check(box.state == shifted and box.redo_branch == NO_BRANCH, "Second branch can be revisited")
    _ = box.activate(ZERO_ID)
    check(box.state == shifted, "Zeroing zeroed shafts is a no-op")
    _ = box.activate(UNDO_ID)
    check(box.state.transmission == Transmission.REDUCTION, "No-op zero adds no history entry")
    var zero_box = Gearbox()
    _ = zero_box.activate(SHAFT_ID_BASE + Shaft.AUX.value)
    _ = zero_box.activate(CRANK_ID)
    var before_zero = zero_box.state
    _ = zero_box.activate(ZERO_ID)
    for i in range(4): near(zero_box.state.angle(Shaft(i)), 0, "Zero action clears every shaft")
    check(not zero_box.state.is_engaged(Shaft.AUX), "Zero action preserves clutch settings")
    _ = zero_box.activate(UNDO_ID)
    check(zero_box.state == before_zero, "Zero action is one reversible edit")


def wire_sessions() raises:
    var python_save = String('{"transmission":"OVERDRIVE","angles":[1.5707963267948966,-2.0943951023931953,3.141592653589793,7.25],"engaged":["AUX"]}')
    var state = session_decode[GearboxState](python_save)
    check(state.transmission == Transmission.OVERDRIVE, "Decode Python enum name")
    check(not state.is_engaged(Shaft.OUTPUT) and state.is_engaged(Shaft.AUX), "Decode Python clutch set")
    near(state.angle(Shaft.AUX), 7.25, "Decode saved independent shaft position")
    var encoded = session_encode(state)
    var round_trip = session_decode[GearboxState](encoded)
    check(round_trip == state, "Re-encode Python-compatible session")
    check("\"transmission\":\"OVERDRIVE\"" in encoded and "\"angles\":" in encoded and "\"engaged\":[\"AUX\"]" in encoded, "Native wire shape matches Python fields and enum names")
    var reversed_clutches = session_decode[GearboxState]('{"engaged":["AUX","OUTPUT"]}')
    check(reversed_clutches == GearboxState(), "Python set serialization order does not change model equality")
    var relaunched = Gearbox()
    relaunched.state = round_trip
    check(relaunched.captured == NO_SHAFT and not relaunched.history.is_gesture_active() and relaunched.redo_branch == NO_BRANCH, "Fresh launch retains domain state without transient capture")
    check(not relaunched.history.can_undo(relaunched.state), "Restored session has fresh undo history")
    _ = relaunched.activate(CRANK_ID)
    _ = relaunched.activate(UNDO_ID)
    check(relaunched.state == state, "First edit after restore uses restored history baseline")
    for source in [String('{"angles":[0,0,0]}'), String('{"engaged":["INPUT"]}'), String('{"engaged":["OUTPUT","OUTPUT"]}'), String('{"transmission":"UNKNOWN"}'), String('{"angles":[true,0,0,0]}')]:
        var rejected = False
        try:
            _ = session_decode[GearboxState](source)
        except:
            rejected = True
        check(rejected, "Invalid gearbox domain save is rejected")
    var box = Gearbox()
    var packet = box.frame(Size(860, 590))
    check(packet.scene.count() > 100 and packet.semantics.count() >= 10, "Native frame contains gear train and actionable controls")


def main() raises:
    mechanics()
    grouped_drag()
    interrupted_turn(Event(ScrollEvent(Point(0, 1))))
    interrupted_turn(Event(KeyEvent(KEY_LEFT)))
    interrupted_turn(Event(TextInputEvent("x")))
    clutches_and_branches()
    wire_sessions()
    print("PASS native Mojo gearbox mechanics, grouped drag, redo branches and portable sessions")
