"""Run the same Page component in a macOS window."""
from moxi import App, Rect, WindowConfig
from moxi.desktop import DesktopRenderer, DesktopWindow
from app import Page


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer()
    window.open(WindowConfig("Moxi counter", 400, 240))
    var size = window.size()
    var app = App[Page](Page(), Rect(0, 0, size.width, size.height))
    app.run(window, renderer)
