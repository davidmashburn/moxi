"""Run a live Python component in the calling interpreter's native window."""

import math
import sys
import threading
from typing import Optional

from .component import Component
from .session import SessionFile


_running = False


def run(
    component: Component, *, title: str = "Moxi", width: float = 560, height: float = 320,
    session: Optional[SessionFile] = None,
) -> None:
    """Open a native window and return when it closes, preserving component state.

    A session restores its declared fields before opening and saves on normal close.
    Call from the main thread. The optional moxi-python-host companion supplies
    the compiled runtime. Importing moxi or editing a component needs no compiler.
    """
    global _running
    if not isinstance(component, Component):
        raise TypeError("component must be a moxi.component.Component")
    if not isinstance(title, str) or "\0" in title:
        raise ValueError("title must be a string without null characters")
    # Cocoa receives the dimensions through the native Float32 window ABI.
    if any(not (math.isfinite(v) and 1 <= v <= 3.4028234663852886e38) for v in (width, height)):
        raise ValueError("width and height must be finite positive window dimensions of at least 1")
    if sys.platform != "darwin":
        raise RuntimeError("The native Python window host currently supports macOS only")
    if threading.current_thread() is not threading.main_thread():
        raise RuntimeError("moxi.run must be called on the main thread")
    if _running:
        raise RuntimeError("A moxi.run window is already open")
    try:
        import _moxi_host
    except ModuleNotFoundError as error:
        if error.name != "_moxi_host":
            raise
        raise ModuleNotFoundError(
            "Install the moxi-python-host companion wheel to open a native window. "
            "From a source checkout, pixi run python-host-wheel builds the wheel."
        ) from error
    _running = True
    try:
        if session is not None:
            session.restore(component)
        _moxi_host.run(component, title, width, height)
        if session is not None:
            session.save(component)
    finally:
        _running = False
