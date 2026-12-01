"""A reusable native window for an editable Python component module."""
from std.python import Python
from std.sys import argv
from moxi_python.python_window import run_python_component

def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Usage: moxi-python-component path/to/component.py")
    var module = Python.import_module("runpy").run_path(String(args[1]))
    run_python_component(module["create_component"](), "Moxi · Python Component", 560, 320)
