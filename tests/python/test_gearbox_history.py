"""Exercise gearbox history through component event dispatch."""

from math import cos, pi, sin
from pathlib import Path
import sys
from types import SimpleNamespace

import pytest

import moxi
from moxi.component import EventKind, Layout, NodeKind, Point, Rect

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from examples.gearbox import Control, Gearbox, GearboxState, Shaft, Transmission, geometry


WINDOW = Rect(0, 0, 820, 550)


class GearboxDriver:
    def __init__(self):
        self.gearbox = Gearbox()

    def view(self):
        return self.gearbox.build(WINDOW)

    def state(self):
        gearbox = self.gearbox
        return gearbox.transmission, tuple(gearbox.angles), frozenset(gearbox.engaged)

    def activate(self, target):
        return self.dispatch(EventKind.ACTION, target, Point(0, 0), is_activation=True)

    def point_at(self, kind, angle, shaft=Shaft.INPUT):
        return self.dispatch(kind, Control.TRAIN, angle=angle, shaft=shaft)

    def shortcut(self, modifiers):
        return self.dispatch(EventKind.KEY_DOWN, -1, Point(0, 0), key=ord("z"), modifiers=modifiers)

    def dispatch(self, kind, target, point=None, *, is_activation=False, angle=0,
                 shaft=Shaft.INPUT, key=0, modifiers=0):
        view = self.view()
        node = next(node for node in view.nodes if node.id == Control.TRAIN)
        bounds = Rect(view.padding, view.padding, WINDOW.width - 2 * view.padding,
                      node.height)
        if point is None:
            wheels, _ = geometry(bounds.width, bounds.height, self.gearbox.transmission.value)
            center, radius = wheels[shaft]
            point = Point(bounds.x + center.x + radius / 2 * cos(angle),
                          bounds.y + center.y + radius / 2 * sin(angle))
        return self.gearbox.update(
            SimpleNamespace(kind=kind, target=target, position=point,
                            is_activation=is_activation, key=key, modifiers=modifiers),
            Layout({Control.TRAIN: bounds}),
        )


@pytest.mark.parametrize("finish", [
    EventKind.DROP, EventKind.POINTER_UP, EventKind.CLICK,
    EventKind.POINTER_CANCEL, EventKind.WINDOW_RESIZED, EventKind.POINTER_DOWN,
])
def test_drag_records_one_edit_and_history_excludes_capture(finish):
    driver = GearboxDriver()
    gearbox = driver.gearbox
    initial = driver.state()
    driver.point_at(EventKind.POINTER_DOWN, 0)
    assert driver.point_at(EventKind.DRAG_BEGIN, pi / 4)
    assert driver.point_at(EventKind.DRAG_UPDATE, pi / 2)
    assert not gearbox.history.can_undo
    assert gearbox.controls[Shaft.INPUT].dragging

    assert driver.point_at(finish, pi)
    if finish in (EventKind.DROP, EventKind.POINTER_UP, EventKind.CLICK):
        assert gearbox.input_angle == pytest.approx(pi)
    else:
        assert gearbox.input_angle == pytest.approx(pi / 2)
    turned = driver.state()
    if finish == EventKind.POINTER_DOWN:
        # A new press finalizes the first gesture and captures without recording an edit.
        assert gearbox.captured is Shaft.INPUT
    else:
        assert gearbox.captured is None
    assert driver.activate(Control.UNDO)
    assert driver.state() == initial
    assert not gearbox.history.can_undo
    assert driver.activate(Control.REDO)
    assert driver.state() == turned
    assert gearbox.captured is None
    for control in gearbox.controls.values():
        assert control.origin is None
        assert control.last_angle is None
        assert not control.dragging
    assert not driver.point_at(EventKind.DRAG_UPDATE, 0)
    assert driver.state() == turned


def test_crank_clutch_shift_and_zero_are_discrete_edits():
    driver = GearboxDriver()
    states = [driver.state()]
    assert driver.activate(Control.CRANK)
    assert driver.gearbox.input_angle == pytest.approx(pi / 2)
    states.append(driver.state())
    driver.point_at(EventKind.POINTER_DOWN, 0, Shaft.OUTPUT)
    assert driver.point_at(EventKind.CLICK, 0, Shaft.OUTPUT)
    assert Shaft.OUTPUT not in driver.gearbox.engaged
    states.append(driver.state())
    assert driver.activate(Control.SHIFT)
    assert driver.gearbox.transmission is Transmission.DIRECT
    assert driver.gearbox.input_angle == 0
    states.append(driver.state())
    assert driver.activate(Control.CRANK)
    states.append(driver.state())
    assert driver.activate(Control.ZERO)
    assert driver.gearbox.input_angle == 0
    states.append(driver.state())

    for state in reversed(states[:-1]):
        assert driver.activate(Control.UNDO)
        assert driver.state() == state
    assert not driver.activate(Control.UNDO)
    for state in states[1:]:
        assert driver.activate(Control.REDO)
        assert driver.state() == state
    assert not driver.activate(Control.REDO)


