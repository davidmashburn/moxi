"""Press is a button action. Increment belongs to adjustable controls."""

from moxi import (
    ACTION_INCREMENT, ACTION_PRESS, Event, KeyEvent, KEY_ENTER, KEY_SPACE,
    Rect, SemanticActionEvent, test_check,
)
from moxi_demo.alignment import AlignmentState, START_BUTTON_ID
from moxi.component import Component
from moxi_demo.nested import NestedState, FIRST_ACTION_ID
from moxi_demo.row import RowState, NEXT_BUTTON_ID
from moxi_demo.animation_demo import AnimationDemo, ANIMATION_RESET_ID


def check_button[State: Component](mut state: State, target: Int):
    var view = state.build(Rect(0, 0, 390, 700))
    test_check(not state.update(Event(SemanticActionEvent(target, ACTION_INCREMENT)), view))
    test_check(not state.update(Event(SemanticActionEvent(-1, ACTION_PRESS)), view))
    for key in [KEY_ENTER, KEY_SPACE]:
        var press = Event(KeyEvent(key))
        press.set_target(target)
        test_check(state.update(press, view))
    test_check(state.update(Event(SemanticActionEvent(target, ACTION_PRESS)), view))


def main() raises:
    var row = RowState()
    check_button(row, NEXT_BUTTON_ID)
    test_check(row.selected == NEXT_BUTTON_ID)
    var nested = NestedState()
    check_button(nested, FIRST_ACTION_ID)
    test_check(nested.selected == FIRST_ACTION_ID)
    var alignment = AlignmentState()
    check_button(alignment, START_BUTTON_ID)
    test_check(alignment.selected == START_BUTTON_ID)
    var animation = AnimationDemo()
    _ = animation.advance_frame(0.1)
    test_check(animation.frame_count == 1)
    check_button(animation, ANIMATION_RESET_ID)
    test_check(animation.frame_count == 0)
    print("Moxi demo activation test passed")
