from model import Workbench
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.desktop import DesktopWindow, DesktopRenderer


def open_window(mut window: DesktopWindow) raises -> App[HandlerHost[Workbench]]:
    window.open(WindowConfig("Visible proposals", 480, 450))
    var size = window.size()
    return App(HandlerHost(Workbench()), Rect(0, 0, size.width, size.height))


def main() raises:
    var window = DesktopWindow()
    var app = open_window(window)
    var renderer = DesktopRenderer()
    app.run(window, renderer)