def test_keyboard_undo_releases_drag_and_the_redo_button_restores_it():
    driver = GearboxDriver()
    initial = driver.state()
    driver.point_at(EventKind.POINTER_DOWN, 0)
    assert driver.point_at(EventKind.DRAG_UPDATE, pi / 2)
    turned = driver.state()

    assert driver.shortcut(2)
    assert driver.state() == initial
    assert driver.gearbox.captured is None
    assert not driver.point_at(EventKind.DRAG_UPDATE, pi)
    assert driver.state() == initial
    assert driver.activate(Control.REDO)
    assert driver.state() == turned


def test_no_op_edits_keep_redo():
    driver = GearboxDriver()
    assert driver.activate(Control.CRANK)
    assert driver.activate(Control.UNDO)
    assert not driver.activate(Control.ZERO)
    driver.point_at(EventKind.POINTER_DOWN, 0)
    assert not driver.point_at(EventKind.CLICK, 0)
    driver.point_at(EventKind.POINTER_DOWN, 0)
    assert not driver.point_at(EventKind.POINTER_CANCEL, 0)
    driver.point_at(EventKind.POINTER_DOWN, 0)
    assert driver.point_at(EventKind.DRAG_UPDATE, pi / 2)
    assert driver.point_at(EventKind.DRAG_UPDATE, 0)
    assert driver.point_at(EventKind.DROP, 0)
    assert driver.gearbox.history.redo_branches == ("Crank ¼ turn",)
    assert driver.activate(Control.REDO)
    assert driver.gearbox.input_angle == pytest.approx(pi / 2)


def test_redo_branch_selection_and_default_redo_fit_existing_window():
    driver = GearboxDriver()
    assert driver.activate(Control.CRANK)
    cranked = driver.state()
    assert driver.activate(Control.UNDO)
    assert driver.activate(Control.SHIFT)
    shifted = driver.state()
    assert driver.activate(Control.UNDO)
    assert driver.gearbox.history.redo_branches == ("Crank ¼ turn", "Shift ratio")

    view = driver.view()
    rows = [node for node in view.nodes if node.parent == -1]
    assert (2 * view.padding + sum(node.height for node in rows)
            + (len(rows) - 1) * view.spacing) <= WINDOW.height
    chooser = next(node for node in view.nodes if node.id == Control.REDO_BRANCH)
    assert chooser.kind is NodeKind.BUTTON
    assert chooser.parent == Control.HISTORY_BAR
    assert "Choose redo branch" in chooser.accessibility_label

    assert driver.activate(Control.REDO)
    assert driver.state() == shifted
    assert driver.activate(Control.UNDO)
    assert driver.activate(Control.REDO_BRANCH)
    chooser = next(node for node in driver.view().nodes if node.id == Control.REDO_BRANCH)
    assert "Branch 1/2 · Crank ¼ turn" in chooser.accessibility_label
    assert driver.shortcut(3)
    assert driver.state() == cranked
    assert driver.activate(Control.UNDO)
    assert driver.gearbox.history.selected_redo_branch is None
    assert driver.activate(Control.REDO_BRANCH)
    assert driver.activate(Control.REDO_BRANCH)
    chooser = next(node for node in driver.view().nodes if node.id == Control.REDO_BRANCH)
    assert "Branch 2/2 · Shift ratio" in chooser.accessibility_label
    assert driver.activate(Control.REDO)
    assert driver.state() == shifted


def test_first_edit_undo_returns_to_state_restored_after_construction(tmp_path):
    original = GearboxDriver()
    original.activate(Control.SHIFT)
    original.activate(Control.CRANK)
    original.point_at(EventKind.POINTER_DOWN, 0, Shaft.AUX)
    original.point_at(EventKind.CLICK, 0, Shaft.AUX)
    session = moxi.SessionFile(tmp_path / "gearbox.json", GearboxState)
    session.save(original.gearbox)

    reopened = GearboxDriver()
    assert not reopened.activate(Control.UNDO)
    session.restore(reopened.gearbox)
    assert reopened.state() == original.state()
    assert not reopened.activate(Control.UNDO)
    assert not reopened.activate(Control.REDO)
    assert reopened.activate(Control.ZERO)
    assert reopened.activate(Control.UNDO)
    assert reopened.state() == original.state()
    assert not reopened.activate(Control.UNDO)
