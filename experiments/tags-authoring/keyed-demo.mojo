"""Native window for the generated bounded keyed-drafts trial."""
from moxi import App, Rect, WindowConfig
from moxi.macos import MacOSClipboard, MacOSRenderer, MacOSWindow
from moxi.authoring import HandlerHost
from Drafts import Drafts


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    var clipboard = MacOSClipboard()
    window.open(WindowConfig("Moxi Keyed Drafts", 620.0, 800.0))
    var size = window.size()
    var app = App(HandlerHost(Drafts()), Rect(0, 0, size.width, size.height))
    app.run_with_clipboard(window, renderer, clipboard)
