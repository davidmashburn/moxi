"""Interactive 0.5 nested-container demo."""

from moxi import App, Rect, WindowConfig
from moxi_demo import NestedState
from moxi.desktop import DesktopClipboard, DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    var clipboard = DesktopClipboard()
    window.open(WindowConfig("Moxi Nested", 560.0, 340.0))
    var size = window.size()
    var app = App[NestedState](
        NestedState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run_with_clipboard(window, renderer, clipboard)
