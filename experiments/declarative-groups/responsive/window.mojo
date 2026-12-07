"""Interactive native presentation using the same component as the checks."""
from moxi import App, Rect, WindowConfig
from moxi.macos import MacOSRenderer, MacOSWindow
from workspace import ResponsiveWorkspace


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi responsive workspace trial", 1040, 610))
    var size = window.size()
    var app = App(ResponsiveWorkspace(), Rect(0, 0, size.width, size.height))
    app.run(window, renderer)
