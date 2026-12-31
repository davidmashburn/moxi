"""Interactive 0.5 alignment demo."""

from moxi import App, Rect, WindowConfig
from moxi_demo import AlignmentState
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi Alignment", 560.0, 320.0))
    var size = window.size()
    var app = App[AlignmentState](
        AlignmentState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run(window, renderer)
