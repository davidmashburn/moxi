"""Interactive row demo for reusable controls and horizontal layout."""

from moxi import App, Rect, WindowConfig
from moxi_demo import RowState
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi Row", 560.0, 180.0))
    var size = window.size()
    var app = App[RowState](
        RowState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run(window, renderer)
