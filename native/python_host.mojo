"""CPython entry point for the in-process AppKit component host."""
from std.python import PythonObject
from std.python.bindings import PythonModuleBuilder, raise_python_exception
from std.python._cpython import PyObjectPtr
from moxi_python.python_window import run_python_component


def run(component: PythonObject, title: PythonObject, width: PythonObject, height: PythonObject) raises:
    run_python_component(component, String(title), Float32(Float64(py=width)), Float32(Float64(py=height)))


@export
def moxi_python_host_initialize() abi("C") -> PyObjectPtr:
    try:
        var module = PythonModuleBuilder("_moxi_host")
        module.def_function[run]("run")
        return module.finalize().steal_data()
    except err:
        return raise_python_exception(err)
