"""Native demo for typed component slots and stable action routing."""

from moxi import App, Rect, WindowConfig
from moxi_demo import ComposedState
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi Components", 480.0, 360.0))
    var size = window.size()
    var app = App[ComposedState](
        ComposedState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run(window, renderer)
