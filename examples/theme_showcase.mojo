"""Interactive theme and component recipe showcase."""

from moxi import App, Rect, WindowConfig
from moxi.desktop import DesktopClipboard, DesktopRenderer, DesktopWindow
from moxi_demo import ThemeShowcaseState


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi Theme Showcase", 780.0, 480.0))
    var size = window.size()
    # The standalone host supplies the window and renderer; the reusable
    # component owns the view tree, recipes, and interaction state.
    var component = ThemeShowcaseState()
    var app = App[ThemeShowcaseState](
        component,
        Rect(0.0, 0.0, size.width, size.height),
    )
    var clipboard = DesktopClipboard()
    app.run_with_clipboard(window, renderer, clipboard)
