"""Interactive authoring counter through the existing App event loop."""
from counter import Counter
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.desktop import DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi authoring counter", 384.0, 184.0))
    var size = window.size()
    var app = App(HandlerHost(Counter()), Rect(0, 0, size.width, size.height))
    app.run(window, renderer)
