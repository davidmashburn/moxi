"""Backdriving and circular pointer regression checks for the native demo."""

from math import cos, pi, radians, sin
from pathlib import Path
import sys
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from examples.gearbox import Control, Gearbox, Transmission, geometry
from moxi.component import EventKind, Layout, Point, Rect


@pytest.mark.parametrize("mode", list(Transmission))
@pytest.mark.parametrize("shaft", range(4))
def test_drive_across_angle_wrap_then_cancel(mode, shaft):
    gearbox = Gearbox()
    gearbox.transmission = mode
    bounds = Rect(12, 12, 796, 348)
    layout = Layout({Control.TRAIN: bounds})
    wheels, _ = geometry(bounds.width, bounds.height, mode.value)
    center, radius = wheels[shaft]

    def dispatch(kind, degrees):
        angle = radians(degrees)
        position = Point(bounds.x + center.x + radius * .7 * cos(angle),
                         bounds.y + center.y + radius * .7 * sin(angle))
        event = SimpleNamespace(kind=kind, position=position, target=Control.TRAIN,
                                is_activation=False)
        return gearbox.update(event, layout)

    dispatch(EventKind.POINTER_DOWN, 170)
    assert dispatch(EventKind.DRAG_UPDATE, -170)
    direction = -1 if shaft == 1 else 1
    expected = pi / 9 * direction * mode.value[shaft] / mode.value[0]
    assert gearbox.input_angle == pytest.approx(expected)
    dispatch(EventKind.POINTER_CANCEL, -170)
    assert not dispatch(EventKind.POINTER_MOVE, 0)
    assert gearbox.input_angle == pytest.approx(expected)


@pytest.mark.parametrize("free, coupled", [(2, 3), (3, 2)])
def test_clutches_isolate_free_rotation_and_reseat_on_nearest_tooth(free, coupled):
    gearbox = Gearbox()
    gearbox.toggle(free)
    gearbox.turn(coupled, pi / 2)
    assert gearbox.angles[free] == 0
    previous_drive = gearbox.input_angle
    gearbox.turn(free, 2.37)
    assert gearbox.input_angle == previous_drive
    gearbox.toggle(free)
    pitch = 2 * pi / gearbox.transmission.value[free]
    assert abs(gearbox.angles[free] - 2.37) <= pitch / 2
    offset = (gearbox.angles[free] - previous_drive * gearbox.gain(free)) / pitch
    assert offset == pytest.approx(round(offset))
    gearbox.turn(free, pi / 3)
    assert gearbox.input_angle == pytest.approx(previous_drive + pi / 3 / gearbox.gain(free))


def test_click_and_drag_are_mutually_exclusive():
    from moxi.radial import ClickableRadialControl

    clicks, turns = [], []
    control = ClickableRadialControl(lambda a: turns.append(a) or True,
                                     lambda: clicks.append(True) or True)
    center = Point(0, 0)

    def send(kind, x, y):
        return control.handle(kind, Point(x, y), center, 30)

    send(EventKind.POINTER_DOWN, 0, 0)
    assert send(EventKind.CLICK, 1, 1)
    send(EventKind.POINTER_DOWN, 20, 0)
    send(EventKind.DRAG_UPDATE, 0, 20)
    send(EventKind.DROP, 20, 0)
    send(EventKind.POINTER_DOWN, 20, 0)
    send(EventKind.POINTER_CANCEL, 20, 0)
    send(EventKind.CLICK, 20, 0)
    assert turns == pytest.approx([pi / 2, -pi / 2])
    assert clicks == [True]
