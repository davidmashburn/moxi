import sys
import threading
from types import SimpleNamespace

import pytest

import moxi
from moxi.component import Component


def test_missing_companion_explains_how_to_get_it(monkeypatch):
    monkeypatch.setattr(sys, "platform", "darwin")
    monkeypatch.setitem(sys.modules, "_moxi_host", None)
    with pytest.raises(ModuleNotFoundError, match="moxi-python-host"):
        moxi.run(Component())


def test_same_instance_and_recovery_after_a_native_error(monkeypatch):
    monkeypatch.setattr(sys, "platform", "darwin")
    calls = []
    component = Component()

    def open_window(instance, title, width, height):
        assert instance is component
        calls.append((title, width, height))
        with pytest.raises(RuntimeError, match="already open"):
            moxi.run(instance)
        if len(calls) == 1:
            raise RuntimeError("failed to open")

    monkeypatch.setitem(sys.modules, "_moxi_host", SimpleNamespace(run=open_window))
    with pytest.raises(RuntimeError, match="failed to open"):
        moxi.run(component)
    moxi.run(component, title="My window", width=800, height=600)
    assert calls == [("Moxi", 560, 320), ("My window", 800, 600)]


def test_worker_thread_rejected_before_loading_appkit(monkeypatch):
    monkeypatch.setattr(sys, "platform", "darwin")
    errors = []

    def worker():
        with pytest.raises(RuntimeError, match="main thread") as error:
            moxi.run(Component())
        errors.append(error)

    thread = threading.Thread(target=worker)
    thread.start()
    thread.join()
    assert len(errors) == 1


@pytest.mark.parametrize("width", [0, -1, float("inf"), float("nan"), 1e40])
def test_invalid_window_dimensions(width):
    with pytest.raises(ValueError, match="width and height"):
        moxi.run(Component(), width=width)
