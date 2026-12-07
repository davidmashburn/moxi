"""One native Moxi process watches a call-data file, without recompiling."""
from std.sys import argv
from std.python import Python
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.macos import MacOSRenderer, MacOSWindow
from toolbar import Toolbar
from driver import Driver


def main() raises:
    var args = argv()
    var path = String("experiments/declarative-groups/live-toolbar/toolbar.calls")
    if len(args) > 1:
        path = args[1]
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi · live call-data toolbar", 760, 600))
    var app = App(HandlerHost(Toolbar(path)), Rect(0, 0, 760, 600))
    var clock = Python.import_module("time")
    var driver = Driver(window.clock_nanoseconds())
    while window.is_open():
        driver.step(app, window, renderer)
        clock.sleep(0.016)
