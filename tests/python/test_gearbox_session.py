"""Exercise session persistence through the Python host and the real gearbox."""

from math import pi
from pathlib import Path
import sys
from types import SimpleNamespace

import pytest

import moxi
from moxi.component import EventKind, Layout, Point, Rect

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from examples.gearbox import Control, Gearbox, GearboxState, Shaft, Transmission, geometry


@pytest.fixture
def native_window(monkeypatch):
    monkeypatch.setattr(sys, "platform", "darwin")

    def install(run):
        monkeypatch.setitem(sys.modules, "_moxi_host", SimpleNamespace(run=run))

    return install


def send_pointer(gearbox, shaft, kind, *, quarter_turn=False):
    bounds = Rect(12, 12, 796, 438)
    wheels, _ = geometry(bounds.width, bounds.height, gearbox.transmission.value)
    center, radius = wheels[shaft]
    offset = radius / 2
    position = Point(
        bounds.x + center.x + (0 if quarter_turn else offset),
        bounds.y + center.y + (offset if quarter_turn else 0),
    )
    event = SimpleNamespace(
        kind=kind, position=position, target=Control.TRAIN, is_activation=False,
    )
    return gearbox.update(event, Layout({Control.TRAIN: bounds}))


@pytest.mark.parametrize(
    ("transmission", "free", "coupled"),
    [
        (Transmission.DIRECT, Shaft.AUX, Shaft.OUTPUT),
        (Transmission.OVERDRIVE, Shaft.OUTPUT, Shaft.AUX),
    ],
)
def test_reopen_restores_gearbox_state_and_fresh_controls(
    tmp_path, native_window, transmission, free, coupled
):
    path = tmp_path / "gearbox.json"
    original = Gearbox()

    def first_window(instance, title, width, height):
        assert instance is original
        instance.transmission = transmission
        instance.toggle(free)
        instance.turn(Shaft.INPUT, 19.123456789012345)
        instance.turn(free, -12.987654321098765)
        send_pointer(instance, free, EventKind.POINTER_DOWN)
        assert send_pointer(instance, free, EventKind.DRAG_UPDATE, quarter_turn=True)
        assert instance.captured is free
        assert instance.controls[free].dragging
        assert not path.exists()

    native_window(first_window)
    moxi.run(original, session=moxi.SessionFile(path, GearboxState))
    saved_file = path.read_bytes()
    saved_angles = tuple(original.angles)

    reopened = Gearbox()
    assert reopened.transmission is Transmission.REDUCTION
    assert reopened.input_angle == 0

    def reopened_window(instance, title, width, height):
        assert instance is reopened
        assert instance.transmission is transmission
        assert tuple(instance.angles) == saved_angles
        assert instance.engaged == {coupled}
        assert instance.captured is None
        for shaft in Shaft:
            control = instance.controls[shaft]
            assert control is not original.controls[shaft]
            assert control.origin is None
            assert control.last_angle is None
            assert not control.dragging

        assert not send_pointer(instance, free, EventKind.DRAG_UPDATE)
        assert tuple(instance.angles) == saved_angles

        send_pointer(instance, free, EventKind.POINTER_DOWN)
        assert instance.captured is free
        assert send_pointer(instance, free, EventKind.DRAG_UPDATE, quarter_turn=True)
        send_pointer(instance, free, EventKind.DROP, quarter_turn=True)
        assert instance.captured is None
        assert instance.angles[free] == pytest.approx(saved_angles[free] + pi / 2)
        for shaft in Shaft:
            if shaft is not free:
                assert instance.angles[shaft] == saved_angles[shaft]

        send_pointer(instance, coupled, EventKind.POINTER_DOWN)
        assert send_pointer(instance, coupled, EventKind.CLICK)
        assert instance.engaged == set()
        assert tuple(original.angles) == saved_angles
        assert original.engaged == {coupled}
        assert path.read_bytes() == saved_file

    native_window(reopened_window)
    moxi.run(reopened, session=moxi.SessionFile(path, GearboxState))
    assert path.read_bytes() != saved_file


@pytest.mark.parametrize("existing_session", [False, True], ids=["new", "existing"])
def test_native_failure_leaves_session_untouched(tmp_path, native_window, existing_session):
    path = tmp_path / "gearbox.json"
    if existing_session:
        native_window(lambda instance, title, width, height: instance.turn(Shaft.INPUT, pi))
        moxi.run(Gearbox(), session=moxi.SessionFile(path, GearboxState))
        saved_file = path.read_bytes()

    native_error = RuntimeError("native window failed")

    def failing_window(instance, title, width, height):
        assert instance.input_angle == (pi if existing_session else 0)
        instance.turn(Shaft.INPUT, pi / 2)
        raise native_error

    native_window(failing_window)
    with pytest.raises(RuntimeError) as error:
        moxi.run(Gearbox(), session=moxi.SessionFile(path, GearboxState))
    assert error.value is native_error
    if existing_session:
        assert path.read_bytes() == saved_file
    else:
        assert not path.exists()


def test_corrupt_session_leaves_file_untouched_and_prevents_native_dispatch(tmp_path, native_window):
    path = tmp_path / "gearbox.json"
    corrupt_file = b'{"state":'
    path.write_bytes(corrupt_file)

    def unexpected_window(instance, title, width, height):
        pytest.fail("native window opened for a corrupt session")

    native_window(unexpected_window)
    with pytest.raises(ValueError):
        moxi.run(Gearbox(), session=moxi.SessionFile(path, GearboxState))
    assert path.read_bytes() == corrupt_file
