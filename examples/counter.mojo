"""Interactive counter using ordinary fields, methods, and render."""

from moxi import App, Rect, WindowConfig
from moxi.palette import light_tokens
from moxi.style import Theme
from moxi.authoring import HandlerHost
from moxi_demo.authoring_examples.counter import Counter
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi Counter", 384.0, 184.0))
    var size = window.size()
    var app = App(
        HandlerHost(Counter(), theme=Theme(light_tokens())),
        Rect(0.0, 0.0, size.width, size.height),
    )
    app.run(window, renderer)
