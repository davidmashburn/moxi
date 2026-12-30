"""Capability-bus-driven sweep of every Moxi Playground catalog demo."""

from moxi.local_files import enter_directory
from std.sys import argv
from demo_browser import run_demo


def main() raises:
    # Keep the ordinary Playground shell and switch only its event source.
    # A LaunchServices-started recorder app has a non-repository working
    # directory, so let the capture script provide the checkout root.
    var arguments = argv()
    if len(arguments) > 1:
        enter_directory(arguments[1])
    run_demo(True, True)
