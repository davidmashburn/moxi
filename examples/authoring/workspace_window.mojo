"""Try the nested workspace with the desktop clipboard."""
from workspace import Workspace
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.desktop import DesktopClipboard, DesktopRenderer, DesktopWindow


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi authoring workspace", 640.0, 720.0))
    var size = window.size()
    var app = App(HandlerHost(Workspace()), Rect(0, 0, size.width, size.height))
    var clipboard = DesktopClipboard()
    app.run_with_clipboard(window, renderer, clipboard)
