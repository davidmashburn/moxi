"""A reusable native window for an editable Python component module."""
from std.python import Python
from std.sys import argv
from moxi import App, Rect, WindowConfig
from moxi.macos import MacOSClipboard, MacOSRenderer, MacOSWindow
from moxi.python_component import PythonComponent


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Usage: moxi-python-component path/to/component.py")
    var module = Python.import_module("runpy").run_path(String(args[1]))
    var component = PythonComponent(module["create_component"]())
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi · Python Component", 560, 320))
    var size = window.size()
    var app = App[PythonComponent](component, Rect(0, 0, size.width, size.height))
    var clipboard = MacOSClipboard()
    app.run_with_clipboard(window, renderer, clipboard)
